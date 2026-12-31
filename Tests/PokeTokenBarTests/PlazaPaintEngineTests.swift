import XCTest
@testable import PokeTokenBar

/// The paint game's engine: steps, the dealer's map, the end, and what each PC does with the notes it hears, on a small in-memory net.
@MainActor
final class PlazaPaintEngineTests: XCTestCase {
    private typealias Net = PlazaPaintNet
    private let unpainted = PlazaPaintBoard.unpainted

    private func sameOwners(_ net: Net, _ nodes: [Int], file: StaticString = #filePath, line: UInt = #line) {
        let first = net.board(nodes[0]).owners
        for n in nodes.dropFirst() { XCTAssertEqual(net.board(n).owners, first, "node \(n)", file: file, line: line) }
    }

    /// A note as the dealer (or anyone) would build it from a board with these owners and batch numbers.
    private func mapNote(_ net: Net, owners: [Int: Int] = [:], included: [Int: Int] = [:], seq: Int, final: Bool = false,
                         game: String? = nil, players: Int = 3) -> PlazaPaintNote {
        var b = PlazaPaintBoard(players: players)
        for (cell, seat) in owners { b.stamp(seat: seat, cell: cell) }
        for (seat, n) in included { b.keepOwn(seat: seat, PlazaPaintBatch(seq: n, cells: [])) }
        return .map(game: game ?? net.gameID, board: b, seq: seq, final: final)
    }

    private func stepsNote(_ net: Net, seq: Int, _ cells: [Int], game: String? = nil, again: Bool = false) -> PlazaPaintNote {
        .steps(game: game ?? net.gameID, PlazaPaintBatch(seq: seq, cells: cells, again: again))
    }

    func testMyStepsPaintMyBoardAtOnceAndReachTheOthers() async {
        let net = Net(nodes: 3)
        net.start(players: 3)
        net.step(seconds: 3.4)
        let mine = Net.cells(3)
        let seat = UInt8(net.seat(of: 1)!)
        net.walk(1, cells: mine)
        for c in mine { XCTAssertEqual(net.board(1).owners[c], seat) }
        XCTAssertEqual(net.board(0).owners[mine[0]], unpainted, "nothing has travelled yet")
        net.step(seconds: 0.4)
        for n in 0..<3 { for c in mine { XCTAssertEqual(net.board(n).owners[c], seat, "node \(n)") } }
    }

    func testStepsBeforeTheCountdownEndsAndAfterNinetySecondsDoNotCount() async {
        let net = Net(nodes: 3)
        net.start(players: 3)
        let c = Net.cells(2)
        XCTAssertEqual(net.nodes[1].engine.paintTimeLeft(now: net.now)!, 90, accuracy: 1e-6)
        net.walk(1, cells: [c[0]])
        XCTAssertEqual(net.board(1).owners[c[0]], unpainted, "the countdown is still running")
        XCTAssertTrue(net.nodes[1].engine.paintOutbox(now: net.now).isEmpty)
        net.step(seconds: 3 + 91)
        XCTAssertNil(net.nodes[0].engine.state?.endedAt)
        XCTAssertEqual(net.nodes[1].engine.paintTimeLeft(now: net.now), 0)
        net.walk(1, cells: [c[1]])
        XCTAssertEqual(net.board(1).owners[c[1]], unpainted, "the ninety seconds are over")
        net.step(seconds: 3)
        XCTAssertNotNil(net.nodes[0].engine.state?.endedAt)
        for n in 0..<3 { XCTAssertEqual(net.board(n).counts, [0, 0, 0], "node \(n)") }
    }

    func testAWatcherSeesTheBoardAndPaintsNothing() async {
        let net = Net(nodes: 4)
        net.start(players: 3)
        net.step(seconds: 3.4)
        net.walk(1, cells: Net.cells(3))
        net.step(seconds: 2.4)
        let w = net.nodes[3]
        XCTAssertNil(w.joined)
        XCTAssertNotEqual(net.board(0).counts, [0, 0, 0])
        XCTAssertEqual(w.engine.paintBoard?.owners, net.board(0).owners)
        let before = w.engine.paintBoard
        w.engine.paintStepped(Net.tiles(Net.cells(2, skip: 30)), now: net.now)
        XCTAssertEqual(w.engine.paintBoard, before)
        XCTAssertTrue(w.engine.paintOutbox(now: net.now).isEmpty)
        net.step(seconds: 10)
        XCTAssertTrue(net.sent.filter { $0.from == 3 }.isEmpty, "a watcher never sends")
        // Cut off, a watcher is not a player cut off: `isolated` must not touch it.
        w.connected = false
        net.step(seconds: 12)
        XCTAssertNil(w.engine.lostConnection)
        XCTAssertNil(w.joined)
    }

    func testAWatcherWhoOpenedThePlazaLateHasNoClock() async {
        let net = Net(nodes: 4)
        net.nodes[3].inPlaza = false
        net.start(players: 3)
        net.step(seconds: 3.4)
        net.walk(1, cells: Net.cells(3))
        net.step(seconds: 20)
        net.nodes[3].inPlaza = true
        net.step(seconds: 2.2)
        XCTAssertNil(net.nodes[3].engine.paintTimeLeft(now: net.now))
        XCTAssertNil(net.nodes[3].engine.paintPlayStart(now: net.now))
        XCTAssertNotEqual(net.board(0).counts, [0, 0, 0])
        XCTAssertEqual(net.board(3).owners, net.board(0).owners)
    }

