import XCTest
@testable import PokeTokenBar

/// The chip pass table's geometry, its hands of number tiles and its turn bar: pure values, no drawing.
@MainActor
final class PlazaChipTableLayoutTests: XCTestCase {
    private typealias Layout = PlazaChipTableLayout
    private let viewports = [CGSize(width: 600, height: 372), CGSize(width: 760, height: 480), CGSize(width: 960, height: 640)]

    func testBandsFollowTheMocks() async {
        // hsl(h, 62 %, 42 %) in whole bytes: hue 140 (3), 70 (19) and 0 (35).
        XCTAssertEqual(PlazaChip.bandColor(3), PlazaColor(hex: 0x29AE55))
        XCTAssertEqual(PlazaChip.bandColor(19), PlazaColor(hex: 0x97AE29))
        XCTAssertEqual(PlazaChip.bandColor(35), PlazaColor(hex: 0xAE2929))
    }

    func testTheBarLightsOneSegmentPerSecondAndTurnsRedAtFive() async {
        typealias Bar = PlazaChipTurnBar
        XCTAssertEqual(Bar.make(left: 15), Bar(lit: 15, low: false))
        XCTAssertEqual(Bar.make(left: 14.01), Bar(lit: 15, low: false))
        XCTAssertEqual(Bar.make(left: 14.0), Bar(lit: 14, low: false))
        XCTAssertEqual(Bar.make(left: 5.01), Bar(lit: 6, low: false))
        XCTAssertEqual(Bar.make(left: 5.0), Bar(lit: 5, low: true))
        XCTAssertEqual(Bar.make(left: 0.2), Bar(lit: 1, low: true))
        XCTAssertEqual(Bar.make(left: 0), Bar(lit: 0, low: true))
        XCTAssertNil(Bar.make(left: nil))
    }

    // MARK: layout

    private func engines() -> [(String, any PlazaTextEngine)] {
        [("real", PlatformPlaza.graphics.text), ("1.5x", PlazaBerryTablePanelTests.EnlargedGraphics(factor: 1.5).text)]
    }

    /// The corner the open field and a log of `lines` lines (0 to 3) take, as the controller computes it: the log's real size at that many lines.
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
    private func linesThatFit(_ viewport: CGSize, scale: CGFloat, text: any PlazaTextEngine, seats n: Int = 2) -> Int {
        let closed = Layout.make(viewport: viewport, seats: n, scale: scale, text: text, corner: nil)
        return [3, 2, 1, 0].first { lines in
            openCorner(viewport, scale: scale, text: text, lines: lines).map(closed.cornerClearsCentre) ?? false
        } ?? -1
    }

    private func measure(_ text: any PlazaTextEngine, mine: Bool) -> (String) -> CGFloat {
        { text.line($0, font: .plaza(mine ? .body : .small)).width }
    }

