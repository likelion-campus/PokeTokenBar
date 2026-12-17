import Foundation

extension PlazaRace {
    /// What the player sees of the course, in tiles; the countdown before the start, in ms.
    static let viewColumns = 18, viewRows = 11, countdown = 3000
}

/// The obstacle race for one player: the course picture, the hazards, the runner, the camera and the few texts, drawn on a
/// stage that the plaza had. Everything moves by the stage's frames; there is no timer.
///
/// World units are points and a tile is `side`; the camera's scale is 1. The course picture is 18 tiles wide (14 of lane and
/// the forest on both sides), so the lane's column 0 stands at picture column `PlazaRaceArt.margin`.
@MainActor final class PlazaRaceScene: PlazaStageDelegate {
    /// The runner's foot row, in tiles from the top of what is shown: the third row from the bottom of 11.
    private static let footRowFromTop: CGFloat = 8.875
    private static let runnerBox = (width: CGFloat(2), height: CGFloat(1.9))   // tiles
    private static let starsWidth: CGFloat = 1.4                                 // tiles
    private static let goShown = 800                                             // ms
    /// The race's root sits above the plaza's nodes (their z stays below about 25; only the shutter flash, at z 100 on the
    /// camera, is higher and is never shown during a race) yet not huge: node z is a 32-bit float sum, and the actor
    /// orders its parts by steps of 0.0001, which a large z would swallow.
    private static let rootZ: CGFloat = 100
    static let barsZ: CGFloat = 20, textZ: CGFloat = 30
    /// The blackout cover: over the name plates and bubbles (10–12), under the bars and the HUD (20 and up).
    private static let darkZ: CGFloat = 15, darkAlpha: CGFloat = 0.9
    /// The time bomb's burst: over the course's pieces and the effects' texts (3).
    private static let fireworkZ: CGFloat = 4
    /// Hazards stand on this many sheet-picture pixels a tile, as on the ground picture.
    private static let pixelsPerTile = CGFloat(PlazaRaceArt.tile)

    let course: PlazaRaceCourse
    private let art: PlazaRaceArt
    private let stage: any PlazaStage
    private let uptime: () -> TimeInterval
    private let reduceMotion: Bool

    /// Tests set the screen's scale (a headless stage has none).
    var backingOverride: CGFloat?
    /// The modifier keys now. Tests replace it.
    var currentModifiers: () -> PlazaModifiers
    var onAgain: ((_ newCourse: Bool) -> Void)?
    var onExit: (() -> Void)?                  // Esc
    var onCloseRequest: (() -> Void)?          // Cmd+W
    /// Team: my run, at the first frame and whenever tile, facing, stunned, jumping, protected, away or finish change.
    var onRun: ((PlazaRaceRun) -> Void)?
    /// Team: Enter or keypad Enter.
    var onChat: (() -> Void)?
    /// Team: Space or Esc while the final board shows.
    var onCloseResult: (() -> Void)?
    /// Team: my C, V and Space (an item), once each.
    var onSignal: ((PlazaRaceSignal) -> Void)?
    /// The item dice: 0..<100 (S20). Only my PC decides my box, so tests may replace it.
    var drawRoll: () -> Int = { Int.random(in: 0..<100) }
    /// A box's candy bobs once a `period`, rising `height` picture pixels (rework spec §5.1); each column starts `columnPhase` of a period
    /// after the one before it. Reduced motion: no bob.
    static let boxBob: (period: TimeInterval, height: CGFloat) = (1.2, 2)
    static let boxColumnPhase = 0.17
    /// A touched box bursts into one existing plaza picture (the star burst) for this long, in the frame clock.
    static let boxPopShown: TimeInterval = 0.25
    private var bag = PlazaRaceBag()
    var heldItem: PlazaRaceItem? { bag.held }
    /// The last item anyone used, as my screen knows it: `by` nil is me, `at` is the scene's frame clock. The banner draws "who → what".
    private(set) var lastUse: (by: String?, item: PlazaRaceItem, at: TimeInterval)?
    /// The notice the item key leaves when nobody is left to aim at, shown until `until` (the frame clock) as the banner.
    var lastNotice: (text: String, until: TimeInterval)?
    static let noticeShown: TimeInterval = 1
    func giveItemForTesting(_ item: PlazaRaceItem) { bag.held = item }
    func isAirborneForTesting() -> Bool { runner.isAirborne(at: raceMilliseconds) }
    private let mode: PlazaRaceMode
    /// My member id: a signal is aimed at me only when it names it (team; solo has none).
    private let me: String
    private let myColor: PlazaColor
    private let myName: String
    /// Team: the words and pictures of the HUD, the board over the course (if any) and what the texts said at the last frame.
    private var hud: PlazaRaceHUD?
    private var board: PlazaRaceBoard?
    /// When the final board came up (uptime). Space, the jump key, closes it only `PlazaRace.finalBoardSpaceDelay` later, so a jump
    /// pressed as the race ends does not close the results unseen; Esc closes it at once.
    private var finalBoardAt: TimeInterval?
    private(set) var hudTexts = PlazaRaceHUDTexts()
    /// My own first sight of any finish, mine or a rival's, in my run's ms (R13: "N초 남음" counts from it on every PC).
    private var firstFinishMs: Int?
    private(set) var rivals: PlazaRaceRivals!
    /// The tiles from which the finish can be reached, computed once (R10); empty alone.
    /// My effect sprites (bump, name tag, ball), and the pictures every runner's effects share.
    private var myFx: PlazaRaceEffects!
    private var effectArt = PlazaRaceEffectArt()
    private var bumpScale: CGFloat?, namesScale: CGFloat?
    private var throwBall: PlazaImage?
    /// Hits aimed at me that are still in the air: they land at `at` (race ms).
    private var arriving: [(signal: PlazaRaceSignal, at: Int)] = []
    /// The race ms of my last C or V (they share the interval).
    private var lastActionMs: Int?
    /// The other runners as my screen knows them (empty alone).
    var field: PlazaRaceField { rivals.field }
    private var lastReported: PlazaRaceRun?
    private var shown = true
    private var pausedAt: TimeInterval?
    private(set) var updateCount = 0
    private(set) var runner: PlazaRaceRunner

    // The tree: `root` holds the world and the camera; the camera holds the cover, the bars and the texts.
    let root = PlazaNode()
    let camera = PlazaCameraNode()
    let groundSprite: PlazaSprite
    private let cover: PlazaSprite
    private let bars: [PlazaSprite]
    let runnerActor: PlazaActor
    let stars = PlazaRaceStars()
    private(set) var drops: PlazaRaceDrops!
    /// The blackout's four cover sprites, made with the scene in team mode (S11); empty alone.
    private(set) var darkness: [PlazaSprite] = []
    /// A blackout's end, in my race ms (it began on receipt, on my own clock).
    private var darkUntil = Int.min
    /// The time bomb's burst, made with the scene; the last blast of mine it was told of.
    private let fireworkLayer = PlazaFireworkLayer()
    /// The dust a gathered runner (mine or a rival's) leaves.
    private(set) var dust: PlazaRaceDust!
    /// The afterimages that go with the dust.
    private(set) var ghosts: PlazaRaceGhosts!
    /// The burst's sprites showing now (test hook).
    var blastSpritesShown: Int { fireworkLayer.shownCount }
    private var shownBlast: Int?
    private(set) var logSprites: [[PlazaSprite]] = []
    private(set) var ballSprites: [PlazaSprite] = []
    private(set) var wallSprites: [PlazaSprite] = []
    private(set) var doorSprites: [[PlazaSprite]] = []
    private(set) var crateSprites: [PlazaSprite] = []
    /// The boxes as rare candies, made with the scene beside the crates and shown instead of them once the picture is here.
    private(set) var candySprites: [PlazaSprite] = []
    private var candyImage: PlazaImage?
    private var candyTexture: PlazaTexture?
    /// The burst over the box I touched last, and where and when.
    private let popSprite = PlazaSprite(texture: PlazaRaceScene.popTexture, size: .zero)
    private static let popTexture = PlazaTexture(PlazaEmoteArt.impactImage(scale: 2))
    private var pop: (column: Int, row: Int, at: TimeInterval)?
    private let centerText = CameraText(), topText = CameraText(), hintText = CameraText()

