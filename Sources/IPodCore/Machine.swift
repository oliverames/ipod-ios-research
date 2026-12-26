/// A fifth-generation iPod mainboard: a PortalPlayer PP5022 with two ARM7TDMI
/// cores, SDRAM, internal RAM, NOR flash and the devices around them.
///
/// Time is counted in ticks. One tick is the time one core needs for one
/// instruction, so `ticksPerMicrosecond` is the emulated speed in MIPS.
public final class Machine: Bus {
    public struct Configuration {
        /// 32 MB in the 30 GB model, 64 MB in the 60 and 80 GB models.
        public var memoryMegabytes = 32
        public var ticksPerMicrosecond: UInt64 = 40
        /// Clock at power on, as seconds since 1970 in the user's own time zone.
        public var localTime = 1_158_062_400 // 12 September 2006
        /// Interrupt priority bits that reach the FIQ line.
        public var fiqMask: UInt32 = 0xFFFF_FFFF
        public var identity = Identity()
        public init() {}
    }

    /// What the factory wrote to this iPod's flash. The values are made up, and
    /// each saved iPod gets its own.
    public struct Identity: Codable, Equatable, Sendable {
        public var serial = "SIM0000PV9K"
        public var modelNumber = "MA446"
        public var hardwareVersion: UInt32 = 0x000B_0011 // retail 5.5G
        /// The FireWire ID, which names one iPod to its host.
        public var guid: UInt64 = 0x000A_2700_0000_0001
        public init() {}
        public static func random() -> Identity {
            var i = Identity()
            i.serial = "SIM" + String((0..<5).map { _ in "0123456789ABCDEFGHJKLMNPQRSTUVWXYZ".randomElement()! }) + "V9K"
            i.guid |= UInt64.random(in: 2...0xFF_FFFF_FFFF)
            return i
        }
    }

    static let ramBase: UInt32 = 0x1000_0000
    static let iramBase: UInt32 = 0x4000_0000

    public let configuration: Configuration
    public let ramSize: Int
    public let ram: UnsafeMutableRawPointer
    public let iram: UnsafeMutableRawPointer
    public let flash: UnsafeMutableRawPointer
    static let iramSize = 0x20000
    static let flashSize = 0x100000

    public private(set) var cores: [ARM7] = []
    private var cpu: ARM7 { cores[0] }
    private var cop: ARM7 { cores[1] }

    // Scheduling
    public private(set) var now: UInt64 = 0
    var nextEvent: UInt64 = 0
    var asleep = [false, false]
    var wakeAt: [UInt64] = [.max, .max]
    public private(set) var sleptTicks: [UInt64] = [0, 0]
    public private(set) var instructions: [UInt64] = [0, 0]

    // Address remapping, one unit per core
    private var windows = [[UInt32]](repeating: [UInt32](repeating: 0, count: 16), count: 2)

    private var startTime: Int

    // Devices
    public let interrupts = InterruptController()
    public let timers = Timers()
    public let gpio = GPIO()
    public let i2c: I2C
    public let wheel = ClickWheel()
    public let video = BCM2722()
    public let audio = AudioOutput()
    public let disk: ATADrive
    let dma: DMAController
    var mailboxes: [UInt32] = [0, 0]
    var mailboxStatus: UInt32 = 0
    var coreControl: [UInt32] = [0, 0]
    private var registers: [UInt32: UnsafeMutablePointer<UInt32>] = [:]

    public let trace = Trace()

