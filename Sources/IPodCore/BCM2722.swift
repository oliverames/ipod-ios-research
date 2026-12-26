/// The Broadcom BCM2722 video coprocessor, as the host sees it.
///
/// The 16-bit host bus and the coprocessor's memory are modeled directly. The
/// coprocessor's own program (vmcs.bin, which the firmware uploads) is not run.
/// This class answers in its place: it publishes the channel directory that
/// program would publish, and carries out the display requests sent to it. It
/// also answers the text commands of the slideshow and movie programs. Slides
/// change with a plain cut, because the animated transitions are part of that
/// program.
public final class BCM2722 {
    unowned(unsafe) var machine: Machine!

    public static let width = 320, height = 240
    /// What the LCD shows, RGB565.
    public private(set) var panel = [UInt16](repeating: 0, count: width * height)
    /// Rises each time the panel is redrawn.
    public private(set) var frameCount = 0
    public private(set) var bootCount = 0
    public private(set) var requestCount = 0

    private let memory: UnsafeMutableRawPointer
    private static let memorySize = 0x800000
    private var registers: [UInt32: UInt32] = [:]

    private struct Port {
        var write: UInt32 = 0, read: UInt32 = 0
        var writeLow: UInt32?, readLow: UInt32?
    }
    private var ports = [Port(), Port()]

    private struct Resource {
        var width = 0, height = 0, pitch = 0, address: UInt32 = 0
        var hasAlpha = false, opacity = 100
        var bytes: UInt32 { UInt32(truncatingIfNeeded: (pitch * height + 0xFFF) & ~0xFFF) }
    }
    /// A picture on the display. Those below layer 0 lie under a movie or a slide, the others over it.
    private struct Element { var layer: Int32 = 0, resource: UInt32 = 0, x = 0, y = 0 }
    private var resources: [UInt32: Resource] = [:]
    private var nextHandle: UInt32 = 1
    private var elements: [UInt32: Element] = [:]
    private struct Slideshow {
        var active = false, loading = false, onPanel = true, loaded = false
        var width = 0, height = 0, sequence: UInt32 = 0
    }
    private var slideshow = Slideshow()
    private var movie: Movie?
    private struct Region { var x = 0, y = 0, width = 0, height = 0 }
    private var region = Region() // where the movie goes
    private var soundOn = false // the chip, rather than the processors, feeds the sound output
    var hasSound: Bool { soundOn && movie != nil }
    private var movieSequence: UInt32 = 0, movieTime = UInt64.max
    private var calls: UInt8 = 0 // channels that hold the attention line up

    // Layout of the channel directory. The firmware takes whatever it is given.
    private static let directory: UInt32 = 0x40000
    private static let surfaces: UInt32 = 0x200000
    private static let slide: UInt32 = 0x600000
    private static let channels: [(tag: UInt16, record: UInt32, tx: UInt32, rx: UInt32, size: UInt32)] = [
        (1, 0x100, 0x1000, 0x3000, 0x2000), (2, 0x180, 0x5000, 0x7000, 0x2000), (7, 0x200, 0x9000, 0xB000, 0x2000),
        (6, 0x280, 0xD000, 0xE000, 0x1000), // requests from the coprocessor to the host
    ]
    private static let movieData = 2, hostRequests = 3
    private static let magic: UInt32 = 0xF1A5_5A1F

    init() {
        memory = .allocate(byteCount: Self.memorySize, alignment: 4096)
        memory.initializeMemory(as: UInt8.self, repeating: 0, count: Self.memorySize)
    }
    deinit { memory.deallocate() }

