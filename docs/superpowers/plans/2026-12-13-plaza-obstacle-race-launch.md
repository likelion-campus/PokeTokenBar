# Obstacle Race, Part 4: Launch (Docs, Captures, Windows Selftest, Menu) — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Stage 5 of the spec (§8): the obstacle race becomes a real minigame. It is in every build's M menu and joinable by every new build. It is described in `TEAM.md` with a Mac capture and a Windows capture, and the Windows selftest checks it. Everything that must be true before `scripts/team-release.sh` runs is in place.

**Architecture:**
- Tasks 1 and 2 add checks and captures. The race stays hidden while they land.
- Task 3 is the only code task that changes what a user gets, and it is the last code task. It removes the `racesUnlocked` gate (engine, controller, `PlazaGameKind.offered`, `--race-unlock`), so the M menu lists `PlazaGameKind.allCases` and `joinableKind` takes every kind this build knows.
- Task 4 writes the documents from the code as it stands after Task 3. Task 5 is the checks before the release and the owner's turn.
- The release itself is the controller's separate step (`docs/reference/team-release.md`). It is not planned here.

**Tech Stack:** Swift 6 (SwiftPM), XCTest. The shared sources under `Sources/PokeTokenBar/Team` serve the Mac and Windows. The Windows selftest is in `Sources/PokeTokenBar/Platform/Windows/` (Win32, CI only). Documents: `TEAM.md`, `assets/`, `docs/reference/`.

**Spec:** `docs/superpowers/specs/2026-12-11-plaza-obstacle-race-design.md` (Korean, approved, binding). These sections bind this plan: §8 (stage 5), §9 (screen and cost checks, "5단계 전의 앱이 다 된 게임의 초대에 참가할 수 없다"), §10 (mixed versions), §11 (Windows: CI and selftest, with a course capture, arrows pressed and released, C, V, Space and Z), §3.9 (rules lines), §12 and §14. The rulings of the earlier plans still hold: `2026-12-11-plaza-obstacle-race-solo.md`, `2026-12-12-plaza-obstacle-race-together.md` (R1–R18) and `2026-12-13-plaza-obstacle-race-items.md` (S1–S22).

**Not in this plan:**
- The release script's internals.
- Changing any race number. The owner's two-player try may change numbers. That change lands on its own, before Task 3.
- Item pictures.
- Fixing the owner's taste items unless the owner asks (Task 5).

**Gate before Task 3 (the controller checks it):**
- The owner's two-player feedback is in. This covers stage 4 Task 11's questions: odds, the feel of each item, the text-only items, and S2, S3, S7, S11.
- Any number or course change from that feedback is merged on `main` or committed on this branch before Task 3. It comes with its pinned course hashes and with spec §3 updated (§14).
- Reason: after this release, any change to course generation or movement numbers needs a new kind (`race` → `race2`, spec §10).
- Tasks 1 and 2 do not wait for this gate.

## Rulings (where the spec or the brief leaves it open; each is listed for the owner)

- **L1** Retire `--race-unlock`. Remove `PlazaGameEngine.racesUnlocked`, `PlazaWindowController.racesUnlocked`, `PlazaGameKind.offered(racesUnlocked:)`, the launch-argument line in `PokeTokenBarApp.swift`, its `members.txt` row and its use in `scripts/plaza-dev.sh`. After the launch it would gate nothing. The number auction removed its `offered` the same way. *Cost if wrong:* a future hidden game adds its own gate again (about 10 lines and 3 tests).
- **L2** Keep `--race-solo` (`startSoloRace`, its `members.txt` row, and `plaza-dev.sh race`) as the tuning tool for later number changes. *Cost:* the shipped binary keeps a hidden argument. It starts a solo run that sends nothing.
- **L3** Delete `hostGameForTesting` (stage 3 review). Its one caller opens the race from the M menu (`chooseGame(index:)`), with a random seed. *Cost:* if that test turns out to depend on the course, it flickers. Task 3 runs it five times to check.
- **L4** No test in this build can run a pre-launch build's code. A pre-launch build refuses the race through its own `joinableKind` (5b8ea8f4, `PlazaGame.swift:441-443`, pinned there by `testOnlyAnUnlockedBuildJoinsARace`). This build pins what those builds read. First, an opened race goes out with `"kind": "race"`, and a frozen copy of the pre-launch rule refuses that kind (`testAPreLaunchBuildCannotJoinTheLaunchedRace`). Second, the launched build shows the update card for `race2`, the next kind under spec §10 (`testAFutureRaceKindSaysUpdateAndYDoesNothing`). The v2.5.638–v2.5.650 builds do not know `race` at all. The existing `testAnInvitationOfAKindThisBuildDoesNotKnowCannotBeJoined` pins that path. *Cost:* none in behaviour.
- **L5** The Windows selftest drives a fixture team race through one new shared seam, `startRaceFixtureForTesting(seed:rivals:)`. There is no game behind it and it sends nothing. Game steps leave it running, and `endRace()` ends it. It is shaped like `setAuctionBoardForTesting`. *Cost:* one production-visible test seam. It is used by the Windows selftest, which is production code on Windows.
- **L6** The Windows course capture comes from the real plaza window, not the offscreen WARP renderer. That proves the window hands its stage to the race. Every runner is a FIXTURE colour block, as in `WindowsSelftestPlazaRender.shoot`. *Cost:* the capture's size follows the selftest window.
- **L7** The capture and the end check run on CI and on a PC. The keys run on CI only (real input), as the table games' checks do.
- **L8** Task 4 takes every number in `TEAM.md` from the `PlazaRace` constants at that time, not from the spec. Any difference is written back into spec §3 (§14). *Cost:* none.
- **L9** The mixed-version line in `TEAM.md` names "v2.5.638부터 v<the newest published tag when Task 4 runs>" (today v2.5.650). Pre-launch dev builds started with `--race-unlock` can join a launched race. Only developers have them, so `TEAM.md` does not mention them. *Cost:* the version must be read again if a release goes out before Task 4.
- **L10** From the capture import, commit only `assets/windows/plaza-obstacle-race.png` and its `SHOTS.txt` line. Restore every other refreshed capture and line, so they stay with the run that made them, as in the auction's #426. *Cost:* none.
- **L11** Add one row to `docs/reference/windows-differences.md` for spec §11's accepted limit: at a display scale that is not a whole number, the plaza's and the course's pixels can be uneven in size. Today the plaza's own case is not listed. *Cost:* one line.
- **L12** The pre-launch "bar vs the pills" check (stage 3 review) has been covered since 8255826c (`testEightLongNamesFitTheSmallestWindow`, "a pill over the bar"). Task 1 adds only the finished state.

