import XCTest
import AppKit
import CoreText
@testable import PokeTokenBar

/// The drawing quiz panel's pictures for the pull request. With `PTB_PLAZA_HUD_OUT` set they are written into that directory. Real CoreText;
/// nothing is shown on screen.
@MainActor final class PlazaDrawPanelRenderTests: XCTestCase {
    private typealias K = PlazaPanelRenderTests
    private typealias Rig = PlazaDrawPanelTests.Rig
    private let narrow = CGSize(width: 600, height: 372), wide = CGSize(width: 960, height: 640)

    private enum Role: String { case drawer = "그리는 사람", guesser = "맞히는 사람", next = "다음에 그릴 사람"
        /// The reveal on a guesser's machine, and the reveal as it was before the band (the next turn over the empty canvas, the result under it).
        case guesserReveal = "맞힌 뒤 지켜보는 사람", guesserRevealBefore = "맞힌 뒤 지켜보던 모습", nextBefore = "다음에 그릴 사람의 이전 모습" }

    /// A few simple strokes: a house with a roof, a sun, a tree and the ground.
    private func sample() -> PlazaDrawCanvas {
        var c = PlazaDrawCanvas()
        c.stroke(points: [0, 52, 95, 52], color: 8, width: 3)                                   // the ground
        c.stroke(points: [20, 52, 20, 30, 50, 30, 50, 52], color: 1, width: 3)                  // the walls
        c.stroke(points: [16, 30, 35, 14, 54, 30], color: 2, width: 3)                          // the roof
        c.stroke(points: [30, 52, 30, 42, 38, 42, 38, 52], color: 6, width: 1)                  // the door
        c.stroke(points: [78, 10, 78, 10], color: 4, width: 5)                                   // the sun
        for (dx, dy) in [(-7, 0), (7, 0), (0, -7), (0, 7)] { c.stroke(points: [78, 10, 78 + dx, 10 + dy], color: 4, width: 1) }
        c.stroke(points: [70, 52, 70, 38], color: 8, width: 3)                                   // the tree
        c.stroke(points: [64, 38, 70, 28, 76, 38, 64, 38], color: 5, width: 3)
        c.stroke(points: [8, 9, 18, 9], color: 12, width: 5)                                     // a white cloud
        c.stroke(points: [12, 6, 16, 6], color: 12, width: 3)
        // the fill tool: the sky, the door, the roof's shadow, the lawn and the ground
        for (x, y, color) in [(3, 3, 14), (25, 40, 11), (34, 47, 15), (70, 35, 13), (5, 60, 5)] { c.fill(x: x, y: y, color: color) }
        return c
    }

