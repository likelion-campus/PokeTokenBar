import XCTest
@testable import PokeTokenBar

/// Chip pass's rules: the deck, the score, the standings and the bounds on what arrives from other Macs.
final class PlazaChipTests: XCTestCase {
    typealias C = PlazaChip
    typealias State = PlazaChipState

    private func game(players: Int = 3, seed: UInt64 = 7, _ edit: (inout State) -> Void = { _ in }) -> PlazaGameState {
        var s = PlazaGameState(id: "g", kind: PlazaGameKind.chip.rawValue, host: "p0", opensAt: 1_800_000_000, startsAt: 1_800_000_030,
                               players: (0..<players).map { "p\($0)" }, seed: seed)
        var c = State(players: players)
        edit(&c)
        s.chip = c
        return s
    }

    private func fnv1a64(_ values: [Int]) -> UInt64 {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for v in values {
            for byte in String(v).utf8 + [0x2C] { h = (h ^ UInt64(byte)) &* 0x100_0000_01b3 }
        }
        return h
    }

    func testRunsAndScoresFollowTheSpec() {
        XCTAssertEqual(C.runs([27, 12, 14, 13]), [[12, 13, 14], [27]])
        XCTAssertEqual(C.score(cards: [12, 13, 14, 27], chips: 6), 33)
        XCTAssertEqual(C.score(cards: [12, 13, 14, 21, 27], chips: 9), 51)
        XCTAssertEqual(C.score(cards: [], chips: 11), -11)
        XCTAssertEqual(C.score(cards: [20, 22], chips: 0), 42)
    }

    func testTheDeckIsThreeToThirtyFiveShuffledBySeed() {
        XCTAssertEqual(C.deck(seed: 1).sorted(), Array(3...35))
        XCTAssertGreaterThanOrEqual(Set((1...20).map { C.deck(seed: UInt64($0)) }).count, 2)
    }

    // MARK: - Every card but the hidden ones is played

    /// The cards in play are 33 less one per seat: 31 at two players down to 26 at seven.
    func testAllButOneCardPerSeatIsPlayed() {
        XCTAssertEqual((2...7).map { C.cardsInPlay(players: $0) }, [31, 30, 29, 28, 27, 26])
        XCTAssertEqual(C.legacyCardsInPlay, 24, "the older versions' count, for the payloads only carried")
    }

    /// Played and hidden cards together are exactly 3...35 for every table size and seed, and the game ends on the take of the last
    /// played card and not one before it: the 25th card (the old limit) is dealt.
    func testTheGameEndsAfterExactlyTheCardsInPlay() throws {
        for players in 2...7 {
            let playing = Set(0..<players), total = C.cardsInPlay(players: players)
            for seed in UInt64(1)...5 {
                var s = game(players: players, seed: seed) { $0.hidden = true }
                s.chip?.turn = 0
                var dealt: [Int] = []
                for n in 0..<total {
                    XCTAssertNil(s.endedAt, "\(players) players, seed \(seed): still running before take \(n + 1)")
                    let card = try XCTUnwrap(C.card(s), "\(players) players: card \(n + 1) is dealt")
                    dealt.append(card)
                    s = try XCTUnwrap(C.took(s, seat: try XCTUnwrap(s.chip).turn, serial: n + 1, playing: playing, at: 1_800_000_100))
                }
                XCTAssertNotNil(s.endedAt, "\(players) players: the take of card \(total) ends the game")
                XCTAssertEqual(s.chip?.takers.count, total)
                XCTAssertNil(C.card(s), "no card is left")
                let hidden = C.hiddenCards(s)
                XCTAssertEqual(hidden.count, players)
                XCTAssertEqual((dealt + hidden).sorted(), Array(3...35), "played and hidden are the whole deck, nothing removed")
                XCTAssertEqual(dealt.count, 33 - players)
                if players == 2 { XCTAssertEqual(dealt.count, 31); XCTAssertGreaterThan(dealt.count, C.legacyCardsInPlay) }
                XCTAssertNil(C.took(s, seat: try XCTUnwrap(s.chip).turn, serial: 999, playing: playing, at: 1_800_000_101), "an ended game takes no more")
            }
        }
    }

    /// A received payload may hold up to 33 - players takers and not one more; a running state with every card taken is refused.
    func testAReceivedPayloadIsBoundedByTheCardsInPlay() {
        for players in 2...7 {
            let total = C.cardsInPlay(players: players)
            var fits = State(players: players), over = State(players: players)
            fits.takers = Array(repeating: 0, count: total)
            over.takers = Array(repeating: 0, count: total + 1)
            XCTAssertNotNil(C.accepted(fits, players: players), "\(players) players: \(total) takers")
            XCTAssertNil(C.accepted(over, players: players), "\(players) players: \(total + 1) takers")
            // The whole game state: the last take must come with the end.
            var running = game(players: players) { $0.takers = Array(repeating: 0, count: total) }
            XCTAssertNil(PlazaGame.accepted(running, now: Date(timeIntervalSince1970: 1_800_000_031)), "running with every card taken")
            running.endedAt = 1_800_000_100
            XCTAssertNotNil(PlazaGame.accepted(running, now: Date(timeIntervalSince1970: 1_800_000_101)))
        }
        // The 25th card is a card at two players; only the older kinds stop at 24.
        var twentyFive = State(players: 2)
        twentyFive.takers = Array(repeating: 0, count: 25)
        XCTAssertNotNil(C.accepted(twentyFive, players: 2))
        XCTAssertNil(C.accepted(twentyFive, players: 2, legacy: true))
    }

    // MARK: - Hidden cards

