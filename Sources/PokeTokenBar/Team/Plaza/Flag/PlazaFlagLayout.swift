import Foundation

/// Where the flag game sits on the plaza: the caller behind the campfire, the players in a wide half ring round its front, the held view and
/// the flags' places.
enum PlazaFlagLayout {
    static let callerRow = 14, centreX = 24                             // tiles; the campfire is (23,15)–(24,16), the caller north of it
    static let callerCentre = CGPoint(x: 24, y: 14.5)                   // tiles: the middle of the caller's tile pair, what the seats face
    static let playerLoweredAlpha: CGFloat = 0, callerLoweredAlpha: CGFloat = 0.4   // a lowered flag: a player's is hidden, the caller's faint
    static let topReserve: CGFloat = 90, bottomReserve: CGFloat = 40    // points kept clear for the pills and the keys line
    static let playerFlagScale: CGFloat = 1, callerFlagScale: CGFloat = 2   // world points per sheet pixel
    static let standIn = CGSize(width: 40, height: 56)                  // a figure without a picture yet
    static let bigTextTop: CGFloat = 76, keysLineBottom: CGFloat = 24   // camera texts, points from the window's edge

    /// The eight seats of a wide half ring round the campfire's front, the left arm's top first, round the bottom and up the right
    /// (neighbours at least three tiles apart, mirrored about the line between columns 23 and 24). Seat 3, the solo try's me, is the
    /// bottom seat left of centre.
    private static let ring = [TilePoint(x: 18, y: 13), TilePoint(x: 18, y: 16), TilePoint(x: 19, y: 19), TilePoint(x: 22, y: 20),
                               TilePoint(x: 25, y: 20), TilePoint(x: 28, y: 19), TilePoint(x: 29, y: 16), TilePoint(x: 29, y: 13)]

    /// The first `n` seats grow from the bottom centre outwards (seats 3 and 4 first), so an even number is mirrored and an odd one is one off.
    static func seats(_ n: Int) -> [TilePoint] {
        let count = min(max(n, 0), ring.count)
        let first = 4 - (count + 1) / 2
        return Array(ring[first..<first + count])
    }

    /// Towards the caller along the longer axis (the vertical one on a tie).
    static func facing(of seat: TilePoint) -> PlazaDirection {
        let dx = callerCentre.x - (CGFloat(seat.x) + 0.5), dy = callerCentre.y - (CGFloat(seat.y) + 0.5)
        if abs(dx) > abs(dy) { return dx > 0 ? .right : .left }
        return dy > 0 ? .down : .up
    }

    /// World: x 24 tiles (between the fire's columns), row 14's foot.
    static var callerFoot: CGPoint {
        let t = CGFloat(PlazaMap.tileSize)
        return CGPoint(x: CGFloat(centreX) * t, y: (CGFloat(callerRow) + 0.875) * t)
    }

    /// World: everything that must be visible, for `n` players.
    static func neededRect(players n: Int) -> CGRect {
        let t = CGFloat(PlazaMap.tileSize)
        let row = seats(n)
        let first = CGFloat(row.map(\.x).min() ?? centreX), last = CGFloat(row.map(\.x).max() ?? centreX)
        // The caller's figure (his poles may rise into the top reserve) with a little air, down to the lowest seat's tile.
        let minY = CGFloat(callerRow - 3) * t - 8, maxY = CGFloat((row.map(\.y).max() ?? callerRow) + 1) * t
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
