import XCTest
@testable import PokeTokenBar

/// The obstacle race's scene for one player, on a headless stage (no window, no frame clock: the tests send the frames).
@MainActor
final class PlazaRaceSceneTests: XCTestCase {
    private typealias Course = PlazaRaceCourse
    private let big = CGSize(width: 960, height: 640), small = CGSize(width: 600, height: 372)

    private final class Clock { var now: TimeInterval = 5000 }

    @MainActor private struct Rig {
        let scene: PlazaRaceScene, stage: PlazaHeadlessStage, clock: Clock
        let start: TimeInterval
        /// One frame at `ms` of the race (negative: the countdown).
        func frame(_ ms: Int) {
            clock.now = start + Double(ms + PlazaRace.countdown) / 1000
            scene.stageUpdate(clock.now)
        }
        /// Frames every `step` ms from `from` through `to`.
        func run(from: Int, to: Int, step: Int = 16) {
            var ms = from
            while ms <= to { frame(ms); ms += step }
        }
    }

    private func art() throws -> PlazaRaceArt {
        let sheet = try XCTUnwrap(PlatformPlaza.tileSheet(), "bundled plaza-tiles.png missing")
        return try XCTUnwrap(PlazaRaceArt(sheet: sheet, iceGloss: nil))
    }

    private func frames() -> PlazaCharacterFrames {
        let image = characterTestImage(width: 20, height: 30, opaque: [(2, 2), (17, 27)])
        return PlazaCharacterFrames(front: [PlazaFrame(image: image, delay: 0.1)], back: [PlazaFrame(image: image, delay: 0.1)])
    }

    private func plain() -> Course { .bare(floors: [.grass, .grass, .grass, .grass, .grass]) }

    private func rig(_ course: Course? = nil, size: CGSize? = nil, reduceMotion: Bool = false, picture: Bool = true,
                     stage: PlazaHeadlessStage? = nil) throws -> Rig {
        let stage = stage ?? PlazaHeadlessStage(size: size ?? big)
        let clock = Clock()
        let scene = PlazaRaceScene(course: course ?? plain(), art: try art(), stage: stage, nickname: "나", color: PlazaColor(hex: 0xFFFFFF),
                                   uptime: { clock.now }, reduceMotion: reduceMotion)
        scene.backingOverride = 2
        scene.currentModifiers = { [] }
        if picture { scene.setCharacter(frames()) }
        scene.takeStage()
        return Rig(scene: scene, stage: stage, clock: clock, start: clock.now)
    }

    private func key(_ code: UInt16, _ modifiers: PlazaModifiers = [], isRepeat: Bool = false) -> PlazaKeyEvent {
        PlazaKeyEvent(keyCode: code, characters: nil, isRepeat: isRepeat, modifiers: modifiers)
    }

    /// The sprite's middle in scene coordinates (the race's pictures stand on their bottom middle).
    private func middle(_ n: PlazaNode) -> CGPoint {
        let s = n as! PlazaSprite
        return CGPoint(x: s.position.x, y: s.position.y + s.size.height / 2)
    }

    private func maxZ(_ n: PlazaNode, above: CGFloat = 0) -> CGFloat {
        let z = above + n.zPosition
        return n.children.map { maxZ($0, above: z) }.reduce(z, max)
    }

    // MARK: the size

    func testTheTileSide() async {
        XCTAssertEqual(PlazaRaceScene.tileSide(viewport: CGSize(width: 600, height: 372), backing: 2), 32)
        XCTAssertEqual(PlazaRaceScene.tileSide(viewport: CGSize(width: 960, height: 640), backing: 2), 48)
        XCTAssertEqual(PlazaRaceScene.tileSide(viewport: CGSize(width: 1280, height: 800), backing: 1), 64)
        XCTAssertEqual(PlazaRaceScene.tileSide(viewport: CGSize(width: 960, height: 640), backing: 1.25), 51.2, accuracy: 0.0001)
        XCTAssertEqual(PlazaRaceScene.tileSide(viewport: CGSize(width: 10, height: 10), backing: 2), 8, "at least one device pixel a sheet pixel")
    }

    // MARK: taking and giving back the stage

