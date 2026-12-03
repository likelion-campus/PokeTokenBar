import XCTest
@testable import PokeTokenBar

/// The number auction table: when it shows, that nothing on it overlaps at any size, what a click does, the reveal's motion, and when its
/// clock and its renders run.
@MainActor
final class PlazaAuctionTablePanelTests: XCTestCase {
    private let narrow = CGSize(width: 600, height: 372), mid = CGSize(width: 760, height: 480), wide = CGSize(width: 960, height: 640)
    /// Windows sweeps only the smallest window: the layout code is shared and the Mac sweeps every size; what Windows adds is
    /// its own fonts, and the smallest window is where wider text breaks a layout first (WARP rendering made all three overrun the shard).
    private var sweepViewports: [CGSize] {
        #if os(Windows)
        return [narrow]
        #else
        return [narrow, mid, wide]
        #endif
    }
    typealias Board = PlazaAuctionBoard
    private static let names = ["나", "지아", "민수", "하늘", "유진", "도윤"]

    // MARK: fixtures

    /// A board of `n` seats; seat 0 is me. `kind` is "early" (everything held, little taken), "late" (few held, many taken) or "reveal".
    static func board(seats n: Int = 5, kind: String = "early", revealed: Int = 3, center: Board.Center? = nil, canPlay: Bool = true, selected: Int? = 7,
                      bar: PlazaTableBar? = PlazaTableBar.make(left: 12), chatOpen: Bool = false, state: [Int: Board.Seat.State] = [:],
                      played: Set<Int> = []) -> Board {
        let late = kind == "late"
        let seats = (0..<n).map { i in
            Board.Seat(id: "m\(i)", name: names[i % names.count], nameColor: PlazaColor(hex: 0xFF8A80),
                       mon: TeamMonSummary(speciesID: 25, isShiny: false, form: nil, speciesName: nil, gender: nil),
                       held: late ? [2, 5, 9, 14].map { min(15, $0 + i % 2) } : Array(1...15),
                       taken: late ? [10, -5, 3, 7, -2, 1, 4, -1, 8, 6][0..<(i == 1 ? 10 : 3)].map { $0 } : (i == 2 ? [4, -2] : []),
                       played: played.contains(i), state: state[i] ?? .playing)
        }
        let reveal = Board.Reveal(cards: (0..<n).map { $0 == 3 ? 12 : ($0 == 2 ? 12 : 9 + $0) }, cancelled: [12], winner: 1, pot: [6, 7])
        let middle: Board.Center = kind == "reveal"
            ? .playing(pot: [6, 7], deckLeft: 8, event: "가나다라마바사님이 15 내고 +13 가져갔어요 · 12 꽝(지아, 민수)", line: "다음 카드가 곧 나와요", reveal: reveal)
            : .playing(pot: [-3], deckLeft: 8, event: nil, line: "←→ 고르기 · ↑ 내기", reveal: nil)
        return Board(seats: seats, center: center ?? middle, bar: bar, selected: selected, canPlay: canPlay, score: 12, twoPlayer: n == 2,
                     chatOpen: chatOpen, note: nil, revealed: revealed)
    }

    static func resultBoard(seats n: Int = 6) -> Board {
        var lines = ["유진님이 이겼어요!"]
        for place in 1...n { lines.append("\(place)등 \(names[place % names.count]) 14점 · +13 +1") }
        lines += ["빠진 점수 카드 +2 -4 +9", "아무도 못 가져간 카드 +3", "스페이스나 Esc로 닫기"]
        return board(seats: n, center: .result(lines: lines), canPlay: false, bar: nil)
    }

    @MainActor struct Rig {
        let model = PlazaAuctionModel()
        let chat = PlazaTableChatModel()
        let icons = PlazaChipTablePanelTests.FakeIcons()
        let clock = PlazaAnimationClock(interval: 1.0 / 30, schedule: { _, _ in {} })
        let panel: PlazaAuctionTablePanel
        let hud: PlazaHUD
        let host = RecordingPanelHost()
        let actions = PlazaChipTablePanelTests.Box<[String]>([])

        init(viewport: CGSize, scale: CGFloat = 2, reduceMotion: Bool = false, board: Board? = nil, pictures: Bool = false) {
            icons.answers = pictures
            panel = PlazaAuctionTablePanel(model: model, chat: chat, icons: icons, reduceMotion: { reduceMotion }, clock: clock)
            hud = PlazaHUD(panels: [panel])
            let actions = actions
            hud.onAction = { _, hit in actions.value.append("\(hit.action)\(hit.index.map { " \($0)" } ?? "")") }
            hud.setViewport(viewport, scale: scale)
            hud.host = host
            model.board = board
        }

