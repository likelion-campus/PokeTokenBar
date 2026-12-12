import XCTest
@testable import PokeTokenBar

final class PlazaRaceFieldTests: XCTestCase {
    private func rival(_ id: String, row: Int, x: Int = 3, stunned: Bool = false, protected: Bool = false, away: Bool = false,
                       finishMs: Int? = nil) -> PlazaRaceField.Rival {
        let t = TilePoint(x: x, y: row)
        return .init(id: id, tile: t, drawn: t, stunned: stunned, protected: protected, away: away, finishMs: finishMs)
    }

    func testRankCountsRunnersStrictlyCloserToTheFinish() {
        let f = PlazaRaceField(rivals: [rival("a", row: 30), rival("b", row: 40), rival("c", row: 50), rival("d", row: 90, finishMs: 5000)])
        XCTAssertEqual(f.ahead(row: 40), 2)
        XCTAssertEqual(f.rank(row: 40), 3)
    }

    func testSpeedIsNormalForTheLeaderAndFifteenPercentForTheLast() {
        let four = PlazaRaceField(rivals: [rival("a", row: 20), rival("b", row: 30), rival("c", row: 50)])
        XCTAssertEqual(four.speedUp(row: 10), 1, accuracy: 1e-9)
        XCTAssertEqual(four.speedUp(row: 25), 1.05, accuracy: 1e-9)
        XCTAssertEqual(four.speedUp(row: 40), 1.10, accuracy: 1e-9)
        XCTAssertEqual(four.speedUp(row: 60), 1.15, accuracy: 1e-9)
        let level = PlazaRaceField(rivals: [rival("a", row: 40), rival("b", row: 40)])
        XCTAssertEqual(level.speedUp(row: 40), 1, accuracy: 1e-9)
        XCTAssertEqual(PlazaRaceField(rivals: []).speedUp(row: 40), 1, accuracy: 1e-9)
        let tied = PlazaRaceField(rivals: [rival("a", row: 20), rival("b", row: 60)])
        XCTAssertEqual(tied.speedUp(row: 60), 1.075, accuracy: 1e-9)
    }

    func testFinishedRunnersDoNotBlockAndAreNotTargets() {
        let f = PlazaRaceField(rivals: [rival("a", row: 5, finishMs: 4000), rival("b", row: 40)])
        XCTAssertEqual(f.blocking, [TilePoint(x: 3, y: 40)])
        XCTAssertEqual(Set(f.targets.keys), ["b"])
    }

    func testAnAwayRunnerDoesNotBlockAndIsNotATarget() {
        let f = PlazaRaceField(rivals: [rival("a", row: 40, away: true), rival("b", row: 41)])
        XCTAssertEqual(f.blocking, [TilePoint(x: 3, y: 41)])
        XCTAssertEqual(Set(f.targets.keys), ["b"])
    }

    func testProtectedRunnersAreNotTargets() {
        let f = PlazaRaceField(rivals: [rival("a", row: 40, protected: true), rival("b", row: 41)])
        XCTAssertEqual(Set(f.targets.keys), ["b"])
        XCTAssertEqual(f.blocking.count, 2)   // protected runners still block
    }

    func testShieldedRivalsAreNotTargets() {
        var shield = rival("a", row: 40)
        shield.shielded = true
        let f = PlazaRaceField(rivals: [shield, rival("b", row: 41)])
        XCTAssertEqual(Set(f.targets.keys), ["b"])
        XCTAssertEqual(f.blocking.count, 2)   // a shield still blocks
        XCTAssertEqual(f.rank(row: 41), 2)    // and still counts in rank
    }

    func testFinishRankCountsKnownFasterTimes() {
        let f = PlazaRaceField(rivals: [rival("a", row: 3, finishMs: 30_000), rival("b", row: 3, finishMs: 50_000), rival("c", row: 40)])
        XCTAssertEqual(f.finishRank(ms: 40_000), 2)
        XCTAssertEqual(f.finishRank(ms: 20_000), 1)
        XCTAssertEqual(f.finishRank(ms: 60_000), 3)
    }

    func testBehindCountsRunningRivalsOnLargerRows() {
        let f = PlazaRaceField(rivals: [rival("a", row: 30), rival("b", row: 40), rival("c", row: 50), rival("d", row: 90, finishMs: 5000),
                                        rival("e", row: 50, away: true)])
        XCTAssertEqual(f.behind(row: 40), 2)   // c and the away runner; the finished d never counts
        XCTAssertEqual(f.behind(row: 90), 0)
        XCTAssertEqual(f.behind(row: 10), 4)
    }
}
