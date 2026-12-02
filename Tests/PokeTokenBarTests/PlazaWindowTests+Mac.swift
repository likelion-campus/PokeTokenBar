import XCTest
import AppKit
import SpriteKit
import SwiftUI
@testable import PokeTokenBar

private struct NoSprites: PlazaSpriteFetching {
    func animated(speciesID: Int, shiny: Bool, form: PokemonForm?, back: Bool) async -> [(image: PlazaImage, delay: TimeInterval)] { [] }
    func still(speciesID: Int, shiny: Bool, form: PokemonForm?, back: Bool) async -> PlazaImage? { nil }
    func egg() async -> PlazaImage? { nil }
}

@MainActor private final class RecordingEvents: PlazaWindowEvents {
    var log: [String] = []
    func contentHeightDidChange(_ height: CGFloat) { log.append("height \(Int(height))") }
    func setRendering(visible: Bool) { log.append("visible \(visible)") }
    func didResignKey() { log.append("resign") }
    func didBecomeKey() { log.append("become") }
    func handleClose() { log.append("close") }
}

@MainActor private final class Written { var pngs: [Data] = [] }

/// The Mac shell (`PlazaMacWindow`, Track A Task 12) builds today's window: the same views in the same order with the same
/// constraints, the `SKView` presenting the stage's `SKScene`, and it forwards the window's events. The windows here are
/// never ordered on screen and nothing is activated.
@MainActor final class PlazaWindowMacShellTests: XCTestCase {
    private static let park: @MainActor (Duration) async -> Void = { _ in try? await Task.sleep(for: .seconds(3600)) }

    private func controller(shell: (any PlazaWindowShell)?, photoWriter: @escaping (Data) -> Bool = { _ in false }) -> PlazaWindowController {
        PlazaWindowController(preferences: PlazaPreferences(defaults: TestDefaults.make(suite: "plaza.macshell.\(UUID())")),
                              loader: PlazaCharacterLoader(fetcher: NoSprites()),
                              nickname: { "tester" }, memberID: { "member-1" }, subject: { .init(speciesID: 25, isShiny: false) },
                              photoWriter: photoWriter,
                              renderCheckSleep: Self.park, focusTickSleep: Self.park, dittoLoopSleep: Self.park, dittoSeed: { 7 },
                              shell: shell)
    }

    private func describe(_ c: NSLayoutConstraint, _ names: [ObjectIdentifier: String]) -> String? {
        guard String(describing: type(of: c)) != "NSAutoresizingMaskLayoutConstraint", c.relation == .equal,
              let first = c.firstItem as? NSView, let a = names[ObjectIdentifier(first)] else { return nil }
        func attr(_ x: NSLayoutConstraint.Attribute) -> String {
            switch x {
            case .top: "top"
            case .bottom: "bottom"
            case .leading: "leading"
            case .trailing: "trailing"
            case .width: "width"
            case .height: "height"
            default: "attr\(x.rawValue)"
            }
        }
        let k = String(format: "%g", c.constant)
        guard let secondItem = c.secondItem else { return "\(a).\(attr(c.firstAttribute)) = \(k)" }
        guard let second = secondItem as? NSView, let b = names[ObjectIdentifier(second)] else { return nil }
        return "\(a).\(attr(c.firstAttribute)) = \(b).\(attr(c.secondAttribute)) + \(k)"
    }

