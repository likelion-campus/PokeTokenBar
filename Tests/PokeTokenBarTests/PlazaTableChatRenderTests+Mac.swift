import XCTest
import AppKit
import CoreText
@testable import PokeTokenBar

/// The sheet the owner picks the chat corner at a plaza table from (Task 3, step 1): four numbered candidates, none preferred, each at the
/// smallest window (600x372, 8 seats) and a roomy one (960x640, 8 seats), with the chat field closed and open. Every overlap of the chat log or
/// the field with a card pile, a deck, a score row, a seat's sprite or a bubble is outlined in red and counted in the cell's caption.
/// Sample data only (invented names, the berry sheet's fixture Pokemon). The field is a drawn stand-in: the real Mac field is an AppKit view the
/// offscreen render cannot include, so a plain bar is drawn at the rect `PlazaMacWindow` gives it (bottom left, 16 in, 360 wide). The log is the
/// real `PlazaChatLogPanel`. With `PTB_PLAZA_HUD_OUT` set one png and a text sidecar are written. No window is created or shown.
@MainActor final class PlazaTableChatRenderTests: XCTestCase {
    private typealias K = PlazaPanelRenderTests
    private let narrow = CGSize(width: 600, height: 372), wide = CGSize(width: 960, height: 640)

    private static let names = ["하늘", "민수", "지원", "도윤", "서연", "준호", "유나", "태오"]
    private static let species = [25, 133, 4, 1, 7, 39, 52, 54]
    private static let cards: [PlazaBerry.Card] = [
        PlazaBerry.Card(berry: .cheri, count: 2), PlazaBerry.Card(berry: .sitrus, count: 3), PlazaBerry.Card(berry: .oran, count: 1),
        PlazaBerry.Card(berry: .sitrus, count: 2), PlazaBerry.Card(berry: .pecha, count: 4), PlazaBerry.Card(berry: .oran, count: 3),
        PlazaBerry.Card(berry: .cheri, count: 1), PlazaBerry.Card(berry: .pecha, count: 2),
    ]
    private static let scores = [1, 2, 1, 3, 0, 2, 0, 1], decks = [11, 9, 12, 8, 13, 10, 12, 11]

    /// Six lines in the log (the plaza shows up to six; the reduced log shows the last three, one of which wraps and one of which is a megaphone line).
    private static let logLines: [(name: String, text: String, loud: Bool)] = [
        ("하늘", "다들 안녕하세요", false), ("민수", "이번 판 시작해요", false), ("다래", "구경 왔어요", false),
        ("지원", "방금 그 카드 진짜 아슬아슬했어요 다음 판에는 꼭 종을 먼저 칠 거예요 두고 보세요", false),
        ("가온", "오늘 점심 같이 먹을 사람 모집합니다", true), ("서연", "좋아요", false),
    ]
    /// Speakers with no seat at the table (구경하는 팀원): their lines have no bubble, so candidate 5's badge counts them.
    private static let spectators: Set<String> = ["다래", "가온"]
    private static let bubbleTexts: [Int: String] = [
        0: "안녕하세요!", 1: "오늘 점심 뭐 먹을지 아직 못 정했는데 다들 추천 좀 해 주세요 정말로요 아주 오래 고민 중이에요", 4: "좋아요",
    ]

    private struct Candidate { var number: Int, lines: Int, fitStage: Bool, scoreAbove: Bool, badge: Bool = false, caption: String }
    private static let candidates = [
        Candidate(number: 1, lines: 6, fitStage: false, scoreAbove: false, caption: "대화 줄이 지금 광장과 같다 (6줄까지)"),
        Candidate(number: 2, lines: 3, fitStage: false, scoreAbove: false, caption: "대화 줄을 3줄로 줄인다 (그림 퀴즈처럼)"),
        Candidate(number: 3, lines: 3, fitStage: true, scoreAbove: false, caption: "3줄 + 탁자 무대를 대화 구석을 뺀 자리에 맞춰 줄인다"),
        Candidate(number: 4, lines: 3, fitStage: false, scoreAbove: true, caption: "3줄 + 입력창이 열리면 0번 자리 점수 줄을 캐릭터 위로"),
        Candidate(number: 5, lines: 3, fitStage: false, scoreAbove: false, badge: true, caption: "평소에는 대화 줄 없이 말풍선만 · 입력창을 열면 대화 줄 3줄과 입력창"),
    ]

