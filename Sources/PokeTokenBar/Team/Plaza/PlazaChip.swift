import Foundation

/// Chip pass (싫어요, 아니 좋아요): the plaza's fourth minigame. A numbered card lies in the middle; the player whose turn it is pays one
/// chip to pass or takes the card with the chips on it; a run of consecutive cards counts only its lowest; the lowest score wins.
/// This file holds the pure rules, the shared state and the bounds on what arrives from other Macs. The code name is chip.
enum PlazaChip {
    static let maxPlayers = 7, lowestCard = 3, highestCard = 35
    /// A pass flies the chip over `passAnimation`; a take slides the card and its chips to the taker's hand over `takeAnimation`, and the next card
    /// unfolds over what is left of `restSeconds` (`PlazaChipLocal.swift`).
    static let passAnimation: TimeInterval = 0.25, takeAnimation: TimeInterval = 0.4
    /// How the chip is drawn: the copper relic's picture (the owner's pick from the rendered sheet, candidate 4), the drawn disc until it has been
    /// fetched or when it cannot be. The picture comes from the item picture path at runtime, never from the bundle.
    static let art: PlazaChipArt = .item(chipItem)
    static let chipItem = "relic-copper"
    /// The picture's black outline swapped for a darker tone of its body, as `PlazaThrowItems.balloonOutline` does for the balloon (measured from the
    /// downloaded picture: its only grey outline colour is (49, 49, 49); its body is (206, 148, 49); the tone is the body x 0.42, whole bytes).
    static let chipOutline: [(from: PlazaRGBA, to: PlazaRGBA)] = [(PlazaRGBA(r: 49, g: 49, b: 49, a: 255), PlazaRGBA(r: 86, g: 62, b: 20, a: 255))]
    /// The downloaded item picture as the chip draws it: trimmed to what shows, the outline swapped. nil for an empty picture.
    static func chipPicture(_ item: PlazaImage) -> PlazaImage? {
        PlazaThrowItems.trimmed(item.pixels).map { PlazaImage(bitmap: PlazaThrowItems.swapped($0, chipOutline)) }
    }

    /// What the screen shows beyond the rules; each is one designer's call, so changing it costs one line (spec §13).
    /// `seatScore` (an opponent's points on its seat while the game runs) is off on the user's word of 2026-12-02; my own points always show.
    enum Shows {
        static let seatScore = false, scoreIfTaken = true, neighbourRim = true, compressRuns = true, emptyPot = true, removedCards = true
        /// How a hidden card's tile and the face-down tile look: a dark slate tile, a violet mark and tile, or a "숨김" caption and a striped tile.
        enum HiddenLook { case slate, violet, caption }
        static let hiddenLook = HiddenLook.slate
    }

    /// The colour of a card's bands: 3 green, 35 red (`PlazaCardFace.bandColor`).
    static func bandColor(_ n: Int) -> PlazaColor { PlazaCardFace.bandColor(n, in: lowestCard...highestCard) }

    /// The cards in ascending runs of consecutive numbers: `[27, 12, 14, 13]` is `[[12, 13, 14], [27]]`.
    static func runs(_ cards: [Int]) -> [[Int]] {
        var out: [[Int]] = []
        for card in cards.sorted() {
            if let last = out.last?.last, card == last + 1 { out[out.count - 1].append(card) } else { out.append([card]) }
        }
        return out
    }

    /// The sum of each run's lowest card, minus the chips. Lower is better.
    static func score(cards: [Int], chips: Int) -> Int {
        runs(cards).reduce(0) { $0 + ($1.first ?? 0) } - chips
    }
}

// MARK: - Shared state

