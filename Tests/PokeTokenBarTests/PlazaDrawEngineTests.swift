import XCTest
@testable import PokeTokenBar

/// The drawing quiz's timers, the drawer and the referee, with several Macs' engines exchanging what they know. Each
/// Mac reads its own clock (`skew`), so a game that runs the same with clocks a minute apart is the point.
final class PlazaDrawEngineTests: XCTestCase {
    private let word = "사과"

    private struct Room {
        var engines: [String: PlazaGameEngine]
        var skew: [String: Double]
        var base: Double = 1_800_000_000
        /// Not heard from at all: asleep or off the network. They keep ticking, reach nobody, and nobody reaches them.
        var cutOff: Set<String> = []
        var gone: Set<String> = []
        /// Here and heard, but their app does not act (hung): they never tick.
        var frozen: Set<String> = []
        /// Present, but not counted among those who joined (left out of every `joins`).
        var notJoining: Set<String> = []
        /// The plaza window is closed: never ticked, never learns, not in the plaza (not in anyone's `present` or `joins`),
        /// but connected, so everyone still hears the last state it holds.
        var closed: Set<String> = []
        /// One observer's own view, replacing the all-or-nothing default: who it sees in the plaza and who it is connected to.
        /// It learns only from those it sees in the plaza. A member in `heard` but not in `present` is known by hello alone.
        struct View { var present: Set<String>; var heard: Set<String> }
        var views: [String: View] = [:]
        /// How many times each engine's own tick changed its state.
        var wrote: [String: Int] = [:]

        init(_ ids: [String], skew: [String: Double] = [:], seed: UInt64 = 7) {
            engines = Dictionary(uniqueKeysWithValues: ids.map { id in
                var e = PlazaGameEngine(me: id)
                e.makeSeed = { seed }
                e.drawWord = { _ in "사과" }
                return (id, e)
            })
            self.skew = skew
        }

        subscript(id: String) -> PlazaGameEngine {
            get { engines[id]! }
            set { engines[id] = newValue }
        }

        func now(_ id: String) -> Date { Date(timeIntervalSince1970: base + (skew[id] ?? 0)) }

        func present(for id: String) -> Set<String> {
            if let v = views[id] { return v.present }
            return cutOff.contains(id) ? [] : Set(engines.keys).subtracting(gone).subtracting(cutOff).subtracting(closed).subtracting([id])
        }

        /// Everyone this machine is connected to, in the plaza or not.
        func heard(for id: String) -> Set<String> {
            if let v = views[id] { return v.heard }
            return cutOff.contains(id) ? [] : Set(engines.keys).subtracting(gone).subtracting(cutOff).subtracting([id])
        }

        func hears(_ id: String, _ other: String) -> Bool {
            heard(for: id).contains(other) && (views[id]?.present.contains(other) ?? true)
        }

        func joins(for id: String) -> Set<String> {
            present(for: id).filter { engines[$0]!.joined != nil && engines[$0]!.joined == engines[id]!.state?.id && !notJoining.contains($0) }
        }

        /// Everyone ticks, then everyone hears everyone, until nothing changes.
        mutating func exchange() {
            for _ in 0..<12 {
                var changed = false
                for id in engines.keys.sorted() where !gone.contains(id) && !frozen.contains(id) && !closed.contains(id) {
                    let heard = heard(for: id)
                    if engines[id]!.tick(now: now(id), present: present(for: id), joins: joins(for: id), connected: !heard.isEmpty, heard: heard) {
                        changed = true
                        wrote[id, default: 0] += 1
                    }
                }
                for id in engines.keys.sorted() where !gone.contains(id) && !closed.contains(id) {
                    for other in present(for: id) { if let j = engines[other]?.joined { engines[id]!.heardPlaying(j) } }
                    for other in engines.keys.sorted() where other != id && !gone.contains(other) && hears(id, other) && heard(for: other).contains(id) {
                        if engines[id]!.learn(engines[other]!.state, from: other, now: now(id)) { changed = true }
                    }
                }
                if !changed { return }
            }
        }

        /// Advances the shared time one second at a time, exchanging after each. 0 only exchanges.
        mutating func step(_ seconds: Int = 0) {
            if seconds == 0 { exchange() }
            for _ in 0..<seconds {
                base += 1
                exchange()
            }
        }

        var live: [String] { engines.keys.sorted().filter { !gone.contains($0) && !closed.contains($0) } }
        var drawState: PlazaDrawState? { engines[live.first(where: { engines[$0]!.state?.draw != nil }) ?? live[0]]!.state?.draw }
        func drawerID() -> String? { live.first { engines[$0]!.isDrawer } }
    }

    /// Opens a drawing quiz by `host`, the others join, recruiting runs out and the host locks. Returns the base time of the lock.
    @discardableResult
    private func start(_ room: inout Room, host: String = "c", kind: PlazaGameKind = .draw, notJoining sitting: Set<String> = []) -> Double {
        XCTAssertTrue(room[host].open(kind, now: room.now(host)))
        room.step()
        for id in room.live where id != host && !sitting.contains(id) { room[id].answer(join: true, now: room.now(id)) }
        for _ in 0..<(Int(PlazaGame.recruitSeconds) + 5) where room[host].state?.startsAt == nil { room.step(1) }
        XCTAssertNotNil(room[host].state?.startsAt)
        return room.base
    }

    /// Steps until the current drawer is drawing (its word is picked and drawing opens as soon as the intro is over). Returns the drawer.
    private func untilDrawing(_ room: inout Room) -> String {
        for _ in 0..<60 {
            if let d = room.drawerID(), room[d].state?.draw?.drawAt != nil { return d }
            room.step(1)
        }
        XCTFail("the drawing never opened")
        return room.live[0]
    }

    /// Plays turns until the game ends: each drawer draws, the next joined player in id order guesses it 5 s later.
    private func play(_ room: inout Room, results: inout [Int: PlazaDrawState.Result]) {
        for _ in 0..<400 {
            for id in room.live { if let r = room[id].state?.draw?.last { results[r.turn] = r } }
            if room.live.allSatisfy({ room[$0].state?.endedAt != nil }) { return }
            guard let d = room.drawerID() else { room.step(1); continue }
            guard room[d].state?.draw?.drawAt != nil else { room.step(1); continue }
            room.step(5)
            let playing = Set(room.live.filter { room[$0].joined != nil && !room.notJoining.contains($0) })
            let sorted = playing.sorted()
            let guesser = sorted[(sorted.firstIndex(of: d)! + 1) % sorted.count]
            XCTAssertTrue(room[d].guess(room[d].myWord ?? word, from: guesser, now: room.now(d), playing: playing))
            room.step()
        }
        XCTFail("the game never ended")
    }

    private func finalScores(_ room: Room) -> [[String: Int]] { room.live.map { room[$0].state?.draw?.scores ?? [:] } }

