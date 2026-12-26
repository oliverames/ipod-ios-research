import Foundation

/// Walks over the machine's state in a fixed order, either writing it out or
/// reading it back, so both directions always agree on the layout.
/// Raise `version` whenever a device gains, loses or reorders a field.
final class Snapshot {
    static let version: UInt32 = 2
    static let magic: UInt32 = 0x646F_5069 // "iPod"

    let loading: Bool
    private(set) var data: [UInt8]
    private var at = 0
    private(set) var short = false

    init() { loading = false; data = [] }
    init(_ d: [UInt8]) { loading = true; data = d }

    func bytes(_ p: UnsafeMutableRawPointer, _ n: Int) {
        if !loading { data.append(contentsOf: UnsafeRawBufferPointer(start: p, count: n)); return }
        guard at + n <= data.count else { short = true; return }
        data.withUnsafeBytes { p.copyMemory(from: $0.baseAddress! + at, byteCount: n) }
        at += n
    }
    func value<T: BitwiseCopyable>(_ v: inout T) {
        withUnsafeMutableBytes(of: &v) { bytes($0.baseAddress!, $0.count) }
    }
    func array<T: BitwiseCopyable>(_ a: inout [T]) {
        var n = a.count
        value(&n)
        if loading {
            guard n >= 0, n * MemoryLayout<T>.stride <= data.count - at else { short = true; return }
            a = data.withUnsafeBytes { raw in (0..<n).map { raw.loadUnaligned(fromByteOffset: at + $0 * MemoryLayout<T>.stride, as: T.self) } }
            at += n * MemoryLayout<T>.stride
        } else { a.withUnsafeMutableBytes { if n > 0 { bytes($0.baseAddress!, $0.count) } } }
    }
    func table<K: BitwiseCopyable & Hashable, V: BitwiseCopyable>(_ d: inout [K: V]) {
        var k = Array(d.keys), v = k.map { d[$0]! }
        array(&k); array(&v)
        if loading && !short && k.count == v.count { d = Dictionary(zip(k, v), uniquingKeysWith: { a, _ in a }) }
    }

    static func check(_ d: ArraySlice<UInt8>) -> UInt64 {
        d.withUnsafeBytes { raw in
            var h: UInt64 = 0xCBF2_9CE4_8422_2325, i = 0
            while i + 8 <= raw.count { h = (h ^ raw.loadUnaligned(fromByteOffset: i, as: UInt64.self)) &* 0x0100_0000_01B3; i += 8 }
            while i < raw.count { h = (h ^ UInt64(raw[i])) &* 0x0100_0000_01B3; i += 1 }
            return h
        }
    }
}

public enum SnapshotError: LocalizedError {
    case damaged, otherVersion
    public var errorDescription: String? {
        switch self {
        case .damaged: "The saved state cannot be read."
        case .otherVersion: "The saved state comes from another version of the simulator."
        }
    }
}

extension Machine {
    /// Everything but the disk, which has to be kept unchanged beside it.
    public func save(clock: Int) -> Data {
        let s = Snapshot()
        var head: [UInt64] = [UInt64(Snapshot.magic), UInt64(Snapshot.version), UInt64(ramSize), UInt64(bitPattern: Int64(clock))]
        for i in head.indices { s.value(&head[i]) }
        state(s)
        var sum = Snapshot.check(s.data[...])
        return Data(s.data) + withUnsafeBytes(of: &sum) { Data($0) }
    }

    /// Continues from `save`. The iPod's clock moves on by the time that passed.
    public func restore(_ data: Data, clock: Int) throws {
        let d = [UInt8](data)
        guard d.count > 40 else { throw SnapshotError.damaged }
        func word(_ at: Int) -> UInt64 { d.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: UInt64.self) } }
        guard word(0) == UInt64(Snapshot.magic) else { throw SnapshotError.damaged }
        guard word(8) == UInt64(Snapshot.version) else { throw SnapshotError.otherVersion }
        guard word(16) == UInt64(ramSize), Snapshot.check(d[..<(d.count - 8)]) == word(d.count - 8) else { throw SnapshotError.damaged }
        let s = Snapshot(Array(d[32..<(d.count - 8)]))
        state(s)
        guard !s.short else { throw SnapshotError.damaged }
        advanceClock(max(0, clock - Int(Int64(bitPattern: word(24)))))
    }
}
