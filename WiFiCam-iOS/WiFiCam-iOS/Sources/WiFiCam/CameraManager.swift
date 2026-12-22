import AVFoundation
import CoreMedia

final class CameraManager: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    enum CameraError: LocalizedError {
        case noCamera
        case cannotAddInput
        case cannotAddOutput
        case noFormat

        var errorDescription: String? {
            switch self {
            case .noCamera: return "Kamera tidak ditemukan di perangkat ini."
            case .cannotAddInput: return "Input kamera tidak bisa dipakai."
            case .cannotAddOutput: return "Output video tidak bisa dipakai."
            case .noFormat: return "Tidak ada format kamera yang cocok."
            }
        }
    }

    let session = AVCaptureSession()
    var onFrame: ((CVPixelBuffer, CMTime) -> Void)?

    private let output = AVCaptureVideoDataOutput()
    private let frameQueue = DispatchQueue(label: "wificam.camera.frames", qos: .userInitiated)
    private let sessionQueue = DispatchQueue(label: "wificam.camera.session")
    private var device: AVCaptureDevice?

    var isRunning: Bool { session.isRunning }
    var hasTorch: Bool { device?.hasTorch ?? false }

    /// Menyusun ulang kamera sesuai pengaturan. Mengembalikan ringkasan format yang dipakai, mis. "1920x1080 @30fps".
    @discardableResult
    func configure(_ s: StreamSettings) throws -> String {
        session.beginConfiguration()
        do {
            try buildGraph(s)
        } catch {
            session.commitConfiguration()
            throw error
        }
        session.commitConfiguration()
        let summary = try applyFormat(s)
        applyConnection(s)
        return summary
    }

    private func buildGraph(_ s: StreamSettings) throws {
        for input in session.inputs { session.removeInput(input) }
        for out in session.outputs { session.removeOutput(out) }

        let position: AVCaptureDevice.Position = s.useFrontCamera ? .front : .back
        guard let dev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position) else {
            throw CameraError.noCamera
        }
        let input = try AVCaptureDeviceInput(device: dev)
        guard session.canAddInput(input) else { throw CameraError.cannotAddInput }
        session.addInput(input)

        output.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        ]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: frameQueue)
        guard session.canAddOutput(output) else { throw CameraError.cannotAddOutput }
        session.addOutput(output)
        device = dev
    }

    private func applyFormat(_ s: StreamSettings) throws -> String {
        guard let dev = device else { throw CameraError.noCamera }
        let wantW = s.resolution.width
        let wantH = s.resolution.height
        let wantFps = Double(s.fps)

        func supports(_ f: AVCaptureDevice.Format, fps: Double) -> Bool {
            f.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= fps && fps <= $0.maxFrameRate }
        }
        func isVideoRange(_ f: AVCaptureDevice.Format) -> Bool {
            CMFormatDescriptionGetMediaSubType(f.formatDescription) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        }

        var best: AVCaptureDevice.Format?
        for f in dev.formats {
            let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
            guard Int(d.width) == wantW, Int(d.height) == wantH, supports(f, fps: wantFps) else { continue }
            if best == nil || isVideoRange(f) { best = f }
            if isVideoRange(f) { break }
        }

        var fps = wantFps
        if best == nil {
            // Fallback: resolusi terdekat yang mendukung fps tersebut, kalau tidak ada pakai fps tertinggi yang ada
            var candidates = dev.formats.filter { supports($0, fps: wantFps) && isVideoRange($0) }
            if candidates.isEmpty {
                candidates = dev.formats.filter { isVideoRange($0) }
            }
            candidates.sort {
                let a = CMVideoFormatDescriptionGetDimensions($0.formatDescription)
                let b = CMVideoFormatDescriptionGetDimensions($1.formatDescription)
                return abs(Int(a.width) - wantW) < abs(Int(b.width) - wantW)
            }
            best = candidates.first
            if let f = best, !supports(f, fps: wantFps) {
                fps = f.videoSupportedFrameRateRanges.map { $0.maxFrameRate }.max() ?? 30
            }
        }
        guard let format = best else { throw CameraError.noFormat }

        try dev.lockForConfiguration()
        dev.activeFormat = format
        let duration = CMTime(value: 1, timescale: CMTimeScale(fps.rounded()))
        dev.activeVideoMinFrameDuration = duration
        dev.activeVideoMaxFrameDuration = duration
        if dev.isFocusModeSupported(.continuousAutoFocus) { dev.focusMode = .continuousAutoFocus }
        if dev.isExposureModeSupported(.continuousAutoExposure) { dev.exposureMode = .continuousAutoExposure }
        dev.unlockForConfiguration()

        let d = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        return "\(d.width)x\(d.height) @\(Int(fps.rounded()))fps"
    }

    private func applyConnection(_ s: StreamSettings) {
        guard let conn = output.connection(with: .video) else { return }
        let angle: CGFloat = s.portrait ? 90 : 0
        if conn.isVideoRotationAngleSupported(angle) { conn.videoRotationAngle = angle }
        if conn.isVideoStabilizationSupported { conn.preferredVideoStabilizationMode = .off }
    }

    func start() {
        sessionQueue.async { [session] in
            if !session.isRunning { session.startRunning() }
        }
    }

    func stop() {
        sessionQueue.async { [session] in
            if session.isRunning { session.stopRunning() }
        }
    }

    @discardableResult
    func setTorch(_ on: Bool) -> Bool {
        guard let dev = device, dev.hasTorch else { return false }
        do {
            try dev.lockForConfiguration()
            dev.torchMode = on ? .on : .off
            dev.unlockForConfiguration()
            return true
        } catch {
            return false
        }
    }

    // MARK: AVCaptureVideoDataOutputSampleBufferDelegate

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        onFrame?(pixelBuffer, CMSampleBufferGetPresentationTimeStamp(sampleBuffer))
    }
}
