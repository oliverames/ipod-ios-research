/// ARM7TDMI interpreter (ARMv4T, little endian).
///
/// Memory goes through three 64 KB page tables (fetch, load, store) holding
/// host pointers. A missing entry means a device or an unmapped address, and
/// the access takes the slow path through `Bus`.
public protocol Bus: AnyObject {
    func busRead(_ address: UInt32, size: Int, core: Int) -> UInt32
    func busWrite(_ address: UInt32, _ value: UInt32, size: Int, core: Int)
}

public final class ARM7 {
    public typealias PageTable = UnsafeMutablePointer<UnsafeMutableRawPointer?>

    public let r: UnsafeMutablePointer<UInt32>
    public var cpsr: UInt32 = 0xD3
    public var spsr: UInt32 = 0
    /// Address of the next instruction to execute.
    public var pc: UInt32 = 0
    /// Instructions left in the current slice. Setting it to zero ends the slice early.
    public var remaining = 0
    public var irqLine = false
    public var fiqLine = false
    public var undefinedCount = 0
    public var lastUndefined: (pc: UInt32, op: UInt32) = (0, 0)
    public let index: Int

    public let fetchTable: PageTable
    public let loadTable: PageTable
    public let storeTable: PageTable

    private unowned(unsafe) let bus: any Bus
    // Banked r8-r14 and SPSR. Rows: 0 usr/sys, 1 fiq, 2 irq, 3 svc, 4 abt, 5 und.
    private let bank: UnsafeMutablePointer<UInt32>
    private let bankSPSR: UnsafeMutablePointer<UInt32>
    // Bit n of entry c says whether condition c passes when the NZCV nibble is n.
    private let conditions: UnsafeMutablePointer<UInt32>

    public init(index: Int, bus: any Bus) {
        self.index = index
        self.bus = bus
        r = .allocate(capacity: 16); r.initialize(repeating: 0, count: 16)
        bank = .allocate(capacity: 48); bank.initialize(repeating: 0, count: 48)
        bankSPSR = .allocate(capacity: 6); bankSPSR.initialize(repeating: 0, count: 6)
        conditions = .allocate(capacity: 16); conditions.initialize(repeating: 0, count: 16)
        fetchTable = .allocate(capacity: 65536); fetchTable.initialize(repeating: nil, count: 65536)
        loadTable = .allocate(capacity: 65536); loadTable.initialize(repeating: nil, count: 65536)
        storeTable = .allocate(capacity: 65536); storeTable.initialize(repeating: nil, count: 65536)
        for flags in 0..<16 {
            let n = flags & 8 != 0, z = flags & 4 != 0, c = flags & 2 != 0, v = flags & 1 != 0
            let pass = [z, !z, c, !c, n, !n, v, !v, c && !z, !c || z, n == v, n != v, !z && n == v, z || n != v, true, false]
            for (i, p) in pass.enumerated() where p { conditions[i] |= 1 << UInt32(flags) }
        }
    }

    deinit {
        r.deallocate(); bank.deallocate(); bankSPSR.deallocate(); conditions.deallocate()
        fetchTable.deallocate(); loadTable.deallocate(); storeTable.deallocate()
    }

    public func reset(pc: UInt32) {
        for i in 0..<16 { r[i] = 0 }
        for i in 0..<48 { bank[i] = 0 }
        for i in 0..<6 { bankSPSR[i] = 0 }
        cpsr = 0xD3; spsr = 0; self.pc = pc
    }

    func state(_ s: Snapshot) {
        s.bytes(r, 64); s.bytes(bank, 192); s.bytes(bankSPSR, 24)
        s.value(&cpsr); s.value(&spsr); s.value(&pc); s.value(&irqLine); s.value(&fiqLine)
    }

    // MARK: Modes and exceptions

    private static func row(_ mode: UInt32) -> Int {
        switch mode & 0x1F {
        case 0x11: return 1
        case 0x12: return 2
        case 0x13: return 3
        case 0x17: return 4
        case 0x1B: return 5
        default: return 0
        }
    }

