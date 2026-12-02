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
        var broken: [String] = []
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
                            let failing = Layout.Limit.allCases.filter { !layout.isClear(in: viewport, limits: [$0]) }
                            if name == "1.5x" {
                                // Big text at the small windows overflows today: `knownOverflow` pins exactly where, until the owner decides what gives.
                                if !failing.isEmpty { broken.append("\(tag): \(failing.map { "\($0)" }.sorted().joined(separator: ","))") }
                            } else {
                                for limit in failing { XCTFail("\(tag): \(limit) fails: \(describe(layout))") }
                                XCTAssertTrue(layout.isClear(in: viewport, limits: Set(Layout.Limit.allCases)), tag)
                            }
                            XCTAssertGreaterThanOrEqual(layout.cell.width, measure(text, body: false)("15") + 2 - 0.01, tag)
                            XCTAssertGreaterThanOrEqual(layout.cell.height, PlazaTableText(text).lineS + 4 - 0.01, tag)
                            if !failing.contains(.handLegible) { XCTAssertGreaterThanOrEqual(layout.handCard.width, measure(text, body: true)("15") + 4 - 0.01, tag) }
                            XCTAssertLessThanOrEqual(layout.handRows, 2, tag)
                            XCTAssertTrue(PlazaTestGeometry.inside(layout.guide, layout.result) && PlazaTestGeometry.inside(layout.card, layout.result), tag)
                            if viewport.width == 960, name == "real", state == "closed", n <= 4 { XCTAssertEqual(layout.seats[1].stripRows, 1, tag) }
                            // Every card at its legible width, whichever is selected, apart from the others and inside the room.
                            for selected in 1...15 where !failing.contains(.handLegible) {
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
        XCTAssertEqual(broken.joined(separator: "\n"), knownOverflow, "the limits big text breaks today: if this changed, a layout change fixed (or broke) a case")
    }

    private func describe(_ l: Layout) -> String {
        "cell \(l.cell) handCard \(l.handCard) rows \(l.handRows) strips \(l.seats.map(\.stripRows)) box \(l.seats.dropFirst().first?.box.size ?? .zero) seatShrink \(l.seatShrink) handShrink \(l.handShrink)"
    }

    /// The cases of 1.5 times text that overflow a limit today (the real text holds every limit everywhere).
    private var knownOverflow: String {
        ["600x372 @1.0 1.5x closed n=2: cellLegible,seatWindow",
         "600x372 @1.0 1.5x closed n=3: cellLegible,seatWindow",
         "600x372 @1.0 1.5x closed n=4: cellLegible,seatWindow",
         "600x372 @1.0 1.5x closed n=5: cellLegible,seatWindow",
         "600x372 @1.0 1.5x closed n=6: cellLegible,seatWindow",
         "600x372 @1.0 1.5x open n=2: cellLegible,handLegible,seatWindow",
         "600x372 @1.0 1.5x open n=3: cellLegible,handLegible,seatWindow",
         "600x372 @1.0 1.5x open n=4: cellLegible,handLegible,seatWindow",
         "600x372 @1.0 1.5x open n=5: cellLegible,handLegible,seatWindow",
         "600x372 @1.0 1.5x open n=6: cellLegible,handLegible,seatWindow",
         "600x372 @1.0 1.5x open+log n=2: cellLegible,handLegible,seatWindow",
         "600x372 @1.0 1.5x open+log n=3: cellLegible,handLegible,seatWindow",
         "600x372 @1.0 1.5x open+log n=4: cellLegible,handLegible,seatWindow",
         "600x372 @1.0 1.5x open+log n=5: cellLegible,handLegible,seatWindow",
         "600x372 @1.0 1.5x open+log n=6: cellLegible,handLegible,seatWindow",
         "600x372 @2.0 1.5x closed n=2: cellLegible,seatWindow",
         "600x372 @2.0 1.5x closed n=3: cellLegible,seatWindow",
         "600x372 @2.0 1.5x closed n=4: cellLegible,seatWindow",
         "600x372 @2.0 1.5x closed n=5: cellLegible,seatWindow",
         "600x372 @2.0 1.5x closed n=6: cellLegible,seatWindow",
         "600x372 @2.0 1.5x open n=2: cellLegible,handLegible,seatWindow",
         "600x372 @2.0 1.5x open n=3: cellLegible,handLegible,seatWindow",
         "600x372 @2.0 1.5x open n=4: cellLegible,handLegible,seatWindow",
         "600x372 @2.0 1.5x open n=5: cellLegible,handLegible,seatWindow",
         "600x372 @2.0 1.5x open n=6: cellLegible,handLegible,seatWindow",
         "600x372 @2.0 1.5x open+log n=2: cellLegible,handLegible,seatWindow",
         "600x372 @2.0 1.5x open+log n=3: cellLegible,handLegible,seatWindow",
         "600x372 @2.0 1.5x open+log n=4: cellLegible,handLegible,seatWindow",
         "600x372 @2.0 1.5x open+log n=5: cellLegible,handLegible,seatWindow",
         "600x372 @2.0 1.5x open+log n=6: cellLegible,handLegible,seatWindow",
         "760x480 @1.0 1.5x closed n=6: seatCentre",
         "760x480 @1.0 1.5x open n=6: seatCentre",
         "760x480 @1.0 1.5x open+log n=6: seatCentre",
         "760x480 @2.0 1.5x closed n=3: seatCentre",
         "760x480 @2.0 1.5x closed n=6: seatCentre",
         "760x480 @2.0 1.5x open n=3: seatCentre",
         "760x480 @2.0 1.5x open n=6: seatCentre",
         "760x480 @2.0 1.5x open+log n=3: seatCentre",
         "760x480 @2.0 1.5x open+log n=6: seatCentre"].joined(separator: "\n")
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
        XCTAssertLessThanOrEqual(open.handRows, 2)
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
        XCTAssertEqual(Layout.pieces([-3], in: area(62), measure: measureText).map(\.label), ["-3"])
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