    func testNotesForAGameIDoNotHoldAreDropped() async {
        let net = Net(nodes: 3)
        net.start(players: 3)
        net.step(seconds: 3.4)
        net.walk(1, cells: Net.cells(2))
        net.step(seconds: 1)
        let cell = Net.cells(1, skip: 40)[0]
        let before = net.board(2)
        let next = before.have[net.seat(of: 1)!] + 1
        net.nodes[2].engine.paintHeard(stepsNote(net, seq: next, [cell], game: "other@1"), from: "b", now: net.now)
        net.nodes[2].engine.paintHeard(mapNote(net, owners: [cell: 1], seq: 500, game: "other@1"), from: "a", now: net.now)
        XCTAssertEqual(net.board(2), before)
        // The same notes with the right id do land: the drop was about the id.
        net.nodes[2].engine.paintHeard(stepsNote(net, seq: next, [cell]), from: "b", now: net.now)
        XCTAssertEqual(net.board(2).owners[cell], UInt8(net.seat(of: 1)!))
    }

    func testAMapHealsABoardThatMissedTheFirstSteps() async {
        let net = Net(nodes: 3)
        net.start(players: 3)
        net.step(seconds: 3.4)
        let until = net.clock + 3
        for from in [0, 1] { net.links[from][2].drop = { [unowned net] n in n.op == .steps && net.clock < until } }
        let mine = Net.cells(4)
        net.walk(1, cells: mine)
        net.step(seconds: 0.4)
        XCTAssertEqual(net.board(0).owners[mine[0]], UInt8(net.seat(of: 1)!))
        XCTAssertEqual(net.board(2).owners[mine[0]], unpainted, "node 2 missed the steps")
        net.step(seconds: 3)
        sameOwners(net, [0, 1, 2])
        XCTAssertEqual(net.board(2).owners[mine[0]], UInt8(net.seat(of: 1)!))
    }

    func testOneDroppedBatchConvergesAndCounts() async {
        let net = Net(nodes: 3)
        net.start(players: 3)
        var dropped = 0
        net.links[1][0].drop = { n in
            guard n.op == .steps, n.seq == 2, n.again == nil else { return false }
            dropped += 1
            return true
        }
        net.step(seconds: 3.4)
        let cells = Net.cells(5)
        net.walk(1, cells: Array(cells[0..<2])); net.step(seconds: 0.4)
        net.walk(1, cells: Array(cells[2..<4])); net.step(seconds: 0.4)
        net.walk(1, cells: [cells[4]])
        net.step(seconds: 5)
        XCTAssertEqual(dropped, 1)
        sameOwners(net, [0, 1, 2])
        let seat = net.seat(of: 1)!
        XCTAssertEqual(net.board(0).have[seat], 3)
        for c in cells { XCTAssertEqual(net.board(0).owners[c], UInt8(seat)) }
    }

    func testAResendFillsOnlyEmptyCells() async {
        let net = Net(nodes: 3)
        net.start(players: 3)
        net.links[1][0].drop = { n in n.op == .steps && n.seq == 2 && n.again == nil }
        net.step(seconds: 3.4)
        let cs = Net.cells(2)
        net.walk(1, cells: [cs[0]]); net.step(seconds: 0.4)
        net.walk(1, cells: [cs[1]]); net.step(seconds: 0.4)
        XCTAssertEqual(net.board(0).owners[cs[1]], unpainted, "the dealer never got batch 2")
        net.walk(2, cells: [cs[1]])
        net.step(seconds: 6)
        let two = UInt8(net.seat(of: 2)!)
        for n in 0..<3 { XCTAssertEqual(net.board(n).owners[cs[1]], two, "node \(n)") }
        XCTAssertEqual(net.board(0).have[net.seat(of: 1)!], 2, "the resend was taken, and counted")
        XCTAssertEqual(net.board(0).owners[cs[0]], UInt8(net.seat(of: 1)!))
    }

    func testResendsStopWhenTheDealerNeverTakesThem() async {
        let net = Net(nodes: 3)
        net.start(players: 3)
        net.links[1][0].drop = { _ in true }
        net.step(seconds: 3.4)
        net.walk(1, cells: Net.cells(1))
        net.step(seconds: 12)
        let again = net.sent.filter { $0.from == 1 && $0.note.again == true }
        let firstBatch = net.sent.first { $0.from == 1 && $0.note.op == .steps }!.at
        let maps = net.heard.filter { $0.to == 1 && $0.note.op == .map && $0.at > firstBatch }
        XCTAssertGreaterThanOrEqual(maps.count, 3)
        XCTAssertFalse(again.isEmpty, "it asks again at first")
        for a in again { XCTAssertLessThan(a.at, maps[2].at, "no resend once the third map showed the same number") }
    }

    func testAMapFromSomeoneWhoIsNotTheDealerIsDropped() async {
        let net = Net(nodes: 3)
        net.start(players: 3)
        net.step(seconds: 0.4)
        let cell = Net.cells(1, skip: 50)[0]
        let before = net.board(2)
        net.nodes[2].engine.paintHeard(mapNote(net, owners: [cell: 1], seq: 500), from: "b", now: net.now)
        XCTAssertEqual(net.board(2), before)
        net.nodes[2].engine.paintHeard(mapNote(net, owners: [cell: 1], seq: 500), from: "a", now: net.now)
        XCTAssertEqual(net.board(2).owners[cell], 1, "the dealer's own map lands")
    }

