import XCTest
@testable import PokeTokenBar

final class PlazaRaceBoardTests: XCTestCase {
    private func f(_ ms: Int) -> PlazaRaceMark? { PlazaRaceMark(ms: ms, row: 7) }
    private func r(_ row: Int) -> PlazaRaceMark? { PlazaRaceMark(ms: nil, row: row) }
    private let names = ["p0": "지아", "p1": "민수", "p2": "하늘"]
    private func name(_ id: String) -> String { names[id] ?? id }

    private func state(players: Int, marks: [[PlazaRaceMark?]], left: [Int] = [], ended: Bool = false) -> PlazaGameState {
        var s = PlazaGameState(id: "a@1", kind: "race2", host: "p0", opensAt: 1_800_000_000)
        s.players = (0..<players).map { "p\($0)" }
        s.race = PlazaRaceState(marks: marks, left: left, step: marks.count)
        if ended { s = PlazaRace.ended(s, playing: Set(s.players.indices).subtracting(left), at: 1_800_000_100) }
        return s
    }

    func testTheFinalBoardListsTimesThenNoRecordThenLeavers() {
        var s = PlazaGameState(id: "a@1", kind: "race2", host: "p0", opensAt: 1_800_000_000)
        s.players = ["p0", "p1", "p2", "p3"]
        s.race = PlazaRaceState(marks: [[f(61_000), f(72_300), r(40), nil]], left: [3], step: 1)
        s.endedAt = 1_800_000_100
        s.winner = "p0"
        let names = ["p0": "가", "p1": "나", "p2": "다", "p3": "라"]
        let board = PlazaRaceBoard.final(s, me: "p1", name: { names[$0]! })
        XCTAssertEqual(board?.lines, ["가님이 이겼어요!", "1등 가 1:01.0", "2등 나 1:12.3", "3등 다 기록 없음", "라 나감"])
        XCTAssertEqual(board?.head, "최종 결과")
        XCTAssertEqual(board?.foot, "스페이스나 Esc로 닫기")
        XCTAssertEqual(board?.isFinal, true)
    }

    func testTheFinalBoardNamesTheWinnerOrTheTieAndLeavers() {
        let a = f(1000), b = f(2000)
        let won = state(players: 2, marks: [[a, b]], ended: true)
        let mine = PlazaRaceBoard.final(won, me: "p0", name: name)
        XCTAssertEqual(mine?.lines, ["내가 이겼어요!", "1등 지아 0:01.0", "2등 민수 0:02.0"])
        XCTAssertEqual(PlazaRaceBoard.final(won, me: "p1", name: name)?.lines.first, "지아님이 이겼어요!")
        let tie = state(players: 2, marks: [[r(30), r(30)]], ended: true)
        XCTAssertEqual(PlazaRaceBoard.final(tie, me: "p0", name: name)?.lines, ["공동 1등 지아 · 민수", "1등 지아 기록 없음", "1등 민수 기록 없음"])
        let left = state(players: 3, marks: [[a, b, nil]], left: [2], ended: true)
        XCTAssertEqual(PlazaRaceBoard.final(left, me: "p0", name: name)?.lines.last, "하늘 나감")
        // Everyone else left before the round ended: no marks were written, and the board still says who won and who left.
        let early = state(players: 3, marks: [], left: [1, 2], ended: true)
        XCTAssertEqual(PlazaRaceBoard.final(early, me: "p0", name: name)?.lines, ["내가 이겼어요!", "1등 지아 기록 없음", "민수 나감", "하늘 나감"])
        XCTAssertNil(PlazaRaceBoard.final(PlazaGameState(id: "a@1", kind: "race2", host: "p0", opensAt: 0), me: "p0", name: name), "no race, no board")
    }
}
