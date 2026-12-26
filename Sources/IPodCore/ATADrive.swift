/// Where the drive keeps its sectors. Addresses count 512-byte sectors.
public protocol BlockStorage: AnyObject {
    var sectorCount: Int { get }
    /// Bytes in one physical sector: 512, or 2048 on 5.5G drives.
    var physicalSectorSize: Int { get }
    func read(sector: Int, count: Int, into buffer: UnsafeMutableRawPointer)
    func write(sector: Int, count: Int, from buffer: UnsafeRawPointer)
}

/// An ATA hard disk and the PortalPlayer IDE controller in front of it.
public final class ATADrive {
    unowned(unsafe) var machine: Machine!
    private let storage: BlockStorage
    private let buffer: UnsafeMutableRawPointer
    private static let bufferSize = 65536 * 512

    // Task file. Each register remembers its previous value for 48-bit commands.
    private var feature: UInt8 = 0
    private var count: (UInt8, UInt8) = (0, 0)
    private var low: (UInt8, UInt8) = (0, 0)
    private var mid: (UInt8, UInt8) = (0, 0)
    private var high: (UInt8, UInt8) = (0, 0)
    private var select: UInt8 = 0
    private var status: UInt8 = 0x50
    private var error: UInt8 = 0
    private var control: UInt8 = 0
    private var multiple = 16

    private enum Phase { case idle, finishing, pioIn, pioOut, dma }
    private var phase = Phase.idle
    private var due: UInt64 = .max
    private var position = 0, limit = 0, sector = 0, writing = false
    private var blockBytes = 512

    // Controller registers
    private var config = [UInt32](repeating: 0, count: 1024)
    private var latch = false

    public private(set) var commandCounts: [UInt8: Int] = [:]
    public private(set) var sectorsRead = 0, sectorsWritten = 0

    init(storage: BlockStorage) {
        self.storage = storage
        buffer = .allocate(byteCount: Self.bufferSize, alignment: 4096)
    }
    deinit { buffer.deallocate() }

    func state(_ s: Snapshot) {
        s.value(&feature); s.value(&count); s.value(&low); s.value(&mid); s.value(&high); s.value(&select)
        s.value(&status); s.value(&error); s.value(&control); s.value(&multiple); s.value(&phase); s.value(&due)
        s.value(&position); s.value(&limit); s.value(&sector); s.value(&writing); s.value(&blockBytes)
        s.array(&config); s.value(&latch)
        if phase != .idle { s.bytes(buffer, Self.bufferSize) }
    }

    // MARK: Controller block

    private static let ide0Config: UInt32 = 0x28, dmaControl: UInt32 = 0x400

    func controllerRead(_ a: UInt32) -> UInt32 {
        let v = config[Int(a >> 2)]
        return a == Self.ide0Config ? (v & ~8) | (latch ? 8 : 0) : v
    }

    func write(_ a: UInt32, _ value: UInt32, size: Int) {
        if a >= 0x1E0 && a < 0x400 { writeTaskFile(a, value, size: size); return }
        guard a < 0x1000 else { return }
        let i = Int(a >> 2), shifted = value << ((a & 3) * 8)
        let mask: UInt32 = size == 4 ? .max : (size == 2 ? 0xFFFF : 0xFF) << ((a & 3) * 8)
        config[i] = (config[i] & ~mask) | (shifted & mask)
        if a & ~3 == Self.ide0Config && shifted & 0x38 != 0 { latch = false; updateLine() }
        if a & ~3 == Self.dmaControl { startDMA() }
    }

    private func updateLine() { machine.interrupts.set(IRQ.ide, latch) }

    private func interrupt() {
        if control & 2 == 0 { latch = true; updateLine() }
    }

    // MARK: Task file

    func read(_ a: UInt32, size: Int) -> UInt32 {
        let previous = control & 0x80 != 0
        switch a & ~3 {
        case 0x1E0: return readData(size)
        case 0x1E4: return UInt32(error)
        case 0x1E8: return UInt32(previous ? count.1 : count.0)
        case 0x1EC: return UInt32(previous ? low.1 : low.0)
        case 0x1F0: return UInt32(previous ? mid.1 : mid.0)
        case 0x1F4: return UInt32(previous ? high.1 : high.0)
        case 0x1F8: return UInt32(select)
        case 0x1FC, 0x3F8: return UInt32(status)
        default: return 0
        }
    }