    func testAnOlderOrRepeatedMapFromTheSameDealerIsDropped() async {
        let net = Net(nodes: 3)
        net.start(players: 3)
        net.step(seconds: 0.4)
        let (s0, s1) = (net.seat(of: 0)!, net.seat(of: 1)!)
        let cs = Net.cells(4, skip: 60)
        // Node 1's batch 2 arrives before batch 1: it waits.
        net.nodes[2].engine.paintHeard(stepsNote(net, seq: 2, [cs[1]]), from: "b", now: net.now)
        net.nodes[2].engine.paintHeard(mapNote(net, owners: [cs[0]: s0], seq: 12), from: "a", now: net.now)
        let snapshot = net.board(2)
        XCTAssertEqual(snapshot.owners[cs[0]], UInt8(s0))
        net.nodes[2].engine.paintHeard(mapNote(net, owners: [cs[3]: s0], seq: 11), from: "a", now: net.now)
        XCTAssertEqual(net.board(2), snapshot, "an older map")
        net.nodes[2].engine.paintHeard(mapNote(net, owners: [cs[3]: s0], seq: 12), from: "a", now: net.now)
        XCTAssertEqual(net.board(2), snapshot, "the same map twice")
        net.nodes[2].engine.paintHeard(stepsNote(net, seq: 1, [cs[2]]), from: "b", now: net.now)
        XCTAssertEqual(net.board(2).have[s1], 2, "the waiting batch still applies when the gap fills")
        XCTAssertEqual(net.board(2).owners[cs[1]], UInt8(s1))
        XCTAssertEqual(net.board(2).owners[cs[2]], UInt8(s1))
    }

    func testAMapFromANewDealerIsAppliedWhateverItsNumber() async {
        let net = Net(nodes: 3)
        net.start(players: 3)
        net.step(seconds: 3.4)
        net.nodes[2].engine.paintHeard(mapNote(net, seq: 5), from: "a", now: net.now)
        XCTAssertEqual(net.board(2).mapSeq, 5)
        net.links[1][2].drop = { $0.op == .steps }
        net.close(0)
        net.step(seconds: 3.6)
        XCTAssertEqual(net.nodes[2].engine.paintDealer, "b")
        let cell = Net.cells(1, skip: 70)[0]
        net.walk(1, cells: [cell])
        net.step(seconds: 3)
        let first = net.sent.first { $0.from == 1 && $0.note.op == .map }!
        XCTAssertLessThan(first.note.seq, 5, "the new dealer numbers from what it applied")
        XCTAssertEqual(net.board(2).owners[cell], UInt8(net.seat(of: 1)!), "node 2 got the cell by the new dealer's map alone")
    }

    func testAStepsNoteFromAPlayerWhoLeftThePlazaIsDropped() async {
        let net = Net(nodes: 3)
        net.start(players: 3)
        net.step(seconds: 3.4)
        let cs = Net.cells(2, skip: 80)
        net.nodes[2].engine.paintHeard(stepsNote(net, seq: 1, [cs[0]]), from: "b", now: net.now)
        XCTAssertEqual(net.board(2).owners[cs[0]], UInt8(net.seat(of: 1)!), "a player's steps count")
        net.close(1)
        net.step(seconds: 0.4)
        net.nodes[2].engine.paintHeard(stepsNote(net, seq: 2, [cs[1]]), from: "b", now: net.now)
        XCTAssertEqual(net.board(2).owners[cs[1]], unpainted)
    }

    func testTheDealerEndsAtNinetyTwoSecondsWithItsCounts() async {
        let net = Net(nodes: 3)
        net.start(players: 3)
        // Node 2 hears nothing but the final map, so only that can bring its board right.
        net.links[0][2].drop = { !($0.op == .map && $0.final == true) }
        net.links[1][2].drop = { _ in true }
        net.step(seconds: 3.4)
        net.walk(1, cells: Net.cells(5))
        net.walk(2, cells: Net.cells(5, skip: 10))
        net.step(seconds: 20)
        XCTAssertEqual(net.board(2).counts[net.seat(of: 1)!], 0, "node 2 is cut off from the steps")
        net.step(seconds: 80)
        let s = net.nodes[0].engine.state!
        let start = net.nodes[0].engine.paintPlayStart(now: net.now)!.timeIntervalSince1970
        let elapsed = s.endedAt! - start
        XCTAssertGreaterThanOrEqual(elapsed, 92 - 1e-3)
        XCTAssertLessThan(elapsed, 92.4)
        XCTAssertEqual(s.paint!.counts, net.board(0).counts)
        XCTAssertEqual(s.paint!.counts.reduce(0, +), 10)
        sameOwners(net, [0, 1, 2])
        let result = PlazaPaint.result(of: s)
        XCTAssertNotNil(result)
        for n in 0..<3 { XCTAssertEqual(PlazaPaint.result(of: net.nodes[n].engine.state!), result, "node \(n)") }
        XCTAssertEqual(net.nodes.map(\.endWrites).reduce(0, +), 1)
    }

