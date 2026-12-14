# Plaza Flag Game, Stage 1: the Solo Try — Implementation Plan

> **Rules superseded (2026-12-14):** calls, tricks and the 30 s countdown were replaced by follow-the-sequence rounds — see 2026-12-14-plaza-flag-game-sequence.md. Tasks 3–5 (art, layout, hooks, show) and the controller glue still hold.

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Stage 1 of the spec (§8.1): "청기백기" played on the plaza itself, in front of the campfire, by the owner against seven seeded bots, started only by the dev launch argument `--flags-solo`. Nothing is sent to teammates and no menu row is added.

**Architecture:** The call list, the judge, the end rule and the bots are pure values over integer game milliseconds, so stage 2 can feed the same functions from shared state. `PlazaFlagShow` draws the caller, the flags, grey and stars, the time bar and the camera texts on the plaza's own stage, over the plaza's actors; it decorates any `PlazaActor` (mine now, teammates' in stage 2) and owns only the bots and the caller. `PlazaFlagPlay` runs one game on the controller's `uptime` clock, judges my keys and decides the end. The plaza gets four small hooks (`keyFilter`, `cameraFocus`, `onFrame`, `actorContext`), the actor two (`greyed`, `plateLift`), and the window controller one short glue section.

**Tech Stack:** Swift 6 (SwiftPM), XCTest; shared sources under `Sources/PokeTokenBar/Team` (Mac and Windows); SpriteKit only in the Mac-only render test.

**Spec:** `docs/superpowers/specs/2026-12-14-plaza-flag-game-design.md` (Korean, binding) and its look sheet `docs/superpowers/specs/2026-12-14-plaza-flag-game-design-looks.png` (picked: B2a caller, C1 flags, D2 grey and stars).

**Not in this plan (stage 2):** shared state and presence, the dealer's end, watchers, `flags` in `PlazaGameKind`, the menu's seventh row, the invitation and its three rule lines (§3.5), TEAM.md, captures, the Windows selftest, the release.

## Global Constraints

- Work only in the worktree `.worktrees/race-design` (branch `feat/plaza-flag-game`); never bare `git stash`; every `gh` call passes `--repo likelion-campus/PokeTokenBar`.
- Commits in English Conventional Commits; implementers sign `Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>`. PR text per `.agents/skills/prepare-pr/SKILL.md`, with images.
- Shared sources under `Sources/PokeTokenBar/Team` import only `Foundation`/`Observation` and draw only through `PlazaStage`/`PlazaNode`/`PlazaSprite` (`SharedSourcesScanTests`). Hangul literals appear only in `Team/TeamLocalization.swift` (`TeamLocalizationTests`): this game's strings go in one new `extension L` appended at the end of that file. Mac-only test files are listed in `Tests/PokeTokenBarTests/mac-only.txt`. `@MainActor` tests are `async`; a test that builds `PlazaScene(` calls `pinPlazaClock(scene)`.
- The call list uses integer arithmetic only, from `PlazaSplitMix64`, so the Mac and Windows agree; it is pinned by a hash test. No `Set` or `Dictionary` iteration order in any decision: seats, runs and outcomes are arrays in seat order.
- No pixel art drawn in code: only existing art, recoloured or re-joined (the race's flag from `plaza-tiles.png`; the stars of `PlazaEmoteArt.impactImage` through `PlazaRaceStars`). The time bar is flat-colour UI. Mr. Mime (#122) and the bots' Pokémon are fetched at runtime through `PlazaCharacterLoader`; no Pokémon picture enters the repository. If Mr. Mime is missing, only the flags show.
- Never take keyboard focus, launch the app or open windows in tests (`PlazaHeadlessStage`, `PlazaHeadlessShell`). Looks are verified by an offscreen `SKRenderer` render in an env-gated XCTest (Task 6, Step 6).
- Race files (`Team/Plaza/Race/`) are not edited; `PlazaRaceStars` and `CameraText` (in `PlazaRaceHUD.swift`) are used as they are. Another agent reworks the race (kind `race2`) in `PlazaScene.swift` and `PlazaWindowController.swift` at the same time: edits there stay small and additive, and the game lives in new files under `Sources/PokeTokenBar/Team/Plaza/Flag/`.
- No new timer: the game advances on the plaza's frames (`onFrame`) and reads the controller's `uptime`. With no game, the plaza does what it did: every existing plaza test passes unedited.
- One `swift build`/`swift test` at a time. Filter **F**, run before every commit, must pass:
  `swift test --filter 'PlazaFlag|PlazaGame|PlazaRace|PlazaHUDMenus|PlazaWindow|PlazaScene|TeamWire|TeamSession|TeamRuntime|SpriteKit|Mirror|Sweep|TeamLocalization|ScanTests|GuardTests|GateTests|TestIsolationTests|SharedSources|PopoverParity|ToolLaunchArgument|AppWiring'`
  New test classes are named `PlazaFlag…` so F covers them.
- Windows compiles every shared file but has no local machine: the PR's `windows` run must be green.

## Review Focus

1. **The window is hidden or minimised mid-game, then shown:** time kept running, so I am out at the first call I missed; the bots' falls are caught up; only verdicts of the last 0.8 s show, not a flood; an end that passed while hidden shows its banner once (Task 6, `testAHiddenWindowCatchesUpOnce`).
2. **The window is resized mid-game, down to 600×372:** zoom and focus follow, so the caller and all eight stay visible; the end restores the zoom from before the game, not the resized one (Task 6, `testAResizeKeepsTheRowInViewAndTheEndRestoresTheOldZoom`).
3. **The chat field is open:** calls keep running and silence is late; when the game ends, the field keeps its keyboard (defect-log rule: look at `chatInput.isOpen` before `focusScene`) (Task 6, `testTypingInTheChatFieldLetsCallsRunAndTheEndKeepsItsFocus`).
4. **The window is closed mid-game (Cmd+W) and opened again:** the plaza is plain: arrows walk, the camera follows me at the old zoom, no grey, no flag node, no game hint, the shortcut guide is back (Task 6, `testClosingTheWindowEndsTheGame`).
5. **A picture is missing or late:** without Mr. Mime the flags and the bar still show; a picture arriving after the game ended adds nothing to the plaza (Task 5, `testWithoutMrMimeOnlyTheFlagsShow`; Task 6, `testALatePictureAfterTheEndAddsNothing`).

## File Structure

| File (under `Sources/PokeTokenBar/Team/Plaza/Flag/` unless noted) | Holds |
|---|---|
| `PlazaFlag.swift` | every game number (spec §3), `PlazaFlagSide` |
| `PlazaFlagCalls.swift` | `PlazaFlagCall` and the seeded list |
| `PlazaFlagJudge.swift` | a press, one player's run and its verdicts, the end rule |
| `PlazaFlagBots.swift` | the solo try's seven bots |
| `PlazaFlagArt.swift` | the blue and white flags cut and recoloured; grey |
| `PlazaFlagLayout.swift` | seats, caller spot, the held view, where flags go, plate staggering |
| `PlazaFlagShow.swift` | drawing on the plaza's stage |
| `PlazaFlagPlay.swift` | one running game: clock, keys, end, pictures |
| `../PlazaActor.swift` (modify) | `greyed`, `plateLift` |
| `../PlazaScene.swift` (modify) | `keyFilter`, `cameraFocus`, `onFrame`, `actorContext` |
| `../PlazaWindowController.swift` (modify) | `startFlagSolo`, `endFlagGame`, five one-line guards, `showBanner(_:for:)` |
| `Team/TeamLocalization.swift`, `PokeTokenBarApp.swift`, `scripts/plaza-dev.sh`, `Tests/PopoverParity/members.txt`, `Tests/PokeTokenBarTests/mac-only.txt` (modify) | strings, `--flags-solo`, `plaza-dev.sh flags`, the parity row, the render test |

Coordinates: **world** points y down (`PlazaWalker.footPoint`: tile centre x, row + 0.875); **scene** points y up (`sceneY = worldHeight − y`, what `PlazaActor.characterX/Y` report; the character's anchor is bottom-centre); **camera** points from the viewport centre. **Game time** is `Int` ms: 0 is the end of the 3-2-1, negative during it.

---

### Task 1: The call list

**Files:**
- Create: `Flag/PlazaFlag.swift`, `Flag/PlazaFlagCalls.swift`
- Test: `Tests/PokeTokenBarTests/PlazaFlagCallsTests.swift`

**Interfaces:**
- Produces:

```swift
enum PlazaFlagSide: Int, CaseIterable, Sendable { case blue, white      // ← blue, → white
    var other: PlazaFlagSide { get } }

enum PlazaFlag {
    static let maxPlayers = 8
    static let countdown = 3000                                          // the 3-2-1, ms before game ms 0
    static let firstCallAt = 800                                         // call 0's start
    static let firstLimit = 1500, limitPercent = 93, minLimit = 450      // ms, % of the previous call's, ms
    static let firstRest = 800, restPercent = 95, minRest = 350
    static let plainCalls = 3, firstTrickPercent = 30, trickPercentStep = 2, maxTrickPercent = 50
    static let trickShow = 350                                           // the trick's first motion
    static let countdownStart = 40_000, countdownEnd = 70_000
    static let endShow = 5000, verdictShow = 800
}

struct PlazaFlagCall: Equatable, Sendable {
    enum Kind: String, Sendable { case plain, bothThenLower, switchOver }
    struct Shown: Equatable, Sendable { var blue: Bool; var white: Bool }
    let kind: Kind
    let answer: PlazaFlagSide
    let start: Int, answerAt: Int, deadline: Int, next: Int              // game ms; next = the following call's start
    var limit: Int { get }                                               // deadline − answerAt
    func shown(at ms: Int) -> Shown                                      // what the caller holds up
}

enum PlazaFlagCalls {
    static func make(seed: UInt64) -> [PlazaFlagCall]
    static func index(answering ms: Int, in calls: [PlazaFlagCall]) -> Int?   // [start, deadline) holds ms
    static func index(at ms: Int, in calls: [PlazaFlagCall]) -> Int?          // [start, next) holds ms (its rest too)
}
```

- [ ] **Step 1: Write the failing tests**

```swift
final class PlazaFlagCallsTests: XCTestCase {
    private let seeds: [UInt64] = (0..<2000).map { UInt64($0) &* 0x9E37_79B9 }

    func testTheSameSeedMakesTheSameList() { /* make(7) == make(7); make(7) != make(8) */ }
    func testTheFirstThreeCallsHaveNoTrick() { /* every seed: prefix(3) all .plain */ }
    func testLimitsAndRestsShrinkToTheirFloors() {
        let c = PlazaFlagCalls.make(seed: 1)
        XCTAssertEqual(c.prefix(4).map(\.limit), [1500, 1395, 1297, 1206])
        XCTAssertEqual(c[16].limit, 465); XCTAssertEqual(c[17].limit, 450)
        XCTAssertEqual(c[0].next - c[0].deadline, 800); XCTAssertEqual(c[15].next - c[15].deadline, 365)
        XCTAssertTrue(c.dropFirst(17).allSatisfy { $0.limit == 450 && $0.next - $0.deadline == 350 })
    }
    func testTheTimelineOfACall() { /* c[0].start == 800; answerAt == start + (plain ? 0 : 350); deadline == answerAt + limit; c[k].next == c[k+1].start */ }
    func testTricksGetMoreFrequentUpToHalf() { /* over seeds: trick share at index 3 in 0.27...0.33; pooled over indices 13...20 in 0.47...0.53;
                                                 each kind ≥ 40 % of tricks; blue answers 0.47...0.53 */ }
    func testTheListEndsWithTheCallUnderwayAtSeventySeconds() { /* every seed: last.start <= 70_000 && last.next > 70_000 */ }
    func testTheCountdownRunsAtTheFastestSpeed() { /* every seed: the call with start <= 40_000 < next has limit 450 and rest 350 */ }
    func testWhatTheCallerHoldsUp() {
        // hand-built calls (start 1000, answerAt 1000 or 1350, deadline answerAt + 500, next deadline + 400), answer .blue:
        // plain: shown(999) and shown(deadline) == (false, false); shown(1000) == (true, false)
        // bothThenLower: shown(1000) == (true, true); shown(1350) == (true, false)
        // switchOver: shown(1000) == (false, true); shown(1350) == (true, false)
    }
    func testWhichCallAMomentBelongsTo() {
        // index(answering:): nil at c[0].start - 1, 0 at c[0].start, nil at c[0].deadline, 1 at c[1].start
        // index(at:): 0 at c[0].deadline (its rest), nil at c.last!.next
    }
    /// Pinned so the Mac and Windows make the same calls. IF THIS FAILS, players on different versions would get different calls:
    /// once the game has shipped, a change here needs a new `PlazaGameKind` raw value (`flags2`, spec §10).
    func testPinnedLists() { /* PlazaParityGoldens.sha256Hex(Array(Self.text(make(seed)).utf8)) for seeds 1, 42, 0xDEAD_BEEF */ }
    /// One digest over all 2,000 lists, so a change in a rarely taken branch is seen (defect log: three pins sampled too few courses).
    func testPinnedListDigest() { /* sha256 of the 2,000 per-list hashes joined */ }
}
```

`Self.text(_:)` (test helper) prints one line per call: `kind answer start answerAt deadline next`.

- [ ] **Step 2: Run.** `swift test --filter PlazaFlagCallsTests` → FAIL, `PlazaFlagCalls` not found.

- [ ] **Step 3: Implement.** Generator `PlazaSplitMix64(seed: seed ^ 0x464C_4147)`. Every call draws three numbers in this order, always (so tuning the trick numbers never shifts the answers): `roll = next() % 100`, `kind = next() % 2` (0 `bothThenLower`, 1 `switchOver`), `answer = next() % 2` (0 blue). A trick when `roll < percent(k)`, `percent(k) = k < plainCalls ? 0 : min(maxTrickPercent, firstTrickPercent + trickPercentStep * (k - plainCalls))`. `limit₀ = firstLimit`, `limitₖ₊₁ = max(minLimit, limitₖ * limitPercent / 100)` (integer division); rests the same with the rest constants. `answerAt = start + (trick ? trickShow : 0)`. Stop before the first call whose start is after `countdownEnd`. `shown(at:)`: nothing before `start` or from `deadline` on; `bothThenLower` shows both and `switchOver` shows `answer.other` in `[start, answerAt)`; the answer alone in `[answerAt, deadline)`.

- [ ] **Step 4: Run** → PASS except the pins; write the four hashes into the tests; run → PASS. Inject `% 100` → `% 99` in the trick roll: `testPinnedListDigest` FAILS; restore.

- [ ] **Step 5: Run F, commit.** `feat(team): make the flag game's seeded call list`

---

### Task 2: Judging, the end and the bots

**Files:**
- Create: `Flag/PlazaFlagJudge.swift`, `Flag/PlazaFlagBots.swift`
- Test: `Tests/PokeTokenBarTests/PlazaFlagJudgeTests.swift`, `Tests/PokeTokenBarTests/PlazaFlagBotsTests.swift`

**Interfaces:**
- Consumes: `PlazaFlagCall`, `PlazaFlagCalls`, `PlazaFlag` (Task 1)
- Produces:

```swift
struct PlazaFlagPress: Equatable, Sendable { let side: PlazaFlagSide; let at: Int }

/// One player's first press per call, judged on the call list.
struct PlazaFlagRun: Equatable, Sendable {
    enum Verdict: Equatable, Sendable { case pass, wrong, late }
    struct Event: Equatable, Sendable { let call: Int; let verdict: Verdict; let at: Int }   // `at`: when it shows
    private(set) var presses: [PlazaFlagPress?]                         // one slot per call
    init(calls: Int)                                                    // nothing pressed (me)
    init(presses: [PlazaFlagPress?])                                    // known in advance (a bot)
    /// Records `side` as the call's answer. False: a rest, before the first call, after the last, a second press, or already out.
    mutating func press(_ side: PlazaFlagSide, at ms: Int, calls: [PlazaFlagCall]) -> Bool
    func out(calls: [PlazaFlagCall], at ms: Int) -> Event?              // the failure shown by `ms`
    func raised(calls: [PlazaFlagCall], at ms: Int) -> PlazaFlagSide?   // the flag up now (nil once out)
    func showing(calls: [PlazaFlagCall], at ms: Int) -> Verdict?        // the latest event shown in [at, at + verdictShow)
}

enum PlazaFlagEnd {
    enum Outcome: Equatable, Sendable { case winners([String]), draw([String]) }
    /// `outCalls[i]`: the call at which seat i stopped (wrong, late or left); nil while in. Seat order is kept.
    static func outcome(ids: [String], outCalls: [Int?], through k: Int, lastCall: Int) -> Outcome?
    static func endsAt(_ k: Int, calls: [PlazaFlagCall]) -> Int         // the deadline; the last call's not before countdownEnd
}

enum PlazaFlagBots {
    static let accuracy = [800, 850, 900, 930, 950, 970, 985]           // per mille, bot 0...6
    static let species = [25, 4, 7, 94, 133, 1, 39]
    static func presses(seed: UInt64, bot: Int, calls: [PlazaFlagCall]) -> [PlazaFlagPress?]
}
```

- [ ] **Step 1: Write the failing tests.** `calls()` builds three calls by hand: plain blue (start 0, answerAt 0, deadline 1000, next 1500), switchOver white (1500, 1850, 2850, 3350), bothThenLower blue (3350, 3700, 4700, 5200). `p(_ side, _ at)` makes a press.

```swift
final class PlazaFlagJudgeTests: XCTestCase {
    func testOnlyTheFirstPressOfACallCounts() { /* press(.blue, 100) true; press(.white, 200) false; presses[0] == p(.blue, 100); out(at: 999) == nil */ }
    func testAPressDuringATrickIsTheAnswer() {
        // [p(.blue,100), p(.blue,1600), nil]: out(at: 1849) == nil; out(at: 1850) == Event(call: 1, verdict: .wrong, at: 1850)
        // [p(.blue,100), p(.white,1900), p(.blue,3400)]: out(at: 5200) == nil (blue during "both up" is right)
    }
    func testAPressInARestOrBeforeTheFirstCallDoesNothing() { /* press(.blue, -10) and press(.blue, 1200) false; presses all nil */ }
    func testNoPressIsLateAtTheDeadline() { /* out(at: 999) == nil; out(at: 1000) == Event(call: 0, verdict: .late, at: 1000) */ }
    func testAPressAfterTheDeadlineIsLate() { /* press(.blue, 1000) false; out(at: 1000)?.verdict == .late */ }
    func testAWrongFlagIsOutWhenPressed() { /* press(.white, 300) → out(at: 300) == Event(call: 0, verdict: .wrong, at: 300) */ }
    func testNothingCountsOnceOut() { /* after the wrong at 300: press(.white, 1900) false */ }
    func testWhatIsHeldUpAndShown() {
        // after p(.blue,100): raised(150) == .blue; raised(1000) == nil; showing(100) == .pass; showing(899) == .pass; showing(900) == nil
        // [p(.blue,100), p(.blue,1600)]: raised(1700) == .blue; raised(1850) == nil; showing(1850) == .wrong
    }
    func testTheLastOneStandingWins() { /* ids a b c, outCalls [2, nil, 4], through 4 → .winners(["b"]); through 3 → nil */ }
    func testFallingTogetherIsADraw() { /* [5, 5, 3] through 5 → .draw(["a", "b"]) */ }
    func testTheLastCallCrownsEveryoneLeft() { /* [nil, 7, nil] through 60, lastCall 60 → .winners(["a", "c"]) */ }
    func testTwoOrMoreLeftBeforeTheLastCallGoOn() { /* [nil, nil] through 10, lastCall 60 → nil */ }
    func testLeavingCountsAsOut() { /* [nil, 4] through 4 → .winners(["a"]) (stage 2 feeds "left" as an out call) */ }
    func testWhenTheEndShows() { /* make(seed: 1): endsAt(3) == c[3].deadline; endsAt(last) == max(c.last!.deadline, 70_000) */ }
}

final class PlazaFlagBotsTests: XCTestCase {
    func testBotsAreSeededPerBot() { /* same (seed, bot) equal; bot 0 != bot 1; seed 9 != seed 10 */ }
    func testEachBotPassesAboutItsAccuracy() { /* seeds 0..<300, every call judged alone (a pass = a press of the answer): share per bot within accuracy ± 25 per mille */ }
    func testAMissedTrickTakesTheDecoyDuringTheTrick() { /* every wrong press on a trick: side == answer.other, start <= at < answerAt */ }
    func testAWrongPlainCallIsTheOtherFlagOrNothing() { /* both happen; a press is answer.other with answerAt <= at < deadline */ }
    func testEveryPressFallsInsideItsCall() { /* start <= at < deadline */ }
}
```

- [ ] **Step 2: Run** `swift test --filter 'PlazaFlagJudgeTests|PlazaFlagBotsTests'` → FAIL.

- [ ] **Step 3: Implement.** A call with no press is `late`, shown at its deadline (and only once `ms >= deadline`); a press of `answer.other` is `wrong`, else `pass`; both shown at `max(press.at, answerAt)`. `out` is the first non-pass event shown by `ms`. `outcome`: survivors after `k` are seats with `outCalls[i] == nil || outCalls[i]! > k`; one → `.winners`, none → `.draw` of the seats with `outCalls[i] == k`, two or more and `k == lastCall` → `.winners(survivors)`, else nil. Bots: per call `PlazaSplitMix64(seed: seed ^ (UInt64(bot + 1) << 40) ^ UInt64(call))`; `next() % 1000 < accuracy[bot]` → the answer at `answerAt + 200 + next() % max(1, limit * 6 / 10 - 200)`; else on a trick → `answer.other` at `start + 150 + next() % 150`; else `next() % 2 == 0` → `answer.other` at `answerAt + 150 + next() % 200`, or nil.

- [ ] **Step 4: Run** → PASS. Inject: let `press` accept a second press → `testOnlyTheFirstPressOfACallCounts` FAILS; restore.

- [ ] **Step 5: Run F, commit.** `feat(team): judge flag calls, end flag games and roll the solo bots`

---

### Task 3: Flags, grey and lifted plates

**Files:**
- Create: `Flag/PlazaFlagArt.swift`
- Modify: `PlazaActor.swift` (`applyFrame`, `place`, two properties)
- Test: `Tests/PokeTokenBarTests/PlazaFlagArtTests.swift`

**Interfaces:**
- Consumes: `PlazaFlagSide` (Task 1)
- Produces:

```swift
struct PlazaFlagArt {
    static let width = 26, height = 55, loweredClothY = 33              // sheet pixels; the cloth is 22 × 20 at x 4
    static let blue: [UInt32: UInt32] = [0x5D5DA3: 0x3F8AE6, 0x462B5E: 0x1C3F7E, 0x404077: 0x2B62B4]          // the look sheet's C1
    static let white: [UInt32: UInt32] = [0x5D5DA3: 0xF2F2F4, 0x462B5E: 0x9AA3B8, 0x404077: 0xC6CCD8, 0xD6DDDE: 0x7C89AA]
    init?(sheet: PlazaImage)                                            // nil for a sheet too small to cut from
    func picture(_ side: PlazaFlagSide, raised: Bool) -> PlazaImage
    static func greyed(_ image: PlazaImage) -> PlazaImage               // luma per pixel, alpha kept
}
// PlazaActor
var greyed: Bool          // false; true draws the body with PlazaFlagArt.greyed of each frame (the submerged part as before)
var plateLift: CGFloat    // 0; camera points the name plate (and what follows it) is raised by
```

- [ ] **Step 1: Write the failing tests** (the bundled sheet via `PlatformPlaza.tileSheet()`, `XCTSkip` when absent):
  - `testTheFlagIsTheRacesFlagRecoloured`: `picture(.blue, raised: true)` is 26×55 and holds exactly 263 px of `0x3F8AE6`, 59 of `0x1C3F7E`, 30 of `0x2B62B4`, 36 of `0xD6DDDE`, none of `0x5D5DA3`/`0x462B5E`/`0x404077`. White: 263 `0xF2F2F4`, 59 `0x9AA3B8`, 30 `0xC6CCD8`, 36 `0x7C89AA`, no `0xD6DDDE`. `0x623B37`, `0x76543C` and `0x302C34` counts are equal in all four pictures.
  - `testLoweringSlidesTheClothDownThePole`: raised has a cloth-colour pixel in row 10 and none in row 40, lowered the reverse; columns 0…3 are identical in both.
  - `testASheetTooSmallMakesNoArt`: a 16×16 image → nil.
  - `testGreyKeepsAlphaAndUsesLuma`: `(255, 0, 0, 255)` → `(76, 76, 76, 255)`; a clear pixel stays clear; `(100, 50, 0, 128)` → `(59, 59, 59, 128)`.
  - `testAGreyedActorShowsAGreyBodyAndComesBack` (`@MainActor`, `async`): an actor whose frames are a 2×2 image of `(200, 40, 40, 255)`: `greyed = true` → `bodyTexturePixel` is `(87, 87, 87, 255)`; `false` → `(200, 40, 40, 255)`; `characterSize` unchanged.
  - `testALiftedPlateRises`: placing an actor named `"A"` with `plateLift = 20` puts `namePlatePosition.y` exactly 20 above where `plateLift = 0` put it.

- [ ] **Step 2: Run** `swift test --filter PlazaFlagArtTests` → FAIL.

- [ ] **Step 3: Implement.** The race's flag, cut the same way: cloth `(52, 462, 30, 33)` at (0, 0) and pole `(52, 495, 8, 24)` at (0, 33) on a 30×57 canvas, trimmed → 26×55; then `pole = cut(0, 0, 4, 55)`, `cloth = cut(4, 1, 22, 20)`; raised = pole + cloth at (4, 1) (the race's flag again), lowered = pole + cloth at (4, `loweredClothY`); then the colour map on opaque pixels (as `PlazaIceArt.shards` does). Work on `PlazaBitmap` pixels in this file; the race's private `Pix` stays where it is. Grey: `(299 r + 587 g + 114 b) / 1000` on the stored premultiplied bytes. Actor: `applyFrame` picks a cached grey texture per frame image while `greyed` (cache dropped when it turns false); `place` adds `plateLift` to the plate's y after `PlazaPixelSnap.platePosition`.

- [ ] **Step 4: Run** this suite and `swift test --filter PlazaActor` → PASS with no existing test edited.

- [ ] **Step 5: Run F, commit.** `feat(team): cut the flag game's flags and grey out a fallen player`

---

### Task 4: Seats, the held view and the plaza's hooks

**Files:**
- Create: `Flag/PlazaFlagLayout.swift`
- Modify: `PlazaScene.swift` (`handleKeyDown` after the Cmd+W check, the end of `update`, `layout()`'s follow branch, four members)
- Test: `Tests/PokeTokenBarTests/PlazaFlagLayoutTests.swift`, `Tests/PokeTokenBarTests/PlazaFlagSceneHooksTests.swift`

**Interfaces:**
- Produces:

```swift
enum PlazaFlagLayout {
    static let seatRow = 19, callerRow = 17, centreX = 24               // tiles; the campfire is (23,15)–(24,16) [superseded: caller row 14, half-ring — see the note above the rulings]
    static let topReserve: CGFloat = 90, bottomReserve: CGFloat = 40    // points kept clear for the pills and the keys line
    static let playerFlagScale: CGFloat = 1, callerFlagScale: CGFloat = 2   // world points per sheet pixel
    static let standIn = CGSize(width: 40, height: 56)                  // a figure without a picture yet
    static let bigTextTop: CGFloat = 76, keysLineBottom: CGFloat = 24   // camera texts, points from the window's edge
    static func seats(_ n: Int) -> [TilePoint]                          // row 19, one tile apart, centred on x 24
    static var callerFoot: CGPoint { get }                              // world: x 24 · 32 (between the fire's columns), row 17's foot
    static func neededRect(players n: Int) -> CGRect                    // world: x (first − 1)·32 … (last + 2)·32, y (callerRow − 4)·32 … (seatRow + 1)·32 + 8
    /// The largest zoom (1...3) at which `neededRect` fits left of the roster with the reserves kept, and the focus that centres it there.
    static func view(players n: Int, viewport: CGSize) -> (zoom: Int, focus: CGPoint)
    /// Both flags of a figure (scene rects): the blue pole at its left edge, the white pole at its right, cloths pointing right;
    /// raised cloth 2 points above the head, the pole never below the foot.
    static func flagFrames(figure: CGRect, scale: CGFloat) -> (blue: CGRect, white: CGRect)
    static func staggers(plateWidths: [CGFloat], spacing: CGFloat) -> Bool   // some neighbours' plates would touch
}
// PlazaScene
var keyFilter: ((_ keyCode: UInt16, _ isRepeat: Bool, _ modifiers: PlazaModifiers) -> Bool)?   // first refusal after Cmd+W; true swallows
var cameraFocus: CGPoint?                                               // world; set: the camera looks here, not at me (lays out at once)
var onFrame: ((_ currentTime: TimeInterval) -> Void)?                   // the last thing every frame does
var actorContext: PlazaActorContext { get }                             // what layout() placed the actors with
```

- [ ] **Step 1: Write the failing layout tests:**
  - `testSeatsLineUpUnderTheCampfire`: `seats(8) == (20...27).map { TilePoint(x: $0, y: 19) }`; `seats(2) == [(23,19), (24,19)]`; `seats(n).count == n` for 1…8; every seat and (23,17), (24,17) is walkable in `PlazaMapData.map` and not a campfire tile; `callerFoot.x == 768`.
  - `testTheZoomFitsTheRowLeftOfTheRoster`: 600×372 → 1, 960×640 → 2, 1280×800 → 2, 1600×1000 → 3, 300×200 → 1.
  - `testEveryoneIsVisibleInTheSmallestWindow`: for 600×372, 960×640, 1280×800, 1600×1000 and n in [2, 8]: `neededRect(n)` lies inside `PlazaCamera.visibleRect(focus:viewport:zoom:backingScale: 2, world:rightInset: PlazaRosterMetrics.coveredWidth)` minus the roster's width and both reserves (each ÷ zoom).
  - `testFlagsAreHeldBesideTheFigure`: figure `(100, 50, 40, 60)`, scale 1 → blue `(100, 78, 26, 55)`, white `(136, 78, 26, 55)`; figure `(100, 50, 40, 20)` → both at y 50; scale 2 → 52×110.
  - `testPlatesStaggerOnlyWhenNeighboursWouldTouch`: `([40, 40, 30], 32)` true, `([30, 30], 64)` false, `([60, 70], 64)` true, `([90], 32)` false.

- [ ] **Step 2: Write the failing hook tests** (`@MainActor`, `async`; a scene on `PlazaHeadlessStage(960×640)` as `PlazaSceneStageTests.scene()` builds it):
  - `testAKeyFilterTakesKeysFirst`: a filter returning true: ← then 30 frames leave `walker.tile`; Esc does not call `onCloseRequest`. A filter returning false for Return: `onChatKey` runs once.
  - `testCmdWClosesEvenWithAFilter`: Cmd+W calls `onCloseRequest`; the filter was asked 0 times.
  - `testCameraFocusOverridesFollowingMe`: zoom 2, `cameraFocus = CGPoint(x: 768, y: 560)` → `cameraPosition` is the centre of `PlazaCamera.visibleRect` for that focus (scene y); walking me does not move it; `cameraFocus = nil` → the camera follows me again.
  - `testOnFrameRunsOnceAfterEachLayout`: one call per `update(t)`, with `t`, seeing the camera already placed for that frame.
  - `testTheActorContextIsTheLayouts`: zoom, camera position, viewport and backing equal the scene's.

- [ ] **Step 3: Run both** → FAIL.

- [ ] **Step 4: Implement.** `view`: `zoom = max z in 3…1` with `neededRect.width · z <= viewport.width − coveredWidth` and `neededRect.height · z <= viewport.height − topReserve − bottomReserve`, else 1; `focus = (rect.midX + coveredWidth / (2z), rect.midY − (topReserve − bottomReserve) / (2z))`. `flagFrames`: `top = max(figure.minY + 55s, figure.maxY + 2 + 21s)`; blue `x = figure.minX`, white `x = figure.maxX − 4s`, both `y = top − 55s`, size `26s × 55s`. `staggers`: any `(wᵢ + wᵢ₊₁) / 2 + 4 > spacing`. Scene: `if let keyFilter, keyFilter(keyCode, isRepeat, modifiers) { return .swallowed }` right after the Cmd+W branch; `onFrame?(currentTime)` as `update`'s last line; `cameraFocus ?? PlazaCamera.focus(…)` in `layout()`'s follow branch (photo mode unchanged).

- [ ] **Step 5: Run** both suites and every `PlazaScene` suite → PASS, none edited. Run F, commit. `feat(team): seat the flag game at the campfire and let a game hold the plaza's camera and keys`

---

### Task 5: Drawing the game on the plaza

**Files:**
- Create: `Flag/PlazaFlagShow.swift`
- Modify: `Team/TeamLocalization.swift` (the new `extension L` at the end: `plazaFlagGood` "좋아!", `plazaFlagOut` "탈락", `plazaFlagKeys` "← 청기 · → 백기")
- Test: `Tests/PokeTokenBarTests/PlazaFlagShowTests.swift`

**Interfaces:**
- Consumes: Tasks 1–4; `PlazaRaceStars`, `CameraText` (as they are)
- Produces:

```swift
struct PlazaFlagSeat { let id: String; let name: String; let tile: TilePoint; let actor: PlazaActor; let ownsActor: Bool }

struct PlazaFlagFrame: Equatable {
    var caller = PlazaFlagCall.Shown(blue: false, white: false)
    var raised: [PlazaFlagSide?] = []           // per seat
    var out: [Bool] = []                        // per seat: grey and stars, flags down
    var verdicts: [PlazaFlagRun.Verdict?] = []  // per seat: "좋아!" or "탈락" over the plate
    var timer: Double?                          // share of the limit left, 1…0; nil hides the bar
    var big: String?                            // "3", "2", "1" or the countdown's seconds
    var keysLine = false                        // "← 청기 · → 백기" at the bottom
}

@MainActor final class PlazaFlagShow {
    init(scene: PlazaScene, art: PlazaFlagArt, seats: [PlazaFlagSeat], reduceMotion: Bool)
    let caller: PlazaActor                                   // nameless (no plate); attached only with a real picture
    func setCallerFrames(_ frames: PlazaCharacterFrames?)    // nil: the flags and the bar only
    func show(_ frame: PlazaFlagFrame, clock: TimeInterval, dt: TimeInterval)
    func remove()                                            // every node gone, owned actors detached, scene actors' grey and lift reset
    // test hooks
    func shown(seat: Int?) -> PlazaFlagCall.Shown            // nil: the caller
    var callerFlags: (blue: PlazaSprite, white: PlazaSprite) { get }
    var flagSprites: [(blue: PlazaSprite, white: PlazaSprite)] { get }
    var timerTrack: PlazaSprite { get }; var timerFill: PlazaSprite { get }
    var stars: [PlazaRaceStars] { get }
    var bigText: String? { get }; var keysText: String? { get }; var verdictTexts: [String?] { get }
}
```

- [ ] **Step 1: Write the failing tests** (`@MainActor`, `async`; a scene on `PlazaHeadlessStage(600×372)`, `backingOverride = 2`, zoom 1; art from the bundled sheet, `XCTSkip` when absent; seats from `seats(8)`: `scene.myActor` at seat 3, seven owned `PlazaActor`s with test frames whose front and back differ in colour; `scene.cameraFocus = PlazaFlagLayout.view(players: 8, viewport: 600×372).focus` so every seat is on screen):
  - `testTheShowAddsItsNodesAndRemoveLeavesThePlazaAsItWas`: root and camera children (`===`) after `remove()` equal those before `init`; my actor not greyed, lift 0; owned actors' `worldNodes` have no parent.
  - `testTheCallerStandsUnderTheCampfireWithItsFlagsDown`: with caller frames and `show(PlazaFlagFrame())`, `caller.characterX == 768`, `shown(seat: nil)` both false, caller flags 52×110 left and right of it.
  - `testFlagsFollowTheFrame`: `caller (true, false)`, `raised[3] = .white`, `raised[0] = .blue` → `shown(nil) == (true, false)`, `shown(3) == (false, true)`, `shown(0) == (true, false)`, the rest down; player flags 26×55, z just under their actor's `characterZ`.
  - `testAFallenSeatIsGreyWithStars`: `out[5]` → `seats[5].actor.greyed`, `stars[5]` shown above its head, both its flags down though `raised[5] = .blue`; `out[5]` false again → not grey, stars hidden.
  - `testStarsHoldStillWithReduceMotion`: two clocks give the same star positions.
  - `testWithoutMrMimeOnlyTheFlagsShow`: `setCallerFrames(nil)` → the caller's `worldNodes` have no parent; its flags stand around `callerFoot` on the `standIn` figure; `timer: 1` shows the bar above them.
  - `testTheTimeBarShrinks`: `timer` 1 → fill 48 wide, 0.25 → 12, nil → track and fill hidden; the bar sits 6 points above the caller's flag tops.
  - `testTextsSitWhereTheSpecSays`: `big "3"` → `bigText == "3"` at camera (0, 372/2 − 76); `keysLine` → `keysText == L(.ko).plazaFlagKeys` at (−coveredWidth/2, −372/2 + 24); `verdicts[3] = .pass` → `verdictTexts[3] == L(.ko).plazaFlagGood` above my plate's top; `.wrong` → `L(.ko).plazaFlagOut`.
  - `testBotsStandAtTheirSeatsFacingAway`: an owned actor's `characterX` is its seat's foot x and its body shows the back frame's colour.
  - `testPlatesStaggerAtZoomOne`: bots named `"AAAAAA"` at zoom 1 → odd seats' `namePlatePosition.y` above even seats' (after two frames: my plate follows on the scene's next layout); at zoom 3 with names `"A"` → all equal.

- [ ] **Step 2: Run** `swift test --filter PlazaFlagShowTests` → FAIL.

- [ ] **Step 3: Implement.** World nodes go in `scene.root`, texts in `scene.stage.camera`; nothing is made per frame. Owned actors attach in `init`, then each frame `animate(by: dt, useBack: true)` and `place` facing up at their seat's foot with `scene.actorContext`; the caller faces down at `callerFoot`. Each figure is its actor's `characterX/Y/Size` (bottom-centre), or `standIn` at its foot without a picture; its flags take `flagFrames(figure:scale:)`, the raised or lowered picture, z = `characterZ − 0.0001`. One `PlazaRaceStars` per seat at the head, width `characterSize.width`, z `characterZ + 0.001`, `spins: !reduceMotion`. The bar: track 48×4 world points `0x1D4F5C` at 0.75, fill `0xF2C14E` shrinking towards its left end. Texts are `CameraText`s at z 12: the big one at twice the backing scale, white; verdicts gold `0xF2C14E` / red `0xE8402A`. When `staggers(plate widths, spacing: 32 · zoom)`, odd seats get `plateLift` = the even seats' tallest plate + 2, else 0.

- [ ] **Step 4: Run** → PASS. Inject: skip `remove()`'s reset of the scene actor's grey → the first test FAILS; restore.

- [ ] **Step 5: Run F, commit.** `feat(team): draw the flag game's caller, flags, falls and texts on the plaza`

---

### Task 6: The solo try

**Files:**
- Create: `Flag/PlazaFlagPlay.swift`
- Modify: `PlazaWindowController.swift`, `Team/TeamLocalization.swift` (`plazaFlagStatus(remaining:)` "청기백기 · 남은 사람 \(n)명", `plazaFlagWinners(_:)` "\(names.joined(separator: ", ")) 승리!", `plazaFlagDraw` "무승부", `plazaFlagBot(_:)` "봇 \(n)"), `PokeTokenBarApp.swift` (after the `--race-solo` block), `scripts/plaza-dev.sh`, `Tests/PopoverParity/members.txt`, `Tests/PokeTokenBarTests/mac-only.txt`
- Test: `Tests/PokeTokenBarTests/PlazaFlagPlayTests.swift`, `Tests/PokeTokenBarTests/PlazaFlagControllerTests.swift`, `Tests/PokeTokenBarTests/PlazaFlagRenderTests+Mac.swift`

**Interfaces:**
- Consumes: everything above
- Produces:

```swift
@MainActor final class PlazaFlagPlay {
    static let soloSeat = 3
    /// Eight seats: me at `soloSeat`, bots `flag-bot-1`… named `plazaFlagBot(n)`, their presses from `PlazaFlagBots`.
    static func solo(seed: UInt64, me: (id: String, name: String), scene: PlazaScene, art: PlazaFlagArt,
                     uptime: @escaping () -> TimeInterval, reduceMotion: Bool) -> PlazaFlagPlay
    /// `presses[i]`: seat i's presses known in advance; nil for me.
    init(seed: UInt64, seats: [PlazaFlagSeat], me: Int, presses: [[PlazaFlagPress?]?], scene: PlazaScene, art: PlazaFlagArt,
         uptime: @escaping () -> TimeInterval, reduceMotion: Bool)
    let calls: [PlazaFlagCall]; let seats: [PlazaFlagSeat]; let show: PlazaFlagShow
    private(set) var runs: [PlazaFlagRun]
    private(set) var outcome: PlazaFlagEnd.Outcome?
    var gameMilliseconds: Int { get }            // Int((uptime() − zero) · 1000) − PlazaFlag.countdown
    var hint: String? { get }                    // plazaFlagStatus(remaining:) until the end, then nil
    var onHintChange: (() -> Void)?
    var onEnded: ((_ banner: String) -> Void)?   // once
    var onFinished: (() -> Void)?                // once, endShow after the frame that showed the end
    func start()                                 // seat me, install the hooks, hold the view, start the clock
    func stop()                                  // undo all of it; a second call does nothing
    func handleKey(keyCode: UInt16, isRepeat: Bool, modifiers: PlazaModifiers) -> Bool
    func step(time: TimeInterval)
    func loadPictures(with loader: PlazaCharacterLoader)   // Mr. Mime and the bots; dropped after stop()
}
// PlazaWindowController
private(set) var flagPlay: PlazaFlagPlay?
func startFlagSolo(seed: UInt64 = .random(in: .min ... .max))
func endFlagGame()
func showBanner(_ text: String, for duration: Duration = PlazaWindowController.bannerDuration)
```

- [ ] **Step 1: Write the failing play tests** (headless scene as in Task 5; `up` drives `uptime`; `at(ms)` sets `up = zero + Double(ms + 3000) / 1000` and calls `scene.update(up)`; `perfect(calls)` gives every call's answer at `answerAt + 50`; bots' presses are injected through `init`):
  - `testStartSeatsMeAndHoldsTheView`: my `walker.tile == seats(8)[3]` facing up; `scene.zoom`/`cameraFocus` equal `view(players: 8, viewport: scene.size)`; `keyFilter` and `onFrame` set; `hint == L(.ko).plazaFlagStatus(remaining: 8)`.
  - `testMyArrowsAreJudgedOnTheGameClock`: perfect bots; my right presses through call 5 keep me in; the wrong side at call 6 greys me from that call's show moment and the hint says 7.
  - `testArrowsDoNotWalkAndOtherKeysDoNothing`: ← → ↑ ↓, C, V, M, 1, `-`, `=`, Esc through `scene.handleKeyDown` leave my tile and zoom and never call `onCloseRequest`; Return reaches `onChatKey`.
  - `testArrowsWithCommandControlOrOptionAreIgnored`: ← with each modifier during a call leaves `runs[3].presses` empty.
  - `testAHeldArrowAtTheStartDoesNotWalkMeOff`: ← held before `start()`; 60 frames later I am on my seat.
  - `testTheLastOneStandingWins`: bots late at call 2, me perfect → `onEnded(L(.ko).plazaFlagWinners(["나"]))` once at `calls[2].deadline`; `hint == nil`; `onFinished` once 5000 ms later.
  - `testFallingTogetherIsADraw`: everyone silent at call 4 → `onEnded(L(.ko).plazaFlagDraw)`.
  - `testTheCountdownCrownsEveryoneLeft`: all perfect → `show.bigText == "30"` at 40 000 ms and `"1"` at 69 500; the end at `PlazaFlagEnd.endsAt(last)` names all eight in seat order.
  - `testABotCanWinAfterIAmOut`: me silent, bots perfect but bot 0 late at call 9 → no end at `calls[0].deadline`; I stay grey; the end names the six left at the last call.
  - `testAHiddenWindowCatchesUpOnce`: bots that end the game at call 8; no frames from 0 to 30 000 ms, then one: I am out (late at call 0), `verdictTexts` hold only events shown in the last 800 ms, `onEnded` ran once and `onFinished` did not; a frame at 35 000 ms runs `onFinished` once (the 5 s count from the frame that showed the end).
  - `testTheEndRestoresThePlaza`: after `stop()`: zoom as before, `cameraFocus`, `keyFilter`, `onFrame` nil, my actor not grey and lift 0, root and camera children as before `start()`, I am still on my seat; `stop()` again changes nothing.

- [ ] **Step 2: Write the failing controller tests** (`PlazaHeadlessShell`, a `PictureFetcher` and `controller()`/`opened()` as in `PlazaRaceControllerTests`; a team world copied from its `world()`; the push harness copied from `PlazaFocusTests.pushed(focusing:menuOpen:)`; a recording shell as in `PlazaRaceTeamControllerTests`):
  - `testStartFlagSoloSeatsMeHidesTheGuideAndShowsTheLine`: `flagPlay != nil`, `hud.suppressed == [.shortcuts]`, `hint == plazaFlagStatus(remaining: 8)`.
  - `testPicturesArriveForTheCallerAndTheBots`: after `settle()`, the caller's and every owned actor's `fullSpriteHeight > 0` (through the controller's own order, defect log I1).
  - `testWithoutMrMimeTheGameStillRuns`: a fetcher with nothing for 122 → the caller is not attached and calls still judge me.
  - `testALatePictureAfterTheEndAddsNothing`: a gated fetcher; `endFlagGame()` before the gate opens; after it opens the root's children are those from before the start.
  - `testAnEggCannotStartIt`: an egg's controller → `flagPlay == nil`, tile unchanged.
  - `testATeammatesTackleDoesNotMoveMe`: `c.showTackle(from:on:)` during the game leaves my tile; the control without the game moves me.
  - `testARosterClickDoesNotWalkMeAway`: `c.walkToMember(other)` during the game, then frames → tile unchanged.
  - `testNothingIsSentDuringTheSoloTry`: in the team world, `transport.sent.count` is unchanged from the start through frames to the end banner; the teammate still sees my old tile; after `endFlagGame()` they see my seat and no game (`game`, `gameJoin` nil).
  - `testTheEndBannerLastsFiveSecondsAndTheEndRestores`: at the end `c.banner` is the winners' text; after 5 s of frames `flagPlay == nil`, `hud.suppressed` empty, zoom back.
  - `testClosingTheWindowEndsTheGame`: `handleClose()` mid-game → `flagPlay == nil`; `prepareScene()` again: no hook set, zoom from before the game, arrows walk.
  - `testAResizeKeepsTheRowInViewAndTheEndRestoresTheOldZoom`: zoom 3 before; started at 960×640 (zoom 2), resized to 600×372 → next frame zoom 1 and the new focus; at the end zoom 3.
  - `testTypingInTheChatFieldLetsCallsRunAndTheEndKeepsItsFocus`: Return opens the field; frames pass `calls[0].deadline` → I am out; the end calls no `focusScene` while the field is open.
  - `testStartingFromPhotoModeOrAFocusSeatsMe`: photo mode is left, a focus ends silently, I am on my seat.

- [ ] **Step 3: Run both** `swift test --filter 'PlazaFlagPlayTests|PlazaFlagControllerTests'` → FAIL.

- [ ] **Step 4: Implement.**
  - **Play.** `start()`: save `scene.zoom`; `scene.sit(at: PlazaCampfire.Seat(tile: seat, facing: .up))` (a teleport; only the seat value type is shared with the campfire); set `keyFilter` and `onFrame` (weak self); hold the view; `zero = uptime()`. `step`: `dt` clamped to 0…0.1 s; hold the view (`view(players:viewport: scene.size)`, written only when changed); for every call not yet checked whose `endsAt` has passed, in order, take each seat's out call as of that call's deadline and ask `PlazaFlagEnd.outcome` — the first answer ends the game (`onEnded` with the winners' or draw text, names from the seats); build the frame (caller from the call `index(at:)`; raised, out and verdicts from the runs; timer from the call `index(answering:)` after its `answerAt`; `big` = 3-2-1 while negative, `(countdownEnd − ms + 999) / 1000` floored at 0 from `countdownStart` until the end; `keysLine` until the end or my fall) and `show.show` it; report a changed hint; `onFinished` once, `endShow` after the frame that found the end (so a window hidden through the end still shows the result for 5 s). `handleKey`: Return and keypad Enter → false (chat); ←/→ not repeated and without Cmd, Ctrl or Opt → `press` on my run at `gameMilliseconds`; everything else → true. `loadPictures`: `.init(speciesID: 122, isShiny: false, form: nil)` for the caller (a placeholder result → `setCallerFrames(nil)`), `PlazaFlagBots.species[b]` for the bots (`actor.setFrames`), nothing after `stop()`.
  - **Controller** (one MARK section near the race's): `flagPlay` and a `flagArt` made once like `makeRaceArt()`. `startFlagSolo(seed:)` guards `scene`, `flagPlay == nil`, `!isRacing`, `subject().speciesID != nil` and the art (an `AppLog` line for each refusal, as the race logs); does `presentRace`'s first-race clean-up except the chat field (photo countdown, photo mode, overlay, table); `endFocusSilently()` if focusing; assigns `flagPlay` **before** `play.start()` (the teleport meets the position guard); `hud.suppressed = [.shortcuts]`; wires `onHintChange` → `refreshHint()`, `onEnded` → `showBanner(text, for: .milliseconds(PlazaFlag.endShow))`, `onFinished` → `endFlagGame()`; then `start()`, `refreshHint()`, `loadPictures(with: loader)`. `endFlagGame()`: `stop()`, `flagPlay = nil`, `hud.suppressed = []`, `refreshHint()`, one `sendPosition(inPlaza: true, scene:)`, `if !chatInput.isOpen { shell.focusScene() }`. One line each elsewhere: `canBePushed` gains `&& flagPlay == nil`; `walkToMember` returns early (after `shell.focusScene()`) while `flagPlay != nil`; `refreshHint` gets `else if let play = flagPlay { text = play.hint }` right after its photo-mode branch; the `onLocalPositionChange` closure returns early while `flagPlay != nil`; `handleClose` calls `endFlagGame()` beside `endSoloRace()`; `showBanner` sleeps `duration`.
  - **Wiring.** `PokeTokenBarApp.swift`: `if CommandLine.arguments.contains("--flags-solo") { plaza.show(); plaza.startFlagSolo() }` with a "Hidden:" comment like the race's. `members.txt`, sorted before `startSoloRace`: `PlazaWindowController.startFlagSolo | A7 | n/a: a hidden dev launch argument (--flags-solo) of the Mac app; the Windows app has no such argument`. `plaza-dev.sh`: argument `flags` (usage `[2|race|flags]`) adds `--flags-solo` to instance 1, a header line and a "[청기백기 — 혼자]" block (← 청기, → 백기, first press counts, seven bots, nothing sent, back to the plaza 5 s after the end, run again to replay); the together-race block is skipped for `flags` too.

- [ ] **Step 5: Run** both suites, then F, and `bash -n scripts/plaza-dev.sh` → PASS. Inject, one at a time: drop `&& flagPlay == nil` from `canBePushed` → `testATeammatesTackleDoesNotMoveMe` FAILS; drop the position guard → `testNothingIsSentDuringTheSoloTry` FAILS; call `focusScene()` unconditionally in `endFlagGame` → the chat test FAILS; restore each.

- [ ] **Step 6: Render for the owner.** `PlazaFlagRenderTests+Mac.swift` (listed in `mac-only.txt` with a comment line), skipped unless `PTB_RENDER_OUT` is set: the plaza from `PlazaRenderScenes.stage(_:on: SpriteKitStage(size:))`, a solo play whose seed is the first in 1…200 where exactly two bots are out by 20 s, me pressing perfectly; drawn through `PlazaOffscreenRenderer` and `PlazaRenderHarness.skScene(of:)` (no window) at 600×372 and 960×640, backing 2, at four moments: a plain call with mixed flags, a trick's first motion, two fallen with stars, the countdown at 45 s. Writes one labelled grid `flag-game.png`; real sprites from `PTB_PLAZA_RENDER_SPRITES` when set, else the fixture blocks with no caller (it prints which). Show it with `open -g` and check: all nine visible at 600×372, names not overlapping, raised cloths above heads, lowered ones tucked behind, grey and stars as D2. The top line and the banner are HUD pills and are not in this picture.

- [ ] **Step 7: Commit and open the PR.** `feat(team): try the plaza flag game alone against bots (hidden)`. Image: the render, labelled as sample data with sample names; the body says the game is reachable only through `--flags-solo`.

- [ ] **Step 8: The owner's turn.** Ask them to run `! bash scripts/plaza-dev.sh flags` in the worktree and to judge speed, tricks, length, the look (spacing, flag size, grey, stagger) and the 5-second end. Numbers change in `PlazaFlag` and spec §3.2; the pinned call-list hashes are then rewritten (nothing has shipped, so no `flags2`). **Do not start stage 2 before they answer.**

---

## Rulings where the spec is silent

> **Superseded during execution (2026-12-14).** The owner picked a half-ring with the caller behind the fire after the first render. Task 4's `seatRow = 19` / `callerRow = 17` single row, and rulings 2, 4 and 14 below, describe the layout as first planned. The code now has the caller on row 14 and a half-ring on rows 15/17 (`PlazaFlagLayout.seats`); plates rise only when same-row neighbours would touch; "좋아!" shows over my seat only (ruling F2). See the execution ledger and the spec §5.1–5.2.

1. **Bots:** seven (eight players), fixed accuracies 80–98.5 % (`PlazaFlagBots.accuracy`), one seeded roll per call. Right: the answer 0.2 s to 60 % of the limit after the answer moment. Wrong: on a trick, the decoy during its first motion; on a plain call, the other flag or silence, half each. Pictures #25, 4, 7, 94, 133, 1, 39 (the look sheet's cast), names "봇 1…7", drawn by the game only (no roster row, not targetable). *If wrong:* the solo try feels too easy or too hard, or rarely reaches the countdown; constants only.
2. **Seats:** me in seat 3 of 0…7; row 19, one tile apart, centred on x 24 (eight: x 20…27); the caller at world x 24.0 tiles (between the fire's columns) on row 17, facing down; no name plate for Mr. Mime. *If wrong:* crowding at one-tile spacing; spacing is `seats(_:)` plus `neededRect`.
3. **Zoom:** the largest of 1…3 fitting the row left of the roster with 90 pt top and 40 pt bottom kept clear (600×372 → 1, 960×640 → 2, 1600×1000 → 3). The shortcut guide hides during the game: its keys do nothing then, and at 600 wide it would cover the left seats. *If wrong:* keeping the guide makes all eight unfittable at 600×372.
4. **Name plates:** odd seats' plates rise one plate height when neighbours would touch; this adds `plateLift` to every `PlazaActor` (0 outside the game). *If wrong:* without it, names overlap at 600×372 (spec §9 check fails).
5. **Flags:** blue on the screen's left for caller and players ("왼손 청기" read as the screen's left, matching ← and the look sheet); caller flags at 2 points a sheet pixel (the map's pixel size), players' at 1; raised cloth 2 pt above the head, pole never below the foot; lowered = the cloth slid to y 33; colours copied from the look sheet's C1. *If wrong:* look only; constants in `PlazaFlagArt`/`PlazaFlagLayout`.
6. **Timing:** the first call starts 0.8 s after "1"; the trick chance rises 2 points a call from call 4 (30 % → 50 % at call 14); the two tricks 50/50; "들었다 바꾸기" lowers and raises at the same moment. Limits and rests depend only on the call number; with the spec's numbers they reach their floors at call 17, before 40 s, so the countdown runs at the fastest speed with no special case (a test pins it). *If wrong:* retune `PlazaFlag`; rewrite the pins before release.
7. **Judging moment:** a wrong press shows and eliminates at max(press, answer moment), so a fall never shows before the trick resolves; "좋아!" likewise. *If wrong:* at most 0.35 s later than an instant reading; one line.
8. **The end:** checked at each call's deadline; the last call is the one under way at 70 s and ends at max(its deadline, 70 s); a draw names the seats that fell at that call. Banner "○○ 승리!" / "○○, ○○ 승리!" / "무승부". *If wrong:* a lone survivor is named up to one limit after the last fall; copy changes in `TeamLocalization`.
9. **After the end:** one restore moment 5 s after the frame that showed the end (banner, caller, grey and stars, camera, zoom, keys, guide); keys stay locked those 5 s and after my own fall. I stay on my seat. *If wrong:* 5 s of waiting; splitting the moment is small.
10. **Keys:** arrows with Cmd, Ctrl or Opt are ignored (the tables' rule; the spec names Cmd); Return and keypad Enter open the chat; everything else, Esc included, does nothing; the keys line hides once I fall. *If wrong:* none in practice.
11. **Nothing sent:** my plaza position is not sent while the solo game runs (the teleport included); when it ends it is sent once, as after a walk. Stage 2 must send seats instead. *If wrong:* teammates see me at my old tile during a solo try, then jump; the guard is one line.
12. **Refusals and clean-up:** an egg cannot start (spec §3.1); no tile sheet, no game (as the race). A running focus ends silently; photo countdown, photo mode, overlays and tables close as for a race; an open chat field stays. *If wrong:* a dev-only start path; easy to change.
13. **Zoom through `scene.zoom`:** the saved zoom preference holds the game's zoom until the end writes the old one back. *If wrong:* after a crash mid-game the plaza opens at the game's zoom once.
14. **Where texts go:** the top line is the plaza's hint pill (other hints yield while a game runs); 3-2-1 and the countdown are one big camera text 76 pt under the window's top; the result is the plaza's banner, made 5 s for this; "좋아!"/"탈락" show 0.8 s over every seat, bots included; the time bar is a flat 48×4 bar above the caller's flags. *If wrong:* a banner and the hint together could touch the big number (the render does not show pills); constants.
15. **Reused race code:** `PlazaRaceStars` and `CameraText` are used as they are, since race files are not edited. *If wrong:* if `race2` renames or moves them, whoever merges second follows the rename.
16. **No restart key:** the solo try is replayed by running the script again (new seed). *If wrong:* about 10 s per retry for the owner; an R key is a small later change.
