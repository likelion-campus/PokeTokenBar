import XCTest
@testable import PokeTokenBar

/// The obstacle race's engine: the dealer, the round clocks and the runs, with several Macs' engines exchanging what they know.
/// Each Mac has its own wall clock (`skew`) and a receive `lag`. Same room as `PlazaAuctionEngineTests`, with a run instead of a bid.
final class PlazaRaceEngineTests: XCTestCase {
    private struct Entry {
        var time: Double
        var state: PlazaGameState?
        var run: PlazaRaceRun?
    }

    private struct Room {
        var engines: [String: PlazaGameEngine]
        var skew: [String: Double]
        /// A Mac hears the others' states and bids this much later.
        var lag: [String: Double] = [:]
        var gone: Set<String> = []
        /// Not heard from at all: it reaches nobody and nobody reaches it.
        var cutOff: Set<String> = []
        /// Closed plaza: never ticked, never learns, not in anyone's `present`, but connected, so its last copy is still heard.
        var closed: Set<String> = []
        var notJoining: Set<String> = []
        /// A made-up run that rides this Mac's presence instead of its real one.
        var forged: [String: PlazaRaceRun] = [:]
        var origin: Double = 1_800_000_000
        var ticks = 0
        var wrote: [String: Int] = [:]
        var sent: [String: [Entry]] = [:]

        var base: Double { origin + Double(ticks) / 10 }

        init(_ ids: [String], skew: [String: Double] = [:], seed: UInt64 = 348) {
            engines = Dictionary(uniqueKeysWithValues: ids.map { id in
                var e = PlazaGameEngine(me: id)
                e.makeSeed = { seed }
                e.racesUnlocked = true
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
        func race(_ id: String = "a") -> PlazaRaceState? { engines[id]!.state?.race }
        func scored(_ id: String = "a") -> Int { race(id)?.marks.count ?? 0 }
        func phase(_ id: String) -> PlazaRacePhase? { engines[id]!.racePhase(now: now(id)) }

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
            let next = Entry(time: base, state: e.state, run: forged[id] ?? e.raceRun)
            if let last = sent[id]?.last, last.state == next.state, last.run == next.run { return }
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
                var runs: [String: PlazaRaceRun] = [:]
                for other in engines.keys where other != id && hears(id, other) { if let r = entry(for: id, from: other)?.run { runs[other] = r } }
                let heard = heard(for: id)
                if engines[id]!.tick(now: now(id), present: present(for: id), joins: joins(for: id), connected: !heard.isEmpty,
                                     heard: heard, runs: runs) { wrote[id, default: 0] += 1 }
                publish(id)
            }
            hearAll()
        }

        mutating func run(for seconds: Double) { run(to: base + seconds) }

        mutating func run(to t: Double) { while base < t - 1e-5 { tick() } }

        /// Opens a race by `host`, the others (but `notJoining`) join, the host locks. Returns the base time of the lock.
        @discardableResult
        mutating func start(host: String = "a") -> Double {
            _ = engines[host]!.open(.race, now: now(host))
            publish(host)
            tick()
            for id in live where id != host && !notJoining.contains(id) { engines[id]!.answer(join: true, now: now(id)) }
            tick()
            engines[host]!.requestStart()
            for _ in 0..<20 where engines[host]!.state?.startsAt == nil { tick() }
            wrote = [:]
            return base
        }

        /// Sets `id`'s run for the round its own engine sees in play.
        mutating func runAt(_ id: String, tile: TilePoint, finishMs: Int? = nil) {
            guard let s = engines[id]!.state else { return }
            engines[id]!.setRaceRun(PlazaRaceRun(game: s.id, round: (s.race?.marks.count ?? 0) + 1, tile: tile, facing: .up, finishMs: finishMs))
            publish(id)
        }

        mutating func finish(_ id: String, ms: Int) {
            let x = engines[id]!.raceRun?.tile.x ?? 0
            runAt(id, tile: TilePoint(x: x, y: 0), finishMs: ms)
        }

        mutating func forge(_ id: String, run: PlazaRaceRun) {
            forged[id] = run
            publish(id)
        }

        mutating func leave(_ id: String) {
            engines[id]!.leave(now: now(id), present: present(for: id))
            publish(id)
            closed.insert(id)
        }

        /// Ticks until `stop` or `limit` seconds. Each Mac (but `silent`) in a running round reports its run: it finishes `finishAfter[id]` s into its
        /// own run (never when absent), else stands on row `rows[id]` (50 by default).
        mutating func drive(limit: Double, finishAfter: [String: Double] = [:], rows: [String: Int] = [:], silent: Set<String> = [],
                            stop: (Room) -> Bool = { _ in false }) {
            let end = base + limit
            while base < end - 1e-5, !stop(self) {
                tick()
                for id in live where !silent.contains(id) {
                    guard case .running? = engines[id]!.racePhase(now: now(id)), let s = engines[id]!.state, s.endedAt == nil,
                          let seat = s.players.firstIndex(of: id), let start = engines[id]!.raceRunStart(now: now(id)) else { continue }
                    let elapsed = now(id).timeIntervalSince(start)
                    if engines[id]!.raceRun?.finishMs != nil, engines[id]!.raceRun?.round == s.race.map({ $0.marks.count + 1 }) {
                        continue   // finished in this round: the run stands
                    } else if let f = finishAfter[id], elapsed >= f - 1e-5 {
                        finish(id, ms: Int((elapsed * 10).rounded()) * 100)
                    } else {
                        runAt(id, tile: TilePoint(x: seat, y: rows[id] ?? 50))
                    }
                }
            }
        }

        /// The dealer's start of the round in play (nil unless it is running).
        func runStart(of id: String = "a") -> Double? { engines[id]!.raceRunStart(now: now(id))?.timeIntervalSince1970 }
    }