    private func switchMode(to mode: UInt32) {
        let from = Self.row(cpsr), to = Self.row(mode)
        if from == to { return }
        // r8-r12 are banked only for FIQ. Slots: 0-4 r8-r12, 5-6 r13-r14.
        if from == 1 || to == 1 {
            let old = (from == 1 ? 1 : 0) * 8, new = (to == 1 ? 1 : 0) * 8
            for i in 0..<5 { bank[old + i] = r[8 + i]; r[8 + i] = bank[new + i] }
        }
        bank[from * 8 + 5] = r[13]; bank[from * 8 + 6] = r[14]
        r[13] = bank[to * 8 + 5]; r[14] = bank[to * 8 + 6]
        bankSPSR[from] = spsr; spsr = bankSPSR[to]
    }

    public func setCPSR(_ value: UInt32) {
        switchMode(to: value)
        cpsr = value
        if irqLine || fiqLine { remaining = 0 }
    }

    private func exception(mode: UInt32, vector: UInt32, link: UInt32) {
        let old = cpsr
        switchMode(to: mode)
        spsr = old
        cpsr = (old & ~0xBF) | mode | 0x80 | (mode == 0x11 ? 0x40 : old & 0x40)
        r[14] = link
        pc = vector
    }

    /// Takes a pending interrupt if the core allows it.
    public func serviceInterrupts() {
        if fiqLine && cpsr & 0x40 == 0 {
            exception(mode: 0x11, vector: 0x1C, link: pc &+ 4)
        } else if irqLine && cpsr & 0x80 == 0 {
            exception(mode: 0x12, vector: 0x18, link: pc &+ 4)
        }
    }

    // MARK: Memory

    @inline(__always) func load32(_ a: UInt32) -> UInt32 {
        let v: UInt32
        if let p = loadTable[Int(a >> 16)] {
            v = p.load(fromByteOffset: Int(a & 0xFFFC), as: UInt32.self)
        } else { v = bus.busRead(a & ~3, size: 4, core: index) }
        let rot = (a & 3) << 3
        return rot == 0 ? v : (v >> rot) | (v << (32 &- rot))
    }
    @inline(__always) func load16(_ a: UInt32) -> UInt32 {
        if let p = loadTable[Int(a >> 16)] {
            return UInt32(p.load(fromByteOffset: Int(a & 0xFFFE), as: UInt16.self))
        }
        return bus.busRead(a & ~1, size: 2, core: index)
    }
    @inline(__always) func load8(_ a: UInt32) -> UInt32 {
        if let p = loadTable[Int(a >> 16)] {
            return UInt32(p.load(fromByteOffset: Int(a & 0xFFFF), as: UInt8.self))
        }
        return bus.busRead(a, size: 1, core: index)
    }
    @inline(__always) func store32(_ a: UInt32, _ v: UInt32) {
        if let p = storeTable[Int(a >> 16)] {
            p.storeBytes(of: v, toByteOffset: Int(a & 0xFFFC), as: UInt32.self)
        } else { bus.busWrite(a & ~3, v, size: 4, core: index) }
    }
    @inline(__always) func store16(_ a: UInt32, _ v: UInt32) {
        if let p = storeTable[Int(a >> 16)] {
            p.storeBytes(of: UInt16(truncatingIfNeeded: v), toByteOffset: Int(a & 0xFFFE), as: UInt16.self)
        } else { bus.busWrite(a & ~1, v & 0xFFFF, size: 2, core: index) }
    }
    @inline(__always) func store8(_ a: UInt32, _ v: UInt32) {
        if let p = storeTable[Int(a >> 16)] {
            p.storeBytes(of: UInt8(truncatingIfNeeded: v), toByteOffset: Int(a & 0xFFFF), as: UInt8.self)
        } else { bus.busWrite(a, v & 0xFF, size: 1, core: index) }
    }

    // MARK: Execution

