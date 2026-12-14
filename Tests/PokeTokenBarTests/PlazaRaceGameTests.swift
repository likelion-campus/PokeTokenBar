import XCTest
@testable import PokeTokenBar

final class PlazaRaceGameTests: XCTestCase {
    private func f(_ ms: Int) -> PlazaRaceMark? { PlazaRaceMark(ms: ms, row: 7) }
    private func r(_ row: Int) -> PlazaRaceMark? { PlazaRaceMark(ms: nil, row: row) }
    private let now = Date(timeIntervalSince1970: 1_800_000_031)

    private func state(players: Int, marks: [[PlazaRaceMark?]] = [], left: [Int] = [], step: Int? = nil) -> PlazaGameState {
        var s = PlazaGameState(id: "a@1", kind: "race2", host: "p0", opensAt: 1_800_000_000)
        s.startsAt = 1_800_000_030
        s.players = (0..<players).map { "p\($0)" }
        s.race = PlazaRaceState(marks: marks, left: left, step: step ?? marks.count)
        return s
    }

    /// Scores `rounds` in order through `scored`, everyone playing.
    private func play(_ s: PlazaGameState, _ rounds: [[PlazaRaceMark?]], playing: Set<Int>? = nil) -> PlazaGameState {
        var s = s
        let all = playing ?? Set(s.players.indices)
        for (i, marks) in rounds.enumerated() { s = PlazaRace.scored(s, marks: marks, playing: all, at: 1_800_000_100 + Double(i))! }
        return s
    }

    func testRanksPutFinishersByTimeThenTheRestByRowAndShareTies() {
        let marks = [f(31200), r(40), f(29000), r(40), nil]
        XCTAssertEqual(PlazaRace.ranks(marks), [2, 3, 1, 3, nil])
        XCTAssertEqual(PlazaRace.points(marks), [3, 2, 4, 2, nil])
    }

    func testTheThirdRoundCountsDouble() {
        let a = f(1000), b = f(2000)
        let s = play(state(players: 2), [[a, b], [b, a], [a, b]])
        let st = PlazaRace.standings(s)
        XCTAssertEqual(st.map(\.id), ["p0", "p1"])
        XCTAssertEqual(st.map(\.total), [7, 5])
        XCTAssertEqual(st[0].points, [2, 1, 2])
        XCTAssertEqual(s.winner, "p0")
    }

    func testALevelTotalGoesToTheBetterLastRoundThenIsShared() {
        // Three seats all total 8: p0 1+1+2*3, p1 2+2+2*2, p2 3+3+2*1. Round 3 alone tells them apart.
        let early: [PlazaRaceMark?] = [f(3000), f(2000), f(1000)]
        let s = play(state(players: 3), [early, early, [f(1000), f(2000), f(3000)]])
        let st = PlazaRace.standings(s)
        XCTAssertEqual(st.map(\.total), [8, 8, 8])
        XCTAssertEqual(st.map(\.id), ["p0", "p1", "p2"])
        XCTAssertEqual(st.map(\.rank), [1, 2, 3])
        XCTAssertEqual(s.winner, "p0")
        // Level and the same round 3: both share rank 1 and nobody wins.
        let level = play(state(players: 2), [[f(1000), f(2000)], [f(2000), f(1000)], [r(30), r(30)]])
        let both = PlazaRace.standings(level)
        XCTAssertEqual(both.map(\.total), [7, 7])
        XCTAssertEqual(both.map(\.rank), [1, 1])
        XCTAssertNil(level.winner)
    }

    func testLeaversAreUnrankedAndLast() {
        let all: [PlazaRaceMark?] = [f(1000), f(2000), f(3000)]
        let s = play(state(players: 3), [all, all, all], playing: [1, 2])
        let st = PlazaRace.standings(s)
        XCTAssertEqual(st.map(\.id), ["p1", "p2", "p0"], "p0 has the most points and still goes last")
        XCTAssertEqual(st.map(\.rank), [1, 2, nil])
        XCTAssertEqual(st.map(\.left), [false, false, true])
        XCTAssertEqual(s.race?.left, [0])
        XCTAssertEqual(s.winner, "p1")
    }

