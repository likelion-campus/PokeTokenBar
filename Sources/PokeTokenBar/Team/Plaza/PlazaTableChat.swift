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

    /// Toward the table's centre first, then left, then right of the sprite, then above it: the first frame inside `within` and apart from
    /// every shape in `avoid`; nil: no room (the line is in the chat log only). Each side tries the bubble level with the sprite first, then
    /// slid along that side in `slide` steps, nearest first, up to a bubble's length either way.
    static func place(_ size: CGSize, seat: CGRect, centre: CGPoint, avoid: [[CGPoint]], within: CGRect) -> CGRect? {
        var sides: [(origin: CGPoint, along: CGPoint)] = []   // a frame's origin level with the seat, and the direction to slide it
        let inward = CGPoint(x: centre.x - seat.midX, y: centre.y - seat.midY)
        let length = (inward.x * inward.x + inward.y * inward.y).squareRoot()
        if length > 0 {
            let dx = inward.x / length, dy = inward.y / length
            // The nearest distance along that direction at which the bubble no longer touches the seat.
            let tx = abs(dx) > 1e-6 ? ((seat.width + size.width) / 2 + gap) / abs(dx) : .infinity
            let ty = abs(dy) > 1e-6 ? ((seat.height + size.height) / 2 + gap) / abs(dy) : .infinity
            let t = min(tx, ty)
            sides.append((CGPoint(x: seat.midX + dx * t - size.width / 2, y: seat.midY + dy * t - size.height / 2), CGPoint(x: -dy, y: dx)))
        }
        sides.append((CGPoint(x: seat.minX - gap - size.width, y: seat.midY - size.height / 2), CGPoint(x: 0, y: 1)))
        sides.append((CGPoint(x: seat.maxX + gap, y: seat.midY - size.height / 2), CGPoint(x: 0, y: 1)))
        sides.append((CGPoint(x: seat.midX - size.width / 2, y: seat.minY - gap - size.height), CGPoint(x: 1, y: 0)))
        for side in sides {
            let reach = max(size.width, size.height)
            var offset: CGFloat = 0
            while offset <= reach {
                for sign: CGFloat in offset == 0 ? [1] : [1, -1] {
                    let frame = CGRect(x: side.origin.x + side.along.x * offset * sign, y: side.origin.y + side.along.y * offset * sign,
                                       width: size.width, height: size.height)
                    if within.contains(frame), !frame.intersects(seat),
                       avoid.allSatisfy({ PlazaTableGeometry.apart(PlazaTableGeometry.corners(of: frame), $0, gap: gap) }) { return frame }
                }
                offset += slide
            }
        }
        return nil
    }
    private static let slide: CGFloat = 8
}
