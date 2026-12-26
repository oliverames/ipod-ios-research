import XCTest
@testable import IPodCore

final class DeviceTests: XCTestCase {
    private func machine() -> Machine { Machine(disk: MemoryDisk(sectors: 64)) }

    func testUncachedAliasReachesMemory() {
        let m = machine()
        m.ram.storeBytes(of: 0x1234_5678, toByteOffset: 0x8000, as: UInt32.self)
        m.ram.storeBytes(of: 0xE590_1000, toByteOffset: 0, as: UInt32.self) // ldr r1,[r0]
        let c = m.cores[0]
        c.reset(pc: Machine.ramBase)
        c.r[0] = 0x9000_8000
        c.step()
        XCTAssertEqual(c.r[1], 0x1234_5678)
    }

    func testMailboxInterruptEndsWhenTheWordIsRead() {
        let m = machine()
        m.busWrite(0x6000_4024, 1 << 4, size: 4, core: 0)
        m.busWrite(0x6000_1004, 1, size: 4, core: 1) // status bits are only a flag
        XCTAssertFalse(m.cores[0].irqLine)
        m.busWrite(0x6000_1010, 0x8620_0000, size: 4, core: 1)
        XCTAssertTrue(m.cores[0].irqLine)
        _ = m.busRead(0x6000_1010, size: 4, core: 0)
        XCTAssertFalse(m.cores[0].irqLine)
    }

    /// Puts both cores to sleep so that only devices run.
    private func idle(_ m: Machine) {
        m.busWrite(0x6000_7000, 0x8000_0000, size: 4, core: 0)
        m.busWrite(0x6000_7004, 0x8000_0000, size: 4, core: 1)
    }

    func testWheelReports() {
        let m = machine()
        idle(m)
        m.busWrite(0x7000_C120, 0x8001_052A, size: 4, core: 0) // start reporting
        m.busWrite(0x7000_C100, 0x8000_0000, size: 4, core: 0)
        func next() -> UInt32 {
            m.run(milliseconds: 10)
            XCTAssertNotEqual(m.busRead(0x7000_C104, size: 4, core: 0) & 0x0400_0000, 0)
            let v = m.busRead(0x7000_C140, size: 4, core: 0)
            m.busWrite(0x7000_C104, 0x0400_0000, size: 4, core: 0)
            return v
        }
        m.wheel.apply(.touch(40))
        XCTAssertEqual(next(), 0xC028_001A)
        m.wheel.apply(.lift)
        XCTAssertEqual(next(), 0x8028_001A)
        m.wheel.apply(.press(.select))
        XCTAssertEqual(next(), 0x8028_011A)
        m.wheel.apply(.release(.select))
        m.wheel.apply(.press(.menu))
        XCTAssertEqual(next(), 0x8028_001A)
        XCTAssertEqual(next(), 0xC000_101A, "a ring button also touches the wheel")
    }

    func testMenuAndSelectReset() {
        let m = machine()
        idle(m)
        m.wheel.press(.menu); m.wheel.press(.select)
        m.run(milliseconds: 5000)
        m.wheel.release(.select)
        m.run(milliseconds: 3000)
        XCTAssertFalse(m.wheel.resetRequested, "letting go starts the count again")
        m.wheel.press(.select)
        m.run(milliseconds: 6100)
        XCTAssertTrue(m.wheel.resetRequested)
    }

    func testBacklightPin() {
        let m = machine()
        XCTAssertFalse(m.gpio.backlight)
        m.busWrite(0x6000_D814, 0x0808, size: 4, core: 0) // B3 is an output
        m.busWrite(0x6000_D824, 0x0808, size: 4, core: 0)
        XCTAssertTrue(m.gpio.backlight)
        m.busWrite(0x6000_D824, 0x0800, size: 4, core: 0)
        XCTAssertFalse(m.gpio.backlight)
    }

    func testDriveReadsBySectorAddress() {
        let disk = MemoryDisk(sectors: 64)
        for i in 0..<512 { disk.bytes[5 * 512 + i] = UInt8(truncatingIfNeeded: i * 7) }
        let m = Machine(disk: disk)
        idle(m)
        for (register, v) in [(0x1E8, 1), (0x1EC, 5), (0x1F0, 0), (0x1F4, 0), (0x1F8, 0x40), (0x1FC, 0x20)] {
            m.busWrite(0xC300_0000 + UInt32(register), UInt32(v), size: 1, core: 0)
        }
        m.run(milliseconds: 100)
        XCTAssertEqual(m.busRead(0xC300_01FC, size: 1, core: 0) & 0x88, 0x08, "data ready, not busy")
        for i in 0..<256 {
            let expected = UInt32(disk.bytes[5 * 512 + i * 2]) | UInt32(disk.bytes[5 * 512 + i * 2 + 1]) << 8
            XCTAssertEqual(m.busRead(0xC300_01E0, size: 2, core: 0) & 0xFFFF, expected)
        }
    }

    func testDirectScreenUpdate() {
        let v = machine().video
        func address(_ a: UInt32) { v.write(0x1_0000, a & 0xFFFF, size: 2); v.write(0x1_0000, a >> 16, size: 2) }
        address(0xE0000)
        for i in 0..<UInt32(320 * 240) { v.write(0, i & 0xFFFF, size: 2) }
        address(0x1F8)
        v.write(0, 0xFFFF_0000, size: 4)
        v.write(0x3_0000, 0x31, size: 2)
        XCTAssertEqual(v.frameCount, 1)
        XCTAssertEqual(v.panel[321], 321)
        XCTAssertEqual(v.panel[320 * 240 - 1], UInt16(truncatingIfNeeded: 320 * 240 - 1))
    }
}
