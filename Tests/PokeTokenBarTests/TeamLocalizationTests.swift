import XCTest
@testable import PokeTokenBar

final class TeamLocalizationTests: XCTestCase {
    func testTeamSourcesHaveNoHangulLiterals() throws {
        let team = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/PokeTokenBar/Team")
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: team, includingPropertiesForKeys: nil))
        var offenders: [String] = []
        var scanned = 0
        for case let url as URL in enumerator
        where url.pathExtension == "swift" && url.lastPathComponent != "TeamLocalization.swift" {
            scanned += 1
            let lines = try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n")
            for (index, line) in lines.enumerated() where LocalizedUILiteralTests.hasHangulStringLiteral(line) {
                offenders.append("\(url.lastPathComponent):\(index + 1)")
            }
        }
        XCTAssertGreaterThan(scanned, 0)
        XCTAssertTrue(offenders.isEmpty, "Move Hangul literals into TeamLocalization.swift: \(offenders.joined(separator: ", "))")
    }

    func testRaceItemStrings() {
        let l = L(.ko)
        XCTAssertEqual(PlazaRaceItem.allCases.map { l.plazaRaceItemName($0) }, ["큰 통나무", "시한폭탄", "끌어당기기", "느림보", "깜깜이"])
        XCTAssertEqual(l.plazaRaceNobodyLeft, "남은 사람이 없어요")
        XCTAssertEqual(l.plazaRaceTeamHint, "스페이스 점프 · 상자를 밟으면 아이템")
        XCTAssertEqual(l.plazaRaceItemHint("시한폭탄"), "스페이스 점프 · Z 시한폭탄")
        XCTAssertEqual(l.plazaRaceBannerTail("끌어당기기"), "→ 끌어당기기!")
        XCTAssertEqual(l.plazaGameRules(.race), ["장애물을 피해 위로 달려요 · 코스는 매번 달라요", "스페이스로 통나무를 뛰어넘고, 상자의 아이템은 Z로 써요", "한 판 2분 · 먼저 도착하면 이겨요"])
        XCTAssertEqual(l.plazaRaceStatus, "장애물 달리기 진행 중")
        XCTAssertEqual(l.plazaRaceClock(time: "0:23"), "0:23")
        XCTAssertEqual(l.plazaRaceLeft(seconds: 15), "15초 남음")
        XCTAssertEqual(l.plazaRaceFinalLine(rank: 1, name: "민수", time: "1:01.0"), "1등 민수 1:01.0")
        XCTAssertEqual(l.plazaRaceFinalLine(rank: 3, name: "민수", time: nil), "3등 민수 기록 없음")
    }

    func testTheFlagGamesRulesAreTheSpecsThreeLines() {
        let l = L(.ko)
        XCTAssertEqual(l.plazaGameRules(.flags), ["마임맨이 든 깃발 순서를 기억해요", "← 청기 · → 백기 · 순서대로 똑같이 눌러요", "틀리거나 늦으면 탈락 · 마지막 한 명이 이겨요"])
        XCTAssertEqual(l.plazaGameName(.flags), l.plazaFlagGameName)
        XCTAssertEqual(l.plazaFlagWatching, "청기백기 진행 중")
    }

    func testThePaintGamesRulesAreTheSpecsThreeLines() {
        let l = L(.ko)
        XCTAssertEqual(l.plazaGameRules(.paint), ["걸어 다닌 칸이 내 색으로 칠해져요 · 남의 칸도 밟으면 내 것", "짝수면 두 팀, 홀수면 개인전 · 90초", "가장 많이 칠한 쪽이 이겨요 · 2~20명"])
        XCTAssertEqual(l.plazaGameName(.paint), "색칠 땅따먹기")
        XCTAssertEqual(l.plazaPaintPlaying, "색칠 땅따먹기 진행 중")
    }

    func testPlazaStrings() {
        let l = L(.ko)
        XCTAssertEqual(l.plazaOpen, "광장 열기"); XCTAssertEqual(l.plazaWindowTitle, "팀 광장")
    }
}

final class PlazaPhotoTextTests: XCTestCase {
    func testPhotoModeStrings() {
        XCTAssertEqual(L(.ko).plazaPhotoGuide, "📷 사진 모드 · 방향키 이동 · Shift 빠르게 · −/+ 확대 · Space 찍기 · G 단체 사진 · Esc 나가기")
        XCTAssertEqual(L(.ko).plazaPhotoCopied, "사진을 클립보드에 담았어요 · ⌘V로 붙여 넣기")
    }

    func testGroupPhotoCountdownStrings() {
        let l = L(.ko)
        XCTAssertEqual(l.plazaGroupPhotoCountdown(starter: nil, seconds: 3, joined: true, frontmost: true), "단체 사진 3 · 모두 모여요!")
        XCTAssertEqual(l.plazaGroupPhotoCountdown(starter: nil, seconds: 3, joined: false, frontmost: true), "단체 사진 3 · P를 누르면 함께 찍어요")
        XCTAssertEqual(l.plazaGroupPhotoCountdown(starter: "민수", seconds: 3, joined: true, frontmost: true), "민수님의 단체 사진 3 · 함께 찍는 중")
        XCTAssertEqual(l.plazaGroupPhotoCountdown(starter: "민수", seconds: 3, joined: false, frontmost: true), "민수님의 단체 사진 3 · P를 누르면 함께 찍어요")
        XCTAssertEqual(l.plazaGroupPhotoCountdown(starter: nil, seconds: 3, joined: true, frontmost: false), "단체 사진 3 · 광장 창을 앞에 두면 함께 찍혀요")
        XCTAssertEqual(l.plazaGroupPhotoCountdown(starter: "민수", seconds: 3, joined: true, frontmost: false), "민수님의 단체 사진 3 · 광장 창을 앞에 두면 함께 찍혀요")
        XCTAssertEqual(l.plazaGroupPhotoCountdown(starter: "민수", seconds: 3, joined: false, frontmost: false), "민수님의 단체 사진 3 · P를 누르면 함께 찍어요")
    }
}
