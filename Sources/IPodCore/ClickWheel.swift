public struct WheelButtons: BitwiseCopyable, OptionSet, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
    public static let select = WheelButtons(rawValue: 1)
    public static let next = WheelButtons(rawValue: 2)
    public static let previous = WheelButtons(rawValue: 4)
    public static let play = WheelButtons(rawValue: 8)
    public static let menu = WheelButtons(rawValue: 16)
}

/// Serial link to the click wheel controller. Positions run from 0 to 95.
public final class ClickWheel {
    unowned(unsafe) var machine: Machine!
    private var control: UInt32 = 0
    private var transmit: UInt32 = 0
    private var received: UInt32 = 0
    private var ready = false
    private var reporting = false
    private var queue: [(due: UInt64, frame: UInt32)] = []
    private var replyDue: UInt64 = .max
    private var lastFrameTime: UInt64 = 0

    public private(set) var buttons: WheelButtons = []
    private var position: UInt32 = 0
    private var touched = false
    public private(set) var framesDelivered = 0

    /// Holding Menu and Select together resets the iPod. The wheel controller
    /// does this without the processor's help, so the host has to act on it.
    public private(set) var resetRequested = false
    private static let resetChord: WheelButtons = [.menu, .select]
    static let resetHold: UInt64 = 6_000_000 // microseconds
    private var resetDue: UInt64 = .max

    func state(_ s: Snapshot) {
        s.value(&control); s.value(&transmit); s.value(&received); s.value(&ready); s.value(&reporting)
        s.array(&queue); s.value(&replyDue); s.value(&lastFrameTime)
        s.value(&buttons); s.value(&position); s.value(&touched); s.value(&resetDue)
    }

    // MARK: Host input

    public func press(_ b: WheelButtons) {
        buttons.insert(b)
        if buttons.isSuperset(of: Self.resetChord), resetDue == .max {
            resetDue = machine.now + machine.ticks(Self.resetHold)
            machine.schedule(resetDue)
        }
        // Pushing one of the four ring buttons also puts a finger on the wheel there.
        if let at = Self.places.first(where: { b.contains($0.0) })?.1 { position = at; touched = true }
        enqueue()
    }
    public func release(_ b: WheelButtons) {
        buttons.remove(b)
        if !buttons.isSuperset(of: Self.resetChord) { resetDue = .max }
        if !b.isDisjoint(with: Self.ring), buttons.isDisjoint(with: Self.ring) { touched = false }
        enqueue()
    }
    private static let ring: WheelButtons = [.menu, .next, .play, .previous]
    private static let places: [(WheelButtons, UInt32)] = [(.menu, 0), (.next, 24), (.play, 48), (.previous, 72)]
    public func touch(position p: Int) {
        position = UInt32(((p % 96) + 96) % 96); touched = true; enqueue()
    }
    public func lift() { touched = false; enqueue() }

    private func enqueue() {
        guard reporting else { return }
        // The controller samples at a fixed rate, so frames keep their distance.
        let due = max(machine.now, lastFrameTime + machine.ticks(4000))
        lastFrameTime = due
        let frame = 0x8000_001A | buttons.rawValue << 8 | position << 16 | (touched ? 0x4000_0000 : 0)
        if queue.count > 64 { queue.removeFirst() }
        queue.append((due, frame))
        machine.schedule(due)
    }

    // MARK: Registers

    func read(_ offset: UInt32) -> UInt32 {
        switch offset {
        case 0x00: return control
        case 0x04: return ready ? 0x0400_0000 : 0
        case 0x20: return transmit
        case 0x40: return received
        default: return 0
        }
    }

    func write(_ offset: UInt32, _ v: UInt32, _ now: UInt64) {
        switch offset {
        case 0x00:
            control = v & 0x7FFF_FFFF
            if v & 0x8000_0000 != 0 { command(transmit, now) }
        case 0x04:
            if v & 0x0C00_0000 != 0 { ready = false; machine.interrupts.set(IRQ.i2cWheel, false) }
        case 0x20: transmit = v
        default: break
        }
    }

    private func command(_ v: UInt32, _ now: UInt64) {
        switch v {
        case 0x8000_023A: replyDue = now + machine.ticks(100); machine.schedule(replyDue)
        case 0x8001_052A: reporting = true
        case 0x8000_052A: reporting = false; queue.removeAll()
        default: machine.trace.note("wheel command", v)
        }
    }

    func update(_ now: UInt64) -> UInt64 {
        if now >= resetDue { resetDue = .max; resetRequested = true }
        return min(resetDue, updateFrames(now))
    }

    private func updateFrames(_ now: UInt64) -> UInt64 {
        if now >= replyDue {
            replyDue = .max
            deliver(0x8000_023A | buttons.rawValue << 16)
        } else if let first = queue.first, now >= first.due, !ready {
            queue.removeFirst()
            deliver(first.frame)
            framesDelivered += 1
        }
        if let first = queue.first { return min(replyDue, max(first.due, now + machine.ticks(200))) }
        return replyDue
    }

    private func deliver(_ v: UInt32) {
        received = v
        ready = true
        machine.interrupts.set(IRQ.i2cWheel, true)
    }
}
