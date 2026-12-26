import Foundation

/// Builds the length-prefixed records shared by the iPod's databases.
struct Record {
    private(set) var bytes: [UInt8]
    private let header: Int

    init(_ tag: String, header: Int) {
        bytes = Array(tag.utf8) + [UInt8](repeating: 0, count: header - 4)
        self.header = header
        put(4, header)
    }
    mutating func put(_ at: Int, _ v: Int, _ n: Int = 4) { for i in 0..<n { bytes[at + i] = UInt8(truncatingIfNeeded: v >> (i * 8)) } }
    mutating func put(_ at: Int, _ v: UInt64) { for i in 0..<8 { bytes[at + i] = UInt8(truncatingIfNeeded: v >> (UInt64(i) * 8)) } }
    mutating func append(_ b: [UInt8]) { bytes += b }
    mutating func append(number v: Int, _ n: Int = 4) { for i in 0..<n { bytes.append(UInt8(truncatingIfNeeded: v >> (i * 8))) } }

    /// Fills in the total length, which most records keep at offset 8.
    func closed() -> [UInt8] { var r = self; r.put(8, bytes.count); return r.bytes }
}

/// Seconds since 1904, in local time, as the databases count.
func macTime(_ d: Date) -> Int { max(0, Int(d.timeIntervalSince1970) + 2_082_844_800 + TimeZone.current.secondsFromGMT(for: d)) }
