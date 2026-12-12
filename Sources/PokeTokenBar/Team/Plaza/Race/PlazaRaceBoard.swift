import Foundation

/// A result board's words, built from the engine's own marks so every PC shows the same. `foot` is the line under the rows, if any.
struct PlazaRaceBoard: Equatable {
    var head: String
    var lines: [String]
    var foot: String?
    var isFinal = false

    /// The board after `round` was scored; nil before. The points are those that count (round 3's are doubled). `foot` is the double
    /// notice before the last round. A seat with no mark is not listed, unless it left. `me` is unused: no row stands out.
    static func round(_ s: PlazaGameState, round: Int, me: String, name: (String) -> String) -> PlazaRaceBoard? {
        guard let race = s.race, (1...PlazaRace.rounds).contains(round), race.marks.count >= round else { return nil }
        let l = L(.ko)
        let marks = Array(race.marks.prefix(round))
        let ranks = PlazaRace.ranks(marks[round - 1]), points = PlazaRace.points(marks[round - 1])
        func worth(_ r: Int, _ p: Int) -> Int { p * (r == PlazaRace.rounds ? PlazaRace.lastRoundFactor : 1) }
        let totals = s.players.indices.map { seat in
            marks.indices.reduce(0) { $0 + worth($1 + 1, PlazaRace.points(marks[$1])[seat] ?? 0) }
        }
        let racing = s.players.indices.filter { ranks[$0] != nil }.sorted { (ranks[$0]!, $0) < (ranks[$1]!, $1) }
        var lines = racing.map { seat in
            l.plazaRaceResultLine(rank: ranks[seat]!, name: name(s.players[seat]),
                                  time: marks[round - 1][seat]?.ms.map { PlazaRaceScene.clockText($0, tenths: true) },
                                  points: worth(round, points[seat] ?? 0), total: totals[seat])
        }
        // Marked in an earlier round but not this one: a briefly unheard seat may come back, so not "나감".
        lines += s.players.indices.filter { seat in
            ranks[seat] == nil && !race.left.contains(seat) && marks.dropLast().contains { $0.indices.contains(seat) && $0[seat] != nil }
        }.map { l.plazaRaceResultMissing(name: name(s.players[$0]), total: totals[$0]) }
        lines += race.left.filter { ranks[$0] == nil && s.players.indices.contains($0) }.map { l.plazaRaceResultLeft(name: name(s.players[$0])) }
        return PlazaRaceBoard(head: l.plazaRaceRoundHead(round), lines: lines, foot: round == PlazaRace.rounds - 1 ? l.plazaRaceNextDouble : nil)
    }

    /// The board when the race is over: the winner (or the tie), then every seat by rank, leavers last. Also when the race ended before any round was scored.
    static func final(_ s: PlazaGameState, me: String, name: (String) -> String) -> PlazaRaceBoard? {
        guard s.race != nil else { return nil }
        let l = L(.ko)
        let standings = PlazaRace.standings(s)
        let first = standings.filter { $0.rank == 1 }
        var lines: [String] = []
        if first.count > 1 {
            lines.append(l.plazaRaceTie(names: first.map { name($0.id) }))
        } else if let winner = first.first {
            lines.append(l.plazaRaceWinner(nickname: winner.id == me ? nil : name(winner.id)))
        }
        lines += standings.map { row in
            row.rank.map { l.plazaRaceFinalLine(rank: $0, name: name(row.id), total: row.total) } ?? l.plazaRaceResultLeft(name: name(row.id))
        }
        return PlazaRaceBoard(head: l.plazaRaceFinalHead, lines: lines, foot: l.plazaRaceCloseHint, isFinal: true)
    }
}
