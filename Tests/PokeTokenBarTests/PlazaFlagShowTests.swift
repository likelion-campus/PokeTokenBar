import XCTest
@testable import PokeTokenBar

/// The flag game's drawing: the caller, the flags, the fallen, the time bar and the camera texts, on the plaza's own stage.
@MainActor
final class PlazaFlagShowTests: XCTestCase {
    private let viewport = CGSize(width: 600, height: 372)
    private let blue = PlazaRGBA(r: 40, g: 80, b: 220, a: 255), green = PlazaRGBA(r: 40, g: 200, b: 60, a: 255)

    private struct Rig { let scene: PlazaScene; let show: PlazaFlagShow; let seats: [PlazaFlagSeat]; let baseRoot: [PlazaNode]; let baseCamera: [PlazaNode] }

    private func solid(_ w: Int, _ h: Int, _ c: PlazaRGBA) -> PlazaImage {
        var b = PlazaBitmap(width: w, height: h)
        for y in 0..<h { for x in 0..<w { b[x, y] = c } }
        return PlazaImage(bitmap: b)
    }

    private func frames() -> PlazaCharacterFrames {
        PlazaCharacterFrames(front: [PlazaFrame(image: solid(24, 30, blue), delay: 0.1)], back: [PlazaFrame(image: solid(24, 30, green), delay: 0.1)])
    }

    private func rig(zoom: Int = 1, names: String = "봇", pictures: Bool = true, reduceMotion: Bool = false) async throws -> Rig {
        let sheet = try XCTUnwrap(PlatformPlaza.tileSheet(), "bundled plaza-tiles.png missing")
        let art = try XCTUnwrap(PlazaFlagArt(sheet: sheet))
        let map = PlazaMapData.map
        let stage = PlazaHeadlessStage(size: viewport)
        let scene = PlazaScene(map: map, mapImage: PlazaTileArt.plainGrassImage(map), start: map.spawn, zoom: zoom, nickname: "나", stage: stage)
        pinPlazaClock(scene)
        scene.backingOverride = 2
        scene.currentModifiers = { [] }
        scene.myActor.setFrames(frames())
        scene.cameraFocus = PlazaFlagLayout.view(players: 8, viewport: viewport).focus
        let tiles = PlazaFlagLayout.seats(8)
        let seats = (0..<8).map { i -> PlazaFlagSeat in
            if i == 3 { return PlazaFlagSeat(id: "me", name: "나", tile: tiles[i], kind: .me) }
            let actor = PlazaActor(name: names, color: PlazaColor(hex: 0xFFFFFF))
            if pictures { actor.setFrames(frames()) }
            return PlazaFlagSeat(id: "bot\(i)", name: names, tile: tiles[i], kind: .bot(actor, presses: []))
        }
        let baseRoot = scene.root.children, baseCamera = scene.stage.camera?.children ?? []
        let show = PlazaFlagShow(scene: scene, art: art, seats: seats, reduceMotion: reduceMotion)
        show.attach()
        scene.update(1000)
        return Rig(scene: scene, show: show, seats: seats, baseRoot: baseRoot, baseCamera: baseCamera)
    }

    private func frame(_ build: (inout PlazaFlagFrame) -> Void = { _ in }) -> PlazaFlagFrame {
        var f = PlazaFlagFrame()
        f.raised = Array(repeating: nil, count: 8); f.out = Array(repeating: false, count: 8); f.verdicts = Array(repeating: nil, count: 8)
        f.progress = Array(repeating: nil, count: 8)
        build(&f)
        return f
    }

    private func sameNodes(_ a: [PlazaNode], _ b: [PlazaNode]) -> Bool { a.count == b.count && zip(a, b).allSatisfy { $0 === $1 } }