    private func writeTaskFile(_ a: UInt32, _ value: UInt32, size: Int) {
        let v = UInt8(truncatingIfNeeded: value)
        switch a & ~3 {
        case 0x1E0: writeData(value, size)
        case 0x1E4: feature = v
        case 0x1E8: count = (v, count.0)
        case 0x1EC: low = (v, low.0)
        case 0x1F0: mid = (v, mid.0)
        case 0x1F4: high = (v, high.0)
        case 0x1F8: select = v
        case 0x1FC: command(v)
        case 0x3F8:
            if control & 4 != 0 && v & 4 == 0 { reset() }
            control = v
        default: break
        }
    }

    private func reset() {
        phase = .idle; due = .max; status = 0x50; error = 1
        count = (1, 0); low = (1, 0); mid = (0, 0); high = (0, 0)
    }

    private func finish(after us: UInt64, _ next: Phase) {
        phase = next
        status = 0xD0
        due = machine.now + machine.ticks(us)
        machine.schedule(due)
    }

    private func command(_ c: UInt8) {
        commandCounts[c, default: 0] += 1
        error = 0
        control &= 0x7F
        due = .max
        let n: Int
        sector = Int(low.0) | Int(mid.0) << 8 | Int(high.0) << 16
        if [0x24, 0x25, 0x29, 0x34, 0x35, 0x39].contains(c) {
            let wide = Int(count.1) << 8 | Int(count.0)
            n = wide == 0 ? 65536 : wide
            sector |= Int(low.1) << 24 | Int(mid.1) << 32 | Int(high.1) << 40
        } else {
            n = count.0 == 0 ? 256 : Int(count.0)
            sector |= Int(select & 15) << 24
        }
        machine.trace.ata(c, sector, n)
        position = 0
        limit = n * 512
        blockBytes = 512
        switch c {
        case 0x20, 0x21, 0x24, 0xC4, 0x29:
            if c == 0xC4 || c == 0x29 { blockBytes = multiple * 512 }
            guard valid(n) else { return }
            storage.read(sector: sector, count: n, into: buffer); sectorsRead += n
            finish(after: 100, .pioIn)
        case 0x30, 0x31, 0x34, 0xC5, 0x39:
            if c == 0xC5 || c == 0x39 { blockBytes = multiple * 512 }
            guard valid(n) else { return }
            phase = .pioOut; status = 0x58
        case 0xC8, 0xC9, 0x25, 0xCA, 0xCB, 0x35:
            guard valid(n) else { return }
            writing = c == 0xCA || c == 0xCB || c == 0x35
            phase = .dma; status = 0x58
            startDMA()
        case 0xEC:
            identify()
            limit = 512
            finish(after: 100, .pioIn)
        case 0xC6:
            multiple = max(1, Int(count.0)); finish(after: 50, .finishing)
        case 0xEF, 0xE0, 0xE1, 0xE2, 0xE3, 0xE6, 0xE7, 0xEA, 0x91, 0x40, 0x42, 0x70, 0x94, 0x95, 0x96, 0x97, 0x99, 0xF5:
            finish(after: 50, .finishing)
        case 0xE5, 0x98:
            count.0 = 0xFF // active or idle
            finish(after: 50, .finishing)
        default:
            machine.trace.note("ATA command refused", UInt32(c))
            fail(0x04)
        }
    }

    private func valid(_ n: Int) -> Bool {
        if sector + n <= storage.sectorCount { return true }
        machine.trace.note("ATA sector out of range", UInt32(truncatingIfNeeded: sector))
        fail(0x10)
        return false
    }

    private func fail(_ code: UInt8) {
        error = code
        finish(after: 50, .finishing)
    }

    // MARK: Data

    private func readData(_ size: Int) -> UInt32 {
        guard phase == .pioIn, status & 8 != 0 else { return 0 }
        let v = size == 4 ? buffer.loadUnaligned(fromByteOffset: position, as: UInt32.self)
            : UInt32(buffer.loadUnaligned(fromByteOffset: position, as: UInt16.self))
        position += size == 4 ? 4 : 2
        if position >= limit { phase = .idle; status = 0x50 }
        else if position % blockBytes == 0 { finish(after: 20, .pioIn) }
        return v
    }

