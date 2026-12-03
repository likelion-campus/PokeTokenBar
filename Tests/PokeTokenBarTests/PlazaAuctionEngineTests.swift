import XCTest
@testable import PokeTokenBar

/// The number auction's engine: the dealer, the pick and reveal clocks and the bids, with several Macs' engines exchanging what they know.
/// Each Mac has its own wall clock (`skew`) and a receive `lag`. Same room as `PlazaChipEngineTests`, with a bid instead of a choice.
final class PlazaAuctionEngineTests: XCTestCase {
    private struct Entry {
        var time: Double
        var state: PlazaGameState?
        var bid: PlazaAuctionBid?
    }

    private struct Room {
        var engines: [String: PlazaGameEngine]
        var skew: [String: Double]
        /// A Mac hears the others' states and bids this much later.
        var lag: [String: Double] = [:]
        var gone: Set<String> = []
        /// Not heard from at all: it reaches nobody and nobody reaches it.
        var cutOff: Set<String> = []
        /// Closed plaza: never ticked, never learns, not in anyone's `present`, but connected, so its last copy is still heard.
        var closed: Set<String> = []
        var notJoining: Set<String> = []
        /// A made-up bid that rides this Mac's presence instead of its real one.
        var forged: [String: PlazaAuctionBid] = [:]
        var origin: Double = 1_800_000_000
        var ticks = 0
        var wrote: [String: Int] = [:]
        var sent: [String: [Entry]] = [:]

        var base: Double { origin + Double(ticks) / 10 }

        init(_ ids: [String], skew: [String: Double] = [:], seed: UInt64 = 348) {
            engines = Dictionary(uniqueKeysWithValues: ids.map { id in
                var e = PlazaGameEngine(me: id)
                e.makeSeed = { seed }
                return (id, e)
            })
            self.skew = skew
        }

        subscript(id: String) -> PlazaGameEngine {
            get { engines[id]! }
            set { engines[id] = newValue }
        }

        func now(_ id: String) -> Date { Date(timeIntervalSince1970: base + (skew[id] ?? 0)) }
        var live: [String] { engines.keys.sorted().filter { !gone.contains($0) && !closed.contains($0) } }
        var dealt: PlazaGameState? { engines["a"]!.state }
        func auction(_ id: String = "a") -> PlazaAuctionState? { engines[id]!.state?.auction }
        func rows(_ id: String = "a") -> Int { auction(id)?.rows.count ?? 0 }
        func phase(_ id: String) -> PlazaAuctionPhase? { engines[id]!.auctionPhase(now: now(id)) }

        func present(for id: String) -> Set<String> {
            cutOff.contains(id) ? [] : Set(engines.keys).subtracting(gone).subtracting(cutOff).subtracting(closed).subtracting([id])
        }

        func heard(for id: String) -> Set<String> {
            cutOff.contains(id) ? [] : Set(engines.keys).subtracting(gone).subtracting(cutOff).subtracting([id])
        }

        func joins(for id: String) -> Set<String> {
            present(for: id).filter { engines[$0]!.joined != nil && engines[$0]!.joined == engines[id]!.state?.id && !notJoining.contains($0) }
        }

        func hears(_ id: String, _ other: String) -> Bool { heard(for: id).contains(other) && heard(for: other).contains(id) }

        func entry(for id: String, from other: String) -> Entry? {
            sent[other]?.last { $0.time + (lag[id] ?? 0) <= base + 1e-5 }
        }

        mutating func publish(_ id: String) {
            let e = engines[id]!
            let next = Entry(time: base, state: e.state, bid: forged[id] ?? e.auctionBid)
            if let last = sent[id]?.last, last.state == next.state, last.bid == next.bid { return }
            sent[id, default: []].append(next)
        }

        mutating func hearAll() {
            for id in live {
                for other in present(for: id) { if let j = engines[other]?.joined { engines[id]!.heardPlaying(j) } }
                for other in engines.keys.sorted() where other != id && !gone.contains(other) && hears(id, other) {
                    if let e = entry(for: id, from: other) { engines[id]!.learn(e.state, from: other, now: now(id)) }
                }
            }
        }

