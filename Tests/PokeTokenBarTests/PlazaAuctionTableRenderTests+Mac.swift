import XCTest
import AppKit
import CoreText
@testable import PokeTokenBar

/// The sheet the owner checks the number auction table on (sample data: invented names, the mockup's Pokémon numbers, invented texts where the real
/// ones are not written yet). Every cell is the real panel, offscreen, over the plaza's own map; Pokémon pictures and Korean species names come
/// through the app's own loaders (this render reaches the network for public sprite, name and item data only; a picture or name that did not arrive
/// shows its fallback and is marked). With `PTB_PLAZA_HUD_OUT` set, `auction-sheet.png` and a text sidecar `auction-sheet.txt` are written there.
/// No window is created or shown.
@MainActor final class PlazaAuctionTableRenderTests: XCTestCase {
    private typealias K = PlazaPanelRenderTests
    private typealias Page = PlazaChipTableRenderTests.Page
    private typealias Board = PlazaAuctionBoard
    private let narrow = CGSize(width: 600, height: 372), wide = CGSize(width: 960, height: 640)
    private let red = NSColor(srgbRed: 1, green: 0.1, blue: 0.1, alpha: 1)
    private let gold = NSColor(srgbRed: 0.95, green: 0.76, blue: 0.31, alpha: 1), grey = NSColor(white: 0.85, alpha: 1)

    // MARK: sources

    @MainActor private final class Env {
        let icons = PlazaStoreIconSource()
        var map: PlazaImage
        var names: [Int: String] = [:]
        /// Item name → its picture with the outline swapped, and what was measured.
        var items: [String: (image: CGImage, note: String)] = [:]
        var notes: [String] = []
        init(map: PlazaImage) { self.map = map }
    }

    private func koName(_ n: Int) async -> String? {
        guard let names = try? await PokemonNameClient.shared.names(for: PokemonNameResource(kind: .pokemonSpecies, name: String(n))) else { return nil }
        return PokemonNameLocalization.resolve(names, preferredCodes: AppLanguage.ko.apiCodes)
    }

    // MARK: boards

    private static let people: [(name: String, species: Int)] = [("하늘", 25), ("지아", 133), ("민수", 7), ("유진", 39), ("도윤", 1), ("서연", 4)]
    private static let longName = "가나다라마바사아자차카타"

    private enum Phase { case early, late, reveal, result }

    private static func shuffled(_ a: [Int], seed: UInt64) -> [Int] {
        var out = a, g = PlazaSplitMix64(seed: seed)
        for i in stride(from: out.count - 1, to: 0, by: -1) { out.swapAt(i, Int(g.next() % UInt64(i + 1))) }
        return out
    }

    /// Five cards left (round 11): mine are fixed, the others drawn from a seed.
    private static func lateHeld(_ i: Int) -> [Int] { i == 0 ? [2, 5, 9, 12, 14] : Array(shuffled(Array(1...15), seed: UInt64(70 + i)).prefix(5)).sorted() }
    private static let lateTaken: [[Int]] = [[10, -5, 3], [7, -2, 1, 4, -1, 8, 6, 2], [], [9, -4], [5], [-3, 6]]

    private func board(_ n: Int, _ phase: Phase) -> Board {
        let l = L(.ko)
        let late = phase != .early
        let played: Set<Int> = phase == .late ? Set([1, 2].filter { $0 < n }) : phase == .reveal ? Set(0..<n) : []
        // The reveal: 12 12 cancel and 15 takes the carried +7 +6 with the round's +4. Two players have no third seat: their 12 12 cancel and nobody takes.
        let cards: [Int] = n == 2 ? [12, 12] : n == 4 ? [12, 15, 12, 9] : [12, 15, 12, 7, 3, 10]
        let winner: Int? = n == 2 ? nil : 1
        let pot: [Int] = phase == .early ? [8] : phase == .late ? [-3, 6] : [7, 6, 4]
        let seats = (0..<n).map { i -> Board.Seat in
            var held = late ? Self.lateHeld(i) : Array(1...15)
            if phase == .reveal { held.removeAll { $0 == cards[i] } }
            if played.contains(i), held.count == 5 { held.remove(at: 2) }
            if phase == .reveal, held.count == 5 { held.remove(at: 2) }
            var taken = late ? Self.lateTaken[i] : []
            if phase == .reveal, winner == i { taken += pot }
            return Board.Seat(id: "m\(i)", name: i == n - 1 && n >= 4 ? Self.longName : Self.people[i].name,
                              nameColor: PlazaColor(hex: PlazaNameColor.hexes[i % PlazaNameColor.hexes.count]),
                              mon: TeamMonSummary(speciesID: Self.people[i].species, isShiny: false, form: nil, speciesName: nil, gender: nil),
                              held: held, taken: taken, played: played.contains(i), state: .playing)
        }
        let center: Board.Center
        switch phase {
        case .early: center = .playing(pot: pot, deckLeft: 14, event: nil, line: l.plazaAuctionPickGuide, reveal: nil)
        case .late: center = .playing(pot: pot, deckLeft: 4, event: "지아님이 12 내고 +9 가져갔어요", line: l.plazaAuctionPickGuide, reveal: nil)
        case .reveal:
            let reveal = Board.Reveal(cards: cards, cancelled: [12], winner: winner, pot: pot)
            let event = n == 2 ? "12 꽝 · 카드는 다음 판으로 넘어가요" : "\(seats[1].name)님이 15 내고 +17 가져갔어요 · 12 꽝(\(seats[0].name), \(seats[2].name))"
            center = .playing(pot: pot, deckLeft: 3, event: event, line: "다음 카드가 곧 나와요", reveal: reveal)
        case .result:
            var lines = ["\(seats[1].name)님이 이겼어요!"]
            for place in 1...n { lines.append("\(place)등 \(seats[(place) % n].name) \(20 - place)점 · +13 +1") }
            if n == 2 { lines.append("빠진 점수 카드 +2 -4 +9") }
            lines += ["아무도 못 가져간 카드 +3", "스페이스나 Esc로 닫기"]
            center = .result(lines: lines)
        }
        let picking = phase == .early || phase == .late
        let me = seats[0]
        return Board(seats: seats, center: center, bar: phase == .early ? PlazaTableBar.make(left: 12) : phase == .late ? PlazaTableBar.make(left: 4) : nil,
                     selected: picking ? (phase == .early ? 8 : 9) : nil, canPlay: picking, score: me.taken.reduce(0, +), twoPlayer: n == 2, chatOpen: false, note: nil,
                     revealed: phase == .early ? 0 : 10)
    }

