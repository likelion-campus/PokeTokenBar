import XCTest
@testable import PokeTokenBar

/// Holds every picture request until `open()`.
@MainActor private final class PictureGate {
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var isOpen = false
    func wait() async { if !isOpen { await withCheckedContinuation { waiting.append($0) } } }
    func open() { isOpen = true; waiting.forEach { $0.resume() }; waiting = [] }
}

/// The species a fetcher was asked for.
@MainActor private final class AskedSpecies { var ids: Set<Int> = [] }

private struct FlagPictureFetcher: PlazaSpriteFetching {
    var missing: Set<Int> = []
    var gate: PictureGate?
    var asked: AskedSpecies?
    private func image() -> PlazaImage { characterTestImage(width: 20, height: 30, opaque: [(2, 2), (17, 27)]) }
    func animated(speciesID: Int, shiny: Bool, form: PokemonForm?, back: Bool) async -> [(image: PlazaImage, delay: TimeInterval)] {
        asked?.ids.insert(speciesID)
        await gate?.wait()
        return missing.contains(speciesID) ? [] : [(image(), 0.1)]
    }
    func still(speciesID: Int, shiny: Bool, form: PokemonForm?, back: Bool) async -> PlazaImage? {
        asked?.ids.insert(speciesID)
        await gate?.wait()
        return missing.contains(speciesID) ? nil : image()
    }
    func egg() async -> PlazaImage? { image() }
}

/// The solo flag game inside the plaza's controller: it takes the camera, the keys and the HUD, sends nothing, and gives everything back.
@MainActor
final class PlazaFlagControllerTests: XCTestCase {
    private var hub: FakeTransportHub!
    private var dirs: [URL] = []
    private var code: TeamCode!
    private var now = Date(timeIntervalSince1970: 1_800_000_000)
    private var up: Double = 100
    private var frameTime: Double = 1
    private static let park: @MainActor (Duration) async -> Void = { _ in try? await Task.sleep(for: .seconds(3600)) }
    private static let pikachu = TeamMonSummary(speciesID: 25, isShiny: false, form: nil, speciesName: "Pikachu", gender: nil)

    override func setUp() async throws {
        hub = FakeTransportHub()
        var rng = SystemRandomNumberGenerator()
        code = TeamCode.generate(using: &rng)
        now = Date(timeIntervalSince1970: 1_800_000_000)
        up = 100
        frameTime = 1
    }

    override func tearDown() async throws {
        for d in dirs { try? FileManager.default.removeItem(at: d) }
        dirs = []
    }

    @MainActor private final class Node {
        let settings: TeamSettings, session: TeamSession, transport: FakeTeamTransport
        var id: String { settings.memberID }
        init(settings: TeamSettings, session: TeamSession, transport: FakeTeamTransport) {
            self.settings = settings; self.session = session; self.transport = transport
        }
    }

