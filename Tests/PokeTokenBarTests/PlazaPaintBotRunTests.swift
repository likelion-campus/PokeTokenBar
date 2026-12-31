import XCTest
@testable import PokeTokenBar

/// Whole paint games played by bots on the real plaza map, on `PlazaPaintNet` with every link delayed 0.05 s.
/// A bot stands on a seeded paintable tile and, every `PlazaWalker.runStepDuration`, steps to the walkable neighbour that starts a
/// shortest path to the nearest paintable cell that is not its side's on its own board (ties by the seeded generator).
/// Bots do not block each other. Two tests: every PC's board ends equal, and (env-gated) the measurement report for the designer.
@MainActor
final class PlazaPaintBotRunTests: XCTestCase {
    private static let playerCounts = [2, 3, 4, 6, 10, 20]

    /// What one game measured.
    private struct Run {
        var players: Int
        var seed: UInt64
        var share30 = 0.0, share60 = 0.0, share90 = 0.0     // painted / paintable on the dealer's board
        var flipped = 0                                     // cells that changed side at least once
        var margin = 0                                      // winning margin in cells (top score minus the next)
        var stepsMean = 0.0, stepsMax = 0                   // steps notes per second on one link
        var bytesDealerMean = 0.0, bytesOtherMean = 0.0, bytesMax = 0   // bytes per second received: the dealer, the other PCs (mean), the busiest PC
        var allNotesMax = 0                                 // notes of every kind per second on one link (the bucket's rule)
        var painters = 0                                    // bots that sent at least one step
        var endedAfter = 0.0                                // the end, in seconds of the dealer's play clock
        var finalOwnersEqual = false
        var countsMatchEnd = false
        var countsSumToPainted = false
        var seatsSeen = 0                                   // seats the dealer's board showed as an owner at some moment (read each tick)
    }

    // MARK: the map

    private static let walkable: [Bool] = (0..<PlazaPaint.cellCount).map { PlazaMapData.map.isWalkable(PlazaPaint.tile(ofCell: $0)) }
    private static let paintableCells: [Int] = (0..<PlazaPaint.cellCount).filter { PlazaPaint.paintable[$0] }

    /// Breadth-first search buffers, allocated once per game.
    private struct Search {
        var dist = [Int32](repeating: -1, count: PlazaPaint.cellCount)
        var parent = [Int32](repeating: -1, count: PlazaPaint.cellCount)
        var queue = [Int32](repeating: 0, count: PlazaPaint.cellCount)
        var found = [Int32](repeating: 0, count: PlazaPaint.cellCount)
    }

    /// The tile to step to from `from`: the first step of a shortest path to the nearest paintable cell whose owner is not on `side`.
    /// Equally near targets are chosen with `rng`. With nothing left to take, any walkable neighbour.
    private static func nextCell(from: Int, owners: [UInt8], seat: Int, players: Int, rng: inout PlazaSplitMix64, _ s: inout Search) -> Int {
        let columns = PlazaPaint.columns, rows = PlazaPaint.rows
        let mySide = PlazaPaint.side(seat: seat, players: players)
        for i in 0..<PlazaPaint.cellCount { s.dist[i] = -1 }
        var head = 0, tail = 0
        s.queue[tail] = Int32(from); tail += 1
        s.dist[from] = 0
        s.parent[from] = -1
        var foundCount = 0
        var foundDist: Int32 = -1
        var firstNeighbour = -1
        while head < tail {
            let c = Int(s.queue[head]); head += 1
            let d = s.dist[c]
            if foundDist >= 0, d > foundDist { break }
            if c != from, PlazaPaint.paintable[c] {
                let o = owners[c]
                if o == PlazaPaintBoard.unpainted || PlazaPaint.side(seat: Int(o), players: players) != mySide {
                    foundDist = d
                    s.found[foundCount] = Int32(c); foundCount += 1
                    continue
                }
            }
            let x = c % columns, y = c / columns
            for k in 0..<4 {
                let nx = x + (k == 0 ? 1 : k == 1 ? -1 : 0), ny = y + (k == 2 ? 1 : k == 3 ? -1 : 0)
                guard nx >= 0, ny >= 0, nx < columns, ny < rows else { continue }
                let n = ny * columns + nx
                guard walkable[n], s.dist[n] < 0 else { continue }
                s.dist[n] = d + 1
                s.parent[n] = Int32(c)
                s.queue[tail] = Int32(n); tail += 1
                if c == from, firstNeighbour < 0 { firstNeighbour = n }
            }
        }
        if foundCount > 0 {
            var c = Int(s.found[Int(rng.next() % UInt64(foundCount))])
            while Int(s.parent[c]) != from { c = Int(s.parent[c]) }
            return c
        }
        return firstNeighbour >= 0 ? firstNeighbour : from
    }