    func state(_ s: Snapshot) {
        s.array(&panel); s.bytes(memory, Self.memorySize); s.table(&registers); s.array(&ports); s.table(&resources)
        s.value(&nextHandle); s.table(&elements); s.value(&bootCount); s.value(&slideshow)
        s.value(&region); s.value(&movieSequence); s.value(&calls); s.value(&soundOn)
        var name = Array((movie?.name ?? "").utf8), header = movie?.header ?? [], at = [movie == nil ? -1 : movie!.position, movie?.paused == true ? 1 : 0]
        s.array(&name); s.array(&header); s.array(&at)
        if s.loading {
            movie = nil; movieTime = .max
            if at.count == 2, at[0] >= 0 {
                movie = Movie(name: String(decoding: name, as: UTF8.self), header: header, position: at[0], paused: at[1] == 1, send: sendMovie, read: bytes)
                startMovieClock()
            }
            frameCount += 1 // so that the host draws the panel again
        }
    }

    // MARK: Host bus

    func read(_ a: UInt32, size: Int) -> UInt32 {
        if size == 4 { return read16(a) | read16(a + 2) << 16 }
        let v = read16(a & ~1)
        return size == 1 ? (v >> ((a & 1) * 8)) & 0xFF : v
    }

    func write(_ a: UInt32, _ v: UInt32, size: Int) {
        write16(a & ~1, v & 0xFFFF)
        if size == 4 { write16(a + 2, v >> 16) }
    }

    private func read16(_ a: UInt32) -> UInt32 {
        let p = Int((a >> 18) & 1)
        switch (a >> 16) & 3 {
        case 0:
            let v = half(ports[p].read)
            ports[p].read &+= 2
            return UInt32(v)
        case 1: return 0
        case 2: return 1 // address accepted
        default: return 0x52 // write ready, read ready, boot handshake done
        }
    }

    private func write16(_ a: UInt32, _ v: UInt32) {
        let p = Int((a >> 18) & 1)
        switch (a >> 16) & 3 {
        case 0:
            let at = ports[p].write
            ports[p].write = at &+ 2
            store(at, UInt16(v))
        case 1:
            if let low = ports[p].writeLow { ports[p].write = low | v << 16; ports[p].writeLow = nil }
            else { ports[p].writeLow = v }
        case 2:
            if let low = ports[p].readLow { ports[p].read = low | v << 16; ports[p].readLow = nil }
            else { ports[p].readLow = v }
        default:
            ports[p].writeLow = nil; ports[p].readLow = nil
            if v == 0x31 { runCommand() }
        }
    }

    // MARK: Coprocessor memory

    private func half(_ a: UInt32) -> UInt16 {
        if a >> 28 == 1 {
            var word = registers[a & ~3] ?? 0
            if a & ~3 == 0x1000_0C00 { word |= 1 } // memory controller ready
            return UInt16(truncatingIfNeeded: word >> ((a & 2) * 8))
        }
        return memory.load(fromByteOffset: Int(a & 0x7F_FFFE), as: UInt16.self)
    }

    private func store(_ a: UInt32, _ v: UInt16) {
        if a >> 28 == 1 {
            let shift = (a & 2) * 8
            registers[a & ~3] = ((registers[a & ~3] ?? 0) & ~(0xFFFF << shift)) | (UInt32(v) << shift)
            if a == 0x1000_0402 { start() } // upper half completes the start command
            return
        }
        memory.storeBytes(of: v, toByteOffset: Int(a & 0x7F_FFFE), as: UInt16.self)
        // The last half of a transmit write pointer block is the doorbell.
        if a & 0xF == 0xE && a >= Self.directory + 0x100 && a < Self.directory + 0x300 {
            for (i, c) in Self.channels.enumerated() where a == Self.directory + c.record + 0x2E { serve(i) }
            if a == Self.directory + Self.channels[Self.movieData].record + 0x3E { attention(Self.movieData, false) } // the host took the request
        }
    }

    private func word(_ a: UInt32) -> UInt32 { UInt32(half(a)) | UInt32(half(a + 2)) << 16 }
    private func setWord(_ a: UInt32, _ v: UInt32) {
        memory.storeBytes(of: v, toByteOffset: Int(a & 0x7F_FFFC), as: UInt32.self)
    }
    private func setHalf(_ a: UInt32, _ v: UInt32) {
        memory.storeBytes(of: UInt16(truncatingIfNeeded: v), toByteOffset: Int(a & 0x7F_FFFE), as: UInt16.self)
    }

