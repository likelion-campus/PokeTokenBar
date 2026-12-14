#if os(Windows)
import CPlazaD2D
import Foundation
import WinSDK

/// Stage 6 Task 6: the plaza window's keyboard and mouse with input the way the OS delivers it. On CI the keys are
/// `SendInput(KEYEVENTF_SCANCODE)` to the foreground plaza window (real scan codes, real `GetKeyState`); the mouse is
/// synthetic `SendMessage` (the DPI cases need a window that believes it is at 125-200 %) plus one real
/// `SendInput` press that is dragged out of the window. On a person's PC nothing is injected (their keyboard is theirs).
extension WindowsSelftest {
    private static let scanShift: UInt32 = 0x2A, scanControl: UInt32 = 0x1D, scanAlt: UInt32 = 0x38

    private static func sendScan(_ scan: UInt32, extended: Bool = false, up: Bool) {
        guard WindowsSelftest.onCI else { return }  // real input: CI only
        var input = INPUT()
        input.type = DWORD(INPUT_KEYBOARD)
        input.ki.wScan = WORD(scan)
        input.ki.dwFlags = DWORD(KEYEVENTF_SCANCODE) | (extended ? DWORD(KEYEVENTF_EXTENDEDKEY) : 0) | (up ? DWORD(KEYEVENTF_KEYUP) : 0)
        _ = SendInput(1, &input, Int32(MemoryLayout<INPUT>.stride))
    }

    private static func sendMouse(_ flags: Int32) {
        guard WindowsSelftest.onCI else { return }  // real input: CI only
        var input = INPUT()
        input.type = DWORD(INPUT_MOUSE)
        input.mi.dwFlags = DWORD(flags)
        _ = SendInput(1, &input, Int32(MemoryLayout<INPUT>.stride))
    }

    private static func pumpFor(_ seconds: TimeInterval) async { _ = await waitUntil(timeout: seconds) { false } }

    private static func key(_ code: UInt16, down: Bool) {
        guard let k = WinPlazaInput.scanCode(forMacKeyCode: code) else { return }
        sendScan(k.scan, extended: k.extended, up: !down)
    }

    /// Taps that are not sent (the `plaza.walkRetry` proof: a key that never reaches the window).
    nonisolated(unsafe) private static var tapsToDrop = 0

    private static func tap(_ code: UInt16, hold: TimeInterval = 0.04) async {
        if tapsToDrop > 0 { tapsToDrop -= 1; await pumpFor(hold + 0.04); return }
        key(code, down: true)
        await pumpFor(hold)
        key(code, down: false)
        await pumpFor(0.04)
    }

    private static func dirName(_ code: UInt16) -> String {
        [PlazaKeyCode.left: "left", PlazaKeyCode.right: "right", PlazaKeyCode.up: "up", PlazaKeyCode.down: "down"][code] ?? "\(code)"
    }

    private static func tileText(_ t: TilePoint) -> String { "(\(t.x),\(t.y))" }

    /// plaza.berrySpace: real Space presses (CI only) reach the open berry five table once each; a held key adds one, not one per repeat; and the
    /// table is the only panel drawn over the plaza while my chat field is closed (the others are suppressed; `plaza.berryChat` has the open field).
    @MainActor static func plazaBerrySpaceCheck(_ r: Recorder, _ c: PlazaWindowController, _ shell: WinPlazaWindow, _ hwnd: HWND) async {
        guard onCI else {
            r.add("plaza.berrySpace", true, "skipped: real keys are injected on CI only; the PC checklist has Space at the table")
            return
        }
        guard let panels = shell.panelsForTesting, let router = shell.input else {
            r.add("plaza.berrySpace", false, "the window has no panel host or input router")
            return
        }
        router.forwardToStage = true
        forceForeground(hwnd)
        _ = SetFocus(hwnd)
        let seats: [PlazaBerryBoard.Seat] = (0..<3).map { i in
            PlazaBerryBoard.Seat(id: "berry\(i)", name: "Fixture \(i)", nameColor: PlazaColor(hex: 0xFF8A80),
                                 mon: TeamMonSummary(speciesID: 25 + i, isShiny: false, form: nil, speciesName: nil, gender: nil), score: i,
                                 deckLeft: 10, top: PlazaBerry.Card(berry: PlazaBerry.Berry.allCases[i], count: 1 + i), under: 1, isPlaying: true)
        }
        c.setBerryBoardForTesting(PlazaBerryBoard(seats: seats, center: .playing(event: nil), flip: 1, flippedSeat: 0, ring: nil, wrong: false))
        await pumpFor(0.5)
        let before = c.berryTableSpaces
        await tap(PlazaKeyCode.space)
        await pumpFor(0.2)
        let afterTap = c.berryTableSpaces
        await tap(PlazaKeyCode.space, hold: 0.9)
        await pumpFor(0.2)
        let afterHold = c.berryTableSpaces
        let drawn = panels.drawList.count, hasTable = panels.entries[.berryTable] != nil
        let onlyTable = drawn == 1 && hasTable
        let open = c.isBerryTableOpen
        c.setBerryBoardForTesting(nil)
        await pumpFor(0.3)
        r.add("plaza.berrySpace", open && afterTap == before + 1 && afterHold == before + 2 && onlyTable,
              "table open \(open); Space presses that reached it: \(before) -> \(afterTap) after one tap, \(afterHold) after a 0.9 s hold (expected +1 each); drawn panels \(drawn), the table among them: \(hasTable) (expected it alone while the field is closed), both read before the table closed")
    }

    /// plaza.berryChat: real keys (CI only) at a FIXTURE table. Enter opens my chat field and it has the keyboard; the table then draws itself
    /// and the chat log (when the log has lines); a typed Space lands in the field and the table's Space count stays; Esc closes the field and
    /// the table stays; Space then counts at once.
    @MainActor static func plazaBerryChatCheck(_ r: Recorder, _ c: PlazaWindowController, _ shell: WinPlazaWindow, _ hwnd: HWND) async {
        guard onCI else {
            r.add("plaza.berryChat", true, "skipped: real keys are injected on CI only; the PC checklist has Enter, Space and Esc at the table")
            return
        }
        guard let panels = shell.panelsForTesting, let router = shell.input, let chat = shell.chatForTesting, let edit = chat.editHWND else {
            r.add("plaza.berryChat", false, "the window has no panel host, input router or chat field")
            return
        }
        router.forwardToStage = true
        forceForeground(hwnd)
        _ = SetFocus(hwnd)
        let seats: [PlazaBerryBoard.Seat] = (0..<3).map { i in
            PlazaBerryBoard.Seat(id: "berry\(i)", name: "Fixture \(i)", nameColor: PlazaColor(hex: 0xFF8A80),
                                 mon: TeamMonSummary(speciesID: 25 + i, isShiny: false, form: nil, speciesName: nil, gender: nil), score: i,
                                 deckLeft: 10, top: PlazaBerry.Card(berry: PlazaBerry.Berry.allCases[i], count: 1 + i), under: 1, isPlaying: true)
        }
        c.setBerryBoardForTesting(PlazaBerryBoard(seats: seats, center: .playing(event: nil), flip: 1, flippedSeat: 0, ring: nil, wrong: false))
        await pumpFor(0.5)
        let closedDrawn = panels.drawList.count
        await tap(PlazaKeyCode.returnKey)
        await pumpFor(0.4)
        let opened = chat.isOpen, focused = GetFocus() == edit
        let openDrawn = panels.drawList.count, hasLog = panels.entries[.chatLog] != nil, hasTable = panels.entries[.berryTable] != nil
        let expectedOpen = c.chatLogLines.isEmpty ? 1 : 2
        let spaces = c.berryTableSpaces
        await tap(PlazaKeyCode.space)
        await pumpFor(0.2)
        let typed = chat.text, spacesWhileOpen = c.berryTableSpaces
        await tap(PlazaKeyCode.escape)
        await pumpFor(0.4)
        let closed = !chat.isOpen, stillOpen = c.isBerryTableOpen
        if chat.isOpen { chat.close() }   // a failed Esc must not leave the field open for the checks that follow
        await tap(PlazaKeyCode.space)
        await pumpFor(0.2)
        let spacesAfter = c.berryTableSpaces
        c.setBerryBoardForTesting(nil)
        await pumpFor(0.3)
        r.add("plaza.berryChat", opened && focused && hasTable && hasLog == !c.chatLogLines.isEmpty && openDrawn == expectedOpen && closedDrawn == 1
              && typed == " " && spacesWhileOpen == spaces && closed && stillOpen && spacesAfter == spaces + 1,
              "Enter opened the field \(opened) and it has the keyboard \(focused); drawn panels closed \(closedDrawn) (expected the table alone), open \(openDrawn) "
              + "(expected \(expectedOpen): the table, plus the chat log when it has lines; log \(hasLog), table \(hasTable)); a typed Space is in the field "
              + "(\"\(typed)\") and the table's count stayed \(spaces) -> \(spacesWhileOpen); Esc closed the field \(closed), the table stayed \(stillOpen); "
              + "Space then counted at once \(spacesWhileOpen) -> \(spacesAfter)")
    }

