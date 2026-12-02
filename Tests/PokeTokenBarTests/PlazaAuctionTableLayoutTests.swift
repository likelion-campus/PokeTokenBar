import XCTest
@testable import PokeTokenBar

/// The number auction table's geometry, its hand of number cards and its taken pieces: pure values, no drawing.
@MainActor
final class PlazaAuctionTableLayoutTests: XCTestCase {
    private typealias Layout = PlazaAuctionTableLayout
    private let viewports = [CGSize(width: 600, height: 372), CGSize(width: 760, height: 480), CGSize(width: 960, height: 640)]

    private func engines() -> [(String, any PlazaTextEngine)] {
        [("real", PlatformPlaza.graphics.text), ("1.5x", PlazaBerryTablePanelTests.EnlargedGraphics(factor: 1.5).text)]
    }

    /// The corner the open field and a log of `lines` lines (0 to 3) take, as the controller computes it.
    private func openCorner(_ viewport: CGSize, scale: CGFloat, text: any PlazaTextEngine, lines: Int) -> CGRect? {
        var height: CGFloat = 0
        if lines > 0 {
            let log = PlazaChatLog()
            let now = Date(timeIntervalSince1970: 1_700_000_000)
            for i in 0..<lines { log.append(time: now, name: "나", text: "줄 \(i)", color: PlazaNameColor.palette[0]) }
            log.isReduced = true
            let panel = PlazaChatLogPanel(log: log)
            panel.scrollIndicator.isDisabled = true
            panel.inputHeight = PlazaChipTablePanelTests.barHeight(text)
            height = panel.size(in: viewport, scale: scale, text: text).height
        }
        return PlazaTableChat.corner(viewport: viewport, barHeight: PlazaChipTablePanelTests.barHeight(text), fieldOpen: true, logHeight: height)
    }

    /// How many log lines (3, 2, 1, 0) the table lets the open field show before its corner covers the middle.
    private func linesThatFit(_ viewport: CGSize, scale: CGFloat, text: any PlazaTextEngine) -> Int {
        let closed = Layout.make(viewport: viewport, seats: 2, scale: scale, text: text, corner: nil)
        return [3, 2, 1, 0].first { lines in openCorner(viewport, scale: scale, text: text, lines: lines).map(closed.cornerClearsCentre) ?? false } ?? -1
    }

    private func measure(_ text: any PlazaTextEngine, body: Bool) -> (String) -> CGFloat {
        { text.line($0, font: .plaza(body ? .body : .small)).width }
    }

    func testTheMockNumbersAtBothSizes() async {
        let text = PlatformPlaza.graphics.text
        let small = Layout.make(viewport: CGSize(width: 600, height: 372), seats: 4, scale: 2, text: text, corner: nil)
        XCTAssertEqual(small.felt.minX, 95.3, accuracy: 0.5); XCTAssertEqual(small.felt.minY, 59.5, accuracy: 0.5)
        XCTAssertEqual(small.felt.width, 409.5, accuracy: 0.5); XCTAssertEqual(small.felt.height, 204.6, accuracy: 0.5)
        XCTAssertEqual(small.card.minX, 269.6, accuracy: 0.5); XCTAssertEqual(small.card.minY, 122.6, accuracy: 0.5)
        XCTAssertEqual(small.card.width, 60.7, accuracy: 0.5); XCTAssertEqual(small.card.height, 82.1, accuracy: 0.5)
        XCTAssertEqual(small.hand.minX, 130.4, accuracy: 0.5); XCTAssertEqual(small.hand.maxX, 579.7, accuracy: 0.5)
        let large = Layout.make(viewport: CGSize(width: 960, height: 640), seats: 4, scale: 2, text: text, corner: nil)
        XCTAssertEqual(large.felt.minX, 149.8, accuracy: 0.5); XCTAssertEqual(large.felt.minY, 116, accuracy: 0.5)
        XCTAssertEqual(large.felt.width, 660.5, accuracy: 0.5); XCTAssertEqual(large.felt.height, 330, accuracy: 0.5)
        XCTAssertEqual(large.card.minX, 431, accuracy: 0.5); XCTAssertEqual(large.card.minY, 217.8, accuracy: 0.5)
        XCTAssertEqual(large.card.width, 97.9, accuracy: 0.5); XCTAssertEqual(large.card.height, 132.5, accuracy: 0.5)
        XCTAssertEqual(large.hand.minX, 206.4, accuracy: 0.5); XCTAssertEqual(large.hand.maxX, 931.2, accuracy: 0.5)
        XCTAssertEqual(large.seats[1].box.width, 249.6, accuracy: 0.5); XCTAssertEqual(large.seats[1].box.height, 165.1, accuracy: 0.5)
        XCTAssertEqual(large.seatShrink, 1, "nothing shrinks at 960x640 with four seats")
    }

