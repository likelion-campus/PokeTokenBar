import XCTest
@testable import PokeTokenBar

/// The chip pass table: when it shows, that nothing on it overlaps at any size, what a click does, the card's two faces, and when its
/// clock and its renders run.
@MainActor
final class PlazaChipTablePanelTests: XCTestCase {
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
    typealias Board = PlazaChipBoard
    private static let names = ["나", "지아", "민수", "하늘", "유진", "도윤", "서준", "예린"]

    // MARK: fixtures

    /// A board of `n` seats; seat 0 is me. `hands` are the cards each seat holds.
    static func board(seats n: Int = 5, names: [String]? = nil, hands: [[Int]]? = nil, card: Int = 21, pot: Int = 3, deckLeft: Int = 11, turn: Int? = 0,
                      mine: Board.Mine? = Board.Mine(canPass: true, pot: 3, scoreIfTaken: 51), bar: PlazaTableBar? = PlazaTableBar.make(left: 12),
                      chatOpen: Bool = false, note: String? = nil, center: Board.Center? = nil, step: Int = 4, last: Board.Last? = nil,
                      guide: String = "내 차례", event: String? = nil, states: [Int: Board.Seat.State] = [:], chips: Int = 9, scores: [Int]? = nil) -> Board {
        let seats = (0..<n).map { i in
            Board.Seat(id: "m\(i)", name: names?[i] ?? Self.names[i % Self.names.count], nameColor: PlazaColor(hex: 0xFF8A80),
                       mon: TeamMonSummary(speciesID: 25, isShiny: false, form: nil, speciesName: nil, gender: nil), chips: chips - i % 3,
                       cards: hands?[i] ?? (i == 0 ? [] : [4 + i]), score: scores?[i % scores!.count] ?? 22 + i, state: states[i] ?? .playing)
        }
        return Board(seats: seats, center: center ?? .playing(card: card, pot: pot, deckLeft: deckLeft, guide: guide, event: event), turn: turn, bar: bar,
                     mine: mine, chatOpen: chatOpen, note: note, step: step, last: last)
    }

    /// The cards of the three test hands: "early" (one each), "late" (24 cards spread over the seats) and "worst" (17 separate cards in seat `held`).
    static func hands(_ kind: String, seats n: Int, held: Int = 1) -> [[Int]] {
        switch kind {
        case "late":
            var out = Array(repeating: [Int](), count: n)
            for (k, card) in (3...26).enumerated() { out[(k * 5 + k / 3) % n].append(card) }
            return out
        case "worst":
            var out = Array(repeating: [Int](), count: n)
            out[held] = Array(stride(from: 3, through: 35, by: 2))
            return out
        default: return (0..<n).map { [4 + $0, 30 - $0] }
        }
    }

    /// Icons that answer every sprite and remember what was asked.
    @MainActor final class FakeIcons: PlazaIconSource {
        var asked: [Int?] = []
        var answers = true
        func cachedIcon(speciesID: Int?) -> PlazaImage? { nil }
        func icon(speciesID: Int?) async -> PlazaImage? { nil }
        func sprite(speciesID: Int?, shiny: Bool, form: PokemonForm?) async -> PlazaImage? {
            asked.append(speciesID)
            return answers ? PlazaImage(bitmap: PlazaBitmap(width: 8, height: 8, fill: PlazaRGBA(r: 200, g: 120, b: 40, a: 255))) : nil
        }
    }

    @MainActor final class Box<T> { var value: T; init(_ v: T) { value = v } }

    /// The panel in a HUD with a recording host and a clock nobody schedules: beats are driven by hand.
    @MainActor struct Rig {
        let model = PlazaChipModel()
        let chat = PlazaTableChatModel()
        let icons = FakeIcons()
        let clock = PlazaAnimationClock(interval: 1.0 / 30, schedule: { _, _ in {} })
        let panel: PlazaChipTablePanel
        let hud: PlazaHUD
        let host = RecordingPanelHost()
        let actions = Box<[String]>([])

        init(viewport: CGSize, scale: CGFloat = 2, reduceMotion: Bool = false, board: Board? = nil, pictures: Bool = false) {
            icons.answers = pictures
            panel = PlazaChipTablePanel(model: model, chat: chat, icons: icons, reduceMotion: { reduceMotion }, clock: clock)
            hud = PlazaHUD(panels: [panel])
            let actions = actions
            hud.onAction = { _, hit in actions.value.append(hit.action) }
            hud.setViewport(viewport, scale: scale)
            hud.host = host
            model.board = board
        }

        var renders: Int { hud.renderCounts[.chipTable] ?? 0 }

        func beat() async {
            clock.driveForTesting()
            await settle()
        }

        func mouse(_ kind: PlazaMouseEvent.Kind, _ at: CGPoint) -> Bool { hud.handleMouse(PlazaMouseEvent(kind: kind, location: at), in: .chipTable) }

        func item(_ kind: PlazaChipTablePanel.Placed.Kind) -> PlazaChipTablePanel.Placed.Item? { panel.placed.items.first { $0.kind == kind } }
    }

    /// The chat field's height the window really has: the body line plus 16 (the controller sets `chat.barHeight` from the log panel's `inputHeight`).
    static func barHeight(_ text: any PlazaTextEngine) -> CGFloat {
        let metrics = text.metrics(PlazaChatLogStyle.rowFont)
        return (metrics.ascender - metrics.descender).rounded() + 16
    }

    static func settle() async { for _ in 0..<20 { await Task.yield() } }

    // MARK: shown

    func testThePanelShowsOnlyWithABoard() async {
        let r = Rig(viewport: wide)
        XCTAssertFalse(r.panel.isVisible)
        XCTAssertNil(r.hud.layout(viewport: wide, scale: 2)[.chipTable])
        r.model.board = Self.board()
        XCTAssertTrue(r.panel.isVisible)
        XCTAssertEqual(r.hud.layout(viewport: wide, scale: 2)[.chipTable], CGRect(origin: .zero, size: wide), "it covers the window")
        await Self.settle()
        XCTAssertNotNil(r.host.drawings[.chipTable])
        r.model.board = nil
        XCTAssertFalse(r.panel.isVisible)
        await Self.settle()
        XCTAssertNil(r.host.drawings[.chipTable], "the host lets go of it")
    }

    // MARK: layout

    private func engines() -> [(String, any PlazaGraphics)] {
        [("real", PlatformPlaza.graphics), ("1.5x", PlazaBerryTablePanelTests.EnlargedGraphics(factor: 1.5))]
    }

    /// The corner the open field takes with the tallest log (3, 2, 1, 0 lines) that leaves the card, the bar and the guide alone: what the
    /// controller will pick.
    private func openCorner(_ viewport: CGSize, scale: CGFloat, graphics: any PlazaGraphics, seats n: Int) -> (corner: CGRect, logHeight: CGFloat) {
        let text = graphics.text
        let closed = PlazaChipTableLayout.make(viewport: viewport, seats: n, scale: scale, text: text, corner: nil)
        var best: (CGRect, CGFloat)?
        for lines in [3, 2, 1, 0] {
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
            if let corner = PlazaTableChat.corner(viewport: viewport, barHeight: PlazaChipTablePanelTests.barHeight(text), fieldOpen: true, logHeight: height), closed.cornerClearsCentre(corner) {
                best = (corner, height)
                break
            }
        }
        let bar = PlazaChipTablePanelTests.barHeight(text)
        return best ?? (PlazaTableChat.inputBar(viewport: viewport, barHeight: bar), 0)
    }

    /// Whether any two placed frames overlap, except a bubble over a tile (a bubble may cover a neighbour's tiles, §5.7).
    /// The turn seat's spotlight lies under its own sprite and name, and its plate behind its name: those pairs are meant to overlap.
    static func isTurnMarkOnItsSeat(_ a: PlazaChipTablePanel.Placed.Item, _ b: PlazaChipTablePanel.Placed.Item) -> Bool {
        let marks: [PlazaChipTablePanel.Placed.Kind] = [.spot, .namePlate], own: [PlazaChipTablePanel.Placed.Kind] = [.spot, .namePlate, .sprite, .name]
        return a.seat == b.seat && (marks.contains(a.kind) || marks.contains(b.kind)) && own.contains(a.kind) && own.contains(b.kind)
    }

