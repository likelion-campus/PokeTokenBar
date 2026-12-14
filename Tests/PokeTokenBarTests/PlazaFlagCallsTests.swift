import XCTest
@testable import PokeTokenBar

final class PlazaFlagCallsTests: XCTestCase {
    private let seeds: [UInt64] = (0..<2000).map { UInt64($0) &* 0x9E37_79B9 }

    static func text(_ calls: [PlazaFlagCall]) -> String {
        calls.map { "\($0.kind.rawValue) \($0.answer.rawValue) \($0.start) \($0.answerAt) \($0.deadline) \($0.next)" }.joined(separator: "\n")
    }

    func testTheSameSeedMakesTheSameList() {
        XCTAssertEqual(PlazaFlagCalls.make(seed: 7), PlazaFlagCalls.make(seed: 7))
        XCTAssertNotEqual(PlazaFlagCalls.make(seed: 7), PlazaFlagCalls.make(seed: 8))
    }

    func testTheFirstThreeCallsHaveNoTrick() {
        for seed in seeds {
            XCTAssertTrue(PlazaFlagCalls.make(seed: seed).prefix(3).allSatisfy { $0.kind == .plain }, "seed \(seed)")
        }
    }

    func testLimitsAndRestsShrinkToTheirFloors() {
        let c = PlazaFlagCalls.make(seed: 1)
        XCTAssertEqual(c.prefix(4).map(\.limit), [1500, 1395, 1297, 1206])
        XCTAssertEqual(c[16].limit, 465); XCTAssertEqual(c[17].limit, 450)
        XCTAssertEqual(c[0].next - c[0].deadline, 800); XCTAssertEqual(c[15].next - c[15].deadline, 365)
        XCTAssertTrue(c.dropFirst(17).allSatisfy { $0.limit == 450 && $0.next - $0.deadline == 350 })
    }

    func testTheTimelineOfACall() {
        for seed in seeds.prefix(200) {
            let c = PlazaFlagCalls.make(seed: seed)
            XCTAssertEqual(c[0].start, 800)
            for (k, call) in c.enumerated() {
                XCTAssertEqual(call.answerAt, call.start + (call.kind == .plain ? 0 : 350))
                XCTAssertEqual(call.deadline, call.answerAt + call.limit)
                if k + 1 < c.count { XCTAssertEqual(call.next, c[k + 1].start) }
            }
        }
    }

    func testTricksGetMoreFrequentUpToHalf() {
        var at3 = 0, pooled = 0, pooledTotal = 0, tricks = 0, both = 0, blue = 0, total = 0
        for seed in seeds {
            let c = PlazaFlagCalls.make(seed: seed)
            if c[3].kind != .plain { at3 += 1 }
            for k in 13...20 { pooledTotal += 1; if c[k].kind != .plain { pooled += 1 } }
            for call in c {
                total += 1
                if call.answer == .blue { blue += 1 }
                if call.kind != .plain { tricks += 1; if call.kind == .bothThenLower { both += 1 } }
            }
        }
        let share3 = Double(at3) / Double(seeds.count)
        XCTAssertTrue((0.27...0.33).contains(share3), "\(share3)")
        let sharePooled = Double(pooled) / Double(pooledTotal)
        XCTAssertTrue((0.47...0.53).contains(sharePooled), "\(sharePooled)")
        XCTAssertGreaterThanOrEqual(Double(both) / Double(tricks), 0.4)
        XCTAssertGreaterThanOrEqual(Double(tricks - both) / Double(tricks), 0.4)
        let blueShare = Double(blue) / Double(total)
        XCTAssertTrue((0.47...0.53).contains(blueShare), "\(blueShare)")
    }

    func testTheListEndsWithTheCallUnderwayAtSeventySeconds() {
        for seed in seeds {
            let last = PlazaFlagCalls.make(seed: seed).last!
            XCTAssertTrue(last.start <= 70_000 && last.next > 70_000, "seed \(seed)")
        }
    }

    func testTheCountdownRunsAtTheFastestSpeed() {
        for seed in seeds {
            let c = PlazaFlagCalls.make(seed: seed)
            let call = c.first { $0.start <= 40_000 && 40_000 < $0.next }!
            XCTAssertEqual(call.limit, 450, "seed \(seed)")
            XCTAssertEqual(call.next - call.deadline, 350, "seed \(seed)")
        }
    }

    func testWhatTheCallerHoldsUp() {
        func call(_ kind: PlazaFlagCall.Kind) -> PlazaFlagCall {
            let answerAt = kind == .plain ? 1000 : 1350
            return PlazaFlagCall(kind: kind, answer: .blue, start: 1000, answerAt: answerAt, deadline: answerAt + 500, next: answerAt + 900)
        }
        let plain = call(.plain)
        XCTAssertEqual(plain.shown(at: 999), .init(blue: false, white: false))
        XCTAssertEqual(plain.shown(at: plain.deadline), .init(blue: false, white: false))
        XCTAssertEqual(plain.shown(at: 1000), .init(blue: true, white: false))
        let both = call(.bothThenLower)
        XCTAssertEqual(both.shown(at: 1000), .init(blue: true, white: true))
        XCTAssertEqual(both.shown(at: 1350), .init(blue: true, white: false))
        let sw = call(.switchOver)
        XCTAssertEqual(sw.shown(at: 1000), .init(blue: false, white: true))
        XCTAssertEqual(sw.shown(at: 1350), .init(blue: true, white: false))
    }

    func testWhichCallAMomentBelongsTo() {
        let c = PlazaFlagCalls.make(seed: 3)
        XCTAssertNil(PlazaFlagCalls.index(answering: c[0].start - 1, in: c))
        XCTAssertEqual(PlazaFlagCalls.index(answering: c[0].start, in: c), 0)
        XCTAssertNil(PlazaFlagCalls.index(answering: c[0].deadline, in: c))
        XCTAssertEqual(PlazaFlagCalls.index(answering: c[1].start, in: c), 1)
        XCTAssertEqual(PlazaFlagCalls.index(at: c[0].deadline, in: c), 0)
        XCTAssertNil(PlazaFlagCalls.index(at: c.last!.next, in: c))
    }

    /// Pinned so the Mac and Windows make the same calls. IF THIS FAILS, players on different versions would get different calls:
    /// once the game has shipped, a change here needs a new `PlazaGameKind` raw value (`flags2`, spec §10).
    func testPinnedLists() {
        let pins: [(UInt64, String)] = [(1, "1b56b4c6fdfa4e8c377bfba1c7ee9cb077c9ebc1b287d17b0a74b7c91ed8e192"), (42, "bcb898a1591518cc3a019236f379a291c732af6037449a99dce5c6012a691098"), (0xDEAD_BEEF, "f138f36ef1a23fffc39efeea64c30c21928e8747c4247c992363e6b02e31b19b")]
        for (seed, hash) in pins {
            let text = Self.text(PlazaFlagCalls.make(seed: seed))
            XCTAssertEqual(PlazaParityGoldens.sha256Hex(Array(text.utf8)), hash, "seed \(seed)\n\(text)")
        }
    }

    /// One digest over all 2,000 lists, so a change in a rarely taken branch is seen (defect log: three pins sampled too few courses).
    func testPinnedListDigest() {
        let hashes = seeds.map { PlazaParityGoldens.sha256Hex(Array(Self.text(PlazaFlagCalls.make(seed: $0)).utf8)) }
        XCTAssertEqual(PlazaParityGoldens.sha256Hex(Array(hashes.joined().utf8)), "289da3d7bc983538df1100c44cf76359204c4c8be8dffae3c460740c9101ef2c")
    }
}
