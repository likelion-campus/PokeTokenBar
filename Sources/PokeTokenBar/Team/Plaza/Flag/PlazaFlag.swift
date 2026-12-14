import Foundation

/// The two flags, as the screen shows them: blue on the left (←), white on the right (→).
enum PlazaFlagSide: Int, CaseIterable, Sendable {
    case blue, white
    var other: PlazaFlagSide { self == .blue ? .white : .blue }
}

/// Every number of the flag game (spec §3). Times are game milliseconds; 0 is the end of the 3-2-1.
enum PlazaFlag {
    static let maxPlayers = 8
    static let countdown = 3000                                          // the 3-2-1, ms before game ms 0
    static let firstCallAt = 800                                         // call 0's start
    static let firstLimit = 1500, limitPercent = 93, minLimit = 450      // ms, % of the previous call's, ms
    static let firstRest = 800, restPercent = 95, minRest = 350
    static let plainCalls = 3, firstTrickPercent = 30, trickPercentStep = 2, maxTrickPercent = 50
    static let trickShow = 350                                           // the trick's first motion
    static let countdownStart = 40_000, countdownEnd = 70_000
    static let endShow = 5000, verdictShow = 800
}
