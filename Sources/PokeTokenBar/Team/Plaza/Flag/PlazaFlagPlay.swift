import Foundation

/// One running game of the flag game: its clock, my keys, the end and the pictures. It draws through `PlazaFlagShow` and holds the plaza's
/// camera and keys through the scene's hooks until `stop()`.
@MainActor final class PlazaFlagPlay {
    static let soloSeat = 3

    /// Eight seats: me at `soloSeat`, bots `flag-bot-1`… named `plazaFlagBot(n)`, their presses from `PlazaFlagBots`.
    static func solo(seed: UInt64, me: (id: String, name: String), scene: PlazaScene, art: PlazaFlagArt,
                     uptime: @escaping () -> TimeInterval, reduceMotion: Bool) -> PlazaFlagPlay {
        let rounds = PlazaFlagRounds.make(seed: seed)
        let tiles = PlazaFlagLayout.seats(PlazaFlag.maxPlayers)
        var seats: [PlazaFlagSeat] = []
        for i in tiles.indices {
            if i == soloSeat {
                seats.append(PlazaFlagSeat(id: me.id, name: me.name, tile: tiles[i], kind: .me,
                                           facing: PlazaFlagLayout.facing(of: tiles[i])))
            } else {
                let b = i < soloSeat ? i : i - 1
                let id = "flag-bot-\(b + 1)", name = L(.ko).plazaFlagBot(b + 1)
                let actor = PlazaActor(name: name, color: PlazaNameColor.color(forMemberID: id))
                seats.append(PlazaFlagSeat(id: id, name: name, tile: tiles[i],
                                           kind: .bot(actor, presses: PlazaFlagBots.presses(seed: seed, bot: b, rounds: rounds)),
                                           facing: PlazaFlagLayout.facing(of: tiles[i])))
            }
        }
        return PlazaFlagPlay(seed: seed, seats: seats, scene: scene, art: art, uptime: uptime, reduceMotion: reduceMotion, endsItself: true)
    }

    /// A team game: `players` in seat order (`players[i] == me` is mine, the others are teammates drawn from their reports). Without me in
    /// the list I only watch. The end comes from outside through `end(with:)`.
    static func team(seed: UInt64, players: [String], names: [String], me: String, scene: PlazaScene, art: PlazaFlagArt,
                     uptime: @escaping () -> TimeInterval, reduceMotion: Bool) -> PlazaFlagPlay {
        let tiles = PlazaFlagLayout.seats(players.count)
        let seats = players.indices.map { i in
            PlazaFlagSeat(id: players[i], name: names[i], tile: tiles[i], kind: players[i] == me ? .me : .teammate,
                          facing: PlazaFlagLayout.facing(of: tiles[i]))
        }
        return PlazaFlagPlay(seed: seed, seats: seats, scene: scene, art: art, uptime: uptime, reduceMotion: reduceMotion, endsItself: false)
    }

    /// Nothing reaches the scene until `start()`. `endsItself`: this play judges the end from its own seats (solo).
    init(seed: UInt64, seats: [PlazaFlagSeat], scene: PlazaScene, art: PlazaFlagArt,
         uptime: @escaping () -> TimeInterval, reduceMotion: Bool, endsItself: Bool) {
        let rounds = PlazaFlagRounds.make(seed: seed)
        self.rounds = rounds
        self.seats = seats
        self.endsItself = endsItself
        self.me = seats.firstIndex { if case .me = $0.kind { return true } else { return false } }
        self.scene = scene
        self.uptime = uptime
        runs = seats.map { seat in
            switch seat.kind {
            case .me: return PlazaFlagRun(roundCount: rounds.count)
            case .bot(_, let known): return PlazaFlagRun(presses: known)
            case .teammate: return nil
            }
        }
        remotes = seats.map { _ in PlazaFlagRemoteSeat() }
        show = PlazaFlagShow(scene: scene, art: art, seats: seats, reduceMotion: reduceMotion)
        remaining = seats.count
        round = 0
    }

    let rounds: [PlazaFlagRound]
    let seats: [PlazaFlagSeat]
    let show: PlazaFlagShow
    private(set) var runs: [PlazaFlagRun?]
    private(set) var outcome: PlazaFlagEnd.Outcome?
    var onHintChange: (() -> Void)?
    var onEnded: ((_ banner: String) -> Void)?
    var onFinished: (() -> Void)?
    /// After each counted press of mine: the caller sends `report(game:)`.
    var onReport: (() -> Void)?

