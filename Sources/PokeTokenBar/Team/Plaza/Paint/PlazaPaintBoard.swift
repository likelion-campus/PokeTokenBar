import Foundation

/// One seat's numbered batch of stepped-on cells.
struct PlazaPaintBatch: Equatable, Sendable {
    var seq: Int          // this seat's batch number, from 1
    var cells: [Int]      // in the order they were stepped on
    var again = false     // a resend: it fills empty cells only
}

/// The map every PC keeps. Batches of one seat apply strictly in order (`have + 1`); the dealer's full map
/// replaces the board and the batches it did not include are replayed. Integers only; seats and batches are
/// always visited in ascending order.
struct PlazaPaintBoard: Equatable, Sendable {
    static let unpainted: UInt8 = 255
    static let keepLimit = 64                       // waiting batches kept per seat

    private struct Kept: Equatable, Sendable {
        var batch: PlazaPaintBatch
        var missed = 0                              // full maps in a row that did not include it
    }

    let players: Int
    private(set) var owners: [UInt8]                // cellCount entries
    private(set) var have: [Int]                    // by seat: the last batch applied in order; 0 at the start
    private(set) var mapSeq: Int                    // the last full map applied or sent; 0 at the start
    private var kept: [[Int: Kept]]                 // by seat, by seq

    init(players: Int) {
        let n = max(players, 0)
        self.players = n
        owners = [UInt8](repeating: Self.unpainted, count: PlazaPaint.cellCount)
        have = [Int](repeating: 0, count: n)
        mapSeq = 0
        kept = [[Int: Kept]](repeating: [:], count: n)
    }

    /// One cell stepped on by `seat`, now. True when the owner changed.
    @discardableResult
    mutating func stamp(seat: Int, cell: Int, again: Bool = false) -> Bool {
        guard seat >= 0, seat < players, cell >= 0, cell < PlazaPaint.cellCount, PlazaPaint.paintable[cell] else { return false }
        let current = owners[cell]
        if current != Self.unpainted {
            if again { return false }
            if PlazaPaint.side(seat: Int(current), players: players) == PlazaPaint.side(seat: seat, players: players) { return false }
        }
        owners[cell] = UInt8(seat)
        return true
    }

    /// A batch of `seat`. The next one in order (have + 1) is applied, with any kept ones that now follow it.
    /// A later one is kept. Anything else is dropped. True when owners changed.
    @discardableResult
    mutating func hear(seat: Int, _ batch: PlazaPaintBatch) -> Bool {
        guard seat >= 0, seat < players, batch.seq > have[seat], batch.seq <= PlazaPaint.maxSeq else { return false }
        if batch.seq > have[seat] + 1 {
            guard batch.seq <= have[seat] + Self.keepLimit else { return false }
            if kept[seat][batch.seq] == nil { kept[seat][batch.seq] = Kept(batch: clipped(batch)) }
            trim(seat: seat)
            return false
        }
        kept[seat][batch.seq] = Kept(batch: clipped(batch))
        let changed = replay(seat: seat)
        trim(seat: seat)
        return changed
    }

    /// Records a batch of my own whose cells were already stamped one by one: `have[seat]` becomes its number
    /// and it is kept for replay.
    mutating func keepOwn(seat: Int, _ batch: PlazaPaintBatch) {
        guard seat >= 0, seat < players, batch.seq >= 1, batch.seq <= PlazaPaint.maxSeq else { return }
        have[seat] = max(have[seat], batch.seq)
        kept[seat][batch.seq] = Kept(batch: clipped(batch))
        trim(seat: seat)
    }

    /// A full map: the owners are replaced, `have` becomes `included`, and the kept batches after it are
    /// replayed in order. A map of the wrong shape is ignored. The board does not order maps: the caller applies
    /// a map only when it is newer (or comes from a new dealer), and applying the same map twice counts as two
    /// misses for a kept batch.
    mutating func apply(owners map: [UInt8], included: [Int], seq: Int) {
        guard map.count == PlazaPaint.cellCount, included.count == players else { return }
        owners = (0..<PlazaPaint.cellCount).map { c in
            let o = map[c]
            return PlazaPaint.paintable[c] && Int(o) < players ? o : Self.unpainted
        }
        mapSeq = seq
        for seat in 0..<players {
            let upto = min(max(included[seat], 0), PlazaPaint.maxSeq)
            have[seat] = upto
            var next: [Int: Kept] = [:]
            for (s, var k) in kept[seat] where s > upto {
                k.missed += 1
                if k.missed < 2 { next[s] = k }
            }
            kept[seat] = next
            replay(seat: seat)
        }
    }

    /// The dealer numbers the map it is about to send, and forgets the kept batches that map includes
    /// (those at or below `have`).
    mutating func nextMapSeq() -> Int {
        mapSeq += 1
        for seat in 0..<players { kept[seat] = kept[seat].filter { $0.key > have[seat] } }
        return mapSeq
    }

    /// Cells by owner seat.
    var counts: [Int] {
        var result = [Int](repeating: 0, count: players)
        for o in owners where o != Self.unpainted && Int(o) < players { result[Int(o)] += 1 }
        return result
    }

    private func clipped(_ b: PlazaPaintBatch) -> PlazaPaintBatch {
        var c = b
        if c.cells.count > PlazaPaint.maxStepCells { c.cells = Array(c.cells.prefix(PlazaPaint.maxStepCells)) }
        return c
    }

    /// Applies kept batches while the numbers are contiguous from `have + 1`.
    @discardableResult
    private mutating func replay(seat: Int) -> Bool {
        var changed = false
        while let k = kept[seat][have[seat] + 1] {
            for c in k.batch.cells where stamp(seat: seat, cell: c, again: k.batch.again) { changed = true }
            have[seat] += 1
        }
        return changed
    }

    /// At most `keepLimit` per seat; the oldest goes first.
    private mutating func trim(seat: Int) {
        while kept[seat].count > Self.keepLimit, let oldest = kept[seat].keys.min() { kept[seat][oldest] = nil }
    }
}
