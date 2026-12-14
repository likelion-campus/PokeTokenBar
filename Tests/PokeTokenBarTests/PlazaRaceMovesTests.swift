import XCTest
@testable import PokeTokenBar

final class PlazaRaceMovesTests: XCTestCase {
    // grass 8..<21, band 21..<24, dirt 24..<37, stone 40..<53 is section 4 (rows 40...)
    private func bare() -> PlazaRaceCourse { .bare(floors: [.grass, .grass, .grass, .grass, .grass]) }
    private func tile(_ x: Int, _ y: Int) -> TilePoint { TilePoint(x: x, y: y) }
    private func rival(_ id: String, _ x: Int, _ y: Int, protected: Bool = false, finishMs: Int? = nil) -> PlazaRaceField.Rival {
        .init(id: id, tile: tile(x, y), drawn: tile(x, y), stunned: false, protected: protected, away: false, finishMs: finishMs)
    }
    private func field(_ r: PlazaRaceField.Rival...) -> PlazaRaceField { PlazaRaceField(rivals: r) }
    private func closedGate(_ c: inout PlazaRaceCourse, row: Int) {
        c.gates = [PlazaRaceCourse.Gate(row: row, phase: 0, openings: Array(repeating: [], count: 8))]
    }

    func testATackleHitsTheRunnerAheadWithMyStage() {
        let s = PlazaRaceMoves.tackle(game: "g", round: 1, me: tile(5, 40), facing: .up, stage: 2, field: field(rival("a", 5, 39)))
        XCTAssertEqual(s?.target, "a")
        XCTAssertEqual(s?.direction, .up)
        XCTAssertEqual(s?.tiles, 2)
        XCTAssertEqual(s?.action, .tackle)
        XCTAssertEqual(s?.tile, tile(5, 40))
        let side = PlazaRaceMoves.tackle(game: "g", round: 1, me: tile(5, 40), facing: .up, stage: 1, field: field(rival("a", 4, 40)))
        XCTAssertEqual(side?.direction, .left)
    }

    func testNoTackleWithNobodyTouching() {
        XCTAssertNil(PlazaRaceMoves.tackle(game: "g", round: 1, me: tile(5, 40), facing: .up, stage: 1, field: field(rival("a", 5, 35))))
        XCTAssertNil(PlazaRaceMoves.tackle(game: "g", round: 1, me: tile(5, 40), facing: .up, stage: 1,
                                           field: field(rival("a", 5, 39, protected: true), rival("b", 5, 38, finishMs: 1))))
    }

    func testAPullFromWaterTakesTheRunnerOnTheBankAndStepsBackForMyTile() {
        var c = bare()
        c.pits = [tile(5, 40), tile(5, 41)]
        let r = PlazaRaceMoves.pull(game: "g", round: 2, me: tile(5, 40), facing: .up, field: field(rival("a", 5, 39)), course: c, ms: 0)
        XCTAssertEqual(r?.signal.action, .pull)
        XCTAssertEqual(r?.signal.target, "a")
        XCTAssertEqual(r?.signal.direction, .down)
        XCTAssertEqual(r?.signal.tiles, 1)
        XCTAssertEqual(r?.stepBack, .down)
        XCTAssertNil(PlazaRaceMoves.pull(game: "g", round: 2, me: tile(5, 45), facing: .up, field: field(rival("a", 5, 44)), course: c, ms: 0))
    }

