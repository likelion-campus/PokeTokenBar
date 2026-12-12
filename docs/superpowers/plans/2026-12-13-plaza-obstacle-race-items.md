# Obstacle Race, Part 3: Comebacks (Boxes and Items) — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Stage 4 of the spec (§8): the item boxes and the six items of the hidden obstacle race (shield, log roll, sprint, blackout, bomb, swap), with Z to use them. The last round already counts double (stage 3 ruling R1).

**Architecture:** Pure value types hold every rule: the item and its odds, the bag (held item, opened rows, swaps asked), the runner's new states, the rolled logs and bombs as hazards on each PC's own clock, and the item aims and answers. Items travel as new `PlazaRaceSignal.Action` cases in the existing `TeamMessage.race`, and each receiving PC judges its own runner. `PlazaRaceScene` picks items up from the crates it already draws, uses them on Z, and draws rolled logs, bombs, the blackout cover and name tags from pools made with the scene. The controller needs no new code; one task proves the real path end to end.

**Tech Stack:** Swift 6 (SwiftPM), XCTest. Shared sources under `Sources/PokeTokenBar/Team` serve the Mac and Windows.

**Spec:** `docs/superpowers/specs/2026-12-11-plaza-obstacle-race-design.md` (Korean, approved, binding). §3.3, 3.6, 3.9, 4, 5.2, 6, 7, 9, 10 and 12 bind this plan. The stage 3 plan `docs/superpowers/plans/2026-12-12-plaza-obstacle-race-together.md`, its rulings R1–R18 (R18 as amended: a hidden runner reports `away`, does not block and is not targeted) and its ledger rulings still hold.

**Not in this plan:** stage 5 (TEAM.md, captures, the Windows selftest, the menu entry, release). Any item picture beyond spec §7 (see Task 11's owner turn).

**The stage 3 wire note, checked against the code:** `"race"` is in `TeamWire.decode`'s lossy-skip list (`TeamWire.swift:341`), so a stage 3 build skips a frame whose action it cannot decode, and no ordinary build can join before stage 5. This plan keeps the note with two changes (S1): `PlazaRaceRun` gains only `shielded` (nothing reads another runner's held item, and spec §4's run list has none), and a bomb's drop tile rides the existing `tile` field.

## Rulings (where the spec is silent; each is listed for the owner)

- **S1** Wire: new actions `roll`, `bomb`, `blackout`, `swap`, `swapReply` and an optional `targets: [String]?` (blackout only). `tile` is the sender's tile, except for `bomb`, where it is the drop tile. `PlazaRaceRun` gains `shielded: Bool?` and no `item`.
- **S2** While waiting for a swap answer ("hold"), I stand still, immune to everything (course logs and balls included), and report `protected: true` (blink; others skip me as a target, R5). No stars. C, V, Space and Z do nothing while I hold.
- **S3** A swap's target is protected 2 s from the swap (§3.3's rule) and not stunned. The user gets neither.
- **S4** Two runners who swap with each other at once both hold, so neither answers. Both run again after 1 s and keep their items.
- **S5** A swap answer counts only from a runner I asked in this round, and only once. It is taken even while my window is hidden, because it answers my own request (R18 drops everything else). It is ignored after my finish or after the round ends (§4). Pressing Z after the 1 s wait asks again, maybe a new target. If two answers arrive late, both are taken; each move is consistent.
- **S6** Aims on my screen (told tiles; ties go to the smaller member id):
  - Swap: the nearest unfinished, non-away rival strictly ahead. The item is kept when there is none, when only finished runners are ahead, or when that rival is protected or shielded.
  - Bomb: the frontmost unfinished, non-away rival strictly ahead, at its told tile. Kept when there is none.
  - Blackout: every unfinished, non-away, unprotected, unshielded rival strictly ahead. Kept when there is none.
- **S7** My own rolled log and bomb never hit me (§3.6: "남이 쓴 아이템").
- **S8** The rolled log is three columns centred on my column, shifted inside the lane. Its top starts on the row below my tile. It rolls over every obstacle (as course logs do) and stops after 12 rows or at the course's last row.
- **S9** A bomb reaches a 5×5 square (Chebyshev distance ≤ 2) around its tile, judged at the explosion. A hit stops the runner 1.5 s and protects it 2 s (§3.3). There is no knock, and the bomb does not block. At the explosion the bomb shows "펑!" for 0.4 s.
- **S10** Sprint: a land step takes 0.12 s, with no rank bonus on top. Swimming, plunging, ice and knocks keep their times.
- **S11** Blackout: a clear 7×7-tile square centred on my tile. The rest of the 18×11 view lies under flat black at 0.9 opacity, above names and bubbles but below the HUD, so the progress bar stays readable. There is no fade. My finish ends it. A protection or shield that starts during it does not end it.
- **S12** Where I stand for the odds (§3.6), with rank as in R3 (finished runners count ahead; away runners count):
  - First: nobody is ahead and someone is behind.
  - Last: nobody is behind and someone is ahead.
  - All on one row: the upper middle.
  - Otherwise, with `a` runners ahead of `n`, the upper middle when 2a ≤ n − 1 (the exact middle place goes upper).
- **S13** Boxes and items exist only in team mode. Solo runs keep the crates as decoration.
- **S14** A box opens when my body tile is on it, during a knock or slide too. The item's name shows over my head for 1 s. While I hold an item a box does nothing and its row stays unopened. An opened row's crates are drawn at 35 %.
- **S15** Z works from the start to my finish, in water too. It does nothing while I am stunned, holding or hidden, or while a board shows.
- **S16** A shielded runner shows "방패" over its head: mine from my runner, a rival's from its run. Protection keeps the blink.
- **S17** Rolls and bombs received while my window is hidden are dropped. Those already on my course stay and are judged from the reshow, as course hazards are.
- **S18** At most 16 rolled logs and 16 bombs live on one screen (the honest most is one of each per runner, 8). A 17th replaces the oldest, value and sprite.
- **S19** Review m2: in a round board, a seat with an earlier mark but none this round gets "<이름> 기록 없음 · 합 N" (not "나감": R11 lets a briefly unheard seat come back).
- **S20** The item dice: the scene draws 0..<100 through a replaceable `drawRoll` (default `Int.random(in: 0..<100)`). Only my PC decides my box, so nothing needs to agree across PCs.
- **S21** The key hint is one pill: "C 밀치기 · V 던지기 · 스페이스 앞지르기 · Z 아이템". Its last part becomes "Z <item name>" while I hold one, and the pill shrinks to fit between the progress bar and the right edge.
- **S22** Stage 3 Minor T3 (a pending plunge drops a push and leaves `knockLeft` set): unreachable in the race, because nothing in `Race/` calls `walker.plunge`. No guard. The reachable sibling, a late swap answer that moves me mid-knock, clears the knock (Task 2).

## Global Constraints

