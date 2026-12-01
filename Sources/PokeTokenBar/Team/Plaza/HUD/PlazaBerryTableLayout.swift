import Foundation

/// Where everything on the berry five table goes, in window points with the origin top-left. The numbers are the approved mockup's, in units
/// of `u`: a stage 100u wide and 62.5u high (16:10), centred in the window, where the mockup's percentages are fractions of that stage.
/// Seat `i` of `n` sits at angle `a = π/2 + 2πi/n` (screen y down: seat 0 at the bottom, then clockwise), its pile on the inner ellipse and
/// its deck beside the pile along the tangent, both turned to face their seat.
///
/// Cards and seat boxes shrink by their own factors, in steps of 2 %, only as far as their own limits need. Cards (`shrink`): piles and decks
/// (rotated rectangles) stay clear of each other and of the centre plate, and every corner lies inside the rim's outer edge (the felt plus the
/// rim). Seat boxes (`seatShrink`): clear of each other and of every card, inside the window. The user chose this over one common factor and
/// over keeping the corners inside the felt (the sheet's candidate 3).
struct PlazaBerryTableLayout: Equatable {
    struct Seat: Equatable {
        var box: CGRect
        /// Centres of the face-up pile and of the deck, both rotated by `rotation` about their centre.
        var pile: CGPoint
        var deck: CGPoint
        var rotation: CGFloat
    }

    /// The mockup's unit: one hundredth of the stage's width.
    var unit: CGFloat
    /// The cards' factor and the seat boxes' factor: 1 when nothing needed to shrink.
    var shrink: CGFloat
    var seatShrink: CGFloat
    /// The table ellipse's box.
    var felt: CGRect
    /// The centre plate, and the bell inside it.
    var center: CGRect
    var bell: CGRect
    /// A face-up card and a deck card, unrotated.
    var card: CGSize
    var deckCard: CGSize
    var seats: [Seat]

    static let shrinkStep: CGFloat = 0.02
    static let minimumShrink: CGFloat = 0.3
    /// The plate's and a seat box's size in `u` before shrinking; the seat box holds the sprite, the name and the five score circles.
    static let plateSize = CGSize(width: 23, height: 22)
    static let seatSize = CGSize(width: 11, height: 12.5)
    static let bellSide: CGFloat = 6, bellTop: CGFloat = 4.2
    /// The least gap two shapes keep, in points (so rounding to device pixels never makes them touch).
    static let clearance: CGFloat = 0.2

    /// The wood rim's width around the felt, in `u` (the drawing's rim and its shadow ring).
    static let rimWidth: CGFloat = 1.4

    enum Limit { case seatSeat, seatWindow, seatCard, cardCard, cardPlate, cardRim }

    /// `stageBox`: fit the stage in this box instead of the whole window (chat corner candidate 3; nil keeps today's layout).
    static func make(viewport: CGSize, seats n: Int, scale: CGFloat, stageBox: CGRect? = nil) -> PlazaBerryTableLayout {
        func search(_ limits: Set<Limit>, _ make: (CGFloat) -> PlazaBerryTableLayout) -> PlazaBerryTableLayout {
            var f: CGFloat = 1
            while true {
                let layout = make(f)
                if layout.isClear(in: viewport, limits: limits) || f - shrinkStep < minimumShrink - 0.0001 { return layout }
                f -= shrinkStep
            }
        }
        // The cards first, with the seat boxes full size (their own limits do not apply to the cards' factor), then the seat boxes around them.
        let cards = search([.cardCard, .cardPlate, .cardRim]) { build(viewport: viewport, seats: n, scale: scale, shrink: $0, seatShrink: 1, stageBox: stageBox) }
        return search([.seatSeat, .seatWindow, .seatCard]) { build(viewport: viewport, seats: n, scale: scale, shrink: cards.shrink, seatShrink: $0, stageBox: stageBox) }
    }

