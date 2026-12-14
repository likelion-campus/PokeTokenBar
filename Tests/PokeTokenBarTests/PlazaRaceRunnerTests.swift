import XCTest
@testable import PokeTokenBar

final class PlazaRaceRunnerTests: XCTestCase {
    private typealias R = PlazaRaceRunner

    // grass 8..<21, band 21..<24, dirt 24..<37, ...
    private func grass() -> PlazaRaceCourse { .bare(floors: [.grass, .dirt, .stone, .brick, .ice]) }
    // water 8..<19 (island rows 12...14, decks: wood column 2, stone 5...7 on rows 8...11 and 15...18), band 19..<22, grass 22..<35
    private func water() -> PlazaRaceCourse { .bare(floors: [.water, .grass, .ice, .dirt, .stone]) }
    // grass 8..<21, band 21..<24, ice 24..<37, band 37..<40
    private func ice() -> PlazaRaceCourse { .bare(floors: [.grass, .ice, .dirt, .stone, .brick]) }

    /// Runs `r` in `frame` ms frames from `a` to `b`.
    private func run(_ r: inout R, _ c: PlazaRaceCourse, _ a: Int, _ b: Int, others: Set<TilePoint> = [], frame: Int = 16) {
        var t = a
        while t < b {
            let n = min(t + frame, b)
            r.advance(from: t, to: n, course: c, others: others)
            t = n
        }
    }

    /// How many ms one key press takes to walk a step from `start`, in 1 ms frames.
    private func stepMs(_ c: PlazaRaceCourse, from start: TilePoint, _ d: PlazaDirection = .up) -> Int {
        var r = R(start: start)
        r.press(d)
        r.advance(from: 0, to: 1, course: c)
        r.release(d)
        var t = 1
        while r.isMoving && t < 2000 { r.advance(from: t, to: t + 1, course: c); t += 1 }
        return t
    }

    // MARK: moving

    func testOneTileUpTakes200ms() {
        var r = R(start: TilePoint(x: 5, y: 15))
        XCTAssertEqual(r.facing, .up)
        r.press(.up)
        run(&r, grass(), 0, 16)
        r.release(.up)
        run(&r, grass(), 16, 192)
        XCTAssertTrue(r.isMoving)
        XCTAssertEqual(r.tile, TilePoint(x: 5, y: 14))
        run(&r, grass(), 192, 208)
        XCTAssertFalse(r.isMoving)
        XCTAssertEqual(stepMs(grass(), from: TilePoint(x: 5, y: 15)), 200, accuracy: 1)
    }

    func testNothingMovesBeforeTheStartAndAKeyHeldSinceBeforeStartsAtZero() {
        var r = R(start: TilePoint(x: 5, y: 15))
        r.press(.up)
        r.advance(from: -100, to: -50, course: grass())
        XCTAssertFalse(r.isMoving)
        r.advance(from: -50, to: 16, course: grass())
        XCTAssertTrue(r.isMoving)
        XCTAssertEqual(r.foot.y, 15.875 - 16.0 / 200, accuracy: 0.001)   // 16 ms into the step, not 66
    }

    func testAKeyReleasedBeforeTheStartDoesNothing() {
        var r = R(start: TilePoint(x: 5, y: 15))
        r.press(.up)
        r.release(.up)
        run(&r, grass(), 0, 400)
        XCTAssertEqual(r.tile, TilePoint(x: 5, y: 15))
    }

    func testWhatBlocksOnlyTurnsIt() {
        var c = grass()
        c.hedges = [TilePoint(x: 5, y: 14)]
        c.rocks = [TilePoint(x: 6, y: 15)]
        c.gates = [.init(row: 17, phase: 0, openings: Array(repeating: [0], count: 8))]   // doors 1 and 2 stay shut
        let cases: [(String, TilePoint, PlazaDirection, Set<TilePoint>)] = [
            ("hedge", TilePoint(x: 5, y: 15), .up, []),
            ("rock", TilePoint(x: 5, y: 15), .right, []),
            ("lane edge", TilePoint(x: 0, y: 15), .left, []),
            ("closed door", TilePoint(x: 7, y: 18), .up, []),
            ("gate wall", TilePoint(x: 4, y: 18), .up, []),
            ("another runner", TilePoint(x: 9, y: 15), .left, [TilePoint(x: 8, y: 15)]),
        ]
        for (name, start, d, others) in cases {
            var r = R(start: start)
            r.press(d)
            run(&r, c, 0, 400, others: others)
            XCTAssertEqual(r.tile, start, name)
            XCTAssertFalse(r.isMoving, name)
            XCTAssertEqual(r.facing, d, name)
        }
    }

    func testAnotherRunnerInTheWaterBlocksItFromHardGroundAndFromInsideTheWater() {
        let c = water()
        var r = R(start: TilePoint(x: 0, y: 12))                                       // the island, water above
        r.press(.up)
        run(&r, c, 0, 400, others: [TilePoint(x: 0, y: 11)])
        XCTAssertEqual(r.tile, TilePoint(x: 0, y: 12))
        XCTAssertFalse(r.isMoving)
        r = R(start: TilePoint(x: 0, y: 10))                                           // in the water
        r.press(.up)
        run(&r, c, 0, 400, others: [TilePoint(x: 0, y: 9)])
        XCTAssertEqual(r.tile, TilePoint(x: 0, y: 10))
        XCTAssertFalse(r.isMoving)
    }

    func testAQuickTapOnOrdinaryGroundStillWalksOneTile() {
        var r = R(start: TilePoint(x: 5, y: 15))
        r.advance(from: -1, to: 0, course: grass())
        r.press(.up)
        r.release(.up)                                                                 // within one frame
        run(&r, grass(), 0, 400)
        XCTAssertEqual(r.tile, TilePoint(x: 5, y: 14))
    }

    // MARK: soft ground

    func testSoftGroundSlowsTheStepsInsideIt() {
        let c = water()
        XCTAssertEqual(stepMs(c, from: TilePoint(x: 0, y: 12)), 360, accuracy: 1)    // island into water
        XCTAssertEqual(stepMs(c, from: TilePoint(x: 0, y: 10)), 330, accuracy: 1)    // water to water
        XCTAssertEqual(stepMs(c, from: TilePoint(x: 0, y: 15)), 200, accuracy: 1)    // water out to the island
        XCTAssertEqual(stepMs(c, from: TilePoint(x: 2, y: 16)), 200, accuracy: 1)    // a deck is ground
    }

