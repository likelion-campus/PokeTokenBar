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
        let baseRoot: [PlazaNode], baseCamera: [PlazaNode], rounds: [PlazaFlagRound]
    }
    private var up: Double = 100
    private let zero: Double = 100

    private func solid(_ w: Int, _ h: Int) -> PlazaImage {
        var b = PlazaBitmap(width: w, height: h)
        for y in 0..<h { for x in 0..<w { b[x, y] = PlazaRGBA(r: 40, g: 80, b: 220, a: 255) } }
        return PlazaImage(bitmap: b)
    }

    /// `bots[b]` for the seven bots (seat order, me skipped); default: perfect in every round.
    private func rig(zoom: Int = 2, bots: (Int, [PlazaFlagRound]) -> [[PlazaFlagPress]] = { _, rs in rs.map { r in r.flags.enumerated().map { PlazaFlagPress(side: $1, at: r.inputAt + 50 + $0 * 200) } } }) throws -> Rig {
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
        let rounds = PlazaFlagRounds.make(seed: seed)
        let tiles = PlazaFlagLayout.seats(8)
        let seats = (0..<8).map { i -> PlazaFlagSeat in
            if i == 3 { return PlazaFlagSeat(id: "me", name: "나", tile: tiles[i], kind: .me, facing: PlazaFlagLayout.facing(of: tiles[i])) }
            let b = i < 3 ? i : i - 1
            let actor = PlazaActor(name: "봇 \(b + 1)", color: PlazaColor(hex: 0xFFFFFF))
            actor.setFrames(frames)
            return PlazaFlagSeat(id: "bot\(b + 1)", name: "봇 \(b + 1)", tile: tiles[i], kind: .bot(actor, presses: bots(b, rounds)), facing: PlazaFlagLayout.facing(of: tiles[i]))
        }
        let baseRoot = scene.root.children, baseCamera = scene.stage.camera?.children ?? []
        let play = PlazaFlagPlay(seed: seed, seats: seats, scene: scene, art: art,
                                 uptime: { [unowned self] in up }, reduceMotion: false, endsItself: true)
        return Rig(scene: scene, play: play, baseRoot: baseRoot, baseCamera: baseCamera, rounds: rounds)
    }

    func testAPlayBuiltButNeverStartedLeavesNoTrace() async throws {
        let r = try rig()
        func nothingChanged() {
            XCTAssertEqual(r.scene.root.children.count, r.baseRoot.count)
            XCTAssertTrue(zip(r.scene.root.children, r.baseRoot).allSatisfy { $0 === $1 })
            let camera = r.scene.stage.camera?.children ?? []
            XCTAssertEqual(camera.count, r.baseCamera.count)
            XCTAssertTrue(zip(camera, r.baseCamera).allSatisfy { $0 === $1 })
            XCTAssertTrue(r.play.seats.allSatisfy { seat in
                if case .bot(let actor, _) = seat.kind { return actor.worldNodes.allSatisfy { $0.parent == nil } }
                return true
            }, "no bot is attached")
            XCTAssertNil(r.scene.keyFilter)
            XCTAssertNil(r.scene.onFrame)
            XCTAssertNil(r.scene.cameraFocus)
        }
        nothingChanged()
        r.play.stop()
        nothingChanged()
        r.play.start()
        nothingChanged()
        r.play.show.setCallerFrames(PlazaCharacterFrames(front: [PlazaFrame(image: solid(24, 30), delay: 0.1)], back: [PlazaFrame(image: solid(24, 30), delay: 0.1)]))
        nothingChanged()
        XCTAssertTrue(r.play.show.caller.worldNodes.allSatisfy { $0.parent == nil }, "a picture arriving later attaches no caller")
    }

    func testTheClockCanStartFromAnEarlierZero() async throws {
        let r = try rig()
        r.play.start(zero: zero - 1.5)
        XCTAssertEqual(r.play.gameMilliseconds, -1500)
    }

    private func setMs(_ ms: Int) { up = zero + Double(ms + PlazaFlag.countdown) / 1000 }
    private func at(_ r: Rig, _ ms: Int) { setMs(ms); r.scene.update(up) }
    private func key(_ r: Rig, _ side: PlazaFlagSide) {
        r.scene.handleKeyDown(keyCode: side == .blue ? left : right, characters: nil, isRepeat: false)
    }
    /// One counted press of round i's flag j (or the other side), at `inputAt + 100 + j·200`, with a frame after it.
    private func press(_ r: Rig, _ i: Int, _ j: Int, wrong: Bool = false) {
        let round = r.rounds[i]
        setMs(round.inputAt + 100 + j * 200)
        key(r, wrong ? round.flags[j].other : round.flags[j])
        r.scene.update(up)
    }
    /// Frames and answers: every flag of every round below `through`; at `wrong` I press the other side and stop.
    private func perfect(_ r: Rig, through: Int, wrong: (round: Int, flag: Int)? = nil) {
        for i in 0..<through {
            for j in r.rounds[i].flags.indices {
                let bad = wrong?.round == i && wrong?.flag == j
                press(r, i, j, wrong: bad)
                if bad { return }
            }
        }
    }
    private func perfectBots(until k: Int) -> (Int, [PlazaFlagRound]) -> [[PlazaFlagPress]] {
        { _, rounds in rounds.enumerated().map { i, r in i < k ? r.flags.enumerated().map { PlazaFlagPress(side: $1, at: r.inputAt + 50 + $0 * 200) } : [] } }
    }
    private func s(_ passed: Int, _ out: Bool) -> PlazaFlagStanding { PlazaFlagStanding(passed: passed, out: out) }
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
        XCTAssertEqual(r.play.hint, L(.ko).plazaFlagStatus(round: 1, remaining: 8))
    }

    func testMyArrowsFollowTheSequence() async throws {
        let r = try rig()
        r.play.start()
        perfect(r, through: 3)
        at(r, r.rounds[2].deadline)
        XCTAssertFalse(r.scene.myActor.greyed)
        let r3 = r.rounds[3]
        for j in 0..<2 { press(r, 3, j) }
        setMs(r3.inputAt + 500)
        key(r, r3.flags[2].other)
        at(r, r3.inputAt + 499)
        XCTAssertFalse(r.scene.myActor.greyed, "a wrong press shows at its moment, not before")
        at(r, r3.inputAt + 500)
        XCTAssertTrue(r.scene.myActor.greyed)
        XCTAssertEqual(r.play.runs[3]?.standing(rounds: r.rounds, at: r3.inputAt + 500), s(3, true))
        XCTAssertEqual(r.play.hint, L(.ko).plazaFlagStatus(round: 4, remaining: 7))
    }

    func testMyDotsFillAsIPressAndOnlyMine() async throws {
        let r = try rig()
        r.play.start()
        let r0 = r.rounds[0]
        at(r, r0.showAt + 100)
        XCTAssertNil(r.play.show.progressTexts[3])
        at(r, r0.inputAt)
        XCTAssertEqual(r.play.show.progressTexts[3], "○○○")
        for i in r.play.show.progressTexts.indices where i != 3 { XCTAssertNil(r.play.show.progressTexts[i], "seat \(i)") }
        press(r, 0, 0)
        XCTAssertEqual(r.play.show.progressTexts[3], "●○○")
        for i in r.play.show.progressTexts.indices where i != 3 { XCTAssertNil(r.play.show.progressTexts[i], "seat \(i)") }
        press(r, 0, 1)
        press(r, 0, 2)
        XCTAssertNil(r.play.show.progressTexts[3])
        XCTAssertEqual(r.play.show.verdictTexts[3], L(.ko).plazaFlagGood)
        at(r, r0.deadline)
        XCTAssertNil(r.play.show.progressTexts[3])
    }

    func testTheTopLineNamesTheRoundAndWhoIsLeft() async throws {
        let r = try rig(bots: { b, rounds in
            rounds.enumerated().map { i, rd in b == 0 && i == 1 ? [] : rd.flags.enumerated().map { PlazaFlagPress(side: $1, at: rd.inputAt + 50 + $0 * 200) } }
        })
        var changes = 0
        r.play.onHintChange = { changes += 1 }
        r.play.start()
        func status(_ round: Int, _ n: Int) -> String { L(.ko).plazaFlagStatus(round: round, remaining: n) }
        XCTAssertEqual(r.play.hint, status(1, 8))
        at(r, -2000)
        XCTAssertEqual(r.play.hint, status(1, 8))
        perfect(r, through: 1)
        at(r, r.rounds[1].showAt - 1)
        XCTAssertEqual(r.play.hint, status(1, 8))
        let before = changes
        at(r, r.rounds[1].showAt)
        XCTAssertEqual(r.play.hint, status(2, 8))
        XCTAssertGreaterThan(changes, before)
        for j in r.rounds[1].flags.indices { press(r, 1, j) }
        at(r, r.rounds[1].deadline)
        XCTAssertEqual(r.play.hint, status(2, 7))
    }

    func testPressesOutsideTheInputWindowDoNothing() async throws {
        let r = try rig()
        r.play.start()
        let tile = r.scene.walker.tile
        for ms in [-500, r.rounds[0].showAt + 100, r.rounds[0].deadline + 100] {
            at(r, ms)
            key(r, .blue)
            key(r, .white)
        }
        XCTAssertEqual(r.play.runs[3]?.presses.allSatisfy(\.isEmpty), true)
        XCTAssertNil(r.play.show.shown(seat: 3))
        XCTAssertEqual(r.scene.walker.tile, tile)
    }

    func testExtraPressesAfterFinishingDoNothing() async throws {
        let r = try rig()
        r.play.start()
        perfect(r, through: 1)
        setMs(r.rounds[0].inputAt + 800)
        key(r, r.rounds[0].flags[0].other)
        at(r, r.rounds[0].deadline)
        XCTAssertFalse(r.scene.myActor.greyed)
        XCTAssertEqual(r.play.runs[3]?.presses[0].count, 3)
    }

    func testUnfinishedIsOutAtTheWindowsEnd() async throws {
        let r = try rig()
        r.play.start()
        let r0 = r.rounds[0]
        press(r, 0, 0)
        press(r, 0, 1)
        at(r, r0.deadline - 1)
        XCTAssertFalse(r.scene.myActor.greyed)
        at(r, r0.deadline)
        XCTAssertTrue(r.scene.myActor.greyed)
        XCTAssertEqual(r.play.runs[3]?.out(rounds: r.rounds, at: r0.deadline)?.verdict, .late)
        XCTAssertEqual(r.play.show.verdictTexts[3], L(.ko).plazaFlagOut)
    }

    func testTwoQuickPressesBetweenFramesBothCount() async throws {
        let r = try rig()
        r.play.start()
        let r0 = r.rounds[0], t = r0.inputAt + 100
        setMs(t)
        key(r, r0.flags[0])
        key(r, r0.flags[1])
        XCTAssertEqual(r.play.runs[3]?.presses[0], [PlazaFlagPress(side: r0.flags[0], at: t), PlazaFlagPress(side: r0.flags[1], at: t)])
    }

    func testAHeldArrowRepeatsDoNotCount() async throws {
        let r = try rig()
        r.play.start()
        let r0 = r.rounds[0]
        setMs(r0.inputAt + 100)
        let code = r0.flags[0] == .blue ? left : right
        r.scene.handleKeyDown(keyCode: code, characters: nil, isRepeat: false)
        for _ in 0..<3 { r.scene.handleKeyDown(keyCode: code, characters: nil, isRepeat: true) }
        XCTAssertEqual(r.play.runs[3]?.presses[0].count, 1)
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
        setMs(r.rounds[0].inputAt + 100)
        let code = r.rounds[0].flags[0] == .blue ? left : right
        for m: PlazaModifiers in [.command, .control, .option] {
            r.scene.handleKeyDown(keyCode: code, characters: nil, isRepeat: false, modifiers: m)
        }
        XCTAssertEqual(r.play.runs[3]?.presses.allSatisfy(\.isEmpty), true)
        r.scene.handleKeyDown(keyCode: code, characters: nil, isRepeat: false, modifiers: [.shift])
        XCTAssertEqual(r.play.runs[3]?.presses[0].first?.side, r.rounds[0].flags[0], "control: a plain arrow (shift is not blocking) counts")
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

    func testTheCallerShowsOneFlagAtATime() async throws {
        let r = try rig()
        r.play.start()
        let r0 = r.rounds[0]
        for j in 0..<3 {
            at(r, r0.showAt + j * r0.step + r0.up / 2)
            XCTAssertEqual(r.play.show.shown(seat: nil), r0.flags[j], "flag \(j)")
        }
        at(r, r0.showAt + r0.up + 1)
        XCTAssertNil(r.play.show.shown(seat: nil))
        at(r, r0.inputAt + 10)
        XCTAssertNil(r.play.show.shown(seat: nil))
    }

    func testAPressFlashesItsFlagForAMoment() async throws {
        let r = try rig()
        r.play.start()
        let r0 = r.rounds[0], t = r0.inputAt + 100
        setMs(t)
        key(r, r0.flags[0])
        at(r, t + 50)
        XCTAssertEqual(r.play.show.shown(seat: 3), r0.flags[0])
        at(r, r0.inputAt + 60)
        XCTAssertEqual(r.play.show.shown(seat: 0), r0.flags[0], "the bot pressed at +50")
        at(r, t + 300)
        XCTAssertNil(r.play.show.shown(seat: 3))
    }

    func testTheTimeBarRunsOnlyDuringInput() async throws {
        let r = try rig()
        r.play.start()
        let r0 = r.rounds[0]
        at(r, r0.showAt + 100)
        XCTAssertTrue(r.play.show.timerTrack.isHidden)
        at(r, r0.inputAt)
        XCTAssertFalse(r.play.show.timerTrack.isHidden)
        XCTAssertEqual(r.play.show.timerFill.size.width, 48, accuracy: 0.001)
        at(r, r0.inputAt + r0.limit / 2)
        XCTAssertEqual(r.play.show.timerFill.size.width, 24, accuracy: 0.5)
        at(r, r0.deadline)
        XCTAssertTrue(r.play.show.timerTrack.isHidden)
        XCTAssertTrue(r.play.show.timerFill.isHidden)
    }

    func testTheBigNumberIsOnlyTheCountdown() async throws {
        let r = try rig()
        r.play.start()
        at(r, -2500)
        XCTAssertEqual(r.play.show.bigText, "3")
        at(r, -1)
        XCTAssertEqual(r.play.show.bigText, "1")
        at(r, 0)
        XCTAssertNil(r.play.show.bigText)
        at(r, r.rounds[5].showAt)
        XCTAssertNil(r.play.show.bigText)
    }

    func testTheLastOneStandingWins() async throws {
        let r = try rig(bots: perfectBots(until: 2))
        r.play.start()
        var ended: [String] = [], finished = 0
        r.play.onEnded = { ended.append($0) }
        r.play.onFinished = { finished += 1 }
        perfect(r, through: 3)
        let d = r.rounds[2].deadline
        at(r, d - 1)
        XCTAssertTrue(ended.isEmpty)
        at(r, d)
        XCTAssertEqual(ended, [L(.ko).plazaFlagWinners(["나"])])
        XCTAssertNil(r.play.hint)
        at(r, d + 4999)
        XCTAssertEqual(finished, 0)
        at(r, d + 5000)
        at(r, d + 5100)
        XCTAssertEqual(finished, 1)
        XCTAssertEqual(ended.count, 1)
    }

    /// Every bot plays round 0 and then presses the wrong flag at once; I finish round 1 at +700 (or fall there).
    private func botsFallInRoundOne() -> (Int, [PlazaFlagRound]) -> [[PlazaFlagPress]] {
        { _, rounds in
            rounds.enumerated().map { i, r in
                switch i {
                case 0: return r.flags.enumerated().map { PlazaFlagPress(side: $1, at: r.inputAt + 50 + $0 * 200) }
                case 1: return [PlazaFlagPress(side: r.flags[0].other, at: r.inputAt + 50)]
                default: return []
                }
            }
        }
    }

    func testTheLastOneFinishingEndsTheGameAtOnce() async throws {
        let r = try rig(bots: botsFallInRoundOne())
        r.play.start()
        var ended: [String] = []
        r.play.onEnded = { ended.append($0) }
        perfect(r, through: 1)
        for j in 0..<3 { press(r, 1, j) }
        let last = r.rounds[1].inputAt + 700
        at(r, last - 1)
        XCTAssertTrue(ended.isEmpty)
        press(r, 1, 3)
        XCTAssertEqual(ended, [L(.ko).plazaFlagWinners(["나"])])

        let d = try rig(bots: botsFallInRoundOne())
        d.play.start()
        var drawn: [String] = []
        d.play.onEnded = { drawn.append($0) }
        perfect(d, through: 1)
        for j in 0..<3 { press(d, 1, j) }
        XCTAssertTrue(drawn.isEmpty)
        press(d, 1, 3, wrong: true)
        XCTAssertEqual(drawn, [L(.ko).plazaFlagDraw])
    }

    func testFallingTogetherIsADraw() async throws {
        let r = try rig(bots: perfectBots(until: 4))
        r.play.start()
        var ended: [String] = []
        r.play.onEnded = { ended.append($0) }
        perfect(r, through: 4)
        at(r, r.rounds[4].deadline)
        XCTAssertEqual(ended, [L(.ko).plazaFlagDraw])
    }

    func testPassingTheLastRoundCrownsEveryoneLeft() async throws {
        let r = try rig()
        r.play.start()
        var ended: [String] = []
        r.play.onEnded = { ended.append($0) }
        perfect(r, through: 19)
        let n = r.rounds[19].flags.count
        for j in 0..<(n - 1) { press(r, 19, j) }
        XCTAssertTrue(ended.isEmpty)
        press(r, 19, n - 1)
        XCTAssertEqual(ended, [L(.ko).plazaFlagWinners(namesInSeatOrder(r, Array(0..<8)))])
    }

    func testABotCanWinAfterIAmOut() async throws {
        let all = perfectBots(until: 20), few = perfectBots(until: 4)
        let r = try rig(bots: { b, rounds in b == 0 ? all(b, rounds) : few(b, rounds) })
        r.play.start()
        var ended: [String] = []
        r.play.onEnded = { ended.append($0) }
        at(r, r.rounds[0].deadline)
        XCTAssertTrue(r.scene.myActor.greyed)
        XCTAssertTrue(ended.isEmpty)
        at(r, r.rounds[3].deadline)
        XCTAssertTrue(ended.isEmpty)
        at(r, r.rounds[4].deadline)
        XCTAssertEqual(ended, [L(.ko).plazaFlagWinners([r.play.seats[0].name])])
        XCTAssertTrue(r.scene.myActor.greyed)
    }

    func testAHiddenWindowCatchesUpOnce() async throws {
        let r = try rig(bots: perfectBots(until: 2))
        r.play.start()
        var ended = 0, finished = 0
        r.play.onEnded = { _ in ended += 1 }
        r.play.onFinished = { finished += 1 }
        XCTAssertLessThan(r.rounds[2].deadline, 30_000, "test precondition")
        at(r, 30_000)
        XCTAssertTrue(r.scene.myActor.greyed, "late in round 0")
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

    /// I pass rounds 0-2 while no frame runs; the one frame that finds the end comes long after. The picture stays at the moment the
    /// deciding round's last result came in, so a winner is not drawn grey by later windows that closed meanwhile.
    func testAnEndFoundLateFreezesOnItsOwnMoment() async throws {
        let r = try rig(bots: perfectBots(until: 2))
        r.play.start()
        var ended: [String] = []
        r.play.onEnded = { ended.append($0) }
        for i in 0..<3 {
            for j in r.rounds[i].flags.indices {
                setMs(r.rounds[i].inputAt + 100 + j * 200)
                key(r, r.rounds[i].flags[j])
            }
        }
        at(r, r.rounds[4].deadline + 100)
        XCTAssertEqual(ended, [L(.ko).plazaFlagWinners(["나"])])
        XCTAssertFalse(r.scene.myActor.greyed)
    }

    /// A pin (it also passes on stage 1's rule; RED only by compile), guarded by the fault "isGrey ignores winners": I pass rounds 0-2 and
    /// go silent, so round 3 makes me late before the one frame that finds the end.
    func testTheFrozenPictureFollowsTheDecidingRound() async throws {
        let r = try rig(bots: perfectBots(until: 2))
        r.play.start()
        var ended: [String] = []
        r.play.onEnded = { ended.append($0) }
        perfect(r, through: 3)
        at(r, r.rounds[3].deadline + 10)
        XCTAssertEqual(ended, [L(.ko).plazaFlagWinners(["나"])])
        XCTAssertFalse(r.scene.myActor.greyed, "round 3 made me late, but I won")
        for i in r.play.seats.indices where i != 3 { XCTAssertTrue(r.play.show.actor(i)!.greyed, "seat \(i)") }
    }

    func testTheEndRestoresThePlaza() async throws {
        let r = try rig(zoom: 3)
        let focusBefore = r.scene.cameraFocus
        r.play.start()
        at(r, r.rounds[1].deadline)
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
        let all = perfectBots(until: 20)
        let r = try rig(bots: { b, rounds in
            let full = all(b, rounds)
            return full.enumerated().map { i, p in (b == 0 && i >= 1) || (b == 1 && i >= 2) ? [] : p }
        })
        r.play.start()
        XCTAssertGreaterThan(r.rounds[2].deadline - r.rounds[1].deadline, PlazaFlag.verdictShow, "test precondition")
        at(r, r.rounds[2].deadline + 100)
        XCTAssertNil(r.play.outcome, "test precondition: the game goes on")
        XCTAssertTrue(r.play.show.actor(0)!.greyed && r.play.show.actor(1)!.greyed && r.scene.myActor.greyed)
        var expected = [String?](repeating: nil, count: 8)
        expected[1] = L(.ko).plazaFlagOut
        XCTAssertEqual(r.play.show.verdictTexts, expected, "bot 1's fall is 0.1 s old; bot 0's, mine and the passes are not shown")
    }

    func testOnlyMyPassSaysGoodAndAnyFallSaysOut() async throws {
        let all = perfectBots(until: 20)
        let r = try rig(bots: { b, rounds in
            all(b, rounds).enumerated().map { i, p in b == 0 && i == 1 ? [] : p }
        })
        r.play.start()
        perfect(r, through: 1)
        at(r, r.rounds[0].inputAt + 510)
        var expected = [String?](repeating: nil, count: 8)
        expected[3] = L(.ko).plazaFlagGood
        XCTAssertEqual(r.play.show.verdictTexts, expected, "my pass says good; the bots' passes say nothing")
        at(r, r.rounds[1].deadline + 10)
        expected = [String?](repeating: nil, count: 8)
        expected[0] = L(.ko).plazaFlagOut
        expected[3] = L(.ko).plazaFlagOut
        XCTAssertEqual(r.play.show.verdictTexts, expected, "a bot's fall and mine say out")
    }

    // MARK: a team game

    private func teamRig(players: [String], me: String, zoom: Int = 2) throws -> Rig {
        up = zero
        let art = try XCTUnwrap(PlazaFlagArt(sheet: XCTUnwrap(PlatformPlaza.tileSheet())))
        let map = PlazaMapData.map
        let scene = PlazaScene(map: map, mapImage: PlazaTileArt.plainGrassImage(map), start: map.spawn, zoom: zoom, nickname: "나", stage: PlazaHeadlessStage(size: viewport))
        pinPlazaClock(scene)
        scene.backingOverride = 2
        scene.currentModifiers = { [] }
        scene.canWalk = true
        scene.myActor.setFrames(PlazaCharacterFrames(front: [PlazaFrame(image: solid(24, 30), delay: 0.1)], back: [PlazaFrame(image: solid(24, 30), delay: 0.1)]))
        let tiles = PlazaFlagLayout.seats(players.count)
        let names = players.map { $0 == me ? "나" : "이름-\($0)" }
        place(scene, players.filter { $0 != me }, tiles: Dictionary(uniqueKeysWithValues: zip(players, tiles).map { ($0, $1) }))
        scene.update(1)
        let baseRoot = scene.root.children, baseCamera = scene.stage.camera?.children ?? []
        let play = PlazaFlagPlay.team(seed: seed, players: players, names: names, me: me, scene: scene, art: art,
                                      uptime: { [unowned self] in up }, reduceMotion: false)
        return Rig(scene: scene, play: play, baseRoot: baseRoot, baseCamera: baseCamera, rounds: PlazaFlagRounds.make(seed: seed))
    }

    private func place(_ scene: PlazaScene, _ ids: [String], tiles: [String: TilePoint]) {
        scene.applyMembers(ids.map { PlazaSceneMember(memberID: $0, nickname: "이름-\($0)", isAway: false, tile: tiles[$0], facing: .up, isWalking: false) })
    }

    private func report(_ passed: Int = 0, out: Bool? = nil, presses: Int = 0, side: PlazaFlagSide? = nil) -> PlazaFlagReport {
        PlazaFlagReport(game: "g", passed: passed, out: out, presses: presses, side: side)
    }

    func testMyReportFollowsMyPresses() async throws {
        let r = try teamRig(players: ["a", "me", "c"], me: "me")
        r.play.take(playing: ["a", "c"], reports: [:])
        r.play.start()
        var sent = 0
        r.play.onReport = { sent += 1 }
        XCTAssertEqual(r.play.report(game: "g"), report())
        press(r, 0, 0)
        XCTAssertEqual(r.play.report(game: "g"), report(presses: 1, side: r.rounds[0].flags[0]))
        XCTAssertEqual(sent, 1)
        press(r, 0, 1)
        press(r, 0, 2)
        XCTAssertEqual(r.play.report(game: "g"), report(1, presses: 3, side: r.rounds[0].flags[2]))
        XCTAssertEqual(sent, 3)
        at(r, r.rounds[0].deadline + 10)
        key(r, .blue)
        XCTAssertEqual(sent, 3, "a press outside the window calls nothing")
        XCTAssertEqual(r.play.report(game: "g"), report(1, presses: 3, side: r.rounds[0].flags[2]))
    }

    func testMyLateFallIsInMyReportWithoutAFrame() async throws {
        let r = try teamRig(players: ["a", "me", "c"], me: "me")
        r.play.take(playing: ["a", "c"], reports: [:])
        r.play.start()
        setMs(r.rounds[0].deadline - 1)
        XCTAssertNil(r.play.report(game: "g")?.out)
        setMs(r.rounds[0].deadline)
        let mine = try XCTUnwrap(r.play.report(game: "g"))
        XCTAssertEqual(mine.out, true)
        XCTAssertEqual(mine.passed, 0)
    }

    func testTeammatesFlagsAndFallsComeFromTheirReports() async throws {
        let r = try teamRig(players: ["a", "me", "c"], me: "me")
        r.play.take(playing: ["a", "c"], reports: [:])
        r.play.start()
        let t = r.rounds[0].inputAt
        setMs(t + 200)
        r.play.take(playing: ["a", "c"], reports: ["a": report(presses: 1, side: .white)])
        at(r, t + 250)
        XCTAssertEqual(r.play.show.shown(seat: 0), .white)
        at(r, t + 600)
        XCTAssertNil(r.play.show.shown(seat: 0))
        setMs(t + 700)
        r.play.take(playing: ["a", "c"], reports: ["a": report(presses: 1, side: .white), "c": report(out: true, presses: 1, side: .blue)])
        at(r, t + 750)
        XCTAssertTrue(try XCTUnwrap(r.scene.memberActor("c")).greyed)
        XCTAssertFalse(try XCTUnwrap(r.scene.memberActor("a")).greyed)
        XCTAssertEqual(r.play.show.verdictTexts[2], L(.ko).plazaFlagOut)
        XCTAssertEqual(r.play.hint, L(.ko).plazaFlagStatus(round: 1, remaining: 2))
        XCTAssertNil(r.play.outcome, "a team play finds no end of its own")
    }

    func testATeammateWhoLeftCountsAsGone() async throws {
        let r = try teamRig(players: ["a", "me", "c"], me: "me")
        r.play.take(playing: ["a", "c"], reports: ["c": report(out: true, presses: 1, side: .blue)])
        r.play.start()
        at(r, r.rounds[0].inputAt + 50)
        XCTAssertFalse(r.play.show.stars[2].root.isHidden, "test precondition: the fallen c wears stars")
        XCTAssertEqual(r.play.hint, L(.ko).plazaFlagStatus(round: 1, remaining: 2))
        r.play.take(playing: ["a"], reports: [:])
        at(r, r.rounds[0].inputAt + 100)
        XCTAssertEqual(r.play.hint, L(.ko).plazaFlagStatus(round: 1, remaining: 2))
        XCTAssertTrue(r.play.show.flagSprites[2].blue.isHidden && r.play.show.flagSprites[2].white.isHidden)
        XCTAssertTrue(r.play.show.stars[2].root.isHidden, "no star stays")
        XCTAssertEqual(r.play.show.verdictTexts[2], nil)
        // Not in my scene any more counts the same, though the list still names c.
        r.play.take(playing: ["a", "c"], reports: [:])
        at(r, r.rounds[0].inputAt + 150)
        XCTAssertEqual(r.play.hint, L(.ko).plazaFlagStatus(round: 1, remaining: 3))
        place(r.scene, ["a"], tiles: ["a": PlazaFlagLayout.seats(3)[0]])
        at(r, r.rounds[0].inputAt + 200)
        XCTAssertEqual(r.play.hint, L(.ko).plazaFlagStatus(round: 1, remaining: 2), "no actor: not counted in the people left")
    }

    func testTheSharedEndFreezesFromTheWrittenResults() async throws {
        let r = try teamRig(players: ["a", "me", "c"], me: "me")
        r.play.take(playing: ["a", "c"], reports: [:])
        r.play.start()
        var ended: [String] = [], finished = 0
        r.play.onEnded = { ended.append($0) }
        r.play.onFinished = { finished += 1 }
        let t = r.rounds[2].deadline
        perfect(r, through: 1)
        setMs(r.rounds[0].inputAt + 700)
        r.play.take(playing: ["a", "c"], reports: ["a": report(out: true), "c": report(out: true)])
        at(r, r.rounds[0].inputAt + 750)
        XCTAssertTrue(ended.isEmpty)
        XCTAssertNil(r.play.outcome, "a and c are out on my screen, and the play still has reached no end of its own")
        setMs(t)
        r.play.end(with: [s(2, true), s(4, true), s(1, true)])
        XCTAssertTrue(ended.isEmpty, "applied on the next frame")
        r.scene.update(up)
        XCTAssertEqual(ended, [L(.ko).plazaFlagWinners(["나"])])
        XCTAssertTrue(try XCTUnwrap(r.scene.memberActor("a")).greyed)
        XCTAssertTrue(try XCTUnwrap(r.scene.memberActor("c")).greyed)
        XCTAssertFalse(r.scene.myActor.greyed, "I won, though my result says I fell later")
        at(r, t + 4999)
        XCTAssertEqual(finished, 0)
        at(r, t + 5000)
        at(r, t + 5100)
        XCTAssertEqual(finished, 1)
        XCTAssertEqual(ended.count, 1)
    }

    func testAnEndWithoutResultsStillShowsABanner() async throws {
        let r = try teamRig(players: ["a", "me", "c"], me: "me")
        r.play.take(playing: ["a", "c"], reports: ["a": report(out: true), "c": report(out: true)])
        r.play.start()
        var ended: [String] = []
        r.play.onEnded = { ended.append($0) }
        at(r, r.rounds[0].inputAt + 50)
        r.play.end(with: [])
        at(r, r.rounds[0].inputAt + 100)
        XCTAssertEqual(ended, [L(.ko).plazaGameOverBanner(game: L(.ko).plazaFlagGameName)])
        XCTAssertFalse(try XCTUnwrap(r.scene.memberActor("a")).greyed)
        XCTAssertFalse(try XCTUnwrap(r.scene.memberActor("c")).greyed)
        XCTAssertFalse(r.scene.myActor.greyed)
    }

    func testAWatcherDrawsButTakesNoKeyAndNoView() async throws {
        let view = PlazaFlagLayout.view(players: 2, viewport: viewport)
        let startZoom = view.zoom == 1 ? 2 : 1
        let r = try teamRig(players: ["a", "c"], me: "me", zoom: startZoom)
        XCTAssertNil(r.play.me)
        XCTAssertFalse(r.play.isPlayer)
        r.play.take(playing: ["a", "c"], reports: [:])
        let tile = r.scene.walker.tile
        r.play.start()
        XCTAssertNil(r.scene.keyFilter)
        XCTAssertNil(r.scene.cameraFocus)
        XCTAssertEqual(r.scene.zoom, startZoom)
        XCTAssertNotNil(r.scene.onFrame)
        XCTAssertEqual(r.scene.walker.tile, tile, "test precondition: I am where I was")
        at(r, -500)
        r.scene.handleKeyDown(keyCode: PlazaKeyCode.left, characters: nil, isRepeat: false)
        for i in 1...30 { at(r, -500 + i * 30) }
        r.scene.handleKeyUp(keyCode: PlazaKeyCode.left)
        XCTAssertNotEqual(r.scene.walker.tile, tile, "an arrow walks my walker")
        at(r, r.rounds[0].showAt + r.rounds[0].up / 2)
        XCTAssertEqual(r.play.show.shown(seat: nil), r.rounds[0].flags[0])
        XCTAssertNil(r.play.show.keysText)
        XCTAssertNil(r.play.report(game: "g"))
        XCTAssertNil(r.scene.cameraFocus, "the frames hold no view for a watcher")
        XCTAssertEqual(r.scene.zoom, startZoom)
        r.play.stop()
        XCTAssertNil(r.scene.onFrame)
        XCTAssertEqual(r.scene.zoom, startZoom)
    }
}
