# Obstacle Race Rework (`race2`) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Rework the plaza obstacle race into one 8-section round with hidden C/V/Space hints, boxes that vanish on my screen, a rare-candy box look, and five new items (big log, time bomb, gather, slow, blackout) where Z always does something visible to the user and the victims, shipped as the new game kind `race2`.

**Architecture:** Same race scene, engine and wire as v2.5.651, changed in place. The kind becomes `race2` with its payload under the key `race2` (the `chip2` precedent); v2.5.651 `race` games are carried whole and never played. Items stay one-shot `TeamMessage.race` signals; every PC runs each effect from receipt on its own clock, the victim's PC judges what happens to it, and the other PCs only draw it.

**Tech Stack:** Swift 6, SwiftPM, XCTest. Shared code under `Sources/PokeTokenBar/Team` imports only Foundation/Observation. Rendering goes through the `PlazaStage` / `PlazaSprite` / `PlazaActor` layer (SpriteKit on Mac, the shared renderer on Windows).

**Execution order:** Tasks 1, 2, 3, 4, 5, **10**, 6, 7, 8, 9. Task 10 (jump, added by the owner on 2026-12-14) sits after Task 5 in this document and runs right after it.

**Spec:** `docs/superpowers/specs/2026-12-14-plaza-race-rework-design.md` (Korean, binding). It amends `docs/superpowers/specs/2026-12-11-plaza-obstacle-race-design.md` ("the original spec"), which stays binding where not replaced. Read both before any task.

## Global Constraints

