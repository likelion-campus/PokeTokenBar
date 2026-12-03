import Foundation

/// The number auction ("숫자 경매"): its constants and the pure rules of what my hand shows. The game's name is `plazaAuctionGameName`; code says auction.
enum PlazaAuction {
    static let maxPlayers = 6, lowestCard = 1, highestCard = 15
    /// The reveal scene: the flip, when the point card starts to fly and how long it flies.
    static let flipAnimation: TimeInterval = 0.3, flyStart: TimeInterval = 0.8, flyAnimation: TimeInterval = 0.4

    /// How the point cards are drawn. PLACEHOLDER until the owner's pick (Task 11): the plain panel card.
    static let pointArt: PlazaAuctionPointArt = .plain

    /// A point card's label: "+8", "-3". The hyphen is ASCII: the body font (Galmuri14) has no U+2212.
    static func label(_ v: Int) -> String { v > 0 ? "+\(v)" : "-\(-v)" }

    /// The card that is selected after the hand changed: `previous` while still held, otherwise the nearest held value (a tie goes to the lower),
    /// and with no previous the middle of the hand (the lower middle for an even count). `hand` is ascending.
    static func selection(previous: Int?, hand: [Int]) -> Int? {
        guard !hand.isEmpty else { return nil }
        guard let previous else { return hand[(hand.count - 1) / 2] }
        if hand.contains(previous) { return previous }
        return hand.min { (abs($0 - previous), $0) < (abs($1 - previous), $1) }
    }

    /// The card `step` places along the hand from `selected`, clamped at the ends (no wrap). A `selected` that is not held counts from the nearest card.
    static func moved(_ selected: Int, by step: Int, hand: [Int]) -> Int {
        guard !hand.isEmpty else { return selected }
        let at = hand.firstIndex(of: selected) ?? hand.firstIndex(of: selection(previous: selected, hand: hand) ?? selected) ?? 0
        return hand[min(max(at + step, 0), hand.count - 1)]
    }
}

// MARK: - Shared state

/// The dealer's record of a number auction, carried in `PlazaGameState.auction`. The point cards, the cards taken out at two players, who took what and
/// every hand and score are worked out by every Mac from the seed and `rows`; a pick stays hidden on its sender's presence until the dealer writes the reveal.
struct PlazaAuctionState: Codable, Hashable, Sendable {
    /// One per revealed round, by seat; 0: no card (not playing at that reveal). `rows.count` is the round in play.
    var rows: [[Int]] = []
    /// Seats the dealer waited for and played the smallest card for in the last reveal, ascending.
    var auto: [Int] = []
    /// By seat: timeouts in a row; `PlazaAuction.awayAfter` means away.
    var timeouts: [Int]
    /// Seats out of the game, ascending; written once, with the end.
    var left: [Int] = []
    /// +1 with every write.
    var step = 0

    init(players: Int) {
        timeouts = Array(repeating: 0, count: max(players, 0))
    }
}

/// One pick, as its sender's screen showed it. Rides that machine's presence.
struct PlazaAuctionBid: Codable, Hashable, Sendable {
    /// `PlazaGameState.id`.
    var game: String
    /// The revealed rounds on the sender's screen: the round in play.
    var round: Int
    /// 1...15; 0 only says "I'm back".
    var card: Int

    /// A received bid, or nil when any field is out of bounds.
    static func accepted(_ b: PlazaAuctionBid?) -> PlazaAuctionBid? {
        guard let b, !b.game.isEmpty, b.game.utf8.count <= TeamWire.maxFieldBytes,
              (0..<PlazaAuction.maxRounds).contains(b.round), (0...PlazaAuction.highestCard).contains(b.card) else { return nil }
        return b
    }
}

/// What every seat took, by seat, in the order won; `pot` is what cancelled rounds carry to the next; `nobody` is what belongs to no one at the end.
struct PlazaAuctionOutcome: Equatable {
    var taken: [[Int]]
    var pot: [Int]
    var nobody: [Int]
}

struct PlazaAuctionStanding: Equatable {
    var id: String
    var seat: Int
    var taken: [Int]
    var score: Int
    var left: Bool
}

// MARK: - Rules

extension PlazaAuction {
    static let pointCards = Array(1...10) + Array(-5 ... -1), twoPlayerRemoved = 3
    static let maxRounds = 15
    static let pickSeconds: TimeInterval = 15, revealSeconds: TimeInterval = 2.5, resultSeconds: TimeInterval = 8
    static let awayAfter = 2, ranksLeavers = false, maxStep = 1_000

    /// 15 rounds; 12 at two players, whose 3 removed point cards are not played.
    static func rounds(players: Int) -> Int { players == 2 ? maxRounds - twoPlayerRemoved : maxRounds }

