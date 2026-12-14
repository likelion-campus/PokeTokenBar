import Foundation

/// A teammate's move in the race, as it travels. The victim's PC judges it.
struct PlazaRaceSignal: Codable, Equatable, Sendable {
    enum Action: String, Codable, Sendable { case tackle, pull, hit, overtake, bigLog, timeBomb, gather, slow, blackout }
    var game: String
    var round: Int
    var action: Action
    var target: String?
    var direction: PlazaDirection?
    var tiles: Int?
    /// The sender's tile when sent.
    var tile: TilePoint
    /// An item's victims (every item but the big log), as the sender claims them (the receiver acts only on its own id).
    var targets: [String]? = nil

    /// A received signal, kept only when every field is in range.
    static func accepted(_ s: PlazaRaceSignal?) -> PlazaRaceSignal? {
        guard let s, !s.game.isEmpty, s.game.utf8.count <= TeamWire.maxFieldBytes,
              (1...PlazaRace.rounds).contains(s.round),
              (0..<PlazaRace.columns).contains(s.tile.x), (0..<PlazaRace.maxRows).contains(s.tile.y),
              s.target.map({ !$0.isEmpty && $0.utf8.count <= TeamWire.maxFieldBytes }) ?? true else { return nil }
        if let ids = s.targets {
            guard (1...(PlazaRace.maxPlayers - 1)).contains(ids.count),
                  ids.allSatisfy({ !$0.isEmpty && $0.utf8.count <= TeamWire.maxFieldBytes }) else { return nil }
        }
        switch s.action {
        case .tackle, .pull, .hit:
            guard s.target != nil, s.direction != nil, let n = s.tiles, TeamEmote.pushTileRange.contains(n) else { return nil }
        case .overtake:
            guard s.target != nil else { return nil }
        case .timeBomb, .gather, .slow, .blackout:
            guard s.targets != nil else { return nil }
        case .bigLog:
            guard s.targets == nil else { return nil }
        }
        if let n = s.tiles, !TeamEmote.pushTileRange.contains(n) { return nil }
        return s
    }
}

/// The sender's side of C, V and Space, built on the plaza's own targeting so the plaza and the race agree.
enum PlazaRaceMoves {
    private static func signal(_ game: String, _ round: Int, _ action: PlazaRaceSignal.Action, me: TilePoint, target: String,
                               direction: PlazaDirection?, tiles: Int?) -> PlazaRaceSignal {
        PlazaRaceSignal(game: game, round: round, action: action, target: target, direction: direction, tiles: tiles, tile: me)
    }

    /// C on land: the nearest touching runner is knocked away from me, `stage` tiles.
    static func tackle(game: String, round: Int, me: TilePoint, facing: PlazaDirection, stage: Int, field: PlazaRaceField) -> PlazaRaceSignal? {
        let mine = PlazaBody(foot: me, size: 1), targets = field.targets
        guard let id = PlazaTargeting.member(me: mine, facing: facing, members: targets), let body = targets[id] else { return nil }
        let d = mine.touches(body) ? PlazaTargeting.turn(from: me, to: body.foot, facing: facing) : facing
        return signal(game, round, .tackle, me: me, target: id, direction: d, tiles: TeamEmote.pushTiles(stage))
    }

    /// C in water or a pit: pulls a runner on the bank under. `stepBack` is where I make room, when the pull lands on my own tile.
    static func pull(game: String, round: Int, me: TilePoint, facing: PlazaDirection, field: PlazaRaceField, course: PlazaRaceCourse, ms: Int)
        -> (signal: PlazaRaceSignal, stepBack: PlazaDirection?)? {
        let blocking = field.blocking
        guard let hit = PlazaPullUnder.target(me: me, facing: facing, members: field.targets.mapValues(\.foot), isWater: course.isSoft,
                                              isWalkable: { !course.blocks($0) && !PlazaRaceHazards.isClosedDoor(course, $0, at: ms) },
                                              isFree: { !blocking.contains($0) }) else { return nil }
        return (signal(game, round, .pull, me: me, target: hit.id, direction: hit.pull.direction, tiles: hit.pull.tiles),
                hit.pull.stepsBack ? hit.pull.direction : nil)
    }

    /// V: a ball flies ahead; a signal only when it ends on a runner.
    static func throwBall(game: String, round: Int, me: TilePoint, facing: PlazaDirection, stage: Int, field: PlazaRaceField,
                          course: PlazaRaceCourse, ms: Int) -> (signal: PlazaRaceSignal?, shot: PlazaSnowballShot)? {
        guard let shot = PlazaSnowball.aim(from: me, facing: facing, bodies: field.targets,
                                           blocks: { course.blocks($0) || PlazaRaceHazards.isClosedDoor(course, $0, at: ms) }) else { return nil }
        guard case .actor(let id?, _) = shot.end else { return (nil, shot) }
        return (signal(game, round, .hit, me: me, target: id, direction: shot.direction, tiles: TeamEmote.pushTiles(stage)), shot)
    }