    private let all = ["a": 30.0, "b": 31.0, "c": 32.0]

    // MARK: - Games

    func testThreeRoundsPlayToTheEndAndEveryEngineAgrees() throws {
        var room = Room(["a", "b", "c"])
        room.start()
        room.drive(limit: 400, finishAfter: all, stop: { $0.dealt?.endedAt != nil })
        let s = try XCTUnwrap(room.dealt)
        XCTAssertNotNil(s.endedAt)
        XCTAssertEqual(s.race?.marks.count, 3)
        XCTAssertEqual(s.race?.marks[0].compactMap { $0?.ms }, [30_000, 31_000, 32_000])
        XCTAssertEqual(s.race?.left, [])
        XCTAssertEqual(s.winner, "a")
        XCTAssertEqual(Set(room.live.map { room[$0].state }).count, 1, "every Mac holds the same state")
        let standings = PlazaRace.standings(s)
        for id in room.live { XCTAssertEqual(PlazaRace.standings(room[id].state!), standings) }
        for id in room.live { XCTAssertEqual(room.phase(id), .over, id) }
        for id in ["b", "c"] { XCTAssertEqual(room.wrote[id] ?? 0, 0, "only the dealer writes") }
    }

    func testTheRoundRunsAfterTheCountdownAndTheNextAfterTheResult() throws {
        var room = Room(["a", "b", "c"])
        let lock = room.start()
        room.run(to: lock + 2.9)
        guard case .countdown(round: 1, left: _)? = room.phase("b") else { return XCTFail("\(String(describing: room.phase("b")))") }
        room.run(to: lock + 3.1)
        XCTAssertEqual(room.phase("b"), .running(round: 1))
        for id in room.live { XCTAssertEqual(try XCTUnwrap(room.runStart(of: id)), lock + PlazaGame.countdownSeconds, accuracy: 0.11, id) }
        room.drive(limit: 60, finishAfter: ["a": 5, "b": 5, "c": 5], stop: { $0.scored() == 1 })
        let wrote = room.base
        for id in room.live {
            guard case let .result(round: 1, left: left)? = room.phase(id) else { return XCTFail("\(id): \(String(describing: room.phase(id)))") }
            XCTAssertEqual(left, 5, accuracy: 0.11)
        }
        room.run(to: wrote + 5.1)
        for id in room.live { guard case .countdown(round: 2, left: _)? = room.phase(id) else { return XCTFail("\(id): \(String(describing: room.phase(id)))") } }
        let next = try XCTUnwrap(room.runStart())
        XCTAssertEqual(next, wrote + 8, accuracy: 0.11)
        room.run(to: wrote + 8.1)
        for id in room.live {
            XCTAssertEqual(room.phase(id), .running(round: 2), id)
            XCTAssertEqual(try XCTUnwrap(room.runStart(of: id)), next, accuracy: 0.11)
            XCTAssertEqual(room.now(id).timeIntervalSince1970, next + 0.1, accuracy: 0.11)
        }
    }