    /// My seat; nil when I only watch.
    let me: Int?
    var isPlayer: Bool { me != nil }
    private let endsItself: Bool
    private let scene: PlazaScene
    private let uptime: () -> TimeInterval
    private var zero: TimeInterval = 0
    private var started = false, stopped = false
    private var savedZoom = 1
    private var remaining: Int
    private var round: Int
    private var lastTime: TimeInterval?
    private var frozenOut: [Bool]?               // who is grey once the end is found: the picture stays there
    private var remotes: [PlazaFlagRemoteSeat]
    private var playing: Set<String> = []        // the teammates in the game now (spec §4: their own presence says so)
    private var written: [PlazaFlagStanding]?    // a team game's end as handed in, applied on the next frame
    private var plainEnd = false                 // a team end with nothing readable: the plain "game over" banner
    private var finishAt: Int?                   // game ms at which the 5 s of result are over
    private var finished = false

    var gameMilliseconds: Int { Int(((uptime() - zero) * 1000).rounded()) - PlazaFlag.countdown }

    var hint: String? { outcome == nil ? L(.ko).plazaFlagStatus(round: round + 1, remaining: remaining) : nil }

    /// Seat me, install the hooks, hold the view, start the clock (`zero`: the uptime of game ms 0 minus the countdown; nil is now).
    func start(zero: TimeInterval? = nil) {
        guard !started, !stopped else { return }
        started = true
        show.attach()
        guard let me else {
            scene.onFrame = { [weak self] time in self?.step(time: time) }   // a watcher: the show only, no seat, keys or view
            self.zero = zero ?? uptime()
            return
        }
        savedZoom = scene.zoom
        scene.sit(at: PlazaCampfire.Seat(tile: seats[me].tile, facing: seats[me].facing))
        scene.releaseAllKeys()   // `sit` already drops held keys (it builds a new walker); a held arrow's key-down never reaches the filter, so this is a guard
        scene.keyFilter = { [weak self] code, isRepeat, modifiers in self?.handleKey(keyCode: code, isRepeat: isRepeat, modifiers: modifiers) ?? false }
        scene.onFrame = { [weak self] time in self?.step(time: time) }
        holdView()
        self.zero = zero ?? uptime()
    }

    /// Undo all of it; a second call does nothing.
    func stop() {
        guard !stopped else { return }
        stopped = true
        guard started else { return }
        scene.onFrame = nil
        show.remove()
        if isPlayer {
            scene.keyFilter = nil
            scene.cameraFocus = nil
            scene.zoom = savedZoom
        }
        onHintChange = nil
        onEnded = nil
        onFinished = nil
    }

    /// True swallows the key. Return and keypad Enter stay the chat's.
    func handleKey(keyCode: UInt16, isRepeat: Bool, modifiers: PlazaModifiers) -> Bool {
        if keyCode == PlazaKeyCode.returnKey || keyCode == PlazaKeyCode.keypadEnter { return false }
        guard keyCode == PlazaKeyCode.left || keyCode == PlazaKeyCode.right, !isRepeat,
              modifiers.isDisjoint(with: [.command, .control, .option]), started, !stopped, outcome == nil, let me else { return true }
        if runs[me]?.press(keyCode == PlazaKeyCode.left ? .blue : .white, at: gameMilliseconds, rounds: rounds) == true { onReport?() }
        return true
    }

    /// The teammates playing now and their reports for this game, as of this moment on my clock.
    func take(playing: Set<String>, reports: [String: PlazaFlagReport]) {
        self.playing = playing
        let ms = gameMilliseconds
        for (i, seat) in seats.enumerated() {
            guard case .teammate = seat.kind else { continue }
            remotes[i].take(reports[seat.id], at: ms)
        }
    }

    /// Mine at this moment of the game clock (a late fall counts without a frame); nil when I only watch.
    func report(game: String) -> PlazaFlagReport? {
        guard let me, let run = runs[me] else { return nil }
        let ms = gameMilliseconds
        let standing = run.standing(rounds: rounds, at: ms)
        let counted = run.presses.flatMap { $0 }.filter { $0.at <= ms }
        return PlazaFlagReport(game: game, passed: standing.passed, out: standing.out ? true : nil, presses: counted.count,
                               side: counted.max { $0.at < $1.at }?.side)
    }

    /// A team game's end, as written by the game: applied on the next frame.
    func end(with results: [PlazaFlagStanding]) { written = results }

    private func outNow(_ i: Int, at ms: Int) -> Bool {
        switch seats[i].kind {
        case .teammate: return remotes[i].standing?.out == true
        case .me, .bot: return runs[i]?.out(rounds: rounds, at: ms) != nil
        }
    }

    private func isGone(_ i: Int) -> Bool {
        guard case .teammate = seats[i].kind else { return false }
        return !playing.contains(seats[i].id) || show.actor(i) == nil
    }