## Global Constraints

- **Where and how to work**
  - Work only in the worktree `.worktrees/race-design`, on the new branch `feat/plaza-race-launch` made from `origin/main` (5b8ea8f4 or later): `git switch -c feat/plaza-race-launch origin/main`.
  - Never use the main checkout. Never use bare `git stash`.
  - Merge `origin/main` again before the PR.
  - Every `gh` call passes `--repo likelion-campus/PokeTokenBar`.
- **Commits:** English Conventional Commits. Each ends with `Co-Authored-By: Claude Sonnet 5.5 <noreply@anthropic.com>` (implementers).
- **Swift and the scan rules**
  - Swift 6, SwiftPM, XCTest.
  - Shared sources under `Sources/PokeTokenBar/Team` import only `Foundation`/`Observation`, have no body-level `#if os`, and draw only through `PlazaStage`/`PlazaNode`/`PlazaSprite` (`SharedSourcesScanTests`).
  - Mac-only test files are listed in `Tests/PokeTokenBarTests/mac-only.txt`. `PlazaRaceRenderTests+Mac.swift` is already listed.
  - Hangul literals appear in `Sources/PokeTokenBar/Team` only in `TeamLocalization.swift` (`TeamLocalizationTests`). `TEAM.md`, the spec, `scripts/plaza-dev.sh` and tests are free. This plan adds no user-facing string.
- **Test style**
  - `@MainActor` test methods are `async`.
  - A test that builds `PlazaScene(` calls `pinPlazaClock(scene)`.
  - Shared tests compare rectangles only with `PlazaTestGeometry`.
  - Every `func test…` sits inside its `XCTestCase` class.
- **No `default:`** in a `switch` over tiles, floors, `PlazaGameKind`, `TeamMessage`, `PlazaRaceSignal.Action`, `PlazaRacePhase`, `PlazaRaceItem`, `PlazaRaceItem.Place` or `PlazaRaceHazards.Hit`.
- **Parity rows:** a member that `PokeTokenBarApp.swift` reads or calls has a row in `Tests/PopoverParity/members.txt`. A member it stops reading loses its row, because a stale row fails `PopoverParityScanTests`. Task 3 removes `PlazaWindowController.racesUnlocked` and keeps `startSoloRace`.
- **Wire:** nothing changes. There are no new fields, `TeamWire.protocolVersion` stays, and the kind stays `race`. Peer input rules are unchanged (stage 3 and 4 bounds).
- **Numbers:** course generation and every stage 1–4 number stay as they are, and the pinned course hashes must not move (see the gate before Task 3).
- **Idle cost:** today's. There is no new timer. The fixture race exists only inside the selftest and its tests. The Windows idle windows `plaza-closed-120s` and `plaza-covered-120s` must stay within `main`'s range (Task 5).
- **Art:** none new. Captures are of the real app or offscreen renders with sample names (하늘, 지아, 민수, 도윤 on the Mac; "Fixture N" on Windows), labelled as such. They never show a real plaza or real names.
- **No windows on the Mac:** never launch the app or open a window in tests or checks. Mac pictures are offscreen renders (`PlazaOffscreenRenderer` + `SpriteKitStage`) shown with `open -g <full path>`.
- **Windows-only files change this time** (`Platform/Windows/WindowsSelftestPlaza.swift`, `WindowsSelftestPlazaInput.swift`). They do not compile on the Mac. Check them three ways:
  1. Read the diff.
  2. `grep` each shared name they call against its declaration (the list is in Task 2).
  3. A `windows-app` run. Its PR trigger covers `Sources/PokeTokenBar/Platform/**`. On the branch before the PR, dispatch it with `gh workflow run windows-app.yml --repo likelion-campus/PokeTokenBar --ref feat/plaza-race-launch -f level=light -f fast=true`.

  The selftest runs in `windows-app.yml`, in the bundle selftest at both levels. `windows.yml` runs the shared unit tests on Windows for every PR, so the shared layout tests also meet DirectWrite widths there. The PR merges only after its `windows` and `windows-app` runs have finished green, because they are the only compile of the Windows-only files. A failure of the known flake `PlazaTreeControllerTests.testABigBodyStillHitsTheTreeWithATeammateOnlyBeside` is re-run once and logged in `docs/reference/defect-log.md` if it happens again.
