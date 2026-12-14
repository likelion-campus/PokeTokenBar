# Plaza Flag Game, Stage 1 Rework: Follow the Sequence — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Rework the solo try of "청기백기" (`--flags-solo`) from one-flag calls with tricks to the owner's new rules (spec §3): Mr. Mime shows a sequence of 2 + k flags in round k, then everyone types it back with ← and → within flags × 1 s + 1 s.

**Architecture:** The round list, one player's run, the end rule and the bots stay pure values over integer game milliseconds. Stage 2 can feed the end rule from presence, because it reads per-seat standings (rounds passed, out or not), which are what spec §4 sends. `PlazaFlagPlay` keeps its controller-facing surface (`solo`, `start`, `stop`, `hint`, `onEnded`, `onFinished`, `loadPictures`), so the window controller, the scene, the actor, the layout and the art are not touched. `PlazaFlagShow` changes in two places: the caller holds up one side or none, and a per-seat dots label is added.

**Tech Stack:** Swift 6 (SwiftPM), XCTest; shared sources under `Sources/PokeTokenBar/Team` (Mac and Windows); SpriteKit only in the Mac-only render test.

**Spec:** `docs/superpowers/specs/2026-12-14-plaza-flag-game-design.md` (Korean, binding). §3 is rewritten; §4, §5.2 and §9 are adjusted. The stage 1 plan is `docs/superpowers/plans/2026-12-14-plaza-flag-game-solo.md`, and its ledger is `.superpowers/sdd/2026-12-14-plaza-flag-game-solo/progress.md` (rulings F1–F4 still hold).

**Order:** Every commit must pass filter F, so the build stays green throughout. Tasks 1–2 add the new pure values beside the old ones. Task 3 swaps the judge and the play in one step and deletes the old call code. Task 4 adds the dots and the round in the top line, then renders for the owner.

**Not in this plan (stage 2, unchanged):** shared state and presence, the dealer, watchers, `PlazaGameKind.flags`, the menu row, the invitation and §3.5's lines, TEAM.md, captures, the Windows selftest, the release, the PR. Also carried unchanged: the final review's M4 (construction attaches nodes before `start()`), M5b/c (actor by reference; per-seat press source) and M6 (mutual exclusion with team games).

## Global Constraints

- Work only in `.worktrees/race-design` (branch `feat/plaza-flag-game`). Never use bare `git stash`. Every `gh` call passes `--repo likelion-campus/PokeTokenBar`.
- Commits are English Conventional Commits. Implementers sign `Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>`.
- Shared sources under `Sources/PokeTokenBar/Team` import only `Foundation`/`Observation` and draw only through `PlazaStage`/`PlazaNode`/`PlazaSprite` (`SharedSourcesScanTests`). Hangul literals appear only in `Team/TeamLocalization.swift` (`TeamLocalizationTests`). The game's strings go in its existing flag `extension L` at the end of that file. `@MainActor` tests are `async`, and a test that builds `PlazaScene(` calls `pinPlazaClock(scene)`.
- The round list and the bots use integer arithmetic only, from `PlazaSplitMix64`, so the Mac and Windows agree. The round list is pinned by hash tests. No decision may depend on `Set` or `Dictionary` iteration order: seats, runs and standings are arrays in seat order. Nothing has shipped, so rewriting the pins needs no `flags2` (spec §10).
- No pixel art drawn in code. The progress dots are the text glyphs ● and ○ drawn by `CameraText`, and the time bar stays flat-colour UI.
- Never take keyboard focus, launch the app or open windows in tests (`PlazaHeadlessStage`, `PlazaHeadlessShell`). Looks are checked through the env-gated offscreen render (Task 4).
- Race files (`Team/Plaza/Race/`) are not edited; `PlazaRaceStars` and `CameraText` are used as they are. Another agent's race rework touches `PlazaScene.swift` and `PlazaWindowController.swift`. **This plan edits neither**, nor `PlazaActor.swift`, `PlazaFlagLayout.swift` or `PlazaFlagArt.swift`.
- No new timer. With no game running, the plaza does what it did.
- One `swift build`/`swift test` at a time. Filter **F** must pass before every commit:
  `swift test --filter 'PlazaFlag|PlazaGame|PlazaRace|PlazaHUDMenus|PlazaWindow|PlazaScene|TeamWire|TeamSession|TeamRuntime|SpriteKit|Mirror|Sweep|TeamLocalization|ScanTests|GuardTests|GateTests|TestIsolationTests|SharedSources|PopoverParity|ToolLaunchArgument|AppWiring'`
  New test classes are named `PlazaFlag…` so that F covers them.

## Review Focus

1. **The window is hidden or minimised through the end, then shown.** The picture freezes at the moment the deciding round's last result came in, not at the frame that found the end. A winner who passed is not drawn grey because later rounds' windows closed while the window was hidden. The banner runs once and lasts 5 s from the frame that showed it. (Task 3: `testAnEndFoundLateFreezesOnItsOwnMoment`, `testAHiddenWindowCatchesUpOnce`.)
2. **Two presses between frames** (fast tapping at the 0.3 s floor). Both count, in order. (Task 3: `testTwoPressesAtTheSameMomentBothCount`, `testTwoQuickPressesBetweenFramesBothCount`.)
3. **A held arrow.** Key repeats never enter extra flags, so blue-blue needs two presses. (Task 3: `testAHeldArrowRepeatsDoNotCount`.)
4. **The last player finishes early.** The game ends at the moment that round's last result is in, not when the window closes. It never ends while some seat's result for that round is unknown. (Task 2: `testTheEndWaitsForEveryResultOfTheRound`; Task 3: `testTheLastOneFinishingEndsTheGameAtOnce`.)
5. **The chat field is open across an input window.** The round runs on; I am late at the window's end; the end keeps the field's keyboard. (Task 3: the controller test `testTypingInTheChatFieldLetsCallsRunAndTheEndKeepsItsFocus`, moved to `rounds`.)

