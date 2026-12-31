import XCTest
@testable import PokeTokenBar

/// The walker's record of the tiles it enters: what the paint game counts.
final class PlazaPaintWalkerTests: XCTestCase {
    private func run(_ w: inout PlazaWalker, _ seconds: Double, canEnter: (TilePoint) -> Bool = { _ in true }) {
        var t = 0.0
        while t < seconds - 1e-9 { w.advance(by: 1.0 / 60, canEnter: canEnter); t += 1.0 / 60 }
    }

    func testNothingIsRecordedUnlessAsked() {
        var w = PlazaWalker(tile: .init(x: 5, y: 5))
        w.press(.right)
        run(&w, 0.9)
        XCTAssertGreaterThanOrEqual(w.tile.x, 10, "test precondition: it walked five tiles")
        XCTAssertTrue(w.takeEntered().isEmpty)
    }

    func testOwnStepsAreRecordedInOrder() {
        var w = PlazaWalker(tile: .init(x: 5, y: 5))
        w.tracksEntered = true
        w.press(.right)
        run(&w, 0.5)
        let entered = w.takeEntered()
        XCTAssertGreaterThanOrEqual(entered.count, 3)
        XCTAssertEqual(entered, (1...entered.count).map { TilePoint(x: 5 + $0, y: 5) }, "each tile once, in order")
        XCTAssertEqual(entered.last, w.tile)
    }

    func testAPushOfThreeTilesReportsEachTile() {
        var w = PlazaWalker(tile: .init(x: 5, y: 5))
        w.tracksEntered = true
        w.push(.right, tiles: 3)
        w.advance(by: 2, canEnter: { _ in true })
        XCTAssertEqual(w.takeEntered(), [TilePoint(x: 6, y: 5), TilePoint(x: 7, y: 5), TilePoint(x: 8, y: 5)])
    }

    func testAPlungeIsRecorded() {
        var w = PlazaWalker(tile: .init(x: 5, y: 5))
        w.tracksEntered = true
        w.plunge(.down)
        w.advance(by: 1, canEnter: { _ in false })
        XCTAssertEqual(w.takeEntered(), [TilePoint(x: 5, y: 6)], "a plunge enters the water tile whatever canEnter says")
    }

    func testTakingEmptiesTheList() {
        var w = PlazaWalker(tile: .init(x: 5, y: 5))
        w.tracksEntered = true
        w.push(.left, tiles: 2)
        w.advance(by: 2, canEnter: { _ in true })
        XCTAssertEqual(w.takeEntered().count, 2)
        XCTAssertTrue(w.takeEntered().isEmpty)
    }
}
