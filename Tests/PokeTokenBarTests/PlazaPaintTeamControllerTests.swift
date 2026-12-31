import XCTest
@testable import PokeTokenBar

private struct PaintTeamPictureFetcher: PlazaSpriteFetching {
    func animated(speciesID: Int, shiny: Bool, form: PokemonForm?, back: Bool) async -> [(image: PlazaImage, delay: TimeInterval)] {
        [(characterTestImage(width: 20, height: 30, opaque: [(2, 2), (17, 27)]), 0.1)]
    }
    func still(speciesID: Int, shiny: Bool, form: PokemonForm?, back: Bool) async -> PlazaImage? { nil }
    func egg() async -> PlazaImage? { characterTestImage(width: 20, height: 30, opaque: [(2, 2), (17, 27)]) }
}

/// The paint game in the plaza's controller: my plaza is a real controller, the teammates are bare sessions each driving its own engine and
/// sending its own notes, as their own plazas would. The host (the first teammate) deals. Same world as `PlazaFlagTeamControllerTests`.
@MainActor
final class PlazaPaintTeamControllerTests: XCTestCase {
    private var hub: FakeTransportHub!
    private var dirs: [URL] = []
    private var code: TeamCode!
    private var now = Date(timeIntervalSince1970: 1_800_000_000)
    private var up: Double = 100
    private let yKey: UInt16 = 16, mKey: UInt16 = 46, zKey: UInt16 = 6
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

    @MainActor final class Node {
        let settings: TeamSettings, session: TeamSession, transport: FakeTeamTransport
        var engine: PlazaGameEngine
        /// Every paint note this teammate's Mac received, with its sender.
        var heard: [(from: String, note: PlazaPaintNote)] = []
        var id: String { settings.memberID }
        init(settings: TeamSettings, session: TeamSession, transport: FakeTeamTransport) {
            self.settings = settings; self.session = session; self.transport = transport
            engine = PlazaGameEngine(me: settings.memberID)
            engine.paintUnlocked = true
        }

        func step(_ now: Date) {
            let members = session.members.values
            for m in members where m.inPlaza { if let j = m.gameJoin { engine.heardPlaying(j) } }
            for m in members { engine.learn(m.game, from: m.memberID, now: now) }
            let id = engine.state?.id
            engine.tick(now: now, present: Set(members.filter(\.inPlaza).map(\.memberID)),
                        joins: Set(members.filter { $0.inPlaza && id != nil && $0.gameJoin == id }.map(\.memberID)),
                        connected: !members.isEmpty, heard: Set(session.members.keys))
            session.updateGame(engine.state, join: engine.joined)
            for note in engine.paintOutbox(now: now) { session.sendPaint(note) }
        }
    }

    private func node(_ name: String, id: String) -> Node {
        let defaults = TestDefaults.make(suite: "plaza.paintteam.\(UUID())")
        defaults.set(id, forKey: "team.memberID")
        let settings = TeamSettings(defaults: defaults)
        settings.code = code
        settings.nickname = name
        settings.isEnabled = true
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PlazaPaintTeamControllerTests-\(UUID())")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        dirs.append(dir)
        let feed = TeamFeedStore(fileURL: dir.appendingPathComponent("team-feed.json"), myMemberID: settings.memberID)
        let transport = hub.makeTransport()
        let session = TeamSession(settings: settings, feed: feed, transport: transport,
                                  profileProvider: { TeamMemberProfile(memberID: settings.memberID, nickname: name, current: Self.pikachu, dex: []) },
                                  clock: { [unowned self] in now })
        session.updateCharacter(Self.pikachu)
        session.applySettings()
        let n = Node(settings: settings, session: session, transport: transport)
        session.onPaint = { [unowned n] from, note in
            n.heard.append((from, note))
            n.engine.paintHeard(note, from: from, now: self.now)
        }
        return n
    }

    @MainActor struct World {
        let c: PlazaWindowController, me: Node, b: Node, d: Node
        var seat: Int { c.gameState?.players.firstIndex(of: me.id) ?? -1 }
        var bSeat: Int { c.gameState?.players.firstIndex(of: b.id) ?? -1 }
        var dSeat: Int { c.gameState?.players.firstIndex(of: d.id) ?? -1 }
    }

