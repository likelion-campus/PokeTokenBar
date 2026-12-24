import XCTest
@testable import PokeTokenBar

/// The line "점수 카드 -5~+10" above the number auction table's point card: where its text comes from, when it shows, that it carries a VoiceOver
/// item, and that it touches nothing the table draws at any player count, window size, scale, with and without carried cards, in every state it shows in.
@MainActor
final class PlazaAuctionRangeLineTests: XCTestCase {
    private typealias Panel = PlazaAuctionTablePanel
    private let windows = [CGSize(width: 600, height: 372), CGSize(width: 960, height: 640), CGSize(width: 1280, height: 800)]
    private enum Phase: CaseIterable { case picking, waiting, reveal }

    private func board(seats n: Int, phase: Phase, carried: Bool, late: Bool = false) -> PlazaAuctionBoard {
        // `late`: the seats have taken many cards (their rows fill the box), as late in a game.
        var b = PlazaAuctionTablePanelTests.board(seats: n, kind: phase == .reveal ? "reveal" : (late ? "late" : "early"), canPlay: phase == .picking, selected: phase == .picking ? 7 : nil,
                                                  played: phase == .waiting ? [0] : [])
        if late, phase == .reveal {
            let full = PlazaAuctionTablePanelTests.board(seats: n, kind: "late")
            for i in b.seats.indices { b.seats[i].taken = full.seats[i].taken }
        }
        if case .playing(_, let left, let event, let line, let reveal) = b.center {
            let pot = carried ? [6, -3, 4] : [4]
            b.center = .playing(pot: pot, deckLeft: left, event: event, line: line, reveal: reveal.map { var r = $0; r.pot = pot; return r })
        }
        return b
    }

