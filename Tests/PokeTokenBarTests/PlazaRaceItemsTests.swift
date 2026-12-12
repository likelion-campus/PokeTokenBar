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
}