    private func overlaps(_ items: [PlazaChipTablePanel.Placed.Item]) -> [String] {
        var found: [String] = []
        for (i, a) in items.enumerated() {
            for b in items[(i + 1)...] where PlazaTestGeometry.overlaps(a.frame, b.frame) {
                if (a.kind == .bubble && b.kind == .tile) || (a.kind == .tile && b.kind == .bubble) { continue }
                if Self.isTurnMarkOnItsSeat(a, b) { continue }
                found.append("\(a.kind) \(a.text) \(a.frame) / \(b.kind) \(b.text) \(b.frame)")
            }
        }
        return found
    }

    func testSevenSeatsHandsAndTheCentreNeverOverlap() async throws {
        for viewport in sweepViewports {
            for scale: CGFloat in [1, 2] {
                for (engine, graphics) in engines() {
                    for n in 2...7 {
                        for open in [false, true] {
                            var cases: [(String, [[Int]])] = [("early", Self.hands("early", seats: n)), ("late", Self.hands("late", seats: n)), ("scores", Self.hands("early", seats: n))]
                            for held in 0..<n { cases.append(("worst in \(held)", Self.hands("worst", seats: n, held: held))) }
                            let opened = open ? openCorner(viewport, scale: scale, graphics: graphics, seats: n) : nil
                            for (kind, hands) in cases {
                                let tag = "\(Int(viewport.width))x\(Int(viewport.height)) @\(scale) \(engine) n=\(n) \(open ? "open" : "closed") \(kind)"
                                // "scores": the real range of a game: -11 on the first card, -28, 203 (a hand of runs), and "if taken" the other way round.
                                let real = kind == "scores"
                                let r = Rig(viewport: viewport, scale: scale, board: Self.board(seats: n, hands: hands, mine: Board.Mine(canPass: true, pot: 3, scoreIfTaken: real ? 203 : 51), chatOpen: open,
                                                                                               scores: real ? [-28, -11, 203, 77, -5, 100, 9] : nil))
                                if let opened {
                                    r.chat.fieldOpen = true
                                    r.chat.barHeight = Self.barHeight(graphics.text)
                                    r.chat.logHeight = opened.logHeight
                                }
                                for i in 0..<n { r.chat.show("두 줄이 되고도 남는 아주 긴 말풍선입니다 두 줄이 되고도 남는 아주 긴 말풍선입니다", by: "m\(i)", at: 10) }
                                let drawing = r.panel.render(scale: scale, viewport: viewport, graphics: graphics)
                                XCTAssertFalse(drawing.layers.isEmpty, tag)
                                let placed = r.panel.placed
                                let layout = try XCTUnwrap(placed.layout, tag)
                                XCTAssertEqual(overlaps(placed.items), [], tag)
                                let window = CGRect(origin: .zero, size: viewport)
                                for item in placed.items {
                                    XCTAssertTrue(PlazaTestGeometry.inside(item.frame, window), "\(tag): \(item.kind) \(item.text) \(item.frame) leaves the window")
                                    XCTAssertGreaterThanOrEqual(item.frame.width + 0.01, item.textWidth, "\(tag): \(item.kind) \(item.text) is wider than its frame")
                                    let seatKinds: [PlazaChipTablePanel.Placed.Kind] = [.name, .chips, .score, .state]
                                    if seatKinds.contains(item.kind), let seat = item.seat {
                                        XCTAssertTrue(PlazaTestGeometry.inside(item.frame, layout.seats[seat].box), "\(tag): \(item.kind) \(item.text) \(item.frame) leaves the seat box \(layout.seats[seat].box)")
                                    }
                                    if [.mineChip, .mineScore, .mineNote].contains(item.kind) {
                                        XCTAssertTrue(PlazaTestGeometry.inside(item.frame, layout.mine), "\(tag): \(item.kind) \(item.text) \(item.frame) leaves mine \(layout.mine)")
                                    }
                                    if item.kind == .tile {   // the drawn number lies inside its tile
                                        let m = graphics.text.metrics(item.seat == 0 ? .plaza(.body) : .plaza(.small))
                                        XCTAssertGreaterThanOrEqual(item.frame.height + 0.01, (m.ascender - m.descender).rounded() + (item.seat == 0 ? 4 : 0), "\(tag): tile \(item.text) is shorter than its number")
                                    }
                                }
                                for bubble in placed.items where bubble.kind == .bubble {
                                    for (what, rect) in [("card", layout.card), ("bar", layout.bar), ("guide", layout.guide)] {
                                        XCTAssertFalse(PlazaTestGeometry.overlaps(bubble.frame, rect), "\(tag): a bubble meets the \(what)")
                                    }
                                    if let corner = opened?.corner { XCTAssertFalse(PlazaTestGeometry.overlaps(bubble.frame, corner), "\(tag): a bubble meets the field's corner") }
                                }
                                XCTAssertEqual(placed.items.filter { $0.kind == .bubble }.count + r.panel.unplaced.count, n, "\(tag): each bubble is placed or reported")
                                if let corner = opened?.corner {
                                    XCTAssertFalse(PlazaTestGeometry.overlaps(layout.mine, corner), "\(tag): the corner covers my chips")
                                    XCTAssertFalse(PlazaTestGeometry.overlaps(layout.seats[0].hand, corner), "\(tag): the corner covers my cards")
                                    for kind in [PlazaChipTablePanel.Placed.Kind.take, .pass] {
                                        if let button = placed.items.first(where: { $0.kind == kind }) {
                                            XCTAssertFalse(PlazaTestGeometry.overlaps(button.frame, corner), "\(tag): the corner covers the \(kind) button")
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// A hidden card on every seat (mine shown and the others face down in play, all shown at the result): nothing overlaps or is cut at any
    /// size, every face-down seat draws its "?" tile, and the seat labels say what is known of the card.
    func testHiddenCardsNeverOverlapAndTheSeatLabelsSayThem() async throws {
        for viewport in sweepViewports {
            for (engine, graphics) in engines() {
                for n in 2...7 {
                    for over in [false, true] {
                        // Three hands a board: the layout sweep has every hand in every seat; each render here is slow on Windows.
                        let cases: [(String, [[Int]])] = [("late", Self.hands("late", seats: n)), ("worst", Self.hands("worst", seats: n, held: n - 1)), ("none", Array(repeating: [], count: n))]
                        for (kind, hands) in cases {
                            let tag = "\(Int(viewport.width))x\(Int(viewport.height)) \(engine) n=\(n) \(over ? "result" : "play") \(kind)"
                            var board = Self.board(seats: n, hands: hands, center: over ? .result(lines: ["공동 1등", "끝"]) : nil)
                            for i in board.seats.indices {
                                let free = (3...35).filter { !hands[i].contains($0) }
                                board.seats[i].hidden = over || i == 0 ? .shown(free[free.count / 3]) : .faceDown
                            }
                            let r = Rig(viewport: viewport, scale: 2, board: board)
                            let drawing = r.panel.render(scale: 2, viewport: viewport, graphics: graphics)
                            let placed = r.panel.placed
                            XCTAssertEqual(overlaps(placed.items), [], tag)
                            let window = CGRect(origin: .zero, size: viewport)
                            for item in placed.items {
                                XCTAssertTrue(PlazaTestGeometry.inside(item.frame, window), "\(tag): \(item.kind) \(item.text) \(item.frame) leaves the window")
                                XCTAssertGreaterThanOrEqual(item.frame.width + 0.01, item.textWidth, "\(tag): \(item.kind) \(item.text) is wider than its frame")
                            }
                            for (i, seat) in board.seats.enumerated() {
                                let faceDown = seat.hidden == .faceDown
                                XCTAssertEqual(placed.items.contains { $0.kind == .tile && $0.seat == i && $0.text == "?" }, faceDown, "\(tag): seat \(i) draws its face-down tile")
                                let label = try XCTUnwrap(drawing.accessibility.first { $0.key == seat.id }?.label, tag)
                                switch seat.hidden {
                                case .faceDown?: XCTAssertTrue(label.hasSuffix(" · 숨긴 카드 1장"), "\(tag): \(label)")
                                case .shown(let card)?: XCTAssertTrue(label.hasSuffix(" · 숨긴 카드 \(card)"), "\(tag): \(label)")
                                case nil: XCTFail(tag)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// The hand's picture is keyed by what is drawn: the same tiles (labels and frames) with a card marked hidden, or taken, draw differently.
    func testTheHandPictureChangesWithTheHiddenMark() async throws {
        let hand = [12, 13, 14, 27, 28]
        let r = Rig(viewport: wide, board: Self.board(seats: 3, hands: [hand, [], []]))
        // The pictures themselves are returned and held to the end: an identity is only comparable while both objects live.
        func handImage(_ board: Board) throws -> PlazaImage {
            r.model.board = board
            let drawing = r.panel.render(scale: 2, viewport: wide, graphics: PlatformPlaza.graphics)
            let area = try XCTUnwrap(r.panel.placed.layout?.seats[0].hand)
            let images: [PlazaImage] = drawing.layers.compactMap { if case .image(let image, let frame) = $0, frame == area { image } else { nil } }
            return try XCTUnwrap(images.first)
        }
        let taken = try handImage(Self.board(seats: 3, hands: [hand, [], []]))
        let tiles = r.panel.placed.items.filter { $0.kind == .tile && $0.seat == 0 }.map { "\($0.text) \($0.frame)" }
        var marked = Self.board(seats: 3, hands: [[12, 13, 14, 27], [], []])
        marked.seats[0].hidden = .shown(28)
        let shown = try handImage(marked)
        XCTAssertEqual(r.panel.placed.items.filter { $0.kind == .tile && $0.seat == 0 }.map { "\($0.text) \($0.frame)" }, tiles, "same labels and frames")
        XCTAssertFalse(shown === taken, "the marked tile draws a new picture")
    }

    func testASeatWithoutAHiddenCardKeepsItsOldLabel() async throws {
        let r = Rig(viewport: wide, board: Self.board(seats: 3))
        let drawing = r.panel.render(scale: 2, viewport: wide, graphics: PlatformPlaza.graphics)
        let seat = try XCTUnwrap(r.model.board?.seats[1])
        XCTAssertEqual(drawing.accessibility.first { $0.key == seat.id }?.label, L(.ko).plazaChipSeatLabel(name: seat.name, chips: seat.chips, score: nil))
        XCTAssertEqual(r.panel.placed.items.filter { $0.text == "?" }.count, 0)
    }

    /// An away or a left seat says so in words, whole and inside its seat box, with its chip count whole beside or above it, at every size.
    func testAwayAndLeftSeatsKeepTheirWords() async throws {
        let l = L(.ko)
        for viewport in sweepViewports {
            for scale: CGFloat in [1, 2] {
                for (engine, graphics) in engines() {
                    for n in 2...7 {
                        for state in [Board.Seat.State.away, .left] {
                            let tag = "\(Int(viewport.width)) @\(scale) \(engine) n=\(n) \(state)"
                            let r = Rig(viewport: viewport, scale: scale, board: Self.board(seats: n, hands: Self.hands("early", seats: n), turn: nil, mine: nil, bar: nil, states: Dictionary(uniqueKeysWithValues: (1..<n).map { ($0, state) })))
                            _ = r.panel.render(scale: scale, viewport: viewport, graphics: graphics)
                            let layout = try XCTUnwrap(r.panel.placed.layout, tag)
                            for seat in 1..<n {
                                let box = layout.seats[seat].box
                                // The cells with no room: 600x372 under 1.5x text with 3, 5, 6 or 7 seats (4 fits) have a seat box 57 to 59 wide and 53 to 55 tall; the
                                // count ("×9", 30 wide) and even the short word (36) do not share a 57-wide row, and two rows need 63 height. The count stays.
                                let noRoom = viewport.width == 600 && engine == "1.5x" && (n == 3 || n >= 5)
                                if noRoom {
                                    XCTAssertNotNil(r.panel.placed.items.first { $0.kind == .chips && $0.seat == seat }, "\(tag) seat \(seat): the count stays")
                                    XCTAssertNil(r.panel.placed.items.first { $0.kind == .state && $0.seat == seat }, "\(tag) seat \(seat): the words are absent here (the pin fails when the cell starts to fit)")
                                    XCTAssertTrue(r.panel.placed.dimmed.contains(seat), "\(tag) seat \(seat): the seat is dimmed")
                                    continue
                                }
                                guard let words = r.panel.placed.items.first(where: { $0.kind == .state && $0.seat == seat }) else { XCTFail("\(tag) seat \(seat): the words are not drawn (box \(box))"); continue }
                                XCTAssertTrue([l.plazaChipAway, l.plazaChipAwayShort, l.plazaChipLeft].contains(words.text), "\(tag): \(words.text)")
                                XCTAssertTrue(PlazaTestGeometry.inside(words.frame, box), "\(tag) seat \(seat): \(words.text) \(words.frame) leaves \(box)")
                                XCTAssertGreaterThanOrEqual(words.frame.width + 0.01, words.textWidth, tag)
                                guard let count = r.panel.placed.items.first(where: { $0.kind == .chips && $0.seat == seat }) else { XCTFail("\(tag) seat \(seat): the chip count is not drawn"); continue }
                                XCTAssertTrue(PlazaTestGeometry.inside(count.frame, box), "\(tag) seat \(seat): the count \(count.frame) leaves \(box)")
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: the card

    func testTheCardFaceFallsBackToNumberAndBands() async throws {
        let l = L(.ko)
        let plain = Rig(viewport: wide, board: Self.board(card: 21, pot: 3))
        plain.model.names = [21: "깨비참"]
        await Self.settle()
        XCTAssertFalse(plain.panel.placed.cardShowsPicture, "no picture yet")
        var drawing = try XCTUnwrap(plain.host.drawings[.chipTable])
        XCTAssertEqual(drawing.accessibility.first { $0.label.hasPrefix("가운데 카드") }?.label, l.plazaChipCardLabel(card: 21, name: nil, chips: 3),
                       "without the picture the face and its label carry no name")
        let full = Rig(viewport: wide, board: Self.board(card: 21, pot: 3), pictures: true)
        full.model.names = [21: "깨비참"]
        full.panel.prefetch(cards: [21])
        await Self.settle()
        await Self.settle()
        XCTAssertTrue(full.panel.placed.cardShowsPicture)
        drawing = try XCTUnwrap(full.host.drawings[.chipTable])
        XCTAssertEqual(drawing.accessibility.first { $0.label.hasPrefix("가운데 카드") }?.label, l.plazaChipCardLabel(card: 21, name: "깨비참", chips: 3))
        // The number has air below the top band on a picture card, at both sizes; the number stays the largest thing on the card.
        for viewport in [narrow, wide] {
            let sized = Rig(viewport: viewport, board: Self.board(card: 21), pictures: true)
            sized.panel.prefetch(cards: [21])
            await Self.settle()
            await Self.settle()
            let placed = sized.panel.placed
            let band = try XCTUnwrap(placed.cardBandBottom), number = try XCTUnwrap(placed.cardNumber)
            XCTAssertTrue(placed.cardShowsPicture)
            XCTAssertGreaterThanOrEqual(number.minY - band + 0.5, number.height * PlazaChipTableLayout.cardNumberAir - 1, "\(Int(viewport.width)): the number hugs the band")
            XCTAssertGreaterThanOrEqual(number.height, PlatformPlaza.graphics.text.metrics(.plaza(.body)).ascender - PlatformPlaza.graphics.text.metrics(.plaza(.body)).descender - 1)
        }
        XCTAssertEqual(full.icons.asked.compactMap { $0 }.filter { $0 == 21 }.count, 1, "the Pokémon of card 21 is asked for once")
        let again = Rig(viewport: wide)
        again.panel.prefetch(cards: [4, 5, 4, 6])
        await Self.settle()
        XCTAssertEqual(again.icons.asked.compactMap { $0 }.sorted(), [4, 5, 6], "each card's Pokémon once")
    }

    func testThePotShowsZeroAndTheDeckCountsDown() async throws {
        let l = L(.ko)
        let r = Rig(viewport: wide, board: Self.board(pot: 0, deckLeft: 11))
        await Self.settle()
        XCTAssertEqual(r.item(.pot)?.text, l.plazaChipCount(0), "an empty pot still shows ×0")
        XCTAssertEqual(r.item(.deck)?.text, l.plazaChipDeckLeft(11))
        r.model.board = Self.board(pot: 7, deckLeft: 10)
        await Self.settle()
        XCTAssertEqual(r.item(.pot)?.text, l.plazaChipCount(7))
        XCTAssertEqual(r.item(.deck)?.text, l.plazaChipDeckLeft(10))
    }

    // MARK: cost

    func testTheBarRedrawsOnlyWhenASegmentGoesOut() async throws {
        let r = Rig(viewport: wide, board: Self.board(bar: PlazaTableBar.make(left: 15)))
        await Self.settle()
        XCTAssertEqual(r.renders, 1)
        for _ in 0..<10 { r.model.board = Self.board(bar: PlazaTableBar.make(left: 15)) }
        await Self.settle()
        XCTAssertEqual(r.renders, 1, "ten updates of the same bar render nothing more")
        r.model.board = Self.board(bar: PlazaTableBar.make(left: 14))
        await Self.settle()
        XCTAssertEqual(r.renders, 2, "a segment went out: one render")
        XCTAssertNotNil(r.item(.bar))
        r.model.board = Self.board(bar: nil)
        await Self.settle()
        XCTAssertEqual(r.renders, 3)
        XCTAssertNil(r.item(.bar), "no bar draws no segments")
        XCTAssertFalse(r.panel.isAnimating, "the bar never runs the clock")
        r.hud.isRendering = false
        r.model.board = Self.board(bar: PlazaTableBar.make(left: 9))
        await Self.settle()
        XCTAssertEqual(r.renders, 3, "a plaza that is not drawing renders nothing")
        XCTAssertFalse(r.panel.isAnimating)
    }

    func testAHiddenTableCostsNothing() async throws {
        let r = Rig(viewport: wide)
        await Self.settle()
        XCTAssertEqual(r.renders, 0)
        r.model.names = [21: "깨비참"]
        r.model.chip = PlazaImage(bitmap: PlazaBitmap(width: 4, height: 4, fill: PlazaRGBA(r: 255, g: 215, b: 0, a: 255)))
        r.chat.show("안녕", by: "m1", at: 10)
        await Self.settle()
        XCTAssertEqual(r.renders, 0, "a name, a chip picture or a bubble for no board renders nothing")
        XCTAssertFalse(r.panel.isAnimating)
        r.panel.prefetch(cards: [4])
        await Self.settle()
        XCTAssertEqual(r.renders, 0, "a sprite arriving for no board renders nothing")
    }

    // MARK: the chip

    /// Whether any pixel of colour `c` in the drawn layers lies inside `frame` (top-left points).
    private func draws(_ c: PlazaRGBA, in frame: CGRect, _ drawing: PlazaPanelDrawing?) -> Bool {
        for layer in drawing?.layers ?? [] {
            guard case .image(let image, let at) = layer else { continue }
            let bitmap = image.pixels
            for y in 0..<bitmap.height {
                for x in 0..<bitmap.width where bitmap[x, y] == c {
                    let p = CGPoint(x: at.minX + (CGFloat(x) + 0.5) / CGFloat(bitmap.width) * at.width, y: at.minY + (CGFloat(y) + 0.5) / CGFloat(bitmap.height) * at.height)
                    if frame.contains(p) { return true }
                }
            }
        }
        return false
    }

    func testThePotASeatAndMyBlockDrawTheItemPictureOrTheDiscBefore() async throws {
        let picture = PlazaRGBA(r: 255, g: 0, b: 255, a: 255), disc = PlazaRGBA(r: 0xF0, g: 0xB4, b: 0x29, a: 255)
        XCTAssertEqual(PlazaChip.art, .item(PlazaChip.chipItem))
        for viewport in [narrow, wide] {
            for fetched in [true, false] {
                var board = Self.board(seats: 5, pot: 3)
                board.seats[1].chips = 9
                board.seats[0].chips = 6
                let r = Rig(viewport: viewport, board: board)
                if fetched { r.model.chip = PlazaImage(bitmap: PlazaBitmap(width: 8, height: 8, fill: picture)) }
                await Self.settle()
                let drawing = r.host.drawings[.chipTable]
                let frames: [(String, CGRect)] = [("pot", try XCTUnwrap(r.item(.pot)).frame), ("seat", try XCTUnwrap(r.panel.placed.items.first { $0.kind == .chips && $0.seat == 1 }).frame),
                                                  ("mine", try XCTUnwrap(r.item(.mineChip)).frame)]
                for (name, frame) in frames {
                    let tag = "\(Int(viewport.width)) \(fetched ? "picture" : "no picture") \(name)"
                    XCTAssertEqual(draws(picture, in: frame, drawing), fetched, tag)
                    XCTAssertEqual(draws(disc, in: frame, drawing), !fetched, "\(tag): the disc is the fallback only")
                }
            }
        }
    }

    func testTheChipPictureSwapsExactlyTheOutline() async {
        XCTAssertEqual(PlazaChip.chipItem, "relic-copper")
        XCTAssertEqual(PlazaChip.chipOutline.map { [$0.from.r, $0.from.g, $0.from.b, $0.to.r, $0.to.g, $0.to.b] }, [[49, 49, 49, 86, 62, 20]])
        let outline = PlazaRGBA(r: 49, g: 49, b: 49, a: 255), body = PlazaRGBA(r: 206, g: 148, b: 49, a: 255), other = PlazaRGBA(r: 66, g: 66, b: 66, a: 255)
        var bitmap = PlazaBitmap(width: 6, height: 6)   // transparent border
        for y in 1...4 { for x in 1...4 { bitmap[x, y] = (x == 1 || x == 4 || y == 1 || y == 4) ? outline : body } }
        bitmap[2, 2] = other
        let made = PlazaChip.chipPicture(PlazaImage(bitmap: bitmap))?.pixels
        XCTAssertEqual(made?.width, 4, "trimmed to what shows")
        XCTAssertEqual(made?.height, 4)
        let swapped = PlazaRGBA(r: 86, g: 62, b: 20, a: 255)
        for y in 0..<4 { for x in 0..<4 {
            let edge = x == 0 || x == 3 || y == 0 || y == 3
            XCTAssertEqual(made?[x, y], edge ? swapped : ((x, y) == (1, 1) ? other : body), "pixel \(x),\(y)")
        } }
        XCTAssertNil(PlazaChip.chipPicture(PlazaImage(bitmap: PlazaBitmap(width: 3, height: 3))), "an empty picture makes no chip")
    }

    // MARK: buttons

    func testTheButtonsTakeAClickAndPassIsOffAtZeroChips() async throws {
        let r = Rig(viewport: wide, board: Self.board())
        await Self.settle()
        let take = try XCTUnwrap(r.item(.take)).frame, pass = try XCTUnwrap(r.item(.pass)).frame
        let takeAt = CGPoint(x: take.midX, y: take.midY), passAt = CGPoint(x: pass.midX, y: pass.midY)
        XCTAssertEqual(r.panel.hit(takeAt), PlazaPanelHit(action: "take", index: nil))
        XCTAssertEqual(r.panel.hit(passAt), PlazaPanelHit(action: "pass", index: nil))
        XCTAssertTrue(r.mouse(.down, takeAt))
        XCTAssertEqual(r.actions.value, [], "a button acts on the click, not on the press")
        XCTAssertTrue(r.mouse(.up, takeAt))
        XCTAssertEqual(r.actions.value, ["take"])
        XCTAssertTrue(r.mouse(.down, takeAt))
        XCTAssertTrue(r.mouse(.up, CGPoint(x: 6, y: 6)))
        XCTAssertEqual(r.actions.value, ["take"], "down on take and up outside reach nothing")
        XCTAssertTrue(r.mouse(.down, passAt))
        XCTAssertTrue(r.mouse(.up, passAt))
        XCTAssertEqual(r.actions.value, ["take", "pass"])
        let buttons = try XCTUnwrap(r.host.drawings[.chipTable]).accessibility.filter { $0.role == .button }
        XCTAssertEqual(buttons.compactMap(\.action?.action).sorted(), ["pass", "take"])

        let none = Rig(viewport: wide, board: Self.board(mine: Board.Mine(canPass: false, pot: 3, scoreIfTaken: 51)))
        await Self.settle()
        let off = try XCTUnwrap(none.item(.pass)).frame
        XCTAssertEqual(none.panel.hit(CGPoint(x: off.midX, y: off.midY)), PlazaPanelHit(action: "table", index: nil), "pass is off at zero chips")
        XCTAssertTrue(none.mouse(.down, CGPoint(x: off.midX, y: off.midY)))
        XCTAssertTrue(none.mouse(.up, CGPoint(x: off.midX, y: off.midY)))
        XCTAssertEqual(none.actions.value, ["table"])
        let passItem = try XCTUnwrap(try XCTUnwrap(none.host.drawings[.chipTable]).accessibility.first { $0.action?.action == "pass" })
        XCTAssertFalse(passItem.isEnabled, "VoiceOver hears it as not enabled")

        let idle = Rig(viewport: wide, board: Self.board(mine: nil))
        await Self.settle()
        XCTAssertNil(idle.item(.take), "no buttons off my turn")
        XCTAssertNil(idle.item(.pass))
        XCTAssertEqual(idle.panel.hit(takeAt), PlazaPanelHit(action: "table", index: nil))
    }

    func testTheChatOpenHintShowsBesideTheButtons() async throws {
        let hint = L(.ko).plazaChipChatOpenHint
        let closed = Rig(viewport: wide, board: Self.board(chatOpen: false))
        await Self.settle()
        XCTAssertNil(closed.item(.hint))
        let open = Rig(viewport: wide, board: Self.board(chatOpen: true))
        open.chat.fieldOpen = true
        open.chat.barHeight = Self.barHeight(PlatformPlaza.graphics.text)
        await Self.settle()
        XCTAssertEqual(open.item(.hint)?.text, hint)
    }

    // MARK: names

    func testLongAndEmojiNamesStayInsideTheirSeat() async throws {
        for names in [Array(repeating: "가나다라마바사아자차카타파하", count: 7), Array(repeating: "🐱🐶🦊🐻🐼🐨🐯🦁", count: 7)] {
            let r = Rig(viewport: narrow, scale: 2, board: Self.board(seats: 7, names: names, turn: nil))
            await Self.settle()
            let layout = try XCTUnwrap(r.panel.placed.layout)
            let drawn = r.panel.placed.items.filter { $0.kind == .name }
            XCTAssertEqual(drawn.count, 7)
            for item in drawn {
                let seat = try XCTUnwrap(item.seat)
                XCTAssertTrue(PlazaTestGeometry.inside(item.frame, layout.seats[seat].box), "seat \(seat): the name's frame \(item.frame) is inside the box \(layout.seats[seat].box)")
                XCTAssertTrue(item.text.hasSuffix("…"), "seat \(seat): \(item.text)")
                XCTAssertLessThan(item.text.count, names[seat].count + 1)
            }
            let drawing = try XCTUnwrap(r.host.drawings[.chipTable])
            for (i, seat) in (try XCTUnwrap(r.model.board)).seats.enumerated() {
                XCTAssertTrue(drawing.accessibility.contains { $0.label == L(.ko).plazaChipSeatLabel(name: names[i], chips: seat.chips, score: i == 0 ? seat.score : nil) },
                              "VoiceOver reads the whole name of seat \(i)")
            }
        }
    }

    /// While the game runs only my own points show (the user's call on 2026-12-02): an opponent's seat has its chips on one row and nothing about
    /// its points, on screen or for VoiceOver. The result at the end still lists everyone's.
    func testOpponentSeatsShowNoPoints() async throws {
        for viewport in sweepViewports {
            for (engine, graphics) in engines() {
                for n in 2...7 {
                    let tag = "\(Int(viewport.width))x\(Int(viewport.height)) \(engine) n=\(n)"
                    let r = Rig(viewport: viewport, board: Self.board(seats: n))
                    let drawing = r.panel.render(scale: 2, viewport: viewport, graphics: graphics)
                    let placed = r.panel.placed
                    let layout = try XCTUnwrap(placed.layout, tag)
                    XCTAssertEqual(placed.items.filter { $0.kind == .score }.map(\.text), [], tag)
                    XCTAssertFalse(placed.items.filter { $0.kind == .mineScore }.isEmpty, "\(tag): my own points stay")
                    for item in placed.items where item.kind == .chips {
                        let seat = try XCTUnwrap(item.seat, tag)
                        XCTAssertEqual(item.frame.maxY, layout.seats[seat].box.maxY, accuracy: 0.01, "\(tag): seat \(seat) keeps no empty row under its chips")
                    }
                    let board = try XCTUnwrap(r.model.board)
                    for (i, seat) in board.seats.enumerated().dropFirst() {
                        let label = try XCTUnwrap(drawing.accessibility.first { $0.key == seat.id }?.label, "\(tag): seat \(i)")
                        XCTAssertEqual(label, L(.ko).plazaChipSeatLabel(name: seat.name, chips: seat.chips, score: nil), tag)
                        XCTAssertFalse(label.contains(L(.ko).plazaChipPoints(seat.score)), "\(tag): seat \(i) reads no points")
                    }
                }
            }
        }
    }

    /// No number is ever cut: only a name may end with "…". My score breaks in two or turns compact before it would be cut.
    func testNumbersAreNeverEllipsised() async throws {
        for viewport in [narrow, mid] {
            for (engine, graphics) in engines() {
                for n in [2, 7] {
                    let tag = "\(Int(viewport.width)) \(engine) n=\(n)"
                    let r = Rig(viewport: viewport, scale: 2, board: Self.board(seats: n, hands: Self.hands("early", seats: n), note: "칩이 없어요 · 곧 자동으로 가져가요"))
                    _ = r.panel.render(scale: 2, viewport: viewport, graphics: graphics)
                    let numbers = r.panel.placed.items.filter { [.chips, .score, .state, .pot, .bar, .seconds, .tile, .mineChip, .mineScore, .take, .pass].contains($0.kind) }
                    for item in numbers { XCTAssertFalse(item.text.contains("…"), "\(tag): \(item.kind) \(item.text) is cut") }
                    let mine = r.panel.placed.items.filter { $0.kind == .mineScore }.map(\.text).joined(separator: " ")
                    XCTAssertTrue(mine.contains("22"), "\(tag): my score shows: \(mine)")
                    let chips = r.panel.placed.items.filter { $0.kind == .chips }
                    XCTAssertEqual(chips.count, n - 1, "\(tag): every opponent's chip count shows")
                    for c in chips { XCTAssertTrue(c.text.hasPrefix("×"), "\(tag): \(c.text)") }
                }
            }
        }
        let wideRig = Rig(viewport: narrow, scale: 2, board: Self.board(seats: 2, hands: Self.hands("early", seats: 2)))
        _ = wideRig.panel.render(scale: 2, viewport: narrow, graphics: PlatformPlaza.graphics)
        let score = wideRig.panel.placed.items.filter { $0.kind == .mineScore }.map(\.text)
        XCTAssertTrue(score.joined(separator: " ").contains("51"), "at the real size the 'if taken' half shows: \(score)")
    }

    // MARK: motion

    private func beats(_ seconds: TimeInterval, _ r: Rig) -> Int { Int((seconds / r.clock.interval).rounded(.up)) }

    func testAMoveAnimatesOnlyOneStepAndOnlyWithMotion() async throws {
        let r = Rig(viewport: wide, board: Self.board(step: 4))
        await Self.settle()
        XCTAssertFalse(r.panel.isAnimating, "the first board of a game is a start, not a step")
        let pass = Board.Last(seat: 1, take: false, chips: 0, step: 5)
        r.model.board = Self.board(step: 5, last: pass)
        await Self.settle()
        XCTAssertTrue(r.panel.isAnimating, "a pass is one step")
        var steps = beats(PlazaChip.passAnimation, r)
        for _ in 0..<(steps - 1) {
            await r.beat()
            XCTAssertTrue(r.panel.isAnimating)
        }
        await r.beat()
        XCTAssertFalse(r.panel.isAnimating, "a pass stops after passAnimation of beats")

        var hands = Self.hands("early", seats: 5)
        hands[2].append(21)
        r.model.board = Self.board(hands: hands, card: 22, pot: 0, step: 6, last: Board.Last(seat: 2, take: true, chips: 3, step: 6))
        await Self.settle()
        XCTAssertTrue(r.panel.isAnimating, "a take is one step")
        steps = beats(PlazaChip.restSeconds, r)
        for _ in 0..<(steps - 1) {
            await r.beat()
            XCTAssertTrue(r.panel.isAnimating)
        }
        await r.beat()
        XCTAssertFalse(r.panel.isAnimating, "a take stops after restSeconds of beats")

        let before = r.renders
        r.model.board = Self.board(step: 9, last: Board.Last(seat: 1, take: false, chips: 0, step: 9))
        await Self.settle()
        XCTAssertFalse(r.panel.isAnimating, "a jump of three is a catch-up")
        XCTAssertEqual(r.renders, before + 1, "it renders once")

        let calm = Rig(viewport: wide, reduceMotion: true, board: Self.board(step: 4))
        await Self.settle()
        let calmBefore = calm.renders
        calm.model.board = Self.board(step: 5, last: pass)
        await Self.settle()
        XCTAssertFalse(calm.panel.isAnimating, "Reduce Motion runs no clock")
        XCTAssertEqual(calm.renders, calmBefore + 1)
        calm.model.board = Self.board(hands: hands, card: 22, pot: 0, step: 6, last: Board.Last(seat: 2, take: true, chips: 3, step: 6))
        await Self.settle()
        XCTAssertFalse(calm.panel.isAnimating)
        XCTAssertEqual(calm.renders, calmBefore + 2)
    }

    /// A click on a button while a take flies (here mine; the guard is the same for a teammate's, the next card is not shown yet either) reaches
    /// nothing; afterwards it takes.
    func testNoButtonAnswersWhileATakeFlies() async throws {
        var hands = Self.hands("early", seats: 3)
        let r = Rig(viewport: wide, board: Self.board(seats: 3, hands: hands, step: 4))
        await Self.settle()
        hands[0].append(21)
        r.model.board = Self.board(seats: 3, hands: hands, card: 22, pot: 0, step: 5, last: Board.Last(seat: 0, take: true, chips: 3, step: 5))
        await Self.settle()
        XCTAssertTrue(r.panel.isAnimating)
        let take = try XCTUnwrap(r.item(.take)).frame, pass = try XCTUnwrap(r.item(.pass)).frame
        let takeAt = CGPoint(x: take.midX, y: take.midY), passAt = CGPoint(x: pass.midX, y: pass.midY)
        XCTAssertEqual(r.panel.hit(takeAt), PlazaPanelHit(action: "table", index: nil), "no take while the card flies")
        XCTAssertEqual(r.panel.hit(passAt), PlazaPanelHit(action: "table", index: nil), "no pass either")
        XCTAssertTrue(r.mouse(.down, takeAt))
        XCTAssertTrue(r.mouse(.up, takeAt))
        XCTAssertEqual(r.actions.value, ["table"], "a full click on the take button reaches nothing")
        for _ in 0..<beats(PlazaChip.restSeconds, r) { await r.beat() }
        XCTAssertFalse(r.panel.isAnimating)
        XCTAssertEqual(r.panel.hit(takeAt), PlazaPanelHit(action: "take", index: nil), "after the motion the button takes")
        // Under Reduce Motion there is no flight: the controller's `mine` stays nil until the turn starts, and a nil `mine` offers nothing.
        let calm = Rig(viewport: wide, reduceMotion: true, board: Self.board(seats: 3, hands: hands, step: 4))
        await Self.settle()
        calm.model.board = Self.board(seats: 3, hands: hands, card: 22, pot: 0, mine: nil, step: 5, last: Board.Last(seat: 0, take: true, chips: 3, step: 5))
        await Self.settle()
        XCTAssertFalse(calm.panel.isAnimating)
        XCTAssertEqual(calm.panel.hit(takeAt), PlazaPanelHit(action: "table", index: nil))
    }

    func testABeatNobodyDrewEndsTheClock() async throws {
        let r = Rig(viewport: wide, board: Self.board(step: 4))
        await Self.settle()
        r.model.board = Self.board(step: 5, last: Board.Last(seat: 1, take: false, chips: 0, step: 5))
        await Self.settle()
        XCTAssertTrue(r.panel.isAnimating)
        r.hud.isRendering = false
        r.clock.driveForTesting()
        r.clock.driveForTesting()
        XCTAssertFalse(r.panel.isAnimating, "a plaza that is not drawing runs no clock")
    }

    // MARK: whose turn it is

    /// The seat whose turn it is, and only that one, stands in a spotlight under its sprite with its name on a plate; no seat has either with no
    /// turn or before the first card.
    func testTheTurnSeatStandsInASpotlightWithItsNameOnAPlate() async throws {
        for viewport in sweepViewports {
            for (engine, graphics) in engines() {
                for n in 2...7 {
                    for turn in [0, n - 1] {
                        let tag = "\(Int(viewport.width))x\(Int(viewport.height)) \(engine) n=\(n) turn=\(turn)"
                        let r = Rig(viewport: viewport, reduceMotion: true, board: Self.board(seats: n, turn: turn, mine: turn == 0 ? Board.Mine(canPass: true, pot: 3, scoreIfTaken: 51) : nil))
                        _ = r.panel.render(scale: 2, viewport: viewport, graphics: graphics)
                        let placed = r.panel.placed
                        let layout = try XCTUnwrap(placed.layout, tag)
                        let spots = placed.items.filter { $0.kind == .spot }, plates = placed.items.filter { $0.kind == .namePlate }
                        XCTAssertEqual(spots.map(\.seat), [turn], tag)
                        XCTAssertEqual(plates.map(\.seat), [turn], tag)
                        let box = layout.seats[turn].box
                        let sprite = try XCTUnwrap(placed.items.first { $0.kind == .sprite && $0.seat == turn }, tag).frame
                        let name = try XCTUnwrap(placed.items.first { $0.kind == .name && $0.seat == turn }, tag).frame
                        let spot = try XCTUnwrap(spots.first, tag).frame, plate = try XCTUnwrap(plates.first, tag).frame
                        XCTAssertTrue(spot.minY < sprite.maxY && spot.maxY > sprite.maxY, "\(tag): the spotlight is under the sprite's feet")
                        XCTAssertEqual(spot.midX, sprite.midX, accuracy: 1, tag)
                        XCTAssertTrue(PlazaTestGeometry.inside(name, plate), "\(tag): the plate holds the whole name")
                        XCTAssertTrue(PlazaTestGeometry.inside(plate, box), "\(tag): and stays in its seat")
                        XCTAssertTrue(PlazaTestGeometry.inside(spot, box, tolerance: 0.51), "\(tag): the spotlight too")
                    }
                }
            }
        }
        let none = Rig(viewport: wide, board: Self.board(turn: nil, mine: nil))
        await Self.settle()
        XCTAssertTrue(none.panel.placed.items.filter { $0.kind == .spot || $0.kind == .namePlate }.isEmpty, "nobody's turn (a rest)")
        let countdown = Rig(viewport: wide, board: Self.board(turn: 0, mine: nil, center: .countdown(2)))
        await Self.settle()
        XCTAssertTrue(countdown.panel.placed.items.filter { $0.kind == .spot || $0.kind == .namePlate }.isEmpty, "before the first card")
        XCTAssertFalse(countdown.panel.pulse.isRunning)
    }

    /// The spotlight breathes on its own slow clock: a beat changes the spotlight's picture and nothing else on the table, and the motion clock
    /// stays off.
    func testTheSpotlightBreathesOnItsOwnClock() async throws {
        let r = Rig(viewport: wide, board: Self.board(seats: 5, turn: 2, mine: nil))
        await Self.settle()
        XCTAssertTrue(r.panel.pulse.isRunning)
        XCTAssertEqual(r.panel.pulse.interval, PlazaChip.turnPulseBeat)
        XCTAssertFalse(r.panel.isAnimating, "the pulse is not the motion clock")
        XCTAssertGreaterThanOrEqual(PlazaChip.turnPulseBeat, 0.2, "at most five draws a second")
        XCTAssertEqual(PlazaChip.turnPulse.first, 1, "the still spotlight is the full one")
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(PlazaChip.turnPulse.min()), 0.5, "it dims, it never goes out")
        func images() -> [ObjectIdentifier] {
            r.host.drawings[.chipTable]?.layers.compactMap { if case .image(let image, _) = $0 { ObjectIdentifier(image) } else { nil } } ?? []
        }
        var levels = [r.item(.spot)?.text]
        var before = images()
        for k in 1...PlazaChip.turnPulse.count {
            let renders = r.renders
            r.panel.pulse.driveForTesting()
            await Self.settle()
            XCTAssertEqual(r.renders, renders + 1, "beat \(k): one render")
            levels.append(r.item(.spot)?.text)
            let after = images()
            XCTAssertEqual(after.count, before.count, "beat \(k)")
            XCTAssertEqual(zip(before, after).filter { $0 != $1 }.count, 1, "beat \(k): only the spotlight was drawn again")
            before = after
        }
        XCTAssertEqual(levels, (PlazaChip.turnPulse + [PlazaChip.turnPulse[0]]).map { "\($0)" }, "one level a beat, then round again")

        // The turn goes on to another seat: the pulse keeps its beat; nobody's turn stops it; a turn starts it again; no board stops it.
        r.model.board = Self.board(seats: 5, turn: 3, mine: nil, step: 5)
        await Self.settle()
        XCTAssertTrue(r.panel.pulse.isRunning)
        XCTAssertEqual(r.panel.placed.items.filter { $0.kind == .spot }.map(\.seat), [3])
        r.model.board = Self.board(seats: 5, turn: nil, mine: nil, step: 6)
        await Self.settle()
        XCTAssertFalse(r.panel.pulse.isRunning, "a rest: nobody to light")
        r.model.board = Self.board(seats: 5, turn: 0, step: 6)
        await Self.settle()
        XCTAssertTrue(r.panel.pulse.isRunning)
        r.model.board = nil
        await Self.settle()
        XCTAssertFalse(r.panel.pulse.isRunning, "the table closed")
    }

    func testReduceMotionKeepsTheSpotlightStill() async throws {
        let calm = Rig(viewport: wide, reduceMotion: true, board: Self.board(seats: 5, turn: 2, mine: nil))
        await Self.settle()
        XCTAssertFalse(calm.panel.pulse.isRunning, "Reduce Motion runs no pulse")
        XCTAssertEqual(calm.item(.spot)?.text, "\(PlazaChip.turnPulse[0])", "the spotlight is there, full")
        let renders = calm.renders
        calm.panel.pulse.driveForTesting()
        await Self.settle()
        XCTAssertEqual(calm.renders, renders)
        calm.model.board = Self.board(seats: 5, turn: 3, mine: nil, step: 5)
        await Self.settle()
        XCTAssertFalse(calm.panel.pulse.isRunning)
        XCTAssertEqual(calm.panel.placed.items.filter { $0.kind == .spot }.map(\.seat), [3])
    }

    /// A plaza that is not drawing stops the pulse within two beats, a new board does not start it, and the next render does.
    func testAPulseNobodyDrewStopsUntilTheNextRender() async throws {
        let r = Rig(viewport: wide, board: Self.board(seats: 5, turn: 2, mine: nil))
        await Self.settle()
        XCTAssertTrue(r.panel.pulse.isRunning)
        r.hud.isRendering = false
        r.panel.pulse.driveForTesting()
        r.panel.pulse.driveForTesting()
        XCTAssertFalse(r.panel.pulse.isRunning, "a plaza that is not drawing runs no pulse")
        r.model.board = Self.board(seats: 5, turn: 2, mine: nil, bar: PlazaTableBar.make(left: 11))
        await Self.settle()
        XCTAssertFalse(r.panel.pulse.isRunning, "the bar's next second does not start it")
        r.hud.isRendering = true
        await Self.settle()
        XCTAssertTrue(r.panel.pulse.isRunning, "drawn again: it breathes again")
    }

    func testABubbleRendersAndCostsNoClock() async throws {
        let r = Rig(viewport: wide, board: Self.board(seats: 4))
        await Self.settle()
        let before = r.renders
        r.chat.show("안녕하세요", by: "m1", at: 10)
        await Self.settle()
        XCTAssertEqual(r.renders, before + 1, "a bubble renders the table once")
        XCTAssertEqual(r.panel.placed.items.filter { $0.kind == .bubble }.compactMap(\.seat), [1])
        XCTAssertFalse(r.panel.isAnimating, "a bubble never runs the clock")
        XCTAssertEqual(r.panel.unplaced, [:])
        r.chat.expire(at: 15.9)
        await Self.settle()
        XCTAssertEqual(r.renders, before + 1)
        r.chat.expire(at: 16)
        await Self.settle()
        XCTAssertEqual(r.renders, before + 2)
        XCTAssertTrue(r.panel.placed.items.filter { $0.kind == .bubble }.isEmpty)
        r.chat.miss()
        await Self.settle()
        XCTAssertEqual(r.panel.placedBadge != nil, true, "a missed line shows the badge")
        let badge = try XCTUnwrap(r.panel.placedBadge)
        XCTAssertEqual(r.panel.hit(CGPoint(x: badge.midX, y: badge.midY)), PlazaPanelHit(action: "chat", index: nil))
        XCTAssertTrue(try XCTUnwrap(r.host.drawings[.chipTable]).accessibility.contains { $0.action?.action == "chat" })
        r.chat.fieldOpen = true
        r.chat.barHeight = Self.barHeight(PlatformPlaza.graphics.text)
        await Self.settle()
        XCTAssertNil(r.panel.placedBadge, "the badge is shown only while the field is closed")
    }

    /// The shared bubble board: placing runs once while its inputs stand still (beats of a pass change none), and a bubble with no room is
    /// reported under its own `until` and forgotten when the board goes away.
    func testBubblesArePlacedOnceAndUnplacedIsKeyedByUntil() async throws {
        let r = Rig(viewport: narrow, board: Self.board(seats: 4, step: 4))
        r.chat.show("안녕하세요", by: "m1", at: 10)
        await Self.settle()
        r.model.board = Self.board(seats: 4, step: 5, last: Board.Last(seat: 1, take: false, chips: 0, step: 5))
        await Self.settle()
        XCTAssertTrue(r.panel.isAnimating)
        let runs = r.panel.placementRuns
        XCTAssertGreaterThan(runs, 0)
        for _ in 0..<8 { await r.beat() }
        XCTAssertEqual(r.panel.placementRuns, runs, "a beat changes none of the placement's inputs")
        r.chat.show("다른 말", by: "m1", at: 12)
        await Self.settle()
        XCTAssertGreaterThan(r.panel.placementRuns, runs, "a new bubble is placed again")

        // Seven seats at the smallest window under big text: some bubble has no room; the verdict names that bubble's `until`.
        let tight = Rig(viewport: narrow, scale: 2, board: Self.board(seats: 7, hands: Self.hands("early", seats: 7)))
        for i in 0..<7 { tight.chat.show("두 줄이 되고도 남는 아주 긴 말풍선입니다 두 줄이 되고도 남는 아주 긴 말풍선입니다", by: "m\(i)", at: Double(10 + i)) }
        _ = tight.panel.render(scale: 2, viewport: narrow, graphics: PlazaBerryTablePanelTests.EnlargedGraphics(factor: 1.5))
        let missed = try XCTUnwrap(tight.panel.unplaced.first, "a bubble found no room")
        XCTAssertEqual(missed.value, tight.chat.bubbles[missed.key]?.until, "keyed by that bubble's until")
        tight.model.board = nil
        _ = tight.panel.render(scale: 2, viewport: narrow, graphics: PlatformPlaza.graphics)
        XCTAssertEqual(tight.panel.unplaced, [:], "no board, no verdicts")
        tight.model.board = Self.board(seats: 7, hands: Self.hands("early", seats: 7))
        _ = tight.panel.render(scale: 2, viewport: narrow, graphics: PlazaBerryTablePanelTests.EnlargedGraphics(factor: 1.5))
        XCTAssertFalse(tight.panel.unplaced.isEmpty)
        tight.panel.forgetUnplaced()
        XCTAssertEqual(tight.panel.unplaced, [:])
    }

    // MARK: the middle

    func testTheCountdownAndTheResultFillThePlate() async throws {
        let l = L(.ko)
        let c = Rig(viewport: narrow, board: Self.board(mine: nil, bar: nil, center: .countdown(3)))
        await Self.settle()
        let rows = c.panel.placed.items.filter { $0.kind == .plateRow || $0.kind == .plateHead }
        XCTAssertEqual(rows.first?.text, l.plazaChipGameName, "the game's name is the head, whole")
        XCTAssertTrue(rows.contains { $0.text == "3" })
        XCTAssertEqual(rows.dropFirst().filter { $0.text != "3" }.map(\.text).joined(separator: " "), l.plazaChipCountdownNote, "the note breaks at spaces only")
        XCTAssertNil(c.item(.card), "the plate covers the card")
        XCTAssertNil(c.item(.take))
    }

    private func resultBoard(seats n: Int = 7, long: Bool = false) -> Board {
        var ranks: [String] = []
        for place in 1...n {
            let who: String = long ? "가나다라마바사아자차카타파하" : Self.names[place % 8]
            ranks.append("\(place)등 \(who) 카드 31 - 칩 9 = 22점")
        }
        let lines: [String] = ["하늘님이 이겼어요!"] + ranks + ["빠진 카드 4 · 9 · 16", "스페이스나 Esc로 닫기"]
        return Self.board(seats: n, turn: nil, mine: nil, bar: nil, center: .result(lines: lines))
    }

    func testTheResultFitsAndKeepsTheCloseHint() async throws {
        let l = L(.ko)
        let close = "스페이스나 Esc로 닫기", removed = "빠진 카드 4 · 9 · 16"
        for viewport in [narrow, wide] {
            for scale: CGFloat in [1, 2] {
                for (engine, graphics) in engines() {
                    for long in [false, true] {
                        let tag = "\(Int(viewport.width)) @\(scale) \(engine) \(long ? "long" : "short")"
                        let r = Rig(viewport: viewport, scale: scale, board: resultBoard(long: long))
                        _ = r.panel.render(scale: scale, viewport: viewport, graphics: graphics)
                        let layout = try XCTUnwrap(r.panel.placed.layout, tag)
                        let rows = r.panel.placed.items.filter { $0.kind == .plateHead || $0.kind == .plateRow }
                        XCTAssertEqual(rows.first?.text, l.plazaChipGameName, "the head is the whole name: \(tag)")
                        for (i, a) in rows.enumerated() {
                            XCTAssertTrue(PlazaTestGeometry.inside(a.frame, layout.result), "\(a.text) leaves the plate: \(tag)")
                            XCTAssertGreaterThanOrEqual(a.frame.width + 0.01, a.textWidth, "\(a.text) is cut: \(tag)")
                            for b in rows[(i + 1)...] { XCTAssertFalse(PlazaTestGeometry.overlaps(a.frame, b.frame), "\(a.text) overlaps \(b.text): \(tag)") }
                        }
                        let body = rows.dropFirst().map(\.text)
                        XCTAssertTrue(body.joined(separator: " ").hasSuffix(close), "the close hint is last and whole: \(tag)")
                        // What is shed goes from the bottom: the removed line first, then the ranks, then the head's own line; the close hint never.
                        let text = body.joined(separator: " ")
                        if text.contains(removed) {
                            for n in 1...7 { XCTAssertTrue(text.contains("\(n)등"), "the removed line shows only when every rank does: \(tag)") }
                        }
                        let shown = (1...7).filter { text.contains("\($0)등") }
                        XCTAssertEqual(shown, Array(1...(shown.last ?? 0)), "ranks are shed from the bottom: \(tag)")
                    }
                }
            }
        }
    }

    /// The hidden-card suffix on the rank lines never costs a rank: at 7 seats and names of 2 and 6 characters every viewport and both text engines
    /// draw as many whole rank lines as the same lines without the suffix, and the real engine draws all seven with it.
    func testTheHiddenSuffixNeverCostsARankLine() async throws {
        let l = L(.ko)
        for viewport in sweepViewports {
            for scale: CGFloat in [1, 2] {
                for (engine, graphics) in engines() {
                    for length in [2, 6] {
                        let name = String(repeating: "가", count: length)
                        func rank(_ suffix: Bool) throws -> (ranks: Int, wrapped: Bool, suffixes: Int) {
                            var lines = [l.plazaChipWinner(nickname: name)]
                            for _ in 0..<7 { lines.append(l.plazaChipResultLine(name: name, cards: 31, chips: 9, score: 22, hidden: suffix ? 24 : nil)) }
                            lines += [l.plazaChipRemoved([4, 9]), l.plazaChipCloseHint]
                            let r = Rig(viewport: viewport, scale: scale, board: Self.board(seats: 7, turn: nil, mine: nil, bar: nil, center: .result(lines: lines)))
                            let drawing = r.panel.render(scale: scale, viewport: viewport, graphics: graphics)
                            let ranks = drawing.accessibility.filter { $0.label.contains(" = ") }
                            // The rows a rank line takes: every plate row but the headline, the removed-cards line and the close hint. A rank that
                            // wraps takes two.
                            let fixed = [lines[0], l.plazaChipRemoved([4, 9]), l.plazaChipCloseHint]
                            let rows = r.panel.placed.items.filter { $0.kind == .plateRow && !fixed.contains($0.text) }
                            return (ranks.count, rows.count > ranks.count, ranks.filter { $0.label.contains(" · 숨김 24") }.count)
                        }
                        let tag = "\(Int(viewport.width)) @\(scale) \(engine) name \(length)"
                        let base = try rank(false), with = try rank(true)
                        XCTAssertEqual(with.ranks, base.ranks, "the suffix costs a rank: \(tag)")
                        XCTAssertEqual(with.wrapped, base.wrapped, "the suffix makes a rank wrap: \(tag)")
                        if engine == "real", length == 6 { XCTAssertEqual(with.suffixes, 7, "all seven keep their suffix: \(tag)") }
                    }
                }
            }
        }
    }

    /// The plate is as big as its content, not as big as the middle: a short result at 960x640 takes less than the room it may have.
    func testThePlateIsAsBigAsItsContent() async throws {
        let lines = ["하늘님이 이겼어요!", "1등 하늘 카드 31 - 칩 9 = 22점", "스페이스나 Esc로 닫기"]
        let r = Rig(viewport: wide, scale: 2, board: Self.board(seats: 3, turn: nil, mine: nil, bar: nil, center: .result(lines: lines)))
        _ = r.panel.render(scale: 2, viewport: wide, graphics: PlatformPlaza.graphics)
        let plate = try XCTUnwrap(r.panel.placed.plate), room = try XCTUnwrap(r.panel.placed.layout).result
        XCTAssertLessThan(plate.height, room.height * 0.7, "\(plate) in \(room)")
        XCTAssertTrue(PlazaTestGeometry.inside(plate, room))
        for row in r.panel.placed.items where row.kind == .plateRow || row.kind == .plateHead { XCTAssertTrue(PlazaTestGeometry.inside(row.frame, plate), "\(row.text)") }
    }

    func testGuideTextBreaksAtSpacesOnly() async throws {
        let event = "가나다라마바사님이 21 가져갔어요 · 칩 +3"
        let r = Rig(viewport: narrow, scale: 2, board: Self.board(seats: 7, mine: nil, event: event))
        await Self.settle()
        let pieces = r.panel.placed.items.filter { $0.kind == .event }.map(\.text)
        XCTAssertFalse(pieces.isEmpty)
        XCTAssertEqual(pieces.joined(separator: " "), event, "every break falls at a space")
    }
}