    func testAPitBehavesAsWater() {
        var c = grass()
        c.pits = [TilePoint(x: 4, y: 14), TilePoint(x: 4, y: 13)]
        XCTAssertEqual(stepMs(c, from: TilePoint(x: 4, y: 15)), 360, accuracy: 1)
        XCTAssertEqual(stepMs(c, from: TilePoint(x: 4, y: 14)), 330, accuracy: 1)
        var r = R(start: TilePoint(x: 4, y: 14))
        XCTAssertTrue(r.isSwimming(c))
        r.press(.up)
        r.advance(from: 0, to: 16, course: c)
        XCTAssertTrue(r.isSwimming(c))                                                 // both ends soft
        r = R(start: TilePoint(x: 4, y: 15))
        r.press(.up)
        r.advance(from: 0, to: 16, course: c)
        XCTAssertFalse(r.isSwimming(c))                                                // plunging in
    }

    // MARK: ice

    func testASlideGoesOnToTheTileBeforeARock() {
        var c = ice()
        c.rocks = [TilePoint(x: 5, y: 30)]
        var r = R(start: TilePoint(x: 5, y: 37))
        r.press(.up)
        run(&r, c, 0, 16)
        r.release(.up)
        run(&r, c, 16, 4000)
        XCTAssertEqual(r.tile, TilePoint(x: 5, y: 31))
        XCTAssertFalse(r.isMoving)
    }

    func testASlideStopsOnTheFirstTileOffTheIce() {
        var r = R(start: TilePoint(x: 5, y: 37))
        r.press(.up)
        run(&r, ice(), 0, 16)
        r.release(.up)
        run(&r, ice(), 16, 4000)
        XCTAssertEqual(r.tile, TilePoint(x: 5, y: 23))
        XCTAssertFalse(r.isMoving)
    }

    func testASlidTileTakes120ms() {
        var c = ice()
        c.rocks = [TilePoint(x: 5, y: 28)]
        XCTAssertEqual(stepMs(c, from: TilePoint(x: 5, y: 30)), 120 * 1, accuracy: 1)   // one tile, then the rock
    }

    func testAKeyPressedWhileSlidingWaitsUntilItStops() {
        var r = R(start: TilePoint(x: 5, y: 37))
        r.press(.up)
        run(&r, ice(), 0, 16)
        r.release(.up)
        run(&r, ice(), 16, 600)
        r.press(.left)
        run(&r, ice(), 600, 1500)
        XCTAssertEqual(r.tile.x, 5)
        XCTAssertLessThan(r.tile.y, 33)                                                // still sliding up
        run(&r, ice(), 1500, 3000)
        XCTAssertEqual(r.tile.y, 23)
        XCTAssertLessThan(r.tile.x, 5)                                                 // held through it: walks on at the end
    }

    func testAKeyReleasedWhileSlidingDoesNotWalkAfterwards() {
        var r = R(start: TilePoint(x: 5, y: 37))
        r.press(.up)
        run(&r, ice(), 0, 16)
        r.release(.up)
        run(&r, ice(), 16, 600)
        r.press(.left)
        run(&r, ice(), 600, 800)
        r.release(.left)
        run(&r, ice(), 800, 4000)
        XCTAssertEqual(r.tile, TilePoint(x: 5, y: 23))
    }

    func testAnotherRunnerOnTheIceStopsTheSlide() {
        var r = R(start: TilePoint(x: 5, y: 37))
        r.press(.up)
        run(&r, ice(), 0, 16)
        r.release(.up)
        run(&r, ice(), 16, 600)
        run(&r, ice(), 600, 4000, others: [TilePoint(x: 5, y: 28)])
        XCTAssertEqual(r.tile, TilePoint(x: 5, y: 29))
    }

    /// Press `d` at 96 ms, inside the 200 ms step that enters the ice, and let it go at `releaseAt` (nil: held on).
    private func slideWithAKeyDuringTheEnteringStep(_ d: PlazaDirection, releaseAt: Int?) -> R {
        var r = R(start: TilePoint(x: 5, y: 37))
        r.press(.up)
        run(&r, ice(), 0, 16)
        r.release(.up)
        run(&r, ice(), 16, 96)
        r.press(d)
        if let releaseAt {
            run(&r, ice(), 96, releaseAt)
            r.release(d)
        }
        run(&r, ice(), releaseAt ?? 96, 4000)
        return r
    }

    func testAKeyPressedAndReleasedInTheStepOntoIceDoesNotWalkAfterTheSlide() {
        let r = slideWithAKeyDuringTheEnteringStep(.left, releaseAt: 144)
        XCTAssertEqual(r.tile, TilePoint(x: 5, y: 23))
    }

    func testAKeyPressedInTheStepOntoIceAndStillHeldWalksOnAfterTheSlide() {
        let r = slideWithAKeyDuringTheEnteringStep(.left, releaseAt: nil)
        XCTAssertEqual(r.tile.y, 23)
        XCTAssertLessThan(r.tile.x, 5)
    }

    /// A ball from column 0 hits a runner on (3,30) at about 320 ms and knocks it to (5,30); it slides on to the lane's
    /// edge, 1100 ms for a 600 ms stun. The key is pressed in the stun (500 ms) and let go (or not) at 1000 ms, mid-slide.
    private func knockOnIce(releaseAt: Int?) -> R {
        var c = ice()
        c.cannons = [.init(tile: TilePoint(x: 0, y: 30), direction: .right, phase: 0)]
        var r = R(start: TilePoint(x: 3, y: 30))
        run(&r, c, 0, 500)
        XCTAssertTrue(r.isStunned(at: 500))
        r.press(.up)
        run(&r, c, 500, 1000)
        XCTAssertFalse(r.isStunned(at: 1000))
        XCTAssertTrue(r.isMoving, "still sliding when the stun is over")
        XCTAssertLessThan(r.tile.x, 13)
        if releaseAt != nil { r.release(.up) }
        run(&r, c, 1000, 4000)
        return r
    }

    func testAStunThatEndsMidSlideAndAKeyReleasedThereDoesNotWalkAfterwards() {
        let r = knockOnIce(releaseAt: 1000)
        XCTAssertEqual(r.tile, TilePoint(x: 13, y: 30))
    }

    func testAStunThatEndsMidSlideAndAKeyStillHeldWalksOn() {
        let r = knockOnIce(releaseAt: nil)
        XCTAssertEqual(r.tile.x, 13)
        XCTAssertLessThan(r.tile.y, 30)
    }

    // MARK: being hit