    private let logTexture, ballTexture, crateTexture, wallTexture, gateOpenTexture, gateClosedTexture: PlazaTexture
    private let groundTexture: PlazaTexture

    // The time.
    private var startedAt: TimeInterval
    private var lastMs = -PlazaRace.countdown
    private var lastFrame: TimeInterval?
    /// Seconds of frames so far: the runner's animation and the stars turn by it.
    private(set) var clock: TimeInterval = 0

    // What the last layout put where.
    /// The tile's side in points.
    private(set) var side: CGFloat = 0
    /// The 18 × 11 tiles that show, in camera space (origin at the window's middle).
    private(set) var viewRect = CGRect.zero
    /// The first course row that shows, in tiles.
    private(set) var cameraTopRow: CGFloat = 0
    private var staticKey: (size: CGSize, backing: CGFloat)?
    private var worldH: CGFloat = 0, backing: CGFloat = 1

    init(course: PlazaRaceCourse, art: PlazaRaceArt, stage: any PlazaStage, nickname: String, color: PlazaColor,
         uptime: @escaping () -> TimeInterval, reduceMotion: Bool, mode: PlazaRaceMode = .solo, me: String = "") {
        self.mode = mode
        self.me = me
        myColor = color
        myName = nickname
        self.course = course
        self.art = art
        self.stage = stage
        self.uptime = uptime
        self.reduceMotion = reduceMotion
        startedAt = uptime()
        currentModifiers = { [stage] in stage.currentModifiers() }
        switch mode {
        case .solo: runner = PlazaRaceRunner(start: TilePoint(x: PlazaRace.columns / 2, y: course.startRow))
        case .team(_, _, let seat, let players, _): runner = PlazaRaceRunner(start: PlazaRace.startTile(seat: seat, of: players, row: course.startRow))
        }
        runnerActor = PlazaActor(name: nickname, color: color)

        groundTexture = PlazaTexture(art.ground(course))
        logTexture = PlazaTexture(art.log); ballTexture = PlazaTexture(art.ball); crateTexture = PlazaTexture(art.crate)
        wallTexture = PlazaTexture(art.wall)
        gateOpenTexture = PlazaTexture(art.gateOpen); gateClosedTexture = PlazaTexture(art.gateClosed)

        cover = PlazaSprite(color: PlazaScene.forestColor, size: .zero)
        bars = (0..<4).map { _ in
            let bar = PlazaSprite(color: PlazaScene.forestColor, size: .zero)
            bar.anchorPoint = .zero
            bar.zPosition = Self.barsZ
            return bar
        }
        groundSprite = PlazaSprite(texture: groundTexture, size: .zero)

        root.zPosition = Self.rootZ
        groundSprite.anchorPoint = .zero
        groundSprite.zPosition = 0
        root.addChild(groundSprite)
        // One sprite for every piece that can be on the course at once, made now and moved from frame to frame.
        let perWave = (0...3).map { PlazaRaceCourse.logColumns(gap: 3 * $0).count }.max() ?? 0
        let waves = Int((Double(PlazaRace.sectionRows) / PlazaRace.logSpeed * 1000 / Double(PlazaRace.logEvery)).rounded(.up)) + 1
        logSprites = course.logHills.map { _ in (0..<perWave * waves).map { _ in makePiece(logTexture) } }
        ballSprites = course.cannons.map { _ in makePiece(ballTexture) }
        wallSprites = course.gates.map { _ in makePiece(wallTexture) }
        doorSprites = course.gates.map { _ in (0..<3).map { _ in makePiece(gateClosedTexture) } }
        crateSprites = (0..<course.boxRows.count * PlazaRace.boxColumns.count).map { _ in makePiece(crateTexture) }
        candySprites = crateSprites.map { _ in
            let sprite = makePiece(crateTexture)   // a texture until the picture comes; hidden meanwhile
            sprite.isHidden = true
            return sprite
        }
        popSprite.isHidden = true
        root.addChild(popSprite)
        drops = PlazaRaceDrops(world: root, log: logTexture)
        fireworkLayer.root.zPosition = Self.fireworkZ
        fireworkLayer.prewarm()   // no node is made when a bomb goes off
        root.addChild(fireworkLayer.root)
        dust = PlazaRaceDust(world: root, enabled: !reduceMotion)
        ghosts = PlazaRaceGhosts(world: root, enabled: !reduceMotion)
        root.addChild(stars.root)
        root.addChild(camera)
        rivals = PlazaRaceRivals(world: root, camera: camera)
        rivals.onBlast = { [unowned self] foot in burst(atFoot: foot) }
        myFx = PlazaRaceEffects(world: root)
        cover.zPosition = -1
        camera.addChild(cover)   // first: everything else of the race lies over it
        runnerActor.attach(world: root, camera: camera)
        for bar in bars { camera.addChild(bar) }
        for text in [centerText, topText, hintText] {
            text.sprite.zPosition = Self.textZ
            camera.addChild(text.sprite)
        }
        if case .team = mode {
            darkness = (0..<4).map { _ in
                let sprite = PlazaSprite(color: PlazaColor(hex: 0x000000), size: .zero)
                sprite.anchorPoint = .zero
                sprite.zPosition = Self.darkZ
                sprite.alpha = Self.darkAlpha
                sprite.isHidden = true
                camera.addChild(sprite)
                return sprite
            }
            hud = PlazaRaceHUD(camera: camera)
            hud?.setMembers([(me, color)], course: course)
        }
        layout(ms: raceMilliseconds)
    }

    /// The boxes' picture (`PlazaRace.boxPicture`), from now on instead of the crate; nil goes back to the crate.
    func setBoxPicture(_ image: PlazaImage?) {
        candyImage = image
        candyTexture = image.map { PlazaTexture($0) }
        if let candyTexture { for sprite in candySprites { sprite.texture = candyTexture } }
        layout(ms: raceMilliseconds)
    }

    private func makePiece(_ texture: PlazaTexture) -> PlazaSprite {
        let sprite = PlazaSprite(texture: texture, size: .zero)
        sprite.anchorPoint = CGPoint(x: 0.5, y: 0)
        root.addChild(sprite)
        return sprite
    }

    // MARK: the size

