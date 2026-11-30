import Testing
import simd
@testable import AstraCore

@Suite("PlaneMovementController")
struct MovementTests {
    @Test func forwardSpeedRampsUpWithDistance() {
        let controller = PlaneMovementController()
        let start = controller.state.forwardSpeed
        for _ in 0..<(60 * 120) {
            controller.update(deltaTime: 1.0 / 60.0, input: .none)
        }
        #expect(controller.state.forwardSpeed > start * 2)
        #expect(controller.state.distance > 3_000)
    }

    @Test func positionStaysInsidePlane() {
        let controller = PlaneMovementController()
        for _ in 0..<(60 * 5) {
            controller.update(deltaTime: 1.0 / 60.0, input: .direction(SIMD2(1, -1)))
        }
        let half = controller.tuning.planeHalfExtents
        #expect(controller.state.position.x == half.x)
        #expect(controller.state.position.y == -half.y)
        #expect(controller.state.velocity.x <= 0)
    }

    @Test func movementIsFrameRateIndependent() {
        func simulate(fps: Int) -> PlayerState {
            let controller = PlaneMovementController()
            for _ in 0..<fps {
                controller.update(deltaTime: 1 / Float(fps), input: .direction(SIMD2(0.6, 0.3)))
            }
            return controller.state
        }
        let slow = simulate(fps: 30)
        let fast = simulate(fps: 120)
        #expect(simd_distance(slow.position, fast.position) < 0.2)
        #expect(abs(slow.distance - fast.distance) < 0.5)
    }

    @Test func targetModeConvergesOnTarget() {
        let controller = PlaneMovementController()
        for _ in 0..<120 {
            controller.update(deltaTime: 1.0 / 60.0, input: .target(SIMD2(2, -1.5)))
        }
        #expect(simd_distance(controller.state.position, SIMD2(2, -1.5)) < 0.05)
    }

    @Test func upgradesIncreaseBaseSpeed() {
        var loadout = RunLoadout()
        loadout.forwardSpeedMultiplier = 1.3
        #expect(PlaneMovementController(loadout: loadout).baseForwardSpeed
            > PlaneMovementController().baseForwardSpeed)
    }
}
