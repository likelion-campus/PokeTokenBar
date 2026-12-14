import XCTest
@testable import PokeTokenBar

private struct TeamPictureFetcher: PlazaSpriteFetching {
    func animated(speciesID: Int, shiny: Bool, form: PokemonForm?, back: Bool) async -> [(image: PlazaImage, delay: TimeInterval)] {
        [(characterTestImage(width: 20, height: 30, opaque: [(2, 2), (17, 27)]), 0.1)]
    }
    func still(speciesID: Int, shiny: Bool, form: PokemonForm?, back: Bool) async -> PlazaImage? { nil }
    func egg() async -> PlazaImage? { characterTestImage(width: 20, height: 30, opaque: [(2, 2), (17, 27)]) }
}

/// A team obstacle race in the plaza's controller: my plaza is a real controller, the teammates are bare sessions each driving its own engine and
/// publishing its own run, as their own plazas would. The host (the first teammate) deals. Same world as `PlazaAuctionControllerTests`.
@MainActor
final class PlazaRaceTeamControllerTests: XCTestCase {
    private var hub: FakeTransportHub!
    private var dirs: [URL] = []
    private var code: TeamCode!
    private var now = Date(timeIntervalSince1970: 1_800_000_000)
    private var up: Double = 100
    private let yKey: UInt16 = 16
    private static let park: @MainActor (Duration) async -> Void = { _ in try? await Task.sleep(for: .seconds(3600)) }
    private static let pikachu = TeamMonSummary(speciesID: 25, isShiny: false, form: nil, speciesName: "Pikachu", gender: nil)
    private static let plazaTile = TilePoint(x: 10, y: 6)

    override func setUp() async throws {
        hub = FakeTransportHub()
        var rng = SystemRandomNumberGenerator()
        code = TeamCode.generate(using: &rng)
        now = Date(timeIntervalSince1970: 1_800_000_000)
        up = 100
    }

    override func tearDown() async throws {
        for d in dirs { try? FileManager.default.removeItem(at: d) }
        dirs = []
    }

    @MainActor private final class RecordingLoop: PlazaPausableView {
        var sets: [Bool] = []
        var isPaused = false { didSet { sets.append(isPaused) } }
    }