## File Structure

| File (under `Sources/PokeTokenBar/Team/Plaza/Flag/` unless noted) | Change |
|---|---|
| `PlazaFlag.swift` | Task 1 adds the round numbers; Task 3 deletes the call, trick and countdown numbers |
| `PlazaFlagRounds.swift` (new, Task 1) | `PlazaFlagRound` and the seeded list |
| `PlazaFlagCalls.swift` | deleted in Task 3 |
| `PlazaFlagJudge.swift` | Task 2: `PlazaFlagStanding`, `PlazaFlagEnd.ending`. Task 3: `PlazaFlagRun` per round, `PlazaFlagProgress`; the old `outcome`/`endsAt` go |
| `PlazaFlagBots.swift` | Task 2: span bots on rounds. Task 3: `accuracy` and the call version go |
| `PlazaFlagShow.swift` | Task 3: flags as `PlazaFlagSide?`. Task 4: the dots label |
| `PlazaFlagPlay.swift` | Task 3: runs on rounds. Task 4: dots and the round in `hint` |
| `Team/TeamLocalization.swift` | Task 4: `plazaFlagStatus(round:remaining:)`, `plazaFlagProgress(done:total:)` |
| `scripts/plaza-dev.sh`, the solo plan | Task 4: the rules text and a superseded note |

Coordinates and clocks are as in the solo plan. **Game time** is `Int` ms: 0 is the end of the 3-2-1, negative during it. **Rounds are 0-based in code**: round index `i` shows `3 + i` flags. The screen's "N판" is `i + 1`.

---

### Task 1: The round list

**Files:**
- Create: `Flag/PlazaFlagRounds.swift`
- Modify: `Flag/PlazaFlag.swift` (add constants; delete nothing yet)
- Test: `Tests/PokeTokenBarTests/PlazaFlagRoundsTests.swift`

**Interfaces:**
- Produces:

```swift
// PlazaFlag (added)
static let maxRounds = 20                                    // passing the last crowns everyone left (spec §3.4)
static let firstFlags = 3                                    // round index i shows firstFlags + i flags
static let firstShowAt = 1000                                // round 0's first flag rises, ms after "1"
static let firstStep = 600, stepPercent = 95, minStep = 300  // ms per shown flag; × 95 % a round; floor
static let raisedPercent = 75                                // of a step the flag is up (0.45 of 0.6 s)
static let inputPerFlag = 1000, inputExtra = 1000            // the input window: flags × 1 s + 1 s
static let rest = 1000
static let pressFlash = 300                                  // a player's flag stays up after a press

struct PlazaFlagRound: Equatable, Sendable {
    let flags: [PlazaFlagSide]
    let showAt: Int                  // game ms: the first flag rises
    let step: Int                    // ms per flag: up for `up`, then down
    var up: Int { get }              // step * raisedPercent / 100
    var inputAt: Int { get }         // showAt + flags.count * step
    var deadline: Int { get }        // inputAt + flags.count * inputPerFlag + inputExtra
    var next: Int { get }            // deadline + rest: the following round's showAt
    var limit: Int { get }           // deadline − inputAt
    func shown(at ms: Int) -> PlazaFlagSide?   // flags[j] in [showAt + j·step, showAt + j·step + up); else nil
}

enum PlazaFlagRounds {
    static func make(seed: UInt64) -> [PlazaFlagRound]                            // maxRounds rounds
    static func current(at ms: Int, in rounds: [PlazaFlagRound]) -> Int           // latest round whose show began; 0 before the first
    static func index(answering ms: Int, in rounds: [PlazaFlagRound]) -> Int?     // the round whose [inputAt, deadline) holds ms
}
```

- [ ] **Step 1: Write the failing tests.**

```swift
final class PlazaFlagRoundsTests: XCTestCase {
    private let seeds: [UInt64] = (0..<2000).map { UInt64($0) &* 0x9E37_79B9 }
    static func text(_ r: [PlazaFlagRound]) -> String   // one line a round: "showAt step up inputAt deadline next BWWB…"

    func testTheSameSeedMakesTheSameRounds() { /* make(7) == make(7); make(7) != make(8) */ }
    func testRoundKShowsTwoPlusKFlags() { /* every seed: count 20; rounds[i].flags.count == 3 + i */ }
    func testTheShowSpeedsUpToItsFloor() {
        let r = PlazaFlagRounds.make(seed: 1)
        XCTAssertEqual(r.prefix(4).map(\.step), [600, 570, 541, 513])
        XCTAssertEqual(r[13].step, 304); XCTAssertTrue(r.dropFirst(14).allSatisfy { $0.step == 300 })
        XCTAssertEqual(r[0].up, 450); XCTAssertEqual(r[1].up, 427); XCTAssertEqual(r[19].up, 225)
    }
    func testTheTimelineOfARound() {
        // seed 1: r[0] showAt 1000, inputAt 2800, deadline 6800, next 7800; r[1].showAt 7800, inputAt 10080, deadline 15080;
        // r[19].deadline 378_054; every seed (first 200): r[i].next == r[i+1].showAt; limit == flags.count * 1000 + 1000
    }
    func testWhatTheCallerHoldsUp() {
        let r = PlazaFlagRound(flags: [.blue, .white, .white], showAt: 1000, step: 600)
        // shown(999) nil; 1000 .blue; 1449 .blue; 1450 nil; 1600 .white; 2049 .white; 2050 nil; 2200 .white; 2649 .white; 2650 nil; 2800 nil
    }
    func testWhichRoundAMomentBelongsTo() {
        // seed 3: current(-1) 0; current(r[1].showAt - 1) 0; current(r[1].showAt) 1; current(10_000_000) 19
        // index(answering:): nil at r[0].inputAt - 1; 0 at r[0].inputAt; nil at r[0].deadline; 1 at r[1].inputAt
    }
    func testBlueAndWhiteAreEven() { /* over all seeds the blue share of all flags is in 0.47...0.53 */ }
    /// Pinned so the Mac and Windows make the same rounds. IF THIS FAILS after the game has shipped, a change needs `flags2` (spec §10).
    func testPinnedRounds() { /* sha256Hex(text(make(seed))) for seeds 1, 42, 0xDEAD_BEEF */ }
    func testPinnedRoundDigest() { /* sha256 of the 2,000 per-seed hashes joined */ }
}
```