    /// plaza.chipKeys: real keys (CI only) at a FIXTURE chip pass table (`setChipBoardForTesting` opens it as a game does, so the keys go through the
    /// controller's own guards; there is no game behind it, so a counted key only moves `chipTableKeyCount`). Right and Left count once each, a held
    /// Left once; Y and N (letters) count nothing; Enter opens my chat field with the keyboard, a typed Y lands in it and Right (the field's caret)
    /// leaves the count unchanged; Esc closes it and Right counts at once; the drawn panels are the table alone while the field is closed and the
    /// table plus the chat log (when it has lines) while it is open. The field and the fixture are closed on every way out.
    @MainActor static func plazaChipKeysCheck(_ r: Recorder, _ c: PlazaWindowController, _ shell: WinPlazaWindow, _ hwnd: HWND) async {
        guard onCI else {
            r.add("plaza.chipKeys", true, "skipped: real keys are injected on CI only; the PC checklist has Left, Right, Enter and Esc at the table")
            return
        }
        guard let panels = shell.panelsForTesting, let router = shell.input, let chat = shell.chatForTesting, let edit = chat.editHWND else {
            r.add("plaza.chipKeys", false, "the window has no panel host, input router or chat field")
            return
        }
        defer {
            if chat.isOpen { chat.close() }
            c.setChipBoardForTesting(nil)
        }
        router.forwardToStage = true
        forceForeground(hwnd)
        _ = SetFocus(hwnd)
        let seats: [PlazaChipBoard.Seat] = (0..<3).map { i in
            let cards = [[12, 13, 14, 27], [4, 30], [8, 19]][i]
            return PlazaChipBoard.Seat(id: "chip\(i)", name: "Fixture \(i)", nameColor: PlazaColor(hex: 0xFF8A80),
                                       mon: TeamMonSummary(speciesID: 25 + i, isShiny: false, form: nil, speciesName: nil, gender: nil), chips: 6,
                                       cards: cards, score: PlazaChip.score(cards: cards, chips: 6), state: .playing)
        }
        c.setChipBoardForTesting(PlazaChipBoard(seats: seats, center: .playing(card: 21, pot: 3, deckLeft: 11, guide: L(.ko).plazaChipMyTurn, event: nil), turn: 0,
                                                bar: PlazaTableBar.make(left: 11), mine: PlazaChipBoard.Mine(canPass: true, pot: 3, scoreIfTaken: 70),
                                                chatOpen: false, note: nil, step: 0, last: nil))
        await pumpFor(0.5)
        let closedDrawn = panels.drawList.count
        let start = c.chipTableKeyCount
        await tap(PlazaKeyCode.right)
        await pumpFor(0.2)
        await tap(PlazaKeyCode.left)
        await pumpFor(0.2)
        let afterTwo = c.chipTableKeyCount
        await tap(PlazaKeyCode.left, hold: 0.9)
        await pumpFor(0.2)
        let afterHold = c.chipTableKeyCount
        await tap(PlazaKeyCode.y)
        await pumpFor(0.2)
        await tap(PlazaKeyCode.n)
        await pumpFor(0.2)
        let afterLetters = c.chipTableKeyCount
        await tap(PlazaKeyCode.returnKey)
        await pumpFor(0.4)
        let opened = chat.isOpen, focused = GetFocus() == edit
        let openDrawn = panels.drawList.count, hasLog = panels.entries[.chatLog] != nil, hasTable = panels.entries[.chipTable] != nil
        let expectedOpen = c.chatLogLines.isEmpty ? 1 : 2
        await tap(PlazaKeyCode.y)
        await pumpFor(0.2)
        await tap(PlazaKeyCode.right)
        await pumpFor(0.2)
        let typed = chat.text, countWhileOpen = c.chipTableKeyCount
        await tap(PlazaKeyCode.escape)
        await pumpFor(0.2)
        let closed = !chat.isOpen, stillOpen = c.isChipTableOpen
        if chat.isOpen { chat.close() }   // a failed Esc must not leave the field open for the checks that follow
        await tap(PlazaKeyCode.right)
        await pumpFor(0.2)
        let afterClose = c.chipTableKeyCount
        r.add("plaza.chipKeys", opened && focused && hasTable && hasLog == !c.chatLogLines.isEmpty && openDrawn == expectedOpen && closedDrawn == 1
              && afterTwo == start + 2 && afterHold == start + 3 && afterLetters == afterHold && typed.lowercased() == "y" && countWhileOpen == afterHold
              && closed && stillOpen && afterClose == afterHold + 1,
              "Right then Left counted \(start) -> \(afterTwo) (expected +2), a 0.9 s hold of Left \(afterHold) (expected +1), Y then N \(afterLetters) (expected +0); "
              + "drawn panels closed \(closedDrawn) (expected the table alone), open \(openDrawn) (expected \(expectedOpen): the table, plus the chat log when it has lines; "
              + "log \(hasLog), table \(hasTable)); Enter opened the field \(opened) and it has the keyboard \(focused); a typed Y is in the field (\"\(typed)\") and with Right "
              + "the count stayed \(afterHold) -> \(countWhileOpen); Esc closed the field \(closed), the table stayed \(stillOpen); Right then counted at once "
              + "\(countWhileOpen) -> \(afterClose) (expected +1)")
    }

