import XCTest
@testable import PokeTokenBar

final class PlazaRaceCourseTests: XCTestCase {
    private let seeds: [UInt64] = (0..<2000).map { UInt64($0) &* 0x9E37_79B9 }

    func testTheSameSeedAndRoundMakeTheSameCourse() {
        XCTAssertEqual(PlazaRaceCourse.make(seed: 7, round: 1), .make(seed: 7, round: 1))
        XCTAssertNotEqual(PlazaRaceCourse.make(seed: 7, round: 1), .make(seed: 7, round: 2))
        XCTAssertNotEqual(PlazaRaceCourse.make(seed: 7, round: 1), .make(seed: 8, round: 1))
    }

    func testANegativeRoundMakesACourseWithoutTrapping() {
        XCTAssertTrue(PlazaRaceCourse.make(seed: 7, round: -1).isRunnable)
        XCTAssertTrue(PlazaRaceCourse.make(seed: 7, round: Int.min).isRunnable)
    }

    func testFiveDifferentFloorsAndTheRightLength() {
        for s in seeds.prefix(300) {
            let c = PlazaRaceCourse.make(seed: s, round: 1)
            XCTAssertEqual(Set(c.sections.map(\.floor)).count, 5)
            XCTAssertEqual(c.rows, c.sections.contains { $0.floor == .water } ? 92 : 94)
            XCTAssertEqual(c.startRow, c.rows - 6)
            XCTAssertEqual(c.boxRows.count, 4)
        }
    }

    func testEveryFloorCarriesOnlyItsOwnObstacles() {
        let allowed: [PlazaRaceCourse.Floor: Set<PlazaRaceCourse.Obstacle>] = [
            .grass: [.hedge, .rock, .log, .gate, .cannon], .dirt: [.log, .pit, .cannon, .hedge],
            .stone: [.cannon, .pit, .log, .gate, .rock], .brick: [.pit, .cannon, .gate, .log], .ice: [.rock, .cannon], .water: [.bridge]]
        for s in seeds.prefix(300) {
            for x in PlazaRaceCourse.make(seed: s, round: 1).sections {
                XCTAssertTrue(Set(x.obstacles).isSubset(of: allowed[x.floor]!), "\(x)")
                XCTAssertEqual(x.obstacles.count, x.floor == .water ? 1 : 2)
            }
        }
    }

    func testEveryCourseCanBeFinishedAndItsBoxRowsAreClear() {
        for s in seeds {
            let c = PlazaRaceCourse.make(seed: s, round: 1)
            XCTAssertTrue(c.isRunnable, "seed \(s)")
            for y in c.boxRows { for x in 0..<14 { XCTAssertFalse(c.blocks(TilePoint(x: x, y: y)) || c.isSoft(TilePoint(x: x, y: y))) } }
        }
    }

    func testASealedRowCannotBeFinished() {
        var c = PlazaRaceCourse.make(seed: 1, round: 1)
        c.rocks.formUnion((0..<14).map { TilePoint(x: $0, y: c.startRow - 2) })
        XCTAssertFalse(c.isRunnable)
    }

    /// A pocket of ice a runner can slide into and never leave: reachable, but the finish is not reachable from it.
    func testAnIceTrapCannotBeFinished() {
        XCTAssertFalse(PlazaRaceTestCourses.iceTrap().isRunnable)
        XCTAssertTrue(PlazaRaceTestCourses.iceTrap(open: true).isRunnable)
    }

    /// Knocks, rivals and swaps can leave a runner on any ice tile, not only the ones it can walk to.
    func testAnIcePocketNoWalkReachesStillFailsTheCheck() {
        let c = PlazaRaceTestCourses.iceHiddenPocket(), y = PlazaRaceTestCourses.iceTrapRow(c)
        XCTAssertFalse(c.finishable().contains(TilePoint(x: 0, y: y)))
        XCTAssertFalse(c.isRunnable)
    }

    func testWaterAndPitsAreSwumThroughAndDecksAreNot() {
        let c = seeds.lazy.map { PlazaRaceCourse.make(seed: $0, round: 1) }.first { !$0.bridges.isEmpty && !$0.pits.isEmpty }!
        let b = c.bridges[0], y = b.rows.lowerBound
        XCTAssertTrue(c.isDeck(TilePoint(x: b.wood, y: y))); XCTAssertFalse(c.isSoft(TilePoint(x: b.wood, y: y)))
        for x in b.stone..<b.stone + 3 { XCTAssertTrue(c.isDeck(TilePoint(x: x, y: y))) }
        XCTAssertTrue(c.isSoft(c.pits.first!)); XCTAssertFalse(c.blocks(c.pits.first!))
    }

    func testBareCoursesAreRunnable() {
        XCTAssertTrue(PlazaRaceCourse.bare(floors: [.grass, .dirt, .stone, .brick, .ice]).isRunnable)
        XCTAssertTrue(PlazaRaceCourse.bare(floors: [.water, .grass, .dirt, .stone, .ice]).isRunnable)
    }

    func testASectionHoldsOneGateAtMostAndNeverInItsLastSlot() {
        for s in seeds {
            let c = PlazaRaceCourse.make(seed: s, round: 1)
            for x in c.sections {
                let gates = c.gates.filter { x.rows.contains($0.row) }
                XCTAssertLessThanOrEqual(gates.count, 1, "seed \(s)")
                for g in gates { XCTAssertLessThan(g.row, x.rows.lowerBound + 10, "seed \(s): a gate in the last slot") }
            }
        }
    }