    /// Runs up to `count` instructions and returns how many ran. Stops early
    /// when a device access or a mode change calls for an interrupt check.
    public func run(_ count: Int) -> Int {
        remaining = count
        var done = 0
        while remaining > 0 {
            remaining &-= 1
            done &+= 1
            step()
        }
        return done
    }

    @inline(__always) public func step() {
        let at = pc
        if cpsr & 0x20 == 0 {
            let op: UInt32
            if let p = fetchTable[Int(at >> 16)] {
                op = p.load(fromByteOffset: Int(at & 0xFFFC), as: UInt32.self)
            } else { op = bus.busRead(at & ~3, size: 4, core: index) }
            r[15] = at &+ 8
            pc = at &+ 4
            if op >> 28 == 14 || (conditions[Int(op >> 28)] >> (cpsr >> 28)) & 1 != 0 { arm(op) }
        } else {
            let op: UInt32
            if let p = fetchTable[Int(at >> 16)] {
                op = UInt32(p.load(fromByteOffset: Int(at & 0xFFFE), as: UInt16.self))
            } else { op = bus.busRead(at & ~1, size: 2, core: index) }
            r[15] = at &+ 4
            pc = at &+ 2
            thumb(op)
        }
    }

    @inline(__always) private func setNZ(_ v: UInt32) {
        cpsr = (cpsr & 0x3FFF_FFFF) | (v & 0x8000_0000) | (v == 0 ? 0x4000_0000 : 0)
    }
    @inline(__always) private func setNZC(_ v: UInt32, _ c: UInt32) {
        cpsr = (cpsr & 0x1FFF_FFFF) | (v & 0x8000_0000) | (v == 0 ? 0x4000_0000 : 0) | (c << 29)
    }
    @inline(__always) private func adds(_ a: UInt32, _ b: UInt32, _ carry: UInt32) -> UInt32 {
        let wide = UInt64(a) &+ UInt64(b) &+ UInt64(carry)
        let v = UInt32(truncatingIfNeeded: wide)
        let over = (~(a ^ b) & (a ^ v)) >> 31
        cpsr = (cpsr & 0x0FFF_FFFF) | (v & 0x8000_0000) | (v == 0 ? 0x4000_0000 : 0)
            | (UInt32(truncatingIfNeeded: wide >> 32) << 29) | (over << 28)
        return v
    }
    @inline(__always) private func subs(_ a: UInt32, _ b: UInt32) -> UInt32 { adds(a, ~b, 1) }
    @inline(__always) private var carry: UInt32 { (cpsr >> 29) & 1 }

    /// Barrel shifter for a register amount or a decoded immediate amount.
    /// `amount` is 0...255 with register semantics.
    @inline(__always) private func shift(_ v: UInt32, _ type: UInt32, _ amount: UInt32, _ c: inout UInt32) -> UInt32 {
        if amount == 0 { return v }
        switch type {
        case 0:
            if amount < 32 { c = (v >> (32 &- amount)) & 1; return v << amount }
            c = amount == 32 ? v & 1 : 0
            return 0
        case 1:
            if amount < 32 { c = (v >> (amount &- 1)) & 1; return v >> amount }
            c = amount == 32 ? v >> 31 : 0
            return 0
        case 2:
            if amount < 32 {
                c = (v >> (amount &- 1)) & 1
                return UInt32(bitPattern: Int32(bitPattern: v) >> Int32(amount))
            }
            c = v >> 31
            return UInt32(bitPattern: Int32(bitPattern: v) >> 31)
        default:
            let k = amount & 31
            if k == 0 { c = v >> 31; return v }
            let out = (v >> k) | (v << (32 &- k))
            c = out >> 31
            return out
        }
    }

    @inline(__always) private func immediateShift(_ op: UInt32, _ c: inout UInt32) -> UInt32 {
        let v = r[Int(op & 15)], type = (op >> 5) & 3, amount = (op >> 7) & 31
        if amount == 0 {
            if type == 0 { return v }
            if type == 3 { // RRX
                let old = c
                c = v & 1
                return (v >> 1) | (old << 31)
            }
            return shift(v, type, 32, &c)
        }
        return shift(v, type, amount, &c)
    }