    // MARK: - Whole games

    func testAGameOfThreeRunsSixTurnsAndRanks() {
        var room = Room(["a", "b", "c"])
        start(&room)
        var results: [Int: PlazaDrawState.Result] = [:]
        play(&room, results: &results)
        XCTAssertEqual(results.count, 6)
        XCTAssertEqual(Set(finalScores(room)).count, 1, "every Mac holds the same scores")
        for id in room.live {
            XCTAssertNotNil(room[id].state?.endedAt)
            XCTAssertEqual(room[id].drawPhase(now: room.now(id)), .over)
        }
        let total = finalScores(room)[0].values.reduce(0, +)
        XCTAssertEqual(total, 6 * (PlazaDraw.guessPoints + PlazaDraw.drawerPoints))
    }

    func testTheSameGameEndsTheSameWithClocksUnderAMinuteApart() {
        // The same seed in both runs (the first drawer is b), so the two games are comparable score by score.
        let seed = (1...200).first { PlazaDraw.order(players: ["a", "b", "c"], seed: UInt64($0))[0] == "b" }.map(UInt64.init)!
        var plain = Room(["a", "b", "c"], seed: seed)
        start(&plain)
        var plainResults: [Int: PlazaDrawState.Result] = [:]
        play(&plain, results: &plainResults)

        // The first drawer's clock is 45 s slow. The existing plaza checks bound the other clock: a Mac whose clock is
        // 45 s ahead of the host drops a recruiting game at once (`phase`), and a stamp more than `clockSlack` (60 s)
        // ahead of a Mac's own clock is refused, so +14 is the furthest a second clock can go from the slow one.
        var room = Room(["a", "b", "c"], skew: ["a": 14, "b": -45, "c": 0], seed: seed)
        let lockedAt = start(&room)
        var first: String?
        for _ in 0..<8 where first == nil || room[first!].state?.draw?.drawAt == nil {
            first = first ?? room.drawState?.order[0]
            room.step(1)
        }
        XCTAssertEqual(first, "b", "the first drawer's clock is the slow one")
        XCTAssertNotNil(room["b"].state?.draw?.drawAt)
        XCTAssertLessThanOrEqual(room.base - lockedAt, 4, "its drawing opens within 4 s of the lock on the shared time")
        var results: [Int: PlazaDrawState.Result] = [:]
        play(&room, results: &results)
        XCTAssertEqual(results.count, plainResults.count)
        XCTAssertEqual(finalScores(room)[0], finalScores(plain)[0], "the same scores, player by player")
        XCTAssertEqual(Set(finalScores(room)).count, 1)
        XCTAssertEqual(results.mapValues { [$0.drawer, $0.solver ?? "-"] }, plainResults.mapValues { [$0.drawer, $0.solver ?? "-"] },
                       "the same drawer and solver every turn")
        XCTAssertEqual(room.live.compactMap { room[$0].state?.endedAt }.count, 3, "every Mac saw the end")
    }

    // MARK: - One turn

    func testSixtySecondsOfDrawingEndsWithTheWordShown() {
        var room = Room(["a", "b", "c"])
        start(&room)
        let d = untilDrawing(&room)
        room.step(59)
        XCTAssertEqual(room.drawState?.turn, 0)
        room.step(1)
        XCTAssertEqual(room.drawState?.turn, 1)
        XCTAssertEqual(room.drawState?.last?.word, word)
        XCTAssertNil(room.drawState?.last?.solver)
    }

    func testHintsArePublishedAtThirtyAndFortyFiveSeconds() {
        var room = Room(["a", "b", "c"])
        start(&room)
        let d = untilDrawing(&room)
        let watcher = room.live.first { $0 != d }!
        room.step(29)
        XCTAssertNil(room[watcher].state?.draw?.letters)
        room.step(1)
        XCTAssertEqual(room[watcher].state?.draw?.letters, 2)
        XCTAssertNil(room[watcher].state?.draw?.initials)
        room.step(14)
        XCTAssertNil(room[watcher].state?.draw?.initials)
        room.step(1)
        XCTAssertEqual(room[watcher].state?.draw?.initials, PlazaDraw.initials(word))
    }

    func testAGuessFromSomeoneNotPlayingIsIgnored() {
        var room = Room(["a", "b", "c"])
        start(&room)
        let d = untilDrawing(&room)
        room.step(3)
        let before = room[d].state
        XCTAssertFalse(room[d].guess(word, from: "z", now: room.now(d), playing: ["a", "b", "c"]))
        XCTAssertFalse(room[d].guess(word, from: d, now: room.now(d), playing: ["a", "b", "c"]), "the drawer's own line is ignored")
        XCTAssertFalse(room[d].guess("바나나", from: room.live.first { $0 != d }!, now: room.now(d), playing: ["a", "b", "c"]))
        XCTAssertEqual(room[d].state, before)
        XCTAssertEqual(room[d].state?.draw?.turn, 0)
    }

    func testTheWordStaysOnTheDrawersMachineUntilTheTurnEnds() throws {
        var room = Room(["a", "b", "c"])
        start(&room)
        let d = untilDrawing(&room)
        room.step(10)
        XCTAssertEqual(room[d].myWord, word)
        XCTAssertTrue(room[d].blocksOwnLine("이건 \(word) 야"))
        for id in room.live {
            let json = String(decoding: try JSONEncoder().encode(room[id].state), as: UTF8.self)
            XCTAssertFalse(json.contains(word), "\(id)'s state carries the word")
            if id != d { XCTAssertNil(room[id].myWord) }
        }
        let guesser = room.live.first { $0 != d }!
        XCTAssertTrue(room[d].guess(word, from: guesser, now: room.now(d), playing: Set(room.live)))
        room.step()
        for id in room.live {
            XCTAssertEqual(room[id].state?.draw?.last?.word, word)
            XCTAssertEqual(room[id].myWord != nil, room[id].isDrawer, "only the next drawer holds a word, picked in its intro")
        }
        XCTAssertNil(room[d].myWord)
        XCTAssertFalse(room[d].blocksOwnLine(word), "the turn is over")
    }

    // MARK: - The word is picked, not typed

    func testMyWordIsPickedInMyIntroAndDrawingOpensWhenTheIntroEnds() {
        var room = Room(["a", "b", "c"])
        start(&room)
        let d = room.drawState!.order[0]
        for _ in 0..<3 where room[d].myWord == nil { room.step(1) }
        let pickedState = room[d].state
        XCTAssertEqual(room[d].myWord, word, "my word is mine while the countdown still runs")
        XCTAssertNil(pickedState?.draw?.entryAt, "nothing shared changed with the pick")
        XCTAssertNil(pickedState?.draw?.drawAt)
        for id in room.live where id != d { XCTAssertNil(room[id].myWord, "\(id) knows no word") }
        let stepBefore = pickedState!.draw!.step
        while room[d].state?.draw?.drawAt == nil, room.base < 1_800_001_000 { room.step(1) }
        let drawn = room[d].state!.draw!
        XCTAssertNotNil(drawn.entryAt)
        XCTAssertNotNil(drawn.drawAt)
        XCTAssertEqual(drawn.step, stepBefore + 2, "opened, then the word set, both on the intro's last tick")
        XCTAssertEqual(room[d].myWord, word)
        for id in room.live { XCTAssertEqual(room[id].state?.draw?.drawAt, drawn.drawAt, "\(id) saw drawing start") }
    }