    /// A log wave with its gap at columns 3...7 reaches row 14 at 1715 ms, and leaves it at 2000.
    private func logCourse(rocks: Set<TilePoint> = [], pits: Set<TilePoint> = [], phases: [Int] = [0]) -> PlazaRaceCourse {
        var c = grass()
        c.logHills = phases.map { .init(rows: 8..<21, phase: $0, gaps: Array(repeating: 3, count: 8)) }
        c.rocks = rocks; c.pits = pits
        return c
    }

    func testALogKnocksThreeTilesDownAndStunsFor800ms() {
        let c = logCourse()
        var r = R(start: TilePoint(x: 0, y: 14))
        run(&r, c, 0, 1700)
        XCTAssertFalse(r.isStunned(at: 1700))
        XCTAssertEqual(r.tile, TilePoint(x: 0, y: 14))
        run(&r, c, 1700, 1716)                                                         // the frame (1700, 1716] holds the hit
        XCTAssertTrue(r.isStunned(at: 1716))
        XCTAssertTrue(r.isStunned(at: 1716 + 799))
        XCTAssertFalse(r.isStunned(at: 1716 + 800))
        XCTAssertTrue(r.isProtected(at: 1716 + 1999))
        XCTAssertFalse(r.isProtected(at: 1716 + 2000))
        run(&r, c, 1716, 2400)
        XCTAssertEqual(r.tile, TilePoint(x: 0, y: 17))
        XCTAssertFalse(r.isMoving)
    }

    func testABallKnocksTwoTilesItsWayAndStunsFor600ms() {
        var c = grass()
        c.cannons = [.init(tile: TilePoint(x: 13, y: 14), direction: .left, phase: 0)]   // the ball is over column 7 from 688 ms
        var r = R(start: TilePoint(x: 7, y: 14))
        run(&r, c, 0, 704)
        XCTAssertTrue(r.isStunned(at: 704))
        XCTAssertFalse(r.isStunned(at: 704 + 600))
        run(&r, c, 704, 1500)
        XCTAssertEqual(r.tile, TilePoint(x: 5, y: 14))
        XCTAssertEqual(r.facing, .up)                                                  // a knock does not turn it
    }

    func testAKnockThatLandsInTheStepOntoIceIsNotReplacedByTheSlide() {
        // The ball is over column 3 of row 37 from 313 ms; the runner left that tile at 304 ms for the ice and is hit mid-step.
        var c = ice()
        c.cannons = [.init(tile: TilePoint(x: 0, y: 37), direction: .right, phase: 0)]
        var r = R(start: TilePoint(x: 3, y: 37))
        run(&r, c, 0, 304)
        r.press(.up)
        r.release(.up)
        run(&r, c, 304, 4000)
        XCTAssertEqual(r.tile, TilePoint(x: 13, y: 36))                                // knocked right, then slid right
    }

    func testTheKnockStopsBeforeAnotherRunner() {
        var r = R(start: TilePoint(x: 0, y: 14))
        let c = logCourse(pits: [TilePoint(x: 0, y: 16)])
        run(&r, c, 0, 1700)
        run(&r, c, 1700, 2400, others: [TilePoint(x: 0, y: 16)])                      // swimming in the pit
        XCTAssertEqual(r.tile, TilePoint(x: 0, y: 15))
    }

    func testTheKnockStopsBeforeARock() {
        var r = R(start: TilePoint(x: 0, y: 14))
        run(&r, logCourse(rocks: [TilePoint(x: 0, y: 16)]), 0, 2400)
        XCTAssertEqual(r.tile, TilePoint(x: 0, y: 15))
        XCTAssertTrue(r.isStunned(at: 1716))
    }

    func testTheKnockEndsInTheFirstSoftTileAndProtectionKeepsNoOneOutOfIt() {
        var r = R(start: TilePoint(x: 0, y: 14))
        let c = logCourse(pits: [TilePoint(x: 0, y: 16)])
        run(&r, c, 0, 2400)
        XCTAssertEqual(r.tile, TilePoint(x: 0, y: 16))                                 // not 17
        XCTAssertTrue(r.isProtected(at: 2400))
        XCTAssertTrue(r.isSwimming(c))
    }

    func testASecondLogWithin2000msDoesNothingAndOneAfterwardsHits() {
        // A second hill's wave (phase 500) passes row 17 at 3071...3357 ms, inside the protection.
        var r = R(start: TilePoint(x: 0, y: 14))
        let c = logCourse(phases: [0, 500])
        run(&r, c, 0, 4500)
        XCTAssertEqual(r.tile, TilePoint(x: 0, y: 17))
        XCTAssertFalse(r.isStunned(at: 3400))
        // The first hill's next wave reaches row 17 at 5571 ms.
        run(&r, logCourse(), 4500, 6400)
        XCTAssertEqual(r.tile, TilePoint(x: 0, y: 20))
    }

    // MARK: doors

    func testADoorThatClosesOnItPutsItOneTileDownWithoutAStun() {
        var c = grass()
        c.gates = [.init(row: 15, phase: 0, openings: [[1], [0], [1], [0], [1], [0], [1], [0]])]   // door 1 is open until 2500 ms
        var r = R(start: TilePoint(x: 7, y: 15))
        run(&r, c, 0, 2400)
        XCTAssertEqual(r.tile, TilePoint(x: 7, y: 15))
        run(&r, c, 2400, 3200)
        XCTAssertEqual(r.tile, TilePoint(x: 7, y: 16))
        XCTAssertFalse(r.isStunned(at: 2600))
        XCTAssertFalse(r.isProtected(at: 2600))
    }

    /// The door closes in the frame ending at 2512 ms: the push down is pending and the runner's input is still live.
    private func doorShutsThenKey(held: Bool) -> R {
        var c = grass()
        c.gates = [.init(row: 15, phase: 0, openings: [[1], [0], [1], [0], [1], [0], [1], [0]])]
        var r = R(start: TilePoint(x: 7, y: 15))
        run(&r, c, 0, 2512)
        r.press(.left)
        if !held { r.release(.left) }
        run(&r, c, 2512, 4000)
        return r
    }

    func testATapBetweenTheDoorShuttingAndTheKnockDoesNotWalkAfterwards() {
        XCTAssertEqual(doorShutsThenKey(held: false).tile, TilePoint(x: 7, y: 16))
    }

    func testAKeyHeldBetweenTheDoorShuttingAndTheKnockWalksOnAfterwards() {
        let r = doorShutsThenKey(held: true)
        XCTAssertEqual(r.tile.y, 16)
        XCTAssertLessThan(r.tile.x, 7)
    }