    func testTheShowAddsItsNodesAndRemoveLeavesThePlazaAsItWas() async throws {
        let r = try await rig()
        r.show.setCallerFrames(frames())
        XCTAssertFalse(sameNodes(r.scene.root.children, r.baseRoot))
        r.show.show(frame { $0.out[3] = true }, clock: 1, dt: 0.016)
        XCTAssertTrue(r.scene.myActor.greyed)
        r.show.remove()
        XCTAssertTrue(sameNodes(r.scene.root.children, r.baseRoot))
        XCTAssertTrue(sameNodes(r.scene.stage.camera?.children ?? [], r.baseCamera))
        XCTAssertFalse(r.scene.myActor.greyed)
        XCTAssertEqual(r.scene.myActor.plateLift, 0)
        for seat in r.seats { if case .bot(let actor, _) = seat.kind { XCTAssertTrue(actor.worldNodes.allSatisfy { $0.parent == nil }) } }
    }

    func testATeammateWhoLeavesAndReturnsIsDrawnOnTheNewActor() async throws {
        let art = try XCTUnwrap(PlazaFlagArt(sheet: XCTUnwrap(PlatformPlaza.tileSheet())))
        let map = PlazaMapData.map
        let scene = PlazaScene(map: map, mapImage: PlazaTileArt.plainGrassImage(map), start: map.spawn, zoom: 1, nickname: "나", stage: PlazaHeadlessStage(size: viewport))
        pinPlazaClock(scene)
        scene.backingOverride = 2
        scene.currentModifiers = { [] }
        let seat0 = PlazaFlagLayout.seats(8)[0]
        let seats = [PlazaFlagSeat(id: "t", name: "t", tile: seat0, kind: .teammate)]
        let show = PlazaFlagShow(scene: scene, art: art, seats: seats, reduceMotion: true)
        show.attach()
        func member() { scene.applyMembers([PlazaSceneMember(memberID: "t", nickname: "t", isAway: false, tile: seat0, facing: .up, isWalking: false)]) }
        func frame() -> PlazaFlagFrame { var f = PlazaFlagFrame(); f.raised = [nil]; f.out = [true]; f.verdicts = [nil]; f.progress = [nil]; return f }
        func starsFollow(_ actor: PlazaActor) {
            let kids = show.stars[0].root.children
            XCTAssertEqual(kids.count, 3)
            XCTAssertEqual(kids.map(\.position.x).reduce(0, +) / 3, actor.characterX, accuracy: 0.5)
            XCTAssertEqual(kids.map(\.position.y).reduce(0, +) / 3, actor.characterY + actor.characterSize.height, accuracy: 0.5)
        }

        member()
        let first = try XCTUnwrap(scene.memberActor("t"))
        first.setFrames(frames())
        scene.update(1000)
        show.show(frame(), clock: 1, dt: 0.016)
        XCTAssertTrue(first.greyed)
        XCTAssertFalse(show.stars[0].root.isHidden)
        starsFollow(first)

        scene.applyMembers([])
        XCTAssertNil(show.actor(0))
        show.show(frame(), clock: 1, dt: 0.016)
        XCTAssertTrue(show.stars[0].root.isHidden, "no stars for an absent seat")
        XCTAssertTrue(show.flagSprites[0].blue.isHidden && show.flagSprites[0].white.isHidden, "no flag for an absent seat")

        member()
        let second = try XCTUnwrap(scene.memberActor("t"))
        XCTAssertFalse(second === first)
        second.setFrames(frames())
        scene.update(1001)
        show.show(frame(), clock: 2, dt: 0.016)
        XCTAssertTrue(second.greyed)
        XCTAssertFalse(show.stars[0].root.isHidden)
        starsFollow(second)
    }

    func testTheCallerStandsUnderTheCampfireWithItsFlagsDown() async throws {
        let r = try await rig()
        r.show.setCallerFrames(frames())
        r.show.show(frame(), clock: 1, dt: 0.016)
        XCTAssertEqual(r.show.caller.characterX, 768, accuracy: 0.5)
        XCTAssertNil(r.show.shown(seat: nil))
        let flags = r.show.callerFlags
        XCTAssertEqual(flags.blue.size, CGSize(width: 52, height: 110))
        XCTAssertEqual(flags.white.size, CGSize(width: 52, height: 110))
        XCTAssertLessThan(flags.blue.position.x, 768)
        XCTAssertGreaterThan(flags.white.position.x, 768 - 52)
        XCTAssertLessThan(flags.blue.position.x, flags.white.position.x)
    }