    /// A game that deals them gives each seat one of the cards not played, and no card is left over. A game without the flag has none.
    func testEachSeatHoldsOneOfTheCardsNotPlayed() {
        for players in 2...7 {
            for seed in UInt64(1)...40 {
                let s = game(players: players, seed: seed) { $0.hidden = true }
                let hidden = C.hiddenCards(s)
                XCTAssertEqual(hidden.count, players)
                XCTAssertEqual(Set(hidden).count, players, "no card twice")
                let deck = C.deck(seed: seed), played = Array(deck.prefix(C.cardsInPlay(players: players)))
                XCTAssertEqual(hidden, Array(deck.suffix(players)), "the last cards of the deck, in its order")
                XCTAssertTrue(Set(hidden).isDisjoint(with: played), "none of them is in play")
                XCTAssertEqual((played + hidden).sorted(), Array(3...35), "every card is played or hidden: nothing is removed")
                XCTAssertEqual(hidden, C.hiddenCards(s), "one seed, one deal")
            }
        }
        let plain = game(players: 4, seed: 3)
        XCTAssertEqual(C.hiddenCards(plain), [])
        XCTAssertEqual(C.scored(plain), C.hands(plain))
        XCTAssertGreaterThanOrEqual(Set((1...40).map { C.hiddenCards(game(players: 3, seed: UInt64($0)) { $0.hidden = true })[0] }).count, 15,
                                    "seat 0's hidden card differs from game to game")
    }

    /// The hidden card is scored with the hand, runs included: the card above it is free, and the card below it costs one point less than
    /// the hidden card alone.
    func testTheHiddenCardScoresWithTheHand() throws {
        // A seed whose first seat's hidden card has both neighbours in play.
        let seed = try XCTUnwrap((UInt64(1)...500).first { seed in
            let deck = C.deck(seed: seed), h = deck[C.cardsInPlay(players: 2)]
            return deck.prefix(C.cardsInPlay(players: 2)).contains(h - 1) && deck.prefix(C.cardsInPlay(players: 2)).contains(h + 1)
        })
        let deck = C.deck(seed: seed), h = deck[C.cardsInPlay(players: 2)]
        func score(taking cards: [Int], hidden: Bool = true) -> Int {
            // Seat 0 takes `cards`, seat 1 everything else that has come up so far.
            let s = game(players: 2, seed: seed) {
                $0.hidden = hidden ? true : nil
                $0.takers = deck.prefix(C.cardsInPlay(players: 2)).map { cards.contains($0) ? 0 : 1 }
            }
            XCTAssertEqual(C.hiddenCards(s).first, hidden ? h : nil)
            return C.standings(s).first { $0.seat == 0 }!.score
        }
        let chips = C.startingChips(players: 2)
        XCTAssertEqual(score(taking: []), h - chips, "the hidden card alone")
        XCTAssertEqual(score(taking: [h + 1]), h - chips, "the card above joins its run: nothing more")
        XCTAssertEqual(score(taking: [h - 1]), h - 1 - chips, "the card below starts the run: one point less")
        XCTAssertEqual(score(taking: [h - 1, h + 1]), h - 1 - chips)
        XCTAssertEqual(score(taking: [h + 1], hidden: false), h + 1 - chips, "the game without hidden cards counts the taken card alone")
        XCTAssertEqual(score(taking: [], hidden: false), -chips)
    }

    /// The winner is found with the hidden cards: two players who took nothing tie without them, and the smaller hidden card wins with them.
    func testTheWinnerCountsTheHiddenCards() {
        let plain = C.ended(game(players: 2, seed: 9), playing: [0, 1], at: 1_800_000_100)
        XCTAssertNil(plain.winner, "test precondition: a tie without hidden cards")
        let dealt = game(players: 2, seed: 9) { $0.hidden = true }
        let hidden = C.hiddenCards(dealt)
        let ended = C.ended(dealt, playing: [0, 1], at: 1_800_000_100)
        XCTAssertEqual(ended.winner, hidden[0] < hidden[1] ? "p0" : "p1")
        XCTAssertEqual(C.standings(ended).map(\.score), hidden.sorted().map { $0 - C.startingChips(players: 2) })
    }

    /// The flag is not on the wire of a game without hidden cards, and a payload without it decodes.
    func testTheHiddenFlagOnTheWire() throws {
        let plain = game(players: 3, seed: 5), dealt = game(players: 3, seed: 5) { $0.hidden = true }
        let plainJSON = String(data: try JSONEncoder().encode(plain), encoding: .utf8) ?? ""
        XCTAssertFalse(plainJSON.contains("hidden"), plainJSON)
        XCTAssertNil(try JSONDecoder().decode(PlazaGameState.self, from: Data(plainJSON.utf8)).chip?.hidden)
        let back = try JSONDecoder().decode(PlazaGameState.self, from: try JSONEncoder().encode(dealt))
        XCTAssertEqual(back.chip?.hidden, true)
        XCTAssertNotNil(PlazaGame.accepted(back, now: Date(timeIntervalSince1970: 1_800_000_031)))
    }

    /// Pinned on the Mac; the Windows run proves the same cards are dealt there.
    func testTheSameSeedDealsTheSameCardsOnEverySystem() {
        XCTAssertEqual(fnv1a64(C.deck(seed: 7)), 10005529568408983296)
        XCTAssertEqual(fnv1a64(Array(C.deck(seed: 7).prefix(5))), 15456712547112591360)
        XCTAssertEqual(C.hiddenCards(game(players: 7, seed: 7) { $0.hidden = true }), Array(C.deck(seed: 7)[26..<33]))
    }

