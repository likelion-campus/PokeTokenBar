import Foundation

/// The flag game's shared state (spec §10): written once, by the dealer, with the end. Empty while it plays.
struct PlazaFlagState: Codable, Hashable, Sendable {
    /// By seat, in `players` order.
    var results: [PlazaFlagStanding] = []
}

extension PlazaFlag {
    /// A received state, range-checked as the rest of the game's payloads are. nil: drop the whole game.
    static func accepted(_ f: PlazaFlagState, players: Int) -> PlazaFlagState? {
        guard (2...maxPlayers).contains(players), f.results.isEmpty || f.results.count == players,
              f.results.allSatisfy({ (0...maxRounds).contains($0.passed) && (!$0.out || $0.passed < maxRounds) }) else { return nil }
        return f
    }

    /// The merge keys of `precedes`: a copy without the payload loses to one with it, then more results win.
    static func keys(_ f: PlazaFlagState?) -> [Double] {
        guard let f else { return [-1] }
        return [Double(f.results.count)]
    }

    /// The last tie-break of `precedes`: the payload's own text, so two different copies never tie both ways.
    static func tie(_ f: PlazaFlagState?) -> String {
        guard let f else { return "" }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(f)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    /// How the ended game stood, from the seats and their results. nil until every seat has one.
    static func ending(of s: PlazaGameState) -> PlazaFlagEnd.Ending? {
        guard let results = s.flags?.results, results.count == s.players.count else { return nil }
        return PlazaFlagEnd.ending(zip(s.players, results).map { PlazaFlagEnd.Seat(id: $0, standing: $1) }, lastRound: maxRounds - 1)
    }

    /// The game ended at `t` with these results: the winner is the single winner of the ending, else nil.
    static func ended(_ s: PlazaGameState, results: [PlazaFlagStanding], at t: Double) -> PlazaGameState {
        var next = s
        next.endedAt = t
        next.flags = PlazaFlagState(results: results)
        let winners = ending(of: next)?.winners ?? []
        next.winner = winners.count == 1 ? winners[0] : nil
        return next
    }
}

/// One machine's memory of a flag game; never sent. Times are this machine's wall clock.
struct PlazaFlagLocal: Equatable, Sendable {
    var game: String
    var lockSeen: Double?
    var watchable = false                          // this engine held the game while it recruited (R5)
    var playing: Set<String> = []; var dealer: String?; var hostAbsentSince: Double?
    var absentSince: [String: Double] = [:]; var left: Set<String> = []
    var heard: [String: PlazaFlagStanding] = [:]   // each seat's last reported standing for this game
    var report: PlazaFlagReport?                   // mine

    /// Takes a seat's standing as heard. Falling is final and rounds passed never go back, so an older report that arrives late changes nothing.
    mutating func hear(_ id: String, _ standing: PlazaFlagStanding) {
        if let old = heard[id], old.out || standing.passed < old.passed { return }
        heard[id] = standing
    }
}