    func testItCoversThePlazaAndGivesTheStageBack() async throws {
        let stage = PlazaHeadlessStage(size: big)
        let map = PlazaMapData.map
        let plaza = PlazaScene(map: map, mapImage: PlazaTileArt.plainGrassImage(map), start: map.spawn, zoom: 2, nickname: "나", stage: stage)
        pinPlazaClock(plaza)
        let before = stage.root.children, camera = stage.camera
        let plazaTop = stage.root.children.map { maxZ($0) }.max() ?? 0

        let r = try rig(stage: stage)
        XCTAssertTrue(stage.delegate === r.scene)
        XCTAssertTrue(stage.camera === r.scene.camera)
        XCTAssertFalse(stage.camera === camera)
        let root = try XCTUnwrap(stage.root.children.last)
        XCTAssertTrue(stage.root.children.dropLast().elementsEqual(before, by: ===), "the plaza's nodes stay where they were")
        XCTAssertEqual(root.zPosition, 100)
        XCTAssertGreaterThan(root.zPosition, plazaTop)
        let cover = try XCTUnwrap(r.scene.camera.children.first as? PlazaSprite)
        XCTAssertEqual(cover.size, big)
        XCTAssertNil(cover.texture)
        XCTAssertEqual(cover.color, PlazaFloat.stored(PlazaScene.forestColor))
        XCTAssertLessThan(cover.zPosition, r.scene.groundSprite.zPosition, "below everything of the race")

        r.scene.leaveStage()
        XCTAssertTrue(stage.root.children.elementsEqual(before, by: ===))
        plaza.takeStage()
        XCTAssertTrue(stage.camera === camera)
        XCTAssertTrue(stage.delegate === plaza)
        XCTAssertTrue(stage.root.children.elementsEqual(before, by: ===))
    }

    func testTheBarsHideWhatLiesOutsideThe18By11Tiles() async throws {
        for size in [big, small, CGSize(width: 1400, height: 900)] {
            let r = try rig(size: size)
            let s = r.scene.side, rect = r.scene.viewRect
            XCTAssertEqual(rect.width, 18 * s, accuracy: 0.001)
            XCTAssertEqual(rect.height, 11 * s, accuracy: 0.001)
            XCTAssertEqual(rect.midX, 0, accuracy: 1)
            XCTAssertEqual(rect.midY, 0, accuracy: 1)
            let bars = r.scene.camera.children.compactMap { $0 as? PlazaSprite }.filter { $0.zPosition > r.scene.groundSprite.zPosition && $0.texture == nil && $0.size.width > 0 }
            // The four bars and the window's outside: together with the rectangle they make the whole viewport.
            let outside = bars.reduce(0) { $0 + $1.size.width * $1.size.height }
            XCTAssertEqual(outside + rect.width * rect.height, size.width * size.height, accuracy: 1, "\(size)")
            for b in bars {
                let frame = CGRect(origin: b.position, size: b.size)
                XCTAssertFalse(PlazaTestGeometry.overlaps(frame, rect), "a bar lies over the course: \(size)")
            }
        }
    }

    // MARK: the run

    func testArrowsRunAfterTheCountdown() async throws {
        let r = try rig()
        let home = r.scene.runner.tile
        r.scene.stageKeyDown(key(PlazaKeyCode.up))
        r.run(from: -3000, to: -16)
        XCTAssertEqual(r.scene.runner.tile, home, "no running before the start")
        XCTAssertLessThan(r.scene.raceMilliseconds, 0)
        r.run(from: 0, to: 400)
        XCTAssertNotEqual(r.scene.runner.tile, home)
        XCTAssertEqual(r.scene.runner.tile.x, home.x)
        XCTAssertLessThan(r.scene.runner.tile.y, home.y)
    }

    func testTimeIsTheUptimeSinceTheStageWasTakenMinusTheCountdown() async throws {
        let r = try rig()
        r.clock.now = r.start + 1
        XCTAssertEqual(r.scene.raceMilliseconds, -2000)
        r.clock.now = r.start + 4.25
        XCTAssertEqual(r.scene.raceMilliseconds, 1250)
    }

    func testAReleasedKeyOrCommandStopsTheRunner() async throws {
        let r = try rig()
        r.scene.stageKeyDown(key(PlazaKeyCode.up))
        r.run(from: 0, to: 500)
        let tile = r.scene.runner.tile
        r.scene.stageKeyUp(keyCode: PlazaKeyCode.up)
        r.run(from: 516, to: 1500)
        XCTAssertGreaterThanOrEqual(r.scene.runner.tile.y, tile.y - 1, "one step more at most: the one under way")
        XCTAssertLessThanOrEqual(r.scene.runner.tile.y, tile.y)
        let r2 = try rig()
        var held: PlazaModifiers = []
        r2.scene.currentModifiers = { held }
        r2.scene.stageKeyDown(key(PlazaKeyCode.up))
        held = [.command]
        r2.run(from: 0, to: 1000)
        XCTAssertEqual(r2.scene.runner.tile, TilePoint(x: 7, y: r2.scene.course.startRow), "while Command is held the keys are released")
    }

