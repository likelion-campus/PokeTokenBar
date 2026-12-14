import Foundation

extension PlazaRace {
    static let step = 0.2, plungeStep = 0.36, swimStep = 0.33, iceStep = 0.12, knockStep = 0.07   // seconds a tile
    static let logKnock = 3, logStun = 800, ballKnock = 2, ballStun = 600, protection = 2000      // tiles, ms
    static let maxFrame = 50, longGap = 1000                                                       // ms
    static let shieldTime = 5000, sprintTime = 3000, swapWait = 1000, bombStun = 1500   // ms
    static let sprintStep = 0.12                                                          // seconds a land tile
    static let slowTime = 4000, timeBombFuse = 3000, timeBombUrgent = 1000, timeBombStun = 1500, gatherMin = 500, gatherMax = 1500   // ms
    static let slowFactor = 2.0, gatherSpeed = 60.0                                       // times as long a step; tiles a second
    static let bumpStun = 1000, overtakeStun = 500, overtakeCooldown = 3000, overtakeLock = 1500, actionInterval = 300   // ms
}

/// One character on the course: walks, swims, slides on ice, is knocked about and finishes. Values only; the time is
/// the ms since the start, handed in by the caller.
struct PlazaRaceRunner: Sendable {
    private(set) var finishedAt: Int?
    private var walker: PlazaWalker
    /// The keys the player holds, oldest first. The walker only hears of them while it may walk.
    private var keys: [PlazaDirection] = []
    /// Which of `keys` the walker has been told about.
    private var sent: Set<PlazaDirection> = []
    /// The walker has no keys: before the start and during a stun. They are pressed again when that is over.
    private var inputCleared = true
    private var started = false
    private var stunnedUntil = PlazaRaceRunner.never, protectedUntil = PlazaRaceRunner.never
    /// The shield and the swap's hold (still and immune, not stunned) and the sprint each run until these times.
    private var shieldedUntil = PlazaRaceRunner.never, holdUntil = PlazaRaceRunner.never, sprintUntil = PlazaRaceRunner.never
    /// Tiles of a knock still to go. The walker's push carries them (and on across ice).
    private var knockLeft = 0
    /// The step under way ends on ice, so a slide follows it.
    private var stepsOntoIce = false
    /// No overtake before this time: the cooldown after one's own, the lock after being overtaken.
    private var overtakeFrom = PlazaRaceRunner.never
    /// The tile an overtake steps onto though a runner stands on it, until that push ends.
    private var passThrough: TilePoint?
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
    func isShielded(at ms: Int) -> Bool { ms < shieldedUntil }
    func isHolding(at ms: Int) -> Bool { ms < holdUntil }
    func isSlowed(at ms: Int) -> Bool { ms < slowedUntil }
    func isGathering(at ms: Int) -> Bool { ms < gatherEnd }
    var bombFuseEnd: Int? { bombEnd }
    func isImmune(at ms: Int) -> Bool { ms < immuneUntil }
    private var immuneUntil: Int { max(protectedUntil, shieldedUntil, holdUntil) }
    /// Input stays cleared until the stun or the hold is over, whichever ends later.
    private var inputBlockedUntil: Int { max(stunnedUntil, holdUntil) }

    func canOvertake(at ms: Int) -> Bool { started && finishedAt == nil && !isStunned(at: ms) && !isHolding(at: ms) && ms >= overtakeFrom }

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

    /// One tile up at `knockStep`, through whoever stands there.
    mutating func overtake(at ms: Int) {
        guard canOvertake(at: ms) else { return }
        overtakeFrom = ms + PlazaRace.overtakeCooldown
        passThrough = TilePoint(x: tile.x, y: tile.y - 1)
        knockLeft = 1
        walker.push(.up, tiles: Self.pushTiles)
    }

    /// Pulled behind an overtaker: stands on `t`, stops, is protected, and may not overtake for a while.
    mutating func overtaken(to t: TilePoint, at ms: Int) {
        guard finishedAt == nil else { return }
        walker = PlazaWalker(tile: t, facing: walker.facing)
        sent.removeAll()
        inputCleared = true
        knockLeft = 0
        stepsOntoIce = false
        passThrough = nil
        stunnedUntil = ms + PlazaRace.overtakeStun
        protectedUntil = ms + PlazaRace.protection
        overtakeFrom = max(overtakeFrom, ms + PlazaRace.overtakeLock)
    }

    // MARK: items

    mutating func shield(at ms: Int) {
        guard finishedAt == nil else { return }
        shieldedUntil = ms + PlazaRace.shieldTime
    }

    mutating func sprint(at ms: Int) {
        guard finishedAt == nil else { return }
        sprintUntil = ms + PlazaRace.sprintTime
    }

    /// The swap's wait: still and immune, not stunned. The step under way finishes.
    mutating func hold(at ms: Int) {
        guard finishedAt == nil else { return }
        holdUntil = ms + PlazaRace.swapWait
        inputCleared = true
        sent.removeAll()
        walker.clearInput()
    }

    /// Put on `t` by a swap: ends a hold and any knock or slide under way; a stun runs on.
    mutating func moved(to t: TilePoint, protected: Bool, at ms: Int) {
        guard finishedAt == nil else { return }
        walker = PlazaWalker(tile: t, facing: walker.facing)
        sent.removeAll()
        inputCleared = true
        knockLeft = 0
        stepsOntoIce = false
        passThrough = nil
        holdUntil = PlazaRaceRunner.never
        if protected { protectedUntil = ms + PlazaRace.protection }
    }

