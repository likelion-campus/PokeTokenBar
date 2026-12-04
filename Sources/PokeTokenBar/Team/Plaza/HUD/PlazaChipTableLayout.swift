import Foundation

/// Where everything on the chip pass table goes, in window points with the origin top-left. The numbers are the approved mockup's, in units of
/// `u`: the stage of `PlazaTableStage` (100u wide, 62.5u high), where the mockup's percentages are fractions of that stage. Seat `i` of `n`
/// sits at angle `a = π/2 + 2πi/n` (seat 0, me, at the bottom, then clockwise); a hand of small number tiles lies on the felt in front of
/// its seat, mine above my seat, and my chips, score line and note (`mine`) next to it.
///
/// Hands (`handShrink`) and seat boxes (`seatShrink`) shrink by their own factors, in steps of 2 %, only as far as their own limits need, as
/// berry five's cards and seats do. `mine` and my hand follow the hands' factor.
///
/// The chat takes the window's bottom left: a small badge while the field is closed (`badge`), the input bar and a 3-line log while it is open
/// (`corner`). The rule at this table (spec §5.7): while the field is open `mine` and my hand are never covered by the corner (other seats
/// may be, the middle may not: `cornerClearsCentre`); while it is closed the badge is apart from every hand, `mine` and every
/// seat's chips and score rows. When the corner would cover `mine` or my hand they move to the nearest free place (`placeMyBlock`).
struct PlazaChipTableLayout: Equatable {
    struct Seat: Equatable {
        /// The sprite, the name, and (but seat 0) the chips and the score rows.
        var box: CGRect
        /// Where the cards this seat took lie.
        var hand: CGRect
    }

    var stage: PlazaTableStage
    var felt: CGRect
    /// The card in the middle, the deck on its left, the pot (chip and "×3") on its right.
    var card: CGRect, deck: CGRect, pot: CGRect
    /// The turn bar (15 segments and room for the seconds on their right) and the line of guide text and buttons under it.
    var bar: CGRect, guide: CGRect
    /// Inside `guide`: the event row (which shows the chat-open hint instead while the field is open on my turn) and the turn row, its text on
    /// the left and my two buttons on the right.
    var guideEvent: CGRect, guideTurn: CGRect
    var take: CGRect, pass: CGRect
    /// The result plate: it covers deck, card, pot, bar and guide.
    var result: CGRect
    /// My big chip, my score line and the note.
    var mine: CGRect
    /// A tile in another seat's hand, and in mine.
    var tile: CGSize, myTile: CGSize
    /// The least height a tile of the hands (and one of mine) is ever drawn at, whatever the tiles' scale: its number's line plus the band.
    var tileMinHeight: CGFloat, myTileMinHeight: CGFloat
    /// By seat: 0 is me at the bottom, then clockwise.
    var seats: [Seat]
    /// The hands' factor and the seat boxes' factor: 1 when nothing needed to shrink.
    var handShrink: CGFloat, seatShrink: CGFloat
    /// The chat badge (closed field) and the corner the input bar and log take (nil: the field is closed).
    var badge: CGRect
    var corner: CGRect?
    /// The height of a seat's chips and score rows, at the bottom of its box (what the badge keeps clear of).
    var rowsHeight: CGFloat

    static let shrinkStep: CGFloat = 0.02
    static let minimumHandShrink: CGFloat = 0.4, minimumSeatShrink: CGFloat = 0.4
    /// The least gap two shapes keep, in points (so rounding to device pixels never makes them touch).
    static let clearance: CGFloat = 0.2
    /// The wood rim's width around the felt, in `u`; a hand stays inside the felt and its rim.
    static let rimWidth: CGFloat = 1.4
    /// Sizes in `u` before shrinking, from the mockups (stage 940 by 588, u = 9.4 px).
    static let seatSize = CGSize(width: 16, height: 15), handSize = CGSize(width: 20.2, height: 7.2), myHandSize = CGSize(width: 24, height: 10)
    static let cardSize = CGSize(width: 11.1, height: 15.1), deckSize = CGSize(width: 6.6, height: 9.1), potSize = CGSize(width: 12, height: 9.1)
    static let tileSize = CGSize(width: 3.0, height: 3.8), myTileSize = CGSize(width: 3.6, height: 4.7)
    /// The turn bar's segments, gaps and the gap before the seconds; the card, deck and pot keep `centreGap` between them.
    static let segmentSize = CGSize(width: 1.5, height: 1.3), segmentGap: CGFloat = 0.3, secondsGap: CGFloat = 0.6, centreGap: CGFloat = 1.9
    /// On a card with a picture: the air above the number, between it and the picture and below the picture, as a fraction of the number's height.
    static let cardNumberAir: CGFloat = PlazaCardFace.numberAir
    /// The guide's least width; it grows until my two buttons and a short turn text share the turn row.
    static let guideWidth: CGFloat = 36, guideWidest: CGFloat = 50
    /// The guide's inner margin, the gap between its rows and between its buttons, a button's side padding and its height over a text line.
    static let guidePad: CGFloat = 3, guideRowGap: CGFloat = 1, buttonPad: CGFloat = 5, buttonExtra: CGFloat = 4
    /// My chip block's width in `u`, and its least height (two lines of text and a margin make it taller under bigger text).
    static let mineWidth: CGFloat = 24, mineHeight: CGFloat = 8

