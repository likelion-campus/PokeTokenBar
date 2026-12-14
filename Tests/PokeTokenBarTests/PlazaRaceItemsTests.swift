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

    /// Rework spec §5.2, in `allCases` order: big log, time bomb, gather, slow, blackout.
    func testTheOddsAreTheReworkTable() {
        XCTAssertEqual(PlazaRaceItem.allCases, [.bigLog, .timeBomb, .gather, .slow, .blackout])
        let table: [(PlazaRaceItem.Place, [Int])] = [
            (.first, [70, 0, 0, 0, 30]), (.upperMiddle, [30, 0, 0, 40, 30]),
            (.lowerMiddle, [0, 40, 0, 30, 30]), (.last, [0, 50, 50, 0, 0]),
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
        XCTAssertEqual(PlazaRaceItem.draw(.first, roll: 0), .bigLog)
        XCTAssertEqual(PlazaRaceItem.draw(.first, roll: 69), .bigLog)
        XCTAssertEqual(PlazaRaceItem.draw(.first, roll: 70), .blackout)
        XCTAssertEqual(PlazaRaceItem.draw(.last, roll: 0), .timeBomb)
        XCTAssertEqual(PlazaRaceItem.draw(.last, roll: 49), .timeBomb)
        XCTAssertEqual(PlazaRaceItem.draw(.last, roll: 50), .gather)
        XCTAssertEqual(PlazaRaceItem.draw(.last, roll: 99), .gather)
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
        XCTAssertEqual(bag.step(on: TilePoint(x: 1, y: c.boxRows[0]), course: c, pick: { .timeBomb }), .timeBomb)
        XCTAssertEqual(bag.held, .timeBomb)
        XCTAssertEqual(bag.consumed, [c.boxRows[0]])
        bag.held = nil
        XCTAssertNil(bag.step(on: TilePoint(x: 3, y: c.boxRows[0]), course: c, pick: { .slow }))
        XCTAssertNil(bag.held)
        XCTAssertEqual(bag.step(on: TilePoint(x: 5, y: c.boxRows[1]), course: c, pick: { .gather }), .gather)
    }

    func testTouchingABoxConsumesItsRowWithOrWithoutAnItem() {
        let c = PlazaRaceCourse.make(seed: 7, round: 1)
        var bag = PlazaRaceBag()
        XCTAssertEqual(bag.step(on: TilePoint(x: 1, y: c.boxRows[0]), course: c, pick: { .timeBomb }), .timeBomb)
        XCTAssertEqual(bag.consumed, [c.boxRows[0]])
        XCTAssertNil(bag.step(on: TilePoint(x: 1, y: c.boxRows[0]), course: c, pick: { .slow }), "the same row again")
        // Holding: no new item, the held one stays, the row is gone all the same.
        var picked = false
        XCTAssertNil(bag.step(on: TilePoint(x: 3, y: c.boxRows[1]), course: c, pick: { picked = true; return .gather }))
        XCTAssertFalse(picked)
        XCTAssertEqual(bag.held, .timeBomb)
        XCTAssertEqual(bag.consumed, [c.boxRows[0], c.boxRows[1]])
        bag.held = nil
        XCTAssertNil(bag.step(on: TilePoint(x: 5, y: c.boxRows[1]), course: c, pick: { .gather }), "a consumed row gives nothing later")
        XCTAssertNil(bag.held)
        XCTAssertNil(bag.step(on: TilePoint(x: 1, y: c.boxRows[0] + 1), course: c, pick: { .gather }), "off the boxes")
        XCTAssertEqual(bag.consumed.count, 2)
    }

    func testTheBoxPictureSwapsOnlyTheOutline() throws {
        let outline = PlazaRGBA(r: 49, g: 49, b: 49, a: 255), body = PlazaRGBA(r: 123, g: 148, b: 239, a: 255)
        var bitmap = PlazaBitmap(width: 4, height: 4)
        bitmap[1, 1] = outline; bitmap[2, 1] = outline; bitmap[1, 2] = body; bitmap[2, 2] = outline
        let picture = try XCTUnwrap(PlazaRace.boxPicture(PlazaImage(bitmap: bitmap)))
        XCTAssertEqual(picture.pixels.width, 2)
        XCTAssertEqual(picture.pixels.height, 2, "the empty border is trimmed")
        let swapped = PlazaRGBA(r: 52, g: 62, b: 100, a: 255)
        XCTAssertEqual(picture.pixels[0, 0], swapped)
        XCTAssertEqual(picture.pixels[1, 0], swapped)
        XCTAssertEqual(picture.pixels[0, 1], body)
        XCTAssertEqual(picture.pixels[1, 1], swapped)
        XCTAssertNil(PlazaRace.boxPicture(PlazaImage(bitmap: PlazaBitmap(width: 3, height: 3))), "an empty picture gives nothing")
        XCTAssertEqual(PlazaRace.boxItem, "rare-candy")
    }

    // MARK: what the item key does (rework spec §5.3, §5.4)

    private func tile(_ x: Int, _ y: Int) -> TilePoint { TilePoint(x: x, y: y) }
    private func rv(_ id: String, _ y: Int, x: Int = 0, protected: Bool = false, stunned: Bool = false, away: Bool = false,
                    finishMs: Int? = nil) -> PlazaRaceField.Rival {
        .init(id: id, tile: tile(x, y), drawn: tile(x, y), stunned: stunned, protected: protected, away: away, finishMs: finishMs)
    }
    private func use(_ item: PlazaRaceItem, me: Int = 40, _ rivals: PlazaRaceField.Rival...) -> PlazaRaceItems.Use {
        PlazaRaceItems.use(item, game: "g", round: 1, me: tile(5, me), field: PlazaRaceField(rivals: rivals))
    }
    private func signal(_ a: PlazaRaceSignal.Action, targets: [String]? = nil, at t: TilePoint) -> PlazaRaceSignal {
        PlazaRaceSignal(game: "g", round: 1, action: a, target: nil, direction: nil, tiles: nil, tile: t, targets: targets)
    }

    /// The repro file's triggers: level with the leader, the runner ahead protected or stunned, behind me. Every one names the rival.
    func testEveryItemOtherThanTheBigLogNamesEveryRivalStillRunning() {
        let aimed: [(PlazaRaceItem, PlazaRaceSignal.Action)] = [(.timeBomb, .timeBomb), (.gather, .gather), (.slow, .slow), (.blackout, .blackout)]
        for (item, action) in aimed {
            // Level with me, protected, stunned, ahead, behind: all named, ids sorted; the finished and the away left out.
            let got = use(item, rv("e", 40), rv("c", 40, protected: true), rv("d", 20, stunned: true), rv("a", 60), rv("fin", 10, finishMs: 9000),
                          rv("gone", 30, away: true), rv("b", 5))
            XCTAssertEqual(got, .send(signal(action, targets: ["a", "b", "c", "d", "e"], at: tile(5, 40))), "\(item)")
        }
    }

    func testTheBigLogAlwaysGoes() {
        let want = PlazaRaceItems.Use.send(signal(.bigLog, at: tile(5, 40)))
        XCTAssertEqual(use(.bigLog), want, "alone")
        XCTAssertEqual(use(.bigLog, rv("a", 10, finishMs: 9000), rv("b", 30, away: true)), want, "everyone finished or away")
        XCTAssertEqual(use(.bigLog, rv("a", 40), rv("b", 20, protected: true)), want, "level and protected")
        if case .send(let s) = use(.bigLog, rv("a", 10)) { XCTAssertNil(s.targets); XCTAssertNil(s.target) } else { XCTFail("no signal") }
    }

    func testNobodyOnlyWhenNoRivalIsLeft() {
        for item in [PlazaRaceItem.timeBomb, .gather, .slow, .blackout] {
            XCTAssertEqual(use(item), .nobody, "\(item) alone")
            XCTAssertEqual(use(item, rv("a", 10, finishMs: 9000), rv("b", 20, away: true)), .nobody, "\(item): everyone finished or away")
            XCTAssertNotEqual(use(item, rv("a", 10, finishMs: 9000), rv("b", 20)), .nobody, "\(item): one left")
            XCTAssertNotEqual(use(item, rv("a", 40)), .nobody, "\(item): level with the only rival")
        }
    }

    func testAnActionMapsToItsItemAndCVSpaceHaveNone() {
        XCTAssertEqual(PlazaRaceSignal.Action.bigLog.item, .bigLog)
        XCTAssertEqual(PlazaRaceSignal.Action.timeBomb.item, .timeBomb)
        XCTAssertEqual(PlazaRaceSignal.Action.gather.item, .gather)
        XCTAssertEqual(PlazaRaceSignal.Action.slow.item, .slow)
        XCTAssertEqual(PlazaRaceSignal.Action.blackout.item, .blackout)
        for a in [PlazaRaceSignal.Action.tackle, .pull, .hit] { XCTAssertNil(a.item) }
    }

    // MARK: where a gather lands

    private let plain = PlazaRaceCourse.bare(floors: [.grass, .grass, .grass, .grass, .grass])
    private func ids(_ n: Int) -> [String] { (0..<n).map { "m\($0)" } }

    func testLandingsAreTheSameForTheSameInputsAndNeverShared() {
        let course = PlazaRaceCourse.make(seed: 11, round: 1)
        let user = tile(6, course.startRow - 20)
        let a = PlazaRaceItems.landings(course: course, user: user, targets: ids(7))
        XCTAssertEqual(a, PlazaRaceItems.landings(course: course, user: user, targets: ids(7)), "the same on every PC")
        XCTAssertEqual(a.count, 7)
        XCTAssertEqual(Set(a.values).count, 7, "no two targets share a tile")
        for t in a.values {
            XCTAssertNotEqual(t, user)
            XCTAssertFalse(course.blocks(t))
            XCTAssertTrue(t.y == user.y || t.y == user.y + 1)
        }
        // The first target takes the best tile: the user's own row, the column nearest the user's, land before water.
        XCTAssertEqual(a["m0"]?.y, user.y)
        XCTAssertEqual(abs((a["m0"]?.x ?? -99) - user.x), 1)
        XCTAssertEqual(PlazaRaceItems.landings(course: course, user: user, targets: ["m0"])["m0"], a["m0"], "a target's tile does not depend on the others")
    }

    func testLandingsPutLandBeforeWaterAndTheUsersRowBeforeTheRowBehind() {
        var course = plain
        course.pits = [tile(5, 40), tile(7, 40)]   // two pits beside the user's tile on its own row
        let got = PlazaRaceItems.landings(course: course, user: tile(6, 40), targets: ids(14))
        XCTAssertEqual(got["m0"], tile(4, 40), "the pits next to the user are water: the nearest land tile on the row comes first")
        XCTAssertEqual(got["m1"], tile(8, 40))
        XCTAssertEqual((0..<11).compactMap { got["m\($0)"] }.map(\.y), Array(repeating: 40, count: 11), "all land of the user's row first")
        XCTAssertEqual(got["m11"], tile(5, 40), "then the soft tiles of the user's row, still before the next row")
        XCTAssertEqual(got["m12"], tile(7, 40))
        XCTAssertEqual(got["m13"], tile(6, 41), "then the row right behind")
    }

    /// Review Focus 4: a gather never drops anyone on the finish rows, however close the user is to them.
    func testLandingsNeverReachTheFinish() {
        let course = PlazaRaceCourse.make(seed: 3, round: 1)
        let user = tile(6, PlazaRace.finishLine + 1)
        let got = PlazaRaceItems.landings(course: course, user: user, targets: ids(7))
        XCTAssertFalse(got.isEmpty)
        for t in got.values { XCTAssertGreaterThan(t.y, PlazaRace.finishLine, "\(t)") }
        // On the last row above, nothing can land at all: no fallback rows.
        XCTAssertTrue(PlazaRaceItems.landings(course: course, user: tile(6, PlazaRace.finishLine), targets: ids(7)).filter { $0.value.y <= PlazaRace.finishLine }.isEmpty)
    }

    /// How many tiles two rows hold for seven landings is the same for every user tile of a row (the open tiles of both rows, minus the
    /// user's), so the worst row of each course is the one to ask `landings` about; a count of every row covers the rest. The test
    /// would be 7 minutes long if it asked about every tile of every course.
    func testTwoRowsAlwaysHoldSevenLandings() {
        func open(_ course: PlazaRaceCourse, _ y: Int) -> [TilePoint] {
            (0..<PlazaRace.columns).map { tile($0, y) }.filter { y < course.rows && !course.blocks($0) }
        }
        var asked = 0
        for seed in 1...2000 {
            let course = PlazaRaceCourse.make(seed: UInt64(seed), round: 1)
            var worst: (row: Int, held: Int)?
            let counts = (0...course.rows).map { open(course, $0).count }   // one extra row past the end: none
            for y in (PlazaRace.finishLine + 1)..<course.rows where counts[y] > 0 {
                let held = counts[y] - 1 + counts[y + 1]   // for any user on the row
                if worst == nil || held < worst!.held { worst = (y, held) }
            }
            let row = try! XCTUnwrap(worst, "seed \(seed)")
            if row.held < 7 { XCTFail("seed \(seed): row \(row.row) holds only \(row.held) landings"); return }
            // Ask for real: the worst row's first and last open tile, and the course's last runnable row.
            let last = (PlazaRace.finishLine + 1..<course.rows).last { !open(course, $0).isEmpty }!
            for user in [open(course, row.row).first!, open(course, row.row).last!, open(course, last).last!] {
                let got = PlazaRaceItems.landings(course: course, user: user, targets: ids(7))
                if got.count != 7 || Set(got.values).count != 7 {
                    XCTFail("seed \(seed), user \(user): \(got.count) landings, \(Set(got.values).count) distinct")
                    return
                }
                asked += 1
            }
        }
        XCTAssertEqual(asked, 6000)
    }

    // MARK: several PCs

    /// One PC: its runner runs on its own clock, `offset` ms ahead of the harness's global one.
    private struct PC {
        var runner: PlazaRaceRunner
        var rolls: [PlazaRaceHazards.Roll] = []
        let offset: Int
        let course = PlazaRaceCourse.bare(floors: [.grass, .grass, .grass, .grass, .grass])

        init(at t: TilePoint, offset: Int = 0) {
            self.offset = offset
            runner = PlazaRaceRunner(start: t)
            runner.advance(from: 0, to: 1, course: course)
        }

        func ms(_ g: Int) -> Int { g + offset }

        /// Runs this PC's own clock from global `a` to `b`, spending each roll that hits as the scene does.
        mutating func settle(from a: Int, to b: Int) {
            var t = max(ms(a), 1)
            while t < ms(b) {
                if let hit = runner.advance(from: t, to: min(t + 16, ms(b)), course: course, rolls: rolls) { rolls.removeAll { $0 == hit } }
                t += 16
            }
        }
    }

    /// A big log from (5, 40): every column, from row 42, six rows a second. Each PC starts it on arrival, on its own clock.
    func testABigLogFromATeammateKnocksOnlyTheRunnersItCrossesOnTheirOwnClocks() {
        var early = PC(at: tile(0, 46)), late = PC(at: tile(13, 46), offset: 3000), behind = PC(at: tile(5, 41))
        let log = PlazaRaceSignal(game: "g", round: 1, action: .bigLog, target: nil, direction: nil, tiles: nil, tile: tile(5, 40))
        for g in [(100, 0), (400, 1), (100, 2)] {
            switch g.1 {
            case 0: early.rolls.append(PlazaRaceHazards.bigLog(from: log.tile, at: early.ms(g.0)))
            case 1: late.rolls.append(PlazaRaceHazards.bigLog(from: log.tile, at: late.ms(g.0)))
            default: behind.rolls.append(PlazaRaceHazards.bigLog(from: log.tile, at: behind.ms(g.0)))
            }
        }
        early.settle(from: 0, to: 1000); late.settle(from: 0, to: 1000); behind.settle(from: 0, to: 1000)
        // Row 46 is four rows under the log's top after it starts: about 667 ms in.
        XCTAssertTrue(early.runner.isStunned(at: early.ms(1000)), "the log crossed it on its own clock")
        XCTAssertFalse(late.runner.isStunned(at: late.ms(1000)), "its clock started the log at 400 and has not brought it down yet")
        XCTAssertFalse(behind.runner.isStunned(at: behind.ms(1000)), "the row right behind the user is left free")
        late.settle(from: 1000, to: 1600)
        XCTAssertTrue(late.runner.isProtected(at: late.ms(1600)))
        XCTAssertFalse(behind.runner.isProtected(at: behind.ms(1600)))
    }
}
