import XCTest
@testable import PokeTokenBar

/// The drawing quiz's reveal: the finished drawing stays under a band that names the word, the drawer and the guesser; the next turn and the points
/// are the foot. The panel is exactly as big as it was with the next turn over an empty canvas and the result under it.
@MainActor
final class PlazaDrawRevealTests: XCTestCase {
    private let wide = CGSize(width: 960, height: 640), narrow = CGSize(width: 600, height: 372), large = CGSize(width: 1280, height: 800)
    private let l = L(.ko)
    private var text: any PlazaTextEngine { PlatformPlaza.graphics.text }

    private enum Role: CaseIterable { case guesser, nextDrawer, previousDrawer }
    private struct Names { let me: String, drawer: String, solver: String, next: String, word: String }
    /// Ordinary names, and the longest ones a nickname (12 characters) and a word (`PlazaDraw.maxWordCharacters`) allow.
    private let ordinary = Names(me: "나", drawer: "민수", solver: "지은", next: "도윤", word: "오두막")
    private let longest = Names(me: "가나다라마바사아자차카타", drawer: "가나다라마바사아자차카타", solver: "하나둘셋넷다섯여섯일곱여", next: "아야어여오요우유으이가나", word: "가나다라마바사아자차카타")

    /// The reveal board as the controller derives it (`PlazaGameView.resultBand` and `resultLines` over the same result), for a role.
    private func reveal(_ role: Role, _ n: Names, solved: Bool) -> PlazaDrawBoard {
        let result = PlazaDrawState.Result(turn: 2, drawer: solved && role == .previousDrawer ? n.me : n.drawer, word: n.word, solver: solved ? n.solver : nil)
        return board(role, n, result, band: true)
    }

    /// What the board was before: the next turn over the empty canvas, the result's two lines under it.
    private func before(_ role: Role, _ n: Names, solved: Bool) -> PlazaDrawBoard {
        let result = PlazaDrawState.Result(turn: 2, drawer: solved && role == .previousDrawer ? n.me : n.drawer, word: n.word, solver: solved ? n.solver : nil)
        return board(role, n, result, band: false)
    }

    private func board(_ role: Role, _ n: Names, _ r: PlazaDrawState.Result, band: Bool) -> PlazaDrawBoard {
        let nick: (String) -> String = { $0 }
        let mine = role == .nextDrawer
        let next = mine ? l.plazaDrawNextWord(word: "우산", seconds: 4) : l.plazaDrawNext(nickname: n.next, seconds: 4)
        let lines = PlazaGameView.resultLines(r, name: nick)
        let head = l.plazaDrawHead(turn: 3, of: 6, drawer: mine ? nil : n.next)
        if band {
            return PlazaDrawBoard(head: head, time: l.plazaDrawTime(seconds: 4), cover: nil, foot: .lines([next] + lines.dropFirst()), canDraw: false,
                                  band: PlazaGameView.resultBand(r, name: nick))
        }
        return PlazaDrawBoard(head: head, time: l.plazaDrawTime(seconds: 4), cover: next, foot: .lines(lines), canDraw: false)
    }

    private func rig(_ b: PlazaDrawBoard, _ viewport: CGSize, _ scale: CGFloat, chatLines: Int) -> PlazaDrawPanelTests.Rig {
        PlazaDrawPanelTests.Rig(viewport: viewport, scale: scale, board: b, full: true, chatLines: chatLines, guideFolded: chatLines == 3)
    }

    // MARK: - the board

