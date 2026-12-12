import Foundation

extension PlazaRaceCourse {
    /// Whether every runner can still finish. From any tile of the start row, over the tiles a runner can stop on
    /// (water, pits and doors are passable; logs, balls and doors' timing are ignored), the finish line must be reached
    /// and every resting tile below it must be able to reach it again. Ice makes this a real check: a slide cannot be
    /// undone, so a runner can end up in a pocket. Index arrays (row * columns + column) keep 2,000 courses fast.
    var isRunnable: Bool {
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
        let moves = [(0, -1), (0, 1), (-1, 0), (1, 0)]
        var seen = [Bool](repeating: false, count: n)
        var queue: [Int] = []
        for x in 0..<w { seen[startRow * w + x] = true; queue.append(startRow * w + x) }
        var edgeFrom: [Int] = [], edgeNext: [Int] = []
        var edgeHead = [Int](repeating: -1, count: n)
        var head = 0
        while head < queue.count {
            let i = queue[head]; head += 1
            if i / w <= PlazaRace.finishLine { continue }
            for (dx, dy) in moves {
                guard let j = stop(i % w, i / w, dx, dy) else { continue }
                edgeNext.append(edgeHead[j]); edgeFrom.append(i); edgeHead[j] = edgeFrom.count - 1
                if !seen[j] { seen[j] = true; queue.append(j) }
            }
        }
        // Reverse search from every reached finished tile: who can still get there?
        var good = [Bool](repeating: false, count: n)
        var back = queue.filter { $0 / w <= PlazaRace.finishLine }
        if back.isEmpty { return false }
        for i in back { good[i] = true }
        var at = 0
        while at < back.count {
            var e = edgeHead[back[at]]; at += 1
            while e != -1 {
                let f = edgeFrom[e]
                if !good[f] { good[f] = true; back.append(f) }
                e = edgeNext[e]
            }
        }
        return queue.allSatisfy { good[$0] }
    }
}
