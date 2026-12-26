/// The coprocessor's movie player, as the host sees it.
///
/// The iPod reads the movie file itself. The player asks for one packet at a
/// time, and the iPod answers with the next picture or piece of sound in turn.
/// Pictures and sound are decoded on the Mac.
final class Movie {
    /// One track, as the iPod describes it.
    struct Track {
        var isVideo = false, codec: UInt32 = 0, setup: [UInt8] = []
        /// Width and height, or the channel count and sample rate.
        var first = 0, second = 0
        /// The iPod would have to hand over a key to play this. Such movies are left alone.
        var isProtected = false
    }
    enum Request: UInt32 { case start = 0x41, packet = 0x42, seek = 0x43, close = 0x44 }

    private let send: (Request, [UInt32]) -> UInt32
    private let read: (UInt32, Int) -> [UInt8]
    let name: String
    private(set) var header: [UInt32] = []
    private(set) var tracks: [Track] = []
    private(set) var duration = 0
    /// Samples played since the start of the movie.
    private(set) var position = 0
    var paused = false
    private(set) var ended = false
    private(set) var picture: MoviePicture?

    static let rate = 44100
    private static let ahead = 1000 // milliseconds kept ready
    static let videoBuffer: (at: UInt32, size: UInt32) = (0x700000, 0x60000)
    static let audioBuffer: (at: UInt32, size: UInt32) = (0x780000, 0x10000)

    private var waiting: UInt32?, complete = false, arrived: [Int: Int] = [:], from = 0
    /// How far every track has come, in milliseconds.
    private var latest: Int { tracks.indices.map { arrived[$0] ?? from }.min() ?? from }
    private var partial: [UInt8] = [], joining = false
    private var pictures: [(time: Int, data: [UInt8])] = []
    private var sound: [UInt32] = [], played = 0
    private var soundStarted = false, showOne = true
    private var videoDecoder: VideoDecoder?, audioDecoder: AudioDecoder?

    init(name: String, start: Int, send: @escaping (Request, [UInt32]) -> UInt32, read: @escaping (UInt32, Int) -> [UInt8]) {
        self.name = name; self.send = send; self.read = read
        position = start * Self.rate / 1000; from = start
        // The name travels as text at a fixed place.
        var p = [UInt32](repeating: 0, count: 0x520 / 4)
        p[1] = UInt32(start)
        (p[2], p[3]) = Self.videoBuffer; (p[4], p[5]) = Self.audioBuffer
        for (i, b) in name.utf8.prefix(0xFF).enumerated() { p[0x420 / 4 + i / 4] |= UInt32(b) << UInt32(i % 4 * 8) }
        _ = send(.start, p)
    }

    /// Continues a movie from a saved state.
    init(name: String, header: [UInt32], position: Int, paused: Bool, send: @escaping (Request, [UInt32]) -> UInt32, read: @escaping (UInt32, Int) -> [UInt8]) {
        self.name = name; self.send = send; self.read = read; self.paused = paused
        if !header.isEmpty { open(header); seek(position * 1000 / Self.rate) }
    }

    var milliseconds: Int { position * 1000 / Self.rate }
    var isReady: Bool { !tracks.isEmpty && (complete || (latest - milliseconds > Self.ahead / 4 && (picture != nil || !tracks.contains(where: \.isVideo)))) }

    // MARK: What the iPod sends

    func open(_ p: [UInt32]) {
        guard p.count > 8 else { return }
        header = p; duration = Int(p[1]); tracks = []
        var at = 8
        for _ in 0..<min(Int(p[0]), 2) {
            guard at + 5 < p.count, case let n = Int(p[at + 4]), n <= 512, at + 5 + n + 54 <= p.count else { break }
            var t = Track()
            t.isVideo = p[at] == 1; t.codec = p[at + 1]
            t.setup = p[(at + 5)..<(at + 5 + n)].map { UInt8(truncatingIfNeeded: $0) }
            at += 5 + n
            t.first = Int(p[at]); t.second = Int(p[at + 1]); t.isProtected = p[at + 3] != 0
            at += 54
            tracks.append(t)
        }
        guard !tracks.contains(where: \.isProtected) else { complete = true; ended = true; return }
        videoDecoder = tracks.first(where: \.isVideo).flatMap { VideoDecoder($0) }
        audioDecoder = tracks.first { !$0.isVideo }.flatMap { AudioDecoder($0) }
        ask()
    }