    func testTheRevealBoardForEachRole() async {
        let nick: (String) -> String = { $0 }
        let solved = PlazaDrawState.Result(turn: 2, drawer: "민수", word: "오두막", solver: "지은")
        let timeout = PlazaDrawState.Result(turn: 2, drawer: "민수", word: "오두막", solver: nil)
        XCTAssertEqual(PlazaGameView.resultBand(solved, name: nick), "정답 오두막 · 그린 사람 민수 · 맞힌 사람 지은")
        XCTAssertEqual(PlazaGameView.resultBand(timeout, name: nick), "정답 오두막 · 그린 사람 민수 · 아무도 못 맞혔어요")
        for role in Role.allCases {
            let b = reveal(role, ordinary, solved: true)
            XCTAssertNil(b.cover, "\(role): the drawing stays, nothing covers it")
            XCTAssertEqual(b.band, "정답 오두막 · 그린 사람 \(role == .previousDrawer ? "나" : "민수") · 맞힌 사람 지은", "\(role)")
            XCTAssertFalse(b.canDraw)
            let next = role == .nextDrawer ? "다음은 내 차례 · 제시어 \"우산\" · 4초" : "다음은 도윤님 차례 · 4초"
            XCTAssertEqual(b.foot, .lines([next, "지은 +10점 · 민수 +5점"].map { $0 == "지은 +10점 · 민수 +5점" ? l.plazaDrawResultPoints(solver: "지은", solverPoints: PlazaDraw.guessPoints, drawer: role == .previousDrawer ? "나" : "민수", drawerPoints: PlazaDraw.drawerPoints) : $0 }), "\(role)")
            let t = reveal(role, ordinary, solved: false)
            XCTAssertEqual(t.band, "정답 오두막 · 그린 사람 민수 · 아무도 못 맞혔어요", "\(role)")
            XCTAssertEqual(t.foot, .lines([next, "이번 차례는 점수가 없어요"]), "\(role)")
        }
    }

    func testATurnWithoutAWordHasNoBand() async {
        let nick: (String) -> String = { $0 }
        XCTAssertNil(PlazaGameView.resultBand(PlazaDrawState.Result(turn: 2, drawer: "민수", word: nil, solver: "지은"), name: nick))
        XCTAssertNil(PlazaGameView.resultBand(PlazaDrawState.Result(turn: 2, drawer: "민수", word: nil, solver: nil), name: nick))
    }

    /// The board `PlazaGameView.make` builds for machine `me` in the reveal after turn 0 (drawer "b", result `last`), the next drawer being `next`.
    private func revealView(me: String, last: PlazaDrawState.Result) -> PlazaDrawBoard? {
        let now = Date(timeIntervalSince1970: 1_800_000_100)
        var engine = PlazaGameEngine(me: me)
        // the invitation (host "d"), my yes, then the locked game
        let open = PlazaGameState(id: "d@1", kind: PlazaGameKind.draw.rawValue, host: "d", opensAt: 1_800_000_090)
        engine.learn(open, now: now)
        engine.answer(join: true, now: now)
        var s = open
        s.opensAt = 1_800_000_000
        s.startsAt = 1_800_000_030
        s.players = ["a", "b", "c", "d"]
        s.draw = PlazaDrawState(order: ["b", "c", "a", "d"], turn: 1, step: 9, scores: [:], last: last)
        engine.learn(s, now: now)
        return PlazaGameView.make(engine: engine, now: now, joinedCount: 3, canPlay: true, flash: nil, name: { $0.uppercased() }).board
    }

    func testTheRevealBoardPlazaGameViewMakes() async {
        let solved = PlazaDrawState.Result(turn: 0, drawer: "b", word: "사과", solver: "a")
        let timeout = PlazaDrawState.Result(turn: 0, drawer: "b", word: "사과", solver: nil)
        // "a" guessed it and watches "c" (next) draw; "c" is the next drawer; "b" drew the turn that just ended
        for (me, who) in [("a", "guesser"), ("c", "next drawer"), ("b", "previous drawer")] {
            let b = revealView(me: me, last: solved)
            XCTAssertNil(b?.cover, who)
            XCTAssertEqual(b?.band, l.plazaDrawBandSolved(word: "사과", drawer: "B", solver: "A"), who)
            let next = me == "c" ? l.plazaDrawNext(nickname: nil, seconds: 6) : l.plazaDrawNext(nickname: "C", seconds: 6)
            XCTAssertEqual(b?.foot, .lines([next, l.plazaDrawResultPoints(solver: "A", solverPoints: PlazaDraw.guessPoints, drawer: "B", drawerPoints: PlazaDraw.drawerPoints)]), who)
            let t = revealView(me: me, last: timeout)
            XCTAssertEqual(t?.band, l.plazaDrawBandTimeout(word: "사과", drawer: "B"), who)
            XCTAssertEqual(t?.foot, .lines([next, l.plazaDrawResultNoPoints]), who)
        }
    }

