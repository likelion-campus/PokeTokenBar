import Foundation

/// Where everything on the number auction table goes, in window points with the origin top-left: the felt, the middle (the point card, the
/// cards carried over, the deck, the 15-segment bar and a two-row guide), up to five other seats (sprite, name, status, a strip of the number
/// cells 1...15 and the point cards taken), my block and my hand of number cards. The numbers are layout ① of the approved mock, in `u`
/// of `PlazaTableStage` (x in `u`, y in percent of the stage's height). Seat `i` of `n` sits at angle `a = π/2 + 2πi/n` as at the chip table.
///
/// Legibility comes first (#393): a cell is never smaller than its number plus 2 wide and its line plus 4 tall in the small font, a hand
/// card never narrower than its number plus 4 in the body font. What gives way, in this order and only as far as the limits need: a strip
/// folds (1, 2, then 3 rows, whatever the box's width allows), the hand cards shrink (`handShrink`), the sprites shrink to a line plus 2, the
/// seat boxes shrink away from the middle in steps of 2 % (`seatShrink`).
///
/// While the chat field is open (`corner`) the hand flows into the room right of the corner, bottom-aligned, in up to three rows (a third only when two cannot keep the cards at their legible width; closed, up to two). The corner may
/// cover my block and other seats, never the middle (`cornerClearsCentre`). The closed field's badge keeps clear of my hand, name, score and
/// taken row; it may cover my sprite's lower part.
///
/// Seat 0 is my block. Its `sprite` is 8.75u, `name`, `strip` (my score line, `stripRows` 0) and `taken` lie right of it, and `status` (where
/// my played card lies) is above the sprite; `box` holds all of them.
struct PlazaAuctionTableLayout: Equatable {
    struct Seat: Equatable {
        /// What the seat's parts lie in (seat 0: my block).
        var box: CGRect
        var sprite: CGRect
        var name: CGRect
        /// The face-down card or "picking" text; for seat 0 where my played card lies.
        var status: CGRect
        /// The cell strip (1...15 in `stripRows` rows); for seat 0 the score line.
        var strip: CGRect
        var stripRows: Int
        /// The gap between two cells: the mock's 0.1u, less when that is what lets the strip stay in fewer rows (never under a quarter point).
        var stripGap: CGFloat
        /// Where the point cards taken lie, in one row (`PlazaAuctionTableLayout.pieces`).
        var taken: CGRect
        /// Two players only: where "3 of these are out" lies, under the strip (zero otherwise).
        var note: CGRect = .zero
    }

    var stage: PlazaTableStage
    var felt: CGRect
    /// The pot's point card, the room right of it for the carried cards' note, the deck, its count under it, the bar and the two guide rows.
    /// The one line "점수 카드 -5~+10" above the pot's card, over the peek of the carried cards (the same place carried or not).
    var range: CGRect
    var card: CGRect, carry: CGRect, deck: CGRect, deckCount: CGRect, bar: CGRect, guide: CGRect, guideEvent: CGRect, guideLine: CGRect
    /// The result plate: it covers deck, card, carry, bar and guide.
    var result: CGRect
    /// By seat: 0 is me at the bottom, then clockwise.
    var seats: [Seat]
    /// The room my hand's cards lie in (the headroom of a raised card included), its rows, a card, the selected card (raised only in one row) and a strip cell.
    var hand: CGRect
    var handRows: Int
    var handCard: CGSize, selectedCard: CGSize
    var cell: CGSize
    /// The chat badge (closed field) and the corner the input bar and log take (nil: the field is closed).
    var badge: CGRect
    var corner: CGRect?
    /// The hand cards' factor and the seat boxes' factor: 1 when nothing needed to shrink.
    var handShrink: CGFloat, seatShrink: CGFloat
    /// The least a cell and a hand card may be (what `.cellLegible` and `.handLegible` hold them to).
    var minCell: CGSize, minHandCard: CGSize
    /// The least width a `taken` area needs to hold the widest shortened row: the piece "+10", then the count piece for fourteen more.
    var takenNeed: CGFloat
    /// The selected card is a wide card with its number beside its name (the stacked face does not fit its height).
    var selectedSide = false