    public init(configuration: Configuration = Configuration(), disk storage: BlockStorage) {
        self.configuration = configuration
        startTime = configuration.localTime
        ramSize = configuration.memoryMegabytes << 20
        ram = .allocate(byteCount: ramSize, alignment: 16384)
        ram.initializeMemory(as: UInt8.self, repeating: 0, count: ramSize)
        iram = .allocate(byteCount: Self.iramSize, alignment: 16384)
        iram.initializeMemory(as: UInt8.self, repeating: 0, count: Self.iramSize)
        flash = .allocate(byteCount: Self.flashSize, alignment: 16384)
        flash.initializeMemory(as: UInt8.self, repeating: 0xFF, count: Self.flashSize)
        disk = ATADrive(storage: storage)
        i2c = I2C(localTime: configuration.localTime)
        dma = DMAController()
        cores = [ARM7(index: 0, bus: self), ARM7(index: 1, bus: self)]
        for c in 0..<2 { rebuildTables(core: c) }
        interrupts.machine = self; timers.machine = self; gpio.machine = self; i2c.machine = self
        wheel.machine = self; video.machine = self; audio.machine = self; disk.machine = self; dma.machine = self
    }

    deinit {
        ram.deallocate(); iram.deallocate(); flash.deallocate()
        for p in registers.values { p.deallocate() }
    }

    func state(_ s: Snapshot) {
        s.bytes(ram, ramSize); s.bytes(iram, Self.iramSize); s.bytes(flash, Self.flashSize)
        s.value(&now); s.value(&nextEvent); s.array(&asleep); s.array(&wakeAt)
        for i in 0..<2 { s.array(&windows[i]) }
        s.array(&mailboxes); s.value(&mailboxStatus); s.array(&coreControl); s.value(&startTime)
        var pages = Array(registers.keys)
        s.array(&pages)
        for p in pages where !s.short { s.bytes(slot(p << 16), 65536) }
        cores.forEach { $0.state(s) }
        interrupts.state(s); timers.state(s); gpio.state(s); i2c.state(s); wheel.state(s)
        video.state(s); audio.state(s); disk.state(s); dma.state(s)
        if s.loading { for c in 0..<2 { rebuildTables(core: c) } }
    }
    func advanceClock(_ seconds: Int) { startTime += seconds; i2c.advanceClock(seconds) }

    public var microseconds: UInt64 { now / configuration.ticksPerMicrosecond }
    func ticks(_ us: UInt64) -> UInt64 { us * configuration.ticksPerMicrosecond }

    // MARK: Running

    private static let quantum: UInt64 = 64

    /// Runs until `deadline`, in ticks.
    public func run(until deadline: UInt64) {
        let a = cores[0], b = cores[1]
        while now < deadline {
            if now >= nextEvent { processEvents() }
            if asleep[0] && asleep[1] {
                let target = min(deadline, max(now + 1, min(nextEvent, wakeAt[0], wakeAt[1])))
                sleptTicks[0] += target - now; sleptTicks[1] += target - now
                now = target
                wakeExpired()
                continue
            }
            runSlice(a, 0)
            runSlice(b, 1)
            now += Self.quantum
            if now >= wakeAt[0] || now >= wakeAt[1] { wakeExpired() }
        }
    }

    public func run(milliseconds: Int) { run(until: now + ticks(UInt64(milliseconds) * 1000)) }

    @inline(__always) private func runSlice(_ core: ARM7, _ i: Int) {
        if asleep[i] { sleptTicks[i] += Self.quantum; return }
        var left = Int(Self.quantum)
        while left > 0 && !asleep[i] {
            if core.irqLine || core.fiqLine { core.serviceInterrupts() }
            let ran = trace.active ? trace.run(core, left, self) : core.run(left)
            left -= ran
            instructions[i] &+= UInt64(ran)
        }
    }

    /// Asks the scheduler to call back no later than `time`.
    func schedule(_ time: UInt64) { if time < nextEvent { nextEvent = time } }

    private func processEvents() {
        nextEvent = .max
        schedule(timers.update(now))
        schedule(disk.update(now))
        schedule(wheel.update(now))
        schedule(dma.update(now))
        schedule(video.update(now))
    }

    // MARK: Core sleep and wake

