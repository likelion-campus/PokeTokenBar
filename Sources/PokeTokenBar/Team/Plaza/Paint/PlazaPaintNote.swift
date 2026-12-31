import Foundation

/// The paint game's one wire message: a seat's numbered batch of stepped-on cells, or the dealer's full map.
struct PlazaPaintNote: Codable, Equatable, Sendable {
    enum Op: String, Codable, Sendable { case steps, map }
    var game: String        // PlazaGameState.id
    var op: Op
    var seq: Int            // steps: the sender's batch number. map: the map's number
    var cells: [Int]?       // steps
    var again: Bool?        // steps: true on a resend, left out otherwise
    var owners: String?     // map: base64 of cellCount owner bytes
    var included: [Int]?    // map: by seat, the last batch number the map includes
    var final: Bool?        // map: true on the one sent with the end, left out otherwise

    static func steps(game: String, _ batch: PlazaPaintBatch) -> PlazaPaintNote {
        PlazaPaintNote(game: game, op: .steps, seq: batch.seq, cells: batch.cells, again: batch.again ? true : nil)
    }

    static func map(game: String, board: PlazaPaintBoard, seq: Int, final: Bool) -> PlazaPaintNote {
        PlazaPaintNote(game: game, op: .map, seq: seq, owners: Data(board.owners).base64EncodedString(),
                       included: board.have, final: final ? true : nil)
    }

    /// Bounds that need no game: nil drops the note. Every size is checked before anything is allocated from it.
    static func accepted(_ n: PlazaPaintNote) -> PlazaPaintNote? {
        guard !n.game.isEmpty, n.game.utf8.count <= TeamWire.maxFieldBytes, (1...PlazaPaint.maxSeq).contains(n.seq) else { return nil }
        switch n.op {
        case .steps:
            guard n.owners == nil, n.included == nil, n.final == nil,
                  let cells = n.cells, (1...PlazaPaint.maxStepCells).contains(cells.count),
                  cells.allSatisfy({ $0 >= 0 && $0 < PlazaPaint.cellCount && PlazaPaint.paintable[$0] }) else { return nil }
            return n
        case .map:
            guard n.cells == nil, n.again == nil,
                  let included = n.included, (2...PlazaPaint.maxPlayers).contains(included.count),
                  included.allSatisfy({ (0...PlazaPaint.maxSeq).contains($0) }),
                  let text = n.owners, text.utf8.count == (PlazaPaint.cellCount + 2) / 3 * 4,
                  let bytes = Data(base64Encoded: text), bytes.count == PlazaPaint.cellCount else { return nil }
            for (cell, o) in bytes.enumerated() where o != PlazaPaintBoard.unpainted {
                guard Int(o) < PlazaPaint.maxPlayers, PlazaPaint.paintable[cell] else { return nil }
            }
            return n
        }
    }

    /// Steps: the batch this note carries.
    var batch: PlazaPaintBatch? {
        guard op == .steps, let cells else { return nil }
        return PlazaPaintBatch(seq: seq, cells: cells, again: again ?? false)
    }

    /// Map: the owners, decoded.
    var ownerBytes: [UInt8]? {
        guard op == .map, let owners, let data = Data(base64Encoded: owners) else { return nil }
        return [UInt8](data)
    }
}