    static let shrinkStep: CGFloat = 0.02
    static let minimumHandShrink: CGFloat = 0.6, minimumSeatShrink: CGFloat = 0.4
    /// The least gap two shapes keep, in points (so rounding to device pixels never makes them touch).
    static let clearance: CGFloat = 0.2
    /// Sizes in `u` from the mock (stage 960 by 600, u = 9.6 px).
    static let seatSize = CGSize(width: 26, height: 17.2), spriteSide: CGFloat = 7.5, downSize = CGSize(width: 2.7, height: 3.75)
    static let cellSize = CGSize(width: 1.46, height: 1.77), cellGap: CGFloat = 0.1, pieceSize = CGSize(width: 2.7, height: 2.1), pieceGap: CGFloat = 0.3
    static let cardSize = CGSize(width: 10.2, height: 13.8), deckSize = CGSize(width: 5.4, height: 7.5)
    static let segmentSize = CGSize(width: 1.5, height: 1.3), segmentGap: CGFloat = 0.3, secondsGap: CGFloat = 0.6
    static let guideWidth: CGFloat = 42, guidePad: CGFloat = 3, guideRowGap: CGFloat = 1
    static let handCardSize = CGSize(width: 5.2, height: 7.3), selectedSize = CGSize(width: 7.5, height: 10.4), handGap: CGFloat = 0.6, handRaise: CGFloat = 1.7
    static let mineOrigin = CGPoint(x: 2.9, y: 78.3), mineWidth: CGFloat = 18.6, mineSprite: CGFloat = 8.75

    enum Limit: CaseIterable { case seatSeat, seatWindow, seatCentre, seatHand, handCentre, cellLegible, handLegible, takenLegible, badge, cornerHand, cornerCentre }

    /// The sizes text decides.
    private struct Metrics {
        var lineS: CGFloat, lineB: CGFloat, rangeW: CGFloat, number15S: CGFloat, number15B: CGFloat, plus10: CGFloat, more14: CGFloat
        /// The widest "남은 N장" the deck's count can say (0 to 15 left), and how many rows the two-player note takes in a width (spaces only).
        var deckLeft: CGFloat, noteWidth: CGFloat, noteRows: (CGFloat) -> Int, scoreRows: (CGFloat) -> Int
        @MainActor init(_ text: any PlazaTextEngine) {
            let t = PlazaTableText(text)
            lineS = t.lineS
            lineB = t.lineB
            rangeW = t.line(L(.ko).plazaAuctionRange(), t.small).width
            number15S = t.line("15", t.small).width
            number15B = t.line("15", t.body).width
            plus10 = t.line(PlazaAuction.label(10), t.small).width
            more14 = t.line(L(.ko).plazaAuctionTakenMore(14), t.small).width
            deckLeft = (0...PlazaAuction.highestCard).map { t.line(L(.ko).plazaAuctionDeckLeft($0), t.small).width }.max() ?? 0
            let note = L(.ko).plazaAuctionRemovedNote
            noteWidth = t.line(note, t.small).width
            noteRows = { max(1, t.words(note, width: $0).count) }
            // My score: the widest it can read (all minus cards, -15; all plus cards, 55) in the rows a width gives it.
            scoreRows = { width in [-15, 55].map { max(1, t.words(L(.ko).plazaAuctionMyScore($0), width: width).count) }.max() ?? 1 }
        }
    }

    /// The layout for `n` seats. `corner` is what the open chat field and log take (`PlazaTableChat.corner`; nil while the field is closed).
    @MainActor static func make(viewport: CGSize, seats n: Int, scale: CGFloat, text: any PlazaTextEngine, corner: CGRect?,
                                  selectedName: CGFloat = 0) -> PlazaAuctionTableLayout {
        let m = Metrics(text)
        let badge = PlazaTableChat.badge(viewport: viewport)
        func build(_ hand: CGFloat, _ small: Bool, _ seat: CGFloat) -> PlazaAuctionTableLayout {
            Self.build(viewport: viewport, seats: n, scale: scale, metrics: m, badge: badge, corner: corner, hand: hand, smallSprite: small, seat: seat, selectedName: selectedName)
        }
        // 1. The hand cards, against the middle.
        var hand: CGFloat = 1
        var layout = build(hand, false, 1)
        while !layout.check([.handCentre, .handLegible], in: viewport) && hand - shrinkStep >= minimumHandShrink - 0.0001 {
            hand -= shrinkStep
            layout = build(hand, false, 1)
        }
        // 2. The sprites, then 3. the seat boxes: at each size of the boxes the full sprite first, then the shrunk one; the first that holds every seat
        // limit, else the one with the fewest broken.
        let seatLimits: Set<Limit> = [.seatSeat, .seatWindow, .seatCentre, .seatHand, .cellLegible, .takenLegible, .badge]
        var best = layout, bestBroken = Int.max, f: CGFloat = 1
        while true {
            for small in [false, true] {
                let candidate = build(hand, small, f), broken = candidate.broken(seatLimits, in: viewport)
                if broken < bestBroken { best = candidate; bestBroken = broken }
            }
            if bestBroken == 0 || f - shrinkStep < minimumSeatShrink - 0.0001 { break }
            f -= shrinkStep
        }
        return best
    }