    func testADoorThatClosesOnItStaysIfTheTileBelowIsBlocked() {
        var c = grass()
        c.gates = [.init(row: 15, phase: 0, openings: [[1], [0], [1], [0], [1], [0], [1], [0]])]
        c.hedges = [TilePoint(x: 7, y: 16)]
        var r = R(start: TilePoint(x: 7, y: 15))
        run(&r, c, 0, 3200)
        XCTAssertEqual(r.tile, TilePoint(x: 7, y: 15))
    }

    // MARK: finishing

    func testReachingRow7FinishesOnce() {
        var r = R(start: TilePoint(x: 5, y: 10))
        r.press(.up)
        run(&r, grass(), 0, 480)
        XCTAssertNil(r.finishedAt)
        run(&r, grass(), 480, 512)                                                     // row 7 is more than half reached at 500 ms
        XCTAssertEqual(r.finishedAt, 512)
        r.press(.left)
        run(&r, grass(), 512, 1500)
        XCTAssertEqual(r.finishedAt, 512)
        XCTAssertEqual(r.tile, TilePoint(x: 5, y: 7))                                  // the step under way ended; no more
        XCTAssertFalse(r.isMoving)
    }

    // MARK: keys and stuns

    /// A ball from the left knocks a runner on (7,14) two tiles right; a hedge above it holds `up` back until then.
    private func ballCourse() -> PlazaRaceCourse {
        var c = grass()
        c.cannons = [.init(tile: TilePoint(x: 0, y: 14), direction: .right, phase: 0)]   // over column 7 from 813 ms
        c.hedges = [TilePoint(x: 7, y: 13)]
        return c
    }

    func testAKeyReleasedWhileStunnedDoesNotWalkAfterwards() {
        let c = ballCourse()
        var r = R(start: TilePoint(x: 7, y: 14))
        r.press(.up)
        run(&r, c, 0, 900)
        XCTAssertTrue(r.isStunned(at: 900))
        r.release(.up)
        run(&r, c, 900, 3000)
        XCTAssertEqual(r.tile, TilePoint(x: 9, y: 14))
    }

    func testAKeyStillHeldWhenTheStunEndsWalksOn() {
        let c = ballCourse()
        var r = R(start: TilePoint(x: 7, y: 14))
        r.press(.up)
        run(&r, c, 0, 900)
        run(&r, c, 900, 3000)
        XCTAssertEqual(r.tile.x, 9)
        XCTAssertLessThan(r.tile.y, 14)                                                // up again, once the stun is over
    }

    func testAKeyPressedAndReleasedDuringAStunDoesNothing() {
        let c = ballCourse()
        var r = R(start: TilePoint(x: 7, y: 14))
        run(&r, c, 0, 900)
        r.press(.right)
        run(&r, c, 900, 1000)
        r.release(.right)
        run(&r, c, 1000, 3000)
        XCTAssertEqual(r.tile, TilePoint(x: 9, y: 14))
    }

    // MARK: time

    func testALongGapJudgesOnlyTheMomentItEnds() {
        var c = grass()
        c.logHills = [.init(rows: 8..<21, phase: 0, gaps: Array(repeating: 3, count: 8))]
        // A wave leaves row 14 at 65 000 ms (age 2000) and was on it from 64 715.
        var normal = R(start: TilePoint(x: 0, y: 14))
        normal.advance(from: -1, to: 0, course: c)
        normal.advance(from: 64_000, to: 65_000, course: c)
        XCTAssertTrue(normal.isStunned(at: 65_000))
        var long = R(start: TilePoint(x: 0, y: 14))
        long.press(.up)
        long.advance(from: 5000, to: 65_000, course: c)
        XCTAssertFalse(long.isStunned(at: 65_000))
        XCTAssertGreaterThanOrEqual(long.tile.y, 13)                                   // at most one tile
        XCTAssertLessThanOrEqual(long.foot.y, 14.875)
        // The same wave is still on row 14 at 64 900 (it was there from 64 715), so a long gap that ends then stuns.
        var onIt = R(start: TilePoint(x: 0, y: 14))
        onIt.advance(from: 5000, to: 64_900, course: c)
        XCTAssertTrue(onIt.isStunned(at: 64_900))
    }

    // MARK: teammates

    func testABumpKnocksStopsOneSecondAndProtectsTwo() {
        var r = R(start: TilePoint(x: 5, y: 15))
        run(&r, grass(), 0, 1000)
        r.bumped(.left, tiles: 3, stun: 1000, at: 1000)
        run(&r, grass(), 1000, 1500)
        XCTAssertEqual(r.tile, TilePoint(x: 2, y: 15))
        XCTAssertTrue(r.isStunned(at: 1999))
        XCTAssertFalse(r.isStunned(at: 2000))
        XCTAssertTrue(r.isProtected(at: 2999))
        XCTAssertFalse(r.isProtected(at: 3000))
    }

    func testABumpStopsBeforeARockOrARunnerAndEndsInTheFirstWater() {
        var c = grass()
        c.rocks = [TilePoint(x: 2, y: 15)]
        var r = R(start: TilePoint(x: 5, y: 15))
        run(&r, c, 0, 1000)
        r.bumped(.left, tiles: 3, stun: 1000, at: 1000)
        run(&r, c, 1000, 1500)
        XCTAssertEqual(r.tile, TilePoint(x: 3, y: 15))
        var o = R(start: TilePoint(x: 5, y: 15))
        run(&o, grass(), 0, 1000)
        o.bumped(.left, tiles: 3, stun: 1000, at: 1000)
        run(&o, grass(), 1000, 1500, others: [TilePoint(x: 3, y: 15)])
        XCTAssertEqual(o.tile, TilePoint(x: 4, y: 15))
        var p = grass()
        p.pits = [TilePoint(x: 3, y: 15)]
        var w = R(start: TilePoint(x: 5, y: 15))
        run(&w, p, 0, 1000)
        w.bumped(.left, tiles: 3, stun: 1000, at: 1000)
        run(&w, p, 1000, 1500)
        XCTAssertEqual(w.tile, TilePoint(x: 3, y: 15))
    }