    /// The sizes text decides: the tile numbers and the seconds, and line heights.
    struct Metrics: Equatable {
        var lineSmall: CGFloat, lineBody: CGFloat, tileNumber: CGFloat, myTileNumber: CGFloat, seconds: CGFloat
        /// The widest take button (a pot of 99), the pass button and the turn text's room, in small text.
        var take: CGFloat, pass: CGFloat, turnText: CGFloat
        /// The least `mine` can be: the big chip and a count of up to two digits in a row, and two lines of small text under it (the score may break in two) and wide enough for the compact score.
        var mineMin: CGSize
        /// The compact score (the widest of -52 and 203 either way round) (what `mine` is widened for, up to 15u).
        var mineCompact: CGFloat

        init(_ text: any PlazaTextEngine) {
            func line(_ font: PlazaFont) -> CGFloat {
                let m = text.metrics(font)
                return (m.ascender - m.descender).rounded()
            }
            func width(_ s: String, _ font: PlazaFont) -> CGFloat { text.line(s, font: font).width }
            lineSmall = line(.plaza(.small))
            lineBody = line(.plaza(.body))
            tileNumber = width("35", .plaza(.small))
            myTileNumber = width("35", .plaza(.body))
            seconds = width("15", .plaza(.small))
            let l = L(.ko)
            take = width(l.plazaChipTakeButton(chips: 99), .plaza(.small))
            pass = width(l.plazaChipPassButton, .plaza(.small))
            turnText = width(l.plazaChipMyTurn, .plaza(.small))
            mineMin = CGSize(width: max(lineBody + 4 + width(l.plazaChipCount(99), .plaza(.body)) + 4, max(width(l.plazaChipMyScore(now: -52, ifTaken: nil), .plaza(.small)), width(l.plazaChipMyScore(now: 203, ifTaken: nil), .plaza(.small))) + 4), height: lineBody + 2 * lineSmall + 4)
            mineCompact = max(width(l.plazaChipMyScoreCompact(now: -52, ifTaken: 203), .plaza(.small)), width(l.plazaChipMyScoreCompact(now: 203, ifTaken: -52), .plaza(.small))) + 4
        }
    }

    enum Limit: CaseIterable { case seatSeat, seatWindow, seatHand, handHand, handCentre, handFelt, chatCorner, barKeepsMine, cornerCentre }

    /// The layout for `n` seats. `corner` is what the open chat field and log take (`PlazaTableChat.corner`; nil while the field is closed):
    /// the caller knows the log's height, so this stays a function of its inputs. Text widths come only through `text`.
    @MainActor static func make(viewport: CGSize, seats n: Int, scale: CGFloat, text: any PlazaTextEngine, corner: CGRect?) -> PlazaChipTableLayout {
        let metrics = Metrics(text)
        let badge = PlazaTableChat.badge(viewport: viewport)
        func search(_ minimum: CGFloat, _ limits: Set<Limit>, rows: Bool, _ build: (CGFloat) -> PlazaChipTableLayout) -> PlazaChipTableLayout {
            var f: CGFloat = 1
            while true {
                let layout = build(f)
                if layout.check(limits, in: viewport, rows: rows) || f - shrinkStep < minimum - 0.0001 { return layout }
                f -= shrinkStep
            }
        }
        // The hands first, with the seat boxes full size (their own limits do not apply to the hands' factor), then the seat boxes around them.
        let hands = search(minimumHandShrink, [.handHand, .handCentre, .handFelt, .barKeepsMine, .chatCorner], rows: false) {
            build(viewport: viewport, seats: n, scale: scale, metrics: metrics, badge: badge, corner: corner, hand: $0, seat: 1)
        }
        return search(minimumSeatShrink, [.seatSeat, .seatWindow, .seatHand, .chatCorner], rows: true) {
            build(viewport: viewport, seats: n, scale: scale, metrics: metrics, badge: badge, corner: corner, hand: hands.handShrink, seat: $0)
        }
    }

