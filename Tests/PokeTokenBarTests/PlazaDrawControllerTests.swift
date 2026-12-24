import XCTest
#if os(macOS)
import AppKit
#endif
@testable import PokeTokenBar

private struct EmptyFetcher: PlazaSpriteFetching {
    func animated(speciesID: Int, shiny: Bool, form: PokemonForm?, back: Bool) async -> [(image: PlazaImage, delay: TimeInterval)] { [] }
    func still(speciesID: Int, shiny: Bool, form: PokemonForm?, back: Bool) async -> PlazaImage? { nil }
    func egg() async -> PlazaImage? { nil }
}

/// A chat field a test can type into: the line is set with `type`, Enter is `submit` (the line goes to `onSubmit`; taken, the field closes), and
/// `close` ends it for any other reason, as the real field's Esc does.
@MainActor final class PlazaTypingChatInput: PlazaChatInputHost {
    private(set) var isOpen = false
    var isLoud: Bool { false }
    var purpose: PlazaChatInputPurpose = .chat
    var onSubmit: ((String) -> Bool)?
    var onClose: (() -> Void)?
    private(set) var text = ""

    func open() {
        guard !isOpen else { return }
        isOpen = true
        text = ""
    }

    func close() {
        purpose = .chat
        guard isOpen else { return }
        isOpen = false
        text = ""
        onClose?()
    }

    /// The line was taken and the field stays for the next one.
    func clear() { text = "" }

    func type(_ line: String) { text = line }

    /// Enter. Returns what `onSubmit` said (false keeps the field open with the line in it).
    @discardableResult func submit() -> Bool {
        guard isOpen else { return false }
        let taken = onSubmit?(text) != false
        if taken { close() }
        return taken
    }
}

/// The drawing quiz in the plaza: my plaza is a real controller, and the teammates are bare sessions each driving its own engine, as their own
/// plazas would.
private extension PlazaDrawBoard.Foot {
    var linesValue: [String]? { if case .lines(let l) = self { return l } else { return nil } }
}

@MainActor
final class PlazaDrawControllerTests: XCTestCase {
    private var hub: FakeTransportHub!
    private var dirs: [URL] = []
    private var code: TeamCode!
    private var now = Date(timeIntervalSince1970: 1_800_000_000)
    private let mKey: UInt16 = 46, yKey: UInt16 = 16, returnKey: UInt16 = 36
    private let word = "사과"
    private var viewport = CGSize(width: 960, height: 640)
    private static let park: @MainActor (Duration) async -> Void = { _ in try? await Task.sleep(for: .seconds(3600)) }

    override func setUp() async throws {
        hub = FakeTransportHub()
        var rng = SystemRandomNumberGenerator()
        code = TeamCode.generate(using: &rng)
        now = Date(timeIntervalSince1970: 1_800_000_000)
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
        /// Stands in for a teammate on an older app (it types its word): never ticked, its states are made with the pure rules.
        var older = false
        var id: String { settings.memberID }

        init(settings: TeamSettings, session: TeamSession, transport: FakeTeamTransport) {
            self.settings = settings
            self.session = session
            self.transport = transport
            engine = PlazaGameEngine(me: settings.memberID)
            engine.drawWord = { _ in "사과" }
        }

        /// What a plaza does every step: hear, move, tell.
        func step(_ now: Date) {
            let members = session.members.values
            for m in members { engine.learn(m.game, from: m.memberID, now: now) }
            let id = engine.state?.id
            if !older {
                engine.tick(now: now, present: Set(members.filter(\.inPlaza).map(\.memberID)),
                            joins: Set(members.filter { $0.inPlaza && id != nil && $0.gameJoin == id }.map(\.memberID)),
                            connected: !members.isEmpty, heard: Set(session.members.keys))
            }
            session.updateGame(engine.state, join: engine.joined)
        }

        func tell() { session.updateGame(engine.state, join: engine.joined) }
    }

    private static let pikachu = TeamMonSummary(speciesID: 25, isShiny: false, form: nil, speciesName: "Pikachu", gender: nil)

    private func node(_ name: String) -> Node {
        let settings = TeamSettings(defaults: TestDefaults.make(suite: "plaza.draw.\(UUID())"))
        settings.code = code
        settings.nickname = name
        settings.isEnabled = true
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PlazaDrawControllerTests-\(UUID())")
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
        let c: PlazaWindowController, me: Node, others: [Node], input: PlazaTypingChatInput
        /// My side's name for the link to each teammate.
        let peers: [String: TeamPeerID]
        /// My links to the teammates.
        var links: [FakeConnection] = []
        var b: Node { others[0] }
        var d: Node { others[1] }
        var scene: PlazaScene { c.scene! }
        var all: [String] { [me.id] + others.map(\.id) }
    }

    private func controller(_ me: Node, input: PlazaTypingChatInput) -> PlazaWindowController {
        let prefs = PlazaPreferences(defaults: TestDefaults.make(suite: "plaza.draw.prefs.\(UUID())"))
        prefs.saveLastTile(TilePoint(x: 10, y: 6))
        let c = PlazaWindowController(preferences: prefs, loader: PlazaCharacterLoader(fetcher: EmptyFetcher()),
                                      nickname: { "나" }, memberID: { me.settings.memberID },
                                      subject: { .init(speciesID: 25, isShiny: false) },
                                      myRosterEntry: { nil }, session: me.session, clock: { [unowned self] in now },
                                      renderCheckSleep: Self.park, focusTickSleep: Self.park,
                                      dittoLoopSleep: ParkedDitto.loopSleep, dittoSeed: { ParkedDitto.seed },
                                      shell: PlazaHeadlessShell(), chatInput: input)
        c.setDrawWordForTesting { _ in "사과" }
        return c
    }

    private func settle() async { for _ in 0..<30 { await Task.yield() } }

    private func press(_ c: PlazaWindowController, _ key: UInt16) {
        c.scene?.handleKeyDown(keyCode: key, characters: "ㅁ", isRepeat: false)
    }

    /// Me in my plaza with `count` teammates, all standing in it. `mesh`: the teammates also hear each other (a game needs it to lock).
    private func world(others count: Int = 2, mesh: Bool = true) async -> World {
        let me = node("나")
        let others = (0..<count).map { node(["가", "다", "라", "마", "바", "아", "자", "차"][$0]) }
        let input = PlazaTypingChatInput()
        let c = controller(me, input: input)
        c.prepareScene()
        var peers: [String: TeamPeerID] = [:]
        var links: [FakeConnection] = []
        for o in others {
            let link = hub.connect(me.transport, to: o.transport)
            links.append(link)
            peers[o.id] = link.peerID(on: me.transport)
        }
        if mesh { for i in others.indices { for j in others.indices where j > i { hub.connect(others[i].transport, to: others[j].transport) } } }
        await settle()
        for (i, o) in others.enumerated() {
            o.session.updatePlazaPosition(inPlaza: true, tile: TilePoint(x: 11 + i, y: 6), facing: .left, isWalking: false, isFlushed: false)
        }
        await settle()
        return World(c: c, me: me, others: others, input: input, peers: peers, links: links)
    }

    /// Everyone hears everyone until nothing more happens.
    private func sync(_ w: World) async {
        for _ in 0..<6 {
            for o in w.others { o.step(now) }
            await settle()
            w.c.advanceGame()
            await settle()
        }
    }

    /// `host` (the first teammate) opens the quiz with a seed that makes `first` draw first, everyone else says yes, and recruiting runs out.
    /// `meJoins: false` leaves me watching.
    private func lock(_ w: World, first: String, meJoins: Bool = true, joining: [Node]? = nil) async {
        let joiners = joining ?? Array(w.others.dropFirst())
        let players = (meJoins ? [w.me.id] : []) + [w.b.id] + joiners.map(\.id)
        let seed = (UInt64(1)...5000).first { PlazaDraw.order(players: players, seed: $0).first == first }!
        w.b.engine.makeSeed = { seed }
        XCTAssertTrue(w.b.engine.open(.draw, now: now))
        await sync(w)
        if meJoins { press(w.c, yKey) }
        await settle()
        for o in joiners {
            o.step(now)
            o.engine.answer(join: true, now: now)
            o.tell()
        }
        await sync(w)
        now += PlazaGame.recruitSeconds
        await sync(w)
        XCTAssertEqual(Set(w.c.gameState?.players ?? []), Set(players), "test precondition")
        XCTAssertEqual(w.c.gameState?.draw?.order.first, first, "test precondition")
    }

    /// The intro (the first turn's countdown) runs out: whoever draws now has drawn their word and opens the drawing.
    private func beginTurn(_ w: World) async {
        now += PlazaGame.countdownSeconds + 1
        await sync(w)
    }

