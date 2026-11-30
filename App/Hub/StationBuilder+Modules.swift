import AstraCore
import SceneKit
import UIKit
import simd

/// Modultüren und ausgebaute Modulräume. Alle Teile werden direkt in Weltkoordinaten
/// hinzugefügt (verschachtelte Gruppen verrutschen beim `flattenedClone()`).
extension StationBuilder {
    // MARK: - Tür (immer vorhanden)

    func buildModuleDoor(_ room: ModuleRoom, state: ModuleRoomState) {
        let s = room.side
        let z = room.doorZ
        let half = ModuleRoom.doorHalfWidth
        let h = ModuleRoom.doorHeight

        // Türrahmen: Pfosten + Sturz mit orangefarbener Innenkante
        for dz: Float in [-1, 1] {
            add(SCNBox(width: 0.3, height: CGFloat(h), length: 0.14, chamferRadius: 0.02), material: trimDark,
                at: [s * 3.97, h / 2, z + dz * (half + 0.03)])
            add(SCNBox(width: 0.32, height: CGFloat(h - 0.1), length: 0.03, chamferRadius: 0), material: orange,
                at: [s * 3.97, h / 2, z + dz * (half - 0.03)])
        }
        add(SCNBox(width: 0.3, height: 0.14, length: CGFloat(half * 2 + 0.2), chamferRadius: 0.02), material: trimDark,
            at: [s * 3.97, h + 0.03, z])
        // Schwelle
        add(SCNBox(width: 0.7, height: 0.02, length: CGFloat(half * 2), chamferRadius: 0), material: darkMetal,
            at: [s * 4.05, 0.01, z])

        // Schild über der Tür
        let definition = StationCatalog.definition(room.id)
        let sign = SCNPlane(width: 1.5, height: 0.32)
        let subtitle: String
        let tint: UIColor
        switch state {
        case .locked:
            subtitle = "Modul nicht gebaut"
            tint = UIColor(red: 1, green: 0.4, blue: 0.3, alpha: 1)
        case .constructing:
            subtitle = "Im Bau"
            tint = UIColor(red: 1, green: 0.78, blue: 0.28, alpha: 1)
        case .built(let level):
            subtitle = "Stufe \(level)"
            tint = UIColor(red: 0.45, green: 0.9, blue: 1, alpha: 1)
        }
        let signMaterial = SCNMaterial()
        signMaterial.lightingModel = .constant
        signMaterial.diffuse.contents = HubGraphics.sign(title: definition.title, subtitle: subtitle, tint: tint)
        signMaterial.emission.contents = signMaterial.diffuse.contents
        signMaterial.isDoubleSided = false
        let signNode = add(sign, material: signMaterial, at: [s * 3.9, h + 0.27, z])
        signNode.eulerAngles.y = -s * .pi / 2

        // Statusleuchte über dem Rahmen
        let lamp = SCNBox(width: 0.05, height: 0.04, length: CGFloat(half * 2 - 0.2), chamferRadius: 0.01)
        add(lamp, material: emissive(tint), at: [s * 3.8, h - 0.04, z])

        switch state {
        case .built:
            // Offene Tür: Schiebeflügel stecken seitlich im Rahmen
            break
        case .locked, .constructing:
            // Geschlossenes Schott mit Warnstreifen
            add(SCNBox(width: 0.1, height: CGFloat(h), length: CGFloat(half * 2), chamferRadius: 0.02), material: darkMetal,
                at: [s * 4.0, h / 2, z])
            let hazard = hazardMaterial.copy() as! SCNMaterial
            tile(hazard, u: 3, v: 0.5)
            add(SCNBox(width: 0.12, height: 0.3, length: CGFloat(half * 2 - 0.1), chamferRadius: 0), material: hazard,
                at: [s * 4.0, 1.05, z])
            add(SCNBox(width: 0.12, height: 0.04, length: 0.04, chamferRadius: 0), material: trimDark,
                at: [s * 4.0, h / 2, z])
            // Bedienpanel neben der Tür
            add(SCNBox(width: 0.08, height: 0.55, length: 0.4, chamferRadius: 0.02), material: trimDark,
                at: [s * 3.93, 1.35, z + half + 0.42])
            let panel = add(SCNBox(width: 0.02, height: 0.45, length: 0.32, chamferRadius: 0),
                            material: screen(state == .constructing ? 2 : 3, tint), at: [s * 3.88, 1.35, z + half + 0.42])
            panel.eulerAngles.y = 0
            colliders.append(FloorRect(x: s > 0 ? 3.9...4.2 : -4.2...(-3.9), z: (z - half)...(z + half)))
            if state == .constructing {
                // Baugerüst vor dem Schott
                for dz: Float in [-0.6, 0.6] {
                    add(SCNCylinder(radius: 0.03, height: 2.3), material: yellowRail, at: [s * 3.75, 1.15, z + dz])
                }
                for y: Float in [0.6, 1.5] {
                    add(SCNCylinder(radius: 0.025, height: 1.25), material: yellowRail, at: [s * 3.75, y, z])
                        .eulerAngles.x = .pi / 2
                }
            }
        }
    }