- **Tests to run:** one `swift build`/`swift test` at a time. Before a task is done, run the stage 4 filter **F**, unchanged. It already matches every test this plan touches, including the Windows selftest's Mac-side tests in `PlazaRaceControllerTests`:

  ```
  swift test --filter 'PlazaRace|PlazaGame|PlazaAuction|PlazaChip|PlazaBerry|PlazaDraw|PlazaSnowball|PlazaPullUnder|PlazaDrag|PlazaTackle|PlazaHUDMenus|PlazaWindow|PlazaScene|TeamWire|TeamSession|TeamHostile|TeamRuntime|TeamTransport|SpriteKit|Mirror|Sweep|TeamLocalization|ScanTests|GuardTests|GateTests|TestIsolationTests|WindowsScanRootPathTests|UsageEnvironment|SharedSources|PopoverParity|ToolLaunchArgument|AppWiring'
  ```

  The release gate is the one full run.
- **TDD is literal.** Each task writes its tests first, runs them, and pastes the failing lines (the compile error or the assertion) into the task report as RED evidence before writing code. A test that only pins existing behaviour says so in its step and gets an injected fault instead.
- **Every new guard gets one injected fault** (named in its task) that makes its test fail, then is restored.

## Review Focus

1. **A teammate on an older app gets a race invitation.** This covers v2.5.638–v2.5.650 and pre-launch builds from `main`. The card says to update, Y does nothing, and nobody waits for them. A launched build meeting a later `race2` acts the same. Tests: Task 3 `testAPreLaunchBuildCannotJoinTheLaunchedRace`, `testAFutureRaceKindSaysUpdateAndYDoesNothing`; existing `PlazaChipTests.testAnInvitationOfAKindThisBuildDoesNotKnowCannotBeJoined`.
2. **Two ordinary builds race.** One opens the race from M and the other answers Y on its card, with no launch argument anywhere. Tests: Task 3 `testChoosingTheObstacleRaceOpensItForEveryone`, `testEveryBuildJoinsARace`. Every `PlazaRaceTeamControllerTests` test now runs with teammates that no longer unlock.
3. **The six-row M menu and the race's invitation in the 600×372 window**, with real and 1.5× text, at scale 1 and 2. Every row and rule line stays inside the window, and nothing overlaps or is cut. Test: Task 3 `testTheGameMenuWithSixGamesFitsTheSmallestWindow` and the invitation test without the unlock. These also run on Windows widths in `windows.yml`.
4. **My finish with two or eight runners, small and big windows, scale 1 and 2.** The big rank, "N초 남음", the pills and the bar stay inside the view and apart. Test: Task 1 `testTheFinishedScreenFitsWithTwoOrEightRunners`.
5. **The selftest's race left on the stage would poison the checks after it** (chat, Ctrl+W, close, handles, bytes). The race ends on every way out, its scene is released, and the plaza draws again. Tests: Task 2 `plaza.raceEnd`, and the Mac mirror `testTheRaceFixtureRunsAsATeamRaceThatSendsNothing`.

## File Structure

| File | Change |
|---|---|
| `Sources/PokeTokenBar/Team/Plaza/Race/PlazaRaceScene.swift` | `barsZ` loses `private` (T1) |
| `Sources/PokeTokenBar/Team/Plaza/Race/PlazaRaceHUD.swift` | `coverZ` loses `private` (T1) |
| `Tests/PokeTokenBarTests/PlazaRaceSceneTests.swift` | the finished-screen layout test; the cover test reads the constants (T1) |
| `Tests/PokeTokenBarTests/PlazaRaceRenderTests+Mac.swift` | `testWriteRaceScreenshot` (T1) |
| `Sources/PokeTokenBar/Team/Plaza/PlazaWindowController.swift` | `startRaceFixtureForTesting`, `raceFixtureGame` (T2); remove `racesUnlocked`, `hostGameForTesting` and the `offered` call (T3) |
| `Tests/PokeTokenBarTests/PlazaRaceControllerTests.swift` | the fixture's two Mac-side tests (T2) |
| `Sources/PokeTokenBar/Platform/Windows/WindowsSelftestPlazaInput.swift` | `plazaRaceChecks` (T2) |
| `Sources/PokeTokenBar/Platform/Windows/WindowsSelftestPlaza.swift` | call it after `plazaAuctionKeysCheck` (T2) |
| `assets/windows/SHOT-LIST.txt` | one line (T2) |
| `Sources/PokeTokenBar/Team/Plaza/PlazaGame.swift`, `PlazaGameView.swift`, `Race/PlazaRaceGame.swift`, `PokeTokenBarApp.swift`, `Tests/PopoverParity/members.txt`, `scripts/plaza-dev.sh` | the gate removed (T3) |
| `Tests/PokeTokenBarTests/PlazaGameTests.swift`, `PlazaGameControllerTests.swift`, `PlazaHUDMenusTests.swift`, `PlazaRaceTeamControllerTests.swift`, `PlazaRaceEngineTests.swift` | the menu and join tests (T3) |
| `TEAM.md`, `assets/screenshot-plaza-obstacle-race.png` (new), `assets/windows/plaza-obstacle-race.png` (new), `assets/windows/SHOTS.txt`, `docs/reference/windows-differences.md`, the spec | the documents (T4) |

---

### Task 1: Screen checks the reviews left, and the Mac capture harness

**Files:**
- Modify: `Sources/PokeTokenBar/Team/Plaza/Race/PlazaRaceScene.swift:23` and `Race/PlazaRaceHUD.swift:51` (visibility only)
- Test: `Tests/PokeTokenBarTests/PlazaRaceSceneTests.swift`, `Tests/PokeTokenBarTests/PlazaRaceRenderTests+Mac.swift`