        var renders: Int { hud.renderCounts[.auctionTable] ?? 0 }
        func beat() async {
            clock.driveForTesting()
            await PlazaChipTablePanelTests.settle()
        }
        func mouse(_ kind: PlazaMouseEvent.Kind, _ at: CGPoint) -> Bool { hud.handleMouse(PlazaMouseEvent(kind: kind, location: at), in: .auctionTable) }
        func item(_ kind: PlazaAuctionTablePanel.Placed.Kind) -> PlazaAuctionTablePanel.Placed.Item? { panel.placed.items.first { $0.kind == kind } }
    }

    private func engines() -> [(String, any PlazaGraphics)] {
        [("real", PlatformPlaza.graphics), ("1.5x", PlazaBerryTablePanelTests.EnlargedGraphics(factor: 1.5))]
    }

    /// The corner the open field takes with the tallest log (3, 2, 1, 0 lines) that leaves the middle alone: what the controller will pick.
    private func openCorner(_ viewport: CGSize, scale: CGFloat, graphics: any PlazaGraphics, seats n: Int) -> (corner: CGRect, logHeight: CGFloat) {
        let text = graphics.text
        let closed = PlazaAuctionTableLayout.make(viewport: viewport, seats: n, scale: scale, text: text, corner: nil)
        let bar = PlazaChipTablePanelTests.barHeight(text)
        for lines in [3, 2, 1, 0] {
            var height: CGFloat = 0
            if lines > 0 {
                let log = PlazaChatLog()
                let now = Date(timeIntervalSince1970: 1_700_000_000)
                for i in 0..<lines { log.append(time: now, name: "나", text: "줄 \(i)", color: PlazaNameColor.palette[0]) }
                log.isReduced = true
                let panel = PlazaChatLogPanel(log: log)
                panel.scrollIndicator.isDisabled = true
                panel.inputHeight = bar
                height = panel.size(in: viewport, scale: scale, text: text).height
            }
            if let corner = PlazaTableChat.corner(viewport: viewport, barHeight: bar, fieldOpen: true, logHeight: height), closed.cornerClearsCentre(corner) { return (corner, height) }
        }
        return (PlazaTableChat.inputBar(viewport: viewport, barHeight: bar), 0)
    }

    private func overlaps(_ items: [PlazaAuctionTablePanel.Placed.Item]) -> [String] {
        var found: [String] = []
        for (i, a) in items.enumerated() {
            for b in items[(i + 1)...] where PlazaTestGeometry.overlaps(a.frame, b.frame) {
                // A bubble may cover a neighbour's strip.
                if (a.kind == .bubble && b.kind == .cell) || (a.kind == .cell && b.kind == .bubble) { continue }
                found.append("\(a.kind) \(a.text) \(a.frame) / \(b.kind) \(b.text) \(b.frame)")
            }
        }
        return found
    }

    // MARK: the real strings, whole (fix round 1 of the sheet: "남은 …", "이 가운데 3장은 빠져 있…", "어니…")

    /// The labels the panel fits into a box are measured as their real strings in the panel's own fonts (the test above compares a drawn text with its
    /// frame, and a text cut with "…" is always as wide as that frame, so it can never fail there): the deck's count with two digits, the two-player
    /// note and the selected card's name read whole at the smallest window, in real and 1.5x text; an unselected card carries a name only when it is whole.
    func testTheRealStringsAreWholeAtTheSmallestWindow() async throws {
        let names: [Int: String] = [1: "이상해씨", 8: "어니부기", 14: "딱충이", 15: "독침붕"]
        for (engine, graphics) in engines() {
            let text = PlazaTableText(graphics.text)
            for n in [2, 6] {
                let tag = "\(engine) \(n) seats"
                let r = Rig(viewport: narrow, board: nil, pictures: true)
                r.model.names = names
                for left in [14, 10] {
                    var board = Self.board(seats: n, selected: 8)
                    board.center = .playing(pot: [3], deckLeft: left, event: nil, line: "", reveal: nil)
                    r.model.board = board
                    await PlazaChipTablePanelTests.settle()
                    _ = r.panel.render(scale: 2, viewport: narrow, graphics: graphics)
                    await PlazaChipTablePanelTests.settle()
                    _ = r.panel.render(scale: 2, viewport: narrow, graphics: graphics)
                    let placed = r.panel.placed, layout = try XCTUnwrap(placed.layout, tag)
                    let whole = L(.ko).plazaAuctionDeckLeft(left)
                    XCTAssertEqual(placed.items.first { $0.kind == .deckCount }?.text, whole, "\(tag): the deck's count reads whole")
                    for k in 0...PlazaAuction.highestCard {
                        XCTAssertGreaterThanOrEqual(layout.deckCount.width + 0.01, text.line(L(.ko).plazaAuctionDeckLeft(k), text.small).width, "\(tag): the count box holds \"\(L(.ko).plazaAuctionDeckLeft(k))\"")
                    }
                    if n == 2 {
                        let rows = placed.items.filter { $0.kind == .removedNote && $0.seat == 1 }
                        XCTAssertEqual(rows.map(\.text).joined(separator: " "), L(.ko).plazaAuctionRemovedNote, "\(tag): the note reads whole")
                        for row in rows { XCTAssertGreaterThanOrEqual(row.frame.width + 0.01, row.textWidth, "\(tag): a note row fits its frame") }
                    }
                    let selected = try XCTUnwrap(placed.handNames.first { $0.text == "어니부기" }, "\(tag): the selected card shows its whole name")
                    XCTAssertGreaterThanOrEqual(selected.frame.width + 0.01, selected.textWidth, "\(tag): the selected name fits its band")
                    // Its picture is drawn only where the card's height holds it above the number and the name (not in the smallest window: 60 pt of 69).
                    XCTAssertEqual(placed.handPictures.contains(8), (placed.items.first { $0.kind == .handCard && $0.text == "8" }?.frame.height ?? 0) >= 69, "\(tag): the selected card shows its picture when its height holds it")
                    for name in placed.handNames { XCTAssertGreaterThanOrEqual(name.frame.width + 0.01, name.textWidth, "\(tag): \(name.text) is whole in its band") }
                    for card in placed.items where card.kind == .handCard && Int(card.text) != 8 && names[Int(card.text) ?? 0] != nil && !placed.handNames.contains(where: { names.values.contains($0.text) && $0.text == names[Int(card.text) ?? 0] }) {
                        XCTAssertFalse(placed.handPictures.contains(Int(card.text) ?? 0), "\(tag): card \(card.text) shows no picture without its whole name")
                    }
                }
            }
        }
    }

