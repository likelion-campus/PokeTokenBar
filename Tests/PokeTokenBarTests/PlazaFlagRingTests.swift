import XCTest
@testable import PokeTokenBar

/// The half ring on the plaza itself: every figure, the caller and every name plate stay inside what the window shows, and the plates do not
/// overlap at the smallest window.
@MainActor
final class PlazaFlagRingTests: XCTestCase {
    private func solid(_ w: Int, _ h: Int) -> PlazaImage {
        var b = PlazaBitmap(width: w, height: h)
        for y in 0..<h { for x in 0..<w { b[x, y] = PlazaRGBA(r: 40, g: 80, b: 220, a: 255) } }
        return PlazaImage(bitmap: b)
    }

    private struct Rig { let scene: PlazaScene, play: PlazaFlagPlay, viewport: CGSize }

    /// A game of `n` with `names` (cycled) on the ring at `viewport`, a few frames in, figures 40 × 56 pixels (the size of a large companion).
    private func rig(n: Int, viewport: CGSize, names: [String] = ["Me", "봇 1", "봇 2", "봇 3", "봇 4", "봇 5", "봇 6", "봇 7"],
                     tiles: [TilePoint]? = nil) throws -> Rig {
        let art = try XCTUnwrap(PlazaFlagArt(sheet: XCTUnwrap(PlatformPlaza.tileSheet())))
        let map = PlazaMapData.map
        let scene = PlazaScene(map: map, mapImage: PlazaTileArt.plainGrassImage(map), start: map.spawn, zoom: 2, nickname: "Me",
                               stage: PlazaHeadlessStage(size: viewport))
        pinPlazaClock(scene)
        scene.backingOverride = 2
        scene.currentModifiers = { [] }
        let frames = PlazaCharacterFrames(front: [PlazaFrame(image: solid(40, 56), delay: 0.1)], back: [PlazaFrame(image: solid(40, 56), delay: 0.1)])
        scene.myActor.setFrames(frames)
        let spots = tiles ?? PlazaFlagLayout.seats(n)
        let seats = spots.enumerated().map { i, tile -> PlazaFlagSeat in
            if i == 0 { return PlazaFlagSeat(id: "me", name: names[0], tile: tile, actor: scene.myActor, ownsActor: false, facing: PlazaFlagLayout.facing(of: tile)) }
            let actor = PlazaActor(name: names[i % names.count], color: PlazaColor(hex: 0xFFFFFF))
            actor.setFrames(frames)
            return PlazaFlagSeat(id: "bot\(i)", name: names[i % names.count], tile: tile, actor: actor, ownsActor: true, facing: PlazaFlagLayout.facing(of: tile))
        }
        let presses: [[[PlazaFlagPress]]?] = seats.indices.map { _ in nil }
        let play = PlazaFlagPlay(seed: 1, seats: seats, me: 0, presses: presses, scene: scene, art: art, uptime: { 100 }, reduceMotion: true)
        play.show.setCallerFrames(frames)
        play.start()
        for k in 1...3 { scene.update(Double(k) / 60) }
        return Rig(scene: scene, play: play, viewport: viewport)
    }

    /// The window's visible area in camera points (y up) with the roster, the top reserve and the bottom reserve taken off.
    private func visibleCamera(_ viewport: CGSize) -> CGRect {
        CGRect(x: -viewport.width / 2, y: -viewport.height / 2 + PlazaFlagLayout.bottomReserve,
               width: viewport.width - PlazaRosterMetrics.coveredWidth, height: viewport.height - PlazaFlagLayout.topReserve - PlazaFlagLayout.bottomReserve)
    }

    private func plate(_ a: PlazaActor) -> CGRect {
        CGRect(x: a.namePlatePosition.x - a.namePlateWidth / 2, y: a.namePlatePosition.y, width: a.namePlateWidth, height: a.namePlateTop - a.namePlatePosition.y)
    }

    /// A figure's rect in camera points: the scene's y-up point minus the camera's, times the zoom.
    private func camera(_ a: PlazaActor, _ r: Rig) -> CGRect {
        let context = r.scene.actorContext, z = CGFloat(r.scene.zoom)
        let w = a.characterSize.width, h = a.characterSize.height
        return CGRect(x: (a.characterX - w / 2 - context.cameraPosition.x) * z, y: (a.characterY - context.cameraPosition.y) * z, width: w * z, height: h * z)
    }

    func testEveryFigureThePlateAndTheCallerAreInViewFromTwoToEightPlayers() async throws {
        for viewport in [CGSize(width: 960, height: 640)] {
            for n in 2...8 {
                let r = try rig(n: n, viewport: viewport)
                let area = visibleCamera(viewport)
                var actors = r.play.seats.map(\.actor)
                actors.append(r.play.show.caller)
                for (i, a) in actors.enumerated() {
                    let who = i < n ? "seat \(i)" : "the caller"
                    XCTAssertGreaterThan(a.characterSize.width, 0, who)
                    XCTAssertTrue(PlazaTestGeometry.inside(camera(a, r), area), "\(Int(viewport.width))x\(Int(viewport.height)) n=\(n): \(who) figure \(camera(a, r)) in \(area)")
                    if i < n { XCTAssertTrue(PlazaTestGeometry.inside(plate(a), area), "\(Int(viewport.width))x\(Int(viewport.height)) n=\(n): \(who) plate \(plate(a)) in \(area)") }
                }
            }
        }
    }

    func testTheLargestZoomThatFitsIsUsed() async throws {
        XCTAssertEqual(try rig(n: 8, viewport: CGSize(width: 600, height: 372)).scene.zoom, 1)
        XCTAssertEqual(try rig(n: 8, viewport: CGSize(width: 960, height: 640)).scene.zoom, 1)
        XCTAssertEqual(try rig(n: 8, viewport: CGSize(width: 1600, height: 1000)).scene.zoom, 2)
    }

    /// At 600×372 the layout is taller than the window: zoom 1, so the caller is fully visible (the even crop is pinned in PlazaFlagLayoutTests).
    func testTheSmallestWindowShowsTheCaller() async throws {
        let viewport = CGSize(width: 600, height: 372)
        let r = try rig(n: 8, viewport: viewport)
        XCTAssertEqual(r.scene.zoom, 1)
        let area = visibleCamera(viewport)
        let caller = camera(r.play.show.caller, r)
        XCTAssertTrue(PlazaTestGeometry.inside(caller, area), "the caller \(caller) in \(area)")
    }

    func testNamePlatesDoNotOverlapAtBothSizes() async throws {
        let sets = [["Me", "봇 1", "봇 2", "봇 3", "봇 4", "봇 5", "봇 6", "봇 7"],
                    ["하늘", "지아", "민수", "도윤", "서연", "Haneul", "Alex", "Dohyun"]]
        for viewport in [CGSize(width: 600, height: 372), CGSize(width: 960, height: 640)] {
            for n in 2...8 {
                for names in sets {
                    let r = try rig(n: n, viewport: viewport, names: names)
                    let plates = r.play.seats.map { plate($0.actor) }
                    XCTAssertTrue(plates.allSatisfy { $0.width > 0 }, "test precondition: the plates are drawn")
                    for i in plates.indices {
                        for j in plates.indices where j > i {
                            XCTAssertFalse(PlazaTestGeometry.overlaps(plates[i], plates[j]),
                                           "\(Int(viewport.width))x\(Int(viewport.height)) n=\(n) \(names): \(r.play.seats[i].name) \(plates[i]) overlaps \(r.play.seats[j].name) \(plates[j])")
                        }
                    }
                }
            }
        }
    }
}