    private static func build(viewport: CGSize, seats n: Int, scale: CGFloat, metrics m: Metrics, badge: CGRect, corner: CGRect?,
                              hand hf: CGFloat, smallSprite: Bool, seat fs: CGFloat, selectedName: CGFloat) -> PlazaAuctionTableLayout {
        let stage = PlazaTableStage(viewport: viewport)
        let u = stage.unit, stageH = stage.height
        func snap(_ v: CGFloat) -> CGFloat { (v * scale).rounded() / scale }
        func rect(_ r: CGRect) -> CGRect { CGRect(x: snap(r.minX), y: snap(r.minY), width: snap(r.width), height: snap(r.height)) }
        func size(_ s: CGSize, _ k: CGFloat = 1) -> CGSize { CGSize(width: snap(s.width * u * k), height: snap(s.height * u * k)) }
        // The air between a seat's parts: the parts carry their own padding, so half a point is enough.
        let gap = max(0.5, 0.05 * u)

        // The middle.
        let cs = size(cardSize)
        let card = rect(CGRect(x: stage.x(50) - cs.width / 2, y: stage.y(44) - cs.height / 2, width: cs.width, height: cs.height))
        let carry = rect(CGRect(x: card.maxX + 1.4 * u, y: card.midY - (m.lineS + 1), width: 13 * u, height: 2 * m.lineS + 2))
        // Centred over the card, above the two cards that may peek out behind it (`PlazaAuctionTablePanel.drawPot` steps 0.9u each).
        let rangeW = ceil((m.rangeW + 2) * scale) / scale
        let range = rect(CGRect(x: card.midX - rangeW / 2, y: card.minY - 2 * 0.9 * u - m.lineS - 2, width: rangeW, height: m.lineS))
        let ds = size(deckSize)
        let deck = rect(CGRect(x: card.minX - 2.3 * u - ds.width, y: card.midY - ds.height / 2, width: ds.width, height: ds.height))
        // The count is as wide as its whole text needs ("남은 10장"), never cut.
        let countW = max(deck.width, snap(7.4 * u), ceil((m.deckLeft + 2) * scale) / scale)
        let deckCount = rect(CGRect(x: deck.midX - countW / 2, y: deck.maxY + 0.3 * u, width: countW, height: m.lineS))
        let segments = CGFloat(PlazaTableBar.segments) * segmentSize.width + CGFloat(PlazaTableBar.segments - 1) * segmentGap
        let seconds = max(2.4 * u, m.number15S + 2)
        let bar = rect(CGRect(x: card.midX - segments * u / 2, y: card.maxY + 0.8 * u, width: segments * u + secondsGap * u + seconds,
                              height: max(segmentSize.height * u, m.lineS)))
        let guideH = 2 * guidePad + 3 * m.lineS + guideRowGap
        let guide = rect(CGRect(x: card.midX - guideWidth * u / 2, y: bar.maxY + 0.4 * u, width: guideWidth * u, height: guideH))
        let guideEvent = CGRect(x: guide.minX + guidePad, y: guide.minY + guidePad, width: guide.width - 2 * guidePad, height: 2 * m.lineS)
        let guideLine = CGRect(x: guideEvent.minX, y: guideEvent.maxY + guideRowGap, width: guideEvent.width, height: m.lineS)
        let result = rect(deck.union(deckCount).union(card).union(carry).union(bar).union(guide).insetBy(dx: -u, dy: -u))

        // Cells: the mock's size, never below the legible one.
        // Not snapped: the legible width is the least, and rounding it up would fold a strip the box still holds in one row.
        let minCell = CGSize(width: m.number15S + 2, height: m.lineS + 4)
        let cell = CGSize(width: max(cellSize.width * u * fs, minCell.width), height: max(cellSize.height * u * fs, minCell.height))
        let fullGap = Self.cellGap * u, leastGap: CGFloat = 0.25
        func columns(_ rows: Int) -> CGFloat { CGFloat((PlazaAuction.highestCard + rows - 1) / rows) }
        /// The gap a strip of `rows` rows has in `width`, or nil when its cells do not fit.
        func fitGap(_ rows: Int, in width: CGFloat) -> CGFloat? {
            let c = columns(rows)
            guard c * cell.width + (c - 1) * leastGap <= width + 0.01 else { return nil }
            return c > 1 ? min(fullGap, (width - c * cell.width) / (c - 1)) : fullGap
        }
        let pieceH = max(snap(pieceSize.height * u * fs), snap(m.lineS + 2))
        let takenNeed = pieceWidth(m.plus10, height: pieceH) + pieceSpacing(pieceH) + pieceWidth(m.more14, height: pieceH)
        let down = max(snap(downSize.height * u * fs), snap(m.lineS + 2))

        // The other seats: a box that shrinks away from the middle, its parts top to bottom.
        func seat(_ i: Int) -> Seat {
            let a = PlazaTableStage.angle(seat: i, of: n)
            var box = PlazaTableGeometry.seatBox(centre: CGPoint(x: stage.x(50 + 35.1 * cos(a)), y: stage.y(40 + 26.3 * sin(a))), size: size(seatSize),
                                                 middle: CGPoint(x: stage.x(50), y: stage.y(40)), viewport: viewport, shrink: fs, snap: rect)
            // The lone opponent's box is as wide as its note's one line needs (the seat stands alone at the top, with room on both sides).
            if n == 2, box.width < m.noteWidth + 2 {
                let w = min(viewport.width, ceil((m.noteWidth + 2) * scale) / scale)
                box = CGRect(x: min(max(0, box.midX - w / 2), viewport.width - w), y: box.minY, width: w, height: box.height)
            }
            let side = smallSprite ? snap(m.lineS + 2) : max(snap(spriteSide * u * fs), snap(m.lineS + 2))
            let y = box.minY
            // A shrunk sprite is a line tall and the name stands beside it; a full one stands over the name.
            let sprite = rect(CGRect(x: smallSprite ? box.minX : box.midX - side / 2, y: y, width: side, height: side))
            let name = smallSprite ? CGRect(x: sprite.maxX + gap, y: y, width: max(0, box.maxX - sprite.maxX - gap), height: side)
                                   : CGRect(x: box.minX, y: sprite.maxY + gap, width: box.width, height: m.lineS)
            let rows = (1...3).first { fitGap($0, in: box.width) != nil } ?? 3
            let stripGap = fitGap(rows, in: box.width) ?? leastGap
            let stripW = columns(rows) * cell.width + (columns(rows) - 1) * stripGap
            let stripH = CGFloat(rows) * cell.height + CGFloat(rows - 1) * stripGap
            // The face-down card gives way to what the strip and the taken row need, down to a line plus 2.
            let head = max(sprite.maxY, name.maxY)
            let noteRows = n == 2 ? CGFloat(m.noteRows(box.width)) : 0
            let noteH = n == 2 ? noteRows * m.lineS + gap : 0
            let room = box.maxY - head - 3 * gap - stripH - pieceH - noteH
            let status = CGRect(x: box.minX, y: head + gap, width: box.width, height: min(down, max(snap(m.lineS + 2), room)))
            let strip = CGRect(x: box.midX - stripW / 2, y: status.maxY + gap, width: stripW, height: stripH)
            let note = n == 2 ? CGRect(x: box.minX, y: strip.maxY + gap, width: box.width, height: noteRows * m.lineS) : CGRect.zero
            return Seat(box: box, sprite: sprite, name: name, status: status, strip: strip, stripRows: rows, stripGap: stripGap,
                        taken: CGRect(x: box.minX, y: (n == 2 ? note.maxY : strip.maxY) + gap, width: box.width, height: pieceH), note: note)
        }

        // My block: the sprite, and right of it the name, the score and the taken row; the played card above.
        let top = snap(stage.y(mineOrigin.y)), left = snap(stage.x(mineOrigin.x))
        let right = floor((stage.x(mineOrigin.x + mineWidth) - max(1, 1 / scale)) * scale) / scale
        let mySprite = rect(CGRect(x: left, y: top, width: mineSprite * u, height: mineSprite * u))
        let colX = mySprite.maxX + snap(0.5 * u), colW = max(0, right - colX)
        let myName = rect(CGRect(x: colX, y: top, width: colW, height: m.lineB))
        let myScore = rect(CGRect(x: colX, y: myName.maxY + gap, width: colW, height: CGFloat(m.scoreRows(colW)) * m.lineS))
        // My taken row has its own line above the sprite (the column right of the sprite is too narrow for "+10" and the count piece), the
        // played card's place above it; the badge, below, never reaches it.
        let myTaken = rect(CGRect(x: left, y: top - gap - pieceH, width: right - left, height: pieceH))
        let myStatus = rect(CGRect(x: left, y: myTaken.minY - gap - down, width: mySprite.width, height: down))
        let myBox = CGRect(x: left, y: myStatus.minY, width: right - left, height: max(mySprite.maxY, myScore.maxY) - myStatus.minY)
        let mine = Seat(box: myBox, sprite: mySprite, name: myName, status: myStatus, strip: myScore, stripRows: 0, stripGap: 0, taken: myTaken)

        // My hand: the least rows (1, then 2) that hold fifteen cards at the legible width; the cards narrow from the mock's width to fit.
        let minCard = CGSize(width: snap(m.number15B + 4), height: snap(m.lineB + 4))
        let cardH = snap(handCardSize.height * u * hf), selH = snap(selectedSize.height * u * hf), raise = snap(handRaise * u * hf)
        // The selected card is as wide as its picture's whole name needs (its band, a border and a point each side).
        var selW = max(snap(selectedSize.width * u), ceil((selectedName + 2 * max(1, (selectedName * 0.04).rounded()) + 4) * scale) / scale)
        let handLeft = max(stage.x(21.5), corner.map { $0.maxX + 2 } ?? 0), handRight = stage.x(97), bottom = stage.y(93)
        var rows = 1, w = snap(handCardSize.width * u)
        func place(selected selW: CGFloat, extraRow: Bool = false) {
            for r in 1...((corner == nil ? 2 : 3) + (extraRow ? 1 : 0)) {
                let perRow = CGFloat((PlazaAuction.highestCard + r - 1) / r)
                let fit = (handRight - handLeft - selW) / ((perRow - 1) * (1 + handGap / handCardSize.width))
                rows = r
                w = min(snap(handCardSize.width * u), floor(fit * scale) / scale)
                if w >= minCard.width { break }
            }
        }
        place(selected: selW)
        // The selected card never loses its number or its whole name: where its height cannot hold the number over the name (a hand of rows, or a
        // small window), it is a wide card with the number beside the name (its picture drops).
        let stackedNeed = m.lineB + (selectedName > 0 ? m.lineS + 2 : 4) + 12
        let side = (rows == 1 ? selH : cardH) + 0.01 < stackedNeed
        if side {
            selW = max(selW, ceil((m.number15S + max(selectedName, 0) + 2 * max(1, (selW * 0.04).rounded()) + 10) * scale) / scale)
            // The wide selected card may cost the others their width: then the hand takes one row more rather than a card that cannot show its number.
            place(selected: selW, extraRow: true)
        }
        let rowGap = snap(0.4 * u)
        let selected = rows == 1 ? CGSize(width: selW, height: selH) : CGSize(width: selW, height: cardH)
        let handHeight = rows == 1 ? selH + raise : CGFloat(rows) * cardH + CGFloat(rows - 1) * rowGap
        let hand = CGRect(x: handLeft, y: bottom - handHeight, width: max(0, handRight - handLeft), height: handHeight)

        return PlazaAuctionTableLayout(
            stage: stage, felt: rect(CGRect(x: stage.x(15.6), y: stage.y(16), width: 68.8 * u, height: 0.55 * stageH)),
            range: range, card: card, carry: carry, deck: deck, deckCount: deckCount, bar: bar, guide: guide, guideEvent: guideEvent, guideLine: guideLine, result: result,
            seats: [mine] + (1..<max(1, n)).map(seat), hand: hand, handRows: rows, handCard: CGSize(width: w, height: cardH), selectedCard: selected, cell: cell,
            badge: badge, corner: corner, handShrink: hf, seatShrink: fs, minCell: minCell, minHandCard: CGSize(width: minCard.width, height: 0), takenNeed: takenNeed, selectedSide: side)
    }