    /// The window as the HUD's stack order draws it, at `scale`. In the small window the HUD is in the state the board needs there (the chat
    /// log shows 3 lines, the shortcuts guide is folded).
    private func composed(role: Role, viewport: CGSize, scale: CGFloat, map: PlazaImage) throws -> CGImage {
        let small = viewport == narrow
        // The lines are the shipping ones (`L(.ko)`), not sample text.
        let l = L(.ko)
        let board: PlazaDrawBoard, hint: String?
        let points = l.plazaDrawResultPoints(solver: "지은", solverPoints: PlazaDraw.guessPoints, drawer: "민수", drawerPoints: PlazaDraw.drawerPoints)
        var canvas = sample()
        switch role {
        case .next:
            // The 6 s after a turn, on the machine that draws next: the finished drawing under the band that names the word, the drawer and the
            // guesser; the next turn with the word the app picked, and (when the foot has room) the points, under the canvas.
            board = PlazaDrawBoard(head: l.plazaDrawHead(turn: 3, of: 6, drawer: nil), time: l.plazaDrawTime(seconds: 4), cover: nil,
                                   foot: .lines([l.plazaDrawNextWord(word: "우산", seconds: 4),
                                                 l.plazaDrawResultPoints(solver: "지은", solverPoints: PlazaDraw.guessPoints, drawer: "민수",
                                                                         drawerPoints: PlazaDraw.drawerPoints)]),
                                   canDraw: false, band: l.plazaDrawBandSolved(word: "오두막", drawer: "민수", solver: "지은"))
            hint = nil
        case .guesserReveal:
            board = PlazaDrawBoard(head: l.plazaDrawHead(turn: 3, of: 6, drawer: "도윤"), time: l.plazaDrawTime(seconds: 4), cover: nil,
                                   foot: .lines([l.plazaDrawNext(nickname: "도윤", seconds: 4), points]),
                                   canDraw: false, band: l.plazaDrawBandSolved(word: "오두막", drawer: "민수", solver: "지은"))
            hint = nil
        case .guesserRevealBefore:
            board = PlazaDrawBoard(head: l.plazaDrawHead(turn: 3, of: 6, drawer: "도윤"), time: l.plazaDrawTime(seconds: 4),
                                   cover: l.plazaDrawNext(nickname: "도윤", seconds: 4),
                                   foot: .lines([l.plazaDrawResultSolved(word: "오두막", solver: "지은"), points]), canDraw: false)
            hint = nil
            canvas = PlazaDrawCanvas()
        case .nextBefore:
            board = PlazaDrawBoard(head: l.plazaDrawHead(turn: 3, of: 6, drawer: nil), time: l.plazaDrawTime(seconds: 4),
                                   cover: l.plazaDrawNextWord(word: "우산", seconds: 4),
                                   foot: .lines([l.plazaDrawResultSolved(word: "오두막", solver: "지은"), points]), canDraw: false)
            hint = nil
            canvas = PlazaDrawCanvas()
        case .drawer:
            board = PlazaDrawBoard(head: l.plazaDrawHead(turn: 3, of: 6, drawer: nil), time: l.plazaDrawTime(seconds: 52), cover: nil, foot: .tools(word: "사과"), canDraw: true)
            hint = l.plazaDrawMyDrawing
        case .guesser:
            board = PlazaDrawBoard(head: l.plazaDrawHead(turn: 3, of: 6, drawer: "민수"), time: l.plazaDrawTime(seconds: 38), cover: nil,
                                   foot: .lines([l.plazaDrawHintLetters(2), l.plazaDrawHintInitials("ㅅㄱ")]), canDraw: false)
            hint = l.plazaDrawOtherDrawing
        }
        let r = Rig(viewport: viewport, scale: scale, board: board, full: true, chatLines: small ? 3 : 6, guideFolded: small,
                    hint: hint, canvas: canvas)
        let frames = r.hud.layout(viewport: viewport, scale: scale)
        let ctx = K.context(Int(viewport.width * scale), Int(viewport.height * scale))
        ctx.interpolationQuality = .none
        ctx.draw(map.cgImage, in: CGRect(x: -400 * scale, y: (viewport.height - CGFloat(map.height) + 300) * scale, width: CGFloat(map.width) * scale, height: CGFloat(map.height) * scale))
        for id in PlazaPanelID.stackOrder {
            guard let drawing = r.host.drawings[id], let frame = frames[id] else { continue }
            for layer in drawing.layers {
                func bottomLeft(_ rect: CGRect) -> CGRect {
                    let at = rect.offsetBy(dx: frame.minX, dy: frame.minY)
                    return CGRect(x: at.minX * scale, y: (viewport.height - at.maxY) * scale, width: at.width * scale, height: at.height * scale)
                }
                switch layer {
                case .image(let image, let rect): ctx.draw(image.cgImage, in: bottomLeft(rect))
                case .color(let c, let rect): ctx.setFillColor(c.cgColor); ctx.fill(bottomLeft(rect))
                }
            }
        }
        return try XCTUnwrap(ctx.makeImage())
    }

    /// The HUD's stack order drawn over the plaza map at `scale`, for the panels `hud` holds.
    private func compose(_ hud: PlazaHUD, _ host: RecordingPanelHost, viewport: CGSize, scale: CGFloat, map: PlazaImage) throws -> CGImage {
        let frames = hud.layout(viewport: viewport, scale: scale)
        let ctx = K.context(Int(viewport.width * scale), Int(viewport.height * scale))
        ctx.interpolationQuality = .none
        ctx.draw(map.cgImage, in: CGRect(x: -400 * scale, y: (viewport.height - CGFloat(map.height) + 300) * scale, width: CGFloat(map.width) * scale, height: CGFloat(map.height) * scale))
        for id in PlazaPanelID.stackOrder {
            guard let drawing = host.drawings[id], let frame = frames[id] else { continue }
            for layer in drawing.layers {
                func bottomLeft(_ rect: CGRect) -> CGRect {
                    let at = rect.offsetBy(dx: frame.minX, dy: frame.minY)
                    return CGRect(x: at.minX * scale, y: (viewport.height - at.maxY) * scale, width: at.width * scale, height: at.height * scale)
                }
                switch layer {
                case .image(let image, let rect): ctx.draw(image.cgImage, in: bottomLeft(rect))
                case .color(let c, let rect): ctx.setFillColor(c.cgColor); ctx.fill(bottomLeft(rect))
                }
            }
        }
        return try XCTUnwrap(ctx.makeImage())
    }

