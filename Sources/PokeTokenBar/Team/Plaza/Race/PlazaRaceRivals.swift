import Foundation

/// Alone, or one of `players` in a team race (`seat` picks the start tile; `stage` is the course's number).
enum PlazaRaceMode: Equatable {
    case solo
    case team(game: String, round: Int, seat: Int, players: Int, stage: Int)
}

/// The controller's view of another runner. `run` nil, or of another game or round, means it stands on its start tile.
struct PlazaRaceRival: Equatable {
    var id: String
    var seat: Int
    var nickname: String
    var color: PlazaColor
    var run: PlazaRaceRun?
}

extension PlazaRace {
    /// A platform pause shorter than this is a watchdog kick, not a lost key-up.
    static let shortPause: TimeInterval = 0.1
}

/// What the name over a runner's head says: the item it just opened, or its shield.
enum PlazaRaceTag: Equatable { case picked(PlazaRaceItem), shield }

/// The pictures every runner's effects share, made by the scene: the "퍽!" text, the item names and the plaza's season ball.
struct PlazaRaceEffectArt {
    var names: [PlazaRaceItem: (texture: PlazaTexture, size: CGSize)] = [:]
    var bump: PlazaTexture?
    var bumpSize = CGSize.zero
    var boom: PlazaTexture?
    var boomSize = CGSize.zero
    var ball: PlazaTexture?
    var ballSize = CGSize.zero
}

/// One runner's three effect sprites, made with the runner and never again: the "퍽!" and the item or shield name over its head, and the ball it throws. Times are
/// the scene's frame clock; tiles are in tile units (as `PlazaRaceRunner.foot`).
@MainActor final class PlazaRaceEffects {
    static let bumpShown: TimeInterval = 0.4, tagShown: TimeInterval = 1
    /// The ball leaves the hand this high and rises this much more at the middle of its flight, in tiles.
    private static let ballLift: CGFloat = 0.55, ballArc: CGFloat = 0.45
    /// The text stands this far over the foot, in tiles.
    private static let bumpHeight: CGFloat = 2.1, tagHeight: CGFloat = 2.6
    private static let z: CGFloat = 3
    /// Points between the name plate's top and the item name over it.
    private static let plateGap: CGFloat = 2

    let bump = PlazaSprite(), ball = PlazaSprite(), tag = PlazaSprite()
    private var bumpWindow: (from: TimeInterval, until: TimeInterval)?
    private var pickedWindow: (item: PlazaRaceItem, from: TimeInterval)?
    /// What the name over the head says now (test hook).
    private(set) var shownTag: PlazaRaceTag?
    private var flight: (from: CGPoint, to: CGPoint, start: TimeInterval, duration: TimeInterval)?

    init(world: PlazaNode) {
        for sprite in [bump, ball, tag] {
            sprite.isHidden = true
            sprite.zPosition = Self.z
            world.addChild(sprite)
        }
    }

    func detach() {
        bump.removeFromParent()
        ball.removeFromParent()
        tag.removeFromParent()
    }

    /// The text shows from `from` for 0.4 s (later than now while a ball is still flying).
    func showBump(from: TimeInterval) { bumpWindow = (from, from + Self.bumpShown) }

    /// The item's name shows from `from` for a second.
    func showPicked(_ item: PlazaRaceItem, from: TimeInterval) { pickedWindow = (item, from) }

    /// A ball flies from `from` to `to` (foot tiles) in `duration` seconds.
    func launch(from: TilePoint, to: TilePoint, duration: TimeInterval, at clock: TimeInterval) {
        flight = (Self.foot(from), Self.foot(to), clock, max(duration, 0.001))
    }

    func clear() {
        bumpWindow = nil
        pickedWindow = nil
        flight = nil
        shownTag = nil
        bump.isHidden = true
        tag.isHidden = true
        ball.isHidden = true
    }

    static func foot(_ t: TilePoint) -> CGPoint { CGPoint(x: Double(t.x) + 0.5, y: Double(t.y) + 0.875) }

    /// `foot` is where the runner stands now; `point` turns tile units into scene points. `plateTop` is the top of the runner's name plate
    /// in scene points: the item or shield name stands above it, never over it.
    func place(clock: TimeInterval, foot: CGPoint, shielded: Bool, art: PlazaRaceEffectArt, plateTop: CGFloat, point: (CGPoint) -> CGPoint) {
        if let w = bumpWindow, clock >= w.from, clock < w.until, art.bump != nil {
            bump.texture = art.bump
            bump.size = art.bumpSize
            bump.position = point(CGPoint(x: foot.x, y: foot.y - Self.bumpHeight))
            bump.isHidden = false
        } else {
            if let w = bumpWindow, clock >= w.until { bumpWindow = nil }
            bump.isHidden = true
        }
        placeTag(clock: clock, foot: foot, shielded: shielded, art: art, plateTop: plateTop, point: point)
        guard let f = flight, clock < f.start + f.duration else {
            flight = nil
            ball.isHidden = true
            return
        }
        guard art.ball != nil else {
            ball.isHidden = true
            return
        }
        let t = CGFloat(max(clock - f.start, 0) / f.duration)
        let lift = Self.ballLift + Self.ballArc * sin(.pi * t)
        ball.texture = art.ball
        ball.size = art.ballSize
        ball.position = point(CGPoint(x: f.from.x + (f.to.x - f.from.x) * t, y: f.from.y + (f.to.y - f.from.y) * t - lift))
        ball.isHidden = false
    }

