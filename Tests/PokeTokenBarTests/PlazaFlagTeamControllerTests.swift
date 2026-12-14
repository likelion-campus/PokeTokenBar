import XCTest
@testable import PokeTokenBar

private struct FlagTeamPictureFetcher: PlazaSpriteFetching {
    func animated(speciesID: Int, shiny: Bool, form: PokemonForm?, back: Bool) async -> [(image: PlazaImage, delay: TimeInterval)] {
        [(characterTestImage(width: 20, height: 30, opaque: [(2, 2), (17, 27)]), 0.1)]
    }
    func still(speciesID: Int, shiny: Bool, form: PokemonForm?, back: Bool) async -> PlazaImage? { nil }
    func egg() async -> PlazaImage? { characterTestImage(width: 20, height: 30, opaque: [(2, 2), (17, 27)]) }
}

/// A team flag game in the plaza's controller: my plaza is a real controller, the teammates are bare sessions each driving its own engine and
/// publishing its own report, as their own plazas would. The host (the first teammate) deals. Same world as `PlazaRaceTeamControllerTests`.
@MainActor
final class PlazaFlagTeamControllerTests: XCTestCase {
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

    @MainActor final class Node {
        let settings: TeamSettings, session: TeamSession, transport: FakeTeamTransport
        var engine: PlazaGameEngine
        /// This Mac's wall clock runs this far ahead of the test's.
        var skew: Double = 0
        /// A muted node tells nobody: a test sends its presence by hand.
        var muted = false
        var id: String { settings.memberID }
        init(settings: TeamSettings, session: TeamSession, transport: FakeTeamTransport) {
            self.settings = settings; self.session = session; self.transport = transport
            engine = PlazaGameEngine(me: settings.memberID)
        }

        func step(_ now: Date) {
            let t = now.addingTimeInterval(skew)
            let members = session.members.values
            for m in members where m.inPlaza { if let j = m.gameJoin { engine.heardPlaying(j) } }
            for m in members { engine.learn(m.game, from: m.memberID, now: t) }
            let id = engine.state?.id
            engine.tick(now: t, present: Set(members.filter(\.inPlaza).map(\.memberID)),
                        joins: Set(members.filter { $0.inPlaza && id != nil && $0.gameJoin == id }.map(\.memberID)),
                        connected: !members.isEmpty, heard: Set(session.members.keys),
                        flags: Dictionary(uniqueKeysWithValues: members.filter(\.inPlaza).compactMap { m in m.gameFlag.map { (m.memberID, $0) } }))
            tell()
        }

        func tell() { guard !muted else { return }; session.updateGame(engine.state, join: engine.joined, flag: engine.flagReport) }

        /// This teammate's own report for the game in play.
        func report(passed: Int, out: Bool = false, presses: Int = 0, side: PlazaFlagSide? = nil) {
            guard let s = engine.state else { return }
            engine.setFlagReport(PlazaFlagReport(game: s.id, passed: passed, out: out ? true : nil, presses: presses, side: side))
            tell()
        }
    }

    private func node(_ name: String, id: String) -> Node {
        let defaults = TestDefaults.make(suite: "plaza.flagteam.\(UUID())")
        defaults.set(id, forKey: "team.memberID")
        let settings = TeamSettings(defaults: defaults)
        settings.code = code
        settings.nickname = name
        settings.isEnabled = true
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PlazaFlagTeamControllerTests-\(UUID())")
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
        var id: String { c.gameState?.id ?? "" }
        var seed: UInt64 { c.gameState?.seed ?? 0 }
        var rounds: [PlazaFlagRound] { PlazaFlagRounds.make(seed: seed) }
        var bSeat: Int { c.gameState?.players.firstIndex(of: b.id) ?? -1 }
    }

    private func controller(_ me: Node, shell: (any PlazaWindowShell)? = nil) -> PlazaWindowController {
        let prefs = PlazaPreferences(defaults: TestDefaults.make(suite: "plaza.flagteam.prefs.\(UUID())"))
        prefs.saveLastTile(Self.plazaTile)
        return PlazaWindowController(preferences: prefs, loader: PlazaCharacterLoader(fetcher: FlagTeamPictureFetcher()),
                                     nickname: { "나" }, memberID: { me.settings.memberID },
                                     subject: { .init(speciesID: 25, isShiny: false) },
                                     myRosterEntry: { nil }, session: me.session,
                                     clock: { [unowned self] in now }, uptime: { [unowned self] in up },
                                     bannerSleep: Self.park,
                                     renderCheckSleep: Self.park, focusTickSleep: Self.park,
                                     dittoLoopSleep: ParkedDitto.loopSleep, dittoSeed: { ParkedDitto.seed },
                                     shell: shell ?? PlazaHeadlessShell(), chatInput: PlazaStubChatInput())
    }

    private func settle() async { for _ in 0..<30 { await Task.yield() } }