    private func controller(_ me: Node, start: TilePoint) -> PlazaWindowController {
        let prefs = PlazaPreferences(defaults: TestDefaults.make(suite: "plaza.paintteam.prefs.\(UUID())"))
        prefs.saveLastTile(start)
        let c = PlazaWindowController(preferences: prefs, loader: PlazaCharacterLoader(fetcher: PaintTeamPictureFetcher()),
                                      nickname: { "나" }, memberID: { me.settings.memberID },
                                      subject: { .init(speciesID: 25, isShiny: false) },
                                      myRosterEntry: { nil }, session: me.session,
                                      clock: { [unowned self] in now }, uptime: { [unowned self] in up },
                                      bannerSleep: Self.park,
                                      renderCheckSleep: Self.park, focusTickSleep: Self.park,
                                      dittoLoopSleep: ParkedDitto.loopSleep, dittoSeed: { ParkedDitto.seed },
                                      shell: PlazaHeadlessShell(), chatInput: PlazaStubChatInput())
        c.paintUnlocked = true
        return c
    }

    private func settle() async { for _ in 0..<30 { await Task.yield() } }

    private func world(start: TilePoint = plazaTile) async -> World {
        let me = node("나", id: "m-me"), b = node("가", id: "a-host"), d = node("다", id: "z-last")
        let c = controller(me, start: start)
        me.session.onPaint = { [c] id, n in c.showPaint(from: id, n) }
        c.prepareScene()
        hub.connect(me.transport, to: b.transport)
        hub.connect(me.transport, to: d.transport)
        hub.connect(b.transport, to: d.transport)
        await settle()
        for (i, o) in [me, b, d].enumerated() {
            o.session.updatePlazaPosition(inPlaza: true, tile: i == 0 ? start : TilePoint(x: 30 + 2 * i, y: 6), facing: .left, isWalking: false, isFlushed: false)
        }
        await settle()
        return World(c: c, me: me, b: b, d: d)
    }

    private func step(_ w: World, _ dt: Double = 0.1, frames: Bool = true) async {
        now += dt
        up += dt
        w.b.step(now)
        w.d.step(now)
        await settle()
        w.c.advanceGame()
        await settle()
        if frames { w.c.scene?.update(up) }
    }

    private func run(_ w: World, seconds: Double, dt: Double = 0.1, frames: Bool = true) async {
        for _ in 0..<Int((seconds / dt).rounded()) { await step(w, dt, frames: frames) }
    }

