#if canImport(VideoToolbox)
import AudioToolbox
import CoreMedia
import VideoToolbox

/// The iPod's own names for the formats.
private enum Codec { static let h264: UInt32 = 0x4832_3634, mpeg4: UInt32 = 0x4D50_4734, aac: UInt32 = 0x0041_4143, mp3: UInt32 = 0x004D_5033 }

/// Decodes H.264 and MPEG-4 pictures with the Mac's own decoder.
final class VideoDecoder {
    private let format: CMVideoFormatDescription
    private var session: VTDecompressionSession?
    private let startCodes: Bool

    init?(_ t: Movie.Track) {
        let h264 = t.codec == Codec.h264
        guard h264 || t.codec == Codec.mpeg4, !t.setup.isEmpty else { return nil }
        var f: CMVideoFormatDescription?
        if h264 {
            let sets = Self.units(t.setup).filter { [7, 8].contains($0[0] & 31) }
            let flat = sets.flatMap { $0 }, sizes = sets.map(\.count)
            flat.withUnsafeBufferPointer { p in
                guard let base = p.baseAddress else { return }
                var at = 0
                let starts = sizes.map { n in defer { at += n }; return base + at }
                CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator: nil, parameterSetCount: sets.count, parameterSetPointers: starts, parameterSetSizes: sizes, nalUnitHeaderLength: 4, formatDescriptionOut: &f)
            }
        } else {
            let atoms = ["esds": Data(Self.esds(t.setup, object: 0x20, stream: 0x11))]
            let extensions = [kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms: atoms] as CFDictionary
            CMVideoFormatDescriptionCreate(allocator: nil, codecType: kCMVideoCodecType_MPEG4Video, width: Int32(t.first), height: Int32(t.second), extensions: extensions, formatDescriptionOut: &f)
        }
        guard let f else { return nil }
        format = f; startCodes = h264
        reset()
    }
    deinit { if let session { VTDecompressionSessionInvalidate(session) } }

    func reset() {
        if let session { VTDecompressionSessionInvalidate(session) }
        session = nil
        let pixels = [kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA] as CFDictionary
        VTDecompressionSessionCreate(allocator: nil, formatDescription: format, decoderSpecification: nil, imageBufferAttributes: pixels, outputCallback: nil, decompressionSessionOut: &session)
    }

    func decode(_ data: [UInt8]) -> MoviePicture? {
        guard let session, !data.isEmpty else { return nil }
        // The Mac wants the size of each part in front of it, where a stream has a start code.
        let data = startCodes && data.starts(with: [0, 0, 0, 1]) ? Self.units(data).flatMap { u in withUnsafeBytes(of: UInt32(u.count).bigEndian, Array.init) + u } : data
        var block: CMBlockBuffer?, sample: CMSampleBuffer?, size = data.count
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: size, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: size, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        guard let block, CMBlockBufferReplaceDataBytes(with: data, blockBuffer: block, offsetIntoDestination: 0, dataLength: size) == noErr else { return nil }
        CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 0, sampleTimingArray: nil, sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample)
        guard let sample else { return nil }
        var out: MoviePicture?
        VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [], infoFlagsOut: nil) { status, _, image, _, _ in
            if status == noErr, let image { out = Self.picture(image) }
        }
        VTDecompressionSessionWaitForAsynchronousFrames(session)
        return out
    }

    /// The parts of an H.264 stream, which start codes separate.
    static func units(_ b: [UInt8]) -> [[UInt8]] {
        var out: [[UInt8]] = [], start: Int?, i = 0
        func end(_ e: Int) { if let s = start, case let u = b[s..<e], let last = u.lastIndex(where: { $0 != 0 }) { out.append(Array(b[s...last])) } }
        while i + 2 < b.count {
            if b[i] == 0, b[i + 1] == 0, b[i + 2] == 1 { end(i); start = i + 3; i += 3 } else { i += 1 }
        }
        end(b.count)
        return out
    }

    private static func picture(_ b: CVPixelBuffer) -> MoviePicture? {
        CVPixelBufferLockBaseAddress(b, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(b) else { return nil }
        let w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b), row = CVPixelBufferGetBytesPerRow(b)
        let pixels = [UInt16](unsafeUninitializedCapacity: w * h) { p, n in
            for y in 0..<h {
                let line = (base + y * row).assumingMemoryBound(to: UInt32.self)
                for x in 0..<w { let v = line[x]; p[y * w + x] = UInt16((v >> 8) & 0xF800 | (v >> 5) & 0x07E0 | (v >> 3) & 0x001F) }
            }
            n = w * h
        }
        return MoviePicture(width: w, height: h, pixels: pixels)
    }

    /// Wraps a decoder's setup bytes the way a movie file does.
    static func esds(_ setup: [UInt8], object: UInt8, stream: UInt8) -> [UInt8] {
        func part(_ tag: UInt8, _ b: [UInt8]) -> [UInt8] { [tag, 0x80, 0x80, UInt8(b.count >> 7 | 0x80), UInt8(b.count & 0x7F)] + b }
        let decoder = part(4, [object, stream, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0] + part(5, setup))
        return [0, 0, 0, 0] + part(3, [0, 0, 0] + decoder + part(6, [2]))
    }
}

