import Foundation
import IPodCore
import IPodImport
import IPodLibrary

@MainActor @Observable
final class PreservedGamesSetup {
    var isDownloading = false
    var progress = 0.0
    var status = "Ready"
    var errorMessage: String?
    var isSetupComplete = false
    var gamesFolders: [URL] = []
    var keybagURL: URL?

    private let releaseURL = URL(string: "https://github.com/Olsro/ipodclickwheelgamespreservationproject/releases/download/version16/iPod.Games.Files.7z")!

    func startDownload() {
        isDownloading = true
        status = "Downloading…"
        errorMessage = nil
        progress = 0.0
        Task { await downloadAndInstall() }
    }

    func showManualPicker() {
        status = "Choose the archive folder in the file picker"
    }

    func manualSetup(at url: URL) {
        let archive7z = url.appendingPathComponent("iPod.Games.Files.7z")
        let icInfo = url.appendingPathComponent("IC-Info.sidb")

        // Case 1: folder contains the archive (7z) to extract
        if FileManager.default.fileExists(atPath: archive7z.path) {
            startDownloadFromLocal(at: archive7z, icInfo: icInfo)
            return
        }

        // Case 2: folder already contains extracted games and keybag
        let allPods = url.appendingPathComponent("iPod Games Files/All iPods/iPod_Control/Games_RO")
        let videoPods = url.appendingPathComponent("iPod Games Files/iPod Videos (5G and 5.5G only)/iPod_Control/Games_RO")
        let icInfoInArchive = url.appendingPathComponent("IC-Info.sidb")

        if FileManager.default.fileExists(atPath: allPods.path) &&
           (FileManager.default.fileExists(atPath: icInfoInArchive.path) ||
            FileManager.default.fileExists(atPath: icInfo.path)) {
            // Use already-extracted folders
            gamesFolders = [allPods]
            if FileManager.default.fileExists(atPath: videoPods.path) { gamesFolders.append(videoPods) }
            keybagURL = FileManager.default.fileExists(atPath: icInfoInArchive.path) ? icInfoInArchive : icInfo
            isSetupComplete = true
            status = "Complete"
            isDownloading = false
            return
        }

        // Case 3: folder is one of the Games_RO folders themselves
        if url.lastPathComponent == "Games_RO" {
            gamesFolders = [url]
            keybagURL = nil
            isSetupComplete = true
            status = "Complete"
            isDownloading = false
            return
        }

        errorMessage = "Selected folder does not contain iPod.Games.Files.7z or extracted Games_RO folders"
    }

    private func startDownloadFromLocal(at archive7z: URL, icInfo: URL) {
        Task { await downloadAndInstall(from: archive7z, icInfo: icInfo) }
    }

    private func downloadAndInstall(from archive7z: URL, icInfo: URL) async {
        do {
            isDownloading = true
            status = "Extracting…"
            errorMessage = nil
            progress = 0.0

            // Extract into a temp directory
            let tempDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("ClickwheelGames-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            let extractionDir = tempDir.appendingPathComponent("extracted")
            try FileManager.default.createDirectory(at: extractionDir, withIntermediateDirectories: true)

            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/7z")
            proc.arguments = ["x", "-y", "-o\(extractionDir.path)", archive7z.path]
            try proc.run(); proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { throw NSError(domain: "Extraction failed", code: 1) }

            progress = 0.8
            // Locate the two Games_RO folders and IC-Info.sidb
            let allPodsDir = extractionDir.appendingPathComponent("iPod Games Files/All iPods/iPod_Control/Games_RO")
            let videoDir = extractionDir.appendingPathComponent("iPod Videos (5G and 5.5G only)/iPod_Control/Games_RO")
            guard FileManager.default.fileExists(atPath: allPodsDir.path),
                  FileManager.default.fileExists(atPath: icInfo.path) else {
                throw NSError(domain: "Missing game folders or keybag in the archive", code: 2)
            }

            keybagURL = icInfo
            gamesFolders = [allPodsDir]
            if FileManager.default.fileExists(atPath: videoDir.path) { gamesFolders.append(videoDir) }

            progress = 1.0
            isSetupComplete = true
            status = "Complete"
            isDownloading = false
        } catch {
            errorMessage = error.localizedDescription
            isDownloading = false
            status = "Ready"
        }
    }

    func cancel() {
        isDownloading = false
        status = "Ready"
        errorMessage = nil
    }

    func downloadAndInstall() async {
        do {
            // 1. Download the archive
            status = "Downloading…"
            let (data, _) = try await URLSession.shared.data(from: releaseURL)
            progress = 0.5
            // 2. Extract into a temp directory
            status = "Extracting…"
            let tempDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("ClickwheelGames-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            let zipPath = tempDir.appendingPathComponent("iPod.Games.Files.7z")
            try data.write(to: zipPath)
            let extractionDir = tempDir.appendingPathComponent("extracted")
            try FileManager.default.createDirectory(at: extractionDir, withIntermediateDirectories: true)
            // 3. Use 7z or unzip to extract the archive
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/7z")
            proc.arguments = ["x", "-y", "-o\(extractionDir.path)", zipPath.path]
            try proc.run(); proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { throw NSError(domain: "Extraction failed", code: 1) }
            progress = 0.8
            // 4. Locate the two Games_RO folders and IC-Info.sidb
            let allPodsDir = extractionDir.appendingPathComponent("iPod Games Files/All iPods/iPod_Control/Games_RO")
            let videoDir = extractionDir.appendingPathComponent("iPod Videos (5G and 5.5G only)/iPod_Control/Games_RO")
            let icInfoPath = extractionDir.appendingPathComponent("IC-Info.sidb")
            guard FileManager.default.fileExists(atPath: allPodsDir.path),
                  FileManager.default.fileExists(atPath: icInfoPath.path) else {
                throw NSError(domain: "Missing game folders or keybag in the archive", code: 2)
            }
            // 5. Save the folder references so the Assistant can add them to record.games
            keybagURL = icInfoPath
            gamesFolders = [allPodsDir]
            if FileManager.default.fileExists(atPath: videoDir.path) { gamesFolders.append(videoDir) }
            progress = 1.0
            isSetupComplete = true
            status = "Complete"
            isDownloading = false
        } catch {
            errorMessage = error.localizedDescription
            isDownloading = false
            status = "Ready"
        }
    }
}
