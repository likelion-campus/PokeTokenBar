import Foundation

/// The six items an item box gives (spec §3.6). Values only.
enum PlazaRaceItem: CaseIterable, Sendable { case shield, roll, sprint, blackout, bomb, swap }

extension PlazaRaceItem {
    enum Place: Equatable, Sendable { case first, upperMiddle, lowerMiddle, last }

    /// Percent of each item, in `allCases` order (spec §3.6).
    static func odds(_ place: Place) -> [Int] {
        switch place {
        case .first: [50, 50, 0, 0, 0, 0]
        case .upperMiddle: [0, 30, 40, 30, 0, 0]
        case .lowerMiddle: [0, 0, 40, 30, 30, 0]
        case .last: [0, 0, 30, 0, 30, 40]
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
    /// Runners my swap went to that have not answered.
    var asked: Set<String> = []

    /// On a box of a row not opened while nothing is held: opens the row, holds `pick()` and returns it. Otherwise nil, nothing changes.
    mutating func step(on tile: TilePoint, course: PlazaRaceCourse, pick: () -> PlazaRaceItem) -> PlazaRaceItem? {
        guard held == nil, course.isBox(tile), !opened.contains(tile.y) else { return nil }
        opened.insert(tile.y)
        let item = pick()
        held = item
        return item
    }
}

extension PlazaRaceCourse {
    func isBox(_ t: TilePoint) -> Bool { boxRows.contains(t.y) && PlazaRace.boxColumns.contains(t.x) }
}

extension PlazaRace {
    static let blackoutTime = 3000, blackoutReach = 3   // ms; tiles around my tile that stay clear
}

/// What the items do across PCs: whom they aim at on my screen (S6), who a blackout darkens, and the swap's two messages (S2–S5).
enum PlazaRaceItems {
    /// What Z does with an item. `now`: shield or sprint, on me alone.
    enum Use: Equatable { case now, send(PlazaRaceSignal), keep }

    /// What Z does with `item` on my screen. `me`: my tile (`runner.tile`). Aims as S6; a roll sends `me`.
    static func use(_ item: PlazaRaceItem, game: String, round: Int, me: TilePoint, field: PlazaRaceField) -> Use {
        func send(_ action: PlazaRaceSignal.Action, target: String? = nil, targets: [String]? = nil, tile: TilePoint) -> Use {
            .send(PlazaRaceSignal(game: game, round: round, action: action, target: target, direction: nil, tiles: nil, tile: tile, targets: targets))
        }
        let ahead = field.rivals.filter { $0.finishMs == nil && !$0.away && $0.tile.y < me.y }
        switch item {
        case .shield, .sprint:
            return .now
        case .roll:
            return send(.roll, tile: me)
        case .swap:
            guard let r = ahead.min(by: nearer),
                  !r.protected, !r.shielded else { return .keep }
            return send(.swap, target: r.id, tile: me)
        case .bomb:
            guard let r = ahead.min(by: { ($0.tile.y, $0.id) < ($1.tile.y, $1.id) }) else { return .keep }
            return send(.bomb, tile: r.tile)
        case .blackout:
            let ids = ahead.filter { !$0.protected && !$0.shielded }.map(\.id).sorted()
            return ids.isEmpty ? .keep : send(.blackout, targets: ids, tile: me)
        }
    }

    /// The nearer of two runners ahead: the larger row, then the smaller id.
    private static func nearer(_ a: PlazaRaceField.Rival, _ b: PlazaRaceField.Rival) -> Bool {
        a.tile.y != b.tile.y ? a.tile.y > b.tile.y : a.id < b.id
    }

    /// A teammate's blackout darkens me when it names `me`, I have started and not finished, and I am not immune.
    static func darkens(_ s: PlazaRaceSignal, me: String, runner: PlazaRaceRunner, ms: Int) -> Bool {
        s.action == .blackout && s.targets?.contains(me) == true && ms >= 0 && runner.finishedAt == nil && !runner.isImmune(at: ms)
    }

    /// A swap aimed at me, when I can (started, not finished, not immune; a hold counts): the answer (swapReply to `sender`, my tile
    /// before moving), and I am moved to `s.tile` with protection (S3). nil: I cannot, and nothing changes.
    static func answer(_ s: PlazaRaceSignal, from sender: String, by runner: inout PlazaRaceRunner, ms: Int) -> PlazaRaceSignal? {
        guard s.action == .swap, ms >= 0, runner.finishedAt == nil, !runner.isImmune(at: ms) else { return nil }
        let reply = PlazaRaceSignal(game: s.game, round: s.round, action: .swapReply, target: sender, direction: nil, tiles: nil,
                                    tile: runner.bodyTile)
        runner.moved(to: s.tile, protected: true, at: ms)
        return reply
    }

    /// An answer to my swap, taken when `sender` is in `bag.asked` and I have not finished: `sender` leaves `asked`, I am moved to
    /// `s.tile` without protection, and a held swap is spent. It moves me even while shielded: the answer is to my own request (S5).
    /// False: ignored, nothing changes.
    static func take(_ s: PlazaRaceSignal, from sender: String, by runner: inout PlazaRaceRunner, bag: inout PlazaRaceBag, ms: Int) -> Bool {
        guard s.action == .swapReply, runner.finishedAt == nil, bag.asked.contains(sender) else { return false }
        bag.asked.remove(sender)
        runner.moved(to: s.tile, protected: false, at: ms)
        if bag.held == .swap { bag.held = nil }
        return true
    }
}