    private static func build(viewport: CGSize, seats n: Int, scale: CGFloat, shrink f: CGFloat, seatShrink fs: CGFloat, stageBox: CGRect?) -> PlazaBerryTableLayout {
        let stage = stageBox.map { PlazaTableStage(box: $0) } ?? PlazaTableStage(viewport: viewport)
        let u = stage.unit, stageH = stage.height
        func snap(_ v: CGFloat) -> CGFloat { (v * scale).rounded() / scale }
        func x(_ percent: CGFloat) -> CGFloat { stage.x(percent) }
        func y(_ percent: CGFloat) -> CGFloat { stage.y(percent) }
        func rect(_ r: CGRect) -> CGRect { CGRect(x: snap(r.minX), y: snap(r.minY), width: snap(r.width), height: snap(r.height)) }
        func centred(_ c: CGPoint, _ size: CGSize) -> CGRect {
            rect(CGRect(x: c.x - size.width / 2, y: c.y - size.height / 2, width: size.width, height: size.height))
        }
        let mid = CGPoint(x: x(50), y: y(50))
        let box = CGSize(width: seatSize.width * u * fs, height: seatSize.height * u * fs)
        let card = CGSize(width: snap(7.6 * u * f), height: snap(10.6 * u * f))
        let deckCard = CGSize(width: snap(6.2 * u * f), height: snap(8.6 * u * f))
        let plate = centred(mid, CGSize(width: plateSize.width * u, height: plateSize.height * u))
        let side = bellSide * u
        var seats: [Seat] = []
        for i in 0..<n {
            let a = PlazaTableStage.angle(seat: i, of: n)
            var seatBox = centred(CGPoint(x: x(50 + 44.5 * cos(a)), y: y(50 + 41.5 * sin(a))), box)
            // A seat the stage's edge would cut off stays in the window.
            seatBox.origin.x = min(max(seatBox.minX, 0), viewport.width - seatBox.width)
            seatBox.origin.y = min(max(seatBox.minY, 0), viewport.height - seatBox.height)
            let pile = CGPoint(x: x(50 + 29 * cos(a)), y: y(50 + 25 * sin(a)))
            let deck = CGPoint(x: pile.x + 9 * u * -sin(a), y: pile.y + 9 * u * cos(a))
            seats.append(Seat(box: seatBox, pile: pile, deck: deck, rotation: a - .pi / 2))
        }
        return PlazaBerryTableLayout(unit: u, shrink: f, seatShrink: fs, felt: rect(CGRect(x: x(13), y: y(13), width: 74 * u, height: 0.74 * stageH)),
                                     center: plate,
                                     bell: rect(CGRect(x: plate.midX - side / 2, y: plate.minY + bellTop * u, width: side, height: side)),
                                     card: card, deckCard: deckCard, seats: seats)
    }

    // MARK: overlap

    /// The shapes as rotated rectangles: each seat's pile and deck.
    func pileCorners(_ i: Int) -> [CGPoint] { PlazaTableGeometry.corners(centre: seats[i].pile, size: card, rotation: seats[i].rotation) }
    func deckCorners(_ i: Int) -> [CGPoint] { PlazaTableGeometry.corners(centre: seats[i].deck, size: deckCard, rotation: seats[i].rotation) }

    /// What a seat's chat bubble keeps clear of: every pile and deck, the centre plate and each seat's name and score row (`scoreRow` tall, at the
    /// bottom of its box).
    /// `scoreAbove`: seats whose score row is at the top of their box (chat corner candidate 4).
    func bubbleAvoid(scoreRow: CGFloat, scoreAbove: Set<Int> = []) -> [[CGPoint]] {
        seats.indices.flatMap { [pileCorners($0), deckCorners($0)] } + [PlazaTableGeometry.corners(of: center)]
            + seats.enumerated().map { PlazaTableGeometry.corners(of: CGRect(x: $1.box.minX, y: scoreAbove.contains($0) ? $1.box.minY : $1.box.maxY - scoreRow, width: $1.box.width, height: scoreRow)) }
    }

    /// Whether the given limits hold: seat boxes inside the window and clear of each other, every pile and deck clear of each other, of the
    /// centre plate and of the seat boxes, and every pile and deck corner inside the rim's outer edge.
    func isClear(in viewport: CGSize, limits: Set<Limit>) -> Bool {
        let gap = Self.clearance
        var shapes: [(corners: [CGPoint], seat: Int)] = []
        for i in seats.indices { shapes.append((pileCorners(i), i)); shapes.append((deckCorners(i), i)) }
        let plate = PlazaTableGeometry.corners(of: center)
        if limits.contains(.seatWindow) { for seat in seats where !CGRect(origin: .zero, size: viewport).contains(seat.box) { return false } }
        if limits.contains(.seatSeat) {
            for i in seats.indices {
                for j in seats.indices where j > i && !PlazaTableGeometry.apart(PlazaTableGeometry.corners(of: seats[i].box), PlazaTableGeometry.corners(of: seats[j].box), gap: gap) { return false }
            }
        }
        let rim = Self.rimWidth * unit
        let rx = felt.width / 2 + rim, ry = felt.height / 2 + rim
        for (k, shape) in shapes.enumerated() {
            if limits.contains(.cardRim) {
                for p in shape.corners {
                    let dx = (p.x - felt.midX) / rx, dy = (p.y - felt.midY) / ry
                    if dx * dx + dy * dy > 1 { return false }
                }
            }
            if limits.contains(.cardPlate), !PlazaTableGeometry.apart(shape.corners, plate, gap: gap) { return false }
            if limits.contains(.seatCard) { for seat in seats where !PlazaTableGeometry.apart(shape.corners, PlazaTableGeometry.corners(of: seat.box), gap: gap) { return false } }
            if limits.contains(.cardCard) { for other in shapes[(k + 1)...] where !PlazaTableGeometry.apart(shape.corners, other.corners, gap: gap) { return false } }
        }
        return true
    }
}
