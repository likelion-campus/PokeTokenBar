import Foundation

/// The race's ice section as a sliding maze: rocks that make the shortest way out take 5 to 7 slides.
/// Integer arithmetic and the course's own generator only, so the Mac and Windows build the same ice.
enum PlazaRaceIceMaze {
    static let fewestSlides = 5, mostSlides = 7, fewestRocks = 20, mostRocks = 34, budget = 200

    private static let iceRows = PlazaRace.sectionRows
    private static let directions = [(0, -1), (0, 1), (-1, 0), (1, 0)]   // up, down, left, right

    /// Where the slide from `(x, y)` going `(dx, dy)` ends, or nil when the first step is blocked.
    /// Row -1 and row `rows` are the open, non-ice bands above and below.
    private static func slideEnd(x: Int, y: Int, dx: Int, dy: Int, rows: Int, blocked: [Bool]) -> (x: Int, y: Int)? {
        func open(_ x: Int, _ y: Int) -> Bool {
            guard x >= 0, x < PlazaRace.columns, y >= -1, y <= rows else { return false }
            return y < 0 || y >= rows || !blocked[y * PlazaRace.columns + x]
        }
        var cx = x, cy = y
        guard open(cx + dx, cy + dy) else { return nil }
        cx += dx; cy += dy
        while cy >= 0, cy < rows, open(cx + dx, cy + dy) { cx += dx; cy += dy }
        return (cx, cy)
    }

    /// The shortest way out of a section's local grid (row-major, `PlazaRace.columns` wide, `rows` tall), or nil when
    /// there is none, it takes more than `mostSlides`, or some open tile cannot get out.
    static func slides(rows: Int, blocked: [Bool]) -> (count: Int, path: [TilePoint])? {
        let w = PlazaRace.columns, n = w * rows
        // end[t * 4 + d]: the tile index a slide ends on, -1 for "out" (row -1 or row rows), -2 for no move.
        var end = [Int](repeating: -2, count: n * 4)
        var exitX = [Int](repeating: 0, count: n * 4)   // the column a slide that ends on row -1 leaves by
        var leavesUp = [Bool](repeating: false, count: n * 4)
        for t in 0..<n where !blocked[t] {
            for (d, v) in directions.enumerated() {
                guard let e = slideEnd(x: t % w, y: t / w, dx: v.0, dy: v.1, rows: rows, blocked: blocked) else { continue }
                if e.y < 0 || e.y >= rows { end[t * 4 + d] = -1; exitX[t * 4 + d] = e.x; leavesUp[t * 4 + d] = e.y < 0 } else { end[t * 4 + d] = e.y * w + e.x }
            }
        }
        // Escape check: every open tile must have some way out (the band below counts).
        var reverse = [[Int]](repeating: [], count: n)
        var canLeave = [Bool](repeating: false, count: n)
        var queue: [Int] = []
        for t in 0..<n where !blocked[t] {
            for d in 0..<4 {
                let e = end[t * 4 + d]
                if e == -1 { if !canLeave[t] { canLeave[t] = true; queue.append(t) } } else if e >= 0 { reverse[e].append(t) }
            }
        }
        var head = 0
        while head < queue.count {
            let t = queue[head]; head += 1
            for s in reverse[t] where !canLeave[s] { canLeave[s] = true; queue.append(s) }
        }
        for t in 0..<n where !blocked[t] && !canLeave[t] { return nil }

        // Breadth-first from the entries (the step onto the ice is the first slide).
        var dist = [Int](repeating: 0, count: n), parent = [Int](repeating: -1, count: n), entryX = [Int](repeating: 0, count: n)
        var order: [Int] = []
        func path(to t: Int, exit: TilePoint) -> [TilePoint] {
            var tiles: [Int] = [], cur = t
            while cur >= 0 { tiles.append(cur); cur = parent[cur] }
            var out = [TilePoint(x: entryX[t], y: rows)]
            for c in tiles.reversed() { out.append(TilePoint(x: c % w, y: c / w)) }
            out.append(exit)
            return out
        }
        for x in 0..<w {
            guard let e = slideEnd(x: x, y: rows, dx: 0, dy: -1, rows: rows, blocked: blocked) else { continue }
            if e.y < 0 { return finish(1, [TilePoint(x: x, y: rows), TilePoint(x: e.x, y: -1)]) }
            if e.y >= rows { continue }
            let t = e.y * w + e.x
            if dist[t] == 0 { dist[t] = 1; entryX[t] = x; order.append(t) }
        }
        head = 0
        while head < order.count {
            let t = order[head]; head += 1
            for d in 0..<4 {
                let e = end[t * 4 + d]
                if e == -2 { continue }
                if e == -1 {
                    guard leavesUp[t * 4 + d] else { continue }
                    return finish(dist[t] + 1, path(to: t, exit: TilePoint(x: exitX[t * 4 + d], y: -1)))
                }
                if dist[e] == 0 { dist[e] = dist[t] + 1; parent[e] = t; entryX[e] = entryX[t]; order.append(e) }
            }
        }
        return nil
    }

