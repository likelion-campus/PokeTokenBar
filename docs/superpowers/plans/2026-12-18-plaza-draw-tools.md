# Draw quiz tools upgrade Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give the drawing quiz's drawer 16 pen colours, a fill bucket, and pen/eraser sizes small·medium·large, laid out as the owner's pick (colours right of the canvas, two tool rows below), and keep older apps out of games that use them (kind `draw2`).

**Architecture:** The shared canvas (`PlazaDrawCanvas`) grows to 17 values and a fill; the palette grows to 17 colours. The kind becomes `draw2` with the older `draw` games carried whole as `legacyDraw` (the `chip2`/`legacyChip` pattern). The panel model gains a tool and two remembered widths; the panel lays out candidate 2. A fill is sent to teammates as an immediate snapshot through the existing `TeamDraw.Op.snapshot`; the wire format does not change.

**Tech Stack:** Swift 6, SwiftPM, XCTest. Shared code in `Sources/PokeTokenBar/Team` (Foundation + Observation only), built for macOS and Windows.

**Spec:** `docs/superpowers/specs/2026-12-18-plaza-draw-tools-design.md` (Korean). Read it before starting any task.

## Global Constraints

- Work only in the worktree `/Users/simu/Documents/GitHub/PokeTokenBar/.worktrees/draw-tools` (branch `feat/draw-tools`). Never touch the main checkout. Never use bare `git stash`.
- Never launch the app, open windows or take keyboard focus. Pictures come from offscreen XCTests only.
- Code under `Sources/PokeTokenBar/Team` imports only Foundation and Observation.
- Hangul string literals live only in `Sources/PokeTokenBar/Team/TeamLocalization.swift` (`TeamLocalizationTests.testTeamSourcesHaveNoHangulLiterals` scans Sources). Tests read copy through `L(.ko)`.
- No `default:` in a switch over a game enum (`PlazaGameKind`, the new `PlazaDrawModel.Tool`).
- Do not change `TeamDraw`, `TeamDraw.Op`, `TeamWire.protocolVersion`, or any game number (canvas 96×64, draw seconds, points).
- Palette by canvas value (spec 3.1): 0 paper `0xF6F1E3`; 1–8 unchanged; 9 `0x8B8794` (gray), 10 `0xF28DB2` (pink), 11 `0xF6C49B` (apricot), 12 `0xFFFFFF` (white), 13 `0x9CD65B` (light green), 14 `0x86CDEB` (sky), 15 `0x2D3C7A` (navy), 16 `0x2BA59B` (teal).
- Widths: pen `[1, 3, 5]`, eraser `[3, 5, 9]` (small, medium, large). Turn start: tool pen, colour 1, pen width 3, eraser width 5.
- Commits in English, Conventional Commits, ending with `Co-Authored-By: <your model> <noreply@anthropic.com>`.
- Plaza test filter (run before reporting a task done):
  `swift test --filter 'PlazaFlag|PlazaGame|PlazaRace|PlazaAuction|PlazaChip|PlazaBerry|PlazaDraw|PlazaHUDMenus|PlazaWindow|PlazaScene|PlazaActor|PlazaPhoto|PlazaTree|PlazaCard|TeamWire|TeamSession|TeamHostile|TeamRuntime|SpriteKit|Mirror|Sweep|TeamLocalization|ScanTests|GuardTests|GateTests|TestIsolationTests|WindowsScanRootPathTests|UsageEnvironment|SharedSources|PopoverParity|ToolLaunchArgument|AppWiring'`

## Review Focus

1. A fill on an empty canvas floods all 6,144 cells without recursion and returns true (Task 1 test).
2. A second fill click on a region already that colour changes nothing and sends nothing (Task 3 and Task 4 tests).
3. A fill press while the board does not let me draw, or under a cover, fills nothing and reports nothing (Task 3 test).
4. A guesser's panel is exactly as wide as the drawer's in the same window, at 600×372 and 960×640 (Task 3 test).
5. In the smallest window the drawer's cell is exactly today's at every scale: 2 px at 1x, 2 px at 1.25x, 3 px at 1.5x, 4 px at 2x (measured on main 3a49fd74 and on the candidate-2 spike; Task 3 test).
6. An older app (v2.5.655 or older, which does not know `draw2`) relays the ended quiz without its payload before the drawer's own copy arrives: the ranking card must still show, with the scores, once the full copy arrives (Task 2 test).

---

### Task 1: Canvas values, widths, fill and palette