    func testSixSeatsStayLegibleAndApartAtEverySize() async {
        for viewport in viewports {
            for scale: CGFloat in [1, 2] {
                for (name, text) in engines() {
                    let fit = linesThatFit(viewport, scale: scale, text: text)
                    XCTAssertGreaterThanOrEqual(fit, 0, "\(Int(viewport.width)) @\(scale) \(name): the bar alone covers the middle")
                    let corners: [(String, CGRect?)] = [("closed", nil), ("open", openCorner(viewport, scale: scale, text: text, lines: 0)),
                                                        ("open+log", openCorner(viewport, scale: scale, text: text, lines: max(0, fit)))]
                    for (state, corner) in corners {
                        for n in 2...6 {
                            let tag = "\(Int(viewport.width))x\(Int(viewport.height)) @\(scale) \(name) \(state) n=\(n)"
                            let layout = Layout.make(viewport: viewport, seats: n, scale: scale, text: text, corner: corner)
                            XCTAssertEqual(layout.seats.count, n, tag)
                            // Real text holds every limit everywhere (checked on Mac and on Windows CI). 1.5x text is a stress proxy: it is held to every
                            // limit only from 960x640; at the smaller windows it must only keep text whole (no cut label).
                            // Every taken piece lies inside its seat's taken area (mine included), whole rows and shortened ones, at every size and text.
                            let small = measure(text, body: false)
                            for s in layout.seats {
                                for list in [[10, -5, 8, 4, 1, -3, 7], [10, -3, 8], [-3]] {
                                    for p in Layout.pieces(list, in: s.taken, measure: small) {
                                        XCTAssertTrue(PlazaTestGeometry.inside(p.frame, s.taken), "\(tag): piece \(p.label) \(p.frame) leaves \(s.taken)")
                                    }
                                }
                            }
                            let wholeTextOnly = name == "1.5x" && viewport.width < 960
                            if wholeTextOnly {
                                let body = measure(text, body: true), lineS = PlazaTableText(text).lineS
                                for s in layout.seats {
                                    XCTAssertGreaterThanOrEqual(s.name.height + 0.01, lineS, "\(tag): a name row is cut")
                                    XCTAssertGreaterThanOrEqual(s.status.height + 0.01, lineS, "\(tag): a status row is cut")
                                }
                                for f in Layout.handCards(Array(1...15), selected: 8, in: layout.hand, rows: layout.handRows, card: layout.handCard,
                                                          selectedCard: layout.selectedCard) {
                                    XCTAssertGreaterThanOrEqual(f.frame.width + 0.01, body("\(f.card)"), "\(tag): card \(f.card) is cut")
                                }
                            } else {
                                for limit in Layout.Limit.allCases where !layout.isClear(in: viewport, limits: [limit]) { XCTFail("\(tag): \(limit) fails: \(describe(layout))") }
                                XCTAssertTrue(layout.isClear(in: viewport, limits: Set(Layout.Limit.allCases)), tag)
                            }
                            XCTAssertGreaterThanOrEqual(layout.cell.width, measure(text, body: false)("15") + 2 - 0.01, tag)
                            XCTAssertGreaterThanOrEqual(layout.cell.height, PlazaTableText(text).lineS + 4 - 0.01, tag)
                            if !wholeTextOnly { XCTAssertGreaterThanOrEqual(layout.handCard.width, measure(text, body: true)("15") + 4 - 0.01, tag) }
                            XCTAssertLessThanOrEqual(layout.handRows, corner == nil ? 2 : 3, tag)
                            XCTAssertTrue(PlazaTestGeometry.inside(layout.guide, layout.result) && PlazaTestGeometry.inside(layout.card, layout.result), tag)
                            if viewport.width == 960, name == "real", state == "closed", n <= 4 { XCTAssertEqual(layout.seats[1].stripRows, 1, tag) }
                            // Every card at its legible width, whichever is selected, apart from the others and inside the room.
                            for selected in 1...15 where !wholeTextOnly {
                                let frames = Layout.handCards(Array(1...15), selected: selected, in: layout.hand, rows: layout.handRows, card: layout.handCard,
                                                              selectedCard: layout.selectedCard)
                                XCTAssertEqual(frames.map(\.card), Array(1...15), tag)
                                for (k, f) in frames.enumerated() {
                                    XCTAssertTrue(PlazaTestGeometry.inside(f.frame, layout.hand), "\(tag): card \(f.card) leaves the hand")
                                    for g in frames[(k + 1)...] { XCTAssertFalse(PlazaTestGeometry.overlaps(f.frame, g.frame), "\(tag): cards \(f.card) and \(g.card) overlap") }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func describe(_ l: Layout) -> String {
        "cell \(l.cell) handCard \(l.handCard) rows \(l.handRows) strips \(l.seats.map(\.stripRows)) box \(l.seats.dropFirst().first?.box.size ?? .zero) seatShrink \(l.seatShrink) handShrink \(l.handShrink)"
    }

    func testTheHandMovesRightOfTheOpenCorner() async {
        let viewport = CGSize(width: 600, height: 372), text = PlatformPlaza.graphics.text
        let closed = Layout.make(viewport: viewport, seats: 4, scale: 1, text: text, corner: nil)
        let corner = openCorner(viewport, scale: 1, text: text, lines: 1)!
        let open = Layout.make(viewport: viewport, seats: 4, scale: 1, text: text, corner: corner)
        XCTAssertFalse(PlazaTestGeometry.overlaps(open.hand, corner))
        XCTAssertGreaterThanOrEqual(open.hand.minX, corner.maxX, "right of the corner")
        XCTAssertEqual(open.hand.maxX, closed.hand.maxX, accuracy: 0.01, "the same right edge")
        XCTAssertEqual(open.hand.maxY, closed.hand.maxY, accuracy: 0.01, "bottom-aligned")
        XCTAssertLessThanOrEqual(open.handRows, 3)
        XCTAssertGreaterThan(open.handRows, closed.handRows, "the narrower room takes a second row")
        for r in [open.card, open.carry, open.deck, open.bar, open.guide] { XCTAssertFalse(PlazaTestGeometry.overlaps(open.hand, r), "the hand covers \(r)") }
        let frames = Layout.handCards(Array(1...15), selected: 8, in: open.hand, rows: open.handRows, card: open.handCard, selectedCard: open.selectedCard)
        XCTAssertEqual(frames.count, 15)
        let least = measure(text, body: true)("15") + 4
        for f in frames { XCTAssertGreaterThanOrEqual(f.frame.width, least - 0.01, "card \(f.card) is legible") }
    }

    /// The badge limit holds nowhere in the layouts above (nothing of mine lies under the badge), so it is exercised on moved parts: it sees my hand,
    /// name, score and taken row, ignores my sprite, and is silent while the field is open.
    func testTheBadgeKeepsClearOfMyHandNameScoreAndTakenRow() async {
        let viewport = CGSize(width: 600, height: 372)
        let layout = Layout.make(viewport: viewport, seats: 4, scale: 1, text: PlatformPlaza.graphics.text, corner: nil)
        func clear(_ l: Layout) -> Bool { l.isClear(in: viewport, limits: [.badge]) }
        XCTAssertTrue(clear(layout))
        var sprite = layout; sprite.seats[0].sprite = layout.badge
        XCTAssertTrue(clear(sprite), "my sprite's lower part may lie under the badge")
        var hand = layout; hand.hand = layout.badge
        var name = layout; name.seats[0].name = layout.badge
        var score = layout; score.seats[0].strip = layout.badge
        var taken = layout; taken.seats[0].taken = layout.badge
        var centre = layout; centre.guide = layout.badge
        for (what, l) in [("hand", hand), ("name", name), ("score", score), ("taken", taken), ("guide", centre)] { XCTAssertFalse(clear(l), "the badge covers my \(what)") }
        var open = hand; open.corner = layout.badge
        XCTAssertTrue(clear(open), "while the field is open there is no badge")
    }

    /// The taken limit is vacuous on the built layouts (they all hold it), so it is exercised on a narrowed taken row.
    func testATakenRowTooNarrowForTheShortenedRowBreaksTheLimit() async {
        let viewport = CGSize(width: 960, height: 640)
        let layout = Layout.make(viewport: viewport, seats: 4, scale: 1, text: PlatformPlaza.graphics.text, corner: nil)
        XCTAssertTrue(layout.isClear(in: viewport, limits: [.takenLegible]))
        for i in layout.seats.indices {
            var narrow = layout
            narrow.seats[i].taken.size.width = layout.takenNeed - 1
            XCTAssertFalse(narrow.isClear(in: viewport, limits: [.takenLegible]), "seat \(i)")
        }
    }

    func testOneCardIsAlwaysItsOwnLabelAndNeverACountOfZero() async {
        let measureText: (String) -> CGFloat = { CGFloat($0.count) * 6 }
        let room = CGRect(x: 0, y: 0, width: 20, height: 12)   // holds one label only
        XCTAssertEqual(Layout.pieces([-3], in: room, measure: measureText).map(\.label), ["-3"])
        XCTAssertEqual(Layout.pieces([10], in: CGRect(x: 0, y: 0, width: 5, height: 12), measure: measureText).map(\.label), ["+10"])
        // Too little room for two: still the first and the count, never a count alone or one of zero.
        XCTAssertEqual(Layout.pieces([8, -3], in: room, measure: measureText).map(\.label), ["+8", "외 1장"])
    }

    func testTakenPiecesShortenToTheFirstAndACount() async {
        let measureText: (String) -> CGFloat = { CGFloat($0.count) * 6 }
        let area = { (w: CGFloat) in CGRect(x: 10, y: 20, width: w, height: 12) }
        let two = Layout.pieces([8, -3, 10, 4, 1], in: area(62), measure: measureText)
        XCTAssertEqual(two.map(\.label), ["+8", L(.ko).plazaAuctionTakenMore(4)])
        XCTAssertEqual(two.map(\.label), ["+8", "외 4장"])
        let wide = Layout.pieces([8, -3, 10, 4, 1], in: area(400), measure: measureText)
        XCTAssertEqual(wide.map(\.label), ["+8", "-3", "+10", "+4", "+1"])
        for p in two + wide {
            XCTAssertFalse(p.label.contains("\u{2212}"), "the ASCII hyphen only")
            XCTAssertTrue(PlazaTestGeometry.inside(p.frame, area(400)))
        }
        for (k, p) in wide.enumerated() { for q in wide[(k + 1)...] { XCTAssertFalse(PlazaTestGeometry.overlaps(p.frame, q.frame)) } }
        XCTAssertTrue(Layout.pieces([], in: area(62), measure: measureText).isEmpty)
        XCTAssertEqual(PlazaAuction.label(-3), "-3"); XCTAssertEqual(PlazaAuction.label(8), "+8")
    }

    func testTheSelectionStartsInTheMiddleAndFollowsTheNearestCard() async {
        XCTAssertEqual(PlazaAuction.selection(previous: nil, hand: Array(1...15)), 8)
        XCTAssertEqual(PlazaAuction.selection(previous: nil, hand: Array(1...12)), 6)
        XCTAssertEqual(PlazaAuction.selection(previous: 14, hand: [4, 5, 13, 15]), 13)
        XCTAssertEqual(PlazaAuction.selection(previous: 9, hand: [4, 5, 13, 15]), 5, "a tie goes to the lower")
        XCTAssertEqual(PlazaAuction.selection(previous: 5, hand: [4, 5, 13, 15]), 5)
        XCTAssertNil(PlazaAuction.selection(previous: 5, hand: []))
        XCTAssertEqual(PlazaAuction.moved(15, by: 1, hand: Array(1...15)), 15)
        XCTAssertEqual(PlazaAuction.moved(5, by: -1, hand: [4, 5, 13]), 4)
        XCTAssertEqual(PlazaAuction.moved(4, by: -1, hand: [4, 5, 13]), 4, "no wrap")
        XCTAssertEqual(PlazaAuction.moved(5, by: 1, hand: [4, 5, 13]), 13)
    }
}