    /// The point cards shuffled by the seed. Integer arithmetic only, so every system deals the same.
    private static func shuffledPoints(seed: UInt64) -> [Int] {
        var a = pointCards
        var g = PlazaSplitMix64(seed: seed ^ 0xA0C7_10A5)
        for i in stride(from: a.count - 1, to: 0, by: -1) { a.swapAt(i, Int(g.next() % UInt64(i + 1))) }
        return a
    }

    /// The point cards in play, in the order they are turned.
    static func points(seed: UInt64, players: Int) -> [Int] { Array(shuffledPoints(seed: seed).prefix(rounds(players: players))) }

    /// The point cards nobody sees, ascending; empty above two players.
    static func removedPoints(seed: UInt64, players: Int) -> [Int] { shuffledPoints(seed: seed).dropFirst(rounds(players: players)).sorted() }

    /// The number cards a seat does not hold, ascending: 3 at two players, none above.
    static func removedCards(seed: UInt64, players: Int, seat: Int) -> [Int] {
        guard players == 2 else { return [] }
        var a = Array(lowestCard...highestCard)
        var g = PlazaSplitMix64(seed: seed ^ 0x5EA7_C0DE &+ UInt64(seat))
        for i in stride(from: a.count - 1, to: 0, by: -1) { a.swapAt(i, Int(g.next() % UInt64(i + 1))) }
        return a.suffix(twoPlayerRemoved).sorted()
    }

    /// The cards a seat still holds, ascending: 1...15 minus the removed and the played.
    static func hand(_ s: PlazaGameState, seat: Int) -> [Int] {
        let gone = Set(removedCards(seed: s.seed, players: s.players.count, seat: seat) + (s.auction?.rows ?? []).compactMap { $0.indices.contains(seat) ? $0[seat] : nil })
        return (lowestCard...highestCard).filter { !gone.contains($0) }
    }

    /// The card played for a seat that did not pick: the smallest.
    static func autoCard(_ hand: [Int]) -> Int? { hand.min() }

    /// The seat that takes the pot. A value played by more than one seat is cancelled; of those left, the highest wins when `potSum` is 0 or more
    /// and the lowest when it is below 0. 0 is no card. nil: every card cancelled.
    static func winner(bids: [Int], potSum: Int) -> Int? {
        var counts: [Int: Int] = [:]
        for v in bids where v != 0 { counts[v, default: 0] += 1 }
        let alive = bids.indices.filter { bids[$0] != 0 && counts[bids[$0]] == 1 }
        return potSum >= 0 ? alive.max { bids[$0] < bids[$1] } : alive.min { bids[$0] < bids[$1] }
    }

    /// Replays the revealed rows: the pot is the carried cards plus the round's card, the winner takes all, a cancelled round carries it on.
    /// With `ended` the carried cards and the card of the round in play belong to nobody.
    static func outcome(rows: [[Int]], points: [Int], ended: Bool) -> PlazaAuctionOutcome {
        var taken = [[Int]](repeating: [], count: rows.map(\.count).max() ?? 0)
        var pot: [Int] = []
        for (round, bids) in rows.enumerated() where points.indices.contains(round) {
            pot.append(points[round])
            if let seat = winner(bids: bids, potSum: pot.reduce(0, +)), taken.indices.contains(seat) {
                taken[seat] += pot
                pot = []
            }
        }
        guard ended else { return PlazaAuctionOutcome(taken: taken, pot: pot, nobody: []) }
        if points.indices.contains(rows.count) { pot.append(points[rows.count]) }
        return PlazaAuctionOutcome(taken: taken, pot: [], nobody: pot)
    }

    static func outcome(_ s: PlazaGameState) -> PlazaAuctionOutcome {
        guard let a = s.auction else { return PlazaAuctionOutcome(taken: [], pot: [], nobody: []) }
        var o = outcome(rows: a.rows, points: points(seed: s.seed, players: s.players.count), ended: s.endedAt != nil)
        o.taken += [[Int]](repeating: [], count: max(0, s.players.count - o.taken.count))
        return o
    }

    /// Highest score first, then id; seats that left come last unless `ranksLeavers`.
    static func standings(_ s: PlazaGameState) -> [PlazaAuctionStanding] {
        guard let a = s.auction else { return [] }
        let taken = outcome(s).taken
        let rows = s.players.indices.map { seat in
            PlazaAuctionStanding(id: s.players[seat], seat: seat, taken: taken[seat], score: taken[seat].reduce(0, +), left: a.left.contains(seat))
        }
        return rows.sorted {
            if !ranksLeavers, $0.left != $1.left { return !$0.left }
            return $0.score != $1.score ? $0.score > $1.score : $0.id < $1.id
        }
    }

    // MARK: Moves

    /// Seats still waited for: playing, and fewer than `awayAfter` timeouts in a row.
    static func active(_ a: PlazaAuctionState, playing: Set<Int>) -> Set<Int> {
        Set(a.timeouts.indices.filter { playing.contains($0) && a.timeouts[$0] < awayAfter })
    }

