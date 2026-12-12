import Foundation

extension PlazaRace {
    /// The speed a last-placed runner gains over the leader.
    static let rankBonus = 0.15
}

/// The other runners as my screen knows them: who blocks, my rank and speed, who can be targeted. Values only.
struct PlazaRaceField: Equatable {
    struct Rival: Equatable {
        var id: String
        /// Last told: blocking and rank.
        var tile: TilePoint
        /// Where my screen draws it: targeting (as the plaza's `memberTiles`).
        var drawn: TilePoint
        var stunned: Bool
        var protected: Bool
        var away: Bool
        var finishMs: Int?
        var shielded = false
    }

    var rivals: [Rival]

    /// Told tiles of rivals neither finished (R4) nor away (R18).
    var blocking: Set<TilePoint> {
        Set(rivals.filter { $0.finishMs == nil && !$0.away }.map(\.tile))
    }

    /// Finished rivals plus rivals on a smaller row (R3).
    func ahead(row: Int) -> Int {
        rivals.filter { $0.finishMs != nil || $0.tile.y < row }.count
    }

    /// Unfinished rivals on a larger row (S12: away rivals count, as in `ahead`).
    func behind(row: Int) -> Int {
        rivals.filter { $0.finishMs == nil && $0.tile.y > row }.count
    }

    func rank(row: Int) -> Int { 1 + ahead(row: row) }

    func speedUp(row: Int) -> Double {
        rivals.isEmpty ? 1 : 1 + PlazaRace.rankBonus * Double(ahead(row: row)) / Double(rivals.count)
    }

    func finishRank(ms: Int) -> Int {
        1 + rivals.filter { ($0.finishMs ?? Int.max) < ms }.count
    }

    /// Drawn tiles of rivals neither finished, protected (R5), shielded nor away (R18).
    var targets: [String: PlazaBody] {
        Dictionary(uniqueKeysWithValues: rivals.filter { $0.finishMs == nil && !$0.protected && !$0.shielded && !$0.away }
            .map { ($0.id, PlazaBody(foot: $0.drawn, size: 1)) })
    }
}
