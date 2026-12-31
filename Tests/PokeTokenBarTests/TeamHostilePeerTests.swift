import XCTest
@testable import PokeTokenBar

/// Frames only a modified app sends. Anyone with the team code can send them, so each test feeds the real session one.
@MainActor
final class TeamHostilePeerTests: XCTestCase {
    private let hub = FakeTransportHub()
    private let now = Date(timeIntervalSince1970: 1_793_242_800)   // 2026-10-29 12:00 KST
    private var clock = Date(timeIntervalSince1970: 1_793_242_800)
    private var dir: URL!
    private var suite = ""
    private var settings: TeamSettings!
    private var feed: TeamFeedStore!
    private var transport: FakeTeamTransport!
    private var session: TeamSession!
    private var profilesServed = 0
    private var bigEvents: [TeamEvent] = []
    private var reactionsToMine: [TeamReaction] = []

    private static let mon = TeamMonSummary(speciesID: 25, isShiny: false, form: nil, speciesName: "Pikachu", gender: nil)

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("TeamHostilePeerTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        suite = "ptb.test.team.hostile.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(TestDefaults.make(suite: suite))
        defaults.set("me", forKey: "team.memberID")
        settings = TeamSettings(defaults: defaults)
        var rng = SystemRandomNumberGenerator()
        settings.code = TeamCode.generate(using: &rng)
        settings.nickname = "나"
        settings.isEnabled = true
        feed = TeamFeedStore(fileURL: dir.appendingPathComponent("team-feed.json"), myMemberID: "me", clock: { [unowned self] in clock })
        transport = hub.makeTransport()
        session = TeamSession(settings: settings, feed: feed, transport: transport, profileProvider: { [unowned self] in
            profilesServed += 1
            return TeamMemberProfile(memberID: "me", nickname: "나", current: Self.mon, dex: [])
        }, clock: { [unowned self] in clock })
        session.onBigEvent = { [unowned self] in bigEvents.append($0) }
        session.onReactionToMine = { [unowned self] r, _ in reactionsToMine.append(r) }
        session.applySettings()
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
    }

    private final class Peer {
        let transport: FakeTeamTransport
        var peerID: TeamPeerID?
        var received: [TeamMessage] = []
        init(_ transport: FakeTeamTransport) { self.transport = transport }
    }

    /// Connects a bare endpoint with no session behind it, and says hello as `memberID`.
    private func join(_ memberID: String, version: Int = TeamWire.protocolVersion, current: TeamMonSummary = mon) -> Peer {
        let peer = Peer(hub.makeTransport())
        var rng = SystemRandomNumberGenerator()
        peer.transport.start(code: TeamCode.generate(using: &rng))
        peer.transport.onPeerConnected = { [unowned peer] id, _ in peer.peerID = id }
        peer.transport.onMessage = { [unowned peer] _, m in peer.received.append(m) }
        hub.connect(peer.transport, to: transport)
        say(.hello(TeamHello(memberID: memberID, nickname: "x", protocolVersion: version, current: current)), from: peer)
        return peer
    }

    private func say(_ m: TeamMessage, from peer: Peer) {
        guard let id = peer.peerID else { return }
        peer.transport.send(m, to: id)
    }

