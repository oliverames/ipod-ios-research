/// I2C bus with the PCF50605 power manager (0x08) and the write-only WM8758
/// audio codec (0x1A). Transfers complete at once.
public final class I2C {
    unowned(unsafe) var machine: Machine!
    private var control: UInt32 = 0
    private var address: UInt32 = 0
    private var data: [UInt32] = [0, 0, 0, 0]
    private var pmu = [UInt8](repeating: 0, count: 256)
    private var pointer: UInt8 = 0
    private var clockOffset: Int
    /// Last value written to each codec register.
    public private(set) var codec = [UInt16](repeating: 0, count: 128)
    /// Battery reading, in millivolts.
    public var batteryMillivolts = 4050

    init(localTime: Int) {
        clockOffset = localTime
        pmu[0x00] = 0x00
        pmu[0x01] = 0x02 // on-key released
    }

    func state(_ s: Snapshot) {
        s.value(&control); s.value(&address); s.array(&data); s.array(&pmu); s.value(&pointer)
        s.value(&clockOffset); s.array(&codec); s.value(&batteryMillivolts)
    }
    func advanceClock(_ seconds: Int) { clockOffset += seconds }

    func read(_ offset: UInt32) -> UInt32 {
        switch offset {
        case 0x00: return control
        case 0x04: return address
        case 0x0C, 0x10, 0x14, 0x18: return data[Int(offset - 0x0C) >> 2]
        default: return 0 // never busy
        }
    }

    func write(_ offset: UInt32, _ v: UInt32, size: Int) {
        switch offset {
        case 0x00:
            control = v & 0x7F
            if v & 0x80 != 0 { transfer(count: Int((v >> 1) & 3) + 1, reading: v & 0x20 != 0) }
        case 0x04: address = v & 0xFF
        case 0x0C, 0x10, 0x14, 0x18: data[Int(offset - 0x0C) >> 2] = v & 0xFF
        default: break
        }
    }

    private func transfer(count: Int, reading: Bool) {
        let device = (address >> 1) & 0x7F
        machine.trace.i2c(device: device, reading: reading, bytes: reading ? [] : data[0..<count].map { UInt8($0) })
        if device == 0x08 {
            if reading {
                for i in 0..<count { data[i] = UInt32(readPMU(pointer)); pointer &+= 1 }
            } else {
                pointer = UInt8(data[0])
                for i in 1..<max(count, 1) { writePMU(pointer, UInt8(data[i])); pointer &+= 1 }
            }
        } else if device == 0x1A {
            if !reading && count >= 2 { codec[Int(data[0] >> 1)] = UInt16((data[0] & 1) << 8 | data[1]) }
        } else if reading {
            for i in 0..<count { data[i] = 0xFF }
        }
    }

    private func adc() -> Int {
        switch (pmu[0x2F] >> 1) & 7 {
        // The chip measures how far the battery is above 3 volts. Fitted to the levels the iPod shows.
        case 0, 1, 2, 3: return max(0, min(1023, (batteryMillivolts - 3000) * 1024 / 2400))
        default: return 0x200 // temperature and accessory inputs at mid scale
        }
    }

    private func readPMU(_ reg: UInt8) -> UInt8 {
        switch reg {
        case 0x02, 0x03, 0x04: let v = pmu[Int(reg)]; pmu[Int(reg)] = 0; return v
        case 0x0A...0x10: return clock()[Int(reg) - 0x0A]
        case 0x30: return UInt8(adc() >> 2)
        case 0x31: return UInt8(adc() & 3) | 0x80
        default: return pmu[Int(reg)]
        }
    }

    private func writePMU(_ reg: UInt8, _ v: UInt8) {
        if case 0x0A...0x10 = reg { setClock(Int(reg) - 0x0A, v); return }
        pmu[Int(reg)] = v
    }

    // MARK: Real-time clock: sec, min, hour, weekday, day, month, year in BCD

    private var seconds: Int { clockOffset + Int(machine.microseconds / 1_000_000) }

    private func clock() -> [UInt8] {
        let t = seconds, s = t % 86400, d = Self.civil(t / 86400)
        return [s % 60, s / 60 % 60, s / 3600, (t / 86400 + 4) % 7, d.day, d.month, d.year % 100].map(Self.bcd)
    }

    private func setClock(_ field: Int, _ v: UInt8) {
        var f = clock()
        f[field] = v
        let n = f.map { Int($0 >> 4) * 10 + Int($0 & 15) }
        let days = Self.days(2000 + n[6], max(1, min(12, n[5])), max(1, n[4]))
        clockOffset += days * 86400 + n[2] * 3600 + n[1] * 60 + n[0] - seconds
    }

    private static func bcd(_ v: Int) -> UInt8 { UInt8((v / 10) << 4 | v % 10) }

    static func days(_ y: Int, _ m: Int, _ d: Int) -> Int {
        let y = m <= 2 ? y - 1 : y, era = y / 400, yoe = y - era * 400
        let doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1
        return era * 146097 + yoe * 365 + yoe / 4 - yoe / 100 + doy - 719468
    }

    static func civil(_ days: Int) -> (year: Int, month: Int, day: Int) {
        let z = days + 719468, era = z / 146097, doe = z - era * 146097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100), mp = (5 * doy + 2) / 153
        let m = mp < 10 ? mp + 3 : mp - 9
        return (yoe + era * 400 + (m <= 2 ? 1 : 0), m, doy - (153 * mp + 2) / 5 + 1)
    }
}