    func testAKeyHeldThroughABumpWalksOnAndAReleasedOneDoesNot() {
        var held = R(start: TilePoint(x: 5, y: 20))
        held.press(.up)
        run(&held, grass(), 0, 100)
        held.bumped(.down, tiles: 2, stun: 1000, at: 100)
        run(&held, grass(), 100, 1100)
        XCTAssertFalse(held.isMoving)
        let y = held.tile.y
        run(&held, grass(), 1100, 1400)
        XCTAssertLessThan(held.tile.y, y)
        var rel = R(start: TilePoint(x: 5, y: 20))
        rel.press(.up)
        run(&rel, grass(), 0, 100)
        rel.bumped(.down, tiles: 2, stun: 1000, at: 100)
        rel.release(.up)
        run(&rel, grass(), 100, 1100)
        let y2 = rel.tile.y
        run(&rel, grass(), 1100, 1800)
        XCTAssertEqual(rel.tile.y, y2)
    }

    func testAStepBackMovesOneTileWithoutStunOrProtection() {
        var r = R(start: TilePoint(x: 5, y: 15))
        run(&r, grass(), 0, 1000)
        r.stepBack(.down)
        run(&r, grass(), 1000, 1200)
        XCTAssertEqual(r.tile, TilePoint(x: 5, y: 16))
        XCTAssertFalse(r.isMoving)
        XCTAssertFalse(r.isStunned(at: 1100))
        XCTAssertFalse(r.isProtected(at: 1100))
        var c = grass()
        c.rocks = [TilePoint(x: 5, y: 16)]
        var b = R(start: TilePoint(x: 5, y: 15))
        run(&b, c, 0, 1000)
        b.stepBack(.down)
        run(&b, c, 1000, 1200)
        XCTAssertEqual(b.tile, TilePoint(x: 5, y: 15))
    }

    func testAnOvertakeStepsUpThroughTheRunnerAheadOnce() {
        let ahead = TilePoint(x: 5, y: 14)
        var r = R(start: TilePoint(x: 5, y: 15))
        run(&r, grass(), 0, 1000, others: [ahead])
        XCTAssertTrue(r.canOvertake(at: 1000))
        r.overtake(at: 1000)
        run(&r, grass(), 1000, 1070, others: [ahead])
        XCTAssertEqual(r.tile, ahead)
        XCTAssertFalse(r.canOvertake(at: 3999))
        XCTAssertTrue(r.canOvertake(at: 4000))
        // Only that one push passes: a second runner on the next tile still blocks a walk.
        r.press(.up)
        run(&r, grass(), 1070, 1600, others: [TilePoint(x: 5, y: 13)])
        XCTAssertEqual(r.tile, ahead)
    }

    func testBeingOvertakenPlacesMeStopsHalfASecondAndLocksMyOvertake() {
        var r = R(start: TilePoint(x: 5, y: 15))
        run(&r, grass(), 0, 1000)
        let t = TilePoint(x: 5, y: 17)
        r.overtaken(to: t, at: 1000)
        XCTAssertEqual(r.tile, t)
        XCTAssertEqual(r.facing, .up)
        XCTAssertTrue(r.isStunned(at: 1499))
        XCTAssertFalse(r.isStunned(at: 1500))
        XCTAssertTrue(r.isProtected(at: 2999))
        XCTAssertFalse(r.isProtected(at: 3000))
        XCTAssertFalse(r.canOvertake(at: 2499))
        XCTAssertTrue(r.canOvertake(at: 2500))
    }

    func testNothingMovesAFinishedRunner() {
        var r = R(start: TilePoint(x: 5, y: 10))
        r.press(.up)
        run(&r, grass(), 0, 600)
        XCTAssertNotNil(r.finishedAt)
        let t = r.tile
        r.bumped(.down, tiles: 3, stun: 1000, at: 700)
        r.overtaken(to: TilePoint(x: 1, y: 20), at: 700)
        r.overtake(at: 700)
        r.stepBack(.down)
        run(&r, grass(), 700, 2000)
        XCTAssertEqual(r.tile, t)
        XCTAssertFalse(r.isStunned(at: 800))
        XCTAssertFalse(r.canOvertake(at: 5000))
    }

    // MARK: items

    /// Presses up at `at` on a standing runner, lets go a ms later and counts the ms the step takes.
    private func stepMs(_ r: inout R, _ c: PlazaRaceCourse, at: Int) -> Int {
        r.press(.up)
        r.advance(from: at, to: at + 1, course: c)
        r.release(.up)
        var t = at + 1
        while r.isMoving && t < at + 2000 { r.advance(from: t, to: t + 1, course: c); t += 1 }
        return t - at
    }

    func testAShieldLetsLogsAndBallsPassForFiveSecondsButNotWater() {
        let c = logCourse()
        var r = R(start: TilePoint(x: 0, y: 14))
        run(&r, c, 0, 1000)
        r.shield(at: 1000)
        run(&r, c, 1000, 6000)                                                         // the waves at 1715 and 4715 pass
        XCTAssertEqual(r.tile, TilePoint(x: 0, y: 14))
        XCTAssertFalse(r.isStunned(at: 5999))
        run(&r, c, 6000, 8100)                                                         // the wave at 7715 hits
        XCTAssertEqual(r.tile, TilePoint(x: 0, y: 17))
        var cb = grass()
        cb.cannons = [.init(tile: TilePoint(x: 13, y: 14), direction: .left, phase: 0)]
        var b = R(start: TilePoint(x: 7, y: 14))
        b.shield(at: 0)
        run(&b, cb, 0, 1500)
        XCTAssertEqual(b.tile, TilePoint(x: 7, y: 14))
        XCTAssertFalse(b.isStunned(at: 1500))
        let w = water()
        var s = R(start: TilePoint(x: 0, y: 12))
        s.shield(at: 0)
        XCTAssertEqual(stepMs(&s, w, at: 0), 360, accuracy: 1)                          // plunges in all the same
        XCTAssertEqual(stepMs(&s, w, at: 400), 330, accuracy: 1)
    }

    func testAShieldIsNotProtection() {
        var r = R(start: TilePoint(x: 5, y: 15))
        r.shield(at: 1000)
        XCTAssertFalse(r.isProtected(at: 1500))
        XCTAssertTrue(r.isImmune(at: 1500))
        XCTAssertTrue(r.isShielded(at: 5999))
        XCTAssertFalse(r.isShielded(at: 6000))
        XCTAssertFalse(r.isImmune(at: 6000))
    }

