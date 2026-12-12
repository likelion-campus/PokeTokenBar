import XCTest
@testable import PokeTokenBar

final class PlazaRaceItemsTests: XCTestCase {
    private func field(rows: [Int], finished: Int = 0) -> PlazaRaceField {
        var rivals: [PlazaRaceField.Rival] = rows.enumerated().map { i, r in
            let t = TilePoint(x: 0, y: r)
            return .init(id: "r\(i)", tile: t, drawn: t, stunned: false, protected: false, away: false, finishMs: nil)
        }
        for i in 0..<finished {
            let t = TilePoint(x: 0, y: 5)
            rivals.append(.init(id: "f\(i)", tile: t, drawn: t, stunned: false, protected: false, away: false, finishMs: 4000 + i))
        }
        return PlazaRaceField(rivals: rivals)
    }

    private func place(_ me: Int, _ rows: Int...) -> PlazaRaceItem.Place {
        PlazaRaceItem.place(row: me, field: field(rows: rows))
    }

    func testTheOddsAreTheSpecsTable() {
        let table: [(PlazaRaceItem.Place, [Int])] = [
            (.first, [50, 50, 0, 0, 0, 0]), (.upperMiddle, [0, 30, 40, 30, 0, 0]),
            (.lowerMiddle, [0, 0, 40, 30, 30, 0]), (.last, [0, 0, 30, 0, 30, 40]),
        ]
        for (place, want) in table {
            XCTAssertEqual(PlazaRaceItem.odds(place), want)
            XCTAssertEqual(want.reduce(0, +), 100)
            var counts = [Int](repeating: 0, count: PlazaRaceItem.allCases.count)
            for roll in 0..<100 { counts[PlazaRaceItem.allCases.firstIndex(of: PlazaRaceItem.draw(place, roll: roll))!] += 1 }
            XCTAssertEqual(counts, want, "\(place)")
        }
    }

    func testTheRollWalksTheRunningSumFromTheFirstItem() {
        XCTAssertEqual(PlazaRaceItem.draw(.first, roll: 0), .shield)
        XCTAssertEqual(PlazaRaceItem.draw(.first, roll: 49), .shield)
        XCTAssertEqual(PlazaRaceItem.draw(.first, roll: 50), .roll)
        XCTAssertEqual(PlazaRaceItem.draw(.last, roll: 0), .sprint)
        XCTAssertEqual(PlazaRaceItem.draw(.last, roll: 29), .sprint)
        XCTAssertEqual(PlazaRaceItem.draw(.last, roll: 30), .bomb)
        XCTAssertEqual(PlazaRaceItem.draw(.last, roll: 59), .bomb)
        XCTAssertEqual(PlazaRaceItem.draw(.last, roll: 60), .swap)
        XCTAssertEqual(PlazaRaceItem.draw(.last, roll: 99), .swap)
    }

    func testFirstUpperLowerAndLast() {
        XCTAssertEqual(place(20, 30, 40, 50), .first)
        XCTAssertEqual(place(35, 30, 40, 50), .upperMiddle)
        XCTAssertEqual(place(45, 30, 40, 50), .lowerMiddle)
        XCTAssertEqual(place(60, 30, 40, 50), .last)
    }

    func testTheExactMiddlePlaceIsTheUpperHalf() {
        XCTAssertEqual(place(40, 30, 50), .upperMiddle)
        XCTAssertEqual(place(25, 10, 20, 50, 60), .upperMiddle)   // two ahead of five
        XCTAssertEqual(place(35, 10, 20, 30, 60), .lowerMiddle)   // three ahead of five
    }

    func testEightRunnersSplitThreeAndThree() {
        let others = [10, 20, 30, 50, 60, 70, 80]
        for a in 1...3 { XCTAssertEqual(PlazaRaceItem.place(row: others[a - 1] + 5, field: field(rows: others)), .upperMiddle, "\(a) ahead") }
        for a in 4...6 { XCTAssertEqual(PlazaRaceItem.place(row: others[a - 1] + 5, field: field(rows: others)), .lowerMiddle, "\(a) ahead") }
    }

    func testRunnersOnOneRowShareAPlace() {
        XCTAssertEqual(place(50, 30, 50, 50), .last)
        XCTAssertEqual(place(30, 30, 30, 50), .first)
    }

    func testEveryoneOnOneRowIsTheUpperMiddle() {
        XCTAssertEqual(place(40, 40, 40), .upperMiddle)
        XCTAssertEqual(place(40, 40), .upperMiddle)
    }

    func testTwoRunnersAreFirstOrLast() {
        XCTAssertEqual(place(40, 30), .last)
        XCTAssertEqual(place(20, 30), .first)
    }

