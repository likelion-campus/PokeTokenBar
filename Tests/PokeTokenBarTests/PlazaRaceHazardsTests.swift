import XCTest
@testable import PokeTokenBar

final class PlazaRaceHazardsTests: XCTestCase {
    private typealias H = PlazaRaceHazards

    private func isLog(_ hit: H.Hit?) -> Bool {
        if case .log? = hit { return true }
        return false
    }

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
            XCTAssertEqual(isLog(hit), !(3...7).contains(x), "column \(x)")
        }
    }

    func testAWaveHitsExactlyTheColumnsItsLogsCover() {
        for gap in [0, 3, 6, 9] {
            let c = course(hills: [hill(gaps: Array(repeating: gap, count: 8))])
            let covered = Set(PlazaRaceCourse.logColumns(gap: gap).flatMap { $0..<$0 + PlazaRace.logWidth })
            for x in 0..<PlazaRace.columns {
                let hit = isLog(H.hit(c, tile: TilePoint(x: x, y: 10), from: -1, to: 0))
                XCTAssertEqual(hit, covered.contains(x), "gap \(gap), column \(x)")
            }
        }
    }

    func testALogAtTheExactEdgeOfARowHitsOnlyFromThatMillisecond() {
        let c = course(hills: [hill()])
        let tile = TilePoint(x: 0, y: 17)                               // the wave reaches row 17 at 7 / 3.5 s = 2000 ms
        XCTAssertTrue(isLog(H.hit(c, tile: tile, from: 1999, to: 2000)))
        XCTAssertNil(H.hit(c, tile: tile, from: 1998, to: 1999))
    }

    func testALogHitNamesItsHillAndWaveAndAClearedWaveIsSkipped() {
        let c = course(hills: [hill(), hill(phase: 1500)])
        let tile = TilePoint(x: 0, y: 17)
        XCTAssertEqual(H.hit(c, tile: tile, from: 1999, to: 2000), .log(hill: 0, wave: 0))
        XCTAssertEqual(H.hit(c, tile: tile, from: 3499, to: 3500), .log(hill: 1, wave: 0), "the second hill, entered 1500 ms later")
        XCTAssertEqual(H.hit(c, tile: tile, from: 4999, to: 5000), .log(hill: 0, wave: 1))
        let first = H.LogWave(hill: 0, wave: 0)
        XCTAssertNil(H.hit(c, tile: tile, from: 1999, to: 2000, skipping: [first]), "a cleared wave hits no more")
        XCTAssertEqual(H.hit(c, tile: tile, from: 1999, to: 3500, skipping: [first]), .log(hill: 1, wave: 0), "others still do")
        XCTAssertTrue(H.hasLeft(first, course: c, at: 3715), "wave 0 of a 10..<23 hill has gone by 3715 ms")
        XCTAssertFalse(H.hasLeft(first, course: c, at: 3714))
        XCTAssertFalse(H.hasLeft(.init(hill: 0, wave: 1), course: c, at: 3715))
    }

    func testASlowFrameLetsNoLogThrough() {
        let c = course(hills: [hill()])
        XCTAssertTrue(isLog(H.hit(c, tile: TilePoint(x: 0, y: 14), from: 0, to: 2000)))
        XCTAssertNil(H.hit(c, tile: TilePoint(x: 0, y: 14), from: 1500, to: 2000))     // it was past by 1429 ms
        XCTAssertNil(H.hit(c, tile: TilePoint(x: 0, y: 9), from: 0, to: 9000))         // above the hill
        XCTAssertNil(H.hit(c, tile: TilePoint(x: 0, y: 23), from: 0, to: 9000))        // below it
    }

    func testAWaveLeavingTheHillMidIntervalStillHitsItsLastRow() {
        let c = course(hills: [hill()])
        // Row 22 is entered at 3429 ms and left at 3715 ms.
        XCTAssertTrue(isLog(H.hit(c, tile: TilePoint(x: 0, y: 22), from: 3500, to: 3800)))
        XCTAssertNil(H.hit(c, tile: TilePoint(x: 0, y: 22), from: 3714, to: 3800))
    }

    func testAnIntervalSpanningTwoWavesSeesTheSecond() {
        // Wave 0 left row 10 long ago; wave 1 is on it from 3000 to 3286 ms.
        let c = course(hills: [hill()])
        XCTAssertTrue(isLog(H.hit(c, tile: TilePoint(x: 0, y: 10), from: 1000, to: 3100)))
        XCTAssertNil(H.hit(c, tile: TilePoint(x: 0, y: 10), from: 1000, to: 2999))
        XCTAssertNil(H.hit(c, tile: TilePoint(x: 0, y: 10), from: 3286, to: 5000))
    }

    func testAnIntervalStartingBeforeZeroCountsOnlyItsPartAfterZero() {
        let c = course(hills: [hill(phase: 1500)])                       // wave -1 is on row 15 from -71 to 214 ms
        XCTAssertTrue(isLog(H.hit(c, tile: TilePoint(x: 0, y: 15), from: -5000, to: 10)))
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
        XCTAssertTrue(isLog(H.hit(c, tile: TilePoint(x: 8, y: 10), from: -1, to: 1100)))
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

    // MARK: the big log

    func testABigLogCoversEveryColumnFromTwoRowsBelow() {
        for x in [0, 6, 13] {
            XCTAssertEqual(H.bigLog(from: TilePoint(x: x, y: 40), at: 0), H.Roll(start: 0, row: 42, columns: 0...13), "from column \(x)")
        }
        XCTAssertEqual(H.bigLog(from: TilePoint(x: 3, y: 40), at: 1234).start, 1234)
        // Every column of a row the log crosses is hit: there is no gap to stand in.
        let c = course(), r = H.bigLog(from: TilePoint(x: 6, y: 40), at: 1000)
        for x in 0..<PlazaRace.columns {
            XCTAssertEqual(H.rollHit(c, tile: TilePoint(x: x, y: 50), from: 0, to: 5000, rolls: [r]), r, "column \(x)")
        }
    }

    func testARollRunsSixTilesASecondForTwelveRows() {
        let r = H.bigLog(from: TilePoint(x: 6, y: 40), at: 1000)
        XCTAssertEqual(H.rollY(r, at: 1000, rows: 94), 42.0)
        XCTAssertEqual(H.rollY(r, at: 1500, rows: 94), 45.0)
        XCTAssertNotNil(H.rollY(r, at: 2999, rows: 94))
        XCTAssertNil(H.rollY(r, at: 3000, rows: 94))
        XCTAssertNil(H.rollY(r, at: 999, rows: 94))
        let edge = H.bigLog(from: TilePoint(x: 6, y: 88), at: 1000)   // its top starts on row 90; the course has 94 rows
        XCTAssertNotNil(H.rollY(edge, at: 1666, rows: 94))
        XCTAssertNil(H.rollY(edge, at: 1667, rows: 94))
    }

    func testRollHitReturnsTheRollThatCrossed() {
        let c = course()
        let first = H.bigLog(from: TilePoint(x: 6, y: 40), at: 1000), second = H.bigLog(from: TilePoint(x: 6, y: 40), at: 4000)
        let t = TilePoint(x: 6, y: 46)
        XCTAssertNil(H.rollHit(c, tile: t, from: 1600, to: 1666, rolls: [first]))
        XCTAssertEqual(H.rollHit(c, tile: t, from: 1666, to: 1700, rolls: [first]), first)
        XCTAssertNil(H.rollHit(c, tile: t, from: 1833, to: 1900, rolls: [first]))
        XCTAssertEqual(H.rollHit(c, tile: t, from: 4666, to: 4700, rolls: [first, second]), second, "the one that crossed, not the first of the list")
        XCTAssertNil(H.rollHit(c, tile: TilePoint(x: 6, y: 41), from: 0, to: 5000, rolls: [first]), "the row right behind the user is left free")
        XCTAssertNil(H.rollHit(c, tile: TilePoint(x: 6, y: 54), from: 0, to: 5000, rolls: [first]), "past its twelve rows")
        XCTAssertNil(H.rollHit(c, tile: t, from: 0, to: 5000, rolls: []))
        // A rolled log is no hazard of the course: `hit` knows only the hills and the cannons.
        XCTAssertNil(H.hit(c, tile: t, from: 0, to: 5000))
    }

    func testASlowFrameLetsNoRolledLogThrough() {
        let r = H.bigLog(from: TilePoint(x: 6, y: 40), at: 1000)
        XCTAssertEqual(H.rollHit(course(), tile: TilePoint(x: 6, y: 45), from: 0, to: 5000, rolls: [r]), r)
    }
}
