import Foundation

/// One seat of the flag game: a figure on a tile. A `.bot` owns its actor (the show attaches and places it); `.me` is the plaza's own
/// actor and `.teammate` is looked up by member id every frame (the plaza rebuilds that actor when the member leaves and returns).
struct PlazaFlagSeat {
    enum Kind { case me, teammate, bot(PlazaActor, presses: [[PlazaFlagPress]]) }
    let id: String
    let name: String
    let tile: TilePoint
    let kind: Kind
    var facing: PlazaDirection = .up
}

/// What the game wants on screen at one moment; `PlazaFlagShow.show` draws exactly this.
struct PlazaFlagFrame: Equatable {
    var caller: PlazaFlagSide? = nil
    var raised: [PlazaFlagSide?] = []           // per seat
    var out: [Bool] = []                        // per seat: grey and stars, flags down
    var gone: [Bool] = []                       // per seat: a teammate who left the game; nothing of it is drawn
    var verdicts: [PlazaFlagRun.Verdict?] = []  // per seat: "좋아!" or "탈락" over the plate
    var progress: [PlazaFlagProgress?] = []     // per seat; the play fills only mine
    var timer: Double?                          // share of the limit left, 1…0; nil hides the bar
    var big: String?                            // "3", "2", "1"
    var keysLine = false                        // "← 청기 · → 백기" at the bottom
}

/// Draws the flag game on the plaza's own stage: the caller and the flags in the world, the time bar, the stars of the fallen and the
/// texts on the camera. Everything is made once in `init` and put on the scene by `attach()`; `show` only moves and hides.
@MainActor final class PlazaFlagShow {
    private static let barSize = CGSize(width: 48, height: 4), barGap: CGFloat = 6
    private static let textZ: CGFloat = 12
    private static let gold = PlazaColor(hex: 0xF2C14E), red = PlazaColor(hex: 0xE8402A)

    let caller = PlazaActor(name: "", color: PlazaColor(hex: 0xFFFFFF))

    private let scene: PlazaScene
    private let seats: [PlazaFlagSeat]
    private let reduceMotion: Bool
    private var callerPicture = false
    private var removed = false
    private var attached = false
    private let cameraNode: PlazaNode

    private let callerFlagSprites: (blue: PlazaSprite, white: PlazaSprite)
    private let seatFlagSprites: [(blue: PlazaSprite, white: PlazaSprite)]
    private let textures: [PlazaFlagSide: (raised: PlazaTexture, lowered: PlazaTexture)]
    private let track = PlazaSprite(color: PlazaColor(hex: 0x1D4F5C, alpha: 0.75), size: PlazaFlagShow.barSize)
    private let fill = PlazaSprite(color: PlazaColor(hex: 0xF2C14E), size: PlazaFlagShow.barSize)
    private let starSets: [PlazaRaceStars]
    private let big = CameraText(), keys = CameraText()
    private let verdictLabels: [CameraText]
    private let dotLabels: [CameraText]
    private var callerShown: PlazaFlagSide?
    private var seatShown: [PlazaFlagSide?]

    init(scene: PlazaScene, art: PlazaFlagArt, seats: [PlazaFlagSeat], reduceMotion: Bool) {
        self.scene = scene
        self.seats = seats
        self.reduceMotion = reduceMotion
        cameraNode = scene.stage.camera ?? PlazaNode()
        var made: [PlazaFlagSide: (raised: PlazaTexture, lowered: PlazaTexture)] = [:]
        for side in PlazaFlagSide.allCases {
            made[side] = (PlazaTexture(art.picture(side, raised: true)), PlazaTexture(art.picture(side, raised: false)))
        }
        textures = made
        func flagPair() -> (blue: PlazaSprite, white: PlazaSprite) {
            let pair = (blue: PlazaSprite(texture: made[.blue]?.lowered, size: .zero), white: PlazaSprite(texture: made[.white]?.lowered, size: .zero))
            pair.blue.anchorPoint = .zero
            pair.white.anchorPoint = .zero
            return pair
        }
        callerFlagSprites = flagPair()
        seatFlagSprites = seats.map { _ in flagPair() }
        starSets = seats.map { _ in PlazaRaceStars() }
        verdictLabels = seats.map { _ in CameraText() }
        dotLabels = seats.map { _ in CameraText() }
        seatShown = seats.map { _ in nil }
    }