    func testAResizeKeepsTheSameTilesInView() async throws {
        let r = try rig()
        r.scene.stageKeyDown(key(PlazaKeyCode.up))
        r.run(from: 0, to: 1000)
        let tile = r.scene.runner.tile
        func column(_ r: Rig) -> CGFloat {   // where the runner stands across the picture, in tiles from its left edge
            (r.scene.runnerActor.characterX - r.scene.camera.position.x - r.scene.viewRect.minX) / r.scene.side
        }
        let before = column(r)
        r.stage.size = small
        XCTAssertEqual(r.scene.runner.tile, tile)
        XCTAssertEqual(r.scene.side, 32)
        XCTAssertEqual(r.scene.viewRect.width, 18 * 32, accuracy: 0.001)
        XCTAssertEqual(r.scene.viewRect.height, 11 * 32, accuracy: 0.001)
        XCTAssertEqual(r.scene.groundSprite.size.width, 18 * 32, accuracy: 0.001)
        XCTAssertEqual(r.scene.groundSprite.size.height, CGFloat(r.scene.course.rows) * 32, accuracy: 0.001)
        XCTAssertEqual(column(r), before, accuracy: 0.03)
        XCTAssertEqual(r.scene.runnerActor.characterSize.height, 1.9 * 32, accuracy: 0.5, "the character follows the tile")
    }

    // MARK: the camera

    func testTheCameraAtTheStartInTheMiddleAndAtTheFinish() async throws {
        let r = try rig()
        let rows = CGFloat(r.scene.course.rows)
        r.frame(-3000)
        XCTAssertEqual(r.scene.cameraTopRow, r.scene.runner.foot.y - 8.875, accuracy: 0.0001, "the start: the runner on the third row from the bottom")
        XCTAssertLessThan(r.scene.cameraTopRow, rows - 11, "with the start zone behind it")
        r.scene.stageKeyDown(key(PlazaKeyCode.up))
        var sawMiddle = false
        for ms in stride(from: 0, through: 40000, by: 16) {
            r.frame(ms)
            let top = r.scene.cameraTopRow, foot = r.scene.runner.foot.y
            XCTAssertGreaterThanOrEqual(top, 0)
            XCTAssertLessThanOrEqual(top, rows - 11)
            if top > 0, top < rows - 11 {
                sawMiddle = true
                XCTAssertEqual(foot - top, 8.875, accuracy: 0.0001, "the foot stays on the third row from the bottom")
            }
            if r.scene.runner.finishedAt != nil { break }
        }
        XCTAssertTrue(sawMiddle)
        XCTAssertNotNil(r.scene.runner.finishedAt)
        r.run(from: r.scene.raceMilliseconds + 16, to: r.scene.raceMilliseconds + 400)
        XCTAssertEqual(r.scene.cameraTopRow, 0, "the finish: as high as the course goes")
    }

    // MARK: stars

    func testAHitRunnerShowsStarsUntilItCanRun() async throws {
        var course = plain()
        let y = course.startRow
        course.cannons = [Course.Cannon(tile: TilePoint(x: 0, y: y), direction: .right, phase: 0)]   // its ball reaches column 7 at 813 ms
        let r = try rig(course)
        var stunned = 0
        for ms in stride(from: 0, through: 2500, by: 8) {
            r.frame(ms)
            let isStunned = r.scene.runner.isStunned(at: ms)
            XCTAssertEqual(!r.scene.stars.root.isHidden, isStunned, "at \(ms) ms")
            if isStunned { stunned += 1 }
        }
        XCTAssertGreaterThan(stunned, 50, "the ball hit and stunned the runner")
    }

    func testTheStarsTurnUnlessMotionIsReduced() async throws {
        var course = plain()
        course.cannons = [Course.Cannon(tile: TilePoint(x: 0, y: course.startRow), direction: .right, phase: 0)]
        func starPositions(reduce: Bool, at ms: Int) throws -> [CGPoint] {
            let r = try rig(course, reduceMotion: reduce)
            for t in stride(from: 0, through: ms, by: 8) { r.frame(t) }
            XCTAssertTrue(r.scene.runner.isStunned(at: ms))
            let c = r.scene.runnerActor
            return r.scene.stars.root.children.map { CGPoint(x: $0.position.x - c.characterX, y: $0.position.y - c.characterY) }
        }
        // The knock lasts 140 ms; from 1000 ms the runner stands still for the rest of the stun.
        XCTAssertNotEqual(try starPositions(reduce: false, at: 1000), try starPositions(reduce: false, at: 1088))
        XCTAssertEqual(try starPositions(reduce: true, at: 1000), try starPositions(reduce: true, at: 1088))
    }