        mutating func tick() {
            ticks += 1
            for id in live {
                var bids: [String: PlazaAuctionBid] = [:]
                for other in engines.keys where other != id && hears(id, other) { if let b = entry(for: id, from: other)?.bid { bids[other] = b } }
                let heard = heard(for: id)
                if engines[id]!.tick(now: now(id), present: present(for: id), joins: joins(for: id), connected: !heard.isEmpty,
                                     heard: heard, bids: bids) { wrote[id, default: 0] += 1 }
                publish(id)
            }
            hearAll()
        }

        mutating func run(for seconds: Double) { run(to: base + seconds) }

        mutating func run(to t: Double) { while base < t - 1e-5 { tick() } }

        /// Opens an auction by `host`, the others (but `notJoining`) join, the host locks. Returns the base time of the lock.
        @discardableResult
        mutating func start(host: String = "a") -> Double {
            _ = engines[host]!.open(.auction, now: now(host))
            publish(host)
            tick()
            for id in live where id != host && !notJoining.contains(id) { engines[id]!.answer(join: true, now: now(id)) }
            tick()
            engines[host]!.requestStart()
            for _ in 0..<20 where engines[host]!.state?.startsAt == nil { tick() }
            wrote = [:]
            return base
        }

        @discardableResult
        mutating func bid(_ id: String, card: Int) -> PlazaAuctionAnswer {
            let r = engines[id]!.bidAuction(card: card, now: now(id))
            publish(id)
            return r
        }

        /// The `index`th card of `id`'s hand as `id`'s own engine sees it.
        func card(_ id: String, _ index: Int = 0) -> Int {
            let s = engines[id]!.state!
            return PlazaAuction.hand(s, seat: s.players.firstIndex(of: id)!)[index]
        }

        mutating func forge(_ id: String, bid: PlazaAuctionBid) {
            forged[id] = bid
            publish(id)
        }

        mutating func leave(_ id: String) {
            engines[id]!.leave(now: now(id), present: present(for: id))
            publish(id)
            closed.insert(id)
        }

        /// Ticks until `stop` or `limit` seconds, each Mac (but `silent`) bidding `delay` s into its own pick.
        mutating func drive(limit: Double, delay: Double = 2, silent: Set<String> = [], stop: (Room) -> Bool = { _ in false }) {
            let end = base + limit
            while base < end - 1e-5, !stop(self) {
                tick()
                for id in live where !silent.contains(id) {
                    guard let s = engines[id]!.state, let a = s.auction, s.endedAt == nil, let seat = s.players.firstIndex(of: id),
                          let left = engines[id]!.auctionPickLeft(now: now(id)), left <= PlazaAuction.pickSeconds - delay + 1e-5 else { continue }
                    let hand = PlazaAuction.hand(s, seat: seat)
                    guard !hand.isEmpty else { continue }
                    bid(id, card: hand[(a.rows.count + seat) % hand.count])
                }
            }
        }
    }

    // MARK: - Games

    func testFourPlayersPlayAGameToTheEnd() throws {
        var room = Room(["a", "b", "c", "d"])
        room.start()
        room.drive(limit: 400, stop: { $0.dealt?.endedAt != nil })
        room.run(for: PlazaAuction.revealSeconds + 0.5)   // the last reveal scene, then the result
        let s = try XCTUnwrap(room.dealt)
        XCTAssertNotNil(s.endedAt)
        XCTAssertEqual(s.auction?.rows.count, 15)
        XCTAssertEqual(s.auction?.auto, [], "every bid came in time")
        XCTAssertEqual(Set(room.live.map { room[$0].state }).count, 1, "every Mac holds the same state")
        let standings = PlazaAuction.standings(s)
        for id in room.live { XCTAssertEqual(PlazaAuction.standings(room[id].state!), standings) }
        for id in room.live { XCTAssertEqual(room.phase(id), .over, id) }
        for id in ["b", "c", "d"] { XCTAssertEqual(room.wrote[id] ?? 0, 0, "only the dealer writes") }
    }