    // MARK: - Ausgebauter Raum

    func buildModuleRoom(_ room: ModuleRoom, level: Int) {
        let s = room.side
        let inner = ModuleRoom.innerX, outer = ModuleRoom.outerX
        let height = ModuleRoom.height
        let depth = outer - inner
        let cx = room.centerX
        let length = room.roomLength
        let cz = room.roomCenterZ

        // Boden (reicht unter die Korridorwand), Decke, Außenwand, Seitenwände
        let floor = SCNBox(width: CGFloat(depth + 0.1), height: 0.1, length: CGFloat(length), chamferRadius: 0)
        let floorMat = floorMaterial.copy() as! SCNMaterial
        tile(floorMat, u: depth / 2, v: length / 2)
        floor.materials = [floorMat]
        add(floor, at: [cx - s * 0.05, -0.05, cz])

        let ceiling = SCNBox(width: CGFloat(depth + 0.2), height: 0.1, length: CGFloat(length + 0.4), chamferRadius: 0)
        let ceilingMat = wallMaterial.copy() as! SCNMaterial
        tile(ceilingMat, u: depth / 2, v: length / 2)
        ceiling.materials = [ceilingMat]
        add(ceiling, at: [cx, height + 0.05, cz])

        let outerWall = SCNBox(width: 0.2, height: CGFloat(height), length: CGFloat(length + 0.4), chamferRadius: 0)
        let outerMat = wallMaterial.copy() as! SCNMaterial
        tile(outerMat, u: length / 2, v: 1.5)
        outerWall.materials = [outerMat]
        add(outerWall, at: [s * (outer + 0.1), height / 2, cz])

        for z in [room.roomZ.lowerBound - 0.1, room.roomZ.upperBound + 0.1] {
            let wall = SCNBox(width: CGFloat(depth + 0.2), height: CGFloat(height), length: 0.2, chamferRadius: 0)
            let mat = wallMaterial.copy() as! SCNMaterial
            tile(mat, u: depth / 2, v: 1.5)
            wall.materials = [mat]
            add(wall, at: [cx, height / 2, z])
        }

        // Sockel, Deckenträger, Leuchtpaneele
        add(SCNBox(width: 0.12, height: 0.18, length: CGFloat(length), chamferRadius: 0.02), material: trimDark,
            at: [s * (outer - 0.06), 0.09, cz])
        var beamZ = room.roomZ.lowerBound + 1.2
        while beamZ < room.roomZ.upperBound - 0.6 {
            add(SCNBox(width: CGFloat(depth), height: 0.16, length: 0.22, chamferRadius: 0.02), material: ribMaterial,
                at: [cx, height - 0.08, beamZ])
            beamZ += 2
        }
        add(SCNBox(width: CGFloat(depth - 1.4), height: 0.04, length: 0.5, chamferRadius: 0.02),
            material: emissive(UIColor(red: 0.55, green: 0.53, blue: 0.48, alpha: 1)),
            at: [cx, height - 0.02, cz])
        add(SCNBox(width: 0.04, height: 0.05, length: CGFloat(length - 0.4), chamferRadius: 0), material: cyanLight,
            at: [s * (outer - 0.02), 2.4, cz])

        let tint: UIColor
        switch room.id {
        case .hydroponics:
            tint = UIColor(red: 0.95, green: 0.55, blue: 1, alpha: 1)
            buildHydroponics(room, level: level)
        case .workshop:
            tint = UIColor(red: 1, green: 0.75, blue: 0.5, alpha: 1)
            buildWorkshop(room, level: level)
        case .hangar:
            tint = UIColor(red: 0.85, green: 0.92, blue: 1, alpha: 1)
            buildHangar(room, level: level)
        case .reactor:
            tint = UIColor(red: 0.4, green: 0.85, blue: 1, alpha: 1)
            buildReactor(room, level: level)
        case .observatory:
            tint = UIColor(red: 0.55, green: 0.65, blue: 1, alpha: 1)
            buildObservatory(room, level: level)
        }

        // Raumlicht: kurze Reichweite und tief im Raum, damit es nicht in den Korridor strahlt
        // (die Kategorie-Maske allein reicht bei SceneKit nicht zuverlässig)
        let light = SCNLight()
        light.type = .omni
        light.color = tint.blended(with: .white, amount: 0.55)
        light.intensity = 230
        light.attenuationStartDistance = 0.5
        light.attenuationEndDistance = 4.0
        light.attenuationFalloffExponent = 1.5
        light.categoryBitMask = Self.roomLightCategory | 1
        for z in stride(from: room.roomZ.lowerBound + length / 4, through: room.roomZ.upperBound, by: length / 2) {
            let lightNode = SCNNode()
            lightNode.light = light
            lightNode.simdPosition = [s * 7.3, height - 0.5, z]
            dynamicRoot.addChildNode(lightNode)
        }
    }

