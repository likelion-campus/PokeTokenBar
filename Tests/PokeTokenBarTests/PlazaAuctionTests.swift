import XCTest
@testable import PokeTokenBar

/// The number auction's pure rules: the cards dealt from the seed, the judging, the hands and standings, and the bounds on a received payload.
final class PlazaAuctionTests: XCTestCase {
    private typealias A = PlazaAuction

    private func fnv1a64(_ values: [Int]) -> UInt64 {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for v in values {
            for byte in String(v).utf8 + [0x2C] { h = (h ^ UInt64(byte)) &* 0x100_0000_01b3 }
        }
        return h
    }

    /// A running game of `players` seats with `rows` revealed.
    private func game(players: Int, seed: UInt64 = 7, rows: [[Int]] = [], ended: Bool = false) -> PlazaGameState {
        var s = PlazaGameState(id: "a@1", kind: "auction", host: "p0", opensAt: 1_800_000_000)
        s.startsAt = 1_800_000_030
        s.players = (0..<players).map { "p\($0)" }
        s.seed = seed
        var a = PlazaAuctionState(players: players)
        a.rows = rows
        a.step = rows.count
        s.auction = a
        if ended { s.endedAt = 1_800_000_100 }
        return s
    }

    func testThePointCardsAreShuffledBySeed() {
        XCTAssertEqual(A.points(seed: 1, players: 4).sorted(), A.pointCards.sorted())
        XCTAssertEqual(A.points(seed: 1, players: 4).count, 15)
        XCTAssertTrue(A.removedPoints(seed: 1, players: 4).isEmpty)
        for seat in 0..<4 { XCTAssertTrue(A.removedCards(seed: 1, players: 4, seat: seat).isEmpty) }
        XCTAssertEqual(A.points(seed: 1, players: 2).count, 12)
        XCTAssertEqual(A.removedPoints(seed: 1, players: 2).count, 3)
        XCTAssertEqual((A.points(seed: 1, players: 2) + A.removedPoints(seed: 1, players: 2)).sorted(), A.pointCards.sorted())
        XCTAssertEqual(A.removedPoints(seed: 1, players: 2), A.removedPoints(seed: 1, players: 2).sorted())
        for seed in UInt64(1)...20 {
            for seat in 0..<2 {
                let removed = A.removedCards(seed: seed, players: 2, seat: seat)
                XCTAssertEqual(removed.count, 3)
                XCTAssertEqual(Set(removed).count, 3)
                XCTAssertTrue(removed.allSatisfy { (1...15).contains($0) })
            }
        }
        XCTAssertTrue((UInt64(1)...20).contains { A.removedCards(seed: $0, players: 2, seat: 0) != A.removedCards(seed: $0, players: 2, seat: 1) },
                      "two seats do not always lose the same cards")
    }

    /// Pinned on the Mac; the Windows run proves the same cards are dealt there.
    func testTheSameSeedDealsTheSameOnEverySystem() {
        XCTAssertEqual(fnv1a64(A.points(seed: 7, players: 4)), 15176756875046327951)
        XCTAssertEqual(fnv1a64(A.points(seed: 7, players: 2)), 1106874735341594793)
        XCTAssertEqual(fnv1a64(A.removedCards(seed: 7, players: 2, seat: 1)), 2562751071728112064)
    }

    func testTheWinnerFollowsTheSpecExamples() {
        XCTAssertEqual(A.winner(bids: [15, 15, 12, 9], potSum: 6), 2)
        XCTAssertEqual(A.winner(bids: [1, 1, 2, 2, 5], potSum: -3), 4)
        XCTAssertEqual(A.winner(bids: [7, 7, 7, 3], potSum: 4), 3)
        XCTAssertNil(A.winner(bids: [4, 4, 9, 9], potSum: 1))
        XCTAssertEqual(A.winner(bids: [3, 8], potSum: 0), 1)
        XCTAssertEqual(A.winner(bids: [0, 5, 0, 2], potSum: -1), 3)
    }

    func testCarriedCardsJoinTheNextRoundAndTheSumDecides() {
        var o = A.outcome(rows: [[4, 4], [6, 6], [2, 9]], points: [3, -2, 5], ended: false)
        XCTAssertEqual(o.taken, [[], [3, -2, 5]])
        XCTAssertTrue(o.pot.isEmpty)
        o = A.outcome(rows: [[4, 4], [3, 8]], points: [-5, 2, 1], ended: false)
        XCTAssertEqual(o.taken, [[-5, 2], []], "the sum -3 gives the cards to the lowest card")
        o = A.outcome(rows: [[5, 5], [3, 8]], points: [2, -2, 1], ended: false)
        XCTAssertEqual(o.taken, [[], [2, -2]], "the sum 0 counts as plus")
        o = A.outcome(rows: [[4, 4]], points: [3, -2, 5], ended: false)
        XCTAssertEqual(o.pot, [3], "a cancelled round's card waits for the next")
        XCTAssertTrue(o.nobody.isEmpty)
    }