    func testAFinalMapBeforeTheEndIsHeldAndThenApplied() async {
        let net = Net(nodes: 3)
        net.start(players: 3)
        net.nodes[2].learns = false
        net.links[0][2].drop = { !($0.op == .map && $0.final == true) }
        net.links[1][2].drop = { _ in true }
        net.step(seconds: 3.4)
        net.walk(1, cells: Net.cells(4))
        net.step(seconds: 92)
        XCTAssertNotNil(net.nodes[0].engine.state?.endedAt)
        XCTAssertTrue(net.heard.contains { $0.to == 2 && $0.note.final == true }, "the final map reached node 2")
        XCTAssertNil(net.nodes[2].engine.state?.endedAt, "node 2 has not heard of the end")
        XCTAssertEqual(net.board(2).counts, [0, 0, 0], "the final map waits")
        net.nodes[2].learns = true
        net.step(seconds: 0.4)
        XCTAssertNotNil(net.nodes[2].engine.state?.endedAt)
        XCTAssertEqual(net.board(2).owners, net.board(0).owners)
    }

    func testAFinalMapThatDisagreesWithTheCountsIsRefused() async {
        let net = Net(nodes: 3)
        net.start(players: 3)
        net.nodes[2].learns = false
        for from in [0, 1] { net.links[from][2].drop = { _ in true } }
        net.step(seconds: 3.4)
        net.walk(1, cells: Net.cells(4))
        net.step(seconds: 92)
        let truth = net.board(0)
        var bad = truth
        bad.stamp(seat: 0, cell: Net.cells(1, skip: 90)[0])
        XCTAssertNotEqual(bad.counts, truth.counts)
        let stale = net.board(2)
        // Before the end: held. At the end: judged, and refused.
        net.nodes[2].engine.paintHeard(.map(game: net.gameID, board: bad, seq: 5000, final: true), from: "a", now: net.now)
        net.nodes[2].learns = true
        net.step(seconds: 0.4)
        XCTAssertNotNil(net.nodes[2].engine.state?.endedAt)
        XCTAssertEqual(net.board(2).owners, stale.owners)
        net.step(seconds: 3)
        XCTAssertEqual(net.board(2).owners, stale.owners, "held, never applied while the end does not match it")
        // After the end: refused at once.
        net.nodes[2].engine.paintHeard(.map(game: net.gameID, board: bad, seq: 5001, final: true), from: "a", now: net.now)
        XCTAssertEqual(net.board(2).owners, stale.owners)
        // The honest one lands.
        net.nodes[2].engine.paintHeard(.map(game: net.gameID, board: truth, seq: 5002, final: true), from: "a", now: net.now)
        XCTAssertEqual(net.board(2).owners, truth.owners)
    }

    func testTheHostLeavingHandsTheDealOver() async {
        let net = Net(nodes: 3)
        net.start(players: 3)
        net.step(seconds: 3.4)
        let hostCells = Net.cells(3, skip: 20)
        net.walk(0, cells: hostCells)
        net.step(seconds: 26.6)
        net.close(0)
        net.step(seconds: 3.4)
        XCTAssertEqual(net.nodes[1].engine.paintDealer, "b")
        net.walk(1, cells: Net.cells(2))
        net.step(seconds: 80)
        let ends = net.nodes.map(\.endWrites)
        XCTAssertEqual(ends.reduce(0, +), 1)
        XCTAssertEqual(ends[1], 1, "the new dealer wrote it")
        let aFirst = net.sent.filter { $0.from == 0 && $0.note.op == .map }.map(\.note.seq)
        let bSeqs = net.sent.filter { $0.from == 1 && $0.note.op == .map }.map(\.note.seq)
        XCTAssertGreaterThan(bSeqs.first!, aFirst.last!)
        XCTAssertEqual(bSeqs, bSeqs.sorted())
        XCTAssertGreaterThan(bSeqs.count, 10)
        XCTAssertEqual(Set(bSeqs).count, bSeqs.count, "every map has a new number")
        let s = net.nodes[1].engine.state!
        let elapsed = s.endedAt! - net.nodes[1].engine.paintPlayStart(now: net.now)!.timeIntervalSince1970
        XCTAssertGreaterThanOrEqual(elapsed, 92 - 1e-3)
        XCTAssertLessThan(elapsed, 92.4)
        XCTAssertGreaterThanOrEqual(s.paint!.counts[net.seat(of: 0)!], 3, "the host's cells stay in the counts")
        XCTAssertEqual(s.paint!.left, [net.seat(of: 0)!])
    }

    func testATeamGameEndsAtOnceWhenOneTeamIsGone() async {
        let net = Net(nodes: 4)
        net.start(players: 4)
        net.step(seconds: 3.4)
        let mySide = PlazaPaint.side(seat: net.seat(of: 0)!, players: 4)
        let gone = (1..<4).filter { PlazaPaint.side(seat: net.seat(of: $0)!, players: 4) != mySide }
        XCTAssertEqual(gone.count, 2)
        net.walk(0, cells: Net.cells(1))
        for (k, g) in gone.enumerated() { net.walk(g, cells: Net.cells(6, skip: 100 + 10 * k)) }
        net.step(seconds: 1)
        let closedAt = net.clock
        for g in gone { net.close(g) }
        net.step(seconds: 3.4)
        let s = net.nodes[0].engine.state!
        XCTAssertNotNil(s.endedAt)
        XCTAssertLessThanOrEqual(s.endedAt! - closedAt, 3.4 + 1e-6)
        let result = PlazaPaint.result(of: s)!
        XCTAssertEqual(result.winners, (0..<4).filter { PlazaPaint.side(seat: $0, players: 4) == mySide })
        XCTAssertGreaterThan(result.scores[1 - mySide], result.scores[mySide], "the leavers' team had more cells")
    }