    // MARK: one game

    private func play(players: Int, seed: UInt64) -> Run {
        let net = PlazaPaintNet(nodes: players, seed: seed)
        for i in 0..<players { for j in 0..<players where i != j { net.links[i][j].delay = 0.05 } }
        net.start(players: players)
        var run = Run(players: players, seed: seed)
        var rng = PlazaSplitMix64(seed: seed)
        var search = Search()
        var position = (0..<players).map { _ in Self.paintableCells[Int(rng.next() % UInt64(Self.paintableCells.count))] }
        var budgetMs = [Int](repeating: 0, count: players)
        var flipped = [Bool](repeating: false, count: PlazaPaint.cellCount)
        let seats = (0..<players).map { net.seat(of: $0)! }
        let playStart = net.nodes[0].engine.paintPlayStart(now: net.now)!.timeIntervalSince1970
        let paintable = Double(PlazaPaint.paintableCount)
        func share() -> Double { Double(net.board(0).counts.reduce(0, +)) / paintable }

        var seatSeen = [Bool](repeating: false, count: players)
        var played = 0     // substeps of play
        var ended = false
        while played < 5 * 100 {     // 100 s at most; the dealer ends it at 92 s
            net.step(seconds: 0.2)
            for (seat, n) in net.board(0).counts.enumerated() where n > 0 { seatSeen[seat] = true }
            let clock = net.clock - playStart
            if clock >= 0, !ended {
                played += 1
                for i in 0..<players {
                    budgetMs[i] += 200
                    while budgetMs[i] >= 75 {
                        budgetMs[i] -= 75
                        let b = net.board(i)
                        let next = Self.nextCell(from: position[i], owners: b.owners, seat: seats[i], players: players, rng: &rng, &search)
                        guard next != position[i] else { continue }
                        position[i] = next
                        let owner = b.owners[next]
                        if played <= 450, PlazaPaint.paintable[next], owner != PlazaPaintBoard.unpainted,
                           PlazaPaint.side(seat: Int(owner), players: players) != PlazaPaint.side(seat: seats[i], players: players) {
                            flipped[next] = true
                        }
                        net.walk(i, [PlazaPaint.tile(ofCell: next)])
                    }
                }
                if played == 150 { run.share30 = share() }
                if played == 300 { run.share60 = share() }
                if played == 450 { run.share90 = share() }
            }
            if net.nodes[0].engine.state?.endedAt != nil, !ended {
                ended = true
                run.endedAfter = net.nodes[0].engine.state!.endedAt! - playStart
                break
            }
        }
        net.step(seconds: 3)     // the final map and the ended state reach everyone
        run.seatsSeen = seatSeen.filter { $0 }.count
        run.flipped = flipped.filter { $0 }.count

        let dealer = net.nodes[0].engine.state!
        let dealerBoard = net.board(0)
        run.finalOwnersEqual = (1..<players).allSatisfy { net.board($0).owners == dealerBoard.owners }
        run.countsMatchEnd = dealer.paint?.counts == dealerBoard.counts
        run.countsSumToPainted = dealerBoard.counts.reduce(0, +) == dealerBoard.owners.filter { $0 != PlazaPaintBoard.unpainted }.count
        if let r = PlazaPaint.result(of: dealer) {
            let sorted = r.scores.sorted(by: >)
            run.margin = sorted.count > 1 ? sorted[0] - sorted[1] : sorted.first ?? 0
        }

        // Traffic. Every note a node sends goes to every other node, so a link i -> j carries what i sent.
        // Seconds are counted from the play start; the countdown before it is left out of the report columns.
        // The bucket rule itself is checked on whole seconds of the shared clock, every kind of note.
        var absolute = [Int: Int]()          // sender * 100_000 + second -> notes of any kind
        var steps = [Int: Int]()             // sender * 1000 + play second -> steps notes
        var bytes = [Int: Int]()             // sender * 1000 + play second -> bytes sent (what each other PC receives)
        var senders = Set<Int>()
        var stepsIn90 = 0
        var lastSecond = 0
        for n in net.sent {
            absolute[n.from * 100_000 + Int((n.at - PlazaPaintNet.origin).rounded(.down)), default: 0] += 1
            let sec = Int((n.at - playStart).rounded(.down))
            guard sec >= 0 else { continue }
            lastSecond = max(lastSecond, sec)
            if n.note.op == .steps {
                if sec < 90 { stepsIn90 += 1 }
                steps[n.from * 1000 + sec, default: 0] += 1
                if n.note.again == nil { senders.insert(n.from) }
            }
            var size = 0
            do { size = try TeamWire.encode(.paint(n.note)).count } catch { XCTFail("a paint note did not encode: \(error)") }
            bytes[n.from * 1000 + sec, default: 0] += size
        }
        run.allNotesMax = absolute.values.max() ?? 0
        run.painters = senders.count
        let seconds = lastSecond + 1
        run.stepsMean = Double(stepsIn90) / Double(players * 90)
        run.stepsMax = steps.values.max() ?? 0
        // A PC receives, in a second, everything the others sent in it (the 0.05 s delay only shifts it).
        var received = [Double](repeating: 0, count: players)
        var receivedMax = 0
        for sec in 0..<seconds {
            var total = 0
            for from in 0..<players { total += bytes[from * 1000 + sec] ?? 0 }
            for j in 0..<players {
                let mine = total - (bytes[j * 1000 + sec] ?? 0)
                received[j] += Double(mine)
                receivedMax = max(receivedMax, mine)
            }
        }
        run.bytesDealerMean = received[0] / Double(seconds)
        run.bytesOtherMean = received.dropFirst().reduce(0, +) / Double((players - 1) * seconds)
        run.bytesMax = receivedMax
        return run
    }