**Interfaces:**
- Produces:
  - `PlazaRaceScene.barsZ` (internal `static let`, 20) and `PlazaRaceHUD.coverZ` (internal `static let`, 26). Only tests read them.
  - `PlazaRaceRenderTests.testWriteRaceScreenshot()`, which writes `screenshot-plaza-obstacle-race.png` into `PTB_PLAZA_SHOT_OUT` (Task 4 runs it).

- [ ] **Step 1: Write the tests.**
  - `testTheFinishedScreenFitsWithTwoOrEightRunners` (Review Focus 4), in `PlazaRaceSceneTests` next to `testEightLongNamesFitTheSmallestWindow`. Loop over sizes `[small, big]`, backings `[1, 2]` and players `[2, 8]`:
    - Build a `teamRig(players:size:)` with the rivals still running on rows ahead and behind.
    - Hold ↑ until `runner.finishedAt != nil`, as `testAfterMyFinishTheCameraFollowsTheLeadingRunnerStillRunning` does. Then frame +100 ms.
    - `hudTexts.center` is not nil (the big rank).
    - Every `hudTextFrames` rect is inside `viewRect`, and no two overlap.
    - Every `hudPillFrames` rect is inside `viewRect`, none overlaps another, and none overlaps a non-empty `hudBarFrame`.
  - In `testABlackoutCoversRivalsNamesButNotTheHUD`, replace the literal: `XCTAssertLessThan(cover.zPosition, min(PlazaRaceScene.barsZ, PlazaRaceHUD.coverZ), "under the bars and the HUD")`.
  - `testWriteRaceScreenshot` skips without `PTB_PLAZA_SHOT_OUT`, as `PlazaAuctionTableRenderTests.testWriteReadmeScreenshot` does. With it set, the test does the following:
    - Builds a `PlazaRaceScene` on a `SpriteKitStage(size: 960×640)` at backing 1, `mode: .team(game: "shot", round: 3, seat: 0, players: 4, stage: 2)`, nickname "하늘". Rivals are 지아, 민수 and 도윤.
    - Pictures come from `PlazaRenderScenes.realFrames(_:)` when `PTB_PLAZA_RENDER_SPRITES` points at the local sprite cache (Pikachu 25 and three others). Otherwise it uses the `PlazaRenderScenes.frames(_:)` blocks and prints which it used.
    - Holds ↑ through frames until mid-course. Gives the rivals told tiles on screen, one with `stunned: true`, and gives me `.sprint`.
    - Renders one pass with `PlazaOffscreenRenderer` and writes the PNG.
    - Picks the seed and the moment so the picture shows at least two obstacle kinds, three rivals (one with stars), the progress bar with four markers, and the hint ending "Z 질주".
- [ ] **Step 2: Run** `swift test --filter 'PlazaRaceSceneTests/testTheFinishedScreenFits|PlazaRaceSceneTests/testABlackoutCovers'`.
  - Expected: FAIL to compile (`barsZ` and `coverZ` are private). Paste the errors as RED.
  - The finished-screen test pins existing layout. If it passes once things compile, record that in place of RED. If it fails, fix the layout in `PlazaRaceScene.placeTexts`/`placeTeamHUD` and record the failure as RED.
- [ ] **Step 3: Implement:** drop `private` from `PlazaRaceScene.barsZ` and `PlazaRaceHUD.coverZ`. No value changes.
- [ ] **Step 4: Run** the Step 2 filter. Expected: PASS. Then run `PTB_PLAZA_SHOT_OUT=<scratchpad>/shot swift test --filter PlazaRaceRenderTests/testWriteRaceScreenshot` (add `PTB_PLAZA_RENDER_SPRITES=<sprite cache dir>` if the cache exists). Look at the PNG with the Read tool. It is a harness, so this look replaces RED.
- [ ] **Step 5: Inject two faults, one at a time.**
  1. Multiply the finished rank's text scale by 4 in `placeTexts`. The finished test fails.
  2. Set `darkZ` to 21. The cover test fails.

  Restore both. Run **F**. Expected: PASS.
- [ ] **Step 6: Commit** `test(team): check the race's finished screen and add the race screenshot harness`

---

### Task 2: The Windows selftest drives a fixture race

**Files:**
- Modify: `Sources/PokeTokenBar/Team/Plaza/PlazaWindowController.swift` (right after `startSoloRace`, `:3008`)
- Test: `Tests/PokeTokenBarTests/PlazaRaceControllerTests.swift`
- Modify (Windows only): `Sources/PokeTokenBar/Platform/Windows/WindowsSelftestPlazaInput.swift` (after `plazaAuctionKeysCheck`), `WindowsSelftestPlaza.swift:291` (the call)
- Modify: `assets/windows/SHOT-LIST.txt`, adding `plaza-obstacle-race.png | windows-app | plaza-obstacle-race.png`

**Interfaces — Produces:**

```swift
// PlazaWindowController
/// The game id the fixture's scene and its rivals' runs carry.
static let raceFixtureGame = "fixture-race"
/// The Windows selftest's race (and its Mac test): a team scene of `seed`'s round 1 running at once (`presentRace(_:runningAt: uptime())`),
/// me in seat 0 of `rivals.count + 1`, `rivals` set as given, the plaza's season ball for V. No game is behind it and `teamRace` stays nil,
/// so game steps leave it, `onSignal`/`onRun` are nil (nothing reaches the session), and `endRace()` ends it. Nothing without a scene or a tile sheet.
func startRaceFixtureForTesting(seed: UInt64, rivals: [PlazaRaceRival])

// WindowsSelftest (Windows only)
@MainActor static func plazaRaceChecks(_ r: Recorder, _ c: PlazaWindowController, _ shell: WinPlazaWindow, _ hwnd: HWND) async
```