    func testTheLastRoundAllCancelledGoesToNobody() {
        let o = A.outcome(rows: [[4, 4], [9, 9]], points: [7, 1], ended: true)
        XCTAssertEqual(o.nobody, [7, 1])
        XCTAssertTrue(o.taken.allSatisfy(\.isEmpty))
        XCTAssertTrue(o.pot.isEmpty)
    }

    func testAnEarlyEndLeavesTheTableToNobody() {
        let o = A.outcome(rows: [[4, 4]], points: [7, 1, 3], ended: true)
        XCTAssertEqual(o.nobody, [7, 1])
        XCTAssertTrue(o.taken.allSatisfy(\.isEmpty))
    }

    func testHandsLosePlayedAndRemovedCards() {
        let three = game(players: 3, rows: [[15, 1, 8], [2, 0, 9]])
        XCTAssertEqual(A.hand(three, seat: 0), Array(1...15).filter { ![15, 2].contains($0) })
        XCTAssertEqual(A.hand(three, seat: 1), Array(1...15).filter { $0 != 1 }, "a 0 plays nothing")
        let two = game(players: 2, rows: [[4, 5]])
        let removed = A.removedCards(seed: 7, players: 2, seat: 0)
        XCTAssertEqual(A.hand(two, seat: 0), Array(1...15).filter { !removed.contains($0) && $0 != 4 })
        XCTAssertEqual(A.hand(two, seat: 0).count, 11)
        XCTAssertEqual(A.autoCard([3, 7, 9]), 3)
        XCTAssertNil(A.autoCard([]))
    }

    func testStandingsRankHighestFirstAndPutLeaversLast() {
        // Nobody has taken anything: every score is 0, so the ids order them and the leaver goes last.
        var s = game(players: 3, rows: [], ended: true)
        s.auction?.left = [1]
        XCTAssertEqual(A.standings(s).map(\.id), ["p0", "p2", "p1"])
        XCTAssertEqual(A.standings(s).map(\.left), [false, false, true])
        // Seat 2 wins the first round alone (the others play the same card): it leads when the card is a plus, and the leaver stays last either way.
        let seed = (UInt64(1)...200).first { A.points(seed: $0, players: 3)[0] > 0 }!
        s = game(players: 3, seed: seed, rows: [[3, 3, 12]], ended: true)
        s.auction?.left = [1]
        let ranked = A.standings(s)
        XCTAssertEqual(ranked.map(\.id), ["p2", "p0", "p1"])
        XCTAssertEqual(ranked[0].score, A.points(seed: seed, players: 3)[0])
        XCTAssertEqual(ranked[0].taken, [A.points(seed: seed, players: 3)[0]])
        // A leaver with the top score is still last.
        s.auction?.left = [2]
        XCTAssertEqual(A.standings(s).map(\.id), ["p0", "p1", "p2"])
    }

