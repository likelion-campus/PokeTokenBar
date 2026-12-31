import Foundation

/// Every number and pure rule of the paint game: the grid is the plaza map, one cell per tile.
enum PlazaPaint {
    static let maxPlayers = PlazaGame.maxPlayers
    static let playSeconds: TimeInterval = 90
    static let endWait: TimeInterval = 2
    static let mapEvery: TimeInterval = 2
    static let stepsEvery: TimeInterval = 0.2
    static let maxStepCells = 64
    static let maxSeq = 100_000

    static let columns = PlazaMapData.map.width
    static let rows = PlazaMapData.map.height
    static let cellCount = columns * rows

    /// The cell index of a tile, row-major; nil off the map.
    static func cell(_ p: TilePoint) -> Int? {
        guard p.x >= 0, p.y >= 0, p.x < columns, p.y < rows else { return nil }
        return p.y * columns + p.x
    }

    static func tile(ofCell c: Int) -> TilePoint { TilePoint(x: c % columns, y: c / columns) }

    /// Only open ground takes paint.
    static func takesPaint(_ t: PlazaTile) -> Bool {
        switch t {
        case .grass, .flowers, .tallGrass: true
        case .shelter, .tree, .bush, .board, .campfire, .pond, .hotSpring, .bigTree, .stall: false
        }
    }

    /// Whether each cell takes paint, by cell.
    static let paintable: [Bool] = (0..<cellCount).map { takesPaint(PlazaMapData.map.tile(at: tile(ofCell: $0))) }
    static let paintableCount = paintable.filter { $0 }.count

    /// An even head count plays as two teams.
    static func isTeamGame(players: Int) -> Bool { players % 2 == 0 }

    /// Team game: 0 for the first half of the seats, 1 for the rest. Solo: the seat itself.
    static func side(seat: Int, players: Int) -> Int {
        isTeamGame(players: players) ? (seat < players / 2 ? 0 : 1) : seat
    }
}

struct PlazaPaintResult: Equatable, Sendable {
    /// By side: two entries in a team game, one per seat in solo.
    var scores: [Int]
    /// Winning seats, ascending; empty for a draw or when nobody is left.
    var winners: [Int]
    /// A team game with equal scores and both teams still there.
    var isDraw: Bool
}

extension PlazaPaint {
    /// `counts` is the painted cell count per seat. A team's score sums all its seats, leavers included;
    /// a team forfeits only when every one of its seats left. Integers only.
    static func result(players: Int, counts: [Int], left: Set<Int>) -> PlazaPaintResult {
        let seats = Array(0..<players)
        func count(_ s: Int) -> Int { s < counts.count ? counts[s] : 0 }
        if isTeamGame(players: players) {
            var scores = [0, 0]
            var present = [false, false]
            for s in seats {
                let teamSide = side(seat: s, players: players)
                scores[teamSide] += count(s)
                if !left.contains(s) { present[teamSide] = true }
            }
            let winSide: Int?
            switch (present[0], present[1]) {
            case (false, false): return PlazaPaintResult(scores: scores, winners: [], isDraw: false)
            case (true, false): winSide = 0
            case (false, true): winSide = 1
            case (true, true):
                if scores[0] == scores[1] { return PlazaPaintResult(scores: scores, winners: [], isDraw: true) }
                winSide = scores[0] > scores[1] ? 0 : 1
            }
            let winners = seats.filter { side(seat: $0, players: players) == winSide }
            return PlazaPaintResult(scores: scores, winners: winners, isDraw: false)
        }
        let scores = seats.map(count)
        let staying = seats.filter { !left.contains($0) }
        guard let top = staying.map(count).max() else { return PlazaPaintResult(scores: scores, winners: [], isDraw: false) }
        return PlazaPaintResult(scores: scores, winners: staying.filter { count($0) == top }, isDraw: false)
    }
}