**Files:**
- Modify: `Sources/PokeTokenBar/Team/Plaza/PlazaDrawCanvas.swift`
- Modify: `Sources/PokeTokenBar/Team/Plaza/PlazaDraw.swift` (palette + its doc comment)
- Modify: `Sources/PokeTokenBar/Team/TeamLocalization.swift` (`plazaDrawColorName` for 1...16: "검정", "빨강", "주황", "노랑", "초록", "파랑", "보라", "갈색", "회색", "분홍", "살구", "흰색", "연두", "하늘", "남색", "청록")
- Test: `Tests/PokeTokenBarTests/PlazaDrawCanvasTests.swift`

**Interfaces:**
- Produces: `PlazaDrawCanvas.colorCount == 17`; `static let penWidths = [1, 3, 5]`, `static let eraserWidths = [3, 5, 9]`, `static let widths: Set<Int>` = their union; `@discardableResult mutating func fill(x: Int, y: Int, color: Int) -> Bool`; `PlazaDraw.palette.count == 17`.

- [ ] **Step 1: Write the failing tests** in `PlazaDrawCanvasTests`:
  - `testAFillChangesTheRegionUpToItsBorderAndNotAcrossDiagonals`: draw a closed thin square (color 1, width 1) with corners (10,10)–(20,20); `fill(x: 15, y: 15, color: 14)` returns true; (15,15) and (11,11) are 14; (5,5) is 0; the border cells stay 1. Then draw two cells touching only at a corner (a width-1 stroke from (40,40) to (41,41) is a diagonal line): fill at (40,41) with 3 leaves (41,40) at 0 → assert the fill did not cross the diagonal line.
  - `testAFillOnAnEmptyCanvasCoversEveryCell`: `fill(x: 0, y: 0, color: 16)` → true; every cell is 16.
  - `testAFillThatChangesNothingOrIsOutOfBoundsReturnsFalse`: fill the same spot twice with 5 → second returns false; `fill(x: -1, …)`, `fill(x: 96, …)`, `fill(y: 64, …)`, `color: 17`, `color: -1` → false and the canvas is unchanged.
  - `testTheNewWidthsAndColoursAreAccepted`: `stroke(…, color: 16, width: 9)` true; `width: 7` false; `color: 17` false; `PlazaDrawCanvas.widths == [1, 3, 5, 9]`.
  - Extend `testUnpackingRejectsTheWrongSizeAndBadColours` or add a test: a canvas holding colour 16 round-trips through `packed()`/`init(packed:)`; a packed run of colour 17 is rejected.
  - Adjust `testABadStrokeDrawsNothing` if it uses colour 9 or width 9 as invalid examples (they are valid now).
- [ ] **Step 2: Run** `swift test --filter PlazaDrawCanvasTests` → the new tests fail (no `fill`, colour 16 rejected).
- [ ] **Step 3: Implement.** `fill` is an iterative 4-neighbour flood (an explicit stack or queue, no recursion) over the cells equal to the start cell's value; same validation of colour range as `stroke`. Palette and colour names as in Global Constraints; update the comments that say "nine colours"/"1...8".
- [ ] **Step 4: Run** `swift test --filter 'PlazaDrawCanvasTests|PlazaDrawTests|TeamLocalization'` → pass.
- [ ] **Step 5: Commit** `feat(team): add a fill and eight more pen colours to the quiz canvas`.

### Task 2: Open the quiz as `draw2` and carry older `draw` games whole

**Files:**
- Modify: `Sources/PokeTokenBar/Team/Plaza/PlazaGame.swift`
- Modify: `Sources/PokeTokenBar/Team/TeamLocalization.swift` (`plazaGameName(ofKind:)`)
- Modify: `Sources/PokeTokenBar/Team/Plaza/PlazaGameView.swift` (the host-outdated note condition)
- Test: `Tests/PokeTokenBarTests/PlazaDrawTests.swift`, `Tests/PokeTokenBarTests/PlazaDrawControllerTests.swift`, and the tests that build a quiz state with the literal kind `"draw"` (`PlazaDrawTests.swift:114`, `PlazaGameTests.swift:700`, `PlazaGamePanelTests.swift:96`) → use `PlazaGameKind.draw.rawValue`.

**Interfaces:**
- Produces: `PlazaGameKind.draw.rawValue == "draw2"`; `static let legacyDraw = "draw"`; `PlazaGameState.legacyDraw: PlazaDrawState?` encoded under `"draw"` while `draw` is encoded under `"draw2"`.

