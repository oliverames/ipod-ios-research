import Foundation
import XCTest
@testable import IPodCore

final class ImageTests: XCTestCase {
    /// A made-up container holding one image with the given security gap.
    private func container(gap: Int, damaged: Bool = false) -> Data {
        var d = [UInt8](repeating: 0, count: 0x8000)
        func put(_ at: Int, _ v: Int) { for i in 0..<4 { d[at + i] = UInt8(truncatingIfNeeded: v >> (i * 8)) } }
        d.replaceSubrange(0x100..<0x104, with: "]ih[".utf8)
        put(0x104, 0x4000)
        d.replaceSubrange(0x4200..<0x4208, with: "!ATAsoso".utf8)
        let payload = (0..<0x1000).map { UInt8(truncatingIfNeeded: $0 * 13 + 1) }
        for (i, v) in [0x4800, payload.count, 0x1000_0000, 0, payload.reduce(0) { $0 + Int($1) }].enumerated() { put(0x4200 + 12 + i * 4, v) }
        d.replaceSubrange(0x4800 + gap..<0x5800 + gap, with: payload)
        if damaged { d[0x4900 + gap] ^= 1 }
        return Data(d)
    }

    func testFindsThePayloadBehindEitherGap() throws {
        for gap in [0x200, 0x800] {
            let image = try FirmwareImage(data: container(gap: gap))
            XCTAssertEqual(image.entries.map(\.name), ["osos"])
            let payload = try image.payload("osos")
            XCTAssertEqual(payload.count, 0x1000)
            XCTAssertEqual([payload[payload.startIndex], payload[payload.startIndex + 1]], [1, 14])
        }
    }

    func testRejectsDamageAndOtherFiles() throws {
        XCTAssertThrowsError(try FirmwareImage(data: container(gap: 0x800, damaged: true)).payload("osos"))
        XCTAssertThrowsError(try FirmwareImage(data: Data(repeating: 0, count: 0x8000)))
        XCTAssertThrowsError(try FirmwareImage(data: container(gap: 0x800)).payload("rsrc"))
    }

    func testNewDiskLayout() throws {
        let path = NSTemporaryDirectory() + "ipodsim-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: path) }
        try DiskImage.create(path: path, firmware: container(gap: 0x800), bytes: 1 << 30)
        let disk = try DiskImage(path: path)
        XCTAssertEqual(disk.sectorCount, 1 << 21)
        func bytes(_ block: Int) -> [UInt8] {
            var b = [UInt8](repeating: 0, count: 2048)
            b.withUnsafeMutableBytes { disk.read(sector: block * 4, count: 4, into: $0.baseAddress!) }
            return b
        }
        func number(_ b: [UInt8], _ at: Int, _ n: Int) -> Int { (0..<n).reduce(0) { $0 | Int(b[at + $1]) << ($1 * 8) } }
        let mbr = bytes(0)
        XCTAssertEqual(number(mbr, 510, 2), 0xAA55)
        let firmwareStart = number(mbr, 454, 4), dataStart = number(mbr, 470, 4), dataBlocks = number(mbr, 474, 4)
        XCTAssertEqual(Array(bytes(firmwareStart)[0x100..<0x104]), Array("]ih[".utf8))
        XCTAssertEqual(dataStart, firmwareStart + number(mbr, 458, 4))
        XCTAssertEqual((dataStart + dataBlocks) * 4, disk.sectorCount)

        let volume = bytes(dataStart)
        XCTAssertEqual(number(volume, 11, 2), 2048)
        XCTAssertEqual(number(volume, 32, 4), dataBlocks)
        let perCluster = number(volume, 13, 1), reserved = number(volume, 14, 2), fat = number(volume, 36, 4)
        let clusters = (dataBlocks - reserved - 2 * fat) / perCluster
        XCTAssertGreaterThanOrEqual(fat * 2048, (clusters + 2) * 4, "the table covers every cluster")
        XCTAssertEqual(bytes(dataStart + reserved), bytes(dataStart + reserved + fat))
        XCTAssertEqual(Array(bytes(dataStart + reserved + 2 * fat)[0..<4]), Array("IPOD".utf8))
    }

    func testPNGDecodes() {
        let png = PNG.encode(rgb565: [0xF800, 0x07E0, 0x001F, 0xFFFF], width: 2, height: 2)
        XCTAssertEqual(Array(png.prefix(8)), [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        XCTAssertEqual(Array(png.suffix(8)), [0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82])
    }
}
