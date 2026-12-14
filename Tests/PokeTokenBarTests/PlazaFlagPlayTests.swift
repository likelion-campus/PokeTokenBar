import XCTest
@testable import PokeTokenBar

/// One flag game on the plaza's frames: my keys on the game clock, the end, and what a stop gives back.
@MainActor
final class PlazaFlagPlayTests: XCTestCase {
    private let viewport = CGSize(width: 600, height: 372)
    private let seed: UInt64 = 7
    private let left = PlazaKeyCode.left, right = PlazaKeyCode.right

    private struct Rig {
        let scene: PlazaScene, play: PlazaFlagPlay
        let baseRoot: [PlazaNode], baseCamera: [PlazaNode], calls: [PlazaFlagCall]
    }
    private var up: Double = 100
    private let zero: Double = 100

    private func solid(_ w: Int, _ h: Int) -> PlazaImage {
        var b = PlazaBitmap(width: w, height: h)
        for y in 0..<h { for x in 0..<w { b[x, y] = PlazaRGBA(r: 40, g: 80, b: 220, a: 255) } }
        return PlazaImage(bitmap: b)
    }

    /// `bots[b]` for the seven bots (seat order, me skipped); nil: perfect on every call.
    private func rig(zoom: Int = 2, bots: (Int, [PlazaFlagCall]) -> [PlazaFlagPress?] = { _, c in c.map { PlazaFlagPress(side: $0.answer, at: $0.answerAt + 50) } }) throws -> Rig {
        up = zero
        let art = try XCTUnwrap(PlazaFlagArt(sheet: XCTUnwrap(PlatformPlaza.tileSheet())))
        let map = PlazaMapData.map
        let stage = PlazaHeadlessStage(size: viewport)
        let scene = PlazaScene(map: map, mapImage: PlazaTileArt.plainGrassImage(map), start: map.spawn, zoom: zoom, nickname: "나", stage: stage)
        pinPlazaClock(scene)
        scene.backingOverride = 2
        scene.currentModifiers = { [] }
        scene.canWalk = true
        let frames = PlazaCharacterFrames(front: [PlazaFrame(image: solid(24, 30), delay: 0.1)], back: [PlazaFrame(image: solid(24, 30), delay: 0.1)])
        scene.myActor.setFrames(frames)
        scene.update(1)
        let calls = PlazaFlagCalls.make(seed: seed)
        let tiles = PlazaFlagLayout.seats(8)
        var presses: [[PlazaFlagPress?]?] = []
        let seats = (0..<8).map { i -> PlazaFlagSeat in
            if i == 3 { presses.append(nil); return PlazaFlagSeat(id: "me", name: "나", tile: tiles[i], actor: scene.myActor, ownsActor: false, facing: PlazaFlagLayout.facing(of: tiles[i])) }
            let b = i < 3 ? i : i - 1
            presses.append(bots(b, calls))
            let actor = PlazaActor(name: "봇 \(b + 1)", color: PlazaColor(hex: 0xFFFFFF))
            actor.setFrames(frames)
            return PlazaFlagSeat(id: "bot\(b + 1)", name: "봇 \(b + 1)", tile: tiles[i], actor: actor, ownsActor: true, facing: PlazaFlagLayout.facing(of: tiles[i]))
        }
        let baseRoot = scene.root.children, baseCamera = scene.stage.camera?.children ?? []
        let play = PlazaFlagPlay(seed: seed, seats: seats, me: 3, presses: presses, scene: scene, art: art,
                                 uptime: { [unowned self] in up }, reduceMotion: false)
        return Rig(scene: scene, play: play, baseRoot: baseRoot, baseCamera: baseCamera, calls: calls)
    }

