import Foundation
import Observation

/// 광장 왼쪽 아래 대화 기록. 광장이 열려 있을 때 오간 한마디만 담고, 앱이 켜져 있는 동안 메모리에만 둔다(파일에 쓰지 않는다).
@MainActor @Observable
final class PlazaChatLog {
    struct Line: Identifiable, Equatable {
        let id: Int
        let time: Date
        let name: String
        let text: String
        let color: PlazaColor
        var isLoud = false
    }

    static let capacity = 50
    static let visibleCount = 6
    static let width: CGFloat = 360

    private(set) var lines: [Line] = []
    /// 펼치면 담아 둔 줄을 모두 스크롤해서 본다.
    var isExpanded = false
    static let expandedHeight: CGFloat = 240
    private var nextID = 0

    /// While the drawing quiz's board needs the room, the log shows `reducedCount` lines and looks folded, whatever the user chose. Not a preference:
    /// `isExpanded` is untouched and the log looks as it was when this goes back to false.
    var isReduced = false
    static let reducedCount = 3
    /// How many lines the reduced log shows now: `reducedCount` unless a table chooses fewer to keep its middle clear (the chip pass table).
    var reducedLines = PlazaChatLog.reducedCount
    /// What the log shows now: expanded only when the user unfolded it and nothing reduces it.
    var showsExpanded: Bool { isExpanded && !isReduced }

    var visible: [Line] { Array(lines.suffix(isReduced ? reducedLines : Self.visibleCount)) }

    func append(time: Date, name: String, text: String, color: PlazaColor, isLoud: Bool = false) {
        lines.append(Line(id: nextID, time: time, name: name, text: text, color: color, isLoud: isLoud))
        nextID += 1
        if lines.count > Self.capacity { lines.removeFirst(lines.count - Self.capacity) }
    }

    /// 24시간제 `HH:mm`.
    static func timeText(_ date: Date, calendar: Calendar = .current) -> String {
        PlazaClockText.timeText(date, calendar: calendar)
    }
}