    /// The window `show()` built before the split, view by view and constraint by constraint (copied from its code).
    func testMacShellBuildsTheSameViewStack() async throws {
        let name = "PlazaWindowMacShellTests.\(UUID())"
        defer { NSWindow.removeFrame(usingName: name) }
        let c = controller(shell: RecordingPlazaShell())
        c.prepareScene()
        let scene = try XCTUnwrap(c.scene)
        let shell = PlazaMacWindow(autosaveName: name, front: { _ in XCTFail("this test never brings a window forward") })
        let overlays = c.overlayBindings
        shell.open(stage: scene.stage, title: "팀 광장 · 개발팀", overlays: overlays)
        let w = try XCTUnwrap(shell.windowForTesting)
        let view = try XCTUnwrap(shell.skViewForTesting)
        let chat = try XCTUnwrap(overlays.chatInput as? PlazaChatInput)
        XCTAssertFalse(w.isVisible, "never ordered on screen")

        XCTAssertEqual(w.styleMask, [.titled, .closable, .miniaturizable, .resizable])
        XCTAssertEqual(w.title, "팀 광장 · 개발팀")
        XCTAssertEqual(w.contentMinSize, NSSize(width: 600, height: 372))
        XCTAssertFalse(w.isReleasedWhenClosed)
        XCTAssertEqual(w.level, .normal)
        XCTAssertTrue(w.delegate === shell)
        XCTAssertTrue(w.firstResponder === view, "the scene takes the keys")
        XCTAssertTrue(view.ignoresSiblingOrder)
        XCTAssertTrue(view.allowsTransparency)
        XCTAssertEqual(view.autoresizingMask, [.width, .height])
        XCTAssertTrue(view.scene === (scene.stage as? SpriteKitStage)?.skScene, "the stage's SKScene is presented")
        XCTAssertTrue(shell.renderLoop === view)
        let container = try XCTUnwrap(w.contentView)
        XCTAssertEqual(view.frame, container.bounds)

        let subs = container.subviews
        XCTAssertEqual(subs.map { String(describing: type(of: $0)) },
                       ["SKView", "PlazaPanelHostView", "PlazaPanelHostView", "PlazaPanelHostView", "PlazaPanelHostView", "PlazaPanelHostView",
                        "PlazaPanelHostView", "PlazaPanelHostView", "PlazaPanelHostView", "PlazaPanelHostView",
                        "PlazaPanelHostView", "PlazaPanelHostView", "PlazaPanelHostView", "PlazaPanelHostView", "PlazaPanelHostView", "PlazaPanelHostView", "PlazaPanelHostView", "PlazaPanelHostView", "PlazaPanelHostView", "NSView"],
                       "bottom first, as show() added them; the photo frame's, the menu's and the pills' hosts right above the overlay, the minimap's, the clock's, the guide's, the toggle's and the picker's hosts where their hosting views were")
        guard subs.count == 20 else { return }
        XCTAssertEqual(subs.compactMap { ($0 as? PlazaPanelHostView)?.panelID },
                       [.roster, .drawBoard, .board, .card, .photoFrame, .menu, .gameTitle, .gameCard, .pills, .berryTable, .chipTable, .auctionTable, .chatLog, .minimap, .clock, .shortcuts, .backgroundToggle, .nameColorPicker])
        XCTAssertTrue(subs[19] === chat.view, "the chat field's bar is on top")
        for v in subs.dropFirst() { XCTAssertFalse(v.translatesAutoresizingMaskIntoConstraints) }
        let named = ["roster", "drawBoard", "board", "card", "photoFrame", "menu", "gameTitle", "gameCard", "pills", "berryTable", "chipTable", "auctionTable", "chatLog", "map", "clock", "shortcuts", "toggle", "colorPicker", "chatBar"]
        var names = [ObjectIdentifier(container): "container"]
        for (i, n) in named.enumerated() { names[ObjectIdentifier(subs[i + 1])] = n }
        func installed() -> (between: [String], own: Set<String>) {
            let all = ([container] + subs).flatMap(\.constraints).compactMap { describe($0, names) }
            return (all.filter { $0.contains(" + ") }.sorted(), Set(all.filter { !$0.contains(" + ") }))
        }
        let expected = [
            "roster.top = container.top + 0", "roster.bottom = container.bottom + 0",
            "roster.leading = container.leading + 0", "roster.trailing = container.trailing + 0",
            "drawBoard.top = container.top + 0", "drawBoard.bottom = container.bottom + 0",
            "drawBoard.leading = container.leading + 0", "drawBoard.trailing = container.trailing + 0",
            "board.top = container.top + 0", "board.bottom = container.bottom + 0",
            "board.leading = container.leading + 0", "board.trailing = container.trailing + 0",
            "card.top = container.top + 0", "card.bottom = container.bottom + 0",
            "card.leading = container.leading + 0", "card.trailing = container.trailing + 0",
            "chatBar.bottom = container.bottom + -16", "chatBar.leading = container.leading + 16",
            "chatLog.top = container.top + 0", "chatLog.bottom = container.bottom + 0",
            "chatLog.leading = container.leading + 0", "chatLog.trailing = container.trailing + 0",
            // The panel hosts cover the window; the HUD places the clock on the minimap (PlazaHUDTests).
            "pills.top = container.top + 0", "pills.bottom = container.bottom + 0",
            "pills.leading = container.leading + 0", "pills.trailing = container.trailing + 0",
            "clock.top = container.top + 0", "clock.bottom = container.bottom + 0",
            "clock.leading = container.leading + 0", "clock.trailing = container.trailing + 0",
            // The HUD places the guide under the toggle and the picker beside it (PlazaHUDControlsTests).
            "menu.top = container.top + 0", "menu.bottom = container.bottom + 0",
            "menu.leading = container.leading + 0", "menu.trailing = container.trailing + 0",
            "map.top = container.top + 0", "map.bottom = container.bottom + 0",
            "map.leading = container.leading + 0", "map.trailing = container.trailing + 0",
            "photoFrame.top = container.top + 0", "photoFrame.bottom = container.bottom + 0",
            "photoFrame.leading = container.leading + 0", "photoFrame.trailing = container.trailing + 0",
            "gameTitle.top = container.top + 0", "gameTitle.bottom = container.bottom + 0",
            "gameTitle.leading = container.leading + 0", "gameTitle.trailing = container.trailing + 0",
            "gameCard.top = container.top + 0", "gameCard.bottom = container.bottom + 0",
            "gameCard.leading = container.leading + 0", "gameCard.trailing = container.trailing + 0",
            "shortcuts.top = container.top + 0", "shortcuts.bottom = container.bottom + 0",
            "shortcuts.leading = container.leading + 0", "shortcuts.trailing = container.trailing + 0",
            "toggle.top = container.top + 0", "toggle.bottom = container.bottom + 0",
            "toggle.leading = container.leading + 0", "toggle.trailing = container.trailing + 0",
            "colorPicker.top = container.top + 0", "colorPicker.bottom = container.bottom + 0",
            "colorPicker.leading = container.leading + 0", "colorPicker.trailing = container.trailing + 0",
            "berryTable.top = container.top + 0", "berryTable.bottom = container.bottom + 0",
            "berryTable.leading = container.leading + 0", "berryTable.trailing = container.trailing + 0",
            "chipTable.top = container.top + 0", "chipTable.bottom = container.bottom + 0",
            "chipTable.leading = container.leading + 0", "chipTable.trailing = container.trailing + 0",
            "auctionTable.top = container.top + 0", "auctionTable.bottom = container.bottom + 0",
            "auctionTable.leading = container.leading + 0", "auctionTable.trailing = container.trailing + 0",
        ]
        XCTAssertEqual(installed().between, expected.sorted())
        XCTAssertTrue(installed().own.isSuperset(of: ["chatBar.width = \(String(format: "%g", PlazaChatLog.width))"]),
                      "\(installed().own)")

        // The chat log is a panel now: above the field is the panel's offset, not a constraint (no constraint changes at all).
        shell.setChatLogAboveInput(true)
        XCTAssertEqual(installed().between, expected.sorted())
        shell.setChatLogAboveInput(false)
        XCTAssertEqual(installed().between, expected.sorted())

        chat.open()
        shell.setHiddenPanels(PlazaPanelID.hiddenInPhotoMode)
        XCTAssertEqual(subs.map(\.isHidden), [false, true, true, false, false, false, false, false, false, false, false, false, false, true, true, true, true, true, true, false],
                       "photo mode hides the roster, the drawing board, chat log, map, clock, guide and both toggles; not the scene, the board, the card, the photo frame, the minigame panels and pills or the open field")
        shell.setHiddenPanels([])
        XCTAssertEqual(subs.map(\.isHidden), Array(repeating: false, count: 20))
        shell.focusChatInput()
        XCTAssertFalse(w.firstResponder === view, "the field takes the keys")
        shell.focusScene()
        XCTAssertTrue(w.firstResponder === view)
        chat.close()

        shell.setTransparent(true)
        XCTAssertFalse(w.isOpaque)
        XCTAssertEqual(w.backgroundColor, .clear)
        XCTAssertFalse(w.hasShadow)
        shell.setTransparent(false)
        XCTAssertTrue(w.isOpaque)
        XCTAssertEqual(w.backgroundColor, .windowBackgroundColor)
        XCTAssertTrue(w.hasShadow)
        shell.setTitle("팀 광장")
        XCTAssertEqual(w.title, "팀 광장")
        XCTAssertFalse(shell.isFrontmost)
        XCTAssertFalse(shell.isInLiveResize)
        XCTAssertEqual(shell.diagnostics.isKey, false)

        shell.stopPresenting()
        XCTAssertNil(view.scene)
        XCTAssertNil(shell.renderLoop)
        shell.dismantle()
        XCTAssertNil(w.delegate)
        XCTAssertNil(w.contentView)
        XCTAssertNil(shell.windowForTesting)
        shell.setHiddenPanels(PlazaPanelID.hiddenInPhotoMode)
        XCTAssertFalse(subs[1].isHidden, "a dismantled window's views are let go of")
        c.handleClose()
    }