    func testAProtectedRunnerBlinksAndAStillOneDoesNot() async throws {
        var course = plain()
        course.cannons = [Course.Cannon(tile: TilePoint(x: 0, y: course.startRow), direction: .right, phase: 0)]
        let r = try rig(course)
        func opacity(at ms: Int) -> CGFloat { r.frame(ms); return r.scene.runnerActor.characterOpacity }
        r.run(from: 0, to: 1000, step: 8)
        XCTAssertTrue(r.scene.runner.isProtected(at: 1000))
        XCTAssertEqual(opacity(at: 1200), 0.4, accuracy: 0.001)    // 1200 mod 400 = 0: the first half of a blink
        XCTAssertEqual(opacity(at: 1304), 0.4, accuracy: 0.001)    // still the first half: 1304 mod 400 = 104
        XCTAssertEqual(opacity(at: 1400), 1, accuracy: 0.001)      // the second half
        XCTAssertEqual(opacity(at: 1600), 0.4, accuracy: 0.001)
        XCTAssertEqual(opacity(at: 1800), 1, accuracy: 0.001)
        let still = try rig(course, reduceMotion: true)
        still.run(from: 0, to: 1000, step: 8)
        for ms in [1200, 1304, 1500, 1700] {
            still.frame(ms)
            XCTAssertEqual(still.scene.runnerActor.characterOpacity, 0.4, accuracy: 0.001, "reduced motion: dim throughout, not blinking")
        }
        r.run(from: 2008, to: 3000, step: 8)
        XCTAssertFalse(r.scene.runner.isProtected(at: 3000))
        XCTAssertEqual(r.scene.runnerActor.characterOpacity, 1, accuracy: 0.001)
    }

    // MARK: depth

    func testARunnerIsDrawnBehindAGateItHasPassed() async throws {
        var course = plain()
        let row = course.startRow - 3
        course.gates = [Course.Gate(row: row, phase: 0, openings: Array(repeating: [0, 1, 2], count: 8))]
        let r = try rig(course)
        r.scene.stageKeyDown(key(PlazaKeyCode.up))
        let wall = try XCTUnwrap(r.scene.wallSprites.first)
        var inFront = 0, behind = 0
        for ms in stride(from: 0, through: 3000, by: 8) {
            r.frame(ms)
            let isInFront = r.scene.runnerActor.characterZ > wall.zPosition
            XCTAssertEqual(isInFront, r.scene.runner.foot.y > Double(row) + 0.5, "at \(ms) ms, foot \(r.scene.runner.foot.y)")
            if isInFront { inFront += 1 } else { behind += 1 }
        }
        XCTAssertGreaterThan(inFront, 50)
        XCTAssertGreaterThan(behind, 50)
        XCTAssertEqual(wall.zPosition, 1 + (CGFloat(row) + 0.5) / CGFloat(course.rows), accuracy: 0.0001, "the base of a gate is the middle of its row")
    }

    // MARK: where things stand, at two sizes

    func testTheRunnerStandsOnItsTile() async throws {
        for size in [big, small] {
            let r = try rig(size: size)
            r.frame(-3000)
            let s = r.scene.side, h = CGFloat(r.scene.course.rows) * s, c = r.scene.runnerActor
            let tile = r.scene.runner.tile
            XCTAssertEqual(c.characterX, (2 + CGFloat(tile.x) + 0.5) * s, accuracy: 1, "\(size)")
            XCTAssertEqual(c.characterY, h - (CGFloat(tile.y) + 0.875) * s, accuracy: 1, "\(size)")
        }
    }

    func testALogStandsWhereTheHazardsPutIt() async throws {
        var course = plain()
        let hill = Course.LogHill(rows: 20..<33, phase: 100, gaps: [0, 3, 6, 9, 0, 3, 6, 9])
        course.logHills = [hill]
        for size in [big, small] {
            let r = try rig(course, size: size)
            let s = r.scene.side, h = CGFloat(course.rows) * s
            for ms in [1234, 2500, 5000] {
                r.frame(ms)
                let rows = PlazaRaceHazards.logs(hill, at: ms)
                XCTAssertFalse(rows.isEmpty)
                let shown = r.scene.logSprites[0].filter { !$0.isHidden }
                let wanted = rows.flatMap { row in Course.logColumns(gap: row.gap).map { (x: (2 + CGFloat($0) + 1.5) * s, y: h - CGFloat(row.y) * s) } }
                XCTAssertEqual(shown.count, wanted.count, "\(size) at \(ms)")
                for w in wanted {
                    XCTAssertTrue(shown.contains { abs(middle($0).x - w.x) < 1 && abs(middle($0).y - w.y) < 1 }, "\(size) at \(ms): a log over \(w)")
                }
                for l in shown { XCTAssertEqual(l.size.width, CGFloat(try art().log.width) * s / 32, accuracy: 1, "the picture's proportions: 32 pixels a tile") }
            }
        }
    }

    func testBeforeTheStartThePiecesStandAsAtZero() async throws {
        var course = plain()
        course.logHills = [Course.LogHill(rows: 20..<33, phase: 100, gaps: [0, 3, 6, 9, 0, 3, 6, 9])]
        course.cannons = [Course.Cannon(tile: TilePoint(x: 0, y: 40), direction: .right, phase: 100)]
        let r = try rig(course)
        func snapshot() -> [CGPoint] { (r.scene.logSprites[0] + r.scene.ballSprites).filter { !$0.isHidden }.map(\.position) }
        r.frame(0)
        let atZero = snapshot()
        XCTAssertFalse(atZero.isEmpty)
        r.frame(-2000)
        XCTAssertEqual(snapshot(), atZero)
    }