    func testNoWordIsDrawnTwiceInOneGame() {
        var room = Room(["a", "b", "c"])
        for id in room.live { room.engines[id]!.drawWord = { used in PlazaDraw.pickWord(excluding: used, roll: 0) } }
        start(&room)
        var results: [Int: PlazaDrawState.Result] = [:]
        play(&room, results: &results)
        XCTAssertEqual(results.count, 6)
        let words = results.values.compactMap(\.word)
        XCTAssertEqual(words.count, 6)
        XCTAssertEqual(Set(words).count, 6, "roll 0 alone would repeat the first word: \(words)")
    }

    func testAWordPickedForATurnThatNeverReachedDrawingIsNotPublished() {
        var room = Room(["a", "b"])
        start(&room, host: "a")
        let d = room.drawState!.order[0], other = d == "a" ? "b" : "a"
        for _ in 0..<3 where room[d].myWord == nil { room.step(1) }
        XCTAssertNotNil(room[d].myWord)
        XCTAssertNil(room[d].state?.draw?.drawAt, "still in the intro")
        room.engines[other]!.leave(now: room.now(other), present: room.present(for: other))
        room.step(1)
        room.step(Int(PlazaBomb.absenceGrace) + 1)
        XCTAssertNotNil(room[d].state?.endedAt, "the game ended for lack of players")
        XCTAssertNil(room[d].state?.draw?.last?.word, "the unseen word stays secret")
        XCTAssertNil(room[d].myWord)
    }

    /// The other side of the same line: a word that was being drawn is shown when the game ends for lack of players.
    func testAWordThatWasBeingDrawnIsPublishedWhenTheGameEndsForLackOfPlayers() {
        var room = Room(["a", "b"])
        start(&room, host: "a")
        let d = untilDrawing(&room), other = d == "a" ? "b" : "a"
        room.engines[other]!.leave(now: room.now(other), present: room.present(for: other))
        room.step(1)
        room.step(Int(PlazaBomb.absenceGrace) + 1)
        XCTAssertNotNil(room[d].state?.endedAt, "the game ended for lack of players")
        XCTAssertEqual(room[d].state?.draw?.last?.word, word, "everyone saw the drawing: its word is told")
    }

    /// A turn the referee cuts short publishes no word, so only my own memory of the pick keeps me from drawing the same word again.
    func testAWordFromMyTurnThatWasCutShortIsNotPickedAgain() {
        var probe = Room(["a", "b", "c"])
        start(&probe)
        let d = probe.drawState!.order[0]   // the same seed draws the same order: the pick is made on the turn's first tick, inside `start`
        var room = Room(["a", "b", "c"])
        room.engines[d]!.drawWord = { used in PlazaDraw.pickWord(excluding: used, roll: 0) }
        start(&room)
        XCTAssertEqual(untilDrawing(&room), d)
        let first = room[d].myWord
        XCTAssertEqual(first, PlazaDraw.words[0])
        room.frozen = [d]   // its app hangs mid-drawing: the referee ends the turn, and a referee knows no word
        for _ in 0..<200 where room.drawState?.turn == 0 { room.step(1) }
        XCTAssertEqual(room.drawState?.last?.turn, 0, "test precondition: the referee ended the first turn")
        XCTAssertNil(room.drawState?.last?.word, "test precondition: nothing was published")
        room.frozen = []
        var results: [Int: PlazaDrawState.Result] = [:]
        play(&room, results: &results)
        let again = results.values.filter { $0.drawer == d && $0.turn > 0 }
        XCTAssertEqual(again.count, 1, "test precondition: \(d) drew a second time")
        XCTAssertNotNil(again.first?.word)
        XCTAssertNotEqual(again.first?.word, first, "the word of the turn that was cut short is not drawn again")
    }

    /// An older app's drawer types a word: it sits in the entry phase. Its states are made with the pure rules here, since no engine
    /// of this build ticks into them.
    func testAWatchingMachineFollowsAnOlderDrawersEntryAndSkippedTurn() {
        var room = Room(["a", "b", "c"])
        start(&room)
        let d = room.drawState!.order[0]
        room.frozen = [d]
        XCTAssertNil(room[d].state?.draw?.drawAt)
        room.step(Int(PlazaGame.countdownSeconds) + 1)
        XCTAssertNil(room["a"].state?.draw?.entryAt, "the frozen drawer wrote nothing")
        let watcher = room.live.first { $0 != d }!
        func feed(_ next: PlazaGameState?) {
            for id in room.live { _ = room.engines[id]!.learn(next!, from: d, now: room.now(id)) }
        }
        feed(PlazaDraw.opened(room[watcher].state!, by: d, at: room.base))
        assertPhase(room, "entry", about: PlazaDraw.wordSeconds)
        let view = PlazaGameView.make(engine: room[watcher], now: room.now(watcher), joinedCount: 3, canPlay: true, flash: nil, name: { $0 })
        XCTAssertEqual(view.board?.cover, L(.ko).plazaDrawOtherEntry(nickname: d, seconds: Int(PlazaDraw.wordSeconds)))
        room.step(5)
        assertPhase(room, "entry", about: PlazaDraw.wordSeconds - 5)
        // The older drawer's own skip: 20 s without a word, the turn ends from the entry phase.
        var skipped = room
        let skip = PlazaDraw.ended(room[watcher].state!, word: nil, solver: nil, playing: Set(room.live), at: room.base)
        for id in skipped.live { _ = skipped.engines[id]!.learn(skip, from: d, now: skipped.now(id)) }
        assertPhase(skipped, "reveal", about: PlazaDraw.revealSeconds)
        let skippedView = PlazaGameView.make(engine: skipped[watcher], now: skipped.now(watcher), joinedCount: 3, canPlay: true, flash: nil, name: { $0 })
        XCTAssertEqual(skippedView.board?.foot, .lines([L(.ko).plazaDrawResultUnknown, L(.ko).plazaDrawResultNoPoints]))
        // Or the word arrives and the drawing runs.
        feed(PlazaDraw.wordSet(room[watcher].state!, by: d, at: room.base))
        assertPhase(room, "drawing", about: PlazaDraw.drawSeconds)
        feed(PlazaDraw.ended(room[watcher].state!, word: nil, solver: nil, playing: Set(room.live), at: room.base))
        assertPhase(room, "reveal", about: PlazaDraw.revealSeconds)
        let after = PlazaGameView.make(engine: room[watcher], now: room.now(watcher), joinedCount: 3, canPlay: true, flash: nil, name: { $0 })
        XCTAssertEqual(after.board?.foot, .lines([L(.ko).plazaDrawResultUnknown, L(.ko).plazaDrawResultNoPoints]))
    }