    /// plaza.auctionKeys: real keys (CI only) at a FIXTURE number auction table (`setAuctionBoardForTesting` opens it as a game does, so the keys go
    /// through the controller's own guards; there is no game behind it, so a counted key only moves `auctionTableKeyCount`). Left, Right and Up count
    /// once each, a held Up once; Enter opens my chat field with the keyboard, a typed Left lands in it (the caret) and the count stays; Esc closes it
    /// and Up counts at once; the drawn panels are the table alone while the field is closed and the table plus the chat log (when it has lines) while
    /// it is open. The field and the fixture are closed on every way out.
    @MainActor static func plazaAuctionKeysCheck(_ r: Recorder, _ c: PlazaWindowController, _ shell: WinPlazaWindow, _ hwnd: HWND) async {
        guard onCI else {
            r.add("plaza.auctionKeys", true, "skipped: real keys are injected on CI only; the PC checklist has Left, Right, Up, Enter and Esc at the table")
            return
        }
        guard let panels = shell.panelsForTesting, let router = shell.input, let chat = shell.chatForTesting, let edit = chat.editHWND else {
            r.add("plaza.auctionKeys", false, "the window has no panel host, input router or chat field")
            return
        }
        defer {
            if chat.isOpen { chat.close() }
            c.setAuctionBoardForTesting(nil)
        }
        router.forwardToStage = true
        forceForeground(hwnd)
        _ = SetFocus(hwnd)
        let hands = [[1, 4, 7, 12, 15], [2, 5, 9], [3, 6, 10]]
        let seats: [PlazaAuctionBoard.Seat] = (0..<3).map { i in
            PlazaAuctionBoard.Seat(id: "auction\(i)", name: "Fixture \(i)", nameColor: PlazaColor(hex: 0xFF8A80),
                                   mon: TeamMonSummary(speciesID: 25 + i, isShiny: false, form: nil, speciesName: nil, gender: nil),
                                   held: hands[i], taken: [5, -2], played: i != 0, state: .playing)
        }
        c.setAuctionBoardForTesting(PlazaAuctionBoard(seats: seats, center: .playing(pot: [-3, 4], deckLeft: 8, event: nil, line: L(.ko).plazaAuctionPickGuide, reveal: nil),
                                                      bar: PlazaTableBar.make(left: 9), selected: 4, canPlay: true, score: 12, twoPlayer: false, chatOpen: false,
                                                      note: nil, revealed: 3))
        await pumpFor(0.5)
        let closedDrawn = panels.drawList.count
        let start = c.auctionTableKeyCount
        await tap(PlazaKeyCode.left)
        await pumpFor(0.2)
        await tap(PlazaKeyCode.right)
        await pumpFor(0.2)
        await tap(PlazaKeyCode.up)
        await pumpFor(0.2)
        let afterThree = c.auctionTableKeyCount
        await tap(PlazaKeyCode.up, hold: 0.9)
        await pumpFor(0.2)
        let afterHold = c.auctionTableKeyCount
        await tap(PlazaKeyCode.returnKey)
        await pumpFor(0.4)
        let opened = chat.isOpen, focused = GetFocus() == edit
        let openDrawn = panels.drawList.count, hasLog = panels.entries[.chatLog] != nil, hasTable = panels.entries[.auctionTable] != nil
        let expectedOpen = c.chatLogLines.isEmpty ? 1 : 2
        await tap(PlazaKeyCode.y)
        await pumpFor(0.2)
        await tap(PlazaKeyCode.left)
        await pumpFor(0.2)
        let typed = chat.text, countWhileOpen = c.auctionTableKeyCount
        await tap(PlazaKeyCode.escape)
        await pumpFor(0.2)
        let closed = !chat.isOpen, stillOpen = c.isAuctionTableOpen
        if chat.isOpen { chat.close() }   // a failed Esc must not leave the field open for the checks that follow
        await tap(PlazaKeyCode.up)
        await pumpFor(0.2)
        let afterClose = c.auctionTableKeyCount
        r.add("plaza.auctionKeys", opened && focused && hasTable && hasLog == !c.chatLogLines.isEmpty && openDrawn == expectedOpen && closedDrawn == 1
              && afterThree == start + 3 && afterHold == start + 4 && typed.lowercased() == "y" && countWhileOpen == afterHold
              && closed && stillOpen && afterClose == afterHold + 1,
              "Left, Right then Up counted \(start) -> \(afterThree) (expected +3), a 0.9 s hold of Up \(afterHold) (expected +1); "
              + "drawn panels closed \(closedDrawn) (expected the table alone), open \(openDrawn) (expected \(expectedOpen): the table, plus the chat log when it has lines; "
              + "log \(hasLog), table \(hasTable)); Enter opened the field \(opened) and it has the keyboard \(focused); a typed Y is in the field (\"\(typed)\") and with Left "
              + "the count stayed \(afterHold) -> \(countWhileOpen); Esc closed the field \(closed), the table stayed \(stillOpen); Up then counted at once "
              + "\(countWhileOpen) -> \(afterClose) (expected +1)")
    }

    /// plaza.flagShot / plaza.flagKeys / plaza.flagEnd: the solo flag game on the real plaza window (seed 7; the caller and the bots wear a FIXTURE colour block, nothing is loaded
    /// or sent). `flagShot` (CI and PC) waits for the first flag to be up, draws and writes `plaza-flag-game.png`. `flagKeys` (CI only: real input) taps ← for blue and → for
    /// white through round 0's flags: they are pressed and recorded, and my walker does not walk. `flagEnd` (CI and PC) ends the game and asks whether the camera, the keys and
    /// the zoom are back and the plaza draws; on CI a ← tap then turns my walker, so the keys are back with the plaza. The game is ended on every way out.
    @MainActor static func plazaFlagChecks(_ r: Recorder, _ c: PlazaWindowController, _ shell: WinPlazaWindow, _ hwnd: HWND) async {
        guard let router = shell.input, let scene = c.scene else {
            r.add("plaza.flagShot", false, "the window has no input router or no scene")
            return
        }
        defer { c.endFlagGame() }
        router.forwardToStage = true
        if onCI {
            forceForeground(hwnd)
            _ = SetFocus(hwnd)
        }
        func blockFrames(_ colour: PlazaRGBA) -> PlazaCharacterFrames {   // FIXTURE: as plazaRaceCourseChecks'
            var block = PlazaBitmap(width: 28, height: 32)
            for y in 2..<30 { for x in 3..<25 { block[x, y] = colour } }
            return PlazaCharacterFrames(front: [PlazaFrame(image: PlazaImage(bitmap: block), delay: 0.2)],
                                        back: [PlazaFrame(image: PlazaImage(bitmap: block), delay: 0.2)])
        }
        let zoomBefore = scene.zoom
        c.startFlagSolo(seed: 7, pictures: blockFrames(PlazaRGBA(r: 90, g: 130, b: 220, a: 255)))
        guard let play = c.flagPlay else {
            r.add("plaza.flagShot", false, "the solo flag game did not start (no tile sheet, an egg, or another game)")
            r.add("plaza.flagKeys", false, "no flag game")
            r.add("plaza.flagEnd", false, "no flag game")
            return
        }
        let round = play.rounds[0]
        let presents0 = shell.stats.presents
        // Wait for the frame that shows flag 0 up (the up window is only `round.up` ms), then draw at once: no pump in between, so the draw sees that frame.
        _ = await waitUntil(timeout: Double(PlazaFlag.countdown + round.showAt + round.up) / 1000 + 5) { play.show.shown(seat: nil) == round.flags[0] }
        let shown = play.show.shown(seat: nil)
        let gameMs = play.gameMilliseconds
        shell.drawForTesting()
        let presents = shell.stats.presents - presents0
        var written = false
        if let rgba = shell.frameRGBAForTesting(), let ws = shell.surfaceForTesting?.windowStats {
            written = writeFrame(rgba, Int(ws.bufferWidth), Int(ws.bufferHeight), "plaza-flag-game.png") == 0
        }
        let expectedZoom = PlazaFlagLayout.view(players: 8, viewport: scene.size).zoom
        r.add("plaza.flagShot", shown == round.flags[0] && c.flagPlay != nil && scene.keyFilter != nil && scene.zoom == expectedZoom && presents > 0 && written,
              "game ms \(gameMs), the caller shows \(String(describing: shown)) (round 0 flag 0 is \(round.flags[0])), play \(c.flagPlay != nil), "
              + "key filter \(scene.keyFilter != nil), zoom \(scene.zoom) (expected \(expectedZoom), was \(zoomBefore)), presents +\(presents) by the capture, "
              + "plaza-flag-game.png written \(written) (FIXTURE colour blocks as the caller and the bots)")

        if onCI {
            let tile = scene.walker.tile
            _ = await waitUntil(timeout: Double(round.inputAt + 100) / 1000 + 5) { play.gameMilliseconds >= round.inputAt + 100 }
            for side in round.flags {
                await tap(side == .blue ? PlazaKeyCode.left : PlazaKeyCode.right, hold: 0.05)
                await pumpFor(0.15)
            }
            let pressed = play.runs[PlazaFlagPlay.soloSeat]?.presses[0].map(\.side) ?? []
            let after = scene.walker.tile
            r.add("plaza.flagKeys", pressed == round.flags && after == tile,
                  "round 0 asks \(round.flags.map(\.rawValue)), pressed and recorded \(pressed.map(\.rawValue)), my tile \(tileText(tile)) -> \(tileText(after)) (expected unchanged)")
        } else {
            r.add("plaza.flagKeys", true, "skipped: real keys are injected on CI only")
        }

        c.endFlagGame()
        let presents1 = shell.stats.presents
        await pumpFor(0.3)
        let back = c.flagPlay == nil && scene.keyFilter == nil && scene.onFrame == nil && scene.cameraFocus == nil && scene.zoom == zoomBefore
        var turned = true
        var turnText = "the ← tap is CI only"
        if onCI {
            await tap(PlazaKeyCode.left, hold: 0.05)
            await pumpFor(0.2)
            turned = scene.walker.facing == .left
            turnText = "a ← tap turns my walker to \(scene.walker.facing) (expected left)"
        }
        let drawn = shell.stats.presents - presents1
        r.add("plaza.flagEnd", back && turned && drawn > 0,
              "play ended \(c.flagPlay == nil), key filter \(scene.keyFilter == nil ? "nil" : "set"), onFrame \(scene.onFrame == nil ? "nil" : "set"), camera focus "
              + "\(scene.cameraFocus == nil ? "nil" : "set"), zoom \(scene.zoom) (expected \(zoomBefore)), \(turnText), presents +\(drawn) (expected > 0)")
    }

    /// Holds the fixture race weakly, so `plaza.raceEnd` can ask whether its scene was released.
    private final class WeakRace { weak var race: PlazaRaceScene? }

