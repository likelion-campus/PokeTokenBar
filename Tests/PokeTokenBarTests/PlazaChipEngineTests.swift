import XCTest
@testable import PokeTokenBar

/// Chip pass's engine: the dealer, the turn clock and the choices, with several Macs' engines exchanging what they know.
/// Each Mac has its own wall clock (`skew`) and a receive `lag`. Same room as `PlazaBerryEngineTests`, with a choice instead of a bell.
final class PlazaChipEngineTests: XCTestCase {
    private struct Entry {
        var time: Double
        var state: PlazaGameState?
        var choice: PlazaChipChoice?
    }

    private struct Room {
        var engines: [String: PlazaGameEngine]
        var skew: [String: Double]
        /// A Mac hears the others' states and choices this much later.
        var lag: [String: Double] = [:]
        var gone: Set<String> = []
        /// Not heard from at all: it reaches nobody and nobody reaches it.
        var cutOff: Set<String> = []
        /// Closed plaza: never ticked, never learns, not in anyone's `present`, but connected, so its last copy is still heard.
        var closed: Set<String> = []
        var notJoining: Set<String> = []
        /// A made-up choice that rides this Mac's presence instead of its real one.
        var forged: [String: PlazaChipChoice] = [:]
        var origin: Double = 1_800_000_000
        var ticks = 0
        var wrote: [String: Int] = [:]
        var sent: [String: [Entry]] = [:]

        var base: Double { origin + Double(ticks) / 10 }

        /// Seed 348 starts seat 0 at every table size (2 to 7), so a test that does not say otherwise has "a" playing first.
        /// `seatsByID`: the host seats the players by id, as the rule tests below read them ("a" is seat 0). The lock's own draw is
        /// `PlazaGameTests` and the tests here that pass false.
        /// `hidden`: the host deals the hidden cards. The rule tests below are of the game without them (a host on v2.5.649 or older still
        /// locks that game); the tests of the hidden cards pass true.
        init(_ ids: [String], skew: [String: Double] = [:], seed: UInt64 = 348, seatsByID: Bool = true, hidden: Bool = false) {
            engines = Dictionary(uniqueKeysWithValues: ids.map { id in
                var e = PlazaGameEngine(me: id)
                e.makeSeed = { seed }
                e.dealsHiddenCards = hidden
                if seatsByID { e.drawPlayers = { joiners, _ in joiners.sorted() } }
                return (id, e)
            })
            self.skew = skew
        }

        subscript(id: String) -> PlazaGameEngine {
            get { engines[id]! }
            set { engines[id] = newValue }
        }

        func now(_ id: String) -> Date { Date(timeIntervalSince1970: base + (skew[id] ?? 0)) }
        var live: [String] { engines.keys.sorted().filter { !gone.contains($0) && !closed.contains($0) } }
        var dealt: PlazaGameState? { engines["a"]!.state }
        func chip(_ id: String = "a") -> PlazaChipState? { engines[id]!.state?.chip }

        func present(for id: String) -> Set<String> {
            cutOff.contains(id) ? [] : Set(engines.keys).subtracting(gone).subtracting(cutOff).subtracting(closed).subtracting([id])
        }

        func heard(for id: String) -> Set<String> {
            cutOff.contains(id) ? [] : Set(engines.keys).subtracting(gone).subtracting(cutOff).subtracting([id])
        }

        func joins(for id: String) -> Set<String> {
            present(for: id).filter { engines[$0]!.joined != nil && engines[$0]!.joined == engines[id]!.state?.id && !notJoining.contains($0) }
        }

        func hears(_ id: String, _ other: String) -> Bool { heard(for: id).contains(other) && heard(for: other).contains(id) }

        func entry(for id: String, from other: String) -> Entry? {
            sent[other]?.last { $0.time + (lag[id] ?? 0) <= base + 1e-5 }
        }

        mutating func publish(_ id: String) {
            let e = engines[id]!
            let next = Entry(time: base, state: e.state, choice: forged[id] ?? e.chipChoice)
            if let last = sent[id]?.last, last.state == next.state, last.choice == next.choice { return }
            sent[id, default: []].append(next)
        }

        mutating func hearAll() {
            for id in live {
                for other in present(for: id) { if let j = engines[other]?.joined { engines[id]!.heardPlaying(j) } }
                for other in engines.keys.sorted() where other != id && !gone.contains(other) && hears(id, other) {
                    if let e = entry(for: id, from: other) { engines[id]!.learn(e.state, from: other, now: now(id)) }
                }
            }
        }

        mutating func tick() {
            ticks += 1
            for id in live {
                var choices: [String: PlazaChipChoice] = [:]
                for other in engines.keys where other != id && hears(id, other) { if let c = entry(for: id, from: other)?.choice { choices[other] = c } }
                let heard = heard(for: id)
                if engines[id]!.tick(now: now(id), present: present(for: id), joins: joins(for: id), connected: !heard.isEmpty,
                                     heard: heard, choices: choices) { wrote[id, default: 0] += 1 }
                publish(id)
            }
            hearAll()
        }