    func testAnEarlyEndScoresOnlyFinishedRoundsWithoutTheDouble() {
        var s = play(state(players: 2), [[f(1000), f(2000)], [f(2000), f(1000)]])
        XCTAssertNil(s.endedAt)
        s = PlazaRace.ended(s, playing: [0, 1], at: 1_800_000_200)
        let st = PlazaRace.standings(s)
        XCTAssertEqual(st.map(\.total), [3, 3], "2+1 and 1+2, no factor")
        XCTAssertEqual(s.winner, "p1", "level, so the better last scored round decides")
        XCTAssertEqual(s.endedAt, 1_800_000_200)
    }

    func testStartTilesSpreadAcrossTheLine() {
        XCTAssertEqual((0..<8).map { PlazaRace.startTile(seat: $0, of: 8, row: 93).x }, [0, 2, 4, 6, 7, 9, 11, 13])
        XCTAssertEqual((0..<2).map { PlazaRace.startTile(seat: $0, of: 2, row: 93).x }, [3, 10])
        XCTAssertEqual(PlazaRace.startTile(seat: 0, of: 1, row: 93), TilePoint(x: 7, y: 93))
    }

    func testScoredAppendsARoundAndTheThirdEndsTheGame() {
        let t = 1_800_000_040.0
        let marks: [PlazaRaceMark?] = [f(1000), f(2000)]
        let one = PlazaRace.scored(state(players: 2), marks: marks, playing: [0, 1], at: t)!
        XCTAssertEqual(one.race?.marks.count, 1)
        XCTAssertEqual(one.race?.step, 1)
        XCTAssertNil(one.endedAt)
        let two = PlazaRace.scored(one, marks: marks, playing: [0, 1], at: t)!
        let three = PlazaRace.scored(two, marks: marks, playing: [0, 1], at: t)!
        XCTAssertEqual(three.endedAt, t)
        XCTAssertEqual(three.winner, "p0")
        XCTAssertEqual(three.race?.step, 3, "one write, one step")
        XCTAssertNotNil(PlazaGame.accepted(three, now: now))
        XCTAssertNil(PlazaRace.scored(three, marks: marks, playing: [0, 1], at: t), "nothing scores after the end")
    }

    func testEveryRaceFieldOutOfRangeDropsTheWholeState() {
        let row: [PlazaRaceMark?] = [f(1000), r(10)]
        XCTAssertNotNil(PlazaRace.accepted(PlazaRaceState(marks: [row], left: [1], step: 5), players: 2))
        let honest = PlazaRaceState(marks: Array(repeating: Array(repeating: f(1000), count: 8), count: 3), left: [0, 3, 7], step: 4)
        XCTAssertNotNil(PlazaRace.accepted(honest, players: 8))
        XCTAssertNil(PlazaRace.accepted(PlazaRaceState(), players: 0))
        XCTAssertNil(PlazaRace.accepted(PlazaRaceState(), players: 9))
        XCTAssertNotNil(PlazaRace.accepted(PlazaRaceState(), players: 1))
        XCTAssertNil(PlazaRace.accepted(PlazaRaceState(marks: [row, row, row, row], step: 4), players: 2), "a round 5 would follow")
        XCTAssertNil(PlazaRace.accepted(PlazaRaceState(marks: [[f(1)]], step: 1), players: 2), "a row of the wrong length")
        XCTAssertNil(PlazaRace.accepted(PlazaRaceState(marks: [[f(1), f(2), f(3)]], step: 1), players: 2))
        for ms in [-1, 120_001] { XCTAssertNil(PlazaRace.accepted(PlazaRaceState(marks: [[f(ms), nil]], step: 1), players: 2), "ms \(ms)") }
        for rw in [-1, 94] { XCTAssertNil(PlazaRace.accepted(PlazaRaceState(marks: [[r(rw), nil]], step: 1), players: 2), "row \(rw)") }
        for left in [[1, 0], [1, 1], [2], [-1]] { XCTAssertNil(PlazaRace.accepted(PlazaRaceState(left: left, step: 1), players: 2), "left \(left)") }
        XCTAssertNil(PlazaRace.accepted(PlazaRaceState(marks: [row, row], step: 1), players: 2), "step below the marks")
        XCTAssertNil(PlazaRace.accepted(PlazaRaceState(step: 1_001), players: 2))
        XCTAssertNotNil(PlazaRace.accepted(PlazaRaceState(step: 1_000), players: 2))
    }