    private static func build(viewport: CGSize, seats n: Int, scale: CGFloat, metrics m: Metrics, badge: CGRect, corner: CGRect?,
                              hand f: CGFloat, seat fs: CGFloat) -> PlazaChipTableLayout {
        let stage = PlazaTableStage(viewport: viewport)
        let u = stage.unit, stageH = stage.height
        func snap(_ v: CGFloat) -> CGFloat { (v * scale).rounded() / scale }
        func rect(_ r: CGRect) -> CGRect { CGRect(x: snap(r.minX), y: snap(r.minY), width: snap(r.width), height: snap(r.height)) }
        func size(_ s: CGSize, _ k: CGFloat = 1) -> CGSize { CGSize(width: snap(s.width * u * k), height: snap(s.height * u * k)) }
        func centred(_ c: CGPoint, _ s: CGSize) -> CGRect { rect(CGRect(x: c.x - s.width / 2, y: c.y - s.height / 2, width: s.width, height: s.height)) }

        // The middle: the card, the deck and the pot beside it, the bar and the guide under it.
        let card = centred(CGPoint(x: stage.x(50), y: stage.y(39)), size(cardSize))
        let side = size(deckSize), potBox = size(potSize)
        let deck = rect(CGRect(x: card.minX - centreGap * u - side.width, y: card.midY - side.height / 2, width: side.width, height: side.height))
        let pot = rect(CGRect(x: card.maxX + centreGap * u, y: card.midY - potBox.height / 2, width: potBox.width, height: potBox.height))
        let segments = CGFloat(PlazaTableBar.segments) * segmentSize.width + CGFloat(PlazaTableBar.segments - 1) * segmentGap
        let seconds = max(2.4 * u, m.seconds + 2)
        let bar = rect(CGRect(x: card.midX - segments * u / 2, y: card.maxY + 0.8 * u, width: segments * u + secondsGap * u + seconds,
                              height: max(segmentSize.height * u, m.lineSmall)))
        // The guide: the event row and under it the turn row: the turn text on the left, my two buttons on the right, side by side while that is
        // no wider than `guideWidest` and one above the other (the turn text beside the first) when the text is bigger.
        let takeW = m.take + 2 * buttonPad, passW = m.pass + 2 * buttonPad
        let sideBySide = takeW + passW + m.turnText + guideRowGap * 3 + 2 * guidePad <= guideWidest * u
        let buttonH = m.lineSmall + (sideBySide ? buttonExtra : buttonExtra / 2)
        let buttonRows: CGFloat = sideBySide ? 1 : 2
        let guideW = sideBySide ? max(guideWidth * u, takeW + passW + m.turnText + guideRowGap * 3 + 2 * guidePad)
            : max(guideWidth * u, max(takeW, passW) + m.turnText + guideRowGap * 2 + 2 * guidePad)
        let turnH = buttonRows * buttonH + (buttonRows - 1) * guideRowGap
        let guideH = 2 * guidePad + m.lineSmall + guideRowGap + turnH
        let guide = rect(CGRect(x: card.midX - guideW / 2, y: bar.maxY + 0.4 * u, width: guideW, height: guideH))
        let guideEvent = CGRect(x: guide.minX + guidePad, y: guide.minY + guidePad, width: guide.width - 2 * guidePad, height: m.lineSmall)
        let guideTurn = CGRect(x: guideEvent.minX, y: guideEvent.maxY + guideRowGap, width: guideEvent.width, height: turnH)
        // Pass is on the left and take on the right, as their keys (Left and Right) are; one above the other, pass is the first.
        let takeRect = rect(CGRect(x: guideTurn.maxX - takeW, y: sideBySide ? guideTurn.minY : guideTurn.minY + buttonH + guideRowGap, width: takeW, height: buttonH))
        let passRect = rect(sideBySide ? CGRect(x: takeRect.minX - guideRowGap * 2 - passW, y: guideTurn.minY, width: passW, height: buttonH)
                                       : CGRect(x: guideTurn.maxX - passW, y: guideTurn.minY, width: passW, height: buttonH))
        let result = rect(deck.union(card).union(pot).union(bar).union(guide).insetBy(dx: -u, dy: -u))

        // Tiles: at least as wide as their number plus 4 points, and tall enough for the number and the band under it.
        let tile = CGSize(width: max(snap(tileSize.width * u * f), snap(m.tileNumber + 4)), height: max(snap(tileSize.height * u * f), snap(m.lineSmall + 6)))
        // My tiles never shrink with the hands' factor: all my cards show, each as its own tile, down to this legible size.
        let myTile = CGSize(width: max(snap(myTileSize.width * u * 0.8), snap(m.myTileNumber + 4)), height: max(snap(myTileSize.height * u * 0.8), snap(m.lineBody + 4)))

        // A seat box shrinks away from the table's middle (its outer edge stays put), so it gives way to its hand and to the other seats.
        func seatBox(_ i: Int, _ k: CGFloat) -> CGRect {
            let a = PlazaTableStage.angle(seat: i, of: n)
            return PlazaTableGeometry.seatBox(centre: CGPoint(x: stage.x(50 + 42.0 * cos(a)), y: stage.y(49.3 + 39.5 * sin(a))), size: size(seatSize),
                                              middle: CGPoint(x: stage.x(50), y: stage.y(49.3)), viewport: viewport, shrink: k, snap: rect)
        }
        let boxes = (0..<n).map { seatBox($0, fs) }
        // A hand shrinks toward its seat (the point of its full-size box nearest the seat's centre stays put), so it gives way to the middle.
        var hands = (0..<n).map { i -> CGRect in
            if i == 0 {
                // Mine lies in the bottom strip, left of my seat's box and right of the chat badge: room for up to twelve separate cards in two
                // rows at `myTile`'s size, whatever the window.
                let box = seatBox(0, fs)
                let rowGap = max(1, myTile.height * 0.1), between = max(2, myTile.width * 0.3)
                let height = snap(2 * myTile.height + rowGap + 1)
                let wanted = 6 * myTile.width + 5 * between + 2
                let top = max(0, min(box.maxY, viewport.height) - height)
                // Left of the badge and of any seat box that reaches down into the strip (the lower side seats with many players).
                var left = badge.maxX + 2
                for j in 1..<max(1, n) {
                    let other = seatBox(j, fs)
                    if other.maxY > top - clearance, other.maxX <= box.minX { left = max(left, other.maxX + 2) }
                }
                let right = box.minX - 2
                let width = max(0, min(wanted, right - left))
                return rect(CGRect(x: right - width, y: top, width: width, height: height))
            }
            let a = PlazaTableStage.angle(seat: i, of: n)
            let full = centred(CGPoint(x: stage.x(50 + 27.7 * cos(a)), y: stage.y(49.3 + 26.0 * sin(a))), size(handSize))
            let seat = seatBox(i, 1)
            let anchor = CGPoint(x: min(max(seat.midX, full.minX), full.maxX), y: min(max(seat.midY, full.minY), full.maxY))
            return rect(CGRect(x: anchor.x + (full.minX - anchor.x) * f, y: anchor.y + (full.minY - anchor.y) * f, width: full.width * f, height: full.height * f))
        }
        let mineSize = CGSize(width: snap(max(mineWidth * u * f, m.mineMin.width, min(m.mineCompact, 15 * u))), height: snap(max(max(mineHeight * u, 2 * m.lineBody + 4) * f, m.mineMin.height)))
        var mine = rect(CGRect(x: stage.x(50) + (seatSize.width / 2 + 1) * u, y: stage.origin.y + stageH - 0.5 * u - mineSize.height,
                               width: mineSize.width, height: mineSize.height))
        if let corner {
            let moved = placeMyBlock(hand: hands[0], mine: mine, corner: corner, viewport: viewport, pad: 1 / scale,
                                     avoid: Array(hands.dropFirst()) + [card, deck, pot, bar, guide], soft: (0..<n).map { seatBox($0, 1) })
            if let moved { hands[0] = moved.hand; mine = moved.mine }
        }
        let layout = PlazaChipTableLayout(
            stage: stage, felt: rect(CGRect(x: stage.x(12), y: stage.y(11), width: 76 * u, height: 0.76 * stageH)),
            card: card, deck: deck, pot: pot, bar: bar, guide: guide, guideEvent: guideEvent, guideTurn: guideTurn,
            take: takeRect, pass: passRect, result: result, mine: mine, tile: tile, myTile: myTile,
            tileMinHeight: snap(m.lineSmall + 6), myTileMinHeight: snap(m.lineBody + 4),
            seats: zip(boxes, hands).map { Seat(box: $0, hand: $1) }, handShrink: f, seatShrink: fs, badge: badge, corner: corner,
            rowsHeight: 2 * m.lineSmall + 2)
        return layout
    }

