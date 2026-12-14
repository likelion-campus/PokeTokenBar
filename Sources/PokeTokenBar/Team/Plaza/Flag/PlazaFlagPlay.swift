import Foundation

/// One running game of the flag game: its clock, my keys, the end and the pictures. It draws through `PlazaFlagShow` and holds the plaza's
/// camera and keys through the scene's hooks until `stop()`.
@MainActor final class PlazaFlagPlay {
    static let soloSeat = 3

    /// Eight seats: me at `soloSeat`, bots `flag-bot-1`… named `plazaFlagBot(n)`, their presses from `PlazaFlagBots`.
    static func solo(seed: UInt64, me: (id: String, name: String), scene: PlazaScene, art: PlazaFlagArt,
                     uptime: @escaping () -> TimeInterval, reduceMotion: Bool) -> PlazaFlagPlay {
        let calls = PlazaFlagCalls.make(seed: seed)
        let tiles = PlazaFlagLayout.seats(PlazaFlag.maxPlayers)
        var presses: [[PlazaFlagPress?]?] = []
        var seats: [PlazaFlagSeat] = []
        for i in tiles.indices {
            if i == soloSeat {
                seats.append(PlazaFlagSeat(id: me.id, name: me.name, tile: tiles[i], actor: scene.myActor, ownsActor: false))
                presses.append(nil)
            } else {
                let b = i < soloSeat ? i : i - 1
                let id = "flag-bot-\(b + 1)", name = L(.ko).plazaFlagBot(b + 1)
                seats.append(PlazaFlagSeat(id: id, name: name, tile: tiles[i],
                                           actor: PlazaActor(name: name, color: PlazaNameColor.color(forMemberID: id)), ownsActor: true))
                presses.append(PlazaFlagBots.presses(seed: seed, bot: b, calls: calls))
            }
        }
        return PlazaFlagPlay(seed: seed, seats: seats, me: soloSeat, presses: presses, scene: scene, art: art, uptime: uptime, reduceMotion: reduceMotion)
    }

    /// `presses[i]`: seat i's presses known in advance; nil for me.
    init(seed: UInt64, seats: [PlazaFlagSeat], me: Int, presses: [[PlazaFlagPress?]?], scene: PlazaScene, art: PlazaFlagArt,
         uptime: @escaping () -> TimeInterval, reduceMotion: Bool, plateSpacing: CGFloat = 1,
         heldView: ((CGSize) -> (zoom: Int, focus: CGPoint))? = nil) {
        let calls = PlazaFlagCalls.make(seed: seed)
        self.calls = calls
        self.seats = seats
        self.me = me
        self.scene = scene
        self.uptime = uptime
        runs = seats.indices.map { i in
            if i != me, i < presses.count, let known = presses[i] { return PlazaFlagRun(presses: known) }
            return PlazaFlagRun(calls: calls.count)
        }
        show = PlazaFlagShow(scene: scene, art: art, seats: seats, reduceMotion: reduceMotion, plateSpacing: plateSpacing)
        self.heldView = heldView
        remaining = seats.count
    }

    let calls: [PlazaFlagCall]
    let seats: [PlazaFlagSeat]
    let show: PlazaFlagShow
    private(set) var runs: [PlazaFlagRun]
    private(set) var outcome: PlazaFlagEnd.Outcome?
    var onHintChange: (() -> Void)?
    var onEnded: ((_ banner: String) -> Void)?
    var onFinished: (() -> Void)?

    private let me: Int
    private let scene: PlazaScene
    private let uptime: () -> TimeInterval
    private let heldView: ((CGSize) -> (zoom: Int, focus: CGPoint))?   // test-only: another layout's view
    private var zero: TimeInterval = 0
    private var started = false, stopped = false
    private var savedZoom = 1
    private var checked = 0
    private var remaining: Int
    private var lastTime: TimeInterval?
    private var endMs = 0                        // the ending call's moment: the picture stays there
    private var finishAt: Int?                   // game ms at which the 5 s of result are over
    private var finished = false

