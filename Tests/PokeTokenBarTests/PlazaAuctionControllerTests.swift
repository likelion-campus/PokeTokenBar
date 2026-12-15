import XCTest
@testable import PokeTokenBar

private struct EmptyAuctionFetcher: PlazaSpriteFetching {
    func animated(speciesID: Int, shiny: Bool, form: PokemonForm?, back: Bool) async -> [(image: PlazaImage, delay: TimeInterval)] { [] }
    func still(speciesID: Int, shiny: Bool, form: PokemonForm?, back: Bool) async -> PlazaImage? { nil }
    func egg() async -> PlazaImage? { nil }
}

/// Counts the sprites a panel asks for (nothing is ever loaded: unit tests never reach the network).
@MainActor private final class CountingAuctionIcons: PlazaIconSource {
    private(set) var sprites: [Int: Int] = [:]
    func cachedIcon(speciesID: Int?) -> PlazaImage? { nil }
    func icon(speciesID: Int?) async -> PlazaImage? { nil }
    func sprite(speciesID: Int?, shiny: Bool, form: PokemonForm?) async -> PlazaImage? {
        if let id = speciesID { sprites[id, default: 0] += 1 }
        return PlazaImage(bitmap: PlazaBitmap(width: 2, height: 2, fill: PlazaRGBA(r: 200, g: 100, b: 50, a: 255)))
    }
}

/// The number auction at the plaza table: my plaza is a real controller, the teammates are bare sessions each driving its own engine and sending its
/// own bid, as their own plazas would. The host (the first teammate, seat 0) deals. Same world as `PlazaChipControllerTests`.
@MainActor
final class PlazaAuctionControllerTests: XCTestCase {
    private var hub: FakeTransportHub!
    private var dirs: [URL] = []
    private var code: TeamCode!
    private var now = Date(timeIntervalSince1970: 1_800_000_000)
    private var up: Double = 100
    private var viewport = CGSize(width: 960, height: 640)
    private var names: [Int] = []
    private var asked: [String] = []
    private var icons = CountingAuctionIcons()
    private let mKey: UInt16 = 46, yKey: UInt16 = 16, nKey: UInt16 = 45, leftKey: UInt16 = 123, rightKey: UInt16 = 124, upKey: UInt16 = 126
    private let returnKey: UInt16 = 36, escKey: UInt16 = 53, spaceKey: UInt16 = 49
    private static let park: @MainActor (Duration) async -> Void = { _ in try? await Task.sleep(for: .seconds(3600)) }
    private static let pikachu = TeamMonSummary(speciesID: 25, isShiny: false, form: nil, speciesName: "Pikachu", gender: nil)

    override func setUp() async throws {
        hub = FakeTransportHub()
        var rng = SystemRandomNumberGenerator()
        code = TeamCode.generate(using: &rng)
        now = Date(timeIntervalSince1970: 1_800_000_000)
        up = 100
        names = []
        asked = []
        icons = CountingAuctionIcons()
    }

    override func tearDown() async throws {
        for d in dirs { try? FileManager.default.removeItem(at: d) }
        dirs = []
    }

    @MainActor final class Node {
        let settings: TeamSettings
        let session: TeamSession
        let transport: FakeTeamTransport
        var engine: PlazaGameEngine
        var id: String { settings.memberID }

        init(settings: TeamSettings, session: TeamSession, transport: FakeTeamTransport) {
            self.settings = settings
            self.session = session
            self.transport = transport
            engine = PlazaGameEngine(me: settings.memberID)
        }

        /// What a plaza does every step: hear, move, tell (with its bid).
        func step(_ now: Date) {
            advance(now)
            tell()
        }

        /// Hear and move, without telling anyone (its writes stay on this machine until `tell`).
        func advance(_ now: Date) {
            let members = session.members.values
            for m in members where m.inPlaza { if let j = m.gameJoin { engine.heardPlaying(j) } }
            for m in members { engine.learn(m.game, from: m.memberID, now: now) }
            let id = engine.state?.id
            engine.tick(now: now, present: Set(members.filter(\.inPlaza).map(\.memberID)),
                        joins: Set(members.filter { $0.inPlaza && id != nil && $0.gameJoin == id }.map(\.memberID)),
                        connected: !members.isEmpty, heard: Set(session.members.keys),
                        bids: Dictionary(uniqueKeysWithValues: members.filter(\.inPlaza).compactMap { m in m.gameBid.map { (m.memberID, $0) } }))
        }

        func tell() { session.updateGame(engine.state, join: engine.joined, bell: nil, choice: nil, bid: engine.auctionBid) }
    }

