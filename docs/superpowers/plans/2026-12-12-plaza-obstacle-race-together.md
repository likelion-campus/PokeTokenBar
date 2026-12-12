# Obstacle Race, Part 2: Running Together — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Stage 3 of the spec (§8): a hidden multiplayer obstacle race. It covers the lobby, the dealer, three rounds and their scores, the other runners and bumping into them, C/V/Space, the rank speed bonus, the round and final results, what watchers see, leaving, and the dealer hand-off.

**Architecture:** The race is a sixth `PlazaGameKind` on the shared lobby, built like the number auction. The dealer is the only writer of `PlazaGameState.race` (round marks, leavers, step). Each PC carries its own run in a new presence field (`gameRun`). Interference goes out in a new top-level message (`TeamMessage.race`), and the victim's PC judges it. Pure value types hold all the rules: state and scores, engine, runner, field, moves. `PlazaRaceScene` (stage 2) gains a team mode that draws rivals and a HUD and turns keys into signals. The controller builds one scene per round, timed from the engine's own clock, and gives the stage back after the final result.

**Tech Stack:** Swift 6 (SwiftPM), XCTest. Shared sources under `Sources/PokeTokenBar/Team` serve the Mac and Windows.

**Spec:** `docs/superpowers/specs/2026-12-11-plaza-obstacle-race-design.md` (Korean, approved, binding). §3.1–3.3, 3.5, 3.7–3.9, 4, 5, 6, 9, 10 and 12 bind this plan. The stage 1–2 plan `docs/superpowers/plans/2026-12-11-plaza-obstacle-race-solo.md` and its ledger rulings 1–16 still hold.

**Not in this plan:** stage 4 (boxes, items, Z) and stage 5 (TEAM.md, captures, Windows selftest, the menu entry, release). Stage 4 extends without changing anything stage 3 sends:
- New `PlazaRaceSignal.Action` cases (`roll`, `bomb`, `blackout`, `swap`, `swapReply`) and one optional field `targets: [String]?`. A stage-3 build cannot decode those frames and skips them, because `"race"` is in the lossy-skip list from Task 6. No ordinary build can join before stage 5, so no mixed race can happen anyway.
- New optional fields on `PlazaRaceRun` (`item`, `shielded`). Synthesized `Codable` leaves an absent optional nil.
- The double for the last round is already in stage 3 (Ruling R1).

## Rulings (where the spec is silent; each is listed for the owner)