        mutating func run(for seconds: Double) { run(to: base + seconds) }

        mutating func run(to t: Double) { while base < t - 1e-5 { tick() } }

        /// Opens a chip game by `host`, the others (but `notJoining`) join, the host locks. Returns the base time of the lock.
        @discardableResult
        mutating func start(host: String = "a") -> Double {
            _ = engines[host]!.open(.chip, now: now(host))
            publish(host)
            tick()
            for id in live where id != host && !notJoining.contains(id) { engines[id]!.answer(join: true, now: now(id)) }
            tick()
            engines[host]!.requestStart()
            for _ in 0..<20 where engines[host]!.state?.startsAt == nil { tick() }
            wrote = [:]
            return base
        }

        @discardableResult
        mutating func choose(_ id: String, take: Bool) -> PlazaChipAnswer {
            let r = engines[id]!.chooseChip(take: take, now: now(id))
            publish(id)
            return r
        }

        mutating func forge(_ id: String, choice: PlazaChipChoice) {
            forged[id] = choice
            publish(id)
        }

        mutating func leave(_ id: String) {
            engines[id]!.leave(now: now(id), present: present(for: id))
            publish(id)
            closed.insert(id)
        }

        /// Replaces the dealer's chip payload for a staged position (step + 1 so it wins everywhere).
        mutating func inject(_ edit: (inout PlazaChipState) -> Void) {
            var s = engines["a"]!.state!
            edit(&s.chip!)
            s.chip!.step += 1
            engines["a"]!.learn(s, now: now("a"))
            publish("a")
        }

        /// Ticks until `stop`, with the holder (as `ref` sees the table) answering `delay` s into its own turn by `policy`.
        mutating func drive(limit: Double, delay: Double = 1, ref: String = "a", stop: (Room) -> Bool = { _ in false },
                            policy: (PlazaChipState, Int) -> Bool) {
            let end = base + limit
            while base < end - 1e-5, !stop(self) {
                tick()
                guard let s = engines[ref]!.state, let c = s.chip, s.endedAt == nil else { continue }
                let id = s.players[c.turn]
                guard live.contains(id), let left = engines[id]!.chipTurnLeft(now: now(id)),
                      left <= PlazaChip.turnSeconds - delay + 1e-5 else { continue }
                choose(id, take: policy(c, c.turn))
            }
        }
    }

    /// Takes a card worth two chips or more, or when it must; otherwise pays.
    private let takeRich: (PlazaChipState, Int) -> Bool = { c, seat in c.chips[seat] == 0 || c.pot >= 2 }
    /// Always pays; the dealer takes for a holder with no chips.
    private let alwaysPass: (PlazaChipState, Int) -> Bool = { _, _ in false }

    // MARK: - Games

    func testThreePlayersPlayAGameToTheEnd() throws {
        var room = Room(["a", "b", "c"])
        room.start()
        room.drive(limit: 400, stop: { $0.dealt?.endedAt != nil }, policy: takeRich)
        room.run(for: 0.5)
        let s = try XCTUnwrap(room.dealt)
        let chip = try XCTUnwrap(s.chip)
        XCTAssertNotNil(s.endedAt)
        XCTAssertEqual(chip.takers.count, PlazaChip.cardsInPlay)
        XCTAssertEqual(chip.chips.reduce(0, +) + chip.pot, 33)
        XCTAssertEqual(chip.left, [])
        let ranking = PlazaChip.standings(s)
        XCTAssertEqual(s.winner, ranking[0].score < ranking[1].score ? ranking[0].id : nil)
        XCTAssertEqual(Set(room.live.map { room[$0].state }).count, 1, "every Mac holds the same state")
        for id in room.live { XCTAssertEqual(room[id].chipPhase(now: room.now(id)), .over) }
        XCTAssertEqual(room.wrote["b"] ?? 0, 0)
        XCTAssertEqual(room.wrote["c"] ?? 0, 0)
    }

    /// Who plays first is drawn from the seed when the host locks (the user's call on 2026-12-02; before, the smallest id always started).
    /// Seed 7 at a table of three starts seat 1.
    func testTheFirstTurnIsDrawnFromTheSeed() {
        XCTAssertEqual(PlazaChip.firstSeat(seed: 7, players: 3), 1, "test precondition")
        var room = Room(["a", "b", "c"], seed: 7)
        let lock = room.start()
        for id in ["a", "b", "c"] { XCTAssertEqual(room.chip(id)?.turn, 1, "\(id) reads the host's draw") }
        room.run(to: lock + 3.1)
        XCTAssertEqual(room.choose("a", take: false), .ignored)
        XCTAssertEqual(room.choose("b", take: false), .sent)
        room.run(to: lock + 3.5)
        XCTAssertEqual(room.chip()?.turn, 2, "the turn goes on round the table from the seat that started")
        XCTAssertEqual(room.chip()?.chips, [11, 10, 11])
    }

