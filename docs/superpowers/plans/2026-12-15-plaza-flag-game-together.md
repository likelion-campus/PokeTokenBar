# Plaza Flag Game, Stage 2: Playing Together and Launch — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship "청기백기" as the seventh lobby minigame (spec §8 item 2). This covers the shared state, presence reports, the dealer's end and winners, watchers, the M-menu row, the invitation card, TEAM.md with Mac and Windows captures, and the Windows selftest.

**Architecture:**
- Each PC judges itself, as in stage 1: its own run on its own clock from its own sight of the lock. It reports `(passed, out, presses, side)` in a new presence field `gameFlag`.
- The dealer (host, else the smallest id playing, as for the race) reads those reports in seat order and marks leavers after `PlazaBomb.absenceGrace`. It runs the end rule on round numbers only, and writes the whole result once, with the end, into `PlazaGameState.flags`.
- Every PC derives the outcome and the frozen picture from those written results, so no two clocks are ever compared.
- The play (`PlazaFlagPlay`) gains three seat kinds: me (keys), a teammate (their reports, drawn on the plaza's actor looked up by id each frame), and a bot (solo only). It also gains a watching mode (no seat of mine: draw only) and an end handed in from outside.
- The controller builds a play for players and for watchers that saw the invitation. It publishes my report, feeds teammates' reports, and gives the plaza back after the 5 s banner.

**Tech Stack:** Swift 6 (SwiftPM), XCTest. Shared sources under `Sources/PokeTokenBar/Team` serve the Mac and Windows. The Windows selftest is in `Sources/PokeTokenBar/Platform/Windows/` (Win32, CI only). Documents: `TEAM.md`, `assets/`, `docs/reference/`.

**Spec:** `docs/superpowers/specs/2026-12-14-plaza-flag-game-design.md` (Korean, binding). §3.4, §4, §5, §6, §9, §10 and §14 bind this plan. The stage-1 plans `docs/superpowers/plans/2026-12-14-plaza-flag-game-solo.md` and `…-sequence.md` and their ledgers' rulings still hold. The precedent is the race: `2026-12-12-plaza-obstacle-race-together.md` (dealer, wire, controller) and `2026-12-13-plaza-obstacle-race-launch.md` (menu, selftest, docs).

**Owner decisions already made (2026-12-15):**
- Release as soon as ready, with the stage-1 numbers as they are. After release, changing the sequence or judging numbers needs the kind `flags2` (§10).
- No multi-PC test before release (§8).
- Bots are solo-only. A team game has no bots.

**Not in this plan:** opening the PR, gist images, merging, the team release, and dispatching CI. The controller does all of these. Steps marked **(controller)** are hand-off points.

## Rulings (where the spec is silent; each is listed for the owner)

- **R1 One write.** The dealer writes `PlazaFlagState` once, with the end: one `PlazaFlagStanding` per seat. Live progress comes only from presence, for players and watchers alike. There is no `step` field: `PlazaFlag.keys` is `[-1]` without a payload and `[results.count]` with one, which lets a copy carrying the results beat an old app's relay without them.
  - *Cost if wrong:* a later mid-game write would add an optional field, which old builds ignore.
- **R2 Leaving is a forfeit.** A seat that is not playing (no in-plaza presence with `gameJoin == s.id`) for `PlazaBomb.absenceGrace` is left for good, even if it comes back. Leavers are excluded from win and draw. When only one seat stays, it wins at once, even if it had already fallen. "Left" beats "out". The rule is a pure function of the written results, so every PC agrees.
  - *Cost if wrong:* in the rare "B fell, then A quit" case, B is shown as the winner instead of "무승부". The fix is one branch in `ending`.
- **R3 The end freezes on the deciding round.** A seat is drawn grey at the end iff it is out, not left, and not a winner. Once an ending is found, every other staying seat fell at or before the deciding round, so a winner who went on and fell in a later round on its own screen stays in colour. This applies in solo and in team games, and it replaces `endMs`.
  - *Cost if wrong:* looks only.
- **R4 The report.** It holds `game`, `passed`, `out` (omitted when false), `presses` (counted presses so far, at most 250) and `side` (the last counted press).
  - A receiver flashes `side` for `PlazaFlag.pressFlash`, timed from its own receipt of a larger `presses`. It shows "탈락" for `verdictShow`, timed from its own receipt of `out`.
  - The report goes out on every counted press. It also goes out whenever my standing changes, because the 0.2 s game loop recomputes it, so a late fall is reported with the window hidden.
  - *Cost if wrong:* remote flashes lag by the network delay (spec §12 accepts this).
- **R5 Who watches.** A non-player gets the show only if its own engine held this game while it was recruiting (clock-free). Anyone else, for example someone who opened the plaza mid-game or during the 3-2-1, gets the status line "청기백기 진행 중".
  - *Cost if wrong:* a late watcher sees no caller and no flags, only the players standing at their seats.
- **R6 The watcher's top line.** It goes in the hint pill, as for players, so watchers' plaza hints are hidden for the game. The status pill is hidden while any play shows.
  - *Cost if wrong:* a watcher misses interaction hints for 1–6 minutes.
- **R7 No rings and no minimap marks** for flags (`PlazaGameView.alive` stays empty). Grey and stars already mark the fallen.
  - *Cost if wrong:* one branch.
- **R8 The banner reuses stage 1's strings** (`plazaFlagWinners`, `plazaFlagDraw`) for 5 s, for players and watchers. An end without results says `plazaGameOverBanner`. Every winner gets the party emote.
  - *Cost if wrong:* copy only.
- **R9 The solo try stays** (`--flags-solo`) as the tuning tool.
  - It leaves a joined lobby and refuses while I play a started lobby game.
  - While it runs, the card's join and start do nothing and no watcher show is built.
  - A team flag game that seats me ends a solo race.
  - *Cost if wrong:* dev-only paths.
- **R10 Selftest path.** The Windows selftest drives the solo try with FIXTURE pictures through `startFlagSolo(seed:pictures:)`. There is no new seam.
  - *Cost if wrong:* the selftest covers the play, the show and the hooks, but not the engine, which `windows.yml` covers through the shared unit tests.
- **R11 Nothing before `start()`.** A play changes nothing in the scene until `start()`: nodes are made in `init` and attached in `start()`. `stop()` before `start()` only marks it stopped.
- **R12 Teammates without an actor.** A teammate seat with no actor in my scene draws nothing and does not count in my "남은 사람". A playing teammate with no report yet counts as in.
- **R13 Pushes and position.** Only a seated player (solo or team) is protected from pushes, drags and roster walks. Watchers are not. Only the solo try withholds my position.
- **R14 Wire values.** `PlazaFlagSide` raw values become `"blue"`/`"white"` for the wire.
- **R15 Seven rows fit** in 600×372 with real text: a probe measured the menu's bottom at 298 pt of 372 with no pill above. No layout change is needed. With 1.5× text, the menu already overflows at six rows, and that stays a REPORT line.
- **R16 Unknown stayer.** When the dealer writes the end, an unknown standing becomes `(passed: 0, out: false)`. It can only be the stayer of R2's one-seat case.

## Carry-overs (spec §14, stage-1 final reviews)

| # | Decision | Task / test |
|---|---|---|
| 1 Leaver | R2: `left` in the standing, excluded; one stayer wins at once | T1 `testALeaverNeverWinsOrDraws`, `testTheOneWhoStaysWinsAtOnce`; T6 `testALeaverIsNeverInTheResultAndTheOneWhoStaysWins` |
| 2 `endMs` | R3: the frozen picture from round numbers and the written results; `endMs` deleted | T1 `testAnEndFoundLateFreezesOnItsOwnMoment` (kept), `testAWinnerIsNeverDrawnGrey`; T3 `testTheSharedEndFreezesFromTheWrittenResults` |
| 3 `zip` | One `[PlazaFlagEnd.Seat]` replaces the `ids` and `standings` arrays | T1 (signature) |
| 4 Completeness | `Seat.standing == nil` is unsettled at every round; `.draw([])` only when every seat left | T1 `testASeatNotHeardFromHoldsTheEnd`, `testEveryoneLeavingIsAnEmptyDraw`; T6 `testTheDealerWaitsForEveryReportThroughTheRound` |
| 5 Actor by reference | `PlazaFlagSeat.Kind`; the show looks up `.teammate` by id each frame | T2 `testATeammateWhoLeavesAndReturnsIsDrawnOnTheNewActor` |
| 6 Per-seat source | me = keys, teammate = `PlazaFlagRemoteSeat` from reports, bot = known presses | T3 |
| 7 Construction | R11 | T2 `testAPlayBuiltButNeverStartedLeavesNoTrace`; T7 `testAGameThatVanishesInTheCountdownLeavesNoHook` |
| 8 Exclusion | Lobby games exclude each other by construction (one `PlazaGameState`); R9 for the solo paths | T9 |
| 9 Photo | `photoActor` uses the grey picture while `greyed` | T8 `testAGreyedActorPhotographsGrey` |

## Global Constraints

- **Where:** only `.worktrees/race-design`, branch `feat/plaza-flag-game` (stage 1 at 55e328f7). Never the main checkout, never bare `git stash`. Every `gh` call passes `--repo likelion-campus/PokeTokenBar`.
- **Commits:** English Conventional Commits. Implementers end each one with `Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>`.
- **Shared code:** shared sources under `Sources/PokeTokenBar/Team`:
  - import only `Foundation`/`Observation`;
  - have no body-level `#if os`;
  - draw only through `PlazaStage`/`PlazaNode`/`PlazaSprite` (`SharedSourcesScanTests`).
- **Strings:** Hangul literals live only in `Team/TeamLocalization.swift` (`TeamLocalizationTests`). Flag strings go in its flag `extension L`, except the three exhaustive `PlazaGameKind` switches (`plazaGameName`, `plazaGameRules`) and `maxPlayers`.
- **Determinism:**
  - Integer arithmetic only, from `PlazaSplitMix64`.
  - No decision depends on `Set` or `Dictionary` iteration order. The dealer walks `s.players` in seat order, and sets and dictionaries are used for membership and lookup only.
  - The round list, `PlazaFlag` numbers and the round pins (`PlazaFlagRoundsTests`) must not move. After this release, any change needs `flags2` (§10).
- **Two judging rules** (spec §2, §4):
  - Never re-measure another PC's screen. A report is taken as the reporter's own verdict.
  - Never compare timestamps from different PCs. Clock skew of ±45 s changes no result.
- **Peer input is untrusted.** Every received field is range-checked (`PlazaFlagReport.accepted`, `PlazaFlag.accepted`), and a bad game state is dropped whole (`PlazaGame.accepted`). A list naming a member is a claim: "playing" needs the member's own in-plaza presence with `gameJoin == s.id`.
- **No `default:`** in a `switch` over tiles, `PlazaGameKind`, `TeamMessage` or `PlazaFlagSeat.Kind` (`Sweep` suites).
- **No art drawn in code** (§7). Nothing new is drawn. Captures use sample names, labelled as such.
- **Race files are not edited** (`Team/Plaza/Race/`). Another agent is reworking the race (`race2`, branch `likelion-simu/race-rework`) and will likely release first. Task 12 merges `origin/main`.
- **Idle cost** with no game is today's (§9). There is no new timer or loop. The 0.2 s game loop and the scene's `onFrame` do all the work, and `onFrame`, `keyFilter` and `cameraFocus` are nil whenever no play exists.
- **Test style:**
  - `@MainActor` tests are `async`.
  - A test that builds `PlazaScene(` calls `pinPlazaClock(scene)`.
  - Shared tests compare rectangles only with `PlazaTestGeometry`.
  - Every `func test…` sits inside its `XCTestCase` class.
  - New test classes are named `PlazaFlag…` so the filter covers them.
  - A new Mac-only test file is listed in `Tests/PokeTokenBarTests/mac-only.txt`.
- **Parity:** a member that `PokeTokenBarApp.swift` reads or calls has a row in `Tests/PopoverParity/members.txt`. `startFlagSolo` keeps its row: its new parameter has a default.
- **Hands off the window server:** never launch the app or open a window. Pictures are offscreen renders through env-gated XCTests (`PTB_RENDER_OUT`, `PTB_PLAZA_SHOT_OUT`, real sprites via `PTB_PLAZA_RENDER_SPRITES`).
- **Windows-only files** (`Platform/Windows/**`) do not compile on the Mac. Check them by reading the diff and grepping every shared name they call (the list is in Task 10). The PR merges only after its `windows` and `windows-app` runs finish green.
- **One `swift build`/`swift test` at a time.** Before every commit, run filter **F** and read the final `Executed N tests, with M failures` line, not a per-suite count:

  ```
  swift test --filter 'PlazaFlag|PlazaGame|PlazaRace|PlazaAuction|PlazaChip|PlazaBerry|PlazaDraw|PlazaHUDMenus|PlazaWindow|PlazaScene|PlazaActor|PlazaPhoto|TeamWire|TeamSession|TeamHostile|TeamRuntime|SpriteKit|Mirror|Sweep|TeamLocalization|ScanTests|GuardTests|GateTests|TestIsolationTests|WindowsScanRootPathTests|UsageEnvironment|SharedSources|PopoverParity|ToolLaunchArgument|AppWiring'
  ```
- **TDD is literal.** Paste the failing lines (a compile error or an assertion) into the task report as RED before writing code. A test that only pins existing behaviour says so, and gets an injected fault instead.
- **Every new guard gets an injected fault** (named in its task) that makes its test fail. Then the fault is restored.

## Review Focus

1. **Two players, and the other closes the plaza mid-round.** I win within about 3 s. The result is never a draw, and the leaver is never named. Tests: T6 `testALeaverIsNeverInTheResultAndTheOneWhoStaysWins`; T7 `testClosingThePlazaLeavesTheGameAndTheOtherWins`.
2. **A teammate's report is late or missing** (lag, or a slow PC). The dealer never ends early, never reads silence as "still in" or as "out", and ends right once the report lands, whatever the clocks say. Tests: T6 `testTheDealerWaitsForEveryReportThroughTheRound`, `testTheSameGameEndsTheSameWithLagAndClocksFortyFiveSecondsApart`.
3. **The host (the dealer) closes the plaza mid-game.** The next dealer takes over, marks the host left, and ends the game right. Test: T6 `testTheHostLeavingHandsTheEndToTheNextDealer`.
4. **My window is hidden or minimized through my fall and the end.** My late fall still reaches the dealer. When the window shows, the banner shows once and lasts 5 s, the winner is not grey, and the plaza is restored. Test: T7 `testAHiddenWindowStillReportsMyFallAndShowsTheEndOnce`.
5. **A watcher during the game.** Their arrows walk, a teammate's tackle pushes them, and photo mode works and shows a fallen player in grey. Nothing of the game remains after it. Tests: T8 `testAWatcherWhoSawTheInvitationSeesTheShowAndKeepsTheirKeys`, `testAWatcherCanBePushedAndTakePhotos`, `testAGreyedActorPhotographsGrey`.

## File Structure

| File (under `Sources/PokeTokenBar/Team/Plaza/` unless noted) | Change |
|---|---|
| `Flag/PlazaFlagJudge.swift` | T1: `PlazaFlagStanding.left`, Codable; `PlazaFlagEnd.Seat`, `ending(_:lastRound:)`, `Ending.isGrey` |
| `Flag/PlazaFlagShow.swift` | T2: `PlazaFlagSeat.Kind`, per-frame actor lookup, `attach()` |
| `Flag/PlazaFlagPlay.swift` | T1: freeze by round. T2: seat kinds, `start(zero:)`. T3: watching, reports, `team(...)`, `end(with:)` |
| `Flag/PlazaFlag.swift` | T3: `PlazaFlagSide` String raw + Codable; `maxPresses` |
| `Flag/PlazaFlagReport.swift` (new) | T3: `PlazaFlagReport`, `PlazaFlagRemoteSeat` |
| `Flag/PlazaFlagGame.swift` (new) | T4: `PlazaFlagState`, `PlazaFlag.accepted/keys/tie/ended/ending(of:)`. T6: `PlazaFlagLocal` |
| `PlazaGame.swift` | T4: kind `flags`, payload, `accepted`, `precedes`, `dropAbandoned`, lock. T6: `// MARK: - 청기백기` engine |
| `PlazaGameView.swift` | T4: flags branch (status only) |
| `Team/TeamLocalization.swift` | T4: name, rules, `plazaFlagWatching` |
| `Team/TeamWire.swift`, `Team/TeamSession.swift` | T5: `gameFlag` |
| `PlazaWindowController.swift` | T6: `publishGame` and `tick(flags:)`. T7–T9: `syncFlags`, `presentFlagPlay`, role guards, banners. T10: `startFlagSolo(seed:pictures:)` |
| `PlazaActor.swift` | T8: grey photo |
| `Platform/Windows/WindowsSelftestPlazaInput.swift`, `WindowsSelftestPlaza.swift` | T10: `plazaFlagChecks` |
| `assets/windows/SHOT-LIST.txt`, `TEAM.md`, `assets/…`, spec, `scripts/plaza-dev.sh`, `docs/reference/windows-differences.md` | T10–T11 |

Clocks stay as in stage 1. **Game ms** is `Int`: 0 is the end of the 3-2-1, and my 3-2-1 starts at my own first sight of the lock. Rounds are 0-based in code.

---

### Task 1: The end rule takes seats, leavers and unknowns, and freezes on its round

**Files:**
- Modify: `Flag/PlazaFlagJudge.swift`, `Flag/PlazaFlagPlay.swift` (the solo end only)
- Test: `Tests/PokeTokenBarTests/PlazaFlagEndTests.swift` (rewrite), `PlazaFlagPlayTests.swift` (one new test)

**Interfaces — Produces:**

```swift
struct PlazaFlagStanding: Codable, Hashable, Sendable { var passed: Int; var out: Bool; var left = false }   // written by the dealer (T4)
extension PlazaFlagEnd {
    struct Seat: Equatable, Sendable { let id: String; let standing: PlazaFlagStanding? }   // nil: nothing heard yet
    /// Replaces ending(ids:standings:lastRound:). Leavers are left out of everything. One seat staying while some seat left wins at once.
    /// Otherwise: the first round k at which every staying seat is settled and at most one has passed > k, or the last round once settled.
    static func ending(_ seats: [Seat], lastRound: Int) -> Ending?
}
extension PlazaFlagEnd.Ending {
    var winners: [String] { get }                       // the outcome's winners, else []
    func isGrey(_ seat: PlazaFlagEnd.Seat) -> Bool      // out && !left && not a winner (R3)
}
```

The algorithm:
1. `stay` is the seats with `standing?.left != true`.
2. If `stay.count == 1 && seats.count > 1`, return `Ending(round: stay[0].standing?.passed ?? 0, outcome: .winners([stay[0].id]))`.
3. Otherwise run stage 1's loop over `stay`. A nil standing returns nil, so it is unsettled at every k. With nobody staying, the loop gives `.draw([])` at k = 0.

- [ ] **Step 1: Rewrite `PlazaFlagEndTests`, which will fail.** `s(_ passed:, _ out:, left: Bool = false)` gives `Seat`s with ids a, b, c in order, and `nil` gives an unheard seat. `(k, outcome)` is shorthand for `Ending(round: k, outcome: outcome)`.
  - Kept, ported to seats: `testTheLastOneStandingWins`, `testTheEndWaitsForEveryResultOfTheRound`, `testFallingTogetherIsADraw`, `testPassingTheLastRoundCrownsEveryoneLeft`, `testTwoOrMoreLeftGoOn`, and the last-round draw test.
  - `testLeavingCountsAsAFall` is deleted. It pinned the old rule.
  - `testASeatNotHeardFromHoldsTheEnd`: `[s(1,true), nil] → nil`; `[nil, nil] → nil`; `[s(2,false), s(1,true), nil] → nil`.
  - `testALeaverNeverWinsOrDraws`:
    - `[s(4,false,left:true), s(4,true), s(4,true)] → (4, .draw(["b","c"]))`;
    - `[s(5,false,left:true), s(4,true), s(5,false)] → (4, .winners(["c"]))`;
    - no outcome ever names a.
  - `testTheOneWhoStaysWinsAtOnce`:
    - `[s(2,false,left:true), s(2,false)] → (2, .winners(["b"]))` (b is still answering round 2);
    - `[s(3,false,left:true), s(3,true)] → .winners(["b"])` (b had fallen; the leave is a forfeit, R2);
    - `[s(0,false,left:true), nil] → .winners(["b"])`.
  - `testEveryoneLeavingIsAnEmptyDraw`: `[s(1,false,left:true), s(2,true,left:true)] → (0, .draw([]))`.
  - `testAWinnerIsNeverDrawnGrey`: in `(2, .winners(["a"]))`, `isGrey` is false for `a = s(3,true)` (late after winning), true for `b = s(2,true)`, and false for `c = s(1,true,left:true)`.
  - `testAStandingRoundTrips`: JSON encode and decode `s(7,true,left:true)` and get it back equal.
- [ ] **Step 2: Add to `PlazaFlagPlayTests`** `testTheFrozenPictureFollowsTheDecidingRound`. Bots are `perfectBots(until: 2)`. I pass rounds 0–2 and then stay silent. The frame that finds the end comes at `rounds[3].deadline + 10`:
  - I am not grey, even though round 3 made me late;
  - every bot is grey;
  - `onEnded` got `winners(["나"])` once.
- [ ] **Step 3: Run** `swift test --filter 'PlazaFlagEndTests|PlazaFlagPlayTests'`. Expected: it fails to compile (`Seat`, `isGrey`). Paste as RED.
- [ ] **Step 4: Implement.** In `PlazaFlagPlay.step`:
  - Build the seats from `seats` and `runs` in seat order.
  - On finding an ending, keep it and the seats it was found with.
  - Over frames, `frame.out[i] = ending.isGrey(endSeats[i])`.
  - Delete `endMs`. `finishAt = ms + endShow`, as before.
- [ ] **Step 5: Run** the Step 3 filter. Expected: PASS, with `testAnEndFoundLateFreezesOnItsOwnMoment` and `testAHiddenWindowCatchesUpOnce` unedited.
- [ ] **Step 6: Inject three faults, one at a time:**
  1. Read a nil standing as `(0, false)`. `testASeatNotHeardFromHoldsTheEnd` fails.
  2. Keep leavers in `fell`. `testALeaverNeverWinsOrDraws` fails.
  3. Make `isGrey` ignore winners. `testTheFrozenPictureFollowsTheDecidingRound` fails.

  Restore each.
- [ ] **Step 7: Run F, then commit** `feat(team): end the flag game on seats with leavers and freeze it on its deciding round`.

---

### Task 2: Seats find their actor each frame, and a play touches the scene only once started

**Files:**
- Modify: `Flag/PlazaFlagShow.swift`, `Flag/PlazaFlagPlay.swift`, `PlazaWindowController.swift` (the call site of `solo`, unchanged in behaviour)
- Test: `PlazaFlagShowTests.swift`, `PlazaFlagPlayTests.swift`, `PlazaFlagRingTests.swift`, `PlazaFlagRenderTests+Mac.swift`. Port the seat literals, and turn `runs[3].` into `runs[3]?.`.

**Interfaces — Produces:**

```swift
struct PlazaFlagSeat {
    enum Kind { case me, teammate, bot(PlazaActor, presses: [[PlazaFlagPress]]) }   // replaces actor + ownsActor
    let id: String; let name: String; let tile: TilePoint; let kind: Kind; var facing: PlazaDirection = .up
}
// PlazaFlagShow
func actor(_ seat: Int) -> PlazaActor?   // .me → scene.myActor; .teammate → scene.memberActor(id), asked every call; .bot → its own
func attach()                             // adds every node, the bots, and the caller if its frames came; `init` adds nothing to the scene
// PlazaFlagPlay
init(seed: UInt64, seats: [PlazaFlagSeat], scene: PlazaScene, art: PlazaFlagArt, uptime: @escaping () -> TimeInterval,
     reduceMotion: Bool, endsItself: Bool)      // replaces init(seed:seats:me:presses:…); solo passes endsItself: true
let me: Int                                     // the .me seat (exactly one in this task; T3 makes it optional)
private(set) var runs: [PlazaFlagRun?]          // .me: from my keys; .bot: known presses; .teammate: nil
func start(zero: TimeInterval? = nil)           // nil: now. `show.attach()` happens here (R11)
func stop()                                     // always marks stopped; undoes hooks and nodes only after start()
```

Every per-seat drawing step (flags, stars, verdict and dots labels, `greyed`, `plateLift`, plate staggering) goes through `show.actor(i)`. A seat with no actor draws nothing that frame. A `.teammate` seat in this task is drawn as in, with no flag; Task 3 gives it reports. `setCallerFrames` before `attach()` only keeps the frames. `remove()` resets `greyed` and `plateLift` on the actors it can still find, and detaches the bots and the caller.

- [ ] **Step 1: Write the failing tests.**
  - `PlazaFlagShowTests.testATeammateWhoLeavesAndReturnsIsDrawnOnTheNewActor`:
    - Seat 0 is `.teammate` "t". Add "t" with `scene.applyMembers([PlazaSceneMember(memberID: "t", nickname: "t", isAway: false, tile: seat0, facing: .up, isWalking: false)])`, give it frames, and show `out[0] = true`. The actor `memberActor("t")` is grey, with stars at its head.
    - Apply `[]`, then apply "t" again. This makes a new actor; give it frames and show the same frame. The new actor is grey and the stars follow its rect.
    - While "t" was absent, a frame placed no star or flag for seat 0.
  - `PlazaFlagPlayTests.testAPlayBuiltButNeverStartedLeavesNoTrace`:
    - Build the rig's play without `start()`. Root and camera children are identical (by identity) to before, no bot actor is attached, and `scene.keyFilter`, `onFrame` and `cameraFocus` are nil.
    - Then `stop()`, then `start()`: still nothing.
    - A `loadPictures` result arriving afterwards attaches no caller.
  - `PlazaFlagPlayTests.testTheClockCanStartFromAnEarlierZero`: `start(zero: zero - 1.5)` puts `gameMilliseconds` at `-1500`.
- [ ] **Step 2: Port the stage-1 tests' literals.** `actor: scene.myActor, ownsActor: false` becomes `kind: .me`. A bot becomes `kind: .bot(actor, presses: bots(b, rounds))`. Construction moves to the new `init` with `endsItself: true`. No assertion changes.
- [ ] **Step 3: Run** `swift test --filter 'PlazaFlagShowTests|PlazaFlagPlayTests|PlazaFlagRingTests|PlazaFlagControllerTests'`. Expected: it fails to compile. Paste as RED.
- [ ] **Step 4: Implement.**
- [ ] **Step 5: Run** the Step 3 filter. Expected: PASS. Every stage-1 assertion is unchanged.
- [ ] **Step 6: Inject two faults, one at a time:**
  1. Cache the teammate's actor at init. The leave-and-return test fails.
  2. Attach in `init` again. The never-started test fails.

  Restore both.
- [ ] **Step 7: Run F, then commit** `refactor(team): look up flag seats' actors each frame and attach the flag show only once started`.

---

### Task 3: Teammates from their reports, my report, watching, and the shared end in the play

**Files:**
- Create: `Flag/PlazaFlagReport.swift`
- Modify: `Flag/PlazaFlag.swift`, `Flag/PlazaFlagPlay.swift`
- Test: `Tests/PokeTokenBarTests/PlazaFlagReportTests.swift` (new), `PlazaFlagPlayTests.swift` (a team rig beside the solo one)

**Interfaces:**
- Consumes: Tasks 1–2.
- Produces:

```swift
enum PlazaFlagSide: String, CaseIterable, Codable, Sendable { case blue, white }   // R14
extension PlazaFlag { static let maxPresses = 250 }        // Σ (3 + i) for i in 0..<maxRounds

/// My own judgement of my flag game, on my presence (spec §4).
struct PlazaFlagReport: Codable, Hashable, Sendable {
    var game: String
    var passed: Int                   // rounds passed in a row from round 0
    var out: Bool?                    // nil while in
    var presses: Int                  // counted presses so far
    var side: PlazaFlagSide?          // the last counted press
    var standing: PlazaFlagStanding { get }
    /// game 1...TeamWire.maxFieldBytes bytes; passed 0...maxRounds; out only with passed < maxRounds; presses 0...maxPresses; side only with presses > 0
    static func accepted(_ r: PlazaFlagReport?) -> PlazaFlagReport?
}

/// A teammate's seat as my screen knows it (R4). Times are my game ms.
struct PlazaFlagRemoteSeat: Equatable, Sendable {
    private(set) var report: PlazaFlagReport?
    mutating func take(_ r: PlazaFlagReport?, at ms: Int)     // stamps a larger `presses` and a first `out` at ms
    func raised(at ms: Int) -> PlazaFlagSide?                 // side in [pressSeen, pressSeen + pressFlash), nil once out
    func showing(at ms: Int) -> PlazaFlagRun.Verdict?         // .wrong in [outSeen, outSeen + verdictShow)
    var standing: PlazaFlagStanding? { get }
}

// PlazaFlagPlay
static func team(seed: UInt64, players: [String], names: [String], me: String, scene: PlazaScene, art: PlazaFlagArt,
                 uptime: @escaping () -> TimeInterval, reduceMotion: Bool) -> PlazaFlagPlay   // players[i] == me → .me, else .teammate; endsItself false
let me: Int?                          // nil: watching
var isPlayer: Bool { get }
func take(playing: Set<String>, reports: [String: PlazaFlagReport])   // teammates playing now, and their reports for this game
func report(game: String) -> PlazaFlagReport?                         // mine at gameMilliseconds; nil when watching
var onReport: (() -> Void)?                                           // after each counted press
func end(with results: [PlazaFlagStanding])                           // a team game's end, as written; applied on the next frame
```

The play's behaviour:
- **Watching** (`me == nil`): `start` installs `scene.onFrame` only, with no seat of mine, no `keyFilter`, no zoom or camera change. `stop` removes only that. `keysLine` and `progress` stay empty.
- **A teammate seat** is out if its remote standing is out. It is gone (nothing drawn, not counted in `remaining`) if its id is not in `playing` (R12).
- **The end:**
  - Team games: `step` finds no end itself. `end(with:)` is handled on the next frame as stage 1 handled a found end: `onEnded` once, `finishAt = ms + endShow`, and a frozen `out` from `PlazaFlagEnd.ending` over `zip(seats, results)` and `isGrey`.
  - When `results.count != seats.count`, or no ending results, the banner text is `plazaGameOverBanner(game: plazaFlagGameName)` and nobody is grey. Every end path has a banner.

- [ ] **Step 1: Write the failing tests.**
  - In `PlazaFlagReportTests`:
    - `testAReportOutOfBoundsIsDropped`:
      - dropped: game empty or 65 bytes; passed −1 or 21; out with passed 20; presses −1 or 251; side with presses 0;
      - kept: an honest `(g, 3, nil, 12, .white)`.
    - `testReportWireValuesArePinned`: `PlazaFlagSide.allCases.map(\.rawValue) == ["blue", "white"]`, and a round trip leaves `out` out of the JSON when nil.
    - `testARemoteFlagFlashesFromMyReceipt`:
      - take `presses: 1, side: .blue` at 1000 → `raised` is `.blue` at 1000 and 1299, nil at 1300;
      - the same report again at 1100 restarts nothing;
      - `presses: 2, side: .blue` at 1500 → `.blue` at 1500.
    - `testARemoteFallShowsOutForAWhile`: `out: true` taken at 2000 → `showing` is `.wrong` in 2000..<2800 and nil at 2800; `raised` is nil from 2000; `standing == (passed, true)`.
  - In `PlazaFlagPlayTests`, a team rig:
    - seats from `PlazaFlagPlay.team(players: ["a","me","c"], names: …, me: "me")`;
    - "a" and "c" added to the scene with `applyMembers` at their seat tiles;
    - `take(playing: ["a","c"], reports:)` called before frames.

    Its tests:
    - `testMyReportFollowsMyPresses`: in round 0's input, one right press gives `report(game: "g") == (g, 0, nil, 1, flags[0])` and `onReport` ran once. After all three it is `(g, 1, nil, 3, flags[2])`. A press outside the window changes nothing and calls nothing.
    - `testMyLateFallIsInMyReportWithoutAFrame`: silent through round 0, no frames → `report(game:)` at `deadline` has `out == true` and `passed == 0`.
    - `testTeammatesFlagsAndFallsComeFromTheirReports`:
      - "a" reports `presses 1, side .white` at `inputAt + 200` → `show.shown(seat: 0) == .white` at +250 and nil at +600;
      - "c" reports `out` → `memberActor("c")` is grey, `verdictTexts[2] == plazaFlagOut`, and the hint says 2 left.
    - `testATeammateWhoLeftCountsAsGone`: `take(playing: ["a"], …)` → the hint says 2 left (me and a), seat 2 draws no flag, and no star stays.
    - `testTheSharedEndFreezesFromTheWrittenResults`:
      - `end(with: [s(2,true), s(4,true), s(1,true)])`, which ends at round 2 with me as the winner, → on the next frame, `onEnded(plazaFlagWinners(["나"]))` once;
      - a and c are grey, and I am not, though my written result says I fell later, in round 4;
      - `onFinished` comes 5000 ms later;
      - before that call, the play had reached no end of its own, though "a" and "c" were both out on my screen.
    - `testAnEndWithoutResultsStillShowsABanner`: `end(with: [])` → `plazaGameOverBanner(game: plazaFlagGameName)`, and nobody is grey.
    - `testAWatcherDrawsButTakesNoKeyAndNoView`:
      - `team(players: ["a","c"], me: "me")` gives `me == nil`;
      - after `start`: `keyFilter == nil`, `cameraFocus == nil`, the zoom is unchanged, and `onFrame` is non-nil;
      - an arrow walks my walker;
      - the caller shows `flags[0]` at `showAt + up/2`;
      - `stop()` leaves `onFrame == nil` and the zoom as before.
- [ ] **Step 2: Run** `swift test --filter 'PlazaFlagReportTests|PlazaFlagPlayTests'`. Expected: it fails to compile. Paste as RED.
- [ ] **Step 3: Implement.** `report(game:)` reads `runs[me]`:
  - `standing(at: gameMilliseconds)` gives `passed` and `out`;
  - the count and the last side come from the presses with `at <= gameMilliseconds`.

  The solo factory and the stage-1 tests keep `endsItself: true`.
- [ ] **Step 4: Run** the Step 2 filter, then `PlazaFlagRoundsTests`. Expected: PASS. The round pins have not moved, because the raw-value change does not touch `text(_:)`.
- [ ] **Step 5: Inject three faults, one at a time:**
  1. Restart the flash on an equal `presses`. The flash test fails.
  2. Let a team play find its own end. The shared-end test fails at "no end of its own".
  3. Install `keyFilter` while watching. The watcher test fails.

  Restore each.
- [ ] **Step 6: Run F, then commit** `feat(team): draw flag game teammates from their reports and let a play watch or take a shared end`.

---

### Task 4: The `flags` kind: shared state, the seventh menu row and the invitation card

**Files:**
- Create: `Flag/PlazaFlagGame.swift`
- Modify: `PlazaGame.swift` (kind, `maxPlayers`, `PlazaGameState.flags` + `CodingKeys`, `accepted`, `precedes`, `dropAbandoned`, the lock), `PlazaGameView.swift`, `Team/TeamLocalization.swift`
- Test: `Tests/PokeTokenBarTests/PlazaFlagGameTests.swift` (new), `PlazaGameTests.swift`, `PlazaHUDMenusTests.swift`, `PlazaGameControllerTests.swift`, `TeamLocalizationTests.swift`

**Interfaces — Produces:**

```swift
// PlazaGameKind gains `case flags` (raw "flags", last, so the menu's 7th row); maxPlayers .flags → PlazaFlag.maxPlayers (8)
struct PlazaFlagState: Codable, Hashable, Sendable {
    var results: [PlazaFlagStanding] = []   // by seat; written once, with the end (R1); empty while playing
}
// PlazaGameState: var flags: PlazaFlagState?   (CodingKey "flags")
extension PlazaFlag {
    static func accepted(_ f: PlazaFlagState, players: Int) -> PlazaFlagState?   // players 2...maxPlayers; results.count 0 or players; each passed 0...maxRounds, out only with passed < maxRounds
    static func keys(_ f: PlazaFlagState?) -> [Double]                          // [-1] without a payload, else [results.count]
    static func tie(_ f: PlazaFlagState?) -> String                             // sorted-keys JSON, as PlazaRace.tie
    static func ending(of s: PlazaGameState) -> PlazaFlagEnd.Ending?            // from zip(players, results); nil unless results.count == players.count
    static func ended(_ s: PlazaGameState, results: [PlazaFlagStanding], at t: Double) -> PlazaGameState   // endedAt t, results, winner = the single winner else nil
}
// L
var plazaFlagGameName: String { "청기백기" }                 // plazaFlagStatus now reads it
var plazaFlagWatching: String { "\(plazaFlagGameName) 진행 중" }   // the status line (R5)
// plazaGameName(.flags) → plazaFlagGameName
// plazaGameRules(.flags) → ["마임맨이 든 깃발 순서를 기억해요", "← 청기 · → 백기 · 순서대로 똑같이 눌러요", "틀리거나 늦으면 탈락 · 마지막 한 명이 이겨요"]   (spec §3.5)
```

Changes in `PlazaGame.swift`:
- **`accepted`**, built like the race branch:
  - a payload only on kind `flags`, and `flags` refuses the others' payloads through their own branches;
  - the recruiting guard adds `s.flags == nil`;
  - non-empty `results` require `endedAt`.
- **`precedes`:** compare `PlazaFlag.keys` after the race keys (and after `legacyRace`'s once Task 12 merges). The equal-payload shortcut gains `a.flags == b.flags`, and the flags tie comes last.
- **`dropAbandoned`:** the payload list gains `|| s.flags != nil`.
- **The lock:** writes `s.flags = PlazaFlagState()`.

In `PlazaGameView.make`, a flags branch for `phase != .recruiting`: an empty view while ended, else only `status = plazaFlagWatching` (R7: `alive` stays empty).

- [ ] **Step 1: Write the failing tests.**
  - In `PlazaFlagGameTests`:
    - `testEveryFlagFieldOutOfRangeDropsTheWholeState`, through `PlazaGame.accepted` on a started flags state:
      - dropped: players 1 or 9; a results count of 1 for 3 players; passed −1 or 21; `out` with passed 20; results without `endedAt`;
      - kept: an honest 8-seat ended state.
    - `testEndedNamesTheSingleWinnerOrNone`:
      - `ended(s3, results: [s(2,true), s(3,false), s(2,true)])` → winner = players[1], and `ending(of:)` gives `(2, .winners([players[1]]))`;
      - an all-fall in round 2 → winner nil, `.draw` of the three;
      - `[s(20,false), s(20,false), s(9,true)]` → winner nil and two winners.
    - `testTheStateRoundTripsUnderItsKey`: the encoded JSON has `"flags"` and the kind `"flags"`.
  - In `PlazaGameTests`:
    - `testAFlagStateWithResultsBeatsACopyWithout`: the ended copy beats the same game ended without the payload; a running copy without the payload loses to one with it.
    - `testTwoFlagDealersEndingAtOnceAgreeEverywhere`: `merged(a, b) == merged(b, a)` for two different results.
    - `testARecruitingGameCarriesNoFlagPayload`; `testAFlagPayloadOnAnotherKindIsRefusedAndAnotherPayloadOnFlags`; `testTheFlagGameIsCappedAtEight`.
    - `testTheMenuOffersEveryGame`: `[.bomb, .draw, .berry, .chip, .auction, .race, .flags]`.
    - `testAFutureFlagKindSaysUpdate` (§10): a `"flags2"` invitation gives `joinableKind == nil`, and `answer(join: true)` leaves `joined == nil`.
    - `testTheFlagKindIsPinnedOnTheWire`: an opened `.flags` encodes `"kind": "flags"`. A comment cites spec §10: v2.5.651 and older do not know it and show the update card, which `PlazaChipTests.testAnInvitationOfAKindThisBuildDoesNotKnowCannotBeJoined` pins. After release, changing the numbers needs `flags2`.
  - In `PlazaHUDMenusTests`: rename `testTheGameMenuWithSixGamesFitsTheSmallestWindow` to `…SevenGames…`, and add the assertion that `"\(l.plazaFlagGameName) 열기"` is a whole row. Real text must fit (R15). `testTheInvitationOfEveryGameFitsTheSmallestWindow` already loops over `allCases`.
  - In `PlazaGameControllerTests`:
    - `testMOpensTheMenu…` expects seven kinds.
    - `testChoosingTheFlagGameOpensItForEveryone`, shaped as the auction's: M, ↓ six times, Space. Then:
      - kind `"flags"`;
      - the teammate's Mac got it;
      - my card's first three lines are exactly §3.5's;
      - the teammate's card has those lines and the buttons `["join", "decline"]`.
  - In `TeamLocalizationTests`: `testTheFlagGamesRulesAreTheSpecsThreeLines`.
- [ ] **Step 2: Run** `swift test --filter 'PlazaFlagGameTests|PlazaGameTests|PlazaHUDMenus|PlazaGameControllerTests|TeamLocalization'`. Expected: it fails to compile. Paste as RED.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** the Step 2 filter. Expected: PASS. Then run `grep -rn "PlazaGameKind\|gameMenu\|plazaGameMenuRow" Sources/PokeTokenBar/Platform/Windows`. Expected: no pinned menu or panel list to update, because the menu row adds no panel.
- [ ] **Step 5: Inject three faults, one at a time:**
  1. `accepted` without the results-count check. The out-of-range test fails.
  2. Drop `a.flags == b.flags` from the shortcut. The two-dealers test fails.
  3. Remove `.flags` from `PlazaGameMenu.kinds`. The menu test fails.

  Restore each.
- [ ] **Step 6: Run F, then commit** `feat(team): add the flag game's kind, shared result and menu row`.

---

### Task 5: My report rides my presence

**Files:**
- Modify: `Team/TeamWire.swift`, `Team/TeamSession.swift`
- Test: `TeamWireTests.swift`, `TeamSessionTests.swift`, `TeamHostilePeerTests.swift`

**Interfaces — Produces:**

```swift
// TeamPresence: @LossyOptional var gameFlag: PlazaFlagReport?   (after gameRun; doc line as gameRun's)
// TeamMemberState: var gameFlag: PlazaFlagReport?               (PlazaFlagReport.accepted on receipt)
// TeamSession
func updateGame(_ state: PlazaGameState?, join: String?, bell: PlazaBerryBell? = nil, choice: PlazaChipChoice? = nil,
                bid: PlazaAuctionBid? = nil, run: PlazaRaceRun? = nil, flag: PlazaFlagReport? = nil)
// makePresence sends gameFlag only when its game is the game sent
```

- [ ] **Step 1: Write the failing tests**, mirroring the `gameRun` ones:
  - TeamWire: `testAPresenceWithAFlagReportRoundTrips`; `testAPresenceWithoutAFlagReportDecodesAsBefore` (no `"gameFlag"` key in the JSON); `testALaterFlagReportShapeIsDroppedAndTheFrameKept` (`"gameFlag":{"game":3}`).
  - Session: `testMyFlagReportReachesTeammatesAtOnce`; `testAFlagReportIsNotSentWithoutItsGame`.
  - Hostile: `testAnAbsurdFlagReportIsDropped` (passed 99, presses −1, and a 65-byte game each give nil; an honest one is kept).
- [ ] **Step 2: Run** `swift test --filter 'TeamWireTests|TeamSessionTests|TeamHostilePeerTests'`. Expected: FAIL. **Step 3: Implement.** **Step 4: Run** it. Expected: PASS, with `protocolVersion` unchanged.
- [ ] **Step 5: Inject:** skip `accepted` on receipt; the hostile test fails. Restore it.
- [ ] **Step 6: Run F, then commit** `feat(team): carry each player's flag game report in their presence`.

---

### Task 6: The engine deals the flag game

**Files:**
- Modify: `Flag/PlazaFlagGame.swift` (`PlazaFlagLocal`), `PlazaGame.swift` (`// MARK: - 청기백기`; the `tick` branch beside the race's; `tick(flags:)`; `settle` and `tick` call `observeFlags`; `recruitingSeen`), `PlazaWindowController.swift` (`publishGame` passes `flag: game.flagReport`; `stepGame` passes `flags:` from in-plaza members' `gameFlag`)
- Test: `Tests/PokeTokenBarTests/PlazaFlagEngineTests.swift` (new)

**Interfaces:**
- Consumes: Tasks 1, 3, 4.
- Produces:

```swift
/// One machine's memory of a flag game; never sent. Times are this machine's wall clock.
struct PlazaFlagLocal: Equatable, Sendable {
    var game: String
    var lockSeen: Double?
    var watchable = false                          // this engine held the game while it recruited (R5)
    var playing: Set<String> = []; var dealer: String?; var hostAbsentSince: Double?
    var absentSince: [String: Double] = [:]; var left: Set<String> = []
    var heard: [String: PlazaFlagStanding] = [:]   // each seat's last reported standing for this game
    var report: PlazaFlagReport?                   // mine
}
// PlazaGameEngine
var flagLockSeen: Date? { get }                    // my first sight of the lock
var flagWatchable: Bool { get }
var flagDealer: String? { get }
var flagLeft: [String] { get }                     // in seat order
var flagReport: PlazaFlagReport? { get }           // only while I play this game
mutating func setFlagReport(_ r: PlazaFlagReport?) // kept only for this game, not ended, while I play; else cleared
// tick(…, runs:, flags: [String: PlazaFlagReport] = [:])
```

The engine:
- **`observeFlags`** stamps `lockSeen` and `watchable = (recruitingSeen == s.id)` when it first sees a started flags state with its payload. It forgets everything of another game.
- **`recruitingSeen`** is set in `settle` whenever the state recruits. It is generic: it holds an id only. `leave(now:present:)` and `returned(now:)` clear it, so a Mac that closed its plaza and came back mid-game cannot watch on a clock started at its reopening.

`tickFlags` runs only while I play (`joined == s.id`, in `s.players`, not ended):
1. `playing` = in-plaza joins ∩ players, ∪ me. If `isolated(…)`, clear the dealer and the host's absence, write nothing, and return.
2. Find the host's absence and `dealer(host:playing:hostAbsentSince:at:)`, as for the race.
3. Every player PC, dealer or not, walks `s.players` in order:
   - A seat that is playing has its absence cleared. Its report (mine from `report`, the others' from `flags`, kept only with `game == s.id` through `accepted`) updates `heard[id]`.
   - A seat that is not playing gets `absentSince` stamped once. After `PlazaBomb.absenceGrace` it is put in `left`, for good.
4. Only the dealer goes on. It builds the seats in order: `left` seats as `heard ?? (0, false)` with `left: true`; others as `heard[id]` (nil when nothing was heard).
5. On `PlazaFlagEnd.ending(seats, lastRound: maxRounds − 1)`, it writes `PlazaFlag.ended(s, results: seats.map { $0.standing ?? (0, false) }, at: t)` (R16).

There is no other end path. A cut-off Mac writes nothing.

- [ ] **Step 1: Write the test room** as `PlazaRaceEngineTests.Room` (lag, skew, gone, cut-off, closed, not-joining, forged), with `Entry.report` in place of `run`. Add `report(_ id:, passed:, out:)`, which sets that engine's report through `setFlagReport` and publishes it. Ids a (host), b, c.
- [ ] **Step 2: Write the failing tests:**
  - `testTheLastOneStandingWinsAndEveryEngineAgrees`: a passed 3, b fell at 2, c fell at 1 → one write; on every engine `endedAt` set, `winner == "a"`, `ending(of:)` `(2, .winners(["a"]))`, and the same results.
  - `testTheDealerWaitsForEveryReportThroughTheRound` (Review Focus 2): c's report lags 4 s (`lag["a"]`); a passed 3, b fell at 1; c's real report is "fell at 1".
    - No end while c is unheard: the dealer's `heard` has no c, and c is not read as in or as out.
    - Then one write with winner a.
  - `testAReportFromAnotherGameIsIgnored`: a forged report with another game id ends nothing.
  - `testFallingTogetherIsADraw`; `testPassingTheLastRoundCrownsEveryoneLeft` (`winner == nil`, two winners in `ending(of:)`).
  - `testALeaverIsNeverInTheResultAndTheOneWhoStaysWins` (Review Focus 1), two players a and b:
    - b goes `gone` while both are in round 2. No end at 2.9 s; at 3 s one write with winner a and `results[b].left == true`.
    - The same with a three-player game where c leaves: the game goes on.
  - `testAFallThenTheOtherLeavingIsAForfeit` (R2): b fell at 2, then a goes gone → b wins.
  - `testTheHostLeavingHandsTheEndToTheNextDealer` (Review Focus 3): host a is gone mid-round 3. After `absenceGrace`, b is `flagDealer` and a is in `flagLeft`. b passing round 3 while c fell at 3 gives winner b, written by b.
  - `testTheSameGameEndsTheSameWithLagAndClocksFortyFiveSecondsApart`: skew `["a": 45, "b": -45]` and lag 0.7 s → the same results and winner as with neither.
  - `testACutOffDealerWritesNothingAndStepsOut`: a is cut off → it never writes an end, and after `isolationLimit` `lostConnection == s.id`.
  - `testOnlyAMacThatSawTheInvitationCanWatch`: d is closed during recruiting and opens after the lock → `flagWatchable == false` on d and true on a non-joining c who saw it recruit. c then `leave`s and `returned`s mid-game → false on c.
  - `testMyReportIsKeptOnlyForThisGameWhilePlaying`: dropped for another game id, for a non-player, and after the end.
  - `testWhenAllPlayersLeaveAWatcherDropsTheGame` (`dropAbandoned`).
  - `testTheLongestGameEndsInsideTheGameLife`: `recruitSeconds + hostGrace + countdownSeconds + Double(PlazaFlagRounds.make(seed: 1).last!.deadline) / 1000 + 2 * PlazaBomb.absenceGrace + 2 * 45 < PlazaGame.maxLife`.
- [ ] **Step 3: Run** `swift test --filter PlazaFlagEngineTests`. Expected: FAIL. Paste as RED.
- [ ] **Step 4: Implement.** Then run `'PlazaFlagEngineTests|PlazaGame|PlazaRace|PlazaAuction|PlazaChip|PlazaBerry|PlazaDraw'`. Expected: PASS.
- [ ] **Step 5: Inject four faults, one at a time:**
  1. Read an unheard seat as `(0, false)`. The waiting test fails.
  2. Put a seat in `left` at the first absent tick. The leaver test fails at 2.9 s.
  3. Let a non-dealer write. `testTheHostLeaving…` sees the wrong writer.
  4. Skip `isolated`. The cut-off test fails.

  Restore each.
- [ ] **Step 6: Run F, then commit** `feat(team): deal the flag game's end from each player's report`.

---

### Task 7: The controller runs a team flag game for its players

**Files:**
- Modify: `PlazaWindowController.swift`, `docs/reference/defect-log.md`
- Test: `PlazaFlagControllerTests.swift` (the pull-under test); `Tests/PokeTokenBarTests/PlazaFlagTeamControllerTests.swift` (new). Its world is like `PlazaRaceTeamControllerTests`: me as a real controller, b (host) and d as bare sessions that drive their own engines. `Node.tell()` sends `flag: engine.flagReport`, and `Node.report(passed:out:presses:side:)` sets one. Frames run through `c.scene?.update(up)` in `step`.

**Interfaces:**
- Consumes: Tasks 3, 5, 6.
- Produces:

```swift
// PlazaWindowController
private var teamFlagGame: String?                                       // the game the shown play belongs to; nil for the solo try
private func presentFlagPlay(_ play: PlazaFlagPlay, zero: TimeInterval?) // the one place a play takes the plaza (solo, team player, watcher)
fileprivate func syncFlags(now: Date)                                   // from stepGame, after syncRace
var isFlagSeated: Bool { get }                                          // flagPlay?.isPlayer == true (R13)
```

`syncFlags` works as follows:
- **No game:** with no started flags state with its payload, or one that is not mine to show, a team play is ended (`endFlagGame()`).
- **Building a player's play:** a player (`game.isPlayer`) of a running state for which no team play exists gets one.
  - It is built with `PlazaFlagPlay.team(seed: s.seed, players: s.players, names: …, me: memberID())`.
  - Names come from `nickname()` for me and `members[id]?.nickname ?? plazaGroupPhotoSomeone` for the others.
  - It starts at `zero = uptime() − now.timeIntervalSince(game.flagLockSeen!)`.
  - A solo race on the stage is ended first (`endRace()` when `raceScene != nil && teamRace == nil`).
- **Every step:** `play.take(playing:reports:)` gets the in-plaza members with `gameJoin == s.id` and their `gameFlag` for `s.id`. This also runs from `observeMembers` through `advanceGame`.
- **My report:** `play.onReport` sets `game.setFlagReport(play.report(game: s.id))` and calls `publishGame()` with no tick. `stepGame` does the same before `tick`, so a late fall goes out with no frame.
- **Ended:** `play.end(with: s.flags?.results ?? [])` once.

`presentFlagPlay` for a player does stage 1's start chores:
- cancel the group photo and the countdown;
- leave photo mode, the table and any overlay;
- end a focus silently.

It sets `flagPlay` before `start` and `hud.suppressed = [.shortcuts]`, hooks `onHintChange`/`onEnded` (banner for `PlazaFlag.endShow` ms)/`onFinished` (`endFlagGame`), calls `refreshHint`, and loads pictures. `startFlagSolo` calls it too.

The guards by role (R13):
- `canBePushed`, `walkToMember` and `startFocus` use `!isFlagSeated`.
- `onLocalPositionChange` withholds only for the solo try (`flagPlay != nil && teamFlagGame == nil`), so my seat goes out as my plaza tile.
- **Stage-1 gap, found while planning:** `showPull` (a teammate's pull-under from the water) guards on `!isRacing` instead of `canBePushed`. So a seated flag player beside water can be pulled in, which breaks spec §5.1. It is reachable: seat 6 (29,16) is in every game of 7 or 8 players. The hot spring starts at (32,16), three land tiles away and within `PlazaPullUnder.reach` (3), and the hot spring never freezes. The other seats' first water tile is four or more away. The fix is to guard on `canBePushed` (which already covers the race).
  - The class sweep found nothing else. Every other path that moves me for a teammate (`showTackle`, `showSnowball`, `showDrag`, `showDecoyTackle`) already uses `canBePushed`. My own J, drag and pull keys are swallowed by the seated filter.

In `gameChanged`, a flags branch for the end comes before the generic winner branch:
- the party emote over every `PlazaFlag.ending(of: s)?.winners`;
- `showBanner(flagResultBanner(s), for: …endShow)` only when `teamFlagGame != s.id`. A play shows its own banner.

`flagResultBanner` gives the same text as the play's (R8).

- [ ] **Step 1: Write the failing tests:**
  - `testALockedFlagGameSeatsMeAndSendsMySeat`: d does not join. After the lock:
    - my walker tile is `PlazaFlagLayout.seats(2)[seat]` with `seat = s.players.firstIndex(of: me)`;
    - `me.session.makePresence().tile` is the same;
    - `scene.keyFilter != nil`, `hud.suppressed == [.shortcuts]`, `flagPlay?.isPlayer == true`.
  - `testTheRoundsRunFromMyOwnSightOfTheLock`: with b's clock 45 s ahead, `flagPlay?.gameMilliseconds` is −3000 ± 100 at the step that first sees the lock.
  - `testMyPressesGoOutInMyPresence`: in round 0's input, one counted press gives `makePresence().gameFlag` `presses == 1` with `side`. All three give `passed == 1`. No engine tick ran in between.
  - `testTeammatesFlagsComeFromTheirPresence`: b reports `presses: 1, side: .blue` → `flagPlay?.show.shown(seat: bSeat) == .blue` on the next frame; nil 0.3 s later.
  - `testTheSharedEndShowsOneBannerAndGivesThePlazaBack`: b is perfect and I am silent. b's engine ends the game with winner b. Then:
    - `gameModel` shows `plazaFlagWinners(["가"])` for 5 s, once;
    - a party emote over b;
    - after 5 s of frames: `flagPlay == nil`, `keyFilter`, `onFrame` and `cameraFocus` nil, the zoom is what it was before, `hud.suppressed` is empty;
    - my tile is still my seat (spec §5.1).
  - `testAHiddenWindowStillReportsMyFallAndShowsTheEndOnce` (Review Focus 4):
    - `setRendering(visible: false)`, and steps run with no frames past round 0's deadline → `makePresence().gameFlag?.out == true`;
    - the game ends while hidden → no banner yet;
    - showing again and one frame → the banner once, `onFinished` 5 s of frames later;
    - b, the winner, is never grey.
  - `testClosingThePlazaLeavesTheGameAndTheOtherWins` (Review Focus 1):
    - two players (d does not join); `handleClose()` mid-round 1 → my presence has no `gameJoin`;
    - b's engine writes the end 3 s later with winner b and me `left`;
    - reopening gives no play (`flagPlay == nil`; not watchable, because the recruiting was before the reopen).
  - `testLosingTheConnectionEndsMyPlayWithTheBanner`: cut both links → after `isolationLimit`, `plazaGameLostConnectionBanner`; `flagPlay == nil` and the hooks are gone.
  - `testAGameThatVanishesInTheCountdownLeavesNoHook` (carry-over 7): the state is dropped during the 3-2-1 → `flagPlay == nil`, the hooks are nil, and the root and camera children are as before the lock.
  - `testNoFlagGameMeansNoHookAndNoLoad` (§9): with no game for 30 s of steps, `flagPlay == nil` and `scene.onFrame == nil`.
  - `testAnOpenChatFieldKeepsItsFocusWhenTheGameStartsAndEnds` (`RecordingShell`, as the race's).
  - `testAPullUnderOnTheSeatBesideTheHotSpringIsIgnored`, in `PlazaFlagControllerTests` (the solo world):
    - Precondition: `PlazaFlagLayout.seats(8)[6] == (29,16)`, and `PlazaPullUnder.drag(victim: (29,16), puller: (32,16), isWater: map.isWater, isWalkable: map.isWalkable)` is `(.right, 3)`.
    - During the solo try, `scene.sit` me on (29,16) (the reachable seat tile), put teammate b in the scene at (32,16), and call `showPull(from: b, on: me)` → my tile is unchanged.
    - Control: the same call with no game moves me into the spring.
- [ ] **Step 2: Run** `swift test --filter 'PlazaFlagTeamControllerTests|PlazaFlagControllerTests'`. Expected: FAIL. Paste as RED.
- [ ] **Step 3: Implement.** **Step 4: Run** it. Expected: PASS, with every stage-1 controller test unedited.
- [ ] **Step 5: Inject four faults, one at a time:**
  1. Take `zero` from `uptime()` at build. The own-sight test fails.
  2. Keep the solo position guard for team games. The seat-sends test fails.
  3. Publish my report only from frames. The hidden-window test fails.
  4. Restore `showPull`'s `!isRacing` guard. The pull-under test fails.

  Restore each. Then add a `docs/reference/defect-log.md` entry for the `showPull` gap:
  - *Why it slipped:* stage 1 guarded through `canBePushed`, but `showPull` names the race directly. The stage-1 tests covered the tackle and the roster click only, and in the solo try I never sit on seat 6.
  - *The class:* a "participant cannot be moved" guard keyed on one mode flag instead of the shared predicate.
  - *The sweep:* above.
  - *The capture:* the test above.
- [ ] **Step 6: Run F, then commit** `feat(team): run the flag game for its players through the lobby`.

---

### Task 8: Watchers see the game, and a photo greys the fallen

**Files:**
- Modify: `PlazaWindowController.swift` (the watcher branch of `syncFlags`; `refreshHint` hides the status while `flagPlay != nil`), `PlazaActor.swift` (`photoActor`)
- Test: `PlazaFlagTeamControllerTests.swift`, `PlazaActorTests.swift`

**Interfaces — Produces:**
- A non-player for whom `game.flagWatchable` is true and `flagPlay == nil` gets `PlazaFlagPlay.team(…, me: memberID())`. It has no seat of mine, starts at the same `zero`, and goes through `presentFlagPlay`'s watcher path: no chores, no HUD suppression, the caller's picture only.
- `PlazaActor.photoActor(...)` uses `PlazaFlagArt.greyed(image)` while `greyed`, cached like `greyTexture`.

- [ ] **Step 1: Write the failing tests:**
  - `testAWatcherWhoSawTheInvitationSeesTheShowAndKeepsTheirKeys` (Review Focus 5): I do not join; b and d play. After the lock:
    - `flagPlay?.isPlayer == false`;
    - `keyFilter == nil`, `cameraFocus == nil`, the zoom is unchanged;
    - the hint is `plazaFlagStatus(round: 1, remaining: 2)` and the status pill is nil;
    - an arrow walks me;
    - d reporting `out` greys d's actor.
  - `testAWatcherCanBePushedAndTakePhotos` (Review Focus 5): a teammate's tackle moves my tile, P enters photo mode, and the game runs on.
  - `testAWatcherWhoOpenedThePlazaMidGameSeesOnlyTheStatusLine` (R5): my plaza opens after the lock → `flagPlay == nil` and `gameStatus == plazaFlagWatching`. At the end, `flagResultBanner(s)` shows once from `gameChanged`.
  - `testWatchersAndPlayersGetTheSameBanner`: the banner text equals the players' for the same results.
  - `testTheWatchersViewIsGoneAfterTheEnd`: 5 s after the end, `flagPlay == nil`, `onFrame == nil`, and the root children are as before.
  - In `PlazaActorTests`: `testAGreyedActorPhotographsGrey`: the photo image's pixels equal `PlazaFlagArt.greyed(frame)`'s while `greyed`, and the frame's again after it is cleared.
- [ ] **Step 2: Run** `swift test --filter 'PlazaFlagTeamControllerTests|PlazaActorTests|PlazaPhoto'`. Expected: FAIL. **Step 3: Implement.** **Step 4: Run** it. Expected: PASS.
- [ ] **Step 5: Inject:** build a watcher play without the `flagWatchable` check; the mid-game test fails. Restore it.
- [ ] **Step 6: Run F, then commit** `feat(team): show the flag game to teammates who watch`.

---

### Task 9: The solo try and lobby games keep out of each other's way

**Files:**
- Modify: `PlazaWindowController.swift` (`startFlagSolo`, `gameAction`, `syncFlags`)
- Test: `PlazaFlagControllerTests.swift`, `PlazaFlagTeamControllerTests.swift`

The rules (R9):
- `startFlagSolo` steps out of a recruiting lobby: `answer(join: false)`, or `leave` if I host it. Then it publishes.
- It refuses while `game.isPlayer` for a started game.
- `gameAction` ignores `"join"` and `"start"` while a solo play runs.
- `syncFlags` builds no watcher play while a solo play runs.

Lobby games against each other need nothing new: one `PlazaGameState` holds one game.

- [ ] **Step 1: Write the failing tests:**
  - `testTheSoloTryLeavesAJoinedLobby`: after joining b's recruiting berry game, `startFlagSolo()` → `gameJoined == nil`, and my presence's `gameJoin` is nil.
  - `testTheSoloTryDoesNotStartDuringATeamGame`: I am a player of a started flags game → `startFlagSolo()` changes nothing. The play is still the team one.
  - `testTheCardsJoinDoesNothingDuringTheSoloTry`: `gameAction("join")` on b's invitation leaves me unjoined.
  - `testNoWatcherShowDuringTheSoloTry`: during the solo try, b and d lock a flags game → `flagPlay` is the same solo instance.
  - `testATeamFlagGameEndsASoloRace`: a solo race is running and I join b's flags game → at the lock `raceScene == nil` and `flagPlay?.isPlayer == true`.
  - `testLobbyGamesCannotOpenOverAFlagGame` pins existing behaviour: during a flags game, `opensIn(now:) == nil` and M shows `plazaGameMenuBusy`. A fault is injected instead of RED.
- [ ] **Step 2: Run** `swift test --filter 'PlazaFlagControllerTests|PlazaFlagTeamControllerTests'`. Expected: FAIL (the last test passes). **Step 3: Implement.** **Step 4: Run** it. Expected: PASS.
- [ ] **Step 5: Inject two faults, one at a time:**
  1. Drop the lobby step-out. The first test fails.
  2. Let `opensIn` return 0 while a flags game runs. The last test fails.

  Restore both.
- [ ] **Step 6: Run F, then commit** `fix(team): keep the solo flag try and lobby games apart`.

---

### Task 10: The Windows selftest plays the flag game

**Files:**
- Modify: `PlazaWindowController.swift` (`startFlagSolo(seed:pictures:)`)
- Test: `PlazaFlagControllerTests.swift`
- Modify (Windows only): `Platform/Windows/WindowsSelftestPlazaInput.swift` (after `plazaRaceChecks`), `WindowsSelftestPlaza.swift` (the call after `plazaRaceChecks`)
- Modify: `assets/windows/SHOT-LIST.txt`, adding `plaza-flag-game.png | windows-app | plaza-flag-game.png`

**Interfaces — Produces:**

```swift
// PlazaWindowController
/// nil: load Mr. Mime and the bots' species. Given: the caller and every bot wear it and nothing is loaded (the Windows selftest's FIXTURE blocks, R10).
func startFlagSolo(seed: UInt64 = .random(in: .min ... .max), pictures: PlazaCharacterFrames? = nil)
// WindowsSelftest (Windows only)
@MainActor static func plazaFlagChecks(_ r: Recorder, _ c: PlazaWindowController, _ shell: WinPlazaWindow, _ hwnd: HWND) async
```

The sequence, shared by the Mac test and the Windows check. `play` is `c.flagPlay!`, and `me` is `PlazaFlagPlay.soloSeat`.
1. **Start.** Note `zoomBefore = c.scene!.zoom`. Call `startFlagSolo(seed: 7, pictures: block)`. Pump until `play.gameMilliseconds >= rounds[0].showAt + rounds[0].up / 2`. The caller holds up `rounds[0].flags[0]`. This is the capture.
2. **Arrows** (real keys on CI). Pump to `rounds[0].inputAt + 100`. Tap ← for blue and → for white, for each of round 0's three flags, 0.15 s apart. Then:
   - `play.runs[me]?.presses[0].map(\.side) == rounds[0].flags`;
   - my walker tile is unchanged (the arrows did not walk).
3. **End.** Call `c.endFlagGame()` and pump 0.3 s. Then:
   - `c.flagPlay == nil`;
   - `scene.keyFilter`, `onFrame` and `cameraFocus` are nil;
   - `scene.zoom == zoomBefore`;
   - the plaza presents frames again.

   On CI only: a ← tap turns my walker to face `.left`, which shows the keys are back with the plaza.

- [ ] **Step 1: Write the failing Mac test** `testTheSelftestSequenceRunsTheSoloTryWithGivenPictures`:
  - the three steps above, with keys through `scene.handleKeyDown` and frames on the injected `up`;
  - every bot's `fullSpriteHeight > 0` from `pictures`, and the loader was never asked (a counting fetcher);
  - nothing was sent.
- [ ] **Step 2: Run** `swift test --filter PlazaFlagControllerTests`. Expected: it fails to compile (no `pictures:`). Paste as RED.
- [ ] **Step 3: Implement** the parameter (`play.show.setCallerFrames` plus each bot's `setFrames`, instead of `loadPictures`). **Step 4: Run** it. Expected: PASS.
- [ ] **Step 5: Inject:** call `loadPictures` as well; the "never asked" assertion fails. Restore it.
- [ ] **Step 6: Write `plazaFlagChecks`,** shaped as `plazaRaceChecks`. It uses that file's `tap`, `pumpFor`, `forceForeground`, `onCI`, `writeFrame` and `blockFrames` (FIXTURE colour blocks), with `defer { c.endFlagGame() }`.
  - **`plaza.flagShot`** (CI and PC): runs step 1, then draws and writes `plaza-flag-game.png` with `shell.drawForTesting()`/`frameRGBAForTesting()`. It passes when:
    - `c.flagPlay != nil`;
    - `scene.keyFilter != nil`;
    - the zoom equals `PlazaFlagLayout.view(players: 8, viewport: scene.size).zoom`;
    - `shell.stats.presents` grew;
    - the frame was written.

    The detail line reports the game ms, the shown flag and the counts.
  - **`plaza.flagKeys`** (CI only): runs step 2 with `tap(code, hold: 0.05)`. Off CI it adds a pass with "skipped: real keys are injected on CI only". The detail line lists the sides pressed and recorded, and the tiles.
  - **`plaza.flagEnd`** (CI and PC): runs step 3. The ← tap runs on CI only.
  - **The call** in `WindowsSelftestPlaza.swift`: `// plaza.flagShot / flagKeys / flagEnd: the solo flag game with FIXTURE pictures (the campfire capture; ← and → with real input on CI; zoom and keys back after the end).`
- [ ] **Step 7: Check the Windows-only code without a Windows compiler.**
  - Read the diff.
  - `grep` each shared name it calls against its declaration: `startFlagSolo(seed:pictures:)`, `flagPlay`, `endFlagGame`, `PlazaFlagPlay.soloSeat`, `rounds`, `runs`, `presses`, `gameMilliseconds`, `PlazaFlagRound.showAt/up/inputAt/flags`, `show.shown(seat:)`, `PlazaFlagLayout.view(players:viewport:)`, `scene.keyFilter/onFrame/cameraFocus/zoom/walker`.
  - `grep` the shell calls against `WinPlazaWindow`: `drawForTesting`, `frameRGBAForTesting`, `surfaceForTesting?.windowStats`, `stats.presents`, `input`.
- [ ] **Step 8: Run F, then commit** `test(team): play the flag game in the Windows selftest`.
- [ ] **Step 9 (controller):** push the branch, then dispatch both workflows:
  - `gh workflow run windows-app.yml --repo likelion-campus/PokeTokenBar --ref feat/plaza-flag-game -f level=light -f fast=true`;
  - `windows.yml` (the round pins and the shared tests on Windows).

  Read `plaza.flagShot`, `plaza.flagKeys` and `plaza.flagEnd`, and look at `plaza-flag-game.png`. A failure is fixed forward in this task. Hand the green `windows-app` run id to Task 11.

---

### Task 11: The documents and the captures

**Files:**
- Create: `assets/screenshot-plaza-flag-game.png`, `assets/windows/plaza-flag-game.png`
- Modify: `Tests/PokeTokenBarTests/PlazaFlagRenderTests+Mac.swift` (`testWriteFlagScreenshot`), `TEAM.md`, `assets/windows/SHOTS.txt`, `docs/reference/windows-differences.md`, the spec, `scripts/plaza-dev.sh`

- [ ] **Step 1: The Mac capture harness.**
  - `testWriteFlagScreenshot` skips without `PTB_PLAZA_SHOT_OUT`, as `PlazaRaceRenderTests.testWriteRaceScreenshot` does.
  - With it set, it draws one 960×640 frame at backing 1 of a six-seat play. Me is "하늘"; the bot seats carry the sample names 지아, 민수, 도윤, 서연 and 준호 and known presses.
  - The moment is round 3's input. It shows my dots partly filled, one pressed flag up, one fallen seat (grey, stars, "탈락"), the time bar, and the caller with both flags lowered.
  - Pictures come from `PlazaRenderScenes.realFrames` when `PTB_PLAZA_RENDER_SPRITES` is set, else the `frames(_:)` blocks. It prints which.
  - Run it: `PTB_PLAZA_SHOT_OUT=<repo>/assets [PTB_PLAZA_RENDER_SPRITES=…] swift test --filter PlazaFlagRenderTests/testWriteFlagScreenshot`, then look at the PNG with the Read tool. It is a harness, so this look replaces RED.
- [ ] **Step 2: The Windows capture.** Run `scripts/import-windows-shots.sh <run id from Task 10 Step 9>`. Keep only `plaza-flag-game.png` and its `SHOTS.txt` line, and `git restore` every other changed file under `assets/windows/`. Look at it.
- [ ] **Step 3: `TEAM.md`.** Take every number from `PlazaFlag` now.
  - **The M row:**
    - The menu lists seven games ("…, "장애물 달리기", "청기백기" 일곱 가지").
    - After the race's images, add a "청기백기:" paragraph in user words, from spec §3–§6:
      - 2–8 players; the move to the campfire half ring; the 3-2-1;
      - Mr. Mime shows 2 + k flags in round k, one at a time, faster each round (0.6 s down to 0.3 s);
      - ← 청기 · → 백기 in order within flags × 1 s + 1 s; a wrong key or running out of time is out;
      - grey and stars; the dots over my head; "좋아!" and "탈락";
      - the last one wins, a shared fall is a draw, and passing 20 rounds crowns everyone left;
      - closing the plaza is leaving for good, and the one who stays wins (R2);
      - watchers see the game if they had the plaza open for the invitation (R5); others see "청기백기 진행 중";
      - Enter chats; other keys do nothing for players; covering the window does not stop the clock;
      - Reduce Motion; Mac and Windows play together; spec §12's limits.
    - Two images, each labelled as the other games' are:
      - `![청기백기, 모닥불 앞 반원에서 3판을 하는 여섯 명. 샘플 데이터, 오프스크린 렌더링](assets/screenshot-plaza-flag-game.png)` ("색 블록" if the blocks were used);
      - `![청기백기 화면. 샘플 팀원(색 블록), Windows CI 러너에서 찍은 화면](assets/windows/plaza-flag-game.png)`.
  - **"팀원에게 보이는 것":** add a "청기백기 판:" line after the race's. The shared state is the players, the seat order and the seed (every PC makes the same sequence), plus each seat's result written once at the end (rounds passed, fell, left). My report rides my presence: the game, rounds passed, fell, the count of counted presses and the last flag. My plaza tile is my seat.
  - **"알려진 한계":** "미니게임은 알지만 청기백기는 모르는 버전(v2.5.638부터 v<the newest published tag when this runs>까지)의 팀원에게는 초대 카드가 "○○님의 새 미니게임"과 "앱을 업데이트하면 참가할 수 있어요"(닫기 단추 "N 닫기")로 뜹니다. 참가할 수 없고, 캐릭터가 모닥불 앞으로 옮겨 가는 것만 보입니다. 다른 여섯 게임은 그대로 됩니다." Read the tag with `git tag --sort=-v:refname | head -1`.
- [ ] **Step 4: Compare** the Windows capture with the Mac render. Any difference gets a row in `docs/reference/windows-differences.md` with its reason, and "the plaza flag game" goes under "Last reviewed against".
- [ ] **Step 5: The spec.**
  - Add one dated line under `- 상태:` saying that stage 2 merged and the game is in the M menu.
  - Write R2 into §3.4, R1 and R4 into §4, and R5 into §5.3, each marked **[설계자 판단·미확인]**.
  - Mark §14's stage-2 list as resolved, pointing to this plan.
- [ ] **Step 6: `scripts/plaza-dev.sh`:** add one note line that the M menu offers 청기백기 in both instances (`flags` still adds `--flags-solo`). Run `bash -n scripts/plaza-dev.sh`. Expected: exit 0.
- [ ] **Step 7: Run F, then commit** `docs(team): describe the flag game and add its Mac and Windows captures`.
- [ ] **Step 8: Run** `python3 scripts/team_docs_check.py` on the committed head. Expected: exit 0 (warnings allowed); both groups have a capture added since the last tag. If it stops, add what it names and commit again.

---

### Task 12: Merge `origin/main` and the last run

- [ ] **Step 1:** `git fetch origin && git merge origin/main`. Expect conflicts with the race rework (`race2`, `legacyRace`). Resolve by keeping both sides:
  - **`PlazaGame.swift`:**
    - the enum line keeps `race = "race2"` and adds `flags`;
    - `CodingKeys` keeps `race = "race2", legacyRace = "race"` and adds `flags`;
    - the recruiting guard, `precedes` (flags keys after `legacyRace`'s; the shortcut gets both; the flags tie last) and `dropAbandoned` get both.
  - **`TeamLocalization.swift`:** main's race strings plus the flags cases.
  - **`TEAM.md`:** main's race text, with seven games, and the "알려진 한계" tag re-read.
  - **Tests:** `PlazaGameTests` (the menu list is main's plus `.flags`), `PlazaHUDMenusTests`, `PlazaGameControllerTests` (↓ count = `PlazaGameKind.allCases.firstIndex(of: .flags)!`).
  - **Wire:** `TeamWire`/`TeamSession` (`gameFlag` after any field main added), and `WindowsSelftestPlaza.swift` (both calls).
- [ ] **Step 2:** Run **F**, then `swift test --filter 'PlazaFlag'` once more. Expected: PASS, read on the final "Executed" line. Re-run `PlazaHUDMenusTests` in case main changed the menu, and `python3 scripts/team_docs_check.py`. Expected: exit 0.
- [ ] **Step 3: Commit** the merge (`Merge origin/main into feat/plaza-flag-game`). Hand over to the controller: the PR, the gist images (the 7-row menu before and after at 600×372 as offscreen renders, and both captures), and the full `windows-app` run on the final head. Its `plaza.flag*` results and `plaza-closed-120s`/`plaza-covered-120s` must be within `main`'s range. After that come the merge and the team release.