    func testAPayloadOutOfBoundsIsRefused() {
        func ok(_ a: PlazaAuctionState, players: Int = 3, seed: UInt64 = 7) -> Bool { A.accepted(a, players: players, seed: seed) != nil }
        func state(players: Int = 3, _ edit: (inout PlazaAuctionState) -> Void) -> PlazaAuctionState {
            var a = PlazaAuctionState(players: players)
            a.rows = [[1, 2, 3], [4, 5, 6]]
            a.step = 2
            edit(&a)
            return a
        }
        XCTAssertTrue(ok(state { _ in }))
        XCTAssertTrue(ok(PlazaAuctionState(players: 6), players: 6), "an honest 6-seat payload")
        XCTAssertFalse(ok(PlazaAuctionState(players: 1), players: 1))
        XCTAssertFalse(ok(PlazaAuctionState(players: 7), players: 7))
        XCTAssertFalse(ok(state { $0.rows = Array(repeating: [1, 2, 3], count: 16); $0.step = 16 }), "more rows than rounds")
        XCTAssertTrue(ok(state { $0.rows = (1...15).map { [$0, 0, 0] }; $0.step = 15 }))
        XCTAssertFalse(ok(state(players: 2) { $0.rows = (1...13).map { [$0, 0] }; $0.step = 13 }, players: 2), "13 rows at 2 players")
        XCTAssertFalse(ok(state { $0.rows[1] = [4, 5] }), "a short row")
        XCTAssertFalse(ok(state { $0.rows[1] = [4, 5, 6, 7] }), "a long row")
        XCTAssertFalse(ok(state { $0.rows[1][0] = 16 }))
        XCTAssertFalse(ok(state { $0.rows[1][0] = -1 }))
        XCTAssertFalse(ok(state { $0.rows[1][0] = 1 }), "seat 0 plays 1 twice")
        XCTAssertTrue(ok(state { $0.rows = [[0, 2, 3], [0, 5, 6]] }), "a 0 may repeat")
        XCTAssertFalse(ok(state { $0.timeouts = [0, 0] }))
        XCTAssertFalse(ok(state { $0.timeouts = [0, 0, 3] }))
        XCTAssertFalse(ok(state { $0.timeouts = [0, -1, 0] }))
        XCTAssertTrue(ok(state { $0.timeouts = [0, 1, 2] }))
        XCTAssertFalse(ok(state { $0.auto = [2, 1] }), "unsorted")
        XCTAssertFalse(ok(state { $0.auto = [1, 1] }), "repeated")
        XCTAssertFalse(ok(state { $0.auto = [3] }), "out of range")
        XCTAssertTrue(ok(state { $0.auto = [0, 2] }))
        XCTAssertFalse(ok(state { $0.left = [2, 0] }))
        XCTAssertFalse(ok(state { $0.left = [1, 1] }))
        XCTAssertFalse(ok(state { $0.left = [-1] }))
        XCTAssertTrue(ok(state { $0.left = [0, 2] }))
        XCTAssertFalse(ok(state { $0.step = 1 }), "fewer steps than rows")
        XCTAssertFalse(ok(state { $0.step = A.maxStep + 1 }))
        XCTAssertTrue(ok(state { $0.step = A.maxStep }))
        // A card removed at 2 players cannot be played.
        let removed = A.removedCards(seed: 7, players: 2, seat: 0)[0]
        XCTAssertFalse(ok(state(players: 2) { $0.rows = [[removed, 1]]; $0.step = 1 }, players: 2, seed: 7))
        XCTAssertTrue(ok(state(players: 3) { $0.rows = [[removed, 1, 2]]; $0.step = 1 }, players: 3, seed: 7), "the removal is for 2 players only")
    }

    func testABidOutOfBoundsIsDropped() {
        func bid(_ game: String = "a@1", round: Int = 0, card: Int = 5) -> PlazaAuctionBid? {
            PlazaAuctionBid.accepted(PlazaAuctionBid(game: game, round: round, card: card))
        }
        XCTAssertNotNil(bid())
        XCTAssertNotNil(bid(round: 14, card: 15))
        XCTAssertNotNil(bid(card: 0))
        XCTAssertNil(bid(""))
        XCTAssertNil(bid(String(repeating: "x", count: TeamWire.maxFieldBytes + 1)))
        XCTAssertNil(bid(round: -1))
        XCTAssertNil(bid(round: 15))
        XCTAssertNil(bid(card: -1))
        XCTAssertNil(bid(card: 16))
        XCTAssertNil(PlazaAuctionBid.accepted(nil))
    }

    // MARK: Moves

    func testARevealPlaysTheBidsAndTheSmallestForTheRest() throws {
        let s = try XCTUnwrap(A.revealed(game(players: 4), bids: [0: 12, 1: 9], playing: [0, 1, 2], at: 1_800_000_050))
        XCTAssertEqual(s.auction?.rows, [[12, 9, 1, 0]])
        XCTAssertEqual(s.auction?.auto, [2])
        XCTAssertEqual(s.auction?.timeouts, [0, 0, 1, 0])
        XCTAssertEqual(s.auction?.step, 1)
        XCTAssertNil(s.endedAt)
        // Bids the auction cannot play (card 0, a card already played, a seat not playing) count as no bid; the reveal still happens.
        let played = game(players: 4, rows: [[7, 0, 0, 0]])
        let bad = try XCTUnwrap(A.revealed(played, bids: [0: 7, 1: 0, 2: 99, 3: 5], playing: [0, 1, 2], at: 1_800_000_050))
        XCTAssertEqual(bad.auction?.rows.last, [1, 1, 1, 0])
        XCTAssertEqual(bad.auction?.auto, [0, 1, 2])
        XCTAssertEqual(bad.auction?.timeouts, [1, 1, 1, 0])
        XCTAssertNil(A.revealed(game(players: 4, ended: true), bids: [:], playing: [0, 1, 2], at: 1))
    }