    /// A picked name for `tagShown` wins; otherwise "방패" while shielded.
    private func placeTag(clock: TimeInterval, foot: CGPoint, shielded: Bool, art: PlazaRaceEffectArt, plateTop: CGFloat, point: (CGPoint) -> CGPoint) {
        if let w = pickedWindow, clock >= w.from + Self.tagShown { pickedWindow = nil }
        let item: PlazaRaceItem?
        if let w = pickedWindow, clock >= w.from {
            shownTag = .picked(w.item)
            item = w.item
        } else if shielded {
            shownTag = .shield
            item = .shield
        } else {
            shownTag = nil
            item = nil
        }
        guard let item, let name = art.names[item] else { tag.isHidden = true; return }
        tag.texture = name.texture
        tag.size = name.size
        var at = point(CGPoint(x: foot.x, y: foot.y - Self.tagHeight))
        at.y = max(at.y, plateTop + Self.plateGap + name.size.height / 2)   // the sprite is centred on its point
        tag.position = at
        tag.isHidden = false
    }
}

/// The other runners on the course: each has one actor, one remote motion and one set of stars, made when it appears and
/// removed when it is gone. Nothing is made per frame.
@MainActor final class PlazaRaceRivals {
    private struct Entry {
        let id: String
        let actor: PlazaActor
        let stars: PlazaRaceStars
        let fx: PlazaRaceEffects
        var motion: PlazaRemoteMotion
        var told: TilePoint
        var run: PlazaRaceRun?
    }

    private let world: PlazaNode, camera: PlazaNode
    private var entries: [Entry] = []

    init(world: PlazaNode, camera: PlazaNode) {
        self.world = world
        self.camera = camera
    }

    /// Makes the rivals that are new, removes those that are gone and tells the others their last tile.
    func set(_ rivals: [PlazaRaceRival], mode: PlazaRaceMode, startRow: Int) {
        guard case .team(let game, let round, _, let players, _) = mode else { return }
        var kept: [Entry] = []
        for rival in rivals {
            let run = rival.run.flatMap { $0.game == game && $0.round == round ? $0 : nil }
            let told = run?.tile ?? PlazaRace.startTile(seat: rival.seat, of: players, row: startRow)
            if var entry = entries.first(where: { $0.id == rival.id }) {
                entry.actor.setName(rival.nickname, color: rival.color)
                entry.told = told
                entry.run = run
                entry.motion.moveTo(told)
                if !entry.motion.isWalking { entry.motion.facing = run?.facing ?? entry.motion.facing }
                kept.append(entry)
            } else {
                let entry = Entry(id: rival.id, actor: PlazaActor(name: rival.nickname, color: rival.color), stars: PlazaRaceStars(), fx: PlazaRaceEffects(world: world),
                                  motion: PlazaRemoteMotion(tile: told, facing: run?.facing ?? .up), told: told, run: run)
                entry.actor.attach(world: world, camera: camera)
                world.addChild(entry.stars.root)
                kept.append(entry)
            }
        }
        for gone in entries where !kept.contains(where: { $0.id == gone.id }) {
            gone.actor.detach()
            gone.stars.root.removeFromParent()
            gone.fx.detach()
        }
        entries = kept
    }

    func setFrames(_ id: String, _ frames: PlazaCharacterFrames) { actor(id)?.setFrames(frames) }
    func actor(_ id: String) -> PlazaActor? { entries.first { $0.id == id }?.actor }
    func stars(_ id: String) -> PlazaRaceStars? { entries.first { $0.id == id }?.stars }
    func effects(_ id: String) -> PlazaRaceEffects? { entries.first { $0.id == id }?.fx }

    /// The rivals as my screen knows them: told tiles block, the tile each is drawn on is aimed at.
    var field: PlazaRaceField {
        PlazaRaceField(rivals: entries.map {
            .init(id: $0.id, tile: $0.told, drawn: Self.bodyTile($0.motion), stunned: $0.run?.stunned == true,
                  protected: $0.run?.protected == true, away: $0.run?.away == true, finishMs: $0.run?.finishMs,
                  shielded: $0.run?.shielded == true)
        })
    }

