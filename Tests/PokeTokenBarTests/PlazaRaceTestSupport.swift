import XCTest
@testable import PokeTokenBar

/// Courses the race suites build by hand.
enum PlazaRaceTestCourses {
    /// An ice section with a pocket: from (5, y) a runner slides right to (9, y), and from there left to (0, y), passing (5, y).
    /// Rocks wall (0, y) and (9, y) in, so neither can be left; the one rock at (0, y - 1) is the exit when `open`.
    static func iceTrap(open: Bool = false) -> PlazaRaceCourse {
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

    /// The row `iceTrap`'s pocket lies on.
    static func iceTrapRow(_ c: PlazaRaceCourse) -> Int { c.sections[2].rows.lowerBound + 6 }
}
