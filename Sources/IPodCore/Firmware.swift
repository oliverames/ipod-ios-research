import Foundation

public enum FirmwareError: LocalizedError, CustomStringConvertible {
    case notAnImage, missingImage(String), badChecksum(String), unreadable(String)
    public var errorDescription: String? { description }
    public var description: String {
        switch self {
        case .notAnImage: return "The file is not an iPod firmware image."
        case .missingImage(let n): return "The firmware has no \(n) image."
        case .badChecksum(let n): return "The \(n) image does not match its checksum."
        case .unreadable(let p): return "Could not read or write \(p)."
        }
    }
}

/// Apple's firmware container: a volume header, then a directory of images.
public struct FirmwareImage {
    public struct Entry {
        public let name: String
        public let offset: Int, length: Int
        public let loadAddress: UInt32, entryOffset: UInt32, checksum: UInt32, version: UInt32
        /// Start of the payload in the container. The gap in front of it is one
        /// security block: 0x200 bytes on the 5G and 0x800 on the 5.5G.
        public let payload: Int
    }

    public let data: Data
    public let entries: [Entry]

    public init(data source: Data) throws {
        let bytes = [UInt8](source)
        data = source
        guard bytes.count > 0x5000, Array(bytes[0x100..<0x104]) == Array("]ih[".utf8) else { throw FirmwareError.notAnImage }
        func word(_ at: Int) -> Int {
            guard at >= 0, at + 4 <= bytes.count else { return 0 }
            return (0..<4).reduce(0) { $0 | Int(bytes[at + $1]) << ($1 * 8) }
        }
        func sum(_ range: Range<Int>) -> UInt32 { bytes[range].reduce(UInt32(0)) { $0 &+ UInt32($1) } }
        let directory = word(0x104) + 0x200
        var found: [Entry] = []
        for i in 0..<16 {
            let e = directory + i * 40
            guard e + 40 <= bytes.count, Array(bytes[e..<e + 4]) == Array("!ATA".utf8) else { break }
            let name = String(decoding: bytes[(e + 4)..<(e + 8)].reversed(), as: UTF8.self)
            let offset = word(e + 12), length = word(e + 16), checksum = UInt32(word(e + 28))
            var payload = offset + 0x200
            for gap in [0x200, 0x800] where offset + gap + length <= bytes.count {
                if sum(offset + gap..<offset + gap + length) == checksum { payload = offset + gap }
            }
            found.append(Entry(name: name, offset: offset, length: length, loadAddress: UInt32(word(e + 20)),
                               entryOffset: UInt32(word(e + 24)), checksum: checksum, version: UInt32(word(e + 32)), payload: payload))
        }
        guard !found.isEmpty else { throw FirmwareError.notAnImage }
        entries = found
    }

    public init(path: String) throws {
        guard let d = FileManager.default.contents(atPath: path) else { throw FirmwareError.unreadable(path) }
        try self.init(data: d)
    }

    public func payload(_ name: String) throws -> Data {
        guard let e = entries.first(where: { $0.name == name }) else { throw FirmwareError.missingImage(name) }
        guard e.payload + e.length <= data.count else { throw FirmwareError.badChecksum(name) }
        let start = data.startIndex + e.payload
        let d = data.subdata(in: start..<start + e.length)
        guard d.reduce(UInt32(0), { $0 &+ UInt32($1) }) == e.checksum else { throw FirmwareError.badChecksum(name) }
        return d
    }
}

extension Machine {
    /// Identity values the factory writes to flash. These are made up.
    static let serial = "SIM0000PV9K"
    static let modelNumber = "MA446"
    static let hardwareVersion: UInt32 = 0x000B_0011 // retail 5.5G

    /// Does the boot ROM's job without a boot ROM: loads the operating system,
    /// leaves the device information where the ROM leaves it, and points both
    /// cores at the entry.
    public func boot(_ firmware: FirmwareImage) throws {
        let os = try firmware.payload("osos")
        os.withUnsafeBytes { ram.copyMemory(from: $0.baseAddress!, byteCount: min($0.count, ramSize)) }
        writeFlashIdentity()
        writeSystemInfo()
        let entry = Self.ramBase + (firmware.entries.first { $0.name == "osos" }?.entryOffset ?? 0)
        iram.storeBytes(of: entry, toByteOffset: 0x50, as: UInt32.self)
        for c in cores { c.reset(pc: entry) }
    }

    private static func tag(_ s: String) -> UInt32 { s.utf8.reduce(0) { $0 << 8 | UInt32($1) } }

    private func writeSystemInfo() {
        let block = 0x15898
        let info = iram + block
        func put(_ offset: Int, _ v: UInt32) { info.storeBytes(of: v, toByteOffset: offset, as: UInt32.self) }
        func put(_ offset: Int, _ s: String) { for (i, b) in s.utf8.enumerated() { info.storeBytes(of: b, toByteOffset: offset + i, as: UInt8.self) } }
        put(0x00, Self.tag("SysI")); put(0x04, 0xF8)
        put(0x08, "iPod M25"); put(0x18, Self.serial)
        put(0x38, "000A270000000001")
        put(0x5C, 0x4000_0000)
        put(0x80, UInt32(ramSize)); put(0x84, Self.hardwareVersion)
        put(0x88, "1.00    ")
        put(0xE0, UInt32(ramSize))
        iram.storeBytes(of: Self.tag("SysI"), toByteOffset: 0x1FF18, as: UInt32.self)
        iram.storeBytes(of: Self.iramBase + UInt32(block), toByteOffset: 0x1FF1C, as: UInt32.self)
    }

    private func writeFlashIdentity() {
        let base = flash + 0x4000
        base.initializeMemory(as: UInt8.self, repeating: 0, count: 0x200)
        let records: [(String, [UInt8])] = [
            ("SrNm", Array(Self.serial.utf8)),
            ("FwId", [0, 0x0A, 0x27, 0, 0, 0, 0, 1]),
            ("HwId", [0, 0, 0, 0]),
            ("HwVr", (0..<4).map { UInt8(truncatingIfNeeded: Self.hardwareVersion >> ($0 * 8)) }),
            ("Codc", []),
            ("Regn", [0, 0, 1, 0]),
            ("Mod#", Array(Self.modelNumber.utf8)),
        ]
        base.storeBytes(of: Self.tag("SCfg"), as: UInt32.self)
        base.storeBytes(of: UInt32(0x18 + records.count * 0x14), toByteOffset: 4, as: UInt32.self)
        base.storeBytes(of: UInt32(records.count), toByteOffset: 0x14, as: UInt32.self)
        for (i, r) in records.enumerated() {
            let at = 0x18 + i * 0x14
            base.storeBytes(of: Self.tag(r.0), toByteOffset: at, as: UInt32.self)
            for (j, b) in r.1.prefix(16).enumerated() { base.storeBytes(of: b, toByteOffset: at + 4 + j, as: UInt8.self) }
        }
    }
}
