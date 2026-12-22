import Foundation
import AVFoundation

/// Merangkai kamera -> encoder -> server RTSP. Sengaja BUKAN @MainActor supaya callback dari thread kamera/encoder
/// tidak terkena aturan isolasi actor. Semua callback ke UI dikirim lewat DispatchQueue.main.
final class StreamPipeline {
    struct Stats {
        var fps: Double = 0
        var mbps: Double = 0
        var clients = 0
        var drops = 0
    }

    let camera = CameraManager()
    var onLog: ((String) -> Void)?
    var onClients: ((Int) -> Void)?
    var onFailure: ((String) -> Void)?

    private(set) var isStreaming = false

    private var encoder: VideoEncoder?
    private let serverLock = NSLock()
    private var server: RtspServer?
    private var settings = StreamSettings()
    private var lastStatsNs = DispatchTime.now().uptimeNanoseconds
    private var restarting = false
    private var serverFailures = 0

    // MARK: Preview

    @discardableResult
    func startPreview(_ s: StreamSettings) throws -> String {
        let summary = try camera.configure(s)
        camera.start()
        return summary
    }

    // MARK: Streaming

    @discardableResult
    func start(_ s: StreamSettings) throws -> String {
        guard !isStreaming else { return "" }
        serverFailures = 0
        settings = s
        let summary = try camera.configure(s)

        let enc = VideoEncoder(codec: s.codec, bitrateKbps: s.bitrateKbps, fps: s.fps)
        enc.onError = { [weak self] msg in self?.post { self?.onLog?("encoder: \(msg)") } }
        enc.onEncoded = { [weak self] frame in
            self?.currentServer()?.pushFrame(frame)
        }
        encoder = enc

        try launchServer(enc)

        camera.onFrame = { [weak enc] pb, pts in enc?.encode(pb, pts: pts) }
        camera.start()
        isStreaming = true
        lastStatsNs = DispatchTime.now().uptimeNanoseconds
        return summary
    }

    func stop() {
        isStreaming = false
        camera.onFrame = nil
        encoder?.onEncoded = nil
        encoder?.stop()
        encoder = nil
        setServer(nil)?.stop()
    }

    /// Dipanggil saat app kembali aktif: iOS bisa menghentikan kamera dan jaringan saat app di background.
    func resume() {
        guard isStreaming else { return }
        if !camera.isRunning { camera.start() }
        encoder?.forceKeyFrame()
        if currentServer()?.isReady != true { restartServer() }
    }

    func stats() -> Stats {
        var st = Stats()
        let now = DispatchTime.now().uptimeNanoseconds
        let dt = max(0.001, Double(now - lastStatsNs) / 1_000_000_000.0)
        lastStatsNs = now
        if let e = encoder {
            let r = e.takeStats()
            st.fps = Double(r.frames) / dt
            st.mbps = Double(r.bytes) * 8.0 / dt / 1_000_000.0
        }
        if let s = currentServer() {
            let ss = s.stats()
            st.clients = ss.clients
            st.drops = ss.drops
        }
        return st
    }

    // MARK: Server

    private func currentServer() -> RtspServer? {
        serverLock.lock()
        defer { serverLock.unlock() }
        return server
    }

    @discardableResult
    private func setServer(_ s: RtspServer?) -> RtspServer? {
        serverLock.lock()
        let old = server
        server = s
        serverLock.unlock()
        return old
    }

    private func launchServer(_ enc: VideoEncoder) throws {
        let srv = try RtspServer(
            port: settings.port,
            codec: settings.codec,
            streamName: "WiFiCam \(settings.deviceName)",
            bitrateKbps: settings.bitrateKbps
        )
        srv.paramsProvider = { [weak enc] in enc?.currentParams() }
        srv.requestKeyFrame = { [weak enc] in enc?.forceKeyFrame() }
        srv.onLog = { [weak self] msg in self?.post { self?.onLog?(msg) } }
        srv.onClientCount = { [weak self] n in self?.post { self?.onClients?(n) } }
        srv.onFailure = { [weak self] msg in
            self?.post {
                guard let self = self else { return }
                self.onLog?(msg)
                self.serverFailures += 1
                if self.serverFailures > 3 {
                    self.onFailure?("Server RTSP gagal berulang. Port \(self.settings.port) mungkin dipakai aplikasi lain.")
                } else {
                    self.restartServer()
                }
            }
        }
        try srv.start()
        setServer(srv)?.stop()
    }

    private func restartServer() {
        guard isStreaming, !restarting, let enc = encoder else { return }
        restarting = true
        onLog?("server RTSP dimulai ulang")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self = self else { return }
            self.restarting = false
            guard self.isStreaming else { return }
            do {
                try self.launchServer(enc)
            } catch {
                self.onFailure?("Server RTSP tidak bisa dimulai: \(error.localizedDescription)")
            }
        }
    }

    private func post(_ f: @escaping () -> Void) {
        DispatchQueue.main.async(execute: f)
    }
}