    // MARK: my block while the field is open

    private static func apart(_ a: CGRect, _ b: CGRect, gap: CGFloat = clearance) -> Bool {
        a.minX >= b.maxX + gap || b.minX >= a.maxX + gap || a.minY >= b.maxY + gap || b.minY >= a.maxY + gap
    }

    /// Where my hand and `mine` go while the corner is open: where they are when the corner leaves them alone, otherwise the nearest place inside
    /// the window that is clear of the corner, the other hands and the middle, and, if there is one, of the seat boxes too (`soft`: a seat
    /// box can shrink, so it is only preferred). Candidates lie on the edges of what is already there, so a block ends up against the corner,
    /// a seat or the window's edge. nil: no such place (the caller's factor shrinks and asks again).
    static func placeMyBlock(hand: CGRect, mine: CGRect, corner: CGRect, viewport: CGSize, pad: CGFloat, avoid: [CGRect], soft: [CGRect])
        -> (hand: CGRect, mine: CGRect)? {
        let window = CGRect(origin: .zero, size: viewport)
        func clear(_ r: CGRect, _ others: [CGRect]) -> Bool {
            guard r.minX >= window.minX, r.minY >= window.minY, r.maxX <= window.maxX, r.maxY <= window.maxY, apart(r, corner) else { return false }
            for o in others where !apart(r, o) { return false }
            return true
        }
        /// The places for a rectangle of `r`'s size, nearest to `r` first, `r` itself first when the corner leaves it alone.
        func candidates(_ r: CGRect, others: [CGRect], mustClear: [CGRect] = [], focus: CGRect? = nil) -> [CGRect] {
            if window.contains(r), apart(r, corner), mustClear.allSatisfy({ apart(r, $0) }) { return [r] }
            let edges = others + [corner]
            var xs = [window.minX, window.maxX - r.width, corner.maxX + pad], ys = [window.minY, window.maxY - r.height, corner.minY - pad - r.height]
            for o in edges { xs += [o.maxX + pad, o.minX - pad - r.width]; ys += [o.maxY + pad, o.minY - pad - r.height] }
            // `focus`: only the places along that rectangle's own edges (the rest were listed already).
            let focusX = focus.map { [$0.maxX + pad, $0.minX - pad - r.width] } ?? [], focusY = focus.map { [$0.maxY + pad, $0.minY - pad - r.height] } ?? []
            let sortedXs = Set(xs).sorted(), sortedYs = Set(ys).sorted()   // once, not for every x
            var found: [CGRect] = []
            for x in sortedXs {
                for y in sortedYs where focus == nil || focusX.contains(x) || focusY.contains(y) {
                    let c = CGRect(x: x, y: y, width: r.width, height: r.height)
                    if clear(c, others) { found.append(c) }
                }
            }
            return found.sorted { abs($0.minX - r.minX) + abs($0.minY - r.minY) < abs($1.minX - r.minX) + abs($1.minY - r.minY) }
        }
        for (others, tries) in [(avoid + soft, 4), (avoid, 24)] {   // the seat boxes are only a preference: few hands are tried against them
            // My block's places are listed once for what is fixed; a moved hand only asks for the first of them it leaves alone, and only when
            // none is left (the block then goes beside the hand) are the places along the hand's own edges generated.
            let base = candidates(mine, others: others)
            for h in candidates(hand, others: others).prefix(tries) {
                if let m = base.first(where: { apart($0, h) }) { return (h, m) }
                if let m = candidates(mine, others: others + [h], mustClear: [h], focus: h).first(where: { apart($0, h) }) { return (h, m) }
            }
        }
        return nil
    }

