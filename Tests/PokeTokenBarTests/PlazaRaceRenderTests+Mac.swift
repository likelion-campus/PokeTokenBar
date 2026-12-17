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

    // MARK: the screenshot (TEAM.md)

    /// The picture the `TEAM.md` shows: a four-runner race in the middle of the course (960x640 at one pixel a point, sample names), drawn offscreen by
    /// `SKRenderer` with no window. Written to `PTB_PLAZA_SHOT_OUT/screenshot-plaza-obstacle-race-space-jump.png` and only then; `PTB_PLAZA_RENDER_SPRITES` gives real sprites.
    @MainActor func testWriteRaceScreenshot() async throws {
        guard let dir = ProcessInfo.processInfo.environment["PTB_PLAZA_SHOT_OUT"] else { throw XCTSkip("PTB_PLAZA_SHOT_OUT not set") }
        let sheet = try XCTUnwrap(PlatformPlaza.tileSheet(), "bundled plaza-tiles.png missing")
        let art = try XCTUnwrap(PlazaRaceArt(sheet: sheet, iceGloss: PlazaResources.iceGlossSheet(in: PlazaResources.resourceBundle()).map { PlazaIceArt.gloss(fromSheet: PlazaImage(cgImage: $0)) }))
        let renderer = try XCTUnwrap(PlazaOffscreenRenderer(), "no Metal device")
        let size = CGSize(width: 960, height: 640)
        let names = ["하늘", "지아", "민수", "도윤"], species = [25, 6, 4, 39]
        let real = species.map { PlazaRenderScenes.realFrames($0) }
        let usingReal = real.allSatisfy { $0 != nil }
        print("race screenshot: \(usingReal ? "real sprites from PTB_PLAZA_RENDER_SPRITES" : "fixture sprite blocks (PlazaRenderScenes.frames)")")
        let looks: [PlazaRenderLook] = [.me, .ash, .brock, .misty]
        let frames = (0..<4).map { (usingReal ? real[$0] : nil) ?? PlazaRenderScenes.frames(looks[$0]) }
        let colors = [0xFFFFFF, 0xFFAA00, 0x66CCFF, 0xFF7799].map { PlazaColor(hex: $0) }
        let g = "shot"

        /// One seed's picture after holding up for `seconds`: nil unless it shows at least two kinds of obstacle.
        func attempt(seed: UInt64, seconds: Int) -> (scene: PlazaRaceScene, stage: SpriteKitStage, kinds: Int)? {
            var now: TimeInterval = PlazaOffscreenRenderer.clockBase
            let course = PlazaRaceCourse.make(seed: seed, round: 3)
            let stage = SpriteKitStage(size: size)
            let scene = PlazaRaceScene(course: course, art: art, stage: stage, nickname: names[0], color: colors[0], uptime: { now }, reduceMotion: true,
                                       mode: .team(game: g, round: 3, seat: 0, players: 4, stage: 2), me: "me")
            scene.backingOverride = 1
            scene.currentModifiers = { [] }
            scene.setCharacter(frames[0])
            scene.takeStage()
            scene.stageKeyDown(PlazaKeyEvent(keyCode: PlazaKeyCode.up, characters: nil, isRepeat: false, modifiers: []))
            let zero = now
            var ms = -PlazaRace.countdown
            while ms <= seconds * 1000 { now = zero + Double(ms + PlazaRace.countdown) / 1000; scene.stageUpdate(now); ms += 16 }
            let top = Int(scene.cameraTopRow)
            let shown = course.sections.filter { $0.rows.lowerBound < top + PlazaRace.viewRows && $0.rows.upperBound > top }
            let kinds = Set(shown.flatMap(\.obstacles)).count
            return kinds >= 2 ? (scene, stage, kinds) : nil
        }
        var found: (scene: PlazaRaceScene, stage: SpriteKitStage, kinds: Int, seed: UInt64)?
        search: for seed in UInt64(1)...200 { for seconds in [6, 9, 12, 15] where found == nil {
            if let a = attempt(seed: seed, seconds: seconds) { found = (a.scene, a.stage, a.kinds, seed); break search }
        } }
        let shot = try XCTUnwrap(found, "no seed shows two obstacle kinds")
        let scene = shot.scene, me = scene.runner.tile
        print("race screenshot: seed \(shot.seed), \(shot.kinds) obstacle kinds, me at \(me)")
        // Three rivals on told tiles around me, one stunned, a time bomb in my hand and a rival's "name -> item!" banner showing.
        let spots = [TilePoint(x: me.x + 4, y: me.y + 1), TilePoint(x: me.x + 6, y: me.y - 1), TilePoint(x: me.x + 9, y: me.y - 1)]
        let rivals = (1...3).map { i in
            PlazaRaceRival(id: names[i], seat: i, nickname: names[i], color: colors[i],
                           run: PlazaRaceRun(game: g, round: 3, tile: spots[i - 1], facing: .up, stunned: i == 2 ? true : nil, protected: nil, away: nil, finishMs: nil))
        }
        scene.setRivals(rivals)
        for i in 1...3 { scene.setRivalFrames(names[i], frames[i]) }
        scene.giveItemForTesting(.timeBomb)
        // A rival uses a time bomb on the last rival (not on me): the banner shows on my screen, the bomb over that rival's head.
        scene.receive(PlazaRaceSignal(game: g, round: 3, action: .timeBomb, target: nil, direction: nil, tiles: nil, tile: spots[0], targets: [names[3]]), from: names[1])
        if let candy = PlazaRenderScenes.realItem(PlazaRace.boxItem).flatMap(PlazaRace.boxPicture) {
            scene.setBoxPicture(candy)
            print("race screenshot: the boxes are real rare candies from PTB_PLAZA_RENDER_SPRITES")
        } else {
            print("race screenshot: no rare-candy picture in PTB_PLAZA_RENDER_SPRITES, the crates stay")
        }
        let sk = shot.stage.skScene
        let pixels = (width: Int(size.width), height: Int(size.height))
        for pass in 0..<PlazaRenderRun.warmUpPasses {
            renderer.pass(sk, points: size, pixels: pixels, time: TimeInterval(pass) * 0.016)
        }
        XCTAssertEqual(scene.progressMarkers.count, 4)
        XCTAssertEqual(scene.hudPillFrames.count, 3, "three rivals' pills")
        XCTAssertEqual(scene.hudTexts.hint, "스페이스 점프 · Z 시한폭탄")
        XCTAssertEqual(scene.hudTexts.banner, .used(name: names[1], color: colors[1], item: .timeBomb))
        let png = try XCTUnwrap(PlazaRenderRun.png(bgra: renderer.bytes(), width: pixels.width, height: pixels.height))
        let url = URL(fileURLWithPath: dir).appendingPathComponent("screenshot-plaza-obstacle-race-space-jump.png")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try png.write(to: url)
        print("RACE screenshot written to \(url.path)")
    }

    /// The second picture `TEAM.md` shows for the race: a rival (지아) has just used a gather, and the others slide toward her leaving dust and
    /// three afterimages (960x640, sample names, motion not reduced). Written to `PTB_PLAZA_SHOT_OUT/screenshot-plaza-race-gather-space-jump.png` and only
    /// then; `PTB_PLAZA_RENDER_SPRITES` gives real sprites, a downloaded rare candy gives the boxes.
    @MainActor func testWriteRaceGatherScreenshot() async throws {
        guard let dir = ProcessInfo.processInfo.environment["PTB_PLAZA_SHOT_OUT"] else { throw XCTSkip("PTB_PLAZA_SHOT_OUT not set") }
        let sheet = try XCTUnwrap(PlatformPlaza.tileSheet(), "bundled plaza-tiles.png missing")
        let art = try XCTUnwrap(PlazaRaceArt(sheet: sheet, iceGloss: PlazaResources.iceGlossSheet(in: PlazaResources.resourceBundle()).map { PlazaIceArt.gloss(fromSheet: PlazaImage(cgImage: $0)) }))
        let renderer = try XCTUnwrap(PlazaOffscreenRenderer(), "no Metal device")
        let size = CGSize(width: 960, height: 640)
        let names = ["하늘", "지아", "민수", "도윤"], species = [25, 6, 4, 39]
        let real = species.map { PlazaRenderScenes.realFrames($0) }
        let usingReal = real.allSatisfy { $0 != nil }
        print("race gather screenshot: \(usingReal ? "real sprites from PTB_PLAZA_RENDER_SPRITES" : "fixture sprite blocks (PlazaRenderScenes.frames)")")
        let looks: [PlazaRenderLook] = [.me, .ash, .brock, .misty]
        let frames = (0..<4).map { (usingReal ? real[$0] : nil) ?? PlazaRenderScenes.frames(looks[$0]) }
        let colors = [0xFFFFFF, 0xFFAA00, 0x66CCFF, 0xFF7799].map { PlazaColor(hex: $0) }
        let g = "shot"
        final class Clock { var now: TimeInterval = 0 }
        let clock = Clock()
        clock.now = PlazaOffscreenRenderer.clockBase

        /// One seed's scene after holding up for `seconds`: nil unless it shows at least two kinds of obstacle.
        func attempt(seed: UInt64, seconds: Int) -> (scene: PlazaRaceScene, stage: SpriteKitStage, zero: TimeInterval, ms: Int)? {
            clock.now = PlazaOffscreenRenderer.clockBase
            let course = PlazaRaceCourse.make(seed: seed, round: 3)
            let stage = SpriteKitStage(size: size)
            let scene = PlazaRaceScene(course: course, art: art, stage: stage, nickname: names[0], color: colors[0], uptime: { clock.now }, reduceMotion: false,
                                       mode: .team(game: g, round: 3, seat: 0, players: 4, stage: 2), me: "me")
            scene.backingOverride = 1
            scene.currentModifiers = { [] }
            scene.setCharacter(frames[0])
            scene.takeStage()
            scene.stageKeyDown(PlazaKeyEvent(keyCode: PlazaKeyCode.up, characters: nil, isRepeat: false, modifiers: []))
            let zero = clock.now
            var ms = -PlazaRace.countdown
            while ms <= seconds * 1000 { clock.now = zero + Double(ms + PlazaRace.countdown) / 1000; scene.stageUpdate(clock.now); ms += 16 }
            let top = Int(scene.cameraTopRow)
            let shown = course.sections.filter { $0.rows.lowerBound < top + PlazaRace.viewRows && $0.rows.upperBound > top }
            return Set(shown.flatMap(\.obstacles)).count >= 2 ? (scene, stage, zero, ms) : nil
        }
        var found: (scene: PlazaRaceScene, stage: SpriteKitStage, zero: TimeInterval, ms: Int, seed: UInt64)?
        search: for seed in UInt64(1)...200 { for seconds in [6, 9, 12, 15] where found == nil {
            if let a = attempt(seed: seed, seconds: seconds) { found = (a.scene, a.stage, a.zero, a.ms, seed); break search }
        } }
        let shot = try XCTUnwrap(found, "no seed shows two obstacle kinds")
        let scene = shot.scene, me = scene.runner.tile
        scene.stageKeyUp(keyCode: PlazaKeyCode.up)   // I stand still while the others are pulled to the user
        // 지아 well ahead of me; 민수 and 도윤 to either side of me, so each has a good way to slide.
        let spots = [TilePoint(x: me.x + 1, y: me.y - 8), TilePoint(x: me.x - 3, y: me.y - 2), TilePoint(x: me.x + 6, y: me.y - 1)]
        let rivals = (1...3).map { i in
            PlazaRaceRival(id: names[i], seat: i, nickname: names[i], color: colors[i],
                           run: PlazaRaceRun(game: g, round: 3, tile: spots[i - 1], facing: .up, stunned: nil, protected: nil, away: nil, finishMs: nil))
        }
        scene.setRivals(rivals)
        for i in 1...3 { scene.setRivalFrames(names[i], frames[i]) }
        if let candy = PlazaRenderScenes.realItem(PlazaRace.boxItem).flatMap(PlazaRace.boxPicture) { scene.setBoxPicture(candy) }
        var ms = shot.ms
        func frame(_ at: Int) { clock.now = shot.zero + Double(at + PlazaRace.countdown) / 1000; scene.stageUpdate(clock.now) }
        frame(ms)
        // 지아 uses a gather on the other three.
        let targets = [names[2], names[3], "me"]
        scene.receive(PlazaRaceSignal(game: g, round: 3, action: .gather, target: nil, direction: nil, tiles: nil, tile: spots[0], targets: targets), from: names[1])
        let landings = PlazaRaceItems.landings(course: scene.course, user: spots[0], targets: targets)
        let slideMs = [(me, "me"), (spots[1], names[2]), (spots[2], names[3])].compactMap { from, id in landings[id].map { PlazaRaceRunner.gatherMs(from: from, to: $0) } }
        let started = ms
        while ms < started + Int(Double(slideMs.min() ?? 800) * 0.4) { ms += 16; frame(ms) }
        let sk = shot.stage.skScene
        let pixels = (width: Int(size.width), height: Int(size.height))
        for pass in 0..<PlazaRenderRun.warmUpPasses {
            renderer.pass(sk, points: size, pixels: pixels, time: TimeInterval(pass) * 0.016)
        }
        XCTAssertEqual(scene.hudTexts.banner, .used(name: names[1], color: colors[1], item: .gather))
        XCTAssertGreaterThanOrEqual(scene.rivals.slidingFeet().count + (scene.runner.isGathering(at: ms) ? 1 : 0), 1, "someone is sliding")
        XCTAssertGreaterThanOrEqual(scene.ghosts.visibleCount, 3, "afterimages behind the sliders")
        XCTAssertGreaterThan(scene.dust.visibleCount, 0, "dust behind the sliders")
        let png = try XCTUnwrap(PlazaRenderRun.png(bgra: renderer.bytes(), width: pixels.width, height: pixels.height))
        let url = URL(fileURLWithPath: dir).appendingPathComponent("screenshot-plaza-race-gather-space-jump.png")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try png.write(to: url)
        print("RACE gather screenshot written to \(url.path) (seed \(shot.seed), \(scene.ghosts.visibleCount) afterimages, \(scene.dust.visibleCount) dust)")
    }
}