The selftest sequence, shared by both Mac tests and the Windows check. "My tile" is `c.raceScene?.runner.tile`.
1. **Start.** Call `startRaceFixtureForTesting(seed: 7, rivals:)` with three rivals "Fixture 1…3" in seats 1–3. Their runs carry `raceFixtureGame`, round 1, facing up. Fixture 1 stands on its start tile, Fixture 2 two rows ahead with `stunned: true`, and Fixture 3 four rows ahead. Give me `.sprint`, so the hint ends "Z 질주". My runner and the rivals get FIXTURE block frames, one colour each (`race.setCharacter`, `race.setRivalFrames`), so the capture never depends on a downloaded sprite. Pump 0.6 s. This state is the capture.
2. **Arrows.** Move all three rivals ten rows ahead of my tile. For ↑, ↓, ← and → in that order:
   - Hold the key 0.3 s. The tile moved at least one tile that way.
   - 0.25 s after release, note the tile. 0.4 s later it is the same (the release stopped me).
   - Nothing was sent.
3. **C, V, Space, Z.** Move Fixture 1 to the tile right of mine (I face right after →). Set `race.onSignal` to record each action. Then, with 0.4 s between steps:
   - C: one tap, then one 0.9 s hold;
   - V: one tap;
   - Space: one tap;
   - Z: `giveItemForTesting(.roll)`, then one tap.

   The recorded actions are exactly `[.tackle, .tackle, .hit, .overtake, .roll]`, and `heldItem == nil`.
4. **End.** Keep a weak reference to the race scene, call `c.endRace()` and pump 0.3 s. Then:
   - `!c.isRacing`;
   - `c.scene?.stage.delegate === c.scene` (the plaza has its stage back);
   - the weak reference is nil;
   - the plaza presents frames again.

- [ ] **Step 1: Write the failing Mac-side tests** in `PlazaRaceControllerTests`. They use the existing world with sessions and drive keys through `race.stageKeyDown/stageKeyUp` with frames on the injected `up`.
  - `testTheRaceFixtureRunsAsATeamRaceThatSendsNothing` (Review Focus 5):
    - After start: `c.isRacing`, `c.scene?.stage.delegate === c.raceScene`, and a ↑ held from the first frame moves the runner within 0.3 s (no countdown).
    - After 40 s of controller steps, as `testASoloRunStaysWhileNoRaceSeatsMe` steps, `c.raceScene` is the same instance.
    - C next to a rival leaves `w.me.transport.sent.count` unchanged and `makePresence().gameRun == nil`.
    - Sequence step 4 holds.
  - `testTheFixturesKeysReachTheRacesOwnGuards`: sequence steps 2 and 3. The 0.9 s hold is one key-down followed by `isRepeat: true` events every 0.05 s, then one key-up.
- [ ] **Step 2: Run** `swift test --filter PlazaRaceControllerTests`. Expected: FAIL to compile (no `startRaceFixtureForTesting`). Paste the errors as RED.
- [ ] **Step 3: Implement** `startRaceFixtureForTesting` and `raceFixtureGame` in `PlazaWindowController.swift`. Build the scene as `syncRace` does (`mode: .team(game: raceFixtureGame, round: 1, seat: 0, players: rivals.count + 1, stage: evolutionStage())`, `me: memberID()`), call `race.setThrowBall(scene.currentBall)`, `presentRace(race, runningAt: uptime())`, then `race.setRivals(rivals)`.
- [ ] **Step 4: Run** the Step 2 filter. Expected: PASS.
- [ ] **Step 5: Inject two faults, one at a time.**
  1. The fixture sets `teamRace = (raceFixtureGame, 1)`, so `syncRace` ends it. The first test fails at "the same instance".
  2. The fixture wires `onSignal` to `session?.sendRace`. The first test fails at "sent.count".

  Restore both.
- [ ] **Step 6: Write `plazaRaceChecks`** in `WindowsSelftestPlazaInput.swift`, shaped as `plazaAuctionKeysCheck`. It reuses that file's `tap`, `pumpFor`, `forceForeground` and `onCI`.
  - `defer { c.endRace() }`, and set `router.forwardToStage = true`.
  - **`plaza.raceShot`** (CI and PC): run sequence step 1. Block frames are made as in `WindowsSelftestPlazaRender.shoot`'s `blockFrames`. Draw and write `plaza-obstacle-race.png` with `shell.drawForTesting()`, `shell.frameRGBAForTesting()` and `writeFrame`. It passes when:
    - `c.isRacing`;
    - the stage's delegate is the race;
    - `shell.stats.presents` and `race.updateCount` both grew during the 0.6 s;
    - the frame was written.

    The detail line reports the counts.
  - **`plaza.raceKeys`** (CI only; off CI it adds a pass with "skipped: real keys are injected on CI only; the PC checklist has the arrows, C, V, Space and Z on the course"): run sequence steps 2 and 3 with real keys (`tap(code, hold:)`). The detail line lists the tiles before and after each arrow, the tiles while stopped, and the recorded actions.
  - **`plaza.raceEnd`** (CI and PC): run sequence step 4.
  - The call in `WindowsSelftestPlaza.swift`, after `plazaAuctionKeysCheck`: `// plaza.raceShot / raceKeys / raceEnd: a fixture team race on the stage (the course capture; arrows, C, V, Space and Z with real input on CI).`