    // MARK: one cell

    private struct Spec {
        var viewport: CGSize
        var board: Board
        var enlarged = false
        var scale: CGFloat = 2
        var chat: Chat = .none
        enum Chat { case none, open }
    }

    private struct Rendered {
        var image: CGImage
        var placed: PlazaAuctionTablePanel.Placed
        var issues: [(what: String, frame: CGRect)]
        var viewport: CGSize
        var scale: CGFloat
        var logLines = 0
    }

    private func graphics(_ enlarged: Bool) -> any PlazaGraphics { enlarged ? PlazaBerryTablePanelTests.EnlargedGraphics(factor: 1.5) : PlatformPlaza.graphics }

    private func openCorner(_ viewport: CGSize, scale: CGFloat, graphics g: any PlazaGraphics, seats n: Int) -> (corner: CGRect, logHeight: CGFloat, lines: Int) {
        let text = g.text
        let closed = PlazaAuctionTableLayout.make(viewport: viewport, seats: n, scale: scale, text: text, corner: nil)
        let bar = PlazaChipTablePanelTests.barHeight(text)
        for lines in [4, 3, 2, 1, 0] {
            var height: CGFloat = 0
            if lines > 0 {
                let log = PlazaChatLog()
                for i in 0..<lines { log.append(time: Date(timeIntervalSince1970: 1_700_000_000), name: "지아", text: "줄 \(i)", color: PlazaNameColor.palette[0]) }
                log.isReduced = true
                let panel = PlazaChatLogPanel(log: log)
                panel.scrollIndicator.isDisabled = true
                panel.inputHeight = bar
                height = panel.size(in: viewport, scale: scale, text: text).height
            }
            if let corner = PlazaTableChat.corner(viewport: viewport, barHeight: bar, fieldOpen: true, logHeight: height), closed.cornerClearsCentre(corner) { return (corner, height, lines) }
        }
        return (PlazaTableChat.inputBar(viewport: viewport, barHeight: bar), 0, 0)
    }

    private func issues(_ placed: PlazaAuctionTablePanel.Placed, viewport: CGSize) -> [(what: String, frame: CGRect)] {
        var found: [(String, CGRect)] = []
        let window = CGRect(origin: .zero, size: viewport)
        for (i, a) in placed.items.enumerated() {
            if a.textWidth > a.frame.width + 0.01 { found.append(("text wider than its frame: \(a.kind) \(a.text)", a.frame)) }
            if !PlazaTestGeometry.inside(a.frame, window) { found.append(("off the window: \(a.kind) \(a.text)", a.frame)) }
            if a.text.hasSuffix("…"), a.text != L(.ko).plazaAuctionPicking, a.kind != .name {   // a long seat name ends in an ellipsis by convention
                found.append(("cut with an ellipsis: \(a.kind) \(a.text)", a.frame))
            }
            for b in placed.items[(i + 1)...] where PlazaTestGeometry.overlaps(a.frame, b.frame) {
                if (a.kind == .bubble && b.kind == .cell) || (a.kind == .cell && b.kind == .bubble) { continue }
                found.append(("overlap: \(a.kind) \(a.text) / \(b.kind) \(b.text)", a.frame.union(b.frame)))
            }
        }
        for name in placed.handNames where name.textWidth > name.frame.width + 0.01 { found.append(("hand card name wider than its band: \(name.text)", name.frame)) }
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
        let model = PlazaAuctionModel()
        model.names = env.names
        let chat = PlazaTableChatModel()
        let clock = PlazaAnimationClock(interval: 1.0 / 30, schedule: { _, _ in {} })
        let panel = PlazaAuctionTablePanel(model: model, chat: chat, icons: env.icons, art: .plain, reduceMotion: { true }, clock: clock)
        var panels: [any PlazaPanel] = [panel]
        var lines = 0
        let open = s.chat == .open
        var logPanel: PlazaChatLogPanel?
        if open {
            lines = openCorner(s.viewport, scale: s.scale, graphics: g, seats: n).lines
            let log = PlazaChatLog()
            let said = ["다들 안녕하세요", "이번 판 시작해요", "저는 8 낼게요", "좋아요"]
            for i in 0..<lines { log.append(time: Date(timeIntervalSince1970: 1_796_000_000 + Double(i) * 60), name: Self.people[(i + 1) % n].name, text: said[i],
                                            color: PlazaColor(hex: PlazaNameColor.hexes[(i + 2) % PlazaNameColor.hexes.count])) }
            log.isReduced = true
            let lp = PlazaChatLogPanel(log: log)
            lp.scrollIndicator.isDisabled = true
            panels.append(lp)
            logPanel = lp
        }
        let hud = PlazaHUD(panels: panels, graphics: g)
        let host = RecordingPanelHost()
        hud.setViewport(s.viewport, scale: s.scale)
        hud.host = host
        hud.suppressed = PlazaTableChat.suppressed(hud.panels.map(\.id), table: .auctionTable, fieldOpen: open)
        if open, let logPanel {
            logPanel.inputHeight = PlazaChipTablePanelTests.barHeight(g.text)
            chat.logHeight = lines > 0 ? logPanel.size(in: s.viewport, scale: s.scale, text: g.text).height : 0
            chat.fieldOpen = true
            chat.barHeight = PlazaChipTablePanelTests.barHeight(g.text)
            let bubbles = [1: "안녕하세요!", 3: "오늘 점심 뭐 먹을지 아직 못 정했는데 다들 추천 좀 해 주세요", 5: "좋아요"]
            for (seat, line) in bubbles where seat < n { chat.show(line, by: "m\(seat)", at: 0) }
        }
        panel.prefetch(cards: Array(1...15))
        model.board = s.board
        for _ in 0..<40 { await Task.yield() }
        for _ in 0..<3 {
            try await Task.sleep(for: .milliseconds(60))
            for _ in 0..<10 { await Task.yield() }
        }
        let ctx = K.context(Int(s.viewport.width * s.scale), Int(s.viewport.height * s.scale))
        try paint(ctx, hud: hud, host: host, viewport: s.viewport, scale: s.scale, map: env.map, ids: [.auctionTable, .chatLog])
        if open { drawBarStandIn(ctx, viewport: s.viewport, scale: s.scale, text: g.text) }
        let found = issues(panel.placed, viewport: s.viewport)
        for f in found {
            ctx.setStrokeColor(red.cgColor)
            ctx.setLineWidth(2 * s.scale)
            ctx.stroke(CGRect(x: f.frame.minX * s.scale, y: (s.viewport.height - f.frame.maxY) * s.scale, width: f.frame.width * s.scale, height: f.frame.height * s.scale).insetBy(dx: -2, dy: -2))
        }
        return Rendered(image: try XCTUnwrap(ctx.makeImage()), placed: panel.placed, issues: found, viewport: s.viewport, scale: s.scale, logLines: lines)
    }

