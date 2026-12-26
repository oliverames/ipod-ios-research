import CryptoKit
import Foundation
import IPodCore

/// Where the firmware and the emulated disk live, outside any repository.
struct Library {
    static let appleURL = URL(string: "http://appldnld.apple.com/iPod/SBML/osx/bundles/061-2967.20080313.Cnvkg/iPod_25.1.3.ipsw")!
    static let appleDigest = "840b2480ad5b692c098cb772c3d2bf8f58bf37557788782b596ac01c27ecdc32"

    let folder: URL
    var firmwareFolder: URL { folder.appendingPathComponent("Firmware") }
    var diskImage: URL { folder.appendingPathComponent("Disks/iPod.img") }
    private var chosen: URL { firmwareFolder.appendingPathComponent("iPod_25.1.3/Firmware-25.6.3") }

    /// `IPODSIM_HOME` points a test run at a folder of its own.
    init() {
        if let p = ProcessInfo.processInfo.environment["IPODSIM_HOME"] { folder = URL(fileURLWithPath: p) }
        else {
            folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("iPodSim")
        }
    }

    enum Problem: LocalizedError {
        case missingFirmware, wrongModel, noFirmwareInArchive, badDownload
        var errorDescription: String? {
            switch self {
            case .missingFirmware: return "No iPod software is installed."
            case .wrongModel: return "That file is not software for the iPod with video."
            case .noFirmwareInArchive: return "That archive holds no iPod software."
            case .badDownload: return "The download does not match Apple's file, so it was not kept."
            }
        }
    }

    func firmware() throws -> FirmwareImage {
        guard FileManager.default.fileExists(atPath: chosen.path) else { throw Problem.missingFirmware }
        return try FirmwareImage(path: chosen.path)
    }

    func disk(for firmware: FirmwareImage) throws -> DiskImage {
        if !FileManager.default.fileExists(atPath: diskImage.path) {
            try FileManager.default.createDirectory(at: diskImage.deletingLastPathComponent(), withIntermediateDirectories: true)
            try DiskImage.create(path: diskImage.path, firmware: firmware.data)
        }
        return try DiskImage(path: diskImage.path)
    }

    func eraseDisk() throws {
        if FileManager.default.fileExists(atPath: diskImage.path) { try FileManager.default.trashItem(at: diskImage, resultingItemURL: nil) }
    }

    /// Accepts an .ipsw archive or the firmware file from inside one.
    func install(_ source: URL) throws {
        var file = source
        if source.pathExtension.lowercased() == "ipsw" || source.pathExtension.lowercased() == "zip" {
            let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("iPodSim-" + UUID().uuidString)
            try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: temporary) }
            let unpack = Process()
            unpack.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            unpack.arguments = ["-x", "-k", source.path, temporary.path]
            try unpack.run()
            unpack.waitUntilExit()
            let names = try FileManager.default.contentsOfDirectory(atPath: temporary.path)
            guard let name = names.first(where: { $0.hasPrefix("Firmware-") }) else { throw Problem.noFirmwareInArchive }
            file = temporary.appendingPathComponent(name)
            try keep(file)
        } else { try keep(file) }
    }

    private func keep(_ file: URL) throws {
        let image = try FirmwareImage(path: file.path)
        guard try image.payload("osos").count > 0, image.entries.contains(where: { $0.name == "rsrc" }) else { throw Problem.wrongModel }
        guard file.standardizedFileURL != chosen.standardizedFileURL else { return }
        try FileManager.default.createDirectory(at: chosen.deletingLastPathComponent(), withIntermediateDirectories: true)
        try image.data.write(to: chosen, options: .atomic)
    }

    /// Apple only serves this file over plain HTTP, so its digest is checked.
    func download() async throws {
        let (temporary, _) = try await URLSession.shared.download(from: Self.appleURL)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let digest = SHA256.hash(data: try Data(contentsOf: temporary)).map { String(format: "%02x", $0) }.joined()
        guard digest == Self.appleDigest else { throw Problem.badDownload }
        try FileManager.default.createDirectory(at: firmwareFolder, withIntermediateDirectories: true)
        let archive = firmwareFolder.appendingPathComponent("iPod_25.1.3.ipsw")
        if !FileManager.default.fileExists(atPath: archive.path) { try FileManager.default.copyItem(at: temporary, to: archive) }
        try install(archive)
    }
}
