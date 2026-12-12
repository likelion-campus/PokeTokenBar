import XCTest
@testable import PokeTokenBar

final class PlazaRaceHazardsTests: XCTestCase {
    private typealias H = PlazaRaceHazards

    private func course(hills: [PlazaRaceCourse.LogHill] = [], cannons: [PlazaRaceCourse.Cannon] = [],
                        gates: [PlazaRaceCourse.Gate] = []) -> PlazaRaceCourse {
        var c = PlazaRaceCourse.bare(floors: [.grass, .dirt, .stone, .brick, .ice])
        c.logHills = hills; c.cannons = cannons; c.gates = gates
        return c
    }
    private func hill(phase: Int = 0, gaps: [Int] = Array(repeating: 3, count: 8)) -> PlazaRaceCourse.LogHill {
        .init(rows: 10..<23, phase: phase, gaps: gaps)
    }

    func testAWaveRollsFromTheTopOfItsSectionToTheBottom() {
        let h = hill()
        XCTAssertEqual(H.logs(h, at: 0).map(\.y), [20.5, 10])         // wave 0 enters; wave -1 is still rolling
        XCTAssertEqual(H.logs(h, at: 2000).map(\.y), [17])
        XCTAssertEqual(H.logs(h, at: 3000).map(\.y), [20.5, 10])       // the next wave has entered
        XCTAssertEqual(H.logs(h, at: 3714).count, 2)                    // y 22.99: still rolling
        XCTAssertEqual(H.logs(h, at: 3715).map(\.y), [10 + 715.0 * 3.5 / 1000])  // the first one has passed 23
        XCTAssertEqual(H.logs(h, at: 3715).count, 1)
    }

    func testTheHillIsAlreadyRollingAtTheStart() {
        XCTAssertEqual(H.logs(hill(phase: 1500), at: 0).map(\.y), [15.25])
    }

    func testEachWaveUsesItsOwnGap() {
        let h = hill(gaps: [0, 3, 6, 9, 0, 3, 6, 9])
        XCTAssertEqual(H.logs(h, at: 3000).map(\.gap), [0, 3])         // the older wave first
        XCTAssertEqual(H.logs(h, at: 3000 * 9).map(\.gap), [0, 3])     // waves 8 and 9 are waves 0 and 1 again
        XCTAssertEqual(H.logs(h, at: -1500).map(\.gap), [9])            // wave -1 is wave 7
    }

    func testALogHitsEveryColumnButTheGap() {
        let c = course(hills: [hill()])
        for x in 0..<PlazaRace.columns {
            let hit = H.hit(c, tile: TilePoint(x: x, y: 10), from: -1, to: 0)
            XCTAssertEqual(hit, (3...7).contains(x) ? nil : .log, "column \(x)")
        }
    }

    func testAWaveHitsExactlyTheColumnsItsLogsCover() {
        for gap in [0, 3, 6, 9] {
            let c = course(hills: [hill(gaps: Array(repeating: gap, count: 8))])
            let covered = Set(PlazaRaceCourse.logColumns(gap: gap).flatMap { $0..<$0 + PlazaRace.logWidth })
            for x in 0..<PlazaRace.columns {
                let hit = H.hit(c, tile: TilePoint(x: x, y: 10), from: -1, to: 0) == .log
                XCTAssertEqual(hit, covered.contains(x), "gap \(gap), column \(x)")
            }
        }
    }

    func testALogAtTheExactEdgeOfARowHitsOnlyFromThatMillisecond() {
        let c = course(hills: [hill()])
        let tile = TilePoint(x: 0, y: 17)                               // the wave reaches row 17 at 7 / 3.5 s = 2000 ms
        XCTAssertEqual(H.hit(c, tile: tile, from: 1999, to: 2000), .log)
        XCTAssertNil(H.hit(c, tile: tile, from: 1998, to: 1999))
    }

    func testASlowFrameLetsNoLogThrough() {
        let c = course(hills: [hill()])
        XCTAssertEqual(H.hit(c, tile: TilePoint(x: 0, y: 14), from: 0, to: 2000), .log)
        XCTAssertNil(H.hit(c, tile: TilePoint(x: 0, y: 14), from: 1500, to: 2000))     // it was past by 1429 ms
        XCTAssertNil(H.hit(c, tile: TilePoint(x: 0, y: 9), from: 0, to: 9000))         // above the hill
        XCTAssertNil(H.hit(c, tile: TilePoint(x: 0, y: 23), from: 0, to: 9000))        // below it
    }

    func testAWaveLeavingTheHillMidIntervalStillHitsItsLastRow() {
        let c = course(hills: [hill()])
        // Row 22 is entered at 3429 ms and left at 3715 ms.
        XCTAssertEqual(H.hit(c, tile: TilePoint(x: 0, y: 22), from: 3500, to: 3800), .log)
        XCTAssertNil(H.hit(c, tile: TilePoint(x: 0, y: 22), from: 3714, to: 3800))
    }

