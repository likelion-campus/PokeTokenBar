import XCTest
import Observation
@testable import PokeTokenBar

/// The chat bubbles at a table: how long they live, the two-line limit, and where they fit.
@MainActor
final class PlazaTableChatTests: XCTestCase {
    private final class Flag: @unchecked Sendable { var value = false }

    func testABubbleLivesSixSecondsAndExpiresOnlyWhenAsked() async {
        let chat = PlazaTableChatModel()
        chat.show("안녕", by: "a", at: 10)
        XCTAssertEqual(chat.bubbles["a"]?.until, 16)
        let flag = Flag()
        withObservationTracking { _ = chat.bubbles } onChange: { flag.value = true }
        chat.expire(at: 15.9)
        XCTAssertEqual(chat.bubbles["a"]?.text, "안녕")
        XCTAssertFalse(flag.value, "expire writes nothing while no bubble ran out")
        chat.expire(at: 16)
        XCTAssertNil(chat.bubbles["a"])
        XCTAssertTrue(flag.value)
        chat.show("하나", by: "a", at: 20)
        chat.show("둘", by: "a", at: 21)
        XCTAssertEqual(chat.bubbles["a"], PlazaTableChatModel.Bubble(text: "둘", until: 27), "a new line replaces the old one")
    }

    func testABubbleIsTwoLinesThenAnEllipsis() async throws {
        let long = String(repeating: "가나다라마바사", count: 8) + "아자"   // 58 characters
        XCTAssertEqual(PlazaTableBubbles.maxLines, 2)
        XCTAssertLessThan(PlazaChatBubble.drawnLength(of: long, maxLines: 2), long.utf16.count)
        let shown = PlazaChatBubble.shown(long, maxLines: 2)
        XCTAssertTrue(shown.hasSuffix("…"))
        XCTAssertGreaterThanOrEqual(PlazaChatBubble.drawnLength(of: shown, maxLines: 2), shown.utf16.count, "the cut line fits whole")
        XCTAssertEqual(PlazaChatBubble.shown("안녕하세요", maxLines: 2), "안녕하세요")
        XCTAssertEqual(PlazaChatBubble.shown(long), long, "the plaza's bubble keeps its eight lines")
        let two = PlazaChatBubble.image(text: long, scale: 2, maxLines: 2), eight = PlazaChatBubble.image(text: long, scale: 2)
        XCTAssertLessThan(try XCTUnwrap(two).height, try XCTUnwrap(eight).height)
    }

    private static let viewports = [CGSize(width: 600, height: 372), CGSize(width: 960, height: 640)]

    /// A bubble picture's size in points for `text` at a text width, with or without the tail.
    private func size(_ text: String, width: CGFloat = 216, tail: Bool) -> CGSize? {
        PlazaChatBubble.image(text: text, scale: 2, maxLines: PlazaTableBubbles.maxLines, maxTextWidth: width, tail: tail)
            .map { CGSize(width: CGFloat($0.width) / 2, height: CGFloat($0.height) / 2) }
    }

    private static let wide = String(repeating: "가나다라마바사", count: 8)

    typealias Fit = (width: CGFloat, frame: CGRect, tail: Bool)