/// The dealer's record of a chip pass game, carried in `PlazaGameState.chip`. Card faces are never sent: every Mac works the table out
/// from the seed and `takers`.
struct PlazaChipState: Codable, Hashable, Sendable {
    /// The seat that took each card, in order; `takers.count` is how many cards are gone.
    var takers: [Int] = []
    /// By seat.
    var chips: [Int]
    /// Chips on the card in the middle.
    var pot = 0
    var turn = 0
    /// By seat: timeouts in a row; `PlazaChip.awayAfter` means away.
    var timeouts: [Int]
    /// By seat: the serial of the last choice acted on (0: none).
    var handled: [Int]
    /// Seats out of the game, ascending; written once, with the end.
    var left: [Int] = []
    /// true: every seat holds one of the cards left out, hidden from the others until the end and scored with its hand
    /// (`PlazaChip.hiddenCards`). The host writes it when it locks; a game locked by v2.5.649 or older has none (nil, never encoded).
    var hidden: Bool?
    var last: Event?
    /// +1 with every write; a choice names the step it saw.
    var step = 0

    struct Event: Codable, Hashable, Sendable {
        var seat: Int
        var take: Bool
        var cause: Cause
        var card: Int
        var chips: Int
        var step: Int
    }

    enum Cause: String, Codable, Sendable {
        case chose, timeout
        /// The dealer's take for a holder without chips.
        case noChips
    }

    init(players: Int) {
        chips = Array(repeating: PlazaChip.startingChips(players: players), count: max(players, 0))
        timeouts = Array(repeating: 0, count: max(players, 0))
        handled = Array(repeating: 0, count: max(players, 0))
    }
}

/// One choice (Right takes, Left passes), as its sender's screen showed it. Rides that machine's presence.
struct PlazaChipChoice: Codable, Hashable, Sendable {
    /// `PlazaGameState.id`.
    var game: String
    /// `PlazaChipState.step` on my screen.
    var step: Int
    var take: Bool
    /// 1, 2, ... per game.
    var serial: Int

    /// A received choice, or nil when any field is out of bounds.
    static func accepted(_ c: PlazaChipChoice?) -> PlazaChipChoice? {
        guard let c, !c.game.isEmpty, c.game.utf8.count <= TeamWire.maxFieldBytes,
              (0...PlazaChip.maxStep).contains(c.step), (1...PlazaChip.maxSerial).contains(c.serial) else { return nil }
        return c
    }
}

struct PlazaChipStanding: Equatable {
    var id: String
    var seat: Int
    var cards: Int
    var chips: Int
    var score: Int
    var left: Bool
}

// MARK: - Rules

extension PlazaChip {
    static let cardsInPlay = 24, awayAfter = 2, ranksLeavers = false, maxStep = 100_000, maxSerial = 1_000_000
    static let turnSeconds: TimeInterval = 15, forcedTakeSeconds: TimeInterval = 1.5, maxPlaySeconds: TimeInterval = 600
    static let resultSeconds: TimeInterval = 8
    /// The turn seat's spotlight breathes: one step each `turnPulseBeat` through `turnPulse` (how bright, 1 is full), 1.2 s a round. It stays at
    /// the first level while the pulse does not run (Reduce Motion).
    static let turnPulseBeat: TimeInterval = 0.2
    static let turnPulse: [CGFloat] = [1, 0.85, 0.7, 0.55, 0.7, 0.85]

    /// 11 chips for 2 to 5 players, 9 for 6, 7 for 7.
    static func startingChips(players: Int) -> Int { players <= 5 ? 11 : (players == 6 ? 9 : 7) }

    /// The shuffled cards 3...35 for the seed; the first `cardsInPlay` are played. Integer arithmetic only, so every system deals the same.
    static func deck(seed: UInt64) -> [Int] {
        var a = Array(lowestCard...highestCard)
        var g = PlazaSplitMix64(seed: seed ^ 0xC41F_0A55)
        for i in stride(from: a.count - 1, to: 0, by: -1) { a.swapAt(i, Int(g.next() % UInt64(i + 1))) }
        return a
    }