    func testThePickWaitsForTheCountdownAndTheRevealScene() {
        var room = Room(["a", "b", "c"])
        let lock = room.start()
        room.run(to: lock + 2.9)
        XCTAssertEqual(room.bid("b", card: room.card("b")), .ignored)
        room.run(to: lock + 3.1)
        XCTAssertEqual(room.phase("b"), .picking)
        XCTAssertEqual(room.bid("a", card: room.card("a")), .sent)
        XCTAssertEqual(room.bid("b", card: room.card("b")), .sent)
        XCTAssertEqual(room.bid("c", card: room.card("c")), .sent)
        while room.rows() == 0 { room.tick() }
        let seen = room.base
        room.run(to: seen + 2.4)
        guard case .reveal? = room.phase("b") else { return XCTFail("still the reveal scene: \(String(describing: room.phase("b")))") }
        XCTAssertEqual(room.bid("b", card: room.card("b")), .ignored)
        room.run(to: seen + 2.6)
        XCTAssertEqual(room.bid("b", card: room.card("b")), .sent)
    }

    func testAllBidsRevealWithoutWaiting() throws {
        var room = Room(["a", "b", "c"])
        let lock = room.start()
        room.run(to: lock + 3.1)
        let cards = ["a", "b", "c"].map { room.card($0) }
        for (i, id) in ["a", "b", "c"].enumerated() { room.bid(id, card: cards[i]) }
        room.run(for: 0.3)
        let a = try XCTUnwrap(room.auction())
        XCTAssertEqual(a.rows, [cards])
        XCTAssertEqual(a.auto, [])
        XCTAssertEqual(a.timeouts, [0, 0, 0])
    }

    func testATimeoutPlaysTheSmallestAndAnAwaySeatIsNotWaitedFor() throws {
        var room = Room(["a", "b", "c"])
        let lock = room.start()
        room.drive(limit: 60, silent: ["c"], stop: { $0.rows() == 1 })
        XCTAssertEqual(room.base - lock, PlazaGame.countdownSeconds + PlazaAuction.pickSeconds, accuracy: 0.3, "the dealer waited the whole pick for c")
        var a = try XCTUnwrap(room.auction())
        XCTAssertEqual(a.rows[0][2], 1, "the smallest card")
        XCTAssertEqual(a.auto, [2])
        XCTAssertEqual(a.timeouts, [0, 0, 1])
        room.drive(limit: 60, silent: ["c"], stop: { $0.rows() == 2 })
        a = try XCTUnwrap(room.auction())
        XCTAssertEqual(a.rows[1][2], 2)
        XCTAssertEqual(a.timeouts, [0, 0, 2], "away")
        let second = room.base
        room.drive(limit: 60, silent: ["c"], stop: { $0.rows() == 3 })
        a = try XCTUnwrap(room.auction())
        XCTAssertLessThan(room.base - second, PlazaAuction.revealSeconds + 2 + 0.5, "an away seat is not waited for")
        XCTAssertEqual(a.rows[2][2], 3, "still played for")
        XCTAssertEqual(a.auto, [])
        XCTAssertEqual(a.timeouts, [0, 0, 2])
    }

    func testAnArrowBringsAnAwaySeatBackAndItMayStillBid() throws {
        var room = Room(["a", "b", "c"])
        room.start()
        room.drive(limit: 120, silent: ["c"], stop: { $0.rows() == 2 })
        XCTAssertEqual(room.auction()?.timeouts, [0, 0, 2])
        let seen = room.base
        room.run(to: seen + 2.6)
        room.bid("a", card: room.card("a"))
        room.bid("b", card: room.card("b"))
        XCTAssertEqual(room.bid("c", card: 5), .back, "whatever the card")
        room.run(for: 0.3)
        XCTAssertEqual(room.auction()?.timeouts, [0, 0, 0])
        XCTAssertEqual(room.rows(), 2, "c is waited for again")
        XCTAssertEqual(room.bid("c", card: 5), .sent)
        room.run(for: 0.3)
        XCTAssertEqual(room.rows(), 3)
        XCTAssertEqual(room.auction()?.rows[2][2], 5)
        XCTAssertEqual(room.auction()?.auto, [])
    }

