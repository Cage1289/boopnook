import AppKit
@preconcurrency import AVFoundation

/// The front camera, shown and never kept: there is no output to record from.
@MainActor
public enum CameraFeed {
    public enum Status: Sendable { case ready, unasked, refused, missing }

    public static func status() -> Status {
        // Asking without the reason in Info.plist would end the process.
        guard Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") != nil,
              AVCaptureDevice.default(for: .video) != nil else { return .missing }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return .ready
        case .notDetermined: return .unasked
        default: return .refused
        }
    }

    public static func ask(_ then: @escaping @MainActor () -> Void) {
        guard status() == .unasked else { return SystemPanes.open("Privacy_Camera") }
        AVCaptureDevice.requestAccess(for: .video) { _ in Task { @MainActor in then() } }
    }
}

/// Runs the camera only while it is in a window.
public final class CameraView: NSView {
    /// Starting and stopping block, so they happen away from the main thread.
    private final class Feed: @unchecked Sendable {
        let session = AVCaptureSession()
        private let queue = DispatchQueue(label: "rim.camera")

        func run(_ on: Bool) {
            queue.async { [self] in
                if on, session.inputs.isEmpty, let camera = AVCaptureDevice.default(for: .video),
                   let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) {
                    session.sessionPreset = .high
                    session.addInput(input)
                }
                if on, !session.isRunning { session.startRunning() }
                if !on, session.isRunning { session.stopRunning() }
            }
        }
    }

    private let feed = Feed()

    public override init(frame: NSRect) {
        super.init(frame: frame)
        let preview = AVCaptureVideoPreviewLayer(session: feed.session)
        preview.videoGravity = .resizeAspectFill
        if let connection = preview.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true
        }
        layer = preview
        wantsLayer = true
    }

    @available(*, unavailable) public required init?(coder: NSCoder) { fatalError("not used") }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        feed.run(window != nil)
    }

    public func stop() { feed.run(false) }
}
