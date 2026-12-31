import Foundation

/// A plaza minigame. A new game adds a case here, its payload on `PlazaGameState`, and its rules beside `PlazaBomb`.
/// The lobby (open, join, countdown, result) is shared by every game.
enum PlazaGameKind: String, CaseIterable, Sendable {
    /// Chip pass is "chip3" since every card but one hidden card per seat is played (no card is removed any more): "chip" (v2.5.649 and
    /// older: 24 cards, no hidden cards) and "chip2" (v2.5.650 to v2.5.656: 24 cards, one hidden card per seat) deal from the same seed with
    /// other counts, so an app on either must not join one. To them "chip3" is a kind they do not know (its invitation says to update), and
    /// their own games are `legacyChip` ("chip") and `legacyChip2` ("chip2") here.
    /// The obstacle race is "race2" since the rework (one long round, new items; rework spec §8): v2.5.651 reads "race" and would be
    /// handed a course and items it cannot play, so it must not join. To it "race2" is a kind it does not know, and its own "race" games
    /// are `legacyRace` here.
    /// The drawing quiz is "draw2" since the drawer's tools (16 colours, a fill, a third width; v2.5.656): v2.5.655 and older reject
    /// strokes with colours 9...16 or width 9, so they must not join one. To them "draw2" is a kind they do not know, and their own
    /// "draw" games are `legacyDraw` here.
    case bomb, draw = "draw2", berry, chip = "chip3", auction, race = "race2", flags, paint

    /// Chip pass as v2.5.649 and older open it, without hidden cards. Never played or joined by this version: kept and passed on whole.
    static let legacyChip = "chip"

    /// Chip pass as v2.5.650 to v2.5.656 open it (24 cards, a hidden card per seat). Never played or joined by this version: kept and passed on whole.
    static let legacyChip2 = "chip2"

    /// The drawing quiz as v2.5.655 and older open it (nine colours, two widths). Never played or joined by this version: kept and passed on whole.
    static let legacyDraw = "draw"

    /// The obstacle race as v2.5.651 opens it (three rounds, the old items). Never played or joined by this version: kept and passed on whole.
    static let legacyRace = "race"

    /// The most players a game of this kind takes.
    var maxPlayers: Int {
        switch self {
        case .bomb: PlazaGame.maxPlayers
        case .draw: PlazaDraw.maxPlayers
        case .berry: PlazaBerry.maxPlayers
        case .chip: PlazaChip.maxPlayers
        case .auction: PlazaAuction.maxPlayers
        case .race: PlazaRace.maxPlayers
        case .flags: PlazaFlag.maxPlayers
        case .paint: PlazaPaint.maxPlayers
        }
    }

    /// The kinds the menu offers: the paint game stays out of it until it is unlocked.
    static func offered(paintUnlocked: Bool) -> [PlazaGameKind] {
        allCases.filter { $0 != .paint || paintUnlocked }
    }

    /// The cap for a kind raw value; a kind this version does not know gets the shared one.
    static func maxPlayers(ofKind raw: String) -> Int { PlazaGameKind(rawValue: raw)?.maxPlayers ?? PlazaGame.maxPlayers }
}

/// One minigame as the team knows it: carried in every member's presence and passed on, like the campfire switch.
/// Times are wall-clock seconds since 1970 on the Mac that wrote them.
struct PlazaGameState: Codable, Hashable, Sendable {
    /// Unique per game: the host and the moment it was opened.
    var id: String
    /// A `PlazaGameKind` raw value. A kind this version does not know is kept and passed on, never played.
    var kind: String
    /// Who opened it. Only the host locks the players in.
    var host: String
    var opensAt: Double
    /// When play begins, set by the host as it locks the players in. nil while recruiting.
    var startsAt: Double?
    /// Who plays, in the order the host wrote: a table's seats (drawn from the seed), sorted for the bomb and the quiz. Empty while recruiting.
    var players: [String] = []
    /// Decides the fuses and who holds the bomb first; drawn by the host when it locks.
    var seed: UInt64 = 0
    var endedAt: Double?
    /// The last one standing. nil with `endedAt`: cancelled, or nobody was left.
    var winner: String?
    var bomb: PlazaBombState?
    var draw: PlazaDrawState?
    var berry: PlazaBerryState?
    var chip: PlazaChipState?
    var auction: PlazaAuctionState?
    var race: PlazaRaceState?
    var flags: PlazaFlagState?
    var paint: PlazaPaintState?
    /// The payload of a `PlazaGameKind.legacyChip` game, under the key the older versions read. Only carried: a teammate on an older
    /// version who gets the game from me gets it whole.
    var legacyChip: PlazaChipState?
    /// The payload of a `PlazaGameKind.legacyChip2` game, under the key v2.5.650 to v2.5.656 read. Only carried, like `legacyChip`.
    var legacyChip2: PlazaChipState?
    /// The payload of a `PlazaGameKind.legacyRace` game, under the key v2.5.651 reads. Only carried, like `legacyChip`.
    var legacyRace: PlazaRaceState?
    /// The payload of a `PlazaGameKind.legacyDraw` game, under the key v2.5.655 reads. Only carried, like `legacyChip`.
    var legacyDraw: PlazaDrawState?

    enum CodingKeys: String, CodingKey {
        case id, kind, host, opensAt, startsAt, players, seed, endedAt, winner, bomb, berry, auction, flags, paint
        case draw = "draw2", legacyDraw = "draw", chip = "chip3", legacyChip2 = "chip2", legacyChip = "chip", race = "race2", legacyRace = "race"
    }
}

/// 폭탄 돌리기. The holder passes the bomb by hitting another player; whoever holds it when the fuse runs out is out.
struct PlazaBombState: Codable, Hashable, Sendable {
    /// 1 for the first bomb; one more after every explosion.
    var round: Int
    /// When this round's bomb goes live. Its fuse runs from here.
    var roundStartsAt: Double
    var holder: String
    /// Passes and explosions so far in the whole game. Only grows, so the latest hand-over wins everywhere.
    var pass: Int = 0
    /// Who handed the bomb over last, and when: they cannot get it straight back.
    var from: String?
    var passedAt: Double?
    /// Out of the game, in order: blown up, or gone from the plaza.
    var out: [String] = []
}

enum PlazaGame {
    /// How long teammates can join after a game opens.
    static let recruitSeconds: TimeInterval = 30
    /// The 3-2-1 before play begins.
    static let countdownSeconds: TimeInterval = 3
    static let minPlayers = 2
    /// Small enough that the longest game (every fuse at its longest) still ends well inside `maxLife`.
    static let maxPlayers = 20
    /// A recruiting game whose host never locked it (the host left) is forgotten this long after recruiting ends.
    static let hostGrace: TimeInterval = 15
    /// No game lives longer than this.
    static let maxLife: TimeInterval = 15 * 60
    /// An ended game is kept (and passed on) this long, so a late Mac still shows the result and no stale state revives.
    static let endedKeep: TimeInterval = 60
    /// A new game can open this long after the last one ended.
    static let rematchDelay: TimeInterval = 5
    /// A received time may be this far ahead of my clock.
    static let clockSlack: TimeInterval = 60
    /// A host whose game was cancelled before it started cannot open another for this long: no invitation loop.
    static let reopenDelay: TimeInterval = 30
    /// A Mac with no teammate connected (asleep, off the network) gives up its place in the game after this long.
    static let isolationLimit: TimeInterval = 10
    /// Passes and explosions in one game. A game that reaches it ends with no winner.
    static let maxPass = 100_000

    /// The joiners in the order the host draws from the seed as it locks: who gets in when more joined than the game takes, and a
    /// table's seats. The same seed and the same joiners give the same order. Integer arithmetic only.
    static func drawn(_ joiners: [String], seed: UInt64) -> [String] {
        var ids = joiners.sorted()
        var g = PlazaSplitMix64(seed: seed ^ 0x5EA7_0BDE)
        var i = ids.count - 1
        while i > 0 {
            ids.swapAt(i, Int(g.next() % UInt64(i + 1)))
            i -= 1
        }
        return ids
    }

    enum Phase: Equatable, Sendable { case recruiting, countdown, playing, ended }

    /// nil: nothing to show or play (no game, or one that outlived its limits).
    static func phase(_ s: PlazaGameState?, now: Date) -> Phase? {
        guard let s else { return nil }
        let t = now.timeIntervalSince1970
        if let ended = s.endedAt { return t < ended + endedKeep ? .ended : nil }
        guard t < s.opensAt + maxLife else { return nil }
        guard let starts = s.startsAt else { return t < s.opensAt + recruitSeconds + hostGrace ? .recruiting : nil }
        return t < starts ? .countdown : .playing
    }

    /// A received state, kept only when every field is within bounds and it is still alive. Anything else is nil.
    static func accepted(_ received: PlazaGameState?, now: Date) -> PlazaGameState? {
        guard var s = received else { return nil }
        let t = now.timeIntervalSince1970
        func okID(_ id: String) -> Bool { !id.isEmpty && id.utf8.count <= TeamWire.maxFieldBytes }
        func okTime(_ v: Double, from low: Double) -> Bool { v.isFinite && v >= low && v <= t + clockSlack }
        guard okID(s.id), okID(s.host), !s.kind.isEmpty, s.kind.utf8.count <= 32,
              s.opensAt.isFinite, s.opensAt <= t + clockSlack,
              s.players.count <= PlazaGameKind.maxPlayers(ofKind: s.kind), s.players.allSatisfy(okID), Set(s.players).count == s.players.count else { return nil }
        if let starts = s.startsAt {
            guard starts.isFinite, starts >= s.opensAt, starts <= s.opensAt + recruitSeconds + hostGrace + countdownSeconds,
                  s.players.count >= minPlayers else { return nil }
        } else {
            guard s.players.isEmpty, s.bomb == nil, s.draw == nil, s.berry == nil, s.chip == nil, s.auction == nil, s.race == nil, s.flags == nil, s.paint == nil, s.legacyChip == nil, s.legacyChip2 == nil, s.legacyRace == nil, s.legacyDraw == nil else { return nil }
        }
        if s.kind == PlazaGameKind.draw.rawValue {
            guard s.bomb == nil else { return nil }   // the count is already held to the kind's cap above
            if let d = s.draw {
                guard let kept = PlazaDraw.accepted(d, players: s.players) else { return nil }
                s.draw = kept
            }
        } else {
            // `precedes` reads the draw keys of every kind, so a stray payload could steer the merge.
            guard s.draw == nil else { return nil }
        }
        if s.kind == PlazaGameKind.berry.rawValue {
            if let b = s.berry {
                guard let kept = PlazaBerry.accepted(b, players: s.players.count) else { return nil }
                s.berry = kept
            }
        } else {
            // Same reason: `precedes` reads the berry keys of every kind.
            guard s.berry == nil else { return nil }
        }
        if s.kind == PlazaGameKind.chip.rawValue {
            if let c = s.chip {
                guard let kept = PlazaChip.accepted(c, players: s.players.count) else { return nil }
                s.chip = kept
            }
        } else {
            // Same reason: `precedes` reads the chip keys of every kind.
            guard s.chip == nil else { return nil }
        }
        if s.kind == PlazaGameKind.legacyDraw {
            if let d = s.legacyDraw {
                // The same bounds: the older quiz's payload has the same shape and `PlazaDraw.accepted` is unchanged.
                guard let kept = PlazaDraw.accepted(d, players: s.players) else { return nil }
                s.legacyDraw = kept
            }
        } else {
            // Same reason: `precedes` reads these keys of every kind.
            guard s.legacyDraw == nil else { return nil }
        }
        if s.kind == PlazaGameKind.legacyChip {
            if let c = s.legacyChip {
                // Judged by the 24-card bound of the older versions, which this version's no longer matches.
                guard let kept = PlazaChip.accepted(c, players: s.players.count, legacy: true) else { return nil }
                s.legacyChip = kept
            }
        } else {
            // Same reason: `precedes` reads these keys of every kind.
            guard s.legacyChip == nil else { return nil }
        }
        if s.kind == PlazaGameKind.legacyChip2 {
            if let c = s.legacyChip2 {
                guard let kept = PlazaChip.accepted(c, players: s.players.count, legacy: true) else { return nil }
                s.legacyChip2 = kept
            }
        } else {
            // Same reason: `precedes` reads these keys of every kind.
            guard s.legacyChip2 == nil else { return nil }
        }
        if s.kind == PlazaGameKind.legacyRace {
            if let r = s.legacyRace {
                // Judged by the v2.5.651 bounds, which the current race's no longer match.
                guard let kept = PlazaRace.acceptedLegacy(r, players: s.players.count) else { return nil }
                s.legacyRace = kept
            }
        } else {
            // Same reason: `precedes` reads these keys of every kind.
            guard s.legacyRace == nil else { return nil }
        }
        if s.kind == PlazaGameKind.auction.rawValue {
            if let a = s.auction {
                guard let kept = PlazaAuction.accepted(a, players: s.players.count, seed: s.seed) else { return nil }
                // The last round's reveal and the end go in one write: a running state with every round revealed could never be dealt again.
                guard kept.rows.count < PlazaAuction.rounds(players: s.players.count) || s.endedAt != nil else { return nil }
                s.auction = kept
            }
        } else {
            // Same reason: `precedes` reads the auction keys of every kind.
            guard s.auction == nil else { return nil }
        }
        if s.kind == PlazaGameKind.race.rawValue {
            if let r = s.race {
                guard let kept = PlazaRace.accepted(r, players: s.players.count) else { return nil }
                // The round's marks and the end go in one write: a running state with its round scored could never be dealt again.
                guard kept.marks.count < PlazaRace.rounds || s.endedAt != nil else { return nil }
                s.race = kept
            }
        } else {
            // Same reason: `precedes` reads the race keys of every kind.
            guard s.race == nil else { return nil }
        }
        if s.kind == PlazaGameKind.flags.rawValue {
            if let f = s.flags {
                guard let kept = PlazaFlag.accepted(f, players: s.players.count) else { return nil }
                // The results come with the end, in one write.
                guard kept.results.isEmpty || s.endedAt != nil else { return nil }
                s.flags = kept
            }
        } else {
            // Same reason: `precedes` reads the flag keys of every kind.
            guard s.flags == nil else { return nil }
        }
        if s.kind == PlazaGameKind.paint.rawValue {
            if let p = s.paint {
                guard let kept = PlazaPaint.accepted(p, players: s.players.count) else { return nil }
                // The counts come with the end, in one write.
                guard kept.counts.isEmpty || s.endedAt != nil else { return nil }
                s.paint = kept
            }
        } else {
            // Same reason: `precedes` reads the paint keys of every kind.
            guard s.paint == nil else { return nil }
        }
        if let ended = s.endedAt { guard okTime(ended, from: s.opensAt) else { return nil } }
        // The last take ends the game in its own write: a running state with every card gone could never be dealt again.
        if let c = s.chip, c.takers.count >= PlazaChip.cardsInPlay(players: s.players.count) { guard s.endedAt != nil else { return nil } }
        if let winner = s.winner { guard s.endedAt != nil, s.players.contains(winner) else { return nil } }
        if let b = s.bomb {
            // A round only begins after someone went out, so the round can never run ahead of the out list.
            guard let starts = s.startsAt, (1...(b.out.count + 1)).contains(b.round), okTime(b.roundStartsAt, from: starts),
                  s.players.contains(b.holder), (0...maxPass).contains(b.pass),
                  b.out.count < s.players.count || s.endedAt != nil, b.out.count <= s.players.count,
                  b.out.allSatisfy(s.players.contains), Set(b.out).count == b.out.count else { return nil }
            if let from = b.from { guard s.players.contains(from) else { return nil } }
            if let at = b.passedAt { guard at.isFinite, at <= t + clockSlack else { return nil } }
        }
        return phase(s, now: now) == nil ? nil : s
    }

