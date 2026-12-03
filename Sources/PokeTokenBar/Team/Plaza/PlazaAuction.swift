import Foundation

/// The number auction ("숫자 경매"): its constants and the pure rules of what my hand shows. The game's name is `plazaAuctionGameName`; code says auction.
enum PlazaAuction {
    static let maxPlayers = 6, lowestCard = 1, highestCard = 15
    /// The reveal scene: the flip, when the point card starts to fly and how long it flies.
    static let flipAnimation: TimeInterval = 0.3, flyStart: TimeInterval = 0.8, flyAnimation: TimeInterval = 0.4

    /// How the point cards are drawn. PLACEHOLDER until the owner's pick (Task 11): the plain panel card.
    static let pointArt: PlazaAuctionPointArt = .plain

    /// A point card's label: "+8", "-3". The hyphen is ASCII: the body font (Galmuri14) has no U+2212.
    static func label(_ v: Int) -> String { v > 0 ? "+\(v)" : "-\(-v)" }

    /// The card that is selected after the hand changed: `previous` while still held, otherwise the nearest held value (a tie goes to the lower),
    /// and with no previous the middle of the hand (the lower middle for an even count). `hand` is ascending.
    static func selection(previous: Int?, hand: [Int]) -> Int? {
        guard !hand.isEmpty else { return nil }
        guard let previous else { return hand[(hand.count - 1) / 2] }
        if hand.contains(previous) { return previous }
        return hand.min { (abs($0 - previous), $0) < (abs($1 - previous), $1) }
    }

    /// The card `step` places along the hand from `selected`, clamped at the ends (no wrap). A `selected` that is not held counts from the nearest card.
    static func moved(_ selected: Int, by step: Int, hand: [Int]) -> Int {
        guard !hand.isEmpty else { return selected }
        let at = hand.firstIndex(of: selected) ?? hand.firstIndex(of: selection(previous: selected, hand: hand) ?? selected) ?? 0
        return hand[min(max(at + step, 0), hand.count - 1)]
    }
}
