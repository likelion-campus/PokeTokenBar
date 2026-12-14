import XCTest
@testable import PokeTokenBar

final class PlazaFlagBotsTests: XCTestCase {
    func testBotsAreSeededPerBot() {
        let c = PlazaFlagCalls.make(seed: 1)
        XCTAssertEqual(PlazaFlagBots.presses(seed: 9, bot: 2, calls: c), PlazaFlagBots.presses(seed: 9, bot: 2, calls: c))
        XCTAssertNotEqual(PlazaFlagBots.presses(seed: 9, bot: 0, calls: c), PlazaFlagBots.presses(seed: 9, bot: 1, calls: c))
        XCTAssertNotEqual(PlazaFlagBots.presses(seed: 9, bot: 0, calls: c), PlazaFlagBots.presses(seed: 10, bot: 0, calls: c))
        XCTAssertEqual(PlazaFlagBots.presses(seed: 9, bot: 0, calls: c).count, c.count)
    }

    func testEachBotPassesAboutItsAccuracy() {
        for bot in 0..<PlazaFlagBots.accuracy.count {
            var pass = 0, total = 0
            for seed in UInt64(0)..<300 {
                let c = PlazaFlagCalls.make(seed: seed)
                let presses = PlazaFlagBots.presses(seed: seed, bot: bot, calls: c)
                for (call, press) in zip(c, presses) { total += 1; if press?.side == call.answer { pass += 1 } }
            }
            let share = Double(pass) * 1000 / Double(total)
            XCTAssertEqual(share, Double(PlazaFlagBots.accuracy[bot]), accuracy: 25, "bot \(bot)")
        }
    }

    func testAMissedTrickTakesTheDecoyDuringTheTrick() {
        var seen = 0
        for seed in UInt64(0)..<100 {
            let c = PlazaFlagCalls.make(seed: seed)
            for (call, press) in zip(c, PlazaFlagBots.presses(seed: seed, bot: 0, calls: c)) where call.kind != .plain {
                guard let press, press.side != call.answer else { continue }
                seen += 1
                XCTAssertEqual(press.side, call.answer.other)
                XCTAssertTrue(call.start <= press.at && press.at < call.answerAt)
            }
        }
        XCTAssertGreaterThan(seen, 0)
    }

    func testAWrongPlainCallIsTheOtherFlagOrNothing() {
        var nothing = 0, other = 0
        for seed in UInt64(0)..<100 {
            let c = PlazaFlagCalls.make(seed: seed)
            for (call, press) in zip(c, PlazaFlagBots.presses(seed: seed, bot: 0, calls: c)) where call.kind == .plain {
                if let press {
                    if press.side == call.answer { continue }
                    other += 1
                    XCTAssertEqual(press.side, call.answer.other)
                    XCTAssertTrue(call.answerAt <= press.at && press.at < call.deadline)
                } else { nothing += 1 }
            }
        }
        XCTAssertGreaterThan(nothing, 0); XCTAssertGreaterThan(other, 0)
    }

    func testEveryPressFallsInsideItsCall() {
        for seed in UInt64(0)..<100 {
            let c = PlazaFlagCalls.make(seed: seed)
            for bot in 0..<PlazaFlagBots.species.count {
                for (call, press) in zip(c, PlazaFlagBots.presses(seed: seed, bot: bot, calls: c)) {
                    guard let press else { continue }
                    XCTAssertTrue(call.start <= press.at && press.at < call.deadline, "seed \(seed) bot \(bot)")
                }
            }
        }
    }
}

extension PlazaFlagBotsTests {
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
