import XCTest
import AppKit
import CoreText
@testable import PokeTokenBar

private struct NoSpriteFetcher: PlazaSpriteFetching {
    func animated(speciesID: Int, shiny: Bool, form: PokemonForm?, back: Bool) async -> [(image: PlazaImage, delay: TimeInterval)] { [] }
    func still(speciesID: Int, shiny: Bool, form: PokemonForm?, back: Bool) async -> PlazaImage? { nil }
    func egg() async -> PlazaImage? { nil }
}

/// The chip pass table as the REAL controller draws it, for the pull request's image (sample data: invented nicknames, Pikachu for everyone).
/// Three players are driven through the real engine to MY turn (the host passed, so a chip lies on the card); a teammate's chat line is a bubble,
/// the chat field is open, and the controller has picked its typing log. The panels are the controller's own, drawn through a recording host;
/// the input bar is a DRAWN STAND-IN at the rect the Mac window gives the real field. Pictures come through the app's own loaders (public sprite
/// and item data at render time). With `PTB_PLAZA_HUD_OUT` set, `chip-game-my-turn.png` and `chip-game-my-turn.txt` are written there.
/// No window is created or shown.
@MainActor final class PlazaChipGameRenderTests: XCTestCase {
    private typealias K = PlazaPanelRenderTests
    private static let fieldHeight: CGFloat = 31
    private static let pikachu = TeamMonSummary(speciesID: 25, isShiny: false, form: nil, speciesName: "Pikachu", gender: nil)
    private static let species = [25, 133, 7]

    private var hub: FakeTransportHub!
    private var now = Date(timeIntervalSince1970: 1_800_000_000)
    private var up: Double = 100
    private var dirs: [URL] = []

    override func tearDown() async throws {
        for d in dirs { try? FileManager.default.removeItem(at: d) }
        dirs = []
    }

    @MainActor private final class Node {
        let settings: TeamSettings, session: TeamSession, transport: FakeTeamTransport
        var engine: PlazaGameEngine
        var id: String { settings.memberID }
        init(settings: TeamSettings, session: TeamSession, transport: FakeTeamTransport) {
            self.settings = settings; self.session = session; self.transport = transport
            engine = PlazaGameEngine(me: settings.memberID)
        }
        func step(_ now: Date) {
            let members = session.members.values
            for m in members where m.inPlaza { if let j = m.gameJoin { engine.heardPlaying(j) } }
            for m in members { engine.learn(m.game, from: m.memberID, now: now) }
            let id = engine.state?.id
            engine.tick(now: now, present: Set(members.filter(\.inPlaza).map(\.memberID)),
                        joins: Set(members.filter { $0.inPlaza && id != nil && $0.gameJoin == id }.map(\.memberID)),
                        connected: !members.isEmpty, heard: Set(session.members.keys),
                        choices: Dictionary(uniqueKeysWithValues: members.filter(\.inPlaza).compactMap { m in m.gameChoice.map { (m.memberID, $0) } }))
            session.updateGame(engine.state, join: engine.joined, bell: nil, choice: engine.chipChoice)
        }
    }

    private func node(_ name: String, id: String, code: TeamCode) -> Node {
        let defaults = TestDefaults.make(suite: "plaza.chip.render.\(UUID())")
        defaults.set(id, forKey: "team.memberID")
        let settings = TeamSettings(defaults: defaults)
        settings.code = code; settings.nickname = name; settings.isEnabled = true
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PlazaChipGameRenderTests-\(UUID())")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        dirs.append(dir)
        let feed = TeamFeedStore(fileURL: dir.appendingPathComponent("team-feed.json"), myMemberID: settings.memberID)
        let transport = hub.makeTransport()
        let session = TeamSession(settings: settings, feed: feed, transport: transport,
                                  profileProvider: { TeamMemberProfile(memberID: settings.memberID, nickname: name, current: Self.pikachu, dex: []) },
                                  clock: { [unowned self] in now })
        session.updateCharacter(Self.pikachu)
        session.applySettings()
        return Node(settings: settings, session: session, transport: transport)
    }

    private func settle() async { for _ in 0..<30 { await Task.yield() } }

    private func run(_ c: PlazaWindowController, _ others: [Node], seconds: Double) async {
        for _ in 0..<Int((seconds * 10).rounded()) {
            now += 0.1; up += 0.1
            for o in others { o.step(now) }
            await settle()
            c.advanceGame()
            await settle()
        }
    }