    func testAllFinishedEndsTheRoundAtOnce() throws {
        var room = Room(["a", "b", "c"])
        room.start()
        var start: Double?
        room.drive(limit: 60, finishAfter: ["a": 10, "b": 10, "c": 10], stop: { r in
            if start == nil { start = r.runStart() }
            return r.scored() == 1
        })
        let s = try XCTUnwrap(start)
        XCTAssertEqual(room.base - s, 10, accuracy: 0.6)
        XCTAssertEqual(room.race()?.marks[0].map { $0?.row }, [0, 0, 0])
    }

    func testTwentySecondsAfterTheFirstFinishEndTheRound() throws {
        var room = Room(["a", "b", "c"])
        room.start()
        room.lag["a"] = 5   // the dealer sees b's finish 5 s after b made it
        var start: Double?
        room.drive(limit: 80, finishAfter: ["b": 10], stop: { r in
            if start == nil { start = r.runStart() }
            return r.scored() == 1
        })
        let s = try XCTUnwrap(start)
        // 10 s of b's own run + 5 s on the way = the dealer's first sight; 20 s from there, not from b's own 10 s.
        XCTAssertEqual(room.base - s, 35.1, accuracy: 0.4)
        XCTAssertGreaterThanOrEqual(room.base - s, 35.0)
        XCTAssertEqual(room.race()?.marks[0][1]?.ms, 10_000)
        XCTAssertNil(room.race()?.marks[0][0]?.ms)
        XCTAssertEqual(room.race()?.marks[0][0]?.row, 50)
    }

    func testNinetySecondsEndARoundNobodyFinished() throws {
        var room = Room(["a", "b", "c"])
        room.start()
        var start: Double?
        room.drive(limit: 120, rows: ["a": 30, "b": 20, "c": 45], stop: { r in
            if start == nil { start = r.runStart() }
            return r.scored() == 1
        })
        let s = try XCTUnwrap(start)
        XCTAssertEqual(room.base - s, 90, accuracy: 0.4)
        XCTAssertGreaterThanOrEqual(room.base - s, 90 - 1e-5)
        let marks = try XCTUnwrap(room.race()?.marks[0])
        XCTAssertEqual(marks.map { $0?.row }, [30, 20, 45])
        XCTAssertEqual(PlazaRace.ranks(marks), [2, 1, 3])
    }

    /// Review Focus 3.
    func testARunFromAnotherRoundOrGameIsIgnored() throws {
        var room = Room(["a", "b", "c"])
        room.start()
        room.drive(limit: 60, finishAfter: ["a": 5, "b": 5, "c": 5], stop: { $0.scored() == 1 })
        let id = try XCTUnwrap(room.dealt?.id)
        room.forge("c", run: PlazaRaceRun(game: id, round: 1, tile: TilePoint(x: 2, y: 0), facing: .up, finishMs: 10))
        room.forge("b", run: PlazaRaceRun(game: "another game", round: 2, tile: TilePoint(x: 1, y: 0), facing: .up, finishMs: 10))
        var start: Double?
        room.drive(limit: 120, silent: ["b", "c"], stop: { r in
            if start == nil { start = r.runStart() }
            return r.scored() == 2
        })
        let s = try XCTUnwrap(start)
        XCTAssertEqual(room.base - s, 90, accuracy: 0.4, "neither run ended or scored round 2 early")
        XCTAssertEqual(room.race()?.marks[1].map { $0?.ms }, [nil, nil, nil])
        XCTAssertEqual(room.race()?.marks[1].map { $0?.row }, [50, 93, 93])
    }

    /// R11.
    func testASeatWithoutARunScoresAsNeverMoved() throws {
        var room = Room(["a", "b", "c"])
        room.start()
        room.drive(limit: 80, finishAfter: ["a": 10, "b": 12], silent: ["c"], stop: { $0.scored() == 1 })
        let marks = try XCTUnwrap(room.race()?.marks[0])
        XCTAssertEqual(marks[2], PlazaRaceMark(ms: nil, row: PlazaRace.maxRows - 1))
        XCTAssertEqual(PlazaRace.points(marks), [3, 2, 1])
    }

