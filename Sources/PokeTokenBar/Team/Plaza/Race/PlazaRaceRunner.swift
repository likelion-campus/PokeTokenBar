import Foundation

extension PlazaRace {
    static let step = 0.2, plungeStep = 0.36, swimStep = 0.33, iceStep = 0.12, knockStep = 0.07   // seconds a tile
    static let logKnock = 3, logStun = 800, ballKnock = 2, ballStun = 600, protection = 2000      // tiles, ms
    static let maxFrame = 50, longGap = 1000                                                       // ms
    static let slowTime = 4000, timeBombFuse = 3000, timeBombUrgent = 1000, timeBombStun = 1500, gatherMin = 800, gatherMax = 1500   // ms
    static let slowFactor = 2.0, gatherSpeed = 40.0                                       // times as long a step; tiles a second
    static let bumpStun = 1000, actionInterval = 300   // ms
    static let jumpTime = 360, jumpRest = 300           // ms: in the air (the plaza's jump, `PlazaActor.jumpDuration`), then before the next
}

/// One character on the course: walks, swims, slides on ice, is knocked about and finishes. Values only; the time is
/// the ms since the start, handed in by the caller.
struct PlazaRaceRunner: Sendable {
    private(set) var finishedAt: Int?
    /// Whether the roll the last `advance` returned knocked me (false: I was in the air and cleared it; the caller still spends it).
    private(set) var rollKnocked = false
    private var walker: PlazaWalker
    /// The keys the player holds, oldest first. The walker only hears of them while it may walk.
    private var keys: [PlazaDirection] = []
    /// Which of `keys` the walker has been told about.
    private var sent: Set<PlazaDirection> = []
    /// The walker has no keys: before the start and during a stun. They are pressed again when that is over.
    private var inputCleared = true
    private var started = false
    private var stunnedUntil = PlazaRaceRunner.never, protectedUntil = PlazaRaceRunner.never
    /// Tiles of a knock still to go. The walker's push carries them (and on across ice).
    private var knockLeft = 0
    /// The step under way ends on ice, so a slide follows it.
    private var stepsOntoIce = false
    /// The jump in the air from `jumpStart` for `jumpTime`; the next one may start `jumpRest` after the landing.
    private var jumpStart = PlazaRaceRunner.never
    /// Hill waves that reached me in the air: they never hit me, until they have left their hill.
    private var cleared: Set<PlazaRaceHazards.LogWave> = []
    /// Whether the body was in soft ground at the last `advance` (a swimmer does not jump).
    private var swimming = false
    /// Slow ends at `slowedUntil`. A time bomb ticks until `bombEnd`; `blastedAt` is the fuse end of the last one that went off.
    private var slowedUntil = PlazaRaceRunner.never
    private var bombEnd: Int?
    private(set) var blastedAt: Int?
    /// A gather runs from `gatherStart` to `gatherEnd`; the walker already stands on the landing tile and `foot` is drawn from `gatherFoot`.
    private var gatherStart = PlazaRaceRunner.never, gatherEnd = PlazaRaceRunner.never
    private var gatherFoot = CGPoint.zero
    /// The time of the last `advance`, for the gather's `foot`.
    private var clock = 0
    private static let never = Int.min / 2
    /// A push is cut short by the first tile it may not enter, so its length only has to be large.
    private static let pushTiles = 1000

    init(start: TilePoint) { walker = PlazaWalker(tile: start, facing: .up) }

    var tile: TilePoint { walker.tile }
    var facing: PlazaDirection { walker.facing }
    var isMoving: Bool { walker.isWalking }

    /// The tile most of the body is on: a step's start until it is half done, then its target.
    var bodyTile: TilePoint {
        guard let s = walker.currentStep else { return walker.tile }
        return s.progress < 0.5 ? s.from : s.to
    }