    /// The first turn is drawn from the seed: every seat gets it for some seed, about equally often, and a seed always gives the same seat.
    func testTheFirstSeatIsDrawnFromTheSeed() {
        for n in 2...7 {
            var counts = Array(repeating: 0, count: n)
            for seed in UInt64(0)..<7000 {
                let seat = C.firstSeat(seed: seed, players: n)
                XCTAssertEqual(seat, C.firstSeat(seed: seed, players: n))
                counts[seat] += 1
            }
            for (seat, count) in counts.enumerated() {
                XCTAssertEqual(Double(count), 7000 / Double(n), accuracy: 7000 / Double(n) * 0.15, "n=\(n) seat \(seat)")
            }
        }
    }

    /// Pinned on the Mac; the Windows run proves the same seat starts there.
    func testTheSameSeedStartsTheSameSeatOnEverySystem() {
        XCTAssertEqual((2...7).map { C.firstSeat(seed: 7, players: $0) }, [1, 1, 1, 3, 1, 5])
        XCTAssertEqual((2...7).map { C.firstSeat(seed: 0xFFFF_FFFF_FFFF_FFFF, players: $0) }, [1, 0, 1, 1, 3, 2])
    }

    func testStartingChipsFollowThePlayerCount() {
        for n in 2...5 { XCTAssertEqual(C.startingChips(players: n), 11) }
        XCTAssertEqual(C.startingChips(players: 6), 9)
        XCTAssertEqual(C.startingChips(players: 7), 7)
    }

    func testTheCardAndTheHandsFollowTheTakers() {
        let d = C.deck(seed: 7)
        let s = game { $0.takers = [1, 1, 0] }
        XCTAssertEqual(C.card(s), d[3])
        XCTAssertEqual(C.hands(s)[1], [d[0], d[1]].sorted())
        XCTAssertEqual(C.hands(s)[0], [d[2]])
        XCTAssertEqual(C.hands(s)[2], [])
        XCTAssertNil(C.card(game { $0.takers = Array(repeating: 0, count: 30) }), "three players: 30 cards in play")
    }

    /// Seats without cards score minus their chips: a -1, b -8 (left), c -5.
    func testStandingsRankLowestFirstAndPutLeaversLast() {
        let s = game { $0.chips = [1, 8, 5]; $0.left = [1] }
        let rows = C.standings(s)
        XCTAssertEqual(rows.map(\.id), ["p2", "p0", "p1"])
        XCTAssertEqual(rows.map(\.score), [-5, -1, -8])
        XCTAssertEqual(rows.map(\.left), [false, false, true])
    }

    /// Seed 7 deals 20, 11, 31, 27, 26, 22 first: seat 1 takes 20 and 22, seat 2 takes 11, seat 0 takes 31, 27 and 26 (a run of 26, 27).
    func testStandingsScoreTheHandsAndCountTheCards() {
        let s = game { $0.takers = [1, 2, 0, 0, 0, 1]; $0.chips = [3, 5, 9] }
        XCTAssertEqual(C.hands(s), [[26, 27, 31], [20, 22], [11]])
        let rows = C.standings(s)
        let expected = (0..<3).map { C.score(cards: C.hands(s)[$0], chips: s.chip!.chips[$0]) }
        XCTAssertEqual(expected, [54, 37, 2])
        XCTAssertEqual(rows.map(\.seat), [2, 1, 0])
        XCTAssertEqual(rows.map(\.score), [expected[2], expected[1], expected[0]])
        XCTAssertEqual(rows.map(\.cards), [1, 2, 3])
        XCTAssertEqual(rows.map(\.chips), [9, 5, 3])
    }

    func testEqualScoresAreOrderedByIDAndStayEqual() {
        let rows = C.standings(game { $0.chips = [5, 9, 5] })
        XCTAssertEqual(rows.map(\.id), ["p1", "p0", "p2"])
        XCTAssertEqual(rows.map(\.score), [-9, -5, -5])
    }

    func testAPayloadOutOfBoundsIsRefused() {
        func ok(_ players: Int = 3, _ edit: (inout State) -> Void) -> Bool {
            var c = State(players: players)
            edit(&c)
            return C.accepted(c, players: players) != nil
        }
        XCTAssertTrue(ok(7) { _ in })
        XCTAssertTrue(ok { $0.takers = Array(repeating: 2, count: 30) })
        XCTAssertFalse(ok(8) { _ in })
        XCTAssertFalse(ok { $0.takers = Array(repeating: 0, count: 31) })
        XCTAssertFalse(ok { $0.takers = [3] })
        XCTAssertFalse(ok { $0.takers = [-1] })
        XCTAssertFalse(ok { $0.pot = 1 })
        XCTAssertFalse(ok { $0.chips[0] -= 1 })
        XCTAssertFalse(ok { $0.chips = [-1, 12, 22]; })
        XCTAssertFalse(ok { $0.chips = [34, 0, 0]; $0.pot = -1 })
        XCTAssertTrue(ok { $0.chips = [10, 11, 11]; $0.pot = 1 })
        XCTAssertFalse(ok { $0.turn = 3 })
        XCTAssertFalse(ok { $0.turn = -1 })
        XCTAssertTrue(ok { $0.timeouts = [0, 1, 2] })
        XCTAssertFalse(ok { $0.timeouts = [0, 0, 3] })
        XCTAssertFalse(ok { $0.timeouts = [0, 0, -1] })
        XCTAssertFalse(ok { $0.handled = [0, 0, C.maxSerial + 1] })
        XCTAssertTrue(ok { $0.handled = [0, 0, C.maxSerial] })
        XCTAssertFalse(ok { $0.left = [2, 1] })
        XCTAssertFalse(ok { $0.left = [1, 1] })
        XCTAssertFalse(ok { $0.left = [3] })
        XCTAssertTrue(ok { $0.left = [0, 2] })
        XCTAssertFalse(ok { $0.step = -1 })
        XCTAssertFalse(ok { $0.step = C.maxStep + 1 })
        XCTAssertTrue(ok { $0.step = C.maxStep })
        XCTAssertFalse(ok { $0.chips.append(0) })
        XCTAssertFalse(ok { $0.timeouts.removeLast() })
        XCTAssertFalse(ok { $0.handled.append(0) })
        func event(_ seat: Int = 0, card: Int = 10, chips: Int = 0, step: Int = 1) -> State.Event {
            .init(seat: seat, take: true, cause: .chose, card: card, chips: chips, step: step)
        }
        XCTAssertTrue(ok { $0.step = 1; $0.last = event() })
        XCTAssertFalse(ok { $0.step = 1; $0.last = event(3) })
        XCTAssertFalse(ok { $0.step = 1; $0.last = event(card: 2) })
        XCTAssertFalse(ok { $0.step = 1; $0.last = event(card: 36) })
        XCTAssertFalse(ok { $0.step = 1; $0.last = event(step: 2) })
        XCTAssertFalse(ok { $0.step = 1; $0.last = event(chips: -1) })
    }

