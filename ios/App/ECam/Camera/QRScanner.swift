import AVFoundation
import Foundation

/// Scans QR codes with a dedicated capture session (metadata output only; no
/// photo output, so nothing is ever captured or stored).
///
/// Thread safety: session changes are confined to `sessionQueue`. Delegate
/// callbacks are delivered on the main queue.
final class QRScanner: NSObject, AVCaptureMetadataOutputObjectsDelegate, @unchecked Sendable {
    let session = AVCaptureSession()

    private let sessionQueue = DispatchQueue(label: "ecam.qr.session")
    private var isConfigured = false
    private let onCode: @MainActor (String) -> Void

    init(onCode: @escaping @MainActor (String) -> Void) {
        self.onCode = onCode
    }

    /// Starts scanning. `completion` reports whether a camera was available.
    func start(completion: @escaping @Sendable (Bool) -> Void) {
        sessionQueue.async { [self] in
            if !isConfigured {
                isConfigured = configure()
            }
            if isConfigured && !session.isRunning {
                session.startRunning()
            }
            completion(isConfigured)
        }
    }

    func stop() {
        sessionQueue.async { [self] in
            if session.isRunning {
                session.stopRunning()
            }
        }
    }

    private func configure() -> Bool {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: device)
        else { return false }

        let output = AVCaptureMetadataOutput()
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        guard session.canAddInput(input), session.canAddOutput(output) else { return false }
        session.addInput(input)
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = [.qr]
        return true
    }

    func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard let code = metadataObjects
            .compactMap({ $0 as? AVMetadataMachineReadableCodeObject })
            .first(where: { $0.type == .qr })?
            .stringValue
        else { return }
        MainActor.assumeIsolated {
            onCode(code)
        }
    }
}