    private func writeCoreControl(_ target: Int, _ v: UInt32) {
        coreControl[target] = v
        if v & 0xC000_0000 == 0 { wake(target); return }
        if v & 0x4000_0000 != 0 && v & 0xFF != 0 {
            let n = UInt64(v & 0xFF)
            if v & 0x0800_0000 != 0 { wakeAt[target] = now + n }
            else if v & 0x0200_0000 != 0 { wakeAt[target] = now + ticks(n) }
            else if v & 0x0100_0000 != 0 { wakeAt[target] = now + ticks(n * 1000) }
            else if v & 0x0080_0000 != 0 { wakeAt[target] = now + ticks(n * 1_000_000) }
            else { wakeAt[target] = now + n }
        } else { wakeAt[target] = .max }
        let core = cores[target]
        if core.irqLine || core.fiqLine { wake(target); return }
        asleep[target] = true
        core.remaining = 0
    }

    func wake(_ i: Int) {
        asleep[i] = false
        wakeAt[i] = .max
        coreControl[i] &= 0x3FFF_FFFF
    }

    private func wakeExpired() {
        for i in 0..<2 where now >= wakeAt[i] { wake(i) }
    }

    // MARK: Address translation

    /// Host memory for a physical address, or nil for devices and holes.
    private func host(_ phys: UInt32, write: Bool) -> UnsafeMutableRawPointer? {
        switch phys >> 28 {
        case 0, 2: return write ? nil : flash + Int(phys) & (Self.flashSize - 1)
        case 1: return ram + Int(phys & 0x0FFF_FFFF) & (ramSize - 1)
        case 4 where phys < 0x4080_0000: return iram + Int(phys) & (Self.iramSize - 1)
        default: return nil
        }
    }

    /// Sends an address through the eight windows. The lowest match wins and
    /// its result is not translated again.
    private func remap(_ a: UInt32, core: Int, need: UInt32) -> UInt32 {
        let w = windows[core]
        for i in 0..<8 {
            let physical = w[i * 2 + 1]
            if physical & need != need { continue }
            let logical = w[i * 2]
            let tested = ((logical & 0x3FFF) << 16) | 0xC000_0000
            if (a ^ logical) & tested & 0xFFFF_0000 == 0 {
                return (a & ~tested) | (physical & tested & 0xFFFF_0000)
            }
        }
        return a
    }

    private func physical(_ a: UInt32, core: Int, need: UInt32) -> UInt32 {
        if a < 0x6000_0000 { return remap(a, core: core, need: need) }
        return a >> 30 == 2 ? a & 0x7FFF_FFFF : a
    }

    private func rebuildTables(core: Int) {
        let c = cores[core]
        for page in 0..<65536 {
            let a = UInt32(page) << 16
            if page >= 0x8000 && page < 0xC000 { // The same bus without the cache or the windows.
                let p = a & 0x7FFF_FFFF
                c.fetchTable[page] = host(p, write: false)
                c.loadTable[page] = host(p, write: false)
                c.storeTable[page] = host(p, write: true)
                continue
            }
            if page >= 0x6000 { // Devices are never remapped into memory.
                c.fetchTable[page] = nil; c.loadTable[page] = nil; c.storeTable[page] = nil
                continue
            }
            c.fetchTable[page] = host(remap(a, core: core, need: 0x900), write: false)
            c.loadTable[page] = host(remap(a, core: core, need: 0x500), write: false)
            c.storeTable[page] = host(remap(a, core: core, need: 0x600), write: true)
        }
    }

    /// Host pointer for a DMA transfer, which uses physical addresses.
    func memory(_ address: UInt32, _ count: Int) -> UnsafeMutableRawPointer? {
        // Bit 31 selects the uncached alias. Drivers also pass SDRAM addresses below
        // 64 MB as the cores see them.
        let bare = address & 0x7FFF_FFFF
        let a = bare < 0x0800_0000 ? bare | Self.ramBase : bare
        guard let p = host(a, write: true) else { return nil }
        if a >> 28 == 1 { return p + count <= ram + ramSize ? p : nil }
        return p + count <= iram + Self.iramSize ? p : nil
    }

    // MARK: Debug access

    public func isAsleep(_ core: Int) -> Bool { asleep[core] }

