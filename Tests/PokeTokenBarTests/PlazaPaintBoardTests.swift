import XCTest
@testable import PokeTokenBar

final class PlazaPaintBoardTests: XCTestCase {
    private func paintableCells(_ n: Int) -> [Int] {
        Array((0..<PlazaPaint.cellCount).filter { PlazaPaint.paintable[$0] }.prefix(n))
    }

    private func batch(_ seq: Int, _ cells: [Int], again: Bool = false) -> PlazaPaintBatch {
        PlazaPaintBatch(seq: seq, cells: cells, again: again)
    }

    func testAStampTakesAnOpponentsCell() {
        var b = PlazaPaintBoard(players: 3)
        let c = paintableCells(1)[0]
        XCTAssertTrue(b.stamp(seat: 0, cell: c))
        XCTAssertTrue(b.stamp(seat: 1, cell: c))
        XCTAssertEqual(b.owners[c], 1)
        XCTAssertEqual(b.counts, [0, 1, 0])
    }

    func testATeammatesCellKeepsItsOwner() {
        var b = PlazaPaintBoard(players: 4)
        let c = paintableCells(1)[0]
        b.stamp(seat: 0, cell: c)
        XCTAssertFalse(b.stamp(seat: 1, cell: c))
        XCTAssertEqual(b.owners[c], 0)
        XCTAssertTrue(b.stamp(seat: 2, cell: c))
        XCTAssertEqual(b.owners[c], 2)
    }

    func testACellThatTakesNoPaintIsNeverOwned() {
        var b = PlazaPaintBoard(players: 2)
        let c = (0..<PlazaPaint.cellCount).first { !PlazaPaint.paintable[$0] }!
        XCTAssertFalse(b.stamp(seat: 0, cell: c))
        XCTAssertEqual(b.owners[c], PlazaPaintBoard.unpainted)
    }

    func testAnAgainStampFillsOnlyEmptyCells() {
        var b = PlazaPaintBoard(players: 3)
        let cs = paintableCells(2)
        b.stamp(seat: 1, cell: cs[0])
        b.stamp(seat: 0, cell: cs[0], again: true)
        b.stamp(seat: 0, cell: cs[1], again: true)
        XCTAssertEqual(b.owners[cs[0]], 1)
        XCTAssertEqual(b.owners[cs[1]], 0)
    }

    func testBatchesApplyInOrder() {
        var b = PlazaPaintBoard(players: 3)
        let a = paintableCells(1)[0]
        XCTAssertTrue(b.hear(seat: 0, batch(1, [a])))
        XCTAssertEqual(b.have[0], 1)
        XCTAssertEqual(b.owners[a], 0)
        XCTAssertFalse(b.hear(seat: 0, batch(1, [a])))
    }

    func testALaterBatchWaitsForTheGapAndThenApplies() {
        var b = PlazaPaintBoard(players: 3)
        let cs = paintableCells(2)
        XCTAssertFalse(b.hear(seat: 0, batch(2, [cs[1]])))
        XCTAssertEqual(b.owners[cs[1]], PlazaPaintBoard.unpainted)
        XCTAssertEqual(b.have[0], 0)
        XCTAssertTrue(b.hear(seat: 0, batch(1, [cs[0]])))
        XCTAssertEqual(b.owners[cs[0]], 0)
        XCTAssertEqual(b.owners[cs[1]], 0)
        XCTAssertEqual(b.have[0], 2)
    }

    func testAMapReplacesTheBoardAndReplaysWhatItLacks() {
        var b = PlazaPaintBoard(players: 3)
        let cs = paintableCells(3)
        b.hear(seat: 0, batch(1, [cs[0]]))
        b.hear(seat: 0, batch(2, [cs[1]]))
        var owners = [UInt8](repeating: PlazaPaintBoard.unpainted, count: PlazaPaint.cellCount)
        owners[cs[0]] = 0
        owners[cs[2]] = 1
        b.apply(owners: owners, included: [1, 4, 0], seq: 7)
        XCTAssertEqual(b.owners[cs[0]], 0)
        XCTAssertEqual(b.owners[cs[2]], 1)
        XCTAssertEqual(b.owners[cs[1]], 0)
        XCTAssertEqual(b.have, [2, 4, 0])
        XCTAssertEqual(b.mapSeq, 7)
    }

