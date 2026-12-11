import XCTest
@testable import PokeTokenBar

final class PlazaRaceCourseTests: XCTestCase {
    private let seeds: [UInt64] = (0..<2000).map { UInt64($0) &* 0x9E37_79B9 }

    func testTheSameSeedAndRoundMakeTheSameCourse() {
        XCTAssertEqual(PlazaRaceCourse.make(seed: 7, round: 1), .make(seed: 7, round: 1))
        XCTAssertNotEqual(PlazaRaceCourse.make(seed: 7, round: 1), .make(seed: 7, round: 2))
        XCTAssertNotEqual(PlazaRaceCourse.make(seed: 7, round: 1), .make(seed: 8, round: 1))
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
            .grass: [.hedge, .rock, .log, .gate, .cannon], .dirt: [.log, .rock, .pit, .cannon, .hedge],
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
        XCTAssertFalse(Self.iceTrap().isRunnable)
        XCTAssertTrue(Self.iceTrap(open: true).isRunnable)
    }

    func testWaterAndPitsAreSwumThroughAndDecksAreNot() {
        let c = seeds.lazy.map { PlazaRaceCourse.make(seed: $0, round: 1) }.first { !$0.bridges.isEmpty && !$0.pits.isEmpty }!
        let b = c.bridges[0], y = b.rows.lowerBound
        XCTAssertTrue(c.isDeck(TilePoint(x: b.wood, y: y))); XCTAssertFalse(c.isSoft(TilePoint(x: b.wood, y: y)))
        for x in b.stone..<b.stone + 3 { XCTAssertTrue(c.isDeck(TilePoint(x: x, y: y))) }
        XCTAssertTrue(c.isSoft(c.pits.first!)); XCTAssertFalse(c.blocks(c.pits.first!))
    }

    /// Pinned so the Mac and Windows make the same course. IF THIS FAILS, players on different versions would run different courses:
    /// once the game has shipped, a change here needs a new `PlazaGameKind` raw value (spec §10).
    func testPinnedCourses() {
        let pinned: [(UInt64, Int, String)] = [
            (1, 1, "d07fa234a1f104577dd8e378707968c567bd3e878e952cdf4cba34398a3dda2e"), (1, 2, "eacceb8558215795cd1f7aef0afba5197b5c247410a364266603b8379883f0bf"), (0xDEAD_BEEF, 3, "43429a12a09bea4c89738d4dfbbf87708e28ef911f7be73caafe3153c16db9be"),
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

    /// An ice section with a pocket: from (5, y) a runner slides right to (9, y), and from there left to (0, y), passing (5, y).
    /// Rocks wall (0, y) and (9, y) in, so neither can be left; the one rock at (0, y - 1) is the exit when `open`.
    private static func iceTrap(open: Bool = false) -> PlazaRaceCourse {
        var c = PlazaRaceCourse.bare(floors: [.grass, .dirt, .ice, .stone, .brick])
        let y = c.sections[2].rows.lowerBound + 6
        var rocks: Set<TilePoint> = [
            TilePoint(x: 5, y: y + 1), TilePoint(x: 10, y: y),
            TilePoint(x: 0, y: y + 1), TilePoint(x: 9, y: y - 1), TilePoint(x: 9, y: y + 1),
        ]
        if !open { rocks.insert(TilePoint(x: 0, y: y - 1)) }
        c.rocks = rocks
        return c
    }
}