    /// The one every Mac keeps, whichever order the two arrive in. A later game replaces an earlier one; within a game,
    /// ended beats running beats recruiting, and a running game follows the bomb's furthest progress.
    static func merged(_ a: PlazaGameState?, _ b: PlazaGameState?) -> PlazaGameState? {
        guard let a else { return b }
        guard let b else { return a }
        return precedes(a, b) ? b : a
    }

    /// `a` loses to `b`. A total order: equal states never precede each other.
    static func precedes(_ a: PlazaGameState, _ b: PlazaGameState) -> Bool {
        if a.id != b.id { return a.opensAt != b.opensAt ? a.opensAt < b.opensAt : a.id < b.id }
        func rank(_ s: PlazaGameState) -> Int { s.endedAt != nil ? 2 : (s.startsAt != nil ? 1 : 0) }
        if rank(a) != rank(b) { return rank(a) < rank(b) }
        let drawA = PlazaDraw.keys(a.draw), drawB = PlazaDraw.keys(b.draw)
        for (p, q) in zip(drawA, drawB) where p != q { return p < q }
        let berryA = PlazaBerry.keys(a.berry), berryB = PlazaBerry.keys(b.berry)
        for (p, q) in zip(berryA, berryB) where p != q { return p < q }
        let chipA = PlazaChip.keys(a.chip), chipB = PlazaChip.keys(b.chip)
        for (p, q) in zip(chipA, chipB) where p != q { return p < q }
        let auctionA = PlazaAuction.keys(a.auction), auctionB = PlazaAuction.keys(b.auction)
        for (p, q) in zip(auctionA, auctionB) where p != q { return p < q }
        let raceA = PlazaRace.keys(a.race), raceB = PlazaRace.keys(b.race)
        for (p, q) in zip(raceA, raceB) where p != q { return p < q }
        let flagsA = PlazaFlag.keys(a.flags), flagsB = PlazaFlag.keys(b.flags)
        for (p, q) in zip(flagsA, flagsB) where p != q { return p < q }
        let paintA = PlazaPaint.keys(a.paint), paintB = PlazaPaint.keys(b.paint)
        for (p, q) in zip(paintA, paintB) where p != q { return p < q }
        let legacyA = PlazaChip.keys(a.legacyChip), legacyB = PlazaChip.keys(b.legacyChip)
        for (p, q) in zip(legacyA, legacyB) where p != q { return p < q }
        let legacy2A = PlazaChip.keys(a.legacyChip2), legacy2B = PlazaChip.keys(b.legacyChip2)
        for (p, q) in zip(legacy2A, legacy2B) where p != q { return p < q }
        let legacyRaceA = PlazaRace.keys(a.legacyRace), legacyRaceB = PlazaRace.keys(b.legacyRace)
        for (p, q) in zip(legacyRaceA, legacyRaceB) where p != q { return p < q }
        let legacyDrawA = PlazaDraw.keys(a.legacyDraw), legacyDrawB = PlazaDraw.keys(b.legacyDraw)
        for (p, q) in zip(legacyDrawA, legacyDrawB) where p != q { return p < q }
        let x = a.bomb, y = b.bomb
        let keysA: [Double] = [Double(x?.out.count ?? -1), Double(x?.pass ?? -1), x?.roundStartsAt ?? 0, a.endedAt ?? 0, a.startsAt ?? 0]
        let keysB: [Double] = [Double(y?.out.count ?? -1), Double(y?.pass ?? -1), y?.roundStartsAt ?? 0, b.endedAt ?? 0, b.startsAt ?? 0]
        for (p, q) in zip(keysA, keysB) where p != q { return p < q }
        let tieA = [x?.holder ?? "", a.winner ?? "", a.players.joined(separator: ","), String(a.seed)]
        let tieB = [y?.holder ?? "", b.winner ?? "", b.players.joined(separator: ","), String(b.seed)]
        for (p, q) in zip(tieA, tieB) where p != q { return p > q }   // the smaller ID keeps the bomb
        if a.berry == b.berry && a.chip == b.chip && a.auction == b.auction && a.race == b.race && a.flags == b.flags && a.paint == b.paint && a.legacyChip == b.legacyChip && a.legacyChip2 == b.legacyChip2 && a.legacyRace == b.legacyRace && a.legacyDraw == b.legacyDraw { return false }   // equal payloads: no need to encode them
        let berryTieA = PlazaBerry.tie(a.berry), berryTieB = PlazaBerry.tie(b.berry)
        if berryTieA != berryTieB { return berryTieA < berryTieB }
        let chipTieA = PlazaChip.tie(a.chip), chipTieB = PlazaChip.tie(b.chip)
        if chipTieA != chipTieB { return chipTieA < chipTieB }
        let auctionTieA = PlazaAuction.tie(a.auction), auctionTieB = PlazaAuction.tie(b.auction)
        if auctionTieA != auctionTieB { return auctionTieA < auctionTieB }
        let legacyTieA = PlazaChip.tie(a.legacyChip), legacyTieB = PlazaChip.tie(b.legacyChip)
        if legacyTieA != legacyTieB { return legacyTieA < legacyTieB }
        let legacyTie2A = PlazaChip.tie(a.legacyChip2), legacyTie2B = PlazaChip.tie(b.legacyChip2)
        if legacyTie2A != legacyTie2B { return legacyTie2A < legacyTie2B }
        let legacyRaceTieA = PlazaRace.tie(a.legacyRace), legacyRaceTieB = PlazaRace.tie(b.legacyRace)
        if legacyRaceTieA != legacyRaceTieB { return legacyRaceTieA < legacyRaceTieB }
        let raceTieA = PlazaRace.tie(a.race), raceTieB = PlazaRace.tie(b.race)
        if raceTieA != raceTieB { return raceTieA < raceTieB }
        let flagsTieA = PlazaFlag.tie(a.flags), flagsTieB = PlazaFlag.tie(b.flags)
        if flagsTieA != flagsTieB { return flagsTieA < flagsTieB }
        let paintTieA = PlazaPaint.tie(a.paint), paintTieB = PlazaPaint.tie(b.paint)
        if paintTieA != paintTieB { return paintTieA < paintTieB }
        return false
    }
}

/// The rules of 폭탄 돌리기 that every Mac computes the same way from the shared state.
enum PlazaBomb {
    /// The fuse of a round, hidden from the players: somewhere in this range.
    static let fuseRange: ClosedRange<TimeInterval> = 15...35
    /// The bomb shows it is about to blow for this long.
    static let urgentSeconds: TimeInterval = 3
    /// The pause between an explosion and the next bomb.
    static let intermission: TimeInterval = 4
    /// Whoever just handed the bomb over cannot get it back for this long.
    static let returnImmunity: TimeInterval = 2
    /// Every step of whoever holds the live bomb is this much faster than anyone else's, on land and in the water (the
    /// pond and the hot spring). At the same speed a holder never catches a player who keeps running, and a player in
    /// the water could not be caught at all.
    static let holderSpeedUp: Double = 1.5
    /// The holder's running step, the shortest step there is. `PlazaScene.maxFrameDelta` is exactly this long: a frame
    /// must never cover two tiles, or teammates see the holder jump.
    static let holderRunStepDuration: TimeInterval = PlazaWalker.runStepDuration / holderSpeedUp

    /// One step of the holder. The plunge from land into water is a jump of a fixed length
    /// (`PlazaPond.plungeStepDuration`) and stays as it is.
    static func stepDuration(from: TilePoint, to: TilePoint, running: Bool, isWater: (TilePoint) -> Bool) -> TimeInterval {
        let usual = PlazaPond.stepDuration(from: from, to: to, running: running, isWater: isWater)
        return !isWater(from) && isWater(to) ? usual : usual / holderSpeedUp
    }

    /// A holder tackles a player they touch on their own screen. The other screen is behind by the step each of the
    /// two has just begun (told, not yet heard), so there the holder can still be this many tiles short of touching.
    static let passSlack = 2

    /// The holder's tackle hands the bomb over: they touch `target`, or are within `passSlack` tiles of it.
    static func reaches(_ holder: PlazaBody, _ target: PlazaBody) -> Bool { holder.gap(to: target) <= 1 + passSlack }
    /// A holder who is gone from the plaza, or whose Mac did not report the explosion, is put out after this long.
    static let absenceGrace: TimeInterval = 3

    static func alive(_ s: PlazaGameState) -> [String] {
        let out = Set(s.bomb?.out ?? [])
        return s.players.filter { !out.contains($0) }
    }

    private static func generator(seed: UInt64, round: Int, salt: UInt64) -> PlazaSplitMix64 {
        PlazaSplitMix64(seed: seed ^ (UInt64(truncatingIfNeeded: round) &* 0x9E37_79B9_7F4A_7C15) ^ salt)
    }

    static func fuse(seed: UInt64, round: Int) -> TimeInterval {
        var g = generator(seed: seed, round: round, salt: 0xB0B)
        return fuseRange.lowerBound + g.unit() * (fuseRange.upperBound - fuseRange.lowerBound)
    }

    /// Who starts a round with the bomb, among `alive` (not empty).
    static func firstHolder(seed: UInt64, round: Int, alive: [String]) -> String {
        var g = generator(seed: seed, round: round, salt: 0xF00D)
        let sorted = alive.sorted()
        return sorted[min(Int(g.unit() * Double(sorted.count)), sorted.count - 1)]
    }

    /// When the current bomb blows. nil unless a round is set.
    static func explodesAt(_ s: PlazaGameState) -> Double? {
        s.bomb.map { $0.roundStartsAt + fuse(seed: s.seed, round: $0.round) }
    }
}

/// Where a drawing quiz is, as this Mac sees it. Times are counted from when this Mac learned of the phase.
enum PlazaDrawPhase: Equatable, Sendable {
    case countdown(left: TimeInterval)
    case reveal(left: TimeInterval)
    case entry(left: TimeInterval)
    case drawing(left: TimeInterval)
    case over
}

/// Where a berry five game is, as this Mac sees it. The countdown is counted from when this Mac saw the lock.
enum PlazaBerryPhase: Equatable, Sendable {
    case countdown(left: TimeInterval)
    case playing
    case over
}

/// Where a chip pass game is, as this Mac sees it. The countdown is counted from when this Mac saw the lock.
enum PlazaChipPhase: Equatable, Sendable {
    case countdown(left: TimeInterval)
    case playing
    case over
}

/// What a press on Left or Right did. `back`: an away player's key, which only returns them to the game.
enum PlazaChipAnswer: Equatable, Sendable { case ignored, sent, back }

