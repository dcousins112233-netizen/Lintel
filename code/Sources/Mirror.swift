@preconcurrency import AVFoundation
import SwiftUI

/// The camera, only while the Mirror page is showing. Nothing is recorded, saved or sent.
@MainActor
final class Mirror: ObservableObject {
    enum State: Equatable { case off, denied, missing, starting, on }
    @Published var state = State.off
    @Published private(set) var cameras: [AVCaptureDevice] = []
    @Published private(set) var current: String?

    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "local.lintel.mirror", qos: .userInitiated)
    private var viewers = 0

    /// Starts if macOS has already said yes. Otherwise waits for a click.
    func begin() {
        viewers += 1
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: if viewers == 1 { start() }
        case .notDetermined: state = .off
        default: state = .denied
        }
    }

    func end() {
        viewers = max(0, viewers - 1)
        guard viewers == 0 else { return }
        queue.async { [session] in
            session.stopRunning()
            // Letting go of the camera turns its light off.
            session.inputs.forEach(session.removeInput)
        }
        if state == .on || state == .starting { state = .off }
    }

    func ask() {
        AVCaptureDevice.requestAccess(for: .video) { allowed in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if !allowed { self.state = .denied } else if self.viewers > 0 { self.start() }
                }
            }
        }
    }

    func use(_ camera: AVCaptureDevice) { if camera.uniqueID != current { start(camera) } }

    private func start(_ wanted: AVCaptureDevice? = nil) {
        cameras = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external], mediaType: .video, position: .unspecified).devices
        guard let camera = wanted ?? cameras.first(where: { $0.uniqueID == current }) ?? cameras.first else { state = .missing; return }
        state = .starting
        current = camera.uniqueID
        queue.async { [session] in
            session.beginConfiguration()
            session.inputs.forEach(session.removeInput)
            let input = try? AVCaptureDeviceInput(device: camera), works = input.map(session.canAddInput) ?? false
            if let input, works { session.addInput(input) }
            session.commitConfiguration()
            if works { session.startRunning() }
            let running = works && session.isRunning
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    // The page may have closed meanwhile. end() has then already queued the stop.
                    if self.viewers > 0, self.current == camera.uniqueID { self.state = running ? .on : .missing }
                }
            }
        }
    }
}

struct MirrorView: View {
    @ObservedObject var mirror: Mirror
    let ink: Color
    let still: Bool

    var body: some View {
        Group {
            switch mirror.state {
            case .off:
                EmptyPage(symbol: "web.camera.fill", title: "Check yourself before a call", detail: "The camera is on only while this page is open. Nothing is recorded or sent.",
                          ink: ink, still: still, button: "Turn On", action: mirror.ask)
            case .denied:
                EmptyPage(symbol: "web.camera.fill", title: "Camera access is off", detail: "Turn on Lintel under Camera to use the mirror.",
                          ink: ink, still: still, button: "Open Settings") { PrivacySettings.open("Privacy_Camera") }
            case .missing:
                EmptyPage(symbol: "web.camera.fill", title: "No camera available", detail: "Another app may be using it, or none is connected.", ink: ink, still: still)
            case .starting, .on: picture
            }
        }
        .foregroundStyle(ink)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear { mirror.begin() }
        .onDisappear { mirror.end() }
    }

    private var picture: some View {
        HStack(spacing: 14) {
            ZStack {
                Color.black
                CameraPreview(session: mirror.session, isOn: mirror.state == .on, camera: mirror.current).opacity(mirror.state == .on ? 1 : 0)
            }
            .frame(width: 270)
            .clipShape(.rect(cornerRadius: 14, style: .continuous))
            .animation(still ? nil : .easeOut(duration: 0.25), value: mirror.state)
            .accessibilityLabel("Mirror")
            VStack(alignment: .leading, spacing: 6) {
                Text("Mirror").font(.system(size: 14, weight: .semibold))
                Text("Only you see this. It turns off when you leave.").font(.system(size: 11.5, weight: .medium)).opacity(0.85).fixedSize(horizontal: false, vertical: true)
                if mirror.cameras.count > 1 {
                    Menu(mirror.cameras.first { $0.uniqueID == mirror.current }?.localizedName ?? "Camera") {
                        ForEach(mirror.cameras, id: \.uniqueID) { camera in Button(camera.localizedName) { mirror.use(camera) } }
                    }
                    .font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(9)
    }
}

/// Flipped left to right, like a real mirror.
private struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession
    /// Changes to these bring a new connection, which needs flipping again.
    let isOn: Bool
    let camera: String?

    func makeNSView(context: Context) -> NSView {
        let view = NSView(), layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        view.layer = layer
        view.wantsLayer = true
        flip(layer)
        return view
    }

    /// The connection only exists once a camera has been added.
    func updateNSView(_ view: NSView, context: Context) { if let layer = view.layer as? AVCaptureVideoPreviewLayer { flip(layer) } }

    private func flip(_ layer: AVCaptureVideoPreviewLayer) {
        guard let connection = layer.connection, connection.isVideoMirroringSupported else { return }
        connection.automaticallyAdjustsVideoMirroring = false
        connection.isVideoMirrored = true
    }
}