    /// Review Focus 2.
    func testABidForAnOldRoundIsNeverPlayedInTheNextOne() throws {
        var room = Room(["a", "b", "c"])
        let lock = room.start()
        room.run(to: lock + 3.1)
        for id in ["a", "b", "c"] { room.bid(id, card: id == "c" ? 5 : room.card(id)) }
        while room.rows() == 0 { room.tick() }
        let id = try XCTUnwrap(room.dealt?.id)
        XCTAssertTrue(PlazaAuction.hand(room.dealt!, seat: 2).contains(11))
        room.forge("c", bid: PlazaAuctionBid(game: id, round: 0, card: 11))
        let seen = room.base
        room.drive(limit: 40, silent: ["c"], stop: { $0.rows() == 2 })
        let a = try XCTUnwrap(room.auction())
        XCTAssertEqual(room.base - seen, PlazaAuction.revealSeconds + PlazaAuction.pickSeconds, accuracy: 0.3, "round 1 timed out")
        XCTAssertEqual(a.rows[1][2], 1, "c's smallest, not the 11 of round 0")
        XCTAssertEqual(a.auto, [2])
        XCTAssertTrue(PlazaAuction.hand(room.dealt!, seat: 2).contains(11))
    }

    func testABidFromAnotherGameOrWithAPlayedCardIsDropped() throws {
        var room = Room(["a", "b", "c"])
        room.start()
        let id = try XCTUnwrap(room.dealt?.id)
        room.forge("c", bid: PlazaAuctionBid(game: "another game", round: 0, card: 5))
        room.drive(limit: 40, silent: ["c"], stop: { $0.rows() == 1 })
        XCTAssertEqual(room.auction()?.rows[0][2], 1, "the other game's bid was not played")
        XCTAssertEqual(room.auction()?.auto, [2])
        room.forge("c", bid: PlazaAuctionBid(game: id, round: 1, card: 1))   // 1 was played for c in round 0
        room.drive(limit: 40, silent: ["c"], stop: { $0.rows() == 2 })
        XCTAssertEqual(room.auction()?.rows[1][2], 2, "a card already played is no bid")
        XCTAssertEqual(room.auction()?.auto, [2])
    }

    /// Review Focus 1.
    func testABidThatArrivesAfterTheDealersClockIsNotPlayed() throws {
        var room = Room(["a", "b", "c"])
        let lock = room.start()
        room.lag["c"] = 0.4   // c sees every reveal 0.4 s after the dealer wrote it
        room.run(to: lock + 3.1)
        for id in ["a", "b", "c"] { room.bid(id, card: room.card(id)) }
        room.drive(limit: 40, silent: ["c"], stop: { r in
            r.rows("c") == 1 && (r["c"].auctionPickLeft(now: r.now("c")).map { $0 <= 0.1 + 1e-5 } ?? false)
        })
        XCTAssertEqual(room["c"].auctionPickLeft(now: room.now("c")) ?? -1, 0.1, accuracy: 0.01, "14.9 s into c's pick")
        XCTAssertEqual(room.bid("c", card: 14), .sent, "on c's own clock it is still in time")
        room.run(for: 1.0)
        let a = try XCTUnwrap(room.auction())
        XCTAssertEqual(a.rows.count, 2)
        XCTAssertEqual(a.rows[1][2], 2, "c's smallest (1 went in round 0)")
        XCTAssertEqual(a.auto, [2], "the dealer's clock ran out first")
        XCTAssertTrue(PlazaAuction.hand(room.dealt!, seat: 2).contains(14), "14 is still in c's hand")
        XCTAssertEqual(room.rows("c"), 2)
    }