    /// A turn whose word is unknown has nothing to reveal: the next turn over the empty canvas and the result lines under it, as before.
    func testASkippedTurnKeepsTheOldLook() async {
        for last in [PlazaDrawState.Result(turn: 0, drawer: "b", word: nil, solver: nil), PlazaDrawState.Result(turn: 0, drawer: "b", word: nil, solver: "a")] {
            let b = revealView(me: "a", last: last)
            XCTAssertNil(b?.band)
            XCTAssertEqual(b?.cover, l.plazaDrawNext(nickname: "C", seconds: 6))
            XCTAssertEqual(b?.foot, .lines(PlazaGameView.resultLines(last, name: { $0.uppercased() })))
        }
        XCTAssertEqual(revealView(me: "a", last: .init(turn: 0, drawer: "b", word: nil, solver: nil))?.foot, .lines([l.plazaDrawResultUnknown, l.plazaDrawResultNoPoints]))
    }

    // MARK: - the layout

    private struct Cell: Equatable { let origin: CGPoint, size: CGSize, canvas: CGRect, cell: Int, frame: CGRect }
    private func cell(_ r: PlazaDrawPanelTests.Rig, _ viewport: CGSize, _ scale: CGFloat) -> Cell {
        let p = r.panel.layout(in: viewport, scale: scale, text: text)
        return Cell(origin: p.origin, size: p.size, canvas: p.canvas, cell: p.cell, frame: r.frame)
    }

    /// The panel's outer frame and the canvas cell are what they were before the band, in every window, at every scale, with the chat log at 3 and
    /// at 6 lines, for every role and both results, with ordinary names and the longest ones. The band lies inside the canvas, its lines inside the band.
    func testThePanelIsAsBigAsItWasBeforeTheBand() async throws {
        var compared = 0
        for viewport in [narrow, wide, large] {
            for scale in [CGFloat(1), 1.5, 2] {
                for chat in [3, 6] {
                    for names in [ordinary, longest] {
                        for role in Role.allCases {
                            for solved in [true, false] {
                                let tag = "\(Int(viewport.width))x\(Int(viewport.height)) @\(scale) chat \(chat) \(role) solved \(solved) \(names.word)"
                                // the board before: ordinary names, so the result is two lines (with the longest names it wrapped to more)
                                let old = rig(before(role, ordinary, solved: solved), viewport, scale, chatLines: chat)
                                let new = rig(reveal(role, names, solved: solved), viewport, scale, chatLines: chat)
                                XCTAssertEqual(cell(new, viewport, scale), cell(old, viewport, scale), tag)
                                XCTAssertEqual(old.panel.layout(in: viewport, scale: scale, text: text).lines.count, 2, "\(tag): the board before had a two-line foot")
                                compared += 1
                                let placed = new.panel.layout(in: viewport, scale: scale, text: text)
                                let band = try XCTUnwrap(placed.band, tag)
                                XCTAssertTrue(PlazaTestGeometry.inside(band.frame, placed.canvas), "\(tag): the band \(band.frame) is inside the canvas \(placed.canvas)")
                                XCTAssertFalse(band.lines.isEmpty, tag)
                                for line in band.lines { XCTAssertTrue(PlazaTestGeometry.inside(line.frame, band.frame), "\(tag): a band line is inside the band") }
                                XCTAssertEqual(band.frame.width, placed.canvas.width, tag)
                                XCTAssertLessThanOrEqual(placed.lines.count, 2, "\(tag): the foot keeps its two lines")
                            }
                        }
                    }
                }
            }
        }
        XCTAssertEqual(compared, 216)
    }