    func testAMapDropsWhatItAlreadyIncludes() {
        var b = PlazaPaintBoard(players: 3)
        let cs = paintableCells(2)
        b.hear(seat: 0, batch(1, [cs[0]]))
        b.hear(seat: 0, batch(2, [cs[1]]))
        b.apply(owners: [UInt8](repeating: PlazaPaintBoard.unpainted, count: PlazaPaint.cellCount), included: [2, 0, 0], seq: 1)
        XCTAssertFalse(b.hear(seat: 0, batch(2, [cs[1]])))
        XCTAssertEqual(b.owners[cs[1]], PlazaPaintBoard.unpainted)
    }

    func testAKeptBatchGoesAfterTwoMapsWithoutIt() {
        var b = PlazaPaintBoard(players: 3)
        let a = paintableCells(1)[0]
        let empty = [UInt8](repeating: PlazaPaintBoard.unpainted, count: PlazaPaint.cellCount)
        b.hear(seat: 0, batch(1, [a]))
        b.apply(owners: empty, included: [0, 0, 0], seq: 1)
        XCTAssertEqual(b.owners[a], 0)
        XCTAssertEqual(b.have[0], 1)
        b.apply(owners: empty, included: [0, 0, 0], seq: 2)
        XCTAssertEqual(b.owners[a], PlazaPaintBoard.unpainted)
        XCTAssertEqual(b.have[0], 0)
    }

    func testTheKeepLimitHolds() {
        var b = PlazaPaintBoard(players: 3)
        let cs = paintableCells(200)
        for s in 2...200 { b.hear(seat: 0, batch(s, [cs[s - 1]])) }
        XCTAssertEqual(b.have[0], 0)
        b.hear(seat: 0, batch(1, [cs[0]]))
        XCTAssertEqual(b.have[0], 64)
        XCTAssertEqual(b.owners[cs[63]], 0)
        XCTAssertEqual(b.owners[cs[64]], PlazaPaintBoard.unpainted)
    }

    func testBatchesInOrderKeepApplyingPastTheLimit() {
        var b = PlazaPaintBoard(players: 3)
        let cs = paintableCells(PlazaPaint.paintableCount)
        for s in 1...200 { b.hear(seat: 0, batch(s, [cs[(s - 1) % cs.count]])) }
        XCTAssertEqual(b.have[0], 200)
        XCTAssertEqual(b.owners[cs[199 % cs.count]], 0)
    }

    func testOwnBatchesReplayAfterAMap() {
        var b = PlazaPaintBoard(players: 3)
        let cs = paintableCells(2)
        b.stamp(seat: 0, cell: cs[0])
        b.stamp(seat: 0, cell: cs[1])
        b.keepOwn(seat: 0, batch(1, cs))
        XCTAssertEqual(b.have[0], 1)
        b.apply(owners: [UInt8](repeating: PlazaPaintBoard.unpainted, count: PlazaPaint.cellCount), included: [0, 0, 0], seq: 1)
        XCTAssertEqual(b.owners[cs[0]], 0)
        XCTAssertEqual(b.owners[cs[1]], 0)
    }

    func testAnyArrivalOrderEndsAtTheSameBoardAfterTheDealersMap() {
        var rng = PlazaSplitMix64(seed: 0xA11CE)
        let cells = paintableCells(PlazaPaint.paintableCount)
        for _ in 0..<200 {
            var dealer = PlazaPaintBoard(players: 3)
            var other = PlazaPaintBoard(players: 3)
            var all: [(Int, PlazaPaintBatch)] = []
            for seat in 0..<3 {
                for s in 1...(1 + Int(rng.next() % 6)) {
                    let cs = (0..<(1 + Int(rng.next() % 5))).map { _ in cells[Int(rng.next() % UInt64(cells.count))] }
                    all.append((seat, batch(s, cs)))
                }
            }
            for (seat, bt) in all { dealer.hear(seat: seat, bt) }
            var shuffled = all
            for i in stride(from: shuffled.count - 1, to: 0, by: -1) { shuffled.swapAt(i, Int(rng.next() % UInt64(i + 1))) }
            for (seat, bt) in shuffled where rng.next() % 4 != 0 { other.hear(seat: seat, bt) }
            let seq = dealer.nextMapSeq()
            other.apply(owners: dealer.owners, included: dealer.have, seq: seq)
            XCTAssertEqual(other.owners, dealer.owners)
            XCTAssertEqual(other.have, dealer.have)
        }
    }