    /// The dealer's reveal of the round in play: each playing seat's card from `bids` (seat -> a card in its hand), the smallest for every other
    /// playing seat, 0 for the rest. A seat with a bid: timeouts 0; a waited-for seat without one: +1 (max `awayAfter`) and into `auto`; an away
    /// seat: unchanged. The last round ends the game in the same write. A bid that is not a playing seat's held card counts as no bid. nil only when the state allows no reveal.
    static func revealed(_ s: PlazaGameState, bids: [Int: Int], playing: Set<Int>, at t: Double) -> PlazaGameState? {
        guard let a = s.auction, s.endedAt == nil, a.rows.count < rounds(players: s.players.count), a.timeouts.count == s.players.count else { return nil }
        // A bid that is not a playing seat's held card counts as no bid: that seat gets its smallest card and a timeout.
        let bids = bids.filter { playing.contains($0.key) && a.timeouts.indices.contains($0.key) && hand(s, seat: $0.key).contains($0.value) }
        let waited = active(a, playing: playing)
        var n = a
        n.auto = []
        var row = [Int](repeating: 0, count: s.players.count)
        for seat in row.indices where playing.contains(seat) {
            if let card = bids[seat] {
                row[seat] = card
                n.timeouts[seat] = 0
            } else {
                row[seat] = autoCard(hand(s, seat: seat)) ?? 0
                if waited.contains(seat) {
                    n.timeouts[seat] = min(n.timeouts[seat] + 1, awayAfter)
                    n.auto.append(seat)
                }
            }
        }
        n.rows.append(row)
        n.step += 1
        var next = s
        next.auction = n
        guard n.rows.count >= rounds(players: s.players.count) else { return next }
        next = ended(next, playing: playing, at: t)
        next.auction?.step = n.step
        return next
    }

    /// An away seat pressed a key: it plays again. nil when the seat is not away (the same return twice changes nothing).
    static func returned(_ s: PlazaGameState, seat: Int) -> PlazaGameState? {
        guard var a = s.auction, s.endedAt == nil, a.timeouts.indices.contains(seat), a.timeouts[seat] >= awayAfter else { return nil }
        a.timeouts[seat] = 0
        a.step += 1
        var next = s
        next.auction = a
        return next
    }

    /// Ends at `t`. `left` is every seat not in `playing`, written here only; cards on the table stay with nobody. The winner is the single best
    /// ranked score, nil on a tie.
    static func ended(_ s: PlazaGameState, playing: Set<Int>, at t: Double) -> PlazaGameState {
        var next = s
        next.endedAt = t
        guard var a = s.auction else { return next }
        a.left = s.players.indices.filter { !playing.contains($0) }
        a.step = min(a.step + 1, maxStep)
        next.auction = a
        let ranked = standings(next).filter { ranksLeavers || !$0.left }
        if let first = ranked.first, ranked.dropFirst().first?.score != first.score { next.winner = first.id }
        return next
    }

    // MARK: Received payload

    /// Bounds on a received payload. nil drops the whole game state.
    static func accepted(_ a: PlazaAuctionState, players: Int, seed: UInt64) -> PlazaAuctionState? {
        func ascending(_ v: [Int]) -> Bool {
            v.allSatisfy { (0..<players).contains($0) } && zip(v, v.dropFirst()).allSatisfy { $0 < $1 }
        }
        guard (2...maxPlayers).contains(players), a.rows.count <= rounds(players: players),
              a.rows.allSatisfy({ $0.count == players && $0.allSatisfy { (0...highestCard).contains($0) } }),
              a.timeouts.count == players, a.timeouts.allSatisfy({ (0...awayAfter).contains($0) }),
              ascending(a.auto), ascending(a.left), (a.rows.count...maxStep).contains(a.step) else { return nil }
        for seat in 0..<players {
            let played = a.rows.map { $0[seat] }.filter { $0 != 0 }
            guard Set(played).count == played.count, Set(played).isDisjoint(with: removedCards(seed: seed, players: players, seat: seat)) else { return nil }
        }
        return a
    }

    // MARK: Ordering

    /// For `PlazaGame.precedes`: [step]; [-1] for no payload.
    static func keys(_ a: PlazaAuctionState?) -> [Double] {
        guard let a else { return [-1] }
        return [Double(a.step)]
    }

    /// The last tie-break of `precedes`: the payload's own text, so two different copies never tie both ways.
    static func tie(_ a: PlazaAuctionState?) -> String {
        guard let a else { return "" }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(a)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
}

extension PlazaGameKind {
    /// The kinds the menu lists. The number auction is hidden until its table and controller are wired (Task 12 deletes this).
    static var offered: [PlazaGameKind] { allCases.filter { $0 != .auction } }
}
