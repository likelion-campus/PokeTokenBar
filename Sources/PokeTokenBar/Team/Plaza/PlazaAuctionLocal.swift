import Foundation

/// What one machine remembers about a number auction and never sends: when it first saw the lock and each count of revealed rows (on its own
/// clock), and its own last bid. A pure value: no stamp from another machine is in it.
struct PlazaAuctionLocal: Equatable, Sendable {
    var game: String
    /// Wall-clock seconds on this machine.
    var lockSeen: Double?
    /// The revealed rows at the last observation (nil before the first), and when this machine first saw that count (the lock for round 0).
    /// Two rows that arrive together count once.
    var revealed: Int?
    var roundSeen: Double?
    /// Since when the host has been out of `playing` in my view, and since when fewer than two seats were waited for.
    var hostAbsentSince: Double?
    var lackSince: Double?
    /// Who was playing at the last tick, and who dealt, as this machine saw it.
    var playing: Set<String> = []
    var dealer: String?
    /// My last bid for this game; my presence carries it.
    var bid: PlazaAuctionBid?

    init(game: String) { self.game = game }

    /// Stamps the first sight of the lock and of a new count of revealed rows.
    mutating func observe(rows: Int, at t: Double) {
        if lockSeen == nil { lockSeen = t }
        if rows != revealed { revealed = rows; roundSeen = t }
    }

    /// When the pick starts on this machine's clock: the countdown after the lock, or the reveal scene after the round was first seen.
    var pickStart: Double? {
        roundSeen.map { $0 + (revealed == 0 ? PlazaGame.countdownSeconds : PlazaAuction.revealSeconds) }
    }
}
