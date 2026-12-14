import XCTest
@testable import PokeTokenBar

final class PlazaFlagEndTests: XCTestCase {
    private func s(_ passed: Int, _ out: Bool) -> PlazaFlagStanding { PlazaFlagStanding(passed: passed, out: out) }
    private func end(_ k: Int, _ outcome: PlazaFlagEnd.Outcome) -> PlazaFlagEnd.Ending { PlazaFlagEnd.Ending(round: k, outcome: outcome) }

    func testTheLastOneStandingWins() {
        XCTAssertEqual(PlazaFlagEnd.ending(ids: ["a", "b", "c"], standings: [s(1, true), s(3, false), s(2, true)], lastRound: 19),
                       end(2, .winners(["b"])))
    }

    func testTheEndWaitsForEveryResultOfTheRound() {
        XCTAssertNil(PlazaFlagEnd.ending(ids: ["a", "b"], standings: [s(1, true), s(1, false)], lastRound: 19))
        XCTAssertEqual(PlazaFlagEnd.ending(ids: ["a", "b"], standings: [s(1, true), s(2, false)], lastRound: 19), end(1, .winners(["b"])))
        XCTAssertEqual(PlazaFlagEnd.ending(ids: ["a", "b"], standings: [s(1, true), s(1, true)], lastRound: 19), end(1, .draw(["a", "b"])))
    }

    func testFallingTogetherIsADraw() {
        XCTAssertEqual(PlazaFlagEnd.ending(ids: ["a", "b", "c"], standings: [s(2, true), s(2, true), s(1, true)], lastRound: 19),
                       end(2, .draw(["a", "b"])))
    }

    func testPassingTheLastRoundCrownsEveryoneLeft() {
        XCTAssertEqual(PlazaFlagEnd.ending(ids: ["a", "b", "c"], standings: [s(20, false), s(8, true), s(20, false)], lastRound: 19),
                       end(19, .winners(["a", "c"])))
    }

    func testTwoOrMoreLeftGoOn() {
        XCTAssertNil(PlazaFlagEnd.ending(ids: ["a", "b"], standings: [s(5, false), s(5, false)], lastRound: 19))
    }

    func testLeavingCountsAsAFall() {
        XCTAssertEqual(PlazaFlagEnd.ending(ids: ["a", "b"], standings: [s(5, false), s(4, true)], lastRound: 19), end(4, .winners(["a"])))
        XCTAssertNil(PlazaFlagEnd.ending(ids: ["a", "b"], standings: [s(4, false), s(4, true)], lastRound: 19))
    }

    func testFallingTogetherInTheLastRoundIsADraw() {
        XCTAssertEqual(PlazaFlagEnd.ending(ids: ["a", "b"], standings: [s(19, true), s(19, true)], lastRound: 19),
                       end(19, .draw(["a", "b"])))
    }
}
