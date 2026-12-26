import AVFoundation
import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import IPodCore
import IPodLibrary

/// Copies music from the Mac onto an iPod disk. Originals are only ever read.
public final class Importer {
    public struct Progress { public var done = 0, total = 0, added = 0, current = "", freeBytes = 0 }
    public struct Skipped { public let file: URL, reason: String }

    private let storage: IPodStorage
    public private(set) var skipped: [Skipped] = []
    public private(set) var converted = 0
    public init(_ storage: IPodStorage) { self.storage = storage }

    static let kinds: Set<String> = ["m4a", "m4b", "mp3", "aac", "wav", "aif", "aiff", "flac", "caf", "m4p"]

    public static func files(in urls: [URL]) -> [URL] {
        var out: [URL] = []
        for u in urls {
            if (try? u.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory != true { out.append(u); continue }
            let walk = FileManager.default.enumerator(at: u, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants])
            var found: [URL] = []
            while let f = walk?.nextObject() as? URL { if kinds.contains(f.pathExtension.lowercased()) { found.append(f) } }
            out += found.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        }
        return out
    }

    /// Reads and checks several files at a time, and writes them in order.
    public func run(_ files: [URL], report: @escaping (Progress) -> Void, cancelled: @escaping () -> Bool = { false }) async throws {
        var p = Progress(total: files.count, freeBytes: storage.volume.freeBytes)
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("iPodSim-import-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let width = 8
        for from in stride(from: 0, to: files.count, by: width) {
            let part = Array(files[from..<min(files.count, from + width)])
            let ready = await withTaskGroup(of: (Int, Result<Prepared, Reason>).self) { group in
                for (i, f) in part.enumerated() { group.addTask { (i, await Self.prepare(f, scratch)) } }
                var r = [Result<Prepared, Reason>?](repeating: nil, count: part.count)
                for await (i, x) in group { r[i] = x }
                return r.compactMap { $0 }
            }
            for (f, r) in zip(part, ready) {
                if cancelled() { try storage.save(); return }
                p.current = f.lastPathComponent
                switch r {
                case .failure(let why): skipped.append(Skipped(file: f, reason: why.text))
                case .success(let s):
                    defer { if s.file != f { try? FileManager.default.removeItem(at: s.file) } }
                    if storage.contains(source: s.track.source) { skipped.append(Skipped(file: f, reason: "Already on the iPod")); break }
                    // Leave room for the databases and what the iPod writes itself.
                    guard storage.volume.freeBytes > s.track.bytes + 200_000_000 || s.track.bytes < 50_000_000 && storage.volume.freeBytes > s.track.bytes + 20_000_000 else {
                        try storage.save()
                        throw StorageError.full
                    }
                    try storage.add(s.track, from: s.file, cover: s.cover)
                    if s.converted { converted += 1 }
                    p.added += 1
                }
                p.done += 1
                p.freeBytes = storage.volume.freeBytes
                report(p)
            }
        }
        try storage.save()
    }

    struct Reason: Error { let text: String }
    private struct Prepared: @unchecked Sendable { let track: Track, file: URL, converted: Bool, cover: (key: String, pictures: [Data])? }

    private static func prepare(_ file: URL, _ scratch: URL) async -> Result<Prepared, Reason> {
        do {
            if file.pathExtension.lowercased() == "m4p" { throw Reason(text: "Protected by the store it came from") }
            let asset = AVURLAsset(url: file)
            guard let audio = try await asset.loadTracks(withMediaType: .audio).first else { throw Reason(text: "No audio in the file") }
            if try await asset.load(.hasProtectedContent) { throw Reason(text: "Protected by the store it came from") }
            guard let d = try await audio.load(.formatDescriptions).first, let format = CMAudioFormatDescriptionGetStreamBasicDescription(d)?.pointee else {
                throw Reason(text: "Unknown audio format")
            }
            guard decodes(asset, audio) else { throw Reason(text: "The audio cannot be read. It may be protected or damaged") }

            var t = Track()
            t.title = file.deletingPathExtension().lastPathComponent
            var picture: Data?
            for f in try await asset.load(.availableMetadataFormats) {
                for i in try await asset.loadMetadata(for: f) { try await tag(i, &t, &picture) }
            }
            var source = file
            let ext = file.pathExtension.lowercased()
            let playable = format.mSampleRate <= 48000 && format.mChannelsPerFrame <= 2
                && (format.mFormatID == kAudioFormatMPEG4AAC && ["m4a", "m4b"].contains(ext) || format.mFormatID == kAudioFormatMPEGLayer3 && ext == "mp3"
                    || format.mFormatID == kAudioFormatAppleLossless && ext == "m4a" && format.mFormatFlags != kAppleLosslessFormatFlag_24BitSourceData)
            if !playable {
                source = scratch.appendingPathComponent(UUID().uuidString + ".m4a")
                guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else { throw Reason(text: "Cannot be converted") }
                do { try await export.export(to: source, as: .m4a) } catch { throw Reason(text: "Cannot be converted") }
            }
            if source.pathExtension.lowercased() != "mp3", let better = MP4.indexFirst(try Data(contentsOf: source, options: .mappedIfSafe)) {
                let copy = scratch.appendingPathComponent(UUID().uuidString + "." + source.pathExtension)
                try better.write(to: copy)
                if source != file { try? FileManager.default.removeItem(at: source) }
                source = copy
            }
            t.kind = source.pathExtension == "mp3" ? "MPEG audio file" : format.mFormatID == kAudioFormatAppleLossless && playable ? "Apple Lossless audio file" : "AAC audio file"
            t.bytes = (try source.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? 0
            let seconds = try await asset.load(.duration).seconds
            t.milliseconds = Int(seconds * 1000)
            t.sampleRate = min(48000, Int(format.mSampleRate))
            t.bitrate = seconds > 0 ? Int((Double(t.bytes) * 8 / seconds / 1000).rounded()) : 0
            let head = try FileHandle(forReadingFrom: file)
            defer { try? head.close() }
            var hash = SHA256()
            while let piece = try head.read(upToCount: 1 << 20), !piece.isEmpty { hash.update(data: piece) }
            t.source = hex(hash.finalize())
            var cover: (String, [Data])?
            if let picture, let image = decode(picture) { cover = (hex(SHA256.hash(data: picture)), Thumbnails.covers.map { pixels(image, $0, fill: false) }) }
            return .success(Prepared(track: t, file: source, converted: !playable, cover: cover))
        } catch let r as Reason { return .failure(r) } catch { return .failure(Reason(text: error.localizedDescription)) }
    }
    private static func hex<D: Sequence>(_ d: D) -> String where D.Element == UInt8 { d.map { String(format: "%02x", $0) }.joined() }

    /// Decodes the first few seconds, which fails for protected or broken audio.
    private static func decodes(_ asset: AVAsset, _ track: AVAssetTrack) -> Bool {
        guard let reader = try? AVAssetReader(asset: asset) else { return false }
        reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: 5, preferredTimescale: 600))
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM])
        guard reader.canAdd(out) else { return false }
        reader.add(out)
        guard reader.startReading() else { return false }
        var samples = 0
        while let b = out.copyNextSampleBuffer() { samples += CMSampleBufferGetNumSamples(b) }
        return reader.status == .completed && samples > 0
    }

    private static func tag(_ i: AVMetadataItem, _ t: inout Track, _ picture: inout Data?) async throws {
        guard let id = i.identifier else { return }
        func string() async throws -> String? { try await i.load(.stringValue)?.trimmingCharacters(in: .whitespacesAndNewlines) }
        func pair() async throws -> (Int, Int) {
            if let s = try await i.load(.stringValue), s.contains("/") || Int(s) != nil {
                let n = s.split(separator: "/").map { Int($0) ?? 0 }
                return (n.first ?? 0, n.count > 1 ? n[1] : 0)
            }
            guard let d = try await i.load(.dataValue).map([UInt8].init), d.count >= 6 else { return (0, 0) }
            return (Int(d[2]) << 8 | Int(d[3]), Int(d[4]) << 8 | Int(d[5]))
        }
        switch id {
        case .commonIdentifierTitle, .iTunesMetadataSongName, .id3MetadataTitleDescription: if let s = try await string(), !s.isEmpty { t.title = s }
        case .commonIdentifierArtist, .iTunesMetadataArtist, .id3MetadataLeadPerformer: t.artist = try await string() ?? t.artist
        case .commonIdentifierAlbumName, .iTunesMetadataAlbum, .id3MetadataAlbumTitle: t.album = try await string() ?? t.album
        case .iTunesMetadataAlbumArtist, .id3MetadataBand: t.albumArtist = try await string() ?? ""
        case .iTunesMetadataComposer, .id3MetadataComposer: t.composer = try await string() ?? ""
        case .iTunesMetadataUserGenre, .id3MetadataContentType: t.genre = try await string() ?? ""
        case .iTunesMetadataReleaseDate, .id3MetadataRecordingTime, .id3MetadataYear: t.year = Int((try await string() ?? "").prefix(4)) ?? t.year
        case .iTunesMetadataTrackNumber, .id3MetadataTrackNumber: (t.number, t.numbers) = try await pair()
        case .iTunesMetadataDiscNumber, .id3MetadataPartOfASet: (t.disc, t.discs) = try await pair()
        case .iTunesMetadataDiscCompilation: t.compilation = try await i.load(.numberValue)?.boolValue ?? false
        case .iTunesMetadataLyrics, .id3MetadataUnsynchronizedLyric: t.hasLyrics = try await string()?.isEmpty == false
        case .commonIdentifierArtwork, .iTunesMetadataCoverArt, .id3MetadataAttachedPicture: if picture == nil { picture = try await i.load(.dataValue) }
        default: break
        }
    }

    public static func decode(_ d: Data) -> CGImage? {
        guard let s = CGImageSourceCreateWithData(d as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                          kCGImageSourceThumbnailMaxPixelSize: 1440] as CFDictionary)
    }

    /// Scales a picture into one of the iPod's formats.
    public static func pixels(_ image: CGImage, _ f: Thumbnails.Format, fill: Bool) -> Data {
        var raw = [UInt8](repeating: 0, count: f.width * f.height * 4)
        let c = CGContext(data: &raw, width: f.width, height: f.height, bitsPerComponent: 8, bytesPerRow: f.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.interpolationQuality = .high
        let sx = Double(f.width) / Double(image.width), sy = Double(f.height) / Double(image.height), k = fill ? max(sx, sy) : min(sx, sy)
        let w = Double(image.width) * k, h = Double(image.height) * k
        c.draw(image, in: CGRect(x: (Double(f.width) - w) / 2, y: (Double(f.height) - h) / 2, width: w, height: h))
        var out = Data(capacity: f.bytes)
        if !f.interlaced {
            for i in 0..<f.width * f.height {
                let v = UInt16(raw[i * 4] >> 3) << 11 | UInt16(raw[i * 4 + 1] >> 2) << 5 | UInt16(raw[i * 4 + 2] >> 3)
                out.append(UInt8(truncatingIfNeeded: v)); out.append(UInt8(v >> 8))
            }
            return out
        }
        for field in 0..<2 {
            for y in stride(from: field, to: f.height, by: 2) {
                for x in stride(from: 0, to: f.width, by: 2) {
                    let p = (y * f.width + x) * 4
                    func luma(_ p: Int) -> Double { 16 + (65.7 * Double(raw[p]) + 129.1 * Double(raw[p + 1]) + 25.1 * Double(raw[p + 2])) / 256 }
                    let r = Double(raw[p]), g = Double(raw[p + 1]), b = Double(raw[p + 2])
                    let u = 128 + (-37.9 * r - 74.5 * g + 112.4 * b) / 256, v = 128 + (112.4 * r - 94.2 * g - 18.3 * b) / 256
                    for z in [u, luma(p), v, luma(p + 4)] { out.append(UInt8(max(0, min(255, z)))) }
                }
            }
        }
        return out
    }
}