    /// The actor this seat is drawn on right now; nil when a teammate is not in the plaza.
    func actor(_ seat: Int) -> PlazaActor? {
        switch seats[seat].kind {
        case .me: return scene.myActor
        case .teammate: return scene.memberActor(seats[seat].id)
        case .bot(let actor, _): return actor
        }
    }

    /// Adds every node, the bots and the caller (if its frames came) to the scene. `init` adds nothing.
    func attach() {
        guard !attached, !removed else { return }
        attached = true
        let root = scene.root, camera = cameraNode
        for sprite in [callerFlagSprites.blue, callerFlagSprites.white] + seatFlagSprites.flatMap({ [$0.blue, $0.white] }) { root.addChild(sprite) }
        for set in starSets { root.addChild(set.root) }
        track.anchorPoint = .zero
        fill.anchorPoint = .zero
        for bar in [track, fill] { bar.isHidden = true; root.addChild(bar) }
        for text in [big, keys] + verdictLabels + dotLabels {
            text.sprite.zPosition = Self.textZ
            camera.addChild(text.sprite)
        }
        for seat in seats { if case .bot(let actor, _) = seat.kind { actor.attach(world: root, camera: camera) } }
        if callerPicture { caller.attach(world: root, camera: camera) }
    }

    /// nil: Mr. Mime is missing, so the flags and the bar stand around his spot on their own. Before `attach()` the frames are only kept.
    func setCallerFrames(_ frames: PlazaCharacterFrames?) {
        guard !removed else { return }
        if let frames {
            caller.setFrames(frames)
            if attached && !callerPicture { caller.attach(world: scene.root, camera: cameraNode) }
            callerPicture = true
        } else {
            caller.detach()
            callerPicture = false
        }
    }