    // MARK: Boot

    /// Stands in for the uploaded program starting: reports success at 0x1F8
    /// and publishes the channel directory.
    private func start() {
        bootCount += 1
        resources = [:]; elements = [:]; slideshow = Slideshow()
        movie = nil; movieTime = .max; region = Region(); calls = 0; soundOn = false
        let base = Self.directory
        for a in stride(from: base, to: base + 0x400, by: 4) { setWord(a, 0) }
        for (i, c) in Self.channels.enumerated() {
            setHalf(base + UInt32(i) * 2, c.record)
            let r = base + c.record
            setHalf(r + 4, UInt32(c.tag))
            setHalf(r + 6, c.tx); setHalf(r + 8, c.tx + c.size)
            setHalf(r + 0xA, c.rx); setHalf(r + 0xC, c.rx + c.size)
            setHalf(r + 0x10, c.tx); setHalf(r + 0x20, c.tx)
            setHalf(r + 0x30, c.rx); setHalf(r + 0x40, c.rx)
        }
        setWord(0x1F8, 1)
        setWord(0x1FC, base)
        machine.trace.video("coprocessor started")
    }

    // MARK: Command register interface

    private func runCommand() {
        let command = word(0x1F8)
        guard command >> 16 == ~command & 0xFFFF else { return } // a plain doorbell
        switch command & 0xFFFF {
        case 0: show(0xE0000, Self.width, Self.height, pitch: Self.width * 2)
        case 5:
            let x0 = Int(word(0xE0004)), y0 = Int(word(0xE0008)), x1 = Int(word(0xE000C)), y1 = Int(word(0xE0010))
            if x0 <= x1, y0 <= y1, x1 < Self.width, y1 < Self.height {
                let w = x1 - x0 + 1
                for y in y0...y1 {
                    for x in 0..<w { panel[y * Self.width + x0 + x] = half(0xE0020 + UInt32(((y - y0) * w + x) * 2)) }
                }
                frameCount += 1
            }
        case 8: clear()
        default: machine.trace.note("video command", command)
        }
        setWord(0x1F8, 0)
    }

    private func show(_ address: UInt32, _ w: Int, _ h: Int, pitch: Int) {
        for y in 0..<min(h, Self.height) {
            let row = address + UInt32(y * pitch)
            for x in 0..<min(w, Self.width) { panel[y * Self.width + x] = half(row + UInt32(x * 2)) }
        }
        frameCount += 1
    }

    // MARK: Channels

    private func serve(_ index: Int) {
        let c = Self.channels[index], base = Self.directory, r = base + c.record
        let end = c.tx + c.size
        let write = UInt32(half(r + 0x20))
        var read = UInt32(half(r + 0x10))
        func take() -> UInt32 {
            let v = word(base + read)
            read += 4
            if read == end { read = c.tx }
            return v
        }
        func available() -> UInt32 { write >= read ? write - read : write + c.size - read }
        while available() >= 16 {
            let start = read
            let magic = take(), sequence = take(), opcode = take(), length = take() & 0xFFFF
            guard magic == Self.magic else { machine.trace.note("video channel magic", magic); read = write; break }
            let padded = (length + 15) & ~15
            guard available() >= padded else { read = start; break }
            let payload = (0..<(padded / 4)).map { _ in take() }
            if index == Self.hostRequests { answered(sequence, payload); continue }
            if index == Self.movieData { hosted(sequence, opcode, payload); continue }
            requestCount += 1
            reply(index, sequence, opcode, answer(c.tag, opcode, payload))
        }
        setHalf(r + 0x10, read)
    }