    // MARK: Hydroponik: Pflanzenwannen unter violettem Wachstumslicht

    private func buildHydroponics(_ room: ModuleRoom, level: Int) {
        let s = room.side
        let soil = pbr(color: UIColor(red: 0.18, green: 0.12, blue: 0.08, alpha: 1), roughness: 1, metal: 0)
        let leaf = pbr(color: UIColor(red: 0.25, green: 0.7, blue: 0.3, alpha: 1), roughness: 0.7, metal: 0)
        let leafLight = pbr(color: UIColor(red: 0.45, green: 0.85, blue: 0.35, alpha: 1), roughness: 0.7, metal: 0)
        let grow = emissive(UIColor(red: 0.6, green: 0.28, blue: 0.65, alpha: 1))
        var rng = SplitMix64(seed: 77)

        // Zwei lange Wannen entlang der Seitenwände (in X-Richtung), Anzahl Pflanzen wächst mit der Stufe
        for (row, z) in [room.roomZ.lowerBound + 0.55, room.roomZ.upperBound - 0.55].enumerated() {
            add(SCNBox(width: 3.8, height: 0.7, length: 0.7, chamferRadius: 0.05), material: ribMaterial,
                at: room.world(6.65, 0.35, z))
            add(SCNBox(width: 3.6, height: 0.05, length: 0.55, chamferRadius: 0), material: soil,
                at: room.world(6.65, 0.71, z))
            let plants = 5 + level * 2
            for i in 0..<plants {
                let depth = 4.95 + Float(i) / Float(max(plants - 1, 1)) * 3.4
                let size = Float.random(in: 0.14...0.26, using: &rng) * (0.8 + 0.1 * Float(level))
                let bush = SCNSphere(radius: CGFloat(size))
                bush.segmentCount = 8
                add(bush, material: (i + row) % 2 == 0 ? leaf : leafLight,
                    at: room.world(depth, 0.74 + size * 0.7, z + Float.random(in: -0.12...0.12, using: &rng)))
                if i % 2 == 0 {
                    let stalk = SCNCone(topRadius: 0, bottomRadius: CGFloat(size * 0.5), height: CGFloat(size * 3))
                    stalk.radialSegmentCount = 6
                    add(stalk, material: leafLight, at: room.world(depth + 0.15, 0.74 + size * 1.5, z))
                }
            }
            // Wachstumslicht
            add(SCNBox(width: 3.6, height: 0.04, length: 0.2, chamferRadius: 0.02), material: grow,
                at: room.world(6.65, 1.7, z))
            for depth: Float in [5.0, 8.3] {
                add(SCNCylinder(radius: 0.02, height: 1.2), material: trimDark, at: room.world(depth, 2.3, z))
            }
            colliders.append(FloorRect(x: s > 0 ? 4.7...8.6 : -8.6...(-4.7),
                                       z: row == 0 ? room.roomZ.lowerBound...(z + 0.4) : (z - 0.4)...room.roomZ.upperBound))
        }
        // Nährstofftank + Steuerpult an der Außenwand
        let tank = SCNCylinder(radius: 0.4, height: 1.8)
        tank.radialSegmentCount = 20
        add(tank, material: pbr(color: UIColor(red: 0.3, green: 0.75, blue: 0.55, alpha: 0.85), roughness: 0.15, metal: 0.1),
            at: room.world(8.45, 0.9, room.doorZ + 1.1))
        add(SCNTube(innerRadius: 0.4, outerRadius: 0.44, height: 0.1), material: trimDark, at: room.world(8.45, 1.6, room.doorZ + 1.1))
        add(SCNBox(width: 0.5, height: 1.0, length: 0.9, chamferRadius: 0.04), material: darkMetal,
            at: room.world(8.65, 0.5, room.doorZ - 0.2))
        let deck = add(SCNBox(width: 0.4, height: 0.03, length: 0.8, chamferRadius: 0.01),
                       material: screen(0, UIColor(red: 0.5, green: 1, blue: 0.5, alpha: 1)), at: room.world(8.55, 1.05, room.doorZ - 0.2))
        deck.eulerAngles.z = s * 0.5
        colliders.append(FloorRect(x: s > 0 ? 8.0...9.0 : -9.0...(-8.0), z: (room.doorZ - 0.7)...(room.doorZ + 1.55)))
    }

