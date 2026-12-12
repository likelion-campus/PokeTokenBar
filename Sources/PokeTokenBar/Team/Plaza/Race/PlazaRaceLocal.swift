import Foundation

/// Where an obstacle race is, as this Mac sees it. A round's countdown and result board are counted from when this Mac saw them.
enum PlazaRacePhase: Equatable, Sendable {
    case countdown(round: Int, left: TimeInterval)
    case running(round: Int)
    /// `round` was just scored; the next countdown follows.
    case result(round: Int, left: TimeInterval)
    case over
}

/// What one machine remembers about an obstacle race and never sends: when it first saw the lock, each count of scored rounds, the first finish
/// of the round in play and the end (all on its own clock), and my own run. A pure value: no stamp from another machine is in it.
struct PlazaRaceLocal: Equatable, Sendable {
    var game: String
    /// My first sight of the lock and of each count of scored rounds (the lock for none), and of a finish in the round in play.
    var lockSeen: Double?, scored: Int?, roundSeen: Double?
    var finishSeen: Double?
    var endSeen: Double?, hostAbsentSince: Double?, lackSince: Double?
    /// Who was playing at the last tick, who dealt, and my own run; my presence carries it.
    var playing: Set<String> = []
    var dealer: String?
    var run: PlazaRaceRun?

    init(game: String) { self.game = game }

    /// Stamps the first sight of the lock, of a new count of scored rounds (which clears the round's finish and a run of an earlier round) and of the end.
    mutating func observe(scored count: Int, ended: Bool, at t: Double) {
        if lockSeen == nil { lockSeen = t }
        if count != scored {
            scored = count
            roundSeen = t
            finishSeen = nil
            if let run, run.round != count + 1 { self.run = nil }
        }
        if ended, endSeen == nil { endSeen = t }
    }

    /// When the round in play (or, during a result, the next) starts on this machine's clock.
    var runStart: Double? {
        roundSeen.map { $0 + (scored == 0 ? PlazaGame.countdownSeconds : PlazaRace.resultSeconds + Double(PlazaRace.countdown) / 1000) }
    }
}
