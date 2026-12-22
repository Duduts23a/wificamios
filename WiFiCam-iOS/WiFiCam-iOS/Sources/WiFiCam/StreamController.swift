import Foundation
import SwiftUI
import AVFoundation
import UIKit

@MainActor
final class StreamController: ObservableObject {
    @Published var settings: StreamSettings = StreamSettings.load() {
        didSet { settings.save() }
    }
    @Published private(set) var isStreaming = false
    @Published private(set) var statusText = "Menyiapkan kamera..."
    @Published private(set) var urls: [String] = []
    @Published private(set) var clientCount = 0
    @Published private(set) var statsText = ""
    @Published private(set) var logLines: [String] = []
    @Published private(set) var torchOn = false
    @Published private(set) var cameraReady = false
    @Published private(set) var hot = false
    @Published var errorMessage: String?

    private let pipeline = StreamPipeline()
    private var statsTimer: Timer?
    private var formatSummary = ""

    var session: AVCaptureSession { pipeline.camera.session }
    var hasTorch: Bool { pipeline.camera.hasTorch }

    init() {
        pipeline.onLog = { [weak self] msg in
            Task { @MainActor in self?.log(msg) }
        }
        pipeline.onClients = { [weak self] n in
            Task { @MainActor in self?.clientCount = n }
        }
        pipeline.onFailure = { [weak self] msg in
            Task { @MainActor in
                self?.log(msg)
                self?.errorMessage = msg
                self?.stop()
            }
        }
    }

    // MARK: Preview

    func preparePreview() async {
        let granted = await AVCaptureDevice.requestAccess(for: .video)
        guard granted else {
            statusText = "Izin kamera ditolak"
            errorMessage = "Izin kamera ditolak. Buka Pengaturan iPhone > WiFiCam > Kamera, lalu aktifkan."
            return
        }
        applySettingsToPreview()
    }

    func applySettingsToPreview() {
        guard !isStreaming else { return }
        do {
            formatSummary = try pipeline.startPreview(settings)
            cameraReady = true
            statusText = "Siap  \(formatSummary)  \(settings.bitrateKbps / 1000)Mbps  \(settings.codec.shortName)"
            refreshURLs()
        } catch {
            cameraReady = false
            statusText = "Kamera gagal"
            errorMessage = error.localizedDescription
        }
    }

    // MARK: Stream

    func toggle() {
        if isStreaming { stop() } else { start() }
    }

    func start() {
        guard !isStreaming, cameraReady else { return }
        do {
            formatSummary = try pipeline.start(settings)
        } catch {
            errorMessage = error.localizedDescription
            log("gagal mulai: \(error.localizedDescription)")
            pipeline.stop()
            return
        }
        isStreaming = true
        UIApplication.shared.isIdleTimerDisabled = true
        refreshURLs()
        statusText = "Streaming  \(formatSummary)  \(settings.bitrateKbps / 1000)Mbps  \(settings.codec.shortName)"
        log("start \(formatSummary) \(settings.bitrateKbps)kbps \(settings.codec.shortName) port=\(settings.port)")
        statsTimer?.invalidate()
        statsTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func stop() {
        guard isStreaming else { return }
        statsTimer?.invalidate()
        statsTimer = nil
        pipeline.stop()
        isStreaming = false
        clientCount = 0
        statsText = ""
        UIApplication.shared.isIdleTimerDisabled = false
        log("stop")
        applySettingsToPreview()
    }

    func scenePhaseActive() {
        pipeline.resume()
        if !isStreaming { applySettingsToPreview() }
    }

    func toggleTorch() {
        let target = !torchOn
        if pipeline.camera.setTorch(target) { torchOn = target }
    }

    func flipCamera() {
        guard !isStreaming else { return }
        settings.useFrontCamera.toggle()
        torchOn = false
        applySettingsToPreview()
    }

    // MARK: Internal

    private func tick() {
        guard isStreaming else { return }
        let s = pipeline.stats()
        statsText = String(format: "%.0f fps  %.1f Mbps  klien %ld  drop %ld", s.fps, s.mbps, s.clients, s.drops)
        let state = ProcessInfo.processInfo.thermalState
        hot = (state == .serious || state == .critical)
    }

    private func refreshURLs() {
        let ips = NetworkInfo.ipv4Addresses()
        urls = ips.map { "rtsp://\($0):\(settings.port)/live" }
    }

    func log(_ msg: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        logLines.append("\(f.string(from: Date()))  \(msg)")
        if logLines.count > 120 { logLines.removeFirst(logLines.count - 120) }
    }

    func logText() -> String {
        logLines.joined(separator: "\n")
    }
}