    func testARunOutOfBoundsIsDropped() {
        func run(game: String = "a@1", round: Int = 1, x: Int = 5, y: Int = 50, finishMs: Int? = nil) -> PlazaRaceRun? {
            PlazaRaceRun(game: game, round: round, tile: TilePoint(x: x, y: y), facing: .up, finishMs: finishMs)
        }
        XCTAssertNotNil(PlazaRaceRun.accepted(run()))
        XCTAssertNil(PlazaRaceRun.accepted(nil))
        XCTAssertNil(PlazaRaceRun.accepted(run(game: "")))
        XCTAssertNil(PlazaRaceRun.accepted(run(game: String(repeating: "g", count: TeamWire.maxFieldBytes + 1))))
        XCTAssertNotNil(PlazaRaceRun.accepted(run(game: String(repeating: "g", count: TeamWire.maxFieldBytes))))
        for round in [-1, 0, 4, Int.min] { XCTAssertNil(PlazaRaceRun.accepted(run(round: round)), "round \(round)") }
        for x in [-1, 14] { XCTAssertNil(PlazaRaceRun.accepted(run(x: x)), "x \(x)") }
        for y in [-1, 94] { XCTAssertNil(PlazaRaceRun.accepted(run(y: y)), "y \(y)") }
        for ms in [-1, 120_001] { XCTAssertNil(PlazaRaceRun.accepted(run(finishMs: ms)), "finishMs \(ms)") }
        XCTAssertNotNil(PlazaRaceRun.accepted(run(x: 13, y: 93, finishMs: 120_000)))
    }

    func testARunRoundTripsWithItsFlagsLeftOutWhenFalse() throws {
        let plain = PlazaRaceRun(game: "a@1", round: 2, tile: TilePoint(x: 3, y: 4), facing: .left)
        let text = String(data: try JSONEncoder().encode(plain), encoding: .utf8)!
        for key in ["stunned", "protected", "away", "finishMs"] { XCTAssertFalse(text.contains(key), key) }
        var away = plain
        away.away = true
        let back = try JSONDecoder().decode(PlazaRaceRun.self, from: JSONEncoder().encode(away))
        XCTAssertEqual(back, away)
        XCTAssertNotNil(PlazaRaceRun.accepted(back))
    }

    func testAShieldedRunRoundTripsAndAnOlderRunHasNone() throws {
        let plain = PlazaRaceRun(game: "a@1", round: 2, tile: TilePoint(x: 3, y: 4), facing: .left)
        XCTAssertNil(plain.shielded)
        XCTAssertFalse(String(data: try JSONEncoder().encode(plain), encoding: .utf8)!.contains("shielded"))
        var shield = plain
        shield.shielded = true
        let data = try JSONEncoder().encode(shield)
        XCTAssertTrue(String(data: data, encoding: .utf8)!.contains("shielded"))
        XCTAssertEqual(try JSONDecoder().decode(PlazaRaceRun.self, from: data), shield)
        let old = #"{"game":"a@1","round":2,"tile":{"x":3,"y":4},"facing":"left"}"#
        XCTAssertNil(try JSONDecoder().decode(PlazaRaceRun.self, from: Data(old.utf8)).shielded)
    }

    // MARK: - Older versions (v2.5.651 opens the race as kind "race"; this version's is "race2", rework spec §8)

    private func raceInvitation(rawKind: String? = nil) -> (guest: PlazaGameEngine, now: Date) {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var host = PlazaGameEngine(me: "a"), guest = PlazaGameEngine(me: "b")
        XCTAssertTrue(host.open(.race, now: now))
        var sent = host.state
        if let rawKind { sent?.kind = rawKind }
        guest.learn(sent, from: "a", now: now)
        return (guest, now)
    }