    /// The largest side that shows 18 × 11 tiles in `viewport` with a whole number of device pixels per sheet pixel (16 to a tile), at least 1.
    static func tileSide(viewport: CGSize, backing: CGFloat) -> CGFloat {
        let b = max(backing, 1)
        let fit = min(viewport.width * b / CGFloat(PlazaRace.viewColumns), viewport.height * b / CGFloat(PlazaRace.viewRows))
        let pixelsPerSheetPixel = max((fit / 16 + 1e-9).rounded(.down), 1)
        return pixelsPerSheetPixel * 16 / b
    }

    // MARK: the stage

    /// The race's nodes go over the plaza's tree; its camera and delegate become the stage's.
    /// `zero`: the uptime at which the run starts (ms 0); nil: now plus the countdown.
    func takeStage(runningAt zero: TimeInterval? = nil) {
        startedAt = zero.map { $0 - Double(PlazaRace.countdown) / 1000 } ?? uptime()
        lastMs = max(-PlazaRace.countdown, raceMilliseconds)   // a round that began before this scene did is not judged
        lastFrame = nil
        arriving.removeAll()
        drops.clear()
        if root.parent == nil { stage.root.addChild(root) }
        stage.camera = camera   // SpriteKit needs the camera in the tree first
        stage.delegate = self
        layout(ms: raceMilliseconds)
    }

    /// Takes the race's nodes away. The caller gives the stage back (`PlazaScene.takeStage`).
    func leaveStage() { root.removeFromParent() }

    func setCharacter(_ frames: PlazaCharacterFrames) {
        runnerActor.setFrames(frames)
        hud?.setFront(me, frames.front.first?.image)
        layout(ms: raceMilliseconds)
    }

    func releaseAllKeys() { runner.releaseAll() }

    /// Team: the other runners. A rival is made when it first appears and removed when it is gone.
    func setRivals(_ list: [PlazaRaceRival]) {
        rivals.set(list, mode: mode, startRow: course.startRow)
        hud?.setMembers([(me, myColor)] + list.map { ($0.id, $0.color) }, course: course)
    }

    func setRivalFrames(_ id: String, _ frames: PlazaCharacterFrames) {
        rivals.setFrames(id, frames)
        hud?.setFront(id, frames.front.first?.image)
        layout(ms: raceMilliseconds)
    }

    func rivalActor(_ id: String) -> PlazaActor? { rivals.actor(id) }

    /// Team: a runner's line as a bubble over it; `memberID` nil is me. A runner that is not on the course gets none.
    func showChat(memberID: String?, text: String) {
        if let id = memberID { rivals.actor(id)?.showChat(text) } else { runnerActor.showChat(text) }
    }

    /// Team: the result board to draw (nil: none). Only the final board exists now (one round); it shows at any time.
    func setBoard(_ newBoard: PlazaRaceBoard?) {
        if newBoard?.isFinal == true, !finalBoardShown { finalBoardAt = uptime() }
        board = newBoard
        layout(ms: raceMilliseconds)
    }

    private var finalBoardShown: Bool { board?.isFinal == true }
    private var spaceClosesFinalBoard: Bool { finalBoardAt.map { uptime() - $0 >= PlazaRace.finalBoardSpaceDelay } ?? true }
    func rivalStars(_ id: String) -> PlazaRaceStars? { rivals.stars(id) }

    /// False while my window is hidden: the keys are let go and my run says `away` (R18). True: it does not, and judging goes on
    /// from now, so what crossed my tile while hidden is not a hit (review M3).
    func setShown(_ isShown: Bool) {
        guard isShown != shown else { return }
        shown = isShown
        if isShown {
            lastMs = raceMilliseconds
        } else {
            runner.releaseAll()
            arriving.removeAll()   // a throw still in the air when the window hides is dropped (R18)
        }
        report(ms: raceMilliseconds)
    }

    private func report(ms: Int) {
        guard case .team(let game, let round, _, _, _) = mode, let onRun else { return }
        let run = PlazaRaceRun(game: game, round: round, tile: runner.tile, facing: runner.facing,
                               stunned: runner.isStunned(at: ms) ? true : nil,
                               jumping: runner.isAirborne(at: ms) ? true : nil,
                               protected: runner.isProtected(at: ms) ? true : nil,
                               away: shown ? nil : true, finishMs: runner.finishedAt)
        guard run != lastReported else { return }
        lastReported = run
        onRun(run)
    }

    /// ms since the start, negative during the countdown.
    var raceMilliseconds: Int { Int(((uptime() - startedAt) * 1000).rounded()) - PlazaRace.countdown }

    // MARK: frames

    func stageUpdate(_ currentTime: TimeInterval) {
        updateCount &+= 1
        let raw = currentTime - (lastFrame ?? currentTime)
        lastFrame = currentTime
        let dt = raw.isFinite && raw > 0 ? raw : 0
        clock += dt
        if currentModifiers().contains(.command) { runner.releaseAll() }
        let ms = raceMilliseconds
        if shown {
            if let roll = runner.advance(from: lastMs, to: ms, course: course, others: field.blocking, speedUp: field.speedUp(row: runner.tile.y),
                                         rolls: drops.unspent) {
                drops.spend(roll)   // a big log hits a runner once
                if runner.rollKnocked { myFx.showBump(from: clock) }   // none for a log I jumped over
            }
            lastMs = ms
            landArrivals(at: ms)
            if !runner.isGathering(at: ms) { pickUpItem() }   // a box on the landing counts once the slide has ended
        }
        drops.prune(at: ms, rows: course.rows)
        showTimeBomb(at: ms)
        fireworkLayer.advance(by: dt)
        let pose = PlazaPose.choice(facing: runner.facing, isWalking: runner.isMoving, clock: clock)
        runnerActor.animate(by: dt, useBack: pose.useBack)
        rivals.advance(by: dt, course: course, clock: clock)
        layout(ms: ms)
        report(ms: ms)
    }

    func stageDidChangeSize(from old: CGSize) { layout(ms: raceMilliseconds) }

    /// The platform drops key-ups while the stage is paused; a key still "held" afterwards would run the runner by itself. A short
    /// pause is the render watchdog's kick, and a key held through it stays held (review M2).
    func stagePausedChanged(_ paused: Bool) {
        if paused {
            pausedAt = pausedAt ?? uptime()
        } else if let since = pausedAt {
            pausedAt = nil
            if uptime() - since > PlazaRace.shortPause { runner.releaseAll() }
        }
    }

    // MARK: keys

    func stageKeyDown(_ e: PlazaKeyEvent) {
        guard !e.isRepeat else { return }
        let command = e.modifiers.contains(.command)
        if let d = Self.direction(e.keyCode) {
            if !command { runner.press(d) }
            return
        }
        if case .team = mode {
            if !command, finalBoardShown, e.keyCode == PlazaKeyCode.escape || (e.keyCode == PlazaKeyCode.space && spaceClosesFinalBoard) {
                onCloseResult?(); return
            }
            if command { if e.keyCode == PlazaKeyCode.w { onCloseRequest?() } }
            else if e.keyCode == PlazaKeyCode.returnKey || e.keyCode == PlazaKeyCode.keypadEnter { onChat?() }
            else if e.keyCode == PlazaKeyCode.c { pressC() }
            else if e.keyCode == PlazaKeyCode.v { pressV() }
            else if e.keyCode == PlazaKeyCode.space { pressJump() }   // 2026-12-17 the players asked: Space jumps, Z uses the item
            else if e.keyCode == PlazaKeyCode.z { pressItem() }
            return
        }
        switch e.keyCode {
        case PlazaKeyCode.z where !command: pressJump()
        case PlazaKeyCode.w where command: onCloseRequest?()
        case PlazaKeyCode.space where !command: onAgain?(false)
        case PlazaKeyCode.n where !command: onAgain?(true)
        case PlazaKeyCode.escape where !command: onExit?()
        default: break
        }
    }