    private func crop(_ r: Rendered, _ frame: CGRect) -> CGImage? {
        let s = r.scale
        let rect = CGRect(x: frame.minX * s, y: frame.minY * s, width: frame.width * s, height: frame.height * s)
            .intersection(CGRect(x: 0, y: 0, width: r.image.width, height: r.image.height)).integral
        return r.image.cropping(to: rect)
    }

    // MARK: the sheet

    private var notes: [String] = []

    private func describe(_ label: String, _ r: Rendered) -> [String] {
        var out = ["== \(label)"]
        if let layout = r.placed.layout { out.append("  hand shrink \(String(format: "%.2f", layout.handShrink)), seat shrink \(String(format: "%.2f", layout.seatShrink))") }
        out.append("  hand pictures on \(r.placed.handPictures.sorted()); hand names whole: \(r.placed.handNames.map(\.text))")
        for name in r.placed.items where name.kind == .name && name.text.hasSuffix("…") { out.append("  name elided (convention): \(name.text)") }
        if r.logLines > 0 { out.append("  chat log lines shown: \(r.logLines)") }
        out += r.issues.map { "  ISSUE \($0.what) \($0.frame)" }
        if r.issues.isEmpty { out.append("  no overlap or cut found") }
        return out
    }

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

    private let sampleNote = "sample data (invented names, the mockup's Pokemon numbers; invented texts where the real ones are not written yet). The input bar, where drawn, is a DRAWN STAND-IN. Red boxes mark a text wider than its frame, an ellipsis, an element off the window, or an overlap."

