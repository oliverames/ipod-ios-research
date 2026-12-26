import XCTest
@testable import IPodCore

/// Short programs whose encodings came from an assembler, with results worked
/// out from the ARM Architecture Reference Manual.
final class ProcessorTests: XCTestCase {
    private static let base = Machine.ramBase

    /// Runs `words` from the start of memory for as many steps as there are words, or `steps`.
    private func run(_ words: [UInt32], steps: Int? = nil) -> (ARM7, Machine) {
        let m = Machine(disk: MemoryDisk(sectors: 64))
        for (i, w) in words.enumerated() { m.ram.storeBytes(of: w, toByteOffset: i * 4, as: UInt32.self) }
        let c = m.cores[0]
        c.reset(pc: Self.base)
        for _ in 0..<(steps ?? words.count) { c.step() }
        return (c, m)
    }

    func testAdditionSetsAllFlags() {
        // movs r0,#0x80000000; adds r1,r0,r0; adc r2,r0,#0; mrs r3,cpsr
        let (c, _) = run([0xE3B0_0102, 0xE090_1000, 0xE2A0_2000, 0xE10F_3000])
        XCTAssertEqual(c.r[1], 0)
        XCTAssertEqual(c.r[2], 0x8000_0001)
        XCTAssertEqual(c.r[3], 0x7000_00D3, "Z, C and V set, N clear")
    }

    func testConditionsAndBorrow() {
        // mvn r0,#0; cmp r0,#1; movhi r1,#1; movlt r2,#2; subs r3,r1,#2; sbcs r4,r1,#0
        let (c, _) = run([0xE3E0_0000, 0xE350_0001, 0x83A0_1001, 0xB3A0_2002, 0xE251_3002, 0xE2D1_4000])
        XCTAssertEqual(c.r[1], 1)
        XCTAssertEqual(c.r[2], 2)
        XCTAssertEqual(c.r[3], 0xFFFF_FFFF)
        XCTAssertEqual(c.r[4], 0)
    }

    func testShifterEdges() {
        // r0=3; lsr #1; ror #1; rrx; lsl by 33; lsl by 32; asr #32
        let (c, _) = run([0xE3A0_0003, 0xE1B0_10A0, 0xE1B0_20E0, 0xE1B0_3060, 0xE3A0_4021, 0xE1B0_5410,
                          0xE3A0_4020, 0xE1B0_6410, 0xE1B0_7040])
        XCTAssertEqual(c.r[1], 1)
        XCTAssertEqual(c.r[2], 0x8000_0001)
        XCTAssertEqual(c.r[3], 0x8000_0001, "the carry from the rotate comes in at the top")
        XCTAssertEqual(c.r[5], 0)
        XCTAssertEqual(c.r[6], 0)
        XCTAssertEqual(c.r[7], 0)
        XCTAssertEqual(c.cpsr & 0x2000_0000, 0, "asr #32 carries out the sign")
    }

    func testLongMultiplication() {
        // r0=-1 r1=2; umull r2,r3; smull r4,r5; r6=5; mla r7,r1,r6,r6; umlal r8,r9 from 1
        let (c, _) = run([0xE3E0_0000, 0xE3A0_1002, 0xE083_2190, 0xE0C5_4190, 0xE3A0_6005, 0xE027_6691,
                          0xE3A0_8001, 0xE3A0_9000, 0xE0A9_8190])
        XCTAssertEqual([c.r[2], c.r[3]], [0xFFFF_FFFE, 1])
        XCTAssertEqual([c.r[4], c.r[5]], [0xFFFF_FFFE, 0xFFFF_FFFF])
        XCTAssertEqual(c.r[7], 15)
        XCTAssertEqual([c.r[8], c.r[9]], [0xFFFF_FFFF, 1])
    }

