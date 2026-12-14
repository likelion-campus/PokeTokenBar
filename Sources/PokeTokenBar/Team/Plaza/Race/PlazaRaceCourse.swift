import Foundation

/// One race course: values only, made from the seed alone so every PC builds the same one.
/// Integer arithmetic only (`PlazaSplitMix64`), so the Mac and Windows agree.
struct PlazaRaceCourse: Equatable, Sendable {
    enum Floor: CaseIterable, Sendable { case grass, dirt, stone, brick, ice, water }
    enum Obstacle: Sendable { case hedge, rock, log, cannon, pit, gate, bridge }
    struct Section: Equatable, Sendable { var floor: Floor; var obstacles: [Obstacle]; var rows: Range<Int> }
    struct Cannon: Equatable, Sendable { var tile: TilePoint; var direction: PlazaDirection; var phase: Int }  // ms, 0..<2000
    struct Gate: Equatable, Sendable { var row: Int; var phase: Int; var openings: [Set<Int>] }                // 8 entries, doors 0...2
    struct LogHill: Equatable, Sendable { var rows: Range<Int>; var phase: Int; var gaps: [Int] }              // 8 entries, each 0, 3, 6 or 9
    struct Bridge: Equatable, Sendable { var rows: Range<Int>; var wood: Int; var stone: Int }                 // stone covers stone..<stone + 3

    var sections: [Section]                          // top first
    var rows: Int
    var hedges: Set<TilePoint> = [], rocks: Set<TilePoint> = [], pits: Set<TilePoint> = []  // pits: every tile of every 2×2 pit
    var cannons: [Cannon] = [], gates: [Gate] = [], logHills: [LogHill] = [], bridges: [Bridge] = []
    var flagBands: [Range<Int>]                      // one below each section, top first
    var boxRows: [Int]                               // the middle row of every band but the last
    var startRow: Int                                // the first row of the start zone

    /// What each floor may carry, in the order a section draws two of them. Ice always has both; water always its bridges.
    private static let allowed: [Floor: [Obstacle]] = [
        .grass: [.hedge, .rock, .log, .gate, .cannon], .dirt: [.log, .pit, .cannon, .hedge],
        .stone: [.cannon, .pit, .log, .gate, .rock], .brick: [.pit, .cannon, .gate, .log],
        .ice: [.rock, .cannon], .water: [.bridge],
    ]

    /// The same obstacle-free layout for any floors: finish, then each section with its flag band, then the start.
    private static func layout(floors: [Floor], bridge: (Range<Int>) -> Bridge) -> PlazaRaceCourse {
        var y = PlazaRace.finishRows
        var sections: [Section] = [], bands: [Range<Int>] = [], bridges: [Bridge] = []
        for f in floors {
            let r = y..<y + (f == .water ? PlazaRace.waterRows : PlazaRace.sectionRows)
            sections.append(Section(floor: f, obstacles: f == .water ? [.bridge] : [], rows: r))
            if f == .water { bridges += [bridge(r.lowerBound..<r.lowerBound + 4), bridge(r.lowerBound + 7..<r.upperBound)] }
            y = r.upperBound
            bands.append(y..<y + PlazaRace.flagRows)
            y += PlazaRace.flagRows
        }
        var c = PlazaRaceCourse(sections: sections, rows: y + PlazaRace.startRows, flagBands: bands,
                                boxRows: bands.dropLast().map { $0.lowerBound + 1 }, startRow: y)
        c.bridges = bridges
        return c
    }

    /// The layout with no obstacles: the way out when no random course could be finished.
    static func bare(floors: [Floor]) -> PlazaRaceCourse {
        layout(floors: floors) { Bridge(rows: $0, wood: 2, stone: 5) }
    }

    static func make(seed: UInt64, round: Int) -> PlazaRaceCourse {
        var g = PlazaSplitMix64(seed: seed ^ (UInt64(truncatingIfNeeded: round) &* 0x9E37_79B9_7F4A_7C15) ^ 0x5241_4345)
        var floors: [Floor] = []
        for _ in 0..<PlazaRace.maxTries {
            let (c, built) = generate(&g)
            if built, c.isRunnable { return c }
            floors = c.sections.map(\.floor)
        }
        return bare(floors: floors)
    }

    static func draw(_ n: Int, _ g: inout PlazaSplitMix64) -> Int { Int(g.next() % UInt64(n)) }

    /// `count` distinct values of 0..<total.
    private static func distinct(_ count: Int, of total: Int, _ g: inout PlazaSplitMix64) -> [Int] {
        var pool = Array(0..<total)
        for i in 0..<count { pool.swapAt(i, i + draw(total - i, &g)) }
        return Array(pool.prefix(count))
    }

    /// `built` is false when an ice section's maze ran out of budget: that try is lost like an unrunnable course.
    private static func generate(_ g: inout PlazaSplitMix64) -> (course: PlazaRaceCourse, built: Bool) {
        // One floor per section: never the previous one, each at most twice.
        var floors: [Floor] = [], counts: [Floor: Int] = [:]
        for _ in 0..<PlazaRace.sections {
            let choices = Floor.allCases.filter { $0 != floors.last && counts[$0, default: 0] < 2 }
            let f = choices[draw(choices.count, &g)]
            floors.append(f); counts[f, default: 0] += 1
        }
        var c = layout(floors: floors) { rows in
            let p = distinct(2, of: 3, &g).map { [1, 5, 9][$0] }
            return Bridge(rows: rows, wood: p[0] + 1, stone: p[1])
        }
        var built = true
        for i in c.sections.indices where c.sections[i].floor != .water { built = c.fill(section: i, &g) && built }
        return (c, built)
    }