    func testTheFirstTurnWaitsForTheCountdown() {
        var room = Room(["a", "b", "c"])
        let lock = room.start()
        room.run(to: lock + 2.9)
        if case .countdown = room["a"].chipPhase(now: room.now("a")) {} else { XCTFail("countdown") }
        XCTAssertEqual(room.choose("a", take: false), .ignored)
        room.run(to: lock + 3.1)
        XCTAssertEqual(room["a"].chipPhase(now: room.now("a")), .playing)
        XCTAssertEqual(room.choose("b", take: false), .ignored)
        XCTAssertEqual(room.choose("a", take: false), .sent)
        XCTAssertEqual(room["a"].chipChoice?.serial, 1)
        XCTAssertEqual(room["a"].chipChoice?.step, 0)
        XCTAssertEqual(room.chip()?.turn, 0)
    }

    /// The host deals the hidden cards when it locks (the user's call on 2026-12-04), every player reads the same ones, and a host told
    /// not to (as a host on v2.5.649 or older) locks the game without them.
    func testTheHostDealsTheHiddenCardsAtTheLock() {
        var room = Room(["a", "b", "c"], hidden: true)
        room.start()
        XCTAssertEqual(room.chip("a")?.hidden, true)
        let hidden = room["a"].state.map(PlazaChip.hiddenCards)
        XCTAssertEqual(hidden?.count, 3)
        for id in ["b", "c"] { XCTAssertEqual(room[id].state.map(PlazaChip.hiddenCards), hidden, "\(id) reads the host's deal") }
        var plain = Room(["a", "b", "c"])
        plain.start()
        XCTAssertNil(plain.chip("a")?.hidden)
        XCTAssertEqual(plain["b"].state.map(PlazaChip.hiddenCards), [])
        XCTAssertTrue(PlazaGameEngine(me: "a").dealsHiddenCards, "a host deals them unless told otherwise")
    }

    /// A copy that lost the flag on the way (passed on by a teammate on a version that does not know it) does not take it off the game.
    func testACopyWithoutTheFlagDoesNotTakeTheHiddenCardsAway() throws {
        var room = Room(["a", "b", "c"], hidden: true)
        let lock = room.start()
        room.run(to: lock + 3.1)
        var stripped = try XCTUnwrap(room["a"].state)
        stripped.chip?.hidden = nil
        for id in ["a", "b"] {
            _ = room[id].learn(stripped, from: "c", now: room.now(id))
            XCTAssertEqual(room[id].state?.chip?.hidden, true, "\(id) keeps the flag")
        }
        room.run(for: 1)
        XCTAssertEqual(room.chip("c")?.hidden, true)
    }

    /// Eight pressed at the same moment: seven are drawn from the seed and sit in the drawn order (before 2026-12-04 the seven smallest
    /// ids, in id order, every game).
    func testEightAnswersLockSevenDrawnFromTheSeed() {
        let ids = ["a", "b", "c", "d", "e", "f", "g", "h"]
        var room = Room(ids, seatsByID: false)
        room.start(host: "c")
        let players = room["c"].state?.players
        XCTAssertEqual(players, Array(PlazaGame.drawn(ids, seed: 348).prefix(7)))
        XCTAssertNotEqual(players, players?.sorted(), "test precondition: seed 348 does not happen to draw the id order")
        XCTAssertEqual(room["a"].state?.players, players, "a teammate keeps the host's order")
        XCTAssertEqual(room.chip("c")?.chips, Array(repeating: 7, count: 7))
        XCTAssertEqual(room.chip("c")?.turn, 0)
    }

    func testAPassAndATakeMoveChipsAndTheTakerGoesFirstAgain() {
        var room = Room(["a", "b", "c"])
        let lock = room.start()
        room.run(to: lock + 3.1)
        XCTAssertEqual(room.choose("a", take: false), .sent)
        room.run(for: 0.3)
        XCTAssertEqual(room.chip()?.chips, [10, 11, 11])
        XCTAssertEqual(room.chip()?.pot, 1)
        XCTAssertEqual(room.chip()?.turn, 1)
        XCTAssertEqual(room.chip()?.last?.take, false)
        room.run(for: 0.1)
        XCTAssertEqual(room.choose("b", take: true), .sent)
        room.run(for: 0.3)
        XCTAssertEqual(room.chip()?.takers, [1])
        XCTAssertEqual(room.chip()?.chips, [10, 12, 11])
        XCTAssertEqual(room.chip()?.pot, 0)
        XCTAssertEqual(room.chip()?.turn, 1, "the taker plays first on the next card")
        XCTAssertEqual(Set(room.live.map { room[$0].state }).count, 1)
    }

