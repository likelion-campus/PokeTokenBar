import XCTest
@testable import PokeTokenBar

@MainActor
final class PlazaPaintSceneHooksTests: XCTestCase {
    private let map = PlazaMapData.map

    private func scene() -> PlazaScene {
        let stage = PlazaHeadlessStage(size: CGSize(width: 960, height: 640))
        let s = PlazaScene(map: map, mapImage: PlazaTileArt.plainGrassImage(map), start: map.spawn, zoom: 2, nickname: "나", stage: stage)
        pinPlazaClock(s)
        s.currentModifiers = { [] }
        return s
    }

    private func time(_ k: Int) -> TimeInterval { 1000 + Double(k) / 60 }

    func testTheSceneReportsWhatIEntered() async {
        let s = scene()
        s.update(time(0))
        var got: [TilePoint] = []
        s.onEnteredTiles = { got += $0 }
        let start = s.walker.tile
        s.handleKeyDown(keyCode: PlazaKeyCode.right, characters: nil, isRepeat: false)
        for k in 1...30 { s.update(time(k)) }
        XCTAssertFalse(got.isEmpty, "test precondition: I walked")
        XCTAssertEqual(Set(got).count, got.count, "no duplicates")
        XCTAssertEqual(got.first, TilePoint(x: start.x + 1, y: start.y))
        XCTAssertEqual(got.last, s.walker.tile)
    }

    func testAPushWhileTheSceneIsPausedPaintsEveryTileCrossed() async {
        let s = scene()
        s.update(time(0))
        var got: [TilePoint] = []
        s.onEnteredTiles = { got += $0 }
        let start = s.walker.tile
        s.isPaused = true
        XCTAssertTrue(s.pushMe(.right, tiles: 2))
        XCTAssertEqual(got, [TilePoint(x: start.x + 1, y: start.y), TilePoint(x: start.x + 2, y: start.y)])
    }

    func testTheSceneStopsRecordingWhenTheGameIsGone() async {
        let s = scene()
        s.update(time(0))
        var got: [TilePoint] = []
        s.onEnteredTiles = { got += $0 }
        s.onEnteredTiles = nil
        XCTAssertFalse(s.walker.tracksEntered)
        s.handleKeyDown(keyCode: PlazaKeyCode.right, characters: nil, isRepeat: false)
        for k in 1...30 { s.update(time(k)) }
        XCTAssertTrue(got.isEmpty)
    }
}