    /// Picks the section's two obstacles and puts them on its four slots (rows +1, +4, +7, +10).
    /// An ice section's rocks come from the maze afterwards; false when the maze could not be built.
    private mutating func fill(section i: Int, _ g: inout PlazaSplitMix64) -> Bool {
        let r = sections[i].rows, list = Self.allowed[sections[i].floor]!
        let pair = sections[i].floor == .ice ? [0, 1] : Self.distinct(2, of: list.count, &g)
        let kinds = pair.map { list[$0] }
        sections[i].obstacles = kinds
        // Which obstacle each slot holds (nil: empty). Both are used; a gate at most once and never in the last slot (its wall would hide the flags); a log hill takes no slots.
        var slots = [Obstacle?](repeating: nil, count: 4)
        if let other = kinds.first(where: { $0 != .log }), kinds.contains(.log) {
            for s in Self.distinct(other == .gate ? 1 : 2 + Self.draw(2, &g), of: other == .gate ? 3 : 4, &g) { slots[s] = other }
            logHills.append(LogHill(rows: r, phase: Self.draw(3000, &g), gaps: (0..<8).map { _ in 3 * Self.draw(4, &g) }))
        } else if kinds.contains(.gate) {
            let gate = Self.draw(3, &g), rest = kinds.first { $0 != .gate }!
            slots = (0..<4).map { $0 == gate ? .gate : rest }
        } else {
            let two = Self.distinct(2, of: 4, &g)
            slots = (0..<4).map { _ in kinds[Self.draw(2, &g)] }
            slots[two[0]] = kinds[0]; slots[two[1]] = kinds[1]
        }
        var fromRight = Self.draw(2, &g) == 0   // cannons alternate sides within a section
        for (k, kind) in slots.enumerated() {
            guard let kind else { continue }
            let y = r.lowerBound + 1 + 3 * k
            switch kind {
            case .hedge:
                let a = Self.draw(6, &g), b = 7 + Self.draw(6, &g)
                for x in 0..<PlazaRace.columns where ![a, a + 1, b, b + 1].contains(x) { hedges.insert(TilePoint(x: x, y: y)) }
            case .rock:
                if sections[i].floor != .ice { placeRocks(rows: [y, y + 1], &g) }
            case .pit:
                for lane in Self.distinct(2 + Self.draw(3, &g), of: 7, &g) {
                    for dy in 0...1 { for dx in 0...1 { pits.insert(TilePoint(x: 2 * lane + dx, y: y + dy)) } }
                }
            case .cannon:
                let x = fromRight ? PlazaRace.columns - 1 : 0
                cannons.append(Cannon(tile: TilePoint(x: x, y: y + 1), direction: fromRight ? .left : .right, phase: Self.draw(2000, &g)))
                fromRight.toggle()
            case .gate:
                let doors: [Set<Int>] = [[0], [1], [2], [0, 1], [0, 2], [1, 2]]
                gates.append(Gate(row: y + 2, phase: Self.draw(2500, &g), openings: (0..<8).map { _ in doors[Self.draw(6, &g)] }))
            case .log, .bridge:
                break
            }
        }
        guard sections[i].floor == .ice else { return true }
        guard let maze = PlazaRaceIceMaze.rocks(rows: r, cannons: cannons.map(\.tile).filter { r.contains($0.y) }, &g) else { return false }
        rocks.formUnion(maze)
        return true
    }

    /// 2–4 rocks in distinct columns, each on one of `rows`.
    private mutating func placeRocks(rows: [Int], _ g: inout PlazaSplitMix64) {
        for x in Self.distinct(2 + Self.draw(3, &g), of: PlazaRace.columns, &g) {
            rocks.insert(TilePoint(x: x, y: rows[Self.draw(rows.count, &g)]))
        }
    }

    // MARK: queries

    /// Grass outside sections and on a water section's island.
    func floor(at p: TilePoint) -> Floor {
        guard let s = sections.first(where: { $0.rows.contains(p.y) }) else { return .grass }
        if s.floor == .water, (4..<7).contains(p.y - s.rows.lowerBound) { return .grass }
        return s.floor
    }

    func isDeck(_ p: TilePoint) -> Bool {
        bridges.contains { $0.rows.contains(p.y) && (p.x == $0.wood || ($0.stone..<$0.stone + 3).contains(p.x)) }
    }

    /// A pit, or water with no deck: swum through.
    func isSoft(_ p: TilePoint) -> Bool { pits.contains(p) || (floor(at: p) == .water && !isDeck(p)) }

    /// Off the lane, hedge, rock, cannon, a gate's wall; a door never.
    func blocks(_ p: TilePoint) -> Bool {
        if p.x < 0 || p.x >= PlazaRace.columns || p.y < 0 || p.y >= rows { return true }
        if hedges.contains(p) || rocks.contains(p) || cannons.contains(where: { $0.tile == p }) { return true }
        return gates.contains { $0.row == p.y } && !(0...2).contains { Self.doorColumns($0).contains(p.x) }
    }

    /// The first column of each log in a wave whose five-column gap starts at `gap` (0, 3, 6 or 9): three-wide logs back to back on both sides.
    static func logColumns(gap: Int) -> [Int] {
        Array(stride(from: 0, to: gap, by: PlazaRace.logWidth)) + Array(stride(from: gap + PlazaRace.logGap, to: PlazaRace.columns, by: PlazaRace.logWidth))
    }

    static func doorColumns(_ door: Int) -> ClosedRange<Int> { [1...3, 6...8, 10...12][door] }
}
