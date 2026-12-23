import Foundation

/// Membungkus NAL unit jadi paket RTP yang langsung dibungkus interleaved RTSP-over-TCP:
/// '$' + channel(0) + panjang(2 byte) + paket RTP. Sama dengan versi Android (RFC 6184 / RFC 7798).
protocol RtpPacketizer: AnyObject {
    func packetize(nals: [Data], ts: UInt32) -> Data
}

private func appendRtpPacket(
    into out: inout Data,
    seq: UInt16,
    ssrc: UInt32,
    marker: Bool,
    ts: UInt32,
    head: [UInt8],
    nal: Data,
    offset: Int,
    length: Int
) {
    let total = 12 + head.count + length
    out.append(0x24)
    out.append(0)
    out.append(UInt8((total >> 8) & 0xff))
    out.append(UInt8(total & 0xff))
    out.append(0x80)
    out.append((marker ? 0x80 : 0x00) | 96)
    out.append(UInt8(seq >> 8))
    out.append(UInt8(seq & 0xff))
    out.append(UInt8((ts >> 24) & 0xff))
    out.append(UInt8((ts >> 16) & 0xff))
    out.append(UInt8((ts >> 8) & 0xff))
    out.append(UInt8(ts & 0xff))
    out.append(UInt8((ssrc >> 24) & 0xff))
    out.append(UInt8((ssrc >> 16) & 0xff))
    out.append(UInt8((ssrc >> 8) & 0xff))
    out.append(UInt8(ssrc & 0xff))
    out.append(contentsOf: head)
    let start = nal.startIndex + offset
    out.append(nal.subdata(in: start..<(start + length)))
}

final class H264Packetizer: RtpPacketizer {
    private let ssrc: UInt32
    private let maxPayload: Int
    private var seq: UInt16

    init(ssrc: UInt32 = UInt32.random(in: 1...UInt32.max), maxPayload: Int = 1400) {
        self.ssrc = ssrc
        self.maxPayload = maxPayload
        self.seq = UInt16.random(in: 0...UInt16.max)
    }

    func packetize(nals: [Data], ts: UInt32) -> Data {
        var out = Data()
        out.reserveCapacity(nals.reduce(0) { $0 + $1.count } + nals.count * 64)
        for (i, nal) in nals.enumerated() {
            if nal.isEmpty { continue }
            let lastNal = i == nals.count - 1
            if nal.count <= maxPayload {
                appendRtpPacket(into: &out, seq: seq, ssrc: ssrc, marker: lastNal, ts: ts, head: [], nal: nal, offset: 0, length: nal.count)
                seq &+= 1
            } else {
                let hdr = Int(nal[nal.startIndex])
                let indicator = UInt8((hdr & 0xE0) | 28)
                let type = hdr & 0x1f
                var off = 1
                while off < nal.count {
                    let len = min(maxPayload - 2, nal.count - off)
                    let first = off == 1
                    let end = off + len >= nal.count
                    let fu = UInt8((first ? 0x80 : 0) | (end ? 0x40 : 0) | type)
                    appendRtpPacket(into: &out, seq: seq, ssrc: ssrc, marker: lastNal && end, ts: ts, head: [indicator, fu], nal: nal, offset: off, length: len)
                    seq &+= 1
                    off += len
                }
            }
        }
        return out
    }
}

final class H265Packetizer: RtpPacketizer {
    private let ssrc: UInt32
    private let maxPayload: Int
    private var seq: UInt16

    init(ssrc: UInt32 = UInt32.random(in: 1...UInt32.max), maxPayload: Int = 1400) {
        self.ssrc = ssrc
        self.maxPayload = maxPayload
        self.seq = UInt16.random(in: 0...UInt16.max)
    }

    func packetize(nals: [Data], ts: UInt32) -> Data {
        var out = Data()
        out.reserveCapacity(nals.reduce(0) { $0 + $1.count } + nals.count * 64)
        for (i, nal) in nals.enumerated() {
            if nal.count < 3 { continue }
            let lastNal = i == nals.count - 1
            if nal.count <= maxPayload {
                appendRtpPacket(into: &out, seq: seq, ssrc: ssrc, marker: lastNal, ts: ts, head: [], nal: nal, offset: 0, length: nal.count)
                seq &+= 1
            } else {
                let b0 = Int(nal[nal.startIndex])
                let b1 = Int(nal[nal.startIndex + 1])
                let type = (b0 >> 1) & 0x3f
                let h0 = UInt8((b0 & 0x81) | (49 << 1))
                let h1 = UInt8(b1)
                var off = 2
                while off < nal.count {
                    let len = min(maxPayload - 3, nal.count - off)
                    let first = off == 2
                    let end = off + len >= nal.count
                    let fu = UInt8((first ? 0x80 : 0) | (end ? 0x40 : 0) | type)
                    appendRtpPacket(into: &out, seq: seq, ssrc: ssrc, marker: lastNal && end, ts: ts, head: [h0, h1, fu], nal: nal, offset: off, length: len)
                    seq &+= 1
                    off += len
                }
            }
        }
        return out
    }
}
