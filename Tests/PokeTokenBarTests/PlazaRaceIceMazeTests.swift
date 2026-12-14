import XCTest
@testable import PokeTokenBar

final class PlazaRaceIceMazeTests: XCTestCase {
    /// Rows of 14 characters, `#` blocked; rows missing from the text are open.
    private func grid(_ lines: [String], rows: Int = 13) -> [Bool] {
        var b = [Bool](repeating: false, count: PlazaRace.columns * rows)
        for (y, l) in lines.enumerated() { for (x, ch) in l.enumerated() where ch == "#" { b[y * PlazaRace.columns + x] = true } }
        return b
    }

    func testABareIceSectionIsOneSlide() {
        XCTAssertEqual(PlazaRaceIceMaze.slides(rows: 13, blocked: grid([]))?.count, 1)
    }

    func testASlideStopsBeforeARockAndAtTheWall() {
        let r = PlazaRaceIceMaze.slides(rows: 13, blocked: grid([
            "######.#######", ".......#......", "..............", "..............", "..............", "......#......."]))
        XCTAssertEqual(r?.count, 3)
        XCTAssertEqual(r?.path, [TilePoint(x: 0, y: 13), TilePoint(x: 0, y: 1), TilePoint(x: 6, y: 1), TilePoint(x: 6, y: -1)])
    }

    func testAPocketMakesTheGridUnusable() {
        var b = [Bool](repeating: false, count: PlazaRace.columns * 13)
        for (x, y) in [(5, 7), (10, 6), (0, 7), (9, 5), (9, 7), (0, 5), (5, 5)] { b[y * PlazaRace.columns + x] = true }
        XCTAssertNil(PlazaRaceIceMaze.slides(rows: 13, blocked: b))
    }

    func testMoreThanSevenSlidesIsRefused() {
        let b = grid([
            "...........#.#", "..........#...", "............#.", ".........#..#.", "..........#...", "#.....#.#.....",
            ".#.#.#........", "....#....#....", ".............#", "..........#...", "..............", ".......#......", "..#..........."])
        XCTAssertNil(PlazaRaceIceMaze.slides(rows: 13, blocked: b))
    }

    func testTheSameGeneratorMakesTheSameRocks() {
        var a = PlazaSplitMix64(seed: 42), b = PlazaSplitMix64(seed: 42)
        let cannons = [TilePoint(x: 0, y: 22)]
        let x = PlazaRaceIceMaze.rocks(rows: 20..<33, cannons: cannons, &a)
        XCTAssertNotNil(x)
        XCTAssertEqual(x, PlazaRaceIceMaze.rocks(rows: 20..<33, cannons: cannons, &b))
    }

    func testGeneratedRocksMeetEveryRule() {
        let cannons = [TilePoint(x: 0, y: 22), TilePoint(x: 13, y: 28)]
        for seed in 0..<300 {
            var g = PlazaSplitMix64(seed: UInt64(seed))
            guard let rocks = PlazaRaceIceMaze.rocks(rows: 20..<33, cannons: cannons, &g) else { XCTFail("seed \(seed)"); continue }
            XCTAssertTrue((20...34).contains(rocks.count), "seed \(seed): \(rocks.count)")
            XCTAssertEqual(Set(rocks).count, rocks.count)
            XCTAssertFalse(rocks.contains { !(20..<33).contains($0.y) || $0.y == 22 || $0.y == 28 }, "seed \(seed)")
            var b = [Bool](repeating: false, count: PlazaRace.columns * 13)
            for t in rocks + cannons { b[(t.y - 20) * PlazaRace.columns + t.x] = true }
            let count = PlazaRaceIceMaze.slides(rows: 13, blocked: b)?.count
            XCTAssertTrue((5...7).contains(count ?? 0), "seed \(seed): \(String(describing: count))")
        }
    }
}