    /// While a menu is open its panel catches every click the controls above it do not take: the guide, toggle and picker (and
    /// the chat log) take theirs first, the minimap and the clock (no clicks) let them through to the catcher, and it sits
    /// above the roster and the scene. Nothing catches clicks while no menu is open.
    /// At a table, the bubbles keep clear of the REAL chat log and field, with the emoji grid closed and open (the grid makes the field about 130 pt taller).
    func testTableBubblesStayClearOfTheRealChatLogAndFieldWithTheEmojiGridOpen() async throws {
        let name = "PlazaWindowMacShellTests.\(UUID())"
        defer { NSWindow.removeFrame(usingName: name) }
        let shell = PlazaMacWindow(autosaveName: name, front: { _ in XCTFail("this test never brings a window forward") })
        let c = controller(shell: shell)
        c.prepareScene()
        let scene = try XCTUnwrap(c.scene)
        let overlays = c.overlayBindings
        shell.open(stage: scene.stage, title: "팀 광장", overlays: overlays)
        let w = try XCTUnwrap(shell.windowForTesting)
        XCTAssertFalse(w.isVisible, "never ordered on screen")
        w.setContentSize(NSSize(width: 800, height: 500))
        let container = try XCTUnwrap(w.contentView)
        container.layoutSubtreeIfNeeded()
        let chat = try XCTUnwrap(overlays.chatInput as? PlazaChatInput)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        for (i, line) in ["하나", "둘", "셋", "넷"].enumerated() {
            overlays.chatLog.append(time: now, name: "가", text: line, color: PlazaNameColor.palette[0], isLoud: i == 3)
        }
        c.setBerryBoardForTesting(PlazaBerryTablePanelTests.board(seats: 8))
        for seat in 0..<8 { c.tableChat.show("안녕하세요 \(seat)", by: "m\(seat)", at: PlazaBerry.uptime() + Double(seat)) }
        scene.handleKeyDown(keyCode: 36, characters: nil, isRepeat: false)   // Enter at the table
        XCTAssertTrue(chat.isOpen, "test precondition")
        let table = try XCTUnwrap(c.hud.panels.first { $0.id == .berryTable } as? PlazaBerryTablePanel)

        func windowFrame(_ v: NSView) -> CGRect {
            container.layoutSubtreeIfNeeded()
            let f = v.frame
            return CGRect(x: f.minX, y: container.isFlipped ? f.minY : container.bounds.height - f.maxY, width: f.width, height: f.height)
        }
        func settle() async { for _ in 0..<40 { await Task.yield() } }
        var closedHeight: CGFloat = 0
        for grid in [false, true] {
            if grid { chat.emojiButton.performClick(nil) }
            XCTAssertEqual(chat.isEmojiPanelOpen, grid)
            await settle()
            let bar = windowFrame(chat.view)
            if !grid { closedHeight = bar.height } else { XCTAssertGreaterThan(bar.height, closedHeight + 100, "test precondition: the grid makes the field taller") }
            let frames = c.hud.layout(viewport: c.hud.viewport, scale: c.hud.scale)
            let log = try XCTUnwrap(frames[.chatLog], "the log shows while the field is open")
            XCTAssertFalse(table.placedBubbles.isEmpty, "test precondition: bubbles are placed")
            for b in table.placedBubbles {
                XCTAssertFalse(b.frame.intersects(bar), "grid \(grid): the bubble of seat \(b.seat) \(b.frame) is over the field \(bar)")
                XCTAssertFalse(b.frame.intersects(log), "grid \(grid): the bubble of seat \(b.seat) \(b.frame) is over the log \(log)")
            }
        }
    }