    func testAFinishedRivalCountsAhead() {
        XCTAssertEqual(PlazaRaceItem.place(row: 40, field: field(rows: [], finished: 1)), .last)
    }

    func testOnlyBoxTilesAreBoxes() {
        let c = PlazaRaceCourse.make(seed: 7, round: 1)
        for y in c.boxRows { for x in PlazaRace.boxColumns { XCTAssertTrue(c.isBox(TilePoint(x: x, y: y))) } }
        let r = c.boxRows[0]
        XCTAssertFalse(c.isBox(TilePoint(x: 2, y: r)))
        XCTAssertFalse(c.isBox(TilePoint(x: 1, y: r - 1)))
        XCTAssertFalse(c.isBox(TilePoint(x: 1, y: r + 1)))
        let last = c.flagBands.last!
        XCTAssertFalse(c.isBox(TilePoint(x: 1, y: last.lowerBound + 1)))
        XCTAssertFalse(c.isBox(TilePoint(x: 1, y: c.startRow)))
    }

    func testABoxGivesOneItemARow() {
        let c = PlazaRaceCourse.make(seed: 7, round: 1)
        var bag = PlazaRaceBag()
        XCTAssertEqual(bag.step(on: TilePoint(x: 1, y: c.boxRows[0]), course: c, pick: { .bomb }), .bomb)
        XCTAssertEqual(bag.held, .bomb)
        XCTAssertEqual(bag.opened, [c.boxRows[0]])
        bag.held = nil
        XCTAssertNil(bag.step(on: TilePoint(x: 3, y: c.boxRows[0]), course: c, pick: { .shield }))
        XCTAssertNil(bag.held)
        XCTAssertEqual(bag.step(on: TilePoint(x: 5, y: c.boxRows[1]), course: c, pick: { .swap }), .swap)
    }

    func testABoxDoesNothingWhileIHoldAnItem() {
        let c = PlazaRaceCourse.make(seed: 7, round: 1)
        var bag = PlazaRaceBag()
        bag.held = .roll
        var picked = false
        XCTAssertNil(bag.step(on: TilePoint(x: 1, y: c.boxRows[0]), course: c, pick: { picked = true; return .bomb }))
        XCTAssertFalse(picked)
        XCTAssertTrue(bag.opened.isEmpty)
        XCTAssertEqual(bag.held, .roll)
        bag.held = nil
        XCTAssertEqual(bag.step(on: TilePoint(x: 1, y: c.boxRows[0]), course: c, pick: { .bomb }), .bomb)
    }

    // MARK: aims and being hit

    private func tile(_ x: Int, _ y: Int) -> TilePoint { TilePoint(x: x, y: y) }
    private func rv(_ id: String, _ y: Int, x: Int = 0, protected: Bool = false, shielded: Bool = false, away: Bool = false,
                    finishMs: Int? = nil) -> PlazaRaceField.Rival {
        .init(id: id, tile: tile(x, y), drawn: tile(x, y), stunned: false, protected: protected, away: away, finishMs: finishMs, shielded: shielded)
    }
    private func use(_ item: PlazaRaceItem, me: Int = 40, _ rivals: PlazaRaceField.Rival...) -> PlazaRaceItems.Use {
        PlazaRaceItems.use(item, game: "g", round: 1, me: tile(5, me), field: PlazaRaceField(rivals: rivals))
    }
    private func signal(_ a: PlazaRaceSignal.Action, target: String? = nil, targets: [String]? = nil, at t: TilePoint) -> PlazaRaceSignal {
        PlazaRaceSignal(game: "g", round: 1, action: a, target: target, direction: nil, tiles: nil, tile: t, targets: targets)
    }

    func testShieldAndSprintActOnMeAlone() {
        XCTAssertEqual(use(.shield, rv("a", 30)), .now)
        XCTAssertEqual(use(.sprint, rv("a", 30)), .now)
        XCTAssertEqual(use(.shield), .now)
    }

    func testARollGoesFromMyTile() {
        XCTAssertEqual(use(.roll, rv("a", 30)), .send(signal(.roll, at: tile(5, 40))))
        XCTAssertEqual(use(.roll), .send(signal(.roll, at: tile(5, 40))))
    }