- [ ] **Step 7: Check the Windows-only code without a Windows compiler.**
  - Read the diff.
  - `grep` each shared name it calls against its declaration: `startRaceFixtureForTesting`, `raceFixtureGame`, `raceScene`, `isRacing`, `endRace`, `scene`, `stage.delegate`, `PlazaRaceRival.init(id:seat:nickname:color:run:)`, `PlazaRaceRun.init(game:round:tile:facing:stunned:…)`, `runner`, `heldItem`, `giveItemForTesting`, `setRivals`, `setRivalFrames`, `onSignal`, `updateCount`, `PlazaCharacterFrames(front:back:)`.
  - `grep` the shell calls against `WinPlazaWindow`: `drawForTesting`, `frameRGBAForTesting`, `surfaceForTesting?.windowStats`, `stats.presents`, `input`.
- [ ] **Step 8: Run F.** Expected: PASS. **Commit** `test(team): drive a fixture obstacle race in the Windows selftest`.
- [ ] **Step 9 (controller):** push the branch and dispatch `windows-app` at level light (the command in Global Constraints). Read `plaza.raceShot`, `plaza.raceKeys` and `plaza.raceEnd`, and look at `plaza-obstacle-race.png` from the artifact. A failure is fixed forward in this task.

---

### Task 3: The race goes live: in every menu, joinable by every new build

The last code task. The gate before Task 3 must be met.

**Files:**
- Modify:
  - `Sources/PokeTokenBar/Team/Plaza/PlazaGame.swift:431-444`: delete `racesUnlocked`. `joinableKind(_ raw:)` returns `PlazaGameKind(rawValue: raw)` and keeps its doc line about the update card.
  - `Race/PlazaRaceGame.swift:175-180`: delete `PlazaGameKind.offered`.
  - `PlazaGameView.swift:9`: `var kinds: [PlazaGameKind] = PlazaGameKind.allCases`.
  - `PlazaWindowController.swift`: delete `racesUnlocked` (`:2995-2996`), the `menu.kinds = …` line in `openGameMenu` (`:1576`), and `hostGameForTesting` (`:2106-2110`).
  - `PokeTokenBarApp.swift:201-202`: delete the line and its comment.
  - `Tests/PopoverParity/members.txt`: delete the `racesUnlocked` row.
  - `scripts/plaza-dev.sh`: drop `--race-unlock` from `ARGS` and the header line about it. In the "같이" message, say that the M menu offers the race in every build. `race` still adds `--race-solo`.
- Test: `PlazaGameTests.swift`, `PlazaGameControllerTests.swift`, `PlazaHUDMenusTests.swift`, `PlazaRaceTeamControllerTests.swift`, `PlazaRaceEngineTests.swift`

**Interfaces — Produces:** `PlazaGameMenu().kinds == PlazaGameKind.allCases` (`[.bomb, .draw, .berry, .chip, .auction, .race]`). `PlazaGameEngine.joinableKind` takes every kind this build knows. No `racesUnlocked` exists anywhere.

- [ ] **Step 1: Write the failing tests and edit the old ones.**
  - **`PlazaGameTests`**
    - `testTheMenuOffersEveryGame` replaces `testTheMenuOffersTheRaceOnlyWhenUnlocked`: `PlazaGameMenu().kinds == [.bomb, .draw, .berry, .chip, .auction, .race]` and `== PlazaGameKind.allCases`.
    - `testEveryBuildJoinsARace` replaces `testOnlyAnUnlockedBuildJoinsARace`: a fresh engine gives `joinableKind("race") == .race`, learns a race invitation, and a yes makes `joined == s.id`.
    - `testAPreLaunchBuildCannotJoinTheLaunchedRace` (L4, Review Focus 1). It pins the wire, so it passes before and after; its fault is in Step 5.
      - It holds a private frozen copy of the pre-launch rule: `PlazaGameKind(rawValue: raw).map { $0 != .race } ?? false`. A comment cites 5b8ea8f4 `PlazaGame.swift:441-443`, spec §8 and §10, and says that any later change to course or movement numbers needs `race2`.
      - An engine opens `.race`. Its encoded state has `"kind" == "race"`, and the frozen rule returns false for that kind.
  - **`PlazaGameControllerTests`**
    - In `testMOpensTheMenuWithTheRulesAndChoosingOpensAGameEveryoneSees`, expect six kinds.
    - `testChoosingTheObstacleRaceOpensItForEveryone` (Review Focus 2), shaped as `testChoosingTheNumberAuctionOpensItForEveryone`: M, ↓ five times, Space. Then:
      - kind `"race"`;
      - the teammate's Mac got it;
      - my card's first three lines are exactly spec §3.9's text: "장애물을 피해 위로 달려요 · 코스는 매번 달라요", "C 밀치기 · V 던지기 · 스페이스 앞지르기 · Z 아이템", "3라운드 점수 합으로 이겨요 · 마지막 라운드는 두 배 · 한 판 3분". Only line [1] is pinned literally today (`TeamLocalizationTests`);
      - the teammate's card, made by `PlazaGameView.make` from its ordinary engine, shows the three rule lines and buttons `["join", "decline"]`.
  - **`PlazaHUDMenusTests`**
    - Rename `testTheGameMenuWithFiveGamesFitsTheSmallestWindow` to `testTheGameMenuWithSixGamesFitsTheSmallestWindow`. It uses `PlazaGameMenu()` and also asserts `"\(l.plazaRaceGameName) 열기"` is a whole row (Review Focus 3).
    - In `testTheInvitationOfEveryGameFitsTheSmallestWindow`, delete `engine.racesUnlocked = true`.
  - **`PlazaRaceTeamControllerTests`**
    - `Node.init` no longer sets `racesUnlocked`, and `world()` loses its `unlocked:` parameter.
    - `testAnOrdinaryBuildSeesAnUpdateCardForARace` becomes `testAFutureRaceKindSaysUpdateAndYDoesNothing`. `b` publishes a `PlazaGameState(id: …, kind: "race2", host: b, opensAt: now)` through `b.session.updateGame(_:join:run:)`. Then:
      - my card is `[l.plazaGameUpdateNote]`;
      - Y leaves `makePresence().gameJoin == nil`;
      - after the recruiting time there is no race scene.
    - `testAnUnlockedBuildOffersTheRaceInTheMenu` becomes `testAnOrdinaryBuildOffersTheRaceInTheMenu`.
    - `testTheRaceClockRunsOnWhileTheWindowIsCovered` opens the race with M then `chooseGame(index: PlazaGameKind.allCases.firstIndex(of: .race)!)` instead of `hostGameForTesting` (L3).
  - **`PlazaRaceEngineTests`:** delete `e.racesUnlocked = true` (`:37`).