    /// Runs `body` for every seat of every berry table, with its placement through the width fallback (nil: no room); returns, per table,
    /// how many seats had none and how many used each width.
    @discardableResult
    private func eachSeat(_ text: String, _ body: (_ viewport: CGSize, _ n: Int, _ seat: PlazaBerryTableLayout.Seat, _ avoid: [[CGPoint]], _ fit: Fit?) -> Void) -> [String] {
        var report: [String] = []
        for viewport in Self.viewports {
            let window = CGRect(origin: .zero, size: viewport)
            for n in 2...8 {
                let layout = PlazaBerryTableLayout.make(viewport: viewport, seats: n, scale: 2)
                let avoid = layout.bubbleAvoid(scoreRow: PlazaBerryTablePanel.scoreRowHeight(seatWidth: layout.seats[0].box.width, text: PlatformPlaza.graphics.text))
                let centre = CGPoint(x: layout.felt.midX, y: layout.felt.midY)
                var none = 0
                var used: [CGFloat: Int] = [:]
                for seat in layout.seats {
                    let fit = PlazaTableBubbles.fit(seat: seat.box, centre: centre, avoid: avoid, within: window) { size(text, width: $0, tail: $1) }
                    if let fit { used[fit.width, default: 0] += 1 } else { none += 1 }
                    body(viewport, n, seat, avoid, fit)
                }
                report.append("\(Int(viewport.width))x\(Int(viewport.height)) n=\(n): none \(none)/\(n), widths " + PlazaTableBubbles.widths.map { "\(Int($0)): \(used[$0] ?? 0)" }.joined(separator: ", "))
            }
        }
        return report
    }

    func testBubblesKeepOffTheBerryCardsScoresAndPlate() async throws {
        let report = eachSeat(Self.wide) { viewport, n, seat, avoid, fit in
            guard let frame = fit?.frame else { return }
            XCTAssertTrue(PlazaTestGeometry.inside(frame, CGRect(origin: .zero, size: viewport)), "\(viewport) n=\(n)")
            XCTAssertFalse(PlazaTestGeometry.overlaps(frame, seat.box), "\(viewport) n=\(n): it keeps off its own seat")
            for shape in avoid {
                XCTAssertTrue(PlazaTableGeometry.apart(PlazaTableGeometry.corners(of: frame), shape, gap: 0), "\(viewport) n=\(n)")
            }
        }
        let short = eachSeat("안녕") { _, _, _, _, _ in }
        print("widest text, seats without room and widths used:\n" + report.joined(separator: "\n"))
        print("short text:\n" + short.joined(separator: "\n"))
        for line in report where line.hasPrefix("960x640") { XCTAssertTrue(line.contains(": none 0/"), line) }
        for line in short { XCTAssertTrue(line.contains(": none 0/"), line) }
    }

    func testALongLineFallsBackToANarrowerBubble() async throws {
        var narrowed = 0
        eachSeat(Self.wide) { viewport, n, seat, avoid, fit in
            guard let fit, fit.width < PlazaTableBubbles.widths[0] else { return }
            narrowed += 1
            XCTAssertEqual(fit.frame.width, size(Self.wide, width: fit.width, tail: fit.tail)?.width, "the drawn picture is the narrower one")
            XCTAssertLessThan(fit.frame.width, size(Self.wide, width: 216, tail: false)?.width ?? 0)
            XCTAssertTrue(PlazaChatBubble.shown(Self.wide, maxLines: 2, maxTextWidth: fit.width).hasSuffix("…"))
            XCTAssertTrue(PlazaTestGeometry.overlaps(fit.frame.insetBy(dx: -(PlazaTableBubbles.gap + 1), dy: -(PlazaTableBubbles.gap + 1)), seat.box), "\(viewport) n=\(n)")
            for shape in avoid { XCTAssertTrue(PlazaTableGeometry.apart(PlazaTableGeometry.corners(of: fit.frame), shape, gap: 0)) }
        }
        XCTAssertGreaterThan(narrowed, 0, "some seat needs the fallback")
    }

    func testAPlacedBubbleAlwaysTouchesItsSeat() async throws {
        for text in [Self.wide, "안녕"] {
            eachSeat(text) { viewport, n, seat, _, placed in
                guard let frame = placed?.frame else { return }
                XCTAssertTrue(PlazaTestGeometry.overlaps(frame.insetBy(dx: -(PlazaTableBubbles.gap + 1), dy: -(PlazaTableBubbles.gap + 1)), seat.box),
                              "\(viewport) n=\(n) \(text.count) characters: \(frame) is away from \(seat.box)")
            }
        }
    }

