import Foundation

// 장애물 달리기's shared state and its scores. The dealer is the only writer of `PlazaGameState.race`; every Mac computes the same
// ranks, points and standings from it. Built like the number auction (`PlazaAuction`).

extension PlazaRace {
    static let maxPlayers = 8, rounds = 3, maxRows = 94
    static let roundSeconds: TimeInterval = 90, afterFirstFinish: TimeInterval = 20, resultSeconds: TimeInterval = 5, finalSeconds: TimeInterval = 8
    /// The last round's points count this many times.
    static let lastRoundFactor = 2
    static let maxFinishMs = 120_000, maxStep = 1_000

    /// Where a seat starts on the start line: x = (2·seat + 1) · columns / (2 · players), integer division.
    static func startTile(seat: Int, of players: Int, row: Int) -> TilePoint {
        TilePoint(x: (2 * seat + 1) * columns / (2 * players), y: row)
    }
}

/// How one seat stood when a round ended. `ms` is the finish time on the runner's own clock; nil when it had not finished, with the
/// `row` it had reached (smaller is closer to the finish).
struct PlazaRaceMark: Codable, Hashable, Sendable {
    var ms: Int?
    var row: Int
}

struct PlazaRaceState: Codable, Hashable, Sendable {
    /// One row per scored round, by seat; nil: not racing at that round's end. `marks.count + 1` is the round in play.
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
    var protected: Bool?
    /// My window is hidden: others neither bump into me nor target me.
    var away: Bool?
    var finishMs: Int?
    var shielded: Bool?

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
    /// Raw points per scored round, nil for a round the seat did not race.
    var points: [Int?]
    /// The sum, with round 3 times `lastRoundFactor`.
    var total: Int
    /// The seat's rank in the last scored round; nil when it had no mark there.
    var lastRank: Int?
    var left: Bool
    /// nil for leavers. Equal totals and equal last ranks share a rank.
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

    /// n − rank + 1, with n the seats that raced.
    static func points(_ marks: [PlazaRaceMark?]) -> [Int?] {
        let n = marks.compactMap { $0 }.count
        return ranks(marks).map { $0.map { n - $0 + 1 } }
    }

    static func standings(_ s: PlazaGameState) -> [PlazaRaceStanding] {
        let marks = s.race?.marks ?? []
        let left = Set(s.race?.left ?? [])
        let perRound = marks.map(points)
        let lastRanks = marks.last.map(ranks)
        var rows = s.players.indices.map { seat -> PlazaRaceStanding in
            let pts = perRound.map { $0[seat] }
            let total = pts.enumerated().reduce(0) { $0 + ($1.element ?? 0) * ($1.offset == rounds - 1 ? lastRoundFactor : 1) }
            return PlazaRaceStanding(id: s.players[seat], seat: seat, points: pts, total: total,
                                     lastRank: lastRanks?[seat], left: left.contains(seat), rank: nil)
        }
        func precedes(_ a: PlazaRaceStanding, _ b: PlazaRaceStanding) -> Bool {
            if a.left != b.left { return !a.left }
            if a.total != b.total { return a.total > b.total }
            if a.lastRank != b.lastRank { return (a.lastRank ?? Int.max) < (b.lastRank ?? Int.max) }
            return a.id < b.id
        }
        func level(_ a: PlazaRaceStanding, _ b: PlazaRaceStanding) -> Bool { a.total == b.total && a.lastRank == b.lastRank }
        rows.sort(by: precedes)
        let staying = rows.filter { !$0.left }
        for i in rows.indices where !rows[i].left {
            rows[i].rank = 1 + staying.filter { $0.total != rows[i].total ? $0.total > rows[i].total : (!level($0, rows[i]) && precedes($0, rows[i])) }.count
        }
        return rows
    }

    /// Appends a finished round's marks (one per seat). The third ends the game in the same write: a running state with every round
    /// scored could never be dealt again. nil when there is no race to score.
    static func scored(_ s: PlazaGameState, marks: [PlazaRaceMark?], playing: Set<Int>, at t: Double) -> PlazaGameState? {
        guard var r = s.race, s.endedAt == nil, r.marks.count < rounds, marks.count == s.players.count else { return nil }
        r.marks.append(marks)
        r.step = min(r.step + 1, maxStep)
        var next = s
        next.race = r
        guard r.marks.count >= rounds else { return next }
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