    func testTheOldestKeptBatchesAreForgotten() {
        var b = PlazaPaintBoard(players: 3)
        let cs = paintableCells(PlazaPaint.paintableCount)
        for s in 1...200 { b.hear(seat: 0, batch(s, [cs[(s - 1) % cs.count]])) }
        XCTAssertEqual(b.have[0], 200)
        // Only the newest 64 stay kept (137...200); 1...136 are forgotten, so nothing is contiguous from 1.
        b.apply(owners: [UInt8](repeating: PlazaPaintBoard.unpainted, count: PlazaPaint.cellCount), included: [0, 0, 0], seq: 1)
        XCTAssertEqual(b.have[0], 0)
        XCTAssertEqual(b.counts, [0, 0, 0])
    }

    func testAgainBatchesStayAgainWhenHeardAndWhenReplayed() {
        var b = PlazaPaintBoard(players: 3)
        let c = paintableCells(1)[0]
        b.stamp(seat: 1, cell: c)
        XCTAssertFalse(b.hear(seat: 0, batch(1, [c], again: true)))
        XCTAssertEqual(b.owners[c], 1)
        var map = [UInt8](repeating: PlazaPaintBoard.unpainted, count: PlazaPaint.cellCount)
        map[c] = 1
        b.apply(owners: map, included: [0, 0, 0], seq: 1)
        XCTAssertEqual(b.have[0], 1)
        XCTAssertEqual(b.owners[c], 1)
    }

    func testAMapThatLacksBatchesIsCompletedByReplayAndThenByResends() {
        var rng = PlazaSplitMix64(seed: 0xBEEF)
        let cells = paintableCells(PlazaPaint.paintableCount)
        var roundsWithGaps = 0
        for _ in 0..<200 {
            var dealer = PlazaPaintBoard(players: 3)
            var other = PlazaPaintBoard(players: 3)
            var all: [(Int, PlazaPaintBatch)] = []
            var lengths = [0, 0, 0]
            for seat in 0..<3 {
                lengths[seat] = 2 + Int(rng.next() % 5)
                for s in 1...lengths[seat] {
                    let cs = (0..<(1 + Int(rng.next() % 5))).map { _ in cells[Int(rng.next() % UInt64(cells.count))] }
                    all.append((seat, batch(s, cs)))
                }
            }
            var missed: [(Int, PlazaPaintBatch)] = []
            for (seat, bt) in all {
                if rng.next() % 4 == 0 { missed.append((seat, bt)) } else { dealer.hear(seat: seat, bt) }
            }
            var shuffled = all
            for i in stride(from: shuffled.count - 1, to: 0, by: -1) { shuffled.swapAt(i, Int(rng.next() % UInt64(i + 1))) }
            for (seat, bt) in shuffled { other.hear(seat: seat, bt) }
            XCTAssertEqual(other.have, lengths)

            var seq = dealer.nextMapSeq()
            other.apply(owners: dealer.owners, included: dealer.have, seq: seq)
            // Replay must carry the other board past what the map included, back to everything it heard.
            XCTAssertEqual(other.have, lengths)
            if dealer.have != lengths { roundsWithGaps += 1 }

            for (seat, bt) in missed {
                var again = bt
                again.again = true
                dealer.hear(seat: seat, again)
            }
            XCTAssertEqual(dealer.have, lengths)
            seq = dealer.nextMapSeq()
            other.apply(owners: dealer.owners, included: dealer.have, seq: seq)
            XCTAssertEqual(other.owners, dealer.owners)
            XCTAssertEqual(other.have, dealer.have)
        }
        XCTAssertGreaterThan(roundsWithGaps, 100)
    }
}