    // MARK: Werkstatt: Recycler, Werkbank, Schrottkiste

    private func buildWorkshop(_ room: ModuleRoom, level: Int) {
        let s = room.side
        // Recycler-Maschine an der Außenwand
        let rz = room.consoleZ
        add(SCNBox(width: 1.2, height: 2.0, length: 1.9, chamferRadius: 0.08), material: ribMaterial, at: room.world(8.35, 1.0, rz))
        add(SCNBox(width: 0.06, height: 0.5, length: 1.1, chamferRadius: 0.02),
            material: emissive(UIColor(red: 1, green: 0.5, blue: 0.15, alpha: 1)), at: room.world(7.73, 1.0, rz))
        add(SCNBox(width: 0.1, height: 0.12, length: 1.5, chamferRadius: 0.02), material: orange, at: room.world(7.72, 1.6, rz))
        add(SCNBox(width: 0.04, height: 0.4, length: 0.5, chamferRadius: 0),
            material: screen(1, UIColor(red: 1, green: 0.6, blue: 0.2, alpha: 1)), at: room.world(7.73, 1.6 + 0.3, rz + 0.55))
        // Förderband in den Recycler
        add(SCNBox(width: 1.4, height: 0.1, length: 0.6, chamferRadius: 0.02), material: darkMetal, at: room.world(7.05, 0.75, rz))
        for i in 0..<5 {
            add(SCNCylinder(radius: 0.05, height: 0.6), material: trimDark, at: room.world(6.5 + Float(i) * 0.28, 0.72, rz))
                .eulerAngles.x = .pi / 2
        }
        colliders.append(FloorRect(x: s > 0 ? 6.3...9.0 : -9.0...(-6.3), z: (rz - 0.95)...(rz + 0.95)))

        // Werkbank an der hinteren Seitenwand
        let bz = room.roomZ.upperBound - 0.45
        add(SCNBox(width: 2.4, height: 0.08, length: 0.8, chamferRadius: 0.02), material: darkMetal, at: room.world(6.4, 0.95, bz))
        for depth: Float in [5.3, 7.5] {
            add(SCNBox(width: 0.08, height: 0.92, length: 0.7, chamferRadius: 0), material: trimDark, at: room.world(depth, 0.46, bz))
        }
        add(SCNBox(width: 0.5, height: 0.25, length: 0.35, chamferRadius: 0.05), material: orange, at: room.world(6.0, 1.12, bz))
        add(SCNBox(width: 2.2, height: 0.8, length: 0.04, chamferRadius: 0), material: darkMetal, at: room.world(6.4, 1.8, bz + 0.38))
        // Roboterarm
        add(SCNCylinder(radius: 0.12, height: 0.2), material: trimDark, at: room.world(7.0, 1.09, bz))
        let arm = add(SCNCylinder(radius: 0.05, height: 0.6), material: yellowRail, at: room.world(7.0, 1.4, bz - 0.12))
        arm.eulerAngles.x = 0.4
        colliders.append(FloorRect(x: s > 0 ? 5.1...7.7 : -7.7...(-5.1), z: (bz - 0.45)...room.roomZ.upperBound))

        // Schrottkiste vorne
        let crateZ = room.roomZ.lowerBound + 0.55
        add(SCNBox(width: 0.9, height: 0.6, length: 0.7, chamferRadius: 0.04), material: crateMaterial, at: room.world(5.2, 0.3, crateZ))
        var rng = SplitMix64(seed: 5)
        for _ in 0..<(4 + level * 2) {
            let gear = SCNTorus(ringRadius: 0.1, pipeRadius: 0.035)
            gear.ringSegmentCount = 8
            gear.pipeSegmentCount = 4
            add(gear, material: pbr(color: UIColor(red: 0.85, green: 0.55, blue: 0.38, alpha: 1), roughness: 0.4, metal: 0.9),
                at: room.world(5.2 + Float.random(in: -0.3...0.3, using: &rng), 0.63, crateZ + Float.random(in: -0.2...0.2, using: &rng)))
                .eulerAngles = SCNVector3(Float.random(in: 0...1, using: &rng), 0, Float.random(in: 0...1, using: &rng))
        }
        colliders.append(FloorRect(x: s > 0 ? 4.7...5.7 : -5.7...(-4.7), z: room.roomZ.lowerBound...(crateZ + 0.4)))

        // Glühender Recycler-Schlitz pulsiert
        let glow = SCNNode(geometry: SCNBox(width: 0.02, height: 0.4, length: 1.0, chamferRadius: 0))
        glow.geometry?.materials = [emissive(UIColor(red: 1, green: 0.7, blue: 0.3, alpha: 1))]
        glow.simdPosition = room.world(7.7, 1.0, rz)
        glow.runAction(.repeatForever(.sequence([.fadeOpacity(to: 0.3, duration: 0.8), .fadeOpacity(to: 1, duration: 0.8)])))
        dynamicRoot.addChildNode(glow)
    }

