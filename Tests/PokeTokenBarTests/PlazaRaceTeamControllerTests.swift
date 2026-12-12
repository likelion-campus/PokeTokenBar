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
            engine.racesUnlocked = true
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

    private func controller(_ me: Node) -> PlazaWindowController {
        let prefs = PlazaPreferences(defaults: TestDefaults.make(suite: "plaza.raceteam.prefs.\(UUID())"))
        prefs.saveLastTile(Self.plazaTile)
        return PlazaWindowController(preferences: prefs, loader: PlazaCharacterLoader(fetcher: TeamPictureFetcher()),
                                     nickname: { "나" }, memberID: { me.settings.memberID },
                                     subject: { .init(speciesID: 25, isShiny: false) },
                                     myRosterEntry: { nil }, session: me.session,
                                     clock: { [unowned self] in now }, uptime: { [unowned self] in up },
                                     renderCheckSleep: Self.park, focusTickSleep: Self.park,
                                     dittoLoopSleep: ParkedDitto.loopSleep, dittoSeed: { ParkedDitto.seed },
                                     shell: PlazaHeadlessShell(), chatInput: PlazaStubChatInput())
    }

    private func settle() async { for _ in 0..<30 { await Task.yield() } }

    private func world() async -> World {
        let me = node("나", id: "m-me"), b = node("가", id: "a-host"), d = node("다", id: "z-last")
        let c = controller(me)
        c.racesUnlocked = true
        c.prepareScene()
        let links = [hub.connect(me.transport, to: b.transport), hub.connect(me.transport, to: d.transport)]
        hub.connect(b.transport, to: d.transport)
        await settle()
        for (i, o) in [me, b, d].enumerated() {
            o.session.updatePlazaPosition(inPlaza: true, tile: i == 0 ? Self.plazaTile : TilePoint(x: 11 + i, y: 6), facing: .left, isWalking: false, isFlushed: false)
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
        w.c.hostGameForTesting(.race, seed: 348)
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
}