    /// The seat that plays first, drawn from the seed (the host writes it into `turn` when it locks the game). Integer arithmetic only.
    static func firstSeat(seed: UInt64, players: Int) -> Int {
        var g = PlazaSplitMix64(seed: seed ^ 0xF125_7EA7)
        return players > 1 ? Int(g.next() % UInt64(players)) : 0
    }

    /// The cards left out of play, ascending.
    static func removed(seed: UInt64) -> [Int] { deck(seed: seed).suffix(highestCard - lowestCard + 1 - cardsInPlay).sorted() }

    /// Each seat's hidden card in a game that deals them (`PlazaChipState.hidden`): the first `players` of the cards left out, in the deck's
    /// order. Empty in a game without them. Like the deck, every system works it out from the seed; the faces are never sent.
    static func hiddenCards(_ s: PlazaGameState) -> [Int] {
        guard s.chip?.hidden == true else { return [] }
        return Array(deck(seed: s.seed).suffix(highestCard - lowestCard + 1 - cardsInPlay).prefix(s.players.count))
    }

    /// The cards nobody holds: the ones left out, less the hidden cards; ascending.
    static func removed(_ s: PlazaGameState) -> [Int] {
        let hidden = hiddenCards(s)
        return removed(seed: s.seed).filter { !hidden.contains($0) }
    }

    /// What each seat is scored on: the cards it took and its hidden card, ascending.
    static func scored(_ s: PlazaGameState) -> [[Int]] {
        let hidden = hiddenCards(s)
        return hands(s).enumerated().map { seat, hand in (hand + (hidden.indices.contains(seat) ? [hidden[seat]] : [])).sorted() }
    }

    /// The card in the middle; nil when all are taken or there is no payload.
    static func card(_ s: PlazaGameState) -> Int? {
        guard let c = s.chip, c.takers.count < cardsInPlay else { return nil }
        return deck(seed: s.seed)[c.takers.count]
    }

    /// Each seat's cards, ascending; empty without a payload.
    static func hands(_ s: PlazaGameState) -> [[Int]] {
        guard let c = s.chip else { return [] }
        let d = deck(seed: s.seed)
        var hands = [[Int]](repeating: [], count: s.players.count)
        for (i, seat) in c.takers.enumerated() where hands.indices.contains(seat) && d.indices.contains(i) { hands[seat].append(d[i]) }
        return hands.map { $0.sorted() }
    }

    /// Lowest score first, then id; seats that left come last unless `ranksLeavers`.
    static func standings(_ s: PlazaGameState) -> [PlazaChipStanding] {
        guard let c = s.chip else { return [] }
        let hands = hands(s), scored = scored(s)
        let rows = s.players.indices.map { seat in
            PlazaChipStanding(id: s.players[seat], seat: seat, cards: hands[seat].count, chips: c.chips.indices.contains(seat) ? c.chips[seat] : 0,
                              score: score(cards: scored[seat], chips: c.chips.indices.contains(seat) ? c.chips[seat] : 0), left: c.left.contains(seat))
        }
        return rows.sorted {
            if !ranksLeavers, $0.left != $1.left { return !$0.left }
            return $0.score != $1.score ? $0.score < $1.score : $0.id < $1.id
        }
    }

    // MARK: Moves

    /// Seats still taking turns: playing, and fewer than `awayAfter` timeouts in a row.
    static func active(_ c: PlazaChipState, playing: Set<Int>) -> Set<Int> {
        Set(c.timeouts.indices.filter { playing.contains($0) && c.timeouts[$0] < awayAfter })
    }

    /// The next active seat clockwise after `seat`, never `seat` itself; nil when there is none.
    static func nextSeat(after seat: Int, active: Set<Int>, seats: Int) -> Int? {
        guard seats > 1 else { return nil }
        return (1..<seats).map { (seat + $0) % seats }.first { active.contains($0) }
    }