    /// A received chip count or pot is bounded before any sum: a presence frame must never trap the receiver on overflow.
    func testAnOverflowingChipCountOrPotIsRefusedBeforeItIsSummed() {
        func ok(_ players: Int = 2, _ edit: (inout State) -> Void) -> Bool {
            var c = State(players: players)
            edit(&c)
            return C.accepted(c, players: players) != nil
        }
        XCTAssertFalse(ok { $0.chips = [Int.max, 1] })
        XCTAssertFalse(ok { $0.chips = [Int.max, Int.max] })
        XCTAssertFalse(ok { $0.chips = [1, 1]; $0.pot = Int.max })
        XCTAssertFalse(ok { $0.chips = [Int.max, 1]; $0.pot = Int.max })
        XCTAssertFalse(ok { $0.chips = [Int.min, 23]; $0.pot = Int.max })
        XCTAssertFalse(ok { $0.chips = [23, 0]; $0.pot = 0 }, "one chip too many")
        XCTAssertTrue(ok { $0.chips = [22, 0]; $0.pot = 0 })
        XCTAssertTrue(ok { $0.chips = [0, 0]; $0.pot = 22 })
        XCTAssertFalse(ok { $0.chips = [0, 0]; $0.pot = 23 })
        XCTAssertFalse(ok { $0.step = 1; $0.last = .init(seat: 0, take: true, cause: .chose, card: 10, chips: Int.max, step: 1) })
    }

    func testAChipStateWithEveryCardTakenIsOnlyAcceptedOnceTheGameEnded() {
        let now = Date(timeIntervalSince1970: 1_800_000_040)
        var running = game { $0.takers = (0..<30).map { $0 % 3 } }
        XCTAssertNil(PlazaGame.accepted(running, now: now), "all 30 taken and still running: nobody can deal it")
        running.chip!.takers.removeLast()
        XCTAssertNotNil(PlazaGame.accepted(running, now: now))
        var over = game { $0.takers = (0..<30).map { $0 % 3 } }
        over.endedAt = 1_800_000_035
        XCTAssertNotNil(PlazaGame.accepted(over, now: now))
    }

    func testAChoiceOutOfBoundsIsDropped() {
        func choice(game: String = "g", step: Int = 0, serial: Int = 1) -> PlazaChipChoice? {
            PlazaChipChoice.accepted(PlazaChipChoice(game: game, step: step, take: true, serial: serial))
        }
        XCTAssertNotNil(choice())
        XCTAssertNotNil(choice(step: C.maxStep, serial: C.maxSerial))
        XCTAssertNil(choice(game: ""))
        XCTAssertNil(choice(game: String(repeating: "x", count: 65)))
        XCTAssertNotNil(choice(game: String(repeating: "x", count: 64)))
        XCTAssertNil(choice(step: -1))
        XCTAssertNil(choice(step: C.maxStep + 1))
        XCTAssertNil(choice(serial: 0))
        XCTAssertNil(choice(serial: C.maxSerial + 1))
        XCTAssertNil(PlazaChipChoice.accepted(nil))
    }

    // MARK: Moves

    private let all: Set<Int> = [0, 1, 2]

    func testAPassMovesOneChipAndTheTurn() {
        let s = game()
        let next = C.passed(s, seat: 0, serial: 4, playing: all, at: 1_800_000_110)!
        let c = next.chip!
        XCTAssertEqual(c.chips[0], 10)
        XCTAssertEqual(c.pot, 1)
        XCTAssertEqual(c.turn, 1)
        XCTAssertEqual(c.handled[0], 4)
        XCTAssertEqual(c.step, 1)
        XCTAssertEqual(c.last, State.Event(seat: 0, take: false, cause: .chose, card: C.card(s)!, chips: 0, step: 1))
        XCTAssertNil(C.passed(s, seat: 1, serial: 1, playing: all, at: 1_800_000_110), "not the seat's turn")
        // seat 1 away, then seat 1 out of the game: the turn goes to 2 either way.
        XCTAssertEqual(C.passed(game { $0.timeouts[1] = 2 }, seat: 0, serial: 1, playing: all, at: 1_800_000_110)!.chip!.turn, 2)
        XCTAssertEqual(C.passed(s, seat: 0, serial: 1, playing: [0, 2], at: 1_800_000_110)!.chip!.turn, 2)
        // a serial already acted on is not acted on again
        XCTAssertNil(C.passed(game { $0.handled[0] = 4 }, seat: 0, serial: 4, playing: all, at: 1_800_000_110))
        XCTAssertNil(C.passed(next.withEnd(), seat: 1, serial: 1, playing: all, at: 1_800_000_110))
    }