    func testTheDrawersCoverNeverAsksForTypingAndShowsTheWord() {
        var room = Room(["a", "b", "c"])
        start(&room)
        let d = room.drawState!.order[0]
        room.frozen = [d]
        func cover() -> String? {
            PlazaGameView.make(engine: room[d], now: room.now(d), joinedCount: 3, canPlay: true, flash: nil, name: { $0 }).board?.cover
        }
        let l = L(.ko)
        XCTAssertEqual(room[d].myWord, word, "test precondition: picked in the intro")
        XCTAssertEqual(cover(), l.plazaDrawNextWord(word: word, seconds: Int(PlazaGame.countdownSeconds)))
        // The one frame of the entry phase my own tick leaves (an engine that is not ticked stays in it).
        room.step(Int(PlazaGame.countdownSeconds) + 1)
        _ = room.engines[d]!.learn(PlazaDraw.opened(room[d].state!, by: d, at: room.base), now: room.now(d))
        guard case .entry? = room[d].drawPhase(now: room.now(d)) else { return XCTFail("not in the entry phase") }
        XCTAssertEqual(cover(), l.plazaDrawMyTurn(word: word))
        for text in [l.plazaDrawNextWord(word: word, seconds: 3), l.plazaDrawMyTurn(word: word), l.plazaDrawNext(nickname: nil, seconds: 3)] {
            XCTAssertFalse(text.contains("쓰고") || text.contains("Enter") || text.contains("입력"), text)
        }
    }

    // MARK: - The referee

    func testADrawerWhoSleptDoesNotEndTheGameForEveryone() {
        var room = Room(["a", "b", "c"])
        start(&room)
        let d = untilDrawing(&room)
        room.step(2)
        let beforeSleep = room[d].state
        room.cutOff = [d]
        room.step(40)
        XCTAssertEqual(room[d].state, beforeSleep, "it wrote nothing while cut off")
        let other = room.live.first { $0 != d }!
        XCTAssertGreaterThanOrEqual(room[other].state?.draw?.turn ?? 0, 1, "the referee ended its turn")
        XCTAssertNil(room[other].state?.endedAt)
        XCTAssertNil(room[other].state?.draw?.last?.solver)
        room.cutOff = []
        room.step(2)
        XCTAssertEqual(room[d].state, room[other].state, "it takes the others' state")
        XCTAssertNil(room[d].state?.endedAt, "the game is still running")
    }

    func testTheDrawerAndTheRefereeEndingAtOnceAgree() {
        var room = Room(["a", "b", "c"])
        start(&room)
        let d = untilDrawing(&room)
        room.step(2)
        let others = room.live.filter { $0 != d }
        let referee = others[0], guesser = others[1]
        // The referee sees the drawer gone for 3 s and writes its end; the drawer ends the same turn with the word.
        // Neither has heard the other.
        let drawerFirst = room[d].guess(word, from: guesser, now: room.now(d), playing: Set(room.live))
        XCTAssertTrue(drawerFirst)
        room.base += 1
        XCTAssertFalse(room.engines[referee]!.tick(now: room.now(referee), present: [guesser], joins: [guesser]), "absence starts")
        room.base += 3
        XCTAssertTrue(room.engines[referee]!.tick(now: room.now(referee), present: [guesser], joins: [guesser]))
        XCTAssertNil(room[referee].state?.draw?.last?.word)
        XCTAssertEqual(room[referee].state?.draw?.turn, room[d].state?.draw?.turn)
        room.step()
        let states = room.live.map { room[$0].state }
        XCTAssertEqual(Set(states).count, 1, "one state everywhere")
        XCTAssertEqual(states[0]?.draw?.last?.word, word, "the drawer's result with the word wins")
        XCTAssertEqual(states[0]?.draw?.last?.solver, guesser)
    }

    func testADrawerMissingForAMomentLosesOneTurnNotTheGame() {
        var room = Room(["a", "b", "c"])
        start(&room)
        let d = untilDrawing(&room)
        let order = room.drawState!.order
        let missing = order[1]
        XCTAssertNotEqual(missing, d)
        room.step(3)
        room.notJoining = [missing]
        let guesser = room.live.first { $0 != d && $0 != missing }!
        XCTAssertTrue(room[d].guess(word, from: guesser, now: room.now(d), playing: Set(room.live).subtracting([missing])))
        room.step()
        XCTAssertEqual(room.drawState?.turn, 2, "the missing player's next turn is skipped")
        XCTAssertEqual(room.drawState?.order, order, "the order is kept whole")
        room.notJoining = []
        var results: [Int: PlazaDrawState.Result] = [:]
        play(&room, results: &results)
        XCTAssertNil(results[1], "no result for the skipped turn")
        XCTAssertEqual(results[4]?.drawer, missing, "it draws in the second round")
        XCTAssertNotNil(room[d].state?.endedAt)
    }

    func testClosingThePlazaTakesMeOutAndIDoNotComeBack() {
        var room = Room(["a", "b", "c"])
        start(&room)
        let d = room.drawState!.order[0]
        room.engines[d]!.leave(now: room.now(d), present: room.present(for: d))
        XCTAssertNil(room[d].joined)
        var results: [Int: PlazaDrawState.Result] = [:]
        for _ in 0..<5 {
            room.step(1)
            XCTAssertFalse(room[d].isDrawer, "reopening the plaza does not bring me back")
            XCTAssertNil(room[d].joined)
        }
        play(&room, results: &results)
        XCTAssertNil(results[0]?.word, "the referee passed my turn")
        XCTAssertEqual(results[0]?.drawer, d)
        XCTAssertEqual(results.values.filter { $0.drawer == d }.count, 1, "my second turn was skipped")
        XCTAssertEqual(room[d].state?.draw?.scores[d], 0)
    }

    func testTheRefereeWaitsOutTheWholeTurnForADrawerWhoIsStillHere() {
        var room = Room(["a", "b", "c"])
        start(&room)
        let d = room.drawState!.order[0]
        room.frozen = [d]
        let limit = Int(PlazaDraw.revealSeconds + PlazaDraw.wordSeconds + PlazaDraw.drawSeconds + PlazaDraw.refereeSlack)
        room.step(limit - 2)
        XCTAssertEqual(room.drawState?.turn, 0, "the slack is still running")
        room.step(4)
        XCTAssertEqual(room.drawState?.turn, 1)
        XCTAssertNil(room.drawState?.last?.word)
        XCTAssertNil(room.drawState?.last?.solver)
    }

