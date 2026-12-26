import CryptoKit
import Foundation
import IPodCore

extension Model {
    var title: String { self == .video5G ? "iPod with video" : "iPod with video, enhanced" }
    var generation: String { self == .video5G ? "Fifth generation, 2005" : "Late fifth generation, 2006" }
    var blurb: String {
        self == .video5G ? "The first iPod to play video, with a 2.5-inch color screen."
            : "The 2006 update. Adds search and a brighter screen."
    }
}

/// Apple's software for one model. The app neither includes nor passes on any of it.
struct Software {
    let version: String, url: URL, archiveDigest: String, digest: String, bytes: Int, folder: String, file: String

    static func of(_ m: Model) -> Software {
        let base = "http://appldnld.apple.com/iPod/SBML/osx/bundles/"
        return m == .video5G
            ? Software(version: "1.3", url: URL(string: base + "061-2965.20080313.R45jT/iPod_13.1.3.ipsw")!,
                       archiveDigest: "66aad071f960061dcfbdfe69773a698a59b9635c18ba9cb4478f57fd69306cb7",
                       digest: "0bcb7219a9a7c05fa1e742ac070b9e2ad5c58745fdd9ed67e58182be07d0ca47", bytes: 6_526_351, folder: "iPod_13.1.3", file: "Firmware-13.6.3")
            : Software(version: "1.3", url: URL(string: base + "061-2967.20080313.Cnvkg/iPod_25.1.3.ipsw")!,
                       archiveDigest: "840b2480ad5b692c098cb772c3d2bf8f58bf37557788782b596ac01c27ecdc32",
                       digest: "c32abc5ffcd68df22df5c90f13c1df272456baa703648e8ce48c9e856ae0eeb9", bytes: 6_533_633, folder: "iPod_25.1.3", file: "Firmware-25.6.3")
    }

    enum Problem: LocalizedError {
        case missing(Model), damaged, notTheSoftware(Model), otherModel(Model, Model), server(Int), offline(String)
        var errorDescription: String? {
            switch self {
            case .missing(let m): "Apple\u{2019}s software for the \(m.title) is not installed."
            case .damaged: "The download does not match Apple\u{2019}s file, so it was not kept. Try again."
            case .notTheSoftware(let m): "That file is not version \(Software.of(m).version) of the software for the \(m.title). Choose \(Software.of(m).url.lastPathComponent)."
            case .otherModel(let got, let want): "That is the software for the \(got.title). This one needs \(Software.of(want).url.lastPathComponent)."
            case .server(let code): "Apple\u{2019}s server answered with an error (\(code)). Try again later, or choose a file you already have."
            case .offline(let why): "The download stopped. \(why)"
            }
        }
    }
}

/// The software kept on this Mac, shared by every iPod of a model.
struct SoftwareShelf {
    let folder: URL
    func file(_ m: Model) -> URL { let s = Software.of(m); return folder.appendingPathComponent(s.folder).appendingPathComponent(s.file) }
    func has(_ m: Model) -> Bool { FileManager.default.fileExists(atPath: file(m).path) }

    func image(_ m: Model) throws -> FirmwareImage {
        guard has(m) else { throw Software.Problem.missing(m) }
        return try FirmwareImage(path: file(m).path)
    }

    static func digest(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }

    /// Takes an .ipsw archive or the firmware file from inside one, and keeps it only if it is Apple's.
    func install(_ source: URL, for m: Model) throws {
        let data = try Data(contentsOf: source, options: .mappedIfSafe), print = Self.digest(data), s = Software.of(m)
        for other in Model.allCases where other != m && [Software.of(other).archiveDigest, Software.of(other).digest].contains(print) {
            throw Software.Problem.otherModel(other, m)
        }
        try FileManager.default.createDirectory(at: file(m).deletingLastPathComponent(), withIntermediateDirectories: true)
        if print == s.digest {
            if source.standardizedFileURL != file(m).standardizedFileURL { try data.write(to: file(m), options: .atomic) }
            return
        }
        guard print == s.archiveDigest else { throw Software.Problem.notTheSoftware(m) }
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("iPodSim-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: scratch) }
        let unpack = Process()
        unpack.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        unpack.arguments = ["-x", "-k", source.path, scratch.path]
        try unpack.run()
        unpack.waitUntilExit()
        guard let d = try? Data(contentsOf: scratch.appendingPathComponent(s.file)), Self.digest(d) == s.digest else { throw Software.Problem.damaged }
        try d.write(to: file(m), options: .atomic)
    }

    func remove(_ m: Model) throws {
        let d = file(m).deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: d.path) { try FileManager.default.trashItem(at: d, resultingItemURL: nil) }
    }
}

/// One download from Apple. The server only offers plain HTTP, so the file's
/// fingerprint is what vouches for it.
@MainActor @Observable
final class Download: NSObject, URLSessionDownloadDelegate {
    enum Stage: Equatable { case idle, running(Double), checking, done, failed(String) }
    private(set) var stage = Stage.idle
    private var task: URLSessionDownloadTask?
    private var session: URLSession?
    let model: Model, shelf: SoftwareShelf
    private let address: URL

    init(_ m: Model, _ shelf: SoftwareShelf) {
        model = m; self.shelf = shelf
        address = Software.of(m).url
        if shelf.has(m) { stage = .done }
    }

    func start() {
        cancel()
        stage = .running(0)
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 30
        session = URLSession(configuration: c, delegate: self, delegateQueue: .main)
        task = session?.downloadTask(with: address)
        task?.resume()
    }
    func cancel() {
        task?.cancel(); session?.invalidateAndCancel(); task = nil; session = nil
        if case .running = stage { stage = .idle }
    }
    func choose(_ file: URL) {
        do { try shelf.install(file, for: model); stage = .done } catch { stage = .failed(error.localizedDescription) }
    }

    nonisolated func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didWriteData _: Int64, totalBytesWritten n: Int64, totalBytesExpectedToWrite all: Int64) {
        MainActor.assumeIsolated { if t == task { stage = .running(Double(n) / Double(max(all, Int64(Software.of(model).bytes)))) } }
    }
    nonisolated func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didFinishDownloadingTo file: URL) {
        MainActor.assumeIsolated {
            guard t == task else { return }
            task = nil
            if let code = (t.response as? HTTPURLResponse)?.statusCode, code != 200 { stage = .failed(Software.Problem.server(code).localizedDescription); return }
            stage = .checking
            do {
                guard try SoftwareShelf.digest(Data(contentsOf: file)) == Software.of(model).archiveDigest else { throw Software.Problem.damaged }
                try shelf.install(file, for: model)
                stage = .done
            } catch { stage = .failed(error.localizedDescription) }
        }
    }
    nonisolated func urlSession(_ s: URLSession, task t: URLSessionTask, didCompleteWithError error: Error?) {
        MainActor.assumeIsolated {
            guard t == task, let error, (error as? URLError)?.code != .cancelled else { return }
            task = nil
            stage = .failed(Software.Problem.offline(error.localizedDescription).localizedDescription)
        }
    }
}
