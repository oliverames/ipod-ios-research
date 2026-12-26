import Foundation
import IPodCore

/// The music, pictures and notes on one iPod disk.
public final class IPodStorage {
    private struct Contents: Codable {
        var name = "iPod", tracks: [Track] = [], playlists: [Playlist] = [], covers: [String: Int] = [:], next = 1
        var askedForCover: Set<String>? // absent on iPods made before this was kept
    }
    public let volume: FATVolume
    private var contents = Contents()
    private var newCovers: [[Data]] = []
    private static let control = "iPod_Control/iTunes", index = control + "/iPodSim.json"

    public var tracks: [Track] { contents.tracks }
    public var playlists: [Playlist] { get { contents.playlists } set { contents.playlists = newValue } }
    public var name: String { get { contents.name } set { contents.name = newValue } }

    public init(_ disk: BlockStorage) throws {
        volume = try FATVolume(disk)
        if let d = try? volume.read(Self.index) { contents = try JSONDecoder().decode(Contents.self, from: d) }
        merge()
    }

    /// Adds a song. `covers` holds its picture in each cover format, or nothing.
    public func add(_ track: Track, from file: URL, cover: (key: String, pictures: [Data])?) throws {
        var t = track
        t.id = contents.next
        t.key = UInt64.random(in: 1...UInt64.max)
        t.file = String(format: "iPod_Control/Music/F%02d/S%03d.%@", t.id % 50, t.id / 50, file.pathExtension.lowercased())
        try volume.copy(from: file, to: t.file)
        if let cover, !cover.pictures.isEmpty {
            if !hasCover(cover.key) { addCover(cover.key, cover.pictures) }
            t.artwork = contents.covers[cover.key]
        }
        contents.next += 1
        contents.tracks.append(t)
    }

    /// The songs whose cover the Music app was asked for.
    public var askedForCover: Set<String> { get { contents.askedForCover ?? [] } set { contents.askedForCover = newValue } }
    public func hasCover(_ key: String) -> Bool { contents.covers[key] != nil }
    /// Takes a picture in each cover format.
    public func addCover(_ key: String, _ pictures: [Data]) {
        contents.covers[key] = contents.covers.count
        newCovers.append(pictures)
    }
    public func setCover(_ key: String, of id: Int) {
        guard let i = contents.tracks.firstIndex(where: { $0.id == id }) else { return }
        contents.tracks[i].artwork = contents.covers[key]
    }

    public func remove(_ ids: Set<Int>) throws {
        for t in contents.tracks where ids.contains(t.id) { try volume.remove(t.file) }
        contents.tracks.removeAll { ids.contains($0.id) }
        for i in contents.playlists.indices { contents.playlists[i].tracks.removeAll { ids.contains($0) } }
    }

    public func removeAll() throws {
        try volume.remove("iPod_Control/Music")
        try volume.remove("iPod_Control/Artwork")
        contents.tracks = []; contents.playlists = []; contents.covers = [:]; newCovers = []
    }

    /// Writes the databases. The iPod sees nothing new before this.
    public func save() throws {
        if !newCovers.isEmpty {
            for (i, f) in Thumbnails.covers.enumerated() {
                let path = "iPod_Control/Artwork/F\(f.id)_1.ithmb"
                var d = (try? volume.read(path)) ?? Data()
                for c in newCovers { d.append(c[i]) }
                try volume.write(path, d)
            }
            newCovers = []
        }
        let images = contents.tracks.compactMap { t in t.artwork.map { Thumbnails.Image(id: 100 + t.id, key: t.key, position: $0, date: t.added) } }
        try volume.write("iPod_Control/Artwork/ArtworkDB", Thumbnails.encode(images, Thumbnails.covers))
        try volume.write(Self.control + "/iTunesDB", MusicDatabase.encode(name: contents.name, tracks: contents.tracks, playlists: contents.playlists))
        for stale in ["Play Counts", "OTGPlaylistInfo"] + (1...20).map({ "OTGPlaylistInfo_\($0)" }) { try volume.remove(Self.control + "/" + stale) }
        try volume.write(Self.index, JSONEncoder().encode(contents))
        volume.flush()
    }

    public static let games = "iPod_Control/games_RO"

    /// Copies a game just as it is. Nothing about its licence is changed.
    public func add(_ game: Game) throws {
        try volume.remove(Self.games + "/" + game.id)
        for f in game.files { try volume.copy(from: f.url, to: Self.games + "/" + game.id + "/" + f.path) }
        volume.flush()
    }

    public func gamesOnIPod() -> [String] { ((try? volume.list(Self.games)) ?? []).filter(\.isDirectory).map(\.name) }
    public func removeGame(_ id: String) throws { try volume.remove(Self.games + "/" + id); volume.flush() }

    /// Replaces the photo library. Each photo holds its pictures in the order of `Thumbnails.photos`.
    public func setPhotos(_ albums: [(name: String, photos: [[Data]])]) throws {
        try volume.remove("Photos")
        var images: [Thumbnails.Image] = [], lists: [Thumbnails.Album] = [], files = [Data](repeating: Data(), count: Thumbnails.photos.count)
        for a in albums {
            var ids: [Int] = []
            for p in a.photos {
                let n = images.count
                images.append(.init(id: 100 + n, key: UInt64(100 + n), position: n, date: Date()))
                ids.append(100 + n)
                for i in files.indices { files[i].append(p[i]) }
            }
            lists.append(.init(name: a.name, images: ids))
        }
        lists.insert(.init(name: "Photo Library", images: images.map(\.id)), at: 0)
        for (f, d) in zip(Thumbnails.photos, files) { try volume.write("Photos/Thumbs/F\(f.id)_1.ithmb", d) }
        try volume.write("Photos/Photo Database", Thumbnails.encode(images, Thumbnails.photos, albums: lists, folder: ":Thumbs"))
        volume.flush()
    }

    /// Takes in what the iPod recorded by itself: plays, ratings and On-The-Go lists.
    private func merge() {
        func words(_ name: String) -> [Int]? {
            guard let d = try? volume.read(Self.control + "/" + name), d.count >= 16 else { return nil }
            let b = [UInt8](d)
            return stride(from: 0, to: b.count - 3, by: 4).map { i in (0..<4).reduce(0) { $0 | Int(b[i + $1]) << ($1 * 8) } }
        }
        if let w = words("Play Counts"), w[2] >= 16, w[3] == contents.tracks.count {
            for i in 0..<w[3] {
                let p = (w[1] + i * w[2]) / 4
                guard p + 3 < w.count else { break }
                contents.tracks[i].plays += w[p]
                if w[p + 1] > 0 { contents.tracks[i].lastPlayed = w[p + 1] }
                contents.tracks[i].rating = w[p + 3] & 0xFF
            }
        }
        for n in ["OTGPlaylistInfo"] + (1...20).map({ "OTGPlaylistInfo_\($0)" }) {
            guard let w = words(n), w[2] == 4 else { continue }
            let list = w.dropFirst(w[1] / 4).prefix(w[3]).compactMap { contents.tracks.indices.contains($0) ? contents.tracks[$0].id : nil }
            if !list.isEmpty { contents.playlists.append(Playlist(name: "On-The-Go \(contents.playlists.filter { $0.name.hasPrefix("On-The-Go") }.count + 1)", tracks: list)) }
        }
    }
}