    /// The teammate whose turn it is (on this build) has been drawing since the intro ended; everyone has heard.
    private func teammateIsDrawing(_ w: World, _ n: Node) async {
        XCTAssertNotNil(n.engine.state?.draw?.drawAt, "test precondition: the drawing is open")
        n.tell()
        await sync(w)
    }

    /// An older app's drawer opens its word field (made with the pure rule) and everyone hears it. From now on that Node is never ticked.
    /// Call it after the lock, once the intro has run out.
    private func olderOpensWordField(_ w: World, _ n: Node) async {
        n.older = true
        _ = n.engine.learn(PlazaDraw.opened(n.engine.state!, by: n.id, at: now.timeIntervalSince1970), now: now)
        n.tell()
        await sync(w)
    }

    /// The older app's drawer has typed a word; drawing begins.
    private func olderSetsWord(_ w: World, _ n: Node) async {
        XCTAssertNotNil(n.engine.state?.draw?.entryAt, "test precondition: the word field is open")
        _ = n.engine.learn(PlazaDraw.wordSet(n.engine.state!, by: n.id, at: now.timeIntervalSince1970), now: now)
        n.tell()
        await sync(w)
    }

    /// I am the first drawer and the drawing runs.
    private func myDrawing(_ w: World) async {
        await lock(w, first: w.me.id)
        await beginTurn(w)
        XCTAssertEqual(w.c.drawBoard?.canDraw, true, "test precondition")
    }

    private func stroke(_ w: World, seq: Int, _ points: [Int], turn: Int = 0, color: Int = 2) -> TeamDraw {
        TeamDraw(game: w.c.gameState!.id, turn: turn, seq: seq, op: .stroke, color: color, width: 1, points: points)
    }

    private func encoded(_ m: TeamMessage) -> String { String(decoding: (try? TeamWire.encode(m)) ?? Data(), as: UTF8.self) }

    /// What I sent to one teammate, in order.
    private func sentDraws(_ w: World, to n: Node) -> [TeamDraw] {
        w.me.transport.sent.filter { $0.peer == w.peers[n.id] }.compactMap { if case .draw(let d) = $0.message { d } else { nil } }
    }

    /// The chat lines I sent (to one teammate: each goes to all).
    private func sentChats(_ w: World) -> [String] {
        w.me.transport.sent.filter { $0.peer == w.peers[w.b.id] }.compactMap { if case .chat(let c) = $0.message { c.text } else { nil } }
    }

    // MARK: the board for mouse input

    private var panelHost: RecordingPanelHost?

    /// The board rendered in the controller's own HUD, so that the mouse goes through `hud.handleMouse` as it does in the window.
    private func attachHUD(_ w: World, size: CGSize? = nil) async {
        if let size { viewport = size }
        let host = RecordingPanelHost()
        panelHost = host
        w.c.hud.host = host
        w.c.hud.setViewport(viewport, scale: 2)
        await settle()
    }

    private func point(_ w: World, x: Int, y: Int) -> CGPoint {
        let panel = w.c.hud.panels.first { $0.id == .drawBoard } as! PlazaDrawPanel
        let placed = panel.layout(in: viewport, scale: 2, text: w.c.hud.graphics.text)
        let frame = w.c.hud.layout(viewport: viewport, scale: 2)[.drawBoard]!
        let n = CGFloat(placed.cell) / 2
        return CGPoint(x: frame.minX + placed.canvas.minX + (CGFloat(x) + 0.5) * n, y: frame.minY + placed.canvas.minY + (CGFloat(y) + 0.5) * n)
    }

    @discardableResult
    private func mouse(_ w: World, _ kind: PlazaMouseEvent.Kind, x: Int, y: Int) -> Bool {
        w.c.hud.handleMouse(PlazaMouseEvent(kind: kind, location: point(w, x: x, y: y)), in: .drawBoard)
    }

    // MARK: - My turn

    /// My word is picked when my turn comes: the board shows it during the wait, no chat field opens, and drawing starts when the wait ends.
    func testMyTurnShowsTheWordWhileIWaitAndTheDrawingStartsWithoutTyping() async {
        let w = await world()
        await lock(w, first: w.me.id)
        let wait = L(.ko).plazaDrawNextWord(word: word, seconds: Int(PlazaGame.countdownSeconds))
        XCTAssertEqual(w.c.drawBoard?.cover, wait, "the word is on the board during the countdown")
        XCTAssertFalse(w.input.isOpen, "nothing to type")
        XCTAssertEqual(w.c.drawBoard?.canDraw, false, "no drawing before the wait ends")
        await beginTurn(w)
        XCTAssertFalse(w.input.isOpen, "no field opened by itself")
        XCTAssertEqual(w.c.drawBoard?.canDraw, true)
        XCTAssertEqual(w.c.drawBoard?.foot, .tools(word: word))
        for o in w.others {
            let theirs = o.session.members[w.me.id]?.game
            XCTAssertNotNil(theirs?.draw?.drawAt, "they know the drawing began")
            XCTAssertFalse(String(decoding: (try? JSONEncoder().encode(theirs)) ?? Data(), as: UTF8.self).contains(word), "the word is not in the state")
        }
        XCTAssertFalse(w.me.transport.sent.contains { encoded($0.message).contains(word) }, "the word was in no message I sent")
        w.c.showChat(memberID: w.b.id, text: word)
        await settle()
        XCTAssertEqual(w.c.gameState?.draw?.last?.solver, w.b.id, "a teammate's guess with that word ends the turn")
    }

    func testATeammatesRightAnswerEndsMyTurnAndScores() async {
        let w = await world()
        await myDrawing(w)
        w.c.showChat(memberID: w.b.id, text: word + "!")
        await settle()
        let scores = w.c.gameState?.draw?.scores
        XCTAssertEqual(scores?[w.b.id], PlazaDraw.guessPoints)
        XCTAssertEqual(scores?[w.me.id], PlazaDraw.drawerPoints)
        XCTAssertEqual(w.c.gameTitle, PlazaGameView.Title(text: L(.ko).plazaDrawRightBy(nickname: "가"), tone: .win), "everyone but the solver reads who solved it")
        XCTAssertEqual(w.c.gameState?.draw?.last?.solver, w.b.id)
    }

    func testAWrongAnswerDoesNotEndMyTurn() async {
        let w = await world()
        await myDrawing(w)
        w.c.showChat(memberID: w.b.id, text: "사과인가")
        await settle()
        XCTAssertEqual(w.c.gameState?.draw?.turn, 0)
        XCTAssertNil(w.c.gameTitle)
    }

    func testICannotSayMyOwnWord() async {
        let w = await world()
        await myDrawing(w)
        press(w.c, returnKey)
        XCTAssertEqual(w.input.purpose, .chat)
        w.input.type("이건 사 과야")
        XCTAssertFalse(w.input.submit())
        XCTAssertTrue(w.input.isOpen, "the line stays")
        XCTAssertEqual(w.c.banner, L(.ko).plazaDrawOwnWordBlocked)
        XCTAssertEqual(sentChats(w), [])
        w.input.type("과일이야")
        XCTAssertTrue(w.input.submit())
        XCTAssertEqual(sentChats(w), ["과일이야"])
    }

    // MARK: - Guessing

    /// A teammate (the first drawer) is drawing and I have opened the chat line to guess.
    private func guessing(_ w: World) async {
        await lock(w, first: w.b.id)
        await beginTurn(w)
        await teammateIsDrawing(w, w.b)
        press(w.c, returnKey)
        XCTAssertTrue(w.input.isOpen, "test precondition")
        XCTAssertEqual(w.input.purpose, .chat, "test precondition")
    }

    func testAGuessLeavesTheLineOpenAndEmptyForTheNextGuess() async {
        let w = await world()
        await guessing(w)
        w.input.type("배")
        XCTAssertFalse(w.input.submit(), "the field is not closed")
        XCTAssertTrue(w.input.isOpen, "the next guess is typed straight away: a closed field sends its letters to the plaza's shortcut keys")
        XCTAssertEqual(w.input.text, "", "the guess is out of the line")
        XCTAssertEqual(sentChats(w), ["배"])
        now += 1
        w.input.type("감")
        w.input.submit()
        XCTAssertTrue(w.input.isOpen)
        XCTAssertEqual(w.input.text, "")
        XCTAssertEqual(sentChats(w), ["배", "감"])
        w.input.close()   // Esc
        XCTAssertFalse(w.input.isOpen, "Esc still closes it")
    }