    /// plaza.raceShot / plaza.raceKeys / plaza.raceItemShot / plaza.raceEnd: a FIXTURE team race on the real plaza window's stage (`startRaceFixtureForTesting`: no game behind it,
    /// nothing sent; every runner a FIXTURE colour block). `raceShot` draws and writes the course (CI and PC). `raceKeys` (CI only: real input) holds the four
    /// arrows (each moves at least a tile and stops when released), then C (a tap and a 0.9 s hold), V, Space and Z with an item, and the race's own signals are
    /// recorded. `raceItemShot` (CI and PC, after `raceKeys`) has a fixture rival use a time bomb on another one, so the banner and the bomb show on my screen, and
    /// writes `plaza-race-item.png`. `raceEnd` ends the race and asks whether its scene is released and the plaza has its stage back and draws. The race is ended on every way out.
    @MainActor static func plazaRaceChecks(_ r: Recorder, _ c: PlazaWindowController, _ shell: WinPlazaWindow, _ hwnd: HWND) async {
        guard let router = shell.input else {
            r.add("plaza.raceShot", false, "the window has no input router")
            return
        }
        defer { c.endRace() }
        router.forwardToStage = true
        if onCI {
            forceForeground(hwnd)
            _ = SetFocus(hwnd)
        }
        let held = WeakRace()
        if await plazaRaceCourseChecks(r, c, shell, held) {
            c.endRace()
            let presents0 = shell.stats.presents
            await pumpFor(0.3)
            let racing = c.isRacing, stageBack = c.scene?.stage.delegate === c.scene, presents = shell.stats.presents - presents0
            let released = held.race == nil
            r.add("plaza.raceEnd", !racing && stageBack && released && presents > 0,
                  "racing \(racing) (expected false), the stage's delegate is the plaza's scene \(stageBack), the race's scene is released \(released), "
                  + "presents +\(presents) in 0.3 s (expected > 0)")
        } else {
            r.add("plaza.raceEnd", false, "no fixture race to end")
        }
    }

    /// The race on the stage for `plaza.raceShot`, `plaza.raceKeys` and `plaza.raceItemShot`; false when it never started. Its strong references end with this call.
    @MainActor private static func plazaRaceCourseChecks(_ r: Recorder, _ c: PlazaWindowController, _ shell: WinPlazaWindow, _ held: WeakRace) async -> Bool {
        func blockFrames(_ colour: PlazaRGBA) -> PlazaCharacterFrames {   // FIXTURE: as `shoot`'s
            var block = PlazaBitmap(width: 28, height: 32)
            for y in 2..<30 { for x in 3..<25 { block[x, y] = colour } }
            return PlazaCharacterFrames(front: [PlazaFrame(image: PlazaImage(bitmap: block), delay: 0.2)],
                                        back: [PlazaFrame(image: PlazaImage(bitmap: block), delay: 0.2)])
        }
        let seed: UInt64 = 7
        let startRow = PlazaRaceCourse.make(seed: seed, round: 1).startRow
        func startTile(_ seat: Int, ahead: Int) -> TilePoint {
            let t = PlazaRace.startTile(seat: seat, of: 4, row: startRow)
            return TilePoint(x: t.x, y: t.y - ahead)
        }
        func rival(_ i: Int, _ tile: TilePoint, stunned: Bool = false) -> PlazaRaceRival {
            PlazaRaceRival(id: "fixture-\(i)", seat: i, nickname: "Fixture \(i)", color: PlazaColor(hex: 0xFF8A80),
                           run: PlazaRaceRun(game: PlazaWindowController.raceFixtureGame, round: 1, tile: tile, facing: .up, stunned: stunned ? true : nil))
        }
        c.startRaceFixtureForTesting(seed: seed, rivals: [rival(1, startTile(1, ahead: 0)), rival(2, startTile(2, ahead: 2), stunned: true),
                                                          rival(3, startTile(3, ahead: 4))])
        guard let race = c.raceScene else {
            r.add("plaza.raceShot", false, "the fixture race did not start (no scene or tile sheet)")
            r.add("plaza.raceKeys", false, "no fixture race")
            return false
        }
        held.race = race
        race.giveItemForTesting(.bigLog)
        race.setCharacter(blockFrames(PlazaRGBA(r: 200, g: 80, b: 80, a: 255)))
        let colours = [PlazaRGBA(r: 90, g: 130, b: 220, a: 255), PlazaRGBA(r: 90, g: 190, b: 120, a: 255), PlazaRGBA(r: 220, g: 190, b: 80, a: 255)]
        for i in 1...3 { race.setRivalFrames("fixture-\(i)", blockFrames(colours[i - 1])) }
        let presents0 = shell.stats.presents, updates0 = race.updateCount
        await pumpFor(0.6)
        let presents = shell.stats.presents - presents0, updates = race.updateCount - updates0
        shell.drawForTesting()
        var written = false
        if let rgba = shell.frameRGBAForTesting(), let ws = shell.surfaceForTesting?.windowStats {
            written = writeFrame(rgba, Int(ws.bufferWidth), Int(ws.bufferHeight), "plaza-obstacle-race.png") == 0
        }
        let atStage = c.scene?.stage.delegate === race
        r.add("plaza.raceShot", c.isRacing && atStage && presents > 0 && updates > 0 && written,
              "racing \(c.isRacing), the stage's delegate is the race \(atStage), presents +\(presents) and race updates +\(updates) in 0.6 s, "
              + "plaza-obstacle-race.png written \(written) (FIXTURE colour blocks named Fixture 1..3, me with a big log item)")

        /// A fixture rival uses a time bomb on another one (not on me, so I am not moved); the banner and the bomb show on my screen. After
        /// `raceKeys`, so its expected tiles and actions are untouched.
        func itemShot() async {
            let me = race.runner.tile
            let user = TilePoint(x: me.x + 2, y: me.y - 1)
            race.setRivals([rival(1, user), rival(2, TilePoint(x: me.x - 3, y: me.y - 2)), rival(3, TilePoint(x: me.x + 5, y: me.y - 2))])
            await pumpFor(0.2)
            race.receive(PlazaRaceSignal(game: PlazaWindowController.raceFixtureGame, round: 1, action: .timeBomb, target: nil, direction: nil, tiles: nil,
                                         tile: user, targets: ["fixture-3"]), from: "fixture-1")
            await pumpFor(0.4)
            shell.drawForTesting()
            var written = false
            if let rgba = shell.frameRGBAForTesting(), let ws = shell.surfaceForTesting?.windowStats {
                written = writeFrame(rgba, Int(ws.bufferWidth), Int(ws.bufferHeight), "plaza-race-item.png") == 0
            }
            let banner = race.hudTexts.banner
            let named = banner == .used(name: "Fixture 1", color: PlazaColor(hex: 0xFF8A80), item: .timeBomb)
            r.add("plaza.raceItemShot", written && named,
                  "plaza-race-item.png written \(written), the banner is Fixture 1's time bomb \(named) (\(String(describing: banner))), "
                  + "the bomb over Fixture 3 \(race.rivals.hasBomb("fixture-3")) (FIXTURE colour blocks)")
        }
        guard onCI else {
            r.add("plaza.raceKeys", true, "skipped: real keys are injected on CI only; the PC checklist has the arrows, C, V, Z and Space on the course")
            await itemShot()
            return true
        }
        // The arrows, with the rivals ten rows ahead of me.
        let ahead = race.runner.tile.y - 10
        race.setRivals((1...3).map { rival($0, TilePoint(x: 2 + 4 * ($0 - 1), y: ahead)) })
        await pumpFor(0.3)
        var arrowsOK = true
        var arrowLog: [String] = []
        for (code, name, dx, dy) in [(PlazaKeyCode.up, "up", 0, -1), (PlazaKeyCode.down, "down", 0, 1),
                                     (PlazaKeyCode.left, "left", -1, 0), (PlazaKeyCode.right, "right", 1, 0)] {
            let from = race.runner.tile
            await tap(code, hold: 0.3)   // returns 0.04 s after the release
            let moved = race.runner.tile
            await pumpFor(0.21)
            let stopped = race.runner.tile
            await pumpFor(0.4)
            let later = race.runner.tile
            let ok = (moved.x - from.x) * dx + (moved.y - from.y) * dy >= 1 && later == stopped
            arrowsOK = arrowsOK && ok
            arrowLog.append("\(name) \(tileText(from)) -> \(tileText(moved)), stopped \(tileText(stopped)) -> \(tileText(later)) \(ok ? "ok" : "FAIL")")
        }
        // C, V, Space (the fixture's big log, then nothing), Z (jump) and Space (a big log again), with Fixture 1 on the tile to my right.
        let me = race.runner.tile
        race.setRivals([rival(1, TilePoint(x: me.x + 1, y: me.y)), rival(2, TilePoint(x: 0, y: me.y - 10)), rival(3, TilePoint(x: 13, y: me.y - 10))])
        await pumpFor(1.5)
        var actions: [PlazaRaceSignal.Action] = []
        race.onSignal = { actions.append($0.action) }
        await tap(PlazaKeyCode.c)
        await pumpFor(0.4)
        await tap(PlazaKeyCode.c, hold: 0.9)
        await pumpFor(0.4)
        await tap(PlazaKeyCode.v)
        await pumpFor(0.4)
        await tap(PlazaKeyCode.space)   // the big log the screenshot gave me
        await pumpFor(0.4)
        await tap(PlazaKeyCode.space)   // no item now: nothing (Space overtook before the rework)
        await pumpFor(0.4)
        await tap(PlazaKeyCode.z)
        let jumped = race.isAirborneForTesting()   // a jump lasts 0.36 s; tap returns 0.04 s after the release
        await pumpFor(0.8)
        race.giveItemForTesting(.bigLog)
        await tap(PlazaKeyCode.space)
        await pumpFor(0.4)
        let expected: [PlazaRaceSignal.Action] = [.tackle, .tackle, .hit, .bigLog, .bigLog]
        r.add("plaza.raceKeys", arrowsOK && jumped && actions == expected && race.heldItem == nil,
              "arrows (0.3 s hold, tiles before -> after, then while stopped): " + arrowLog.joined(separator: "; ")
              + "; Z left the ground \(jumped) (expected true); recorded actions \(actions.map(\.rawValue)) (expected \(expected.map(\.rawValue))), item left \(String(describing: race.heldItem)) (expected nil), "
              + "Fixture 1 beside me at \(tileText(me))")
        await itemShot()
        return true
    }

