import XCTest
@testable import PokeTokenBar

/// A little in-memory network of plaza engines for the paint game's tests (reused by the bot run on the real map).
/// Deterministic: one shared fake clock that moves in whole 0.2 s steps (computed, never accumulated), no sockets, a fixed seed.
///
/// One step of 0.2 s does, in this order: (1) every node in the plaza learns the states of the nodes it sees and ticks with the
/// presence the plaza would give it; (2) the notes that are due are delivered through `paintHeard`; (3) every node's `paintOutbox` is
/// taken and each note is queued for every other node in the plaza after that link's delay, unless the link drops it. A note sent in
/// step k with no delay is therefore heard in step k + 1.
@MainActor
final class PlazaPaintNet {
    struct Link {
        var delay: TimeInterval = 0
        var drop: (PlazaPaintNote) -> Bool = { _ in false }
    }

    struct Note {
        var from: Int
        var to: Int
        var at: Double          // sent (log of `sent`) or heard (log of `heard`), on the shared clock
        var note: PlazaPaintNote
    }

    final class Node {
        let id: String
        var engine: PlazaGameEngine
        /// The plaza window is open: the node is ticked, learns, and is seen. Closed: none of that, but its Mac is still connected.
        var inPlaza = true
        /// This Mac reaches teammates. False: it sees nobody, nobody sees it, no note passes either way.
        var connected = true
        /// False: its engine is not fed the others' states (a Mac whose state copies are late).
        var learns = true
        /// The ended states this node wrote itself.
        var endWrites = 0
        var joined: String? { engine.joined }
        init(id: String, engine: PlazaGameEngine) { self.id = id; self.engine = engine }
    }

    static let origin = 1_800_000_000.0

    let nodes: [Node]
    private(set) var ticks = 0
    /// `links[from][to]`
    var links: [[Link]]
    /// `[observer, observed]`: the observer's presence list lacks the other (its states and notes still pass).
    var blind: Set<[Int]> = []
    /// False: no node learns anyone's state in a step (two Macs ending before they hear each other).
    var learning = true
    private(set) var sent: [Note] = []
    private(set) var heard: [Note] = []
    private var pending: [(due: Double, note: Note)] = []

    init(nodes count: Int, seed: UInt64 = 5) {
        nodes = (0..<count).map { i in
            var e = PlazaGameEngine(me: String(UnicodeScalar(UInt8(97 + i))))
            e.makeSeed = { seed }
            e.paintUnlocked = true
            return Node(id: e.me, engine: e)
        }
        links = Array(repeating: Array(repeating: Link(), count: count), count: count)
    }

    var clock: Double { Self.origin + Double(ticks) / 5 }
    var now: Date { Date(timeIntervalSince1970: clock) }
    var gameID: String { nodes.compactMap { $0.engine.state?.id }.first ?? "" }

    /// The seat of a node in the game on the first node that holds one.
    func seat(of node: Int) -> Int? {
        nodes.compactMap { $0.engine.state?.players }.first?.firstIndex(of: nodes[node].id)
    }

    func board(_ node: Int) -> PlazaPaintBoard { nodes[node].engine.paintBoard ?? PlazaPaintBoard(players: 0) }

    /// The `count` paintable cells after the first `skip` of them, so two walkers can use different ones.
    static func cells(_ count: Int, skip: Int = 0) -> [Int] {
        Array((0..<PlazaPaint.cellCount).filter { PlazaPaint.paintable[$0] }.dropFirst(skip).prefix(count))
    }

    static func tiles(_ cells: [Int]) -> [TilePoint] { cells.map(PlazaPaint.tile(ofCell:)) }

    /// Node `node` enters these tiles now.
    func walk(_ node: Int, _ tiles: [TilePoint]) {
        nodes[node].engine.paintStepped(tiles, now: now)
    }

    func walk(_ node: Int, cells: [Int]) { walk(node, Self.tiles(cells)) }

    /// The first node hosts, the first `players` nodes join and the rest decline; runs until every node in the plaza holds the lock.
    /// The play clock starts three seconds later.
    func start(players: Int) {
        XCTAssertTrue(nodes[0].engine.open(.paint, now: now))
        var answered = false
        for _ in 0..<400 {
            step(seconds: 0.2)
            if !answered {
                answered = true
                for i in 1..<nodes.count where nodes[i].inPlaza { nodes[i].engine.answer(join: i < players, now: now) }
                nodes[0].engine.requestStart()
            }
            if nodes.filter(\.inPlaza).allSatisfy({ $0.engine.state?.startsAt != nil }) { return }
        }
        XCTFail("the game never locked")
    }

    /// The node closes its plaza window.
    func close(_ node: Int) {
        let others = Set(nodes.indices.filter { $0 != node && nodes[$0].inPlaza }.map { nodes[$0].id })
        nodes[node].engine.leave(now: now, present: others)
        nodes[node].inPlaza = false
    }

    /// The node opens it again.
    func reopen(_ node: Int) {
        nodes[node].engine.returned(now: now)
        nodes[node].inPlaza = true
    }

    func step(seconds: TimeInterval) {
        for _ in 0..<Int((seconds * 5).rounded()) { substep() }
    }

    private func visible(from i: Int) -> [Int] {
        guard nodes[i].connected else { return [] }
        return nodes.indices.filter { $0 != i && nodes[$0].inPlaza && nodes[$0].connected && !blind.contains([i, $0]) }
    }

    private func substep() {
        ticks += 1
        for i in nodes.indices where nodes[i].inPlaza {
            let n = nodes[i]
            let seen = visible(from: i)
            if learning, n.learns {
                for j in seen { n.engine.learn(nodes[j].engine.state, from: nodes[j].id, now: now) }
                for j in seen { if let g = nodes[j].joined { n.engine.heardPlaying(g) } }
            }
            let gameID = n.engine.state?.id
            let endedBefore = n.engine.state?.endedAt != nil
            let reachable = n.connected ? Set(nodes.indices.filter { $0 != i && nodes[$0].connected }.map { nodes[$0].id }) : []
            n.engine.tick(now: now, present: Set(seen.map { nodes[$0].id }),
                          joins: Set(seen.filter { gameID != nil && nodes[$0].joined == gameID }.map { nodes[$0].id }),
                          connected: n.connected, heard: reachable)
            if !endedBefore, n.engine.state?.endedAt != nil { n.endWrites += 1 }
        }
        let due = pending.filter { $0.due <= clock + 1e-6 }
        pending.removeAll { $0.due <= clock + 1e-6 }
        for item in due {
            let target = nodes[item.note.to]
            guard target.inPlaza, target.connected, nodes[item.note.from].connected else { continue }
            heard.append(Note(from: item.note.from, to: item.note.to, at: clock, note: item.note.note))
            target.engine.paintHeard(item.note.note, from: nodes[item.note.from].id, now: now)
        }
        for i in nodes.indices where nodes[i].inPlaza {
            for note in nodes[i].engine.paintOutbox(now: now) {
                sent.append(Note(from: i, to: -1, at: clock, note: note))
                for j in nodes.indices where j != i && nodes[j].inPlaza && nodes[j].connected && nodes[i].connected {
                    let link = links[i][j]
                    if link.drop(note) { continue }
                    pending.append((clock + link.delay, Note(from: i, to: j, at: clock, note: note)))
                }
            }
        }
    }
}
