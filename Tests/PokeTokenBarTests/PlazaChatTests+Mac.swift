import XCTest
import AppKit
@testable import PokeTokenBar

private let returnKey: UInt16 = 36, keypadEnterKey: UInt16 = 76, rightKey: UInt16 = 124

private struct EmptyFetcher: PlazaSpriteFetching {
    func animated(speciesID: Int, shiny: Bool, form: PokemonForm?, back: Bool) async -> [(image: PlazaImage, delay: TimeInterval)] { [] }
    func still(speciesID: Int, shiny: Bool, form: PokemonForm?, back: Bool) async -> PlazaImage? { nil }
    func egg() async -> PlazaImage? { nil }
}

extension PlazaChatBubbleTests {

    func testTextIsDrawnInsideTheWhiteBody() throws {
        let image = try XCTUnwrap(PlazaChatBubble.image(text: "안녕하세요", scale: 2))
        let w = image.width, h = image.height
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image.cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
        // 테두리(2pt)와 꼬리(4pt)를 뺀 안쪽에 어두운 픽셀이 있으면 글자다.
        let dark = (6..<(h - 14)).reduce(0) { sum, y in
            sum + (6..<(w - 6)).filter { pixels[(y * w + $0) * 4] < 128 }.count
        }
        XCTAssertGreaterThan(dark, 0)
    }
}

@MainActor
final class PlazaChatInputTests: XCTestCase {
    private func input() -> (PlazaChatInput, sent: Box) {
        let box = Box()
        let i = PlazaChatInput()
        i.onSubmit = { box.sent.append($0); return box.accept }
        i.onClose = { box.closes += 1 }
        i.open()
        return (i, box)
    }

    final class Box {
        var sent: [String] = []
        var closes = 0
        var accept = true
    }

