/// Interrupt sources, as bit numbers across the low and high banks.
enum IRQ {
    static let timer1 = 0, timer2 = 1, mailbox = 4, i2s = 10, usb = 20, ide = 23
    static let dmaB = 26, dmaA = 27, highBank = 30
    static let gpio0 = 32, i2cWheel = 40
}

public final class InterruptController {
    unowned(unsafe) var machine: Machine!
    private(set) var level: UInt64 = 0
    private var forced: UInt64 = 0
    private var enabled: [UInt64] = [0, 0]
    private var priority: UInt64 = 0

    func set(_ line: Int, _ on: Bool) {
        let bit: UInt64 = 1 << UInt64(line)
        let new = on ? level | bit : level & ~bit
        if new != level { level = new; refresh() }
    }

    func state(_ s: Snapshot) { s.value(&level); s.value(&forced); s.array(&enabled); s.value(&priority) }

    private func pending(_ core: Int) -> UInt64 {
        var p = level | forced
        if machine.mailboxes[core] & 0x2000_0000 != 0 { p |= 1 << 4 }
        if (p & enabled[core]) >> 32 != 0 { p |= 1 << 30 }
        return p
    }

    func refresh() {
        for i in 0..<2 {
            let core = machine.cores[i]
            let active = pending(i) & enabled[i]
            let fast = priority & UInt64(machine.configuration.fiqMask)
            core.irqLine = active & ~fast != 0
            core.fiqLine = active & fast != 0
            if active != 0 {
                if machine.asleep[i] { machine.wake(i) }
                core.remaining = 0
            }
        }
    }

    func read(_ offset: UInt32) -> UInt32 {
        let bank = UInt64(offset >= 0x100 ? 32 : 0)
        func half(_ v: UInt64) -> UInt32 { UInt32(truncatingIfNeeded: v >> bank) }
        let fast = priority & UInt64(machine.configuration.fiqMask)
        switch offset & 0xFF {
        case 0x00: return half(pending(0) & enabled[0] & ~fast)
        case 0x04: return half(pending(1) & enabled[1] & ~fast)
        case 0x08: return half(pending(0) & enabled[0] & fast)
        case 0x0C: return half(pending(1) & enabled[1] & fast)
        case 0x10: return half(level | forced)
        case 0x14: return half(forced)
        case 0x20, 0x24: return half(enabled[0])
        case 0x2C: return half(priority)
        case 0x30, 0x34: return half(enabled[1])
        default: return 0
        }
    }

    func write(_ offset: UInt32, _ v: UInt32) {
        let bank = UInt64(offset >= 0x100 ? 32 : 0)
        let bits = UInt64(v) << bank
        switch offset & 0xFF {
        case 0x18: forced |= bits
        case 0x1C: forced &= ~bits
        case 0x24: enabled[0] |= bits
        case 0x28: enabled[0] &= ~bits
        case 0x2C: priority = (priority & ~(0xFFFF_FFFF << bank)) | bits
        case 0x34: enabled[1] |= bits
        case 0x38: enabled[1] &= ~bits
        default: break
        }
        refresh()
    }
}

/// Two down counters in microseconds.
public final class Timers {
    unowned(unsafe) var machine: Machine!
    private var config: [UInt32] = [0, 0]
    private var due: [UInt64] = [.max, .max]

    func state(_ s: Snapshot) { s.array(&config); s.array(&due) }

    private func period(_ i: Int) -> UInt64 { machine.ticks(UInt64(config[i] & 0x1FFF_FFFF) + 1) }

    func read(_ offset: UInt32, _ now: UInt64) -> UInt32 {
        let i = Int(offset >> 3)
        if offset & 4 == 0 { return config[i] }
        machine.interrupts.set(IRQ.timer1 + i, false) // Reading the value acknowledges.
        guard due[i] != .max, due[i] > now else { return 0 }
        return UInt32(truncatingIfNeeded: (due[i] - now) / machine.configuration.ticksPerMicrosecond)
    }

    func write(_ offset: UInt32, _ v: UInt32, _ now: UInt64) {
        guard offset & 4 == 0 else { return }
        let i = Int(offset >> 3)
        config[i] = v
        due[i] = v & 0x8000_0000 != 0 ? now + period(i) : .max
        machine.schedule(due[i])
    }

    func update(_ now: UInt64) -> UInt64 {
        for i in 0..<2 where now >= due[i] {
            machine.interrupts.set(IRQ.timer1 + i, true)
            if config[i] & 0x4000_0000 != 0 {
                due[i] += period(i)
                if due[i] <= now { due[i] = now + period(i) }
            } else { due[i] = .max }
        }
        return min(due[0], due[1])
    }
}

/// Twelve 8-bit ports, A to L, in three groups of four.
public final class GPIO {
    unowned(unsafe) var machine: Machine!
    private var regs = [UInt32](repeating: 0, count: 96) // register * 12 + port
    private var input: [UInt32]

    init() {
        input = [UInt32](repeating: 0, count: 12)
        input[0] = 0x20  // A5 high: hold switch off. A7 low: no headphones.
        input[1] = 0x01  // B0 high: not charging
        input[11] = 0x08 // L3 high: no main charger. L4 low: no USB charger.
    }

    func state(_ s: Snapshot) { s.array(&regs); s.array(&input) }

    /// The LCD backlight, which the firmware switches with pin B3.
    public var backlight: Bool { regs[1 * 12 + 1] & regs[2 * 12 + 1] & 8 != 0 }

    public var holdSwitch: Bool {
        get { input[0] & 0x20 == 0 }
        set { setInput(port: 0, bit: 0x20, high: !newValue) }
    }

    public func setInput(port: Int, bit: UInt32, high: Bool) {
        let old = input[port]
        input[port] = high ? old | bit : old & ~bit
        let changed = old ^ input[port]
        // Latch pins that moved to the level the firmware asked about.
        regs[4 * 12 + port] |= changed & ~(input[port] ^ regs[6 * 12 + port]) & regs[5 * 12 + port]
        refresh()
    }

    private func refresh() {
        for group in 0..<3 {
            var on = false
            for port in group * 4..<group * 4 + 4 where regs[4 * 12 + port] & regs[5 * 12 + port] != 0 { on = true }
            machine.interrupts.set(IRQ.gpio0 + group, on)
        }
    }

    func read(_ offset: UInt32) -> UInt32 {
        let port = Int((offset >> 7) * 4 + (offset >> 2) & 3), reg = Int((offset >> 4) & 7)
        if reg == 3 { // Outputs read back what they drive.
            let out = regs[1 * 12 + port]
            return (input[port] & ~out) | (regs[2 * 12 + port] & out)
        }
        return regs[reg * 12 + port]
    }

    func write(_ offset: UInt32, _ v: UInt32, mask: UInt32) {
        let port = Int((offset >> 7) * 4 + (offset >> 2) & 3), reg = Int((offset >> 4) & 7)
        let i = reg * 12 + port
        if reg == 7 { regs[4 * 12 + port] &= ~v; refresh(); return }
        if reg == 3 || reg == 4 { return }
        regs[i] = ((regs[i] & ~mask) | (v & mask)) & 0xFF
        if reg == 5 { refresh() }
    }
}