    /// The habit from the chat (Enter opens the line again) must not close the line that is already open.
    func testEnterOnAnEmptyGuessLineKeepsItOpen() async {
        let w = await world()
        await guessing(w)
        XCTAssertFalse(w.input.submit())
        XCTAssertTrue(w.input.isOpen)
        w.input.type("   ")
        XCTAssertFalse(w.input.submit())
        XCTAssertTrue(w.input.isOpen)
        XCTAssertEqual(sentChats(w), [])
    }

    func testAGuessSentTooSoonStaysInTheLine() async {
        let w = await world()
        await guessing(w)
        w.input.type("배")
        w.input.submit()
        w.input.type("감")   // within the chat's interval
        XCTAssertFalse(w.input.submit())
        XCTAssertEqual(w.input.text, "감", "the line is not emptied when nothing was sent")
        XCTAssertEqual(sentChats(w), ["배"])
    }

    func testALineSentWhenNoGuessCanBeMadeClosesTheField() async {
        let w = await world()
        await lock(w, first: w.b.id)
        // the intro is still counting down: nothing is being drawn yet
        press(w.c, returnKey)
        w.input.type("기대돼")
        XCTAssertTrue(w.input.submit())
        XCTAssertFalse(w.input.isOpen, "nothing is being drawn: a chat line as always")
        XCTAssertEqual(sentChats(w), ["기대돼"])
    }

    func testTheDrawersOwnLineClosesTheField() async {
        let w = await world()
        await myDrawing(w)
        press(w.c, returnKey)
        w.input.type("어렵다")
        XCTAssertTrue(w.input.submit())
        XCTAssertFalse(w.input.isOpen)
    }

    func testAWatchersLineClosesTheField() async {
        let w = await world()
        await lock(w, first: w.b.id, meJoins: false)
        await beginTurn(w)
        await teammateIsDrawing(w, w.b)
        press(w.c, returnKey)
        w.input.type("배")
        XCTAssertTrue(w.input.submit(), "a watcher cannot guess")
        XCTAssertFalse(w.input.isOpen)
    }

    private func drawer(_ w: World) -> String? {
        w.c.gameState?.draw.flatMap { $0.order.indices.contains($0.turn) ? $0.order[$0.turn] : nil }
    }

    /// Teammates draw and nobody solves it, with `during` run in each drawing, until the turn that just ended leaves me as the next drawer
    /// (its result is showing).
    private func teammatesDrawUntilIAmNext(_ w: World, during: () -> Void) async {
        for _ in 0..<3 {
            guard let who = w.others.first(where: { $0.id == drawer(w) }) else { break }
            await teammateIsDrawing(w, who)
            now += 1
            during()
            now += PlazaDraw.drawSeconds + 1
            await sync(w)
            if drawer(w) == w.me.id { return }
            now += PlazaDraw.revealSeconds + 1
            await sync(w)
        }
        XCTFail("test precondition: my turn comes")
    }

    /// The line kept open for guesses closes when my own drawing begins, not before: while my result-showing wait runs it stays under the
    /// fingers, and the board shows me my word.
    func testTheLineKeptForGuessesClosesWhenMyDrawingBegins() async {
        let w = await world()
        await lock(w, first: w.b.id)
        await beginTurn(w)
        await teammatesDrawUntilIAmNext(w) {
            if !w.input.isOpen { press(w.c, returnKey) }
            w.input.type("배")
            XCTAssertFalse(w.input.submit(), "test precondition: the line was kept open")
        }
        XCTAssertTrue(w.input.isOpen, "the turn's end does not close the line under the fingers")
        XCTAssertEqual(w.c.drawBoard?.foot, .lines([L(.ko).plazaDrawNextWord(word: word, seconds: Int(PlazaDraw.revealSeconds)), L(.ko).plazaDrawResultNoPoints]),
                       "my word is on the board while the result shows")
        w.input.type("아깝")   // half a line typed while the result shows
        now += PlazaDraw.revealSeconds - 1
        w.c.advanceGame()
        XCTAssertTrue(w.input.isOpen, "still my wait")
        now += 2
        w.c.advanceGame()   // one step: my drawing begins
        XCTAssertEqual(w.c.drawBoard?.canDraw, true, "test precondition: my drawing began")
        XCTAssertFalse(w.input.isOpen, "the kept line made way for my drawing")
        XCTAssertEqual(sentChats(w).filter { $0 != "배" }, [], "the half line was not sent")
    }

    /// A chat line I opened myself after the guessing stays open when my drawing begins: only the line a guess kept open makes way.
    func testAChatLineIOpenedMyselfStaysOpenWhenMyDrawingBegins() async {
        let w = await world()
        await lock(w, first: w.b.id)
        await beginTurn(w)
        await teammatesDrawUntilIAmNext(w) {
            if !w.input.isOpen { press(w.c, returnKey) }
            w.input.type("배")
            XCTAssertFalse(w.input.submit(), "test precondition: the line was kept open")
            w.input.close()   // Esc
        }
        press(w.c, returnKey)
        w.input.type("안녕")
        now += PlazaDraw.revealSeconds + 1
        await sync(w)
        XCTAssertEqual(w.c.drawBoard?.canDraw, true, "test precondition: my drawing began")
        XCTAssertTrue(w.input.isOpen)
        XCTAssertEqual(w.input.text, "안녕", "my chat line is not thrown away")
    }

    /// A line the kept line turned into (sent as plain chat between turns) is an ordinary chat line again.
    func testAfterTheTurnTheKeptLineSendsAndClosesAsAChatLine() async {
        let w = await world()
        await guessing(w)
        w.input.type("배")
        w.input.submit()
        now += PlazaDraw.drawSeconds + 1
        await sync(w)
        XCTAssertNotNil(w.c.gameState?.draw?.last, "test precondition: the turn ended")
        XCTAssertTrue(w.input.isOpen)
        w.input.type("아깝다")
        XCTAssertTrue(w.input.submit())
        XCTAssertFalse(w.input.isOpen)
    }