    func testABallStandsWhereTheHazardsPutIt() async throws {
        var course = plain()
        let right = Course.Cannon(tile: TilePoint(x: 0, y: 40), direction: .right, phase: 300)
        let left = Course.Cannon(tile: TilePoint(x: 13, y: 50), direction: .left, phase: 900)
        course.cannons = [right, left]
        for size in [big, small] {
            let r = try rig(course, size: size)
            let s = r.scene.side, h = CGFloat(course.rows) * s
            for ms in [500, 1000, 1700] {
                r.frame(ms)
                for (i, cannon) in course.cannons.enumerated() {
                    let sprite = r.scene.ballSprites[i]
                    guard let x = PlazaRaceHazards.ball(cannon, at: ms) else { XCTAssertTrue(sprite.isHidden); continue }
                    XCTAssertFalse(sprite.isHidden)
                    XCTAssertEqual(middle(sprite).x, (2 + CGFloat(x)) * s, accuracy: 1, "\(size) at \(ms)")
                    XCTAssertEqual(sprite.position.y + sprite.size.height / 2, h - (CGFloat(cannon.tile.y) + 0.5) * s, accuracy: s / 4, "the middle of its row")
                }
            }
        }
    }

    func testAGateStandsWhereTheHazardsPutIt() async throws {
        var course = plain()
        let gate = Course.Gate(row: 40, phase: 0, openings: [[0], [1, 2], [0, 1, 2], [], [2], [1], [0, 2], [0, 1]])
        course.gates = [gate]
        let a = try art()
        for size in [big, small] {
            let r = try rig(course, size: size)
            let s = r.scene.side, h = CGFloat(course.rows) * s
            for ms in [100, 2600, 5100, 7600, 10100] {
                r.frame(ms)
                let wall = r.scene.wallSprites[0]
                XCTAssertEqual(wall.position.x, 9 * s, accuracy: 1, "the wall is across the lane")
                XCTAssertEqual(wall.position.y, h - 41 * s, accuracy: 1, "its foot is the bottom of its row")
                XCTAssertEqual(wall.size.width, 14 * s, accuracy: 1)
                let open = PlazaRaceHazards.openDoors(gate, at: ms)
                for door in 0..<3 {
                    let d = r.scene.doorSprites[0][door]
                    XCTAssertEqual(d.position.x, (2 + CGFloat(Course.doorColumns(door).lowerBound) + 1.5) * s, accuracy: 2, "door \(door) at \(ms)")
                    let want: PlazaImage = open.contains(door) ? a.gateOpen : a.gateClosed
                    XCTAssertEqual(d.texture?.image.pixels.bytes, want.pixels.bytes, "door \(door) at \(ms)")
                    XCTAssertGreaterThan(d.zPosition, wall.zPosition, "the doors are over the wall")
                }
            }
        }
    }

    func testTheDoorsShakeOnlyJustBeforeTheyChangeAndNotWhenMotionIsReduced() async throws {
        var course = plain()
        let gate = Course.Gate(row: 40, phase: 0, openings: Array(repeating: [0, 1], count: 8))
        course.gates = [gate]
        func xs(_ r: Rig, _ ms: [Int]) -> Set<CGFloat> { Set(ms.map { r.frame($0); return r.scene.doorSprites[0][0].position.x }) }
        let r = try rig(course)
        XCTAssertEqual(xs(r, [100, 140, 180, 220]).count, 1, "calm while the doors stay")
        XCTAssertGreaterThan(xs(r, [2000, 2040, 2080, 2120, 2160, 2200, 2240]).count, 1, "shaking in the last 500 ms")
        XCTAssertEqual(xs(try rig(course, reduceMotion: true), [2000, 2040, 2080, 2120, 2160, 2200, 2240]).count, 1)
    }

    func testCratesStandOnEveryBoxSpot() async throws {
        let course = plain()
        for size in [big, small] {
            let r = try rig(course, size: size)
            let s = r.scene.side, h = CGFloat(course.rows) * s
            r.frame(100)
            XCTAssertEqual(r.scene.crateSprites.count, course.boxRows.count * PlazaRace.boxColumns.count)
            for row in course.boxRows {
                for col in PlazaRace.boxColumns {
                    let want = CGPoint(x: (2 + CGFloat(col) + 0.5) * s, y: h - (CGFloat(row + 1) * s - 2 * s / 32))
                    XCTAssertTrue(r.scene.crateSprites.contains { abs($0.position.x - want.x) < 1 && abs($0.position.y - want.y) < 1 }, "\(size): a crate at \(col), \(row)")
                }
            }
        }
    }

