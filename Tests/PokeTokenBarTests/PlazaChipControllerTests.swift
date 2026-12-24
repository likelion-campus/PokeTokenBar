import XCTest
@testable import PokeTokenBar

private struct EmptyChipFetcher: PlazaSpriteFetching {
    func animated(speciesID: Int, shiny: Bool, form: PokemonForm?, back: Bool) async -> [(image: PlazaImage, delay: TimeInterval)] { [] }
    func still(speciesID: Int, shiny: Bool, form: PokemonForm?, back: Bool) async -> PlazaImage? { nil }
    func egg() async -> PlazaImage? { nil }
}

/// Counts the sprites a panel asks for (nothing is ever loaded: unit tests never reach the network).
@MainActor private final class CountingIcons: PlazaIconSource {
    private(set) var sprites: [Int: Int] = [:]
    func cachedIcon(speciesID: Int?) -> PlazaImage? { nil }
    func icon(speciesID: Int?) async -> PlazaImage? { nil }
    func sprite(speciesID: Int?, shiny: Bool, form: PokemonForm?) async -> PlazaImage? {
        if let id = speciesID { sprites[id, default: 0] += 1 }
        return PlazaImage(bitmap: PlazaBitmap(width: 2, height: 2, fill: PlazaRGBA(r: 200, g: 100, b: 50, a: 255)))   // arrives at once: no retry timer
    }
}

/// Chip pass at the plaza table: my plaza is a real controller, the teammates are bare sessions each driving its own engine and sending its own
/// choices, as their own plazas would. The host (the first teammate, seat 0) deals.
@MainActor
final class PlazaChipControllerTests: XCTestCase {
    private var hub: FakeTransportHub!
    private var dirs: [URL] = []
    private var code: TeamCode!
    private var now = Date(timeIntervalSince1970: 1_800_000_000)
    private var up: Double = 100
    private var viewport = CGSize(width: 960, height: 640)
    private var asked: [String] = []
    private var names: [Int] = []
    private var failing: Set<Int> = []
    private var icons = CountingIcons()
    private let mKey: UInt16 = 46, yKey: UInt16 = 16, nKey: UInt16 = 45, leftKey: UInt16 = 123, rightKey: UInt16 = 124, returnKey: UInt16 = 36, escKey: UInt16 = 53, spaceKey: UInt16 = 49
    private static let park: @MainActor (Duration) async -> Void = { _ in try? await Task.sleep(for: .seconds(3600)) }
    private static let pikachu = TeamMonSummary(speciesID: 25, isShiny: false, form: nil, speciesName: "Pikachu", gender: nil)

    override func setUp() async throws {
        hub = FakeTransportHub()
        var rng = SystemRandomNumberGenerator()
        code = TeamCode.generate(using: &rng)
        now = Date(timeIntervalSince1970: 1_800_000_000)
        up = 100
        asked = []
        names = []
        failing = []
        icons = CountingIcons()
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

        /// What a plaza does every step: hear, move, tell (with its choice).
        func step(_ now: Date) {
            let members = session.members.values
            for m in members where m.inPlaza { if let j = m.gameJoin { engine.heardPlaying(j) } }
            for m in members { engine.learn(m.game, from: m.memberID, now: now) }
            let id = engine.state?.id
            engine.tick(now: now, present: Set(members.filter(\.inPlaza).map(\.memberID)),
                        joins: Set(members.filter { $0.inPlaza && id != nil && $0.gameJoin == id }.map(\.memberID)),
                        connected: !members.isEmpty, heard: Set(session.members.keys),
                        choices: Dictionary(uniqueKeysWithValues: members.filter(\.inPlaza).compactMap { m in m.gameChoice.map { (m.memberID, $0) } }))
            tell()
        }

        func tell() { session.updateGame(engine.state, join: engine.joined, bell: nil, choice: engine.chipChoice) }
    }

