import Foundation

extension PlazaRace {
    static let step = 0.2, plungeStep = 0.36, swimStep = 0.33, iceStep = 0.12, knockStep = 0.07   // seconds a tile
    static let logKnock = 3, logStun = 800, ballKnock = 2, ballStun = 600, protection = 2000      // tiles, ms
    static let maxFrame = 50, longGap = 1000                                                       // ms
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
    /// Tiles of a knock still to go. The walker's push carries them (and on across ice).
    private var knockLeft = 0
    private static let never = Int.min / 2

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

    /// A slide or a knock is under way (or about to be): keys wait, or a tap would walk on after the key is let go.
    private var inSlide: Bool { knockLeft > 0 || (walker.isWalking && walker.isSliding) }

    // MARK: time

    /// `others`: tiles other runners stand on (empty in this plan). `speedUp`: 1 for the leader (always, in this plan).
    mutating func advance(from: Int, to: Int, course: PlazaRaceCourse, others: Set<TilePoint> = [], speedUp: Double = 1) {
        guard to >= 0 else { return }
        started = true
        let first = to - max(0, min(to - max(from, 0), PlazaRace.maxFrame))
        resume(at: first)
        if inputCleared, stunnedUntil > first, stunnedUntil < to {
            move(first, stunnedUntil, course, others, speedUp)
            resume(at: stunnedUntil)
            move(stunnedUntil, to, course, others, speedUp)
        } else {
            move(first, to, course, others, speedUp)
        }
        guard finishedAt == nil else { return }
        if bodyTile.y <= PlazaRace.finishLine {
            finishedAt = to
            walker.clearInput()
            return
        }
        let lo = max(to - from > PlazaRace.longGap ? to - 1 : from, protectedUntil - 1)
        if let hit = PlazaRaceHazards.hit(course, tile: bodyTile, from: lo, to: to) {
            switch hit {
            case .log: knock(.down, tiles: PlazaRace.logKnock, stun: PlazaRace.logStun, at: to)
            case .ball(let d): knock(d, tiles: PlazaRace.ballKnock, stun: PlazaRace.ballStun, at: to)
            }
        } else if PlazaRaceHazards.isClosedDoor(course, bodyTile, at: to), knockLeft == 0, !walker.isSliding {
            knockLeft = 1
            walker.push(.down, tiles: 1000)   // no stun, no protection
        }
    }

    private mutating func knock(_ d: PlazaDirection, tiles: Int, stun: Int, at ms: Int) {
        stunnedUntil = ms + stun
        protectedUntil = ms + PlazaRace.protection
        inputCleared = true
        sent.removeAll()
        walker.clearInput()
        knockLeft = tiles
        walker.push(d, tiles: 1000)
    }

    /// After a stun, or at the start: the held keys go to the walker again, in order.
    private mutating func resume(at ms: Int) {
        guard inputCleared, started, finishedAt == nil, !isStunned(at: ms) else { return }
        inputCleared = false
        for d in keys { sent.insert(d); walker.press(d) }
    }

    private mutating func move(_ a: Int, _ b: Int, _ course: PlazaRaceCourse, _ others: Set<TilePoint>, _ speedUp: Double) {
        guard finishedAt == nil || walker.isWalking else { return }
        // Keys pressed during a slide wait here until it is over.
        if mayWalk, !inSlide { for d in keys where !sent.contains(d) { sent.insert(d); walker.press(d) } }
        let done = finishedAt != nil
        var left = knockLeft, knocking = false
        func may(_ t: TilePoint) -> Bool {
            !course.blocks(t) && (course.isSoft(t) || (!PlazaRaceHazards.isClosedDoor(course, t, at: b) && !others.contains(t)))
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
            let soft = course.isSoft(from), intoSoft = course.isSoft(to)
            if intoSoft && !soft { return PlazaRace.plungeStep }
            let base = soft && intoSoft ? PlazaRace.swimStep : course.floor(at: from) == .ice ? PlazaRace.iceStep : PlazaRace.step
            return base / speedUp
        })
        knockLeft = left
        // A step onto ice goes on sliding the way it went; the push is asked again at each tile.
        if !done, left == 0, let s = walker.currentStep, !walker.isSliding, course.floor(at: s.to) == .ice, !course.isSoft(s.to) {
            walker.push(s.to.x > s.from.x ? .right : s.to.x < s.from.x ? .left : s.to.y > s.from.y ? .down : .up, tiles: 1000)
        }
    }
}