    #if os(macOS)
    /// The same through the real window and the real field (built, never shown): a guess leaves the field's own editor in place with the keyboard,
    /// and neither Enter nor Tab on the emptied line closes it.
    func testGuessingThroughTheRealFieldKeepsItsEditor() async throws {
        let me = node("나")
        let others = [node("가"), node("다")]
        let prefs = PlazaPreferences(defaults: TestDefaults.make(suite: "plaza.draw.prefs.\(UUID())"))
        prefs.saveLastTile(TilePoint(x: 10, y: 6))
        let autosave = "PlazaDrawControllerTests.\(UUID())"
        let shell = PlazaMacWindow(autosaveName: autosave, styleMask: [.borderless], front: { _ in })
        let c = PlazaWindowController(preferences: prefs, loader: PlazaCharacterLoader(fetcher: EmptyFetcher()),
                                      nickname: { "나" }, memberID: { me.settings.memberID },
                                      subject: { .init(speciesID: 25, isShiny: false) },
                                      myRosterEntry: { nil }, session: me.session, clock: { [unowned self] in now },
                                      renderCheckSleep: Self.park, focusTickSleep: Self.park,
                                      dittoLoopSleep: ParkedDitto.loopSleep, dittoSeed: { ParkedDitto.seed },
                                      shell: shell)
        c.setDrawWordForTesting { _ in "사과" }
        c.show()
        defer {
            shell.stopPresenting()
            shell.dismantle()
            c.handleClose()
            NSWindow.removeFrame(usingName: autosave)
        }
        var peers: [String: TeamPeerID] = [:]
        var links: [FakeConnection] = []
        for o in others {
            let link = hub.connect(me.transport, to: o.transport)
            links.append(link)
            peers[o.id] = link.peerID(on: me.transport)
        }
        hub.connect(others[0].transport, to: others[1].transport)
        await settle()
        for (i, o) in others.enumerated() {
            o.session.updatePlazaPosition(inPlaza: true, tile: TilePoint(x: 11 + i, y: 6), facing: .left, isWalking: false, isFlushed: false)
        }
        await settle()
        let w = World(c: c, me: me, others: others, input: PlazaTypingChatInput(), peers: peers, links: links)
        let input = try XCTUnwrap(c.chatInputForTesting as? PlazaChatInput)
        let window = try XCTUnwrap(shell.windowForTesting)
        func editor() throws -> NSTextView { try XCTUnwrap(input.field.currentEditor() as? NSTextView) }
        func enter() throws { try editor().doCommand(by: #selector(NSResponder.insertNewline(_:))) }

        await lock(w, first: w.b.id)
        await beginTurn(w)
        await teammateIsDrawing(w, w.b)
        press(c, returnKey)
        XCTAssertTrue(input.isOpen, "test precondition")
        let first = try editor()
        first.insertText("배", replacementRange: first.selectedRange())
        try enter()
        XCTAssertEqual(sentChats(w), ["배"])
        XCTAssertTrue(input.isOpen)
        XCTAssertFalse(input.view.isHidden)
        XCTAssertTrue(window.firstResponder === (try editor()), "the field keeps the keyboard")
        XCTAssertEqual(try editor().string, "")
        try enter()   // the chat's habit: Enter to open the line again
        XCTAssertTrue(input.isOpen, "Enter on the empty line does not close it")
        try editor().doCommand(by: #selector(NSResponder.insertTab(_:)))
        XCTAssertTrue(input.isLoud)
        XCTAssertTrue(input.isOpen, "nor does the megaphone on the empty line")
        try editor().doCommand(by: #selector(NSResponder.insertTab(_:)))
        XCTAssertFalse(input.isLoud)
        XCTAssertTrue(window.firstResponder === (try editor()))
        now += 1
        let second = try editor()
        second.setMarkedText("ㄱ", selectedRange: NSRange(location: 1, length: 0), replacementRange: second.selectedRange())
        second.insertText("감", replacementRange: second.markedRange())
        try enter()
        XCTAssertEqual(sentChats(w), ["배", "감"], "the second guess is whole")
        XCTAssertTrue(input.isOpen)
        try editor().doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        XCTAssertFalse(input.isOpen, "Esc closes it")
        XCTAssertTrue(window.firstResponder === shell.skViewForTesting, "and the plaza has the keys again")
    }
    #endif

    // MARK: - Strokes out

    func testMyStrokesGoOutInBatchesAndASnapshotFollowsANewcomer() async {
        let w = await world()
        await myDrawing(w)
        await attachHUD(w)
        let path = (0..<96).map { ($0, 0) } + (1...4).map { (95, $0) }
        XCTAssertEqual(path.count, 100)
        XCTAssertTrue(mouse(w, .down, x: path[0].0, y: path[0].1))
        for p in path.dropFirst() { mouse(w, .moved, x: p.0, y: p.1) }
        mouse(w, .up, x: path.last!.0, y: path.last!.1)
        let strokes = sentDraws(w, to: w.b).filter { $0.op == .stroke }
        XCTAssertEqual(strokes.map { ($0.points?.count ?? 0) / 2 }, [64, 37], "at most 64 points a message, the rest when the stroke ends")
        XCTAssertEqual(strokes.map(\.seq), [1, 2])
        XCTAssertEqual(strokes.map(\.turn), [0, 0])
        for pair in zip(strokes, strokes.dropFirst()) {
            XCTAssertEqual(Array(pair.1.points?.prefix(2) ?? []), Array(pair.0.points?.suffix(2) ?? []), "a message starts where the one before ended")
        }
        var rebuilt: [Int] = []
        for s in strokes { rebuilt += rebuilt.isEmpty ? (s.points ?? []) : Array((s.points ?? []).dropFirst(2)) }
        XCTAssertEqual(rebuilt, path.flatMap { [$0.0, $0.1] }, "together they are the whole stroke")
        XCTAssertEqual(sentDraws(w, to: w.b).filter { $0.op == .snapshot }.count, 0)

        // A member who was not in the plaza appears in it: one snapshot of my canvas, to everyone.
        w.d.session.updatePlazaPosition(inPlaza: false, tile: nil, facing: nil, isWalking: false, isFlushed: false)
        await sync(w)
        XCTAssertEqual(sentDraws(w, to: w.b).filter { $0.op == .snapshot }.count, 0, "someone leaving is no reason")
        w.d.session.updatePlazaPosition(inPlaza: true, tile: TilePoint(x: 12, y: 6), facing: .left, isWalking: false, isFlushed: false)
        await sync(w)
        let snapshots = sentDraws(w, to: w.b).filter { $0.op == .snapshot }
        XCTAssertEqual(snapshots.count, 1)
        XCTAssertEqual(snapshots.first?.seq, 2, "the last message it includes")
        let cells = snapshots.first?.cells.flatMap { Data(base64Encoded: $0) }.flatMap { PlazaDrawCanvas(packed: $0) }
        XCTAssertEqual(cells, w.c.drawCanvas)
        XCTAssertNotEqual(cells, PlazaDrawCanvas())
        XCTAssertEqual(sentDraws(w, to: w.d).filter { $0.op == .snapshot }.count, 1)
    }

    func testClearingTheCanvasIsSentAndTheNextStrokeFollowsIt() async throws {
        let w = await world()
        await myDrawing(w)
        await attachHUD(w)
        mouse(w, .down, x: 3, y: 3)
        mouse(w, .up, x: 3, y: 3)
        w.c.drawModel.canvas.clear()
        let panel = try XCTUnwrap(w.c.hud.panels.first { $0.id == .drawBoard } as? PlazaDrawPanel)
        panel.onClear?()
        mouse(w, .down, x: 5, y: 5)
        mouse(w, .up, x: 5, y: 5)
        XCTAssertEqual(sentDraws(w, to: w.b).map(\.op), [.stroke, .clear, .stroke])
        XCTAssertEqual(sentDraws(w, to: w.b).map(\.seq), [1, 2, 3])
    }

    func testAFillGoesOutAsASnapshotAtOnce() async throws {
        let w = await world()
        await myDrawing(w)
        await attachHUD(w)
        mouse(w, .down, x: 3, y: 3)   // a stroke still held (the button is down)
        mouse(w, .moved, x: 4, y: 3)
        let panel = try XCTUnwrap(w.c.hud.panels.first { $0.id == .drawBoard } as? PlazaDrawPanel)
        XCTAssertTrue(w.c.drawModel.canvas.fill(x: 40, y: 40, color: 16))
        panel.onFill?()
        XCTAssertEqual(sentDraws(w, to: w.b).map(\.op), [.stroke, .snapshot], "the held stroke goes out first")
        let sent = sentDraws(w, to: w.b)
        XCTAssertEqual(sent[1].seq, sent[0].seq, "the snapshot carries the last stroke's seq")
        let cells = sent[1].cells.flatMap { Data(base64Encoded: $0) }.flatMap { PlazaDrawCanvas(packed: $0) }
        XCTAssertEqual(cells, w.c.drawModel.canvas)
        mouse(w, .up, x: 4, y: 3)
        mouse(w, .down, x: 8, y: 8)
        mouse(w, .up, x: 8, y: 8)
        XCTAssertEqual(sentDraws(w, to: w.b).last?.seq, sent[0].seq + 1, "the next stroke is one more")
    }

    func testAFillIsNotSentWhenIAmNotDrawing() async throws {
        let w = await world()
        await lock(w, first: w.b.id)
        await beginTurn(w)
        await teammateIsDrawing(w, w.b)
        await attachHUD(w)
        let panel = try XCTUnwrap(w.c.hud.panels.first { $0.id == .drawBoard } as? PlazaDrawPanel)
        let before = w.me.transport.sent.count
        panel.onFill?()
        XCTAssertEqual(w.me.transport.sent.count, before, "a guesser's fill sends nothing")
    }

    func testATeammatesSnapshotWithTheNewColoursReplacesMyCanvas() async {
        let w = await world()
        await lock(w, first: w.b.id)
        await beginTurn(w)
        await teammateIsDrawing(w, w.b)
        var theirs = PlazaDrawCanvas()
        XCTAssertTrue(theirs.fill(x: 10, y: 10, color: 16))
        let id = w.c.gameState!.id
        w.c.showDraw(from: w.b.id, TeamDraw(game: id, turn: 0, seq: 1, op: .snapshot, cells: theirs.packed().base64EncodedString()))
        XCTAssertEqual(w.c.drawCanvas, theirs)
        XCTAssertEqual(w.c.drawCanvas[10, 10], 16)
    }

    func testAnOverlayOpenedMidStrokeEndsTheStroke() async {
        let w = await world()
        await myDrawing(w)
        await attachHUD(w)
        mouse(w, .down, x: 0, y: 0)
        mouse(w, .moved, x: 1, y: 0)
        mouse(w, .moved, x: 2, y: 0)
        press(w.c, mKey)
        guard case .gameMenu = w.c.overlayContent else { return XCTFail("the menu is open") }
        mouse(w, .moved, x: 8, y: 0)
        mouse(w, .moved, x: 9, y: 0)
        mouse(w, .up, x: 9, y: 0)
        XCTAssertEqual(w.c.drawCanvas[2, 0], 1)
        XCTAssertEqual(w.c.drawCanvas[6, 0], 0, "the stroke stopped at the last point before the overlay")
        XCTAssertEqual(w.c.drawCanvas[9, 0], 0)
        XCTAssertEqual(sentDraws(w, to: w.b).filter { $0.op == .stroke }.last?.points?.suffix(2).map { $0 }, [2, 0], "and what was held went out")
        w.c.chooseGame(index: 0)   // the menu says the game is busy and closes
        XCTAssertEqual(w.c.overlayContent, .none)
        mouse(w, .down, x: 10, y: 3)
        mouse(w, .moved, x: 11, y: 3)
        mouse(w, .up, x: 11, y: 3)
        XCTAssertEqual(w.c.drawCanvas[10, 3], 1, "the next press draws")
        XCTAssertEqual(w.c.drawCanvas[11, 3], 1)
    }

    func testPhotoModeStartedMidStrokeEndsTheStroke() async {
        let w = await world()
        await myDrawing(w)
        await attachHUD(w)
        mouse(w, .down, x: 0, y: 0)
        mouse(w, .moved, x: 1, y: 0)
        w.scene.enterPhotoMode()
        mouse(w, .moved, x: 8, y: 0)
        mouse(w, .up, x: 8, y: 0)
        XCTAssertEqual(w.c.drawCanvas[1, 0], 1)
        XCTAssertEqual(w.c.drawCanvas[6, 0], 0, "nothing is drawn after photo mode began")
        w.scene.exitPhotoMode()
        mouse(w, .moved, x: 20, y: 0)
        XCTAssertEqual(w.c.drawCanvas[20, 0], 0, "no capture was left behind")
        mouse(w, .down, x: 10, y: 3)
        mouse(w, .up, x: 10, y: 3)
        XCTAssertEqual(w.c.drawCanvas[10, 3], 1, "the next press draws")
    }

    func testTheCanvasClearsWhenTheTurnChanges() async {
        let w = await world()
        await myDrawing(w)
        w.c.drawModel.canvas.stroke(points: [5, 5, 40, 5], color: 4, width: 3)
        w.c.drawModel.tool = .fill
        w.c.drawModel.color = 4
        w.c.drawModel.penWidth = 1
        w.c.drawModel.eraserWidth = 9
        w.c.showChat(memberID: w.b.id, text: word)
        await sync(w)
        XCTAssertEqual(w.c.gameState?.draw?.turn, 1)
        XCTAssertEqual(w.c.drawCanvas, PlazaDrawCanvas())
        XCTAssertEqual(w.c.drawModel.color, 1)
        XCTAssertEqual(w.c.drawModel.tool, .pen)
        XCTAssertEqual(w.c.drawModel.penWidth, 3)
        XCTAssertEqual(w.c.drawModel.eraserWidth, 5)
    }

    // MARK: - Strokes in

    func testATeammatesStrokesDrawOnMyCanvasOnlyFromTheDrawer() async {
        let w = await world()
        await lock(w, first: w.b.id)
        now += PlazaGame.countdownSeconds + 1
        await olderOpensWordField(w, w.b)   // an older app's drawer types its word: the field is open first
        let id = w.c.gameState!.id
        w.c.showDraw(from: w.b.id, stroke(w, seq: 1, [10, 10, 20, 10]))
        XCTAssertEqual(w.c.drawCanvas, PlazaDrawCanvas(), "the drawer's presence does not say drawing yet")
        await olderSetsWord(w, w.b)
        w.c.showDraw(from: w.d.id, stroke(w, seq: 1, [10, 12, 20, 12]))
        XCTAssertEqual(w.c.drawCanvas, PlazaDrawCanvas(), "not the drawer")
        w.c.showDraw(from: w.b.id, stroke(w, seq: 1, [10, 14, 20, 14], turn: 1))
        XCTAssertEqual(w.c.drawCanvas, PlazaDrawCanvas(), "not this turn")
        var other = stroke(w, seq: 1, [10, 16, 20, 16])
        other.game = id + "x"
        w.c.showDraw(from: w.b.id, other)
        XCTAssertEqual(w.c.drawCanvas, PlazaDrawCanvas(), "not this game")
        w.c.showDraw(from: w.b.id, stroke(w, seq: 1, [10, 18, 90, 18]))
        XCTAssertEqual(w.c.drawCanvas[15, 18], 2, "the drawer's stroke")
        XCTAssertEqual(w.c.drawCanvas[85, 18], 2)
        w.c.showDraw(from: w.b.id, stroke(w, seq: 2, [200, 5, 205, 5]))
        w.c.showDraw(from: w.b.id, TeamDraw(game: id, turn: 0, seq: 3, op: .stroke, color: 99, width: 1, points: [3, 3, 4, 4]))
        XCTAssertEqual(w.c.drawCanvas[3, 3], 0, "a colour that does not exist")
        w.c.showDraw(from: w.b.id, TeamDraw(game: id, turn: 0, seq: 3, op: .clear))
        XCTAssertEqual(w.c.drawCanvas, PlazaDrawCanvas(), "clear")
    }

    func testTheFirstStrokesAfterTheWordAreNotLost() async {
        let w = await world()
        w.me.session.onDraw = { [weak c = w.c] id, d in c?.showDraw(from: id, d) }
        await lock(w, first: w.b.id)
        now += PlazaGame.countdownSeconds + 1
        await olderOpensWordField(w, w.b)
        let first = stroke(w, seq: 1, [10, 10, 30, 10])
        // The drawer's presence and its first stroke arrive one right after the other: no game step and no turn of this plaza's own copy of the
        // members in between.
        _ = w.b.engine.learn(PlazaDraw.wordSet(w.b.engine.state!, by: w.b.id, at: now.timeIntervalSince1970), now: now)
        w.b.tell()
        w.b.session.sendDraw(first)
        XCTAssertEqual(w.c.drawCanvas[20, 10], 2, "drawn at once")
    }

    func testASnapshotReplacesTheCanvasAndOldStrokesAreIgnored() async {
        let w = await world()
        await lock(w, first: w.b.id)
        await beginTurn(w)
        await teammateIsDrawing(w, w.b)
        let id = w.c.gameState!.id
        w.c.showDraw(from: w.b.id, stroke(w, seq: 1, [60, 40, 70, 40]))
        var theirs = PlazaDrawCanvas()
        theirs.stroke(points: [5, 5, 30, 5], color: 3, width: 1)
        let snapshot = TeamDraw(game: id, turn: 0, seq: 5, op: .snapshot, cells: theirs.packed().base64EncodedString())
        w.c.showDraw(from: w.b.id, snapshot)
        XCTAssertEqual(w.c.drawCanvas, theirs, "the snapshot is the canvas now")
        w.c.showDraw(from: w.b.id, stroke(w, seq: 3, [50, 50, 60, 50]))
        XCTAssertEqual(w.c.drawCanvas, theirs, "a stroke the snapshot already holds is ignored")
        w.c.showDraw(from: w.b.id, stroke(w, seq: 5, [50, 50, 60, 50]))
        XCTAssertEqual(w.c.drawCanvas, theirs, "so is the one at its own number")
        w.c.showDraw(from: w.b.id, stroke(w, seq: 6, [50, 50, 60, 50]))
        XCTAssertEqual(w.c.drawCanvas[55, 50], 2, "the next one follows it")
        XCTAssertEqual(w.c.drawCanvas[10, 5], 3)
    }

    func testAnOversizedOrBrokenSnapshotChangesNothing() async {
        let w = await world()
        await lock(w, first: w.b.id)
        await beginTurn(w)
        await teammateIsDrawing(w, w.b)
        let id = w.c.gameState!.id
        for cells in [String(repeating: "A", count: TeamDraw.maxCellsBase64 + 4), "!!!!", Data([1, 2, 3]).base64EncodedString(),
                      Data([200, 99]).base64EncodedString()] {
            w.c.showDraw(from: w.b.id, TeamDraw(game: id, turn: 0, seq: 9, op: .snapshot, cells: cells))
            XCTAssertEqual(w.c.drawCanvas, PlazaDrawCanvas(), "\(cells.prefix(8))")
        }
        w.c.showDraw(from: w.b.id, stroke(w, seq: 1, [10, 10, 20, 10]))
        XCTAssertEqual(w.c.drawCanvas[15, 10], 2, "the numbering did not move")
    }

    func testTheViewerWhoIsNotPlayingSeesNoBoardAndNoDrawing() async {
        let w = await world()
        await lock(w, first: w.b.id, meJoins: false)
        await beginTurn(w)
        await teammateIsDrawing(w, w.b)
        XCTAssertNil(w.c.gameJoined)
        XCTAssertNil(w.c.drawBoard)
        w.c.showDraw(from: w.b.id, stroke(w, seq: 1, [10, 10, 20, 10]))
        XCTAssertEqual(w.c.drawCanvas, PlazaDrawCanvas())
        XCTAssertEqual(w.c.gameStatus?.hasPrefix("그림 퀴즈 진행 중"), true, "\(w.c.gameStatus ?? "")")
        XCTAssertNil(w.c.gameCard)
        XCTAssertNil(w.c.gameTitle)
        XCTAssertFalse(w.input.isOpen)
        // The game ends (the other player leaves): everyone in the plaza gets the ranking card.
        w.d.engine.leave(now: now, present: [w.b.id, w.me.id])
        w.d.tell()
        now += PlazaDraw.drawSeconds + 1
        await sync(w)
        XCTAssertNil(w.c.gameState?.endedAt, "the lack of players has to last 3 s first")
        now += PlazaBomb.absenceGrace + 1
        await sync(w)
        XCTAssertNotNil(w.c.gameState?.endedAt)
        XCTAssertEqual(w.c.gameCard?.title, L(.ko).plazaDrawRankingTitle)
        XCTAssertEqual(w.c.gameCard?.lines.count, 3, "the last result, then the two players")
        XCTAssertEqual(w.c.gameCard?.lines.first, L(.ko).plazaDrawResultTimeout(word: word), "the last turn timed out: its word is shown")
        XCTAssertNil(w.c.drawBoard)
    }

    // MARK: - What the view shows

    func testTheInvitationClosesAtEightPlayers() async {
        let w = await world(others: 8, mesh: false)
        let host = w.b
        XCTAssertTrue(host.engine.open(.draw, now: now))
        host.tell()
        await settle()
        w.c.advanceGame()
        await settle()
        let state = host.engine.state!
        func join(_ n: Int) async {
            for o in w.others.dropFirst().prefix(n) { o.session.updateGame(state, join: state.id) }
            await settle()
            w.c.advanceGame()
            await settle()
        }
        await join(6)   // the host and six: seven
        var button = w.c.gameCard?.buttons.first { $0.action == "join" }
        XCTAssertEqual(button?.isEnabled, true)
        XCTAssertEqual(w.c.gameCard?.lines.last, L(.ko).plazaDrawRecruiting(players: 7, seconds: Int(PlazaGame.recruitSeconds)))
        await join(7)   // eight
        button = w.c.gameCard?.buttons.first { $0.action == "join" }
        XCTAssertEqual(button?.isEnabled, false)
        XCTAssertEqual(w.c.gameCard?.lines.last, L(.ko).plazaDrawFull)
        XCTAssertTrue(w.c.gameCard?.lines.contains(L(.ko).plazaDrawRecruiting(players: 8, seconds: Int(PlazaGame.recruitSeconds))) == true)
        press(w.c, yKey)
        XCTAssertNil(w.c.gameJoined, "the Y key honours the disabled button")
    }

    func testPlayersAreRingedDuringTheQuiz() async {
        let w = await world()
        await lock(w, first: w.b.id)
        await beginTurn(w)
        XCTAssertEqual(w.scene.gameMarks, ["": .alive, w.b.id: .alive, w.d.id: .alive])
        XCTAssertFalse(w.scene.gameMarks.values.contains(.holder))
        XCTAssertEqual(Set(w.c.minimapDots.filter { $0.game == .alive }.map(\.id)), Set(w.all))
        XCTAssertNil(w.c.gameView.holder)
    }

    func testTheBoardAndTheHintFollowTheTurn() async {
        let w = await world()
        await lock(w, first: w.b.id)
        XCTAssertNotNil(w.c.drawBoard?.cover, "the countdown")
        now += PlazaGame.countdownSeconds + 1
        await olderOpensWordField(w, w.b)   // an older app's drawer types its word
        XCTAssertEqual(w.c.drawBoard?.cover, L(.ko).plazaDrawOtherEntry(nickname: "가", seconds: Int(PlazaDraw.wordSeconds)))
        XCTAssertEqual(w.c.drawBoard?.head, L(.ko).plazaDrawHead(turn: 1, of: 6, drawer: "가"))
        XCTAssertEqual(w.c.drawBoard?.canDraw, false)
        await olderSetsWord(w, w.b)
        XCTAssertNil(w.c.drawBoard?.cover)
        XCTAssertEqual(w.c.drawBoard?.foot, .lines([L(.ko).plazaDrawHintLater(seconds: Int(PlazaDraw.drawSeconds - PlazaDraw.lettersHintSeconds))]))
        XCTAssertEqual(w.c.hint, L(.ko).plazaDrawOtherDrawing)
        let hinted = PlazaDraw.hinted(w.b.engine.state!, by: w.b.id, letters: PlazaDraw.hints(elapsed: PlazaDraw.lettersHintSeconds + 1, word: word).letters, initials: nil)
        _ = w.b.engine.learn(hinted, now: now)
        w.b.tell()
        await sync(w)
        XCTAssertEqual(w.c.drawBoard?.foot, .lines([L(.ko).plazaDrawHintLetters(2)]), "the drawer's Mac publishes the hint")
    }

    func testTheTurnsResultShowsBetweenTurns() async {
        let w = await world()
        await lock(w, first: w.b.id)
        await beginTurn(w)
        await teammateIsDrawing(w, w.b)
        XCTAssertTrue(w.b.engine.guess(word, from: w.me.id, now: now, playing: Set(w.all)))
        w.b.tell()
        await sync(w)
        XCTAssertEqual(w.c.gameTitle, PlazaGameView.Title(text: L(.ko).plazaDrawRight, tone: .win))
        XCTAssertNil(w.c.drawBoard?.cover, "the drawing stays; the band says what it was")
        XCTAssertEqual(w.c.drawBoard?.band, L(.ko).plazaDrawBandSolved(word: word, drawer: "가", solver: "나"))
        XCTAssertEqual(w.c.drawBoard?.foot.linesValue?.first?.hasPrefix("다음은"), true)
        XCTAssertEqual(w.c.drawBoard?.foot.linesValue?.dropFirst().first, L(.ko).plazaDrawResultPoints(solver: "나", solverPoints: 10, drawer: "가", drawerPoints: 5))
    }

    // MARK: - The reveal keeps the finished drawing

    /// My turn ends with a right guess: the drawing I made stays (copied) for the reveal while the canvas is blank for the next turn.
    private func myFinishedDrawing(_ w: World) async -> PlazaDrawCanvas {
        await myDrawing(w)
        w.c.drawModel.canvas.stroke(points: [5, 5, 60, 5], color: 4, width: 3)
        let drawn = w.c.drawModel.canvas
        w.c.showChat(memberID: w.b.id, text: word)
        await sync(w)
        XCTAssertEqual(w.c.gameState?.draw?.turn, 1, "test precondition: the turn ended")
        return drawn
    }

    func testTheRevealKeepsTheFinishedDrawingAndTheCanvasIsBlank() async {
        let w = await world()
        let drawn = await myFinishedDrawing(w)
        XCTAssertNotEqual(drawn, PlazaDrawCanvas(), "test precondition")
        XCTAssertNotNil(w.c.drawBoard?.band)
        XCTAssertEqual(w.c.drawModel.kept, drawn)
        XCTAssertEqual(w.c.drawCanvas, PlazaDrawCanvas())
        // a late stroke of the old turn changes neither
        w.c.showDraw(from: w.b.id, stroke(w, seq: 9, [10, 30, 50, 30], turn: 0))
        XCTAssertEqual(w.c.drawModel.kept, drawn)
        XCTAssertEqual(w.c.drawCanvas, PlazaDrawCanvas())
    }

    func testTheKeptDrawingGoesWhenTheNextDrawingBegins() async {
        let w = await world()
        _ = await myFinishedDrawing(w)
        XCTAssertNotNil(w.c.drawModel.kept)
        now += PlazaDraw.revealSeconds + 1
        await sync(w)
        XCTAssertNotNil(w.c.drawBoard)
        XCTAssertNil(w.c.drawBoard?.band, "the next turn is on")
        XCTAssertNil(w.c.drawModel.kept)
    }

    func testTheKeptDrawingGoesWhenIClosePlazaDuringTheReveal() async {
        let w = await world()
        _ = await myFinishedDrawing(w)
        XCTAssertNotNil(w.c.drawModel.kept)
        w.c.handleClose()
        XCTAssertNil(w.c.drawModel.kept)
        XCTAssertNil(w.c.drawBoard)
    }

    func testATimeoutShowsTheTimeUpTitle() async {
        let w = await world()
        await lock(w, first: w.b.id)
        await beginTurn(w)
        await teammateIsDrawing(w, w.b)
        now += PlazaDraw.drawSeconds + 1
        await sync(w)
        XCTAssertEqual(w.c.gameTitle, PlazaGameView.Title(text: L(.ko).plazaDrawTimeUp, tone: .out))
        XCTAssertEqual(w.c.drawBoard?.band, L(.ko).plazaDrawBandTimeout(word: word, drawer: "가"))
        XCTAssertEqual(w.c.drawBoard?.foot.linesValue?.dropFirst().first, L(.ko).plazaDrawResultNoPoints)
    }

    // MARK: - Review round: guards and the time paths

    func testAStrokeIsNotSentAfterMyTurnEndedMidDrag() async {
        let w = await world()
        await myDrawing(w)
        await attachHUD(w)
        mouse(w, .down, x: 0, y: 0)
        mouse(w, .moved, x: 1, y: 0)
        mouse(w, .moved, x: 2, y: 0)
        let before = sentDraws(w, to: w.b).count
        w.c.showChat(memberID: w.b.id, text: word)   // a right guess ends my turn while the button is down
        await settle()
        XCTAssertEqual(w.c.gameState?.draw?.turn, 1)
        mouse(w, .moved, x: 3, y: 0)
        mouse(w, .moved, x: 4, y: 0)
        mouse(w, .up, x: 4, y: 0)
        await settle()
        XCTAssertEqual(sentDraws(w, to: w.b).count, before, "no drawing message left after the turn ended")
        XCTAssertEqual(w.c.drawCanvas, PlazaDrawCanvas())
    }

    func testAStrokeFromADrawerWhoLeftTheGameIsIgnored() async {
        let w = await world()
        await lock(w, first: w.b.id)
        await beginTurn(w)
        await teammateIsDrawing(w, w.b)
        w.c.showDraw(from: w.b.id, stroke(w, seq: 1, [10, 10, 20, 10]))
        XCTAssertEqual(w.c.drawCanvas[15, 10], 2, "test precondition: the drawer is heard")
        // Their own presence now says they are not in this game.
        w.b.session.updateGame(w.b.engine.state, join: nil)
        w.c.showDraw(from: w.b.id, stroke(w, seq: 2, [10, 20, 20, 20]))
        XCTAssertEqual(w.c.drawCanvas[15, 20], 0)
        w.b.tell()
        w.b.session.updatePlazaPosition(inPlaza: false, tile: nil, facing: nil, isWalking: false, isFlushed: false)
        w.c.showDraw(from: w.b.id, stroke(w, seq: 2, [10, 30, 20, 30]))
        XCTAssertEqual(w.c.drawCanvas[15, 30], 0, "nor from one who is not in the plaza")
    }

    func testAShortHeldStrokeGoesOutOnceTheIntervalHasPassed() async {
        let w = await world()
        await myDrawing(w)
        await attachHUD(w)
        mouse(w, .down, x: 0, y: 0)
        mouse(w, .moved, x: 1, y: 0)
        XCTAssertEqual(sentDraws(w, to: w.b).count, 0, "held: 2 points, no time has passed")
        now += PlazaWindowController.drawFlushInterval + 0.02
        w.c.advanceGame()
        let sent = sentDraws(w, to: w.b)
        XCTAssertEqual(sent.map(\.op), [.stroke])
        XCTAssertEqual(sent.first?.points, [0, 0, 1, 0])
        mouse(w, .up, x: 1, y: 0)
        XCTAssertEqual(sentDraws(w, to: w.b).count, 1, "nothing more was held")
    }

    func testASnapshotGoesOutEveryTenSecondsOnlyWhileThePictureChanged() async {
        let w = await world()
        await myDrawing(w)
        await attachHUD(w)
        func snapshots() -> Int { sentDraws(w, to: w.b).filter { $0.op == .snapshot }.count }
        now += PlazaWindowController.drawSnapshotInterval + 0.5
        w.c.advanceGame()
        XCTAssertEqual(snapshots(), 0, "an untouched canvas is not sent")
        mouse(w, .down, x: 4, y: 4)
        mouse(w, .up, x: 4, y: 4)
        w.c.advanceGame()
        XCTAssertEqual(snapshots(), 0, "the interval counts from the last look, not from the stroke")
        now += PlazaWindowController.drawSnapshotInterval + 0.5
        w.c.advanceGame()
        XCTAssertEqual(snapshots(), 1)
        now += PlazaWindowController.drawSnapshotInterval + 0.5
        w.c.advanceGame()
        XCTAssertEqual(snapshots(), 1, "unchanged since the last one")
        mouse(w, .down, x: 8, y: 8)
        mouse(w, .up, x: 8, y: 8)
        now += PlazaWindowController.drawSnapshotInterval + 0.5
        w.c.advanceGame()
        XCTAssertEqual(snapshots(), 2)
    }

    func testAMemberWhoJoinsThePlazaWithoutPlayingGetsASnapshotToo() async {
        let w = await world(others: 3)
        let watcher = w.others[2]
        watcher.session.updatePlazaPosition(inPlaza: false, tile: nil, facing: nil, isWalking: false, isFlushed: false)
        await settle()
        await lock(w, first: w.me.id, joining: [w.d])
        await beginTurn(w)
        func snapshots(_ n: Node) -> Int { sentDraws(w, to: n).filter { $0.op == .snapshot }.count }
        XCTAssertEqual(snapshots(w.b), 0)
        watcher.session.updatePlazaPosition(inPlaza: true, tile: TilePoint(x: 14, y: 6), facing: .left, isWalking: false, isFlushed: false)
        await sync(w)
        // Pinned: the drawer cannot tell who plays from who stands there, so everyone gets the snapshot; a viewer discards it.
        XCTAssertEqual(snapshots(w.b), 1)
        XCTAssertEqual(snapshots(watcher), 1)
    }

    func testWhenTheOthersLeaveTheGameEndsAndTheBoardAndTheRoomGoAway() async {
        let w = await world()
        await attachHUD(w, size: CGSize(width: 600, height: 372))
        // The drawer's panel is narrow enough now to clear the guide and the minimap on its own: it takes a full chat log to need the room.
        for i in 0..<8 { w.c.overlayBindings.chatLog.append(time: Date(), name: "지은", text: "추측 \(i)", color: PlazaColor(hex: 0xFF8A80)) }
        await lock(w, first: w.me.id)
        await beginTurn(w)
        await settle()
        XCTAssertNotNil(w.c.drawBoard)
        XCTAssertTrue(w.c.showsShortcutsFolded, "test precondition: the small window made room")
        for o in w.others {
            o.engine.leave(now: now, present: Set(w.all))
            o.tell()
        }
        now += PlazaDraw.wordSeconds + 1
        await sync(w)
        now += PlazaBomb.absenceGrace + 1
        await sync(w)
        XCTAssertNotNil(w.c.gameState?.endedAt)
        XCTAssertNil(w.c.drawBoard)
        XCTAssertFalse(w.input.isOpen)
        XCTAssertEqual(sentChats(w), [])
        await settle()
        XCTAssertFalse(w.c.showsShortcutsFolded, "the room is given back")
    }

    // MARK: - Closing

    func testClosingThePlazaTakesTheBoardAway() async {
        let w = await world()
        await lock(w, first: w.me.id)
        await beginTurn(w)
        XCTAssertNotNil(w.c.drawBoard)
        w.c.handleClose()
        XCTAssertNil(w.c.drawBoard)
        XCTAssertFalse(w.input.isOpen)
        XCTAssertEqual(w.c.drawCanvas, PlazaDrawCanvas())
        XCTAssertEqual(sentChats(w), [])
    }

    func testLeavingTheTeamClosesThePlazaAndTakesTheBoardAway() async {
        let w = await world()
        await myDrawing(w)
        XCTAssertNotNil(w.c.drawBoard)
        w.c.show()
        w.c.closeIfOpen()   // what the runtime does when the team is left
        XCTAssertNil(w.c.drawBoard)
        XCTAssertEqual(w.c.drawCanvas, PlazaDrawCanvas())
        XCTAssertNil(w.c.gameJoined)
    }

    // MARK: - Final review fixes

    /// The first drawer's turn runs out unanswered, turn after turn, until the game ends. `leaving` is a teammate whose plaza is closed.
    private func runToTheEnd(_ w: World, stepping nodes: [Node]) async {
        for _ in 0..<80 where w.c.gameState?.endedAt == nil {
            now += 5
            for n in nodes { n.step(now) }
            await sync(w)
        }
    }

    private func closePlaza(_ n: Node) {
        n.step(now)
        n.engine.leave(now: now, present: [])
        n.session.updatePlazaPosition(inPlaza: false, tile: nil, facing: nil, isWalking: false, isFlushed: false)
        n.tell()
    }

    func testAClosedPlazasFrozenQuizDoesNotBringTheFinishedGameBackOrBlockTheMenu() async {
        let w = await world()
        await lock(w, first: w.me.id)
        await beginTurn(w)
        closePlaza(w.d)   // its last copy is a running quiz, and it is never stepped again
        XCTAssertNotNil(w.d.engine.state?.draw)
        await runToTheEnd(w, stepping: [w.b])
        XCTAssertNotNil(w.c.gameState?.endedAt, "test precondition: the game ended without d")
        for _ in 0..<(Int(PlazaGame.endedKeep) / 5 + 4) {
            now += 5
            w.b.step(now)
            await sync(w)
        }
        for _ in 0..<12 {
            now += 5
            w.b.step(now)
            await sync(w)
            XCTAssertNil(w.c.gameState)
            XCTAssertNil(w.c.drawBoard)
            XCTAssertNil(w.c.gameCard)
        }
        press(w.c, mKey)
        guard case .gameMenu(let menu) = w.c.overlayContent else { return XCTFail("the menu opens") }
        XCTAssertNil(menu.blocked, "the menu is not told a game is running")
    }

    func testAMachineThatOnlyHearsAClosedPlazasQuizNeverAdoptsIt() async {
        let w = await world()
        await lock(w, first: w.b.id, meJoins: false)
        closePlaza(w.b)
        closePlaza(w.d)
        // A machine with no memory of the game joins the team now and hears only the two frozen copies.
        let late = node("차")
        let lateInput = PlazaTypingChatInput()
        let c2 = controller(late, input: lateInput)
        c2.prepareScene()
        hub.connect(late.transport, to: w.b.transport)
        hub.connect(late.transport, to: w.d.transport)
        await settle()
        w.b.tell()
        w.d.tell()
        await settle()
        XCTAssertEqual(late.session.members.values.filter { $0.game?.draw != nil }.count, 2, "test precondition: it holds both running copies")
        for _ in 0..<4 {
            c2.advanceGame()
            await settle()
        }
        XCTAssertNil(c2.gameState)
    }

    func testBeingIsolatedMidQuizShowsTheLostConnectionBannerAndTakesTheBoardAway() async {
        let w = await world()
        await lock(w, first: w.b.id)
        await beginTurn(w)
        XCTAssertNotNil(w.c.drawBoard)
        for link in w.links { hub.disconnect(link) }
        await settle()
        XCTAssertTrue(w.me.session.members.isEmpty, "test precondition: I hear nobody")
        now += 1
        w.c.advanceGame()
        XCTAssertNotNil(w.c.drawBoard, "not yet")
        now += PlazaGame.isolationLimit
        w.c.advanceGame()
        XCTAssertEqual(w.c.banner, L(.ko).plazaGameLostConnectionBanner)
        XCTAssertNil(w.c.drawBoard)
        XCTAssertNil(w.c.gameJoined)
    }

    func testASkippedTurnDoesNotFlashTimeUp() async {
        let w = await world()
        await lock(w, first: w.b.id)
        await beginTurn(w)
        w.b.engine.leave(now: now, present: Set(w.all))   // the drawer leaves mid-turn: the referee skips it, no word is shown
        w.b.tell()
        now += PlazaBomb.absenceGrace + 1
        await sync(w)
        now += PlazaBomb.absenceGrace + 1
        await sync(w)
        XCTAssertEqual(w.c.gameState?.draw?.last?.drawer, w.b.id, "test precondition: its turn was skipped")
        XCTAssertNil(w.c.gameState?.draw?.last?.word)
        XCTAssertNotEqual(w.c.gameTitle?.text, L(.ko).plazaDrawTimeUp)
        XCTAssertEqual(w.c.drawBoard?.foot, .lines([L(.ko).plazaDrawResultUnknown, L(.ko).plazaDrawResultNoPoints]))
    }

    func testPlayersWhoLeftTheQuizAreNotRinged() async {
        let w = await world()
        await lock(w, first: w.b.id)
        await beginTurn(w)
        XCTAssertEqual(Set(w.scene.gameMarks.keys), ["", w.b.id, w.d.id])
        w.d.engine.leave(now: now, present: Set(w.all))
        w.d.tell()
        await sync(w)
        XCTAssertNil(w.c.gameState?.endedAt, "two are left")
        XCTAssertEqual(Set(w.scene.gameMarks.keys), ["", w.b.id], "d left: no ring under d")
        XCTAssertEqual(Set(w.c.minimapDots.filter { $0.game == .alive }.map(\.id)), [w.me.id, w.b.id])
    }

    func testAnIsolatedPlayerWhoStillHearsTeammatesGetsTheOtherLine() async {
        let w = await world(others: 3)
        await lock(w, first: w.b.id, joining: [w.d])   // the third teammate does not play
        await beginTurn(w)
        hub.disconnect(w.links[0])   // b and d are gone from my view; I still hear the third teammate
        hub.disconnect(w.links[1])
        await settle()
        now += 1
        w.c.advanceGame()
        now += PlazaGame.isolationLimit
        w.c.advanceGame()
        XCTAssertEqual(w.c.banner, L(.ko).plazaGameLostPlayersBanner)
        XCTAssertNil(w.c.gameJoined)
    }

    // MARK: - The ranking card closes

    /// A quiz I only watch ends (one of its two players leaves): the ranking card is up in my plaza.
    private func endedWhileIWatch(_ w: World) async {
        await lock(w, first: w.b.id, meJoins: false)
        await beginTurn(w)
        await teammateIsDrawing(w, w.b)
        w.d.engine.leave(now: now, present: [w.b.id, w.me.id])
        w.d.tell()
        now += PlazaDraw.drawSeconds + 1
        await sync(w)
        now += PlazaBomb.absenceGrace + 1
        await sync(w)
        XCTAssertEqual(w.c.gameCard?.title, L(.ko).plazaDrawRankingTitle, "test precondition")
    }

    func testTheRankingCardClosesWithNAndStaysClosed() async {
        let w = await world()
        await endedWhileIWatch(w)
        XCTAssertEqual(w.c.gameCard?.buttons, [.init(label: L(.ko).plazaGameButtonClose, action: "decline")])
        press(w.c, PlazaKeyCode.n)
        XCTAssertNil(w.c.gameCard)
        for _ in 0..<5 {
            now += 1
            await sync(w)
            XCTAssertNil(w.c.gameCard, "the ended game is still heard: the card does not come back")
        }
        XCTAssertNotNil(w.c.gameState?.endedAt, "closing the card keeps the ended game")
    }

    func testTheRankingCardsButtonClosesIt() async {
        let w = await world()
        await endedWhileIWatch(w)
        w.c.gameAction("decline")
        XCTAssertNil(w.c.gameCard)
    }

    func testTheRankingCardLeavesByItselfAfterTwentySeconds() async {
        let w = await world()
        await endedWhileIWatch(w)
        now += PlazaDraw.rankingSeconds - 1
        await sync(w)
        XCTAssertEqual(w.c.gameCard?.title, L(.ko).plazaDrawRankingTitle)
        now += 1
        await sync(w)
        XCTAssertNil(w.c.gameCard)
        XCTAssertNotNil(w.c.gameState?.endedAt, "the ended game is kept for its minute")
    }

    /// An app that does not know `draw2` re-encodes the ended game without its payload (the defect-log 2026-12-15 `flags` class). The
    /// copy reaches me through a third member before the drawer's own copy; the ranking card must still show with the scores.
    func testAnEndRelayedWithoutItsPayloadStillShowsTheRanking() async {
        let w = await world()
        await lock(w, first: w.b.id)
        await beginTurn(w)
        await teammateIsDrawing(w, w.b)
        var full = try! XCTUnwrap(w.b.engine.state)
        var d = try! XCTUnwrap(full.draw)
        d.scores = [w.me.id: 10, w.b.id: 5, w.d.id: 0]
        d.turn = d.order.count
        d.step += 1
        full.draw = d
        full.endedAt = now.timeIntervalSince1970
        full.winner = w.me.id
        var stripped = full
        stripped.draw = nil
        // The drawer stands by (its own copy has not come yet); the third member relays the stripped end.
        w.b.older = true
        w.d.older = true
        _ = w.d.engine.learn(stripped, now: now)
        w.d.tell()
        await sync(w)
        XCTAssertNotNil(w.c.gameState?.endedAt, "test precondition: the resultless end won the merge")
        XCTAssertNil(w.c.gameState?.draw, "test precondition: it carries no payload")
        XCTAssertNotEqual(w.c.gameCard?.title, L(.ko).plazaDrawRankingTitle, "no scores to show yet")
        _ = w.b.engine.learn(full, now: now)
        w.b.tell()
        await sync(w)
        XCTAssertEqual(w.c.gameCard?.title, L(.ko).plazaDrawRankingTitle)
        let first = L(.ko).plazaDrawRankLine(rank: 1, name: "나", score: 10, tied: false)
        XCTAssertTrue(w.c.gameCard?.lines.contains(first) == true, "\(w.c.gameCard?.lines ?? [])")
    }
}
