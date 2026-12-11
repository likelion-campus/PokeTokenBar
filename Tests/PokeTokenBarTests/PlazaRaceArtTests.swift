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
}