    /// plaza.keys, plaza.repeat, plaza.walk, plaza.altAlone, plaza.altGr, plaza.resignReleasesKeys, plaza.imeOff, plaza.click.
    @MainActor static func plazaInputChecks(_ r: Recorder, _ shell: WinPlazaWindow, _ hwnd: HWND, scene: PlazaScene) async {
        guard let router = shell.input else {
            r.add("plaza.keys", false, "the window has no input router")
            return
        }
        if onCI {
            forceForeground(hwnd)
            _ = SetFocus(hwnd)
            await pumpFor(0.2)
        }
        await plazaImeCheck(r, shell, hwnd, router)
        await plazaMouseChecks(r, shell, hwnd, router)
        guard onCI else {
            r.add("plaza.keys", true, "skipped: real keys are injected on CI only (a person's own keyboard is not touched); the PC checklist has them")
            return
        }
        let other: WinSinkWindow? = try? WinSinkWindow(className: "PokeTokenBarSelftestFocus", title: "focus", style: 0x10CF_0000, exStyle: 0,
                                                        x: 700, y: 60, width: 300, height: 200)
        defer { other?.destroy() }
        scene.applyMembers([])
        forceForeground(hwnd)
        _ = SetFocus(hwnd)
        await pumpFor(0.3)
        let foreground = GetForegroundWindow() == hwnd && GetFocus() == hwnd
        defer {   // never leave a modifier down on the runner
            for s in [scanShift, scanControl] { sendScan(s, up: true) }
            sendScan(scanAlt, up: true)
            sendScan(scanAlt, extended: true, up: true)
        }

        // plaza.keys: every key the Mac scene names reaches the shared input once, by position, with its modifiers.
        var downs: [PlazaKeyEvent] = [], ups: [UInt16] = []
        router.forwardToStage = false
        router.keyObserver = { downs.append($0) }
        router.keyUpObserver = { ups.append($0) }
        let keys: [UInt16] = [PlazaKeyCode.a, PlazaKeyCode.d, PlazaKeyCode.f, PlazaKeyCode.g, PlazaKeyCode.z, PlazaKeyCode.x, PlazaKeyCode.c,
                              PlazaKeyCode.v, PlazaKeyCode.w, PlazaKeyCode.one, PlazaKeyCode.two, PlazaKeyCode.three, PlazaKeyCode.four,
                              PlazaKeyCode.five, PlazaKeyCode.p, PlazaKeyCode.returnKey, PlazaKeyCode.space, PlazaKeyCode.escape,
                              PlazaKeyCode.keypadEnter, PlazaKeyCode.left, PlazaKeyCode.right, PlazaKeyCode.down, PlazaKeyCode.up, 27, 24]
        for k in keys { await tap(k) }
        let plainChars = downs.suffix(2).map { $0.characters ?? "nil" }   // "-" and "="
        key(24, down: false)
        sendScan(scanShift, up: false)
        await pumpFor(0.04)
        await tap(24)   // Shift + "=" is "+" on a US layout
        sendScan(scanShift, up: true)
        await pumpFor(0.04)
        let plus = downs.last
        let got = downs.prefix(keys.count).map { $0.keyCode }
        let noRepeat = downs.allSatisfy { !$0.isRepeat }
        let plainMods = downs.prefix(keys.count).allSatisfy { $0.modifiers.isEmpty }
        r.add("plaza.keys", got == keys && Array(ups.prefix(keys.count)) == keys && noRepeat && plainMods && plainChars == ["-", "="]
                && plus?.characters == "+" && plus?.modifiers == [.shift] && foreground,
              "foreground+focus=\(foreground); SendInput scan codes down/up for \(keys.count) keys, each once in order: got=\(got == keys) ups=\(Array(ups.prefix(keys.count)) == keys) "
                + "no repeat flag=\(noRepeat) no modifiers=\(plainMods); '-' '=' characters \(plainChars) (US layout), Shift+'=' -> '\(plus?.characters ?? "nil")' mods=\(String(describing: plus?.modifiers.rawValue))")

        // plaza.repeat: bit 30 of lParam is the shared isRepeat (synthetic: one press and three auto-repeats), and a real held key.
        downs.removeAll()
        let rightScan = WinPlazaInput.scanCode(forMacKeyCode: PlazaKeyCode.right) ?? (0x4D, true)
        let base = LPARAM((Int(rightScan.scan) << 16) | (1 << 24) | 1)
        _ = SendMessageW(hwnd, 0x0100, 0x27, base)
        for _ in 0..<3 { _ = SendMessageW(hwnd, 0x0100, 0x27, base | LPARAM(1 << 30)) }
        _ = SendMessageW(hwnd, 0x0101, 0x27, base | LPARAM(1 << 30) | LPARAM(Int(truncatingIfNeeded: UInt32(1) << 31)))
        let synthetic = downs.map { $0.isRepeat }
        downs.removeAll()
        key(PlazaKeyCode.right, down: true)
        await pumpFor(0.9)
        key(PlazaKeyCode.right, down: false)
        await pumpFor(0.1)
        let real = downs.map { $0.isRepeat }
        let realOK = real.first == false && real.dropFirst().allSatisfy { $0 }
        r.add("plaza.repeat", synthetic == [false, true, true, true] && realOK && router.held.isEmpty,
              "synthetic WM_KEYDOWN press + 3 repeats -> isRepeat \(synthetic); a real held Right arrow 0.9 s: \(real.count) key-downs (first not a repeat, the rest repeats: \(realOK)); "
                + "held set after release \(router.held.sorted())")

        // plaza.walk: arrows walk (a tap is one tile), W/S do not (the Mac scene walks on arrows only), Shift runs, two keys at once.
        router.forwardToStage = true
        router.keyObserver = nil
        router.keyUpObserver = nil
        await pumpFor(0.3)
        func settle() async { _ = await waitUntil(timeout: 1.5) { !scene.walker.isWalking && !scene.walker.hasPendingMove } }
        func tapMove(_ code: UInt16) async -> (dx: Int, dy: Int) {
            let t0 = scene.walker.tile
            await tap(code)
            await pumpFor(0.05)
            await settle()
            let t1 = scene.walker.tile
            return (t1.x - t0.x, t1.y - t0.y)
        }
        // Pump latency (follow-up of 44297197674: a tap and a Shift hold moved nothing, then keys worked again): a message posted to a
        // window of ours and the time until the pump hands it over. Measured before and after the walk and at each retry, so a late pump
        // (a large number) and a lost key (a small one) can be told apart.
        let latencyProbe = try? WinSinkWindow(title: "PokeTokenBar selftest pump latency")
        defer { latencyProbe?.destroy() }
        let latencyMessage = UINT(WM_APP) + 0x24
        var latencyArrived: Double?
        _ = latencyProbe?.on(latencyMessage) { _, _ in latencyArrived = WinPlazaClock.seconds(); return 0 }
        func pumpLatency() async -> String {
            guard let probe = latencyProbe else { return "?" }
            latencyArrived = nil
            let t0 = WinPlazaClock.seconds()
            _ = PostMessageW(probe.hwnd, latencyMessage, 0, 0)
            _ = await waitUntil(timeout: 2, poll: 0.002) { latencyArrived != nil }
            return latencyArrived.map { String(format: "%.1f ms", ($0 - t0) * 1000) } ?? "over 2 s"
        }
        var retries: [String] = []
        let latencyBefore = await pumpLatency()
        let start = scene.walker.tile
        func capture(_ name: String) -> String {
            shell.drawForTesting()
            guard let rgba = shell.frameRGBAForTesting(), let ws = shell.surfaceForTesting?.windowStats else { return "no frame" }
            return "\(name) written=\(writeFrame(rgba, Int(ws.bufferWidth), Int(ws.bufferHeight), name))"
        }
        let beforeShot = capture("plaza-input-before.png")
        var log: [String] = []
        // horizontal pair, vertical pair: the first tap may meet an obstacle, then the pair is walked from the other side
        var free: [UInt16: Bool] = [:]
        var pairsOK = true
        for (a, b, horizontal) in [(PlazaKeyCode.right, PlazaKeyCode.left, true), (PlazaKeyCode.down, PlazaKeyCode.up, false)] {
            var da = await tapMove(a)
            var db: (dx: Int, dy: Int)
            if da.dx == 0 && da.dy == 0 {
                db = await tapMove(b)
                if db.dx == 0 && db.dy == 0 {  // neither way moved: tried once more (a second no-move fails the pair)
                    let pump = await pumpLatency()
                    retries.append("\(dirName(a))/\(dirName(b)) taps moved nothing (pump \(pump)): once more")
                    da = await tapMove(a)
                    if da.dx == 0 && da.dy == 0 { db = await tapMove(b) } else { db = (0, 0) }
                    if da.dx != 0 || da.dy != 0 {  // a moved on the retry: the pair goes on from there as without a wall
                        db = await tapMove(b)
                        free[a] = true
                        pairsOK = pairsOK && db.dx == -da.dx && db.dy == -da.dy
                        let axisOK = horizontal ? (abs(da.dx) + abs(db.dx) > 0 && da.dy == 0 && db.dy == 0) : (abs(da.dy) + abs(db.dy) > 0 && da.dx == 0 && db.dx == 0)
                        pairsOK = pairsOK && axisOK && max(abs(da.dx), abs(da.dy)) <= 1 && max(abs(db.dx), abs(db.dy)) <= 1
                        log.append("\(dirName(a)) \(da) then \(dirName(b)) \(db) (retried)")
                        continue
                    }
                }
                da = await tapMove(a)
                free[b] = db.dx != 0 || db.dy != 0
                pairsOK = pairsOK && (db.dx != 0 || db.dy != 0) && da.dx == -db.dx && da.dy == -db.dy
            } else {
                db = await tapMove(b)
                free[a] = true
                pairsOK = pairsOK && db.dx == -da.dx && db.dy == -da.dy
            }
            let axisOK = horizontal ? (abs(da.dx) + abs(db.dx) > 0 && da.dy == 0 && db.dy == 0) : (abs(da.dy) + abs(db.dy) > 0 && da.dx == 0 && db.dx == 0)
            pairsOK = pairsOK && axisOK && max(abs(da.dx), abs(da.dy)) <= 1 && max(abs(db.dx), abs(db.dy)) <= 1
            log.append("\(dirName(a)) \(da) then \(dirName(b)) \(db)")
        }
        let afterPairs = scene.walker.tile
        for code in [PlazaKeyCode.w, 1 /* S */] as [UInt16] { await tap(code) }
        await pumpFor(0.4)
        let wsNoWalk = scene.walker.tile == afterPairs
        // The place has changed since the taps: which way is open here is asked again before each use. Both ways are tried (the fallback
        // is no longer taken on trust: run 44297197674 took "up" after a "down" tap moved nothing, and "up" moved nothing either); when
        // neither moves, once more; a second time is a failure (nil).
        var directionsOK = true
        func openDirection(_ a: UInt16, _ b: UInt16) async -> UInt16 {
            for attempt in 1...2 {
                let m = await tapMove(a)
                if m.dx != 0 || m.dy != 0 { _ = await tapMove(b); return a }
                let n = await tapMove(b)
                if n.dx != 0 || n.dy != 0 { _ = await tapMove(a); return b }
                let pump = await pumpLatency()
                retries.append("\(dirName(a))/\(dirName(b)) neither moved, attempt \(attempt) (pump \(pump))")
            }
            directionsOK = false
            return a
        }
        var hDir = await openDirection(PlazaKeyCode.right, PlazaKeyCode.left)
        var vDir = await openDirection(PlazaKeyCode.down, PlazaKeyCode.up)
        _ = free
        // plaza.walkRetry: the retry keeps its teeth, proved in every run with taps that are not sent: both taps of the first try lost ->
        // the second try finds the way; all four lost -> the way is not found (plaza.walk would fail).
        do {
            let okBefore = directionsOK, retriesBefore = retries.count, at = scene.walker.tile
            tapsToDrop = 2
            _ = await openDirection(PlazaKeyCode.right, PlazaKeyCode.left)
            let foundOnRetry = directionsOK && retries.count == retriesBefore + 1 && tapsToDrop == 0
            tapsToDrop = 4
            _ = await openDirection(PlazaKeyCode.right, PlazaKeyCode.left)
            let failedTwice = !directionsOK && tapsToDrop == 0
            tapsToDrop = 0
            directionsOK = okBefore
            retries.removeLast(retries.count - retriesBefore)
            r.add("plaza.walkRetry", foundOnRetry && failedTwice && scene.walker.tile == at,
                  "two lost taps: found on the retry=\(foundOnRetry); four lost taps: not found=\(failedTwice); walker back at \(tileText(at))=\(scene.walker.tile == at)")
        }
        // Shift runs: the walker runs while Shift and the arrow are held, and not without Shift.
        var walkedRunning = false
        key(hDir, down: true)
        for _ in 0..<5 { await pumpFor(0.1); walkedRunning = walkedRunning || scene.walker.isRunning }
        key(hDir, down: false)
        await pumpFor(0.1); await settle()
        // Shift held with the open vertical way: the walker runs. A hold that moved the walker not at all is tried once more (a hold
        // that moved but did not run fails at once: that is the rule under test).
        var ranRunning = false
        for attempt in 1...2 {
            let before = scene.walker.tile
            sendScan(scanShift, up: false)
            await pumpFor(0.06)
            key(vDir, down: true)
            for _ in 0..<5 { await pumpFor(0.1); ranRunning = ranRunning || scene.walker.isRunning }
            key(vDir, down: false)
            sendScan(scanShift, up: true)
            await pumpFor(0.1); await settle()
            if ranRunning || scene.walker.tile != before || attempt == 2 { break }
            let pump = await pumpLatency()
            retries.append("Shift+\(dirName(vDir)) moved nothing (pump \(pump)): once more")
        }
        // Two arrows at once (rollover): the last pressed leads, the earlier one takes over when it is let go.
        hDir = await openDirection(PlazaKeyCode.right, PlazaKeyCode.left)
        vDir = await openDirection(PlazaKeyCode.down, PlazaKeyCode.up)
        let beforeBoth = scene.walker.tile
        key(hDir, down: true)
        key(vDir, down: true)
        await pumpFor(0.1)
        let heldBoth = router.held == [hDir, vDir]
        await pumpFor(0.4)
        let leading = scene.walker.tile
        key(vDir, down: false)
        await pumpFor(0.5)
        let after = scene.walker.tile
        let stillHolding = router.held == [hDir] && scene.walker.isHoldingKey
        key(hDir, down: false)
        await pumpFor(0.1); await settle()
        let leadMoved = leading.y != beforeBoth.y && leading.x == beforeBoth.x
        let followed = after.x != leading.x || stillHolding   // the open way may end at a wall: the earlier key stays held either way
        let afterShot = capture("plaza-input-after.png")
        let latencyAfter = await pumpLatency()
        r.add("plaza.walk", pairsOK && wsNoWalk && !walkedRunning && ranRunning && heldBoth && leadMoved && followed && foreground && directionsOK,
              "start \(tileText(start)); taps: \(log.joined(separator: "; ")); W and S taps walked nothing=\(wsNoWalk) (A is prayer and D dance on the Mac; only arrows walk); "
                + "running while holding \(dirName(hDir)) without Shift=\(walkedRunning), with Shift on \(dirName(vDir))=\(ranRunning); "
                + "\(dirName(hDir))+\(dirName(vDir)) both held=\(heldBoth) (\(router.held.sorted())): the last leads \(tileText(beforeBoth))->\(tileText(leading)) (moved=\(leadMoved)), "
                + "then \(dirName(hDir)) alone \(tileText(leading))->\(tileText(after)) (followed=\(followed)); frames \(beforeShot) at \(tileText(start)), \(afterShot) at \(tileText(scene.walker.tile)); "
                + "open ways found=\(directionsOK); pump latency before \(latencyBefore), after \(latencyAfter); retries: \(retries.isEmpty ? "none" : retries.joined(separator: "; "))")

        // plaza.altAlone: a lone Alt press must not put the window in menu mode (the next key would go to the system menu).
        var gui = GUITHREADINFO()
        gui.cbSize = DWORD(MemoryLayout<GUITHREADINFO>.size)
        sendScan(scanAlt, up: false)
        await pumpFor(0.05)
        sendScan(scanAlt, up: true)
        await pumpFor(0.15)
        _ = GetGUIThreadInfo(GetCurrentThreadId(), &gui)
        let menuFlags = gui.flags & 0xC   // GUI_INMENUMODE | GUI_SYSTEMMENUMODE
        hDir = await openDirection(PlazaKeyCode.right, PlazaKeyCode.left)
        let t0 = scene.walker.tile
        await tap(hDir)
        await pumpFor(0.05)
        await settle()
        let moved = scene.walker.tile != t0
        // Alt+arrow: the key still walks (Alt is ⌥ and does not block walking on the Mac), through WM_SYSKEYDOWN.
        sendScan(scanAlt, up: false)
        await pumpFor(0.03)
        let t1 = scene.walker.tile
        let back: UInt16 = hDir == PlazaKeyCode.right ? PlazaKeyCode.left : PlazaKeyCode.right
        await tap(back)
        await pumpFor(0.05)
        await settle()
        sendScan(scanAlt, up: true)
        await pumpFor(0.1)
        let altArrow = scene.walker.tile != t1
        r.add("plaza.altAlone", menuFlags == 0 && moved && altArrow,
              "Alt press and release: menu mode flags=\(menuFlags); the next \(dirName(hDir)) tap moved=\(moved) \(tileText(t0))->\(tileText(scene.walker.tile)); Alt held + arrow walks=\(altArrow)")
        await pumpFor(0.2)

        // plaza.altGr: left Ctrl + right Alt (what AltGr sends) is not the Ctrl chord: W does not close the plaza.
        downs.removeAll()
        router.keyObserver = { downs.append($0) }
        sendScan(scanControl, up: false)
        sendScan(scanAlt, extended: true, up: false)
        await pumpFor(0.05)
        await tap(PlazaKeyCode.w)
        sendScan(scanAlt, extended: true, up: true)
        sendScan(scanControl, up: true)
        await pumpFor(0.2)
        router.keyObserver = nil
        let stillOpen = shell.hwndForTesting == hwnd
        let wEvent = downs.first { $0.keyCode == PlazaKeyCode.w }
        r.add("plaza.altGr", stillOpen && wEvent?.modifiers == [.option],
              "LCtrl + RAlt + W: window still open=\(stillOpen), W reached the scene with modifiers \(String(describing: wEvent?.modifiers.rawValue)) (expected only option = \(PlazaModifiers.option.rawValue); Ctrl+W alone closes, plaza.ctrlW)")

        // plaza.resignReleasesKeys: another window takes the foreground while an arrow is down.
        key(hDir, down: true)
        await pumpFor(0.25)
        let heldBefore = scene.walker.isHoldingKey && router.held.contains(hDir)
        let releases0 = router.counts.releases
        var upsSeen: [UInt16] = []
        router.keyUpObserver = { upsSeen.append($0) }
        if let other { forceForeground(other.hwnd) }
        await pumpFor(0.4)
        router.keyUpObserver = nil
        let heldAfter = scene.walker.isHoldingKey
        let stopped = !scene.walker.isWalking
        key(hDir, down: false)
        await pumpFor(0.1)
        forceForeground(hwnd)
        _ = SetFocus(hwnd)
        await pumpFor(0.2)
        r.add("plaza.resignReleasesKeys", heldBefore && !heldAfter && stopped && router.held.isEmpty && router.counts.releases == releases0 + 1 && upsSeen == [hDir],
              "\(dirName(hDir)) held=\(heldBefore); another window activated mid-hold: scene still holds=\(heldAfter) walking stopped=\(stopped), key-ups reported \(upsSeen.map(dirName)), "
                + "releases +\(router.counts.releases - releases0), router held \(router.held.sorted())")
        router.forwardToStage = true
        scene.applyMembers([])
    }