    var gameMilliseconds: Int { Int(((uptime() - zero) * 1000).rounded()) - PlazaFlag.countdown }

    var hint: String? { outcome == nil ? L(.ko).plazaFlagStatus(remaining: remaining) : nil }

    /// Seat me, install the hooks, hold the view, start the clock.
    func start() {
        guard !started, !stopped else { return }
        started = true
        savedZoom = scene.zoom
        scene.sit(at: PlazaCampfire.Seat(tile: seats[me].tile, facing: seats[me].facing))
        scene.releaseAllKeys()   // `sit` already drops held keys (it builds a new walker); a held arrow's key-down never reaches the filter, so this is a guard
        scene.keyFilter = { [weak self] code, isRepeat, modifiers in self?.handleKey(keyCode: code, isRepeat: isRepeat, modifiers: modifiers) ?? false }
        scene.onFrame = { [weak self] time in self?.step(time: time) }
        holdView()
        zero = uptime()
    }

    /// Undo all of it; a second call does nothing.
    func stop() {
        guard started, !stopped else { return }
        stopped = true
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
        _ = runs[me].press(keyCode == PlazaKeyCode.left ? .blue : .white, at: gameMilliseconds, calls: calls)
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
            while checked < calls.count, ms >= PlazaFlagEnd.endsAt(checked, calls: calls) {
                let k = checked
                checked += 1
                let outCalls = runs.map { $0.out(calls: calls, at: calls[k].deadline)?.call }
                if let found = PlazaFlagEnd.outcome(ids: seats.map(\.id), outCalls: outCalls, through: k, lastCall: calls.count - 1) {
                    outcome = found
                    endMs = PlazaFlagEnd.endsAt(k, calls: calls)
                    finishAt = ms + PlazaFlag.endShow
                    ending = true
                    break
                }
            }
        }
        let over = outcome != nil
        let at = over ? endMs : ms
        var frame = PlazaFlagFrame()
        frame.raised = runs.map { over ? nil : $0.raised(calls: calls, at: at) }
        frame.out = runs.map { $0.out(calls: calls, at: at) != nil }
        // "좋아!" only over me; a bot's pass would clutter eight plates. "탈락" shows over anyone who falls.
        frame.verdicts = runs.enumerated().map { i, run in
            let verdict = over ? nil : run.showing(calls: calls, at: at)
            return verdict == .pass && i != me ? nil : verdict
        }
        if !over {
            if let k = PlazaFlagCalls.index(at: at, in: calls) { frame.caller = calls[k].shown(at: at) }
            if let k = PlazaFlagCalls.index(answering: at, in: calls), at >= calls[k].answerAt {
                frame.timer = 1 - Double(at - calls[k].answerAt) / Double(calls[k].limit)
            }
            if at < 0 { frame.big = String((-at + 999) / 1000) }
            else if at >= PlazaFlag.countdownStart { frame.big = String(max(0, (PlazaFlag.countdownEnd - at + 999) / 1000)) }
            frame.keysLine = !frame.out[me]
        }
        show.show(frame, clock: time, dt: dt)

        let left = frame.out.filter { !$0 }.count
        let hintChanged = left != remaining || ending
        remaining = left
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
        for (i, seat) in seats.enumerated() where seat.ownsActor {
            let b = i < me ? i : i - 1
            guard b < PlazaFlagBots.species.count else { continue }
            Task { [weak self] in
                let frames = await loader.frames(for: .init(speciesID: PlazaFlagBots.species[b], isShiny: false, form: nil))
                guard let self, !self.stopped else { return }
                seat.actor.setFrames(frames)
            }
        }
    }

    /// The row in view at the largest zoom that fits (written only when changed).
    private func holdView() {
        let view = heldView?(scene.size) ?? PlazaFlagLayout.view(players: seats.count, viewport: scene.size)
        if scene.zoom != view.zoom { scene.zoom = view.zoom }
        if scene.cameraFocus != view.focus { scene.cameraFocus = view.focus }
    }
}