    func testALeaverGetsNoMarkAndIsListedAtTheEnd() throws {
        var room = Room(["a", "b", "c"])
        room.start()
        room.drive(limit: 60, finishAfter: ["a": 5, "b": 5, "c": 5], stop: { $0.scored() == 1 })
        room.drive(limit: 60, stop: { r in r.phase("a") == .running(round: 2) })
        room.run(for: 10)
        room.leave("c")
        room.drive(limit: 400, finishAfter: ["a": 20, "b": 21], stop: { $0.dealt?.endedAt != nil })
        let s = try XCTUnwrap(room.dealt)
        XCTAssertEqual(s.race?.marks.count, 3)
        let seat = try XCTUnwrap(s.players.firstIndex(of: "c"))
        XCTAssertNotNil(s.race?.marks[0][seat])
        XCTAssertNil(s.race?.marks[1][seat])
        XCTAssertNil(s.race?.marks[2][seat])
        XCTAssertEqual(s.race?.left, [seat])
        let last = try XCTUnwrap(PlazaRace.standings(s).last)
        XCTAssertEqual(last.id, "c")
        XCTAssertTrue(last.left)
        XCTAssertNil(last.rank)
    }

    /// R12.
    func testFewerThanTwoPlayersEndTheGameAndDropTheRoundInPlay() throws {
        var room = Room(["a", "b", "c"])
        room.start()
        room.drive(limit: 60, finishAfter: ["a": 5, "b": 5, "c": 5], stop: { $0.scored() == 1 })
        room.drive(limit: 60, stop: { r in r.phase("a") == .running(round: 2) })
        room.run(for: 5)
        room.leave("b")
        room.leave("c")
        let t0 = room.base
        var ended: Double?
        for _ in 0..<80 where ended == nil { room.tick(); if room.dealt?.endedAt != nil { ended = room.base - t0 } }
        XCTAssertEqual(try XCTUnwrap(ended), PlazaBomb.absenceGrace, accuracy: 0.3)
        let s = try XCTUnwrap(room.dealt)
        XCTAssertEqual(s.race?.marks.count, 1, "round 2 was dropped")
        XCTAssertEqual(s.race?.left, s.players.indices.filter { s.players[$0] != "a" })
        XCTAssertEqual(room.phase("a"), .over)
    }

    func testTheDealerVanishingMidRoundHandsOverAndTheRoundStillEnds() throws {
        var room = Room(["a", "b", "c"])
        room.start()
        room.drive(limit: 60, finishAfter: ["a": 5, "b": 5, "c": 5], stop: { $0.scored() == 1 })
        room.drive(limit: 60, stop: { r in r.phase("b") == .running(round: 2) })
        let start = try XCTUnwrap(room.runStart(of: "b"))
        room.run(to: start + 10)
        room.gone = ["a"]
        room.run(to: start + 12.9)
        XCTAssertEqual(room["b"].raceDealer, "a", "not yet")
        room.run(to: start + 13.3)
        XCTAssertEqual(room["b"].raceDealer, "b")
        XCTAssertEqual(room.scored("b"), 1)
        room.drive(limit: 120, silent: ["a"], stop: { $0.scored("b") == 2 })
        XCTAssertEqual(room.now("b").timeIntervalSince1970 - start, 90, accuracy: 0.4, "b's own 90 s")
        XCTAssertEqual(room.race("b")?.marks[1].map { $0 == nil }, [true, false, false], "a is gone")
        XCTAssertEqual(room.wrote["b"], 1)
        XCTAssertEqual(room.race("b"), room.race("c"))
    }

    func testAHandOffAfterTheFirstFinishDoesNotRestartTheTwentySeconds() throws {
        var room = Room(["a", "b", "c"])
        room.start()
        room.drive(limit: 60, stop: { $0.phase("b") == .running(round: 1) })
        let start = try XCTUnwrap(room.runStart(of: "b"))
        room.drive(limit: 22, finishAfter: ["b": 10])   // b finishes 10 s in; everyone sees it
        room.gone = ["a"]   // the dealer vanishes 12 s after the finish
        room.drive(limit: 60, finishAfter: ["b": 10], silent: ["a"], stop: { $0.scored("b") == 1 })
        XCTAssertEqual(room.scored("b"), 1)
        // b's own sight of the finish began about 10 s in: the round ends at about 30 s, not 20 s after the hand-off.
        XCTAssertLessThan(room.now("b").timeIntervalSince1970 - start, 33)
    }