    func testOnlyABubbleAboveItsSpriteHasATail() async throws {
        let tailed = try XCTUnwrap(size("안녕", tail: true)), flat = try XCTUnwrap(size("안녕", tail: false))
        let window = CGRect(x: 0, y: 0, width: 600, height: 372)
        let roomy = CGRect(x: 250, y: 250, width: 100, height: 100)
        let above = try XCTUnwrap(PlazaTableBubbles.place(tailed, tailless: flat, seat: roomy, centre: CGPoint(x: 300, y: 186), avoid: [], within: window))
        XCTAssertTrue(above.tail)
        XCTAssertLessThanOrEqual(above.frame.maxY, roomy.minY)
        XCTAssertTrue((roomy.minX...roomy.maxX).contains(above.frame.midX))
        XCTAssertEqual(above.frame.size, tailed)
        // A seat on the top edge: nothing above it, so beside it, with no tail.
        let top = CGRect(x: 250, y: 0, width: 100, height: 100)
        let beside = try XCTUnwrap(PlazaTableBubbles.place(tailed, tailless: flat, seat: top, centre: CGPoint(x: 300, y: 186), avoid: [], within: window))
        XCTAssertFalse(beside.tail)
        XCTAssertFalse(beside.frame.maxY <= top.minY)
        XCTAssertEqual(beside.frame.size, flat)
        // Slid off to the side so its middle is no longer over the seat: no tail either.
        let corner = CGRect(x: 0, y: 250, width: 40, height: 100)
        let wideBubble = CGSize(width: 224, height: 61), wideFlat = CGSize(width: 224, height: 57)
        if let slid = PlazaTableBubbles.place(wideBubble, tailless: wideFlat, seat: corner, centre: CGPoint(x: 300, y: 186), avoid: [], within: window) {
            XCTAssertEqual(slid.tail, (corner.minX...corner.maxX).contains(slid.frame.midX))
        }
    }

    func testABubbleWithoutATailIsTheBodyOnly() async throws {
        let with = try XCTUnwrap(PlazaChatBubble.image(text: "안녕", scale: 2)), without = try XCTUnwrap(PlazaChatBubble.image(text: "안녕", scale: 2, tail: false))
        let rows = Int(PlazaChatBubble.tailHeight * 2)
        XCTAssertEqual(with.height - without.height, rows)
        XCTAssertEqual(with.width, without.width)
        let tailRows = with.pixels.cropped(to: PlazaPixelRect(x: 0, y: with.height - rows, width: with.width, height: rows))
        XCTAssertTrue(stride(from: 3, to: tailRows.bytes.count, by: 4).contains { tailRows.bytes[$0] > 0 }, "the tailed picture has tail pixels")
        // The tail's top overlaps the body's bottom border (it opens the border), so the rows above that must match exactly.
        let shared = with.height - rows - rows
        let top = PlazaPixelRect(x: 0, y: 0, width: with.width, height: shared)
        XCTAssertEqual(without.pixels.cropped(to: top).bytes, with.pixels.cropped(to: top).bytes, "without the tail it is the tailed picture's body")
        XCTAssertEqual(without.pixels[without.width / 2, without.height - 1].a, 255, "the body's bottom border is whole, with no tail opening")
    }

    // MARK: the picked chat corner: bubbles and a badge, the log while typing

    private typealias Table = PlazaBerryTablePanelTests

    /// The panels the plaza's HUD holds, in its order (`PlazaWindowController.hud`), as ids.
    private var allPanels: [PlazaPanelID] { PlazaPanelID.stackOrder + [.board, .drawBoard].filter { !PlazaPanelID.stackOrder.contains($0) } }