    func testEightHungDrawersStillEndInsideTheGameLife() {
        let ids = ["a", "b", "c", "d", "e", "f", "g", "h"]
        var room = Room(ids)
        let lockedAt = start(&room, host: "a")
        let opened = room["a"].state!.opensAt
        // Every drawer is here and counted in, but its app hangs on its own turn: only the referee's whole-turn
        // deadline can end the turn.
        for _ in 0..<(Int(PlazaGame.maxLife)) {
            guard let draw = room.drawState, room["b"].state?.endedAt == nil else { break }
            if draw.order.indices.contains(draw.turn) { room.frozen = [draw.order[draw.turn]] }
            room.step(1)
        }
        room.frozen = []
        room.step(2)
        for id in ids {
            let ended = room[id].state?.endedAt
            XCTAssertNotNil(ended, "\(id) saw the end")
            XCTAssertLessThan(ended ?? .infinity, opened + PlazaGame.maxLife)
        }
        XCTAssertGreaterThan(room.base - lockedAt, 8 * 90, "every turn ran to the referee's deadline")
        XCTAssertEqual(room.drawState?.last?.word, nil)
        XCTAssertEqual(room.drawState?.scores.values.reduce(0, +), 0)
    }

    func testASleeperThatWakesStillConnectedDoesNotUndoTheGame() {
        var room = Room(["a", "b", "c"])
        start(&room)
        let d = untilDrawing(&room)
        room.step(2)
        let staleJoins = room.joins(for: d), stalePresent = room.present(for: d)
        room.gone = [d]   // asleep: not ticked, hears nobody, and the others do not see it
        room.step(100)
        let other = room.live.first!
        let newer = room[other].state!
        XCTAssertGreaterThanOrEqual(newer.draw?.turn ?? 0, 2, "the referee ended its turn and more passed")
        XCTAssertNil(newer.endedAt)
        // It wakes while its Mac still lists its teammates, and acts on its old turn before it hears anyone.
        room.gone = []
        let wrote = room.engines[d]!.tick(now: room.now(d), present: stalePresent, joins: staleJoins, connected: true)
        XCTAssertTrue(wrote, "it ends its old turn on its own clock")
        XCTAssertEqual(room[d].state?.draw?.turn, 1)
        room.step()
        let states = room.live.map { room[$0].state }
        XCTAssertEqual(Set(states).count, 1, "one state everywhere")
        let final = states[0]!
        XCTAssertGreaterThanOrEqual(final.draw?.turn ?? 0, newer.draw?.turn ?? 99, "the others' turn won")
        XCTAssertEqual(final.draw?.scores, newer.draw?.scores)
        XCTAssertNil(final.endedAt, "the game is still running")
    }

    // MARK: - A finished game stays finished (review C1, I5)

    /// The state of every machine is nil, nobody draws or holds a phase, second by second.
    private func assertNoGame(_ room: Room, _ ids: [String], seconds: Int, line: UInt = #line) -> Room {
        var room = room
        for _ in 0..<seconds {
            room.step(1)
            for id in ids {
                XCTAssertNil(room[id].state, "\(id) brought a game back at +\(room.base)", line: line)
                XCTAssertFalse(room[id].isDrawer, line: line)
                XCTAssertNil(room[id].drawPhase(now: room.now(id)), line: line)
            }
        }
        return room
    }

    func testAClosedPlazasFrozenQuizNeverBringsAFinishedGameBack() {
        var room = Room(["a", "b", "c"])
        start(&room)
        _ = untilDrawing(&room)
        room.engines["c"]!.leave(now: room.now("c"), present: room.present(for: "c"))
        room.closed = ["c"]   // its last copy (a running quiz) is still heard by everyone
        XCTAssertNil(room["c"].joined)
        XCTAssertNotNil(room["c"].state)
        var results: [Int: PlazaDrawState.Result] = [:]
        play(&room, results: &results)
        XCTAssertEqual(room.live.compactMap { room[$0].state?.endedAt }.count, 2)
        room.step(Int(PlazaGame.endedKeep) + 2)
        room = assertNoGame(room, room.live, seconds: 60)
    }

    func testAClosedPlazasFrozenBombCopyNeverBringsAFinishedGameBack() {
        var room = Room(["a", "b", "c"])
        start(&room, host: "a", kind: .bomb, notJoining: ["c"])
        room.step(2)
        XCTAssertEqual(room["c"].state?.bomb?.round, 1, "c holds the running copy")
        room.closed = ["c"]
        for _ in 0..<120 where room.live.contains(where: { room[$0].state?.endedAt == nil }) { room.step(1) }
        XCTAssertEqual(room.live.compactMap { room[$0].state?.endedAt }.count, 2, "the two players saw the end")
        room.step(Int(PlazaGame.endedKeep) + 2)
        room = assertNoGame(room, room.live, seconds: 60)
    }

    // MARK: - A bomb game nobody plays (the ghost game: a closed plaza sent its running copy for the game's whole life)

    /// Steps until the players `ids` saw the game end.
    private func untilEnded(_ room: inout Room, _ ids: [String]) {
        for _ in 0..<150 where ids.contains(where: { room[$0].state?.endedAt == nil }) { room.step(1) }
        for id in ids { XCTAssertNotNil(room[id].state?.endedAt, "test precondition: \(id) saw the end") }
    }

    func testABombGameNobodyPlaysIsDroppedAfterFiveSecondsAndStaysGone() {
        var room = Room(["a", "b", "c", "d"])
        start(&room, host: "a", kind: .bomb, notJoining: ["d"])
        room.step(2)
        // c closes its plaza mid-game: everyone hears its copy (running, c out) for as long as the game could live.
        room.engines["c"]!.leave(now: room.now("c"), present: room.present(for: "c"))
        room.closed = ["c"]
        // The watcher d misses the end (off the network, its plaza open).
        room.views["d"] = .init(present: [], heard: [])
        untilEnded(&room, ["a", "b"])
        room.step(Int(PlazaGame.endedKeep) + 2)
        XCTAssertNotNil(room["d"].state?.bomb, "test precondition: d still holds the running copy")
        XCTAssertNil(room["d"].state?.endedAt)
        room.views["d"] = nil
        room.step(4)
        XCTAssertNotNil(room["d"].state, "not yet")
        room.step(2)
        room = assertNoGame(room, ["a", "b", "d"], seconds: 90)
    }

