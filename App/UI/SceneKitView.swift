import SceneKit
import SwiftUI

/// Minimaler SCNView-Wrapper. Eingaben laufen über SwiftUI-Gesten darüber,
/// daher ist die Interaktion des SCNView selbst deaktiviert.
struct SceneKitView: UIViewRepresentable {
    let scene: SCNScene
    let pointOfView: SCNNode

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView(frame: .zero)
        view.scene = scene
        view.pointOfView = pointOfView
        view.rendersContinuously = true
        view.isPlaying = true
        view.preferredFramesPerSecond = 120
        view.antialiasingMode = .multisampling2X
        view.backgroundColor = .black
        view.isUserInteractionEnabled = false
        view.isJitteringEnabled = false
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        if view.scene !== scene { view.scene = scene }
        if view.pointOfView !== pointOfView { view.pointOfView = pointOfView }
    }

    static func dismantleUIView(_ view: SCNView, coordinator: ()) {
        view.isPlaying = false
        view.scene = nil
    }
}