    func show(_ frame: PlazaFlagFrame, clock: TimeInterval, dt: TimeInterval) {
        guard !removed else { return }
        let context = scene.actorContext
        let backing = max(context.backing, 1)
        let worldHeight = context.worldHeight > 0 ? context.worldHeight : PlazaMapData.map.pixelSize.height
        func out(_ i: Int) -> Bool { i < frame.out.count && frame.out[i] }
        func gone(_ i: Int) -> Bool { i < frame.gone.count && frame.gone[i] }

        // The figures: the game's own actors first, so every rect below is this frame's.
        if callerPicture {
            caller.animate(by: dt, useBack: false)
            caller.place(foot: PlazaFlagLayout.callerFoot, pose: PlazaPose.choice(facing: .down, isWalking: false, clock: clock), in: context)
        }
        for (i, seat) in seats.enumerated() {
            guard let actor = actor(i) else { continue }
            actor.greyed = out(i)
            if case .bot = seat.kind {
                let pose = PlazaPose.choice(facing: seat.facing, isWalking: false, clock: clock)
                actor.animate(by: dt, useBack: pose.useBack)
                actor.plateLift = plateLift(i, zoom: scene.zoom)
                actor.place(foot: PlazaWalker.footPoint(from: seat.tile, to: seat.tile, progress: 0), pose: pose, in: context)
            } else {
                actor.plateLift = plateLift(i, zoom: scene.zoom)
            }
        }

        // The caller's flags and the bar.
        let callerFigure = callerPicture ? Self.rect(of: caller) : Self.standInRect(foot: Self.sceneFoot(PlazaFlagLayout.callerFoot, worldHeight))
        let callerZ = callerPicture ? caller.characterZ : Self.zFor(PlazaFlagLayout.callerFoot, worldHeight)
        let callerFlags = PlazaFlagLayout.flagFrames(figure: callerFigure, scale: PlazaFlagLayout.callerFlagScale)
        put(callerFlagSprites, callerFlags, frame.caller, z: callerZ - 0.0001, loweredAlpha: PlazaFlagLayout.callerLoweredAlpha)
        callerShown = frame.caller
        if let timer = frame.timer {
            let x = callerFigure.midX - Self.barSize.width / 2, y = callerFlags.blue.maxY + Self.barGap
            track.position = CGPoint(x: x, y: y)
            fill.position = CGPoint(x: x, y: y)
            fill.size = CGSize(width: Self.barSize.width * CGFloat(min(1, max(0, timer))), height: Self.barSize.height)
            track.zPosition = callerZ + 0.001
            fill.zPosition = callerZ + 0.0011
            track.isHidden = false
            fill.isHidden = false
        } else {
            track.isHidden = true
            fill.isHidden = true
        }

        // The players' flags, stars and verdicts.
        for (i, seat) in seats.enumerated() {
            guard let actor = actor(i), !gone(i) else {
                for sprite in [seatFlagSprites[i].blue, seatFlagSprites[i].white] { sprite.isHidden = true }
                seatShown[i] = nil
                starSets[i].hide()
                verdictLabels[i].show(nil, color: Self.gold, scale: backing, backing: backing)
                dotLabels[i].show(nil, color: PlazaColor(hex: 0xFFFFFF), scale: backing, backing: backing)
                continue
            }
            for sprite in [seatFlagSprites[i].blue, seatFlagSprites[i].white] { sprite.isHidden = false }
            let footWorld = PlazaWalker.footPoint(from: seat.tile, to: seat.tile, progress: 0)
            let picture = actor.characterSize.width > 0 && actor.characterSize.height > 0
            let figure = picture ? Self.rect(of: actor) : Self.standInRect(foot: Self.sceneFoot(footWorld, worldHeight))
            let z = picture ? actor.characterZ : Self.zFor(footWorld, worldHeight)
            let down = out(i)
            let side = !down && i < frame.raised.count ? frame.raised[i] : nil
            put(seatFlagSprites[i], PlazaFlagLayout.flagFrames(figure: figure, scale: PlazaFlagLayout.playerFlagScale), side, z: z - 0.0001, loweredAlpha: PlazaFlagLayout.playerLoweredAlpha)
            seatShown[i] = side
            if down {
                starSets[i].place(head: CGPoint(x: figure.midX, y: figure.maxY), width: figure.width, z: z + 0.001, clock: clock, spins: !reduceMotion)
            } else {
                starSets[i].hide()
            }
            let verdict = i < frame.verdicts.count ? frame.verdicts[i] : nil
            let label = verdictLabels[i]
            label.show(verdict.map { $0 == .pass ? L(.ko).plazaFlagGood : L(.ko).plazaFlagOut },
                       color: verdict == .pass ? Self.gold : Self.red, scale: backing, backing: backing)
            if verdict != nil {
                label.sprite.position = CGPoint(x: actor.namePlatePosition.x, y: actor.namePlateTop + 2 + label.sprite.size.height / 2)
            }
            let dots = verdict == nil && i < frame.progress.count ? frame.progress[i] : nil
            let dotLabel = dotLabels[i]
            dotLabel.show(dots.map { L(.ko).plazaFlagProgress(done: $0.done, total: $0.total) }, color: PlazaColor(hex: 0xFFFFFF), scale: backing, backing: backing)
            if dots != nil {
                dotLabel.sprite.position = CGPoint(x: actor.namePlatePosition.x, y: actor.namePlateTop + 2 + dotLabel.sprite.size.height / 2)
            }
        }

        // The camera texts.
        let viewport = scene.size
        big.show(frame.big, color: PlazaColor(hex: 0xFFFFFF), scale: 2 * backing, backing: backing)
        big.sprite.position = CGPoint(x: 0, y: viewport.height / 2 - PlazaFlagLayout.bigTextTop)
        keys.show(frame.keysLine ? L(.ko).plazaFlagKeys : nil, color: PlazaColor(hex: 0xFFFFFF), scale: backing, backing: backing)
        keys.sprite.position = CGPoint(x: -PlazaRosterMetrics.coveredWidth / 2, y: -viewport.height / 2 + PlazaFlagLayout.keysLineBottom)
    }

