import XCTest
@testable import PokeTokenBar

/// Chip pass's rules: the deck, the score, the standings and the bounds on what arrives from other Macs.
final class PlazaChipTests: XCTestCase {
    typealias C = PlazaChip
    typealias State = PlazaChipState

    private func game(players: Int = 3, seed: UInt64 = 7, _ edit: (inout State) -> Void = { _ in }) -> PlazaGameState {
        var s = PlazaGameState(id: "g", kind: "chip", host: "p0", opensAt: 1_800_000_000, startsAt: 1_800_000_030,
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
        XCTAssertEqual(C.removed(seed: 1), Array(C.deck(seed: 1).suffix(9)).sorted())
        XCTAssertEqual(C.removed(seed: 1).count, 9)
        XCTAssertGreaterThanOrEqual(Set((1...20).map { C.deck(seed: UInt64($0)) }).count, 2)
    }

    /// Pinned on the Mac; the Windows run proves the same cards are dealt there.
    func testTheSameSeedDealsTheSameCardsOnEverySystem() {
        XCTAssertEqual(fnv1a64(C.deck(seed: 7)), 10005529568408983296)
        XCTAssertEqual(fnv1a64(Array(C.deck(seed: 7).prefix(5))), 15456712547112591360)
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
        XCTAssertNil(C.card(game { $0.takers = Array(repeating: 0, count: 24) }))
    }

    /// Seats without cards score minus their chips: a -1, b -8 (left), c -5.
    func testStandingsRankLowestFirstAndPutLeaversLast() {
        let s = game { $0.chips = [1, 8, 5]; $0.left = [1] }
        let rows = C.standings(s)
        XCTAssertEqual(rows.map(\.id), ["p2", "p0", "p1"])
        XCTAssertEqual(rows.map(\.score), [-5, -1, -8])
        XCTAssertEqual(rows.map(\.left), [false, false, true])
    }

    func testAPayloadOutOfBoundsIsRefused() {
        func ok(_ players: Int = 3, _ edit: (inout State) -> Void) -> Bool {
            var c = State(players: players)
            edit(&c)
            return C.accepted(c, players: players) != nil
        }
        XCTAssertTrue(ok(7) { _ in })
        XCTAssertTrue(ok { $0.takers = Array(repeating: 2, count: 24) })
        XCTAssertFalse(ok(8) { _ in })
        XCTAssertFalse(ok { $0.takers = Array(repeating: 0, count: 25) })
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
}