/// Where a number auction is, as this Mac sees it. The countdown and the reveal scene are counted from when this Mac saw them.
enum PlazaAuctionPhase: Equatable, Sendable {
    case countdown(left: TimeInterval)
    case picking
    case reveal(left: TimeInterval)
    case over
}

/// What a press on a card did. `back`: an away player's key, which only returns them to the game.
enum PlazaAuctionAnswer: Equatable, Sendable { case ignored, sent, back }

/// What a press on the bell did.
enum PlazaBerryRing: Equatable, Sendable { case ignored, right, wrong }

/// One Mac's part in the team's minigame: what it knows, what it answered, and the moves only it may make. Pure
/// values; the plaza feeds it the clock and who is there, publishes `state` and `joined`, and draws from `state`.
struct PlazaGameEngine {
    let me: String
    private(set) var state: PlazaGameState?
    /// The game I said yes to (sent in my presence so the host counts me in).
    private(set) var joined: String?
    /// The game I said no to (kept here only: the invitation stays away).
    private(set) var declined: String?
    /// The host asked to start before recruiting ends.
    private var startRequested = false
    private var holderAbsentSince: Double?
    private var isolatedSince: Double?
    /// When this Mac first saw each part of the drawing quiz (its own clock): no stamp from another clock decides a deadline.
    fileprivate struct DrawClock {
        var game: String
        var lockSeen: Double?
        var turn: Int?
        var turnSeen: Double?
        var entrySeen: Double?
        var drawSeen: Double?
        var endSeen: Double?
        var drawerAbsentSince: Double?
        /// The words drawn in this game so far that this Mac has seen (its own picks and each revealed result): a pick avoids them.
        var used: Set<String> = []
    }
    fileprivate struct DrawSecret { var game: String; var turn: Int; var word: String }
    fileprivate var drawClock: DrawClock?
    /// The ended drawing quiz whose ranking card I closed (kept here only: the card stays away).
    fileprivate var rankingClosed: String?
    /// This Mac's own memory of the berry five game it holds (first-seen times, my screen, my bell).
    fileprivate var berryLocal: PlazaBerryLocal?
    /// Same for the chip pass game I hold.
    fileprivate var chipLocal: PlazaChipLocal?
    /// Same for the number auction I hold.
    fileprivate var auctionLocal: PlazaAuctionLocal?
    /// Same for the obstacle race I hold.
    fileprivate var raceLocal: PlazaRaceLocal?
    /// Same for the flag game I hold.
    fileprivate var flagLocal: PlazaFlagLocal?
    /// Same for the paint game I hold.
    fileprivate var paintLocal: PlazaPaintLocal?
    /// The id of the last game I saw recruiting (never of a game I closed my plaza on or left).
    fileprivate var recruitingSeen: String?
    /// The word I chose as the drawer. Never part of `state` before the turn ends.
    fileprivate var secret: DrawSecret?
    /// The game I dropped out of because this Mac lost every teammate (the plaza says so instead of naming a loser).
    private(set) var lostConnection: String?
    /// With `lostConnection`: I still hear teammates, only no other player of the game (the plaza words it differently).
    private(set) var lostWithTeammates = false
    /// Hosts whose game was cancelled before it started, and when: their next invitation waits `reopenDelay`.
    private var cancelled: [String: Double] = [:]
    /// Games I saw end (or dropped as abandoned), by id, with when they opened. A running copy of one of them that a
    /// Mac still relays (its plaza was closed during the game) is stale: it never brings the game back.
    private var finished: [String: Double] = [:]
    /// Games I dropped as abandoned, by id (with when they opened). A soft memory: a frozen copy of one is refused, but the id is
    /// forgiven the moment someone in the plaza says they are playing it (`heardPlaying`), so a partial view cannot lock me out.
    private var abandoned: [String: Double] = [:]
    /// Since when I have seen no player of the started game playing (my clock), while I am not playing it myself.
    fileprivate var abandonedSince: Double?
    /// Since when fewer than two players of the drawing quiz are playing in my view (my clock), while I hear a player.
    fileprivate var lackSince: Double?
    /// Draws the seed when I lock a game as its host.
    var makeSeed: () -> UInt64 = { UInt64.random(in: .min ... .max) }
    /// Orders the joiners (given the seed) when I lock a game as its host. Tests that read the seats by id replace it.
    var drawPlayers: ([String], UInt64) -> [String] = PlazaGame.drawn
    /// A chip pass game I lock as its host deals every seat a hidden card (`PlazaChipState.hidden`). Tests of the rules without them clear it.
    var dealsHiddenCards = true
    /// Draws my word when my turn to draw comes (given the words already used in this game). Tests replace it.
    var drawWord: (_ used: Set<String>) -> String = { PlazaDraw.pickWord(excluding: $0, roll: UInt64.random(in: .min ... .max)) }

    /// The paint game is hidden: a menu does not offer it and an invitation to it says to update, until this is set.
    var paintUnlocked = false

    init(me: String) { self.me = me }

    func phase(now: Date) -> PlazaGame.Phase? { PlazaGame.phase(state, now: now) }

    /// The invitation's kind, when this build can be joined in it; nil for a kind it does not know (the invitation says to update).
    func joinableKind(_ raw: String) -> PlazaGameKind? {
        guard let kind = PlazaGameKind(rawValue: raw), kind != .paint || paintUnlocked else { return nil }
        return kind
    }

    var isHost: Bool { state?.host == me }

    /// I am in the running game and not out.
    var isPlaying: Bool {
        guard let state, state.startsAt != nil, state.endedAt == nil else { return false }
        return PlazaBomb.alive(state).contains(me)
    }

    /// I am one of the players, and I said yes: a list that names me without my yes does not make me one.
    var isPlayer: Bool {
        guard let state else { return false }
        return state.players.contains(me) && joined == state.id
    }

    /// Takes what `sender` knows (nil: not checked, for tests of the merge alone). True when it changed what I know.
    /// An invitation counts only from its host's own Mac, and not while that host's last cancelled game is fresh.
    @discardableResult
    mutating func learn(_ received: PlazaGameState?, from sender: String? = nil, now: Date) -> Bool {
        let before = state
        var incoming = PlazaGame.accepted(received, now: now)
        // A finished game stays finished: a running copy never brings it back, and an ended one only counts while I still hold that game.
        if let r = incoming, finished[r.id] != nil, r.endedAt == nil || state?.id != r.id { incoming = nil }
        if let r = incoming, r.endedAt == nil, abandoned[r.id] != nil { incoming = nil }
        if let r = incoming, r.id != state?.id, r.startsAt == nil, r.endedAt == nil {
            if let sender, sender != r.host { incoming = nil }
            if let at = cancelled[r.host], r.opensAt < at + PlazaGame.reopenDelay { incoming = nil }
        }
        state = PlazaGame.merged(PlazaGame.accepted(state, now: now), incoming)
        settle(now: now)
        return state != before
    }

    private mutating func settle(now: Date) {
        if joined != state?.id { joined = nil }
        // The lock left me out (a ninth yes in a quiz, a 21st in the bomb): I am not in this game, so I keep no flag for it.
        if let s = state, s.startsAt != nil, joined == s.id, !s.players.contains(me) { joined = nil }
        if declined != state?.id { declined = nil }
        if rankingClosed != state?.id { rankingClosed = nil }
        if lostConnection != state?.id { lostConnection = nil; lostWithTeammates = false }
        if state?.startsAt != nil || state == nil { startRequested = false }
        observeDraw(now: now)
        observeBerry(now: now)
        observeChip(now: now)
        observeAuction(now: now)
        observeRace(now: now)
        if let s = state, phase(now: now) == .recruiting { recruitingSeen = s.id }
        observeFlags(now: now)
        observePaint(now: now)
        let t = now.timeIntervalSince1970
        if let s = state, s.startsAt == nil, let ended = s.endedAt { cancelled[s.host] = max(cancelled[s.host] ?? ended, ended) }
        cancelled = cancelled.filter { t < $0.value + PlazaGame.reopenDelay }
        if let s = state, s.endedAt != nil { finished[s.id] = s.opensAt }
        finished = finished.filter { t <= $0.value + PlazaGame.maxLife }
        abandoned = abandoned.filter { t <= $0.value + PlazaGame.maxLife }
    }

    /// A teammate in the plaza says (in their own presence) that they are playing game `id`: if I had dropped it, I take it again.
    mutating func heardPlaying(_ id: String) { abandoned[id] = nil }

    /// How long until I can open a game: 0 when none is alive, the last one ended a moment ago, and my own last game
    /// was not just cancelled. nil while a game is alive.
    func opensIn(now: Date) -> TimeInterval? {
        let t = now.timeIntervalSince1970
        var wait = max(0, (cancelled[me] ?? -.infinity) + PlazaGame.reopenDelay - t)
        switch phase(now: now) {
        case nil: break
        case .ended: wait = max(wait, (state?.endedAt ?? 0) + PlazaGame.rematchDelay - t)
        case .recruiting, .countdown, .playing: return nil
        }
        return wait
    }

    func canOpen(now: Date) -> Bool { opensIn(now: now) == 0 }

    /// Opens a game with me as host and first player.
    @discardableResult
    mutating func open(_ kind: PlazaGameKind, now: Date) -> Bool {
        guard canOpen(now: now) else { return false }
        // Stamped after anything I know, so my new game wins over it everywhere.
        let at = max(now.timeIntervalSince1970, (state?.opensAt ?? -.infinity) + 0.001)
        let id = "\(me.prefix(40))@\(Int64(at * 1000))"
        state = PlazaGameState(id: id, kind: kind.rawValue, host: me, opensAt: at)
        joined = id
        declined = nil
        startRequested = false
        return true
    }

    /// Y or N on the invitation. Only while recruiting. A yes needs a game this version can play; a no (the card's close button on a
    /// game it cannot) always puts the card away.
    mutating func answer(join: Bool, now: Date) {
        guard let state, phase(now: now) == .recruiting, state.host != me, !join || joinableKind(state.kind) != nil else { return }
        joined = join ? state.id : nil
        declined = join ? nil : state.id
    }

    /// The host starts without waiting for recruiting to end (it takes effect once two have joined). Only the host's
    /// tick reads it, so on anyone else's Mac it does nothing.
    mutating func requestStart() { startRequested = true }

    /// I am leaving the plaza: out of the lobby, and out of a running game. Only a holder's leaving ends the round
    /// (the bomb goes off with them); anyone else just steps out and the bomb keeps ticking.
    mutating func leave(now: Date, present: Set<String>) {
        recruitingSeen = nil
        guard var s = state else { return }
        switch phase(now: now) {
        case .recruiting:
            joined = nil
            guard s.host == me else { return }
            s.endedAt = now.timeIntervalSince1970
            state = s
            settle(now: now)
        case .countdown, .playing:
            if PlazaGameKind(rawValue: s.kind)?.leavingKeepsTheGame == true {
                // Out for good, and only the dealer ends a game (a cut-off Mac cannot tell "all left" from "I lost the network"): the others
                // skip my turns, and reopening the plaza does not bring me back.
                joined = nil
                return
            }
            guard PlazaBomb.alive(s).contains(me) else { return }
            putOut(me, now: now, present: present.subtracting([me]))
        default: break
        }
    }

    /// My plaza opens again. A plaza that is closed follows nothing, so a running game I held through the close may have
    /// ended without me: I forget it, and take it again only from someone in the plaza.
    mutating func returned(now: Date) {
        recruitingSeen = nil
        guard let s = state, s.startsAt != nil, s.endedAt == nil else { return }
        state = nil
        settle(now: now)
    }

    /// A hit from `sender` landed on me. True when it handed me the bomb.
    mutating func hit(by sender: String, now: Date) -> Bool {
        guard var s = state, phase(now: now) == .playing, var b = s.bomb, b.holder == sender, sender != me,
              PlazaBomb.alive(s).contains(me), joined == s.id else { return false }
        let t = now.timeIntervalSince1970
        guard t >= b.roundStartsAt, b.pass < PlazaGame.maxPass else { return false }
        if b.from == me, let at = b.passedAt, t - at < PlazaBomb.returnImmunity { return false }
        b.holder = me
        b.from = sender
        b.passedAt = t
        b.pass += 1
        s.bomb = b
        state = s
        return true
    }