    // MARK: overlap

    /// A seat's chips and score rows: the bottom of its box (what the badge keeps clear of). Seat 0's are in `mine`.
    func rows(_ i: Int) -> CGRect {
        let box = seats[i].box, h = min(rowsHeight, box.height)
        return CGRect(x: box.minX, y: box.maxY - h, width: box.width, height: h)
    }

    /// Whether a corner (the open field and its log) leaves the card, the bar and the guide with its buttons alone: the player clicks them
    /// while typing. Shrinking cannot help, so the controller asks this for the log's three, two, one and no lines in turn and keeps the
    /// tallest that does.
    func cornerClearsCentre(_ corner: CGRect) -> Bool { [card, bar, guide].allSatisfy { Self.apart(corner, $0) } }

    /// The card, the bar and the guide: what a bubble never covers.
    var centre: [[CGPoint]] { [card, bar, guide].map { PlazaTableGeometry.corners(of: $0) } }

    /// Whether the given limits hold. Seat boxes: inside the window and clear of each other and of every hand and `mine`. Hands (and `mine`,
    /// my hand's neighbour): clear of each other and of the card, deck, pot, bar and guide, and every other seat's hand inside the felt and its rim (mine
    /// lies in the bottom strip beside my seat, outside the felt, and is not checked there). `chatCorner`: while closed the badge is clear of every hand, `mine`, the
    /// middle and every seat's chips and score rows; while open the corner is clear of my hand and `mine` (it may cover other seats; the middle is `cornerCentre`). `barKeepsMine`: while
    /// open the corner is clear of `mine` and my hand. `cornerCentre`: while open the corner is clear of the card, the bar and the guide.
    func isClear(in viewport: CGSize, limits: Set<Limit>) -> Bool { check(limits, in: viewport, rows: true) }

