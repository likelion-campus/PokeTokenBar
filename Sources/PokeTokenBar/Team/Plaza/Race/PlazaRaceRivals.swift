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
    /// How long after the final board comes up Space (the jump key) starts closing it: the plaza's 1 s, as after a table closes by itself.
    static let finalBoardSpaceDelay: TimeInterval = 1
    /// A rival told tiles faster than the plain step (the rank bonus) is drawn at this pace while a tile waits in the queue, seconds a land tile.
    static let catchUpStep = 0.12
}

/// What the name over a runner's head says: the item it just opened.
enum PlazaRaceTag: Equatable { case picked(PlazaRaceItem) }

/// The pictures every runner's effects share, made by the scene: the "퍽!" text, the item names and the plaza's season ball.
struct PlazaRaceEffectArt {
    var names: [PlazaRaceItem: (texture: PlazaTexture, size: CGSize)] = [:]
    var bump: PlazaTexture?
    var bumpSize = CGSize.zero
    var ball: PlazaTexture?
    var ballSize = CGSize.zero
}

/// One runner's three effect sprites, made with the runner and never again: the "퍽!" and the item name over its head, and the ball it throws. Times are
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
    /// in scene points: the item name stands above it, never over it.
    func place(clock: TimeInterval, foot: CGPoint, art: PlazaRaceEffectArt, plateTop: CGFloat, point: (CGPoint) -> CGPoint) {
        if let w = bumpWindow, clock >= w.from, clock < w.until, art.bump != nil {
            bump.texture = art.bump
            bump.size = art.bumpSize
            bump.position = point(CGPoint(x: foot.x, y: foot.y - Self.bumpHeight))
            bump.isHidden = false
        } else {
            if let w = bumpWindow, clock >= w.until { bumpWindow = nil }
            bump.isHidden = true
        }
        placeTag(clock: clock, foot: foot, art: art, plateTop: plateTop, point: point)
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

    /// A picked name shows for `tagShown`.
    private func placeTag(clock: TimeInterval, foot: CGPoint, art: PlazaRaceEffectArt, plateTop: CGFloat, point: (CGPoint) -> CGPoint) {
        if let w = pickedWindow, clock >= w.from + Self.tagShown { pickedWindow = nil }
        let item: PlazaRaceItem?
        if let w = pickedWindow, clock >= w.from {
            shownTag = .picked(w.item)
            item = w.item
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

/// The dust a gathered runner (mine or a rival's) leaves behind on its slide: one pool of sprites made with the scene, one texture, no node
/// made while the race runs. Its look goes to the owner as a frame sheet, so every knob is a named constant. Under reduce motion there is none.
@MainActor final class PlazaRaceDust {
    /// Sprites in the pool; the oldest drop is reused when all are out.
    static let poolSize = 24
    /// A runner on its slide drops one every `dropEvery` seconds; a drop fades out over `fade` seconds.
    static let dropEvery: TimeInterval = 0.08, fade: TimeInterval = 0.3
    /// A drop's width in tiles and how far above the foot its middle stands, in tiles.
    static let width: CGFloat = 0.55, lift: CGFloat = 0.1
    /// Behind the runner standing on the same foot row.
    private static let depthBehind: CGFloat = 0.0003

    private let sprites: [PlazaSprite]
    private var drops: [(foot: CGPoint, since: TimeInterval)?]
    private var next = 0
    private var lastDrop: [String: TimeInterval] = [:]

    init(world: PlazaNode, enabled: Bool) {
        let texture = PlazaTexture(PlazaEmoteArt.dustImage(scale: 2))
        sprites = enabled ? (0..<Self.poolSize).map { _ in
            let sprite = PlazaSprite(texture: texture, size: PlazaEmoteArt.dustSize)
            sprite.isHidden = true
            world.addChild(sprite)
            return sprite
        } : []
        drops = Array(repeating: nil, count: sprites.count)
    }

    /// `feet` are the feet (tile units) of the runners on a slide now, by id; the others have stopped. Each drops one at once and then every `dropEvery`.
    func update(feet: [String: CGPoint], clock: TimeInterval) {
        guard !sprites.isEmpty else { return }
        lastDrop = lastDrop.filter { feet[$0.key] != nil }
        for (id, foot) in feet where lastDrop[id].map({ clock - $0 >= Self.dropEvery - 1e-9 }) ?? true {
            lastDrop[id] = clock
            drops[next] = (foot, clock)
            next = (next + 1) % sprites.count
        }
    }

    /// `point` turns tile units into scene points; `rows` is the course's height in rows, for the depth.
    func place(clock: TimeInterval, side: CGFloat, rows: CGFloat, point: (CGPoint) -> CGPoint) {
        for (i, sprite) in sprites.enumerated() {
            guard let drop = drops[i], clock - drop.since < Self.fade else {
                drops[i] = nil
                sprite.isHidden = true
                continue
            }
            let w = Self.width * side
            sprite.size = CGSize(width: w, height: w * PlazaEmoteArt.dustSize.height / PlazaEmoteArt.dustSize.width)
            sprite.position = point(CGPoint(x: drop.foot.x, y: drop.foot.y - Self.lift))
            sprite.alpha = CGFloat(1 - (clock - drop.since) / Self.fade)
            sprite.zPosition = 1 + drop.foot.y / rows - Self.depthBehind
            sprite.isHidden = false
        }
    }

    /// Drops in the air now (test hook).
    var visibleCount: Int { sprites.filter { !$0.isHidden }.count }
    var poolCount: Int { sprites.count }
}

/// The afterimages a gathered runner (mine or a rival's) leaves on its slide: the runner's own picture, translucent, standing where the runner
/// was `lags` seconds earlier. One pool made with the scene, no node made while the race runs; each runner on a slide takes `count` of its
/// sprites. Dust plus three afterimages was the owner's pick (2026-12-15), so every knob is a named constant. Under reduce motion there is none.
@MainActor final class PlazaRaceGhosts {
    static let count = 3
    /// Seconds behind the runner, and how opaque, for the 1st, 2nd and 3rd afterimage.
    static let lags: [TimeInterval] = [0.06, 0.12, 0.18]
    static let alphas: [CGFloat] = [0.45, 0.28, 0.14]
    static let poolSize = count * PlazaRace.maxPlayers
    /// Behind the runner it copies.
    private static let depthBehind: CGFloat = 0.0003

    private let sprites: [PlazaSprite]
    private var history: [String: [(clock: TimeInterval, foot: CGPoint)]] = [:]
    private var slots: [String: Int] = [:]

    init(world: PlazaNode, enabled: Bool) {
        sprites = enabled ? (0..<Self.poolSize).map { _ in
            let sprite = PlazaSprite()
            sprite.anchorPoint = CGPoint(x: 0.5, y: 0)
            sprite.isHidden = true
            world.addChild(sprite)
            return sprite
        } : []
    }

    /// `feet` (tile units) are the runners on a slide now, by id. A runner that is not in it has stopped: its history is dropped.
    func update(feet: [String: CGPoint], clock: TimeInterval) {
        guard !sprites.isEmpty else { return }
        history = history.filter { feet[$0.key] != nil }
        slots = slots.filter { feet[$0.key] != nil }
        for (id, foot) in feet {
            if slots[id] == nil {
                let used = Set(slots.values)
                guard let free = (0..<PlazaRace.maxPlayers).first(where: { !used.contains($0) }) else { continue }
                slots[id] = free
            }
            var h = history[id] ?? []
            h.append((clock, foot))
            while h.count > 2, h[1].clock <= clock - Self.lags[Self.count - 1] - 0.02 { h.removeFirst() }
            history[id] = h
        }
    }

    /// `looks` is each runner's picture now (`PlazaActor.characterLook`); `point` turns tile units into scene points.
    func place(clock: TimeInterval, looks: [String: (texture: PlazaTexture, size: CGSize, flipped: Bool, position: CGPoint, z: CGFloat)],
               point: (CGPoint) -> CGPoint) {
        for sprite in sprites { sprite.isHidden = true }
        for (id, slot) in slots {
            guard let h = history[id], let now = h.last, let look = looks[id] else { continue }
            let here = point(now.foot)
            for k in 0..<Self.count {
                let t = clock - Self.lags[k]
                guard let first = h.first, t >= first.clock - 1e-9, let foot = Self.foot(at: t, in: h) else { continue }
                let there = point(foot)
                let sprite = sprites[slot * Self.count + k]
                sprite.texture = look.texture
                sprite.size = look.size
                sprite.xScale = look.flipped ? -1 : 1
                sprite.position = CGPoint(x: look.position.x + there.x - here.x, y: look.position.y + there.y - here.y)
                sprite.alpha = Self.alphas[k]
                sprite.zPosition = look.z - Self.depthBehind
                sprite.isHidden = false
            }
        }
    }

    private static func foot(at t: TimeInterval, in h: [(clock: TimeInterval, foot: CGPoint)]) -> CGPoint? {
        guard let last = h.last else { return nil }
        if t >= last.clock { return last.foot }
        for i in 1..<h.count where h[i].clock >= t {
            let a = h[i - 1], b = h[i]
            let f = CGFloat((t - a.clock) / max(b.clock - a.clock, 1e-9))
            return CGPoint(x: a.foot.x + (b.foot.x - a.foot.x) * f, y: a.foot.y + (b.foot.y - a.foot.y) * f)
        }
        return h.first?.foot
    }

    /// Afterimages showing now and sprites in the pool (test hooks), and the shown ones' alpha / vertical position / z.
    var visibleCount: Int { sprites.filter { !$0.isHidden }.count }
    var poolCount: Int { sprites.count }
    var shown: [(alpha: CGFloat, position: CGPoint, z: CGFloat)] { sprites.filter { !$0.isHidden }.map { ($0.alpha, $0.position, $0.zPosition) } }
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
        /// The time bomb over its head since this frame clock (nil: none).
        var bombFrom: TimeInterval?
        /// The slow I drew for it runs until this frame clock.
        var slowUntil: TimeInterval?
        /// A gather slide: from where it is drawn (foot, tile units) to the landing, over `duration` seconds from `start` (frame clock).
        var slide: (from: CGPoint, to: TilePoint, start: TimeInterval, duration: TimeInterval)?
        /// The tile its presence told when the slide began. Until the presence says another tile, the landing stands as its told tile: a
        /// presence that has not caught up never walks the rival back from the landing (spec §5.6).
        var staleTold: TilePoint?
    }

    private let world: PlazaNode, camera: PlazaNode
    private var entries: [Entry] = []
    private var names: [String: (name: String, color: PlazaColor)] = [:]
    private var clock: TimeInterval = 0
    /// A rival's bomb went off at this foot (tile units): the scene bursts the firework.
    var onBlast: ((CGPoint) -> Void)?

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
                if told != entry.staleTold {   // while it still says the pre-gather tile, the landing stays its told tile
                    entry.staleTold = nil
                    entry.told = told
                }
                if run?.jumping == true, entry.run?.jumping != true { entry.actor.jump() }
                entry.run = run
                if run?.finishMs != nil || run?.away == true {
                    // Items only act on a rival that runs on my screen (spec §5.3): its bomb goes without a blast, its stars and slide
                    // end, and it follows its run's tile again. Its own PC judged whatever happened to it.
                    if entry.bombFrom != nil { entry.bombFrom = nil; entry.actor.setBomb(false) }
                    entry.slowUntil = nil
                    entry.staleTold = nil
                    entry.told = told
                    if entry.slide != nil {
                        entry.slide = nil
                        entry.motion = PlazaRemoteMotion(tile: told, facing: entry.motion.facing)
                    }
                }
                if entry.slide == nil {   // on a slide, the told tiles wait: the motion restarts on the landing tile (`advance`)
                    entry.motion.moveTo(entry.told)
                    if !entry.motion.isWalking { entry.motion.facing = run?.facing ?? entry.motion.facing }
                }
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
        for rival in rivals { names[rival.id] = (rival.nickname, rival.color) }   // never forgotten: a rival that left still has its banner
    }

    func setFrames(_ id: String, _ frames: PlazaCharacterFrames) { actor(id)?.setFrames(frames) }
    /// A rival's nickname and name colour as the last `set` that named it told them, even after it left (nil: never told).
    func look(_ id: String) -> (name: String, color: PlazaColor)? { names[id] }
    func actor(_ id: String) -> PlazaActor? { entries.first { $0.id == id }?.actor }
    func stars(_ id: String) -> PlazaRaceStars? { entries.first { $0.id == id }?.stars }
    func effects(_ id: String) -> PlazaRaceEffects? { entries.first { $0.id == id }?.fx }

    func has(_ id: String) -> Bool { entries.contains { $0.id == id } }

    // MARK: items drawn on a rival (the victim's PC judges; here they are only drawn)

    /// The index of a rival that runs on my screen: neither finished nor away. Items act on no other.
    private func runningIndex(_ id: String) -> Int? {
        entries.firstIndex { $0.id == id && $0.run?.finishMs == nil && $0.run?.away != true }
    }

    /// The time bomb hangs over `id` for `timeBombFuse` (urgent for the last `timeBombUrgent`), then it blasts. One that ticks is not replaced.
    func bomb(_ id: String, at clock: TimeInterval) {
        guard let i = runningIndex(id), entries[i].bombFrom == nil else { return }
        entries[i].bombFrom = clock
        entries[i].actor.setBomb(true, urgent: false)
    }

    /// Its stars show until `clock`, stunned or not.
    func slow(_ id: String, until clock: TimeInterval) {
        guard let i = runningIndex(id) else { return }
        entries[i].slowUntil = max(entries[i].slowUntil ?? clock, clock)
    }

    /// Slides `id`'s drawn foot in a straight line from where it is drawn to `to` over `gatherMs(from: drawn tile, to:)`. Ignored while one runs.
    func gather(_ id: String, to: TilePoint, clock: TimeInterval) {
        guard let i = runningIndex(id), entries[i].slide == nil else { return }
        let milliseconds = PlazaRaceRunner.gatherMs(from: Self.bodyTile(entries[i].motion), to: to)
        entries[i].slide = (Self.foot(entries[i].motion), to, clock, Double(milliseconds) / 1000)
        entries[i].staleTold = entries[i].staleTold ?? entries[i].told   // a second gather during the hold keeps the pre-gather tile
        entries[i].told = to
    }

    func isGathering(_ id: String) -> Bool { entries.first { $0.id == id }?.slide != nil }
    func hasBomb(_ id: String) -> Bool { entries.first { $0.id == id }?.actor.hasBomb == true }
    func showsStars(_ id: String) -> Bool { entries.first { $0.id == id }.map { !$0.stars.root.isHidden } ?? false }

    /// The feet (tile units) of the rivals on a slide now, by id.
    func slidingFeet() -> [String: CGPoint] {
        var feet: [String: CGPoint] = [:]
        for entry in entries where entry.slide != nil { feet[entry.id] = Self.drawnFoot(entry, clock: clock) }
        return feet
    }

    /// The rivals as my screen knows them: told tiles block, the tile each is drawn on is aimed at.
    var field: PlazaRaceField {
        PlazaRaceField(rivals: entries.map {
            .init(id: $0.id, tile: $0.told, drawn: Self.drawnTile($0, clock: clock), stunned: $0.run?.stunned == true,
                  protected: $0.run?.protected == true, away: $0.run?.away == true, finishMs: $0.run?.finishMs)
        })
    }

    /// The foot row, in tiles, of the rival nearest the finish among those still running (nil: none runs).
    func leadingFootRow() -> CGFloat? {
        entries.filter { $0.run?.finishMs == nil }.map { Self.drawnFoot($0, clock: clock).y }.min().map { CGFloat($0) }
    }

    /// The tile most of the body is on: a step's start until it is half done, then its target.
    private static func bodyTile(_ motion: PlazaRemoteMotion) -> TilePoint {
        guard let s = motion.currentStep else { return motion.tile }
        return s.progress < 0.5 ? s.from : s.to
    }

    /// Where the entry's foot is drawn at `clock`: on its slide when it has one, else by its motion.
    private static func drawnFoot(_ entry: Entry, clock: TimeInterval) -> CGPoint {
        guard let slide = entry.slide else { return foot(entry.motion) }
        let p = CGFloat(min(1, max(0, (clock - slide.start) / slide.duration)))
        let to = CGPoint(x: Double(slide.to.x) + 0.5, y: Double(slide.to.y) + 0.875)
        return CGPoint(x: slide.from.x + (to.x - slide.from.x) * p, y: slide.from.y + (to.y - slide.from.y) * p)
    }

    /// The tile the drawn foot is nearest.
    private static func drawnTile(_ entry: Entry, clock: TimeInterval) -> TilePoint {
        guard entry.slide != nil else { return bodyTile(entry.motion) }
        let f = drawnFoot(entry, clock: clock)
        return TilePoint(x: Int((f.x - 0.5).rounded()), y: Int((f.y - 0.875).rounded()))
    }

    private static func stepDuration(_ course: PlazaRaceCourse, _ from: TilePoint, _ to: TilePoint) -> TimeInterval {
        let soft = course.isSoft(from), intoSoft = course.isSoft(to)
        if intoSoft && !soft { return PlazaRace.plungeStep }
        if soft && intoSoft { return PlazaRace.swimStep }
        return course.floor(at: from) == .ice ? PlazaRace.iceStep : PlazaRace.step
    }

    /// Follows the told tiles by `dt` seconds and turns the walking pictures. A land step is taken at the catch-up pace while
    /// a tile waits in the queue: a rival that runs faster than the plain step (the rank bonus) is told tiles
    /// faster than they are drawn, and without this the queue would pass its limit and the drawn rival would jump.
    func advance(by dt: TimeInterval, course: PlazaRaceCourse, clock: TimeInterval) {
        self.clock = clock
        for i in entries.indices {
            advanceItems(i, clock: clock)
            if entries[i].slide != nil {
                entries[i].actor.animate(by: dt, useBack: PlazaPose.choice(facing: entries[i].motion.facing, isWalking: false, clock: clock).useBack)
                continue
            }
            let behind = entries[i].motion.queuedTiles >= 1
            entries[i].motion.advance(by: dt, stepDuration: { from, to, _ in
                let base = Self.stepDuration(course, from, to)
                return behind && base == PlazaRace.step ? PlazaRace.catchUpStep : base
            })
            let pose = PlazaPose.choice(facing: entries[i].motion.facing, isWalking: entries[i].motion.isWalking, clock: clock)
            entries[i].actor.animate(by: dt, useBack: pose.useBack)
        }
    }

    /// The bomb's fuse and blast, and the end of a slide.
    private func advanceItems(_ i: Int, clock: TimeInterval) {
        if let from = entries[i].bombFrom {
            let fuse = Double(PlazaRace.timeBombFuse) / 1000, urgent = Double(PlazaRace.timeBombUrgent) / 1000
            if clock - from >= fuse {
                entries[i].bombFrom = nil
                entries[i].actor.setBomb(false)
                entries[i].actor.blast()
                onBlast?(Self.drawnFoot(entries[i], clock: clock))
            } else {
                entries[i].actor.setBomb(true, urgent: clock - from >= fuse - urgent)
            }
        }
        if let slide = entries[i].slide, clock - slide.start >= slide.duration {
            entries[i].slide = nil
            entries[i].motion = PlazaRemoteMotion(tile: slide.to, facing: entries[i].motion.facing)
            if entries[i].told != slide.to { entries[i].motion.moveTo(entries[i].told) }
        }
    }

    /// Sizes and places every rival. `waterRect` gives the water a swimmer stands in (nil: a pit, no ring).
    func place(course: PlazaRaceCourse, side s: CGFloat, margin: CGFloat, worldH: CGFloat, ms: Int, clock: TimeInterval, reduceMotion: Bool,
               context: PlazaActorContext, box: CGSize, starsWidth: CGFloat, effectArt: PlazaRaceEffectArt, waterRect: (TilePoint) -> CGRect?) {
        self.clock = clock
        for entry in entries {
            let motion = entry.motion, actor = entry.actor
            let foot = Self.drawnFoot(entry, clock: clock)
            let sliding = entry.slide != nil
            let pose = PlazaPose.choice(facing: motion.facing, isWalking: motion.isWalking && !sliding, clock: clock)
            actor.fitted = CGSize(width: box.width * s, height: box.height * s)
            let swimming = sliding ? course.isSoft(Self.drawnTile(entry, clock: clock))
                : motion.currentStep.map { course.isSoft($0.from) && course.isSoft($0.to) } ?? course.isSoft(motion.tile)
            let water = swimming ? waterRect(Self.drawnTile(entry, clock: clock)) : nil
            actor.showsSwimRing = water != nil
            let sink = swimming && actor.fullSpriteHeight > 0 ? PlazaPond.swimSink(spriteHeight: actor.fullSpriteHeight) : 0
            // Protected: 40 % for half of every 400 ms, as mine (`isMe` only sets that floor).
            let dim = entry.run?.protected == true && (reduceMotion || ms % 400 < 200)
            actor.place(foot: CGPoint(x: (margin + foot.x) * s, y: foot.y * s), pose: pose, in: context,
                        concealment: dim ? 1 : 0, isMe: true, swimSink: sink, waterRect: water)
            if entry.run?.stunned == true || entry.slowUntil.map({ clock < $0 }) == true {
                let top = actor.visibleSpriteHeight > 0 ? actor.visibleSpriteHeight : box.height * s
                entry.stars.place(head: CGPoint(x: actor.characterX, y: actor.characterY + top), width: starsWidth * s,
                                  z: actor.characterZ, clock: clock, spins: !reduceMotion)
            } else {
                entry.stars.hide()
            }
            entry.fx.place(clock: clock, foot: foot, art: effectArt,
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