    func testClosedShowsNoLogAndTheBadgeKeepsClearOfCardsAndScores() async throws {
        let suppressed = PlazaTableChat.suppressed(allPanels, table: .berryTable, fieldOpen: false)
        XCTAssertTrue(suppressed.contains(.chatLog), "no chat log while the field is closed")
        XCTAssertFalse(suppressed.contains(.berryTable))
        XCTAssertEqual(suppressed, Set(allPanels).subtracting([.berryTable]), "every panel but the table")
        let engines: [(String, any PlazaTextEngine)] = [("real", PlatformPlaza.graphics.text), ("1.5x", Table.EnlargedGraphics(factor: 1.5).text)]
        for viewport in Self.viewports {
            let badge = PlazaTableChat.badge(viewport: viewport)
            XCTAssertEqual(badge, CGRect(x: 16, y: viewport.height - 16 - 22, width: 46, height: 22))
            for scale: CGFloat in [1, 2] {
                for n in 2...8 {
                    let layout = PlazaBerryTableLayout.make(viewport: viewport, seats: n, scale: scale)
                    let rect = PlazaTableGeometry.corners(of: badge)
                    for (name, text) in engines {
                        let tag = "\(Int(viewport.width))x\(Int(viewport.height)) @\(scale) n=\(n) \(name)"
                        for i in layout.seats.indices {
                            XCTAssertTrue(PlazaTableGeometry.apart(rect, layout.pileCorners(i), gap: 0), "\(tag): the badge touches pile \(i)")
                            XCTAssertTrue(PlazaTableGeometry.apart(rect, layout.deckCorners(i), gap: 0), "\(tag): the badge touches deck \(i)")
                            let box = layout.seats[i].box
                            let row = PlazaBerryTablePanel.scoreRowHeight(seatWidth: box.width, text: text)
                            XCTAssertTrue(PlazaTableGeometry.apart(rect, PlazaTableGeometry.corners(of: CGRect(x: box.minX, y: box.maxY - row, width: box.width, height: row)), gap: 0),
                                          "\(tag): the badge touches seat \(i)'s score row")
                        }
                        XCTAssertTrue(PlazaTableGeometry.apart(rect, PlazaTableGeometry.corners(of: layout.center), gap: 0), "\(tag): the badge touches the plate")
                    }
                }
            }
        }
    }

    func testTheBadgeCountsLinesWithoutABubbleAndResetsWhenTheFieldOpens() async throws {
        let r = Table.Rig(viewport: CGSize(width: 960, height: 640), board: Table.board(seats: 5))
        await Table.settle()
        XCTAssertNil(r.panel.placedBadge, "no badge at 0")
        // A seated line that got a bubble adds none; the caller counts a line only when it had no bubble.
        r.chat.show("안녕", by: "m1", at: 10)
        await Table.settle()
        XCTAssertEqual(r.chat.missed, 0)
        XCTAssertNil(r.panel.placedBadge)
        // A spectator's line and a seated line with no room each add one.
        var renders = r.renders
        r.chat.miss()
        await Table.settle()
        XCTAssertEqual(r.chat.missed, 1)
        XCTAssertEqual(r.renders, renders + 1, "a new count renders the table once")
        r.chat.miss()
        await Table.settle()
        XCTAssertEqual(r.chat.missed, 2)
        XCTAssertEqual(r.panel.placedBadge, PlazaTableChat.badge(viewport: CGSize(width: 960, height: 640)))
        XCTAssertFalse(r.panel.isAnimating, "the badge runs no clock")
        // The same state again renders nothing.
        renders = r.renders
        r.chat.fieldOpen = false
        await Table.settle()
        XCTAssertEqual(r.renders, renders, "a repeated same state renders nothing")
        // Opening the field resets it, hides the badge, and a line while it is open adds nothing.
        r.chat.fieldOpen = true
        await Table.settle()
        XCTAssertEqual(r.chat.missed, 0)
        XCTAssertNil(r.panel.placedBadge)
        r.chat.miss()
        XCTAssertEqual(r.chat.missed, 0, "a line while the field is open is in the log")
        r.chat.fieldOpen = false
        await Table.settle()
        XCTAssertEqual(r.chat.missed, 0, "closing it starts from 0")
        // Hidden plaza: nothing renders, and the count is shown when it comes back.
        r.hud.isRendering = false
        renders = r.renders
        r.chat.miss()
        await Table.settle()
        XCTAssertEqual(r.renders, renders, "nothing renders while the plaza is hidden")
        r.hud.isRendering = true
        await Table.settle()
        XCTAssertEqual(r.renders, renders + 1)
        XCTAssertNotNil(r.panel.placedBadge)
    }