    @inline(__always) private func arm(_ op: UInt32) {
        switch (op >> 25) & 7 {
        case 0:
            if op & 0x90 == 0x90 {
                extraLoadStoreOrMultiply(op)
            } else if op & 0x0190_0000 == 0x0100_0000 {
                misc(op)
            } else {
                var c = carry
                let b: UInt32
                if op & 0x10 == 0 {
                    b = immediateShift(op, &c)
                    dataProcessing(op, r[Int((op >> 16) & 15)], b, c)
                } else {
                    // The shift amount costs a cycle, so PC reads one word further.
                    r[15] &+= 4
                    b = shift(r[Int(op & 15)], (op >> 5) & 3, r[Int((op >> 8) & 15)] & 0xFF, &c)
                    dataProcessing(op, r[Int((op >> 16) & 15)], b, c)
                }
            }
        case 1:
            let rot = (op >> 7) & 30, imm = op & 0xFF
            if op & 0x0190_0000 == 0x0100_0000 {
                if op & 0x0020_0000 != 0 { msr(op, rot == 0 ? imm : (imm >> rot) | (imm << (32 &- rot))) }
                else { undefined(op) }
                return
            }
            var c = carry
            var b = imm
            if rot != 0 { b = (imm >> rot) | (imm << (32 &- rot)); c = b >> 31 }
            dataProcessing(op, r[Int((op >> 16) & 15)], b, c)
        case 2:
            singleTransfer(op, op & 0xFFF)
        case 3:
            if op & 0x10 != 0 { undefined(op); return }
            var c = carry
            singleTransfer(op, immediateShift(op, &c))
        case 4:
            blockTransfer(op)
        case 5:
            if op & 0x0100_0000 != 0 { r[14] = pc }
            pc = r[15] &+ UInt32(bitPattern: Int32(bitPattern: op << 8) >> 6)
        case 7 where op & 0x0100_0000 != 0:
            exception(mode: 0x13, vector: 0x08, link: pc)
        default:
            undefined(op)
        }
    }

    private func undefined(_ op: UInt32) {
        undefinedCount += 1
        lastUndefined = (r[15], op)
        exception(mode: 0x1B, vector: 0x04, link: pc)
    }

    @inline(__always) private func dataProcessing(_ op: UInt32, _ a: UInt32, _ b: UInt32, _ c: UInt32) {
        let rd = Int((op >> 12) & 15)
        let v: UInt32
        if op & 0x0010_0000 == 0 {
            switch (op >> 21) & 15 {
            case 0: v = a & b
            case 1: v = a ^ b
            case 2: v = a &- b
            case 3: v = b &- a
            case 4: v = a &+ b
            case 5: v = a &+ b &+ carry
            case 6: v = a &- b &- 1 &+ carry
            case 7: v = b &- a &- 1 &+ carry
            case 12: v = a | b
            case 13: v = b
            case 14: v = a & ~b
            default: v = ~b
            }
            if rd == 15 { pc = v & ~3 } else { r[rd] = v }
            return
        }
        switch (op >> 21) & 15 {
        case 0: v = a & b; setNZC(v, c)
        case 1: v = a ^ b; setNZC(v, c)
        case 2: v = subs(a, b)
        case 3: v = subs(b, a)
        case 4: v = adds(a, b, 0)
        case 5: v = adds(a, b, carry)
        case 6: v = adds(a, ~b, carry)
        case 7: v = adds(b, ~a, carry)
        case 8: setNZC(a & b, c); return
        case 9: setNZC(a ^ b, c); return
        case 10: _ = subs(a, b); return
        case 11: _ = adds(a, b, 0); return
        case 12: v = a | b; setNZC(v, c)
        case 13: v = b; setNZC(v, c)
        case 14: v = a & ~b; setNZC(v, c)
        default: v = ~b; setNZC(v, c)
        }
        if rd == 15 {
            // Exception return: the S bit with PC as destination restores CPSR.
            setCPSR(spsr)
            pc = v & (cpsr & 0x20 != 0 ? ~1 : ~3)
        } else { r[rd] = v }
    }