    func testTwoTimeoutsInARowMakeASeatAwayThatIsNotListedAgain() throws {
        let playing: Set<Int> = [0, 1, 2]
        var s = game(players: 3)
        for round in 1...3 {
            s = try XCTUnwrap(A.revealed(s, bids: [0: 10 + round, 1: 4 + round], playing: playing, at: 1_800_000_050))
            switch round {
            case 1: XCTAssertEqual(s.auction?.timeouts[2], 1); XCTAssertEqual(s.auction?.auto, [2])
            case 2: XCTAssertEqual(s.auction?.timeouts[2], 2); XCTAssertEqual(s.auction?.auto, [2])
            default: XCTAssertEqual(s.auction?.timeouts[2], 2); XCTAssertEqual(s.auction?.auto, [])
            }
        }
        XCTAssertEqual(s.auction?.rows.map { $0[2] }, [1, 2, 3])
        XCTAssertEqual(A.active(try XCTUnwrap(s.auction), playing: playing), [0, 1])
        // A bid from the away seat clears its count; a seat with one timeout that bids starts again too.
        let back = try XCTUnwrap(A.revealed(s, bids: [0: 14, 1: 8, 2: 6], playing: playing, at: 1_800_000_050))
        XCTAssertEqual(back.auction?.timeouts, [0, 0, 0])
        XCTAssertEqual(back.auction?.auto, [])
    }

    func testAReturnClearsAwayOnceAndTheSameZeroTwiceChangesNothing() throws {
        var s = game(players: 3)
        s.auction?.timeouts = [0, 1, 2]
        XCTAssertNil(A.returned(s, seat: 1))
        XCTAssertNil(A.returned(s, seat: 5))
        let back = try XCTUnwrap(A.returned(s, seat: 2))
        XCTAssertEqual(back.auction?.timeouts, [0, 1, 0])
        XCTAssertEqual(back.auction?.step, s.auction.map { $0.step + 1 })
        XCTAssertNil(A.returned(back, seat: 2))
        var done = s
        done.endedAt = 1
        XCTAssertNil(A.returned(done, seat: 2))
    }

    func testTheLastRevealEndsTheGameInTheSameWrite() throws {
        let rows = (0..<14).map { r in [r + 1, 0, 0] }
        let s = try XCTUnwrap(A.revealed(game(players: 3, rows: rows), bids: [0: 15, 1: 3, 2: 4], playing: [0, 1, 2], at: 1_800_000_090))
        XCTAssertEqual(s.auction?.rows.count, 15)
        XCTAssertEqual(s.endedAt, 1_800_000_090)
        XCTAssertEqual(s.auction?.step, 15)
        XCTAssertEqual(s.auction?.left, [])
        let best = try XCTUnwrap(A.standings(s).first)
        XCTAssertEqual(s.winner, best.id)
        XCTAssertNotNil(PlazaGame.accepted(s, now: Date(timeIntervalSince1970: 1_800_000_091)))
        XCTAssertNil(A.revealed(s, bids: [:], playing: [0, 1, 2], at: 1))
    }

    func testTheEndRanksWithoutLeavers() throws {
        // A seed whose first two point cards are positive and the first the larger: seat 1 (gone) takes it, seat 0 takes the second.
        let seed = try XCTUnwrap((UInt64(1)...500).first { let p = A.points(seed: $0, players: 3); return p[0] > p[1] && p[1] > 0 })
        var s = game(players: 3, seed: seed, rows: [[2, 9, 1], [10, 3, 4]])
        s.auction?.step = 2
        let ended = A.ended(s, playing: [0, 2], at: 1_800_000_060)
        XCTAssertEqual(ended.auction?.left, [1])
        XCTAssertEqual(ended.endedAt, 1_800_000_060)
        XCTAssertEqual(A.standings(ended).first?.seat, 0, "seat 1 left, so it ranks last whatever it scored")
        XCTAssertEqual(A.standings(ended).last?.seat, 1)
        XCTAssertTrue((A.standings(ended).last?.score ?? 0) > (A.standings(ended).first?.score ?? 0))
        XCTAssertEqual(ended.winner, "p0")
        XCTAssertNil(A.ended(game(players: 3), playing: [0, 2], at: 1_800_000_060).winner, "a tie of the ranked has no winner")
    }

    func testTwoPlayersPlayTwelveRoundsWithoutTheRemovedCards() throws {
        var s = game(players: 2, seed: 11)
        for _ in 0..<11 {
            s = try XCTUnwrap(A.revealed(s, bids: [:], playing: [0, 1], at: 1_800_000_050))
            XCTAssertNil(s.endedAt)
        }
        s = try XCTUnwrap(A.revealed(s, bids: [:], playing: [0, 1], at: 1_800_000_070))
        XCTAssertEqual(s.auction?.rows.count, 12)
        XCTAssertEqual(s.endedAt, 1_800_000_070)
        for seat in 0..<2 {
            let removed = A.removedCards(seed: 11, players: 2, seat: seat)
            XCTAssertEqual(removed.count, 3)
            XCTAssertTrue(Set(s.auction?.rows.map { $0[seat] } ?? []).isDisjoint(with: removed))
            XCTAssertEqual(A.hand(s, seat: seat), [])
        }
        XCTAssertNil(A.revealed(s, bids: [:], playing: [0, 1], at: 1))
    }
}