Mirror every `legacyChip` touch point (read `git show cd14cc02 -- Sources/PokeTokenBar/Team/Plaza/PlazaGame.swift` and the tests at `PlazaChipTests.swift:500-600`): the kind's doc comment, `CodingKeys`, the recruiting guard in `accepted`, an `accepted` block that checks `legacyDraw` with `PlazaDraw.accepted(_:players:)` when the kind is `legacyDraw` and requires it nil otherwise, `precedes` (ordering keys via `PlazaDraw.keys`, and the equal-payload short cut), `dropAbandoned`'s payload list, `plazaGameName(ofKind:)` (legacy draw → `plazaGameName(.draw)`), and the invitation's `plazaGameHostOutdatedNote` condition.

- [ ] **Step 1: Write the failing tests** in `PlazaDrawTests` (a new `// MARK: - Older versions` section modelled on the chip ones):
  - `testTheQuizIsKindDraw2WithItsPayloadUnderDraw2`: raw value `"draw2"`; `PlazaGameKind(rawValue: PlazaGameKind.legacyDraw)` is nil; an encoded state with a `draw` payload has key `"draw2"` and no key `"draw"`.
  - `testAnOlderHostsQuizCannotBeJoinedAndSaysSo`: an invitation of kind `"draw"` → `joinableKind` nil, the card line is `plazaGameHostOutdatedNote`, `plazaGameName(ofKind: "draw")` is the quiz's name.
  - `testAnOlderHostsRunningQuizIsCarriedWhole`: JSON an older app sends (kind `"draw"`, payload under `"draw"`) decodes into `legacyDraw`, survives `PlazaGame.accepted`, and re-encodes with kind `"draw"` and the same payload under `"draw"`; an engine that learns it keeps it; a later step of it wins the merge over an earlier one.
  - `testAStrayOrBrokenLegacyPayloadDropsTheState`: a `legacyDraw` on a kind-`draw2` game → `accepted` nil; a `legacyDraw` that fails `PlazaDraw.accepted` → nil; a recruiting state carrying one → nil.
  - In `Tests/PokeTokenBarTests/PlazaDrawControllerTests.swift`, `testAnEndRelayedWithoutItsPayloadStillShowsTheRanking` (defect-log 2026-12-15 "옛 앱이 `flags` 없이 넘긴 판의 끝…" class; an app that does not know `draw2` re-encodes the game without the `draw2` key): as a guesser in a running quiz, first hear the ended game with `draw == nil` (relayed by a third member), then the drawer's ended copy with the scores → the ranking card shows the scores (as `testTheRankingCardClosesWithNAndStaysClosed` reads it). Write it first; if it already passes, keep it as the pin; if it fails, fix it the way the flags/race fix did (wait for the full copy, capped) and log the finding in `docs/reference/defect-log.md`.
- [ ] **Step 2: Run** `swift test --filter 'PlazaDrawTests|PlazaGameTests|PlazaChipTests'` → the new tests fail.
- [ ] **Step 3: Implement** the touch points above.
- [ ] **Step 4: Run** the plaza filter (Global Constraints) → pass. Fix any test that relied on the literal kind `"draw"`.
- [ ] **Step 5: Commit** `feat(team): open the drawing quiz as draw2 and carry older quizzes whole`.

### Task 3: The drawer's tools and the candidate-2 layout

**Files:**
- Modify: `Sources/PokeTokenBar/Team/Plaza/HUD/PlazaDrawPanel.swift`
- Modify: `Sources/PokeTokenBar/Team/TeamLocalization.swift` (copy below; remove `plazaDrawToolThinPen`, `plazaDrawToolThickPen`)
- Modify (only to keep the package compiling once `width` is gone): `Sources/PokeTokenBar/Team/Plaza/PlazaWindowController.swift` `resetDrawCanvas` — reset `tool`, `color`, `penWidth`, `eraserWidth` to the turn-start values, each only when different, like the existing lines; and `Tests/PokeTokenBarTests/PlazaDrawControllerTests.swift` `testTheCanvasClearsWhenTheTurnChanges` — set `tool = .fill`, `color = 4`, `penWidth = 1`, `eraserWidth = 9` before the turn changes and expect `.pen`, 1, 3, 5 after.
- Test: `Tests/PokeTokenBarTests/PlazaDrawPanelTests.swift`, `Tests/PokeTokenBarTests/PlazaDrawPanelRenderTests+Mac.swift`