    // MARK: tests

    func testEveryBoardEndsEqualForEveryPlayerCount() async {
        for players in Self.playerCounts {
            let run = play(players: players, seed: 1)
            let tag = "\(players) players"
            XCTAssertTrue(run.finalOwnersEqual, "\(tag): every board equals the dealer's")
            XCTAssertTrue(run.countsMatchEnd, "\(tag): the end's counts are the dealer's board's")
            XCTAssertTrue(run.countsSumToPainted, "\(tag): counts sum to the painted cells")
            XCTAssertLessThanOrEqual(run.allNotesMax, TeamSession.paintPerSecond, "\(tag): notes on one link in one second")
            // A real game, not an empty one.
            XCTAssertEqual(run.painters, players, "\(tag): every bot painted")
            XCTAssertEqual(run.seatsSeen, players, "\(tag): the dealer's board showed every seat as an owner (steps arrived)")
            XCTAssertGreaterThan(run.share90, 0.05, "\(tag): the board got painted")
            if players >= 4 { XCTAssertGreaterThan(run.flipped, 0, "\(tag): some cell changed side") }
            XCTAssertGreaterThanOrEqual(run.endedAfter, 92 - 1e-3, "\(tag): the dealer's 92 s end, not an early one")
            XCTAssertLessThan(run.endedAfter, 92.4, "\(tag)")
        }
    }

    func testTheReport() async throws {
        guard let path = PlazaRenderEnv.value("PTB_PAINT_REPORT") else { throw XCTSkip("PTB_PAINT_REPORT not set") }
        var lines = ["players seed share30 share60 share90 flipped_own_board margin steps/s/link_mean_over_90s steps/s/link_max bytes/s/dealer_mean bytes/s/other_mean bytes/s/PC_max allnotes/s/link_max endedAfter ok"]
        for players in Self.playerCounts {
            for seed in UInt64(1)...5 {
                let r = play(players: players, seed: seed)
                let ok = r.finalOwnersEqual && r.countsMatchEnd && r.countsSumToPainted
                lines.append(String(format: "%d %d %.3f %.3f %.3f %d %d %.2f %d %.0f %.0f %d %d %.2f %@", players, Int(seed), r.share30, r.share60, r.share90,
                                    r.flipped, r.margin, r.stepsMean, r.stepsMax, r.bytesDealerMean, r.bytesOtherMean, r.bytesMax, r.allNotesMax, r.endedAfter,
                                    ok ? "equal" : "DIFFER"))
            }
        }
        try (lines.joined(separator: "\n") + "\n").write(toFile: path, atomically: true, encoding: .utf8)
    }
}
