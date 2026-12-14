import Foundation

struct PlazaFlagPress: Equatable, Sendable { let side: PlazaFlagSide; let at: Int }

/// One player's first press per call, judged on the call list.
struct PlazaFlagRun: Equatable, Sendable {
    enum Verdict: Equatable, Sendable { case pass, wrong, late }
    struct Event: Equatable, Sendable { let call: Int; let verdict: Verdict; let at: Int }   // `at`: when it shows

    private(set) var presses: [PlazaFlagPress?]                         // one slot per call

    /// Nothing pressed (me).
    init(calls: Int) { presses = Array(repeating: nil, count: calls) }
    /// Known in advance (a bot).
    init(presses: [PlazaFlagPress?]) { self.presses = presses }

    /// Records `side` as the call's answer. False: a rest, before the first call, after the last, a second press, or already out.
    mutating func press(_ side: PlazaFlagSide, at ms: Int, calls: [PlazaFlagCall]) -> Bool {
        guard let k = PlazaFlagCalls.index(answering: ms, in: calls), k < presses.count,
              presses[k] == nil, out(calls: calls, at: ms) == nil else { return false }
        presses[k] = PlazaFlagPress(side: side, at: ms)
        return true
    }

    /// Every event shown by `ms`, up to and including the first failure.
    private func events(calls: [PlazaFlagCall], at ms: Int) -> [Event] {
        var result: [Event] = []
        for (k, call) in calls.enumerated() {
            let event: Event
            if let press = k < presses.count ? presses[k] : nil {
                event = Event(call: k, verdict: press.side == call.answer.other ? .wrong : .pass, at: max(press.at, call.answerAt))
            } else {
                event = Event(call: k, verdict: .late, at: call.deadline)
            }
            guard event.at <= ms else { break }
            result.append(event)
            if event.verdict != .pass { break }
        }
        return result
    }

    /// The failure shown by `ms`.
    func out(calls: [PlazaFlagCall], at ms: Int) -> Event? {
        events(calls: calls, at: ms).first { $0.verdict != .pass }
    }

    /// The flag up now (nil once out).
    func raised(calls: [PlazaFlagCall], at ms: Int) -> PlazaFlagSide? {
        guard out(calls: calls, at: ms) == nil else { return nil }
        for (k, call) in calls.enumerated() where k < presses.count {
            if let press = presses[k], press.at <= ms, ms < call.deadline { return press.side }
        }
        return nil
    }

    /// The latest event shown in `[at, at + verdictShow)`.
    func showing(calls: [PlazaFlagCall], at ms: Int) -> Verdict? {
        events(calls: calls, at: ms).last { ms < $0.at + PlazaFlag.verdictShow }?.verdict
    }
}

enum PlazaFlagEnd {
    enum Outcome: Equatable, Sendable { case winners([String]), draw([String]) }

    /// `outCalls[i]`: the call at which seat i stopped (wrong, late or left); nil while in. Seat order is kept.
    static func outcome(ids: [String], outCalls: [Int?], through k: Int, lastCall: Int) -> Outcome? {
        let survivors = ids.indices.filter { outCalls[$0] == nil || outCalls[$0]! > k }.map { ids[$0] }
        if survivors.count == 1 { return .winners(survivors) }
        if survivors.isEmpty { return .draw(ids.indices.filter { outCalls[$0] == k }.map { ids[$0] }) }
        return k == lastCall ? .winners(survivors) : nil
    }

    /// The deadline; the last call's not before `countdownEnd`.
    static func endsAt(_ k: Int, calls: [PlazaFlagCall]) -> Int {
        k == calls.count - 1 ? max(calls[k].deadline, PlazaFlag.countdownEnd) : calls[k].deadline
    }
}
