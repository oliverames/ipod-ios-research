import CryptoKit
import Foundation
import IPodLibrary
import iTunesLibrary
import OSLog

/// Finds album covers for songs that have none in their own file.
final class Covers {
    private var library: [String: ITLibMediaItem]?
    private static let log = Logger(subsystem: "com.oliverames.ipodsimulator", category: "Covers")
    private var known = 0, marked = 0, held = 0, given = 0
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
        guard let item = library?[Self.place(file)] else { return nil }
        known += 1
        if item.hasArtworkAvailable { marked += 1 }
        guard let art = item.artwork else { return nil }
        held += 1
        guard let d = art.imageData else { return nil }
        given += 1
        return d
    }

    func summarize() { Self.log.info("Without a cover in the file: \(self.known) found in the Music library, \(self.marked) marked as having a cover, \(self.held) with one to read, \(self.given) covers given") }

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
        let l: ITLibrary
        do { l = try ITLibrary(apiVersion: "1.1") } catch { log.error("The Music library cannot be read: \(error.localizedDescription, privacy: .public)"); return [:] }
        log.info("Music library: \(l.allMediaItems.count) items, \(l.allMediaItems.count { $0.location != nil }) with a file, \(l.allMediaItems.count { $0.hasArtworkAvailable }) with a cover")
        return Dictionary(l.allMediaItems.compactMap { i in i.location.map { (place($0), i) } }, uniquingKeysWith: { a, _ in a })
    }
    /// Accents can be stored in two ways, so both sides use the same one.
    private static func place(_ u: URL) -> String { u.standardizedFileURL.path.precomposedStringWithCanonicalMapping }

    static func key(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }
}
