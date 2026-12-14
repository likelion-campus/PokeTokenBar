import Foundation

/// The flag game's flags and the grey of a fallen player. Nothing is drawn: the race's flag is cut from the tile sheet the
/// same way the race cuts it, its cloth is slid down the pole for "lowered", and exact colours are swapped (as `PlazaIceArt.shards`).
struct PlazaFlagArt {
    static let width = 26, height = 55, loweredClothY = 33   // sheet pixels; the cloth is 22 × 20 at x 4
    static let blue: [UInt32: UInt32] = [0x5D5DA3: 0x3F8AE6, 0x462B5E: 0x1C3F7E, 0x404077: 0x2B62B4]   // the look sheet's C1
    static let white: [UInt32: UInt32] = [0x5D5DA3: 0xF2F2F4, 0x462B5E: 0x9AA3B8, 0x404077: 0xC6CCD8, 0xD6DDDE: 0x7C89AA]

    private let pole: PlazaBitmap, cloth: PlazaBitmap

    /// nil for a sheet too small to cut from.
    init?(sheet: PlazaImage) {
        let s = sheet.pixels
        guard s.width >= 82, s.height >= 519 else { return nil }
        var canvas = PlazaBitmap(width: 30, height: 57)
        Self.over(&canvas, s.cropped(to: PlazaPixelRect(x: 52, y: 462, width: 30, height: 33)), x: 0, y: 0)
        Self.over(&canvas, s.cropped(to: PlazaPixelRect(x: 52, y: 495, width: 8, height: 24)), x: 0, y: 33)
        let flag = Self.trimmed(canvas)
        guard flag.width == Self.width, flag.height == Self.height else { return nil }
        pole = flag.cropped(to: PlazaPixelRect(x: 0, y: 0, width: 4, height: Self.height))
        cloth = flag.cropped(to: PlazaPixelRect(x: 4, y: 1, width: 22, height: 20))
    }

    func picture(_ side: PlazaFlagSide, raised: Bool) -> PlazaImage {
        var out = PlazaBitmap(width: Self.width, height: Self.height)
        Self.over(&out, pole, x: 0, y: 0)
        Self.over(&out, cloth, x: 4, y: raised ? 1 : Self.loweredClothY)
        let map = side == .blue ? Self.blue : Self.white
        for i in stride(from: 0, to: out.bytes.count, by: 4) where out.bytes[i + 3] == 255 {
            let key = UInt32(out.bytes[i]) << 16 | UInt32(out.bytes[i + 1]) << 8 | UInt32(out.bytes[i + 2])
            if let to = map[key] {
                out.bytes[i] = UInt8(to >> 16 & 0xFF); out.bytes[i + 1] = UInt8(to >> 8 & 0xFF); out.bytes[i + 2] = UInt8(to & 0xFF)
            }
        }
        return PlazaImage(bitmap: out)
    }

    /// The same picture in grey: luma per pixel on the stored (premultiplied) bytes, alpha kept.
    static func greyed(_ image: PlazaImage) -> PlazaImage {
        var out = image.pixels
        for i in stride(from: 0, to: out.bytes.count, by: 4) {
            let y = (299 * Int(out.bytes[i]) + 587 * Int(out.bytes[i + 1]) + 114 * Int(out.bytes[i + 2])) / 1000
            out.bytes[i] = UInt8(y); out.bytes[i + 1] = UInt8(y); out.bytes[i + 2] = UInt8(y)
        }
        return PlazaImage(bitmap: out)
    }

    /// `src` over `dst` at (x, y), clipped; premultiplied source-over.
    private static func over(_ dst: inout PlazaBitmap, _ src: PlazaBitmap, x: Int, y: Int) {
        for sy in 0..<src.height {
            let dy = y + sy
            guard dy >= 0, dy < dst.height else { continue }
            for sx in 0..<src.width {
                let dx = x + sx
                guard dx >= 0, dx < dst.width else { continue }
                let s = (sy * src.width + sx) * 4, d = (dy * dst.width + dx) * 4
                let a = Int(src.bytes[s + 3])
                if a == 0 { continue }
                for k in 0..<4 { dst.bytes[d + k] = UInt8(min(255, Int(src.bytes[s + k]) + (a == 255 ? 0 : Int(dst.bytes[d + k]) * (255 - a) / 255))) }
            }
        }
    }

    /// Without its empty border.
    private static func trimmed(_ b: PlazaBitmap) -> PlazaBitmap {
        var x0 = b.width, y0 = b.height, x1 = -1, y1 = -1
        for y in 0..<b.height {
            for x in 0..<b.width where b.bytes[(y * b.width + x) * 4 + 3] != 0 {
                x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
            }
        }
        return x1 < 0 ? b : b.cropped(to: PlazaPixelRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1))
    }
}
