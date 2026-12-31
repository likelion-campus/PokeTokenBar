import XCTest
@testable import PokeTokenBar

final class PlazaPaintRulesTests: XCTestCase {
    func testTheMapIs48By32() {
        XCTAssertEqual(PlazaPaint.columns, 48)
        XCTAssertEqual(PlazaPaint.rows, 32)
        XCTAssertEqual(PlazaPaint.cellCount, 1536)
        XCTAssertEqual(PlazaPaint.cell(TilePoint(x: 47, y: 31)), 1535)
        XCTAssertNil(PlazaPaint.cell(TilePoint(x: 48, y: 0)))
        XCTAssertNil(PlazaPaint.cell(TilePoint(x: -1, y: 0)))
        XCTAssertNil(PlazaPaint.cell(TilePoint(x: 0, y: 32)))
        XCTAssertNil(PlazaPaint.cell(TilePoint(x: 0, y: -1)))
        XCTAssertEqual(PlazaPaint.cell(TilePoint(x: 0, y: 0)), 0)
        XCTAssertEqual(PlazaPaint.tile(ofCell: 49), TilePoint(x: 1, y: 1))
    }

    func testOnlyGrassFlowersAndTallGrassTakePaint() {
        let all: [PlazaTile] = [.grass, .flowers, .tallGrass, .shelter, .tree, .bush, .board, .campfire, .pond, .hotSpring, .bigTree, .stall]
        for t in all {
            XCTAssertEqual(PlazaPaint.takesPaint(t), [.grass, .flowers, .tallGrass].contains(t), "\(t)")
        }
    }

    func testThePaintableCountIsTheMapsOwn() {
        var n = 0
        for y in 0..<PlazaMapData.map.height {
            for x in 0..<PlazaMapData.map.width where PlazaPaint.takesPaint(PlazaMapData.map.tile(at: TilePoint(x: x, y: y))) { n += 1 }
        }
        XCTAssertEqual(PlazaPaint.paintableCount, 939)
        XCTAssertEqual(PlazaPaint.paintableCount, n)
    }

    func testEvenCountsAreTeamGames() {
        for n in 2...20 { XCTAssertEqual(PlazaPaint.isTeamGame(players: n), n % 2 == 0) }
        XCTAssertEqual((0..<6).map { PlazaPaint.side(seat: $0, players: 6) }, [0, 0, 0, 1, 1, 1])
        XCTAssertEqual(PlazaPaint.side(seat: 3, players: 5), 3)
    }

    func testTheTeamWithMoreCellsWins() {
        let r = PlazaPaint.result(players: 4, counts: [10, 5, 7, 7], left: [])
        XCTAssertEqual(r, PlazaPaintResult(scores: [15, 14], winners: [0, 1], isDraw: false))
    }

    func testEqualTeamsDraw() {
        let r = PlazaPaint.result(players: 4, counts: [10, 4, 7, 7], left: [])
        XCTAssertEqual(r.winners, [])
        XCTAssertTrue(r.isDraw)
    }

    func testATeamThatAllLeftCannotWin() {
        let r = PlazaPaint.result(players: 4, counts: [50, 50, 1, 0], left: [0, 1])
        XCTAssertEqual(r.winners, [2, 3])
        XCTAssertFalse(r.isDraw)
        XCTAssertEqual(PlazaPaint.result(players: 4, counts: [50, 50, 1, 0], left: [0]).winners, [0, 1])
    }

    func testALeaversCellsStillCountForTheTeam() {
        let r = PlazaPaint.result(players: 4, counts: [10, 5, 7, 7], left: [0])
        XCTAssertEqual(r.scores, [15, 14])
        XCTAssertEqual(r.winners, [0, 1])
    }

    func testBothTeamsGoneHasNoWinner() {
        let r = PlazaPaint.result(players: 4, counts: [5, 5, 1, 0], left: [0, 1, 2, 3])
        XCTAssertEqual(r.winners, [])
        XCTAssertFalse(r.isDraw)
    }

    func testSoloTopCountWinsAndTiesShare() {
        let r = PlazaPaint.result(players: 3, counts: [4, 9, 9], left: [])
        XCTAssertEqual(r.winners, [1, 2])
        XCTAssertEqual(r.scores, [4, 9, 9])
    }

    func testASoloLeaverDoesNotRank() {
        XCTAssertEqual(PlazaPaint.result(players: 3, counts: [20, 9, 3], left: [0]).winners, [1])
    }

    func testAGameEndsInsideTwoMinutesFiveSeconds() {
        let total = PlazaGame.recruitSeconds + PlazaGame.countdownSeconds + PlazaPaint.playSeconds + PlazaPaint.endWait
        XCTAssertEqual(total, 125)
        XCTAssertLessThan(total, PlazaGame.maxLife)
    }
}