    func testABadgeClickAsksToOpenTheChat() async throws {
        let viewport = CGSize(width: 600, height: 372)
        let r = Table.Rig(viewport: viewport, board: Table.board(seats: 8))
        await Table.settle()
        let badge = PlazaTableChat.badge(viewport: viewport)
        XCTAssertNotEqual(r.panel.hit(CGPoint(x: badge.midX, y: badge.midY))?.action, "chat", "no badge, no chat hit")
        r.chat.miss()
        await Table.settle()
        XCTAssertEqual(r.panel.hit(CGPoint(x: badge.midX, y: badge.midY)), PlazaPanelHit(action: "chat", index: nil))
        XCTAssertEqual(r.hud.hit(at: CGPoint(x: badge.midX, y: badge.midY))?.hit.action, "chat")
        var others: Set<String> = []
        for p in [CGPoint(x: 300, y: 186), CGPoint(x: 300, y: 30), CGPoint(x: badge.maxX + 4, y: badge.midY), CGPoint(x: badge.midX, y: badge.minY - 4)] {
            others.insert(r.panel.hit(p)?.action ?? "none")
        }
        XCTAssertFalse(others.contains("chat"), "nothing else on the table asks for the chat: \(others)")
        XCTAssertTrue(r.host.drawings[.berryTable]?.accessibility.contains { $0.action?.action == "chat" } ?? false, "VoiceOver finds the badge")
    }

    func testOpenShowsTheThreeLineLogOverTheTableAndBubblesLeaveTheCorner() async throws {
        let viewport = CGSize(width: 600, height: 372)
        let text = PlatformPlaza.graphics.text
        let model = PlazaBerryModel(), chat = PlazaTableChatModel()
        let panel = PlazaBerryTablePanel(model: model, chat: chat, icons: PlazaStubIconSource(), reduceMotion: { true })
        let log = PlazaChatLog()
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        for i in 0..<6 { log.append(time: now, name: "나", text: i == 4 ? "아주 긴 한마디가 이 줄을 두 줄로 넘기고도 남아서 줄이 더 길어집니다 정말로요" : "줄 \(i)", color: PlazaNameColor.palette[0]) }
        log.isReduced = true
        let logPanel = PlazaChatLogPanel(log: log)
        logPanel.scrollIndicator.isDisabled = true
        // The controller's order: the table, then the log above it.
        let hud = PlazaHUD(panels: [panel, logPanel])
        let host = RecordingPanelHost()
        hud.setViewport(viewport, scale: 2)
        hud.host = host
        let barHeight: CGFloat = 31   // an independent value: the field's real height is the window's, not derived from the font
        logPanel.inputHeight = barHeight   // the log sits above the field
        chat.barHeight = barHeight
        chat.fieldOpen = true
        chat.logHeight = logPanel.size(in: viewport, scale: 2, text: text).height
        hud.suppressed = PlazaTableChat.suppressed(hud.panels.map(\.id), table: .berryTable, fieldOpen: true)
        for i in [0, 1, 2, 4, 6] { chat.show(String(repeating: "가나다라마바사", count: i == 1 ? 8 : 1), by: "m\(i)", at: 0) }
        model.board = Table.board(seats: 8)
        await Table.settle()
        XCTAssertFalse(hud.suppressed.contains(.chatLog), "the log shows while the field is open")
        XCTAssertEqual(log.visible.count, PlazaChatLog.reducedCount, "three lines")
        XCTAssertTrue(hud.isShown(.chatLog))
        let order = hud.panels.map(\.id), stack = PlazaPanelID.stackOrder
        XCTAssertLessThan(try XCTUnwrap(order.firstIndex(of: .berryTable)), try XCTUnwrap(order.firstIndex(of: .chatLog)), "the log's layer comes after the table's")
        XCTAssertLessThan(try XCTUnwrap(stack.firstIndex(of: .berryTable)), try XCTUnwrap(stack.firstIndex(of: .chatLog)))
        let frames = hud.layout(viewport: viewport, scale: 2)
        let logFrame = try XCTUnwrap(frames[.chatLog])
        // A click on the log's toggle reaches the log, a click elsewhere the table.
        let toggle = try XCTUnwrap(logPanel.layout(scale: 2, text: text).buttonFrame)
        let onToggle = CGPoint(x: logFrame.minX + toggle.midX, y: logFrame.minY + toggle.midY)
        XCTAssertEqual(hud.hit(at: onToggle)?.id, .chatLog)
        XCTAssertEqual(hud.hit(at: onToggle)?.hit.action, "toggle")
        XCTAssertEqual(hud.hit(at: CGPoint(x: 300, y: 100))?.id, .berryTable)
        XCTAssertTrue(hud.handleMouse(PlazaMouseEvent(kind: .down, location: onToggle), in: .chatLog))
        _ = hud.handleMouse(PlazaMouseEvent(kind: .up, location: onToggle), in: .chatLog)
        // Every placed bubble keeps clear of the log and the field.
        let corner = try XCTUnwrap(PlazaTableChat.corner(viewport: viewport, barHeight: barHeight, fieldOpen: true, logHeight: chat.logHeight))
        XCTAssertTrue(PlazaTestGeometry.inside(logFrame, corner), "the corner holds the log")
        XCTAssertFalse(panel.placedBubbles.isEmpty)
        for (k, a) in panel.placedBubbles.enumerated() {
            for b in panel.placedBubbles[(k + 1)...] { XCTAssertFalse(PlazaTestGeometry.overlaps(a.frame, b.frame), "bubbles \(a.seat) and \(b.seat) overlap") }
        }
        for b in panel.placedBubbles {
            XCTAssertTrue(PlazaTableGeometry.apart(PlazaTableGeometry.corners(of: b.frame), PlazaTableGeometry.corners(of: corner), gap: 0), "bubble \(b.seat) \(b.frame) is in the corner \(corner)")
        }
        XCTAssertNil(PlazaTableChat.corner(viewport: viewport, barHeight: barHeight, fieldOpen: false, logHeight: chat.logHeight), "closed: no corner")
    }

