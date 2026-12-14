import XCTest
@testable import PokeTokenBar

final class PlazaFlagLayoutTests: XCTestCase {
    func testTheSeatsFormAHalfRingRoundTheCampfireAndTheCallerStandsBehindIt() {
        for n in 0...8 { XCTAssertEqual(PlazaFlagLayout.seats(n).count, n) }
        XCTAssertEqual(PlazaFlagLayout.seats(9).count, 8)
        let seats = PlazaFlagLayout.seats(8)
        let map = PlazaMapData.map
        for p in seats + [TilePoint(x: 23, y: 14), TilePoint(x: 24, y: 14)] {
            XCTAssertTrue(map.isWalkable(p), "\(p)")
            XCTAssertNotEqual(map.tile(at: p), .campfire)
        }
        XCTAssertEqual(Set(seats.map { "\($0.x),\($0.y)" }).count, 8)
        XCTAssertEqual(seats[3], TilePoint(x: 22, y: 17), "me: the bottom seat left of centre")
        XCTAssertEqual(PlazaFlagLayout.callerFoot, CGPoint(x: 768, y: 14.875 * 32), "row 14, between columns 23 and 24")
        XCTAssertLessThan(PlazaFlagLayout.callerFoot.y, CGFloat(15 * PlazaMap.tileSize), "north of the fire")
        for p in seats { XCTAssertGreaterThanOrEqual(p.y, 15); XCTAssertLessThanOrEqual(p.y, 17) }
    }

    func testSeatsAreAtLeastTwoTilesApart() {
        let seats = PlazaFlagLayout.seats(8)
        for (i, a) in seats.enumerated() {
            for b in seats[(i + 1)...] {
                XCTAssertGreaterThanOrEqual(hypot(Double(a.x - b.x), Double(a.y - b.y)), 2, "\(a) \(b)")
            }
        }
    }

    func testEverySeatFacesTheFire() {
        let seats = PlazaFlagLayout.seats(8)
        XCTAssertEqual(seats.map(PlazaFlagLayout.facing(of:)), [.right, .right, .right, .up, .up, .left, .left, .left],
                       "the left arm faces right, the bottom up, the right arm left")
        let centre = PlazaFlagLayout.fireCentre
        func distance(_ p: TilePoint) -> Double { hypot(Double(centre.x) - Double(p.x) - 0.5, Double(centre.y) - Double(p.y) - 0.5) }
        for p in seats { XCTAssertLessThan(distance(PlazaWalker.offset(p, PlazaFlagLayout.facing(of: p))), distance(p), "\(p)") }
    }

    func testFewerPlayersGrowFromTheBottomCentreAndEvenNumbersAreMirrored() {
        XCTAssertEqual(PlazaFlagLayout.seats(2), [TilePoint(x: 22, y: 17), TilePoint(x: 25, y: 17)])
        for n in stride(from: 2, through: 8, by: 2) {
            let seats = PlazaFlagLayout.seats(n)
            XCTAssertEqual(Set(seats.map { "\($0.x),\($0.y)" }), Set(seats.map { "\(47 - $0.x),\($0.y)" }), "\(n)")
        }
        for n in 1..<8 { XCTAssertEqual(PlazaFlagLayout.seats(n), Array(PlazaFlagLayout.seats(8).filter { PlazaFlagLayout.seats(n).contains($0) })) }
    }

    func testTheZoomFitsTheRingLeftOfTheRoster() {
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