- [ ] **Step 2: Run** `swift test --filter PlazaFlagRoundsTests` and confirm it FAILS with `PlazaFlagRounds` not found.

- [ ] **Step 3: Implement.** Use the generator `PlazaSplitMix64(seed: seed ^ 0x464C_4147)`. Draw round by round, flag by flag: `next() % 2 == 0` is blue. Each round draws a **fresh** sequence; it does not extend the previous one. `step₀ = firstStep`, `stepᵢ₊₁ = max(minStep, stepᵢ * stepPercent / 100)` (integer division). `showAt₀ = firstShowAt` and `showAtᵢ₊₁ = nextᵢ`.

- [ ] **Step 4: Run** the tests. Everything except the pins should PASS. Write the four hashes into the tests and run again; all should PASS. Inject `% 2 == 0` → `% 2 == 1`; `testPinnedRoundDigest` must FAIL. Restore it.

- [ ] **Step 5: Run F, then commit** `feat(team): make the flag game's seeded round list`.

---

### Task 2: The bots and the end rule on rounds

**Files:**
- Modify: `Flag/PlazaFlagBots.swift` (add beside the call version), `Flag/PlazaFlagJudge.swift` (add `PlazaFlagStanding` and `PlazaFlagEnd.Ending`/`ending`; the old `outcome` stays until Task 3)
- Test: `Tests/PokeTokenBarTests/PlazaFlagBotsTests.swift` (append; the old five stay until Task 3), `Tests/PokeTokenBarTests/PlazaFlagEndTests.swift` (new)

**Interfaces:**
- Consumes: `PlazaFlagRound`, `PlazaFlagRounds` (Task 1)
- Produces:

```swift
/// One seat as its own PC knows it (what spec §4's presence carries): rounds passed in a row from round 0, and whether it fell
/// (wrong, late or left) in round `passed`.
struct PlazaFlagStanding: Equatable, Sendable { var passed: Int; var out: Bool }

extension PlazaFlagEnd {   // Outcome is reused as is
    struct Ending: Equatable, Sendable { let round: Int; let outcome: Outcome }
    /// The first round k that every seat has settled (passed > k, or out with passed <= k) and that leaves at most one with
    /// passed > k; or the last round once settled. nil while a seat's result for that round is unknown. Seat order is kept.
    static func ending(ids: [String], standings: [PlazaFlagStanding], lastRound: Int) -> Ending?
}

enum PlazaFlagBots {   // added; species unchanged
    static let spans = [4, 5, 5, 6, 6, 7, 8]          // flags bot 0...6 holds reliably
    static let slipPercent = 3, overPercent = 35       // a round's miss chance: 3 %, plus 35 points per flag over the span
    /// One array per round: the presses in order, cut at a miss.
    static func presses(seed: UInt64, bot: Int, rounds: [PlazaFlagRound]) -> [[PlazaFlagPress]]
}
```

- [ ] **Step 1: Write the failing tests.** In `PlazaFlagEndTests`, `s(_ passed: Int, _ out: Bool)` builds a standing, and ids are `a b c`. `(k, outcome)` below is shorthand for `PlazaFlagEnd.Ending(round: k, outcome: outcome)`.

```swift
final class PlazaFlagEndTests: XCTestCase {
    func testTheLastOneStandingWins() { /* [s(1,true), s(3,false), s(2,true)], last 19 → (2, .winners(["b"])) */ }
    func testTheEndWaitsForEveryResultOfTheRound() {
        // ids a b: [s(1,true), s(1,false)] → nil (b is still in round 1); [s(1,true), s(2,false)] → (1, .winners(["b"]));
        // [s(1,true), s(1,true)] → (1, .draw(["a", "b"]))
    }
    func testFallingTogetherIsADraw() { /* [s(2,true), s(2,true), s(1,true)] → (2, .draw(["a", "b"])) */ }
    func testPassingTheLastRoundCrownsEveryoneLeft() { /* [s(20,false), s(8,true), s(20,false)], last 19 → (19, .winners(["a", "c"])) */ }
    func testTwoOrMoreLeftGoOn() { /* [s(5,false), s(5,false)] → nil */ }
    func testLeavingCountsAsAFall() { /* [s(5,false), s(4,true)] → (4, .winners(["a"])); [s(4,false), s(4,true)] → nil */ }
}
```