    func stageKeyUp(keyCode: UInt16) {
        if let d = Self.direction(keyCode) { runner.release(d) }
    }

    private static func direction(_ keyCode: UInt16) -> PlazaDirection? {
        switch keyCode {
        case PlazaKeyCode.left: .left
        case PlazaKeyCode.right: .right
        case PlazaKeyCode.down: .down
        case PlazaKeyCode.up: .up
        default: nil
        }
    }

    // MARK: C, V and the item key

    /// Team: the plaza's season ball (nil: the throw flies unseen).
    func setThrowBall(_ image: PlazaImage?) {
        throwBall = image
        effectArt.ball = image.map { PlazaTexture($0) }
        effectArt.ballSize = .zero
        layout(ms: raceMilliseconds)
    }

    /// A runner's effect sprites: mine for nil.
    func effects(_ id: String?) -> PlazaRaceEffects? { id.map { rivals.effects($0) } ?? myFx }

    /// Whether a move may start now: team, shown, started, not stunned, not finished.
    private func mayAct(_ ms: Int) -> Bool {
        guard case .team = mode, shown, board == nil, ms >= 0, runner.finishedAt == nil, !runner.isStunned(at: ms) else { return false }
        return true
    }

    /// Whether the item key may work now (rework spec §5.4): team, shown, no board, started, not finished. Stunned, swimming or being
    /// gathered make no difference.
    private func mayUseItem(_ ms: Int) -> Bool {
        guard case .team = mode, shown, board == nil, ms >= 0, runner.finishedAt == nil else { return false }
        return true
    }

    private var inSoftGround: Bool { course.isSoft(runner.bodyTile) }

    /// C and V come at most once an interval apart.
    private func actionAllowed(_ ms: Int) -> Bool {
        lastActionMs.map { ms - $0 >= PlazaRace.actionInterval } ?? true
    }

    private func send(_ signal: PlazaRaceSignal, ms: Int) {
        lastActionMs = ms
        onSignal?(signal)
    }

    private func pressC() {
        let ms = raceMilliseconds
        guard mayAct(ms), actionAllowed(ms), case .team(let game, let round, _, _, let stage) = mode else { return }
        let me = runner.bodyTile
        if inSoftGround {
            guard let pull = PlazaRaceMoves.pull(game: game, round: round, me: me, facing: runner.facing, field: field, course: course, ms: ms)
            else { return }
            runnerActor.lunge(toward: pull.signal.direction ?? runner.facing)
            if let back = pull.stepBack { runner.stepBack(back) }
            rivals.effects(pull.signal.target ?? "")?.showBump(from: clock)
            send(pull.signal, ms: ms)
        } else {
            guard let signal = PlazaRaceMoves.tackle(game: game, round: round, me: me, facing: runner.facing, stage: stage, field: field) else { return }
            runnerActor.lunge(toward: signal.direction ?? runner.facing)
            rivals.effects(signal.target ?? "")?.showBump(from: clock)
            send(signal, ms: ms)
        }
    }

    private func pressV() {
        let ms = raceMilliseconds
        guard mayAct(ms), actionAllowed(ms), !inSoftGround, case .team(let game, let round, _, _, let stage) = mode,
              let throwing = PlazaRaceMoves.throwBall(game: game, round: round, me: runner.bodyTile, facing: runner.facing, stage: stage,
                                                      field: field, course: course, ms: ms) else { return }
        let flight = Double(throwing.shot.frames) * PlazaSnowball.frameDuration
        runnerActor.lunge(toward: throwing.shot.direction)
        myFx.launch(from: throwing.shot.from, to: throwing.shot.endTile, duration: flight, at: clock)
        if let signal = throwing.signal {
            rivals.effects(signal.target ?? "")?.showBump(from: clock + flight)
            send(signal, ms: ms)
        } else {
            lastActionMs = ms
        }
    }

    /// Space in a team race, Z in a solo run (where Space starts again): jump. Works from my start to my finish, in the water or not;
    /// a board or a hidden window stops it.
    private func pressJump() {
        let ms = raceMilliseconds
        guard shown, board == nil, ms >= 0, runner.jump(at: ms) else { return }
        runnerActor.jump()
    }

    /// A box under my body: its whole row goes from my screen with a burst at the box, and I get an item when I hold none (rework spec §5.1).
    private func pickUpItem() {
        guard case .team = mode else { return }
        let before = bag.consumed.count
        let item = bag.step(on: runner.bodyTile, course: course, pick: {
            PlazaRaceItem.draw(PlazaRaceItem.place(row: runner.tile.y, field: field), roll: drawRoll())
        })
        guard bag.consumed.count != before else { return }
        pop = (runner.bodyTile.x, runner.bodyTile.y, clock)
        if let item { myFx.showPicked(item, from: clock) }
    }

    /// The boxes: gone rows hidden, the rest as crates or, with the picture, bobbing candies; the burst over the box touched last.
    private func placeBoxes(s: CGFloat, laneX: (CGFloat) -> CGFloat) {
        let n = PlazaRace.boxColumns.count
        let height = Self.boxBob.height * s / Self.pixelsPerTile
        for (i, row) in course.boxRows.enumerated() {
            let gone = bag.consumed.contains(row)
            for (j, column) in PlazaRace.boxColumns.enumerated() {
                let crate = crateSprites[i * n + j], candy = candySprites[i * n + j]
                crate.isHidden = gone || candyImage != nil
                guard let image = candyImage else { candy.isHidden = true; continue }
                guard !gone else { candy.isHidden = true; continue }
                let phase = clock / Self.boxBob.period + Double(j) * Self.boxColumnPhase
                let lift = reduceMotion ? 0 : height * CGFloat(0.5 + 0.5 * sin(2 * Double.pi * phase))
                stand(candy, centerX: laneX(CGFloat(column) + 0.5), baseY: CGFloat(row + 1) * s - 2 * s / Self.pixelsPerTile - lift,
                      size: CGSize(width: 2 * CGFloat(image.width) * s / Self.pixelsPerTile, height: 2 * CGFloat(image.height) * s / Self.pixelsPerTile))
            }
        }
        guard let pop, clock < pop.at + Self.boxPopShown else { popSprite.isHidden = true; return }
        let size = PlazaEmoteArt.impactSize, w = 0.8 * s
        stand(popSprite, centerX: laneX(CGFloat(pop.column) + 0.5), baseY: CGFloat(pop.row + 1) * s - 0.2 * s,
              extraZ: 0.001, size: CGSize(width: w, height: w * size.height / size.width))
    }