    @MainActor final class Node {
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
                        runs: Dictionary(uniqueKeysWithValues: members.filter(\.inPlaza).compactMap { m in m.gameRun.map { (m.memberID, $0) } }))
            tell()
        }

        func tell() { session.updateGame(engine.state, join: engine.joined, run: engine.raceRun) }

        /// This teammate's run for the round in play.
        func runAt(_ tile: TilePoint, finishMs: Int? = nil) {
            guard let s = engine.state else { return }
            engine.setRaceRun(PlazaRaceRun(game: s.id, round: (s.race?.marks.count ?? 0) + 1, tile: tile, facing: .up, finishMs: finishMs))
            tell()
        }
    }

    private func node(_ name: String, id: String) -> Node {
        let defaults = TestDefaults.make(suite: "plaza.raceteam.\(UUID())")
        defaults.set(id, forKey: "team.memberID")
        let settings = TeamSettings(defaults: defaults)
        settings.code = code
        settings.nickname = name
        settings.isEnabled = true
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PlazaRaceTeamControllerTests-\(UUID())")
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
        let c: PlazaWindowController, me: Node, b: Node, d: Node
        var links: [FakeConnection]
        var seed: UInt64 { c.gameState?.seed ?? 0 }
        var id: String { c.gameState?.id ?? "" }
        var round: Int { (c.gameState?.race?.marks.count ?? 0) + 1 }
        var scored: Int { c.gameState?.race?.marks.count ?? 0 }
    }

    private func controller(_ me: Node, speciesID: Int = 25, tile: TilePoint = plazaTile, shell: (any PlazaWindowShell)? = nil) -> PlazaWindowController {
        let prefs = PlazaPreferences(defaults: TestDefaults.make(suite: "plaza.raceteam.prefs.\(UUID())"))
        prefs.saveLastTile(tile)
        return PlazaWindowController(preferences: prefs, loader: PlazaCharacterLoader(fetcher: TeamPictureFetcher()),
                                     nickname: { "나" }, memberID: { me.settings.memberID },
                                     subject: { .init(speciesID: speciesID, isShiny: false) },
                                     myRosterEntry: { nil }, session: me.session,
                                     clock: { [unowned self] in now }, uptime: { [unowned self] in up },
                                     renderCheckSleep: Self.park, focusTickSleep: Self.park,
                                     dittoLoopSleep: ParkedDitto.loopSleep, dittoSeed: { ParkedDitto.seed },
                                     shell: shell ?? PlazaHeadlessShell(), chatInput: PlazaStubChatInput())
    }

    private func settle() async { for _ in 0..<30 { await Task.yield() } }

    private func world(speciesID: Int = 25, tile: TilePoint = plazaTile, shell: (any PlazaWindowShell)? = nil) async -> World {
        let me = node("나", id: "m-me"), b = node("가", id: "a-host"), d = node("다", id: "z-last")
        let c = controller(me, speciesID: speciesID, tile: tile, shell: shell)
        c.prepareScene()
        let links = [hub.connect(me.transport, to: b.transport), hub.connect(me.transport, to: d.transport)]
        hub.connect(b.transport, to: d.transport)
        await settle()
        for (i, o) in [me, b, d].enumerated() {
            o.session.updatePlazaPosition(inPlaza: true, tile: i == 0 ? tile : TilePoint(x: 11 + i, y: 6), facing: .left, isWalking: false, isFlushed: false)
        }
        await settle()
        return World(c: c, me: me, b: b, d: d, links: links)
    }

    /// `dt` seconds of time per step.
    private func run(_ w: World, seconds: Double, dt: Double = 0.1) async {
        for _ in 0..<Int((seconds / dt).rounded()) { await step(w, dt) }
    }

    private func step(_ w: World, _ dt: Double = 0.1) async {
        now += dt
        up += dt
        w.b.step(now)
        w.d.step(now)
        await settle()
        w.c.advanceGame()
        await settle()
    }

    @discardableResult
    private func until(_ w: World, limit: Int = 600, dt: Double = 0.1, _ done: () -> Bool) async -> Bool {
        for _ in 0..<limit {
            if done() { return true }
            await step(w, dt)
        }
        return done()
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

    /// The host opens, I join (unless told), the lobby closes and the game is locked.
    private func lock(_ w: World, meJoins: Bool = true, soloFirst: Bool = false) async {
        w.b.engine.makeSeed = { 348 }
        XCTAssertTrue(w.b.engine.open(.race, now: now))
        await sync(w)
        if soloFirst { w.c.startSoloRace(seed: 1) }
        if meJoins { w.c.scene?.handleKeyDown(keyCode: yKey, characters: "ㅁ", isRepeat: false) }
        await settle()
        w.d.step(now)
        w.d.engine.answer(join: true, now: now)
        w.d.tell()
        await sync(w)
        now += PlazaGame.recruitSeconds
        up += PlazaGame.recruitSeconds
        await sync(w)
        XCTAssertNotNil(w.c.gameState?.race, "test precondition: the game is locked")
    }

    /// Past the lock's countdown: round 1 runs.
    private func play(_ w: World) async {
        await lock(w)
        await run(w, seconds: PlazaGame.countdownSeconds + 0.3)
    }

    /// Every player finishes the round in play, me through the scene's own report, so the dealer scores it at its next step.
    private func finishRound(_ w: World, ms: Int = 30_000) async throws {
        let before = w.scored
        let race = try XCTUnwrap(w.c.raceScene)
        race.onRun?(PlazaRaceRun(game: w.id, round: w.round, tile: TilePoint(x: 3, y: 0), facing: .up, finishMs: ms))
        w.b.runAt(TilePoint(x: 5, y: 0), finishMs: ms + 1000)
        w.d.runAt(TilePoint(x: 7, y: 0), finishMs: ms + 2000)
        await until(w) { w.scored > before }
    }

    /// Plays to the final board: three rounds, each finished by everyone.
    private func playToTheFinal(_ w: World) async throws {
        await play(w)
        for k in 1...3 {
            try await finishRound(w)
            XCTAssertEqual(w.scored, k)
            if k < 3 { await run(w, seconds: PlazaRace.resultSeconds + PlazaGame.countdownSeconds + 0.3) }
        }
        XCTAssertNotNil(w.c.gameState?.endedAt, "test precondition: the race is over")
    }

    private func key(_ code: UInt16) -> PlazaKeyEvent { PlazaKeyEvent(keyCode: code, characters: nil, isRepeat: false, modifiers: []) }

    // MARK: the stage

    func testALockedRaceTakesThePlayersStageAndHidesTheHUD() async throws {
        let w = await world()
        await lock(w)
        let race = try XCTUnwrap(w.c.raceScene)
        XCTAssertEqual(race.course, PlazaRaceCourse.make(seed: w.seed, round: 1))
        XCTAssertEqual(w.c.hud.suppressed, Set(PlazaPanelID.stackOrder))
        let stage = try XCTUnwrap(w.c.scene).stage
        XCTAssertTrue(stage.delegate === race)
        XCTAssertEqual(Double(race.raceMilliseconds), Double(-PlazaRace.countdown), accuracy: 150)
    }

    func testAWatcherKeepsThePlaza() async throws {
        let w = await world()
        await lock(w, meJoins: false)
        XCTAssertNil(w.c.raceScene)
        XCTAssertTrue(w.c.hud.suppressed.isEmpty)
        XCTAssertTrue(try XCTUnwrap(w.c.scene).stage.delegate === w.c.scene)
        await run(w, seconds: 5)
        XCTAssertNil(w.c.raceScene, "nor later")
    }

    func testASoloRunEndsWhenATeamRaceSeatsMe() async throws {
        let w = await world()
        await lock(w, soloFirst: true)
        let team = try XCTUnwrap(w.c.raceScene)
        XCTAssertEqual(team.course, PlazaRaceCourse.make(seed: w.seed, round: 1), "the team's course, not the solo run's")
        XCTAssertNotEqual(team.course, PlazaRaceCourse.make(seed: 1, round: 1))
    }

    func testASoloRunStaysWhileNoRaceSeatsMe() async throws {
        let w = await world()
        await lock(w, meJoins: false, soloFirst: true)
        await run(w, seconds: 2)
        XCTAssertNotNil(w.c.raceScene, "a race I only watch does not end my solo run")
    }

    // MARK: rounds

    func testEachRoundRunsOnItsOwnCourseFromTheEnginesClock() async throws {
        let w = await world()
        await play(w)
        let first = try XCTUnwrap(w.c.raceScene)
        XCTAssertEqual(first.course, PlazaRaceCourse.make(seed: w.seed, round: 1))
        XCTAssertEqual(Double(first.raceMilliseconds), Double(300), accuracy: 150, "the round started at the end of the countdown")
        try await finishRound(w)
        let second = try XCTUnwrap(w.c.raceScene)
        XCTAssertEqual(second.course, PlazaRaceCourse.make(seed: w.seed, round: 2))
        XCTAssertEqual(Double(second.raceMilliseconds), Double(-8000), accuracy: 150, "5 s of result board and the 3 s countdown still to go")
        await run(w, seconds: 8.3)
        XCTAssertTrue(w.c.raceScene === second, "the same scene runs it")
        XCTAssertEqual(Double(second.raceMilliseconds), Double(300), accuracy: 150)
    }

    func testTheNextRoundsSceneIsBuiltWhenTheResultAppears() async throws {
        let w = await world()
        await play(w)
        let first = try XCTUnwrap(w.c.raceScene)
        try await finishRound(w)
        let second = try XCTUnwrap(w.c.raceScene)
        XCTAssertFalse(first === second, "built at the result, not at the countdown's end")
        XCTAssertTrue(try XCTUnwrap(w.c.scene).stage.delegate === second)
        XCTAssertLessThan(second.raceMilliseconds, -PlazaRace.countdown, "while the result board still shows")
        XCTAssertEqual(w.c.hud.suppressed, Set(PlazaPanelID.stackOrder), "the HUD stays hidden across the change")
    }

    func testTheRenderWatchdogFollowsEachRoundsScene() async throws {
        let w = await world()
        let loop = RecordingLoop()
        w.c.renderLoop = loop
        try XCTUnwrap(w.c.scene).update(0)
        await play(w)
        w.c.checkRendering()
        XCTAssertEqual(try XCTUnwrap(w.c.raceScene).updateCount, 0)
        try await finishRound(w)
        w.c.checkRendering()   // the new round's scene has no frame yet, as the old one had none
        XCTAssertEqual(loop.sets, [], "a change of scene is not a stall")
    }

    // MARK: my run and the rivals

    func testMyRunGoesOutInMyPresenceNotInMyPlazaTile() async throws {
        let w = await world()
        await play(w)
        let race = try XCTUnwrap(w.c.raceScene)
        race.stageUpdate(up)
        let presence = w.me.session.makePresence()
        XCTAssertEqual(presence.gameRun?.tile, race.runner.tile)
        XCTAssertEqual(presence.gameRun?.game, w.id)
        XCTAssertEqual(presence.gameRun?.round, 1)
        XCTAssertEqual(presence.tile, Self.plazaTile, "the plaza tile is the one from before the race")
        XCTAssertNotEqual(race.runner.tile, Self.plazaTile)
    }

    func testRivalsComeFromTheirPresence() async throws {
        let w = await world()
        await play(w)
        let race = try XCTUnwrap(w.c.raceScene)
        w.b.runAt(TilePoint(x: 4, y: 40))
        await run(w, seconds: 0.3)
        XCTAssertEqual(race.field.rivals.first { $0.id == w.b.id }?.tile, TilePoint(x: 4, y: 40))
        XCTAssertNotNil(race.field.rivals.first { $0.id == w.d.id }, "a rival with no run yet stands on its start")
        XCTAssertNotNil(race.rivalActor(w.b.id))
        w.b.runAt(TilePoint(x: 4, y: 38))
        await run(w, seconds: 0.3)
        XCTAssertEqual(race.field.rivals.first { $0.id == w.b.id }?.tile, TilePoint(x: 4, y: 38))
    }

    func testASceneTheControllerBuiltJudgesASignalAimedAtMyId() async throws {
        let w = await world()
        await play(w)
        let race = try XCTUnwrap(w.c.raceScene)
        race.stageUpdate(up)
        let mine = race.runner.tile
        let from = TilePoint(x: mine.x, y: mine.y - 1)
        w.b.runAt(from)
        await run(w, seconds: 0.3)
        race.stageUpdate(up)
        race.receive(PlazaRaceSignal(game: w.id, round: 1, action: .tackle, target: "m-me", direction: .down, tiles: 1, tile: from), from: w.b.id)
        up += 0.05
        race.stageUpdate(up)
        XCTAssertFalse(try XCTUnwrap(race.effects(nil)).bump.isHidden, "a signal that names my id is judged")
    }

    func testTheRaceClockRunsOnWhileTheWindowIsCovered() async throws {
        let w = await world()
        w.c.scene?.handleKeyDown(keyCode: 46, characters: "ㅡ", isRepeat: false)
        w.c.chooseGame(index: PlazaGameKind.allCases.firstIndex(of: .race)!)
        await sync(w)
        for n in [w.b, w.d] { n.engine.answer(join: true, now: now); n.tell() }
        await sync(w)
        now += PlazaGame.recruitSeconds
        up += PlazaGame.recruitSeconds
        await sync(w)
        XCTAssertEqual(w.c.gameState?.host, "m-me")
        let race = try XCTUnwrap(w.c.raceScene)
        w.c.setRendering(visible: false)
        await run(w, seconds: PlazaGame.countdownSeconds + 88, dt: 0.5)
        XCTAssertEqual(w.scored, 0, "not yet")
        await run(w, seconds: 3, dt: 0.5)
        XCTAssertEqual(w.scored, 1, "a covered dealer still ends the round at 90 s")
        XCTAssertFalse(w.c.raceScene === race, "and the next round's scene stands ready")
    }

    // MARK: the end

    func testTheFinalClosesAfterEightSecondsAndThePlazaIsAsBefore() async throws {
        let w = await world()
        let stage = try XCTUnwrap(w.c.scene).stage
        let children = stage.root.children, camera = stage.camera
        try await playToTheFinal(w)
        XCTAssertNotNil(w.c.raceScene, "the final board shows")
        await run(w, seconds: PlazaRace.finalSeconds - 1)
        XCTAssertNotNil(w.c.raceScene)
        await run(w, seconds: 1.3)
        XCTAssertNil(w.c.raceScene, "closed after \(PlazaRace.finalSeconds) s")
        XCTAssertTrue(w.c.hud.suppressed.isEmpty)
        XCTAssertTrue(stage.delegate === w.c.scene)
        XCTAssertTrue(stage.camera === camera)
        XCTAssertTrue(stage.root.children.elementsEqual(children, by: ===))
        XCTAssertTrue(w.c.dropsEscapeAndSpace, "a key meant for the board must not act on the plaza")
        up += PlazaWindowController.keysDroppedAfterAutoClose + 0.1
        XCTAssertFalse(w.c.dropsEscapeAndSpace)
        await run(w, seconds: 1)
        XCTAssertNil(w.c.raceScene, "it does not come back")
    }

    func testTheFinalClosesAtSpaceAndDropsNoKeys() async throws {
        let w = await world()
        try await playToTheFinal(w)
        let race = try XCTUnwrap(w.c.raceScene)
        race.stageKeyDown(key(PlazaKeyCode.space))
        XCTAssertNil(w.c.raceScene)
        XCTAssertTrue(w.c.hud.suppressed.isEmpty)
        XCTAssertFalse(w.c.dropsEscapeAndSpace, "the player closed it: nothing to drop")
    }

    func testTheFinalsSecondsCountOnlyWhileTheHUDRenders() async throws {
        let w = await world()
        try await playToTheFinal(w)
        w.c.setRendering(visible: false)
        await run(w, seconds: 20, dt: 0.5)
        XCTAssertNotNil(w.c.raceScene, "a covered window keeps its board")
        w.c.setRendering(visible: true)
        await run(w, seconds: PlazaRace.finalSeconds - 1)
        XCTAssertNotNil(w.c.raceScene)
        await run(w, seconds: 1.3)
        XCTAssertNil(w.c.raceScene)
    }

    func testNothingOfTheRaceRemainsAfterItEnds() async throws {
        let w = await world()
        try await playToTheFinal(w)
        let race = try XCTUnwrap(w.c.raceScene)
        race.stageKeyDown(key(PlazaKeyCode.escape))
        await run(w, seconds: 2)
        XCTAssertNil(w.c.raceScene)
        XCTAssertNil(w.me.session.makePresence().gameRun, "no run is left on my presence")
        XCTAssertEqual(w.me.session.makePresence().tile, Self.plazaTile)
    }

    // MARK: signals, chat, the frozen plaza and leaving

    /// Every node under the stage root except the race's own tree.
    private func plazaNodeCount(_ w: World) throws -> Int {
        let stage = try XCTUnwrap(w.c.scene).stage
        let race = w.c.raceScene
        func count(_ n: PlazaNode) -> Int { 1 + n.children.reduce(0) { $0 + count($1) } }
        return stage.root.children.filter { $0 !== race?.root }.reduce(0) { $0 + count($1) }
    }

    /// Teammate `b` stands on the tile in front of my runner, as `b`'s own presence says.
    private func putBInFrontOfMe(_ w: World, _ race: PlazaRaceScene) async -> TilePoint {
        race.stageUpdate(up)
        let mine = race.runner.tile
        let from = TilePoint(x: mine.x, y: mine.y - 1)
        w.b.runAt(from)
        await run(w, seconds: 0.3)
        race.stageUpdate(up)
        return from
    }

    func testMyMovesGoToTeammatesAsRaceSignals() async throws {
        let w = await world()
        await play(w)
        var got: [PlazaRaceSignal] = []
        w.b.session.onRace = { _, s in got.append(s) }
        let race = try XCTUnwrap(w.c.raceScene)
        _ = await putBInFrontOfMe(w, race)
        race.stageKeyDown(key(PlazaKeyCode.c))
        await settle()
        XCTAssertEqual(got.count, 1)
        XCTAssertEqual(got.first?.action, .tackle)
        XCTAssertEqual(got.first?.target, w.b.id)
        XCTAssertEqual(got.first?.game, w.id)
        XCTAssertEqual(got.first?.round, 1)
        XCTAssertEqual(got.first?.tile, race.runner.bodyTile)
    }

    func testATeammatesSignalReachesMyRunner() async throws {
        let w = await world()
        await play(w)
        w.me.session.onRace = { [c = w.c] id, s in c.showRace(from: id, s) }
        let race = try XCTUnwrap(w.c.raceScene)
        let from = await putBInFrontOfMe(w, race)
        w.b.session.sendRace(PlazaRaceSignal(game: w.id, round: 1, action: .tackle, target: "m-me", direction: .down, tiles: 1, tile: from))
        await settle()
        up += 0.05
        race.stageUpdate(up)
        XCTAssertFalse(try XCTUnwrap(race.effects(nil)).bump.isHidden, "the signal went session -> controller -> scene")
    }

    func testASwapGoesOutAndItsAnswerMovesMeThroughTheController() async throws {
        let w = await world()
        await play(w)
        w.me.session.onRace = { [c = w.c] id, s in c.showRace(from: id, s) }
        var got: [PlazaRaceSignal] = []
        w.b.session.onRace = { _, s in got.append(s) }
        let race = try XCTUnwrap(w.c.raceScene)
        let from = await putBInFrontOfMe(w, race)
        let before = race.runner.bodyTile
        race.giveItemForTesting(.swap)
        race.stageKeyDown(key(PlazaKeyCode.z))
        await settle()
        XCTAssertEqual(got.count, 1)
        XCTAssertEqual(got.first?.action, .swap)
        XCTAssertEqual(got.first?.target, w.b.id)
        XCTAssertEqual(got.first?.tile, before)
        w.b.session.sendRace(PlazaRaceSignal(game: w.id, round: 1, action: .swapReply, target: "m-me", direction: nil, tiles: nil, tile: from))
        await settle()
        XCTAssertEqual(race.runner.tile, from, "the answer moved me onto b's tile")
        XCTAssertNil(race.heldItem, "the swap is spent")
    }

    func testATeammatesSwapIsAnsweredThroughTheController() async throws {
        let w = await world()
        await play(w)
        w.me.session.onRace = { [c = w.c] id, s in c.showRace(from: id, s) }
        var got: [PlazaRaceSignal] = []
        w.b.session.onRace = { _, s in got.append(s) }
        let race = try XCTUnwrap(w.c.raceScene)
        let from = await putBInFrontOfMe(w, race)
        let before = race.runner.bodyTile
        w.b.session.sendRace(PlazaRaceSignal(game: w.id, round: 1, action: .swap, target: "m-me", direction: nil, tiles: nil, tile: from))
        await settle()
        XCTAssertEqual(got.count, 1)
        XCTAssertEqual(got.first?.action, .swapReply)
        XCTAssertEqual(got.first?.target, w.b.id)
        XCTAssertEqual(got.first?.tile, before, "the reply carries my old tile")
        XCTAssertEqual(race.runner.tile, from, "I stand on b's tile")
    }

    func testAHeldItemAndItsEffectsAreGoneInTheNextRound() async throws {
        let w = await world()
        await play(w)
        w.me.session.onRace = { [c = w.c] id, s in c.showRace(from: id, s) }
        let race = try XCTUnwrap(w.c.raceScene)
        race.stageUpdate(up)
        let tile = race.runner.tile
        w.b.session.sendRace(PlazaRaceSignal(game: w.id, round: 1, action: .roll, target: nil, direction: nil, tiles: nil, tile: TilePoint(x: tile.x, y: tile.y - 2)))
        w.b.session.sendRace(PlazaRaceSignal(game: w.id, round: 1, action: .blackout, target: nil, direction: nil, tiles: nil, tile: tile, targets: ["m-me"]))
        await settle()
        race.giveItemForTesting(.shield)   // after the blackout: a shield makes me immune to it
        race.stageKeyDown(key(PlazaKeyCode.z))
        race.giveItemForTesting(.bomb)
        up += 0.05
        race.stageUpdate(up)
        XCTAssertNotNil(race.heldItem, "precondition: an item is held")
        XCTAssertTrue(race.runner.isShielded(at: race.raceMilliseconds), "precondition: the shield is up")
        XCTAssertTrue(race.isDark, "precondition: the blackout is on")
        XCTAssertTrue(race.drops.logSprites.contains { !$0.isHidden }, "precondition: a roll is drawn")
        try await finishRound(w)
        await run(w, seconds: PlazaRace.resultSeconds + PlazaGame.countdownSeconds + 0.3)
        XCTAssertEqual(w.round, 2)
        let next = try XCTUnwrap(w.c.raceScene)
        XCTAssertFalse(next === race, "round 2 has a scene of its own")
        next.stageUpdate(up)
        XCTAssertNil(next.heldItem)
        XCTAssertFalse(next.runner.isShielded(at: next.raceMilliseconds))
        XCTAssertFalse(next.isDark)
        XCTAssertFalse(next.drops.logSprites.contains { !$0.isHidden })
        XCTAssertFalse(next.drops.bombSprites.contains { !$0.isHidden })
    }

    /// Guards "a new scene per round" (a new bag and `asked` set each round), not the round check: that has its own tests
    /// (`testASignalFromAnotherRoundOrGameOrANonPlayerIsDropped`).
    func testASwapAnswerFromTheLastRoundIsDropped() async throws {
        let w = await world()
        await play(w)
        w.me.session.onRace = { [c = w.c] id, s in c.showRace(from: id, s) }
        let race = try XCTUnwrap(w.c.raceScene)
        let from = await putBInFrontOfMe(w, race)
        race.giveItemForTesting(.swap)
        race.stageKeyDown(key(PlazaKeyCode.z))
        await settle()
        try await finishRound(w)
        await run(w, seconds: PlazaRace.resultSeconds + PlazaGame.countdownSeconds + 0.3)
        XCTAssertEqual(w.round, 2)
        let next = try XCTUnwrap(w.c.raceScene)
        next.stageUpdate(up)
        let mine = next.runner.tile
        XCTAssertNotEqual(mine, from, "precondition: the answer would move me")
        w.b.session.sendRace(PlazaRaceSignal(game: w.id, round: 1, action: .swapReply, target: "m-me", direction: nil, tiles: nil, tile: from))
        await settle()
        next.stageUpdate(up)
        XCTAssertEqual(next.runner.tile, mine)
    }

    func testASignalFromAnotherRoundOrGameOrANonPlayerIsDropped() async throws {
        let w = await world()
        await play(w)
        let race = try XCTUnwrap(w.c.raceScene)
        let from = await putBInFrontOfMe(w, race)
        func tackle(game: String? = nil, round: Int = 1) -> PlazaRaceSignal {
            PlazaRaceSignal(game: game ?? w.id, round: round, action: .tackle, target: "m-me", direction: .down, tiles: 1, tile: from)
        }
        w.c.showRace(from: w.b.id, tackle(round: 2))
        w.c.showRace(from: w.b.id, tackle(game: "other-game"))
        w.c.showRace(from: "q-stranger", tackle())
        w.d.session.updateGame(w.d.engine.state, join: nil, run: nil)   // d sits in the seats but its own presence does not say it plays
        await settle()
        w.c.showRace(from: w.d.id, tackle())
        up += 0.05
        race.stageUpdate(up)
        XCTAssertTrue(try XCTUnwrap(race.effects(nil)).bump.isHidden, "none of the four lands")
        w.c.showRace(from: w.b.id, tackle())
        up += 0.05
        race.stageUpdate(up)
        XCTAssertFalse(try XCTUnwrap(race.effects(nil)).bump.isHidden, "the same signal from a player does")
    }

    func testEnterOpensTheChatAndMyRunnerStops() async throws {
        let w = await world()
        await play(w)
        let race = try XCTUnwrap(w.c.raceScene)
        XCTAssertFalse(w.c.chatInputForTesting.isOpen)
        race.stageKeyDown(key(PlazaKeyCode.up))
        for _ in 0..<8 { up += 0.05; race.stageUpdate(up) }
        let moved = race.runner.tile
        XCTAssertNotEqual(moved, TilePoint(x: moved.x, y: race.course.startRow), "test precondition: the runner runs")
        race.stageKeyDown(key(PlazaKeyCode.returnKey))
        XCTAssertTrue(w.c.chatInputForTesting.isOpen)
        for _ in 0..<40 { up += 0.05; race.stageUpdate(up) }
        XCTAssertLessThanOrEqual(race.runner.tile.y, moved.y, "it stops where its step ends")
        let stopped = race.runner.tile
        for _ in 0..<40 { up += 0.05; race.stageUpdate(up) }
        XCTAssertEqual(race.runner.tile, stopped, "no key is held any more")
    }

    func testTypingNeverMovesTheRunner() async throws {
        let w = await world()
        await play(w)
        let race = try XCTUnwrap(w.c.raceScene)
        race.stageKeyDown(key(PlazaKeyCode.left))
        race.stageKeyDown(key(PlazaKeyCode.up))
        race.stageKeyDown(key(PlazaKeyCode.returnKey))   // the field takes the keyboard: the key-ups never arrive
        for _ in 0..<40 { up += 0.05; race.stageUpdate(up) }
        let at = race.runner.tile
        for _ in 0..<200 { up += 0.05; race.stageUpdate(up) }
        XCTAssertEqual(race.runner.tile, at)
    }

    func testARunnersLineIsABubbleOverItsRunnerAndInTheLog() async throws {
        let w = await world()
        await play(w)
        let race = try XCTUnwrap(w.c.raceScene)
        w.b.runAt(TilePoint(x: 4, y: 40))
        await run(w, seconds: 0.3)
        w.c.showChat(memberID: w.b.id, text: "달려!")
        XCTAssertTrue(try XCTUnwrap(race.rivalActor(w.b.id)).isBubbleShown, "a rival's bubble")
        XCTAssertEqual(w.c.chatLogLines.last?.text, "달려!")
        race.stageKeyDown(key(PlazaKeyCode.returnKey))
        let submit = try XCTUnwrap(w.c.chatInputForTesting.onSubmit)
        XCTAssertTrue(submit("갑니다"))
        XCTAssertTrue(try XCTUnwrap(race.runnerActor).isBubbleShown, "my own bubble over my runner")
        XCTAssertEqual(w.c.chatLogLines.last?.text, "갑니다")
    }

    func testAWatchersLineGoesOnlyToTheLog() async throws {
        let w = await world()
        await play(w)
        let race = try XCTUnwrap(w.c.raceScene)
        w.d.session.updateGame(w.d.engine.state, join: nil, run: nil)   // d says it is not in this game
        await settle()
        w.c.advanceGame()
        XCTAssertNil(race.rivalActor(w.d.id), "test precondition: d is no runner on my course")
        w.c.showChat(memberID: w.d.id, text: "구경 중")
        XCTAssertNil(race.rivalActor(w.d.id), "no bubble target was made for a watcher")
        XCTAssertEqual(w.c.chatLogLines.last?.text, "구경 중", "the line is in the log")
        XCTAssertFalse(try XCTUnwrap(w.c.scene).memberActor(w.d.id)?.isBubbleShown == nil, "d is a plaza member")
        XCTAssertEqual(try XCTUnwrap(race.runnerActor).isBubbleShown, false, "no bubble over my runner after a watcher's line")
        XCTAssertEqual(try XCTUnwrap(race.rivalActor(w.b.id)).isBubbleShown, false, "nor over a rival: the line had no runner to show on")
    }

    func testAPlazaTackleOrSnowballDuringTheRaceNeverMovesMyPlazaCharacterLater() async throws {
        let w = await world()
        let scene = try XCTUnwrap(w.c.scene)
        w.b.session.updatePlazaPosition(inPlaza: true, tile: TilePoint(x: Self.plazaTile.x + 1, y: Self.plazaTile.y), facing: .left, isWalking: false, isFlushed: false)
        await settle()
        await play(w)
        XCTAssertNotNil(w.c.raceScene)
        let before = scene.walker.tile
        w.c.showTackle(from: w.b.id, on: "m-me", tiles: 2)
        w.c.showSnowball(from: w.b.id, on: "m-me", tiles: 2, direction: .left)
        try XCTUnwrap(w.c.raceScene).stageKeyDown(key(PlazaKeyCode.escape))
        w.c.endRace()
        for k in 0..<120 { scene.update(1000 + Double(k) / 60) }
        XCTAssertEqual(scene.walker.tile, before, "the push was dropped, not queued")
    }

    func testAPullUnderDuringTheRaceIsIgnored() async throws {
        let w = await world()
        await play(w)
        let scene = try XCTUnwrap(w.c.scene)
        let before = scene.walker.tile
        w.c.showPull(from: w.b.id, on: "m-me")
        w.c.showDrag(from: w.b.id, on: "m-me", tiles: 2)
        w.c.endRace()
        for k in 0..<120 { scene.update(1000 + Double(k) / 60) }
        XCTAssertEqual(scene.walker.tile, before)
    }

    func testTeammatesEffectsDuringARaceMakeNoPlazaNodes() async throws {
        let w = await world()
        await play(w)
        let scene = try XCTUnwrap(w.c.scene)
        let before = try plazaNodeCount(w)
        w.c.showJump(memberID: w.b.id)
        w.c.showTackle(from: w.b.id, on: w.d.id, tiles: 1)
        scene.playSparkle(memberID: w.b.id)
        w.c.showFirework(memberID: w.b.id, style: nil)
        w.c.showSnowball(from: w.b.id, on: w.d.id, tiles: 2, direction: .right)
        XCTAssertEqual(try plazaNodeCount(w), before, "nothing piles up under the race")
        XCTAssertEqual(scene.dustCount, 0)
        XCTAssertEqual(scene.impactCount, 0)
        w.c.endRace()
        scene.playJump(memberID: w.b.id)
        XCTAssertGreaterThan(scene.dustCount, 0, "the effects work again after the race")
    }

    func testClosingThePlazaLeavesTheRaceAndReopeningOnlyWatches() async throws {
        let w = await world()
        await play(w)
        let seat = try XCTUnwrap(w.c.gameState?.players.firstIndex(of: "m-me"))
        w.c.handleClose()
        await settle()
        XCTAssertNil(w.c.raceScene)
        XCTAssertNil(w.me.session.makePresence().gameRun)
        XCTAssertNil(w.me.session.makePresence().gameJoin, "I left the game")
        w.c.prepareScene()
        await run(w, seconds: 1)
        XCTAssertNil(w.c.raceScene, "reopening only watches")
        w.b.runAt(TilePoint(x: 5, y: 0), finishMs: 30_000)
        w.d.runAt(TilePoint(x: 7, y: 0), finishMs: 31_000)
        await until(w) { w.scored > 0 }
        XCTAssertEqual(w.scored, 1, "the others race on")
        let marks = try XCTUnwrap(w.c.gameState?.race?.marks.first)
        XCTAssertNil(marks[seat], "my mark is nil: a leaver")
        XCTAssertNil(w.c.raceScene)
    }

    func testLosingTheConnectionEndsMyRaceWithTheBanner() async throws {
        let w = await world()
        await play(w)
        for link in w.links { hub.disconnect(link) }
        await settle()
        now += PlazaGame.isolationLimit + 1
        up += PlazaGame.isolationLimit + 1
        w.c.advanceGame()
        await settle()
        XCTAssertEqual(w.c.banner, L(.ko).plazaGameLostConnectionBanner)
        XCTAssertNil(w.c.raceScene)
        XCTAssertTrue(w.c.hud.suppressed.isEmpty)
    }

    func testARoundThatEndsWhileICoverTheWindowShowsTheNextPhaseWithNoKeyHeld() async throws {
        let w = await world()
        await play(w)
        let first = try XCTUnwrap(w.c.raceScene)
        first.stageKeyDown(key(PlazaKeyCode.up))
        w.c.setRendering(visible: false)
        try await finishRound(w)
        let second = try XCTUnwrap(w.c.raceScene)
        XCTAssertFalse(first === second)
        w.c.setRendering(visible: true)
        await run(w, seconds: PlazaRace.resultSeconds + PlazaGame.countdownSeconds + 0.3)
        let start = second.runner.tile
        for _ in 0..<60 { up += 0.05; second.stageUpdate(up) }
        XCTAssertEqual(second.runner.tile, start, "the arrow held in the old round is not held in the new one")
    }

    // MARK: fixes carried from the plaza's frozen stage

    func testASnowballInFlightWhenTheRaceStartsNeverMovesMyPlazaCharacterLater() async throws {
        let w = await world()
        let scene = try XCTUnwrap(w.c.scene)
        w.b.session.updatePlazaPosition(inPlaza: true, tile: TilePoint(x: Self.plazaTile.x + 1, y: Self.plazaTile.y), facing: .left, isWalking: false, isFlushed: false)
        await settle()
        let before = scene.walker.tile
        w.c.showSnowball(from: w.b.id, on: "m-me", tiles: 2, direction: .left)
        await play(w)
        XCTAssertNotNil(w.c.raceScene)
        w.c.endRace()
        for k in 0..<120 { scene.update(1000 + Double(k) / 60) }
        XCTAssertEqual(scene.walker.tile, before, "the flight landed when the race took the stage, and its push was dropped")
    }

    /// I am a Ditto disguised as `b`, who stands next to me, and a race has started.
    private func disguisedInARace() async throws -> World {
        let w = await world(speciesID: 132)
        w.b.session.updatePlazaPosition(inPlaza: true, tile: TilePoint(x: Self.plazaTile.x + 1, y: Self.plazaTile.y), facing: .left, isWalking: false, isFlushed: false)
        await settle()
        await run(w, seconds: 1)
        let scene = try XCTUnwrap(w.c.scene)
        for k in 0..<120 { scene.update(500 + Double(k) / 60) }
        XCTAssertEqual(scene.memberTiles[w.b.id], TilePoint(x: Self.plazaTile.x + 1, y: Self.plazaTile.y), "test precondition: b stands next to me")
        w.c.chooseMenu(.tackle, memberID: w.b.id)
        XCTAssertEqual(w.c.mimicking, w.b.id, "test precondition: I am disguised")
        await play(w)
        XCTAssertNotNil(w.c.raceScene)
        return w
    }

    func testAPlazaDragDuringTheRaceDoesNotRevealMyDisguise() async throws {
        let w = try await disguisedInARace()
        w.c.showDrag(from: w.b.id, on: "m-me", tiles: 2)
        XCTAssertEqual(w.c.mimicking, w.b.id)
    }

    func testAPlazaSnowballDuringTheRaceDoesNotRevealMyDisguise() async throws {
        let w = try await disguisedInARace()
        w.c.showSnowball(from: w.b.id, on: "m-me", tiles: 2, direction: .left)
        XCTAssertEqual(w.c.mimicking, w.b.id)
    }

    func testAPlazaTackleDuringTheRaceDoesNotRevealMyDisguise() async throws {
        let w = try await disguisedInARace()
        w.c.showTackle(from: w.b.id, on: "m-me", tiles: 2)
        XCTAssertEqual(w.c.mimicking, w.b.id)
        w.c.showMimicTackle(from: w.b.id, on: "m-me")
        XCTAssertEqual(w.c.mimicking, w.b.id, "a Ditto teammate's tackle too")
    }

    // MARK: what watchers see, the end and the dev unlock

    /// Both teammates finish the round in play with these times; the dealer scores it.
    private func finishForWatcher(_ w: World, bMs: Int = 30_000, dMs: Int = 31_000) async {
        let before = w.scored
        w.b.runAt(TilePoint(x: 5, y: 0), finishMs: bMs)
        w.d.runAt(TilePoint(x: 7, y: 0), finishMs: dMs)
        await until(w) { w.scored > before }
    }

    func testWatchersSeeTheRoundInTheRosterLineAndRings() async throws {
        let w = await world()
        let l = L(.ko)
        await lock(w, meJoins: false)
        await run(w, seconds: PlazaGame.countdownSeconds + 0.3)
        XCTAssertEqual(w.c.gameStatus, l.plazaRaceStatus(round: 1))
        XCTAssertEqual(l.plazaRaceStatus(round: 2), "장애물 달리기 진행 중 · 2라운드")
        XCTAssertEqual(Set(w.c.gameView.alive), [w.b.id, w.d.id], "the rings are the players, not me")
        XCTAssertNil(w.c.gameView.mark(of: "m-me"))
        await finishForWatcher(w)
        XCTAssertEqual(w.c.gameStatus, l.plazaRaceStatus(round: 2))
    }

    func testTheResultIsABannerForWatchersAtOnceAndForPlayersWhenTheFinalCloses() async throws {
        let l = L(.ko)
        let watcher = await world()
        await lock(watcher, meJoins: false)
        await run(watcher, seconds: PlazaGame.countdownSeconds + 0.3)
        for k in 1...3 {
            await finishForWatcher(watcher)
            if k < 3 { await run(watcher, seconds: PlazaRace.resultSeconds + PlazaGame.countdownSeconds + 0.3) }
        }
        XCTAssertNotNil(watcher.c.gameState?.endedAt, "test precondition: the race is over")
        XCTAssertEqual(watcher.c.banner, l.plazaGameWinBanner(nickname: "가", game: l.plazaRaceGameName), "at once")

        let player = await world()
        try await playToTheFinal(player)
        let win = l.plazaGameWinBanner(nickname: "나", game: l.plazaRaceGameName)
        XCTAssertNotEqual(player.c.banner, win, "the board is up: no banner yet")
        await run(player, seconds: PlazaRace.finalSeconds + 0.3)
        XCTAssertNil(player.c.raceScene)
        XCTAssertEqual(player.c.banner, win)
    }

    func testTheWinnerGetsThePartyEmote() async throws {
        let watcher = await world()
        await lock(watcher, meJoins: false)
        await run(watcher, seconds: PlazaGame.countdownSeconds + 0.3)
        for k in 1...3 {
            await finishForWatcher(watcher)
            if k < 3 { await run(watcher, seconds: PlazaRace.resultSeconds + PlazaGame.countdownSeconds + 0.3) }
        }
        let scene = try XCTUnwrap(watcher.c.scene)
        XCTAssertEqual(scene.shownEmote(memberID: watcher.b.id), .party)

        let player = await world()
        try await playToTheFinal(player)
        XCTAssertEqual(try XCTUnwrap(player.c.scene).shownEmote(memberID: nil), .party, "my own party when I win")
    }

    func testALeaverIsNeverNamedInATieOrAsTheWinner() async throws {
        let l = L(.ko)
        let w = await world()
        await play(w)
        func finish(_ d: Int) async throws {
            let before = w.scored
            let race = try XCTUnwrap(w.c.raceScene)
            race.onRun?(PlazaRaceRun(game: w.id, round: w.round, tile: TilePoint(x: 3, y: 0), facing: .up, finishMs: 30_000))
            w.b.runAt(TilePoint(x: 5, y: 0), finishMs: 30_000)
            w.d.runAt(TilePoint(x: 7, y: 0), finishMs: d)
            await until(w) { w.scored > before }
        }
        for _ in 1...2 {
            try await finish(29_000)   // d is the fastest, and so leads
            await run(w, seconds: PlazaRace.resultSeconds + PlazaGame.countdownSeconds + 0.3)
        }
        w.d.session.updatePlazaPosition(inPlaza: false, tile: nil, facing: nil, isWalking: false, isFlushed: false)   // d leaves in the last round
        await settle()
        try await finish(29_000)
        XCTAssertNotNil(w.c.gameState?.endedAt, "test precondition: the race is over")
        XCTAssertNil(w.c.gameState?.winner, "me and b are level")
        XCTAssertEqual(w.c.gameState?.race?.left.count, 1, "test precondition: d left")
        await run(w, seconds: PlazaRace.finalSeconds + 0.3)
        XCTAssertEqual(w.c.banner, l.plazaRaceTieBanner(names: ["가", "나"]))
        XCTAssertEqual(l.plazaRaceTieBanner(names: ["지아", "민수"]), "🏆 장애물 달리기 공동 1등: 지아 · 민수")
    }

    func testAFutureRaceKindSaysUpdateAndYDoesNothing() async throws {
        let w = await world()
        let l = L(.ko)
        let future = PlazaGameState(id: "a-host@9", kind: "race2", host: w.b.id, opensAt: now.timeIntervalSince1970)
        // `b` is a bare engine that steps and re-publishes its own state, so it holds the future kind and tells it through its session.
        w.b.engine.learn(future, from: w.b.id, now: now)
        w.b.session.updateGame(future, join: future.id, run: nil)
        await sync(w)
        XCTAssertEqual(w.c.gameView.card?.lines, [l.plazaGameUpdateNote])
        w.c.scene?.handleKeyDown(keyCode: yKey, characters: "ㅁ", isRepeat: false)
        await settle()
        XCTAssertNil(w.me.session.makePresence().gameJoin, "Y does nothing")
        now += PlazaGame.recruitSeconds + 1
        up += PlazaGame.recruitSeconds + 1
        await sync(w)
        XCTAssertNil(w.c.raceScene)
    }

    func testAnOrdinaryBuildOffersTheRaceInTheMenu() async throws {
        let w = await world()
        w.c.scene?.handleKeyDown(keyCode: 46, characters: "ㅡ", isRepeat: false)
        guard case .gameMenu(let menu) = w.c.overlayContent else { return XCTFail("M opens the menu") }
        XCTAssertTrue(menu.kinds.contains(.race))
    }

    // MARK: final review fixes

    func testRivalsAreDrawnWithTheirPicturesInATeamRace() async throws {
        let w = await world()
        await settle()
        await play(w)
        let race = try XCTUnwrap(w.c.raceScene)
        for _ in 0..<3 { up += 0.05; race.stageUpdate(up) }
        let actor = try XCTUnwrap(race.rivalActor(w.b.id))
        XCTAssertGreaterThan(actor.fullSpriteHeight, 0, "a rival made at the scene's birth still gets the cached picture")
    }

    func testAnEarlyEndInRoundOneShowsAFinalBoardThatNamesTheLeavers() async throws {
        let w = await world()
        await play(w)
        let race = try XCTUnwrap(w.c.raceScene)
        for n in [w.b, w.d] {
            n.engine.leave(now: now, present: [])
            n.tell()
            n.session.updatePlazaPosition(inPlaza: false, tile: nil, facing: nil, isWalking: false, isFlushed: false)
        }
        await settle()
        await until(w) { w.c.gameState?.endedAt != nil }
        XCTAssertEqual(w.scored, 0, "precondition: no round was scored")
        XCTAssertNotNil(w.c.gameState?.endedAt, "precondition: the race ended early")
        for _ in 0..<3 { up += 0.05; race.stageUpdate(up) }
        let board = try XCTUnwrap(race.hudTexts.board, "a final board says why the race stopped")
        XCTAssertEqual(board.lines.count, 4)
        XCTAssertEqual(board.lines.first, "내가 이겼어요!")
        XCTAssertEqual(board.lines.suffix(2), ["가 나감", "다 나감"])
    }

    func testAnOpenChatFieldKeepsItsFocusWhenARoundChanges() async throws {
        let shell = RecordingShell()
        let w = await world(shell: shell)
        await play(w)
        let race = try XCTUnwrap(w.c.raceScene)
        race.stageKeyDown(key(PlazaKeyCode.returnKey))
        XCTAssertTrue(w.c.chatInputForTesting.isOpen)
        try await finishRound(w)
        XCTAssertFalse(w.c.raceScene === race, "precondition: the next round's scene took the stage")
        XCTAssertTrue(w.c.chatInputForTesting.isOpen)
        XCTAssertEqual(shell.focus.last, "chat", "an open field keeps its focus")
    }

    func testAnOpenChatFieldKeepsItsFocusWhenTheFinalBoardClosesItself() async throws {
        let shell = RecordingShell()
        let w = await world(shell: shell)
        try await playToTheFinal(w)
        let race = try XCTUnwrap(w.c.raceScene)
        race.stageKeyDown(key(PlazaKeyCode.returnKey))
        XCTAssertTrue(w.c.chatInputForTesting.isOpen)
        await run(w, seconds: PlazaRace.finalSeconds + 0.3)
        XCTAssertNil(w.c.raceScene, "precondition: the board closed by itself")
        XCTAssertTrue(w.c.chatInputForTesting.isOpen)
        XCTAssertEqual(shell.focus.last, "chat", "an open field keeps its focus")
    }

    func testAPullUnderFromTheWaterBesideMeDuringTheRaceIsDroppedNotQueued() async throws {
        let bank = TilePoint(x: 31, y: 16)
        let w = await world(tile: bank)
        w.b.session.updatePlazaPosition(inPlaza: true, tile: TilePoint(x: 32, y: 16), facing: .left, isWalking: false, isFlushed: false)
        await settle()
        await play(w)
        let scene = try XCTUnwrap(w.c.scene)
        XCTAssertEqual(scene.walker.tile, bank)
        w.c.showPull(from: w.b.id, on: "m-me")
        w.c.endRace()
        for k in 0..<120 { scene.update(1000 + Double(k) / 60) }
        XCTAssertEqual(scene.walker.tile, bank, "the pull was dropped, not queued for after the race")
        // The same pull on the same bank does take me in once there is no race: the geometry is real.
        w.c.showPull(from: w.b.id, on: "m-me")
        for k in 0..<120 { scene.update(1100 + Double(k) / 60) }
        XCTAssertNotEqual(scene.walker.tile, bank, "precondition: this bank and this pond do pull")
    }
}

@MainActor final class RecordingShell: PlazaWindowShell {
    weak var events: (any PlazaWindowEvents)?
    var focus: [String] = []
    func open(stage: any PlazaStage, title: String, overlays: PlazaOverlayBindings) {}
    func bringToFront() {}
    func requestClose() {}
    func stopPresenting() {}
    func dismantle() {}
    func setTitle(_ title: String) {}
    func setTransparent(_ transparent: Bool) {}
    func setHiddenPanels(_ ids: Set<PlazaPanelID>) {}
    func focusScene() { focus.append("scene") }
    func focusChatInput() { focus.append("chat") }
    func setChatLogAboveInput(_ above: Bool) {}
    var isFrontmost: Bool { false }
    var isInLiveResize: Bool { false }
    var renderLoop: (any PlazaPausableView)? { nil }
    var diagnostics: (occlusionVisible: Bool?, isKey: Bool?) { (nil, nil) }
}