    // MARK: the hand and the taken pieces

    /// The gap between hand cards and between its rows, from the card's size.
    static func handGap(_ card: CGSize) -> CGFloat { card.width * handGap / handCardSize.width }

    /// The frames of the cards of `hand` (ascending, left to right) in `area`: bottom-aligned, `rows` rows of the least cards each, the first row on
    /// top. The selected card is `selectedCard` big; where it is taller than a card it is raised by the mock's share of the card's height.
    static func handCards(_ hand: [Int], selected: Int?, in area: CGRect, rows: Int, card: CGSize, selectedCard: CGSize) -> [(card: Int, frame: CGRect)] {
        guard !hand.isEmpty else { return [] }
        let perRow = (hand.count + max(1, rows) - 1) / max(1, rows), g = handGap(card)
        let raise = selectedCard.height > card.height + 0.01 ? card.height * handRaise / handCardSize.height : 0
        let rowGap = card.height * 0.4 / handCardSize.height
        var frames: [(card: Int, frame: CGRect)] = []
        for (k, value) in hand.enumerated() {
            let r = k / perRow, c = k % perRow, rowsBelow = (hand.count - 1) / perRow - r
            let bottom = area.maxY - CGFloat(rowsBelow) * (card.height + rowGap)
            var x = area.minX
            for j in 0..<c { x += (hand[r * perRow + j] == selected ? selectedCard.width : card.width) + g }
            let isSelected = value == selected
            let s = isSelected ? selectedCard : card
            frames.append((value, CGRect(x: x, y: bottom - s.height - (isSelected ? raise : 0), width: s.width, height: s.height)))
        }
        return frames
    }

