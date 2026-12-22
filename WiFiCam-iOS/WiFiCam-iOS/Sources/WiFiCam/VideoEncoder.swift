import Foundation
import VideoToolbox
import CoreMedia
import CoreVideo

struct VideoParams {
    let vps: Data?
    let sps: Data
    let pps: Data
}

struct EncodedFrame {
    let nals: [Data]
    let rtpTimestamp: UInt32
    let isKey: Bool
    let byteCount: Int
}

/// Encoder H.264/HEVC hardware (VideoToolbox). Output berupa NAL unit tanpa start code, siap dipaketkan ke RTP.
final class VideoEncoder {
    let codec: Codec
    var onEncoded: ((EncodedFrame) -> Void)?
    var onError: ((String) -> Void)?

    private let bitrateKbps: Int
    private let fps: Int
    private var session: VTCompressionSession?
    private var width = 0
    private var height = 0

    private let lock = NSLock()
    private var forceKey = true
    private var params: VideoParams?
    private var basePts: CMTime?
    private var statFrames = 0
    private var statBytes = 0

    init(codec: Codec, bitrateKbps: Int, fps: Int) {
        self.codec = codec
        self.bitrateKbps = bitrateKbps
        self.fps = fps
    }

    func currentParams() -> VideoParams? {
        lock.lock()
        defer { lock.unlock() }
        return params
    }

    func forceKeyFrame() {
        lock.lock()
        forceKey = true
        lock.unlock()
    }

    func takeStats() -> (frames: Int, bytes: Int) {
        lock.lock()
        defer { lock.unlock() }
        let r = (statFrames, statBytes)
        statFrames = 0
        statBytes = 0
        return r
    }

    func stop() {
        destroySession()
        lock.lock()
        basePts = nil
        lock.unlock()
    }

    func encode(_ pixelBuffer: CVPixelBuffer, pts: CMTime) {
        let w = CVPixelBufferGetWidth(pixelBuffer)
        let h = CVPixelBufferGetHeight(pixelBuffer)
        if session == nil || w != width || h != height {
            guard createSession(width: w, height: h) else { return }
        }
        guard let session = session else { return }

        lock.lock()
        if basePts == nil { basePts = pts }
        let force = forceKey
        forceKey = false
        lock.unlock()

        var props: CFDictionary?
        if force {
            props = [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary
        }

        let status = VTCompressionSessionEncodeFrame(
            session,
            imageBuffer: pixelBuffer,
            presentationTimeStamp: pts,
            duration: .invalid,
            frameProperties: props,
            infoFlagsOut: nil
        ) { [weak self] status, _, sampleBuffer in
            guard status == noErr, let sampleBuffer = sampleBuffer, let self = self else { return }
            self.handle(sampleBuffer)
        }
        if status != noErr {
            onError?("Encode gagal (kode \(status))")
        }
    }

    // MARK: Session

    private func createSession(width w: Int, height h: Int) -> Bool {
        destroySession()
        let codecType: CMVideoCodecType = (codec == .hevc) ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264

        var created: VTCompressionSession?
        let lowLatency: CFDictionary = [kVTVideoEncoderSpecification_EnableLowLatencyRateControl: true] as CFDictionary
        var status = VTCompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            width: Int32(w),
            height: Int32(h),
            codecType: codecType,
            encoderSpecification: lowLatency,
            imageBufferAttributes: nil,
            compressedDataAllocator: nil,
            outputCallback: nil,
            refcon: nil,
            compressionSessionOut: &created
        )
        if status != noErr || created == nil {
            created = nil
            status = VTCompressionSessionCreate(
                allocator: kCFAllocatorDefault,
                width: Int32(w),
                height: Int32(h),
                codecType: codecType,
                encoderSpecification: nil,
                imageBufferAttributes: nil,
                compressedDataAllocator: nil,
                outputCallback: nil,
                refcon: nil,
                compressionSessionOut: &created
            )
        }
        guard status == noErr, let s = created else {
            onError?("Encoder \(codec.shortName) tidak bisa dibuat (kode \(status))")
            return false
        }

        session = s
        width = w
        height = h
        configure(s)
        VTCompressionSessionPrepareToEncodeFrames(s)
        lock.lock()
        forceKey = true
        lock.unlock()
        return true
    }