Append to `PlazaFlagBotsTests` (new names; the old five stay):
  - `testBotsAreSeededPerBotAndRound`: the same `(seed, bot)` gives equal results; bot 0 differs from bot 1; seed 9 differs from seed 10; the count equals the number of rounds.
  - `testABotMissesAboutAsOftenAsItsSpanSays`: over seeds 0..<400, for each bot, a round is a miss when its presses are fewer than its flags or any press is wrong. Rounds with `flags.count <= span` have a miss share in 0.01...0.05. Rounds with `flags.count == span + 1` have a share in 0.30...0.46. Rounds with `flags.count >= span + 3` always miss.
  - `testAMissIsTheWrongFlagOrStopping`: over seeds 0..<100 for bot 0, both kinds happen. In a wrong round, every press before the last matches its flag and the last is `flags[j].other`.
  - `testPressesFallInTheInputWindowInOrder`: for every bot and seeds 0..<100, `inputAt <= at < deadline`, strictly ascending within a round.
  - `testEveryBotFallsByTheNinthRound`: for every bot and seeds 0..<200, some round with index ≤ 8 is a miss. This is what bounds a solo game at about 110 s.

- [ ] **Step 2: Run** `swift test --filter 'PlazaFlagEndTests|PlazaFlagBotsTests'` and confirm it FAILS.

- [ ] **Step 3: Implement.**
  - **`ending`.** For k in 0...lastRound, iterate `zip(ids, standings)`. If any seat is unsettled at k, return nil. A seat is settled when `passed > k || (out && passed <= k)`. Survivors are the seats with `passed > k`. One survivor is `.winners`. None is `.draw` of the seats with `out && passed == k`. When `k == lastRound`, return `.winners(survivors)`. Otherwise go to the next k.
  - **Bots.** Each round uses its own generator, `PlazaSplitMix64(seed: seed ^ (UInt64(bot + 1) << 40) ^ UInt64(round))`. Draw in this order. First, `miss = next() % 100 < min(100, slipPercent + overPercent * max(0, n − spans[bot]))`. Second, `at = next() % n`. Third, `wrongKey = next() % 2 == 0`. The first press is at `inputAt + 300 + next() % 400`, and each later one is `200 + next() % 300` after the one before. On a miss at flag `at`, the bot presses `flags[at].other` when `wrongKey` and stops there; otherwise it stops before `at`.

- [ ] **Step 4: Run** the tests; they should PASS. Then inject two faults, one at a time. First, drop the settled check in `ending`; `testTheEndWaitsForEveryResultOfTheRound` must FAIL. Second, drop `max(0, …)` in the miss chance; `testABotMissesAboutAsOftenAsItsSpanSays` must FAIL. Restore each.

- [ ] **Step 5: Run F, then commit** `feat(team): roll span bots and end flag games on round standings`.

---

### Task 3: The game follows the sequence

**Files:**
- Modify: `Flag/PlazaFlagJudge.swift`, `Flag/PlazaFlagBots.swift`, `Flag/PlazaFlag.swift`, `Flag/PlazaFlagShow.swift`, `Flag/PlazaFlagPlay.swift`
- Delete: `Flag/PlazaFlagCalls.swift`, `Tests/PokeTokenBarTests/PlazaFlagCallsTests.swift`
- Test: rewrite `PlazaFlagJudgeTests.swift` and `PlazaFlagPlayTests.swift`; edit `PlazaFlagBotsTests.swift`, `PlazaFlagShowTests.swift`, `PlazaFlagControllerTests.swift` and `PlazaFlagRenderTests+Mac.swift`

**Interfaces:**
- Consumes: Tasks 1–2
- Produces:

```swift
struct PlazaFlagProgress: Equatable, Sendable { let done: Int; let total: Int }

/// One player's counted presses per round, judged against the round list.
struct PlazaFlagRun: Equatable, Sendable {
    enum Verdict: Equatable, Sendable { case pass, wrong, late }
    struct Event: Equatable, Sendable { let round: Int; let verdict: Verdict; let at: Int }   // `at`: when it shows
    private(set) var presses: [[PlazaFlagPress]]
    init(roundCount: Int)                                    // me: nothing pressed
    init(presses: [[PlazaFlagPress]])                        // a bot: known in advance
    /// Counts `side` as the next flag of the round whose input window holds `ms`. False: outside every window (3-2-1, show, rest,
    /// after the last), the round already complete, or already out. A wrong side is counted and is the fall.
    mutating func press(_ side: PlazaFlagSide, at ms: Int, rounds: [PlazaFlagRound]) -> Bool
    func events(rounds: [PlazaFlagRound], at ms: Int) -> [Event]           // each round's result shown by ms, up to the first failure
    func out(rounds: [PlazaFlagRound], at ms: Int) -> Event?
    func standing(rounds: [PlazaFlagRound], at ms: Int) -> PlazaFlagStanding
    func raised(rounds: [PlazaFlagRound], at ms: Int) -> PlazaFlagSide?    // the latest press with at <= ms < at + pressFlash; nil once out
    func progress(rounds: [PlazaFlagRound], at ms: Int) -> PlazaFlagProgress?   // in a window, not out, not complete
    func showing(rounds: [PlazaFlagRound], at ms: Int) -> Verdict?         // latest event shown in [at, at + verdictShow)
}

// PlazaFlagFrame: `var caller: PlazaFlagSide? = nil`; `big` holds only "3", "2", "1".
// PlazaFlagShow: `func shown(seat: Int?) -> PlazaFlagSide?` (nil seat: the caller).
// PlazaFlagPlay: `let rounds: [PlazaFlagRound]` replaces `calls`;
//   init(seed:seats:me:presses: [[[PlazaFlagPress]]?], scene:art:uptime:reduceMotion:)   (presses: seat → round → presses; nil for me)
```

