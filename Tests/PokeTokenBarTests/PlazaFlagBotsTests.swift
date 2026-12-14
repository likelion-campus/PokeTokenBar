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
