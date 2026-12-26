/// Writes an RGB565 image as a PNG with stored (uncompressed) blocks.
public enum PNG {
    public static func encode(rgb565 pixels: [UInt16], width: Int, height: Int) -> [UInt8] {
        var raw: [UInt8] = []
        raw.reserveCapacity((width * 3 + 1) * height)
        for y in 0..<height {
            raw.append(0)
            for x in 0..<width {
                let p = pixels[y * width + x]
                let r = UInt8(p >> 11), g = UInt8((p >> 5) & 63), b = UInt8(p & 31)
                raw.append((r << 3) | (r >> 2)); raw.append((g << 2) | (g >> 4)); raw.append((b << 3) | (b >> 2))
            }
        }
        var z: [UInt8] = [0x78, 0x01]
        var at = 0
        while at < raw.count {
            let n = min(65535, raw.count - at), inverse = 65535 - n
            z.append(at + n == raw.count ? 1 : 0)
            z.append(contentsOf: [UInt8(n & 255), UInt8(n >> 8), UInt8(inverse & 255), UInt8(inverse >> 8)])
            z.append(contentsOf: raw[at..<at + n])
            at += n
        }
        var a: UInt32 = 1, b: UInt32 = 0
        for v in raw { a = (a + UInt32(v)) % 65521; b = (b + a) % 65521 }
        z += be((b << 16) | a)
        var out: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        out += chunk("IHDR", be(UInt32(width)) + be(UInt32(height)) + [8, 2, 0, 0, 0])
        out += chunk("IDAT", z)
        out += chunk("IEND", [])
        return out
    }

    private static func be(_ v: UInt32) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: v >> UInt32(24 - $0 * 8)) } }

    private static func chunk(_ type: String, _ data: [UInt8]) -> [UInt8] {
        let body = Array(type.utf8) + data
        var crc: UInt32 = .max
        for v in body {
            crc ^= UInt32(v)
            for _ in 0..<8 { crc = crc & 1 != 0 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1 }
        }
        return be(UInt32(data.count)) + body + be(~crc)
    }
}
