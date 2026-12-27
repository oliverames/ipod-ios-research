import Foundation
import IPodCore
import IPodImport
import IPodLibrary

/// Handles the setup step in the new-iPod assistant that installs the preserved
/// clickwheel games, either by downloading them from the Clickwheel Games
/// Preservation Project on GitHub or from an archive folder the user already has.
///
/// The keybag (`IC-Info.sidb`) is unique to one iPod identity. GitHub's release
/// archive carries only the game files, so after a download the user still
/// supplies the keybag through Manual Setup or Settings, Games.
@MainActor @Observable
final class PreservedGamesSetup {
    var isDownloading = false
    var progress = 0.0
    var status = "Ready"
    var errorMessage: String?
    var isSetupComplete = false
    var gamesFolders: [URL] = []
    var keybagURL: URL?
    var stagingRoot: URL?
    var task: Task<Void, Never>?

    private let runner = Runner()

    private let releaseURL = URL(string: "https://github.com/Olsro/ipodclickwheelgamespreservationproject/releases/download/version16/iPod.Games.Files.7z")!

    func startDownload() {
        isDownloading = true
        status = "Downloading…"
        errorMessage = nil
        progress = 0.0
        task = Task { await downloadAndInstall() }
    }

    func cancel() {
        task?.cancel()
        Task { await runner.stop() }
        if let staging = stagingRoot { try? FileManager.default.removeItem(at: staging) }
        stagingRoot = nil
        task = nil
        isDownloading = false
        progress = 0
        status = "Ready"
        errorMessage = nil
        gamesFolders = []
        keybagURL = nil
        isSetupComplete = false
    }

    /// Accepts an archive folder (one that holds `iPod.Games.Files.7z` and
    /// `IC-Info.sidb`), an already-extracted folder, or a `Games_RO` folder.
    func manualSetup(at url: URL) {
        let archive7z = url.appendingPathComponent("iPod.Games.Files.7z")
        if FileManager.default.fileExists(atPath: archive7z.path) {
            let staging = FileManager.default.temporaryDirectory
                .appendingPathComponent("ClickwheelGames-\(UUID().uuidString)")
            task = Task { await extract(into: staging, archive: archive7z, keybagNear: url) }
            return
        }

        let allPods = url.appendingPathComponent("iPod Games Files/All iPods/iPod_Control/Games_RO")
        let videoPods = url.appendingPathComponent("iPod Games Files/iPod Videos (5G and 5.5G only)/iPod_Control/Games_RO")
        let icInfo = url.appendingPathComponent("IC-Info.sidb")

        if FileManager.default.fileExists(atPath: allPods.path) {
            adopt(gamesAt: [allPods] + (FileManager.default.fileExists(atPath: videoPods.path) ? [videoPods] : []),
                  keybag: FileManager.default.fileExists(atPath: icInfo.path) ? icInfo : nil)
            return
        }

        if url.lastPathComponent == "Games_RO" {
            adopt(gamesAt: [url], keybag: nil)
            return
        }

        errorMessage = "That folder has neither iPod.Games.Files.7z nor extracted games in it."
    }

    // MARK: - Internals