- **R1** Scoring doubles round 3 now (`PlazaRace.lastRoundFactor = 2`). The rules line and "다음은 점수 두 배" belong to stage 3's result screens.
- **R2** Signals travel in a new message kind `TeamMessage.race(PlazaRaceSignal)` with its own per-link token bucket, not in new `TeamEmoteKind` cases. An unknown message kind is skipped by older versions (`TeamWire.decode`). New emote kinds would touch about ten exhaustive emote lists, their art and their tests. The cost is one case in the Windows-only `WindowsTeamProbe.swift`.
- **R3** Rank (speed and "지금 N등") = 1 + the runners strictly closer to the finish on my screen: a smaller row, or finished while I am not. Runners on the same row share a rank. Speed = `1 + 0.15 · ahead / (n − 1)` (n = runners in the round, me included), so two runners tied for last of three get 7.5 %.
- **R4** Finished runners block nobody and cannot be targeted.
- **R5** Targets never include protected or finished rivals (from their presence flags); C, V and Space pass to the next candidate. The victim's own check stays authoritative.
- **R6** C in water or a pit only pulls under. With nobody to pull nothing happens, and there is no tackle from the water.
- **R7** A pull-under lands only if my course shows a soft tile on the line toward the puller within `tiles + passSlack`. I go to the first such tile. Otherwise it is ignored. The stun is 1 s (spec: C's victim).
- **R8** A throw lands at the moment it arrives on the victim's own clock: its distance in tiles (capped at `PlazaSnowball.maxFrames`) × `PlazaSnowball.frameDuration` after receipt. It lands only if I am then on its line (up to one tile sideways), within `PlazaSnowball.reach` tiles, with no blocking tile or closed door between.
- **R9** The overtaker's step is a one-tile push at `knockStep` that passes through whoever stands on the tile ahead. An overtaken runner is protected for 2 s like any other victim ("끌려간"), stops 0.5 s and cannot overtake for 1.5 s.
- **R10** The overtaken runner goes behind the overtaker's old tile only if that tile is free on its screen and in `PlazaRaceCourse.finishable()`. Otherwise it goes onto the old tile. This placement check answers the 9-in-2,000 unreachable ice tiles, and course generation and its pinned hashes stay as they are.
- **R11** At a round's end, a seat that is playing but sent no run for that round scores as never having moved (row `maxRows − 1`). A seat not playing gets no mark and no points for that round.
- **R12** An early end (fewer than two for `absenceGrace`) drops the round in play. Standings use the finished rounds. The double applies to round 3 only.
- **R13** The 90 s and 20 s timers run on the dealer's own clock, from its own sight of the round's start and of the first finish. A new dealer uses its own sights. My runner runs until my PC sees the dealer's write. Each PC shows "N초 남음" from its own first sight of a finish.
- **R14** The next round's scene, and the 0.13 s ground picture, is built the moment the round's result appears. Its 5 s result board is drawn over the next course under a dark cover. The final board is drawn over the last course.
- **R15** On the course, only runners' lines become bubbles over runners. A watcher's line goes to the chat log, which is read after the race.
- **R16** Stage 3 leaves "Z 아이템" out of the rules line and the key hint, because nothing answers Z yet. Stage 4 restores §3.9's exact line.
- **R17** The `--race-unlock` launch argument opens the hidden kind: the M menu offers it and the build may join. `plaza-dev.sh` passes it to both instances. Ordinary builds see the "update to join" card.
- **R18** While my race window is hidden, moves aimed at me are ignored, and a throw still in flight when it hides is dropped. When the window shows again, judging starts from that moment (M3). While hidden, my run carries `away: true`: other runners neither bump into me nor target me, and they may pass through my tile (spec §3.8 allows two runners on one tile). Showing the window again clears it. (Controller's ruling: otherwise a covered window would stand as an immovable block in a one-tile gap until the round's timer ran out.) The cost: someone who hides for a moment can be walked through.

## Global Constraints

- Work only in the worktree `.worktrees/race-design` on `feat/plaza-race-together` (stacked on `feat/plaza-race-course`, PR #431; rebase onto `main` once that merges); never the main checkout; never bare `git stash`. Every `gh` call passes `--repo likelion-campus/PokeTokenBar`.
- Commits in English Conventional Commits, each ending with `Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>` (implementers).
- Swift 6, SwiftPM, XCTest. Shared sources under `Sources/PokeTokenBar/Team` import only `Foundation`/`Observation`, no body-level `#if os`, and draw only through `PlazaStage`/`PlazaNode`/`PlazaSprite` (`SharedSourcesScanTests`). Mac-only test files are listed in `Tests/PokeTokenBarTests/mac-only.txt`.
- Hangul literals only in `Sources/PokeTokenBar/Team/TeamLocalization.swift` (`TeamLocalizationTests`).
- `@MainActor` test methods are `async`. A test that builds `PlazaScene(` calls `pinPlazaClock(scene)`. Shared tests compare rectangles only with `PlazaTestGeometry`. Every `func test…` sits inside its `XCTestCase` class.
- No `default:` in a `switch` over tiles, floors, `PlazaGameKind`, `TeamMessage`, `PlazaRaceSignal.Action` or `PlazaRacePhase`.
- A new member that `PokeTokenBarApp.swift` reads or calls gets a row in `Tests/PopoverParity/members.txt`.
- Peer input is untrusted. Every received field is range-checked (game id 1…`TeamWire.maxFieldBytes` bytes, round 1…3, lane x 0…13, row 0…`maxRows − 1`, tiles 1…3, ms 0…`maxFinishMs`, seats in range), and a bad state is dropped whole (`PlazaGame.accepted`). A list naming a member is a claim: before acting on "X is in", look for X's own presence (`gameJoin`).
- Two judging rules: never re-measure another PC's screen (a received claim is checked with `PlazaBomb.passSlack`, as the bomb is), and never compare timestamps from different PCs. Clock skew of ±45 s changes no result.
- Course generation and every stage 1–2 number stay unchanged. The pinned course hashes must not move.
- Idle cost with no race is today's: no new timer or loop. The game loop (0.2 s while a game exists) and the stage's frames do all the work. No race scene remains after a race, and `checkRendering` follows whichever scene holds the stage.
- No node made per frame or per received signal. Rivals' nodes are made once per rival (at most `maxPlayers − 1`).
- No new art. Pills, the bar and the dark cover are flat colour sprites, as in the approved mockup `2026-12-11-plaza-obstacle-race-play.png`. Throws use the plaza's season ball. Rivals use their own frames. Any new visible element that needs art beyond spec §7 is rendered as candidates in one image for the owner to pick, never chosen.
- `race` stays hidden: `PlazaGameKind.offered(racesUnlocked:)` keeps it out of the M menu, and `joinableKind` refuses it unless `racesUnlocked` (from `--race-unlock`).
- Never launch the app or open a window in tests or checks. Pictures are offscreen `SKRenderer` renders in a temporary XCTest, saved under `.superpowers/sdd/<this plan>/render/` and not committed.
- One `swift build`/`swift test` at a time. Before a task is done, run the filter **F** = `swift test --filter 'PlazaRace|PlazaGame|PlazaAuction|PlazaChip|PlazaBerry|PlazaDraw|PlazaSnowball|PlazaPullUnder|PlazaDrag|PlazaTackle|PlazaHUDMenus|PlazaWindow|PlazaScene|TeamWire|TeamSession|TeamHostile|TeamRuntime|TeamTransport|SpriteKit|Mirror|Sweep|TeamLocalization|ScanTests|GuardTests|GateTests|TestIsolationTests|WindowsScanRootPathTests|UsageEnvironment|SharedSources|PopoverParity|ToolLaunchArgument|AppWiring'`. The release gate is the one full run.
- Windows-only files (`Platform/Windows/**`) do not compile on the Mac. After editing one, check it by reading and grepping, and wait for the PR's `windows` run to finish green.
- Every new guard gets one injected fault (named in its task) that makes its test fail, then is restored.

## Review Focus

1. **Two runners use the same move on each other in the same instant (C–C, Space–Space).** The outcome is deterministic, nobody is left frozen or stuck, and the 2 s protection stops ping-pong. Task 5: `testTwoRunnersOvertakingEachOtherAtOnceBothEndBehindAndProtected`, `testTwoTacklesAtOnceKnockBothAndTheNextTwoSecondsAreProtected`.
2. **A round ends while my window is covered or my chat field is open.** Coming back, I see the right phase (result or next countdown), my runner holds no key, and nothing from the hidden time (a throw in flight, a key) plays on the new course. Task 11: `testARoundThatEndsWhileICoverTheWindowShowsTheNextPhaseWithNoKeyHeld`; Task 7: `testAHiddenSceneJudgesFromTheReshow`; Task 8: `testAHiddenSceneIgnoresReceivedMovesAndDropsAThrowInFlight`.
3. **A signal or run from the previous round arrives just after the round changed.** It never moves me on the new course and never counts as a finish in the new round. Task 2: `testARunFromAnotherRoundOrGameIsIgnored`; Task 11: `testASignalFromAnotherRoundOrGameOrANonPlayerIsDropped`.
4. **The dealer's window is covered for a whole round.** The dealer still ends the round on time (the engine ticks on the game loop, not on frames), and its runner's last report counts. Task 10: `testACoveredDealerStillEndsTheRoundOnTime`.
5. **Eight runners with 12-character names in the 600×372 window.** HUD pills, the bar and both result boards neither overlap nor cut. Task 9: `testEightLongNamesFitTheSmallestWindow`.

## File Structure

| File (under `Sources/PokeTokenBar/Team/Plaza/` unless noted) | Holds |
|---|---|
| `Race/PlazaRaceGame.swift` (new) | race constants, `PlazaRaceState`, `PlazaRaceMark`, `PlazaRaceRun`, ranks, points, standings, bounds, merge keys |
| `Race/PlazaRaceLocal.swift` (new) | one PC's unsent memory of a race (first sights, dealer, my run) |
| `PlazaGame.swift` (modify) | kind `race`, payload, `accepted`, `precedes`, lock, `// MARK: - 장애물 달리기` engine section |
| `Race/PlazaRaceRunner.swift` (modify) | being moved by people, the overtake step, cooldowns |
| `Race/PlazaRaceField.swift` (new) | rivals as my screen knows them: blocking, rank, speed, targets |
| `Race/PlazaRaceMoves.swift` (new) | `PlazaRaceSignal`; sender-side C/V/Space; the victim's judgement |
| `Race/PlazaRaceCheck.swift` (modify) | `finishable()` |
| `PlazaSnowball.swift` (modify) | `aim`/`trace` over a `blocks` closure (map versions forward) |
| `Team/TeamWire.swift`, `Team/TeamSession.swift`, `Team/TeamRuntime.swift`, `Team/PlazaPresenting.swift` (modify) | `gameRun`, `TeamMessage.race`, routing |
| `Platform/Windows/Team/WindowsTeamProbe.swift` (modify, Windows-only) | `case .race: "race"` |
| `Race/PlazaRaceRivals.swift` (new) | drawing the other runners (actors, motion, stars, blink, bubbles, "퍽!", balls) |
| `Race/PlazaRaceHUD.swift` (new) | pills, progress bar, centre texts, result board, dark cover |
| `Race/PlazaRaceBoard.swift` (new) | the round and final result lines, from the engine |
| `Race/PlazaRaceScene.swift` (modify) | team mode, keys, signals in and out, run reports, camera after the finish |
| `PlazaScene.swift` (modify) | `lendStage()`, the frozen guard, `currentBall` |
| `PlazaWindowController.swift` (modify) | race lifecycle per round, rivals feed, run publish, signals, chat, pushes, watchers, `racesUnlocked` |
| `PlazaGameView.swift`, `Team/TeamLocalization.swift` (modify) | roster line, strings |
| `Sources/PokeTokenBar/PokeTokenBarApp.swift`, `scripts/plaza-dev.sh` (modify) | `--race-unlock` |

Coordinates as in part 1: course `TilePoint`s, `x` 0…13, `y` 0 at the finish. Race times are `Int` ms from my own run start.

---

### Task 1: The race kind, its shared state and its scores

**Files:**
- Create: `Race/PlazaRaceGame.swift`
- Modify: `PlazaGame.swift` (kind, `maxPlayers`, `PlazaGameState.race` + `CodingKeys`, `accepted`, `precedes`, `joinableKind`, `racesUnlocked`), `PlazaGameView.swift` (`PlazaGameMenu.kinds` default), `Team/TeamLocalization.swift` (`plazaGameName(.race)`, `plazaGameRules(.race)`)
- Test: `Tests/PokeTokenBarTests/PlazaRaceGameTests.swift`; `PlazaGameTests.swift` (`testTheMenuOffersEveryGame` → the `offered` test); `PlazaHUDMenusTests.swift:98-111,140` (iterate `PlazaGameKind.offered(racesUnlocked: false)`)

**Interfaces — Produces:**

```swift
extension PlazaRace {
    static let maxPlayers = 8, rounds = 3, maxRows = 94
    static let roundSeconds: TimeInterval = 90, afterFirstFinish: TimeInterval = 20, resultSeconds: TimeInterval = 5, finalSeconds: TimeInterval = 8
    static let lastRoundFactor = 2, maxFinishMs = 120_000, maxStep = 1_000
    /// x = (2·seat + 1) · columns / (2 · players), integer division.
    static func startTile(seat: Int, of players: Int, row: Int) -> TilePoint
}
struct PlazaRaceMark: Codable, Hashable, Sendable { var ms: Int?; var row: Int }   // ms: finish time on the runner's own clock
struct PlazaRaceState: Codable, Hashable, Sendable {
    var marks: [[PlazaRaceMark?]] = []   // one row per scored round, by seat; nil: not racing at that round's end. marks.count + 1 is the round in play
    var left: [Int] = []                 // seats out, ascending; written once, with the end
    var step = 0                         // +1 with every write
}
struct PlazaRaceRun: Codable, Hashable, Sendable {   // rides its runner's presence (Task 6)
    var game: String; var round: Int; var tile: TilePoint; var facing: PlazaDirection
    var stunned: Bool?; var protected: Bool?; var away: Bool?; var finishMs: Int?   // flags left out when false; away: my window is hidden (R18)
    static func accepted(_ r: PlazaRaceRun?) -> PlazaRaceRun?
}
struct PlazaRaceStanding: Equatable {
    var id: String; var seat: Int; var points: [Int?]   // raw points per scored round
    var total: Int                                      // round 3 × lastRoundFactor
    var lastRank: Int?; var left: Bool; var rank: Int?  // rank nil for leavers; equal totals and equal last ranks share a rank
}
extension PlazaRace {
    static func ranks(_ marks: [PlazaRaceMark?]) -> [Int?]    // finishers by ms, then the rest by row; ties share (1 + strictly better)
    static func points(_ marks: [PlazaRaceMark?]) -> [Int?]   // n − rank + 1, n = non-nil marks
    static func standings(_ s: PlazaGameState) -> [PlazaRaceStanding]   // total desc, then better last-scored-round rank (no mark = worst), then id; leavers last
    static func scored(_ s: PlazaGameState, marks: [PlazaRaceMark?], playing: Set<Int>, at t: Double) -> PlazaGameState?  // appends; the third ends the game in the same write
    static func ended(_ s: PlazaGameState, playing: Set<Int>, at t: Double) -> PlazaGameState   // endedAt, left = not playing, step + 1, winner = the single rank-1 standing or nil
    static func accepted(_ r: PlazaRaceState, players: Int) -> PlazaRaceState?
    static func keys(_ r: PlazaRaceState?) -> [Double]        // [step]; [-1] for none
    static func tie(_ r: PlazaRaceState?) -> String           // sorted-keys JSON, as PlazaAuction.tie
}
extension PlazaGameKind { static func offered(racesUnlocked: Bool) -> [PlazaGameKind] }   // every kind but .race unless unlocked
// PlazaGameKind gains `case race`; maxPlayers .race → PlazaRace.maxPlayers; leavingKeepsTheGame stays `self != .bomb`
// PlazaGameEngine: var racesUnlocked = false; joinableKind("race") is nil unless racesUnlocked
// PlazaGameMenu.kinds defaults to PlazaGameKind.offered(racesUnlocked: false)
```

- [ ] **Step 1: Write the failing tests** in `PlazaRaceGameTests`. Let `f(ms)` be a finish mark at row 7 and `r(row)` a mark with no time:
  - `testRanksPutFinishersByTimeThenTheRestByRowAndShareTies`: `ranks([f(31200), r(40), f(29000), r(40), nil]) == [2, 3, 1, 3, nil]`; `points` of the same `== [3, 2, 4, 2, nil]`.
  - `testTheThirdRoundCountsDouble`: two seats, rounds won by a, b, a → totals a 2+1+4 = 7 and b 1+2+2 = 5, and `ended` names a.
  - `testALevelTotalGoesToTheBetterLastRoundThenIsShared`: three seats with equal totals and different round-3 ranks → the better round 3 ranks first and wins. Two seats with equal totals and an equal round 3 → both rank 1, `winner == nil`.
  - `testLeaversAreUnrankedAndLast`; `testAnEarlyEndScoresOnlyFinishedRoundsWithoutTheDouble` (R12: two scored rounds, then `ended` → no factor applied).
  - `testStartTilesSpreadAcrossTheLine`: 8 players → x `[0, 2, 4, 6, 7, 9, 11, 13]`; 2 → `[3, 10]`; 1 → `[7]`.
  - `testScoredAppendsARoundAndTheThirdEndsTheGame`: one call gives `marks.count == 1`, `step == 1`, `endedAt == nil`. Three calls set `endedAt == t` and a winner, and `PlazaGame.accepted` keeps the result.
  - `testEveryRaceFieldOutOfRangeDropsTheWholeState` (review M1 follow-up): players 1 or 9; four mark rows (a round 5 would follow); a row of the wrong length; `ms` −1 or 120 001; `row` −1 or 94; `left` unsorted, repeated or ≥ players; `step` below `marks.count` or above 1 000. An honest 8-seat, 3-round payload passes.
  - `testARunOutOfBoundsIsDropped`: game empty or 65 bytes; round −1, 0, 4, `Int.min`; tile x −1 or 14, y −1 or 94; `finishMs` −1 or 120 001.
  - In `PlazaGameTests`: `testARaceStateWithMoreStepsWins`, `testTwoRaceDealersWithTheSameStepAgreeEverywhere` (`merged(a, b) == merged(b, a)`), `testACopyWithoutTheRacePayloadLoses`, `testARecruitingGameCarriesNoRacePayload`, `testARacePayloadOnAnotherKindIsRefusedAndAnotherPayloadOnARace`, `testThreeScoredRoundsWithoutTheEndAreRefused`, `testTheRaceIsCappedAtEightPlayers`.
  - `testTheMenuOffersTheRaceOnlyWhenUnlocked` (replaces `testTheMenuOffersEveryGame`): `PlazaGameMenu().kinds == [.bomb, .draw, .berry, .chip, .auction]`; `offered(racesUnlocked: true) == PlazaGameKind.allCases`.
  - `testOnlyAnUnlockedBuildJoinsARace`: `joinableKind("race") == nil` by default and `.race` with the flag on; without the flag, `answer(join: true)` on a race invitation leaves `joined == nil`.

- [ ] **Step 2: Run** `swift test --filter 'PlazaRaceGameTests|PlazaGameTests|PlazaHUDMenus'`. Expected: it fails to compile.

- [ ] **Step 3: Implement.** In `accepted`, the race branch matches the auction's: payload only on kind `race`; another kind refuses `race`, and `race` refuses the other payloads; the recruiting guard adds `s.race == nil`; all three rounds scored requires `endedAt`. `precedes` compares `PlazaRace.keys` after the legacy chip keys, the equal-payload shortcut gains `a.race == b.race`, and the race tie comes last. `plazaRaceGameName` is `"장애물 달리기"`, and `plazaGameName(.race)` returns it. `plazaGameRules(.race)` is `["장애물을 피해 위로 달려요 · 코스는 매번 달라요", "C 밀치기 · V 던지기 · 스페이스 앞지르기", "3라운드 점수 합으로 이겨요 · 마지막 라운드는 두 배 · 한 판 3분"]` (R16).

- [ ] **Step 4: Run** the Step 2 filter and `'PlazaGame|PlazaAuction|PlazaChip|PlazaBerry|PlazaDraw'`. Expected: PASS.

- [ ] **Step 5: Inject three faults, one at a time:** ranks without shared ties; `accepted` without the row-length check; the shortcut without `race`. Each makes a test fail; restore.

- [ ] **Step 6: Commit** `feat(team): add the obstacle race's shared state and scores (hidden)`

---

### Task 2: The engine: dealer, rounds and clocks

**Files:**
- Create: `Race/PlazaRaceLocal.swift`
- Modify: `PlazaGame.swift`: `// MARK: - 장애物 달리기`; the `tick` branch beside the auction's; `runs:`; the lock writes `PlazaRaceState()`; `settle`/`tick` call `observeRace`; the `dropAbandoned` guard gains `|| s.race != nil`
- Test: `Tests/PokeTokenBarTests/PlazaRaceEngineTests.swift`

**Interfaces:**
- Consumes: Task 1.
- Produces:

```swift
enum PlazaRacePhase: Equatable, Sendable {
    case countdown(round: Int, left: TimeInterval)
    case running(round: Int)
    case result(round: Int, left: TimeInterval)   // `round` was just scored; the next countdown follows
    case over
}
struct PlazaRaceLocal: Equatable, Sendable {
    var game: String
    var lockSeen: Double?, scored: Int?, roundSeen: Double?      // my first sight of the lock and of each count of scored rounds
    var finishSeen: Double?                                       // my first sight of a finish in the round in play (reset when `scored` changes)
    var endSeen: Double?, hostAbsentSince: Double?, lackSince: Double?
    var playing: Set<String> = []; var dealer: String?; var run: PlazaRaceRun?
    mutating func observe(scored: Int, ended: Bool, at t: Double)
    /// roundSeen + (scored == 0 ? PlazaGame.countdownSeconds : PlazaRace.resultSeconds + Double(PlazaRace.countdown) / 1000)
    var runStart: Double? { get }
}
// PlazaGameEngine
func racePhase(now: Date) -> PlazaRacePhase?
func raceRunStart(now: Date) -> Date?          // the start of the round in play (or, during a result, the next one) on my clock; nil when over
var raceDealer: String? { get }; var racePlaying: Set<String> { get }
var raceRun: PlazaRaceRun? { get }             // only while I play
mutating func setRaceRun(_ run: PlazaRaceRun?) // kept only for this game and the round in play
// tick(...) gains `runs: [String: PlazaRaceRun] = [:]`
```

The dealer is `dealer(host:playing:hostAbsentSince:at:)`, as for the other games. It writes only while `isolated` is false, in this order:
1. In any phase but `.over`: end the game (`PlazaRace.ended`) once fewer than two have been playing for `PlazaBomb.absenceGrace`.
2. In `.running(round: k)`, take the runs that name this game and round k (the others' from `runs`, mine from local). Stamp `finishSeen` at the first `finishMs`.
3. When every playing seat has finished, or `finishSeen + afterFirstFinish`, or `runStart + roundSeconds` (all on my clock), write `PlazaRace.scored`. Each playing seat gets `PlazaRaceMark(ms: run?.finishMs, row: run?.tile.y ?? maxRows − 1)`; a seat not playing gets nil (R11).

A new dealer never resets its own `roundSeen` (R13).

- [ ] **Step 1: Write the test room** as `PlazaAuctionEngineTests.Room`, with `Entry.run` in place of the bid. Add `runAt(_ id:, tile:)` and `finish(_ id:, ms:)`: they set that engine's run through `setRaceRun` for the round in play.

- [ ] **Step 2: Write the failing tests:**
  - `testThreeRoundsPlayToTheEndAndEveryEngineAgrees`: three players finish each round at 30, 31 and 32 s of their own run. Result: three rows, `endedAt`, a winner, and identical state and standings on every engine.
  - `testTheRoundRunsAfterTheCountdownAndTheNextAfterTheResult`: lock + 2.9 s → `.countdown(round: 1, …)`; + 3.1 s → `.running(round: 1)`; at the write → `.result(round: 1, left ≈ 5)`; 5.1 s later `.countdown(round: 2, …)`; 8.1 s later `.running(round: 2)`. `raceRunStart` equals each running moment.
  - `testAllFinishedEndsTheRoundAtOnce`.
  - `testTwentySecondsAfterTheFirstFinishEndTheRound`: a finishes and b and c never do. The row is written 20 s after the dealer's first sight of the finish, not 19.9 s.
  - `testNinetySecondsEndARoundNobodyFinished`: the row ranks by the rows reported.
  - `testARunFromAnotherRoundOrGameIsIgnored` (Review Focus 3): a forged `{round: 1, finishMs: 10}` during round 2 neither ends nor scores round 2.
  - `testASeatWithoutARunScoresAsNeverMoved` (R11).
  - `testALeaverGetsNoMarkAndIsListedAtTheEnd`: c is gone mid round 2 → its round 2 mark is nil, `left == [c's seat]` at the end, and its standing is a leaver.
  - `testFewerThanTwoPlayersEndTheGameAndDropTheRoundInPlay` (R12).
  - `testTheDealerVanishingMidRoundHandsOverAndTheRoundStillEnds`: host a is gone 10 s into round 2. After 3 s, b (the smallest id left) deals and ends the round on b's own timers.
  - `testTheDealerVanishingBetweenRoundsHandsOver`.
  - `testTheSameRaceEndsTheSameWithClocksFortyFiveSecondsApart`: skew `["a": 45, "b": -45]` gives the same marks as no skew.
  - `testTheLongestRaceEndsInsideTheGameLife`: `XCTAssertLessThan(PlazaGame.recruitSeconds + PlazaGame.hostGrace + PlazaGame.countdownSeconds + 3 * (PlazaRace.resultSeconds + 3 + PlazaRace.roundSeconds + PlazaBomb.absenceGrace) + PlazaRace.finalSeconds + 2 * 45, PlazaGame.maxLife)`. Also a run where nobody finishes ends while every engine's `phase(now:)` is non-nil.
  - `testACutOffDealerWritesNothingAndStepsOut`; `testACopyWithoutTheRacePayloadIsNeverDealt`; `testAnEndedRaceNeverComesBack`; `testWhenAllPlayersLeaveTogetherAWatcherDropsTheRace`.
  - `testMyRunIsKeptOnlyForThisGameTheRoundInPlayAndWhileIPlay`.

- [ ] **Step 3: Run** `swift test --filter PlazaRaceEngineTests`. Expected: FAIL.

- [ ] **Step 4: Implement.** `racePhase`: `.over` once ended. With `scored == 0`: `.countdown(1)` before `runStart`, then `.running(1)`. With `scored = k ≥ 1`: `.result(k)` for `resultSeconds` from `roundSeen`, then `.countdown(k + 1)` until `runStart`, then `.running(k + 1)`.

- [ ] **Step 5: Run** `'PlazaRace|PlazaGame|PlazaAuction|PlazaChip|PlazaBerry|PlazaDraw'`. Expected: PASS.

- [ ] **Step 6: Inject four faults, one at a time:** a run of another round counted; `dropAbandoned` without `race`; `roundSeen` reset on becoming dealer; the 20 s counted from the finisher's `finishMs` instead of the dealer's sight. Each makes a test fail; restore.

- [ ] **Step 7: Commit** `feat(team): deal the obstacle race's rounds in the game engine`

---

### Task 3: The runner is moved by people

**Files:**
- Modify: `Race/PlazaRaceRunner.swift`
- Test: `Tests/PokeTokenBarTests/PlazaRaceRunnerTests.swift`

**Interfaces — Produces:**

```swift
extension PlazaRace {
    static let bumpStun = 1000, overtakeStun = 500, overtakeCooldown = 3000, overtakeLock = 1500, actionInterval = 300   // ms
}
// PlazaRaceRunner
mutating func bumped(_ d: PlazaDirection, tiles: Int, stun: Int, at ms: Int)   // a teammate's C or V: knocked as a hazard knocks it; stunned `stun`, protected `protection`
mutating func stepBack(_ d: PlazaDirection)                                     // the puller makes room: one tile, no stun, no protection
mutating func overtake(at ms: Int)                                              // one tile up at knockStep, through whoever stands there (R9); cooldown starts
mutating func overtaken(to t: TilePoint, at ms: Int)                            // stands on t; stunned overtakeStun, protected, no overtake for overtakeLock
func canOvertake(at ms: Int) -> Bool                                            // started, not finished, not stunned, past cooldown and lock
```

- [ ] **Step 1: Write the failing tests** (16 ms frames, as the existing helper):
  - `testABumpKnocksStopsOneSecondAndProtectsTwo`: `bumped(.left, tiles: 3, stun: 1000, at: 1000)` → 3 tiles left; stunned at 1999 and not at 2000; protected at 2999 and not at 3000.
  - `testABumpStopsBeforeARockOrARunnerAndEndsInTheFirstWater`.
  - `testAKeyHeldThroughABumpWalksOnAndAReleasedOneDoesNot`.
  - `testAStepBackMovesOneTileWithoutStunOrProtection`.
  - `testAnOvertakeStepsUpThroughTheRunnerAheadOnce`: `others` holds the tile ahead; after `overtake(at: 1000)`, 70 ms later the tile is one up. `canOvertake` is false at 3999 and true at 4000.
  - `testBeingOvertakenPlacesMeStopsHalfASecondAndLocksMyOvertake`: `overtaken(to: t, at: 1000)` → tile `t`; stunned until 1500; protected until 3000; `canOvertake` false until 2500.
  - `testNothingMovesAFinishedRunner`: after the finish, `bumped`, `overtaken`, `overtake` and `stepBack` change nothing.

- [ ] **Step 2: Run** `swift test --filter PlazaRaceRunnerTests`. Expected: FAIL. **Step 3: Implement.** `overtaken` rebuilds the walker on `t` with the same facing and clears input. `overtake` stores the pass-through tile until its push ends. **Step 4: Run** it. Expected: PASS, with no existing runner test edited.

- [ ] **Step 5: Inject:** drop the pass-through, so the overtake test fails; restore.

- [ ] **Step 6: Commit** `feat(team): let teammates bump, pull back and overtake a runner`

---

### Task 4: The field and the moves a runner can make

**Files:**
- Create: `Race/PlazaRaceField.swift`, `Race/PlazaRaceMoves.swift`
- Modify: `PlazaSnowball.swift` (closure overloads; the map versions forward to them)
- Test: `Tests/PokeTokenBarTests/PlazaRaceFieldTests.swift`, `Tests/PokeTokenBarTests/PlazaRaceMovesTests.swift`

**Interfaces:**
- Consumes: Tasks 1, 3.
- Produces:

```swift
extension PlazaRace { static let rankBonus = 0.15 }
struct PlazaRaceField: Equatable {
    struct Rival: Equatable {
        var id: String
        var tile: TilePoint     // last told (blocking, rank)
        var drawn: TilePoint    // where my screen draws it (targeting, as the plaza's `memberTiles`)
        var stunned: Bool; var protected: Bool; var away: Bool; var finishMs: Int?
    }
    var rivals: [Rival]
    var blocking: Set<TilePoint> { get }                       // told tiles of rivals neither finished (R4) nor away (R18)
    func ahead(row: Int) -> Int                                // finished rivals + rivals on a smaller row (R3)
    func rank(row: Int) -> Int                                 // 1 + ahead
    func speedUp(row: Int) -> Double                           // 1 + rankBonus · ahead / rivals.count; 1 with no rival
    func finishRank(ms: Int) -> Int                            // 1 + rivals with a smaller finishMs
    var targets: [String: PlazaBody] { get }                   // drawn tiles of rivals neither finished, protected (R5) nor away (R18), size 1
}
struct PlazaRaceSignal: Codable, Equatable, Sendable {
    enum Action: String, Codable, Sendable { case tackle, pull, hit, overtake }
    var game: String; var round: Int; var action: Action
    var target: String?; var direction: PlazaDirection?; var tiles: Int?
    var tile: TilePoint                                        // the sender's tile when sent
    static func accepted(_ s: PlazaRaceSignal?) -> PlazaRaceSignal?   // bounds of Global Constraints; tackle, pull and hit need target, direction and tiles; overtake needs target
}
enum PlazaRaceMoves {
    static func tackle(game: String, round: Int, me: TilePoint, facing: PlazaDirection, stage: Int, field: PlazaRaceField) -> PlazaRaceSignal?
    static func pull(game: String, round: Int, me: TilePoint, facing: PlazaDirection, field: PlazaRaceField, course: PlazaRaceCourse, ms: Int)
        -> (signal: PlazaRaceSignal, stepBack: PlazaDirection?)?
    static func throwBall(game: String, round: Int, me: TilePoint, facing: PlazaDirection, stage: Int, field: PlazaRaceField, course: PlazaRaceCourse, ms: Int)
        -> (signal: PlazaRaceSignal?, shot: PlazaSnowballShot)?
    static func overtake(game: String, round: Int, me: TilePoint, facing: PlazaDirection, field: PlazaRaceField, course: PlazaRaceCourse, ms: Int)
        -> PlazaRaceSignal?
}
// PlazaSnowball
static func aim(from: TilePoint, facing: PlazaDirection, bodies: [String: PlazaBody], blocks: (TilePoint) -> Bool) -> PlazaSnowballShot?
static func trace(thrower: TilePoint, target: PlazaBody, direction: PlazaDirection, blocks: (TilePoint) -> Bool) -> (hit: TilePoint?, blocked: Bool)
```

Each move reuses the plaza's math:
- **tackle**: the target is `PlazaTargeting.member(me: PlazaBody(foot: me, size: 1), facing:, members: field.targets)`. The direction is `PlazaTargeting.turn` when the two bodies touch, otherwise `facing`. `tiles = TeamEmote.pushTiles(stage)`.
- **pull**: `PlazaPullUnder.target` with `isWater: course.isSoft`, `isWalkable: !course.blocks && !closed door at ms`, `isFree: !field.blocking.contains`. `stepBack` is the pull's direction when `stepsBack`. The signal carries the pull's direction and tiles.
- **throwBall**: `PlazaSnowball.aim` with `blocks: course.blocks || closed door at ms`. It returns a signal only when the shot ends on a rival.
- **overtake**: the candidates are the rivals on the tiles ahead, then facing (when facing left or right), then left, then right; the first that is a target wins. It is refused when the tile ahead is blocked, is a closed door, or holds someone other than that target.

The callers (the scene) decide when to call: from ms 0 to the finish, not while stunned, C/V `actionInterval` apart, Space only when `canOvertake`, in water only `pull`.

- [ ] **Step 1: Write the failing tests.** In `PlazaRaceFieldTests`:
  - `testRankCountsRunnersStrictlyCloserToTheFinish`: me on row 40; rivals on rows 30, 40, 50 and one finished → ahead 2, rank 3.
  - `testSpeedIsNormalForTheLeaderAndFifteenPercentForTheLast`: four runners on distinct rows → 1, 1.05, 1.10, 1.15. All on one row → 1. Alone → 1. Two tied for last of three → 1.075.
  - `testFinishedRunnersDoNotBlockAndAreNotTargets`; `testAnAwayRunnerDoesNotBlockAndIsNotATarget` (R18); `testProtectedRunnersAreNotTargets`; `testFinishRankCountsKnownFasterTimes`.

  In `PlazaRaceMovesTests`, on hand-built bare courses:
  - `testATackleHitsTheRunnerAheadWithMyStage`: me (5, 40) facing up, a rival at (5, 39), stage 2 → target the rival, direction `.up`, tiles 2. A rival at (4, 40) → direction `.left`.
  - `testNoTackleWithNobodyTouching`.
  - `testAPullFromWaterTakesTheRunnerOnTheBankAndStepsBackForMyTile`.
  - `testAThrowHitsTheFirstRunnerInTenTilesAndStopsAtARockOrAClosedDoor` (two rivals on a line: only the front one is aimed at).
  - `testAnOvertakePicksAheadThenFacingThenLeftThenRight`.
  - `testNoOvertakeWhenAheadIsBlockedClosedOrTakenBySomeoneElse`.
  - `testASignalOutOfBoundsIsDropped`: empty or 65-byte game; round 0 or 4; a 65-byte target; tiles 0 or 4; a tile off the lane; a tackle without a direction.
  - `testThePlazasAimAndTraceAreUnchanged`: the existing `PlazaSnowball*` tests run unedited.

- [ ] **Step 2: Run** `swift test --filter 'PlazaRaceFieldTests|PlazaRaceMovesTests|PlazaSnowball'`. Expected: FAIL. **Step 3: Implement.** **Step 4: Run** it plus `'PlazaPullUnder|PlazaDrag|PlazaTackle'`. Expected: PASS.

- [ ] **Step 5: Inject:** swap the overtake order (left before facing) so its test fails; restore.

- [ ] **Step 6: Commit** `feat(team): pick the obstacle race's tackle, pull, throw and overtake targets`

---

### Task 5: The victim's PC judges

**Files:**
- Modify: `Race/PlazaRaceMoves.swift`, `Race/PlazaRaceCheck.swift`
- Test: `Tests/PokeTokenBarTests/PlazaRaceMovesTests.swift`, `Tests/PokeTokenBarTests/PlazaRaceCourseTests.swift`. Move `iceTrap(open:)` into a shared test helper both suites use.

**Interfaces:**
- Consumes: Tasks 3, 4.
- Produces:

```swift
extension PlazaRaceCourse {
    /// Every tile a runner can stop on from which the finish line can be reached, under `isRunnable`'s move rules. Computed once per course by its user.
    func finishable() -> Set<TilePoint>
}
extension PlazaRaceMoves {
    enum Effect: Equatable { case bump(PlazaDirection, tiles: Int), overtaken(to: TilePoint) }
    /// Applies a tackle, pull or overtake aimed at me, or returns nil (ignored, or a hit, which lands later). `sender`: the sender's tiles on my
    /// screen (drawn, last told) plus `signal.tile`. Ignored when I am finished or protected, or before ms 0.
    static func receive(_ s: PlazaRaceSignal, by runner: inout PlazaRaceRunner, sender: [TilePoint], course: PlazaRaceCourse,
                        field: PlazaRaceField, finishable: Set<TilePoint>, ms: Int) -> Effect?
    /// A hit lands when it arrives (R8), if I am on its line; applies it.
    static func land(_ s: PlazaRaceSignal, on runner: inout PlazaRaceRunner, course: PlazaRaceCourse, ms: Int) -> Effect?
    static func flightMs(_ s: PlazaRaceSignal, to me: TilePoint) -> Int    // min(max(Manhattan, 1), maxFrames) × frameDuration
}
```

The rules:
- **tackle**: lands when some sender tile `s` has `PlazaBomb.reaches(PlazaBody(foot: s, size: 1), PlazaBody(foot: me, size: 1))`. Effect: `bumped(direction, tiles, stun: bumpStun)`.
- **pull**: R7, when I am not on soft ground. Effect: `bumped(direction, tiles: distance to the first soft tile, stun: bumpStun)`.
- **overtake**: lands when some sender tile is within Manhattan `1 + passSlack`. The landing follows R10, with free = not blocked, not a closed door, and not in `field.blocking` minus the sender. Effect: `overtaken(to:)`.
- **hit**: `land` checks R8.

- [ ] **Step 1: Write the failing tests.** The harness `PC { var runner: PlazaRaceRunner; var seen: [String: TilePoint] }` exchanges signals between two or three PCs, with lag set by when each `seen` is updated:
  - `testATackleLandsWhenMyScreenShowsTheSenderUpToTwoTilesShort`: gap 3 lands, gap 4 is ignored.
  - `testATackleKnocksTheSentWayAndTilesInAllFourDirections`.
  - `testATackleOnTheOneTileBridgeDropsMeInTheWater` (spec §9).
  - `testAPullDragsMeToTheFirstWaterTileAndNotWhenIAmSwimming`.
  - `testAThrowLandsOnlyIfIAmOnItsLineWhenItArrives`: on the line or one tile sideways at `flightMs` it lands; two tiles sideways, behind a rock, or before `flightMs` it does not.
  - `testAnOvertakePullsTheTargetBehindTheOldTileOrOntoItWhenBehindIsTaken`, for a target ahead, left and right.
  - `testAnOvertakeNeverPutsTheTargetOnATileThatCannotReachTheFinish` (R10, on `iceTrap()`: the tile behind is in the pocket, so the target lands on the old tile).
  - `testARefusedOvertakeLeavesTheOvertakerOneTileAhead`.
  - `testTheOvertakenCannotPayBackForOneAndAHalfSeconds`.
  - `testTwoRunnersOvertakingEachOtherAtOnceBothEndBehindAndProtected` (Review Focus 1): side by side, both press Space in the same frame → columns swapped, both one row behind their start, both protected.
  - `testTwoTacklesAtOnceKnockBothAndTheNextTwoSecondsAreProtected` (Review Focus 1).
  - `testNothingLandsOnAProtectedOrFinishedRunnerOrBeforeTheStart`.
  - In `PlazaRaceCourseTests`: `testFinishableHoldsEveryTileTheStartCanReach` (seeds 0..<200) and `testAnIceTrapsPocketIsNotFinishable`.

- [ ] **Step 2: Run** `swift test --filter 'PlazaRaceMovesTests|PlazaRaceCourseTests'`. Expected: FAIL. **Step 3: Implement.** **Step 4: Run** it. Expected: PASS, with the pinned course hashes unchanged.

- [ ] **Step 5: Inject two faults, one at a time:** remove the slack (gap-3 tackles stop landing); land a hit at receipt. Each makes a test fail; restore.

- [ ] **Step 6: Commit** `feat(team): judge a teammate's tackle, pull, throw and overtake on the victim's own screen`

---

### Task 6: The wire: my run in presence and race signals

**Files:**
- Modify: `Team/TeamWire.swift` (`@LossyOptional var gameRun: PlazaRaceRun?` after `gameBid`; `TeamMessage.race(PlazaRaceSignal)`; `"race"` in `knownKinds` and in the lossy-skip list in `decode`), `Team/TeamSession.swift` (`TeamMemberState.gameRun` through `PlazaRaceRun.accepted`; `updateGame(_:join:bell:choice:bid:run:)` with `run: PlazaRaceRun? = nil`; `makePresence` sends the run only with its game; receive `.race` through `PlazaRaceSignal.accepted` and a per-link bucket; `sendRace`; `onRace`), `Team/TeamRuntime.swift` (`session.onRace` → `plaza?.showRace`), `Team/PlazaPresenting.swift` (`showRace`), `PlazaWindowController.swift` (an empty `showRace` that Task 11 fills), `Platform/Windows/Team/WindowsTeamProbe.swift` (`case .race: "race"`)
- Test: `TeamWireTests.swift`, `TeamSessionTests.swift`, `TeamHostilePeerTests.swift`, `TeamRuntimeTests.swift` (`RecordingPlaza.showRace`)

**Interfaces — Produces:**

```swift
// TeamSession
nonisolated static let raceSignalBurst = 20, raceSignalsPerSecond = 10   // the honest most is about 4 a second (C or V every 0.3 s, Space every 3 s)
func sendRace(_ s: PlazaRaceSignal)
var onRace: ((_ memberID: String, PlazaRaceSignal) -> Void)?
// PlazaPresenting
func showRace(from sender: String, _ signal: PlazaRaceSignal)
```

- [ ] **Step 1: Write the failing tests.**
  - TeamWire: `testAPresenceWithARunRoundTrips`; `testAPresenceWithoutARunDecodesAsBefore`; `testALaterRunShapeIsDroppedAndTheFrameKept`; `testARaceSignalRoundTrips`; `testAnUnreadableRaceSignalIsSkippedAndTheLinkStays` (action `"swap"`, followed by a chat that still arrives); `testWireRawValuesArePinned` (message keys gain `"race"`, `PlazaRaceSignal.Action` raw values `["tackle", "pull", "hit", "overtake"]`, `protocolVersion` still 1); `testPresenceJSONHasOnlyPlazaFields` unchanged.
  - Session: `testMyRunReachesTeammatesAtOnce`; `testARunIsNotSentWithoutItsGame`; `testARaceSignalReachesTeammates`.
  - Hostile: `testAnAbsurdRunIsDropped`; `testAnAbsurdRaceSignalIsDropped`; `testRaceSignalsOverTheRateAreDropped` (100 at once → 20; one second later +10); `testTheHonestMostRaceSignalsAllArrive` (4 a second for 10 s, all delivered).
  - Runtime: `testARaceSignalReachesThePlaza`.

- [ ] **Step 2: Run** `swift test --filter 'TeamWireTests|TeamSessionTests|TeamHostilePeerTests|TeamRuntimeTests'`. Expected: FAIL. **Step 3: Implement.** Edit the Windows probe by hand and grep it for every `TeamMessage` switch. **Step 4: Run** it, then **F**. Expected: PASS.

- [ ] **Step 5: Inject:** drop `"race"` from the lossy-skip list; the unreadable-signal test fails (the link is refused). Restore.

- [ ] **Step 6: Commit** `feat(team): carry the obstacle race's run and signals between teammates`

---

### Task 7: The scene in team mode: rivals, blocking, speed, reports

**Files:**
- Create: `Race/PlazaRaceRivals.swift`
- Modify: `Race/PlazaRaceScene.swift`
- Test: `Tests/PokeTokenBarTests/PlazaRaceSceneTests.swift` (a team-mode rig beside the solo one)

**Interfaces:**
- Consumes: Tasks 1, 3, 4.
- Produces:

```swift
enum PlazaRaceMode: Equatable { case solo, team(game: String, round: Int, seat: Int, players: Int, stage: Int) }
struct PlazaRaceRival: Equatable {   // the controller's view of another runner
    var id: String; var seat: Int; var nickname: String; var color: PlazaColor
    var run: PlazaRaceRun?           // nil or another round: stands on its start tile
}
extension PlazaRace { static let shortPause: TimeInterval = 0.1 }
// PlazaRaceScene
init(course:art:stage:nickname:color:uptime:reduceMotion:mode: PlazaRaceMode = .solo)   // team: starts on startTile(seat:of:row: course.startRow)
func takeStage(runningAt zero: TimeInterval? = nil)   // zero: the uptime the run starts (ms 0); nil: now + countdown (solo)
func setRivals(_ rivals: [PlazaRaceRival])
func setRivalFrames(_ id: String, _ frames: PlazaCharacterFrames)
func setShown(_ shown: Bool)                         // false: keys released, moves ignored, my run reported `away` (R18); true: `away` cleared, judge from now (review M3)
var field: PlazaRaceField { get }
var onRun: ((PlazaRaceRun) -> Void)?                 // team: at the first frame and whenever tile, facing, stunned, protected, away or finish change
var onChat: (() -> Void)?                            // Enter or keypad Enter, team only
```

The rival layer (`PlazaRaceRivals`) gives each rival one `PlazaActor` (fitted like mine, name in its colour), one `PlazaRemoteMotion` (step durations from the course: plunge, swim, ice, step) and one `PlazaRaceStars`. A rival swims on soft tiles (no ring in a pit), shows stars while `stunned` and blinks while `protected`, as I do. Each frame the runner advances with `others: field.blocking` and `speedUp: field.speedUp(row: runner.tile.y)`. Team keys: arrows as solo; Enter/keypad Enter → `onChat`; Esc, N and every other plaza key do nothing (Space, C and V come in Task 8). Review M2: `stagePausedChanged(true)` notes the uptime; `false` releases the keys only if the pause lasted over `shortPause`. `setShown(true)` sets the last judged ms to now.

- [ ] **Step 1: Write the failing tests:**
  - `testATeamRunnerStartsOnItsSeatsTile`: 4 players, seat 2 → `(8, startRow)`.
  - `testTheRunStartsAtTheGivenUptime`: `takeStage(runningAt: clock + 8)` → `raceMilliseconds == -8000`, and 8 s later 0.
  - `testRivalsStandOnTheirLastToldTileAndBlockMe`: up is held under a rival → my runner stays and turns.
  - `testARivalWithoutARunForThisRoundStandsOnItsStartTile`.
  - `testARivalFollowsItsToldTilesOneStepAtATime`.
  - `testRivalsShowStarsBlinkAndSwimFromTheirRun`.
  - `testAFinishedRivalDoesNotBlock`.
  - `testTheLastRunnerRunsFifteenPercentFaster`: last of two, one tile takes about 174 ms; level, 200 ms.
  - `testMyRunIsReportedOnlyWhenItChanges`.
  - `testTeamKeysEnterAsksForTheChatAndEscSpaceNDoNothingYet`.
  - `testNoSpriteIsAddedPerFrameWithEightRunners` (node count constant over 300 frames).
  - `testARivalWhoLeftIsRemovedAndALatePictureArrives`.
  - `testAWatchdogKickKeepsAHeldArrow` and `testAPauseLongerThanATenthReleasesTheKeys` (M2).
  - `testAHiddenSceneJudgesFromTheReshow` (M3, Review Focus 2): a log crosses my tile during a 0.5 s hide → no hit after `setShown(true)`.
  - `testHidingReportsMeAwayAndShowingClearsIt` (R18): `setShown(false)` fires `onRun` with `away == true`; `setShown(true)` fires it with `away == nil`.
  - `testIWalkThroughAnAwayRival` (R18): a rival whose run says `away` stands on the tile ahead → I step onto it.

- [ ] **Step 2: Run** `swift test --filter PlazaRaceSceneTests`. Expected: FAIL. **Step 3: Implement.** **Step 4: Run** it. Expected: PASS, with every solo scene test unedited.

- [ ] **Step 5: Inject two faults, one at a time:** block on the drawn tile instead of the told tile; release keys on every unpause. Each makes a test fail; restore.

- [ ] **Step 6: Commit** `feat(team): draw the other runners on the course and bump into them`

---

### Task 8: The scene in team mode: C, V and Space

**Files:**
- Modify: `Race/PlazaRaceScene.swift`, `Race/PlazaRaceRivals.swift`
- Test: `Tests/PokeTokenBarTests/PlazaRaceSceneTests.swift`

**Interfaces:**
- Consumes: Tasks 4, 5, 7.
- Produces:

```swift
// PlazaRaceScene
func receive(_ signal: PlazaRaceSignal, from sender: String)   // aimed at me: judged (Task 5); at another: drawn only
func setThrowBall(_ image: PlazaImage?)                        // the plaza's season ball (Task 10 feeds it)
var onSignal: ((PlazaRaceSignal) -> Void)?
```

The scene computes `course.finishable()` once, at init. C, V and Space call Task 4's moves. On a move I lunge (`PlazaActor.lunge(toward:)`) and `onSignal` fires once. A tackle or pull shows "퍽!" (`plazaRaceBump`) over the target for 0.4 s. A throw flies the ball sprite from my foot to the shot's end over `shot.frames × PlazaSnowball.frameDuration`. A pull with `stepBack` calls `runner.stepBack`. Space calls `runner.overtake`. A received signal for another runner lunges the sender's actor and draws its bump or ball. A received hit aimed at me is queued and calls `PlazaRaceMoves.land` at `receipt + flightMs`. Signals naming another game or round do nothing. Every sprite comes from per-runner pools made with the rival.

- [ ] **Step 1: Write the failing tests:**
  - `testCTacklesTheRivalAheadSendsOneSignalAndLunges`; `testCAndVShareTheActionInterval` (`Double(PlazaRace.actionInterval) / 1000 == PlazaWindowController.emoteInterval`).
  - `testCInWaterPullsAndStepsBack`; `testCInWaterWithNobodyToPullDoesNothing` (R6).
  - `testVThrowsTheBallAlongTheLine`; `testSpaceOvertakesSendsAndStepsUp`.
  - `testNothingIsSentBeforeTheStartWhileStunnedOrAfterTheFinish`.
  - `testAReceivedTackleKnocksMeAndShowsTheBump`; `testAReceivedThrowLandsWhenItArrivesNotWhenItIsHeard`; `testAReceivedOvertakeMovesMeBehind`.
  - `testASignalForAnotherRunnerIsDrawnAndMovesNobody`; `testASignalFromAnotherRoundOrGameDoesNothing`.
  - `testVAndSpaceDoNothingInWater` (spec §3.3).
  - `testAHiddenSceneIgnoresReceivedMovesAndDropsAThrowInFlight` (R18, Review Focus 2).
  - `testSignalsCreateNoNodes` (300 received signals, node count constant).

- [ ] **Step 2: Run** `swift test --filter PlazaRaceSceneTests`. Expected: FAIL. **Step 3: Implement.** **Step 4: Run** it. Expected: PASS.

- [ ] **Step 5: Inject:** apply a received hit at receipt; the arrival test fails. Restore.

- [ ] **Step 6: Commit** `feat(team): tackle, pull under, throw and overtake on the obstacle course`

---

### Task 9: The HUD, the result boards, the camera after the finish, bubbles

**Files:**
- Create: `Race/PlazaRaceHUD.swift`, `Race/PlazaRaceBoard.swift`
- Modify: `Race/PlazaRaceScene.swift`, `Team/TeamLocalization.swift`
- Test: `Tests/PokeTokenBarTests/PlazaRaceSceneTests.swift`, `Tests/PokeTokenBarTests/PlazaRaceBoardTests.swift`

**Interfaces:**
- Consumes: Tasks 1, 7.
- Produces:

```swift
struct PlazaRaceBoard: Equatable {
    var head: String; var lines: [String]; var foot: String?
    static func round(_ s: PlazaGameState, round: Int, me: String, name: (String) -> String) -> PlazaRaceBoard?   // foot: plazaRaceNextDouble before round 3
    static func final(_ s: PlazaGameState, me: String, name: (String) -> String) -> PlazaRaceBoard?               // foot: plazaRaceCloseHint
}
struct PlazaRaceHUDTexts: Equatable { var top: String?; var rank: String?; var center: String?; var sub: String?; var hint: String?; var board: PlazaRaceBoard? }
// PlazaRaceScene
static func teamTexts(ms: Int, round: Int, finishedAt: Int?, finishRank: Int?, rank: Int, firstFinishMs: Int?, board: PlazaRaceBoard?) -> PlazaRaceHUDTexts
func setBoard(_ board: PlazaRaceBoard?)
func showChat(memberID: String?, text: String)   // nil: me; a rival's actor otherwise (PlazaActor.showChat, chatDuration)
var hudTexts: PlazaRaceHUDTexts { get }
var onCloseResult: (() -> Void)?                 // Space or Esc while a board with plazaRaceCloseHint shows
```

Strings, in `TeamLocalization`:

| Name | Text |
|---|---|
| `plazaRaceRoundClock(round:of:time:)` | `"1라운드 / 3 · 0:23"` |
| `plazaRaceRoundLeft(round:of:seconds:)` | `"1라운드 / 3 · 17초 남음"` |
| `plazaRaceRankNow(_:)` | `"지금 4등"` |
| `plazaRaceFinishRank(_:)` | `"2등!"` |
| `plazaRaceTeamHint` | `"C 밀치기 · V 던지기 · 스페이스 앞지르기"` |
| `plazaRaceBump` | `"퍽!"` |
| `plazaRaceBarFinish`, `plazaRaceBarStart` | `"도착"`, `"출발"` |
| `plazaRaceRoundHead(_:)` | `"1라운드 결과"` |
| `plazaRaceResultLine(rank:name:time:points:total:)` | `"1등 지아 0:31.2 · +4 · 합 4"`; time nil → `"3등 민수 도착 못 함 · +2 · 합 2"` |
| `plazaRaceResultLeft(name:)` | `"하늘 나감"` |
| `plazaRaceNextDouble` | `"다음은 점수 두 배"` |
| `plazaRaceFinalHead` | `"최종 결과"` |
| `plazaRaceFinalLine(rank:name:total:)` | `"1등 지아 11점"` |
| `plazaRaceWinner(nickname:)` | `"지아님이 이겼어요!"`; nil → `"내가 이겼어요!"` |
| `plazaRaceTie(names:)` | `"공동 1등 지아 · 민수"` |
| `plazaRaceCloseHint` | `"스페이스나 Esc로 닫기"` |

Layout follows the mockup. The top-centre pill holds the round and time, the top-right pill the rank, and the bottom-centre pill the hint; pills are translucent dark sprites behind `CameraText`s. The left forest margin holds a vertical bar with ticks for the start, each flag band and the finish, labelled 도착/출발. Each runner gets a 0.6-tile marker: its front frame, or a dot in its name colour until the picture arrives. Overlapping markers are placed at the implementer's discretion (spec §14). While `ms < -countdown` and a board is set, a dark cover lies over the world and the board's lines are centred. Each line's picture shrinks to fit the view's width minus one tile. After my finish the camera follows the rival with the smallest drawn row among those still running.

- [ ] **Step 1: Write the failing tests:**
  - `testTheTeamTexts`: ms −2500 → centre "3". ms 23 400, round 1 → top `"1라운드 / 3 · 0:23"`. First finish at 30 000 and ms 33 100 → `"1라운드 / 3 · 17초 남음"`. Rank 4 → `"지금 4등"`. Finished second at 31 250 → centre `"2등!"`, sub `"0:31.2"`. The hint is `plazaRaceTeamHint`.
  - `testTheBoardShowsBeforeTheCountdownOnly` (ms −3100 board shown; −2900 digits, no board).
  - `testTheProgressBarOrdersRunnersByRow`.
  - `testAfterMyFinishTheCameraFollowsTheLeadingRunnerStillRunning`.
  - `testABubbleShowsOverTheSpeakingRunnerAndGoes`.
  - `testSpaceOrEscCloseOnlyTheFinalBoard`.
  - `testEightLongNamesFitTheSmallestWindow` (Review Focus 5): 600×372 and 960×640, backing 1 and 2, eight 12-character names, round board and final board. Every text sprite lies inside `viewRect`, no two overlap, and the pills and bar do not overlap.
  - In `PlazaRaceBoardTests`: `testTheRoundBoardListsRankTimePointsAndTotals` (exact strings), `testTheBoardBeforeTheLastRoundSaysItCountsDouble`, `testTheFinalBoardNamesTheWinnerOrTheTieAndLeavers`.

- [ ] **Step 2: Run** `swift test --filter 'PlazaRaceSceneTests|PlazaRaceBoardTests|TeamLocalization'`. Expected: FAIL. **Step 3: Implement.** **Step 4: Run** it. Expected: PASS.

- [ ] **Step 5: Inject:** show the board during the countdown; the test fails. Restore.

- [ ] **Step 6: Commit** `feat(team): show the obstacle race's round, rank, progress and results`

---

### Task 10: The controller runs a team race, round by round

**Files:**
- Modify: `PlazaWindowController.swift`, `PlazaScene.swift` (`var currentBall: PlazaImage?` = the first of `balls(season)`)
- Test: `Tests/PokeTokenBarTests/PlazaRaceTeamControllerTests.swift` (new): a World like `PlazaAuctionControllerTests`, with engines that have `racesUnlocked`, nodes that publish runs, and race frames driven in `run`

**Interfaces:**
- Consumes: Tasks 2, 6, 7, 8, 9.
- Produces:

```swift
// PlazaWindowController
var racesUnlocked: Bool                     // didSet → game.racesUnlocked
func endRace(automatic: Bool = false)       // endSoloRace() stays as a one-line wrapper for the stage 2 callers
private func presentRace(_ race: PlazaRaceScene, runningAt zero: TimeInterval?)   // the one place a race takes the stage (solo and team)
fileprivate func syncRace(now: Date)        // from stepGame, after the tick
```

`syncRace` works as follows:
- **Who gets a race:** only a player (`game.isPlayer`) of a race state with its payload. Anyone else gets `endRace()` for a team race in progress. A solo run ends when a team race seats me.
- **Which scene:** in `.countdown(k)`/`.running(k)` the scene must be for (game, k). In `.result(k)` the scene for (game, k + 1) is built at once with `setBoard(.round(s, round: k, …))` (R14, review item 5).
- **Building one:** each new scene uses `PlazaRaceCourse.make(seed: s.seed, round:)` and mode `.team(game:round:seat:players:stage: evolutionStage())`. It runs at `zero = uptime() + raceRunStart(now:)!.timeIntervalSince(now)`. It gets `setThrowBall(scene.currentBall)`, the cached frames of each rival, and my frames.
- **At the end:** at `.over` the last scene gets `.final(s, …)`. It closes after `PlazaRace.finalSeconds` counted while `hud.isRendering` (as `syncAuctionTable`), or at `onCloseResult`. An automatic close sets `tableAutoClosedAt`.
- **Rivals:** they come from `members` (in the plaza, in `s.players`, `gameJoin == s.id`) with their `gameRun`. They are pushed from `observeMembers` and from `syncRace`. `loadMemberFrames` caches frames per member, and the cache goes to the scene.
- **My run:** `onRun` stores it with `game.setRaceRun` and publishes it through a `publishGame()` helper (the one `session?.updateGame(…, run: game.raceRun)` call), with no engine tick. `stepGame` passes `runs:` from in-plaza members' `gameRun`.
- **Visibility:** `setRendering(visible:)` calls `raceScene?.setShown(visible)` (M3 hook).

- [ ] **Step 1: Write the failing tests:**
  - `testALockedRaceTakesThePlayersStageAndHidesTheHUD`; `testAWatcherKeepsThePlaza`.
  - `testEachRoundRunsOnItsOwnCourseFromTheEnginesClock`: round 1's course is `make(seed, 1)`. At the step that sees round 1 scored, the scene's course is `make(seed, 2)` and `raceMilliseconds` is about −8000.
  - `testTheNextRoundsSceneIsBuiltWhenTheResultAppears`.
  - `testMyRunGoesOutInMyPresenceNotInMyPlazaTile`: `session.makePresence().gameRun?.tile == runner.tile`, and `.tile` is the plaza tile from before the race.
  - `testRivalsComeFromTheirPresence`.
  - `testTheFinalClosesAfterEightSecondsOrAtSpaceAndThePlazaIsAsBefore` (delegate, camera, keys, `hud.suppressed` empty, `raceScene == nil`, stage root children as before; `dropsEscapeAndSpace` for 1 s after an automatic close).
  - `testTheRenderWatchdogFollowsEachRoundsScene` (two `checkRendering()` across a round change toggle nothing).
  - `testACoveredDealerStillEndsTheRoundOnTime` (Review Focus 4: I host; `setRendering(visible: false)`; the round is scored at 90 s).
  - `testASoloRunEndsWhenATeamRaceSeatsMe`; `testNothingOfTheRaceRemainsAfterItEnds`.

- [ ] **Step 2: Run** `swift test --filter 'PlazaRaceTeamControllerTests|PlazaRaceControllerTests'`. Expected: FAIL. **Step 3: Implement.** **Step 4: Run** it and **F**. Expected: PASS, with every stage 2 controller test unedited apart from `endSoloRace` callers, which still compile.

- [ ] **Step 5: Inject:** take `zero` from `uptime()` at creation; the round-clock test fails. Restore.

- [ ] **Step 6: Commit** `feat(team): run the obstacle race round by round for its players`

---

### Task 11: Signals, chat, the frozen plaza and leaving

**Files:**
- Modify: `PlazaWindowController.swift` (`showRace`, `onSignal` → `session?.sendRace`, `openChat` releases the race's keys, `submitChat`/`showChat` add the race bubble, `canBePushed` and `showPull` guard on `isRacing`), `PlazaScene.swift` (`lendStage()`, `isFrozen`)
- Test: `Tests/PokeTokenBarTests/PlazaRaceTeamControllerTests.swift`, `Tests/PokeTokenBarTests/PlazaSceneStageTests.swift`

**Interfaces:**
- Consumes: Tasks 6, 10.
- Produces:

```swift
// PlazaScene
func lendStage()                 // the race takes the stage: keys released, isFrozen true until takeStage()
var isFrozen: Bool { get }       // isPaused || the stage is lent; every `guard !isPaused` that makes nodes checks this instead (review M4)
// PlazaWindowController
var isRacing: Bool { get }       // raceScene != nil
func showRace(from sender: String, _ signal: PlazaRaceSignal)   // fills Task 6's stub
```

`showRace` passes a signal to `raceScene.receive` only when all of these hold: a team race scene is shown; `signal.game == s.id`; `signal.round` is the scene's round; the sender is in `s.players`; and the sender's own presence says `gameJoin == s.id`. `presentRace` calls `scene.lendStage()` before the race takes the stage. `canBePushed` gains `&& !isRacing`, and `showPull` returns early while racing (spec §4). The plaza's tackles, snowballs, drags and pulls on me during a race are dropped, never queued. Chat: Enter opens the field and releases the race's keys. My sent line and a runner's received line show over that runner on the course and in the log. A non-runner's line goes to the log only (R15). Cmd+W closes the window, which already leaves the game.

- [ ] **Step 1: Write the failing tests:**
  - `testMyMovesGoToTeammatesAsRaceSignals`; `testATeammatesSignalReachesMyRunner`.
  - `testASignalFromAnotherRoundOrGameOrANonPlayerIsDropped` (Review Focus 3).
  - `testEnterOpensTheChatAndMyRunnerStops`; `testTypingNeverMovesTheRunner` (arrows with the field open leave the tile unchanged).
  - `testARunnersLineIsABubbleOverItsRunnerAndInTheLog`; `testAWatchersLineGoesOnlyToTheLog`.
  - `testAPlazaTackleOrSnowballDuringTheRaceNeverMovesMyPlazaCharacterLater` (spec §9, M4); `testAPullUnderDuringTheRaceIsIgnored`.
  - `testTeammatesEffectsDuringARaceMakeNoPlazaNodes` (jump, tackle, sparkle, firework, snowball: the plaza tree's node count is unchanged during the race, and the effects work again after it).
  - `testClosingThePlazaLeavesTheRaceAndReopeningOnlyWatches` (the others race on; my next mark is nil; I end as a leaver).
  - `testLosingTheConnectionEndsMyRaceWithTheBanner`.
  - `testARoundThatEndsWhileICoverTheWindowShowsTheNextPhaseWithNoKeyHeld` (Review Focus 2).
  - In `PlazaSceneStageTests`: `testALentStageMakesNoEffectNodesUntilTakenBack`.

- [ ] **Step 2: Run** `swift test --filter 'PlazaRaceTeamControllerTests|PlazaSceneStageTests'`. Expected: FAIL. **Step 3: Implement** (grep every `guard !isPaused` in `PlazaScene.swift`). **Step 4: Run** it and **F**. Expected: PASS, with every plaza test unedited.

- [ ] **Step 5: Inject two faults, one at a time:** drop the round check in `showRace`; leave one effect guard on `isPaused`. Each makes a test fail; restore.

- [ ] **Step 6: Commit** `feat(team): send the race's moves, keep the plaza still under it, and chat while running`

---

### Task 12: What watchers see, the end, and the dev unlock

**Files:**
- Modify: `PlazaGameView.swift` (a race branch as the auction's: `alive` = playing players, `status = plazaRaceStatus(round:)`), `PlazaWindowController.swift` (`gameChanged`: the winner's `.party`, a watcher's banner now, a player's in `endRace`; `raceResultBanner`; `openGameMenu` uses `PlazaGameKind.offered(racesUnlocked:)`), `Team/TeamLocalization.swift`, `Sources/PokeTokenBar/PokeTokenBarApp.swift` (`plaza.racesUnlocked = CommandLine.arguments.contains("--race-unlock")` before the `--open-plaza` line), `scripts/plaza-dev.sh` (both instances pass `--race-unlock`; the `race` mode keeps `--race-solo`; a "[장애물 달리기 — 같이]" note), `Tests/PopoverParity/members.txt` (`PlazaWindowController.racesUnlocked | A7 | n/a: a hidden dev launch argument (--race-unlock) of the Mac app; the Windows app has no such argument`)
- Test: `Tests/PokeTokenBarTests/PlazaRaceTeamControllerTests.swift`

**Strings:** `plazaRaceStatus(round:)` → `"장애물 달리기 진행 중 · 2라운드"`. `plazaRaceTieBanner(names:)` → `"🏆 장애물 달리기 공동 1등: 지아 · 민수"`. A single winner uses `plazaGameWinBanner`, and no ranked standing uses `plazaGameOverBanner`.

- [ ] **Step 1: Write the failing tests:**
  - `testWatchersSeeTheRoundInTheRosterLineAndRings`.
  - `testTheResultIsABannerForWatchersAtOnceAndForPlayersWhenTheFinalCloses`.
  - `testTheWinnerGetsThePartyEmote`; `testALeaverIsNeverNamedInATieOrAsTheWinner`.
  - `testAnOrdinaryBuildSeesAnUpdateCardForARace` (`racesUnlocked` false: `plazaGameUpdateNote`, and Y does nothing).
  - `testAnUnlockedBuildOffersTheRaceInTheMenu` (M → the menu's last kind is `.race`).

- [ ] **Step 2: Run** `swift test --filter PlazaRaceTeamControllerTests`. Expected: FAIL. **Step 3: Implement.** **Step 4: Run** **F** (it includes `PopoverParity` and `AppWiring`). Expected: PASS. `bash -n scripts/plaza-dev.sh` exits 0.

- [ ] **Step 5: Inject:** the banner names a leaver; its test fails. Restore.

- [ ] **Step 6: Commit** `feat(team): show the obstacle race to watchers and open it in dev builds`

---

### Task 13: Look at it, then the owner's turn

- [ ] **Step 1: Render offscreen** (`SKRenderer` in a temporary XCTest; Pikachu and two other species from the local sprite cache; not committed) into `.superpowers/sdd/<this plan>/render/`:
  - two runners mid-race at 960×640 and 600×372;
  - eight runners at the start line;
  - a tackle with "퍽!";
  - a throw in flight;
  - a runner overtaken (stars);
  - the round 2 result board with "다음은 점수 두 배";
  - the final board with eight 12-character names at 600×372;
  - a watcher's plaza with the roster line.

  Look at each with the Read tool and fix any overlap or cut text before going on.

- [ ] **Step 2:** Run the filter **F** once more. Expected: PASS.

- [ ] **Step 3: The owner's turn (not a hard stop; stage 4 planning goes on).** Show the renders with `open -g <full paths>` and tell the owner, in Korean:
  1. In the worktree, run `! bash scripts/plaza-dev.sh` in one terminal and `! bash scripts/plaza-dev.sh 2` in another. Instance 1 needs a team and a nickname first; instance 2 copies its team.
  2. In one window, press M, then choose "장애물 달리기 열기". In the other window, press Y. Then press M again in the first window to start at once, or wait 30 s.
  3. Only the window you clicked last takes the keys, so click between windows to move each runner. The other runner stands still and its clock keeps running.
  4. If instance 1 uses the real team's code, teammates online see an "update to join" card during the test. Use a new team in instance 1 to avoid that.

  Ask about: being bumped and blocked, C/V/Space, whether the rank speed bonus can be felt, the HUD, the result screens, and the round length.
