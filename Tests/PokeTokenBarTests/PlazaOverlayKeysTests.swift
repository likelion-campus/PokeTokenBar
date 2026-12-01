import XCTest
@testable import PokeTokenBar

private struct NoSprites: PlazaSpriteFetching {
    func animated(speciesID: Int, shiny: Bool, form: PokemonForm?, back: Bool) async -> [(image: PlazaImage, delay: TimeInterval)] { [] }
    func still(speciesID: Int, shiny: Bool, form: PokemonForm?, back: Bool) async -> PlazaImage? { nil }
    func egg() async -> PlazaImage? { nil }
}

/// Y and N reach an open overlay (a table's answers) only plain; every existing overlay does nothing with them.
@MainActor
final class PlazaOverlayKeysTests: XCTestCase {
    private let map = PlazaMapData.map
    private let yKey: UInt16 = 16, nKey: UInt16 = 45, mKey: UInt16 = 46, spaceKey: UInt16 = 49

    private func newScene() -> PlazaScene {
        let scene = PlazaScene(map: map, mapImage: PlazaTileArt.plainGrassImage(map), start: map.spawn, zoom: 2, nickname: "나")
        pinPlazaClock(scene)
        scene.backingOverride = 2
        scene.size = CGSize(width: 960, height: 640)
        scene.update(0)
        return scene
    }

    func testYAndNReachAnOpenOverlayOnlyPlain() async {
        let scene = newScene()
        var overlay: [PlazaOverlayKey] = [], game: [PlazaGameKey] = []
        scene.onOverlayKey = { overlay.append($0) }
        scene.onGameKey = { game.append($0) }

        scene.isOverlayOpen = true
        scene.handleKeyDown(keyCode: yKey, characters: "y", isRepeat: false)
        scene.handleKeyDown(keyCode: nKey, characters: "n", isRepeat: false)
        XCTAssertEqual(overlay, [.yes, .no])
        // The Korean input source types "ㅛ" and "ㅜ" on the same physical keys: routing is by key code.
        scene.handleKeyDown(keyCode: yKey, characters: "ㅛ", isRepeat: false)
        scene.handleKeyDown(keyCode: nKey, characters: "ㅜ", isRepeat: false)
        XCTAssertEqual(overlay, [.yes, .no, .yes, .no])
        XCTAssertTrue(game.isEmpty, "an overlay is never an invitation answer")

        overlay = []
        for mods: PlazaModifiers in [.command, .control, .option] {
            scene.handleKeyDown(keyCode: nKey, characters: "n", isRepeat: false, modifiers: mods)
            scene.handleKeyDown(keyCode: yKey, characters: "y", isRepeat: false, modifiers: mods)
        }
        scene.handleKeyDown(keyCode: yKey, characters: "y", isRepeat: true)
        scene.handleKeyDown(keyCode: nKey, characters: "n", isRepeat: true)
        XCTAssertEqual(overlay, [], "Cmd, Ctrl, Opt and a held key's repeat are not the table's")

        scene.isOverlayOpen = false
        scene.handleKeyDown(keyCode: yKey, characters: "y", isRepeat: false)
        scene.handleKeyDown(keyCode: nKey, characters: "n", isRepeat: false)
        XCTAssertEqual(game, [.yes, .no], "a closed overlay: an invitation's answers as before")
        XCTAssertEqual(overlay, [])
    }

    func testTheOpenMenusCardsAndTheBerryTableIgnoreYAndN() async {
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
        key(yKey); key(nKey)
        XCTAssertEqual(c.overlayContent, .board, "Y and N do not close the board")
        key(spaceKey)
        XCTAssertEqual(c.overlayContent, .none)

        key(mKey)
        guard case .gameMenu(let menu) = c.overlayContent else { return XCTFail("the game menu is open: \(c.overlayContent)") }
        key(yKey); key(nKey)
        XCTAssertEqual(c.overlayContent, .gameMenu(menu), "no choice, no move of the cursor, no close")
        XCTAssertNil(c.gameJoined)
        XCTAssertNil(c.gameState, "no game started")
        XCTAssertEqual(scene.walker.tile, tile)
    }
}
