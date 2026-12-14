import XCTest
@testable import PokeTokenBar

final class PlazaFlagRoundsTests: XCTestCase {
    private let seeds: [UInt64] = (0..<2000).map { UInt64($0) &* 0x9E37_79B9 }

    static func text(_ rounds: [PlazaFlagRound]) -> String {
        rounds.map { r in
            let flags = r.flags.map { $0 == .blue ? "B" : "W" }.joined()
            return "\(r.showAt) \(r.step) \(r.up) \(r.inputAt) \(r.deadline) \(r.next) \(flags)"
        }.joined(separator: "\n")
    }

    func testTheSameSeedMakesTheSameRounds() {
        XCTAssertEqual(PlazaFlagRounds.make(seed: 7), PlazaFlagRounds.make(seed: 7))
        XCTAssertNotEqual(PlazaFlagRounds.make(seed: 7), PlazaFlagRounds.make(seed: 8))
    }

    func testRoundKShowsTwoPlusKFlags() {
        for seed in seeds {
            let r = PlazaFlagRounds.make(seed: seed)
            XCTAssertEqual(r.count, 20, "seed \(seed)")
            for (i, round) in r.enumerated() { XCTAssertEqual(round.flags.count, 3 + i, "seed \(seed) round \(i)") }
        }
    }

    func testTheShowSpeedsUpToItsFloor() {
        let r = PlazaFlagRounds.make(seed: 1)
        XCTAssertEqual(r.prefix(4).map(\.step), [600, 570, 541, 513])
        XCTAssertEqual(r[13].step, 304); XCTAssertTrue(r.dropFirst(14).allSatisfy { $0.step == 300 })
        XCTAssertEqual(r[0].up, 450); XCTAssertEqual(r[1].up, 427); XCTAssertEqual(r[19].up, 225)
    }

    func testTheTimelineOfARound() {
        let r = PlazaFlagRounds.make(seed: 1)
        XCTAssertEqual([r[0].showAt, r[0].inputAt, r[0].deadline, r[0].next], [1000, 2800, 6800, 7800])
        XCTAssertEqual([r[1].showAt, r[1].inputAt, r[1].deadline], [7800, 10_080, 15_080])
        XCTAssertEqual(r[19].deadline, 378_054)
        for seed in seeds.prefix(200) {
            let r = PlazaFlagRounds.make(seed: seed)
            for i in 0..<(r.count - 1) { XCTAssertEqual(r[i].next, r[i + 1].showAt, "seed \(seed) round \(i)") }
            for round in r { XCTAssertEqual(round.limit, round.flags.count * 1000 + 1000) }
        }
    }

    func testWhatTheCallerHoldsUp() {
        let r = PlazaFlagRound(flags: [.blue, .white, .white], showAt: 1000, step: 600)
        let expected: [(Int, PlazaFlagSide?)] = [
            (999, nil), (1000, .blue), (1449, .blue), (1450, nil), (1600, .white), (2049, .white), (2050, nil),
            (2200, .white), (2649, .white), (2650, nil), (2800, nil),
        ]
        for (ms, side) in expected { XCTAssertEqual(r.shown(at: ms), side, "at \(ms)") }
    }

    func testWhichRoundAMomentBelongsTo() {
        let r = PlazaFlagRounds.make(seed: 3)
        XCTAssertEqual(PlazaFlagRounds.current(at: -1, in: r), 0)
        XCTAssertEqual(PlazaFlagRounds.current(at: r[1].showAt - 1, in: r), 0)
        XCTAssertEqual(PlazaFlagRounds.current(at: r[1].showAt, in: r), 1)
        XCTAssertEqual(PlazaFlagRounds.current(at: 10_000_000, in: r), 19)
        XCTAssertNil(PlazaFlagRounds.index(answering: r[0].inputAt - 1, in: r))
        XCTAssertEqual(PlazaFlagRounds.index(answering: r[0].inputAt, in: r), 0)
        XCTAssertNil(PlazaFlagRounds.index(answering: r[0].deadline, in: r))
        XCTAssertEqual(PlazaFlagRounds.index(answering: r[1].inputAt, in: r), 1)
    }

    func testBlueAndWhiteAreEven() {
        var blue = 0, all = 0
        for seed in seeds {
            for round in PlazaFlagRounds.make(seed: seed) {
                all += round.flags.count
                blue += round.flags.filter { $0 == .blue }.count
            }
        }
        let share = Double(blue) / Double(all)
        XCTAssertTrue((0.47...0.53).contains(share), "blue share \(share)")
    }

    /// Pinned so the Mac and Windows make the same rounds. IF THIS FAILS after the game has shipped, a change needs `flags2` (spec §10).
    func testPinnedRounds() {
        let pins: [(UInt64, String)] = [(1, "96ba5e0c5ef1b2c1c668a22163f3e4f9af8a31d57d5ad401af3e1cd5a66af5e4"), (42, "32870995fb86f1b54f29c2873bb9d84f8aeabd0e3498f086639254a6316c49c2"), (0xDEAD_BEEF, "327c9300eee7b9ca41adfa71976e395bafff80e172e4b7db7c86d3885dcc533a")]
        for (seed, hash) in pins {
            let text = Self.text(PlazaFlagRounds.make(seed: seed))
            XCTAssertEqual(PlazaParityGoldens.sha256Hex(Array(text.utf8)), hash, "seed \(seed)")
        }
    }

    /// One digest over all 2,000 round lists, so a change in a rarely taken branch is seen.
    func testPinnedRoundDigest() {
        let hashes = seeds.map { PlazaParityGoldens.sha256Hex(Array(Self.text(PlazaFlagRounds.make(seed: $0)).utf8)) }
        XCTAssertEqual(PlazaParityGoldens.sha256Hex(Array(hashes.joined().utf8)), "ff931b77bf0ea15d447fd1e7f01dc85f1a329eec1ebeee9bd91f15bbc0599bfb")
    }
}