    func testASoloGameEndsWhenOneIsLeft() async {
        let net = Net(nodes: 3)
        net.start(players: 3)
        net.step(seconds: 3.4)
        net.walk(0, cells: Net.cells(1))
        net.walk(1, cells: Net.cells(6, skip: 100))
        net.step(seconds: 1)
        net.close(2)
        net.step(seconds: 4)
        XCTAssertNil(net.nodes[0].engine.state?.endedAt, "two of three are still here")
        net.close(1)
        net.step(seconds: 3.4)
        let s = net.nodes[0].engine.state!
        XCTAssertNotNil(s.endedAt)
        let result = PlazaPaint.result(of: s)!
        XCTAssertEqual(result.winners, [net.seat(of: 0)!])
        XCTAssertFalse(result.winners.contains(net.seat(of: 1)!))
        XCTAssertEqual(s.winner, "a")
        XCTAssertEqual(s.paint!.left, [net.seat(of: 1)!, net.seat(of: 2)!].sorted())
    }

    func testAPlayerWhoReopensThePlazaWatchesAndKeepsItsCells() async {
        let net = Net(nodes: 3)
        net.start(players: 3)
        net.step(seconds: 3.4)
        let mine = Net.cells(4)
        net.walk(1, cells: mine)
        net.step(seconds: 16.6)
        net.close(1)
        net.step(seconds: 10)
        net.reopen(1)
        net.step(seconds: 3.6)
        let e = net.nodes[1].engine
        XCTAssertTrue(e.paintLeft.contains("b"))
        XCTAssertNil(e.paintTimeLeft(now: net.now))
        let before = net.board(1)
        net.walk(1, cells: Net.cells(2, skip: 200))
        XCTAssertEqual(net.board(1), before, "a returning player only watches")
        net.walk(2, cells: Net.cells(3, skip: 300))
        net.step(seconds: 2.4)
        XCTAssertEqual(net.board(1).owners, net.board(0).owners)
        XCTAssertEqual(net.board(1).counts[net.seat(of: 2)!], 3)
        net.step(seconds: 80)
        let s = net.nodes[0].engine.state!
        XCTAssertNotNil(s.endedAt)
        XCTAssertTrue(s.paint!.left.contains(net.seat(of: 1)!))
        XCTAssertGreaterThanOrEqual(PlazaPaint.result(of: s)!.scores[net.seat(of: 1)!], 4)
        XCTAssertEqual(net.board(1).owners, net.board(0).owners)
    }

    func testACutOffPlayerWritesNothing() async {
        let net = Net(nodes: 3)
        net.start(players: 3)
        net.step(seconds: 3.4)
        let cut = net.clock
        net.nodes[0].connected = false
        net.step(seconds: 12)
        XCTAssertTrue(net.sent.filter { $0.from == 0 && $0.at > cut && $0.note.op == .map }.isEmpty, "no map from a cut-off dealer")
        XCTAssertNil(net.nodes[0].engine.state?.endedAt)
        XCTAssertEqual(net.nodes[0].endWrites, 0)
        XCTAssertNil(net.nodes[0].joined)
        XCTAssertEqual(net.nodes[0].engine.lostConnection, net.nodes[0].engine.state?.id)
        XCTAssertEqual(net.nodes[1].engine.paintDealer, "b")
        XCTAssertNil(net.nodes[1].engine.state?.endedAt)
    }

    func testLosingTheGameClearsEverything() async {
        // Abandoned: the players leave while a watcher still hears them.
        let net = Net(nodes: 4)
        net.start(players: 3)
        net.step(seconds: 3.4)
        XCTAssertNotNil(net.nodes[3].engine.paintBoard)
        for n in 0..<3 { net.close(n) }
        net.step(seconds: 7)
        var w: PlazaGameEngine { net.nodes[3].engine }
        XCTAssertNil(w.state)
        XCTAssertNil(w.paintBoard)
        XCTAssertTrue(w.paintLeft.isEmpty)
        XCTAssertTrue(net.nodes[3].engine.paintOutbox(now: net.now).isEmpty)
        net.nodes[3].engine.paintStepped(Net.tiles(Net.cells(2)), now: net.now)
        XCTAssertNil(w.paintBoard)

        // Replaced by a newer game of another kind.
        let other = Net(nodes: 3)
        other.start(players: 3)
        other.step(seconds: 10)
        let newer = PlazaGameState(id: "a@new", kind: PlazaGameKind.bomb.rawValue, host: "a", opensAt: other.clock + 1)
        other.nodes[2].engine.learn(newer, from: "a", now: other.now)
        var e: PlazaGameEngine { other.nodes[2].engine }
        XCTAssertEqual(e.state?.id, "a@new")
        XCTAssertNil(e.paintBoard)
        XCTAssertTrue(other.nodes[2].engine.paintOutbox(now: other.now).isEmpty)
        other.nodes[2].engine.paintStepped(Net.tiles(Net.cells(2)), now: other.now)
        XCTAssertNil(e.paintBoard)
    }

