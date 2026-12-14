import Foundation

// 장애물 달리기's shared state and its ranks. The dealer is the only writer of `PlazaGameState.race`; every Mac computes the same
// ranks and standings from it. Built like the number auction (`PlazaAuction`).

extension PlazaRace {
    static let maxPlayers = 8, rounds = 1, maxRows = 142
    static let roundSeconds: TimeInterval = 150, afterFirstFinish: TimeInterval = 25, finalSeconds: TimeInterval = 8
    static let maxFinishMs = 180_000, maxStep = 1_000

    /// Where a seat starts on the start line: x = (2·seat + 1) · columns / (2 · players), integer division.
    static func startTile(seat: Int, of players: Int, row: Int) -> TilePoint {
        TilePoint(x: (2 * seat + 1) * columns / (2 * players), y: row)
    }
}

/// How one seat stood when the round ended. `ms` is the finish time on the runner's own clock; nil when it had not finished, with the
/// `row` it had reached (smaller is closer to the finish).
struct PlazaRaceMark: Codable, Hashable, Sendable {
    var ms: Int?
    var row: Int
}

struct PlazaRaceState: Codable, Hashable, Sendable {
    /// One row per scored round (at most one), by seat; nil: not racing at the round's end. `marks.count + 1` is the round in play.
    var marks: [[PlazaRaceMark?]] = []
    /// Seats out, ascending; written once, with the end.
    var left: [Int] = []
    /// +1 with every write.
    var step = 0
}

/// One runner's own report of its run, carried on its presence. Flags are left out when false.
struct PlazaRaceRun: Codable, Hashable, Sendable {
    var game: String
    var round: Int
    var tile: TilePoint
    var facing: PlazaDirection
    var stunned: Bool?
    /// In the air (a jump lasts `jumpTime`): rivals draw it too.
    var jumping: Bool?
    var protected: Bool?
    /// My window is hidden: others neither bump into me nor target me.
    var away: Bool?
    var finishMs: Int?

    /// A received run, kept only when every field is in range.
    static func accepted(_ r: PlazaRaceRun?) -> PlazaRaceRun? {
        guard let r, !r.game.isEmpty, r.game.utf8.count <= TeamWire.maxFieldBytes,
              (1...PlazaRace.rounds).contains(r.round),
              (0..<PlazaRace.columns).contains(r.tile.x), (0..<PlazaRace.maxRows).contains(r.tile.y) else { return nil }
        if let ms = r.finishMs { guard (0...PlazaRace.maxFinishMs).contains(ms) else { return nil } }
        return r
    }
}

struct PlazaRaceStanding: Equatable {
    var id: String
    var seat: Int
    var left: Bool
    /// nil for leavers. Equal finish times (or, for those who did not finish, equal rows) share a rank.
    var rank: Int?
}

extension PlazaRace {
    /// Finishers by time, then the rest by row; a tie shares its place (1 + the seats strictly better). nil for a seat with no mark.
    static func ranks(_ marks: [PlazaRaceMark?]) -> [Int?] {
        func better(_ a: PlazaRaceMark, than b: PlazaRaceMark) -> Bool {
            switch (a.ms, b.ms) {
            case let (x?, y?): return x < y
            case (.some, nil): return true
            case (nil, .some): return false
            case (nil, nil): return a.row < b.row
            }
        }
        let present = marks.compactMap { $0 }
        return marks.map { m in m.map { m in 1 + present.filter { better($0, than: m) }.count } }
    }

    static func standings(_ s: PlazaGameState) -> [PlazaRaceStanding] {
        let marks = s.race?.marks.first
        let left = Set(s.race?.left ?? [])
        let ranks = marks.map(ranks)
        let raced = marks?.compactMap { $0 }.count ?? 0
        var rows = s.players.indices.map { seat -> PlazaRaceStanding in
            let isLeft = left.contains(seat)
            // No marks at all (the race ended early): everyone who stayed is level. A stayer with no mark in a written row ranks after all who raced.
            let rank: Int? = isLeft ? nil : (ranks.map { $0[seat] ?? raced + 1 } ?? 1)
            return PlazaRaceStanding(id: s.players[seat], seat: seat, left: isLeft, rank: rank)
        }
        rows.sort { a, b in
            if a.left != b.left { return !a.left }
            if a.rank != b.rank { return (a.rank ?? Int.max) < (b.rank ?? Int.max) }
            return a.id < b.id
        }
        return rows
    }

    /// Appends the round's marks (one per seat) and ends the game in the same write: a running state with its round scored could never be dealt
    /// again. nil when there is no race to score.
    static func scored(_ s: PlazaGameState, marks: [PlazaRaceMark?], playing: Set<Int>, at t: Double) -> PlazaGameState? {
        guard var r = s.race, s.endedAt == nil, r.marks.count < rounds, marks.count == s.players.count else { return nil }
        r.marks.append(marks)
        r.step = min(r.step + 1, maxStep)
        var next = s
        next.race = r
        next = ended(next, playing: playing, at: t)
        next.race?.step = r.step
        return next
    }

    /// Ends at `t`. `left` is every seat not in `playing`, written here only. The winner is the single rank-1 standing, nil on a tie.
    static func ended(_ s: PlazaGameState, playing: Set<Int>, at t: Double) -> PlazaGameState {
        var next = s
        next.endedAt = t
        guard var r = s.race else { return next }
        r.left = s.players.indices.filter { !playing.contains($0) }
        r.step = min(r.step + 1, maxStep)
        next.race = r
        let first = standings(next).filter { $0.rank == 1 }
        if first.count == 1 { next.winner = first[0].id }
        return next
    }

    /// Bounds on a received payload. nil drops the whole game state.
    static func accepted(_ r: PlazaRaceState, players: Int) -> PlazaRaceState? {
        guard (1...maxPlayers).contains(players), r.marks.count <= rounds,
              r.marks.allSatisfy({ row in
                  row.count == players && row.allSatisfy { m in
                      guard let m else { return true }
                      return (0..<maxRows).contains(m.row) && (m.ms.map { (0...maxFinishMs).contains($0) } ?? true)
                  }
              }),
              r.left.allSatisfy({ (0..<players).contains($0) }), zip(r.left, r.left.dropFirst()).allSatisfy({ $0 < $1 }),
              (r.marks.count...maxStep).contains(r.step) else { return nil }
        return r
    }

    /// `accepted` as v2.5.651 wrote it, frozen with its bounds as literals (rounds 3, rows 94, finish 120 s): a carried "race" game is judged
    /// by the rules it was played under, however the constants above move (rework spec §8).
    static func acceptedLegacy(_ r: PlazaRaceState, players: Int) -> PlazaRaceState? {
        guard (1...maxPlayers).contains(players), r.marks.count <= 3,
              r.marks.allSatisfy({ row in
                  row.count == players && row.allSatisfy { m in
                      guard let m else { return true }
                      return (0..<94).contains(m.row) && (m.ms.map { (0...120_000).contains($0) } ?? true)
                  }
              }),
              r.left.allSatisfy({ (0..<players).contains($0) }), zip(r.left, r.left.dropFirst()).allSatisfy({ $0 < $1 }),
              (r.marks.count...maxStep).contains(r.step) else { return nil }
        return r
    }

    /// For `PlazaGame.precedes`: [step]; [-1] for no payload.
    static func keys(_ r: PlazaRaceState?) -> [Double] {
        guard let r else { return [-1] }
        return [Double(r.step)]
    }

    /// The last tie-break of `precedes`: the payload's own text, so two different copies never tie both ways.
    static func tie(_ r: PlazaRaceState?) -> String {
        guard let r else { return "" }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(r)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
}