    func testASwapAimsAtTheNextRunnerAheadAndIsKeptWhenThatOneFinishedIsProtectedOrShielded() {
        XCTAssertEqual(use(.swap, rv("far", 30), rv("near", 35), rv("behind", 45)), .send(signal(.swap, target: "near", at: tile(5, 40))))
        XCTAssertEqual(use(.swap, rv("a", 5, finishMs: 3000), rv("b", 6, finishMs: 3100)), .keep)
        XCTAssertEqual(use(.swap, rv("a", 5, finishMs: 3000), rv("near", 35)), .send(signal(.swap, target: "near", at: tile(5, 40))))
        XCTAssertEqual(use(.swap, rv("far", 30), rv("near", 35, protected: true)), .keep)
        XCTAssertEqual(use(.swap, rv("far", 30), rv("near", 35, shielded: true)), .keep)
        XCTAssertEqual(use(.swap, rv("b", 35), rv("a", 35)), .send(signal(.swap, target: "a", at: tile(5, 40))))
        XCTAssertEqual(use(.swap, rv("level", 40), rv("behind", 41)), .keep)
        XCTAssertEqual(use(.swap, rv("gone", 35, away: true), rv("far", 30)), .send(signal(.swap, target: "far", at: tile(5, 40))))
        XCTAssertEqual(use(.swap), .keep)
    }

    func testTheBombFallsOnTheFrontRunnerStillRunningAndIsKeptWhenILead() {
        XCTAssertEqual(use(.bomb, rv("mid", 35, x: 3), rv("front", 30, x: 7), rv("back", 45)), .send(signal(.bomb, at: tile(7, 30))))
        XCTAssertEqual(use(.bomb, rv("done", 5, finishMs: 3000), rv("mid", 35, x: 3)), .send(signal(.bomb, at: tile(3, 35))))
        XCTAssertEqual(use(.bomb, rv("gone", 20, away: true), rv("mid", 35, x: 3)), .send(signal(.bomb, at: tile(3, 35))))
        XCTAssertEqual(use(.bomb, rv("b", 30, x: 9), rv("a", 30, x: 2)), .send(signal(.bomb, at: tile(2, 30))))
        XCTAssertEqual(use(.bomb, rv("front", 30, protected: true)), .send(signal(.bomb, at: tile(0, 30))))
        XCTAssertEqual(use(.bomb, rv("behind", 45), rv("level", 40)), .keep)
        XCTAssertEqual(use(.bomb, rv("done", 5, finishMs: 3000)), .keep)
        XCTAssertEqual(use(.bomb), .keep)
    }

    func testABlackoutNamesEveryRunnerAheadThatCanBeDarkened() {
        let rivals = [rv("c", 30), rv("a", 25), rv("prot", 31, protected: true), rv("shield", 32, shielded: true), rv("away", 33, away: true),
                      rv("done", 5, finishMs: 3000), rv("level", 40), rv("behind", 45)]
        XCTAssertEqual(PlazaRaceItems.use(.blackout, game: "g", round: 1, me: tile(5, 40), field: PlazaRaceField(rivals: rivals)),
                       .send(signal(.blackout, targets: ["a", "c"], at: tile(5, 40))))
        XCTAssertEqual(use(.blackout, rv("prot", 31, protected: true), rv("level", 40), rv("done", 5, finishMs: 3000)), .keep)
        XCTAssertEqual(use(.blackout), .keep)
    }

    func testAShieldProtectionOrHoldBlocksEveryTeammatesMove() {
        let c = PlazaRaceCourse.bare(floors: [.grass, .grass, .grass, .grass, .grass])
        var water = c
        water.pits = [tile(5, 39)]
        let me = tile(5, 40)
        let moves = [signal(.tackle, target: "me", at: me).with(.up, 1), signal(.pull, target: "me", at: tile(5, 38)).with(.up, 1),
                     signal(.overtake, target: "me", at: tile(5, 41))]
        let hit = signal(.hit, target: "me", at: tile(5, 35)).with(.down, 1)
        func fresh() -> PlazaRaceRunner {
            var r = PlazaRaceRunner(start: me)
            r.advance(from: 0, to: 1, course: water)
            return r
        }
        func receive(_ s: PlazaRaceSignal, _ r: inout PlazaRaceRunner, ms: Int) -> PlazaRaceMoves.Effect? {
            PlazaRaceMoves.receive(s, by: &r, sender: [me, s.tile], course: water, field: PlazaRaceField(rivals: []),
                                   finishable: water.finishable(), ms: ms)
        }
        // The control: the same moves land on a runner that is neither shielded nor held.
        for s in moves { var r = fresh(); XCTAssertNotNil(receive(s, &r, ms: 1000), "\(s.action) on a plain runner") }
        var plain = fresh()
        XCTAssertNotNil(PlazaRaceMoves.land(hit, on: &plain, course: water, ms: 1000))
        var shielded = fresh(), holding = fresh()
        shielded.shield(at: 900)
        holding.hold(at: 900)
        for s in moves {
            XCTAssertNil(receive(s, &shielded, ms: 1000), "\(s.action) on a shield")
            XCTAssertNil(receive(s, &holding, ms: 1000), "\(s.action) on a hold")
        }
        XCTAssertNil(PlazaRaceMoves.land(hit, on: &shielded, course: water, ms: 1000))
        XCTAssertNil(PlazaRaceMoves.land(hit, on: &holding, course: water, ms: 1000))
        XCTAssertFalse(shielded.isProtected(at: 1000))   // the shield alone: only isImmune sees it
        // Once they end, the moves land again.
        XCTAssertNotNil(receive(moves[0], &shielded, ms: 900 + PlazaRace.shieldTime))
        XCTAssertNotNil(receive(moves[0], &holding, ms: 900 + PlazaRace.swapWait))
        // The item actions are never moves.
        for a in [PlazaRaceSignal.Action.roll, .bomb, .blackout, .swap, .swapReply] {
            var r = fresh()
            XCTAssertNil(receive(signal(a, target: "me", targets: ["me"], at: me), &r, ms: 1000), "\(a)")
        }
    }

