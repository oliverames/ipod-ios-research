import Foundation
import XCTest
@testable import IPodLibrary

final class PhotoDatabaseTests: XCTestCase {
    /// Walks the records the way the iPod does: a string's stated length, then the padding named in byte 15.
    func testEveryPhotoRecordIsReachable() {
        let images = (0..<3).map { Thumbnails.Image(id: 100 + $0, key: UInt64($0), position: $0, date: Date(timeIntervalSince1970: 1_158_000_000)) }
        let b = [UInt8](Thumbnails.encode(images, Thumbnails.photos, albums: [.init(name: "Coast", images: [100, 101, 102])], folder: ":Thumbs"))
        func word(_ at: Int) -> Int { (0..<4).reduce(0) { $0 | Int(b[at + $1]) << ($1 * 8) } }
        func tag(_ at: Int) -> String { at + 4 <= b.count ? String(decoding: b[at..<at + 4], as: UTF8.self) : "end" }
        XCTAssertEqual(word(8), b.count)
        var at = 132 + 96 + 92
        for image in images {
            XCTAssertEqual(tag(at), "mhii")
            XCTAssertEqual(word(at + 16), image.id)
            at += word(at + 4)
            for format in Thumbnails.photos {
                XCTAssertEqual(tag(at), "mhod")
                at += word(at + 4)
                XCTAssertEqual(tag(at), "mhni")
                XCTAssertEqual(word(at + 16), format.id)
                at += word(at + 4)
                XCTAssertEqual(tag(at), "mhod")
                at += word(at + 4) + 12 + word(at + 24) + Int(b[at + 15])
            }
        }
        XCTAssertEqual(tag(at), "mhsd")
    }
}
