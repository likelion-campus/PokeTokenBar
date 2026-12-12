import Foundation

/// The obstacle race's course drawn from the plaza's own tile sheet (`plaza-tiles.png`, 16 px cells). Every picture is a cut
/// from the sheet, trimmed of its empty border, or the water recoloured as the frozen pond is; nothing is drawn by code.
/// Sheet pixels are doubled (no interpolation), so one sheet cell is one 32 px tile.
struct PlazaRaceArt {
    static let margin = 2, tile = 32                 // forest columns on each side; picture pixels per tile
    /// The pieces that move or change while the game runs, one picture each.
    let log, ball, gateOpen, gateClosed, wall, crate: PlazaImage

    private let sheet: Pix, gloss: Pix?
    private let cannonRight, cannonLeft, pit, stoneBridge, woodBridge, flag, banner, gate: Pix

    /// What must lie inside the sheet; a smaller (test) sheet makes no art.
    private static let needs = (width: 496, height: 556)
    private static let cell = 16

    init?(sheet image: PlazaImage, iceGloss: PlazaImage?) {
        guard image.width >= Self.needs.width, image.height >= Self.needs.height else { return nil }
        let s = Pix(image)
        sheet = s
        gloss = iceGloss.map(Pix.init)
        func cut(_ x: Int, _ y: Int, _ w: Int, _ h: Int) -> Pix { s.cut(x, y, w, h).trimmed() }
        let closed = cut(62, 498, 66, 58)  // 66: the sheet's next picture starts at 128
        var open = closed
        let arch = cut(168, 500, 49, 46)
        open.over(arch, x: (closed.width - arch.width) / 2, y: closed.height - arch.height - 4)
        gate = closed
        gateClosed = closed.doubled().image
        gateOpen = open.doubled().image
        log = cut(48, 80, 48, 16).doubled().image
        ball = cut(194, 354, 12, 14).doubled().image
        crate = cut(30 * Self.cell, 0, 16, 32).doubled().image
        cannonRight = cut(224, 440, 26, 24)
        cannonLeft = cut(262, 440, 28, 24)
        // The pit is 33 px tall; its top row goes so it lies exactly on its two tiles.
        let pitCut = cut(184, 402, 32, 34)
        pit = pitCut.height > 2 * Self.cell ? pitCut.cut(0, pitCut.height - 2 * Self.cell, pitCut.width, 2 * Self.cell) : pitCut
        stoneBridge = cut(312, 456, 64, 72)
        banner = s.cut(80, 430, 16, 36)
        // The flag's cloth and its pole are two cuts joined.
        var f = Pix(width: 30, height: 57)
        f.over(s.cut(52, 462, 30, 33), x: 0, y: 0)
        f.over(s.cut(52, 495, 8, 24), x: 0, y: 33)
        flag = f.trimmed()
        // The wood bridge: its ends from the cut, its middle repeated to four rows plus the overhang.
        let w = cut(91, 101, 27, 37)
        var long = Pix(width: w.width, height: 4 * Self.cell + 10)
        let mid = w.cut(0, 9, w.width, w.height - 20)
        var y = 0
        while y < long.height { long.over(mid, x: 0, y: y); y += mid.height }
        long.clear(0, 0, w.width, 9)
        long.clear(0, long.height - 11, w.width, 11)
        long.over(w.cut(0, 0, w.width, 9), x: 0, y: 0)
        long.over(w.cut(0, w.height - 11, w.width, 11), x: 0, y: long.height - 11)
        woodBridge = long
        // The wall: the sheet's stone face, its left and right ends and a middle cell repeated across 14 tiles.
        let face = s.cut(352, 48, 48, 48).trimmed()
        var wide = Pix(width: PlazaRace.columns * Self.cell, height: face.height)
        for i in 0..<PlazaRace.columns {
            let from = i == 0 ? 0 : i == PlazaRace.columns - 1 ? 32 : 16
            wide.over(face.cut(from, 0, 16, face.height), x: i * Self.cell, y: 0)
        }
        wall = wide.doubled().image
    }