    func testAThrowHitsTheFirstRunnerInTenTilesAndStopsAtARockOrAClosedDoor() {
        var c = bare()
        let both = field(rival("front", 5, 35), rival("back", 5, 32))
        let hit = PlazaRaceMoves.throwBall(game: "g", round: 1, me: tile(5, 40), facing: .up, stage: 3, field: both, course: c, ms: 0)
        XCTAssertEqual(hit?.signal?.target, "front")
        XCTAssertEqual(hit?.signal?.action, .hit)
        XCTAssertEqual(hit?.signal?.direction, .up)
        XCTAssertEqual(hit?.signal?.tiles, 3)
        XCTAssertEqual(hit?.shot.endTile, tile(5, 35))
        let far = PlazaRaceMoves.throwBall(game: "g", round: 1, me: tile(5, 40), facing: .up, stage: 1, field: field(rival("z", 5, 28)), course: c, ms: 0)
        XCTAssertNil(far?.signal)
        XCTAssertEqual(far?.shot.endTile, tile(5, 30))
        c.rocks = [tile(5, 37)]
        let rock = PlazaRaceMoves.throwBall(game: "g", round: 1, me: tile(5, 40), facing: .up, stage: 1, field: both, course: c, ms: 0)
        XCTAssertNil(rock?.signal)
        XCTAssertEqual(rock?.shot.endTile, tile(5, 38))
        var d = bare()
        closedGate(&d, row: 37)
        let door = PlazaRaceMoves.throwBall(game: "g", round: 1, me: tile(2, 40), facing: .up, stage: 1, field: field(rival("a", 2, 35)), course: d, ms: 0)
        XCTAssertNil(door?.signal)
        XCTAssertEqual(door?.shot.endTile, tile(2, 38))
    }

    func testAnOvertakePicksAheadThenFacingThenLeftThenRight() {
        let c = bare()
        func pick(_ f: PlazaRaceField, facing: PlazaDirection = .up) -> String? {
            PlazaRaceMoves.overtake(game: "g", round: 1, me: tile(5, 40), facing: facing, field: f, course: c, ms: 0)?.target
        }
        let ahead = rival("ahead", 5, 39), left = rival("left", 4, 40), right = rival("right", 6, 40)
        XCTAssertEqual(pick(field(right, left, ahead), facing: .right), "ahead")
        XCTAssertEqual(pick(field(right, left), facing: .right), "right")
        XCTAssertEqual(pick(field(right, left), facing: .left), "left")
        XCTAssertEqual(pick(field(right, left), facing: .up), "left")
        XCTAssertEqual(pick(field(right), facing: .up), "right")
        XCTAssertNil(pick(field(), facing: .up))
    }

    func testNoOvertakeWhenAheadIsBlockedClosedOrTakenBySomeoneElse() {
        var c = bare()
        let side = field(rival("r", 6, 40))
        XCTAssertNotNil(PlazaRaceMoves.overtake(game: "g", round: 1, me: tile(5, 40), facing: .up, field: side, course: c, ms: 0))
        c.rocks = [tile(5, 39)]
        XCTAssertNil(PlazaRaceMoves.overtake(game: "g", round: 1, me: tile(5, 40), facing: .up, field: side, course: c, ms: 0))
        var d = bare()
        closedGate(&d, row: 39)
        XCTAssertNil(PlazaRaceMoves.overtake(game: "g", round: 1, me: tile(2, 40), facing: .up, field: field(rival("r", 3, 40)), course: d, ms: 0))
        // someone else on the tile ahead (protected, so not a target)
        let taken = field(rival("r", 6, 40), rival("p", 5, 39, protected: true))
        XCTAssertNil(PlazaRaceMoves.overtake(game: "g", round: 1, me: tile(5, 40), facing: .up, field: taken, course: bare(), ms: 0))
    }

    func testASignalOutOfBoundsIsDropped() {
        let ok = PlazaRaceSignal(game: "g", round: 1, action: .tackle, target: "a", direction: .up, tiles: 2, tile: tile(5, 40))
        XCTAssertEqual(PlazaRaceSignal.accepted(ok), ok)
        XCTAssertNil(PlazaRaceSignal.accepted(nil))
        let long = String(repeating: "x", count: 65)
        var bad: [PlazaRaceSignal] = []
        for edit in [{ (s: inout PlazaRaceSignal) in s.game = "" }, { $0.game = long },
                     { $0.round = 0 }, { $0.round = 4 }, { $0.target = long }, { $0.target = nil },
                     { $0.tiles = 0 }, { $0.tiles = 4 }, { $0.tiles = nil },
                     { $0.tile = TilePoint(x: 14, y: 40) }, { $0.tile = TilePoint(x: -1, y: 40) },
                     { $0.tile = TilePoint(x: 5, y: PlazaRace.maxRows) }, { $0.direction = nil }] as [(inout PlazaRaceSignal) -> Void] {
            var s = ok
            edit(&s)
            bad.append(s)
        }
        for s in bad { XCTAssertNil(PlazaRaceSignal.accepted(s), "\(s)") }
        let over = PlazaRaceSignal(game: "g", round: 1, action: .overtake, target: "a", direction: nil, tiles: nil, tile: tile(13, 93))
        XCTAssertEqual(PlazaRaceSignal.accepted(over), over)
        var noTarget = over
        noTarget.target = nil
        XCTAssertNil(PlazaRaceSignal.accepted(noTarget))
    }