    /// Review Focus 1.
    func testATakersSecondPressNeverTakesTheNextCard() throws {
        var room = Room(["a", "b", "c"])
        let lock = room.start()
        room.lag["c"] = 0.4   // after the lock: c has said yes by then
        room.run(to: lock + 3.1)
        room.choose("a", take: false)
        room.run(for: 0.5)
        room.choose("b", take: false)
        room.run(for: 0.6)   // c sees its turn
        XCTAssertEqual(room.chip("c")?.turn, 2)
        let oldStep = try XCTUnwrap(room.chip("c")?.step)
        XCTAssertEqual(room.choose("c", take: true), .sent)
        room.run(for: 0.2)   // the dealer took it; c's screen has not heard yet
        XCTAssertEqual(room.chip()?.takers, [2])
        XCTAssertEqual(room.chip("c")?.takers, [])
        XCTAssertEqual(room.choose("c", take: true), .ignored, "the second press of the same step")
        room.forge("c", choice: PlazaChipChoice(game: room.dealt!.id, step: oldStep, take: true, serial: 9))
        room.run(for: 0.3)
        XCTAssertEqual(room.chip("c")?.takers, [2], "c's screen heard it")
        XCTAssertEqual(room.choose("c", take: true), .ignored, "c's rest")
        room.run(for: 2.0)
        XCTAssertEqual(room.chip()?.takers, [2], "the forged choice with the old step is not applied")
        room.forged = [:]
        room.publish("c")
        room.run(for: 0.2)
        XCTAssertEqual(room.chip()?.chips[2], 11 + 2, "c holds one card and the pot of two")
        XCTAssertEqual(room.choose("c", take: true), .sent, "after its rest")
        room.run(for: 0.8)
        XCTAssertEqual(room.chip()?.takers, [2, 2])
    }

    func testAChoiceFromAPassedStepOrAnotherSeatIsDropped() throws {
        var room = Room(["a", "b", "c"])
        let lock = room.start()
        room.run(to: lock + 4.0)
        let id = try XCTUnwrap(room.dealt?.id)
        let step = try XCTUnwrap(room.chip()?.step)
        room.forge("b", choice: PlazaChipChoice(game: id, step: step, take: true, serial: 1))
        room.run(for: 1.0)
        XCTAssertEqual(room.chip()?.step, step, "b is not on turn")
        room.forged = [:]
        room.forge("a", choice: PlazaChipChoice(game: "other", step: step, take: true, serial: 1))
        room.run(for: 1.0)
        XCTAssertEqual(room.chip()?.step, step, "a choice for another game")
        room.forged = [:]
        room.choose("a", take: false)
        room.run(for: 0.5)
        XCTAssertEqual(room.chip()?.turn, 1)
        room.forge("a", choice: PlazaChipChoice(game: id, step: step, take: true, serial: 5))
        room.forge("b", choice: PlazaChipChoice(game: id, step: step, take: true, serial: 5))
        room.run(for: 2.0)
        XCTAssertEqual(room.chip()?.takers, [], "the old step is gone")
        XCTAssertEqual(room.chip()?.step, step + 1)
    }

    /// Review Focus 4.
    func testZeroChipsTakeAfterOneAndAHalfSecondsOrAtOnceOnY() throws {
        func staged() -> Room {
            var room = Room(["a", "b", "c"])
            room.start()
            room.run(for: 4.0)
            room.inject { $0.chips = [0, 16, 17]; $0.pot = 0 }
            return room
        }
        var room = staged()
        let id = try XCTUnwrap(room.dealt?.id)
        let step = try XCTUnwrap(room.chip()?.step)
        let t0 = room.base
        XCTAssertEqual(room.choose("a", take: false), .ignored, "N at zero chips")
        XCTAssertNil(room["a"].chipChoice)
        room.forge("a", choice: PlazaChipChoice(game: id, step: step, take: false, serial: 1))
        room.run(to: t0 + 1.3)
        XCTAssertEqual(room.chip()?.step, step, "a forged pass writes nothing, and the dealer has not taken yet")
        room.forged = [:]
        room.publish("a")
        var took1: Double?
        for _ in 0..<40 where took1 == nil { room.tick(); if room.chip()?.takers.count == 1 { took1 = room.base - t0 } }
        XCTAssertEqual(try XCTUnwrap(took1), 1.5, accuracy: 0.2)
        XCTAssertEqual(room.chip()?.last?.cause, .noChips)
        XCTAssertEqual(room.chip()?.timeouts, [0, 0, 0])
        XCTAssertEqual(room.chip()?.turn, 0, "first again on the fresh empty card")
        let t1 = room.base
        var took2: Double?
        for _ in 0..<60 where took2 == nil { room.tick(); if room.chip()?.takers.count == 2 { took2 = room.base - t1 } }
        XCTAssertEqual(try XCTUnwrap(took2), PlazaChip.restSeconds + PlazaChip.forcedTakeSeconds, accuracy: 0.2)
        XCTAssertEqual(room.chip()?.timeouts, [0, 0, 0])
        XCTAssertEqual(Set(room.live.map { room[$0].state }).count, 1, "every Mac holds the same state")

        var quick = staged()
        let q0 = quick.base
        quick.run(for: 0.5)
        XCTAssertEqual(quick.choose("a", take: true), .sent)
        quick.run(for: 0.3)
        XCTAssertEqual(quick.chip()?.takers, [0])
        XCTAssertEqual(quick.chip()?.last?.cause, .chose)
        XCTAssertLessThan(quick.base - q0, 1.2)
        XCTAssertEqual(Set(quick.live.map { quick[$0].state }).count, 1, "every Mac holds the same state")

        var away = staged()
        away.inject { $0.timeouts[0] = PlazaChip.awayAfter }
        away.run(for: 2.0)
        XCTAssertEqual(away.chip()?.takers, [], "an away seat is skipped, not taken for")
        XCTAssertEqual(away.chip()?.turn, 1)
        XCTAssertNotEqual(away.chip()?.last?.cause, .noChips)
    }

