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

    func testTheRoundBoardListsRankTimePointsAndTotals() {
        let s = state(players: 3, marks: [[f(31200), r(40), f(35000)]])
        let board = PlazaRaceBoard.round(s, round: 1, me: "p0", name: name)
        XCTAssertEqual(board?.head, "1라운드 결과")
        XCTAssertEqual(board?.lines, ["1등 지아 0:31.2 · +3 · 합 3", "2등 하늘 0:35.0 · +2 · 합 2", "3등 민수 도착 못 함 · +1 · 합 1"])
        XCTAssertNil(board?.foot)
        XCTAssertNil(PlazaRaceBoard.round(s, round: 2, me: "p0", name: name), "a round not scored has no board")
        let second = state(players: 3, marks: [[f(31200), r(40), f(35000)], [f(1000), f(2000), nil]])
        let b2 = PlazaRaceBoard.round(second, round: 2, me: "p0", name: name)
        XCTAssertEqual(b2?.lines, ["1등 지아 0:01.0 · +2 · 합 5", "2등 민수 0:02.0 · +1 · 합 2", "하늘 기록 없음 · 합 2"], "a seat marked earlier but not now gets the neutral line")
    }

    func testASeatWithAnEarlierMarkButNoneThisRoundGetsANeutralLine() {
        let s = state(players: 3, marks: [[f(1000), f(2000), f(3000)], [f(1000), nil, f(2000)]])
        XCTAssertEqual(PlazaRaceBoard.round(s, round: 2, me: "p0", name: name)?.lines,
                       ["1등 지아 0:01.0 · +2 · 합 5", "2등 하늘 0:02.0 · +1 · 합 2", "민수 기록 없음 · 합 2"])
        let never = state(players: 3, marks: [[f(1000), nil, f(3000)], [f(1000), nil, f(2000)]])
        XCTAssertEqual(PlazaRaceBoard.round(never, round: 2, me: "p0", name: name)?.lines.count, 2, "a seat never marked is not listed")
        let left = state(players: 3, marks: [[f(1000), f(2000), f(3000)], [f(1000), nil, f(2000)]], left: [1])
        XCTAssertEqual(PlazaRaceBoard.round(left, round: 2, me: "p0", name: name)?.lines.last, "민수 나감")
        XCTAssertFalse(PlazaRaceBoard.round(left, round: 2, me: "p0", name: name)?.lines.contains { $0.contains("기록 없음") } ?? true)
    }

    func testOnlyTheFinalBoardIsFinal() {
        let s = state(players: 2, marks: [[f(1000), f(2000)], [f(2000), f(1000)], [f(1000), f(2000)]], ended: true)
        XCTAssertEqual(PlazaRaceBoard.round(s, round: 2, me: "p0", name: name)?.isFinal, false)
        XCTAssertEqual(PlazaRaceBoard.final(s, me: "p0", name: name)?.isFinal, true)
        XCTAssertEqual(PlazaRaceBoard.final(state(players: 3, marks: [], left: [1, 2], ended: true), me: "p0", name: name)?.isFinal, true)
    }

    func testTheBoardBeforeTheLastRoundSaysItCountsDouble() {
        let s = state(players: 2, marks: [[f(1000), f(2000)], [f(2000), f(1000)]])
        XCTAssertEqual(PlazaRaceBoard.round(s, round: 2, me: "p0", name: name)?.foot, "다음은 점수 두 배")
        XCTAssertNil(PlazaRaceBoard.round(s, round: 1, me: "p0", name: name)?.foot)
        let third = state(players: 2, marks: [[f(1000), f(2000)], [f(2000), f(1000)], [f(1000), f(2000)]])
        let b3 = PlazaRaceBoard.round(third, round: 3, me: "p0", name: name)
        XCTAssertNil(b3?.foot)
        XCTAssertEqual(b3?.lines.first, "1등 지아 0:01.0 · +4 · 합 7", "the last round's points count double")
    }

    func testTheFinalBoardNamesTheWinnerOrTheTieAndLeavers() {
        let a = f(1000), b = f(2000)
        let won = state(players: 2, marks: [[a, b], [b, a], [a, b]], ended: true)
        let mine = PlazaRaceBoard.final(won, me: "p0", name: name)
        XCTAssertEqual(mine?.head, "최종 결과")
        XCTAssertEqual(mine?.lines, ["내가 이겼어요!", "1등 지아 7점", "2등 민수 5점"])
        XCTAssertEqual(mine?.foot, "스페이스나 Esc로 닫기")
        XCTAssertEqual(PlazaRaceBoard.final(won, me: "p1", name: name)?.lines.first, "지아님이 이겼어요!")
        let tie = state(players: 2, marks: [[a, b], [b, a], [r(30), r(30)]], ended: true)
        XCTAssertEqual(PlazaRaceBoard.final(tie, me: "p0", name: name)?.lines, ["공동 1등 지아 · 민수", "1등 지아 7점", "1등 민수 7점"])
        let left = state(players: 3, marks: [[a, b, f(3000)], [a, b, f(3000)], [a, b, f(3000)]], left: [2], ended: true)
        XCTAssertEqual(PlazaRaceBoard.final(left, me: "p0", name: name)?.lines.last, "하늘 나감")
        // Everyone else left in round 1: no round was scored, and the board still says who won and who left.
        let early = state(players: 3, marks: [], left: [1, 2], ended: true)
        XCTAssertEqual(PlazaRaceBoard.final(early, me: "p0", name: name)?.lines, ["내가 이겼어요!", "1등 지아 0점", "민수 나감", "하늘 나감"])
    }
}