    private func answer(_ tag: UInt16, _ opcode: UInt32, _ p: [UInt32]) -> [UInt32] {
        if tag != 2 {
            let command = Self.text(p)
            machine.trace.video("channel tag \(tag) op \(opcode): " + command)
            return Self.words(tag == 1 ? run(command) : "")
        }
        machine.trace.video("display op \(opcode) " + p.map { String($0, radix: 16) }.joined(separator: " "))
        let handle = nextHandle
        switch opcode {
        case 8 where p.count >= 5: // resource create: name, format, width, height, pitch
            nextHandle += 1
            var r = Resource(width: Int(p[2] & 0xFFFF), height: Int(p[3] & 0xFFFF), pitch: Int(p[4] & 0xFFFF), hasAlpha: p[1] == 0xF)
            r.address = Self.surfaces // the first gap that is large enough
            for used in resources.values.sorted(by: { $0.address < $1.address }) {
                if used.address >= r.address + r.bytes { break }
                r.address = max(r.address, used.address + used.bytes)
            }
            if r.address + r.bytes > Self.slide { machine.trace.note("display memory full", r.bytes); r.address = Self.surfaces }
            resources[handle] = r
            return [handle, r.address, 0, 0]
        case 3: // element add: display, layer, -, resource, position on the display, position in the resource, size
            nextHandle += 1
            if p.count > 4, resources[p[3]] != nil {
                elements[handle] = Element(layer: Int32(bitPattern: p[1]), resource: p[3], x: Int(Int16(truncatingIfNeeded: p[4])), y: Int(Int16(truncatingIfNeeded: p[4] >> 16)))
            }
            return [handle, 0, 0, 0]
        case 4:
            if let h = p.first(where: { elements[$0] != nil }) { elements[h] = nil }
            return [0, 0, 0, 0]
        case 2: // submit
            compose()
            return [0, 0, 0, 0]
        case 16 where p.count > 1: // opacity, in percent
            resources[p[0]]?.opacity = Int(min(100, p[1]))
            compose()
            return [0, 0, 0, 0]
        case 9:
            for h in p where resources[h] != nil { resources[h] = nil }
            return [0, 0, 0, 0]
        default:
            nextHandle += 1
            return [handle, 0, 0, 0]
        }
    }

    /// Draws what the display shows: the elements in the order of their layers, with a movie or a slide between them.
    private func compose() {
        let order = elements.sorted { ($0.value.layer, $0.key) < ($1.value.layer, $1.key) }
        for i in panel.indices { panel[i] = 0 }
        for e in order where e.value.layer < 0 { draw(e.value) }
        if slideshow.active, slideshow.onPanel {
            if slideshow.loaded { show(Self.slide, slideshow.width, slideshow.height, pitch: slideshow.width * 2) } else { clear() }
        }
        if movie != nil, region.width > 0, region.height > 0 { drawMovie() }
        for e in order where e.value.layer >= 0 { draw(e.value) }
        frameCount += 1
    }

    private func draw(_ e: Element) {
        guard let r = resources[e.resource], r.opacity > 0 else { return }
        for y in max(0, -e.y)..<max(max(0, -e.y), min(r.height, Self.height - e.y)) {
            let row = r.address + UInt32(y * r.pitch)
            for x in max(0, -e.x)..<max(max(0, -e.x), min(r.width, Self.width - e.x)) {
                let at = (e.y + y) * Self.width + e.x + x
                if r.hasAlpha {
                    let c = word(row + UInt32(x * 4)) // red, green, blue, alpha
                    blend(at, (Int(c & 0xFF), Int(c >> 8 & 0xFF), Int(c >> 16 & 0xFF)), Int(c >> 24) * r.opacity / 100)
                } else {
                    let c = Int(half(row + UInt32(x * 2)))
                    if r.opacity == 100 { panel[at] = UInt16(c) }
                    else { blend(at, ((c >> 11) * 255 / 31, (c >> 5 & 63) * 255 / 63, (c & 31) * 255 / 31), 255 * r.opacity / 100) }
                }
            }
        }
    }

    private func blend(_ at: Int, _ c: (Int, Int, Int), _ a: Int) {
        guard a > 0 else { return }
        let b = Int(panel[at])
        func mix(_ over: Int, _ under: Int, _ top: Int) -> UInt16 { UInt16((over * a * top + under * 255 * (255 - a) + 32512) / 65025) }
        panel[at] = mix(c.0, b >> 11, 31) << 11 | mix(c.1, b >> 5 & 63, 63) << 5 | mix(c.2, b & 31, 31)
    }

