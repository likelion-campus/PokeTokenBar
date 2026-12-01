import XCTest
import AppKit
import CoreText
@testable import PokeTokenBar

/// The picked chat corner at the berry five table (sample data: invented names, the berry sheet's fixture Pokemon), for the pull request's images:
/// BEFORE (the table as `main` draws it: no bubbles, no badge), the field CLOSED (seat bubbles and the badge for the lines that got none), and the
/// field OPEN (the 3-line chat log over the table, the field, bubbles out of that corner). 600x372 and 960x640, 8 seats. The chat log is the
/// real `PlazaChatLogPanel`; the field is a DRAWN STAND-IN at the rect the Mac window gives the real one (an AppKit view the offscreen render cannot
/// include). With `PTB_PLAZA_HUD_OUT` set one png and a text sidecar are written. No window is created or shown.
@MainActor final class PlazaTableChatRenderTests: XCTestCase {
    private typealias K = PlazaPanelRenderTests
    private let narrow = CGSize(width: 600, height: 372), wide = CGSize(width: 960, height: 640)

    /// The stand-in field's height in these sheets (the real one is the window's).
    private static let fieldHeight: CGFloat = 31

    private static let names = ["하늘", "민수", "지원", "도윤", "서연", "준호", "유나", "태오"]
    private static let species = [25, 133, 4, 1, 7, 39, 52, 54]
    private static let cards: [PlazaBerry.Card] = [
        PlazaBerry.Card(berry: .cheri, count: 2), PlazaBerry.Card(berry: .sitrus, count: 3), PlazaBerry.Card(berry: .oran, count: 1),
        PlazaBerry.Card(berry: .sitrus, count: 2), PlazaBerry.Card(berry: .pecha, count: 4), PlazaBerry.Card(berry: .oran, count: 3),
        PlazaBerry.Card(berry: .cheri, count: 1), PlazaBerry.Card(berry: .pecha, count: 2),
    ]
    private static let scores = [1, 2, 1, 3, 0, 2, 0, 1], decks = [11, 9, 12, 8, 13, 10, 12, 11]

    /// The log's lines: two are spectators' (no seat, so no bubble), one wraps, one is a megaphone line.
    private static let logLines: [(name: String, text: String, loud: Bool)] = [
        ("하늘", "다들 안녕하세요", false), ("민수", "이번 판 시작해요", false), ("다래", "구경 왔어요", false),
        ("지원", "방금 그 카드 진짜 아슬아슬했어요 다음 판에는 꼭 종을 먼저 칠 거예요 두고 보세요", false),
        ("가온", "오늘 점심 같이 먹을 사람 모집합니다", true), ("서연", "좋아요", false),
    ]
    private static let spectators = 2
    private static let bubbleTexts: [Int: String] = [
        0: "안녕하세요!", 1: "오늘 점심 뭐 먹을지 아직 못 정했는데 다들 추천 좀 해 주세요 정말로요 아주 오래 고민 중이에요", 4: "좋아요",
    ]

    private enum Mode: String { case before = "BEFORE · 지금의 탁자", closed = "입력창 닫힘 · 말풍선과 표시", open = "입력창 열림 · 대화 줄 3줄과 입력창" }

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

