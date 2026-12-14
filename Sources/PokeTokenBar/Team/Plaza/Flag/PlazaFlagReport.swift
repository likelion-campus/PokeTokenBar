import Foundation

/// My own judgement of my flag game, on my presence (spec §4). A teammate takes it as the reporter's own verdict.
struct PlazaFlagReport: Codable, Hashable, Sendable {
    var game: String
    var passed: Int                   // rounds passed in a row from round 0
    var out: Bool?                    // nil while in
    var presses: Int                  // counted presses so far
    var side: PlazaFlagSide?          // the last counted press

    var standing: PlazaFlagStanding { PlazaFlagStanding(passed: passed, out: out == true) }

    /// Peer input: nil unless every field is in range. game 1...maxFieldBytes bytes; passed 0...maxRounds; out only with passed < maxRounds;
    /// presses 0...maxPresses; side only with presses > 0.
    static func accepted(_ r: PlazaFlagReport?) -> PlazaFlagReport? {
        guard let r, (1...TeamWire.maxFieldBytes).contains(r.game.utf8.count),
              (0...PlazaFlag.maxRounds).contains(r.passed), r.out == nil || r.passed < PlazaFlag.maxRounds,
              (0...PlazaFlag.maxPresses).contains(r.presses), r.side == nil || r.presses > 0 else { return nil }
        return r
    }
}

/// A teammate's seat as my screen knows it. Times are my game ms: a flag or a fall shows from the moment I first heard of it, never from
/// the reporter's clock.
struct PlazaFlagRemoteSeat: Equatable, Sendable {
    private(set) var report: PlazaFlagReport?
    private var seenPresses = 0
    private var pressSeen: Int?
    private var outSeen: Int?

    /// Stamps a larger `presses` and a first `out` at `ms`. The same report again changes no stamp.
    mutating func take(_ r: PlazaFlagReport?, at ms: Int) {
        report = r
        guard let r else { return }
        if r.presses > seenPresses {
            seenPresses = r.presses
            pressSeen = ms
        }
        if r.out == true, outSeen == nil { outSeen = ms }
    }

    /// The last press's flag for `pressFlash` ms from its stamp; nil once out.
    func raised(at ms: Int) -> PlazaFlagSide? {
        guard outSeen == nil, report?.out != true, let side = report?.side, let seen = pressSeen,
              ms >= seen, ms < seen + PlazaFlag.pressFlash else { return nil }
        return side
    }

    func showing(at ms: Int) -> PlazaFlagRun.Verdict? {
        guard let seen = outSeen, ms >= seen, ms < seen + PlazaFlag.verdictShow else { return nil }
        return .wrong
    }

    var standing: PlazaFlagStanding? { report?.standing }
}
