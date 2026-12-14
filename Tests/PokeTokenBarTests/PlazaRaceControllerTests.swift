import XCTest
@testable import PokeTokenBar

private struct PictureFetcher: PlazaSpriteFetching {
    func animated(speciesID: Int, shiny: Bool, form: PokemonForm?, back: Bool) async -> [(image: PlazaImage, delay: TimeInterval)] {
        [(characterTestImage(width: 20, height: 30, opaque: [(2, 2), (17, 27)]), 0.1)]
    }
    func still(speciesID: Int, shiny: Bool, form: PokemonForm?, back: Bool) async -> PlazaImage? { nil }
    func egg() async -> PlazaImage? { characterTestImage(width: 20, height: 30, opaque: [(2, 2), (17, 27)]) }
}

/// The solo obstacle race inside the plaza's controller: it takes the stage and the HUD, gives them back, and leaves teammates alone.
@MainActor
final class PlazaRaceControllerTests: XCTestCase {
    private var hub: FakeTransportHub!
    private var dirs: [URL] = []
    private var code: TeamCode!
    private var now = Date(timeIntervalSince1970: 1_800_000_000)
    private var up: Double = 100
    private var written: [Data] = []
    private static let park: @MainActor (Duration) async -> Void = { _ in try? await Task.sleep(for: .seconds(3600)) }
    private static let pikachu = TeamMonSummary(speciesID: 25, isShiny: false, form: nil, speciesName: "Pikachu", gender: nil)

    override func setUp() async throws {
        hub = FakeTransportHub()
        var rng = SystemRandomNumberGenerator()
        code = TeamCode.generate(using: &rng)
        now = Date(timeIntervalSince1970: 1_800_000_000)
        up = 100
        written = []
    }

    override func tearDown() async throws {
        for d in dirs { try? FileManager.default.removeItem(at: d) }
        dirs = []
    }

    @MainActor private final class RecordingLoop: PlazaPausableView {
        var sets: [Bool] = []
        var isPaused = false { didSet { sets.append(isPaused) } }
    }

    @MainActor private final class Node {
        let settings: TeamSettings, session: TeamSession, transport: FakeTeamTransport
        var engine: PlazaGameEngine
        var id: String { settings.memberID }
        init(settings: TeamSettings, session: TeamSession, transport: FakeTeamTransport) {
            self.settings = settings; self.session = session; self.transport = transport
            engine = PlazaGameEngine(me: settings.memberID)
        }
        func step(_ now: Date, up: Double) {
            let members = session.members.values
            for m in members where m.inPlaza { if let j = m.gameJoin { engine.heardPlaying(j) } }
            for m in members { engine.learn(m.game, from: m.memberID, now: now) }
            let id = engine.state?.id
            engine.tick(now: now, present: Set(members.filter(\.inPlaza).map(\.memberID)),
                        joins: Set(members.filter { $0.inPlaza && id != nil && $0.gameJoin == id }.map(\.memberID)),
                        connected: !members.isEmpty, heard: Set(session.members.keys),
                        bells: Dictionary(uniqueKeysWithValues: members.filter(\.inPlaza).compactMap { m in m.gameBell.map { (m.memberID, $0) } }))
            engine.berrySeen(at: up)
            tell()
        }
        func tell() { session.updateGame(engine.state, join: engine.joined, bell: engine.berryBell) }
    }