    /// The taken point cards in order as pieces ("+8", "-3") in one row of `area`. What does not fit becomes one `plazaAuctionTakenMore` piece after
    /// the first ("+4 외 3장"). A single card is always its own label.
    static func pieces(_ taken: [Int], in area: CGRect, measure: (String) -> CGFloat) -> [(label: String, frame: CGRect)] {
        guard !taken.isEmpty else { return [] }
        let h = area.height
        func row(_ labels: [String]) -> [(label: String, frame: CGRect)] {
            var x = area.minX
            return labels.map { label in
                let w = pieceWidth(measure(label), height: h)
                defer { x += w + pieceSpacing(h) }
                return (label, CGRect(x: x, y: area.minY, width: w, height: h))
            }
        }
        let all = row(taken.map(PlazaAuction.label))
        if taken.count == 1 || all.last.map({ $0.frame.maxX <= area.maxX + 0.01 }) ?? true { return all }
        // The layout guarantees room for this (`takenLegible`); a room too small still gets the first label and the count, never less.
        return row([PlazaAuction.label(taken[0]), L(.ko).plazaAuctionTakenMore(taken.count - 1)])
    }

    /// A piece's width: the mock's shape at least, or its text plus 4.
    static func pieceWidth(_ text: CGFloat, height h: CGFloat) -> CGFloat { max(h * pieceSize.width / pieceSize.height, text + 4) }
    static func pieceSpacing(_ h: CGFloat) -> CGFloat { h * pieceGap / pieceSize.height }