    func testAPassAtZeroChipsIsRefused() {
        let s = game { $0.chips = [0, 11, 11]; $0.pot = 11 }
        XCTAssertNil(C.passed(s, seat: 0, serial: 1, playing: all, at: 1_800_000_110))
        XCTAssertNil(C.timedOut(s, playing: all, at: 1_800_000_110))
    }

    func testANoChipsTakeIsNotATimeout() {
        let s = game { $0.chips = [0, 11, 11]; $0.pot = 11; $0.timeouts[0] = 1; $0.handled[0] = 3 }
        let c = C.took(s, seat: 0, serial: nil, playing: all, at: 5)!.chip!
        XCTAssertEqual(c.last?.cause, .noChips)
        XCTAssertEqual(c.timeouts[0], 1)
        XCTAssertEqual(c.handled[0], 3)
        XCTAssertEqual(c.chips[0], 11)
        XCTAssertNil(C.took(game { $0.chips[0] = 3; $0.chips[1] = 19 }, seat: 0, serial: nil, playing: all, at: 5))
    }

    func testATakeGivesTheCardAndThePotAndTheTakerGoesFirstAgain() {
        let s = game { $0.chips = [11, 10, 9]; $0.pot = 3; $0.turn = 0 }
        let card = C.card(s)!
        let next = C.took(s, seat: 0, serial: 2, playing: all, at: 5)!
        let c = next.chip!
        XCTAssertEqual(c.chips[0], 14)
        XCTAssertEqual(c.pot, 0)
        XCTAssertEqual(c.turn, 0)
        XCTAssertEqual(c.takers, [0])
        XCTAssertEqual(c.handled[0], 2)
        XCTAssertEqual(c.last, State.Event(seat: 0, take: true, cause: .chose, card: card, chips: 3, step: 1))
        XCTAssertNil(next.endedAt)
        XCTAssertEqual(C.hands(next)[0], [card])
    }

    func testTheLastTakeEndsTheGame() {
        let s = game { $0.takers = (0..<29).map { $0 % 3 }; $0.chips = [11, 11, 8]; $0.pot = 3 }
        let card = C.card(s)!
        let next = C.took(s, seat: 2, serial: 1, playing: [0, 2], at: 77)
        XCTAssertNil(next, "seat 2 is not on turn")
        var t = s
        t.chip!.turn = 2
        let end = C.took(t, seat: 2, serial: 1, playing: [0, 2], at: 77)!
        XCTAssertEqual(end.endedAt, 77)
        XCTAssertEqual(end.chip!.takers.count, 30)
        XCTAssertEqual(end.chip!.step, 1, "one write")
        XCTAssertEqual(end.chip!.left, [1])
        XCTAssertEqual(end.chip!.last?.card, card)
        XCTAssertEqual(end.chip!.last?.chips, 3)
        XCTAssertNil(C.card(end))
        XCTAssertNil(C.took(end, seat: 2, serial: 2, playing: [0, 2], at: 78))
    }

    func testATimeoutPassesAndTwoInARowMakeASeatAway() {
        let s = game()
        let a = C.timedOut(s, playing: all, at: 1_800_000_110)!
        XCTAssertEqual(a.chip!.timeouts[0], 1)
        XCTAssertEqual(a.chip!.last?.cause, .timeout)
        XCTAssertEqual(a.chip!.turn, 1)
        XCTAssertEqual(a.chip!.handled[0], 0)
        // seat 0 again, after a real move in between: back to 0
        var back = a
        back.chip!.turn = 0
        let real = C.passed(back, seat: 0, serial: 1, playing: all, at: 1_800_000_110)!
        XCTAssertEqual(real.chip!.timeouts[0], 0)
        // two in a row
        var b = a
        b.chip!.turn = 0
        let second = C.timedOut(b, playing: all, at: 1_800_000_110)!
        XCTAssertEqual(second.chip!.timeouts[0], 2)
        XCTAssertEqual(second.chip!.turn, 1)
        XCTAssertEqual(C.active(second.chip!, playing: all), [1, 2])
        // the turn goes past the seat that just went away, even if it is the only other one
        var c = second
        c.chip!.turn = 2
        XCTAssertEqual(C.timedOut(c, playing: all, at: 1_800_000_110)!.chip!.turn, 1)
    }

    func testASkipMovesTheTurnAndNothingElse() {
        let s = game { $0.timeouts[0] = 2; $0.chips = [5, 11, 11]; $0.pot = 6 }
        let next = C.skipped(s, playing: all, at: 1_800_000_110)!
        var expected = s
        expected.chip!.turn = 1
        expected.chip!.step = 1
        XCTAssertEqual(next, expected)
        XCTAssertNil(C.skipped(game(), playing: all, at: 1_800_000_110), "an active turn is not skipped")
        XCTAssertNotNil(C.skipped(game(), playing: [1, 2], at: 1_800_000_110), "a seat that left is skipped")
    }