    /// Does what only this Mac may do right now. `present`: teammates in the plaza (not me). `joins`: those of them who
    /// said yes to the current game. `connected`: this Mac reaches at least one teammate. `heard`: every teammate this
    /// Mac is connected to, in the plaza or not (nil: not known, the drawing quiz then goes by `connected`). True when
    /// `state` changed (publish it).
    @discardableResult
    mutating func tick(now: Date, present: Set<String>, joins: Set<String>, connected: Bool = true, heard: Set<String>? = nil,
                       bells: [String: PlazaBerryBell] = [:], choices: [String: PlazaChipChoice] = [:],
                       bids: [String: PlazaAuctionBid] = [:], runs: [String: PlazaRaceRun] = [:],
                       flags: [String: PlazaFlagReport] = [:]) -> Bool {
        let before = state
        state = PlazaGame.accepted(state, now: now)
        settle(now: now)
        guard var s = state else { return before != nil }
        let t = now.timeIntervalSince1970
        let phase = PlazaGame.phase(s, now: now)
        if dropAbandoned(now: now, joins: joins, hearing: heard.map { !$0.isEmpty } ?? connected) { return true }
        if s.kind == PlazaGameKind.draw.rawValue, s.startsAt != nil {
            tickDraw(now: now, present: present, joins: joins, connected: connected, heard: heard)
            return state != before
        }
        if s.kind == PlazaGameKind.berry.rawValue, s.startsAt != nil {
            tickBerry(now: now, joins: joins, connected: connected, heard: heard, bells: bells)
            return state != before
        }
        if s.kind == PlazaGameKind.chip.rawValue, s.startsAt != nil {
            tickChip(now: now, joins: joins, connected: connected, heard: heard, choices: choices)
            return state != before
        }
        if s.kind == PlazaGameKind.auction.rawValue, s.startsAt != nil {
            tickAuction(now: now, joins: joins, connected: connected, heard: heard, bids: bids)
            return state != before
        }
        if s.kind == PlazaGameKind.race.rawValue, s.startsAt != nil {
            tickRace(now: now, joins: joins, connected: connected, heard: heard, runs: runs)
            return state != before
        }
        if s.kind == PlazaGameKind.flags.rawValue, s.startsAt != nil {
            tickFlags(now: now, joins: joins, connected: connected, heard: heard, flags: flags)
            return state != before
        }
        if s.kind == PlazaGameKind.paint.rawValue, s.startsAt != nil {
            tickPaint(now: now, joins: joins, connected: connected, heard: heard)
            return state != before
        }
        if phase == .countdown || phase == .playing, PlazaBomb.alive(s).contains(me) {
            // Listed without my yes (a late N, a restart, a list someone made up): I step out, quietly.
            if joined != s.id {
                putOut(me, now: now, present: present, sweep: false)
                return state != before
            }
            // Cut off from everyone, I cannot tell who is still there: I judge nobody, and after a while I step out
            // myself. Without this a Mac that slept through the game woke up as its only player and "won" it.
            if !connected {
                holderAbsentSince = nil
                let since = isolatedSince ?? t
                isolatedSince = since
                let myBombBlew = phase == .playing && s.bomb?.holder == me && t >= (PlazaBomb.explodesAt(s) ?? .infinity)
                if t - since >= PlazaGame.isolationLimit { lostConnection = s.id }
                if myBombBlew || lostConnection == s.id { putOut(me, now: now, present: present, sweep: false) }
                return state != before
            }
        }
        isolatedSince = nil
        switch phase {
        case .recruiting where s.host == me:
            let players = (joins.intersection(present).union(joined == s.id ? [me] : [])).sorted()
            let timeUp = t >= s.opensAt + PlazaGame.recruitSeconds
            if players.count >= PlazaGame.minPlayers, timeUp || startRequested {
                let cap = PlazaGameKind.maxPlayers(ofKind: s.kind)
                s.seed = makeSeed()
                let drawn = drawPlayers(players, s.seed)
                // The quiz's host is always among the players: it plays the first turn it can, and its own game never starts without it.
                let hostFirst = s.kind == PlazaGameKind.draw.rawValue && players.count > cap && players.contains(me)
                s.players = hostFirst ? [me] + drawn.filter { $0 != me }.prefix(cap - 1) : Array(drawn.prefix(cap))
                // A table's seats are that order. The bomb and the quiz draw their own order from the seed and keep the list sorted.
                if s.kind == PlazaGameKind.bomb.rawValue || s.kind == PlazaGameKind.draw.rawValue { s.players.sort() }
                s.startsAt = t + PlazaGame.countdownSeconds
                if s.kind == PlazaGameKind.bomb.rawValue {
                    s.bomb = PlazaBombState(round: 1, roundStartsAt: t + PlazaGame.countdownSeconds,
                                            holder: PlazaBomb.firstHolder(seed: s.seed, round: 1, alive: s.players))
                } else if s.kind == PlazaGameKind.draw.rawValue {
                    s.draw = PlazaDrawState(order: PlazaDraw.order(players: s.players, seed: s.seed), turn: 0, step: 0,
                                            scores: Dictionary(uniqueKeysWithValues: s.players.map { ($0, 0) }))
                } else if s.kind == PlazaGameKind.berry.rawValue {
                    s.berry = PlazaBerryState(seats: s.players.count)
                } else if s.kind == PlazaGameKind.chip.rawValue {
                    var chip = PlazaChipState(players: s.players.count)
                    chip.turn = PlazaChip.firstSeat(seed: s.seed, players: s.players.count)
                    if dealsHiddenCards { chip.hidden = true }
                    s.chip = chip
                } else if s.kind == PlazaGameKind.auction.rawValue {
                    s.auction = PlazaAuctionState(players: s.players.count)
                } else if s.kind == PlazaGameKind.race.rawValue {
                    s.race = PlazaRaceState()
                } else if s.kind == PlazaGameKind.flags.rawValue {
                    s.flags = PlazaFlagState()
                } else if s.kind == PlazaGameKind.paint.rawValue {
                    s.paint = PlazaPaintState()
                }
                state = s
            } else if timeUp {
                s.endedAt = t   // not enough players: cancelled
                state = s
            }
        case .playing:
            guard let b = s.bomb, let explodes = PlazaBomb.explodesAt(s), t >= b.roundStartsAt else { break }
            let alive = PlazaBomb.alive(s)
            if b.holder == me {
                if t >= explodes { putOut(me, now: now, present: present) }
                break
            }
            // The referee (the first player still here, the holder aside) speaks for a holder who cannot.
            let here = alive.filter { $0 != b.holder && ($0 == me || present.contains($0)) }
            guard here.min() == me else { break }
            if present.contains(b.holder) {
                holderAbsentSince = nil
                if t >= explodes + PlazaBomb.absenceGrace { putOut(b.holder, now: now, present: present) }
            } else {
                let since = holderAbsentSince ?? t
                holderAbsentSince = since
                if t - since >= PlazaBomb.absenceGrace { putOut(b.holder, now: now, present: present) }
            }
        default: break
        }
        if state?.bomb?.holder != s.bomb?.holder || state?.bomb?.round != s.bomb?.round { holderAbsentSince = nil }
        observeBerry(now: now)   // a lock I just wrote is seen now, not a tick later
        observeChip(now: now)
        observeAuction(now: now)
        observeRace(now: now)
        observeFlags(now: now)
        observePaint(now: now)
        return state != before
    }

    /// `member` is out, and with `sweep` so are the players who are gone. A holder going out ends the round: the next
    /// one starts, or the game ends. Anyone else going out leaves the bomb and its fuse as they are.
    private mutating func putOut(_ member: String, now: Date, present: Set<String>, sweep: Bool = true) {
        guard var s = state, var b = s.bomb else { return }
        let t = now.timeIntervalSince1970
        var out = b.out
        if !out.contains(member) { out.append(member) }
        if sweep {
            for p in PlazaBomb.alive(s).sorted() where p != me && !present.contains(p) && !out.contains(p) { out.append(p) }
        }
        guard out != b.out else { return }
        holderAbsentSince = nil
        guard b.pass < PlazaGame.maxPass else {
            s.endedAt = t   // out of moves: nobody wins
            state = s
            return
        }
        b.out = out
        b.pass += 1
        s.bomb = b
        let alive = PlazaBomb.alive(s)
        if alive.count <= 1 {
            s.endedAt = t
            s.winner = alive.first
        } else if out.contains(b.holder) {
            b.from = nil
            b.passedAt = nil
            b.round += 1
            b.roundStartsAt = max(t + PlazaBomb.intermission, s.startsAt ?? t)
            b.holder = PlazaBomb.firstHolder(seed: s.seed, round: b.round, alive: alive)
            s.bomb = b
        }
        state = s
    }
}

// MARK: - 그림 퀴즈

/// The drawing quiz's engine. Every deadline runs on this Mac's own clock from the moment it learned of the phase, so Macs
/// whose clocks differ by a minute still agree on the turns. Only the drawer writes during a turn; the referee (the
/// smallest id playing besides the drawer) writes only when the drawer cannot.
extension PlazaGameEngine {
    private var isDrawGame: Bool { state?.kind == PlazaGameKind.draw.rawValue && state?.startsAt != nil }

    /// Who draws now. nil when no turn is running.
    var drawer: String? {
        guard isDrawGame, let s = state, s.endedAt == nil, let d = s.draw, d.order.indices.contains(d.turn) else { return nil }
        return d.order[d.turn]
    }

    /// I draw now, and I said yes to this game.
    var isDrawer: Bool { drawer == me && joined == state?.id }

    /// My word, on my machine only, while my turn runs.
    var myWord: String? {
        guard isDrawer, let secret, secret.game == state?.id, secret.turn == state?.draw?.turn else { return nil }
        return secret.word
    }

    func drawPhase(now: Date) -> PlazaDrawPhase? {
        guard isDrawGame, let s = state, let d = s.draw, let c = drawClock, c.game == s.id, PlazaGame.phase(s, now: now) != nil else { return nil }
        if s.endedAt != nil { return .over }
        let t = now.timeIntervalSince1970
        func left(_ since: Double?, _ length: TimeInterval) -> TimeInterval { max(0, length - (t - (since ?? t))) }
        if d.drawAt != nil { return .drawing(left: left(c.drawSeen, PlazaDraw.drawSeconds)) }
        if d.entryAt != nil { return .entry(left: left(c.entrySeen, PlazaDraw.wordSeconds)) }
        let intro = introLeft(d, c, t)
        if intro > 0 { return d.last == nil ? .countdown(left: intro) : .reveal(left: intro) }
        return .entry(left: PlazaDraw.wordSeconds)
    }

    /// What is left of the countdown (first turn) or of the last result's showing (later turns).
    private func introLeft(_ d: PlazaDrawState, _ c: DrawClock, _ t: Double) -> TimeInterval {
        d.last == nil ? PlazaGame.countdownSeconds - (t - (c.lockSeen ?? t)) : PlazaDraw.revealSeconds - (t - (c.turnSeen ?? t))
    }

    /// Remembers when this Mac first saw the lock, the turn, the entry and the drawing; forgets a word whose turn is over.
    fileprivate mutating func observeDraw(now: Date) {
        guard isDrawGame, let s = state, let d = s.draw else {
            drawClock = nil
            secret = nil
            return
        }
        let t = now.timeIntervalSince1970
        var c = drawClock?.game == s.id ? drawClock! : DrawClock(game: s.id)
        if c.lockSeen == nil { c.lockSeen = t }
        if c.turn != d.turn {
            c.turn = d.turn
            c.turnSeen = t
            c.drawerAbsentSince = nil
        }
        c.entrySeen = d.entryAt == nil ? nil : (c.entrySeen ?? t)
        c.drawSeen = d.drawAt == nil ? nil : (c.drawSeen ?? t)
        c.endSeen = s.endedAt == nil ? nil : (c.endSeen ?? t)
        if let w = d.last?.word { c.used.insert(w) }
        drawClock = c
        if let w = secret, w.game != s.id || w.turn != d.turn || s.endedAt != nil { secret = nil }
    }

    /// The ended quiz's ranking card is up: for `PlazaDraw.rankingSeconds` from when this Mac saw the end (its own clock, so a
    /// clock that runs behind shows it no longer), while the ended game is still held, and not after I closed it.
    func showsDrawRanking(now: Date) -> Bool {
        guard isDrawGame, let s = state, s.draw != nil, s.endedAt != nil, rankingClosed != s.id, phase(now: now) == .ended,
              let c = drawClock, c.game == s.id, let seen = c.endSeen else { return false }
        return now.timeIntervalSince1970 - seen < PlazaDraw.rankingSeconds
    }

    /// N on the ranking card. True when there was a card to close. Nothing shared is written.
    mutating func closeDrawRanking(now: Date) -> Bool {
        guard showsDrawRanking(now: now) else { return false }
        rankingClosed = state?.id
        return true
    }

    /// A chat line that arrived. Only the drawer's machine acts; true when the line ended the turn.
    mutating func guess(_ line: String, from sender: String, now: Date, playing: Set<String>) -> Bool {
        guard let word = myWord, let s = state, s.endedAt == nil, s.draw?.drawAt != nil, sender != me,
              playing.contains(sender), s.players.contains(sender), PlazaDraw.matches(line, word: word) else { return false }
        state = PlazaDraw.ended(s, word: word, solver: sender, playing: playing.intersection(s.players).union([me]),
                                at: now.timeIntervalSince1970)
        observeDraw(now: now)
        return true
    }

    /// I am drawing and the line holds my word: it must not be sent.
    func blocksOwnLine(_ line: String) -> Bool {
        myWord.map { PlazaDraw.contains(line, word: $0) } ?? false
    }

