import Foundation

enum PlazaFlagBots {
    static let species = [25, 4, 7, 94, 133, 1, 39]

    static let spans = [4, 5, 5, 6, 6, 7, 8]                            // flags bot 0...6 holds reliably
    static let slipPercent = 3, overPercent = 35                        // a round's miss chance: 3 %, plus 35 points per flag over the span

    /// One array per round: the presses in order, cut at a miss. Each round has its own generator, so a round never depends on another.
    static func presses(seed: UInt64, bot: Int, rounds: [PlazaFlagRound]) -> [[PlazaFlagPress]] {
        rounds.enumerated().map { i, round in
            var rng = PlazaSplitMix64(seed: seed ^ (UInt64(bot + 1) << 40) ^ UInt64(i))
            let n = round.flags.count
            let miss = Int(rng.next() % 100) < min(100, slipPercent + overPercent * max(0, n - spans[bot]))
            let at = Int(rng.next() % UInt64(n))
            let wrongKey = rng.next() % 2 == 0
            var presses: [PlazaFlagPress] = []
            var t = round.inputAt + 300 + Int(rng.next() % 400)
            for j in 0..<n {
                if miss && j == at {
                    if wrongKey { presses.append(PlazaFlagPress(side: round.flags[j].other, at: t)) }
                    break
                }
                presses.append(PlazaFlagPress(side: round.flags[j], at: t))
                t += 200 + Int(rng.next() % 300)
            }
            return presses
        }
    }
}