    public func peek32(_ a: UInt32) -> UInt32 {
        guard let p = cores[0].loadTable[Int(a >> 16)] else { return 0 }
        return p.load(fromByteOffset: Int(a & 0xFFFC), as: UInt32.self)
    }

    // MARK: Device bus

    public func busRead(_ address: UInt32, size: Int, core: Int) -> UInt32 {
        let phys = physical(address, core: core, need: 0x100)
        let v: UInt32
        switch phys >> 24 {
        case 0x30: v = video.read(phys, size: size)
        case 0xC3 where phys & 0xFFFF >= 0x1E0 && phys & 0xFFFF < 0x400: v = disk.read(phys & 0xFFFF, size: size)
        default:
            let shift = (phys & 3) * 8
            v = (register(phys & ~3, core: core, reading: true) >> shift) & (size == 4 ? .max : size == 2 ? 0xFFFF : 0xFF)
        }
        trace.access(address: phys, value: v, size: size, write: false, machine: self, core: core)
        return v
    }

    public func busWrite(_ address: UInt32, _ value: UInt32, size: Int, core: Int) {
        let phys = physical(address, core: core, need: 0x200)
        trace.access(address: phys, value: value, size: size, write: true, machine: self, core: core)
        switch phys >> 24 {
        case 0x30: video.write(phys, value, size: size)
        case 0x60: writeSystem(phys, value, size: size, core: core)
        case 0x70: writePeripheral(phys, value, size: size)
        case 0xC3: disk.write(phys & 0xFFFF, value, size: size)
        case 0xF0:
            merge(phys, value, size: size)
            if phys & 0xFFFF >= 0xF000 && phys & 0xFFFF < 0xF040 {
                let i = Int(phys & 0x3F) >> 2, new = slot(phys).pointee
                if windows[core][i] != new { windows[core][i] = new; rebuildTables(core: core) }
            }
        case 0x00...0x0F, 0x20...0x2F: trace.note("flash write", phys)
        default: merge(phys, value, size: size)
        }
    }

    /// Backing store for registers without behavior of their own.
    func slot(_ phys: UInt32) -> UnsafeMutablePointer<UInt32> {
        let page = phys >> 16
        let base: UnsafeMutablePointer<UInt32>
        if let p = registers[page] { base = p } else {
            base = .allocate(capacity: 16384); base.initialize(repeating: 0, count: 16384)
            registers[page] = base
        }
        return base + Int((phys & 0xFFFF) >> 2)
    }

    @discardableResult
    func merge(_ phys: UInt32, _ value: UInt32, size: Int) -> UInt32 {
        let p = slot(phys)
        if size == 4 { p.pointee = value } else {
            let shift = (phys & 3) * 8, mask: UInt32 = (size == 2 ? 0xFFFF : 0xFF) << shift
            p.pointee = (p.pointee & ~mask) | ((value << shift) & mask)
        }
        return p.pointee
    }