    func testTheRunnerSwimsBesideABridgeAndDrawsNoRingInAPit() async throws {
        let water = Course.bare(floors: [.water, .grass, .grass, .grass, .grass])
        let r = try rig(water)
        let band = water.sections[0].rows
        // Put the runner on a water tile by walking it there: up through the flag band and into the section's lower band.
        r.scene.stageKeyDown(key(PlazaKeyCode.right))   // the stone bridge covers the middle: swim beside it
        var swam = false
        for ms in stride(from: 0, through: 60000, by: 16) {
            r.frame(ms)
            if ms == 704 { r.scene.stageKeyUp(keyCode: PlazaKeyCode.right); r.scene.stageKeyDown(key(PlazaKeyCode.up)) }
            if r.scene.runner.isSwimming(water) {
                swam = true
                XCTAssertTrue(r.scene.runnerActor.isSwimRingVisible)
                XCTAssertLessThan(r.scene.runnerActor.visibleSpriteHeight, r.scene.runnerActor.fullSpriteHeight)
                let clip = try XCTUnwrap(r.scene.runnerActor.submergedBodyClip)
                let s = r.scene.side, h = CGFloat(water.rows) * s
                XCTAssertEqual(clip.width, 14 * s, accuracy: 0.01, "the full lane")
                XCTAssertEqual(clip.height, 4 * s, accuracy: 0.01, "four rows")
                XCTAssertEqual(clip.minX, 2 * s, accuracy: 0.01)
                let rows = r.scene.runner.bodyTile.y
                let lower = rows < band.lowerBound + 4 ? band.lowerBound : band.lowerBound + 7
                XCTAssertEqual(clip.minY, h - CGFloat(lower + 4) * s, accuracy: 0.01)
                break
            }
        }
        XCTAssertTrue(swam)

        var pits = plain()
        let y = pits.startRow - 3
        pits.pits = Set((0..<14).flatMap { x in [TilePoint(x: x, y: y), TilePoint(x: x, y: y + 1)] })
        let p = try rig(pits)
        p.scene.stageKeyDown(key(PlazaKeyCode.up))
        var inPit = false
        for ms in stride(from: 0, through: 4000, by: 16) {
            p.frame(ms)
            if p.scene.runner.isSwimming(pits) {
                inPit = true
                XCTAssertFalse(p.scene.runnerActor.isSwimRingVisible, "a pit has no ripple")
                XCTAssertNil(p.scene.runnerActor.submergedBodyClip)
                XCTAssertLessThan(p.scene.runnerActor.visibleSpriteHeight, p.scene.runnerActor.fullSpriteHeight, "the body is still cut")
                break
            }
        }
        XCTAssertTrue(inPit)
    }

    // MARK: keys

    func testTheKeys() async throws {
        let r = try rig()
        var log: [String] = []
        r.scene.onExit = { log.append("exit") }
        r.scene.onAgain = { log.append("again \($0)") }
        r.scene.onCloseRequest = { log.append("close") }
        r.scene.stageKeyDown(key(PlazaKeyCode.escape))
        r.scene.stageKeyDown(key(PlazaKeyCode.space))
        r.scene.stageKeyDown(key(PlazaKeyCode.n))
        r.scene.stageKeyDown(key(PlazaKeyCode.w, [.command]))
        XCTAssertEqual(log, ["exit", "again false", "again true", "close"])
        log = []
        for code in [PlazaKeyCode.escape, PlazaKeyCode.space, PlazaKeyCode.n] { r.scene.stageKeyDown(key(code, isRepeat: true)) }
        r.scene.stageKeyDown(key(PlazaKeyCode.w, [.command], isRepeat: true))
        r.scene.stageKeyDown(key(PlazaKeyCode.w))                    // W alone is not a request
        r.scene.stageKeyDown(key(15))                                // R does nothing any more
        r.scene.stageKeyDown(key(PlazaKeyCode.returnKey))
        XCTAssertEqual(log, [])
    }

    func testCommandWithAnArrowDoesNotWalkAndARepeatDoesNothing() async throws {
        let r = try rig()
        let home = r.scene.runner.tile
        r.scene.stageKeyDown(key(PlazaKeyCode.up, [.command]))
        r.run(from: 0, to: 1000)
        XCTAssertEqual(r.scene.runner.tile, home)
        r.scene.stageKeyDown(key(PlazaKeyCode.up, isRepeat: true))
        r.run(from: 1016, to: 2000)
        XCTAssertEqual(r.scene.runner.tile, home, "a repeat is not a press")
        r.scene.stageKeyDown(key(PlazaKeyCode.up))
        r.run(from: 2016, to: 3000)
        XCTAssertNotEqual(r.scene.runner.tile, home)
    }

