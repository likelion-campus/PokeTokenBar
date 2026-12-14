import XCTest
@testable import PokeTokenBar

final class PlazaFlagJudgeTests: XCTestCase {
    private func calls() -> [PlazaFlagCall] {
        [PlazaFlagCall(kind: .plain, answer: .blue, start: 0, answerAt: 0, deadline: 1000, next: 1500),
         PlazaFlagCall(kind: .switchOver, answer: .white, start: 1500, answerAt: 1850, deadline: 2850, next: 3350),
         PlazaFlagCall(kind: .bothThenLower, answer: .blue, start: 3350, answerAt: 3700, deadline: 4700, next: 5200)]
    }
    private func p(_ side: PlazaFlagSide, _ at: Int) -> PlazaFlagPress { PlazaFlagPress(side: side, at: at) }

    func testOnlyTheFirstPressOfACallCounts() {
        let c = calls()
        var run = PlazaFlagRun(calls: 3)
        XCTAssertTrue(run.press(.blue, at: 100, calls: c))
        XCTAssertFalse(run.press(.white, at: 200, calls: c))
        XCTAssertEqual(run.presses[0], p(.blue, 100))
        XCTAssertNil(run.out(calls: c, at: 999))
    }

    func testAPressDuringATrickIsTheAnswer() {
        let c = calls()
        let early = PlazaFlagRun(presses: [p(.blue, 100), p(.blue, 1600), nil])
        XCTAssertNil(early.out(calls: c, at: 1849))
        XCTAssertEqual(early.out(calls: c, at: 1850), PlazaFlagRun.Event(call: 1, verdict: .wrong, at: 1850))
        let right = PlazaFlagRun(presses: [p(.blue, 100), p(.white, 1900), p(.blue, 3400)])
        XCTAssertNil(right.out(calls: c, at: 5200))
    }

    func testAPressInARestOrBeforeTheFirstCallDoesNothing() {
        let c = calls()
        var run = PlazaFlagRun(calls: 3)
        XCTAssertFalse(run.press(.blue, at: -10, calls: c))
        XCTAssertFalse(run.press(.blue, at: 1200, calls: c))
        XCTAssertFalse(run.press(.blue, at: 5200, calls: c))
        XCTAssertTrue(run.presses.allSatisfy { $0 == nil })
    }

    func testNoPressIsLateAtTheDeadline() {
        let run = PlazaFlagRun(calls: 3)
        XCTAssertNil(run.out(calls: calls(), at: 999))
        XCTAssertEqual(run.out(calls: calls(), at: 1000), PlazaFlagRun.Event(call: 0, verdict: .late, at: 1000))
    }

    func testAPressAfterTheDeadlineIsLate() {
        let c = calls()
        var run = PlazaFlagRun(calls: 3)
        XCTAssertFalse(run.press(.blue, at: 1000, calls: c))
        XCTAssertEqual(run.out(calls: c, at: 1000)?.verdict, .late)
    }

    func testAWrongFlagIsOutWhenPressed() {
        let c = calls()
        var run = PlazaFlagRun(calls: 3)
        XCTAssertTrue(run.press(.white, at: 300, calls: c))
        XCTAssertEqual(run.out(calls: c, at: 300), PlazaFlagRun.Event(call: 0, verdict: .wrong, at: 300))
        XCTAssertNil(run.out(calls: c, at: 299))
    }

    func testNothingCountsOnceOut() {
        let c = calls()
        var run = PlazaFlagRun(calls: 3)
        XCTAssertTrue(run.press(.white, at: 300, calls: c))
        XCTAssertFalse(run.press(.white, at: 1900, calls: c))
        XCTAssertNil(run.presses[1])
    }

    func testWhatIsHeldUpAndShown() {
        let c = calls()
        let run = PlazaFlagRun(presses: [p(.blue, 100), nil, nil])
        XCTAssertEqual(run.raised(calls: c, at: 150), .blue)
        XCTAssertNil(run.raised(calls: c, at: 1000))
        XCTAssertEqual(run.showing(calls: c, at: 100), .pass)
        XCTAssertEqual(run.showing(calls: c, at: 899), .pass)
        XCTAssertNil(run.showing(calls: c, at: 900))
        let trick = PlazaFlagRun(presses: [p(.blue, 100), p(.blue, 1600), nil])
        XCTAssertEqual(trick.raised(calls: c, at: 1700), .blue)
        XCTAssertNil(trick.raised(calls: c, at: 1850))
        XCTAssertEqual(trick.showing(calls: c, at: 1850), .wrong)
    }

    func testTheLastOneStandingWins() {
        let ids = ["a", "b", "c"]
        XCTAssertEqual(PlazaFlagEnd.outcome(ids: ids, outCalls: [2, nil, 4], through: 4, lastCall: 60), .winners(["b"]))
        XCTAssertNil(PlazaFlagEnd.outcome(ids: ids, outCalls: [2, nil, 4], through: 3, lastCall: 60))
    }

    func testFallingTogetherIsADraw() {
        XCTAssertEqual(PlazaFlagEnd.outcome(ids: ["a", "b", "c"], outCalls: [5, 5, 3], through: 5, lastCall: 60), .draw(["a", "b"]))
    }

    func testTheLastCallCrownsEveryoneLeft() {
        XCTAssertEqual(PlazaFlagEnd.outcome(ids: ["a", "b", "c"], outCalls: [nil, 7, nil], through: 60, lastCall: 60), .winners(["a", "c"]))
    }

    func testTwoOrMoreLeftBeforeTheLastCallGoOn() {
        XCTAssertNil(PlazaFlagEnd.outcome(ids: ["a", "b"], outCalls: [nil, nil], through: 10, lastCall: 60))
    }

    func testLeavingCountsAsOut() {
        XCTAssertEqual(PlazaFlagEnd.outcome(ids: ["a", "b"], outCalls: [nil, 4], through: 4, lastCall: 60), .winners(["a"]))
    }

    func testWhenTheEndShows() {
        let c = PlazaFlagCalls.make(seed: 1)
        XCTAssertEqual(PlazaFlagEnd.endsAt(3, calls: c), c[3].deadline)
        XCTAssertEqual(PlazaFlagEnd.endsAt(c.count - 1, calls: c), max(c.last!.deadline, 70_000))
    }
}