    private func setMs(_ ms: Int) { up = zero + Double(ms + PlazaFlag.countdown) / 1000 }
    private func at(_ r: Rig, _ ms: Int) { setMs(ms); r.scene.update(up) }
    private func key(_ r: Rig, _ side: PlazaFlagSide) {
        r.scene.handleKeyDown(keyCode: side == .blue ? left : right, characters: nil, isRepeat: false)
    }
    /// Frames and answers: my answer at `answerAt + 50` for every call below `through`, a frame after each.
    private func perfect(_ r: Rig, through: Int, wrongAt: Int? = nil) {
        for (k, call) in r.calls.enumerated() where k < through {
            setMs(call.answerAt + 50)
            key(r, k == wrongAt ? call.answer.other : call.answer)
            r.scene.update(up)
        }
    }
    private func silentFrom(_ k: Int, _ call: PlazaFlagCall, _ index: Int) -> Bool { index >= k }
    private func perfectBots(until k: Int) -> (Int, [PlazaFlagCall]) -> [PlazaFlagPress?] {
        { _, calls in calls.enumerated().map { i, c in i < k ? PlazaFlagPress(side: c.answer, at: c.answerAt + 50) : nil } }
    }
    private func namesInSeatOrder(_ r: Rig, _ ids: [Int]) -> [String] { ids.map { r.play.seats[$0].name } }

    func testStartSeatsMeAndHoldsTheView() async throws {
        let r = try rig()
        r.play.start()
        XCTAssertEqual(r.scene.walker.tile, PlazaFlagLayout.seats(8)[3])
        XCTAssertEqual(r.scene.walker.facing, .up)
        let view = PlazaFlagLayout.view(players: 8, viewport: r.scene.size)
        XCTAssertEqual(r.scene.zoom, view.zoom)
        XCTAssertEqual(r.scene.cameraFocus, view.focus)
        XCTAssertNotNil(r.scene.keyFilter)
        XCTAssertNotNil(r.scene.onFrame)
        XCTAssertEqual(r.play.hint, L(.ko).plazaFlagStatus(remaining: 8))
    }

    func testMyArrowsAreJudgedOnTheGameClock() async throws {
        let r = try rig()
        r.play.start()
        perfect(r, through: 6)
        for k in 0..<6 { XCTAssertEqual(r.play.runs[3].presses[k]?.side, r.calls[k].answer) }
        at(r, r.calls[5].deadline)
        XCTAssertFalse(r.scene.myActor.greyed)
        XCTAssertEqual(r.play.hint, L(.ko).plazaFlagStatus(remaining: 8))
        let c6 = r.calls[6]
        setMs(c6.answerAt + 50)
        key(r, c6.answer.other)
        at(r, c6.answerAt + 49)
        XCTAssertFalse(r.scene.myActor.greyed, "a wrong press shows at its moment, not before")
        at(r, c6.answerAt + 50)
        XCTAssertTrue(r.scene.myActor.greyed)
        XCTAssertEqual(r.play.runs[3].out(calls: r.calls, at: c6.answerAt + 50)?.call, 6)
        XCTAssertEqual(r.play.hint, L(.ko).plazaFlagStatus(remaining: 7))
    }

    func testArrowsDoNotWalkAndOtherKeysDoNothing() async throws {
        let r = try rig()
        r.play.start()
        var closes = 0, chats = 0
        r.scene.onCloseRequest = { closes += 1 }
        r.scene.onChatKey = { chats += 1 }
        let tile = r.scene.walker.tile, zoom = r.scene.zoom
        at(r, -500)
        for code: UInt16 in [123, 124, 126, 125, PlazaKeyCode.c, PlazaKeyCode.v, PlazaKeyCode.m, PlazaKeyCode.one, 27, 24, PlazaKeyCode.escape] {
            r.scene.handleKeyDown(keyCode: code, characters: nil, isRepeat: false)
        }
        for i in 1...20 { at(r, -500 + i * 10) }
        XCTAssertEqual(r.scene.walker.tile, tile)
        XCTAssertEqual(r.scene.zoom, zoom)
        XCTAssertEqual(closes, 0)
        r.scene.handleKeyDown(keyCode: PlazaKeyCode.returnKey, characters: nil, isRepeat: false)
        XCTAssertEqual(chats, 1)
    }