    /// A bomb's stop: stunned and protected, but not knocked.
    mutating func stopped(for stun: Int, at ms: Int) {
        guard finishedAt == nil else { return }
        stunnedUntil = ms + stun
        protectedUntil = ms + PlazaRace.protection
        inputCleared = true
        sent.removeAll()
        walker.clearInput()
    }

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
        passThrough = nil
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

    /// `others`: tiles other runners stand on (empty alone). `speedUp`: 1 for the leader. `drops`: the rolled logs and bombs to be judged.
    mutating func advance(from: Int, to: Int, course: PlazaRaceCourse, others: Set<TilePoint> = [], speedUp: Double = 1, drops: PlazaRaceHazards.Drops = .init()) {
        guard to >= 0 else { return }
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
            if inputCleared, inputBlockedUntil > t, inputBlockedUntil < end { end = inputBlockedUntil }
            if !isGathering(at: t) { move(t, end, course, others, speedUp) }
            t = end
        }
        if t == first { resume(at: first) }
        guard finishedAt == nil else { return }
        if bodyTile.y <= PlazaRace.finishLine {
            finishedAt = to
            knockLeft = 0
            walker.clearInput()
            bombEnd = nil
            return
        }
        explodeIfDue(at: to)
        guard !isGathering(at: to) else { return }   // nothing judges a runner on its slide
        let lo = max(to - from > PlazaRace.longGap ? to - 1 : from, immuneUntil - 1, gatherEnd - 1)
        if let hit = PlazaRaceHazards.hit(course, tile: bodyTile, from: lo, to: to, drops: drops) {
            switch hit {
            case .log: knock(.down, tiles: PlazaRace.logKnock, stun: PlazaRace.logStun, at: to)
            case .ball(let d): knock(d, tiles: PlazaRace.ballKnock, stun: PlazaRace.ballStun, at: to)
            case .bomb: stopped(for: PlazaRace.bombStun, at: to)
            }
        } else if PlazaRaceHazards.isClosedDoor(course, bodyTile, at: to), knockLeft == 0, !walker.isSliding {
            knockLeft = 1
            walker.push(.down, tiles: Self.pushTiles)   // no stun, no protection
        }
    }

    /// A time bomb whose fuse is over at `ms` goes off at its fuse end: stunned and protected like a hit, not knocked.
    private mutating func explodeIfDue(at ms: Int) {
        guard let b = bombEnd, b <= ms else { return }
        bombEnd = nil
        blastedAt = b
        stopped(for: PlazaRace.timeBombStun, at: b)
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
        guard inputCleared, started, finishedAt == nil, !isStunned(at: ms), !isHolding(at: ms), !isGathering(at: ms) else { return }
        inputCleared = false
    }

    private mutating func move(_ a: Int, _ b: Int, _ course: PlazaRaceCourse, _ others: Set<TilePoint>, _ speedUp: Double) {
        guard finishedAt == nil || walker.isWalking else { return }
        // The keys held through a stun or a slide, in order, once nothing pushes the walker any more.
        if mayWalk, !inSlide { for d in keys where !sent.contains(d) { sent.insert(d); walker.press(d) } }
        let done = finishedAt != nil
        var left = knockLeft, knocking = false
        let pass = passThrough, sprinting = b < sprintUntil, slow = b < slowedUntil
        func may(_ t: TilePoint, pushed: Bool = false) -> Bool {
            !course.blocks(t) && (!others.contains(t) || (pushed && t == pass)) && !PlazaRaceHazards.isClosedDoor(course, t, at: b)
        }
        walker.advance(by: Double(b - a) / 1000, canEnterFrom: { _, to in
            knocking = false
            return !done && may(to)
        }, canPushInto: { from, to in
            guard !done, may(to, pushed: true) else { left = 0; return false }
            if left > 0 {
                knocking = true
                left = course.isSoft(to) ? 0 : left - 1   // a knock ends in the first soft tile
                return true
            }
            knocking = false
            return course.floor(at: from) == .ice && !course.isSoft(from)   // a slide goes on over ice, one tile past it
        }, stepDuration: { from, to, _ in
            if knocking { return PlazaRace.knockStep }
            return Self.plainStep(from, to, course, sprinting, speedUp) * (slow ? PlazaRace.slowFactor : 1)
        })
        knockLeft = left
        if left == 0 { passThrough = nil }
        stepsOntoIce = false
        // A step onto ice goes on sliding the way it went; the push is asked again at each tile.
        if !done, let s = walker.currentStep, !walker.isSliding, course.floor(at: s.to) == .ice, !course.isSoft(s.to) {
            stepsOntoIce = true
            guard left == 0 else { return }
            walker.push(s.to.x > s.from.x ? .right : s.to.x < s.from.x ? .left : s.to.y > s.from.y ? .down : .up, tiles: Self.pushTiles)
        }
    }

    /// Seconds a step takes before the slow's doubling.
    private static func plainStep(_ from: TilePoint, _ to: TilePoint, _ course: PlazaRaceCourse, _ sprinting: Bool, _ speedUp: Double) -> Double {
        let soft = course.isSoft(from), intoSoft = course.isSoft(to)
        if intoSoft && !soft { return PlazaRace.plungeStep }
        let base = soft && intoSoft ? PlazaRace.swimStep : course.floor(at: from) == .ice ? PlazaRace.iceStep : PlazaRace.step
        return base == PlazaRace.step && sprinting ? PlazaRace.sprintStep : base / speedUp
    }
}