    func testTheDealerVanishingBetweenRoundsHandsOver() throws {
        var room = Room(["a", "b", "c"])
        room.start()
        room.drive(limit: 60, finishAfter: ["a": 5, "b": 5, "c": 5], stop: { $0.scored() == 1 })
        room.run(for: 2)
        room.gone = ["a"]
        room.drive(limit: 40, finishAfter: ["b": 5, "c": 6], silent: ["a"], stop: { $0.scored("b") == 2 })
        XCTAssertEqual(room.scored("b"), 2)
        XCTAssertEqual(room["b"].raceDealer, "b")
        XCTAssertEqual(room.race("b"), room.race("c"))
        XCTAssertNil(room.race("b")?.marks[1][0])
    }

    func testTheSameRaceEndsTheSameWithClocksFortyFiveSecondsApart() throws {
        func play(skew: [String: Double]) -> (PlazaRaceState, String?)? {
            var room = Room(["a", "b", "c"], skew: skew)
            room.start(host: "c")
            room.drive(limit: 400, finishAfter: all, stop: { $0.dealt?.endedAt != nil })
            room.run(for: 0.5)
            guard let s = room.dealt, s.endedAt != nil, let r = s.race else { return nil }
            XCTAssertEqual(Set(room.live.map { room[$0].state?.race }).count, 1)
            return (r, s.winner)
        }
        let plain = try XCTUnwrap(play(skew: [:]))
        // The dealer c is in the middle; a at +45 would miss the recruiting window itself.
        // Two PCs 90 s apart exceed PlazaGame.clockSlack (60 s) for every game, so a and b stay 89 s apart.
        let skewed = try XCTUnwrap(play(skew: ["a": 44, "b": -45]))
        XCTAssertEqual(plain.0.marks, skewed.0.marks)
        XCTAssertEqual(plain.1, skewed.1)
        XCTAssertEqual(plain.0.marks.count, 3)
    }

    func testTheLongestRaceEndsInsideTheGameLife() throws {
        XCTAssertLessThan(PlazaGame.recruitSeconds + PlazaGame.hostGrace + PlazaGame.countdownSeconds
                          + 3 * (PlazaRace.resultSeconds + 3 + PlazaRace.roundSeconds + PlazaBomb.absenceGrace)
                          + PlazaRace.finalSeconds + 2 * 45, PlazaGame.maxLife)
        var room = Room(["a", "b", "c", "d"], skew: ["a": 45, "b": -45])
        room.start(host: "c")
        var alwaysAlive = true
        room.drive(limit: 600, stop: { r in
            if !r.live.allSatisfy({ r[$0].phase(now: r.now($0)) != nil }) { alwaysAlive = false }
            return r.dealt?.endedAt != nil
        })
        XCTAssertEqual(room.dealt?.race?.marks.count, 3)
        XCTAssertNotNil(room["c"].state?.endedAt)
        XCTAssertTrue(alwaysAlive)
        for id in room.live { XCTAssertNotNil(room[id].phase(now: room.now(id)), id) }
    }

    func testACutOffDealerWritesNothingAndStepsOut() {
        var room = Room(["a", "b", "c"])
        let lock = room.start(host: "c")
        room.run(to: lock + 3.1)
        let before = room["c"].state
        room.cutOff = ["c"]
        room.drive(limit: 12, finishAfter: ["a": 5, "b": 5], silent: ["c"])
        XCTAssertEqual(room["c"].state, before, "it changed nothing while cut off")
        XCTAssertEqual(room.wrote["c"] ?? 0, 0)
        XCTAssertNil(room["c"].joined)
        XCTAssertEqual(room["c"].lostConnection, before?.id)
        XCTAssertEqual(room.scored(), 1, "the smallest playing id dealt meanwhile")
        XCTAssertEqual(room["a"].raceDealer, "a")
        XCTAssertEqual(room.wrote["b"] ?? 0, 0)
    }