- Kind raw value `race2`; payload JSON key `race2`; the v2.5.651 kind `race` becomes `PlazaGameKind.legacyRace = "race"`, carried under the key `race`, never played or joined (spec §8).
- One round. `PlazaRace.sections = 8`. Limit `roundSeconds = 150`, end `afterFirstFinish = 25` s after the first finish, `finalSeconds = 8` (spec §3).
- Bounds grow with the course: `maxRows = 142` (8 + 8 × (13 + 3) + 6), `maxFinishMs = 180_000`. Every bound that drops a received run, signal or mark must accept the longest course and the full limit (spec §3).
- Floors: one of six per section, never the previous section's floor, each floor at most twice (spec §3).
- Keys match the plaza (spec §4): Z jumps (Task 10), C tackles and V throws as today and are never shown in any hint or rules line, Space uses the item (Task 10 moves it from Z), and overtake goes (Task 10). Until Task 10 the item stays on Z.
- Jump (spec §5.7): Z, `PlazaRace.jumpTime = 360` ms airborne (the plaza's `PlazaActor.jumpDuration`), `jumpRest = 300` ms after landing before the next jump; a hill log or a big log that reaches me while I am airborne is cleared and never hits me afterwards; balls, water, pits and bombs are not jumpable; no jump while swimming, stunned, knocked, gathered or finished; the walk goes on during a jump.
- Items: `bigLog`, `timeBomb`, `gather`, `slow`, `blackout`. Odds by place, in that order: first `[70, 0, 0, 0, 30]`, upper middle `[30, 0, 0, 40, 30]`, lower middle `[0, 40, 0, 30, 30]`, last `[0, 50, 50, 0, 0]` (spec §5.2).
- Numbers (spec §5.2): big log from my row + 2, all 14 columns, 6 rows/s, 12 rows, knock 3 down + 0.8 s stun, hits a runner once. Time bomb fuse 3000 ms, urgent last 1000 ms, stun 1500 ms. Gather duration `clamp(Chebyshev tiles / 60 per s, 500 ms, 1500 ms)`. Slow 4000 ms, every non-knock step takes 2×. Blackout 3000 ms, reach 3.
- Items ignore protection; C, V and hazards still respect it (spec §5.3). "Everyone but me" = rivals on my screen neither finished nor away, ids sorted.
- The item key works from my start to my finish, airborne, stunned, swimming or being gathered too; only a board or a hidden window stops it. Only when no rival can be reached: the notice "남은 사람이 없어요" for 1 s and the item stays. The big log always goes (spec §5.4).
- Banner "이름 → 아이템!" for 2 s on every racer's screen, the user's too, the name in its name colour, the newest replacing the older (spec §5.5).
- Boxes: touching a box of a row not yet consumed consumes that whole row on my screen; an item only when I hold none. Other screens keep their boxes. Box picture: PokéAPI `rare-candy`, outline (49, 49, 49) → (52, 62, 100), trimmed, drawn at 2× the trimmed sprite, bobbing slowly; the wooden crate until it loads or when it cannot. Slowed runners show the hit stars (spec §5.1, §7).
- Hangul literals only in `Sources/PokeTokenBar/Team/TeamLocalization.swift`. No pixel art drawn in code; outside sprites only at runtime (`throwItem(_:)` / `SpriteStore.data(itemName:)`), never bundled or committed. Reduce motion: no bob, stars do not spin (original spec §5.2).
- Nothing makes nodes per frame or per item: pools are made with the scene (as `PlazaRaceDrops`, `PlazaRaceEffects`).
- Test filter for every task ("the plaza filter"): `swift test --filter "PlazaRace|PlazaGame|PlazaChip|TeamLocalization|TeamWire|TeamHostilePeer|Unown|SpriteKit|Mirror|Sweep|ScanTests|GuardTests|GateTests|SharedSources|PopoverParity"`. Build first with `swift build --build-tests`.
- Commits: English Conventional Commits, ending with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`. Never `git add -A` blindly: check `git status --short` for stray scratch files first.
- Pinned course values (`testPinnedCourseDigest`, `testPinnedCourses`) and the kind tests change only in Task 1 and Task 3, deliberately, with a comment pointing at spec §8.

## Review Focus

1. **A gather that lands while the victim was mid-knock, sliding on ice, swimming or stunned:** the victim stands on the landing tile and walks with the keys still held as soon as the slide ends. Pinned in Task 4 (`testAGatherDuringAKnockOrASlideLandsAndWalksOnWithTheHeldKey`).
2. **Item signals that arrive while my window is hidden, after I finished, or for another game:** nothing happens then or later, and no bomb explodes afterwards. Pinned in Task 5 (`testItemSignalsWhileHiddenFinishedOrForAnotherGameDoNothingLater`).
3. **A burst of items (one PC uses several within a second, or seventeen big logs live at once):** the newest banner shows, the oldest big log is dropped, and nothing makes a node. Pinned in Task 5 (`testSeventeenBigLogsKeepTheNewestSixteenAndMakeNoNodes`) and Task 7 (`testTheNewestBannerReplacesTheOlder`).
4. **A user standing just below the finish uses gather:** nobody lands on a finished row, and no victim finishes by landing. Pinned in Task 5 (`testLandingsNeverReachTheFinish`).
5. **The 142-row course's ground picture (576 × 4544 px) on Windows:** it draws in `plaza.raceShot`. Checked in Task 9 against the Windows run.

---

### Task 1: The kind `race2`, with v2.5.651 `race` games carried whole

**Files:**
- Modify: `Sources/PokeTokenBar/Team/Plaza/PlazaGame.swift` — every place `legacyChip` appears: lines 8–12 (kind), 55–61 (state field and `CodingKeys`), 144 (recruiting guard), 174–181 (`accepted`), 244–260 (`precedes` keys, equal-payload check, tie), 841 (running check)
- Modify: `Sources/PokeTokenBar/Team/Plaza/Race/PlazaRaceGame.swift` (`acceptedLegacy`), `Sources/PokeTokenBar/Team/TeamLocalization.swift:671` (`plazaGameName(ofKind:)`), `Sources/PokeTokenBar/Team/Plaza/PlazaGameView.swift:120`
- Test: `Tests/PokeTokenBarTests/PlazaRaceGameTests.swift` (new "Older versions" section modelled on `PlazaChipTests` "Older versions", lines ~500–600), `Tests/PokeTokenBarTests/PlazaGameTests.swift:842`, `Tests/PokeTokenBarTests/PlazaRaceTeamControllerTests.swift:885`

**Interfaces:**
- Produces: `PlazaGameKind.race` with `rawValue == "race2"`; `PlazaGameKind.legacyRace == "race"`; `PlazaGameState.legacyRace: PlazaRaceState?` encoded under `"race"`, `PlazaGameState.race` encoded under `"race2"`.

- [ ] **Step 1: Write the failing tests** (copy the shape of the chip tests, swapping chip for race):
  - `testThisVersionOpensTheRaceAsRace2WithItsPayloadUnderRace2`: `PlazaGameKind.race.rawValue == "race2"`, `PlazaGameKind(rawValue: PlazaGameKind.legacyRace) == nil`, an opened race encodes `kind == "race2"` and has `json["race2"] != nil`, `json["race"] == nil`.
  - `testAnOlderRaceInvitationIsNeverJoinable`: `guest.joinableKind(PlazaGameKind.legacyRace) == nil`; the card's lines are `[l.plazaGameHostOutdatedNote]`; `l.plazaGameName(ofKind: "race") == l.plazaRaceGameName`.
  - `testAnOlderRacePayloadIsKeptAndPassedOnWhole`: a received `race` state with `legacyRace` set survives `PlazaGame.accepted`, encodes it back under `"race"` and not `"race2"`, and an engine that learns it keeps it equal; a later step wins `precedes`; out-of-range `legacyRace` is dropped; a `legacyRace` payload on any other kind is dropped.
  - In `PlazaGameTests.testAPreLaunchBuildCannotJoinTheLaunchedRace`: the encoded kind is now `"race2"`; keep the frozen rule; update the comment to say v2.5.651 also cannot join `race2` (spec §8 of the rework).
  - In `PlazaRaceTeamControllerTests.testAFutureRaceKindSaysUpdateAndYDoesNothing`: the future kind becomes `"race3"`.
- [ ] **Step 2: Run** `swift build --build-tests && swift test --skip-build --filter "PlazaRaceGameTests|PlazaGameTests|PlazaRaceTeamControllerTests/testAFutureRaceKind"`. Expected: the new tests FAIL (kind is still `race`).
- [ ] **Step 3: Implement.** `case race = "race2"` and `static let legacyRace = "race"`; `legacyRace` mirrors `legacyChip` in every place `legacyChip` appears in `PlazaGame.swift` (state field, `CodingKeys` `race = "race2", legacyRace = "race"`, the recruiting guard, `accepted`, `precedes` keys/tie, the running check). Unlike chip, the race payload's bounds change in Tasks 2–3 (rounds 3 → 1, rows 94 → 142), so a carried v2.5.651 payload is judged by a frozen copy of today's `PlazaRaceState` check: `static func acceptedLegacy(_ r: PlazaRaceState, players: Int) -> PlazaRaceState?` in `PlazaRaceGame.swift`, with the literals `rounds 3`, `maxRows 94`, `maxFinishMs 120_000` written in it (not the constants). `plazaGameName(ofKind:)` names `legacyRace` as the race; `PlazaGameView` shows `plazaGameHostOutdatedNote` for it.
- [ ] **Step 4: Run** the Step 2 command, then the plaza filter. Expected: PASS.
- [ ] **Step 5: Commit** `feat(team): open the obstacle race as race2 and carry v2.5.651 races whole`.

### Task 2: One round with a 150 s limit and a single final board

**Files:**
- Modify: `Sources/PokeTokenBar/Team/Plaza/Race/PlazaRaceGame.swift`, `PlazaRaceLocal.swift`, `PlazaRaceBoard.swift`, `PlazaRaceScene.swift` (`teamTexts`), `Sources/PokeTokenBar/Team/Plaza/PlazaGame.swift` (race engine extension at ~1375–1485, `accepted` race branch), `Sources/PokeTokenBar/Team/Plaza/PlazaWindowController.swift` (`syncRace`, `syncRaceFinal`, the roster status), `Sources/PokeTokenBar/Team/TeamLocalization.swift`
- Test: `PlazaRaceGameTests`, `PlazaRaceEngineTests`, `PlazaRaceBoardTests`, `PlazaRaceSceneTests` (team texts), `PlazaRaceTeamControllerTests`, `TeamHostilePeerTests` (bounds use `PlazaRace.rounds`)

**Interfaces:**
- Produces: `PlazaRace.rounds == 1`; `PlazaRacePhase` without `.result`; `PlazaRaceState` keeps its shape (`marks: [[PlazaRaceMark?]]`, at most one row); `PlazaRaceRun.round` and `PlazaRaceSignal.round` stay and must equal 1; `PlazaRaceBoard.final(_:me:name:)` only (no `round(...)`); `PlazaRace.roundSeconds = 150`, `afterFirstFinish = 25`, `maxFinishMs = 180_000`.
- Strings (new or changed, all in `TeamLocalization`): `plazaRaceStatus` → `"\(plazaRaceGameName) 진행 중"` (no round parameter); `plazaRaceClock(time:)` → the time alone (`"0:23"`); `plazaRaceLeft(seconds:)` → `"\(seconds)초 남음"`; `plazaRaceFinalLine(rank:name:time:)` → `"\(rank)등 \(name) \(time)"`, and `"\(rank)등 \(name) 기록 없음"` when `time` is nil. `plazaRaceFinalLine(rank:name:time:)` replaces today's `plazaRaceFinalLine(rank:name:total:)`; `plazaRaceResultLeft(name:)` ("나감") stays. Remove `plazaRaceRoundClock`, `plazaRaceRoundLeft`, `plazaRaceRoundHead`, `plazaRaceResultLine`, `plazaRaceResultMissing`, `plazaRaceNextDouble`, `lastRoundFactor`, and `PlazaRaceStanding.points`/`total`/`lastRank` if nothing else reads them.

- [ ] **Step 1: Write the failing tests:**
  - `PlazaRaceGameTests.testTheOnlyRoundsMarksEndTheGameInTheSameWrite`: `PlazaRace.scored` with one row of marks returns a state with `endedAt == t`, `race.marks.count == 1`, and the winner the single fastest finisher.
  - `testRanksAreFinishTimesThenRowsWithTiesShared` (adapt the existing standings test): finish 61_000, finish 72_300, unfinished row 40, unfinished row 40 → ranks 1, 2, 3, 3; no doubling anywhere.
  - `PlazaRaceEngineTests.testTheRoundEndsAtTheLimitOrTwentyFiveSecondsAfterTheFirstFinish`: no finish → scored at start + 150 s, not at 149.9 s; a finish seen at start + 40 s → scored at 65 s, not 64.9 s; everyone finished → scored at once.
  - `testThereIsNoResultPhase`: after the scoring write the phase is `.over`.
  - `PlazaRaceBoardTests.testTheFinalBoardListsTimesThenNoRecordThenLeavers`: lines are the winner line, `"1등 가 1:01.0"`, `"2등 나 1:12.3"`, `"3등 다 기록 없음"`, then `"라 나감"`.
  - `PlazaRaceSceneTests.testTheTopTextIsTheClockThenTheSecondsLeft`: `"0:23"` at 23_000 ms; after a first finish at 40_000, at 50_000 ms `"15초 남음"`.
  - `TeamHostilePeerTests`: round `2` is now out of range; `finishMs` 180_000 is accepted and 180_001 is not. (Rows grow in Task 3.)
- [ ] **Step 2: Run** `swift build --build-tests && swift test --skip-build --filter "PlazaRaceGameTests|PlazaRaceEngineTests|PlazaRaceBoardTests|PlazaRaceSceneTests|TeamHostilePeerTests"`. Expected: FAIL (compile errors on the removed strings count as fail).
- [ ] **Step 3: Implement.** `rounds = 1`; drop the result branch of `racePhase`, the `.result` case of `PlazaRacePhase` and of `syncRace` (the scene of the only round is built during the countdown); `PlazaRaceLocal.runStart` is the lock's sight + `PlazaGame.countdownSeconds`; standings sum without a factor; `PlazaRaceBoard.final` writes times; `syncRaceFinal` unchanged. Delete what only rounds used. Update every existing test that asserted rounds, doubling or round boards to the one-round rule (delete the ones that only tested rounds). The engine tests for a race shrinking below two players, the dealer handing over, and the ±45 s clock stay, adapted to one round (spec §9).
- [ ] **Step 4: Run** the Step 2 command, then the plaza filter. Expected: PASS.
- [ ] **Step 5: Commit** `feat(team): run the obstacle race as one round with a 150 s limit`.

### Task 3: An 8-section course

**Files:**
- Modify: `Sources/PokeTokenBar/Team/Plaza/Race/PlazaRace.swift` (`sections = 8`), `PlazaRaceCourse.swift` (`generate`), `PlazaRaceGame.swift` (`maxRows = 142`)
- Test: `Tests/PokeTokenBarTests/PlazaRaceCourseTests.swift`, `PlazaRaceIceMazeTests.swift`, `PlazaRaceSceneTests` (HUD fit), `PlazaRaceRenderTests+Mac.swift` (only if it hard-codes section counts)

**Interfaces:**
- Produces: `PlazaRaceCourse.make(seed:round:)` builds 8 sections and 7 box rows; `PlazaRace.maxRows == 142` equals the longest course's `rows`.

- [ ] **Step 1: Write the failing tests:**
  - `testEightSectionsWithSevenBoxRows`: for seeds 1...200, `sections.count == 8`, `boxRows.count == 7`, `rows <= PlazaRace.maxRows`, and at least one seed reaches `rows == PlazaRace.maxRows`.
  - `testNoFloorFollowsItselfAndNoneComesMoreThanTwice`: for 2,000 seeds, adjacent sections differ in floor and every floor count is ≤ 2.
  - `testTwoThousandCoursesPassTheCheck` (existing, now on 8 sections): every course `isRunnable`; print how many fell back to `bare`. If any did, stop and report the count instead of tuning.
  - Ice maze tests: every ice section of the 2,000 courses keeps 20–34 rocks and 5–7 slides (the existing helper, now over two ice sections per course where they occur).
  - `testRepeatedFloorsEachGetTheirOwnBridgesAndHazards`: find a seed whose course has two water, two log-hill and two cannon sections among the 2,000 (or the nearest such: at least two pairs); each water section has its bridge row, and a runner standing in each repeated hazard section is hit by that section's own hazards (logs or balls) within its cycle.
  - `TeamHostilePeerTests`: a run on row 141 is accepted, row 142 is not.
  - `PlazaRaceSceneTests.testTheProgressBarFitsEightFlagsInTheSmallestWindow`: at 600×372, `hudBarFrame` lies inside `viewRect` and no two `hudTextFrames` overlap.
- [ ] **Step 2: Run** `swift build --build-tests && swift test --skip-build --filter "PlazaRaceCourseTests|PlazaRaceIceMazeTests|PlazaRaceSceneTests/testTheProgressBar"`. Expected: FAIL.
- [ ] **Step 3: Implement `generate`'s floor pick** — the one algorithm the tests do not fix, so every PC agrees:

```swift
var floors: [Floor] = [], counts: [Floor: Int] = [:]
for _ in 0..<PlazaRace.sections {
    let choices = Floor.allCases.filter { $0 != floors.last && counts[$0, default: 0] < 2 }
    let f = choices[draw(choices.count, &g)]
    floors.append(f); counts[f, default: 0] += 1
}
```
  The rest of `generate` (bridges, `fill`, the maze, `maxTries`, `bare`) is unchanged.
- [ ] **Step 4: Re-pin deliberately.** Run `testPinnedCourseDigest` and `testPinnedCourses`, take the new values from the failure messages, write them in with the comment `// race2 (rework spec §8): a change here needs a new kind raw value.` Then run the Step 2 command and the plaza filter. Expected: PASS.
- [ ] **Step 5: Commit** `feat(team): lengthen the obstacle race course to eight sections`.

### Task 4: The runner's new effects (slow, time bomb, gather)

Additive: the old shield, sprint and hold stay until Task 5.

**Files:**
- Modify: `Sources/PokeTokenBar/Team/Plaza/Race/PlazaRaceRunner.swift`
- Test: `Tests/PokeTokenBarTests/PlazaRaceRunnerTests.swift`

**Interfaces:**
- Produces (all on `PlazaRaceRunner`, values only):
  - `extension PlazaRace { static let slowTime = 4000, timeBombFuse = 3000, timeBombUrgent = 1000, timeBombStun = 1500, gatherMin = 500, gatherMax = 1500; static let slowFactor = 2.0, gatherSpeed = 60.0 }`
  - `mutating func slowed(at ms: Int)` (restarts the 4 s), `func isSlowed(at ms: Int) -> Bool`
  - `@discardableResult mutating func bombed(at ms: Int) -> Bool` (false and no change when one already ticks or I finished), `var bombFuseEnd: Int? { get }`, `private(set) var blastedAt: Int?` (the fuse end of the last explosion)
  - `mutating func gathered(to t: TilePoint, at ms: Int)`, `func isGathering(at ms: Int) -> Bool`, `static func gatherMs(from: TilePoint, to: TilePoint) -> Int`
  - While gathering: `tile` and `bodyTile` are the landing tile, `foot` moves in a straight line from the foot at the start to the landing foot; no walking, no hazard, no finish check. A gather while one runs is ignored.
  - A time bomb whose fuse ends during a gather explodes on time, mid-slide: the stun starts then, the slide still finishes, and the stun runs on after the landing (the bomb cannot be dodged, spec §5.2). Rivals' drawings in Task 6 do the same.
  - After the landing the tile is judged as usual: a water or pit landing (`course.isSoft`) leaves the runner swimming.

- [ ] **Step 1: Write the failing tests:**
  - `testSlowDoublesEveryStepButTheKnock`: land step 0.4 s, swim 0.66 s, ice 0.24 s while slowed; a log knock keeps `knockStep`; after 4000 ms a land step is 0.2 s again; a second `slowed` at 3000 ms keeps it slow until 7000.
  - `testATimeBombExplodesWhereIStandEvenWhileIRun`: `bombed(at: 1000)`, hold up and advance to 3999 → not stunned; at 4000 → `isStunned`, `blastedAt == 4000`, stunned until 5500, protected until 6000, `bombFuseEnd == nil`.
  - `testASecondTimeBombIsRefusedWhileOneTicks` and `testATimeBombIgnoresProtection` (protected at 1000 from a knock → `bombed` still returns true and it explodes).
  - `testFinishingBeforeTheFuseRemovesTheBomb`: no stun, `blastedAt == nil`.
  - `testAGatherSlidesInAStraightLineAndLands`: from (3, 100) to (7, 20) → `gatherMs == 1333` (80 / 60, rounded); at half time `foot` is the midpoint; during it `tile == (7, 20)` and nothing judges (a log wave over its rows does not knock); after it the runner stands on (7, 20).
  - `testGatherDurationIsClamped`: 5 tiles → 500, 200 tiles → 1500.
  - `testABombFuseEndingMidGatherExplodesOnTime`: bombed at 0, gathered at 2500 over 1500 ms → stunned at 3000 while still sliding, lands at 4000, stunned until 4500.
  - `testAGatherOntoWaterLeavesTheRunnerSwimming`.
  - `testAGatherDuringAKnockOrASlideLandsAndWalksOnWithTheHeldKey` (Review Focus 1): mid-knock, mid-ice-slide, swimming and stunned cases; up held throughout → one tile up within 0.25 s of the landing (0.5 s if still stunned until then).
- [ ] **Step 2: Run** `swift build --build-tests && swift test --skip-build --filter PlazaRaceRunnerTests`. Expected: FAIL.
- [ ] **Step 3: Implement** in `PlazaRaceRunner` (`advance` explodes a due bomb before judging hazards, skips everything while gathering, and multiplies the non-knock `stepDuration` by `slowFactor` while slowed; the rank bonus divides as today).
- [ ] **Step 4: Run** the Step 2 command, then the plaza filter. Expected: PASS.
- [ ] **Step 5: Commit** `feat(team): give race runners the slow, time bomb and gather effects`.

### Task 5: The five items end to end on my screen; the old six removed

**Files:**
- Modify: `Sources/PokeTokenBar/Team/Plaza/Race/PlazaRaceItems.swift`, `PlazaRaceMoves.swift` (`PlazaRaceSignal`), `PlazaRaceHazards.swift`, `PlazaRaceDrops.swift`, `PlazaRaceRunner.swift`, `PlazaRaceScene.swift`, `PlazaRaceField.swift`, `PlazaRaceGame.swift` (`PlazaRaceRun`), `PlazaRaceRivals.swift` (`PlazaRaceTag`, `PlazaRaceEffects`), `Sources/PokeTokenBar/Team/TeamLocalization.swift` (`plazaRaceItemName`), `Sources/PokeTokenBar/Platform/Windows/WindowsSelftestPlazaInput.swift` (`.roll` → `.bigLog`)
- Test: `PlazaRaceItemsTests`, `PlazaRaceHazardsTests`, `PlazaRaceRunnerTests`, `PlazaRaceSceneTests`, `PlazaRaceMovesTests`, `PlazaRaceTeamControllerTests`, `TeamHostilePeerTests`, `TeamWireTests`

**Interfaces:**
- Consumes: Task 4's runner API.
- Produces:
  - `enum PlazaRaceItem: CaseIterable, Sendable { case bigLog, timeBomb, gather, slow, blackout }` with the odds of Global Constraints; `place(row:field:)` and `draw(_:roll:)` unchanged.
  - `PlazaRaceSignal.Action`: `tackle, pull, hit, overtake, bigLog, timeBomb, gather, slow, blackout` (`roll, bomb, swap, swapReply` removed; `pull` stays the water pull). `accepted`: `bigLog` needs `targets == nil`; `timeBomb, gather, slow, blackout` need `targets` with 1...7 ids; `tile` in range as today.
  - `PlazaRaceItems.Use { case send(PlazaRaceSignal), nobody }`; `static func use(_ item: PlazaRaceItem, game: String, round: Int, me: TilePoint, field: PlazaRaceField) -> Use` — `bigLog` always sends `tile: me`, no targets; the others send `tile: me`, `targets` = rivals with `finishMs == nil && !away`, ids sorted, or `.nobody` when that list is empty.
  - `static func landings(course: PlazaRaceCourse, user: TilePoint, targets: [String]) -> [String: TilePoint]` — candidates on the user's row and the row right behind it (`user.y`, `user.y + 1`, inside `course.rows`), excluding `user`, `course.blocks(_:)` and rows `<= PlazaRace.finishLine`, ordered by `(row - user.y, course.isSoft(tile) ? 1 : 0, abs(x - user.x), x)`; the i-th target of `targets` (as sent) takes the i-th candidate. No fallback rows: a test shows the two rows always hold seven.
  - `PlazaRaceHazards.bigLog(from tile: TilePoint, at ms: Int) -> Roll` = `Roll(start: ms, row: tile.y + 2, columns: 0...PlazaRace.columns - 1)`; `static func rollHit(_ course: PlazaRaceCourse, tile: TilePoint, from: Int, to: Int, rolls: [Roll]) -> Roll?`; `hit(...)` loses its `drops` parameter and the `.bomb` case. `roll(from:)`, `Bomb`, `Drops`, `bombFuse`, `bombReach`, `rollSpeed` stays 6.0, `rollRows` stays 12.
  - `PlazaRaceRunner.advance(from:to:course:others:speedUp:rolls:) -> PlazaRaceHazards.Roll?` (`@discardableResult`): rolls are judged from `from`, not from the end of protection, and knock like a log; returns the roll that hit. Removed: `shield`, `sprint`, `hold`, `moved`, `stopped`, `isShielded`, `isHolding`, `sprintStep`, `swapWait`, `shieldTime`, `sprintTime`, `bombStun`.
  - `PlazaRaceDrops`: rolls only; `add(_ r: Roll, mine: Bool)`, `spend(_ r: Roll)`, `var unspent: [Roll]` (others' rolls not yet spent on me); 16 rolls kept, each drawn as log pictures side by side over all 14 columns (pool of 16 × 5 sprites made in `init`).
  - `PlazaRaceRun.shielded` and `PlazaRaceField.Rival.shielded` removed; `PlazaRaceTag` is `.picked(PlazaRaceItem)` only.
  - `PlazaRaceScene`: `func pressItem()` per spec §5.4 (bound to Z in this task; Task 10 binds it to Space) (its own gate `mayUseItem(_ ms:)`: team, shown, `board == nil`, `ms >= 0`, not finished); `var lastNotice: (text: String, until: TimeInterval)?` set to `plazaRaceNobodyLeft` on `.nobody` (Task 7 draws it); `var onItemUsed: ((_ by: String?, _ item: PlazaRaceItem) -> Void)?` is NOT added — Task 7 owns the banner; here only `private(set) var lastUse: (by: String?, item: PlazaRaceItem, at: TimeInterval)?` (by nil = me) is recorded on my use and on every received item signal.
  - Strings: `plazaRaceItemName`: 큰 통나무, 시한폭탄, 끌어당기기, 느림보, 깜깜이; `plazaRaceNobodyLeft = "남은 사람이 없어요"`.

- [ ] **Step 1: Write the failing tests** (port the seven scenarios of the reproduction file `race-item-repro-tests.swift.txt` in `/Users/simu/Library/Application Support/orca/chat-scratch/c5f3c6b0b1f6b56d26e2adba0fbfd9c1/` to the new rule; they were the defect's triggers):
  - `PlazaRaceItemsTests.testTheOddsAreTheReworkTable`, `testEveryItemOtherThanTheBigLogNamesEveryRivalStillRunning` (finished and away rivals left out, protected and level rivals included, ids sorted), `testTheBigLogAlwaysGoes`, `testNobodyOnlyWhenNoRivalIsLeft`.
  - `testLandingsAreTheSameForTheSameInputsAndNeverShared` (two calls equal; no two targets share a tile; none is `user`; none is blocked).
  - `testLandingsNeverReachTheFinish` (Review Focus 4): user on row `PlazaRace.finishLine + 1` → every landing row is `> PlazaRace.finishLine`.
  - `testTwoRowsAlwaysHoldSevenLandings`: for 2,000 seeds and every runnable user tile below the finish, `landings(...)` with 7 targets returns 7 distinct tiles. If it fails, stop and report the seed and tile instead of adding rows.
  - `PlazaRaceHazardsTests.testABigLogCoversEveryColumnFromTwoRowsBelow` and `testRollHitReturnsTheRollThatCrossed`.
  - `PlazaRaceRunnerTests.testABigLogKnocksEvenAProtectedRunnerOnceOnly` (protected runner on its path → knocked 3 down, 0.8 s; the same roll passed again → no second knock once spent by the caller).
  - `PlazaRaceSceneTests` regression (each in team mode, rivals set as the scenario says):
    - `testTheItemKeyUsesTheItemWhenLevelWithTheLeader`, `…WhenTheRunnerAheadIsProtected`, `…WhileIAmStunned`, `…WhileISwim`: one signal of the item's action goes out, `heldItem == nil`, `lastUse?.item == item`.
    - `testTheItemKeyKeepsTheItemAndSaysNobodyIsLeftWhenEveryRivalFinished`: no signal, `heldItem == item`, `lastNotice?.text == "남은 사람이 없어요"`.
    - `testAReceivedTimeBombExplodesOnMeWhileIRun`: `receive(timeBomb targets ["me"])` at 500, up held → blasted at 3500, `runnerActor.isBlasting` right after, stunned until 5000.
    - `testAReceivedSlowShowsStarsAndHalvesMySpeed`, `testAReceivedBlackoutDarkensMeWhileProtected`, `testAReceivedGatherSlidesMeToMyLanding` (the landing equals `PlazaRaceItems.landings` for the same inputs).
    - `testItemSignalsWhileHiddenFinishedOrForAnotherGameDoNothingLater` (Review Focus 2).
    - `testSeventeenBigLogsKeepTheNewestSixteenAndMakeNoNodes` (Review Focus 3) and the existing `testItemsMakeNoNodes` rewritten for the five items (a pick-up and every Z keep the node count).
  - `TeamHostilePeerTests` / `TeamWireTests`: the new actions' bounds (an item action with no targets, with 8 targets, a `bigLog` with targets → dropped), and a `race` message with an action this version does not know (`"roll"`, `"swap"`, and the reverse case for v2.5.651, a made-up action) decodes to a skip, not an error (`TeamWire` skips undecodable `race` messages at line 341; the test pins it for the mixed room).
  - Delete every test that only covered shield, sprint, swap, the old roll or the old bomb.
- [ ] **Step 2: Run** `swift build --build-tests && swift test --skip-build --filter "PlazaRaceItemsTests|PlazaRaceHazardsTests|PlazaRaceRunnerTests|PlazaRaceSceneTests|PlazaRaceMovesTests|TeamHostilePeerTests|TeamWireTests"`. Expected: FAIL.
- [ ] **Step 3: Implement.** In the scene: on my use, a `bigLog` is added to my drops (`mine: true`); every other item only sends. `receive` (still dropping everything but its own game/round, and everything while hidden) handles: `bigLog` → `drops.add(bigLog(from: signal.tile, at: ms), mine: false)`; for the other four, only when `signal.targets` contains `me` and I have not finished: `timeBomb` → `runner.bombed`, `slow` → `runner.slowed`, `blackout` → `darkUntil = ms + blackoutTime` (no immunity check any more; `darkens` goes), `gather` → `runner.gathered(to: landings(...)[me])`. Protection: the time bomb's blast and a big-log knock start the usual 2 s protection like any hit; slow, blackout and gather start none. My own big log never hits me (it rolls away below me; `mine: true` drops are drawn only). Each frame: `if let r = runner.advance(...) { drops.spend(r) }`; `runnerActor.setBomb(runner.bombFuseEnd != nil, urgent: fuse end - ms <= timeBombUrgent)`; when `runner.blastedAt` changes, `runnerActor.blast()` and one `PlazaFireworks.blast` burst at my body from a `PlazaFireworkLayer` made with the scene; my stars show while stunned **or** slowed. Windows selftest: `giveItemForTesting(.bigLog)` and the expected list ends in `.bigLog`.
- [ ] **Step 4: Run** the Step 2 command, then the plaza filter. Expected: PASS. Then inject two faults one at a time and see a test fail: restore the old `mayAct` gate on Z (stunned case fails); judge rolls only after protection (the protected big-log test fails). Restore. Then run the race tests with `--enable-code-coverage` and `xcrun llvm-cov show <test binary> -instr-profile=.build/debug/codecov/default.profdata Sources/PokeTokenBar/Team/Plaza/Race/PlazaRaceScene.swift Sources/PokeTokenBar/Team/Plaza/Race/PlazaRaceItems.swift --show-regions | grep -n '\^0'` and report every `^0` region inside `pressItem`, `receive` and `use` (spec §9).
- [ ] **Step 5: Commit** `feat(team): replace the race items with the big log, time bomb, gather, slow and blackout`.
- [ ] **Step 6 (controller):** push the branch and dispatch `windows.yml` and `windows-app.yml` with `-f level=light -f fast=true`; the Mac build never compiles `Platform/Windows`, so this is the first check of the selftest change.

### Task 10: Jump over logs with Z; the item moves to Space; overtake goes (runs right after Task 5)

**Files:**
- Modify: `Sources/PokeTokenBar/Team/Plaza/Race/PlazaRaceRunner.swift`, `PlazaRaceHazards.swift`, `PlazaRaceScene.swift` (keys, `report`), `PlazaRaceGame.swift` (`PlazaRaceRun`), `PlazaRaceRivals.swift`, `PlazaRaceMoves.swift`, `Sources/PokeTokenBar/Platform/Windows/WindowsSelftestPlazaInput.swift` (`plaza.raceKeys`)
- Test: `PlazaRaceRunnerTests`, `PlazaRaceHazardsTests`, `PlazaRaceSceneTests`, `PlazaRaceMovesTests`, `TeamHostilePeerTests`

**Interfaces:**
- Consumes: Task 5's `pressItem()`, `PlazaRaceHazards.rollHit`, `advance(...rolls:) -> Roll?`, `drops.spend`.
- Produces:
  - `extension PlazaRace { static let jumpTime = 360, jumpRest = 300 }` (ms). `jumpTime` must equal `PlazaActor.jumpDuration` × 1000 (a test pins it).
  - `PlazaRaceRunner`: `@discardableResult mutating func jump(at ms: Int) -> Bool` (false and no change while airborne, within `jumpRest` of the last landing, swimming (`course.isSoft` under the body), stunned, knocked, gathering or finished); `func isAirborne(at ms: Int) -> Bool`.
  - `PlazaRaceHazards.Hit`: `case log(hill: Int, wave: Int), ball(PlazaDirection)` — a hill log carries its identity (index into `course.logHills`, wave number) so a cleared wave can be remembered.
  - Judging in `advance`: today's overlap rule still finds the contact (no change for a grounded runner, and no runner can slip through a wave). When a hill log or a roll makes contact in the window and the runner is airborne then, it is **cleared**: no knock, and that wave (or roll) never hits this runner again (the runner remembers cleared waves until they leave their hill; a cleared roll is returned like a hitting one so the scene spends it). `advance` returns the roll that hit **or was cleared**.
  - `PlazaRaceRun.jumping: Bool?` (true while airborne; nil otherwise), reported like `stunned`; `PlazaRace.accepted(_: PlazaRaceRun?)` needs no new bound.
  - `PlazaRaceRivals`: a rival's actor plays `jump()` once when its run's `jumping` turns from nil to true.
  - Scene keys: Z → `runner.jump(at:)` then `runnerActor.jump()` on success (gate: team or solo, shown, `board == nil`, `ms >= 0`); Space → `pressItem()` (team) — while a board is shown Space still closes it, and in solo mode Space keeps its solo meaning; the overtake handler, `PlazaRaceSignal.Action.overtake`, `PlazaRaceMoves.overtake`, and the runner's `canOvertake`/`overtake`/`overtaken` go.
  - Windows `plaza.raceKeys`: Space with `giveItemForTesting(.bigLog)` gives `.bigLog`; Z makes the runner airborne; the expected signal list has no `.overtake`.

- [ ] **Step 1: Write the failing tests:**
  - `testJumpTimeIsThePlazaJump`: `PlazaRace.jumpTime == Int((PlazaActor.jumpDuration * 1000).rounded())`.
  - `testAJumpLastsThreeHundredSixtyMsThenRestsThreeHundred`: `jump(at: 1000)` → true; airborne at 1000 and 1359, not at 1360; `jump(at: 1500)` → false; `jump(at: 1660)` → true.
  - `testNoJumpWhileSwimmingStunnedKnockedGatheredOrFinished` (five cases, each `jump` → false).
  - `testTheWalkGoesOnDuringAJump`: up held from 0 with a jump at 0 → the same tile at 600 ms as without the jump.
  - `testAJumpClearsAHillLogThatReachesMeInTheAir`: on a log-hill tile outside the wave's gap, with the contact time `tc` of the next wave computed from `PlazaRaceHazards.logs`: jump at `tc - 200` → never knocked through `tc + 600`; the same without the jump → knocked at about `tc`.
  - `testAJumpTooEarlyLandsBeforeTheLogAndIsHit`: jump at `tc - 400` (landed at `tc - 40`) → knocked.
  - `testAClearedWaveDoesNotHitAfterTheLanding` (jump at `tc - 20`, land at `tc + 340` while the wave may still overlap → not knocked) and `testAJumpClearsABigLogAndTheSceneSpendsIt`.
  - `testABallIsNotJumpable`: a cannon ball reaching an airborne runner still knocks.
  - `PlazaRaceSceneTests`: `testZJumpsAndSpaceUsesTheItem` (Z → `runnerActor.jumpLift > 0` a frame later and no signal; Space with an item → the item's signal); `testSpaceStillClosesTheBoard`; `testARivalJumpsWhenItsRunSaysSo`; `testNoOvertakeSignalExists` (Space with no item sends nothing).
  - `TeamHostilePeerTests`/`PlazaRaceMovesTests`: a received `"overtake"` action is skipped like any unknown action.
  - Delete the overtake tests.
- [ ] **Step 2: Run** `swift build --build-tests && swift test --skip-build --filter "PlazaRaceRunnerTests|PlazaRaceHazardsTests|PlazaRaceSceneTests|PlazaRaceMovesTests|TeamHostilePeerTests"`. Expected: FAIL.
- [ ] **Step 3: Implement.** Report the run when `jumping` changes. The hints and rules lines stay as they are here; Task 7 rewrites them.
- [ ] **Step 4: Run** the Step 2 command, then the plaza filter. Expected: PASS. Inject one fault and see a test fail: ignore `isAirborne` in judging (the clear tests fail). Restore.
- [ ] **Step 5: Commit** `feat(team): jump over race logs with Z and use items with Space`.
- [ ] **Step 6 (controller):** dispatch `windows.yml` and `windows-app.yml` with `-f level=light -f fast=true` (the key change touches `plaza.raceKeys`).

### Task 6: What the other runners' items look like on my screen

**Files:**
- Modify: `Sources/PokeTokenBar/Team/Plaza/Race/PlazaRaceRivals.swift`, `PlazaRaceScene.swift`
- Test: `PlazaRaceSceneTests` (two-scene section near `pair()`), `PlazaRaceActorTests` if a rival actor hook is needed

**Interfaces:**
- Consumes: Task 5's signals, `landings`, `PlazaRaceRunner.gatherMs`.
- Dust: while any runner (mine or a rival) is gathered, a pooled dust sprite drops behind it every ~0.08 s and fades in ~0.3 s, using the plaza's existing `PlazaEmoteArt.dustImage(scale: 2)` (one texture, a pool of about 24 sprites made with the scene; none under reduce motion is fine). Its look goes to the owner as a frame sheet after the tasks (spec §7), so keep the knobs as named constants.
- Produces on `PlazaRaceRivals`: `func bomb(_ id: String, at clock: TimeInterval)` (the actor's bomb for `timeBombFuse`, urgent for the last `timeBombUrgent`, then `blast()` and a firework burst through a callback the scene gives), `func slow(_ id: String, until clock: TimeInterval)` (its stars show until then, also when not stunned), `func gather(_ id: String, to: TilePoint, clock: TimeInterval)` (slides the drawn foot from where it is drawn to `to` over `gatherMs(from: drawn tile, to:)`, ignores told tiles until the slide ends, then the rival's motion restarts on `to`). Test hooks: `func isGathering(_ id: String) -> Bool`, `func hasBomb(_ id: String) -> Bool`, `func showsStars(_ id: String) -> Bool`.
- The scene calls these for every target id that is a known rival, both when it receives a signal and when I use an item myself (I never receive my own broadcast).

- [ ] **Step 1: Write the failing tests** (two scenes wired as `pair()`, **both runners moving**: give `pair()` a variant `movingPair()` that keeps B holding up and feeds each scene's `onRun` into the other's `setRivals`, as the reproduction file's `pair()` does):
  - `testATimeBombHangsOverTheVictimOnBothScreensAndBlastsOnBoth`: A uses it on moving B; for 3 s `a.scene.rivals… hasBomb("b")` and B's own actor has the bomb; at 3 s both draw the blast; B is stunned on B's PC.
  - `testGatherSlidesTheVictimOnBothScreensToTheSameTile`: A (behind) uses gather; B's PC and A's drawing end on the same landing tile; on A's screen the rival never jumps more than its slide step in one 16 ms frame; after the slide a told tile from B's presence does not restart the motion from the old place.
  - `testASlowedRivalShowsStarsUntilTheEnd`.
  - `testIDrawAnotherRunnersItemThatHitsATeammate` (one scene, two rivals "a" and "b", both moving): receive from "a" a `timeBomb`, then a `slow`, then a `gather` with targets `["b", "me"]` → `hasBomb("b")`, `showsStars("b")`, `isGathering("b")`, and b's drawn slide ends on `landings(...)["b"]`; my own runner is hit too. This is the third racer's view, which two-scene tests never reach.
  - `testGatherDustComesFromThePool`: during a gather some dust sprites are visible and the scene's node count is unchanged.
- [ ] **Step 2: Run** `swift build --build-tests && swift test --skip-build --filter PlazaRaceSceneTests`. Expected: FAIL.
- [ ] **Step 3: Implement** in `PlazaRaceRivals` (per-entry state, no new nodes: the actor already has a bomb node and the entry its stars) and wire the scene.
- [ ] **Step 4: Run** the Step 2 command, then the plaza filter. Expected: PASS.
- [ ] **Step 5: Commit** `feat(team): draw teammates' race items on every racer's screen`.

### Task 7: The banner, the notice, the hints and the rules lines

**Files:**
- Modify: `Sources/PokeTokenBar/Team/Plaza/Race/PlazaRaceHUD.swift`, `PlazaRaceScene.swift` (`teamTexts`, `placeTeamHUD`), `Sources/PokeTokenBar/Team/TeamLocalization.swift`
- Test: `PlazaRaceSceneTests`, `TeamLocalizationTests` (if the rules lines are pinned there), Windows-width check as the existing HUD fit tests do

**Interfaces:**
- Consumes: `PlazaRaceScene.lastUse`, `lastNotice`; rival nicknames and colours (`PlazaRaceRival.nickname`, `.color`; add `PlazaRaceRivals.look(_ id: String) -> (name: String, color: PlazaColor)?`).
- Produces: `PlazaRaceHUDTexts.banner: PlazaRaceBanner?` with `enum PlazaRaceBanner: Equatable { case used(name: String, color: PlazaColor, item: PlazaRaceItem), nobody }`; drawn under the top pill, the name in its colour and `" → \(itemName)!"` in white (two `CameraText`s), above the blackout (`textZ`), shown 2 s for `.used` and 1 s for `.nobody`, the newest replacing the older.
- Strings: `plazaRaceTeamHint` → `"Z 점프 · 상자를 밟으면 아이템"`; `plazaRaceItemHint(_:)` → `"Z 점프 · 스페이스 \(name)"`; `plazaRaceBannerTail(_ item:)` → `" → \(item)!"`; rules lines for `.race`: `["장애물을 피해 위로 달려요 · 코스는 매번 달라요", "Z로 통나무를 뛰어넘고, 상자의 아이템은 스페이스로 써요", "한 판 2분 · 먼저 도착하면 이겨요"]`. No string anywhere in the race mentions C, V or overtaking.

- [ ] **Step 1: Write the failing tests:**
  - `testTheHintNamesTheJumpAndTheHeldItem`: no item → `"Z 점프 · 상자를 밟으면 아이템"`; holding `.timeBomb` → `"Z 점프 · 스페이스 시한폭탄"`.
  - `testNoRaceTextMentionsTheHiddenKeys`: the race rules lines and every `teamTexts` hint while running (not the board's close hint "스페이스나 Esc로 닫기", which is about closing) contain none of `"C "`, `"V "`, `"밀치기"`, `"던지기"`, `"앞지르기"`.
  - `testMyUseAndATeammatesUseShowTheBannerForTwoSeconds`: my use → `.used(name: "나", …)`; a received signal from `"a"` → `.used(name: "a", color: a's colour, item:)`; gone after 2 s.
  - `testTheNewestBannerReplacesTheOlder` (Review Focus 3).
  - `testTheNoticeShowsForOneSecond`.
  - `testTheBannerShowsOverTheBlackout` (banner z above the darkness).
  - `testTheBannerFitsTheSmallestWindowWithALongName`: 600×372, an 8-character name with `.gather` → the banner's frames lie inside `viewRect` and do not overlap the top, rank or progress bar frames.
- [ ] **Step 2: Run** `swift build --build-tests && swift test --skip-build --filter "PlazaRaceSceneTests|TeamLocalization"`. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** the Step 2 command, then the plaza filter. Expected: PASS.
- [ ] **Step 5: Commit** `feat(team): show who used which race item and stop listing the hidden keys`.

### Task 8: Boxes that vanish on my screen, drawn as a bobbing rare candy

**Files:**
- Modify: `Sources/PokeTokenBar/Team/Plaza/Race/PlazaRaceItems.swift` (`PlazaRaceBag.step`), `PlazaRaceScene.swift` (crates), `Sources/PokeTokenBar/Team/Plaza/PlazaWindowController.swift` (fetch and hand over the picture; chip's `throwItem` path at ~3824 is the model)
- Create (if the processing grows past a few lines): none; put `boxItem`, `boxOutline` and `boxPicture(_:)` beside `PlazaChip.chipPicture` as `PlazaRace` statics in `PlazaRaceItems.swift`
- Test: `PlazaRaceItemsTests`, `PlazaRaceSceneTests`, `PlazaRaceTeamControllerTests`

**Interfaces:**
- Produces: `PlazaRaceBag.step(on:course:pick:) -> PlazaRaceItem?` consumes the row whenever the tile is a box of an unconsumed row (returns the item only when nothing was held); `var consumed: Set<Int>` (renamed from `opened`). `PlazaRace.boxItem = "rare-candy"`, `boxOutline = [(PlazaRGBA(r: 49, g: 49, b: 49, a: 255), PlazaRGBA(r: 52, g: 62, b: 100, a: 255))]`, `static func boxPicture(_ item: PlazaImage) -> PlazaImage?` (trimmed + swapped). `PlazaRaceScene.setBoxPicture(_ image: PlazaImage?)`: nil keeps the crate; a picture is drawn at 2× its pixels (picture pixels of `PlazaRaceArt` scale) standing on the box tile. `static let boxBob: (period: TimeInterval, height: CGFloat)` — about 1.2 s and 2 picture pixels [builder's discretion]; each column's phase offset by a fixed share of the period; no bob when motion is reduced. A consumed row's six sprites are hidden (`isHidden`), the touched one first showing one existing plaza effect picture for a moment [builder's discretion which].
- `openedCrateAlpha` is removed.

- [ ] **Step 1: Write the failing tests:**
  - `PlazaRaceItemsTests.testTouchingABoxConsumesItsRowWithOrWithoutAnItem`: empty bag → item and row consumed; holding → nil, the held item unchanged, row consumed; the same row again → nil.
  - `testTheBoxPictureSwapsOnlyTheOutline`: a 4×4 bitmap with (49,49,49) and body pixels → only the outline pixels become (52,62,100), and the empty border is trimmed.
  - `PlazaRaceSceneTests.testAConsumedRowVanishesOnMyScreenOnly`: walking onto a box hides that row's six sprites; a second scene (another PC) keeps them.
  - `testTheCandyBobsAndStillsWithReducedMotion`: with a picture set, a box sprite's y differs between two frames 0.3 s apart; with `reduceMotion` it does not.
  - `testWithoutAPictureTheCrateStays`.
  - `PlazaRaceTeamControllerTests.testTheRaceAsksForTheCandyOnceAndHandsItToEachScene` (with the test fetcher returning a picture; asked once per controller, given to the scene when it is built and when it arrives later).
- [ ] **Step 2: Run** `swift build --build-tests && swift test --skip-build --filter "PlazaRaceItemsTests|PlazaRaceSceneTests|PlazaRaceTeamControllerTests"`. Expected: FAIL.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** the Step 2 command, then the plaza filter. Expected: PASS. Render once (harness, not RED): `PTB_PLAZA_SHOT_OUT=<scratchpad>/shot PTB_PLAZA_RENDER_SPRITES="$HOME/Library/Application Support/PokeTokenBar/sprites" swift test --skip-build --filter PlazaRaceRenderTests/testWriteRaceScreenshot` with a box row and a candy picture in view (extend the harness to download nothing: load `rare-candy` from the sprite cache if present, else skip the candy and say so); look at the PNG.
- [ ] **Step 5: Commit** `feat(team): make race boxes bobbing rare candies that vanish once touched`.

### Task 9: Windows selftest, TEAM.md, captures, defect log, spec

**Files:**
- Modify: `Sources/PokeTokenBar/Platform/Windows/WindowsSelftestPlazaInput.swift` (`plazaRaceChecks`: the race shot shows a box row with candies if fetched, the keys check expects `.bigLog`, the end check is the single final board), `TEAM.md` (the 장애물 달리기 paragraph), `assets/screenshot-plaza-obstacle-race.png`, `docs/reference/defect-log.md`, `docs/superpowers/specs/2026-12-14-plaza-race-rework-design.md` (status line and any number tuned)
- Test: the plaza filter, then the full `swift test`

- [ ] **Step 1: Defect log entry** (the format of the entries at the end of `docs/reference/defect-log.md`): title "레이스 아이템이 조용히 안 써졌다: 테스트가 '대상이 없으면 남긴다'를 정답으로 고정했다 (2026-12-14, race-rework)"; 증상, 직접 원인, 왜 못 걸렀나 (spec §2 of the rework), 부류 ("받아들인 키를 규칙이 조용히 거절함"), 부류 스윕 (grep `Team/Plaza/**` for key handlers that `return` on a refused rule with nothing shown — list each with whether it is reachable and visible; fix none outside this spec unless it is the race), 고침, 영구 캡처 (the Task 5 regression test names), 규칙 ("A key the HUD advertises must always answer: do it or say why").
- [ ] **Step 2: TEAM.md**: rewrite the 장애물 달리기 description for one round, 8 sections, 2:30 limit, the five items (what each does and who it hits), boxes vanishing on my screen, Z always answering, and the update card for v2.5.651. Do not touch the menu list or other games' text.
- [ ] **Step 3: Mac capture**: run `PTB_PLAZA_SHOT_OUT=<repo>/assets PTB_PLAZA_RENDER_SPRITES="$HOME/Library/Application Support/PokeTokenBar/sprites" swift test --skip-build --filter PlazaRaceRenderTests/testWriteRaceScreenshot` after updating the harness to hold an item (`.timeBomb`, hint `"Z 점프 · 스페이스 시한폭탄"`) and to show a banner; look at the PNG.
- [ ] **Step 4: Full suite**: `swift test 2>&1 | tail -30`. Expected: all pass.
- [ ] **Step 5: Commit** `docs(team): document the reworked obstacle race and its item defect`.

---

## After the tasks (controller, not an implementer)

1. Final whole-branch review (opus) against both specs and this plan.
2. `git fetch origin && git merge origin/main` (after it, the payload-listing guards at `PlazaGame.swift` ~144, ~253, ~841 must name both `legacyRace` and any payload the 청기백기 kind added) (the 청기백기 session may have landed: expect conflicts in `PlazaGame.swift`, `TeamLocalization.swift`, `TEAM.md`, `PlazaGameTests`; never reorder or re-measure the M menu), re-run the plaza filter and the full suite.
3. Dispatch `windows.yml` and `windows-app.yml` on the branch (`-f level=light -f fast=true` while iterating, `level=full` before merge); read `plaza.raceShot`, `plaza.raceKeys`, `plaza.raceEnd`; take the Windows capture for `assets/windows/plaza-obstacle-race.png` per `docs/reference/team-release.md`.
4. Render a frame sheet of a gather slide (several frames of one slide, offscreen, real sprites) and show it to the owner (spec §7, "결정 대기"); adjust the dust knobs if they ask.
5. PR per `.agents/skills/prepare-pr/SKILL.md` with before/after images in the gist (unused round prefix), merge, then release per `docs/reference/team-release.md` after checking no other release is in flight.