    private func day(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    private func event(_ id: String, author: String) -> TeamEvent {
        TeamEvent(id: id, authorID: author, authorNickname: author, kind: .hatch, speciesID: 25, fromSpeciesID: nil,
                  speciesName: "Pikachu", fromSpeciesName: nil, form: nil, isShiny: false, nature: nil, rarity: .common,
                  day: day(clock), occurredAt: clock)
    }

    private func reaction(_ id: String, on eventID: String, author: String) -> TeamReaction {
        TeamReaction(id: id, eventID: eventID, authorID: author, authorNickname: author, kind: .cute, text: nil, createdAt: clock)
    }

    // MARK: - Dance

    /// A modified app can send any `danceStyle` and as many dances as it likes. A huge or garbage style plays the default
    /// dance, and a flood only restarts the round: the plaza gains no nodes.
    func testAHugeDanceStyleAndAFloodOfDancesGrowNothing() async {
        let map = PlazaMapData.map
        let scene = PlazaScene(map: map, mapImage: PlazaTileArt.plainGrassImage(map), start: map.spawn, zoom: 2, nickname: "나")
        pinPlazaClock(scene)
        scene.size = CGSize(width: 960, height: 640)
        scene.applyMembers([PlazaSceneMember(memberID: "A", nickname: "A", isAway: false,
                                             tile: TilePoint(x: map.spawn.x + 2, y: map.spawn.y), facing: .down, isWalking: false)])
        scene.update(0)
        let nodes = scene.children.count
        var received = 0
        session.onEmote = { id, emote in
            received += 1
            if emote.kind == .dance { scene.playDance(memberID: id, style: emote.danceStyle) }
        }
        let peer = join("A")
        let huge = String(repeating: "x", count: 900_000)
        say(.emote(TeamEmote(kind: .dance, targetMemberID: nil, danceStyle: huge)), from: peer)
        XCTAssertEqual(received, 1)
        XCTAssertEqual(scene.danceStyle(memberID: "A"), .sway)
        for i in 0..<500 {
            say(.emote(TeamEmote(kind: .dance, targetMemberID: "someone", danceStyle: i.isMultiple(of: 2) ? "\u{0}\(i)" : "bigHop")), from: peer)
        }
        XCTAssertEqual(received, 501)
        XCTAssertEqual(scene.children.count, nodes)
        XCTAssertTrue(scene.isDancing(memberID: "A"))
    }

    // MARK: - Bell

    func testAnAbsurdBellIsDropped() async throws {
        let peer = join("hostile")
        for bad in [#"{"game":"g","clears":1,"flip":1,"ms":300,"right":true,"serial":0}"#,
                    #"{"game":"g","clears":1,"flip":1,"ms":-1,"right":true,"serial":1}"#] {
            let json = #"{"presence":{"_0":{"nickname":"x","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"tile":{"x":7,"y":8},"facing":"left","isWalking":true,"gameBell":\#(bad)}}}"#
            say(try JSONDecoder().decode(TeamMessage.self, from: Data(json.utf8)), from: peer)
            XCTAssertNil(session.members["hostile"]?.gameBell, bad)
            XCTAssertEqual(session.members["hostile"]?.tile, TilePoint(x: 7, y: 8), bad)
        }
        let ok = #"{"presence":{"_0":{"nickname":"x","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"tile":{"x":7,"y":8},"facing":"left","isWalking":true,"gameBell":{"game":"g","clears":1,"flip":1,"ms":300,"right":true,"serial":1}}}}"#
        say(try JSONDecoder().decode(TeamMessage.self, from: Data(ok.utf8)), from: peer)
        XCTAssertEqual(session.members["hostile"]?.gameBell?.serial, 1)
    }

    // MARK: - Choice

    func testAnAbsurdChoiceIsDropped() async throws {
        let peer = join("hostile")
        for bad in [#"{"game":"g","step":1,"take":true,"serial":0}"#,
                    #"{"game":"g","step":-1,"take":true,"serial":1}"#,
                    #"{"game":"g","step":100001,"take":true,"serial":1}"#,
                    #"{"game":"g","step":1,"take":true,"serial":1000001}"#,
                    #"{"game":"","step":1,"take":true,"serial":1}"#,
                    #"{"game":"\#(String(repeating: "x", count: TeamWire.maxFieldBytes + 1))","step":1,"take":true,"serial":1}"#,
                    // few characters, too many bytes
                    #"{"game":"\#(String(repeating: "한", count: TeamWire.maxFieldBytes / 3 + 1))","step":1,"take":true,"serial":1}"#] {
            let json = #"{"presence":{"_0":{"nickname":"x","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"tile":{"x":7,"y":8},"facing":"left","isWalking":true,"gameChoice":\#(bad)}}}"#
            say(try JSONDecoder().decode(TeamMessage.self, from: Data(json.utf8)), from: peer)
            XCTAssertNil(session.members["hostile"]?.gameChoice, bad)
            XCTAssertEqual(session.members["hostile"]?.tile, TilePoint(x: 7, y: 8), bad)
        }
        let ok = #"{"presence":{"_0":{"nickname":"x","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"tile":{"x":7,"y":8},"facing":"left","isWalking":true,"gameChoice":{"game":"g","step":1,"take":true,"serial":1}}}}"#
        say(try JSONDecoder().decode(TeamMessage.self, from: Data(ok.utf8)), from: peer)
        XCTAssertEqual(session.members["hostile"]?.gameChoice?.serial, 1)
    }

    func testAnAbsurdBidIsDropped() async throws {
        let peer = join("hostile")
        for bad in [#"{"game":"g","round":-1,"card":3}"#,
                    #"{"game":"g","round":15,"card":3}"#,
                    #"{"game":"g","round":1,"card":-1}"#,
                    #"{"game":"g","round":1,"card":16}"#,
                    #"{"game":"","round":1,"card":3}"#,
                    #"{"game":"\#(String(repeating: "x", count: TeamWire.maxFieldBytes + 1))","round":1,"card":3}"#,
                    // few characters, too many bytes
                    #"{"game":"\#(String(repeating: "한", count: TeamWire.maxFieldBytes / 3 + 1))","round":1,"card":3}"#] {
            let json = #"{"presence":{"_0":{"nickname":"x","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"tile":{"x":7,"y":8},"facing":"left","isWalking":true,"gameBid":\#(bad)}}}"#
            say(try JSONDecoder().decode(TeamMessage.self, from: Data(json.utf8)), from: peer)
            XCTAssertNil(session.members["hostile"]?.gameBid, bad)
            XCTAssertEqual(session.members["hostile"]?.tile, TilePoint(x: 7, y: 8), bad)
        }
        let ok = #"{"presence":{"_0":{"nickname":"x","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"tile":{"x":7,"y":8},"facing":"left","isWalking":true,"gameBid":{"game":"g","round":1,"card":3}}}}"#
        say(try JSONDecoder().decode(TeamMessage.self, from: Data(ok.utf8)), from: peer)
        XCTAssertEqual(session.members["hostile"]?.gameBid?.card, 3)
    }

    func testAnAbsurdFlagReportIsDropped() async throws {
        let peer = join("hostile")
        let big = String(repeating: "x", count: TeamWire.maxFieldBytes + 1)
        for bad in [#"{"game":"g","passed":99,"presses":3}"#,
                    #"{"game":"g","passed":1,"presses":-1}"#,
                    #"{"game":"\#(big)","passed":1,"presses":3}"#] {
            let json = #"{"presence":{"_0":{"nickname":"x","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"tile":{"x":7,"y":8},"facing":"left","isWalking":true,"gameFlag":\#(bad)}}}"#
            say(try JSONDecoder().decode(TeamMessage.self, from: Data(json.utf8)), from: peer)
            XCTAssertNil(session.members["hostile"]?.gameFlag, bad)
            XCTAssertEqual(session.members["hostile"]?.tile, TilePoint(x: 7, y: 8), bad)
        }
        let ok = #"{"presence":{"_0":{"nickname":"x","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"tile":{"x":7,"y":8},"facing":"left","isWalking":true,"gameFlag":{"game":"g","passed":2,"presses":5,"side":"blue"}}}}"#
        say(try JSONDecoder().decode(TeamMessage.self, from: Data(ok.utf8)), from: peer)
        XCTAssertEqual(session.members["hostile"]?.gameFlag?.passed, 2)
    }

    func testAnAbsurdRunIsDropped() async throws {
        let peer = join("hostile")
        let big = String(repeating: "x", count: TeamWire.maxFieldBytes + 1)
        for bad in [#"{"game":"g","round":0,"tile":{"x":1,"y":1},"facing":"up"}"#,
                    #"{"game":"g","round":\#(PlazaRace.rounds + 1),"tile":{"x":1,"y":1},"facing":"up"}"#,
                    #"{"game":"g","round":2,"tile":{"x":1,"y":1},"facing":"up"}"#,
                    #"{"game":"g","round":1,"tile":{"x":1,"y":1},"facing":"up","finishMs":180001}"#,
                    #"{"game":"g","round":1,"tile":{"x":-1,"y":1},"facing":"up"}"#,
                    #"{"game":"g","round":1,"tile":{"x":\#(PlazaRace.columns),"y":1},"facing":"up"}"#,
                    #"{"game":"g","round":1,"tile":{"x":1,"y":-1},"facing":"up"}"#,
                    #"{"game":"g","round":1,"tile":{"x":1,"y":\#(PlazaRace.maxRows)},"facing":"up"}"#,
                    #"{"game":"g","round":1,"tile":{"x":1,"y":1},"facing":"up","finishMs":-1}"#,
                    #"{"game":"g","round":1,"tile":{"x":1,"y":1},"facing":"up","finishMs":\#(PlazaRace.maxFinishMs + 1)}"#,
                    #"{"game":"","round":1,"tile":{"x":1,"y":1},"facing":"up"}"#,
                    #"{"game":"\#(big)","round":1,"tile":{"x":1,"y":1},"facing":"up"}"#,
                    // few characters, too many bytes
                    #"{"game":"\#(String(repeating: "한", count: TeamWire.maxFieldBytes / 3 + 1))","round":1,"tile":{"x":1,"y":1},"facing":"up"}"#] {
            let json = #"{"presence":{"_0":{"nickname":"x","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"tile":{"x":7,"y":8},"facing":"left","isWalking":true,"gameRun":\#(bad)}}}"#
            say(try JSONDecoder().decode(TeamMessage.self, from: Data(json.utf8)), from: peer)
            XCTAssertNil(session.members["hostile"]?.gameRun, bad)
            XCTAssertEqual(session.members["hostile"]?.tile, TilePoint(x: 7, y: 8), bad)
        }
        let ok = #"{"presence":{"_0":{"nickname":"x","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"tile":{"x":7,"y":8},"facing":"left","isWalking":true,"gameRun":{"game":"g","round":1,"tile":{"x":1,"y":1},"facing":"up"}}}}"#
        say(try JSONDecoder().decode(TeamMessage.self, from: Data(ok.utf8)), from: peer)
        XCTAssertEqual(session.members["hostile"]?.gameRun?.round, 1)
        let last = #"{"presence":{"_0":{"nickname":"x","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"tile":{"x":7,"y":8},"facing":"left","isWalking":true,"gameRun":{"game":"g","round":1,"tile":{"x":1,"y":1},"facing":"up","finishMs":180000}}}}"#
        say(try JSONDecoder().decode(TeamMessage.self, from: Data(last.utf8)), from: peer)
        XCTAssertEqual(session.members["hostile"]?.gameRun?.finishMs, 180_000, "the full 150 s limit plus its slack is accepted")
        XCTAssertEqual(PlazaRace.maxRows, 142, "8 + 8 x (13 + 3) + 6")
        func run(y: Int) -> String {
            #"{"presence":{"_0":{"nickname":"x","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"tile":{"x":7,"y":8},"facing":"left","isWalking":true,"gameRun":{"game":"g","round":1,"tile":{"x":1,"y":\#(y)},"facing":"up"}}}}"#
        }
        say(try JSONDecoder().decode(TeamMessage.self, from: Data(run(y: 141).utf8)), from: peer)
        XCTAssertEqual(session.members["hostile"]?.gameRun?.tile.y, 141, "the longest course's last row is accepted")
        say(try JSONDecoder().decode(TeamMessage.self, from: Data(run(y: 142).utf8)), from: peer)
        XCTAssertNil(session.members["hostile"]?.gameRun, "row 142 is dropped")
    }

    func testAnAbsurdRaceSignalIsDropped() async {
        var got: [PlazaRaceSignal] = []
        session.onRace = { _, s in got.append(s) }
        let peer = join("hostile")
        let tile = TilePoint(x: 1, y: 1)
        let big = String(repeating: "x", count: TeamWire.maxFieldBytes + 1)
        let bad: [PlazaRaceSignal] = [
            PlazaRaceSignal(game: "g", round: 0, action: .tackle, target: "me", direction: .up, tiles: 1, tile: tile),
            PlazaRaceSignal(game: "g", round: PlazaRace.rounds + 1, action: .tackle, target: "me", direction: .up, tiles: 1, tile: tile),
            PlazaRaceSignal(game: "g", round: 1, action: .tackle, target: "me", direction: .up, tiles: 1, tile: TilePoint(x: PlazaRace.columns, y: 1)),
            PlazaRaceSignal(game: "g", round: 1, action: .tackle, target: "me", direction: .up, tiles: 1, tile: TilePoint(x: 1, y: PlazaRace.maxRows)),
            PlazaRaceSignal(game: "g", round: 1, action: .tackle, target: "me", direction: .up, tiles: 1000, tile: tile),
            PlazaRaceSignal(game: "g", round: 1, action: .tackle, target: "me", direction: nil, tiles: 1, tile: tile),
            PlazaRaceSignal(game: "g", round: 1, action: .pull, target: "me", direction: .up, tiles: 1000, tile: tile),
            PlazaRaceSignal(game: "g", round: 1, action: .hit, target: nil, direction: .up, tiles: 1, tile: tile),
            PlazaRaceSignal(game: "", round: 1, action: .hit, target: "me", direction: .up, tiles: 1, tile: tile),
            PlazaRaceSignal(game: big, round: 1, action: .hit, target: "me", direction: .up, tiles: 1, tile: tile),
            PlazaRaceSignal(game: "g", round: 1, action: .hit, target: big, direction: .up, tiles: 1, tile: tile),
        ]
        for s in bad { say(.race(s), from: peer) }
        XCTAssertTrue(got.isEmpty)
        let ok = PlazaRaceSignal(game: "g", round: 1, action: .tackle, target: "me", direction: .up, tiles: 1, tile: tile)
        say(.race(ok), from: peer)
        XCTAssertEqual(got, [ok])
    }

    func testAPaintNoteOutOfBoundsNeverReachesThePlaza() async {
        var got: [PlazaPaintNote] = []
        session.onPaint = { _, n in got.append(n) }
        let peer = join("hostile")
        let cell = PlazaPaint.paintable.firstIndex(of: true)!
        var tooMany = PlazaPaintNote.steps(game: "g", PlazaPaintBatch(seq: 1, cells: [cell]))
        tooMany.cells = Array(repeating: cell, count: 65)
        say(.paint(tooMany), from: peer)
        XCTAssertTrue(got.isEmpty)
        let ok = PlazaPaintNote.steps(game: "g", PlazaPaintBatch(seq: 1, cells: [cell]))
        say(.paint(ok), from: peer)
        XCTAssertEqual(got, [ok])
    }

    func testAnAbsurdItemSignalIsDropped() async {
        var got: [PlazaRaceSignal] = []
        session.onRace = { _, s in got.append(s) }
        let peer = join("hostile")
        func item(_ a: PlazaRaceSignal.Action, target: String? = nil, targets: [String]? = nil, tiles: Int? = nil) -> PlazaRaceSignal {
            PlazaRaceSignal(game: "g", round: 1, action: a, target: target, direction: nil, tiles: tiles, tile: TilePoint(x: 1, y: 1), targets: targets)
        }
        let big = String(repeating: "x", count: TeamWire.maxFieldBytes + 1)
        let everyone = (0..<PlazaRace.maxPlayers).map { "m\($0)" }
        var bad = [item(.bigLog, targets: ["me"]), item(.bigLog, tiles: 4)]
        for action in [PlazaRaceSignal.Action.timeBomb, .gather, .slow, .blackout] {
            bad += [item(action), item(action, targets: []), item(action, targets: everyone), item(action, targets: [""]),
                    item(action, targets: [big])]
        }
        for s in bad { say(.race(s), from: peer) }
        XCTAssertTrue(got.isEmpty)
        clock = clock.addingTimeInterval(5)   // the bad ones used up the peer's signal bucket
        let oks = [item(.bigLog)] + [PlazaRaceSignal.Action.timeBomb, .gather, .slow, .blackout].map { item($0, targets: ["me", "other"]) }
        for ok in oks { say(.race(ok), from: peer) }
        XCTAssertEqual(got, oks)
    }

    func testRaceSignalsOverTheRateAreDropped() async {
        var got = 0
        session.onRace = { _, _ in got += 1 }
        let peer = join("A")
        let s = PlazaRaceSignal(game: "g", round: 1, action: .tackle, target: "me", direction: .up, tiles: 1, tile: TilePoint(x: 1, y: 1))
        for _ in 0..<100 { say(.race(s), from: peer) }
        XCTAssertEqual(got, TeamSession.raceSignalBurst)
        clock = clock.addingTimeInterval(1)
        for _ in 0..<100 { say(.race(s), from: peer) }
        XCTAssertEqual(got, TeamSession.raceSignalBurst + TeamSession.raceSignalsPerSecond)
    }

    /// C or V every 0.3 s plus an item now and then is about 4 a second; none of it may be dropped.
    func testTheHonestMostRaceSignalsAllArrive() async {
        var got = 0
        session.onRace = { _, _ in got += 1 }
        let peer = join("A")
        let s = PlazaRaceSignal(game: "g", round: 1, action: .tackle, target: "me", direction: .up, tiles: 1, tile: TilePoint(x: 1, y: 1))
        for _ in 0..<40 {
            say(.race(s), from: peer)
            clock = clock.addingTimeInterval(0.25)
        }
        XCTAssertEqual(got, 40)
    }

    // MARK: - Chip state

    /// A chip game state in a presence frame, with the chip counts a modified app chooses.
    func testAChipStateWithOverflowingCountsIsDroppedAndTheFrameLives() async throws {
        let peer = join("hostile")
        func frame(_ edit: (inout PlazaChipState) -> Void) throws -> TeamMessage {
            let at = now.timeIntervalSince1970
            var state = PlazaGameState(id: "hostile@1", kind: PlazaGameKind.chip.rawValue, host: "hostile", opensAt: at - 10, startsAt: at - 5,
                                       players: ["hostile", "me"], seed: 3)
            state.chip = PlazaChipState(players: 2)
            edit(&state.chip!)
            let json = String(decoding: try JSONEncoder().encode(state), as: UTF8.self)
            let text = #"{"presence":{"_0":{"nickname":"x","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"tile":{"x":7,"y":8},"facing":"left","isWalking":true,"game":\#(json)}}}"#
            return try JSONDecoder().decode(TeamMessage.self, from: Data(text.utf8))
        }
        for bad: (inout PlazaChipState) -> Void in [
            { $0.chips = [Int.max, 1] }, { $0.chips = [Int.max, Int.max] }, { $0.pot = Int.max },
            { $0.chips = [Int.max, 1]; $0.pot = Int.max }, { $0.chips = [Int.min, 23]; $0.pot = Int.max },
        ] {
            say(try frame(bad), from: peer)
            XCTAssertNil(session.members["hostile"]?.game)
            XCTAssertEqual(session.members["hostile"]?.tile, TilePoint(x: 7, y: 8), "the rest of the frame is read")
        }
        say(try frame { _ in }, from: peer)
        XCTAssertEqual(session.members["hostile"]?.game?.chip?.chips, [11, 11], "the same frame with sane counts is kept")
    }

    // MARK: - Flush

    /// A modified app can send anything for the flag. Only a literal true is read, and the frame lives.
    func testAbsurdFlushValuesBecomeFalseAndTheFrameLives() async throws {
        let peer = join("hostile")
        for bad in [#""yes""#, "1", #""true""#, "{}", "null"] {
            let json = #"{"presence":{"_0":{"nickname":"x","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"tile":{"x":7,"y":8},"facing":"left","isWalking":true,"isFlushed":\#(bad)}}}"#
            say(try JSONDecoder().decode(TeamMessage.self, from: Data(json.utf8)), from: peer)
            XCTAssertEqual(session.members["hostile"]?.isFlushed, false, bad)
            XCTAssertEqual(session.members["hostile"]?.tile, TilePoint(x: 7, y: 8), bad)
        }
        let ok = #"{"presence":{"_0":{"nickname":"x","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"tile":{"x":7,"y":8},"facing":"left","isWalking":true,"isFlushed":true}}}"#
        say(try JSONDecoder().decode(TeamMessage.self, from: Data(ok.utf8)), from: peer)
        XCTAssertEqual(session.members["hostile"]?.isFlushed, true)
    }

    // MARK: - Sizes

    /// A modified app can send any size. It is kept within 1...3 and the rest of the frame applies.
    func testAbsurdBodySizesAreKeptInRangeAndTheFrameLives() async throws {
        let peer = join("hostile")
        var got: [Int?] = []
        for bad in ["0", "-1", "4", "999", #""3""#, "true"] {
            let json = #"{"presence":{"_0":{"nickname":"x","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"tile":{"x":7,"y":8},"facing":"left","isWalking":true,"bodySize":\#(bad)}}}"#
            say(try JSONDecoder().decode(TeamMessage.self, from: Data(json.utf8)), from: peer)
            got.append(session.members["hostile"]?.bodySize)
            XCTAssertEqual(session.members["hostile"]?.tile, TilePoint(x: 7, y: 8), bad)
        }
        XCTAssertEqual(got, [1, 1, 3, 3, 1, 1])
    }

    /// A claimed class 3 reaches at most two tiles farther than an honest class 1 would.
    func testAClaimedClassThreeReachesAtMostTwoTilesFarther() async {
        let peer = join("hostile")
        var p = TeamPresence(nickname: "x", character: Self.mon, inPlaza: true, tile: TilePoint(x: 7, y: 8), facing: .left, isWalking: true)
        p.bodySize = 999
        say(.presence(p), from: peer)
        let c = session.members["hostile"]!.bodySize
        XCTAssertEqual(c, 3)
        func touches(_ x: Int, _ y: Int) -> Bool {
            PlazaBody(foot: TilePoint(x: x, y: y), size: c).touches(PlazaBody(foot: TilePoint(x: 5, y: 5), size: 1))
        }
        XCTAssertTrue(touches(5, 8))
        XCTAssertFalse(touches(5, 9))
        XCTAssertTrue(touches(7, 5))
        XCTAssertFalse(touches(8, 5))
        XCTAssertFalse(touches(5, 3))
    }

    func testAMemberIDTooLongToBeRealIsRefused() async {
        _ = join(String(repeating: "x", count: TeamWire.maxFieldBytes + 1))
        XCTAssertTrue(session.members.isEmpty)
        XCTAssertEqual(transport.refuseCalls.count, 1)
    }

    func testHostileDittoStatesAreDropped() async {
        let peer = join("hostile")
        let year: TimeInterval = 365 * 86400
        func ditto(decoyOf: String? = nil, since: Date? = nil, restUntil: Date? = nil) -> PlazaDittoState {
            PlazaDittoState(tile: TilePoint(x: 1, y: 1), facing: .down, isWalking: nil, isRunning: nil,
                            decoyOf: decoyOf, since: since ?? clock, restUntil: restUntil)
        }
        let hostile = [ditto(decoyOf: String(repeating: "x", count: 10_000)),
                       ditto(since: clock.addingTimeInterval(year)),
                       ditto(restUntil: clock.addingTimeInterval(year))]
        for d in hostile {
            var p = TeamPresence(nickname: "x", character: Self.mon, inPlaza: true, tile: TilePoint(x: 7, y: 8),
                                 facing: .left, isWalking: true)
            p.ditto = d
            p.dittoReady = true
            say(.presence(p), from: peer)
            XCTAssertNil(session.members["hostile"]?.ditto)
            XCTAssertEqual(session.members["hostile"]?.tile, TilePoint(x: 7, y: 8), "the rest of the presence still applies")
            XCTAssertEqual(session.members["hostile"]?.dittoReady, true)
        }
    }

    /// A campfire switch of the wrong shape is dropped without hurting the rest of the presence.
    func testAMalformedCampfireSwitchIsDropped() async throws {
        let peer = join("hostile")
        for bad in [#"7"#, #"{"lit":"yes","at":1}"#, #"{"lit":true}"#, #"{"lit":true,"at":"now"}"#] {
            let json = #"{"presence":{"_0":{"nickname":"x","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"tile":{"x":7,"y":8},"facing":"left","isWalking":true,"campfire":\#(bad)}}}"#
            say(try JSONDecoder().decode(TeamMessage.self, from: Data(json.utf8)), from: peer)
            XCTAssertNil(session.members["hostile"]?.campfire, bad)
            XCTAssertEqual(session.members["hostile"]?.tile, TilePoint(x: 7, y: 8), "the rest of the presence still applies")
        }
    }

    /// A modified app can send any numbers. They are kept in range.
    func testAbsurdActivityNumbersAreBounded() async {
        let peer = join("hostile")
        var p = TeamPresence(nickname: "x", character: Self.mon, inPlaza: true, tile: TilePoint(x: 7, y: 8), facing: .left, isWalking: true)
        var a = PlazaActivity(day: "2026-11-13")
        a.seconds = .max; a.iceBreaks = .min; a.fireworks = .max; a.tackles = -1; a.snowballHits = PlazaActivity.maxCount + 1; a.greetings = 5
        p.activity = a
        say(.presence(p), from: peer)
        let got = session.members["hostile"]?.activity
        XCTAssertEqual(got?.seconds, PlazaActivity.maxSeconds)
        XCTAssertEqual([got?.iceBreaks, got?.fireworks, got?.tackles, got?.snowballHits, got?.greetings, got?.pickups],
                       [0, PlazaActivity.maxCount, 0, PlazaActivity.maxCount, 5, 0])
    }

    /// A modified app can send any `treeDrop`. An unreadable value or an unknown kind becomes nil, and the frame lives with a level in range.
    func testAbsurdTreeShakesBecomeHarmless() async throws {
        let peer = join("hostile")
        var got: [TeamEmote] = []
        session.onEmote = { _, e in got.append(e) }
        for bad in [#""banana""#, "5", "{}", "null", #""MINT""#] {
            let json = #"{"emote":{"_0":{"kind":"treeShake","pushTiles":2,"treeDrop":\#(bad)}}}"#
            say(try JSONDecoder().decode(TeamMessage.self, from: Data(json.utf8)), from: peer)
            XCTAssertEqual(got.last?.kind, .treeShake, bad)
            XCTAssertNil(got.last?.treeDrop, bad)
        }
        for (raw, level) in [("99", 3), ("-1", 1), ("0", 1)] {
            let json = #"{"emote":{"_0":{"kind":"treeShake","pushTiles":\#(raw)}}}"#
            say(try JSONDecoder().decode(TeamMessage.self, from: Data(json.utf8)), from: peer)
            XCTAssertEqual(TeamEmote.pushTiles(got.last?.pushTiles), level, raw)
        }
        say(try JSONDecoder().decode(TeamMessage.self, from: Data(#"{"emote":{"_0":{"kind":"treeShake","pushTiles":3,"treeDrop":"mint"}}}"#.utf8)), from: peer)
        XCTAssertEqual(got.last?.treeDrop, .mint, "control: a known kind is kept")
        XCTAssertEqual(got.count, 9, "every frame lived")
    }

    func testAnOverlongMimicIsDropped() async {
        let peer = join("hostile")
        for length in [TeamWire.maxFieldBytes + 1, 10_000] {
            var p = TeamPresence(nickname: "x", character: Self.mon, inPlaza: true, tile: TilePoint(x: 7, y: 8),
                                 facing: .left, isWalking: true)
            p.mimicOf = String(repeating: "x", count: length)
            say(.presence(p), from: peer)
            XCTAssertNil(session.members["hostile"]?.mimicOf, "\(length) bytes")
            XCTAssertNil(session.members["hostile"]?.mimicSeenAt)
            XCTAssertEqual(session.members["hostile"]?.tile, TilePoint(x: 7, y: 8), "the rest of the presence still applies")
        }
        var ok = TeamPresence(nickname: "x", character: Self.mon, inPlaza: true, tile: TilePoint(x: 7, y: 8),
                              facing: .left, isWalking: true)
        ok.mimicOf = String(repeating: "x", count: TeamWire.maxFieldBytes)
        say(.presence(ok), from: peer)
        XCTAssertEqual(session.members["hostile"]?.mimicOf?.utf8.count, TeamWire.maxFieldBytes)
    }

    func testAMemberIDAtTheLimitIsServed() async {
        _ = join(String(repeating: "x", count: TeamWire.maxFieldBytes))
        XCTAssertEqual(session.members.count, 1)
    }

    func testOversizeCharacterFieldsNeverReachTheMemberTable() async throws {
        let long = String(repeating: "x", count: TeamWire.maxFieldBytes + 1)
        let fat = TeamMonSummary(speciesID: 25, isShiny: true, form: PokemonForm(long), speciesName: long, gender: nil)
        let peer = join("A", current: fat)
        var kept = try XCTUnwrap(session.members["A"]?.character)
        XCTAssertNil(kept.speciesName, "from the hello")
        XCTAssertNil(kept.form)
        XCTAssertEqual(kept.speciesID, 25, "only the oversize fields go")

        say(.presence(TeamPresence(nickname: "x", character: fat, inPlaza: true, tile: nil, facing: nil, isWalking: false)), from: peer)
        kept = try XCTUnwrap(session.members["A"]?.character)
        XCTAssertNil(kept.speciesName, "from a presence")
        XCTAssertNil(kept.form)
    }

    func testCharacterFieldsAtTheLimitAreKept() async throws {
        let edge = String(repeating: "x", count: TeamWire.maxFieldBytes)
        _ = join("A", current: TeamMonSummary(speciesID: 25, isShiny: false, form: PokemonForm(edge), speciesName: edge, gender: nil))
        let kept = try XCTUnwrap(session.members["A"]?.character)
        XCTAssertEqual(kept.speciesName, edge)
        XCTAssertEqual(kept.form, PokemonForm(edge))
    }

    func testAFrameBiggerThanABatchIsIgnored() async {
        let peer = join("A")
        let many = TeamSession.batchSize + 1
        say(.events((0..<many).map { event("e\($0)", author: "A") }, live: false), from: peer)
        say(.reactions((0..<many).map { reaction("r\($0)", on: "e", author: "A") }, live: false), from: peer)
        XCTAssertTrue(feed.events.isEmpty)
        XCTAssertTrue(feed.reactionIDs.isEmpty)
    }

    func testAFullBatchIsStored() async {
        let peer = join("A")
        say(.events((0..<TeamSession.batchSize).map { event("e\($0)", author: "B") }, live: false), from: peer)
        say(.reactions((0..<TeamSession.batchSize).map { reaction("r\($0)", on: "e\($0)", author: "B") }, live: false), from: peer)
        XCTAssertEqual(feed.events.count, TeamSession.batchSize)
        XCTAssertEqual(feed.reactionIDs.count, TeamSession.batchSize)
    }

    // MARK: - Rates

    private var eventReplies: (Peer) -> Int {
        { $0.received.filter { if case .events = $0 { true } else { false } }.count }
    }

    /// One tiny frame asks for the whole feed back, so it is the cheapest way to make this Mac work.
    func testInventoryFloodIsAnsweredOnlyAFewTimes() async {
        feed.insert(event("mine", author: "me"))
        let peer = join("A")
        for _ in 0..<50 { say(.inventory(eventIDs: [], reactionIDs: []), from: peer) }
        XCTAssertEqual(eventReplies(peer), TeamSession.inventoryReplyBurst)
        clock = clock.addingTimeInterval(TeamSession.inventoryReplyInterval)
        say(.inventory(eventIDs: [], reactionIDs: []), from: peer)
        XCTAssertEqual(eventReplies(peer), TeamSession.inventoryReplyBurst + 1, "it comes back with time")
    }

    func testDrawsOverTheRateAreDropped() async {
        var got = 0
        session.onDraw = { _, _ in got += 1 }
        let peer = join("A")
        let draw = TeamDraw(game: "g", turn: 1, seq: 0, op: .clear)
        for _ in 0..<100 { say(.draw(draw), from: peer) }
        XCTAssertEqual(got, TeamSession.drawPerSecond)
        clock = clock.addingTimeInterval(1)
        for _ in 0..<100 { say(.draw(draw), from: peer) }
        XCTAssertEqual(got, TeamSession.drawPerSecond * 2)
    }

    func testProfileFloodIsAnsweredOnlyAFewTimes() async {
        let peer = join("A")
        let before = profilesServed
        for _ in 0..<50 { say(.profileRequest, from: peer) }
        XCTAssertEqual(profilesServed - before, TeamSession.profileReplyBurst)
        clock = clock.addingTimeInterval(TeamSession.profileReplyInterval)
        say(.profileRequest, from: peer)
        XCTAssertEqual(profilesServed - before, TeamSession.profileReplyBurst + 1)
    }

    /// Replies are limited per link, so one member's flood does not cost a teammate their card.
    func testAnotherMembersRepliesAreUntouched() async {
        let flood = join("A")
        for _ in 0..<50 { say(.profileRequest, from: flood) }
        let other = join("B")
        let before = profilesServed
        say(.profileRequest, from: other)
        XCTAssertEqual(profilesServed - before, 1)
    }

    // MARK: - Whose name is on it

    /// Anyone can say any member ID, so a refusal must never reach the real member.
    func testAWrongVersionHelloUnderAMembersIDDoesNotLockThemOut() async {
        _ = join("B", version: TeamWire.protocolVersion + 1)
        XCTAssertTrue(session.members.isEmpty)
        _ = join("B")
        XCTAssertNotNil(session.members["B"])
    }

    func testABadFrameUnderAMembersIDDoesNotLockThemOut() async throws {
        let impostor = join("B")
        let link = try XCTUnwrap(transport.peerIDs.first)
        transport.onPeerBadFrame?(link)
        _ = impostor
        XCTAssertNil(session.members["B"])
        _ = join("B")
        XCTAssertNotNil(session.members["B"])
    }

    func testALiveEventUnderAnotherNameIsDropped() async {
        let peer = join("A")
        say(.events([event("forged", author: "B")], live: true), from: peer)
        XCTAssertTrue(feed.events.isEmpty, "a live frame is the sender's own news")
        XCTAssertTrue(bigEvents.isEmpty)
    }

    func testALiveEventUnderTheSendersNameGoesThrough() async {
        let peer = join("A")
        say(.events([event("own", author: "A")], live: true), from: peer)
        XCTAssertEqual(feed.events.map(\.id), ["own"])
        XCTAssertEqual(bigEvents.map(\.id), ["own"])
    }

    /// Sync carries other members' news on purpose: it is how someone who was away catches up.
    func testASyncedEventKeepsItsAuthorAndStaysQuiet() async {
        let peer = join("A")
        say(.events([event("theirs", author: "B")], live: false), from: peer)
        XCTAssertEqual(feed.events.map(\.authorID), ["B"])
        XCTAssertTrue(bigEvents.isEmpty)
    }

    func testALiveReactionUnderAnotherNameIsDropped() async {
        feed.insert(event("mine", author: "me"))
        let peer = join("A")
        say(.reactions([reaction("forged", on: "mine", author: "B")], live: true), from: peer)
        XCTAssertTrue(feed.reactionIDs.isEmpty)
        XCTAssertTrue(reactionsToMine.isEmpty)
    }

    func testALiveReactionUnderTheSendersNameGoesThrough() async {
        feed.insert(event("mine", author: "me"))
        let peer = join("A")
        say(.reactions([reaction("own", on: "mine", author: "A")], live: true), from: peer)
        XCTAssertEqual(reactionsToMine.map(\.id), ["own"])
    }

    // MARK: - A plaza window behind others

    private func scene() -> PlazaScene {
        let map = PlazaMapData.map
        let scene = PlazaScene(map: map, mapImage: PlazaTileArt.plainGrassImage(map), start: map.spawn, zoom: 2, nickname: "나")
        pinPlazaClock(scene)
        scene.applyMembers([PlazaSceneMember(memberID: "A", nickname: "A", isAway: false, tile: map.spawn, facing: .down, isWalking: false)])
        return scene
    }

    /// Their removal runs on SKActions and frames, and a covered window has neither, so each one would stay for good.
    func testEffectsAddNothingWhileTheSceneIsPaused() async {
        let s = scene()
        s.isPaused = true
        let before = s.children.count
        for _ in 0..<50 {
            s.playJump(memberID: "A")
            s.playTackle(by: "A", on: nil, direction: .down)
            s.playDrag(by: "A", on: nil, direction: .up)
            s.playSparkle(memberID: "A")
        }
        XCTAssertEqual(s.children.count, before)
        XCTAssertEqual(s.sparkleCount, 0)
    }

    /// A flood of flag toggles every 0.1 s (so the fade crosses every step and the animation changes frames), never
    /// grows the whole node tree, and the baked pictures stay within frames x steps.
    func testAFlushFloodKeepsTheWholeTreeAndTheTextureCacheBounded() async {
        func count(_ nodes: [PlazaNode]) -> Int { nodes.reduce(0) { $0 + 1 + count($1.children) } }
        func image(_ r: UInt8) -> PlazaImage {
            var bitmap = PlazaBitmap(width: 24, height: 40)
            for y in 0..<40 { for x in 0..<24 { bitmap[x, y] = PlazaRGBA(r: r, g: 0, b: 255 - r, a: 255) } }
            return PlazaImage(bitmap: bitmap)
        }
        let frames = PlazaCharacterFrames(front: [PlazaFrame(image: image(10), delay: 0.1), PlazaFrame(image: image(200), delay: 0.1)],
                                          back: [PlazaFrame(image: image(10), delay: 0.1), PlazaFrame(image: image(200), delay: 0.1)])
        for paused in [false, true] {
            var date = Date(timeIntervalSince1970: 1_800_000_000)
            let map = PlazaMapData.map
            let s = PlazaScene(map: map, mapImage: PlazaTileArt.plainGrassImage(map), start: map.spawn, zoom: 2, nickname: "나", pondVisuals: true)
            s.now = { date }
            func member(_ flushed: Bool) -> PlazaSceneMember {
                var m = PlazaSceneMember(memberID: "A", nickname: "A", isAway: false, tile: TilePoint(x: 34, y: 17), facing: .down, isWalking: false)
                m.isFlushed = flushed
                return m
            }
            s.applyMembers([member(false)])
            s.setMemberFrames("A", frames)
            var t = 0.0
            s.update(t)
            s.isPaused = paused
            let nodes = count(s.children), steam = s.steamNodeCount, ice = s.iceLayerNodeCount
            var biggest = 0
            for i in 0..<600 {   // 60 s of scene time: on for 2.5 s (the rise crosses every step), off for 2.5 s, and again
                s.applyMembers([member((i / 25) % 2 == 0)])
                date += 0.1
                t += 0.05
                s.update(t)
                biggest = max(biggest, s.memberFlushCacheCount("A") ?? 0)
                XCTAssertEqual(count(s.children), nodes, "paused \(paused) toggle \(i)")
            }
            XCTAssertEqual(s.steamNodeCount, steam)
            XCTAssertEqual(s.iceLayerNodeCount, ice)
            XCTAssertLessThanOrEqual(biggest, frames.front.count * PlazaHotSpring.flushSteps, "paused \(paused): baked pictures are bounded by frames x steps")
            if !paused { XCTAssertGreaterThan(biggest, 1, "test precondition: the flood did bake pictures") }
        }
    }

    /// A teammate who sends a thousand tree shakes in one frame (a modified app can) adds no node, and one landing makes at most one sparkle burst.
    func testATreeShakeFloodAddsNoNode() async throws {
        func count(_ nodes: [PlazaNode]) -> Int { nodes.reduce(0) { $0 + 1 + count($1.children) } }
        for paused in [false, true] {
            let map = PlazaMapData.map
            let s = PlazaScene(map: map, mapImage: PlazaTileArt.plainGrassImage(map), start: map.spawn, zoom: 2, nickname: "나", pondVisuals: true)
            pinPlazaClock(s)
            s.applyMembers([PlazaSceneMember(memberID: "A", nickname: "A", isAway: false, tile: TilePoint(x: 17, y: 11), facing: .up, isWalking: false)])
            s.update(0)
            XCTAssertEqual(s.treeNodeCount, 68, "precondition: the tree layer exists, so this cannot pass vacuously")
            s.isPaused = paused
            let nodes = count(s.children), tree = s.treeNodeCount
            for _ in 0..<1000 { s.playTreeHit(by: "A", direction: .up, level: 3, drop: .mint) }
            var peak = 0
            if !paused {
                for i in 1...120 {   // 2 s
                    s.update(Double(i) / 60)
                    peak = max(peak, s.sparkleCount)
                }
            }
            XCTAssertEqual(s.treeNodeCount, tree, "paused \(paused)")
            XCTAssertLessThanOrEqual(peak, 7, "paused \(paused): at most one sparkle burst")
            if paused { XCTAssertEqual(count(s.children), nodes) }
        }
    }

    func testIceLandingsAddNothingWhileTheSceneIsPaused() async {
        let map = PlazaMapData.map
        let s = PlazaScene(map: map, mapImage: PlazaTileArt.plainGrassImage(map), start: map.spawn, zoom: 2, nickname: "나",
                           iceArt: PlazaIceArt.none)
        pinPlazaClock(s)
        s.applyMembers([PlazaSceneMember(memberID: "A", nickname: "A", isAway: false, tile: map.spawn, facing: .down, isWalking: false)])
        s.isPaused = true
        let before = s.children.count
        let anchor = PlazaIce.ponds(in: map)[0].anchor
        for _ in 0..<50 { s.queueIceLanding(PlazaIceBreak(at: 1, pond: anchor), jumper: "A") }
        XCTAssertEqual(s.children.count, before)
        XCTAssertEqual(s.iceLandingCount, 0)
    }

    func testEffectsStillPlayOnAVisibleScene() async {
        let jump = scene(), tackle = scene(), sparkle = scene(), drag = scene()
        let before = jump.children.count
        jump.playJump(memberID: "A")
        tackle.playTackle(by: "A", on: nil, direction: .down)
        sparkle.playSparkle(memberID: "A")
        XCTAssertGreaterThan(jump.children.count, before)
        XCTAssertGreaterThan(tackle.children.count, before)
        XCTAssertGreaterThan(sparkle.sparkleCount, 0)
        drag.playDrag(by: "A", on: nil, direction: .up)
        XCTAssertGreaterThan(drag.children.count, before)
    }

    func testTheAsleepListStopsGrowing() async {
        for i in 0..<(TeamSession.maxAsleepMembers + 20) {
            let peer = join("gone-\(i)")
            hub.disconnect(hub.connection(of: peer.transport))
        }
        XCTAssertEqual(session.asleepMembers.count, TeamSession.maxAsleepMembers)
        XCTAssertNotNil(session.asleepMembers["gone-\(TeamSession.maxAsleepMembers + 19)"], "the one who just left is never the one dropped")
    }
}