    /// Node 1 stops seeing the host for a while, so it deals too, and their steps do not cross. Both reach 92 s in one step, before either
    /// hears the other's end. Returns the net right after that step, links healed, the two ends written and their final maps sent.
    /// `deafThird`: node 2 hears no note and learns no state.
    private func crossedEnds(hostCells: Int, otherCells: Int, deafThird: Bool = false) -> Net {
        let net = Net(nodes: 3)
        net.start(players: 3)
        net.step(seconds: 3.4)
        net.blind.insert([1, 0])
        net.links[0][1].drop = { $0.op == .steps }
        net.links[1][0].drop = { $0.op == .steps }
        if deafThird {
            net.nodes[2].learns = false
            for from in [0, 1] { net.links[from][2].drop = { _ in true } }
        }
        net.step(seconds: 3.4)
        XCTAssertEqual(net.nodes[1].engine.paintDealer, "b")
        XCTAssertEqual(net.nodes[0].engine.paintDealer, "a")
        net.walk(0, cells: Net.cells(hostCells))
        net.walk(1, cells: Net.cells(otherCells, skip: 10))
        net.walk(2, cells: Net.cells(2, skip: 20))
        let start = net.nodes[0].engine.paintPlayStart(now: net.now)!.timeIntervalSince1970
        while net.clock - start < 91.7 { net.step(seconds: 0.2) }
        XCTAssertNil(net.nodes[0].engine.state?.endedAt)
        net.learning = false
        net.step(seconds: 0.2)
        net.learning = true
        net.blind.removeAll()
        net.links[0][1].drop = { _ in false }
        net.links[1][0].drop = { _ in false }
        XCTAssertEqual(net.nodes.map(\.endWrites), [1, 1, 0], "two ends were written")
        XCTAssertNotEqual(net.nodes[0].engine.state!.paint!.counts, net.nodes[1].engine.state!.paint!.counts)
        return net
    }

    /// Returns whether the host's end is the one every node kept.
    private func twoDealers(hostCells: Int, otherCells: Int) -> Bool {
        let net = crossedEnds(hostCells: hostCells, otherCells: otherCells)
        let x = net.nodes[0].engine.state!.paint!
        net.step(seconds: 1.4)
        let kept = net.nodes[0].engine.state
        for n in 0..<3 { XCTAssertEqual(net.nodes[n].engine.state, kept, "node \(n) holds the one end") }
        for n in 0..<3 { XCTAssertEqual(net.board(n).counts, kept!.paint!.counts, "node \(n) shows the winning end's map") }
        sameOwners(net, [0, 1, 2])
        return kept?.paint == x
    }

    func testAHeldFinalMapSurvivesAnotherSeatsFinalMap() async {
        // 4/3 cells: the host's end E2 wins the merge and node 1's end E1 loses. Node 2 holds E1, hears the winner's final map F2 first
        // (it is held: its counts are not E1's), then the loser's F1 (applied at once). F2 must survive that, for when E2 arrives.
        let net = crossedEnds(hostCells: 4, otherCells: 3, deafThird: true)
        let e2 = net.nodes[0].engine.state!, e1 = net.nodes[1].engine.state!
        let f2 = net.sent.last { $0.from == 0 && $0.note.final == true }!.note
        let f1 = net.sent.last { $0.from == 1 && $0.note.final == true }!.note
        let x = net.nodes[2]
        x.engine.learn(e1, from: "b", now: net.now)
        XCTAssertEqual(x.engine.state, e1)
        x.engine.paintHeard(f2, from: "a", now: net.now)
        XCTAssertNotEqual(net.board(2).counts, e2.paint!.counts, "the winner's final map waits: it is not E1's")
        XCTAssertNotEqual(net.board(2).counts, e1.paint!.counts)
        x.engine.paintHeard(f1, from: "b", now: net.now)
        XCTAssertEqual(net.board(2).counts, e1.paint!.counts, "the loser's final map matches the end X holds")
        x.engine.learn(e2, from: "a", now: net.now)
        XCTAssertEqual(x.engine.state, e2)
        XCTAssertEqual(net.board(2).counts, e2.paint!.counts, "the winner's final map was kept")
        XCTAssertEqual(net.board(2).owners, net.board(0).owners)
    }

    func testAfterTheEndTheLeftSeatsComeFromThePayload() async {
        let net = Net(nodes: 4)
        net.nodes[3].inPlaza = false
        net.start(players: 3)
        net.step(seconds: 3.4)
        net.close(2)
        net.step(seconds: 89.6)
        net.nodes[3].inPlaza = true
        net.step(seconds: 1)
        XCTAssertNil(net.nodes[3].engine.state?.endedAt)
        XCTAssertTrue(net.nodes[3].engine.paintLeft.isEmpty, "before the end: the local view, which has not waited long enough")
        net.step(seconds: 3)
        let s = net.nodes[3].engine.state!
        XCTAssertNotNil(s.endedAt)
        XCTAssertEqual(s.paint!.left, [net.seat(of: 2)!])
        XCTAssertEqual(net.nodes[3].engine.paintLeft, ["c"])
    }

    func testTwoDealersBothEndingKeepOneEnd() async {
        // Both ends carry the same endedAt, so the merge falls to the payload text (the larger counts text wins): the walkers' amounts decide who wins (found by trying amounts with the fixed seed: 4/3 gives the host's end, 1/3 the other's).
        XCTAssertTrue(twoDealers(hostCells: 4, otherCells: 3), "the host's end wins: the other dealer's board is replaced")
        XCTAssertFalse(twoDealers(hostCells: 1, otherCells: 3), "the other dealer's end wins: the host's board is replaced")
    }

