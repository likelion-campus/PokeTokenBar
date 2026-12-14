import XCTest
@testable import PokeTokenBar

final class PlazaFlagEndTests: XCTestCase {
    private func s(_ passed: Int, _ out: Bool, left: Bool = false) -> PlazaFlagStanding { PlazaFlagStanding(passed: passed, out: out, left: left) }
    /// Seats with ids a, b, c in order; nil is a seat nothing was heard from.
    private func seats(_ standings: [PlazaFlagStanding?]) -> [PlazaFlagEnd.Seat] {
        standings.enumerated().map { PlazaFlagEnd.Seat(id: ["a", "b", "c"][$0.offset], standing: $0.element) }
    }
    private func ending(_ standings: [PlazaFlagStanding?], last: Int = 19) -> PlazaFlagEnd.Ending? { PlazaFlagEnd.ending(seats(standings), lastRound: last) }
    private func end(_ k: Int, _ outcome: PlazaFlagEnd.Outcome) -> PlazaFlagEnd.Ending { PlazaFlagEnd.Ending(round: k, outcome: outcome) }

    func testTheLastOneStandingWins() {
        XCTAssertEqual(ending([s(1, true), s(3, false), s(2, true)]), end(2, .winners(["b"])))
    }

    func testTheEndWaitsForEveryResultOfTheRound() {
        XCTAssertNil(ending([s(1, true), s(1, false)]))
        XCTAssertEqual(ending([s(1, true), s(2, false)]), end(1, .winners(["b"])))
        XCTAssertEqual(ending([s(1, true), s(1, true)]), end(1, .draw(["a", "b"])))
    }

    func testFallingTogetherIsADraw() {
        XCTAssertEqual(ending([s(2, true), s(2, true), s(1, true)]), end(2, .draw(["a", "b"])))
    }

    func testPassingTheLastRoundCrownsEveryoneLeft() {
        XCTAssertEqual(ending([s(20, false), s(8, true), s(20, false)]), end(19, .winners(["a", "c"])))
    }

    func testTwoOrMoreLeftGoOn() {
        XCTAssertNil(ending([s(5, false), s(5, false)]))
    }

    func testFallingTogetherInTheLastRoundIsADraw() {
        XCTAssertEqual(ending([s(19, true), s(19, true)]), end(19, .draw(["a", "b"])))
    }

    func testASeatNotHeardFromHoldsTheEnd() {
        XCTAssertNil(ending([s(1, true), nil]))
        XCTAssertNil(ending([nil, nil]))
        XCTAssertNil(ending([s(2, false), s(1, true), nil]))
    }

    func testALeaverNeverWinsOrDraws() {
        XCTAssertEqual(ending([s(4, false, left: true), s(4, true), s(4, true)]), end(4, .draw(["b", "c"])))
        XCTAssertEqual(ending([s(5, false, left: true), s(4, true), s(5, false)]), end(4, .winners(["c"])))
        for standings in [[s(4, false, left: true), s(4, true), s(4, true)], [s(5, false, left: true), s(4, true), s(5, false)]] {
            switch ending(standings)?.outcome {
            case .winners(let ids)?, .draw(let ids)?: XCTAssertFalse(ids.contains("a"))
            case nil: XCTFail("an ending")
            }
        }
    }

    func testTheOneWhoStaysWinsAtOnce() {
        XCTAssertEqual(ending([s(2, false, left: true), s(2, false)]), end(2, .winners(["b"])), "b is still answering round 2")
        XCTAssertEqual(ending([s(3, false, left: true), s(3, true)])?.winners, ["b"], "b had fallen; the leave is a forfeit")
        XCTAssertEqual(ending([s(0, false, left: true), nil])?.winners, ["b"])
    }

    func testEveryoneLeavingIsAnEmptyDraw() {
        XCTAssertEqual(ending([s(1, false, left: true), s(2, true, left: true)]), end(0, .draw([])))
    }

    func testAWinnerIsNeverDrawnGrey() {
        let e = end(2, .winners(["a"]))
        XCTAssertFalse(e.isGrey(PlazaFlagEnd.Seat(id: "a", standing: s(3, true))), "late after winning")
        XCTAssertTrue(e.isGrey(PlazaFlagEnd.Seat(id: "b", standing: s(2, true))))
        XCTAssertFalse(e.isGrey(PlazaFlagEnd.Seat(id: "c", standing: s(1, true, left: true))))
    }

    func testAStandingRoundTrips() throws {
        let standing = s(7, true, left: true)
        XCTAssertEqual(try JSONDecoder().decode(PlazaFlagStanding.self, from: JSONEncoder().encode(standing)), standing)
    }
}