    private func misc(_ op: UInt32) {
        if op & 0x0FFF_FFF0 == 0x012F_FF10 {
            let t = r[Int(op & 15)]
            if t & 1 != 0 { cpsr |= 0x20; pc = t & ~1 } else { pc = t & ~3 }
        } else if op & 0x0FBF_0FFF == 0x010F_0000 {
            r[Int((op >> 12) & 15)] = op & 0x0040_0000 != 0 ? spsr : cpsr
        } else if op & 0x0FB0_FFF0 == 0x0120_F000 {
            msr(op, r[Int(op & 15)])
        } else {
            undefined(op)
        }
    }

    private func msr(_ op: UInt32, _ value: UInt32) {
        var mask: UInt32 = 0
        if op & 0x0001_0000 != 0 { mask |= 0xFF }
        if op & 0x0002_0000 != 0 { mask |= 0xFF00 }
        if op & 0x0004_0000 != 0 { mask |= 0xFF_0000 }
        if op & 0x0008_0000 != 0 { mask |= 0xFF00_0000 }
        if op & 0x0040_0000 != 0 {
            spsr = (spsr & ~mask) | (value & mask)
        } else {
            if cpsr & 0x1F == 0x10 { mask &= 0xFF00_0000 }
            mask &= ~0x20
            setCPSR((cpsr & ~mask) | (value & mask))
        }
    }

    private func extraLoadStoreOrMultiply(_ op: UInt32) {
        if op & 0x60 != 0 { halfwordTransfer(op); return }
        let rm = r[Int(op & 15)], rs = r[Int((op >> 8) & 15)]
        if op & 0x0100_0000 != 0 { // SWP, SWPB
            let a = r[Int((op >> 16) & 15)]
            let old: UInt32
            if op & 0x0040_0000 != 0 { old = load8(a); store8(a, rm) } else { old = load32(a); store32(a, rm) }
            r[Int((op >> 12) & 15)] = old
            return
        }
        let hi = Int((op >> 16) & 15), lo = Int((op >> 12) & 15)
        if op & 0x0080_0000 == 0 { // MUL, MLA
            var v = rm &* rs
            if op & 0x0020_0000 != 0 { v = v &+ r[lo] }
            r[hi] = v
            if op & 0x0010_0000 != 0 { setNZ(v) }
            return
        }
        var v: UInt64
        if op & 0x0040_0000 != 0 {
            v = UInt64(bitPattern: Int64(Int32(bitPattern: rm)) &* Int64(Int32(bitPattern: rs)))
        } else { v = UInt64(rm) &* UInt64(rs) }
        if op & 0x0020_0000 != 0 { v = v &+ (UInt64(r[hi]) << 32 | UInt64(r[lo])) }
        r[lo] = UInt32(truncatingIfNeeded: v)
        r[hi] = UInt32(truncatingIfNeeded: v >> 32)
        if op & 0x0010_0000 != 0 {
            cpsr = (cpsr & 0x3FFF_FFFF) | (r[hi] & 0x8000_0000) | (v == 0 ? 0x4000_0000 : 0)
        }
    }