    // MARK: limits

    private static func apart(_ a: CGRect, _ b: CGRect, gap: CGFloat = clearance) -> Bool {
        a.minX >= b.maxX + gap || b.minX >= a.maxX + gap || a.minY >= b.maxY + gap || b.minY >= a.maxY + gap
    }

    private static func within(_ inner: CGRect, _ outer: CGRect) -> Bool {
        inner.minX >= outer.minX - 0.01 && inner.minY >= outer.minY - 0.01 && inner.maxX <= outer.maxX + 0.01 && inner.maxY <= outer.maxY + 0.01
    }

    /// Whether `event` reads whole in the guide's event rows: as many rows as the box holds plus the follow-up line's row, none of them wider than the box
    /// (what `PlazaAuctionTablePanel` draws without "…").
    @MainActor func eventFits(_ event: String, text: PlazaTableText) -> Bool {
        let rows = max(1, Int((guideEvent.height / text.lineS).rounded(.down)))
        let pieces = text.words(event, width: guideEvent.width)
        return pieces.count <= rows + 1 && pieces.allSatisfy { text.line($0, text.small).width <= guideEvent.width + 0.01 }
    }

    /// Whether `line` reads whole in the guide's one follow-up row (what `PlazaAuctionTablePanel` draws without "…").
    @MainActor func lineFits(_ line: String, text: PlazaTableText) -> Bool { text.line(line, text.small).width <= guideLine.width + 0.01 }