    /// plaza.imeOff: the scene window has no IME context; a key the IME took (VK_PROCESSKEY) is still the key at its position.
    @MainActor private static func plazaImeCheck(_ r: Recorder, _ shell: WinPlazaWindow, _ hwnd: HWND, _ router: WinPlazaInputRouter) async {
        let raw = UnsafeMutableRawPointer(hwnd)
        let plain: WinSinkWindow? = try? WinSinkWindow(className: "PokeTokenBarSelftestImePlain", title: "ime", style: 0x00CF_0000, exStyle: 0,
                                                        x: 700, y: 300, width: 200, height: 120)
        defer { plain?.destroy() }
        let contrast = plain.map { ptb_window_ime_has_context(UnsafeMutableRawPointer($0.hwnd)) == 1 } ?? false
        let off = !shell.imeHasContext
        shell.setIMEEnabled(true)
        let onAgain = shell.imeHasContext
        shell.setIMEEnabled(false)
        let offAgain = !shell.imeHasContext
        _ = ptb_window_ime_set(raw, 1)   // something gave the context back: the next focus puts it away again
        _ = SendMessageW(hwnd, 0x0007, 0, 0)
        let reasserted = !shell.imeHasContext
        var downs: [PlazaKeyEvent] = []
        router.forwardToStage = false
        router.keyObserver = { downs.append($0) }
        let wBits = LPARAM((0x11 << 16) | 1), aBits = LPARAM((0x1E << 16) | 1)
        _ = SendMessageW(hwnd, 0x0100, 0xE5, wBits)   // VK_PROCESSKEY, scan code of W
        _ = SendMessageW(hwnd, 0x0100, 0x51, aBits)   // the key at A's position on a layout that types Q there
        router.keyObserver = nil
        router.forwardToStage = true
        let processKeyOK = downs.map { $0.keyCode } == [PlazaKeyCode.w, PlazaKeyCode.a]
        r.add("plaza.imeOff", off && offAgain && reasserted && processKeyOK && (!contrast || onAgain == contrast),
              "scene window has no IME context=\(off) (a plain window of the thread has one=\(contrast)); setIMEEnabled(true) -> context=\(onAgain), false -> none=\(offAgain); "
                + "context given back then WM_SETFOCUS -> none again=\(reasserted); VK_PROCESSKEY+W scan and a mismatched VK at A's scan reach the scene as \(downs.map { $0.keyCode }) "
                + "(w=\(PlazaKeyCode.w), a=\(PlazaKeyCode.a)); IME open status=\(ptb_window_ime_open(raw)) (no Korean IME on the runner: the real Hangul-mode key is on the PC checklist)")
    }