    /// 실제 입력 편집기를 쓰도록 창에 붙여 첫 응답자로 만든다. 창은 화면에 띄우지 않는다.
    private func editing(_ i: PlazaChatInput) throws -> (NSWindow, NSTextView) {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 40), styleMask: [.titled],
                         backing: .buffered, defer: true)
        w.isReleasedWhenClosed = false
        w.contentView = i.view
        XCTAssertTrue(w.makeFirstResponder(i.field))
        return (w, try XCTUnwrap(i.field.currentEditor() as? NSTextView))
    }

    /// The field was shorter than the pixel font's line, which cut off the tops of tall letters like the ㅎ stroke.
    func testFieldIsAsTallAsTheFontsLine() throws {
        let (i, _) = input()
        let (w, _) = try editing(i)
        defer { w.close() }
        i.view.layoutSubtreeIfNeeded()
        let font = try XCTUnwrap(i.field.font)
        XCTAssertGreaterThanOrEqual(i.field.frame.height, NSLayoutManager().defaultLineHeight(for: font))
    }

    /// Both placeholders fit the field at the plaza's input width; a longer one was cut off on the right.
    func testPlaceholdersFitTheField() throws {
        let (i, _) = input()
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: PlazaChatLog.width, height: 40), styleMask: [.borderless],
                         backing: .buffered, defer: true)
        w.contentView = i.view
        i.view.layoutSubtreeIfNeeded()
        let available = try XCTUnwrap(i.field.cell).titleRect(forBounds: i.field.bounds).width
        let l = L(.ko)
        for text in [l.plazaChatPlaceholder, l.plazaLoudPlaceholder] {
            let width = NSAttributedString(string: text, attributes: [.font: PlazaResources.font(.body)]).size().width
            XCTAssertLessThanOrEqual(width, available, text)
        }
    }

    func testEnterSendsTheTypedTextAndCloses() throws {
        let (i, box) = input()
        let (w, editor) = try editing(i)
        editor.insertText("안녕", replacementRange: editor.selectedRange())
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(box.sent, ["안녕"])
        XCTAssertFalse(i.isOpen)
        XCTAssertTrue(i.view.isHidden)
        XCTAssertEqual(box.closes, 1)
        w.contentView = nil
    }

    func testRefusedLineStaysInTheField() throws {
        let (i, box) = input()
        box.accept = false
        let (w, editor) = try editing(i)
        editor.insertText("안녕", replacementRange: editor.selectedRange())
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertTrue(i.isOpen)
        XCTAssertEqual(editor.string, "안녕")
        w.contentView = nil
    }

    /// A line that is taken while the field stays (a guess in the drawing quiz): the same editor goes on, emptied, and the next letters land in it.
    func testClearEmptiesTheLineAndKeepsTheEditor() throws {
        let (i, box) = input()
        let (w, editor) = try editing(i)
        i.onSubmit = { [weak i] in box.sent.append($0); i?.clear(); return false }
        editor.insertText("배", replacementRange: editor.selectedRange())
        editor.doCommand(by: #selector(NSResponder.insertTab(_:)))
        XCTAssertTrue(i.isLoud, "test precondition")
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(box.sent, ["배"])
        XCTAssertTrue(i.isOpen)
        XCTAssertEqual(box.closes, 0)
        XCTAssertTrue(i.field.currentEditor() === editor, "the field is still being edited by the same editor")
        XCTAssertTrue(w.firstResponder === editor, "and still has the keyboard")
        XCTAssertEqual(editor.string, "")
        XCTAssertEqual(i.field.stringValue, "")
        XCTAssertFalse(i.isLoud, "the next line starts as an ordinary line")
        editor.setMarkedText("ㄱ", selectedRange: NSRange(location: 1, length: 0), replacementRange: editor.selectedRange())
        editor.insertText("감", replacementRange: editor.markedRange())
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(box.sent, ["배", "감"], "the next line is whole: nothing of the first is left in it")
        XCTAssertTrue(i.isOpen)
        XCTAssertEqual(box.closes, 0)
        i.close()
        i.clear()
        XCTAssertFalse(i.isOpen, "clearing a closed line opens nothing")
        w.contentView = nil
    }

    /// AppKit ends the editing of an EMPTY field when its placeholder changes (and goes on editing it). The megaphone changes the placeholder:
    /// Tab on a line just opened closed the line.
    func testTabOnAnEmptyLineKeepsTheLineOpen() throws {
        let (i, box) = input()
        let (w, editor) = try editing(i)
        XCTAssertEqual(editor.string, "", "test precondition: nothing typed yet")
        editor.doCommand(by: #selector(NSResponder.insertTab(_:)))
        XCTAssertTrue(i.isLoud)
        XCTAssertTrue(i.isOpen, "the megaphone does not close the line")
        XCTAssertEqual(box.closes, 0)
        XCTAssertFalse(i.view.isHidden)
        XCTAssertTrue(w.firstResponder === i.field.currentEditor(), "the field keeps the keyboard")
        let now = try XCTUnwrap(i.field.currentEditor() as? NSTextView)
        now.insertText("모여", replacementRange: now.selectedRange())
        now.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(box.sent, ["모여"], "and the line typed after it is sent")
        w.contentView = nil
    }

    /// Leaving the field for another view still closes it (a click on the map).
    func testLeavingTheFieldStillClosesIt() throws {
        let (i, box) = input()
        let (w, _) = try editing(i)
        XCTAssertTrue(w.makeFirstResponder(nil))
        XCTAssertFalse(i.isOpen)
        XCTAssertEqual(box.closes, 1)
        w.contentView = nil
    }

    func testEnterWhileComposingOnlyFinishesTheSyllable() throws {
        let (i, box) = input()
        let (w, editor) = try editing(i)
        editor.setMarkedText("하", selectedRange: NSRange(location: 1, length: 0), replacementRange: editor.selectedRange())
        XCTAssertTrue(editor.hasMarkedText())
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertTrue(box.sent.isEmpty)
        XCTAssertTrue(i.isOpen, "the line must not be lost")
        XCTAssertFalse(editor.hasMarkedText())
        XCTAssertEqual(editor.string, "하")
        w.contentView = nil
    }

    func testHeldEnterDoesNotCloseTheFieldItOpened() throws {
        let (i, box) = input()
        i.isKeyRepeating = { true }
        let (w, editor) = try editing(i)
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertTrue(i.isOpen)
        XCTAssertTrue(box.sent.isEmpty)
        w.contentView = nil
    }

    func testTabKeepsTheLineAndTogglesTheMegaphone() throws {
        let (i, _) = input()
        let (w, editor) = try editing(i)
        editor.insertText("안녕", replacementRange: editor.selectedRange())
        XCTAssertFalse(i.isLoud)
        editor.doCommand(by: #selector(NSResponder.insertTab(_:)))
        XCTAssertTrue(i.isLoud)
        XCTAssertEqual(i.field.placeholderAttributedString?.string, L(.ko).plazaLoudPlaceholder)
        editor.doCommand(by: #selector(NSResponder.insertBacktab(_:)))
        XCTAssertFalse(i.isLoud)
        XCTAssertTrue(i.isOpen)
        XCTAssertEqual(editor.string, "안녕")
        editor.doCommand(by: #selector(NSResponder.insertTab(_:)))
        i.close(); i.open()
        XCTAssertFalse(i.isLoud, "each new line starts as an ordinary line")
        w.contentView = nil
    }

    func testTheWordFieldCutsAtTwelveAndHasItsOwnPlaceholder() throws {
        let i = PlazaChatInput()
        i.purpose = .quizWord
        i.open()
        let (w, editor) = try editing(i)
        editor.insertText(String(repeating: "가", count: 15), replacementRange: editor.selectedRange())
        i.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        XCTAssertEqual(i.field.stringValue.count, 12)
        XCTAssertEqual(i.field.placeholderAttributedString?.string, L(.ko).plazaDrawWordPlaceholder)
        w.contentView = nil
    }

    func testTheWordFieldHasNoMegaphone() throws {
        let i = PlazaChatInput()
        i.purpose = .quizWord
        i.open()
        let (w, editor) = try editing(i)
        editor.doCommand(by: #selector(NSResponder.insertTab(_:)))
        XCTAssertFalse(i.isLoud)
        XCTAssertTrue(i.emojiButton.isHidden)
        w.contentView = nil
    }

    func testClosingPutsThePurposeBackToChat() throws {
        let i = PlazaChatInput()
        i.purpose = .quizWord
        i.open()
        i.close()
        XCTAssertEqual(i.purpose, .chat)
        i.open()
        let (w, editor) = try editing(i)
        editor.insertText(String(repeating: "가", count: TeamChat.maxCharacters), replacementRange: editor.selectedRange())
        i.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        XCTAssertEqual(i.field.stringValue.count, TeamChat.maxCharacters)
        XCTAssertEqual(i.field.placeholderAttributedString?.string, L(.ko).plazaChatPlaceholder)
        w.contentView = nil
    }

    func testEnterDuringCompositionInTheWordFieldOnlyCommits() throws {
        let box = Box()
        let i = PlazaChatInput()
        i.onSubmit = { box.sent.append($0); return true }
        i.purpose = .quizWord
        i.open()
        let (w, editor) = try editing(i)
        editor.setMarkedText("가", selectedRange: NSRange(location: 1, length: 0), replacementRange: editor.selectedRange())
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertTrue(box.sent.isEmpty)
        XCTAssertTrue(i.isOpen)
        w.contentView = nil
    }

    func testCuttingAnOverlongLineKeepsTheCaret() throws {
        let (i, _) = input()
        let (w, editor) = try editing(i)
        editor.insertText(String(repeating: "가", count: TeamChat.maxCharacters), replacementRange: editor.selectedRange())
        editor.setSelectedRange(NSRange(location: 10, length: 0))
        editor.insertText("나", replacementRange: editor.selectedRange())
        i.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        XCTAssertEqual(i.field.stringValue.count, TeamChat.maxCharacters)
        XCTAssertEqual(editor.selectedRange().location, 11)
        w.contentView = nil
    }

    func testEscapeClosesWithoutSending() throws {
        let (i, box) = input()
        let (w, editor) = try editing(i)
        editor.insertText("안녕", replacementRange: editor.selectedRange())
        editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        XCTAssertTrue(box.sent.isEmpty)
        XCTAssertFalse(i.isOpen)
        i.open()
        XCTAssertEqual(i.field.stringValue, "", "a cancelled line does not come back")
        w.contentView = nil
    }

    func testLeavingTheFieldClosesIt() throws {
        let (i, box) = input()
        let (w, _) = try editing(i)
        XCTAssertTrue(w.makeFirstResponder(nil))
        XCTAssertFalse(i.isOpen)
        XCTAssertEqual(box.closes, 1)
        w.contentView = nil
    }

    func testOverlongTextIsCutAfterComposingEnds() throws {
        let (i, _) = input()
        let (w, editor) = try editing(i)
        let long = String(repeating: "가", count: TeamChat.maxCharacters + 1)
        editor.setMarkedText(long, selectedRange: NSRange(location: long.count, length: 0),
                             replacementRange: editor.selectedRange())
        i.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        XCTAssertEqual(editor.string.count, long.count, "composing text is left alone")
        editor.unmarkText()
        i.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        XCTAssertEqual(i.field.stringValue.count, TeamChat.maxCharacters)
        w.contentView = nil
    }

    /// The emoji button unfolds the panel above the field (the bar grows upward) and folds it again; the line stays.
    /// The macOS emoji window is not used: on some Macs it never opens in the plaza, not even with ⌃⌘Space or 🌐.
    func testEmojiButtonUnfoldsThePanelAboveTheField() throws {
        let (i, _) = input()
        let (w, editor) = try editing(i)
        editor.insertText("안녕", replacementRange: editor.selectedRange())
        i.view.layoutSubtreeIfNeeded()
        let closedHeight = i.view.fittingSize.height
        i.emojiButton.performClick(nil)
        XCTAssertTrue(i.isEmojiPanelOpen)
        i.view.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(i.view.fittingSize.height, closedHeight + 3 * PlazaChatInput.emojiCell)
        XCTAssertGreaterThanOrEqual(i.emojiPanel.frame.minY, i.field.frame.maxY, "above the field")
        XCTAssertTrue(i.field.currentEditor() === editor, "the field is still being edited")
        i.emojiButton.performClick(nil)
        XCTAssertFalse(i.isEmojiPanelOpen)
        i.view.layoutSubtreeIfNeeded()
        XCTAssertEqual(i.view.fittingSize.height, closedHeight)
        XCTAssertEqual(i.field.stringValue, "안녕")
        XCTAssertTrue(i.emojiButton.refusesFirstResponder, "taking focus would end editing and close the field")
        w.contentView = nil
    }

    private func pick(_ i: PlazaChatInput, _ emoji: String) throws {
        try XCTUnwrap(i.emojiPanelButtons.first { $0.title == emoji }, emoji).performClick(nil)
    }

    func testPickingAnEmojiPutsItAtTheCaretAndKeepsTheInputOpen() throws {
        let (i, box) = input()
        let (w, editor) = try editing(i)
        editor.insertText("안녕", replacementRange: editor.selectedRange())
        editor.setSelectedRange(NSRange(location: 1, length: 0))
        i.emojiButton.performClick(nil)
        try pick(i, "🍜")
        XCTAssertEqual(i.field.stringValue, "안🍜녕")
        XCTAssertTrue(i.isOpen)
        XCTAssertTrue(i.isEmojiPanelOpen, "stays open for another pick")
        XCTAssertTrue(i.field.currentEditor() === editor)
        XCTAssertTrue(box.sent.isEmpty)
        XCTAssertTrue(i.emojiPanelButtons.allSatisfy(\.refusesFirstResponder))
        w.contentView = nil
    }

    /// A syllable being composed is finished first, so the emoji does not replace or break it.
    func testPickingWhileComposingKeepsTheSyllable() throws {
        let (i, _) = input()
        let (w, editor) = try editing(i)
        editor.setMarkedText("가", selectedRange: NSRange(location: 1, length: 0), replacementRange: editor.selectedRange())
        i.emojiButton.performClick(nil)
        try pick(i, "😀")
        XCTAssertFalse(editor.hasMarkedText())
        XCTAssertEqual(i.field.stringValue, "가😀")
        w.contentView = nil
    }

    func testPickingAtTheLimitKeepsTheLimit() throws {
        let (i, _) = input()
        let (w, editor) = try editing(i)
        editor.insertText(String(repeating: "가", count: TeamChat.maxCharacters), replacementRange: editor.selectedRange())
        i.emojiButton.performClick(nil)
        try pick(i, "🔥")
        XCTAssertEqual(i.field.stringValue.count, TeamChat.maxCharacters)
        w.contentView = nil
    }

    func testPanelIsFoldedWhenTheInputOpensAgain() throws {
        let (i, _) = input()
        let (w, _) = try editing(i)
        i.emojiButton.performClick(nil)
        i.close()
        XCTAssertFalse(i.isEmojiPanelOpen)
        i.open()
        XCTAssertFalse(i.isEmojiPanelOpen)
        w.contentView = nil
    }

    /// Every emoji is one character that a teammate receives exactly as picked.
    func testEveryPanelEmojiIsSentAsPicked() {
        XCTAssertEqual(Set(PlazaChatInput.emojis).count, PlazaChatInput.emojis.count)
        for emoji in PlazaChatInput.emojis {
            XCTAssertEqual(emoji.count, 1, emoji)
            XCTAssertEqual(TeamChat.prepared(emoji), emoji, emoji)
        }
    }

    /// The opened panel fits inside the bar at the plaza's input width.
    func testOpenPanelFitsTheBar() {
        let (i, _) = input()
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: PlazaChatLog.width, height: 300), styleMask: [.borderless],
                         backing: .buffered, defer: true)
        let host = NSView(frame: w.contentRect(forFrameRect: w.frame))
        w.contentView = host
        i.view.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(i.view)
        NSLayoutConstraint.activate([
            i.view.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            i.view.widthAnchor.constraint(equalToConstant: PlazaChatLog.width),
            i.view.bottomAnchor.constraint(equalTo: host.bottomAnchor),
        ])
        i.emojiButton.performClick(nil)
        host.layoutSubtreeIfNeeded()
        for b in i.emojiPanelButtons {
            let f = b.convert(b.bounds, to: i.view)
            XCTAssertTrue(i.view.bounds.contains(f), "\(b.title) at \(f) outside \(i.view.bounds)")
        }
        w.contentView = nil
    }

    func testEmojiButtonSitsAfterTheFieldInsideTheBar() {
        let (i, _) = input()
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: PlazaChatLog.width, height: 40), styleMask: [.borderless],
                         backing: .buffered, defer: true)
        w.contentView = i.view
        i.view.layoutSubtreeIfNeeded()
        let button = i.emojiButton.frame, field = i.field.frame
        XCTAssertGreaterThan(button.width, 0)
        XCTAssertLessThanOrEqual(field.maxX, button.minX)
        XCTAssertLessThanOrEqual(button.maxX, i.view.bounds.maxX)
        XCTAssertEqual(button.midY, field.midY, accuracy: 1, "on the field's line")
        w.contentView = nil
    }

    func testCommandAReachesTheEditor() throws {
        let (i, _) = input()
        let (w, editor) = try editing(i)
        editor.insertText("안녕", replacementRange: editor.selectedRange())
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                                   windowNumber: w.windowNumber, context: nil, characters: "a",
                                                   charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0))
        XCTAssertTrue(i.field.performKeyEquivalent(with: event))
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 0, length: 2))
        w.contentView = nil
    }

    func testCommandKeysWorkWithoutAMainMenu() {
        typealias F = PlazaChatTextField
        XCTAssertEqual(F.commandAction(keyCode: 9, modifiers: .command), #selector(NSText.paste(_:)))
        XCTAssertEqual(F.commandAction(keyCode: 8, modifiers: .command), #selector(NSText.copy(_:)))
        XCTAssertEqual(F.commandAction(keyCode: 7, modifiers: .command), #selector(NSText.cut(_:)))
        XCTAssertEqual(F.commandAction(keyCode: 0, modifiers: .command), #selector(NSText.selectAll(_:)))
        XCTAssertEqual(F.commandAction(keyCode: 13, modifiers: .command), #selector(NSWindow.performClose(_:)))
        XCTAssertNil(F.commandAction(keyCode: 9, modifiers: []))
        XCTAssertNil(F.commandAction(keyCode: 9, modifiers: [.command, .shift]))
        XCTAssertNil(F.commandAction(keyCode: 1, modifiers: .command))
    }
}

extension PlazaChatTests {
    /// The same send path as `submit` in PlazaChatTests+Controller, through the real AppKit field (Enter in an `NSTextView`).
    func submitThroughTheRealField(_ c: PlazaWindowController, _ text: String) -> Bool {
        let input = c.chatInputForTesting as! PlazaChatInput
        let editor = NSTextView()
        editor.string = text
        XCTAssertTrue(input.control(input.field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        return !input.isOpen
    }

    func testSendingThroughTheRealFieldReachesTheTeammate() async {
        let me = node("나"), other = node("민수")
        let suite = "plaza.chat.prefs.\(UUID())"
        let c = PlazaWindowController(preferences: PlazaPreferences(defaults: TestDefaults.make(suite: suite)),
                                      loader: PlazaCharacterLoader(fetcher: EmptyFetcher()),
                                      nickname: { "나" }, memberID: { me.settings.memberID },
                                      subject: { .init(speciesID: 25, isShiny: false) },
                                      myRosterEntry: { nil }, session: me.session, clock: { [unowned self] in now },
                                      shell: PlazaHeadlessShell(), chatInput: PlazaChatInput())
        c.prepareScene()
        hub.connect(me.transport, to: other.transport)
        await settle()
        c.scene!.handleKeyDown(keyCode: returnKey, characters: nil, isRepeat: false)
        XCTAssertTrue(submitThroughTheRealField(c, "  같이 점심?\n"))
        await settle()
        XCTAssertEqual(other.received.lines.map(\.text), ["같이 점심?"])
    }

    func submitLoud(_ c: PlazaWindowController, _ text: String) -> Bool {
        let input = c.chatInputForTesting as! PlazaChatInput   // the Mac's AppKit field
        let editor = NSTextView()
        editor.string = text
        if !input.isLoud { _ = input.control(input.field, textView: editor, doCommandBy: #selector(NSResponder.insertTab(_:))) }
        XCTAssertTrue(input.isLoud)
        XCTAssertTrue(input.control(input.field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        return !input.isOpen
    }

    func testMegaphoneLineIsSentLoudAndLoggedAndLimitedToOnePerMinute() async {
        let (c, scene, _, other) = await connected(chatInput: PlazaChatInput())
        scene.handleKeyDown(keyCode: returnKey, characters: nil, isRepeat: false)
        XCTAssertTrue(submitLoud(c, "점심 먹어요"))
        await settle()
        XCTAssertEqual(other.received.loud, ["점심 먹어요"])
        XCTAssertEqual(c.chatLogLines.last?.isLoud, true)
        XCTAssertEqual(c.banner, L(.ko).teamMegaphoneNotice(nickname: "나", text: "점심 먹어요"))
        now = now.addingTimeInterval(PlazaWindowController.loudInterval - 1)
        scene.handleKeyDown(keyCode: returnKey, characters: nil, isRepeat: false)
        XCTAssertFalse(submitLoud(c, "또"), "the field keeps the line")
        XCTAssertEqual(c.banner, L(.ko).plazaLoudTooSoon)
        let input = c.chatInputForTesting as! PlazaChatInput   // the Mac's AppKit field
        _ = input.control(input.field, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertTab(_:)))
        XCTAssertFalse(input.isLoud)
        XCTAssertTrue(submitThroughTheRealField(c, "보통 말은 돼요"), "an ordinary line is not limited")
        await settle()
        XCTAssertEqual(other.received.loud, ["점심 먹어요"])
        XCTAssertEqual(other.received.lines.map(\.text), ["점심 먹어요", "보통 말은 돼요"])
    }

    func testChatLogTogglesFromTheController() async throws {
        let (c, _, _, other) = await connected()
        c.showChat(memberID: other.settings.memberID, text: "안녕")
        XCTAssertFalse(c.isChatLogExpanded)
        c.toggleChatLog()
        XCTAssertTrue(c.isChatLogExpanded)
        c.toggleChatLog()
        XCTAssertFalse(c.isChatLogExpanded)
    }

    func testPhotoCarriesTheLine() throws {
        let c = controller(node("나"))
        c.prepareScene()
        let scene = c.scene!
        let ctx = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let frame = PlazaFrame(image: PlazaImage(cgImage: ctx.makeImage()!), delay: 0.1)
        scene.setCharacter(PlazaCharacterFrames(front: [frame], back: [frame]))
        scene.showChat(memberID: nil, text: "안녕")
        scene.update(0)
        let actor = try XCTUnwrap(scene.photoInput()?.actors.first)
        XCTAssertEqual(try XCTUnwrap(actor.bubble).width, PlazaChatBubble.image(text: "안녕", scale: 2)?.width)
    }
}
