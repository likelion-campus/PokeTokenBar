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

    /// Nothing reaches the scene until `start()`. `endsItself`: this play judges the end from its own seats (solo).
    init(seed: UInt64, seats: [PlazaFlagSeat], scene: PlazaScene, art: PlazaFlagArt,
         uptime: @escaping () -> TimeInterval, reduceMotion: Bool, endsItself: Bool) {
        let rounds = PlazaFlagRounds.make(seed: seed)
        self.rounds = rounds
        self.seats = seats
        self.endsItself = endsItself
        self.me = seats.firstIndex { if case .me = $0.kind { return true } else { return false } } ?? 0
        self.scene = scene
        self.uptime = uptime
        runs = seats.map { seat in
            switch seat.kind {
            case .me: return PlazaFlagRun(roundCount: rounds.count)
            case .bot(_, let known): return PlazaFlagRun(presses: known)
            case .teammate: return nil
            }
        }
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

    let me: Int
    private let endsItself: Bool
    private let scene: PlazaScene
    private let uptime: () -> TimeInterval
    private var zero: TimeInterval = 0
    private var started = false, stopped = false
    private var savedZoom = 1
    private var remaining: Int
    private var round: Int
    private var lastTime: TimeInterval?
    private var endFrozen: (ending: PlazaFlagEnd.Ending, seats: [PlazaFlagEnd.Seat])?   // the end and the seats it was found with: the picture stays there
    private var finishAt: Int?                   // game ms at which the 5 s of result are over
    private var finished = false

    var gameMilliseconds: Int { Int(((uptime() - zero) * 1000).rounded()) - PlazaFlag.countdown }

    var hint: String? { outcome == nil ? L(.ko).plazaFlagStatus(round: round + 1, remaining: remaining) : nil }

    /// Seat me, install the hooks, hold the view, start the clock (`zero`: the uptime of game ms 0 minus the countdown; nil is now).
    func start(zero: TimeInterval? = nil) {
        guard !started, !stopped else { return }
        started = true
        show.attach()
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
        scene.keyFilter = nil
        scene.onFrame = nil
        show.remove()
        scene.cameraFocus = nil
        scene.zoom = savedZoom
        onHintChange = nil
        onEnded = nil
        onFinished = nil
    }

    /// True swallows the key. Return and keypad Enter stay the chat's.
    func handleKey(keyCode: UInt16, isRepeat: Bool, modifiers: PlazaModifiers) -> Bool {
        if keyCode == PlazaKeyCode.returnKey || keyCode == PlazaKeyCode.keypadEnter { return false }
        guard keyCode == PlazaKeyCode.left || keyCode == PlazaKeyCode.right, !isRepeat,
              modifiers.isDisjoint(with: [.command, .control, .option]), started, !stopped, outcome == nil else { return true }
        _ = runs[me]?.press(keyCode == PlazaKeyCode.left ? .blue : .white, at: gameMilliseconds, rounds: rounds)
        return true
    }

    func step(time: TimeInterval) {
        guard started, !stopped else { return }
        let dt = min(0.1, max(0, time - (lastTime ?? time)))
        lastTime = time
        holdView()
        let ms = gameMilliseconds
        var ending = false
        if outcome == nil {
            let heard = seats.indices.map { PlazaFlagEnd.Seat(id: seats[$0].id, standing: runs[$0]?.standing(rounds: rounds, at: ms)) }
            if let found = PlazaFlagEnd.ending(heard, lastRound: rounds.count - 1) {
                outcome = found.outcome
                endFrozen = (found, heard)
                finishAt = ms + PlazaFlag.endShow
                ending = true
            }
        }
        let over = outcome != nil
        let at = ms
        var frame = PlazaFlagFrame()
        frame.raised = runs.map { over ? nil : $0?.raised(rounds: rounds, at: at) }
        if let endFrozen {
            frame.out = endFrozen.seats.map { endFrozen.ending.isGrey($0) }
        } else {
            frame.out = runs.map { $0?.out(rounds: rounds, at: at) != nil }
        }
        // "좋아!" only over me; a bot's pass would clutter eight plates. "탈락" shows over anyone who falls.
        frame.verdicts = runs.enumerated().map { i, run in
            let verdict = over ? nil : run?.showing(rounds: rounds, at: at)
            return verdict == .pass && i != me ? nil : verdict
        }
        if !over {
            frame.progress = seats.indices.map { $0 == me ? runs[me]?.progress(rounds: rounds, at: at) : nil }
            frame.caller = rounds[PlazaFlagRounds.current(at: at, in: rounds)].shown(at: at)
            if let k = PlazaFlagRounds.index(answering: at, in: rounds) {
                frame.timer = 1 - Double(at - rounds[k].inputAt) / Double(rounds[k].limit)
            }
            if at < 0 { frame.big = String((-at + 999) / 1000) }
            frame.keysLine = !frame.out[me]
        }
        show.show(frame, clock: time, dt: dt)

        let left = frame.out.filter { !$0 }.count
        let current = over ? round : PlazaFlagRounds.current(at: at, in: rounds)
        let hintChanged = left != remaining || current != round || ending
        remaining = left
        round = current
        if ending, let outcome {
            let l = L(.ko)
            switch outcome {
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