    private func node(_ name: String, id: String) -> Node {
        let defaults = TestDefaults.make(suite: "plaza.flag.\(UUID())")
        defaults.set(id, forKey: "team.memberID")
        let settings = TeamSettings(defaults: defaults)
        settings.code = code
        settings.nickname = name
        settings.isEnabled = true
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PlazaFlagControllerTests-\(UUID())")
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

    private func controller(session: TeamSession? = nil, id: String = "m-me", egg: Bool = false, fetcher: FlagPictureFetcher = FlagPictureFetcher(),
                            input: any PlazaChatInputHost = PlazaStubChatInput(), shell: any PlazaWindowShell = PlazaHeadlessShell()) -> PlazaWindowController {
        let prefs = PlazaPreferences(defaults: TestDefaults.make(suite: "plaza.flag.prefs.\(UUID())"))
        prefs.saveLastTile(TilePoint(x: 10, y: 6))
        return PlazaWindowController(preferences: prefs, loader: PlazaCharacterLoader(fetcher: fetcher),
                                     nickname: { "나" }, memberID: { id },
                                     subject: { .init(speciesID: egg ? nil : 25, isShiny: false) },
                                     myRosterEntry: { nil }, session: session,
                                     clock: { [unowned self] in now }, uptime: { [unowned self] in up },
                                     bannerSleep: Self.park,
                                     renderCheckSleep: Self.park, focusTickSleep: Self.park,
                                     dittoLoopSleep: ParkedDitto.loopSleep, dittoSeed: { ParkedDitto.seed },
                                     isFrontmost: { true }, shell: shell, chatInput: input)
    }

    private func settle() async { for _ in 0..<30 { await Task.yield() } }

    private func opened(egg: Bool = false, fetcher: FlagPictureFetcher = FlagPictureFetcher()) -> PlazaWindowController {
        let c = controller(egg: egg, fetcher: fetcher)
        c.prepareScene()
        return c
    }

    private var gameStart: Double = 0
    private func start(_ c: PlazaWindowController, seed: UInt64 = 7) {
        gameStart = up
        c.startFlagSolo(seed: seed)
    }

    /// A frame at `ms` of the game's clock.
    private func at(_ c: PlazaWindowController, _ ms: Int) {
        up = gameStart + Double(ms + PlazaFlag.countdown) / 1000
        frameTime += 0.05
        c.scene?.update(frameTime)
    }

    /// Frames every 50 ms from `from` until `done`, at most to 150 s. Returns the last ms.
    @discardableResult
    private func drive(_ c: PlazaWindowController, from: Int = -3000, until done: () -> Bool) -> Int {
        var ms = from
        while ms < 150_000, !done() { at(c, ms); ms += 50 }
        return ms
    }

    private func key(_ code: UInt16, _ c: PlazaWindowController, modifiers: PlazaModifiers = []) {
        c.scene?.handleKeyDown(keyCode: code, characters: nil, isRepeat: false, modifiers: modifiers)
    }

    private func status(round: Int, remaining n: Int) -> String { L(.ko).plazaFlagStatus(round: round, remaining: n) }

    private struct World { let c: PlazaWindowController, me: Node, b: Node }

    private func world() async -> World {
        let me = node("나", id: "m-me"), b = node("가", id: "a-host")
        let c = controller(session: me.session, id: me.id)
        c.prepareScene()
        hub.connect(me.transport, to: b.transport)
        await settle()
        for (i, o) in [me, b].enumerated() {
            o.session.updatePlazaPosition(inPlaza: true, tile: TilePoint(x: 10 + i, y: 6), facing: .left, isWalking: false, isFlushed: false)
        }
        await settle()
        return World(c: c, me: me, b: b)
    }

    func testStartFlagSoloSeatsMeHidesTheGuideAndShowsTheLine() async throws {
        let c = opened()
        start(c)
        XCTAssertNotNil(c.flagPlay)
        XCTAssertEqual(c.hud.suppressed, [.shortcuts])
        XCTAssertEqual(c.hint, status(round: 1, remaining: 8))
        XCTAssertEqual(c.scene?.walker.tile, PlazaFlagLayout.seats(8)[PlazaFlagPlay.soloSeat])
    }

    func testPicturesArriveForTheCallerAndTheBots() async throws {
        let c = opened()
        start(c)
        await settle()
        let play = try XCTUnwrap(c.flagPlay)
        XCTAssertGreaterThan(play.show.caller.fullSpriteHeight, 0)
        let bots = play.seats.indices.filter { $0 != play.me }
        XCTAssertEqual(bots.count, 7)
        for i in bots { XCTAssertGreaterThan(try XCTUnwrap(play.show.actor(i)).fullSpriteHeight, 0, play.seats[i].name) }
    }

    /// The Windows selftest's sequence (`plazaFlagChecks`): given pictures, the capture, the arrows, the end.
    func testTheSelftestSequenceRunsTheSoloTryWithGivenPictures() async throws {
        let asked = AskedSpecies()
        let me = node("나", id: "m-me"), b = node("가", id: "a-host")
        let c = controller(session: me.session, id: me.id, fetcher: FlagPictureFetcher(asked: asked))
        c.prepareScene()
        hub.connect(me.transport, to: b.transport)
        await settle()
        let scene = try XCTUnwrap(c.scene)
        let block = characterFrames()
        let zoomBefore = scene.zoom

        // 1. Start: every picture is the given one; the caller holds up flags[0].
        gameStart = up
        c.startFlagSolo(seed: 7, pictures: block)
        await settle()
        let play = try XCTUnwrap(c.flagPlay)
        let round = play.rounds[0]
        let sentBefore = me.transport.sent.count
        drive(c) { play.gameMilliseconds >= round.showAt + round.up / 2 }
        XCTAssertEqual(play.show.shown(seat: nil), round.flags[0])
        XCTAssertGreaterThan(play.show.caller.fullSpriteHeight, 0)
        for i in play.seats.indices where i != play.me { XCTAssertGreaterThan(try XCTUnwrap(play.show.actor(i)).fullSpriteHeight, 0, play.seats[i].name) }
        XCTAssertTrue(asked.ids.isDisjoint(with: [122, 4, 7, 94, 133, 1, 39]), "the loader was never asked for the caller or the bots: \(asked.ids)")

        // 2. Arrows: blue is ←, white is →; they press and do not walk.
        let tile = scene.walker.tile
        drive(c, from: play.gameMilliseconds) { play.gameMilliseconds >= round.inputAt + 100 }
        for side in round.flags {
            key(side == .blue ? PlazaKeyCode.left : PlazaKeyCode.right, c)
            at(c, play.gameMilliseconds + 150)
        }
        XCTAssertEqual(play.runs[PlazaFlagPlay.soloSeat]?.presses[0].map(\.side), round.flags)
        XCTAssertEqual(scene.walker.tile, tile)
        XCTAssertEqual(me.transport.sent.count, sentBefore, "nothing was sent")

        // 3. End: the plaza has its camera, keys and zoom back.
        c.endFlagGame()
        XCTAssertNil(c.flagPlay)
        XCTAssertNil(scene.keyFilter)
        XCTAssertNil(scene.onFrame)
        XCTAssertNil(scene.cameraFocus)
        XCTAssertEqual(scene.zoom, zoomBefore)
    }

    private func characterFrames() -> PlazaCharacterFrames {
        let frame = PlazaFrame(image: characterTestImage(width: 20, height: 30, opaque: [(2, 2), (17, 27)]), delay: 0.2)
        return PlazaCharacterFrames(front: [frame], back: [frame])
    }

    func testWithoutMrMimeTheGameStillRuns() async throws {
        let c = opened(fetcher: FlagPictureFetcher(missing: [122]))
        start(c)
        await settle()
        let play = try XCTUnwrap(c.flagPlay)
        XCTAssertTrue(play.show.caller.worldNodes.allSatisfy { $0.parent == nil }, "the caller is not attached")
        for i in play.seats.indices where i != play.me { XCTAssertGreaterThan(try XCTUnwrap(play.show.actor(i)).fullSpriteHeight, 0) }
        at(c, play.rounds[0].deadline)
        XCTAssertTrue(try XCTUnwrap(c.scene).myActor.greyed, "silence in round 1 still judges me")
    }

    func testALatePictureAfterTheEndAddsNothing() async throws {
        let gate = PictureGate()
        let c = opened(fetcher: FlagPictureFetcher(gate: gate))
        let scene = try XCTUnwrap(c.scene)
        let before = scene.root.children, camera = scene.stage.camera?.children ?? []
        start(c)
        let play = try XCTUnwrap(c.flagPlay)
        c.endFlagGame()
        gate.open()
        await settle()
        XCTAssertTrue(scene.root.children.elementsEqual(before, by: ===))
        XCTAssertTrue((scene.stage.camera?.children ?? []).elementsEqual(camera, by: ===))
        XCTAssertTrue(play.show.caller.worldNodes.allSatisfy { $0.parent == nil })
    }

    func testAnEggCannotStartIt() async {
        let c = opened(egg: true)
        let tile = c.scene?.walker.tile
        start(c)
        XCTAssertNil(c.flagPlay)
        XCTAssertEqual(c.scene?.walker.tile, tile)
        XCTAssertTrue(c.hud.suppressed.isEmpty)
    }

    /// A teammate right beside my seat tackles me; where I end up.
    private func tackled(game: Bool) async -> (before: TilePoint, after: TilePoint) {
        let w = await world()
        let scene = w.c.scene!
        let seat = PlazaFlagLayout.seats(8)[3]
        if game { start(w.c) } else { scene.sit(at: PlazaCampfire.Seat(tile: seat, facing: .up)) }
        let beside = TilePoint(x: seat.x - 1, y: seat.y)
        w.b.session.updatePlazaPosition(inPlaza: true, tile: beside, facing: .right, isWalking: false, isFlushed: false)
        for _ in 0..<40 where scene.memberTiles[w.b.id] != beside { await settle() }
        XCTAssertEqual(scene.memberTiles[w.b.id], beside, "test precondition: the plaza sees the teammate")
        let before = scene.walker.tile
        w.c.showTackle(from: w.b.id, on: w.me.id)
        for i in 1...20 { scene.update(Double(i) * 0.05) }
        let after = scene.walker.tile
        w.c.handleClose()
        return (before, after)
    }

    func testATeammatesTackleDoesNotMoveMe() async {
        let control = await tackled(game: false)
        XCTAssertNotEqual(control.after, control.before, "control: without the game the tackle moves me")
        let game = await tackled(game: true)
        XCTAssertEqual(game.after, game.before)
    }

    /// I click a faraway teammate in the roster from my seat; where I end up.
    private func clicked(game: Bool) async -> (before: TilePoint, after: TilePoint) {
        let w = await world()
        let scene = w.c.scene!
        let seat = PlazaFlagLayout.seats(8)[3]
        if game { start(w.c) } else { scene.sit(at: PlazaCampfire.Seat(tile: seat, facing: .up)) }
        let far = TilePoint(x: 30, y: 8)
        w.b.session.updatePlazaPosition(inPlaza: true, tile: far, facing: .left, isWalking: false, isFlushed: false)
        for _ in 0..<40 where scene.memberTiles[w.b.id] != far { await settle() }
        XCTAssertEqual(scene.memberTiles[w.b.id], far, "test precondition: the plaza sees the teammate")
        let before = scene.walker.tile
        w.c.walkToMember(w.b.id)
        for i in 1...60 { scene.update(Double(i) / 30) }
        let after = scene.walker.tile
        w.c.handleClose()
        return (before, after)
    }

    func testARosterClickDoesNotWalkMeAway() async {
        let control = await clicked(game: false)
        XCTAssertNotEqual(control.after, control.before, "control: without the game the click walks me")
        let game = await clicked(game: true)
        XCTAssertEqual(game.after, game.before)
    }

    func testNothingIsSentDuringTheSoloTry() async throws {
        let w = await world()
        let before = w.me.transport.sent.count
        let tile = w.b.session.members[w.me.id]?.tile
        start(w.c)
        let c = w.c
        let ms = drive(c) { c.banner != nil }
        XCTAssertLessThan(ms, 150_000, "test precondition: the game ended")
        await settle()
        XCTAssertEqual(w.me.transport.sent.count, before, "through the frames to the end banner")
        XCTAssertEqual(w.b.session.members[w.me.id]?.tile, tile, "teammates still see me where I was")
        c.endFlagGame()
        await settle()
        let seen = try XCTUnwrap(w.b.session.members[w.me.id])
        XCTAssertEqual(seen.tile, PlazaFlagLayout.seats(8)[3])
        XCTAssertNil(seen.game)
        XCTAssertNil(seen.gameJoin)
    }

    func testTheEndBannerLastsFiveSecondsAndTheEndRestores() async throws {
        let c = opened()
        let scene = try XCTUnwrap(c.scene)
        scene.size = CGSize(width: 1600, height: 1000)
        scene.zoom = 3
        start(c)
        XCTAssertEqual(scene.zoom, 2)
        let ms = drive(c) { c.banner != nil }
        let banner = try XCTUnwrap(c.banner)
        XCTAssertTrue(banner == L(.ko).plazaFlagDraw || banner.hasSuffix("승리!"), banner)
        XCTAssertNotNil(c.flagPlay)
        XCTAssertNil(c.hint, "the status line is over")
        for t in stride(from: ms, to: ms + 4900, by: 50) { at(c, t) }
        XCTAssertNotNil(c.flagPlay, "not before the five seconds")
        for t in stride(from: ms + 4900, through: ms + 5200, by: 50) { at(c, t) }
        XCTAssertNil(c.flagPlay)
        XCTAssertTrue(c.hud.suppressed.isEmpty)
        XCTAssertEqual(scene.zoom, 3)
    }

    func testClosingTheWindowEndsTheGame() async throws {
        let c = opened()
        let before = try XCTUnwrap(c.scene).zoom
        start(c)
        XCTAssertNotNil(c.flagPlay)
        c.handleClose()
        XCTAssertNil(c.flagPlay)
        XCTAssertTrue(c.hud.suppressed.isEmpty)
        c.prepareScene()
        let scene = try XCTUnwrap(c.scene)
        XCTAssertNil(scene.keyFilter)
        XCTAssertNil(scene.onFrame)
        XCTAssertNil(scene.cameraFocus)
        XCTAssertEqual(scene.zoom, before)
        let tile = scene.walker.tile
        key(PlazaKeyCode.left, c)
        for i in 1...30 { scene.update(Double(i) / 30) }
        XCTAssertNotEqual(scene.walker.tile, tile, "arrows walk again")
    }

    func testAResizeKeepsTheRowInViewAndTheEndRestoresTheOldZoom() async throws {
        let c = opened()
        let scene = try XCTUnwrap(c.scene)
        scene.size = CGSize(width: 1600, height: 1000)
        scene.zoom = 3
        start(c)
        XCTAssertEqual(scene.zoom, 2)
        scene.size = CGSize(width: 600, height: 372)
        at(c, 0)
        XCTAssertEqual(scene.zoom, 1)
        XCTAssertEqual(scene.cameraFocus, PlazaFlagLayout.view(players: 8, viewport: CGSize(width: 600, height: 372)).focus)
        c.endFlagGame()
        XCTAssertEqual(scene.zoom, 3)
        XCTAssertNil(scene.cameraFocus)
    }

    func testTypingInTheChatFieldLetsRoundsRunAndTheEndKeepsItsFocus() async throws {
        let input = PlazaStubChatInput(), shell = RecordingShell()
        let c = controller(input: input, shell: shell)
        c.prepareScene()
        start(c)
        let play = try XCTUnwrap(c.flagPlay)
        key(PlazaKeyCode.returnKey, c)
        XCTAssertTrue(input.isOpen, "test precondition: Return opened the field")
        shell.focus.removeAll()
        at(c, play.rounds[0].deadline)
        XCTAssertTrue(try XCTUnwrap(c.scene).myActor.greyed, "silence in the field is late")
        let ms = drive(c, from: play.rounds[0].deadline) { c.banner != nil }
        for t in stride(from: ms, through: ms + 5200, by: 50) { at(c, t) }
        XCTAssertNil(c.flagPlay)
        XCTAssertTrue(input.isOpen)
        XCTAssertFalse(shell.focus.contains("scene"), "the open field keeps the keyboard")
    }

    func testStartingFromPhotoModeOrAFocusSeatsMe() async throws {
        let c = opened()
        let scene = try XCTUnwrap(c.scene)
        scene.enterPhotoMode()
        XCTAssertTrue(c.isPhotoMode)
        start(c)
        XCTAssertFalse(c.isPhotoMode)
        XCTAssertEqual(scene.walker.tile, PlazaFlagLayout.seats(8)[3])
        c.endFlagGame()

        c.startFocus(minutes: 25)
        XCTAssertTrue(c.isFocusing)
        start(c)
        XCTAssertFalse(c.isFocusing, "a focus ends silently")
        XCTAssertNotNil(c.flagPlay)
        XCTAssertEqual(scene.walker.tile, PlazaFlagLayout.seats(8)[3])
    }

    func testAFocusAndASoloRaceCannotStartDuringTheGame() async throws {
        let c = opened()
        let scene = try XCTUnwrap(c.scene)
        start(c)
        c.startFocus(minutes: 25)
        XCTAssertFalse(c.isFocusing)
        XCTAssertEqual(scene.walker.tile, PlazaFlagLayout.seats(8)[3])
        c.startSoloRace(seed: 1)
        XCTAssertNil(c.raceScene)
        XCTAssertNotNil(c.flagPlay)
        c.endFlagGame()
        c.startFocus(minutes: 25)
        XCTAssertTrue(c.isFocusing, "control: the guard is only for the game")
    }

    func testTheEndPutsTheMinimapBackOnTheCamera() async throws {
        let c = opened()
        let scene = try XCTUnwrap(c.scene)
        scene.size = CGSize(width: 1600, height: 1000)
        scene.zoom = 2
        start(c)
        XCTAssertEqual(scene.zoom, 2, "test precondition: the zoom does not change, so only the camera moves back")
        at(c, 0)
        c.endFlagGame()
        XCTAssertEqual(c.minimapView, scene.visibleWorldRect)
    }

    /// A teammate in the spring pulls me from the reachable seat 6; where I end up.
    private func pulled(game: Bool) async -> (before: TilePoint, after: TilePoint) {
        let w = await world()
        let scene = w.c.scene!
        let seat = PlazaFlagLayout.seats(8)[6]
        if game { start(w.c) }
        scene.sit(at: PlazaCampfire.Seat(tile: seat, facing: .right))
        let spring = TilePoint(x: 32, y: 16)
        w.b.session.updatePlazaPosition(inPlaza: true, tile: spring, facing: .left, isWalking: false, isFlushed: false)
        for _ in 0..<40 where scene.memberTiles[w.b.id] != spring { await settle() }
        XCTAssertEqual(scene.memberTiles[w.b.id], spring, "test precondition: the plaza sees the teammate")
        let before = scene.walker.tile
        w.c.showPull(from: w.b.id, on: w.me.id)
        for i in 1...120 { scene.update(Double(i) / 60) }
        let after = scene.walker.tile
        w.c.handleClose()
        return (before, after)
    }

    func testAPullUnderOnTheSeatBesideTheHotSpringIsIgnored() async {
        let map = PlazaMapData.map
        XCTAssertEqual(PlazaFlagLayout.seats(8)[6], TilePoint(x: 29, y: 16))
        let drag = PlazaPullUnder.drag(victim: TilePoint(x: 29, y: 16), puller: TilePoint(x: 32, y: 16), isWater: map.isWater, isWalkable: map.isWalkable)
        XCTAssertEqual(drag?.direction, .right)
        XCTAssertEqual(drag?.tiles, 3)
        let control = await pulled(game: false)
        XCTAssertNotEqual(control.after, control.before, "control: without the game the pull takes me into the spring")
        let game = await pulled(game: true)
        XCTAssertEqual(game.after, game.before)
    }
}