    /// Everything that never moves: terrain, forest, hedges, rocks, pits, bridges, cannons, flags, the finish. (14 + 2·margin) × rows tiles.
    func ground(_ course: PlazaRaceCourse) -> PlazaImage {
        let m = Self.margin, c = Self.cell, cols = PlazaRace.columns + 2 * m, rows = course.rows
        var canvas = Pix(width: cols * c, height: rows * c, opaque: true)

        /// The floor of a picture tile; nil outside the lane (forest side).
        func floor(_ x: Int, _ y: Int) -> PlazaRaceCourse.Floor? {
            let lx = x - m
            guard lx >= 0, lx < PlazaRace.columns, y >= 0, y < rows else { return nil }
            return course.floor(at: TilePoint(x: lx, y: y))
        }
        func isFloor(_ f: PlazaRaceCourse.Floor, _ dx: Int, _ dy: Int, from x: Int, _ y: Int) -> Bool { floor(x + dx, y + dy) == f }
        let wet: (TilePoint) -> Bool = { floor($0.x, $0.y) == .water }
        let frozen: (TilePoint) -> Bool = { floor($0.x, $0.y) == .ice }
        let ice: [UInt32: UInt32] = [0x1E7CB8: PlazaIceArt.fill, 0x165C88: PlazaIceArt.band, 0x5AAEE4: PlazaIceArt.hilite]
        // Each distinct cut (and the iced water cell) is made once: the same few cells repeat across the whole picture.
        struct CutKey: Hashable { let x, y, w, h: Int }
        var cuts: [CutKey: Pix] = [:], icedCuts: [CutKey: Pix] = [:]
        func piece(_ x: Int, _ y: Int, _ w: Int, _ h: Int) -> Pix {
            let key = CutKey(x: x, y: y, w: w, h: h)
            if let hit = cuts[key] { return hit }
            let made = sheet.cut(x, y, w, h)
            cuts[key] = made
            return made
        }
        func icedPiece(_ x: Int, _ y: Int, _ w: Int, _ h: Int) -> Pix {
            let key = CutKey(x: x, y: y, w: w, h: h)
            if let hit = icedCuts[key] { return hit }
            let made = piece(x, y, w, h).recoloured(ice)
            icedCuts[key] = made
            return made
        }

        for y in 0..<rows {
            for x in 0..<cols {
                let at = (x * c, y * c), here = floor(x, y)
                func put(_ col: Int, _ row: Int) { canvas.over(piece(col * c, row * c, c, c), x: at.0, y: at.1) }
                switch here {
                case .water?:
                    put(3, 7)
                case .ice?:
                    canvas.over(icedPiece(3 * c, 7 * c, c, c), x: at.0, y: at.1)
                    if let gloss, Self.roll(x, y, 1, 100) < 18 { canvas.over(gloss, x: at.0, y: at.1) }
                case .dirt?, .stone?, .brick?:
                    let g = PlazaTileArt.grassCells[Self.roll(x, y, 2, PlazaTileArt.grassCells.count)]
                    put(g.col, g.row)
                    guard let f = here else { break }
                    let up = isFloor(f, 0, -1, from: x, y), down = isFloor(f, 0, 1, from: x, y)
                    let left = isFloor(f, -1, 0, from: x, y), right = isFloor(f, 1, 0, from: x, y)
                    switch f {
                    case .dirt: put(!left ? 0 : !right ? 2 : 1, !up ? 29 : !down ? 31 : 30)
                    case .stone: put(!left ? 22 : !right ? 24 : 23, !up ? 0 : !down ? 2 : 1)
                    case .brick: put(13 + x % 2, 15 + y % 2)
                    case .grass, .ice, .water: break
                    }
                case .grass?, nil:
                    let g = PlazaTileArt.grassCells[Self.roll(x, y, 2, PlazaTileArt.grassCells.count)]
                    put(g.col, g.row)
                    let p = TilePoint(x: x, y: y)
                    if case .cell(let col, let row) = PlazaPond.shore(at: p, isWater: wet) {
                        put(col, row)
                    } else if case .cell(let col, let row) = PlazaPond.shore(at: p, isWater: frozen) {
                        canvas.over(icedPiece(col * c, row * c, c, c), x: at.0, y: at.1)
                    } else if Self.roll(x, y, 3, 100) < 5 {
                        let f = PlazaTileArt.flowerCells[Self.roll(x, y, 4, PlazaTileArt.flowerCells.count)]
                        put(f.col, f.row)
                    }
                }
            }
        }

        // Upright things, drawn from the back so a lower one covers the one above it.
        var things: [(pix: Pix, x: Int, base: Int)] = []
        func cell(_ col: Int, _ row: Int, w: Int = 1, h: Int = 1) -> Pix { piece(col * c, row * c, w * c, h * c) }
        func tileX(_ x: Int) -> Int { (m + x) * c }

        for y in 0..<rows {
            var x = 0
            while x < PlazaRace.columns {
                guard course.hedges.contains(TilePoint(x: x, y: y)) else { x += 1; continue }
                var end = x
                while course.hedges.contains(TilePoint(x: end + 1, y: y)) { end += 1 }
                for k in x...end {
                    let pix = end == x ? cell(2, 14) : k == x ? cell(0, 16) : k == end ? cell(1, 16) : cell(2, 13)
                    things.append((pix, tileX(k), (y + 1) * c))
                }
                x = end + 1
            }
        }
        for r in course.rocks { things.append((cell(7 + Self.roll(r.x, r.y, 5, 3), 5), tileX(r.x), (r.y + 1) * c)) }
        for p in course.pits where p.x % 2 == 0 && !course.pits.contains(TilePoint(x: p.x, y: p.y - 1)) {
            things.append((pit, tileX(p.x) + (2 * c - pit.width) / 2, (p.y + 2) * c))
        }
        for k in course.cannons {
            let pix = k.direction == .right ? cannonRight : cannonLeft
            let x = k.direction == .right ? tileX(k.tile.x) + 2 : tileX(k.tile.x + 1) - pix.width - 2
            things.append((pix, x, (k.tile.y + 1) * c))
        }
        for b in course.bridges {
            things.append((stoneBridge, tileX(b.stone) + (3 * c - stoneBridge.width) / 2, b.rows.upperBound * c + 5))
            things.append((woodBridge, tileX(b.wood) - 6, b.rows.upperBound * c + 5))
        }
        for band in course.flagBands {
            things.append((flag, tileX(0) - 2, (band.lowerBound + 3) * c - 6))
            things.append((flag.flipped(), tileX(PlazaRace.columns) - flag.width + 2, (band.lowerBound + 3) * c - 6))
        }
        let mid = cols * c / 2, line = 6 * c
        things.append((gate, mid - gate.width / 2, line))
        things.append((banner, mid - gate.width / 2 - banner.width - 6, line - 2))
        things.append((banner, mid + gate.width / 2 + 6, line - 2))
        things.append((flag, tileX(0) + 4, line))
        things.append((flag.flipped(), tileX(PlazaRace.columns) - flag.width - 4, line))
        for x in [0, PlazaRace.columns - 1] { things.append((cell(2, 14), tileX(x), line)) }

        for t in things.enumerated().sorted(by: { ($0.element.base, $0.offset) < ($1.element.base, $1.offset) }).map(\.element) {
            canvas.over(t.pix, x: t.x, y: t.base - t.pix.height)
        }

        // The forest on both sides, staggered as on the plaza's map: a round tree every other tile, lower ones over higher.
        let tree = cell(5, 16, w: 2, h: 2)
        for oy in -1..<rows {
            for ox in -1..<cols where (ox + oy) % 2 == 0 && (ox + 1 <= m - 1 || ox >= m + PlazaRace.columns) {
                canvas.over(tree, x: ox * c, y: oy * c)
            }
        }
        return canvas.doubled().image
    }

