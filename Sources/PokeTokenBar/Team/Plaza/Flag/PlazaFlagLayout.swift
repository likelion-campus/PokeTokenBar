import Foundation

/// Where the flag game sits on the plaza: the seats in front of the campfire, the held view and the flags' places.
enum PlazaFlagLayout {
    static let seatRow = 19, callerRow = 17, centreX = 24               // tiles; the campfire is (23,15)–(24,16)
    static let topReserve: CGFloat = 90, bottomReserve: CGFloat = 40    // points kept clear for the pills and the keys line
    static let playerFlagScale: CGFloat = 1, callerFlagScale: CGFloat = 2   // world points per sheet pixel
    static let standIn = CGSize(width: 40, height: 56)                  // a figure without a picture yet
    static let bigTextTop: CGFloat = 76, keysLineBottom: CGFloat = 24   // camera texts, points from the window's edge

    /// Row 19, one tile apart, centred on x 24 (eight: 20…27; two: 23, 24).
    static func seats(_ n: Int) -> [TilePoint] {
        let first = centreX - n / 2
        return (0..<n).map { TilePoint(x: first + $0, y: seatRow) }
    }

    /// World: x 24 tiles (between the fire's columns), row 17's foot.
    static var callerFoot: CGPoint {
        let t = CGFloat(PlazaMap.tileSize)
        return CGPoint(x: CGFloat(centreX) * t, y: (CGFloat(callerRow) + 0.875) * t)
    }

    /// World: everything that must be visible, for `n` players.
    static func neededRect(players n: Int) -> CGRect {
        let t = CGFloat(PlazaMap.tileSize)
        let row = seats(n)
        let first = CGFloat(row.first?.x ?? centreX), last = CGFloat(row.last?.x ?? centreX)
        let minY = CGFloat(callerRow - 4) * t, maxY = CGFloat(seatRow + 1) * t + 8
        return CGRect(x: (first - 1) * t, y: minY, width: (last + 2) * t - (first - 1) * t, height: maxY - minY)
    }

    /// The largest zoom (1...3) at which `neededRect` fits left of the roster with the reserves kept, and the focus that centres it there.
    static func view(players n: Int, viewport: CGSize) -> (zoom: Int, focus: CGPoint) {
        let rect = neededRect(players: n)
        let covered = PlazaRosterMetrics.coveredWidth
        let zoom = [3, 2, 1].first {
            let z = CGFloat($0)
            return rect.width * z <= viewport.width - covered && rect.height * z <= viewport.height - topReserve - bottomReserve
        } ?? 1
        let z = CGFloat(zoom)
        return (zoom, CGPoint(x: rect.midX + covered / (2 * z), y: rect.midY - (topReserve - bottomReserve) / (2 * z)))
    }

    /// Both flags of a figure (scene rects): the blue pole at its left edge, the white pole at its right, cloths pointing right;
    /// raised cloth 2 points above the head, the pole never below the foot.
    static func flagFrames(figure: CGRect, scale s: CGFloat) -> (blue: CGRect, white: CGRect) {
        let top = max(figure.minY + 55 * s, figure.maxY + 2 + 21 * s)
        let size = CGSize(width: 26 * s, height: 55 * s)
        return (CGRect(origin: CGPoint(x: figure.minX, y: top - 55 * s), size: size),
                CGRect(origin: CGPoint(x: figure.maxX - 4 * s, y: top - 55 * s), size: size))
    }

    /// True when some neighbours' plates would touch.
    static func staggers(plateWidths: [CGFloat], spacing: CGFloat) -> Bool {
        zip(plateWidths, plateWidths.dropFirst()).contains { ($0 + $1) / 2 + 4 > spacing }
    }
}