    func testTheBandBelongsToTheRevealOnly() async throws {
        let r = rig(reveal(.guesser, ordinary, solved: true), wide, 2, chatLines: 6)
        XCTAssertNotNil(r.panel.layout(in: wide, scale: 2, text: text).band)
        let drawing = try XCTUnwrap(r.host.drawings[.drawBoard])
        XCTAssertTrue(drawing.accessibility.contains { $0.label == "정답 오두막 · 그린 사람 민수 · 맞힌 사람 지은" && $0.role == .staticText }, "the band has an accessibility item")
        r.model.board = before(.guesser, ordinary, solved: true)
        XCTAssertNil(r.panel.layout(in: wide, scale: 2, text: text).band)
    }

    /// The points line follows the next-turn line only while the foot stays within two lines.
    func testThePointsLineFollowsOnlyWhileTheFootFitsInTwoLines() async throws {
        var withPoints = 0, without = 0
        for viewport in [narrow, wide, large] {
            for scale in [CGFloat(1), 1.5, 2] {
                for role in Role.allCases {
                    let r = rig(reveal(role, ordinary, solved: true), viewport, scale, chatLines: viewport == narrow ? 3 : 6)
                    let placed = r.panel.layout(in: viewport, scale: scale, text: text)
                    let points = placed.lines.contains { $0.text.hasSuffix("점") && $0.text.contains("+") }
                    let next = placed.lines.filter { $0.text.hasPrefix("다음은") }.count
                    XCTAssertGreaterThanOrEqual(next, 1)
                    XCTAssertEqual(points, next == 1, "\(viewport) @\(scale) \(role): \(placed.lines.map(\.text))")
                    if points { withPoints += 1 } else { without += 1 }
                }
            }
        }
        XCTAssertGreaterThan(withPoints, 0)
        // Either way the foot is two lines: the next turn and the points, or the next turn on two lines.
        let small = rig(reveal(.nextDrawer, ordinary, solved: true), narrow, 1, chatLines: 3)
        let lines = small.panel.layout(in: narrow, scale: 1, text: text).lines
        XCTAssertEqual(lines.count, 2)
        let guesser = rig(reveal(.guesser, ordinary, solved: true), narrow, 1, chatLines: 3)
        XCTAssertEqual(guesser.panel.layout(in: narrow, scale: 1, text: text).lines.count, 2)
        #if os(macOS)
        // The owner's case, in the Mac's text sizes: in the smallest window the next drawer's line wraps to two lines and that machine shows
        // no points line. Windows text fits that line on one, so the points stay there (the rule above holds on both).
        XCTAssertFalse(lines.contains { $0.text.contains("+") })
        XCTAssertGreaterThan(without, 0)
        #endif
    }

    // MARK: - the kept drawing

    func testTheBandShowsTheKeptDrawingNotTheCurrentCanvas() async throws {
        var kept = PlazaDrawCanvas()
        _ = kept.stroke(points: [10, 10, 60, 10], color: 2, width: 3)
        var current = PlazaDrawCanvas()
        _ = current.stroke(points: [10, 40, 60, 40], color: 3, width: 3)
        let r = rig(reveal(.guesser, ordinary, solved: true), wide, 2, chatLines: 6)
        r.model.canvas = current
        r.model.kept = kept
        func canvasImage() throws -> PlazaBitmap {
            let layers = r.panel.render(scale: 2, viewport: wide, graphics: PlatformPlaza.graphics).layers
            for case .image(let image, _) in layers where image.width == PlazaDrawCanvas.width { if let b = image.bitmap { return b } }
            throw XCTSkip("no canvas layer")
        }
        XCTAssertTrue(try canvasImage() == kept.bitmap(palette: PlazaDraw.palette), "the kept drawing is shown")
        r.model.kept = nil
        XCTAssertTrue(try canvasImage() == current.bitmap(palette: PlazaDraw.palette), "without a kept drawing the canvas is")
    }
}
