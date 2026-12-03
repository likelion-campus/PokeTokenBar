import Foundation

extension PlazaAuctionBoard {
    /// A nickname inside an event line: its first six characters and "…" when longer. The seat's own name label is not shortened.
    static func lineName(_ name: String) -> String { name.count > 6 ? String(name.prefix(6)) + "…" : name }

    /// What the table shows for the game this machine holds; nil when I am not a player or the game has no running or ended auction state here.
    /// `bids` are the in-plaza teammates' presence bids: they only say that a seat's card is down, never which (the strip keeps every unrevealed card).
    /// `selected` is the card selected before this board; the board keeps it while held, else moves to the nearest held one (the middle at first).
    /// Read-only on the engine.
    @MainActor static func make(engine: PlazaGameEngine, now: Date, chatOpen: Bool, selected: Int?, bids: [String: PlazaAuctionBid] = [:],
                                eventFits: (String) -> Bool = { _ in true }, lineFits: (String) -> Bool = { _ in true },
                                seat look: (String) -> (name: String, color: PlazaColor, mon: TeamMonSummary)) -> PlazaAuctionBoard? {
        guard engine.isPlayer, let s = engine.state, let a = s.auction, let phase = engine.auctionPhase(now: now),
              let mySeat = s.players.firstIndex(of: engine.me) else { return nil }
        let l = L(.ko), n = s.players.count
        let rows = a.rows, rounds = PlazaAuction.rounds(players: n)
        let points = PlazaAuction.points(seed: s.seed, players: n)
        let ended = s.endedAt != nil
        let playing = engine.auctionPlaying
        let picking = phase == .picking
        func state(_ i: Int) -> Seat.State {
            if ended ? a.left.contains(i) : !playing.contains(s.players[i]) { return .left }
            return a.timeouts.indices.contains(i) && a.timeouts[i] >= PlazaAuction.awayAfter ? .away : .playing
        }
        let outcome = PlazaAuction.outcome(s)
        func bidDown(_ i: Int) -> Bool {
            guard picking else { return false }
            let b = i == mySeat ? engine.auctionBid : bids[s.players[i]]
            return b.map { $0.game == s.id && $0.round == rows.count && $0.card != 0 } ?? false
        }
        let myHand = PlazaAuction.hand(s, seat: mySeat)
        let order = (0..<n).map { (mySeat + $0) % n }
        let seats = order.map { i -> Seat in
            let who = look(s.players[i])
            let revealed = Set(rows.compactMap { $0.indices.contains(i) && $0[i] != 0 ? $0[i] : nil })
            let held = i == mySeat ? myHand : (PlazaAuction.lowestCard...PlazaAuction.highestCard).filter { !revealed.contains($0) }
            return Seat(id: s.players[i], name: who.name, nameColor: who.color, mon: who.mon, held: held,
                        taken: outcome.taken.indices.contains(i) ? outcome.taken[i] : [], played: bidDown(i), state: state(i))
        }
        func rotated(_ seat: Int) -> Int { (seat - mySeat + n) % n }
        func lineName(of seat: Int) -> String { Self.lineName(look(s.players[seat]).name) }
        let score = seats[0].taken.reduce(0, +)
        let chosen = PlazaAuction.selection(previous: selected, hand: myHand)
        var board = PlazaAuctionBoard(seats: seats, center: .countdown(0), bar: nil, selected: chosen, canPlay: false, score: score, twoPlayer: n == 2,
                                      chatOpen: chatOpen, note: nil, revealed: rows.count)

        // The last revealed row as the scene shows it, and the sentence that tells it.
        var reveal: Reveal?
        var event: String?
        var timedOut: String?
        if let last = rows.last, last.count == n, let value = points.indices.contains(rows.count - 1) ? points[rows.count - 1] : nil {
            let carried = PlazaAuction.outcome(rows: Array(rows.dropLast()), points: points, ended: false).pot
            let pot = carried + [value]
            let winnerSeat = PlazaAuction.winner(bids: last, potSum: pot.reduce(0, +))
            var counts: [Int: Int] = [:]
            for v in last where v != 0 { counts[v, default: 0] += 1 }
            let cancelled = Set(counts.filter { $0.value > 1 }.keys)
            reveal = Reveal(cards: order.map { last[$0] }, cancelled: cancelled, winner: winnerSeat.map(rotated), pot: pot)
            if let w = winnerSeat {
                event = eventLine(took: l.plazaAuctionTook(nickname: w == mySeat ? nil : lineName(of: w), card: last[w], pot: pot.reduce(0, +)),
                                  cancelled: cancelled.sorted(by: >).map { value in (value, last.indices.filter { last[$0] == value }.map(lineName(of:))) },
                                  fits: eventFits)
            } else {
                event = rows.count >= rounds ? l.plazaAuctionNobodyTook : l.plazaAuctionAllCancelled
            }
            if a.auto.contains(mySeat) {
                timedOut = l.plazaAuctionTimedOut(names: [])
            } else if !a.auto.isEmpty {
                timedOut = l.plazaAuctionTimedOut(names: a.auto.map(lineName(of:)))
            }
        }

        switch phase {
        case .countdown(let left):
            board.center = .countdown(max(1, Int(left.rounded(.up))))
        case .over:
            board.center = .result(lines: resultLines(s, me: engine.me, outcome: outcome, look: look))
        case .picking, .reveal:
            var pot = outcome.pot
            if points.indices.contains(rows.count), !ended { pot.append(points[rows.count]) }
            let away = state(mySeat) == .away
            let mine = bidDown(mySeat)
            var line = l.plazaAuctionPickGuide
            if case .reveal = phase {
                line = timedOut ?? ""
            } else if mine {
                let waited = PlazaAuction.active(a, playing: Set(order.filter { state($0) != .left })).filter { !bidDown($0) }
                line = l.plazaAuctionWaiting(waited.count)
            }
            if away, picking { line = [l.plazaAuctionAwayNote, l.plazaAuctionAwayNoteShort].first(where: lineFits) ?? l.plazaAuctionAwayNoteShortest }   // the guide says it, so it shows after a reveal too (the event row takes the note's old place)
            board.center = .playing(pot: pot, deckLeft: max(0, rounds - rows.count - 1), event: event, line: line, reveal: picking ? nil : reveal)
            if picking {
                board.bar = PlazaTableBar.make(left: engine.auctionPickLeft(now: now))
                board.canPlay = !mine && !away
            }
            if away { board.note = l.plazaAuctionAwayNote }
        }
        return board
    }

