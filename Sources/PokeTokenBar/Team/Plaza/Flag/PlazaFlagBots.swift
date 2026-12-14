import Foundation

enum PlazaFlagBots {
    static let accuracy = [800, 850, 900, 930, 950, 970, 985]           // per mille, bot 0...6
    static let species = [25, 4, 7, 94, 133, 1, 39]

    /// One slot per call; every draw comes from the call's own generator, so a bot's answers never depend on another call.
    static func presses(seed: UInt64, bot: Int, calls: [PlazaFlagCall]) -> [PlazaFlagPress?] {
        calls.enumerated().map { k, call in
            var rng = PlazaSplitMix64(seed: seed ^ (UInt64(bot + 1) << 40) ^ UInt64(k))
            if Int(rng.next() % 1000) < accuracy[bot] {
                return PlazaFlagPress(side: call.answer, at: call.answerAt + 200 + Int(rng.next() % UInt64(max(1, call.limit * 6 / 10 - 200))))
            }
            if call.kind != .plain {
                return PlazaFlagPress(side: call.answer.other, at: call.start + 150 + Int(rng.next() % 150))
            }
            if rng.next() % 2 == 0 {
                return PlazaFlagPress(side: call.answer.other, at: call.answerAt + 150 + Int(rng.next() % 200))
            }
            return nil
        }
    }
}
