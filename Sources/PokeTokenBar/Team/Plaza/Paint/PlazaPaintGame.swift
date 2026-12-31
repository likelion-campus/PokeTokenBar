import Foundation

/// The paint game's shared state: written once, by the dealer, with the end. Empty while it plays.
struct PlazaPaintState: Codable, Hashable, Sendable {
    /// The painted cell count by seat, in `players` order.
    var counts: [Int] = []
    /// The seats that left, ascending.
    var left: [Int] = []
}

extension PlazaPaint {
    /// A received state, range-checked as the rest of the game's payloads are. nil: drop the whole game.
    static func accepted(_ p: PlazaPaintState, players: Int) -> PlazaPaintState? {
        guard (2...maxPlayers).contains(players) else { return nil }
        if p.counts.isEmpty { return p.left.isEmpty ? p : nil }
        guard p.counts.count == players, p.counts.allSatisfy({ (0...paintableCount).contains($0) }),
              p.counts.reduce(0, +) <= paintableCount else { return nil }
        var previous = -1
        for seat in p.left {
            guard seat > previous, seat < players else { return nil }
            previous = seat
        }
        return p
    }

    /// The merge keys of `precedes`: a copy without the payload loses to one with it, then the one with the counts wins.
    static func keys(_ p: PlazaPaintState?) -> [Double] {
        guard let p else { return [-1] }
        return [Double(p.counts.count)]
    }

    /// The last tie-break of `precedes`: the payload's own text, so two different copies never tie both ways.
    static func tie(_ p: PlazaPaintState?) -> String {
        guard let p else { return "" }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(p)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    /// The game ended at `t` with these counts: the winner is the single winner of a solo game, else nil.
    static func ended(_ s: PlazaGameState, counts: [Int], left: Set<Int>, at t: Double) -> PlazaGameState {
        var next = s
        next.endedAt = t
        next.paint = PlazaPaintState(counts: counts, left: left.sorted())
        next.winner = nil
        if !isTeamGame(players: s.players.count) {
            let winners = result(players: s.players.count, counts: counts, left: left).winners
            if winners.count == 1, s.players.indices.contains(winners[0]) { next.winner = s.players[winners[0]] }
        }
        return next
    }

    /// How the ended game stood. nil until the counts are in.
    static func result(of s: PlazaGameState) -> PlazaPaintResult? {
        guard let p = s.paint, !p.counts.isEmpty, p.counts.count == s.players.count else { return nil }
        return result(players: s.players.count, counts: p.counts, left: Set(p.left))
    }
}

/// What one PC keeps for the paint game it holds. Never sent.
struct PlazaPaintLocal {
    /// Final maps heard, one per sending player (the newest of each), judged again whenever the ended state changes. Bounded by the players.
    struct Held: Equatable, Sendable {
        var note: PlazaPaintNote
        var counts: [Int]
    }

    var game: String
    /// My first sight of the lock, on my clock.
    var lockSeen: Double
    /// This engine saw the game recruit, so its own countdown can be taken from the lock.
    var watchable: Bool
    var board: PlazaPaintBoard
    var playing: Set<String> = []
    var dealer: String?
    var hostAbsentSince: Double?
    var absentSince: [String: Double] = [:]
    var left: Set<String> = []

    /// My stepped cells not yet in a batch.
    var queued: [Int] = []
    /// My last batch number, and my batches with the time each was first sent.
    var lastSeq = 0
    var sent: [Int: (batch: PlazaPaintBatch, at: Double)] = [:]
    var lastStepsAt: Double?
    var lastMapAt: Double?
    /// The sender of the last map I applied or sent.
    var lastMapSender: String?
    /// The resend watch: the last `included[my seat]` a map showed while I had batches above it, and how many maps in a row showed it.
    var watchedIncluded: Int?
    var watchedMaps = 0
    var resends: [PlazaPaintBatch] = []
    var held: [String: Held] = [:]
    /// The ended payload I already sent a final map for.
    var finalSentFor: PlazaPaintState?
    /// The ended payload this PC wrote itself, and the one a final map was already taken for.
    var wroteEnd: PlazaPaintState?
    var appliedFinal: PlazaPaintState?

    init(game: String, players: Int, lockSeen: Double, watchable: Bool) {
        self.game = game
        self.lockSeen = lockSeen
        self.watchable = watchable
        board = PlazaPaintBoard(players: players)
    }
}