    func testEverySectionPlacesBothOfItsObstacles() {
        for s in seeds {
            let c = PlazaRaceCourse.make(seed: s, round: 1)
            for x in c.sections {
                for o in x.obstacles {
                    let placed: Bool
                    switch o {
                    case .hedge: placed = c.hedges.contains { x.rows.contains($0.y) }
                    case .rock: placed = c.rocks.contains { x.rows.contains($0.y) }
                    case .pit: placed = c.pits.contains { x.rows.contains($0.y) }
                    case .cannon: placed = c.cannons.contains { x.rows.contains($0.tile.y) }
                    case .gate: placed = c.gates.contains { x.rows.contains($0.row) }
                    case .log: placed = c.logHills.contains { $0.rows == x.rows }
                    case .bridge: placed = c.bridges.contains { x.rows.contains($0.rows.lowerBound) }
                    }
                    XCTAssertTrue(placed, "seed \(s): \(o) in \(x.floor)")
                }
            }
        }
    }

    func testALogWaveCoversExactlyTheColumnsOutsideItsGap() {
        for gap in [0, 3, 6, 9] {
            let logs = PlazaRaceCourse.logColumns(gap: gap)
            XCTAssertEqual(logs.count, 3, "gap \(gap)")
            let covered = logs.flatMap { $0..<$0 + 3 }
            XCTAssertEqual(covered.sorted(), Array(0..<14).filter { !(gap..<gap + 5).contains($0) }, "gap \(gap)")
        }
        XCTAssertEqual(PlazaRaceCourse.logColumns(gap: 3), [0, 8, 11])
    }

    /// Pinned so the Mac and Windows make the same course. IF THIS FAILS, players on different versions would run different courses:
    /// once the game has shipped, a change here needs a new `PlazaGameKind` raw value (spec §10).
    func testPinnedCourses() {
        let pinned: [(UInt64, Int, String)] = [
            (1, 1, "52c2cc3333660c40686e2c1cc9611f3551bde468d2d2ab01d936ea747fb14e14"), (1, 2, "3f98ab2f06b19b7097b4128f3354b7add6c9cc96d78043c774c624a8d9dbabd7"), (0xDEAD_BEEF, 3, "fd941896e3acfc6a4c7a35d7101c39615d0c55c78b3cc92cd9da218b5d58198b"),
        ]
        for (seed, round, hash) in pinned {
            let text = Self.text(.make(seed: seed, round: round))
            XCTAssertEqual(PlazaParityGoldens.sha256Hex(Array(text.utf8)), hash, "seed \(seed) round \(round)\n\(text)")
        }
    }

    // MARK: helpers

    /// One character per tile per row, then every cannon, gate and log hill, so a failure can be read.
    private static func text(_ c: PlazaRaceCourse) -> String {
        let floorChar: [PlazaRaceCourse.Floor: Character] = [.grass: ".", .dirt: ",", .stone: ":", .brick: "#", .ice: "i", .water: "~"]
        var out = ""
        for y in 0..<c.rows {
            for x in 0..<14 {
                let p = TilePoint(x: x, y: y)
                if c.hedges.contains(p) { out.append("H") }
                else if c.rocks.contains(p) { out.append("R") }
                else if c.cannons.contains(where: { $0.tile == p }) { out.append("C") }
                else if c.blocks(p) { out.append("G") }
                else if c.pits.contains(p) { out.append("O") }
                else if c.isDeck(p) { out.append("=") }
                else { out.append(floorChar[c.floor(at: p)]!) }
            }
            out.append("\n")
        }
        for k in c.cannons { out += "cannon \(k.tile.x),\(k.tile.y) \(k.direction) \(k.phase)\n" }
        for g in c.gates { out += "gate \(g.row) \(g.phase) \(g.openings.map { $0.sorted().map(String.init).joined() })\n" }
        for h in c.logHills { out += "logs \(h.rows) \(h.phase) \(h.gaps)\n" }
        for b in c.bridges { out += "bridge \(b.rows) \(b.wood) \(b.stone)\n" }
        return out
    }

    func testFinishableHoldsEveryTileTheStartCanReach() {
        for s in seeds.prefix(200) {
            let c = PlazaRaceCourse.make(seed: s, round: 1), f = c.finishable()
            for x in 0..<PlazaRace.columns { XCTAssertTrue(f.contains(TilePoint(x: x, y: c.startRow)), "seed \(s) start column \(x)") }
            XCTAssertFalse(f.contains(where: { c.blocks($0) }), "seed \(s): a blocked tile")
        }
    }

    func testAnIceTrapsPocketIsNotFinishable() {
        let trap = PlazaRaceTestCourses.iceTrap(), y = PlazaRaceTestCourses.iceTrapRow(trap)
        let f = trap.finishable()
        XCTAssertFalse(f.contains(TilePoint(x: 0, y: y)))
        XCTAssertFalse(f.contains(TilePoint(x: 9, y: y)))
        XCTAssertTrue(f.contains(TilePoint(x: 5, y: trap.startRow)))
        let open = PlazaRaceTestCourses.iceTrap(open: true).finishable()
        XCTAssertTrue(open.contains(TilePoint(x: 0, y: y)))
    }
}