    func testAnAwaySeatComesBackOncePerSerial() {
        let s = game { $0.timeouts[1] = 2; $0.handled[1] = 2 }
        XCTAssertNil(C.returned(s, seat: 1, serial: 2, playing: all, at: 1_800_000_110))
        let back = C.returned(s, seat: 1, serial: 3, playing: all, at: 1_800_000_110)!
        XCTAssertEqual(back.chip!.timeouts[1], 0)
        XCTAssertEqual(back.chip!.handled[1], 3)
        XCTAssertEqual(back.chip!.step, 1)
        XCTAssertEqual(back.chip!.turn, 0)
        XCTAssertNil(C.returned(back, seat: 1, serial: 3, playing: all, at: 1_800_000_110))
        XCTAssertNil(C.returned(game(), seat: 1, serial: 1, playing: all, at: 1_800_000_110), "an active seat has nowhere to return from")
    }

    func testTheEndRanksWithoutLeaversAndLeavesThePotOwnerless() {
        // seat 0 holds the lowest card, seat 1 is gone with the best score, seat 2 has more chips.
        let d = C.deck(seed: 7)
        let s = game { $0.takers = [0, 1, 2]; $0.chips = [5, 18, 6]; $0.pot = 4; $0.step = 9 }
        let e = C.ended(s, playing: [0, 2], at: 40)
        XCTAssertEqual(e.endedAt, 40)
        XCTAssertEqual(e.chip!.left, [1])
        XCTAssertEqual(e.chip!.pot, 4)
        XCTAssertEqual(e.chip!.step, 10)
        let scores = [d[0] - 5, d[2] - 6]
        XCTAssertEqual(e.winner, scores[0] <= scores[1] ? (scores[0] == scores[1] ? nil : "p0") : "p2")
        XCTAssertNotNil(C.accepted(e.chip!, players: 3))
        // a single lowest score wins; a tie has no winner
        let lone = C.ended(game { $0.chips = [11, 5, 5]; $0.pot = 0; $0.chips[0] = 17 }, playing: all, at: 1)
        XCTAssertEqual(lone.winner, "p0")
        XCTAssertNil(C.ended(game(), playing: all, at: 1).winner)
    }

    func testTheStepCapEndsTheGameWithNoWinner() {
        let s = game { $0.chips = [10, 11, 11]; $0.pot = 1; $0.step = C.maxStep }
        for next in [C.passed(s, seat: 0, serial: 1, playing: all, at: 1_800_000_110), C.took(s, seat: 0, serial: 1, playing: all, at: 1_800_000_110),
                     C.timedOut(s, playing: all, at: 1_800_000_110), C.skipped(game { $0.timeouts[0] = 2; $0.step = C.maxStep }, playing: all, at: 1_800_000_110),
                     C.returned(game { $0.timeouts[1] = 2; $0.step = C.maxStep }, seat: 1, serial: 1, playing: all, at: 1_800_000_110)] {
            XCTAssertNotNil(next?.endedAt)
            XCTAssertNil(next?.winner)
            XCTAssertEqual(next?.chip?.step, C.maxStep)
            // an end written at the step cap is a live end: a receiver 120 s after the lock still keeps it
            if let next { XCTAssertNotNil(PlazaGame.accepted(next, now: Date(timeIntervalSince1970: 1_800_000_150)), "dead end state") }
        }
    }

    func testTheStepCapRanksNoLeaverThroughAReturn() {
        let s = game { $0.timeouts[1] = 2; $0.step = C.maxStep }
        let end = C.returned(s, seat: 1, serial: 1, playing: [0, 1], at: 1_800_000_110)
        XCTAssertEqual(end?.chip?.left, [2], "seat 2 left")
        XCTAssertNil(end?.winner)
    }

    func testATimeoutOnAnAwaySeatStaysInBounds() {
        let s = game { $0.timeouts[0] = 2; $0.chips = [5, 14, 14] }
        let next = C.timedOut(s, playing: [0], at: 1_800_000_110)!
        XCTAssertEqual(next.chip!.timeouts[0], 2)
        XCTAssertNotNil(C.accepted(next.chip!, players: 3))
    }

    func testAChainOfMovesKeepsTheChipsAndTheBounds() {
        var s = game()
        func check(_ label: String) {
            let c = s.chip!
            XCTAssertEqual(c.chips.reduce(0, +) + c.pot, C.startingChips(players: 3) * 3, label)
            XCTAssertNotNil(C.accepted(c, players: 3), label)
        }
        s = C.passed(s, seat: 0, serial: 1, playing: all, at: 1_800_000_110)!; check("pass")
        s = C.took(s, seat: 1, serial: 1, playing: all, at: 1)!; check("take")
        s.chip!.chips = [0, 22, 11]
        s.chip!.turn = 0
        s.chip!.pot = 0
        s = C.took(s, seat: 0, serial: nil, playing: all, at: 2)!; check("no-chips take")
        s.chip!.turn = 2
        s = C.skipped(s, playing: [0, 1], at: 1_800_000_110)!; check("skip a leaver")
        XCTAssertEqual(s.chip!.turn, 0)
    }

    func testATakeBySeatThatIsAwayOrGoneByTheNextCardMovesTheTurnOn() {
        // the dealer's no-chips take does not clear the timeouts, so a seat that is still away has to hand the turn on
        let away = game { $0.timeouts[0] = 2; $0.turn = 0; $0.chips = [0, 16, 17] }
        XCTAssertEqual(C.took(away, seat: 0, serial: nil, playing: all, at: 1)!.chip!.turn, 1)
        XCTAssertEqual(C.took(game { $0.turn = 0 }, seat: 0, serial: 1, playing: [1, 2], at: 1)!.chip!.turn, 1)
    }

    func testNextSeatWithOneActiveSeatIsNilAndThePassKeepsTheTurn() {
        XCTAssertNil(C.nextSeat(after: 0, active: [0], seats: 3))
        XCTAssertEqual(C.passed(game(), seat: 0, serial: 1, playing: [0], at: 1_800_000_110)!.chip!.turn, 0)
    }