    /// plaza.click: mouse down/up/move/wheel in window points at 96-192 dpi, capture, right/middle ignored, Ctrl+wheel ignored.
    @MainActor private static func plazaMouseChecks(_ r: Recorder, _ shell: WinPlazaWindow, _ hwnd: HWND, _ router: WinPlazaInputRouter) async {
        var wr = RECT()
        _ = GetWindowRect(hwnd, &wr)
        var events: [PlazaMouseEvent] = []
        router.mouseObserver = { events.append($0) }
        defer { router.mouseObserver = nil }
        var dpiLines: [String] = []
        var dpiOK = true
        for dpi: UInt32 in [96, 120, 144, 192] {
            var rect = wr
            _ = withUnsafeMutablePointer(to: &rect) { SendMessageW(hwnd, 0x02E0, WPARAM(dpi | (dpi << 16)), LPARAM(Int(bitPattern: $0))) }
            await pumpFor(0.1)
            events.removeAll()
            let at = LPARAM((217 << 16) | 333)
            _ = SendMessageW(hwnd, 0x0201, 1, at)
            _ = SendMessageW(hwnd, 0x0202, 0, at)
            _ = SendMessageW(hwnd, 0x0204, 2, at)   // right button: nothing
            _ = SendMessageW(hwnd, 0x0205, 0, at)
            let s = CGFloat(dpi) / 96
            let expect = CGPoint(x: 333 / s, y: 217 / s)
            let ok = events.count == 2 && events[0].kind == .down && events[1].kind == .up
                && events.allSatisfy { abs($0.location.x - expect.x) < 0.001 && abs($0.location.y - expect.y) < 0.001 }
            dpiOK = dpiOK && ok
            dpiLines.append("\(dpi): (333,217) px -> \(events.first.map { "(\($0.location.x),\($0.location.y))" } ?? "none") expected (\(expect.x),\(expect.y)) events \(events.count)")
        }
        var back = wr
        _ = withUnsafeMutablePointer(to: &back) { SendMessageW(hwnd, 0x02E0, WPARAM(96 | (96 << 16)), LPARAM(Int(bitPattern: $0))) }
        await pumpFor(0.2)
        _ = SetWindowPos(hwnd, nil, wr.left, wr.top, wr.right - wr.left, wr.bottom - wr.top, UINT(SWP_NOZORDER | SWP_NOACTIVATE))
        await pumpFor(0.2)

        // wheel: a notch, fractions that add up to a notch, the horizontal wheel, Ctrl+wheel (pinch).
        var origin = POINT(x: 100, y: 100)
        _ = ClientToScreen(hwnd, &origin)
        let screen = LPARAM(Int(UInt32(UInt16(truncatingIfNeeded: origin.y)) << 16 | UInt32(UInt16(truncatingIfNeeded: origin.x))))
        func wheel(_ delta: Int16, _ message: UINT, keys: UInt64 = 0) {
            _ = SendMessageW(hwnd, message, (WPARAM(UInt16(bitPattern: delta)) << 16) | keys, screen)
        }
        let lines = Int(ptb_input_wheel_lines(0)), chars = Int(ptb_input_wheel_lines(1))
        events.removeAll()
        wheel(120, 0x020A)
        let notch = events.last
        events.removeAll()
        for _ in 0..<8 { wheel(15, 0x020A) }
        let fractions = events.reduce(CGFloat(0)) { acc, e in if case .scroll(_, let dy) = e.kind { return acc + dy } else { return acc } }
        events.removeAll()
        wheel(120, 0x020E)
        let horizontal = events.last
        events.removeAll()
        let pinch0 = router.counts.ignoredPinch
        wheel(120, 0x020A, keys: 0x0008)
        let pinchIgnored = events.isEmpty && router.counts.ignoredPinch == pinch0 + 1
        func scroll(_ e: PlazaMouseEvent?) -> (CGFloat, CGFloat, CGPoint)? {
            if let e, case .scroll(let dx, let dy) = e.kind { return (dx, dy, e.location) } else { return nil }
        }
        let n = scroll(notch), h = scroll(horizontal)
        let wheelOK = n?.1 == CGFloat(lines * 10) && n?.0 == 0 && n?.2 == CGPoint(x: 100, y: 100) && fractions == CGFloat(lines * 10)
            && h?.0 == CGFloat(-chars * 10) && h?.1 == 0 && pinchIgnored

        // capture lost while a button is down: the press is cancelled somewhere nothing can be hit.
        events.removeAll()
        _ = SendMessageW(hwnd, 0x0201, 1, LPARAM((50 << 16) | 60))
        _ = ReleaseCapture()   // the window sends itself WM_CAPTURECHANGED, as when another window takes the mouse
        let cancelled = events.count == 2 && events[1].kind == .up && events[1].location == WinPlazaInputRouter.nowhere && GetCapture() != hwnd

        // a real press dragged out of the window still gets its release (capture).
        var real: [PlazaMouseEvent] = []
        var captured = false, capturedOutside = false
        var downAt = POINT(x: 200, y: 150)
        if onCI {
            _ = ClientToScreen(hwnd, &downAt)
            router.mouseObserver = { real.append($0) }
            _ = SetCursorPos(downAt.x, downAt.y)
            await pumpFor(0.1)
            sendMouse(Int32(MOUSEEVENTF_LEFTDOWN))
            await pumpFor(0.1)
            captured = GetCapture() == hwnd
            _ = SetCursorPos(2, 2)
            await pumpFor(0.15)
            capturedOutside = GetCapture() == hwnd
            sendMouse(Int32(MOUSEEVENTF_LEFTUP))
            await pumpFor(0.15)
            router.mouseObserver = { events.append($0) }
        }
        let kinds = real.map { $0.kind }
        let upEvent = real.last { $0.kind == .up }   // the pointer's exit (hover ends) may follow the release
        let realOK = !onCI || (captured && capturedOutside && GetCapture() != hwnd && kinds.first == .down && upEvent != nil
            && (upEvent?.location.x ?? 0) < 0 && real.first?.location == CGPoint(x: 200, y: 150))
        r.add("plaza.click", dpiOK && wheelOK && cancelled && realOK,
              "points at dpi [\(dpiLines.joined(separator: "; "))]; right button ignored; wheel notch dy=\(n?.1 ?? -1) (\(lines) lines x 10), 8 x 15/120 notches sum=\(fractions), "
                + "horizontal dx=\(h?.0 ?? -1) (\(chars) chars, sign flipped), at (\(n?.2.x ?? -1),\(n?.2.y ?? -1)), Ctrl+wheel ignored=\(pinchIgnored); lost capture cancels the press=\(cancelled); "
                + (onCI ? "real press dragged outside: captured=\(captured) still captured outside=\(capturedOutside) events \(kinds.count) first \(kinds.first.map { "\($0)" } ?? "-") last \(kinds.last.map { "\($0)" } ?? "-") up at x=\(upEvent?.location.x ?? 0)"
                        : "real press skipped (not CI)"))
    }