    /// The M menu (the real overlay content and panel) with `kinds` and the game at `selection` chosen.
    private func menuImage(kinds: [PlazaGameKind], selection: Int, map: PlazaImage, viewport: CGSize? = nil) throws -> CGImage {
        let size = viewport ?? wide
        let overlay = PlazaOverlayModel()
        let pills = PlazaPillsPanel(model: overlay)
        let hud = PlazaHUD(panels: [PlazaMenuPanel(model: overlay, pills: pills), pills])
        let host = RecordingPanelHost()
        var menu = PlazaGameMenu()
        menu.kinds = kinds
        menu.selection = selection
        overlay.content = .gameMenu(menu)   // set before the host is attached, as the draw rig does
        hud.setViewport(size, scale: 2)
        hud.host = host
        return try compose(hud, host, viewport: size, scale: 2, map: map)
    }

    /// A game card as `PlazaGameView.make` builds it from an engine that heard `state`, in the real card panel.
    private func cardImage(_ state: PlazaGameState, joined: Int, now: Date, map: PlazaImage, viewport: CGSize? = nil) throws -> CGImage {
        let size = viewport ?? wide
        let names = ["a": "지은", "b": "도윤", "c": "민수"]
        var engine = PlazaGameEngine(me: "a")
        engine.learn(state, from: state.host, now: now)
        let view = PlazaGameView.make(engine: engine, now: now, joinedCount: joined, canPlay: true, flash: nil, name: { names[$0] })
        let game = PlazaGameModel(), overlay = PlazaOverlayModel()
        let pills = PlazaPillsPanel(model: overlay)
        let hud = PlazaHUD(panels: [PlazaGameCardPanel(game: game, overlay: overlay, pills: pills), pills])
        let host = RecordingPanelHost()
        game.card = try XCTUnwrap(view.card)
        hud.setViewport(size, scale: 2)
        hud.host = host
        return try compose(hud, host, viewport: size, scale: 2, map: map)
    }

    /// The minigame menu before and after the drawing quiz, and the quiz's invitation and ranking cards. Sample nicknames only.
    func testWriteMinigameCardImages() async throws {
        guard let dir = ProcessInfo.processInfo.environment["PTB_PLAZA_HUD_OUT"] else { throw XCTSkip("PTB_PLAZA_HUD_OUT not set") }
        let out = URL(fileURLWithPath: dir)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let map = try XCTUnwrap(PlatformPlaza.tileSheet().map { PlazaTileArt.mapImage(PlazaMapData.map, sheet: $0, tallGrass: nil) })
        try K.write(try menuImage(kinds: [.bomb], selection: 0, map: map), out.appendingPathComponent("draw-quiz-menu-before.png"))
        try K.write(try menuImage(kinds: [.bomb, .draw], selection: 1, map: map), out.appendingPathComponent("draw-quiz-menu-after.png"))

        let now = Date(timeIntervalSince1970: 1_800_000_100)
        // 도윤 opened a quiz 12 s ago; 3 are in so far.
        let open = PlazaGameState(id: "b@1", kind: PlazaGameKind.draw.rawValue, host: "b", opensAt: now.timeIntervalSince1970 - 12)
        try K.write(try cardImage(open, joined: 3, now: now, map: map), out.appendingPathComponent("draw-quiz-invitation.png"))

        // An ended quiz: 지은 and 도윤 tie for first, 민수 is last, and the last turn was solved.
        var ended = PlazaGameState(id: "b@1", kind: PlazaGameKind.draw.rawValue, host: "b", opensAt: now.timeIntervalSince1970 - 200)
        ended.startsAt = now.timeIntervalSince1970 - 170
        ended.players = ["a", "b", "c"]
        ended.endedAt = now.timeIntervalSince1970 - 5
        ended.draw = PlazaDrawState(order: ["a", "b", "c"], turn: 3, step: 9, scores: ["a": 25, "b": 25, "c": 10],
                                    last: .init(turn: 2, drawer: "c", word: "사과", solver: "a"))
        try K.write(try cardImage(ended, joined: 3, now: now, map: map), out.appendingPathComponent("draw-quiz-ranking.png"))
    }