    /// Review Focus 4.
    func testAMachineThatMissedARevealCountsFromItsOwnSight() throws {
        var room = Room(["a", "b", "c"])
        room.start()
        room.lag["c"] = 100_000   // c hears nothing from here on
        room.drive(limit: 120, silent: ["c"], stop: { $0.rows() == 2 })
        XCTAssertEqual(room.rows("c"), 0)
        room.lag["c"] = 0
        room.hearAll()
        XCTAssertEqual(room.rows("c"), 2)
        guard case let .reveal(left)? = room.phase("c") else { return XCTFail("\(String(describing: room.phase("c")))") }
        XCTAssertEqual(left, PlazaAuction.revealSeconds, accuracy: 0.01)
        room.run(for: PlazaAuction.revealSeconds)
        XCTAssertEqual(room["c"].auctionPickLeft(now: room.now("c")) ?? -1, PlazaAuction.pickSeconds, accuracy: 0.01)
    }

    func testALeaverIsNotWaitedForAndFewerThanTwoActiveSeatsEndTheGame() throws {
        var room = Room(["a", "b", "c"])
        let lock = room.start()
        room.run(to: lock + 3.1)
        let first = PlazaAuction.points(seed: 348, players: 3)[0]
        // c takes the first pot: the highest card for a card of 0 or more, the lowest otherwise.
        let cards = first >= 0 ? (a: 2, b: 3, c: 15) : (a: 2, b: 3, c: 1)
        room.bid("a", card: cards.a)
        room.bid("b", card: cards.b)
        room.bid("c", card: cards.c)
        room.drive(limit: 60, silent: ["b", "c"], stop: { $0.rows() == 1 })
        XCTAssertEqual(PlazaAuction.outcome(room.dealt!).taken[2], [first])
        // b says nothing for two rounds: away. c leaves in the third.
        room.drive(limit: 80, silent: ["b"], stop: { $0.auction()?.timeouts[1] == PlazaAuction.awayAfter })
        room.drive(limit: 1, silent: ["b"])
        XCTAssertNil(room.dealt?.endedAt)
        let kept = PlazaAuction.outcome(room.dealt!).taken[2]
        XCTAssertFalse(kept.isEmpty)
        let t0 = room.base
        room.leave("c")
        var ended: Double?
        for _ in 0..<80 where ended == nil { room.tick(); if room.dealt?.endedAt != nil { ended = room.base - t0 } }
        XCTAssertEqual(try XCTUnwrap(ended), PlazaBomb.absenceGrace, accuracy: 0.3)
        let s = try XCTUnwrap(room.dealt)
        XCTAssertEqual(s.auction?.left, [2])
        XCTAssertEqual(PlazaAuction.outcome(s).taken[2].prefix(kept.count), kept[...], "its taken cards are kept")
        XCTAssertEqual(PlazaAuction.standings(s).last?.id, "c")
        XCTAssertEqual(PlazaAuction.standings(s).last?.left, true)
        XCTAssertEqual(room.phase("a"), .over, "cut short: no last reveal")
    }

    /// §9.
    func testATakeoverMidRoundRevealsTheBidsAlreadyOut() throws {
        var room = Room(["a", "b", "c"])
        let lock = room.start()
        room.run(to: lock + 3.1)
        let b = room.card("b", 0), c = room.card("c", 1)
        room.bid("b", card: b)
        room.bid("c", card: c)
        room.gone = ["a"]   // the host leaves before it can reveal
        let t = room.base
        room.run(to: t + 2.9)
        XCTAssertEqual(room.rows("b"), 0)
        XCTAssertEqual(room["b"].auctionDealer, "a", "not yet")
        room.run(to: t + 3.3)
        XCTAssertEqual(room["b"].auctionDealer, "b")
        XCTAssertEqual(room.auction("b")?.rows, [[0, b, c]])
        XCTAssertEqual(room.auction("b")?.auto, [])
        XCTAssertEqual(room.wrote["b"], 1)
        XCTAssertEqual(room.wrote["c"] ?? 0, 0)
        XCTAssertEqual(Set(["b", "c"].map { room[$0].state }).count, 1)
    }