    // MARK: A build without the table

    private func invitation(_ kind: PlazaGameKind, rawKind: String? = nil) -> (host: PlazaGameEngine, guest: PlazaGameEngine, now: Date) {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var host = PlazaGameEngine(me: "a"), guest = PlazaGameEngine(me: "b")
        XCTAssertTrue(host.open(kind, now: now))
        var sent = host.state
        if let rawKind { sent?.kind = rawKind }   // a game a newer app opened
        guest.learn(sent, from: "a", now: now)
        return (host, guest, now)
    }

    func testAnInvitationOfAKindThisBuildDoesNotKnowCannotBeJoined() {
        var (_, guest, now) = invitation(.chip, rawKind: "future")
        XCTAssertNotNil(guest.state, "test precondition: the invitation arrived")
        guest.answer(join: true, now: now)
        XCTAssertNil(guest.joined)
        let view = PlazaGameView.make(engine: guest, now: now, joinedCount: 1, canPlay: true, flash: nil, name: { $0 })
        XCTAssertEqual(view.card?.lines, [L(.ko).plazaGameUpdateNote])
        XCTAssertEqual(view.card?.buttons.map(\.action), ["decline"])
        // a chip invitation is a normal one
        var (_, ready, now2) = invitation(.chip)
        ready.answer(join: true, now: now2)
        XCTAssertEqual(ready.joined, ready.state?.id)
        let ok = PlazaGameView.make(engine: ready, now: now2, joinedCount: 1, canPlay: true, flash: nil, name: { $0 })
        XCTAssertNotEqual(ok.card?.lines, [L(.ko).plazaGameUpdateNote])
    }

    // MARK: - Older versions (no hidden cards: kind "chip"; 24 cards and hidden cards: "chip2"; this version's is "chip3")

    /// The older chip kinds with the state field that carries each one's payload.
    private let olderKinds: [(raw: String, payload: WritableKeyPath<PlazaGameState, State?>)] = [
        (PlazaGameKind.legacyChip, \.legacyChip), (PlazaGameKind.legacyChip2, \.legacyChip2)]