    /// The M menu and an invitation of each game in the smallest window, for the pull request that wraps long rule lines. `PTB_PLAZA_HUD_PREFIX`
    /// ("before" or "after", default "after") names the files. Sample nicknames only.
    func testWriteSmallWindowMenuAndInvitationImages() async throws {
        guard let dir = ProcessInfo.processInfo.environment["PTB_PLAZA_HUD_OUT"] else { throw XCTSkip("PTB_PLAZA_HUD_OUT not set") }
        let prefix = ProcessInfo.processInfo.environment["PTB_PLAZA_HUD_PREFIX"] ?? "after"
        let out = URL(fileURLWithPath: dir)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let map = try XCTUnwrap(PlatformPlaza.tileSheet().map { PlazaTileArt.mapImage(PlazaMapData.map, sheet: $0, tallGrass: nil) })
        let now = Date(timeIntervalSince1970: 1_800_000_100)
        for (i, kind) in PlazaGameKind.allCases.enumerated() {
            try K.write(try menuImage(kinds: PlazaGameKind.allCases, selection: i, map: map, viewport: narrow), out.appendingPathComponent("\(prefix)-menu-\(kind.rawValue)-600.png"))
            let open = PlazaGameState(id: "b@1", kind: kind.rawValue, host: "b", opensAt: now.timeIntervalSince1970 - 12)
            try K.write(try cardImage(open, joined: 3, now: now, map: map, viewport: narrow), out.appendingPathComponent("\(prefix)-invitation-\(kind.rawValue)-600.png"))
        }
    }

    /// The pictures for the pull request: the board as the drawer and a guesser see it, at the default window and the smallest, over the plaza.
    func testWritePullRequestImages() async throws {
        guard let dir = ProcessInfo.processInfo.environment["PTB_PLAZA_HUD_OUT"] else { throw XCTSkip("PTB_PLAZA_HUD_OUT not set") }
        let out = URL(fileURLWithPath: dir)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let map = try XCTUnwrap(PlatformPlaza.tileSheet().map { PlazaTileArt.mapImage(PlazaMapData.map, sheet: $0, tallGrass: nil) })
        for (name, viewport, role) in [("draw-quiz-drawer-960", wide, Role.drawer), ("draw-quiz-guesser-960", wide, .guesser),
                                       ("draw-quiz-drawer-600", narrow, .drawer), ("draw-quiz-guesser-600", narrow, .guesser),
                                       ("draw-quiz-next-word-960", wide, .next)] {
            try K.write(try composed(role: role, viewport: viewport, scale: 2, map: map), out.appendingPathComponent("\(name).png"))
        }
    }

    /// The reveal before and after the band, for the pull request: a guesser at 960x640 and the next drawer at 600x372, whole window, scale 2. The
    /// pictures are sample data (the sample drawing, "오두막", 민수, 지은), the panel and texts are the shipping ones.
    func testWriteRevealBeforeAfterImages() async throws {
        guard let dir = ProcessInfo.processInfo.environment["PTB_PLAZA_HUD_OUT"] else { throw XCTSkip("PTB_PLAZA_HUD_OUT not set") }
        let out = URL(fileURLWithPath: dir)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let map = try XCTUnwrap(PlatformPlaza.tileSheet().map { PlazaTileArt.mapImage(PlazaMapData.map, sheet: $0, tallGrass: nil) })
        for (name, viewport, role) in [("draw-reveal-guesser-960-before-sample-data", wide, Role.guesserRevealBefore),
                                       ("draw-reveal-guesser-960-after-sample-data", wide, .guesserReveal),
                                       ("draw-reveal-next-drawer-600-before-sample-data", narrow, .nextBefore),
                                       ("draw-reveal-next-drawer-600-after-sample-data", narrow, .next)] {
            try K.write(try composed(role: role, viewport: viewport, scale: 2, map: map), out.appendingPathComponent("\(name).png"))
        }
    }

    // MARK: - Where the board's texts break (real CoreText: the stub engine breaks at spaces only and cannot show this)

    /// True when `widths` are `text`'s words in order, a whole number of words on each line.
    private func wholeWords(_ text: String, _ widths: [CGFloat], _ engine: CoreTextPlazaEngine) -> Bool {
        var words = text.split(separator: " ").map(String.init)[...]
        func width(_ n: Int) -> CGFloat { engine.line(words.prefix(n).joined(separator: " "), font: .plaza(.body)).width }
        for w in widths {
            var n = 1
            while n < words.count, width(n) < w - 0.01 { n += 1 }
            guard !words.isEmpty, abs(width(n) - w) <= 0.01 else { return false }
            words = words.dropFirst(n)
        }
        return words.isEmpty
    }

