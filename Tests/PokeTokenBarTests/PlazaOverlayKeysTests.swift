import XCTest
@testable import PokeTokenBar

private struct NoSprites: PlazaSpriteFetching {
    func animated(speciesID: Int, shiny: Bool, form: PokemonForm?, back: Bool) async -> [(image: PlazaImage, delay: TimeInterval)] { [] }
    func still(speciesID: Int, shiny: Bool, form: PokemonForm?, back: Bool) async -> PlazaImage? { nil }
    func egg() async -> PlazaImage? { nil }
}

/// Left and Right (the chip table's answers) reach an open overlay only plain; Y and N never reach one (they are an invitation's answers,
/// outside any overlay); every menu and card does nothing with any of them.
@MainActor
final class PlazaOverlayKeysTests: XCTestCase {
    private let map = PlazaMapData.map
    private let yKey: UInt16 = 16, nKey: UInt16 = 45, mKey: UInt16 = 46, spaceKey: UInt16 = 49, leftKey: UInt16 = 123, rightKey: UInt16 = 124

    private func newScene() -> PlazaScene {
        let scene = PlazaScene(map: map, mapImage: PlazaTileArt.plainGrassImage(map), start: map.spawn, zoom: 2, nickname: "나")
        pinPlazaClock(scene)
        scene.backingOverride = 2
        scene.size = CGSize(width: 960, height: 640)
        scene.update(0)
        return scene
    }

    func testLeftAndRightReachAnOpenOverlayOnlyPlain() async {
        let scene = newScene()
        var overlay: [PlazaOverlayKey] = [], game: [PlazaGameKey] = []
        scene.onOverlayKey = { overlay.append($0) }
        scene.onGameKey = { game.append($0) }
        let tile = scene.walker.tile

        scene.isOverlayOpen = true
        scene.handleKeyDown(keyCode: leftKey, characters: nil, isRepeat: false)
        scene.handleKeyDown(keyCode: rightKey, characters: nil, isRepeat: false)
        XCTAssertEqual(overlay, [.left, .right])
        XCTAssertFalse(scene.walker.isWalking, "an arrow at an open overlay is not a step")
        XCTAssertEqual(scene.walker.tile, tile)

        overlay = []
        for mods: PlazaModifiers in [.command, .control, .option] {
            scene.handleKeyDown(keyCode: leftKey, characters: nil, isRepeat: false, modifiers: mods)
            scene.handleKeyDown(keyCode: rightKey, characters: nil, isRepeat: false, modifiers: mods)
        }
        scene.handleKeyDown(keyCode: leftKey, characters: nil, isRepeat: true)
        scene.handleKeyDown(keyCode: rightKey, characters: nil, isRepeat: true)
        XCTAssertEqual(overlay, [], "Cmd, Ctrl, Opt and a held key's repeat are not the table's")

        // Y and N are letters (the Korean input source types "ㅛ" and "ㅜ" on them): an open overlay swallows them and hears nothing.
        for (code, text) in [(yKey, "y"), (nKey, "n"), (yKey, "ㅛ"), (nKey, "ㅜ")] {
            XCTAssertEqual(scene.handleKeyDown(keyCode: code, characters: text, isRepeat: false), .swallowed)
        }
        XCTAssertEqual(overlay, [])
        XCTAssertTrue(game.isEmpty, "an overlay is never an invitation answer")

        scene.isOverlayOpen = false
        scene.handleKeyDown(keyCode: yKey, characters: "y", isRepeat: false)
        scene.handleKeyDown(keyCode: nKey, characters: "n", isRepeat: false)
        XCTAssertEqual(game, [.yes, .no], "a closed overlay: an invitation's answers as before")
        XCTAssertEqual(overlay, [])
    }

    func testTheOpenMenusAndCardsIgnoreTheAnswerKeys() async {
        let prefs = PlazaPreferences(defaults: TestDefaults.make(suite: "plaza.overlaykeys.\(UUID())"))
        let above = TilePoint(x: map.boardTile.x, y: map.boardTile.y - 1)
        prefs.saveLastTile(above)
        let c = PlazaWindowController(preferences: prefs, loader: PlazaCharacterLoader(fetcher: NoSprites()),
                                      nickname: { "나" }, memberID: { "m-me" },
                                      subject: { .init(speciesID: 25, isShiny: false) },
                                      dittoLoopSleep: ParkedDitto.loopSleep, dittoSeed: { ParkedDitto.seed },
                                      shell: PlazaHeadlessShell(), chatInput: PlazaStubChatInput())
        c.prepareScene()
        let scene = c.scene!
        let tile = scene.walker.tile
        func key(_ code: UInt16) { scene.handleKeyDown(keyCode: code, characters: nil, isRepeat: false) }

        // The board (the card shares its `.board, .card` case), then the game menu.
        key(spaceKey)
        XCTAssertEqual(c.overlayContent, .board)
        key(yKey); key(nKey); key(leftKey); key(rightKey)
        XCTAssertEqual(c.overlayContent, .board, "none of them closes the board")
        key(spaceKey)
        XCTAssertEqual(c.overlayContent, .none)

        key(mKey)
        guard case .gameMenu(let menu) = c.overlayContent else { return XCTFail("the game menu is open: \(c.overlayContent)") }
        key(yKey); key(nKey); key(leftKey); key(rightKey)
        XCTAssertEqual(c.overlayContent, .gameMenu(menu), "no choice, no move of the cursor, no close")
        XCTAssertNil(c.gameJoined)
        XCTAssertNil(c.gameState, "no game started")
        XCTAssertEqual(scene.walker.tile, tile)
    }
}