- [ ] **Step 2: Run** `swift test --filter 'PlazaGameTests|PlazaGameControllerTests|PlazaHUDMenusTests|PlazaRaceTeamControllerTests|PlazaRaceEngineTests'`. Expected: these fail:
  - the six-kind assertions;
  - `testEveryBuildJoinsARace` (`joinableKind` returns nil);
  - `testChoosingTheObstacleRaceOpensItForEveryone`, because five rows wrap ↓×5 to the bomb;
  - the team controller tests whose teammates can no longer join.

  Paste the first failures as RED.
- [ ] **Step 3: Implement** the deletions and changes in the Files list.
- [ ] **Step 4: Run** the Step 2 filter. Expected: PASS. Then run `swift test --filter PlazaRaceTeamControllerTests/testTheRaceClockRunsOnWhileTheWindowIsCovered` five times. Expected: PASS every time. Then run `PopoverParity|AppWiring`. Expected: PASS (no stale row).
- [ ] **Step 5: Inject three faults, one at a time.**
  1. `joinableKind` refuses `.race` again. `testEveryBuildJoinsARace` fails.
  2. `PlazaGameMenu.kinds` drops `.race`. `testTheMenuOffersEveryGame` fails.
  3. `PlazaGameKind.race`'s raw value becomes `"race1"`. `testAPreLaunchBuildCannotJoinTheLaunchedRace` fails.

  Restore all three. Run **F**. Expected: PASS. Run `grep -rn "racesUnlocked\|race-unlock\|hostGameForTesting\|offered(" Sources Tests scripts`. Expected: nothing.
- [ ] **Step 6: Commit** `feat(team): offer the obstacle race in the plaza minigame menu`

---

### Task 4: The documents

**Files:**
- Create: `assets/screenshot-plaza-obstacle-race.png`, `assets/windows/plaza-obstacle-race.png`
- Modify: `TEAM.md`, `assets/windows/SHOTS.txt`, `docs/reference/windows-differences.md`, `docs/superpowers/specs/2026-12-11-plaza-obstacle-race-design.md`

- [ ] **Step 1: The Mac capture.** Run `PTB_PLAZA_SHOT_OUT=<repo>/assets [PTB_PLAZA_RENDER_SPRITES=<sprite cache dir>] swift test --filter PlazaRaceRenderTests/testWriteRaceScreenshot`. Look at `assets/screenshot-plaza-obstacle-race.png`.
- [ ] **Step 2: The Windows capture.**
  - Take the newest successful `windows-app` run on this branch's head, or dispatch one at level light.
  - Run `scripts/import-windows-shots.sh <run id>`.
  - Keep only `plaza-obstacle-race.png` and its `SHOTS.txt` line (L10). `git restore` every other changed file under `assets/windows/`.
  - Look at the capture.
- [ ] **Step 3: `TEAM.md`.** Take the numbers from `PlazaRace` now (L8).
  - **The M row (line 203):**
    - The menu lists six games ("…, "숫자 경매", "장애물 달리기" 여섯 가지").
    - After the auction's images, add a "장애물 달리기:" paragraph in user words, using the facts of spec §3–§6:
      - **The match:** 2–8 runners; three rounds, each on a new course; bottom to top; side by side at the start, then 3-2-1.
      - **Running:** arrows, one tile in 0.2 s. Runners block each other, and an arrow toward a blocked side only turns me. The last runner is 15% faster.
      - **The course:** the floors and obstacles in one sentence each.
      - **Water and pits:** you swim through, and C pulls under. V and Space do not work there.
      - **Getting hit:** you are knocked back and stop, three stars circle over your head, and you blink for 2 s of protection.
      - **C, V and Space:** C and V as in the plaza, and their victim stops 1 s. Space overtakes once every 3 s, and the runner you overtake cannot do it for 1.5 s.
      - **Boxes and items:** four box rows; a box stays on others' screens; one item per row; one held at a time; gone at the round's end; Z uses it. Describe the six items, and that being behind gives stronger ones.
      - **Round end and scoring:** everyone arrived, 20 s after the first finish, or 90 s. Points n…1, the last round double, and the tie rules. The round board shows 5 s and the final board 8 s (Space or Esc closes it, then both keys are dropped for 1 s).
      - **The HUD:** round and time, "지금 N등", the progress bar and the key hint.
      - **Watchers:** they keep the plaza, see "진행 중 · 2라운드" and get the result banner. The course is not shown to them.
      - **Chat:** Enter chats. Bubbles show only over runners, and a watcher's line goes to the log.
      - **Leaving and covering:** closing the plaza leaves the race for good ("나감"), and the race ends below two runners. A covered or minimized window releases the keys, and others can pass through you meanwhile.
      - **Other keys:** they do nothing during the race. The plaza's close key leaves.
      - **Reduce Motion:** no shake or flash, and the stars hold still.
      - **Mac and Windows play together.**
      - **The limits of spec §12.**
      - **Sample names:** 하늘, 지아, 민수.
    - Two images, each labelled as the other games' are:
      - `![장애물 달리기, 4명이 달리는 코스. … 샘플 데이터, 오프스크린 렌더링](assets/screenshot-plaza-obstacle-race.png)`. Say "색 블록" in the label if the blocks were used.
      - `![장애물 달리기 코스. 샘플 팀원(색 블록), Windows CI 러너에서 찍은 화면](assets/windows/plaza-obstacle-race.png)`.
  - **"팀원에게 보이는 것":** add a "장애물 달리기 판:" line after the auction's. It lists:
    - the shared state: the seed (every PC makes the same course), each finished round's marks by seat (finish time on the runner's own clock, or the row reached), the seats out, and the step;
    - my run on my presence: game, round, course tile, facing, stunned, protected, away, shielded and finish time. The plaza tile is unchanged;
    - the one-shot moves: tackle, pull, throw, overtake, roll, bomb, blackout, and swap with its answer. Each carries target, direction, tiles, tile, and the blackout's targets.
  - **"알려진 한계":** after the auction's line ("미니게임은 알지만 숫자 경매는 모르는 버전…"), add "미니게임은 알지만 장애물 달리기는 모르는 버전(v2.5.638부터 v<L9>까지)의 팀원에게는 초대 카드가 "○○님의 새 미니게임"과 "앱을 업데이트하면 참가할 수 있어요"(닫기 단추 "N 닫기")로 뜹니다. 참가할 수 없고 코스는 보이지 않습니다. 다른 다섯 게임은 그대로 됩니다."
