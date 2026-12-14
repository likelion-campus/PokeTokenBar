import XCTest
@testable import PokeTokenBar

/// The flag game's engine: the dealer, the leavers and the single end write, with several Macs' engines exchanging what they know.
/// Each Mac has its own wall clock (`skew`) and a receive `lag`. Same room as `PlazaRaceEngineTests`, with a report instead of a run.
final class PlazaFlagEngineTests: XCTestCase {
    private struct Entry {
        var time: Double
        var state: PlazaGameState?
        var report: PlazaFlagReport?
    }

    private struct Room {
        var engines: [String: PlazaGameEngine]
        var skew: [String: Double]
        /// A Mac hears the others' states and reports this much later.
        var lag: [String: Double] = [:]
        var gone: Set<String> = []
        /// Not heard from at all: it reaches nobody and nobody reaches it.
        var cutOff: Set<String> = []
        /// Closed plaza: never ticked, never learns, not in anyone's `present`, but connected, so its last copy is still heard.
        var closed: Set<String> = []
        var notJoining: Set<String> = []
        /// A made-up report that rides this Mac's presence instead of its real one.
        var forged: [String: PlazaFlagReport] = [:]
        var origin: Double = 1_800_000_000
        var ticks = 0
        var wrote: [String: Int] = [:]
        var sent: [String: [Entry]] = [:]

        var base: Double { origin + Double(ticks) / 10 }

        init(_ ids: [String], skew: [String: Double] = [:], seed: UInt64 = 348) {
            engines = Dictionary(uniqueKeysWithValues: ids.map { id in
                var e = PlazaGameEngine(me: id)
                e.makeSeed = { seed }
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
        var totalWrites: Int { wrote.values.reduce(0, +) }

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
            let next = Entry(time: base, state: e.state, report: forged[id] ?? e.flagReport)
            if let last = sent[id]?.last, last.state == next.state, last.report == next.report { return }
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
                var flags: [String: PlazaFlagReport] = [:]
                for other in engines.keys where other != id && hears(id, other) { if let r = entry(for: id, from: other)?.report { flags[other] = r } }
                let heard = heard(for: id)
                if engines[id]!.tick(now: now(id), present: present(for: id), joins: joins(for: id), connected: !heard.isEmpty,
                                     heard: heard, flags: flags) { wrote[id, default: 0] += 1 }
                publish(id)
            }
            hearAll()
        }

        mutating func run(for seconds: Double) { run(to: base + seconds) }

        mutating func run(to t: Double) { while base < t - 1e-5 { tick() } }

        /// Opens a flag game by `host`, the others (but `notJoining`) join, the host locks. Returns the base time of the lock.
        @discardableResult
        mutating func start(host: String = "a") -> Double {
            _ = engines[host]!.open(.flags, now: now(host))
            publish(host)
            tick()
            for id in live where id != host && !notJoining.contains(id) { engines[id]!.answer(join: true, now: now(id)) }
            tick()
            engines[host]!.requestStart()
            for _ in 0..<20 where engines[host]!.state?.startsAt == nil { tick() }
            wrote = [:]
            return base
        }

        /// Sets `id`'s own report: `passed` rounds in a row, and whether it fell in the round after.
        mutating func report(_ id: String, passed: Int, out: Bool = false) {
            guard let s = engines[id]!.state else { return }
            engines[id]!.setFlagReport(PlazaFlagReport(game: s.id, passed: passed, out: out ? true : nil, presses: 0, side: nil))
            publish(id)
        }

        mutating func forge(_ id: String, _ report: PlazaFlagReport) {
            forged[id] = report
            publish(id)
        }

        mutating func leave(_ id: String) {
            engines[id]!.leave(now: now(id), present: present(for: id))
            publish(id)
            closed.insert(id)
        }
    }

    private func results(_ s: PlazaGameState?) -> [PlazaFlagStanding]? { s?.flags?.results }

    /// A seat's result by id: the seats are drawn from the seed, not sorted.
    private func result(_ s: PlazaGameState?, _ id: String) -> PlazaFlagStanding? {
        guard let s, let seat = s.players.firstIndex(of: id), let r = results(s), r.indices.contains(seat) else { return nil }
        return r[seat]
    }

    // MARK: - Games

