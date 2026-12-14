import XCTest
@testable import PokeTokenBar

final class PlazaFlagGameTests: XCTestCase {
    private let opens = 1_800_000_000.0
    private var now: Date { Date(timeIntervalSince1970: opens + 31) }

    private func s(_ passed: Int, _ out: Bool, left: Bool = false) -> PlazaFlagStanding { PlazaFlagStanding(passed: passed, out: out, left: left) }

    private func started(players: Int = 3) -> PlazaGameState {
        var state = PlazaGameState(id: "a@1", kind: PlazaGameKind.flags.rawValue, host: "p0", opensAt: opens)
        state.startsAt = opens + 30
        state.players = (0..<players).map { "p\($0)" }
        state.flags = PlazaFlagState()
        return state
    }

    private func endedState(players: Int = 3, results: [PlazaFlagStanding]) -> PlazaGameState {
        PlazaFlag.ended(started(players: players), results: results, at: opens + 31)
    }

    func testEveryFlagFieldOutOfRangeDropsTheWholeState() {
        func dropped(_ state: PlazaGameState, _ why: String) { XCTAssertNil(PlazaGame.accepted(state, now: now), why) }
        XCTAssertNotNil(PlazaGame.accepted(started(), now: now), "test precondition: a running state is kept")
        dropped(started(players: 1), "one player")
        dropped(started(players: 9), "nine players")
        dropped(endedState(results: [s(2, true)]), "one result for three players")
        dropped(endedState(results: [s(-1, true), s(2, true), s(2, true)]), "passed below zero")
        dropped(endedState(results: [s(21, false), s(2, true), s(2, true)]), "passed above the last round")
        dropped(endedState(results: [s(20, true), s(2, true), s(2, true)]), "out with the last round passed")
        var unended = started()
        unended.flags = PlazaFlagState(results: [s(2, true), s(3, false), s(2, true)])
        dropped(unended, "results without endedAt")
        let honest = (0..<8).map { s($0, $0 < 7) }
        XCTAssertNotNil(PlazaGame.accepted(endedState(players: 8, results: honest), now: now), "an honest 8-seat ended state")
    }

    func testEndedNamesTheSingleWinnerOrNone() {
        let s3 = started()
        let one = PlazaFlag.ended(s3, results: [s(2, true), s(3, false), s(2, true)], at: opens + 31)
        XCTAssertEqual(one.winner, s3.players[1])
        XCTAssertEqual(one.endedAt, opens + 31)
        XCTAssertEqual(PlazaFlag.ending(of: one), PlazaFlagEnd.Ending(round: 2, outcome: .winners([s3.players[1]])))
        let allFall = PlazaFlag.ended(s3, results: [s(2, true), s(2, true), s(2, true)], at: opens + 31)
        XCTAssertNil(allFall.winner)
        XCTAssertEqual(PlazaFlag.ending(of: allFall), PlazaFlagEnd.Ending(round: 2, outcome: .draw(s3.players)))
        let two = PlazaFlag.ended(s3, results: [s(20, false), s(20, false), s(9, true)], at: opens + 31)
        XCTAssertNil(two.winner)
        XCTAssertEqual(PlazaFlag.ending(of: two)?.winners, [s3.players[0], s3.players[1]])
        XCTAssertNil(PlazaFlag.ending(of: s3), "a running game has no ending")
    }

    func testALeaverKeepsItsStandingInTheEndedState() {
        let state = endedState(results: [s(5, false, left: true), s(2, true), s(3, false)])
        XCTAssertEqual(state.flags?.results[0].left, true)
        XCTAssertNotNil(PlazaGame.accepted(state, now: now))
        XCTAssertEqual(PlazaFlag.ending(of: state)?.winners, ["p2"], "the leaver is left out of the ending")
    }

    func testTheStateRoundTripsUnderItsKey() throws {
        let state = endedState(results: [s(2, true), s(3, false), s(2, true)])
        let data = try JSONEncoder().encode(state)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["kind"] as? String, "flags")
        XCTAssertNotNil(object["flags"])
        XCTAssertEqual(try JSONDecoder().decode(PlazaGameState.self, from: data), state)
    }
}