    private func register(_ a: UInt32, core: Int, reading: Bool) -> UInt32 {
        switch a {
        case 0x6000_0000: return core == 0 ? 0x5555_5555 : 0xAAAA_AAAA
        case 0x6000_1000: return mailboxStatus
        case 0x6000_1010:
            let v = mailboxes[0]
            if core == 0 { mailboxes[0] &= ~0x2000_0000; interrupts.refresh() }
            return v
        case 0x6000_1020:
            let v = mailboxes[1]
            if core == 1 { mailboxes[1] &= ~0x2000_0000; interrupts.refresh() }
            return v
        case 0x6000_4000..<0x6000_4200: return interrupts.read(a & 0x1FF)
        case 0x6000_5000..<0x6000_5010: return timers.read(a & 0xF, now)
        case 0x6000_5010: return UInt32(truncatingIfNeeded: microseconds)
        case 0x6000_5014: return UInt32(truncatingIfNeeded: microseconds / 1_000_000) &+ UInt32(truncatingIfNeeded: startTime)
        case 0x6000_6038: return UInt32(truncatingIfNeeded: now &* 0x9E37_79B9) // free-running counter
        case 0x6000_603C: return slot(a).pointee | 0x8000_0000 // PLL locked
        case 0x6000_7000: return coreControl[0] | (asleep[0] ? 0x8000_0000 : 0)
        case 0x6000_7004: return coreControl[1] | (asleep[1] ? 0x8000_0000 : 0)
        case 0x6000_8000..<0x6000_C000: return dma.read(a, now)
        case 0x6000_C000: return slot(a).pointee & ~0x8000 // cache never busy
        case 0x6000_D000..<0x6000_D180: return gpio.read(a & 0x1FF)
        case 0x7000_0000: return 0x3232_4100 // "22A" and
        case 0x7000_0004: return 0x5050_3530 // "PP50"
        case 0x7000_0030: return slot(a).pointee | 0x0800_0000
        case 0x7000_003C: return (slot(a).pointee & 0x3FFF_FFFF) | 0x8000_0000
        case 0x7000_2800..<0x7000_2900: return audio.read(a & 0xFF)
        case 0x7000_6014, 0x7000_6054: return 0x60 // UART transmitter empty
        case 0x7000_C000..<0x7000_C100: return i2c.read(a & 0xFF)
        case 0x7000_C100..<0x7000_C200: return wheel.read(a & 0xFF)
        case 0xC300_0000..<0xC300_1000: return disk.controllerRead(a & 0xFFF)
        default:
            trace.unhandled(a, write: false, machine: self, core: core)
            return slot(a).pointee
        }
    }

    private func writeSystem(_ a: UInt32, _ value: UInt32, size: Int, core: Int) {
        let word = a & ~3, shifted = value << ((a & 3) * 8)
        switch word {
        case 0x6000_1004: mailboxStatus |= shifted; interrupts.refresh()
        case 0x6000_1008: mailboxStatus &= ~shifted; interrupts.refresh()
        case 0x6000_1010: mailboxes[0] = shifted | (core == 1 ? 0x2000_0000 : 0); interrupts.refresh()
        case 0x6000_1020: mailboxes[1] = shifted | (core == 0 ? 0x2000_0000 : 0); interrupts.refresh()
        case 0x6000_4000..<0x6000_4200: interrupts.write(word & 0x1FF, shifted)
        case 0x6000_5000..<0x6000_5010: timers.write(word & 0xF, shifted, now)
        case 0x6000_7000: writeCoreControl(0, shifted)
        case 0x6000_7004: writeCoreControl(1, shifted)
        case 0x6000_8000..<0x6000_C000: dma.write(word, shifted, now)
        case 0x6000_D000..<0x6000_D180: gpio.write(word & 0x1FF, shifted, mask: size == 1 ? 0xFF << ((a & 3) * 8) : .max)
        case 0x6000_D800..<0x6000_D980:
            // The alias sets single bits: mask in the high byte, values in the low byte.
            let mask = (value >> 8) & 0xFF, old = gpio.read(word & 0x1FF)
            gpio.write(word & 0x1FF, (old & ~mask) | (value & mask), mask: 0xFF)
        default:
            merge(a, value, size: size)
            if word != 0x6000_C000 { trace.unhandled(word, write: true, machine: self, core: core) }
        }
    }

    private func writePeripheral(_ a: UInt32, _ value: UInt32, size: Int) {
        let word = a & ~3, shifted = value << ((a & 3) * 8)
        switch word {
        case 0x7000_2800..<0x7000_2900: audio.write(word & 0xFF, shifted)
        case 0x7000_A000: merge(a, value, size: size); audio.clicker(slot(word).pointee)
        case 0x7000_6000, 0x7000_6040: trace.serial(UInt8(truncatingIfNeeded: value))
        case 0x7000_C000..<0x7000_C100: i2c.write(word & 0xFF, shifted, size: size)
        case 0x7000_C100..<0x7000_C200: wheel.write(word & 0xFF, shifted, now)
        default:
            merge(a, value, size: size)
            trace.unhandled(word, write: true, machine: self, core: 0)
        }
    }
}