    func testHandsNeverOverlapAtEverySize() async {
        for viewport in viewports {
            for scale: CGFloat in [1, 2] {
                for (name, text) in engines() {
                    for open in [false, true] {
                        let corner = open ? openCorner(viewport, scale: scale, text: text, lines: max(0, linesThatFit(viewport, scale: scale, text: text))) : nil
                        for n in 2...7 {
                            let tag = "\(Int(viewport.width))x\(Int(viewport.height)) @\(scale) \(name) \(open ? "open" : "closed") n=\(n)"
                            let layout = Layout.make(viewport: viewport, seats: n, scale: scale, text: text, corner: corner)
                            XCTAssertEqual(layout.seats.count, n, tag)
                            for limit in Layout.Limit.allCases {
                                XCTAssertTrue(layout.isClear(in: viewport, limits: [limit]), "\(tag): \(limit) fails")
                            }
                            XCTAssertTrue(layout.isClear(in: viewport, limits: Set(Layout.Limit.allCases)), tag)
                            let window = CGRect(origin: .zero, size: viewport)
                            XCTAssertTrue(PlazaTestGeometry.inside(layout.mine, window), "\(tag): mine \(layout.mine) leaves the window")
                            for s in layout.seats { XCTAssertTrue(PlazaTestGeometry.inside(s.hand, window), "\(tag): hand \(s.hand) leaves the window") }
                            XCTAssertEqual(layout.seats.map(\.box.midY).max(), layout.seats[0].box.midY, "\(tag): seat 0 is the lowest")
                            XCTAssertTrue(PlazaTestGeometry.inside(layout.guide, layout.result) && PlazaTestGeometry.inside(layout.pot, layout.result), tag)
                            XCTAssertGreaterThanOrEqual(layout.tile.width, measure(text, mine: false)("35") + 4, tag)
                            XCTAssertGreaterThanOrEqual(layout.myTile.width, measure(text, mine: true)("35") + 4, tag)
                            XCTAssertEqual(layout.centre.count, 3)
                            if let corner {
                                for r in [layout.mine, layout.seats[0].hand] {
                                    XCTAssertFalse(PlazaTestGeometry.overlaps(r, corner), "\(tag): the corner \(corner) covers \(r)")
                                }
                            }
                            // What the tiles do in every hand.
                            var cases: [(String, [[Int]])] = [("four", Array(repeating: [4, 9, 10, 30], count: n))]
                            for i in 0..<n {
                                var odd = Array(repeating: [Int](), count: n), run = odd
                                odd[i] = Array(stride(from: 3, through: 35, by: 2))
                                run[i] = Array(3...26)
                                cases += [("odd in \(i)", odd), ("run in \(i)", run)]
                            }
                            for (what, hands) in cases {
                                for i in 0..<n {
                                    let area = layout.seats[i].hand
                                    let pieces = PlazaChipHand.arrange(hands[i], current: 20, in: area, tile: i == 0 ? layout.myTile : layout.tile, mine: i == 0,
                                                                       minHeight: i == 0 ? layout.myTileMinHeight : layout.tileMinHeight, measure: measure(text, mine: i == 0))
                                    for (k, p) in pieces.enumerated() {
                                        XCTAssertTrue(PlazaTestGeometry.inside(p.frame, area), "\(tag) \(what) seat \(i): \(p.label) \(p.frame) leaves \(area)")
                                        XCTAssertLessThanOrEqual(measure(text, mine: i == 0)(p.label), p.frame.width - 2, "\(tag) \(what): \(p.label) is cut")
                                        for q in pieces[(k + 1)...] { XCTAssertFalse(PlazaTestGeometry.overlaps(p.frame, q.frame), "\(tag) \(what): \(p.label) and \(q.label) overlap") }
                                    }
                                    XCTAssertEqual(pieces.isEmpty, hands[i].isEmpty, "\(tag) \(what)")
                                    // Every card is shown once: the tiles' cards, with the cards a "+n" tile stands for, are the hand, and n counts them.
                                    XCTAssertEqual(pieces.flatMap(\.cards).sorted(), hands[i].sorted(), "\(tag) \(what) seat \(i): a card is lost or shown twice")
                                    for p in pieces where p.label == L(.ko).plazaChipMore(p.cards.count) { XCTAssertFalse(p.counts, "\(tag): a +n tile counts nothing") }
                                }
                            }
                        }
                    }
                }
            }
        }
            }

