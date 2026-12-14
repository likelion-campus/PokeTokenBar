import Foundation

extension PlazaRaceCourse {
    /// Whether every runner can still finish. From any tile of the start row, over the tiles a runner can stop on
    /// (water, pits and doors are passable; logs, balls and doors' timing are ignored), the finish line must be reached
    /// and every resting tile below it must be able to reach it again (`finishable`). So must every open ice tile below it, walkable or not. Ice makes this a real check: a slide
    /// cannot be undone, so a runner can end up in a pocket. Index arrays (row * columns + column) keep 2,000 courses fast.
    var isRunnable: Bool {
        let (w, n, stop, blocked, ice) = moveTable()
        let (good, out) = canFinish(w, n, stop, blocked)
        var seen = [Bool](repeating: false, count: n)
        var queue: [Int] = []
        for x in 0..<w { seen[startRow * w + x] = true; queue.append(startRow * w + x) }
        var head = 0
        while head < queue.count {
            let i = queue[head]; head += 1
            if !good[i] { return false }
            if i / w <= PlazaRace.finishLine { continue }
            for k in 0..<4 {
                let j = out[i * 4 + k]
                guard j >= 0, !seen[j] else { continue }
                seen[j] = true; queue.append(j)
            }
        }
        // Knocks, rivals and swaps can leave a runner on any open ice tile, not only the ones it can walk to.
        for i in 0..<n where i / w > PlazaRace.finishLine && ice[i] && !blocked[i] && !good[i] { return false }
        return true
    }

    /// Every tile a runner can stop on from which the finish line can be reached, under `isRunnable`'s move rules.
    /// Computed once per course by its user.
    func finishable() -> Set<TilePoint> {
        let (w, n, stop, blocked, _) = moveTable()
        let good = canFinish(w, n, stop, blocked).good
        return Set((0..<n).filter { good[$0] }.map { TilePoint(x: $0 % w, y: $0 / w) }.filter { !blocks($0) })
    }

    private static let dx = [0, 0, -1, 1], dy = [-1, 1, 0, 0]

    /// The one reverse search both read: per tile index, whether the finish line can be reached from it, and every tile's four moves. Seeds are the
    /// open tiles on or above the finish line; every tile below it has its moves as edges.
    private func canFinish(_ w: Int, _ n: Int, _ stop: (Int, Int, Int, Int) -> Int?, _ blocked: [Bool]) -> (good: [Bool], out: [Int]) {
        var out = [Int](repeating: -1, count: n * 4)
        var edgeFrom: [Int] = [], edgeNext: [Int] = []
        var edgeHead = [Int](repeating: -1, count: n)
        // Moves out of a blocked tile matter only on the start row (a runner is placed there).
        for i in 0..<n where i / w > PlazaRace.finishLine && (!blocked[i] || i / w >= startRow) {
            for k in 0..<4 {
                guard let j = stop(i % w, i / w, Self.dx[k], Self.dy[k]) else { continue }
                out[i * 4 + k] = j
                edgeNext.append(edgeHead[j]); edgeFrom.append(i); edgeHead[j] = edgeFrom.count - 1
            }
        }
        var good = [Bool](repeating: false, count: n)
        var back: [Int] = []
        for i in 0..<n where i / w <= PlazaRace.finishLine && !blocked[i] { good[i] = true; back.append(i) }
        var at = 0
        while at < back.count {
            var e = edgeHead[back[at]]; at += 1
            while e != -1 {
                let f = edgeFrom[e]
                if !good[f] { good[f] = true; back.append(f) }
                e = edgeNext[e]
            }
        }
        return (good, out)
    }

    /// The tile a move ends on, as `isRunnable` and `finishable` both read it: grid width, tile count, and
    /// `stop(x, y, dx, dy)` (an index, row * width + column, or nil when the first step is blocked).
    private func moveTable() -> (w: Int, n: Int, stop: (Int, Int, Int, Int) -> Int?, blocked: [Bool], ice: [Bool]) {
        let w = PlazaRace.columns, n = rows * w
        var blocked = [Bool](repeating: true, count: n), ice = [Bool](repeating: false, count: n)
        for y in 0..<rows {
            for x in 0..<w {
                let p = TilePoint(x: x, y: y)
                blocked[y * w + x] = blocks(p)
                ice[y * w + x] = floor(at: p) == .ice
            }
        }
        // The tile a move from (x, y) ends on, or nil when the first step is blocked. On ice it goes on until the next
        // tile is blocked or not ice, and ends on that first non-ice tile.
        func stop(_ x: Int, _ y: Int, _ dx: Int, _ dy: Int) -> Int? {
            func open(_ x: Int, _ y: Int) -> Bool { x >= 0 && x < w && y >= 0 && y < rows && !blocked[y * w + x] }
            var cx = x + dx, cy = y + dy
            guard open(cx, cy) else { return nil }
            while ice[cy * w + cx], open(cx + dx, cy + dy) { cx += dx; cy += dy }
            return cy * w + cx
        }
        return (w, n, stop, blocked, ice)
    }
}