    func testAnItemSignalNeedsWhatItsActionNeeds() {
        func item(_ a: PlazaRaceSignal.Action, target: String? = nil, targets: [String]? = nil, tiles: Int? = nil) -> PlazaRaceSignal {
            PlazaRaceSignal(game: "g", round: 1, action: a, target: target, direction: nil, tiles: tiles, tile: tile(5, 40), targets: targets)
        }
        func ids(_ n: Int) -> [String] { (0..<n).map { "m\($0)" } }
        let aimed: [PlazaRaceSignal.Action] = [.timeBomb, .gather, .slow, .blackout]
        for ok in [item(.bigLog)] + aimed.flatMap({ [item($0, targets: ids(1)), item($0, targets: ids(PlazaRace.maxPlayers - 1))] }) {
            XCTAssertEqual(PlazaRaceSignal.accepted(ok), ok, "\(ok)")
        }
        let long = String(repeating: "x", count: 65)
        // An aimed item with no ids, none, too many, an empty or a long id; a big log with ids; a bad tile count.
        for bad in [item(.bigLog, targets: ids(1)), item(.bigLog, tiles: 4)]
            + aimed.flatMap({ [item($0), item($0, targets: []), item($0, targets: ids(PlazaRace.maxPlayers)),
                               item($0, targets: ["a", ""]), item($0, targets: ["a", long]), item($0, targets: ids(1), tiles: 0)] }) {
            XCTAssertNil(PlazaRaceSignal.accepted(bad), "\(bad)")
        }
    }

    func testAFinishedOrAwayRivalAheadDoesNotStopAnOvertake() {
        let beside = rival("r", 6, 40)
        var away = rival("w", 5, 39)
        away.away = true
        for other in [rival("f", 5, 39, finishMs: 9000), away] {
            let s = PlazaRaceMoves.overtake(game: "g", round: 1, me: tile(5, 40), facing: .up, field: field(beside, other), course: bare(), ms: 0)
            XCTAssertEqual(s?.target, "r", other.id)
        }
    }

    func testARivalToldOrDrawnOnTheTileAheadStopsAnOvertake() {
        let beside = rival("r", 6, 40)
        var toldAhead = rival("t", 5, 39)
        toldAhead.drawn = tile(2, 30)
        var drawnAhead = rival("d", 5, 30, protected: true)   // an unprotected one drawn ahead would itself be the target
        drawnAhead.drawn = tile(5, 39)
        for other in [toldAhead, drawnAhead] {
            XCTAssertNil(PlazaRaceMoves.overtake(game: "g", round: 1, me: tile(5, 40), facing: .up, field: field(beside, other), course: bare(), ms: 0), other.id)
        }
    }

    func testThePlazasAimAndTraceAreUnchanged() {
        // The map-based and closure-based versions agree.
        let bodies = ["a": PlazaBody(foot: tile(5, 35), size: 1)]
        let viaClosure = PlazaSnowball.aim(from: tile(5, 40), facing: .up, bodies: bodies, blocks: { _ in false })
        XCTAssertEqual(viaClosure?.end, .actor(id: "a", tile: tile(5, 35)))
        let t = PlazaSnowball.trace(thrower: tile(5, 40), target: bodies["a"]!, direction: .up, blocks: { $0 == tile(5, 37) })
        XCTAssertNil(t.hit)
        XCTAssertTrue(t.blocked)
    }

    // MARK: the victim's PC judges

    /// One player's PC: its runner and where its screen last saw each other player. Lag is set by when `seen` is updated.
    private struct PC {
        var id: String
        var runner: PlazaRaceRunner
        var seen: [String: TilePoint] = [:]
        let course: PlazaRaceCourse
        let finishable: Set<TilePoint>

        init(_ id: String, at t: TilePoint, course: PlazaRaceCourse) {
            self.id = id
            self.course = course
            finishable = course.finishable()
            runner = PlazaRaceRunner(start: t)
            runner.advance(from: 0, to: 1, course: course)
        }