    func testAnIntervalSpanningTwoWavesSeesTheSecond() {
        // Wave 0 left row 10 long ago; wave 1 is on it from 3000 to 3286 ms.
        let c = course(hills: [hill()])
        XCTAssertEqual(H.hit(c, tile: TilePoint(x: 0, y: 10), from: 1000, to: 3100), .log)
        XCTAssertNil(H.hit(c, tile: TilePoint(x: 0, y: 10), from: 1000, to: 2999))
        XCTAssertNil(H.hit(c, tile: TilePoint(x: 0, y: 10), from: 3286, to: 5000))
    }

    func testAnIntervalStartingBeforeZeroCountsOnlyItsPartAfterZero() {
        let c = course(hills: [hill(phase: 1500)])                       // wave -1 is on row 15 from -71 to 214 ms
        XCTAssertEqual(H.hit(c, tile: TilePoint(x: 0, y: 15), from: -5000, to: 10), .log)
        // Wave -1 was on row 12 from -928 to -643 ms: before the start, so it must not count.
        XCTAssertNil(H.hit(c, tile: TilePoint(x: 0, y: 12), from: -5000, to: 10))
    }

    func testNothingMovesBeforeTheStart() {
        let c = course(hills: [hill(phase: 1500)],
                       cannons: [.init(tile: TilePoint(x: 0, y: 30), direction: .right, phase: 0)])
        XCTAssertNil(H.hit(c, tile: TilePoint(x: 0, y: 15), from: -1000, to: -1))
        XCTAssertNil(H.hit(c, tile: TilePoint(x: 1, y: 30), from: -1000, to: -1))
    }

    func testABallCrossesItsRowOnce() {
        let cannon = PlazaRaceCourse.Cannon(tile: TilePoint(x: 0, y: 30), direction: .right, phase: 0)
        XCTAssertEqual(H.ball(cannon, at: 0), 0.5)
        XCTAssertEqual(H.ball(cannon, at: 1000), 8.5)
        XCTAssertNil(H.ball(cannon, at: 1900))
        XCTAssertEqual(H.ball(cannon, at: 2000), 0.5)                    // the next shot
        let c = course(cannons: [cannon])
        XCTAssertEqual(H.hit(c, tile: TilePoint(x: 8, y: 30), from: 900, to: 1000), .ball(.right))
        XCTAssertNil(H.hit(c, tile: TilePoint(x: 8, y: 31), from: 900, to: 1000))
        XCTAssertNil(H.hit(c, tile: TilePoint(x: 8, y: 30), from: 1062, to: 1100))   // it reached column 9 at 1063
        XCTAssertEqual(H.hit(c, tile: TilePoint(x: 13, y: 30), from: 0, to: 1900), .ball(.right))  // a slow frame
        XCTAssertNil(H.hit(c, tile: TilePoint(x: 0, y: 30), from: -5, to: 5000))                   // the cannon's own tile
    }

    func testABallFiredLeftLeavesTheRightEdge() {
        let cannon = PlazaRaceCourse.Cannon(tile: TilePoint(x: 13, y: 30), direction: .left, phase: 500)
        XCTAssertEqual(H.ball(cannon, at: 500), 13.5)
        XCTAssertEqual(H.ball(cannon, at: 1500), 5.5)
        XCTAssertNil(H.ball(cannon, at: 2300))
        let c = course(cannons: [cannon])
        XCTAssertEqual(H.hit(c, tile: TilePoint(x: 5, y: 30), from: 1400, to: 1500), .ball(.left))
        XCTAssertNil(H.hit(c, tile: TilePoint(x: 5, y: 30), from: 1562, to: 1700))
    }

    func testALogBeatsABall() {
        let c = course(hills: [hill()], cannons: [.init(tile: TilePoint(x: 0, y: 10), direction: .right, phase: 0)])
        XCTAssertEqual(H.hit(c, tile: TilePoint(x: 8, y: 10), from: -1, to: 1100), .log)
    }

    func testDoorsFollowTheirCycleAndWarn() {
        let gate = PlazaRaceCourse.Gate(row: 40, phase: 100, openings: [[0], [1], [2], [0, 1], [0, 2], [1, 2], [0], [1]])
        XCTAssertEqual(H.openDoors(gate, at: 2399), [0])
        XCTAssertEqual(H.openDoors(gate, at: 2400), [1])
        XCTAssertEqual(H.openDoors(gate, at: 4899), [1])
        XCTAssertEqual(H.openDoors(gate, at: 4900), [2])
        XCTAssertEqual(H.openDoors(gate, at: 100 + 2500 * 8), [0])        // wraps after eight
        XCTAssertEqual(H.openDoors(gate, at: -2401), [1])                  // before the start: opening -1 is entry 7
        XCTAssertFalse(H.doorsAboutToChange(gate, at: 1899))
        XCTAssertTrue(H.doorsAboutToChange(gate, at: 1900))
        XCTAssertTrue(H.doorsAboutToChange(gate, at: 2399))
        XCTAssertFalse(H.doorsAboutToChange(gate, at: 2400))
    }

