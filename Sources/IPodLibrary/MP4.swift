import Foundation

/// The iPod only starts an MPEG-4 file whose index comes before its audio.
/// Many encoders write the index last, so copies are put in the other order.
/// The audio itself is unchanged.
public enum MP4 {
    private struct Atom { let kind: String, start: Int, body: Int, end: Int }

    private static func atoms(_ d: [UInt8], _ from: Int, _ to: Int) -> [Atom]? {
        var out: [Atom] = [], p = from
        while p + 8 <= to {
            var size = number(d, p, 4), body = p + 8
            if size == 1, p + 16 <= to { size = number(d, p + 8, 8); body = p + 16 }
            if size == 0 { size = to - p }
            guard size >= body - p, size <= to - p else { return nil }
            out.append(Atom(kind: String(decoding: d[p + 4..<p + 8], as: UTF8.self), start: p, body: body, end: p + size))
            p += size
        }
        return out
    }

    /// Returns the rearranged file, or nothing if it is fine as it is or cannot be read.
    public static func indexFirst(_ data: Data) -> Data? {
        let d = [UInt8](data)
        guard let top = atoms(d, 0, d.count), let index = top.first(where: { $0.kind == "moov" }), let media = top.first(where: { $0.kind == "mdat" }),
              index.start > media.start else { return nil }
        var moov = Array(d[index.start..<index.end])
        let shift = moov.count
        var ok = true
        func walk(_ from: Int, _ to: Int) {
            for a in atoms(moov, from, to) ?? [] {
                switch a.kind {
                case "trak", "mdia", "minf", "stbl": walk(a.body, a.end)
                case "stco", "co64":
                    let width = a.kind == "stco" ? 4 : 8, count = number(moov, a.body + 4, 4)
                    guard a.body + 8 + count * width <= a.end else { ok = false; return }
                    for i in 0..<count {
                        let at = a.body + 8 + i * width, old = number(moov, at, width)
                        // Only what lies between the two places moves.
                        let new = old >= media.start && old < index.start ? old + shift : old
                        if width == 4 && new > 0xFFFF_FFFF { ok = false }
                        for b in 0..<width { moov[at + b] = UInt8(truncatingIfNeeded: new >> ((width - 1 - b) * 8)) }
                    }
                default: break
                }
            }
        }
        walk(8, moov.count)
        guard ok, index.body - index.start == 8 else { return nil }
        var out = Data(d[..<media.start])
        out.append(contentsOf: moov)
        out.append(contentsOf: d[media.start..<index.start])
        out.append(contentsOf: d[index.end...])
        return out
    }

    private static func number(_ d: [UInt8], _ at: Int, _ n: Int) -> Int { (0..<n).reduce(0) { $0 << 8 | Int(d[at + $1]) } }
}