    private func cell(_ mode: Mode, viewport: CGSize, items: [String: PlazaImage], icons: PlazaStoreIconSource, map: PlazaImage) async throws -> (image: CGImage, note: String) {
        let n = 8, scale: CGFloat = 2
        let model = PlazaBerryModel()
        model.items = items
        let chat = PlazaTableChatModel()
        let panel = PlazaBerryTablePanel(model: model, chat: chat, icons: icons, reduceMotion: { true }, clock: PlazaAnimationClock(interval: 1.0 / 30, schedule: { _, _ in {} }))
        let log = PlazaChatLog()
        for (i, line) in Self.logLines.enumerated() {
            log.append(time: Date(timeIntervalSince1970: 1_796_000_000 + Double(i) * 60), name: line.name, text: line.text,
                       color: PlazaColor(hex: PlazaNameColor.hexes[(i + 2) % PlazaNameColor.hexes.count]), isLoud: line.loud)
        }
        log.isReduced = true
        let logPanel = PlazaChatLogPanel(log: log)
        let hud = PlazaHUD(panels: [panel, logPanel])   // the controller's order: the table, then the log above it
        let host = RecordingPanelHost()
        hud.setViewport(viewport, scale: scale)
        hud.host = host
        let text = PlatformPlaza.graphics.text
        let open = mode == .open
        hud.suppressed = PlazaTableChat.suppressed(hud.panels.map(\.id), table: .berryTable, fieldOpen: open)
        if open {
            logPanel.inputHeight = Self.fieldHeight   // the log sits above the field
            chat.barHeight = Self.fieldHeight
            chat.logHeight = logPanel.size(in: viewport, scale: scale, text: text).height
            chat.fieldOpen = true
        }
        if mode != .before { for (seat, line) in Self.bubbleTexts { chat.show(line, by: "m\(seat)", at: 0) } }
        model.board = board(n)
        for _ in 0..<40 { await Task.yield() }
        for _ in 0..<60 {
            try await Task.sleep(for: .milliseconds(100))
            for _ in 0..<5 { await Task.yield() }
            if panel.spritesLoaded == n { break }
        }
        var note = "\(mode.rawValue) \(Int(viewport.width))x\(Int(viewport.height)): bubbles at seats \(panel.placedBubbles.map(\.seat))"
        if mode == .closed {
            // What the controller does: a spoken line that got no bubble counts for the badge.
            let missing = Self.bubbleTexts.keys.filter { seat in !panel.placedBubbles.contains { $0.seat == seat } }.count
            for _ in 0..<(Self.spectators + missing) { chat.miss() }
            for _ in 0..<40 { await Task.yield() }
            note += "; badge \(chat.missed) (\(Self.spectators) spectators, \(missing) seated without room)"
        }
        let frames = hud.layout(viewport: viewport, scale: scale)
        let ctx = K.context(Int(viewport.width * scale), Int(viewport.height * scale))
        ctx.interpolationQuality = .none
        let mapSize = CGSize(width: CGFloat(map.width) * scale, height: CGFloat(map.height) * scale)
        ctx.draw(map.cgImage, in: CGRect(x: -400 * scale, y: viewport.height * scale - mapSize.height + 300 * scale, width: mapSize.width, height: mapSize.height))
        ctx.interpolationQuality = .high
        func rect(_ r: CGRect) -> CGRect { CGRect(x: r.minX * scale, y: (viewport.height - r.maxY) * scale, width: r.width * scale, height: r.height * scale) }
        func drawPanel(_ id: PlazaPanelID) throws {
            guard let frame = frames[id] else { return }
            for layer in try XCTUnwrap(host.drawings[id]).layers {
                switch layer {
                case .image(let image, let r): ctx.draw(image.cgImage, in: rect(r.offsetBy(dx: frame.minX, dy: frame.minY)))
                case .color(let color, let r): ctx.setFillColor(color.cgColor); ctx.fill(rect(r.offsetBy(dx: frame.minX, dy: frame.minY)))
                }
            }
        }
        try drawPanel(.berryTable)
        try drawPanel(.chatLog)
        if open {   // the drawn stand-in for the field
            let r = rect(PlazaTableChat.inputBar(viewport: viewport, barHeight: Self.fieldHeight))
            ctx.setFillColor(CGColor(srgbRed: 0.97, green: 0.97, blue: 0.96, alpha: 1))
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: 6 * scale, cornerHeight: 6 * scale, transform: nil)); ctx.fillPath()
            ctx.setStrokeColor(CGColor(srgbRed: 0.35, green: 0.40, blue: 0.45, alpha: 1)); ctx.setLineWidth(1 * scale)
            ctx.addPath(CGPath(roundedRect: r.insetBy(dx: 0.5 * scale, dy: 0.5 * scale), cornerWidth: 6 * scale, cornerHeight: 6 * scale, transform: nil)); ctx.strokePath()
            let font = NSFont.systemFont(ofSize: 13 * scale)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: "같이 한 판 더 해요", attributes: [.font: font, .foregroundColor: NSColor(white: 0.1, alpha: 1)]))
            let textX = r.minX + 10 * scale
            ctx.textPosition = CGPoint(x: textX, y: r.midY - font.capHeight / 2)
            CTLineDraw(line, ctx)
            ctx.setFillColor(CGColor(srgbRed: 0.1, green: 0.1, blue: 0.1, alpha: 1))
            ctx.fill(CGRect(x: textX + CTLineGetTypographicBounds(line, nil, nil, nil) + 2 * scale, y: r.midY - 8 * scale, width: 1.5 * scale, height: 16 * scale))
        }
        return (try XCTUnwrap(ctx.makeImage()), note)
    }

    func testWriteTableChatSheet() async throws {
        guard let dir = ProcessInfo.processInfo.environment["PTB_PLAZA_HUD_OUT"] else { throw XCTSkip("PTB_PLAZA_HUD_OUT not set") }
        let out = URL(fileURLWithPath: dir)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let map = try XCTUnwrap(PlatformPlaza.tileSheet().map { PlazaTileArt.mapImage(PlazaMapData.map, sheet: $0, tallGrass: nil) })
        let loaded = await items()
        let icons = PlazaStoreIconSource()
        for s in Self.species { _ = await icons.sprite(speciesID: s, shiny: false, form: nil) }

        let modes: [Mode] = [.before, .closed, .open], viewports = [narrow, wide]
        let gap = 24, headerH = 120, rowHeadH = 50, captionH = 44
        let cellW = Int(wide.width)   // the smallest window's cells are shown at 1.6x (the render is at 2x)
        let width = gap + viewports.count * (cellW + gap)
        let rowH = rowHeadH + Int(wide.height) + captionH + gap
        let height = headerH + modes.count * rowH
        let ctx = K.context(width, height)
        ctx.setFillColor(CGColor(srgbRed: 0.12, green: 0.13, blue: 0.15, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        func text(_ s: String, _ x: Int, _ yTop: Int, _ size: CGFloat, _ color: NSColor = .white) {
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: .bold), .foregroundColor: color]
            ctx.textPosition = CGPoint(x: CGFloat(x), y: CGFloat(height - yTop) - size)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: attributes)), ctx)
        }
        let gold = NSColor(srgbRed: 0.95, green: 0.76, blue: 0.31, alpha: 1), grey = NSColor(white: 0.85, alpha: 1)
        text("열매 다섯 · 탁자 채팅 (샘플 데이터)", gap, 12, 40)
        text("sample data (invented names, fixture Pokemon), 8 seats. The chat log is the real panel; the input bar is a DRAWN STAND-IN placed where the Mac window puts the real field (bottom left, 16 in, 360 wide).", gap, 66, 20, grey)
        text("BEFORE = the table as it is on main. 닫힘 = 말풍선과, 말풍선 없이 지나간 대화 수를 알리는 표시. 열림 = 대화 줄 3줄 + 입력창, 말풍선은 그 구석을 피한다.", gap, 92, 20, grey)
        var notes: [String] = []
        var y = headerH
        for mode in modes {
            text(mode.rawValue, gap, y + 8, 32, gold)
            var x = gap
            for viewport in viewports {
                let r = try await cell(mode, viewport: viewport, items: loaded, icons: icons, map: map)
                let drawnH = Int((viewport.height * CGFloat(cellW) / viewport.width).rounded())
                ctx.interpolationQuality = .high
                ctx.draw(r.image, in: CGRect(x: x, y: height - (y + rowHeadH) - drawnH, width: cellW, height: drawnH))
                text("\(Int(viewport.width))×\(Int(viewport.height)) · 8자리" + (viewport.width == narrow.width ? " (1.6배로 키워 보임)" : ""), x, y + rowHeadH + drawnH + 6, 24, grey)
                notes.append(r.note)
                x += cellW + gap
            }
            y += rowH
        }
        try K.write(try XCTUnwrap(ctx.makeImage()), out.appendingPathComponent("table-chat-picked.png"))
        try notes.joined(separator: "\n").write(to: out.appendingPathComponent("table-chat-picked.txt"), atomically: true, encoding: .utf8)
        print("TABLECHAT sheet:\n" + notes.joined(separator: "\n"))
    }
}