    func testTheLastOneStandingWinsAndEveryEngineAgrees() throws {
        var room = Room(["a", "b", "c"])
        room.start()
        room.run(for: 0.5)
        room.report("a", passed: 3)
        room.report("b", passed: 2, out: true)
        room.report("c", passed: 1, out: true)
        room.run(for: 1)
        let s = try XCTUnwrap(room.dealt)
        XCTAssertNotNil(s.endedAt)
        XCTAssertEqual(s.winner, "a")
        XCTAssertEqual(PlazaFlag.ending(of: s), PlazaFlagEnd.Ending(round: 2, outcome: .winners(["a"])))
        XCTAssertEqual(room.totalWrites, 1, "one write, by the dealer")
        for id in room.live {
            XCTAssertNotNil(room[id].state?.endedAt, id)
            XCTAssertEqual(room[id].state?.winner, "a", id)
            XCTAssertEqual(results(room[id].state), results(s), id)
            XCTAssertEqual(room[id].state.flatMap { PlazaFlag.ending(of: $0) }, PlazaFlagEnd.Ending(round: 2, outcome: .winners(["a"])), id)
        }
        XCTAssertEqual(result(s, "a"), PlazaFlagStanding(passed: 3, out: false))
        XCTAssertEqual(result(s, "b"), PlazaFlagStanding(passed: 2, out: true))
        XCTAssertEqual(result(s, "c"), PlazaFlagStanding(passed: 1, out: true))
    }

    /// Review Focus 2: an unheard seat is neither in nor out.
    func testTheDealerWaitsForEveryReportThroughTheRound() throws {
        var room = Room(["a", "b", "c"])
        room.start()
        room.run(for: 0.5)
        room.report("a", passed: 3)
        room.report("b", passed: 1, out: true)
        room.run(for: 3.9)   // c's report (it fell at 1) is on its way
        XCTAssertNil(room.dealt?.endedAt, "the end waits for c")
        XCTAssertNil(room["a"].flagHeard["c"], "c is heard as neither in nor out")
        XCTAssertNotNil(room["a"].flagHeard["b"])
        room.report("c", passed: 1, out: true)
        room.run(for: 1)
        XCTAssertNotNil(room.dealt?.endedAt)
        XCTAssertEqual(room.dealt?.winner, "a")
        XCTAssertEqual(room.totalWrites, 1)
        XCTAssertEqual(result(room.dealt, "c"), PlazaFlagStanding(passed: 1, out: true))
    }

    func testAReportFromAnotherGameIsIgnored() throws {
        var room = Room(["a", "b", "c"])
        room.start()
        room.run(for: 0.5)
        room.report("a", passed: 3)
        room.report("b", passed: 1, out: true)
        room.forge("c", PlazaFlagReport(game: "another game", passed: 0, out: true, presses: 0, side: nil))
        room.run(for: 5)
        XCTAssertNil(room.dealt?.endedAt, "a report of another game ended nothing")
        XCTAssertNil(room["a"].flagHeard["c"])
    }

    /// An older report that arrives after a newer one never takes a seat back.
    func testAnOlderReportNeverTakesAFallenSeatBack() throws {
        var room = Room(["a", "b", "c"])
        room.start()
        room.run(for: 0.5)
        let id = try XCTUnwrap(room.dealt?.id)
        room.report("a", passed: 3)
        room.report("b", passed: 1, out: true)
        room.run(for: 0.5)
        XCTAssertEqual(room["a"].flagHeard["b"], PlazaFlagStanding(passed: 1, out: true))
        room.forge("b", PlazaFlagReport(game: id, passed: 1, out: nil, presses: 0, side: nil))   // stale: before b fell
        room.run(for: 0.5)
        XCTAssertEqual(room["a"].flagHeard["b"], PlazaFlagStanding(passed: 1, out: true))
        room.report("c", passed: 1, out: true)
        room.run(for: 1)
        XCTAssertEqual(room.dealt?.winner, "a")
    }

    func testFallingTogetherIsADraw() throws {
        var room = Room(["a", "b", "c"])
        room.start()
        room.run(for: 0.5)
        room.report("a", passed: 2, out: true)
        room.report("b", passed: 2, out: true)
        room.report("c", passed: 1, out: true)
        room.run(for: 1)
        let s = try XCTUnwrap(room.dealt)
        XCTAssertNotNil(s.endedAt)
        XCTAssertNil(s.winner)
        guard case let .draw(fell)? = PlazaFlag.ending(of: s)?.outcome else { return XCTFail("not a draw") }
        XCTAssertEqual(Set(fell), ["a", "b"])
    }

