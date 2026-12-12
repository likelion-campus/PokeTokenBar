import XCTest
import AppKit
import ImageIO
import UniformTypeIdentifiers
@testable import PokeTokenBar

/// The picture the owner checks the race's courses on: six courses side by side at 16 px a tile (every sheet pixel once), with the pieces
/// that move drawn in place: a gate row with some doors open, a wave of three logs, balls before the cannons and a crate on every box spot.
/// Written to `PTB_RENDER_OUT/race-courses.png`. Nothing is shown and no window is made.
final class PlazaRaceRenderTests: XCTestCase {
    private typealias Course = PlazaRaceCourse
    private let t = PlazaRaceArt.tile, m = PlazaRaceArt.margin

    /// Six seeds that together show all six floors and all seven obstacles, picked by covering what is still missing.
    private func seeds() -> [UInt64] {
        func shown(_ c: Course) -> Set<String> { Set(c.sections.map { "\($0.floor)" } + c.sections.flatMap { $0.obstacles.map { "\($0)" } }) }
        var covered = Set<String>(), picked: [UInt64] = []
        let pool = (1...120).map { UInt64($0) }
        while picked.count < 6 {
            let best = pool.filter { !picked.contains($0) }.max { a, b in
                let ca = shown(.make(seed: a, round: 1)).subtracting(covered).count, cb = shown(.make(seed: b, round: 1)).subtracting(covered).count
                return ca != cb ? ca < cb : a > b
            }!
            picked.append(best)
            covered.formUnion(shown(.make(seed: best, round: 1)))
        }
        return picked
    }

    private func over(_ src: PlazaImage, _ dst: inout PlazaBitmap, x: Int, bottom: Int) {
        let s = src.pixels, y = bottom - s.height
        for sy in 0..<s.height {
            for sx in 0..<s.width where (x + sx) >= 0 && (x + sx) < dst.width && (y + sy) >= 0 && (y + sy) < dst.height {
                let p = s[sx, sy], a = Int(p.a)
                if a == 0 { continue }
                var d = dst[x + sx, y + sy]
                d.r = UInt8(min(255, Int(p.r) + Int(d.r) * (255 - a) / 255)); d.g = UInt8(min(255, Int(p.g) + Int(d.g) * (255 - a) / 255))
                d.b = UInt8(min(255, Int(p.b) + Int(d.b) * (255 - a) / 255)); d.a = 255
                dst[x + sx, y + sy] = d
            }
        }
    }

    private func picture(_ course: Course, _ art: PlazaRaceArt) -> PlazaBitmap {
        var b = art.ground(course).pixels
        let lane = m * t
        for g in course.gates {
            over(art.wall, &b, x: lane, bottom: (g.row + 1) * t)
            for door in 0..<3 {
                let centre = lane + Course.doorColumns(door).lowerBound * t + 3 * t / 2
                let gate = g.openings[0].contains(door) ? art.gateOpen : art.gateClosed
                over(gate, &b, x: centre - gate.width / 2, bottom: (g.row + 1) * t + 6)
            }
        }
        for hill in course.logHills {
            let gap = hill.gaps[0], row = hill.rows.lowerBound + 11  // below the last slot, so never on a wall
            for first in Course.logColumns(gap: gap) {
                over(art.log, &b, x: lane + first * t + (3 * t - art.log.width) / 2, bottom: (row + 1) * t)
            }
        }
        for cannon in course.cannons {
            let x = cannon.direction == .right ? cannon.tile.x + 3 : cannon.tile.x - 3
            over(art.ball, &b, x: lane + x * t + (t - art.ball.width) / 2, bottom: (cannon.tile.y + 1) * t - 12)
        }
        for row in course.boxRows {
            for x in PlazaRace.boxColumns { over(art.crate, &b, x: lane + x * t + (t - art.crate.width) / 2, bottom: (row + 1) * t - 2) }
        }
        return b
    }

    func testTheSeedsShowAllSixFloorsAndSevenObstacles() {
        let courses = seeds().map { Course.make(seed: $0, round: 1) }
        XCTAssertEqual(Set(courses.flatMap { $0.sections.map(\.floor) }), Set(Course.Floor.allCases))
        let all: Set<Course.Obstacle> = [.hedge, .rock, .log, .cannon, .pit, .gate, .bridge]
        XCTAssertEqual(Set(courses.flatMap { $0.sections.flatMap(\.obstacles) }), all)
    }

    func testWriteTheCourses() throws {
        guard let dir = ProcessInfo.processInfo.environment["PTB_RENDER_OUT"] else { throw XCTSkip("PTB_RENDER_OUT not set") }
        let sheet = try XCTUnwrap(PlatformPlaza.tileSheet())
        let art = try XCTUnwrap(PlazaRaceArt(sheet: sheet, iceGloss: PlazaResources.iceGlossSheet(in: PlazaResources.resourceBundle()).map { PlazaIceArt.gloss(fromSheet: PlazaImage(cgImage: $0)) }))
        let courses = seeds().map { Course.make(seed: $0, round: 1) }
        let half = courses.map { picture($0, art) }
        let gap = 24, width = half.reduce(gap) { $0 + $1.width / 2 + gap }, height = half.map { $0.height }.max()! / 2 + 2 * gap
        var sheetBitmap = PlazaBitmap(width: width, height: height, fill: PlazaRGBA(r: 34, g: 36, b: 46, a: 255))
        var x = gap
        for p in half {
            for y in 0..<p.height / 2 { for px in 0..<p.width / 2 { sheetBitmap[x + px, gap + y] = p[2 * px, 2 * y] } }
            x += p.width / 2 + gap
        }
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let url = URL(fileURLWithPath: dir).appendingPathComponent("race-courses.png")
        let image = PlazaImage(bitmap: sheetBitmap).cgImage
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        print("race courses: seeds \(seeds()) -> \(url.path)")
    }
}