    @discardableResult
    private func until(_ w: World, limit: Int = 900, dt: Double = 0.1, frames: Bool = true, _ done: () -> Bool) async -> Bool {
        for _ in 0..<limit {
            if done() { return true }
            await step(w, dt, frames: frames)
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

    /// The host opens a paint game, I join (or decline), d joins, the lobby closes and the game is locked. The 3-2-1 has just begun for me.
    private func lock(_ w: World, meJoins: Bool = true) async {
        w.b.engine.makeSeed = { 348 }
        XCTAssertTrue(w.b.engine.open(.paint, now: now))
        await sync(w)
        if meJoins { w.c.scene?.handleKeyDown(keyCode: yKey, characters: "ㅁ", isRepeat: false) }
        await settle()
        w.d.step(now)
        w.d.engine.answer(join: true, now: now)
        w.d.session.updateGame(w.d.engine.state, join: w.d.engine.joined)
        await sync(w)
        now += PlazaGame.recruitSeconds
        up += PlazaGame.recruitSeconds
        await sync(w)
        XCTAssertNotNil(w.c.gameState?.paint, "test precondition: the game is locked")
    }

    /// Runs until my play clock reads zero (the countdown is over).
    private func beginPlay(_ w: World) async {
        await until(w) { (w.c.paintBoardForTesting != nil) && now >= (w.b.engine.paintPlayStart(now: now) ?? .distantFuture) }
        await run(w, seconds: 0.5)
    }

    private func cell(_ t: TilePoint) -> Int? { PlazaPaint.cell(t).flatMap { PlazaPaint.paintable[$0] ? $0 : nil } }

    // MARK: what I report

    func testMyStepsGoOutAsNotes() async throws {
        let w = await world()
        await lock(w)
        XCTAssertTrue(w.c.isPaintPlaying, "test precondition")
        await beginPlay(w)
        let scene = try XCTUnwrap(w.c.scene)
        let from = scene.walker.tile
        scene.handleKeyDown(keyCode: PlazaKeyCode.left, characters: nil, isRepeat: false)
        await run(w, seconds: 0.6)
        scene.handleKeyUp(keyCode: PlazaKeyCode.left)
        await run(w, seconds: 1)
        XCTAssertNotEqual(scene.walker.tile, from, "test precondition: I walked")
        let sent = w.b.heard.filter { $0.from == w.me.id && $0.note.op == .steps }.flatMap { $0.note.cells ?? [] }
        let walked = (min(scene.walker.tile.x, from.x)...max(scene.walker.tile.x, from.x)).compactMap { cell(TilePoint(x: $0, y: from.y)) }
        XCTAssertFalse(walked.isEmpty)
        XCTAssertTrue(Set(walked).isSubset(of: Set(sent)), "every paintable tile I crossed went out: \(walked) in \(sent)")
        XCTAssertEqual(w.b.engine.paintBoard?.owners[walked[0]], UInt8(w.seat), "and the teammate's board paints it mine")
    }

    func testTheTileIStandOnIsPaintedWhenPlayBegins() async throws {
        let w = await world()
        await lock(w)
        let stand = try XCTUnwrap(cell(Self.plazaTile), "test precondition: my tile takes paint")
        XCTAssertEqual(w.c.paintBoardForTesting?.owners[stand], PlazaPaintBoard.unpainted, "nothing yet during the countdown")
        await beginPlay(w)
        XCTAssertEqual(w.c.paintBoardForTesting?.owners[stand], UInt8(w.seat))
        let sent = w.b.heard.filter { $0.from == w.me.id }.flatMap { $0.note.cells ?? [] }
        XCTAssertTrue(sent.contains(stand), "and a note carries it")
    }

    // MARK: what I hear

    func testATeammatesStepsPaintMyBoard() async throws {
        let w = await world()
        await lock(w)
        await beginPlay(w)
        let cells = Array((0..<PlazaPaint.cellCount).filter { PlazaPaint.paintable[$0] }.dropFirst(500).prefix(3))
        w.d.engine.paintStepped(cells.map(PlazaPaint.tile(ofCell:)), now: now)
        await run(w, seconds: 1)
        XCTAssertEqual(cells.map { w.c.paintBoardForTesting?.owners[$0] }, Array(repeating: UInt8(w.dSeat), count: 3))
    }

    func testATeammatesPositionAlonePaintsNothing() async throws {
        let w = await world()
        await lock(w)
        await beginPlay(w)
        let before = w.c.paintBoardForTesting?.owners.filter { $0 == UInt8(w.dSeat) }.count
        let mineBefore = w.c.paintBoardForTesting?.owners.filter { $0 == UInt8(w.seat) }.count
        for x in 31...36 {
            w.d.session.updatePlazaPosition(inPlaza: true, tile: TilePoint(x: x, y: 6), facing: .right, isWalking: true, isFlushed: false)
            await run(w, seconds: 0.3)
        }
        XCTAssertEqual(w.c.paintBoardForTesting?.owners.filter { $0 == UInt8(w.dSeat) }.count, before, "a walking presence is no paint")
        XCTAssertEqual(before, 0)
        XCTAssertEqual(w.c.paintBoardForTesting?.owners.filter { $0 == UInt8(w.seat) }.count, mineBefore, "and none of it became mine")
    }

    func testAWatchersPlazaFollowsTheDealersMap() async throws {
        let w = await world()
        await lock(w, meJoins: false)
        XCTAssertFalse(w.c.isPaintPlaying, "test precondition: I declined")
        await until(w) { now >= (w.b.engine.paintPlayStart(now: now) ?? .distantFuture) }
        let cells = Array((0..<PlazaPaint.cellCount).filter { PlazaPaint.paintable[$0] }.dropFirst(200).prefix(4))
        w.b.engine.paintStepped(cells.map(PlazaPaint.tile(ofCell:)), now: now)
        await run(w, seconds: 5)
        let theirs = try XCTUnwrap(w.b.engine.paintBoard)
        XCTAssertEqual(theirs.owners.filter { $0 != PlazaPaintBoard.unpainted }.count, 4, "test precondition")
        XCTAssertEqual(w.c.paintBoardForTesting?.owners, theirs.owners)
    }

    func testANoteHeardWhileThePlazaIsClosedGoesNowhere() async throws {
        let w = await world()
        await lock(w)
        await beginPlay(w)
        w.c.handleClose()
        await settle()
        XCTAssertNil(w.c.scene, "test precondition: the plaza is closed")
        let held = try XCTUnwrap(w.c.paintBoardForTesting, "test precondition: the engine still holds the board")
        let cell = try XCTUnwrap((0..<PlazaPaint.cellCount).first { PlazaPaint.paintable[$0] && held.owners[$0] == PlazaPaintBoard.unpainted })
        w.c.showPaint(from: w.d.id, .steps(game: try XCTUnwrap(w.c.gameState?.id), PlazaPaintBatch(seq: 1, cells: [cell])))
        XCTAssertEqual(w.c.paintBoardForTesting?.owners[cell], PlazaPaintBoard.unpainted, "a closed plaza follows no game")
    }

    // MARK: what the game takes from me

    func testCampfireFocusIsRefusedWhileIPlay() async throws {
        let w = await world()
        await lock(w)
        await beginPlay(w)
        w.c.startFocus(minutes: 25)
        XCTAssertFalse(w.c.isFocusing)
        await until(w, dt: 0.5, frames: false) { w.c.gameState?.endedAt != nil }
        await run(w, seconds: 1)
        XCTAssertNotNil(w.c.gameState?.endedAt, "test precondition: the game ended")
        XCTAssertFalse(w.c.isPaintPlaying)
        w.c.startFocus(minutes: 25)
        XCTAssertTrue(w.c.isFocusing, "after the end the fire works again")
    }

    func testDivingStaysRefusedWhileIPlay() async throws {
        let map = PlazaMapData.map
        let shore = try XCTUnwrap((1..<map.width).lazy.flatMap { x in (0..<map.height).lazy.map { TilePoint(x: x, y: $0) } }
            .first { map.isHotSpring($0) && map.isWalkable(TilePoint(x: $0.x - 1, y: $0.y)) }.map { TilePoint(x: $0.x - 1, y: $0.y) })
        let w = await world(start: shore)
        await lock(w)
        await beginPlay(w)
        let scene = try XCTUnwrap(w.c.scene)
        scene.face(.right)
        w.c.scene?.handleKeyDown(keyCode: zKey, characters: "ㅋ", isRepeat: false)
        await run(w, seconds: 1.5)
        XCTAssertTrue(scene.isMeInWater, "jumping into water is allowed")
        now += 1
        w.c.scene?.handleKeyDown(keyCode: zKey, characters: "ㅋ", isRepeat: false)
        XCTAssertFalse(scene.isDiving)
        XCTAssertEqual(w.c.banner, L(.ko).plazaGameNoDive)
    }

    // MARK: what stays hidden

    func testTheMenuHasNoPaintRowUnlessUnlocked() async throws {
        let w = await world()
        w.c.paintUnlocked = false
        w.c.scene?.handleKeyDown(keyCode: mKey, characters: "ㅡ", isRepeat: false)
        guard case .gameMenu(let locked) = w.c.overlayContent else { return XCTFail("no menu") }
        XCTAssertFalse(locked.kinds.contains(.paint))
        w.c.scene?.handleKeyDown(keyCode: PlazaKeyCode.escape, characters: nil, isRepeat: false)
        XCTAssertEqual(w.c.overlayContent, .none)
        w.c.paintUnlocked = true
        w.c.scene?.handleKeyDown(keyCode: mKey, characters: "ㅡ", isRepeat: false)
        guard case .gameMenu(let open) = w.c.overlayContent else { return XCTFail("no menu") }
        XCTAssertTrue(open.kinds.contains(.paint))
    }

    func testNothingIsRecordedWithoutAPaintGame() async throws {
        let w = await world()
        XCTAssertNil(w.c.scene?.onEnteredTiles, "no game at all")
        w.b.engine.makeSeed = { 7 }
        XCTAssertTrue(w.b.engine.open(.bomb, now: now))
        await sync(w)
        w.c.scene?.handleKeyDown(keyCode: yKey, characters: "ㅁ", isRepeat: false)
        await sync(w)
        now += PlazaGame.recruitSeconds
        await sync(w)
        XCTAssertNotNil(w.c.gameState?.bomb, "test precondition: a bomb game runs and I play it")
        XCTAssertTrue(w.c.gameJoined == w.c.gameState?.id)
        XCTAssertNil(w.c.scene?.onEnteredTiles)
        XCTAssertFalse(w.c.scene?.walker.tracksEntered ?? true)
    }
}
