import Foundation

/// Pictures in the iPod's own pixel formats, and the database that points at them.
public enum Thumbnails {
    public struct Format: Sendable {
        public let id: Int, width: Int, height: Int
        public var bytes: Int { width * height * 2 }
        public let interlaced: Bool // YUV for the television output instead of RGB565
    }
    /// Cover art for the list and Now Playing screens.
    public static let covers = [Format(id: 1028, width: 100, height: 100, interlaced: false), Format(id: 1029, width: 200, height: 200, interlaced: false)]
    /// Photos: full screen, lists, and television.
    public static let photos = [Format(id: 1036, width: 50, height: 41, interlaced: false), Format(id: 1015, width: 130, height: 88, interlaced: false),
                                Format(id: 1024, width: 320, height: 240, interlaced: false), Format(id: 1019, width: 720, height: 480, interlaced: true)]
    static var bytesPerPicture: Int { covers.reduce(0) { $0 + $1.bytes } }

    struct Image { let id: Int, key: UInt64, position: Int, date: Date }
    struct Album { let name: String, images: [Int] }

    static func encode(_ images: [Image], _ formats: [Format], albums: [Album] = [], folder: String = "") -> Data {
        var db = Record("mhfd", header: 132)
        db.put(16, 2); db.put(20, 3); db.put(28, (images.map(\.id).max() ?? 99) + 1); db.put(48, 2, 1)
        var list = Record("mhli", header: 92)
        list.put(8, images.count)
        for i in images {
            var r = Record("mhii", header: 152)
            r.put(12, formats.count); r.put(16, i.id); r.put(20, i.key)
            r.put(40, macTime(i.date)); r.put(44, macTime(i.date)); r.put(48, formats.reduce(0) { $0 + $1.bytes })
            for f in formats {
                var name = Record("mhod", header: 24)
                name.put(12, 3)
                let units = Array("\(folder):F\(f.id)_1.ithmb".utf16)
                name.append(number: units.count * 2); name.append(number: 2); name.append(number: 0)
                for u in units { name.append(number: Int(u), 2) }
                if units.count % 2 != 0 { name.append(number: 0, 2) }
                var picture = Record("mhni", header: 76)
                picture.put(12, 1); picture.put(16, f.id); picture.put(20, i.position * f.bytes); picture.put(24, f.bytes)
                picture.put(32, f.height, 2); picture.put(34, f.width, 2)
                picture.append(name.closed())
                var holder = Record("mhod", header: 24)
                holder.put(12, 2)
                holder.append(picture.closed())
                r.append(holder.closed())
            }
            list.append(r.closed())
        }
        db.append(section(1, list))

        list = Record("mhla", header: 92)
        list.put(8, albums.count)
        for (n, a) in albums.enumerated() {
            var name = Record("mhod", header: 24)
            name.put(12, 1)
            let units = a.name.utf16.flatMap { [UInt8(truncatingIfNeeded: $0), UInt8($0 >> 8)] } // the iPod refuses UTF-8 here
            let pad = (4 - units.count % 4) % 4
            name.put(15, pad, 1)
            name.append(number: units.count); name.append(number: 2); name.append(number: 0)
            name.append(units + [UInt8](repeating: 0, count: pad))
            var r = Record("mhba", header: 148)
            r.put(12, 1); r.put(16, a.images.count); r.put(20, n + 1); r.put(30, n == 0 ? 1 : 2, 1)
            r.append(name.closed())
            for i in a.images { var m = Record("mhia", header: 40); m.put(16, i); r.append(m.closed()) }
            list.append(r.closed())
        }
        db.append(section(2, list))

        list = Record("mhlf", header: 92)
        list.put(8, formats.count)
        for f in formats { var r = Record("mhif", header: 124); r.put(16, f.id); r.put(20, f.bytes); list.append(r.closed()) }
        db.append(section(3, list))
        return Data(db.closed())
    }
    private static func section(_ type: Int, _ body: Record) -> [UInt8] {
        var s = Record("mhsd", header: 96)
        s.put(12, type, 2)
        s.append(body.bytes)
        return s.closed()
    }
}
