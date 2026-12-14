import Foundation

struct PlazaFlagPress: Equatable, Sendable { let side: PlazaFlagSide; let at: Int }

struct PlazaFlagProgress: Equatable, Sendable { let done: Int; let total: Int }

/// One player's counted presses per round, judged against the round list.
struct PlazaFlagRun: Equatable, Sendable {
    enum Verdict: Equatable, Sendable { case pass, wrong, late }
    struct Event: Equatable, Sendable { let round: Int; let verdict: Verdict; let at: Int }   // `at`: when it shows

    private(set) var presses: [[PlazaFlagPress]]                        // one array per round, in order

    /// Nothing pressed (me).
    init(roundCount: Int) { presses = Array(repeating: [], count: roundCount) }
    /// Known in advance (a bot).
    init(presses: [[PlazaFlagPress]]) { self.presses = presses }

    /// Counts `side` as the next flag of the round whose input window holds `ms`. False: outside every window (3-2-1, show, rest, after
    /// the last), the round already complete, or already out. A wrong side is counted and is the fall.
    mutating func press(_ side: PlazaFlagSide, at ms: Int, rounds: [PlazaFlagRound]) -> Bool {
        guard let i = PlazaFlagRounds.index(answering: ms, in: rounds), i < presses.count,
              presses[i].count < rounds[i].flags.count, out(rounds: rounds, at: ms) == nil else { return false }
        presses[i].append(PlazaFlagPress(side: side, at: ms))
        return true
    }

    /// Each round's result shown by `ms`, up to and including the first failure.
    func events(rounds: [PlazaFlagRound], at ms: Int) -> [Event] {
        var result: [Event] = []
        for (i, round) in rounds.enumerated() {
            let p = i < presses.count ? presses[i] : []
            let event: Event
            if let j = (0..<min(p.count, round.flags.count)).first(where: { p[$0].side != round.flags[$0] }) {
                event = Event(round: i, verdict: .wrong, at: p[j].at)
            } else if p.count >= round.flags.count {
                event = Event(round: i, verdict: .pass, at: p[round.flags.count - 1].at)
            } else {
                event = Event(round: i, verdict: .late, at: round.deadline)
            }
            guard event.at <= ms else { break }
            result.append(event)
            if event.verdict != .pass { break }
        }
        return result
    }

    /// The failure shown by `ms`.
    func out(rounds: [PlazaFlagRound], at ms: Int) -> Event? {
        events(rounds: rounds, at: ms).first { $0.verdict != .pass }
    }

    func standing(rounds: [PlazaFlagRound], at ms: Int) -> PlazaFlagStanding {
        let shown = events(rounds: rounds, at: ms)
        return PlazaFlagStanding(passed: shown.filter { $0.verdict == .pass }.count, out: shown.contains { $0.verdict != .pass })
    }

    /// The flag of the latest press made in the last `pressFlash` ms (nil once out).
    func raised(rounds: [PlazaFlagRound], at ms: Int) -> PlazaFlagSide? {
        guard out(rounds: rounds, at: ms) == nil else { return nil }
        return presses.flatMap { $0 }.filter { $0.at <= ms && ms < $0.at + PlazaFlag.pressFlash }.max { $0.at < $1.at }?.side
    }

    /// How many of the window's flags are in; nil outside a window, once out or once complete.
    func progress(rounds: [PlazaFlagRound], at ms: Int) -> PlazaFlagProgress? {
        guard let i = PlazaFlagRounds.index(answering: ms, in: rounds), i < presses.count, out(rounds: rounds, at: ms) == nil else { return nil }
        let done = presses[i].filter { $0.at <= ms }.count
        return done < rounds[i].flags.count ? PlazaFlagProgress(done: done, total: rounds[i].flags.count) : nil
    }

    /// The latest event shown in `[at, at + verdictShow)`.
    func showing(rounds: [PlazaFlagRound], at ms: Int) -> Verdict? {
        events(rounds: rounds, at: ms).last { ms < $0.at + PlazaFlag.verdictShow }?.verdict
    }
}

/// One seat as its own PC knows it (what spec §4's presence carries): rounds passed in a row from round 0, whether it fell
/// (wrong or late) in round `passed`, and whether it left the game.
struct PlazaFlagStanding: Codable, Hashable, Sendable { var passed: Int; var out: Bool; var left = false }

enum PlazaFlagEnd {
    enum Outcome: Equatable, Sendable { case winners([String]), draw([String]) }
    struct Ending: Equatable, Sendable { let round: Int; let outcome: Outcome }
    /// nil `standing`: nothing heard from the seat yet.
    struct Seat: Equatable, Sendable { let id: String; let standing: PlazaFlagStanding? }

    /// Leavers are left out of everything. One seat staying while some seat left wins at once. Otherwise: the first round k that every
    /// staying seat has settled (passed > k, or out with passed <= k) and that leaves at most one with passed > k; or the last round
    /// once settled. nil while a staying seat's result for that round is unknown. Seat order is kept.
    static func ending(_ seats: [Seat], lastRound: Int) -> Ending? {
        let stay = seats.filter { $0.standing?.left != true }
        if stay.count == 1 && seats.count > 1 {
            return Ending(round: stay[0].standing?.passed ?? 0, outcome: .winners([stay[0].id]))
        }
        for k in 0...lastRound {
            var survivors: [String] = [], fell: [String] = []
            for seat in stay {
                guard let st = seat.standing else { return nil }
                if st.passed > k { survivors.append(seat.id) }
                else if st.out { if st.passed == k { fell.append(seat.id) } }
                else { return nil }
            }
            if survivors.count == 1 { return Ending(round: k, outcome: .winners(survivors)) }
            if survivors.isEmpty { return Ending(round: k, outcome: .draw(fell)) }
            if k == lastRound { return Ending(round: k, outcome: .winners(survivors)) }
        }
        return nil
    }
}

extension PlazaFlagEnd.Ending {
    var winners: [String] {
        if case .winners(let ids) = outcome { return ids }
        return []
    }

    /// Drawn grey in the frozen picture: fell, did not leave, and is not a winner (a winner who was late afterwards stays up).
    func isGrey(_ seat: PlazaFlagEnd.Seat) -> Bool {
        guard let st = seat.standing else { return false }
        return st.out && !st.left && !winners.contains(seat.id)
    }
}