    /// A started game nobody plays is over (every kind: `PlazaDraw.abandonedAfter` governs them all): I am not playing it, I
    /// hear a teammate, and for `abandonedAfter` seconds on my own clock no player still in it has been playing. I forget it
    /// and remember its id; nothing shared is written. Players who are out do not count, mine or theirs: a bomb player who
    /// left keeps their yes, and two of them would hold a dead game up for each other.
    fileprivate mutating func dropAbandoned(now: Date, joins: Set<String>, hearing: Bool) -> Bool {
        guard let s = state, s.startsAt != nil, s.endedAt == nil, s.bomb != nil || s.draw != nil || s.berry != nil || s.chip != nil || s.auction != nil || s.race != nil || s.flags != nil || s.paint != nil || s.legacyChip != nil || s.legacyChip2 != nil || s.legacyRace != nil || s.legacyDraw != nil,
              case let alive = PlazaBomb.alive(s), !(joined == s.id && alive.contains(me)), hearing, joins.isDisjoint(with: alive) else {
            abandonedSince = nil
            return false
        }
        let t = now.timeIntervalSince1970
        let since = abandonedSince ?? t
        abandonedSince = since
        guard t - since >= PlazaDraw.abandonedAfter else { return false }
        abandoned[s.id] = s.opensAt
        state = nil
        abandonedSince = nil
        settle(now: now)
        return true
    }

    fileprivate mutating func tickDraw(now: Date, present: Set<String>, joins: Set<String>, connected: Bool, heard: Set<String>?) {
        // A state without its `draw` (an old app's relay) is passed on and never played or refereed.
        guard let s = state, s.endedAt == nil, let d = s.draw, d.order.indices.contains(d.turn), s.players.contains(me),
              joined == s.id, let c = drawClock else { return }
        let t = now.timeIntervalSince1970
        // Cut off from everyone I cannot tell who is still here: I write nothing, and after a while I step out myself.
        let others = Set(s.players).subtracting([me])
        let playing = joins.intersection(s.players).union([me])
        let heardAPlayer = heard.map { !$0.isDisjoint(with: others) } ?? true
        // With nobody else playing, the game ends only if I hear every other player (they are seen to have left); a player I do not
        // hear may be playing on, so then I know nothing and write nothing.
        let unheardWhileAlone = playing.count < PlazaGame.minPlayers && !(heard.map { others.isSubset(of: $0) } ?? true)
        guard connected, heardAPlayer, !unheardWhileAlone else {
            lackSince = nil
            drawClock?.drawerAbsentSince = nil
            let since = isolatedSince ?? t
            isolatedSince = since
            if t - since >= PlazaGame.isolationLimit {
                lostConnection = s.id
                lostWithTeammates = connected && heard?.isEmpty != true
                joined = nil
            }
            return
        }
        isolatedSince = nil
        let who = d.order[d.turn]
        // The others are heard but not playing (they left the game, or only their hello has arrived): the turn waits.
        // Once that has lasted the grace, the one left ends the game now. It is the drawer or the referee, so it may write.
        if playing.count < PlazaGame.minPlayers {
            let since = lackSince ?? t
            lackSince = since
            if t - since >= PlazaBomb.absenceGrace {
                // A word picked for a turn that never reached drawing is not published.
                state = PlazaDraw.ended(s, word: d.drawAt != nil ? myWord : nil, solver: nil, playing: playing, at: t)
                lackSince = nil
                observeDraw(now: now)
            }
            return
        }
        lackSince = nil
        if who == me {
            if d.drawAt == nil {
                // The word is picked as the turn comes, so I can read it during the intro; drawing opens the moment the intro is over.
                if myWord == nil {
                    let word = drawWord(c.used)
                    secret = DrawSecret(game: s.id, turn: d.turn, word: word)
                    drawClock?.used.insert(word)
                }
                if introLeft(d, c, t) <= 0 {
                    var next = s
                    if d.entryAt == nil, let opened = PlazaDraw.opened(next, by: me, at: t) { next = opened }
                    if let set = PlazaDraw.wordSet(next, by: me, at: t) { state = set }
                }
            } else if let word = myWord {
                let elapsed = t - (c.drawSeen ?? t)
                if elapsed >= PlazaDraw.drawSeconds {
                    state = PlazaDraw.ended(s, word: word, solver: nil, playing: playing, at: t)
                } else {
                    let hints = PlazaDraw.hints(elapsed: elapsed, word: word)
                    if let next = PlazaDraw.hinted(s, by: me, letters: hints.letters, initials: hints.initials) { state = next }
                }
            }
        } else if playing.subtracting([who]).min() == me {
            if present.contains(who), playing.contains(who) {
                drawClock?.drawerAbsentSince = nil
            } else if drawClock?.drawerAbsentSince == nil {
                drawClock?.drawerAbsentSince = t
            }
            let absent = drawClock?.drawerAbsentSince.map { t - $0 >= PlazaBomb.absenceGrace } ?? false
            let turnTooLong = t - (c.turnSeen ?? t) >= PlazaDraw.revealSeconds + PlazaDraw.wordSeconds + PlazaDraw.drawSeconds + PlazaDraw.refereeSlack
            if absent || turnTooLong { state = PlazaDraw.ended(s, word: nil, solver: nil, playing: playing, at: t) }
        } else {
            drawClock?.drawerAbsentSince = nil
        }
        observeDraw(now: now)
    }
}

// MARK: - 열매 다섯

/// Berry five's engine. The dealer (the host while it plays, else the smallest id playing once the host has been out for
/// `absenceGrace`) is the only writer: it flips on its own clock and judges the bells that ride each player's presence. A bell
/// carries a reaction time its sender measured on its own monotonic clock, so no two machines' clocks are ever compared.
extension PlazaGameEngine {
    private var isBerryGame: Bool { state?.kind == PlazaGameKind.berry.rawValue && state?.startsAt != nil && state?.berry != nil }

    /// A local timer reaches its length (a hair of slack for float sums of wall-clock times).
    private static func reached(_ since: Double?, _ length: TimeInterval, _ t: Double) -> Bool {
        since.map { t - $0 >= length - 1e-5 } ?? false
    }

    func berryPhase(now: Date) -> PlazaBerryPhase? {
        guard isBerryGame, let s = state, let c = berryLocal, c.game == s.id, PlazaGame.phase(s, now: now) != nil else { return nil }
        if s.endedAt != nil { return .over }
        let left = PlazaGame.countdownSeconds - (now.timeIntervalSince1970 - (c.lockSeen ?? now.timeIntervalSince1970))
        return left > 0 ? .countdown(left: left) : .playing
    }

    /// Who deals, as this machine saw it at the last tick.
    var berryDealer: String? { berryLocal?.dealer }

    /// `playing` at the last tick.
    var berryPlaying: Set<String> { berryLocal?.playing ?? [] }

    /// My last bell for this game; my presence carries it.
    var berryBell: PlazaBerryBell? { berryLocal?.bell }

    /// My wrong bell's second is running.
    func berryLocked(uptime: TimeInterval) -> Bool { uptime < (berryLocal?.lockedUntil ?? -.infinity) }

    /// Remembers when this machine first saw the lock, each flip and each clear; forgets everything of another game.
    fileprivate mutating func observeBerry(now: Date) {
        guard isBerryGame, let s = state, let b = s.berry else {
            berryLocal = nil
            return
        }
        var c = berryLocal?.game == s.id ? berryLocal! : PlazaBerryLocal(game: s.id)
        c.observe(flips: b.flips.count, clears: b.clears.count, at: now.timeIntervalSince1970)
        berryLocal = c
    }

    /// The table now in `state` is on my screen from `uptime` (my monotonic clock); nil while my plaza is hidden.
    mutating func berrySeen(at uptime: TimeInterval?) {
        guard isBerryGame, let s = state, berryLocal?.game == s.id else { return }
        guard let uptime else {
            berryLocal?.shown = [:]
            berryLocal?.visible = false
            return
        }
        let fives = PlazaBerry.fives(PlazaBerry.table(s))
        var shown = berryLocal?.shown.filter { fives.contains($0.key) } ?? [:]
        for berry in fives where shown[berry] == nil { shown[berry] = uptime }
        berryLocal?.shown = shown
        berryLocal?.visible = true
    }

    /// Space or a press on the bell.
    mutating func ringBerry(now: Date, uptime: TimeInterval) -> PlazaBerryRing {
        guard berryPhase(now: now) == .playing, let s = state, let b = s.berry, let c = berryLocal, c.visible,
              s.players.contains(me), joined == s.id, uptime >= c.lockedUntil else { return .ignored }
        let table = PlazaBerry.table(s)
        guard table.contains(where: { $0 != nil }) else { return .ignored }
        // My right bell is still waiting for its verdict: another one would only be the same ring twice.
        if let last = c.bell, last.right, last.game == s.id, last.clears == b.clears.count { return .ignored }
        let fives = PlazaBerry.fives(table)
        let ring: PlazaBerryRing = fives.isEmpty ? .wrong : .right
        var ms = 0
        if ring == .right {
            guard let first = fives.compactMap({ c.shown[$0] }).min() else { return .ignored }
            ms = min(max(0, Int(((uptime - first) * 1000).rounded())), PlazaBerry.maxReactionMS)
        }
        berryLocal?.serial += 1
        berryLocal?.bell = PlazaBerryBell(game: s.id, clears: b.clears.count, flip: b.flips.count, ms: ms, right: ring == .right,
                                          serial: c.serial + 1)
        if ring == .wrong { berryLocal?.lockedUntil = uptime + PlazaBerry.lockoutSeconds }
        return ring
    }

    /// The dealer: the host while it plays or has been gone less than `PlazaBomb.absenceGrace`, else the first of the players by id.
    fileprivate static func dealer(host: String, playing: Set<String>, hostAbsentSince: Double?, at t: Double) -> String? {
        let hostHolds = playing.contains(host) || !reached(hostAbsentSince, PlazaBomb.absenceGrace, t)
        return hostHolds ? host : playing.min()
    }

    /// True: write nothing this tick. Cut off from everyone I cannot tell who is still here: after `isolationLimit` I step out myself.
    fileprivate mutating func isolated(_ s: PlazaGameState, playing: Set<String>, connected: Bool, heard: Set<String>?, at t: Double) -> Bool {
        let others = Set(s.players).subtracting([me])
        let heardAPlayer = heard.map { !$0.isDisjoint(with: others) } ?? true
        let unheardWhileAlone = playing.count < PlazaGame.minPlayers && !(heard.map { others.isSubset(of: $0) } ?? true)
        guard connected, heardAPlayer, !unheardWhileAlone else {
            let since = isolatedSince ?? t
            isolatedSince = since
            if t - since >= PlazaGame.isolationLimit {
                lostConnection = s.id
                lostWithTeammates = connected && heard?.isEmpty != true
                joined = nil
            }
            return true
        }
        isolatedSince = nil
        return false
    }

    fileprivate mutating func tickBerry(now: Date, joins: Set<String>, connected: Bool, heard: Set<String>?, bells: [String: PlazaBerryBell]) {
        guard let s = state, let b = s.berry, var c = berryLocal, c.game == s.id else { return }
        let t = now.timeIntervalSince1970
        let playing = joins.intersection(s.players).union(joined == s.id && s.players.contains(me) ? [me] : [])
        c.playing = playing
        berryLocal = c
        guard s.endedAt == nil, s.players.contains(me), joined == s.id else { return }
        // Cut off from everyone I cannot tell who is still here: I write nothing, and after a while I step out myself.
        guard !isolated(s, playing: playing, connected: connected, heard: heard, at: t) else {
            berryLocal?.lackSince = nil
            berryLocal?.hostAbsentSince = nil
            berryLocal?.dealer = nil
            berryLocal?.windowSeen = nil
            return
        }
        c.hostAbsentSince = playing.contains(s.host) ? nil : (c.hostAbsentSince ?? t)
        c.lackSince = playing.count < PlazaGame.minPlayers ? (c.lackSince ?? t) : nil
        c.dealer = Self.dealer(host: s.host, playing: playing, hostAbsentSince: c.hostAbsentSince, at: t)
        berryLocal = c
        // A window opened under an earlier turn as dealer must not outlive it.
        if c.dealer != me { berryLocal?.windowSeen = nil }
        guard c.dealer == me else { return }

        if Self.reached(c.lackSince, PlazaBomb.absenceGrace, t) {
            state = PlazaBerry.ended(s, at: t)
            observeBerry(now: now)
            return
        }
        // Every bell I know of: the others' (from their presences) and mine. Only those of players count.
        var all = bells.filter { $0.key != me && playing.contains($0.key) && $0.value.game == s.id }
        if let mine = c.bell { all[me] = mine }
        let seats = Dictionary(uniqueKeysWithValues: s.players.enumerated().map { ($1, $0) })
        var cur = s
        // A wrong bell costs its point at once, once per serial; flipping goes on.
        for id in all.keys.sorted() where all[id]!.right == false {
            if let seat = seats[id], PlazaBerry.isValidWrong(all[id]!, seat: seat, in: cur),
               let next = PlazaBerry.penalized(cur, seat: seat, bell: all[id]!) { cur = next }
        }
        let right = all.filter { PlazaBerry.isValidRight($0.value, in: cur) }
        if right.isEmpty { berryLocal?.windowSeen = nil } else if berryLocal?.windowSeen == nil { berryLocal?.windowSeen = t }
        if !right.isEmpty {
            if Self.reached(berryLocal?.windowSeen, PlazaBerry.judgeSeconds, t) {
                let win = right.min { ($0.value.ms, $0.key) < ($1.value.ms, $1.key) }!
                let seatSet = Set(playing.compactMap { seats[$0] })
                cur = PlazaBerry.cleared(cur, seat: seats[win.key]!, bell: win.value, playing: seatSet, at: t) ?? cur
                berryLocal?.windowSeen = nil
            }
            state = cur
            observeBerry(now: now)
            return
        }
        c = berryLocal ?? c
        let cb = cur.berry ?? b
        let seatSet = Set(playing.compactMap { seats[$0] })
        let next = PlazaBerry.nextSeat(cur, playing: seatSet)
        let sinceClear = cb.clears.isEmpty || Self.reached(c.clearSeen, PlazaBerry.restSeconds, t)
        let due = cb.flips.isEmpty ? Self.reached(c.lockSeen, PlazaGame.countdownSeconds, t) : Self.reached(c.flipSeen, PlazaBerry.flipSeconds, t)
        if let seat = next {
            if sinceClear, due { cur = PlazaBerry.flipped(cur, seat: seat, at: t) ?? cur }
        } else if Self.reached(c.flipSeen, PlazaBerry.endWait, t) {
            cur = PlazaBerry.ended(cur, at: t)
        }
        state = cur
        observeBerry(now: now)
    }
}