    func testABlackoutDarkensOnlyANamedRunnerThatCanBeDarkened() {
        let c = PlazaRaceCourse.bare(floors: [.grass, .grass, .grass, .grass, .grass])
        func fresh() -> PlazaRaceRunner {
            var r = PlazaRaceRunner(start: tile(5, 40))
            r.advance(from: 0, to: 1, course: c)
            return r
        }
        let s = signal(.blackout, targets: ["x", "me"], at: tile(5, 50))
        XCTAssertTrue(PlazaRaceItems.darkens(s, me: "me", runner: fresh(), ms: 1000))
        XCTAssertFalse(PlazaRaceItems.darkens(signal(.blackout, targets: ["x", "y"], at: tile(5, 50)), me: "me", runner: fresh(), ms: 1000))
        XCTAssertFalse(PlazaRaceItems.darkens(signal(.blackout, at: tile(5, 50)), me: "me", runner: fresh(), ms: 1000))
        XCTAssertFalse(PlazaRaceItems.darkens(signal(.roll, targets: ["me"], at: tile(5, 50)), me: "me", runner: fresh(), ms: 1000))
        XCTAssertFalse(PlazaRaceItems.darkens(s, me: "me", runner: fresh(), ms: -1), "before the start")
        var shielded = fresh(), holding = fresh(), protected = fresh()
        shielded.shield(at: 900)
        holding.hold(at: 900)
        protected.overtaken(to: tile(5, 40), at: 900)
        for r in [shielded, holding, protected] { XCTAssertFalse(PlazaRaceItems.darkens(s, me: "me", runner: r, ms: 1000)) }
        XCTAssertTrue(PlazaRaceItems.darkens(s, me: "me", runner: shielded, ms: 900 + PlazaRace.shieldTime))
        var done = PlazaRaceRunner(start: tile(5, 8))
        done.advance(from: 0, to: 1, course: c)
        done.press(.up)
        var t = 1
        while t < 600 { done.advance(from: t, to: t + 16, course: c); t += 16 }
        XCTAssertNotNil(done.finishedAt)
        XCTAssertFalse(PlazaRaceItems.darkens(s, me: "me", runner: done, ms: 5000), "after the finish")
    }

    // MARK: several PCs

    /// One PC: its runner and bag run on its own clock, `offset` ms ahead of the harness's global one.
    private struct PC {
        let id: String
        var runner: PlazaRaceRunner
        var bag = PlazaRaceBag()
        var seen: [String: PlazaRaceField.Rival] = [:]
        var drops = PlazaRaceHazards.Drops()
        let offset: Int
        let course: PlazaRaceCourse

        init(_ id: String, at t: TilePoint, offset: Int = 0, course: PlazaRaceCourse = .bare(floors: [.grass, .grass, .grass, .grass, .grass])) {
            self.id = id
            self.offset = offset
            self.course = course
            runner = PlazaRaceRunner(start: t)
            runner.advance(from: 0, to: 1, course: course)
        }

        var field: PlazaRaceField { PlazaRaceField(rivals: seen.values.sorted { $0.id < $1.id }) }
        func ms(_ g: Int) -> Int { g + offset }

        /// Runs this PC's own clock from global `a` to `b`.
        mutating func settle(from a: Int, to b: Int) {
            var t = max(ms(a), 1)
            while t < ms(b) { runner.advance(from: t, to: min(t + 16, ms(b)), course: course, drops: drops); t += 16 }
        }
    }

    private final class Net {
        struct Mail { var at: Int; var to: String; var from: String; var s: PlazaRaceSignal }
        var pcs: [String: PC]
        var queue: [Mail] = []
        var gone: Set<String> = []
        var lag = 30, replyLag = 30

        init(_ list: [PC]) { pcs = Dictionary(uniqueKeysWithValues: list.map { ($0.id, $0) }) }

