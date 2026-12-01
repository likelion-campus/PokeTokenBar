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

    /// How many seats had no room, by viewport and seat count (the product owner asks how often a bubble has none).
    func testBubblesKeepOffTheBerryCardsScoresAndPlate() async throws {
        let text = String(repeating: "가나다라마바사", count: 8)
        let image = try XCTUnwrap(PlazaChatBubble.image(text: text, scale: 2, maxLines: PlazaTableBubbles.maxLines))
        let size = CGSize(width: CGFloat(image.width) / 2, height: CGFloat(image.height) / 2)
        var report: [String] = []
        for viewport in [CGSize(width: 600, height: 372), CGSize(width: 960, height: 640)] {
            let window = CGRect(origin: .zero, size: viewport)
            for n in 2...8 {
                let layout = PlazaBerryTableLayout.make(viewport: viewport, seats: n, scale: 2)
                let avoid = layout.bubbleAvoid(scoreRow: 20)
                let centre = CGPoint(x: layout.felt.midX, y: layout.felt.midY)
                var none = 0
                for seat in layout.seats {
                    guard let frame = PlazaTableBubbles.place(size, seat: seat.box, centre: centre, avoid: avoid, within: window) else { none += 1; continue }
                    XCTAssertTrue(window.contains(frame), "\(viewport) n=\(n)")
                    XCTAssertFalse(frame.intersects(seat.box), "\(viewport) n=\(n): it keeps off its own seat")
                    for shape in avoid {
                        XCTAssertTrue(PlazaTableGeometry.apart(PlazaTableGeometry.corners(of: frame), shape, gap: 0), "\(viewport) n=\(n)")
                    }
                }
                report.append("\(Int(viewport.width))x\(Int(viewport.height)) n=\(n): \(none) of \(n) without room (bubble \(size))")
                if viewport == CGSize(width: 960, height: 640) { XCTAssertEqual(none, 0, report.last!) }
            }
        }
        print(report.joined(separator: "\n"))
    }
}