    fileprivate func check(_ limits: Set<Limit>, in viewport: CGSize, rows withRows: Bool) -> Bool {
        let hands = seats.map(\.hand), mineAndHands = hands + [mine], middle = [card, deck, pot, bar, guide]
        if limits.contains(.seatWindow) { for s in seats where !CGRect(origin: .zero, size: viewport).contains(s.box) { return false } }
        if limits.contains(.seatSeat) {
            for i in seats.indices { for j in seats.indices where j > i && !Self.apart(seats[i].box, seats[j].box) { return false } }
        }
        if limits.contains(.seatHand) {
            for s in seats { for h in mineAndHands where !Self.apart(s.box, h) { return false } }
        }
        if limits.contains(.handHand) {
            for i in mineAndHands.indices { for j in mineAndHands.indices where j > i && !Self.apart(mineAndHands[i], mineAndHands[j]) { return false } }
        }
        if limits.contains(.handCentre) {
            for h in mineAndHands { for c in middle where !Self.apart(h, c) { return false } }
        }
        if limits.contains(.handFelt) {
            let rim = Self.rimWidth * stage.unit
            let rx = felt.width / 2 + rim, ry = felt.height / 2 + rim
            for (i, h) in hands.enumerated() where i > 0 {
                for p in PlazaTableGeometry.corners(of: h) {
                    let dx = (p.x - felt.midX) / rx, dy = (p.y - felt.midY) / ry
                    if dx * dx + dy * dy > 1 { return false }
                }
            }
        }
        if limits.contains(.chatCorner) {
            if let corner {
                for r in [hands[0], mine] where !Self.apart(corner, r) { return false }
            } else {
                for r in mineAndHands + [card, deck, pot, bar, guide] where !Self.apart(badge, r) { return false }
                if withRows { for i in seats.indices.dropFirst() where !Self.apart(badge, self.rows(i)) { return false } }
            }
        }
        if limits.contains(.cornerCentre), let corner, !cornerClearsCentre(corner) { return false }
        if limits.contains(.barKeepsMine), let corner {
            for r in [mine, hands[0]] where !Self.apart(corner, r) { return false }
        }
        return true
    }
}

// MARK: - Hands