    func testAnOpenMenuCatchesClicksBelowTheControls() async throws {
        let name = "PlazaWindowMacShellTests.\(UUID())"
        defer { NSWindow.removeFrame(usingName: name) }
        let c = controller(shell: RecordingPlazaShell())
        c.prepareScene()
        let scene = try XCTUnwrap(c.scene)
        let shell = PlazaMacWindow(autosaveName: name, front: { _ in XCTFail("this test never brings a window forward") })
        let overlays = c.overlayBindings
        shell.open(stage: scene.stage, title: "t", overlays: overlays)
        let container = try XCTUnwrap(shell.windowForTesting?.contentView)
        container.layoutSubtreeIfNeeded()
        let subs = container.subviews
        func hosts(at p: CGPoint) -> PlazaPanelID? { (container.hitTest(NSPoint(x: p.x, y: container.bounds.height - p.y)) as? PlazaPanelHostView)?.panelID }
        let size = container.bounds.size
        let frames = c.hud.layout(viewport: c.hud.viewport, scale: c.hud.scale)
        func mid(_ id: PlazaPanelID, dy: CGFloat = 0.5) -> CGPoint { let f = frames[id]!; return CGPoint(x: f.midX, y: f.minY + f.height * dy) }
        XCTAssertNil(hosts(at: CGPoint(x: size.width / 2, y: size.height / 2)), "no menu: the scene gets the click")
        overlays.overlayModel.content = .memberMenu(PlazaMemberMenu(memberID: "m", nickname: "민수"))
        for _ in 0..<20 { await Task.yield() }
        container.layoutSubtreeIfNeeded()
        XCTAssertEqual(hosts(at: CGPoint(x: size.width / 2, y: size.height - 80)), .menu, "far from everything: the catcher")
        XCTAssertEqual(hosts(at: CGPoint(x: size.width - 100, y: 60)), .menu, "over the roster: the catcher is above it")
        let toggle = frames[.backgroundToggle]!
        XCTAssertEqual(hosts(at: CGPoint(x: toggle.midX, y: toggle.midY)), .backgroundToggle, "the toggle takes its click first")
        let minimap = frames[.minimap]!
        XCTAssertEqual(hosts(at: CGPoint(x: minimap.midX, y: minimap.midY)), .menu, "the minimap takes no clicks: they reach the catcher")
        XCTAssertLessThan(try XCTUnwrap(subs.firstIndex { ($0 as? PlazaPanelHostView)?.panelID == .menu }),
                          try XCTUnwrap(subs.firstIndex { ($0 as? PlazaPanelHostView)?.panelID == .shortcuts }))
        overlays.overlayModel.content = .none
        for _ in 0..<20 { await Task.yield() }
        XCTAssertNil(hosts(at: CGPoint(x: size.width / 2, y: size.height - 80)), "closed again: the click goes to the scene")
        shell.stopPresenting()
        shell.dismantle()
        c.handleClose()
    }