    func testTwoLeaversWhoSaidYesDoNotKeepADeadBombGameAlive() {
        var room = Room(["a", "b", "c", "d"])
        start(&room, host: "a", kind: .bomb)
        room.step(2)
        let id = room["a"].state!.id
        for leaver in ["c", "d"] {
            room.engines[leaver]!.leave(now: room.now(leaver), present: room.present(for: leaver))
            room.closed.insert(leaver)
        }
        untilEnded(&room, ["a", "b"])
        room.step(Int(PlazaGame.endedKeep) + 2)
        // Both reopen with the running copy and their yes: each hears the other "playing", and neither is still in the game.
        room.closed = []
        XCTAssertEqual(room["c"].joined, id, "test precondition")
        XCTAssertEqual(room["d"].joined, id, "test precondition")
        XCTAssertNil(room["c"].state?.endedAt)
        room.step(6)
        room = assertNoGame(room, room.live, seconds: 90)
    }

    func testAWatcherAndALeaverKeepABombGameThatIsStillPlayed() {
        var room = Room(["a", "b", "c", "d"])
        start(&room, host: "a", kind: .bomb, notJoining: ["d"])
        room.step(2)
        let id = room["a"].state!.id
        room.engines["c"]!.leave(now: room.now("c"), present: room.present(for: "c"))   // out of the game, still in the plaza
        var seconds = 0
        for _ in 0..<150 where room["a"].state?.endedAt == nil {
            room.step(1)
            seconds += 1
            XCTAssertEqual(room["c"].state?.id, id, "the leaver lost a live game at +\(seconds)")
            XCTAssertEqual(room["d"].state?.id, id, "the watcher lost a live game at +\(seconds)")
        }
        XCTAssertGreaterThan(seconds, Int(PlazaDraw.abandonedAfter) * 2, "test precondition: the game outlasted the limit")
        XCTAssertNotNil(room["d"].state?.endedAt, "and the watcher saw it end")
    }

    func testReturningToThePlazaForgetsARunningGameAndTakesItAgainFromThePlaza() {
        var room = Room(["a", "b", "c"])
        start(&room, host: "a", kind: .bomb)
        room.step(2)
        let id = room["a"].state!.id
        room.engines["c"]!.leave(now: room.now("c"), present: room.present(for: "c"))
        room.closed = ["c"]
        room.step(1)
        // c reopens while the two others still play: it holds nothing for a moment, then watches.
        room.closed = []
        room.engines["c"]!.returned(now: room.now("c"))
        XCTAssertNil(room["c"].state)
        XCTAssertNil(room["c"].joined)
        room.step()
        XCTAssertEqual(room["c"].state?.id, id, "the players in the plaza still play it")
        XCTAssertEqual(room["c"].state?.bomb?.out, ["c"])
        XCTAssertFalse(room["c"].isPlaying)
        XCTAssertNil(room["a"].state?.endedAt, "the game goes on")
        // It closes again, the game ends and is forgotten, and c reopens with nobody around.
        room.closed = ["c"]
        untilEnded(&room, ["a", "b"])
        room.step(Int(PlazaGame.endedKeep) + 2)
        XCTAssertNil(room["c"].state?.endedAt)
        XCTAssertNotNil(room["c"].state, "test precondition: the closed plaza still holds the running copy")
        room.closed = []
        room.views["c"] = .init(present: [], heard: [])
        room.engines["c"]!.returned(now: room.now("c"))
        XCTAssertNil(room["c"].state, "no game to come back to, with or without teammates")
        XCTAssertTrue(room["c"].canOpen(now: room.now("c")))
    }

    func testReturningKeepsAnInvitationAndAResult() {
        var room = Room(["a", "b", "c"])
        XCTAssertTrue(room["a"].open(.bomb, now: room.now("a")))
        room.step()
        room["c"].answer(join: false, now: room.now("c"))
        let id = room["c"].state!.id
        room.engines["c"]!.returned(now: room.now("c"))
        XCTAssertEqual(room["c"].state?.id, id, "a game still recruiting is not one a closed plaza fell behind on")
        XCTAssertEqual(room["c"].declined, id)
        room["b"].answer(join: true, now: room.now("b"))
        for _ in 0..<(Int(PlazaGame.recruitSeconds) + 5) where room["a"].state?.startsAt == nil { room.step(1) }
        untilEnded(&room, ["a", "b", "c"])
        room.engines["c"]!.returned(now: room.now("c"))
        XCTAssertNotNil(room["c"].state?.endedAt, "a result stays for as long as it is shown")
    }

    func testAQuizNobodyPlaysIsDroppedAfterFiveSecondsAndStaysGone() {
        var room = Room(["a", "b", "c", "d"])
        start(&room, notJoining: ["d"])
        _ = untilDrawing(&room)
        room.step(2)
        XCTAssertNotNil(room["d"].state?.draw, "the watcher holds the running quiz")
        // Every player closes the plaza. a had left the game itself and reopens (a fresh watcher of its own stale copy).
        for id in ["a", "b", "c"] { room.engines[id]!.leave(now: room.now(id), present: room.present(for: id)) }
        room.closed = ["b", "c"]
        room.step(4)
        XCTAssertNotNil(room["d"].state, "not yet")
        XCTAssertNotNil(room["a"].state, "not yet")
        room.step(2)
        room = assertNoGame(room, ["a", "d"], seconds: 90)
    }

    func testAMachineThatHearsNoOneKeepsAQuizItCannotJudge() {
        var room = Room(["a", "b", "c", "d"])
        start(&room, notJoining: ["d"])
        room.step(2)
        XCTAssertNotNil(room["d"].state)
        room.views["d"] = .init(present: [], heard: [])
        room.step(30)
        XCTAssertNotNil(room["d"].state, "it hears nobody, so it knows nothing about who plays")
    }

    func testTheHostIsAlwaysAmongThePlayersEvenWhenItsIdSortsLast() {
        var room = Room(["a", "b", "c", "d", "e", "f", "g", "h", "z"])
        start(&room, host: "z")
        let players = room["z"].state?.players ?? []
        XCTAssertEqual(players.count, PlazaDraw.maxPlayers)
        XCTAssertTrue(players.contains("z"), "the host is in its own game")
        let seed = room["z"].state?.seed ?? 0
        let others = PlazaGame.drawn(["a", "b", "c", "d", "e", "f", "g", "h", "z"], seed: seed).filter { $0 != "z" }.prefix(PlazaDraw.maxPlayers - 1)
        XCTAssertEqual(players, (["z"] + others).sorted(), "the other places are drawn from the seed; the list stays sorted")
    }

    // MARK: - Follow-up (Ruling 18)

    func testADroppedQuizComesBackWhenItsPlayersAreHeardAgain() {
        var room = Room(["a", "b", "c", "d", "e"])
        start(&room, notJoining: ["d", "e"])
        _ = untilDrawing(&room)
        let id = room["d"].state!.id
        // d hears only e, a non-player that relays the running copy: for 6 s no player of the game is in d's view.
        room.views["d"] = .init(present: ["e"], heard: ["e"])
        room.step(6)
        XCTAssertNil(room["d"].state, "dropped")
        room.step(10)
        XCTAssertNil(room["d"].state, "e's relayed copy alone does not bring it back")
        room.views["d"] = nil
        room.step(2)
        XCTAssertEqual(room["d"].state?.id, id, "the players are heard playing: it shows the quiz again")
        XCTAssertNil(room["d"].state?.endedAt)
        room.step(30)
        XCTAssertEqual(room["d"].state?.id, id)
    }

