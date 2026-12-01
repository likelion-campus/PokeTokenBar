import Foundation

extension PlazaChip {
    /// After a take the next card waits this long before its turn starts (the take is on screen first).
    static let restSeconds: TimeInterval = 0.8
}

/// What one machine remembers about a chip pass game and never sends: when it first saw the lock, each step and each take (on its own
/// clock), and its own last choice. A pure value: no stamp from another machine is in it.
struct PlazaChipLocal: Equatable, Sendable {
    var game: String
    /// Wall-clock seconds on this machine (the dealer's intervals).
    var lockSeen: Double?
    /// The step last observed, and when this machine first saw it.
    var step = -1
    var stepSeen: Double?
    /// How many cards were gone at the last observation (nil before the first).
    var takes: Int?
    /// First sight of a new take + `restSeconds`: the next turn does not start before it.
    var restUntil: Double?
    /// Since when the host has been out of `playing` in my view, and since when fewer than two seats could take a turn.
    var hostAbsentSince: Double?
    var lackSince: Double?
    /// Who was playing at the last tick, and who dealt, as this machine saw it.
    var playing: Set<String> = []
    var dealer: String?
    /// My last choice for this game; my presence carries it.
    var choice: PlazaChipChoice?
    var serial = 0

    init(game: String) { self.game = game }

    /// Stamps the first sight of the lock, of a new step and of a new take.
    mutating func observe(step newStep: Int, takes newTakes: Int, at t: Double) {
        if lockSeen == nil { lockSeen = t }
        if newStep != step { step = newStep; stepSeen = t }
        if let old = takes, newTakes > old { restUntil = t + PlazaChip.restSeconds }
        takes = newTakes
    }

    /// When the current turn started on this machine's clock: after the countdown, the step's first sight and the rest.
    var turnStart: Double? {
        lockSeen.map { max($0 + PlazaGame.countdownSeconds, stepSeen ?? $0, restUntil ?? -.infinity) }
    }
}
