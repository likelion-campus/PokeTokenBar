import Foundation

/// The big logs on my screen (rework spec §5.2): the values the runner is judged by and the fixed pool of sprites that shows them.
/// My own logs are drawn but never judged; `unspent` is what the others rolled and has not yet hit me (a log hits a runner once).
/// Nothing here makes a node after `init`.
@MainActor final class PlazaRaceDrops {
    static let most = 16   // a 17th replaces the oldest, value and sprites
    /// A big log is this many log pictures side by side, three columns each, the last one pulled back inside the lane.
    static let piecesPerLog = 5

    private(set) var logSprites: [PlazaSprite]
    private var rolls: [(roll: PlazaRaceHazards.Roll, mine: Bool, spent: Bool)] = []

    init(world: PlazaNode, log: PlazaTexture) {
        logSprites = (0..<Self.most * Self.piecesPerLog).map { _ in
            let sprite = PlazaSprite()
            sprite.texture = log
            sprite.anchorPoint = CGPoint(x: 0.5, y: 0)
            sprite.isHidden = true
            world.addChild(sprite)
            return sprite
        }
    }

    func add(_ r: PlazaRaceHazards.Roll, mine: Bool) {
        if rolls.count == Self.most { rolls.removeFirst() }
        rolls.append((r, mine, false))
    }

    /// `r` has hit me: it does not hit me again. Only the first unspent copy of a roll that is not mine is spent.
    func spend(_ r: PlazaRaceHazards.Roll) {
        if let i = rolls.firstIndex(where: { !$0.mine && !$0.spent && $0.roll == r }) { rolls[i].spent = true }
    }

    /// What others rolled and has not yet hit me: the only logs that judge me.
    var unspent: [PlazaRaceHazards.Roll] { rolls.filter { !$0.mine && !$0.spent }.map(\.roll) }

    /// Rolls past their end.
    func prune(at ms: Int, rows: Int) {
        rolls.removeAll { ms >= $0.roll.start && PlazaRaceHazards.rollY($0.roll, at: ms, rows: rows) == nil }
    }

    func clear() {
        rolls.removeAll()
        for sprite in logSprites { sprite.isHidden = true }
    }

    /// The first columns of the pictures of one big log: 0, 3, 6, 9 and then 11 so the last picture stays inside the 14 columns.
    static func pieceColumns(of roll: PlazaRaceHazards.Roll) -> [Int] {
        let last = roll.columns.upperBound - PlazaRace.logWidth + 1
        return (0..<piecesPerLog).map { min(roll.columns.lowerBound + $0 * PlazaRace.logWidth, last) }
    }

    /// Puts each live roll on its sprites and hides the rest. `standLog` stands one log picture whose top is on a row (first column, row).
    func place(at ms: Int, rows: Int, standLog: (PlazaSprite, Int, Double) -> Void) {
        var used = 0
        for entry in rolls where used + Self.piecesPerLog <= logSprites.count {
            guard let y = PlazaRaceHazards.rollY(entry.roll, at: ms, rows: rows) else { continue }
            for column in Self.pieceColumns(of: entry.roll) {
                standLog(logSprites[used], column, y)
                used += 1
            }
        }
        for sprite in logSprites[used...] { sprite.isHidden = true }
    }
}