        /// `id` uses `item` at global `g`.
        func use(_ id: String, _ item: PlazaRaceItem, at g: Int, lag sendLag: Int? = nil) {
            var pc = pcs[id]!
            if case .send(let s) = PlazaRaceItems.use(item, game: "g", round: 1, me: pc.runner.tile, field: pc.field) {
                if s.action == .swap {
                    pc.bag.asked.insert(s.target!)
                    pc.runner.hold(at: pc.ms(g))
                }
                for other in pcs.keys.sorted() where other != id { queue.append(Mail(at: g + (sendLag ?? lag), to: other, from: id, s: s)) }
            }
            pcs[id] = pc
        }

        func deliver(upTo g: Int) {
            while let i = queue.indices.filter({ queue[$0].at <= g }).min(by: { queue[$0].at < queue[$1].at }) {
                let m = queue.remove(at: i)
                guard !gone.contains(m.to), var pc = pcs[m.to] else { continue }
                let ms = pc.ms(m.at)
                switch m.s.action {
                case .swap:
                    if m.s.target == m.to, let reply = PlazaRaceItems.answer(m.s, from: m.from, by: &pc.runner, ms: ms) {
                        queue.append(Mail(at: m.at + replyLag, to: m.from, from: m.to, s: reply))
                    }
                case .swapReply:
                    _ = PlazaRaceItems.take(m.s, from: m.from, by: &pc.runner, bag: &pc.bag, ms: ms)
                case .roll:
                    pc.drops.rolls.append(PlazaRaceHazards.roll(from: m.s.tile, at: ms))
                case .bomb:
                    pc.drops.bombs.append(PlazaRaceHazards.Bomb(start: ms, tile: m.s.tile))
                case .tackle, .pull, .hit, .overtake, .blackout:
                    break
                }
                pcs[m.to] = pc
            }
        }
    }

    private func seeing(_ pc: inout PC, _ id: String, at t: TilePoint) {
        pc.seen[id] = .init(id: id, tile: t, drawn: t, stunned: false, protected: false, away: false, finishMs: nil)
    }

    /// A at (5, 50) holds a swap and sees B at (8, 40). B is on its own clock, 5 s ahead of the harness.
    private func swapPair(bOffset: Int = 5000) -> Net {
        var a = PC("A", at: tile(5, 50)), b = PC("B", at: tile(8, 40), offset: bOffset)
        a.bag.held = .swap
        seeing(&a, "B", at: tile(8, 40))
        seeing(&b, "A", at: tile(5, 50))
        return Net([a, b])
    }

    func testASwapAnsweredInTimeTradesTilesAndSpendsTheItem() {
        let net = swapPair()
        net.use("A", .swap, at: 0)
        XCTAssertTrue(net.pcs["A"]!.runner.isHolding(at: 10))
        XCTAssertEqual(net.pcs["A"]!.bag.asked, ["B"])
        net.deliver(upTo: 30)
        let b = net.pcs["B"]!
        XCTAssertEqual(b.runner.tile, tile(5, 50))
        XCTAssertTrue(b.runner.isProtected(at: b.ms(31)))
        XCTAssertFalse(b.runner.isStunned(at: b.ms(31)))
        XCTAssertEqual(net.queue.map(\.s), [PlazaRaceSignal(game: "g", round: 1, action: .swapReply, target: "A", direction: nil, tiles: nil, tile: tile(8, 40))])
        XCTAssertEqual(net.pcs["A"]!.runner.tile, tile(5, 50), "A waits for the answer")
        net.deliver(upTo: 60)
        let a = net.pcs["A"]!
        XCTAssertEqual(a.runner.tile, tile(8, 40))
        XCTAssertNil(a.bag.held)
        XCTAssertTrue(a.bag.asked.isEmpty)
        XCTAssertFalse(a.runner.isHolding(at: 61))
        XCTAssertFalse(a.runner.isProtected(at: 61), "the user gets no protection")
    }

    /// A key held through the wait: A may walk from 1000 on, and not before.
    private func walks(_ net: Net, from g0: Int = 0) -> (before: Bool, after: Bool) {
        var a = net.pcs["A"]!
        let start = a.runner.tile
        a.runner.press(.up)
        a.settle(from: g0, to: 990)
        let before = a.runner.tile != start || a.runner.isMoving
        a.settle(from: 990, to: 1400)
        net.pcs["A"] = a
        return (before, a.runner.tile != start)
    }