    func testArrowsWithCommandControlOrOptionAreIgnored() async throws {
        let r = try rig()
        r.play.start()
        setMs(r.calls[0].answerAt + 50)
        for m: PlazaModifiers in [.command, .control, .option] {
            r.scene.handleKeyDown(keyCode: left, characters: nil, isRepeat: false, modifiers: m)
        }
        XCTAssertTrue(r.play.runs[3].presses.allSatisfy { $0 == nil })
        r.scene.handleKeyDown(keyCode: left, characters: nil, isRepeat: false, modifiers: [.shift])
        XCTAssertEqual(r.play.runs[3].presses[0]?.side, .blue, "control: a plain arrow (shift is not blocking) counts")
    }

    func testAHeldArrowAtTheStartDoesNotWalkMeOff() async throws {
        let r = try rig()
        r.scene.handleKeyDown(keyCode: left, characters: nil, isRepeat: false)
        for i in 1...5 { r.scene.update(1 + Double(i) / 60) }
        XCTAssertNotEqual(r.scene.walker.tile, PlazaFlagLayout.seats(8)[3], "test precondition: the held arrow walks me")
        r.play.start()
        for i in 1...60 { r.scene.update(2 + Double(i) / 60) }
        XCTAssertEqual(r.scene.walker.tile, PlazaFlagLayout.seats(8)[3])
    }

    func testTheLastOneStandingWins() async throws {
        let r = try rig(bots: perfectBots(until: 2))
        r.play.start()
        var ended: [String] = [], finished = 0
        r.play.onEnded = { ended.append($0) }
        r.play.onFinished = { finished += 1 }
        perfect(r, through: 3)
        at(r, r.calls[2].deadline - 1)
        XCTAssertTrue(ended.isEmpty)
        at(r, r.calls[2].deadline)
        XCTAssertEqual(ended, [L(.ko).plazaFlagWinners(["나"])])
        XCTAssertNil(r.play.hint)
        at(r, r.calls[2].deadline + 4999)
        XCTAssertEqual(finished, 0)
        at(r, r.calls[2].deadline + 5000)
        at(r, r.calls[2].deadline + 5100)
        XCTAssertEqual(finished, 1)
        XCTAssertEqual(ended.count, 1)
    }

    func testFallingTogetherIsADraw() async throws {
        let r = try rig(bots: perfectBots(until: 4))
        r.play.start()
        var ended: [String] = []
        r.play.onEnded = { ended.append($0) }
        perfect(r, through: 4)
        at(r, r.calls[4].deadline)
        XCTAssertEqual(ended, [L(.ko).plazaFlagDraw])
    }

    func testTheCountdownCrownsEveryoneLeft() async throws {
        let r = try rig()
        r.play.start()
        var ended: [String] = []
        r.play.onEnded = { ended.append($0) }
        perfect(r, through: r.calls.count)
        at(r, 40_000)
        XCTAssertEqual(r.play.show.bigText, "30")
        at(r, 69_500)
        XCTAssertEqual(r.play.show.bigText, "1")
        XCTAssertTrue(ended.isEmpty)
        at(r, PlazaFlagEnd.endsAt(r.calls.count - 1, calls: r.calls))
        XCTAssertEqual(ended, [L(.ko).plazaFlagWinners(namesInSeatOrder(r, Array(0..<8)))])
    }

    func testABotCanWinAfterIAmOut() async throws {
        let r = try rig(bots: { b, calls in
            calls.enumerated().map { i, c in b == 0 && i == 9 ? nil : PlazaFlagPress(side: c.answer, at: c.answerAt + 50) }
        })
        r.play.start()
        var ended: [String] = []
        r.play.onEnded = { ended.append($0) }
        at(r, r.calls[0].deadline)
        XCTAssertTrue(r.scene.myActor.greyed)
        XCTAssertTrue(ended.isEmpty)
        at(r, r.calls[9].deadline)
        XCTAssertTrue(ended.isEmpty, "the first bot fell, six are left")
        XCTAssertTrue(r.scene.myActor.greyed)
        at(r, PlazaFlagEnd.endsAt(r.calls.count - 1, calls: r.calls))
        XCTAssertEqual(ended, [L(.ko).plazaFlagWinners(namesInSeatOrder(r, [1, 2, 4, 5, 6, 7]))])
    }

