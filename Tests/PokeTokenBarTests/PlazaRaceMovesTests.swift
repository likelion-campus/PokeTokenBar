import XCTest
@testable import PokeTokenBar

final class PlazaRaceMovesTests: XCTestCase {
    // grass 8..<21, band 21..<24, dirt 24..<37, stone 40..<53 is section 4 (rows 40...)
    private func bare() -> PlazaRaceCourse { .bare(floors: [.grass, .grass, .grass, .grass, .grass]) }
    private func tile(_ x: Int, _ y: Int) -> TilePoint { TilePoint(x: x, y: y) }
    private func rival(_ id: String, _ x: Int, _ y: Int, protected: Bool = false, finishMs: Int? = nil) -> PlazaRaceField.Rival {
        .init(id: id, tile: tile(x, y), drawn: tile(x, y), stunned: false, protected: protected, away: false, finishMs: finishMs)
    }
    private func field(_ r: PlazaRaceField.Rival...) -> PlazaRaceField { PlazaRaceField(rivals: r) }
    private func closedGate(_ c: inout PlazaRaceCourse, row: Int) {
        c.gates = [PlazaRaceCourse.Gate(row: row, phase: 0, openings: Array(repeating: [], count: 8))]
    }

    func testATackleHitsTheRunnerAheadWithMyStage() {
        let s = PlazaRaceMoves.tackle(game: "g", round: 1, me: tile(5, 40), facing: .up, stage: 2, field: field(rival("a", 5, 39)))
        XCTAssertEqual(s?.target, "a")
        XCTAssertEqual(s?.direction, .up)
        XCTAssertEqual(s?.tiles, 2)
        XCTAssertEqual(s?.action, .tackle)
        XCTAssertEqual(s?.tile, tile(5, 40))
        let side = PlazaRaceMoves.tackle(game: "g", round: 1, me: tile(5, 40), facing: .up, stage: 1, field: field(rival("a", 4, 40)))
        XCTAssertEqual(side?.direction, .left)
    }

    func testNoTackleWithNobodyTouching() {
        XCTAssertNil(PlazaRaceMoves.tackle(game: "g", round: 1, me: tile(5, 40), facing: .up, stage: 1, field: field(rival("a", 5, 35))))
        XCTAssertNil(PlazaRaceMoves.tackle(game: "g", round: 1, me: tile(5, 40), facing: .up, stage: 1,
                                           field: field(rival("a", 5, 39, protected: true), rival("b", 5, 38, finishMs: 1))))
    }

    func testAPullFromWaterTakesTheRunnerOnTheBankAndStepsBackForMyTile() {
        var c = bare()
        c.pits = [tile(5, 40), tile(5, 41)]
        let r = PlazaRaceMoves.pull(game: "g", round: 2, me: tile(5, 40), facing: .up, field: field(rival("a", 5, 39)), course: c, ms: 0)
        XCTAssertEqual(r?.signal.action, .pull)
        XCTAssertEqual(r?.signal.target, "a")
        XCTAssertEqual(r?.signal.direction, .down)
        XCTAssertEqual(r?.signal.tiles, 1)
        XCTAssertEqual(r?.stepBack, .down)
        XCTAssertNil(PlazaRaceMoves.pull(game: "g", round: 2, me: tile(5, 45), facing: .up, field: field(rival("a", 5, 44)), course: c, ms: 0))
    }

    func testAThrowHitsTheFirstRunnerInTenTilesAndStopsAtARockOrAClosedDoor() {
        var c = bare()
        let both = field(rival("front", 5, 35), rival("back", 5, 32))
        let hit = PlazaRaceMoves.throwBall(game: "g", round: 1, me: tile(5, 40), facing: .up, stage: 3, field: both, course: c, ms: 0)
        XCTAssertEqual(hit?.signal?.target, "front")
        XCTAssertEqual(hit?.signal?.action, .hit)
        XCTAssertEqual(hit?.signal?.direction, .up)
        XCTAssertEqual(hit?.signal?.tiles, 3)
        XCTAssertEqual(hit?.shot.endTile, tile(5, 35))
        let far = PlazaRaceMoves.throwBall(game: "g", round: 1, me: tile(5, 40), facing: .up, stage: 1, field: field(rival("z", 5, 28)), course: c, ms: 0)
        XCTAssertNil(far?.signal)
        XCTAssertEqual(far?.shot.endTile, tile(5, 30))
        c.rocks = [tile(5, 37)]
        let rock = PlazaRaceMoves.throwBall(game: "g", round: 1, me: tile(5, 40), facing: .up, stage: 1, field: both, course: c, ms: 0)
        XCTAssertNil(rock?.signal)
        XCTAssertEqual(rock?.shot.endTile, tile(5, 38))
        var d = bare()
        closedGate(&d, row: 37)
        let door = PlazaRaceMoves.throwBall(game: "g", round: 1, me: tile(2, 40), facing: .up, stage: 1, field: field(rival("a", 2, 35)), course: d, ms: 0)
        XCTAssertNil(door?.signal)
        XCTAssertEqual(door?.shot.endTile, tile(2, 38))
    }