    private static func finish(_ count: Int, _ path: [TilePoint]) -> (count: Int, path: [TilePoint])? {
        count > mostSlides ? nil : (count, path)
    }

    /// The rocks of an ice section on `rows`, in course coordinates and row-major order, or nil when the budget runs out.
    /// `cannons` are the section's cannon tiles; they are blocked, and no rock goes on their rows.
    static func rocks(rows: Range<Int>, cannons: [TilePoint], _ g: inout PlazaSplitMix64) -> [TilePoint]? {
        let w = PlazaRace.columns, h = rows.count
        var blocked = [Bool](repeating: false, count: w * h), isRock = blocked
        var cannonRows = Set<Int>()
        for c in cannons where rows.contains(c.y) {
            blocked[(c.y - rows.lowerBound) * w + c.x] = true
            cannonRows.insert(c.y - rows.lowerBound)
        }
        let free = (0..<w * h).filter { !cannonRows.contains($0 / w) }
        guard var best = slides(rows: h, blocked: blocked) else { return nil }
        var rockCount = 0
        func rocksRowMajor() -> [Int] { (0..<w * h).filter { isRock[$0] } }
        func toggle(_ t: Int, _ on: Bool) { blocked[t] = on; isRock[t] = on; rockCount += on ? 1 : -1 }
        func removeOne() {
            let list = rocksRowMajor(), r = list[PlazaRaceCourse.draw(rockCount, &g)]
            toggle(r, false)
            if let s = slides(rows: h, blocked: blocked) { best = s } else { toggle(r, true) }
        }
        for _ in 0..<budget {
            if best.count >= fewestSlides {
                if rockCount >= fewestRocks {
                    return rocksRowMajor().map { TilePoint(x: $0 % w, y: rows.lowerBound + $0 / w) }
                }
                let c = free[PlazaRaceCourse.draw(free.count, &g)]
                if !isRock[c] {
                    toggle(c, true)
                    if let s = slides(rows: h, blocked: blocked), s.count >= fewestSlides { best = s } else { toggle(c, false) }
                }
                continue
            }
            var candidates: [Int] = []
            for (a, b) in zip(best.path, best.path.dropFirst()) {
                let sx = (b.x - a.x).signum(), sy = (b.y - a.y).signum()
                var x = a.x + sx, y = a.y + sy
                while (x, y) != (b.x, b.y) {
                    if y >= 0, y < h, !cannonRows.contains(y) { candidates.append(y * w + x) }
                    x += sx; y += sy
                }
            }
            if candidates.isEmpty || rockCount >= mostRocks {
                if rockCount > 0 { removeOne() }
                continue
            }
            let c = candidates[PlazaRaceCourse.draw(candidates.count, &g)]
            toggle(c, true)
            if let s = slides(rows: h, blocked: blocked), s.count >= best.count { best = s; continue }
            toggle(c, false)
            if rockCount > 0, PlazaRaceCourse.draw(4, &g) == 0 { removeOne() }
        }
        return nil
    }
}