    /// Every node gone, the game's own actors detached, the plaza's actors back to normal.
    func remove() {
        removed = true
        let sprites = [callerFlagSprites.blue, callerFlagSprites.white] + seatFlagSprites.flatMap { [$0.blue, $0.white] } + [track, fill]
        for sprite in sprites { sprite.removeFromParent() }
        for set in starSets { set.root.removeFromParent() }
        for text in [big, keys] + verdictLabels + dotLabels { text.sprite.removeFromParent() }
        caller.detach()
        for (i, seat) in seats.enumerated() {
            if case .bot(let actor, _) = seat.kind { actor.detach() }
            if let actor = actor(i) {
                actor.greyed = false
                actor.plateLift = 0
            }
        }
    }

    // MARK: test hooks

    func shown(seat: Int?) -> PlazaFlagSide? { seat.map { seatShown[$0] } ?? callerShown }
    var callerFlags: (blue: PlazaSprite, white: PlazaSprite) { callerFlagSprites }
    var flagSprites: [(blue: PlazaSprite, white: PlazaSprite)] { seatFlagSprites }
    var timerTrack: PlazaSprite { track }
    var timerFill: PlazaSprite { fill }
    var stars: [PlazaRaceStars] { starSets }
    var bigText: String? { big.shown }
    var keysText: String? { keys.shown }
    var verdictTexts: [String?] { verdictLabels.map(\.shown) }
    var progressTexts: [String?] { dotLabels.map(\.shown) }

    // MARK: helpers

    private func put(_ pair: (blue: PlazaSprite, white: PlazaSprite), _ rects: (blue: CGRect, white: CGRect), _ shown: PlazaFlagSide?, z: CGFloat, loweredAlpha: CGFloat) {
        for (sprite, rect, side, up) in [(pair.blue, rects.blue, PlazaFlagSide.blue, shown == .blue), (pair.white, rects.white, PlazaFlagSide.white, shown == .white)] {
            sprite.texture = up ? textures[side]?.raised : textures[side]?.lowered
            sprite.position = rect.origin
            sprite.size = rect.size
            sprite.zPosition = z
            sprite.alpha = up ? 1 : loweredAlpha
        }
    }

    /// A plate rises one plate height when an earlier seat on the same row is near enough for the two to touch (known from the plates of the
    /// last frame). Seats on other rows can be one row apart (the wide ring's rows 19 and 20) but never overlap.
    private func plateLift(_ i: Int, zoom: Int) -> CGFloat {
        let mine = seats[i]
        guard let mineActor = actor(i) else { return 0 }
        let touches = (0..<i).contains { j in
            guard let other = actor(j) else { return false }
            return seats[j].tile.y == mine.tile.y
                && PlazaFlagLayout.staggers(plateWidths: [other.namePlateWidth, mineActor.namePlateWidth],
                                            spacing: CGFloat(abs(seats[j].tile.x - mine.tile.x) * PlazaMap.tileSize * zoom))
        }
        return touches ? mineActor.namePlateTop - mineActor.namePlatePosition.y + 2 : 0
    }

    private static func rect(of actor: PlazaActor) -> CGRect {
        CGRect(x: actor.characterX - actor.characterSize.width / 2, y: actor.characterY, width: actor.characterSize.width, height: actor.characterSize.height)
    }

    private static func standInRect(foot: CGPoint) -> CGRect {
        let size = PlazaFlagLayout.standIn
        return CGRect(x: foot.x - size.width / 2, y: foot.y, width: size.width, height: size.height)
    }

    /// World (y down) to scene (y up).
    private static func sceneFoot(_ p: CGPoint, _ worldHeight: CGFloat) -> CGPoint { CGPoint(x: p.x, y: worldHeight - p.y) }
    private static func zFor(_ foot: CGPoint, _ worldHeight: CGFloat) -> CGFloat { 1 + foot.y / worldHeight }
}