    @inline(__always) private func halfwordTransfer(_ op: UInt32) {
        let rn = Int((op >> 16) & 15), rd = Int((op >> 12) & 15)
        let offset = op & 0x0040_0000 != 0 ? ((op >> 4) & 0xF0) | (op & 15) : r[Int(op & 15)]
        let base = r[rn]
        let moved = op & 0x0080_0000 != 0 ? base &+ offset : base &- offset
        let pre = op & 0x0100_0000 != 0
        let a = pre ? moved : base
        let writeback = !pre || op & 0x0020_0000 != 0
        if op & 0x0010_0000 == 0 {
            if op & 0x60 != 0x20 { undefined(op); return } // LDRD and STRD are ARMv5
            store16(a, rd == 15 ? r[15] &+ 4 : r[rd])
            if writeback { r[rn] = moved }
            return
        }
        var v: UInt32
        switch (op >> 5) & 3 {
        case 1:
            v = load16(a)
            if a & 1 != 0 { v = (v >> 8) | (v << 24) }
        case 2:
            v = UInt32(bitPattern: Int32(Int8(truncatingIfNeeded: load8(a))))
        default:
            // A misaligned LDRSH on ARM7TDMI returns the sign-extended byte.
            if a & 1 != 0 { v = UInt32(bitPattern: Int32(Int8(truncatingIfNeeded: load8(a)))) }
            else { v = UInt32(bitPattern: Int32(Int16(truncatingIfNeeded: load16(a)))) }
        }
        if writeback { r[rn] = moved }
        if rd == 15 { pc = v & ~3 } else { r[rd] = v }
    }

    @inline(__always) private func singleTransfer(_ op: UInt32, _ offset: UInt32) {
        let rn = Int((op >> 16) & 15), rd = Int((op >> 12) & 15)
        let base = r[rn]
        let moved = op & 0x0080_0000 != 0 ? base &+ offset : base &- offset
        let pre = op & 0x0100_0000 != 0
        let a = pre ? moved : base
        let writeback = !pre || op & 0x0020_0000 != 0
        if op & 0x0010_0000 != 0 {
            let v = op & 0x0040_0000 != 0 ? load8(a) : load32(a)
            if writeback { r[rn] = moved }
            if rd == 15 { pc = v & ~3 } else { r[rd] = v }
        } else {
            let v = rd == 15 ? r[15] &+ 4 : r[rd]
            if op & 0x0040_0000 != 0 { store8(a, v) } else { store32(a, v) }
            if writeback { r[rn] = moved }
        }
    }

    private func blockTransfer(_ op: UInt32) {
        let rn = Int((op >> 16) & 15)
        var list = op & 0xFFFF
        let base = r[rn]
        let up = op & 0x0080_0000 != 0, pre = op & 0x0100_0000 != 0
        let loading = op & 0x0010_0000 != 0, s = op & 0x0040_0000 != 0
        var bytes = UInt32(list.nonzeroBitCount) << 2
        if list == 0 { list = 0x8000; bytes = 0x40 } // ARM7 transfers PC and moves the base by 0x40.
        let moved = up ? base &+ bytes : base &- bytes
        var a = up ? base : moved
        if pre == up { a = a &+ 4 }
        // With S set and no PC load, the user bank is transferred.
        let restore = s && loading && list & 0x8000 != 0
        let userBank = s && !restore
        let saved = cpsr
        if userBank { switchMode(to: 0x1F); cpsr = (cpsr & ~0x1F) | 0x1F }
        let writeback = op & 0x0020_0000 != 0
        if loading {
            if writeback && !userBank { r[rn] = moved }
            var target: UInt32 = 0
            var bits = list
            while bits != 0 {
                let i = bits.trailingZeroBitCount
                bits &= bits &- 1
                let v = load32(a & ~3)
                if i == 15 { target = v } else { r[i] = v }
                a = a &+ 4
            }
            if userBank { switchMode(to: saved); cpsr = saved }
            if userBank && writeback { r[rn] = moved }
            if list & 0x8000 != 0 {
                if restore { setCPSR(spsr) }
                pc = target & (cpsr & 0x20 != 0 ? ~1 : ~3)
            }
        } else {
            var bits = list
            var first = true
            while bits != 0 {
                let i = bits.trailingZeroBitCount
                bits &= bits &- 1
                // The base is stored unmodified only when it is the first register.
                let v = i == 15 ? r[15] &+ 4 : (i == rn && writeback && !first ? moved : r[i])
                store32(a, v)
                first = false
                a = a &+ 4
            }
            if userBank { switchMode(to: saved); cpsr = saved }
            if writeback { r[rn] = moved }
        }
    }

    // MARK: Thumb