    /// The item key (Z) uses the held item, always: it goes to every rival still running, or says nobody is left and keeps the
    /// item. The big log always goes (rework spec §5.4).
    func pressItem() {
        let ms = raceMilliseconds
        guard mayUseItem(ms), let item = bag.held, case .team(let game, let round, _, _, _) = mode else { return }
        switch PlazaRaceItems.use(item, game: game, round: round, me: runner.tile, field: field) {
        case .nobody:
            lastNotice = (L(.ko).plazaRaceNobodyLeft, clock + Self.noticeShown)
        case .send(let signal):
            if item == .bigLog { drops.add(PlazaRaceHazards.bigLog(from: signal.tile, at: ms), mine: true) }
            bag.held = nil
            lastUse = (nil, item, clock)
            lastUseLook = (myName, myColor)
            drawOnRivals(item, signal)   // I never receive my own broadcast
            onSignal?(signal)
        }
    }

    /// A teammate's item. The big log only starts rolling on my clock; the others act on me only when they name me and I run. Items ignore
    /// my protection (spec §5.3).
    private func receiveItem(_ signal: PlazaRaceSignal, _ item: PlazaRaceItem, from sender: String, ms: Int) {
        lastUse = (sender, item, clock)
        lastUseLook = rivals.look(sender)
        if item == .bigLog {
            drops.add(PlazaRaceHazards.bigLog(from: signal.tile, at: ms), mine: false)
            return
        }
        drawOnRivals(item, signal)
        let aimedAtMe = ms >= 0 && runner.finishedAt == nil && signal.targets?.contains(me) == true
        switch item {
        case .timeBomb where aimedAtMe: runner.bombed(at: ms)
        case .slow where aimedAtMe: runner.slowed(at: ms)
        case .blackout where aimedAtMe: darkUntil = ms + PlazaRace.blackoutTime
        case .gather where aimedAtMe:
            // A user on the finish rows has no landing for me (a runner that has not finished never sends one): nothing happens.
            if let landing = PlazaRaceItems.landings(course: course, user: signal.tile, targets: signal.targets ?? [])[me] {
                runner.gathered(to: landing, at: ms)
            }
        default: break
        }
    }

    /// What an item does to the rivals it names, drawn on my screen only: the victim's own PC judges it. Used for a signal I hear and for my own.
    private func drawOnRivals(_ item: PlazaRaceItem, _ signal: PlazaRaceSignal) {
        guard let targets = signal.targets else { return }
        let known = targets.filter { rivals.has($0) }
        switch item {
        case .timeBomb:
            for id in known { rivals.bomb(id, at: clock) }
        case .slow:
            for id in known { rivals.slow(id, until: clock + Double(PlazaRace.slowTime) / 1000) }
        case .gather:
            let landings = PlazaRaceItems.landings(course: course, user: signal.tile, targets: targets)
            for id in known { if let landing = landings[id] { rivals.gather(id, to: landing, clock: clock) } }
        case .bigLog, .blackout:
            break
        }
    }

    /// One burst at a foot (tile units).
    private func burst(atFoot foot: CGPoint) {
        let margin = CGFloat(PlazaRaceArt.margin)
        let centre = CGPoint(x: (margin + foot.x) * side, y: worldH - (foot.y - 0.95) * side)
        fireworkLayer.launch(PlazaFireworks.blast, at: centre, rise: 0, owner: PlazaScene.blastOwner, immediate: true)
    }

    /// My time bomb: the bomb over my head while the fuse ticks (urgent in the last second), and at the blast the spin, the soot and one burst.
    private func showTimeBomb(at ms: Int) {
        let fuse = runner.bombFuseEnd
        runnerActor.setBomb(fuse != nil, urgent: fuse.map { $0 - ms <= PlazaRace.timeBombUrgent } ?? false)
        guard runner.blastedAt != shownBlast else { return }
        shownBlast = runner.blastedAt
        // A fuse that ended while my window was hidden goes off with no stun left: nothing to show.
        guard runner.isStunned(at: ms) else { return }
        runnerActor.blast()
        burst(atFoot: runner.foot)
    }

    /// Team: a teammate's move. One aimed at me (`signal.target == me`) is judged here (a hit when it arrives); one aimed at a known
    /// rival is only drawn; one aimed at anyone else only makes the sender lunge. An item is judged by `receiveItem`. Moves of another
    /// game or round do nothing, and so does anything heard while my window is hidden.
    func receive(_ signal: PlazaRaceSignal, from sender: String) {
        guard case .team(let game, let round, _, _, _) = mode, signal.game == game, signal.round == round, shown else { return }
        let ms = raceMilliseconds
        if let item = signal.action.item {
            if sender != me { receiveItem(signal, item, from: sender, ms: ms) }
            return
        }
        guard let target = signal.target, target != sender else { return }
        let known = field.rivals
        let from = known.first { $0.id == sender }
        rivals.actor(sender)?.lunge(toward: signal.direction ?? .up)
        let victim = known.first { $0.id == target }
        guard victim != nil || target == me else { return }
        let flight = PlazaRaceMoves.flightMs(signal, to: victim?.drawn ?? runner.bodyTile)
        /// A move aimed at me, judged now: whether it took effect.
        func judged() -> Bool {
            PlazaRaceMoves.receive(signal, by: &runner, sender: (from.map { [$0.drawn, $0.tile] } ?? []) + [signal.tile],
                                   course: course, ms: ms) != nil
        }
        switch signal.action {
        case .tackle, .pull:
            if let victim {
                rivals.effects(victim.id)?.showBump(from: clock)
            } else if judged() {
                myFx.showBump(from: clock)
            }
        case .bigLog, .timeBomb, .gather, .slow, .blackout:
            break   // handled above
        case .hit:
            let end = victim?.drawn ?? runner.bodyTile
            rivals.effects(sender)?.launch(from: signal.tile, to: end, duration: Double(flight) / 1000, at: clock)
            if let victim {
                rivals.effects(victim.id)?.showBump(from: clock + Double(flight) / 1000)
            } else {
                arriving.append((signal, ms + flight))
            }
        }
    }

    /// Lands the hits whose time has come (they have flown for `flightMs`).
    private func landArrivals(at ms: Int) {
        guard !arriving.isEmpty else { return }
        let due = arriving.filter { $0.at <= ms }
        arriving.removeAll { $0.at <= ms }
        for hit in due where PlazaRaceMoves.land(hit.signal, on: &runner, course: course, ms: ms) != nil {
            myFx.showBump(from: clock)
        }
    }

    // MARK: texts

    /// What the texts say at `ms`: a number or "go" in the middle (three times as large), the running time at the top, and at the finish
    /// the time in the middle with the keys under it.
    static func texts(ms: Int, finishedAt: Int?) -> (center: (text: String, scale: CGFloat)?, top: String?, hint: String?) {
        let l = L(.ko)
        if let done = finishedAt {
            return ((l.plazaRaceFinished(time: clockText(done, tenths: true)), 2), nil, l.plazaRaceHint)
        }
        let top = clockText(max(ms, 0), tenths: false)
        if ms < 0 { return ((String((-ms + 999) / 1000), 3), top, nil) }
        if ms < goShown { return ((l.plazaRaceGo, 3), top, nil) }
        return (nil, top, nil)
    }