- [ ] **Step 1: Rewrite `PlazaFlagJudgeTests`, which will fail.** It covers the run only; the end tests now live in `PlazaFlagEndTests`. `s(_:_:)` builds a standing, as in `PlazaFlagEndTests`, and `Event(r, v, at)` is shorthand for `Event(round:verdict:at:)`. Two rounds are built by hand: `r0 = PlazaFlagRound(flags: [.blue, .white, .blue], showAt: 0, step: 600)` has input 1800..<5800 and next 6800, and `r1 = PlazaFlagRound(flags: [.white, .white, .blue, .white], showAt: 6800, step: 570)` has input 9080..<14080.
  - `testPressesFollowTheSequenceAndPassAtTheLast`: blue at 2000, white at 2300 and blue at 2600 all return true. `events(at: 2600) == [Event(round: 0, verdict: .pass, at: 2600)]`. `standing(at: 2599) == s(0, false)` and `standing(at: 2600) == s(1, false)`.
  - `testAWrongKeyIsOutAtOnce`: blue at 2000 then blue at 2300 (the next flag is white) both return true. `out(at: 2299) == nil` and `out(at: 2300) == Event(0, .wrong, 2300)`. A later `press(.white, 2400)` returns false. `standing(at: 2300) == s(0, true)`.
  - `testUnfinishedIsLateAtTheWindowsEnd`: after blue at 2000 only, `out(at: 5799) == nil` and `out(at: 5800) == Event(0, .late, 5800)`. With nothing pressed the result is the same.
  - `testPressesOutsideTheInputWindowDoNothing`: presses at −10, 0, 1799, 5800, 6000 and 6800 all return false, and `presses` stays all empty.
  - `testExtraPressesAfterFinishingDoNothing`: after completing at 2600, `press(.white, 3000)` returns false, `presses[0].count == 3`, and `out(at: 5800) == nil`.
  - `testTwoPressesAtTheSameMomentBothCount`: blue at 2000 and white at 2000 both return true; `presses[0].count == 2`.
  - `testNothingCountsOnceOut`: after the wrong press at 2300, `press(.white, 9100)` returns false.
  - `testAFlagFlashesOnEachPress`: after blue at 2000, `raised` is nil at 1999, `.blue` at 2000 and 2299, and nil at 2300. After a white at 2100 it is `.white` at 2100. On the wrong press at 2300 it is nil at 2300.
  - `testProgressCountsDuringTheWindow`: `progress` is nil at 1799. It is `(0, 3)` at 1800 and `(1, 3)` after the press at 2000. It is nil once complete, nil once out, and nil at 5800.
  - `testVerdictsShowForAWhile`: a pass at 2600 shows `.pass` at 2600 and 3399 and nil at 3400. A late result shows `.late` in 5800..<6600.
  - `testTheSecondRoundCounts`: pass r0, then press `[.white, .white, .blue, .white]` from 9100. `standing(at: 14080) == s(2, false)`.

