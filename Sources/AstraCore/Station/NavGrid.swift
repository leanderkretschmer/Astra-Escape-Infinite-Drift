import Foundation
import simd

/// Achsenparalleles Rechteck auf dem Boden (X/Z) für Laufwege.
public struct NavRect: Sendable, Equatable {
    public var minX: Float, maxX: Float, minZ: Float, maxZ: Float

    public init(x: ClosedRange<Float>, z: ClosedRange<Float>) {
        minX = x.lowerBound; maxX = x.upperBound
        minZ = z.lowerBound; maxZ = z.upperBound
    }

    public func contains(_ p: SIMD2<Float>) -> Bool {
        p.x >= minX && p.x <= maxX && p.y >= minZ && p.y <= maxZ
    }

    public func clamped(_ p: SIMD2<Float>) -> SIMD2<Float> {
        SIMD2(simd_clamp(p.x, minX, maxX), simd_clamp(p.y, minZ, maxZ))
    }

    public func distance(to p: SIMD2<Float>) -> Float { simd_distance(p, clamped(p)) }
}

/// Rasterbasierte Wegfindung (A*, 8 Nachbarn) für Tap-to-Walk im Hub.
///
/// `walkable` sind die erlaubten Bereiche für den **Mittelpunkt** des Spielers (bereits um den Radius
/// verkleinert), `blocked` die Hindernisse (werden intern um `radius` vergrößert).
/// Der gefundene Pfad wird per Sichtlinie geglättet (nur nötige Eckpunkte bleiben übrig).
public struct NavGrid: Sendable {
    public let cellSize: Float
    private let origin: SIMD2<Float>
    private let columns: Int
    private let rows: Int
    private var open: [Bool]
    private let walkable: [NavRect]
    private let blocked: [NavRect]
    private let radius: Float

    public init(walkable: [NavRect], blocked: [NavRect], radius: Float, cellSize: Float = 0.25) {
        self.cellSize = cellSize
        self.walkable = walkable
        self.blocked = blocked
        self.radius = radius
        let minX = walkable.map(\.minX).min() ?? 0, maxX = walkable.map(\.maxX).max() ?? 0
        let minZ = walkable.map(\.minZ).min() ?? 0, maxZ = walkable.map(\.maxZ).max() ?? 0
        origin = SIMD2(minX, minZ)
        columns = max(1, Int(((maxX - minX) / cellSize).rounded(.up)) + 1)
        rows = max(1, Int(((maxZ - minZ) / cellSize).rounded(.up)) + 1)
        open = Array(repeating: false, count: columns * rows)
        for row in 0..<rows {
            for column in 0..<columns {
                let p = origin + SIMD2(Float(column), Float(row)) * cellSize
                open[row * columns + column] = Self.isFree(p, walkable: walkable, blocked: blocked, radius: radius)
            }
        }
    }

    private static func isFree(_ p: SIMD2<Float>, walkable: [NavRect], blocked: [NavRect], radius: Float) -> Bool {
        guard walkable.contains(where: { $0.contains(p) }) else { return false }
        return !blocked.contains { $0.distance(to: p) < radius }
    }

    /// Exakte Prüfung (ohne Raster).
    public func isWalkable(_ p: SIMD2<Float>) -> Bool {
        Self.isFree(p, walkable: walkable, blocked: blocked, radius: radius)
    }

    /// Nächster begehbarer Rasterpunkt (z. B. wenn auf ein Möbelstück getippt wurde).
    public func nearestWalkable(_ p: SIMD2<Float>, maxDistance: Float = 3) -> SIMD2<Float>? {
        if isWalkable(p) { return p }
        let center = cell(for: p)
        let reach = Int((maxDistance / cellSize).rounded(.up))
        var best: (SIMD2<Float>, Float)?
        for dr in -reach...reach {
            for dc in -reach...reach {
                let c = SIMD2(center.x + dc, center.y + dr)
                guard isOpen(c) else { continue }
                let q = position(of: c)
                let d = simd_distance(p, q)
                if d <= maxDistance, d < (best?.1 ?? .infinity) { best = (q, d) }
            }
        }
        return best?.0
    }