    func testTheNewDealerTimesThePickFromItsOwnSightOfTheRound() throws {
        var room = Room(["a", "b", "c"])
        let lock = room.start()
        room.run(to: lock + 3.1)
        for id in ["a", "b", "c"] { room.bid(id, card: room.card(id)) }
        while room.rows() == 0 { room.tick() }
        let seen = room.base
        room.run(to: seen + 0.5)
        room.gone = ["a"]
        room.run(to: seen + 3.6)
        XCTAssertEqual(room["b"].auctionDealer, "b")
        XCTAssertEqual(room.rows("b"), 1, "b has not dealt a reveal yet")
        // 15 s from the sight of the round (+ the scene), not from the takeover.
        room.run(to: seen + PlazaAuction.revealSeconds + PlazaAuction.pickSeconds - 0.3)
        XCTAssertEqual(room.rows("b"), 1)
        room.run(to: seen + PlazaAuction.revealSeconds + PlazaAuction.pickSeconds + 0.4)
        XCTAssertEqual(room.rows("b"), 2)
        XCTAssertEqual(room.wrote["b"], 1)
        XCTAssertEqual(Set(["b", "c"].map { room[$0].state }).count, 1)
    }

    func testTheLastRevealShowsBeforeTheResult() throws {
        var room = Room(["a", "b", "c"])
        room.start()
        room.drive(limit: 400, stop: { $0.dealt?.endedAt != nil })
        XCTAssertEqual(room.rows(), 15)
        for id in room.live { guard case .reveal? = room.phase(id) else { return XCTFail("\(id): \(String(describing: room.phase(id)))") } }
        guard case let .reveal(left)? = room.phase("b") else { return }
        XCTAssertEqual(left, PlazaAuction.revealSeconds, accuracy: 0.2)
        room.run(for: 2.3)
        for id in room.live { guard case .reveal? = room.phase(id) else { return XCTFail("\(id) too early") } }
        room.run(for: 0.4)
        for id in room.live { XCTAssertEqual(room.phase(id), .over, id) }
    }

    func testTheLongestGameEndsInsideTheGameLife() throws {
        XCTAssertLessThan(PlazaGame.recruitSeconds + PlazaGame.hostGrace + PlazaGame.countdownSeconds
                          + 15 * (PlazaAuction.pickSeconds + PlazaAuction.revealSeconds + PlazaBomb.absenceGrace)
                          + PlazaAuction.resultSeconds + 2 * 45, PlazaGame.maxLife)
        // The widest spread the clocks may have: the host in the middle, one Mac 45 s ahead and one 45 s behind.
        var room = Room(["a", "b", "c", "d"], skew: ["a": 45, "b": -45])
        room.start(host: "c")
        var alwaysAlive = true
        room.drive(limit: 600, delay: 14, stop: { r in
            if !r.live.allSatisfy({ r[$0].phase(now: r.now($0)) != nil }) { alwaysAlive = false }
            return r.dealt?.endedAt != nil
        })
        XCTAssertEqual(room.dealt?.auction?.rows.count, 15)
        XCTAssertNotNil(room["c"].state?.endedAt)
        XCTAssertTrue(alwaysAlive)
        for id in room.live { XCTAssertNotNil(room[id].phase(now: room.now(id)), id) }
    }

    func testTheSameGameEndsTheSameWithClocksFortyFiveSecondsApart() throws {
        func play(skew: [String: Double]) -> (PlazaAuctionState, String?)? {
            var room = Room(["a", "b", "c"], skew: skew)
            room.start()
            room.drive(limit: 400, stop: { $0.dealt?.endedAt != nil })
            room.run(for: 0.5)
            guard let s = room.dealt, s.endedAt != nil, let a = s.auction else { return nil }
            XCTAssertEqual(Set(room.live.map { room[$0].state }).count, 1)
            return (a, s.winner)
        }
        let plain = try XCTUnwrap(play(skew: [:]))
        let skewed = try XCTUnwrap(play(skew: ["a": 45, "b": 0, "c": -14]))   // the dealer's own clock is the shifted one
        XCTAssertEqual(plain.0, skewed.0)
        XCTAssertEqual(plain.1, skewed.1)
        XCTAssertEqual(plain.0.rows.count, 15)
    }

