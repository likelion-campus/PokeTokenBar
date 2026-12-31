import XCTest
@testable import PokeTokenBar

final class PlazaPaintNoteTests: XCTestCase {
    private var open: Int { PlazaPaint.paintable.firstIndex(of: true)! }
    private var blocked: Int { PlazaPaint.paintable.firstIndex(of: false)! }

    private func steps(_ edit: (inout PlazaPaintNote) -> Void = { _ in }) -> PlazaPaintNote {
        var n = PlazaPaintNote.steps(game: "g", PlazaPaintBatch(seq: 1, cells: [open]))
        edit(&n)
        return n
    }

    private func map(_ edit: (inout PlazaPaintNote) -> Void = { _ in }) -> PlazaPaintNote {
        var board = PlazaPaintBoard(players: 4)
        board.stamp(seat: 1, cell: open)
        var n = PlazaPaintNote.map(game: "g", board: board, seq: 1, final: false)
        edit(&n)
        return n
    }

    private func owners(_ edit: (inout [UInt8]) -> Void) -> String {
        var bytes = [UInt8](repeating: PlazaPaintBoard.unpainted, count: PlazaPaint.cellCount)
        edit(&bytes)
        return Data(bytes).base64EncodedString()
    }

    func testAStepsNoteRoundTrips() throws {
        let note = PlazaPaintNote.steps(game: "g1", PlazaPaintBatch(seq: 7, cells: [open, open], again: true))
        var decoder = TeamWire.FrameDecoder()
        XCTAssertEqual(try decoder.append(try TeamWire.encode(.paint(note))), [.paint(note)])
        XCTAssertEqual(note.batch, PlazaPaintBatch(seq: 7, cells: [open, open], again: true))
        XCTAssertNil(note.ownerBytes)
        let plain = PlazaPaintNote.steps(game: "g1", PlazaPaintBatch(seq: 8, cells: [open]))
        XCTAssertNil(plain.again, "a first send leaves `again` out")
        XCTAssertEqual(plain.batch?.again, false)
    }

    func testAMapNoteCarriesTheBoard() throws {
        var board = PlazaPaintBoard(players: 4)
        board.stamp(seat: 2, cell: open)
        board.keepOwn(seat: 2, PlazaPaintBatch(seq: 3, cells: [open]))
        let note = PlazaPaintNote.map(game: "g", board: board, seq: 5, final: true)
        XCTAssertEqual(note.ownerBytes, board.owners)
        XCTAssertEqual(note.included, board.have)
        XCTAssertEqual(note.final, true)
        XCTAssertEqual(note.owners?.utf8.count, 2_048)
        XCTAssertNil(note.batch)
        XCTAssertNil(PlazaPaintNote.map(game: "g", board: board, seq: 5, final: false).final)
        var decoder = TeamWire.FrameDecoder()
        XCTAssertEqual(try decoder.append(try TeamWire.encode(.paint(note))), [.paint(note)])
        XCTAssertEqual(PlazaPaintNote.accepted(note), note)
    }

    func testGoodNotesAreAccepted() {
        XCTAssertNotNil(PlazaPaintNote.accepted(steps()))
        XCTAssertNotNil(PlazaPaintNote.accepted(map()))
        XCTAssertNotNil(PlazaPaintNote.accepted(steps { $0.cells = Array(repeating: open, count: 64); $0.seq = PlazaPaint.maxSeq }))
        XCTAssertNotNil(PlazaPaintNote.accepted(map { $0.included = Array(repeating: PlazaPaint.maxSeq, count: 20) }))
    }

    func testBoundsDropBadNotes() {
        let bad: [(String, PlazaPaintNote)] = [
            ("empty game", steps { $0.game = "" }),
            ("65-byte game", steps { $0.game = String(repeating: "x", count: TeamWire.maxFieldBytes + 1) }),
            ("seq 0", steps { $0.seq = 0 }),
            ("seq over", steps { $0.seq = PlazaPaint.maxSeq + 1 }),
            ("map seq 0", map { $0.seq = 0 }),
            ("no cells", steps { $0.cells = [] }),
            ("nil cells", steps { $0.cells = nil }),
            ("65 cells", steps { $0.cells = Array(repeating: open, count: 65) }),
            ("cell 1536", steps { $0.cells = [PlazaPaint.cellCount] }),
            ("negative cell", steps { $0.cells = [-1] }),
            ("cell takes no paint", steps { $0.cells = [blocked] }),
            ("steps with owners", steps { $0.owners = owners { _ in } }),
            ("steps with included", steps { $0.included = [0, 0] }),
            ("steps with final", steps { $0.final = true }),
            ("map 2047 characters", map { $0.owners = String($0.owners!.dropLast()) }),
            ("map 2049 characters", map { $0.owners = $0.owners! + "A" }),
            ("map one byte short, still 2048 characters", map { $0.owners = Data([UInt8](repeating: PlazaPaintBoard.unpainted, count: PlazaPaint.cellCount - 1)).base64EncodedString() }),
            ("map one byte long, 2052 characters", map { $0.owners = Data([UInt8](repeating: PlazaPaintBoard.unpainted, count: PlazaPaint.cellCount + 1)).base64EncodedString() }),
            ("map not base64", map { $0.owners = String(repeating: "!", count: 2_048) }),
            ("map no owners", map { $0.owners = nil }),
            ("seat byte 20", map { $0.owners = owners { $0[open] = 20 } }),
            ("seat on a blocked cell", map { $0.owners = owners { $0[blocked] = 0 } }),
            ("included 1 entry", map { $0.included = [0] }),
            ("included 21 entries", map { $0.included = Array(repeating: 0, count: 21) }),
            ("included negative", map { $0.included = [0, -1] }),
            ("included over", map { $0.included = [0, PlazaPaint.maxSeq + 1] }),
            ("map no included", map { $0.included = nil }),
            ("map with cells", map { $0.cells = [open] }),
            ("map with again", map { $0.again = true }),
        ]
        for (name, note) in bad { XCTAssertNil(PlazaPaintNote.accepted(note), name) }
    }
}