// MARK: - 칩 넘기기

/// Chip pass's engine, built like berry five's. The dealer (the host while it plays, else the smallest id playing once the host has been
/// out for `absenceGrace`) is the only writer. It measures only its own intervals: a turn runs `turnSeconds` from when this machine
/// first saw the step (or the rest after a take, or the end of the countdown), so no timestamp from another machine is compared.
/// A choice rides its sender's presence with the step its screen showed, and the dealer applies it only to that step.
extension PlazaGameEngine {
    private var isChipGame: Bool { state?.kind == PlazaGameKind.chip.rawValue && state?.startsAt != nil && state?.chip != nil }

    func chipPhase(now: Date) -> PlazaChipPhase? {
        guard isChipGame, let s = state, let c = chipLocal, c.game == s.id, PlazaGame.phase(s, now: now) != nil else { return nil }
        if s.endedAt != nil { return .over }
        let t = now.timeIntervalSince1970
        let left = PlazaGame.countdownSeconds - (t - (c.lockSeen ?? t))
        return left > 1e-5 ? .countdown(left: left) : .playing
    }

    /// Who deals, as this machine saw it at the last tick.
    var chipDealer: String? { chipLocal?.dealer }

    /// `playing` at the last tick.
    var chipPlaying: Set<String> { chipLocal?.playing ?? [] }

    /// My last choice for this game; my presence carries it.
    var chipChoice: PlazaChipChoice? { chipLocal?.choice }

    /// Seconds left of the turn on my clock: `turnSeconds` during a rest; nil outside a running turn.
    func chipTurnLeft(now: Date) -> TimeInterval? {
        guard chipPhase(now: now) == .playing, let start = chipLocal?.turnStart else { return nil }
        return max(0, PlazaChip.turnSeconds - max(0, now.timeIntervalSince1970 - start))
    }

    /// Whether the turn on screen has started on this machine's own clock: the countdown is over and the rest after a take is spent. The screen
    /// shows my buttons, and the bar, only then (`chooseChip` ignores a key before it).
    func chipTurnStarted(now: Date) -> Bool {
        guard chipPhase(now: now) == .playing, let start = chipLocal?.turnStart else { return false }
        return now.timeIntervalSince1970 >= start - 1e-5
    }

    /// Remembers when this machine first saw the lock, each step and each take; forgets everything of another game.
    fileprivate mutating func observeChip(now: Date) {
        guard isChipGame, let s = state, let chip = s.chip else {
            chipLocal = nil
            return
        }
        var c = chipLocal?.game == s.id ? chipLocal! : PlazaChipLocal(game: s.id)
        c.observe(step: chip.step, takes: chip.takers.count, at: now.timeIntervalSince1970)
        chipLocal = c
    }

    /// Right (`take`) or Left on my turn. `back`: I am away and the key only returns me. Nothing happens in the countdown, after the end,
    /// in my rest after a take, off my turn, for a pass without chips, or twice for one step (the second press may be meant for a
    /// card my screen has not shown yet).
    mutating func chooseChip(take: Bool, now: Date) -> PlazaChipAnswer {
        guard chipPhase(now: now) == .playing, let s = state, s.endedAt == nil, let chip = s.chip, var c = chipLocal, c.game == s.id,
              joined == s.id, let seat = s.players.firstIndex(of: me), chip.chips.indices.contains(seat) else { return .ignored }
        let t = now.timeIntervalSince1970
        if let rest = c.restUntil, t < rest - 1e-5 { return .ignored }
        if let last = c.choice, last.game == s.id, last.step == chip.step { return .ignored }
        let away = chip.timeouts[seat] >= PlazaChip.awayAfter
        if !away, chip.turn != seat || (!take && chip.chips[seat] == 0) { return .ignored }
        c.serial += 1
        c.choice = PlazaChipChoice(game: s.id, step: chip.step, take: take, serial: c.serial)
        chipLocal = c
        return away ? .back : .sent
    }

    fileprivate mutating func tickChip(now: Date, joins: Set<String>, connected: Bool, heard: Set<String>?, choices: [String: PlazaChipChoice]) {
        // A state without its `chip` (an old app's relay) is passed on and never played or dealt.
        guard let s = state, s.chip != nil, var c = chipLocal, c.game == s.id else { return }
        let t = now.timeIntervalSince1970
        let playing = joins.intersection(s.players).union(joined == s.id && s.players.contains(me) ? [me] : [])
        c.playing = playing
        chipLocal = c
        guard s.endedAt == nil, s.players.contains(me), joined == s.id else { return }
        // Cut off from everyone I cannot tell who is still here: I write nothing, and after a while I step out myself.
        guard !isolated(s, playing: playing, connected: connected, heard: heard, at: t) else {
            chipLocal?.lackSince = nil
            chipLocal?.hostAbsentSince = nil
            chipLocal?.dealer = nil
            return
        }
        let seats = Dictionary(uniqueKeysWithValues: s.players.enumerated().map { ($1, $0) })
        let seatSet = Set(playing.compactMap { seats[$0] })
        let running = chipPhase(now: now) == .playing
        c.hostAbsentSince = playing.contains(s.host) ? nil : (c.hostAbsentSince ?? t)
        c.lackSince = running && PlazaChip.active(s.chip!, playing: seatSet).count < 2 ? (c.lackSince ?? t) : nil
        c.dealer = Self.dealer(host: s.host, playing: playing, hostAbsentSince: c.hostAbsentSince, at: t)
        chipLocal = c
        guard c.dealer == me, running, let lockSeen = c.lockSeen else { return }

        func commit(_ next: PlazaGameState) {
            state = next
            observeChip(now: now)
        }
        // The cap runs from the end of the countdown on my own clock; the card and its chips then belong to nobody.
        if Self.reached(c.lackSince, PlazaBomb.absenceGrace, t) || Self.reached(lockSeen + PlazaGame.countdownSeconds, PlazaChip.maxPlaySeconds, t) {
            commit(PlazaChip.ended(s, playing: seatSet, at: t))
            return
        }
        // Every choice I know of: the others' (from their presences) and mine. Only those of players count.
        var all = choices.filter { $0.key != me && playing.contains($0.key) }
        if let mine = c.choice { all[me] = mine }
        all = all.filter { $0.value.game == s.id }
        var cur = s
        // An away seat's key returns it, when it was pressed looking at the present state: an older key (dropped, and still in the
        // presence) must not cancel the away it did not see coming.
        for id in all.keys.sorted() where all[id]!.step == s.chip?.step {
            if let seat = seats[id], playing.contains(id), let next = PlazaChip.returned(cur, seat: seat, serial: all[id]!.serial, playing: seatSet, at: t) { cur = next }
        }
        if let next = PlazaChip.skipped(cur, playing: seatSet, at: t) {
            commit(next)
            return
        }
        guard let turn = cur.chip?.turn, let start = chipLocal?.turnStart else {
            if cur != s { commit(cur) }
            return
        }
        // The holder's choice, for the step it saw (the step as this tick found it: a return does not change the card or the turn).
        if let choice = all[s.players[turn]], choice.step == s.chip?.step, t >= start - 1e-5,
           let next = choice.take ? PlazaChip.took(cur, seat: turn, serial: choice.serial, playing: seatSet, at: t)
                                  : PlazaChip.passed(cur, seat: turn, serial: choice.serial, playing: seatSet, at: t) {
            commit(next)
            return
        }
        let broke = cur.chip?.chips[turn] == 0
        if broke, Self.reached(start, PlazaChip.forcedTakeSeconds, t), let next = PlazaChip.took(cur, seat: turn, serial: nil, playing: seatSet, at: t) {
            commit(next)
            return
        }
        if !broke, Self.reached(start, PlazaChip.turnSeconds, t), let next = PlazaChip.timedOut(cur, playing: seatSet, at: t) {
            commit(next)
            return
        }
        if cur != s { commit(cur) }
    }
}

// MARK: - 숫자 경매

/// The number auction's engine, built like chip pass's. The dealer (the host while it plays, else the smallest id playing once the host has been out
/// for `absenceGrace`) is the only writer. It measures only its own intervals: a pick runs `pickSeconds` from the end of the countdown or of the
/// reveal scene, both counted from when this machine first saw that count of rows. A bid rides its sender's presence with the round its screen
/// showed, and the dealer plays it only in that round; the others never see it until the dealer writes the reveal.
extension PlazaGameEngine {
    private var isAuctionGame: Bool { state?.kind == PlazaGameKind.auction.rawValue && state?.startsAt != nil && state?.auction != nil }

    func auctionPhase(now: Date) -> PlazaAuctionPhase? {
        guard isAuctionGame, let s = state, let a = s.auction, let c = auctionLocal, c.game == s.id, PlazaGame.phase(s, now: now) != nil else { return nil }
        let t = now.timeIntervalSince1970
        if s.endedAt != nil {
            // The last reveal shows before the result when the end came with it (not when the game was cut short).
            if a.rows.count >= PlazaAuction.rounds(players: s.players.count), let seen = c.roundSeen {
                let left = PlazaAuction.revealSeconds - (t - seen)
                if left > 1e-5 { return .reveal(left: left) }
            }
            return .over
        }
        guard let start = c.pickStart else { return nil }
        let left = start - t
        if left > 1e-5 { return c.revealed == 0 ? .countdown(left: left) : .reveal(left: left) }
        return .picking
    }

    /// Who deals, as this machine saw it at the last tick.
    var auctionDealer: String? { auctionLocal?.dealer }

    /// `playing` at the last tick.
    var auctionPlaying: Set<String> { auctionLocal?.playing ?? [] }

    /// My last bid for this game; my presence carries it.
    var auctionBid: PlazaAuctionBid? { auctionLocal?.bid }

    /// Seconds left of the pick on my clock; nil outside picking.
    func auctionPickLeft(now: Date) -> TimeInterval? {
        guard auctionPhase(now: now) == .picking, let start = auctionLocal?.pickStart else { return nil }
        return min(PlazaAuction.pickSeconds, max(0, PlazaAuction.pickSeconds - (now.timeIntervalSince1970 - start)))
    }

    /// Remembers when this machine first saw the lock and each count of revealed rows; forgets everything of another game.
    fileprivate mutating func observeAuction(now: Date) {
        guard isAuctionGame, let s = state, let a = s.auction else {
            auctionLocal = nil
            return
        }
        var c = auctionLocal?.game == s.id ? auctionLocal! : PlazaAuctionLocal(game: s.id)
        c.observe(rows: a.rows.count, at: now.timeIntervalSince1970)
        auctionLocal = c
    }

    /// A card key during my pick. Nothing happens outside it, for a card I do not hold, or after a card for this round (the second press may be
    /// meant for a hand my screen has not shown yet). `back`: I am away and the key only returns me.
    mutating func bidAuction(card: Int, now: Date) -> PlazaAuctionAnswer {
        guard auctionPhase(now: now) == .picking, let s = state, s.endedAt == nil, let a = s.auction, var c = auctionLocal, c.game == s.id,
              joined == s.id, let seat = s.players.firstIndex(of: me), a.timeouts.indices.contains(seat) else { return .ignored }
        if let last = c.bid, last.game == s.id, last.round == a.rows.count, last.card != 0 { return .ignored }
        let away = a.timeouts[seat] >= PlazaAuction.awayAfter
        if !away, !PlazaAuction.hand(s, seat: seat).contains(card) { return .ignored }
        c.bid = PlazaAuctionBid(game: s.id, round: a.rows.count, card: away ? 0 : card)
        auctionLocal = c
        return away ? .back : .sent
    }