    /// With large text in the smallest window (and at 1x) nothing the table says is cut or lost: the guide's event takes the follow-up line's row when it
    /// needs three, my score wraps whole, every held cell of every opponent is drawn (inside a picture that covers it) with its digit whole, and the
    /// selected card keeps its number and its whole name. Overlaps are tolerated there (the layout test holds the limits at 1x).
    func testLargeTextCutsAndLosesNothingInTheSmallestWindow() async throws {
        let event = "지아님이 15 내고 +17 가져갔어요 · 12 꽝(하늘, 민수)"
        let names: [Int: String] = [1: "이상해씨", 8: "어니부기", 14: "딱충이"]
        for (engine, graphics) in engines() {
            for score in [-15, 0, 55] {
                let tag = "\(engine) score \(score)"
                let r = Rig(viewport: narrow, board: nil, pictures: true)
                r.model.names = names
                var board = Self.board(seats: 6, selected: 8)
                board.center = .playing(pot: [3], deckLeft: 8, event: event, line: "다음 카드가 곧 나와요", reveal: nil)
                board.score = score
                r.model.board = board
                await PlazaChipTablePanelTests.settle()
                _ = r.panel.render(scale: 2, viewport: narrow, graphics: graphics)
                await PlazaChipTablePanelTests.settle()
                let drawing = r.panel.render(scale: 2, viewport: narrow, graphics: graphics)
                let placed = r.panel.placed
                let rows = placed.items.filter { $0.kind == .event }
                XCTAssertEqual(rows.map(\.text).joined(separator: " "), event, "\(tag): the event reads whole")
                XCTAssertFalse(rows.contains { $0.text.hasSuffix("…") }, "\(tag): no event row ends in an ellipsis")
                let mine = placed.items.filter { $0.kind == .score }
                XCTAssertEqual(mine.map(\.text).joined(separator: " "), L(.ko).plazaAuctionMyScore(score), "\(tag): my score reads whole")
                for row in mine { XCTAssertGreaterThanOrEqual(row.frame.width + 0.01, row.textWidth, "\(tag): a score row fits") }
                let pictures: [CGRect] = drawing.layers.compactMap { if case .image(_, let f) = $0 { return f } else { return nil } }
                for seat in 1..<6 {
                    let cells = placed.items.filter { $0.kind == .cell && $0.seat == seat }
                    XCTAssertEqual(cells.count, 15, "\(tag): seat \(seat) draws all its cells")
                    for cell in cells {
                        XCTAssertGreaterThanOrEqual(cell.frame.width + 0.01, cell.textWidth, "\(tag): the digit \(cell.text) fits its cell")
                        XCTAssertTrue(pictures.contains { PlazaTestGeometry.inside(cell.frame, $0) }, "\(tag): the cell \(cell.text) of seat \(seat) lies inside a drawn picture (not clipped)")
                    }
                }
                let selected = try XCTUnwrap(placed.items.first { $0.kind == .handCard && $0.text == "8" }, "\(tag): the selected card is there")
                let name = try XCTUnwrap(placed.handNames.first { $0.text == "어니부기" }, "\(tag): the selected card shows its whole name")
                XCTAssertGreaterThanOrEqual(name.frame.width + 0.01, name.textWidth, "\(tag): the name fits")
                XCTAssertTrue(PlazaTestGeometry.inside(name.frame, selected.frame), "\(tag): the name lies on the selected card")
                let number = graphics.text.line("8", font: .plaza(.small)).width
                XCTAssertGreaterThanOrEqual(selected.frame.width, number + name.textWidth, "\(tag): the card holds its number and its name")
                let text = PlazaTableText(graphics.text)
                let layout = try XCTUnwrap(placed.layout, tag)
                XCTAssertTrue(layout.selectedSide || selected.frame.height + 0.01 >= text.lineB + text.lineS + 2 + 12, "\(tag): the number over the name fits the card's height, or the card has them side by side")
            }
        }
    }