    private func world(shell: (any PlazaWindowShell)? = nil) async -> World {
        let me = node("나", id: "m-me"), b = node("가", id: "a-host"), d = node("다", id: "z-last")
        let c = controller(me, shell: shell)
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

    /// `dt` seconds of time per step; `frames: false` runs the game loop only, as a hidden window does.
    private func run(_ w: World, seconds: Double, dt: Double = 0.1, frames: Bool = true) async {
        for _ in 0..<Int((seconds / dt).rounded()) { await step(w, dt, frames: frames) }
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

    /// The host opens, I join, d joins when told, the lobby closes and the game is locked. The 3-2-1 has just begun for me.
    private func lock(_ w: World, dJoins: Bool = false, meJoins: Bool = true, beforeLock: () -> Void = {}) async {
        w.b.engine.makeSeed = { 348 }
        XCTAssertTrue(w.b.engine.open(.flags, now: now.addingTimeInterval(w.b.skew)))
        await sync(w)
        if meJoins { w.c.scene?.handleKeyDown(keyCode: yKey, characters: "ㅁ", isRepeat: false) }
        await settle()
        w.d.step(now)
        if dJoins {
            w.d.engine.answer(join: true, now: now.addingTimeInterval(w.d.skew))
            w.d.tell()
        }
        await sync(w)
        beforeLock()
        now += PlazaGame.recruitSeconds
        up += PlazaGame.recruitSeconds
        await sync(w)
        XCTAssertNotNil(w.c.gameState?.flags, "test precondition: the game is locked")
    }

    private func key(_ code: UInt16, _ c: PlazaWindowController) {
        c.scene?.handleKeyDown(keyCode: code, characters: nil, isRepeat: false, modifiers: [])
    }

    /// Runs until my clock reads `ms` of the game (a step may overshoot it by one dt).
    private func runTo(_ w: World, ms: Int, frames: Bool = true) async {
        await until(w, frames: frames) { (w.c.flagPlay?.gameMilliseconds ?? ms) >= ms }
    }

    // MARK: an old app's relay of the end

    /// b's engine writes the end while b and d are muted; d, an old app, then relays that end without the `flags` key. The controller holds it.
    private func oldAppRelaysTheEnd(_ w: World) async {
        await lock(w)
        await runTo(w, ms: 200)
        w.b.report(passed: 1)
        w.b.muted = true
        w.d.muted = true
        await runTo(w, ms: w.rounds[0].deadline + 100)
        await until(w) { w.b.engine.state?.endedAt != nil }
        var relayed = try! XCTUnwrap(w.b.engine.state)
        XCTAssertNotNil(relayed.flags?.results, "test precondition: b wrote the results")
        relayed.flags = nil
        w.d.session.updateGame(relayed, join: nil, flag: nil)
        await run(w, seconds: 0.3)
    }

    func testAnOldAppsResultlessEndWaitsForTheDealersCopy() async throws {
        let w = await world()
        let scene = try XCTUnwrap(w.c.scene)
        let shown = w.c.bannersShown
        await oldAppRelaysTheEnd(w)
        XCTAssertNotNil(w.c.gameState?.endedAt, "test precondition: the controller holds the results-less end")
        XCTAssertNil(w.c.gameState?.flags, "test precondition: without its flags")
        XCTAssertNotNil(w.c.flagPlay, "the play waits for the dealer's copy")
        XCTAssertEqual(w.c.bannersShown, shown)
        w.b.muted = false
        w.b.tell()
        await run(w, seconds: 0.3)
        XCTAssertNotNil(w.c.gameState?.flags?.results, "the dealer's copy wins")
        XCTAssertEqual(w.c.banner, L(.ko).plazaFlagWinners(["가"]))
        XCTAssertEqual(w.c.bannersShown, shown + 1, "exactly one banner")
        XCTAssertEqual(scene.shownEmote(memberID: w.b.id), .party, "the winners' party arrives with the results")
        XCTAssertNotNil(w.c.flagPlay, "frozen on the result for five seconds")
        await run(w, seconds: 5.3)
        XCTAssertEqual(w.c.bannersShown, shown + 1)
        XCTAssertNil(w.c.flagPlay)
        XCTAssertNil(scene.onFrame)
        XCTAssertNil(scene.keyFilter)
        XCTAssertNil(scene.cameraFocus)
    }

    func testAResultlessEndThatNoCopyFollowsEndsThePlayAfterTheCap() async throws {
        let w = await world()
        let scene = try XCTUnwrap(w.c.scene)
        await oldAppRelaysTheEnd(w)
        XCTAssertNotNil(w.c.flagPlay)
        await run(w, seconds: 3.5)
        XCTAssertNotNil(w.c.flagPlay, "still waiting inside the cap")
        await run(w, seconds: 2)
        XCTAssertNil(w.c.flagPlay, "past the cap it ends plainly")
        XCTAssertNil(scene.onFrame)
        XCTAssertNil(scene.keyFilter)
        XCTAssertNil(scene.cameraFocus)
        XCTAssertTrue(w.c.hud.suppressed.isEmpty)
    }

    // MARK: the race, against v2.5.651's relay of race2

    /// I race with b, an old app (v2.5.651) relays the race's end without the `race2` key, and the dealer's copy follows (or never does).
    private func racing(_ w: World) async -> PlazaGameState? {
        w.b.engine.makeSeed = { 348 }
        XCTAssertTrue(w.b.engine.open(.race, now: now))
        await sync(w)
        w.c.scene?.handleKeyDown(keyCode: yKey, characters: "ㅁ", isRepeat: false)
        await settle()
        await sync(w)
        now += PlazaGame.recruitSeconds
        up += PlazaGame.recruitSeconds
        await sync(w)
        await until(w, limit: 200) { w.c.isRacing }
        XCTAssertTrue(w.c.isRacing, "test precondition: the race seats me")
        w.b.muted = true
        w.d.muted = true
        guard var ended = w.c.gameState else { return nil }
        ended.endedAt = now.timeIntervalSince1970
        return ended
    }

    func testARaceEndRelayedWithoutItsPayloadWaitsForTheDealersCopy() async throws {
        let w = await world()
        let shown = w.c.bannersShown
        let started = await racing(w)
        let full = try XCTUnwrap(started)
        XCTAssertNotNil(full.race, "test precondition: the race payload")
        var relayed = full
        relayed.race = nil
        w.d.session.updateGame(relayed, join: nil, flag: nil)
        await run(w, seconds: 0.3)
        XCTAssertNil(w.c.gameState?.race, "test precondition: the controller holds the payload-less end")
        XCTAssertNotNil(w.c.gameState?.endedAt, "test precondition: ended")
        XCTAssertTrue(w.c.isRacing, "the racer waits for the dealer's copy")
        XCTAssertEqual(w.c.bannersShown, shown)
        w.b.session.updateGame(full, join: nil, flag: nil)
        await run(w, seconds: 0.3)
        XCTAssertNotNil(w.c.gameState?.race, "the dealer's copy wins")
        XCTAssertTrue(w.c.isRacing, "and the final board is still up")
    }

    func testARaceEndWithoutItsPayloadThatNoCopyFollowsEndsAfterTheCap() async throws {
        let w = await world()
        let started = await racing(w)
        var relayed = try XCTUnwrap(started)
        relayed.race = nil
        w.d.session.updateGame(relayed, join: nil, flag: nil)
        await run(w, seconds: 3.5)
        XCTAssertTrue(w.c.isRacing, "still waiting inside the cap")
        await run(w, seconds: 2)
        XCTAssertFalse(w.c.isRacing, "past the cap it ends as it always did")
    }

    func testAWatchersShowWaitsForTheDealersCopyAfterAnOldAppsResultlessEnd() async throws {
        let w = await world()
        await watching(w)
        let shown = w.c.bannersShown
        XCTAssertEqual(w.c.flagPlay?.isPlayer, false, "test precondition: I hold a watcher's show")
        await runTo(w, ms: 200)
        w.b.report(passed: 1)
        w.d.report(passed: 0, out: true)
        w.b.muted = true
        w.d.muted = true
        await until(w) { w.b.engine.state?.endedAt != nil }
        var relayed = try XCTUnwrap(w.b.engine.state)
        XCTAssertNotNil(relayed.flags?.results, "test precondition: b wrote the results")
        relayed.flags = nil
        w.d.session.updateGame(relayed, join: nil, flag: nil)
        await run(w, seconds: 0.3)
        XCTAssertNil(w.c.gameState?.flags, "test precondition: the controller holds the results-less end")
        XCTAssertNotNil(w.c.gameState?.endedAt)
        XCTAssertNotNil(w.c.flagPlay, "the watcher's show waits for the dealer's copy")
        XCTAssertEqual(w.c.bannersShown, shown)
        w.b.muted = false
        w.b.tell()
        await run(w, seconds: 0.3)
        XCTAssertEqual(w.c.banner, L(.ko).plazaFlagWinners(["가"]))
        XCTAssertEqual(w.c.bannersShown, shown + 1, "exactly one banner")
        await run(w, seconds: 5.3)
        XCTAssertEqual(w.c.bannersShown, shown + 1)
        XCTAssertNil(w.c.flagPlay)
    }

    // MARK: the seat

    func testALockedFlagGameSeatsMeAndSendsMySeat() async throws {
        let w = await world()
        await lock(w)
        let s = try XCTUnwrap(w.c.gameState)
        let seat = try XCTUnwrap(s.players.firstIndex(of: w.me.id))
        let tile = PlazaFlagLayout.seats(2)[seat]
        let scene = try XCTUnwrap(w.c.scene)
        XCTAssertEqual(scene.walker.tile, tile)
        XCTAssertEqual(w.me.session.makePresence().tile, tile, "teammates see my seat as my plaza tile")
        XCTAssertNotNil(scene.keyFilter)
        XCTAssertEqual(w.c.hud.suppressed, [.shortcuts])
        XCTAssertEqual(w.c.flagPlay?.isPlayer, true)
        XCTAssertTrue(w.c.isFlagSeated)
    }

    func testTheRoundsRunFromMyOwnSightOfTheLock() async throws {
        let w = await world()
        w.b.skew = 45
        await lock(w)
        let play = try XCTUnwrap(w.c.flagPlay)
        XCTAssertEqual(Double(play.gameMilliseconds), Double(-PlazaFlag.countdown), accuracy: 100,
                       "my 3-2-1 starts when I first see the lock, whatever the host's clock says")
    }

    // MARK: reports

    func testMyPressesGoOutInMyPresence() async throws {
        let w = await world()
        await lock(w)
        let play = try XCTUnwrap(w.c.flagPlay)
        let round = w.rounds[0]
        await runTo(w, ms: round.inputAt + 100)
        XCTAssertEqual(w.me.session.makePresence().gameFlag?.presses, 0, "nothing pressed yet")
        key(round.flags[0] == .blue ? PlazaKeyCode.left : PlazaKeyCode.right, w.c)
        let first = try XCTUnwrap(w.me.session.makePresence().gameFlag, "no engine tick ran in between")
        XCTAssertEqual(first.presses, 1)
        XCTAssertEqual(first.side, round.flags[0])
        XCTAssertEqual(first.game, w.id)
        for f in round.flags.dropFirst() { key(f == .blue ? PlazaKeyCode.left : PlazaKeyCode.right, w.c) }
        let all = try XCTUnwrap(w.me.session.makePresence().gameFlag)
        XCTAssertEqual(all.passed, 1)
        XCTAssertEqual(all.presses, round.flags.count)
        XCTAssertEqual(play.report(game: w.id)?.passed, 1, "the play's own report agrees with the presence")
    }

    func testTeammatesFlagsComeFromTheirPresence() async throws {
        let w = await world()
        await lock(w)
        await runTo(w, ms: 200)
        let play = try XCTUnwrap(w.c.flagPlay)
        w.b.report(passed: 0, presses: 1, side: .blue)
        await run(w, seconds: 0.1)
        XCTAssertEqual(play.show.shown(seat: w.bSeat), .blue)
        await run(w, seconds: 0.3)
        XCTAssertNil(play.show.shown(seat: w.bSeat), "a flag stays up for 0.3 s")
    }

    // MARK: the end

    /// b is perfect, I am silent: round 0's deadline puts me out and b's engine writes the end.
    private func endWithBWinning(_ w: World, frames: Bool = true) async {
        await lock(w)
        await runTo(w, ms: 200, frames: frames)
        w.b.report(passed: 1)
        await runTo(w, ms: w.rounds[0].deadline + 100, frames: frames)
        await until(w, frames: frames) { w.c.gameState?.endedAt != nil }
    }

    func testTheSharedEndShowsOneBannerAndGivesThePlazaBack() async throws {
        let w = await world()
        let scene = try XCTUnwrap(w.c.scene)
        let zoom = scene.zoom
        let tile = w.c.scene?.walker.tile
        let shown = w.c.bannersShown
        await endWithBWinning(w)
        XCTAssertNotNil(w.c.gameState?.endedAt, "test precondition: b's engine ended it")
        let seat = try XCTUnwrap(w.c.gameState?.players.firstIndex(of: w.me.id))
        await run(w, seconds: 0.3)
        XCTAssertEqual(w.c.banner, L(.ko).plazaFlagWinners(["가"]))
        XCTAssertEqual(w.c.bannersShown, shown + 1, "one banner: the play's own")
        XCTAssertEqual(scene.shownEmote(memberID: w.b.id), .party)
        XCTAssertNotNil(w.c.flagPlay, "the result stays for five seconds")
        await run(w, seconds: 5.3)
        XCTAssertEqual(w.c.bannersShown, shown + 1, "and no second one")
        XCTAssertNil(w.c.flagPlay)
        XCTAssertNil(scene.keyFilter)
        XCTAssertNil(scene.onFrame)
        XCTAssertNil(scene.cameraFocus)
        XCTAssertEqual(scene.zoom, zoom)
        XCTAssertTrue(w.c.hud.suppressed.isEmpty)
        XCTAssertEqual(scene.walker.tile, PlazaFlagLayout.seats(2)[seat], "I stay on my seat (spec 5.1)")
        XCTAssertNotEqual(tile, scene.walker.tile)
        XCTAssertFalse(w.c.isFlagSeated)
    }

    func testAHiddenWindowStillReportsMyFallAndShowsTheEndOnce() async throws {
        let w = await world()
        let scene = try XCTUnwrap(w.c.scene)
        await lock(w)
        w.c.setRendering(visible: false)
        let shown = w.c.bannersShown
        await runTo(w, ms: 200, frames: false)
        w.b.report(passed: 1)
        await runTo(w, ms: w.rounds[0].deadline - 100, frames: false)
        XCTAssertNil(w.me.session.makePresence().gameFlag?.out, "test precondition: not out before the deadline")
        await until(w, dt: 0.05, frames: false) { w.me.session.makePresence().gameFlag?.out == true || w.c.gameState?.endedAt != nil }
        XCTAssertEqual(w.me.session.makePresence().gameFlag?.out, true, "my late fall goes out with no frame")
        await until(w, frames: false) { w.c.gameState?.endedAt != nil }
        XCTAssertNotNil(w.c.gameState?.endedAt, "test precondition: the game ended while hidden")
        XCTAssertEqual(w.c.bannersShown, shown, "no banner while hidden")
        XCTAssertNotNil(w.c.flagPlay)
        w.c.setRendering(visible: true)
        await run(w, seconds: 0.1)
        XCTAssertEqual(w.c.banner, L(.ko).plazaFlagWinners(["가"]))
        XCTAssertEqual(w.c.bannersShown, shown + 1)
        XCTAssertFalse(try XCTUnwrap(scene.memberActor(w.b.id)).greyed, "the winner is never grey")
        await run(w, seconds: 5.3)
        XCTAssertNil(w.c.flagPlay)
        XCTAssertEqual(w.c.bannersShown, shown + 1, "once")
    }

    func testClosingThePlazaLeavesTheGameAndTheOtherWins() async throws {
        let w = await world()
        await lock(w)
        await runTo(w, ms: w.rounds[0].showAt + 100)
        w.b.report(passed: 0)
        w.c.handleClose()
        await settle()
        XCTAssertNil(w.me.session.makePresence().gameJoin, "I left the game")
        XCTAssertNil(w.c.flagPlay)
        await run(w, seconds: PlazaBomb.absenceGrace + 1)
        let s = try XCTUnwrap(w.b.engine.state)
        XCTAssertNotNil(s.endedAt)
        XCTAssertEqual(s.winner, w.b.id)
        let seat = try XCTUnwrap(s.players.firstIndex(of: w.me.id))
        XCTAssertEqual(s.flags?.results[seat].left, true)
        w.c.prepareScene()
        await run(w, seconds: 1)
        XCTAssertNil(w.c.flagPlay, "reopening gives no play")
    }

    func testAHostingMeDealsTheEndFromTeammatesReports() async throws {
        let w = await world()
        w.c.scene?.handleKeyDown(keyCode: 46, characters: "ㅡ", isRepeat: false)
        w.c.chooseGame(index: PlazaGameKind.allCases.firstIndex(of: .flags)!)
        await sync(w)
        w.b.engine.answer(join: true, now: now)
        w.b.tell()
        await sync(w)
        now += PlazaGame.recruitSeconds
        up += PlazaGame.recruitSeconds
        await sync(w)
        XCTAssertEqual(w.c.gameState?.host, w.me.id)
        XCTAssertNotNil(w.c.flagPlay, "test precondition: I play my own game")
        await runTo(w, ms: 200)
        w.b.report(passed: 1)
        await until(w) { w.c.gameState?.endedAt != nil }
        XCTAssertNotNil(w.c.gameState?.endedAt, "my engine, the dealer, read b's report from b's presence")
        XCTAssertEqual(w.c.gameState?.winner, w.b.id)
    }

    func testLosingTheConnectionEndsMyPlayWithTheBanner() async throws {
        let w = await world()
        await lock(w)
        await runTo(w, ms: 200)
        XCTAssertNotNil(w.c.flagPlay)
        for link in w.links { hub.disconnect(link) }
        await settle()
        now += PlazaGame.isolationLimit + 1
        up += PlazaGame.isolationLimit + 1
        w.c.advanceGame()
        await settle()
        XCTAssertEqual(w.c.banner, L(.ko).plazaGameLostConnectionBanner)
        XCTAssertNil(w.c.flagPlay)
        let scene = try XCTUnwrap(w.c.scene)
        XCTAssertNil(scene.onFrame)
        XCTAssertNil(scene.keyFilter)
        XCTAssertTrue(w.c.hud.suppressed.isEmpty)
    }

    func testAGameThatVanishesInTheCountdownLeavesNoHook() async throws {
        let w = await world()
        let scene = try XCTUnwrap(w.c.scene)
        let root = scene.root.children, camera = scene.stage.camera?.children ?? []
        await lock(w)
        XCTAssertNotNil(w.c.flagPlay, "test precondition: the play stands in the 3-2-1")
        // The game is dropped as a whole (as a game older than its keep time is): every Mac forgets it.
        now += PlazaGame.maxLife + PlazaGame.endedKeep + 1
        up += PlazaGame.maxLife + PlazaGame.endedKeep + 1
        w.c.advanceGame()
        await settle()
        XCTAssertNil(w.c.flagPlay)
        XCTAssertNil(scene.onFrame)
        XCTAssertNil(scene.keyFilter)
        XCTAssertNil(scene.cameraFocus)
        XCTAssertTrue(scene.root.children.elementsEqual(root, by: ===))
        XCTAssertTrue((scene.stage.camera?.children ?? []).elementsEqual(camera, by: ===))
    }

    func testNoFlagGameMeansNoHookAndNoLoad() async throws {
        // A pin of the idle cost (spec 9): with no game nothing is installed.
        let w = await world()
        await run(w, seconds: 30, dt: 1)
        XCTAssertNil(w.c.flagPlay)
        XCTAssertNil(w.c.scene?.onFrame)
        XCTAssertNil(w.c.scene?.keyFilter)
        XCTAssertFalse(w.c.isFlagSeated)
    }

    func testAnOpenChatFieldKeepsItsFocusWhenTheGameStartsAndEnds() async throws {
        let shell = RecordingShell()
        let w = await world(shell: shell)
        await lock(w, beforeLock: {
            w.c.scene?.handleKeyDown(keyCode: PlazaKeyCode.returnKey, characters: nil, isRepeat: false, modifiers: [])
            shell.focus.removeAll()
        })
        XCTAssertTrue(w.c.chatInputForTesting.isOpen, "test precondition: Return opened the field")
        XCTAssertNotNil(w.c.flagPlay, "test precondition: the game started")
        XCTAssertFalse(shell.focus.contains("scene"), "the open field keeps the keyboard at the start")
        await runTo(w, ms: 200)
        w.b.report(passed: 1)
        await runTo(w, ms: w.rounds[0].deadline + 100)
        await until(w) { w.c.gameState?.endedAt != nil }
        await run(w, seconds: 6)
        XCTAssertNil(w.c.flagPlay)
        XCTAssertTrue(w.c.chatInputForTesting.isOpen)
        XCTAssertFalse(shell.focus.contains("scene"), "and at the end")
    }

    // MARK: a watcher

    /// b and d play, I saw the invitation and did not join: I watch the same game.
    private func watching(_ w: World) async {
        await lock(w, dJoins: true, meJoins: false)
        XCTAssertFalse(w.c.gameState?.players.contains(w.me.id) ?? true, "test precondition: I am not a player")
    }

    /// b perfect, d reports its own fall: b's engine writes the end.
    private func endWithBWinningOverD(_ w: World) async {
        await runTo(w, ms: 200)
        w.b.report(passed: 1)
        w.d.report(passed: 0, out: true)   // a seat's fall is its own report (spec 2)
        await until(w) { w.c.gameState?.endedAt != nil }
    }

    func testAWatcherWhoSawTheInvitationSeesTheShowAndKeepsTheirKeys() async throws {
        let w = await world()
        let scene = try XCTUnwrap(w.c.scene)
        let zoom = scene.zoom, tile = scene.walker.tile
        await watching(w)
        let play = try XCTUnwrap(w.c.flagPlay, "a watcher builds the show")
        XCTAssertEqual(play.isPlayer, false)
        XCTAssertFalse(w.c.isFlagSeated)
        XCTAssertNil(scene.keyFilter)
        XCTAssertNil(scene.cameraFocus)
        XCTAssertEqual(scene.zoom, zoom)
        XCTAssertTrue(w.c.hud.suppressed.isEmpty)
        XCTAssertEqual(scene.walker.tile, tile, "no seat for me")
        XCTAssertNil(w.me.session.makePresence().gameFlag, "a watcher reports nothing")
        await runTo(w, ms: 200)
        XCTAssertEqual(w.c.hint, L(.ko).plazaFlagStatus(round: 1, remaining: 2))
        XCTAssertNil(w.c.gameStatus, "the play's line replaces the status pill")
        key(PlazaKeyCode.right, w.c)
        await run(w, seconds: 1)
        XCTAssertNotEqual(scene.walker.tile, tile, "an arrow still walks me")
        w.d.report(passed: 0, out: true)
        await run(w, seconds: 0.2)
        XCTAssertTrue(try XCTUnwrap(scene.memberActor(w.d.id)).greyed, "d's fall greys d for me too")
    }

    func testAWatcherCanBePushedAndTakePhotos() async throws {
        let w = await world()
        let scene = try XCTUnwrap(w.c.scene)
        let beside = TilePoint(x: scene.walker.tile.x + 1, y: scene.walker.tile.y)
        w.b.session.updatePlazaPosition(inPlaza: true, tile: beside, facing: .left, isWalking: false, isFlushed: false)
        await settle()
        await watching(w)
        await run(w, seconds: 0.3)
        XCTAssertEqual(scene.memberTiles[w.b.id], beside, "test precondition: the plaza sees the teammate")
        XCTAssertEqual(w.c.flagPlay?.isPlayer, false)
        let before = scene.walker.tile
        w.c.showTackle(from: w.b.id, on: w.me.id)
        for i in 1...20 { scene.update(Double(i) * 0.05) }
        XCTAssertNotEqual(scene.walker.tile, before, "a teammate's tackle moves me")
        key(PlazaKeyCode.p, w.c)
        XCTAssertTrue(w.c.isPhotoMode)
        await run(w, seconds: 1)
        XCTAssertNotNil(w.c.flagPlay, "the game runs on behind the photo")
        XCTAssertTrue(w.c.isPhotoMode)
    }

    func testAWatcherWhoOpenedThePlazaMidGameSeesOnlyTheStatusLine() async throws {
        // A pin of R5: this engine never saw the game recruit, so it cannot take its 3-2-1 from the lock.
        let w = await world()
        w.c.handleClose()   // my plaza is shut while the others recruit and lock
        await settle()
        w.b.engine.makeSeed = { 348 }
        XCTAssertTrue(w.b.engine.open(.flags, now: now))
        w.b.step(now)
        w.d.step(now)
        w.d.engine.answer(join: true, now: now)
        w.d.tell()
        for _ in 0..<3 { w.b.step(now); w.d.step(now); await settle() }
        now += PlazaGame.recruitSeconds
        up += PlazaGame.recruitSeconds
        for _ in 0..<3 { w.b.step(now); w.d.step(now); await settle() }
        w.c.prepareScene()
        w.c.advanceGame()
        await settle()
        XCTAssertNotNil(w.c.gameState?.flags, "test precondition: my plaza first sees the game locked")
        XCTAssertNil(w.c.flagPlay)
        XCTAssertEqual(w.c.gameStatus, L(.ko).plazaFlagWatching)
        let shown = w.c.bannersShown
        await run(w, seconds: 1)
        await runLate(w)
        XCTAssertEqual(w.c.bannersShown, shown + 1, "the end shows one banner, from the game change")
        XCTAssertEqual(w.c.banner, L(.ko).plazaFlagWinners(["가"]))
        XCTAssertNil(w.c.flagPlay)
    }

    /// The late opener has no play and so no clock of its own: run time until b's report and d's silence end the game.
    private func runLate(_ w: World) async {
        w.b.report(passed: 1)
        w.d.report(passed: 0, out: true)
        await until(w, limit: 1500) { w.c.gameState?.endedAt != nil }
        await run(w, seconds: 0.3)
    }

    func testWatchersAndPlayersGetTheSameBanner() async throws {
        // A pin: the banner text is one function of the results (spec 5.3); a player's test above reads the same line.
        let w = await world()
        await watching(w)
        XCTAssertEqual(w.c.flagPlay?.isPlayer, false)
        let shown = w.c.bannersShown
        await endWithBWinningOverD(w)
        await run(w, seconds: 0.3)
        XCTAssertEqual(w.c.banner, L(.ko).plazaFlagWinners(["가"]))
        XCTAssertEqual(w.c.bannersShown, shown + 1, "one banner, from the watcher's own play")
        XCTAssertNotNil(w.c.flagPlay, "the result stays for five seconds")
        XCTAssertEqual(w.c.flagPlay?.isPlayer, false)
    }

    func testTheWatchersViewIsGoneAfterTheEnd() async throws {
        let w = await world()
        let scene = try XCTUnwrap(w.c.scene)
        let root = scene.root.children
        await watching(w)
        XCTAssertEqual(w.c.flagPlay?.isPlayer, false)
        XCTAssertNotNil(scene.onFrame)
        await endWithBWinningOverD(w)
        XCTAssertNotNil(w.c.gameState?.endedAt, "test precondition: the game ended")
        let shown = w.c.bannersShown
        await run(w, seconds: 5.5)
        XCTAssertNil(w.c.flagPlay)
        XCTAssertNil(scene.onFrame)
        XCTAssertNil(scene.keyFilter)
        XCTAssertTrue(scene.root.children.elementsEqual(root, by: ===))
        await run(w, seconds: 2)
        XCTAssertNil(w.c.flagPlay, "an ended game is not shown again")
        XCTAssertEqual(w.c.bannersShown, shown)
    }

    // MARK: the solo try and the lobby games

    /// b opens a berry five, I say yes.
    private func joinedBerryLobby(_ w: World) async {
        XCTAssertTrue(w.b.engine.open(.berry, now: now))
        await sync(w)
        w.c.gameAction("join")
        await sync(w)
        XCTAssertEqual(w.c.gameJoined, w.c.gameState?.id, "test precondition: I joined the lobby")
        XCTAssertNotNil(w.me.session.makePresence().gameJoin, "test precondition: teammates see my yes")
    }

    func testTheSoloTryLeavesAJoinedLobby() async throws {
        let w = await world()
        await joinedBerryLobby(w)
        w.c.startFlagSolo(seed: 7)
        XCTAssertNotNil(w.c.flagPlay)
        XCTAssertNil(w.c.gameJoined)
        XCTAssertNil(w.me.session.makePresence().gameJoin)
    }

    func testTheSoloTryClosesALobbyIHost() async throws {
        let w = await world()
        w.c.scene?.handleKeyDown(keyCode: 46, characters: nil, isRepeat: false, modifiers: [])
        guard case .gameMenu(let menu) = w.c.overlayContent, let berry = menu.kinds.firstIndex(of: .berry) else { return XCTFail("test precondition: M opened the game menu") }
        w.c.chooseGame(index: berry)
        let id = try XCTUnwrap(w.c.gameState?.id, "test precondition: I host a lobby")
        XCTAssertEqual(w.c.gameJoined, id)
        w.c.startFlagSolo(seed: 7)
        XCTAssertNotNil(w.c.flagPlay)
        XCTAssertNil(w.c.gameJoined)
        XCTAssertNotNil(w.c.gameState?.endedAt, "my lobby is over, not left to run on without me")
    }

    func testTheSoloTryDoesNotStartDuringATeamGame() async throws {
        let w = await world()
        await lock(w)
        let team = try XCTUnwrap(w.c.flagPlay)
        XCTAssertTrue(team.isPlayer)
        w.c.startFlagSolo(seed: 7)
        XCTAssertTrue(w.c.flagPlay === team, "the play is still the team one")
        XCTAssertEqual(w.c.gameJoined, w.c.gameState?.id)
    }

    func testTheSoloTryDoesNotStartWhileIPlayAStartedTableGame() async throws {
        let w = await world()
        await joinedBerryLobby(w)
        now += PlazaGame.recruitSeconds
        up += PlazaGame.recruitSeconds
        await sync(w)
        let id = try XCTUnwrap(w.c.gameState?.id)
        XCTAssertNotNil(w.c.gameState?.startsAt, "test precondition: the game started")
        XCTAssertNil(w.c.flagPlay)
        w.c.startFlagSolo(seed: 7)
        XCTAssertNil(w.c.flagPlay, "the berry five is mine to play")
        XCTAssertEqual(w.c.gameJoined, id)
        XCTAssertEqual(w.c.gameState?.id, id)
    }

    func testTheCardsJoinDoesNothingDuringTheSoloTry() async throws {
        let w = await world()
        w.c.startFlagSolo(seed: 7)
        XCTAssertTrue(w.b.engine.open(.flags, now: now))
        await sync(w)
        XCTAssertNotNil(w.c.gameState, "test precondition: I know b's invitation")
        w.c.gameAction("join")
        XCTAssertNil(w.c.gameJoined)
        XCTAssertNil(w.me.session.makePresence().gameJoin)
    }

    func testNoWatcherShowDuringTheSoloTry() async throws {
        let w = await world()
        w.c.startFlagSolo(seed: 7)
        let solo = try XCTUnwrap(w.c.flagPlay)
        await lock(w, dJoins: true, meJoins: false)
        XCTAssertFalse(w.c.gameState?.players.contains(w.me.id) ?? true, "test precondition: I am not a player")
        await run(w, seconds: 1)
        XCTAssertTrue(w.c.flagPlay === solo, "a solo try is mine to finish; a watcher joins no show over it")
    }

    func testNoWatcherShowWhileASoloRaceHoldsTheStage() async throws {
        let w = await world()
        w.c.startSoloRace(seed: 1)
        XCTAssertTrue(w.c.isRacing, "test precondition")
        await lock(w, dJoins: true, meJoins: false)
        await run(w, seconds: 1)
        XCTAssertNil(w.c.flagPlay, "the race holds the stage")
        XCTAssertTrue(w.c.isRacing)
    }

    func testATeamFlagGameEndsASoloRace() async throws {
        let w = await world()
        w.c.startSoloRace(seed: 1)
        XCTAssertTrue(w.c.isRacing, "test precondition")
        await lock(w, meJoins: false, beforeLock: { w.c.gameAction("join") })
        XCTAssertNil(w.c.raceScene)
        XCTAssertEqual(w.c.flagPlay?.isPlayer, true)
    }

    func testLobbyGamesCannotOpenOverAFlagGame() async throws {
        // A pin of existing behaviour: a watcher keeps its keys, so M reaches the menu.
        let w = await world()
        await lock(w, dJoins: true, meJoins: false)
        XCTAssertNil(w.b.engine.opensIn(now: now), "no game opens while one is alive")
        w.c.scene?.handleKeyDown(keyCode: 46, characters: nil, isRepeat: false, modifiers: [])
        guard case .gameMenu(let menu) = w.c.overlayContent else { return XCTFail("M opens the menu for a watcher") }
        XCTAssertEqual(menu.blocked, L(.ko).plazaGameMenuBusy)
    }
}
