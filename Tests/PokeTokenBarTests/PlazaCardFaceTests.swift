import XCTest
@testable import PokeTokenBar

/// The card face both table games draw: its band colours and the geometry that falls back to number and bands.
@MainActor
final class PlazaCardFaceTests: XCTestCase {
    func testBandsSpanTheRangeGreenToRed() async {
        XCTAssertEqual(PlazaCardFace.bandColor(1, in: 1...15), PlazaCardFace.bandColor(3, in: 3...35))
        XCTAssertEqual(PlazaCardFace.bandColor(1, in: 1...15), PlazaColor(hex: 0x29AE55), "hue 140")
        XCTAssertEqual(PlazaCardFace.bandColor(15, in: 1...15), PlazaColor(hex: 0xAE2929), "hue 0")
        XCTAssertEqual(PlazaCardFace.bandColor(8, in: 1...15), PlazaColor(hex: 0x97AE29), "hue 70")
        for n in 3...35 { XCTAssertEqual(PlazaChip.bandColor(n), PlazaCardFace.bandColor(n, in: 3...35), "card \(n)") }
    }

    func testTheFaceFallsBackToNumberAndBands() async {
        let text = PlazaTableText(PlatformPlaza.graphics.text)
        let size = CGSize(width: 120, height: 168)
        let plain = PlazaCardFace.face(12, size: size, margin: 3, picture: false, name: false, text: text)
        let pictured = PlazaCardFace.face(12, size: size, margin: 3, picture: true, name: true, text: text)
        XCTAssertEqual(plain.bottomBand, plain.topBand)
        XCTAssertEqual(pictured.bottomBand, text.lineS + 2, "the name band")
        XCTAssertGreaterThan(plain.magnify, pictured.magnify)
    }
}
