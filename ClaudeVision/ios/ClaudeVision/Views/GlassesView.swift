import SwiftUI
import RealityKit
import Combine

/// The 3D glasses. A `glasses.usdz` in Files → On My iPhone → Argos replaces the bundled model.
/// `yaw` is read every frame.
struct GlassesModelView: UIViewRepresentable {
    let yaw: (Date) -> Float

    static var modelURL: URL? {
        let own = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("glasses.usdz")
        return FileManager.default.fileExists(atPath: own.path) ? own : Bundle.main.url(forResource: "glasses", withExtension: "usdz")
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> ARView {
        let view = ARView(frame: .zero, cameraMode: .nonAR, automaticallyConfigureSession: false)
        view.environment.background = .color(.clear)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false

        let pivot = Entity()
        if let url = Self.modelURL, let model = try? Entity.load(contentsOf: url) {
            // Any size or origin: center it and make it one unit wide.
            let bounds = model.visualBounds(relativeTo: nil)
            let scale = 1 / max(bounds.extents.x, 0.0001)
            model.scale *= scale
            model.position -= bounds.center * scale
            pivot.addChild(model)
        }

        let camera = PerspectiveCamera()
        camera.camera.fieldOfViewInDegrees = 30
        camera.look(at: .zero, from: [0, 0.3, 1.45], relativeTo: nil)

        let key = DirectionalLight()
        key.light.intensity = 3500
        key.look(at: .zero, from: [1, 1.5, 2], relativeTo: nil)
        let rim = DirectionalLight()
        rim.light.intensity = 2500
        rim.look(at: .zero, from: [-1.5, 1, -1], relativeTo: nil)

        let anchor = AnchorEntity(world: .zero)
        for child in [pivot, camera, key, rim] { anchor.addChild(child) }
        view.scene.addAnchor(anchor)

        context.coordinator.yaw = yaw
        context.coordinator.update = view.scene.subscribe(to: SceneEvents.Update.self) { [weak pivot, coordinator = context.coordinator] _ in
            pivot?.orientation = simd_quatf(angle: coordinator.yaw(Date()), axis: [0, 1, 0])
        }
        return view
    }

    func updateUIView(_ view: ARView, context: Context) {
        context.coordinator.yaw = yaw
    }

    final class Coordinator {
        var yaw: (Date) -> Float = { _ in 0 }
        var update: (any Cancellable)?
    }
}

/// The glasses do one full turn in the middle of their banner, settle in its top right
/// corner and keep swaying. Tap to replay.
struct GlassesBanner: View {
    @Binding var settled: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()
    private static let turn: TimeInterval = 1.4

    var body: some View {
        GeometryReader { proxy in
            model
                .frame(width: 280, height: 150)
                .scaleEffect(settled ? 0.5 : 1)
                .position(settled ? CGPoint(x: proxy.size.width - 70, y: 38) : CGPoint(x: proxy.size.width / 2, y: 190))
                .allowsHitTesting(false)
            Button {
                UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                play()
            } label: { Color.clear }
                .frame(width: 140, height: 76)
                .position(x: proxy.size.width - 70, y: 38)
                .accessibilityLabel("Rejouer l'animation des lunettes")
        }
        .onAppear { if !settled { play() } }
    }

    @ViewBuilder private var model: some View {
        // RealityKit crashes in the simulator of the GPU-less Intel machines that take the CI screenshots.
        #if targetEnvironment(simulator) && arch(x86_64)
        Image(systemName: "eyeglasses").font(.system(size: 110, weight: .thin)).foregroundStyle(Theme.blue)
        #else
        GlassesModelView(yaw: yaw)
        #endif
    }

    private func play() {
        guard !reduceMotion else {
            settled = true
            return
        }
        start = Date()
        settled = false
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.turn) {
            withAnimation(.spring(duration: 1.1, bounce: 0.15)) { settled = true }
        }
    }

    private var yaw: (Date) -> Float {
        let start = start, reduceMotion = reduceMotion
        return { now in
            guard !reduceMotion else { return 0 }
            let t = now.timeIntervalSince(start)
            if t < Self.turn {
                let p = t / Self.turn
                return Float(p * p * (3 - 2 * p)) * 2 * .pi
            }
            return Float(sin((t - Self.turn) * 1.3)) * 0.3
        }
    }
}
