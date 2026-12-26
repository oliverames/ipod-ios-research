import CryptoKit
import Foundation
import IPodLibrary
import iTunesLibrary

/// Finds album covers for songs that have none in their own file.
final class Covers {
    private var library: [String: ITLibMediaItem]?
    private var beside: [String: Data?] = [:]

    /// An image in the album's folder comes first, then the cover the Mac's Music app keeps.
    func picture(for file: URL) -> Data? {
        let folder = file.deletingLastPathComponent()
        if let known = beside[folder.path] { if let known { return known } } else {
            let image = Self.image(in: folder)
            beside[folder.path] = .some(image)
            if let image { return image }
        }
        if library == nil { library = Self.load() }
        guard let item = library?[Self.place(file)], item.hasArtworkAvailable else { return nil }
        return item.artwork?.imageData
    }

    static func image(in folder: URL) -> Data? {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for name in ["cover", "folder", "front", "album", "albumart"] {
            if let f = files.first(where: { $0.deletingPathExtension().lastPathComponent.lowercased() == name && ["jpg", "jpeg", "png", "heic"].contains($0.pathExtension.lowercased()) }) {
                return try? Data(contentsOf: f)
            }
        }
        return nil
    }

    /// The Mac may refuse, or have no Music library. Songs then stay without a cover.
    private static func load() -> [String: ITLibMediaItem] {
        guard let l = try? ITLibrary(apiVersion: "1.1") else { return [:] }
        return Dictionary(l.allMediaItems.compactMap { i in i.location.map { (place($0), i) } }, uniquingKeysWith: { a, _ in a })
    }
    /// Accents can be stored in two ways, so both sides use the same one.
    private static func place(_ u: URL) -> String { u.standardizedFileURL.path.precomposedStringWithCanonicalMapping }

    static func key(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }
}