    func testFlagsFollowTheFrame() async throws {
        let r = try await rig()
        r.show.setCallerFrames(frames())
        r.show.show(frame { $0.caller = .blue; $0.raised[3] = .white; $0.raised[0] = .blue }, clock: 1, dt: 0.016)
        XCTAssertEqual(r.show.shown(seat: nil), .blue)
        XCTAssertEqual(r.show.shown(seat: 3), .white)
        XCTAssertEqual(r.show.shown(seat: 0), .blue)
        for i in [1, 2, 4, 5, 6, 7] { XCTAssertNil(r.show.shown(seat: i)) }
        for (i, pair) in r.show.flagSprites.enumerated() {
            XCTAssertEqual(pair.blue.size, CGSize(width: 26, height: 55))
            XCTAssertEqual(pair.white.zPosition, r.show.actor(i)!.characterZ - 0.0001, accuracy: 0.00001)
        }
    }

    func testALoweredPlayerFlagIsHiddenAndTheCallersIsFaint() async throws {
        let r = try await rig()
        r.show.setCallerFrames(frames())
        r.show.show(frame { $0.caller = .blue; $0.raised[0] = .blue; $0.out[5] = true; $0.raised[5] = .white }, clock: 1, dt: 0.016)
        let c = r.show.callerFlags
        XCTAssertEqual(c.blue.alpha, 1, "raised")
        XCTAssertEqual(c.white.alpha, 0.4, accuracy: 0.001, "the caller's lowered flag")
        let pairs = r.show.flagSprites
        XCTAssertEqual(pairs[0].blue.alpha, 1, "a raised flag")
        XCTAssertEqual(pairs[0].white.alpha, 0, "a player's lowered flag")
        XCTAssertEqual(pairs[1].blue.alpha, 0)
        XCTAssertEqual(pairs[5].white.alpha, 0, "a fallen player's flags stay hidden")
        r.show.show(frame(), clock: 1.1, dt: 0.016)
        XCTAssertEqual(r.show.callerFlags.blue.alpha, 0.4, accuracy: 0.001, "lowered again")
        XCTAssertEqual(r.show.flagSprites[0].blue.alpha, 0)
    }

    func testAFallenSeatIsGreyWithStars() async throws {
        let r = try await rig()
        r.show.show(frame { $0.out[5] = true; $0.raised[5] = .blue }, clock: 1, dt: 0.016)
        XCTAssertTrue(r.show.actor(5)!.greyed)
        XCTAssertFalse(r.show.stars[5].root.isHidden)
        XCTAssertTrue(r.show.stars[4].root.isHidden)
        XCTAssertNil(r.show.shown(seat: 5))
        let head = r.show.actor(5)!.characterY + r.show.actor(5)!.characterSize.height
        XCTAssertGreaterThan(r.show.stars[5].root.children[0].position.y, head - 10)
        r.show.show(frame(), clock: 1.1, dt: 0.016)
        XCTAssertFalse(r.show.actor(5)!.greyed)
        XCTAssertTrue(r.show.stars[5].root.isHidden)
    }

    func testStarsHoldStillWithReduceMotion() async throws {
        let r = try await rig(reduceMotion: true)
        let f = frame { $0.out[2] = true }
        r.show.show(f, clock: 1, dt: 0.016)
        let a = r.show.stars[2].root.children.map(\.position)
        r.show.show(f, clock: 1.3, dt: 0.016)
        XCTAssertEqual(r.show.stars[2].root.children.map(\.position), a)
        let spinning = try await rig(reduceMotion: false)
        spinning.show.show(f, clock: 1, dt: 0.016)
        let s1 = spinning.show.stars[2].root.children.map(\.position)
        spinning.show.show(f, clock: 1.1, dt: 0.016)
        XCTAssertNotEqual(spinning.show.stars[2].root.children.map(\.position), s1)
    }