    // MARK: shown

    func testThePanelShowsOnlyWithABoard() async {
        let r = Rig(viewport: wide)
        XCTAssertFalse(r.panel.isVisible)
        XCTAssertNil(r.hud.layout(viewport: wide, scale: 2)[.auctionTable])
        r.model.board = Self.board()
        XCTAssertTrue(r.panel.isVisible)
        XCTAssertEqual(r.hud.layout(viewport: wide, scale: 2)[.auctionTable], CGRect(origin: .zero, size: wide), "it covers the window")
        await PlazaChipTablePanelTests.settle()
        XCTAssertNotNil(r.host.drawings[.auctionTable])
        r.model.board = nil
        XCTAssertFalse(r.panel.isVisible)
        await PlazaChipTablePanelTests.settle()
        XCTAssertNil(r.host.drawings[.auctionTable], "the host lets go of it")
    }

    func testFaceDownCardsCarryNoNumber() async throws {
        let r = Rig(viewport: wide, board: Self.board(seats: 4, played: [1, 2]))
        _ = r.panel.render(scale: 2, viewport: wide, graphics: PlatformPlaza.graphics)
        let items = r.panel.placed.items
        for i in [1, 2] {
            let status = try XCTUnwrap(items.first { $0.kind == .status && $0.seat == i })
            XCTAssertEqual(status.text, "", "seat \(i)'s played card is face down")
        }
        XCTAssertEqual(items.first { $0.kind == .status && $0.seat == 3 }?.text, L(.ko).plazaAuctionPicking)
        // A played card's number is not in the strip any more, and nowhere on the seat.
        let held = Self.board(seats: 4).seats.map { Set($0.held.filter { $0 != 9 }) }
        var board = Self.board(seats: 4, played: [1])
        board.seats[1].held = Array(held[1]).sorted()
        r.model.board = board
        _ = r.panel.render(scale: 2, viewport: wide, graphics: PlatformPlaza.graphics)
        for item in r.panel.placed.items {
            guard let seat = item.seat, seat > 0, [.cell, .status].contains(item.kind), let n = Int(item.text) else { continue }
            XCTAssertTrue(board.seats[seat].held.contains(n), "\(item.kind) \(n) of seat \(seat) is not in its strip")
        }
    }

    // MARK: layout

