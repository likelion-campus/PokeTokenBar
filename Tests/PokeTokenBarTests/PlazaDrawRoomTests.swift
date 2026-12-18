import XCTest
@testable import PokeTokenBar

/// The drawing quiz board in the real HUD, as the controller builds it: in a small window the chat log shows 3 lines and the shortcuts guide is
/// folded while the board shows (nothing saved), in a big one nothing changes, and the display modes treat the board as a panel the game opened.
@MainActor final class PlazaDrawRoomTests: XCTestCase {
    private static let park: @MainActor (Duration) async -> Void = { _ in try? await Task.sleep(for: .seconds(3600)) }
    private let narrow = CGSize(width: 600, height: 372), wide = CGSize(width: 960, height: 640)

    @MainActor private struct Open {
        let c: PlazaWindowController
        let shell: RecordingPlazaShell
        let prefs: PlazaPreferences
        var panel: PlazaDrawPanel { c.hud.panels.first { $0.id == .drawBoard } as! PlazaDrawPanel }
    }

    private func open(_ viewport: CGSize, scale: CGFloat, guideFolded: Bool = false, lines: Int = 8, suite: String = "plaza.drawroom.\(UUID())") -> Open {
        let prefs = PlazaPreferences(defaults: TestDefaults.make(suite: suite))
        prefs.areShortcutsFolded = guideFolded
        let shell = RecordingPlazaShell()
        let c = PlazaWindowController(preferences: prefs, loader: PlazaCharacterLoader(fetcher: PlazaStubSpriteFetcher(log: { _ in })),
                                      nickname: { "tester" }, memberID: { "member-1" }, subject: { .init(speciesID: 25, isShiny: false) },
                                      teamName: { "개발팀" }, renderCheckSleep: Self.park, focusTickSleep: Self.park, dittoLoopSleep: Self.park, dittoSeed: { 7 },
                                      shell: shell, chatInput: PlazaStubChatInput())
        c.show()
        for i in 0..<lines { c.overlayBindings.chatLog.append(time: Date(), name: "지은", text: "추측 \(i)", color: PlazaColor(hex: 0xFF8A80)) }
        c.hud.setViewport(viewport, scale: scale)
        return Open(c: c, shell: shell, prefs: prefs)
    }

    private func settle() async { for _ in 0..<40 { await Task.yield() } }

    private let board = PlazaDrawBoard(head: "그림 퀴즈 3/6 · 그리는 사람 나", time: "⏱ 52", cover: nil, foot: .tools(word: "사과"), canDraw: true)

    func testASmallWindowMakesRoomWhileTheBoardShowsAndGivesItBack() async throws {
        for scale in [CGFloat(1), 1.25, 1.5, 2] {
            let o = open(narrow, scale: scale)
            await settle()
            let tag = "600x372 @\(scale)"
            XCTAssertEqual(o.c.chatLogVisibleCount, 6, tag)
            XCTAssertFalse(o.c.showsShortcutsFolded, tag)
            o.c.drawModel.board = board
            await settle()
            let placed = o.panel.layout(in: narrow, scale: scale, text: o.c.hud.graphics.text)
            XCTAssertEqual(o.c.chatLogVisibleCount, 3, "\(tag): the log shows 3 lines")
            XCTAssertTrue(o.c.showsShortcutsFolded, "\(tag): the guide is folded")
            XCTAssertFalse(o.c.areShortcutsFolded, "\(tag): the saved choice is untouched")
            XCTAssertFalse(o.prefs.areShortcutsFolded, tag)
            XCTAssertFalse(o.c.isChatLogExpanded, tag)
            XCTAssertTrue(placed.fits, "\(tag): fits")
            XCTAssertGreaterThanOrEqual(placed.cell, 2, tag)
            let frames = o.c.hud.layout(viewport: narrow, scale: scale)
            let mine = try XCTUnwrap(frames[.drawBoard], tag)
            XCTAssertTrue(PlazaTestGeometry.inside(mine, CGRect(origin: .zero, size: narrow)), "\(tag): inside the window \(mine)")
            for id in [PlazaPanelID.chatLog, .minimap, .clock, .shortcuts, .backgroundToggle, .nameColorPicker, .pills] {
                if let f = frames[id] { XCTAssertFalse(PlazaTestGeometry.overlaps(mine, f), "\(tag): \(id) is clear \(mine) \(f)") }
            }
            XCTAssertNotNil(frames[.chatLog], tag)
            o.c.drawModel.board = nil
            await settle()
            XCTAssertEqual(o.c.chatLogVisibleCount, 6, "\(tag): the log is back")
            XCTAssertFalse(o.c.showsShortcutsFolded, "\(tag): the guide is back")
            XCTAssertFalse(o.prefs.areShortcutsFolded, tag)
            o.c.handleClose()
        }
    }