    func testUnalignedAndNarrowTransfers() {
        // Store 0x91A23344, then ldr +1, ldrh +2, ldrsb +3, ldrb post, strh pre, ldr, swp, ldrsh
        let (c, _) = run([0xE3A0_8201, 0xE388_8A01, 0xE59F_0020, 0xE588_0000, 0xE598_1001, 0xE1D8_20B2, 0xE1D8_30D3,
                          0xE4D8_4001, 0xE1E8_00B7, 0xE598_5000, 0xE108_6091, 0xE1D8_70F0, 0x91A2_3344], steps: 12)
        XCTAssertEqual(c.r[1], 0x4491_A233, "a misaligned word load rotates")
        XCTAssertEqual(c.r[2], 0x91A2)
        XCTAssertEqual(c.r[3], 0xFFFF_FF91)
        XCTAssertEqual(c.r[4], 0x44)
        XCTAssertEqual(c.r[8], 0x1000_1008)
        XCTAssertEqual(c.r[5], 0x3344)
        XCTAssertEqual(c.r[6], 0x3344)
        XCTAssertEqual(c.r[7], 0xFFFF_A233)
    }

    func testBlockTransfers() {
        // stmdb r8!,{r0-r2}; ldmia r8,{r3-r5}; ldmib r8,{r6,r7}; add r9,pc,#0
        let (c, _) = run([0xE3A0_0001, 0xE3A0_1002, 0xE3A0_2003, 0xE3A0_8201, 0xE288_8A02, 0xE928_0007,
                          0xE898_0038, 0xE998_00C0, 0xE28F_9000])
        XCTAssertEqual(c.r[8], 0x1000_1FF4)
        XCTAssertEqual([c.r[3], c.r[4], c.r[5], c.r[6], c.r[7]], [1, 2, 3, 2, 3])
        XCTAssertEqual(c.r[9], Self.base + 0x28)
    }

    func testBankedStacksAndSoftwareInterrupt() {
        // irq sp=0x20, svc sp=0x30, mov r0,sp, swi 5
        let (c, m) = run([0xE321_F0D2, 0xE3A0_D020, 0xE321_F0D3, 0xE3A0_D030, 0xE321_F013, 0xE1A0_000D, 0xEF00_0005])
        XCTAssertEqual(c.r[0], 0x30)
        XCTAssertEqual(c.pc, 8)
        XCTAssertEqual(c.r[14], Self.base + 28)
        XCTAssertEqual(c.spsr, 0x13)
        XCTAssertEqual(c.cpsr & 0xFF, 0x93)
        withExtendedLifetime(m) {}
    }

    func testThumb() {
        let m = Machine(disk: MemoryDisk(sectors: 64))
        let code: [UInt16] = [
            // movs r0,#200; adds r0,#100; lsls r1,r0,#4; negs r2,r0; push {r0,r1}; pop {r3,r6}; mov r8,r0; add r8,r1; mov r7,r8
            0x20C8, 0x3064, 0x0101, 0x4242, 0xB403, 0xBC48, 0x4680, 0x4488, 0x4647,
            // bl +2; movs r5,#9; movs r4,#7; cmp r4,#8; blt +2; movs r4,#0; muls r4,r0; movs r1,#0; mvns r1,r1; adds r1,#1
            0xF000, 0xF801, 0x2509, 0x2407, 0x2C08, 0xDB00, 0x2400, 0x4344, 0x2100, 0x43C9, 0x3101,
        ]
        for (i, h) in code.enumerated() { m.ram.storeBytes(of: h, toByteOffset: 0x100 + i * 2, as: UInt16.self) }
        // r4 = code | 1; bx r4
        for (i, w) in [0xE3A0_4201, 0xE284_4C01, 0xE384_5001, 0xE12F_FF15].enumerated() {
            m.ram.storeBytes(of: UInt32(w), toByteOffset: i * 4, as: UInt32.self)
        }
        let c = m.cores[0]
        c.reset(pc: Self.base)
        for _ in 0..<4 { c.step() }
        c.r[13] = Self.base + 0x1000
        while c.pc < Self.base + 0x100 + UInt32(code.count * 2) { c.step() }
        XCTAssertNotEqual(c.cpsr & 0x20, 0)
        XCTAssertEqual(c.r[2], UInt32(bitPattern: -300))
        XCTAssertEqual([c.r[3], c.r[6]], [300, 4800])
        XCTAssertEqual(c.r[7], 5100)
        XCTAssertEqual(c.r[5], Self.base + 0x101, "the linked call skipped an instruction")
        XCTAssertEqual(c.r[4], 2100)
        XCTAssertEqual(c.r[1], 0)
        XCTAssertEqual(c.cpsr >> 28, 6, "Z and C")
        XCTAssertEqual(c.r[13], Self.base + 0x1000)
    }
}