    func testASprintTakesPointTwelveSecondsALandTileForThreeSeconds() {
        var r = R(start: TilePoint(x: 5, y: 30))
        r.sprint(at: 0)
        XCTAssertEqual(stepMs(&r, grass(), at: 0), 120, accuracy: 1)
        var f = R(start: TilePoint(x: 5, y: 30))
        f.sprint(at: 0)
        f.press(.up)
        f.advance(from: 0, to: 1, course: grass(), speedUp: 1.15)
        f.release(.up)
        var t = 1
        while f.isMoving && t < 2000 { f.advance(from: t, to: t + 1, course: grass(), speedUp: 1.15); t += 1 }
        XCTAssertEqual(t, 120, accuracy: 1)
        var late = R(start: TilePoint(x: 5, y: 30))
        late.sprint(at: 0)
        late.advance(from: 0, to: 3000, course: grass())
        XCTAssertEqual(stepMs(&late, grass(), at: 3000), 200, accuracy: 1)
        var s = R(start: TilePoint(x: 0, y: 10))
        s.sprint(at: 0)
        XCTAssertEqual(stepMs(&s, water(), at: 0), 330, accuracy: 1)
    }

    func testAHoldStandsStillAndImmuneForOneSecondWithoutStars() {
        let c = logCourse()
        var r = R(start: TilePoint(x: 0, y: 13))
        run(&r, c, 0, 1000)
        r.press(.up)
        r.hold(at: 1000)                                                               // the wave crosses row 13 at 1429...1714
        run(&r, c, 1000, 1990)
        XCTAssertEqual(r.tile, TilePoint(x: 0, y: 13))
        XCTAssertFalse(r.isStunned(at: 1500))
        XCTAssertTrue(r.isImmune(at: 1500))
        XCTAssertFalse(r.isProtected(at: 1500))
        run(&r, c, 1990, 2400)
        XCTAssertLessThan(r.tile.y, 13)                                                // the held key walks on
        XCTAssertFalse(r.canOvertake(at: 1500))
        var late = R(start: TilePoint(x: 5, y: 15))                                    // a step under way finishes, then stands
        run(&late, grass(), 0, 1000)
        late.press(.up)
        late.advance(from: 1000, to: 1010, course: grass())
        late.hold(at: 1010)
        run(&late, grass(), 1010, 1990)
        XCTAssertEqual(late.tile, TilePoint(x: 5, y: 14))
        XCTAssertFalse(late.isMoving)
        XCTAssertFalse(late.canOvertake(at: 1500))
        XCTAssertTrue(late.canOvertake(at: 2010))
        var open = R(start: TilePoint(x: 0, y: 13))
        run(&open, c, 0, 1800)                                                         // the same spot without a hold is hit
        XCTAssertTrue(open.isStunned(at: 1800))
    }

    func testAMoveEndsAHoldAndPutsMeOnTheTile() {
        var r = R(start: TilePoint(x: 5, y: 15))
        run(&r, grass(), 0, 1000)
        r.press(.up)
        r.hold(at: 1000)
        XCTAssertTrue(r.isHolding(at: 1200))
        let t = TilePoint(x: 5, y: 18)
        r.moved(to: t, protected: false, at: 1300)
        XCTAssertEqual(r.tile, t)
        XCTAssertFalse(r.isHolding(at: 1300))
        run(&r, grass(), 1300, 1700)
        XCTAssertLessThan(r.tile.y, 18)
    }

    func testAMovedTargetIsProtectedTwoSecondsAndNotStunned() {
        var r = R(start: TilePoint(x: 5, y: 15))
        run(&r, grass(), 0, 900)
        r.moved(to: TilePoint(x: 6, y: 16), protected: true, at: 1000)
        XCTAssertTrue(r.isProtected(at: 2999))
        XCTAssertFalse(r.isProtected(at: 3000))
        XCTAssertFalse(r.isStunned(at: 1000))
        var u = R(start: TilePoint(x: 5, y: 15))
        u.moved(to: TilePoint(x: 6, y: 16), protected: false, at: 1000)
        XCTAssertFalse(u.isProtected(at: 1000))
    }

    func testAMoveDuringAKnockEndsTheKnockAndKeepsTheStun() {
        var r = R(start: TilePoint(x: 5, y: 15))
        run(&r, grass(), 0, 1000)
        r.bumped(.down, tiles: 3, stun: 1000, at: 1000)
        run(&r, grass(), 1000, 1030)
        let t = TilePoint(x: 9, y: 15)
        r.moved(to: t, protected: false, at: 1030)
        run(&r, grass(), 1030, 1530)
        XCTAssertEqual(r.tile, t)
        XCTAssertFalse(r.isMoving)
        XCTAssertTrue(r.isStunned(at: 1999))
        XCTAssertFalse(r.isStunned(at: 2000))
    }

    func testABombStopStunsAndProtectsWithoutAKnock() {
        var r = R(start: TilePoint(x: 5, y: 15))
        run(&r, grass(), 0, 3000)
        r.stopped(for: 1500, at: 3000)
        run(&r, grass(), 3000, 3500)
        XCTAssertEqual(r.tile, TilePoint(x: 5, y: 15))
        XCTAssertTrue(r.isStunned(at: 4499))
        XCTAssertFalse(r.isStunned(at: 4500))
        XCTAssertTrue(r.isProtected(at: 4999))
        XCTAssertFalse(r.isProtected(at: 5000))
    }

    func testNoItemMovesAFinishedRunner() {
        var r = R(start: TilePoint(x: 5, y: 10))
        r.press(.up)
        run(&r, grass(), 0, 600)
        XCTAssertNotNil(r.finishedAt)
        let t = r.tile
        r.moved(to: TilePoint(x: 1, y: 20), protected: true, at: 700)
        r.stopped(for: 1500, at: 700)
        r.hold(at: 700)
        r.shield(at: 700)
        r.sprint(at: 700)
        run(&r, grass(), 700, 2000)
        XCTAssertEqual(r.tile, t)
        XCTAssertFalse(r.isStunned(at: 800))
        XCTAssertFalse(r.isProtected(at: 800))
        XCTAssertFalse(r.isImmune(at: 800))
    }

    func testARolledLogKnocksMeThreeDownAndStopsMeLikeACourseLog() {
        let c = grass()
        let d = PlazaRaceHazards.Drops(rolls: [PlazaRaceHazards.roll(from: TilePoint(x: 6, y: 40), at: 1000)])
        var r = R(start: TilePoint(x: 6, y: 45))
        for t in stride(from: 0, to: 1700, by: 16) { r.advance(from: t, to: t + 16, course: c, drops: d) }
        XCTAssertTrue(r.isStunned(at: 1700))
        XCTAssertTrue(r.isProtected(at: 1700))
        XCTAssertFalse(r.isStunned(at: 1700 + PlazaRace.logStun + 20))
        for t in stride(from: 1696, to: 2600, by: 16) { r.advance(from: t, to: t + 16, course: c, drops: d) }
        XCTAssertEqual(r.tile, TilePoint(x: 6, y: 48))
    }