    @inline(__always) private func thumb(_ op: UInt32) {
        let rd = Int(op & 7), rs = Int((op >> 3) & 7)
        switch op >> 11 {
        case 0, 1, 2:
            var c = carry
            let type = op >> 11, n = (op >> 6) & 31
            let v = n == 0 ? (type == 0 ? r[rs] : shift(r[rs], type, 32, &c)) : shift(r[rs], type, n, &c)
            r[rd] = v
            setNZC(v, c)
        case 3:
            let b = op & 0x400 != 0 ? (op >> 6) & 7 : r[Int((op >> 6) & 7)]
            r[rd] = op & 0x200 != 0 ? subs(r[rs], b) : adds(r[rs], b, 0)
        case 4: r[Int((op >> 8) & 7)] = op & 0xFF; setNZ(op & 0xFF)
        case 5: _ = subs(r[Int((op >> 8) & 7)], op & 0xFF)
        case 6: let d = Int((op >> 8) & 7); r[d] = adds(r[d], op & 0xFF, 0)
        case 7: let d = Int((op >> 8) & 7); r[d] = subs(r[d], op & 0xFF)
        case 8:
            if op & 0x400 == 0 { thumbALU(op, rd, rs) } else { thumbHigh(op) }
        case 9: r[Int((op >> 8) & 7)] = load32((r[15] & ~3) &+ ((op & 0xFF) << 2))
        case 10, 11:
            let a = r[rs] &+ r[Int((op >> 6) & 7)]
            switch (op >> 9) & 7 {
            case 0: store32(a, r[rd])
            case 1: store16(a, r[rd])
            case 2: store8(a, r[rd])
            case 3: r[rd] = UInt32(bitPattern: Int32(Int8(truncatingIfNeeded: load8(a))))
            case 4: r[rd] = load32(a)
            case 5:
                let v = load16(a)
                r[rd] = a & 1 != 0 ? (v >> 8) | (v << 24) : v
            case 6: r[rd] = load8(a)
            default:
                r[rd] = a & 1 != 0 ? UInt32(bitPattern: Int32(Int8(truncatingIfNeeded: load8(a))))
                    : UInt32(bitPattern: Int32(Int16(truncatingIfNeeded: load16(a))))
            }
        case 12: store32(r[rs] &+ ((op >> 4) & 0x7C), r[rd])
        case 13: r[rd] = load32(r[rs] &+ ((op >> 4) & 0x7C))
        case 14: store8(r[rs] &+ ((op >> 6) & 31), r[rd])
        case 15: r[rd] = load8(r[rs] &+ ((op >> 6) & 31))
        case 16: store16(r[rs] &+ ((op >> 5) & 0x3E), r[rd])
        case 17:
            let a = r[rs] &+ ((op >> 5) & 0x3E), v = load16(a)
            r[rd] = a & 1 != 0 ? (v >> 8) | (v << 24) : v
        case 18: store32(r[13] &+ ((op & 0xFF) << 2), r[Int((op >> 8) & 7)])
        case 19: r[Int((op >> 8) & 7)] = load32(r[13] &+ ((op & 0xFF) << 2))
        case 20: r[Int((op >> 8) & 7)] = (r[15] & ~3) &+ ((op & 0xFF) << 2)
        case 21: r[Int((op >> 8) & 7)] = r[13] &+ ((op & 0xFF) << 2)
        case 22, 23: thumbStack(op)
        case 24, 25: thumbMultiple(op)
        case 26, 27:
            let cond = (op >> 8) & 15
            if cond == 15 { exception(mode: 0x13, vector: 0x08, link: pc); return }
            if cond == 14 { undefined(op); return }
            if (conditions[Int(cond)] >> (cpsr >> 28)) & 1 != 0 {
                pc = r[15] &+ UInt32(bitPattern: Int32(Int8(truncatingIfNeeded: op)) << 1)
            }
        case 28: pc = r[15] &+ UInt32(bitPattern: (Int32(bitPattern: op << 21) >> 20))
        case 30: r[14] = r[15] &+ UInt32(bitPattern: (Int32(bitPattern: op << 21) >> 9))
        case 31:
            let target = r[14] &+ ((op & 0x7FF) << 1)
            r[14] = pc | 1
            pc = target & ~1
        default: undefined(op)
        }
    }