    /// My cards each show as a tile of the legible size (number plus 4 wide, number's line plus 4 tall), inside the window and apart from
    /// everything else, for 1, 4, 9 and 12 cards: odd ones (each its own tile) and ones with runs (a run may fold to "a–b"), at every size.
    func testEveryCardOfMineShowsAsItsOwnLegibleTile() async {
        for viewport in viewports {
            for scale: CGFloat in [1, 2] {
                for (name, text) in engines() {
                    for open in [false, true] {
                        let corner = open ? openCorner(viewport, scale: scale, text: text, lines: max(0, linesThatFit(viewport, scale: scale, text: text))) : nil
                        for n in 2...7 {
                            let layout = Layout.make(viewport: viewport, seats: n, scale: scale, text: text, corner: corner)
                            let window = CGRect(origin: .zero, size: viewport)
                            let bodyMetrics = text.metrics(.plaza(.body))
                            let line = (bodyMetrics.ascender - bodyMetrics.descender).rounded()
                            for (kind, count) in [("odd", 1), ("odd", 4), ("odd", 9), ("odd", 12), ("runs", 4), ("runs", 9), ("runs", 12), ("mixed", 12)] {
                                let tag = "\(Int(viewport.width))x\(Int(viewport.height)) @\(scale) \(name) \(open ? "open" : "closed") n=\(n) \(count) \(kind) cards"
                                let hand: [Int] = kind == "odd" ? Array(stride(from: 3, through: 3 + 2 * (count - 1), by: 2))
                                    : kind == "runs" ? Array(3..<(3 + count)) : [3, 4, 5, 9, 10, 14, 17, 18, 19, 22, 25, 26]
                                let pieces = PlazaChipHand.arrange(hand, current: 20, in: layout.seats[0].hand, tile: layout.myTile, mine: true, minHeight: layout.myTileMinHeight,
                                                                   measure: measure(text, mine: true))
                                XCTAssertEqual(pieces.flatMap(\.cards).sorted(), hand, tag)
                                // What shows: every odd card its own tile; the one cell with less room (600x372, 7 seats, 1.5x text) keeps nine and counts
                                // the rest in a "+n" tile; runs fold to "a–b" tiles, which still carry their numbers.
                                if kind == "odd" {
                                    let short = viewport.width == 600 && name == "1.5x" && n == 7 && count >= 10
                                    if short { XCTAssertTrue(pieces.last?.label.hasPrefix("+") == true && pieces.count == 9, "\(tag): \(pieces.map(\.label))") }
                                    else { XCTAssertEqual(pieces.count, count, "\(tag): every card is its own tile") }
                                } else if !(viewport.width == 600 && name == "1.5x" && n == 7) {
                                    XCTAssertFalse(pieces.contains { $0.label.hasPrefix("+") }, "\(tag): no +n \(pieces.map(\.label))")
                                }
                                var others = layout.seats.dropFirst().flatMap { [$0.box, $0.hand] } + [layout.mine, layout.card, layout.deck, layout.pot, layout.bar, layout.guide]
                                if corner == nil { others.append(layout.badge) } else if let corner { others.append(corner) }
                                others.append(layout.seats[0].box)
                                for (k, p) in pieces.enumerated() {
                                    XCTAssertTrue(PlazaTestGeometry.inside(p.frame, window), "\(tag): \(p.label) leaves the window")
                                    XCTAssertGreaterThanOrEqual(p.frame.width + 0.01, measure(text, mine: true)(p.label) + 4, "\(tag): \(p.label) is narrower than its number plus 4")
                                    XCTAssertGreaterThanOrEqual(p.frame.height + 0.01, line + 4, "\(tag): \(p.label) is shorter than its number plus 4")
                                    for o in others { XCTAssertFalse(PlazaTestGeometry.overlaps(p.frame, o), "\(tag): \(p.label) meets \(o)") }
                                    for q in pieces[(k + 1)...] { XCTAssertFalse(PlazaTestGeometry.overlaps(p.frame, q.frame), "\(tag): tiles overlap") }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// My hand narrows its tiles and tightens their gaps before it folds or counts, and never makes a tile shorter; another seat's folds first.
    func testMyHandShrinksItsTilesBeforeItFolds() async {
        let cards = Array(3...10), room = CGRect(x: 0, y: 0, width: 60, height: 58)
        let mine = PlazaChipHand.arrange(cards, current: nil, in: room, tile: tile, mine: true, measure: chars)
        XCTAssertEqual(mine.map(\.label), cards.map(String.init), "all eight, each its own tile")
        XCTAssertTrue(mine.allSatisfy { $0.frame.width >= 10 && $0.frame.width < tile.width && $0.frame.height == tile.height }, "narrower, never shorter, never below the number")
        let other = PlazaChipHand.arrange(cards, current: nil, in: room, tile: tile, measure: chars)
        XCTAssertNotEqual(other.map(\.label), mine.map(\.label), "another seat's hand folds the run instead")
        // A long hand folds its runs before it hides a card, and a hidden card is carried by the "+n" tile.
        let long = PlazaChipHand.arrange(Array(3...26), current: nil, in: CGRect(x: 0, y: 0, width: 60, height: 58), tile: tile, mine: true, measure: chars)
        XCTAssertEqual(long.flatMap(\.cards).sorted(), Array(3...26))
        XCTAssertEqual(long.map(\.label), [L(.ko).plazaChipRun(from: 3, to: 26)])
    }

    func testMyBlockMovesSidewaysWhenItsFirstPlaceMeetsTheMovedHand() async {
        let viewport = CGSize(width: 600, height: 372)
        let corner = CGRect(x: 16, y: 300, width: 360, height: 56)
        let hand = CGRect(x: 100, y: 310, width: 100, height: 40), mine = CGRect(x: 80, y: 262, width: 50, height: 30)
        XCTAssertFalse(PlazaTestGeometry.overlaps(mine, corner), "mine alone clears the corner")
        let placed = Layout.placeMyBlock(hand: hand, mine: mine, corner: corner, viewport: viewport, pad: 1, avoid: [], soft: [])
        let r = try? XCTUnwrap(placed)
        XCTAssertEqual(r?.hand, CGRect(x: 0, y: 259, width: 100, height: 40), "the hand takes its nearest place, above the corner")
        if let r {
            XCTAssertFalse(PlazaTestGeometry.overlaps(r.mine, r.hand), "mine moved aside the hand")
            XCTAssertFalse(PlazaTestGeometry.overlaps(r.mine, corner))
            XCTAssertEqual(r.mine.size, mine.size)
        }
    }

    // MARK: hands

    private let tile = CGSize(width: 20, height: 26)
    private func chars(_ s: String) -> CGFloat { CGFloat(s.count) * 6 }
    /// Three tiles wide, two rows tall.
    private var area: CGRect { CGRect(x: 0, y: 0, width: 68, height: 60) }

    func testAHandFoldsThenCompressesThenShrinksThenCounts() async {
        let four = PlazaChipHand.arrange([12, 13, 14, 27], current: nil, in: area, tile: tile, measure: chars)
        XCTAssertEqual(four.map(\.label), ["12", "13", "14", "27"])
        XCTAssertEqual(four.map(\.counts), [true, false, false, true])
        XCTAssertEqual(Set(four.map(\.frame.minY)).count, 2, "two rows")
        let runs = PlazaChipHand.arrange([3, 4, 5, 6, 7, 20, 21, 22], current: nil, in: area, tile: tile, measure: chars)
        XCTAssertEqual(runs.map(\.label), ["3–7", "20–22"])
        XCTAssertEqual(runs.map(\.cards), [[3, 4, 5, 6, 7], [20, 21, 22]])
        let scattered = PlazaChipHand.arrange(Array(stride(from: 3, through: 35, by: 2)), current: nil, in: area, tile: tile, measure: chars)
        XCTAssertEqual(scattered.last?.label.first, "+")
        XCTAssertEqual(scattered.last?.counts, false)
        XCTAssertEqual(scattered.last.map { Int($0.label.dropFirst()) } ?? 0, scattered.last?.cards.count)
        XCTAssertEqual(scattered.dropLast().flatMap(\.cards) + (scattered.last?.cards ?? []), Array(stride(from: 3, through: 35, by: 2)), "every card is in a tile")
        XCTAssertEqual(scattered[0].frame.height, 26 * PlazaChipHand.minTileScale, accuracy: 0.01, "tiles shrank to the least")
        // Shrinking comes before counting: five separate cards fit in three tiles by two rows once the tiles are smaller.
        let five = PlazaChipHand.arrange([3, 6, 9, 12, 15, 18, 21], current: nil, in: CGRect(x: 0, y: 0, width: 68, height: 40), tile: tile, measure: chars)
        XCTAssertFalse(five.contains { $0.label.hasPrefix("+") })
        XCTAssertLessThan(five[0].frame.height, 26)
    }

    func testOnlyTheNeighboursOfTheCardAreRimmed() async {
        func rims(_ cards: [Int], _ current: Int, _ a: CGRect? = nil) -> [String] {
            PlazaChipHand.arrange(cards, current: current, in: a ?? area, tile: tile, measure: chars).filter(\.rim).map(\.label)
        }
        XCTAssertEqual(rims([12, 13, 14, 27], 26), ["27"])
        XCTAssertEqual(rims([12, 13, 14, 27], 11), ["12"])
        XCTAssertEqual(rims([12, 13, 14, 27], 15), ["14"])
        let wide = CGRect(x: 0, y: 0, width: 70, height: 60)
        XCTAssertEqual(rims([3, 4, 5, 6, 7, 12, 13, 14], 11, wide), ["12–14"])
        XCTAssertEqual(rims([3, 4, 5, 6, 7, 12, 13, 14], 15, wide), ["12–14"])
        XCTAssertEqual(rims([3, 4, 5, 6, 7, 12, 13, 14], 20, wide), [])
    }

    // MARK: the chat corner and the middle

    func testTheBarAloneNeverCoversTheMiddleAndTallerLogsAreCounted() async {
        var table: [String] = []
        for viewport in viewports {
            for scale: CGFloat in [1, 2] {
                for (name, text) in engines() {
                    let fit = linesThatFit(viewport, scale: scale, text: text)
                    table.append("\(Int(viewport.width))x\(Int(viewport.height)) @\(scale) \(name): \(fit)")
                    XCTAssertGreaterThanOrEqual(fit, 0, "\(table.last!): the bar alone covers the middle")
                    for n in 2...7 {
                        XCTAssertEqual(linesThatFit(viewport, scale: scale, text: text, seats: n), fit, "the centre does not depend on the seats")
                        // Every height the controller can pick keeps my block clear.
                        for lines in 0...3 {
                            let corner = openCorner(viewport, scale: scale, text: text, lines: lines)
                            let layout = Layout.make(viewport: viewport, seats: n, scale: scale, text: text, corner: corner)
                            let tag = "\(table.last!) n=\(n) lines=\(lines)"
                            // The controller only picks a log of `fit` lines or fewer; a taller one covers the middle and may leave no room for my
                            // cards beside the corner at the smallest window under big text, so my block is checked for the heights that can occur.
                            if lines <= fit { XCTAssertTrue(layout.isClear(in: viewport, limits: Set(Layout.Limit.allCases).subtracting([.cornerCentre])), tag) }
                            XCTAssertEqual(layout.isClear(in: viewport, limits: [.cornerCentre]), lines <= fit, tag)
                        }
                    }
                }
            }
        }
        // How many log lines the table lets the field show; the next task chooses the log's height from these.
        XCTAssertEqual(table.joined(separator: "\n"), expectedFit)
    }

    private var expectedFit: String {
        ["600x372 @1.0 real: 1",
         "600x372 @1.0 1.5x: 0",
         "600x372 @2.0 real: 1",
         "600x372 @2.0 1.5x: 0",
         "760x480 @1.0 real: 3",
         "760x480 @1.0 1.5x: 0",
         "760x480 @2.0 real: 3",
         "760x480 @2.0 1.5x: 0",
         "960x640 @1.0 real: 3",
         "960x640 @1.0 1.5x: 3",
         "960x640 @2.0 real: 3",
         "960x640 @2.0 1.5x: 3"].joined(separator: "\n")
    }
}