    private func gap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        max(b.minX - a.maxX, a.minX - b.maxX, b.minY - a.maxY, a.minY - b.maxY)
    }

    // MARK: the text

    func testTheTextIsBuiltFromThePointCards() async {
        let l = L(.ko)
        XCTAssertEqual(PlazaAuction.pointCards.min(), -5)
        XCTAssertEqual(l.plazaAuctionRange(), "점수 카드 \(PlazaAuction.label(PlazaAuction.pointCards.min() ?? 0))~\(PlazaAuction.label(PlazaAuction.pointCards.max() ?? 0))")
        XCTAssertEqual(l.plazaAuctionRange(), "점수 카드 -5~+10")
        // A deck with other end cards says other numbers: nothing is typed.
        XCTAssertEqual(l.plazaAuctionRange(of: [3, -7, 12, 1]), "점수 카드 -7~+12")
        XCTAssertEqual(l.plazaAuctionRangeNumbers(of: [3, -7, 12, 1]), "-7~+12")
        // The menu's rule line names the same two numbers.
        XCTAssertEqual(l.plazaGameRules(.auction)[0], "점수 카드(\(l.plazaAuctionRangeNumbers()))를 걸고 모두 1~15 카드를 몰래 한 장씩 내요")
    }

    // MARK: when it shows

    func testItShowsWhereThePotIsDrawnAndNotOnThePlates() async {
        let size = windows[1]
        let r = PlazaAuctionTablePanelTests.Rig(viewport: size)
        for phase in Phase.allCases {
            for carried in [false, true] {
                r.model.board = board(seats: 4, phase: phase, carried: carried)
                _ = r.panel.render(scale: 2, viewport: size, graphics: PlatformPlaza.graphics)
                let items = r.panel.placed.items.filter { $0.kind == .range }
                XCTAssertEqual(items.map(\.text), [L(.ko).plazaAuctionRange()], "\(phase) carried \(carried)")
            }
        }
        // The same spot with and without carried cards.
        var spots: [CGRect] = []
        for carried in [false, true] {
            r.model.board = board(seats: 4, phase: .picking, carried: carried)
            _ = r.panel.render(scale: 2, viewport: size, graphics: PlatformPlaza.graphics)
            spots.append(r.panel.placed.items.first { $0.kind == .range }!.frame)
        }
        XCTAssertEqual(spots[0], spots[1], "the line does not move when cards are carried")
        for center in [PlazaAuctionBoard.Center.countdown(3), .result(lines: ["유진님이 이겼어요!", "1등 지아 14점"])] {
            var b = board(seats: 4, phase: .picking, carried: false)
            b.center = center
            r.model.board = b
            _ = r.panel.render(scale: 2, viewport: size, graphics: PlatformPlaza.graphics)
            XCTAssertNil(r.panel.placed.items.first { $0.kind == .range }, "the plates stand in for the pot: no line")
        }
    }

    func testItHasAnAccessibilityItem() async {
        let size = windows[1]
        let r = PlazaAuctionTablePanelTests.Rig(viewport: size, board: board(seats: 4, phase: .picking, carried: false))
        let drawing = r.panel.render(scale: 2, viewport: size, graphics: PlatformPlaza.graphics)
        let item = drawing.accessibility.first { $0.label == L(.ko).plazaAuctionRange() }
        XCTAssertNotNil(item)
        XCTAssertEqual(item?.role, .staticText)
        XCTAssertEqual(item?.frame.minY, r.panel.placed.items.first { $0.kind == .range }?.frame.minY)
    }

    // MARK: the fit

    /// Everything the table draws (a drawn part's frame, not a seat's box), apart from the line.
    private func drawn(_ panel: Panel) -> [(String, CGRect)] {
        guard let layout = panel.placed.layout else { return [] }
        var parts = panel.placed.items.filter { $0.kind != .range && $0.kind != .bubble && $0.kind != .badge }.map { ("\($0.kind) \($0.text)", $0.frame) }
        // The carried cards peek out behind the pot's card by up to two steps up and left; the guide box is a plate.
        let step = 0.9 * layout.stage.unit
        parts.append(("carried peek", layout.card.offsetBy(dx: -2 * step, dy: -2 * step).union(layout.card)))
        parts.append(("guide box", layout.guide))
        return parts
    }

    func testTheLineTouchesNothingAtAnySizeCountOrScale() async {
        var forms: [String: [String]] = [:]
        var cells = 0, worst = (gap: CGFloat.infinity, cell: "", part: "")
        var failures: [String] = []
        for window in windows {
            let r = PlazaAuctionTablePanelTests.Rig(viewport: window)
            for scale: CGFloat in [1, 1.5, 2] {
                r.hud.setViewport(window, scale: scale)
                for n in 2...6 {
                    for phase in Phase.allCases {
                        for carried in [false, true] { for late in [false, true] {
                            let cell = "\(n) seats \(Int(window.width))x\(Int(window.height)) @\(scale)x \(phase) carried \(carried) late \(late)"
                            r.model.board = board(seats: n, phase: phase, carried: carried, late: late)
                            _ = r.panel.render(scale: scale, viewport: window, graphics: PlatformPlaza.graphics)
                            cells += 1
                            guard let item = r.panel.placed.items.first(where: { $0.kind == .range }) else { forms["none", default: []].append(cell); continue }
                            forms[item.text == L(.ko).plazaAuctionRange() ? "full" : "short", default: []].append(cell)
                            XCTAssertTrue([L(.ko).plazaAuctionRange(), L(.ko).plazaAuctionRangeNumbers()].contains(item.text), cell)
                            let line = item.frame
                            if !CGRect(origin: .zero, size: window).insetBy(dx: -0.01, dy: -0.01).contains(line) { failures.append("\(cell): outside the window \(line)") }
                            let parts = drawn(r.panel)
                            XCTAssertTrue(parts.contains { $0.0.hasPrefix("sprite") && $0.1.maxY > 0 } && parts.contains { $0.0.hasPrefix("handCard") }, "\(cell): the seats and the hand are among the parts checked")
                            for (name, frame) in parts {
                                let g = gap(line, frame)
                                if g < worst.gap { worst = (g, cell, name) }
                                if g < 0 { failures.append("\(cell): overlaps \(name) \(frame) by \(-g) (line \(line))") }
                            }
                        } }
                    }
                }
            }
        }
        print("range line fit: \(cells) cells, smallest gap \(worst.gap) at \(worst.cell) against \(worst.part)")
        for (form, list) in forms.sorted(by: { $0.key < $1.key }) { print("range line form \(form): \(list.count) cells" + (form == "full" ? "" : "\n  " + list.joined(separator: "\n  "))) }
        // Only the smallest window late in a game gives a form up: the lone opponent's taken row sits in the line's place (none), and with five
        // seats the top right seat's row reaches it (the short form). Every other cell shows the whole line.
        XCTAssertTrue((forms["none"] ?? []).allSatisfy { $0.hasPrefix("2 seats 600x372") && $0.hasSuffix("late true") }, "\(forms["none"] ?? [])")
        XCTAssertTrue((forms["short"] ?? []).allSatisfy { $0.hasPrefix("5 seats 600x372") && $0.hasSuffix("late true") }, "\(forms["short"] ?? [])")
        XCTAssertEqual(forms["full"]?.count, cells - 36)
        XCTAssertEqual(cells, 5 * 3 * 3 * 3 * 2 * 2)
        XCTAssertEqual(failures, [])
    }
}