    private func configure(_ s: VTCompressionSession) {
        func setBool(_ key: CFString, _ v: Bool) {
            VTSessionSetProperty(s, key: key, value: v ? kCFBooleanTrue : kCFBooleanFalse)
        }
        func setInt(_ key: CFString, _ v: Int) {
            VTSessionSetProperty(s, key: key, value: NSNumber(value: v))
        }
        setBool(kVTCompressionPropertyKey_RealTime, true)
        setBool(kVTCompressionPropertyKey_AllowFrameReordering, false)
        if codec == .hevc {
            VTSessionSetProperty(s, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_HEVC_Main_AutoLevel)
        } else {
            VTSessionSetProperty(s, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_H264_High_AutoLevel)
        }
        setInt(kVTCompressionPropertyKey_ExpectedFrameRate, fps)
        setInt(kVTCompressionPropertyKey_MaxKeyFrameInterval, fps)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, value: NSNumber(value: 1))
        setInt(kVTCompressionPropertyKey_AverageBitRate, bitrateKbps * 1000)
        let limit = [NSNumber(value: bitrateKbps * 1000 * 3 / 2 / 8), NSNumber(value: 1)] as CFArray
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_DataRateLimits, value: limit)
    }

    private func destroySession() {
        guard let s = session else { return }
        VTCompressionSessionCompleteFrames(s, untilPresentationTimeStamp: .invalid)
        VTCompressionSessionInvalidate(s)
        session = nil
        width = 0
        height = 0
    }

    // MARK: Output

    private func handle(_ sbuf: CMSampleBuffer) {
        guard CMSampleBufferDataIsReady(sbuf),
              let fmt = CMSampleBufferGetFormatDescription(sbuf),
              let block = CMSampleBufferGetDataBuffer(sbuf) else { return }

        var isKey = true
        if let arr = CMSampleBufferGetSampleAttachmentsArray(sbuf, createIfNecessary: false) as? [[CFString: Any]],
           let first = arr.first,
           let notSync = first[kCMSampleAttachmentKey_NotSync] as? Bool,
           notSync {
            isKey = false
        }

        let (sets, headerLen) = parameterSets(fmt)
        var vps: Data?
        var sps: Data?
        var pps: Data?
        for set in sets {
            guard let b0 = set.first else { continue }
            if codec == .hevc {
                switch (Int(b0) >> 1) & 0x3f {
                case 32: vps = set
                case 33: sps = set
                case 34: pps = set
                default: break
                }
            } else {
                switch Int(b0) & 0x1f {
                case 7: sps = set
                case 8: pps = set
                default: break
                }
            }
        }
        if let sps = sps, let pps = pps, (codec == .h264 || vps != nil) {
            lock.lock()
            params = VideoParams(vps: vps, sps: sps, pps: pps)
            lock.unlock()
        }

        var nals: [Data] = []
        if isKey {
            if let vps = vps { nals.append(vps) }
            if let sps = sps { nals.append(sps) }
            if let pps = pps { nals.append(pps) }
        }

        let total = CMBlockBufferGetDataLength(block)
        guard total > 0 else { return }
        var data = Data(count: total)
        let copyStatus = data.withUnsafeMutableBytes { raw -> OSStatus in
            guard let base = raw.baseAddress else { return -1 }
            return CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: total, destination: base)
        }
        guard copyStatus == noErr else { return }

        var offset = 0
        data.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            guard let base = bytes.baseAddress else { return }
            while offset + headerLen <= total {
                var len = 0
                for i in 0..<headerLen { len = (len << 8) | Int(bytes[offset + i]) }
                offset += headerLen
                guard len > 0, offset + len <= total else { break }
                nals.append(Data(bytes: base + offset, count: len))
                offset += len
            }
        }
        guard !nals.isEmpty else { return }

        let pts = CMSampleBufferGetPresentationTimeStamp(sbuf)
        lock.lock()
        let base = basePts ?? pts
        statFrames += 1
        statBytes += total
        lock.unlock()
        let seconds = max(0, CMTimeGetSeconds(CMTimeSubtract(pts, base)))
        let ticks = UInt32(truncatingIfNeeded: Int64(seconds * 90000.0))

        onEncoded?(EncodedFrame(nals: nals, rtpTimestamp: ticks, isKey: isKey, byteCount: total))
    }

    private func parameterSets(_ fmt: CMFormatDescription) -> ([Data], Int) {
        var count = 0
        var headerLen: Int32 = 4
        var sets: [Data] = []

        if codec == .hevc {
            _ = CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(
                fmt, parameterSetIndex: 0, parameterSetPointerOut: nil, parameterSetSizeOut: nil,
                parameterSetCountOut: &count, nalUnitHeaderLengthOut: &headerLen
            )
            for i in 0..<count {
                var p: UnsafePointer<UInt8>?
                var size = 0
                let st = CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(
                    fmt, parameterSetIndex: i, parameterSetPointerOut: &p, parameterSetSizeOut: &size,
                    parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil
                )
                if st == noErr, let p = p { sets.append(Data(bytes: p, count: size)) }
            }
        } else {
            _ = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                fmt, parameterSetIndex: 0, parameterSetPointerOut: nil, parameterSetSizeOut: nil,
                parameterSetCountOut: &count, nalUnitHeaderLengthOut: &headerLen
            )
            for i in 0..<count {
                var p: UnsafePointer<UInt8>?
                var size = 0
                let st = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                    fmt, parameterSetIndex: i, parameterSetPointerOut: &p, parameterSetSizeOut: &size,
                    parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil
                )
                if st == noErr, let p = p { sets.append(Data(bytes: p, count: size)) }
            }
        }
        return (sets, max(1, Int(headerLen)))
    }
}
