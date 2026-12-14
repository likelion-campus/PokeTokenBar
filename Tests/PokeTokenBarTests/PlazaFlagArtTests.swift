import XCTest
@testable import PokeTokenBar

/// The flag game's flags (the race's flag recoloured), the grey of a fallen player and the lifted name plate.
@MainActor
final class PlazaFlagArtTests: XCTestCase {
    private func art() throws -> PlazaFlagArt {
        let sheet = try XCTUnwrap(PlatformPlaza.tileSheet(), "bundled plaza-tiles.png missing")
        return try XCTUnwrap(PlazaFlagArt(sheet: sheet))
    }

    private func count(_ image: PlazaImage, _ rgb: UInt32) -> Int {
        let b = image.pixels
        var n = 0
        for y in 0..<b.height {
            for x in 0..<b.width {
                let p = b[x, y]
                if p.a == 255, UInt32(p.r) << 16 | UInt32(p.g) << 8 | UInt32(p.b) == rgb { n += 1 }
            }
        }
        return n
    }

    func testTheFlagIsTheRacesFlagRecoloured() async throws {
        let a = try art()
        let blue = a.picture(.blue, raised: true), white = a.picture(.white, raised: true)
        XCTAssertEqual(blue.width, 26); XCTAssertEqual(blue.height, 55)
        XCTAssertEqual(white.width, 26); XCTAssertEqual(white.height, 55)
        XCTAssertEqual([0x3F8AE6, 0x1C3F7E, 0x2B62B4, 0xD6DDDE].map { count(blue, UInt32($0)) }, [263, 59, 30, 36])
        XCTAssertEqual([0x5D5DA3, 0x462B5E, 0x404077].map { count(blue, UInt32($0)) }, [0, 0, 0])
        XCTAssertEqual([0xF2F2F4, 0x9AA3B8, 0xC6CCD8, 0x7C89AA].map { count(white, UInt32($0)) }, [263, 59, 30, 36])
        XCTAssertEqual(count(white, 0xD6DDDE), 0)
        for rgb: UInt32 in [0x623B37, 0x76543C, 0x302C34] {
            let n = count(blue, rgb)
            XCTAssertGreaterThan(n, 0)
            XCTAssertEqual(count(white, rgb), n)
            XCTAssertEqual(count(a.picture(.blue, raised: false), rgb), n)
            XCTAssertEqual(count(a.picture(.white, raised: false), rgb), n)
        }
    }

    func testLoweringSlidesTheClothDownThePole() async throws {
        let a = try art()
        let up = a.picture(.blue, raised: true).pixels, down = a.picture(.blue, raised: false).pixels
        func cloth(_ b: PlazaBitmap, row: Int) -> Bool {
            (4..<26).contains { b[$0, row].a == 255 && b[$0, row].r == 0x3F && b[$0, row].g == 0x8A && b[$0, row].b == 0xE6 }
        }
        XCTAssertTrue(cloth(up, row: 10)); XCTAssertFalse(cloth(up, row: 40))
        XCTAssertFalse(cloth(down, row: 10)); XCTAssertTrue(cloth(down, row: 40))
        for y in 0..<55 { for x in 0..<4 { XCTAssertEqual(up[x, y], down[x, y]) } }
    }

    func testASheetTooSmallMakesNoArt() async {
        XCTAssertNil(PlazaFlagArt(sheet: PlazaImage(bitmap: PlazaBitmap(width: 16, height: 16))))
    }

    func testGreyKeepsAlphaAndUsesLuma() async {
        var b = PlazaBitmap(width: 3, height: 1)
        b[0, 0] = PlazaRGBA(r: 255, g: 0, b: 0, a: 255)
        b[2, 0] = PlazaRGBA(r: 100, g: 50, b: 0, a: 128)
        let g = PlazaFlagArt.greyed(PlazaImage(bitmap: b)).pixels
        XCTAssertEqual(g[0, 0], PlazaRGBA(r: 76, g: 76, b: 76, a: 255))
        XCTAssertEqual(g[1, 0], PlazaRGBA(r: 0, g: 0, b: 0, a: 0))
        XCTAssertEqual(g[2, 0], PlazaRGBA(r: 59, g: 59, b: 59, a: 128))
    }

    private func redFrames() -> PlazaCharacterFrames {
        var b = PlazaBitmap(width: 2, height: 2, fill: PlazaRGBA(r: 200, g: 40, b: 40, a: 255))
        b.alpha = .premultipliedLast
        let image = PlazaImage(bitmap: b)
        return PlazaCharacterFrames(front: [PlazaFrame(image: image, delay: 0.1)], back: [PlazaFrame(image: image, delay: 0.1)])
    }

    private let context = PlazaActorContext(worldHeight: 400, cameraPosition: CGPoint(x: 100, y: 300), zoom: 2, backing: 2,
                                            viewport: CGSize(width: 400, height: 300))

    func testAGreyedActorShowsAGreyBodyAndComesBack() async {
        let actor = PlazaActor(name: "A", color: PlazaNameColor.palette[0])
        actor.setFrames(redFrames())
        let size = actor.characterSize
        actor.greyed = true
        XCTAssertEqual(actor.bodyTexturePixel?.r, 87); XCTAssertEqual(actor.bodyTexturePixel?.g, 87)
        XCTAssertEqual(actor.bodyTexturePixel?.b, 87); XCTAssertEqual(actor.bodyTexturePixel?.a, 255)
        XCTAssertEqual(actor.characterSize, size)
        actor.greyed = false
        XCTAssertEqual(actor.bodyTexturePixel?.r, 200); XCTAssertEqual(actor.bodyTexturePixel?.g, 40)
        XCTAssertEqual(actor.bodyTexturePixel?.b, 40); XCTAssertEqual(actor.bodyTexturePixel?.a, 255)
        XCTAssertEqual(actor.characterSize, size)
    }

    func testALiftedPlateRises() async {
        let actor = PlazaActor(name: "A", color: PlazaNameColor.palette[0])
        actor.setFrames(redFrames())
        let pose = PlazaPose.choice(facing: .down, isWalking: false, clock: 0)
        actor.place(foot: CGPoint(x: 100, y: 200), pose: pose, in: context)
        let flat = actor.namePlatePosition.y
        actor.plateLift = 20
        actor.place(foot: CGPoint(x: 100, y: 200), pose: pose, in: context)
        XCTAssertEqual(actor.namePlatePosition.y, flat + 20)
    }
}