    /// In tiles: column + 0.5, row + 0.875, between two while stepping.
    var foot: CGPoint {
        if isGathering(at: clock) {
            let p = min(1, max(0, Double(clock - gatherStart) / Double(gatherEnd - gatherStart)))
            let to = CGPoint(x: Double(tile.x) + 0.5, y: Double(tile.y) + 0.875)
            return CGPoint(x: gatherFoot.x + (to.x - gatherFoot.x) * p, y: gatherFoot.y + (to.y - gatherFoot.y) * p)
        }
        guard let s = walker.currentStep else { return CGPoint(x: Double(tile.x) + 0.5, y: Double(tile.y) + 0.875) }
        return CGPoint(x: Double(s.from.x) + Double(s.to.x - s.from.x) * s.progress + 0.5,
                       y: Double(s.from.y) + Double(s.to.y - s.from.y) * s.progress + 0.875)
    }

    /// Soft ground while standing; while stepping, when both ends are soft (as the plaza decides it).
    func isSwimming(_ course: PlazaRaceCourse) -> Bool {
        guard let s = walker.currentStep else { return course.isSoft(tile) }
        return course.isSoft(s.from) && course.isSoft(s.to)
    }

    func isStunned(at ms: Int) -> Bool { ms < stunnedUntil }
    func isProtected(at ms: Int) -> Bool { ms < protectedUntil }
    func isSlowed(at ms: Int) -> Bool { ms < slowedUntil }
    func isGathering(at ms: Int) -> Bool { ms < gatherEnd }
    var bombFuseEnd: Int? { bombEnd }
    /// C and V (and the hazards) pass a protected runner by; items do not (rework spec §5.3).
    func isImmune(at ms: Int) -> Bool { ms < protectedUntil }

    func isAirborne(at ms: Int) -> Bool { ms >= jumpStart && ms < jumpStart + PlazaRace.jumpTime }

    /// A jump from `ms`: false, and nothing changes, while airborne, within `jumpRest` of the last landing, swimming, stunned, knocked,
    /// gathered or finished. The walk goes on; only the logs of the hills and the big logs are cleared (see `advance`).
    @discardableResult
    mutating func jump(at ms: Int) -> Bool {
        guard finishedAt == nil, !swimming, !isStunned(at: ms), !isGathering(at: ms), knockLeft == 0,
              ms >= jumpStart + PlazaRace.jumpTime + PlazaRace.jumpRest else { return false }
        jumpStart = ms
        return true
    }

    // MARK: teammates

    /// A teammate's C or V: knocked as a hazard knocks it, stunned `stun`, protected from the moment of the hit.
    mutating func bumped(_ d: PlazaDirection, tiles: Int, stun: Int, at ms: Int) {
        guard finishedAt == nil else { return }
        knock(d, tiles: tiles, stun: stun, at: ms)
    }

    /// The puller makes room: one tile, no stun, no protection; nothing if that tile is blocked.
    mutating func stepBack(_ d: PlazaDirection) {
        guard finishedAt == nil else { return }
        knockLeft = 1
        walker.push(d, tiles: Self.pushTiles)
    }

    // MARK: items

    /// Half speed for `slowTime` from now; a second one counts from its own time.
    mutating func slowed(at ms: Int) {
        guard finishedAt == nil else { return }
        slowedUntil = ms + PlazaRace.slowTime
    }

    /// A time bomb that goes off `timeBombFuse` from now wherever I am. False, and nothing changes, when one ticks or I finished.
    @discardableResult
    mutating func bombed(at ms: Int) -> Bool {
        guard finishedAt == nil, bombEnd == nil else { return false }
        bombEnd = ms + PlazaRace.timeBombFuse
        return true
    }

    /// Slides to `t` in a straight line: ends any knock or slide, a stun runs on. Ignored while one runs.
    mutating func gathered(to t: TilePoint, at ms: Int) {
        guard finishedAt == nil, !isGathering(at: ms) else { return }
        gatherFoot = foot
        gatherStart = ms
        gatherEnd = ms + Self.gatherMs(from: tile, to: t)
        walker = PlazaWalker(tile: t, facing: walker.facing)
        sent.removeAll()
        inputCleared = true
        knockLeft = 0
        stepsOntoIce = false
    }

    static func gatherMs(from: TilePoint, to: TilePoint) -> Int {
        let tiles = Double(max(abs(to.x - from.x), abs(to.y - from.y)))
        return min(PlazaRace.gatherMax, max(PlazaRace.gatherMin, Int((tiles / PlazaRace.gatherSpeed * 1000).rounded())))
    }