    func testWithoutMrMimeOnlyTheFlagsShow() async throws {
        let r = try await rig()
        r.show.setCallerFrames(frames())
        r.show.setCallerFrames(nil)
        XCTAssertTrue(r.show.caller.worldNodes.allSatisfy { $0.parent == nil })
        r.show.show(frame { $0.timer = 1 }, clock: 1, dt: 0.016)
        let foot = PlazaFlagLayout.callerFoot
        let h = PlazaMapData.map.pixelSize.height
        let figure = CGRect(x: foot.x - 20, y: h - foot.y, width: 40, height: 56)
        let expected = PlazaFlagLayout.flagFrames(figure: figure, scale: 2)
        XCTAssertEqual(r.show.callerFlags.blue.position.x, expected.blue.minX, accuracy: 0.01)
        XCTAssertEqual(r.show.callerFlags.blue.position.y, expected.blue.minY, accuracy: 0.01)
        XCTAssertEqual(r.show.timerTrack.position.y, expected.blue.maxY + 6, accuracy: 0.01)
        XCTAssertFalse(r.show.timerTrack.isHidden)
    }

    func testTheTimeBarShrinks() async throws {
        let r = try await rig()
        r.show.setCallerFrames(frames())
        r.show.show(frame { $0.timer = 1 }, clock: 1, dt: 0.016)
        XCTAssertEqual(r.show.timerFill.size.width, 48, accuracy: 0.001)
        XCTAssertEqual(r.show.timerTrack.size, CGSize(width: 48, height: 4))
        XCTAssertEqual(r.show.timerTrack.position.y, r.show.callerFlags.blue.position.y + 110 + 6, accuracy: 0.01)
        let left = r.show.timerFill.position.x
        r.show.show(frame { $0.timer = 0.25 }, clock: 1, dt: 0.016)
        XCTAssertEqual(r.show.timerFill.size.width, 12, accuracy: 0.001)
        XCTAssertEqual(r.show.timerFill.position.x, left, accuracy: 0.001)
        r.show.show(frame(), clock: 1, dt: 0.016)
        XCTAssertTrue(r.show.timerTrack.isHidden)
        XCTAssertTrue(r.show.timerFill.isHidden)
    }

    func testTextsSitWhereTheSpecSays() async throws {
        let r = try await rig()
        r.show.show(frame { $0.big = "3"; $0.keysLine = true; $0.verdicts[3] = .pass }, clock: 1, dt: 0.016)
        XCTAssertEqual(r.show.bigText, "3")
        XCTAssertEqual(r.show.keysText, L(.ko).plazaFlagKeys)
        XCTAssertEqual(r.show.verdictTexts[3], L(.ko).plazaFlagGood)
        let texts = r.scene.stage.camera?.children.compactMap { $0 as? PlazaSprite } ?? []
        func at(_ p: CGPoint) -> Bool { texts.contains { abs($0.position.x - p.x) < 0.01 && abs($0.position.y - p.y) < 0.01 } }
        XCTAssertTrue(at(CGPoint(x: 0, y: 372 / 2 - 76)))
        XCTAssertTrue(at(CGPoint(x: -PlazaRosterMetrics.coveredWidth / 2, y: -372 / 2 + 24)))
        let plate = r.scene.myActor
        let label = try XCTUnwrap(texts.first { abs($0.position.x - plate.namePlatePosition.x) < 0.01 && $0.position.y > plate.namePlateTop })
        XCTAssertEqual(label.position.y - label.size.height / 2, plate.namePlateTop + 2, accuracy: 0.01)
        r.show.show(frame { $0.verdicts[3] = .wrong }, clock: 1, dt: 0.016)
        XCTAssertEqual(r.show.verdictTexts[3], L(.ko).plazaFlagOut)
        XCTAssertNil(r.show.bigText)
        XCTAssertNil(r.show.keysText)
    }

