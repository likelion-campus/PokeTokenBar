import Foundation

extension PlazaRace {
    /// How long "펑!" shows after a bomb explodes (ms).
    static let boomShown = 400
    /// A bomb's fuse turns faster and pulses red in this last stretch (ms).
    static let bombUrgent = 500
}

/// The rolled logs and bombs on my screen (S18): the values the runner is judged by and the fixed pools of sprites that show them.
/// My own drops are drawn but never judged (S7); `dodged` is what the others dropped. Nothing here makes a node after `init`.
@MainActor final class PlazaRaceDrops {
    static let most = 16   // per kind: a 17th replaces the oldest, value and sprite

    private(set) var logSprites: [PlazaSprite]
    private(set) var bombSprites: [PlazaSprite]
    private let bombFrames: [PlazaTexture]
    private var rolls: [(roll: PlazaRaceHazards.Roll, mine: Bool)] = []
    private var bombs: [(bomb: PlazaRaceHazards.Bomb, mine: Bool)] = []

    init(world: PlazaNode, log: PlazaTexture, bomb: [PlazaTexture]) {
        bombFrames = bomb
        func pool(_ texture: PlazaTexture?) -> [PlazaSprite] {
            (0..<Self.most).map { _ in
                let sprite = PlazaSprite()
                sprite.texture = texture
                sprite.anchorPoint = CGPoint(x: 0.5, y: 0)
                sprite.isHidden = true
                world.addChild(sprite)
                return sprite
            }
        }
        logSprites = pool(log)
        bombSprites = pool(bomb.first)
        for sprite in bombSprites { sprite.color = PlazaColor(hex: 0xE8402A) }
    }

    func add(_ r: PlazaRaceHazards.Roll, mine: Bool) {
        if rolls.count == Self.most { rolls.removeFirst() }
        rolls.append((r, mine))
    }

    func add(_ b: PlazaRaceHazards.Bomb, mine: Bool) {
        if bombs.count == Self.most { bombs.removeFirst() }
        bombs.append((b, mine))
    }

    /// What others dropped: the only drops that judge me.
    var dodged: PlazaRaceHazards.Drops {
        PlazaRaceHazards.Drops(rolls: rolls.filter { !$0.mine }.map(\.roll), bombs: bombs.filter { !$0.mine }.map(\.bomb))
    }

    /// Rolls past their end, bombs past the explosion and its "펑!".
    func prune(at ms: Int, rows: Int) {
        rolls.removeAll { ms >= $0.roll.start && PlazaRaceHazards.rollY($0.roll, at: ms, rows: rows) == nil }
        bombs.removeAll { ms >= $0.bomb.start + PlazaRace.bombFuse + PlazaRace.boomShown }
    }

    func clear() {
        rolls.removeAll()
        bombs.removeAll()
        for sprite in logSprites + bombSprites { sprite.isHidden = true }
    }

    /// Puts each live drop on its sprite and hides the rest. `standLog` stands a log whose top is on a row (first column, row);
    /// `standBomb` stands a sprite on a tile: one tile wide for the bomb, `boomSize` (points) for the word.
    func place(at ms: Int, rows: Int, reduceMotion: Bool, boom: PlazaTexture?, boomSize: CGSize,
               standLog: (PlazaSprite, Int, Double) -> Void, standBomb: (PlazaSprite, TilePoint, CGSize?) -> Void) {
        var used = 0
        for entry in rolls where used < logSprites.count {
            guard let y = PlazaRaceHazards.rollY(entry.roll, at: ms, rows: rows) else { continue }
            standLog(logSprites[used], entry.roll.columns.lowerBound, y)
            used += 1
        }
        for sprite in logSprites[used...] { sprite.isHidden = true }
        used = 0
        for entry in bombs where used < bombSprites.count && !bombFrames.isEmpty {
            let sprite = bombSprites[used], age = ms - entry.bomb.start
            guard age >= 0, age < PlazaRace.bombFuse + PlazaRace.boomShown else { continue }
            used += 1
            sprite.setScale(1)
            sprite.colorBlendFactor = 0
            if age >= PlazaRace.bombFuse {
                guard let boom else { used -= 1; continue }
                sprite.texture = boom
                standBomb(sprite, entry.bomb.tile, boomSize)
                continue
            }
            let urgent = age >= PlazaRace.bombFuse - PlazaRace.bombUrgent
            var swell: CGFloat = 1
            if reduceMotion {
                sprite.texture = bombFrames[0]
            } else {
                let seconds = Double(age) / 1000
                let frame = Int(seconds / (urgent ? PlazaActor.bombUrgentFrameDuration : PlazaActor.bombFrameDuration)) % bombFrames.count
                sprite.texture = bombFrames[frame]
                if urgent {
                    let pulse = abs(sin(seconds * PlazaActor.bombPulseRate))
                    swell = 1 + 0.25 * pulse
                    sprite.colorBlendFactor = 0.55 * pulse
                }
            }
            standBomb(sprite, entry.bomb.tile, nil)
            sprite.setScale(swell)   // after the size: assigning a size divides by the scale in force
        }
        for sprite in bombSprites[used...] { sprite.isHidden = true }
    }
}