/// Decodes AAC and MP3 sound to 44.1 kHz stereo.
final class AudioDecoder {
    private var converter: AudioConverterRef?
    private let framesPerPacket: UInt32

    init?(_ t: Movie.Track) {
        let aac = t.codec == Codec.aac
        guard aac || t.codec == Codec.mp3 else { return nil }
        framesPerPacket = aac ? 1024 : 1152
        var from = AudioStreamBasicDescription(mSampleRate: Double(t.second), mFormatID: aac ? kAudioFormatMPEG4AAC : kAudioFormatMPEGLayer3, mFormatFlags: 0, mBytesPerPacket: 0, mFramesPerPacket: framesPerPacket, mBytesPerFrame: 0, mChannelsPerFrame: UInt32(max(1, t.first)), mBitsPerChannel: 0, mReserved: 0)
        var to = AudioStreamBasicDescription(mSampleRate: Double(Movie.rate), mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 2, mBitsPerChannel: 16, mReserved: 0)
        guard AudioConverterNew(&from, &to, &converter) == noErr, let converter else { return nil }
        if aac, !t.setup.isEmpty {
            let cookie = Array(VideoDecoder.esds(t.setup, object: 0x40, stream: 0x15).dropFirst(4))
            AudioConverterSetProperty(converter, kAudioConverterDecompressionMagicCookie, UInt32(cookie.count), cookie)
        }
    }
    deinit { if let converter { AudioConverterDispose(converter) } }

    func reset() { if let converter { AudioConverterReset(converter) } }

    private final class Feed {
        var data: UnsafeMutableRawPointer, size: Int, used = false
        let packet = UnsafeMutablePointer<AudioStreamPacketDescription>.allocate(capacity: 1)
        init(_ d: UnsafeMutableRawPointer, _ n: Int) {
            data = d; size = n
            packet.initialize(to: AudioStreamPacketDescription(mStartOffset: 0, mVariableFramesInPacket: 0, mDataByteSize: UInt32(n)))
        }
        deinit { packet.deallocate() }
    }

    func decode(_ data: [UInt8]) -> [UInt32] {
        guard let converter, !data.isEmpty else { return [] }
        var data = data, out = [UInt32](repeating: 0, count: 8192), frames = UInt32(8192)
        data.withUnsafeMutableBytes { raw in
            let feed = Feed(raw.baseAddress!, raw.count)
            out.withUnsafeMutableBytes { o in
                var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: UInt32(o.count), mData: o.baseAddress))
                AudioConverterFillComplexBuffer(converter, { _, count, buffers, packets, user in
                    let f = Unmanaged<Feed>.fromOpaque(user!).takeUnretainedValue()
                    guard !f.used else { count.pointee = 0; return 1 } // nothing more for now
                    f.used = true
                    count.pointee = 1
                    buffers.pointee.mBuffers.mData = f.data
                    buffers.pointee.mBuffers.mDataByteSize = UInt32(f.size)
                    packets?.pointee = f.packet
                    return noErr
                }, Unmanaged.passUnretained(feed).toOpaque(), &frames, &list, nil)
            }
        }
        return Array(out.prefix(Int(frames)))
    }
}
#else
final class VideoDecoder {
    init?(_ t: Movie.Track) { return nil }
    func reset() {}
    func decode(_ data: [UInt8]) -> MoviePicture? { nil }
}
final class AudioDecoder {
    init?(_ t: Movie.Track) { return nil }
    func reset() {}
    func decode(_ data: [UInt8]) -> [UInt32] { [] }
}
#endif