    func testPassingTheLastRoundCrownsEveryoneLeft() throws {
        var room = Room(["a", "b", "c"])
        room.start()
        room.run(for: 0.5)
        room.report("a", passed: PlazaFlag.maxRounds)
        room.report("b", passed: PlazaFlag.maxRounds)
        room.report("c", passed: PlazaFlag.maxRounds - 1, out: true)
        room.run(for: 1)
        let s = try XCTUnwrap(room.dealt)
        XCTAssertNotNil(s.endedAt)
        XCTAssertNil(s.winner)
        XCTAssertEqual(Set(PlazaFlag.ending(of: s)?.winners ?? []), ["a", "b"])
        XCTAssertEqual(PlazaFlag.ending(of: s)?.winners.count, 2)
    }

    /// Review Focus 1.
    func testALeaverIsNeverInTheResultAndTheOneWhoStaysWins() throws {
        var room = Room(["a", "b"])
        room.start()
        room.run(for: 0.5)
        room.report("a", passed: 2)
        room.report("b", passed: 2)
        room.run(for: 1)
        XCTAssertNil(room.dealt?.endedAt, "both are still in round 2")
        room.leave("b")
        let t0 = room.base
        room.run(to: t0 + 2.9)
        XCTAssertNil(room.dealt?.endedAt, "not yet: it takes the grace")
        room.run(to: t0 + 3.5)
        let s = try XCTUnwrap(room.dealt)
        XCTAssertNotNil(s.endedAt)
        XCTAssertEqual(s.winner, "a")
        XCTAssertEqual(result(s, "b")?.left, true)
        XCTAssertEqual(result(s, "a")?.left, false)
        XCTAssertEqual(room.totalWrites, 1)
        XCTAssertEqual(room["a"].flagLeft, ["b"])
    }

    func testAThirdPlayerLeavingLetsTheGameGoOn() throws {
        var room = Room(["a", "b", "c"])
        room.start()
        room.run(for: 0.5)
        room.report("a", passed: 2)
        room.report("b", passed: 2)
        room.report("c", passed: 2)
        room.run(for: 1)
        room.leave("c")
        room.run(for: 6)
        XCTAssertNil(room.dealt?.endedAt, "two stay, and both are still in")
        XCTAssertEqual(room["a"].flagLeft, ["c"])
    }

    /// R2.
    func testAFallThenTheOtherLeavingIsAForfeit() throws {
        var room = Room(["a", "b"])
        room.start()
        room.run(for: 0.5)
        room.report("a", passed: 2)
        room.report("b", passed: 2, out: true)
        room.run(for: 1)
        XCTAssertNil(room.dealt?.endedAt, "a has not settled round 2")
        room.leave("a")
        room.run(for: 6)
        let s = try XCTUnwrap(room["b"].state)
        XCTAssertNotNil(s.endedAt)
        XCTAssertEqual(s.winner, "b")
        XCTAssertEqual(result(s, "a")?.left, true)
    }

    /// Review Focus 3.
    func testTheHostLeavingHandsTheEndToTheNextDealer() throws {
        var room = Room(["a", "b", "c"])
        room.start()
        room.run(for: 0.5)
        room.report("a", passed: 3)
        room.report("b", passed: 3)
        room.report("c", passed: 3, out: true)
        room.run(for: 1)
        XCTAssertNil(room.dealt?.endedAt)
        room.gone = ["a"]
        let t0 = room.base
        room.run(to: t0 + 2.5)
        XCTAssertEqual(room["b"].flagDealer, "a", "the host holds for the grace")
        room.report("b", passed: 4)
        room.run(to: t0 + 5)
        XCTAssertEqual(room["b"].flagDealer, "b")
        XCTAssertEqual(room["b"].flagLeft, ["a"])
        let s = try XCTUnwrap(room["b"].state)
        XCTAssertNotNil(s.endedAt)
        XCTAssertEqual(s.winner, "b")
        XCTAssertEqual(room.wrote["b"], 1, "written by b")
        XCTAssertEqual(room.wrote["c"] ?? 0, 0)
        XCTAssertEqual(room.totalWrites, 1)
        XCTAssertEqual(room["c"].state, s)
    }