    /// The cell the panel takes for `board` in the real controller, with `lines` chat lines in the log (the room it makes is part of the result).
    private func cell(_ board: PlazaDrawBoard, _ viewport: CGSize, _ scale: CGFloat, lines: Int) async -> Int {
        let o = open(viewport, scale: scale, lines: lines, suite: "plaza.drawroom.matrix")   // one suite: 70 controllers would wedge cfprefsd
        await settle()
        o.c.drawModel.board = board
        await settle()
        let cell = o.panel.layout(in: viewport, scale: scale, text: o.c.hud.graphics.text).cell
        o.c.handleClose()
        return cell
    }

    /// Spec 5: a guesser's cell is never under what main gave (main 3a49fd74), a drawer's never under the owner-accepted values, in every window,
    /// at every scale and with every chat-log length. Main's and the accepted values are floors: a larger cell is fine.
    func testNoStateGivesASmallerCellThanTheSpecPins() async {
        let l = L(.ko), lineCounts = [0, 1, 2, 3, 8]
        let one = PlazaDrawBoard(head: l.plazaDrawHead(turn: 3, of: 6, drawer: "민수"), time: "⏱ 52", cover: nil,
                                 foot: .lines([l.plazaDrawHintLater(seconds: 30)]), canDraw: false)
        let two = PlazaDrawBoard(head: l.plazaDrawHead(turn: 3, of: 6, drawer: "민수"), time: "⏱ 12", cover: nil,
                                 foot: .lines([l.plazaDrawHintLetters(2), l.plazaDrawHintInitials("ㅅㄱ")]), canDraw: false)
        let guesserOne: [(CGSize, CGFloat, [Int])] = [(narrow, 1, [3, 3, 2, 2, 2]), (narrow, 1.25, [3, 3, 3, 3, 3]), (narrow, 1.5, [4, 4, 4, 3, 3]),
                                                       (narrow, 2, [6, 6, 5, 4, 4]), (wide, 1, [6, 6, 6, 6, 5]), (wide, 2, [12, 12, 12, 12, 11])]
        let guesserTwo: [(CGFloat, [Int])] = [(1, [3, 2]), (1.25, [3, 2]), (1.5, [4, 3]), (2, [6, 4])]
        let drawer: [(CGSize, CGFloat, [Int])] = [(narrow, 1, [2, 2, 2, 2, 2]), (narrow, 1.25, [3, 3, 2, 2, 2]), (narrow, 1.5, [3, 3, 3, 3, 3]),
                                                   (narrow, 2, [4, 4, 4, 4, 4]), (wide, 1, [5, 5, 5, 5, 5]), (wide, 2, [11, 11, 11, 11, 10])]
        for (viewport, scale, cells) in guesserOne {
            for (lines, expected) in zip(lineCounts, cells) {
                let got = await cell(one, viewport, scale, lines: lines)
                XCTAssertGreaterThanOrEqual(got, expected, "guesser, 1 hint line, \(Int(viewport.width)) @\(scale), \(lines) chat lines")
            }
        }
        for (scale, cells) in guesserTwo {
            for (lines, expected) in zip([0, 8], cells) {
                let got = await cell(two, narrow, scale, lines: lines)
                XCTAssertGreaterThanOrEqual(got, expected, "guesser, 2 hint lines, 600 @\(scale), \(lines) chat lines")
            }
        }
        for (viewport, scale, cells) in drawer {
            for (lines, expected) in zip(lineCounts, cells) {
                let got = await cell(board, viewport, scale, lines: lines)
                XCTAssertGreaterThanOrEqual(got, expected, "drawer, \(Int(viewport.width)) @\(scale), \(lines) chat lines")
            }
        }
    }