    func testReleaseAllKeysStopsTheRunner() async throws {
        let r = try rig()
        let home = r.scene.runner.tile
        r.scene.stageKeyDown(key(PlazaKeyCode.up))
        r.scene.releaseAllKeys()
        r.run(from: 0, to: 1000)
        XCTAssertEqual(r.scene.runner.tile, home)
    }

    // MARK: texts

    func testTheTexts() async throws {
        let l = L(.ko)
        func texts(_ ms: Int, _ finished: Int? = nil) -> (center: String?, scale: CGFloat, top: String?, hint: String?) {
            let t = PlazaRaceScene.texts(ms: ms, finishedAt: finished)
            return (t.center?.text, t.center?.scale ?? 0, t.top, t.hint)
        }
        XCTAssertEqual(texts(-3000).center, "3")
        XCTAssertEqual(texts(-2001).center, "3")
        XCTAssertEqual(texts(-2000).center, "2")
        XCTAssertEqual(texts(-1000).center, "1")
        XCTAssertEqual(texts(-1).center, "1")
        XCTAssertEqual(texts(0).center, l.plazaRaceGo)
        XCTAssertEqual(texts(799).center, l.plazaRaceGo)
        XCTAssertNil(texts(800).center)
        XCTAssertEqual(texts(-1).scale, 3)
        XCTAssertEqual(texts(0).scale, 3)
        XCTAssertEqual(texts(-1).top, "0:00")
        XCTAssertEqual(texts(23_999).top, "0:23")
        XCTAssertEqual(texts(61_000).top, "1:01")
        XCTAssertNil(texts(23_000).hint)
        let done = texts(40_000, 31_250)
        XCTAssertEqual(done.center, l.plazaRaceFinished(time: "0:31.2"))
        XCTAssertEqual(done.hint, l.plazaRaceHint)
        XCTAssertNil(done.top)
        XCTAssertEqual(texts(40_000, 125_900).center, l.plazaRaceFinished(time: "2:05.9"))
    }

    func testTheTextSpritesShowTheTextAndAreRebuiltOnlyWhenItChanges() async throws {
        let r = try rig()
        r.frame(-2500)
        XCTAssertEqual(r.scene.shownTexts.center, "3")
        XCTAssertEqual(r.scene.shownTexts.top, "0:00")
        let built = r.scene.textBuilds
        XCTAssertGreaterThan(built, 0)
        for ms in stride(from: -2480, through: -2100, by: 16) { r.frame(ms) }
        XCTAssertEqual(r.scene.textBuilds, built, "the same text, scale and size: not drawn again")
        r.frame(-1500)
        XCTAssertEqual(r.scene.shownTexts.center, "2")
        XCTAssertEqual(r.scene.textBuilds, built + 1)
        r.stage.size = small
        XCTAssertGreaterThan(r.scene.textBuilds, built + 1, "a new size draws it again")
        r.frame(5000)
        XCTAssertNil(r.scene.shownTexts.center)
        XCTAssertEqual(r.scene.shownTexts.top, "0:05")
    }

    func testTheFinishShowsTheTimeAndTheKeys() async throws {
        let r = try rig()
        r.scene.stageKeyDown(key(PlazaKeyCode.up))
        for ms in stride(from: 0, through: 40000, by: 16) {
            r.frame(ms)
            if r.scene.runner.finishedAt != nil { break }
        }
        let done = try XCTUnwrap(r.scene.runner.finishedAt)
        r.frame(done + 100)
        XCTAssertEqual(r.scene.shownTexts.hint, L(.ko).plazaRaceHint)
        let line = try XCTUnwrap(r.scene.shownTexts.center)
        XCTAssertEqual(line, L(.ko).plazaRaceFinished(time: "0:" + String(line.suffix(4))), "the time the runner finished in: \(line)")
    }

    // MARK: the tree

    func testNoSpriteIsAddedPerFrame() async throws {
        let course = Course.make(seed: 3, round: 1)
        let r = try rig(course)
        r.scene.stageKeyDown(key(PlazaKeyCode.up))
        for k in 0..<10 { r.frame(-3000 + k * 33) }
        let after10 = r.stage.root.descendantCount
        for k in 10..<1000 { r.frame(-3000 + k * 33) }
        XCTAssertEqual(r.stage.root.descendantCount, after10)
        XCTAssertEqual(r.scene.updateCount, 1000)
    }

    func testAFrameWithABadClockCountsAsZero() async throws {
        let r = try rig()
        r.scene.stageKeyDown(key(PlazaKeyCode.up))
        r.frame(0)
        r.scene.stageUpdate(TimeInterval.nan)
        r.scene.stageUpdate(r.clock.now - 10)   // backwards
        r.scene.stageUpdate(TimeInterval.infinity)
        r.frame(100)
        XCTAssertEqual(r.scene.updateCount, 5)
    }

    // MARK: pause, a late picture, a resize

