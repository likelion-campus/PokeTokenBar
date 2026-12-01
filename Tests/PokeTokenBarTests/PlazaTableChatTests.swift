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
            XCTAssertTrue(CGRect(origin: .zero, size: viewport).contains(frame), "\(viewport) n=\(n)")
            XCTAssertFalse(frame.intersects(seat.box), "\(viewport) n=\(n): it keeps off its own seat")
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
            XCTAssertTrue(fit.frame.insetBy(dx: -(PlazaTableBubbles.gap + 1), dy: -(PlazaTableBubbles.gap + 1)).intersects(seat.box), "\(viewport) n=\(n)")
            for shape in avoid { XCTAssertTrue(PlazaTableGeometry.apart(PlazaTableGeometry.corners(of: fit.frame), shape, gap: 0)) }
        }
        XCTAssertGreaterThan(narrowed, 0, "some seat needs the fallback")
    }

    func testAPlacedBubbleAlwaysTouchesItsSeat() async throws {
        for text in [Self.wide, "안녕"] {
            eachSeat(text) { viewport, n, seat, _, placed in
                guard let frame = placed?.frame else { return }
                XCTAssertTrue(frame.insetBy(dx: -(PlazaTableBubbles.gap + 1), dy: -(PlazaTableBubbles.gap + 1)).intersects(seat.box),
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
}