        /// What my screen shows of everyone but me.
        var field: PlazaRaceField {
            PlazaRaceField(rivals: seen.sorted { $0.key < $1.key }.map {
                .init(id: $0.key, tile: $0.value, drawn: $0.value, stunned: false, protected: false, away: false, finishMs: nil)
            })
        }

        mutating func receive(_ s: PlazaRaceSignal, from sender: String, ms: Int) -> PlazaRaceMoves.Effect? {
            PlazaRaceMoves.receive(s, by: &runner, sender: [seen[sender]].compactMap { $0 } + [s.tile], course: course,
                                   field: field, finishable: finishable, ms: ms)
        }

        mutating func settle(from a: Int, to b: Int) {
            var t = a
            while t < b { runner.advance(from: t, to: min(t + 16, b), course: course); t += 16 }
        }
    }

    private func sig(_ a: PlazaRaceSignal.Action, at t: TilePoint, dir: PlazaDirection? = nil, tiles: Int? = nil) -> PlazaRaceSignal {
        PlazaRaceSignal(game: "g", round: 1, action: a, target: "me", direction: dir, tiles: tiles, tile: t)
    }

    func testATackleLandsWhenMyScreenShowsTheSenderUpToTwoTilesShort() {
        // The signal's own tile is far away; only what my screen shows of the sender decides.
        let s = sig(.tackle, at: tile(5, 30), dir: .up, tiles: 1)
        var near = PC("me", at: tile(5, 40), course: bare())
        near.seen["a"] = tile(5, 43)   // gap 3
        XCTAssertEqual(near.receive(s, from: "a", ms: 1000), .bump(.up, tiles: 1))
        XCTAssertTrue(near.runner.isStunned(at: 1500))
        var far = PC("me", at: tile(5, 40), course: bare())
        far.seen["a"] = tile(5, 44)    // gap 4
        XCTAssertNil(far.receive(s, from: "a", ms: 1000))
        XCTAssertFalse(far.runner.isStunned(at: 1500))
        XCTAssertFalse(far.runner.isProtected(at: 1500))
        // the signal's own tile counts as well (the sender's PC saw them touch)
        var told = PC("me", at: tile(5, 40), course: bare())
        told.seen["a"] = tile(5, 50)
        XCTAssertEqual(told.receive(sig(.tackle, at: tile(5, 41), dir: .up, tiles: 1), from: "a", ms: 1000), .bump(.up, tiles: 1))
    }

    func testATackleKnocksTheSentWayAndTilesInAllFourDirections() {
        for d in PlazaDirection.allCases {
            for n in 1...3 {
                var pc = PC("me", at: tile(6, 40), course: bare())
                pc.seen["a"] = tile(6, 40)
                XCTAssertEqual(pc.receive(sig(.tackle, at: tile(6, 40), dir: d, tiles: n), from: "a", ms: 1000), .bump(d, tiles: n))
                pc.settle(from: 1000, to: 2500)
                let want = (0..<n).reduce(tile(6, 40)) { t, _ in PlazaWalker.offset(t, d) }
                XCTAssertEqual(pc.runner.tile, want, "\(d) \(n)")
                XCTAssertTrue(pc.runner.isProtected(at: 2999))
            }
        }
    }

    func testATackleOnTheOneTileBridgeDropsMeInTheWater() {
        let c = (0..<2000).lazy.map { PlazaRaceCourse.make(seed: UInt64($0) &* 0x9E37_79B9, round: 1) }.first { !$0.bridges.isEmpty }!
        let b = c.bridges[0], deck = tile(b.wood, b.rows.lowerBound)
        let d = [PlazaDirection.left, .right].first { c.isSoft(PlazaWalker.offset(deck, $0)) }!
        var pc = PC("me", at: deck, course: c)
        pc.seen["a"] = deck
        XCTAssertNotNil(pc.receive(sig(.tackle, at: deck, dir: d, tiles: 1), from: "a", ms: 1000))
        pc.settle(from: 1000, to: 2500)
        XCTAssertEqual(pc.runner.tile, PlazaWalker.offset(deck, d))
        XCTAssertTrue(pc.runner.isSwimming(c))
    }