    /// 0..<n from a tile and a salt, the same on every platform.
    private static func roll(_ x: Int, _ y: Int, _ salt: UInt64, _ n: Int) -> Int {
        var g = PlazaSplitMix64(seed: UInt64(truncatingIfNeeded: x) << 32 ^ UInt64(truncatingIfNeeded: y) ^ salt << 56)
        return Int(g.next() % UInt64(n))
    }
}

/// Sheet pixels (premultiplied RGBA8) that can be cut, joined, flipped and doubled.
private struct Pix {
    let width: Int, height: Int
    var bytes: [UInt8]

    init(width: Int, height: Int, opaque: Bool = false) {
        self.width = width; self.height = height
        bytes = [UInt8](repeating: opaque ? 255 : 0, count: width * height * 4)
    }

    init(_ image: PlazaImage) {
        width = image.width; height = image.height
        bytes = image.pixels.bytes
    }

    var image: PlazaImage {
        var bitmap = PlazaBitmap(width: width, height: height)
        bitmap.bytes = bytes
        return PlazaImage(bitmap: bitmap)
    }

    func cut(_ x: Int, _ y: Int, _ w: Int, _ h: Int) -> Pix {
        var out = Pix(width: w, height: h)
        for row in 0..<h {
            let from = ((y + row) * width + x) * 4
            out.bytes.replaceSubrange(row * w * 4..<(row + 1) * w * 4, with: bytes[from..<from + w * 4])
        }
        return out
    }