    // MARK: Hangar / EVA-Schleuse: Außenschleuse, Anzugständer, Drohne

    private func buildHangar(_ room: ModuleRoom, level: Int) {
        let s = room.side
        let z = room.consoleZ
        // EVA-Schleuse in der Außenwand (wie die Hauptschleuse, kleiner)
        let ring = SCNTube(innerRadius: 0.75, outerRadius: 1.0, height: 0.3)
        ring.radialSegmentCount = 32
        add(ring, material: orange, at: room.world(8.92, 1.25, z)).eulerAngles.z = .pi / 2
        let door = SCNCylinder(radius: 0.76, height: 0.06)
        door.radialSegmentCount = 32
        add(door, material: wallMaterial, at: room.world(8.97, 1.25, z)).eulerAngles.z = .pi / 2
        let window = SCNCylinder(radius: 0.22, height: 0.08)
        window.radialSegmentCount = 20
        let windowMat = SCNMaterial()
        windowMat.lightingModel = .constant
        windowMat.diffuse.contents = SpaceBackdrop.starfield
        windowMat.diffuse.contentsTransform = SCNMatrix4MakeScale(0.1, 0.2, 1)
        add(window, material: windowMat, at: room.world(8.93, 1.45, z)).eulerAngles.z = .pi / 2
        let hazard = hazardMaterial.copy() as! SCNMaterial
        tile(hazard, u: 4, v: 1)
        add(SCNBox(width: 0.35, height: 0.012, length: 2.0, chamferRadius: 0), material: hazard, at: room.world(8.4, 0.006, z))

        // Anzugständer an der hinteren Wand (weiße Anzüge mit Helm)
        let suit = pbr(color: UIColor(white: 0.9, alpha: 1), roughness: 0.6, metal: 0)
        let visor = pbr(color: UIColor(red: 0.85, green: 0.55, blue: 0.15, alpha: 1), roughness: 0.1, metal: 0.9)
        let suits = min(1 + level, 4)
        for i in 0..<suits {
            let depth = 5.0 + Float(i) * 0.9
            let sz = room.roomZ.upperBound - 0.4
            add(SCNCapsule(capRadius: 0.22, height: 1.1), material: suit, at: room.world(depth, 1.05, sz))
            add(SCNSphere(radius: 0.2), material: suit, at: room.world(depth, 1.78, sz))
            add(SCNBox(width: 0.24, height: 0.14, length: 0.06, chamferRadius: 0.05), material: visor, at: room.world(depth, 1.8, sz - 0.17))
            add(SCNBox(width: 0.4, height: 0.5, length: 0.2, chamferRadius: 0.04), material: ribMaterial, at: room.world(depth, 1.15, sz + 0.2))
        }
        add(SCNBox(width: 3.8, height: 0.06, length: 0.1, chamferRadius: 0), material: trimDark,
            at: room.world(6.4, 2.2, room.roomZ.upperBound - 0.1))
        colliders.append(FloorRect(x: s > 0 ? 4.6...8.8 : -8.8...(-4.6), z: (room.roomZ.upperBound - 0.7)...room.roomZ.upperBound))

        // Landeplatz mit Bergungsdrohne (schwebt)
        let pz = room.roomZ.lowerBound + 1.0
        let pad = SCNCylinder(radius: 0.6, height: 0.04)
        pad.radialSegmentCount = 24
        add(pad, material: hazard, at: room.world(7.6, 0.02, pz))
        let drone = SCNNode(geometry: SCNBox(width: 0.5, height: 0.14, length: 0.5, chamferRadius: 0.06))
        drone.geometry?.materials = [ribMaterial]
        for (dx, dz) in [(-0.3, -0.3), (0.3, -0.3), (-0.3, 0.3), (0.3, 0.3)] as [(Float, Float)] {
            let rotor = SCNNode(geometry: SCNCylinder(radius: 0.13, height: 0.02))
            rotor.geometry?.materials = [emissive(UIColor(red: 0.45, green: 0.9, blue: 1, alpha: 0.6))]
            rotor.simdPosition = [dx, 0.06, dz]
            drone.addChildNode(rotor)
        }
        drone.simdPosition = room.world(7.6, 0.9, pz)
        let bob = SCNAction.moveBy(x: 0, y: 0.12, z: 0, duration: 1.4)
        bob.timingMode = .easeInEaseOut
        drone.runAction(.repeatForever(.sequence([bob, bob.reversed()])))
        drone.runAction(.repeatForever(.rotateBy(x: 0, y: .pi * 2, z: 0, duration: 12)))
        dynamicRoot.addChildNode(drone)
        colliders.append(FloorRect(x: s > 0 ? 7.0...8.2 : -8.2...(-7.0), z: (pz - 0.6)...(pz + 0.6)))
    }