    func testAFinalMapFromANonPlayerIsDropped() async {
        let net = Net(nodes: 4)
        net.start(players: 3)
        net.nodes[2].learns = false
        for from in [0, 1, 3] { net.links[from][2].drop = { _ in true } }
        net.step(seconds: 3.4)
        net.walk(1, cells: Net.cells(4))
        net.step(seconds: 92)
        let truth = net.board(0)
        let stale = net.board(2)
        XCTAssertNotEqual(stale.owners, truth.owners)
        net.nodes[2].learns = true
        net.step(seconds: 0.4)
        net.nodes[2].engine.paintHeard(.map(game: net.gameID, board: truth, seq: 5000, final: true), from: "d", now: net.now)
        XCTAssertEqual(net.board(2).owners, stale.owners, "a watcher's final map")
        net.nodes[2].engine.paintHeard(.map(game: net.gameID, board: truth, seq: 5000, final: true), from: "zz", now: net.now)
        XCTAssertEqual(net.board(2).owners, stale.owners, "a stranger's final map")
        net.nodes[2].engine.paintHeard(.map(game: net.gameID, board: truth, seq: 5000, final: true), from: "b", now: net.now)
        XCTAssertEqual(net.board(2).owners, truth.owners, "a player's does land")
    }

    // MARK: - the guards and limits the review found untested

    /// A game that has run for a while, ended on every node; node 2 heard nothing, so its board is stale. Returns the net.
    private func endedWithStaleThird(deaf: Bool) -> Net {
        let net = Net(nodes: 3)
        net.start(players: 3)
        net.nodes[2].learns = !deaf
        for from in [0, 1] { net.links[from][2].drop = { _ in true } }
        net.step(seconds: 3.4)
        net.walk(1, cells: Net.cells(4))
        net.step(seconds: 92)
        return net
    }

    func testAMapWithAnOwnerByteBeyondThePlayersOrTheWrongIncludedCountIsDropped() async {
        let net = endedWithStaleThird(deaf: true)
        let truth = net.board(0)
        let stale = net.board(2)
        let cell = Net.cells(1, skip: 5)[0]
        func withOwner(_ note: PlazaPaintNote, byte: UInt8) -> PlazaPaintNote {
            var n = note
            var bytes = [UInt8](Data(base64Encoded: note.owners!)!)
            bytes[cell] = byte
            n.owners = Data(bytes).base64EncodedString()
            return n
        }
        func withIncluded(_ note: PlazaPaintNote, _ included: [Int]) -> PlazaPaintNote {
            var n = note
            n.included = included
            return n
        }
        let final = PlazaPaintNote.map(game: net.gameID, board: truth, seq: 7000, final: true)
        let ordinary = PlazaPaintNote.map(game: net.gameID, board: truth, seq: 7001, final: false)
        // Before the end (node 2 has not learned it): none of these may crash or change the board.
        let bad = [withOwner(final, byte: 5), withOwner(ordinary, byte: 5), withIncluded(final, [0, 0]), withIncluded(ordinary, [0, 0])]
        for n in bad { net.nodes[2].engine.paintHeard(n, from: "a", now: net.now) }
        XCTAssertEqual(net.board(2), stale)
        // After the end: the same.
        net.nodes[2].learns = true
        net.step(seconds: 0.4)
        XCTAssertNotNil(net.nodes[2].engine.state?.endedAt)
        for n in bad { net.nodes[2].engine.paintHeard(n, from: "a", now: net.now) }
        XCTAssertEqual(net.board(2), stale)
        // An ordinary map from the dealer while it plays, with such a byte, is dropped too.
        let running = Net(nodes: 3)
        running.start(players: 3)
        running.step(seconds: 3.4)
        let before = running.board(2)
        let live = PlazaPaintNote.map(game: running.gameID, board: PlazaPaintBoard(players: 3), seq: 9000, final: false)
        var raw = [UInt8](Data(base64Encoded: live.owners!)!)
        raw[cell] = 5
        var liveBad = live
        liveBad.owners = Data(raw).base64EncodedString()
        running.nodes[2].engine.paintHeard(liveBad, from: "a", now: running.now)
        running.nodes[2].engine.paintHeard(withIncluded(live, [0, 0]), from: "a", now: running.now)
        XCTAssertEqual(running.board(2), before)
        // The honest final map still lands afterwards: the dropped ones held nothing.
        net.nodes[2].engine.paintHeard(final, from: "a", now: net.now)
        XCTAssertEqual(net.board(2).owners, truth.owners)
    }

    func testStepsFromASeatIMarkedLeftAreDropped() async {
        let net = Net(nodes: 3)
        net.start(players: 3)
        net.step(seconds: 3.4)
        let first = Net.cells(3), later = Net.cells(3, skip: 10)
        net.walk(1, cells: first)
        net.step(seconds: 0.4)
        // Nobody else sees node 1 for longer than the grace; it keeps playing and is seen again afterwards.
        net.blind.insert([0, 1]); net.blind.insert([2, 1])
        net.step(seconds: 3.6)
        XCTAssertTrue(net.nodes[0].engine.paintLeft.contains("b"))
        net.blind.removeAll()
        net.walk(1, cells: later)
        net.step(seconds: 8)
        let seat = net.seat(of: 1)!
        XCTAssertEqual(net.board(0).counts[seat], 3, "only the cells before it was marked left count")
        for c in later { XCTAssertEqual(net.board(0).owners[c], unpainted) }
        sameOwners(net, [0, 1, 2])
        net.step(seconds: 90)
        XCTAssertTrue(net.nodes[0].engine.state!.paint!.left.contains(seat))
        XCTAssertEqual(net.nodes[0].engine.state!.paint!.counts[seat], 3)
    }