    /// This version opens chip pass as "chip3" and sends its payload under "chip3": an app that knows only "chip" or "chip2" reads a kind it
    /// does not know with no payload it knows (it shows "update to join" and still holds the game as running).
    func testThisVersionsGameIsNotAnOlderKindOnTheWire() throws {
        XCTAssertEqual(PlazaGameKind.chip.rawValue, "chip3")
        XCTAssertEqual([PlazaGameKind.legacyChip, PlazaGameKind.legacyChip2], ["chip", "chip2"])
        for older in olderKinds { XCTAssertNil(PlazaGameKind(rawValue: older.raw), "\(older.raw) is not one this version plays") }
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(game(players: 3) { $0.hidden = true })) as? [String: Any]
        XCTAssertEqual(json?["kind"] as? String, "chip3")
        XCTAssertNotNil(json?["chip3"], "the payload is under the new key")
        XCTAssertNil(json?["chip"], "nothing under the key an older version reads")
        XCTAssertNil(json?["chip2"], "nothing under the key an older version reads")
    }

    /// An older host's invitation: this version cannot join it, and the card names the game and says the host's app is older (not "update").
    func testAnOlderHostsGameCannotBeJoinedAndSaysWhy() {
        for older in olderKinds { anOlderHostsGameCannotBeJoinedAndSaysWhy(rawKind: older.raw) }
        XCTAssertEqual(L(.ko).plazaGameName(ofKind: "future"), L(.ko).plazaGameUnknownName)
        XCTAssertEqual(L(.ko).plazaGameName(ofKind: PlazaGameKind.chip.rawValue), L(.ko).plazaChipGameName)
    }

    private func anOlderHostsGameCannotBeJoinedAndSaysWhy(rawKind: String) {
        var (_, guest, now) = invitation(.chip, rawKind: rawKind)
        XCTAssertNotNil(guest.state, "test precondition: the invitation arrived")
        XCTAssertNil(guest.joinableKind(rawKind))
        guest.answer(join: true, now: now)
        XCTAssertNil(guest.joined, "a yes is refused")
        let view = PlazaGameView.make(engine: guest, now: now, joinedCount: 1, canPlay: true, flash: nil, name: { $0 })
        XCTAssertEqual(view.card?.title, L(.ko).plazaGameCardTitle(host: "a", game: L(.ko).plazaChipGameName), "it is still called chip pass")
        XCTAssertEqual(view.card?.lines, [L(.ko).plazaGameHostOutdatedNote])
        XCTAssertEqual(view.card?.buttons.map(\.action), ["decline"])
        // The card's one button (and N) puts it away, here and on the card of a kind this version does not know.
        guest.answer(join: false, now: now)
        XCTAssertNil(guest.joined)
        XCTAssertNil(PlazaGameView.make(engine: guest, now: now, joinedCount: 1, canPlay: true, flash: nil, name: { $0 }).card, "closed")
        var (_, other, now3) = invitation(.chip, rawKind: "future")
        other.answer(join: false, now: now3)
        XCTAssertNil(PlazaGameView.make(engine: other, now: now3, joinedCount: 1, canPlay: true, flash: nil, name: { $0 }).card)
        XCTAssertEqual(L(.ko).plazaGameName(ofKind: rawKind), L(.ko).plazaChipGameName)
    }

    /// An older host's running game is carried whole: its payload (under "chip") survives this version's decode, check and encode, so a
    /// teammate on the older version who gets the game from me gets its table, and its step orders the copies.
    func testAnOlderHostsRunningGameIsPassedOnWhole() throws {
        for older in olderKinds { try anOlderHostsRunningGameIsPassedOnWhole(rawKind: older.raw, field: older.payload) }
    }

    private func anOlderHostsRunningGameIsPassedOnWhole(rawKind: String, field: WritableKeyPath<PlazaGameState, State?>) throws {
        let now = Date(timeIntervalSince1970: 1_800_000_031)
        // What an older app sends: its kind, the payload under the key of the same name.
        var payload = State(players: 3)
        payload.takers = [1, 2]
        payload.step = 5
        let old: [String: Any] = ["id": "g", "kind": rawKind, "host": "p0", "opensAt": 1_800_000_000.0, "startsAt": 1_800_000_030.0,
                                  "players": ["p0", "p1", "p2"], "seed": 7,
                                  rawKind: try JSONSerialization.jsonObject(with: JSONEncoder().encode(payload))]
        let received = try JSONDecoder().decode(PlazaGameState.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertNil(received.chip, "never this version's table")
        XCTAssertEqual(received[keyPath: field], payload)
        let kept = try XCTUnwrap(PlazaGame.accepted(received, now: now))
        XCTAssertEqual(kept[keyPath: field], payload)
        let sent = try JSONSerialization.jsonObject(with: JSONEncoder().encode(kept)) as? [String: Any]
        XCTAssertEqual(sent?["kind"] as? String, rawKind)
        XCTAssertNil(sent?["chip3"])
        XCTAssertEqual(try JSONDecoder().decode(State.self, from: JSONSerialization.data(withJSONObject: try XCTUnwrap(sent?[rawKind]))), payload,
                       "the payload goes out under the key it came in")
        var engine = PlazaGameEngine(me: "bystander")
        XCTAssertTrue(engine.learn(received, from: "p0", now: now))
        XCTAssertEqual(engine.state?[keyPath: field], payload)
        XCTAssertFalse(engine.isPlayer)
        // The step orders two copies, and a copy without the payload loses to one with it.
        var later = kept, stripped = kept
        later[keyPath: field]?.step = 6
        stripped[keyPath: field] = nil
        XCTAssertTrue(PlazaGame.precedes(kept, later))
        XCTAssertFalse(PlazaGame.precedes(later, kept))
        XCTAssertTrue(PlazaGame.precedes(stripped, kept))
        // Nobody plays it any more (no teammate says yes to it) while I hear a teammate: I forget it as I forget any abandoned game,
        // and can open one again.
        XCTAssertFalse(engine.tick(now: now, present: ["p0"], joins: [], heard: ["p0"]))
        XCTAssertNotNil(engine.state)
        let after = now.addingTimeInterval(PlazaDraw.abandonedAfter + 0.1)
        XCTAssertTrue(engine.tick(now: after, present: ["p0"], joins: [], heard: ["p0"]), "the abandoned older game is dropped")
        XCTAssertNil(engine.state)
        var watched = PlazaGameEngine(me: "bystander")
        XCTAssertTrue(watched.learn(received, from: "p0", now: now))
        _ = watched.tick(now: now, present: ["p0", "p1"], joins: ["p1"], heard: ["p0", "p1"])
        _ = watched.tick(now: after, present: ["p0", "p1"], joins: ["p1"], heard: ["p0", "p1"])
        XCTAssertNotNil(watched.state, "a game someone still plays is kept")
        // Bounds as for this version's own payload; and the older payload belongs to the older kind only.
        var broken = received
        broken[keyPath: field]?.chips = [99, 0, 0]
        XCTAssertNil(PlazaGame.accepted(broken, now: now))
        var misplaced = game(players: 3)
        misplaced[keyPath: field] = State(players: 3)
        XCTAssertNil(PlazaGame.accepted(misplaced, now: now), "this version's kind never carries the older payload")
        var otherKind = received   // the "chip" payload under "chip2" and the other way round
        otherKind.kind = rawKind == PlazaGameKind.legacyChip ? PlazaGameKind.legacyChip2 : PlazaGameKind.legacyChip
        XCTAssertNil(PlazaGame.accepted(otherKind, now: now), "each older kind carries its own payload only")
        // The older versions play 24 cards whatever the table: this version's bound (33 - players) must not widen what it keeps.
        var tooMany = received
        tooMany[keyPath: field]?.takers = Array(repeating: 0, count: C.legacyCardsInPlay + 1)
        XCTAssertNil(PlazaGame.accepted(tooMany, now: now), "the older games end at the 24th take")
        var recruiting = PlazaGameState(id: "g", kind: rawKind, host: "p0", opensAt: 1_800_000_000)
        XCTAssertNotNil(PlazaGame.accepted(recruiting, now: now))
        recruiting[keyPath: field] = State(players: 2)
        XCTAssertNil(PlazaGame.accepted(recruiting, now: now), "a recruiting game has no payload")
    }

    func testBombDrawAndBerryInvitationsAreUnchanged() {
        for kind in [PlazaGameKind.bomb, .draw, .berry] {
            var (_, guest, now) = invitation(kind)
            guest.answer(join: true, now: now)
            XCTAssertEqual(guest.joined, guest.state?.id, "\(kind)")
            let view = PlazaGameView.make(engine: guest, now: now, joinedCount: 1, canPlay: true, flash: nil, name: { $0 })
            XCTAssertNotEqual(view.card?.lines, [L(.ko).plazaGameUpdateNote], "\(kind)")
        }
    }
}

private extension PlazaGameState {
    func withEnd() -> PlazaGameState { var s = self; s.endedAt = 1; return s }
}