    func testDotsSitOverThePlateAndAVerdictTakesTheirPlace() async throws {
        XCTAssertEqual(L(.ko).plazaFlagProgress(done: 2, total: 5), "●●○○○")
        let r = try await rig()
        r.show.show(frame { $0.progress[3] = PlazaFlagProgress(done: 2, total: 5) }, clock: 1, dt: 0.016)
        XCTAssertEqual(r.show.progressTexts[3], "●●○○○")
        for i in 0..<8 where i != 3 { XCTAssertNil(r.show.progressTexts[i]) }
        let plate = r.scene.myActor
        let texts = r.scene.stage.camera?.children.compactMap { $0 as? PlazaSprite } ?? []
        let label = try XCTUnwrap(texts.first { abs($0.position.x - plate.namePlatePosition.x) < 0.01 && $0.position.y > plate.namePlateTop && !$0.isHidden })
        XCTAssertEqual(label.position.y - label.size.height / 2, plate.namePlateTop + 2, accuracy: 0.01)
        r.show.show(frame { $0.progress[3] = PlazaFlagProgress(done: 2, total: 5); $0.verdicts[3] = .pass }, clock: 1, dt: 0.016)
        XCTAssertNil(r.show.progressTexts[3])
        XCTAssertEqual(r.show.verdictTexts[3], L(.ko).plazaFlagGood)
        r.show.show(frame(), clock: 1, dt: 0.016)
        XCTAssertNil(r.show.progressTexts[3])
    }

    func testBotsStandAtTheirSeatsFacingAway() async throws {
        let r = try await rig()
        r.show.show(frame(), clock: 1, dt: 0.016)
        let seat = r.seats[6]
        let foot = PlazaWalker.footPoint(from: seat.tile, to: seat.tile, progress: 0)
        XCTAssertEqual(r.show.actor(6)!.characterX, foot.x, accuracy: 0.5)
        let texture = try XCTUnwrap((r.show.actor(6)!.worldNodes[1] as? PlazaSprite)?.texture)
        let pixel = texture.image.pixels[12, 15]
        XCTAssertEqual([pixel.r, pixel.g, pixel.b], [green.r, green.g, green.b], "the back frame, not the front")
        XCTAssertEqual(r.show.actor(6)!.characterY, PlazaMapData.map.pixelSize.height - foot.y, accuracy: 0.5)
    }

    /// The rig's seats are the ring's. Plates rise only when an earlier seat on the same row is near enough to touch: long names at zoom 1
    /// touch along the rows; short names, or a wider zoom, do not.
    func testPlatesRiseOnlyWhenSameRowNeighboursWouldTouch() async throws {
        let long = try await rig(zoom: 1, names: "AAAAAAAAAAAAAAAA")
        for k in 0..<2 { long.show.show(frame(), clock: 1 + Double(k), dt: 0.016); long.scene.update(1001 + Double(k) / 60) }
        let tiles = long.seats.map(\.tile)
        let widths = long.seats.indices.map { long.show.actor($0)!.namePlateWidth }
        XCTAssertGreaterThan((widths[1] + widths[0]) / 2 + 4, 64, "test precondition: the long plates touch two tiles apart")
        var lifted = 0
        for i in 0..<8 {
            let touches = (0..<i).contains { j in tiles[j].y == tiles[i].y && (widths[j] + widths[i]) / 2 + 4 > CGFloat(abs(tiles[j].x - tiles[i].x) * 32) }
            XCTAssertEqual(long.show.actor(i)!.plateLift > 0, touches, "seat \(i)")
            if touches { lifted += 1 }
        }
        XCTAssertGreaterThan(lifted, 0)
        let short = try await rig(zoom: 1, names: "봇")
        for k in 0..<2 { short.show.show(frame(), clock: 1 + Double(k), dt: 0.016); short.scene.update(1001 + Double(k) / 60) }
        XCTAssertTrue(short.seats.indices.filter { $0 != 3 }.allSatisfy { short.show.actor($0)?.plateLift == 0 })
        let wide = try await rig(zoom: 3, names: "AAAAAAAAAAAAAAAA")
        for k in 0..<2 { wide.show.show(frame(), clock: 1 + Double(k), dt: 0.016); wide.scene.update(1001 + Double(k) / 60) }
        XCTAssertTrue(wide.seats.indices.filter { $0 != 3 }.allSatisfy { wide.show.actor($0)?.plateLift == 0 }, "at zoom 3 two tiles are 192 points")
    }
}