**Interfaces:**
- Consumes: Task 1's `penWidths`, `eraserWidths`, `fill`, 17-colour palette.
- Produces:
  - `PlazaDrawModel`: `enum Tool: Equatable { case pen, eraser, fill }`; `var tool: Tool = .pen`; `var color = 1` (1...16, always a pen colour); `var penWidth = 3`; `var eraserWidth = 5`. The old `width` and "colour 0 is the eraser" go.
  - `PlazaDrawPanel.onFill: (() -> Void)?` — called once after a fill changed `model.canvas`.
  - Copy: `plazaDrawToolPen` "펜", `plazaDrawToolEraser` "지우개" (exists), `plazaDrawToolFill` "채우기", `plazaDrawSizeSmall` "작게", `plazaDrawSizeMedium` "중간", `plazaDrawSizeLarge` "크게", `plazaDrawToolClear` "모두 지우기" (exists).

Behaviour (spec 3.2–3.4): colour click sets `color` and turns the eraser back into the pen (fill stays fill); tool buttons set `tool`; size buttons set the current tool's width from `penWidths`/`eraserWidths` by index 0...2 and do nothing (drawn at the 0.45 alpha) while the tool is fill; the pen strokes with `color`/`penWidth`, the eraser with 0/`eraserWidth`; with the fill tool a `.down` on the canvas calls `model.canvas.fill(x:y:color: model.color)` and `onFill` only when it returned true, and drags/up draw nothing. Selected marks: the tool's button and the current tool's size button (gold, as now); the colour swatch's white frame only while the tool is pen or fill.

Layout (spec 5, matches the rendered pick): the canvas at the left of the body; the colour strip `clear` (4 pt) to its right, 2 columns × 8 rows (column 0 = values 1–8, column 1 = 9–16, row r holds r+1 and r+9), side = min(`swatch` 16, ((canvas height − 7 × `swatchGap`) × scale / 8) rounded down / scale), top-aligned with the canvas. Foot row 1: the word at the left (truncated before the size group), the size group right-aligned; row 2: the tool group at the left, the clear button right-aligned. Button height and padding as now; `buttonGap` inside a group. Inner width = max(canvas + 4 + strip, word reference + 2×clear + size group, tool group + 2×clear + clear button), computed from the labels for guessers too (the panel keeps its shape); a guesser's canvas is centred in that width. Foot height for the drawer = 2 × button height + `rowGap`. The cell search and placement code are unchanged. The throwaway spike at `/Users/simu/Documents/GitHub/PokeTokenBar/.worktrees/draw-tools-spike/Sources/PokeTokenBar/Team/Plaza/HUD/PlazaDrawPanel.swift` (`spikeVariant == 2`) shows one working version of this layout; reuse its geometry, not its hard-coded labels or variant switch.

The layout cache key, the plate key and the `Look`/observer tracking must include `tool`, `color`, `penWidth`, `eraserWidth` (each changes what is drawn).