    private func node(_ name: String, id: String) -> Node {
        let defaults = TestDefaults.make(suite: "plaza.chip.\(UUID())")
        defaults.set(id, forKey: "team.memberID")
        let settings = TeamSettings(defaults: defaults)
        settings.code = code
        settings.nickname = name
        settings.isEnabled = true
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PlazaChipControllerTests-\(UUID())")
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

    private func controller(_ me: Node, input: PlazaTypingChatInput, shell: any PlazaWindowShell, text: (any PlazaTextEngine)? = nil,
                            chipClock: PlazaAnimationClock = PlazaAnimationClock(interval: 1.0 / 30) { _, _ in {} },
                            reduceMotion: @escaping () -> Bool = { PlatformPlaza.reduceMotion() }) -> PlazaWindowController {
        let prefs = PlazaPreferences(defaults: TestDefaults.make(suite: "plaza.chip.prefs.\(UUID())"))
        prefs.saveLastTile(TilePoint(x: 10, y: 6))
        return PlazaWindowController(preferences: prefs, loader: PlazaCharacterLoader(fetcher: EmptyChipFetcher()),
                                     nickname: { "나" }, memberID: { me.settings.memberID },
                                     subject: { .init(speciesID: 25, isShiny: false) },
                                     myRosterEntry: { nil },
                                     throwItem: { [unowned self] name in asked.append(name); return nil }, session: me.session,
                                     clock: { [unowned self] in now }, uptime: { [unowned self] in up },
                                     renderCheckSleep: Self.park, focusTickSleep: Self.park,
                                     dittoLoopSleep: ParkedDitto.loopSleep, dittoSeed: { ParkedDitto.seed },
                                     shell: shell, chatInput: input, icons: icons,
                                     pokemonName: { [unowned self] dex in names.append(dex); return failing.contains(dex) ? nil : "이름\(dex)" },
                                     chipClock: chipClock, reduceMotion: reduceMotion,
                                     tableText: text)   // no beat ever fires: motion is not what these tests measure
    }

    private func settle() async { for _ in 0..<30 { await Task.yield() } }

    private func press(_ w: World, _ key: UInt16, repeating: Bool = false) {
        w.c.scene?.handleKeyDown(keyCode: key, characters: key == spaceKey ? " " : "ㅁ", isRepeat: repeating)
    }

    private func click(_ w: World, _ action: String) { w.c.hud.onAction?(.chipTable, PlazaPanelHit(action: action, index: nil)) }

    /// Me (id between the teammates', so I sit second) with the host and one more teammate, all standing in the plaza and hearing each other.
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
    /// Seed 348 starts seat 0 at every table size, as the tests below expect unless they pass their own seed.
    /// The host seats the players by id, as the tests below read them (the host is seat 0 and I sit second); the menu's game in
    /// `testThePlayedPathFromTheMenuToTheNextCard` keeps the draw.
    /// `hidden`: the host deals the hidden cards; the tests below are of the game without them unless they pass true.
    private func lock(_ w: World, seed: UInt64 = 348, meJoins: Bool = true, dJoins: Bool = true, hidden: Bool = false,
                      beforeLock: () async -> Void = {}) async {
        w.b.engine.makeSeed = { seed }
        w.b.engine.drawPlayers = { joiners, _ in joiners.sorted() }
        w.b.engine.dealsHiddenCards = hidden
        XCTAssertTrue(w.b.engine.open(.chip, now: now))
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
        XCTAssertNotNil(w.c.gameState?.chip, "test precondition: the game is locked")
    }

    /// Past the countdown: seat 0, the host, has the first turn.
    private func play(_ w: World, seed: UInt64 = 348, hidden: Bool = false) async {
        await lock(w, seed: seed, hidden: hidden)
        await run(w, seconds: PlazaGame.countdownSeconds + 0.3)
    }

    /// The host passes and the turn is mine, started on my clock.
    private func toMyTurn(_ w: World) async {
        XCTAssertEqual(w.b.engine.chooseChip(take: false, now: now), .sent, "test precondition: the host passes")
        w.b.tell()
        await until(w) { w.c.gameState?.chip?.turn == 1 }
        await run(w, seconds: 0.3)
    }

    /// The staged position every machine hears: the host's state edited, step + 1.
    private func stage(_ w: World, _ edit: (inout PlazaChipState) -> Void) async {
        var s = w.b.engine.state!
        edit(&s.chip!)
        s.chip!.step += 1
        w.b.engine.learn(s, now: now)
        w.b.tell()
        await run(w, seconds: 0.3)
    }

    /// The game ends at once, as the dealer would write it.
    private func endGame(_ w: World, takers: [Int], chips: [Int], playing: Set<Int> = [0, 1, 2]) async {
        var s = w.b.engine.state!
        s.chip!.takers = takers
        s.chip!.chips = chips
        s.chip!.pot = PlazaChip.startingChips(players: s.players.count) * s.players.count - chips.reduce(0, +)
        s.chip!.step += 1
        s = PlazaChip.ended(s, playing: playing, at: now.timeIntervalSince1970)
        w.b.engine.learn(s, now: now)
        w.b.tell()
        await run(w, seconds: 0.3)
    }

    /// The host's plaza closes: it is out of the room for everyone, and its machine stops stepping.
    private func closeHost(_ w: World) async {
        w.b.session.updatePlazaPosition(inPlaza: false, tile: nil, facing: nil, isWalking: false, isFlushed: false)
        await settle()
    }

    /// Time passes with only the third machine and mine stepping (the host's plaza is closed).
    private func runWithoutHost(_ w: World, seconds: Double) async {
        for _ in 0..<Int((seconds * 10).rounded()) {
            now += 0.1
            up += 0.1
            w.d.step(now)
            await settle()
            w.c.advanceGame()
            await settle()
        }
    }

    private func lastChoice(_ w: World) -> PlazaChipChoice? {
        for sent in w.me.transport.sent.reversed() {
            if case .presence(let p) = sent.message, let c = p.gameChoice { return c }
        }
        return nil
    }

    private func sentChats(_ w: World) -> [String] {
        w.me.transport.sent.compactMap { if case .chat(let c) = $0.message { c.text } else { nil } }
    }

    private var suppressedAll: (PlazaWindowController) -> Set<PlazaPanelID> { { Set($0.hud.panels.map(\.id)).subtracting([.chipTable]) } }

    private func panel(_ w: World) throws -> PlazaChipTablePanel { try XCTUnwrap(w.c.hud.panels.first { $0.id == .chipTable } as? PlazaChipTablePanel) }

    private func resultLines(_ w: World) -> [String]? {
        if case .result(let lines)? = w.c.chipBoard?.center { return lines }
        return nil
    }

    // MARK: - The gate

    func testAnInvitationOfAKindThisBuildDoesNotKnowIsNeverJoined() async {
        let w = await world()
        // A game a newer app opened: this build keeps the invitation but has no table for it.
        _ = w.b.engine.learn(PlazaGameState(id: "a@1", kind: "future", host: w.b.id, opensAt: now.timeIntervalSince1970), now: now)
        XCTAssertNotNil(w.b.engine.state, "test precondition: the invitation is kept")
        w.b.tell()
        await sync(w)
        XCTAssertEqual(w.c.gameCard?.lines, [L(.ko).plazaGameUpdateNote], "the card says to update")
        press(w, yKey)
        await settle()
        w.d.engine.answer(join: true, now: now)
        w.d.tell()
        await sync(w)
        now += PlazaGame.recruitSeconds
        await sync(w)
        await run(w, seconds: 4)
        XCTAssertNil(w.c.gameJoined, "this build does not know the kind: the yes is refused")
        XCTAssertFalse(w.c.isChipTableOpen)
        XCTAssertEqual(w.c.overlayContent, .none)
        XCTAssertTrue(w.c.hud.suppressed.isEmpty)
    }

    // MARK: - The selftest's fixture table

    /// `setChipBoardForTesting` opens the table like a game does: the game steps leave it alone, Left and Right reach it (the counter counts them
    /// past the field, with no engine behind), and clearing it closes the table and restores the HUD.
    func testAFixtureTableOpensSurvivesTenGameStepsAndClears() async {
        let w = await world()
        let seat = { (i: Int) in PlazaChipBoard.Seat(id: "f\(i)", name: "F\(i)", nameColor: PlazaColor(hex: 0xFF8A80), mon: Self.pikachu, chips: 6, cards: [12 + i],
                                                       score: 12 + i - 6, state: .playing) }
        let board = PlazaChipBoard(seats: (0..<3).map(seat), center: .playing(card: 21, pot: 3, deckLeft: 11, guide: "g", event: nil), turn: 0, bar: nil,
                                   mine: PlazaChipBoard.Mine(canPass: true, pot: 3, scoreIfTaken: 20), chatOpen: false, note: nil, step: 0, last: nil)
        w.c.setChipBoardForTesting(board)
        XCTAssertTrue(w.c.isChipTableOpen)
        XCTAssertEqual(w.c.hud.suppressed, suppressedAll(w.c))
        await run(w, ticks: 10)
        XCTAssertTrue(w.c.isChipTableOpen, "ten game steps leave the fixture open")
        XCTAssertEqual(w.c.chipBoard, board, "and as it was")
        press(w, rightKey)
        press(w, leftKey)
        XCTAssertEqual(w.c.chipTableKeyCount, 2, "Right and Left reached the table")
        XCTAssertNil(lastChoice(w), "with no game behind it nothing was sent")
        press(w, yKey)
        press(w, nKey)
        XCTAssertEqual(w.c.chipTableKeyCount, 2, "Y and N are not the table's keys")
        press(w, returnKey)
        press(w, rightKey)
        XCTAssertEqual(w.c.chipTableKeyCount, 2, "the open field keeps the arrows (its caret)")
        w.input.close()
        press(w, rightKey)
        XCTAssertEqual(w.c.chipTableKeyCount, 3, "and the table has them back at once when it closes")
        w.c.setChipBoardForTesting(nil)
        XCTAssertFalse(w.c.isChipTableOpen)
        XCTAssertNil(w.c.chipBoard)
        XCTAssertTrue(w.c.hud.suppressed.isEmpty, "the HUD is back")
        await run(w, ticks: 3)
        XCTAssertFalse(w.c.isChipTableOpen, "and the game step does not reopen it")
    }

    /// The chip table's take and pass motion runs on the controller's chip clock, and the number auction's panel (built after the chip panel in the
    /// same HUD) must not take that clock's beats: it did once (it was handed `chipClock` and its init overwrote `onTick`), so a take hung mid-air
    /// and the buttons ignored clicks. Every other controller test passes a clock that never fires, so this drives the beats by hand through the
    /// controller's real wiring.
    func testAChipTakeStillAnimatesAndEndsWithTheAuctionPanelInTheSameHUD() async throws {
        let clock = PlazaAnimationClock(interval: 1.0 / 30) { _, _ in {} }
        let me = node("나", id: "m-me")
        let c = controller(me, input: PlazaTypingChatInput(), shell: PlazaHeadlessShell(), chipClock: clock, reduceMotion: { false })
        c.prepareScene()
        let host = RecordingPanelHost()   // the HUD holds its host weakly; a beat nobody drew ends the clock, so the host draws between beats
        c.hud.host = host
        c.hud.setViewport(CGSize(width: 960, height: 640), scale: 2)
        let panel = try XCTUnwrap(c.hud.panels.first { $0.id == .chipTable } as? PlazaChipTablePanel)
        _ = try XCTUnwrap(c.hud.panels.first { $0.id == .auctionTable }, "the auction panel is in the same HUD")
        let seat = { (i: Int, cards: [Int]) in PlazaChipBoard.Seat(id: "f\(i)", name: "F\(i)", nameColor: PlazaColor(hex: 0xFF8A80), mon: Self.pikachu, chips: 6,
                                                                 cards: cards, score: 12, state: .playing) }
        let board = { (step: Int, hand: [Int], last: PlazaChipBoard.Last?) in
            PlazaChipBoard(seats: [seat(0, []), seat(1, hand), seat(2, [])], center: .playing(card: 22, pot: 0, deckLeft: 11, guide: "g", event: nil), turn: 0, bar: nil,
                           mine: nil, chatOpen: false, note: nil, step: step, last: last)
        }
        c.setChipBoardForTesting(board(4, [], nil))
        await settle()
        c.setChipBoardForTesting(board(5, [21], PlazaChipBoard.Last(seat: 1, take: true, chips: 3, step: 5)))
        await settle()
        XCTAssertTrue(panel.isAnimating, "a take starts the chip clock")
        XCTAssertEqual(panel.hit(CGPoint(x: 480, y: 320)), PlazaPanelHit(action: "table", index: nil), "and the table ignores clicks while the card flies")
        let steps = Int((PlazaChip.restSeconds / clock.interval).rounded(.up))
        for _ in 0..<3 { clock.driveForTesting(); await settle() }
        XCTAssertTrue(panel.isAnimating, "the third beat does not end the motion (the auction panel would have stopped the clock)")
        for _ in 3..<steps { clock.driveForTesting(); await settle() }
        withExtendedLifetime(host) {}
        XCTAssertFalse(panel.isAnimating, "the take ends after restSeconds of beats")
    }

    // MARK: - The whole path

    /// The real path with no testing hook: M, down three times, Space opens the game; two teammates join with Y; the lobby locks and counts down; my
    /// table opens; from the seat the seed drew, the others pass until my turn, I (the host and dealer, in the seat the draw gave me) pass with Left, and the next player's table shows the chips on the card; that player takes it and the next
    /// card is dealt to the taker.
    func testThePlayedPathFromTheMenuToTheNextCard() async throws {
        let w = await world()
        press(w, mKey)
        for _ in 0..<3 { press(w, 125) }   // down
        press(w, spaceKey)
        await settle()
        XCTAssertEqual(w.c.gameState?.kind, PlazaGameKind.chip.rawValue, "the menu opened chip pass")
        await sync(w)
        XCTAssertEqual(w.b.engine.state?.kind, PlazaGameKind.chip.rawValue, "a teammate's engine knows the invitation")
        for teammate in [w.b, w.d] {
            teammate.engine.answer(join: true, now: now)   // Y on their card
            XCTAssertNotNil(teammate.engine.joined, "the invitation is joinable")
            teammate.tell()
        }
        await sync(w)
        now += PlazaGame.recruitSeconds
        up += PlazaGame.recruitSeconds
        await sync(w)
        XCTAssertEqual(w.c.gameState?.players.count, 3, "the lobby locked with everyone in")
        XCTAssertNotNil(w.c.gameState?.chip, "and dealt")
        await run(w, seconds: PlazaGame.countdownSeconds + 0.3)
        XCTAssertTrue(w.c.isChipTableOpen, "my table is open")
        // The menu's game draws its own seed and seats, so the test follows what was drawn: the seats before mine pass through their own
        // engines, then I pass with Left, and the seat after mine takes.
        let seed = try XCTUnwrap(w.c.gameState?.seed)
        let players = try XCTUnwrap(w.c.gameState?.players)
        XCTAssertEqual(players, PlazaGame.drawn([w.me.id, w.b.id, w.d.id], seed: seed), "the seats are the host's draw")
        let mySeat = try XCTUnwrap(players.firstIndex(of: w.me.id)), takerSeat = (mySeat + 1) % 3
        let nodes = [w.b.id: w.b, w.d.id: w.d]
        let taker = try XCTUnwrap(nodes[players[takerSeat]])
        var turn = try XCTUnwrap(w.c.gameState?.chip?.turn)
        XCTAssertEqual(turn, PlazaChip.firstSeat(seed: seed, players: 3), "the seat drawn from the seed begins")
        var pot = 0, theirPasses = 0
        while turn != mySeat {
            let teammate = try XCTUnwrap(nodes[players[turn]])
            await sync(w)
            await run(w, seconds: 0.5)
            XCTAssertEqual(teammate.engine.chooseChip(take: false, now: now), .sent, "seat \(turn) passes")
            teammate.tell()
            let next = (turn + 1) % 3
            let moved = await until(w) { w.c.gameState?.chip?.turn == next }
            XCTAssertTrue(moved, "seat \(turn)'s pass moved the turn on")
            if turn == takerSeat { theirPasses += 1 }
            turn = next
            pot += 1
        }
        await run(w, seconds: 0.5)
        press(w, leftKey)
        let passed = await until(w) { w.c.gameState?.chip?.turn == takerSeat }
        XCTAssertTrue(passed, "my Left passed the turn on")
        pot += 1
        XCTAssertEqual(w.c.gameState?.chip?.pot, pot, "every pass left a chip on the card")
        // The next player's own engine shows the chips on the card.
        let look: (String) -> (name: String, color: PlazaColor, mon: TeamMonSummary) = { ($0, .white, Self.pikachu) }
        await sync(w)
        await run(w, seconds: 0.5)
        guard case .playing(let card, let shown, _, _, _)? = PlazaChipBoard.make(engine: taker.engine, now: now, chatOpen: false, seat: look)?.center else {
            return XCTFail("the next player's table is not playing")
        }
        XCTAssertEqual(shown, pot, "their table shows the chips on the card")
        XCTAssertEqual(taker.engine.chooseChip(take: true, now: now), .sent)
        taker.tell()
        let took = await until(w) { w.c.gameState?.chip?.takers == [takerSeat] }
        XCTAssertTrue(took, "their take reached the dealer")
        XCTAssertEqual(w.c.gameState?.chip?.chips[takerSeat], PlazaChip.startingChips(players: 3) - theirPasses + pot, "they hold the card's chips")
        XCTAssertEqual(w.c.chipBoard?.seats.first { $0.id == players[takerSeat] }?.cards, [card], "my table shows the card in their hand")
        await run(w, seconds: 2)
        XCTAssertEqual(w.c.gameState?.chip?.turn, takerSeat, "the taker plays first on the next card")
        XCTAssertEqual(w.c.gameState?.chip?.pot, 0)
        guard case .playing(let next, _, _, _, _)? = w.c.chipBoard?.center else { return XCTFail("the next card is not on my table") }
        XCTAssertNotEqual(next, card, "the next card is on the table")
    }

    // MARK: - Opening

    func testTheTableOpensForPlayersAndHidesEveryPanelButTheLog() async {
        let w = await world()
        await lock(w)
        XCTAssertTrue(w.c.isChipTableOpen)
        XCTAssertEqual(w.c.overlayContent, .chipTable)
        XCTAssertEqual(w.c.hud.suppressed, suppressedAll(w.c))
        XCTAssertNotNil(w.c.chipBoard)
        guard case .countdown? = w.c.chipBoard?.center else { return XCTFail("the countdown shows first") }
        XCTAssertNil(w.c.chipBoard?.mine)
        XCTAssertNil(w.c.chipBoard?.bar)
        press(w, returnKey)
        XCTAssertEqual(w.c.hud.suppressed, suppressedAll(w.c).subtracting([.chatLog]), "open field: the table and the log")
        XCTAssertEqual(w.c.chipBoard?.chatOpen, true, "the board follows the field between steps")
        XCTAssertEqual(w.c.chipBoard?.chatOpen, w.c.tableChat.fieldOpen)
        w.input.close()
        XCTAssertEqual(w.c.chipBoard?.chatOpen, false)
        XCTAssertEqual(w.c.hud.suppressed, suppressedAll(w.c))
    }

    func testANonPlayerSeesNothingOfTheTableAndNoBombText() async {
        let w = await world()
        await lock(w, meJoins: false)
        XCTAssertEqual(w.c.gameState?.players.contains(w.me.id), false, "test precondition: I did not join")
        await run(w, seconds: PlazaGame.countdownSeconds + 0.5)
        XCTAssertFalse(w.c.isChipTableOpen)
        XCTAssertEqual(w.c.overlayContent, .none)
        XCTAssertTrue(w.c.hud.suppressed.isEmpty)
        XCTAssertNil(w.c.chipBoard)
        XCTAssertNil(w.c.gameCard, "no countdown card")
        XCTAssertNil(w.c.gameTitle, "no countdown number")
        XCTAssertEqual(w.c.gameStatus, L(.ko).plazaChipStatus(cardsLeft: 30), "the watcher's roster line, never the bomb's")
        XCTAssertNil(w.c.gameView.hint)
        XCTAssertNil(w.c.gameView.holder)
    }

    func testACopyWithoutThePayloadNeverOpensTheTable() async throws {
        let w = await world()
        w.b.engine.makeSeed = { 7 }
        XCTAssertTrue(w.b.engine.open(.chip, now: now))
        await sync(w)
        press(w, yKey)
        await sync(w)
        var s = try XCTUnwrap(w.b.engine.state)
        XCTAssertEqual(w.c.gameJoined, s.id, "test precondition: I said yes")
        // The lock arrives from an old app's relay: a started chip game, I am in its list, and there is no payload.
        s.players = [w.b.id, w.me.id].sorted()
        s.startsAt = s.opensAt + PlazaGame.recruitSeconds
        s.seed = 7
        s.chip = nil
        now = Date(timeIntervalSince1970: s.startsAt! + 1)
        w.b.session.updateGame(s, join: s.id, bell: nil)
        await settle()
        for _ in 0..<5 { w.c.advanceGame(); await settle() }
        XCTAssertEqual(w.c.gameState?.startsAt, s.startsAt, "test precondition: the started copy is the one I hold")
        XCTAssertNil(w.c.gameState?.chip)
        XCTAssertEqual(w.c.gameJoined, s.id)
        XCTAssertFalse(w.c.isChipTableOpen)
        XCTAssertNil(w.c.chipBoard)
        XCTAssertNil(w.c.gameTitle, "no bomb countdown either")
        XCTAssertNil(w.c.gameCard)
    }

    func testTheTableTakesOverAnOverlayOrPhotoModeButKeepsAnOpenLine() async {
        let shell = RecordingPlazaShell()
        var w = await world(shell: shell)
        await lock(w) {
            press(w, returnKey)
            XCTAssertTrue(w.input.isOpen, "test precondition")
            w.input.type("안녕")
            _ = shell.take()
        }
        XCTAssertTrue(w.c.isChipTableOpen)
        XCTAssertTrue(w.input.isOpen, "the chat field stays open")
        XCTAssertEqual(w.input.text, "안녕")
        XCTAssertEqual(sentChats(w), [], "unsent")
        XCTAssertFalse(shell.calls.contains(.focusScene), "opening the table does not take focus from the field")
        w.input.close()

        w = await world()
        await lock(w) {
            press(w, mKey)
            if case .gameMenu = w.c.overlayContent {} else { XCTFail("test precondition: M opened the game menu") }
        }
        XCTAssertEqual(w.c.overlayContent, .chipTable, "replaced")

        w = await world()
        await lock(w) {
            w.scene.enterPhotoMode()
            XCTAssertTrue(w.c.isPhotoMode, "test precondition")
        }
        XCTAssertTrue(w.c.isChipTableOpen)
        XCTAssertFalse(w.c.isPhotoMode, "photo mode is left")
    }

    // MARK: - Keys

    func testRightTakesAndLeftPassesOnMyTurnOnly() async throws {
        let w = await world()
        await play(w)
        press(w, rightKey)
        press(w, leftKey)
        XCTAssertNil(lastChoice(w), "the host's turn: my keys send nothing")
        await toMyTurn(w)
        let mine = try XCTUnwrap(w.c.chipBoard?.mine)
        XCTAssertTrue(mine.canPass)
        press(w, rightKey)
        let first = try XCTUnwrap(lastChoice(w))
        XCTAssertTrue(first.take)
        XCTAssertEqual(first.serial, 1)
        for _ in 0..<5 { press(w, rightKey, repeating: true) }
        press(w, leftKey)
        XCTAssertEqual(lastChoice(w)?.serial, 1, "a held key repeats nothing, and a second press for the same step is the same press")
        XCTAssertEqual(w.c.chipTableKeyCount, 4, "Right and Left before my turn and again in it all reached the table")

        // The taker plays first on the next card, after a rest: a stale press must not act on it (Review Focus 1).
        let took = await until(w) { w.c.gameState?.chip?.takers.count == 1 }
        XCTAssertTrue(took)
        XCTAssertNil(w.c.chipBoard?.mine, "the rest: my buttons are not on yet")
        XCTAssertNil(w.c.chipBoard?.bar, "and no bar")
        press(w, rightKey)
        click(w, "take")
        XCTAssertEqual(lastChoice(w)?.serial, 1, "a second Right and a click on take within the rest send no choice")
        await run(w, seconds: 0.5)
        XCTAssertNil(w.c.chipBoard?.mine, "still resting")
        press(w, rightKey)
        XCTAssertEqual(lastChoice(w)?.serial, 1)
        await run(w, seconds: 0.5)
        XCTAssertNotNil(w.c.chipBoard?.mine, "my turn has started on my own clock")
        press(w, leftKey)
        XCTAssertEqual(lastChoice(w)?.serial, 2, "after the rest the keys act")
        XCTAssertEqual(lastChoice(w)?.take, false)
    }

    /// The table's keys are the arrows, which are not letters: nothing typed chooses, whether the field is open or not (in the Korean input
    /// source the Y and N keys type "ㅛ" and "ㅜ"), and the arrows act at once when the field closes.
    func testTypingAtTheTableNeverChooses() async throws {
        let shell = RecordingPlazaShell()
        let w = await world(shell: shell)
        await play(w)
        await toMyTurn(w)
        press(w, yKey)
        press(w, nKey)
        XCTAssertNil(lastChoice(w), "a letter typed with the field closed is no choice")
        XCTAssertEqual(w.c.chipTableKeyCount, 0)
        press(w, returnKey)
        XCTAssertTrue(w.input.isOpen)
        press(w, rightKey)
        press(w, leftKey)
        XCTAssertNil(lastChoice(w), "with the field open the arrows are the field's (its caret)")
        XCTAssertEqual(w.c.chipTableKeyCount, 0)
        _ = shell.take()
        w.input.close()   // Esc in the field closes only the field
        XCTAssertEqual(w.c.overlayContent, .chipTable)
        XCTAssertTrue(shell.calls.contains(.focusScene))
        press(w, leftKey)
        XCTAssertEqual(lastChoice(w)?.take, false, "the field closed: Left passes at once")
        XCTAssertEqual(w.c.chipTableKeyCount, 1)
    }

    func testAClickOnTheButtonsActsWhileTheFieldIsOpen() async throws {
        let w = await world()
        await play(w)
        await toMyTurn(w)
        press(w, returnKey)
        XCTAssertTrue(w.input.isOpen)
        click(w, "take")
        XCTAssertEqual(lastChoice(w)?.take, true, "a click on take works while I type")
        XCTAssertTrue(w.input.isOpen, "and does not touch the field")
    }

    func testSpaceDoesNothingDuringPlay() async {
        let w = await world()
        await play(w)
        await toMyTurn(w)
        press(w, spaceKey)
        press(w, escKey)
        XCTAssertTrue(w.c.isChipTableOpen)
        XCTAssertNil(lastChoice(w))
        XCTAssertEqual(w.c.chipTableKeyCount, 0)
    }

    func testAClickOnTheButtonsActsLikeTheKeys() async throws {
        let w = await world()
        await lock(w, dJoins: false)
        await run(w, seconds: PlazaGame.countdownSeconds + 0.3)
        await toMyTurn(w)
        w.c.showChat(memberID: w.d.id, text: "구경 중")   // d only watches: no seat, no bubble
        XCTAssertEqual(w.c.tableChat.missed, 1, "test precondition: one line showed no bubble")
        click(w, "chat")
        XCTAssertTrue(w.input.isOpen, "the badge click opens the field")
        XCTAssertEqual(w.c.tableChat.missed, 0, "and resets the count")
        w.input.close()
        click(w, "pass")
        XCTAssertEqual(lastChoice(w)?.take, false)
        XCTAssertEqual(lastChoice(w)?.serial, 1)
        await until(w) { w.c.gameState?.chip?.turn == 0 }
        XCTAssertEqual(w.c.gameState?.chip?.chips[1], 10, "the pass cost a chip")
    }

    func testMyButtonsGoWhileMyChoiceWaitsForTheDealer() async throws {
        let w = await world()
        await play(w)
        await toMyTurn(w)
        XCTAssertNotNil(w.c.chipBoard?.mine, "test precondition")
        press(w, rightKey)
        XCTAssertNil(w.c.chipBoard?.mine, "my choice for this step is out: no button to press twice")
        click(w, "pass")
        XCTAssertEqual(lastChoice(w)?.take, true, "the other button did nothing")
        XCTAssertEqual(lastChoice(w)?.serial, 1)
        await until(w) { w.c.gameState?.chip?.takers.count == 1 }
        XCTAssertNil(w.c.chipBoard?.mine, "the rest")
        await run(w, seconds: 1)
        XCTAssertNotNil(w.c.chipBoard?.mine, "the next card: my buttons are back")
    }

    func testAtZeroChipsPassIsOffAndTheLineSaysWhy() async throws {
        let w = await world()
        await play(w)
        await stage(w) { $0.chips = [16, 0, 17]; $0.pot = 0; $0.turn = 1 }
        let mine = try XCTUnwrap(w.c.chipBoard?.mine)
        XCTAssertFalse(mine.canPass)
        XCTAssertEqual(w.c.chipBoard?.note, L(.ko).plazaChipNoChipsNote)
        XCTAssertNil(w.c.chipBoard?.bar, "no countdown for a no-chips turn")
        press(w, leftKey)
        XCTAssertNil(lastChoice(w), "Left sends nothing")
        await run(w, seconds: 2)
        XCTAssertEqual(w.c.gameState?.chip?.last?.cause, .noChips)
        guard case .playing(_, _, _, _, let event)? = w.c.chipBoard?.center else { return XCTFail("playing") }
        XCTAssertEqual(event, L(.ko).plazaChipNoChipsTook(nickname: nil))
    }

    func testAwayShowsOnTheSeatAndAKeyBringsMeBack() async throws {
        let w = await world()
        await play(w)
        await stage(w) { $0.timeouts = [0, 2, 0]; $0.turn = 0 }
        XCTAssertEqual(w.c.chipBoard?.seats.first?.state, .away, "I am index 0")
        XCTAssertEqual(w.c.chipBoard?.note, L(.ko).plazaChipAwayNote)
        XCTAssertNil(w.c.chipBoard?.mine)
        press(w, rightKey)
        XCTAssertEqual(lastChoice(w)?.serial, 1, "a key returns me")
        await run(w, seconds: 0.6)
        XCTAssertEqual(w.c.gameState?.chip?.timeouts[1], 0)
        XCTAssertEqual(w.c.chipBoard?.seats.first?.state, .playing)
        XCTAssertNotEqual(w.c.chipBoard?.note, L(.ko).plazaChipAwayNote)
        // Away again, in a later step: the key still counts (a key that lost the step race is not stuck).
        await stage(w) { $0.timeouts = [0, 2, 0]; $0.turn = 0 }
        XCTAssertEqual(w.c.chipBoard?.seats.first?.state, .away)
        press(w, leftKey)
        XCTAssertEqual(lastChoice(w)?.serial, 2)
    }

    // MARK: - The bar and the board

    func testTheBarCountsFromWhenIKnewTheStepAndRendersOncePerSecond() async throws {
        let w = await world(size: viewport)
        let host = RecordingPanelHost()
        w.c.hud.host = host
        await play(w)
        await toMyTurn(w)
        XCTAssertEqual(w.c.chipBoard?.bar, PlazaTableBar(lit: 15, low: false), "15 lit at first sight")
        await run(w, seconds: 0.1)
        _ = host.take()
        _ = host.take()
        await run(w, seconds: 3)
        let renders = host.take().filter { if case .show(.chipTable, _, _) = $0 { true } else { false } }
        XCTAssertEqual(renders.count, 3, "one render per second: \(renders.count)")
        w.c.setRendering(visible: false)
        _ = host.take()
        await run(w, seconds: 3)
        XCTAssertTrue(host.take().filter { if case .show(.chipTable, _, _) = $0 { true } else { false } }.isEmpty, "hidden: none")
        w.c.setRendering(visible: true)
        await endGame(w, takers: [], chips: [11, 11, 11])
        XCTAssertNil(w.c.chipBoard?.bar, "ended: no bar")
    }

    func testStepsWithAnUnchangedGameRenderNothing() async throws {
        let w = await world(size: viewport)
        let host = RecordingPanelHost()
        w.c.hud.host = host
        await play(w)
        await toMyTurn(w)
        // Just after a bar change, so the next 0.5 s holds none: fifteen seconds are on the clock and only the bar moves.
        await run(w, seconds: 0.7)
        _ = host.take()
        let board = w.c.chipBoard
        for _ in 0..<2 { await run(w, ticks: 1) }
        XCTAssertEqual(w.c.chipBoard, board, "test precondition: nothing the board shows changed")
        XCTAssertTrue(host.take().filter { if case .show(.chipTable, _, _) = $0 { true } else { false } }.isEmpty, "steps with an equal board render nothing")
    }

    func testTheBoardSeatsMeAtTheBottomThenClockwise() async {
        let w = await world()
        await play(w)
        XCTAssertEqual(w.c.gameState?.players, ["a-host", "m-me", "z-last"], "test precondition: I sit between")
        XCTAssertEqual(w.c.chipBoard?.seats.map(\.id), ["m-me", "z-last", "a-host"])
        XCTAssertEqual(w.c.chipBoard?.seats.first?.name, "나")
        XCTAssertEqual(w.c.chipBoard?.turn, 2, "the host's turn: index 2 from me")
    }

    func testTheEventLinesHaveNoObjectParticle() async {
        let l = L(.ko)
        XCTAssertEqual(l.plazaChipTook(nickname: "하늘", card: 21, chips: 3), "하늘님이 21 가져갔어요 · 칩 +3")
        for card in 20...30 { XCTAssertEqual(l.plazaChipTook(nickname: nil, card: card, chips: 1), "내가 \(card) 가져갔어요 · 칩 +1") }
        XCTAssertEqual(l.plazaChipTimedOut(nickname: "하늘"), "하늘님 시간 초과 · 대신 넘겼어요")
        XCTAssertEqual(l.plazaChipTimedOut(nickname: nil), "시간이 지나 대신 넘겼어요")
    }

    /// The result's rows are drawn in the body font where they fit, and Galmuri14 has no U+2212: a minus there is the ASCII one. The small font's
    /// buttons keep the real minus sign.
    func testNoChipTextDrawnInTheBodyFontHasTheTrueMinus() async {
        let l = L(.ko)
        XCTAssertEqual(l.plazaChipResultLine(name: "철수", cards: 12, chips: 3, score: 9), "철수 카드 12 - 칩 3 = 9점")
        for s in [l.plazaChipResultLine(name: "철수", cards: 12, chips: 3, score: 9), l.plazaChipMyScore(now: 33, ifTaken: 51), l.plazaChipTie(names: ["가", "나"])] + l.plazaGameRules(.chip) + [l.plazaChipNoChipsNote, l.plazaChipAwayNote, l.plazaChipCountdownNote, l.plazaChipCloseHint] as [String] {
            XCTAssertFalse(s.contains("\u{2212}"), s)
        }
    }

    func testALongNicknameInTheEventKeepsTheNumbers() async throws {
        let long = "가나다라마바사아자차카타"
        let w = await world(hostName: long, size: CGSize(width: 600, height: 372))
        await play(w)
        XCTAssertEqual(w.b.engine.chooseChip(take: true, now: now), .sent)
        w.b.tell()
        await until(w) { w.c.gameState?.chip?.takers.count == 1 }
        await run(w, seconds: 0.2)
        let card = try XCTUnwrap(PlazaChip.card({ var s = w.c.gameState!; s.chip!.takers = []; return s }()))
        guard case .playing(_, _, _, let guide, let event?)? = w.c.chipBoard?.center else { return XCTFail("playing, with an event") }
        XCTAssertTrue(event.contains("\(card)"), event)
        XCTAssertTrue(event.contains("칩 +0"), event)
        XCTAssertFalse(event.contains(long))
        XCTAssertTrue(event.contains("가나다라마바…"), event)
        XCTAssertEqual(guide, L(.ko).plazaChipTurnOf(nickname: "가나다라마바…"), "my seat is first again, so the guide is the host's or mine")
        XCTAssertEqual(w.c.chipBoard?.seats.last?.name, long, "the seat's own label is not shortened")
    }

    // MARK: - Chat

    func testASeatedLineIsABubbleAndOtherLinesStayInTheLog() async {
        let w = await world()
        await lock(w, dJoins: false)
        XCTAssertFalse((w.c.chipBoard?.seats.map(\.id) ?? []).contains(w.d.id), "test precondition: d only watches")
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

    func testALoudLineDuringTheTableShowsNoBanner() async throws {
        let w = await world()
        await lock(w)
        let before = w.c.banner
        w.c.showChat(memberID: w.b.id, text: "모두 회의실로", isLoud: true)
        w.c.showMegaphoneBanner("모두 회의실로")
        XCTAssertEqual(w.c.banner, before)
        XCTAssertEqual(w.c.chatLogLines.last?.isLoud, true)
        XCTAssertEqual(w.c.tableChat.bubbles[w.b.id]?.text, "모두 회의실로")
    }

    func testMyLineIsMyBubbleAndTheLineSurvivesTheTableAndTheResult() async throws {
        let shell = RecordingPlazaShell()
        let w = await world(shell: shell)
        await lock(w) {
            press(w, returnKey)
            w.input.type("안녕")
            _ = shell.take()
        }
        XCTAssertTrue(w.c.isChipTableOpen)
        await run(w, seconds: 4)
        XCTAssertEqual(w.input.text, "안녕")
        await endGame(w, takers: [], chips: [11, 11, 11])
        await run(w, seconds: PlazaChip.resultSeconds + 0.5)
        XCTAssertFalse(w.c.isChipTableOpen, "the result's end closed the table")
        XCTAssertTrue(w.input.isOpen)
        XCTAssertEqual(w.input.text, "안녕")
        XCTAssertFalse(shell.calls.contains(.focusScene), "neither the opening nor the closing took focus from the open field")
        w.input.close()
        XCTAssertEqual(w.c.overlayContent, .none)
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

            // The expectation, from the same heights built apart: the layout's own rule for each count.
            let text = injected ?? PlatformPlaza.graphics.text
            let layout = PlazaChipTableLayout.make(viewport: size, seats: 3, scale: 2, text: text, corner: nil)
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
            XCTAssertEqual(w.c.tableChat.barHeight, barHeight)
            if expected == 0 {
                XCTAssertEqual(w.c.tableChat.logHeight, 0)
                XCTAssertTrue(w.c.hud.suppressed.contains(.chatLog), "no line: only the bar")
            } else {
                XCTAssertGreaterThan(w.c.tableChat.logHeight, 0)
                XCTAssertFalse(w.c.hud.suppressed.contains(.chatLog))
            }
            // My block and my hand are apart from the log and the bar, and the middle is not covered.
            let corner = PlazaTableChat.corner(viewport: size, barHeight: barHeight, fieldOpen: true, logHeight: w.c.tableChat.logHeight)
            let real = PlazaChipTableLayout.make(viewport: size, seats: 3, scale: 2, text: text, corner: corner)
            XCTAssertTrue(real.isClear(in: size, limits: [.barKeepsMine, .cornerCentre]), "\(size)")
            if let corner { XCTAssertTrue(real.cornerClearsCentre(corner), "\(size)") }
        }
        return chosen
    }

    /// With the platform's own text engine (Mac and Windows measure differently): the controller agrees with the layout's rule, and the smallest window is tighter than the biggest.
    func testTheLogShowsAsManyLinesAsTheMiddleAllows() async throws {
        let chosen = try await typingLogLines(engine: nil)
        XCTAssertLessThan(chosen[600] ?? 3, 3, "at 600 × 372 the log cannot show all three lines (wider text only makes it fewer)")
        XCTAssertLessThanOrEqual(chosen[600] ?? 0, chosen[960] ?? 0)
    }

    /// With the fixed-metrics engine the counts are the same on every platform.
    func testTheLogLinesWithFixedMetrics() async throws {
        let chosen = try await typingLogLines(engine: PlazaStubTextEngine())
        XCTAssertEqual(chosen[600], 2)
        XCTAssertEqual(chosen[760], 3)
        XCTAssertEqual(chosen[960], 3)
    }

    /// The typing log's lines, its height, its suppression and what is drawn must agree, whatever changed the count.
    private func assertTypingLogAgrees(_ w: World, _ host: RecordingPanelHost, _ note: String, file: StaticString = #filePath, line: UInt = #line) {
        let lines = w.c.chatLogVisibleCount
        XCTAssertEqual(w.c.hud.suppressed.contains(.chatLog), lines == 0, "\(note): suppression follows the count (\(lines))", file: file, line: line)
        XCTAssertEqual(w.c.tableChat.logHeight > 0, lines > 0, "\(note): the room kept for the log follows the count", file: file, line: line)
        XCTAssertEqual(host.drawings[.chatLog] != nil, lines > 0, "\(note): the log is drawn exactly when it has lines", file: file, line: line)
    }

    func testTheTypingLogFollowsTheWindowAndTheBarWhileTheFieldIsOpen() async throws {
        let big = CGSize(width: 960, height: 640), small = CGSize(width: 600, height: 372)
        let w = await world(size: big, text: PlazaStubTextEngine())   // fixed metrics: the same counts on every platform
        let host = RecordingPanelHost()
        w.c.hud.host = host
        let chatPanel = try XCTUnwrap(w.c.hud.panels.first { $0.id == .chatLog } as? PlazaChatLogPanel)
        await lock(w)
        await run(w, seconds: 0.3)
        for text in ["첫 줄이에요 꽤 길게 쓴 한마디", "둘째 줄", "셋째 줄도 조금 길어서 두 줄이 될 수도 있어요", "넷째 줄"] { w.c.showChat(memberID: w.b.id, text: text) }
        chatPanel.inputHeight = 36
        press(w, returnKey)
        await run(w, seconds: 0.3)
        let atBig = w.c.chatLogVisibleCount
        XCTAssertEqual(atBig, 3, "test precondition")
        assertTypingLogAgrees(w, host, "960 x 640")

        w.c.hud.setViewport(small, scale: 2)
        await run(w, seconds: 0.3)
        let atSmall = w.c.chatLogVisibleCount
        XCTAssertLessThan(atSmall, 3)
        assertTypingLogAgrees(w, host, "600 x 372")

        chatPanel.inputHeight = 200   // the emoji grid unfolded: no room for any line
        await run(w, seconds: 0.3)
        XCTAssertEqual(w.c.chatLogVisibleCount, 0, "a tall bar leaves no line")
        assertTypingLogAgrees(w, host, "tall bar")

        chatPanel.inputHeight = 36
        await run(w, seconds: 0.3)
        XCTAssertEqual(w.c.chatLogVisibleCount, atSmall)
        assertTypingLogAgrees(w, host, "bar back")

        w.c.hud.setViewport(big, scale: 2)
        await run(w, seconds: 0.3)
        XCTAssertEqual(w.c.chatLogVisibleCount, atBig, "the window grew again")
        assertTypingLogAgrees(w, host, "960 x 640 again")

        // From none to more by the window alone.
        chatPanel.inputHeight = 120
        w.c.hud.setViewport(small, scale: 2)
        await run(w, seconds: 0.3)
        let tight = w.c.chatLogVisibleCount
        assertTypingLogAgrees(w, host, "small with a 120 bar")
        w.c.hud.setViewport(big, scale: 2)
        await run(w, seconds: 0.3)
        XCTAssertGreaterThan(w.c.chatLogVisibleCount, tight, "a bigger window brings lines back (\(tight) before)")
        assertTypingLogAgrees(w, host, "big with a 120 bar")
    }

    // MARK: - Scores (literal expectations)

    /// A seed whose deck holds `mine` before `card`, so a table with `card` in the middle can give me exactly `mine`.
    private func staging(card: Int, mine: [Int]) throws -> (seed: UInt64, takers: [Int]) {
        for seed in UInt64(1)...5000 {
            let deck = PlazaChip.deck(seed: seed)
            guard let n = deck.firstIndex(of: card), n < PlazaChip.cardsInPlay(players: 3), mine.allSatisfy({ deck[..<n].contains($0) }) else { continue }
            return (seed, deck[..<n].map { mine.contains($0) ? 1 : 0 })
        }
        throw XCTSkip("no seed deals that")
    }

    func testScoreIfTakenAndThePotAreOneValueEverywhere() async throws {
        let a = try staging(card: 21, mine: [12, 13, 14, 27])
        var w = await world()
        await play(w, seed: a.seed)
        await stage(w) { $0.takers = a.takers; $0.chips = [12, 6, 12]; $0.pot = 3; $0.turn = 1 }
        await run(w, seconds: 0.7)   // the rest after so many takes is spent
        XCTAssertEqual(w.c.chipBoard?.seats.first?.cards, [12, 13, 14, 27], "test precondition: my hand")
        guard case .playing(let card, let pot, _, _, _)? = w.c.chipBoard?.center else { return XCTFail("playing") }
        XCTAssertEqual(card, 21)
        XCTAssertEqual(pot, 3)
        XCTAssertEqual(w.c.chipBoard?.mine?.pot, 3)
        XCTAssertEqual(w.c.chipBoard?.mine?.scoreIfTaken, 51, "12 + 21 + 27 - (6 + 3)")
        XCTAssertEqual(w.c.chipBoard?.seats.first?.score, 33, "12 + 27 - 6 now")

        let b = try staging(card: 21, mine: [20, 22])
        w = await world()
        await play(w, seed: b.seed)
        await stage(w) { $0.takers = b.takers; $0.chips = [16, 0, 17]; $0.pot = 0; $0.turn = 1 }
        await run(w, seconds: 0.7)
        XCTAssertEqual(w.c.chipBoard?.seats.first?.cards, [20, 22], "test precondition")
        XCTAssertEqual(w.c.chipBoard?.mine?.scoreIfTaken, 20, "21 joins 20 and 22 in one run: its lowest, 20")
        XCTAssertEqual(w.c.chipBoard?.mine?.pot, 0)
    }

    func testTheResultLinesForAHandWithARunAndChipsLeft() async throws {
        let a = try staging(card: 21, mine: [12, 13, 14, 27])
        let w = await world()
        await play(w, seed: a.seed)
        // Only my cards are taken; the others hold none: seat 0 and 2 score minus their chips.
        let mineOnly = PlazaChip.deck(seed: a.seed).prefix(a.takers.count).enumerated().filter { a.takers[$0.offset] == 1 }.count
        XCTAssertEqual(mineOnly, 4)
        await endGame(w, takers: a.takers.map { $0 == 1 ? 1 : 1 }, chips: [12, 6, 12])
        let lines = try XCTUnwrap(resultLines(w))
        let hand = PlazaChip.hands(try XCTUnwrap(w.c.gameState))[1]
        XCTAssertEqual(hand.count, a.takers.count, "test precondition: I took every card dealt")
        let low = PlazaChip.runs(hand).reduce(0) { $0 + $1[0] }, sum = hand.reduce(0, +)
        XCTAssertGreaterThan(sum, low, "test precondition: the hand holds a run")
        XCTAssertTrue(lines.contains("나 카드 \(low) - 칩 6 = \(low - 6)점"), "\(lines)")
        XCTAssertTrue(lines.contains("가 카드 0 - 칩 12 = -12점"), "\(lines)")
        XCTAssertTrue(lines.contains("다 카드 0 - 칩 12 = -12점"), "\(lines)")
        XCTAssertEqual(lines.first, "공동 1등 가 · 다")
        XCTAssertEqual(lines.last, "스페이스나 Esc로 닫기")
    }

    // MARK: - Pictures and names

    func testThePicturesAndNamesAreAskedOnceWhenIJoin() async throws {
        let w = await world()
        w.b.engine.makeSeed = { 7 }
        XCTAssertTrue(w.b.engine.open(.chip, now: now))
        await sync(w)
        XCTAssertTrue(names.isEmpty, "an invitation I only see asks for nothing")
        XCTAssertTrue(icons.sprites.isEmpty)
        XCTAssertFalse(asked.contains(PlazaChip.chipItem))
        press(w, yKey)
        await sync(w)
        XCTAssertEqual(names.sorted(), Array(3...35), "each dex number once")
        XCTAssertEqual(Set(icons.sprites.keys), Set(3...35))
        XCTAssertTrue(icons.sprites.values.allSatisfy { $0 == 1 })
        XCTAssertEqual(asked.filter { $0 == PlazaChip.chipItem }.count, 1)
        XCTAssertNil(w.c.chipPictureForTesting, "no picture came back: the disc stays")
        XCTAssertEqual(w.c.chipNamesForTesting[7], "이름7")
        await sync(w)
        XCTAssertEqual(names.count, 33, "once per game")
    }

    func testAFailedNameIsAskedAgainTheNextTimeIJoin() async throws {
        failing = [9]
        let w = await world()
        w.b.engine.makeSeed = { 7 }
        XCTAssertTrue(w.b.engine.open(.chip, now: now))
        await sync(w)
        press(w, yKey)
        await sync(w)
        XCTAssertNil(w.c.chipNamesForTesting[9])
        XCTAssertEqual(w.c.chipNamesForTesting.count, 32)
        await run(w, seconds: 5)
        XCTAssertEqual(names.filter { $0 == 9 }.count, 1, "no timer retries it")
        // The next game: it ends, the table is closed, and a new one is opened and joined.
        failing = []
        now += PlazaGame.recruitSeconds
        await sync(w)
        await run(w, seconds: PlazaGame.countdownSeconds + 0.3)
        await endGame(w, takers: [], chips: [11, 11])
        await run(w, seconds: PlazaChip.resultSeconds + 0.5)
        await run(w, seconds: 40)
        XCTAssertTrue(w.b.engine.open(.chip, now: now), "test precondition: the host opens again")
        await sync(w)
        press(w, yKey)
        await sync(w)
        XCTAssertEqual(names.filter { $0 == 9 }.count, 2, "asked again")
        XCTAssertEqual(names.filter { $0 == 10 }.count, 1, "a name that arrived is kept")
        XCTAssertEqual(w.c.chipNamesForTesting[9], "이름9")
    }

    // MARK: - Hidden cards

    /// My table shows my hidden card and counts it in my points and in "if taken"; the others' lie face down and are not counted.
    func testMyHiddenCardShowsAndCountsAndTheOthersLieFaceDown() async throws {
        let w = await world()
        await play(w, hidden: true)
        let s = try XCTUnwrap(w.c.gameState)
        let hidden = PlazaChip.hiddenCards(s)
        XCTAssertEqual(s.players, ["a-host", "m-me", "z-last"], "test precondition: I am seat 1")
        guard hidden.count == 3 else { return XCTFail("the host dealt no hidden cards: \(hidden)") }
        let chips = PlazaChip.startingChips(players: 3)
        let board = try XCTUnwrap(w.c.chipBoard)
        XCTAssertEqual(board.seats.map(\.hidden), [.shown(hidden[1]), .faceDown, .faceDown])
        XCTAssertEqual(board.seats.map(\.score), [hidden[1] - chips, -chips, -chips], "only my own hidden card is in the points my table shows")
        await toMyTurn(w)
        let mine = try XCTUnwrap(w.c.chipBoard?.mine)
        guard case .playing(let card, let pot, _, _, _)? = w.c.chipBoard?.center else { return XCTFail("the table is not playing") }
        XCTAssertEqual(mine.scoreIfTaken, PlazaChip.score(cards: [hidden[1], card], chips: chips + pot))
    }

    /// The end turns every hidden card up: each seat shows its own, the points and the result lines count it, and the plate lists no
    /// removed cards.
    func testTheEndShowsAndCountsEveryHiddenCard() async throws {
        let w = await world()
        await play(w, hidden: true)
        await endGame(w, takers: [1, 1, 2, 0], chips: [10, 13, 10])
        let s = try XCTUnwrap(w.c.gameState)
        let hidden = PlazaChip.hiddenCards(s), hands = PlazaChip.hands(s)
        guard hidden.count == 3 else { return XCTFail("the host dealt no hidden cards: \(hidden)") }
        let board = try XCTUnwrap(w.c.chipBoard)
        XCTAssertEqual(board.seats.map(\.hidden), [.shown(hidden[1]), .shown(hidden[2]), .shown(hidden[0])])
        XCTAssertEqual(board.seats.map(\.score), [1, 2, 0].map { PlazaChip.score(cards: hands[$0] + [hidden[$0]], chips: [10, 13, 10][$0]) })
        let lines = try XCTUnwrap(resultLines(w))
        let names = ["a-host": "가", "m-me": "나", "z-last": "다"]
        for row in PlazaChip.standings(s) {
            XCTAssertEqual(row.score, PlazaChip.score(cards: hands[row.seat] + [hidden[row.seat]], chips: row.chips))
            XCTAssertTrue(lines.contains(L(.ko).plazaChipResultLine(name: names[row.id]!, cards: row.score + row.chips, chips: row.chips, score: row.score,
                                                                    hidden: hidden[row.seat])), "\(row) in \(lines)")
        }
        // Nothing is removed: the headline, one row per seat and the close hint are all the plate says.
        XCTAssertEqual(lines.count, 1 + 3 + 1, "\(lines)")
        XCTAssertEqual(lines.last, L(.ko).plazaChipCloseHint)
    }

    // MARK: - The end

    func testTheResultShowsEightSecondsThenTheHUDComesBack() async throws {
        let w = await world()
        await play(w)
        await endGame(w, takers: [1, 1, 2, 0], chips: [10, 13, 10])
        let s = try XCTUnwrap(w.c.gameState)
        let standings = PlazaChip.standings(s)
        let lines = try XCTUnwrap(resultLines(w))
        let names = ["a-host": "가", "m-me": "나", "z-last": "다"]
        let best = standings[0]
        XCTAssertGreaterThan(standings[1].score, best.score, "test precondition: one winner")
        XCTAssertEqual(lines.first, best.id == w.me.id ? L(.ko).plazaChipWinner(nickname: nil) : L(.ko).plazaChipWinner(nickname: names[best.id]))
        for row in standings {
            XCTAssertTrue(lines.contains(L(.ko).plazaChipResultLine(name: names[row.id]!, cards: row.score + row.chips, chips: row.chips, score: row.score)), "\(row)")
        }
        XCTAssertEqual(lines.count, 1 + 3 + 1, "\(lines)")
        XCTAssertEqual(lines.last, L(.ko).plazaChipCloseHint)
        XCTAssertNil(w.c.chipBoard?.bar)
        XCTAssertNil(w.c.chipBoard?.mine)
        XCTAssertNil(w.c.banner, "no generic win flash")
        XCTAssertNil(w.c.gameTitle)
        XCTAssertTrue(w.c.isChipTableOpen)
        await run(w, seconds: 7)
        XCTAssertTrue(w.c.isChipTableOpen, "still showing before the eight seconds are up")
        await run(w, seconds: 1.5)
        XCTAssertFalse(w.c.isChipTableOpen)
        XCTAssertEqual(w.c.overlayContent, .none)
        XCTAssertTrue(w.c.hud.suppressed.isEmpty)
        XCTAssertNil(w.c.chipBoard)
        await run(w, seconds: 3)
        XCTAssertFalse(w.c.isChipTableOpen, "it does not reopen for that game")
    }

    func testEqualBestScoresShareFirstAndLeaversAreListed() async throws {
        let w = await world()
        await play(w)
        await endGame(w, takers: [], chips: [11, 11, 11])
        XCTAssertEqual(resultLines(w)?.first, L(.ko).plazaChipTie(names: ["가", "나", "다"]), "the winner is nil on a tie, the table says so")
        XCTAssertNil(w.c.gameState?.winner)

        let v = await world()
        await play(v)
        await endGame(v, takers: [0], chips: [11, 11, 11], playing: [0, 1])
        XCTAssertTrue(resultLines(v)?.contains(L(.ko).plazaChipResultLeft(name: "다")) == true)
        XCTAssertEqual(v.c.chipBoard?.seats.map(\.state), [.playing, .left, .playing])
    }

    func testSpaceOrEscClosesTheResultAtOnce() async {
        for key in [spaceKey, escKey] {
            let w = await world()
            await play(w)
            await endGame(w, takers: [], chips: [11, 11, 11])
            XCTAssertTrue(w.c.isChipTableOpen, "test precondition")
            press(w, key)
            XCTAssertFalse(w.c.isChipTableOpen, "key \(key)")
            XCTAssertTrue(w.c.hud.suppressed.isEmpty)
            await run(w, seconds: 1)
            XCTAssertFalse(w.c.isChipTableOpen, "key \(key): it stays closed")
        }
    }

    // MARK: - Watchers and the result

    /// The game ends at once with the given seats still playing (two seats when I do not play).
    private func watchAndEnd(_ w: World, takers: [Int] = [], chips: [Int], playing: Set<Int>) async {
        await lock(w, meJoins: false)
        await run(w, seconds: PlazaGame.countdownSeconds + 0.3)
        await endGame(w, takers: takers, chips: chips, playing: playing)
    }

    func testWatchersSeeTheCardsLeftAndNoTable() async throws {
        let l = L(.ko)   // two seats (the host and the last player; I only watch): 31 cards in play, the one in the middle is not "left"
        let w = await world()
        await lock(w, meJoins: false)
        await run(w, seconds: PlazaGame.countdownSeconds + 0.3)
        XCTAssertFalse(w.c.isChipTableOpen, "no table for a watcher")
        XCTAssertEqual(w.c.gameStatus, l.plazaChipStatus(cardsLeft: 30))
        XCTAssertTrue(w.c.gameStatus?.hasPrefix("\(l.plazaChipGameName) 진행 중") == true)
        XCTAssertTrue(w.c.gameStatus?.hasSuffix("· 남은 30장") == true, "\(String(describing: w.c.gameStatus))")
        XCTAssertNil(w.c.gameTitle)
        XCTAssertNil(w.c.gameCard)
        XCTAssertNil(w.c.gameView.hint)
        XCTAssertNil(w.c.gameView.holder)
        XCTAssertEqual(w.b.engine.chooseChip(take: true, now: now), .sent, "test precondition: the host takes")
        w.b.tell()
        let took = await until(w) { w.c.gameState?.chip?.takers.count == 1 }
        XCTAssertTrue(took)
        XCTAssertEqual(w.c.gameStatus, l.plazaChipStatus(cardsLeft: 29))
        XCTAssertTrue(w.c.gameStatus?.hasSuffix("· 남은 29장") == true)
        XCTAssertFalse(w.c.isChipTableOpen)
    }

    func testACopyWithoutThePayloadShowsTheWatcherLineNotTheBombs() async {
        let w = await world()
        await lock(w, meJoins: false)
        var bare = w.b.engine.state!
        bare.chip = nil   // what an older app's relay hands on
        var engine = PlazaGameEngine(me: w.me.id)
        engine.learn(bare, now: now)
        XCTAssertNotNil(engine.state, "test precondition: the copy is kept")
        let view = PlazaGameView.make(engine: engine, now: now + 1, joinedCount: 0, canPlay: true, flash: nil, name: { _ in "가" })
        XCTAssertEqual(view.status, L(.ko).plazaChipStatus(cardsLeft: nil))
        XCTAssertFalse(view.status?.contains("폭탄") == true)
        XCTAssertNil(view.title)
        XCTAssertNil(view.card)
        XCTAssertNil(view.hint)
        XCTAssertNil(view.holder)
    }

    func testAPlazaReopenedMidGameWatchesWithTheLine() async throws {
        let first = await world()
        await lock(first, meJoins: false)
        await run(first, seconds: 3.5)
        let running = try XCTUnwrap(first.b.engine.state)
        let w = await world()
        w.b.session.updateGame(running, join: running.id, bell: nil)
        await settle()
        await run(w, seconds: 2)
        XCTAssertEqual(w.c.gameState?.id, running.id, "test precondition: I follow the running game")
        XCTAssertFalse(w.c.isChipTableOpen)
        XCTAssertEqual(w.c.gameStatus, L(.ko).plazaChipStatus(cardsLeft: 30))
    }

    func testTheResultIsABannerForWatchersAndForPlayersAfterTheTable() async throws {
        let l = L(.ko)
        let name = l.plazaChipGameName
        // A watcher at once: the host holds the most chips.
        let w = await world()
        await watchAndEnd(w, chips: [14, 8], playing: [0, 1])
        XCTAssertEqual(w.c.gameState?.winner, w.b.id, "test precondition")
        XCTAssertEqual(w.c.banner, l.plazaGameWinBanner(nickname: "가", game: name))
        XCTAssertNil(w.c.gameTitle)
        XCTAssertFalse(w.c.isChipTableOpen)

        // A watcher, level at the top.
        let t = await world()
        await watchAndEnd(t, chips: [11, 11], playing: [0, 1])
        XCTAssertNil(t.c.gameState?.winner)
        XCTAssertEqual(t.c.banner, l.plazaChipTieBanner(names: ["가", "다"]))

        // A player: the plate while the table shows, the banner when it closes (by time).
        let p = await world()
        await play(p)
        await endGame(p, takers: [], chips: [10, 13, 10])
        XCTAssertEqual(p.c.gameState?.winner, p.me.id, "test precondition")
        XCTAssertTrue(p.c.isChipTableOpen)
        XCTAssertNil(p.c.banner, "not while the result plate shows")
        await run(p, seconds: 7)
        XCTAssertNil(p.c.banner)
        await run(p, seconds: 1.5)
        XCTAssertFalse(p.c.isChipTableOpen)
        XCTAssertEqual(p.c.banner, l.plazaGameWinBanner(nickname: "나", game: name))

        // A player in a tie, closing the plate with Space.
        let q = await world()
        await play(q)
        await endGame(q, takers: [], chips: [11, 11, 11])
        XCTAssertNil(q.c.banner)
        press(q, spaceKey)
        XCTAssertFalse(q.c.isChipTableOpen)
        XCTAssertEqual(q.c.banner, l.plazaChipTieBanner(names: ["가", "나", "다"]))
    }

    func testALeaverIsNeverNamedInATieOrAsAWinner() async throws {
        let l = L(.ko)
        // The third seat left with the same score as the other two: they share first place, without the leaver.
        let w = await world()
        await play(w)
        await endGame(w, takers: [], chips: [11, 11, 11], playing: [0, 1])
        XCTAssertNil(w.c.gameState?.winner)
        press(w, spaceKey)
        XCTAssertEqual(w.c.banner, l.plazaChipTieBanner(names: ["가", "나"]), "the leaver 다 is not named")

        // Everyone but one left: that one wins, however the leavers' chips stand.
        let v = await world()
        await watchAndEnd(v, chips: [5, 17], playing: [0])
        XCTAssertEqual(v.c.gameState?.winner, v.b.id)
        XCTAssertEqual(v.c.banner, l.plazaGameWinBanner(nickname: "가", game: l.plazaChipGameName))
    }

    func testAnEndWithNoWinnerAndNoTieShowsThePlainOverBanner() async throws {
        let l = L(.ko)
        let w = await world()
        await lock(w, meJoins: false)
        var s = w.b.engine.state!
        s.endedAt = now.timeIntervalSince1970   // the step cap's end: no winner written although one seat leads
        s.chip!.chips = [14, 8]
        s.chip!.pot = 0
        s.chip!.step += 1
        w.b.engine.learn(s, now: now)
        w.b.tell()
        await run(w, seconds: 0.3)
        XCTAssertNil(w.c.gameState?.winner)
        XCTAssertEqual(w.c.banner, l.plazaGameOverBanner(game: l.plazaChipGameName))
    }

    func testTheInvitationClosesAtSevenPlayers() async {
        let me = node("나", id: "m-me")
        let others = (0..<7).map { node("가\($0)", id: "o\($0)") }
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
        XCTAssertTrue(host.engine.open(.chip, now: now))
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
        await join(5)   // the host and five: six
        var button = c.gameCard?.buttons.first { $0.action == "join" }
        XCTAssertEqual(button?.isEnabled, true)
        XCTAssertEqual(c.gameCard?.lines.last, l.plazaRecruitingOf(players: 6, of: PlazaChip.maxPlayers, seconds: seconds))
        await join(6)   // seven
        button = c.gameCard?.buttons.first { $0.action == "join" }
        XCTAssertEqual(button?.isEnabled, false)
        XCTAssertEqual(c.gameCard?.lines.last, l.plazaDrawFull)
        XCTAssertTrue(c.gameCard?.lines.contains(l.plazaRecruitingOf(players: 7, of: PlazaChip.maxPlayers, seconds: seconds)) == true)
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
        XCTAssertTrue(w.c.isChipTableOpen, "test precondition")
        for link in w.links { hub.disconnect(link) }
        await settle()
        XCTAssertTrue(w.me.session.members.isEmpty, "test precondition: I hear nobody")
        now += 1
        w.c.advanceGame()
        XCTAssertTrue(w.c.isChipTableOpen, "not yet")
        now += PlazaGame.isolationLimit
        w.c.advanceGame()
        XCTAssertEqual(w.c.banner, L(.ko).plazaGameLostConnectionBanner)
        XCTAssertFalse(w.c.isChipTableOpen)
        XCTAssertNil(w.c.gameJoined)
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
        XCTAssertNil(w.c.chipBoard, file: file, line: line)
        XCTAssertTrue(try panel(w).unplaced.isEmpty, file: file, line: line)
        guard windowOpen else { return }
        for i in 0..<6 { w.c.showChat(memberID: w.b.id, text: "줄 \(i)") }
        XCTAssertEqual(w.c.chatLogVisibleCount, PlazaChatLog.visibleCount, "the log shows its six again", file: file, line: line)
    }

    func testEveryWayTheTableClosesLeavesNothingBehind() async throws {
        // The result times out.
        var w = await world(size: viewport)
        await play(w)
        w.c.showChat(memberID: w.b.id, text: "안녕")
        w.c.showChat(memberID: w.d.id, text: "구경")
        await endGame(w, takers: [], chips: [11, 11, 11])
        await run(w, seconds: PlazaChip.resultSeconds + 0.5)
        XCTAssertFalse(w.c.isChipTableOpen)
        try assertNothingLeft(w)

        // The plaza window closes.
        w = await world(size: viewport)
        await play(w)
        press(w, returnKey)
        w.c.showChat(memberID: w.b.id, text: "안녕")
        w.c.handleClose()
        XCTAssertFalse(w.c.isChipTableOpen)
        try assertNothingLeft(w, windowOpen: false)

        // Space at the result.
        w = await world(size: viewport)
        await play(w)
        await endGame(w, takers: [], chips: [11, 11, 11])
        press(w, spaceKey)
        XCTAssertFalse(w.c.isChipTableOpen)
        try assertNothingLeft(w)

        // I leave the game (the table stops showing it for me): the game goes without me from a copy that lacks my yes.
        w = await world(size: viewport)
        await play(w)
        w.c.showChat(memberID: w.b.id, text: "안녕")
        w.c.handleClose()
        w.c.prepareScene()
        await sync(w)
        await run(w, seconds: 1)
        XCTAssertFalse(w.c.isChipTableOpen, "reopening the plaza watches")
        XCTAssertNil(w.c.chipBoard)
    }

    func testANewGameClosesTheOldTableAndOpensItsOwn() async throws {
        let w = await world()
        await play(w)
        let first = try XCTUnwrap(w.c.gameState?.id)
        await endGame(w, takers: [], chips: [11, 11, 11])
        w.c.showChat(memberID: w.b.id, text: "안녕")
        XCTAssertTrue(w.c.isChipTableOpen)
        press(w, spaceKey)
        XCTAssertFalse(w.c.isChipTableOpen)
        await run(w, seconds: 40)
        w.b.engine.makeSeed = { 8 }
        XCTAssertTrue(w.b.engine.open(.chip, now: now))
        await sync(w)
        press(w, yKey)
        w.d.engine.answer(join: true, now: now)
        w.d.tell()
        await sync(w)
        now += PlazaGame.recruitSeconds
        await sync(w)
        XCTAssertNotEqual(w.c.gameState?.id, first)
        XCTAssertTrue(w.c.isChipTableOpen, "a new game opens its own table")
        XCTAssertTrue(w.c.tableChat.bubbles.isEmpty, "with nothing of the old one")
        guard case .countdown? = w.c.chipBoard?.center else { return XCTFail("the new countdown") }
    }

    func testANewGameWhileTheResultShowsClosesTheOldTableAndTheNextOneOpensFresh() async throws {
        let w = await world()
        await play(w)
        let first = try XCTUnwrap(w.c.gameState?.id)
        await endGame(w, takers: [], chips: [11, 11, 11])
        w.c.showChat(memberID: w.b.id, text: "안녕")
        w.c.showChat(memberID: w.d.id, text: "다른 말")   // d plays; so both are bubbles
        XCTAssertTrue(w.c.isChipTableOpen)
        XCTAssertFalse(w.c.tableChat.bubbles.isEmpty, "test precondition: bubbles")
        await run(w, seconds: PlazaGame.rematchDelay + 0.5)
        XCTAssertTrue(w.c.isChipTableOpen, "test precondition: the result still shows")
        w.b.engine.makeSeed = { 8 }
        XCTAssertTrue(w.b.engine.open(.chip, now: now), "test precondition: the host opens a new game")
        await sync(w)
        XCTAssertNotEqual(w.c.gameState?.id, first)
        XCTAssertFalse(w.c.isChipTableOpen, "I have not said yes to the new game: the old table goes")
        XCTAssertEqual(w.c.banner, L(.ko).plazaChipTieBanner(names: ["가", "나", "다"]), "the result the plate showed is still told as the banner")
        XCTAssertNil(w.c.chipBoard)
        XCTAssertTrue(w.c.hud.suppressed.isEmpty)
        XCTAssertTrue(w.c.tableChat.bubbles.isEmpty)
        XCTAssertEqual(w.c.tableChat.missed, 0)
        press(w, yKey)   // the overlay is gone: Y is the invitation's again
        w.d.engine.answer(join: true, now: now)
        w.d.tell()
        await sync(w)
        now += PlazaGame.recruitSeconds
        await sync(w)
        XCTAssertTrue(w.c.isChipTableOpen, "the new game opens its own table")
        guard case .countdown? = w.c.chipBoard?.center else { return XCTFail("the new countdown") }
        XCTAssertEqual(w.c.chipBoard?.seats.map(\.cards), [[], [], []], "no hands carried over")
        XCTAssertTrue(w.c.tableChat.bubbles.isEmpty)
        XCTAssertEqual(w.c.tableChat.missed, 0)
    }

    func testAClosedPlazasRunningChipCopyIsNotAdopted() async throws {
        let first = await world()
        await lock(first, meJoins: false)
        await run(first, seconds: 3.5)
        let stale = try XCTUnwrap(first.b.engine.state)
        XCTAssertNotNil(stale.chip, "test precondition: a running chip copy")

        let w = await world()
        w.b.session.updatePlazaPosition(inPlaza: false, tile: nil, facing: nil, isWalking: false, isFlushed: false)
        w.b.session.updateGame(stale, join: stale.id, bell: nil)
        await settle()
        XCTAssertNotNil(w.me.session.members[w.b.id]?.game, "test precondition: I hear the copy")
        await run(w, seconds: 2)
        XCTAssertNil(w.c.gameState, "a closed plaza cannot follow a chip game")
        XCTAssertFalse(w.c.isChipTableOpen)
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
        XCTAssertTrue(host.take().filter { if case .show(.chipTable, _, _) = $0 { true } else { false } }.isEmpty, "a covered table draws nothing")
        XCTAssertTrue(w.c.tableChat.bubbles.isEmpty, "the bubble ran out on the game step")
    }

    // MARK: - Keys after the table closed itself

    func testEscAndSpaceAreDroppedForASecondAfterTheResultClosesByItself() async throws {
        let shell = RecordingPlazaShell()
        let w = await world(shell: shell)
        var interacted = 0
        w.scene.onInteractKey = { interacted += 1 }
        await play(w)
        await endGame(w, takers: [], chips: [11, 11, 11])
        await run(w, seconds: PlazaChip.resultSeconds + 0.3)
        XCTAssertFalse(w.c.isChipTableOpen, "test precondition: it closed by itself")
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

        // A close by the player's own key drops nothing.
        let v = await world(shell: shell)
        var touched = 0
        v.scene.onInteractKey = { touched += 1 }
        await play(v)
        await endGame(v, takers: [], chips: [11, 11, 11])
        press(v, spaceKey)
        XCTAssertFalse(v.c.isChipTableOpen)
        _ = shell.take()
        press(v, spaceKey)
        XCTAssertEqual(touched, 1, "no drop after my own close")
    }

    /// The rematch delay (5 s) is shorter than the result (8 s): a game opened while the result shows closes the table early. That close is as good as
    /// the timer's for the keys: the player's Esc meant for the plate must not close the window.
    func testEscAndSpaceAreDroppedForASecondWhenANewGameClosesTheResultEarly() async throws {
        let shell = RecordingPlazaShell()
        let w = await world(shell: shell)
        var interacted = 0
        w.scene.onInteractKey = { interacted += 1 }
        await play(w)
        await endGame(w, takers: [], chips: [11, 11, 11])
        await run(w, seconds: PlazaGame.rematchDelay + 0.5)
        XCTAssertTrue(w.c.isChipTableOpen, "test precondition: the result still shows")
        w.b.engine.makeSeed = { 8 }
        XCTAssertTrue(w.b.engine.open(.chip, now: now), "test precondition: the host opens a new game")
        await sync(w)
        XCTAssertFalse(w.c.isChipTableOpen, "the new invitation closed the result")
        _ = shell.take()
        await run(w, seconds: 0.5)
        press(w, escKey)
        press(w, spaceKey)
        XCTAssertFalse(shell.take().contains(.requestClose), "Esc meant for the plate does not close the window")
        XCTAssertEqual(interacted, 0, "and Space does not act on what is in front")
        await run(w, seconds: 0.6)
        press(w, spaceKey)
        XCTAssertEqual(interacted, 1, "after 1.1 s Space acts")
        press(w, escKey)
        XCTAssertFalse(shell.take().contains(.requestClose), "and Esc never closes the window: only Cmd+W does")
    }

    func testAChipTableThatOpenedWhileHiddenHasItsBoardWhenShown() async throws {
        let w = await world(size: viewport)
        w.c.setRendering(visible: false)
        await lock(w)
        await run(w, seconds: 0.5)
        XCTAssertTrue(w.c.isChipTableOpen)
        XCTAssertNil(w.c.chipBoard, "hidden: no board is built")
        w.c.setRendering(visible: true)
        XCTAssertNotNil(w.c.chipBoard, "shown: the board is there at once, before any step")
    }

    // MARK: - My controller deals

    private func look(_ id: String) -> (name: String, color: PlazaColor, mon: TeamMonSummary) { (id, PlazaColor(hex: 0x808080), Self.pikachu) }

    /// A game where the host's plaza closes in the middle of d's turn and I (the smallest id) take over.
    private func dealerWorld() async -> World {
        let w = await world(meID: "a-me", hostID: "m-host")
        await play(w)
        XCTAssertEqual(w.c.gameState?.players, ["a-me", "m-host", "z-last"], "test precondition: seats by id")
        return w
    }

    func testMyControllerDealsAfterTheHostClosesAndAppliesAChoiceInFlightOnce() async throws {
        let w = await dealerWorld()
        await stage(w) { $0.turn = 2 }
        await run(w, seconds: 0.5)
        XCTAssertEqual(w.d.engine.chooseChip(take: false, now: now), .sent, "d passes")
        w.d.tell()
        await closeHost(w)
        let before = try XCTUnwrap(w.c.gameState?.chip)
        await runWithoutHost(w, seconds: 2.5)
        XCTAssertEqual(w.c.gameState?.chip?.step, before.step, "inside the grace nobody writes")
        var takeover = now
        for _ in 0..<30 where (w.c.gameState?.chip?.step ?? 0) == before.step {
            await runWithoutHost(w, seconds: 0.1)
            takeover = now
        }
        let after = try XCTUnwrap(w.c.gameState?.chip)
        XCTAssertEqual(after.step, before.step + 1, "I took over and wrote d's pass once")
        XCTAssertEqual(after.chips[2], 10)
        XCTAssertEqual(after.pot, 1)
        XCTAssertEqual(after.turn, 0, "the host's seat is skipped: the turn is mine")
        XCTAssertEqual(after.last?.cause, .chose)
        await runWithoutHost(w, seconds: 5)
        XCTAssertEqual(w.c.gameState?.chip?.chips[2], 10, "the choice that stays in d's presence is not applied again")
        XCTAssertEqual(w.c.gameState?.chip?.pot, 1)
        // The other machine's table shows what I wrote.
        let theirs = try XCTUnwrap(PlazaChipBoard.make(engine: w.d.engine, now: now, chatOpen: false, seat: look))
        guard case .playing(_, let pot, _, let guide, _) = theirs.center else { return XCTFail("playing") }
        XCTAssertEqual(pot, 1)
        XCTAssertEqual(theirs.turn, 1, "my seat is one clockwise of d's")
        XCTAssertEqual(guide, L(.ko).plazaChipTurnOf(nickname: "a-me"))
        // My turn times out 15 s after I first saw it, on my clock.
        var wrote: Date?
        for _ in 0..<170 {
            await runWithoutHost(w, seconds: 0.1)
            if (w.c.gameState?.chip?.step ?? 0) > after.step { wrote = now; break }
        }
        let timed = try XCTUnwrap(w.c.gameState?.chip)
        XCTAssertEqual(timed.last?.cause, .timeout)
        XCTAssertEqual(timed.last?.seat, 0)
        XCTAssertEqual(timed.timeouts[0], 1)
        await runWithoutHost(w, seconds: 0.2)
        XCTAssertEqual(w.d.engine.state?.chip?.last?.cause, .timeout, "d's table has it")
        XCTAssertEqual(try XCTUnwrap(wrote).timeIntervalSince(takeover), PlazaChip.turnSeconds, accuracy: 0.7, "my turn, timed from when I saw it")
    }

    func testMyKeysAsTheDealerCommitInTheSameStepAndHonourTheRest() async throws {
        let w = await dealerWorld()
        await stage(w) { $0.turn = 2 }
        await run(w, seconds: 0.5)
        XCTAssertEqual(w.d.engine.chooseChip(take: false, now: now), .sent, "d passes just before the host leaves")
        w.d.tell()
        await closeHost(w)
        await runWithoutHost(w, seconds: 2.5)
        let before = try XCTUnwrap(w.c.gameState?.chip)
        for _ in 0..<30 where (w.c.gameState?.chip?.step ?? 0) == before.step { await runWithoutHost(w, seconds: 0.1) }
        let mineNow = try XCTUnwrap(w.c.gameState?.chip)
        XCTAssertEqual(mineNow.handled[2], 1, "d's pass was applied once")
        XCTAssertEqual(mineNow.chips[2], 10)
        XCTAssertEqual(mineNow.turn, 0, "test precondition: my turn, and I deal")
        await runWithoutHost(w, seconds: 0.3)
        XCTAssertNotNil(w.c.chipBoard?.mine)

        press(w, rightKey)
        XCTAssertEqual(w.c.gameState?.chip?.takers, [0], "my take is committed in the same step of my own controller")
        let afterTake = try XCTUnwrap(w.c.gameState?.chip)
        XCTAssertNil(w.c.chipBoard?.mine, "the rest: no buttons")
        XCTAssertNil(w.c.chipBoard?.bar, "and no bar")
        let serial = lastChoice(w)?.serial
        press(w, rightKey)
        click(w, "take")
        click(w, "pass")
        XCTAssertEqual(lastChoice(w)?.serial, serial, "a second Right and the clicks during the rest add no choice")
        XCTAssertEqual(w.c.gameState?.chip?.step, afterTake.step, "and change no step")
        await runWithoutHost(w, seconds: 0.5)
        press(w, leftKey)
        XCTAssertEqual(w.c.gameState?.chip?.step, afterTake.step, "still resting")
        await runWithoutHost(w, seconds: 0.5)
        XCTAssertNotNil(w.c.chipBoard?.mine, "the next card: my buttons are back (I play first again)")
        XCTAssertNotNil(w.c.chipBoard?.bar)
        press(w, leftKey)
        XCTAssertEqual(w.c.gameState?.chip?.pot, 1, "Left passed the new card")
        XCTAssertEqual(w.c.gameState?.chip?.chips[0], afterTake.chips[0] - 1)
    }

    func testAHiddenPlazaStillTellsTheResultWhenANewGameReplacesIt() async throws {
        let w = await world()
        await play(w)
        w.c.setRendering(visible: false)
        await endGame(w, takers: [], chips: [11, 11, 11])
        await run(w, seconds: PlazaGame.rematchDelay + 0.3)
        w.b.engine.makeSeed = { 8 }
        XCTAssertTrue(w.b.engine.open(.chip, now: now), "test precondition")
        await sync(w)
        w.c.setRendering(visible: true)
        XCTAssertEqual(w.c.banner, L(.ko).plazaChipTieBanner(names: ["가", "나", "다"]))
    }

    func testMyControllerKeepsTheTurnClockItFirstSawWhenItTakesOver() async throws {
        let w = await dealerWorld()
        await stage(w) { $0.turn = 2 }
        let seen = now   // d's turn, first seen by every machine about now
        await closeHost(w)
        var elapsed: Double?
        let step = try XCTUnwrap(w.c.gameState?.chip?.step)
        for _ in 0..<200 {
            await runWithoutHost(w, seconds: 0.1)
            if (w.c.gameState?.chip?.step ?? 0) > step { elapsed = now.timeIntervalSince(seen); break }
        }
        let e = try XCTUnwrap(elapsed)
        XCTAssertEqual(w.c.gameState?.chip?.last?.cause, .timeout)
        XCTAssertEqual(w.c.gameState?.chip?.last?.seat, 2, "d's turn timed out")
        XCTAssertEqual(e, PlazaChip.turnSeconds, accuracy: 0.6, "15 s from the first sight of the turn, not from the takeover: \(e)")
    }

    func testMyControllerTakesForASeatWithNoChipsAfterOneAndAHalfSeconds() async throws {
        let w = await dealerWorld()
        await stage(w) { $0.chips = [0, 16, 17]; $0.pot = 0; $0.turn = 2 }
        await run(w, seconds: 0.5)
        XCTAssertEqual(w.d.engine.chooseChip(take: false, now: now), .sent)
        w.d.tell()
        await closeHost(w)
        let step = try XCTUnwrap(w.c.gameState?.chip?.step)
        var begin: Date?, took: Date?
        for _ in 0..<80 {
            await runWithoutHost(w, seconds: 0.1)
            if begin == nil, (w.c.gameState?.chip?.step ?? 0) > step { begin = now }   // d's pass applied: my turn begins
            if let b = begin, took == nil {
                if w.c.gameState?.chip?.takers.isEmpty == false { took = now } else if now.timeIntervalSince(b) < PlazaChip.forcedTakeSeconds - 0.15 {
                    XCTAssertEqual(w.c.gameState?.chip?.takers, [], "not taken before the 1.5 s")
                }
            }
        }
        let start = try XCTUnwrap(begin, "I applied d's pass")
        let delay = try XCTUnwrap(took, "and took for myself").timeIntervalSince(start)
        XCTAssertGreaterThanOrEqual(delay, PlazaChip.forcedTakeSeconds - 0.15, "not before 1.5 s: \(delay)")
        XCTAssertLessThanOrEqual(delay, PlazaChip.forcedTakeSeconds + 0.25, "and within a step of it: \(delay)")
        XCTAssertEqual(w.c.gameState?.chip?.takers, [0], "taken for me, who had no chips")
        XCTAssertEqual(w.c.gameState?.chip?.last?.cause, .noChips)
        XCTAssertEqual(w.c.gameState?.chip?.timeouts, [0, 0, 0], "not a timeout")
        XCTAssertEqual(w.d.engine.state?.chip?.takers, [0], "d's machine has it")
    }

    func testMyControllerEndsTheGameAtTheLastCardAndBothSeeTheResult() async throws {
        let w = await dealerWorld()
        await stage(w) { $0.takers = Array(repeating: 0, count: PlazaChip.cardsInPlay(players: 3) - 1); $0.chips = [11, 11, 11]; $0.pot = 0; $0.turn = 2 }
        await run(w, seconds: 1)
        XCTAssertEqual(w.d.engine.chooseChip(take: true, now: now), .sent, "d takes the last card")
        w.d.tell()
        await closeHost(w)
        await runWithoutHost(w, seconds: 4)
        let s = try XCTUnwrap(w.c.gameState)
        XCTAssertNotNil(s.endedAt, "my controller wrote the end")
        XCTAssertEqual(s.chip?.takers.count, PlazaChip.cardsInPlay(players: 3))
        XCTAssertEqual(s.chip?.left, [1], "the host's seat left")
        guard case .result(let mine)? = w.c.chipBoard?.center else { return XCTFail("the result plate on my machine") }
        XCTAssertEqual(mine.last, L(.ko).plazaChipCloseHint)
        guard case .result? = PlazaChipBoard.make(engine: w.d.engine, now: now, chatOpen: false, seat: look)?.center else { return XCTFail("and on d's") }
        XCTAssertEqual(w.d.engine.state?.endedAt, s.endedAt)
        press(w, spaceKey)
        XCTAssertFalse(w.c.isChipTableOpen)
        let name: (String) -> String = { ["a-me": "나", "m-host": "가", "z-last": "다"][$0] ?? "" }
        let ranked = PlazaChip.standings(s).filter { !$0.left }
        let expected = s.winner.map { L(.ko).plazaGameWinBanner(nickname: name($0), game: L(.ko).plazaChipGameName) }
            ?? L(.ko).plazaChipTieBanner(names: ranked.filter { $0.score == ranked[0].score }.map { name($0.id) })
        XCTAssertEqual(w.c.banner, expected, "the banner comes when the plate closes")
    }
}