    /// Space: step past the runner ahead (or beside me), who is pulled behind.
    static func overtake(game: String, round: Int, me: TilePoint, facing: PlazaDirection, field: PlazaRaceField, course: PlazaRaceCourse, ms: Int)
        -> PlazaRaceSignal? {
        let ahead = PlazaWalker.offset(me, .up)
        var order: [PlazaDirection] = [.up]
        if facing == .left || facing == .right { order.append(facing) }
        order += [.left, .right].filter { !order.contains($0) }
        let targets = field.targets
        guard let id = order.lazy.compactMap({ d in targets.first { $0.value.foot == PlazaWalker.offset(me, d) }?.key }).first,
              !course.blocks(ahead), !PlazaRaceHazards.isClosedDoor(course, ahead, at: ms),
              !field.rivals.contains(where: { $0.id != id && $0.finishMs == nil && !$0.away && ($0.tile == ahead || $0.drawn == ahead) })
        else { return nil }
        return signal(game, round, .overtake, me: me, target: id, direction: nil, tiles: nil)
    }
}

// MARK: the victim's PC judges (spec §4)

extension PlazaRaceMoves {
    enum Effect: Equatable { case bump(PlazaDirection, tiles: Int), overtaken(to: TilePoint) }

    /// Applies a tackle, pull or overtake aimed at me, or returns nil (ignored, or a hit, which lands later). `sender`: the sender's tiles on my
    /// screen (drawn, last told) plus `signal.tile`. Ignored when I am finished or immune (protected), or before ms 0.
    static func receive(_ s: PlazaRaceSignal, by runner: inout PlazaRaceRunner, sender: [TilePoint], course: PlazaRaceCourse,
                        field: PlazaRaceField, finishable: Set<TilePoint>, ms: Int) -> Effect? {
        guard ms >= 0, runner.finishedAt == nil, !runner.isImmune(at: ms) else { return nil }
        let me = runner.bodyTile
        switch s.action {
        case .tackle:
            guard let d = s.direction, let n = s.tiles,
                  sender.contains(where: { PlazaBomb.reaches(PlazaBody(foot: $0, size: 1), PlazaBody(foot: me, size: 1)) }) else { return nil }
            runner.bumped(d, tiles: n, stun: PlazaRace.bumpStun, at: ms)
            return .bump(d, tiles: n)
        case .pull:
            // R7: the first soft tile on the line toward the puller, within tiles + slack; never from soft ground.
            guard let d = s.direction, let n = s.tiles, !course.isSoft(me) else { return nil }
            var t = me
            for k in 1...(n + PlazaBomb.passSlack) {
                t = PlazaWalker.offset(t, d)
                if course.blocks(t) { return nil }
                if course.isSoft(t) {
                    runner.bumped(d, tiles: k, stun: PlazaRace.bumpStun, at: ms)
                    return .bump(d, tiles: k)
                }
            }
            return nil
        case .overtake:
            guard sender.contains(where: { abs($0.x - me.x) + abs($0.y - me.y) <= 1 + PlazaBomb.passSlack }) else { return nil }
            // R10: behind the overtaker's old tile if it is free and can still reach the finish, otherwise onto the old tile.
            let behind = PlazaWalker.offset(s.tile, .down)
            let taken = field.blocking.subtracting(sender)
            let free = !course.blocks(behind) && !PlazaRaceHazards.isClosedDoor(course, behind, at: ms) && !taken.contains(behind)
            let to = free && finishable.contains(behind) ? behind : s.tile
            runner.overtaken(to: to, at: ms)
            return .overtaken(to: to)
        case .hit, .bigLog, .timeBomb, .gather, .slow, .blackout:
            return nil
        }
    }

    /// A hit lands when it arrives (R8), if I am on its line; applies it.
    static func land(_ s: PlazaRaceSignal, on runner: inout PlazaRaceRunner, course: PlazaRaceCourse, ms: Int) -> Effect? {
        guard s.action == .hit, ms >= 0, runner.finishedAt == nil, !runner.isImmune(at: ms),
              let d = s.direction, let n = s.tiles else { return nil }
        let me = runner.bodyTile
        // On the line, or one tile sideways of it.
        let sideways: [(Int, Int)] = d == .up || d == .down ? [(0, 0), (-1, 0), (1, 0)] : [(0, 0), (0, -1), (0, 1)]
        let blocks: (TilePoint) -> Bool = { course.blocks($0) || PlazaRaceHazards.isClosedDoor(course, $0, at: ms) }
        let on = sideways.contains { dx, dy in
            let body = PlazaBody(foot: TilePoint(x: me.x + dx, y: me.y + dy), size: 1)
            return PlazaSnowball.trace(thrower: s.tile, target: body, direction: d, blocks: blocks).hit != nil
        }
        guard on else { return nil }
        runner.bumped(d, tiles: n, stun: PlazaRace.bumpStun, at: ms)
        return .bump(d, tiles: n)
    }

    /// How long a throw is in the air: its distance in tiles (capped at `PlazaSnowball.maxFrames`) × one frame.
    static func flightMs(_ s: PlazaRaceSignal, to me: TilePoint) -> Int {
        let tiles = min(max(abs(s.tile.x - me.x) + abs(s.tile.y - me.y), 1), PlazaSnowball.maxFrames)
        return Int((Double(tiles) * PlazaSnowball.frameDuration * 1000).rounded())
    }
}