    private func pageBoards(_ page: Page, env: Env) async throws {
        let gap = 24, cols = [2, 4, 6]
        let phases: [(Phase, String)] = [(.early, "초반 · 고르는 중"), (.late, "후반 · 낸 뒤"), (.reveal, "공개 · 꽝과 가져감"), (.result, "결과")]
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
            if viewport == narrow {
                var b = board(6, .early)
                b.chatOpen = true
                let r = try await render(Spec(viewport: narrow, board: b, chat: .open), env: env)
                let h = put(page, r, x: gap, y: page.y, zoom: 1, label: "600×372 · 6명 · 말풍선 · 대화 줄 · 입력창(그려 넣음)", extra: "대화 줄 \(r.logLines)개, 말풍선 3곳, 고르는 중에 입력창 열림")
                let big = try await render(Spec(viewport: narrow, board: b, enlarged: true, chat: .open), env: env)
                let h2 = put(page, big, x: gap + 960 + gap, y: page.y, zoom: 1, label: "같은 판 · 글자 1.5배", extra: "대화 줄 \(big.logLines)개")
                page.y += max(h, h2) + 12
                let plain = try await render(Spec(viewport: narrow, board: board(6, .early), enlarged: true), env: env)
                let h3 = put(page, plain, x: gap, y: page.y, zoom: 1, label: "600×372 · 6명 · 초반 · 글자 1.5배 (입력창 닫힘)")
                let plainLate = try await render(Spec(viewport: narrow, board: board(6, .reveal), enlarged: true), env: env)
                let h4 = put(page, plainLate, x: gap + 960 + gap, y: page.y, zoom: 1, label: "600×372 · 6명 · 공개 · 글자 1.5배 (입력창 닫힘)")
                page.y += max(h3, h4) + 12
            }
        }
    }

    private func pageHands(_ page: Page, env: Env) async throws {
        let gap = 24
        page.text("손 · 15장과 9장 · 두 크기 (그림은 패널이 정한 대로: 넓은 카드에는 모두, 좁으면 고른 카드에만)", x: gap, y: page.y, size: 30, color: gold)
        page.y += 50
        for count in [15, 9] {
            var x = gap, rowH = 0
            for viewport in [wide, narrow] {
                var b = board(2, .early)
                if count == 9 { b.seats[0].held = [2, 3, 5, 7, 8, 10, 12, 14, 15]; b.selected = 8 }
                let r = try await render(Spec(viewport: viewport, board: b), env: env)
                let cards = r.placed.items.filter { $0.kind == .handCard }
                guard let first = cards.first else { continue }
                let area = cards.reduce(first.frame) { $0.union($1.frame) }.insetBy(dx: -8, dy: -8)
                guard let img = crop(r, area) else { continue }
                let w = Int(CGFloat(img.width) / r.scale * 1.5), h = Int(CGFloat(img.height) / r.scale * 1.5)
                let on = r.placed.handPictures.sorted()
                page.text("\(count)장 · \(Int(viewport.width))×\(Int(viewport.height)) · 그림 \(on.count)장 \(on.count <= 1 ? "(고른 카드만)" : "")", x: x, y: page.y, size: 20, color: grey)
                page.image(img, x: x, y: page.y + 28, w: w, h: h)
                notes.append("hand \(count) cards \(Int(viewport.width))x\(Int(viewport.height)): pictures on \(on), issues \(r.issues.count)")
                x += w + gap
                rowH = max(rowH, h + 36)
            }
            page.y += rowH + 16
        }
    }

    // MARK: long texts

    private func paintOnly(_ s: Spec, _ ids: [PlazaPanelID], hud: PlazaHUD, host: RecordingPanelHost, env: Env) throws -> CGContext {
        let ctx = K.context(Int(s.viewport.width * s.scale), Int(s.viewport.height * s.scale))
        try paint(ctx, hud: hud, host: host, viewport: s.viewport, scale: s.scale, map: env.map, ids: ids)
        return ctx
    }

    /// One of the four places the game's name shows, at 600x372 (2x picture): the invitation, the roster line and result banner, the countdown's table head, the result's.
    private func namePiece(_ piece: Int, enlarged: Bool, env: Env) async throws -> (CGImage, [String], String) {
        let g = graphics(enlarged)
        let l = L(.ko)
        let name = l.plazaAuctionGameName
        let viewport = narrow, scale: CGFloat = 2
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
                // The three rule lines are stand-ins (sample data): the game's own rules are written with its kind.
                game.card = PlazaGameView.Card(title: l.plazaGameCardTitle(host: Self.longName, game: name),
                                               lines: ["카드 15장 가운데 한 장을 골라 점수 카드에 값을 걸어요", "가장 큰 숫자가 점수 카드를 가져가요 · 같은 숫자는 꽝", "점수가 가장 높으면 이겨요 · 한 판 5~8분"]
                                                   + [l.plazaRecruitingOf(players: 3, of: PlazaAuction.maxPlayers, seconds: 24)],
                                               buttons: [PlazaGameView.Button(label: l.plazaGameButtonJoin, action: "join"), PlazaGameView.Button(label: l.plazaGameButtonDecline, action: "decline")])
            } else {
                overlay.gameStatus = "\(name) 진행 중 · 남은 카드 5장"
                overlay.banner = "🏆 \(name) 1등: 하늘 · 지아"
            }
            for _ in 0..<40 { await Task.yield() }
            let ctx = try paintOnly(Spec(viewport: viewport, board: board(2, .early)), [.gameCard, .pills], hud: hud, host: host, env: env)
            let frames = hud.layout(viewport: viewport, scale: scale)
            func outline(_ r: CGRect) {
                ctx.setStrokeColor(red.cgColor); ctx.setLineWidth(3 * scale)
                ctx.stroke(CGRect(x: r.minX * scale, y: (viewport.height - r.maxY) * scale, width: r.width * scale, height: r.height * scale).insetBy(dx: -4, dy: -4))
            }
            if piece == 0, let f = frames[.gameCard] {
                notes.append("invitation \(enlarged ? "enlarged" : "real"): panel \(f)")
                if f.minX < 0 || f.maxX > viewport.width { cut.append("초대장"); outline(f) }
            } else if piece == 1, let f = frames[.pills] {
                let stacked = pills.stack(in: viewport, scale: scale, text: g.text).pills
                for pill in stacked {
                    let full = g.text.line(pill.text, font: pill.style.font).width
                    let shown = pill.lines.map(\.line.width).max() ?? 0
                    let isRoster = pill.text.contains("진행 중")
                    let wrappedWide = !isRoster && pill.lines.contains { $0.line.width > PlazaPanelStyle.bannerWidth - 2 * pill.style.padding.width + 0.5 }
                    if (isRoster && shown + 0.5 < full) || wrappedWide {
                        cut.append(isRoster ? "명단 줄" : "결과 배너")
                        outline(CGRect(x: f.minX + pill.frame.minX, y: f.minY + pill.frame.minY + 4, width: pill.frame.width, height: pill.frame.height))
                    }
                    notes.append("pill \(isRoster ? "roster" : "banner") \(enlarged ? "enlarged" : "real"): text width \(full), shown \(shown), lines \(pill.lines.count)")
                }
            }
            return (try XCTUnwrap(ctx.makeImage()), cut, piece == 0 ? "초대장" : "명단 줄과 결과 배너")
        default:
            let phase: Phase = piece == 2 ? .early : .result
            var b = board(6, phase)
            if piece == 2 { b.center = .countdown(3); b.bar = nil; b.canPlay = false }
            let r = try await render(Spec(viewport: viewport, board: b, enlarged: enlarged), env: env)
            var image = r.image
            let word = piece == 2 ? "카운트다운" : "결과"
            for f in r.issues { notes.append("table head \(word) \(enlarged ? "enlarged" : "real") ISSUE \(f.what) \(f.frame)") }
            if let head = r.placed.items.first(where: { $0.kind == .plateHead }) {
                if head.text != name {
                    cut.append("탁자 머리글(\(word))")
                    let c = K.context(image.width, image.height)
                    c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                    c.setStrokeColor(red.cgColor); c.setLineWidth(3 * scale)
                    c.stroke(CGRect(x: head.frame.minX * scale, y: (viewport.height - head.frame.maxY) * scale, width: head.frame.width * scale, height: head.frame.height * scale).insetBy(dx: -4, dy: -4))
                    image = try XCTUnwrap(c.makeImage())
                }
                notes.append("table head \(word) \(enlarged ? "enlarged" : "real"): shown \"\(head.text)\" textWidth \(head.textWidth) frame \(head.frame)")
            } else { notes.append("table head \(word) \(enlarged ? "enlarged" : "real"): no head drawn (plate shed it)") }
            return (image, cut, "탁자 머리글 · \(word)")
        }
    }

    private func pageNames(_ page: Page, env: Env) async throws {
        let gap = 24, zoom: CGFloat = 1.2
        let w = Int(600 * zoom), h = Int(372 * zoom)
        page.text("긴 이름 \"\(L(.ko).plazaAuctionGameName)\" 과 긴 방장 이름 · 600×372 (줄이지 않음; 잘린 곳은 빨간 테두리)", x: gap, y: page.y, size: 30, color: gold)
        page.y += 50
        for enlarged in [false, true] {
            page.text(enlarged ? "글자 1.5배" : "보통 글자", x: gap, y: page.y, size: 24, color: grey)
            page.y += 34
            var cutAll: [String] = []
            for piece in 0..<4 {
                let (img, cut, label) = try await namePiece(piece, enlarged: enlarged, env: env)
                let x = gap + piece * (w + gap)
                page.text(label + (cut.isEmpty ? " · 잘림 없음" : " · 잘린 곳: " + cut.joined(separator: ", ")), x: x, y: page.y, size: 20, color: cut.isEmpty ? grey : red)
                page.image(img, x: x, y: page.y + 28, w: w, h: h)
                cutAll += cut
            }
            page.y += h + 40
            page.text("\(enlarged ? "글자 1.5배" : "보통 글자"): 잘린 곳 \(cutAll.count)곳 \(cutAll.isEmpty ? "" : "(" + cutAll.joined(separator: ", ") + ")")", x: gap, y: page.y, size: 26, color: cutAll.isEmpty ? .white : red)
            notes.append("long names \(enlarged ? "enlarged" : "real"): cut pieces \(cutAll.count) \(cutAll)")
            page.y += 44
        }
    }

    // MARK: the point-card candidates

    private static let candidatePairs: [(plus: String, minus: String)] = [("nugget", "black-sludge"), ("star-piece", "poison-barb"), ("big-nugget", "smoke-ball")]

    /// The item picture with its black outline swapped: the two darkest opaque colours become darker tones of the picture's body (its commonest other colour).
    private func prepared(_ item: PlazaImage) -> (image: CGImage, note: String)? {
        guard let cut = PlazaThrowItems.trimmed(item.pixels) else { return nil }
        var counts: [PlazaRGBA: Int] = [:]
        for y in 0..<cut.height { for x in 0..<cut.width where cut[x, y].a == 255 { counts[cut[x, y], default: 0] += 1 } }
        func lum(_ c: PlazaRGBA) -> Double { 0.299 * Double(c.r) + 0.587 * Double(c.g) + 0.114 * Double(c.b) }
        let dark = Array(counts.keys.sorted { lum($0) < lum($1) }.prefix(2))
        guard dark.count == 2, let body = counts.filter({ !dark.contains($0.key) }).max(by: { $0.value < $1.value })?.key else { return nil }
        func tone(_ f: Double) -> PlazaRGBA { PlazaRGBA(r: UInt8((Double(body.r) * f).rounded()), g: UInt8((Double(body.g) * f).rounded()), b: UInt8((Double(body.b) * f).rounded()), a: 255) }
        let swapped = PlazaThrowItems.swapped(cut, [(dark[0], tone(0.42)), (dark[1], tone(0.55))])
        return (PlazaImage(bitmap: swapped).cgImage, "darkest (\(dark[0].r),\(dark[0].g),\(dark[0].b)) and (\(dark[1].r),\(dark[1].g),\(dark[1].b)) -> body (\(body.r),\(body.g),\(body.b)) x0.42 / x0.55, \(cut.width)x\(cut.height)")
    }

    private func nsColor(_ hex: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }

    private func drawText(_ ctx: CGContext, _ s: String, centerX: CGFloat, baseline: CGFloat, size: CGFloat, color: NSColor) {
        let font = NSFont.systemFont(ofSize: size, weight: .heavy)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: font, .foregroundColor: color]))
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        ctx.textPosition = CGPoint(x: centerX - CGFloat(width) / 2, y: baseline)
        CTLineDraw(line, ctx)
    }

    private func fitted(_ picture: CGImage, in box: CGRect) -> CGRect {
        let k = min(box.width / CGFloat(picture.width), box.height / CGFloat(picture.height))
        let w = CGFloat(picture.width) * k, h = CGFloat(picture.height) * k
        return CGRect(x: box.midX - w / 2, y: box.midY - h / 2, width: w, height: h)
    }

    /// A candidate point card, drawn as the panel's plain card is (body, inset panel) with the item picture above the label. A test illustration: the
    /// panel itself draws only the plain card until the owner picks.
    private func candidateCard(_ value: Int, size: CGSize, zoom: CGFloat, picture: CGImage?) -> CGImage {
        let w = size.width * zoom, h = size.height * zoom
        let ctx = K.context(Int(w.rounded()), Int(h.rounded()))
        let plus = value > 0
        let r = CGRect(x: 0, y: 0, width: w, height: h), radius = w * 0.12, inset = max(2, (w * 0.08).rounded())
        ctx.setFillColor(nsColor(plus ? 0xF3D77A : 0x5B3A8C).cgColor)
        ctx.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)); ctx.fillPath()
        let p = r.insetBy(dx: inset, dy: inset)
        ctx.setFillColor(nsColor(plus ? 0xFFF6D6 : 0xE7DCF6).cgColor)
        ctx.addPath(CGPath(roundedRect: p, cornerWidth: max(1, radius - inset / 2), cornerHeight: max(1, radius - inset / 2), transform: nil)); ctx.fillPath()
        let ink = nsColor(plus ? 0x4A3505 : 0x2A1450)
        if let picture {
            let box = CGRect(x: p.minX + p.width * 0.1, y: p.minY + p.height * 0.42, width: p.width * 0.8, height: p.height * 0.5)
            ctx.interpolationQuality = .none
            ctx.draw(picture, in: fitted(picture, in: box))
            drawText(ctx, PlazaAuction.label(value), centerX: p.midX, baseline: p.minY + p.height * 0.1, size: p.height * 0.28, color: ink)
        } else {
            drawText(ctx, PlazaAuction.label(value), centerX: p.midX, baseline: p.midY - p.height * 0.1, size: p.height * 0.36, color: ink)
        }
        return ctx.makeImage()!
    }

    /// A taken row's pieces (`frames` are the plain row's, in points) with each item picture left of its label: each piece is as much wider as the
    /// picture needs, the gaps and heights are the plain row's.
    private func candidateRow(_ labels: [Int], frames: [CGRect], zoom: CGFloat, pictures: [CGImage?]) -> CGImage? {
        guard let first = frames.first, labels.count == frames.count else { return nil }
        var x: CGFloat = 2
        var laid: [CGRect] = []
        for (k, f) in frames.enumerated() {
            let w = f.width + (pictures[k] == nil ? 0 : f.height * 0.9)
            laid.append(CGRect(x: x, y: 2, width: w, height: f.height))
            x += w + (k + 1 < frames.count ? frames[k + 1].minX - f.maxX : 0)
        }
        let ctx = K.context(Int(((x + 2) * zoom).rounded()), Int(((first.height + 4) * zoom).rounded()))
        for (k, f) in laid.enumerated() {
            let v = labels[k], plus = v > 0
            let r = CGRect(x: f.minX * zoom, y: f.minY * zoom, width: f.width * zoom, height: f.height * zoom)
            ctx.setFillColor(nsColor(plus ? 0xF3D77A : 0x5B3A8C).cgColor)
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: r.height * 0.2, cornerHeight: r.height * 0.2, transform: nil)); ctx.fillPath()
            let ink = nsColor(plus ? 0x4A3505 : 0xE7DCF6)
            var textLeft = r.minX
            if let picture = pictures[k] {
                let side = r.height * 0.8
                let box = CGRect(x: r.minX + r.height * 0.1, y: r.minY + r.height * 0.1, width: side, height: side)
                ctx.interpolationQuality = .none
                ctx.draw(picture, in: fitted(picture, in: box))
                textLeft = box.maxX
            }
            drawText(ctx, PlazaAuction.label(v), centerX: (textLeft + r.maxX) / 2, baseline: r.minY + r.height * 0.22, size: r.height * 0.55, color: ink)
        }
        return ctx.makeImage()
    }

    private func pageCandidates(_ page: Page, env: Env) async throws {
        let gap = 24
        page.text("점수 카드 그림 후보 · 번호만 있고 고른 것은 없음 (후보 2~4의 그림은 실행 중에 받는다: 저장소에 없다)", x: gap, y: page.y, size: 30, color: gold)
        page.y += 46
        page.text("각 후보: 점수 카드 위(960×640, ×3) +8 과 -3 · 가져간 줄 \"+8 -3 +10\" (×4) · 카드만 ×4. 테두리: 그림의 가장 어두운 두 색을 몸통의 더 짙은 톤으로 바꿈. 후보 2~4의 카드는 패널의 기본 카드 모양에 그림을 얹은 시안(검증용 그림)이다.", x: gap, y: page.y, size: 18, color: grey)
        page.y += 34
        // The plain card as the panel draws it, at 4x, from real renders: the pot card of +8 and of -3 and my taken row.
        var plusBoard = board(4, .early), minusBoard = board(4, .early)
        plusBoard.seats[0].taken = [8, -3, 10]; minusBoard.seats[0].taken = [8, -3, 10]
        plusBoard.center = .playing(pot: [8], deckLeft: 14, event: nil, line: "", reveal: nil)
        minusBoard.center = .playing(pot: [-3], deckLeft: 14, event: nil, line: "", reveal: nil)
        let plusRender = try await render(Spec(viewport: wide, board: plusBoard, scale: 4), env: env)
        let minusRender = try await render(Spec(viewport: wide, board: minusBoard, scale: 4), env: env)
        guard let card = plusRender.placed.layout?.card else { return XCTFail("no layout") }
        let takenFrames = plusRender.placed.items.filter { $0.kind == .taken && $0.seat == 0 }.map(\.frame)
        let takenArea = takenFrames.dropFirst().reduce(takenFrames.first ?? .zero) { $0.union($1) }.insetBy(dx: -2, dy: -2)
        notes.append("candidate cell sizes: pot card \(card.size) points at 960x640, taken pieces \(takenFrames.map(\.size))")
        let pad: CGFloat = 3
        let cardArea = card.insetBy(dx: -pad, dy: -pad)
        func place(_ image: CGImage?, x: Int, y: Int, perPoint: CGFloat, ptWidth: CGFloat, ptHeight: CGFloat, smooth: Bool = true) {
            guard let image else { return }
            page.image(image, x: x, y: y, w: Int(ptWidth * perPoint), h: Int(ptHeight * perPoint), smooth: smooth)
        }
        for number in 1...4 {
            let pair: (plus: String, minus: String)? = number == 1 ? nil : Self.candidatePairs[number - 2]
            let plusPicture = pair.flatMap { env.items[$0.plus]?.image }, minusPicture = pair.flatMap { env.items[$0.minus]?.image }
            var title = number == 1 ? "1 · (가) 숫자와 색만" : "\(number) · (나) \(pair!.plus) / \(pair!.minus)"
            var missing: [String] = []
            if let pair {
                if plusPicture == nil { missing.append(pair.plus) }
                if minusPicture == nil { missing.append(pair.minus) }
            }
            if !missing.isEmpty { title += "  (받지 못함: \(missing.joined(separator: ", ")))" }
            page.text(title, x: gap, y: page.y, size: 26, color: missing.isEmpty ? .white : red)
            if let pair { for (k, name) in [pair.plus, pair.minus].enumerated() { notes.append("candidate \(number) \(k == 0 ? "plus" : "minus") \(name): \(env.items[name]?.note ?? "NOT downloaded")") } }
            let top = page.y + 40
            var x = gap
            var rowH = 0
            let potW = (card.width + 2 * pad), potH = (card.height + 2 * pad)
            // pot cards at x3
            for (value, source) in [(8, plusRender), (-3, minusRender)] {
                let picture = value > 0 ? plusPicture : minusPicture
                if number == 1 || picture == nil {
                    place(crop(source, cardArea), x: x, y: top, perPoint: 3, ptWidth: potW, ptHeight: potH)
                } else {
                    let inner = candidateCard(value, size: card.size, zoom: 3, picture: picture)
                    page.image(inner, x: x + Int(pad * 3), y: top + Int(pad * 3), w: inner.width, h: inner.height)
                }
                x += Int(potW * 3) + gap
            }
            rowH = Int(potH * 3)
            // taken row at x3
            let plain = crop(plusRender, takenArea)
            var rowWidth = Int(takenArea.width * 4)
            if number == 1 || (plusPicture == nil && minusPicture == nil) {
                place(plain, x: x, y: top, perPoint: 4, ptWidth: takenArea.width, ptHeight: takenArea.height)
            } else if let row = candidateRow([8, -3, 10], frames: takenFrames, zoom: 4, pictures: [plusPicture, minusPicture, plusPicture]) {
                page.image(row, x: x, y: top, w: row.width, h: row.height)
                rowWidth = row.width
            }
            x += rowWidth + gap
            // the card alone at x4
            for (value, source) in [(8, plusRender), (-3, minusRender)] {
                let picture = value > 0 ? plusPicture : minusPicture
                if number == 1 || picture == nil {
                    place(crop(source, card), x: x, y: top, perPoint: 4, ptWidth: card.width, ptHeight: card.height)
                } else {
                    let big = candidateCard(value, size: card.size, zoom: 4, picture: picture)
                    page.image(big, x: x, y: top, w: big.width, h: big.height)
                }
                x += Int(card.width * 4) + gap
                rowH = max(rowH, Int(card.height * 4))
            }
            page.y = top + rowH + 36
        }
    }

    // MARK: entry

    /// The README's board from a dealt engine through `PlazaAuctionBoard.make`, so every string on it is one the app really shows: four players, seven rounds
    /// revealed (the last one carried a pot), a pick in progress with two cards already down and my card 8 selected.
    private func dealtBoard(env: Env) throws -> Board {
        var engine = PlazaGameEngine(me: "p0")
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(engine.open(.auction, now: start))
        var s = try XCTUnwrap(engine.state)
        s.players = (0..<4).map { "p\($0)" }
        s.startsAt = start.timeIntervalSince1970 + 30
        s.seed = 348
        var a = PlazaAuctionState(players: 4)
        s.auction = a
        engine.learn(s, now: start)
        let ids = Set(s.players.dropFirst())
        var now = start.addingTimeInterval(1)
        _ = engine.tick(now: now, present: ids, joins: ids, bids: [:])   // the lock, seen at the countdown with no rounds yet
        // Six rounds from each seat's own shuffle; the seventh has seats 0 and 1 play one unplayed card and seats 2 and 3 another, so both pairs cancel and the pot is carried.
        let order = (0..<4).map { Self.shuffled(Array(1...15), seed: UInt64(10 + $0)) }
        let left = (0..<4).map { Set(1...15).subtracting(order[$0].prefix(6)) }
        let x = try XCTUnwrap(left[0].intersection(left[1]).min()), y = try XCTUnwrap(left[2].intersection(left[3]).min())
        a.rows = (0..<6).map { r in (0..<4).map { order[$0][r] } } + [[x, x, y, y]]
        a.step = a.rows.count
        s.auction = a
        now = start.addingTimeInterval(33)
        engine.learn(s, now: now)
        _ = engine.tick(now: now, present: ids, joins: ids, bids: [:])   // seven rounds seen: the reveal scene runs
        now = now.addingTimeInterval(PlazaAuction.revealSeconds + 1)
        let bids = Dictionary(uniqueKeysWithValues: ["p1", "p3"].map { ($0, PlazaAuctionBid(game: s.id, round: a.rows.count, card: 5)) })
        _ = engine.tick(now: now, present: ids, joins: ids, bids: bids)
        XCTAssertEqual(engine.state?.auction?.rows.count, 7, "the rounds were accepted")
        XCTAssertEqual(engine.auctionPhase(now: now), .picking, "the render shows a pick")
        let look: (String) -> (name: String, color: PlazaColor, mon: TeamMonSummary) = { id in
            let i = Int(id.dropFirst()) ?? 0
            return (Self.people[i].name, PlazaColor(hex: PlazaNameColor.hexes[i % PlazaNameColor.hexes.count]),
                    TeamMonSummary(speciesID: Self.people[i].species, isShiny: false, form: nil, speciesName: nil, gender: nil))
        }
        return try XCTUnwrap(Board.make(engine: engine, now: now, chatOpen: false, selected: 8, bids: bids, seat: look))
    }


    /// The README image: 4 players, a pick in progress (a dealt engine through `PlazaAuctionBoard.make`), 960x640 at one pixel per point, sample data, the plain point card. Written only with `PTB_PLAZA_SHOT_OUT`.
    func testWriteReadmeScreenshot() async throws {
        guard let dir = ProcessInfo.processInfo.environment["PTB_PLAZA_SHOT_OUT"] else { throw XCTSkip("PTB_PLAZA_SHOT_OUT not set") }
        let map = try XCTUnwrap(PlatformPlaza.tileSheet().map { PlazaTileArt.mapImage(PlazaMapData.map, sheet: $0, tallGrass: nil) })
        let env = Env(map: map)
        for p in Self.people { _ = await env.icons.sprite(speciesID: p.species, shiny: false, form: nil) }
        for c in 1...15 { _ = await env.icons.sprite(speciesID: c, shiny: false, form: nil) }
        for c in 1...15 { if let name = await koName(c) { env.names[c] = name } }
        let rendered = try await render(Spec(viewport: wide, board: try dealtBoard(env: env), scale: 1), env: env)
        let url = URL(fileURLWithPath: dir).appendingPathComponent("screenshot-plaza-number-auction.png")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, rendered.image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        XCTAssertTrue(rendered.issues.isEmpty, "\(rendered.issues)")
        print("AUCTION screenshot written to \(url.path)")
    }

    func testWriteTableSheet() async throws {
        guard let dir = ProcessInfo.processInfo.environment["PTB_PLAZA_HUD_OUT"] else { throw XCTSkip("PTB_PLAZA_HUD_OUT not set") }
        let out = URL(fileURLWithPath: dir)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let map = try XCTUnwrap(PlatformPlaza.tileSheet().map { PlazaTileArt.mapImage(PlazaMapData.map, sheet: $0, tallGrass: nil) })
        let env = Env(map: map)
        for p in Self.people { _ = await env.icons.sprite(speciesID: p.species, shiny: false, form: nil) }
        for c in 1...15 { _ = await env.icons.sprite(speciesID: c, shiny: false, form: nil) }
        for c in 1...15 { if let name = await koName(c) { env.names[c] = name } }
        notes.append("names fetched: \(env.names.count) of 15: \(env.names.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ", "))")
        for pair in Self.candidatePairs { for name in [pair.plus, pair.minus] {
            if let item = await PopoverItemImages.load(name: name), let made = prepared(item) {
                env.items[name] = made
            }
            notes.append("item \(name): \(env.items[name] == nil ? "NOT downloaded" : "downloaded")")
        } }
        let gap = 24
        let page = Page(width: gap + 3 * (960 + gap))
        page.text("숫자 경매 · 탁자 배치와 긴 글, 점수 카드 후보 (샘플 데이터)", x: 24, y: 12, size: 40)
        page.text(sampleNote, x: 24, y: 66, size: 20, color: grey)
        page.text("윗줄 960×640, 아랫줄 600×372. 한 칸은 1점=1픽셀(렌더는 2배). 열: 2명 · 4명 · 6명. 행: 초반 · 후반 · 공개 · 결과. 2명의 공개는 12 12 꽝으로 아무도 가져가지 않는다.", x: 24, y: 92, size: 20, color: grey)
        page.y = 140
        try await pageBoards(page, env: env)
        try await pageHands(page, env: env)
        try await pageNames(page, env: env)
        try await pageCandidates(page, env: env)
        try page.finish(to: out.appendingPathComponent("auction-sheet.png"))
        try notes.joined(separator: "\n").write(to: out.appendingPathComponent("auction-sheet.txt"), atomically: true, encoding: .utf8)
        print("AUCTION sheet written to \(out.path)")
    }
}
