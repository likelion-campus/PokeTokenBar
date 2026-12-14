import XCTest
@testable import PokeTokenBar

final class PlazaRaceCourseTests: XCTestCase {
    private static let seeds: [UInt64] = (0..<2000).map { UInt64($0) &* 0x9E37_79B9 }
    private static let courses = seeds.map { PlazaRaceCourse.make(seed: $0, round: 1) }
    private var seeds: [UInt64] { Self.seeds }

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
        for c in Self.courses.prefix(300) {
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
        for c in Self.courses.prefix(300) {
            for x in c.sections {
                XCTAssertTrue(Set(x.obstacles).isSubset(of: allowed[x.floor]!), "\(x)")
                XCTAssertEqual(x.obstacles.count, x.floor == .water ? 1 : 2)
            }
        }
    }

    func testEveryCourseCanBeFinishedAndItsBoxRowsAreClear() {
        for (s, c) in zip(seeds, Self.courses) {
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
        let c = Self.courses.first { !$0.bridges.isEmpty && !$0.pits.isEmpty }!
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
        for (s, c) in zip(seeds, Self.courses) {
            for x in c.sections {
                let gates = c.gates.filter { x.rows.contains($0.row) }
                XCTAssertLessThanOrEqual(gates.count, 1, "seed \(s)")
                for g in gates { XCTAssertLessThan(g.row, x.rows.lowerBound + 10, "seed \(s): a gate in the last slot") }
            }
        }
    }

    func testEverySectionPlacesBothOfItsObstacles() {
        for (s, c) in zip(seeds, Self.courses) {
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

    /// The way out of an ice section, measured by a plain search written here from the slide rule (not the production solver).
    private static func shortestSlides(_ c: PlazaRaceCourse, _ r: Range<Int>) -> Int? {
        let w = PlazaRace.columns
        func open(_ x: Int, _ y: Int) -> Bool { x >= 0 && x < w && !c.blocks(TilePoint(x: x, y: y)) }
        func slide(_ x: Int, _ y: Int, _ dx: Int, _ dy: Int) -> (Int, Int)? {
            guard open(x + dx, y + dy) else { return nil }
            var (cx, cy) = (x + dx, y + dy)
            while r.contains(cy), open(cx + dx, cy + dy) { cx += dx; cy += dy }
            return (cx, cy)
        }
        var dist: [Int: Int] = [:], queue: [(Int, Int)] = []
        for x in 0..<w { if let e = slide(x, r.upperBound, 0, -1) { if e.1 < r.lowerBound { return 1 }; if r.contains(e.1), dist[e.1 * w + e.0] == nil { dist[e.1 * w + e.0] = 1; queue.append(e) } } }
        var i = 0
        while i < queue.count {
            let (x, y) = queue[i]; i += 1
            for (dx, dy) in [(0, -1), (0, 1), (-1, 0), (1, 0)] {
                guard let e = slide(x, y, dx, dy) else { continue }
                if e.1 < r.lowerBound { return dist[y * w + x]! + 1 }
                if r.contains(e.1), dist[e.1 * w + e.0] == nil { dist[e.1 * w + e.0] = dist[y * w + x]! + 1; queue.append(e) }
            }
        }
        return nil
    }

    func testEveryIceSectionIsAMazeOfFiveToSevenSlides() {
        for (s, c) in zip(seeds, Self.courses) {
            for x in c.sections where x.floor == .ice {
                let rocks = c.rocks.filter { x.rows.contains($0.y) }
                XCTAssertTrue((20...34).contains(rocks.count), "seed \(s): \(rocks.count) rocks")
                let cannonRows = Set(c.cannons.map(\.tile.y).filter { x.rows.contains($0) })
                XCTAssertFalse(rocks.contains { cannonRows.contains($0.y) }, "seed \(s): a rock on a cannon row")
                let n = Self.shortestSlides(c, x.rows)
                XCTAssertTrue((5...7).contains(n ?? 0), "seed \(s): \(String(describing: n)) slides")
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
            (1, 1, "bb0d71774f78716db0d47c7a61edb2c07a905a34d9d166f76514af74feaec0fe"), (1, 2, "2ad1f4639599116d09b7ee3867925282054a07de59c58ed45d4271a49192c612"), (0xDEAD_BEEF, 3, "fd941896e3acfc6a4c7a35d7101c39615d0c55c78b3cc92cd9da218b5d58198b"),
        ]
        for (seed, round, hash) in pinned {
            let text = Self.text(.make(seed: seed, round: round))
            XCTAssertEqual(PlazaParityGoldens.sha256Hex(Array(text.utf8)), hash, "seed \(seed) round \(round)\n\(text)")
        }
    }

    /// One digest over the text of all 2,000 cached courses, because the three single pins above sample too few courses to see a change in a
    /// rarely taken branch of the ice maze (its removal chance, budget and slide limit). IF THIS FAILS, players on different versions would
    /// run different courses: once the game has shipped, a change here needs a new `PlazaGameKind` raw value (spec §10).
    func testPinnedCourseDigest() {
        let hashes = Self.courses.map { PlazaParityGoldens.sha256Hex(Array(Self.text($0).utf8)) }
        XCTAssertEqual(PlazaParityGoldens.sha256Hex(Array(hashes.joined().utf8)), "b368f6d4216fceab00777f432b0526f3d5e3214f4a4cb2652efc3c3aecdd8f1f")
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
        for (s, c) in zip(seeds, Self.courses).prefix(200) {
            let f = c.finishable()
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