    // MARK: Reaktor: leuchtender Kern mit Ringen

    private func buildReactor(_ room: ModuleRoom, level: Int) {
        let s = room.side
        let core = room.world(7.2, 0, room.doorZ)
        let base = SCNCylinder(radius: 1.0, height: 0.4)
        base.radialSegmentCount = 24
        add(base, material: darkMetal, at: core + [0, 0.2, 0])
        let top = SCNCylinder(radius: 0.8, height: 0.3)
        top.radialSegmentCount = 24
        add(top, material: darkMetal, at: core + [0, 2.75, 0])
        let glass = SCNCylinder(radius: 0.55, height: 2.2)
        glass.radialSegmentCount = 24
        let glassMat = pbr(color: UIColor(red: 0.5, green: 0.85, blue: 1, alpha: 0.35), roughness: 0.05, metal: 0.2)
        glassMat.transparency = 0.45
        add(glass, material: glassMat, at: core + [0, 1.5, 0])
        for y: Float in [0.55, 2.5] {
            let clamp = SCNTube(innerRadius: 0.55, outerRadius: 0.72, height: 0.18)
            clamp.radialSegmentCount = 24
            add(clamp, material: orange, at: core + [0, y, 0])
        }
        // Rohre zum Boden
        for angle in stride(from: Float(0), to: 2 * .pi, by: .pi / 2) {
            let pipe = SCNCylinder(radius: 0.07, height: 2.4)
            add(pipe, material: ribMaterial, at: core + [cos(angle) * 0.85, 1.4, sin(angle) * 0.85])
        }
        colliders.append(FloorRect(x: s > 0 ? 6.1...8.3 : -8.3...(-6.1), z: (room.doorZ - 1.1)...(room.doorZ + 1.1)))
        let hazard = hazardMaterial.copy() as! SCNMaterial
        tile(hazard, u: 6, v: 1)
        let ring = SCNTube(innerRadius: 1.25, outerRadius: 1.4, height: 0.012)
        ring.radialSegmentCount = 32
        add(ring, material: hazard, at: core + [0, 0.006, 0])

        // Steuerpulte an den Seitenwänden
        for z in [room.roomZ.lowerBound + 0.45, room.roomZ.upperBound - 0.45] {
            add(SCNBox(width: 1.6, height: 0.9, length: 0.6, chamferRadius: 0.04), material: ribMaterial, at: room.world(6.0, 0.45, z))
            let deck = add(SCNBox(width: 1.4, height: 0.03, length: 0.4, chamferRadius: 0.01),
                           material: screen(level, UIColor(red: 0.4, green: 0.85, blue: 1, alpha: 1)), at: room.world(6.0, 0.95, z))
            deck.eulerAngles.x = z < room.doorZ ? 0.4 : -0.4
            colliders.append(FloorRect(x: s > 0 ? 5.1...6.9 : -6.9...(-5.1), z: (z - 0.4)...(z + 0.4)))
        }

        // Plasmasäule (pulsierend) und rotierende Energieringe
        let plasma = SCNNode(geometry: SCNCylinder(radius: 0.28, height: 2.0))
        plasma.geometry?.materials = [emissive(UIColor(red: 0.45, green: 0.95, blue: 1, alpha: 1))]
        plasma.simdPosition = core + [0, 1.5, 0]
        let pulse = SCNAction.scale(to: 1.15, duration: 0.9)
        pulse.timingMode = .easeInEaseOut
        plasma.runAction(.repeatForever(.sequence([pulse, .scale(to: 0.9, duration: 0.9)])))
        dynamicRoot.addChildNode(plasma)
        for i in 0..<max(1, level) {
            let torus = SCNTorus(ringRadius: CGFloat(0.95 + Float(i) * 0.15), pipeRadius: 0.025)
            torus.ringSegmentCount = 32
            let node = SCNNode(geometry: torus)
            node.geometry?.materials = [emissive(UIColor(red: 0.5, green: 0.9, blue: 1, alpha: 0.9))]
            node.simdPosition = core + [0, 1.2 + Float(i) * 0.4, 0]
            node.eulerAngles = SCNVector3(0.3 + Float(i) * 0.4, 0, 0.2)
            node.runAction(.repeatForever(.rotateBy(x: 0, y: .pi * 2, z: 0, duration: 4 + Double(i))))
            dynamicRoot.addChildNode(node)
        }
    }