    func testThisVersionOpensTheRaceAsRace2WithItsPayloadUnderRace2() throws {
        XCTAssertEqual(PlazaGameKind.race.rawValue, "race2")
        XCTAssertNil(PlazaGameKind(rawValue: PlazaGameKind.legacyRace), "the older kind is not one this version plays")
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(state(players: 3))) as? [String: Any]
        XCTAssertEqual(json?["kind"] as? String, "race2")
        XCTAssertNotNil(json?["race2"], "the payload is under the new key")
        XCTAssertNil(json?["race"], "nothing under the key v2.5.651 reads")
    }

    func testAnOlderRaceInvitationIsNeverJoinable() {
        var (guest, now) = raceInvitation(rawKind: PlazaGameKind.legacyRace)
        XCTAssertNotNil(guest.state, "test precondition: the invitation arrived")
        XCTAssertNil(guest.joinableKind(PlazaGameKind.legacyRace))
        guest.answer(join: true, now: now)
        XCTAssertNil(guest.joined, "a yes is refused")
        let l = L(.ko)
        let view = PlazaGameView.make(engine: guest, now: now, joinedCount: 1, canPlay: true, flash: nil, name: { $0 })
        XCTAssertEqual(view.card?.lines, [l.plazaGameHostOutdatedNote])
        XCTAssertEqual(l.plazaGameName(ofKind: "race"), l.plazaRaceGameName)
        XCTAssertEqual(l.plazaGameName(ofKind: PlazaGameKind.race.rawValue), l.plazaRaceGameName)
    }

    func testAnOlderRacePayloadIsKeptAndPassedOnWhole() throws {
        // What v2.5.651 sends: kind "race", the payload under "race", at its own bounds (row 93, a finish at 120 s).
        let payload = PlazaRaceState(marks: [[PlazaRaceMark(ms: 120_000, row: 93), nil, PlazaRaceMark(ms: nil, row: 40)]], left: [1], step: 5)
        let old: [String: Any] = ["id": "g", "kind": "race", "host": "p0", "opensAt": 1_800_000_000.0, "startsAt": 1_800_000_030.0,
                                  "players": ["p0", "p1", "p2"], "seed": 7,
                                  "race": try JSONSerialization.jsonObject(with: JSONEncoder().encode(payload))]
        let received = try JSONDecoder().decode(PlazaGameState.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertNil(received.race, "never this version's race")
        XCTAssertEqual(received.legacyRace, payload)
        let kept = try XCTUnwrap(PlazaGame.accepted(received, now: now))
        XCTAssertEqual(kept.legacyRace, payload)
        let sent = try JSONSerialization.jsonObject(with: JSONEncoder().encode(kept)) as? [String: Any]
        XCTAssertEqual(sent?["kind"] as? String, "race")
        XCTAssertNil(sent?["race2"])
        XCTAssertEqual(try JSONDecoder().decode(PlazaRaceState.self, from: JSONSerialization.data(withJSONObject: try XCTUnwrap(sent?["race"]))), payload)
        var engine = PlazaGameEngine(me: "bystander")
        XCTAssertTrue(engine.learn(received, from: "p0", now: now))
        XCTAssertEqual(engine.state?.legacyRace, payload)
        XCTAssertFalse(engine.isPlayer)
        var later = kept, stripped = kept
        later.legacyRace?.step = 6
        stripped.legacyRace = nil
        XCTAssertTrue(PlazaGame.precedes(kept, later))
        XCTAssertFalse(PlazaGame.precedes(later, kept))
        XCTAssertTrue(PlazaGame.precedes(stripped, kept))
        // The older bounds hold, and the payload belongs to the older kind only.
        var broken = received
        broken.legacyRace?.marks = [[PlazaRaceMark(ms: nil, row: 94), nil, nil]]
        XCTAssertNil(PlazaGame.accepted(broken, now: now))
        var misplaced = state(players: 3)
        misplaced.legacyRace = PlazaRaceState(marks: [], left: [], step: 0)
        XCTAssertNil(PlazaGame.accepted(misplaced, now: now), "this version's kind never carries the older payload")
        var recruiting = PlazaGameState(id: "g", kind: PlazaGameKind.legacyRace, host: "p0", opensAt: 1_800_000_000)
        XCTAssertNotNil(PlazaGame.accepted(recruiting, now: now))
        recruiting.legacyRace = PlazaRaceState(marks: [], left: [], step: 0)
        XCTAssertNil(PlazaGame.accepted(recruiting, now: now), "a recruiting game has no payload")
    }
}