    func testAPullDragsMeToTheFirstWaterTileAndNotWhenIAmSwimming() {
        var c = bare()
        c.pits = [tile(5, 38)]
        var pc = PC("me", at: tile(5, 40), course: c)
        XCTAssertEqual(pc.receive(sig(.pull, at: tile(5, 37), dir: .up, tiles: 2), from: "a", ms: 1000), .bump(.up, tiles: 2))
        pc.settle(from: 1000, to: 2500)
        XCTAssertEqual(pc.runner.tile, tile(5, 38))
        // lag: the puller thought the water was one tile away, mine shows it at two (within tiles + slack)
        var lag = PC("me", at: tile(5, 40), course: c)
        XCTAssertEqual(lag.receive(sig(.pull, at: tile(5, 37), dir: .up, tiles: 1), from: "a", ms: 1000), .bump(.up, tiles: 2))
        // no water on that line within tiles + slack
        var none = PC("me", at: tile(5, 43), course: c)   // water 5 tiles up, tiles 1 + slack 2 = 3
        XCTAssertNil(none.receive(sig(.pull, at: tile(5, 40), dir: .up, tiles: 1), from: "a", ms: 1000))
        XCTAssertFalse(none.runner.isStunned(at: 1500))
        // I am swimming myself
        var wet = PC("me", at: tile(5, 38), course: c)
        XCTAssertNil(wet.receive(sig(.pull, at: tile(5, 36), dir: .up, tiles: 2), from: "a", ms: 1000))
        XCTAssertFalse(wet.runner.isStunned(at: 1500))
    }

    func testAThrowLandsOnlyIfIAmOnItsLineWhenItArrives() {
        let hit = sig(.hit, at: tile(5, 35), dir: .down, tiles: 2)
        XCTAssertEqual(PlazaRaceMoves.flightMs(hit, to: tile(5, 40)), 500)
        XCTAssertEqual(PlazaRaceMoves.flightMs(hit, to: tile(5, 35)), 100)    // at least one frame
        XCTAssertEqual(PlazaRaceMoves.flightMs(hit, to: tile(5, 80)), 1000)   // capped at maxFrames
        let c = bare()
        func landed(_ me: TilePoint, course: PlazaRaceCourse? = nil) -> PlazaRaceMoves.Effect? {
            var pc = PC("me", at: me, course: course ?? c)
            return PlazaRaceMoves.land(hit, on: &pc.runner, course: course ?? c, ms: 1500)
        }
        XCTAssertEqual(landed(tile(5, 40)), .bump(.down, tiles: 2))
        XCTAssertEqual(landed(tile(6, 40)), .bump(.down, tiles: 2))
        XCTAssertEqual(landed(tile(4, 40)), .bump(.down, tiles: 2))
        XCTAssertNil(landed(tile(7, 40)))
        XCTAssertNil(landed(tile(3, 40)))
        var rock = bare()
        rock.rocks = [tile(5, 38)]
        XCTAssertNil(landed(tile(5, 40), course: rock))
        var door = bare()
        closedGate(&door, row: 38)
        XCTAssertNil(landed(tile(2, 40), course: door), "closed door")
        // Arrival is what counts: a runner on the line at receipt who has walked off by then is missed, and receipt itself never lands.
        var pc = PC("me", at: tile(5, 40), course: c)
        pc.seen["a"] = tile(5, 35)
        XCTAssertNil(pc.receive(hit, from: "a", ms: 1000))
        XCTAssertFalse(pc.runner.isStunned(at: 1000))
        XCTAssertFalse(pc.runner.isProtected(at: 1000))
        var away = pc
        away.runner.press(.right)
        away.settle(from: 1000, to: 1000 + PlazaRaceMoves.flightMs(hit, to: tile(5, 40)))
        XCTAssertNil(PlazaRaceMoves.land(hit, on: &away.runner, course: c, ms: 1500))
        pc.settle(from: 1000, to: 1500)
        XCTAssertEqual(PlazaRaceMoves.land(hit, on: &pc.runner, course: c, ms: 1500), .bump(.down, tiles: 2))
    }

