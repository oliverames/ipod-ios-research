import Foundation
import IPodCore
import IPodImport
import IPodLibrary

setvbuf(stdout, nil, _IOLBF, 0)
let usage = """
usage:
  ipodfiles import <disk image> <file or folder>...   add music
  ipodfiles games <disk image> <folder>...            copy click wheel games as they are
  ipodfiles photos <disk image> <folder>...           replace the photos, one album per folder
  ipodfiles list <disk image> [path]                  show files on the iPod
  ipodfiles get <disk image> <path> <file>            copy a file off the iPod
  ipodfiles put <disk image> <file> <path>            copy a file onto the iPod
  ipodfiles remove <disk image> <path>                delete a file or folder
Use these only while the iPod is off.
"""
func die(_ s: String) -> Never { FileHandle.standardError.write(Data((s + "\n").utf8)); exit(1) }
let a = Array(CommandLine.arguments.dropFirst())
guard a.count >= 2 else { die(usage) }
do {
    let disk = try DiskImage(path: a[1])
    func urls() -> [URL] { a.dropFirst(2).map { URL(fileURLWithPath: $0) } }
    switch a[0] {
    case "import":
        let storage = try IPodStorage(disk)
        let importer = Importer(storage), start = Date()
        try await importer.run(Importer.files(in: urls()), report: { p in if p.done % 50 == 0 { print("\(p.done) of \(p.total), \(p.freeBytes / 1_000_000) MB free") } })
        print("songs on the iPod: \(storage.tracks.count), converted \(importer.converted), skipped \(importer.skipped.count), \(storage.volume.freeBytes / 1_000_000) MB free, \(Int(Date().timeIntervalSince(start))) s")
        for (why, n) in Dictionary(grouping: importer.skipped, by: \.reason).mapValues(\.count) { print("  \(n): \(why)") }
    case "games":
        let storage = try IPodStorage(disk)
        for g in urls().flatMap(Game.find) {
            if g.runsOnVideo { try storage.add(g) }
            print("\(g.id)  \(g.name) \(g.version)  \(g.bytes / 1000) KB\(g.licensed ? ", licensed to an account" : "")\(g.runsOnVideo ? "" : ", not for this iPod")")
        }
    case "photos":
        let storage = try IPodStorage(disk)
        try storage.setPhotos(urls().map { folder in
            let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).sorted { $0.path < $1.path }
            return (folder.lastPathComponent, files.compactMap { f in
                (try? Data(contentsOf: f)).flatMap(Importer.decode).map { image in Thumbnails.photos.map { Importer.pixels(image, $0, fill: $0.width < 200) } }
            })
        })
    case "list":
        for e in try FATVolume(disk).list(a.count > 2 ? a[2] : "") { print("\(e.isDirectory ? "d" : "-") \(e.size)\t\(e.name)") }
    case "get" where a.count == 4: try FATVolume(disk).read(a[2]).write(to: URL(fileURLWithPath: a[3]))
    case "put" where a.count == 4:
        let v = try FATVolume(disk)
        try v.copy(from: URL(fileURLWithPath: a[2]), to: a[3]); v.flush()
    case "remove" where a.count == 3: let v = try FATVolume(disk); try v.remove(a[2]); v.flush()
    default: die(usage)
    }
} catch { die(error.localizedDescription) }