    func testABigWindowReducesNothingAndTheBoardIsCentred() async throws {
        let o = open(wide, scale: 2)
        await settle()
        o.c.drawModel.board = board
        await settle()
        XCTAssertEqual(o.c.chatLogVisibleCount, 6)
        XCTAssertFalse(o.c.showsShortcutsFolded)
        let mine = try XCTUnwrap(o.c.hud.layout(viewport: wide, scale: 2)[.drawBoard])
        XCTAssertEqual(mine.midX, wide.width / 2, accuracy: 1)
        o.c.handleClose()
    }

    func testAGuideTheUserFoldedStaysFolded() async throws {
        let o = open(narrow, scale: 1, guideFolded: true)
        await settle()
        o.c.drawModel.board = board
        await settle()
        XCTAssertTrue(o.c.showsShortcutsFolded)
        o.c.drawModel.board = nil
        await settle()
        XCTAssertTrue(o.c.showsShortcutsFolded, "the user's own fold is still there")
        XCTAssertTrue(o.c.areShortcutsFolded)
        XCTAssertTrue(o.prefs.areShortcutsFolded)
        o.c.handleClose()
    }

    func testAnUnfoldedLogLooksFoldedWhileTheBoardShowsAndComesBack() async throws {
        let o = open(narrow, scale: 1)
        o.c.toggleChatLog()
        await settle()
        o.c.drawModel.board = board
        await settle()
        XCTAssertTrue(o.c.isChatLogExpanded, "the user's choice is untouched")
        XCTAssertEqual(o.c.chatLogVisibleCount, 3)
        XCTAssertTrue(try XCTUnwrap(o.panel.layout(in: narrow, scale: 1, text: o.c.hud.graphics.text)).fits)
        o.c.drawModel.board = nil
        await settle()
        XCTAssertTrue(o.c.isChatLogExpanded)
        o.c.handleClose()
    }

    func testOnceReducedItStaysReducedWhileTheBoardShows() async throws {
        let o = open(narrow, scale: 1)
        await settle()
        o.c.drawModel.board = board
        await settle()
        XCTAssertEqual(o.c.chatLogVisibleCount, 3)
        o.c.hud.setViewport(wide, scale: 2)
        await settle()
        XCTAssertEqual(o.c.chatLogVisibleCount, 3, "a bigger window does not flip it back")
        XCTAssertTrue(o.c.showsShortcutsFolded)
        o.c.drawModel.board = nil
        await settle()
        XCTAssertEqual(o.c.chatLogVisibleCount, 6)
        o.c.handleClose()
    }

    /// The display modes: with the UI hidden the board stays (it is the game's, not UI chrome), in photo mode it is hidden, and photo mode gives
    /// the log and the guide back.
    func testTheBoardStaysWithTheUIHiddenAndGoesInPhotoMode() async throws {
        let o = open(narrow, scale: 1)
        await settle()
        o.c.drawModel.board = board
        await settle()
        XCTAssertEqual(o.c.chatLogVisibleCount, 3)
        _ = o.shell.take()
        o.c.cycleDisplayMode()   // all shown -> UI hidden
        await settle()
        XCTAssertEqual(o.shell.take().compactMap { call -> Set<PlazaPanelID>? in if case .setHiddenPanels(let ids) = call { ids } else { nil } }.last, PlazaPanelID.hiddenWithUI)
        XCTAssertFalse(PlazaPanelID.hiddenWithUI.contains(.drawBoard), "the board stays shown")
        XCTAssertEqual(o.c.chatLogVisibleCount, 3, "the board still has its room")
        o.c.cycleDisplayMode()
        o.c.cycleDisplayMode()
        o.c.cycleDisplayMode()   // back to all shown
        _ = o.shell.take()
        o.c.scene?.enterPhotoMode()
        await settle()
        let photo = o.shell.take().compactMap { call -> Set<PlazaPanelID>? in if case .setHiddenPanels(let ids) = call { ids } else { nil } }.last
        XCTAssertEqual(photo, PlazaPanelID.hiddenInPhotoMode)
        XCTAssertTrue(photo?.contains(.drawBoard) == true, "photo mode hides it")
        XCTAssertEqual(o.c.chatLogVisibleCount, 6, "hidden: the log is as the user left it")
        o.c.scene?.exitPhotoMode()
        await settle()
        XCTAssertEqual(o.c.chatLogVisibleCount, 3, "and it makes room again when it returns")
        o.c.handleClose()
    }
}