    func testAnUnansweredSwapLetsMeRunAfterOneSecondAndKeepsTheItem() {
        let net = swapPair()
        net.pcs["B"]!.runner.overtaken(to: tile(8, 40), at: net.pcs["B"]!.ms(0))   // B is protected: it cannot answer
        net.use("A", .swap, at: 0)
        net.deliver(upTo: 2000)
        XCTAssertTrue(net.queue.isEmpty)
        XCTAssertEqual(net.pcs["B"]!.runner.tile, tile(8, 40))
        let w = walks(net)
        XCTAssertFalse(w.before, "still during the wait")
        XCTAssertTrue(w.after, "the held key walks once the wait is over")
        XCTAssertEqual(net.pcs["A"]!.bag.held, .swap)
        XCTAssertEqual(net.pcs["A"]!.bag.asked, ["B"])
    }

    func testALateAnswerIsStillTakenAndSpendsTheItem() {
        let net = swapPair()
        net.replyLag = 1170
        net.use("A", .swap, at: 0)
        net.deliver(upTo: 1199)
        let w = walks(net)   // A ran again from 1000
        XCTAssertTrue(w.after)
        XCTAssertEqual(net.pcs["A"]!.bag.held, .swap)
        XCTAssertEqual(net.pcs["B"]!.runner.tile, tile(5, 50), "B already moved")
        net.deliver(upTo: 1200)
        let a = net.pcs["A"]!
        XCTAssertEqual(a.runner.tile, tile(8, 40), "still B's old tile")
        XCTAssertNil(a.bag.held)
        XCTAssertTrue(a.bag.asked.isEmpty)
        XCTAssertFalse(a.runner.isMoving)
    }

    func testAnAnswerAfterIFinishedIsIgnored() {
        var a = PC("A", at: tile(5, 9))
        a.bag.held = .swap
        a.bag.asked = ["B"]
        a.runner.press(.up)
        a.settle(from: 0, to: 700)
        XCTAssertNotNil(a.runner.finishedAt)
        let at = a.runner.tile
        let reply = signal(.swapReply, target: "A", at: tile(8, 40))
        XCTAssertFalse(PlazaRaceItems.take(reply, from: "B", by: &a.runner, bag: &a.bag, ms: 1500))
        XCTAssertEqual(a.runner.tile, at)
        XCTAssertEqual(a.bag.held, .swap)
        XCTAssertEqual(a.bag.asked, ["B"])
    }

    func testATargetThatFinishedOrLeftBeforeAnsweringLeavesBothInPlace() {
        // B finished: it does not answer.
        let net = swapPair()
        var b = net.pcs["B"]!
        b.runner = PlazaRaceRunner(start: tile(8, 8))
        b.runner.advance(from: 0, to: 1, course: b.course)
        b.runner.press(.up)
        b.settle(from: 0, to: 700)
        XCTAssertNotNil(b.runner.finishedAt)
        net.pcs["B"] = b
        net.use("A", .swap, at: 0)
        net.deliver(upTo: 2000)
        XCTAssertTrue(net.queue.isEmpty)
        XCTAssertEqual(net.pcs["A"]!.runner.tile, tile(5, 50))
        XCTAssertEqual(net.pcs["B"]!.runner.tile.x, 8)
        XCTAssertEqual(net.pcs["A"]!.bag.held, .swap)
        XCTAssertTrue(walks(net).after)
        // B left: the swap is never delivered.
        let left = swapPair()
        left.gone = ["B"]
        left.use("A", .swap, at: 0)
        left.deliver(upTo: 2000)
        XCTAssertEqual(left.pcs["B"]!.runner.tile, tile(8, 40))
        XCTAssertEqual(left.pcs["A"]!.bag.held, .swap)
        XCTAssertTrue(walks(left).after)
    }

    func testATargetThatAnswersAndThenLeavesStillMovesMe() {
        let net = swapPair()
        net.use("A", .swap, at: 0)
        net.deliver(upTo: 30)
        net.gone = ["B"]
        net.deliver(upTo: 100)
        XCTAssertEqual(net.pcs["A"]!.runner.tile, tile(8, 40))
        XCTAssertNil(net.pcs["A"]!.bag.held)
    }

    func testTwoRunnersSwappingWithEachOtherAtOnceBothStayAndKeepTheirItems() {
        // Each sees the other ahead (A's view of B and B's view of A are both a little old).
        var a = PC("A", at: tile(5, 50)), b = PC("B", at: tile(8, 40), offset: 5000)
        a.bag.held = .swap
        b.bag.held = .swap
        seeing(&a, "B", at: tile(8, 40))
        seeing(&b, "A", at: tile(5, 38))
        let net = Net([a, b])
        net.use("A", .swap, at: 0)
        net.use("B", .swap, at: 0)
        net.deliver(upTo: 3000)
        XCTAssertTrue(net.queue.isEmpty, "neither answers")
        XCTAssertEqual(net.pcs["A"]!.runner.tile, tile(5, 50))
        XCTAssertEqual(net.pcs["B"]!.runner.tile, tile(8, 40))
        XCTAssertEqual(net.pcs["A"]!.bag.held, .swap)
        XCTAssertEqual(net.pcs["B"]!.bag.held, .swap)
        XCTAssertTrue(walks(net).after)
        var bb = net.pcs["B"]!
        let start = bb.runner.tile
        bb.runner.press(.up)
        bb.settle(from: 0, to: 1400)
        XCTAssertNotEqual(bb.runner.tile, start, "B walks again too")
    }