    // MARK: keys

    mutating func press(_ d: PlazaDirection) {
        keys.removeAll { $0 == d }
        keys.append(d)
        guard mayWalk, !inSlide else { return }
        sent.insert(d)
        walker.press(d)
    }

    mutating func release(_ d: PlazaDirection) {
        keys.removeAll { $0 == d }
        guard mayWalk else { return }
        sent.remove(d)
        walker.release(d)
    }

    mutating func releaseAll() {
        keys.removeAll()
        guard mayWalk else { return }
        sent.removeAll()
        walker.releaseAll()
    }

    private var mayWalk: Bool { started && !inputCleared && finishedAt == nil }

    /// A push is pending or running, a slide about to start (the step onto ice) included: no key reaches the walker,
    /// or the tap it leaves behind would walk a step after the key is let go.
    private var inSlide: Bool { knockLeft > 0 || (walker.isWalking && (walker.isSliding || stepsOntoIce)) }

    // MARK: time

    /// `others`: tiles other runners stand on (empty alone). `speedUp`: 1 for the leader. `rolls`: the big logs others rolled that have not
    /// hit me yet; one that reaches me knocks me like a log (even while protected: items ignore protection) and is returned, so the caller
    /// can spend it and it hits me once.
    @discardableResult
    mutating func advance(from: Int, to: Int, course: PlazaRaceCourse, others: Set<TilePoint> = [], speedUp: Double = 1,
                          rolls: [PlazaRaceHazards.Roll] = []) -> PlazaRaceHazards.Roll? {
        guard to >= 0 else { return nil }
        rollKnocked = false
        started = true
        clock = to
        var t = to - max(0, min(to - max(from, 0), PlazaRace.maxFrame))
        let first = t
        while t < to {
            explodeIfDue(at: t)
            resume(at: t)
            var end = to
            if let b = bombEnd, b > t, b < end { end = b }
            if isGathering(at: t), gatherEnd < end { end = gatherEnd }
            if inputCleared, stunnedUntil > t, stunnedUntil < end { end = stunnedUntil }
            if !isGathering(at: t) { move(t, end, course, others, speedUp) }
            t = end
        }
        if t == first { resume(at: first) }
        swimming = isSwimming(course)
        guard finishedAt == nil else { return nil }
        guard !isGathering(at: to) else { return nil }   // nothing judges a runner on its slide, and it does not finish on it
        if bodyTile.y <= PlazaRace.finishLine {
            finishedAt = to
            knockLeft = 0
            walker.clearInput()
            bombEnd = nil
            return nil
        }
        explodeIfDue(at: to)
        let lo = max(to - from > PlazaRace.longGap ? to - 1 : from, gatherEnd - 1)
        // A cleared wave is forgotten only once it cannot be found in this window (it has left its hill by the window's start).
        cleared = cleared.filter { !PlazaRaceHazards.hasLeft($0, course: course, at: lo) }
        // Contact is found as ever (no runner slips through a wave); what changes is that one in the air at the moment of contact is
        // cleared: no knock, and the wave or big log never hits me afterwards (rework spec §5.7). A ball is not jumpable.
        if let roll = PlazaRaceHazards.rollHit(course, tile: bodyTile, from: lo, to: to, rolls: rolls) {
            if !isAirborne(at: PlazaRaceHazards.rollContact(roll, tile: bodyTile, from: lo)) {
                knock(.down, tiles: PlazaRace.logKnock, stun: PlazaRace.logStun, at: to)
                rollKnocked = true
            }
            return roll
        }
        let hitFrom = max(lo, protectedUntil - 1)
        var hit = PlazaRaceHazards.hit(course, tile: bodyTile, from: hitFrom, to: to, skipping: cleared)
        while case .log(let hill, let wave)? = hit,
              isAirborne(at: PlazaRaceHazards.logContact(course, hill: hill, wave: wave, tile: bodyTile, from: hitFrom)) {
            cleared.insert(PlazaRaceHazards.LogWave(hill: hill, wave: wave))
            hit = PlazaRaceHazards.hit(course, tile: bodyTile, from: hitFrom, to: to, skipping: cleared)
        }
        if let hit {
            switch hit {
            case .log: knock(.down, tiles: PlazaRace.logKnock, stun: PlazaRace.logStun, at: to)
            case .ball(let d): knock(d, tiles: PlazaRace.ballKnock, stun: PlazaRace.ballStun, at: to)
            }
        } else if PlazaRaceHazards.isClosedDoor(course, bodyTile, at: to), knockLeft == 0, !walker.isSliding {
            knockLeft = 1
            walker.push(.down, tiles: Self.pushTiles)   // no stun, no protection
        }
        return nil
    }

