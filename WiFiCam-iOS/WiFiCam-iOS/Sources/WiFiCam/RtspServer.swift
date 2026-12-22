import Foundation
import Network

/// Server RTSP minimal (TCP interleaved saja), kompatibel dengan OBS (Media Source) dan VLC.
/// Perilaku disamakan dengan versi Android: client yang tidak membaca > 5 detik ditutup, frame yang menumpuk dibuang
/// sampai keyframe berikutnya.
final class RtspServer {
    struct Stats {
        var clients = 0
        var drops = 0
        var sentBytes = 0
    }

    var paramsProvider: (() -> VideoParams?)?
    var requestKeyFrame: (() -> Void)?
    var onLog: ((String) -> Void)?
    var onClientCount: ((Int) -> Void)?
    var onFailure: ((String) -> Void)?

    private(set) var isReady = false

    fileprivate let queue = DispatchQueue(label: "wificam.rtsp")
    fileprivate let codec: Codec
    fileprivate let streamName: String
    fileprivate let maxInflightBytes: Int
    fileprivate var dropCount = 0
    fileprivate var sentBytes = 0

    private let port: UInt16
    private let maxClients: Int
    private var listener: NWListener?
    private var clients: [ObjectIdentifier: Client] = [:]
    private var watchdog: DispatchSourceTimer?

    enum ServerError: LocalizedError {
        case badPort
        var errorDescription: String? { "Port tidak valid (pakai 1024-65535)." }
    }

    init(port: Int, codec: Codec, streamName: String, bitrateKbps: Int, maxClients: Int = 2) throws {
        guard (1024...65535).contains(port) else { throw ServerError.badPort }
        self.port = UInt16(port)
        self.codec = codec
        self.streamName = streamName
        self.maxClients = maxClients
        self.maxInflightBytes = max(300_000, bitrateKbps * 1000 / 8 / 2)
    }