    /// Plays one game up to my turn at `viewport` and draws the controller's panels into one image.
    private func cell(_ viewport: CGSize, map: PlazaImage) async throws -> (image: CGImage, note: String) {
        hub = FakeTransportHub()
        var rng = SystemRandomNumberGenerator()
        let code = TeamCode.generate(using: &rng)
        now = Date(timeIntervalSince1970: 1_800_000_000); up = 100
        let me = node("나", id: "m-me", code: code), host = node("하늘", id: "a-host", code: code), last = node("민수", id: "z-last", code: code)
        let input = PlazaTypingChatInput()
        let prefs = PlazaPreferences(defaults: TestDefaults.make(suite: "plaza.chip.render.prefs.\(UUID())"))
        prefs.saveLastTile(TilePoint(x: 10, y: 6))
        let icons = PlazaStoreIconSource()
        let parked: @MainActor (Duration) async -> Void = { _ in try? await Task.sleep(for: .seconds(3600)) }
        let c = PlazaWindowController(preferences: prefs, loader: PlazaCharacterLoader(fetcher: NoSpriteFetcher()),
                                      nickname: { "나" }, memberID: { me.settings.memberID }, subject: { .init(speciesID: 25, isShiny: false) },
                                      myRosterEntry: { nil }, throwItem: { await PopoverItemImages.load(name: $0) }, session: me.session,
                                      clock: { [unowned self] in now }, uptime: { [unowned self] in up },
                                      renderCheckSleep: parked, focusTickSleep: parked,
                                      dittoLoopSleep: ParkedDitto.loopSleep, dittoSeed: { ParkedDitto.seed },
                                      shell: PlazaHeadlessShell(), chatInput: input, icons: icons,
                                      pokemonName: { dex in await PlazaChipGameRenderTests.koName(dex) },
                                      chipClock: PlazaAnimationClock(interval: 1.0 / 30) { _, _ in {} })
        c.prepareScene()
        c.hud.setViewport(viewport, scale: 2)
        let panelHost = RecordingPanelHost()
        c.hud.host = panelHost
        let links = [hub.connect(me.transport, to: host.transport), hub.connect(me.transport, to: last.transport)]
        _ = links
        hub.connect(host.transport, to: last.transport)
        await settle()
        for (i, o) in [host, last].enumerated() {
            o.session.updatePlazaPosition(inPlaza: true, tile: TilePoint(x: 11 + i, y: 6), facing: .left, isWalking: false, isFlushed: false)
        }
        await settle()

        // The host opens, I and the last join, the lobby closes, the countdown runs, the host passes: my turn.
        host.engine.makeSeed = { 348 }   // seat 0 (the host) plays first
        host.engine.drawPlayers = { joiners, _ in joiners.sorted() }   // the host is seat 0
        host.engine.dealsHiddenCards = false
        XCTAssertTrue(host.engine.open(.chip, now: now))
        for _ in 0..<6 { host.step(now); last.step(now); await settle(); c.advanceGame(); await settle() }
        c.scene?.handleKeyDown(keyCode: 16, characters: "ㅛ", isRepeat: false)   // Y: join
        await settle()
        last.step(now); last.engine.answer(join: true, now: now); last.step(now)
        for _ in 0..<6 { host.step(now); last.step(now); await settle(); c.advanceGame(); await settle() }
        now += PlazaGame.recruitSeconds; up += PlazaGame.recruitSeconds
        for _ in 0..<6 { host.step(now); last.step(now); await settle(); c.advanceGame(); await settle() }
        await run(c, [host, last], seconds: PlazaGame.countdownSeconds + 0.3)
        XCTAssertEqual(host.engine.chooseChip(take: false, now: now), .sent)
        host.step(now)
        for _ in 0..<200 where c.gameState?.chip?.turn != 1 { await run(c, [host, last], seconds: 0.1) }
        await run(c, [host, last], seconds: 0.3)
        XCTAssertEqual(c.gameState?.chip?.turn, 1, "test precondition: it is my turn")

        // A teammate's line (bubble), then the open field with the controller's own log choice.
        for (name, id, text) in [("하늘", host.id, "그 카드는 가져가야 해요"), ("민수", last.id, "저는 칩이 아직 많아요"), ("하늘", host.id, "좋아요 한 번 가볼게요")] {
            _ = name
            c.showChat(memberID: id, text: text)
        }
        let logPanel = try XCTUnwrap(c.hud.panels.first { $0.id == .chatLog } as? PlazaChatLogPanel)
        logPanel.inputHeight = Self.fieldHeight
        c.scene?.handleKeyDown(keyCode: 36, characters: "\r", isRepeat: false)   // Enter: the field opens
        await run(c, [host, last], seconds: 0.3)
        XCTAssertTrue(c.tableChat.fieldOpen)

        // Pictures arrive from the network: wait for the panel to have drawn them (the drawing changes), a few seconds at most.
        var drawn = 0
        for _ in 0..<80 {
            try await Task.sleep(for: .milliseconds(100))
            await run(c, [host, last], seconds: 0.1)
            let now = panelHost.drawings[.chipTable]?.layers.count ?? 0
            if now > 0, now == drawn, (c.chipBoard?.seats.count ?? 0) == 3 { break }
            drawn = now
        }

        let scale: CGFloat = 2
        let frames = c.hud.layout(viewport: viewport, scale: scale)
        let ctx = K.context(Int(viewport.width * scale), Int(viewport.height * scale))
        ctx.interpolationQuality = .none
        let mapSize = CGSize(width: CGFloat(map.width) * scale, height: CGFloat(map.height) * scale)
        ctx.draw(map.cgImage, in: CGRect(x: -400 * scale, y: viewport.height * scale - mapSize.height + 300 * scale, width: mapSize.width, height: mapSize.height))
        ctx.interpolationQuality = .high
        func rect(_ r: CGRect) -> CGRect { CGRect(x: r.minX * scale, y: (viewport.height - r.maxY) * scale, width: r.width * scale, height: r.height * scale) }
        var drawnPanels: [String] = []
        for id in [PlazaPanelID.chipTable, .chatLog] {
            guard let frame = frames[id], let drawing = panelHost.drawings[id] else { continue }
            drawnPanels.append("\(id)")
            for layer in drawing.layers {
                switch layer {
                case .image(let image, let r): ctx.draw(image.cgImage, in: rect(r.offsetBy(dx: frame.minX, dy: frame.minY)))
                case .color(let color, let r): ctx.setFillColor(color.cgColor); ctx.fill(rect(r.offsetBy(dx: frame.minX, dy: frame.minY)))
                }
            }
        }
        let r = rect(PlazaTableChat.inputBar(viewport: viewport, barHeight: Self.fieldHeight))
        ctx.setFillColor(CGColor(srgbRed: 0.97, green: 0.97, blue: 0.96, alpha: 1))
        ctx.addPath(CGPath(roundedRect: r, cornerWidth: 6 * scale, cornerHeight: 6 * scale, transform: nil)); ctx.fillPath()
        ctx.setStrokeColor(CGColor(srgbRed: 0.35, green: 0.40, blue: 0.45, alpha: 1)); ctx.setLineWidth(1 * scale)
        ctx.addPath(CGPath(roundedRect: r.insetBy(dx: 0.5 * scale, dy: 0.5 * scale), cornerWidth: 6 * scale, cornerHeight: 6 * scale, transform: nil)); ctx.strokePath()
        let font = NSFont.systemFont(ofSize: 13 * scale)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "저도 좋아요", attributes: [.font: font, .foregroundColor: NSColor(white: 0.1, alpha: 1)]))
        ctx.textPosition = CGPoint(x: r.minX + 10 * scale, y: r.midY - font.capHeight / 2)
        CTLineDraw(line, ctx)

        let board = c.chipBoard
        let note = "\(Int(viewport.width))x\(Int(viewport.height)): drawn \(drawnPanels), seats \(board?.seats.count ?? 0), turn \(String(describing: board?.turn)), mine \(board?.mine != nil), "
            + "pot \(String(describing: board?.center)), chat field open \(c.tableChat.fieldOpen), typing log lines \(c.chatLogVisibleCount), bubbles \(c.tableChat.bubbles.keys.sorted()), "
            + "table layers \(panelHost.drawings[.chipTable]?.layers.count ?? 0)"
        return (try XCTUnwrap(ctx.makeImage()), note)
    }

    private static func koName(_ n: Int) async -> String? {
        guard let names = try? await PokemonNameClient.shared.names(for: PokemonNameResource(kind: .pokemonSpecies, name: String(n))) else { return nil }
        return PokemonNameLocalization.resolve(names, preferredCodes: AppLanguage.ko.apiCodes)
    }

    func testWriteMyTurnSheet() async throws {
        guard let dir = ProcessInfo.processInfo.environment["PTB_PLAZA_HUD_OUT"] else { throw XCTSkip("PTB_PLAZA_HUD_OUT not set") }
        let out = URL(fileURLWithPath: dir)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let map = try XCTUnwrap(PlatformPlaza.tileSheet().map { PlazaTileArt.mapImage(PlazaMapData.map, sheet: $0, tallGrass: nil) })
        let sizes = [CGSize(width: 960, height: 640), CGSize(width: 600, height: 372)]
        var cells: [(image: CGImage, note: String)] = []
        for s in sizes { cells.append(try await cell(s, map: map)) }
        let gap = 24, head = 90
        let width = gap + cells.reduce(0) { $0 + $1.image.width + gap }
        let height = head + (cells.map(\.image.height).max() ?? 0) + gap
        let ctx = K.context(width, height)
        ctx.setFillColor(CGColor(srgbRed: 0.12, green: 0.13, blue: 0.15, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        func text(_ s: String, _ x: Int, _ yTop: Int, _ size: CGFloat, _ color: NSColor = .white) {
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: .bold), .foregroundColor: color]
            ctx.textPosition = CGPoint(x: CGFloat(x), y: CGFloat(height - yTop) - size)
            CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: attributes)), ctx)
        }
        text("싫어요, 아니 좋아요 · 내 차례, 입력창 열림 (샘플 데이터)", gap, 12, 34)
        text("sample data (invented nicknames). A real three-player game driven through the controller to my turn; the chat field is a DRAWN STAND-IN; 960x640 and 600x372 at 2x.", gap, 56, 20, NSColor(white: 0.85, alpha: 1))
        var x = gap
        for c in cells {
            ctx.draw(c.image, in: CGRect(x: x, y: gap, width: c.image.width, height: c.image.height))
            x += c.image.width + gap
        }
        try K.write(try XCTUnwrap(ctx.makeImage()), out.appendingPathComponent("chip-game-my-turn.png"))
        try cells.map(\.note).joined(separator: "\n").write(to: out.appendingPathComponent("chip-game-my-turn.txt"), atomically: true, encoding: .utf8)
    }
}