    /// Each SwiftUI view gets its own action: the no-argument closures all have the same type, so a swap would still compile.
    func testEachOverlayViewCallsItsOwnAction() async throws {
        let name = "PlazaWindowMacShellTests.\(UUID())"
        defer { NSWindow.removeFrame(usingName: name) }
        let c = controller(shell: RecordingPlazaShell())
        c.prepareScene()
        let scene = try XCTUnwrap(c.scene)
        let shell = PlazaMacWindow(autosaveName: name, front: { _ in XCTFail("this test never brings a window forward") })
        shell.open(stage: scene.stage, title: "t", overlays: c.overlayBindings)
        let subs = try XCTUnwrap(shell.windowForTesting?.contentView).subviews
        guard subs.count == 20 else { return XCTFail("\(subs)") }
        func state() -> [Bool] { [c.isChatLogExpanded, c.areShortcutsFolded, c.isBackgroundHidden, c.isNameColorPickerOpen] }
        func click(_ id: PlazaPanelID, _ point: (CGRect) -> CGPoint) throws {
            // A click on the panel's host view: the HUD's frame for the panel, the point in it, down and up through the host.
            let host = try XCTUnwrap(subs.compactMap { $0 as? PlazaPanelHostView }.first { $0.panelID == id })
            XCTAssertEqual(host.panelID, id)
            host.superview?.layoutSubtreeIfNeeded()
            let frame = try XCTUnwrap(c.hud.layout(viewport: c.hud.viewport, scale: c.hud.scale)[id])
            let p = point(frame)
            let local = NSPoint(x: p.x, y: host.bounds.height - p.y)
            XCTAssertTrue(host.hitTest(host.convert(local, to: host.superview)) === host, "\(id): the host takes the click")
            for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let e = try XCTUnwrap(NSEvent.mouseEvent(with: kind, location: host.convert(local, to: nil), modifierFlags: [], timestamp: 0,
                                                         windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                if kind == .leftMouseDown { host.mouseDown(with: e) } else { host.mouseUp(with: e) }
            }
        }
        XCTAssertEqual(state(), [false, false, false, false])
        _ = c.chatInputForTesting.onSubmit?("안녕")   // a line in the log: nothing shows (or takes clicks) while it is empty
        for _ in 0..<20 { await Task.yield() }
        try click(.chatLog, { CGPoint(x: $0.maxX - 20, y: $0.minY + 14) })
        XCTAssertEqual(state(), [true, false, false, false], "the chat log's button expands the log")
        try click(.shortcuts, { CGPoint(x: $0.minX + 20, y: $0.minY + 14) })
        XCTAssertEqual(state(), [true, true, false, false], "the guide's header folds the guide")
        try click(.backgroundToggle, { CGPoint(x: $0.midX, y: $0.midY) })
        XCTAssertEqual(state(), [true, true, false, false], "the eye button's first click hides the UI, not the background")
        try click(.backgroundToggle, { CGPoint(x: $0.midX, y: $0.midY) })
        XCTAssertEqual(state(), [true, true, true, false], "its second click shows the UI again and hides the background")
        try click(.nameColorPicker, { CGPoint(x: $0.minX + 20, y: $0.minY + 14) })
        XCTAssertEqual(state(), [true, true, true, true], "the colour button opens the palette")
        for _ in 0..<20 { await Task.yield() }   // the HUD draws the palette on the main actor's next turn
        let picker = try XCTUnwrap(c.hud.panels.first { $0.id == .nameColorPicker } as? PlazaNameColorPickerPanel)
        let swatch = picker.render(scale: 2, viewport: c.hud.viewport, graphics: c.hud.graphics).accessibility[3].frame
        try click(.nameColorPicker, { CGPoint(x: $0.minX + swatch.midX, y: $0.minY + swatch.midY) })
        XCTAssertEqual(c.shownNameColor, PlazaNameColor.hexes[2])
        XCTAssertFalse(c.isNameColorPickerOpen)
        c.rosterModel.entries = (0..<7).map {
            PlazaRosterEntry(id: "m\($0)", nickname: "m\($0)", speciesID: 25, speciesName: "피카츄", gender: nil,
                             isShiny: false, presence: .idle, isMe: false)
        }
        for _ in 0..<20 { await Task.yield() }
        let m = PlazaRosterMetrics.self
        try click(.roster, { CGPoint(x: $0.maxX - m.padding - m.pagerHitSize / 2, y: $0.minY + m.padding + m.headerHeight / 2) })
        XCTAssertEqual(c.rosterModel.page, 1, "the roster's arrows turn its page")
        shell.stopPresenting()
        shell.dismantle()
        c.handleClose()
    }

    /// `open` centres the window before restoring the saved frame, so a saved position wins. Observable on a window that
    /// is never shown: the saved frame is applied when the autosave name is set.
    ///
    /// The expectation is what AppKit itself restores for that name, not the frame that was saved: `setFrameUsingName`
    /// re-maps a frame to the current displays (the saved string carries the saving screen's rect), so on some display
    /// arrangements a frame saved at (120, 140) comes back elsewhere (gate 4761 tests: (4430, -87) on a three-display Mac).
    func testASavedFrameWinsOverCentring() async throws {
        let name = "PlazaWindowMacShellTests.\(UUID())"
        defer { NSWindow.removeFrame(usingName: name) }
        let style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
        func neverShown() -> NSWindow {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 640), styleMask: style, backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            return w
        }
        let saved = NSWindow(contentRect: NSRect(x: 120, y: 140, width: 700, height: 500),
                             styleMask: style, backing: .buffered, defer: true)
        saved.isReleasedWhenClosed = false
        saved.saveFrame(usingName: name)
        let restored = neverShown()
        restored.center()
        XCTAssertTrue(restored.setFrameUsingName(name))
        let centred = neverShown()
        centred.center()
        XCTAssertNotEqual(restored.frame.origin, centred.frame.origin, "the fixture tells the restored frame from the centred one")
        XCTAssertEqual(restored.frame.size, saved.frame.size, "the size is restored as saved on any arrangement")
        let c = controller(shell: RecordingPlazaShell())
        c.prepareScene()
        let shell = PlazaMacWindow(autosaveName: name, front: { _ in XCTFail("this test never brings a window forward") })
        shell.open(stage: try XCTUnwrap(c.scene).stage, title: "t", overlays: c.overlayBindings)
        let w = try XCTUnwrap(shell.windowForTesting)
        XCTAssertEqual(w.frame, restored.frame, "the frame AppKit restores for the name, not the centred one")
        XCTAssertEqual(c.rosterModel.capacity, PlazaRoster.capacity(forHeight: 500), "the roster fits the restored height")
        shell.stopPresenting()
        shell.dismantle()
        c.handleClose()
    }

