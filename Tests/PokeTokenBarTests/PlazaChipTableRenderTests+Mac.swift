import XCTest
import AppKit
import CoreText
@testable import PokeTokenBar

/// The pages the owner checks the chip pass table on (sample data: invented names, the mockup's Pokémon numbers). Every cell is the real panel,
/// offscreen, over the plaza's own map; Pokémon pictures, item pictures and Korean species names come through the app's own loaders (this render
/// reaches the network for public sprite and name data only; a picture or name that did not arrive shows its fallback and is marked). The chat
/// input bar is a DRAWN STAND-IN at the rect the Mac window gives the real field. With `PTB_PLAZA_HUD_OUT` set, four pngs and a text sidecar
/// are written there:
///   chip-1-layout.png         the boards by window size and player count
///   chip-2-small-window.png   the smallest window with 6 and 7 seats beside its 960x640 twin, 1.5x text, edge states, the chat cells
///   chip-3-cards-and-name.png the card face (a picture and none), a hand, and the long game name in its four places
///   chip-4-picked-chip.png the picked chip (picture and disc fallback) in its places
/// No window is created or shown.
@MainActor final class PlazaChipTableRenderTests: XCTestCase {
    private typealias K = PlazaPanelRenderTests
    private typealias P = PlazaChipTablePanelTests
    private let narrow = CGSize(width: 600, height: 372), wide = CGSize(width: 960, height: 640)
    private let red = NSColor(srgbRed: 1, green: 0.1, blue: 0.1, alpha: 1)
    private let gold = NSColor(srgbRed: 0.95, green: 0.76, blue: 0.31, alpha: 1), grey = NSColor(white: 0.85, alpha: 1)

    // MARK: the page

    /// A page drawn from commands, so its height is known only when it is done.
    @MainActor final class Page {
        let width: Int
        var y = 0
        private var cmds: [(CGContext, Int) -> Void] = []
        init(width: Int) { self.width = width }

