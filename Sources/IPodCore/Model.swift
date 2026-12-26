/// The iPods this core can stand in for.
public enum Model: String, Codable, CaseIterable, Sendable {
    case video5G = "5G", video5_5G = "5.5G"

    public var modelNumber: String { self == .video5G ? "MA002" : "MA446" }
    public var hardwareVersion: UInt32 { self == .video5G ? 0x000B_0005 : 0x000B_0011 }
    /// The 5.5G's drives only move whole 2048-byte sectors.
    public var sectorSize: Int { self == .video5G ? 512 : 2048 }
    /// Marketed capacities, in gigabytes.
    public var capacities: [Int] { self == .video5G ? [30, 60] : [30, 80] }
    /// The larger models shipped with twice the memory.
    public func memoryMegabytes(capacity: Int) -> Int { capacity > 30 ? 64 : 32 }

    public func configuration(capacity: Int, identity: Machine.Identity) -> Machine.Configuration {
        var c = Machine.Configuration()
        c.memoryMegabytes = memoryMegabytes(capacity: capacity)
        c.identity = identity
        c.identity.modelNumber = modelNumber
        c.identity.hardwareVersion = hardwareVersion
        return c
    }
}