    private func board(_ n: Int) -> PlazaBerryBoard {
        let seats = (0..<n).map { i in
            PlazaBerryBoard.Seat(id: "m\(i)", name: Self.names[i], nameColor: PlazaColor(hex: PlazaNameColor.hexes[i % PlazaNameColor.hexes.count]),
                                 mon: TeamMonSummary(speciesID: Self.species[i], isShiny: false, form: nil, speciesName: nil, gender: nil),
                                 score: Self.scores[i], deckLeft: Self.decks[i], top: Self.cards[i], under: 2, isPlaying: true)
        }
        return PlazaBerryBoard(seats: seats, center: .playing(event: nil), flip: 4, flippedSeat: nil, ring: nil, wrong: false)
    }

    private func items() async -> [String: PlazaImage] {
        var out: [String: PlazaImage] = [:]
        for name in PlazaBerry.Berry.allCases.map(\.itemName) + [PlazaBerry.bellItem] {
            if let image = await PopoverItemImages.load(name: name) { out[name] = image }
        }
        return out
    }

    private struct Cell {
        var image: CGImage
        var overlaps: [(part: String, what: String)]
        var stageNote: String
    }

    private func cell(_ c: Candidate, n: Int, viewport: CGSize, open: Bool, items: [String: PlazaImage], icons: PlazaStoreIconSource, map: PlazaImage) async throws -> Cell {
        let scale: CGFloat = 2
        let model = PlazaBerryModel()
        model.items = items
        let chat = PlazaTableChatModel()
        for (seat, text) in Self.bubbleTexts { chat.show(text, by: "m\(seat)", at: 0) }
        let clock = PlazaAnimationClock(interval: 1.0 / 30, schedule: { _, _ in {} })
        let panel = PlazaBerryTablePanel(model: model, chat: chat, icons: icons, reduceMotion: { true }, clock: clock)
        let log = PlazaChatLog()
        for (i, line) in Self.logLines.enumerated() {
            log.append(time: Date(timeIntervalSince1970: 1_796_000_000 + Double(i) * 60), name: line.name, text: line.text,
                       color: PlazaColor(hex: PlazaNameColor.hexes[(i + 2) % PlazaNameColor.hexes.count]), isLoud: line.loud)
        }
        log.isReduced = c.lines == PlazaChatLog.reducedCount
        let logPanel = PlazaChatLogPanel(log: log)
        let logShown = !(c.badge && !open)   // candidate 5 has no log panel while the field is closed
        let hud = PlazaHUD(panels: logShown ? [panel, logPanel] : [panel])
        let host = RecordingPanelHost()
        hud.setViewport(viewport, scale: scale)
        hud.host = host
        let text = PlatformPlaza.graphics.text
        let body = text.metrics(PlazaChatLogStyle.rowFont)
        let barH = (body.ascender - body.descender).rounded() + 16
        let bar = CGRect(x: 16, y: viewport.height - 16 - barH, width: min(PlazaChatLog.width, viewport.width - 32), height: barH)
        logPanel.inputHeight = open ? barH : nil
        // The log's frame does not depend on the stage, so the corner it and the field take is known before the stage is fitted.
        // Candidate 5 closed: only a small badge (a pill with a balloon and the count of lines that had no bubble), 16 in from the corner.
        let badgeCount = Self.logLines.filter { Self.spectators.contains($0.name) }.count
        let badge = CGRect(x: 16, y: viewport.height - 16 - 22, width: 46, height: 22)
        let logFrame = logShown ? try XCTUnwrap(hud.layout(viewport: viewport, scale: scale)[.chatLog]) : badge
        let corner = open ? logFrame.union(bar) : logFrame
        var stageNote = "stage = window"
        if c.fitStage {
            // The stage's own box is the window minus the corner, either above it or beside it, whichever gives the larger stage. A seat box
            // reaches a little past the stage's edge (seat 0's lower edge is at about 63.4u of the stage's 62.5u), so the box is lowered until
            // no seat box crosses the corner's edge.
            var above = CGRect(x: 0, y: 0, width: viewport.width, height: corner.minY)
            var beside = CGRect(x: corner.maxX, y: 0, width: viewport.width - corner.maxX, height: viewport.height)
            for _ in 0..<8 {
                let l = PlazaBerryTableLayout.make(viewport: viewport, seats: n, scale: scale, stageBox: above)
                let over = (l.seats.map(\.box.maxY).max() ?? 0) - corner.minY
                if over <= 0 { break }
                above.size.height -= over
            }
            for _ in 0..<8 {
                let l = PlazaBerryTableLayout.make(viewport: viewport, seats: n, scale: scale, stageBox: beside)
                let over = (l.seats.map(\.box.minX).min() ?? corner.maxX) - corner.maxX
                if over >= 0 { break }
                beside.origin.x -= over; beside.size.width += over
            }
            let a = PlazaTableStage(box: above).unit, b = PlazaTableStage(box: beside).unit
            panel.candidateStageBox = a >= b ? above : beside
            stageNote = String(format: "stage fitted %@ the corner, unit %.2f (window %.2f)", a >= b ? "above" : "beside", max(a, b), PlazaTableStage(viewport: viewport).unit)
        }
        if c.fitStage { panel.candidateAvoid = [PlazaTableGeometry.corners(of: corner)] }
        if c.scoreAbove && open { panel.candidateScoreAbove = [0] }
        model.board = board(n)
        for _ in 0..<40 { await Task.yield() }
        for _ in 0..<60 {
            try await Task.sleep(for: .milliseconds(100))
            for _ in 0..<5 { await Task.yield() }
            if panel.spritesLoaded == n { break }
        }
        let frames = hud.layout(viewport: viewport, scale: scale)
        let tableFrame = try XCTUnwrap(frames[.berryTable])
        if logShown { XCTAssertEqual(try XCTUnwrap(frames[.chatLog]), logFrame, "the stage does not move the log") }

        // What the corner can cover, as polygons in window points (origin top left).
        let layout = panel.layout(viewport: viewport, scale: scale)
        let small = PlazaFont.plaza(.small)
        let sm = text.metrics(small)
        let lineH = (sm.ascender - sm.descender).rounded()
        var things: [(what: String, poly: [CGPoint])] = []
        for i in layout.seats.indices {
            things.append(("pile \(i)", layout.pileCorners(i)))
            things.append(("deck \(i)", layout.deckCorners(i)))
            let box = layout.seats[i].box
            let dot = min(max((box.width / 6.5).rounded(), 3), 8), dotsRow = dot + 2
            let scoreH = lineH + dotsRow
            let above = panel.candidateScoreAbove.contains(i)
            things.append(("score \(i)", PlazaTableGeometry.corners(of: CGRect(x: box.minX, y: above ? box.minY : box.maxY - scoreH, width: box.width, height: scoreH))))
            let side = max(0, min(box.width, box.height - (above ? scoreH : dotsRow) - 2))
            let spriteTop = above ? box.maxY - side : box.maxY - dotsRow - 2 - side
            things.append(("sprite \(i)", PlazaTableGeometry.corners(of: CGRect(x: box.midX - side / 2, y: spriteTop, width: side, height: side))))
        }
        for b in panel.placedBubbles { things.append(("bubble \(b.seat)", PlazaTableGeometry.corners(of: b.frame))) }
        var parts: [(String, CGRect)] = [(logShown ? "log" : "badge", logFrame)]
        if open { parts.append(("bar", bar)) }
        var overlaps: [(part: String, what: String)] = []
        var hit: [Int] = []
        for (part, rect) in parts {
            for (k, t) in things.enumerated() where !PlazaTableGeometry.apart(PlazaTableGeometry.corners(of: rect), t.poly, gap: 0) {
                overlaps.append((part, t.what)); hit.append(k)
            }
        }

        // Draw: map, the table, the log, the stand-in field, then the red outlines.
        let ctx = K.context(Int(viewport.width * scale), Int(viewport.height * scale))
        ctx.interpolationQuality = .none
        let mapSize = CGSize(width: CGFloat(map.width) * scale, height: CGFloat(map.height) * scale)
        ctx.draw(map.cgImage, in: CGRect(x: -400 * scale, y: viewport.height * scale - mapSize.height + 300 * scale, width: mapSize.width, height: mapSize.height))
        ctx.interpolationQuality = .high
        func pt(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * scale, y: (viewport.height - p.y) * scale) }
        func rect(_ r: CGRect) -> CGRect { CGRect(x: r.minX * scale, y: (viewport.height - r.maxY) * scale, width: r.width * scale, height: r.height * scale) }
        func drawPanel(_ id: PlazaPanelID, at frame: CGRect) throws {
            for layer in try XCTUnwrap(host.drawings[id]).layers {
                switch layer {
                case .image(let image, let r): ctx.draw(image.cgImage, in: rect(r.offsetBy(dx: frame.minX, dy: frame.minY)))
                case .color(let color, let r): ctx.setFillColor(color.cgColor); ctx.fill(rect(r.offsetBy(dx: frame.minX, dy: frame.minY)))
                }
            }
        }
        try drawPanel(.berryTable, at: tableFrame)
        if logShown { try drawPanel(.chatLog, at: logFrame) } else {
            let r = rect(badge)
            ctx.setFillColor(CGColor(srgbRed: 0.114, green: 0.31, blue: 0.36, alpha: 0.9))
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: 11 * scale, cornerHeight: 11 * scale, transform: nil)); ctx.fillPath()
            let font = NSFont.systemFont(ofSize: 13 * scale)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: "💬 \(badgeCount)", attributes: [.font: font, .foregroundColor: NSColor(srgbRed: 0.97, green: 0.97, blue: 0.94, alpha: 1)]))
            let w = CTLineGetTypographicBounds(line, nil, nil, nil)
            ctx.textPosition = CGPoint(x: r.midX - w / 2, y: r.midY - font.capHeight / 2)
            CTLineDraw(line, ctx)
        }
        if open {
            let r = rect(bar)
            ctx.setFillColor(CGColor(srgbRed: 0.97, green: 0.97, blue: 0.96, alpha: 1))
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: 6 * scale, cornerHeight: 6 * scale, transform: nil)); ctx.fillPath()
            ctx.setStrokeColor(CGColor(srgbRed: 0.35, green: 0.40, blue: 0.45, alpha: 1)); ctx.setLineWidth(1 * scale)
            ctx.addPath(CGPath(roundedRect: r.insetBy(dx: 0.5 * scale, dy: 0.5 * scale), cornerWidth: 6 * scale, cornerHeight: 6 * scale, transform: nil)); ctx.strokePath()
            let font = NSFont.systemFont(ofSize: 13 * scale)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: "같이 한 판 더 해요", attributes: [.font: font, .foregroundColor: NSColor(white: 0.1, alpha: 1)]))
            let textX = r.minX + 10 * scale, baseline = r.midY - font.capHeight / 2
            ctx.textPosition = CGPoint(x: textX, y: baseline)
            CTLineDraw(line, ctx)
            let caretX = textX + CTLineGetTypographicBounds(line, nil, nil, nil) + 2 * scale
            ctx.setFillColor(CGColor(srgbRed: 0.1, green: 0.1, blue: 0.1, alpha: 1))
            ctx.fill(CGRect(x: caretX, y: r.midY - 8 * scale, width: 1.5 * scale, height: 16 * scale))
        }
        ctx.setStrokeColor(CGColor(srgbRed: 1, green: 0.1, blue: 0.1, alpha: 1))
        ctx.setLineWidth(3 * scale)
        ctx.setLineJoin(.round)
        for k in Set(hit) {
            let poly = things[k].poly.map(pt)
            ctx.addLines(between: poly); ctx.closePath(); ctx.strokePath()
        }
        return Cell(image: try XCTUnwrap(ctx.makeImage()), overlaps: overlaps, stageNote: stageNote)
    }

    func testWriteChatCornerSheet() async throws {
        guard let dir = ProcessInfo.processInfo.environment["PTB_PLAZA_HUD_OUT"] else { throw XCTSkip("PTB_PLAZA_HUD_OUT not set") }
        let out = URL(fileURLWithPath: dir)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let map = try XCTUnwrap(PlatformPlaza.tileSheet().map { PlazaTileArt.mapImage(PlazaMapData.map, sheet: $0, tallGrass: nil) })
        let loaded = await items()
        let icons = PlazaStoreIconSource()
        for s in Self.species { _ = await icons.sprite(speciesID: s, shiny: false, form: nil) }

        let cells: [(viewport: CGSize, n: Int, open: Bool)] = [(narrow, 8, false), (narrow, 8, true), (wide, 8, false), (wide, 8, true)]
        let gap = 24, headerH = 150, rowHeadH = 90, captionH = 70
        // Every cell is as wide as the roomy window; the smallest window's cells are shown at 1.6x (the render is at 2x).
        let cellW = Int(wide.width)
        let shown: (CGSize) -> CGFloat = { [cellW] in CGFloat(cellW) / $0.width }
        let width = gap + cells.count * (cellW + gap)
        let rowH = rowHeadH + Int(wide.height) + captionH + gap
        let height = headerH + Self.candidates.count * rowH
        let ctx = K.context(width, height)
        ctx.setFillColor(CGColor(srgbRed: 0.12, green: 0.13, blue: 0.15, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        func text(_ s: String, _ x: Int, _ yTop: Int, _ size: CGFloat, _ color: NSColor = .white) {
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: .bold), .foregroundColor: color]
            ctx.textPosition = CGPoint(x: CGFloat(x), y: CGFloat(height - yTop) - size)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: attributes)), ctx)
        }
        let gold = NSColor(srgbRed: 0.95, green: 0.76, blue: 0.31, alpha: 1), grey = NSColor(white: 0.85, alpha: 1)
        text("열매 다섯 · 대화 구석 후보 5가지 (샘플 데이터)", gap, 12, 40)
        text("sample data (invented names, fixture Pokemon). The chat log is the real panel; the input bar is a DRAWN STAND-IN (the real Mac field is an AppKit view the offscreen render cannot include), placed where the Mac window puts it: bottom left, 16 in, 360 wide.", gap, 70, 20, grey)
        text("빨간 테두리 = 대화 줄이나 입력창이 가리는 카드 더미 · 덱 · 점수 줄 · 캐릭터 · 말풍선. 각 칸 아래에 겹치는 곳의 수를 적었다.", gap, 100, 22, grey)
        var notes: [String] = [], table: [String] = []
        var y = headerH
        for c in Self.candidates {
            // The number is a badge, the same for every candidate.
            ctx.setFillColor(CGColor(srgbRed: 0.95, green: 0.76, blue: 0.31, alpha: 1))
            ctx.fillEllipse(in: CGRect(x: gap, y: height - y - 70, width: 64, height: 64))
            text("\(c.number)", gap + (c.number == 1 ? 24 : 20), y + 8, 46, NSColor(srgbRed: 0.12, green: 0.13, blue: 0.15, alpha: 1))
            text(c.caption, gap + 90, y + 20, 34, .white)
            var x = gap
            for cellSpec in cells {
                let r = try await cell(c, n: cellSpec.n, viewport: cellSpec.viewport, open: cellSpec.open, items: loaded, icons: icons, map: map)
                let w = Int(cellSpec.viewport.width), h = Int(cellSpec.viewport.height)
                let drawnH = Int((CGFloat(h) * shown(cellSpec.viewport)).rounded())
                ctx.interpolationQuality = .high
                ctx.draw(r.image, in: CGRect(x: x, y: height - (y + rowHeadH) - drawnH, width: cellW, height: drawnH))
                let label = "\(w)×\(h) · \(cellSpec.n)자리 · 입력창 \(cellSpec.open ? "열림" : "닫힘")"
                text(label + (w == cellW ? "" : " (1.6배로 키워 보임)"), x, y + rowHeadH + drawnH + 6, 24, gold)
                let count = r.overlaps.count
                text("겹침 \(count)곳", x, y + rowHeadH + drawnH + 36, 26, count == 0 ? NSColor(srgbRed: 0.5, green: 0.9, blue: 0.5, alpha: 1) : NSColor(srgbRed: 1, green: 0.45, blue: 0.4, alpha: 1))
                let detail = "\(c.number) \(label): \(count) overlaps [\(r.overlaps.map { "\($0.part)×\($0.what)" }.joined(separator: ", "))]; \(r.stageNote)"
                notes.append(detail)
                table.append("| \(c.number) | \(w)×\(h), \(cellSpec.n) seats, field \(cellSpec.open ? "open" : "closed") | \(count) | \(r.overlaps.map { "\($0.part)×\($0.what)" }.joined(separator: ", ")) |")
                x += cellW + gap
            }
            y += rowH
        }
        try K.write(try XCTUnwrap(ctx.makeImage()), out.appendingPathComponent("chat-corner-sheet.png"))
        try (notes + [""] + table).joined(separator: "\n").write(to: out.appendingPathComponent("chat-corner-sheet.txt"), atomically: true, encoding: .utf8)
        print("CHATCORNER sheet:\n" + notes.joined(separator: "\n"))
    }
}