    /// Team: what the HUD says. `rank` is "지금 N등" (mine now); `finishRank` is mine among the finishers; `firstFinishMs` is this scene's own first
    /// sight of a finish in my run's ms. The final board shows over the course at any time, and then nothing else does. `banner` is who used
    /// what (or the nobody-left notice) while it shows.
    static func teamTexts(ms: Int, finishedAt: Int?, finishRank: Int?, rank: Int, firstFinishMs: Int?, board: PlazaRaceBoard?,
                          item: PlazaRaceItem? = nil, banner: PlazaRaceBanner? = nil) -> PlazaRaceHUDTexts {
        let l = L(.ko)
        if let board { return PlazaRaceHUDTexts(board: board) }
        let time: String
        if let first = firstFinishMs {
            let end = min(first + Int(PlazaRace.afterFirstFinish * 1000), Int(PlazaRace.roundSeconds * 1000))
            time = l.plazaRaceLeft(seconds: max((end - ms + 999) / 1000, 0))
        } else {
            time = l.plazaRaceClock(time: clockText(max(ms, 0), tenths: false))
        }
        if let done = finishedAt {
            return PlazaRaceHUDTexts(top: time, center: l.plazaRaceFinishRank(finishRank ?? rank), sub: clockText(done, tenths: true), banner: banner)
        }
        var texts = PlazaRaceHUDTexts(top: time, rank: l.plazaRaceRankNow(rank), hint: item.map { l.plazaRaceItemHint(l.plazaRaceItemName($0)) } ?? l.plazaRaceTeamHint, banner: banner)
        if ms < 0 { texts.center = String((-ms + 999) / 1000) } else if ms < goShown { texts.center = l.plazaRaceGo }
        return texts
    }

    /// "0:23", or "0:31.2" with tenths; the time is cut, not rounded.
    nonisolated static func clockText(_ ms: Int, tenths: Bool) -> String {
        let seconds = ms / 1000
        let s = seconds % 60
        return "\(seconds / 60):\(s < 10 ? "0" : "")\(s)" + (tenths ? ".\(ms / 100 % 10)" : "")
    }

    /// What the three text sprites show now (test hook).
    var shownTexts: (center: String?, top: String?, hint: String?) { (centerText.shown, topText.shown, hintText.shown) }
    /// Test hooks: where the team HUD put its texts, pills, bar and progress markers (camera space).
    var hudTextFrames: [CGRect] { hud?.textFrames ?? [] }
    /// The banner's visible texts' frames and sprites (test hooks).
    var bannerFrames: [CGRect] { hud?.bannerFrames ?? [] }
    var bannerSprites: [PlazaSprite] { hud?.bannerSprites ?? [] }
    var hudPillFrames: [CGRect] { hud?.pillFrames ?? [] }
    var hudBarFrame: CGRect { hud?.barPillFrame ?? .zero }
    var progressMarkers: [String: CGRect] { hud?.markerFrames ?? [:] }
    /// How many text pictures were drawn so far.
    var textBuilds: Int { centerText.builds + topText.builds + hintText.builds }

    // MARK: layout

    private func layout(ms: Int) {
        let size = stage.size
        let backing = max(backingOverride ?? stage.backingScale ?? 2, 1)
        let s = Self.tileSide(viewport: size, backing: backing)
        side = s
        let rows = CGFloat(course.rows), worldH = rows * s
        self.worldH = worldH
        self.backing = backing
        let margin = CGFloat(PlazaRaceArt.margin)
        func snap(_ v: CGFloat) -> CGFloat { (v * backing).rounded() / backing }
        func laneX(_ column: CGFloat) -> CGFloat { (margin + column) * s }

        // The camera: all 18 columns; the runner's foot row stays on the third row from the bottom, clamped to the course.
        let viewW = CGFloat(PlazaRace.viewColumns) * s, viewH = CGFloat(PlazaRace.viewRows) * s
        let left = snap((size.width - viewW) / 2), bottom = snap((size.height - viewH) / 2)   // from the window's bottom left
        let foot = runner.foot
        trackFirstFinish(ms: ms)
        // After my finish the camera goes on with the rival nearest the finish that still runs (nobody: with me).
        let lens = runner.finishedAt != nil ? rivals.leadingFootRow() ?? CGFloat(foot.y) : CGFloat(foot.y)
        cameraTopRow = min(max(lens - Self.footRowFromTop, 0), rows - CGFloat(PlazaRace.viewRows))
        let worldBottom = snap(worldH - (cameraTopRow + CGFloat(PlazaRace.viewRows)) * s)   // scene y of the shown rectangle's bottom
        camera.position = CGPoint(x: size.width / 2 - left, y: worldBottom - (bottom - size.height / 2))
        viewRect = CGRect(x: left - size.width / 2, y: bottom - size.height / 2, width: viewW, height: viewH)

        if staticKey?.size != size || staticKey?.backing != backing {
            staticKey = (size, backing)
            placeStatic(size: size, worldH: worldH, s: s, laneX: laneX)
        }

        placeBoxes(s: s, laneX: laneX)

        // The moving pieces, as they are at `pieceMs` (before the start: at 0).
        let pieceMs = max(ms, 0)
        for (h, hill) in course.logHills.enumerated() {
            var used = 0
            for row in PlazaRaceHazards.logs(hill, at: pieceMs) {
                for first in PlazaRaceCourse.logColumns(gap: row.gap) where used < logSprites[h].count {
                    let height = CGFloat(art.log.height) * s / Self.pixelsPerTile
                    stand(logSprites[h][used], centerX: laneX(CGFloat(first) + 1.5), baseY: CGFloat(row.y) * s + height / 2, image: art.log)
                    used += 1
                }
            }
            for sprite in logSprites[h][used...] { sprite.isHidden = true }
        }
        for (i, cannon) in course.cannons.enumerated() {
            guard let x = PlazaRaceHazards.ball(cannon, at: pieceMs) else { ballSprites[i].isHidden = true; continue }
            let height = CGFloat(art.ball.height) * s / Self.pixelsPerTile
            stand(ballSprites[i], centerX: laneX(CGFloat(x)), baseY: (CGFloat(cannon.tile.y) + 0.5) * s + height / 2, image: art.ball)
        }
        for (i, gate) in course.gates.enumerated() {
            let open = PlazaRaceHazards.openDoors(gate, at: pieceMs)
            let wobble = !reduceMotion && PlazaRaceHazards.doorsAboutToChange(gate, at: pieceMs)
            let shake: CGFloat = wobble ? (pieceMs / 40 % 2 == 0 ? 1 : -1) / backing : 0   // one device pixel, left and right
            let depth = (CGFloat(gate.row) + 0.5) * s   // the middle of the row: a runner in the doorway is in front
            for door in 0..<3 {
                let sprite = doorSprites[i][door]
                let image = open.contains(door) ? art.gateOpen : art.gateClosed
                sprite.texture = open.contains(door) ? gateOpenTexture : gateClosedTexture
                let centre = laneX(CGFloat(PlazaRaceCourse.doorColumns(door).lowerBound) + 1.5)
                stand(sprite, centerX: centre + shake, baseY: (CGFloat(gate.row) + 1) * s + 6 * s / Self.pixelsPerTile, depthY: depth, extraZ: 0.0001, image: image)
            }
        }

        drops.place(at: pieceMs, rows: course.rows, standLog: { sprite, column, y in
            let height = CGFloat(art.log.height) * s / Self.pixelsPerTile
            stand(sprite, centerX: laneX(CGFloat(column) + 1.5), baseY: CGFloat(y) * s + height / 2, image: art.log)
        })

        // The runner.
        runnerActor.fitted = CGSize(width: Self.runnerBox.width * s, height: Self.runnerBox.height * s)
        let pose = PlazaPose.choice(facing: runner.facing, isWalking: runner.isMoving, clock: clock)
        let swimming = !runner.isGathering(at: ms) && runner.isSwimming(course)   // not on a slide toward water (the rivals' drawn tile)
        let water = swimming ? waterRect(around: runner.bodyTile, s: s, worldH: worldH, margin: margin) : nil
        runnerActor.showsSwimRing = water != nil
        let sink = swimming && runnerActor.fullSpriteHeight > 0 ? PlazaPond.swimSink(spriteHeight: runnerActor.fullSpriteHeight) : 0
        // Protected: drawn at 40 % for half of every 400 ms (all the time when motion is reduced).
        let dim = runner.isProtected(at: ms) && (reduceMotion || ms % 400 < 200)
        let context = PlazaActorContext(worldHeight: worldH, cameraPosition: camera.position, zoom: 1, backing: backing, viewport: size)
        runnerActor.place(foot: CGPoint(x: laneX(CGFloat(foot.x)), y: CGFloat(foot.y) * s), pose: pose, in: context,
                          concealment: dim ? 1 : 0, isMe: true, swimSink: sink, waterRect: water)
        if runner.isStunned(at: ms) || runner.isSlowed(at: ms) {
            let top = runnerActor.visibleSpriteHeight > 0 ? runnerActor.visibleSpriteHeight : Self.runnerBox.height * s
            stars.place(head: CGPoint(x: runnerActor.characterX, y: runnerActor.characterY + top), width: Self.starsWidth * s,
                        z: runnerActor.characterZ, clock: clock, spins: !reduceMotion)
        } else {
            stars.hide()
        }

        if case .team = mode {
            refreshEffectArt(unit: s / 32, backing: backing)
            myFx.place(clock: clock, foot: runner.foot, art: effectArt,
                       plateTop: max(runnerActor.namePlateTop, runnerActor.emoteFrame?.maxY ?? 0) + camera.position.y, point: { CGPoint(x: (margin + $0.x) * s, y: worldH - $0.y * s) })
        }
        rivals.place(course: course, side: s, margin: margin, worldH: worldH, ms: ms, clock: clock, reduceMotion: reduceMotion, context: context,
                     box: CGSize(width: Self.runnerBox.width, height: Self.runnerBox.height), starsWidth: Self.starsWidth, effectArt: effectArt,
                     waterRect: { [self] in waterRect(around: $0, s: s, worldH: worldH, margin: margin) })

        var sliding = rivals.slidingFeet()
        if runner.isGathering(at: ms) && ms >= 0 { sliding[""] = runner.foot }
        dust.update(feet: sliding, clock: clock)
        dust.place(clock: clock, side: s, rows: rows, point: { CGPoint(x: (margin + $0.x) * s, y: worldH - $0.y * s) })
        ghosts.update(feet: sliding, clock: clock)
        var looks: [String: (texture: PlazaTexture, size: CGSize, flipped: Bool, position: CGPoint, z: CGFloat)] = [:]
        for id in sliding.keys { if let look = (id.isEmpty ? runnerActor : rivals.actor(id))?.characterLook { looks[id] = look } }
        ghosts.place(clock: clock, looks: looks, point: { CGPoint(x: (margin + $0.x) * s, y: worldH - $0.y * s) })

        placeDarkness(ms: ms, s: s, margin: margin)
        placeTexts(ms: ms, s: s, backing: backing, size: size)
    }

