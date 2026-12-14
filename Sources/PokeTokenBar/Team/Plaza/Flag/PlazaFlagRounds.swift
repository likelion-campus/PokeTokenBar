import Foundation

/// One round: the caller shows `flags` one by one, then everyone types them back. Values only, so every PC makes the same list from the seed.
struct PlazaFlagRound: Equatable, Sendable {
    let flags: [PlazaFlagSide]
    let showAt: Int                  // game ms: the first flag rises
    let step: Int                    // ms per flag: up for `up`, then down

    var up: Int { step * PlazaFlag.raisedPercent / 100 }
    var inputAt: Int { showAt + flags.count * step }
    var deadline: Int { inputAt + flags.count * PlazaFlag.inputPerFlag + PlazaFlag.inputExtra }
    var next: Int { deadline + PlazaFlag.rest }
    var limit: Int { deadline - inputAt }

    /// The flag the caller holds up at `ms`: flag j is up in `[showAt + j·step, showAt + j·step + up)`.
    func shown(at ms: Int) -> PlazaFlagSide? {
        let t = ms - showAt
        guard t >= 0, t < flags.count * step, t % step < up else { return nil }
        return flags[t / step]
    }
}

enum PlazaFlagRounds {
    /// Integer arithmetic only. Each round draws a fresh sequence, round by round and flag by flag.
    static func make(seed: UInt64) -> [PlazaFlagRound] {
        var rng = PlazaSplitMix64(seed: seed ^ 0x464C_4147)
        var rounds: [PlazaFlagRound] = []
        var showAt = PlazaFlag.firstShowAt
        var step = PlazaFlag.firstStep
        for i in 0..<PlazaFlag.maxRounds {
            let flags: [PlazaFlagSide] = (0..<(PlazaFlag.firstFlags + i)).map { _ in rng.next() % 2 == 0 ? .blue : .white }
            let round = PlazaFlagRound(flags: flags, showAt: showAt, step: step)
            rounds.append(round)
            showAt = round.next
            step = max(PlazaFlag.minStep, step * PlazaFlag.stepPercent / 100)
        }
        return rounds
    }

    /// The latest round whose show has begun; 0 before the first.
    static func current(at ms: Int, in rounds: [PlazaFlagRound]) -> Int {
        rounds.lastIndex { ms >= $0.showAt } ?? 0
    }

    /// The round whose `[inputAt, deadline)` holds `ms`.
    static func index(answering ms: Int, in rounds: [PlazaFlagRound]) -> Int? {
        rounds.firstIndex { ms >= $0.inputAt && ms < $0.deadline }
    }
}