    fileprivate mutating func tickAuction(now: Date, joins: Set<String>, connected: Bool, heard: Set<String>?, bids: [String: PlazaAuctionBid]) {
        // A state without its `auction` (an old app's relay) is passed on and never played or dealt.
        guard let s = state, let a = s.auction, var c = auctionLocal, c.game == s.id else { return }
        let t = now.timeIntervalSince1970
        let playing = joins.intersection(s.players).union(joined == s.id && s.players.contains(me) ? [me] : [])
        c.playing = playing
        auctionLocal = c
        guard s.endedAt == nil, s.players.contains(me), joined == s.id else { return }
        // Cut off from everyone I cannot tell who is still here: I write nothing, and after a while I step out myself.
        guard !isolated(s, playing: playing, connected: connected, heard: heard, at: t) else {
            auctionLocal?.lackSince = nil
            auctionLocal?.hostAbsentSince = nil
            auctionLocal?.dealer = nil
            return
        }
        let seats = Dictionary(uniqueKeysWithValues: s.players.enumerated().map { ($1, $0) })
        let seatSet = Set(playing.compactMap { seats[$0] })
        let running: Bool
        switch auctionPhase(now: now) {
        case .picking?, .reveal?: running = true
        default: running = false
        }
        c.hostAbsentSince = playing.contains(s.host) ? nil : (c.hostAbsentSince ?? t)
        c.lackSince = running && PlazaAuction.active(a, playing: seatSet).count < 2 ? (c.lackSince ?? t) : nil
        c.dealer = Self.dealer(host: s.host, playing: playing, hostAbsentSince: c.hostAbsentSince, at: t)
        auctionLocal = c
        guard c.dealer == me, running, let start = c.pickStart else { return }

        func commit(_ next: PlazaGameState) {
            state = next
            observeAuction(now: now)
        }
        if Self.reached(c.lackSince, PlazaBomb.absenceGrace, t) {
            commit(PlazaAuction.ended(s, playing: seatSet, at: t))
            return
        }
        // Every bid I know of for this round: the others' (from their presences) and mine. Only those of players count.
        var all = bids.filter { $0.key != me && playing.contains($0.key) }
        if let mine = c.bid { all[me] = mine }
        all = all.filter { $0.value.game == s.id && $0.value.round == a.rows.count }
        var cur = s
        // An away seat's bid for this round returns it, whatever the card.
        for id in all.keys.sorted() {
            if let seat = seats[id], let next = PlazaAuction.returned(cur, seat: seat) { cur = next }
        }
        guard t >= start - 1e-5, let curAuction = cur.auction else {
            if cur != s { commit(cur) }
            return
        }
        var cards: [Int: Int] = [:]
        for (id, bid) in all {
            if let seat = seats[id], PlazaAuction.hand(cur, seat: seat).contains(bid.card) { cards[seat] = bid.card }
        }
        let waited = PlazaAuction.active(curAuction, playing: seatSet)
        let everyone = !waited.isEmpty && waited.allSatisfy { cards[$0] != nil }
        if everyone || Self.reached(start, PlazaAuction.pickSeconds, t), let next = PlazaAuction.revealed(cur, bids: cards, playing: seatSet, at: t) {
            commit(next)
            return
        }
        if cur != s { commit(cur) }
    }
}

// MARK: - 장애물 달리기

/// The obstacle race's engine, built like the number auction's. The dealer (the host while it plays, else the smallest id playing once the host has
/// been out for `absenceGrace`) is the only writer. It measures only its own intervals: the round starts after the countdown, counted from when
/// this machine first saw the lock; the 25 s after the first finish are counted from the dealer's own sight of it. A run rides its sender's presence with its game and round, and the dealer counts it only in that round.
extension PlazaGameEngine {
    private var isRaceGame: Bool { state?.kind == PlazaGameKind.race.rawValue && state?.startsAt != nil && state?.race != nil }

    func racePhase(now: Date) -> PlazaRacePhase? {
        guard isRaceGame, let s = state, let c = raceLocal, c.game == s.id, PlazaGame.phase(s, now: now) != nil,
              let start = c.runStart, let scored = c.scored else { return nil }
        if s.endedAt != nil { return .over }
        let t = now.timeIntervalSince1970
        return t < start - 1e-5 ? .countdown(round: scored + 1, left: start - t) : .running(round: scored + 1)
    }

    /// The start of the round in play on my clock; nil when over or not known.
    func raceRunStart(now: Date) -> Date? {
        guard let phase = racePhase(now: now), phase != .over, let start = raceLocal?.runStart else { return nil }
        return Date(timeIntervalSince1970: start)
    }

    /// Who deals, as this machine saw it at the last tick.
    var raceDealer: String? { raceLocal?.dealer }

    /// `playing` at the last tick.
    var racePlaying: Set<String> { raceLocal?.playing ?? [] }

    /// My last run for this game; my presence carries it. Only while I play.
    var raceRun: PlazaRaceRun? {
        guard isRaceGame, let s = state, s.endedAt == nil, joined == s.id, s.players.contains(me), raceLocal?.game == s.id else { return nil }
        return raceLocal?.run
    }

    /// Keeps my run only for this game and the round in play, and only while I play; anything else clears it.
    mutating func setRaceRun(_ run: PlazaRaceRun?) {
        guard isRaceGame, let s = state, s.endedAt == nil, let r = s.race, joined == s.id, s.players.contains(me), raceLocal?.game == s.id,
              let run, run.game == s.id, run.round == r.marks.count + 1 else {
            raceLocal?.run = nil
            return
        }
        raceLocal?.run = run
    }

    /// Remembers when this machine first saw the lock, each count of scored rounds and the end; forgets everything of another game.
    fileprivate mutating func observeRace(now: Date) {
        guard isRaceGame, let s = state, let r = s.race else {
            raceLocal = nil
            return
        }
        var c = raceLocal?.game == s.id ? raceLocal! : PlazaRaceLocal(game: s.id)
        c.observe(scored: r.marks.count, ended: s.endedAt != nil, at: now.timeIntervalSince1970)
        raceLocal = c
    }

    fileprivate mutating func tickRace(now: Date, joins: Set<String>, connected: Bool, heard: Set<String>?, runs: [String: PlazaRaceRun]) {
        // A state without its `race` (an old app's relay) is passed on and never played or dealt.
        guard let s = state, let r = s.race, var c = raceLocal, c.game == s.id else { return }
        let t = now.timeIntervalSince1970
        let playing = joins.intersection(s.players).union(joined == s.id && s.players.contains(me) ? [me] : [])
        c.playing = playing
        raceLocal = c
        guard s.endedAt == nil, s.players.contains(me), joined == s.id else { return }
        // Cut off from everyone I cannot tell who is still here: I write nothing, and after a while I step out myself.
        guard !isolated(s, playing: playing, connected: connected, heard: heard, at: t) else {
            raceLocal?.lackSince = nil
            raceLocal?.hostAbsentSince = nil
            raceLocal?.dealer = nil
            return
        }
        let seats = Dictionary(uniqueKeysWithValues: s.players.enumerated().map { ($1, $0) })
        let seatSet = Set(playing.compactMap { seats[$0] })
        let phase = racePhase(now: now)
        c.hostAbsentSince = playing.contains(s.host) ? nil : (c.hostAbsentSince ?? t)
        c.lackSince = phase != nil && phase != .over && seatSet.count < 2 ? (c.lackSince ?? t) : nil
        c.dealer = Self.dealer(host: s.host, playing: playing, hostAbsentSince: c.hostAbsentSince, at: t)
        raceLocal = c
        // Every run I know of for a round of this game: the others' (from their presences) and mine. Only those of players count.
        func runsOf(round: Int) -> [String: PlazaRaceRun] {
            var all = runs.filter { $0.key != me && playing.contains($0.key) }
            if let mine = c.run { all[me] = mine }
            return all.compactMapValues { PlazaRaceRun.accepted($0) }.filter { $0.value.game == s.id && $0.value.round == round }
        }
        // Each PC stamps the first finish it sees, the dealer or not, so a hand-off does not restart the 25 s (R13).
        if case let .running(round)? = phase, round == r.marks.count + 1, c.runStart != nil,
           raceLocal?.finishSeen == nil, runsOf(round: round).values.contains(where: { $0.finishMs != nil }) { raceLocal?.finishSeen = t }
        guard c.dealer == me, let phase, phase != .over else { return }
        func commit(_ next: PlazaGameState) {
            state = next
            observeRace(now: now)
        }
        if Self.reached(c.lackSince, PlazaBomb.absenceGrace, t) {
            commit(PlazaRace.ended(s, playing: seatSet, at: t))
            return
        }
        guard case let .running(round) = phase, round == r.marks.count + 1, let start = c.runStart else { return }
        let byId = runsOf(round: round)
        let waited = seatSet
        let everyone = !waited.isEmpty && waited.allSatisfy { seat in byId[s.players[seat]]?.finishMs != nil }
        guard everyone || Self.reached(raceLocal?.finishSeen, PlazaRace.afterFirstFinish, t) || Self.reached(start, PlazaRace.roundSeconds, t) else { return }
        let marks: [PlazaRaceMark?] = s.players.indices.map { seat in
            guard seatSet.contains(seat) else { return nil }
            let run = byId[s.players[seat]]
            return PlazaRaceMark(ms: run?.finishMs, row: run?.tile.y ?? PlazaRace.maxRows - 1)
        }
        if let next = PlazaRace.scored(s, marks: marks, playing: seatSet, at: t) { commit(next) }
    }
}

// MARK: - 청기백기

/// The flag game's engine. Each player's own PC judges its play and reports it on its presence; this engine only reads those reports. The dealer (the
/// host while it plays, else the smallest id playing once the host has been out for `absenceGrace`) is the only writer, and writes once: the end.
/// A seat not heard from yet is neither in nor out, so the end waits for it. A seat that has not played for `absenceGrace` has left, for good.
extension PlazaGameEngine {
    private var isFlagGame: Bool { state?.kind == PlazaGameKind.flags.rawValue && state?.startsAt != nil && state?.flags != nil }

    /// My first sight of the lock, on my clock.
    var flagLockSeen: Date? {
        guard isFlagGame, let s = state, let c = flagLocal, c.game == s.id else { return nil }
        return c.lockSeen.map { Date(timeIntervalSince1970: $0) }
    }

    /// This engine held the game while it recruited, so its own 3-2-1 can be taken from the lock.
    var flagWatchable: Bool {
        guard isFlagGame, let s = state, let c = flagLocal, c.game == s.id else { return false }
        return c.watchable
    }

    /// Who deals, as this machine saw it at the last tick.
    var flagDealer: String? { flagLocal?.dealer }

    /// The seats that left, in seat order.
    var flagLeft: [String] {
        guard let s = state, let c = flagLocal, c.game == s.id else { return [] }
        return s.players.filter { c.left.contains($0) }
    }

    /// Each seat's last standing this machine heard for this game.
    var flagHeard: [String: PlazaFlagStanding] {
        guard let s = state, let c = flagLocal, c.game == s.id else { return [:] }
        return c.heard
    }

    /// My report of this game; my presence carries it. Only while I play.
    var flagReport: PlazaFlagReport? {
        guard isFlagGame, let s = state, s.endedAt == nil, joined == s.id, s.players.contains(me), flagLocal?.game == s.id else { return nil }
        return flagLocal?.report
    }

    /// Keeps my report only for this game, and only while I play it; anything else clears it.
    mutating func setFlagReport(_ r: PlazaFlagReport?) {
        guard isFlagGame, let s = state, s.endedAt == nil, joined == s.id, s.players.contains(me), flagLocal?.game == s.id,
              let r, r.game == s.id else {
            flagLocal?.report = nil
            return
        }
        flagLocal?.report = r
    }

    /// Remembers when this machine first saw the lock, and whether it held the game while it recruited; forgets everything of another game.
    fileprivate mutating func observeFlags(now: Date) {
        guard isFlagGame, let s = state else {
            flagLocal = nil
            return
        }
        guard flagLocal?.game != s.id else { return }
        var c = PlazaFlagLocal(game: s.id)
        c.lockSeen = now.timeIntervalSince1970
        c.watchable = recruitingSeen == s.id
        flagLocal = c
    }

    fileprivate mutating func tickFlags(now: Date, joins: Set<String>, connected: Bool, heard: Set<String>?, flags: [String: PlazaFlagReport]) {
        // A state without its `flags` (an old app's relay) is passed on and never played or dealt.
        guard let s = state, s.flags != nil, var c = flagLocal, c.game == s.id, s.endedAt == nil, s.players.contains(me), joined == s.id else { return }
        let t = now.timeIntervalSince1970
        let playing = joins.intersection(s.players).union([me])
        c.playing = playing
        // Cut off from everyone I cannot tell who is still here: I write nothing, and after a while I step out myself.
        guard !isolated(s, playing: playing, connected: connected, heard: heard, at: t) else {
            c.hostAbsentSince = nil
            c.dealer = nil
            flagLocal = c
            return
        }
        c.hostAbsentSince = playing.contains(s.host) ? nil : (c.hostAbsentSince ?? t)
        c.dealer = Self.dealer(host: s.host, playing: playing, hostAbsentSince: c.hostAbsentSince, at: t)
        // Every player PC tracks who left and what each seat reported, so a hand-off loses nothing.
        for id in s.players {
            if playing.contains(id) {
                c.absentSince[id] = nil
                let report = id == me ? c.report : PlazaFlagReport.accepted(flags[id])
                if let report, report.game == s.id { c.hear(id, report.standing) }
            } else {
                c.absentSince[id] = c.absentSince[id] ?? t
                if Self.reached(c.absentSince[id], PlazaBomb.absenceGrace, t) { c.left.insert(id) }
            }
        }
        flagLocal = c
        guard c.dealer == me else { return }
        let seats = s.players.map { id -> PlazaFlagEnd.Seat in
            guard c.left.contains(id) else { return PlazaFlagEnd.Seat(id: id, standing: c.heard[id]) }
            let known = c.heard[id] ?? PlazaFlagStanding(passed: 0, out: false)
            return PlazaFlagEnd.Seat(id: id, standing: PlazaFlagStanding(passed: known.passed, out: known.out, left: true))
        }
        guard PlazaFlagEnd.ending(seats, lastRound: PlazaFlag.maxRounds - 1) != nil else { return }
        state = PlazaFlag.ended(s, results: seats.map { $0.standing ?? PlazaFlagStanding(passed: 0, out: false) }, at: t)
        observeFlags(now: now)
    }
}