    /// Whether the blackout covers my screen now: it began, I have not finished.
    var isDark: Bool { raceMilliseconds < darkUntil && runner.finishedAt == nil }
    /// The visible cover sprites' rectangles, camera space (test hook).
    var darknessFrames: [CGRect] { darkness.filter { !$0.isHidden }.map { CGRect(origin: $0.position, size: $0.size) } }

    /// The cover is the view without a 7×7-tile square centred on the middle of my tile (the foot is 0.375 tile below it): four
    /// rectangles, the full-width strips above and below and the two sides between them.
    private func placeDarkness(ms: Int, s: CGFloat, margin: CGFloat) {
        guard !darkness.isEmpty else { return }
        guard ms < darkUntil && runner.finishedAt == nil else {
            for sprite in darkness { sprite.isHidden = true }
            return
        }
        let foot = runner.foot, r = viewRect, reach = (CGFloat(PlazaRace.blackoutReach) + 0.5) * s
        let cx = (margin + CGFloat(foot.x)) * s - camera.position.x
        let cy = worldH - (CGFloat(foot.y) - 0.375) * s - camera.position.y
        let clear = CGRect(x: cx - reach, y: cy - reach, width: 2 * reach, height: 2 * reach).intersection(r)
        let hole = clear.isNull ? CGRect(x: r.midX, y: r.midY, width: 0, height: 0) : clear
        let boxes = [CGRect(x: r.minX, y: r.minY, width: r.width, height: hole.minY - r.minY),
                     CGRect(x: r.minX, y: hole.maxY, width: r.width, height: r.maxY - hole.maxY),
                     CGRect(x: r.minX, y: hole.minY, width: hole.minX - r.minX, height: hole.height),
                     CGRect(x: hole.maxX, y: hole.minY, width: r.maxX - hole.maxX, height: hole.height)]
        for (sprite, box) in zip(darkness, boxes) {
            sprite.isHidden = box.width <= 0 || box.height <= 0
            sprite.size = CGSize(width: max(box.width, 0), height: max(box.height, 0))
            sprite.position = box.origin
        }
    }

    /// The "퍽!" picture and the ball's size follow the tile; the text is drawn again only when the scale changes.
    private func refreshEffectArt(unit: CGFloat, backing: CGFloat) {
        let scale = backing * unit
        if bumpScale != scale {
            bumpScale = scale
            if let image = PlazaNamePlate.image(text: L(.ko).plazaRaceBump, color: PlazaColor(hex: 0xFFFFFF), scale: scale) {
                effectArt.bump = PlazaTexture(image)
                effectArt.bumpSize = CGSize(width: CGFloat(image.width) / backing, height: CGFloat(image.height) / backing)
            } else {
                effectArt.bump = nil
            }
        }
        if namesScale != scale {
            namesScale = scale
            effectArt.names = [:]
            for item in PlazaRaceItem.allCases {
                if let image = PlazaNamePlate.image(text: L(.ko).plazaRaceItemName(item), color: PlazaColor(hex: 0xFFFFFF), scale: scale) {
                    effectArt.names[item] = (PlazaTexture(image), CGSize(width: CGFloat(image.width) / backing, height: CGFloat(image.height) / backing))
                }
            }
        }
        if let ball = throwBall {
            let w = 0.45 * side
            effectArt.ballSize = CGSize(width: w, height: w * CGFloat(ball.height) / CGFloat(max(ball.width, 1)))
        }
    }

