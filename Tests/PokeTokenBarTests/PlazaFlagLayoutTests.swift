import XCTest
@testable import PokeTokenBar

final class PlazaFlagLayoutTests: XCTestCase {
    func testSeatsLineUpUnderTheCampfire() {
        XCTAssertEqual(PlazaFlagLayout.seats(8), (20...27).map { TilePoint(x: $0, y: 19) })
        XCTAssertEqual(PlazaFlagLayout.seats(2), [TilePoint(x: 23, y: 19), TilePoint(x: 24, y: 19)])
        for n in 1...8 { XCTAssertEqual(PlazaFlagLayout.seats(n).count, n) }
        let map = PlazaMapData.map
        for p in PlazaFlagLayout.seats(8) + [TilePoint(x: 23, y: 17), TilePoint(x: 24, y: 17)] {
            XCTAssertTrue(map.isWalkable(p), "\(p)")
            XCTAssertNotEqual(map.tile(at: p), .campfire)
        }
        XCTAssertEqual(PlazaFlagLayout.callerFoot.x, 768)
    }

    func testTheZoomFitsTheRowLeftOfTheRoster() {
        func z(_ w: CGFloat, _ h: CGFloat) -> Int { PlazaFlagLayout.view(players: 8, viewport: CGSize(width: w, height: h)).zoom }
        XCTAssertEqual(z(600, 372), 1)
        XCTAssertEqual(z(960, 640), 2)
        XCTAssertEqual(z(1280, 800), 2)
        XCTAssertEqual(z(1600, 1000), 3)
        XCTAssertEqual(z(300, 200), 1)
    }

    func testEveryoneIsVisibleInTheSmallestWindow() {
        let world = PlazaMapData.map.pixelSize
        for vp in [CGSize(width: 600, height: 372), CGSize(width: 960, height: 640), CGSize(width: 1280, height: 800), CGSize(width: 1600, height: 1000)] {
            for n in 2...8 {
                let v = PlazaFlagLayout.view(players: n, viewport: vp)
                let z = CGFloat(v.zoom)
                var visible = PlazaCamera.visibleRect(focus: v.focus, viewport: vp, zoom: v.zoom, backingScale: 2, world: world,
                                                      rightInset: PlazaRosterMetrics.coveredWidth)
                visible.size.width -= PlazaRosterMetrics.coveredWidth / z
                visible.origin.y += PlazaFlagLayout.topReserve / z
                visible.size.height -= (PlazaFlagLayout.topReserve + PlazaFlagLayout.bottomReserve) / z
                XCTAssertTrue(visible.contains(PlazaFlagLayout.neededRect(players: n)), "\(vp) \(n)")
            }
        }
    }

    func testFlagsAreHeldBesideTheFigure() {
        let a = PlazaFlagLayout.flagFrames(figure: CGRect(x: 100, y: 50, width: 40, height: 60), scale: 1)
        XCTAssertEqual(a.blue, CGRect(x: 100, y: 78, width: 26, height: 55))
        XCTAssertEqual(a.white, CGRect(x: 136, y: 78, width: 26, height: 55))
        let b = PlazaFlagLayout.flagFrames(figure: CGRect(x: 100, y: 50, width: 40, height: 20), scale: 1)
        XCTAssertEqual(b.blue.minY, 50); XCTAssertEqual(b.white.minY, 50)
        let c = PlazaFlagLayout.flagFrames(figure: CGRect(x: 100, y: 50, width: 40, height: 60), scale: 2)
        XCTAssertEqual(c.blue.size, CGSize(width: 52, height: 110))
    }

    func testPlatesStaggerOnlyWhenNeighboursWouldTouch() {
        XCTAssertTrue(PlazaFlagLayout.staggers(plateWidths: [40, 40, 30], spacing: 32))
        XCTAssertFalse(PlazaFlagLayout.staggers(plateWidths: [30, 30], spacing: 64))
        XCTAssertTrue(PlazaFlagLayout.staggers(plateWidths: [60, 70], spacing: 64))
        XCTAssertFalse(PlazaFlagLayout.staggers(plateWidths: [90], spacing: 32))
    }
}