    func testAPauseLosesKeyUpsSoItReleasesTheKeys() async throws {
        let r = try rig()
        r.scene.stageKeyDown(key(PlazaKeyCode.up))
        r.run(from: 0, to: 500)
        let tile = r.scene.runner.tile
        r.scene.stagePausedChanged(true)   // the key-up that comes now is lost
        r.scene.stagePausedChanged(false)
        r.run(from: 60500, to: 62000)      // a minute later on the race's clock
        XCTAssertGreaterThanOrEqual(r.scene.runner.tile.y, tile.y - 1, "no more than the step under way")
        XCTAssertLessThanOrEqual(r.scene.runner.tile.y, tile.y)
    }

    func testAPictureThatArrivesLateWhileSwimmingFitsAtTheNextFrame() async throws {
        let water = Course.bare(floors: [.water, .grass, .grass, .grass, .grass])
        let r = try rig(water, picture: false)
        r.scene.stageKeyDown(key(PlazaKeyCode.right))
        var ms = 0
        while !r.scene.runner.isSwimming(water), ms < 60000 {
            r.frame(ms)
            if ms == 704 { r.scene.stageKeyUp(keyCode: PlazaKeyCode.right); r.scene.stageKeyDown(key(PlazaKeyCode.up)) }
            ms += 16
        }
        XCTAssertTrue(r.scene.runner.isSwimming(water))
        XCTAssertEqual(r.scene.runnerActor.fullSpriteHeight, 0, "no picture yet")
        r.scene.setCharacter(frames())
        r.frame(ms)
        let a = r.scene.runnerActor
        XCTAssertEqual(a.fullSpriteHeight, 1.9 * r.scene.side, accuracy: 0.5, "the box")
        XCTAssertLessThan(a.visibleSpriteHeight, a.fullSpriteHeight, "the swim cut")
        XCTAssertTrue(a.isSwimRingVisible)
    }

    func testAPictureThatArrivesLateWhileStunnedPutsTheStarsOnTheHead() async throws {
        var course = plain()
        course.cannons = [Course.Cannon(tile: TilePoint(x: 0, y: course.startRow), direction: .right, phase: 0)]
        let r = try rig(course, picture: false)
        for ms in stride(from: 0, through: 1000, by: 8) { r.frame(ms) }
        XCTAssertTrue(r.scene.runner.isStunned(at: 1000))
        r.scene.setCharacter(frames())
        r.frame(1008)
        let a = r.scene.runnerActor
        XCTAssertEqual(a.characterSize.height, 1.9 * r.scene.side, accuracy: 0.5)
        let stars = r.scene.stars.root.children
        let middleY = stars.map { $0.position.y }.reduce(0, +) / CGFloat(stars.count)
        XCTAssertEqual(middleY - a.characterY, a.visibleSpriteHeight, accuracy: 0.01, "the stars circle over the head")
    }

    func testAResizeMovesTheCoverTheBarsAndThePieces() async throws {
        let course = (1...50).lazy.map { Course.make(seed: UInt64($0), round: 1) }.first { !$0.gates.isEmpty && !$0.boxRows.isEmpty }!
        let r = try rig(course)
        r.frame(-3000)
        r.stage.size = small
        r.frame(-3000)
        let fresh = try rig(course, size: small)
        fresh.frame(-3000)
        let cover = try XCTUnwrap(r.scene.camera.children.first as? PlazaSprite)
        XCTAssertEqual(cover.size, small)
        func bars(_ r: Rig) -> [PlazaSprite] {
            r.scene.camera.children.compactMap { $0 as? PlazaSprite }.filter { $0.zPosition == 20 }
        }
        let rect = r.scene.viewRect
        XCTAssertEqual(rect.width, 18 * 32, accuracy: 0.001)
        let shown = bars(r).filter { !$0.isHidden }
        let outside = shown.reduce(0) { $0 + $1.size.width * $1.size.height }
        XCTAssertEqual(outside + rect.width * rect.height, small.width * small.height, accuracy: 1)
        for b in shown { XCTAssertFalse(PlazaTestGeometry.overlaps(CGRect(origin: b.position, size: b.size), rect)) }
        XCTAssertFalse(r.scene.wallSprites.isEmpty)
        XCTAssertFalse(r.scene.crateSprites.isEmpty)
        for (a, b) in zip(r.scene.wallSprites + r.scene.crateSprites, fresh.scene.wallSprites + fresh.scene.crateSprites) {
            XCTAssertEqual(a.size, b.size)
            XCTAssertEqual(a.position, b.position)
        }
        func text(_ r: Rig) throws -> PlazaSprite {
            try XCTUnwrap(r.scene.camera.children.compactMap { $0 as? PlazaSprite }.first { $0.zPosition == 30 && !$0.isHidden })
        }
        XCTAssertEqual(try text(r).size, try text(fresh).size)
        XCTAssertEqual(try text(r).position, try text(fresh).position)
    }
}