    /// The reveal's sentence: who took what, then each cancelled card. The full form names who played the cancelled cards; when that does not fit the
    /// guide's rows (`fits`) the groups lose their names (each seat's own card already shows the X). There is no third form.
    @MainActor static func eventLine(took: String, cancelled: [(card: Int, names: [String])], fits: (String) -> Bool) -> String {
        let l = L(.ko)
        let full = ([took] + cancelled.map { l.plazaAuctionCancelled(card: $0.card, names: $0.names) }).joined(separator: " · ")
        if cancelled.isEmpty || fits(full) { return full }
        return ([took] + cancelled.map { l.plazaAuctionCancelledBare(card: $0.card) }).joined(separator: " · ")
    }

    /// The headline, the ranks, the removed cards (two players), what belongs to nobody and the close hint.
    @MainActor private static func resultLines(_ s: PlazaGameState, me: String, outcome: PlazaAuctionOutcome,
                                               look: (String) -> (name: String, color: PlazaColor, mon: TeamMonSummary)) -> [String] {
        let l = L(.ko)
        let standings = PlazaAuction.standings(s)
        let ranked = standings.filter { PlazaAuction.ranksLeavers || !$0.left }
        var lines: [String] = []
        if let best = ranked.first {
            let leaders = ranked.filter { $0.score == best.score }
            lines.append(leaders.count > 1 ? l.plazaAuctionTie(names: leaders.map { look($0.id).name })
                                           : l.plazaAuctionWinner(nickname: best.id == me ? nil : look(best.id).name))
        } else {
            lines.append(l.plazaGameOverBanner(game: l.plazaAuctionGameName))
        }
        for row in standings {
            let name = look(row.id).name
            lines.append(row.left ? l.plazaAuctionResultLeft(name: name) : l.plazaAuctionResultLine(name: name, score: row.score, taken: row.taken))
        }
        let removed = PlazaAuction.removedPoints(seed: s.seed, players: s.players.count)
        if !removed.isEmpty {
            let cards = s.players.indices.map { (name: look(s.players[$0]).name, cards: PlazaAuction.removedCards(seed: s.seed, players: s.players.count, seat: $0)) }
            lines.append(l.plazaAuctionRemoved(points: removed, cards: cards))
        }
        if !outcome.nobody.isEmpty { lines.append(l.plazaAuctionNobody(outcome.nobody)) }
        lines.append(l.plazaAuctionCloseHint)
        return lines
    }
}