    /// Through `show()`: the window's `SKView` presents the scene's stage and its key and frame events reach the
    /// controller's scene; closing stops the presentation, then the scene and its `SKScene` are freed.
    func testTheMacShellPresentsTheStageUntilTheSceneIsLetGo() async throws {
        let name = "PlazaWindowMacShellTests.\(UUID())"
        defer { NSWindow.removeFrame(usingName: name) }
        let shell = PlazaMacWindow(autosaveName: name, front: { _ in })
        let c = controller(shell: shell)
        weak var scene: PlazaScene?
        weak var host: PlazaSKScene?
        var view: SKView?
        do {
            c.show()
            let v = try XCTUnwrap(shell.skViewForTesting)
            let sk = try XCTUnwrap(v.scene as? PlazaSKScene)
            XCTAssertTrue(sk === (c.scene?.stage as? SpriteKitStage)?.skScene)
            XCTAssertTrue(sk.stage?.delegate === c.scene, "frames and keys reach the controller's scene")
            XCTAssertTrue(c.renderLoop === v)
            XCTAssertFalse(try XCTUnwrap(shell.windowForTesting).isVisible)
            scene = c.scene
            host = sk
            view = v
        }
        for _ in 0..<20 { await Task.yield() }
        XCTAssertNotNil(scene, "presented: the controller keeps the scene")
        XCTAssertNotNil(host?.stage?.delegate, "the presented SKScene still reaches its scene")
        c.handleClose()
        XCTAssertNil(view?.scene, "the view presents nothing once closed")
        XCTAssertNil(shell.windowForTesting)
        view = nil
        for _ in 0..<50 { await Task.yield() }
        XCTAssertNil(scene)
        XCTAssertNil(host, "the old SKScene is freed")
    }