    /// The movie keeps its shape, with black around it.
    private func drawMovie() {
        for y in max(0, region.y)..<max(max(0, region.y), min(Self.height, region.y + region.height)) {
            for x in max(0, region.x)..<max(max(0, region.x), min(Self.width, region.x + region.width)) { panel[y * Self.width + x] = 0 }
        }
        guard let p = movie?.picture else { return }
        var w = region.width, h = (region.width * p.height + p.width / 2) / p.width
        if h > region.height { h = region.height; w = (region.height * p.width + p.height / 2) / p.height }
        let s = p.scaled(w, h), left = region.x + (region.width - w) / 2, top = region.y + (region.height - h) / 2
        for y in 0..<h where top + y >= 0 && top + y < Self.height {
            for x in 0..<w where left + x >= 0 && left + x < Self.width { panel[(top + y) * Self.width + left + x] = s.pixels[y * w + x] }
        }
    }

    private static func text(_ p: [UInt32]) -> String {
        var bytes: [UInt8] = []
        for v in p { for i in 0..<4 { bytes.append(UInt8(truncatingIfNeeded: v >> UInt32(i * 8))) } }
        return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }

    /// A reply as the host expects it: text, ended by a zero, in whole blocks of 16 bytes.
    private static func words(_ s: String) -> [UInt32] {
        let b = [UInt8](s.utf8)
        var words = [UInt32](repeating: 0, count: (b.count / 16 + 1) * 4)
        for (i, v) in b.enumerated() { words[i / 4] |= UInt32(v) << UInt32(i % 4 * 8) }
        return words
    }

    // MARK: Text commands

    private func run(_ command: String) -> String {
        let w = command.split(separator: " ")
        func size(_ name: String) -> Int {
            command.split(whereSeparator: { " ?&".contains($0) }).first { $0.hasPrefix(name + "=") }.flatMap { Int($0.dropFirst(name.count + 1)) } ?? 0
        }
        switch w.first ?? "" {
        case "load_application": return "task=1"
        case "ss_region": slideshow.onPanel = w.count > 1 && w[1] == "0"
        case "ss_selectplay" where w.count > 1:
            slideshow.active = true; slideshow.loaded = false
            slideshow.width = size("width"); slideshow.height = size("height")
            if w[1].hasPrefix("i:next:") { requestSlide() } else if slideshow.onPanel { clear() }
        case "ss_stop":
            slideshow.active = false; slideshow.loading = false; slideshow.loaded = false
            attention(Self.hostRequests, false)
        case "ss_get_status":
            return slideshow.active ? "state=playstill substate=\(slideshow.loading ? "decoding" : "ready")" : "state=idle"
        case "mp_selectplay" where w.count > 1 && w[1].hasPrefix("passthru:"):
            movie?.close()
            movie = Movie(name: String(w[1].dropFirst(9)), start: w.count > 2 ? Int(w[2]) ?? 0 : 0, send: sendMovie, read: bytes)
            startMovieClock()
        case "mp_region":
            let n = (command.split(separator: "\"").dropFirst().first ?? "").split(separator: " ").compactMap { Int($0) }
            if n.count == 4 { region = Region(x: n[0], y: n[1], width: n[2], height: n[3]) }
            else if command.contains("dest=fullscreen") { region = Region(width: Self.width, height: Self.height) }
            compose()
        case "audio_enable" where w.count > 1: soundOn = w[1] == "1"
        case "mp_play": movie?.paused = false
        case "mp_pause": movie?.paused = true
        case "mp_seek" where w.count > 1: movie?.seek(Int(w[1]) ?? 0)
        case "mp_stop": movie?.close(); movie = nil; movieTime = .max
        case "mp_get_status": return movie?.status ?? "paused=idle state=idle substate=ready"
        default: break
        }
        return ""
    }