    func testAnEndedCopyOfAFinishedGameIsRefusedOnceTheGameIsForgotten() {
        var room = Room(["a", "b", "c"])
        start(&room)
        var results: [Int: PlazaDrawState.Result] = [:]
        play(&room, results: &results)
        var late = room["a"].state!
        XCTAssertNotNil(late.endedAt)
        room.step(Int(PlazaGame.endedKeep) - 2)
        XCTAssertNotNil(room["a"].state, "test precondition: still shown")
        room.step(4)
        XCTAssertNil(room["a"].state)
        // A sleeper wakes and writes an ended copy of its stale state: another ranking card must not appear.
        late.endedAt = room.base
        late.draw?.scores = ["a": 0, "b": 0, "c": 10]
        XCTAssertFalse(room.engines["a"]!.learn(late, from: "c", now: room.now("a")))
        XCTAssertNil(room["a"].state)
    }

    func testAPlayerThatHearsALeaverButNotTheOtherPlayerWritesNothingAndStepsOut() {
        var room = Room(["a", "b", "c"])
        start(&room)
        _ = untilDrawing(&room)
        room.engines["c"]!.leave(now: room.now("c"), present: room.present(for: "c"))   // c closed the plaza, still connected
        room.step(1)
        let id = room["a"].state!.id
        room.views["a"] = .init(present: ["c"], heard: ["c"])
        let wrote = room.wrote["a"] ?? 0
        room.step(9)
        XCTAssertEqual(room.wrote["a"] ?? 0, wrote, "it writes nothing, not an end for lack of players")
        XCTAssertNil(room["b"].state?.endedAt, "b's game goes on")
        room.step(6)
        XCTAssertEqual(room.wrote["a"] ?? 0, wrote)
        XCTAssertEqual(room["a"].lostConnection, id)
        XCTAssertTrue(room["a"].lostWithTeammates, "it hears a teammate: the plaza must not say the connection is gone")
    }

    func testHearingNobodyIsALostConnectionWithNoTeammates() {
        var room = Room(["a", "b", "c"])
        start(&room)
        room.cutOff = ["c"]
        room.step(12)
        XCTAssertNotNil(room["c"].lostConnection)
        XCTAssertFalse(room["c"].lostWithTeammates)
    }

    // MARK: - One machine's partial view (review I2)

    func testAPlayerThatHearsOnlyANonPlayerWritesNothingAndStepsOut() {
        var room = Room(["a", "b", "c", "d"])
        start(&room, notJoining: ["d"])
        let id = room["c"].state!.id
        _ = untilDrawing(&room)
        room.views["c"] = .init(present: ["d"], heard: ["d"])
        let wrote = room.wrote["c"] ?? 0
        room.step(9)
        XCTAssertNil(room["c"].lostConnection)
        room.step(6)
        XCTAssertEqual(room.wrote["c"] ?? 0, wrote, "it wrote nothing")
        XCTAssertEqual(room["c"].lostConnection, id)
        XCTAssertNil(room["c"].joined)
        for other in ["a", "b"] {
            XCTAssertNil(room[other].state?.endedAt, "the others' game goes on")
            XCTAssertNotNil(room[other].joined)
        }
    }

    func testTeammatesHeardByHelloBeforeTheirPresenceDoNotEndTheGame() {
        var room = Room(["a", "b", "c"])
        start(&room)
        _ = untilDrawing(&room)
        room.views["c"] = .init(present: [], heard: ["a", "b"])
        room.step(1)
        room.views["c"] = nil
        room.step(60)
        for id in room.live { XCTAssertNil(room[id].state?.endedAt, "\(id)") }
        XCTAssertNotNil(room.drawState)
    }

    func testTheGameEndsThreeSecondsAfterTheOtherPlayerLeftIt() {
        var room = Room(["a", "b"])
        start(&room, host: "a")
        _ = untilDrawing(&room)
        room.engines["b"]!.leave(now: room.now("b"), present: room.present(for: "b"))
        XCTAssertNil(room["b"].joined)
        room.step()
        room.step(2)
        XCTAssertNil(room["a"].state?.endedAt, "not before 3 s")
        room.step(1)
        XCTAssertNotNil(room["a"].state?.endedAt, "at 3 s")
        XCTAssertNotNil(room["b"].state?.endedAt, "and the other hears it")
    }

    private func phaseValue(_ p: PlazaDrawPhase?) -> (String, TimeInterval)? {
        switch p {
        case .countdown(let l): ("countdown", l)
        case .reveal(let l): ("reveal", l)
        case .entry(let l): ("entry", l)
        case .drawing(let l): ("drawing", l)
        case .over: ("over", 0)
        case nil: nil
        }
    }

    private func assertPhase(_ room: Room, _ name: String, about left: TimeInterval, line: UInt = #line) {
        for id in room.live {
            guard let (n, l) = phaseValue(room[id].drawPhase(now: room.now(id))) else { return XCTFail("\(id) has no phase", line: line) }
            XCTAssertEqual(n, name, "\(id)", line: line)
            XCTAssertTrue(l >= max(0, left - 1) && l <= left, "\(id): \(name) left \(l), expected about \(left)", line: line)
        }
    }

    func testThePhaseCountsFromWhenThisMachineLearnedIt() {
        let seed = (1...200).first { PlazaDraw.order(players: ["a", "b", "c"], seed: UInt64($0))[0] == "b" }.map(UInt64.init)!
        var room = Room(["a", "b", "c"], skew: ["a": 14, "b": -45, "c": 0], seed: seed)
        start(&room)
        assertPhase(room, "countdown", about: PlazaGame.countdownSeconds)
        let d = untilDrawing(&room)
        XCTAssertEqual(d, "b")
        assertPhase(room, "drawing", about: PlazaDraw.drawSeconds)
        room.step(30)
        assertPhase(room, "drawing", about: PlazaDraw.drawSeconds - 30)
        XCTAssertTrue(room[d].guess(word, from: "a", now: room.now(d), playing: Set(room.live)))
        room.step()
        assertPhase(room, "reveal", about: PlazaDraw.revealSeconds)
    }

    // MARK: - Old copies, isolation, life