    /// A time bomb whose fuse is over at `ms` goes off at its fuse end: stunned and protected like a hit, not knocked.
    private mutating func explodeIfDue(at ms: Int) {
        guard let b = bombEnd, b <= ms else { return }
        bombEnd = nil
        blastedAt = b
        stunnedUntil = b + PlazaRace.timeBombStun
        protectedUntil = b + PlazaRace.protection
        inputCleared = true
        sent.removeAll()
        walker.clearInput()
    }

    private mutating func knock(_ d: PlazaDirection, tiles: Int, stun: Int, at ms: Int) {
        stunnedUntil = ms + stun
        protectedUntil = ms + PlazaRace.protection
        inputCleared = true
        sent.removeAll()
        walker.clearInput()
        knockLeft = tiles
        walker.push(d, tiles: Self.pushTiles)
    }

    /// After a stun, or at the start: the walker may be told of the held keys again (`move` does it once no push is under way).
    private mutating func resume(at ms: Int) {
        guard inputCleared, started, finishedAt == nil, !isStunned(at: ms), !isGathering(at: ms) else { return }
        inputCleared = false
    }

    private mutating func move(_ a: Int, _ b: Int, _ course: PlazaRaceCourse, _ others: Set<TilePoint>, _ speedUp: Double) {
        guard finishedAt == nil || walker.isWalking else { return }
        // The keys held through a stun or a slide, in order, once nothing pushes the walker any more.
        if mayWalk, !inSlide { for d in keys where !sent.contains(d) { sent.insert(d); walker.press(d) } }
        let done = finishedAt != nil
        var left = knockLeft, knocking = false
        let slow = b < slowedUntil
        func may(_ t: TilePoint) -> Bool {
            !course.blocks(t) && !others.contains(t) && !PlazaRaceHazards.isClosedDoor(course, t, at: b)
        }
        walker.advance(by: Double(b - a) / 1000, canEnterFrom: { _, to in
            knocking = false
            return !done && may(to)
        }, canPushInto: { from, to in
            guard !done, may(to) else { left = 0; return false }
            if left > 0 {
                knocking = true
                left = course.isSoft(to) ? 0 : left - 1   // a knock ends in the first soft tile
                return true
            }
            knocking = false
            return course.floor(at: from) == .ice && !course.isSoft(from)   // a slide goes on over ice, one tile past it
        }, stepDuration: { from, to, _ in
            if knocking { return PlazaRace.knockStep }
            return Self.plainStep(from, to, course, speedUp) * (slow ? PlazaRace.slowFactor : 1)
        })
        knockLeft = left
        stepsOntoIce = false
        // A step onto ice goes on sliding the way it went; the push is asked again at each tile.
        if !done, let s = walker.currentStep, !walker.isSliding, course.floor(at: s.to) == .ice, !course.isSoft(s.to) {
            stepsOntoIce = true
            guard left == 0 else { return }
            walker.push(s.to.x > s.from.x ? .right : s.to.x < s.from.x ? .left : s.to.y > s.from.y ? .down : .up, tiles: Self.pushTiles)
        }
    }

    /// Seconds a step takes before the slow's doubling.
    private static func plainStep(_ from: TilePoint, _ to: TilePoint, _ course: PlazaRaceCourse, _ speedUp: Double) -> Double {
        let soft = course.isSoft(from), intoSoft = course.isSoft(to)
        if intoSoft && !soft { return PlazaRace.plungeStep }
        let base = soft && intoSoft ? PlazaRace.swimStep : course.floor(at: from) == .ice ? PlazaRace.iceStep : PlazaRace.step
        return base / speedUp
    }
}