    /// Weg von `start` nach `goal`. Liefert geglättete Wegpunkte (ohne Start, mit Ziel) oder `nil`.
    public func path(from start: SIMD2<Float>, to goal: SIMD2<Float>) -> [SIMD2<Float>]? {
        guard let goalPoint = nearestWalkable(goal) else { return nil }
        if lineOfSight(start, goalPoint) { return [goalPoint] }
        let startCell = nearestOpenCell(start)
        let goalCell = nearestOpenCell(goalPoint)
        guard let s = startCell, let g = goalCell else { return nil }

        let count = columns * rows
        var gScore = [Float](repeating: .infinity, count: count)
        var cameFrom = [Int](repeating: -1, count: count)
        var closed = [Bool](repeating: false, count: count)
        var heap = MinHeap()
        let sIndex = index(s), gIndex = index(g)
        gScore[sIndex] = 0
        heap.push(sIndex, priority: heuristic(s, g))

        let neighbours: [(Int, Int, Float)] = [
            (1, 0, 1), (-1, 0, 1), (0, 1, 1), (0, -1, 1),
            (1, 1, 1.4142), (1, -1, 1.4142), (-1, 1, 1.4142), (-1, -1, 1.4142),
        ]
        var found = false
        while let current = heap.pop() {
            if current == gIndex { found = true; break }
            if closed[current] { continue }
            closed[current] = true
            let c = SIMD2(current % columns, current / columns)
            for (dx, dy, cost) in neighbours {
                let n = SIMD2(c.x + dx, c.y + dy)
                guard isOpen(n) else { continue }
                // Diagonal nur, wenn beide Kanten frei sind (keine Ecken schneiden)
                if dx != 0 && dy != 0, !isOpen(SIMD2(c.x + dx, c.y)) || !isOpen(SIMD2(c.x, c.y + dy)) { continue }
                let ni = index(n)
                let tentative = gScore[current] + cost
                if tentative < gScore[ni] {
                    gScore[ni] = tentative
                    cameFrom[ni] = current
                    heap.push(ni, priority: tentative + heuristic(n, g))
                }
            }
        }
        guard found else { return nil }

        var cells: [Int] = [gIndex]
        while let last = cells.last, cameFrom[last] >= 0 { cells.append(cameFrom[last]) }
        var raw = cells.reversed().map { position(of: SIMD2($0 % columns, $0 / columns)) }
        raw[raw.count - 1] = goalPoint

        // Sichtlinien-Glättung
        var smoothed: [SIMD2<Float>] = []
        var anchor = start
        var i = 0
        while i < raw.count {
            var furthest = i
            var j = raw.count - 1
            while j > i {
                if lineOfSight(anchor, raw[j]) { furthest = j; break }
                j -= 1
            }
            smoothed.append(raw[furthest])
            anchor = raw[furthest]
            i = furthest + 1
        }
        return smoothed
    }

    /// Freie Sichtlinie (Kreis des Spielers passt entlang der Strecke).
    public func lineOfSight(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Bool {
        let length = simd_distance(a, b)
        let steps = max(1, Int((length / (cellSize * 0.5)).rounded(.up)))
        for step in 1...steps {
            let p = simd_mix(a, b, SIMD2(repeating: Float(step) / Float(steps)))
            if !isWalkable(p) { return false }
        }
        return true
    }

    // MARK: Raster-Helfer

    private func cell(for p: SIMD2<Float>) -> SIMD2<Int> {
        let local = (p - origin) / cellSize
        return SIMD2(Int(local.x.rounded()), Int(local.y.rounded()))
    }

    private func position(of c: SIMD2<Int>) -> SIMD2<Float> {
        origin + SIMD2(Float(c.x), Float(c.y)) * cellSize
    }

    private func isOpen(_ c: SIMD2<Int>) -> Bool {
        c.x >= 0 && c.y >= 0 && c.x < columns && c.y < rows && open[c.y * columns + c.x]
    }

    private func index(_ c: SIMD2<Int>) -> Int { c.y * columns + c.x }

    private func nearestOpenCell(_ p: SIMD2<Float>) -> SIMD2<Int>? {
        let center = cell(for: p)
        for radius in 0...8 {
            var best: (SIMD2<Int>, Float)?
            for dr in -radius...radius {
                for dc in -radius...radius where max(abs(dr), abs(dc)) == radius {
                    let c = SIMD2(center.x + dc, center.y + dr)
                    guard isOpen(c) else { continue }
                    let d = simd_distance(position(of: c), p)
                    if d < (best?.1 ?? .infinity) { best = (c, d) }
                }
            }
            if let best { return best.0 }
        }
        return nil
    }

    private func heuristic(_ a: SIMD2<Int>, _ b: SIMD2<Int>) -> Float {
        let dx = Float(abs(a.x - b.x)), dy = Float(abs(a.y - b.y))
        return max(dx, dy) + 0.4142 * min(dx, dy)
    }
}

/// Minimaler Binär-Heap für A*.
private struct MinHeap {
    private var items: [(index: Int, priority: Float)] = []

    mutating func push(_ index: Int, priority: Float) {
        items.append((index, priority))
        var child = items.count - 1
        while child > 0 {
            let parent = (child - 1) / 2
            guard items[child].priority < items[parent].priority else { break }
            items.swapAt(child, parent)
            child = parent
        }
    }

    mutating func pop() -> Int? {
        guard !items.isEmpty else { return nil }
        items.swapAt(0, items.count - 1)
        let top = items.removeLast()
        var parent = 0
        while true {
            let left = parent * 2 + 1, right = left + 1
            var smallest = parent
            if left < items.count, items[left].priority < items[smallest].priority { smallest = left }
            if right < items.count, items[right].priority < items[smallest].priority { smallest = right }
            guard smallest != parent else { break }
            items.swapAt(parent, smallest)
            parent = smallest
        }
        return top.index
    }
}