        func text(_ s: String, x: Int, y: Int, size: CGFloat, color: NSColor = .white) {
            cmds.append { ctx, height in
                let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: .bold), .foregroundColor: color]
                ctx.textPosition = CGPoint(x: CGFloat(x), y: CGFloat(height - y) - size)
                CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: attributes)), ctx)
            }
        }

        func image(_ image: CGImage, x: Int, y: Int, w: Int, h: Int, smooth: Bool = true) {
            cmds.append { ctx, height in
                ctx.interpolationQuality = smooth ? .high : .none
                ctx.draw(image, in: CGRect(x: x, y: height - y - h, width: w, height: h))
            }
        }

        func stroke(x: Int, y: Int, w: Int, h: Int, color: NSColor, line: CGFloat = 3) {
            cmds.append { ctx, height in
                ctx.setStrokeColor(color.cgColor)
                ctx.setLineWidth(line)
                ctx.stroke(CGRect(x: x, y: height - y - h, width: w, height: h))
            }
        }

        func finish(to url: URL) throws {
            let height = y + 24
            let ctx = K.context(width, height)
            ctx.setFillColor(CGColor(srgbRed: 0.12, green: 0.13, blue: 0.15, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            for cmd in cmds { cmd(ctx, height) }
            try K.write(try XCTUnwrap(ctx.makeImage()), url)
        }
    }

    // MARK: sources

    @MainActor private final class Env {
        let icons = PlazaStoreIconSource()
        let none: P.FakeIcons = { let f = P.FakeIcons(); f.answers = false; return f }()
        var map: PlazaImage
        var names: [Int: String] = [:]
        var chip: PlazaImage?
        var notes: [String] = []
        init(map: PlazaImage) { self.map = map }
    }

    private func koName(_ n: Int) async -> String? {
        guard let names = try? await PokemonNameClient.shared.names(for: PokemonNameResource(kind: .pokemonSpecies, name: String(n))) else { return nil }
        return PokemonNameLocalization.resolve(names, preferredCodes: AppLanguage.ko.apiCodes)
    }

    // MARK: boards

    private static let people: [(name: String, species: Int)] = [("나", 25), ("하늘", 133), ("민수", 7), ("지원", 39), ("도윤", 1), ("서연", 4), ("준호", 52)]
    private static let longName = "가나다라마바사아자차카타파하"
    private static let removedLine = "빠진 카드 3 · 6 · 9 · 11 · 16 · 18 · 24 · 29 · 33"

    private enum Phase { case early, late, stress, noChips, awayLeft, countdown, result, bigHand }

    private static func shuffled(_ a: [Int], seed: UInt64) -> [Int] {
        var out = a, g = PlazaSplitMix64(seed: seed)
        for i in stride(from: out.count - 1, to: 0, by: -1) { out.swapAt(i, Int(g.next() % UInt64(i + 1))) }
        return out
    }

    /// Cards for the seats, `sizes` each; seat `separate` gets 9 cards no two of them in a row, seat `run` a run of 9. The card in the middle is 20.
    private static func hands(_ sizes: [Int], separate: Int? = nil, run: Int? = nil) -> [[Int]] {
        var fixed: [Int: [Int]] = [:]
        if let separate { fixed[separate] = [5, 7, 9, 11, 13, 15, 17, 19, 23] }
        if let run { fixed[run] = Array(22...30) }
        let used = Set(fixed.values.flatMap { $0 }).union([20])
        var pool = shuffled((3...35).filter { !used.contains($0) }, seed: 41)
        return sizes.indices.map { i in
            if let f = fixed[i] { return f }
            let take = Array(pool.prefix(sizes[i]))
            pool.removeFirst(take.count)
            return take.sorted()
        }
    }

    private func board(_ n: Int, _ phase: Phase, chatOpen: Bool = false, hint: Bool = false) -> PlazaChipBoard {
        let l = L(.ko)
        let start = PlazaChip.startingChips(players: n)
        var names = (0..<n).map { Self.people[$0].name }
        if n >= 3 { names[n - 1] = Self.longName }
        var hands: [[Int]]
        var chips: [Int]
        var card = 21, pot = 3, deckLeft = 20
        switch phase {
        case .early, .noChips, .awayLeft:
            let others: [[Int]] = [[4, 30], [8, 19], [5, 22], [9, 31], [16], [24]]
            hands = [[12, 13, 14, 27]] + others.prefix(n - 1)
            chips = [6] + (1..<n).map { start - 1 - $0 % 3 }
            if phase == .noChips { chips[0] = 0 }
        case .late, .result:
            let sizes: [Int] = n == 2 ? [11, 9] : n == 5 ? [4, 9, 3, 2, 2] : [3, 9, 3, 2, 1, 1, 1]
            hands = Self.hands(Array(sizes.prefix(n)) + Array(repeating: 1, count: max(0, n - sizes.count)), separate: 1)
            chips = [4, 2, 5, 3, 6, 1, 2].prefix(n).map { min($0, start) }
            card = 20; pot = 4; deckLeft = 3
        case .bigHand:   // two players late in the game: my 13 cards hold two runs
            hands = [[3, 4, 5, 6, 9, 12, 13, 14, 17, 22, 25, 28, 31], [7, 8, 10, 15, 16, 18, 19, 21, 23, 24, 26]].prefix(n).map { $0 }
            chips = [3, 5].prefix(n).map { min($0, start) }
            card = 20; pot = 4; deckLeft = 0
        case .stress:
            let sizes: [Int] = n == 6 ? [3, 9, 5, 3, 2, 1] : [3, 9, 5, 3, 1, 1, 1]
            hands = Self.hands(Array(sizes.prefix(n)), run: 1)
            chips = [4, 2, 5, 3, 6, 1, 2].prefix(n).map { min($0, start) }
            card = 20; pot = 4; deckLeft = 1
        case .countdown:
            hands = Array(repeating: [], count: n)
            chips = Array(repeating: start, count: n)
        }
        var states = [Int: PlazaChipBoard.Seat.State]()
        if phase == .awayLeft { states = [2: .away, 3: .left] }
        let seats = (0..<n).map { i in
            PlazaChipBoard.Seat(id: "m\(i)", name: names[i], nameColor: PlazaColor(hex: PlazaNameColor.hexes[i % PlazaNameColor.hexes.count]),
                                mon: TeamMonSummary(speciesID: Self.people[i].species, isShiny: false, form: nil, speciesName: nil, gender: nil),
                                chips: chips[i], cards: hands[i], score: PlazaChip.score(cards: hands[i], chips: chips[i]), state: states[i] ?? .playing)
        }
        let myTurn = phase == .early || phase == .noChips
        let turn: Int? = phase == .countdown || phase == .result ? nil : (myTurn ? 0 : (phase == .awayLeft ? 1 : min(2, n - 1)))
        let guide = turn == 0 ? l.plazaChipMyTurn : "\(names[turn ?? 0])님 차례"
        let event = phase == .early ? "\(names[min(1, n - 1)])님이 19 가져갔어요 · 칩 +2" : phase == .noChips ? l.plazaChipNoChipsTook(nickname: names[min(1, n - 1)])
            : "\(names[min(1, n - 1)])님이 \(card - 1) 가져갔어요 · 칩 +2"
        let center: PlazaChipBoard.Center
        switch phase {
        case .countdown: center = .countdown(3)
        case .result:
            let ranks = (0..<n).map { i in "\(names[i]) 카드 \(Self.people.count * 3 + i) - 칩 \(chips[i]) = \(20 + i / 2 + (i > 1 ? 1 : 0))점" }
            center = .result(lines: ["공동 1등 \(names[1]) · \(names[min(2, n - 1)])"] + ranks + [Self.removedLine, "스페이스나 Esc로 닫기"])
        default: center = .playing(card: card, pot: pot, deckLeft: deckLeft, guide: guide, event: event)
        }
        var mine: PlazaChipBoard.Mine?
        if myTurn { mine = PlazaChipBoard.Mine(canPass: phase != .noChips, pot: pot, scoreIfTaken: PlazaChip.score(cards: hands[0] + [card], chips: chips[0] + pot)) }
        let bar: PlazaTableBar? = phase == .early || phase == .noChips ? PlazaTableBar.make(left: 11) : (turn == nil ? nil : PlazaTableBar.make(left: 4))
        return PlazaChipBoard(seats: seats, center: center, turn: turn, bar: bar, mine: mine, chatOpen: chatOpen && myTurn,
                              note: phase == .noChips ? "칩이 없어요 · 곧 자동으로 가져가요" : nil, step: 12, last: nil)
    }

    // MARK: one cell

    private struct Spec {
        var viewport: CGSize
        var board: PlazaChipBoard
        var enlarged = false
        var pictures = true
        /// The picked chip: its picture (`PlazaChip.chipPicture` of the downloaded item) or, `false`, the disc fallback.
        var pickedPicture = true
        var chat: Chat = .none
        var scale: CGFloat = 2
        var look: PlazaChip.Shows.HiddenLook?
        enum Chat { case none, closed, open }
    }

    private struct Rendered {
        var image: CGImage
        var placed: PlazaChipTablePanel.Placed
        var issues: [(what: String, frame: CGRect)]
        var viewport: CGSize
        var scale: CGFloat
        var logLines = 0
    }

    private func graphics(_ enlarged: Bool) -> any PlazaGraphics { enlarged ? PlazaBerryTablePanelTests.EnlargedGraphics(factor: 1.5) : PlatformPlaza.graphics }

    /// The corner the open field takes with the tallest log (3, 2, 1, 0 lines) that leaves the card, the bar and the guide alone: what the controller picks.
    private func openCorner(_ viewport: CGSize, scale: CGFloat, graphics g: any PlazaGraphics, seats n: Int) -> (corner: CGRect, logHeight: CGFloat, lines: Int) {
        let text = g.text
        let closed = PlazaChipTableLayout.make(viewport: viewport, seats: n, scale: scale, text: text, corner: nil)
        for lines in [3, 2, 1, 0] {
            var height: CGFloat = 0
            if lines > 0 {
                let log = PlazaChatLog()
                for i in 0..<lines { log.append(time: Date(timeIntervalSince1970: 1_700_000_000), name: "하늘", text: "줄 \(i)", color: PlazaNameColor.palette[0]) }
                log.isReduced = true
                let panel = PlazaChatLogPanel(log: log)
                panel.scrollIndicator.isDisabled = true
                panel.inputHeight = PlazaChipTablePanelTests.barHeight(text)
                height = panel.size(in: viewport, scale: scale, text: text).height
            }
            if let corner = PlazaTableChat.corner(viewport: viewport, barHeight: PlazaChipTablePanelTests.barHeight(text), fieldOpen: true, logHeight: height), closed.cornerClearsCentre(corner) {
                return (corner, height, lines)
            }
        }
        return (PlazaTableChat.inputBar(viewport: viewport, barHeight: PlazaChipTablePanelTests.barHeight(text)), 0, 0)
    }

    private func issues(_ placed: PlazaChipTablePanel.Placed, viewport: CGSize) -> [(what: String, frame: CGRect)] {
        var found: [(String, CGRect)] = []
        let window = CGRect(origin: .zero, size: viewport)
        for (i, a) in placed.items.enumerated() {
            if a.textWidth > a.frame.width + 0.01 { found.append(("text wider than its frame: \(a.kind) \(a.text)", a.frame)) }
            if !PlazaTestGeometry.inside(a.frame, window) { found.append(("off the window: \(a.kind) \(a.text)", a.frame)) }
            if a.text.hasSuffix("…") { found.append(("cut with an ellipsis: \(a.kind) \(a.text)", a.frame)) }
            for b in placed.items[(i + 1)...] where PlazaTestGeometry.overlaps(a.frame, b.frame) {
                if (a.kind == .bubble && b.kind == .tile) || (a.kind == .tile && b.kind == .bubble) { continue }
                if PlazaChipTablePanelTests.isTurnMarkOnItsSeat(a, b) { continue }
                found.append(("overlap: \(a.kind) \(a.text) / \(b.kind) \(b.text)", a.frame.union(b.frame)))
            }
        }
        return found
    }

    private func drawBarStandIn(_ ctx: CGContext, viewport: CGSize, scale: CGFloat, text: any PlazaTextEngine) {
        func rect(_ r: CGRect) -> CGRect { CGRect(x: r.minX * scale, y: (viewport.height - r.maxY) * scale, width: r.width * scale, height: r.height * scale) }
        let r = rect(PlazaTableChat.inputBar(viewport: viewport, barHeight: PlazaChipTablePanelTests.barHeight(text)))
        ctx.setFillColor(CGColor(srgbRed: 0.97, green: 0.97, blue: 0.96, alpha: 1))
        ctx.addPath(CGPath(roundedRect: r, cornerWidth: 6 * scale, cornerHeight: 6 * scale, transform: nil)); ctx.fillPath()
        ctx.setStrokeColor(CGColor(srgbRed: 0.35, green: 0.40, blue: 0.45, alpha: 1)); ctx.setLineWidth(1 * scale)
        ctx.addPath(CGPath(roundedRect: r.insetBy(dx: 0.5 * scale, dy: 0.5 * scale), cornerWidth: 6 * scale, cornerHeight: 6 * scale, transform: nil)); ctx.strokePath()
        let font = NSFont.systemFont(ofSize: 13 * scale)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "같이 한 판 더 해요 (그려 넣은 입력창)", attributes: [.font: font, .foregroundColor: NSColor(white: 0.1, alpha: 1)]))
        ctx.textPosition = CGPoint(x: r.minX + 10 * scale, y: r.midY - font.capHeight / 2)
        CTLineDraw(line, ctx)
    }

    private func paint(_ ctx: CGContext, hud: PlazaHUD, host: RecordingPanelHost, viewport: CGSize, scale: CGFloat, map: PlazaImage, ids: [PlazaPanelID]) throws {
        let frames = hud.layout(viewport: viewport, scale: scale)
        ctx.interpolationQuality = .none
        let mapSize = CGSize(width: CGFloat(map.width) * scale, height: CGFloat(map.height) * scale)
        ctx.draw(map.cgImage, in: CGRect(x: -400 * scale, y: viewport.height * scale - mapSize.height + 300 * scale, width: mapSize.width, height: mapSize.height))
        ctx.interpolationQuality = .high
        func rect(_ r: CGRect) -> CGRect { CGRect(x: r.minX * scale, y: (viewport.height - r.maxY) * scale, width: r.width * scale, height: r.height * scale) }
        for id in ids {
            guard let frame = frames[id], let drawing = host.drawings[id] else { continue }
            for layer in drawing.layers {
                switch layer {
                case .image(let image, let r): ctx.draw(image.cgImage, in: rect(r.offsetBy(dx: frame.minX, dy: frame.minY)))
                case .color(let color, let r): ctx.setFillColor(color.cgColor); ctx.fill(rect(r.offsetBy(dx: frame.minX, dy: frame.minY)))
                }
            }
        }
    }

    private func render(_ s: Spec, env: Env) async throws -> Rendered {
        let g = graphics(s.enlarged)
        let n = s.board.seats.count
        let model = PlazaChipModel()
        model.names = env.names
        model.chip = s.pickedPicture ? env.chip : nil
        let chat = PlazaTableChatModel()
        let clock = PlazaAnimationClock(interval: 1.0 / 30, schedule: { _, _ in {} })
        let panel = PlazaChipTablePanel(model: model, chat: chat, icons: s.pictures ? env.icons : env.none, reduceMotion: { true }, clock: clock)
        if let look = s.look { panel.hiddenLook = look }
        var panels: [any PlazaPanel] = [panel]
        var lines = 0
        let hud: PlazaHUD
        let open = s.chat == .open
        var logPanel: PlazaChatLogPanel?
        if open {
            let picked = openCorner(s.viewport, scale: s.scale, graphics: g, seats: n)
            lines = picked.lines
            let log = PlazaChatLog()
            for i in 0..<lines { log.append(time: Date(timeIntervalSince1970: 1_796_000_000 + Double(i) * 60), name: Self.people[(i + 1) % 4 + 1].name, text: ["다들 안녕하세요", "이번 판 시작해요", "좋아요"][i],
                                            color: PlazaColor(hex: PlazaNameColor.hexes[(i + 2) % PlazaNameColor.hexes.count])) }
            log.isReduced = true
            let lp = PlazaChatLogPanel(log: log)
            lp.scrollIndicator.isDisabled = true
            panels.append(lp)
            logPanel = lp
        }
        hud = PlazaHUD(panels: panels, graphics: g)
        let host = RecordingPanelHost()
        hud.setViewport(s.viewport, scale: s.scale)
        hud.host = host
        hud.suppressed = PlazaTableChat.suppressed(hud.panels.map(\.id), table: .chipTable, fieldOpen: open)
        if open, let logPanel {
            logPanel.inputHeight = PlazaChipTablePanelTests.barHeight(g.text)
            chat.logHeight = lines > 0 ? logPanel.size(in: s.viewport, scale: s.scale, text: g.text).height : 0
            chat.fieldOpen = true
            chat.barHeight = PlazaChipTablePanelTests.barHeight(g.text)
        }
        if s.chat != .none { for (seat, line) in Self.bubbles(n) { chat.show(line, by: "m\(seat)", at: 0) } }
        if s.chat == .closed { for _ in 0..<3 { chat.miss() } }
        model.board = s.board
        for _ in 0..<40 { await Task.yield() }
        if s.pictures {
            for _ in 0..<3 {
                try await Task.sleep(for: .milliseconds(60))
                for _ in 0..<10 { await Task.yield() }
            }
        }
        let ctx = K.context(Int(s.viewport.width * s.scale), Int(s.viewport.height * s.scale))
        try paint(ctx, hud: hud, host: host, viewport: s.viewport, scale: s.scale, map: env.map, ids: [.chipTable, .chatLog])
        if open { drawBarStandIn(ctx, viewport: s.viewport, scale: s.scale, text: g.text) }
        let found = issues(panel.placed, viewport: s.viewport)
        for f in found {
            ctx.setStrokeColor(red.cgColor)
            ctx.setLineWidth(2 * s.scale)
            ctx.stroke(CGRect(x: f.frame.minX * s.scale, y: (s.viewport.height - f.frame.maxY) * s.scale, width: f.frame.width * s.scale, height: f.frame.height * s.scale).insetBy(dx: -2, dy: -2))
        }
        return Rendered(image: try XCTUnwrap(ctx.makeImage()), placed: panel.placed, issues: found, viewport: s.viewport, scale: s.scale, logLines: lines)
    }

    private static func bubbles(_ n: Int) -> [Int: String] {
        let all = [1: "안녕하세요!", 3: "오늘 점심 뭐 먹을지 아직 못 정했는데 다들 추천 좀 해 주세요", 5: "좋아요"]
        return all.filter { $0.key < n }
    }

    /// What a cell says in the text file: the tiles each seat shows (the smallest window collapses hands) and every issue.
    private func describe(_ label: String, _ r: Rendered) -> [String] {
        var out = ["== \(label)"]
        let n = r.placed.layout?.seats.count ?? 0
        for i in 0..<n {
            let tiles = r.placed.items.filter { $0.kind == .tile && $0.seat == i }
            if !tiles.isEmpty { out.append("  seat \(i): \(tiles.count) tile(s) shown: \(tiles.map(\.text).joined(separator: " | "))") }
        }
        if let layout = r.placed.layout { out.append("  hand shrink \(String(format: "%.2f", layout.handShrink)), seat shrink \(String(format: "%.2f", layout.seatShrink))") }
        if r.logLines > 0 || label.contains("열림") { out.append("  chat log lines shown: \(r.logLines)") }
        out += r.issues.map { "  ISSUE \($0.what) \($0.frame)" }
        if r.issues.isEmpty { out.append("  no overlap or cut found") }
        return out
    }

    // MARK: the sheet

    private var notes: [String] = []

    /// Draws `r` at `zoom` sheet pixels per point with a label above and the issue count below; returns the height used.
    @discardableResult
    private func put(_ page: Page, _ r: Rendered, x: Int, y: Int, zoom: CGFloat, label: String, extra: String? = nil) -> Int {
        let w = Int(r.viewport.width * zoom), h = Int(r.viewport.height * zoom)
        page.text(label, x: x, y: y, size: 22, color: grey)
        page.image(r.image, x: x, y: y + 30, w: w, h: h)
        var below = y + 30 + h + 6
        if !r.issues.isEmpty { page.text("빨간 상자 \(r.issues.count)곳: " + Set(r.issues.map { $0.what.components(separatedBy: ":")[0] }).sorted().joined(separator: ", "), x: x, y: below, size: 20, color: red); below += 26 }
        if let extra { page.text(extra, x: x, y: below, size: 20, color: gold); below += 26 }
        notes += describe(label, r)
        return below - y
    }

    private func header(_ page: Page, _ title: String, _ lines: [String]) {
        page.text(title, x: 24, y: 12, size: 40)
        var y = 66
        for l in lines { page.text(l, x: 24, y: y, size: 20, color: grey); y += 26 }
        page.y = y + 16
    }

    private let sampleNote = "sample data (invented names, the mockup's Pokemon numbers). The input bar, where drawn, is a DRAWN STAND-IN placed where the Mac window puts the real field. Red boxes mark a text wider than its frame, an ellipsis, an element off the window, or an overlap."

    // MARK: page 1

    private func pageLayout(_ env: Env, out: URL) async throws {
        let gap = 24, cols = [2, 5, 7]
        let page = Page(width: gap + cols.count * (960 + gap))
        header(page, "싫어요, 아니 좋아요 · 탁자 배치 (샘플 데이터)", [sampleNote, "윗줄 960×640, 아랫줄 600×372. 한 칸은 1점=1픽셀(렌더는 2배). 열: 2명 · 5명 · 7명. 행: 초반 내 차례 · 후반 남의 차례 · 결과."])
        let phases: [(Phase, String)] = [(.early, "초반 · 내 차례"), (.late, "후반 · 남의 차례"), (.result, "결과")]
        for viewport in [wide, narrow] {
            page.text("\(Int(viewport.width))×\(Int(viewport.height))", x: gap, y: page.y, size: 34, color: gold)
            page.y += 48
            for (phase, name) in phases {
                var rowH = 0
                for (c, n) in cols.enumerated() {
                    let r = try await render(Spec(viewport: viewport, board: board(n, phase)), env: env)
                    rowH = max(rowH, put(page, r, x: gap + c * (960 + gap), y: page.y, zoom: 1, label: "\(Int(viewport.width))×\(Int(viewport.height)) · \(n)명 · \(name)"))
                }
                page.y += rowH + 12
            }
        }
        try page.finish(to: out.appendingPathComponent("chip-1-layout.png"))
    }

    // MARK: page 2

    private func pageSmallWindow(_ env: Env, out: URL) async throws {
        let gap = 24, zoom: CGFloat = 1.5
        let page = Page(width: gap * 3 + Int(600 * zoom) + Int(960 * zoom))
        header(page, "싫어요, 아니 좋아요 · 가장 작은 창과 가장자리 상태 (샘플 데이터)", [sampleNote,
            "한 칸은 1.5배로 키워 보임. 가장 작은 창(600×372)의 6·7명 후반(손에 5~9장, 한 자리는 긴 이어진 숫자)을 같은 판의 960×640 옆에 놓았다.",
            "총 24장이라 6·7명에서 손이 모두 5~9장일 수는 없다: 3 · 9(이어진 9장) · 5 · 3 · … 장."])
        func pair(_ label: String, left: Spec, right: Spec?, leftExtra: String? = nil, rightLabel: String? = nil) async throws {
            let a = try await render(left, env: env)
            var h = put(page, a, x: gap, y: page.y, zoom: zoom, label: label, extra: leftExtra)
            if let right {
                let b = try await render(right, env: env)
                h = max(h, put(page, b, x: gap * 2 + Int(600 * zoom), y: page.y, zoom: zoom, label: rightLabel ?? label))
            }
            page.y += h + 14
        }
        for n in [6, 7] {
            let a = try await render(Spec(viewport: narrow, board: board(n, .stress)), env: env)
            let b = try await render(Spec(viewport: wide, board: board(n, .stress)), env: env)
            let hands = (0..<n).map { i in "\(board(n, .stress).seats[i].cards.count)장→\(a.placed.items.filter { $0.kind == .tile && $0.seat == i }.count)칸" }.joined(separator: " · ")
            var h = put(page, a, x: gap, y: page.y, zoom: zoom, label: "600×372 · \(n)명 · 후반 (손 → 보이는 칸)", extra: hands)
            let hb = (0..<n).map { i in "\(board(n, .stress).seats[i].cards.count)장→\(b.placed.items.filter { $0.kind == .tile && $0.seat == i }.count)칸" }.joined(separator: " · ")
            h = max(h, put(page, b, x: gap * 2 + Int(600 * zoom), y: page.y, zoom: zoom, label: "960×640 · \(n)명 · 같은 판", extra: hb))
            page.y += h + 14
        }
        try await pair("내 손 13장(이어진 숫자 두 줄) · 2명 · 후반 600×372", left: Spec(viewport: narrow, board: board(2, .bigHand)),
                       right: Spec(viewport: wide, board: board(2, .bigHand)), rightLabel: "내 손 13장 · 2명 · 후반 960×640")
        var extreme = board(2, .bigHand)   // the real range of a score: -28 and 203, and "if taken" -11
        extreme.seats[0].score = -28
        extreme.seats[1].score = 203
        extreme.turn = 0
        extreme.mine = PlazaChipBoard.Mine(canPass: true, pot: 4, scoreIfTaken: -11)
        extreme.center = .playing(card: 20, pot: 4, deckLeft: 0, guide: L(.ko).plazaChipMyTurn, event: nil)
        try await pair("점수의 실제 범위(-28 · 203 · 가져가면 -11) · 600×372 · 2명", left: Spec(viewport: narrow, board: extreme),
                       right: Spec(viewport: narrow, board: extreme, enlarged: true), rightLabel: "같은 판 · 글자 1.5배")
        try await pair("자리 비움(2번째)·나감(3번째) · 600×372 · 7명 · 보통 글자", left: Spec(viewport: narrow, board: board(7, .awayLeft)),
                       right: Spec(viewport: narrow, board: board(7, .awayLeft), enlarged: true), rightLabel: "같은 판 · 글자 1.5배 (한 줄에 들어가지 않는 칸은 글자 없이 흐리게)")
        try await pair("600×372 · 5명 · 초반 · 보통 글자", left: Spec(viewport: narrow, board: board(5, .early)),
                       right: Spec(viewport: narrow, board: board(5, .early), enlarged: true), rightLabel: "글자 1.5배 · 윈도우 대비 (600×372 · 5명 · 초반)")
        try await pair("칩 없는 내 차례 (칩 ×0, 넘기기 꺼짐, 안내) 600×372", left: Spec(viewport: narrow, board: board(5, .noChips)),
                       right: Spec(viewport: wide, board: board(5, .noChips)), rightLabel: "칩 없는 내 차례 960×640")
        try await pair("자리 비움(3번째)과 나감(4번째) 600×372", left: Spec(viewport: narrow, board: board(5, .awayLeft)),
                       right: Spec(viewport: wide, board: board(5, .awayLeft)), rightLabel: "자리 비움 · 나감 960×640")
        try await pair("카운트다운 600×372", left: Spec(viewport: narrow, board: board(5, .countdown)),
                       right: Spec(viewport: wide, board: board(5, .countdown)), rightLabel: "카운트다운 960×640")
        try await pair("결과 · 공동 1등 600×372 (5명)", left: Spec(viewport: narrow, board: board(5, .result)),
                       right: Spec(viewport: wide, board: board(5, .result)), rightLabel: "결과 · 공동 1등 960×640 (5명)")
        let chatBoard = board(7, .early, chatOpen: true)
        try await pair("말풍선 · 대화 줄 · 입력창 — 닫힘: 말풍선 3곳과 💬 3 (600×372 · 7명)", left: Spec(viewport: narrow, board: board(7, .early), chat: .closed),
                       right: Spec(viewport: narrow, board: chatBoard, chat: .open), rightLabel: "열림: 입력창(그려 넣음) · 들어가는 대화 줄 · 안내 문구, 내 차례 (600×372 · 7명)")
        try page.finish(to: out.appendingPathComponent("chip-2-small-window.png"))
    }

    // MARK: page 3

    private func crop(_ r: Rendered, _ frame: CGRect) -> CGImage? {
        let s = r.scale
        let rect = CGRect(x: frame.minX * s, y: frame.minY * s, width: frame.width * s, height: frame.height * s)
            .intersection(CGRect(x: 0, y: 0, width: r.image.width, height: r.image.height)).integral
        return r.image.cropping(to: rect)
    }

    private func pageCardsAndName(_ env: Env, out: URL) async throws {
        let gap = 24
        let page = Page(width: 2600)
        header(page, "싫어요, 아니 좋아요 · 카드 얼굴과 긴 이름 (샘플 데이터)", [sampleNote,
            "카드 얼굴 (다)는 정해졌다: 번호, 색 띠, 그 번호 도감의 포켓몬, 한글 이름. 아래 두 줄은 받은 그림과 이름, 그림이 없을 때의 대체. 크게 보기 위해 렌더 그대로(2배)의 1.5배."])
        let cards = [4, 21, 25, 35]
        for (pictures, title) in [(true, "그림과 이름을 받은 카드"), (false, "그림이 없는 카드 (번호와 띠)")] {
            for viewport in [wide, narrow] {
                page.text("\(title) · \(Int(viewport.width))×\(Int(viewport.height))", x: gap, y: page.y, size: 26, color: gold)
                page.y += 40
                var x = gap, rowH = 0
                for c in cards {
                    var b = board(2, .early)
                    b.center = .playing(card: c, pot: 3, deckLeft: 20, guide: "내 차례", event: nil)
                    let r = try await render(Spec(viewport: viewport, board: b, pictures: pictures), env: env)
                    guard let layout = r.placed.layout, let img = crop(r, layout.card.insetBy(dx: -6, dy: -6)) else { continue }
                    let w = Int(CGFloat(img.width) * 1.5), h = Int(CGFloat(img.height) * 1.5)
                    var mark = "카드 \(c)"
                    if pictures {
                        if !r.placed.cardShowsPicture { mark += " (그림 못 받음)" }
                        if env.names[c] == nil { mark += " (이름 못 받음)" }
                        if r.placed.cardShowsPicture, let name = env.names[c] { mark += " \(name)" }
                    }
                    page.text(mark, x: x, y: page.y, size: 20, color: pictures && !r.placed.cardShowsPicture ? red : grey)
                    page.image(img, x: x, y: page.y + 28, w: w, h: h)
                    notes.append("card face \(c) \(Int(viewport.width))x\(Int(viewport.height)) pictures=\(pictures): picture shown \(r.placed.cardShowsPicture), name \(env.names[c] ?? "none")")
                    x += w + gap
                    rowH = max(rowH, h + 36)
                }
                page.y += rowH + 12
            }
        }
        // A hand of tiles: a run, a grey tile, a gold rim.
        page.text("손: 이어진 숫자(12–14), 센 적 없는 회색 칸, 가운데 카드(15)에 이어진 금빛 테두리", x: gap, y: page.y, size: 26, color: gold)
        page.y += 40
        var x = gap, rowH = 0
        for viewport in [wide, narrow] {
            var b = board(2, .early)
            b.center = .playing(card: 15, pot: 3, deckLeft: 20, guide: "내 차례", event: nil)
            let r = try await render(Spec(viewport: viewport, board: b), env: env)
            guard let layout = r.placed.layout, let img = crop(r, layout.seats[0].hand.insetBy(dx: -8, dy: -8)) else { continue }
            let w = Int(CGFloat(img.width) * 1.5), h = Int(CGFloat(img.height) * 1.5)
            page.text("\(Int(viewport.width))×\(Int(viewport.height)) · 내 손 [12, 13, 14, 27]", x: x, y: page.y, size: 20, color: grey)
            page.image(img, x: x, y: page.y + 28, w: w, h: h)
            x += w + gap
            rowH = max(rowH, h + 36)
        }
        page.y += rowH + 20

        // The long game name in its four places at 600x372, real and enlarged text.
        page.text("긴 이름 \"\(L(.ko).plazaChipGameName)\" · 네 곳 · 600×372 (줄이지 않음; 잘린 곳은 빨간 테두리)", x: gap, y: page.y, size: 30, color: gold)
        page.y += 50
        var cutPieces: [Bool: [String]] = [false: [], true: []]
        for enlarged in [false, true] {
            page.text(enlarged ? "글자 1.5배 (윈도우 글자 크기를 키운 모습)" : "보통 글자", x: gap + (enlarged ? 1300 : 0), y: page.y, size: 24, color: grey)
        }
        page.y += 36
        // Invitation, roster and banner come through the HUD's other panels.
        for piece in 0..<4 {
            var rowH = 0
            for enlarged in [false, true] {
                let x = gap + (enlarged ? 1300 : 0)
                let (img, cut, label) = try await namePiece(piece, enlarged: enlarged, env: env)
                page.text(label + (cut.isEmpty ? " · 잘림 없음" : " · 잘린 곳 \(cut.count): " + cut.joined(separator: ", ")), x: x, y: page.y, size: 20, color: cut.isEmpty ? grey : red)
                page.image(img, x: x, y: page.y + 28, w: 600 * 2 - 0, h: 372 * 2 - 0)
                cutPieces[enlarged, default: []] += cut
                rowH = max(rowH, 372 * 2 + 40)
                _ = rowH
            }
            page.y += 372 * 2 + 50
        }
        for enlarged in [false, true] {
            let c = cutPieces[enlarged] ?? []
            page.text("\(enlarged ? "글자 1.5배" : "보통 글자"): 잘린 곳 \(c.count)곳 \(c.isEmpty ? "" : "(" + c.joined(separator: ", ") + ")")", x: gap + (enlarged ? 1300 : 0), y: page.y, size: 26, color: c.isEmpty ? .white : red)
            notes.append("long name \(enlarged ? "enlarged" : "real"): cut pieces \(c.count) \(c)")
        }
        page.y += 40
        try page.finish(to: out.appendingPathComponent("chip-3-cards-and-name.png"))
    }

    /// One of the four places the game's name shows, rendered at 600x372; returns the picture (at 2x), the cut pieces found and its label.
    private func namePiece(_ piece: Int, enlarged: Bool, env: Env) async throws -> (CGImage, [String], String) {
        let g = graphics(enlarged)
        let l = L(.ko)
        let viewport = narrow, scale: CGFloat = 2
        let ctx = K.context(Int(viewport.width * scale), Int(viewport.height * scale))
        var cut: [String] = []
        switch piece {
        case 0, 1:
            let game = PlazaGameModel(), overlay = PlazaOverlayModel()
            let pills = PlazaPillsPanel(model: overlay)
            let card = PlazaGameCardPanel(game: game, overlay: overlay, pills: pills)
            let hud = PlazaHUD(panels: [card, pills], graphics: g)
            let host = RecordingPanelHost()
            hud.setViewport(viewport, scale: scale)
            hud.host = host
            if piece == 0 {
                game.card = PlazaGameView.Card(title: l.plazaGameCardTitle(host: "하늘", game: l.plazaChipGameName),
                                               lines: l.plazaGameRules(.chip) + [l.plazaRecruitingOf(players: 3, of: PlazaGameKind.chip.maxPlayers, seconds: 24)],
                                               buttons: [PlazaGameView.Button(label: l.plazaGameButtonJoin, action: "join"), PlazaGameView.Button(label: l.plazaGameButtonDecline, action: "decline")])
            } else {
                overlay.gameStatus = "\(l.plazaChipGameName) 진행 중 · 남은 11장"
                overlay.banner = "🏆 \(l.plazaChipGameName) 공동 1등: 하늘 · 지아"
            }
            for _ in 0..<40 { await Task.yield() }
            try paint(ctx, hud: hud, host: host, viewport: viewport, scale: scale, map: env.map, ids: [.gameCard, .pills])
            let frames = hud.layout(viewport: viewport, scale: scale)
            func outline(_ r: CGRect) {
                ctx.setStrokeColor(red.cgColor); ctx.setLineWidth(3 * scale)
                ctx.stroke(CGRect(x: r.minX * scale, y: (viewport.height - r.maxY) * scale, width: r.width * scale, height: r.height * scale).insetBy(dx: -4, dy: -4))
            }
            if piece == 0, let f = frames[.gameCard] {
                let placed = card.placed
                let widest = placed.map { p in p.lines.map(\.frame.width).max() ?? 0 } ?? 0
                notes.append("invitation \(enlarged ? "enlarged" : "real"): panel \(f), widest line \(widest)")
                if f.minX < 0 || f.maxX > viewport.width { cut.append("초대장"); outline(f) }
            } else if piece == 1, let f = frames[.pills] {
                let (_, pills) = pills.stack(in: viewport, scale: scale, text: g.text)
                for pill in pills {
                    let full = g.text.line(pill.text, font: pill.style.font).width
                    let shown = pill.lines.map(\.line.width).max() ?? 0
                    let widest = pill.lines.map(\.line.width).max() ?? 0
                    let isRoster = pill.text.contains("진행 중")
                    let wrappedWide = !isRoster && pill.lines.contains { $0.line.width > PlazaPanelStyle.bannerWidth - 2 * pill.style.padding.width + 0.5 }
                    if (isRoster && shown + 0.5 < full) || wrappedWide {
                        cut.append(isRoster ? "명단 줄" : "결과 배너")
                        outline(CGRect(x: f.minX + pill.frame.minX, y: f.minY + pill.frame.minY + 4, width: pill.frame.width, height: pill.frame.height))
                    }
                    notes.append("pill \(isRoster ? "roster" : "banner") \(enlarged ? "enlarged" : "real"): text width \(full), shown \(shown), widest line \(widest), lines \(pill.lines.count)")
                }
            }
            return (try XCTUnwrap(ctx.makeImage()), cut, piece == 0 ? "초대장" : "명단 줄과 결과 배너")
        default:
            let b = board(5, piece == 2 ? .countdown : .result)
            let r = try await render(Spec(viewport: viewport, board: b, enlarged: enlarged), env: env)
            var image = r.image
            for f in r.issues { notes.append("table head cell \(piece == 2 ? "countdown" : "result") \(enlarged ? "enlarged" : "real") ISSUE \(f.what) \(f.frame)") }
            if let h = r.issues.first(where: { $0.what.contains("plateHead") && !$0.what.hasPrefix("overlap") }), r.placed.items.contains(where: { $0.kind == .plateHead && $0.text == l.plazaChipGameName }) { notes.append("head cut by issue: \(h.what)"); cut.append(piece == 2 ? "탁자 머리글(카운트다운)" : "탁자 머리글(결과)") }
            if let head = r.placed.items.first(where: { $0.kind == .plateHead }) {
                if head.text != l.plazaChipGameName {
                    cut.append(piece == 2 ? "탁자 머리글(카운트다운)" : "탁자 머리글(결과)")
                    let c = K.context(image.width, image.height)
                    c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                    c.setStrokeColor(red.cgColor); c.setLineWidth(3 * scale)
                    c.stroke(CGRect(x: head.frame.minX * scale, y: (viewport.height - head.frame.maxY) * scale, width: head.frame.width * scale, height: head.frame.height * scale).insetBy(dx: -4, dy: -4))
                    image = try XCTUnwrap(c.makeImage())
                }
                notes.append("table head \(piece == 2 ? "countdown" : "result") \(enlarged ? "enlarged" : "real"): shown \"\(head.text)\" textWidth \(head.textWidth) frame \(head.frame)")
            } else { notes.append("table head \(piece == 2 ? "countdown" : "result") \(enlarged ? "enlarged" : "real"): no head drawn (plate shed it)") }
            return (image, cut, piece == 2 ? "탁자 머리글 · 카운트다운" : "탁자 머리글 · 결과")
        }
    }

    // MARK: page 4

    private func pageChip(_ env: Env, out: URL) async throws {
        let gap = 24
        let page = Page(width: 2000)
        header(page, "싫어요, 아니 좋아요 · 고른 칩: relic-copper, 테두리 바꿈 (샘플 데이터)", [sampleNote,
            "카드 위(×3), 자리 옆(×9), 내 칩(×6), 내 손 옆, 4배. 그림이 도착하기 전과 받지 못했을 때는 그린 금빛 원반(대체)이다.",
            "칩 그림은 실행 중에 받아 쓴다(저장소에 없다). 테두리: (49,49,49) → (86,62,20) (몸통 (206,148,49)의 0.42배)."])
        var board = self.board(5, .early)
        board.seats[1].chips = 9
        for (picture, title) in [(true, "고른 그림 (받은 뒤)"), (false, "대체: 그린 원반 (받기 전, 받지 못함)")] {
            page.text(title, x: gap, y: page.y, size: 30, color: gold)
            page.y += 46
            for viewport in [wide, narrow] {
                let big = try await render(Spec(viewport: viewport, board: board, pickedPicture: picture), env: env)
                let huge = try await render(Spec(viewport: viewport, board: board, pickedPicture: picture, scale: 4), env: env)
                var x = gap, rowH = 0
                func place(_ title: String, _ r: Rendered, _ frame: CGRect?, perPoint: CGFloat) {
                    guard let frame, let image = crop(r, frame) else { return }
                    let w = Int(CGFloat(image.width) / r.scale * perPoint), h = Int(CGFloat(image.height) / r.scale * perPoint)
                    page.text(title, x: x, y: page.y, size: 18, color: grey)
                    page.image(image, x: x, y: page.y + 26, w: w, h: h)
                    x += max(w, 150) + gap
                    rowH = max(rowH, 30 + h)
                }
                let label = "\(Int(viewport.width))×\(Int(viewport.height))"
                page.text(label, x: x, y: page.y, size: 22, color: .white)
                x += 150
                place("카드 위 ×3 (\(label))", big, big.placed.items.first { $0.kind == .pot }?.frame.insetBy(dx: -4, dy: 0), perPoint: 3)
                place("자리 옆 ×9", big, big.placed.items.first { $0.kind == .chips && $0.seat == 1 }?.frame.insetBy(dx: -4, dy: 0), perPoint: 3)
                place("내 칩 ×6", big, big.placed.items.first { $0.kind == .mineChip }?.frame.insetBy(dx: -4, dy: 0), perPoint: 3)
                if let l = big.placed.layout { place("내 손 옆", big, l.mine.union(l.seats[0].hand).insetBy(dx: -4, dy: -4), perPoint: 2) }
                if let mine = huge.placed.items.first(where: { $0.kind == .mineChip }) {
                    place("칩만 4배", huge, CGRect(x: mine.frame.minX - 1, y: mine.frame.minY - 1, width: mine.frame.height + 2, height: mine.frame.height + 2), perPoint: 4)
                }
                if picture, viewport == narrow, let chips = big.placed.items.first(where: { $0.kind == .chips && $0.seat == 1 }) {
                    notes.append("picked chip by a seat at 600x372: seat chips row \(chips.frame) (point size)")
                }
                page.y += rowH + 20
            }
        }
        try page.finish(to: out.appendingPathComponent("chip-4-picked-chip.png"))
    }

    // MARK: hidden card looks

    /// Five seats with hidden cards: in play mine shows (28, next to my 27, so it is grey; my 22 is next to the card in the middle) and the others lie
    /// face down (seat 1 has taken nothing, seat 2 has many cards); at the result every one shows.
    private func hiddenBoard(result: Bool) -> PlazaChipBoard {
        var b = board(5, result ? .result : .early)
        b.seats[4].name = Self.people[4].name
        let mineHidden = [28, 6, 10, 34, 3]
        var hands: [[Int]] = [[12, 13, 14, 22, 27], [], [5, 7, 9, 11, 15, 17, 19, 24, 26], [8, 31], [4, 30, 33]]
        if result { hands[1] = [16, 18] }
        for i in b.seats.indices {
            b.seats[i].cards = hands[i]
            b.seats[i].hidden = result || i == 0 ? .shown(mineHidden[i]) : .faceDown
            b.seats[i].score = PlazaChip.score(cards: hands[i] + (b.seats[i].hidden.map { h -> [Int] in if case .shown(let n) = h { return [n] } else { return [] } } ?? []), chips: b.seats[i].chips)
        }
        if !result { b.mine = PlazaChipBoard.Mine(canPass: true, pot: 3, scoreIfTaken: PlazaChip.score(cards: hands[0] + [28, 21], chips: b.seats[0].chips + 3)) }
        return b
    }

    /// `hidden-looks.png`: the three looks of the hidden card, each in play and at the result, with the hands zoomed.
    func testWriteHiddenLooks() async throws {
        guard let dir = ProcessInfo.processInfo.environment["PTB_PLAZA_HUD_OUT"] else { throw XCTSkip("PTB_PLAZA_HUD_OUT not set") }
        let out = URL(fileURLWithPath: dir)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let map = try XCTUnwrap(PlatformPlaza.tileSheet().map { PlazaTileArt.mapImage(PlazaMapData.map, sheet: $0, tallGrass: nil) })
        let env = Env(map: map)
        for p in Self.people { _ = await env.icons.sprite(speciesID: p.species, shiny: false, form: nil) }
        let gap = 24
        let page = Page(width: 2000)
        header(page, "싫어요, 아니 좋아요 · 숨긴 카드 모양 후보 (샘플 데이터)", [sampleNote,
            "왼쪽: 한 판 중(나는 숨긴 카드 28이 보이고 27 옆이라 회색, 22는 가운데 카드 21 옆이라 금테). 오른쪽: 결과(모두 공개). 아래 확대: 내 손 · 2번 자리(가져간 카드 없음) · 3번 자리(카드 많음)."])
        for (n, look) in [(1, PlazaChip.Shows.HiddenLook.slate), (2, .violet), (3, .caption)] {
            page.text("\(n)번 \(look)", x: gap, y: page.y, size: 36, color: gold)
            page.y += 50
            let play = try await render(Spec(viewport: wide, board: hiddenBoard(result: false), look: look), env: env)
            let over = try await render(Spec(viewport: wide, board: hiddenBoard(result: true), look: look), env: env)
            var rowH = put(page, play, x: gap, y: page.y, zoom: 1, label: "\(n)번 · 한 판 중")
            rowH = max(rowH, put(page, over, x: gap + 960 + gap, y: page.y, zoom: 1, label: "\(n)번 · 결과"))
            page.y += rowH + 8
            for (label, r) in [("한 판 중", play), ("결과", over)] {
                guard let layout = r.placed.layout else { continue }
                var x = gap, zoomH = 0
                for seat in [0, 1, 2] {
                    guard let image = crop(r, layout.seats[seat].hand.insetBy(dx: -4, dy: -4)) else { continue }
                    let w = Int(CGFloat(image.width) / r.scale * 3), h = Int(CGFloat(image.height) / r.scale * 3)
                    page.text("\(label) · 자리 \(seat)", x: x, y: page.y, size: 16, color: grey)
                    page.image(image, x: x, y: page.y + 22, w: w, h: h)
                    x += w + gap
                    zoomH = max(zoomH, h + 22)
                }
                page.y += zoomH + 10
            }
            page.y += 20
            notes.append("hidden look \(look): play issues \(play.issues.map(\.what)), result issues \(over.issues.map(\.what))")
        }
        try page.finish(to: out.appendingPathComponent("hidden-looks.png"))
        try notes.joined(separator: "\n").write(to: out.appendingPathComponent("hidden-looks.txt"), atomically: true, encoding: .utf8)
        print("CHIP hidden looks written to \(out.path)")
    }

    // MARK: entry

    func testWriteTableSheet() async throws {
        guard let dir = ProcessInfo.processInfo.environment["PTB_PLAZA_HUD_OUT"] else { throw XCTSkip("PTB_PLAZA_HUD_OUT not set") }
        let out = URL(fileURLWithPath: dir)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let map = try XCTUnwrap(PlatformPlaza.tileSheet().map { PlazaTileArt.mapImage(PlazaMapData.map, sheet: $0, tallGrass: nil) })
        let env = Env(map: map)
        let icons = env.icons
        for p in Self.people { _ = await icons.sprite(speciesID: p.species, shiny: false, form: nil) }
        for c in [4, 21, 25, 35, 15, 20] { _ = await icons.sprite(speciesID: c, shiny: false, form: nil) }
        for c in [4, 15, 20, 21, 25, 35] { if let name = await koName(c) { env.names[c] = name } }
        if let item = await PopoverItemImages.load(name: PlazaChip.chipItem), let picture = PlazaChip.chipPicture(item) {
            env.chip = picture
            notes.append("chip \(PlazaChip.chipItem) downloaded: \(picture.width)x\(picture.height) after the trim")
        } else { notes.append("chip \(PlazaChip.chipItem) NOT downloaded: every chip is the disc") }
        notes.append("names fetched: \(env.names.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ", "))")
        try await pageLayout(env, out: out)
        try await pageSmallWindow(env, out: out)
        try await pageCardsAndName(env, out: out)
        try await pageChip(env, out: out)
        try notes.joined(separator: "\n").write(to: out.appendingPathComponent("chip-sheet.txt"), atomically: true, encoding: .utf8)
        print("CHIP sheet written to \(out.path)")
    }

    /// `assets/screenshot-plaza-chip-pass.png`: five players on my turn, 960x640 (sample data: invented names, the mockup's Pokémon numbers). Rendered at
    /// 2x and drawn down to the window's own size, as the berry five screenshot is.
    func testWriteScreenshot() async throws {
        guard let dir = ProcessInfo.processInfo.environment["PTB_PLAZA_HUD_OUT"] else { throw XCTSkip("PTB_PLAZA_HUD_OUT not set") }
        let out = URL(fileURLWithPath: dir)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let map = try XCTUnwrap(PlatformPlaza.tileSheet().map { PlazaTileArt.mapImage(PlazaMapData.map, sheet: $0, tallGrass: nil) })
        let env = Env(map: map)
        for p in Self.people { _ = await env.icons.sprite(speciesID: p.species, shiny: false, form: nil) }
        for c in [4, 21, 12, 13, 14, 27, 8, 19, 5, 22, 9, 31, 16, 24, 30] { _ = await env.icons.sprite(speciesID: c, shiny: false, form: nil) }
        for c in [4, 21, 12, 13, 14, 27, 8, 19, 5, 22, 9, 31, 16, 24, 30] { if let name = await koName(c) { env.names[c] = name } }
        if let item = await PopoverItemImages.load(name: PlazaChip.chipItem), let picture = PlazaChip.chipPicture(item) { env.chip = picture }
        // One possible position, checked by hand: 5 players start with 11 chips and 24 cards are in play. 12 cards are taken (4 + 2 + 2 + 2 + 2), the
        // card on the table is the 13th and 11 remain; the chips are 55 in all: 6 + 12 + 11 + 11 + 12 on the seats and 3 on the card (three passes).
        // Scores: me 12 + 27 - 6 = 33 (13 and 14 follow 12), 하늘 4 + 30 - 12 = 22, 민수 8 + 19 - 11 = 16, 지원 5 + 22 - 11 = 16, 도윤 9 + 31 - 12 = 28.
        // Taking 21 would make me 12 + 21 + 27 - 9 = 51. 도윤 sits just before me and passed last, so it is my turn.
        let l = L(.ko)
        let hands: [[Int]] = [[12, 13, 14, 27], [4, 30], [8, 19], [5, 22], [9, 31]], chips = [6, 12, 11, 11, 12]
        let seats = (0..<5).map { i in
            PlazaChipBoard.Seat(id: "m\(i)", name: Self.people[i].name, nameColor: PlazaColor(hex: PlazaNameColor.hexes[i % PlazaNameColor.hexes.count]),
                                mon: TeamMonSummary(speciesID: Self.people[i].species, isShiny: false, form: nil, speciesName: nil, gender: nil),
                                chips: chips[i], cards: hands[i], score: PlazaChip.score(cards: hands[i], chips: chips[i]), state: .playing)
        }
        XCTAssertEqual(seats.map(\.score), [33, 22, 16, 16, 28])
        XCTAssertEqual(chips.reduce(0, +) + 3, 5 * PlazaChip.startingChips(players: 5))
        let table = PlazaChipBoard(seats: seats, center: .playing(card: 21, pot: 3, deckLeft: 11, guide: l.plazaChipMyTurn, event: l.plazaChipPassed(nickname: Self.people[4].name)),
                                   turn: 0, bar: PlazaTableBar.make(left: 11),
                                   mine: PlazaChipBoard.Mine(canPass: true, pot: 3, scoreIfTaken: PlazaChip.score(cards: hands[0] + [21], chips: chips[0] + 3)),
                                   chatOpen: false, note: nil, step: 12, last: PlazaChipBoard.Last(seat: 4, take: false, chips: 0, step: 12))
        XCTAssertEqual(table.mine?.scoreIfTaken, 51)
        let r = try await render(Spec(viewport: wide, board: table), env: env)
        let ctx = K.context(Int(wide.width), Int(wide.height))
        ctx.interpolationQuality = .high
        ctx.draw(r.image, in: CGRect(origin: .zero, size: wide))
        try K.write(try XCTUnwrap(ctx.makeImage()), out.appendingPathComponent("screenshot-plaza-chip-pass.png"))
        print("CHIP screenshot: issues \(r.issues.map(\.what)) names \(env.names.count) chip \(env.chip != nil)")
    }
}