    private func node(_ name: String, id: String) -> Node {
        let defaults = TestDefaults.make(suite: "plaza.race.\(UUID())")
        defaults.set(id, forKey: "team.memberID")
        let settings = TeamSettings(defaults: defaults)
        settings.code = code
        settings.nickname = name
        settings.isEnabled = true
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PlazaRaceControllerTests-\(UUID())")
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

    private func controller(session: TeamSession? = nil, id: String = "m-me", egg: Bool = false, input: any PlazaChatInputHost = PlazaStubChatInput(),
                            shell: PlazaHeadlessShell = PlazaHeadlessShell(), gate: SecondGate? = nil) -> PlazaWindowController {
        let prefs = PlazaPreferences(defaults: TestDefaults.make(suite: "plaza.race.prefs.\(UUID())"))
        prefs.saveLastTile(TilePoint(x: 10, y: 6))
        return PlazaWindowController(preferences: prefs, loader: PlazaCharacterLoader(fetcher: PictureFetcher()),
                                     nickname: { "나" }, memberID: { id },
                                     subject: { .init(speciesID: egg ? nil : 25, isShiny: false) },
                                     myRosterEntry: { nil }, session: session,
                                     clock: { [unowned self] in now }, uptime: { [unowned self] in up },
                                     photoWriter: { [unowned self] in written.append($0); return true },
                                     groupPhotoSleep: { _ in if let gate { await gate.sleep() } else { try? await Task.sleep(for: .seconds(3600)) } },
                                     renderCheckSleep: Self.park, focusTickSleep: Self.park,
                                     dittoLoopSleep: ParkedDitto.loopSleep, dittoSeed: { ParkedDitto.seed },
                                     isFrontmost: { true }, shell: shell, chatInput: input)
    }

    private func settle() async { for _ in 0..<30 { await Task.yield() } }

    private func key(_ code: UInt16) -> PlazaKeyEvent { PlazaKeyEvent(keyCode: code, characters: nil, isRepeat: false, modifiers: []) }

    /// Frames of the race at `ms` of its own clock (negative: the countdown).
    private func frame(_ race: PlazaRaceScene, startedAt start: Double, ms: Int) {
        up = start + Double(ms + PlazaRace.countdown) / 1000
        race.stageUpdate(up)
    }

    private func opened(egg: Bool = false) -> PlazaWindowController {
        let c = controller(egg: egg)
        c.prepareScene()
        return c
    }

    // MARK: the stage and the HUD

    func testASoloRaceHidesTheHUDAndEscBringsThePlazaBack() async throws {
        let c = opened()
        let stage = try XCTUnwrap(c.scene).stage
        let before = stage.root.children, camera = stage.camera
        c.startSoloRace(seed: 1)
        let race = try XCTUnwrap(c.raceScene)
        XCTAssertEqual(c.hud.suppressed, Set(PlazaPanelID.stackOrder))
        XCTAssertTrue(stage.delegate === race)
        XCTAssertTrue(stage.camera === race.camera)

        race.stageKeyDown(key(PlazaKeyCode.escape))
        XCTAssertNil(c.raceScene)
        XCTAssertTrue(c.hud.suppressed.isEmpty)
        XCTAssertTrue(stage.delegate === c.scene)
        XCTAssertTrue(stage.camera === camera)
        XCTAssertTrue(stage.root.children.elementsEqual(before, by: ===))
        c.endSoloRace()   // nothing running: nothing happens
        XCTAssertNil(c.raceScene)
    }

    func testTheRenderWatchdogFollowsTheRace() async throws {
        let c = opened()
        let loop = RecordingLoop()
        c.renderLoop = loop
        let plaza = try XCTUnwrap(c.scene)
        plaza.update(0)
        c.checkRendering()
        c.startSoloRace(seed: 1)
        let race = try XCTUnwrap(c.raceScene)
        let start = up   // the race's clock starts with its countdown
        c.checkRendering()                                  // the owner changed: the count starts afresh
        for k in 1...3 {
            frame(race, startedAt: start, ms: -3000 + k * 100)
            c.checkRendering()
        }
        XCTAssertEqual(loop.sets, [], "frames reached the race, not the plaza: the render loop is left alone")
        c.checkRendering()                                  // a look without a frame since the last one
        XCTAssertEqual(loop.sets, [true, false], "without frames it is woken")
    }

    func testClosingTheWindowEndsTheRace() async throws {
        let c = controller()
        c.show()
        let old = try XCTUnwrap(c.scene)
        c.startSoloRace(seed: 1)
        XCTAssertNotNil(c.raceScene)
        c.handleClose()
        XCTAssertNil(c.raceScene)
        XCTAssertNil(c.scene)
        XCTAssertTrue(c.hud.suppressed.isEmpty)
        XCTAssertTrue(old.stage.delegate === old, "the plaza had its stage back before it went")

        c.show()
        let fresh = try XCTUnwrap(c.scene)
        XCTAssertTrue(fresh !== old)
        XCTAssertTrue(fresh.stage.delegate === fresh)
        XCTAssertNil(c.raceScene)
        XCTAssertTrue(c.hud.suppressed.isEmpty)
        c.handleClose()
    }

    func testHidingTheWindowReleasesTheRacesKeys() async throws {
        let c = opened()
        c.startSoloRace(seed: 1)
        let race = try XCTUnwrap(c.raceScene)
        let start = up   // the race's clock starts with its countdown
        let home = race.runner.tile
        race.stageKeyDown(key(PlazaKeyCode.up))
        c.setRendering(visible: false)   // the key-up that comes now is lost
        c.setRendering(visible: true)
        for ms in stride(from: -3000, through: 600, by: 20) { frame(race, startedAt: start, ms: ms) }
        XCTAssertEqual(race.runner.tile, home)
    }

    // MARK: the picture

    func testTheFramesLoadedBeforeAndAfterTheRaceStartsReachIt() async throws {
        let c = opened()
        await c.refreshCharacter()
        c.startSoloRace(seed: 1)
        let race = try XCTUnwrap(c.raceScene)
        XCTAssertGreaterThan(race.runnerActor.fullSpriteHeight, 0, "loaded before the race")
        c.endSoloRace()

        let late = opened()
        late.startSoloRace(seed: 1)
        let second = try XCTUnwrap(late.raceScene)
        XCTAssertEqual(second.runnerActor.fullSpriteHeight, 0, "no picture yet")
        await late.refreshCharacter()
        XCTAssertGreaterThan(second.runnerActor.fullSpriteHeight, 0, "handed to the running race")
    }

    func testAnEggAndALateArrivingPictureStillRace() async throws {
        let c = opened(egg: true)
        c.startSoloRace(seed: 1)
        let race = try XCTUnwrap(c.raceScene)
        let start = up   // the race's clock starts with its countdown
        let home = race.runner.tile
        race.stageKeyDown(key(PlazaKeyCode.up))
        for ms in stride(from: -3000, through: 600, by: 20) { frame(race, startedAt: start, ms: ms) }
        XCTAssertNotEqual(race.runner.tile, home, "an egg runs too")
        await c.refreshCharacter()
        XCTAssertGreaterThan(race.runnerActor.fullSpriteHeight, 0)
        XCTAssertNotNil(c.raceScene)
    }

    // MARK: starting

    func testStartingTwiceEndsTheFirstRace() async throws {
        let c = opened()
        let stage = try XCTUnwrap(c.scene).stage
        let plazaChildren = stage.root.children.count
        c.startSoloRace(seed: 1)
        let first = try XCTUnwrap(c.raceScene)
        c.startSoloRace(seed: 2)
        let second = try XCTUnwrap(c.raceScene)
        XCTAssertTrue(first !== second)
        XCTAssertNil(first.root.parent, "the first race left the stage")
        XCTAssertEqual(stage.root.children.count, plazaChildren + 1)
        XCTAssertTrue(stage.delegate === second)
        XCTAssertEqual(c.hud.suppressed, Set(PlazaPanelID.stackOrder))
        second.stageKeyDown(key(PlazaKeyCode.escape))
        XCTAssertEqual(stage.root.children.count, plazaChildren)
        XCTAssertTrue(c.hud.suppressed.isEmpty)
    }

    func testNothingStartsWithoutAScene() async {
        let c = controller()
        c.startSoloRace(seed: 1)
        XCTAssertNil(c.raceScene)
        XCTAssertTrue(c.hud.suppressed.isEmpty)
    }

    func testSpaceRunsTheSameCourseAndNTakesAnother() async throws {
        let c = opened()
        c.startSoloRace(seed: 77)
        let first = try XCTUnwrap(c.raceScene)
        first.stageKeyDown(key(PlazaKeyCode.space))
        let again = try XCTUnwrap(c.raceScene)
        XCTAssertTrue(again !== first)
        XCTAssertEqual(again.course, PlazaRaceCourse.make(seed: 77, round: 1))
        XCTAssertEqual(c.hud.suppressed, Set(PlazaPanelID.stackOrder))
        again.stageKeyDown(key(PlazaKeyCode.n))
        let fresh = try XCTUnwrap(c.raceScene)
        XCTAssertTrue(fresh !== again)
        XCTAssertNil(again.root.parent)
        fresh.onCloseRequest?()   // what the plaza's own Command+W does: the window closes
    }

    func testARaceOverAnOverlayAChatFieldAndPhotoModeLeavesThePlazaAsItWas() async throws {
        let input = PlazaStubChatInput()
        let c = controller(input: input)
        c.prepareScene()
        let scene = try XCTUnwrap(c.scene)
        scene.handleKeyDown(keyCode: 46, characters: "ㅁ", isRepeat: false)   // M: the game menu
        if case .gameMenu = c.overlayContent {} else { XCTFail("test precondition: M opened the game menu") }
        input.open()
        c.startSoloRace(seed: 1)
        XCTAssertEqual(c.overlayContent, .none)
        XCTAssertFalse(input.isOpen)
        c.endSoloRace()
        XCTAssertEqual(c.overlayContent, .none)
        XCTAssertTrue(c.hud.suppressed.isEmpty)

        scene.enterPhotoMode()
        XCTAssertTrue(c.isPhotoMode)
        c.startSoloRace(seed: 1)
        XCTAssertFalse(c.isPhotoMode)
        XCTAssertFalse(c.overlayIsPhotoMode)
        c.endSoloRace()
        XCTAssertFalse(c.isPhotoMode)
        XCTAssertTrue(c.hud.suppressed.isEmpty)
    }

    // MARK: teammates

    private struct World { let c: PlazaWindowController, me: Node, b: Node, d: Node }

    private func world() async -> World {
        let me = node("나", id: "m-me"), b = node("가", id: "a-host"), d = node("다", id: "z-last")
        let c = controller(session: me.session, id: me.id)
        c.prepareScene()
        hub.connect(me.transport, to: b.transport)
        hub.connect(me.transport, to: d.transport)
        hub.connect(b.transport, to: d.transport)
        await settle()
        for (i, o) in [b, d].enumerated() {
            o.session.updatePlazaPosition(inPlaza: true, tile: TilePoint(x: 11 + i, y: 6), facing: .left, isWalking: false, isFlushed: false)
        }
        await settle()
        return World(c: c, me: me, b: b, d: d)
    }

    private func run(_ w: World, seconds: Double) async {
        for _ in 0..<Int(seconds * 10) {
            now += 0.1
            up += 0.1
            w.b.step(now, up: up + 7000)
            w.d.step(now, up: up + 9000)
            await settle()
            w.c.advanceGame()
            await settle()
        }
    }

    /// The host opens a berry five; `meJoins` answers the invitation before the table locks.
    private func openGame(_ w: World, meJoins: Bool) async {
        w.b.engine.makeSeed = { 1 }
        w.b.engine.drawPlayers = { joiners, _ in joiners.sorted() }
        XCTAssertTrue(w.b.engine.open(.berry, now: now))
        await run(w, seconds: 0.6)
        if meJoins { w.c.gameAction("join") }
        await settle()
        w.d.step(now, up: up + 9000)
        w.d.engine.answer(join: true, now: now)
        w.d.tell()
        await run(w, seconds: 0.6)
    }

    func testNothingIsSentToTeammates() async throws {
        let w = await world()
        let before = w.me.transport.sent.count
        let tile = w.b.session.members[w.me.id]?.tile
        w.c.startSoloRace(seed: 1)
        let race = try XCTUnwrap(w.c.raceScene)
        let start = up   // the race's clock starts with its countdown
        race.stageKeyDown(key(PlazaKeyCode.up))
        for ms in stride(from: -3000, through: 1500, by: 20) { frame(race, startedAt: start, ms: ms) }
        XCTAssertNotEqual(race.runner.tile.y, race.course.startRow, "the runner ran")
        await settle()
        XCTAssertEqual(w.me.transport.sent.count, before, "during the race")
        race.stageKeyDown(key(PlazaKeyCode.escape))
        await settle()
        XCTAssertEqual(w.me.transport.sent.count, before, "after it")
        XCTAssertEqual(w.b.session.members[w.me.id]?.tile, tile, "teammates still see me where I was")
    }

    func testATeammatesGameThatSeatsMeEndsTheRace() async throws {
        let w = await world()
        await openGame(w, meJoins: true)
        w.c.startSoloRace(seed: 1)
        XCTAssertNotNil(w.c.raceScene)
        await run(w, seconds: PlazaGame.recruitSeconds + 1)
        XCTAssertNotNil(w.c.gameState?.berry, "test precondition: the game locked")
        XCTAssertNil(w.c.raceScene, "the table opened and the race ended")
        XCTAssertEqual(w.c.overlayContent, .berryTable)
        let stage = try XCTUnwrap(w.c.scene).stage
        XCTAssertTrue(stage.delegate === w.c.scene)
        XCTAssertFalse(w.c.hud.suppressed.contains(.berryTable))
    }

    func testATeammatesGameIAmNotInGoesOnUnseen() async throws {
        let w = await world()
        await openGame(w, meJoins: false)
        w.c.startSoloRace(seed: 1)
        let race = try XCTUnwrap(w.c.raceScene)
        await run(w, seconds: PlazaGame.recruitSeconds + 1)
        XCTAssertNotNil(w.c.gameState?.berry, "test precondition: the game locked")
        XCTAssertTrue(w.c.raceScene === race)
        XCTAssertEqual(w.c.overlayContent, .none)
        XCTAssertEqual(w.c.hud.suppressed, Set(PlazaPanelID.stackOrder), "the HUD stays hidden")
        XCTAssertTrue(try XCTUnwrap(w.c.scene).stage.delegate === race)
    }

    func testARaceOverAnOpenTableClosesItAndTheTableStaysClosed() async throws {
        let w = await world()
        await openGame(w, meJoins: true)
        await run(w, seconds: PlazaGame.recruitSeconds + 1)
        XCTAssertTrue(w.c.isBerryTableOpen, "test precondition")
        w.c.startSoloRace(seed: 1)
        XCTAssertEqual(w.c.overlayContent, .none)
        XCTAssertEqual(w.c.hud.suppressed, Set(PlazaPanelID.stackOrder))
        try XCTUnwrap(w.c.raceScene).stageKeyDown(key(PlazaKeyCode.escape))
        await run(w, seconds: 1)
        XCTAssertNil(w.c.raceScene)
        XCTAssertFalse(w.c.isBerryTableOpen, "the table does not reopen for the game it was closed for")
        XCTAssertTrue(w.c.hud.suppressed.isEmpty)
        XCTAssertNotNil(w.c.gameState, "the game goes on")
    }

    // MARK: group photo

    private func tick(_ gate: SecondGate) async {
        for _ in 0..<50 where gate.count == 0 { await Task.yield() }
        gate.tick()
        for _ in 0..<30 { await Task.yield() }
    }

    func testATeammatesGroupPhotoDuringARaceIsIgnored() async throws {
        let gate = SecondGate()
        let c = controller(gate: gate)
        c.prepareScene()
        let scene = try XCTUnwrap(c.scene)
        c.startSoloRace(seed: 1)
        c.showGroupPhoto(from: "someone")
        XCTAssertNil(c.countdown)
        for _ in 0..<5 { await tick(gate) }
        XCTAssertFalse(scene.isShutterFlashing, "no flash on the frozen plaza")
        XCTAssertTrue(written.isEmpty)
        try XCTUnwrap(c.raceScene).stageKeyDown(key(PlazaKeyCode.escape))
        XCTAssertFalse(c.isPhotoMode)
        XCTAssertNil(c.countdown)
        XCTAssertFalse(scene.isShutterFlashing)
        XCTAssertTrue(written.isEmpty)
    }

    func testACountdownUnderWayWhenTheRaceStartsIsDropped() async throws {
        let gate = SecondGate()
        let c = controller(gate: gate)
        c.prepareScene()
        let scene = try XCTUnwrap(c.scene)
        scene.enterPhotoMode()
        c.showGroupPhoto(from: "someone")
        XCTAssertNotNil(c.countdown, "test precondition")
        await tick(gate)
        c.startSoloRace(seed: 1)
        XCTAssertNil(c.countdown, "no countdown pill left behind")
        for _ in 0..<5 { await tick(gate) }
        XCTAssertTrue(written.isEmpty, "no photo")
        XCTAssertFalse(scene.isShutterFlashing)
        try XCTUnwrap(c.raceScene).stageKeyDown(key(PlazaKeyCode.escape))
        XCTAssertFalse(c.isPhotoMode)
        XCTAssertNil(c.countdown)
        XCTAssertTrue(written.isEmpty)
        XCTAssertFalse(scene.isShutterFlashing)
    }

    func testResigningKeyReleasesTheRacesKeys() async throws {
        let c = opened()
        c.startSoloRace(seed: 1)
        let race = try XCTUnwrap(c.raceScene)
        let start = up
        let home = race.runner.tile
        race.stageKeyDown(key(PlazaKeyCode.up))
        c.handleResignKey()
        for ms in stride(from: -3000, through: 600, by: 20) { frame(race, startedAt: start, ms: ms) }
        XCTAssertEqual(race.runner.tile, home)
    }

    // MARK: the Windows selftest's fixture race

    private static let fixtureSeed: UInt64 = 7
    private func fixtureRival(_ i: Int, tile: TilePoint, stunned: Bool = false) -> PlazaRaceRival {
        PlazaRaceRival(id: "fixture-\(i)", seat: i, nickname: "Fixture \(i)", color: PlazaColor(hex: 0x80B0FF),
                       run: PlazaRaceRun(game: PlazaWindowController.raceFixtureGame, round: 1, tile: tile, facing: .up, stunned: stunned ? true : nil))
    }

    /// Sequence step 1: three rivals on and ahead of their start tiles, me with a big log.
    private func startFixture(_ c: PlazaWindowController) throws -> PlazaRaceScene {
        let row = PlazaRaceCourse.make(seed: Self.fixtureSeed, round: 1).startRow
        func start(_ seat: Int, ahead: Int) -> TilePoint {
            let t = PlazaRace.startTile(seat: seat, of: 4, row: row)
            return TilePoint(x: t.x, y: t.y - ahead)
        }
        c.startRaceFixtureForTesting(seed: Self.fixtureSeed, rivals: [fixtureRival(1, tile: start(1, ahead: 0)),
                                                                      fixtureRival(2, tile: start(2, ahead: 2), stunned: true),
                                                                      fixtureRival(3, tile: start(3, ahead: 4))])
        let race = try XCTUnwrap(c.raceScene)
        race.giveItemForTesting(.bigLog)
        var block = PlazaBitmap(width: 28, height: 32)
        for y in 2..<30 { for x in 3..<25 { block[x, y] = PlazaRGBA(r: 200, g: 80, b: 80, a: 255) } }
        let frames = PlazaCharacterFrames(front: [PlazaFrame(image: PlazaImage(bitmap: block), delay: 0.2)],
                                          back: [PlazaFrame(image: PlazaImage(bitmap: block), delay: 0.2)])
        race.setCharacter(frames)
        for i in 1...3 { race.setRivalFrames("fixture-\(i)", frames) }
        return race
    }

    /// Frames at 60 Hz on the injected uptime.
    private func pumpRace(_ c: PlazaWindowController, _ seconds: Double) {
        for _ in 0..<Int((seconds * 60).rounded()) {
            up += 1.0 / 60
            c.raceScene?.stageUpdate(up)
        }
    }

    private func hold(_ c: PlazaWindowController, _ code: UInt16, _ seconds: Double, repeats: Bool = false) {
        guard let race = c.raceScene else { return }
        race.stageKeyDown(key(code))
        var left = seconds
        while left > 0.0001 {
            let step = min(repeats ? 0.05 : seconds, left)
            pumpRace(c, step)
            left -= step
            if repeats, left > 0.0001 { race.stageKeyDown(PlazaKeyEvent(keyCode: code, characters: nil, isRepeat: true, modifiers: [])) }
        }
        race.stageKeyUp(keyCode: code)
    }

    private func setRivalsAhead(_ c: PlazaWindowController, _ race: PlazaRaceScene, tiles: [TilePoint]) {
        race.setRivals((0..<3).map { fixtureRival($0 + 1, tile: tiles[$0]) })
    }

    func testTheRaceFixtureRunsAsATeamRaceThatSendsNothing() async throws {
        let w = await world()
        let before = w.me.transport.sent.count
        let stage = try XCTUnwrap(w.c.scene).stage
        weak var weakRace: PlazaRaceScene?
        do {
        let race = try startFixture(w.c)
        weakRace = race
        XCTAssertTrue(w.c.isRacing)
        XCTAssertTrue(stage.delegate === w.c.raceScene)
        XCTAssertEqual(race.heldItem, .bigLog)
        let start = race.runner.tile
        race.stageKeyDown(key(PlazaKeyCode.up))   // from the first frame: there is no countdown
        pumpRace(w.c, 0.3)
        race.stageKeyUp(keyCode: PlazaKeyCode.up)
        XCTAssertLessThan(race.runner.tile.y, start.y, "the runner ran at once")
        pumpRace(w.c, 0.4)

        await run(w, seconds: 40)
        XCTAssertTrue(w.c.raceScene === race, "game steps leave the fixture alone")

        // C next to a rival
        let me = race.runner.tile
        race.setRivals([fixtureRival(1, tile: TilePoint(x: me.x + 1, y: me.y))])
        up += 0.1; race.stageUpdate(up)
        race.stageKeyDown(key(PlazaKeyCode.right)); pumpRace(w.c, 0.1); race.stageKeyUp(keyCode: PlazaKeyCode.right)
        pumpRace(w.c, 1.5)
        let sent = w.me.transport.sent.count
        XCTAssertNil(race.onSignal, "no hook reaches the session")
        race.stageKeyDown(key(PlazaKeyCode.c))
        race.stageKeyUp(keyCode: PlazaKeyCode.c)
        pumpRace(w.c, 0.1)
        await settle()
        XCTAssertEqual(w.me.transport.sent.count, sent)
        XCTAssertEqual(sent, before, "nothing was sent since the fixture began")
        XCTAssertNil(w.me.session.makePresence().gameRun)

        // the way out
        w.c.endRace()
        }
        pumpRace(w.c, 0.3)
        XCTAssertFalse(w.c.isRacing)
        XCTAssertTrue(stage.delegate === w.c.scene)
        XCTAssertNil(weakRace, "the race's scene is released")
        XCTAssertTrue(w.c.hud.suppressed.isEmpty)
    }

    func testTheFixturesKeysReachTheRacesOwnGuards() async throws {
        let c = opened()
        let race = try startFixture(c)
        setRivalsAhead(c, race, tiles: (0..<3).map { TilePoint(x: 2 + 4 * $0, y: race.runner.tile.y - 10) })
        pumpRace(c, 0.3)
        var log: [String] = []
        for (code, name, dx, dy) in [(PlazaKeyCode.up, "up", 0, -1), (PlazaKeyCode.down, "down", 0, 1),
                                     (PlazaKeyCode.left, "left", -1, 0), (PlazaKeyCode.right, "right", 1, 0)] {
            let from = race.runner.tile
            hold(c, code, 0.3)
            let moved = race.runner.tile
            XCTAssertTrue((moved.x - from.x) * dx + (moved.y - from.y) * dy >= 1, "\(name) moved a tile: \(from) -> \(moved)")
            pumpRace(c, 0.25)
            let stopped = race.runner.tile
            pumpRace(c, 0.4)
            XCTAssertEqual(race.runner.tile, stopped, "\(name) stopped after the release")
            log.append("\(name) \(from)->\(moved)")
        }

        let me = race.runner.tile
        race.setRivals([fixtureRival(1, tile: TilePoint(x: me.x + 1, y: me.y)), fixtureRival(2, tile: TilePoint(x: 0, y: me.y - 10)),
                        fixtureRival(3, tile: TilePoint(x: 13, y: me.y - 10))])
        pumpRace(c, 1.5)
        var actions: [PlazaRaceSignal.Action] = []
        race.onSignal = { actions.append($0.action) }
        hold(c, PlazaKeyCode.c, 0.05); pumpRace(c, 0.4)
        hold(c, PlazaKeyCode.c, 0.9, repeats: true); pumpRace(c, 0.4)
        hold(c, PlazaKeyCode.v, 0.05); pumpRace(c, 0.4)
        hold(c, PlazaKeyCode.space, 0.05); pumpRace(c, 0.4)   // the fixture's big log
        hold(c, PlazaKeyCode.space, 0.05); pumpRace(c, 0.4)   // no item now: nothing (Space overtook before the rework)
        hold(c, PlazaKeyCode.z, 0.05)
        XCTAssertTrue(race.isAirborneForTesting(), "Z jumps")
        pumpRace(c, 0.8)
        race.giveItemForTesting(.bigLog)
        hold(c, PlazaKeyCode.space, 0.05); pumpRace(c, 0.4)
        XCTAssertEqual(actions, [.tackle, .tackle, .hit, .bigLog, .bigLog], log.joined(separator: "; "))
        XCTAssertNil(race.heldItem)
    }
}