    func testTheSameGameEndsTheSameWithLagAndClocksFortyFiveSecondsApart() throws {
        func play(skew: [String: Double], lag: Double) -> (PlazaGameState, [PlazaFlagStanding])? {
            var room = Room(["a", "b", "c"], skew: skew)
            room.start(host: "c")
            room.lag = ["a": lag, "b": lag, "c": lag]   // after the lock: the invitation has to be heard to be answered
            room.run(for: 2)
            room.report("a", passed: 3)
            room.report("b", passed: 2, out: true)
            room.report("c", passed: 1, out: true)
            room.run(for: 4)
            guard let s = room.dealt, s.endedAt != nil, let r = results(s) else { return nil }
            XCTAssertEqual(Set(room.live.map { room[$0].state?.flags }).count, 1, "every Mac holds the same results")
            XCTAssertEqual(room.totalWrites, 1)
            return (s, r)
        }
        let plain = try XCTUnwrap(play(skew: [:], lag: 0))
        // The dealer c is in the middle; a at +45 would miss the recruiting window itself, and a and b may not be 90 s apart (clockSlack).
        let skewed = try XCTUnwrap(play(skew: ["a": 44, "b": -45], lag: 0.7))
        XCTAssertEqual(plain.1, skewed.1)
        XCTAssertEqual(plain.0.winner, skewed.0.winner)
        XCTAssertEqual(skewed.0.winner, "a")
    }

    func testACutOffDealerWritesNothingAndStepsOut() {
        var room = Room(["a", "b", "c"])
        let lock = room.start()
        room.run(to: lock + 3.1)
        let before = room["a"].state
        room.cutOff = ["a"]
        room.run(for: 12)
        XCTAssertEqual(room["a"].state, before, "it changed nothing while cut off")
        XCTAssertEqual(room.wrote["a"] ?? 0, 0)
        XCTAssertNil(room["a"].joined)
        XCTAssertEqual(room["a"].lostConnection, before?.id)
        XCTAssertNil(room["a"].flagDealer)
    }

    func testOnlyAMacThatSawTheInvitationCanWatch() throws {
        var room = Room(["a", "b", "c", "d"])
        room.notJoining = ["c", "d"]
        room.closed = ["d"]
        let lock = room.start()
        room.run(to: lock + 1)
        room.closed = []   // d opens its plaza after the lock
        room.run(to: lock + 2)
        XCTAssertNotNil(room["d"].state?.startsAt)
        XCTAssertNotNil(room["d"].flagLockSeen)
        XCTAssertFalse(room["d"].flagWatchable, "d never saw the invitation")
        XCTAssertTrue(room["c"].flagWatchable, "c saw it recruit")
        XCTAssertNotNil(room["c"].flagLockSeen)
        room.run(to: lock + 4)
        room["c"].returned(now: room.now("c"))   // its plaza was closed and opens again
        room.run(for: 1)
        XCTAssertNotNil(room["c"].state?.startsAt, "c took the game again from the plaza")
        XCTAssertFalse(room["c"].flagWatchable, "a clock started at the reopening cannot watch")
    }

    func testMyReportIsKeptOnlyForThisGameWhilePlaying() throws {
        var room = Room(["a", "b", "c"])
        room.notJoining = ["c"]
        let lock = room.start()
        let id = try XCTUnwrap(room.dealt?.id)
        room.run(to: lock + 1)
        func report(_ game: String, passed: Int = 1) -> PlazaFlagReport { PlazaFlagReport(game: game, passed: passed, out: nil, presses: 0, side: nil) }
        room["b"].setFlagReport(report("another game"))
        XCTAssertNil(room["b"].flagReport, "another game")
        room["b"].setFlagReport(report(id))
        XCTAssertEqual(room["b"].flagReport, report(id))
        room["b"].setFlagReport(report("another game"))
        XCTAssertNil(room["b"].flagReport, "another game clears it")
        room["c"].setFlagReport(report(id))
        XCTAssertNil(room["c"].flagReport, "a watcher keeps no report")
        room["b"].setFlagReport(report(id))
        room.report("a", passed: 2, out: true)
        room.report("b", passed: 3)
        room.run(for: 3)
        XCTAssertNotNil(room["b"].state?.endedAt)
        XCTAssertNil(room["b"].flagReport, "after the end")
        room["b"].setFlagReport(report(id))
        XCTAssertNil(room["b"].flagReport, "the game is over")
    }

    func testWhenAllPlayersLeaveAWatcherDropsTheGame() {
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
        room.run(for: 10.0)
        XCTAssertNil(room["d"].state, "the frozen copies do not bring it back")
    }

    func testTheLongestGameEndsInsideTheGameLife() {
        XCTAssertLessThan(PlazaGame.recruitSeconds + PlazaGame.hostGrace + PlazaGame.countdownSeconds
                          + Double(PlazaFlagRounds.make(seed: 1).last!.deadline) / 1000 + 2 * PlazaBomb.absenceGrace + 2 * 45, PlazaGame.maxLife)
    }
}
