/// I2S transmitter. Samples leave at the codec's rate and collect in a ring
/// for the host to play or save.
public final class AudioOutput {
    unowned(unsafe) var machine: Machine!
    private var regs = [UInt32](repeating: 0, count: 64)
    public private(set) var framesWritten = 0
    /// Called with each stereo frame: left in the low half, right in the high half.
    public var onFrame: ((UInt32) -> Void)?
    private var half: UInt32?

    /// Called when the firmware drives the clicker, with its tone in hertz, or
    /// with zero to silence it.
    public var onClicker: ((Double) -> Void)?

    func clicker(_ v: UInt32) {
        onClicker?(v & 0x8000_0000 != 0 ? 91225 / Double(max(1, v & 0xFF)) : 0)
    }

    func state(_ s: Snapshot) { s.array(&regs); s.value(&half) }

    public var sampleRate: UInt64 { 44100 }

    func read(_ offset: UInt32) -> UInt32 {
        if offset == 0x0C { return regs[3] & ~0x3F3F_0000 | 0x0010_0000 } // transmit FIFO empty
        return regs[Int(offset >> 2)]
    }

    func write(_ offset: UInt32, _ v: UInt32) {
        if offset == 0x40 { pushFromHost(v) } else { regs[Int(offset >> 2)] = v }
    }

    /// Sound from the processors. During a movie the display chip has the output, and the firmware sends silence.
    func pushFromHost(_ frame: UInt32) { if !machine.video.hasSound { push(frame) } }

    func push(_ frame: UInt32) {
        framesWritten += 1
        onFrame?(frame)
    }
}

/// The two DMA engines. Memory-to-memory and video uploads finish at once;
/// transfers into the I2S FIFO run at the sample rate.
final class DMAController {
    unowned(unsafe) var machine: Machine!

    struct Channel {
        var command: UInt32 = 0, status: UInt32 = 0, ram: UInt32 = 0, flags: UInt32 = 0
        var peripheral: UInt32 = 0, increment: UInt32 = 0
        var done: UInt32 = 0, length: UInt32 = 0
        var started: UInt64 = 0
        var due: UInt64 = .max
        var paced: Bool { peripheral & 0xFFFF_FF00 == 0x7000_2800 }
    }
    // 0-3 at 0x6000B000 (controller B), 4-7 at 0x60009000 (controller A).
    private var channels = [Channel](repeating: Channel(), count: 12)
    private var master: [UInt32] = [0, 0]

    func state(_ s: Snapshot) { s.array(&channels); s.array(&master) }

    private func locate(_ a: UInt32) -> Int? {
        switch a {
        case 0x6000_B000..<0x6000_B100: return Int(a & 0xFF) >> 5
        case 0x6000_9000..<0x6000_9080: return 8 + Int(a & 0x7F) >> 5
        default: return nil
        }
    }

    func read(_ a: UInt32, _ now: UInt64) -> UInt32 {
        if let i = locate(a) {
            switch a & 0x1F {
            case 0x00: return channels[i].command
            case 0x04:
                progress(i, now)
                let c = channels[i]
                channels[i].status &= ~0x4000_0000
                refresh()
                let left = c.length - c.done
                return c.status | (c.status & 0x8000_0000 != 0 && left >= 4 ? (left - 4) & 0xFFFC : 0)
            case 0x10: return channels[i].ram
            case 0x14: return channels[i].flags
            case 0x18: return channels[i].peripheral
            case 0x1C: return channels[i].increment
            default: return 0
            }
        }
        let engine = a & 0xF000 == 0xA000 ? 0 : 1
        if a & 0xFFF == 0 { return master[engine] }
        if a & 0xFFF == 4 {
            var v: UInt32 = 0
            let first = engine == 0 ? 0 : 8
            for i in 0..<(engine == 0 ? 8 : 4) where channels[first + i].status & 0x4000_0000 != 0 { v |= 1 << UInt32(24 + i) }
            return v
        }
        return machine.slot(a).pointee
    }

    func write(_ a: UInt32, _ v: UInt32, _ now: UInt64) {
        guard let i = locate(a) else {
            if a & 0xFFF == 0 { master[a & 0xF000 == 0xA000 ? 0 : 1] = v } else { machine.slot(a).pointee = v }
            return
        }
        switch a & 0x1F {
        case 0x00:
            let wasRunning = channels[i].command & 0x8000_0000 != 0
            channels[i].command = v
            if v & 0x8000_0000 != 0 && !wasRunning { start(i, now) }
            if v & 0x8000_0000 == 0 {
                progress(i, now)
                channels[i].status &= ~0x8000_0000
                channels[i].due = .max
            }
        case 0x10: channels[i].ram = v
        case 0x14: channels[i].flags = v
        case 0x18: channels[i].peripheral = v
        case 0x1C: channels[i].increment = v
        default: break
        }
    }

    private func start(_ i: Int, _ now: UInt64) {
        machine.trace.dma(i, channels[i])
        channels[i].length = (channels[i].command & 0xFFFF) + 4
        channels[i].done = 0
        channels[i].status = 0x8000_0000
        channels[i].started = now
        let bytes = UInt64(channels[i].length)
        let us = channels[i].paced ? bytes * 1_000_000 / (machine.audio.sampleRate * 4) : 2 + bytes / 64
        channels[i].due = now + machine.ticks(us)
        machine.schedule(channels[i].due)
    }

    /// Moves the bytes that real hardware would have moved by `now`.
    private func progress(_ i: Int, _ now: UInt64) {
        var c = channels[i]
        guard c.due != .max else { return }
        var target = c.length
        if now < c.due {
            guard c.paced else { return }
            target = UInt32(UInt64(c.length) * (now - c.started) / (c.due - c.started)) & ~3
        }
        let toPeripheral = c.command & 0x0800_0000 != 0
        let count = target - c.done
        if count > 0 {
            let address = c.ram &+ c.done
            if let p = machine.memory(address, Int(count)) {
                var n: UInt32 = 0
                while n + 4 <= count {
                    let word = p.loadUnaligned(fromByteOffset: Int(n), as: UInt32.self)
                    if toPeripheral { deliver(c, word) }
                    else { p.storeBytes(of: collect(c), toByteOffset: Int(n), as: UInt32.self) }
                    n += 4
                }
            } else { machine.trace.note("DMA outside memory", address) }
        }
        c.done = target
        channels[i] = c
    }

    private func deliver(_ c: Channel, _ word: UInt32) {
        if c.paced { machine.audio.pushFromHost(word) } else { machine.busWrite(c.peripheral, word, size: 4, core: 0) }
    }
    private func collect(_ c: Channel) -> UInt32 { machine.busRead(c.peripheral, size: 4, core: 0) }

    func update(_ now: UInt64) -> UInt64 {
        var next = UInt64.max
        for i in channels.indices where channels[i].due != .max {
            if now >= channels[i].due {
                progress(i, now)
                channels[i].due = .max
                channels[i].command &= ~0x8000_0000
                channels[i].status = channels[i].command & 0x4000_0000
                refresh()
            } else { next = min(next, channels[i].due) }
        }
        return next
    }

    private func refresh() {
        machine.interrupts.set(IRQ.dmaB, channels[0..<8].contains { $0.status & 0x4000_0000 != 0 })
        machine.interrupts.set(IRQ.dmaA, channels[8..<12].contains { $0.status & 0x4000_0000 != 0 })
    }
}