    func testABombStopsMeAndSparesAShieldedRunner() {
        let c = grass()
        let d = PlazaRaceHazards.Drops(bombs: [PlazaRaceHazards.Bomb(start: 1000, tile: TilePoint(x: 6, y: 30))])
        var r = R(start: TilePoint(x: 7, y: 31)), s = R(start: TilePoint(x: 7, y: 31))
        s.shield(at: 0)
        for t in stride(from: 0, to: 3100, by: 16) {
            r.advance(from: t, to: t + 16, course: c, drops: d)
            s.advance(from: t, to: t + 16, course: c, drops: d)
        }
        XCTAssertTrue(r.isStunned(at: 3100))
        XCTAssertFalse(r.isStunned(at: 3100 + PlazaRace.bombStun + 20))
        XCTAssertTrue(r.isProtected(at: 3100))
        XCTAssertEqual(r.tile, TilePoint(x: 7, y: 31))
        XCTAssertFalse(s.isStunned(at: 3100))
    }

    // MARK: slow, time bomb, gather (race rework)

    func testSlowDoublesEveryStepButTheKnock() {
        var land = R(start: TilePoint(x: 5, y: 30))
        land.slowed(at: 0)
        XCTAssertEqual(stepMs(&land, grass(), at: 0), 400, accuracy: 1)
        var swim = R(start: TilePoint(x: 0, y: 10))
        swim.slowed(at: 0)
        XCTAssertEqual(stepMs(&swim, water(), at: 0), 660, accuracy: 1)
        var c = ice()
        c.rocks = [TilePoint(x: 5, y: 28)]
        var slide = R(start: TilePoint(x: 5, y: 30))
        slide.slowed(at: 0)
        XCTAssertEqual(stepMs(&slide, c, at: 0), 240, accuracy: 1)
        // a log knock keeps its pace
        let lc = logCourse()
        var k = R(start: TilePoint(x: 0, y: 14))
        run(&k, lc, 0, 1000)
        k.slowed(at: 1000)
        run(&k, lc, 1000, 1716 + 260)
        XCTAssertEqual(k.tile, TilePoint(x: 0, y: 17))
        XCTAssertFalse(k.isMoving)
        // over after 4000 ms, and a second one counts from its own time
        var late = R(start: TilePoint(x: 5, y: 30))
        late.slowed(at: 0)
        late.advance(from: 0, to: 4000, course: grass())
        XCTAssertFalse(late.isSlowed(at: 4000))
        XCTAssertEqual(stepMs(&late, grass(), at: 4000), 200, accuracy: 1)
        var again = R(start: TilePoint(x: 5, y: 30))
        again.slowed(at: 0)
        again.slowed(at: 3000)
        XCTAssertTrue(again.isSlowed(at: 6999))
        XCTAssertFalse(again.isSlowed(at: 7000))
        again.advance(from: 0, to: 3000, course: grass())
        XCTAssertEqual(stepMs(&again, grass(), at: 3000), 400, accuracy: 1)
    }

    func testATimeBombExplodesWhereIStandEvenWhileIRun() {
        var r = R(start: TilePoint(x: 5, y: 60))
        r.press(.up)
        run(&r, grass(), 0, 1000)
        XCTAssertTrue(r.bombed(at: 1000))
        XCTAssertEqual(r.bombFuseEnd, 4000)
        run(&r, grass(), 1000, 3999)
        XCTAssertFalse(r.isStunned(at: 3999))
        XCTAssertNil(r.blastedAt)
        run(&r, grass(), 3999, 4000)
        XCTAssertTrue(r.isStunned(at: 4000))
        XCTAssertEqual(r.blastedAt, 4000)
        XCTAssertTrue(r.isStunned(at: 5499))
        XCTAssertFalse(r.isStunned(at: 5500))
        XCTAssertTrue(r.isProtected(at: 5999))
        XCTAssertFalse(r.isProtected(at: 6000))
        XCTAssertNil(r.bombFuseEnd)
    }

    func testASecondTimeBombIsRefusedWhileOneTicks() {
        var r = R(start: TilePoint(x: 5, y: 30))
        XCTAssertTrue(r.bombed(at: 0))
        XCTAssertFalse(r.bombed(at: 1000))
        XCTAssertEqual(r.bombFuseEnd, 3000)
        run(&r, grass(), 0, 3100)
        XCTAssertEqual(r.blastedAt, 3000)
        XCTAssertTrue(r.bombed(at: 3100))                                              // free again after the blast
    }

    func testATimeBombIgnoresProtection() {
        var r = R(start: TilePoint(x: 5, y: 30))
        run(&r, grass(), 0, 1000)
        r.bumped(.down, tiles: 1, stun: 100, at: 1000)
        XCTAssertTrue(r.isProtected(at: 1000))
        XCTAssertTrue(r.bombed(at: 1000))
        run(&r, grass(), 1000, 4100)
        XCTAssertEqual(r.blastedAt, 4000)
        XCTAssertTrue(r.isStunned(at: 4100))
    }

    func testFinishingBeforeTheFuseRemovesTheBomb() {
        var r = R(start: TilePoint(x: 5, y: 10))
        r.press(.up)
        XCTAssertTrue(r.bombed(at: 0))
        run(&r, grass(), 0, 600)
        XCTAssertNotNil(r.finishedAt)
        XCTAssertNil(r.bombFuseEnd)
        run(&r, grass(), 600, 4000)
        XCTAssertFalse(r.isStunned(at: 3100))
        XCTAssertNil(r.blastedAt)
        XCTAssertFalse(r.bombed(at: 700))
    }

