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
                       protected: Bool? = nil, away: Bool? = nil, finishMs: Int? = nil) -> PlazaRaceRival {
        let run = tile.map { PlazaRaceRun(game: game, round: round, tile: $0, facing: .up, stunned: stunned, protected: protected,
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

    func testSpaceOvertakesSendsAndStepsUp() async throws {
        let r = try teamRig()
        let me = r.scene.runner.tile
        let box = signals(r)
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: me.x, y: me.y - 1))])
        r.frame(0)
        r.scene.stageKeyDown(key(PlazaKeyCode.space))
        XCTAssertEqual(box.list, [PlazaRaceSignal(game: "g", round: 1, action: .overtake, target: "a", direction: nil, tiles: nil, tile: me)])
        r.run(from: 16, to: 400)
        XCTAssertEqual(r.scene.runner.tile, TilePoint(x: me.x, y: me.y - 1), "through the runner ahead")
        r.scene.stageKeyDown(key(PlazaKeyCode.space))
        XCTAssertEqual(box.list.count, 1, "the cooldown")
    }

    func testNothingIsSentBeforeTheStartWhileStunnedOrAfterTheFinish() async throws {
        let r = try teamRig()
        let me = r.scene.runner.tile
        let box = signals(r)
        func ahead(_ t: TilePoint) { r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: t.x, y: t.y - 1))]) }
        func pressAll() { for k in [PlazaKeyCode.c, PlazaKeyCode.v, PlazaKeyCode.space] { r.scene.stageKeyDown(key(k)) } }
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
        for k in [PlazaKeyCode.c, PlazaKeyCode.v, PlazaKeyCode.space] { f.scene.stageKeyDown(key(k)) }
        XCTAssertTrue(fbox.list.isEmpty, "after the finish")
    }

    func testVAndSpaceDoNothingInWater() async throws {
        let home = PlazaRace.startTile(seat: 0, of: 2, row: plain().startRow)
        let r = try teamRig(pitCourse(around: home))
        let box = signals(r)
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: home.x, y: home.y - 2))])
        r.frame(0)
        r.scene.stageKeyDown(key(PlazaKeyCode.v))
        r.scene.stageKeyDown(key(PlazaKeyCode.space))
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

    func testAReceivedOvertakeMovesMeBehind() async throws {
        let r = try teamRig()
        let me = r.scene.runner.tile
        let from = TilePoint(x: me.x, y: me.y + 1)
        r.scene.setRivals([rival("a", seat: 1, at: from)])
        r.frame(100)
        r.scene.receive(signal(.overtake, at: from, target: "me"), from: "a")
        r.frame(116)
        XCTAssertEqual(r.scene.runner.tile, TilePoint(x: me.x, y: me.y + 2), "behind the overtaker's old tile")
        XCTAssertTrue(r.scene.runner.isProtected(at: 116))
        XCTAssertTrue(try XCTUnwrap(r.scene.effects(nil)).bump.isHidden, "an overtake has no bump")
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
        r.scene.receive(signal(.overtake, at: from, target: "stranger"), from: "a")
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
            let actions: [(PlazaRaceSignal.Action, String)] = [(.tackle, "b"), (.hit, "me"), (.hit, "b"), (.pull, "me"), (.overtake, "a")]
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

    /// A board that is not the final one: no race writes one any more, but the HUD's cover rule still tells the two apart.
    private func plainBoard(lines: [String] = ["1등 가 0:20.0", "2등 나 0:21.3"]) -> PlazaRaceBoard {
        PlazaRaceBoard(head: "h", lines: lines, foot: nil)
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

    func testTheBoardShowsBeforeTheCountdownOnly() async throws {
        let board = plainBoard()
        XCTAssertEqual(teamTexts(ms: -3100, board: board).board, board)
        XCTAssertNil(teamTexts(ms: -2900, board: board).board)
        XCTAssertEqual(teamTexts(ms: -2900, board: board).center, "3")
        XCTAssertNil(teamTexts(ms: -3100, board: board).top, "under the cover nothing else shows")
        let r = try teamRig()
        r.scene.setBoard(board)
        r.frame(-3100)
        XCTAssertEqual(r.scene.hudTexts.board, board)
        XCTAssertEqual(r.scene.hudTextFrames.count, board.lines.count + 1, "the head and the lines")
        r.frame(-2900)
        XCTAssertNil(r.scene.hudTexts.board)
        XCTAssertEqual(r.scene.hudTexts.center, "3")
        r.frame(3000)
        XCTAssertNil(r.scene.hudTexts.board)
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
        for k in [PlazaKeyCode.c, PlazaKeyCode.v, PlazaKeyCode.space, PlazaKeyCode.up] { r.scene.stageKeyDown(key(k)) }
        r.frame(400)
        XCTAssertTrue(box.list.isEmpty, "no signal under a board")
        XCTAssertEqual(r.scene.runner.tile, me, "no step under a board")
        r.scene.setBoard(nil)
        r.scene.stageKeyDown(key(PlazaKeyCode.c))
        XCTAssertEqual(box.list.count, 1, "the same key works without a board")
    }

    func testSpaceOrEscCloseOnlyTheFinalBoard() async throws {
        let round = plainBoard()
        let final = try XCTUnwrap(PlazaRaceBoard.final(scoredState(players: 3, ended: true), me: "p0", name: { $0 }))
        let r = try teamRig(players: 3)
        var closed = 0, signals = 0
        r.scene.onCloseResult = { closed += 1 }
        r.scene.onSignal = { _ in signals += 1 }
        r.frame(-3500)
        r.scene.stageKeyDown(key(PlazaKeyCode.space))
        r.scene.stageKeyDown(key(PlazaKeyCode.escape))
        r.scene.setBoard(round)
        r.frame(-3400)
        r.scene.stageKeyDown(key(PlazaKeyCode.space))
        r.scene.stageKeyDown(key(PlazaKeyCode.escape))
        XCTAssertEqual(closed, 0, "no board, or a round's board: the keys do nothing")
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

    func testARoundBoardWithTheCloseHintAsItsFootDoesNotClose() async throws {
        var board = plainBoard()
        board.foot = L(.ko).plazaRaceCloseHint
        let r = try teamRig(players: 3)
        var closed = 0
        r.scene.onCloseResult = { closed += 1 }
        r.scene.setBoard(board)
        r.frame(-3400)
        r.scene.stageKeyDown(key(PlazaKeyCode.space))
        r.scene.stageKeyDown(key(PlazaKeyCode.escape))
        XCTAssertEqual(closed, 0, "the flag decides, not the foot's text")
        r.frame(4000)
        XCTAssertNil(r.scene.hudTexts.board, "a round board does not stay over the course")
    }

    func testEightLongNamesFitTheSmallestWindow() async throws {
        let round = plainBoard(lines: (0..<8).map { "\($0 + 1)등 \(longName("p\($0)")) 0:2\($0).0" })
        let final = try XCTUnwrap(PlazaRaceBoard.final(scoredState(players: 8, ended: true), me: "p1", name: longName))
        for size in [small, big] {
            for backing in [CGFloat(1), 2] {
                let r = try teamRig(players: 8, size: size)
                r.scene.backingOverride = backing
                let y = r.scene.course.startRow
                r.scene.setRivals((1..<8).map { rival("r\($0)", seat: $0, at: TilePoint(x: $0, y: y - $0 * 3)) })
                for (label, ms, board) in [("running", 5_000, nil), ("round", -3_500, round), ("final", 4_000, final)] as [(String, Int, PlazaRaceBoard?)] {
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

    // MARK: items (boxes, pick-up, Z, the shield, the hint)

    private func shieldedRival(_ id: String, seat: Int, at tile: TilePoint) -> PlazaRaceRival {
        PlazaRaceRival(id: id, seat: seat, nickname: id, color: PlazaColor(hex: 0xFFAA00),
                       run: PlazaRaceRun(game: "g", round: 1, tile: tile, facing: .up, shielded: true))
    }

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

    /// The crates' alphas, one list of six per box row (top row first).
    private func crateAlphas(_ r: Rig) -> [[CGFloat]] {
        let a = r.scene.crateSprites.map(\.alpha)
        return stride(from: 0, to: a.count, by: 6).map { Array(a[$0..<$0 + 6]) }
    }

    private func nodeCount(_ n: PlazaNode) -> Int { 1 + n.children.reduce(0) { $0 + nodeCount($1) } }

    func testSteppingOnABoxGivesAnItemDimsItsRowAndShowsItsName() async throws {
        let r = try teamRig()
        r.scene.drawRoll = { 0 }
        let start = r.scene.runner.tile
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: 8, y: start.y))])
        let ms = walkOntoBox(r)
        XCTAssertEqual(r.scene.heldItem, .shield)
        let rows = crateAlphas(r)
        XCTAssertEqual(rows.count, 4)
        for alpha in try XCTUnwrap(rows.last) { XCTAssertEqual(alpha, 0.35, accuracy: 0.0001) }
        XCTAssertEqual(PlazaRaceScene.openedCrateAlpha, 0.35)
        for other in rows.dropLast() { XCTAssertEqual(other, Array(repeating: 1, count: 6)) }
        XCTAssertEqual(try XCTUnwrap(r.scene.effects(nil)).shownTag, .picked(.shield))
        XCTAssertFalse(try XCTUnwrap(r.scene.effects(nil)).tag.isHidden)
        XCTAssertEqual(r.scene.hudTexts.hint, "C 밀치기 · V 던지기 · 스페이스 앞지르기 · Z 방패")
        r.run(from: ms + 16, to: ms + 1200)
        XCTAssertNil(try XCTUnwrap(r.scene.effects(nil)).shownTag, "the name shows for one second")
        XCTAssertTrue(try XCTUnwrap(r.scene.effects(nil)).tag.isHidden)
        XCTAssertEqual(r.scene.heldItem, .shield)
    }

    func testABoxDoesNothingWhileIHoldAnItem() async throws {
        let r = try teamRig()
        r.scene.drawRoll = { 0 }
        r.scene.giveItemForTesting(.sprint)
        walkOntoBox(r)
        XCTAssertEqual(r.scene.heldItem, .sprint)
        for row in crateAlphas(r) { XCTAssertEqual(row, Array(repeating: 1, count: 6), "the row stays unopened") }
        XCTAssertNil(try XCTUnwrap(r.scene.effects(nil)).shownTag)
    }

    func testTheBoxFollowsMyPlaceOnMyScreen() async throws {
        func item(_ place: String, _ make: (_ start: Int, _ box: Int) -> [PlazaRaceRival]) throws -> PlazaRaceItem? {
            let r = try teamRig(players: 4)
            r.scene.drawRoll = { 99 }
            r.scene.setRivals(make(r.scene.runner.tile.y, r.scene.course.boxRows.last!))
            walkOntoBox(r)
            return r.scene.heldItem
        }
        let first = try item("first") { start, _ in [rival("a", seat: 1, at: TilePoint(x: 8, y: start))] }
        let last = try item("last") { _, box in [rival("a", seat: 1, at: TilePoint(x: 8, y: box - 2))] }
        let upper = try item("upper") { start, box in
            [rival("a", seat: 1, at: TilePoint(x: 8, y: box - 2)), rival("b", seat: 2, at: TilePoint(x: 9, y: start))]
        }
        let lower = try item("lower") { start, box in
            [rival("a", seat: 1, at: TilePoint(x: 8, y: box - 2)), rival("b", seat: 2, at: TilePoint(x: 9, y: box - 2)),
             rival("c", seat: 3, at: TilePoint(x: 10, y: start))]
        }
        XCTAssertEqual(first, .roll)
        XCTAssertEqual(last, .swap)
        XCTAssertEqual(upper, .blackout)
        XCTAssertEqual(lower, .bomb)
    }

    func testZRaisesAShieldThatMyRunReportsAndNothingLandsOn() async throws {
        let r = try teamRig()
        var runs: [PlazaRaceRun] = []
        r.scene.onRun = { runs.append($0) }
        let me = r.scene.runner.tile, from = TilePoint(x: me.x, y: me.y - 1)
        r.scene.setRivals([rival("a", seat: 1, at: from)])
        r.scene.giveItemForTesting(.shield)
        r.frame(0)
        r.scene.stageKeyDown(key(PlazaKeyCode.z))
        XCTAssertNil(r.scene.heldItem)
        r.frame(16)
        XCTAssertEqual(runs.last?.shielded, true)
        XCTAssertEqual(try XCTUnwrap(r.scene.effects(nil)).shownTag, .shield, "방패 over me")
        r.scene.receive(signal(.tackle, at: from, target: "me", direction: .down, tiles: 2), from: "a")
        r.run(from: 32, to: 600)
        XCTAssertEqual(r.scene.runner.tile, me, "the tackle does not move me")
        XCTAssertFalse(r.scene.runner.isStunned(at: 600))
        r.run(from: 616, to: 5200)
        XCTAssertNil(runs.last?.shielded)
        XCTAssertNil(try XCTUnwrap(r.scene.effects(nil)).shownTag)
    }

    func testZSprints() async throws {
        let r = try teamRig()
        let start = r.scene.runner.tile
        r.scene.giveItemForTesting(.sprint)
        r.frame(0)
        r.scene.stageKeyDown(key(PlazaKeyCode.z))
        XCTAssertNil(r.scene.heldItem)
        r.scene.stageKeyDown(key(PlazaKeyCode.up))
        r.run(from: 16, to: 200)
        XCTAssertEqual(r.scene.runner.tile.y, start.y - 2, "the second land step has begun by 0.14 s: 0.12 s a tile, not 0.2 s")
    }

    func testZSendsRollBombAndBlackoutAndSpendsThemOrKeepsThemWithNoTarget() async throws {
        func press(_ item: PlazaRaceItem, rivalAhead: Bool) throws -> (sent: [PlazaRaceSignal], held: PlazaRaceItem?) {
            let r = try teamRig()
            let box = signals(r)
            let me = r.scene.runner.tile
            if rivalAhead { r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: 8, y: me.y - 3))]) }
            r.scene.giveItemForTesting(item)
            r.frame(0)
            r.scene.stageKeyDown(key(PlazaKeyCode.z))
            return (box.list, r.scene.heldItem)
        }
        let roll = try press(.roll, rivalAhead: false)
        XCTAssertEqual(roll.sent.map(\.action), [.roll])
        XCTAssertNil(roll.held)
        let bomb = try press(.bomb, rivalAhead: true)
        XCTAssertEqual(bomb.sent.map(\.action), [.bomb])
        XCTAssertNil(bomb.held)
        let dark = try press(.blackout, rivalAhead: true)
        XCTAssertEqual(dark.sent.map(\.action), [.blackout])
        XCTAssertEqual(dark.sent.first?.targets, ["a"])
        XCTAssertNil(dark.held)
        for item in [PlazaRaceItem.bomb, .blackout, .swap] {
            let kept = try press(item, rivalAhead: false)
            XCTAssertTrue(kept.sent.isEmpty, "\(item) with no one ahead")
            XCTAssertEqual(kept.held, item, "kept")
        }
    }

    func testZSwapHoldsMeOneSecondImmuneAndKeepsTheItem() async throws {
        let r = try teamRig()
        let box = signals(r)
        var runs: [PlazaRaceRun] = []
        r.scene.onRun = { runs.append($0) }
        let me = r.scene.runner.tile
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: me.x, y: me.y - 1))])
        r.scene.giveItemForTesting(.swap)
        r.frame(0)
        r.scene.stageKeyDown(key(PlazaKeyCode.z))
        XCTAssertEqual(box.list.map(\.action), [.swap])
        XCTAssertEqual(box.list.first?.target, "a")
        XCTAssertEqual(r.scene.heldItem, .swap)
        r.frame(16)
        XCTAssertEqual(runs.last?.protected, true, "the hold blinks")
        XCTAssertNil(runs.last?.stunned)
        for k in [PlazaKeyCode.c, PlazaKeyCode.v, PlazaKeyCode.space, PlazaKeyCode.z] { r.scene.stageKeyDown(key(k)) }
        XCTAssertEqual(box.list.count, 1, "C, V, Space and Z send nothing during the hold")
        r.scene.stageKeyDown(key(PlazaKeyCode.left))
        r.run(from: 32, to: 900)
        XCTAssertEqual(r.scene.runner.tile, me, "still during the hold")
        r.run(from: 916, to: 1300)
        XCTAssertNotEqual(r.scene.runner.tile, me, "a held key walks again at 1000")
        XCTAssertEqual(r.scene.heldItem, .swap)
    }

    func testZDoesNothingBeforeTheStartWhileStunnedOrHoldingUnderABoardOrAfterMyFinishButWorksInWater() async throws {
        // Before the start.
        let a = try teamRig()
        a.scene.giveItemForTesting(.shield)
        a.frame(-500)
        a.scene.stageKeyDown(key(PlazaKeyCode.z))
        XCTAssertEqual(a.scene.heldItem, .shield)
        // Stunned.
        let b = try teamRig()
        let me = b.scene.runner.tile, from = TilePoint(x: me.x, y: me.y - 1)
        b.scene.setRivals([rival("a", seat: 1, at: from)])
        b.frame(100)
        b.scene.receive(signal(.tackle, at: from, target: "me", direction: .down, tiles: 1), from: "a")
        b.run(from: 116, to: 300)
        XCTAssertTrue(b.scene.runner.isStunned(at: 300))
        b.scene.giveItemForTesting(.shield)
        b.scene.stageKeyDown(key(PlazaKeyCode.z))
        XCTAssertEqual(b.scene.heldItem, .shield, "while stunned")
        // Under a board.
        let c = try teamRig()
        c.scene.giveItemForTesting(.shield)
        c.frame(100)
        c.scene.setBoard(PlazaRaceBoard(head: "h", lines: ["l"], foot: nil))
        c.scene.stageKeyDown(key(PlazaKeyCode.z))
        XCTAssertEqual(c.scene.heldItem, .shield, "under a board")
        // After my finish.
        let f = try teamRig()
        f.scene.stageKeyDown(key(PlazaKeyCode.up))
        for ms in stride(from: 0, through: 40000, by: 16) {
            f.frame(ms)
            if f.scene.runner.finishedAt != nil { break }
        }
        XCTAssertNotNil(f.scene.runner.finishedAt)
        f.scene.giveItemForTesting(.shield)
        f.scene.stageKeyDown(key(PlazaKeyCode.z))
        XCTAssertEqual(f.scene.heldItem, .shield, "after the finish")
        // In water.
        let home = PlazaRace.startTile(seat: 0, of: 2, row: plain().startRow)
        let w = try teamRig(pitCourse(around: home))
        w.scene.giveItemForTesting(.shield)
        w.frame(0)
        w.scene.stageKeyDown(key(PlazaKeyCode.z))
        XCTAssertNil(w.scene.heldItem, "Z works in water")
        XCTAssertTrue(w.scene.runner.isShielded(at: 10))
    }

    func testARivalsShieldShowsOverItsHead() async throws {
        let r = try teamRig()
        let y = r.scene.runner.tile.y
        r.scene.setRivals([shieldedRival("a", seat: 1, at: TilePoint(x: 8, y: y - 3)), rival("b", seat: 2, at: TilePoint(x: 10, y: y - 3))])
        r.frame(0)
        XCTAssertEqual(try XCTUnwrap(r.scene.effects("a")).shownTag, .shield)
        XCTAssertFalse(try XCTUnwrap(r.scene.effects("a")).tag.isHidden)
        XCTAssertNil(try XCTUnwrap(r.scene.effects("b")).shownTag)
        XCTAssertTrue(try XCTUnwrap(r.scene.effects("b")).tag.isHidden)
    }

    /// The item or shield name stands over the runner's name plate, not on it (seen in the offscreen render at 600 x 372, where the name plate
    /// reaches higher than the fixed height the tag used to take).
    func testTheUrgentBombSwellsAndReducedMotionKeepsItItsSize() async throws {
        try XCTSkipIf(PlazaActor.bombTextures.isEmpty, "bundled plaza-bomb.png missing")
        func widths(reduce: Bool) throws -> (mid: CGFloat, urgentMax: CGFloat) {
            let r = try teamRig(reduceMotion: reduce)
            let me = r.scene.runner.tile
            r.frame(1000)
            r.scene.receive(drop(.bomb, at: TilePoint(x: me.x + 6, y: me.y - 4)), from: "r1")
            let sprite = r.scene.drops.bombSprites[0]
            func drawn() -> CGFloat { sprite.size.width * sprite.xScale }
            r.frame(2000)
            let mid = drawn()
            var most = mid
            for ms in stride(from: 2520, to: 2990, by: 16) {
                r.frame(ms)
                most = max(most, drawn())
            }
            return (mid, most)
        }
        let moving = try widths(reduce: false), still = try widths(reduce: true)
        XCTAssertGreaterThan(moving.urgentMax, moving.mid * 1.1, "the last half second swells")
        XCTAssertEqual(still.urgentMax, still.mid, accuracy: 0.01, "not with reduced motion")
    }

    func testMyOwnRunnerBlinksDuringTheSwapHoldAsOthersSeeIt() async throws {
        let r = try teamRig()
        let me = r.scene.runner.tile
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: me.x, y: me.y - 1))])
        r.scene.giveItemForTesting(.swap)
        r.frame(0)
        r.scene.stageKeyDown(key(PlazaKeyCode.z))
        XCTAssertTrue(r.scene.runner.isHolding(at: 16))
        var seen = Set<CGFloat>()
        for ms in stride(from: 16, to: 900, by: 16) {
            r.frame(ms)
            seen.insert(r.scene.runnerActor.concealment)
        }
        XCTAssertEqual(seen, [0, 1], "it blinks while it holds")
    }

    func testAChatBubbleLiftsTheItemTagAboveIt() async throws {
        let r = try teamRig()
        r.scene.drawRoll = { 0 }
        let y = r.scene.course.startRow
        r.scene.setRivals([shieldedRival("a", seat: 1, at: TilePoint(x: 8, y: y - 3))])
        let ms = walkOntoBox(r)
        r.frame(ms + 16)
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

    func testTheItemNameStandsAboveTheNamePlate() async throws {
        for size in [small, big] {
            let r = try teamRig(size: size)
            r.scene.drawRoll = { 0 }
            let y = r.scene.course.startRow
            r.scene.setRivals([shieldedRival("a", seat: 1, at: TilePoint(x: 8, y: y - 3))])
            let ms = walkOntoBox(r)
            r.frame(ms + 16)
            let cameraY = r.scene.camera.position.y
            func clearance(_ fx: PlazaRaceEffects, _ actor: PlazaActor) throws -> CGFloat {
                XCTAssertFalse(fx.tag.isHidden)
                return fx.tag.position.y - fx.tag.size.height / 2 - (actor.namePlateTop + cameraY)
            }
            let mine = try clearance(try XCTUnwrap(r.scene.effects(nil)), r.scene.runnerActor)
            let rival = try clearance(try XCTUnwrap(r.scene.effects("a")), try XCTUnwrap(r.scene.rivalActor("a")))
            XCTAssertGreaterThanOrEqual(mine, 0, "my name tag is on my name plate at \(size)")
            XCTAssertGreaterThanOrEqual(rival, 0, "the shield tag is on the rival's name plate at \(size)")
        }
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
        for alphas in crateAlphas(r) { XCTAssertEqual(alphas, Array(repeating: 1, count: 6)) }
        r.scene.giveItemForTesting(.shield)
        r.scene.stageKeyDown(key(PlazaKeyCode.z))
        XCTAssertEqual(r.scene.heldItem, .shield, "Z does nothing alone")
        XCTAssertFalse(r.scene.runner.isShielded(at: ms))
    }

    func testTheLongestItemHintFitsTheSmallestWindow() async throws {
        for size in [small, big] {
            for backing in [CGFloat(1), 2] {
                let r = try teamRig(players: 8, size: size)
                r.scene.backingOverride = backing
                r.scene.setRivals((1..<8).map { i in
                    rival("member-name\(i)", seat: i, at: PlazaRace.startTile(seat: i, of: 8, row: r.scene.course.startRow))
                })
                r.scene.giveItemForTesting(.roll)
                r.frame(100)
                let where_ = "\(size) @\(backing)x"
                XCTAssertEqual(r.scene.hudTexts.hint, L(.ko).plazaRaceItemHint(L(.ko).plazaRaceItemName(.roll)), where_)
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
        for item in PlazaRaceItem.allCases {
            r.scene.giveItemForTesting(item)
            r.scene.stageKeyDown(key(PlazaKeyCode.z))
            r.frame(r.scene.raceMilliseconds + 16)
            XCTAssertEqual(nodeCount(r.scene.root), before, "Z with \(item)")
        }
    }

    // MARK: blackout and swap answers

    private func blackout(naming ids: [String], round: Int = 1, game: String = "g") -> PlazaRaceSignal {
        PlazaRaceSignal(game: game, round: round, action: .blackout, target: nil, direction: nil, tiles: nil, tile: TilePoint(x: 5, y: 5), targets: ids)
    }

    private func swapSignal(from tile: TilePoint, target: String, round: Int = 1, game: String = "g") -> PlazaRaceSignal {
        PlazaRaceSignal(game: game, round: round, action: .swap, target: target, direction: nil, tiles: nil, tile: tile)
    }

    private func swapReply(from tile: TilePoint, target: String, round: Int = 1, game: String = "g") -> PlazaRaceSignal {
        PlazaRaceSignal(game: game, round: round, action: .swapReply, target: target, direction: nil, tiles: nil, tile: tile)
    }

    /// The 7×7-tile square around my tile's middle, camera space.
    private func clearSquare(_ r: Rig) -> CGRect {
        let s = r.scene.side, foot = r.scene.runner.foot
        let x = (CGFloat(PlazaRaceArt.margin) + foot.x) * s - r.scene.camera.position.x
        let y = CGFloat(r.scene.course.rows) * s - (foot.y - 0.375) * s - r.scene.camera.position.y
        return CGRect(x: x - 3.5 * s, y: y - 3.5 * s, width: 7 * s, height: 7 * s)
    }

    private func area(_ r: CGRect) -> CGFloat { r.isNull ? 0 : r.width * r.height }

    func testAReceivedBlackoutCoversAllButThreeTilesAroundMeForThreeSeconds() async throws {
        let r = try teamRig()
        r.frame(1000)
        XCTAssertFalse(r.scene.isDark)
        XCTAssertTrue(r.scene.darknessFrames.isEmpty)
        r.scene.receive(blackout(naming: ["me", "x"]), from: "a")
        r.frame(1016)
        XCTAssertTrue(r.scene.isDark)
        let view = r.scene.viewRect, square = clearSquare(r), frames = r.scene.darknessFrames
        XCTAssertFalse(frames.isEmpty)
        for f in frames {
            XCTAssertTrue(PlazaTestGeometry.inside(f, view))
            XCTAssertEqual(area(f.intersection(square)), 0, accuracy: 0.5, "the clear square stays clear")
        }
        for (i, a) in frames.enumerated() { for b in frames[(i + 1)...] { XCTAssertEqual(area(a.intersection(b)), 0, accuracy: 0.5) } }
        XCTAssertEqual(frames.reduce(0) { $0 + area($1) }, area(view) - area(view.intersection(square)), accuracy: 1)
        XCTAssertLessThan(area(view.intersection(square)), 49 * r.scene.side * r.scene.side, "the square is cut by the view's bottom")
        r.frame(3999)
        XCTAssertTrue(r.scene.isDark)
        r.frame(4000)
        XCTAssertFalse(r.scene.isDark)
        XCTAssertTrue(r.scene.darknessFrames.isEmpty, "no fade: gone at once")
    }

    func testABlackoutCoversRivalsNamesButNotTheHUD() async throws {
        let r = try teamRig()
        let me = r.scene.runner.tile
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: 8, y: me.y - 3))])
        r.frame(1000)
        r.scene.receive(blackout(naming: ["me"]), from: "a")
        r.frame(1016)
        let cover = try XCTUnwrap(r.scene.darkness.first { !$0.isHidden })
        let plates = try XCTUnwrap(r.scene.rivalActor("a")).cameraNodes.map(\.zPosition) + r.scene.runnerActor.cameraNodes.map(\.zPosition)
        XCTAssertGreaterThan(cover.zPosition, try XCTUnwrap(plates.max()), "over the names and bubbles")
        XCTAssertLessThan(cover.zPosition, min(PlazaRaceScene.barsZ, PlazaRaceHUD.coverZ), "under the bars and the HUD")
        XCTAssertEqual(r.scene.darkness.count, 4)
        for sprite in r.scene.darkness { XCTAssertEqual(sprite.alpha, 0.9, accuracy: 0.0001) }
        XCTAssertFalse(r.scene.hudPillFrames.isEmpty)
    }

    func testABlackoutSkipsAShieldedProtectedHoldingOrUnnamedRunner() async throws {
        // Unnamed: a list naming others is not a claim on me.
        let u = try teamRig()
        u.frame(1000)
        u.scene.receive(blackout(naming: ["x", "y"]), from: "a")
        u.frame(1016)
        XCTAssertFalse(u.scene.isDark, "unnamed")
        // Shielded.
        let s = try teamRig()
        s.scene.giveItemForTesting(.shield)
        s.frame(500)
        s.scene.stageKeyDown(key(PlazaKeyCode.z))
        s.frame(1000)
        s.scene.receive(blackout(naming: ["me"]), from: "a")
        s.frame(1016)
        XCTAssertFalse(s.scene.isDark, "shielded")
        // Protected (by a swap's answer).
        let p = try teamRig()
        p.frame(500)
        p.scene.receive(swapSignal(from: TilePoint(x: 3, y: p.scene.runner.tile.y - 4), target: "me"), from: "a")
        p.frame(1000)
        p.scene.receive(blackout(naming: ["me"]), from: "b")
        p.frame(1016)
        XCTAssertFalse(p.scene.isDark, "protected")
        // Holding.
        let h = try teamRig()
        h.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: 8, y: h.scene.runner.tile.y - 3))])
        h.scene.giveItemForTesting(.swap)
        h.frame(500)
        h.scene.stageKeyDown(key(PlazaKeyCode.z))
        h.frame(1000)
        h.scene.receive(blackout(naming: ["me"]), from: "b")
        h.frame(1016)
        XCTAssertFalse(h.scene.isDark, "holding")
        // Another round's blackout.
        let o = try teamRig()
        o.frame(1000)
        o.scene.receive(blackout(naming: ["me"], round: 2), from: "a")
        o.scene.receive(blackout(naming: ["me"], game: "x"), from: "a")
        o.frame(1016)
        XCTAssertFalse(o.scene.isDark, "another round or game")
    }

    func testMyFinishEndsTheBlackout() async throws {
        let r = try teamRig()
        r.scene.stageKeyDown(key(PlazaKeyCode.up))
        var ms = 0, sent = false, wasDark = false
        while ms < 40000 {
            r.frame(ms)
            if !sent && r.scene.runner.tile.y <= PlazaRace.finishLine + 2 {
                sent = true
                r.scene.receive(blackout(naming: ["me"]), from: "a")
            }
            if sent { wasDark = wasDark || r.scene.isDark }
            if r.scene.runner.finishedAt != nil { break }
            ms += 16
        }
        let finished = try XCTUnwrap(r.scene.runner.finishedAt)
        XCTAssertTrue(wasDark, "dark before the finish")
        r.frame(ms + 16)
        XCTAssertLessThan(ms + 16, finished + 3000)
        XCTAssertFalse(r.scene.isDark, "my finish ends it with time left")
        XCTAssertTrue(r.scene.darknessFrames.isEmpty)
    }

    func testASwapAimedAtMeIsAnsweredAndMovesMe() async throws {
        let r = try teamRig()
        let box = signals(r)
        var runs: [PlazaRaceRun] = []
        r.scene.onRun = { runs.append($0) }
        let old = r.scene.runner.tile, there = TilePoint(x: 3, y: old.y - 4)
        r.frame(100)
        r.scene.receive(swapSignal(from: there, target: "me"), from: "a")
        XCTAssertEqual(box.list.map(\.action), [.swapReply])
        XCTAssertEqual(box.list.first?.target, "a")
        XCTAssertEqual(box.list.first?.tile, old)
        XCTAssertEqual(r.scene.runner.tile, there)
        r.frame(116)
        XCTAssertEqual(runs.last?.protected, true)
        XCTAssertEqual(runs.last?.tile, there)
        // Aimed at someone else: no answer.
        r.scene.receive(swapSignal(from: old, target: "x"), from: "b")
        XCTAssertEqual(box.list.count, 1)
    }

    func testASwapIsNotAnsweredWhileIAmShieldedProtectedHoldingFinishedOrHidden() async throws {
        func check(_ name: String, _ r: Rig, at ms: Int) {
            let box = signals(r)
            let tile = r.scene.runner.tile
            r.scene.receive(swapSignal(from: TilePoint(x: 3, y: tile.y - 2), target: "me"), from: "a")
            XCTAssertTrue(box.list.isEmpty, name)
            XCTAssertEqual(r.scene.runner.tile, tile, name)
        }
        let s = try teamRig()
        s.scene.giveItemForTesting(.shield)
        s.frame(500)
        s.scene.stageKeyDown(key(PlazaKeyCode.z))
        s.frame(600)
        check("shielded", s, at: 600)
        let p = try teamRig()
        p.frame(500)
        p.scene.receive(swapSignal(from: TilePoint(x: 3, y: p.scene.runner.tile.y - 4), target: "me"), from: "a")
        p.frame(600)
        check("protected", p, at: 600)
        let h = try teamRig()
        h.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: 8, y: h.scene.runner.tile.y - 3))])
        h.scene.giveItemForTesting(.swap)
        h.frame(500)
        h.scene.stageKeyDown(key(PlazaKeyCode.z))
        h.frame(600)
        check("holding", h, at: 600)
        let f = try teamRig()
        f.scene.stageKeyDown(key(PlazaKeyCode.up))
        for ms in stride(from: 0, through: 40000, by: 16) {
            f.frame(ms)
            if f.scene.runner.finishedAt != nil { break }
        }
        XCTAssertNotNil(f.scene.runner.finishedAt)
        check("finished", f, at: 0)
        let x = try teamRig()
        x.frame(500)
        x.scene.setShown(false)
        check("hidden", x, at: 500)
        let b = try teamRig()
        b.frame(-500)
        check("before the start", b, at: -500)
    }

    /// Two scenes, `a` (seat 0) and `b` (seat 1), each the other's rival, `b` two rows ahead, wired to hear each other.
    private func pair() throws -> (a: Rig, b: Rig, aOut: Box, bOut: Box) {
        let a = try teamRig(seat: 0, me: "a"), b = try teamRig(seat: 1, me: "b")
        let aOut = Box(), bOut = Box()
        a.scene.onSignal = { aOut.list.append($0); b.scene.receive($0, from: "a") }
        b.scene.onSignal = { bOut.list.append($0); a.scene.receive($0, from: "b") }
        b.scene.stageKeyDown(key(PlazaKeyCode.up))
        var ms = 0
        while b.scene.runner.tile.y > b.scene.course.startRow - 2 {
            a.frame(ms); b.frame(ms)
            ms += 16
        }
        b.scene.stageKeyUp(keyCode: PlazaKeyCode.up)
        for _ in 0..<20 { a.frame(ms); b.frame(ms); ms += 16 }
        a.scene.setRivals([rival("b", seat: 1, at: b.scene.runner.tile)])
        b.scene.setRivals([rival("a", seat: 0, at: a.scene.runner.tile)])
        a.frame(ms); b.frame(ms)
        return (a, b, aOut, bOut)
    }

    func testTwoScenesTradeTilesThroughTheHandshake() async throws {
        let (a, b, aOut, bOut) = try pair()
        let ta = a.scene.runner.tile, tb = b.scene.runner.tile
        XCTAssertNotEqual(ta, tb)
        a.scene.giveItemForTesting(.swap)
        let ms = a.scene.raceMilliseconds + 16
        a.frame(ms); b.frame(ms)
        a.scene.stageKeyDown(key(PlazaKeyCode.z))
        XCTAssertEqual(aOut.list.map(\.action), [.swap])
        XCTAssertEqual(bOut.list.map(\.action), [.swapReply])
        XCTAssertEqual(a.scene.runner.tile, tb)
        XCTAssertEqual(b.scene.runner.tile, ta)
        XCTAssertNil(a.scene.heldItem, "A's swap is spent")
        XCTAssertTrue(b.scene.runner.isProtected(at: ms), "B is protected")
        XCTAssertFalse(a.scene.runner.isProtected(at: ms), "the user gets no protection")
        XCTAssertFalse(a.scene.runner.isHolding(at: ms), "the answer ends the hold")
    }

    func testALateAnswerIsTakenEvenWhileMyWindowIsHidden() async throws {
        let r = try teamRig()
        let me = r.scene.runner.tile, there = TilePoint(x: 3, y: me.y - 4)
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: 8, y: me.y - 3))])
        r.scene.giveItemForTesting(.swap)
        r.frame(0)
        r.scene.stageKeyDown(key(PlazaKeyCode.z))
        r.frame(100)
        r.scene.setShown(false)
        r.frame(1200)
        // Everything else is dropped while hidden (R18), but the answer to my own request is taken.
        let box = signals(r)
        r.scene.receive(swapSignal(from: TilePoint(x: 4, y: me.y - 2), target: "me"), from: "b")
        XCTAssertTrue(box.list.isEmpty)
        XCTAssertEqual(r.scene.runner.tile, me)
        r.scene.receive(swapReply(from: there, target: "me"), from: "a")
        XCTAssertEqual(r.scene.runner.tile, there)
        XCTAssertNil(r.scene.heldItem)
        // Once only.
        r.scene.receive(swapReply(from: TilePoint(x: 6, y: me.y - 6), target: "me"), from: "a")
        XCTAssertEqual(r.scene.runner.tile, there)
    }

    func testAnAnswerFromAnotherRoundOrNotAskedOrNotForMeIsIgnored() async throws {
        let r = try teamRig()
        let me = r.scene.runner.tile, there = TilePoint(x: 3, y: me.y - 4)
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: 8, y: me.y - 3))])
        r.scene.giveItemForTesting(.swap)
        r.frame(0)
        r.scene.stageKeyDown(key(PlazaKeyCode.z))
        r.frame(100)
        r.scene.receive(swapReply(from: there, target: "me", round: 2), from: "a")
        r.scene.receive(swapReply(from: there, target: "me", game: "x"), from: "a")
        r.scene.receive(swapReply(from: there, target: "other"), from: "a")
        r.scene.receive(swapReply(from: there, target: "me"), from: "stranger")
        XCTAssertEqual(r.scene.runner.tile, me)
        XCTAssertEqual(r.scene.heldItem, .swap)
        r.scene.receive(swapReply(from: there, target: "me"), from: "a")
        XCTAssertEqual(r.scene.runner.tile, there, "the real one is taken")
    }

    func testAnAnswerAfterMyFinishIsIgnored() async throws {
        let r = try teamRig()
        r.scene.setRivals([rival("a", seat: 1, at: TilePoint(x: 8, y: r.scene.runner.tile.y - 3))])
        r.scene.giveItemForTesting(.swap)
        r.frame(0)
        r.scene.stageKeyDown(key(PlazaKeyCode.z))
        r.scene.stageKeyDown(key(PlazaKeyCode.up))
        for ms in stride(from: 16, through: 40000, by: 16) {
            r.frame(ms)
            if r.scene.runner.finishedAt != nil { break }
        }
        XCTAssertNotNil(r.scene.runner.finishedAt)
        let end = r.scene.runner.tile
        r.scene.receive(swapReply(from: TilePoint(x: 3, y: 20), target: "me"), from: "a")
        XCTAssertEqual(r.scene.runner.tile, end)
        XCTAssertEqual(r.scene.heldItem, .swap, "not spent")
    }

    func testTwoScenesSwappingAtOnceBothStayAndKeepTheirItems() async throws {
        let (a, b, aOut, bOut) = try pair()
        let ta = a.scene.runner.tile, tb = b.scene.runner.tile
        // B is ahead of A, so give B a rival ahead too: a stand-in far ahead of both is not B's target; B aims at A only if A is ahead.
        // Both aim at the other through their told tiles, so tell each the other ahead.
        a.scene.setRivals([rival("b", seat: 1, at: tb)])
        b.scene.setRivals([rival("a", seat: 0, at: TilePoint(x: ta.x, y: tb.y - 1))])
        a.scene.giveItemForTesting(.swap)
        b.scene.giveItemForTesting(.swap)
        let ms = a.scene.raceMilliseconds + 16
        a.frame(ms); b.frame(ms)
        // Both swaps are in flight at once: each is delivered only after both users pressed Z.
        var toB: [PlazaRaceSignal] = [], toA: [PlazaRaceSignal] = []
        a.scene.onSignal = { aOut.list.append($0); toB.append($0) }
        b.scene.onSignal = { bOut.list.append($0); toA.append($0) }
        a.scene.stageKeyDown(key(PlazaKeyCode.z))
        b.scene.stageKeyDown(key(PlazaKeyCode.z))
        for signal in toB { b.scene.receive(signal, from: "a") }
        for signal in toA { a.scene.receive(signal, from: "b") }
        XCTAssertEqual(aOut.list.map(\.action), [.swap])
        XCTAssertEqual(bOut.list.map(\.action), [.swap], "neither answers: each is holding")
        XCTAssertEqual(a.scene.runner.tile, ta)
        XCTAssertEqual(b.scene.runner.tile, tb)
        let later = ms + 1100
        a.frame(later); b.frame(later)
        XCTAssertEqual(a.scene.runner.tile, ta)
        XCTAssertEqual(b.scene.runner.tile, tb)
        XCTAssertEqual(a.scene.heldItem, .swap)
        XCTAssertEqual(b.scene.heldItem, .swap)
        XCTAssertFalse(a.scene.runner.isHolding(at: later))
        XCTAssertFalse(b.scene.runner.isHolding(at: later))
    }

    func testTheCoverAndAnswersMakeNoNodes() async throws {
        let r = try teamRig()
        r.frame(500)
        let before = nodeCount(r.scene.root) + nodeCount(r.scene.camera)
        r.scene.receive(blackout(naming: ["me"]), from: "a")
        r.frame(600)
        XCTAssertTrue(r.scene.isDark)
        r.scene.receive(swapSignal(from: TilePoint(x: 3, y: r.scene.runner.tile.y - 4), target: "me"), from: "a")
        r.scene.receive(swapReply(from: TilePoint(x: 3, y: 2), target: "me"), from: "a")
        r.frame(700)
        XCTAssertEqual(nodeCount(r.scene.root) + nodeCount(r.scene.camera), before)
    }

    // MARK: rolled logs and bombs

    private func drop(_ action: PlazaRaceSignal.Action, at tile: TilePoint, round: Int = 1, game: String = "g") -> PlazaRaceSignal {
        PlazaRaceSignal(game: game, round: round, action: action, target: nil, direction: nil, tiles: nil, tile: tile)
    }

    private func shown(_ sprites: [PlazaSprite]) -> [PlazaSprite] { sprites.filter { !$0.isHidden } }

    func testMyRollRollsDownBehindMeAndNeverHitsMe() async throws {
        let r = try teamRig()
        let box = signals(r)
        let me = r.scene.runner.tile
        r.scene.giveItemForTesting(.roll)
        r.frame(0)
        r.scene.stageKeyDown(key(PlazaKeyCode.z))
        XCTAssertEqual(box.list.map(\.action), [.roll])
        r.frame(100)
        let first = try XCTUnwrap(shown(r.scene.drops.logSprites).first)
        let y100 = first.position.y
        r.frame(300)
        XCTAssertEqual(shown(r.scene.drops.logSprites).count, 1)
        XCTAssertLessThan(first.position.y, y100, "it rolls down the course")
        XCTAssertTrue(r.scene.drops.dodged.rolls.isEmpty, "my own roll is never passed to my runner")
        // I walk down into the roll: it is mine, so it never knocks me.
        r.scene.stageKeyDown(key(PlazaKeyCode.down))
        r.run(from: 316, to: 1500)
        XCTAssertGreaterThan(r.scene.runner.tile.y, me.y)
        XCTAssertFalse(r.scene.runner.isStunned(at: 1500))
        XCTAssertFalse(r.scene.runner.isProtected(at: 1500))
    }

    func testAReceivedRollKnocksMeWhenItReachesMeOnMyClock() async throws {
        let r = try teamRig()
        let me = r.scene.runner.tile
        r.frame(1000)
        r.scene.receive(drop(.roll, at: TilePoint(x: me.x, y: me.y - 4)), from: "r1")
        XCTAssertEqual(r.scene.drops.dodged.rolls.first?.start, 1000, "it starts on my clock at receipt")
        r.run(from: 1016, to: 1400)
        XCTAssertFalse(r.scene.runner.isStunned(at: 1400))
        XCTAssertEqual(r.scene.runner.tile, me)
        r.run(from: 1416, to: 1900)
        XCTAssertTrue(r.scene.runner.isStunned(at: 1900))
        XCTAssertEqual(r.scene.runner.tile.y, me.y + 3, "knocked three down")
        XCTAssertFalse(r.scene.stars.root.isHidden)
    }

    func testAReceivedRollBesideMeMissesMe() async throws {
        let r = try teamRig()
        let me = r.scene.runner.tile
        r.frame(1000)
        r.scene.receive(drop(.roll, at: TilePoint(x: me.x + 5, y: me.y - 4)), from: "r1")
        r.run(from: 1016, to: 2500)
        XCTAssertFalse(r.scene.runner.isStunned(at: 2000))
        XCTAssertEqual(r.scene.runner.tile, me)
        XCTAssertEqual(shown(r.scene.drops.logSprites).count, 1, "it is drawn all the same")
    }

    func testMyBombLiesOnTheLeadersTileAndNeverStopsMe() async throws {
        let r = try teamRig()
        let box = signals(r)
        let me = r.scene.runner.tile
        let leader = TilePoint(x: me.x, y: me.y - 3)
        r.scene.setRivals([rival("a", seat: 1, at: leader)])
        r.scene.giveItemForTesting(.bomb)
        r.frame(0)
        r.scene.stageKeyDown(key(PlazaKeyCode.z))
        XCTAssertEqual(box.list.first?.tile, leader)
        XCTAssertEqual(r.scene.drops.dodged.bombs, [])
        r.frame(16)
        XCTAssertEqual(shown(r.scene.drops.bombSprites).count, 1)
        // I walk up beside it and stay there through the explosion.
        r.scene.stageKeyDown(key(PlazaKeyCode.up))
        r.run(from: 32, to: 2600)
        XCTAssertLessThanOrEqual(abs(r.scene.runner.tile.y - leader.y), 2, "inside the reach")
        XCTAssertFalse(r.scene.runner.isStunned(at: 2100))
        XCTAssertFalse(r.scene.runner.isProtected(at: 2100))
    }

    func testAReceivedBombStopsMeOnlyWithinTwoTilesWhenItExplodes() async throws {
        let r = try teamRig()
        let me = r.scene.runner.tile
        r.frame(1000)
        r.scene.receive(drop(.bomb, at: me), from: "r1")
        XCTAssertEqual(r.scene.drops.dodged.bombs, [PlazaRaceHazards.Bomb(start: 1000, tile: me)])
        r.run(from: 1016, to: 2992)
        XCTAssertFalse(r.scene.runner.isStunned(at: 2992), "nothing before the explosion")
        r.frame(3008)
        XCTAssertTrue(r.scene.runner.isStunned(at: 3008))
        XCTAssertTrue(r.scene.runner.isStunned(at: 4400))
        XCTAssertFalse(r.scene.runner.isStunned(at: 4600), "stunned for 1.5 s")
        XCTAssertEqual(r.scene.runner.tile, me, "the bomb does not knock")

        let far = try teamRig()
        far.frame(1000)
        far.scene.receive(drop(.bomb, at: me), from: "r1")
        far.scene.stageKeyDown(key(PlazaKeyCode.up))
        far.run(from: 1016, to: 3200)
        XCTAssertGreaterThanOrEqual(me.y - far.scene.runner.tile.y, 3)
        XCTAssertFalse(far.scene.runner.isStunned(at: 3100), "walked three tiles away")
    }

    func testAShieldedOrProtectedRunnerIsSparedByRollsAndBombs() async throws {
        let shielded = try teamRig()
        let me = shielded.scene.runner.tile
        shielded.scene.giveItemForTesting(.shield)
        shielded.frame(0)
        shielded.scene.stageKeyDown(key(PlazaKeyCode.z))
        XCTAssertTrue(shielded.scene.runner.isShielded(at: 0))
        shielded.frame(1000)
        shielded.scene.receive(drop(.roll, at: TilePoint(x: me.x, y: me.y - 4)), from: "r1")
        shielded.scene.receive(drop(.bomb, at: me), from: "r2")
        shielded.run(from: 1016, to: 3400)
        XCTAssertFalse(shielded.scene.runner.isStunned(at: 1600))
        XCTAssertFalse(shielded.scene.runner.isStunned(at: 3100))
        XCTAssertEqual(shielded.scene.runner.tile, me)

        // Protected after a knock: the bomb that explodes inside the protection finds me immune.
        let hit = try teamRig()
        hit.frame(1000)
        hit.scene.receive(drop(.roll, at: TilePoint(x: me.x, y: me.y - 4)), from: "r1")
        hit.scene.receive(drop(.bomb, at: TilePoint(x: me.x, y: me.y + 3)), from: "r2")
        hit.run(from: 1016, to: 1900)
        XCTAssertTrue(hit.scene.runner.isStunned(at: 1900), "the roll knocked me")
        hit.run(from: 1916, to: 3400)
        XCTAssertTrue(hit.scene.runner.isProtected(at: 3000))
        XCTAssertFalse(hit.scene.runner.isStunned(at: 3100), "the bomb at 3000 ms found me protected")
    }

    func testTheBombFlickersThenSaysBoomAndReducedMotionKeepsItStill() async throws {
        let frames = PlazaActor.bombTextures
        try XCTSkipIf(frames.isEmpty, "bundled plaza-bomb.png missing")
        func bombRig(reduce: Bool) throws -> Rig {
            let r = try teamRig(reduceMotion: reduce)
            let me = r.scene.runner.tile
            r.frame(1000)
            r.scene.receive(drop(.bomb, at: TilePoint(x: me.x + 6, y: me.y - 4)), from: "r1")
            return r
        }
        let r = try bombRig(reduce: false)
        let sprite = r.scene.drops.bombSprites[0]
        var textures: [ObjectIdentifier] = [], blends: [CGFloat] = []
        for ms in stride(from: 1016, to: 2900, by: 40) {
            r.frame(ms)
            XCTAssertFalse(sprite.isHidden)
            textures.append(ObjectIdentifier(try XCTUnwrap(sprite.texture)))
            blends.append(sprite.colorBlendFactor)
        }
        XCTAssertGreaterThan(Set(textures).count, 1, "the fuse spark flickers")
        XCTAssertGreaterThan(blends.max() ?? 0, 0, "it pulses red at the end")
        r.frame(3016)
        XCTAssertFalse(sprite.isHidden)
        XCTAssertFalse(frames.contains { $0 === sprite.texture }, "\"펑!\" at the explosion")
        r.frame(3396)
        XCTAssertFalse(sprite.isHidden)
        r.frame(3416)
        XCTAssertTrue(sprite.isHidden, "hidden 0.4 s later")

        let still = try bombRig(reduce: true)
        let s2 = still.scene.drops.bombSprites[0]
        var seen = Set<ObjectIdentifier>()
        for ms in stride(from: 1016, to: 2900, by: 40) {
            still.frame(ms)
            seen.insert(ObjectIdentifier(try XCTUnwrap(s2.texture)))
            XCTAssertEqual(s2.colorBlendFactor, 0, "no pulse with reduced motion")
        }
        XCTAssertEqual(seen.count, 1)
        XCTAssertTrue(frames.first === s2.texture)
    }

    func testDropsMakeNoNodesAndKeepTheNewestSixteen() async throws {
        let r = try teamRig()
        let me = r.scene.runner.tile
        r.frame(1000)
        let before = nodeCount(r.scene.root)
        for i in 0..<300 {
            r.frame(1000 + i)
            r.scene.receive(drop(i % 2 == 0 ? .roll : .bomb, at: TilePoint(x: 2 + i % 10, y: me.y - 3)), from: "r1")
        }
        r.frame(1400)
        XCTAssertEqual(nodeCount(r.scene.root), before)
        let r2 = try teamRig()
        r2.frame(1000)
        for i in 0..<17 {
            r2.frame(1000 + i)
            r2.scene.receive(drop(.roll, at: TilePoint(x: 5, y: me.y - 8)), from: "r1")
        }
        let rolls = r2.scene.drops.dodged.rolls
        XCTAssertEqual(rolls.count, 16)
        XCTAssertEqual(rolls.map(\.start), Array(1001...1016), "the oldest went")
        r2.frame(1017)
        XCTAssertEqual(shown(r2.scene.drops.logSprites).count, 16)
        XCTAssertEqual(r2.scene.drops.logSprites.count, 16)
        XCTAssertEqual(r2.scene.drops.bombSprites.count, 16)
    }

    func testTheHonestMostDropsAllLand() async throws {
        let r = try teamRig(players: 8)
        let me = r.scene.runner.tile
        r.scene.setRivals([rival("lead", seat: 1, at: TilePoint(x: 12, y: me.y - 6))])   // someone ahead to aim the bomb at
        r.frame(1000)
        for i in 1...7 {
            let tile = i == 1 ? TilePoint(x: me.x, y: me.y - 4) : TilePoint(x: min(i * 2, 13), y: me.y - 4)
            r.scene.receive(drop(.roll, at: tile), from: "r\(i)")
            r.scene.receive(drop(.bomb, at: tile), from: "r\(i)")
        }
        r.scene.giveItemForTesting(.roll)
        r.scene.stageKeyDown(key(PlazaKeyCode.z))
        r.scene.giveItemForTesting(.bomb)
        r.frame(1020)
        r.scene.stageKeyDown(key(PlazaKeyCode.z))
        r.frame(1040)
        XCTAssertEqual(shown(r.scene.drops.logSprites).count, 8)
        XCTAssertEqual(shown(r.scene.drops.bombSprites).count, 8)
        XCTAssertEqual(r.scene.drops.dodged.rolls.count, 7)
        XCTAssertEqual(r.scene.drops.dodged.bombs.count, 7)
        r.run(from: 1056, to: 1900)
        XCTAssertTrue(r.scene.runner.isStunned(at: 1900), "the roll down my column landed")
    }

    func testAHiddenSceneIgnoresReceivedRollsAndBombs() async throws {
        let hidden = try teamRig()
        let me = hidden.scene.runner.tile
        hidden.frame(1000)
        hidden.scene.setShown(false)
        hidden.scene.receive(drop(.roll, at: TilePoint(x: me.x, y: me.y - 4)), from: "r1")
        hidden.scene.receive(drop(.bomb, at: me), from: "r1")
        XCTAssertEqual(hidden.scene.drops.dodged, PlazaRaceHazards.Drops())

        // Those already on the course stay and are judged from the reshow.
        let r = try teamRig()
        r.frame(1000)
        r.scene.receive(drop(.roll, at: TilePoint(x: me.x, y: me.y - 4)), from: "r1")
        r.frame(1100)
        r.scene.setShown(false)
        r.frame(1300)
        XCTAssertEqual(r.scene.drops.dodged.rolls.count, 1)
        r.scene.setShown(true)
        r.run(from: 1316, to: 1900)
        XCTAssertTrue(r.scene.runner.isStunned(at: 1900))
    }

    func testDropsOfAnotherGameOrRoundDoNothing() async throws {
        let r = try teamRig()
        let me = r.scene.runner.tile
        r.frame(1000)
        r.scene.receive(drop(.roll, at: me, game: "other"), from: "r1")
        r.scene.receive(drop(.bomb, at: me, round: 2), from: "r1")
        XCTAssertEqual(r.scene.drops.dodged, PlazaRaceHazards.Drops())
    }
}