    func testAnOvertakePicksAheadThenFacingThenLeftThenRight() {
        let c = bare()
        func pick(_ f: PlazaRaceField, facing: PlazaDirection = .up) -> String? {
            PlazaRaceMoves.overtake(game: "g", round: 1, me: tile(5, 40), facing: facing, field: f, course: c, ms: 0)?.target
        }
        let ahead = rival("ahead", 5, 39), left = rival("left", 4, 40), right = rival("right", 6, 40)
        XCTAssertEqual(pick(field(right, left, ahead), facing: .right), "ahead")
        XCTAssertEqual(pick(field(right, left), facing: .right), "right")
        XCTAssertEqual(pick(field(right, left), facing: .left), "left")
        XCTAssertEqual(pick(field(right, left), facing: .up), "left")
        XCTAssertEqual(pick(field(right), facing: .up), "right")
        XCTAssertNil(pick(field(), facing: .up))
    }

    func testNoOvertakeWhenAheadIsBlockedClosedOrTakenBySomeoneElse() {
        var c = bare()
        let side = field(rival("r", 6, 40))
        XCTAssertNotNil(PlazaRaceMoves.overtake(game: "g", round: 1, me: tile(5, 40), facing: .up, field: side, course: c, ms: 0))
        c.rocks = [tile(5, 39)]
        XCTAssertNil(PlazaRaceMoves.overtake(game: "g", round: 1, me: tile(5, 40), facing: .up, field: side, course: c, ms: 0))
        var d = bare()
        closedGate(&d, row: 39)
        XCTAssertNil(PlazaRaceMoves.overtake(game: "g", round: 1, me: tile(2, 40), facing: .up, field: field(rival("r", 3, 40)), course: d, ms: 0))
        // someone else on the tile ahead (protected, so not a target)
        let taken = field(rival("r", 6, 40), rival("p", 5, 39, protected: true))
        XCTAssertNil(PlazaRaceMoves.overtake(game: "g", round: 1, me: tile(5, 40), facing: .up, field: taken, course: bare(), ms: 0))
    }

    func testASignalOutOfBoundsIsDropped() {
        let ok = PlazaRaceSignal(game: "g", round: 1, action: .tackle, target: "a", direction: .up, tiles: 2, tile: tile(5, 40))
        XCTAssertEqual(PlazaRaceSignal.accepted(ok), ok)
        XCTAssertNil(PlazaRaceSignal.accepted(nil))
        let long = String(repeating: "x", count: 65)
        var bad: [PlazaRaceSignal] = []
        for edit in [{ (s: inout PlazaRaceSignal) in s.game = "" }, { $0.game = long },
                     { $0.round = 0 }, { $0.round = 4 }, { $0.target = long }, { $0.target = nil },
                     { $0.tiles = 0 }, { $0.tiles = 4 }, { $0.tiles = nil },
                     { $0.tile = TilePoint(x: 14, y: 40) }, { $0.tile = TilePoint(x: -1, y: 40) },
                     { $0.tile = TilePoint(x: 5, y: PlazaRace.maxRows) }, { $0.direction = nil }] as [(inout PlazaRaceSignal) -> Void] {
            var s = ok
            edit(&s)
            bad.append(s)
        }
        for s in bad { XCTAssertNil(PlazaRaceSignal.accepted(s), "\(s)") }
        let over = PlazaRaceSignal(game: "g", round: 3, action: .overtake, target: "a", direction: nil, tiles: nil, tile: tile(13, 93))
        XCTAssertEqual(PlazaRaceSignal.accepted(over), over)
        var noTarget = over
        noTarget.target = nil
        XCTAssertNil(PlazaRaceSignal.accepted(noTarget))
    }

    func testThePlazasAimAndTraceAreUnchanged() {
        // The map-based and closure-based versions agree.
        let bodies = ["a": PlazaBody(foot: tile(5, 35), size: 1)]
        let viaClosure = PlazaSnowball.aim(from: tile(5, 40), facing: .up, bodies: bodies, blocks: { _ in false })
        XCTAssertEqual(viaClosure?.end, .actor(id: "a", tile: tile(5, 35)))
        let t = PlazaSnowball.trace(thrower: tile(5, 40), target: bodies["a"]!, direction: .up, blocks: { $0 == tile(5, 37) })
        XCTAssertNil(t.hit)
        XCTAssertTrue(t.blocked)
    }
}