/// One tile of a hand: a card, a run of cards held as one tile, or the "+n" that stands for the rest.
struct PlazaChipPiece: Equatable {
    var label: String
    var cards: [Int]
    var frame: CGRect
    /// Whether the tile's number is in the score (a run's lowest card; a tile for a whole run counts too). Uncounted tiles are grey.
    var counts: Bool
    /// The tile holds the number next to the card in the middle (a card one off it is worth more to its holder): the gold rim.
    var rim: Bool
    /// The tile holds the seat's hidden card (a shown one): it carries the hidden mark.
    var hidden = false
    /// The seat's hidden card lying face down: no number, no cards, never grey or rimmed.
    var faceDown = false
}

enum PlazaChipHand {
    static let maxRows = 2, minTileScale: CGFloat = 0.6, shrinkStep: CGFloat = 0.05

    private struct Item {
        var label: String
        var cards: [Int]
        var counts: Bool
        var rim: Bool
        var startsRun: Bool
        var hidden = false
        var faceDown = false
    }

    /// The cards' tiles inside `area`, ascending: a run side by side (only its lowest counts), at most `maxRows` rows. When they do not fit,
    /// each run becomes one tile "12–14" (`PlazaChip.Shows.compressRuns`), then the tiles shrink by `shrinkStep` down to `minTileScale`
    /// (a tile is never narrower than its label plus 4), and last the tiles that still do not fit give way to one "+n" tile for the cards left
    /// out. The seat's hidden card (`hidden`): a shown one is arranged with the cards (it joins runs, folds, greys and rims like any card, its tile marked
    /// `hidden`); a face-down one is one more tile, first, "?", outside every run, and the last to give way. `mine` (my own hand) tries every card as its own tile first, shrinking the tiles, and folds runs only after that. Rows are centred in the area; `measure` is the width of a label in the tile's font.
    static func arrange(_ cards: [Int], current: Int?, in area: CGRect, tile: CGSize, mine: Bool = false, minHeight: CGFloat = 0,
                        hidden: PlazaChipBoard.Seat.Hidden? = nil, measure: (String) -> CGFloat) -> [PlazaChipPiece] {
        var shownHidden: Int?
        var faceDown = false
        switch hidden {
        case .shown(let n)?: shownHidden = n
        case .faceDown?: faceDown = true
        case nil: break
        }
        let cards = cards + (shownHidden.map { [$0] } ?? [])
        let runs = PlazaChip.runs(cards)
        guard !runs.isEmpty || faceDown else { return [] }
        let l = L(.ko)
        let back = faceDown ? [Item(label: "?", cards: [], counts: true, rim: false, startsRun: true, faceDown: true)] : []
        func rimmed(_ held: [Int]) -> Bool {
            guard PlazaChip.Shows.neighbourRim, let current else { return false }
            return held.contains { abs($0 - current) == 1 }
        }
        let separate = back + runs.flatMap { run in
            run.enumerated().map { Item(label: "\($1)", cards: [$1], counts: $0 == 0, rim: rimmed([$1]), startsRun: $0 == 0, hidden: $1 == shownHidden) }
        }
        if let pieces = flow(separate, in: area, tile: tile, scale: 1, minHeight: minHeight, measure: measure) { return pieces }
        if mine {
            // My cards, in this order: every card its own tile with the gaps tightening and the tiles narrowing (never shorter: the number
            // must fit), then runs folded into "a–b" tiles the same way, then a third row where the area's height allows, and last "+n" for the
            // highest cards (it still carries them).
            let foldedMine = runs.map { run in Item(label: run.count == 1 ? "\(run[0])" : l.plazaChipRun(from: run[0], to: run[run.count - 1]), cards: run, counts: true, rim: rimmed(run), startsRun: true, hidden: shownHidden.map { run.contains($0) } ?? false) }
            let foldedMineAll = back + foldedMine
            for rows in [maxRows, maxRows + 1] {
                for items in [separate, foldedMineAll] {
                    var scale: CGFloat = 1
                    while true {
                        if let pieces = flow(items, in: area, tile: tile, scale: scale, heightScale: 1, maxRows: rows, minHeight: minHeight, measure: measure) { return pieces }
                        if scale - shrinkStep < minTileScale - 0.0001 { break }
                        scale -= shrinkStep
                    }
                }
            }
            for kept in stride(from: foldedMineAll.count - 1, through: back.count, by: -1) {
                let left = foldedMineAll[kept...].flatMap(\.cards)
                let more = Item(label: l.plazaChipMore(left.count), cards: left, counts: false, rim: foldedMineAll[kept...].contains(where: \.rim), startsRun: true,
                                hidden: foldedMineAll[kept...].contains(where: \.hidden))
                if let pieces = flow(Array(foldedMineAll[..<kept]) + [more], in: area, tile: tile, scale: minTileScale, heightScale: 1, maxRows: maxRows, minHeight: minHeight, measure: measure) { return pieces }
            }
            return [PlazaChipPiece(label: l.plazaChipMore(cards.count), cards: runs.flatMap { $0 }, frame: area, counts: false, rim: false, hidden: shownHidden != nil)]
        }
        let folded = back + runs.map { run in
            Item(label: run.count == 1 ? "\(run[0])" : l.plazaChipRun(from: run[0], to: run[run.count - 1]), cards: run, counts: true, rim: rimmed(run), startsRun: true,
                 hidden: shownHidden.map { run.contains($0) } ?? false)
        }
        let items = PlazaChip.Shows.compressRuns ? folded : separate
        var scale: CGFloat = 1
        while true {
            if PlazaChip.Shows.compressRuns || scale < 1, let pieces = flow(items, in: area, tile: tile, scale: scale, minHeight: minHeight, measure: measure) { return pieces }
            if scale - shrinkStep < minTileScale - 0.0001 { break }
            scale -= shrinkStep
        }
        for kept in stride(from: items.count - 1, through: back.count, by: -1) {
            let left = items[kept...].flatMap(\.cards)
            let more = Item(label: l.plazaChipMore(left.count), cards: left, counts: false, rim: items[kept...].contains(where: \.rim), startsRun: true,
                            hidden: items[kept...].contains(where: \.hidden))
            if let pieces = flow(Array(items[..<kept]) + [more], in: area, tile: tile, scale: scale, minHeight: minHeight, measure: measure) { return pieces }
        }
        // No room even for "+n": it takes the whole area.
        return [PlazaChipPiece(label: l.plazaChipMore(cards.count), cards: runs.flatMap { $0 }, frame: area, counts: false, rim: false, hidden: shownHidden != nil)]
    }

