import XCTest
@testable import PokeTokenBar

final class PlazaRaceArtTests: XCTestCase {
    private typealias Floor = PlazaRaceCourse.Floor

    private func art() throws -> PlazaRaceArt {
        let sheet = try XCTUnwrap(PlatformPlaza.tileSheet(), "bundled plaza-tiles.png missing")
        return try XCTUnwrap(PlazaRaceArt(sheet: sheet, iceGloss: nil))
    }

    /// A course with no obstacles whose sections are these floors, top first.
    private func bare(_ floors: [Floor]) -> PlazaRaceCourse { .bare(floors: floors) }

    func testTheGroundIsOpaqueAndTheRightSize() throws {
        let art = try art()
        let course = bare([.grass, .dirt, .stone, .brick, .ice])
        let ground = art.ground(course)
        XCTAssertEqual(ground.width, (PlazaRace.columns + 2 * PlazaRaceArt.margin) * PlazaRaceArt.tile)
        XCTAssertEqual(ground.height, course.rows * PlazaRaceArt.tile)
        let bytes = ground.pixels.bytes
        XCTAssertTrue(stride(from: 3, to: bytes.count, by: 4).allSatisfy { bytes[$0] == 255 })
    }

    func testEachFloorIsItsOwnPicture() throws {
        let art = try art()
        // One course holds five floors; the sixth, water, comes with its own course.
        let a = bare([.grass, .dirt, .stone, .brick, .ice]), b = bare([.water, .dirt, .stone, .brick, .ice])
        func centre(_ course: PlazaRaceCourse, _ section: Int) -> [UInt8] {
            let s = course.sections[section], t = PlazaRaceArt.tile
            let x = (PlazaRaceArt.margin + 6) * t, y = (s.rows.lowerBound + 5) * t
            return art.ground(course).cropping(to: PlazaPixelRect(x: x, y: y, width: 2 * t, height: 2 * t))!.pixels.bytes
        }
        let tiles = (0..<5).map { centre(a, $0) } + [centre(b, 0)]
        for i in tiles.indices { for j in tiles.indices where i < j { XCTAssertNotEqual(tiles[i], tiles[j], "floors \(i) and \(j)") } }
    }

    func testIceHasNoWaterBlue() throws {
        let art = try art()
        let sheet = try XCTUnwrap(PlatformPlaza.tileSheet())
        let water = sheet.pixels[56, 120]
        let course = bare([.ice, .grass, .dirt, .stone, .brick])
        let s = course.sections[0], t = PlazaRaceArt.tile
        let ice = try XCTUnwrap(art.ground(course).cropping(to: PlazaPixelRect(
            x: PlazaRaceArt.margin * t, y: s.rows.lowerBound * t, width: PlazaRace.columns * t, height: s.rows.count * t)))
        let bytes = ice.pixels.bytes
        var iceBlue = 0, ownColour = 0
        for i in stride(from: 0, to: bytes.count, by: 4) {
            if bytes[i] == water.r, bytes[i + 1] == water.g, bytes[i + 2] == water.b { iceBlue += 1 }
            if bytes[i] == 0xAD, bytes[i + 1] == 0xCD, bytes[i + 2] == 0xEC { ownColour += 1 }
        }
        XCTAssertEqual(iceBlue, 0)
        XCTAssertGreaterThan(ownColour, 0, "the section is not the ice colour at all")
    }

    func testASheetTooSmallMakesNoArt() {
        let small = PlazaImage(bitmap: PlazaBitmap(width: 16, height: 16, fill: PlazaRGBA(r: 1, g: 2, b: 3, a: 255)))
        XCTAssertNil(PlazaRaceArt(sheet: small, iceGloss: nil))
    }

    // MARK: the drawing follows the course

    private func tileBytes(_ image: PlazaImage, _ p: TilePoint) -> [UInt8] {
        let t = PlazaRaceArt.tile
        return image.cropping(to: PlazaPixelRect(x: (PlazaRaceArt.margin + p.x) * t, y: p.y * t, width: t, height: t))!.pixels.bytes
    }

    /// Courses that between them hold a hedge, a rock, a pit, a cannon and a bridge.
    private func coveringCourses() -> [PlazaRaceCourse] {
        func kinds(_ c: PlazaRaceCourse) -> Set<String> {
            var k = Set<String>()
            if !c.hedges.isEmpty { k.insert("hedge") }
            if !c.rocks.isEmpty { k.insert("rock") }
            if !c.pits.isEmpty { k.insert("pit") }
            if !c.cannons.isEmpty { k.insert("cannon") }
            if !c.bridges.isEmpty { k.insert("bridge") }
            return k
        }
        var covered = Set<String>(), picked: [PlazaRaceCourse] = []
        for seed in 1...400 as ClosedRange<UInt64> where covered.count < 5 {
            let c = PlazaRaceCourse.make(seed: seed, round: 1)
            if !kinds(c).isSubset(of: covered) { picked.append(c); covered.formUnion(kinds(c)) }
        }
        return picked
    }

    func testTheDrawingShowsEveryObstacleOfTheCourseOnItsTile() throws {
        let art = try art()
        let courses = coveringCourses()
        XCTAssertFalse(courses.isEmpty)
        var shown = Set<String>()
        for course in courses {
            var bare = course
            bare.hedges = []; bare.rocks = []; bare.pits = []; bare.cannons = []; bare.bridges = []
            let with = art.ground(course), without = art.ground(bare)
            func differs(_ p: TilePoint) -> Bool { tileBytes(with, p) != tileBytes(without, p) }
            for p in course.hedges { XCTAssertTrue(differs(p), "hedge \(p)"); shown.insert("hedge") }
            for p in course.rocks { XCTAssertTrue(differs(p), "rock \(p)"); shown.insert("rock") }
            for p in course.pits { XCTAssertTrue(differs(p), "pit \(p)"); shown.insert("pit") }
            for k in course.cannons { XCTAssertTrue(differs(k.tile), "cannon \(k.tile)"); shown.insert("cannon") }
            for y in 0..<course.rows {
                for x in 0..<PlazaRace.columns where course.isDeck(TilePoint(x: x, y: y)) {
                    let p = TilePoint(x: x, y: y)
                    XCTAssertTrue(differs(p), "deck \(p)"); shown.insert("bridge")
                    let t = PlazaRaceArt.tile, centre = with.pixels[(PlazaRaceArt.margin + x) * t + t / 2, y * t + t / 2]
                    XCTAssertNotEqual([centre.r, centre.g, centre.b], [0x1E, 0x7C, 0xB8], "deck \(p) is water")
                }
            }

            // Pits change nothing outside their own tiles.
            var noPits = course
            noPits.pits = []
            let pitless = art.ground(noPits), t = PlazaRaceArt.tile
            let own = Set(course.pits.map { [$0.x, $0.y] })
            let a = with.pixels, b = pitless.pixels
            for y in 0..<with.height {
                for x in 0..<with.width where own.contains([x / t - PlazaRaceArt.margin, y / t]) == false {
                    XCTAssertEqual(a[x, y], b[x, y], "pixel (\(x), \(y)) outside every pit changed")
                    if a[x, y] != b[x, y] { return }
                }
            }
        }
        XCTAssertEqual(shown, ["hedge", "rock", "pit", "cannon", "bridge"])
    }
}