- [ ] **Step 2: Rewrite `PlazaFlagPlayTests`, which will fail.** Keep the rig and its helpers.
  - The `bots` closure becomes `(Int, [PlazaFlagRound]) -> [[PlazaFlagPress]]`. Its default is perfect: flag j at `inputAt + 50 + j·200`.
  - `perfect(r, through: k, wrong: (round: Int, flag: Int)? = nil)`: I press flag j of round i at `inputAt + 100 + j·200`, with a frame after each. At `wrong` I press the other side and stop.
  - `perfectBots(until: k)`: perfect before round k, `[]` from then on.

  The tests, by name and what they assert:
  - `testStartSeatsMeAndHoldsTheView`: unchanged.
  - `testMyArrowsFollowTheSequence`: after `perfect(through: 3)` I am not grey at `rounds[2].deadline`. Then in round 3, the wrong side at flag 2 leaves me not grey on the frame 1 ms before that press and grey at the press. `runs[3].standing(...) == s(3, true)` and the hint says 7.
  - `testPressesOutsideTheInputWindowDoNothing`: arrows at −500, at `rounds[0].showAt + 100` and at `rounds[0].deadline + 100` leave `runs[3].presses` all empty, `show.shown(seat: 3) == nil` and my tile unchanged.
  - `testExtraPressesAfterFinishingDoNothing`: I finish round 0, then press `flags[0].other`. I am not grey at `deadline`, and `presses[0].count == 3`.
  - `testUnfinishedIsOutAtTheWindowsEnd`: I press 2 of 3. I am not grey at `deadline − 1`; at `deadline` I am grey and the verdict is `.late`.
  - `testTwoQuickPressesBetweenFramesBothCount`: `setMs(inputAt + 100)`, then `key(flags[0])` and `key(flags[1])` with no frame between. Both are recorded at that ms.
  - `testAHeldArrowRepeatsDoNotCount`: a key-down of `flags[0]` followed by three `isRepeat: true` downs gives `presses[0].count == 1`.
  - `testArrowsDoNotWalkAndOtherKeysDoNothing`, `testAHeldArrowAtTheStartDoesNotWalkMeOff`: unchanged. `testArrowsWithCommandControlOrOptionAreIgnored`: unchanged, but run during round 0's input.
  - `testTheCallerShowsOneFlagAtATime`: at `showAt + j·step + up/2`, `show.shown(seat: nil) == flags[j]` for j 0…2. It is nil at `showAt + up + 1` and at `inputAt + 10`.
  - `testAPressFlashesItsFlagForAMoment`: I press at `inputAt + 100`. At +150, `shown(seat: 3) == flags[0]`. At +60, seat 0 (the bot's press was at +50) is `flags[0]`. At +400, `shown(seat: 3) == nil`.
  - `testTheTimeBarRunsOnlyDuringInput`: the bar is hidden at `showAt + 100`. The fill is 48 wide at `inputAt` and 24 ± 0.5 at `inputAt + limit / 2`. It is hidden at `deadline`.
  - `testTheBigNumberIsOnlyTheCountdown`: `bigText` is "3" at −2500, "1" at −1, nil at 0 and nil at `rounds[5].showAt`.
  - `testTheLastOneStandingWins`: with `perfectBots(until: 2)` and me perfect through 3, there is no end at `rounds[2].deadline − 1`. At `deadline`, `onEnded` gets `winners(["나"])` once and `hint == nil`. `onFinished` runs once, 5000 ms later.
  - `testTheLastOneFinishingEndsTheGameAtOnce`: every bot plays round 0 perfectly and, in round 1, presses `[flags[0].other]` at `inputAt + 50`. I play perfectly through round 1, finishing at `rounds[1].inputAt + 700`. There is no end at +699 and `winners(["나"])` at +700. The same set-up, with me wrong at round 1's last flag, gives `draw` at that press.
  - `testFallingTogetherIsADraw`: with `perfectBots(until: 4)` and me perfect through 4, the result at `rounds[4].deadline` is `draw`.
  - `testPassingTheLastRoundCrownsEveryoneLeft`: all perfect, me through 20. There is no end before my last press of round 19; at that press the winners are all eight in seat order.
  - `testABotCanWinAfterIAmOut`: I am silent; bot 0 is perfect; bots 1–6 are `perfectBots(until: 4)`. At `rounds[0].deadline` I am grey and there is no end. There is still no end at `rounds[3].deadline`. At `rounds[4].deadline` the winner is `[seats[0].name]`, and I stay grey.
  - `testAHiddenWindowCatchesUpOnce`: bots are `perfectBots(until: 2)` and I am silent. Precondition: `rounds[2].deadline < 30_000`. Then frames at 30 000 (grey, ended 1, finished 0), 30 100 (ended 1), 35 000 (finished 1) and 36 000 (still 1).
  - `testAnEndFoundLateFreezesOnItsOwnMoment`: bots are `perfectBots(until: 2)`. I press rounds 0–2 perfectly by `setMs` and `key` only, with no frames. One frame at `rounds[4].deadline + 100` gives `onEnded(winners(["나"]))` once, and my actor is **not** grey.
  - `testTheEndRestoresThePlaza`: unchanged, at `rounds[1].deadline`.
  - `testAHiddenWindowMidGameShowsOnlyTheLastVerdicts`: bot 0 goes silent from round 1 and bot 1 from round 2. At `rounds[2].deadline + 100` there is no outcome; seats 0 and 1 and I are grey; `verdictTexts` holds only seat 1's `plazaFlagOut`.
  - `testOnlyMyPassSaysGoodAndAnyFallSaysOut`: I play round 0 perfectly (last press at `inputAt + 500`). At +510, only seat 3 says `plazaFlagGood`. With bot 0 and me silent in round 1, seats 0 and 3 say `plazaFlagOut` at `rounds[1].deadline + 10`.

- [ ] **Step 3: Edit the other tests.**
  - Delete `PlazaFlagCallsTests.swift`.
  - In `PlazaFlagBotsTests`, delete the five call-based tests: `testBotsAreSeededPerBot`, `testEachBotPassesAboutItsAccuracy`, `testAMissedTrickTakesTheDecoyDuringTheTrick`, `testAWrongPlainCallIsTheOtherFlagOrNothing` and `testEveryPressFallsInsideItsCall`.
  - In `PlazaFlagShowTests`, every `PlazaFlagCall.Shown(blue: x, white: y)` becomes the side or nil, and `$0.caller = .init(blue: true, white: false)` becomes `.blue`. No assertion changes otherwise.
  - In `PlazaFlagControllerTests`, `play.calls[0].deadline` becomes `play.rounds[0].deadline` (three places). `drive`'s cap and `testNothingIsSentDuringTheSoloTry`'s precondition go from 90_000 to 150_000. With me silent, the span bots end seed 7's game by round index 7, at 93 070 ms or earlier.
  - Port `PlazaFlagRenderTests+Mac.swift`:
    - The seed is the first in 1…200 where exactly two bots are out by `rounds[3].deadline`.
    - I press perfectly: flag j at `inputAt + 400 + j·450`, from a flat schedule.
    - The moments, sorted:
      1. "the caller shows flag 2 of round 2": `rounds[1].showAt + rounds[1].step + rounds[1].up / 2`.
      2. "input, round 3: my dots 2 of 5": my second round-2 press + 100.
      3. "탈락 over a bot": the later of the two bots' falls + 100.
      4. "좋아! over me": my last round-3 press + 100.
    - It writes `flag-game.png` only. `seat-candidates.png`, `lowered-flags.png` and the `playerLowered` parameter go, because the owner already picked from them (F1, F3).

- [ ] **Step 4: Run** `swift test --filter 'PlazaFlagJudgeTests|PlazaFlagPlayTests|PlazaFlagShowTests|PlazaFlagControllerTests'` and confirm it FAILS (it will not compile).

- [ ] **Step 5: Implement.**
  - **Judge.** For round i with counted presses p, find the first j where `p[j].side != flags[j]`; that is `.wrong` at `p[j].at`. Otherwise, if `p.count >= flags.count`, it is `.pass` at `p[flags.count − 1].at`. Otherwise it is `.late` at `deadline`. An event shows once `at <= ms`, and the events stop at the first failure. `standing` is the number of passes, plus whether a failure is shown. Delete the old `outcome(ids:outCalls:through:lastCall:)` and `endsAt`.
  - **Delete the old call code.**
    - `PlazaFlagCalls.swift`.
    - In `PlazaFlag`: `firstCallAt`, `firstLimit`, `limitPercent`, `minLimit`, `firstRest`, `restPercent`, `minRest`, `plainCalls`, `firstTrickPercent`, `trickPercentStep`, `maxTrickPercent`, `trickShow`, `countdownStart` and `countdownEnd`.
    - In `PlazaFlagBots`: `accuracy` and `presses(seed:bot:calls:)`.
  - **Show.** `put` takes `PlazaFlagSide?`: the blue sprite is raised iff the side is `.blue`. `callerShown` and `seatShown` hold sides. The lowered-flag alphas are unchanged.
  - **Play.**
    - `solo` feeds `PlazaFlagBots.presses(seed:bot:rounds:)`. `handleKey` calls `runs[me].press(_, at: gameMilliseconds, rounds: rounds)`.
    - Each `step`, while there is no outcome: `PlazaFlagEnd.ending(ids:standings: runs.map { $0.standing(rounds:at: ms) }, lastRound: rounds.count − 1)`. On an ending, `endMs` is the largest `at` among the runs' events for `ending.round`, which is the moment that round's last result came in. `finishAt` is `ms + endShow`, as before.
    - The frame is built at `at = over ? endMs : ms`:
      - `out` comes from the runs.
      - While not over:
        - `raised` comes from `runs[i].raised`.
        - verdicts are the pass for me only, as before.
        - `caller` is `rounds[current(at)].shown(at:)`.
        - `timer` is `1 − (at − inputAt) / limit` for `index(answering: at)`.
        - `big` is set only while `at < 0`.
        - `keysLine` is `!out[me]`.
    - The 30 s countdown is gone.

- [ ] **Step 6: Run** the Step 4 filter, plus `PlazaFlagBotsTests`, `PlazaFlagEndTests` and `PlazaFlagRoundsTests`; all should PASS. Then inject three faults, one at a time. First, let `press` accept a press after the round is complete; `testExtraPressesAfterFinishingDoNothing` (both suites) must FAIL. Second, build the ended frame at `ms` instead of `endMs`; `testAnEndFoundLateFreezesOnItsOwnMoment` must FAIL. Third, drop `!isRepeat` from `handleKey`; `testAHeldArrowRepeatsDoNotCount` must FAIL. Restore each.

- [ ] **Step 7: Run F, then commit** `feat(team): play the flag game as follow-the-sequence rounds`.

---

### Task 4: My dots, the round in the top line, and the owner's render

**Files:**
- Modify: `Team/TeamLocalization.swift`, `Flag/PlazaFlagShow.swift`, `Flag/PlazaFlagPlay.swift`, `scripts/plaza-dev.sh`, `docs/superpowers/plans/2026-12-14-plaza-flag-game-solo.md` (one note)
- Test: `PlazaFlagShowTests.swift`, `PlazaFlagPlayTests.swift`, `PlazaFlagControllerTests.swift`

**Interfaces:**
- Consumes: `PlazaFlagProgress`, `PlazaFlagRun.progress`, `PlazaFlagRounds.current` (Tasks 1, 3)
- Produces:

```swift
// L (the flag extension); replaces plazaFlagStatus(remaining:)
func plazaFlagStatus(round: Int, remaining n: Int) -> String { "청기백기 · \(round)판 · 남은 사람 \(n)명" }
func plazaFlagProgress(done: Int, total: Int) -> String      // "●" × done + "○" × (total − done)
// PlazaFlagFrame
var progress: [PlazaFlagProgress?] = []                       // per seat; the play fills only mine
// PlazaFlagShow test hook
var progressTexts: [String?] { get }
```

- [ ] **Step 1: Write the failing tests.**
  - `PlazaFlagShowTests`: the rig's `frame()` also fills `progress` with 8 nils. `testDotsSitOverThePlateAndAVerdictTakesTheirPlace` checks:
    - `L(.ko).plazaFlagProgress(done: 2, total: 5) == "●●○○○"`.
    - With `progress[3] = (2, 5)`: `progressTexts[3]` is that text, the label's bottom is at my `namePlateTop + 2`, and the other seats are nil.
    - With `verdicts[3] = .pass` as well: `progressTexts[3] == nil` and `verdictTexts[3] == plazaFlagGood`.
    - With `progress[3] = nil`: the label is hidden.
  - `PlazaFlagPlayTests` (`testStartSeatsMeAndHoldsTheView` and `testMyArrowsFollowTheSequence` now expect `plazaFlagStatus(round:remaining:)`):
    - `testMyDotsFillAsIPressAndOnlyMine`: `progressTexts[3]` is nil during round 0's show. It is "○○○" at `inputAt` and "●○○" after one right press. Every other seat stays nil. It is nil after I finish, when `verdictTexts[3]` is `plazaFlagGood`. It is nil at `deadline`.
    - `testTheTopLineNamesTheRoundAndWhoIsLeft`: bot 0 is silent in round 1, and I play perfectly through 2. The hint is `status(round: 1, remaining: 8)` at the start and during the 3-2-1, and `round: 2` at `rounds[1].showAt`; `onHintChange` ran on that change. At `rounds[1].deadline` it is `status(round: 2, remaining: 7)`.
  - `PlazaFlagControllerTests`: the helper becomes `status(round:remaining:)`, and the start test expects `status(round: 1, remaining: 8)`.

- [ ] **Step 2: Run** `swift test --filter 'PlazaFlagShowTests|PlazaFlagPlayTests|PlazaFlagControllerTests'` and confirm it FAILS.

- [ ] **Step 3: Implement.**
  - **Show.** Add one `CameraText` per seat for the dots, made in `init`, removed in `remove()`, at `textZ`. It shows white text at scale `backing` in the verdict's spot (bottom at `namePlateTop + 2`). It hides whenever that seat has a verdict.
  - **Play.** While not over, `frame.progress[me] = runs[me].progress(rounds:at:)`. Store `round = PlazaFlagRounds.current(at:in:)` beside `remaining`. `hint` is `plazaFlagStatus(round: round + 1, remaining:)`. `onHintChange` fires when either value changes or the game ends.

- [ ] **Step 4: Run** the Step 2 filter; it should PASS. Inject a fault: fill `progress` for every seat. `testMyDotsFillAsIPressAndOnlyMine` must FAIL. Restore it.

- [ ] **Step 5: Update the script and the old plan.**
  - In `plaza-dev.sh`'s `[청기백기 — 혼자]` block, replace the line "← 청기, → 백기. 먼저 누른 키가 답입니다." with these two lines:
    - "- 마임맨이 깃발을 하나씩 들어 순서를 보여 줍니다. 다 보여 주면 막대가 줄어드는 동안 ← 청기 · → 백기로 순서대로 누르세요."
    - "- 틀린 키는 바로 탈락, 시간 안에 다 못 누르면 탈락. 판마다 깃발이 하나씩 늘고 빨라집니다."
  - Under the solo plan's title, add: `> **Rules superseded (2026-12-14):** calls, tricks and the 30 s countdown were replaced by follow-the-sequence rounds — see 2026-12-14-plaza-flag-game-sequence.md. Tasks 3–5 (art, layout, hooks, show) and the controller glue still hold.`
  - Run `bash -n scripts/plaza-dev.sh`; it must PASS.

- [ ] **Step 6: Run F, then commit** `feat(team): show my progress dots and the round in the flag game's top line`.

- [ ] **Step 7: Render for the owner.** Run `PTB_RENDER_OUT=<scratchpad>/flag-render PTB_PLAZA_RENDER_SPRITES="$HOME/Library/Application Support/PokeTokenBar/sprites" swift test --filter PlazaFlagRenderTests`. Drop the sprites variable if that folder is missing; the test prints which sprites it used. Read `flag-game.png` with the image tool and check the four moments at both sizes:
  - Only one caller flag is up during the show.
  - The bar appears only in the input moment.
  - The dots sit over my plate and nowhere else.
  - A pressed flag is up on its player.
  - "탈락" sits over the faller, with grey and stars.
  - "좋아!" sits over me.
  - No names overlap at 960×640.

  It is a harness, so this look replaces RED. Show the image to the owner, labelled as sample names and sprites.

- [ ] **Step 8: The owner's turn.** Ask the owner to run `! bash scripts/plaza-dev.sh flags` in the worktree. They should judge:
  - the show speed (0.6 s → 0.3 s);
  - the input window (flags × 1 s + 1 s);
  - the bots and the length (a solo game ends by round 9);
  - the dots and the 5-second end.

  Numbers change in `PlazaFlag` and spec §3, and the pins are then rewritten. **Do not start stage 2 before they answer.**

---

## Rulings where the spec is silent

1. **A fresh sequence each round.** Round i draws `3 + i` new flags; it does not repeat the last round with one flag added. Spec §1 says a game lasts a little over a minute, and only fresh sequences end near round 5–7 for people. *If wrong:* rounds feel random rather than cumulative, and growth would make games run several minutes. The fix is the generator loop plus the pins.
2. **Up and down at a fixed 3:1 at every speed.** At the 0.3 s floor that is 225 ms up and 75 ms down. *If wrong:* two same-side flags in a row may blur at the floor. The fix is to hold the down time at 150 ms (one constant, plus the pins).
3. **The first flag rises 1 s after "1"** (`firstShowAt = 1000`, the same as a rest). *If wrong:* one constant.
4. **The end comes when the deciding round's last result is in**: the last survivor's completing press, a wrong press, or the window's end, read from per-seat standings `(passed, out)`. It does not wait for the window to close. *If wrong:* if the owner wants results only at the window's end, the fix is one line in the play.
5. **Bots are memory spans.** The spans are 4, 5, 5, 6, 6, 7 and 8 flags. A round has a 3 % slip within the span, plus 35 points per flag over it. A miss is the wrong flag or stopping, half each. The rhythm is 0.3–0.7 s to the first press and 0.2–0.5 s between presses. A perfect me wins by round 9 (about 110 s); a silent me sees the end by round 8 (about 93 s). *If wrong:* the solo game feels too long or too short; the fix is constants only.
6. **Dots.** ● and ○ in white, in the verdict's spot over my plate. They show from the window's start until I finish or fall, then "좋아!" or "탈락" takes the spot. *If wrong:* look only.
7. **Flashes.** Only counted presses flash, so presses during the show or rest, or after finishing, flash nothing. A wrong press greys me at once with no flash. A flash may run 0.3 s into the rest. *If wrong:* one condition.
8. **The top line's round** is the latest round whose show has begun: 1 during the 3-2-1, ticking over at each show's start, and gone at the end. *If wrong:* copy only.
9. **Leaving (stage 2 note).** `ending` treats a leaver like a fall in the round under way, so the last one still has to finish that round. Spec §3.4 says the one left wins at once. Stage 1 has no leavers. *If wrong:* stage 2 adds a `left` flag to `PlazaFlagStanding`, so a leaver is settled before the round.
10. **The render keeps one sheet.** `flag-game.png` is drawn at four new moments; the two decision sheets go. *If wrong:* they are in git history.
