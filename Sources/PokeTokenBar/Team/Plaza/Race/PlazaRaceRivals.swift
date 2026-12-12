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

/// The other runners on the course: each has one actor, one remote motion and one set of stars, made when it appears and
/// removed when it is gone. Nothing is made per frame.
@MainActor final class PlazaRaceRivals {
    private struct Entry {
        let id: String
        let actor: PlazaActor
        let stars: PlazaRaceStars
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
                let entry = Entry(id: rival.id, actor: PlazaActor(name: rival.nickname, color: rival.color), stars: PlazaRaceStars(),
                                  motion: PlazaRemoteMotion(tile: told, facing: run?.facing ?? .up), told: told, run: run)
                entry.actor.attach(world: world, camera: camera)
                world.addChild(entry.stars.root)
                kept.append(entry)
            }
        }
        for gone in entries where !kept.contains(where: { $0.id == gone.id }) {
            gone.actor.detach()
            gone.stars.root.removeFromParent()
        }
        entries = kept
    }

    func setFrames(_ id: String, _ frames: PlazaCharacterFrames) { actor(id)?.setFrames(frames) }
    func actor(_ id: String) -> PlazaActor? { entries.first { $0.id == id }?.actor }
    func stars(_ id: String) -> PlazaRaceStars? { entries.first { $0.id == id }?.stars }

    /// The rivals as my screen knows them: told tiles block, the tile each is drawn on is aimed at.
    var field: PlazaRaceField {
        PlazaRaceField(rivals: entries.map {
            .init(id: $0.id, tile: $0.told, drawn: Self.bodyTile($0.motion), stunned: $0.run?.stunned == true,
                  protected: $0.run?.protected == true, away: $0.run?.away == true, finishMs: $0.run?.finishMs)
        })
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

    /// Follows the told tiles by `dt` seconds and turns the walking pictures.
    func advance(by dt: TimeInterval, course: PlazaRaceCourse, clock: TimeInterval) {
        for i in entries.indices {
            entries[i].motion.advance(by: dt, stepDuration: { from, to, _ in Self.stepDuration(course, from, to) })
            let pose = PlazaPose.choice(facing: entries[i].motion.facing, isWalking: entries[i].motion.isWalking, clock: clock)
            entries[i].actor.animate(by: dt, useBack: pose.useBack)
        }
    }

    /// Sizes and places every rival. `waterRect` gives the water a swimmer stands in (nil: a pit, no ring).
    func place(course: PlazaRaceCourse, side s: CGFloat, margin: CGFloat, worldH: CGFloat, ms: Int, clock: TimeInterval, reduceMotion: Bool,
               context: PlazaActorContext, box: CGSize, starsWidth: CGFloat, waterRect: (TilePoint) -> CGRect?) {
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
        }
    }

    /// In tiles: column + 0.5, row + 0.875, between two while stepping (as `PlazaRaceRunner.foot`).
    private static func foot(_ motion: PlazaRemoteMotion) -> CGPoint {
        guard let s = motion.currentStep else { return CGPoint(x: Double(motion.tile.x) + 0.5, y: Double(motion.tile.y) + 0.875) }
        return CGPoint(x: Double(s.from.x) + Double(s.to.x - s.from.x) * s.progress + 0.5,
                       y: Double(s.from.y) + Double(s.to.y - s.from.y) * s.progress + 0.875)
    }
}
