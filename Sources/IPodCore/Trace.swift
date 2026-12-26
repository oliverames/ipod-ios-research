/// Observation points for finding out what the firmware is doing. Everything
/// here is off or bounded by default and never changes emulated state.
public final class Trace {
    /// Set when `run` must check each instruction.
    public private(set) var active = false
    public var log: ((String) -> Void)?
    public var logATA = false, logVideo = false, logDMA = false, logI2C = false
    /// Physical address ranges whose device accesses are logged.
    public var watch: [ClosedRange<UInt32>] = []
    public var watchLimit = 2000
    /// Program counters to log on arrival.
    public var breakpoints: Set<UInt32> = [] { didSet { refresh() } }
    public var breakLimit = 2000
    /// How many recent program counters to keep for each core.
    public var recentLimit = 0 { didSet { refresh() } }
    public private(set) var recent: [[UInt32]] = [[], []]
    /// Accesses to registers without a model, keyed by direction and address.
    public private(set) var unhandledCounts: [String: Int] = [:]
    public private(set) var notes: [String: Int] = [:]
    public private(set) var serialText = ""

    private func refresh() { active = !breakpoints.isEmpty || recentLimit > 0 }

    static func hex(_ v: UInt32) -> String {
        let s = String(v, radix: 16)
        return String(repeating: "0", count: 8 - s.count) + s
    }

    func note(_ what: String, _ v: UInt32) {
        let key = "\(what) \(Self.hex(v))"
        if notes.count < 500 || notes[key] != nil { notes[key, default: 0] += 1 }
    }

    func serial(_ b: UInt8) { if serialText.utf8.count < 65536 { serialText.append(Character(UnicodeScalar(b))) } }

    func unhandled(_ a: UInt32, write: Bool, machine: Machine, core: Int) {
        guard log != nil else { return }
        let key = "\(write ? "W" : "R") \(Self.hex(a))"
        if let n = unhandledCounts[key] { unhandledCounts[key] = n + 1; return }
        guard unhandledCounts.count < 4000 else { return }
        unhandledCounts[key] = 1
        if logMMIO { log?("[\(machine.microseconds)us c\(core) pc \(Self.hex(machine.cores[core].pc))] first \(key)") }
    }
    public var logMMIO = false

    @inline(__always)
    func access(address: UInt32, value: UInt32, size: Int, write: Bool, machine: Machine, core: Int) {
        if watch.isEmpty { return }
        guard watchLimit > 0, watch.contains(where: { $0.contains(address) }) else { return }
        watchLimit -= 1
        log?("[\(machine.microseconds)us c\(core) pc \(Self.hex(machine.cores[core].pc))] \(write ? "W" : "R")\(size) \(Self.hex(address)) \(Self.hex(value))")
    }

    func ata(_ c: UInt8, _ sector: Int, _ n: Int) {
        if logATA { log?("[ata] cmd \(String(c, radix: 16)) sector \(sector) count \(n)") }
    }
    func video(_ s: @autoclosure () -> String) { if logVideo { log?("[video] \(s())") } }
    func dma(_ i: Int, _ c: DMAController.Channel) {
        if logDMA { log?("[dma] ch \(i) cmd \(Self.hex(c.command)) ram \(Self.hex(c.ram)) per \(Self.hex(c.peripheral)) flags \(Self.hex(c.flags)) inc \(Self.hex(c.increment))") }
    }
    func i2c(device: UInt32, reading: Bool, bytes: [UInt8]) {
        if logI2C { log?("[i2c] dev \(String(device, radix: 16)) \(reading ? "read" : "write") \(bytes.map { String($0, radix: 16) })") }
    }

    func run(_ core: ARM7, _ count: Int, _ machine: Machine) -> Int {
        core.remaining = count
        var done = 0
        while core.remaining > 0 {
            core.remaining -= 1
            done += 1
            if breakLimit > 0, breakpoints.contains(core.pc) {
                breakLimit -= 1
                let regs = (0..<15).map { Self.hex(core.r[$0]) }.joined(separator: " ")
                log?("[\(machine.microseconds)us c\(core.index)] at \(Self.hex(core.pc)) \(regs)")
            }
            if recentLimit > 0 {
                recent[core.index].append(core.pc)
                if recent[core.index].count > recentLimit * 2 { recent[core.index].removeFirst(recentLimit) }
            }
            core.step()
        }
        return done
    }
}