- [ ] **Step 1: Update and write the failing tests** in `PlazaDrawPanelTests`:
  - Rewrite `testToolClicksChangeTheModel` for the new buttons: pen/eraser/fill set `tool`; sizes change only the current tool's width (pen 1/3/5, eraser 3/5/9) and are remembered per tool; a colour click in eraser returns to pen, in fill stays fill; a size click while fill changes nothing; clear empties the canvas and calls `onClear`.
  - `testTheEraserDrawsPaperAtItsOwnWidth`: eraser large → a dot clears a 9×9 block.
  - `testAFillPressFillsOnceAndReports`: fill tool, press on an empty canvas → every cell is `color`, `onFill` called once; a drag and the release add nothing; a second press on the same region → no change, `onFill` not called again.
  - `testAFillPressDoesNothingWhenTheBoardDoesNotLetMeDraw`: `canDraw: false` and, separately, a cover → canvas unchanged, no `onFill`.
  - `testTheSixteenSwatchesSitInTwoColumnsRightOfTheCanvas`: 16 swatch accessibility items with the colour names; column 0 holds 1–8 top to bottom, column 1 holds 9–16; all to the right of the canvas frame, the first row's top equal to the canvas's top; a click in each swatch's centre selects that colour.
  - `testAGuessersPanelIsAsWideAsTheDrawers`: at 600×372@2 and 960×640@2, the drawer's and a guesser's panel widths are equal.
  - In `Tests/PokeTokenBarTests/PlazaDrawRoomTests.swift`, `testTheSmallestWindowKeepsTodaysCell`: with the real controller as `testASmallWindowMakesRoomWhileTheBoardShowsAndGivesItBack` builds it (8 chat lines, the drawer's board), at 600×372 the panel's `layout(in:scale:text:).cell` is 2 at scale 1, 2 at 1.25, 3 at 1.5 and 4 at 2 — today's values. If a scale comes out smaller, stop and report BLOCKED (the owner decides what gives way; spec §5).
  - Keep the existing tests passing (`testOnlyTheDrawerSeesTools`, `testNoLayoutIsCoveredByThePanelsAboveIt`, `testThePanelIsCentredUnderThePills`, …); update their button labels.
- [ ] **Step 2: Run** `swift test --filter 'PlazaDrawPanelTests'` → the new tests fail.
- [ ] **Step 3: Implement** the model, clicks, fill press, layout and drawing.
- [ ] **Step 4: Update the render test's sample** (`PlazaDrawPanelRenderTests.sample()`) to add a white cloud and fills with the new colours, as the spike did: after the existing strokes, `stroke([8, 9, 18, 9], color: 12, width: 5)`, `stroke([12, 6, 16, 6], color: 12, width: 3)`, then `fill` (3,3)→14, (25,40)→11, (34,47)→15, (70,35)→13, (5,60)→5. Run `PTB_PLAZA_HUD_OUT=<scratch dir> swift test --filter 'PlazaDrawPanelRenderTests/testWritePullRequestImages'` and look at `draw-quiz-drawer-600.png` and `draw-quiz-drawer-960.png`: they must match candidate 2 of `/private/tmp/claude-501/s/084423823820/scratchpad/draw/spike/candidates.png`.
- [ ] **Step 5: Run** the plaza filter → pass.
- [ ] **Step 6: Commit** `feat(team): give the quiz drawer a fill, three sizes and sixteen colours`.

### Task 4: Send a fill to teammates

**Files:**
- Modify: `Sources/PokeTokenBar/Team/Plaza/PlazaWindowController.swift` (draw quiz section near `resetDrawCanvas`, `clearedCanvas`, `sendSnapshot`; the panel wiring near line 457)
- Test: `Tests/PokeTokenBarTests/PlazaDrawControllerTests.swift`

**Interfaces:**
- Consumes: Task 3's `PlazaDrawModel.tool/penWidth/eraserWidth`, `PlazaDrawPanel.onFill`.

- [ ] **Step 1: Write the failing tests** in `PlazaDrawControllerTests` (use the existing rigs and the helpers of `testMyStrokesGoOutInBatchesAndASnapshotFollowsANewcomer` / `testClearingTheCanvasIsSentAndTheNextStrokeFollowsIt`):
  - `testAFillGoesOutAsASnapshotAtOnce`: while I draw, a held stroke then a fill (`panel.onFill?()` after filling `drawModel.canvas`) → the stroke goes out first, then one `.snapshot` whose `seq` equals the last stroke's seq and whose cells decode to my canvas; the next stroke's seq is one more.
  - `testAFillIsNotSentWhenIAmNotDrawing`: as a guesser (or after my turn ended) `onFill` sends nothing.
  - `testATeammatesSnapshotWithTheNewColoursReplacesMyCanvas`: a drawer's snapshot holding value 16 replaces a guesser's canvas.
  - (The turn-start reset of the tools was done in Task 3.)
- [ ] **Step 2: Run** `swift test --filter PlazaDrawControllerTests` → the new tests fail.
- [ ] **Step 3: Implement** `drawPanel.onFill = { [weak self] in self?.filledCanvas() }`; `filledCanvas()` does nothing unless `isDrawing`, else `sendSnapshot(now: clock())`.
- [ ] **Step 4: Run** the plaza filter → pass. Also `swift build` must succeed (the Windows selftest in `Sources/PokeTokenBar/Platform/Windows/WindowsSelftestPlazaPanels.swift` compiles on macOS only through the shared types it uses; check nothing there reads the removed `width`).
- [ ] **Step 5: Commit** `feat(team): send a quiz fill to teammates as a snapshot`.

### Task 5: Docs

**Files:**
- Modify: `TEAM.md` (the drawing quiz paragraph: the tools; teammates on v2.5.655 or older cannot join the new quiz and a quiz opened by such an app cannot be joined here, worded like the chip pass note)
- Modify: `docs/superpowers/specs/2026-11-25-plaza-draw-quiz-design.md` (one line under §2 "하지 않는 것": the fill tool came in on 2026-12-18, see the new spec; undo stays out)

- [ ] **Step 1:** Find the quiz's tool wording with `grep -n "가는 펜\|굵은 펜\|지우개" TEAM.md` and the chip pass version note with `grep -n "v2.5.649" TEAM.md`; edit in the same style (Korean, plain).
- [ ] **Step 2:** Run `swift test --filter 'TeamLocalization|ScanTests'` → pass (docs scans).
- [ ] **Step 3: Commit** `docs(team): describe the quiz drawer's new tools`.