    func testTwoTimeoutsInARowMakeASeatAwayAndOneKeyBringsItBack() throws {
        var room = Room(["a", "b", "c"])
        let lock = room.start()
        room.run(to: lock + 3.1 + PlazaChip.turnSeconds + 0.3)
        XCTAssertEqual(room.chip()?.timeouts, [1, 0, 0])
        XCTAssertEqual(room.chip()?.last?.cause, .timeout)
        XCTAssertEqual(room.chip()?.chips, [10, 11, 11])
        room.choose("b", take: false)
        room.run(for: 0.3)
        room.choose("c", take: false)
        room.run(for: 0.3)
        XCTAssertEqual(room.chip()?.turn, 0)
        room.run(for: PlazaChip.turnSeconds + 0.3)
        XCTAssertEqual(room.chip()?.timeouts, [2, 0, 0], "away")
        XCTAssertEqual(room.chip()?.turn, 1)
        room.choose("b", take: false)
        room.run(for: 0.3)
        room.choose("c", take: false)
        room.run(for: 0.3)
        XCTAssertEqual(room.chip()?.turn, 1, "an away seat is skipped")
        XCTAssertEqual(room.choose("a", take: true), .back)
        room.run(for: 0.3)
        XCTAssertEqual(room.chip()?.timeouts, [0, 0, 0])
        XCTAssertEqual(room.chip()?.takers, [], "the key only brought it back")
        XCTAssertEqual(room.choose("a", take: true), .ignored, "not its turn")
    }

    func testAStaleChoiceDoesNotBringAnAwaySeatBack() throws {
        var room = Room(["a", "b", "c"])
        let lock = room.start()
        room.run(to: lock + 3.1)
        XCTAssertEqual(room.choose("a", take: false), .sent)
        room.inject { _ in }   // a write lands first: a's choice names a step that is gone, and stays in its presence
        room.run(for: 0.5)
        XCTAssertEqual(room.chip()?.handled, [0, 0, 0], "the choice was dropped")
        XCTAssertEqual(room["a"].chipChoice?.serial, 1)
        room.run(for: PlazaChip.turnSeconds + 0.3)
        XCTAssertEqual(room.chip()?.timeouts, [1, 0, 0])
        room.choose("b", take: false)
        room.run(for: 0.3)
        room.choose("c", take: false)
        room.run(for: 0.3)
        XCTAssertEqual(room.chip()?.turn, 0)
        room.run(for: PlazaChip.turnSeconds + 0.3)
        XCTAssertEqual(room.chip()?.timeouts, [2, 0, 0], "away")
        room.run(for: 3.0)
        XCTAssertEqual(room.chip()?.timeouts, [2, 0, 0], "the old key does not bring it back")
        room.choose("b", take: false)
        room.run(for: 0.3)
        room.choose("c", take: false)
        room.run(for: 0.3)
        XCTAssertEqual(room.chip()?.turn, 1, "an away seat is skipped")
        XCTAssertEqual(room.choose("a", take: true), .back, "a fresh key at the present step")
        room.run(for: 0.3)
        XCTAssertEqual(room.chip()?.timeouts, [0, 0, 0])
    }