    /// Downloads the games archive from GitHub and extracts it. GitHub's
    /// archive does not include `IC-Info.sidb`, so the keybag stays nil.
    private func downloadAndInstall() async {
        do {
            status = "Downloading…"
            let (data, _) = try await URLSession.shared.data(from: releaseURL)
            guard !Task.isCancelled else { return }
            progress = 0.5
            let staging = FileManager.default.temporaryDirectory
                .appendingPathComponent("ClickwheelGames-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
            stagingRoot = staging
            let archive = staging.appendingPathComponent("iPod.Games.Files.7z")
            try data.write(to: archive)
            try await extract(into: staging, archive: archive, keybagNear: nil)
        } catch {
            guard !Task.isCancelled else { return }
            if let staging = stagingRoot { try? FileManager.default.removeItem(at: staging); stagingRoot = nil }
            errorMessage = error.localizedDescription
            isDownloading = false
            status = "Ready"
        }
    }

    /// Extracts the archive into the staging directory and adopts the game folders
    /// it contains. `keybagNear`, when given, is a folder that may hold
    /// `IC-Info.sidb` alongside the archive.
    private func extract(into staging: URL, archive: URL, keybagNear: URL?) async {
        stagingRoot = staging
        do {
            isDownloading = true
            status = "Extracting…"
            errorMessage = nil
            progress = 0.6

            guard let exe = Self.sevenZip else {
                throw NSError(domain: "Extraction failed", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "7-Zip is not installed. Install it from Homebrew (brew install 7zip) and try again."])
            }

            let extractionDir = staging.appendingPathComponent("extracted")
            try FileManager.default.createDirectory(at: extractionDir, withIntermediateDirectories: true)

            let code = await runner.run(exe, arguments: ["x", "-y", "-o\(extractionDir.path)", archive.path])
            guard code == 0 else { throw NSError(domain: "Extraction failed", code: 1) }

            let allPods = extractionDir.appendingPathComponent("iPod Games Files/All iPods/iPod_Control/Games_RO")
            guard FileManager.default.fileExists(atPath: allPods.path) else {
                throw NSError(domain: "The archive has no games in it.", code: 2)
            }
            let videoPods = extractionDir.appendingPathComponent("iPod Games Files/iPod Videos (5G and 5.5G only)/iPod_Control/Games_RO")

            var keybag: URL?
            let candidates = [extractionDir.appendingPathComponent("IC-Info.sidb"), keybagNear?.appendingPathComponent("IC-Info.sidb")]
            for candidate in candidates {
                if let c = candidate, FileManager.default.fileExists(atPath: c.path) { keybag = c; break }
            }
            adopt(gamesAt: [allPods] + (FileManager.default.fileExists(atPath: videoPods.path) ? [videoPods] : []),
                  keybag: keybag)
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
            isDownloading = false
            status = "Ready"
            // Clean up staging on failure
            if let staging = stagingRoot { try? FileManager.default.removeItem(at: staging); stagingRoot = nil }
        }
    }

    private func adopt(gamesAt: [URL], keybag: URL?) {
        gamesFolders = gamesAt
        keybagURL = keybag
        isSetupComplete = true
        isDownloading = false
        progress = 1.0
        if keybag == nil {
            status = "Games ready. Add the keybag (IC-Info.sidb) afterwards to authorize them."
        } else {
            status = "Complete"
        }
    }

    // MARK: - Helpers (7z path resolution)

    private static var sevenZip: URL? {
        let candidates = [
            "/opt/homebrew/bin/7z", "/usr/local/bin/7z",
            "/opt/homebrew/bin/7zz", "/usr/local/bin/7zz",
            "/usr/bin/7z", "/usr/bin/7zz"
        ]
        for p in candidates where FileManager.default.isExecutableFile(atPath: p) { return URL(fileURLWithPath: p) }
        // Fall back to PATH lookup
        if let env = ProcessInfo.processInfo.environment["PATH"] {
            for dir in env.split(separator: ":") {
                for name in ["7z", "7zz"] {
                    let u = URL(fileURLWithPath: String(dir)).appendingPathComponent(name)
                    if FileManager.default.isExecutableFile(atPath: u.path) { return u }
                }
            }
        }
        return nil
    }
}

// MARK: - Actor for off-main-thread process execution

private actor Runner {
    private var proc: Process?
    func run(_ exe: URL, arguments: [String]) async -> Int32 {
        let p = Process()
        p.executableURL = exe
        p.arguments = arguments
        self.proc = p
        return await withCheckedContinuation { c in
            DispatchQueue.global(qos: .userInitiated).async {
                do { try p.run(); p.waitUntilExit(); c.resume(returning: p.terminationStatus) }
                catch { c.resume(returning: -1) }
            }
        }
    }
    func stop() { proc?.terminate(); proc = nil }
}