    /// Both hold a swap and each sees the other ahead (a little old views). A at (5, 50), B at (8, 40) on a clock 5 s ahead.
    private func mutualPair() -> Net {
        var a = PC("A", at: tile(5, 50)), b = PC("B", at: tile(8, 40), offset: 5000)
        a.bag.held = .swap
        b.bag.held = .swap
        seeing(&a, "B", at: tile(8, 40))
        seeing(&b, "A", at: tile(5, 38))
        return Net([a, b])
    }

    func testMutualSwapsWhereOneHoldHasEndedWhenTheOthersSwapLandsEndSwappedOnce() {
        // A asks at 0 (holds to 1000); its swap lands on B at 700, inside B's hold (400...1400): refused.
        // B's swap, sent at 400, lands on A at 1100, after A's hold: A answers and moves; B takes the answer.
        let net = mutualPair()
        net.use("A", .swap, at: 0, lag: 700)
        net.use("B", .swap, at: 400, lag: 700)
        net.deliver(upTo: 3000)
        XCTAssertEqual(net.pcs["A"]!.runner.tile, tile(8, 40))
        XCTAssertEqual(net.pcs["B"]!.runner.tile, tile(5, 50))
        XCTAssertEqual(net.pcs["A"]!.bag.held, .swap, "A's own swap was never answered")
        XCTAssertEqual(net.pcs["A"]!.bag.asked, ["B"])
        XCTAssertNil(net.pcs["B"]!.bag.held, "B's swap was answered")
        XCTAssertTrue(net.pcs["B"]!.bag.asked.isEmpty)
        XCTAssertTrue(net.queue.isEmpty)
    }

    func testMutualSwapsWhereBothHoldsHaveEndedEachEndOnTheOthersTile() {
        // Each swap lands after both holds (1100 > 1000): both answer, then both answers are taken.
        let net = mutualPair()
        net.use("A", .swap, at: 0, lag: 1100)
        net.use("B", .swap, at: 0, lag: 1100)
        net.deliver(upTo: 3000)
        XCTAssertEqual(net.pcs["A"]!.runner.tile, tile(8, 40))
        XCTAssertEqual(net.pcs["B"]!.runner.tile, tile(5, 50))
        XCTAssertNil(net.pcs["A"]!.bag.held)
        XCTAssertNil(net.pcs["B"]!.bag.held)
        XCTAssertTrue(net.pcs["A"]!.bag.asked.isEmpty)
        XCTAssertTrue(net.pcs["B"]!.bag.asked.isEmpty)
        XCTAssertTrue(net.queue.isEmpty)
    }

    func testAnAnswerFromSomeoneINeverAskedIsIgnored() {
        var a = PC("A", at: tile(5, 50))
        a.bag.held = .swap
        a.bag.asked = ["B"]
        a.runner.hold(at: 1)
        XCTAssertFalse(PlazaRaceItems.take(signal(.swapReply, target: "A", at: tile(8, 40)), from: "C", by: &a.runner, bag: &a.bag, ms: 50))
        XCTAssertEqual(a.runner.tile, tile(5, 50))
        XCTAssertEqual(a.bag.held, .swap)
        XCTAssertEqual(a.bag.asked, ["B"])
        XCTAssertTrue(a.runner.isHolding(at: 50))
        // And the wrong action is not an answer.
        XCTAssertFalse(PlazaRaceItems.take(signal(.swap, target: "A", at: tile(8, 40)), from: "B", by: &a.runner, bag: &a.bag, ms: 50))
        XCTAssertEqual(a.runner.tile, tile(5, 50))
    }

    func testAnAnswerIsTakenOnceOnly() {
        var a = PC("A", at: tile(5, 50))
        a.bag.held = .swap
        a.bag.asked = ["B"]
        a.runner.hold(at: 1)
        XCTAssertTrue(PlazaRaceItems.take(signal(.swapReply, target: "A", at: tile(8, 40)), from: "B", by: &a.runner, bag: &a.bag, ms: 50))
        XCTAssertFalse(PlazaRaceItems.take(signal(.swapReply, target: "A", at: tile(9, 41)), from: "B", by: &a.runner, bag: &a.bag, ms: 60))
        XCTAssertEqual(a.runner.tile, tile(8, 40))
    }