    private func node(_ name: String, id: String) -> Node {
        let defaults = TestDefaults.make(suite: "plaza.auction.\(UUID())")
        defaults.set(id, forKey: "team.memberID")
        let settings = TeamSettings(defaults: defaults)
        settings.code = code
        settings.nickname = name
        settings.isEnabled = true
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PlazaAuctionControllerTests-\(UUID())")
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

    @MainActor struct World {
        let c: PlazaWindowController, me: Node, b: Node, d: Node, input: PlazaTypingChatInput
        var links: [FakeConnection]
        var scene: PlazaScene { c.scene! }
    }

    private func controller(_ me: Node, input: PlazaTypingChatInput, shell: any PlazaWindowShell, text: (any PlazaTextEngine)? = nil) -> PlazaWindowController {
        let prefs = PlazaPreferences(defaults: TestDefaults.make(suite: "plaza.auction.prefs.\(UUID())"))
        prefs.saveLastTile(TilePoint(x: 10, y: 6))
        return PlazaWindowController(preferences: prefs, loader: PlazaCharacterLoader(fetcher: EmptyAuctionFetcher()),
                                     nickname: { "나" }, memberID: { me.settings.memberID },
                                     subject: { .init(speciesID: 25, isShiny: false) },
                                     myRosterEntry: { nil },
                                     throwItem: { [unowned self] name in asked.append(name); return nil }, session: me.session,
                                     clock: { [unowned self] in now }, uptime: { [unowned self] in up },
                                     renderCheckSleep: Self.park, focusTickSleep: Self.park,
                                     dittoLoopSleep: ParkedDitto.loopSleep, dittoSeed: { ParkedDitto.seed },
                                     shell: shell, chatInput: input, icons: icons,
                                     pokemonName: { [unowned self] dex in names.append(dex); return "이름\(dex)" },
                                     chipClock: PlazaAnimationClock(interval: 1.0 / 30) { _, _ in {} },
                                     tableText: text)   // no beat ever fires: motion is not what these tests measure
    }

    private func settle() async { for _ in 0..<30 { await Task.yield() } }

    private func press(_ w: World, _ key: UInt16, repeating: Bool = false) {
        w.c.scene?.handleKeyDown(keyCode: key, characters: key == spaceKey ? " " : "ㅁ", isRepeat: repeating)
    }

    private func click(_ w: World, card n: Int) { w.c.hud.onAction?(.auctionTable, PlazaPanelHit(action: "card", index: n)) }

    private func world(shell: any PlazaWindowShell = PlazaHeadlessShell(), hostName: String = "가", size: CGSize? = nil,
                       meID: String = "m-me", hostID: String = "a-host", text: (any PlazaTextEngine)? = nil) async -> World {
        let me = node("나", id: meID), b = node(hostName, id: hostID), d = node("다", id: "z-last")
        let input = PlazaTypingChatInput()
        let c = controller(me, input: input, shell: shell, text: text)
        c.prepareScene()
        if let size { c.hud.setViewport(size, scale: 2) }
        let links = [hub.connect(me.transport, to: b.transport), hub.connect(me.transport, to: d.transport)]
        hub.connect(b.transport, to: d.transport)
        await settle()
        for (i, o) in [b, d].enumerated() {
            o.session.updatePlazaPosition(inPlaza: true, tile: TilePoint(x: 11 + i, y: 6), facing: .left, isWalking: false, isFlushed: false)
        }
        await settle()
        return World(c: c, me: me, b: b, d: d, input: input, links: links)
    }

    private func sync(_ w: World) async {
        for _ in 0..<6 {
            w.b.step(now)
            w.d.step(now)
            await settle()
            w.c.advanceGame()
            await settle()
        }
    }

    /// 0.1 s of time, once per step.
    private func run(_ w: World, ticks: Int) async {
        for _ in 0..<ticks {
            now += 0.1
            up += 0.1
            w.b.step(now)
            w.d.step(now)
            await settle()
            w.c.advanceGame()
            await settle()
        }
    }

    private func run(_ w: World, seconds: Double) async { await run(w, ticks: Int((seconds * 10).rounded())) }

    @discardableResult
    private func until(_ w: World, limit: Int = 400, _ done: () -> Bool) async -> Bool {
        for _ in 0..<limit {
            if done() { return true }
            await run(w, ticks: 1)
        }
        return done()
    }

    /// The host opens, I join (and the third unless told), the lobby closes: the game is locked and the countdown runs.
    private func lock(_ w: World, seed: UInt64 = 348, meJoins: Bool = true, dJoins: Bool = true, beforeLock: () async -> Void = {}) async {
        w.b.engine.makeSeed = { seed }
        XCTAssertTrue(w.b.engine.open(.auction, now: now))
        await sync(w)
        if meJoins { press(w, yKey) }
        await settle()
        w.d.step(now)
        if dJoins { w.d.engine.answer(join: true, now: now) }
        w.d.tell()
        await sync(w)
        await beforeLock()
        now += PlazaGame.recruitSeconds
        up += PlazaGame.recruitSeconds
        await sync(w)
        XCTAssertNotNil(w.c.gameState?.auction, "test precondition: the game is locked")
    }

    /// Past the countdown: the first pick is open on my clock.
    private func play(_ w: World, seed: UInt64 = 348, dJoins: Bool = true) async {
        await lock(w, seed: seed, dJoins: dJoins)
        await run(w, seconds: PlazaGame.countdownSeconds + 0.3)
    }

    /// The staged position every machine hears: the host's state edited, step + 1.
    private func stage(_ w: World, _ edit: (inout PlazaAuctionState) -> Void) async {
        var s = w.b.engine.state!
        edit(&s.auction!)
        s.auction!.step = max(s.auction!.step, s.auction!.rows.count) + 1
        w.b.engine.learn(s, now: now)
        w.b.tell()
        await run(w, seconds: 0.3)
    }

    /// The game ends at once, as the dealer would write it.
    private func endGame(_ w: World, rows: [[Int]], playing: Set<Int> = [0, 1, 2]) async {
        var s = w.b.engine.state!
        s.auction!.rows = rows
        s.auction!.step = max(s.auction!.step, rows.count) + 1
        s = PlazaAuction.ended(s, playing: playing, at: now.timeIntervalSince1970)
        w.b.engine.learn(s, now: now)
        w.b.tell()
        await run(w, seconds: 0.3)
    }

    /// A teammate plays `card` (default its smallest held card) through its own engine, as its plaza would.
    private func bid(_ w: World, _ n: Node, _ card: Int? = nil) {
        let s = n.engine.state!
        let seat = s.players.firstIndex(of: n.id)!
        XCTAssertEqual(n.engine.bidAuction(card: card ?? PlazaAuction.hand(s, seat: seat)[0], now: now), .sent)
        n.tell()
    }

    private func bids(_ w: World) -> [PlazaAuctionBid] {
        var found: [PlazaAuctionBid] = []
        for sent in w.me.transport.sent {
            if case .presence(let p) = sent.message, let b = p.gameBid, found.last != b { found.append(b) }
        }
        return found
    }

    private func sentChats(_ w: World) -> [String] {
        w.me.transport.sent.compactMap { if case .chat(let c) = $0.message { c.text } else { nil } }
    }

    private var suppressedAll: (PlazaWindowController) -> Set<PlazaPanelID> { { Set($0.hud.panels.map(\.id)).subtracting([.auctionTable]) } }

    private func panel(_ w: World) throws -> PlazaAuctionTablePanel { try XCTUnwrap(w.c.hud.panels.first { $0.id == .auctionTable } as? PlazaAuctionTablePanel) }

    private func resultLines(_ w: World) -> [String]? {
        if case .result(let lines)? = w.c.auctionBoard?.center { return lines }
        return nil
    }

    private func playing(_ w: World) -> (pot: [Int], deckLeft: Int, event: String?, line: String, reveal: PlazaAuctionBoard.Reveal?)? {
        if case .playing(let pot, let deckLeft, let event, let line, let reveal)? = w.c.auctionBoard?.center { return (pot, deckLeft, event, line, reveal) }
        return nil
    }

    private var myHand: (World) -> [Int] { { w in w.c.auctionBoard?.seats.first?.held ?? [] } }

    /// All three play in the round in play: I play my selected card, the dealer reveals at once. Returns when the reveal has reached my table.
    private func revealRound(_ w: World, mine pick: Int? = nil, b bCard: Int? = nil, d dCard: Int? = nil) async {
        let rows = w.c.gameState?.auction?.rows.count ?? 0
        bid(w, w.b, bCard)
        bid(w, w.d, dCard)
        if let pick { click(w, card: pick) }
        press(w, upKey)
        await until(w) { (w.c.gameState?.auction?.rows.count ?? 0) > rows }
        await run(w, seconds: 0.2)
    }

    // MARK: - The selftest's fixture table

    func testAFixtureTableOpensSurvivesTenGameStepsAndClears() async {
        let w = await world()
        let seat = { (i: Int) in PlazaAuctionBoard.Seat(id: "f\(i)", name: "F\(i)", nameColor: PlazaColor(hex: 0xFF8A80), mon: Self.pikachu, held: Array(1...15),
                                                          taken: [], played: false, state: .playing) }
        let board = PlazaAuctionBoard(seats: (0..<3).map(seat), center: .playing(pot: [4], deckLeft: 14, event: nil, line: "g", reveal: nil), bar: nil, selected: 8,
                                      canPlay: true, score: 0, twoPlayer: false, chatOpen: false, note: nil, revealed: 0)
        w.c.setAuctionBoardForTesting(board)
        XCTAssertTrue(w.c.isAuctionTableOpen)
        XCTAssertEqual(w.c.hud.suppressed, suppressedAll(w.c))
        await run(w, ticks: 10)
        XCTAssertTrue(w.c.isAuctionTableOpen, "ten game steps leave the fixture open")
        XCTAssertEqual(w.c.auctionBoard, board, "and as it was")
        press(w, rightKey)
        press(w, leftKey)
        press(w, upKey)
        XCTAssertEqual(w.c.auctionTableKeyCount, 3, "Right, Left and Up reached the table")
        XCTAssertTrue(bids(w).isEmpty, "with no game behind it nothing was sent")
        w.c.setAuctionBoardForTesting(nil)
        XCTAssertFalse(w.c.isAuctionTableOpen)
        XCTAssertTrue(w.c.hud.suppressed.isEmpty)
    }

    // MARK: - Opening

    func testTheTableOpensForPlayersAndHidesEveryPanelButTheLog() async {
        let w = await world()
        await lock(w)
        XCTAssertTrue(w.c.isAuctionTableOpen)
        XCTAssertEqual(w.c.overlayContent, .auctionTable)
        XCTAssertEqual(w.c.hud.suppressed, suppressedAll(w.c))
        XCTAssertNotNil(w.c.auctionBoard)
        guard case .countdown? = w.c.auctionBoard?.center else { return XCTFail("the countdown shows first") }
        XCTAssertNil(w.c.auctionBoard?.bar)
        XCTAssertEqual(w.c.auctionBoard?.canPlay, false)
        press(w, returnKey)
        XCTAssertEqual(w.c.hud.suppressed, suppressedAll(w.c).subtracting([.chatLog]), "open field: the table and the log")
        XCTAssertEqual(w.c.auctionBoard?.chatOpen, true, "the board follows the field between steps")
        w.input.close()
        XCTAssertEqual(w.c.auctionBoard?.chatOpen, false)
        XCTAssertEqual(w.c.hud.suppressed, suppressedAll(w.c))
    }

    func testAWatcherSeesNoTableAndTheRosterLine() async {
        let w = await world()
        await lock(w, meJoins: false)
        await run(w, seconds: PlazaGame.countdownSeconds + 0.5)
        XCTAssertFalse(w.c.isAuctionTableOpen)
        XCTAssertEqual(w.c.overlayContent, .none)
        XCTAssertNil(w.c.auctionBoard)
        XCTAssertNil(w.c.gameTitle, "no bomb countdown")
        XCTAssertNil(w.c.gameCard)
        let rows = w.c.gameState?.auction?.rows.count ?? 0
        XCTAssertEqual(w.c.gameStatus, L(.ko).plazaAuctionStatus(cardsLeft: 11 - rows), "two players play 12 rounds: the deck's count as the table shows it")
        XCTAssertNil(w.c.gameView.hint)
        XCTAssertNil(w.c.gameView.holder)
    }

    func testTheTableTakesOverAnOverlayOrPhotoModeButKeepsAnOpenLine() async {
        let shell = RecordingPlazaShell()
        var w = await world(shell: shell)
        await lock(w) {
            press(w, returnKey)
            w.input.type("안녕")
            _ = shell.take()
        }
        XCTAssertTrue(w.c.isAuctionTableOpen)
        XCTAssertTrue(w.input.isOpen, "the chat field stays open")
        XCTAssertEqual(w.input.text, "안녕")
        XCTAssertFalse(shell.calls.contains(.focusScene), "opening the table does not take focus from the field")
        w.input.close()

        w = await world()
        await lock(w) {
            press(w, mKey)
            if case .gameMenu = w.c.overlayContent {} else { XCTFail("test precondition: M opened the game menu") }
        }
        XCTAssertEqual(w.c.overlayContent, .auctionTable, "replaced")

        w = await world()
        await lock(w) {
            w.scene.enterPhotoMode()
            XCTAssertTrue(w.c.isPhotoMode, "test precondition")
        }
        XCTAssertTrue(w.c.isAuctionTableOpen)
        XCTAssertFalse(w.c.isPhotoMode, "photo mode is left")
    }

    func testTheBoardSeatsMeAtTheBottomThenClockwise() async {
        let w = await world()
        await play(w)
        XCTAssertEqual(w.c.gameState?.players, ["a-host", "m-me", "z-last"], "test precondition: I sit between")
        XCTAssertEqual(w.c.auctionBoard?.seats.map(\.id), ["m-me", "z-last", "a-host"])
        XCTAssertEqual(w.c.auctionBoard?.seats.first?.name, "나")
        XCTAssertEqual(w.c.auctionBoard?.twoPlayer, false)
    }

    // MARK: - Keys

    func testArrowsSelectAndUpPlaysOnlyWhilePicking() async throws {
        let w = await world()
        await lock(w)
        // The countdown: the keys are counted (they passed the chat guard) and do nothing.
        press(w, upKey)
        press(w, rightKey)
        XCTAssertEqual(w.c.auctionTableKeyCount, 2)
        XCTAssertTrue(bids(w).isEmpty)
        await run(w, seconds: PlazaGame.countdownSeconds + 0.3)
        XCTAssertEqual(w.c.auctionBoard?.canPlay, true)
        XCTAssertEqual(w.c.auctionBoard?.selected, 8, "the first round starts on the middle card")
        press(w, rightKey)
        XCTAssertEqual(w.c.auctionBoard?.selected, 9)
        press(w, leftKey); press(w, leftKey)
        XCTAssertEqual(w.c.auctionBoard?.selected, 7)
        for _ in 0..<10 { press(w, leftKey) }
        XCTAssertEqual(w.c.auctionBoard?.selected, 1, "no wrap at the left end")
        for _ in 0..<20 { press(w, rightKey) }
        XCTAssertEqual(w.c.auctionBoard?.selected, 15, "none at the right")
        for _ in 0..<7 { press(w, leftKey) }
        XCTAssertEqual(w.c.auctionBoard?.selected, 8)
        XCTAssertTrue(bids(w).isEmpty, "arrows never play")
        press(w, upKey)
        let game = try XCTUnwrap(w.c.gameState)
        XCTAssertEqual(bids(w), [PlazaAuctionBid(game: game.id, round: 0, card: 8)], "Up plays the selected card")
        XCTAssertEqual(w.c.auctionBoard?.seats.first?.played, true)
        XCTAssertEqual(w.c.auctionBoard?.canPlay, false)
        press(w, leftKey)
        press(w, rightKey)
        XCTAssertEqual(w.c.auctionBoard?.selected, 8, "after my card the arrows do nothing")
        XCTAssertEqual(bids(w).count, 1)
    }

    func testUpTwiceOrHeldPlaysOneCardAndNothingDuringTheReveal() async throws {
        let w = await world()
        await play(w)
        press(w, upKey, repeating: true)
        XCTAssertTrue(bids(w).isEmpty, "a held key's repeat plays nothing")
        press(w, upKey)
        let first = try XCTUnwrap(bids(w).first)
        XCTAssertEqual(first.card, 8)
        // The second press may be meant for a card another hand showed: whichever card is selected then, the round keeps the first.
        click(w, card: 12)
        press(w, upKey)
        press(w, upKey)
        XCTAssertEqual(bids(w), [first], "the engine keeps the first card of the round")
        // The reveal: nothing plays, and no key is a bid for the next round.
        bid(w, w.b, 3)
        bid(w, w.d, 4)
        await until(w) { (w.c.gameState?.auction?.rows.count ?? 0) == 1 }
        XCTAssertEqual(w.c.gameState?.auction?.rows.first?[1], 8, "my first card is the one that was revealed")
        XCTAssertNotNil(playing(w)?.reveal, "test precondition: the reveal shows")
        press(w, upKey)
        press(w, leftKey)
        XCTAssertEqual(bids(w), [first], "during the reveal Up plays nothing")
        XCTAssertEqual(w.c.auctionBoard?.canPlay, false)
    }

    func testACardClickSelectsAndASecondClickPlays() async throws {
        let w = await world()
        await play(w)
        click(w, card: 3)
        XCTAssertEqual(w.c.auctionBoard?.selected, 3, "a click on another card only selects it")
        XCTAssertTrue(bids(w).isEmpty)
        click(w, card: 3)
        XCTAssertEqual(bids(w).map(\.card), [3], "a click on the selected card plays it")

        // With the field open: the clicks act all the same, and the field is untouched.
        let v = await world()
        await play(v)
        press(v, returnKey)
        XCTAssertTrue(v.input.isOpen)
        click(v, card: 5)
        XCTAssertEqual(v.c.auctionBoard?.selected, 5)
        XCTAssertTrue(bids(v).isEmpty)
        click(v, card: 5)
        XCTAssertEqual(bids(v).map(\.card), [5], "a click plays while I type")
        XCTAssertTrue(v.input.isOpen, "and does not touch the field")
    }

    func testTypingAtTheTableNeverPlays() async throws {
        let shell = RecordingPlazaShell()
        let w = await world(shell: shell)
        await play(w)
        press(w, yKey)
        press(w, nKey)
        XCTAssertTrue(bids(w).isEmpty, "a letter typed with the field closed plays nothing")
        XCTAssertEqual(w.c.auctionTableKeyCount, 0)
        press(w, returnKey)
        XCTAssertTrue(w.input.isOpen)
        press(w, rightKey)
        press(w, leftKey)
        press(w, upKey)
        XCTAssertTrue(bids(w).isEmpty, "with the field open the arrows are the field's (its caret)")
        XCTAssertEqual(w.c.auctionBoard?.selected, 8, "and they do not move the selection")
        XCTAssertEqual(w.c.auctionTableKeyCount, 0)
        _ = shell.take()
        w.input.close()   // Esc in the field closes only the field
        XCTAssertEqual(w.c.overlayContent, .auctionTable)
        XCTAssertTrue(shell.calls.contains(.focusScene))
        press(w, upKey)
        XCTAssertEqual(bids(w).map(\.card), [8], "the field closed: Up plays at once, with no grace")
        XCTAssertEqual(w.c.auctionTableKeyCount, 1)
    }

    func testSpaceYNAndEscDoNothingDuringPlay() async {
        let w = await world()
        await play(w)
        for key in [spaceKey, escKey, yKey, nKey] { press(w, key) }
        XCTAssertTrue(w.c.isAuctionTableOpen)
        XCTAssertTrue(bids(w).isEmpty)
        XCTAssertEqual(w.c.auctionTableKeyCount, 0)
        XCTAssertEqual(w.c.auctionBoard?.selected, 8)
    }

    func testAwayShowsOnMySeatAndAnyArrowBringsMeBack() async throws {
        for (label, send) in [("left", { (w: World, t: PlazaAuctionControllerTests) in t.press(w, t.leftKey) }),
                              ("right", { w, t in t.press(w, t.rightKey) }),
                              ("up", { w, t in t.press(w, t.upKey) }),
                              ("click", { w, t in t.click(w, card: 5) })] {
            let w = await world()
            await play(w)
            await stage(w) { $0.timeouts[1] = PlazaAuction.awayAfter }
            XCTAssertEqual(w.c.auctionBoard?.seats.first?.state, .away, label)
            XCTAssertEqual(w.c.auctionBoard?.note, L(.ko).plazaAuctionAwayNote, label)
            XCTAssertEqual(w.c.auctionBoard?.canPlay, false, label)
            let selected = w.c.auctionBoard?.selected
            send(w, self)
            let game = try XCTUnwrap(w.c.gameState)
            XCTAssertEqual(bids(w), [PlazaAuctionBid(game: game.id, round: 0, card: 0)], "\(label): a return, never a card")
            await until(w) { w.c.auctionBoard?.seats.first?.state == .playing }
            XCTAssertEqual(w.c.auctionBoard?.seats.first?.state, .playing, "\(label): the dealer brought me back")
            XCTAssertNil(w.c.auctionBoard?.note, label)
            XCTAssertEqual(w.c.auctionBoard?.selected, selected, "\(label): the return did not move the selection")
            XCTAssertEqual(w.c.auctionBoard?.canPlay, true, "\(label): and I may play")
            XCTAssertEqual(w.c.auctionBoard?.seats.first?.played, false, "\(label): the return is not a card")
        }
    }

    /// A seat goes away the real way: two timeouts through two reveals, so the table already has events. The guide (the drawn `.line`) says it, not
    /// only the board's model (after a reveal the event row takes the note's old place, so the guide is the only place left).
    func testAnAwaySeatReadsTheAwayNoteInTheDrawnGuideAfterRealReveals() async throws {
        for size in [CGSize(width: 960, height: 640), CGSize(width: 600, height: 372), CGSize(width: 420, height: 300)] { try await awayNoteInGuide(size) }
    }

    private func awayNoteInGuide(_ size: CGSize) async throws {
        let w = await world(size: size)
        let host = RecordingPanelHost()   // the HUD holds its host weakly
        w.c.hud.host = host
        await play(w)
        for round in 0..<PlazaAuction.awayAfter {
            bid(w, w.b)
            bid(w, w.d)
            let revealed = await until(w) { (w.c.gameState?.auction?.rows.count ?? 0) > round }
            XCTAssertTrue(revealed, "test precondition: round \(round) was revealed without me")
            await run(w, seconds: PlazaAuction.revealSeconds + 0.3)
        }
        XCTAssertEqual(w.c.auctionBoard?.seats.first?.state, .away, "test precondition: two timeouts made me away")
        XCTAssertNotNil(playing(w)?.event, "test precondition: the table has an event, so the board's note is not drawn")
        let l = L(.ko)
        let guide = try XCTUnwrap(try panel(w).placed.items.first { $0.kind == .line }, "the guide is drawn")
        XCTAssertTrue([l.plazaAuctionAwayNote, l.plazaAuctionAwayNoteShort, l.plazaAuctionAwayNoteShortest].contains(guide.text), "\(size): it says I am away: \(guide.text)")
        XCTAssertEqual(playing(w)?.line, guide.text, "\(size): the board's line is what is drawn")
        XCTAssertFalse(guide.text.hasSuffix("…"), "\(size): not cut")
        if size.width == 960 { XCTAssertEqual(guide.text, l.plazaAuctionAwayNote, "the full note where it fits") }
        withExtendedLifetime(host) {}
    }

    // MARK: - The board

    func testMyLateBidShowsTheCardThatWasPlayed() async throws {
        for playsAgain in [false, true] {
            let w = await world()
            await play(w)
            // The dealer reveals at the end of the pick without me knowing yet: its plaza steps, mine does not.
            for _ in 0..<160 {
                now += 0.1
                up += 0.1
                w.b.advance(now)   // the dealer's write is not told yet
                w.d.step(now)
                await settle()
            }
            XCTAssertEqual(w.b.engine.state?.auction?.rows.count, 1, "test precondition: the dealer revealed")
            XCTAssertEqual(w.c.gameState?.auction?.rows.count, 0, "test precondition: my plaza has not seen it")
            XCTAssertEqual(w.c.auctionBoard?.canPlay, true)
            click(w, card: 8)   // my screen still shows the round: the selected card is played (late)
            click(w, card: 8)
            XCTAssertEqual(bids(w).map(\.card), [8], "test precondition: my late card went out")
            w.b.tell()
            await run(w, seconds: 0.3)
            let s = try XCTUnwrap(w.c.gameState)
            let smallest = try XCTUnwrap(PlazaAuction.hand(PlazaGameState(id: "x", kind: "auction", host: "a", opensAt: 0), seat: 1).first)
            XCTAssertEqual(s.auction?.rows.first?[1], smallest, "the dealer played my smallest card")
            XCTAssertEqual(smallest, 1)
            let board = try XCTUnwrap(w.c.auctionBoard)
            XCTAssertFalse(board.seats[0].held.contains(1), "my hand lacks the card that was played for me")
            XCTAssertTrue(board.seats[0].held.contains(8), "and still holds the one I tried")
            XCTAssertEqual(board.seats[0].played, false, "the late card is not a card on the table")
            XCTAssertEqual(playing(w)?.line, L(.ko).plazaAuctionTimedOut(names: []), "the line says my timeout")
            XCTAssertEqual(playing(w)?.reveal?.cards[0], 1)

            // The next pick: the card I tried late is not in the next row unless I play it again.
            await run(w, seconds: PlazaAuction.revealSeconds + 0.3)
            XCTAssertEqual(w.c.auctionBoard?.canPlay, true)
            XCTAssertEqual(w.c.auctionBoard?.selected, 8, "the selection stayed on the card I tried")
            bid(w, w.b)
            bid(w, w.d)
            if playsAgain { press(w, upKey) }
            await until(w, limit: 200) { (w.c.gameState?.auction?.rows.count ?? 0) == 2 }
            let second = try XCTUnwrap(w.c.gameState?.auction?.rows.last?[1])
            if playsAgain {
                XCTAssertEqual(second, 8, "played again: it is in the row")
            } else {
                XCTAssertEqual(second, 2, "not played again: my smallest card goes, not the one I tried")
                XCTAssertTrue(w.c.auctionBoard?.seats[0].held.contains(8) == true)
            }
        }
    }

    func testATwoPlayerTableHidesMyRemovedCardsAndNotesTheirs() async throws {
        let w = await world()
        await play(w, dJoins: false)
        let s = try XCTUnwrap(w.c.gameState)
        XCTAssertEqual(s.players.count, 2, "test precondition")
        let board = try XCTUnwrap(w.c.auctionBoard)
        XCTAssertTrue(board.twoPlayer)
        let mine = PlazaAuction.removedCards(seed: s.seed, players: 2, seat: s.players.firstIndex(of: w.me.id)!)
        let theirs = PlazaAuction.removedCards(seed: s.seed, players: 2, seat: s.players.firstIndex(of: w.b.id)!)
        XCTAssertEqual(mine.count, 3)
        XCTAssertTrue(Set(board.seats[0].held).isDisjoint(with: mine), "my hand lacks my removed cards")
        XCTAssertEqual(board.seats[0].held.count, 12)
        XCTAssertEqual(board.seats[1].held, Array(1...15), "an opponent's strip keeps its removed cells (nobody can tell them from played ones)")
        XCTAssertEqual(Set(theirs).count, 3)
        // Round 12 is the last at two players: its deck count follows.
        XCTAssertEqual(playing(w)?.deckLeft, 11)
        XCTAssertEqual(playing(w)?.pot.count, 1)
    }

    func testABidNeverShowsBeforeTheReveal() async throws {
        let w = await world()
        await play(w)
        bid(w, w.b, 12)
        await run(w, seconds: 0.3)
        XCTAssertEqual(w.c.gameState?.auction?.rows.count, 0, "test precondition: not revealed")
        var board = try XCTUnwrap(w.c.auctionBoard)
        var theirs = try XCTUnwrap(board.seats.first { $0.id == w.b.id })
        XCTAssertTrue(theirs.played, "their card is down")
        XCTAssertTrue(theirs.held.contains(12), "but the strip still holds the 12: the bid rides presence, the board shows nothing of it")
        XCTAssertEqual(theirs.held, Array(1...15))
        XCTAssertNil(playing(w)?.reveal)
        XCTAssertEqual(playing(w)?.line, L(.ko).plazaAuctionPickGuide, "I have not played: the guide says how")
        bid(w, w.d, 9)
        await settle()
        press(w, upKey)
        XCTAssertEqual(playing(w)?.line, L(.ko).plazaAuctionWaiting(0), "mine is out and nobody is awaited")
        await until(w) { w.c.gameState?.auction?.rows.count == 1 }
        board = try XCTUnwrap(w.c.auctionBoard)
        theirs = try XCTUnwrap(board.seats.first { $0.id == w.b.id })
        XCTAssertFalse(theirs.held.contains(12), "after the reveal the 12 is gone from the strip")
        XCTAssertEqual(theirs.held.count, 14)
        let reveal = try XCTUnwrap(playing(w)?.reveal)
        XCTAssertEqual(reveal.cards, [8, 9, 12], "the cards by board seat, mine first")
        XCTAssertEqual(board.revealed, 1)
    }

    func testTheWaitingLineCountsTheSeatsStillAwaited() async throws {
        let w = await world()
        await play(w)
        press(w, upKey)
        XCTAssertEqual(playing(w)?.line, L(.ko).plazaAuctionWaiting(2), "two seats have not played")
        bid(w, w.d, 4)
        await run(w, seconds: 0.3)
        XCTAssertEqual(playing(w)?.line, L(.ko).plazaAuctionWaiting(1))
    }

    func testTheRevealNamesWhoTookWhatAndWhoWasCancelled() async throws {
        let w = await world()
        await play(w)
        await revealRound(w, mine: 8, b: 8, d: 3)   // 8 is played twice: cancelled
        let s = try XCTUnwrap(w.c.gameState)
        let points = PlazaAuction.points(seed: s.seed, players: 3)
        let l = L(.ko)
        let reveal = try XCTUnwrap(playing(w)?.reveal)
        XCTAssertEqual(reveal.cancelled, [8])
        XCTAssertEqual(reveal.cards, [8, 3, 8])
        XCTAssertEqual(reveal.pot, [points[0]])
        XCTAssertEqual(reveal.winner, 1, "the only card left is d's, board seat 1")
        XCTAssertEqual(playing(w)?.event, [l.plazaAuctionTook(nickname: "다", card: 3, pot: points[0]), l.plazaAuctionCancelled(card: 8, names: ["가", "나"])].joined(separator: " · "))
        XCTAssertEqual(w.c.auctionBoard?.seats[1].taken, [points[0]], "the card went to the winner")
        XCTAssertEqual(w.c.auctionBoard?.score, 0, "my score is my own taken cards")
    }

    func testAllCancelledCarriesTheCardOnAndTheLastRoundSaysNobodyTook() async throws {
        let w = await world()
        await play(w)
        await revealRound(w, mine: 8, b: 8, d: 8)
        let l = L(.ko)
        XCTAssertEqual(playing(w)?.event, l.plazaAuctionAllCancelled)
        XCTAssertNil(playing(w)?.reveal?.winner)
        let s = try XCTUnwrap(w.c.gameState)
        let points = PlazaAuction.points(seed: s.seed, players: 3)
        await run(w, seconds: PlazaAuction.revealSeconds + 0.3)
        XCTAssertEqual(playing(w)?.pot, [points[0], points[1]], "the carried card lies under the new one, which is last")

        // The last round.
        let v = await world()
        await play(v)
        await stage(v) { $0.rows = (0..<14).map { r in (0..<3).map { k in (r + 5 * k) % 15 + 1 } } }
        await run(v, seconds: PlazaAuction.revealSeconds + 0.3)
        let last = (0..<3).map { k in (14 + 5 * k) % 15 + 1 }
        bid(v, v.b, last[0]); bid(v, v.d, last[2])
        v.c.scene?.handleKeyDown(keyCode: upKey, characters: nil, isRepeat: false)
        await until(v) { v.c.gameState?.endedAt != nil }
        XCTAssertEqual(v.c.gameState?.auction?.rows.count, 15)
    }

    func testTheLastRevealShowsBeforeTheResult() async throws {
        let w = await world()
        await play(w)
        await stage(w) { $0.rows = (0..<14).map { r in (0..<3).map { k in (r + 5 * k) % 15 + 1 } } }
        await run(w, seconds: PlazaAuction.revealSeconds + 0.3)
        XCTAssertEqual(w.c.auctionBoard?.canPlay, true)
        let last = (0..<3).map { k in (14 + 5 * k) % 15 + 1 }
        XCTAssertEqual(w.c.auctionBoard?.seats[0].held, [last[1]], "test precondition: my last card")
        bid(w, w.b, last[0]); bid(w, w.d, last[2])
        press(w, upKey)
        await until(w) { w.c.gameState?.endedAt != nil }
        await run(w, seconds: 0.2)
        XCTAssertEqual(w.c.gameState?.auction?.rows.count, 15)
        let reveal = try XCTUnwrap(playing(w)?.reveal, "the last reveal shows first, with its motion")
        XCTAssertEqual(reveal.cards, [last[1], last[2], last[0]])
        XCTAssertEqual(w.c.auctionBoard?.revealed, 15)
        XCTAssertEqual(playing(w)?.deckLeft, 0)
        XCTAssertEqual(w.c.auctionBoard?.canPlay, false)
        await run(w, seconds: PlazaAuction.revealSeconds + 0.2)
        XCTAssertNotNil(resultLines(w), "then the result")
    }

    func testTheSelectionStartsInTheMiddleThenFollowsMyLastCard() async throws {
        let w = await world()
        await play(w)
        XCTAssertEqual(w.c.auctionBoard?.selected, 8)
        click(w, card: 3)
        click(w, card: 3)
        bid(w, w.b, 1); bid(w, w.d, 2)
        await until(w) { w.c.gameState?.auction?.rows.count == 1 }
        await run(w, seconds: PlazaAuction.revealSeconds + 0.3)
        XCTAssertEqual(w.c.auctionBoard?.canPlay, true)
        XCTAssertEqual(w.c.auctionBoard?.selected, 2, "the held card nearest the 3 I played (a tie goes to the lower)")
        XCTAssertEqual(w.c.auctionBoard?.selected, PlazaAuction.selection(previous: 3, hand: w.c.auctionBoard?.seats[0].held ?? []))
    }

    func testTheBarCountsFromWhenISawTheRoundAndRendersOncePerSecond() async throws {
        let w = await world(size: viewport)
        let host = RecordingPanelHost()
        w.c.hud.host = host
        await play(w)
        XCTAssertEqual(w.c.auctionBoard?.bar, PlazaTableBar(lit: 15, low: false), "15 lit at first sight")
        await run(w, seconds: 0.1)
        _ = host.take()
        _ = host.take()
        await run(w, seconds: 3)
        let renders = host.take().filter { if case .show(.auctionTable, _, _) = $0 { true } else { false } }
        XCTAssertEqual(renders.count, 3, "one render per second: \(renders.count)")
        w.c.setRendering(visible: false)
        _ = host.take()
        await run(w, seconds: 3)
        XCTAssertTrue(host.take().filter { if case .show(.auctionTable, _, _) = $0 { true } else { false } }.isEmpty, "hidden: none")
        w.c.setRendering(visible: true)
        await endGame(w, rows: [])
        XCTAssertNil(w.c.auctionBoard?.bar, "ended: no bar")
    }

    func testStepsWithAnUnchangedGameRenderNothing() async throws {
        let w = await world(size: viewport)
        let host = RecordingPanelHost()
        w.c.hud.host = host
        await play(w)
        await run(w, seconds: 0.7)
        _ = host.take()
        let board = w.c.auctionBoard
        for _ in 0..<2 { await run(w, ticks: 1) }
        XCTAssertEqual(w.c.auctionBoard, board, "test precondition: nothing the board shows changed")
        XCTAssertTrue(host.take().filter { if case .show(.auctionTable, _, _) = $0 { true } else { false } }.isEmpty, "steps with an equal board render nothing")
    }

    // MARK: - Pictures and names

    func testTheNamesAndPicturesAreAskedOnceWhenIJoin() async throws {
        let w = await world()
        w.b.engine.makeSeed = { 7 }
        XCTAssertTrue(w.b.engine.open(.auction, now: now))
        await sync(w)
        XCTAssertTrue(names.isEmpty, "an invitation I only see asks for nothing")
        XCTAssertTrue(icons.sprites.isEmpty)
        press(w, yKey)
        await sync(w)
        XCTAssertEqual(names.sorted(), Array(1...15), "each dex number once")
        for n in 1...15 { XCTAssertEqual(icons.sprites[n], 1, "the picture of \(n)") }
        XCTAssertEqual(w.c.auctionNamesForTesting[7], "이름7")
        await sync(w)
        XCTAssertEqual(names.count, 15, "once per game")
    }

    // MARK: - The result

    func testTheResultShowsEightSecondsThenTheHUDComesBack() async throws {
        let w = await world()
        await play(w)
        await endGame(w, rows: [[3, 9, 3], [6, 1, 12]])
        let s = try XCTUnwrap(w.c.gameState)
        let l = L(.ko)
        let lines = try XCTUnwrap(resultLines(w))
        let standings = PlazaAuction.standings(s)
        let names = ["a-host": "가", "m-me": "나", "z-last": "다"]
        let leaders = standings.filter { $0.score == standings[0].score }
        XCTAssertEqual(lines.first, leaders.count > 1 ? l.plazaAuctionTie(names: leaders.map { names[$0.id]! })
                                                       : l.plazaAuctionWinner(nickname: standings[0].id == w.me.id ? nil : names[standings[0].id]))
        for row in standings {
            XCTAssertTrue(lines.contains(l.plazaAuctionResultLine(name: names[row.id]!, score: row.score, taken: row.taken)), "\(row)")
        }
        XCTAssertTrue(lines.contains(l.plazaAuctionNobody(PlazaAuction.outcome(s).nobody)), "what lies on the table belongs to nobody")
        XCTAssertEqual(lines.last, l.plazaAuctionCloseHint)
        XCTAssertNil(w.c.auctionBoard?.bar)
        XCTAssertNil(w.c.banner, "no generic win flash")
        XCTAssertNil(w.c.gameTitle)
        XCTAssertTrue(w.c.isAuctionTableOpen)
        await run(w, seconds: 7)
        XCTAssertTrue(w.c.isAuctionTableOpen, "still showing before the eight seconds are up")
        await run(w, seconds: 1.5)
        XCTAssertFalse(w.c.isAuctionTableOpen)
        XCTAssertEqual(w.c.overlayContent, .none)
        XCTAssertTrue(w.c.hud.suppressed.isEmpty)
        XCTAssertNil(w.c.auctionBoard)
        await run(w, seconds: 3)
        XCTAssertFalse(w.c.isAuctionTableOpen, "it does not reopen for that game")
    }

    func testALeaverIsListedAndNeverRanked() async throws {
        let v = await world()
        await play(v)
        await endGame(v, rows: [[3, 9, 3]], playing: [0, 1])
        XCTAssertTrue(resultLines(v)?.contains(L(.ko).plazaAuctionResultLeft(name: "다")) == true)
        XCTAssertEqual(v.c.auctionBoard?.seats.map(\.state), [.playing, .left, .playing])
    }

    func testATwoPlayerResultListsTheRemovedCards() async throws {
        let w = await world()
        await play(w, dJoins: false)
        await endGame(w, rows: [], playing: [0, 1])
        let s = try XCTUnwrap(w.c.gameState)
        let l = L(.ko)
        let cards = s.players.enumerated().map { (name: $1 == w.me.id ? "나" : "가", cards: PlazaAuction.removedCards(seed: s.seed, players: 2, seat: $0)) }
        XCTAssertTrue(resultLines(w)?.contains(l.plazaAuctionRemoved(points: PlazaAuction.removedPoints(seed: s.seed, players: 2), cards: cards)) == true, "\(resultLines(w) ?? [])")
    }

    func testSpaceOrEscClosesTheResultAtOnce() async {
        for key in [spaceKey, escKey] {
            let w = await world()
            await play(w)
            await endGame(w, rows: [])
            XCTAssertTrue(w.c.isAuctionTableOpen, "test precondition")
            press(w, key)
            XCTAssertFalse(w.c.isAuctionTableOpen, "key \(key)")
            XCTAssertTrue(w.c.hud.suppressed.isEmpty)
            await run(w, seconds: 1)
            XCTAssertFalse(w.c.isAuctionTableOpen, "key \(key): it stays closed")
        }
    }

    func testEscAndSpaceAreDroppedForASecondAfterTheResultClosesByItself() async throws {
        let shell = RecordingPlazaShell()
        let w = await world(shell: shell)
        var interacted = 0
        w.scene.onInteractKey = { interacted += 1 }
        await play(w)
        await endGame(w, rows: [])
        await run(w, seconds: PlazaAuction.resultSeconds + 0.3)
        XCTAssertFalse(w.c.isAuctionTableOpen, "test precondition: it closed by itself")
        _ = shell.take()
        await run(w, seconds: 0.4)
        press(w, escKey)
        press(w, spaceKey)
        XCTAssertFalse(shell.take().contains(.requestClose), "Esc meant for the plate does not close the window")
        XCTAssertEqual(interacted, 0, "and Space does not act on what is in front")
        await run(w, seconds: 0.8)
        press(w, spaceKey)
        XCTAssertEqual(interacted, 1, "after the second Space acts")
        press(w, escKey)
        XCTAssertFalse(shell.take().contains(.requestClose), "and Esc never closes the window: only Cmd+W does")
    }

    func testTheResultIsABannerForWatchersAndForPlayersAfterTheTable() async throws {
        let l = L(.ko)
        // A watcher: at once.
        let v = await world()
        await lock(v, meJoins: false)
        await run(v, seconds: PlazaGame.countdownSeconds + 0.3)
        await endGame(v, rows: [[3, 9]], playing: [0, 1])
        let sv = try XCTUnwrap(v.c.gameState)
        let expected = sv.winner.map { l.plazaGameWinBanner(nickname: $0 == "a-host" ? "가" : "다", game: l.plazaAuctionGameName) } ?? l.plazaGameOverBanner(game: l.plazaAuctionGameName)
        XCTAssertEqual(v.c.banner, expected)

        // A player: when the table closes.
        let w = await world()
        await play(w)
        await endGame(w, rows: [[3, 9, 3]])
        XCTAssertNil(w.c.banner, "the table shows it")
        press(w, spaceKey)
        let s = try XCTUnwrap(w.c.gameState)
        let name: (String) -> String = { ["a-host": "가", "m-me": "나", "z-last": "다"][$0] ?? "" }
        XCTAssertEqual(w.c.banner, s.winner.map { l.plazaGameWinBanner(nickname: name($0), game: l.plazaAuctionGameName) } ?? l.plazaGameOverBanner(game: l.plazaAuctionGameName))
    }

    // MARK: - Watchers, the result and the lobby

    func testWatchersSeeTheCardsLeftAndNoTable() async throws {
        let l = L(.ko)
        // Two players play 12 rounds: 11 cards left, then 10 after a reveal.
        let w = await world()
        await lock(w, meJoins: false)
        await run(w, seconds: PlazaGame.countdownSeconds + 0.3)
        XCTAssertFalse(w.c.isAuctionTableOpen, "no table for a watcher")
        XCTAssertEqual(w.c.gameStatus, l.plazaAuctionStatus(cardsLeft: 11))
        XCTAssertTrue(w.c.gameStatus?.hasPrefix("\(l.plazaAuctionGameName) 진행 중") == true)
        XCTAssertTrue(w.c.gameStatus?.hasSuffix("· 남은 11장") == true, "\(String(describing: w.c.gameStatus))")
        XCTAssertNil(w.c.gameTitle)
        XCTAssertNil(w.c.gameCard)
        XCTAssertNil(w.c.gameView.hint)
        XCTAssertNil(w.c.gameView.holder)
        bid(w, w.b)
        bid(w, w.d)
        let revealed = await until(w) { w.c.gameState?.auction?.rows.count == 1 }
        XCTAssertTrue(revealed)
        XCTAssertEqual(w.c.gameStatus, l.plazaAuctionStatus(cardsLeft: 10))
        XCTAssertFalse(w.c.isAuctionTableOpen)

        // Three players play 15: the line a teammate outside the game reads, 14 then 13.
        let v = await world()
        await play(v)
        var outsider = PlazaGameEngine(me: "outsider")
        outsider.learn(v.b.engine.state!, now: now)
        func line() -> String? {
            PlazaGameView.make(engine: outsider, now: now, joinedCount: 0, canPlay: true, flash: nil, name: { _ in "가" }).status
        }
        XCTAssertEqual(line(), l.plazaAuctionStatus(cardsLeft: 14))
        XCTAssertTrue(line()?.hasSuffix("· 남은 14장") == true)
        await stage(v) { $0.rows = [[3, 9, 3]] }
        outsider.learn(v.b.engine.state!, now: now)
        XCTAssertEqual(line(), l.plazaAuctionStatus(cardsLeft: 13))
        XCTAssertTrue(line()?.hasSuffix("· 남은 13장") == true)
    }

    /// Rows in which the seat of `leaver` wins the first pot alone (the best card for the pot's sign) and the others tie.
    private func rows(winning leaver: Int, of s: PlazaGameState) -> [[Int]] {
        let pot = PlazaAuction.points(seed: s.seed, players: s.players.count)[0]
        var row = [Int](repeating: 5, count: s.players.count)
        row[leaver] = pot >= 0 ? 15 : 1
        return [row]
    }

    func testALeaverIsNeverNamedInATieOrAsAWinner() async throws {
        let l = L(.ko)
        // A tie among the two who stayed, while the leaver holds the best score: only the stayers are named.
        let w = await world()
        await play(w)
        let s = try XCTUnwrap(w.b.engine.state)
        let leaver = try XCTUnwrap(s.players.firstIndex(of: "z-last"))
        await endGame(w, rows: rows(winning: leaver, of: s), playing: Set(s.players.indices).subtracting([leaver]))
        let ended = try XCTUnwrap(w.c.gameState)
        XCTAssertNil(ended.winner, "the two who stayed are level at 0")
        let scores = PlazaAuction.standings(ended)
        XCTAssertEqual(scores.first { $0.id == "z-last" }?.score, scores.map(\.score).max(), "test precondition: the leaver scored most")
        XCTAssertGreaterThan(scores.first { $0.id == "z-last" }?.score ?? 0, 0, "test precondition: and more than the stayers")
        XCTAssertNil(w.c.banner, "the table shows it")
        press(w, spaceKey)
        let stayers = ended.players.filter { $0 != "z-last" }.sorted().map { ["a-host": "가", "m-me": "나"][$0]! }
        XCTAssertEqual(w.c.banner, l.plazaAuctionTieBanner(names: stayers))
        XCTAssertFalse(w.c.banner?.contains("다") == true)

        // A single stayer wins although the leaver scored more.
        let v = await world()
        await lock(v, meJoins: false)
        await run(v, seconds: PlazaGame.countdownSeconds + 0.3)
        let sv = try XCTUnwrap(v.b.engine.state)
        let gone = try XCTUnwrap(sv.players.firstIndex(of: "z-last"))
        await endGame(v, rows: rows(winning: gone, of: sv), playing: Set(sv.players.indices).subtracting([gone]))
        XCTAssertEqual(v.c.gameState?.winner, "a-host")
        XCTAssertEqual(v.c.banner, l.plazaGameWinBanner(nickname: "가", game: l.plazaAuctionGameName))
    }

    func testALeaverLevelWithTheBestStayersIsNotNamedEither() async throws {
        let l = L(.ko)
        // Nothing was taken: the leaver is level at 0 with both who stayed. Only the stayers share first place.
        let w = await world()
        await play(w)
        let s = try XCTUnwrap(w.b.engine.state)
        let leaver = try XCTUnwrap(s.players.firstIndex(of: "z-last"))
        await endGame(w, rows: [], playing: Set(s.players.indices).subtracting([leaver]))
        let ended = try XCTUnwrap(w.c.gameState)
        XCTAssertEqual(Set(PlazaAuction.standings(ended).map(\.score)), [0], "test precondition: all three are level")
        XCTAssertNil(ended.winner)
        press(w, spaceKey)
        XCTAssertEqual(w.c.banner, l.plazaAuctionTieBanner(names: ["가", "나"]))

        // One stayer who is level with the leaver still wins the game.
        let v = await world()
        await lock(v, meJoins: false)
        await run(v, seconds: PlazaGame.countdownSeconds + 0.3)
        let sv = try XCTUnwrap(v.b.engine.state)
        let gone = try XCTUnwrap(sv.players.firstIndex(of: "z-last"))
        await endGame(v, rows: [], playing: Set(sv.players.indices).subtracting([gone]))
        XCTAssertEqual(v.c.gameState?.winner, "a-host")
        XCTAssertEqual(v.c.banner, l.plazaGameWinBanner(nickname: "가", game: l.plazaAuctionGameName))
    }

    func testTheInvitationClosesAtSixPlayers() async {
        let me = node("나", id: "m-me")
        let others = (0..<6).map { node("가\($0)", id: "o\($0)") }
        let input = PlazaTypingChatInput()
        let c = controller(me, input: input, shell: PlazaHeadlessShell())
        c.prepareScene()
        for o in others { hub.connect(me.transport, to: o.transport) }
        await settle()
        for (i, o) in others.enumerated() {
            o.session.updatePlazaPosition(inPlaza: true, tile: TilePoint(x: 11 + i, y: 6), facing: .left, isWalking: false, isFlushed: false)
        }
        await settle()
        let host = others[0]
        XCTAssertTrue(host.engine.open(.auction, now: now))
        host.tell()
        await settle()
        c.advanceGame()
        await settle()
        let state = host.engine.state!
        func join(_ n: Int) async {
            for o in others.dropFirst().prefix(n) { o.session.updateGame(state, join: state.id) }
            await settle()
            c.advanceGame()
            await settle()
        }
        let l = L(.ko), seconds = Int(PlazaGame.recruitSeconds)
        await join(4)   // the host and four: five
        var button = c.gameCard?.buttons.first { $0.action == "join" }
        XCTAssertEqual(button?.isEnabled, true)
        XCTAssertEqual(c.gameCard?.lines.last, l.plazaRecruitingOf(players: 5, of: PlazaAuction.maxPlayers, seconds: seconds))
        await join(5)   // six
        button = c.gameCard?.buttons.first { $0.action == "join" }
        XCTAssertEqual(button?.isEnabled, false)
        XCTAssertEqual(c.gameCard?.lines.last, l.plazaDrawFull)
        XCTAssertTrue(c.gameCard?.lines.contains(l.plazaRecruitingOf(players: 6, of: PlazaAuction.maxPlayers, seconds: seconds)) == true)
        c.scene?.handleKeyDown(keyCode: yKey, characters: "ㅛ", isRepeat: false)
        XCTAssertNil(c.gameJoined, "the Y key honours the disabled button")
    }

    func testPlayersAreRingedDuringTheGame() async {
        let w = await world()
        await lock(w)
        XCTAssertEqual(w.scene.gameMarks, ["": .alive, w.b.id: .alive, w.d.id: .alive])
        await run(w, seconds: PlazaGame.countdownSeconds + 0.3)
        XCTAssertEqual(w.scene.gameMarks, ["": .alive, w.b.id: .alive, w.d.id: .alive])
        XCTAssertFalse(w.scene.gameMarks.values.contains(.holder))
        XCTAssertNil(w.c.gameView.holder)

        let v = await world()
        await lock(v, meJoins: false)
        XCTAssertEqual(v.scene.gameMarks, [v.b.id: .alive, v.d.id: .alive], "a watcher sees the players ringed, not themself")
    }

    func testBeingIsolatedMidGameShowsTheLostConnectionBannerAndClosesTheTable() async {
        let w = await world()
        await play(w)
        XCTAssertTrue(w.c.isAuctionTableOpen, "test precondition")
        for link in w.links { hub.disconnect(link) }
        await settle()
        XCTAssertTrue(w.me.session.members.isEmpty, "test precondition: I hear nobody")
        now += 1
        w.c.advanceGame()
        XCTAssertTrue(w.c.isAuctionTableOpen, "not yet")
        now += PlazaGame.isolationLimit
        w.c.advanceGame()
        XCTAssertEqual(w.c.banner, L(.ko).plazaGameLostConnectionBanner)
        XCTAssertFalse(w.c.isAuctionTableOpen)
        XCTAssertNil(w.c.gameJoined)
    }

    // MARK: - Chat

    func testASeatedLineIsABubbleAndOtherLinesStayInTheLog() async {
        let w = await world()
        await lock(w, dJoins: false)
        XCTAssertFalse((w.c.auctionBoard?.seats.map(\.id) ?? []).contains(w.d.id), "test precondition: d only watches")
        let before = w.c.banner
        w.c.showChat(memberID: w.b.id, text: "안녕")
        XCTAssertEqual(w.c.tableChat.bubbles[w.b.id]?.text, "안녕")
        XCTAssertEqual(w.c.tableChat.missed, 0)
        w.c.showChat(memberID: w.d.id, text: "구경 중")
        XCTAssertNil(w.c.tableChat.bubbles[w.d.id])
        XCTAssertEqual(w.c.tableChat.missed, 1, "a seatless speaker's line calls miss")
        w.c.showChat(memberID: w.d.id, text: "모두 회의실로", isLoud: true)
        XCTAssertEqual(w.c.banner, before, "a megaphone line shows no banner at the table")
        press(w, returnKey)
        XCTAssertEqual(w.c.tableChat.missed, 0, "opening the field resets the count")
        XCTAssertEqual(w.c.chatLogLines.map(\.text).suffix(3), ["안녕", "구경 중", "모두 회의실로"])
    }

    func testSendingALineAtTheTableMakesMyBubbleAndClosesTheField() async throws {
        let w = await world()
        await lock(w)
        press(w, returnKey)
        w.input.type("좋아요")
        XCTAssertTrue(w.input.submit())
        XCTAssertTrue(sentChats(w).contains("좋아요"))
        XCTAssertEqual(w.c.tableChat.bubbles[w.me.id]?.text, "좋아요")
        XCTAssertFalse(w.c.tableChat.fieldOpen)
        XCTAssertEqual(w.c.tableChat.logHeight, 0)
    }

    func testALineTypedAtTheTableSurvivesTheLockAndTheResultsClose() async throws {
        let shell = RecordingPlazaShell()
        let w = await world(shell: shell)
        await lock(w) {
            press(w, returnKey)
            w.input.type("안녕")
            _ = shell.take()
        }
        await run(w, seconds: 4)
        XCTAssertEqual(w.input.text, "안녕")
        await endGame(w, rows: [])
        await run(w, seconds: PlazaAuction.resultSeconds + 0.5)
        XCTAssertFalse(w.c.isAuctionTableOpen, "the result's end closed the table")
        XCTAssertTrue(w.input.isOpen)
        XCTAssertEqual(w.input.text, "안녕")
        XCTAssertFalse(shell.calls.contains(.focusScene), "neither the opening nor the closing took focus from the open field")
        w.input.close()
    }

    /// The reduced log's lines while I type are the first of 3, 2, 1, 0 whose corner, built from the real heights, keeps the middle clear.
    private func typingLogLines(engine injected: (any PlazaTextEngine)?) async throws -> [CGFloat: Int] {
        let barHeight: CGFloat = 36
        var chosen: [CGFloat: Int] = [:]
        for size in [CGSize(width: 600, height: 372), CGSize(width: 760, height: 480), CGSize(width: 960, height: 640)] {
            now = Date(timeIntervalSince1970: 1_800_000_000)
            up = 100
            let w = await world(size: size, text: injected)
            let chatPanel = try XCTUnwrap(w.c.hud.panels.first { $0.id == .chatLog } as? PlazaChatLogPanel)
            await lock(w)
            await run(w, seconds: 0.3)
            for text in ["첫 줄이에요 꽤 길게 쓴 한마디", "둘째 줄", "셋째 줄도 조금 길어서 두 줄이 될 수도 있어요", "넷째 줄"] { w.c.showChat(memberID: w.b.id, text: text) }
            chatPanel.inputHeight = barHeight
            press(w, returnKey)
            await run(w, seconds: 0.3)
            let lines = w.c.chatLogVisibleCount
            let text = injected ?? PlatformPlaza.graphics.text
            let layout = PlazaAuctionTableLayout.make(viewport: size, seats: 3, scale: 2, text: text, corner: nil)
            var expected = 0
            for k in [3, 2, 1] {
                let log = PlazaChatLog()
                for l in w.c.chatLogLines { log.append(time: l.time, name: l.name, text: l.text, color: l.color) }
                log.isReduced = true
                log.reducedLines = k
                let height = PlazaChatLogPanel(log: log).size(in: size, scale: 2, text: text).height
                if let corner = PlazaTableChat.corner(viewport: size, barHeight: barHeight, fieldOpen: true, logHeight: height), layout.cornerClearsCentre(corner) {
                    expected = k
                    break
                }
            }
            XCTAssertEqual(lines, expected, "\(size)")
            chosen[size.width] = lines
            if expected == 0 {
                XCTAssertEqual(w.c.tableChat.logHeight, 0)
                XCTAssertTrue(w.c.hud.suppressed.contains(.chatLog), "no line: only the bar")
            } else {
                XCTAssertGreaterThan(w.c.tableChat.logHeight, 0)
                XCTAssertFalse(w.c.hud.suppressed.contains(.chatLog))
            }
            let corner = PlazaTableChat.corner(viewport: size, barHeight: barHeight, fieldOpen: true, logHeight: w.c.tableChat.logHeight)
            if let corner { XCTAssertTrue(layout.cornerClearsCentre(corner), "\(size)") }
        }
        return chosen
    }

    func testTheLogShowsAsManyLinesAsTheMiddleAndMyHandAllow() async throws {
        let chosen = try await typingLogLines(engine: nil)
        XCTAssertLessThanOrEqual(chosen[600] ?? 0, chosen[960] ?? 0)
        let fixed = try await typingLogLines(engine: PlazaStubTextEngine())
        XCTAssertLessThanOrEqual(fixed[600] ?? 0, fixed[760] ?? 0)
        XCTAssertLessThanOrEqual(fixed[760] ?? 0, fixed[960] ?? 0)
    }

    /// At 600 x 372 with six seats and the field open: how many lines the auction table keeps, and what chip pass keeps (the number to report).
    func testTheLogLinesAtTheSmallestWindowWithSixSeats() async throws {
        let size = CGSize(width: 600, height: 372)
        for (name, graphics) in [("real", PlatformPlaza.graphics), ("1.5x", PlazaBerryTablePanelTests.EnlargedGraphics(factor: 1.5) as any PlazaGraphics)] {
            let w = await world(size: size, text: graphics.text)
            let seat = { (i: Int) in PlazaAuctionBoard.Seat(id: "f\(i)", name: "F\(i)", nameColor: PlazaColor(hex: 0xFF8A80), mon: Self.pikachu, held: Array(1...15),
                                                              taken: [], played: false, state: .playing) }
            let board = PlazaAuctionBoard(seats: (0..<6).map(seat), center: .playing(pot: [4], deckLeft: 14, event: nil, line: "g", reveal: nil), bar: nil, selected: 8,
                                          canPlay: true, score: 0, twoPlayer: false, chatOpen: false, note: nil, revealed: 0)
            w.c.setAuctionBoardForTesting(board)
            let chatPanel = try XCTUnwrap(w.c.hud.panels.first { $0.id == .chatLog } as? PlazaChatLogPanel)
            for text in ["첫 줄", "둘째 줄", "셋째 줄", "넷째 줄"] { w.c.showChat(memberID: w.b.id, text: text) }
            chatPanel.inputHeight = 36
            press(w, returnKey)
            await run(w, seconds: 0.3)
            let lines = w.c.chatLogVisibleCount
            let layout = PlazaAuctionTableLayout.make(viewport: size, seats: 6, scale: 2, text: graphics.text, corner: nil)
            var expected = 0
            for k in [3, 2, 1] {
                let log = PlazaChatLog()
                for l in w.c.chatLogLines { log.append(time: l.time, name: l.name, text: l.text, color: l.color) }
                log.isReduced = true
                log.reducedLines = k
                let height = PlazaChatLogPanel(log: log).size(in: size, scale: 2, text: graphics.text).height
                if let corner = PlazaTableChat.corner(viewport: size, barHeight: 36, fieldOpen: true, logHeight: height), layout.cornerClearsCentre(corner) { expected = k; break }
            }
            XCTAssertEqual(lines, expected, name)
            w.input.close()
            w.c.setAuctionBoardForTesting(nil)
        }
    }

    // MARK: - Closing

    private func assertNothingLeft(_ w: World, windowOpen: Bool = true, file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertTrue(w.c.hud.suppressed.isEmpty, "suppressed", file: file, line: line)
        XCTAssertFalse(w.c.isChatLogReduced, "the log is back", file: file, line: line)
        XCTAssertTrue(w.c.tableChat.bubbles.isEmpty, file: file, line: line)
        XCTAssertEqual(w.c.tableChat.missed, 0, file: file, line: line)
        XCTAssertFalse(w.c.tableChat.fieldOpen, file: file, line: line)
        XCTAssertEqual(w.c.tableChat.logHeight, 0, file: file, line: line)
        XCTAssertEqual(w.c.tableChat.barHeight, 0, file: file, line: line)
        XCTAssertNil(w.c.auctionBoard, file: file, line: line)
        XCTAssertTrue(try panel(w).unplaced.isEmpty, file: file, line: line)
        guard windowOpen else { return }
        for i in 0..<6 { w.c.showChat(memberID: w.b.id, text: "줄 \(i)") }
        XCTAssertEqual(w.c.chatLogVisibleCount, PlazaChatLog.visibleCount, "the log shows its six again", file: file, line: line)
    }

    func testClosingThePlazaLeavesTheGameAndReopeningWatches() async throws {
        var w = await world(size: viewport)
        await play(w)
        press(w, returnKey)
        w.c.showChat(memberID: w.b.id, text: "안녕")
        w.c.handleClose()
        XCTAssertFalse(w.c.isAuctionTableOpen)
        try assertNothingLeft(w, windowOpen: false)

        w = await world(size: viewport)
        await play(w)
        w.c.showChat(memberID: w.b.id, text: "안녕")
        w.c.handleClose()
        w.c.prepareScene()
        await sync(w)
        await run(w, seconds: 1)
        XCTAssertFalse(w.c.isAuctionTableOpen, "reopening the plaza watches")
        XCTAssertNil(w.c.auctionBoard)

        // The result times out, and Space at the result.
        w = await world(size: viewport)
        await play(w)
        w.c.showChat(memberID: w.b.id, text: "안녕")
        await endGame(w, rows: [])
        await run(w, seconds: PlazaAuction.resultSeconds + 0.5)
        XCTAssertFalse(w.c.isAuctionTableOpen)
        try assertNothingLeft(w)
    }

    func testAClosedPlazasRunningAuctionCopyIsNotAdopted() async throws {
        let w = await world()
        await play(w)
        let running = try XCTUnwrap(w.b.engine.state)
        let v = await world()
        v.b.session.updatePlazaPosition(inPlaza: false, tile: nil, facing: nil, isWalking: false, isFlushed: false)
        v.b.session.updateGame(running, join: running.id, bell: nil)
        await settle()
        await run(v, seconds: 2)
        XCTAssertNil(v.c.gameState, "a copy held by a closed plaza is never taken")
        XCTAssertFalse(v.c.isAuctionTableOpen)
    }

    func testNothingOfTheTableRunsWhileHidden() async throws {
        let w = await world(size: viewport)
        let host = RecordingPanelHost()
        w.c.hud.host = host
        await play(w)
        w.c.setRendering(visible: false)
        _ = host.take()
        w.c.showChat(memberID: w.b.id, text: "안녕")
        await run(w, seconds: 7)
        XCTAssertTrue(host.take().filter { if case .show(.auctionTable, _, _) = $0 { true } else { false } }.isEmpty, "a covered table draws nothing")
        XCTAssertTrue(w.c.tableChat.bubbles.isEmpty, "the bubble ran out on the game step")
    }

    // MARK: - Text

    func testTheRevealLinesHaveNoParticleAfterANumber() async {
        let l = L(.ko)
        XCTAssertEqual(l.plazaAuctionTook(nickname: "유진", card: 15, pot: 13), "유진님이 15 내고 +13 가져갔어요")
        XCTAssertEqual(l.plazaAuctionTook(nickname: nil, card: 15, pot: 13), "내가 15 내고 +13 가져갔어요")
        for card in 1...15 { XCTAssertEqual(l.plazaAuctionTook(nickname: nil, card: card, pot: -2), "내가 \(card) 내고 -2 가져갔어요") }
        XCTAssertEqual(l.plazaAuctionCancelled(card: 12, names: ["지아", "민수"]), "12 꽝(지아, 민수)")
        XCTAssertEqual(l.plazaAuctionTimedOut(names: ["지아"]), "지아님 시간 초과 · 가장 작은 카드")
        XCTAssertEqual(l.plazaAuctionTimedOut(names: ["지아", "민수"]), "지아님, 민수님 시간 초과 · 가장 작은 카드")
        XCTAssertEqual(l.plazaAuctionTimedOut(names: []), "시간 초과 · 가장 작은 카드를 대신 냈어요")
        XCTAssertEqual(l.plazaAuctionWaiting(2), "냈어요 · 2명 기다리는 중")
        XCTAssertEqual(l.plazaAuctionWaiting(0), "냈어요")
        XCTAssertEqual(l.plazaAuctionResultLine(name: "유진", score: 14, taken: [13, 1]), "유진 14점 · +13 +1")
        XCTAssertEqual(l.plazaAuctionResultLeft(name: "하늘"), "하늘 나감")
        XCTAssertEqual(l.plazaAuctionRemoved(points: [3, -2, 7], cards: [("하늘", [2, 5, 9]), ("지아", [1, 4, 15])]), "빠진 점수 카드 +3 -2 +7 · 뺀 숫자 하늘 2 5 9 · 지아 1 4 15")
        XCTAssertEqual(l.plazaAuctionNobody([7]), "아무도 못 가져감 +7")
        XCTAssertEqual(l.plazaAuctionWinner(nickname: "유진"), "유진님이 이겼어요!")
        XCTAssertEqual(l.plazaAuctionWinner(nickname: nil), "내가 이겼어요!")
        XCTAssertEqual(l.plazaAuctionTie(names: ["유진", "지아"]), "공동 1등 유진 · 지아")
    }

    func testNoAuctionTextHasTheTrueMinus() async {
        let l = L(.ko)
        let all: [String] = [l.plazaAuctionWaiting(2), l.plazaAuctionTook(nickname: nil, card: 3, pot: -5), l.plazaAuctionCancelled(card: 3, names: ["가"]),
                             l.plazaAuctionAllCancelled, l.plazaAuctionNobodyTook, l.plazaAuctionTimedOut(names: []), l.plazaAuctionTimedOut(names: ["가"]),
                             l.plazaAuctionAwayNote, l.plazaAuctionResultLine(name: "가", score: -3, taken: [-5, 2]), l.plazaAuctionResultLeft(name: "가"),
                             l.plazaAuctionRemoved(points: [-5, 3], cards: [("가", [1])]), l.plazaAuctionNobody([-1, -2]), l.plazaAuctionWinner(nickname: nil),
                             l.plazaAuctionTie(names: ["가"]), l.plazaAuctionCloseHint, l.plazaAuctionPickGuide, l.plazaAuctionGameName,
                             l.plazaAuctionMyScore(-5), l.plazaAuctionCarried(sum: -4), l.plazaAuctionPotLabel([-5, 3]), l.plazaAuctionStatus(cardsLeft: 3)]
            + l.plazaGameRules(.auction)
        for s in all { XCTAssertFalse(s.contains("\u{2212}"), s) }
    }

    private func eventRows(_ event: String, size: CGSize, seats: Int, graphics: any PlazaGraphics) async -> [String] {
        let r = PlazaAuctionTablePanelTests.Rig(viewport: size, board: nil, pictures: true)
        var board = PlazaAuctionTablePanelTests.board(seats: seats, selected: 8)
        board.center = .playing(pot: [3], deckLeft: 8, event: event, line: L(.ko).plazaAuctionPickGuide, reveal: nil)
        r.model.board = board
        await PlazaChipTablePanelTests.settle()
        _ = r.panel.render(scale: 2, viewport: size, graphics: graphics)
        await PlazaChipTablePanelTests.settle()
        _ = r.panel.render(scale: 2, viewport: size, graphics: graphics)
        return r.panel.placed.items.filter { $0.kind == .event }.map(\.text)
    }

    /// The reveal's line uses the first form that fits the guide: the full one with names, else the cancelled groups without them. The longest real lines
    /// (seven-character names, two cancelled pairs or one group of three, two-digit cards and the widest pot) read whole in three rows at the smallest
    /// window with six seats, in real and 1.5x text; a roomy window keeps the names. Which form each case uses is checked against the full form's fit.
    func testTheLongestEventLinesFitThreeRowsAtTheSmallestWindow() async throws {
        let l = L(.ko)
        let name = PlazaAuctionBoard.lineName("가나다라마바사아자차카타")
        XCTAssertEqual(name, "가나다라마바…")
        let took = l.plazaAuctionTook(nickname: name, card: 15, pot: -15)
        let cases: [[(card: Int, names: [String])]] = [[(14, [name, name]), (13, [name, name])], [(14, [name, name, name])], [(14, [name, name])]]
        let small = CGSize(width: 600, height: 372)
        for (engine, graphics) in [("real", PlatformPlaza.graphics), ("1.5x", PlazaBerryTablePanelTests.EnlargedGraphics(factor: 1.5) as any PlazaGraphics)] {
            let text = PlazaTableText(graphics.text)
            let layout = PlazaAuctionTableLayout.make(viewport: small, seats: 6, scale: 2, text: graphics.text, corner: nil)
            for cancelled in cases {
                let event = PlazaAuctionBoard.eventLine(took: took, cancelled: cancelled) { layout.eventFits($0, text: text) }
                let full = ([took] + cancelled.map { l.plazaAuctionCancelled(card: $0.card, names: $0.names) }).joined(separator: " · ")
                XCTAssertEqual(event.contains("("), layout.eventFits(full, text: text), "\(engine): the names stay exactly when the full form fits: \(event)")
                let rows = await eventRows(event, size: small, seats: 6, graphics: graphics)
                XCTAssertLessThanOrEqual(rows.count, 3, "\(engine): three rows at most: \(event)")
                XCTAssertEqual(rows.joined(separator: " "), event, "\(engine): whole, no ellipsis: \(event)")
            }
        }
        // 1.5x needs the nameless form for the longest case, so the step-down is what keeps it whole.
        let big = PlazaTableText(PlazaBerryTablePanelTests.EnlargedGraphics(factor: 1.5).text)
        let bigLayout = PlazaAuctionTableLayout.make(viewport: small, seats: 6, scale: 2, text: PlazaBerryTablePanelTests.EnlargedGraphics(factor: 1.5).text, corner: nil)
        let longest = PlazaAuctionBoard.eventLine(took: took, cancelled: cases[0]) { bigLayout.eventFits($0, text: big) }
        XCTAssertEqual(longest, [took, l.plazaAuctionCancelledBare(card: 14), l.plazaAuctionCancelledBare(card: 13)].joined(separator: " · "))
    }

    func testARoomyWindowKeepsTheNamesInTheEventLine() async throws {
        let l = L(.ko)
        let name = PlazaAuctionBoard.lineName("가나다라마바사아자차카타")
        let took = l.plazaAuctionTook(nickname: name, card: 15, pot: -15)
        let text = PlatformPlaza.graphics.text
        let layout = PlazaAuctionTableLayout.make(viewport: CGSize(width: 960, height: 640), seats: 6, scale: 2, text: text, corner: nil)
        let event = PlazaAuctionBoard.eventLine(took: took, cancelled: [(14, [name, name])]) { layout.eventFits($0, text: PlazaTableText(text)) }
        XCTAssertEqual(event, [took, l.plazaAuctionCancelled(card: 14, names: [name, name])].joined(separator: " · "))
    }

    func testALevelEndGetsATieBanner() async throws {
        let l = L(.ko)
        let v = await world()
        await lock(v, meJoins: false)
        await run(v, seconds: PlazaGame.countdownSeconds + 0.3)
        await endGame(v, rows: [], playing: [0, 1])
        XCTAssertNil(v.c.gameState?.winner)
        XCTAssertEqual(v.c.banner, l.plazaAuctionTieBanner(names: ["가", "다"]))
        XCTAssertEqual(l.plazaAuctionTieBanner(names: ["유진", "지아"]), "🏆 숫자 경매 공동 1등: 유진 · 지아")
    }
}
