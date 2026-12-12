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
