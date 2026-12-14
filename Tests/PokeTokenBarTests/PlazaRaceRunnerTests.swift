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

    func testNothingMovesAFinishedRunner() {
        var r = R(start: TilePoint(x: 5, y: 10))
        r.press(.up)
        run(&r, grass(), 0, 600)
        XCTAssertNotNil(r.finishedAt)
        let t = r.tile
        r.bumped(.down, tiles: 3, stun: 1000, at: 700)
        r.jump(at: 700)
        r.stepBack(.down)
        run(&r, grass(), 700, 2000)
        XCTAssertEqual(r.tile, t)
        XCTAssertFalse(r.isStunned(at: 800))
        XCTAssertFalse(r.isAirborne(at: 750), "a finished runner does not jump")
    }

    // MARK: jump (race rework §5.7)

    func testTheJumpRestIsThreeHundredMs() {
        XCTAssertEqual(PlazaRace.jumpTime, 360)
        XCTAssertEqual(PlazaRace.jumpRest, 300)
    }

    func testAJumpLastsThreeHundredSixtyMsThenRestsThreeHundred() {
        var r = R(start: TilePoint(x: 5, y: 15))
        r.advance(from: -1, to: 0, course: grass())
        XCTAssertFalse(r.isAirborne(at: 999))
        XCTAssertTrue(r.jump(at: 1000))
        XCTAssertTrue(r.isAirborne(at: 1000))
        XCTAssertTrue(r.isAirborne(at: 1359))
        XCTAssertFalse(r.isAirborne(at: 1360))
        XCTAssertFalse(r.jump(at: 1100), "airborne")
        XCTAssertFalse(r.jump(at: 1500), "resting")
        XCTAssertFalse(r.isAirborne(at: 1500), "a refused jump changes nothing")
        XCTAssertFalse(r.jump(at: 1659))
        XCTAssertTrue(r.jump(at: 1660))
        XCTAssertTrue(r.isAirborne(at: 1700))
    }

    func testNoJumpWhileSwimmingStunnedKnockedGatheredOrFinished() {
        // Swimming: water rows 8..<19, the start tile (0, 10) is soft.
        var swim = R(start: TilePoint(x: 0, y: 10))
        swim.advance(from: -1, to: 16, course: water())
        XCTAssertFalse(swim.jump(at: 16), "swimming")
        // Stunned.
        var stunned = R(start: TilePoint(x: 5, y: 30))
        stunned.advance(from: -1, to: 0, course: grass())
        stunned.bumped(.left, tiles: 1, stun: 1000, at: 100)
        XCTAssertFalse(stunned.jump(at: 600), "stunned")
        // Knocked: a long knock is still going though the stun is short.
        var knocked = R(start: TilePoint(x: 5, y: 30))
        knocked.advance(from: -1, to: 0, course: grass())
        knocked.bumped(.left, tiles: 3, stun: 10, at: 100)
        knocked.advance(from: 100, to: 120, course: grass())
        XCTAssertFalse(knocked.isStunned(at: 120))
        XCTAssertFalse(knocked.jump(at: 120), "knocked")
        // Gathered.
        var gathered = R(start: TilePoint(x: 5, y: 30))
        gathered.advance(from: -1, to: 0, course: grass())
        gathered.gathered(to: TilePoint(x: 5, y: 20), at: 100)
        XCTAssertFalse(gathered.jump(at: 200), "gathered")
        // Finished.
        var done = R(start: TilePoint(x: 5, y: 10))
        done.press(.up)
        run(&done, grass(), 0, 600)
        XCTAssertNotNil(done.finishedAt)
        XCTAssertFalse(done.jump(at: 700), "finished")
        XCTAssertFalse(done.isAirborne(at: 710))
        // Control: the same runner on land, standing, does jump.
        var land = R(start: TilePoint(x: 5, y: 30))
        land.advance(from: -1, to: 0, course: grass())
        XCTAssertTrue(land.jump(at: 100))
    }

    func testTheWalkGoesOnDuringAJump() {
        var plain = R(start: TilePoint(x: 5, y: 30)), jumper = R(start: TilePoint(x: 5, y: 30))
        plain.press(.up); jumper.press(.up)
        run(&plain, grass(), 0, 16); run(&jumper, grass(), 0, 16)
        XCTAssertTrue(jumper.jump(at: 16))
        run(&plain, grass(), 16, 600); run(&jumper, grass(), 16, 600)
        XCTAssertEqual(jumper.tile, plain.tile)
        XCTAssertEqual(jumper.foot.y, plain.foot.y, accuracy: 0.0001)
        XCTAssertGreaterThanOrEqual(30 - jumper.tile.y, 2)
    }

    /// A hill of waves (gap in columns 3...7): the ms the next wave after `after` reaches row `y` (its top gets there).
    private func hillCourse() -> PlazaRaceCourse {
        var c = grass()
        c.logHills = [.init(rows: 8..<21, phase: 0, gaps: Array(repeating: 3, count: 8))]
        return c
    }

    private func contact(_ c: PlazaRaceCourse, row y: Int, after: Int) -> Int {
        (after...after + 6000).first { ms in PlazaRaceHazards.logs(c.logHills[0], at: ms).contains { $0.y >= Double(y) && $0.y < Double(y) + 1 } }!
    }

    /// A runner on (0, 14) standing, started, brought to `ms` without being touched by the waves before.
    private func standing(_ c: PlazaRaceCourse, until ms: Int) -> R {
        var r = R(start: TilePoint(x: 0, y: 14))
        r.advance(from: -1, to: 0, course: c)
        r.advance(from: 0, to: ms, course: c)
        XCTAssertFalse(r.isStunned(at: ms))
        return r
    }

    func testAJumpClearsAHillLogThatReachesMeInTheAir() {
        let c = hillCourse()
        let tc = contact(c, row: 14, after: 3800)
        XCTAssertEqual(tc, 4715)
        var r = standing(c, until: tc - 300)
        run(&r, c, tc - 300, tc - 200)
        XCTAssertTrue(r.jump(at: tc - 200))
        // Landed at tc + 160, while the same wave is on my row until tc + 284: remembered as cleared, so no knock when I land.
        for t in stride(from: tc - 200, to: tc + 600, by: 16) {
            r.advance(from: t, to: t + 16, course: c)
            XCTAssertFalse(r.isStunned(at: t + 16), "knocked at \(t + 16 - tc) after the contact")
        }
        XCTAssertEqual(r.tile, TilePoint(x: 0, y: 14))
        // Control: the same without the jump is knocked at about the contact.
        var hit = standing(c, until: tc - 300)
        run(&hit, c, tc - 300, tc + 32)
        XCTAssertTrue(hit.isStunned(at: tc + 32))
    }

    func testAJumpTooEarlyLandsBeforeTheLogAndIsHit() {
        let c = hillCourse()
        let tc = contact(c, row: 14, after: 3800)
        var r = standing(c, until: tc - 500)
        run(&r, c, tc - 500, tc - 400)
        XCTAssertTrue(r.jump(at: tc - 400))
        XCTAssertFalse(r.isAirborne(at: tc - 40 + 1), "landed at tc - 40")
        run(&r, c, tc - 400, tc + 32)
        XCTAssertTrue(r.isStunned(at: tc + 32))
    }

    func testAClearedWaveDoesNotHitAfterTheLanding() {
        let c = hillCourse()
        let tc = contact(c, row: 14, after: 3800)
        var r = standing(c, until: tc - 100)
        run(&r, c, tc - 100, tc - 20)
        XCTAssertTrue(r.jump(at: tc - 20))
        for t in stride(from: tc - 20, to: tc + 900, by: 16) {
            r.advance(from: t, to: t + 16, course: c)
            XCTAssertFalse(r.isStunned(at: t + 16), "\(t + 16 - tc)")
        }
    }

    func testAJumpOnlyClearsTheWaveItMetTheNextOneStillHits() {
        let c = hillCourse()
        let tc = contact(c, row: 14, after: 3800)
        var r = standing(c, until: tc - 300)
        run(&r, c, tc - 300, tc - 200)
        r.jump(at: tc - 200)
        run(&r, c, tc - 200, tc + PlazaRace.logEvery - 100)
        XCTAssertFalse(r.isStunned(at: tc + PlazaRace.logEvery - 100))
        run(&r, c, tc + PlazaRace.logEvery - 100, tc + PlazaRace.logEvery + 32)
        XCTAssertTrue(r.isStunned(at: tc + PlazaRace.logEvery + 32), "the following wave, met on the ground")
    }

    /// The contact, not the frame's end, decides: a jump pressed after the contact within the same frame is too late.
    func testAJumpPressedAfterTheContactInTheSameFrameStillGetsKnocked() {
        let c = hillCourse()
        let tc = contact(c, row: 14, after: 3800)
        var r = standing(c, until: tc - 100)
        run(&r, c, tc - 100, tc - 8)
        XCTAssertTrue(r.jump(at: tc + 4))
        r.advance(from: tc - 8, to: tc + 8, course: c)
        XCTAssertTrue(r.isStunned(at: tc + 8), "airborne at the frame's end, but not at the contact")
    }

    /// Airborne at the contact, landing later in the same frame: cleared, and the wave stays cleared afterwards.
    func testAJumpAirborneAtTheContactThatLandsInTheSameFrameClears() {
        let c = hillCourse()
        let tc = contact(c, row: 14, after: 3800)
        var r = standing(c, until: tc - 400)
        run(&r, c, tc - 400, tc - 350)
        XCTAssertTrue(r.jump(at: tc - 350))          // in the air until tc + 10
        run(&r, c, tc - 350, tc - 20)
        r.advance(from: tc - 20, to: tc + 20, course: c)
        XCTAssertFalse(r.isAirborne(at: tc + 20))
        XCTAssertFalse(r.isStunned(at: tc + 20), "airborne at the contact, grounded at the frame's end")
        run(&r, c, tc + 20, tc + 600)
        XCTAssertFalse(r.isStunned(at: tc + 600))
    }

    /// On the last row of a hill a wave leaves exactly when its overlap ends: a cleared wave must not be forgotten by a frame whose end
    /// is past the leave but whose window still holds the tail of the overlap.
    func testAClearedWaveIsNotForgottenByAFrameStraddlingItsLeaveTimeOnTheLastRow() {
        let c = hillCourse()                       // rows 8..<21: the last row is 20
        let hill = c.logHills[0]
        let wave = PlazaRaceHazards.LogWave(hill: 0, wave: 1)
        let tail = TilePoint(x: 0, y: 20)
        // The wave overlaps row 20 from 6429 to 6714 and leaves at 6715.
        let from = 6429
        XCTAssertTrue(PlazaRaceHazards.hasLeft(wave, course: c, at: 6715))
        XCTAssertFalse(PlazaRaceHazards.hasLeft(wave, course: c, at: 6714))
        XCTAssertNotNil(PlazaRaceHazards.hit(c, tile: tail, from: 6700, to: 6730), "the tail of the overlap is found by that window")
        var r = R(start: tail)
        r.advance(from: -1, to: 0, course: c)
        r.advance(from: 0, to: from - 300, course: c)
        XCTAssertFalse(r.isStunned(at: from - 300))
        XCTAssertTrue(r.jump(at: from - 300))      // in the air until from + 60
        run(&r, c, from - 300, 6700)
        XCTAssertFalse(r.isStunned(at: 6700))
        r.advance(from: 6700, to: 6730, course: c)  // one frame across the leave time (6715)
        XCTAssertFalse(r.isStunned(at: 6730), "cleared at the contact, so not knocked by its tail")
        XCTAssertEqual(hill.rows, 8..<21)
    }

    func testAJumpClearsABigLogAndReturnsItSoTheCallerSpendsIt() {
        // From (6, 40) at 1000 the log's top is on row 42 and reaches row 45 about 1500...1667.
        var rolls = [PlazaRaceHazards.bigLog(from: TilePoint(x: 6, y: 40), at: 1000)]
        let log = rolls[0]
        var r = R(start: TilePoint(x: 6, y: 45))
        XCTAssertTrue(drive(&r, grass(), 0, 1400, rolls: &rolls).isEmpty)
        XCTAssertTrue(r.jump(at: 1400))
        XCTAssertEqual(drive(&r, grass(), 1400, 3000, rolls: &rolls), [log], "returned though it knocked nobody")
        XCTAssertFalse(r.isStunned(at: 1700))
        XCTAssertEqual(r.tile, TilePoint(x: 6, y: 45))
        XCTAssertTrue(rolls.isEmpty)
        // Control: the same log without a jump knocks.
        var again = [log], ground = R(start: TilePoint(x: 6, y: 45))
        drive(&ground, grass(), 0, 1700, rolls: &again)
        XCTAssertTrue(ground.isStunned(at: 1700))
    }

    func testABallIsNotJumpable() {
        var c = grass()
        c.cannons = [.init(tile: TilePoint(x: 0, y: 30), direction: .right, phase: 0)]
        // The ball reaches column 8 at 1000 ms (8 tiles a second from the centre of column 0, 0.5 + 7.5 -> column 8).
        let ms = (900...1100).first { PlazaRaceHazards.hit(c, tile: TilePoint(x: 8, y: 30), from: $0 - 1, to: $0) != nil }!
        var r = R(start: TilePoint(x: 8, y: 30))
        r.advance(from: -1, to: 0, course: c)
        r.advance(from: 0, to: ms - 100, course: c)
        XCTAssertTrue(r.jump(at: ms - 100))
        run(&r, c, ms - 100, ms + 32)
        XCTAssertTrue(r.isAirborne(at: ms), "still in the air")
        XCTAssertTrue(r.isStunned(at: ms + 32), "a cannon ball knocks a runner in the air")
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

    func testNoItemAffectsAFinishedRunner() {
        var r = R(start: TilePoint(x: 5, y: 10))
        r.press(.up)
        run(&r, grass(), 0, 600)
        XCTAssertNotNil(r.finishedAt)
        let t = r.tile
        XCTAssertFalse(r.bombed(at: 700))
        r.slowed(at: 700)
        r.gathered(to: TilePoint(x: 1, y: 20), at: 700)
        run(&r, grass(), 700, 5000)
        XCTAssertEqual(r.tile, t)
        XCTAssertNil(r.bombFuseEnd)
        XCTAssertNil(r.blastedAt)
        XCTAssertFalse(r.isSlowed(at: 800))
        XCTAssertFalse(r.isGathering(at: 800))
        XCTAssertFalse(r.isStunned(at: 800))
        XCTAssertFalse(r.isProtected(at: 800))
    }

    /// Feeds `advance` the way the scene does: every roll that hits is spent (removed) by the caller. Returns the rolls that hit, in order.
    @discardableResult
    private func drive(_ r: inout R, _ c: PlazaRaceCourse, _ a: Int, _ b: Int, rolls: inout [PlazaRaceHazards.Roll], frame: Int = 16) -> [PlazaRaceHazards.Roll] {
        var hits: [PlazaRaceHazards.Roll] = []
        var t = a
        while t < b {
            let n = min(t + frame, b)
            if let hit = r.advance(from: t, to: n, course: c, rolls: rolls) { hits.append(hit); rolls.removeAll { $0 == hit } }
            t = n
        }
        return hits
    }

    func testABigLogKnocksMeThreeDownAndStopsMeLikeACourseLog() {
        // From (6, 40) at 1000 the log's top is on row 42 and reaches row 45 about 1500...1667.
        var rolls = [PlazaRaceHazards.bigLog(from: TilePoint(x: 6, y: 40), at: 1000)]
        let log = rolls[0]
        var r = R(start: TilePoint(x: 6, y: 45))
        XCTAssertEqual(drive(&r, grass(), 0, 1700, rolls: &rolls), [log], "the roll that hit is returned")
        XCTAssertTrue(r.isStunned(at: 1700))
        XCTAssertTrue(r.isProtected(at: 1700))
        XCTAssertFalse(r.isStunned(at: 1700 + PlazaRace.logStun + 20))
        drive(&r, grass(), 1700, 2600, rolls: &rolls)
        XCTAssertEqual(r.tile, TilePoint(x: 6, y: 48))
        // A runner in any column is hit: there is no gap.
        for x in [0, 13] {
            var side = R(start: TilePoint(x: x, y: 45))
            var again = [log]
            XCTAssertEqual(drive(&side, grass(), 0, 1700, rolls: &again), [log], "column \(x)")
        }
    }

    /// Items ignore protection (rework spec §5.3): a runner protected by an earlier hit is knocked by a big log all the same, and the log
    /// hits it once only, because the caller spends it.
    func testABigLogKnocksEvenAProtectedRunnerOnceOnly() {
        var r = R(start: TilePoint(x: 6, y: 45))
        run(&r, grass(), 0, 1000)
        r.bumped(.left, tiles: 1, stun: 100, at: 1000)                                  // protected till 3000, stunned till 1100
        XCTAssertTrue(r.isProtected(at: 2000))
        r.advance(from: 1000, to: 1200, course: grass())
        let at = r.tile
        XCTAssertEqual(at, TilePoint(x: 5, y: 45))
        // The log's top reaches row 45 about 500 ms after it starts: start it at 1800, so it crosses at 2300...2467, inside the protection.
        var rolls = [PlazaRaceHazards.bigLog(from: TilePoint(x: 6, y: 40), at: 1800)]
        let log = rolls[0]
        let hits = drive(&r, grass(), 1200, 2600, rolls: &rolls)
        XCTAssertEqual(hits, [log], "knocked although protected")
        XCTAssertEqual(r.tile, TilePoint(x: 5, y: 48), "three tiles down")
        XCTAssertTrue(r.isStunned(at: 2400))
        XCTAssertFalse(r.isStunned(at: 2300 + PlazaRace.logStun + 100), "0.8 s")
        // The same log goes on down the lane and passes the new tile: spent, so no second knock.
        XCTAssertTrue(rolls.isEmpty)
        let stunEnd = r.isStunned(at: 2900)
        drive(&r, grass(), 2600, 3600, rolls: &rolls)
        XCTAssertEqual(r.tile, TilePoint(x: 5, y: 48))
        XCTAssertEqual(stunEnd, r.isStunned(at: 2900))
        // Left unspent, the same log would hit the runner again where it landed: spending is the caller's job.
        var unspent = R(start: TilePoint(x: 6, y: 45))
        var count = 0
        for t in stride(from: 0, to: 4000, by: 16) where unspent.advance(from: t, to: t + 16, course: grass(), rolls: [log]) != nil { count += 1 }
        XCTAssertGreaterThan(count, 1)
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
        let from = TilePoint(x: 3, y: 100), to = TilePoint(x: 7, y: 60)
        XCTAssertEqual(R.gatherMs(from: from, to: to), 1000)
        var r = R(start: from)
        r.gathered(to: to, at: 1000)
        XCTAssertTrue(r.isGathering(at: 1000))
        XCTAssertTrue(r.isGathering(at: 1999))
        XCTAssertFalse(r.isGathering(at: 2000))
        run(&r, c, 1000, 1000 + 1000 / 2)                                              // 500 of 1000 ms
        let p = Double(1000 / 2) / 1000
        XCTAssertEqual(r.tile, to)
        XCTAssertEqual(r.bodyTile, to)
        XCTAssertEqual(r.foot.x, 3.5 + 4 * p, accuracy: 0.001)
        XCTAssertEqual(r.foot.y, 100.875 - 40 * p, accuracy: 0.001)
        run(&r, c, 1000 + 1000 / 2, 2000 + 300)
        XCTAssertEqual(r.foot, CGPoint(x: 7.5, y: 60.875))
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
        var rolls = [PlazaRaceHazards.bigLog(from: TilePoint(x: 6, y: 40), at: 1000)], more = rolls
        var plain = R(start: TilePoint(x: 6, y: 45)), g = R(start: TilePoint(x: 6, y: 60))
        g.gathered(to: TilePoint(x: 6, y: 45), at: 1400)                               // 500 ms, over the log's pass at 1500...1667
        for t in stride(from: 0, to: 3000, by: 16) {
            if let h = plain.advance(from: t, to: t + 16, course: c, rolls: rolls) { rolls.removeAll { $0 == h } }
            g.advance(from: t, to: t + 16, course: c, rolls: more)
        }
        XCTAssertTrue(plain.isStunned(at: 1800), "the log does reach that tile")
        XCTAssertFalse(g.isStunned(at: 1800))
        XCTAssertEqual(g.tile, TilePoint(x: 6, y: 45))
        XCTAssertFalse(g.isStunned(at: 1900))
    }

    /// Carried from the Task 4 review: nothing finishes a runner on its slide, even one that lands on the finish rows.
    func testAGatherThatLandsAtTheFinishLineFinishesAfterTheSlideNotDuringIt() {
        var r = R(start: TilePoint(x: 5, y: 40))
        run(&r, grass(), 0, 1000)
        let land = TilePoint(x: 5, y: PlazaRace.finishLine)
        r.gathered(to: land, at: 1000)                                                  // 33 tiles: 825 ms, till 1825
        run(&r, grass(), 1000, 1700)
        XCTAssertTrue(r.isGathering(at: 1700))
        XCTAssertNil(r.finishedAt, "no finish check while gathering")
        run(&r, grass(), 1700, 2000)
        XCTAssertFalse(r.isGathering(at: 2000))
        XCTAssertNotNil(r.finishedAt)
        XCTAssertGreaterThanOrEqual(r.finishedAt ?? 0, 1825)
    }

    /// Owner, 2026-12-15: the slide takes a little longer: 40 tiles a second, 0.8 s at least, 1.5 s at most.
    func testGatherTimeIsLongerAndStillCapped() {
        XCTAssertEqual(R.gatherMs(from: TilePoint(x: 3, y: 30), to: TilePoint(x: 3, y: 24)), 800)
        XCTAssertEqual(R.gatherMs(from: TilePoint(x: 3, y: 50), to: TilePoint(x: 3, y: 10)), 1000)
        XCTAssertEqual(R.gatherMs(from: TilePoint(x: 3, y: 130), to: TilePoint(x: 3, y: 30)), 1500)
    }

    func testGatherDurationIsClamped() {
        XCTAssertEqual(R.gatherMs(from: TilePoint(x: 3, y: 30), to: TilePoint(x: 3, y: 25)), 800)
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
        run(&w, water(), 100, 900)                                                    // 7 tiles: the 800 ms floor
        XCTAssertEqual(w.tile, TilePoint(x: 0, y: 17))
        run(&w, water(), 900, 1200)
        XCTAssertLessThan(w.tile.y, 17)
        // stunned: the stun runs on and walking follows it
        var u = R(start: TilePoint(x: 5, y: 32))
        u.press(.up)
        run(&u, grass(), 0, 100)
        u.bumped(.down, tiles: 1, stun: 1500, at: 100)                                // until 1600
        u.gathered(to: land, at: 100)                                                  // lands at 600
        run(&u, grass(), 100, 1500)
        XCTAssertEqual(u.tile, land)
        run(&u, grass(), 1500, 1600)
        XCTAssertEqual(u.tile, land)
        run(&u, grass(), 1600, 2100)
        XCTAssertLessThan(u.tile.y, land.y)
    }
}