    /// The foot row, in tiles, of the rival nearest the finish among those still running (nil: none runs).
    func leadingFootRow() -> CGFloat? {
        entries.filter { $0.run?.finishMs == nil }.map { Self.foot($0.motion).y }.min().map { CGFloat($0) }
    }

    /// The tile most of the body is on: a step's start until it is half done, then its target.
    private static func bodyTile(_ motion: PlazaRemoteMotion) -> TilePoint {
        guard let s = motion.currentStep else { return motion.tile }
        return s.progress < 0.5 ? s.from : s.to
    }

    private static func stepDuration(_ course: PlazaRaceCourse, _ from: TilePoint, _ to: TilePoint) -> TimeInterval {
        let soft = course.isSoft(from), intoSoft = course.isSoft(to)
        if intoSoft && !soft { return PlazaRace.plungeStep }
        if soft && intoSoft { return PlazaRace.swimStep }
        return course.floor(at: from) == .ice ? PlazaRace.iceStep : PlazaRace.step
    }

    /// Follows the told tiles by `dt` seconds and turns the walking pictures. A land step is taken at the sprint pace while
    /// a tile waits in the queue: a rival that runs faster than the plain step (a sprint, the rank bonus) is told tiles
    /// faster than they are drawn, and without this the queue would pass its limit and the drawn rival would jump.
    func advance(by dt: TimeInterval, course: PlazaRaceCourse, clock: TimeInterval) {
        for i in entries.indices {
            let behind = entries[i].motion.queuedTiles >= 1
            entries[i].motion.advance(by: dt, stepDuration: { from, to, _ in
                let base = Self.stepDuration(course, from, to)
                return behind && base == PlazaRace.step ? PlazaRace.sprintStep : base
            })
            let pose = PlazaPose.choice(facing: entries[i].motion.facing, isWalking: entries[i].motion.isWalking, clock: clock)
            entries[i].actor.animate(by: dt, useBack: pose.useBack)
        }
    }

    /// Sizes and places every rival. `waterRect` gives the water a swimmer stands in (nil: a pit, no ring).
    func place(course: PlazaRaceCourse, side s: CGFloat, margin: CGFloat, worldH: CGFloat, ms: Int, clock: TimeInterval, reduceMotion: Bool,
               context: PlazaActorContext, box: CGSize, starsWidth: CGFloat, effectArt: PlazaRaceEffectArt, waterRect: (TilePoint) -> CGRect?) {
        for entry in entries {
            let motion = entry.motion, actor = entry.actor
            let foot = Self.foot(motion)
            let pose = PlazaPose.choice(facing: motion.facing, isWalking: motion.isWalking, clock: clock)
            actor.fitted = CGSize(width: box.width * s, height: box.height * s)
            let swimming = motion.currentStep.map { course.isSoft($0.from) && course.isSoft($0.to) } ?? course.isSoft(motion.tile)
            let water = swimming ? waterRect(Self.bodyTile(motion)) : nil
            actor.showsSwimRing = water != nil
            let sink = swimming && actor.fullSpriteHeight > 0 ? PlazaPond.swimSink(spriteHeight: actor.fullSpriteHeight) : 0
            // Protected: 40 % for half of every 400 ms, as mine (`isMe` only sets that floor).
            let dim = entry.run?.protected == true && (reduceMotion || ms % 400 < 200)
            actor.place(foot: CGPoint(x: (margin + foot.x) * s, y: foot.y * s), pose: pose, in: context,
                        concealment: dim ? 1 : 0, isMe: true, swimSink: sink, waterRect: water)
            if entry.run?.stunned == true {
                let top = actor.visibleSpriteHeight > 0 ? actor.visibleSpriteHeight : box.height * s
                entry.stars.place(head: CGPoint(x: actor.characterX, y: actor.characterY + top), width: starsWidth * s,
                                  z: actor.characterZ, clock: clock, spins: !reduceMotion)
            } else {
                entry.stars.hide()
            }
            entry.fx.place(clock: clock, foot: foot, shielded: entry.run?.shielded == true, art: effectArt,
                           plateTop: max(actor.namePlateTop, actor.emoteFrame?.maxY ?? 0) + context.cameraPosition.y,
                           point: { CGPoint(x: (margin + $0.x) * s, y: worldH - $0.y * s) })
        }
    }

    /// In tiles: column + 0.5, row + 0.875, between two while stepping (as `PlazaRaceRunner.foot`).
    private static func foot(_ motion: PlazaRemoteMotion) -> CGPoint {
        guard let s = motion.currentStep else { return CGPoint(x: Double(motion.tile.x) + 0.5, y: Double(motion.tile.y) + 0.875) }
        return CGPoint(x: Double(s.from.x) + Double(s.to.x - s.from.x) * s.progress + 0.5,
                       y: Double(s.from.y) + Double(s.to.y - s.from.y) * s.progress + 0.875)
    }
}