    func packet(_ sequence: UInt32, _ p: [UInt32]) {
        guard sequence == waiting else { return }
        waiting = nil
        guard p.count >= 8, p[5] > 0 else { complete = true; return }
        let size = Int(p[5]), index = Int(p[0])
        guard index < tracks.count else { ask(); return }
        let room = tracks[index].isVideo ? Self.videoBuffer : Self.audioBuffer
        guard size <= Int(room.size) else { ask(); return }
        if p[6] & 1 != 0 { partial = []; joining = true }
        if joining { partial += read(room.at, size) }
        if joining && p[6] & 2 != 0 {
            joining = false
            let time = Int(p[2])
            // After a jump the iPod starts from the next whole picture, so playing starts there too.
            if arrived.isEmpty, time > milliseconds { position = time * Self.rate / 1000 }
            arrived[index] = time
            if tracks[index].isVideo { pictures.append((time, partial)) } else {
                let samples = audioDecoder?.decode(partial) ?? []
                if !soundStarted {
                    soundStarted = true
                    let lead = time * Self.rate / 1000 - position
                    if lead > 0 { sound += [UInt32](repeating: 0, count: min(lead, 10 * Self.rate)) } else { played = -lead }
                }
                sound += samples
            }
            partial = []
        }
        ask()
    }

    func failed() { complete = true; ended = true }

    private func ask() {
        guard waiting == nil, !complete, !tracks.isEmpty, latest - milliseconds < Self.ahead else { return }
        waiting = send(.packet, [0, 0, .max, 0]) // whichever track is due
    }

    // MARK: Playing

    func seek(_ ms: Int) {
        let ms = max(0, duration > 0 ? min(ms, duration) : ms)
        pictures = []; sound = []; played = 0; soundStarted = false; partial = []; joining = false
        videoDecoder?.reset(); audioDecoder?.reset()
        position = ms * Self.rate / 1000; from = ms; arrived = [:]
        complete = false; ended = false; waiting = nil; showOne = true
        _ = send(.seek, [0, UInt32(ms), 0, 0])
        ask()
    }

    func close() { _ = send(.close, [0, 0, 0, 0]) }

    /// Moves on by a number of samples. Returns whether there is a new picture.
    func advance(_ samples: Int, output: (UInt32) -> Void) -> Bool {
        ask()
        guard !tracks.isEmpty, !ended else { return false }
        if !paused {
            let left = sound.count - played, hasSound = audioDecoder != nil
            // Without enough at hand, everything waits.
            if !complete && (latest - milliseconds < 50 || (hasSound && left < samples)) { return showDue() }
            for i in 0..<samples where played + i < sound.count { if played + i >= 0 { output(sound[played + i]) } }
            played = min(played + samples, max(sound.count, played))
            if played > 1 << 16 { sound.removeFirst(min(played, sound.count)); played = 0 }
            position += samples
            if complete && pictures.isEmpty && played >= sound.count { ended = true }
        }
        return showDue()
    }

    private func showDue() -> Bool {
        var new = false
        while let next = pictures.first, next.time <= milliseconds || showOne {
            pictures.removeFirst()
            if let p = videoDecoder?.decode(next.data) { picture = p; new = true; if next.time >= milliseconds { showOne = false } }
            if next.time > milliseconds { break }
        }
        return new
    }

    /// The player's own report, in the form the iPod reads.
    var status: String {
        let hold = ended ? "eof" : paused ? "yes" : "no"
        return "duration=\(duration) elapsed=\(milliseconds) paused=\(hold) state=play substate=\(isReady || ended ? "ready" : "starting")"
    }
}

/// One decoded picture, RGB565.
struct MoviePicture {
    var width: Int, height: Int, pixels: [UInt16]

    /// The picture at another size, each pixel mixed from its four neighbors.
    func scaled(_ w: Int, _ h: Int) -> MoviePicture {
        guard w > 0, h > 0, width > 0, height > 0, w != width || h != height else { return self }
        var out = [UInt16](repeating: 0, count: w * h)
        pixels.withUnsafeBufferPointer { s in
            for y in 0..<h {
                let fy = max(0, ((2 * y + 1) * height * 128) / h - 128), y0 = min(height - 1, fy >> 8), y1 = min(height - 1, y0 + 1), b = fy & 255
                for x in 0..<w {
                    let fx = max(0, ((2 * x + 1) * width * 128) / w - 128), x0 = min(width - 1, fx >> 8), x1 = min(width - 1, x0 + 1), a = fx & 255
                    func mix(_ shift: Int, _ mask: Int) -> Int {
                        let t = ((Int(s[y0 * width + x0]) >> shift) & mask) * (256 - a) + ((Int(s[y0 * width + x1]) >> shift) & mask) * a
                        let u = ((Int(s[y1 * width + x0]) >> shift) & mask) * (256 - a) + ((Int(s[y1 * width + x1]) >> shift) & mask) * a
                        return (t * (256 - b) + u * b + 32768) >> 16
                    }
                    out[y * w + x] = UInt16(mix(11, 31) << 11 | mix(5, 63) << 5 | mix(0, 31))
                }
            }
        }
        return MoviePicture(width: w, height: h, pixels: out)
    }
}
