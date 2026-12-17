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
        r.clock.now += 1                   // a real pause, not the watchdog's kick (review M2)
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

    // MARK: team mode

    private func teamRig(_ course: Course? = nil, seat: Int = 0, players: Int = 2, round: Int = 1, reduceMotion: Bool = false,
                         size: CGSize? = nil, me: String = "me") throws -> Rig {
        let stage = PlazaHeadlessStage(size: size ?? big)
        let clock = Clock()
        let scene = PlazaRaceScene(course: course ?? plain(), art: try art(), stage: stage, nickname: "나", color: PlazaColor(hex: 0xFFFFFF),
                                   uptime: { clock.now }, reduceMotion: reduceMotion,
                                   mode: .team(game: "g", round: round, seat: seat, players: players, stage: 1), me: me)
        scene.backingOverride = 2
        scene.currentModifiers = { [] }
        scene.setCharacter(frames())
        scene.takeStage()
        return Rig(scene: scene, stage: stage, clock: clock, start: clock.now)
    }

    private func rival(_ id: String, seat: Int, at tile: TilePoint?, round: Int = 1, game: String = "g", stunned: Bool? = nil,
                       protected: Bool? = nil, away: Bool? = nil, finishMs: Int? = nil, jumping: Bool? = nil) -> PlazaRaceRival {
        let run = tile.map { PlazaRaceRun(game: game, round: round, tile: $0, facing: .up, stunned: stunned, jumping: jumping, protected: protected,
                                           away: away, finishMs: finishMs) }
        return PlazaRaceRival(id: id, seat: seat, nickname: id, color: PlazaColor(hex: 0xFFAA00), run: run)
    }

    func testATeamRunnerStartsOnItsSeatsTile() async throws {
        let r = try teamRig(seat: 2, players: 4)
        XCTAssertEqual(r.scene.runner.tile, TilePoint(x: 8, y: r.scene.course.startRow))
        XCTAssertEqual(r.scene.runner.tile, PlazaRace.startTile(seat: 2, of: 4, row: r.scene.course.startRow))
    }

    func testTheRunStartsAtTheGivenUptime() async throws {
        let r = try teamRig()
        r.scene.takeStage(runningAt: r.clock.now + 8)
        XCTAssertEqual(r.scene.raceMilliseconds, -8000)
        r.clock.now += 8
        XCTAssertEqual(r.scene.raceMilliseconds, 0)
    }

    func testRivalsStandOnTheirLastToldTileAndBlockMe() async throws {
        let r = try teamRig()
        let y = r.scene.course.startRow
        let home = r.scene.runner.tile
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: home.x + 1, y: y))])
        r.scene.stageKeyDown(key(PlazaKeyCode.right))
        r.run(from: 0, to: 600)
        XCTAssertEqual(r.scene.runner.tile, home, "the rival blocks the way")
        XCTAssertEqual(r.scene.runner.facing, .right, "and I turn to it")
        // The told tile blocks at once, though the rival is still drawn where it was.
        r.scene.stageKeyUp(keyCode: PlazaKeyCode.right)
        let r2 = try teamRig()
        r2.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: home.x + 2, y: y))])
        r2.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: home.x + 1, y: y))])
        r2.scene.stageKeyDown(key(PlazaKeyCode.right))
        r2.frame(0)
        r2.frame(16)
        XCTAssertEqual(r2.scene.field.blocking, [TilePoint(x: home.x + 1, y: y)])
        XCTAssertEqual(r2.scene.runner.tile, home, "blocked by the told tile, not by the one it is drawn on")
    }

    func testARivalWithoutARunForThisRoundStandsOnItsStartTile() async throws {
        let r = try teamRig(seat: 0, players: 2, round: 2)
        let y = r.scene.course.startRow
        let start = PlazaRace.startTile(seat: 1, of: 2, row: y)
        let far = TilePoint(x: 1, y: y - 5)
        r.scene.setRivals([rival("none", seat: 1, at: nil), rival("old", seat: 1, at: far, round: 1), rival("other", seat: 1, at: far, round: 2, game: "x")])
        XCTAssertEqual(r.scene.field.rivals.map(\.tile), [start, start, start])
        r.scene.setRivals([rival("none", seat: 1, at: far, round: 2)])
        XCTAssertEqual(r.scene.field.rivals.map(\.tile), [far], "a run of this round and game is believed")
    }

    func testARivalThatRunsFasterThanTheStepIsDrawnKeepingUpWithItsToldTiles() async throws {
        let r = try teamRig()
        let x = 10, y0 = r.scene.course.startRow
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: x, y: y0))])
        var told = y0, lastDrawn = y0, worstGap = 0, biggestJump = 0
        for ms in stride(from: 0, through: 3000, by: 16) {
            if ms > 0, ms % 120 < 16 {   // a new tile every 120 ms: the sprint pace
                told -= 1
                r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: x, y: told))])
            }
            r.frame(ms)
            let drawn = try XCTUnwrap(r.scene.field.rivals.first).drawn.y
            worstGap = max(worstGap, drawn - told)
            biggestJump = max(biggestJump, abs(drawn - lastDrawn))
            lastDrawn = drawn
        }
        XCTAssertLessThanOrEqual(worstGap, 1, "the drawn rival stays within one tile of its told tile")
        XCTAssertLessThanOrEqual(biggestJump, 1, "and never jumps")
    }

    func testARivalFollowsItsToldTilesOneStepAtATime() async throws {
        let r = try teamRig()
        let y = r.scene.course.startRow, x = 10
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: x, y: y))])
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: x, y: y - 1))])
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: x, y: y - 2))])
        let a = try XCTUnwrap(r.scene.rivalActor("a"))
        r.frame(0)
        let startY = a.characterY
        XCTAssertEqual(r.scene.field.rivals[0].tile, TilePoint(x: x, y: y - 2))
        XCTAssertEqual(r.scene.field.rivals[0].drawn, TilePoint(x: x, y: y))
        r.frame(50)
        XCTAssertEqual(r.scene.field.rivals[0].drawn, TilePoint(x: x, y: y), "a quarter of the first step")
        XCTAssertGreaterThan(a.characterY, startY, "moving up the screen")
        r.frame(150)
        XCTAssertEqual(r.scene.field.rivals[0].drawn, TilePoint(x: x, y: y - 1))
        r.frame(350)
        XCTAssertEqual(r.scene.field.rivals[0].drawn, TilePoint(x: x, y: y - 2), "after the second step began")
        r.frame(600)
        XCTAssertEqual(r.scene.field.rivals[0].drawn, TilePoint(x: x, y: y - 2))
        let s = r.scene.side, h = CGFloat(r.scene.course.rows) * s
        XCTAssertEqual(a.characterY, h - (CGFloat(y - 2) + 0.875) * s, accuracy: 1)
        XCTAssertEqual(a.characterX, (2 + CGFloat(x) + 0.5) * s, accuracy: 1)
    }

    func testRivalsShowStarsBlinkAndSwimFromTheirRun() async throws {
        let y0 = plain().startRow
        var course = plain()
        course.pits = Set((0..<14).flatMap { x in [TilePoint(x: x, y: y0 - 3), TilePoint(x: x, y: y0 - 2)] })
        let r = try teamRig(course)
        let pit = TilePoint(x: 10, y: y0 - 3), dry = TilePoint(x: 11, y: y0)
        r.scene.setRivals([rival("hit", seat: 1, at: dry, stunned: true, protected: true), rival("pit", seat: 2, at: pit)])
        for id in ["hit", "pit"] { r.scene.setRivalFrames(id, frames()) }
        r.frame(0)
        XCTAssertFalse(r.scene.rivalStars("hit")!.root.isHidden)
        XCTAssertTrue(r.scene.rivalStars("pit")!.root.isHidden)
        let hit = try XCTUnwrap(r.scene.rivalActor("hit")), swimmer = try XCTUnwrap(r.scene.rivalActor("pit"))
        XCTAssertEqual(hit.characterOpacity, 0.4, accuracy: 0.001)      // 0 mod 400 < 200
        r.frame(300)
        XCTAssertEqual(hit.characterOpacity, 1, accuracy: 0.001)
        XCTAssertEqual(swimmer.characterOpacity, 1, accuracy: 0.001)
        XCTAssertLessThan(swimmer.visibleSpriteHeight, swimmer.fullSpriteHeight, "a rival in a pit is cut to its top")
        XCTAssertFalse(swimmer.isSwimRingVisible, "a pit has no ripple")
        XCTAssertEqual(hit.visibleSpriteHeight, hit.fullSpriteHeight, accuracy: 0.001)
        r.scene.setRivals([rival("hit", seat: 1, at: dry), rival("pit", seat: 2, at: pit)])
        r.frame(316)
        XCTAssertTrue(r.scene.rivalStars("hit")!.root.isHidden, "no stars once the run says it can run")
        // Water draws the ring.
        let water = Course.bare(floors: [.water, .grass, .grass, .grass, .grass])
        let w = try teamRig(water)
        let wet = try XCTUnwrap((0..<water.rows).lazy.flatMap { y in (0..<14).map { TilePoint(x: $0, y: y) } }.first { water.isSoft($0) })
        w.scene.setRivals([rival("w", seat: 1, at: wet)])
        w.scene.setRivalFrames("w", frames())
        w.frame(0)
        XCTAssertTrue(w.scene.rivalActor("w")!.isSwimRingVisible)
        // Reduced motion: dim all the time, and the stars do not turn.
        let still = try teamRig(course, reduceMotion: true)
        still.scene.setRivals([rival("hit", seat: 1, at: dry, stunned: true, protected: true)])
        still.scene.setRivalFrames("hit", frames())
        let positions = { still.scene.rivalStars("hit")!.root.children.map(\.position) }
        still.frame(0)
        let first = positions()
        for ms in [100, 300, 500] {
            still.frame(ms)
            XCTAssertEqual(still.scene.rivalActor("hit")!.characterOpacity, 0.4, accuracy: 0.001)
        }
        XCTAssertEqual(positions(), first)
    }

    func testAFinishedRivalDoesNotBlock() async throws {
        let r = try teamRig()
        let y = r.scene.course.startRow, home = r.scene.runner.tile
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: home.x, y: y - 1), finishMs: 30000)])
        XCTAssertTrue(r.scene.field.blocking.isEmpty)
        r.scene.stageKeyDown(key(PlazaKeyCode.up))
        r.run(from: 0, to: 100)
        XCTAssertEqual(r.scene.runner.tile.y, y - 1)
    }

    func testTheLastRunnerRunsFifteenPercentFaster() async throws {
        func secondTile(rivalRow: Int) throws -> Int {
            let r = try teamRig()
            let y = r.scene.course.startRow
            r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: 10, y: y + rivalRow))])
            r.scene.stageKeyDown(key(PlazaKeyCode.up))
            var first: Int?
            for ms in 0...600 {
                r.frame(ms)
                if first == nil, r.scene.runner.tile.y == y - 1 { first = ms }
                if let f = first, r.scene.runner.tile.y == y - 2 { return ms - f }
            }
            XCTFail("no second tile")
            return 0
        }
        XCTAssertEqual(Double(try secondTile(rivalRow: -4)), 174, accuracy: 3, "last of two: 200 / 1.15")
        XCTAssertEqual(Double(try secondTile(rivalRow: 0)), 200, accuracy: 3, "level: the plain pace")
    }

    func testMyRunIsReportedOnlyWhenItChanges() async throws {
        var course = plain()
        course.cannons = [Course.Cannon(tile: TilePoint(x: 0, y: course.startRow - 2), direction: .right, phase: 0)]
        let r = try teamRig(course, seat: 0, players: 2)
        var runs: [PlazaRaceRun] = []
        r.scene.onRun = { runs.append($0) }
        r.run(from: -3000, to: -16)
        XCTAssertEqual(runs.count, 1, "once, at the first frame")
        XCTAssertEqual(runs[0], PlazaRaceRun(game: "g", round: 1, tile: r.scene.runner.tile, facing: .up, stunned: nil, protected: nil, away: nil, finishMs: nil))
        r.run(from: 0, to: 100)
        XCTAssertEqual(runs.count, 1, "standing still reports nothing")
        r.scene.stageKeyDown(key(PlazaKeyCode.up))
        r.run(from: 116, to: 6000)
        for (a, b) in zip(runs, runs.dropFirst()) { XCTAssertNotEqual(a, b, "a report is sent only on a change") }
        XCTAssertTrue(runs.contains { $0.stunned == true }, "the stun is reported")
        XCTAssertTrue(runs.contains { $0.protected == true }, "and the protection")
        XCTAssertTrue(runs.contains { $0.stunned == nil && $0.protected == true }, "the stun ends before the protection does")
        XCTAssertNil(runs.last?.protected, "the report after the protection ended")
        XCTAssertEqual(runs.last?.tile, r.scene.runner.tile)
        XCTAssertLessThan(runs.count, 40)
        // The finish is reported with its time.
        let f = try teamRig()
        var fruns: [PlazaRaceRun] = []
        f.scene.onRun = { fruns.append($0) }
        f.scene.stageKeyDown(key(PlazaKeyCode.up))
        for ms in stride(from: 0, through: 40000, by: 16) {
            f.frame(ms)
            if f.scene.runner.finishedAt != nil { break }
        }
        f.run(from: f.scene.raceMilliseconds + 16, to: f.scene.raceMilliseconds + 200)
        let done = try XCTUnwrap(f.scene.runner.finishedAt)
        XCTAssertEqual(fruns.last?.finishMs, done)
        XCTAssertEqual(fruns.filter { $0.finishMs != nil }.count, 1)
    }

    func testTeamKeysEnterAsksForTheChatAndEscSpaceNDoNothingYet() async throws {
        let r = try teamRig()
        var chat = 0, exit = 0, again = 0
        r.scene.onChat = { chat += 1 }
        r.scene.onExit = { exit += 1 }
        r.scene.onAgain = { _ in again += 1 }
        r.scene.stageKeyDown(key(PlazaKeyCode.returnKey))
        r.scene.stageKeyDown(key(PlazaKeyCode.keypadEnter))
        XCTAssertEqual(chat, 2)
        r.scene.stageKeyDown(key(PlazaKeyCode.returnKey, isRepeat: true))
        XCTAssertEqual(chat, 2, "a held key asks once")
        for code in [PlazaKeyCode.escape, PlazaKeyCode.space, PlazaKeyCode.n, PlazaKeyCode.c, PlazaKeyCode.v, PlazaKeyCode.z] {
            r.scene.stageKeyDown(key(code))
        }
        XCTAssertEqual(chat, 2)
        XCTAssertEqual(exit, 0)
        XCTAssertEqual(again, 0)
        // Solo keeps its keys.
        let solo = try rig()
        var soloChat = 0, soloExit = 0
        solo.scene.onChat = { soloChat += 1 }
        solo.scene.onExit = { soloExit += 1 }
        solo.scene.stageKeyDown(key(PlazaKeyCode.returnKey))
        solo.scene.stageKeyDown(key(PlazaKeyCode.escape))
        XCTAssertEqual(soloChat, 0)
        XCTAssertEqual(soloExit, 1)
    }

    func testNoSpriteIsAddedPerFrameWithEightRunners() async throws {
        let r = try teamRig(Course.make(seed: 3, round: 1), seat: 3, players: 8)
        let y = r.scene.course.startRow
        func told(_ k: Int) -> [PlazaRaceRival] {
            (0..<8).filter { $0 != 3 }.map { seat in
                rival("p\(seat)", seat: seat, at: TilePoint(x: seat * 2 % 14, y: y - k / 20), stunned: k % 7 == 0 ? true : nil,
                      protected: k % 5 == 0 ? true : nil, finishMs: k > 250 && seat == 0 ? 20000 : nil)
            }
        }
        r.scene.setRivals(told(0))
        for seat in (0..<8) where seat != 3 { r.scene.setRivalFrames("p\(seat)", frames()) }
        r.scene.stageKeyDown(key(PlazaKeyCode.up))
        for k in 0..<10 { r.frame(-3000 + k * 33) }
        let after10 = r.stage.root.descendantCount
        for k in 10..<300 {
            r.scene.setRivals(told(k))
            r.frame(-3000 + k * 33)
        }
        XCTAssertEqual(r.stage.root.descendantCount, after10)
    }

    func testARivalWhoLeftIsRemovedAndALatePictureArrives() async throws {
        let r = try teamRig()
        let y = r.scene.course.startRow
        let before = r.stage.root.descendantCount
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: 10, y: y))])
        let withOne = r.stage.root.descendantCount
        XCTAssertGreaterThan(withOne, before)
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: 10, y: y)), rival("b", seat: 2, at: TilePoint(x: 12, y: y))])
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: 10, y: y))])
        XCTAssertEqual(r.stage.root.descendantCount, withOne, "b's nodes are gone")
        XCTAssertNil(r.scene.rivalActor("b"))
        r.scene.setRivalFrames("b", frames())   // its picture arrives after it left
        XCTAssertEqual(r.stage.root.descendantCount, withOne)
        XCTAssertEqual(r.scene.field.rivals.map(\.id), ["a"])
        r.frame(0)
        XCTAssertEqual(r.scene.rivalActor("a")!.fullSpriteHeight, 0, "no picture yet")
        r.scene.setRivalFrames("a", frames())
        r.frame(16)
        XCTAssertEqual(r.scene.rivalActor("a")!.fullSpriteHeight, 1.9 * r.scene.side, accuracy: 0.5, "fitted like mine")
        r.scene.setRivals([])
        XCTAssertEqual(r.stage.root.descendantCount, before)
    }

    // MARK: the watchdog, hiding

    func testAWatchdogKickKeepsAHeldArrow() async throws {
        let r = try teamRig()
        r.scene.stageKeyDown(key(PlazaKeyCode.up))
        r.run(from: 0, to: 500)
        let tile = r.scene.runner.tile
        r.scene.stagePausedChanged(true)
        r.clock.now += 0.05
        r.scene.stagePausedChanged(false)
        r.run(from: 600, to: 1500)
        XCTAssertLessThan(r.scene.runner.tile.y, tile.y - 1, "still running")
    }

    func testAPauseLongerThanATenthReleasesTheKeys() async throws {
        let r = try teamRig()
        r.scene.stageKeyDown(key(PlazaKeyCode.up))
        r.run(from: 0, to: 500)
        let tile = r.scene.runner.tile
        r.scene.stagePausedChanged(true)
        r.clock.now += 0.15
        r.scene.stagePausedChanged(false)
        r.run(from: 60500, to: 62000)
        XCTAssertGreaterThanOrEqual(r.scene.runner.tile.y, tile.y - 1)
        XCTAssertLessThanOrEqual(r.scene.runner.tile.y, tile.y)
    }

    func testAHiddenSceneJudgesFromTheReshow() async throws {
        var course = plain()
        course.cannons = [Course.Cannon(tile: TilePoint(x: 0, y: course.startRow), direction: .right, phase: 0)]
        let start = PlazaRace.startTile(seat: 0, of: 2, row: course.startRow)
        let hitMs = try XCTUnwrap((1..<3000).first { PlazaRaceHazards.hit(course, tile: start, from: $0 - 1, to: $0) != nil })
        // Control: a runner that stays shown is hit.
        let control = try teamRig(course)
        control.frame(hitMs - 200)
        control.frame(hitMs + 300)
        XCTAssertTrue(control.scene.runner.isStunned(at: hitMs + 300), "the ball crosses the tile")
        let r = try teamRig(course)
        r.frame(hitMs - 200)
        r.scene.setShown(false)
        r.frame(hitMs + 300)               // a frame that still arrives while hidden judges nothing
        r.scene.setShown(true)
        r.frame(hitMs + 316)
        XCTAssertFalse(r.scene.runner.isStunned(at: hitMs + 316), "what crossed me while hidden is not judged")
        XCTAssertEqual(r.scene.runner.tile, start)
        // Hidden with no frame at all.
        let q = try teamRig(course)
        q.frame(hitMs - 200)
        q.scene.setShown(false)
        q.clock.now = q.start + Double(hitMs + 300 + PlazaRace.countdown) / 1000
        q.scene.setShown(true)
        q.frame(hitMs + 316)
        XCTAssertFalse(q.scene.runner.isStunned(at: hitMs + 316))
    }

    func testHidingReportsMeAwayAndShowingClearsIt() async throws {
        let r = try teamRig()
        var runs: [PlazaRaceRun] = []
        r.scene.onRun = { runs.append($0) }
        r.frame(-3000)
        XCTAssertEqual(runs.count, 1)
        r.scene.stageKeyDown(key(PlazaKeyCode.up))
        r.scene.setShown(false)
        XCTAssertEqual(runs.count, 2)
        XCTAssertEqual(runs.last?.away, true)
        r.run(from: 0, to: 600)
        XCTAssertEqual(r.scene.runner.tile, PlazaRace.startTile(seat: 0, of: 2, row: r.scene.course.startRow), "the keys were released")
        r.scene.setShown(true)
        XCTAssertEqual(runs.count, 3)
        XCTAssertNil(runs.last?.away)
        XCTAssertEqual(runs[2].tile, runs[0].tile)
    }

    func testIWalkThroughAnAwayRival() async throws {
        let r = try teamRig()
        let y = r.scene.course.startRow, home = r.scene.runner.tile
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: home.x, y: y - 1), away: true)])
        XCTAssertTrue(r.scene.field.blocking.isEmpty)
        r.scene.stageKeyDown(key(PlazaKeyCode.up))
        r.run(from: 0, to: 100)
        XCTAssertEqual(r.scene.runner.tile, TilePoint(x: home.x, y: y - 1))
    }

    // MARK: C, V and Space

    private func signals(_ r: Rig) -> Box { let box = Box(); r.scene.onSignal = { box.list.append($0) }; return box }
    private final class Box { var list: [PlazaRaceSignal] = [] }

    /// A signal of this game and round from `sender`.
    private func signal(_ action: PlazaRaceSignal.Action, at tile: TilePoint, target: String, direction: PlazaDirection? = nil, tiles: Int? = nil,
                        round: Int = 1, game: String = "g") -> PlazaRaceSignal {
        PlazaRaceSignal(game: game, round: round, action: action, target: target, direction: direction, tiles: tiles, tile: tile)
    }

    private func pitCourse(around home: TilePoint) -> Course {
        var c = plain()
        c.pits = [home, TilePoint(x: home.x + 1, y: home.y), TilePoint(x: home.x, y: home.y + 1), TilePoint(x: home.x + 1, y: home.y + 1)]
        return c
    }

    func testCTacklesTheRivalAheadSendsOneSignalAndLunges() async throws {
        let r = try teamRig()
        let me = r.scene.runner.tile
        let box = signals(r)
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: me.x, y: me.y - 1))])
        r.frame(0)
        r.scene.stageKeyDown(key(PlazaKeyCode.c))
        XCTAssertEqual(box.list, [PlazaRaceSignal(game: "g", round: 1, action: .tackle, target: "a", direction: .up, tiles: TeamEmote.pushTiles(1), tile: me)])
        r.frame(60)
        XCTAssertNotEqual(r.scene.runnerActor.lungeOffset, .zero, "I lunge at it")
        let bump = try XCTUnwrap(r.scene.effects("a")).bump
        XCTAssertFalse(bump.isHidden, "퍽! over the target")
        r.frame(500)
        XCTAssertTrue(bump.isHidden, "for 0.4 s")
        XCTAssertEqual(box.list.count, 1)
    }

    func testCAndVShareTheActionInterval() async throws {
        XCTAssertEqual(Double(PlazaRace.actionInterval) / 1000, PlazaWindowController.emoteInterval)
        let r = try teamRig()
        let me = r.scene.runner.tile
        let box = signals(r)
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: me.x, y: me.y - 1))])
        r.frame(0)
        r.scene.stageKeyDown(key(PlazaKeyCode.c))
        r.frame(100)
        r.scene.stageKeyDown(key(PlazaKeyCode.v))
        XCTAssertEqual(box.list.count, 1, "V too soon after C")
        r.frame(PlazaRace.actionInterval + 20)
        r.scene.stageKeyDown(key(PlazaKeyCode.v))
        XCTAssertEqual(box.list.map(\.action), [.tackle, .hit])
    }

    func testCInWaterPullsAndStepsBack() async throws {
        let home = PlazaRace.startTile(seat: 0, of: 2, row: plain().startRow)
        let r = try teamRig(pitCourse(around: home))
        let box = signals(r)
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: home.x, y: home.y - 1))])
        r.frame(0)
        r.scene.stageKeyDown(key(PlazaKeyCode.c))
        XCTAssertEqual(box.list, [PlazaRaceSignal(game: "g", round: 1, action: .pull, target: "a", direction: .down, tiles: 1, tile: home)])
        r.run(from: 16, to: 600)
        XCTAssertEqual(r.scene.runner.tile, TilePoint(x: home.x, y: home.y + 1), "I make room")
        XCTAssertNotNil(r.scene.effects("a"))
    }

    func testCInWaterWithNobodyToPullDoesNothing() async throws {
        let home = PlazaRace.startTile(seat: 0, of: 2, row: plain().startRow)
        let r = try teamRig(pitCourse(around: home))
        let box = signals(r)
        // A runner in the water beside me is no one to pull, and there is no tackle from the water (R6).
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: home.x + 1, y: home.y))])
        r.frame(0)
        r.scene.stageKeyDown(key(PlazaKeyCode.c))
        XCTAssertTrue(box.list.isEmpty)
        r.frame(100)
        XCTAssertEqual(r.scene.runnerActor.lungeOffset, .zero)
        XCTAssertEqual(r.scene.runner.tile, home)
    }

    func testVThrowsTheBallAlongTheLine() async throws {
        let r = try teamRig()
        r.scene.setThrowBall(characterTestImage(width: 8, height: 8, opaque: [(2, 2)]))
        let me = r.scene.runner.tile
        let box = signals(r)
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: me.x, y: me.y - 3))])
        r.frame(0)
        r.scene.stageKeyDown(key(PlazaKeyCode.v))
        XCTAssertEqual(box.list, [PlazaRaceSignal(game: "g", round: 1, action: .hit, target: "a", direction: .up, tiles: TeamEmote.pushTiles(1), tile: me)])
        let ball = try XCTUnwrap(r.scene.effects(nil)).ball
        r.frame(50)
        XCTAssertFalse(ball.isHidden)
        let early = ball.position
        r.frame(200)
        XCTAssertFalse(ball.isHidden)
        XCTAssertGreaterThan(ball.position.y, early.y, "it flies up the course")
        let rivalBump = try XCTUnwrap(r.scene.effects("a")).bump
        XCTAssertTrue(rivalBump.isHidden, "the bump waits for the ball")
        r.frame(340)
        XCTAssertTrue(ball.isHidden, "3 tiles x 0.1 s")
        XCTAssertFalse(rivalBump.isHidden, "and shows when it arrives")
        // A throw at nobody flies and sends nothing.
        r.scene.setRivals([])
        r.frame(1000)
        r.scene.stageKeyDown(key(PlazaKeyCode.v))
        r.frame(1050)
        XCTAssertEqual(box.list.count, 1)
        XCTAssertFalse(ball.isHidden)
    }

    // MARK: Z jumps, Space uses the item (rework spec §4, §5.7)

    /// The runner's jump is the plaza's own (`PlazaActor.jump()`), so the air time must not drift from the actor's.
    func testJumpTimeIsThePlazaJump() async throws {
        XCTAssertEqual(PlazaRace.jumpTime, Int((PlazaActor.jumpDuration * 1000).rounded()))
    }

    func testSpaceJumpsAndZUsesTheItem() async throws {
        let r = try teamRig()
        let box = signals(r)
        let me = r.scene.runner.tile
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: 6, y: me.y - 5))])
        r.frame(0)
        XCTAssertEqual(r.scene.runnerActor.jumpLift, 0)
        r.scene.stageKeyDown(key(PlazaKeyCode.space))
        r.frame(16)
        XCTAssertGreaterThan(r.scene.runnerActor.jumpLift, 0, "the actor jumps a frame later")
        XCTAssertTrue(r.scene.runner.isAirborne(at: 16))
        XCTAssertTrue(box.list.isEmpty, "a jump sends nothing")
        r.scene.giveItemForTesting(.slow)
        r.run(from: 32, to: 700)
        XCTAssertFalse(r.scene.runner.isAirborne(at: 700))
        r.scene.stageKeyDown(key(PlazaKeyCode.space))
        XCTAssertEqual(r.scene.heldItem, .slow, "Space does not use the item")
        XCTAssertTrue(box.list.isEmpty)
        r.scene.stageKeyDown(key(PlazaKeyCode.z))
        XCTAssertEqual(box.list.map(\.action), [.slow], "Z does")
        XCTAssertNil(r.scene.heldItem)
    }

    func testSpaceJumpsOnlyOncePerPressAndOnlyAfterTheRest() async throws {
        let r = try teamRig()
        r.frame(0)
        r.scene.stageKeyDown(key(PlazaKeyCode.space))
        r.scene.stageKeyDown(key(PlazaKeyCode.space, isRepeat: true))
        r.run(from: 16, to: 400)
        XCTAssertFalse(r.scene.runner.isAirborne(at: 400))
        r.scene.stageKeyDown(key(PlazaKeyCode.space))
        r.frame(416)
        XCTAssertFalse(r.scene.runner.isAirborne(at: 416), "resting after the landing")
        XCTAssertEqual(r.scene.runnerActor.jumpLift, 0, "and the actor does not jump either")
    }

    func testZStillJumpsInSolo() async throws {
        let r = try rig()
        var again = 0
        r.scene.onAgain = { _ in again += 1 }
        r.frame(0)
        r.scene.stageKeyDown(key(PlazaKeyCode.z))
        r.frame(16)
        XCTAssertGreaterThan(r.scene.runnerActor.jumpLift, 0)
        XCTAssertEqual(again, 0)
        r.scene.stageKeyDown(key(PlazaKeyCode.space))
        XCTAssertEqual(again, 1, "Space keeps its solo meaning")
    }

    func testNoJumpBeforeTheStartUnderABoardOrAfterTheFinish() async throws {
        let r = try teamRig()
        r.frame(-500)
        r.scene.stageKeyDown(key(PlazaKeyCode.space))
        r.frame(-484)
        XCTAssertEqual(r.scene.runnerActor.jumpLift, 0, "before the start")
        r.frame(0)
        r.scene.setBoard(PlazaRaceBoard(head: "h", lines: ["l"], foot: nil))
        r.frame(16)
        r.scene.stageKeyDown(key(PlazaKeyCode.space))
        r.frame(32)
        XCTAssertEqual(r.scene.runnerActor.jumpLift, 0, "under a board")
        let f = try teamRig()
        f.scene.stageKeyDown(key(PlazaKeyCode.up))
        for ms in stride(from: 0, through: 40000, by: 16) {
            f.frame(ms)
            if f.scene.runner.finishedAt != nil { break }
        }
        XCTAssertNotNil(f.scene.runner.finishedAt)
        f.run(from: f.scene.raceMilliseconds + 16, to: f.scene.raceMilliseconds + 400)
        f.scene.stageKeyDown(key(PlazaKeyCode.space))
        f.frame(f.scene.raceMilliseconds + 16)
        XCTAssertEqual(f.scene.runnerActor.jumpLift, 0, "after the finish")
    }

    /// Space is the jump key: a jump pressed as the race ends must not close the results unseen.
    func testSpaceClosesTheFinalBoardASecondAfterItCameUpAndEscAtOnce() async throws {
        let final = try XCTUnwrap(PlazaRaceBoard.final(scoredState(players: 3, ended: true), me: "p0", name: { $0 }))
        let r = try teamRig(players: 3)
        let box = signals(r)
        var closed = 0
        r.scene.onCloseResult = { closed += 1 }
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: 6, y: r.scene.runner.tile.y - 5))])
        r.scene.giveItemForTesting(.slow)
        r.frame(0)
        r.scene.setBoard(final)
        r.frame(16)
        r.scene.stageKeyDown(key(PlazaKeyCode.space))
        r.frame(32)
        XCTAssertEqual(closed, 0, "a Space as the board comes up does not close it")
        XCTAssertFalse(r.scene.runner.isAirborne(at: 32), "nor jump under it")
        r.frame(984)
        r.scene.stageKeyDown(key(PlazaKeyCode.space))
        XCTAssertEqual(closed, 0, "nor just under a second later")
        r.scene.stageKeyDown(key(PlazaKeyCode.z))
        XCTAssertEqual(r.scene.heldItem, .slow, "Z uses nothing under the board")
        r.frame(1000)
        r.scene.stageKeyDown(key(PlazaKeyCode.space))
        XCTAssertEqual(closed, 1, "Space closes it a second after it came up")
        XCTAssertEqual(r.scene.heldItem, .slow)
        XCTAssertTrue(box.list.isEmpty)
        let e = try teamRig(players: 3)
        var escClosed = 0
        e.scene.onCloseResult = { escClosed += 1 }
        e.frame(0)
        e.scene.setBoard(final)
        e.scene.stageKeyDown(key(PlazaKeyCode.escape))
        XCTAssertEqual(escClosed, 1, "Esc closes it at once")
    }

    func testNoOvertakeSignalExists() async throws {
        let r = try teamRig()
        let me = r.scene.runner.tile
        let box = signals(r)
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: me.x, y: me.y - 1))])
        r.frame(0)
        r.scene.stageKeyDown(key(PlazaKeyCode.z))
        r.run(from: 16, to: 400)
        XCTAssertTrue(box.list.isEmpty, "Z with no item sends nothing, beside a runner too")
        XCTAssertEqual(r.scene.runner.tile, me, "and steps nowhere")
        XCTAssertNil(r.scene.lastNotice)
    }

    func testARivalJumpsWhenItsRunSaysSo() async throws {
        let r = try teamRig()
        let at = TilePoint(x: 6, y: r.scene.runner.tile.y - 5)
        r.scene.setRivals([rival("a", seat: 1, at: at)])
        r.frame(0)
        r.frame(16)
        XCTAssertEqual(r.scene.rivalActor("a")?.jumpLift, 0)
        r.scene.setRivals([rival("a", seat: 1, at: at, jumping: true)])
        r.frame(32)
        r.frame(48)
        XCTAssertGreaterThan(try XCTUnwrap(r.scene.rivalActor("a")).jumpLift, 0, "nil to true plays one jump")
        r.run(from: 64, to: 600)
        r.scene.setRivals([rival("a", seat: 1, at: at, jumping: true)])   // still saying so: no second jump
        r.frame(616)
        r.frame(632)
        XCTAssertEqual(try XCTUnwrap(r.scene.rivalActor("a")).jumpLift, 0)
        r.scene.setRivals([rival("a", seat: 1, at: at)])
        r.scene.setRivals([rival("a", seat: 1, at: at, jumping: true)])
        r.frame(648)
        r.frame(664)
        XCTAssertGreaterThan(try XCTUnwrap(r.scene.rivalActor("a")).jumpLift, 0, "a new jump")
    }

    func testTheRunReportsJumping() async throws {
        let r = try teamRig()
        var runs: [PlazaRaceRun] = []
        r.scene.onRun = { runs.append($0) }
        r.frame(0)
        XCTAssertNil(runs.last?.jumping)
        r.scene.stageKeyDown(key(PlazaKeyCode.space))
        r.frame(16)
        XCTAssertEqual(runs.last?.jumping, true)
        r.run(from: 32, to: 400)
        XCTAssertNil(runs.last?.jumping, "nil again once landed")
        XCTAssertNotNil(PlazaRaceRun.accepted(PlazaRaceRun(game: "g", round: 1, tile: TilePoint(x: 1, y: 1), facing: .up, jumping: true)))
    }

    /// A big log that reaches me in the air is cleared: no knock, and the scene spends it (it never hits me after the landing).
    func testAJumpClearsABigLogAndTheSceneSpendsIt() async throws {
        for jump in [true, false] {
            let r = try teamRig()
            let me = r.scene.runner.tile
            r.frame(100)
            // Started at 100 on row me.y - 2: it reaches my row about 333 ms later (433...600).
            r.scene.receive(item(.bigLog, at: TilePoint(x: me.x, y: me.y - 4)), from: "a")
            r.run(from: 116, to: 284)
            if jump { r.scene.stageKeyDown(key(PlazaKeyCode.space)) }
            var stunned = false, bumped = false
            let mine = try XCTUnwrap(r.scene.effects(nil))
            for ms in stride(from: 300, to: 2000, by: 16) {
                r.frame(ms)
                stunned = stunned || r.scene.runner.isStunned(at: ms)
                bumped = bumped || !mine.bump.isHidden
            }
            XCTAssertEqual(stunned, !jump, "jump \(jump)")
            XCTAssertEqual(bumped, !jump, "퍽! only when the log hit, not when it was jumped (jump \(jump))")
            XCTAssertEqual(r.scene.runner.tile, jump ? me : TilePoint(x: me.x, y: me.y + 3), "jump \(jump)")
            XCTAssertTrue(r.scene.drops.unspent.isEmpty, "spent either way (jump \(jump))")
        }
    }

    func testNothingIsSentBeforeTheStartWhileStunnedOrAfterTheFinish() async throws {
        let r = try teamRig()
        let me = r.scene.runner.tile
        let box = signals(r)
        func ahead(_ t: TilePoint) { r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: t.x, y: t.y - 1))]) }
        func pressAll() { for k in [PlazaKeyCode.c, PlazaKeyCode.v, PlazaKeyCode.space, PlazaKeyCode.z] { r.scene.stageKeyDown(key(k)) } }
        ahead(me)
        r.frame(-500)
        pressAll()
        XCTAssertTrue(box.list.isEmpty, "before the start")
        // Stunned by a teammate's tackle.
        r.frame(100)
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: me.x, y: me.y - 1))])
        r.scene.receive(signal(.tackle, at: TilePoint(x: me.x, y: me.y - 1), target: "me", direction: .down, tiles: 1), from: "a")
        r.run(from: 116, to: 300)
        XCTAssertTrue(r.scene.runner.isStunned(at: 300))
        ahead(r.scene.runner.bodyTile)
        pressAll()
        XCTAssertTrue(box.list.isEmpty, "while stunned")
        r.run(from: 316, to: 1300)
        XCTAssertFalse(r.scene.runner.isStunned(at: 1300))
        ahead(r.scene.runner.bodyTile)
        r.scene.stageKeyDown(key(PlazaKeyCode.c))
        XCTAssertEqual(box.list.count, 1, "the same keys work once the stun is over")
        // After the finish.
        let f = try teamRig()
        let fbox = signals(f)
        f.scene.stageKeyDown(key(PlazaKeyCode.up))
        for ms in stride(from: 0, through: 40000, by: 16) {
            f.frame(ms)
            if f.scene.runner.finishedAt != nil { break }
        }
        XCTAssertNotNil(f.scene.runner.finishedAt)
        let t = f.scene.runner.tile
        f.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: t.x, y: t.y - 1))])
        f.run(from: f.scene.raceMilliseconds + 16, to: f.scene.raceMilliseconds + 400)
        for k in [PlazaKeyCode.c, PlazaKeyCode.v, PlazaKeyCode.space, PlazaKeyCode.z] { f.scene.stageKeyDown(key(k)) }
        XCTAssertTrue(fbox.list.isEmpty, "after the finish")
    }

    func testVAndZDoNothingInWater() async throws {
        let home = PlazaRace.startTile(seat: 0, of: 2, row: plain().startRow)
        let r = try teamRig(pitCourse(around: home))
        let box = signals(r)
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: home.x, y: home.y - 2))])
        r.frame(0)
        r.scene.stageKeyDown(key(PlazaKeyCode.v))
        r.scene.stageKeyDown(key(PlazaKeyCode.z))
        r.frame(60)
        XCTAssertTrue(box.list.isEmpty)
        XCTAssertTrue(try XCTUnwrap(r.scene.effects(nil)).ball.isHidden, "no throw from the water")
        XCTAssertEqual(r.scene.runnerActor.lungeOffset, .zero)
        XCTAssertEqual(r.scene.runner.tile, home)
    }

    func testAReceivedTackleKnocksMeAndShowsTheBump() async throws {
        let r = try teamRig()
        let me = r.scene.runner.tile
        let from = TilePoint(x: me.x, y: me.y - 1)
        r.scene.setRivals([rival("a", seat: 1, at: from)])
        r.frame(100)
        r.scene.receive(signal(.tackle, at: from, target: "me", direction: .down, tiles: 2), from: "a")
        r.frame(160)
        XCTAssertNotEqual(r.scene.rivalActor("a")!.lungeOffset, .zero, "the sender lunges")
        r.run(from: 176, to: 400)
        XCTAssertTrue(r.scene.runner.isStunned(at: 400))
        XCTAssertEqual(r.scene.runner.tile, TilePoint(x: me.x, y: me.y + 2))
        XCTAssertFalse(try XCTUnwrap(r.scene.effects(nil)).bump.isHidden, "퍽! over me")
        // A second hit while protected is ignored: no bump.
        r.run(from: 416, to: 1200)
        XCTAssertTrue(r.scene.runner.isProtected(at: 1200))
        r.scene.receive(signal(.tackle, at: TilePoint(x: me.x, y: me.y + 1), target: "me", direction: .down, tiles: 1), from: "a")
        r.frame(1216)
        XCTAssertEqual(r.scene.runner.tile, TilePoint(x: me.x, y: me.y + 2))
    }

    func testAReceivedThrowLandsWhenItArrivesNotWhenItIsHeard() async throws {
        let r = try teamRig()
        let me = r.scene.runner.tile
        let from = TilePoint(x: me.x, y: me.y - 3)
        r.scene.setRivals([rival("a", seat: 1, at: from)])
        r.frame(100)
        r.scene.setThrowBall(characterTestImage(width: 8, height: 8, opaque: [(2, 2)]))
        let hit = signal(.hit, at: from, target: "me", direction: .down, tiles: 2)
        r.scene.receive(hit, from: "a")
        XCTAssertEqual(PlazaRaceMoves.flightMs(hit, to: me), 300)
        r.frame(116)
        r.frame(380)
        XCTAssertFalse(r.scene.runner.isStunned(at: 380), "still in the air")
        XCTAssertEqual(r.scene.runner.tile, me)
        XCTAssertFalse(try XCTUnwrap(r.scene.effects("a")).ball.isHidden, "the sender's ball flies to me")
        r.frame(420)
        XCTAssertTrue(r.scene.runner.isStunned(at: 420), "it lands at receipt + flight")
        r.run(from: 436, to: 700)
        XCTAssertEqual(r.scene.runner.tile, TilePoint(x: me.x, y: me.y + 2))
        XCTAssertFalse(try XCTUnwrap(r.scene.effects(nil)).bump.isHidden)
    }

    func testASignalForAnotherRunnerIsDrawnAndMovesNobody() async throws {
        let r = try teamRig(players: 3)
        let me = r.scene.runner.tile, y = me.y
        let a = TilePoint(x: 8, y: y - 1), b = TilePoint(x: 8, y: y - 2)
        r.scene.setRivals([rival("a", seat: 1, at: a), rival("b", seat: 2, at: b)])
        r.frame(100)
        r.scene.setThrowBall(characterTestImage(width: 8, height: 8, opaque: [(2, 2)]))
        let before = r.scene.field
        r.scene.receive(signal(.tackle, at: a, target: "b", direction: .up, tiles: 1), from: "a")
        r.frame(160)
        XCTAssertNotEqual(r.scene.rivalActor("a")!.lungeOffset, .zero)
        XCTAssertFalse(try XCTUnwrap(r.scene.effects("b")).bump.isHidden)
        XCTAssertTrue(try XCTUnwrap(r.scene.effects(nil)).bump.isHidden)
        r.scene.receive(signal(.hit, at: b, target: "a", direction: .down, tiles: 1), from: "b")
        r.frame(200)
        XCTAssertFalse(try XCTUnwrap(r.scene.effects("b")).ball.isHidden)
        r.frame(500)
        XCTAssertFalse(try XCTUnwrap(r.scene.effects("a")).bump.isHidden, "the bump comes when the ball arrives")
        XCTAssertEqual(r.scene.field, before)
        XCTAssertEqual(r.scene.runner.tile, me)
        XCTAssertFalse(r.scene.runner.isStunned(at: 500))
    }

    func testASignalAtAnUnknownTargetIsNotAimedAtMe() async throws {
        let r = try teamRig()
        let me = r.scene.runner.tile
        let from = TilePoint(x: me.x, y: me.y - 1)
        r.scene.setRivals([rival("a", seat: 1, at: from)])
        r.frame(100)
        r.scene.receive(signal(.tackle, at: from, target: "stranger", direction: .down, tiles: 2), from: "a")
        r.scene.receive(signal(.hit, at: from, target: "stranger", direction: .down, tiles: 2), from: "a")
        r.frame(160)
        XCTAssertNotEqual(r.scene.rivalActor("a")!.lungeOffset, .zero, "the sender still lunges")
        r.run(from: 176, to: 900)
        XCTAssertEqual(r.scene.runner.tile, me)
        XCTAssertFalse(r.scene.runner.isStunned(at: 900))
        XCTAssertTrue(try XCTUnwrap(r.scene.effects(nil)).bump.isHidden)
    }

    func testASignalFromAnotherRoundOrGameDoesNothing() async throws {
        let r = try teamRig(round: 2)
        let me = r.scene.runner.tile
        let from = TilePoint(x: me.x, y: me.y - 1)
        r.scene.setRivals([rival("a", seat: 1, at: from, round: 2)])
        r.frame(100)
        r.scene.receive(signal(.tackle, at: from, target: "me", direction: .down, tiles: 1, round: 1), from: "a")
        r.scene.receive(signal(.tackle, at: from, target: "me", direction: .down, tiles: 1, round: 2, game: "x"), from: "a")
        r.scene.receive(signal(.tackle, at: from, target: "a", direction: .down, tiles: 1, round: 3), from: "a")
        r.run(from: 116, to: 300)
        XCTAssertFalse(r.scene.runner.isStunned(at: 300))
        XCTAssertEqual(r.scene.runner.tile, me)
        XCTAssertEqual(r.scene.rivalActor("a")!.lungeOffset, .zero)
        XCTAssertTrue(try XCTUnwrap(r.scene.effects(nil)).bump.isHidden)
        XCTAssertTrue(try XCTUnwrap(r.scene.effects("a")).bump.isHidden)
    }

    func testAHiddenSceneIgnoresReceivedMovesAndDropsAThrowInFlight() async throws {
        let r = try teamRig()
        let me = r.scene.runner.tile
        let from = TilePoint(x: me.x, y: me.y - 3)
        r.scene.setRivals([rival("a", seat: 1, at: from)])
        r.frame(100)
        r.scene.receive(signal(.hit, at: from, target: "me", direction: .down, tiles: 2), from: "a")   // lands at 400
        r.scene.setShown(false)
        r.scene.receive(signal(.tackle, at: TilePoint(x: me.x, y: me.y - 1), target: "me", direction: .down, tiles: 1), from: "a")
        r.frame(200)
        r.scene.setShown(true)
        r.run(from: 216, to: 900)
        XCTAssertFalse(r.scene.runner.isStunned(at: 900), "neither the throw in flight nor the tackle heard while hidden")
        XCTAssertEqual(r.scene.runner.tile, me)
        XCTAssertTrue(try XCTUnwrap(r.scene.effects(nil)).bump.isHidden)
        // Control: shown, the same throw lands.
        let c = try teamRig()
        c.scene.setRivals([rival("a", seat: 1, at: from)])
        c.frame(100)
        c.scene.receive(signal(.hit, at: from, target: "me", direction: .down, tiles: 2), from: "a")
        c.run(from: 116, to: 600)
        XCTAssertNotEqual(c.scene.runner.tile, me)
    }

    func testSignalsCreateNoNodes() async throws {
        let r = try teamRig(players: 3)
        let me = r.scene.runner.tile
        let a = TilePoint(x: 8, y: me.y - 1), b = TilePoint(x: 8, y: me.y - 2)
        r.scene.setRivals([rival("a", seat: 1, at: a), rival("b", seat: 2, at: b)])
        r.scene.setThrowBall(characterTestImage(width: 8, height: 8, opaque: [(2, 2)]))
        r.frame(100)
        r.frame(116)
        let before = r.stage.root.descendantCount
        for k in 0..<300 {
            let actions: [(PlazaRaceSignal.Action, String)] = [(.tackle, "b"), (.hit, "me"), (.hit, "b"), (.pull, "me"), (.pull, "a")]
            let (action, target) = actions[k % actions.count]
            let sender = target == "a" ? "b" : "a"
            let tile = sender == "a" ? a : b
            r.scene.receive(signal(action, at: tile, target: target, direction: .down, tiles: 1), from: sender)
            r.frame(132 + k * 16)
        }
        XCTAssertEqual(r.stage.root.descendantCount, before)
    }

    func testTheBumpTextIsInTheLocalization() async throws {
        XCTAssertEqual(L(.ko).plazaRaceBump.isEmpty, false)
    }

    // MARK: review fixes of the team scene

    func testASceneBuiltAfterItsRoundStartedDoesNotJudgeThePast() async throws {
        // A long gap judges only its last millisecond, so the past shows only when a ball crosses my start tile exactly then (ms 5000).
        var course = plain()
        let start = PlazaRace.startTile(seat: 0, of: 2, row: course.startRow)
        func cannon(_ phase: Int) -> Course.Cannon { Course.Cannon(tile: TilePoint(x: 0, y: course.startRow), direction: .right, phase: phase) }
        let phase = try XCTUnwrap((0..<2000).first {
            var c = course
            c.cannons = [cannon($0)]
            return PlazaRaceHazards.hit(c, tile: start, from: 4999, to: 5000) != nil
        })
        course.cannons = [cannon(phase)]
        let r = try teamRig(course)
        r.scene.takeStage(runningAt: r.clock.now - 5)
        XCTAssertEqual(r.scene.raceMilliseconds, 5000)
        r.scene.stageUpdate(r.clock.now)
        XCTAssertFalse(r.scene.runner.isStunned(at: 5000), "the first frame judges from now, not from before the scene existed")
        XCTAssertEqual(r.scene.runner.tile, start)
    }

    func testASecondPauseBeforeTheResumeKeepsTheFirstPauseTime() async throws {
        let r = try teamRig()
        r.scene.stageKeyDown(key(PlazaKeyCode.up))
        r.run(from: 0, to: 500)
        let tile = r.scene.runner.tile
        r.scene.stagePausedChanged(true)
        r.clock.now += 0.5
        r.scene.stagePausedChanged(true)
        r.clock.now += 0.05
        r.scene.stagePausedChanged(false)
        r.run(from: 60500, to: 62000)
        XCTAssertGreaterThanOrEqual(r.scene.runner.tile.y, tile.y - 1, "the pause was 0.55 s: the keys are let go")
    }

    // MARK: the team HUD

    private func teamTexts(ms: Int, finishedAt: Int? = nil, finishRank: Int? = nil, rank: Int = 1, first: Int? = nil,
                           board: PlazaRaceBoard? = nil) -> PlazaRaceHUDTexts {
        PlazaRaceScene.teamTexts(ms: ms, finishedAt: finishedAt, finishRank: finishRank, rank: rank, firstFinishMs: first, board: board)
    }

    private func scoredState(players: Int, ended: Bool = false) -> PlazaGameState {
        var s = PlazaGameState(id: "a@1", kind: "race2", host: "p0", opensAt: 1_800_000_000)
        s.players = (0..<players).map { "p\($0)" }
        let marks = (0..<players).map { PlazaRaceMark(ms: 20_000 + $0 * 1_300, row: 0) as PlazaRaceMark? }
        s.race = PlazaRaceState(marks: [marks], left: [], step: 1)
        return ended ? PlazaRace.ended(s, playing: Set(s.players.indices), at: 1_800_000_100) : s
    }

    private func longName(_ id: String) -> String { "가나다라마바사아자차카타" }

    func testTheTeamTexts() async {
        let l = L(.ko)
        XCTAssertEqual(teamTexts(ms: -2500).center, "3")
        XCTAssertEqual(teamTexts(ms: 5_000, rank: 4).rank, "지금 4등")
        XCTAssertEqual(teamTexts(ms: 5_000).hint, l.plazaRaceTeamHint)
        XCTAssertEqual(teamTexts(ms: 200).center, l.plazaRaceGo)
        let done = teamTexts(ms: 32_000, finishedAt: 31_250, finishRank: 2, rank: 2)
        XCTAssertEqual(done.center, "2등!")
        XCTAssertEqual(done.sub, "0:31.2")
        XCTAssertNil(done.rank)
    }

    func testTheTopTextIsTheClockThenTheSecondsLeft() async {
        let l = L(.ko)
        XCTAssertEqual(teamTexts(ms: 23_000).top, "0:23")
        XCTAssertEqual(teamTexts(ms: 23_000).top, l.plazaRaceClock(time: "0:23"))
        XCTAssertEqual(teamTexts(ms: 50_000, first: 40_000).top, "15초 남음")
        XCTAssertEqual(teamTexts(ms: 50_000, first: 40_000).top, l.plazaRaceLeft(seconds: 15))
        XCTAssertEqual(teamTexts(ms: 145_000, first: 140_000).top, "5초 남음", "the round's own 150 s ends it first")
        XCTAssertEqual(teamTexts(ms: 170_000, first: 140_000).top, "0초 남음")
    }

    func testTheFinalBoardShowsAtAnyTimeAndNothingElseDoes() async throws {
        let final = try XCTUnwrap(PlazaRaceBoard.final(scoredState(players: 3, ended: true), me: "p0", name: { $0 }))
        for ms in [-3100, -2900, 3000] {
            let texts = teamTexts(ms: ms, board: final)
            XCTAssertEqual(texts.board, final)
            XCTAssertNil(texts.top, "under the cover nothing else shows")
            XCTAssertNil(texts.banner)
        }
    }

    func testTheProgressBarOrdersRunnersByRow() async throws {
        let r = try teamRig(players: 4)
        let y = r.scene.course.startRow
        let home = r.scene.runner.tile
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: 10, y: y - 20)), rival("b", seat: 2, at: TilePoint(x: 11, y: y - 40)),
                           rival("c", seat: 3, at: TilePoint(x: home.x, y: y)), rival("d", seat: 1, at: TilePoint(x: 12, y: 3), finishMs: 20_000)])
        r.frame(100)
        let m = r.scene.progressMarkers
        let ys = ["me", "a", "b", "d"].map { m[$0]!.midY }
        XCTAssertEqual(ys, ys.sorted(), "nearer the finish stands higher")
        XCTAssertEqual(Set(ys).count, 4)
        XCTAssertEqual(m["c"]!.midY, m["me"]!.midY, accuracy: 0.001, "the same row stands level")
        XCTAssertNotEqual(m["c"]!.midX, m["me"]!.midX, "and side by side")
        let bar = r.scene.hudBarFrame
        for frame in m.values {
            XCTAssertEqual(frame.width, 0.6 * r.scene.side, accuracy: 0.001)
            XCTAssertTrue(PlazaTestGeometry.inside(frame, bar), "a marker lies on the bar")
        }
    }

    func testTheProgressBarFitsEightFlagsInTheSmallestWindow() async throws {
        let longest = try XCTUnwrap((1...200).lazy.map { Course.make(seed: UInt64($0), round: 1) }.first { $0.rows == PlazaRace.maxRows })
        let r = try teamRig(longest, players: 8, size: small)
        let y = r.scene.course.startRow
        r.scene.setRivals((1..<8).map { rival("r\($0)", seat: $0, at: TilePoint(x: $0, y: y - $0 * 3)) })
        r.frame(5_000)
        XCTAssertEqual(r.scene.course.sections.count, 8)
        XCTAssertFalse(r.scene.hudBarFrame.isEmpty)
        XCTAssertTrue(PlazaTestGeometry.inside(r.scene.hudBarFrame, r.scene.viewRect), "the bar lies inside the view")
        let texts = r.scene.hudTextFrames
        for i in texts.indices { for j in texts.indices where j > i {
            XCTAssertFalse(PlazaTestGeometry.overlaps(texts[i], texts[j]), "\(texts[i]) over \(texts[j])")
        } }
    }

    func testAfterMyFinishTheCameraFollowsTheLeadingRunnerStillRunning() async throws {
        let r = try teamRig(players: 3)
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: 10, y: 50)), rival("b", seat: 2, at: TilePoint(x: 11, y: 70))])
        r.scene.stageKeyDown(key(PlazaKeyCode.up))
        var ms = 0
        while r.scene.runner.finishedAt == nil, ms < 60_000 { r.frame(ms); ms += 16 }
        XCTAssertNotNil(r.scene.runner.finishedAt)
        r.frame(ms + 100)
        XCTAssertEqual(r.scene.cameraTopRow, 50.875 - 8.875, accuracy: 0.001, "the nearer of the two still running")
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: 10, y: 50), finishMs: 30_000), rival("b", seat: 2, at: TilePoint(x: 11, y: 70))])
        r.frame(ms + 200)
        XCTAssertEqual(r.scene.cameraTopRow, 70.875 - 8.875, accuracy: 0.001)
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: 10, y: 50), finishMs: 30_000), rival("b", seat: 2, at: TilePoint(x: 11, y: 70), finishMs: 31_000)])
        r.frame(ms + 300)
        XCTAssertLessThan(r.scene.cameraTopRow, 1, "nobody left running: it stays with me at the finish")
    }

    func testTheFirstFinishIsTheScenesOwnSight() async throws {
        let r = try teamRig(players: 2)
        r.frame(10_000)
        XCTAssertEqual(r.scene.hudTexts.top, "0:10")
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: 10, y: 3), finishMs: 5_000)])
        r.frame(10_000)   // setRivals lays nothing out: the next frame is the scene's first sight
        r.frame(12_000)
        XCTAssertEqual(r.scene.hudTexts.top, "23초 남음", "25 s from the moment this scene saw the finish, in my own ms")
        r.frame(15_000)
        XCTAssertEqual(r.scene.hudTexts.top, "20초 남음")
    }

    func testABubbleShowsOverTheSpeakingRunnerAndGoes() async throws {
        let r = try teamRig()
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: 10, y: r.scene.course.startRow))])
        r.frame(0)
        r.scene.showChat(memberID: "a", text: "안녕")
        XCTAssertEqual(r.scene.rivalActor("a")?.chatText, "안녕")
        XCTAssertNil(r.scene.runnerActor.chatText)
        r.scene.showChat(memberID: nil, text: "나야")
        XCTAssertEqual(r.scene.runnerActor.chatText, "나야")
        r.scene.showChat(memberID: "nobody", text: "x")
        r.run(from: 250, to: 7000, step: 250)
        XCTAssertNil(r.scene.rivalActor("a")?.chatText, "after \(PlazaActor.chatDuration) s")
        XCTAssertNil(r.scene.runnerActor.chatText)
    }

    func testSettingRivalsDoesNotLayOutTheCourseUntilTheNextFrame() async throws {
        let r = try teamRig()
        let me = r.scene.runner.tile
        r.frame(100)
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: me.x + 2, y: me.y - 1))])
        func at() throws -> CGPoint { let a = try XCTUnwrap(r.scene.rivalActor("a")); return CGPoint(x: a.characterX, y: a.characterY) }
        let before = try at()
        r.frame(200)
        XCTAssertNotEqual(try at(), before, "the next frame places it")
        let placed = try at()
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: me.x + 2, y: me.y - 2))])
        XCTAssertEqual(try at(), placed, "setRivals itself lays nothing out")
    }

    func testNoMoveActsUnderABoard() async throws {
        let r = try teamRig()
        let me = r.scene.runner.tile
        let box = signals(r)
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: me.x, y: me.y - 1))])
        r.frame(100)
        r.scene.setBoard(PlazaRaceBoard(head: "h", lines: ["l"], foot: nil))
        r.frame(200)
        for k in [PlazaKeyCode.c, PlazaKeyCode.v, PlazaKeyCode.space, PlazaKeyCode.z, PlazaKeyCode.up] { r.scene.stageKeyDown(key(k)) }
        r.frame(400)
        XCTAssertTrue(box.list.isEmpty, "no signal under a board")
        XCTAssertEqual(r.scene.runner.tile, me, "no step under a board")
        r.scene.setBoard(nil)
        r.scene.stageKeyDown(key(PlazaKeyCode.c))
        XCTAssertEqual(box.list.count, 1, "the same key works without a board")
    }

    func testSpaceOrEscCloseTheFinalBoard() async throws {
        let final = try XCTUnwrap(PlazaRaceBoard.final(scoredState(players: 3, ended: true), me: "p0", name: { $0 }))
        let r = try teamRig(players: 3)
        var closed = 0, signals = 0
        r.scene.onCloseResult = { closed += 1 }
        r.scene.onSignal = { _ in signals += 1 }
        r.frame(-3500)
        r.scene.stageKeyDown(key(PlazaKeyCode.space))
        r.scene.stageKeyDown(key(PlazaKeyCode.escape))
        XCTAssertEqual(closed, 0, "no board: the keys do nothing")
        r.scene.setBoard(final)
        r.frame(4000)
        XCTAssertNotNil(r.scene.hudTexts.board, "the final board shows over the course in play")
        r.scene.stageKeyDown(key(PlazaKeyCode.space))
        XCTAssertEqual(closed, 1)
        r.scene.stageKeyDown(key(PlazaKeyCode.escape))
        XCTAssertEqual(closed, 2)
        r.scene.stageKeyDown(key(PlazaKeyCode.space, isRepeat: true))
        XCTAssertEqual(closed, 2, "a held key is not a second press")
        XCTAssertEqual(signals, 0)
        r.scene.setBoard(nil)
        r.scene.stageKeyDown(key(PlazaKeyCode.escape))
        XCTAssertEqual(closed, 2)
    }

    func testEightLongNamesFitTheSmallestWindow() async throws {
        let final = try XCTUnwrap(PlazaRaceBoard.final(scoredState(players: 8, ended: true), me: "p1", name: longName))
        for size in [small, big] {
            for backing in [CGFloat(1), 2] {
                let r = try teamRig(players: 8, size: size)
                r.scene.backingOverride = backing
                let y = r.scene.course.startRow
                r.scene.setRivals((1..<8).map { rival("r\($0)", seat: $0, at: TilePoint(x: $0, y: y - $0 * 3)) })
                for (label, ms, board) in [("running", 5_000, nil), ("final", 4_000, final)] as [(String, Int, PlazaRaceBoard?)] {
                    r.scene.setBoard(board)
                    r.frame(ms)
                    let where_ = "\(size) x\(backing) \(label)"
                    let rect = r.scene.viewRect
                    let texts = r.scene.hudTextFrames
                    XCTAssertFalse(texts.isEmpty, where_)
                    for t in texts { XCTAssertTrue(PlazaTestGeometry.inside(t, rect), "\(where_): \(t) outside \(rect)") }
                    for i in texts.indices { for j in texts.indices where j > i {
                        XCTAssertFalse(PlazaTestGeometry.overlaps(texts[i], texts[j]), "\(where_): \(texts[i]) over \(texts[j])")
                    } }
                    let pills = r.scene.hudPillFrames, bar = r.scene.hudBarFrame
                    for i in pills.indices {
                        XCTAssertTrue(PlazaTestGeometry.inside(pills[i], rect), "\(where_): pill outside")
                        for j in pills.indices where j > i { XCTAssertFalse(PlazaTestGeometry.overlaps(pills[i], pills[j]), "\(where_): pills overlap") }
                        if !bar.isEmpty { XCTAssertFalse(PlazaTestGeometry.overlaps(pills[i], bar), "\(where_): a pill over the bar") }
                    }
                    if label == "running" {
                        XCTAssertEqual(pills.count, 3, where_)
                        XCTAssertFalse(bar.isEmpty)
                    } else {
                        XCTAssertTrue(pills.isEmpty, "\(where_): the cover hides the pills")
                    }
                }
            }
        }
    }

    func testTheFinishedScreenFitsWithTwoOrEightRunners() async throws {
        for size in [small, big] {
            for backing in [CGFloat(1), 2] {
                for players in [2, 8] {
                    let r = try teamRig(players: players, size: size)
                    r.scene.backingOverride = backing
                    let start = r.scene.course.startRow, mine = r.scene.runner.tile.x
                    // Still running, on rows ahead of me, level with me and behind (nobody in my column: the run is not blocked).
                    r.scene.setRivals((1..<players).map { i in
                        rival("r\(i)", seat: i, at: TilePoint(x: (mine + i) % PlazaRace.columns, y: i % 2 == 0 ? start - 4 * i : start))
                    })
                    r.scene.stageKeyDown(key(PlazaKeyCode.up))
                    var ms = 0
                    while r.scene.runner.finishedAt == nil, ms < 60_000 { r.frame(ms); ms += 16 }
                    let where_ = "\(size) x\(backing) \(players) runners"
                    XCTAssertNotNil(r.scene.runner.finishedAt, where_)
                    r.frame(ms + 100)
                    XCTAssertNotNil(r.scene.hudTexts.center, "\(where_): the big rank")
                    let rect = r.scene.viewRect, texts = r.scene.hudTextFrames
                    XCTAssertFalse(texts.isEmpty, where_)
                    for t in texts { XCTAssertTrue(PlazaTestGeometry.inside(t, rect), "\(where_): text \(t) outside \(rect)") }
                    for i in texts.indices { for j in texts.indices where j > i {
                        XCTAssertFalse(PlazaTestGeometry.overlaps(texts[i], texts[j]), "\(where_): \(texts[i]) over \(texts[j])")
                    } }
                    let pills = r.scene.hudPillFrames, bar = r.scene.hudBarFrame
                    for i in pills.indices {
                        XCTAssertTrue(PlazaTestGeometry.inside(pills[i], rect), "\(where_): pill outside")
                        for j in pills.indices where j > i { XCTAssertFalse(PlazaTestGeometry.overlaps(pills[i], pills[j]), "\(where_): pills overlap") }
                        if !bar.isEmpty { XCTAssertFalse(PlazaTestGeometry.overlaps(pills[i], bar), "\(where_): a pill over the bar") }
                    }
                }
            }
        }
    }

    func testABoardLineWiderThanTheViewShrinksToFitMinusOneTile() async throws {
        let board = PlazaRaceBoard(head: "h", lines: [String(repeating: "가", count: 60)], foot: nil)
        let r = try teamRig(size: small)
        r.scene.setBoard(board)
        r.frame(-3500)
        let widest = try XCTUnwrap(r.scene.hudTextFrames.max { $0.width < $1.width })
        XCTAssertEqual(widest.width, r.scene.viewRect.width - r.scene.side, accuracy: 0.01)
    }

    // MARK: items (boxes, pick-up, the item key, the five items)

    /// Holds Up from the start until my body is on the last box row, then lets go. Returns the ms of that frame.
    @discardableResult private func walkOntoBox(_ r: Rig) -> Int {
        let row = r.scene.course.boxRows.last!
        r.scene.stageKeyDown(key(PlazaKeyCode.up))
        var ms = 0
        while ms < 8000 {
            r.frame(ms)
            if r.scene.runner.bodyTile.y == row { break }
            ms += 16
        }
        r.scene.stageKeyUp(keyCode: PlazaKeyCode.up)
        return ms
    }

    /// Which crates show, one list of six per box row (top row first).
    private func crateShown(_ r: Rig) -> [[Bool]] {
        let a = r.scene.crateSprites.map { !$0.isHidden }
        return stride(from: 0, to: a.count, by: 6).map { Array(a[$0..<$0 + 6]) }
    }

    /// A small synthetic picture standing in for the downloaded candy (nothing real is committed).
    private func candyPicture() -> PlazaImage {
        var bitmap = PlazaBitmap(width: 10, height: 12)
        for x in 1..<9 { for y in 1..<11 { bitmap[x, y] = PlazaRGBA(r: 123, g: 148, b: 239, a: 255) } }
        return PlazaImage(bitmap: bitmap)
    }

    private func nodeCount(_ n: PlazaNode) -> Int { 1 + n.children.reduce(0) { $0 + nodeCount($1) } }

    private func shown(_ sprites: [PlazaSprite]) -> [PlazaSprite] { sprites.filter { !$0.isHidden } }

    /// Every item with the action its signal carries.
    private let itemActions: [(item: PlazaRaceItem, action: PlazaRaceSignal.Action)] =
        [(.bigLog, .bigLog), (.timeBomb, .timeBomb), (.gather, .gather), (.slow, .slow), (.blackout, .blackout)]

    /// An item signal from the tile `at`, naming `targets` (nil for a big log).
    private func item(_ action: PlazaRaceSignal.Action, at tile: TilePoint, naming targets: [String]? = nil, round: Int = 1,
                      game: String = "g") -> PlazaRaceSignal {
        PlazaRaceSignal(game: game, round: round, action: action, target: nil, direction: nil, tiles: nil, tile: tile, targets: targets)
    }

    func testSteppingOnABoxGivesAnItemRemovesItsRowAndShowsItsName() async throws {
        let r = try teamRig()
        r.scene.drawRoll = { 0 }
        let start = r.scene.runner.tile
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: 8, y: start.y))])
        let ms = walkOntoBox(r)
        XCTAssertEqual(r.scene.heldItem, .bigLog)
        let rows = crateShown(r)
        XCTAssertEqual(rows.count, 4)
        XCTAssertEqual(try XCTUnwrap(rows.last), Array(repeating: false, count: 6), "the touched row is gone")
        for other in rows.dropLast() { XCTAssertEqual(other, Array(repeating: true, count: 6)) }
        XCTAssertEqual(try XCTUnwrap(r.scene.effects(nil)).shownTag, .picked(.bigLog))
        XCTAssertFalse(try XCTUnwrap(r.scene.effects(nil)).tag.isHidden)
        XCTAssertEqual(r.scene.hudTexts.hint, "스페이스 점프 · Z 큰 통나무")
        r.run(from: ms + 16, to: ms + 1200)
        XCTAssertNil(try XCTUnwrap(r.scene.effects(nil)).shownTag, "the name shows for one second")
        XCTAssertTrue(try XCTUnwrap(r.scene.effects(nil)).tag.isHidden)
        XCTAssertEqual(r.scene.heldItem, .bigLog)
    }


    func testAConsumedRowVanishesOnMyScreenOnly() async throws {
        let mine = try teamRig(), other = try teamRig(me: "other")
        mine.scene.setBoxPicture(candyPicture()); other.scene.setBoxPicture(candyPicture())
        mine.scene.drawRoll = { 0 }
        walkOntoBox(mine)
        other.run(from: 0, to: 64)
        let last = mine.scene.course.boxRows.count - 1
        let row = { (r: Rig) in Array(r.scene.candySprites[last * 6..<(last + 1) * 6]) }
        XCTAssertTrue(row(mine).allSatisfy(\.isHidden), "all six candies of the touched row are gone")
        XCTAssertTrue(mine.scene.crateSprites[last * 6..<(last + 1) * 6].allSatisfy(\.isHidden))
        XCTAssertTrue(row(other).allSatisfy { !$0.isHidden }, "another PC keeps its boxes")
        XCTAssertEqual(mine.scene.candySprites.filter { !$0.isHidden }.count, last * 6, "the other rows stay")
    }

    func testTheCandyBobsAndStillsWithReducedMotion() async throws {
        func lift(_ reduce: Bool) throws -> CGFloat {
            let r = try teamRig(reduceMotion: reduce)
            r.scene.setBoxPicture(candyPicture())
            r.frame(0)
            let sprite = r.scene.candySprites[0]
            XCTAssertFalse(sprite.isHidden)
            let before = sprite.position.y
            r.frame(300)
            return abs(sprite.position.y - before)
        }
        XCTAssertGreaterThan(try lift(false), 0, "the candy rises and falls")
        XCTAssertEqual(try lift(true), 0, "no bob under reduced motion")
    }

    func testWithoutAPictureTheCrateStays() async throws {
        let r = try teamRig()
        r.frame(0)
        XCTAssertTrue(r.scene.crateSprites.allSatisfy { !$0.isHidden })
        XCTAssertTrue(r.scene.candySprites.allSatisfy(\.isHidden))
        r.scene.setBoxPicture(candyPicture())
        XCTAssertTrue(r.scene.crateSprites.allSatisfy(\.isHidden))
        XCTAssertTrue(r.scene.candySprites.allSatisfy { !$0.isHidden })
        r.scene.setBoxPicture(nil)
        XCTAssertTrue(r.scene.crateSprites.allSatisfy { !$0.isHidden }, "no picture: the crate again")
        XCTAssertTrue(r.scene.candySprites.allSatisfy(\.isHidden))
    }
    func testABoxGivesNoNewItemWhileIHoldOneButTheRowGoes() async throws {
        let r = try teamRig()
        r.scene.drawRoll = { 0 }
        r.scene.giveItemForTesting(.slow)
        walkOntoBox(r)
        XCTAssertEqual(r.scene.heldItem, .slow)
        XCTAssertEqual(try XCTUnwrap(crateShown(r).last), Array(repeating: false, count: 6), "the row is gone all the same")
        XCTAssertNil(try XCTUnwrap(r.scene.effects(nil)).shownTag, "no item name when nothing was given")
    }

    func testTheBoxFollowsMyPlaceOnMyScreen() async throws {
        func item(roll: Int, _ make: (_ start: Int, _ box: Int) -> [PlazaRaceRival]) throws -> PlazaRaceItem? {
            let r = try teamRig(players: 4)
            r.scene.drawRoll = { roll }
            r.scene.setRivals(make(r.scene.runner.tile.y, r.scene.course.boxRows.last!))
            walkOntoBox(r)
            return r.scene.heldItem
        }
        let first = try item(roll: 0) { start, _ in [rival("a", seat: 1, at: TilePoint(x: 8, y: start))] }
        let last = try item(roll: 99) { _, box in [rival("a", seat: 1, at: TilePoint(x: 8, y: box - 2))] }
        let upper = try item(roll: 50) { start, box in
            [rival("a", seat: 1, at: TilePoint(x: 8, y: box - 2)), rival("b", seat: 2, at: TilePoint(x: 9, y: start))]
        }
        let lower = try item(roll: 10) { start, box in
            [rival("a", seat: 1, at: TilePoint(x: 8, y: box - 2)), rival("b", seat: 2, at: TilePoint(x: 9, y: box - 2)),
             rival("c", seat: 3, at: TilePoint(x: 10, y: start))]
        }
        XCTAssertEqual(first, .bigLog)
        XCTAssertEqual(last, .gather)
        XCTAssertEqual(upper, .slow)
        XCTAssertEqual(lower, .timeBomb)
    }

    // MARK: the item key always does something (rework spec §2, §5.4; the defect's triggers)

    /// One signal of `action` went out naming the rival, the item is spent, and my screen recorded who used what.
    private func assertUsed(_ r: Rig, _ box: Box, _ item: PlazaRaceItem, _ action: PlazaRaceSignal.Action, _ why: String,
                            file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(box.list.map(\.action), [action], why, file: file, line: line)
        XCTAssertNil(r.scene.heldItem, "\(why): the item is spent", file: file, line: line)
        XCTAssertEqual(r.scene.lastUse?.item, item, why, file: file, line: line)
        XCTAssertNil(r.scene.lastUse?.by, "\(why): by me", file: file, line: line)
        XCTAssertNil(r.scene.lastNotice, "\(why): no notice", file: file, line: line)
        if action != .bigLog { XCTAssertEqual(box.list.first?.targets, ["a"], why, file: file, line: line) }
    }

    func testTheItemKeyUsesTheItemWhenLevelWithTheLeader() async throws {
        for (item, action) in itemActions {
            let r = try teamRig()
            let box = signals(r)
            let me = r.scene.runner.tile
            r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: me.x + 4, y: me.y))])   // level: the old swap, bomb and blackout kept
            r.scene.giveItemForTesting(item)
            r.frame(0)
            r.scene.stageKeyDown(key(PlazaKeyCode.z))
            assertUsed(r, box, item, action, "level, \(item)")
        }
    }

    func testTheItemKeyUsesTheItemWhenTheRunnerAheadIsProtected() async throws {
        for (item, action) in itemActions {
            let r = try teamRig()
            let box = signals(r)
            let me = r.scene.runner.tile
            r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: me.x, y: me.y - 1), protected: true)])   // the old swap kept
            r.scene.giveItemForTesting(item)
            r.frame(0)
            r.scene.stageKeyDown(key(PlazaKeyCode.z))
            assertUsed(r, box, item, action, "protected ahead, \(item)")
        }
    }

    func testTheItemKeyUsesTheItemWhileIAmStunned() async throws {
        for (item, action) in itemActions {
            let r = try teamRig()
            let box = signals(r)
            let me = r.scene.runner.tile, from = TilePoint(x: me.x, y: me.y - 1)
            r.scene.setRivals([rival("a", seat: 1, at: from)])
            r.frame(100)
            r.scene.receive(signal(.tackle, at: from, target: "me", direction: .down, tiles: 1), from: "a")
            r.run(from: 116, to: 300)
            XCTAssertTrue(r.scene.runner.isStunned(at: 300), "a hit stops me (the old mayAct gate ignored the key here)")
            r.scene.giveItemForTesting(item)
            r.scene.stageKeyDown(key(PlazaKeyCode.z))
            assertUsed(r, box, item, action, "stunned, \(item)")
        }
    }

    func testTheItemKeyUsesTheItemWhileISwim() async throws {
        let home = PlazaRace.startTile(seat: 0, of: 2, row: plain().startRow)
        for (item, action) in itemActions {
            let r = try teamRig(pitCourse(around: home))
            let box = signals(r)
            r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: home.x, y: home.y - 3))])
            r.scene.giveItemForTesting(item)
            r.frame(0)
            XCTAssertTrue(r.scene.runner.isSwimming(r.scene.course))
            r.scene.stageKeyDown(key(PlazaKeyCode.z))
            assertUsed(r, box, item, action, "swimming, \(item)")
        }
    }

    func testTheItemKeyUsesTheItemInTheAirMidJump() async throws {
        for (item, action) in itemActions {
            let r = try teamRig()
            let box = signals(r)
            let me = r.scene.runner.tile
            r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: me.x, y: me.y - 5))])
            r.scene.giveItemForTesting(item)
            r.frame(0)
            r.scene.stageKeyDown(key(PlazaKeyCode.space))
            r.frame(100)
            XCTAssertTrue(r.scene.runner.isAirborne(at: 100), "Space took me off the ground")
            r.scene.stageKeyDown(key(PlazaKeyCode.z))
            assertUsed(r, box, item, action, "mid-jump, \(item)")
        }
    }

    func testTheItemKeyUsesTheItemWhileIAmBeingGathered() async throws {
        let r = try teamRig()
        let box = signals(r)
        let me = r.scene.runner.tile, user = TilePoint(x: 6, y: me.y - 30)
        r.scene.setRivals([rival("a", seat: 1, at: user)])
        r.frame(100)
        r.scene.receive(item(.gather, at: user, naming: ["me"]), from: "a")
        r.frame(116)
        XCTAssertTrue(r.scene.runner.isGathering(at: 116))
        r.scene.giveItemForTesting(.slow)
        r.scene.stageKeyDown(key(PlazaKeyCode.z))
        assertUsed(r, box, .slow, .slow, "being gathered")
    }

    // MARK: the banner

    private func bannerRig(size: CGSize? = nil) throws -> Rig {
        let r = try teamRig(players: 3, size: size)
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: 8, y: r.scene.runner.tile.y)), rival("b", seat: 2, at: TilePoint(x: 9, y: r.scene.runner.tile.y))])
        return r
    }

    func testTheHintNamesTheJumpAndTheHeldItem() async throws {
        let l = L(.ko)
        XCTAssertEqual(PlazaRaceScene.teamTexts(ms: 5_000, finishedAt: nil, finishRank: nil, rank: 1, firstFinishMs: nil, board: nil).hint, "스페이스 점프 · 상자를 밟으면 아이템")
        XCTAssertEqual(PlazaRaceScene.teamTexts(ms: 5_000, finishedAt: nil, finishRank: nil, rank: 1, firstFinishMs: nil, board: nil, item: .timeBomb).hint,
                       "스페이스 점프 · Z \(l.plazaRaceItemName(.timeBomb))")
        XCTAssertEqual(l.plazaRaceItemName(.timeBomb), "시한폭탄")
    }

    func testNoRaceTextMentionsTheHiddenKeys() async throws {
        let banned = ["C ", "V ", "밀치기", "던지기", "앞지르기"]
        let l = L(.ko)
        var texts = l.plazaGameRules(.race) + [l.plazaRaceTeamHint]
        texts += PlazaRaceItem.allCases.map { l.plazaRaceItemHint(l.plazaRaceItemName($0)) }
        for ms in [-2500, 200, 5_000] {
            for item in [nil] + PlazaRaceItem.allCases.map(Optional.some) {
                let t = PlazaRaceScene.teamTexts(ms: ms, finishedAt: nil, finishRank: nil, rank: 1, firstFinishMs: nil, board: nil, item: item)
                texts += [t.hint, t.top, t.rank, t.center].compactMap { $0 }
            }
        }
        for text in texts { for word in banned { XCTAssertFalse(text.contains(word), "\(text) mentions \(word)") } }
    }

    func testMyUseAndATeammatesUseShowTheBannerForTwoSeconds() async throws {
        let r = try bannerRig()
        r.frame(500)
        XCTAssertNil(r.scene.hudTexts.banner)
        r.scene.giveItemForTesting(.slow)
        r.scene.stageKeyDown(key(PlazaKeyCode.z))
        r.frame(516)
        XCTAssertEqual(r.scene.hudTexts.banner, .used(name: "나", color: PlazaColor(hex: 0xFFFFFF), item: .slow), "my own nickname in my own colour")
        r.frame(1_500)
        XCTAssertNotNil(r.scene.hudTexts.banner)
        r.frame(2_600)
        XCTAssertNil(r.scene.hudTexts.banner, "gone after two seconds")
        r.scene.receive(item(.gather, at: TilePoint(x: 6, y: r.scene.runner.tile.y - 20), naming: ["b"]), from: "a")
        r.frame(2_616)
        XCTAssertEqual(r.scene.hudTexts.banner, .used(name: "a", color: PlazaColor(hex: 0xFFAA00), item: .gather))
        XCTAssertEqual(r.scene.bannerFrames.count, 2, "the name and the tail")
        r.frame(4_400)
        XCTAssertNotNil(r.scene.hudTexts.banner)
        r.frame(4_700)
        XCTAssertNil(r.scene.hudTexts.banner)
        XCTAssertTrue(r.scene.bannerFrames.isEmpty)
    }

    func testTheNewestBannerReplacesTheOlder() async throws {
        let r = try bannerRig()
        r.frame(500)
        let far = TilePoint(x: 6, y: r.scene.runner.tile.y - 20)
        r.scene.receive(item(.slow, at: far, naming: ["b"]), from: "a")
        r.frame(516)
        r.scene.receive(item(.blackout, at: far, naming: ["a"]), from: "b")
        r.frame(1_000)
        XCTAssertEqual(r.scene.hudTexts.banner, .used(name: "b", color: PlazaColor(hex: 0xFFAA00), item: .blackout))
        r.frame(2_400)
        XCTAssertNotNil(r.scene.hudTexts.banner, "the newer one runs its own two seconds")
    }

    func testARivalThatLeftTheListStillGetsItsBanner() async throws {
        let r = try bannerRig()
        r.frame(500)
        r.scene.setRivals([rival("b", seat: 2, at: TilePoint(x: 9, y: r.scene.runner.tile.y))])   // "a" is no longer listed
        let me = r.scene.runner.tile
        r.scene.receive(item(.timeBomb, at: TilePoint(x: 6, y: me.y - 20), naming: ["me"]), from: "a")
        r.frame(516)
        XCTAssertNotNil(r.scene.runner.bombFuseEnd, "the effect still lands")
        XCTAssertEqual(r.scene.hudTexts.banner, .used(name: "a", color: PlazaColor(hex: 0xFFAA00), item: .timeBomb))
        r.frame(2_400)
        XCTAssertNotNil(r.scene.hudTexts.banner)
        r.frame(2_600)
        XCTAssertNil(r.scene.hudTexts.banner)
    }

    func testARivalDroppedAfterItsSignalKeepsTheBannerForTheFullTwoSeconds() async throws {
        let r = try bannerRig()
        r.frame(500)
        r.scene.receive(item(.slow, at: TilePoint(x: 6, y: r.scene.runner.tile.y - 20), naming: ["b"]), from: "a")
        r.scene.setRivals([rival("b", seat: 2, at: TilePoint(x: 9, y: r.scene.runner.tile.y))])
        r.frame(516)
        XCTAssertEqual(r.scene.hudTexts.banner, .used(name: "a", color: PlazaColor(hex: 0xFFAA00), item: .slow))
        r.frame(2_400)
        XCTAssertNotNil(r.scene.hudTexts.banner)
        r.frame(2_600)
        XCTAssertNil(r.scene.hudTexts.banner)
    }

    func testTheNoticeShowsForOneSecond() async throws {
        let r = try bannerRig()
        r.scene.setRivals([])
        r.scene.giveItemForTesting(.slow)
        r.frame(500)
        r.scene.stageKeyDown(key(PlazaKeyCode.z))
        r.frame(516)
        XCTAssertEqual(r.scene.hudTexts.banner, .nobody)
        XCTAssertEqual(r.scene.bannerFrames.count, 1)
        r.frame(1_400)
        XCTAssertEqual(r.scene.hudTexts.banner, .nobody)
        r.frame(1_700)
        XCTAssertNil(r.scene.hudTexts.banner)
    }

    func testTheBannerShowsOverTheBlackout() async throws {
        let r = try bannerRig()
        r.frame(500)
        let me = r.scene.runner.tile
        r.scene.receive(item(.blackout, at: TilePoint(x: 6, y: me.y - 20), naming: ["me"]), from: "a")
        r.frame(516)
        XCTAssertTrue(r.scene.isDark)
        XCTAssertFalse(r.scene.darknessFrames.isEmpty)
        XCTAssertEqual(r.scene.bannerFrames.count, 2)
        let dark = try XCTUnwrap(r.scene.darkness.map(\.zPosition).max())
        for sprite in r.scene.bannerSprites { XCTAssertGreaterThan(sprite.zPosition, dark) }
    }

    func testTheBannerFitsTheSmallestWindowWithALongName() async throws {
        for backing in [CGFloat(1), 2] {
            let r = try teamRig(players: 3, size: small)
            r.scene.backingOverride = backing
            let y = r.scene.course.startRow
            r.scene.setRivals([PlazaRaceRival(id: "a", seat: 1, nickname: "가나다라마바사아", color: PlazaColor(hex: 0xFFAA00),
                                              run: PlazaRaceRun(game: "g", round: 1, tile: TilePoint(x: 8, y: y), facing: .up, stunned: nil, jumping: nil,
                                                                protected: nil, away: nil, finishMs: nil))])
            r.frame(900)
            r.scene.receive(item(.gather, at: TilePoint(x: 6, y: y - 20), naming: ["me"]), from: "a")
            r.frame(916)
            let banner = r.scene.bannerFrames, rect = r.scene.viewRect
            XCTAssertEqual(banner.count, 2)
            for f in banner { XCTAssertTrue(PlazaTestGeometry.inside(f, rect), "x\(backing): \(f) outside \(rect)") }
            let others = r.scene.hudPillFrames + [r.scene.hudBarFrame].filter { !$0.isEmpty }
            for f in banner { for o in others { XCTAssertFalse(PlazaTestGeometry.overlaps(f, o), "x\(backing): banner \(f) over \(o)") } }
            let texts = r.scene.hudTextFrames
            XCTAssertEqual(texts.count, 7, "top, rank, hint, bar's two and the banner's two")
            for i in texts.indices { for j in texts.indices where j > i {
                XCTAssertFalse(PlazaTestGeometry.overlaps(texts[i], texts[j]), "x\(backing): \(texts[i]) over \(texts[j])")
            } }
            let hint = try XCTUnwrap(r.scene.hudTexts.hint)
            XCTAssertEqual(hint, L(.ko).plazaRaceTeamHint)
        }
    }

    func testTheItemKeyKeepsTheItemAndSaysNobodyIsLeftWhenEveryRivalFinished() async throws {
        for (item, _) in itemActions where item != .bigLog {
            for ending in ["finished", "away", "none"] {
                let r = try teamRig(players: 3)
                let box = signals(r)
                let me = r.scene.runner.tile
                switch ending {
                case "finished": r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: 5, y: 3), finishMs: 40_000), rival("b", seat: 2, at: TilePoint(x: 6, y: 3), finishMs: 41_000)])
                case "away": r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: 5, y: me.y - 5), away: true), rival("b", seat: 2, at: TilePoint(x: 6, y: 3), finishMs: 41_000)])
                default: r.scene.setRivals([])
                }
                r.scene.giveItemForTesting(item)
                r.frame(100)
                r.scene.stageKeyDown(key(PlazaKeyCode.z))
                XCTAssertTrue(box.list.isEmpty, "\(item), \(ending): nobody to aim at, nothing goes out")
                XCTAssertEqual(r.scene.heldItem, item, "\(item), \(ending): the item stays")
                XCTAssertEqual(r.scene.lastNotice?.text, "남은 사람이 없어요")
                XCTAssertEqual(r.scene.lastNotice?.until ?? 0, r.scene.clock + 1, accuracy: 0.001, "for one second")
                XCTAssertNil(r.scene.lastUse)
            }
        }
        // The big log goes all the same, and nobody is told that nobody is left.
        let r = try teamRig()
        let box = signals(r)
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: 5, y: 3), finishMs: 40_000)])
        r.scene.giveItemForTesting(.bigLog)
        r.frame(100)
        r.scene.stageKeyDown(key(PlazaKeyCode.z))
        XCTAssertEqual(box.list.map(\.action), [.bigLog])
        XCTAssertNil(r.scene.heldItem)
        XCTAssertNil(r.scene.lastNotice)
    }

    func testTheItemKeyDoesNothingBeforeTheStartUnderABoardAfterMyFinishOrWhileHidden() async throws {
        let r = try teamRig()
        let box = signals(r)
        let me = r.scene.runner.tile
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: me.x, y: me.y - 3))])
        r.scene.giveItemForTesting(.slow)
        r.frame(-500)
        r.scene.stageKeyDown(key(PlazaKeyCode.z))
        XCTAssertTrue(box.list.isEmpty, "before the start")
        r.frame(100)
        r.scene.setBoard(PlazaRaceBoard(head: "h", lines: ["l"], foot: nil))
        r.frame(200)
        r.scene.stageKeyDown(key(PlazaKeyCode.z))
        XCTAssertTrue(box.list.isEmpty, "under a board")
        r.scene.setBoard(nil)
        r.scene.setShown(false)
        r.scene.stageKeyDown(key(PlazaKeyCode.z))
        XCTAssertTrue(box.list.isEmpty, "while hidden")
        XCTAssertEqual(r.scene.heldItem, .slow)
        r.scene.setShown(true)
        r.frame(300)
        r.scene.stageKeyDown(key(PlazaKeyCode.z))
        XCTAssertEqual(box.list.map(\.action), [.slow], "the same key works without them")
        // After my finish.
        let f = try teamRig()
        let fbox = signals(f)
        f.scene.stageKeyDown(key(PlazaKeyCode.up))
        for ms in stride(from: 0, through: 40000, by: 16) {
            f.frame(ms)
            if f.scene.runner.finishedAt != nil { break }
        }
        XCTAssertNotNil(f.scene.runner.finishedAt)
        f.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: 5, y: 40))])
        f.scene.giveItemForTesting(.slow)
        f.scene.stageKeyDown(key(PlazaKeyCode.z))
        XCTAssertTrue(fbox.list.isEmpty, "after the finish")
        XCTAssertEqual(f.scene.heldItem, .slow)
    }

    func testASoloRunHasNoItems() async throws {
        let r = try rig()
        let row = r.scene.course.boxRows.last!
        r.scene.stageKeyDown(key(PlazaKeyCode.up))
        var ms = 0
        while ms < 8000 {
            r.frame(ms)
            if r.scene.runner.bodyTile.y <= row { break }
            ms += 16
        }
        r.scene.stageKeyUp(keyCode: PlazaKeyCode.up)
        XCTAssertNil(r.scene.heldItem)
        for shown in crateShown(r) { XCTAssertEqual(shown, Array(repeating: true, count: 6)) }
        r.scene.giveItemForTesting(.slow)
        r.scene.stageKeyDown(key(PlazaKeyCode.z))
        XCTAssertEqual(r.scene.heldItem, .slow, "Z only jumps alone")
        XCTAssertNil(r.scene.lastUse)
    }

    // MARK: the items on the receiving screen (the victim's PC judges)

    func testAReceivedTimeBombExplodesOnMeWhileIRun() async throws {
        try XCTSkipIf(PlazaActor.bombTextures.isEmpty, "bundled plaza-bomb.png missing")
        let r = try teamRig()
        let start = r.scene.runner.tile
        r.frame(500)
        r.scene.receive(item(.timeBomb, at: TilePoint(x: 5, y: start.y - 9), naming: ["me", "other"]), from: "a")
        XCTAssertEqual(r.scene.runner.bombFuseEnd, 3500)
        r.scene.stageKeyDown(key(PlazaKeyCode.up))   // never stops running
        r.run(from: 516, to: 1000)
        XCTAssertTrue(r.scene.runnerActor.hasBomb, "the bomb floats over my head while the fuse ticks")
        XCTAssertFalse(r.scene.runnerActor.isBombUrgent)
        r.run(from: 1016, to: 2400)
        XCTAssertFalse(r.scene.runner.isStunned(at: 2400), "nothing before the fuse is out")
        XCTAssertLessThan(r.scene.runner.tile.y, start.y - 4, "I kept running")
        r.run(from: 2416, to: 2600)
        XCTAssertTrue(r.scene.runnerActor.isBombUrgent, "the last second is urgent")
        r.run(from: 2616, to: 3492)
        XCTAssertNil(r.scene.runner.blastedAt)
        let at = r.scene.runner.tile
        r.frame(3508)
        XCTAssertEqual(r.scene.runner.blastedAt, 3500)
        XCTAssertTrue(r.scene.runnerActor.isBlasting, "spin, rise and soot right after the blast")
        XCTAssertFalse(r.scene.runnerActor.hasBomb)
        XCTAssertTrue(r.scene.runner.isStunned(at: 4999))
        XCTAssertFalse(r.scene.runner.isStunned(at: 5000), "stunned for 1.5 s")
        XCTAssertTrue(r.scene.runner.isProtected(at: 5400), "a blast starts the usual protection")
        XCTAssertFalse(r.scene.runner.isProtected(at: 5500))
        XCTAssertLessThanOrEqual(abs(r.scene.runner.tile.y - at.y), 1, "exploded where I stood, no knock")
        XCTAssertEqual(r.scene.lastUse?.by, "a")
        XCTAssertEqual(r.scene.lastUse?.item, .timeBomb)
    }

    func testAReceivedSlowShowsStarsAndHalvesMySpeed() async throws {
        func distance(slow: Bool) throws -> (y: Int, stars: Bool, after: Bool, protected: Bool) {
            let r = try teamRig()
            let start = r.scene.runner.tile
            r.frame(500)
            if slow { r.scene.receive(item(.slow, at: TilePoint(x: 5, y: start.y - 9), naming: ["me"]), from: "a") }
            r.scene.stageKeyDown(key(PlazaKeyCode.up))
            r.run(from: 516, to: 2000)
            let stars = !r.scene.stars.root.isHidden
            let y = start.y - r.scene.runner.tile.y
            let protected = r.scene.runner.isProtected(at: 2000)
            r.run(from: 2016, to: 4600)
            return (y, stars, !r.scene.stars.root.isHidden, protected)
        }
        let slowed = try distance(slow: true), normal = try distance(slow: false)
        XCTAssertTrue(slowed.stars, "stars turn over a slowed head")
        XCTAssertFalse(normal.stars)
        XCTAssertFalse(slowed.after, "the stars end with the 4 s")
        XCTAssertFalse(slowed.protected, "a slow starts no protection")
        XCTAssertEqual(Double(slowed.y), Double(normal.y) / 2, accuracy: 1.5, "half the way in the same time: \(slowed.y) against \(normal.y)")
    }

    func testAReceivedBlackoutDarkensMeWhileProtected() async throws {
        let r = try teamRig()
        let me = r.scene.runner.tile, from = TilePoint(x: me.x, y: me.y - 1)
        r.scene.setRivals([rival("a", seat: 1, at: from)])
        r.frame(500)
        r.scene.receive(signal(.tackle, at: from, target: "me", direction: .down, tiles: 1), from: "a")
        r.frame(516)
        XCTAssertTrue(r.scene.runner.isProtected(at: 516))
        r.scene.receive(item(.blackout, at: from, naming: ["me"]), from: "a")
        r.frame(532)
        XCTAssertTrue(r.scene.isDark, "items ignore protection")
        r.frame(3499)
        XCTAssertTrue(r.scene.isDark)
        r.frame(3516)
        XCTAssertFalse(r.scene.isDark, "three seconds from the receipt at 516")
    }

    func testAReceivedGatherSlidesMeToMyLanding() async throws {
        let r = try teamRig()
        let me = r.scene.runner.tile, user = TilePoint(x: 6, y: me.y - 30)
        r.scene.setRivals([rival("a", seat: 1, at: user)])
        r.frame(100)
        let targets = ["me", "zed"]
        let landing = try XCTUnwrap(PlazaRaceItems.landings(course: r.scene.course, user: user, targets: targets)["me"])
        let other = try XCTUnwrap(PlazaRaceItems.landings(course: r.scene.course, user: user, targets: targets)["zed"])
        XCTAssertNotEqual(landing, other)
        r.scene.receive(item(.gather, at: user, naming: targets), from: "a")
        r.frame(116)
        XCTAssertTrue(r.scene.runner.isGathering(at: 116))
        XCTAssertFalse(r.scene.runner.isProtected(at: 116), "a gather starts no protection")
        r.run(from: 132, to: 400)
        let mid = Double(r.scene.runner.foot.y)
        XCTAssertLessThan(mid, Double(me.y) + 0.875, "on its way")
        XCTAssertGreaterThan(mid, Double(landing.y) + 0.875, "not there yet")
        r.run(from: 416, to: 1700)
        XCTAssertEqual(r.scene.runner.tile, landing, "the tile every PC computes for me")
        XCTAssertFalse(r.scene.runner.isGathering(at: 1700))
    }

    func testItemsIgnoreMyProtectionButOnlyTheBombAndTheBigLogStartTheirOwn() async throws {
        for (action, startsProtection) in [(PlazaRaceSignal.Action.slow, false), (.gather, false), (.blackout, false), (.timeBomb, true), (.bigLog, true)] {
            let r = try teamRig()
            let me = r.scene.runner.tile, from = TilePoint(x: me.x, y: me.y - 1), user = TilePoint(x: 6, y: me.y - 30)
            r.scene.setRivals([rival("a", seat: 1, at: from)])
            r.frame(500)
            r.scene.receive(signal(.tackle, at: from, target: "me", direction: .down, tiles: 1), from: "a")   // protected till 2500
            r.run(from: 516, to: 1200)
            XCTAssertTrue(r.scene.runner.isProtected(at: r.scene.raceMilliseconds), "\(action)")
            let tile = r.scene.runner.tile, ms = r.scene.raceMilliseconds
            let sent = action == .bigLog ? item(.bigLog, at: TilePoint(x: tile.x, y: tile.y - 4))
                : item(action, at: action == .gather ? user : from, naming: ["me"])
            r.scene.receive(sent, from: "b")
            switch action {
            case .slow: XCTAssertTrue(r.scene.runner.isSlowed(at: ms), "slowed although protected")
            case .gather: XCTAssertTrue(r.scene.runner.isGathering(at: ms), "gathered although protected")
            case .blackout: XCTAssertTrue(r.scene.isDark, "darkened although protected")
            case .timeBomb: XCTAssertNotNil(r.scene.runner.bombFuseEnd, "bombed although protected")
            default: break
            }
            let until = action == .timeBomb ? 4300 : 2700   // the tackle's protection ended at 2500; a blast at 4188 or a knock at about 1520 start theirs
            r.run(from: 1216, to: until)
            if action == .bigLog { XCTAssertEqual(r.scene.runner.tile.y, tile.y + 3, "knocked although protected") }
            XCTAssertEqual(r.scene.runner.isProtected(at: r.scene.raceMilliseconds), startsProtection, "\(action)")
        }
    }

    /// A gather from a tile on the finish rows has no landing for me (they are never landings): nothing happens, and nobody lands on the finish.
    func testAGatherFromTheFinishRowsMovesNobody() async throws {
        let r = try teamRig()
        let me = r.scene.runner.tile
        r.frame(500)
        r.scene.receive(item(.gather, at: TilePoint(x: 6, y: PlazaRace.finishLine - 2), naming: ["me"]), from: "a")
        r.run(from: 516, to: 1500)
        XCTAssertEqual(r.scene.runner.tile, me)
        XCTAssertFalse(r.scene.runner.isGathering(at: 1500))
    }

    /// A big log past its twelve rows is not drawn even when the scene is laid out before the next frame prunes it.
    func testABigLogPastItsEndIsNotDrawnBeforeItIsPruned() async throws {
        let r = try teamRig()
        let me = r.scene.runner.tile
        r.frame(1000)
        r.scene.receive(item(.bigLog, at: TilePoint(x: 6, y: me.y - 40)), from: "a")
        r.frame(1016)
        XCTAssertEqual(shown(r.scene.drops.logSprites).count, PlazaRaceDrops.piecesPerLog)
        r.clock.now += 5   // five seconds with no frame: the log has run its course
        r.scene.setBoard(nil)   // lays the scene out without a frame
        XCTAssertTrue(shown(r.scene.drops.logSprites).isEmpty)
    }

    func testAnItemNamingSomeoneElseDoesNothingToMeButIsRecorded() async throws {
        let r = try teamRig()
        let me = r.scene.runner.tile
        r.frame(500)
        for action in [PlazaRaceSignal.Action.timeBomb, .slow, .blackout, .gather] {
            r.scene.receive(item(action, at: TilePoint(x: 6, y: me.y - 20), naming: ["x", "y"]), from: "a")
        }
        r.run(from: 516, to: 4500)
        XCTAssertEqual(r.scene.runner.tile, me)
        XCTAssertNil(r.scene.runner.bombFuseEnd)
        XCTAssertFalse(r.scene.runner.isSlowed(at: 900))
        XCTAssertFalse(r.scene.isDark)
        XCTAssertEqual(r.scene.lastUse?.by, "a", "everyone is told who used what")
        XCTAssertEqual(r.scene.lastUse?.item, .gather)
    }

    /// Review Focus 2: an item heard while hidden, after my finish or from another game or round leaves nothing behind that goes off later.
    func testItemSignalsWhileHiddenFinishedOrForAnotherGameDoNothingLater() async throws {
        func sendAll(_ r: Rig, at tile: TilePoint, round: Int = 1, game: String = "g") {
            r.scene.receive(item(.bigLog, at: tile, round: round, game: game), from: "a")
            for action in [PlazaRaceSignal.Action.timeBomb, .slow, .blackout, .gather] {
                r.scene.receive(item(action, at: TilePoint(x: 6, y: tile.y - 20), naming: ["me"], round: round, game: game), from: "a")
            }
        }
        func assertQuiet(_ r: Rig, _ why: String, from ms: Int, _ tile: TilePoint, logs: Bool = true) {
            r.run(from: ms, to: ms + 7000)
            XCTAssertEqual(r.scene.runner.tile, tile, why)
            XCTAssertNil(r.scene.runner.blastedAt, why)
            XCTAssertNil(r.scene.runner.bombFuseEnd, why)
            XCTAssertFalse(r.scene.runner.isSlowed(at: r.scene.raceMilliseconds), why)
            XCTAssertFalse(r.scene.isDark, why)
            XCTAssertFalse(r.scene.runner.isGathering(at: r.scene.raceMilliseconds), why)
            if logs { XCTAssertTrue(r.scene.drops.unspent.isEmpty, why) }
            XCTAssertFalse(r.scene.runnerActor.isBlasting, why)
        }
        // Hidden.
        let h = try teamRig()
        let me = h.scene.runner.tile
        h.frame(500)
        h.scene.setShown(false)
        sendAll(h, at: TilePoint(x: me.x, y: me.y - 4))
        h.frame(700)
        h.scene.setShown(true)
        XCTAssertNil(h.scene.lastUse, "nothing heard while hidden is recorded")
        assertQuiet(h, "hidden", from: 716, me)
        // Another game and another round.
        let g = try teamRig()
        g.frame(500)
        sendAll(g, at: TilePoint(x: me.x, y: me.y - 4), game: "other")
        sendAll(g, at: TilePoint(x: me.x, y: me.y - 4), round: 2)
        XCTAssertNil(g.scene.lastUse)
        assertQuiet(g, "another game or round", from: 516, me)
        // After my finish: a big log still rolls on the screen (it is drawn for everyone) but judges nobody.
        let f = try teamRig()
        f.scene.stageKeyDown(key(PlazaKeyCode.up))
        for ms in stride(from: 0, through: 40000, by: 16) {
            f.frame(ms)
            if f.scene.runner.finishedAt != nil { break }
        }
        f.scene.stageKeyUp(keyCode: PlazaKeyCode.up)
        let end = f.scene.runner.tile, ms = f.scene.raceMilliseconds
        sendAll(f, at: TilePoint(x: end.x, y: end.y - 4))
        assertQuiet(f, "finished", from: ms + 16, end, logs: false)
    }

    /// A fuse that ends while the window is hidden goes off when it returns with whatever is left of its stun, and shows nothing once that is over.
    func testAFuseThatEndsWhileMyWindowIsHiddenGoesOffWithWhatIsLeftOfItsStun() async throws {
        func hidden(until back: Int) throws -> Rig {
            let r = try teamRig()
            r.frame(500)
            r.scene.receive(item(.timeBomb, at: TilePoint(x: 6, y: 5), naming: ["me"]), from: "a")
            r.frame(600)
            r.scene.setShown(false)
            r.frame(back - 16)
            r.scene.setShown(true)
            r.run(from: back, to: back + 32)
            return r
        }
        let early = try hidden(until: 4000)
        XCTAssertTrue(early.scene.runner.isStunned(at: 4032), "1.5 s counted from the fuse end, 3500 to 5000")
        XCTAssertTrue(early.scene.runnerActor.isBlasting)
        let late = try hidden(until: 6000)
        XCTAssertFalse(late.scene.runner.isStunned(at: 6032))
        XCTAssertFalse(late.scene.runnerActor.isBlasting, "nothing to show after the stun is over")
    }

    // MARK: the big log on my screen

    func testMyBigLogRollsDownBehindMeOverTheWholeLaneAndNeverHitsMe() async throws {
        let r = try teamRig()
        let box = signals(r)
        let me = r.scene.runner.tile
        r.scene.giveItemForTesting(.bigLog)
        r.frame(0)
        r.scene.stageKeyDown(key(PlazaKeyCode.z))
        XCTAssertEqual(box.list.map(\.action), [.bigLog])
        XCTAssertNil(box.list.first?.targets)
        r.frame(100)
        let logs = shown(r.scene.drops.logSprites)
        XCTAssertEqual(logs.count, PlazaRaceDrops.piecesPerLog, "five pictures side by side")
        let xs = logs.map { $0.position.x }.sorted()
        XCTAssertEqual(xs.last! - xs.first!, 11 * r.scene.side, accuracy: r.scene.side / 2, "from the lane's left edge to its right: every column")
        XCTAssertEqual(Set(logs.map { $0.position.y }).count, 1, "one row of pictures")
        let y100 = logs[0].position.y
        r.frame(300)
        XCTAssertLessThan(shown(r.scene.drops.logSprites)[0].position.y, y100, "it rolls down the course")
        XCTAssertTrue(r.scene.drops.unspent.isEmpty, "my own log is never passed to my runner")
        // I walk down into it: it is mine, so it never knocks me.
        r.scene.stageKeyDown(key(PlazaKeyCode.down))
        r.run(from: 316, to: 1500)
        XCTAssertGreaterThan(r.scene.runner.tile.y, me.y)
        XCTAssertFalse(r.scene.runner.isStunned(at: 1500))
        XCTAssertFalse(r.scene.runner.isProtected(at: 1500))
    }

    func testAReceivedBigLogKnocksMeOnceWhenItReachesMeAndAnotherKnocksMeEvenProtected() async throws {
        let r = try teamRig()
        let me = r.scene.runner.tile
        r.frame(1000)
        r.scene.receive(item(.bigLog, at: TilePoint(x: me.x, y: me.y - 4)), from: "r1")
        XCTAssertEqual(r.scene.drops.unspent.first?.start, 1000, "it starts on my clock at receipt")
        XCTAssertEqual(r.scene.drops.unspent.first?.columns, 0...13)
        r.run(from: 1016, to: 1300)
        XCTAssertFalse(r.scene.runner.isStunned(at: 1300))
        XCTAssertEqual(r.scene.runner.tile, me)
        r.run(from: 1316, to: 1500)
        XCTAssertTrue(r.scene.runner.isStunned(at: 1500))
        XCTAssertEqual(r.scene.runner.tile.y, me.y + 3, "knocked three down")
        XCTAssertFalse(r.scene.stars.root.isHidden)
        XCTAssertTrue(r.scene.drops.unspent.isEmpty, "spent: it hits a runner once")
        r.run(from: 1516, to: 2300)
        XCTAssertEqual(r.scene.runner.tile.y, me.y + 3, "the same log does not hit the runner it knocked a second time")
        XCTAssertFalse(r.scene.runner.isStunned(at: 2300))
        // Another log, while the first knock's protection still stands (till about 3340): items ignore protection.
        r.scene.receive(item(.bigLog, at: TilePoint(x: me.x, y: me.y - 1)), from: "r2")
        XCTAssertTrue(r.scene.runner.isProtected(at: 2300))
        r.run(from: 2316, to: 3200)
        XCTAssertGreaterThan(r.scene.runner.tile.y, me.y + 3, "knocked again although protected (down to the end of the course)")
    }

    func testSeventeenBigLogsKeepTheNewestSixteenAndMakeNoNodes() async throws {
        let r = try teamRig()
        let me = r.scene.runner.tile
        r.frame(1000)
        let before = nodeCount(r.scene.root)
        for i in 0..<300 {
            r.frame(1000 + i)
            r.scene.receive(item(.bigLog, at: TilePoint(x: 2 + i % 10, y: me.y - 3)), from: "r1")
        }
        r.frame(1400)
        XCTAssertEqual(nodeCount(r.scene.root), before)
        let r2 = try teamRig()
        r2.frame(1000)
        for i in 0..<17 {
            r2.frame(1000 + i)
            r2.scene.receive(item(.bigLog, at: TilePoint(x: 5, y: me.y - 8)), from: "r1")
        }
        let rolls = r2.scene.drops.unspent
        XCTAssertEqual(rolls.count, 16)
        XCTAssertEqual(rolls.map(\.start), Array(1001...1016), "the oldest went")
        r2.frame(1017)
        XCTAssertEqual(shown(r2.scene.drops.logSprites).count, 16 * PlazaRaceDrops.piecesPerLog)
        XCTAssertEqual(r2.scene.drops.logSprites.count, 16 * PlazaRaceDrops.piecesPerLog, "the pool was made with the scene")
    }

    // MARK: item names over heads and the hint

    func testAChatBubbleLiftsTheItemTagAboveIt() async throws {
        let r = try teamRig()
        r.scene.drawRoll = { 0 }
        let y = r.scene.course.startRow
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: 8, y: y - 3))])
        let ms = walkOntoBox(r)
        r.frame(ms + 16)
        try XCTUnwrap(r.scene.effects("a")).showPicked(.slow, from: r.scene.clock)
        r.scene.showChat(memberID: "a", text: "안녕")
        r.scene.showChat(memberID: nil, text: "나야")
        r.frame(ms + 32)
        let cameraY = r.scene.camera.position.y
        for (id, actor) in [(String?.none, r.scene.runnerActor), ("a", try XCTUnwrap(r.scene.rivalActor("a")))] {
            let fx = try XCTUnwrap(r.scene.effects(id))
            let bubble = try XCTUnwrap(actor.emoteFrame, "a bubble shows")
            XCTAssertFalse(fx.tag.isHidden)
            XCTAssertGreaterThanOrEqual(fx.tag.position.y - fx.tag.size.height / 2, bubble.maxY + cameraY, "the tag stands above the bubble: \(id ?? "me")")
        }
    }

    /// The item name stands over the runner's name plate, not on it (seen in the offscreen render at 600 x 372, where the name plate
    /// reaches higher than the fixed height the tag used to take).
    func testTheItemNameStandsAboveTheNamePlate() async throws {
        for size in [small, big] {
            let r = try teamRig(size: size)
            r.scene.drawRoll = { 0 }
            let y = r.scene.course.startRow
            r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: 8, y: y - 3))])
            let ms = walkOntoBox(r)
            r.frame(ms + 16)
            try XCTUnwrap(r.scene.effects("a")).showPicked(.slow, from: r.scene.clock)
            r.frame(ms + 32)
            let cameraY = r.scene.camera.position.y
            func clearance(_ fx: PlazaRaceEffects, _ actor: PlazaActor) throws -> CGFloat {
                XCTAssertFalse(fx.tag.isHidden)
                return fx.tag.position.y - fx.tag.size.height / 2 - (actor.namePlateTop + cameraY)
            }
            let mine = try clearance(try XCTUnwrap(r.scene.effects(nil)), r.scene.runnerActor)
            let rival = try clearance(try XCTUnwrap(r.scene.effects("a")), try XCTUnwrap(r.scene.rivalActor("a")))
            XCTAssertGreaterThanOrEqual(mine, 0, "my name tag is on my name plate at \(size)")
            XCTAssertGreaterThanOrEqual(rival, 0, "the rival's name tag is on its name plate at \(size)")
        }
    }

    func testTheLongestItemHintFitsTheSmallestWindow() async throws {
        for size in [small, big] {
            for backing in [CGFloat(1), 2] {
                for item in PlazaRaceItem.allCases {
                    let r = try teamRig(players: 8, size: size)
                    r.scene.backingOverride = backing
                    r.scene.setRivals((1..<8).map { i in
                        rival("member-name\(i)", seat: i, at: PlazaRace.startTile(seat: i, of: 8, row: r.scene.course.startRow))
                    })
                    r.scene.giveItemForTesting(item)
                    r.frame(100)
                    let where_ = "\(size) @\(backing)x \(item)"
                    XCTAssertEqual(r.scene.hudTexts.hint, L(.ko).plazaRaceItemHint(L(.ko).plazaRaceItemName(item)), where_)
                    let rect = r.scene.viewRect
                    let pills = r.scene.hudPillFrames, bar = r.scene.hudBarFrame
                    XCTAssertEqual(pills.count, 3, where_)
                    for i in pills.indices {
                        XCTAssertTrue(PlazaTestGeometry.inside(pills[i], rect), "\(where_): pill outside")
                        for j in pills.indices where j > i { XCTAssertFalse(PlazaTestGeometry.overlaps(pills[i], pills[j]), "\(where_): pills overlap") }
                        XCTAssertFalse(PlazaTestGeometry.overlaps(pills[i], bar), "\(where_): a pill over the bar")
                    }
                    for t in r.scene.hudTextFrames { XCTAssertTrue(PlazaTestGeometry.inside(t, rect), "\(where_): text outside") }
                }
            }
        }
    }

    /// The real names are short enough to fit even unshrunk, so a hint wider than the room is fed to the HUD itself.
    func testAHintWiderThanTheRoomShrinksToFitBetweenTheBarAndTheEdge() async throws {
        let hud = PlazaRaceHUD(camera: PlazaNode())
        hud.setMembers([("me", PlazaColor(hex: 0xFFFFFF))], course: plain())
        let side: CGFloat = 32, rect = CGRect(x: -288, y: -176, width: 18 * side, height: 11 * side)
        let texts = PlazaRaceHUDTexts(top: "t", rank: "r", hint: String(repeating: "가나다라마 ", count: 12))
        hud.layout(texts, view: rect, side: side, backing: 2, size: CGSize(width: 600, height: 372), course: plain(), rows: [:], mine: "me")
        let bar = hud.barPillFrame
        XCTAssertEqual(hud.pillFrames.count, 3)
        for pill in hud.pillFrames {
            XCTAssertTrue(PlazaTestGeometry.inside(pill, rect))
            XCTAssertFalse(PlazaTestGeometry.overlaps(pill, bar), "a pill over the bar")
        }
    }

    func testItemsMakeNoNodes() async throws {
        let r = try teamRig()
        let me = r.scene.runner.tile
        r.scene.drawRoll = { 0 }
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: 8, y: me.y - 3))])
        r.frame(0)
        let before = nodeCount(r.scene.root)
        let ms = walkOntoBox(r)
        r.frame(ms + 16)
        XCTAssertEqual(nodeCount(r.scene.root), before, "a pick-up")
        var bombOnRival = 0   // the time bomb hangs over rival "a" from now on: the actor's bomb node (made with it) joins the camera
        for item in PlazaRaceItem.allCases {
            r.scene.giveItemForTesting(item)
            r.scene.stageKeyDown(key(PlazaKeyCode.z))
            r.frame(r.scene.raceMilliseconds + 16)
            if item == .timeBomb { bombOnRival = 1 }
            XCTAssertNil(r.scene.heldItem, "Space used the \(item)")
            XCTAssertEqual(nodeCount(r.scene.root), before + bombOnRival, "Space with \(item)")
        }
        // And the same items received. The time bomb puts the actor's one bomb node on my camera (made with the actor), nothing more.
        r.scene.receive(item(.timeBomb, at: TilePoint(x: 6, y: me.y - 20), naming: ["me"]), from: "a")
        r.frame(r.scene.raceMilliseconds + 16)
        let withBomb = nodeCount(r.scene.root) + nodeCount(r.scene.camera)
        for (_, action) in itemActions {
            r.scene.receive(item(action, at: TilePoint(x: 6, y: me.y - 20), naming: action == .bigLog ? nil : ["me"]), from: "a")
            r.frame(r.scene.raceMilliseconds + 16)
            XCTAssertEqual(nodeCount(r.scene.root) + nodeCount(r.scene.camera), withBomb, "receiving \(action)")
        }
    }

    /// The burst's sprites belong to the plaza's firework layer, whose pool is made with the scene (`prewarm`): no blast makes a node, only the
    /// actor's bomb node comes and goes.
    func testRepeatedBlastsReuseTheBurstSprites() async throws {
        try XCTSkipIf(PlazaActor.bombTextures.isEmpty, "bundled plaza-bomb.png missing")
        let r = try teamRig()
        let me = r.scene.runner.tile
        r.frame(0)
        let baseline = nodeCount(r.scene.root) + nodeCount(r.scene.camera)
        /// The most nodes the tree held from the receipt of a bomb to 0.7 s after its blast.
        func peak(at start: Int) -> Int {
            r.frame(start)
            r.scene.receive(item(.timeBomb, at: TilePoint(x: 6, y: me.y - 20), naming: ["me"]), from: "a")
            var most = 0
            for ms in stride(from: start + 16, through: start + 3700, by: 16) {
                r.frame(ms)
                most = max(most, nodeCount(r.scene.root) + nodeCount(r.scene.camera))
            }
            return most
        }
        let first = peak(at: 500)
        XCTAssertEqual(r.scene.runner.blastedAt, 3500)
        let second = peak(at: 6016)
        XCTAssertEqual(r.scene.runner.blastedAt, 9016)
        let third = peak(at: 12016)
        XCTAssertEqual(r.scene.runner.blastedAt, 15016)
        XCTAssertEqual(third, second, "the pool has stopped growing")
        // The bomb node, counted twice here (under the root and under the camera): the burst's sprites were made with the scene.
        XCTAssertLessThanOrEqual(first - baseline, 2)
        XCTAssertLessThanOrEqual(second - baseline, 2)
    }

    // MARK: two scenes, both still running (the defect never showed with rivals that stood still)

    /// Two scenes, `a` (seat 0) and `b` (seat 1), each the other's rival through its run reports, wired to hear each other's signals.
    /// Neither stands still: both keep their Up key down.
    private func movingPair() throws -> (a: Rig, b: Rig, aOut: Box, bOut: Box) {
        let a = try teamRig(seat: 0, me: "a"), b = try teamRig(seat: 1, me: "b")
        let aOut = Box(), bOut = Box()
        a.scene.onSignal = { aOut.list.append($0); b.scene.receive($0, from: "a") }
        b.scene.onSignal = { bOut.list.append($0); a.scene.receive($0, from: "b") }
        a.scene.onRun = { [b, self] run in b.scene.setRivals([self.rival("a", seat: 0, at: nil).with(run)]) }
        b.scene.onRun = { [a, self] run in a.scene.setRivals([self.rival("b", seat: 1, at: nil).with(run)]) }
        a.scene.stageKeyDown(key(PlazaKeyCode.up))
        b.scene.stageKeyDown(key(PlazaKeyCode.up))
        var ms = 0
        while ms < 1500 { a.frame(ms); b.frame(ms); ms += 16 }
        return (a, b, aOut, bOut)
    }

    func testTheItemKeyWorksBetweenTwoRunnersWhoBothKeepRunning() async throws {
        for (item, action) in itemActions {
            let (a, b, _, bOut) = try movingPair()
            b.scene.giveItemForTesting(item)
            b.scene.stageKeyDown(key(PlazaKeyCode.z))
            XCTAssertEqual(bOut.list.map(\.action), [action], "\(item)")
            XCTAssertNil(b.scene.heldItem, "\(item)")
            XCTAssertEqual(b.scene.lastUse?.item, item)
            XCTAssertEqual(a.scene.lastUse?.item, item, "the other screen is told what was used")
            XCTAssertEqual(a.scene.lastUse?.by, "b", "and by whom")
            let ms = a.scene.raceMilliseconds
            switch item {
            case .timeBomb: XCTAssertNotNil(a.scene.runner.bombFuseEnd)
            case .slow: XCTAssertTrue(a.scene.runner.isSlowed(at: ms))
            case .blackout: XCTAssertTrue(a.scene.isDark)
            case .gather: XCTAssertTrue(a.scene.runner.isGathering(at: ms))
            case .bigLog: XCTAssertEqual(a.scene.drops.unspent.count, 1)
            }
        }
    }

    /// The old bomb could be outrun; the time bomb cannot: it goes off wherever the runner is, three seconds on.
    func testATimeBombStopsARunnerWhoNeverStopsRunning() async throws {
        let (a, b, _, _) = try movingPair()
        var ms = a.scene.raceMilliseconds + 16
        b.scene.giveItemForTesting(.timeBomb)
        b.scene.stageKeyDown(key(PlazaKeyCode.z))
        let pressed = ms
        var stunnedAt: Int?
        let before = a.scene.runner.tile
        while ms < pressed + 3300 {
            a.frame(ms); b.frame(ms)
            if stunnedAt == nil, a.scene.runner.isStunned(at: ms) { stunnedAt = ms }
            ms += 16
        }
        let hit = try XCTUnwrap(stunnedAt, "the leader was stopped")
        XCTAssertGreaterThanOrEqual(hit, pressed + 2900)
        XCTAssertLessThan(a.scene.runner.tile.y, before.y - 8, "and it ran the whole time")
        XCTAssertNil(b.scene.runner.bombFuseEnd, "the user is not the bomb's target")
    }
    // MARK: what the other runners' items look like on my screen (rework spec §5.5–5.6)

    /// A time bomb A used on B hangs over B on both screens for three seconds, then blasts on both.
    func testATimeBombHangsOverTheVictimOnBothScreensAndBlastsOnBoth() async throws {
        let (a, b, _, _) = try movingPair()
        var ms = a.scene.raceMilliseconds + 16
        a.scene.giveItemForTesting(.timeBomb)
        a.scene.stageKeyDown(key(PlazaKeyCode.z))
        let pressed = ms
        var aBlastAt: Int?, bBlastAt: Int?, aBurst = false, bBurst = false
        while ms < pressed + 3500 {
            a.frame(ms); b.frame(ms)
            if ms < pressed + 2900 {
                XCTAssertTrue(a.scene.rivals.hasBomb("b"), "the bomb over B on A's screen at \(ms - pressed)")
                XCTAssertTrue(b.scene.runnerActor.hasBomb, "and on B's own at \(ms - pressed)")
            }
            if aBlastAt == nil, a.scene.rivalActor("b")?.isBlasting == true { aBlastAt = ms - pressed }
            if bBlastAt == nil, b.scene.runnerActor.isBlasting { bBlastAt = ms - pressed }
            aBurst = aBurst || a.scene.blastSpritesShown > 0
            bBurst = bBurst || b.scene.blastSpritesShown > 0
            ms += 16
        }
        let drawnOnA = try XCTUnwrap(aBlastAt, "the blast on A's screen"), drawnOnB = try XCTUnwrap(bBlastAt, "the blast on B's screen")
        XCTAssertEqual(Double(drawnOnA), 3000, accuracy: 100)
        XCTAssertEqual(Double(drawnOnB), 3000, accuracy: 100)
        XCTAssertTrue(aBurst && bBurst, "a burst on both screens")
        XCTAssertFalse(a.scene.rivals.hasBomb("b"))
        XCTAssertFalse(b.scene.runnerActor.hasBomb)
        XCTAssertNil(a.scene.runnerActor.hasBomb ? true : nil, "A is not the target")
        XCTAssertTrue(b.scene.runner.isStunned(at: pressed + 3100) || b.scene.runner.blastedAt != nil, "B is stunned on B's PC")
        XCTAssertTrue(a.scene.rivals.showsStars("b"), "and A sees its stars")
    }

    /// A stands behind B; the gather pulls B back to A's row. Both screens end B on the same tile; A's drawing slides there in a straight
    /// line (never a blink), and what B's presence tells afterwards does not draw it from where it was.
    func testGatherSlidesTheVictimOnBothScreensToTheSameTile() async throws {
        let (a, b, _, _) = try movingPair()
        a.scene.stageKeyUp(keyCode: PlazaKeyCode.up)
        var ms = a.scene.raceMilliseconds + 16
        for _ in 0..<60 { a.frame(ms); b.frame(ms); ms += 16 }   // B runs on and gets ahead
        let user = a.scene.runner.tile
        let old = b.scene.runner.tile
        XCTAssertLessThan(old.y, user.y - 4, "B is well ahead")
        let landing = try XCTUnwrap(PlazaRaceItems.landings(course: a.scene.course, user: user, targets: ["b"])["b"])
        let slide = PlazaRaceRunner.gatherMs(from: old, to: landing)
        let stepBound = Double(max(abs(landing.x - old.x), abs(landing.y - old.y))) / (Double(slide) / 1000) * 0.016
        a.scene.giveItemForTesting(.gather)
        a.scene.stageKeyDown(key(PlazaKeyCode.z))
        let pressed = ms
        XCTAssertTrue(a.scene.rivals.isGathering("b"))
        let s = a.scene.side
        func drawn() throws -> CGPoint {
            let actor = try XCTUnwrap(a.scene.rivalActor("b"))
            return CGPoint(x: actor.characterX / s, y: actor.characterY / s)
        }
        var last = try drawn(), biggest = 0.0, ended: CGPoint?, bTiles: Set<TilePoint> = []
        while ms < pressed + 1500 {
            a.frame(ms); b.frame(ms)
            let now = try drawn()
            biggest = max(biggest, Double(max(abs(now.x - last.x), abs(now.y - last.y))))
            last = now
            if ended == nil, !a.scene.rivals.isGathering("b") { ended = now }
            if b.scene.runner.isGathering(at: ms) { bTiles.insert(b.scene.runner.tile) }
            ms += 16
        }
        XCTAssertEqual(bTiles, [landing], "B's PC slides to the landing tile")
        let end = try XCTUnwrap(ended, "A's drawing ended its slide")
        let me = CGFloat(a.scene.runnerActor.characterY) / s
        XCTAssertEqual(end.x, 2 + CGFloat(landing.x) + 0.5, accuracy: 0.2, "and so does A's drawing (column)")
        XCTAssertEqual(end.y - me, -CGFloat(landing.y - user.y), accuracy: 0.2, "(row, against my own runner)")
        XCTAssertLessThanOrEqual(biggest, stepBound + 0.1, "never more than the slide's step in one frame, not even after it")
    }

    func testASlowedRivalShowsStarsUntilTheEnd() async throws {
        let (a, b, _, _) = try movingPair()
        var ms = a.scene.raceMilliseconds + 16
        XCTAssertFalse(a.scene.rivals.showsStars("b"))
        a.scene.giveItemForTesting(.slow)
        a.scene.stageKeyDown(key(PlazaKeyCode.z))
        let pressed = ms
        var last: Int?
        while ms < pressed + 4400 {
            a.frame(ms); b.frame(ms)
            if a.scene.rivals.showsStars("b") { last = ms - pressed }
            ms += 16
        }
        XCTAssertTrue(b.scene.runner.isSlowed(at: pressed + 100) || b.scene.runner.isSlowed(at: pressed + 3000), "B is slowed on its own PC")
        XCTAssertEqual(Double(try XCTUnwrap(last)), 4000, accuracy: 100, "the stars show to the end of the slow, and not past it")
        XCTAssertFalse(a.scene.rivals.showsStars("b"))
    }

    /// A scene with two rivals, "a" and "b", both running (their tiles advance with the frames), and me.
    /// `step(ms, b:)` is one frame; `b` is where rival "b" says it is (nil: running on).
    private func threeRacers() throws -> (r: Rig, step: (Int, TilePoint?) -> Void) {
        let r = try teamRig(players: 3)
        let me = r.scene.runner.tile
        func at(_ ms: Int, _ x: Int) -> TilePoint { TilePoint(x: x, y: me.y - 6 - ms / 200) }
        let step = { (ms: Int, b: TilePoint?) in
            r.scene.setRivals([self.rival("a", seat: 1, at: at(ms, 6)), self.rival("b", seat: 2, at: b ?? at(ms, 10))])
            r.frame(ms)
        }
        step(0, nil)
        return (r, step)
    }

    /// The third racer's view: "a" hits "b" and me. Two-scene tests never reach it.
    func testIDrawAnotherRunnersItemThatHitsATeammate() async throws {
        let (r, step) = try threeRacers()
        let user = TilePoint(x: 6, y: r.scene.runner.tile.y - 6)
        var ms = 100
        step(ms, nil)
        r.scene.receive(item(.timeBomb, at: user, naming: ["b", "me"]), from: "a")
        r.scene.receive(item(.slow, at: user, naming: ["b", "me"]), from: "a")
        r.scene.receive(item(.gather, at: user, naming: ["b", "me"]), from: "a")
        step(ms + 16, nil)
        ms += 16
        XCTAssertTrue(r.scene.rivals.hasBomb("b"))
        XCTAssertTrue(r.scene.rivals.showsStars("b"))
        XCTAssertTrue(r.scene.rivals.isGathering("b"))
        XCTAssertNotNil(r.scene.runner.bombFuseEnd, "I am hit too")
        XCTAssertTrue(r.scene.runner.isSlowed(at: r.scene.raceMilliseconds))
        XCTAssertTrue(r.scene.runner.isGathering(at: r.scene.raceMilliseconds))
        let landings = PlazaRaceItems.landings(course: r.scene.course, user: user, targets: ["b", "me"])
        let landing = try XCTUnwrap(landings["b"])
        XCTAssertEqual(r.scene.runner.tile, try XCTUnwrap(landings["me"]))
        let actor = try XCTUnwrap(r.scene.rivalActor("b")), s = r.scene.side
        while r.scene.rivals.isGathering("b"), ms < 3000 { ms += 16; step(ms, landing) }   // b's own PC says it stands on the landing
        XCTAssertEqual(actor.characterX, (2 + CGFloat(landing.x) + 0.5) * s, accuracy: s * 0.2, "b's slide ended on its landing")
        XCTAssertEqual((actor.characterY - r.scene.runnerActor.characterY) / s, -CGFloat(landing.y - landings["me"]!.y), accuracy: 0.3)
    }

    func testGatherDustComesFromThePool() async throws {
        let (r, step) = try threeRacers()
        let user = TilePoint(x: 6, y: r.scene.runner.tile.y - 6)
        step(100, nil)
        let before = nodeCount(r.scene.root)
        XCTAssertEqual(r.scene.dust.poolCount, PlazaRaceDust.poolSize)
        XCTAssertEqual(r.scene.dust.visibleCount, 0)
        r.scene.receive(item(.gather, at: user, naming: ["b", "me"]), from: "a")
        var most = 0, ms = 116
        while ms < 1000 { step(ms, nil); most = max(most, r.scene.dust.visibleCount); XCTAssertEqual(nodeCount(r.scene.root), before, "at \(ms)"); ms += 16 }
        XCTAssertGreaterThan(most, 2, "dust drops behind the sliding runners")
        XCTAssertLessThanOrEqual(most, PlazaRaceDust.poolSize)
        while ms < 1500 { step(ms, nil); ms += 16 }
        XCTAssertEqual(r.scene.dust.visibleCount, 0, "it fades away")
        let calm = try teamRig(reduceMotion: true)
        XCTAssertEqual(calm.scene.dust.poolCount, 0, "no dust under reduce motion")
    }

    /// Dust plus three afterimages (owner's pick, 2026-12-15): a rival on a slide leaves three translucent copies of itself behind it.
    func testARivalOnAGatherSlideLeavesThreeFadingGhostsBehindIt() async throws {
        let (r, step) = try threeRacers()
        let user = TilePoint(x: 6, y: r.scene.runner.tile.y - 6)
        step(100, nil)
        for id in ["a", "b"] { r.scene.setRivalFrames(id, frames()) }
        XCTAssertEqual(r.scene.ghosts.poolCount, 3 * PlazaRace.maxPlayers)
        XCTAssertEqual(r.scene.ghosts.visibleCount, 0)
        r.scene.receive(item(.gather, at: user, naming: ["b"]), from: "a")
        let actor = try XCTUnwrap(r.scene.rivalActor("b"))
        var seen: [(alpha: CGFloat, position: CGPoint, z: CGFloat)] = [], at = CGPoint.zero, atZ = CGFloat(0), ms = 116, startShown = -1
        while ms < 1500 {
            step(ms, nil)
            if startShown < 0 { startShown = r.scene.ghosts.visibleCount }
            if ms >= 116 + 500, seen.isEmpty, r.scene.rivals.isGathering("b") { seen = r.scene.ghosts.shown; at = CGPoint(x: actor.characterX, y: actor.characterY); atZ = actor.characterZ }
            ms += 16
        }
        XCTAssertEqual(startShown, 0, "no ghost stacked on the runner at the start")
        XCTAssertEqual(seen.count, 3, "three")
        guard seen.count == 3 else { return }
        let ordered = seen.sorted { $0.alpha > $1.alpha }
        for (k, ghost) in ordered.enumerated() { XCTAssertEqual(ghost.alpha, PlazaRaceGhosts.alphas[k], accuracy: 0.001, "0.45 / 0.28 / 0.14") }
        func away(_ p: CGPoint) -> CGFloat { hypot(p.x - at.x, p.y - at.y) }
        XCTAssertGreaterThan(away(ordered[0].position), 1, "the first stands off the rival")
        XCTAssertGreaterThan(away(ordered[1].position), away(ordered[0].position) + 1, "each farther back along the slide than the one before")
        XCTAssertGreaterThan(away(ordered[2].position), away(ordered[1].position) + 1)
        XCTAssertTrue(ordered.allSatisfy { $0.z < atZ }, "behind the rival")
        XCTAssertEqual(r.scene.ghosts.visibleCount, 0, "none once the slide is over")
    }

    func testMyOwnGatherSlideLeavesGhostsToo() async throws {
        let (r, step) = try threeRacers()
        step(100, nil)
        for id in ["a", "b"] { r.scene.setRivalFrames(id, frames()) }
        let user = TilePoint(x: 6, y: r.scene.runner.tile.y - 6)
        r.scene.receive(item(.gather, at: user, naming: ["me"]), from: "a")
        var most = 0, ms = 116
        while ms < 1600 { step(ms, nil); most = max(most, r.scene.ghosts.visibleCount); ms += 16 }
        XCTAssertEqual(most, 3, "my own slide leaves three")
        XCTAssertEqual(r.scene.ghosts.visibleCount, 0)
    }

    func testNoGhostsUnderReduceMotion() async throws {
        let calm = try teamRig(reduceMotion: true)
        XCTAssertEqual(calm.scene.ghosts.poolCount, 0)
        XCTAssertEqual(calm.scene.ghosts.visibleCount, 0)
    }

    func testGhostsMakeNoNodesDuringTheRace() async throws {
        let (r, step) = try threeRacers()
        let user = TilePoint(x: 6, y: r.scene.runner.tile.y - 6)
        step(100, nil)
        for id in ["a", "b"] { r.scene.setRivalFrames(id, frames()) }
        let before = nodeCount(r.scene.root)
        r.scene.receive(item(.gather, at: user, naming: ["b", "me"]), from: "a")
        var most = 0, ms = 116
        while ms < 1700 { step(ms, nil); most = max(most, r.scene.ghosts.visibleCount); XCTAssertEqual(nodeCount(r.scene.root), before, "at \(ms)"); ms += 16 }
        XCTAssertEqual(most, 6, "both slides draw their three")
    }

    /// A blast, mine and a rival's, makes no node: the burst's sprites were made with the scene.
    func testBlastsOfMineAndOfARivalMakeNoNodes() async throws {
        let (r, step) = try threeRacers()
        let user = TilePoint(x: 6, y: r.scene.runner.tile.y - 6)
        step(100, nil)
        let before = nodeCount(r.scene.root)
        r.scene.receive(item(.timeBomb, at: user, naming: ["b", "me"]), from: "a")
        var most = 0, burst = false, rivalBlast = false, mineBlast = false, ms = 116
        while ms < 4200 {
            step(ms, nil)
            most = max(most, nodeCount(r.scene.root))
            burst = burst || r.scene.blastSpritesShown > 0
            rivalBlast = rivalBlast || r.scene.rivalActor("b")?.isBlasting == true
            mineBlast = mineBlast || r.scene.runnerActor.isBlasting
            ms += 16
        }
        XCTAssertTrue(burst && rivalBlast && mineBlast, "both blasts happened")
        XCTAssertLessThanOrEqual(most, before + 2, "only the two bomb nodes come and go")
    }

    /// A bomb that has not gone off when its runner finishes (or its window hides) just vanishes on my screen: no blast, no spin, no burst
    /// (rework spec §5.3).
    func testABombOnARivalWhoFinishesOrGoesAwayBeforeTheFuseNeverBlasts() async throws {
        for ending in ["finished", "away"] {
            let (r, step) = try threeRacers()
            let user = TilePoint(x: 6, y: r.scene.runner.tile.y - 6)
            step(100, nil)
            r.scene.receive(item(.timeBomb, at: user, naming: ["b"]), from: "a")
            r.scene.receive(item(.slow, at: user, naming: ["b"]), from: "a")
            step(116, nil)
            XCTAssertTrue(r.scene.rivals.hasBomb("b"), ending)
            XCTAssertTrue(r.scene.rivals.showsStars("b"), ending)
            let tile = TilePoint(x: 10, y: r.scene.runner.tile.y - 8)
            let done = rival("b", seat: 2, at: tile, away: ending == "away" ? true : nil, finishMs: ending == "finished" ? 400 : nil)
            var blasted = false, burst = false
            var ms = 132
            while ms < 3800 {
                r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: 6, y: tile.y)), done])
                r.frame(ms)
                blasted = blasted || r.scene.rivalActor("b")?.isBlasting == true
                burst = burst || r.scene.blastSpritesShown > 0
                XCTAssertFalse(r.scene.rivals.hasBomb("b"), "\(ending) at \(ms)")
                XCTAssertFalse(r.scene.rivals.showsStars("b"), "no stars (\(ending) at \(ms))")
                ms += 16
            }
            XCTAssertFalse(blasted, "no spin (\(ending))")
            XCTAssertFalse(burst, "no burst (\(ending))")
        }
    }

    /// An item that names a rival who is already finished or away changes nothing for it on my screen (only its own PC could judge it).
    func testAnItemNamingAFinishedOrAwayRivalChangesNothingForIt() async throws {
        for ending in ["finished", "away"] {
            let (r, _) = try threeRacers()
            let me = r.scene.runner.tile
            let user = TilePoint(x: 6, y: me.y - 6)
            let b = rival("b", seat: 2, at: TilePoint(x: 10, y: me.y - 7), away: ending == "away" ? true : nil, finishMs: ending == "finished" ? 50 : nil)
            r.scene.setRivals([rival("a", seat: 1, at: user), b])
            r.frame(100)
            for action in [PlazaRaceSignal.Action.timeBomb, .slow, .gather] {
                r.scene.receive(item(action, at: user, naming: ["b"]), from: "a")
            }
            r.frame(116)
            XCTAssertFalse(r.scene.rivals.hasBomb("b"), ending)
            XCTAssertFalse(r.scene.rivals.showsStars("b"), ending)
            XCTAssertFalse(r.scene.rivals.isGathering("b"), ending)
            XCTAssertEqual(r.scene.lastUse?.item, .gather, "the banner still names the use (\(ending))")
        }
    }

    /// A rival that finishes mid-slide ends the slide at once and follows its run's tile again; a gather during the hold keeps the
    /// original pre-gather tile as the one a stale presence still says (T6).
    func testAFinishEndsASlideAndASecondGatherKeepsTheStaleTile() async throws {
        let (r, step) = try threeRacers()
        let me = r.scene.runner.tile
        let user = TilePoint(x: 6, y: me.y - 6)
        step(100, nil)
        r.scene.receive(item(.gather, at: user, naming: ["b"]), from: "a")
        step(116, nil)
        XCTAssertTrue(r.scene.rivals.isGathering("b"))
        let end = TilePoint(x: 10, y: me.y - 9)
        r.scene.setRivals([rival("a", seat: 1, at: user), rival("b", seat: 2, at: end, finishMs: 300)])
        r.frame(132)
        XCTAssertFalse(r.scene.rivals.isGathering("b"), "a finished rival's slide ends")
        for ms in stride(from: 148, to: 1500, by: 16) { r.frame(ms) }
        let actor = try XCTUnwrap(r.scene.rivalActor("b")), s = r.scene.side
        let atY = r.scene.runnerActor.characterY - CGFloat(end.y - me.y) * s
        XCTAssertEqual(Double((actor.characterY - atY) / s), 0, accuracy: 0.3, "and it follows its run's tile again")

        // T6: a second gather after the first slide, with the presence still saying the pre-gather tile.
        let (q, qstep) = try threeRacers()
        let stale = TilePoint(x: 10, y: q.scene.runner.tile.y - 6)
        qstep(100, stale)
        q.scene.receive(item(.gather, at: user, naming: ["b"]), from: "a")
        var ms = 116
        while ms < 1700 { qstep(ms, stale); ms += 16 }
        XCTAssertFalse(q.scene.rivals.isGathering("b"))
        let user2 = TilePoint(x: 6, y: q.scene.runner.tile.y - 3)
        q.scene.receive(item(.gather, at: user2, naming: ["b"]), from: "a")
        let second = try XCTUnwrap(PlazaRaceItems.landings(course: q.scene.course, user: user2, targets: ["b"])["b"])
        while ms < 3600 { qstep(ms, stale); ms += 16 }
        let qa = try XCTUnwrap(q.scene.rivalActor("b")), qs = q.scene.side
        let y = q.scene.runnerActor.characterY - CGFloat(second.y - q.scene.runner.tile.y) * qs
        XCTAssertEqual(Double((qa.characterY - y) / qs), 0, accuracy: 0.3, "still on the second landing, not walked back to the stale tile")
    }

    /// A gather that lands on a box row gives nothing while the slide runs; the box counts once the slide has ended (M2).
    func testAGatherOntoABoxRowPicksNothingUntilTheSlideEnds() async throws {
        let r = try teamRig()
        r.scene.drawRoll = { 0 }
        let row = r.scene.course.boxRows.last!
        let user = TilePoint(x: 6, y: row)
        r.scene.setRivals([rival("a", seat: 1, at: user)])
        r.frame(100)
        let landing = try XCTUnwrap(PlazaRaceItems.landings(course: r.scene.course, user: user, targets: ["me"])["me"])
        XCTAssertTrue(r.scene.course.isBox(landing), "the landing is a box tile")
        r.scene.receive(item(.gather, at: user, naming: ["me"]), from: "a")
        XCTAssertTrue(r.scene.runner.isGathering(at: 100))
        var ms = 116
        while r.scene.runner.isGathering(at: ms) {
            r.frame(ms)
            XCTAssertNil(r.scene.heldItem, "no item on the slide (\(ms))")
            XCTAssertTrue(crateShown(r)[crateShown(r).count - 1].allSatisfy { $0 }, "the row stays until the slide ends (\(ms))")
            ms += 16
        }
        r.frame(ms)
        r.frame(ms + 16)
        XCTAssertEqual(r.scene.heldItem, .bigLog, "the touch applies once it has ended")
        XCTAssertTrue(crateShown(r)[crateShown(r).count - 1].allSatisfy { !$0 }, "and the row is consumed")
    }

    /// A gather toward water is not drawn swimming until the slide has ended (M3).
    func testIAmNotDrawnSwimmingOnAGatherSlideTowardWater() async throws {
        var c = Course.bare(floors: [.grass, .water, .grass, .water, .grass])
        c.bridges = []   // no deck: the whole row is water, so the landing beside the user is water too
        // A water row clear of the start.
        let row = try XCTUnwrap((0..<c.rows).reversed().first { y in
            y < c.startRow - 4 && (0..<PlazaRace.columns).allSatisfy { c.floor(at: TilePoint(x: $0, y: y)) == .water && c.isSoft(TilePoint(x: $0, y: y)) }
        })
        let r = try teamRig(c)
        let user = TilePoint(x: 6, y: row)
        r.scene.setRivals([rival("a", seat: 1, at: user)])
        r.frame(100)
        let landing = try XCTUnwrap(PlazaRaceItems.landings(course: c, user: user, targets: ["me"])["me"])
        XCTAssertTrue(c.isSoft(landing))
        r.scene.receive(item(.gather, at: user, naming: ["me"]), from: "a")
        var ms = 116
        while r.scene.runner.isGathering(at: ms) {
            r.frame(ms)
            XCTAssertFalse(r.scene.runnerActor.showsSwimRing, "not swimming on the slide (\(ms))")
            ms += 16
        }
        r.frame(ms)
        r.frame(ms + 16)
        XCTAssertTrue(r.scene.runnerActor.showsSwimRing, "swimming once it has landed")
    }

    /// A tackle that names nobody, or its own sender, does nothing; one without a direction lunges up; one from a sender I do not know
    /// is still judged by the tile it carries (wire input, spec §4).
    func testOddTacklesFromThePeersAreHandledWithoutTrouble() async throws {
        let r = try teamRig()
        let me = r.scene.runner.tile
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: me.x, y: me.y - 3))])
        r.frame(100)
        func tackle(target: String?, direction: PlazaDirection?, at tile: TilePoint, from sender: String) {
            r.scene.receive(PlazaRaceSignal(game: "g", round: 1, action: .tackle, target: target, direction: direction, tiles: 1, tile: tile), from: sender)
        }
        tackle(target: nil, direction: .up, at: me, from: "a")
        tackle(target: "a", direction: .up, at: me, from: "a")
        r.frame(116)
        XCTAssertFalse(r.scene.runner.isStunned(at: 116), "no target, or the sender itself: nothing")
        tackle(target: "a", direction: nil, at: TilePoint(x: me.x, y: me.y - 2), from: "me2")
        r.frame(124)
        XCTAssertFalse(try XCTUnwrap(r.scene.effects("a")).bump.isHidden, "a rival's bump shows even with no direction")
        tackle(target: "me", direction: .down, at: TilePoint(x: me.x, y: me.y - 1), from: "gone")
        r.frame(132)
        XCTAssertTrue(r.scene.runner.isStunned(at: 132), "a sender not on my screen is judged by the tile the signal carries")
    }

    /// A presence that has not caught up (it still says the pre-gather tile) never walks the rival back from the landing; once it says another
    /// tile, the rival follows it (spec §5.6).
    func testAStalePresenceNeverWalksAGatheredRivalBackAndAFreshOneIsFollowed() async throws {
        let (r, step) = try threeRacers()
        let user = TilePoint(x: 6, y: r.scene.runner.tile.y - 6)
        step(100, nil)
        let stale = TilePoint(x: 10, y: r.scene.runner.tile.y - 6 - 100 / 200)   // where b's presence says it is as the gather lands
        r.scene.receive(item(.gather, at: user, naming: ["b"]), from: "a")
        let landing = try XCTUnwrap(PlazaRaceItems.landings(course: r.scene.course, user: user, targets: ["b"])["b"])
        let actor = try XCTUnwrap(r.scene.rivalActor("b")), s = r.scene.side
        let mine = r.scene.runnerActor
        /// The drawn rival in tiles from the landing's foot (my runner stands still, so it is the reference).
        func offset() -> CGPoint {
            let atX = (2 + CGFloat(landing.x) + 0.5) * s
            let myTile = r.scene.runner.tile
            let atY = mine.characterY - CGFloat(landing.y - myTile.y) * s
            return CGPoint(x: (actor.characterX - atX) / s, y: (actor.characterY - atY) / s)
        }
        var ms = 116
        while ms < 1600 { step(ms, stale); ms += 16 }   // the whole slide and a good while after it
        XCTAssertFalse(r.scene.rivals.isGathering("b"))
        XCTAssertLessThan(abs(offset().x), 0.2, "still on the landing, not walked back to the stale tile")
        XCTAssertLessThan(abs(offset().y), 0.2)
        // The presence catches up: the landing, then a tile beside it. The rival follows.
        for _ in 0..<10 { step(ms, landing); ms += 16 }
        XCTAssertLessThan(abs(offset().y), 0.2, "the landing is where it is")
        let next = TilePoint(x: landing.x, y: landing.y - 1)
        for _ in 0..<40 { step(ms, next); ms += 16 }
        XCTAssertEqual(offset().y, 1, accuracy: 0.2, "a fresh presence is followed as usual")
    }

}

private extension PlazaRaceRival {
    /// The rival with this run report as its run.
    func with(_ run: PlazaRaceRun) -> PlazaRaceRival { var r = self; r.run = run; return r }
}