- Work only in the worktree `.worktrees/race-design` on the new branch `feat/plaza-race-items`, stacked on `feat/plaza-race-together` (PR #432); rebase onto `main` once #432 merges. Never the main checkout; never bare `git stash`. Every `gh` call passes `--repo likelion-campus/PokeTokenBar`.
- Commits in English Conventional Commits, each ending with `Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>` (implementers).
- Swift 6, SwiftPM, XCTest. Shared sources under `Sources/PokeTokenBar/Team` import only `Foundation`/`Observation`, have no body-level `#if os`, and draw only through `PlazaStage`/`PlazaNode`/`PlazaSprite` (`SharedSourcesScanTests`). Mac-only test files are listed in `Tests/PokeTokenBarTests/mac-only.txt`.
- Hangul literals only in `Sources/PokeTokenBar/Team/TeamLocalization.swift` (`TeamLocalizationTests`).
- `@MainActor` test methods are `async`. A test that builds `PlazaScene(` calls `pinPlazaClock(scene)`. Shared tests compare rectangles only with `PlazaTestGeometry`. Every `func test…` sits inside its `XCTestCase` class.
- No `default:` in a `switch` over tiles, floors, `PlazaGameKind`, `TeamMessage`, `PlazaRaceSignal.Action`, `PlazaRacePhase`, `PlazaRaceItem`, `PlazaRaceItem.Place` or `PlazaRaceHazards.Hit`.
- A new member that `PokeTokenBarApp.swift` reads or calls gets a row in `Tests/PopoverParity/members.txt` (none is expected).
- Peer input is untrusted. Every received field is range-checked: the stage 3 bounds, plus `targets` with 1…`maxPlayers − 1` ids, each 1…`TeamWire.maxFieldBytes` bytes. A bad signal is dropped whole. A list naming a member is a claim: a blackout acts only on my own id, and a swap answer counts only from a runner I asked.
- Two judging rules: never re-measure another PC's screen beyond the stated slack, and never compare timestamps from different PCs. Rolls, bombs and blackouts run from receipt on the receiver's own clock. Clock skew of ±45 s changes no result.
- Course generation and every stage 1–3 number stay unchanged. The pinned course hashes must not move. Stage 3 tests pass unedited, except those a task names.
- Idle cost with no race is today's. No node is made per frame or per received signal. Rolled logs and bombs use fixed pools (`PlazaRaceDrops.most` each), the blackout uses four sprites, and each runner gets one tag sprite, all made with the scene or the rival.
- Art: the bomb uses the `plaza-bomb.png` frames (`PlazaActor.bombTextures`), the rolled log uses `art.log`, and every other item is text: its name, "방패" over a shielded runner, and "펑!". Any other picture is rendered as candidates in one image for the owner to pick, never chosen.
- `race` stays hidden: `PlazaGameKind.offered(racesUnlocked:)` and `joinableKind` are unchanged.
- Never launch the app or open a window in tests or checks. Pictures are offscreen `SKRenderer` renders in a temporary XCTest, saved under `.superpowers/sdd/2026-12-13-plaza-obstacle-race-items/render/` and not committed.
- One `swift build`/`swift test` at a time. Before a task is done, run the filter **F** = `swift test --filter 'PlazaRace|PlazaGame|PlazaAuction|PlazaChip|PlazaBerry|PlazaDraw|PlazaSnowball|PlazaPullUnder|PlazaDrag|PlazaTackle|PlazaHUDMenus|PlazaWindow|PlazaScene|TeamWire|TeamSession|TeamHostile|TeamRuntime|TeamTransport|SpriteKit|Mirror|Sweep|TeamLocalization|ScanTests|GuardTests|GateTests|TestIsolationTests|WindowsScanRootPathTests|UsageEnvironment|SharedSources|PopoverParity|ToolLaunchArgument|AppWiring'` (it already matches the new `PlazaRaceItemsTests`). The release gate is the one full run.
- No `Platform/Windows/**` file changes. Before merge, the controller dispatches one Windows run on the final head, because shared-code PRs get none by default.
- **TDD is literal.** Each task writes its tests first, runs them, and pastes the failing lines (the compile error or the assertion) into the task report as RED evidence before writing code. A test that passes before its code exists tests the wrong thing; rewrite it. Task 10 is tests only and says how it replaces RED.
- Every new guard gets one injected fault (named in its task) that makes its test fail, then is restored.

## Review Focus

1. **A swap answer arrives after the 1 s wait: while I am knocked, hidden, or holding again for a second Z.** I move exactly once per answer, the item is spent once, and nobody is left moved alone. Task 5: `testALateAnswerIsStillTakenAndSpendsTheItem`, `testAnAnswerIsTakenOnceOnly`. Task 2: `testAMoveDuringAKnockEndsTheKnockAndKeepsTheStun`. Task 9: `testALateAnswerIsTakenEvenWhileMyWindowIsHidden`.
2. **Two runners swap with each other in the same instant (lag makes each think the other is ahead).** Both stay, both keep their items, and neither stands still past 1 s. Task 5: `testTwoRunnersSwappingWithEachOtherAtOnceBothStayAndKeepTheirItems`. Task 9: `testTwoScenesSwappingAtOnceBothStayAndKeepTheirItems`.
3. **A round ends (or I finish) while I hold an item, wait on a swap, sit in a blackout, or a roll or bomb is on my course.** The next round's scene starts clean, and a last-round answer moves nobody. Task 10: `testAHeldItemAndItsEffectsAreGoneInTheNextRound`, `testASwapAnswerFromTheLastRoundIsDropped`. Task 9: `testMyFinishEndsTheBlackout`.
4. **One peer floods bombs, rolls and blackouts at the rate limit.** No node per signal, memory bounded, and honest drops still land. Task 8: `testDropsMakeNoNodesAndKeepTheNewestSixteen`, `testTheHonestMostDropsAllLand`. Task 4: `testAnAbsurdItemSignalIsDropped`.
5. **The longest item hint ("Z 통나무 굴리기") with eight runners in the 600×372 window, and the longer rules line on the invitation card.** Nothing overlaps or is cut. Task 7: `testTheLongestItemHintFitsTheSmallestWindow`. Task 6: the `PlazaHUDMenusTests` loops now include `.race`.

## File Structure

| File (under `Sources/PokeTokenBar/Team/Plaza/` unless noted) | Holds |
|---|---|
| `Race/PlazaRaceItems.swift` (new) | `PlazaRaceItem`, places and odds, `PlazaRaceBag`, `PlazaRaceCourse.isBox`, `PlazaRaceItems` (aims, blackout, swap answer and take) |
| `Race/PlazaRaceField.swift` (modify) | `behind(row:)`, `Rival.shielded`, shielded rivals are not targets |
| `Race/PlazaRaceRunner.swift` (modify) | shield, sprint, hold, being moved, the bomb's stop, `isImmune`, `advance(drops:)` |
| `Race/PlazaRaceHazards.swift` (modify) | `Roll`, `Bomb`, `Drops`, `Hit.bomb`, `hit(…, drops:)` |
| `Race/PlazaRaceMoves.swift` (modify) | the new actions, `targets`, `accepted`, `receive`/`land` refuse an immune runner |
| `Race/PlazaRaceGame.swift` (modify) | `PlazaRaceRun.shielded` |
| `Race/PlazaRaceBoard.swift` (modify) | m2's neutral line, `isFinal` |
| `Race/PlazaRaceDrops.swift` (new) | rolled logs and bombs on my screen: values and sprite pools |
| `Race/PlazaRaceRivals.swift` (modify) | the tag sprite in `PlazaRaceEffects`, the shield label on rivals |
| `Race/PlazaRaceHUD.swift` (modify) | the hint's `maxWidth` |
| `Race/PlazaRaceScene.swift` (modify) | the bag, boxes, Z, drops, the blackout cover, swap answers |
| `PlazaActor.swift` (modify) | `bombTextures` loses `private` |
| `Team/TeamLocalization.swift` (modify) | item names, hint, rules line, "펑!", m2's line |

Coordinates as in parts 1 and 2: course `TilePoint`s, `x` 0…13, `y` 0 at the finish. Race times are `Int` ms from my own run start. "Told" is a rival's last reported tile; "drawn" is where my screen draws it.

---

### Task 1: Items, places, odds and boxes

**Files:**
- Create: `Race/PlazaRaceItems.swift`
- Modify: `Race/PlazaRaceField.swift` (`behind(row:)`)
- Test: `Tests/PokeTokenBarTests/PlazaRaceItemsTests.swift` (new), `Tests/PokeTokenBarTests/PlazaRaceFieldTests.swift`

**Interfaces — Produces:**

```swift
enum PlazaRaceItem: CaseIterable, Sendable { case shield, roll, sprint, blackout, bomb, swap }
extension PlazaRaceItem {
    enum Place: Equatable, Sendable { case first, upperMiddle, lowerMiddle, last }
    /// Percent of each item, in `allCases` order (spec §3.6).
    static func odds(_ place: Place) -> [Int]
    /// S12. `row`: my tile's row.
    static func place(row: Int, field: PlazaRaceField) -> Place
    /// `roll` in 0..<100 walks the running sum of `odds(place)`.
    static func draw(_ place: Place, roll: Int) -> PlazaRaceItem
}
struct PlazaRaceBag: Equatable, Sendable {   // my items in one round (a new scene, a new bag)
    var held: PlazaRaceItem?
    private(set) var opened: Set<Int> = []   // box rows (course rows) I took an item from
    var asked: Set<String> = []              // runners my swap went to that have not answered
    /// On a box of a row not opened while nothing is held: opens the row, holds `pick()` and returns it. Otherwise nil, nothing changes.
    mutating func step(on tile: TilePoint, course: PlazaRaceCourse, pick: () -> PlazaRaceItem) -> PlazaRaceItem?
}
extension PlazaRaceCourse { func isBox(_ t: TilePoint) -> Bool }   // boxRows.contains(t.y) && PlazaRace.boxColumns.contains(t.x)
extension PlazaRaceField { func behind(row: Int) -> Int }          // unfinished rivals on a larger row
```

The odds table, in `allCases` order `[shield, roll, sprint, blackout, bomb, swap]`: first `[50, 50, 0, 0, 0, 0]`, upperMiddle `[0, 30, 40, 30, 0, 0]`, lowerMiddle `[0, 0, 40, 30, 30, 0]`, last `[0, 0, 30, 0, 30, 40]`.

- [ ] **Step 1: Write the failing tests** in `PlazaRaceItemsTests`. Let `field(rows…)` build rivals at x 0 on those told rows:
  - `testTheOddsAreTheSpecsTable`: for each place, counting `draw(place, roll:)` over 0..<100 gives exactly the table, and every row sums to 100.
  - `testFirstUpperLowerAndLast`: rivals on rows 30, 40, 50. Me on 20 → `.first`; 35 → `.upperMiddle`; 45 → `.lowerMiddle`; 60 → `.last`.
  - `testTheExactMiddlePlaceIsTheUpperHalf`: three runners (rivals 30, 50; me 40) → upper. Five runners: two ahead → upper, three ahead → lower.
  - `testEightRunnersSplitThreeAndThree`: one to three ahead → upper; four to six → lower.
  - `testRunnersOnOneRowShareAPlace`: rivals 30, 50, 50 and me 50 → `.last`; rivals 30, 30, 50 and me 30 → `.first`.
  - `testEveryoneOnOneRowIsTheUpperMiddle`: rivals 40, 40, me 40 → upper; two runners level → upper.
  - `testTwoRunnersAreFirstOrLast`: rival 30, me 40 → last; me 20 → first.
  - `testAFinishedRivalCountsAhead`: one finished rival, me on 40 → `.last`.
  - `testOnlyBoxTilesAreBoxes`: every `(boxColumns[i], boxRows[j])` of `make(seed: 7, round: 1)` is a box. Its neighbours `(2, boxRows[0])`, `(1, boxRows[0] ± 1)`, the last band's middle row and the start row are not.
  - `testABoxGivesOneItemARow`: step on `(1, boxRows[0])` → the item, `held` set, row opened. Clear `held`; `(3, boxRows[0])` → nil. `(5, boxRows[1])` → an item.
  - `testABoxDoesNothingWhileIHoldAnItem`: holding, step on a box → nil, `opened` unchanged, `pick` never called. After `held = nil` the same box gives an item.
  - In `PlazaRaceFieldTests`: `testBehindCountsRunningRivalsOnLargerRows` (finished rivals never count).

- [ ] **Step 2: Run** `swift test --filter 'PlazaRaceItemsTests|PlazaRaceFieldTests'`. Expected: FAIL to compile. Paste the first errors into the report (RED).

- [ ] **Step 3: Implement.**

- [ ] **Step 4: Run** the Step 2 filter, then `'PlazaRaceCourseTests'`. Expected: PASS; the pinned course hashes are unchanged.

- [ ] **Step 5: Inject two faults, one at a time:** `draw` walks the table from the end; `place` uses `2a < n − 1`. Each makes a test fail. Restore.

- [ ] **Step 6: Commit** `feat(team): add the obstacle race's items, their odds by place and the boxes`

---

### Task 2: The runner: shield, sprint, hold, being moved, the bomb's stop

**Files:**
- Modify: `Race/PlazaRaceRunner.swift`
- Test: `Tests/PokeTokenBarTests/PlazaRaceRunnerTests.swift`

**Interfaces — Produces:**

```swift
extension PlazaRace {
    static let shieldTime = 5000, sprintTime = 3000, swapWait = 1000, bombStun = 1500   // ms
    static let sprintStep = 0.12                                                          // seconds a land tile
}
// PlazaRaceRunner
mutating func shield(at ms: Int)            // immune to logs, balls, bombs and teammates for shieldTime; water and pits still take me
mutating func sprint(at ms: Int)            // S10, for sprintTime
mutating func hold(at ms: Int)              // S2: still and immune for swapWait or until `moved`; held keys walk on afterwards (as after a stun); not stunned
mutating func moved(to t: TilePoint, protected: Bool, at ms: Int)   // stands on t, facing kept; ends a hold and any knock or slide under way; a stun runs on; `protected`: protection from ms (S3)
mutating func stopped(for stun: Int, at ms: Int)                    // stunned `stun`, protected `protection` from ms, no knock
func isShielded(at ms: Int) -> Bool
func isHolding(at ms: Int) -> Bool
func isImmune(at ms: Int) -> Bool           // protected, shielded or holding
```

How it works:
- The hazard window's floor in `advance` becomes `immuneUntil − 1` (the latest of protection, shield and hold) in place of `protectedUntil − 1`.
- The stun split in `advance` and `resume` treat a hold like a stun: input stays cleared until whichever ends later.
- `moved` rebuilds the walker as `overtaken` does, and clears `knockLeft`, `passThrough`, `stepsOntoIce` and the hold.
- Every method does nothing once the runner has finished.

- [ ] **Step 1: Write the failing tests** (16 ms frames, with the file's existing course helpers):
  - `testAShieldLetsLogsAndBallsPassForFiveSecondsButNotWater`: `shield(at: 1000)`. A log wave crossing my tile inside 1000..<6000 does not knock me; one after 6000 does. Walking into water while shielded swims.
  - `testAShieldIsNotProtection`: while shielded, `isProtected` is false and `isImmune` true; `isShielded(at: 5999)` is true and `isShielded(at: 6000)` false.
  - `testASprintTakesPointTwelveSecondsALandTileForThreeSeconds`: from `sprint(at: 0)` a grass step takes 120 ms, also with `speedUp: 1.15`; after 3000 ms it takes 200 ms again. A swim step during the sprint still takes 330 ms.
  - `testAHoldStandsStillAndImmuneForOneSecondWithoutStars`: up held, `hold(at: 1000)`. The tile is fixed from the end of the step under way until 2000. `isStunned` is false, `isImmune` true, and a log crossing at 1500 does not knock. After 2000 the held key walks on.
  - `testAMoveEndsAHoldAndPutsMeOnTheTile`: `hold(at: 1000)`, then `moved(to: t, protected: false, at: 1300)` → tile `t`, `isHolding(at: 1300)` false, and the held key walks on from `t`.
  - `testAMovedTargetIsProtectedTwoSecondsAndNotStunned`: `moved(to:, protected: true, at: 1000)` → protected at 2999, not at 3000; never stunned.
  - `testAMoveDuringAKnockEndsTheKnockAndKeepsTheStun` (S22, Review Focus 1): `bumped(.down, tiles: 3, stun: 1000, at: 1000)`, then `moved(to: t, protected: false, at: 1030)`. 500 ms later the tile is still `t`, and the runner is stunned until 2000.
  - `testABombStopStunsAndProtectsWithoutAKnock`: `stopped(for: 1500, at: 3000)` → same tile; stunned at 4499 and not at 4500; protected until 5000.
  - `testNoItemMovesAFinishedRunner`: after the finish, `moved`, `stopped` and `hold` change nothing.

- [ ] **Step 2: Run** `swift test --filter PlazaRaceRunnerTests`. Expected: FAIL to compile. Record RED.

- [ ] **Step 3: Reachability check (S22).** `grep -n "plunge(" Sources/PokeTokenBar/Team/Plaza/Race/` should print nothing. Note the result in the report; it is why no guard for the dropped-push case is added.

- [ ] **Step 4: Implement.** **Step 5: Run** it. Expected: PASS, with no existing runner test edited.

- [ ] **Step 6: Inject two faults, one at a time:** keep the hazard floor at `protectedUntil − 1` (the shield test fails); leave the hold set in `moved` (the move test fails). Restore.

- [ ] **Step 7: Commit** `feat(team): give the race runner a shield, a sprint, a swap's hold and a bomb's stop`

---

### Task 3: Rolled logs and bombs on the course

**Files:**
- Modify: `Race/PlazaRaceHazards.swift`, `Race/PlazaRaceRunner.swift` (`advance(…, drops:)`)
- Test: `Tests/PokeTokenBarTests/PlazaRaceHazardsTests.swift`, `Tests/PokeTokenBarTests/PlazaRaceRunnerTests.swift`

**Interfaces:**
- Consumes: Task 2 (`stopped`, `bombStun`, `isImmune`).
- Produces:

```swift
extension PlazaRace { static let rollSpeed = 6.0, rollRows = 12, bombFuse = 2000, bombReach = 2 }   // tiles a second, rows, ms, tiles (Chebyshev)
extension PlazaRaceHazards {
    struct Roll: Equatable, Sendable { var start: Int; var row: Int; var columns: ClosedRange<Int> }   // its top is on `row` at `start` (my ms)
    struct Bomb: Equatable, Sendable { var start: Int; var tile: TilePoint }                          // explodes at start + bombFuse
    struct Drops: Equatable, Sendable { var rolls: [Roll] = []; var bombs: [Bomb] = [] }
    static func roll(from tile: TilePoint, at ms: Int) -> Roll         // S8: row tile.y + 1, three columns centred on tile.x inside the lane
    static func rollY(_ r: Roll, at ms: Int, rows: Int) -> Double?     // its top in rows; nil before start, from row + rollRows on, or past `rows`
    // Hit gains `case bomb`. hit(_:tile:from:to:drops: Drops = .init()) checks after the course logs: rolls (→ .log), then balls, then bombs
    // (→ .bomb when the explosion falls in the window and the tile is within bombReach).
}
// PlazaRaceRunner.advance gains `drops: PlazaRaceHazards.Drops = .init()` (others' drops; mine are never passed, S7). `.bomb` → stopped(for: bombStun).
```

A rolled log occupies a row as a course log does, through the file's `ageSpan`, at `rollSpeed`, as a single wave starting at `start`.

- [ ] **Step 1: Write the failing tests** in `PlazaRaceHazardsTests`:
  - `testARollStartsOnTheRowBehindMeThreeWideInsideTheLane`: from (6, 40) → row 41, columns 5…7; from (0, 40) → 0…2; from (13, 40) → 11…13.
  - `testARollRunsSixTilesASecondForTwelveRows`: a roll from (6, 40) started at 1000. `rollY` is 41.0 at 1000, 44.0 at 1500, non-nil at 2999, and nil at 3000 and at 999. A roll from (6, 90) started at 1000 on a 94-row course is nil from 1500.
  - `testARolledLogHitsATileWhenItCrossesIt`: tile (6, 45) with that roll. Window (1600, 1666] → nil; (1666, 1700] → `.log`; (1833, 1900] → nil. Tile (9, 45) and tile (6, 53) → never.
  - `testASlowFrameLetsNoRolledLogThrough`: one window (0, 5000] on (6, 45) → `.log`.
  - `testABombStopsWithinTwoTilesOnlyAtItsExplosion`: a bomb at (6, 30) started at 1000. (8, 32) in (2990, 3000] → `.bomb`; (9, 30) and (6, 33) → nil; (2000, 2999] and (3000, 3500] → nil.
  - In `PlazaRaceRunnerTests`: `testARolledLogKnocksMeThreeDownAndStopsMeLikeACourseLog` (advance with drops: 3 rows down, stunned `logStun`, protected), and `testABombStopsMeAndSparesAShieldedRunner`.
  - Every existing hazard and runner test runs unedited (the default `drops` changes nothing).

- [ ] **Step 2: Run** `swift test --filter 'PlazaRaceHazardsTests|PlazaRaceRunnerTests'`. Expected: FAIL to compile. Record RED.

- [ ] **Step 3: Implement.** **Step 4: Run** it. Expected: PASS.

- [ ] **Step 5: Inject two faults, one at a time:** a rolled log hits at `start` whatever its row; the bomb uses Manhattan distance (the (8, 32) case fails). Restore.

- [ ] **Step 6: Commit** `feat(team): roll logs and drop bombs on the race course on each PC's own clock`

---

### Task 4: The wire carries items

**Files:**
- Modify: `Race/PlazaRaceMoves.swift` (`Action`, `targets`, `accepted`), `Race/PlazaRaceGame.swift` (`PlazaRaceRun.shielded`), `Race/PlazaRaceField.swift` (`Rival.shielded`; `targets` skip shielded rivals), `Race/PlazaRaceRivals.swift` (`field` maps `run?.shielded`), `Race/PlazaRaceScene.swift` (the new cases as no-ops in `receive`'s switch; Tasks 8–9 fill them)
- Test: `PlazaRaceMovesTests.swift`, `PlazaRaceFieldTests.swift`, `PlazaRaceGameTests.swift`, `TeamWireTests.swift`, `TeamHostilePeerTests.swift`

**Interfaces — Produces:**

```swift
// PlazaRaceSignal.Action gains: case roll, bomb, blackout, swap, swapReply   (raw values the same words)
// PlazaRaceSignal gains `var targets: [String]? = nil` as its LAST stored property (existing memberwise calls compile unchanged).
//   `tile`: the sender's tile; for `bomb`, the tile it drops on (S1).
// accepted: when present, `target` is 1…maxFieldBytes bytes, `targets` has 1…maxPlayers − 1 ids of 1…maxFieldBytes bytes, `tiles` is in pushTileRange.
//   tackle, pull, hit need target, direction and tiles; overtake, swap, swapReply need target; blackout needs targets; roll and bomb need nothing more.
// PlazaRaceRun gains `var shielded: Bool? = nil` after `finishMs` (left out when false).
// PlazaRaceField.Rival gains `var shielded = false` as its LAST stored property.
```

- [ ] **Step 1: Write the failing tests:**
  - Moves: `testAnItemSignalNeedsWhatItsActionNeeds`. Accepted: roll and bomb with no target; blackout with 1 and with 7 targets; swap and swapReply with a target. Refused: blackout without targets, with `[]`, with 8 ids, with an empty id or a 65-byte id; swap or swapReply without a target; a roll with `tiles: 4`.
  - Moves (stage 3 deferral T4): `testAFinishedOrAwayRivalAheadDoesNotStopAnOvertake` (R4, R18: a target beside me, that rival on the tile ahead → a signal), and `testARivalToldOrDrawnOnTheTileAheadStopsAnOvertake` (told ahead and drawn elsewhere → nil; drawn ahead and told elsewhere → nil).
  - Field: `testShieldedRivalsAreNotTargets` (they still block and still count in rank).
  - Game: `testAShieldedRunRoundTripsAndAnOlderRunHasNone` (`shielded` left out when nil; JSON without the key decodes to nil).
  - Wire: `testWireRawValuesArePinned` now pins `["tackle", "pull", "hit", "overtake", "roll", "bomb", "blackout", "swap", "swapReply"]`. `testAnUnreadableRaceSignalIsSkippedAndTheLinkStays` uses action `"teleport"`, because `"swap"` is now known. Both edits are named here. Add `testARaceSignalWithTargetsRoundTrips`.
  - Hostile: `testAnAbsurdItemSignalIsDropped`. Each refused shape above, sent through the session, never reaches `onRace`, and an honest blackout after them does.

- [ ] **Step 2: Run** `swift test --filter 'PlazaRaceMovesTests|PlazaRaceFieldTests|PlazaRaceGameTests|TeamWireTests|TeamHostilePeerTests'`. Expected: FAIL. Record RED.

- [ ] **Step 3: Implement.** The scene's `receive` keeps its behaviour for the four moves. Its `let target = signal.target` guard is left to Task 8. **Step 4: Run** it, then **F**. Expected: PASS.

- [ ] **Step 5: Inject:** drop the `targets` count check; the 8-id case fails. Restore.

- [ ] **Step 6: Commit** `feat(team): carry the obstacle race's item signals and shield on the wire`

---

### Task 5: Items across PCs: aims, blackout and the swap handshake

**Files:**
- Modify: `Race/PlazaRaceItems.swift`, `Race/PlazaRaceMoves.swift` (`receive` and `land` guard on `!runner.isImmune(at:)` in place of `!runner.isProtected(at:)`; the item actions return nil from `receive`)
- Test: `Tests/PokeTokenBarTests/PlazaRaceItemsTests.swift`, `Tests/PokeTokenBarTests/PlazaRaceMovesTests.swift`

**Interfaces:**
- Consumes: Tasks 1–4.
- Produces:

```swift
extension PlazaRace { static let blackoutTime = 3000, blackoutReach = 3 }   // ms; tiles around my tile that stay clear
enum PlazaRaceItems {
    enum Use: Equatable { case now, send(PlazaRaceSignal), keep }   // now: shield or sprint, on me alone
    /// What Z does with `item` on my screen. `me`: my tile (`runner.tile`). Aims as S6; a roll sends `me`.
    static func use(_ item: PlazaRaceItem, game: String, round: Int, me: TilePoint, field: PlazaRaceField) -> Use
    /// A teammate's blackout darkens me when it names `me`, I have started and not finished, and I am not immune.
    static func darkens(_ s: PlazaRaceSignal, me: String, runner: PlazaRaceRunner, ms: Int) -> Bool
    /// A swap aimed at me, when I can (started, not finished, not immune; a hold counts): the answer (swapReply to `sender`, my tile
    /// before moving), and I am moved to `s.tile` with protection (S3). nil: I cannot, and nothing changes.
    static func answer(_ s: PlazaRaceSignal, from sender: String, by runner: inout PlazaRaceRunner, ms: Int) -> PlazaRaceSignal?
    /// An answer to my swap, taken when `sender` is in `bag.asked` and I have not finished: `sender` leaves `asked`, I am moved to
    /// `s.tile` without protection, and a held swap is spent. False: ignored, nothing changes.
    static func take(_ s: PlazaRaceSignal, from sender: String, by runner: inout PlazaRaceRunner, bag: inout PlazaRaceBag, ms: Int) -> Bool
}
```

- [ ] **Step 1: Write the failing tests** in `PlazaRaceItemsTests`. The harness `PC { id; runner; bag; seen: [String: (tile, flags)] }` exchanges signals through a queue with a delivery ms per message, so lag is explicit. Each PC advances its runner on its own ms.
  - Aims:
    - `testShieldAndSprintActOnMeAlone` (`.now`).
    - `testARollGoesFromMyTile`.
    - `testASwapAimsAtTheNextRunnerAheadAndIsKeptWhenThatOneFinishedIsProtectedOrShielded`. Rivals on rows 30 and 35, me on 40: the target is the one on 35. Only finished rivals ahead → `.keep`. The 35 one protected or shielded → `.keep` (not passed to the 30 one). Two on 35 → the smaller id.
    - `testTheBombFallsOnTheFrontRunnerStillRunningAndIsKeptWhenILead`. The tile is the front unfinished rival's told tile; a finished front runner is skipped; nobody ahead → `.keep`.
    - `testABlackoutNamesEveryRunnerAheadThatCanBeDarkened`. Protected, shielded, away, finished and level rivals are left out; none left → `.keep`.
  - Being hit:
    - `testAShieldProtectionOrHoldBlocksEveryTeammatesMove`: tackle, pull, overtake and a landing hit on a shielded or holding runner → nil.
    - `testABlackoutDarkensOnlyANamedRunnerThatCanBeDarkened`.
  - Swap (spec §9, every case):
    - `testASwapAnsweredInTimeTradesTilesAndSpendsTheItem`: A (5, 50) holds a swap, B (8, 40). A uses it and holds; B gets it 30 ms later → B on (5, 50), protected, answer tile (8, 40). A gets the answer at 60 → A on (8, 40), `held == nil`, not holding.
    - `testAnUnansweredSwapLetsMeRunAfterOneSecondAndKeepsTheItem`: B protected, no answer. At 1000 A's held key walks; `held == .swap`.
    - `testALateAnswerIsStillTakenAndSpendsTheItem` (Review Focus 1): the answer is delivered at 1200 → A moves to B's old tile, item spent.
    - `testAnAnswerAfterIFinishedIsIgnored`.
    - `testATargetThatFinishedOrLeftBeforeAnsweringLeavesBothInPlace`: B finished → no answer; "left" → never delivered. A keeps the item.
    - `testATargetThatAnswersAndThenLeavesStillMovesMe`.
    - `testTwoRunnersSwappingWithEachOtherAtOnceBothStayAndKeepTheirItems` (Review Focus 2, S4): A→B and B→A at the same ms → no answers, both tiles unchanged, both `held == .swap`, both walk at 1000.
    - `testAnAnswerFromSomeoneINeverAskedIsIgnored`.
    - `testAnAnswerIsTakenOnceOnly`: a duplicate answer from B moves A once.
  - Drops across PCs:
    - `testARolledLogFromATeammateKnocksOnlyTheRunnersItCrossesOnTheirOwnClocks`: two receivers get the roll at different ms; the one under the log is knocked when it reaches it on its own clock; the one beside the columns is not.
    - `testABombStopsThoseWithinTwoTilesButTheShieldedAndTheLeaderCanRunAway`.

- [ ] **Step 2: Run** `swift test --filter 'PlazaRaceItemsTests|PlazaRaceMovesTests'`. Expected: FAIL. Record RED.

- [ ] **Step 3: Implement.** **Step 4: Run** it. Expected: PASS, with every stage 3 moves test unedited.

- [ ] **Step 5: Inject two faults, one at a time:** `answer` ignores the hold (the mutual-swap test fails); `take` skips the `asked` check (the never-asked test fails). Restore.

- [ ] **Step 6: Commit** `feat(team): aim the race's items and trade places in a two-message swap`

---

### Task 6: Words: item names, the rules line and the boards

**Files:**
- Modify: `Team/TeamLocalization.swift`, `Race/PlazaRaceBoard.swift`, `Race/PlazaRaceScene.swift` (`finalBoardShown` and `teamTexts` read `board.isFinal`)
- Test: `PlazaRaceBoardTests.swift`, `PlazaRaceSceneTests.swift`, `PlazaHUDMenusTests.swift`, `TeamLocalizationTests.swift`; a comment in `PlazaRaceEngineTests.swift`

**Interfaces — Produces:**

```swift
// PlazaRaceBoard gains `var isFinal = false` as its LAST stored property; `final(…)` sets it. Stage 3 deferral T9: no string compare.
// TeamLocalization
func plazaRaceItemName(_ item: PlazaRaceItem) -> String   // no default
func plazaRaceItemHint(_ name: String) -> String
var plazaRaceBoom: String
func plazaRaceResultMissing(name: String, total: Int) -> String
```

| Name | Text |
|---|---|
| `plazaRaceItemName` | `방패`, `통나무 굴리기`, `질주`, `깜깜이`, `폭탄`, `자리 바꾸기` |
| `plazaRaceTeamHint` (changed, R16 undone) | `"C 밀치기 · V 던지기 · 스페이스 앞지르기 · Z 아이템"` |
| `plazaRaceItemHint(_:)` | `"C 밀치기 · V 던지기 · 스페이스 앞지르기 · Z \(name)"` |
| `plazaGameRules(.race)[1]` (spec §3.9) | `"C 밀치기 · V 던지기 · 스페이스 앞지르기 · Z 아이템"` |
| `plazaRaceBoom` | `"펑!"` |
| `plazaRaceResultMissing(name:total:)` (S19) | `"민수 기록 없음 · 합 4"` |

- [ ] **Step 1: Write the failing tests:**
  - Localization: `testRaceItemStrings` (every name, both hints, the rules line exactly as §3.9).
  - Board: `testASeatWithAnEarlierMarkButNoneThisRoundGetsANeutralLine` (review m2). Three seats, all marked in round 1, seat 2 nil in round 2 → round 2's lines are the two ranked rows, then `"다 기록 없음 · 합 1"`. A seat never marked is not listed. A seat in `left` gets "나감" and not this line.
  - Board: `testOnlyTheFinalBoardIsFinal`.
  - Scene: `testARoundBoardWithTheCloseHintAsItsFootDoesNotClose`. Space with that board does nothing. This proves the flag, not the string.
  - Menus: in `testTheGameMenuWithFiveGamesFitsTheSmallestWindow` and `testTheInvitationOfEveryGameFitsTheSmallestWindow`, iterate `PlazaGameKind.allCases`. The menu is built as `PlazaGameMenu(kinds: PlazaGameKind.offered(racesUnlocked: true))`, its row assertion uses that list, and the card's engine gets `racesUnlocked = true`. These loop edits are named here. The longer rules line must stay whole.
  - Engine (stage 3 deferral T2-1, comment only): at the skew test's `["a": 44, "b": -45]` line, say that two PCs 90 s apart exceed `PlazaGame.clockSlack` (60 s) for every game, so the test keeps them 89 s apart.

- [ ] **Step 2: Run** `swift test --filter 'PlazaRaceBoardTests|PlazaRaceSceneTests|PlazaHUDMenus|TeamLocalization'`. Expected: FAIL. Record RED.

- [ ] **Step 3: Implement.** In `round`, the neutral line goes after the ranked rows and before the leavers. If an existing board assertion breaks, it pinned the silent omission: update only that line and name it in the report. **Step 4: Run** it, then **F**. Expected: PASS.

- [ ] **Step 5: Inject:** `finalBoardShown` compares the foot again; the new scene test fails. Restore.

- [ ] **Step 6: Commit** `feat(team): name the race's items, restore Z in its rules and mark seats with no mark`

---

### Task 7: The scene: boxes, pick-up, Z, the shield and the hint

**Files:**
- Modify: `Race/PlazaRaceScene.swift`, `Race/PlazaRaceRivals.swift` (`PlazaRaceEffects.tag`, the shield label on rivals), `Race/PlazaRaceHUD.swift` (the hint gets `maxWidth`)
- Test: `Tests/PokeTokenBarTests/PlazaRaceSceneTests.swift`

**Interfaces:**
- Consumes: Tasks 1, 2, 4, 5, 6.
- Produces:

```swift
enum PlazaRaceTag: Equatable { case picked(PlazaRaceItem), shield }
// PlazaRaceEffects
static let tagShown: TimeInterval = 1
let tag: PlazaSprite                              // made with the runner
private(set) var shownTag: PlazaRaceTag?          // test hook
func showPicked(_ item: PlazaRaceItem, from: TimeInterval)
// place(…) gains `shielded: Bool`: a picked name for tagShown wins, otherwise "방패" while shielded
// PlazaRaceEffectArt gains `names: [PlazaRaceItem: (texture: PlazaTexture, size: CGSize)]`, built with "퍽!" when the scale changes
// PlazaRaceScene
var drawRoll: () -> Int                           // S20
var heldItem: PlazaRaceItem? { get }
func giveItemForTesting(_ item: PlazaRaceItem)
static let openedCrateAlpha: CGFloat = 0.35
static func teamTexts(…, item: PlazaRaceItem? = nil) -> PlazaRaceHUDTexts   // hint: plazaRaceItemHint(name) while held, else plazaRaceTeamHint
```

How it works:
- **Pick-up (team only, S13, S14):** after `runner.advance`, call `bag.step(on: runner.bodyTile, course:)` with `pick = { draw(place(row: runner.tile.y, field: field), roll: drawRoll()) }`. On a new item, the six crates of that row go to `openedCrateAlpha` and `myFx.showPicked(item, from: clock)`.
- **Z (team, no Command):** `mayAct` also requires `!runner.isHolding(at: ms)` (S2, S15), and C, V and Space share it. Then `PlazaRaceItems.use(bag.held…)`:
  - `.keep`: nothing.
  - `.now`: `runner.shield` or `runner.sprint`, and `held = nil`.
  - `.send`, switching on the item: roll, bomb and blackout send through `onSignal` and set `held = nil`. Swap inserts its target into `bag.asked`, calls `runner.hold(at: ms)`, sends, and keeps `held`.
- **The run report:** `protected` is set while protected or holding, and `shielded` while shielded.
- **Rivals:** the shield label comes from `run.shielded`.
- **The hint:** the HUD gives it `maxWidth: r.width − 4.2 · s`, so it never reaches the bar (the bar's right edge is 1.75 tiles in, plus the pill's 0.3).

- [ ] **Step 1: Write the failing tests:**
  - `testSteppingOnABoxGivesAnItemDimsItsRowAndShowsItsName`: a rival behind me, `drawRoll = { 0 }`; walk straight up onto `(3, boxRows.last)` (seat 0 of 2 starts in column 3) → `heldItem == .shield`. That row's six crates are at 0.35 and the others at 1. `effects(nil)?.shownTag == .picked(.shield)`, and it is nil 1 s later. `hudTexts.hint == "C 밀치기 · V 던지기 · 스페이스 앞지르기 · Z 방패"`.
  - `testABoxDoesNothingWhileIHoldAnItem` (the row is not dimmed).
  - `testTheBoxFollowsMyPlaceOnMyScreen`: `drawRoll = { 99 }`. First → `.roll`; last → `.swap`; upper middle → `.blackout`; lower middle → `.bomb`.
  - `testZRaisesAShieldThatMyRunReportsAndNothingLandsOn`: `onRun` has `shielded == true`, a received tackle does not move me, and 5 s later `shielded == nil`.
  - `testZSprints` (a grass step about 120 ms).
  - `testZSendsRollBombAndBlackoutAndSpendsThemOrKeepsThemWithNoTarget`.
  - `testZSwapHoldsMeOneSecondImmuneAndKeepsTheItem`: one `.swap` signal; `onRun` has `protected == true` and `stunned == nil`; C does nothing; at 1000 a held key walks; `heldItem == .swap`.
  - `testZDoesNothingBeforeTheStartWhileStunnedOrHoldingUnderABoardOrAfterMyFinishButWorksInWater`.
  - `testARivalsShieldShowsOverItsHead`.
  - `testASoloRunHasNoItems`: walking onto a box changes nothing, and Z does nothing.
  - `testTheLongestItemHintFitsTheSmallestWindow` (Review Focus 5): 600×372 and 960×640, backing 1 and 2, eight 12-character names, holding `.roll`. The hint pill lies inside `viewRect` and overlaps neither the bar nor another pill.
  - `testItemsMakeNoNodes`: a pick-up and every Z keep the tree's node count.

- [ ] **Step 2: Run** `swift test --filter PlazaRaceSceneTests`. Expected: FAIL. Record RED.

- [ ] **Step 3: Implement.** **Step 4: Run** it. Expected: PASS, with every stage 3 scene test unedited.

- [ ] **Step 5: Inject two faults, one at a time:** `bag.step` opens while holding; the hint loses `maxWidth`. Each makes a test fail. Restore.

- [ ] **Step 6: Commit** `feat(team): pick up race items from the boxes and use them with Z`

---

### Task 8: The scene: rolled logs and bombs drawn and judged

**Files:**
- Create: `Race/PlazaRaceDrops.swift`
- Modify: `Race/PlazaRaceScene.swift`, `PlazaActor.swift` (`bombTextures` loses `private`)
- Test: `Tests/PokeTokenBarTests/PlazaRaceSceneTests.swift`

**Interfaces:**
- Consumes: Tasks 3, 5, 6 (`plazaRaceBoom`), 7.
- Produces:

```swift
extension PlazaRace { static let boomShown = 400 }   // ms
@MainActor final class PlazaRaceDrops {
    static let most = 16                             // per kind; S18
    private(set) var logSprites: [PlazaSprite]       // `most` each, made at init, hidden when unused
    private(set) var bombSprites: [PlazaSprite]
    init(world: PlazaNode, log: PlazaTexture, bomb: [PlazaTexture])
    func add(_ r: PlazaRaceHazards.Roll, mine: Bool)  // past `most`, the oldest roll goes
    func add(_ b: PlazaRaceHazards.Bomb, mine: Bool)
    var dodged: PlazaRaceHazards.Drops { get }        // those not mine (S7)
    func prune(at ms: Int, rows: Int)                 // rolls past rollY, bombs past explosion + boomShown
    func clear()
}
```

How it works:
- **My Z:** a roll adds `PlazaRaceHazards.roll(from: runner.tile, at: ms)` and a bomb adds `Bomb(start: ms, tile: signal.tile)`, both with `mine: true`.
- **What arrives (shown only, S17):** a received `roll` adds `roll(from: s.tile, at: ms)` and a received `bomb` adds `Bomb(start: ms, tile: s.tile)`, with `mine: false`. `receive` is restructured so that the actions without a `target` reach their branch, and only the four moves lunge the sender.
- **Each frame:** `runner.advance(…, drops: drops.dodged)`, then `drops.prune`.
- **Drawing:** the scene places the sprites with its own `stand` (handed to the drops as a closure).
  - A log stands as a course log does, at `rollY`.
  - A bomb is one tile wide, standing on its tile, and turns through its four frames every `PlazaActor.bombFrameDuration`. In its last 500 ms it turns every `bombUrgentFrameDuration` and pulses red as the plaza's bomb does.
  - With reduce motion, the bomb holds frame 0 with no pulse.
  - From the explosion, the same sprite shows "펑!" for `boomShown`, then hides.

- [ ] **Step 1: Write the failing tests:**
  - `testMyRollRollsDownBehindMeAndNeverHitsMe`: one `.roll` signal with my tile, a visible log sprite moving down from the row below, and my runner never knocked.
  - `testAReceivedRollKnocksMeWhenItReachesMeOnMyClock`: the roll comes from four rows above me; no knock at receipt; knocked three down with stars once its top reaches my row.
  - `testAReceivedRollBesideMeMissesMe`.
  - `testMyBombLiesOnTheLeadersTileAndNeverStopsMe`.
  - `testAReceivedBombStopsMeOnlyWithinTwoTilesWhenItExplodes`: on my tile → stunned 1.5 s at 2000 ms after receipt; walked three tiles away → not stunned.
  - `testAShieldedOrProtectedRunnerIsSparedByRollsAndBombs`.
  - `testTheBombFlickersThenSaysBoomAndReducedMotionKeepsItStill`: the texture changes across frames, and with reduce motion it is the same texture with `colorBlendFactor == 0`. "펑!" shows at the explosion and is hidden 0.4 s later.
  - `testDropsMakeNoNodesAndKeepTheNewestSixteen` (Review Focus 4): 300 received rolls and bombs keep the node count; the 17th live roll replaces the oldest.
  - `testTheHonestMostDropsAllLand`: seven rivals and I each roll at once, and all eight are drawn and judged.
  - `testAHiddenSceneIgnoresReceivedRollsAndBombs` (R18, S17).

- [ ] **Step 2: Run** `swift test --filter PlazaRaceSceneTests`. Expected: FAIL. Record RED.

- [ ] **Step 3: Implement.** **Step 4: Run** it. Expected: PASS.

- [ ] **Step 5: Inject:** pass all drops, mine included, to `advance`; the first test fails. Restore.

- [ ] **Step 6: Commit** `feat(team): draw and judge rolled logs and bombs on the race course`

---

### Task 9: The scene: blackout and swap answers

**Files:**
- Modify: `Race/PlazaRaceScene.swift`
- Test: `Tests/PokeTokenBarTests/PlazaRaceSceneTests.swift`

**Interfaces:**
- Consumes: Tasks 5, 7, 8.
- Produces:

```swift
// PlazaRaceScene
var darknessFrames: [CGRect] { get }   // the visible cover sprites, camera space (test hook)
var isDark: Bool { get }
```

How it works:
- **The blackout (S11):** four flat sprites on the camera at z 15, above name plates (10–12) and below the bars (20) and the HUD (26+), made at init in team mode only. They cover `viewRect` except a square seven tiles on a side, centred on the middle of my tile (`runner.foot` raised by 0.375 tile).
  - A received `blackout` sets `darkUntil = ms + blackoutTime` when `PlazaRaceItems.darkens` is true.
  - The cover shows while `ms < darkUntil` and I have not finished.
- **Swaps:**
  - A received `swap` aimed at me calls `PlazaRaceItems.answer`; an answer goes out through `onSignal` directly (not `send`, so my C and V interval is untouched).
  - A received `swapReply` aimed at me calls `PlazaRaceItems.take`. This branch comes before the `shown` guard (S5); every other action keeps the guard.

- [ ] **Step 1: Write the failing tests:**
  - `testAReceivedBlackoutCoversAllButThreeTilesAroundMeForThreeSeconds`: the union of `darknessFrames` is `viewRect` minus the 7×7-tile square around my tile, and nothing shows after 3000 ms.
  - `testABlackoutCoversRivalsNamesButNotTheHUD` (z order).
  - `testABlackoutSkipsAShieldedProtectedHoldingOrUnnamedRunner`.
  - `testMyFinishEndsTheBlackout` (Review Focus 3).
  - `testASwapAimedAtMeIsAnsweredAndMovesMe`: one `.swapReply` to the sender with my old tile; my tile is the sender's; `onRun` has `protected == true`.
  - `testASwapIsNotAnsweredWhileIAmShieldedProtectedHoldingFinishedOrHidden`.
  - `testTwoScenesTradeTilesThroughTheHandshake`: two team rigs, each the other's rival, with `onSignal` wired to the other's `receive`. A presses Z holding a swap → both tiles swapped, A's item spent, B protected.
  - `testALateAnswerIsTakenEvenWhileMyWindowIsHidden` (Review Focus 1): the answer arrives at 1200 after `setShown(false)` → I move.
  - `testAnAnswerAfterMyFinishIsIgnored`.
  - `testTwoScenesSwappingAtOnceBothStayAndKeepTheirItems` (Review Focus 2).
  - `testTheCoverAndAnswersMakeNoNodes`.

- [ ] **Step 2: Run** `swift test --filter PlazaRaceSceneTests`. Expected: FAIL. Record RED.

- [ ] **Step 3: Implement.** **Step 4: Run** it, then **F**. Expected: PASS.

- [ ] **Step 5: Inject:** put `swapReply` behind the `shown` guard; the hidden-answer test fails. Restore.

- [ ] **Step 6: Commit** `feat(team): darken the runners ahead and answer swaps on the race course`

---

### Task 10: The controller: items through the real path

**Files:**
- Test: `Tests/PokeTokenBarTests/PlazaRaceTeamControllerTests.swift`. No production change is expected; any one found goes in `PlazaWindowController.swift` with its reason in the report.

**Interfaces — Consumes:** Tasks 7–9; the World of `PlazaRaceTeamControllerTests` (`w.me.session.onRace = { c.showRace }`, as `testATeammatesSignalReachesMyRunner` does).

- [ ] **Step 1: Write the tests:**
  - `testASwapGoesOutAndItsAnswerMovesMeThroughTheController`. `b` runs ahead (`runAt`), and I get `giveItemForTesting(.swap)`. Z → `b.session.onRace` gets one `.swap` naming `b` with my tile. `b` sends a `.swapReply` through its session → my runner stands on `b`'s tile and `heldItem == nil`.
  - `testATeammatesSwapIsAnsweredThroughTheController`. `b` sends a `.swap` naming me → `b.session.onRace` gets a `.swapReply` with my old tile, and I stand on `b`'s tile.
  - `testAHeldItemAndItsEffectsAreGoneInTheNextRound` (Review Focus 3). In round 1: an item held, a shield up, a roll received and a blackout on. In round 2's scene: `heldItem == nil`, no shield, no visible drop sprite, `isDark == false`.
  - `testASwapAnswerFromTheLastRoundIsDropped` (Review Focus 3). A round-1 `.swapReply` arriving in round 2 leaves my tile unchanged.

- [ ] **Step 2: Run** `swift test --filter PlazaRaceTeamControllerTests`. These tests are expected to pass at once: the controller forwards every race signal already, and this task proves it end to end. Record that they passed, in place of RED. If one fails, fix the production code and record the failure as RED.

- [ ] **Step 3: Inject two faults, one at a time:** `showRace` returns early for `.swapReply` (the first test fails); the scene's `receive` ignores `.swap` (the second fails). Restore. Then run **F**. Expected: PASS.

- [ ] **Step 4: Commit** `test(team): prove the race's items through the real controller path`

---

### Task 11: Look at it, then the owner's turn

- [ ] **Step 1: Render offscreen** into `.superpowers/sdd/2026-12-13-plaza-obstacle-race-items/render/`, with `SKRenderer` in a temporary XCTest. Use Pikachu and two other species from the local sprite cache. Do not commit the test or the pictures.
  - A box row just opened (dimmed), the item's name over my head and the hint "… · Z 자리 바꾸기", at 960×640 and 600×372.
  - A rolled log rolling down onto a rival.
  - A bomb mid-fuse on the leader's tile, then its "펑!" with stunned runners.
  - A shielded rival with "방패".
  - The blackout at 600×372, with the HUD over it.
  - The longest hint with eight runners at 600×372.
  - The invitation card with the new rules line at 600×372.

  Look at each with the Read tool. Fix any overlap or cut text before going on.

- [ ] **Step 2:** Run the filter **F** once more. Expected: PASS.

- [ ] **Step 3: The owner's turn (not a hard stop).** Show the renders with `open -g <full paths>`. Tell the owner, in Korean:
  1. Run `! bash scripts/plaza-dev.sh` and `! bash scripts/plaza-dev.sh 2` in two terminals, as for stage 3. Start a race from one window and press Y in the other.
  2. The crates at each flag band give an item; Z uses it. Being behind gives stronger items.

  Ask about:
  - whether the odds feel fair (does the leader get caught too easily, and does anyone lag on purpose);
  - each item's feel: whether the bomb ever catches a running leader, whether the swap's 1 s freeze is fine, how dark the blackout is;
  - whether the text-only items (방패, 질주, 깜깜이, 자리 바꾸기) are fine. If the owner wants pictures, a follow-up renders numbered candidates in one image, and the owner picks;
  - rulings S2, S3, S7 and S11, which the owner may overturn.
