import AppKit
import CryptoKit
import Foundation
import IPodLibrary
import iTunesLibrary
import OSLog

/// Finds album covers for songs that have none in their own file.
final class Covers {
    private var library: [String: ITLibMediaItem]?
    static let log = Logger(subsystem: "com.oliverames.ipodsimulator", category: "Covers")
    private var known = 0, marked = 0, held = 0, given = 0
    private var beside: [String: Data?] = [:]

    /// An image in the album's folder.
    func pictureBeside(_ file: URL) -> Data? {
        let folder = file.deletingLastPathComponent()
        if let known = beside[folder.path] { return known }
        let image = Self.image(in: folder)
        beside[folder.path] = .some(image)
        return image
    }

    /// The cover the Mac's Music library gives out. Reading the library can take a while.
    func pictureInLibrary(_ file: URL) -> Data? {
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

    /// The name the Music app knows a song by, if it says that the song has a cover.
    func musicID(for file: URL) -> String? {
        guard let item = library?[Self.place(file)], item.hasArtworkAvailable else { return nil }
        return String(format: "%016llX", item.persistentID.uint64Value)
    }

    private static let script = """
    on run argv
        set place to item 1 of argv
        with timeout of 600 seconds -- long enough for someone to answer the Mac's question
            tell application "Music"
                repeat with i from 2 to count of argv
                    set name1 to item i of argv
                    try
                        set d to raw data of artwork 1 of (first file track of library playlist 1 whose persistent ID is name1)
                        my keep(d, place & "/" & name1)
                    on error m number n
                        if n is in {-1743, -1712, -600, -609} then error m number n -- refused, no answer, or closed
                    end try
                end repeat
            end tell
        end timeout
    end run
    on keep(d, p)
        set f to open for access (POSIX file p) with write permission
        try
            write d to f
        end try
        close access f
    end keep
    """

    /// Asks the Music app, which holds covers that its library does not give out. It opens in the background and closes again if it was not open.
    /// Returns false if the Mac or the person refuses.
    static func askMusic(_ ids: [String], cancelled: () -> Bool, found: (String, Data) throws -> Void, step: (Int) -> Void) async throws -> Bool {
        let bundle = "com.apple.Music", wasOpen = !NSRunningApplication.runningApplications(withBundleIdentifier: bundle).isEmpty
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return false }
        if !wasOpen {
            let quiet = NSWorkspace.OpenConfiguration()
            quiet.activates = false; quiet.hides = true; quiet.addsToRecentItems = false
            _ = try await NSWorkspace.shared.openApplication(at: app, configuration: quiet)
        }
        defer { if !wasOpen { NSRunningApplication.runningApplications(withBundleIdentifier: bundle).forEach { $0.terminate() } } }
        let place = FileManager.default.temporaryDirectory.appendingPathComponent("iPodSim-covers-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: place) }
        for from in stride(from: 0, to: ids.count, by: 25) {
            if cancelled() { return true }
            let part = Array(ids[from..<min(from + 25, ids.count)])
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", script, place.path] + part
            p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            let status = try await withCheckedThrowingContinuation { (c: CheckedContinuation<Int32, Error>) in
                p.terminationHandler = { c.resume(returning: $0.terminationStatus) }
                do { try p.run() } catch { p.terminationHandler = nil; c.resume(throwing: error) }
            }
            guard status == 0 else { log.error("The Music app did not answer (\(status))"); return false }
            for id in part {
                let f = place.appendingPathComponent(id)
                if let d = try? Data(contentsOf: f), !d.isEmpty { try found(id, d) }
                try? FileManager.default.removeItem(at: f)
            }
            step(part.count)
        }
        return true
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