    /// The items in at most `maxRows` rows of tiles `scale` times `tile`, each row centred, the rows centred in `area`; nil when they do not fit.
    private static func flow(_ items: [Item], in area: CGRect, tile: CGSize, scale: CGFloat, heightScale: CGFloat? = nil, maxRows: Int = PlazaChipHand.maxRows, minHeight: CGFloat = 0, measure: (String) -> CGFloat) -> [PlazaChipPiece]? {
        let h = min(max(tile.height * (heightScale ?? scale), minHeight), area.height)   // never taller than the room there is
        let inner = max(1, tile.width * scale * 0.08), between = max(2, tile.width * scale * 0.3), rowGap = max(1, h * 0.1)
        var rows: [[(item: Item, width: CGFloat)]] = [[]]
        var used: CGFloat = 0
        for item in items {
            let w = max(tile.width * scale, measure(item.label) + 4)
            guard w <= area.width else { return nil }
            let gap = rows[rows.count - 1].isEmpty ? 0 : (item.startsRun ? between : inner)
            if used + gap + w > area.width, !rows[rows.count - 1].isEmpty {
                rows.append([])
                used = 0
                rows[rows.count - 1].append((item, w))
                used = w
            } else {
                rows[rows.count - 1].append((item, w))
                used += gap + w
            }
        }
        guard rows.count <= maxRows else { return nil }
        let total = CGFloat(rows.count) * h + CGFloat(rows.count - 1) * rowGap
        guard total <= area.height else { return nil }
        var y = area.midY - total / 2, pieces: [PlazaChipPiece] = []
        for row in rows {
            let width = row.enumerated().reduce(CGFloat(0)) { $0 + $1.element.width + ($1.offset == 0 ? 0 : ($1.element.item.startsRun ? between : inner)) }
            var x = area.midX - width / 2
            for (k, entry) in row.enumerated() {
                if k > 0 { x += entry.item.startsRun ? between : inner }
                pieces.append(PlazaChipPiece(label: entry.item.label, cards: entry.item.cards, frame: CGRect(x: x, y: y, width: entry.width, height: h),
                                             counts: entry.item.counts, rim: entry.item.rim, hidden: entry.item.hidden, faceDown: entry.item.faceDown))
                x += entry.width
            }
            y += h + rowGap
        }
        return pieces
    }
}
