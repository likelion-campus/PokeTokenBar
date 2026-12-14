import Foundation

/// The five items an item box gives (rework spec §5.2). Values only.
enum PlazaRaceItem: CaseIterable, Sendable { case bigLog, timeBomb, gather, slow, blackout }

extension PlazaRaceItem {
    enum Place: Equatable, Sendable { case first, upperMiddle, lowerMiddle, last }

    /// Percent of each item, in `allCases` order (rework spec §5.2).
    static func odds(_ place: Place) -> [Int] {
        switch place {
        case .first: [70, 0, 0, 0, 30]
        case .upperMiddle: [30, 0, 0, 40, 30]
        case .lowerMiddle: [0, 40, 0, 30, 30]
        case .last: [0, 50, 50, 0, 0]
        }
    }

    /// Where I stand for the odds (S12). `row`: my tile's row. Rank as in R3: finished and away runners count.
    static func place(row: Int, field: PlazaRaceField) -> Place {
        let ahead = field.ahead(row: row), behind = field.behind(row: row)
        if ahead == 0 && behind > 0 { return .first }
        if behind == 0 && ahead > 0 { return .last }
        if ahead == 0 { return .upperMiddle }   // everyone level, or alone
        return 2 * ahead <= field.rivals.count ? .upperMiddle : .lowerMiddle   // 2a ≤ n − 1 with n = rivals + 1
    }

    /// `roll` in 0..<100 walks the running sum of `odds(place)`.
    static func draw(_ place: Place, roll: Int) -> PlazaRaceItem {
        var sum = 0
        for (item, percent) in zip(allCases, odds(place)) {
            sum += percent
            if roll < sum { return item }
        }
        return allCases[allCases.count - 1]
    }
}

/// My items in one round (a new scene, a new bag).
struct PlazaRaceBag: Equatable, Sendable {
    var held: PlazaRaceItem?
    /// Box rows (course rows) I took an item from.
    private(set) var opened: Set<Int> = []

    /// On a box of a row not opened while nothing is held: opens the row, holds `pick()` and returns it. Otherwise nil, nothing changes.
    mutating func step(on tile: TilePoint, course: PlazaRaceCourse, pick: () -> PlazaRaceItem) -> PlazaRaceItem? {
        guard held == nil, course.isBox(tile), !opened.contains(tile.y) else { return nil }
        opened.insert(tile.y)
        let item = pick()
        held = item
        return item
    }
}

extension PlazaRaceSignal.Action {
    /// The item an action uses; nil for C, V and Space.
    var item: PlazaRaceItem? {
        switch self {
        case .bigLog: .bigLog
        case .timeBomb: .timeBomb
        case .gather: .gather
        case .slow: .slow
        case .blackout: .blackout
        case .tackle, .pull, .hit, .overtake: nil
        }
    }
}

extension PlazaRaceCourse {
    func isBox(_ t: TilePoint) -> Bool { boxRows.contains(t.y) && PlazaRace.boxColumns.contains(t.x) }
}

extension PlazaRace {
    static let blackoutTime = 3000, blackoutReach = 3   // ms; tiles around my tile that stay clear
}

/// What the items do across PCs: whom they aim at on my screen and where a gather lands everyone (rework spec §5.3, §5.6).
enum PlazaRaceItems {
    /// What the item key does with an item: send this signal, or say nobody is left (the item stays).
    enum Use: Equatable { case send(PlazaRaceSignal), nobody }

    /// What the item key does with `item` on my screen. `me`: my tile (`runner.tile`). The big log always goes; every other item names the
    /// rivals neither finished nor away (protected or level ones included: items ignore protection), ids sorted.
    static func use(_ item: PlazaRaceItem, game: String, round: Int, me: TilePoint, field: PlazaRaceField) -> Use {
        func send(_ action: PlazaRaceSignal.Action, targets: [String]? = nil) -> Use {
            .send(PlazaRaceSignal(game: game, round: round, action: action, target: nil, direction: nil, tiles: nil, tile: me, targets: targets))
        }
        let action: PlazaRaceSignal.Action
        switch item {
        case .bigLog: return send(.bigLog)
        case .timeBomb: action = .timeBomb
        case .gather: action = .gather
        case .slow: action = .slow
        case .blackout: action = .blackout
        }
        let ids = field.rivals.filter { $0.finishMs == nil && !$0.away }.map(\.id).sorted()
        return ids.isEmpty ? .nobody : send(action, targets: ids)
    }

    /// Where a gather puts each target, the same on every PC: the user's row and the row right behind it, nearest to the user's column
    /// first, land before water (rework spec §5.6). The i-th target (in the order sent) takes the i-th tile. Never the finish rows.
    static func landings(course: PlazaRaceCourse, user: TilePoint, targets: [String]) -> [String: TilePoint] {
        var candidates: [TilePoint] = []
        for row in [user.y, user.y + 1] where (0..<course.rows).contains(row) && row > PlazaRace.finishLine {
            for x in 0..<PlazaRace.columns {
                let tile = TilePoint(x: x, y: row)
                if tile != user, !course.blocks(tile) { candidates.append(tile) }
            }
        }
        candidates.sort { a, b in
            let ka = (a.y - user.y, course.isSoft(a) ? 1 : 0, abs(a.x - user.x), a.x)
            let kb = (b.y - user.y, course.isSoft(b) ? 1 : 0, abs(b.x - user.x), b.x)
            return ka < kb
        }
        var out: [String: TilePoint] = [:]
        for (id, tile) in zip(targets, candidates) { out[id] = tile }
        return out
    }
}