    /// The trigger: a 600x372 window at 125%, as a game has it (the scores' pill showing, the chat log reduced and the guide folded for the
    /// board), drew "… 정하고 있어요 · 20" and then "초" alone on the next line.
    func testACoverDoesNotBreakBetweenANumberAndItsUnit() async throws {
        let engine = CoreTextPlazaEngine(), l = L(.ko)
        let text = l.plazaDrawOtherEntry(nickname: "민수", seconds: 20)
        let r = Rig(viewport: narrow, scale: 1.25, board: PlazaDrawBoard(head: l.plazaDrawHead(turn: 3, of: 6, drawer: "민수"), time: l.plazaDrawTime(seconds: 20),
                                                                      cover: text, foot: .lines([]), canDraw: false), full: true, chatLines: 3, guideFolded: true)
        r.overlay.gameStatus = l.plazaDrawStatus(scores: [("민수", 10), ("지은", 5), ("나", 0)], watching: false)
        _ = r.hud.layout(viewport: narrow, scale: 1.25)
        let widths = r.panel.layout(in: narrow, scale: 1.25, text: engine).cover.map(\.line.width)
        XCTAssertGreaterThan(widths.count, 1, "the text wraps at this size, or the test shows nothing")
        XCTAssertEqual(try XCTUnwrap(widths.last), engine.line("20초", font: .plaza(.body)).width, accuracy: 0.01, "the number keeps its unit")
        XCTAssertTrue(wholeWords(text, widths, engine))
    }

    func testEveryBoardTextBreaksAtSpacesOnlyAtEverySize() async throws {
        let engine = CoreTextPlazaEngine(), l = L(.ko)
        let word = "가나다라마바사아자차카타"
        let feet = [l.plazaDrawHintLater(seconds: 30), l.plazaDrawHintLetters(12), l.plazaDrawResultSolved(word: word, solver: "민수"),
                    l.plazaDrawResultPoints(solver: "민수", solverPoints: PlazaDraw.guessPoints, drawer: "지은", drawerPoints: PlazaDraw.drawerPoints),
                    l.plazaDrawResultTimeout(word: word)]
        let longest = PlazaDraw.words.max { $0.count < $1.count } ?? word   // the widest cover my own turn can show
        var wrapped = 0
        for (viewport, scale) in [(narrow, CGFloat(1)), (narrow, 1.25), (narrow, 2), (CGSize(width: 720, height: 450), 2), (CGSize(width: 800, height: 500), 1), (wide, 2)] {
            let r = Rig(viewport: viewport, scale: scale, board: nil, full: true)
            func board(cover: String?, foot: [String]) -> PlazaDrawBoard {
                PlazaDrawBoard(head: l.plazaDrawHead(turn: 3, of: 6, drawer: "민수"), time: l.plazaDrawTime(seconds: 20), cover: cover, foot: .lines(foot), canDraw: false)
            }
            for seconds in 1...Int(PlazaDraw.wordSeconds) {
                for cover in [l.plazaDrawMyTurn(word: longest), l.plazaDrawNextWord(word: longest, seconds: seconds),
                              l.plazaDrawOtherEntry(nickname: "민수", seconds: seconds), l.plazaDrawNext(nickname: nil, seconds: seconds),
                              l.plazaDrawNext(nickname: "민수", seconds: seconds)] {
                    r.model.board = board(cover: cover, foot: [])
                    let widths = r.panel.layout(in: viewport, scale: scale, text: engine).cover.map(\.line.width)
                    if widths.count > 1 { wrapped += 1 }
                    XCTAssertTrue(wholeWords(cover, widths, engine), "\(cover) at \(viewport) x\(scale)")
                }
            }
            for foot in feet {
                r.model.board = board(cover: nil, foot: [foot])
                let widths = r.panel.layout(in: viewport, scale: scale, text: engine).lines.map(\.line.width)
                if widths.count > 1 { wrapped += 1 }
                XCTAssertTrue(wholeWords(foot, widths, engine), "\(foot) at \(viewport) x\(scale)")
            }
        }
        XCTAssertGreaterThan(wrapped, 100, "most of these wrap in the small windows, or the test shows nothing")
    }
}