    func testAGatherSlidesInAStraightLineAndLands() {
        let c = logCourse()
        let from = TilePoint(x: 3, y: 100), to = TilePoint(x: 7, y: 20)
        XCTAssertEqual(R.gatherMs(from: from, to: to), 1333)
        var r = R(start: from)
        r.gathered(to: to, at: 1000)
        XCTAssertTrue(r.isGathering(at: 1000))
        XCTAssertTrue(r.isGathering(at: 2332))
        XCTAssertFalse(r.isGathering(at: 2333))
        run(&r, c, 1000, 1000 + 1333 / 2)                                              // 666 of 1333 ms
        let p = Double(1333 / 2) / 1333
        XCTAssertEqual(r.tile, to)
        XCTAssertEqual(r.bodyTile, to)
        XCTAssertEqual(r.foot.x, 3.5 + 4 * p, accuracy: 0.001)
        XCTAssertEqual(r.foot.y, 100.875 - 80 * p, accuracy: 0.001)
        run(&r, c, 1000 + 1333 / 2, 2333 + 300)
        XCTAssertEqual(r.foot, CGPoint(x: 7.5, y: 20.875))
        XCTAssertEqual(r.tile, to)
        XCTAssertFalse(r.isMoving)
        var again = R(start: from)
        again.gathered(to: to, at: 0)
        again.gathered(to: TilePoint(x: 0, y: 50), at: 100)                            // ignored while one runs
        again.advance(from: 0, to: 2000, course: c)
        XCTAssertEqual(again.tile, to)
    }

    func testNothingJudgesARunnerOnItsGatherSlide() {
        let c = grass()
        let d = PlazaRaceHazards.Drops(rolls: [PlazaRaceHazards.roll(from: TilePoint(x: 6, y: 40), at: 1000)])
        var plain = R(start: TilePoint(x: 6, y: 45)), g = R(start: TilePoint(x: 6, y: 60))
        g.gathered(to: TilePoint(x: 6, y: 45), at: 1400)                               // 500 ms, over the log's pass at ~1700
        for t in stride(from: 0, to: 3000, by: 16) {
            plain.advance(from: t, to: t + 16, course: c, drops: d)
            g.advance(from: t, to: t + 16, course: c, drops: d)
        }
        XCTAssertTrue(plain.isStunned(at: 1800), "the log does reach that tile")
        XCTAssertFalse(g.isStunned(at: 1800))
        XCTAssertFalse(g.isStunned(at: 2000))
        XCTAssertEqual(g.tile, TilePoint(x: 6, y: 45))
    }

    func testGatherDurationIsClamped() {
        XCTAssertEqual(R.gatherMs(from: TilePoint(x: 3, y: 30), to: TilePoint(x: 3, y: 25)), 500)
        XCTAssertEqual(R.gatherMs(from: TilePoint(x: 3, y: 230), to: TilePoint(x: 3, y: 30)), 1500)
    }

    func testABombFuseEndingMidGatherExplodesOnTime() {
        let c = grass()
        var r = R(start: TilePoint(x: 5, y: 130))
        r.bombed(at: 0)
        r.gathered(to: TilePoint(x: 5, y: 30), at: 2500)                               // 100 tiles: 1500 ms, till 4000
        for t in stride(from: 2500, to: 3016, by: 16) { r.advance(from: t, to: t + 16, course: c) }
        XCTAssertTrue(r.isStunned(at: 3016))
        XCTAssertEqual(r.blastedAt, 3000)
        XCTAssertTrue(r.isGathering(at: 3016))
        XCTAssertEqual(r.tile, TilePoint(x: 5, y: 30))
        r.advance(from: 3016, to: 4000, course: c)
        XCTAssertFalse(r.isGathering(at: 4000))
        XCTAssertTrue(r.isStunned(at: 4499))
        XCTAssertFalse(r.isStunned(at: 4500))
        XCTAssertEqual(r.foot, CGPoint(x: 5.5, y: 30.875))
    }

    func testAGatherOntoWaterLeavesTheRunnerSwimming() {
        let c = water()
        var r = R(start: TilePoint(x: 0, y: 50))
        r.gathered(to: TilePoint(x: 0, y: 10), at: 0)
        run(&r, c, 0, 400)
        XCTAssertTrue(r.isGathering(at: 400))
        run(&r, c, 400, 1000)
        XCTAssertFalse(r.isGathering(at: 1000))
        XCTAssertTrue(r.isSwimming(c))
        XCTAssertEqual(stepMs(&r, c, at: 1000), 330, accuracy: 1)
    }

    func testAGatherDuringAKnockOrASlideLandsAndWalksOnWithTheHeldKey() {
        let land = TilePoint(x: 5, y: 26)
        // mid knock: the landing is at 530, the stun runs till 800
        var k = R(start: TilePoint(x: 5, y: 32))
        k.press(.up)
        k.bumped(.down, tiles: 3, stun: 800, at: 0)
        run(&k, grass(), 0, 30)
        XCTAssertTrue(k.isMoving)
        k.gathered(to: land, at: 30)
        let kEnd = 30 + R.gatherMs(from: TilePoint(x: 5, y: 32), to: land)
        run(&k, grass(), 30, kEnd)
        XCTAssertEqual(k.tile, land)
        XCTAssertFalse(k.isMoving)
        run(&k, grass(), kEnd, 800 + 250)                                            // walks once the stun is over
        XCTAssertLessThan(k.tile.y, land.y)
        // mid ice slide
        var s = R(start: TilePoint(x: 5, y: 37))
        s.press(.up)
        run(&s, ice(), 0, 300)
        XCTAssertTrue(s.isMoving)
        s.gathered(to: land, at: 300)
        let sEnd = 300 + R.gatherMs(from: TilePoint(x: 5, y: 37), to: land)
        run(&s, ice(), 300, sEnd)
        XCTAssertEqual(s.tile, land)
        run(&s, ice(), sEnd, sEnd + 250)
        XCTAssertLessThan(s.tile.y, land.y)
        // swimming
        var w = R(start: TilePoint(x: 0, y: 10))
        w.press(.up)
        run(&w, water(), 0, 100)
        w.gathered(to: TilePoint(x: 0, y: 17), at: 100)
        run(&w, water(), 100, 600)
        XCTAssertEqual(w.tile, TilePoint(x: 0, y: 17))
        run(&w, water(), 600, 900)
        XCTAssertLessThan(w.tile.y, 17)
        // stunned: the stun runs on and walking follows it
        var u = R(start: TilePoint(x: 5, y: 32))
        u.press(.up)
        run(&u, grass(), 0, 100)
        u.stopped(for: 1500, at: 100)                                                  // until 1600
        u.gathered(to: land, at: 100)                                                  // lands at 600
        run(&u, grass(), 100, 1500)
        XCTAssertEqual(u.tile, land)
        run(&u, grass(), 1500, 1600)
        XCTAssertEqual(u.tile, land)
        run(&u, grass(), 1600, 2100)
        XCTAssertLessThan(u.tile.y, land.y)
    }
}
