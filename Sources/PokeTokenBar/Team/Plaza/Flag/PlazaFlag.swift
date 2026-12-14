import Foundation

/// The two flags, as the screen shows them: blue on the left (←), white on the right (→).
enum PlazaFlagSide: String, CaseIterable, Codable, Sendable {
    case blue, white
    var other: PlazaFlagSide { self == .blue ? .white : .blue }
}

/// Every number of the flag game (spec §3). Times are game milliseconds; 0 is the end of the 3-2-1.
enum PlazaFlag {
    static let maxPlayers = 8
    static let countdown = 3000                                          // the 3-2-1, ms before game ms 0
    static let endShow = 5000, verdictShow = 800
    // The follow-the-sequence rounds (spec §3)
    static let maxRounds = 20                                            // passing the last crowns everyone left (spec §3.4)
    static let firstFlags = 3                                            // round index i shows firstFlags + i flags
    static let firstShowAt = 1000                                        // round 0's first flag rises, ms after "1"
    static let firstStep = 600, stepPercent = 95, minStep = 300          // ms per shown flag; × 95 % a round; floor
    static let raisedPercent = 75                                        // of a step the flag is up (0.45 of 0.6 s)
    static let inputPerFlag = 1000, inputExtra = 1000                    // the input window: flags × 1 s + 1 s
    static let rest = 1000
    static let pressFlash = 300                                          // a player's flag stays up after a press
}

extension PlazaFlag {
    static let maxPresses = 250                                          // Σ (3 + i) for i in 0..<maxRounds
}
