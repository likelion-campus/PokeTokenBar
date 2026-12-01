import Foundation
import Observation

/// What a table shows of the chat: the bubbles by member id, and whether my field is open (layouts keep the corner clear for it).
/// Bubbles change only through `show`, `expire` and `clear`; nothing here has a timer, the game step calls `expire`.
@MainActor @Observable final class PlazaTableChatModel {
    struct Bubble: Equatable {
        var text: String
        /// On the uptime clock.
        var until: TimeInterval
    }

    private(set) var bubbles: [String: Bubble] = [:]
    var fieldOpen = false

    /// A member's new line replaces their old bubble and lives as long as a bubble in the plaza.
    func show(_ text: String, by id: String, at uptime: TimeInterval) {
        bubbles[id] = Bubble(text: text, until: uptime + PlazaActor.chatDuration)
    }

    /// Drops the bubbles that ran out; `bubbles` is not written when none did.
    func expire(at uptime: TimeInterval) {
        let alive = bubbles.filter { $0.value.until > uptime }
        if alive.count != bubbles.count { bubbles = alive }
    }

    func clear() {
        if !bubbles.isEmpty { bubbles = [:] }
    }
}

enum PlazaTableBubbles {
    /// A table bubble shows two lines and ends a longer line with "…" (the whole line is in the chat log).
    static let maxLines = 2
    /// The least gap a bubble keeps from what it must not cover, in points.
    static let gap: CGFloat = 2

    /// Above the sprite first (as in the plaza), then toward the table's centre, then left, then right of it: the first frame inside `within`,
    /// apart from every shape in `avoid` and still touching its own seat (grown by `gap + 1` it meets the seat), so a bubble never reads as
    /// someone else's line; nil: no room (the line is in the chat log only). Each side tries the bubble level with the sprite first, then
    /// slid along that side in `slide` steps, nearest first, for as long as it keeps touching.
    ///
    /// `size` is the picture with its tail and `tailless` the one without (`size` when nil). Only a frame above the seat whose horizontal centre
    /// lies over the seat has the tail (it points at the sprite) and is `size` big; every other frame is `tailless` big.
    static func place(_ size: CGSize, tailless: CGSize? = nil, seat: CGRect, centre: CGPoint, avoid: [[CGPoint]], within: CGRect) -> (frame: CGRect, tail: Bool)? {
        let flat = tailless ?? size
        func fits(_ frame: CGRect) -> Bool {
            within.contains(frame) && !frame.intersects(seat) && frame.insetBy(dx: -(gap + 1), dy: -(gap + 1)).intersects(seat)
                && avoid.allSatisfy { PlazaTableGeometry.apart(PlazaTableGeometry.corners(of: frame), $0, gap: gap) }
        }
        let reach = max(size.width, size.height)
        func slid(_ origin: (CGFloat) -> CGPoint, _ frameSize: (CGFloat) -> CGSize) -> CGRect? {
            var offset: CGFloat = 0
            while offset <= reach {
                for sign: CGFloat in offset == 0 ? [1] : [1, -1] {
                    let o = origin(offset * sign)
                    let frame = CGRect(origin: o, size: frameSize(offset * sign))
                    if fits(frame) { return frame }
                }
                offset += slide
            }
            return nil
        }
        // Above: the tail only where it points at the sprite.
        func aboveSize(_ d: CGFloat) -> CGSize { seat.minX...seat.maxX ~= seat.midX + d ? size : flat }
        if let frame = slid({ CGPoint(x: seat.midX + $0 - aboveSize($0).width / 2, y: seat.minY - gap - aboveSize($0).height) }, aboveSize) {
            return (frame, seat.minX...seat.maxX ~= frame.midX)
        }
        let inward = CGPoint(x: centre.x - seat.midX, y: centre.y - seat.midY)
        let length = (inward.x * inward.x + inward.y * inward.y).squareRoot()
        if length > 0 {
            let dx = inward.x / length, dy = inward.y / length
            // The nearest distance along that direction at which the bubble no longer touches the seat.
            let tx = abs(dx) > 1e-6 ? ((seat.width + flat.width) / 2 + gap) / abs(dx) : .infinity
            let ty = abs(dy) > 1e-6 ? ((seat.height + flat.height) / 2 + gap) / abs(dy) : .infinity
            let t = min(tx, ty)
            let base = CGPoint(x: seat.midX + dx * t - flat.width / 2, y: seat.midY + dy * t - flat.height / 2)
            if let frame = slid({ CGPoint(x: base.x - dy * $0, y: base.y + dx * $0) }, { _ in flat }) { return (frame, false) }
        }
        if let frame = slid({ CGPoint(x: seat.minX - gap - flat.width, y: seat.midY - flat.height / 2 + $0) }, { _ in flat }) { return (frame, false) }
        if let frame = slid({ CGPoint(x: seat.maxX + gap, y: seat.midY - flat.height / 2 + $0) }, { _ in flat }) { return (frame, false) }
        return nil
    }
    private static let slide: CGFloat = 8

    /// The text widths a bubble may have, widest first: a line with no room at the plaza's width gets a narrower, taller bubble.
    static let widths: [CGFloat] = [216, 144, 96]

    /// The first of `widths` whose bubble has room at the seat, with its frame and tail. `size(width, tail)` is the picture's size in points for
    /// a text width (nil: it cannot be drawn). nil: no room even at the narrowest width.
    static func fit(seat: CGRect, centre: CGPoint, avoid: [[CGPoint]], within: CGRect,
                    size: (_ width: CGFloat, _ tail: Bool) -> CGSize?) -> (width: CGFloat, frame: CGRect, tail: Bool)? {
        for width in widths {
            guard let tailed = size(width, true), let flat = size(width, false),
                  let placed = place(tailed, tailless: flat, seat: seat, centre: centre, avoid: avoid, within: within) else { continue }
            return (width, placed.frame, placed.tail)
        }
        return nil
    }
}