    func testTheRevealWithSixSeatsTheFieldAndBubblesNeverOverlaps() async throws {
        for viewport in sweepViewports {
            for scale: CGFloat in [1, 2] {
                for (engine, graphics) in engines() {
                    for n in 2...6 {
                        for open in [false, true] {
                            let opened = open ? openCorner(viewport, scale: scale, graphics: graphics, seats: n) : nil
                            for kind in ["early", "late", "reveal", "result"] {
                                let tag = "\(Int(viewport.width))x\(Int(viewport.height)) @\(scale) \(engine) n=\(n) \(open ? "open" : "closed") \(kind)"
                                let board = kind == "result" ? Self.resultBoard(seats: n) : Self.board(seats: n, kind: kind, chatOpen: open, played: [1])
                                let r = Rig(viewport: viewport, scale: scale, board: board)
                                if let opened {
                                    r.chat.fieldOpen = true
                                    r.chat.barHeight = PlazaChipTablePanelTests.barHeight(graphics.text)
                                    r.chat.logHeight = opened.logHeight
                                }
                                for i in 0..<n { r.chat.show("두 줄이 되고도 남는 아주 긴 말풍선입니다 두 줄이 되고도 남는 아주 긴 말풍선입니다", by: "m\(i)", at: 10) }
                                let drawing = r.panel.render(scale: scale, viewport: viewport, graphics: graphics)
                                XCTAssertFalse(drawing.layers.isEmpty, tag)
                                let placed = r.panel.placed
                                let layout = try XCTUnwrap(placed.layout, tag)
                                // 1.5x text is a stress proxy (as in the layout's own test): below 960x640 it is held only to whole text.
                                let strict = !(engine == "1.5x" && viewport.width < 960)
                                if strict { XCTAssertEqual(overlaps(placed.items), [], tag) }
                                let window = CGRect(origin: .zero, size: viewport)
                                for item in placed.items {
                                    XCTAssertTrue(PlazaTestGeometry.inside(item.frame, window), "\(tag): \(item.kind) \(item.text) \(item.frame) leaves the window")
                                    XCTAssertGreaterThanOrEqual(item.frame.width + 0.01, item.textWidth, "\(tag): \(item.kind) \(item.text) is wider than its frame")
                                    if strict, let seat = item.seat, [.name, .cell, .taken, .status, .removedNote, .sprite].contains(item.kind) {
                                        XCTAssertTrue(PlazaTestGeometry.inside(item.frame, layout.seats[seat].box), "\(tag): \(item.kind) \(item.text) \(item.frame) leaves seat \(seat)'s box \(layout.seats[seat].box)")
                                    }
                                    if strict, item.kind == .cell {
                                        let m = graphics.text.metrics(.plaza(.small))
                                        XCTAssertGreaterThanOrEqual(item.frame.height + 0.01, (m.ascender - m.descender).rounded() + 4, "\(tag): cell \(item.text) is shorter than its number")
                                    }
                                }
                                for bubble in placed.items where bubble.kind == .bubble && strict {
                                    for (what, rect) in [("card", layout.card), ("carry", layout.carry), ("bar", layout.bar), ("guide", layout.guide), ("hand", layout.hand)] {
                                        XCTAssertFalse(PlazaTestGeometry.overlaps(bubble.frame, rect), "\(tag): a bubble meets the \(what)")
                                    }
                                    if let corner = opened?.corner { XCTAssertFalse(PlazaTestGeometry.overlaps(bubble.frame, corner), "\(tag): a bubble meets the field's corner") }
                                }
                                XCTAssertEqual(placed.items.filter { $0.kind == .bubble }.count + r.panel.unplaced.count, n, "\(tag): each bubble is placed or reported")
                                if let corner = opened?.corner { XCTAssertFalse(PlazaTestGeometry.overlaps(layout.hand, corner), "\(tag): the corner covers my cards") }
                                for card in placed.items where card.kind == .handCard && strict {
                                    XCTAssertTrue(PlazaTestGeometry.inside(card.frame, layout.hand), "\(tag): hand card \(card.text) leaves the hand's room")
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    func testTheRevealShowsEveryCardFaceUpWithItsMarks() async throws {
        let r = Rig(viewport: wide, board: Self.board(seats: 4, kind: "reveal"))
        _ = r.panel.render(scale: 2, viewport: wide, graphics: PlatformPlaza.graphics)
        let faces = r.panel.placed.items.filter { $0.kind == .status }.map(\.text)
        XCTAssertEqual(faces.sorted(), ["12", "12", "10", "9"].sorted(), "a face-up card shows its number")
        XCTAssertNil(r.item(.pot), "the pot has flown to the winner (no motion: settled)")
    }

    // MARK: motion

    private func steps(_ r: Rig) -> Int { Int(((PlazaAuction.flyStart + PlazaAuction.flyAnimation) / r.clock.interval - 1e-9).rounded(.up)) }

    func testTwoRevealsAtOnceShowTheLastWithoutMotion() async throws {
        let r = Rig(viewport: wide, board: Self.board(kind: "reveal", revealed: 3))
        await PlazaChipTablePanelTests.settle()
        XCTAssertFalse(r.panel.isAnimating, "the first board is a start")
        var five = Self.board(kind: "reveal", revealed: 5)
        five.score = 99
        r.model.board = five
        await PlazaChipTablePanelTests.settle()
        let before = r.renders
        XCTAssertFalse(r.panel.isAnimating, "a jump of two is a catch-up")
        XCTAssertEqual(r.panel.placed.reveal, Self.board(kind: "reveal").center.reveal, "the reveal drawn is board 5's")
        XCTAssertEqual(r.item(.score)?.text, L(.ko).plazaAuctionMyScore(99))
        r.model.board = Self.board(kind: "reveal", revealed: 6)
        await PlazaChipTablePanelTests.settle()
        XCTAssertTrue(r.panel.isAnimating, "one more is one reveal")
        XCTAssertEqual(r.renders, before + 1)
        for _ in 0..<(steps(r) - 1) {
            await r.beat()
            XCTAssertTrue(r.panel.isAnimating)
        }
        await r.beat()
        XCTAssertFalse(r.panel.isAnimating, "it stops after flyStart + flyAnimation of beats")

        let calm = Rig(viewport: wide, reduceMotion: true, board: Self.board(kind: "reveal", revealed: 3))
        await PlazaChipTablePanelTests.settle()
        calm.model.board = Self.board(kind: "reveal", revealed: 4)
        await PlazaChipTablePanelTests.settle()
        XCTAssertFalse(calm.panel.isAnimating, "Reduce Motion runs no clock")
    }

    func testTheBarRedrawsOnlyWhenASegmentGoesOut() async throws {
        let r = Rig(viewport: wide, board: Self.board(bar: PlazaTableBar.make(left: 15)))
        await PlazaChipTablePanelTests.settle()
        XCTAssertEqual(r.renders, 1)
        for _ in 0..<10 { r.model.board = Self.board(bar: PlazaTableBar.make(left: 15)) }
        await PlazaChipTablePanelTests.settle()
        XCTAssertEqual(r.renders, 1, "ten updates of the same bar render nothing more")
        r.model.board = Self.board(bar: PlazaTableBar.make(left: 14))
        await PlazaChipTablePanelTests.settle()
        XCTAssertEqual(r.renders, 2, "a segment went out: one render")
        XCTAssertNotNil(r.item(.bar))
        r.model.board = Self.board(bar: nil)
        await PlazaChipTablePanelTests.settle()
        XCTAssertEqual(r.renders, 3)
        XCTAssertNil(r.item(.bar))
        XCTAssertFalse(r.panel.isAnimating, "the bar never runs the clock")
        r.hud.isRendering = false
        r.model.board = Self.board(bar: PlazaTableBar.make(left: 9))
        await PlazaChipTablePanelTests.settle()
        XCTAssertEqual(r.renders, 3, "a plaza that is not drawing renders nothing")
    }

    func testAHiddenTableCostsNothing() async throws {
        let r = Rig(viewport: wide)
        await PlazaChipTablePanelTests.settle()
        XCTAssertEqual(r.renders, 0)
        r.model.names = [14: "딱충이"]
        r.model.items = ["a": PlazaImage(bitmap: PlazaBitmap(width: 4, height: 4, fill: PlazaRGBA(r: 255, g: 215, b: 0, a: 255)))]
        r.chat.show("안녕", by: "m1", at: 10)
        await PlazaChipTablePanelTests.settle()
        XCTAssertEqual(r.renders, 0, "a name, an item picture or a bubble for no board renders nothing")
        XCTAssertFalse(r.panel.isAnimating)
        r.panel.prefetch(cards: [4])
        await PlazaChipTablePanelTests.settle()
        XCTAssertEqual(r.renders, 0, "a sprite arriving for no board renders nothing")
    }

    func testABeatNobodyDrewEndsTheClock() async throws {
        let r = Rig(viewport: wide, board: Self.board(kind: "reveal", revealed: 3))
        await PlazaChipTablePanelTests.settle()
        r.model.board = Self.board(kind: "reveal", revealed: 4)
        await PlazaChipTablePanelTests.settle()
        XCTAssertTrue(r.panel.isAnimating)
        r.hud.isRendering = false
        r.clock.driveForTesting()
        r.clock.driveForTesting()
        XCTAssertFalse(r.panel.isAnimating, "a plaza that is not drawing runs no clock")
    }

    // MARK: hits

    func testHandCardsAreHitByNumberOnlyWhileICanPlay() async throws {
        let r = Rig(viewport: wide, board: Self.board(selected: 7))
        await PlazaChipTablePanelTests.settle()
        let cards = r.panel.placed.items.filter { $0.kind == .handCard }
        XCTAssertEqual(cards.count, 15)
        let seven = try XCTUnwrap(cards.first { $0.text == "7" }).frame, eight = try XCTUnwrap(cards.first { $0.text == "8" }).frame
        XCTAssertEqual(r.panel.hit(CGPoint(x: seven.midX, y: seven.midY)), PlazaPanelHit(action: "card", index: 7))
        XCTAssertEqual(r.panel.hit(CGPoint(x: eight.midX, y: eight.midY)), PlazaPanelHit(action: "card", index: 8))
        XCTAssertEqual(r.panel.hit(CGPoint(x: 5, y: 5)), PlazaPanelHit(action: "table", index: nil))
        XCTAssertTrue(r.mouse(.down, CGPoint(x: seven.midX, y: seven.midY)))
        XCTAssertTrue(r.mouse(.up, CGPoint(x: seven.midX, y: seven.midY)))
        XCTAssertEqual(r.actions.value, ["card 7"])

        r.model.board = Self.board(canPlay: false, selected: 7)
        await PlazaChipTablePanelTests.settle()
        XCTAssertEqual(r.panel.hit(CGPoint(x: seven.midX, y: seven.midY)), PlazaPanelHit(action: "table", index: nil), "no card once mine is played")
        var away = Self.board(canPlay: false, selected: 7)
        away.seats[0].state = .away
        r.model.board = away
        await PlazaChipTablePanelTests.settle()
        XCTAssertEqual(r.panel.hit(CGPoint(x: seven.midX, y: seven.midY)), PlazaPanelHit(action: "card", index: 7), "an away seat's card sends the return")

        // During one reveal's motion everything is the table.
        let m = Rig(viewport: wide, board: Self.board(kind: "reveal", revealed: 3))
        await PlazaChipTablePanelTests.settle()
        m.model.board = Self.board(kind: "reveal", revealed: 4)
        await PlazaChipTablePanelTests.settle()
        XCTAssertTrue(m.panel.isAnimating)
        let card = try XCTUnwrap(m.panel.placed.items.first { $0.kind == .handCard }).frame
        XCTAssertEqual(m.panel.hit(CGPoint(x: card.midX, y: card.midY)), PlazaPanelHit(action: "table", index: nil))
    }

    func testANarrowHandKeepsThePictureOnTheSelectedCardOnly() async throws {
        let r = Rig(viewport: narrow, scale: 2, board: Self.board(selected: 7), pictures: true)
        r.panel.prefetch(cards: Array(1...15))
        await PlazaChipTablePanelTests.settle()
        _ = r.panel.render(scale: 2, viewport: narrow, graphics: PlatformPlaza.graphics)
        let cards = r.panel.placed.items.filter { $0.kind == .handCard }
        let narrowCards = cards.filter { $0.frame.width < PlazaAuctionTablePanel.pictureWidth }
        XCTAssertFalse(narrowCards.isEmpty, "the smallest window has narrow cards")
        for card in cards {
            let n = Int(card.text) ?? 0, shows = r.panel.placed.handPictures.contains(n)
            XCTAssertEqual(shows, card.frame.width >= PlazaAuctionTablePanel.pictureWidth || n == 7, "card \(n) of width \(card.frame.width)")
        }
        XCTAssertTrue(r.panel.placed.handPictures.contains(7))
    }

    // MARK: the middle

    func testTheResultFitsAndKeepsTheCloseHint() async throws {
        let l = L(.ko), close = "스페이스나 Esc로 닫기"
        for viewport in [narrow, wide] {
            for scale: CGFloat in [1, 2] {
                for (engine, graphics) in engines() {
                    let tag = "\(Int(viewport.width)) @\(scale) \(engine)"
                    var board = Self.resultBoard()
                    if case .result(var lines) = board.center { lines.insert("", at: 3); board.center = .result(lines: lines) }   // an empty line is left out
                    let r = Rig(viewport: viewport, scale: scale, board: board)
                    _ = r.panel.render(scale: scale, viewport: viewport, graphics: graphics)
                    let layout = try XCTUnwrap(r.panel.placed.layout, tag)
                    let rows = r.panel.placed.items.filter { $0.kind == .plateHead || $0.kind == .plateRow }
                    XCTAssertEqual(rows.first?.text, l.plazaAuctionGameName, "the head is the whole name: \(tag)")
                    for (i, a) in rows.enumerated() {
                        XCTAssertTrue(PlazaTestGeometry.inside(a.frame, layout.result), "\(a.text) leaves the plate: \(tag)")
                        XCTAssertGreaterThanOrEqual(a.frame.width + 0.01, a.textWidth, "\(a.text) is cut: \(tag)")
                        for b in rows[(i + 1)...] { XCTAssertFalse(PlazaTestGeometry.overlaps(a.frame, b.frame), "\(a.text) overlaps \(b.text): \(tag)") }
                    }
                    XCTAssertTrue(rows.dropFirst().map(\.text).joined(separator: " ").hasSuffix(close), "the close hint is last and whole: \(tag)")
                    let text = rows.dropFirst().map(\.text).joined(separator: " ")
                    let shown = (1...6).filter { text.contains("\($0)등") }
                    XCTAssertEqual(shown, Array(1...(shown.last ?? 0)), "ranks are shed from the bottom: \(tag)")
                    if text.contains("빠진 점수 카드") { XCTAssertEqual(shown.count, 6, "the removed line shows only with every rank: \(tag)") }
                }
            }
        }
    }

    func testATwoPlayerResultKeepsTheRemovedCardsLineWhole() async throws {
        let l = L(.ko), close = l.plazaAuctionCloseHint
        let removed = l.plazaAuctionRemoved(points: [3, -2, 7], cards: [("하늘", [2, 5, 9]), ("지아", [1, 4, 15])])
        XCTAssertEqual(l.plazaAuctionHandLabel(card: 14, name: "딱충이", selected: true), "14 딱충이, 선택됨")
        for viewport in [narrow, wide] {
            for scale: CGFloat in [1, 2] {
                for (engine, graphics) in engines() {
                    let tag = "\(Int(viewport.width)) @\(scale) \(engine)"
                    let lines = ["하늘님이 이겼어요!", "1등 하늘 14점 · +13 +1", "2등 지아 3점 · +3", removed, close]
                    let r = Rig(viewport: viewport, scale: scale, board: Self.board(seats: 2, center: .result(lines: lines), canPlay: false, bar: nil))
                    _ = r.panel.render(scale: scale, viewport: viewport, graphics: graphics)
                    let rows = r.panel.placed.items.filter { $0.kind == .plateRow }
                    for a in rows { XCTAssertGreaterThanOrEqual(a.frame.width + 0.01, a.textWidth, "\(a.text) is cut: \(tag)") }
                    let text = rows.map(\.text).joined(separator: " ")
                    XCTAssertTrue(text.contains(removed), "the removed line reads whole, not shed or cut: \(tag): \(text)")
                    XCTAssertFalse(text.contains("…"), tag)
                }
            }
        }
    }

    func testTheCountdownFillsThePlate() async throws {
        let l = L(.ko)
        let r = Rig(viewport: narrow, board: Self.board(center: .countdown(3), canPlay: false, bar: nil))
        await PlazaChipTablePanelTests.settle()
        let rows = r.panel.placed.items.filter { $0.kind == .plateRow || $0.kind == .plateHead }
        XCTAssertEqual(rows.first?.text, l.plazaAuctionGameName)
        XCTAssertTrue(rows.contains { $0.text == "3" })
        XCTAssertEqual(rows.dropFirst().filter { $0.text != "3" }.map(\.text).joined(separator: " "), l.plazaAuctionPickGuide, "the note breaks at spaces only")
        XCTAssertNil(r.item(.pot), "the plate covers the middle")
    }

    func testGuideTextBreaksAtSpacesOnly() async throws {
        let event = "가나다라마바사님이 15 내고 +13 가져갔어요 · 12 꽝(지아, 민수)"
        var board = Self.board(seats: 6, kind: "reveal")
        board.center = .playing(pot: [6, 7], deckLeft: 8, event: event, line: "←→ 고르기 · ↑ 내기", reveal: nil)
        let r = Rig(viewport: narrow, scale: 2, board: board)
        await PlazaChipTablePanelTests.settle()
        let pieces = r.panel.placed.items.filter { $0.kind == .event }.map(\.text)
        XCTAssertFalse(pieces.isEmpty)
        XCTAssertEqual(pieces.joined(separator: " "), event, "every break falls at a space")
    }

    /// An away player's guide says the away note while an event is on the table, and no text is cut at any size: the note steps down (the full note,
    /// the short one, the shortest) to the first one the layout's guide row holds whole, with six seats at 600x372 and 960x640 in real and 1.5x text.
    func testTheAwayNoteReadsWholeInTheGuideNextToAnEvent() async throws {
        let l = L(.ko)
        let notes = [l.plazaAuctionAwayNote, l.plazaAuctionAwayNoteShort, l.plazaAuctionAwayNoteShortest]
        var chosen: [String: String] = [:]
        for (engine, graphics) in engines() {
            for viewport in [narrow, wide] {
                let tag = "\(engine) \(Int(viewport.width))"
                let layout = PlazaAuctionTableLayout.make(viewport: viewport, seats: 6, scale: 2, text: graphics.text, corner: nil)
                let table = PlazaTableText(graphics.text)
                let note = try XCTUnwrap(notes.first { layout.lineFits($0, text: table) }, "\(tag): even the shortest note does not fit")
                chosen[tag] = note
                var board = Self.board(seats: 6, kind: "reveal")
                board.center = .playing(pot: [6, 7], deckLeft: 8, event: "가나다님이 15 내고 +13 가져갔어요", line: note, reveal: nil)
                let r = Rig(viewport: viewport, scale: 2, board: board)
                await PlazaChipTablePanelTests.settle()
                _ = r.panel.render(scale: 2, viewport: viewport, graphics: graphics)
                let rows = r.panel.placed.items.filter { $0.kind == .line }
                XCTAssertEqual(rows.map(\.text).joined(separator: " "), note, "\(tag): the guide reads whole")
                XCTAssertFalse(rows.contains { $0.text.hasSuffix("…") }, "\(tag): no ellipsis")
                for row in rows { XCTAssertGreaterThanOrEqual(row.frame.width + 0.01, row.textWidth, "\(tag): \(row.text) is not cut") }
            }
        }
        XCTAssertEqual(chosen["real 600"], l.plazaAuctionAwayNote, "the full note where it fits")
        XCTAssertEqual(chosen["1.5x 600"], l.plazaAuctionAwayNoteShortest, "the shortest where only it fits")
    }

    func testThePotShowsItsSumWhenCardsAreCarried() async throws {
        let r = Rig(viewport: wide, board: Self.board(kind: "early"))
        await PlazaChipTablePanelTests.settle()
        XCTAssertEqual(r.item(.pot)?.text, "-3")
        XCTAssertNil(r.item(.carry))
        var board = Self.board(kind: "early")
        board.center = .playing(pot: [6, 7], deckLeft: 8, event: nil, line: "", reveal: nil)
        r.model.board = board
        await PlazaChipTablePanelTests.settle()
        XCTAssertEqual(r.item(.pot)?.text, "+7")
        XCTAssertEqual(r.panel.placed.items.filter { $0.kind == .carry }.map(\.text).joined(separator: " "), L(.ko).plazaAuctionCarried(sum: 13))
    }
}

private extension PlazaAuctionBoard.Center {
    var reveal: PlazaAuctionBoard.Reveal? { if case .playing(_, _, _, _, let r) = self { r } else { nil } }
}
