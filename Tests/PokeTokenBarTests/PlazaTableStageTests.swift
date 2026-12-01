import XCTest
@testable import PokeTokenBar

final class PlazaTableStageTests: XCTestCase {
    func testTheStageIsSixteenByTenAndCentred() {
        let small = PlazaTableStage(viewport: CGSize(width: 600, height: 372))
        XCTAssertEqual(small.unit, 5.952, accuracy: 1e-9)
        XCTAssertEqual(small.origin.x, 2.4, accuracy: 1e-9)
        XCTAssertEqual(small.origin.y, 0, accuracy: 1e-9)
        XCTAssertEqual(small.height, 372, accuracy: 1e-9)
        let large = PlazaTableStage(viewport: CGSize(width: 960, height: 640))
        XCTAssertEqual(large.unit, 9.6, accuracy: 1e-9)
        XCTAssertEqual(large.origin.x, 0, accuracy: 1e-9)
        XCTAssertEqual(large.origin.y, 20, accuracy: 1e-9)
        XCTAssertEqual(large.height, 600, accuracy: 1e-9)
        XCTAssertEqual(large.x(50), 480, accuracy: 1e-9)
        XCTAssertEqual(large.y(50), 320, accuracy: 1e-9)
    }

    func testSeatZeroIsAtTheBottomAndSeatsRunClockwise() {
        for n in 2...8 {
            XCTAssertEqual(PlazaTableStage.angle(seat: 0, of: n), .pi / 2)
            for i in 1..<n { XCTAssertGreaterThan(PlazaTableStage.angle(seat: i, of: n), PlazaTableStage.angle(seat: i - 1, of: n)) }
        }
    }
}