    func testOnlyAShutDoorOnTheGatesRowIsClosed() {
        let gate = PlazaRaceCourse.Gate(row: 40, phase: 0, openings: Array(repeating: [1], count: 8))
        let c = course(gates: [gate])
        XCTAssertTrue(H.isClosedDoor(c, TilePoint(x: 2, y: 40), at: 0))                 // door 0 is columns 1...3, shut
        XCTAssertFalse(H.isClosedDoor(c, TilePoint(x: 7, y: 40), at: 0))                // door 1 is open
        XCTAssertTrue(H.isClosedDoor(c, TilePoint(x: 11, y: 40), at: 0))
        XCTAssertFalse(H.isClosedDoor(c, TilePoint(x: 11, y: 41), at: 0))
        XCTAssertFalse(H.isClosedDoor(c, TilePoint(x: 0, y: 40), at: 0))                // a wall, not a door
    }

    // MARK: rolled logs and bombs

    func testARollStartsOnTheRowBehindMeThreeWideInsideTheLane() {
        XCTAssertEqual(H.roll(from: TilePoint(x: 6, y: 40), at: 0), H.Roll(start: 0, row: 41, columns: 5...7))
        XCTAssertEqual(H.roll(from: TilePoint(x: 0, y: 40), at: 0).columns, 0...2)
        XCTAssertEqual(H.roll(from: TilePoint(x: 13, y: 40), at: 0).columns, 11...13)
    }

    func testARollRunsSixTilesASecondForTwelveRows() {
        let r = H.roll(from: TilePoint(x: 6, y: 40), at: 1000)
        XCTAssertEqual(H.rollY(r, at: 1000, rows: 94), 41.0)
        XCTAssertEqual(H.rollY(r, at: 1500, rows: 94), 44.0)
        XCTAssertNotNil(H.rollY(r, at: 2999, rows: 94))
        XCTAssertNil(H.rollY(r, at: 3000, rows: 94))
        XCTAssertNil(H.rollY(r, at: 999, rows: 94))
        let edge = H.roll(from: TilePoint(x: 6, y: 90), at: 1000)
        XCTAssertNotNil(H.rollY(edge, at: 1499, rows: 94))
        XCTAssertNil(H.rollY(edge, at: 1500, rows: 94))
    }

    func testARolledLogHitsATileWhenItCrossesIt() {
        let c = course(), d = H.Drops(rolls: [H.roll(from: TilePoint(x: 6, y: 40), at: 1000)])
        let t = TilePoint(x: 6, y: 45)
        XCTAssertNil(H.hit(c, tile: t, from: 1600, to: 1666, drops: d))
        XCTAssertEqual(H.hit(c, tile: t, from: 1666, to: 1700, drops: d), .log)
        XCTAssertNil(H.hit(c, tile: t, from: 1833, to: 1900, drops: d))
        XCTAssertNil(H.hit(c, tile: TilePoint(x: 9, y: 45), from: 0, to: 5000, drops: d))
        XCTAssertNil(H.hit(c, tile: TilePoint(x: 6, y: 53), from: 0, to: 5000, drops: d))
    }

    func testASlowFrameLetsNoRolledLogThrough() {
        let d = H.Drops(rolls: [H.roll(from: TilePoint(x: 6, y: 40), at: 1000)])
        XCTAssertEqual(H.hit(course(), tile: TilePoint(x: 6, y: 45), from: 0, to: 5000, drops: d), .log)
    }

    func testABombStopsWithinTwoTilesOnlyAtItsExplosion() {
        let c = course(), d = H.Drops(bombs: [H.Bomb(start: 1000, tile: TilePoint(x: 6, y: 30))])
        XCTAssertEqual(H.hit(c, tile: TilePoint(x: 8, y: 32), from: 2990, to: 3000, drops: d), .bomb)
        XCTAssertNil(H.hit(c, tile: TilePoint(x: 9, y: 30), from: 2990, to: 3000, drops: d))
        XCTAssertNil(H.hit(c, tile: TilePoint(x: 6, y: 33), from: 2990, to: 3000, drops: d))
        XCTAssertNil(H.hit(c, tile: TilePoint(x: 8, y: 32), from: 2000, to: 2999, drops: d))
        XCTAssertNil(H.hit(c, tile: TilePoint(x: 8, y: 32), from: 3000, to: 3500, drops: d))
    }
}