    func testAnAnswerWhileIHoldAnotherItemLeavesThatItem() {
        // A second swap was used and spent elsewhere: the late answer must not eat whatever I hold now.
        var a = PC("A", at: tile(5, 50))
        a.bag.held = .bomb
        a.bag.asked = ["B"]
        XCTAssertTrue(PlazaRaceItems.take(signal(.swapReply, target: "A", at: tile(8, 40)), from: "B", by: &a.runner, bag: &a.bag, ms: 50))
        XCTAssertEqual(a.bag.held, .bomb)
    }

    func testASwapAnswerIsTakenEvenMidKnock() {
        var a = PC("A", at: tile(5, 50))
        a.bag.asked = ["B"]
        a.runner.bumped(.up, tiles: 3, stun: 1000, at: 100)
        XCTAssertTrue(PlazaRaceItems.take(signal(.swapReply, target: "A", at: tile(8, 40)), from: "B", by: &a.runner, bag: &a.bag, ms: 150))
        XCTAssertEqual(a.runner.tile, tile(8, 40))
        XCTAssertFalse(a.runner.isMoving)
    }

    // MARK: drops across PCs

    func testARolledLogFromATeammateKnocksOnlyTheRunnersItCrossesOnTheirOwnClocks() {
        // The roll leaves (5, 40): three columns 4...6 from row 41, six rows a second.
        let net = Net([PC("early", at: tile(5, 45)), PC("late", at: tile(6, 45), offset: 3000), PC("beside", at: tile(9, 45))])
        net.queue.append(.init(at: 100, to: "early", from: "T", s: signal(.roll, at: tile(5, 40))))
        net.queue.append(.init(at: 400, to: "late", from: "T", s: signal(.roll, at: tile(5, 40))))
        net.queue.append(.init(at: 100, to: "beside", from: "T", s: signal(.roll, at: tile(5, 40))))
        net.deliver(upTo: 1000)
        for id in ["early", "late", "beside"] { var pc = net.pcs[id]!; pc.settle(from: 0, to: 1000); net.pcs[id] = pc }
        // Row 45 is under the log's top 4 rows after it starts (about 667 ms): early from 767, late from 1067 on the harness clock.
        func knocked(_ id: String, _ g: Int) -> Bool { let pc = net.pcs[id]!; return pc.runner.isStunned(at: pc.ms(g)) }
        XCTAssertTrue(knocked("early", 1000))
        XCTAssertFalse(knocked("late", 1000), "its own clock has not brought the log down yet")
        XCTAssertFalse(knocked("beside", 1000))
        for id in ["early", "late", "beside"] { var pc = net.pcs[id]!; pc.settle(from: 1000, to: 1600); net.pcs[id] = pc }
        XCTAssertTrue(net.pcs["late"]!.runner.isProtected(at: net.pcs["late"]!.ms(1600)))
        XCTAssertFalse(net.pcs["beside"]!.runner.isProtected(at: net.pcs["beside"]!.ms(1600)))
    }

    func testABombStopsThoseWithinTwoTilesButTheShieldedAndTheLeaderCanRunAway() {
        let net = Net([PC("near", at: tile(5, 42)), PC("edge", at: tile(7, 42)), PC("far", at: tile(8, 42)), PC("shield", at: tile(5, 41)),
                       PC("leader", at: tile(5, 41))])
        net.pcs["shield"]!.runner.shield(at: 1)
        net.queue = net.pcs.keys.sorted().map { .init(at: 100, to: $0, from: "T", s: signal(.bomb, at: tile(5, 40))) }
        net.deliver(upTo: 100)
        net.pcs["leader"]!.runner.press(.up)   // runs ahead, out of the 5 x 5 square, before the fuse is out
        for id in net.pcs.keys.sorted() { var pc = net.pcs[id]!; pc.settle(from: 0, to: 2500); net.pcs[id] = pc }
        func stopped(_ id: String) -> Bool { net.pcs[id]!.runner.isStunned(at: 2150) }
        XCTAssertTrue(stopped("near"))
        XCTAssertTrue(stopped("edge"), "two columns away is still inside")
        XCTAssertFalse(stopped("far"), "three columns away is outside")
        XCTAssertFalse(stopped("shield"))
        XCTAssertFalse(stopped("leader"))
        XCTAssertLessThan(net.pcs["leader"]!.runner.tile.y, 38)
    }
}

private extension PlazaRaceSignal {
    func with(_ d: PlazaDirection, _ n: Int) -> PlazaRaceSignal { var s = self; s.direction = d; s.tiles = n; return s }
}