    /// §10.
    func testACopyWithoutTheRacePayloadIsNeverDealt() {
        var room = Room(["a", "b"])
        _ = room["a"].open(.race, now: room.now("a"))
        room.publish("a")
        room.tick()
        room["b"].answer(join: true, now: room.now("b"))
        room.tick()
        room["a"].requestStart()
        room.lag["b"] = 100_000   // b hears nothing from here on
        for _ in 0..<10 where room["a"].state?.startsAt == nil { room.tick() }
        var stripped = room["a"].state!
        XCTAssertNotNil(stripped.race, "the lock carries the payload")
        stripped.race = nil
        var b = room["b"]
        b.learn(stripped, from: "a", now: room.now("b"))
        XCTAssertNil(b.racePhase(now: room.now("b")))
        let held = b.state
        for i in 1...50 {
            let now = Date(timeIntervalSince1970: room.now("b").timeIntervalSince1970 + Double(i) * 0.1)
            XCTAssertFalse(b.tick(now: now, present: ["a"], joins: ["a"], connected: true, heard: ["a"]))
        }
        XCTAssertEqual(b.state, held)
        XCTAssertNil(b.raceDealer)
    }

    /// #396.
    func testAnEndedRaceNeverComesBack() {
        var room = Room(["a", "b", "c"])
        let lock = room.start(host: "b")
        room.run(to: lock + 7.0)
        let id = room["b"].state?.id
        room.leave("a")   // its plaza closed: its running copy keeps arriving
        XCTAssertNil(room["a"].state?.endedAt)
        room.drive(limit: 300, finishAfter: ["b": 5, "c": 6], stop: { $0["b"].state?.endedAt != nil })
        XCTAssertNotNil(room["b"].state?.endedAt, "the others finished the game")
        var back = false
        for _ in 0..<(Int(PlazaGame.endedKeep) + 20) * 10 {
            room.tick()
            for e in room.live {
                if let s = room[e].state, s.endedAt == nil { back = true }
                let phase = room.phase(e)
                if phase != nil, phase != .over { back = true }
            }
        }
        XCTAssertFalse(back, "an ended game never comes back")
        XCTAssertEqual(id, room["a"].state?.id, "a's frozen copy was still there")
    }

    func testWhenAllPlayersLeaveTogetherAWatcherDropsTheRace() {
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
        XCTAssertNil(room["d"].state, "the watcher dropped the race")
        XCTAssertNil(room.phase("d"))
        room.run(for: 10.0)
        XCTAssertNil(room["d"].state, "the frozen copies do not bring it back")
    }

    func testMyRunIsKeptOnlyForThisGameTheRoundInPlayAndWhileIPlay() throws {
        var room = Room(["a", "b", "c"])
        room.notJoining = ["c"]
        func run(_ id: String, game: String, round: Int) -> PlazaRaceRun {
            PlazaRaceRun(game: game, round: round, tile: TilePoint(x: 1, y: 40), facing: .up)
        }
        let lock = room.start()
        let id = try XCTUnwrap(room.dealt?.id)
        room.run(to: lock + 3.1)
        room["b"].setRaceRun(run("b", game: "another game", round: 1))
        XCTAssertNil(room["b"].raceRun, "another game")
        room["b"].setRaceRun(run("b", game: id, round: 2))
        XCTAssertNil(room["b"].raceRun, "a round that is not in play")
        room["b"].setRaceRun(run("b", game: id, round: 1))
        XCTAssertEqual(room["b"].raceRun, run("b", game: id, round: 1))
        room["c"].setRaceRun(run("c", game: id, round: 1))
        XCTAssertNil(room["c"].raceRun, "a watcher plays no run")
        room.drive(limit: 120, finishAfter: ["a": 5, "b": 5], stop: { $0.scored() == 1 })
        XCTAssertNil(room["b"].raceRun, "the round changed")
        room["b"].setRaceRun(run("b", game: id, round: 1))
        XCTAssertNil(room["b"].raceRun, "round 1 is over")
        room.drive(limit: 400, finishAfter: ["a": 5, "b": 5], stop: { $0.dealt?.endedAt != nil })
        XCTAssertNil(room["b"].raceRun, "the game is over")
    }
}