    /// With no window, bringing the plaza forward does nothing: the activation (the injected `front`) is never reached, so a
    /// stray caller can't steal focus. Nothing is really activated here.
    func testBringToFrontWithoutAWindowDoesNotActivate() async {
        var activations = 0
        let shell = PlazaMacWindow(autosaveName: "unused", front: { _ in activations += 1 })
        shell.bringToFront()
        XCTAssertEqual(activations, 0)
        let c = controller(shell: shell)
        c.closeIfOpen()
        shell.bringToFront()
        XCTAssertEqual(activations, 0, "a controller that never showed the plaza brings nothing forward")
    }

    func testTheMacShellIsInertWithoutAWindow() async {
        let shell = PlazaMacWindow(autosaveName: "unused", front: { _ in XCTFail("nothing to bring forward") })
        shell.bringToFront()
        shell.focusScene()
        shell.focusChatInput()
        shell.setTitle("x")
        shell.setTransparent(true)
        shell.setHiddenPanels(PlazaPanelID.hiddenInPhotoMode)
        shell.setChatLogAboveInput(true)
        shell.requestClose()
        shell.stopPresenting()
        shell.dismantle()
        XCTAssertNil(shell.renderLoop)
        XCTAssertFalse(shell.isFrontmost)
        XCTAssertFalse(shell.isInLiveResize)
        XCTAssertNil(shell.diagnostics.occlusionVisible)
        XCTAssertNil(shell.diagnostics.isKey)
    }

    /// Every delegate call becomes one event, unchanged; a resize before the window exists (restoring the saved frame) is
    /// not reported, as before.
    func testTheMacShellForwardsItsWindowEvents() async throws {
        let name = "PlazaWindowMacShellTests.\(UUID())"
        defer { NSWindow.removeFrame(usingName: name) }
        let c = controller(shell: RecordingPlazaShell())
        c.prepareScene()
        let shell = PlazaMacWindow(autosaveName: name, front: { _ in })
        let events = RecordingEvents()
        shell.events = events
        let note = Notification(name: NSWindow.didResizeNotification)
        shell.windowDidResize(note)
        XCTAssertEqual(events.log, [], "no window yet")
        shell.open(stage: try XCTUnwrap(c.scene).stage, title: "t", overlays: c.overlayBindings)
        let w = try XCTUnwrap(shell.windowForTesting)
        events.log = []
        shell.windowDidResize(note)
        shell.windowDidMiniaturize(note)
        shell.windowDidDeminiaturize(note)
        shell.windowDidChangeOcclusionState(note)
        shell.windowDidResignKey(note)
        shell.windowDidBecomeKey(note)
        shell.windowWillClose(note)
        let height = Int(try XCTUnwrap(w.contentView).bounds.height)
        XCTAssertEqual(events.log, ["height \(height)", "visible false", "visible true",
                                    "visible \(w.occlusionState.contains(.visible))", "resign", "become", "close"])
        shell.stopPresenting()
        shell.dismantle()
        c.handleClose()
    }

    /// The photo goes to the injected writer (never the real pasteboard) and the banner says so; the only window call is
    /// photo mode hiding the HUD.
    func testAPhotoGoesToTheWriterWithoutAWindowCall() async throws {
        let shell = RecordingPlazaShell()
        let written = Written()
        let c = controller(shell: shell, photoWriter: { written.pngs.append($0); return true })
        c.show()
        _ = shell.take()
        let scene = try XCTUnwrap(c.scene)
        scene.handleKeyDown(keyCode: PlazaKeyCode.p, characters: nil, isRepeat: false)
        scene.handleKeyUp(keyCode: PlazaKeyCode.p)
        scene.handleKeyDown(keyCode: PlazaKeyCode.p, characters: nil, isRepeat: false)
        XCTAssertEqual(written.pngs.count, 1)
        XCTAssertEqual(written.pngs.first.map { Array($0.prefix(4)) }, [0x89, 0x50, 0x4E, 0x47], "a PNG")
        XCTAssertEqual(c.banner, L(.ko).plazaPhotoCopied)
        XCTAssertEqual(shell.take(), [.setHiddenPanels(PlazaPanelID.hiddenInPhotoMode)])
        c.handleClose()
    }
}

