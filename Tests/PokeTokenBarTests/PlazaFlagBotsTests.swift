import XCTest
@testable import PokeTokenBar

final class PlazaFlagBotsTests: XCTestCase {
    private func isMiss(_ presses: [PlazaFlagPress], _ round: PlazaFlagRound) -> Bool {
        presses.count < round.flags.count || zip(presses, round.flags).contains { $0.side != $1 }
    }

    func testBotsAreSeededPerBotAndRound() {
        let r = PlazaFlagRounds.make(seed: 1)
        XCTAssertEqual(PlazaFlagBots.presses(seed: 9, bot: 2, rounds: r), PlazaFlagBots.presses(seed: 9, bot: 2, rounds: r))
        XCTAssertNotEqual(PlazaFlagBots.presses(seed: 9, bot: 0, rounds: r), PlazaFlagBots.presses(seed: 9, bot: 1, rounds: r))
        XCTAssertNotEqual(PlazaFlagBots.presses(seed: 9, bot: 0, rounds: r), PlazaFlagBots.presses(seed: 10, bot: 0, rounds: r))
        XCTAssertEqual(PlazaFlagBots.presses(seed: 9, bot: 0, rounds: r).count, r.count)
    }

    func testABotMissesAboutAsOftenAsItsSpanSays() {
        for bot in 0..<PlazaFlagBots.spans.count {
            let span = PlazaFlagBots.spans[bot]
            var within = (miss: 0, total: 0), over1 = (miss: 0, total: 0)
            for seed in UInt64(0)..<400 {
                let rounds = PlazaFlagRounds.make(seed: seed)
                let presses = PlazaFlagBots.presses(seed: seed, bot: bot, rounds: rounds)
                for (round, p) in zip(rounds, presses) {
                    let miss = isMiss(p, round)
                    let n = round.flags.count
                    if n <= span { within.total += 1; if miss { within.miss += 1 } }
                    else if n == span + 1 { over1.total += 1; if miss { over1.miss += 1 } }
                    else if n >= span + 3 { XCTAssertTrue(miss, "bot \(bot) seed \(seed) flags \(n)") }
                }
            }
            XCTAssertGreaterThan(within.total, 0)
            let w = Double(within.miss) / Double(within.total)
            XCTAssertTrue((0.01...0.05).contains(w), "bot \(bot) within span \(w)")
            XCTAssertGreaterThan(over1.total, 0)
            let o = Double(over1.miss) / Double(over1.total)
            XCTAssertTrue((0.30...0.46).contains(o), "bot \(bot) one over \(o)")
        }
    }

    func testAMissIsTheWrongFlagOrStopping() {
        var wrong = 0, stopped = 0
        for seed in UInt64(0)..<100 {
            let rounds = PlazaFlagRounds.make(seed: seed)
            for (round, p) in zip(rounds, PlazaFlagBots.presses(seed: seed, bot: 0, rounds: rounds)) {
                guard isMiss(p, round) else { continue }
                if let last = p.last, last.side != round.flags[p.count - 1] {
                    wrong += 1
                    XCTAssertEqual(last.side, round.flags[p.count - 1].other)
                    for j in 0..<(p.count - 1) { XCTAssertEqual(p[j].side, round.flags[j]) }
                } else {
                    stopped += 1
                    XCTAssertLessThan(p.count, round.flags.count)
                    for j in 0..<p.count { XCTAssertEqual(p[j].side, round.flags[j]) }
                }
            }
        }
        XCTAssertGreaterThan(wrong, 0); XCTAssertGreaterThan(stopped, 0)
    }

    func testPressesFallInTheInputWindowInOrder() {
        for bot in 0..<PlazaFlagBots.species.count {
            for seed in UInt64(0)..<100 {
                let rounds = PlazaFlagRounds.make(seed: seed)
                for (round, p) in zip(rounds, PlazaFlagBots.presses(seed: seed, bot: bot, rounds: rounds)) {
                    for press in p { XCTAssertTrue(round.inputAt <= press.at && press.at < round.deadline, "seed \(seed) bot \(bot)") }
                    for (a, b) in zip(p, p.dropFirst()) { XCTAssertLessThan(a.at, b.at) }
                }
            }
        }
    }

    func testEveryBotFallsByTheNinthRound() {
        for bot in 0..<PlazaFlagBots.species.count {
            for seed in UInt64(0)..<200 {
                let rounds = PlazaFlagRounds.make(seed: seed)
                let presses = PlazaFlagBots.presses(seed: seed, bot: bot, rounds: rounds)
                XCTAssertTrue((0...8).contains { isMiss(presses[$0], rounds[$0]) }, "bot \(bot) seed \(seed)")
            }
        }
    }
}