- [ ] **Step 4: `docs/reference/windows-differences.md`:**
  - Add the L11 row under "Look": "At a display scale that is not a whole number (125 %, 150 %) the pixels of the plaza and the race course can be of uneven size | Windows display scaling; the Mac's scales are whole (race spec §11)".
  - Add "the plaza obstacle race" to "Last reviewed against".
  - Compare the Windows capture with the Mac render. Any other difference gets its row with its reason.
- [ ] **Step 5: The spec.**
  - Add one dated line under `- 상태:`: stage 5 merged, offered in the M menu.
  - Write any §3 number that differs from `PlazaRace` into §3 (§14).
- [ ] **Step 6: Run F.** Expected: PASS.
- [ ] **Step 7: Commit** `docs(team): describe the obstacle race and add its Mac and Windows captures`
- [ ] **Step 8: Run** `python3 scripts/team_docs_check.py` on the committed head. It reads commits only, so it must run after Step 7. Expected: exit 0 (warnings allowed); both groups have a new capture added since v2.5.650. If it stops, add what it names and commit again.

---

### Task 5: Before the release, and the owner's turn

- [ ] **Step 1:** `git fetch origin && git merge origin/main`. Then run **F**. Expected: PASS.
- [ ] **Step 2 (controller): Open the PR** per `.agents/skills/prepare-pr/SKILL.md`, with the English title `feat(team): add the obstacle race to the plaza minigames`. `UI changes` gets four images:
  - the M menu before (five rows) and after (six rows) at 600×372. These are offscreen renders of `PlazaMenuPanel`, made as `testTheGameMenuWithSixGamesFitsTheSmallestWindow` renders it, labelled sample data;
  - the Mac capture;
  - the Windows capture.
- [ ] **Step 3 (controller): Windows on the final head.**
  - Dispatch `gh workflow run windows-app.yml --repo likelion-campus/PokeTokenBar --ref feat/plaza-race-launch -f level=full -f fast=false`.
  - Read `plaza.raceShot`, `plaza.raceKeys` and `plaza.raceEnd`.
  - Compare `plaza-closed-120s` and `plaza-covered-120s` with `main`'s latest full run. They must be within its range.
  - Read the PR's `windows` and Mac `build-test` checks.
  - Merge only when every check has finished green.
- [ ] **Step 4 (controller): The owner's turn.** Show both captures with `open -g <full paths>`. Ask in Korean about:
  - the three stage 3 taste items:
    - eight long names overlap at the start under "출발!";
    - "퍽!" is small and sits on a name plate;
    - a gate's top lip covers a runner's legs;
  - the stage 4 ice-slide sibling, where `stopped`/`hold` keep a slide or a one-tile door push under way (visual only);
  - ruling T2-1 (sprint also times the step out of the water);
  - rulings L1, L2, L4 and L9.

  A fix the owner asks for is a follow-up PR before the release.
- [ ] **Step 5: What must be true before `scripts/team-release.sh` runs** (the controller's release step, per `docs/reference/team-release.md` and `CLAUDE.md`):
  1. This PR is merged.
  2. The Mac `build-test` result of every PR merged since v2.5.650 (#431, #432, #433, this one) has been read and is green (`gh run list --repo likelion-campus/PokeTokenBar --workflow ci.yml`).
  3. Step 3's full `windows-app` run is green, including the three race results and the idle windows.
  4. `python3 scripts/team_docs_check.py` exits 0 on `main`.
  5. No other release is in flight: `VERSION` on `origin/main` is a published tag, and no bump PR is open.
  6. The notes follow `docs/reference/team-release-notes-template.md`. New is the obstacle race (#431–#433 and this PR) on Mac and Windows. Contributors are checked against those PRs' authors.
- [ ] **Step 6 (after the release):** tell the owner what only people can check (§9):
  - one race with a Mac and a Windows PC;
  - one race with close to eight runners: lag, whether blocking and shoving feel fair, whether the leader is caught too easily, whether comebacks happen, and whether anyone lags on purpose.