    /// One write: step + 1. At the step cap the game ends instead, with no winner, at `t` (an end stamped in the past would be refused by
    /// every receiver once it is old enough, and the dealer would write it again).
    private static func stepped(_ s: PlazaGameState, playing: Set<Int>, at t: Double,
                                _ edit: (inout PlazaChipState) -> Void) -> PlazaGameState? {
        guard let c = s.chip else { return nil }
        if c.step >= maxStep { return ended(s, playing: playing, at: t, noWinner: true) }
        var next = s
        var n = c
        edit(&n)
        n.step += 1
        next.chip = n
        return next
    }

    /// A move needs the seat's turn, a live game, and a serial not yet acted on (nil: the dealer's own move).
    private static func canMove(_ s: PlazaGameState, seat: Int, serial: Int?) -> PlazaChipState? {
        guard let c = s.chip, s.endedAt == nil, c.turn == seat, c.chips.indices.contains(seat) else { return nil }
        if let serial, serial <= c.handled[seat] { return nil }
        return c
    }

    /// `seat` pays a chip and passes. `serial` nil: the dealer's timeout pass, which counts toward being away.
    static func passed(_ s: PlazaGameState, seat: Int, serial: Int?, playing: Set<Int>, at t: Double) -> PlazaGameState? {
        guard let c = canMove(s, seat: seat, serial: serial), c.chips[seat] > 0, let card = card(s) else { return nil }
        return stepped(s, playing: playing, at: t) {
            $0.chips[seat] -= 1
            $0.pot += 1
            if let serial { $0.timeouts[seat] = 0; $0.handled[seat] = serial } else { $0.timeouts[seat] = min($0.timeouts[seat] + 1, awayAfter) }
            $0.turn = nextSeat(after: seat, active: active($0, playing: playing), seats: $0.chips.count) ?? seat
            $0.last = .init(seat: seat, take: false, cause: serial == nil ? .timeout : .chose, card: card, chips: 0, step: $0.step + 1)
        }
    }

    /// `seat` takes the card and the chips on it and plays first on the next card. `serial` nil: the dealer takes for a seat with no chips.
    /// The 24th card ends the game in the same write.
    static func took(_ s: PlazaGameState, seat: Int, serial: Int?, playing: Set<Int>, at t: Double) -> PlazaGameState? {
        guard let c = canMove(s, seat: seat, serial: serial), serial != nil || c.chips[seat] == 0, let card = card(s) else { return nil }
        guard var next = stepped(s, playing: playing, at: t, {
            $0.takers.append(seat)
            $0.chips[seat] += $0.pot
            if let serial { $0.timeouts[seat] = 0; $0.handled[seat] = serial }
            $0.last = .init(seat: seat, take: true, cause: serial == nil ? .noChips : .chose, card: card, chips: $0.pot, step: $0.step + 1)
            $0.pot = 0
            if !active($0, playing: playing).contains(seat) {
                $0.turn = nextSeat(after: seat, active: active($0, playing: playing), seats: $0.chips.count) ?? seat
            }
        }) else { return nil }
        if next.endedAt == nil, (next.chip?.takers.count ?? 0) >= cardsInPlay {
            let step = next.chip?.step ?? 0
            next = ended(next, playing: playing, at: t)
            next.chip?.step = step
        }
        return next
    }

    /// The turn's time ran out: a pass that counts as a timeout. nil when the holder has no chips (the dealer takes instead).
    static func timedOut(_ s: PlazaGameState, playing: Set<Int>, at t: Double) -> PlazaGameState? {
        guard let c = s.chip else { return nil }
        return passed(s, seat: c.turn, serial: nil, playing: playing, at: t)
    }