    /// Without its empty border.
    func trimmed() -> Pix {
        var x0 = width, y0 = height, x1 = -1, y1 = -1
        for y in 0..<height {
            for x in 0..<width where bytes[(y * width + x) * 4 + 3] != 0 {
                x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
            }
        }
        return x1 < 0 ? self : cut(x0, y0, x1 - x0 + 1, y1 - y0 + 1)
    }

    func flipped() -> Pix {
        var out = self
        for y in 0..<height {
            for x in 0..<width {
                for k in 0..<4 { out.bytes[(y * width + x) * 4 + k] = bytes[(y * width + width - 1 - x) * 4 + k] }
            }
        }
        return out
    }

    /// Every pixel as 2×2, no interpolation.
    func doubled() -> Pix {
        var out = Pix(width: width * 2, height: height * 2)
        let w = width, h = height
        // One 32-bit word a pixel: each is copied, not taken apart by channel.
        bytes.withUnsafeBytes { src in
            out.bytes.withUnsafeMutableBytes { dst in
                for y in 0..<h {
                    let top = 2 * y * 2 * w, bottom = top + 2 * w
                    for x in 0..<w {
                        let p = src.loadUnaligned(fromByteOffset: (y * w + x) * 4, as: UInt32.self)
                        dst.storeBytes(of: p, toByteOffset: (top + 2 * x) * 4, as: UInt32.self)
                        dst.storeBytes(of: p, toByteOffset: (top + 2 * x + 1) * 4, as: UInt32.self)
                        dst.storeBytes(of: p, toByteOffset: (bottom + 2 * x) * 4, as: UInt32.self)
                        dst.storeBytes(of: p, toByteOffset: (bottom + 2 * x + 1) * 4, as: UInt32.self)
                    }
                }
            }
        }
        return out
    }

    /// Opaque pixels whose colour is a key become its value; the rest stay.
    func recoloured(_ map: [UInt32: UInt32]) -> Pix {
        var out = self
        for i in stride(from: 0, to: bytes.count, by: 4) where bytes[i + 3] == 255 {
            let key = UInt32(bytes[i]) << 16 | UInt32(bytes[i + 1]) << 8 | UInt32(bytes[i + 2])
            if let to = map[key] {
                out.bytes[i] = UInt8(to >> 16 & 0xFF); out.bytes[i + 1] = UInt8(to >> 8 & 0xFF); out.bytes[i + 2] = UInt8(to & 0xFF)
            }
        }
        return out
    }

    mutating func clear(_ x: Int, _ y: Int, _ w: Int, _ h: Int) {
        for row in y..<y + h {
            for i in (row * width + x) * 4..<(row * width + x + w) * 4 { bytes[i] = 0 }
        }
    }

    /// `src` over this image at (x, y), clipped; premultiplied source-over.
    mutating func over(_ src: Pix, x: Int, y: Int) {
        let w = width, h = height
        let x0 = max(0, -x), x1 = min(src.width, w - x)   // the columns of `src` that land inside
        guard x0 < x1 else { return }
        src.bytes.withUnsafeBytes { sraw in
            bytes.withUnsafeMutableBytes { draw in
                for sy in 0..<src.height {
                    let dy = y + sy
                    guard dy >= 0, dy < h else { continue }
                    for sx in x0..<x1 {
                        let si = sy * src.width + sx, di = dy * w + x + sx
                        let a = Int(sraw[si * 4 + 3])
                        if a == 0 { continue }
                        if a == 255 {
                            draw.storeBytes(of: sraw.loadUnaligned(fromByteOffset: si * 4, as: UInt32.self), toByteOffset: di * 4, as: UInt32.self)   // nothing of what is under it shows
                        } else {
                            let s = si * 4, d = di * 4
                            for k in 0..<4 { draw[d + k] = UInt8(min(255, Int(sraw[s + k]) + Int(draw[d + k]) * (255 - a) / 255)) }
                        }
                    }
                }
            }
        }
    }
}