    func testAFinalMapWithTheSameCountsButOtherOwnersIsApplied() async {
        let net = Net(nodes: 3)
        net.start(players: 3)
        net.links[0][2].drop = { !($0.op == .map && $0.final == true) }
        net.links[1][2].drop = { _ in true }
        net.step(seconds: 3.4)
        let a = Net.cells(3), b = Net.cells(3, skip: 10)
        net.walk(0, cells: a)
        net.walk(1, cells: b)
        let (s0, s1) = (net.seat(of: 0)!, net.seat(of: 1)!)
        // Node 2 has the right counts and two cells swapped between the seats.
        net.nodes[2].engine.paintHeard(mapNote(net, owners: [a[0]: s1, a[1]: s0, a[2]: s0, b[0]: s0, b[1]: s1, b[2]: s1], seq: 40), from: "a", now: net.now)
        XCTAssertEqual(net.board(2).counts, [3, 3, 0].enumerated().map { $0.offset == s0 || $0.offset == s1 ? 3 : 0 })
        net.step(seconds: 92)
        XCTAssertNotNil(net.nodes[2].engine.state?.endedAt)
        XCTAssertEqual(net.board(2).counts, net.board(0).counts)
        XCTAssertEqual(net.board(2).owners, net.board(0).owners)
    }

    func testAResendWaitsAFullSecondAndAMapAsksForAtMostEight() async {
        let net = Net(nodes: 3)
        net.start(players: 3)
        net.links[1][0].drop = { _ in true }
        for from in [0] { net.links[from][1].drop = { _ in true } }
        net.step(seconds: 3.4)
        net.walk(1, cells: Net.cells(1))
        net.step(seconds: 0.2)
        let sentAt = net.clock
        net.step(seconds: 0.4)
        net.nodes[1].engine.paintHeard(mapNote(net, seq: 100), from: "a", now: net.now)
        net.step(seconds: 0.2)
        XCTAssertTrue(net.sent.filter { $0.from == 1 && $0.note.again == true }.isEmpty, "the batch is not a second old yet")
        net.step(seconds: 0.4)
        XCTAssertGreaterThanOrEqual(net.clock - sentAt, 1)
        net.nodes[1].engine.paintHeard(mapNote(net, seq: 101), from: "a", now: net.now)
        net.step(seconds: 0.2)
        XCTAssertEqual(net.sent.filter { $0.from == 1 && $0.note.again == true }.map(\.note.seq), [1])

        // Twenty batches missing: one map asks for the eight lowest, as again copies.
        let many = Net(nodes: 3)
        many.start(players: 3)
        many.links[1][0].drop = { _ in true }
        many.links[0][1].drop = { _ in true }
        many.step(seconds: 3.4)
        for i in 0..<20 { many.walk(1, cells: [Net.cells(1, skip: i)[0]]); many.step(seconds: 0.2) }
        many.step(seconds: 1)
        many.nodes[1].engine.paintHeard(mapNote(many, seq: 100), from: "a", now: many.now)
        many.step(seconds: 0.2)
        let again = many.sent.filter { $0.from == 1 && $0.note.again == true }.map(\.note.seq)
        XCTAssertEqual(again, Array(1...8))
    }

    func testAStepsNoteAfterTheEndChangesNothing() async {
        let net = Net(nodes: 3)
        net.start(players: 3)
        net.step(seconds: 3.4)
        net.walk(1, cells: Net.cells(2))
        net.step(seconds: 92)
        XCTAssertNotNil(net.nodes[2].engine.state?.endedAt)
        let before = net.board(2)
        let next = before.have[net.seat(of: 1)!] + 1
        net.nodes[2].engine.paintHeard(stepsNote(net, seq: next, [Net.cells(1, skip: 50)[0]]), from: "b", now: net.now)
        XCTAssertEqual(net.board(2), before)
    }

    func testASeatTheDealerStoppedHearingStillEndsEqualEverywhere() async {
        let net = Net(nodes: 3)
        net.start(players: 3)
        let healAt = net.clock + 3 + 40
        net.links[1][0].drop = { [unowned net] n in n.op == .steps && net.clock < healAt }
        net.step(seconds: 3.4)
        // Node 1 walks a new cell every 0.2 s and stays present: far more than the keep window of batches go missing at the dealer.
        for i in 0..<430 { net.walk(1, cells: [Net.cells(1, skip: i)[0]]); net.step(seconds: 0.2) }
        net.step(seconds: 10)
        let s = net.nodes[0].engine.state!
        XCTAssertNotNil(s.endedAt)
        let start = net.nodes[0].engine.paintPlayStart(now: net.now)!.timeIntervalSince1970
        XCTAssertGreaterThanOrEqual(s.endedAt! - start, 92 - 1e-3)
        XCTAssertLessThan(s.endedAt! - start, 92.4)
        sameOwners(net, [0, 1, 2])
        for n in 0..<3 { XCTAssertEqual(net.nodes[n].engine.state?.paint, s.paint, "node \(n)") }
        for n in 0..<3 { XCTAssertEqual(net.board(n).counts, s.paint!.counts, "node \(n)") }
        XCTAssertEqual(net.nodes.map(\.endWrites).reduce(0, +), 1)
        // Not promised: node 1's cells after the outgrown gap are in the counts. Only that every PC ends with the same map and result.
    }
}
