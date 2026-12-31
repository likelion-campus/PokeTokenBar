import XCTest
@testable import PokeTokenBar

final class PlazaPaintGameTests: XCTestCase {
    private let opens = 1_800_000_000.0

    private func started(players: Int) -> PlazaGameState {
        var state = PlazaGameState(id: "a@1", kind: PlazaGameKind.paint.rawValue, host: "p0", opensAt: opens)
        state.startsAt = opens + 30
        state.players = (0..<players).map { "p\($0)" }
        state.paint = PlazaPaintState()
        return state
    }

    func testBoundsOfThePayload() {
        let all = PlazaPaint.paintableCount
        XCTAssertEqual(PlazaPaint.accepted(PlazaPaintState(), players: 2), PlazaPaintState())
        let honest = PlazaPaintState(counts: [3, 4], left: [1])
        XCTAssertEqual(PlazaPaint.accepted(honest, players: 2), honest)
        XCTAssertNil(PlazaPaint.accepted(PlazaPaintState(counts: [1, 2, 3]), players: 2), "three counts for two players")
        XCTAssertNil(PlazaPaint.accepted(PlazaPaintState(counts: [all + 1, 0]), players: 2), "a count above the paintable cells")
        XCTAssertNil(PlazaPaint.accepted(PlazaPaintState(counts: [-1, 0]), players: 2), "a negative count")
        XCTAssertNil(PlazaPaint.accepted(PlazaPaintState(counts: [all - 1, 2]), players: 2), "counts summing above the paintable cells")
        XCTAssertNotNil(PlazaPaint.accepted(PlazaPaintState(counts: [all - 1, 1]), players: 2), "counts summing to exactly all of them")
        XCTAssertNil(PlazaPaint.accepted(PlazaPaintState(counts: [3, 4], left: [1, 0]), players: 2), "leavers not ascending")
        XCTAssertNil(PlazaPaint.accepted(PlazaPaintState(counts: [3, 4], left: [0, 0]), players: 2), "a seat twice")
        XCTAssertNil(PlazaPaint.accepted(PlazaPaintState(counts: [3, 4], left: [2]), players: 2), "a seat beyond the players")
        XCTAssertNil(PlazaPaint.accepted(PlazaPaintState(counts: [], left: [0]), players: 2), "leavers without counts")
        XCTAssertNil(PlazaPaint.accepted(PlazaPaintState(), players: 1), "one player")
        XCTAssertNil(PlazaPaint.accepted(PlazaPaintState(), players: PlazaPaint.maxPlayers + 1), "over the cap")
    }

    func testACopyWithoutThePayloadLoses() {
        XCTAssertEqual(PlazaPaint.keys(nil), [-1])
        XCTAssertEqual(PlazaPaint.keys(PlazaPaintState()), [0])
        XCTAssertEqual(PlazaPaint.keys(PlazaPaintState(counts: [1, 2])), [2.0])
        XCTAssertEqual(PlazaPaint.tie(nil), "")
        XCTAssertNotEqual(PlazaPaint.tie(PlazaPaintState(counts: [1, 2])), PlazaPaint.tie(PlazaPaintState(counts: [2, 1])))
    }

    func testTheEndNamesASoloWinnerOnly() {
        let three = started(players: 3)
        let one = PlazaPaint.ended(three, counts: [4, 9, 2], left: [], at: opens + 125)
        XCTAssertEqual(one.winner, three.players[1])
        XCTAssertEqual(one.endedAt, opens + 125)
        XCTAssertEqual(one.paint, PlazaPaintState(counts: [4, 9, 2], left: []))
        XCTAssertNil(PlazaPaint.ended(three, counts: [9, 9, 2], left: [], at: opens + 125).winner, "a shared top")
        let four = started(players: 4)
        let team = PlazaPaint.ended(four, counts: [9, 9, 1, 1], left: [], at: opens + 125)
        XCTAssertNil(team.winner, "a team game names no single winner")
        XCTAssertEqual(PlazaPaint.result(of: team)?.winners, [0, 1])
    }

    func testTheResultReadsTheLeaversFromThePayload() {
        let three = started(players: 3)
        XCTAssertNil(PlazaPaint.result(of: three), "nothing until the counts are in")
        let ended = PlazaPaint.ended(three, counts: [4, 9, 2], left: [1], at: opens + 125)
        XCTAssertEqual(ended.paint?.left, [1])
        XCTAssertEqual(PlazaPaint.result(of: ended)?.winners, [0], "the top seat left, so the next one wins")
        XCTAssertEqual(ended.winner, three.players[0])
        XCTAssertNotNil(PlazaGame.accepted(ended, now: Date(timeIntervalSince1970: opens + 126)))
    }
}
