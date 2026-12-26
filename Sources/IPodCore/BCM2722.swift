/// The Broadcom BCM2722 video coprocessor, as the host sees it.
///
/// The 16-bit host bus and the coprocessor's memory are modeled directly. The
/// coprocessor's own program (vmcs.bin, which the firmware uploads) is not run.
/// This class answers in its place: it publishes the channel directory that
/// program would publish, and carries out the display requests sent to it.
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

    private struct Resource { var width = 0, height = 0, pitch = 0, address: UInt32 = 0 }
    private var resources: [UInt32: Resource] = [:]
    private var nextHandle: UInt32 = 1
    private var nextSurface: UInt32 = 0
    private var elements: [UInt32: UInt32] = [:] // element handle to resource handle
    private var visible: UInt32?

    // Layout of the channel directory. The firmware takes whatever it is given.
    private static let directory: UInt32 = 0x40000
    private static let surfaces: UInt32 = 0x200000
    private static let channels: [(tag: UInt16, record: UInt32, tx: UInt32, rx: UInt32)] = [
        (1, 0x100, 0x1000, 0x3000), (2, 0x180, 0x5000, 0x7000), (7, 0x200, 0x9000, 0xB000),
    ]
    private static let ringSize: UInt32 = 0x2000
    private static let magic: UInt32 = 0xF1A5_5A1F

    init() {
        memory = .allocate(byteCount: Self.memorySize, alignment: 4096)
        memory.initializeMemory(as: UInt8.self, repeating: 0, count: Self.memorySize)
    }
    deinit { memory.deallocate() }

    func state(_ s: Snapshot) {
        s.array(&panel); s.bytes(memory, Self.memorySize); s.table(&registers); s.array(&ports); s.table(&resources)
        s.value(&nextHandle); s.value(&nextSurface); s.table(&elements); s.value(&visible); s.value(&bootCount)
        if s.loading { frameCount += 1 } // so that the host draws the panel again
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
        if a & 0xF == 0xE && a >= Self.directory + 0x100 && a < Self.directory + 0x280 {
            for (i, c) in Self.channels.enumerated() where a == Self.directory + c.record + 0x2E { serve(i) }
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
        resources = [:]; elements = [:]; visible = nil; nextSurface = 0
        let base = Self.directory
        for a in stride(from: base, to: base + 0x400, by: 4) { setWord(a, 0) }
        for (i, c) in Self.channels.enumerated() {
            setHalf(base + UInt32(i) * 2, c.record)
            let r = base + c.record
            setHalf(r + 4, UInt32(c.tag))
            setHalf(r + 6, c.tx); setHalf(r + 8, c.tx + Self.ringSize)
            setHalf(r + 0xA, c.rx); setHalf(r + 0xC, c.rx + Self.ringSize)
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
        case 8:
            for i in panel.indices { panel[i] = 0 }
            frameCount += 1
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
        let end = c.tx + Self.ringSize
        let write = UInt32(half(r + 0x20))
        var read = UInt32(half(r + 0x10))
        func take() -> UInt32 {
            let v = word(base + read)
            read += 4
            if read == end { read = c.tx }
            return v
        }
        func available() -> UInt32 { write >= read ? write - read : write + Self.ringSize - read }
        while available() >= 16 {
            let start = read
            let magic = take(), sequence = take(), opcode = take(), length = take() & 0xFFFF
            guard magic == Self.magic else { machine.trace.note("video channel magic", magic); read = write; break }
            let padded = (length + 15) & ~15
            guard available() >= padded else { read = start; break }
            let payload = (0..<(padded / 4)).map { _ in take() }
            requestCount += 1
            reply(index, sequence, opcode, answer(c.tag, opcode, payload))
        }
        setHalf(r + 0x10, read)
    }

    private func answer(_ tag: UInt16, _ opcode: UInt32, _ p: [UInt32]) -> [UInt32] {
        if tag != 2 {
            machine.trace.video("channel tag \(tag) op \(opcode): " + Self.text(p))
            return [0, 0, 0, 0]
        }
        machine.trace.video("display op \(opcode) " + p.map { String($0, radix: 16) }.joined(separator: " "))
        let handle = nextHandle
        switch opcode {
        case 8 where p.count >= 5: // resource create: name, format, width, height, pitch
            nextHandle += 1
            let w = Int(p[2] & 0xFFFF), h = Int(p[3] & 0xFFFF), pitch = Int(p[4] & 0xFFFF)
            let address = Self.surfaces + nextSurface
            nextSurface &+= UInt32(truncatingIfNeeded: (pitch * h + 0xFFF) & ~0xFFF)
            resources[handle] = Resource(width: w, height: h, pitch: pitch, address: address)
            return [handle, address, 0, 0]
        case 3: // element add: names the resource to put on the display
            nextHandle += 1
            if p.count > 3, case let source = p[3], resources[source] != nil { elements[handle] = source; visible = source }
            return [handle, 0, 0, 0]
        case 4:
            if let h = p.first(where: { elements[$0] != nil }) { elements[h] = nil }
            return [0, 0, 0, 0]
        case 2: // submit
            if let v = visible, let s = resources[v] { show(s.address, s.width, s.height, pitch: s.pitch) }
            return [0, 0, 0, 0]
        case 9:
            for h in p where resources[h] != nil { resources[h] = nil }
            return [0, 0, 0, 0]
        default:
            nextHandle += 1
            return [handle, 0, 0, 0]
        }
    }

    private static func text(_ p: [UInt32]) -> String {
        var bytes: [UInt8] = []
        for v in p { for i in 0..<4 { bytes.append(UInt8(truncatingIfNeeded: v >> UInt32(i * 8))) } }
        return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }

    private func reply(_ index: Int, _ sequence: UInt32, _ opcode: UInt32, _ payload: [UInt32]) {
        let c = Self.channels[index], base = Self.directory, r = base + c.record
        var write = UInt32(half(r + 0x40))
        for v in [Self.magic, sequence, opcode, UInt32(payload.count * 4)] + payload {
            setWord(base + write, v)
            write += 4
            if write == c.rx + Self.ringSize { write = c.rx }
        }
        setHalf(r + 0x40, write)
    }
}
