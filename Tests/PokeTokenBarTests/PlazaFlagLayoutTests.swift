import XCTest
@testable import PokeTokenBar

final class PlazaFlagLayoutTests: XCTestCase {
    private static let wide = [TilePoint(x: 18, y: 13), TilePoint(x: 18, y: 16), TilePoint(x: 19, y: 19), TilePoint(x: 22, y: 20),
                               TilePoint(x: 25, y: 20), TilePoint(x: 28, y: 19), TilePoint(x: 29, y: 16), TilePoint(x: 29, y: 13)]
    private let callerTiles = [TilePoint(x: 23, y: 14), TilePoint(x: 24, y: 14)]

    func testTheSeatsFormAWideHalfRingAndTheCallerStandsBehindTheFire() {
        for n in 0...8 { XCTAssertEqual(PlazaFlagLayout.seats(n).count, n) }
        XCTAssertEqual(PlazaFlagLayout.seats(9).count, 8)
        let seats = PlazaFlagLayout.seats(8)
        XCTAssertEqual(seats, Self.wide)
        let map = PlazaMapData.map
        for p in seats + callerTiles {
            XCTAssertTrue(map.isWalkable(p), "\(p)")
            XCTAssertNotEqual(map.tile(at: p), .campfire)
        }
        for p in seats { XCTAssertFalse(callerTiles.contains(p), "\(p) is the caller's tile") }
        XCTAssertEqual(seats[3], TilePoint(x: 22, y: 20), "me: the bottom seat left of centre")
        XCTAssertEqual(PlazaFlagLayout.callerFoot, CGPoint(x: 768, y: 14.875 * 32), "row 14, between columns 23 and 24")
        XCTAssertLessThan(PlazaFlagLayout.callerFoot.y, CGFloat(15 * PlazaMap.tileSize), "north of the fire")
    }

    func testSeatsAreAtLeastThreeTilesApart() {
        let seats = PlazaFlagLayout.seats(8)
        for (i, a) in seats.enumerated() {
            for b in seats[(i + 1)...] {
                XCTAssertGreaterThanOrEqual(hypot(Double(a.x - b.x), Double(a.y - b.y)), 3, "\(a) \(b)")
            }
        }
    }

    func testEverySeatFacesTheCaller() {
        let seats = PlazaFlagLayout.seats(8)
        XCTAssertEqual(seats.map(PlazaFlagLayout.facing(of:)), [.right, .right, .up, .up, .up, .up, .left, .left])
        let centre = PlazaFlagLayout.callerCentre
        func distance(_ p: TilePoint) -> Double { hypot(Double(centre.x) - Double(p.x) - 0.5, Double(centre.y) - Double(p.y) - 0.5) }
        for p in seats { XCTAssertLessThan(distance(PlazaWalker.offset(p, PlazaFlagLayout.facing(of: p))), distance(p), "\(p)") }
    }

    func testFewerPlayersGrowFromTheBottomCentreAndEvenNumbersAreMirrored() {
        XCTAssertEqual(PlazaFlagLayout.seats(2), [Self.wide[3], Self.wide[4]])
        XCTAssertEqual(PlazaFlagLayout.seats(4), Array(Self.wide[2...5]))
        XCTAssertEqual(PlazaFlagLayout.seats(6), Array(Self.wide[1...6]))
        XCTAssertEqual(PlazaFlagLayout.seats(3), Array(Self.wide[2...4]), "odd: one more on the left")
        XCTAssertEqual(PlazaFlagLayout.seats(7), Array(Self.wide[0...6]))
        for n in stride(from: 2, through: 8, by: 2) {
            let seats = PlazaFlagLayout.seats(n)
            XCTAssertEqual(Set(seats.map { "\($0.x),\($0.y)" }), Set(seats.map { "\(47 - $0.x),\($0.y)" }), "\(n)")
        }
        for n in 1..<8 { XCTAssertEqual(PlazaFlagLayout.seats(n), Array(PlazaFlagLayout.seats(8).filter { PlazaFlagLayout.seats(n).contains($0) })) }
    }

    func testTheZoomFitsTheRingLeftOfTheRoster() {
        func z(_ w: CGFloat, _ h: CGFloat) -> Int { PlazaFlagLayout.view(players: 8, viewport: CGSize(width: w, height: h)).zoom }
        XCTAssertEqual(z(600, 372), 1, "even zoom 1 cannot fit; it is still used")
        XCTAssertEqual(z(960, 640), 1)
        XCTAssertEqual(z(1600, 1000), 2)
        XCTAssertEqual(z(2400, 1500), 3)
        XCTAssertEqual(z(300, 200), 1)
    }

    /// The window's area for the game in world points at `view`: the roster, the top reserve and the bottom reserve taken off.
    private func area(_ view: (zoom: Int, focus: CGPoint), _ vp: CGSize) -> CGRect {
        let z = CGFloat(view.zoom)
        var visible = PlazaCamera.visibleRect(focus: view.focus, viewport: vp, zoom: view.zoom, backingScale: 2, world: PlazaMapData.map.pixelSize,
                                              rightInset: PlazaRosterMetrics.coveredWidth)
        visible.size.width -= PlazaRosterMetrics.coveredWidth / z
        visible.origin.y += PlazaFlagLayout.topReserve / z
        visible.size.height -= (PlazaFlagLayout.topReserve + PlazaFlagLayout.bottomReserve) / z
        return visible
    }

    func testEveryoneIsVisibleWhereTheyFit() {
        for vp in [CGSize(width: 960, height: 640), CGSize(width: 1280, height: 800), CGSize(width: 1600, height: 1000)] {
            for n in 2...8 {
                let v = PlazaFlagLayout.view(players: n, viewport: vp)
                XCTAssertTrue(area(v, vp).contains(PlazaFlagLayout.neededRect(players: n)), "\(vp) \(n)")
            }
        }
    }

    func testTheSmallestWindowShowsZoomOneCentredOnTheLayoutSoTheCropIsEven() {
        let vp = CGSize(width: 600, height: 372)
        for n in 2...8 {
            let v = PlazaFlagLayout.view(players: n, viewport: vp)
            XCTAssertEqual(v.zoom, 1)
            let need = PlazaFlagLayout.neededRect(players: n), a = area(v, vp)
            XCTAssertEqual(need.midX, a.midX, accuracy: 1, "\(n)")
            XCTAssertEqual(a.minY - need.minY, need.maxY - a.maxY, accuracy: 1, "\(n): even top and bottom")
            XCTAssertGreaterThan(need.height, a.height, "test precondition: the layout does not fit")
        }
    }

    func testLoweredFlagsAreHiddenForPlayersAndFaintForTheCaller() {
        XCTAssertEqual(PlazaFlagLayout.playerLoweredAlpha, 0)
        XCTAssertEqual(PlazaFlagLayout.callerLoweredAlpha, 0.4)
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