    func testFewerThanTwoActiveSeatsEndTheGame() throws {
        var room = Room(["a", "b", "c"])
        room.start()
        room.run(for: 4.0)
        room.inject { $0.timeouts[1] = PlazaChip.awayAfter }
        let t0 = room.base
        room.leave("c")
        var ended: Double?
        for _ in 0..<80 where ended == nil { room.tick(); if room.dealt?.endedAt != nil { ended = room.base - t0 } }
        XCTAssertEqual(try XCTUnwrap(ended), PlazaBomb.absenceGrace, accuracy: 0.3)
        XCTAssertEqual(room.chip()?.left, [2])

        var two = Room(["a", "b"])
        two.start()
        two.run(for: 4.0)
        two.inject { $0.timeouts[1] = 1; $0.turn = 1 }
        let s0 = two.base
        var timedOut: Double?
        for _ in 0..<200 where timedOut == nil { two.tick(); if two.chip()?.timeouts[1] == PlazaChip.awayAfter { timedOut = two.base } }
        let t1 = try XCTUnwrap(timedOut)
        XCTAssertEqual(t1 - s0, PlazaChip.turnSeconds, accuracy: 0.3)
        XCTAssertNil(two.dealt?.endedAt)
        var end2: Double?
        for _ in 0..<80 where end2 == nil { two.tick(); if two.dealt?.endedAt != nil { end2 = two.base - t1 } }
        XCTAssertEqual(try XCTUnwrap(end2), PlazaBomb.absenceGrace, accuracy: 0.3)
        XCTAssertEqual(two.chip()?.left, [], "b is away, not gone")
        two.run(for: PlazaChip.turnSeconds * 2)
        XCTAssertEqual(two.chip()?.timeouts[1], PlazaChip.awayAfter, "no timer fires once the game is over")
        XCTAssertNotNil(PlazaChip.accepted(two.chip()!, players: 2))
    }

    func testTheTenMinuteCapLeavesTheCardOwnedByNobody() throws {
        var room = Room(["a", "b", "c"])
        let lock = room.start()
        let lockWall = room.now("a").timeIntervalSince1970
        room.drive(limit: 700, delay: 14, stop: { $0.dealt?.endedAt != nil }, policy: alwaysPass)
        let s = try XCTUnwrap(room.dealt)
        let ended = try XCTUnwrap(s.endedAt)
        XCTAssertEqual(ended - (lockWall + PlazaGame.countdownSeconds + PlazaChip.maxPlaySeconds), 0, accuracy: 0.2)
        XCTAssertLessThan(s.chip?.takers.count ?? 99, PlazaChip.cardsInPlay)
        XCTAssertEqual((s.chip?.chips.reduce(0, +) ?? 0) + (s.chip?.pot ?? 0), 33, "the pot is kept, nothing is paid out")
        XCTAssertEqual(room.base - lock, ended - lockWall, accuracy: 0.3)
    }

    func testTheCapEndsInsideTheGameLife() throws {
        // `PlazaGame.clockSlack` (60 s) is the widest spread two Macs can have and still read each other's stamps: the dealer 45 s
        // ahead and the other 14 s behind, as berry five's test does (a 90 s spread would make b drop every state it hears).
        var room = Room(["a", "b"], skew: ["a": 45, "b": -14])
        room.start()
        var alwaysAlive = true
        room.drive(limit: 700, delay: 14, stop: { r in
            if !r.live.allSatisfy({ r[$0].phase(now: r.now($0)) != nil }) { alwaysAlive = false }
            return r.dealt?.endedAt != nil
        }, policy: alwaysPass)
        let ended = try XCTUnwrap(room.dealt?.endedAt)
        let opened = try XCTUnwrap(room.dealt?.opensAt)
        XCTAssertLessThan(ended - opened + PlazaChip.resultSeconds + 2 * 45, PlazaGame.maxLife, "the simulated game, its result and the clock spread")
        XCTAssertTrue(alwaysAlive)
        for id in room.live { XCTAssertNotNil(room[id].phase(now: room.now(id)), id) }
    }

    func testTheSameGameEndsTheSameWithClocksFortyFiveSecondsApart() throws {
        func play(skew: [String: Double]) -> (PlazaChipState, String?)? {
            var room = Room(["a", "b", "c"], skew: skew)
            room.start()
            room.drive(limit: 400, stop: { $0.dealt?.endedAt != nil }, policy: takeRich)
            room.run(for: 0.5)
            guard let s = room.dealt, s.endedAt != nil, let chip = s.chip else { return nil }
            XCTAssertEqual(Set(room.live.map { room[$0].state }).count, 1)
            return (chip, s.winner)
        }
        let plain = try XCTUnwrap(play(skew: [:]))
        let skewed = try XCTUnwrap(play(skew: ["a": 45, "b": 0, "c": -14]))   // the dealer's own clock is the shifted one
        XCTAssertEqual(plain.0, skewed.0)
        XCTAssertEqual(plain.1, skewed.1)
        XCTAssertEqual(plain.0.takers.count, PlazaChip.cardsInPlay)
    }

