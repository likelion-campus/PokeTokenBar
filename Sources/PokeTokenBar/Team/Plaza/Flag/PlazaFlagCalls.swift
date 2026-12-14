import Foundation

/// One call of the caller: values only, so every PC makes the same list from the seed.
struct PlazaFlagCall: Equatable, Sendable {
    enum Kind: String, Sendable { case plain, bothThenLower, switchOver }
    struct Shown: Equatable, Sendable { var blue: Bool; var white: Bool }

    let kind: Kind
    let answer: PlazaFlagSide
    let start: Int, answerAt: Int, deadline: Int, next: Int              // game ms; next = the following call's start

    var limit: Int { deadline - answerAt }

    /// What the caller holds up at `ms`: nothing outside `[start, deadline)`; a trick's decoy until `answerAt`, then the answer alone.
    func shown(at ms: Int) -> Shown {
        guard ms >= start, ms < deadline else { return Shown(blue: false, white: false) }
        if ms >= answerAt { return Shown(blue: answer == .blue, white: answer == .white) }
        switch kind {
        case .plain: return Shown(blue: answer == .blue, white: answer == .white)
        case .bothThenLower: return Shown(blue: true, white: true)
        case .switchOver: return Shown(blue: answer.other == .blue, white: answer.other == .white)
        }
    }
}

enum PlazaFlagCalls {
    /// Integer arithmetic only. Every call draws three numbers in a fixed order, so tuning the trick numbers never shifts the answers.
    static func make(seed: UInt64) -> [PlazaFlagCall] {
        var rng = PlazaSplitMix64(seed: seed ^ 0x464C_4147)
        var calls: [PlazaFlagCall] = []
        var start = PlazaFlag.firstCallAt
        var limit = PlazaFlag.firstLimit, rest = PlazaFlag.firstRest
        var k = 0
        while start <= PlazaFlag.countdownEnd {
            let roll = Int(rng.next() % 100)
            let kindRoll = rng.next() % 2
            let answer: PlazaFlagSide = rng.next() % 2 == 0 ? .blue : .white
            let percent = k < PlazaFlag.plainCalls ? 0
                : min(PlazaFlag.maxTrickPercent, PlazaFlag.firstTrickPercent + PlazaFlag.trickPercentStep * (k - PlazaFlag.plainCalls))
            let kind: PlazaFlagCall.Kind = roll < percent ? (kindRoll == 0 ? .bothThenLower : .switchOver) : .plain
            let answerAt = start + (kind == .plain ? 0 : PlazaFlag.trickShow)
            let deadline = answerAt + limit
            let next = deadline + rest
            calls.append(PlazaFlagCall(kind: kind, answer: answer, start: start, answerAt: answerAt, deadline: deadline, next: next))
            start = next
            limit = max(PlazaFlag.minLimit, limit * PlazaFlag.limitPercent / 100)
            rest = max(PlazaFlag.minRest, rest * PlazaFlag.restPercent / 100)
            k += 1
        }
        return calls
    }

    /// The call whose `[start, deadline)` holds `ms`.
    static func index(answering ms: Int, in calls: [PlazaFlagCall]) -> Int? {
        calls.firstIndex { ms >= $0.start && ms < $0.deadline }
    }

    /// The call whose `[start, next)` holds `ms`, its rest too.
    static func index(at ms: Int, in calls: [PlazaFlagCall]) -> Int? {
        calls.firstIndex { ms >= $0.start && ms < $0.next }
    }
}