    @inline(__always) private func thumbALU(_ op: UInt32, _ rd: Int, _ rs: Int) {
        let a = r[rd], b = r[rs]
        var c = carry
        switch (op >> 6) & 15 {
        case 0: r[rd] = a & b; setNZ(r[rd])
        case 1: r[rd] = a ^ b; setNZ(r[rd])
        case 2: let v = shift(a, 0, b & 0xFF, &c); r[rd] = v; setNZC(v, c)
        case 3: let v = shift(a, 1, b & 0xFF, &c); r[rd] = v; setNZC(v, c)
        case 4: let v = shift(a, 2, b & 0xFF, &c); r[rd] = v; setNZC(v, c)
        case 5: r[rd] = adds(a, b, c)
        case 6: r[rd] = adds(a, ~b, c)
        case 7: let v = shift(a, 3, b & 0xFF, &c); r[rd] = v; setNZC(v, c)
        case 8: setNZ(a & b)
        case 9: r[rd] = subs(0, b)
        case 10: _ = subs(a, b)
        case 11: _ = adds(a, b, 0)
        case 12: r[rd] = a | b; setNZ(r[rd])
        case 13: r[rd] = a &* b; setNZ(r[rd])
        case 14: r[rd] = a & ~b; setNZ(r[rd])
        default: r[rd] = ~b; setNZ(r[rd])
        }
    }

    @inline(__always) private func thumbHigh(_ op: UInt32) {
        let d = Int((op & 7) | ((op >> 4) & 8)), v = r[Int((op >> 3) & 15)]
        switch (op >> 8) & 3 {
        case 0: if d == 15 { pc = (r[15] &+ v) & ~1 } else { r[d] = r[d] &+ v }
        case 1: _ = subs(r[d], v)
        case 2: if d == 15 { pc = v & ~1 } else { r[d] = v }
        default:
            if v & 1 != 0 { pc = v & ~1 } else { cpsr &= ~0x20; pc = v & ~3 }
        }
    }

    private func thumbStack(_ op: UInt32) {
        if op & 0xF00 == 0 {
            let n = (op & 0x7F) << 2
            r[13] = op & 0x80 != 0 ? r[13] &- n : r[13] &+ n
            return
        }
        guard op & 0x600 == 0x400 else { undefined(op); return }
        var list = op & 0xFF
        if op & 0x800 == 0 {
            if op & 0x100 != 0 { list |= 0x4000 }
            var a = r[13] &- UInt32(list.nonzeroBitCount) << 2
            r[13] = a
            while list != 0 {
                store32(a, r[list.trailingZeroBitCount])
                list &= list &- 1
                a = a &+ 4
            }
        } else {
            var a = r[13]
            while list != 0 {
                r[list.trailingZeroBitCount] = load32(a)
                list &= list &- 1
                a = a &+ 4
            }
            if op & 0x100 != 0 { pc = load32(a) & ~1; a = a &+ 4 }
            r[13] = a
        }
    }

    private func thumbMultiple(_ op: UInt32) {
        let rb = Int((op >> 8) & 7)
        var list = op & 0xFF, a = r[rb]
        if list == 0 {
            if op & 0x800 != 0 { pc = load32(a) & ~1 } else { store32(a, r[15] &+ 2) }
            r[rb] = a &+ 0x40
            return
        }
        let end = a &+ UInt32(list.nonzeroBitCount) << 2
        if op & 0x800 != 0 {
            r[rb] = end
            while list != 0 {
                r[list.trailingZeroBitCount] = load32(a)
                list &= list &- 1
                a = a &+ 4
            }
        } else {
            var first = true
            while list != 0 {
                let i = list.trailingZeroBitCount
                store32(a, i == rb && !first ? end : r[i])
                first = false
                list &= list &- 1
                a = a &+ 4
            }
            r[rb] = end
        }
    }
}
