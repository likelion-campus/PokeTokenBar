import Foundation

extension PlazaChipBoard {
    /// A nickname inside an event or turn line: its first six characters and "…" when longer, so the numbers at the line's end survive. The seat's
    /// own name label is not shortened.
    static func lineName(_ name: String) -> String { name.count > 6 ? String(name.prefix(6)) + "…" : name }

    /// What the table shows for the game this machine holds; nil when I am not a player or the game has no running or ended chip state here
    /// (a watcher, a copy without the payload, a game I did not join). Read-only on the engine.
    @MainActor static func make(engine: PlazaGameEngine, now: Date, chatOpen: Bool,
                                seat look: (String) -> (name: String, color: PlazaColor, mon: TeamMonSummary)) -> PlazaChipBoard? {
        guard engine.isPlayer, let s = engine.state, let c = s.chip, let phase = engine.chipPhase(now: now),
              let mySeat = s.players.firstIndex(of: engine.me) else { return nil }
        let l = L(.ko), n = s.players.count
        let hands = PlazaChip.hands(s), hidden = PlazaChip.hiddenCards(s)
        let over = phase == .over
        // A seat's hidden card counts on my table only where I may know it: my own, and everyone's once the game is over.
        func known(_ i: Int) -> [Int] { hands[i] + (hidden.indices.contains(i) && (i == mySeat || over) ? [hidden[i]] : []) }
        let playing = engine.chipPlaying
        func seatState(_ i: Int) -> Seat.State {
            if over ? c.left.contains(i) : !playing.contains(s.players[i]) { return .left }
            return c.timeouts.indices.contains(i) && c.timeouts[i] >= PlazaChip.awayAfter ? .away : .playing
        }
        let order = (0..<n).map { (mySeat + $0) % n }
        let seats = order.map { i -> Seat in
            let who = look(s.players[i])
            let chips = c.chips.indices.contains(i) ? c.chips[i] : 0
            return Seat(id: s.players[i], name: who.name, nameColor: who.color, mon: who.mon, chips: chips, cards: hands[i],
                        score: PlazaChip.score(cards: known(i), chips: chips), state: seatState(i),
                        hidden: hidden.indices.contains(i) ? (i == mySeat || over ? .shown(hidden[i]) : .faceDown) : nil)
        }
        func rotated(_ seat: Int) -> Int { (seat - mySeat + n) % n }
        func lineName(of seat: Int) -> String { Self.lineName(look(s.players[seat]).name) }

        var board = PlazaChipBoard(seats: seats, center: .countdown(0), turn: nil, bar: nil, mine: nil, chatOpen: chatOpen, note: nil, step: c.step, last: nil)
        if let e = c.last, s.players.indices.contains(e.seat) {
            board.last = Last(seat: rotated(e.seat), take: e.take, chips: e.chips, step: e.step)
        }
        switch phase {
        case .countdown(let left):
            board.center = .countdown(max(1, Int(left.rounded(.up))))
        case .over:
            board.center = .result(lines: resultLines(s, me: engine.me, look: look))
        case .playing:
            guard let card = PlazaChip.card(s) else { return nil }
            let mine = c.turn == mySeat, away = seatState(mySeat) == .away
            let started = engine.chipTurnStarted(now: now)
            var event: String?
            if let e = c.last, s.players.indices.contains(e.seat) {
                let nick = e.seat == mySeat ? nil : lineName(of: e.seat)
                switch (e.cause, e.take) {
                case (.noChips, _): event = l.plazaChipNoChipsTook(nickname: nick)
                case (.timeout, _): event = l.plazaChipTimedOut(nickname: nick)
                case (.chose, true): event = l.plazaChipTook(nickname: nick, card: e.card, chips: e.chips)
                case (.chose, false): event = l.plazaChipPassed(nickname: nick)
                }
            }
            board.center = .playing(card: card, pot: c.pot, deckLeft: PlazaChip.cardsInPlay - c.takers.count - 1,
                                    guide: mine ? l.plazaChipMyTurn : l.plazaChipTurnOf(nickname: lineName(of: c.turn)), event: event)
            board.turn = rotated(c.turn)
            let holderChips = c.chips.indices.contains(c.turn) ? c.chips[c.turn] : 0
            if started, seatState(c.turn) == .playing, holderChips > 0 { board.bar = PlazaTableBar.make(left: engine.chipTurnLeft(now: now)) }
            // My choice for this step is out and the dealer has not written it yet: the buttons are gone (a click on the other would be ignored).
            let sent = engine.chipChoice.map { $0.game == s.id && $0.step == c.step } ?? false
            if mine, started, !away, !sent {
                let myChips = c.chips[mySeat]
                board.mine = Mine(canPass: myChips > 0, pot: c.pot,
                                  scoreIfTaken: PlazaChip.score(cards: known(mySeat) + [card], chips: myChips + c.pot))
                if myChips == 0 { board.note = l.plazaChipNoChipsNote }
            }
            if away { board.note = l.plazaChipAwayNote }
        }
        return board
    }

    /// The headline, the ranks, the removed cards and the close hint.
    @MainActor private static func resultLines(_ s: PlazaGameState, me: String,
                                               look: (String) -> (name: String, color: PlazaColor, mon: TeamMonSummary)) -> [String] {
        let l = L(.ko)
        let standings = PlazaChip.standings(s), hidden = PlazaChip.hiddenCards(s)
        let ranked = standings.filter { PlazaChip.ranksLeavers || !$0.left }
        var lines: [String] = []
        if let best = ranked.first {
            let leaders = ranked.filter { $0.score == best.score }
            lines.append(leaders.count > 1 ? l.plazaChipTie(names: leaders.map { look($0.id).name }) : l.plazaChipWinner(nickname: best.id == me ? nil : look(best.id).name))
        } else {
            lines.append(l.plazaGameOverBanner(game: l.plazaChipGameName))
        }
        for row in standings {
            let name = look(row.id).name
            lines.append(row.left ? l.plazaChipResultLeft(name: name)
                                  : l.plazaChipResultLine(name: name, cards: row.score + row.chips, chips: row.chips, score: row.score,
                                                          hidden: hidden.indices.contains(row.seat) ? hidden[row.seat] : nil))
        }
        if PlazaChip.Shows.removedCards { lines.append(l.plazaChipRemoved(PlazaChip.removed(s))) }
        lines.append(l.plazaChipCloseHint)
        return lines
    }
}