    func testAnOvertakePullsTheTargetBehindTheOldTileOrOntoItWhenBehindIsTaken() {
        let old = tile(5, 41), behind = tile(5, 42)
        for target in [tile(5, 40), tile(4, 41), tile(6, 41)] {   // ahead, left, right of the overtaker
            var free = PC("me", at: target, course: bare())
            free.seen["a"] = old
            XCTAssertEqual(free.receive(sig(.overtake, at: old), from: "a", ms: 1000), .overtaken(to: behind), "\(target)")
            XCTAssertEqual(free.runner.tile, behind)
            var taken = PC("me", at: target, course: bare())
            taken.seen = ["a": old, "b": behind]
            XCTAssertEqual(taken.receive(sig(.overtake, at: old), from: "a", ms: 1000), .overtaken(to: old), "\(target)")
            XCTAssertEqual(taken.runner.tile, old)
            var rock = bare()
            rock.rocks = [behind]
            var walled = PC("me", at: target, course: rock)
            walled.seen["a"] = old
            XCTAssertEqual(walled.receive(sig(.overtake, at: old), from: "a", ms: 1000), .overtaken(to: old), "\(target)")
            var shut = bare()
            closedGate(&shut, row: 42)
            var door = PC("me", at: target, course: shut)
            door.seen["a"] = old
            XCTAssertEqual(door.receive(sig(.overtake, at: old), from: "a", ms: 1000), .overtaken(to: old), "\(target)")
        }
        // Too far: the overtaker is 4 tiles from me on my screen and in its own signal.
        var far = PC("me", at: tile(5, 40), course: bare())
        far.seen["a"] = tile(5, 44)
        XCTAssertNil(far.receive(sig(.overtake, at: tile(5, 44)), from: "a", ms: 1000))
        var edge = PC("me", at: tile(5, 40), course: bare())
        edge.seen["a"] = tile(5, 43)   // 3 = 1 + slack
        XCTAssertNotNil(edge.receive(sig(.overtake, at: tile(5, 43)), from: "a", ms: 1000))
    }

    func testAnOvertakeNeverPutsTheTargetOnATileThatCannotReachTheFinish() {
        let c = PlazaRaceTestCourses.iceTrap(), y = PlazaRaceTestCourses.iceTrapRow(c)
        // The overtaker's old tile sits on a rock only to put the tile behind it inside the pocket.
        let pocket = tile(0, y), old = tile(0, y - 1)
        var pc = PC("me", at: tile(1, y - 1), course: c)
        XCTAssertFalse(pc.finishable.contains(pocket))
        pc.seen["a"] = old
        XCTAssertEqual(pc.receive(sig(.overtake, at: old), from: "a", ms: 1000), .overtaken(to: old))
        XCTAssertEqual(pc.runner.tile, old)
    }

    func testARefusedOvertakeLeavesTheOvertakerOneTileAhead() {
        let c = bare()
        var a = PC("a", at: tile(5, 41), course: c)
        a.runner.overtake(at: 1000)
        // b is protected (just knocked), so b's PC ignores the signal
        var b = PC("b", at: tile(5, 40), course: c)
        _ = b.receive(sig(.tackle, at: tile(5, 40), dir: .up, tiles: 1), from: "a", ms: 900)   // seen["a"] is empty: only the signal's tile counts
        b.seen["a"] = tile(5, 41)
        XCTAssertNil(b.receive(sig(.overtake, at: tile(5, 41)), from: "a", ms: 1000))
        a.settle(from: 1000, to: 1500)
        XCTAssertEqual(a.runner.tile, tile(5, 40))
        XCTAssertFalse(a.runner.isProtected(at: 1500))
    }

    func testTheOvertakenCannotPayBackForOneAndAHalfSeconds() {
        var pc = PC("me", at: tile(5, 40), course: bare())
        pc.seen["a"] = tile(5, 41)
        XCTAssertNotNil(pc.receive(sig(.overtake, at: tile(5, 41)), from: "a", ms: 1000))
        XCTAssertFalse(pc.runner.canOvertake(at: 1200))    // stopped
        XCTAssertFalse(pc.runner.canOvertake(at: 2499))    // locked
        XCTAssertTrue(pc.runner.canOvertake(at: 2500))
    }