    func testACopyWithoutTheDrawPayloadIsNeverPlayedOrRefereed() {
        var room = Room(["a", "b", "c"])
        XCTAssertTrue(room["c"].open(.draw, now: room.now("c")))
        room.step()
        let recruiting = room["c"].state
        for id in ["a", "b"] { room[id].answer(join: true, now: room.now(id)) }
        for _ in 0..<(Int(PlazaGame.recruitSeconds) + 5) where room["c"].state?.startsAt == nil { room.step(1) }
        var stripped = room["c"].state!
        stripped.draw = nil
        var old = PlazaGameEngine(me: "a")
        old.learn(recruiting, from: "c", now: room.now("a"))
        old.answer(join: true, now: room.now("a"))
        XCTAssertNotNil(old.joined)
        old.learn(stripped, from: "c", now: room.now("a"))
        XCTAssertEqual(old.state, stripped)
        let before = old.state
        for _ in 0..<150 {
            room.base += 1
            XCTAssertFalse(old.tick(now: room.now("a"), present: ["b", "c"], joins: ["b", "c"]))
            XCTAssertNil(old.drawPhase(now: room.now("a")))
        }
        XCTAssertEqual(old.state, before)
    }

    func testAnIsolatedMachineWritesNothingAndStepsOut() {
        var room = Room(["a", "b", "c"])
        start(&room)
        let d = room.drawState!.order[0]
        let before = room[d].state
        room.cutOff = [d]
        room.step(9)
        XCTAssertNil(room[d].lostConnection)
        room.step(2)
        XCTAssertEqual(room[d].state, before, "it wrote nothing")
        XCTAssertNil(room[d].joined)
        XCTAssertEqual(room[d].lostConnection, before?.id)
    }

    func testEightTurnsWithTheRefereeEveryTimeStayInsideTheGameLife() {
        let ids = ["a", "b", "c", "d", "e", "f", "g", "h"]
        var room = Room(ids)
        start(&room, host: "a")
        let opened = room["a"].state!.opensAt
        XCTAssertEqual(room.drawState?.order.count, 8)
        // The newest turn any machine holds: a cut-off drawer's own copy stays on its turn, and one that just came back lags until it hears.
        func running() -> PlazaDrawState? { room.live.compactMap { room[$0].state?.draw }.max { $0.turn < $1.turn } }
        for _ in 0..<8 {
            guard let turn = running()?.turn, let d = running()?.order[safe: turn] else { break }
            room.cutOff = [d]
            for _ in 0..<30 where running()?.turn == turn && room.live.contains(where: { room[$0].state?.endedAt == nil }) { room.step(1) }
        }
        room.cutOff = []
        room.step(2)
        for id in ids {
            let ended = room[id].state?.endedAt
            XCTAssertNotNil(ended, "\(id) saw the end")
            XCTAssertLessThan(ended ?? .infinity, opened + PlazaGame.maxLife)
        }
    }

    // MARK: - The ranking card (shown `rankingSeconds` from when this Mac saw the end, or until it is closed)

    private func playedOut(_ room: inout Room) {
        start(&room)
        var results: [Int: PlazaDrawState.Result] = [:]
        play(&room, results: &results)
    }

    func testTheRankingIsNotShownBeforeTheEndAndNeverForABombGame() {
        var room = Room(["a", "b", "c"])
        start(&room)
        _ = untilDrawing(&room)
        for id in room.live {
            XCTAssertFalse(room[id].showsDrawRanking(now: room.now(id)), id)
            XCTAssertFalse(room[id].closeDrawRanking(now: room.now(id)), "nothing to close")
        }
        var bomb = Room(["a", "b"])
        start(&bomb, host: "a", kind: .bomb)
        for _ in 0..<200 where bomb["a"].state?.endedAt == nil { bomb.step(1) }
        XCTAssertNotNil(bomb["a"].state?.endedAt, "test precondition")
        XCTAssertFalse(bomb["a"].showsDrawRanking(now: bomb.now("a")))
    }

    func testTheRankingShowsForTwentySecondsWhileTheEndedGameIsStillHeld() {
        var room = Room(["a", "b", "c"])
        playedOut(&room)
        for id in room.live { XCTAssertTrue(room[id].showsDrawRanking(now: room.now(id)), id) }
        room.step(Int(PlazaDraw.rankingSeconds) - 1)
        for id in room.live { XCTAssertTrue(room[id].showsDrawRanking(now: room.now(id)), id) }
        room.step(1)
        for id in room.live {
            XCTAssertFalse(room[id].showsDrawRanking(now: room.now(id)), id)
            XCTAssertNotNil(room[id].state?.endedAt, "the ended game is still held and passed on")
        }
        room.step(Int(PlazaGame.endedKeep))
        for id in room.live { XCTAssertFalse(room[id].showsDrawRanking(now: room.now(id)), id) }
    }

    /// A Mac whose clock runs behind the one that ended the game kept the ended game (and its card) up to a minute longer: the card counts
    /// on its own clock from when it saw the end, not from the end's stamp.
    func testAClockThatRunsBehindShowsTheRankingNoLonger() {
        let seen = Date(timeIntervalSince1970: 1_800_000_100)
        var s = PlazaGameState(id: "b@1", kind: PlazaGameKind.draw.rawValue, host: "b", opensAt: 1_800_000_000)
        s.startsAt = 1_800_000_030
        s.players = ["a", "b"]
        s.endedAt = seen.timeIntervalSince1970 + 45   // stamped by a clock 45 s ahead of mine
        s.draw = PlazaDrawState(order: ["a", "b"], turn: 2, step: 9, scores: ["a": 5, "b": 10], last: .init(turn: 1, drawer: "b", word: word, solver: "a"))
        var engine = PlazaGameEngine(me: "a")
        XCTAssertTrue(engine.learn(s, from: "b", now: seen))
        XCTAssertTrue(engine.showsDrawRanking(now: seen))
        XCTAssertTrue(engine.showsDrawRanking(now: seen.addingTimeInterval(PlazaDraw.rankingSeconds - 1)))
        let later = seen.addingTimeInterval(PlazaDraw.rankingSeconds)
        engine.learn(s, from: "b", now: later)
        XCTAssertNotNil(engine.state?.endedAt, "test precondition: my clock still holds the ended game")
        XCTAssertFalse(engine.showsDrawRanking(now: later))
    }

    func testClosingTheRankingHidesItOnThatMacOnlyAndForGood() {
        var room = Room(["a", "b", "c"])
        playedOut(&room)
        XCTAssertTrue(room["a"].closeDrawRanking(now: room.now("a")))
        XCTAssertFalse(room["a"].showsDrawRanking(now: room.now("a")))
        XCTAssertFalse(room["a"].closeDrawRanking(now: room.now("a")), "nothing left to close")
        room.step(5)
        XCTAssertFalse(room["a"].showsDrawRanking(now: room.now("a")), "hearing the ended game again does not bring it back")
        XCTAssertTrue(room["b"].showsDrawRanking(now: room.now("b")), "closing is this Mac's own")
        XCTAssertEqual(room["a"].state, room["b"].state, "closing writes nothing shared")
    }
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