    /// The panel reports the seats whose bubble the last render could not place; it writes no observed state while drawing.
    func testThePanelReportsTheSeatsWhoseBubbleHadNoRoom() async throws {
        let viewport = CGSize(width: 200, height: 120)   // too small for any bubble
        let model = PlazaBerryModel(), chat = PlazaTableChatModel()
        let panel = PlazaBerryTablePanel(model: model, chat: chat, icons: PlazaStubIconSource(), reduceMotion: { true })
        let hud = PlazaHUD(panels: [panel])
        let host = RecordingPanelHost()
        hud.setViewport(viewport, scale: 2)
        hud.host = host
        model.board = Table.board(seats: 8)
        await Table.settle()
        XCTAssertTrue(panel.unplaced.isEmpty)
        chat.show("안녕하세요", by: "m0", at: 10)
        await Table.settle()
        XCTAssertTrue(panel.placedBubbles.isEmpty, "test precondition: no bubble has room")
        XCTAssertEqual(panel.unplaced, ["m0": 16])
        XCTAssertEqual(chat.missed, 0, "the panel counts nothing: the controller does, outside the render")
        hud.setViewport(CGSize(width: 960, height: 640), scale: 2)
        await Table.settle()
        XCTAssertEqual(panel.placedBubbles.map(\.seat), [0])
        XCTAssertTrue(panel.unplaced.isEmpty, "a bubble that found room is not unplaced")
        withExtendedLifetime(host) {}
    }