    func step(time: TimeInterval) {
        guard started, !stopped else { return }
        let dt = min(0.1, max(0, time - (lastTime ?? time)))
        lastTime = time
        if isPlayer { holdView() }
        let ms = gameMilliseconds
        var ending = false
        if outcome == nil {
            if endsItself {
                let heard = seats.indices.map { PlazaFlagEnd.Seat(id: seats[$0].id, standing: runs[$0]?.standing(rounds: rounds, at: ms)) }
                if let found = PlazaFlagEnd.ending(heard, lastRound: rounds.count - 1) {
                    outcome = found.outcome
                    frozenOut = heard.map { found.isGrey($0) }
                    finishAt = ms + PlazaFlag.endShow
                    ending = true
                }
            } else if let written {
                let heard = written.count == seats.count
                    ? zip(seats, written).map { PlazaFlagEnd.Seat(id: $0.id, standing: $1) } : nil
                if let heard, let found = PlazaFlagEnd.ending(heard, lastRound: rounds.count - 1) {
                    outcome = found.outcome
                    frozenOut = heard.map { found.isGrey($0) }
                } else {
                    outcome = .draw([])   // no readable result: the plain "game over" banner, nobody grey
                    frozenOut = seats.map { _ in false }
                    plainEnd = true
                }
                finishAt = ms + PlazaFlag.endShow
                ending = true
            }
        }
        let over = outcome != nil
        let at = ms
        var frame = PlazaFlagFrame()
        frame.gone = seats.indices.map { isGone($0) }
        frame.raised = seats.indices.map { i in
            guard !over else { return nil }
            if case .teammate = seats[i].kind { return remotes[i].raised(at: at) }
            return runs[i]?.raised(rounds: rounds, at: at)
        }
        frame.out = frozenOut ?? seats.indices.map { outNow($0, at: at) }
        // "좋아!" only over me; a bot's pass would clutter eight plates. "탈락" shows over anyone who falls.
        frame.verdicts = seats.indices.map { i in
            guard !over else { return nil }
            if case .teammate = seats[i].kind { return remotes[i].showing(at: at) }
            let verdict = runs[i]?.showing(rounds: rounds, at: at)
            return verdict == .pass && i != me ? nil : verdict
        }
        if !over {
            frame.progress = seats.indices.map { $0 == me ? runs[$0]?.progress(rounds: rounds, at: at) : nil }
            frame.caller = rounds[PlazaFlagRounds.current(at: at, in: rounds)].shown(at: at)
            if let k = PlazaFlagRounds.index(answering: at, in: rounds) {
                frame.timer = 1 - Double(at - rounds[k].inputAt) / Double(rounds[k].limit)
            }
            if at < 0 { frame.big = String((-at + 999) / 1000) }
            if let me { frame.keysLine = !frame.out[me] }
        }
        show.show(frame, clock: time, dt: dt)

        let left = seats.indices.filter { !frame.out[$0] && !frame.gone[$0] }.count
        let current = over ? round : PlazaFlagRounds.current(at: at, in: rounds)
        let hintChanged = left != remaining || current != round || ending
        remaining = left
        round = current
        if ending, let outcome {
            let l = L(.ko)
            switch outcome {
            case _ where plainEnd: onEnded?(l.plazaGameOverBanner(game: l.plazaFlagGameName))
            case .winners(let ids): onEnded?(l.plazaFlagWinners(ids.compactMap { id in seats.first { $0.id == id }?.name }))
            case .draw: onEnded?(l.plazaFlagDraw)
            }
        }
        if hintChanged { onHintChange?() }
        if let finishAt, !ending, !finished, ms >= finishAt {
            finished = true
            onFinished?()
        }
    }

    /// Mr. Mime and the bots. Nothing after `stop()`.
    func loadPictures(with loader: PlazaCharacterLoader) {
        Task { [weak self] in
            let frames = await loader.frames(for: .init(speciesID: 122, isShiny: false, form: nil))
            guard let self, !self.stopped else { return }
            self.show.setCallerFrames(frames.isPlaceholder ? nil : frames)
        }
        for (i, seat) in seats.enumerated() {
            guard case .bot(let actor, _) = seat.kind else { continue }
            guard let me else { break }
            let b = i < me ? i : i - 1
            guard b < PlazaFlagBots.species.count else { continue }
            Task { [weak self] in
                let frames = await loader.frames(for: .init(speciesID: PlazaFlagBots.species[b], isShiny: false, form: nil))
                guard let self, !self.stopped else { return }
                actor.setFrames(frames)
            }
        }
    }

    /// The row in view at the largest zoom that fits (written only when changed).
    private func holdView() {
        let view = PlazaFlagLayout.view(players: seats.count, viewport: scene.size)
        if scene.zoom != view.zoom { scene.zoom = view.zoom }
        if scene.cameraFocus != view.focus { scene.cameraFocus = view.focus }
    }
}
