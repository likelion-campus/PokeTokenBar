import XCTest
@testable import PokeTokenBar

final class PlazaFlagJudgeTests: XCTestCase {
    private typealias Event = PlazaFlagRun.Event
    /// Input 1800..<5800, next 6800.
    private let r0 = PlazaFlagRound(flags: [.blue, .white, .blue], showAt: 0, step: 600)
    /// Input 9080..<14080.
    private let r1 = PlazaFlagRound(flags: [.white, .white, .blue, .white], showAt: 6800, step: 570)
    private var rounds: [PlazaFlagRound] { [r0, r1] }
    private func s(_ passed: Int, _ out: Bool) -> PlazaFlagStanding { PlazaFlagStanding(passed: passed, out: out) }
    private func ev(_ r: Int, _ v: PlazaFlagRun.Verdict, _ at: Int) -> Event { Event(round: r, verdict: v, at: at) }
    private func fresh() -> PlazaFlagRun { PlazaFlagRun(roundCount: 2) }
    /// Round 0 passed at 2600.
    private func passed0() -> PlazaFlagRun {
        var run = fresh()
        XCTAssertTrue(run.press(.blue, at: 2000, rounds: rounds))
        XCTAssertTrue(run.press(.white, at: 2300, rounds: rounds))
        XCTAssertTrue(run.press(.blue, at: 2600, rounds: rounds))
        return run
    }

    func testPressesFollowTheSequenceAndPassAtTheLast() {
        let run = passed0()
        XCTAssertEqual(run.events(rounds: rounds, at: 2600), [ev(0, .pass, 2600)])
        XCTAssertEqual(run.standing(rounds: rounds, at: 2599), s(0, false))
        XCTAssertEqual(run.standing(rounds: rounds, at: 2600), s(1, false))
    }

    func testAWrongKeyIsOutAtOnce() {
        var run = fresh()
        XCTAssertTrue(run.press(.blue, at: 2000, rounds: rounds))
        XCTAssertTrue(run.press(.blue, at: 2300, rounds: rounds))
        XCTAssertNil(run.out(rounds: rounds, at: 2299))
        XCTAssertEqual(run.out(rounds: rounds, at: 2300), ev(0, .wrong, 2300))
        XCTAssertFalse(run.press(.white, at: 2400, rounds: rounds))
        XCTAssertEqual(run.standing(rounds: rounds, at: 2300), s(0, true))
    }

    func testUnfinishedIsLateAtTheWindowsEnd() {
        var run = fresh()
        XCTAssertTrue(run.press(.blue, at: 2000, rounds: rounds))
        XCTAssertNil(run.out(rounds: rounds, at: 5799))
        XCTAssertEqual(run.out(rounds: rounds, at: 5800), ev(0, .late, 5800))
        XCTAssertNil(fresh().out(rounds: rounds, at: 5799))
        XCTAssertEqual(fresh().out(rounds: rounds, at: 5800), ev(0, .late, 5800))
    }

    func testPressesOutsideTheInputWindowDoNothing() {
        var run = fresh()
        for ms in [-10, 0, 1799, 5800, 6000, 6800] { XCTAssertFalse(run.press(.blue, at: ms, rounds: rounds), "\(ms)") }
        XCTAssertTrue(run.presses.allSatisfy(\.isEmpty))
    }

    func testExtraPressesAfterFinishingDoNothing() {
        var run = passed0()
        XCTAssertFalse(run.press(.white, at: 3000, rounds: rounds))
        XCTAssertEqual(run.presses[0].count, 3)
        XCTAssertNil(run.out(rounds: rounds, at: 5800))
    }

    func testTwoPressesAtTheSameMomentBothCount() {
        var run = fresh()
        XCTAssertTrue(run.press(.blue, at: 2000, rounds: rounds))
        XCTAssertTrue(run.press(.white, at: 2000, rounds: rounds))
        XCTAssertEqual(run.presses[0].count, 2)
    }

    func testNothingCountsOnceOut() {
        var run = fresh()
        XCTAssertTrue(run.press(.white, at: 2300, rounds: rounds))
        XCTAssertFalse(run.press(.white, at: 9100, rounds: rounds))
    }

    func testAFlagFlashesOnEachPress() {
        var run = fresh()
        XCTAssertTrue(run.press(.blue, at: 2000, rounds: rounds))
        XCTAssertNil(run.raised(rounds: rounds, at: 1999))
        XCTAssertEqual(run.raised(rounds: rounds, at: 2000), .blue)
        XCTAssertEqual(run.raised(rounds: rounds, at: 2299), .blue)
        XCTAssertNil(run.raised(rounds: rounds, at: 2300))
        XCTAssertTrue(run.press(.white, at: 2100, rounds: rounds))
        XCTAssertEqual(run.raised(rounds: rounds, at: 2100), .white)
        var wrong = fresh()
        XCTAssertTrue(wrong.press(.blue, at: 2000, rounds: rounds))
        XCTAssertTrue(wrong.press(.blue, at: 2300, rounds: rounds))
        XCTAssertNil(wrong.raised(rounds: rounds, at: 2300))
    }

    func testProgressCountsDuringTheWindow() {
        var run = fresh()
        XCTAssertNil(run.progress(rounds: rounds, at: 1799))
        XCTAssertEqual(run.progress(rounds: rounds, at: 1800), PlazaFlagProgress(done: 0, total: 3))
        XCTAssertTrue(run.press(.blue, at: 2000, rounds: rounds))
        XCTAssertEqual(run.progress(rounds: rounds, at: 2000), PlazaFlagProgress(done: 1, total: 3))
        XCTAssertNil(run.progress(rounds: rounds, at: 5800))
        XCTAssertNil(passed0().progress(rounds: rounds, at: 2600))
        var wrong = fresh()
        XCTAssertTrue(wrong.press(.white, at: 2000, rounds: rounds))
        XCTAssertNil(wrong.progress(rounds: rounds, at: 2000))
    }

    func testVerdictsShowForAWhile() {
        let run = passed0()
        XCTAssertEqual(run.showing(rounds: rounds, at: 2600), .pass)
        XCTAssertEqual(run.showing(rounds: rounds, at: 3399), .pass)
        XCTAssertNil(run.showing(rounds: rounds, at: 3400))
        let late = fresh()
        XCTAssertNil(late.showing(rounds: rounds, at: 5799))
        XCTAssertEqual(late.showing(rounds: rounds, at: 5800), .late)
        XCTAssertEqual(late.showing(rounds: rounds, at: 6599), .late)
        XCTAssertNil(late.showing(rounds: rounds, at: 6600))
    }

    func testTheSecondRoundCounts() {
        var run = passed0()
        for (j, side) in r1.flags.enumerated() { XCTAssertTrue(run.press(side, at: 9100 + j * 100, rounds: rounds)) }
        XCTAssertEqual(run.standing(rounds: rounds, at: 14080), s(2, false))
    }

    func testABotKnownInAdvanceIsJudgedTheSame() {
        let run = PlazaFlagRun(presses: [[PlazaFlagPress(side: .blue, at: 2000), PlazaFlagPress(side: .white, at: 2300)], []])
        XCTAssertEqual(run.progress(rounds: rounds, at: 2100), PlazaFlagProgress(done: 1, total: 3))
        XCTAssertEqual(run.out(rounds: rounds, at: 5800), ev(0, .late, 5800))
    }
}