    func testACutOffDealerWritesNothingAndStepsOut() {
        var room = Room(["a", "b", "c"])
        let lock = room.start(host: "c")
        room.run(to: lock + 3.1)
        room.bid("a", card: room.card("a"))
        room.bid("b", card: room.card("b"))
        let before = room["c"].state
        room.cutOff = ["c"]
        room.run(for: 11.0)
        XCTAssertEqual(room["c"].state, before, "it changed nothing while cut off")
        XCTAssertEqual(room.wrote["c"] ?? 0, 0)
        XCTAssertNil(room["c"].joined)
        XCTAssertEqual(room["c"].lostConnection, before?.id)
        XCTAssertEqual(room.rows(), 1, "the smallest playing id dealt meanwhile")
        XCTAssertEqual(room["a"].auctionDealer, "a")
        XCTAssertEqual(room.wrote["b"] ?? 0, 0)
    }

    /// §10.
    func testACopyWithoutTheAuctionPayloadIsNeverDealt() {
        var room = Room(["a", "b"])
        _ = room["a"].open(.auction, now: room.now("a"))
        room.publish("a")
        room.tick()
        room["b"].answer(join: true, now: room.now("b"))
        room.tick()
        room["a"].requestStart()
        room.lag["b"] = 100_000   // b hears nothing from here on
        for _ in 0..<10 where room["a"].state?.startsAt == nil { room.tick() }
        var stripped = room["a"].state!
        XCTAssertNotNil(stripped.auction, "the lock carries the payload")
        stripped.auction = nil
        var b = room["b"]
        b.learn(stripped, from: "a", now: room.now("b"))
        XCTAssertNil(b.auctionPhase(now: room.now("b")))
        let held = b.state
        for i in 1...50 {
            let now = Date(timeIntervalSince1970: room.now("b").timeIntervalSince1970 + Double(i) * 0.1)
            XCTAssertFalse(b.tick(now: now, present: ["a"], joins: ["a"], connected: true, heard: ["a"]))
        }
        XCTAssertEqual(b.state, held)
        XCTAssertNil(b.auctionDealer)
    }

    /// #396.
    func testAnEndedAuctionNeverComesBack() {
        var room = Room(["a", "b", "c"])
        let lock = room.start(host: "b")
        room.run(to: lock + 7.0)
        let id = room["b"].state?.id
        room.leave("a")   // its plaza closed: its running copy keeps arriving
        XCTAssertNil(room["a"].state?.endedAt)
        room.drive(limit: 300, stop: { $0["b"].state?.endedAt != nil })
        XCTAssertNotNil(room["b"].state?.endedAt, "the others finished the game")
        room.run(for: PlazaAuction.revealSeconds + 0.5)   // the last reveal scene is over
        var back = false
        for _ in 0..<(Int(PlazaGame.endedKeep) + 20) * 10 {
            room.tick()
            for e in room.live {
                if let s = room[e].state, s.endedAt == nil { back = true }
                let phase = room.phase(e)
                if phase != nil, phase != .over { back = true }
            }
        }
        XCTAssertFalse(back, "an ended game never comes back")
        XCTAssertEqual(id, room["a"].state?.id, "a's frozen copy was still there")
    }

    func testWhenAllPlayersLeaveTogetherAWatcherDropsTheGame() {
        var room = Room(["a", "b", "c", "d"])
        room.notJoining = ["d"]
        let lock = room.start()
        room.run(to: lock + 5.0)
        let before = ["a", "b", "c"].map { room[$0].state }
        for id in ["a", "b", "c"] { room.leave(id) }
        XCTAssertEqual(["a", "b", "c"].map { room[$0].state }, before, "no one wrote when leaving")
        room.run(for: PlazaDraw.abandonedAfter - 1)
        XCTAssertNotNil(room["d"].state, "still waiting out the grace")
        room.run(for: 3.0)
        XCTAssertNil(room["d"].state, "the watcher dropped the game")
        XCTAssertNil(room.phase("d"))
        room.run(for: 10.0)
        XCTAssertNil(room["d"].state, "the frozen copies do not bring it back")
    }
}