    private func clear() {
        for i in panel.indices { panel[i] = 0 }
        frameCount += 1
    }

    /// Asks the host to copy the next picture into the coprocessor's memory.
    private func requestSlide() {
        let c = Self.channels[Self.hostRequests], bytes = slideshow.width * slideshow.height * 2
        guard half(Self.directory + c.record + 4) == c.tag, bytes > 0, Int(Self.slide) + bytes <= Self.memorySize else { return }
        slideshow.loading = true
        slideshow.sequence &+= 1
        call(Self.hostRequests, slideshow.sequence, 0x5B, [0, Self.slide, UInt32(bytes), 0])
    }

    /// Sends the host a request of the coprocessor's own.
    private func call(_ index: Int, _ sequence: UInt32, _ opcode: UInt32, _ payload: [UInt32]) {
        reply(index, sequence, opcode, payload)
        // One bit for each channel flips to get the host's attention; the host copies it back.
        let flags = half(Self.directory + 0x20), seen = half(Self.directory + 0x10)
        let bit = UInt16(0x100) << UInt16(index)
        setHalf(Self.directory + 0x20, UInt32((flags & ~bit) | (~seen & bit)))
        attention(index, true)
    }

    /// Pin J1. The firmware waits for it to rise and then fall, so it stays up until the host answers.
    private func attention(_ index: Int, _ on: Bool) {
        if on { calls |= 1 << UInt8(index) } else { calls &= ~(1 << UInt8(index)) }
        machine.gpio.setInput(port: 9, bit: 2, high: calls != 0)
    }

    // MARK: Movies

    private var sendMovie: (Movie.Request, [UInt32]) -> UInt32 {
        { [unowned self] request, payload in
            movieSequence &+= 1
            machine.trace.video("movie asks \(request) \(movieSequence) " + payload.prefix(6).map { String($0, radix: 16) }.joined(separator: " "))
            call(Self.movieData, movieSequence, request.rawValue, payload)
            return movieSequence
        }
    }
    private var bytes: (UInt32, Int) -> [UInt8] {
        { [unowned self] a, n in Array(UnsafeRawBufferPointer(start: memory + Int(a), count: n)) }
    }

    private func hosted(_ sequence: UInt32, _ opcode: UInt32, _ p: [UInt32]) {
        machine.trace.video("movie gets op \(String(opcode, radix: 16)) \(sequence): " + p.prefix(opcode == 0x60 ? 180 : 12).map { String($0, radix: 16) }.joined(separator: " "))
        switch opcode {
        case 0x60: movie?.open(p)
        case 0x61: movie?.packet(sequence, p)
        case 0x62: movie?.failed()
        default: break
        }
    }

    private static let step = 441 // samples, a hundredth of a second
    private func startMovieClock() { movieTime = machine.now; machine.schedule(movieTime) }

    func update(_ now: UInt64) -> UInt64 {
        while movieTime <= now, let movie {
            movieTime += machine.ticks(10_000)
            if movie.advance(Self.step, output: machine.audio.push), region.width > 0 { compose() }
        }
        return movieTime
    }

    private func answered(_ sequence: UInt32, _ p: [UInt32]) {
        attention(Self.hostRequests, false)
        machine.trace.video("host answered \(sequence): " + p.map { String($0, radix: 16) }.joined(separator: " "))
        guard slideshow.loading, sequence == slideshow.sequence else { return }
        slideshow.loading = false
        if slideshow.active, slideshow.onPanel, p.first ?? 0 > 0 { slideshow.loaded = true; compose() }
    }

    private func reply(_ index: Int, _ sequence: UInt32, _ opcode: UInt32, _ payload: [UInt32]) {
        let c = Self.channels[index], base = Self.directory, r = base + c.record
        var write = UInt32(half(r + 0x40))
        for v in [Self.magic, sequence, opcode, UInt32(payload.count * 4)] + payload {
            setWord(base + write, v)
            write += 4
            if write == c.rx + c.size { write = c.rx }
        }
        setHalf(r + 0x40, write)
    }
}