    /// A picture standing on its bottom middle at `baseY` (world, down), a picture pixel being 1/32 of a tile and its left edge on the
    /// device pixel grid. Nearer (lower) things cover farther ones: z follows `depthY`, the base unless said otherwise.
    private func stand(_ sprite: PlazaSprite, centerX: CGFloat, baseY: CGFloat, depthY: CGFloat? = nil, extraZ: CGFloat = 0, image: PlazaImage) {
        stand(sprite, centerX: centerX, baseY: baseY, depthY: depthY, extraZ: extraZ,
              size: CGSize(width: CGFloat(image.width) * side / Self.pixelsPerTile, height: CGFloat(image.height) * side / Self.pixelsPerTile))
    }

    private func stand(_ sprite: PlazaSprite, centerX: CGFloat, baseY: CGFloat, depthY: CGFloat? = nil, extraZ: CGFloat = 0, size pictureSize: CGSize) {
        sprite.size = pictureSize
        sprite.position = CGPoint(x: PlazaPixelSnap.centerX(footX: centerX, width: pictureSize.width, backing: backing, zoom: 1),
                                  y: ((worldH - baseY) * backing).rounded() / backing)
        sprite.zPosition = 1 + (depthY ?? baseY) / worldH + extraZ
        sprite.isHidden = false
    }

    /// What depends on the window and the tile, not on the time: the ground, the cover, the bars, the walls and the crates.
    private func placeStatic(size: CGSize, worldH: CGFloat, s: CGFloat, laneX: (CGFloat) -> CGFloat) {
        groundSprite.size = CGSize(width: CGFloat(PlazaRace.viewColumns) * s, height: worldH)
        groundSprite.position = .zero
        cover.size = size
        cover.position = .zero
        let r = viewRect, half = CGPoint(x: size.width / 2, y: size.height / 2)
        // Left and right of the rectangle, full height; below and above it, between those two.
        let boxes = [CGRect(x: -half.x, y: -half.y, width: r.minX + half.x, height: size.height),
                     CGRect(x: r.maxX, y: -half.y, width: half.x - r.maxX, height: size.height),
                     CGRect(x: r.minX, y: -half.y, width: r.width, height: r.minY + half.y),
                     CGRect(x: r.minX, y: r.maxY, width: r.width, height: half.y - r.maxY)]
        for (bar, box) in zip(bars, boxes) {
            bar.isHidden = box.width <= 0 || box.height <= 0
            bar.size = CGSize(width: max(box.width, 0), height: max(box.height, 0))
            bar.position = box.origin
        }
        for (i, gate) in course.gates.enumerated() {
            stand(wallSprites[i], centerX: laneX(CGFloat(PlazaRace.columns) / 2), baseY: (CGFloat(gate.row) + 1) * s,
                  depthY: (CGFloat(gate.row) + 0.5) * s, image: art.wall)
        }
        var crate = 0
        for row in course.boxRows {
            for column in PlazaRace.boxColumns {
                stand(crateSprites[crate], centerX: laneX(CGFloat(column) + 0.5), baseY: CGFloat(row + 1) * s - 2 * s / Self.pixelsPerTile, image: art.crate)
                crate += 1
            }
        }
    }

    /// The four-row, full-lane water the tile is in (scene coordinates, y up); nil on anything but water (a pit).
    private func waterRect(around t: TilePoint, s: CGFloat, worldH: CGFloat, margin: CGFloat) -> CGRect? {
        guard course.floor(at: t) == .water else { return nil }
        var first = t.y, last = t.y
        while course.floor(at: TilePoint(x: t.x, y: first - 1)) == .water { first -= 1 }
        while course.floor(at: TilePoint(x: t.x, y: last + 1)) == .water { last += 1 }
        return CGRect(x: margin * s, y: worldH - CGFloat(last + 1) * s, width: CGFloat(PlazaRace.columns) * s, height: CGFloat(last - first + 1) * s)
    }

    /// The first finish this scene sees, mine or a rival's, in my run's ms.
    private func trackFirstFinish(ms: Int) {
        guard case .team = mode, firstFinishMs == nil else { return }
        if let mine = runner.finishedAt {
            firstFinishMs = mine
        } else if rivals.field.rivals.contains(where: { $0.finishMs != nil }) {
            firstFinishMs = max(ms, 0)
        }
    }

    /// How long "who → what" shows; the nobody-left notice shows `noticeShown`. The newer of the two replaces the older.
    static let bannerShown: TimeInterval = 2
    /// The sender's name and colour, taken when its item arrived, so a rival that goes before the banner ends still shows it.
    private var lastUseLook: (name: String, color: PlazaColor)?

    private func currentBanner() -> PlazaRaceBanner? {
        var shown: (at: TimeInterval, banner: PlazaRaceBanner)?
        if let use = lastUse, clock < use.at + Self.bannerShown {
            if let who = lastUseLook { shown = (use.at, .used(name: who.name, color: who.color, item: use.item)) }
        }
        if let notice = lastNotice, clock < notice.until, notice.until - Self.noticeShown >= (shown?.at ?? -.infinity) { shown = (0, .nobody) }
        return shown?.banner
    }

    private func placeTeamHUD(ms: Int, s: CGFloat, backing: CGFloat, size: CGSize) {
        guard let hud else { return }
        let finish = runner.finishedAt
        let field = self.field
        guard case .team = mode else { return }
        hudTexts = Self.teamTexts(ms: ms, finishedAt: finish, finishRank: finish.map { field.finishRank(ms: $0) },
                                  rank: field.rank(row: runner.tile.y), firstFinishMs: firstFinishMs, board: board, item: bag.held, banner: currentBanner())
        var rows = Dictionary(uniqueKeysWithValues: field.rivals.map { ($0.id, $0.finishMs == nil ? $0.tile.y : 0) })
        rows[me] = finish == nil ? runner.tile.y : 0
        hud.layout(hudTexts, view: viewRect, side: s, backing: backing, size: size, course: course, rows: rows, mine: me)
    }

    private func placeTexts(ms: Int, s: CGFloat, backing: CGFloat, size: CGSize) {
        if case .team = mode { placeTeamHUD(ms: ms, s: s, backing: backing, size: size); return }
        let texts = Self.texts(ms: ms, finishedAt: runner.finishedAt)
        let unit = s / 32   // the text grows with the tile (15 pt at the smallest window)
        let white = PlazaColor(hex: 0xFFFFFF), gold = PlazaColor(hex: 0xFFE14D)
        let centerScale = texts.center?.scale ?? 1
        centerText.show(texts.center?.text, color: runner.finishedAt == nil ? gold : white, scale: backing * unit * centerScale, backing: backing)
        topText.show(texts.top, color: white, scale: backing * unit, backing: backing)
        hintText.show(texts.hint, color: white, scale: backing * unit, backing: backing)
        let r = viewRect
        let finished = runner.finishedAt != nil
        // At the finish the runner's name stands about at the middle, so the time and the keys go above it.
        put(centerText.sprite, at: CGPoint(x: r.midX, y: finished ? r.midY + 1.4 * s : r.midY), backing: backing, size: size)
        put(topText.sprite, at: CGPoint(x: r.midX, y: r.maxY - 0.7 * s), backing: backing, size: size)
        put(hintText.sprite, at: CGPoint(x: r.midX, y: r.midY + 0.45 * s), backing: backing, size: size)
    }

    private func put(_ sprite: PlazaSprite, at p: CGPoint, backing: CGFloat, size: CGSize) {
        PlazaRaceHUD.put(sprite, at: p, backing: backing, size: size)
    }
}