    /// plaza.ctrlW: Ctrl+W closes the plaza through the shared path (the Mac's ⌘W). Reopens it and returns the new window.
    @MainActor static func plazaCtrlWCheck(_ r: Recorder, _ c: PlazaWindowController, _ shell: WinPlazaWindow, _ hwnd: HWND) async -> HWND {
        guard onCI else {
            r.add("plaza.ctrlW", true, "skipped: real keys are injected on CI only")
            return hwnd
        }
        forceForeground(hwnd)
        _ = SetFocus(hwnd)
        await pumpFor(0.3)
        let foreground = GetForegroundWindow() == hwnd
        let closes0 = shell.lastClosed?.stats.ticks
        sendScan(scanControl, up: false)
        await pumpFor(0.05)
        sendScan(0x11, up: false)
        let closed = await waitUntil(timeout: 2) { shell.hwndForTesting == nil }
        sendScan(0x11, up: true)
        sendScan(scanControl, up: true)
        await pumpFor(0.1)
        let reported = shell.lastClosed != nil && (closes0 == nil || shell.lastClosed?.stats.ticks != closes0 || closed)
        c.show()
        _ = await waitUntil(timeout: 3) { shell.stats.presents >= 1 }
        let fresh = shell.hwndForTesting ?? hwnd
        forceForeground(fresh)
        r.add("plaza.ctrlW", closed && reported && foreground,
              "foreground=\(foreground); LCtrl + W (SendInput scan codes) closed the plaza window=\(closed) through the controller (closed event recorded=\(reported)); reopened=\(shell.hwndForTesting != nil)")
        return fresh
    }
}
#endif