    func testAHiddenWindowCatchesUpOnce() async throws {
        let r = try rig(bots: perfectBots(until: 8))
        r.play.start()
        var ended = 0, finished = 0
        r.play.onEnded = { _ in ended += 1 }
        r.play.onFinished = { finished += 1 }
        XCTAssertLessThan(r.calls[8].deadline, 30_000, "test precondition")
        at(r, 30_000)
        XCTAssertTrue(r.scene.myActor.greyed, "late at call 0")
        XCTAssertEqual(ended, 1)
        XCTAssertEqual(finished, 0)
        at(r, 30_100)
        XCTAssertEqual(ended, 1)
        at(r, 35_000)
        XCTAssertEqual(finished, 1)
        at(r, 36_000)
        XCTAssertEqual(finished, 1)
        XCTAssertEqual(ended, 1)
    }

    func testTheEndRestoresThePlaza() async throws {
        let r = try rig(zoom: 3)
        let focusBefore = r.scene.cameraFocus
        r.play.start()
        at(r, r.calls[1].deadline)
        XCTAssertTrue(r.scene.myActor.greyed)
        r.play.stop()
        XCTAssertEqual(r.scene.zoom, 3)
        XCTAssertEqual(r.scene.cameraFocus, focusBefore)
        XCTAssertNil(r.scene.keyFilter)
        XCTAssertNil(r.scene.onFrame)
        XCTAssertFalse(r.scene.myActor.greyed)
        XCTAssertEqual(r.scene.myActor.plateLift, 0)
        XCTAssertTrue(r.scene.root.children.elementsEqual(r.baseRoot, by: ===))
        XCTAssertTrue((r.scene.stage.camera?.children ?? []).elementsEqual(r.baseCamera, by: ===))
        XCTAssertEqual(r.scene.walker.tile, PlazaFlagLayout.seats(8)[3])
        r.play.stop()
        XCTAssertEqual(r.scene.zoom, 3)
        XCTAssertTrue(r.scene.root.children.elementsEqual(r.baseRoot, by: ===))
    }

    /// Hidden, then shown mid-game (no end in sight): of the falls missed meanwhile only those of the last 0.8 s show.
    func testAHiddenWindowMidGameShowsOnlyTheLastVerdicts() async throws {
        let r = try rig(bots: { b, calls in
            calls.enumerated().map { i, c in (b == 0 && i >= 5) || (b == 1 && i >= 6) ? nil : PlazaFlagPress(side: c.answer, at: c.answerAt + 50) }
        })
        r.play.start()
        XCTAssertGreaterThan(r.calls[6].deadline - r.calls[5].deadline, PlazaFlag.verdictShow, "test precondition")
        at(r, r.calls[6].deadline + 100)
        XCTAssertNil(r.play.outcome, "test precondition: the game goes on")
        XCTAssertTrue(r.play.seats[0].actor.greyed && r.play.seats[1].actor.greyed && r.scene.myActor.greyed)
        var expected = [String?](repeating: nil, count: 8)
        expected[1] = L(.ko).plazaFlagOut
        XCTAssertEqual(r.play.show.verdictTexts, expected, "bot 1's fall is 0.1 s old; bot 0's, mine and the passes are not shown")
    }

    func testOnlyMyPassSaysGoodAndAnyFallSaysOut() async throws {
        let r = try rig(bots: { b, calls in
            calls.enumerated().map { i, c in b == 0 && i == 1 ? nil : PlazaFlagPress(side: c.answer, at: c.answerAt + 50) }
        })
        r.play.start()
        perfect(r, through: 1)
        at(r, r.calls[0].answerAt + 60)
        var expected = [String?](repeating: nil, count: 8)
        expected[3] = L(.ko).plazaFlagGood
        XCTAssertEqual(r.play.show.verdictTexts, expected, "my pass says good; the bots' passes say nothing")
        at(r, r.calls[1].deadline + 10)
        expected = [String?](repeating: nil, count: 8)
        expected[0] = L(.ko).plazaFlagOut
        expected[3] = L(.ko).plazaFlagOut
        XCTAssertEqual(r.play.show.verdictTexts, expected, "a bot's fall and mine say out")
    }
}