// MARK: - 색칠 땅따먹기

/// The paint game's engine. Every PC keeps a board from the notes it hears and the dealer's full map; no PC compares its clock with another's: steps
/// apply by batch number, the dealer's map is the truth, and the end carries the counts. A PC that did not join watches (a board, no clock of its own
/// unless it saw the game recruit, no sending) and never goes through `isolated`, which is for players.
extension PlazaGameEngine {
    private var isPaintGame: Bool { state?.kind == PlazaGameKind.paint.rawValue && state?.startsAt != nil && state?.paint != nil }

    private var playsPaint: Bool {
        guard isPaintGame, let s = state else { return false }
        return joined == s.id && s.players.contains(me)
    }

    /// I am a player of a locked paint game that has not ended.
    var paintPlaying: Bool { playsPaint && state?.endedAt == nil }

    private var heldPaint: PlazaPaintLocal? {
        guard isPaintGame, let s = state, let c = paintLocal, c.game == s.id else { return nil }
        return c
    }

    /// The board of the paint game I hold, running or ended.
    var paintBoard: PlazaPaintBoard? { heldPaint?.board }

    /// Who deals, as this PC saw it at the last tick.
    var paintDealer: String? { heldPaint?.dealer }

    /// The players who left, for good.
    var paintLeft: Set<String> {
        guard let c = heldPaint, let s = state else { return [] }
        // After the end, the end's own list: a PC that came late or returned has no better view than the one that wrote it.
        if s.endedAt != nil, let paint = s.paint, !paint.counts.isEmpty {
            return Set(paint.left.compactMap { s.players.indices.contains($0) ? s.players[$0] : nil })
        }
        return c.left
    }

    /// My play clock's zero: my first sight of the lock plus the countdown. nil unless I play, or this engine saw the game recruit.
    func paintPlayStart(now: Date) -> Date? {
        guard let c = heldPaint, playsPaint || c.watchable else { return nil }
        return Date(timeIntervalSince1970: c.lockSeen + PlazaGame.countdownSeconds)
    }

    /// 90 s minus my play clock, held to 0...90.
    func paintTimeLeft(now: Date) -> TimeInterval? {
        guard let start = paintPlayStart(now: now) else { return nil }
        return min(PlazaPaint.playSeconds, max(0, PlazaPaint.playSeconds - (now.timeIntervalSince1970 - start.timeIntervalSince1970)))
    }

    /// I entered these tiles, in order. They count while I play and my play clock is in 0..<90 s.
    mutating func paintStepped(_ tiles: [TilePoint], now: Date) {
        guard playsPaint, let s = state, s.endedAt == nil, var c = paintLocal, c.game == s.id, let seat = s.players.firstIndex(of: me),
              let start = paintPlayStart(now: now) else { return }
        let clock = now.timeIntervalSince1970 - start.timeIntervalSince1970
        guard clock >= 0, clock < PlazaPaint.playSeconds else { return }
        for tile in tiles {
            guard let cell = PlazaPaint.cell(tile), PlazaPaint.paintable[cell], c.queued.count < 16 * PlazaPaint.maxStepCells else { continue }
            c.board.stamp(seat: seat, cell: cell)
            c.queued.append(cell)
        }
        paintLocal = c
    }

    /// A note from a teammate. `sender` must be a player in `playing` (steps) or the dealer as I see it (map).
    mutating func paintHeard(_ received: PlazaPaintNote, from sender: String, now: Date) {
        guard let note = PlazaPaintNote.accepted(received), sender != me, let s = state, isPaintGame, var c = paintLocal, c.game == s.id,
              note.game == s.id else { return }
        let t = now.timeIntervalSince1970
        switch note.op {
        case .steps:
            guard s.endedAt == nil, c.playing.contains(sender), !c.left.contains(sender), let seat = s.players.firstIndex(of: sender), let batch = note.batch else { return }
            c.board.hear(seat: seat, batch)
        case .map:
            // An ordinary map counts only from the dealer as I see it. A final map only from a player: its counts, judged against the
            // ended state, are the check (the end that won a merge may not be the one whose writer I take for the dealer).
            guard note.final == true ? s.players.contains(sender) : c.dealer == sender,
                  let included = note.included, included.count == s.players.count,
                  let bytes = note.ownerBytes, bytes.count == PlazaPaint.cellCount,
                  bytes.allSatisfy({ $0 == PlazaPaintBoard.unpainted || Int($0) < s.players.count }) else { return }
            if note.final == true {
                var counts = [Int](repeating: 0, count: s.players.count)
                for o in bytes where o != PlazaPaintBoard.unpainted { counts[Int(o)] += 1 }
                // One note per sending player, the newest of that player's; every note is judged against the end I hold.
                c.held[sender] = PlazaPaintLocal.Held(note: note, counts: counts)
                if s.endedAt != nil { c.judgeFinals(s.paint) }
            } else {
                guard s.endedAt == nil, note.seq > c.board.mapSeq || sender != c.lastMapSender else { return }
                c.board.apply(owners: bytes, included: included, seq: note.seq)
                c.lastMapSender = sender
                if let seat = s.players.firstIndex(of: me) {
                    for cell in c.queued { c.board.stamp(seat: seat, cell: cell) }
                    c.queueResends(included: included[seat], plays: playsPaint, at: t)
                }
            }
        }
        paintLocal = c
    }

    /// What I send now: my steps, my resends, and as the dealer the full map; once the game ended, the dealer's final map.
    mutating func paintOutbox(now: Date) -> [PlazaPaintNote] {
        guard playsPaint, let s = state, var c = paintLocal, c.game == s.id, let seat = s.players.firstIndex(of: me) else { return [] }
        let t = now.timeIntervalSince1970
        var out: [PlazaPaintNote] = []
        if s.endedAt == nil {
            if !c.queued.isEmpty, c.queued.count >= PlazaPaint.maxStepCells || c.lastStepsAt.map({ t - $0 >= PlazaPaint.stepsEvery - 1e-5 }) ?? true {
                let batch = PlazaPaintBatch(seq: c.lastSeq + 1, cells: Array(c.queued.prefix(PlazaPaint.maxStepCells)))
                c.queued.removeFirst(batch.cells.count)
                c.lastSeq = batch.seq
                c.board.keepOwn(seat: seat, batch)
                c.sent[batch.seq] = (batch, t)
                while c.sent.count > PlazaPaintBoard.keepLimit, let oldest = c.sent.keys.min() { c.sent[oldest] = nil }
                c.lastStepsAt = t
                out.append(.steps(game: s.id, batch))
            }
            for batch in c.resends { out.append(.steps(game: s.id, batch)) }
            c.resends = []
            if c.dealer == me, c.lastMapAt.map({ t - $0 >= PlazaPaint.mapEvery - 1e-5 }) ?? true {
                out.append(.map(game: s.id, board: c.board, seq: c.board.nextMapSeq(), final: false))
                c.lastMapAt = t
                c.lastMapSender = me
            }
        } else if c.dealer == me, let paint = s.paint, !paint.counts.isEmpty, c.finalSentFor != paint, c.board.counts == paint.counts {
            out.append(.map(game: s.id, board: c.board, seq: c.board.nextMapSeq(), final: true))
            c.finalSentFor = paint
        }
        paintLocal = c
        return out
    }

    /// Creates the local state on the first sight of a locked paint game with its payload, judges a held final map each time the ended state I hold changes,
    /// and forgets everything when the state is not that game any more.
    fileprivate mutating func observePaint(now: Date) {
        guard isPaintGame, let s = state else {
            paintLocal = nil
            return
        }
        if paintLocal?.game != s.id {
            paintLocal = PlazaPaintLocal(game: s.id, players: s.players.count, lockSeen: now.timeIntervalSince1970,
                                         watchable: recruitingSeen == s.id)
        }
        guard s.endedAt != nil, var c = paintLocal else { return }
        c.queued = []
        c.resends = []
        c.sent = [:]
        c.judgeFinals(s.paint)
        paintLocal = c
    }

    fileprivate mutating func tickPaint(now: Date, joins: Set<String>, connected: Bool, heard: Set<String>?) {
        guard let s = state, s.paint != nil, var c = paintLocal, c.game == s.id else { return }
        let t = now.timeIntervalSince1970
        let plays = joined == s.id && s.players.contains(me)
        let playing = joins.intersection(s.players).union(plays ? [me] : [])
        c.playing = playing
        // A player cut off from everyone sees no dealer and writes nothing. A watcher is not cut off from anything: it never goes through `isolated`.
        if plays, s.endedAt == nil, isolated(s, playing: playing, connected: connected, heard: heard, at: t) {
            c.hostAbsentSince = nil
            c.dealer = nil
            paintLocal = c
            return
        }
        c.hostAbsentSince = playing.contains(s.host) ? nil : (c.hostAbsentSince ?? t)
        c.dealer = Self.dealer(host: s.host, playing: playing, hostAbsentSince: c.hostAbsentSince, at: t)
        if s.endedAt == nil {
            for id in s.players {
                if playing.contains(id) {
                    c.absentSince[id] = nil
                } else {
                    c.absentSince[id] = c.absentSince[id] ?? t
                    if Self.reached(c.absentSince[id], PlazaBomb.absenceGrace, t) { c.left.insert(id) }
                }
            }
        }
        paintLocal = c
        guard plays, s.endedAt == nil, c.dealer == me else { return }
        let staying = s.players.indices.filter { !c.left.contains(s.players[$0]) }
        let oneSide = PlazaPaint.isTeamGame(players: s.players.count)
            && Set(staying.map { PlazaPaint.side(seat: $0, players: s.players.count) }).count <= 1
        let timeUp = Self.reached(c.lockSeen + PlazaGame.countdownSeconds, PlazaPaint.playSeconds + PlazaPaint.endWait, t)
        guard staying.count <= 1 || oneSide || timeUp else { return }
        let leavers = Set(s.players.indices.filter { c.left.contains(s.players[$0]) })
        state = PlazaPaint.ended(s, counts: c.board.counts, left: leavers, at: t)
        paintLocal?.wroteEnd = state?.paint
        observePaint(now: now)
    }
}

extension PlazaPaintLocal {
    /// The end's own map: the board is the map and nothing is replayed.
    fileprivate mutating func applyFinal(_ note: PlazaPaintNote, owners: [UInt8], included: [Int], sender: String) {
        board = PlazaPaintBoard(players: board.players)
        board.apply(owners: owners, included: included, seq: note.seq)
        lastMapSender = sender
        queued = []
        resends = []
        sent = [:]
    }

    /// Judges every held final map (by sender, in id order) against the ended payload: the first whose counts are the payload's and whose
    /// owners differ from my board is applied, once per payload. Not on the PC that wrote this end (its board is the source). Held notes
    /// stay: the end I hold may change again.
    fileprivate mutating func judgeFinals(_ paint: PlazaPaintState?) {
        guard let paint, !paint.counts.isEmpty, wroteEnd != paint, appliedFinal != paint else { return }
        for sender in held.keys.sorted() {
            guard let h = held[sender], h.counts == paint.counts, let owners = h.note.ownerBytes, let included = h.note.included else { continue }
            if owners != board.owners { applyFinal(h.note, owners: owners, included: included, sender: sender) }
            appliedFinal = paint
            return
        }
    }

    /// My batches above what the map included, first sent a second ago or more, lowest first, at most eight, as resends; none once three maps
    /// in a row showed the same number while I had batches above it (until it moves).
    fileprivate mutating func queueResends(included: Int, plays: Bool, at t: Double) {
        let gap = sent.keys.contains { $0 > included }
        sent = sent.filter { $0.key > included }
        resends = []
        guard plays, gap else {
            watchedIncluded = nil
            watchedMaps = 0
            return
        }
        if watchedIncluded == included { watchedMaps += 1 } else { watchedIncluded = included; watchedMaps = 1 }
        guard watchedMaps < 3 else { return }
        resends = sent.keys.sorted().compactMap { seq -> PlazaPaintBatch? in
            guard let entry = sent[seq], t - entry.at >= 1 - 1e-5 else { return nil }
            var again = entry.batch
            again.again = true
            return again
        }.prefix(8).map { $0 }
    }
}