    func testTwoRunnersOvertakingEachOtherAtOnceBothEndBehindAndProtected() {
        let c = bare()
        var a = PC("a", at: tile(4, 41), course: c), b = PC("b", at: tile(5, 41), course: c)
        a.seen["b"] = tile(5, 41)
        b.seen["a"] = tile(4, 41)
        let toB = sig(.overtake, at: tile(4, 41)), toA = sig(.overtake, at: tile(5, 41))
        a.runner.overtake(at: 1000)
        b.runner.overtake(at: 1000)
        XCTAssertNotNil(a.receive(toA, from: "b", ms: 1010))
        XCTAssertNotNil(b.receive(toB, from: "a", ms: 1010))
        a.settle(from: 1010, to: 1500)
        b.settle(from: 1010, to: 1500)
        XCTAssertEqual(a.runner.tile, tile(5, 42))   // columns swapped, one row behind the start
        XCTAssertEqual(b.runner.tile, tile(4, 42))
        XCTAssertTrue(a.runner.isProtected(at: 3009))
        XCTAssertTrue(b.runner.isProtected(at: 3009))
    }

    func testTwoTacklesAtOnceKnockBothAndTheNextTwoSecondsAreProtected() {
        let c = bare()
        var a = PC("a", at: tile(4, 40), course: c), b = PC("b", at: tile(5, 40), course: c)
        a.seen["b"] = tile(5, 40)
        b.seen["a"] = tile(4, 40)
        let toB = sig(.tackle, at: tile(4, 40), dir: .right, tiles: 1), toA = sig(.tackle, at: tile(5, 40), dir: .left, tiles: 1)
        XCTAssertEqual(a.receive(toA, from: "b", ms: 1000), .bump(.left, tiles: 1))
        XCTAssertEqual(b.receive(toB, from: "a", ms: 1000), .bump(.right, tiles: 1))
        for pc in [a, b] {
            XCTAssertTrue(pc.runner.isStunned(at: 1999))
            XCTAssertTrue(pc.runner.isProtected(at: 2999))
        }
        XCTAssertNil(a.receive(toA, from: "b", ms: 1500), "protected")
        XCTAssertNil(a.receive(toA, from: "b", ms: 2999), "protected")
        XCTAssertNotNil(a.receive(toA, from: "b", ms: 3000))
    }

    func testNothingLandsOnAProtectedOrFinishedRunnerOrBeforeTheStart() {
        let c = bare()
        let all = [sig(.tackle, at: tile(5, 40), dir: .up, tiles: 1), sig(.pull, at: tile(5, 38), dir: .up, tiles: 1),
                   sig(.overtake, at: tile(5, 41))]
        var water = bare()
        water.pits = [tile(5, 39)]
        // protected: just knocked
        var prot = PC("me", at: tile(5, 40), course: water)
        prot.seen["a"] = tile(5, 40)
        XCTAssertNotNil(prot.receive(all[0], from: "a", ms: 1000))
        for s in all { XCTAssertNil(prot.receive(s, from: "a", ms: 1500), "\(s.action) while protected") }
        XCTAssertNil(PlazaRaceMoves.land(sig(.hit, at: tile(5, 35), dir: .down, tiles: 1), on: &prot.runner, course: water, ms: 1500))
        // finished
        var done = PC("me", at: tile(5, 8), course: c)
        done.seen["a"] = tile(5, 8)
        done.runner.press(.up)
        done.settle(from: 1, to: 600)
        XCTAssertNotNil(done.runner.finishedAt)
        for s in all { XCTAssertNil(done.receive(s, from: "a", ms: 5000), "\(s.action) after the finish") }
        XCTAssertNil(PlazaRaceMoves.land(sig(.hit, at: tile(5, 5), dir: .down, tiles: 1), on: &done.runner, course: c, ms: 5000))
        // before the start
        var early = PC("me", at: tile(5, 40), course: water)
        early.seen["a"] = tile(5, 40)
        for s in all { XCTAssertNil(early.receive(s, from: "a", ms: -1), "\(s.action) before the start") }
        XCTAssertNil(PlazaRaceMoves.land(sig(.hit, at: tile(5, 35), dir: .down, tiles: 1), on: &early.runner, course: c, ms: -1))
        XCTAssertFalse(early.runner.isStunned(at: 0))
    }
}