    func testTheTurnTimeCountsFromWhenThisMachineSawTheStep() throws {
        var room = Room(["a", "b", "c"])
        let lock = room.start()
        room.lag["c"] = 0.4   // after the lock: c has said yes by then
        room.run(to: lock + 3.1)
        room.choose("a", take: false)
        room.run(for: 0.3)
        XCTAssertEqual(room.chip()?.turn, 1)
        room.run(for: 1.5)
        XCTAssertEqual(room.chip("c")?.step, 1)
        let dealer = try XCTUnwrap(room["a"].chipTurnLeft(now: room.now("a")))
        let late = try XCTUnwrap(room["c"].chipTurnLeft(now: room.now("c")))
        XCTAssertEqual(late - dealer, 0.4, accuracy: 0.01)
        XCTAssertEqual(dealer, PlazaChip.turnSeconds - 1.8 + 0.1, accuracy: 0.25)
    }

    func testALeaverIsSkippedAndRankedOut() throws {
        var room = Room(["a", "b", "c"])
        let lock = room.start()
        room.run(to: lock + 3.1)
        room.choose("a", take: false)
        room.run(for: 0.3)
        room.choose("b", take: false)
        room.run(for: 0.3)
        XCTAssertEqual(room.chip()?.turn, 2)
        room.leave("c")
        room.run(for: 0.5)
        XCTAssertEqual(room.chip()?.turn, 0, "c is skipped")
        XCTAssertNil(room.dealt?.endedAt)
        room.leave("b")
        room.run(for: PlazaBomb.absenceGrace + 0.5)
        let s = try XCTUnwrap(room.dealt)
        XCTAssertNotNil(s.endedAt)
        XCTAssertEqual(s.chip?.left, [1, 2])
        XCTAssertEqual(s.winner, "a", "the one left wins")
        XCTAssertEqual(PlazaChip.standings(s).first?.id, "a")
        XCTAssertEqual(PlazaChip.standings(s).last?.left, true)
    }

    func testTheDealerMissingForThreeSecondsIsReplacedByTheSmallestPlayingID() {
        var room = Room(["a", "b", "c"])
        let lock = room.start(host: "c")
        room.run(to: lock + 3.5)
        room.gone = ["c"]
        room.tick()
        let t = room.base
        XCTAssertEqual(room["a"].chipDealer, "c")
        XCTAssertEqual(room.choose("a", take: false), .sent)
        room.run(to: t + 2.9)
        XCTAssertEqual(room["a"].chipDealer, "c", "not yet")
        XCTAssertEqual(room.wrote["a"] ?? 0, 0)
        XCTAssertEqual(room.chip()?.step, 0)
        room.run(to: t + 3.0)
        XCTAssertEqual(room["a"].chipDealer, "a")
        XCTAssertEqual(room["b"].chipDealer, "a")
        XCTAssertEqual(room.wrote["a"], 1, "a deals once it is the dealer: it applies its own choice")
        XCTAssertEqual(room.chip()?.turn, 1)
        room.run(for: 2.0)
        XCTAssertEqual(room.wrote["b"] ?? 0, 0, "never b")
    }

    /// Review Focus 5.
    func testATakeoverMidTurnAppliesTheChoiceOnceAndKeepsTheTurnClock() throws {
        var room = Room(["a", "b", "c"])
        let lock = room.start(host: "c")
        room.run(to: lock + 5.0)
        XCTAssertEqual(room.choose("a", take: false), .sent)
        room.gone = ["c"]   // the host is gone before it can apply the choice
        room.run(to: lock + 12.0)
        XCTAssertEqual(room.chip()?.chips, [10, 11, 11], "applied once")
        XCTAssertEqual(room.chip()?.pot, 1)
        XCTAssertEqual(room.chip()?.step, 1)
        XCTAssertEqual(room.chip()?.handled, [1, 0, 0])
        XCTAssertEqual(room.wrote["a"], 1)
        XCTAssertEqual(room.chip("b")?.step, 1)
        XCTAssertEqual(Set(room.live.map { room[$0].state }).count, 1, "every Mac left holds the same state")

        var second = Room(["a", "b", "c"])
        let lock2 = second.start(host: "c")
        second.run(to: lock2 + 3.1)
        second.choose("a", take: false)
        second.run(for: 0.3)
        XCTAssertEqual(second.chip("a")?.turn, 1)
        let turnSeen = second.base   // a and b saw b's turn about now
        second.gone = ["c"]
        second.run(to: turnSeen + 8.0)
        XCTAssertEqual(second["a"].chipDealer, "a")
        second.run(to: turnSeen + PlazaChip.turnSeconds - 0.3)
        XCTAssertEqual(second.chip()?.timeouts, [0, 0, 0])
        second.run(to: turnSeen + PlazaChip.turnSeconds + 0.4)
        XCTAssertEqual(second.chip()?.timeouts, [0, 1, 0], "15 s from when a first saw the turn, not from the takeover")
        XCTAssertEqual(second.wrote["a"], 1)
        XCTAssertEqual(Set(second.live.map { second[$0].state }).count, 1, "every Mac left holds the same state")
    }