    /// Bubbles are placed newest line first, so an old bubble never pushes out a newer line.
    /// Beats and other renders with the same inputs reuse the last placement; a changed bubble, field or window places again.
    func testRendersWithUnchangedInputsPlaceTheBubblesOnce() async throws {
        let model = PlazaBerryModel(), chat = PlazaTableChatModel()
        let panel = PlazaBerryTablePanel(model: model, chat: chat, icons: PlazaStubIconSource(), reduceMotion: { true })
        let g = PlatformPlaza.graphics, viewport = CGSize(width: 960, height: 640)
        model.board = Table.board(seats: 8)
        for seat in [0, 2, 5] { chat.show("안녕하세요 \(seat)", by: "m\(seat)", at: 10) }
        for _ in 0..<20 { _ = panel.render(scale: 2, viewport: viewport, graphics: g) }
        XCTAssertEqual(panel.placementRuns, 1, "twenty renders, one placement")
        XCTAssertEqual(panel.placedBubbles.count, 3, "the reused placement still draws every bubble")
        chat.show("새로운 말", by: "m2", at: 12)
        _ = panel.render(scale: 2, viewport: viewport, graphics: g)
        XCTAssertEqual(panel.placementRuns, 2, "a new line places again")
        chat.barHeight = 40
        chat.logHeight = 90
        chat.fieldOpen = true
        _ = panel.render(scale: 2, viewport: viewport, graphics: g)
        XCTAssertEqual(panel.placementRuns, 3, "the corner changed")
        _ = panel.render(scale: 2, viewport: CGSize(width: 600, height: 372), graphics: g)
        XCTAssertEqual(panel.placementRuns, 4, "the window changed")
        _ = panel.render(scale: 2, viewport: CGSize(width: 600, height: 372), graphics: g)
        XCTAssertEqual(panel.placementRuns, 4)
    }

    func testTheNewestLineWinsTheRoom() async throws {
        let viewport = CGSize(width: 600, height: 372)
        var shown: [[Int]] = []
        for newestFirst in [false, true] {
            let model = PlazaBerryModel(), chat = PlazaTableChatModel()
            let panel = PlazaBerryTablePanel(model: model, chat: chat, icons: PlazaStubIconSource(), reduceMotion: { true })
            let hud = PlazaHUD(panels: [panel])
            let host = RecordingPanelHost()
            hud.setViewport(viewport, scale: 2)
            hud.host = host
            model.board = Table.board(seats: 8)
            let long = String(repeating: "가나다라마바사", count: 12)
            for seat in 0..<8 { chat.show(long, by: "m\(seat)", at: Double(newestFirst ? 8 - seat : seat)) }
            await Table.settle()
            shown.append(panel.placedBubbles.map(\.seat).sorted())
            withExtendedLifetime(host) {}
            XCTAssertFalse(panel.unplaced.isEmpty, "test precondition: not every bubble fits (\(panel.placedBubbles.map(\.seat)))")
        }
        XCTAssertNotEqual(shown[0], shown[1], "which bubbles get the room follows the age of the lines, not the seat order: \(shown)")
        XCTAssertTrue(shown[1].contains(0) && shown[0].contains(7), "the newest line is shown: \(shown)")
    }

    func testTheTableSuppressesEverythingButItselfAndTheLog() async throws {
        let all = allPanels
        XCTAssertEqual(PlazaTableChat.suppressed(all, table: .berryTable, fieldOpen: false), Set(all).subtracting([.berryTable]))
        XCTAssertEqual(PlazaTableChat.suppressed(all, table: .berryTable, fieldOpen: true), Set(all).subtracting([.berryTable, .chatLog]))
        let viewport = CGSize(width: 600, height: 372)
        for scale: CGFloat in [1, 2] {
            let bar = PlazaTableChat.inputBar(viewport: viewport, barHeight: 31)
            XCTAssertEqual(bar, CGRect(x: 16, y: 372 - 16 - 31, width: 360, height: 31))
            XCTAssertEqual(PlazaTableChat.inputBar(viewport: CGSize(width: 300, height: 200), barHeight: 31).width, 268, "narrower than the log: the window minus 32 (\(scale))")
        }
    }
}