    /// `turn` is not active (away, or left): the next active seat has it, nothing else moves.
    static func skipped(_ s: PlazaGameState, playing: Set<Int>, at t: Double) -> PlazaGameState? {
        guard let c = s.chip, s.endedAt == nil, !active(c, playing: playing).contains(c.turn),
              let to = nextSeat(after: c.turn, active: active(c, playing: playing), seats: c.chips.count) else { return nil }
        return stepped(s, playing: playing, at: t) { $0.turn = to }
    }

    /// An away seat pressed a key: it plays again. One return per serial.
    static func returned(_ s: PlazaGameState, seat: Int, serial: Int, playing: Set<Int>, at t: Double) -> PlazaGameState? {
        guard let c = s.chip, s.endedAt == nil, c.timeouts.indices.contains(seat), c.timeouts[seat] >= awayAfter, serial > c.handled[seat] else { return nil }
        return stepped(s, playing: playing, at: t) { $0.timeouts[seat] = 0; $0.handled[seat] = serial }
    }

    /// Ends at `t`. `left` is every seat not in `playing`, written here only; the pot stays ownerless. The winner is the single
    /// lowest ranked score, nil on a tie.
    static func ended(_ s: PlazaGameState, playing: Set<Int>, at t: Double) -> PlazaGameState { ended(s, playing: playing, at: t, noWinner: false) }

    private static func ended(_ s: PlazaGameState, playing: Set<Int>, at t: Double, noWinner: Bool) -> PlazaGameState {
        var next = s
        next.endedAt = t
        guard var c = s.chip else { return next }
        c.left = c.chips.indices.filter { !playing.contains($0) }
        c.step = min(c.step + 1, maxStep)
        next.chip = c
        let ranked = standings(next).filter { ranksLeavers || !$0.left }
        if !noWinner, let first = ranked.first, ranked.dropFirst().first?.score != first.score { next.winner = first.id }
        return next
    }

    // MARK: Received payload

    /// Bounds on a received payload. nil drops the whole game state.
    static func accepted(_ c: PlazaChipState, players: Int) -> PlazaChipState? {
        guard (1...maxPlayers).contains(players), c.takers.count <= cardsInPlay, c.takers.allSatisfy({ (0..<players).contains($0) }),
              c.chips.count == players, c.timeouts.count == players, c.handled.count == players,
              case let total = startingChips(players: players) * players,
              // each count is bounded before any sum: a received Int near the limit would trap the addition
              c.chips.allSatisfy({ (0...total).contains($0) }), (0...total).contains(c.pot), c.chips.reduce(0, +) + c.pot == total,
              (0..<players).contains(c.turn), c.timeouts.allSatisfy({ (0...awayAfter).contains($0) }),
              c.handled.allSatisfy({ (0...maxSerial).contains($0) }),
              c.left.allSatisfy({ (0..<players).contains($0) }), zip(c.left, c.left.dropFirst()).allSatisfy({ $0 < $1 }),
              (0...maxStep).contains(c.step) else { return nil }
        if let e = c.last {
            guard (0..<players).contains(e.seat), (lowestCard...highestCard).contains(e.card),
                  (0...startingChips(players: players) * players).contains(e.chips), (0...c.step).contains(e.step) else { return nil }
        }
        return c
    }

    // MARK: Ordering

    /// For `PlazaGame.precedes`: [step, hidden]; [-1, 0] for no payload. A copy passed on by a version that does not know `hidden` arrives
    /// without it: at the same step the copy that has it wins, so the rule a game was locked with does not drop out on the way.
    static func keys(_ c: PlazaChipState?) -> [Double] {
        guard let c else { return [-1, 0] }
        return [Double(c.step), c.hidden == true ? 1 : 0]
    }

    /// The last tie-break of `precedes`: the payload's own text, so two different copies never tie both ways.
    static func tie(_ c: PlazaChipState?) -> String {
        guard let c else { return "" }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(c)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
}

extension PlazaGameKind {
    /// Every kind but the bomb keeps its game when a player leaves: only the dealer ends it.
    var leavingKeepsTheGame: Bool { self != .bomb }
}