    // MARK: Observatorium: Panoramafenster, Teleskop, Radartisch

    private func buildObservatory(_ room: ModuleRoom, level: Int) {
        let s = room.side
        // Großes Fenster in der Außenwand
        let window = SCNBox(width: 0.04, height: 1.6, length: CGFloat(room.roomLength - 1.2), chamferRadius: 0.1)
        let windowMat = SCNMaterial()
        windowMat.lightingModel = .constant
        windowMat.diffuse.contents = SpaceBackdrop.starfield
        windowMat.diffuse.contentsTransform = SCNMatrix4MakeScale(0.5, 0.35, 1)
        add(window, material: windowMat, at: room.world(8.97, 1.55, room.roomCenterZ))
        add(SCNBox(width: 0.1, height: 1.8, length: CGFloat(room.roomLength - 1.0), chamferRadius: 0.12), material: trimDark,
            at: room.world(9.0, 1.55, room.roomCenterZ))
        for z in stride(from: room.roomZ.lowerBound + 1.6, to: room.roomZ.upperBound - 1, by: 1.4) {
            add(SCNBox(width: 0.12, height: 1.6, length: 0.08, chamferRadius: 0), material: trimDark, at: room.world(8.94, 1.55, z))
        }

        // Teleskop auf Dreibein
        let tz = room.roomZ.lowerBound + 1.3
        let mount = room.world(7.4, 0, tz)
        for angle in [Float(0), 2.1, 4.2] {
            let leg = add(SCNCylinder(radius: 0.03, height: 1.2), material: trimDark,
                          at: mount + [cos(angle) * 0.25, 0.55, sin(angle) * 0.25])
            leg.eulerAngles = SCNVector3(sin(angle) * 0.35, 0, -cos(angle) * 0.35)
        }
        let tube = SCNCylinder(radius: 0.16, height: 1.5)
        tube.radialSegmentCount = 18
        add(tube, material: ribMaterial, at: mount + [s * 0.3, 1.45, 0]).eulerAngles = SCNVector3(0, 0, -s * 1.0)
        add(SCNTube(innerRadius: 0.16, outerRadius: 0.2, height: 0.12), material: orange, at: mount + [s * 0.88, 1.85, 0])
            .eulerAngles = SCNVector3(0, 0, -s * 1.0)
        colliders.append(FloorRect(x: s > 0 ? 6.9...7.9 : -7.9...(-6.9), z: (tz - 0.5)...(tz + 0.5)))

        // Radartisch (Sensor-Scan)
        let rz = room.roomZ.upperBound - 1.6
        let table = SCNCylinder(radius: 0.75, height: 0.85)
        table.radialSegmentCount = 24
        add(table, material: darkMetal, at: room.world(6.7, 0.425, rz))
        let face = SCNCylinder(radius: 0.68, height: 0.02)
        face.radialSegmentCount = 32
        add(face, material: screen(4, UIColor(red: 0.35, green: 1, blue: 0.5, alpha: 1)), at: room.world(6.7, 0.86, rz))
        colliders.append(FloorRect(x: s > 0 ? 5.9...7.5 : -7.5...(-5.9), z: (rz - 0.8)...(rz + 0.8)))
        let sweep = SCNNode(geometry: SCNBox(width: 0.65, height: 0.01, length: 0.03, chamferRadius: 0))
        sweep.geometry?.materials = [emissive(UIColor(red: 0.4, green: 1, blue: 0.55, alpha: 1))]
        sweep.pivot = SCNMatrix4MakeTranslation(-0.325, 0, 0)
        sweep.simdPosition = room.world(6.7, 0.88, rz)
        sweep.runAction(.repeatForever(.rotateBy(x: 0, y: .pi * 2, z: 0, duration: 3)))
        dynamicRoot.addChildNode(sweep)

        // Sessel vor dem Fenster
        let chair = room.world(7.6, 0, room.consoleZ - 1.15)
        add(SCNCylinder(radius: 0.05, height: 0.45), material: trimDark, at: chair + [0, 0.25, 0])
        add(SCNBox(width: 0.55, height: 0.12, length: 0.55, chamferRadius: 0.05), material: fabric, at: chair + [0, 0.5, 0])
        add(SCNBox(width: 0.1, height: 0.7, length: 0.55, chamferRadius: 0.05), material: fabric, at: chair + [-s * 0.27, 0.88, 0])
        colliders.append(FloorRect(x: s > 0 ? 7.25...7.95 : -7.95...(-7.25), z: (chair.z - 0.35)...(chair.z + 0.35)))
        _ = level
    }
}

private extension UIColor {
    func blended(with other: UIColor, amount: CGFloat) -> UIColor {
        var (r1, g1, b1, a1): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        var (r2, g2, b2, a2): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        other.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(red: r1 + (r2 - r1) * amount, green: g1 + (g2 - g1) * amount,
                       blue: b1 + (b2 - b1) * amount, alpha: 1)
    }
}