    func start() throws {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        let params = NWParameters(tls: nil, tcp: tcp)
        params.allowLocalEndpointReuse = true

        guard let p = NWEndpoint.Port(rawValue: port) else { throw ServerError.badPort }
        let l = try NWListener(using: params, on: p)
        l.stateUpdateHandler = { [weak self] state in
            guard let self = self else { return }
            switch state {
            case .ready:
                self.isReady = true
                self.log("server aktif di port \(self.port)")
            case .failed(let err):
                self.isReady = false
                self.onFailure?("Server RTSP gagal: \(err)")
            case .cancelled:
                self.isReady = false
            default:
                break
            }
        }
        l.newConnectionHandler = { [weak self] conn in
            self?.accept(conn)
        }
        listener = l
        l.start(queue: queue)

        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 1, repeating: 1)
        t.setEventHandler { [weak self] in self?.checkStalls() }
        t.resume()
        watchdog = t
    }

    func stop() {
        queue.async { [weak self] in
            guard let self = self else { return }
            self.watchdog?.cancel()
            self.watchdog = nil
            self.listener?.cancel()
            self.listener = nil
            for c in Array(self.clients.values) { c.close("server berhenti") }
            self.clients.removeAll()
            self.isReady = false
            self.log("server berhenti")
        }
    }

    func pushFrame(_ frame: EncodedFrame) {
        queue.async { [weak self] in
            guard let self = self else { return }
            for c in self.clients.values where c.playing {
                c.send(frame)
            }
        }
    }

    func stats() -> Stats {
        queue.sync {
            Stats(clients: clients.count, drops: dropCount, sentBytes: sentBytes)
        }
    }

    // MARK: Internal

    fileprivate func log(_ msg: String) {
        onLog?(msg)
    }

    fileprivate func notifyClientCount() {
        onClientCount?(clients.count)
    }

    fileprivate func remove(_ c: Client) {
        clients.removeValue(forKey: ObjectIdentifier(c))
        notifyClientCount()
    }

    private func accept(_ conn: NWConnection) {
        if clients.count >= maxClients {
            log("koneksi ditolak: sudah \(maxClients) client")
            let msg = "RTSP/1.0 503 Service Unavailable\r\nCSeq: 0\r\nRetry-After: 3\r\n\r\n"
            conn.start(queue: queue)
            conn.send(content: Data(msg.utf8), completion: .contentProcessed { _ in conn.cancel() })
            return
        }
        let c = Client(conn: conn, server: self)
        clients[ObjectIdentifier(c)] = c
        notifyClientCount()
        c.start()
    }

    private func checkStalls() {
        let now = DispatchTime.now().uptimeNanoseconds
        for c in Array(clients.values) where c.playing && c.inflight > 0 {
            if (now - c.lastProgressNs) / 1_000_000 > 5000 {
                c.close("write macet > 5000ms")
            }
        }
    }

    // MARK: Client

    fileprivate final class Client {
        let conn: NWConnection
        weak var server: RtspServer?
        let who: String
        let session = String(Int.random(in: 10_000_000...99_999_999))
        var buffer = Data()
        var playing = false
        var waitKey = true
        var inflight = 0
        var lastProgressNs = DispatchTime.now().uptimeNanoseconds
        var closed = false
        var packetizer: RtpPacketizer?

        init(conn: NWConnection, server: RtspServer) {
            self.conn = conn
            self.server = server
            if case let .hostPort(host, _) = conn.endpoint {
                self.who = "\(host)".components(separatedBy: "%").first ?? "?"
            } else {
                self.who = "?"
            }
        }

        func start() {
            guard let server = server else { return }
            server.log("koneksi masuk dari \(who)")
            conn.stateUpdateHandler = { [weak self] state in
                switch state {
                case .failed(let err): self?.close("putus: \(err)")
                case .cancelled: self?.close("ditutup")
                default: break
                }
            }
            conn.start(queue: server.queue)
            receive()
        }

        func close(_ reason: String) {
            if closed { return }
            closed = true
            playing = false
            conn.cancel()
            server?.log("client \(who): \(reason)")
            server?.remove(self)
        }

        private func receive() {
            conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, error in
                guard let self = self, !self.closed else { return }
                if let data = data, !data.isEmpty {
                    self.buffer.append(data)
                    self.process()
                }
                if self.closed { return }
                if isComplete || error != nil {
                    self.close(error == nil ? "client menutup koneksi" : "error baca")
                } else {
                    self.receive()
                }
            }
        }

        private func process() {
            while !closed {
                guard let first = buffer.first else { return }
                if first == 0x24 {
                    // paket interleaved dari client (mis. RTCP): lewati
                    guard buffer.count >= 4 else { return }
                    let s = buffer.startIndex
                    let len = (Int(buffer[s + 2]) << 8) | Int(buffer[s + 3])
                    guard buffer.count >= 4 + len else { return }
                    buffer.removeSubrange(s..<(s + 4 + len))
                    continue
                }
                guard let range = buffer.range(of: Data([13, 10, 13, 10])) else {
                    if buffer.count > 16384 { close("request terlalu besar") }
                    return
                }
                let head = String(decoding: buffer.subdata(in: buffer.startIndex..<range.lowerBound), as: UTF8.self)
                let bodyLen = contentLength(in: head)
                let total = range.upperBound - buffer.startIndex + bodyLen
                guard buffer.count >= total else { return }
                buffer.removeSubrange(buffer.startIndex..<(buffer.startIndex + total))
                handle(head)
            }
        }

        private func contentLength(in head: String) -> Int {
            for line in head.components(separatedBy: "\r\n") where line.lowercased().hasPrefix("content-length:") {
                let v = line.dropFirst("content-length:".count).trimmingCharacters(in: .whitespaces)
                if let n = Int(v), n > 0, n <= 65536 { return n }
            }
            return 0
        }

        private func handle(_ head: String) {
            guard let server = server else { return }
            let lines = head.components(separatedBy: "\r\n")
            guard let requestLine = lines.first else { return }
            let parts = requestLine.split(separator: " ")
            guard let method = parts.first.map(String.init) else { return }
            var headers: [String: String] = [:]
            for l in lines.dropFirst() {
                if let i = l.firstIndex(of: ":") {
                    let k = l[..<i].trimmingCharacters(in: .whitespaces).lowercased()
                    let v = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces)
                    headers[k] = v
                }
            }
            let cseq = headers["cseq"] ?? "0"

            switch method {
            case "OPTIONS":
                reply(cseq, 200, headers: ["Public: OPTIONS, DESCRIBE, SETUP, PLAY, TEARDOWN, GET_PARAMETER"])
            case "DESCRIBE":
                describe(cseq)
            case "SETUP":
                let tr = headers["transport"] ?? ""
                if tr.contains("interleaved") {
                    packetizer = (server.codec == .hevc) ? H265Packetizer() : H264Packetizer()
                    reply(cseq, 200, headers: [
                        "Transport: RTP/AVP/TCP;unicast;interleaved=0-1",
                        "Session: \(session);timeout=60",
                    ])
                } else {
                    server.log("SETUP UDP dari \(who) ditolak, minta client pakai TCP")
                    reply(cseq, 461)
                }
            case "PLAY":
                reply(cseq, 200, headers: ["Session: \(session)", "Range: npt=0.000-"])
                waitKey = true
                inflight = 0
                lastProgressNs = DispatchTime.now().uptimeNanoseconds
                playing = true
                server.requestKeyFrame?()
                server.log("PLAY ok dari \(who)")
            case "TEARDOWN":
                reply(cseq, 200, headers: ["Session: \(session)"])
                close("TEARDOWN")
            case "GET_PARAMETER", "SET_PARAMETER":
                reply(cseq, 200, headers: ["Session: \(session)"])
            default:
                reply(cseq, 405)
            }
        }

        private func describe(_ cseq: String, tries: Int = 0) {
            guard !closed, let server = server else { return }
            guard let p = server.paramsProvider?() else {
                if tries < 30 {
                    server.queue.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                        self?.describe(cseq, tries: tries + 1)
                    }
                } else {
                    server.log("DESCRIBE gagal: parameter video belum dari encoder")
                    reply(cseq, 503)
                }
                return
            }

            var host = "0.0.0.0"
            if case let .hostPort(h, _)? = conn.currentPath?.localEndpoint {
                var s = "\(h)".components(separatedBy: "%").first ?? host
                if s.hasPrefix("::ffff:") { s = String(s.dropFirst(7)) }
                host = s
            }

            let media: String
            if server.codec == .hevc, let vps = p.vps {
                media = "a=rtpmap:96 H265/90000\r\n" +
                    "a=fmtp:96 sprop-vps=\(vps.base64EncodedString());sprop-sps=\(p.sps.base64EncodedString());sprop-pps=\(p.pps.base64EncodedString())\r\n"
            } else {
                guard p.sps.count >= 4 else {
                    reply(cseq, 503)
                    return
                }
                let sps = [UInt8](p.sps)
                let profile = String(format: "%02X%02X%02X", UInt32(sps[1]), UInt32(sps[2]), UInt32(sps[3]))
                media = "a=rtpmap:96 H264/90000\r\n" +
                    "a=fmtp:96 packetization-mode=1;profile-level-id=\(profile);" +
                    "sprop-parameter-sets=\(p.sps.base64EncodedString()),\(p.pps.base64EncodedString())\r\n"
            }
            let sdp = "v=0\r\n" +
                "o=- 0 0 IN IP4 \(host)\r\n" +
                "s=\(server.streamName)\r\n" +
                "c=IN IP4 0.0.0.0\r\n" +
                "t=0 0\r\n" +
                "m=video 0 RTP/AVP 96\r\n" +
                media +
                "a=control:streamid=0\r\n"
            reply(cseq, 200, headers: ["Content-Base: rtsp://\(host):\(server.port)/live/", "Content-Type: application/sdp"], body: sdp)
        }

        private func reply(_ cseq: String, _ code: Int, headers: [String] = [], body: String? = nil) {
            let reason: String
            switch code {
            case 200: reason = "OK"
            case 405: reason = "Method Not Allowed"
            case 461: reason = "Unsupported Transport"
            case 503: reason = "Service Unavailable"
            default: reason = "Error"
            }
            var s = "RTSP/1.0 \(code) \(reason)\r\nCSeq: \(cseq)\r\n"
            for h in headers { s += h + "\r\n" }
            let bodyData = body.map { Data($0.utf8) }
            if let b = bodyData { s += "Content-Length: \(b.count)\r\n" }
            s += "\r\n"
            var out = Data(s.utf8)
            if let b = bodyData { out.append(b) }
            conn.send(content: out, completion: .contentProcessed { _ in })
        }

        func send(_ frame: EncodedFrame) {
            guard playing, !closed, let server = server, let packetizer = packetizer else { return }
            if waitKey {
                if !frame.isKey { return }
                waitKey = false
            }
            if inflight > server.maxInflightBytes {
                // client tidak mengejar: buang sampai keyframe berikutnya supaya gambarnya tidak rusak
                server.dropCount += 1
                waitKey = true
                server.requestKeyFrame?()
                return
            }
            let blob = packetizer.packetize(nals: frame.nals, ts: frame.rtpTimestamp)
            if blob.isEmpty { return }
            if inflight == 0 { lastProgressNs = DispatchTime.now().uptimeNanoseconds }
            inflight += blob.count
            conn.send(content: blob, completion: .contentProcessed { [weak self] error in
                guard let self = self else { return }
                self.inflight -= blob.count
                self.lastProgressNs = DispatchTime.now().uptimeNanoseconds
                self.server?.sentBytes += blob.count
                if error != nil { self.close("gagal kirim") }
            })
        }
    }
}