    private func writeData(_ v: UInt32, _ size: Int) {
        guard phase == .pioOut, status & 8 != 0 else { return }
        if size == 4 { buffer.storeBytes(of: v, toByteOffset: position, as: UInt32.self) }
        else { buffer.storeBytes(of: UInt16(truncatingIfNeeded: v), toByteOffset: position, as: UInt16.self) }
        position += size == 4 ? 4 : 2
        if position >= limit {
            storage.write(sector: sector, count: limit / 512, from: buffer); sectorsWritten += limit / 512
            finish(after: 100, .finishing)
        } else if position % blockBytes == 0 { finish(after: 20, .pioOut) }
    }

    /// Bus-master DMA starts once both sides are armed, in either order.
    private func startDMA() {
        guard phase == .dma, due == .max, config[Int(Self.dmaControl >> 2)] & 1 != 0 else { return }
        let us = 200 + UInt64(limit / 50) // a small seek, then about 50 MB/s
        due = machine.now + machine.ticks(us)
        machine.schedule(due)
    }

    private func completeDMA() {
        let address = config[0x40C >> 2]
        let armed = Int(config[0x408 >> 2] & 0xFFFFFF) + 4
        let bytes = min(armed, limit - position)
        guard let p = machine.memory(address, bytes) else {
            machine.trace.note("disk DMA outside memory", address)
            status = 0x51; error = 4; phase = .idle; interrupt()
            return
        }
        if writing {
            (buffer + position).copyMemory(from: p, byteCount: bytes)
        } else {
            if position == 0 { storage.read(sector: sector, count: limit / 512, into: buffer); sectorsRead += limit / 512 }
            p.copyMemory(from: buffer + position, byteCount: bytes)
        }
        position += bytes
        config[Int(Self.dmaControl >> 2)] &= ~1
        if position < limit { return } // wait for the driver to arm the next piece
        if writing { storage.write(sector: sector, count: limit / 512, from: buffer); sectorsWritten += limit / 512 }
        status = 0x50
        phase = .idle
        interrupt()
    }

    func update(_ now: UInt64) -> UInt64 {
        guard now >= due else { return due }
        due = .max
        switch phase {
        case .idle: break
        case .finishing: status = 0x50 | (error != 0 ? 1 : 0); phase = .idle; interrupt()
        case .pioIn, .pioOut: status = 0x58; interrupt()
        case .dma: completeDMA()
        }
        return due
    }

    private func identify() {
        var w = [UInt16](repeating: 0, count: 256)
        func text(_ first: Int, _ words: Int, _ s: String) {
            let b = Array(s.utf8) + [UInt8](repeating: 0x20, count: max(0, words * 2 - s.utf8.count))
            for i in 0..<words { w[first + i] = UInt16(b[i * 2]) << 8 | UInt16(b[i * 2 + 1]) }
        }
        let total = storage.sectorCount, small = min(total, 0x0FFF_FFFF)
        w[0] = 0x0040; w[1] = 16383; w[3] = 16; w[6] = 63
        text(10, 10, "SIM00000000000000001"); text(23, 4, "1.0"); text(27, 20, "iPodSim Virtual Disk")
        w[47] = 0x8010; w[49] = 0x0F00; w[51] = 0x0200; w[53] = 7
        w[54] = 16383; w[55] = 16; w[56] = 63; w[57] = 0xFC10; w[58] = 0x00FB
        w[59] = 0x0100 | UInt16(multiple)
        w[60] = UInt16(small & 0xFFFF); w[61] = UInt16(small >> 16)
        w[63] = 0x0007; w[64] = 3; w[65] = 120; w[66] = 120; w[67] = 120; w[68] = 120
        w[80] = 0x007E; w[82] = 0x7068; w[83] = 0x7C08; w[84] = 0x4000
        w[85] = 0x7068; w[86] = 0x3C08; w[87] = 0x4000; w[88] = 0x101F
        w[100] = UInt16(total & 0xFFFF); w[101] = UInt16((total >> 16) & 0xFFFF); w[102] = UInt16((total >> 32) & 0xFFFF)
        let ratio = storage.physicalSectorSize / 512
        if ratio > 1 { w[106] = 0x6000 | UInt16(ratio.trailingZeroBitCount) }
        for i in 0..<256 { buffer.storeBytes(of: w[i], toByteOffset: i * 2, as: UInt16.self) }
    }
}