    /// Whether a corner (the open field and its log) leaves the card, the carried cards, the bar and the guide alone: the player clicks them while typing.
    func cornerClearsCentre(_ corner: CGRect) -> Bool { [card, carry, bar, guide].allSatisfy { Self.apart(corner, $0) } }

    /// The card, the carried cards, the deck, the bar and the guide: what a bubble never covers.
    var centre: [[CGPoint]] { [range, card, carry, deck, bar, guide].map { PlazaTableGeometry.corners(of: $0) } }

    /// Whether the given limits hold. `seatSeat`: the seat boxes are apart. `seatWindow`: every box lies in the window and holds its parts.
    /// `seatCentre` / `seatHand`: every box is apart from the middle / from my hand. `handCentre`: my hand's room is apart from the middle.
    /// `cellLegible`: the cells are at least legible and every strip lies in its box. `handLegible`: fifteen cards, whichever is selected, lie in the
    /// hand's room at least legibly wide and apart from each other. `badge`: while the field is closed the badge is apart from my hand, name, score and
    /// taken row and from the middle. `cornerHand` / `cornerCentre`: while it is open the corner is apart from my hand / from the middle.
    func isClear(in viewport: CGSize, limits: Set<Limit>) -> Bool { broken(limits, in: viewport) == 0 }

    fileprivate func check(_ limits: Set<Limit>, in viewport: CGSize) -> Bool { broken(limits, in: viewport) == 0 }

    fileprivate func broken(_ limits: Set<Limit>, in viewport: CGSize) -> Int {
        let window = CGRect(origin: .zero, size: viewport), middle = [card, carry, deck, deckCount, bar, guide]
        return limits.filter { holds($0, window: window, middle: middle) == false }.count
    }

    private func holds(_ limit: Limit, window: CGRect, middle: [CGRect]) -> Bool {
        switch limit {
        case .seatSeat:
            for i in seats.indices { for j in seats.indices where j > i && !Self.apart(seats[i].box, seats[j].box) { return false } }
        case .seatWindow:
            for s in seats {
                guard Self.within(s.box, window) else { return false }
                for part in [s.sprite, s.name, s.status, s.strip, s.taken] + (s.note == .zero ? [] : [s.note]) where !Self.within(part, s.box) { return false }
            }
        case .seatCentre:
            // A box is a container, not a plate: it may touch the middle's plates (its strip is narrower than it).
            for s in seats { for c in middle where !Self.apart(s.box, c, gap: 0) { return false } }
        case .seatHand:
            for s in seats where !Self.apart(s.box, hand) { return false }
        case .handCentre:
            for c in middle where !Self.apart(hand, c) { return false }
        case .cellLegible:
            guard cell.width + 0.01 >= minCell.width, cell.height + 0.01 >= minCell.height else { return false }
            for s in seats.dropFirst() {
                let cols = CGFloat((PlazaAuction.highestCard + s.stripRows - 1) / s.stripRows)
                guard Self.within(s.strip, s.box), s.strip.width + 0.01 >= cols * cell.width else { return false }
            }
        case .takenLegible:
            for s in seats where s.taken.width + 0.01 < takenNeed { return false }
        case .handLegible:
            guard handCard.width + 0.01 >= minHandCard.width, selectedCard.width + 0.01 >= minHandCard.width else { return false }
            for selected in PlazaAuction.lowestCard...PlazaAuction.highestCard {
                let frames = Self.handCards(Array(PlazaAuction.lowestCard...PlazaAuction.highestCard), selected: selected, in: hand, rows: handRows,
                                            card: handCard, selectedCard: selectedCard).map(\.frame)
                for (k, f) in frames.enumerated() {
                    guard Self.within(f, hand) else { return false }
                    for g in frames[(k + 1)...] where !Self.apart(f, g, gap: 0) { return false }
                }
            }
        case .badge:
            guard corner == nil, let me = seats.first else { return true }
            for r in [hand, me.name, me.strip, me.taken] + middle where !Self.apart(badge, r) { return false }
        case .cornerHand:
            if let corner, !Self.apart(corner, hand) { return false }
        case .cornerCentre:
            if let corner, !cornerClearsCentre(corner) { return false }
        }
        return true
    }
}
