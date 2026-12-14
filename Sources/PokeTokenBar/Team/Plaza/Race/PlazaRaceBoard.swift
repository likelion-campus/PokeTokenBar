import Foundation

/// The final board's words, built from the engine's own marks so every PC shows the same. `foot` is the line under the rows, if any.
struct PlazaRaceBoard: Equatable {
    var head: String
    var lines: [String]
    var foot: String?
    var isFinal = false

    /// The board when the race is over: the winner (or the tie), then every seat by rank with its time (or none), leavers last. Also when the
    /// race ended before the round was scored.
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
        let marks = s.race?.marks.first
        lines += standings.map { row in
            row.rank.map {
                l.plazaRaceFinalLine(rank: $0, name: name(row.id),
                                     time: marks?[row.seat]?.ms.map { PlazaRaceScene.clockText($0, tenths: true) })
            } ?? l.plazaRaceResultLeft(name: name(row.id))
        }
        return PlazaRaceBoard(head: l.plazaRaceFinalHead, lines: lines, foot: l.plazaRaceCloseHint, isFinal: true)
    }
}
