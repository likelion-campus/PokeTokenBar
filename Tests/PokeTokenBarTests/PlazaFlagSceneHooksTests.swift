import XCTest
@testable import PokeTokenBar

@MainActor
final class PlazaFlagSceneHooksTests: XCTestCase {
    private let map = PlazaMapData.map

    private func scene() -> PlazaScene {
        let stage = PlazaHeadlessStage(size: CGSize(width: 960, height: 640))
        let s = PlazaScene(map: map, mapImage: PlazaTileArt.plainGrassImage(map), start: map.spawn, zoom: 2, nickname: "나", stage: stage)
        pinPlazaClock(s)
        s.currentModifiers = { [] }
        return s
    }

    private func time(_ k: Int) -> TimeInterval { 1000 + Double(k) / 60 }

    func testAKeyFilterTakesKeysFirst() async {
        let s = scene()
        var closed = 0, chat = 0
        s.onCloseRequest = { closed += 1 }
        s.onChatKey = { chat += 1 }
        s.update(time(0))
        let start = s.walker.tile
        s.keyFilter = { _, _, _ in true }
        s.handleKeyDown(keyCode: PlazaKeyCode.left, characters: nil, isRepeat: false)
        for k in 1...30 { s.update(time(k)) }
        XCTAssertEqual(s.walker.tile, start)
        s.handleKeyDown(keyCode: PlazaKeyCode.escape, characters: nil, isRepeat: false)
        XCTAssertEqual(closed, 0)
        s.keyFilter = { code, _, _ in code != PlazaKeyCode.returnKey }
        s.handleKeyDown(keyCode: PlazaKeyCode.returnKey, characters: nil, isRepeat: false)
        XCTAssertEqual(chat, 1)
    }

    func testCmdWClosesEvenWithAFilter() async {
        let s = scene()
        var closed = 0, asked = 0
        s.onCloseRequest = { closed += 1 }
        s.keyFilter = { _, _, _ in asked += 1; return true }
        let r = s.handleKeyDown(keyCode: PlazaKeyCode.w, characters: "w", isRepeat: false, modifiers: .command)
        XCTAssertEqual(r, .closeRequested)
        XCTAssertEqual(closed, 1)
        XCTAssertEqual(asked, 0)
    }

    func testCameraFocusOverridesFollowingMe() async {
        let s = scene()
        s.update(time(0))
        let focus = CGPoint(x: 768, y: 560)
        s.cameraFocus = focus
        let rect = PlazaCamera.visibleRect(focus: focus, viewport: s.size, zoom: 2, backingScale: s.backingOverride ?? 2, world: map.pixelSize,
                                           rightInset: PlazaRosterMetrics.coveredWidth)
        let expected = CGPoint(x: rect.midX, y: map.pixelSize.height - rect.midY)
        XCTAssertEqual(s.cameraPosition, expected)
        s.handleKeyDown(keyCode: PlazaKeyCode.left, characters: nil, isRepeat: false)
        for k in 1...60 { s.update(time(k)) }
        XCTAssertEqual(s.cameraPosition, expected)
        s.cameraFocus = nil
        XCTAssertNotEqual(s.cameraPosition, expected)
    }

    func testOnFrameRunsOnceAfterEachLayout() async {
        let s = scene()
        var seen: [(TimeInterval, CGPoint)] = []
        s.onFrame = { t in seen.append((t, s.cameraPosition)) }
        s.update(time(0))
        s.cameraFocus = CGPoint(x: 768, y: 560)
        let placed = s.cameraPosition
        s.update(time(1))
        XCTAssertEqual(seen.count, 2)
        XCTAssertEqual(seen[1].0, time(1))
        XCTAssertEqual(seen[1].1, placed)
    }

    func testTheActorContextIsTheLayouts() async {
        let s = scene()
        s.update(time(0))
        let c = s.actorContext
        XCTAssertEqual(c.zoom, s.zoom)
        XCTAssertEqual(c.cameraPosition, s.cameraPosition)
        XCTAssertEqual(c.viewport, s.size)
        XCTAssertEqual(c.backing, s.backingOverride ?? 2)
    }
}
