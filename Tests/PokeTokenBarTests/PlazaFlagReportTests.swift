import XCTest
@testable import PokeTokenBar

/// My own judgement of my flag game as it travels (`PlazaFlagReport`), and a teammate's seat as my screen knows it.
final class PlazaFlagReportTests: XCTestCase {
    private func report(_ game: String = "g", passed: Int = 3, out: Bool? = nil, presses: Int = 12, side: PlazaFlagSide? = .white) -> PlazaFlagReport {
        PlazaFlagReport(game: game, passed: passed, out: out, presses: presses, side: side)
    }

    func testAReportOutOfBoundsIsDropped() {
        let honest = report()
        XCTAssertEqual(PlazaFlagReport.accepted(honest), honest)
        XCTAssertNil(PlazaFlagReport.accepted(nil))
        XCTAssertNil(PlazaFlagReport.accepted(report("")))
        XCTAssertNil(PlazaFlagReport.accepted(report(String(repeating: "x", count: 65))))
        XCTAssertNotNil(PlazaFlagReport.accepted(report(String(repeating: "x", count: 64))))
        XCTAssertNil(PlazaFlagReport.accepted(report(passed: -1)))
        XCTAssertNil(PlazaFlagReport.accepted(report(passed: 21)))
        XCTAssertNil(PlazaFlagReport.accepted(report(passed: 20, out: true)))
        XCTAssertNotNil(PlazaFlagReport.accepted(report(passed: 20)))
        XCTAssertNotNil(PlazaFlagReport.accepted(report(passed: 19, out: true)))
        XCTAssertNil(PlazaFlagReport.accepted(report(presses: -1)))
        XCTAssertNil(PlazaFlagReport.accepted(report(presses: 251)))
        XCTAssertNotNil(PlazaFlagReport.accepted(report(presses: 250)))
        XCTAssertNil(PlazaFlagReport.accepted(report(presses: 0, side: .blue)))
        XCTAssertNotNil(PlazaFlagReport.accepted(report(presses: 0, side: nil)))
    }

    func testReportWireValuesArePinned() throws {
        XCTAssertEqual(PlazaFlagSide.allCases.map(\.rawValue), ["blue", "white"])
        let data = try JSONEncoder().encode(report())
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertFalse(json.contains("out"), "a nil `out` is left out of the JSON")
        XCTAssertEqual(try JSONDecoder().decode(PlazaFlagReport.self, from: data), report())
        let fell = try JSONEncoder().encode(report(passed: 2, out: true))
        XCTAssertTrue(try XCTUnwrap(String(data: fell, encoding: .utf8)).contains("\"out\":true"))
    }

    func testAReportReadsAsAStanding() {
        XCTAssertEqual(report(passed: 4).standing, PlazaFlagStanding(passed: 4, out: false))
        XCTAssertEqual(report(passed: 4, out: true).standing, PlazaFlagStanding(passed: 4, out: true))
    }

    func testARemoteFlagFlashesFromMyReceipt() {
        var seat = PlazaFlagRemoteSeat()
        seat.take(report(passed: 0, presses: 1, side: .blue), at: 1000)
        XCTAssertEqual(seat.raised(at: 1000), .blue)
        XCTAssertEqual(seat.raised(at: 1299), .blue)
        XCTAssertNil(seat.raised(at: 1300))
        seat.take(report(passed: 0, presses: 1, side: .blue), at: 1100)
        XCTAssertNil(seat.raised(at: 1300), "the same report again restarts nothing")
        seat.take(report(passed: 0, presses: 2, side: .blue), at: 1500)
        XCTAssertEqual(seat.raised(at: 1500), .blue)
        XCTAssertEqual(seat.raised(at: 1799), .blue)
        XCTAssertNil(seat.raised(at: 1800))
    }

    func testARemoteFallShowsOutForAWhile() {
        var seat = PlazaFlagRemoteSeat()
        seat.take(report(passed: 2, presses: 6, side: .white), at: 1900)
        seat.take(report(passed: 2, out: true, presses: 7, side: .white), at: 2000)
        XCTAssertEqual(seat.showing(at: 2000), .wrong)
        XCTAssertEqual(seat.showing(at: 2799), .wrong)
        XCTAssertNil(seat.showing(at: 2800))
        XCTAssertNil(seat.showing(at: 1999))
        XCTAssertNil(seat.raised(at: 2000), "a fallen seat holds no flag up")
        XCTAssertEqual(seat.standing, PlazaFlagStanding(passed: 2, out: true))
        seat.take(report(passed: 2, out: true, presses: 7, side: .white), at: 3000)
        XCTAssertNil(seat.showing(at: 3000), "only the first `out` is stamped")
    }

    func testASeatHeardFromNobodyShowsNothing() {
        let seat = PlazaFlagRemoteSeat()
        XCTAssertNil(seat.standing)
        XCTAssertNil(seat.raised(at: 0))
        XCTAssertNil(seat.showing(at: 0))
    }
}