    func testTheHostComingBackDealsAgainAndTheTablesAgree() {
        var room = Room(["a", "b", "c"])
        room.start(host: "c")
        room.gone = ["c"]
        room.run(for: 4.0)
        room.choose("a", take: false)
        room.run(for: 0.5)
        XCTAssertEqual(room.chip()?.step, 1, "a dealt meanwhile")
        room.gone = []
        room.hearAll()
        let wrote = room.wrote
        room.run(for: PlazaChip.turnSeconds + 1.0)
        XCTAssertEqual(room.wrote["a"] ?? 0, wrote["a"] ?? 0, "a no longer writes")
        XCTAssertEqual(room.wrote["b"] ?? 0, wrote["b"] ?? 0)
        XCTAssertGreaterThan(room.wrote["c"] ?? 0, 0, "the host deals again")
        XCTAssertEqual(Set(room.live.map { room[$0].state }).count, 1)
        XCTAssertEqual(room["b"].chipDealer, "c")
    }

    func testACutOffDealerWritesNothingAndStepsOut() {
        var room = Room(["a", "b", "c"])
        room.start(host: "c")
        room.run(for: 3.5)
        let before = room["c"].state
        room.cutOff = ["c"]
        room.choose("a", take: false)
        room.run(for: 11.0)
        XCTAssertEqual(room["c"].state, before, "it changed nothing while cut off")
        XCTAssertEqual(room.wrote["c"] ?? 0, 0)
        XCTAssertNil(room["c"].joined)
        XCTAssertEqual(room["c"].lostConnection, before?.id)
        XCTAssertEqual(room.chip()?.step, 1, "the smallest playing id dealt meanwhile")
        XCTAssertEqual(room["a"].chipDealer, "a")
        XCTAssertEqual(room.wrote["b"] ?? 0, 0)
    }

    func testACopyWithoutTheChipPayloadIsNeverDealt() {
        var room = Room(["a", "b"])
        _ = room["a"].open(.chip, now: room.now("a"))
        room.publish("a")
        room.tick()
        room["b"].answer(join: true, now: room.now("b"))
        room.tick()
        room["a"].requestStart()
        room.lag["b"] = 100_000   // b hears nothing from here on
        for _ in 0..<10 where room["a"].state?.startsAt == nil { room.tick() }
        var stripped = room["a"].state!
        XCTAssertNotNil(stripped.chip)
        stripped.chip = nil
        var b = room["b"]
        b.learn(stripped, from: "a", now: room.now("b"))
        XCTAssertNil(b.chipPhase(now: room.now("b")))
        let held = b.state
        for i in 1...50 {
            let now = Date(timeIntervalSince1970: room.now("b").timeIntervalSince1970 + Double(i) * 0.1)
            XCTAssertFalse(b.tick(now: now, present: ["a"], joins: ["a"], connected: true, heard: ["a"]))
        }
        XCTAssertEqual(b.state, held)
        XCTAssertNil(b.chipDealer)
    }

    func testAnEndedChipGameNeverComesBack() {
        var room = Room(["a", "b", "c"])
        let lock = room.start(host: "b")
        room.run(to: lock + 7.0)
        let id = room["b"].state?.id
        room.leave("a")   // its plaza closed: its running copy keeps arriving
        XCTAssertNil(room["a"].state?.endedAt)
        room.drive(limit: 300, ref: "b", stop: { $0["b"].state?.endedAt != nil }, policy: takeRich)
        XCTAssertNotNil(room["b"].state?.endedAt, "the others finished the game")
        var back = false
        for _ in 0..<(Int(PlazaGame.endedKeep) + 20) * 10 {
            room.tick()
            for e in room.live {
                if let s = room[e].state, s.endedAt == nil { back = true }
                let phase = room[e].chipPhase(now: room.now(e))
                if phase != nil, phase != .over { back = true }
            }
        }
        XCTAssertFalse(back, "an ended game never comes back")
        XCTAssertEqual(id, room["a"].state?.id, "a's frozen copy was still there")
    }

    func testWhenAllPlayersLeaveTogetherAWatcherDropsTheGame() {
        var room = Room(["a", "b", "c", "d"])
        room.notJoining = ["d"]
        let lock = room.start()
        room.run(to: lock + 5.0)
        let before = ["a", "b", "c"].map { room[$0].state }
        for id in ["a", "b", "c"] { room.leave(id) }
        XCTAssertEqual(["a", "b", "c"].map { room[$0].state }, before, "no one wrote when leaving")
        room.run(for: PlazaDraw.abandonedAfter - 1)
        XCTAssertNotNil(room["d"].state, "still waiting out the grace")
        room.run(for: 3.0)
        XCTAssertNil(room["d"].state, "the watcher dropped the game")
        XCTAssertNil(room["d"].chipPhase(now: room.now("d")))
        room.run(for: 10.0)
        XCTAssertNil(room["d"].state, "the frozen copies do not bring it back")
    }
}