extension PlazaWindowTests {
    func testRosterCapacityUsesTheRestoredWindowHeight() async {
        let name = "PlazaWindowTests.\(UUID())"
        defer { NSWindow.removeFrame(usingName: name) }
        let rect = { (height: CGFloat) in NSRect(x: 100, y: 100, width: 960, height: height) }
        NSWindow(contentRect: rect(320), styleMask: [.titled, .resizable], backing: .buffered, defer: true)
            .saveFrame(usingName: name)
        let w = NSWindow(contentRect: rect(640), styleMask: [.titled, .resizable], backing: .buffered, defer: true)
        w.isReleasedWhenClosed = false
        let model = PlazaRosterModel()
        PlazaMacWindow.restoreFrame(w, into: model, autosaveName: name)
        XCTAssertEqual(w.contentView?.bounds.height, 320, "the fixture must restore the saved size")
        XCTAssertEqual(model.capacity, PlazaRoster.capacity(forHeight: 320))
        XCTAssertNotEqual(model.capacity, PlazaRoster.capacity(forHeight: 640), "the fixture must tell the sizes apart")
    }

    /// With the background hidden the minimap is a dim, see-through panel; the dots stay as they are.
    func testMinimapDimsWhenTheBackgroundIsHidden() async throws {
        let map = PlazaImage(bitmap: PlazaBitmap(width: 48, height: 32, fill: PlazaRGBA(r: 110, g: 186, b: 84, a: 255)))
        func meanAlpha(hidden: Bool) throws -> Double {
            let background = PlazaBackgroundModel()
            background.isHidden = hidden
            let panel = PlazaMinimapPanel(model: PlazaMinimapModel(), background: background, worldSize: PlazaMapData.map.pixelSize,
                                          mapImage: { map })
            let drawing = panel.render(scale: 1, viewport: .zero, graphics: PlatformPlaza.graphics)
            guard case .image(let image, _)? = drawing.layers.first else { throw XCTSkip("no plate") }
            let px = image.pixels
            return Double(stride(from: 3, to: px.bytes.count, by: 4).reduce(0) { $0 + Int(px.bytes[$1]) }) / Double(px.bytes.count / 4) / 255
        }
        let shown = try meanAlpha(hidden: false), dimmed = try meanAlpha(hidden: true)
        XCTAssertGreaterThan(shown, 0.9, "opaque while the map is shown")
        XCTAssertLessThan(dimmed, 0.7, "see-through while the background is hidden")
    }



    /// The roster draws under the minimap and the clock, so its reserve must cover both as they really measure.
    func testRosterClearanceCoversTheMinimapAndTheClock() async {
        let map = NSHostingView(rootView: LegacyPlazaMinimapView(model: PlazaMinimapModel(), mapImage: NSImage(size: NSSize(width: 1, height: 1)),
                                                                 worldSize: PlazaMapData.map.pixelSize))
        let clock = PlazaClockPanel(worldSize: PlazaMapData.map.pixelSize)
        clock.update(PlazaDaylight.clockText(Date(), core: .standard))
        // The clock panel's image keeps 1 point of stroke room above and below the pill.
        let clockHeight = clock.size(in: CGSize(width: 960, height: 640), scale: 2, text: PlatformPlaza.graphics.text).height - 2 * PlazaPanelStyle.strokeRoom
        XCTAssertEqual(map.fittingSize.height, PlazaPanelStyle.minimapHeight(worldSize: PlazaMapData.map.pixelSize), "the clock sits on this")
        // 16 below the map and 6 between the map and the clock, as the window lays them out.
        XCTAssertLessThanOrEqual(16 + map.fittingSize.height + 6 + clockHeight, PlazaRosterMetrics.bottomClearance)
    }

    func testRosterPageTurnsFromTheControllerAndResetsOnClose() async {
        let c = controller(defaults())
        c.prepareScene()
        c.rosterModel.entries = (0..<7).map {
            PlazaRosterEntry(id: "m\($0)", nickname: "m\($0)", speciesID: 25, speciesName: "피카츄", gender: nil,
                             isShiny: false, presence: .idle, isMe: false)
        }
        c.turnRosterPage(by: 1)
        XCTAssertEqual(c.rosterModel.page, 1, "the arrows are wired to the window's list")
        c.handleClose()
        XCTAssertEqual(c.rosterModel.page, 0, "reopening starts from the first page")
    }

}
