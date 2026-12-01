# Plaza Chip Pass ("칩 넘기기") Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship table chat on berry five's table first, then the fourth plaza minigame "싫어요, 아니 좋아요" (code: chip): a numbered card lies on a top-view table, the player whose turn it is pays one chip to pass it on (N) or takes it with the chips on it (Y), the lowest score wins, and players chat at the table; Mac and Windows play in one game.

**Architecture:**
- **Table chat, shared and first.** One set of pieces serves every table game: seat bubbles (`PlazaTableChatModel`, `PlazaTableBubbles.place`), the plaza chat log left visible over a table, the open input bar, and an open line that survives the table. PR A turns them on for berry five, which is live; the chip game uses them by the same names.
- **Lobby reuse.** `PlazaGameKind.chip` rides the lobby as berry five does. Its payload is `PlazaGameState.chip: PlazaChipState?`.
- **One writer, choices on presence.** Only the dealer (berry five's rule, lifted into one function) writes the shared state. Cards are never sent: every machine rebuilds the deck from the seed. A pass or take rides its sender's presence (`TeamPresence.gameChoice`) with the step its screen showed; the dealer applies it only at that step, from the seat whose turn it is, once per serial. Every deadline runs on one machine's own clock from when it first saw the step or the lock.
- **Pure rules, thin glue.** `PlazaChip` (new) holds constants, deck, runs, score, bounds and moves as pure functions; `PlazaChipLocal` (new) is one machine's unsent memory; `PlazaGameEngine` calls them from a `// MARK: - 칩 넘기기` section.
- **One full-window panel.** `PlazaChipTablePanel` draws mockup ① with card face (다) and the 15-segment turn bar. While a table shows, `PlazaHUD.suppressed` hides every panel but the table and the chat log, and the table is an overlay that takes the keys, now including Y and N.
- **No new timer.** The turn bar, bubble expiry and card pictures change the board only on the existing game step (`stepGame`, every 0.2 s while a game exists, cancelled when the plaza closes) and render only while `hud.isRendering`.

**Tech Stack:** Swift 6 (SwiftPM), XCTest, shared sources under `Sources/PokeTokenBar/Team` (Mac and Windows), AppKit only under `Team/UI` and `Platform/Mac`, Win32 under `Platform/Windows`.

**Spec:** `docs/superpowers/specs/2026-12-01-plaza-chip-pass-design.md` (Korean), mockup ① of `2026-12-01-plaza-chip-pass-mock.html`, card face (다) and the bar of `2026-12-01-plaza-chip-pass-cards.html`. The spec takes berry five's §4, §5 and §10 as they are (`docs/superpowers/specs/2026-11-25-plaza-berry-five-design.md`). § numbers are the chip spec's. Where this plan and the spec disagree, the spec wins; a line marked `Plan decision:` settles something the spec leaves open and is listed for the owner.

## Global Constraints

- Work in a git worktree under `.worktrees/`, never the main checkout. One branch per PR, cut from fresh `origin/main`; merge `origin/main` again before opening it, then recount every pinned panel list and count (defect log 2026-11-26, "16 대 15"). Fork only: every `gh` call passes `--repo likelion-campus/PokeTokenBar`; nothing goes upstream.
- Commits and PR text in English, Conventional Commits; PR text per `.agents/skills/prepare-pr/SKILL.md`. A PR that changes what a screen shows embeds images (before and after for a released screen), renders of sample data that say so. Every commit message ends with the attribution line the dispatching controller gives (never one copied from an older plan).
- User-visible strings are Korean and live only in `Sources/PokeTokenBar/Team/TeamLocalization.swift` (`TeamLocalizationTests.testTeamSourcesHaveNoHangulLiterals`). The game's name is the one string `plazaChipGameName` ("싫어요, 아니 좋아요"); code and docs say chip. A text changed after the user approved a render is rendered again and shown (defect log #390). Guide and result text break at spaces only (`PlazaBerryTablePanel.wordLines`); line-break tests use the real text engine, layout tests also run under text 1.5 times as big (#393). `PlazaToggleModesTests.testInTheSmallestWindowThePillNeverCoversABannersText` keeps passing with the long name in banners and the roster line.
- Shared files (`Team/Plaza/**`, `Team/*.swift`) import only `Foundation` and `Observation`, no `#if os` outside the allowed shapes (`SharedSourcesScanTests`). A new Apple-only test file is listed in `Tests/PokeTokenBarTests/mac-only.txt`.
- `@MainActor` test methods are `async`. Defaults come from `TestDefaults`. A test that constructs `PlazaScene(` calls `pinPlazaClock(scene)`. Unit tests never reach the network: the controller's card-name loader and icon source are injected.
- Numbers (§3), all in `PlazaChip`: 2 to 7 players, seats clockwise in id order, me drawn at the bottom; cards 3…35, the first 24 of the seed's shuffle are played, 9 removed unseen; starting chips 11 for 2 to 5 players, 9 for 6, 7 for 7; a turn is **15 s**, shown as 15 segments, one going out per second from the right, red with the seconds from 5 left; a timeout passes; a holder with no chips is taken for by the dealer 1.5 s into the turn (its Y takes at once; not a timeout; the line says "칩이 없어 가져갔어요"); 2 timeouts in a row make a seat away (skipped; one Y or N brings it back); after a take 0.8 s, then the taker plays first; the game ends at 24 taken, when fewer than 2 seats can take a turn, or 600 s after the first card on the dealer's clock (the card and its chips then belong to nobody); score = the sum of each run's lowest card − chips, lowest wins, equal is shared first, leavers unranked ("나감"); result 8 s; dealer takeover after 3 s (`PlazaBomb.absenceGrace`); a pass flies for 0.25 s; Y and N are ignored for 1 s after the chat field closes (chip only).
- Card face (다) (§7): bands top and bottom coloured by size, hue `140 − (n − 3) / 32 · 140` at 62 % saturation and 42 % lightness (3 green, 35 red), the number, the Pokémon whose dex number is `n` (fetched at runtime, never bundled), its Korean name in the bottom band; without the picture, number and bands only. Tiles carry the number and a bottom band only; an uncounted tile and its band are grey. The number is always the largest thing; colour never carries meaning alone.
- Each designer's call (§13) lives in one place, so changing it costs one line: 11 chips at 2 players → `PlazaChip.startingChips(players:)`; 24 cards → `cardsInPlay`; the no-chips take → `forcedTakeSeconds`; away after 2 → `awayAfter`; the cap → `maxPlaySeconds`; leavers unranked → `ranksLeavers`; seat scores, "가져가면", the gold rim, "12–14", "×0", the removed-cards line → the `PlazaChip.Shows` flags; 8 s → `resultSeconds`; the 1 s grace → `chatGraceSeconds`; bar shape → `turnSegments`, `lowSegments`; bubbles of two lines → `PlazaTableBubbles.maxLines`; the three rule lines → `plazaGameRules(.chip)`; Space idle during play → the one `.chipTable` case of `handleOverlayKey`. Players stay 2 to 7 on the lobby's shared `PlazaGame.minPlayers`. Owner rulings (spec §3.3, §13): a two-player game ends when one seat goes away or leaves; the one left after everyone else leaves wins.
- §4 is fixed: the dealer is the only writer and measures only its own intervals; a choice rides its sender's presence with the step its screen showed and a serial; timestamps from different machines are never compared. Table chat sends nothing new: lines go the plaza's way (§5.7).
- §2 must-nots: no name, card art, chip shape or box design of the original game; no Pokémon image in the repository or the bundle; no hand-drawn pixel art in code (table, cards, tiles, bar and the shape chip are panel shapes); no hidden gate. The chip game stays out of the M menu until Task 15 (`PlazaGameKind.offered`), its only gate.
- Choices the user makes from one rendered image with every candidate numbered (§7, §8 stage 1): the chip art (Task 7) and where the chat corner goes at a table (Task 3). Do not choose, rank or drop a candidate; code before a pick uses a placeholder named as one. If the long name is cut anywhere (Task 7), stop and show the user options; never shorten it on your own.
- **Idle cost.** Nothing added may keep a timer or a redraw running when it has nothing to show. No new timer at all: the bar and bubble expiry are read on the existing game step and render only when their value changes and `hud.isRendering` is true; the panel's animation clock runs only during a pass or take motion. Nothing of a table runs while the plaza is closed (the game loop is cancelled), covered (`setRendering(visible: false)`), or after the table closes. The Windows release idle gate (`plaza-closed-120s`, 19 run-loop wakes per 120 s today, and `plaza-covered-120s`) must not move. Existing proofs to follow: `PlazaBerryTablePanelTests.testAHiddenTableCostsNothing` and `testABeatNobodyDrewEndsTheClock`, `PlazaHUDTests.testAHiddenPlazaRendersNoPanels` and `testAnIdleMinuteRendersOnlyTheClockOnce`.
- No protocol version bump (`TeamWire.protocolVersion` stays 1). The only new wire field is `TeamPresence.gameChoice`.
- Reduce Motion turns every table motion into an instant change (§5.4).
- Renders are offscreen in an XCTest and never create, show or activate a window; images are opened for the user with `open -g` only.
- Mac and Windows behave the same (`docs/reference/windows-differences.md` lists any difference with its reason). Windows-only files do not compile on the Mac: after editing them, grep their pinned lists (`zOrder`, `drawList.count`, panel id lists, `.berryTable`) and let the PR's `windows` and `windows-app` runs prove them; a check that finished red blocks the merge (#393). PRs A and D also run `gh workflow run windows-app.yml --repo likelion-campus/PokeTokenBar --ref <branch> -f level=full -f fast=false` once and compare `plaza-closed-120s` and `plaza-covered-120s` with `main`'s.
- One `swift build` or `swift test` at a time on this Mac; none while a `team-release.sh` runs (`ps aux | grep scripts/team-release.sh`).
- Before each PR: `swift test --filter "Plaza|Team|PokemonName|SpriteKit|Mirror|ScanTests|GuardTests|GateTests|TestIsolationTests|WindowsScanRootPathTests|UsageEnvironment|SharedSources"` (about 20 minutes).
- Every new guard gets one injected fault to see its test fail (each task names them), then restored.
- PRs: A = Tasks 1 to 4 (table chat in berry five), B = Tasks 5 to 7, C = Tasks 8 to 11, D = Tasks 12 to 14, E = Task 15. Each merges to `main` on its own and leaves `main` releasable; one release after PR E ships them all. Do not release unasked.

## What main has (read on `a2da717d`)

Paths are under `Sources/PokeTokenBar/Team/Plaza/` unless they start otherwise.

| Name | Where, and its current shape |
|---|---|
| `PlazaGameKind` `{ bomb, draw, berry }`, `maxPlayers`, `maxPlayers(ofKind:)` | `PlazaGame.swift:5-19`. No `offered`: `PlazaGameMenu.kinds = PlazaGameKind.allCases` (`PlazaGameView.swift:9`), so a new case is in the menu at once. |
| `PlazaGame.accepted`, `precedes` | `PlazaGame.swift:99`, `:155`; **`if a.berry == b.berry { return false }` at `:170` returns before any later tie-break.** |
| Engine: `tick(now:present:joins:connected:heard:bells:)`, `leave`, `dropAbandoned`, `tickBerry` | `PlazaGame.swift:456` (lock `:493-515`), `:403` (kind list `:413-420`), `:672` (payload guard `:673`), `:840` (isolation block `:848-865`, dealer pick `:866-869`). |
| Berry layout and panel | `HUD/PlazaBerryTableLayout.swift` (`make` `:51`, `corners(centre:size:rotation:)` `:102`, private `apart` `:119`, `pileCorners`/`deckCorners` `:111-112`; built around rotated piles and decks). `HUD/PlazaBerryTablePanel.swift` (`wordLines` `:112`, already used by `PlazaDrawPanel.swift:207`; private `picture` `:242`, `drawFitted` `:255`, `drawText` `:266`, `fitName` `:276`, `drawTable` `:612`; full-window scrim first `:305`). |
| Panel ids and HUD | `HUD/PlazaPanel.swift:5`, `stackOrder` `:11` (`.berryTable` last, above `.chatLog`, so its scrim covers the log), `swallowingWholeWindow` `:14`, `hiddenWithUI` `:18`, `hiddenInPhotoMode` `:20`; `PlazaHUD.suppressed` `HUD/PlazaHUD.swift:36`. Windows reads the same lists (`Platform/Windows/Plaza/WinPlazaPanels.swift:44-46`). |
| Keys at an overlay | `PlazaOverlayKey { up, down, space, enter, escape }` `PlazaInteraction.swift:142`; while an overlay is open the scene forwards only these (`PlazaScene.swift:839-843`, `overlayKey` `:2027`). Y and N (`PlazaKeyCode.y` 16, `.n` 45) never reach it. |
| Chat | `PlazaChatInputHost` (`Draw/PlazaWindowShell.swift:77-90`: `isOpen`, `isLoud`, `purpose`, `open()`, `close()`, `clear()`, `onSubmit`, `onClose`); shell `focusScene()`, `focusChatInput()`, `setChatLogAboveInput(_:)` (`:54-57`). Controller: `chatInput.onClose` `PlazaWindowController.swift:400`, `openChat()` `:582`, `submitChat(_:)` `:717` (keeps the field open while guessing: `isGuessing` `:3050`, `quiz.keptLine` `:3020`, from #401), `showChat(memberID:text:isLoud:)` `:1989`, `showMegaphoneBanner` `:2391` (`!= .berryTable`), `closeOverlay()` `:1900` (calls `shell.focusScene()`), `openBerryTable()` `:3290` (**calls `chatInput.close()` at `:3292`**), `closeBerryTable(restoreFocus:)` `:3300`. `PlazaChatLog` (`PlazaChatLog.swift`: `width` 360, `visibleCount` 6, `isReduced` and `reducedCount` 3, used by the quiz at `PlazaWindowController.swift:679-687`); `PlazaChatLogPanel` bottom-leading with `inputHeight`. Mac field: `Team/UI/PlazaMacWindow.swift:74-81` (bottom-left, 16 in, 360 wide, above every panel host); Windows: `PlazaChatBarPanel` in its own HUD drawn above every panel (`Platform/Windows/Plaza/WinPlazaChatInput.swift:48`), `WinPlazaPanels.chatBarHeight` `:124`. Bubbles: `PlazaChatBubble.image(text:scale:graphics:)` (`PlazaChatBubble.swift:27`, text up to 216 pt, 8 lines), lifetime `PlazaActor.chatDuration` 6 s (`PlazaActor.swift:90`). |
| Pokémon picture by dex number | `PlazaIconSource.sprite(speciesID:shiny:form:)` (`HUD/PlazaIconSource.swift:14`; Mac `MacPlazaIcons`, Windows `PlazaStoreIconSource.sprite` at `PlazaStoreIconSource.swift:43`, both from `PlatformPlaza.iconSource()`), asked through a panel's `PlazaPictureCache.sprite(_ mon: TeamMonSummary)` (`:57`), as berry seats do. |
| Korean species name by dex number | **No public call exists.** `PokeAPIClient.species(_:)` is private (`Core/PokeAPIClient.swift:232`); `line(baseSpeciesID:)` needs a line's base id. `PokemonNameClient.shared.names(for: PokemonNameResource)` (`Core/PokemonNameLocalization.swift:89`, 30-day disk cache) serves `type`, `ability`, `move`, `pokemon-form` only; `PokemonNameLocalization.resolve(_:preferredCodes:)` (`:23`) with `AppLanguage.ko.apiCodes` (`Core/CompanionModel.swift:12`). Task 6 adds the species kind. |
| Other | `TeamPresence.gameBell` `TeamWire.swift:71`; `updateGame(_:join:bell:)` `TeamSession.swift:389`; `makePresence()` `:672-686`. `PlazaThrowItems.swapped(_:_:)`, `trimmed(_:)` `:46`, `:57`. `PlazaGameCardPanel` `HUD/PlazaGamePanel.swift:7`; `PlazaPillsPanel` (banner, hint, roster line) `HUD/PlazaPillsPanel.swift:88`; `PlazaWindowController.minContentSize` 600 × 372 (`:123`). |
| Tests | Engine room `PlazaBerryEngineTests.swift:15`; controller world `PlazaBerryControllerTests.swift:40-120`; `EnlargedGraphics` is **private** in `PlazaBerryTablePanelTests.swift:423`; sheet `PlazaBerryTableRenderTests+Mac.swift`; cost `PlazaPanelCostTests+Mac.swift:61`; chat fakes `PlazaTypingChatInput` (`PlazaDrawControllerTests.swift:15`) and `RecordingPlazaShell` (records `focusScene`, `focusChatInput`, `setChatLogAboveInput`). Pinned lists: `WindowsPlazaPanelsTests.swift:95`, `:207`, `:210`, `:220`; `PlazaWindowTests+Mac.swift:97`, `:100`, `:141-142`; `PlazaPanelRenderTests+Mac.swift:393`; `PlazaHUDTests.swift:574`; `PlazaHUDControlsTests.swift:344`; overlay switches `PlazaCardTests.swift:20`, `PlazaCardTests+Controller.swift:20`, `Legacy/LegacyPlazaOverlay.swift:36,64`; menu `PlazaGameTests.swift:827`. Windows: `WindowsSelftestPlazaPanels.swift:155-186`, `WindowsSelftestPlazaInput.swift:54-88`. |

## Review Focus

Inputs a person will meet that the spec implies and no task's tests would otherwise exercise, most likely first; each has its test in the task named.

1. **The taker presses Y (or N) again before the next card shows on their screen.** They play first on that card, so a stale press must never act on it. Task 10 `testATakersSecondPressNeverTakesTheNextCard`; Task 13 `testYTakesAndNPassesOnMyTurnOnly`.
2. **A table opens or closes while I am typing a line** (the countdown starts, the result times out, I press Esc in the field during the result). The field keeps its text and its focus, Esc closes only the field, and a key typed there never rings or chooses. Task 4 `testAnOpenLineSurvivesTheTableAndKeepsItsFocus`; Task 13 `testTypingAtTheTableNeverChooses`.
3. **Seven or eight seats in the smallest window (600 by 372) with Windows-wide text:** a hand of 17 separate cards, a two-line bubble at every seat, the chat log and the open field. Nothing covers the centre card, the bar, the buttons, my chips or my cards, and berry's cards and scores stay clear. Task 3 `testTheChatCornerKeepsBerryCardsAndScoresClear`; Task 5 `testHandsNeverOverlapAtEverySize`; Task 6 `testSevenSeatsHandsAndTheCentreNeverOverlap`.
4. **A player with no chips on their turn, often first again on a fresh, empty card.** N does nothing, a forged pass is refused, Y takes at once, otherwise the dealer takes 1.5 s in, never counted toward away, and the line says why. Task 9 `testANoChipsTakeIsNotATimeout`; Task 10 `testZeroChipsTakeAfterOneAndAHalfSecondsOrAtOnceOnY`; Task 13 `testAtZeroChipsNIsOffAndTheLineSaysWhy`.
5. **The host closes the plaza in the middle of someone's turn while that player's choice is on its way.** The new dealer applies it exactly once and times the turn from when it first saw that turn. Task 10 `testATakeoverMidTurnAppliesTheChoiceOnceAndKeepsTheTurnClock`.

---

### Task 1: Lift the table pieces berry five and this game share

**Files:**
- Create: `HUD/PlazaTableStage.swift` (`PlazaTableStage`, `PlazaTableGeometry`), `HUD/PlazaTableArt.swift` (`PlazaTableArt`, `PlazaPanelPictures`)
- Modify: `HUD/PlazaBerryTableLayout.swift`, `HUD/PlazaBerryTablePanel.swift` (call the shared pieces, delete the moved members), `PlazaGame.swift` (`tickBerry` calls the lifted dealer pick and isolation guard)
- Test: `Tests/PokeTokenBarTests/PlazaTableStageTests.swift`; every existing `PlazaBerry*` test unchanged

**Interfaces:**
- Produces:
  ```swift
  /// The stage both table games lay out on: 100u wide and 62.5u high (16:10), centred. Percentages are of its width (x) and height (y).
  struct PlazaTableStage: Equatable {
      static let aspect: CGFloat = 1.6
      let unit: CGFloat; let origin: CGPoint
      init(viewport: CGSize)
      var height: CGFloat { get }
      func x(_ percent: CGFloat) -> CGFloat; func y(_ percent: CGFloat) -> CGFloat
      static func angle(seat i: Int, of n: Int) -> CGFloat   // π/2 + 2πi/n: seat 0 at the bottom, then clockwise
  }
  enum PlazaTableGeometry {
      static func corners(centre: CGPoint, size: CGSize, rotation: CGFloat) -> [CGPoint]
      static func corners(of r: CGRect) -> [CGPoint]
      static func apart(_ a: [CGPoint], _ b: [CGPoint], gap: CGFloat) -> Bool   // separating axis
  }
  @MainActor enum PlazaTableArt {
      static func drawTable(on canvas: any PlazaCanvas, felt: CGRect, size: CGSize, u: CGFloat, scale: CGFloat)
      static func fitName(_ name: String, width: CGFloat, text: any PlazaTextEngine, font: PlazaFont) -> (text: String, line: PlazaTextLine)
      static func drawFitted(_ image: PlazaImage, in box: CGRect, on canvas: any PlazaCanvas, scale: CGFloat)
      static func drawText(_ line: PlazaTextLine, at p: CGPoint, color: PlazaColor, outline: Bool, on canvas: any PlazaCanvas)
  }
  @MainActor final class PlazaPanelPictures {   // drawn pictures by key, kept while renders ask for them
      func begin(); func end()
      func picture(_ key: String, size: CGSize, scale: CGFloat, graphics: any PlazaGraphics, _ draw: (any PlazaCanvas) -> Void) -> PlazaImage?
  }
  // PlazaGameEngine (PlazaGame.swift)
  fileprivate static func dealer(host: String, playing: Set<String>, hostAbsentSince: Double?, at t: Double) -> String?
  /// True: write nothing this tick (the lines now at :848-865: isolatedSince, lostConnection, lostWithTeammates, joined = nil).
  fileprivate mutating func isolated(_ s: PlazaGameState, playing: Set<String>, connected: Bool, heard: Set<String>?, at t: Double) -> Bool
  ```
  `wordLines` stays where it is. The motion code is not lifted. `draw` stays non-escaping and the class `@MainActor` (Windows builds reject a sent closure there: defect log 2026-11-26, berry table panel).

- [ ] **Step 1:** Render the berry sheet before any change: `PTB_PLAZA_HUD_OUT=<dir A outside the repo> swift test --filter PlazaBerryTableRenderTests`.
- [ ] **Step 2: Write the failing tests** (plain `XCTestCase`): `testTheStageIsSixteenByTenAndCentred` (600×372: `unit == 5.952`, `origin == (2.4, 0)`, `height == 372`; 960×640: `9.6`, `(0, 20)`, `600`; accuracy 1e-9); `testSeatZeroIsAtTheBottomAndSeatsRunClockwise` (`angle(seat: 0, of: n) == .pi / 2`, strictly increasing in `i`).
- [ ] **Step 3: Lift**; nothing else changes. **Step 4: Run** `swift test --filter "PlazaTableStage|PlazaBerry|PlazaDraw"`: pass with no berry test edited.
- [ ] **Step 5:** Render the berry sheet again into dir B; `cmp` the PNGs: identical (re-run both if the sprite cache changed in between).
- [ ] **Step 6: Commit** `refactor(team): share the plaza table stage, felt and dealer pick`.

### Task 2: Seat bubbles at a table

**Files:**
- Create: `PlazaTableChat.swift` (`PlazaTableChatModel`, `PlazaTableBubbles`, `PlazaTableChat`)
- Modify: `PlazaChatBubble.swift` (`maxLines` parameter), `HUD/PlazaBerryTablePanel.swift` (takes the chat model, draws bubbles), `PlazaWindowController.swift` (one `tableChat` model passed to the berry panel)
- Test: `Tests/PokeTokenBarTests/PlazaTableChatTests.swift`, `PlazaBerryTablePanelTests.swift`

**Interfaces:**
- Consumes: Task 1's `PlazaTableGeometry`; `PlazaBerryTableLayout.pileCorners(_:)`, `deckCorners(_:)`.
- Produces:
  ```swift
  /// What a table shows of the chat: the bubbles by member id, and whether my field is open (layouts keep the corner clear for it).
  @MainActor @Observable final class PlazaTableChatModel {
      struct Bubble: Equatable { var text: String; var until: TimeInterval }   // `until` on the uptime clock
      private(set) var bubbles: [String: Bubble] = [:]
      var fieldOpen = false
      func show(_ text: String, by id: String, at uptime: TimeInterval)   // until = uptime + PlazaActor.chatDuration; replaces that member's bubble
      func expire(at uptime: TimeInterval)                                // changes `bubbles` only when one ran out
      func clear()
  }
  enum PlazaTableBubbles {
      static let maxLines = 2
      /// Toward the table's centre first, then left, then right of the sprite, then above it: the first frame inside `within` and apart from
      /// every shape in `avoid`; nil: no room (the line is in the chat log only).
      static func place(_ size: CGSize, seat: CGRect, centre: CGPoint, avoid: [[CGPoint]], within: CGRect) -> CGRect?
  }
  // PlazaChatBubble
  static func image(text: String, scale: CGFloat, graphics: any PlazaGraphics = PlatformPlaza.graphics, maxLines: Int = maxLines) -> PlazaImage?   // a cut last line ends with "…"
  static func drawnLength(of text: String, graphics: any PlazaGraphics = PlatformPlaza.graphics, maxLines: Int = maxLines) -> Int
  // PlazaBerryTablePanel
  init(model: PlazaBerryModel, chat: PlazaTableChatModel, icons: …, reduceMotion: …, clock: …)
  ```
  Berry's `avoid` (§5.8): every pile, deck, seat score row and the centre plate. A bubble is the plaza bubble (same look, text size, 6 s), drawn by the panel as a cached picture per text; seat 0 is me. **No timer:** bubbles change only through `show`, `expire` and `clear`, and the panel's animation clock never runs for them.

- [ ] **Step 1: Write the failing tests:**
  - `PlazaTableChatTests.testABubbleLivesSixSecondsAndExpiresOnlyWhenAsked`: `show("안녕", by: "a", at: 10)`: `until == 16`; `expire(at: 15.9)` leaves it and does not change `bubbles`; `expire(at: 16)` drops it; a new line from `"a"` replaces the old one.
  - `testABubbleIsTwoLinesThenAnEllipsis`: a 60-character line: `drawnLength(maxLines: 2)` < 60 and the drawn text ends with "…"; a short line is whole; `maxLines` default unchanged for the plaza (`PlazaChatTests` still pass).
  - `testBubblesKeepOffTheBerryCardsScoresAndPlate` (Review Focus 3): for n in 2...8, 600×372 and 960×640, a two-line bubble of the widest text at each seat: the placed frame is nil or inside the window and apart from every `avoid` shape; at 960×640 no seat gets nil.
  - `PlazaBerryTablePanelTests.testABubbleRendersAndCostsNoClock`: showing a bubble renders `.berryTable` once and `panel.isAnimating` stays false; with `hud.isRendering = false` showing and expiring render nothing (as `testAHiddenTableCostsNothing`).
- [ ] **Step 2: Run** `swift test --filter "PlazaTableChat|PlazaBerryTablePanel|PlazaChatTests"`: fail. **Step 3: Implement.** **Step 4: Run** the filter: pass.
- [ ] **Step 5: Inject two faults, one at a time:** `place` ignoring `avoid`; `expire` replacing `bubbles` when nothing ran out. See a test fail for each; restore.
- [ ] **Step 6: Commit** `feat(team): draw chat bubbles at the plaza table seats`.

### Task 3: The chat corner over a table, picked by the user

**Files:**
- Modify: `HUD/PlazaPanel.swift` (`.berryTable` moves just above `.pills`, below `.chatLog`, so the log draws over the table and takes its own clicks), `PlazaTableChat.swift` (`PlazaTableChat`), `HUD/PlazaBerryTableLayout.swift` (the picked rule)
- Create: `Tests/PokeTokenBarTests/PlazaTableChatRenderTests+Mac.swift` (in `mac-only.txt`)
- Test: `PlazaTableChatTests.swift`, `PlazaBerryTablePanelTests.swift`; the pinned lists in `WindowsPlazaPanelsTests.swift:95`, `PlazaWindowTests+Mac.swift:97,100`, `PlazaPanelRenderTests+Mac.swift:393`, `PlazaHUDTests.swift:574`, `PlazaHUDControlsTests.swift:344`

**Interfaces:**
- Produces:
  ```swift
  enum PlazaTableChat {
      /// Where the field sits: bottom-left, 16 pt in, PlazaChatLog.width wide (viewport − 32 when narrower), `barHeight` tall (as PlazaMacWindow and WinPlazaPanels place it).
      static func inputBar(viewport: CGSize, barHeight: CGFloat) -> CGRect
      static func barHeight(_ text: any PlazaTextEngine) -> CGFloat   // body line height + 16, as WinPlazaPanels.defaultChatBarHeight
      /// The corner the chat takes at a table: the log at its table size and, with `fieldOpen`, the bar; both table layouts keep it clear by the picked rule.
      static func corner(viewport: CGSize, text: any PlazaTextEngine, fieldOpen: Bool) -> CGRect
      static let logLines: Int        // the log's lines at a table: the pick (PLACEHOLDER until Step 3)
      /// Every panel but the table and the chat log.
      static func suppressed(_ all: [PlazaPanelID], table: PlazaPanelID) -> Set<PlazaPanelID>
  }
  ```
  **Plan decision:** the user's own hiding of the log (the toggle's "UI hidden" modes, `hiddenWithUI`) still applies at a table; only the table's suppression exempts it.

- [ ] **Step 1: Write the candidate sheet** `PlazaTableChatRenderTests.testWriteChatCornerSheet`, gated on `PTB_PLAZA_HUD_OUT`, ONE png labelled "sample data": berry five at 600×372 with 8 seats and at 960×640 with 5, each with the field closed and open, four log lines (one long, one megaphone), bubbles at seats 0, 1 and 4 (one two-line), and every overlap of the log or the bar with a card, deck, score row or bubble outlined in red. Candidates, numbered, none marked: **1** the log as in the plaza (6 lines); **2** the log at 3 lines (`PlazaChatLog.isReduced`, as the quiz does); **3** the 3-line log with the stage fitted beside the corner (the stage's box is the window minus `corner`); **4** the 3-line log and, while the field is open, seat 0's score row drawn above its sprite. Render it.
- [ ] **Step 2: STOP. Show the sheet to the user** (`open -g`, full path) and ask in Korean which candidate (or which mix) to build. Do not go on with your own choice.
- [ ] **Step 3: Implement the pick**: `logLines`; for 3, `PlazaBerryTableLayout.make` takes `avoid: CGRect` and fits the stage beside it; for 4, the seat 0 box rule while `fieldOpen`. Move `.berryTable` in `stackOrder` and update the pinned lists.
- [ ] **Step 4: Write the tests:** `testTheChatCornerKeepsBerryCardsAndScoresClear` (Review Focus 3): for n in 2...8, 600×372 and 960×640, scales 1 and 2, real and enlarged text (`PlazaBerryTablePanelTests.EnlargedGraphics`, made internal here), field closed and open: `corner` is apart from every pile, deck, score row and the plate, and from seat 0's dots; `testTheLogDrawsOverATableAndTakesItsOwnClicks` (a HUD with the berry panel and a `PlazaChatLogPanel` holding lines: a click on the log's toggle reaches the log, a click elsewhere the table; the log's layer comes after the table's); `testTheTableSuppressesEverythingButItselfAndTheLog`.
- [ ] **Step 5: Run** `swift test --filter "PlazaTableChat|PlazaBerry|PlazaHUD|PlazaPanelRender|PlazaWindowTests|PlazaChatLog"`: pass.
- [ ] **Step 6: Inject a fault:** the corner left out of the berry layout. See the test fail; restore.
- [ ] **Step 7: Commit** `feat(team): keep the chat corner clear over the plaza table`.

### Task 4: Berry five chats at its table

**Files:**
- Modify: `PlazaWindowController.swift`, `TEAM.md`, `docs/superpowers/specs/2026-11-25-plaza-berry-five-design.md` (a bullet dated the PR's day at the end of the header's status list: table chat came in from the chip spec §5.8; its §5.1 chat-closing line, §6's idle Enter and the hidden log no longer hold), `Sources/PokeTokenBar/Platform/Windows/WindowsSelftestPlazaInput.swift`, `WindowsSelftestPlazaPanels.swift` (capture with the log and a bubble), `assets/screenshot-plaza-berry-five.png`
- Test: `Tests/PokeTokenBarTests/PlazaBerryControllerTests.swift`

**Interfaces:**
- Consumes: Tasks 2 and 3.
- Produces (controller): `var tableChat: PlazaTableChatModel { get }` (tests); `chatInput.onClose` stamps `chatClosedAt = uptime()` for Task 13.

What changes (§5.7, §5.8), each named where it lives:
- `openBerryTable()` no longer calls `chatInput.close()` and sets `hud.suppressed = PlazaTableChat.suppressed(hud.panels.map(\.id), table: .berryTable)`; it sets `chatLog.isReduced` when the pick says so and `tableChat.fieldOpen = chatInput.isOpen`. `closeBerryTable` calls `closeBerryTable(restoreFocus: !chatInput.isOpen)` so `closeOverlay()` never takes focus from an open field; it clears `tableChat` and puts `isReduced` back.
- `handleOverlayKey(.berryTable)`: `.enter` → `openChat()`; `.space` rings only while `!chatInput.isOpen` (the bell stays clickable); no grace after the field closes. `openChat()`, `chatInput.onClose` and `submitChat(_:)` keep `tableChat.fieldOpen` in step.
- Lines: `showChat(memberID:text:isLoud:)` and `submitChat(_:)` also call `tableChat.show(text, by:at: uptime())` when a table is open and the speaker has a seat (me included); a line from anyone without a seat stays in the log only. `showMegaphoneBanner` reads `!overlayModel.content.isGameTable` (`PlazaOverlayContent.isGameTable`, new); the loud line shows in the log and as a bubble.
- `stepGame` calls `tableChat.expire(at: uptime())` while a table is open; that is the only clock bubbles have.
- Tests that assert the old behaviour and change: `testTheTableOpensForPlayersAndHidesEveryOtherPanel` (`:255`, the log is exempt), `testTheTableTakesOverAnOpenChatFieldOverlayOrPhotoMode` (`:272`, the field now stays open with "안녕"), `testOtherKeysDoNothingAtTheTable` (`:347`, Enter leaves the list and opens the field in its own test), `testALoudLineDuringTheTableShowsNoBanner` (`:687`, also a bubble). Windows `plaza.berrySpace` (`WindowsSelftestPlazaInput.swift:82-87`): "only the table drawn" becomes "the table, plus the chat log when it has lines".

- [ ] **Step 1: Write the failing tests** in `PlazaBerryControllerTests`:
  - `testAnOpenLineSurvivesTheTableAndKeepsItsFocus` (Review Focus 2): the field open with "안녕" when the lock comes: still open with "안녕", no `focusScene` call on the shell; at the result's end the table closes and the field is still open, still focused; Esc in the field closes only the field.
  - `testEnterOpensTheChatAtTheTableAndSendingClosesIt`: Enter at the table opens the field (`setChatLogAboveInput(true)`); a submitted line reaches the teammate, shows as my bubble and closes the field.
  - `testSpaceInTheOpenFieldNeverRings` (§5.8): with the field open, Space at the table sends no bell while a five shows; a press on the bell still rings; after Esc, Space rings at once (no grace).
  - `testASeatedLineIsABubbleAndOtherLinesStayInTheLog` (§9 채팅): a player's line is a bubble at their seat; a watcher's line is in the log and in no bubble; a megaphone line shows no banner, is in the log and is a bubble.
  - `testNothingOfTheTableChatRunsWhileHiddenOrClosed` (idle): with `setRendering(visible: false)`, a teammate's line and 7 s of steps render `.berryTable` zero times; after the table closes `tableChat.bubbles` is empty; with the window closed no game loop runs.
  - The four updated tests above.
- [ ] **Step 2: Run** `swift test --filter PlazaBerryControllerTests`: fail. **Step 3: Implement.** **Step 4: Run** `swift test --filter "PlazaBerry|PlazaChat|PlazaGame|PlazaCard|PlazaHUD"`: pass.
- [ ] **Step 5: Inject three faults, one at a time:** `chatInput.close()` back in `openBerryTable`; Space ringing while the field is open; `closeOverlay` focusing the scene with the field open. See a test fail for each; restore.
- [ ] **Step 6: Windows.** `plaza.berryChat` beside `plazaBerrySpaceCheck` (real keys on CI only): Enter at a FIXTURE table opens the field and it has focus; a typed Space lands in the field and `berryTableSpaces` stays; Esc closes it; Space then counts at once. Capture `plaza-berry-five.png` with the log and one bubble. Dispatch `windows-app` (full, not fast); read `plaza.berryChat`, the capture, `plaza-closed-120s` and `plaza-covered-120s` against `main`.
- [ ] **Step 7: Documents and images.** `TEAM.md`'s berry five text: Enter opens the chat at the table, Space types while the field is open, lines show as bubbles at the seats, the log stays at the bottom left; the capture refreshed through `scripts/import-windows-shots.sh`; `assets/screenshot-plaza-berry-five.png` re-rendered; `python3 scripts/team_docs_check.py` passes. Before and after renders of the 600×372 8-seat table with a bubble, the log and the open field, labelled sample data.
- [ ] **Step 8: Commit** `feat(team): chat at the berry five table`. Run the plaza filter. Open **PR A** (Tasks 1 to 4).

### Task 5: The chip table layout, hands and turn bar

**Files:**
- Create: `PlazaChip.swift` (this task: `maxPlayers`, `lowestCard`, `highestCard`, `runs`, `score`, `bandColor`, `Shows`, `turnSegments`, `lowSegments`, `PlazaChipTurnBar`), `HUD/PlazaChipTableLayout.swift` (`PlazaChipTableLayout`, `PlazaChipPiece`, `PlazaChipHand`)
- Modify: `TeamLocalization.swift` (`plazaChipRun(from:to:)` "12–14", `plazaChipMore(_:)` "+5")
- Test: `Tests/PokeTokenBarTests/PlazaChipTableLayoutTests.swift`

**Interfaces:**
- Consumes: Tasks 1 and 3 (`PlazaTableStage`, `PlazaTableGeometry`, `PlazaTableChat.corner`, `inputBar`).
- Produces:
  ```swift
  enum PlazaChip {
      static let maxPlayers = 7, lowestCard = 3, highestCard = 35, turnSegments = 15, lowSegments = 5
      static func runs(_ cards: [Int]) -> [[Int]]           // ascending, consecutive numbers grouped
      static func score(cards: [Int], chips: Int) -> Int    // each run's lowest − chips
      static func bandColor(_ n: Int) -> PlazaColor         // hsl(140 − (n − 3) / 32 · 140, 62 %, 42 %)
      enum Shows { static let seatScore = true, scoreIfTaken = true, neighbourRim = true, compressRuns = true, emptyPot = true, removedCards = true }
  }
  /// What the turn bar shows; nil: no running turn (countdown, rest, a skipped seat, the end).
  struct PlazaChipTurnBar: Equatable {
      var lit: Int          // 0...15 from the left; the rest are dark
      var low: Bool         // lit <= lowSegments: red, with `lit` as the seconds number
      static func make(left: TimeInterval?) -> PlazaChipTurnBar?   // lit = Int(ceil(left)) clamped to 0...15
  }
  struct PlazaChipTableLayout: Equatable {
      struct Seat: Equatable { var box: CGRect; var hand: CGRect }
      var stage: PlazaTableStage
      var felt: CGRect, card: CGRect, deck: CGRect, pot: CGRect, bar: CGRect, guide: CGRect, result: CGRect
      var mine: CGRect                     // my big chip, my score line and the note
      var tile: CGSize, myTile: CGSize
      var seats: [Seat]                    // 0 is me at the bottom, then clockwise
      var handShrink: CGFloat, seatShrink: CGFloat
      enum Limit { case seatSeat, seatWindow, seatHand, handHand, handCentre, handFelt, chatCorner, barKeepsMine }
      static func make(viewport: CGSize, seats: Int, scale: CGFloat, text: any PlazaTextEngine, fieldOpen: Bool) -> PlazaChipTableLayout
      func isClear(in viewport: CGSize, limits: Set<Limit>) -> Bool
      var centre: [[CGPoint]] { get }      // card, bar and guide: what a bubble never covers
  }
  struct PlazaChipPiece: Equatable { var label: String; var cards: [Int]; var frame: CGRect; var counts: Bool; var rim: Bool }
  enum PlazaChipHand {
      static let maxRows = 2, minTileScale: CGFloat = 0.6, shrinkStep: CGFloat = 0.05
      static func arrange(_ cards: [Int], current: Int?, in area: CGRect, tile: CGSize, measure: (String) -> CGFloat) -> [PlazaChipPiece]
  }
  ```
  Geometry from mockup ① (stage 940 by 588, so u = 9.4 px): felt x 12…88 %, y 11…87 %; seat `i` centre `(50 + 42.0 cos a, 49.3 + 39.5 sin a)` %; another seat's hand centre `(50 + 27.7 cos a, 49.3 + 26.0 sin a)` %, mine `(50, 69.8)` %; seat box 16u × 13u; hand 20.2u × 7.2u, mine 24u × 10u; the card 11.1u × 15.1u (the cards mock's 104 by 142 px) centred at `(50, 39)` %, the deck 6.6u × 9.1u left and the pot block 12u wide right, 1.9u away; the bar under the card: 15 segments of 1.5u × 1.3u with 0.3u gaps and room for "15" on its right (cards mock: 14 by 12 px, 3 px apart); the guide under the bar; `result` covers deck, card, pot, bar and guide; tile 3.0u × 3.8u (cards mock 28 by 36 px), my tile 3.6u × 4.7u, each at least `measure("35") + 4` wide. Hand and seat boxes shrink by their own factors in 2 % steps only as far as their limits need, as berry five's do; the PR says where. `chatCorner` keeps hands, seat chips and score rows, `mine` and the centre clear of `PlazaTableChat.corner` by the rule picked in Task 3; `barKeepsMine` keeps `mine` and my hand clear of `inputBar` while `fieldOpen` (it may cover my sprite's lower part and name only, §5.7).
  `arrange` (§5.2): ascending; a run side by side, only its lowest counts; at most `maxRows` rows; then (with `Shows.compressRuns`) each run as one piece `plazaChipRun`; then tiles shrink by `shrinkStep` to `minTileScale`; then the last piece reads `plazaChipMore(n)`. `rim` (with `Shows.neighbourRim`): the piece holds `current ± 1`. **Plan decision:** the shrink and "+n" steps go beyond §5.2 because k cards can hold min(k, 34 − k) separate runs (17 at most), which compression cannot shorten.

- [ ] **Step 1: Write the failing tests** (`@MainActor`, `async`):
  - `testRunsScoresAndBandsFollowTheMocks` (§3.4, §7): `runs([27, 12, 14, 13]) == [[12, 13, 14], [27]]`; `score(cards: [12, 13, 14, 27], chips: 6) == 33`; `score(cards: [12, 13, 14, 21, 27], chips: 9) == 51`; `score(cards: [], chips: 11) == -11`; `score(cards: [20, 22], chips: 0) == 42`; `bandColor(3)`, `bandColor(19)`, `bandColor(35)` equal the RGB of hues 140, 70 and 0 at 62 %, 42 % (pinned bytes).
  - `testTheBarLightsOneSegmentPerSecondAndTurnsRedAtFive` (§5.1): `make(left: 15)` → 15 lit, not low; `14.01` → 15; `14.0` → 14; `5.01` → 6, not low; `5.0` → 5, low; `0.2` → 1, low; `0` → 0, low; `nil` → nil.
  - `testHandsNeverOverlapAtEverySize` (Review Focus 3): for n in 2...7, viewports 600×372, 760×480, 960×640, scales 1 and 2, real and enlarged text, field closed and open: `isClear(limits: all)`; then four cards in every hand, `[3, 5, …, 35]` in one seat at a time, and `Array(3...26)` in one seat: pieces inside their hand, pairwise disjoint, `measure(label) <= frame.width - 2`.
  - `testAHandFoldsThenCompressesThenShrinksThenCounts`: in a 3-tile, 2-row area: `[12, 13, 14, 27]` → 4 pieces, `counts == [true, false, false, true]`; `[3, 4, 5, 6, 7, 20, 21, 22]` → `["3–7", "20–22"]`; 17 separate cards → `minTileScale` and a last `"+n"`.
  - `testOnlyTheNeighboursOfTheCardAreRimmed`: `[12, 13, 14, 27]` with current 26 rims 27 only; 11 rims 12; 15 rims 14; `"12–14"` is rimmed for 11 and 15.
- [ ] **Step 2: Run** `swift test --filter PlazaChipTableLayoutTests`: fails to compile. **Step 3: Implement.** **Step 4: Run** it: pass.
- [ ] **Step 5: Inject two faults, one at a time:** `handShrink` fixed at 1; the bar's red at `lit < lowSegments`. See a test fail for each; restore.
- [ ] **Step 6: Commit** `feat(team): lay out the chip pass table, its hands and its turn bar`.

### Task 6: The chip table panel and the card faces

**Files:**
- Create: `HUD/PlazaChipTablePanel.swift` (`PlazaChipBoard`, `PlazaChipModel`, `PlazaChipArt`, `PlazaChipTablePanel`)
- Modify: `PlazaChip.swift` (`passAnimation`, `takeAnimation`, `restSeconds`, `art`), `Sources/PokeTokenBar/Core/PokemonNameLocalization.swift` (`PokemonNameResource.Kind.pokemonSpecies = "pokemon-species"`), `HUD/PlazaPanel.swift` (`.chipTable` right after `.berryTable`, in `swallowingWholeWindow`, not in `hiddenInPhotoMode`), `PlazaWindowController.swift` (`chipModel`, the panel in the `hud` list in stack order, `setChipBoardForTesting`), `TeamLocalization.swift` (strings below)
- Test: `Tests/PokeTokenBarTests/PlazaChipTablePanelTests.swift`, `PokemonNameLocalizationTests.swift`; the pinned lists (as Task 3, plus Windows draw counts 16 → 17 at `:207` and `:220` and `.chipTable` in the photo-mode set at `:210`)

**Interfaces:**
- Consumes: Tasks 2 and 5.
- Produces:
  ```swift
  extension PlazaChip { static let passAnimation: TimeInterval = 0.25, takeAnimation: TimeInterval = 0.4, restSeconds: TimeInterval = 0.8
                        static let art: PlazaChipArt = .disc(1) }   // PLACEHOLDER until the user's pick in Task 7
  enum PlazaChipArt: Equatable, Sendable { case disc(Int), item(String) }
  struct PlazaChipBoard: Equatable {
      struct Seat: Equatable {
          var id: String; var name: String; var nameColor: PlazaColor; var mon: TeamMonSummary
          var chips: Int; var cards: [Int]; var score: Int; var state: State
          enum State: Equatable { case playing, away, left }
      }
      enum Center: Equatable {
          case countdown(Int)
          case playing(card: Int, pot: Int, deckLeft: Int, guide: String, event: String?)
          case result(lines: [String])
      }
      struct Mine: Equatable { var canPass: Bool; var pot: Int; var scoreIfTaken: Int }   // my turn: the two buttons
      struct Last: Equatable { var seat: Int; var take: Bool; var chips: Int; var step: Int }
      var seats: [Seat]; var center: Center; var turn: Int?; var bar: PlazaChipTurnBar?
      var mine: Mine?; var chatOpen: Bool; var note: String?
      var step: Int; var last: Last?      // animates once when last.step == step and the previous board's step was step − 1
  }
  @MainActor @Observable final class PlazaChipModel {
      var board: PlazaChipBoard?
      var chip: PlazaImage?               // the picked item, once loaded
      var names: [Int: String] = [:]      // Korean names by dex number, as they arrive
  }
  @MainActor final class PlazaChipTablePanel: PlazaPanel {   // id .chipTable, anchor .fill
      init(model: PlazaChipModel, chat: PlazaTableChatModel, icons: any PlazaIconSource, art: PlazaChipArt = PlazaChip.art,
           reduceMotion: @escaping () -> Bool = { PlatformPlaza.reduceMotion() }, clock: PlazaAnimationClock = PlazaAnimationClock(interval: 1.0 / 30))
      func prefetch(cards: [Int])          // asks its PlazaPictureCache for each card's Pokémon once
      var isAnimating: Bool { get }
      private(set) var placed: Placed      // tests: every frame the last render placed, text rows with their measured widths
  }
  func setChipBoardForTesting(_ board: PlazaChipBoard?)   // PlazaWindowController; Task 13 makes it open the table
  ```
  Hits: `"take"`, `"pass"` (only while `mine.canPass`), `"table"` elsewhere. **Plan decision:** a button acts on a click (down and up on it), not at the press as berry's bell does, because a take cannot be undone.

Drawing (§5, §7): the berry scrim; the felt through `PlazaTableArt.drawTable`; in the countdown a head with `plazaChipGameName`, the digit and `plazaChipCountdownNote`; the deck as striped backs (the mockup's `#3D6FB8` / `#315B9C` in a white border) with `plazaChipDeckLeft`; the card as face (다): bands of `bandColor(n)` top and bottom, the number, the dex-`n` Pokémon from `PlazaPictureCache.sprite(TeamMonSummary(speciesID: n, isShiny: false, form: nil, speciesName: nil, gender: nil))`, `model.names[n]` in the bottom band; without the picture, number and bands as (나) with the number larger; the pot: `plazaChipOnCard`, up to five chips, `plazaChipCount(pot)` also at 0; the bar from `board.bar`: lit `#F8F8F0`, low lit `#FF6B57` with the seconds `#FF9D8F` on its right, dark `rgba(0,0,0,.35)`; the guide (HUD panel colour): the event row (**Plan decision:** a second row, so "my turn" never hides) and the turn row (`guide`; on my turn the two buttons, pass outlined, take `#C8553D` with a `#FFD2C4` border, pass dimmed when off; `plazaChipChatOpenHint` beside them while `chatOpen`); seats: sprite, name (gold plus `plazaChipTurnMark` on its turn), up to three chips and `plazaChipCount`, `plazaChipPoints`, faded 0.45 with `plazaChipAway` or `plazaChipLeft`; tiles: cream with the number and a bottom band, `#CFD3CF` with `#6B6F6B` text and a grey band when not counted, a gold `#FFD76A` rim on neighbours; `mine`: a big chip with the count doubled, `plazaChipMyScore(now:ifTaken:)`, `note`; the result in `result` with the name as its head, rows broken with `wordLines`, shedding the removed line first, then ranks from the bottom, never the close hint; bubbles from the chat model placed with `PlazaTableBubbles.place` avoiding `layout.centre`. The chip is `model.chip` for an item art once loaded, else the shape: `.disc(1)` the mockup's gold as flat discs `#B97F0C`, `#F0B429`, `#FFE9A0`; `.disc(2)` the same with four white edge marks. Motion (never under Reduce Motion; clock only during a motion; a beat nobody drew ends it): a pass flies a chip over `passAnimation`; a take slides card and chips to the hand over `takeAnimation`, then the next card unfolds over the rest of `restSeconds`. Accessibility: `plazaChipSeatLabel`, `plazaChipCardLabel`, the guide rows, the buttons.

Strings (Korean): `plazaChipGameName` "싫어요, 아니 좋아요"; `plazaChipDeckLeft(_:)` "남은 11장"; `plazaChipOnCard` "카드 위 칩"; `plazaChipCount(_:)` "×3"; `plazaChipPassButton` "N 넘기기 · 칩 −1"; `plazaChipTakeButton(chips:)` "Y 가져가기 · 칩 +3"; `plazaChipChatOpenHint` "Esc 뒤 Y·N, 또는 단추 누르기"; `plazaChipTurnMark` "◀ 차례"; `plazaChipAway` "자리 비움"; `plazaChipLeft` "나감"; `plazaChipPoints(_:)` "22점"; `plazaChipMyScore(now:ifTaken:)` "지금 33점 · 가져가면 51점" (nil: "지금 33점"); `plazaChipSeatLabel(name:chips:score:)` "하늘 칩 9개 · 22점"; `plazaChipCardLabel(card:name:chips:)` "가운데 카드 21 깨비참 · 칩 3개" (no name: "가운데 카드 21 · 칩 3개"); `plazaChipCountdownNote` "내 차례에 Y 가져가기 · N 넘기기" (**Plan decision:** a countdown line, as berry five's).

- [ ] **Step 1: Write the failing tests** in `PlazaChipTablePanelTests` (a `Rig` as `PlazaBerryTablePanelTests.Rig`, `:28`):
  - `testThePanelShowsOnlyWithABoard`.
  - `testSevenSeatsHandsAndTheCentreNeverOverlap` (Review Focus 3): for n in 2...7, the three viewports, scales 1 and 2, real and enlarged text, boards "early", "late" (24 cards spread) and "worst" (17 separate cards in one seat), my turn with `chatOpen` true and false, a two-line bubble at every seat: no two `placed` frames overlap except a bubble over a neighbour's tiles (§5.7); no bubble meets the card, the bar or the guide; every text row is at least as wide as its measured line.
  - `testTheCardFaceFallsBackToNumberAndBands`: with no picture and no name the card draws number and bands and its label has no name; with a picture and `names[21] = "깨비참"` the label is `plazaChipCardLabel(card: 21, name: "깨비참", chips: 3)`.
  - `testTheBarRedrawsOnlyWhenASegmentGoesOut` (idle): ten board updates in one second with the same `bar` render once; `lit` 15 → 14 renders once; `bar == nil` draws no segments; with `hud.isRendering = false` nothing renders and `isAnimating` stays false.
  - `testTheButtonsTakeAClickAndPassIsOffAtZeroChips` (Review Focus 4): down and up on take reach `onAction` once as `"take"`; down on take and up outside reach nothing; with `canPass == false` a click on pass hits `"table"`.
  - `testThePotShowsZeroAndTheDeckCountsDown`; `testLongAndEmojiNamesStayInsideTheirSeat` (seven seats at 600×372, "…").
  - `testAMoveAnimatesOnlyOneStepAndOnlyWithMotion`: one pass step runs the clock for `passAnimation` of driven beats; one take step for `restSeconds`; a jump of three renders once without a clock; Reduce Motion runs nothing.
  - `testAHiddenTableCostsNothing`; `testTheResultFitsAndKeepsTheCloseHint` (head with the long name, seven ranks, removed line, close hint, both sizes, enlarged text); `testGuideTextBreaksAtSpacesOnly` (real engine, 600×372: the event row's pieces joined by " " equal `"가나다라마바사님이 21을 가져갔어요 · 칩 +3"`).
  - `PokemonNameLocalizationTests.testASpeciesNameComesFromPokemonSpecies`: a fake server answers `https://pokeapi.co/api/v2/pokemon-species/25/` with `names` holding ko "피카츄": `resolve(names, preferredCodes: AppLanguage.ko.apiCodes) == "피카츄"`.
  - Update the pinned lists.
- [ ] **Step 2: Run** `swift test --filter "PlazaChipTablePanelTests|PokemonNameLocalization|PlazaHUDControlsTests"`: fails to compile. **Step 3: Implement.** **Step 4: Run** `swift test --filter "PlazaChipTable|PlazaBerryTable|PlazaTableChat|PlazaHUD|PlazaPanelRender|PlazaWindowTests|PokemonName"`: pass.
- [ ] **Step 5: Inject two faults, one at a time:** the panel rendering on every board update; a bubble allowed over the bar. See a test fail for each; restore.
- [ ] **Step 6: Commit** `feat(team): add the chip pass table panel and card faces`.

### Task 7: The sheet, the long name and the chip the user picks

**Files:**
- Create: `Tests/PokeTokenBarTests/PlazaChipTableRenderTests+Mac.swift` (in `mac-only.txt`)
- Modify: `PlazaPanelCostTests+Mac.swift` (`testChipTableRenderCost`), `Sources/PokeTokenBar/Platform/Windows/WindowsSelftestPlazaPanels.swift` (capture, `plaza.chipCost`, the long-name pieces), `PlazaChip.swift` (`art` after the pick; `chipItem`, `chipOutline` only for an item), `HUD/PlazaChipTablePanel.swift` (drop the unpicked shape)

**Interfaces:**
- Consumes: Task 6; `PlazaGameCardPanel`, `PlazaPillsPanel`, `PlazaThrowItems.swapped(_:_:)`, `trimmed(_:)`, `PopoverItemImages.load(name:)`, `PokemonNameClient.shared`.
- Produces: `PlazaChip.art`; for an item, `static let chipItem: String`, `static let chipOutline: [(from: PlazaRGBA, to: PlazaRGBA)]`.

- [ ] **Step 1: Write the sheet** `testWriteTableSheet`, gated on `PTB_PLAZA_HUD_OUT` (plaza map behind, scale 2), ONE png labelled "sample data": rows 600×372 and 960×640; columns 2, 5 and 7 players at "초반 · 내 차례" (card 21 with 3 chips, my cards `[12, 13, 14, 27]`, 6 chips, bar at 11), "후반 · 남의 차례" (20 cards out, a seat with 9 separate cards, bar at 4 and red) and "결과"; at 600×372 also "말풍선 · 대화 줄 · 입력창" (7 seats, bubbles at three seats, four log lines, the field open on my turn). Names and Pokémon from the mockup (나 25, 하늘 133, 민수 7, 지원 39, 도윤 1, then 4 and 52) plus one long name. Card pictures and names come through `PlazaStoreIconSource()` and `PokemonNameClient.shared`. Under them **the card-face strip** (decided, not a choice): cards 4, 21, 25 and 35 at both sizes as (다) with the fetched picture and name, and the same cards drawn with no picture (the fallback: number and bands), plus a hand of tiles with a run, a grey tile and a gold rim; a picture that did not download is marked in its cell. Then **the long-name strip** at 600×372 with real and enlarged text: the invitation (`PlazaGameCardPanel` with `plazaGameCardTitle(host: "하늘", game: plazaChipGameName)`), the roster line and the result banner (`PlazaPillsPanel`), the table's head; any cut piece outlined in red. Then **the chip candidate strip**: per candidate a crop of my seat and the pot at 960×640 plus the chip alone at 4×, numbered 1…N: `.disc(1)`, `.disc(2)`, then for `relic-copper`, `relic-silver`, `relic-gold`, `amulet-coin`, `nugget` the raw picture and the same with its two darkest opaque colours swapped for a darker tone of its body; an item that does not download keeps its cell marked "(받지 못함)"; none marked as preferred.
- [ ] **Step 2: Measure the Mac cost** `testChipTableRenderCost`: 7 seats at 960×640, scale 2: the mean of 200 renders after a step +1 and of 200 renders on animation beats; print both. Beats above 4 ms: clock to 20 per second, said in the PR.
- [ ] **Step 3: Windows** (§11): after the berry block in `WindowsSelftestPlazaPanels.swift`, a 7-seat FIXTURE board through `setChipBoardForTesting`, `expect("chip table", present: [.chipTable], png: "plaza-chip-pass.png")`, `plaza.chipCost` (a report), and the invitation, roster line and banner with the long name captured at 600×372 (`plaza-chip-name.png`). Dispatch `windows-app` (`-f level=light -f fast=true`); read the cost and look at both captures for any cut text.
- [ ] **Step 4: STOP. Show the sheet and both Windows captures** (`open -g`, full paths) and ask in Korean: does the layout match mockup ① (with the bar, the card face, bubbles, log and field); which chip number; keep or drop each designer's call shown (seat scores, "가져가면", the gold rim, "12–14", "×0", the removed line, the event row). **If any long-name piece is cut on either system, show the cut pieces with options for each** (wrap to two lines; a shorter text for that piece only, e.g. the roster line; a smaller font there) and wait; do not shorten the name yourself.
- [ ] **Step 5: Record the picks**: `PlazaChip.art`; a shape deletes the other shape; an item sets `chipItem` and `chipOutline` (measured from the downloaded picture, as `PlazaThrowItems.balloonOutline`). Apply what the user chose for the name pieces. Drop the candidate strip; the sheet shows the picks.
- [ ] **Step 6: Commit** `feat(team): check the chip pass table on a rendered sheet`. Run the plaza filter. Open **PR B** (Tasks 5 to 7): no visible change yet; images are the sheet and the Windows captures, labelled sample data.

### Task 8: Deck, score, state, bounds and merge

**Files:**
- Modify: `PlazaChip.swift`; `PlazaGame.swift` (`PlazaGameKind.chip`, `maxPlayers`, `offered`, `leavingKeepsTheGame`; `PlazaGameState.chip`; `accepted`; `precedes`); `PlazaGameView.swift` (`PlazaGameMenu.kinds = PlazaGameKind.offered`); `TeamLocalization.swift` (`plazaGameName(.chip)` returns `plazaChipGameName`; `plazaGameRules(.chip)`: "카드를 가져가거나(Y) 칩 1개를 내고 넘겨요(N)", "카드 숫자는 벌점, 칩은 1개에 −1점 · 이어진 숫자는 가장 작은 것만 세요", "점수가 가장 낮으면 우승 · 한 판 4~6분")
- Test: `Tests/PokeTokenBarTests/PlazaChipTests.swift`, `PlazaGameTests.swift`

**Interfaces:**
- Produces:
  ```swift
  struct PlazaChipState: Codable, Hashable, Sendable {
      var takers: [Int] = []     // the seat that took each card, in order
      var chips: [Int]           // by seat
      var pot = 0                // chips on the card in the middle
      var turn = 0
      var timeouts: [Int]        // by seat: timeouts in a row; awayAfter means away
      var handled: [Int]         // by seat: serial of the last choice acted on (0: none)
      var left: [Int] = []       // seats out of the game, ascending; written once, with the end
      var last: Event?
      var step = 0               // +1 with every write; a choice names the step it saw
      struct Event: Codable, Hashable, Sendable { var seat: Int; var take: Bool; var cause: Cause; var card: Int; var chips: Int; var step: Int }
      enum Cause: String, Codable, Sendable { case chose, timeout, noChips }   // noChips: the dealer's take for a holder without chips
      init(players: Int)
  }
  struct PlazaChipChoice: Codable, Hashable, Sendable {   // rides its sender's presence
      var game: String; var step: Int; var take: Bool; var serial: Int
      static func accepted(_ c: PlazaChipChoice?) -> PlazaChipChoice?
  }
  struct PlazaChipStanding: Equatable { var id: String; var seat: Int; var cards: Int; var chips: Int; var score: Int; var left: Bool }
  extension PlazaChip {
      static let cardsInPlay = 24, awayAfter = 2, ranksLeavers = false, maxStep = 100_000, maxSerial = 1_000_000
      static let turnSeconds: TimeInterval = 15, forcedTakeSeconds: TimeInterval = 1.5, maxPlaySeconds: TimeInterval = 600
      static let resultSeconds: TimeInterval = 8, chatGraceSeconds: TimeInterval = 1
      static func startingChips(players: Int) -> Int
      static func deck(seed: UInt64) -> [Int]; static func removed(seed: UInt64) -> [Int]
      static func card(_ s: PlazaGameState) -> Int?; static func hands(_ s: PlazaGameState) -> [[Int]]
      static func standings(_ s: PlazaGameState) -> [PlazaChipStanding]   // ranked by score then id; unranked leavers last
      static func accepted(_ c: PlazaChipState, players: Int) -> PlazaChipState?
      static func keys(_ c: PlazaChipState?) -> [Double]                   // [step]; [-1] for nil
      static func tie(_ c: PlazaChipState?) -> String                      // sorted-keys JSON, as PlazaBerry.tie
  }
  extension PlazaGameKind { static var offered: [PlazaGameKind] { get }; var leavingKeepsTheGame: Bool { get } }   // every kind but .bomb
  ```
  Deck: `var a = Array(3...35); var g = PlazaSplitMix64(seed: seed ^ 0xC41F_0A55); for i in stride(from: a.count - 1, to: 0, by: -1) { a.swapAt(i, Int(g.next() % UInt64(i + 1))) }`. `accepted` requires `chip == nil` while recruiting, refuses `chip` on another kind (and `draw` or `berry` on `chip`); `precedes` compares `PlazaChip.keys` after the berry keys and its shortcut becomes `a.berry == b.berry && a.chip == b.chip`, then the berry tie, then the chip tie. **Plan decision:** `leavingKeepsTheGame` replaces the kind lists in `leave` (here) and in `stepGame` (Task 13).

- [ ] **Step 1: Write the failing tests** in `PlazaChipTests`: `testTheDeckIsThreeToThirtyFiveShuffledBySeed` (`deck(seed: 1).sorted() == Array(3...35)`, `removed == suffix(9).sorted()`, seeds 1...20 give at least two decks); `testTheSameSeedDealsTheSameCardsOnEverySystem` (FNV-1a 64 over `deck(seed: 7)` and `Array(deck(seed: 7).prefix(5))` pinned, computed once on the Mac; the Windows run proves them); `testStartingChipsFollowThePlayerCount` (2–5 → 11, 6 → 9, 7 → 7); `testTheCardAndTheHandsFollowTheTakers` (seed 7, 3 players, `takers = [1, 1, 0]`: `card == deck[3]`, `hands[1] == [deck[0], deck[1]].sorted()`; 24 takers: nil); `testStandingsRankLowestFirstAndPutLeaversLast` (a 10, b 4 left, c 7 → c, a, b); `testAPayloadOutOfBoundsIsRefused` (8 players; 25 takers; a taker ≥ players; chips + pot ≠ `startingChips × players`; a negative chip or pot; `turn` ≥ players; timeouts outside `0...awayAfter`; `handled` above `maxSerial`; `left` unsorted, repeated or ≥ players; `last` seat, card outside 3...35 or `last.step` above `step`; `step` outside `0...maxStep`; wrong lengths; an honest 7-seat payload passes); `testAChoiceOutOfBoundsIsDropped` (empty or 65-byte game, step −1 or `maxStep + 1`, serial 0 or `maxSerial + 1`). In `PlazaGameTests`: `testAChipStateWithMoreStepsWins`; `testTwoChipDealersWithTheSameStepAgreeEverywhere` (`merged(a, b) == merged(b, a)`); `testACopyWithoutTheChipPayloadLoses` (§10); `testARecruitingGameCarriesNoChipPayload`; `testAChipPayloadOnAnotherKindIsRefused`; `testChipPassIsCappedAtSevenPlayers`; `testTheMenuDoesNotOfferChipPassYet` replacing `testTheMenuOffersEveryGame` (`== [.bomb, .draw, .berry]`); `testLeavingKeepsTheGameForEveryKindButTheBomb`.
- [ ] **Step 2: Run** `swift test --filter "PlazaChipTests|PlazaGameTests"`: fail. **Step 3: Implement.** **Step 4: Run** it and `"PlazaGame|PlazaBerry|PlazaDraw"`: pass.
- [ ] **Step 5: Inject three faults, one at a time:** the shuffle from `a.count - 2`; `accepted` without the chip-total check; the berry-only shortcut. See a test fail for each; restore.
- [ ] **Step 6: Commit** `feat(team): add the chip pass deck, state and bounds`.

### Task 9: The moves

**Files:** Modify `PlazaChip.swift`; Test `PlazaChipTests.swift`.

**Interfaces:**
- Produces (each returns the next state with `step + 1`, or nil when `s` does not allow it; at `maxStep` the game ends with no winner; `playing` = seats in `playing`; active = playing with timeouts below `awayAfter`; `serial` nil = the dealer's move: a timeout pass, or the no-chips take):
  ```swift
  extension PlazaChip {
      static func active(_ c: PlazaChipState, playing: Set<Int>) -> Set<Int>
      static func nextSeat(after seat: Int, active: Set<Int>, seats: Int) -> Int?
      static func passed(_ s: PlazaGameState, seat: Int, serial: Int?, playing: Set<Int>) -> PlazaGameState?
      static func took(_ s: PlazaGameState, seat: Int, serial: Int?, playing: Set<Int>, at t: Double) -> PlazaGameState?
      static func timedOut(_ s: PlazaGameState, playing: Set<Int>) -> PlazaGameState?   // a pass for `turn`; nil when it has no chips
      static func skipped(_ s: PlazaGameState, playing: Set<Int>) -> PlazaGameState?   // `turn` not active: next active seat, nothing else moves
      static func returned(_ s: PlazaGameState, seat: Int, serial: Int) -> PlazaGameState?
      static func ended(_ s: PlazaGameState, playing: Set<Int>, at t: Double) -> PlazaGameState   // left = seats not playing; winner = single lowest ranked
  }
  ```
  Moves need `seat == turn` and no end. A real move sets `timeouts[seat] = 0`, `handled[seat] = serial`; a timeout pass adds 1; the no-chips take (`took` with `serial` nil, allowed only at 0 chips) leaves `timeouts` as they are (§3.3). `last` records seat, take, `cause`, card, chips swept, new step. A pass needs a chip and gives the turn to `nextSeat(after: seat)`; a take moves card and pot to the seat and keeps the turn there while it is active. **Plan decisions:** the 24th take ends the game in the same write; `left` is written only by `ended`, from the dealer's `playing` then (the spec's state has no leaver record yet ranks leavers out).

- [ ] **Step 1: Write the failing tests:** `testAPassMovesOneChipAndTheTurn` (turn 0, chips 11: `passed(serial: 4)` → `chips[0] == 10`, `pot == 1`, `turn == 1`, `handled[0] == 4`, `last == Event(seat: 0, take: false, cause: .chose, card: card(s)!, chips: 0, step: 1)`; seat 1 away or out → `turn == 2`); `testAPassAtZeroChipsIsRefused` (Review Focus 4: `passed` nil, `timedOut` nil); `testANoChipsTakeIsNotATimeout` (Review Focus 4: at 0 chips with `timeouts[0] == 1`, `took(serial: nil)` gives `cause == .noChips`, `timeouts[0] == 1`, `handled[0]` unchanged; with 3 chips `took(serial: nil)` is nil); `testATakeGivesTheCardAndThePotAndTheTakerGoesFirstAgain` (pot 3 → `chips[0] == 14`, `pot == 0`, `turn == 0`); `testTheLastTakeEndsTheGame`; `testATimeoutPassesAndTwoInARowMakeASeatAway` (the second makes `timeouts[0] == 2` and moves the turn past it; a real move in between resets to 0); `testASkipMovesTheTurnAndNothingElse`; `testAnAwaySeatComesBackOncePerSerial`; `testTheEndRanksWithoutLeaversAndLeavesThePotOwnerless` (pot 4, `ended(playing: [0, 2])`: `left == [1]`, pot kept, winner the lower of 0 and 2, `accepted` passes); `testTheStepCapEndsTheGameWithNoWinner`.
- [ ] **Step 2: Run** `swift test --filter PlazaChipTests`: fail. **Step 3: Implement.** **Step 4: Run** it: pass.
- [ ] **Step 5: Inject three faults:** a take passing the turn on; a real move not resetting `timeouts`; the no-chips take adding to `timeouts`. See each fail; restore.
- [ ] **Step 6: Commit** `feat(team): add the chip pass moves`.

### Task 10: The engine: the dealer, the turn clock, the choices

**Files:**
- Create: `PlazaChipLocal.swift`
- Modify: `PlazaGame.swift` (`// MARK: - 칩 넘기기`; the `tick` branch before the bomb path; the lock payload; `dropAbandoned`'s guard gains `|| s.chip != nil`)
- Test: `Tests/PokeTokenBarTests/PlazaChipEngineTests.swift`

**Interfaces:**
- Produces (on `PlazaGameEngine`):
  ```swift
  enum PlazaChipPhase: Equatable, Sendable { case countdown(left: TimeInterval), playing, over }
  enum PlazaChipAnswer: Equatable, Sendable { case ignored, sent, back }   // back: an away player's key that only returns them
  func chipPhase(now: Date) -> PlazaChipPhase?      // countdown 3 s from MY sight of the lock
  var chipDealer: String? { get }; var chipPlaying: Set<String> { get }; var chipChoice: PlazaChipChoice? { get }
  func chipTurnLeft(now: Date) -> TimeInterval?     // seconds left on my clock; turnSeconds during a rest; nil outside a running turn
  mutating func chooseChip(take: Bool, now: Date) -> PlazaChipAnswer
  // tick(...) gains `choices: [String: PlazaChipChoice] = [:]`
  ```
  `PlazaChipLocal`: `game`, `lockSeen`, `step`, `stepSeen` (first sight of the current step), `restUntil` (first sight of a new take + `restSeconds`), `hostAbsentSince`, `lackSince`, `playing`, `dealer`, `choice`, `serial`; observed after every learn and write, as `observeBerry`.

Rules (§3.3, §4): **Lock** (host): the first 7 sorted joiners; `chip = PlazaChipState(players:)`; `turn` 0. **Dealer:** `dealer(host:playing:hostAbsentSince:at:)`; writes only while `isolated` is false. **The turn starts** at `max(lockSeen + countdownSeconds, stepSeen, restUntil)`. **A dealer tick, in its own `.playing`, in order:** (1) end when active seats have been fewer than two for `absenceGrace` (**Plan decision:** berry five's grace, so one away key can save the game), or `maxPlaySeconds` after `lockSeen + countdownSeconds`; (2) `returned` for each away playing seat with a new serial; (3) `skipped` when `turn` is not active; (4) the holder's choice with its `game`, `step == state.step` and `serial > handled[turn]` → `took` or `passed` (a pass at 0 chips writes nothing); (5) a holder at 0 chips: `took(serial: nil)` once `forcedTakeSeconds` have passed since the turn started; any other holder: `timedOut` after `turnSeconds`. **My key** (`chooseChip`): `.ignored` in the countdown, after the end, not a player, in my rest, not my turn and not away, a pass at 0 chips, or already sent for this step; `.back` when away; else `.sent` with `serial + 1`. A started chip state without its payload: `chipPhase` nil, `tick` writes nothing.

- [ ] **Step 1: Write the test room** as `PlazaBerryEngineTests.Room` (`:15`), `Entry` carrying `choice`; `choose(_ id:, take:)`; `forge(_ id:, choice:)`.
- [ ] **Step 2: Write the failing tests:** `testThreePlayersPlayAGameToTheEnd`; `testTheFirstTurnIsTheSmallestIDAfterTheCountdown` (a's key at lock + 2.9 s `.ignored`, + 3.1 s `.sent`; b's `.ignored`); `testEightAnswersLockTheFirstSevenByID`; `testAPassAndATakeMoveChipsAndTheTakerGoesFirstAgain`; `testATakersSecondPressNeverTakesTheNextCard` (Review Focus 1: `lag["c"] = 0.4`, c takes then presses Y 0.2 s later: `.ignored`; a forged choice with the old step is not applied; c holds one new card; after its rest c's Y takes the second); `testAChoiceFromAPassedStepOrAnotherSeatIsDropped`; `testZeroChipsTakeAfterOneAndAHalfSecondsOrAtOnceOnY` (Review Focus 4, §3.3: the holder at 0 chips: N is `.ignored` and nothing is sent; a forged pass writes nothing; with no key the dealer takes 1.5 s (± 0.2) after the turn started, `cause == .noChips`, `timeouts` unchanged; first again on the fresh empty card after the rest, the same 1.5 s later; in a second run its Y 0.5 s into the turn takes at once with `cause == .chose`; a no-chips seat that is away is skipped, not taken for); `testTwoTimeoutsInARowMakeASeatAwayAndOneKeyBringsItBack`; `testFewerThanTwoActiveSeatsEndTheGame` (three players, b away and c gone: ends `absenceGrace` later with `left == [c's seat]`; two players, b's second timeout: ends `absenceGrace` later, ruling of §3.3); `testTheTenMinuteCapLeavesTheCardOwnedByNobody` (every holder answers after 14 s: ends at lock + 3 + 600 s ± 0.2 on the dealer's clock, fewer than 24 takers, pot kept); `testTheCapEndsInsideTheGameLife` (`XCTAssertLessThan(PlazaGame.recruitSeconds + PlazaGame.hostGrace + PlazaGame.countdownSeconds + PlazaChip.maxPlaySeconds + PlazaChip.resultSeconds + 2 * 45, PlazaGame.maxLife)`, and a run with `skew = ["a": 45, "b": -45]` at 14 s per turn ends while every engine's `phase(now:)` is not nil); `testTheSameGameEndsTheSameWithClocksFortyFiveSecondsApart`; `testTheTurnTimeCountsFromWhenThisMachineSawTheStep` (`lag["c"] = 0.4`: c's `chipTurnLeft` is 0.4 s above the dealer's at the same base time); `testALeaverIsSkippedAndRankedOut` (and the one left wins); `testTheDealerMissingForThreeSecondsIsReplacedByTheSmallestPlayingID`; `testATakeoverMidTurnAppliesTheChoiceOnceAndKeepsTheTurnClock` (Review Focus 5: the timeout comes 15 s ± 0.3 after the new dealer first saw that turn); `testTheHostComingBackDealsAgainAndTheTablesAgree`; `testACutOffDealerWritesNothingAndStepsOut`; `testACopyWithoutTheChipPayloadIsNeverDealt` (§10); `testAnEndedChipGameNeverComesBack` (#396); `testWhenAllPlayersLeaveTogetherAWatcherDropsTheGame`.
- [ ] **Step 3: Run** `swift test --filter PlazaChipEngineTests`: fail. **Step 4: Implement.** **Step 5: Run** `"PlazaChip|PlazaGame|PlazaBerry|PlazaDraw"`: pass.
- [ ] **Step 6: Inject four faults:** a choice with a stale step applied; `dropAbandoned` without `s.chip`; `stepSeen` reset on becoming the dealer; the no-chips take waiting `turnSeconds`. See each fail; restore.
- [ ] **Step 7: Commit** `feat(team): deal chip pass in the game engine`.

### Task 11: The choice in my presence

**Files:** Modify `Sources/PokeTokenBar/Team/TeamWire.swift` (`TeamPresence.gameChoice`, `@LossyOptional`), `TeamSession.swift` (`TeamMemberState.gameChoice`, `updateGame`, `makePresence`, the receive line); Test `TeamWireTests.swift`, `TeamSessionTests.swift`, `TeamHostilePeerTests.swift`.

**Interfaces:**
- Produces: `TeamPresence.gameChoice: PlazaChipChoice?`; `TeamMemberState.gameChoice` (through `PlazaChipChoice.accepted`); `func updateGame(_ state: PlazaGameState?, join: String?, bell: PlazaBerryBell? = nil, choice: PlazaChipChoice? = nil)`; `makePresence` sends the choice only with its game.

- [ ] **Step 1: Write the failing tests:** `testAPresenceWithAChoiceRoundTrips`; `testAPresenceWithoutAChoiceDecodesAsBefore`; `testALaterChoiceShapeIsDroppedAndTheFrameKept`; `testMyChoiceReachesTeammatesAtOnce`; `testAChoiceIsNotSentWithoutItsGame`; `testAnAbsurdChoiceIsDropped`.
- [ ] **Step 2: Run** `swift test --filter "TeamWireTests|TeamSessionTests|TeamHostilePeerTests"`: fail. **Step 3: Implement** (`testWireJSONCarriesNoUsageOrHostWords` still passes). **Step 4: Run** it: pass.
- [ ] **Step 5: Commit** `feat(team): carry the chip pass choice in the plaza presence`. Run the plaza filter. Open **PR C** (Tasks 8 to 11); not reachable yet.

### Task 12: Y and N reach an open overlay

**Files:** Modify `PlazaInteraction.swift` (`PlazaOverlayKey` gains `.yes`, `.no`), `PlazaScene.swift` (`overlayKey(_:modifiers:)`), `PlazaWindowController.swift` (every other `handleOverlayKey` case ignores them); Test `Tests/PokeTokenBarTests/PlazaOverlayKeysTests.swift`.

**Interfaces:** `enum PlazaOverlayKey: Equatable { case up, down, space, enter, escape, yes, no }`: Y and N reach `onOverlayKey` only without Command, Control or Option (`emoteBlockingModifiers`, as the lobby's) and never on a repeat. Windows maps its keys to the same codes. **Plan decision:** modifiers block them, as in the plaza.

- [ ] **Step 1: Write the failing tests** (`pinPlazaClock(scene)`): `testYAndNReachAnOpenOverlayOnlyPlain` (Y → `[.yes]`, N → `[.no]`, Command-N, Control-Y and repeats → nothing; closed overlay: Y still reaches `onGameKey(.yes)`); `testTheOpenMenusCardsAndTheBerryTableIgnoreYAndN`.
- [ ] **Step 2: Run** `swift test --filter "PlazaOverlayKeysTests|PlazaCardTests|PlazaHUDMenus|PlazaBerryController"`: fail. **Step 3: Implement.** **Step 4: Run** it: pass.
- [ ] **Step 5: Inject a fault:** Y mapped whatever the modifiers; see it fail; restore. **Step 6: Commit** `feat(team): let Y and N reach an open plaza overlay`.

### Task 13: A player's plaza becomes the chip table, with chat

**Files:**
- Create: `PlazaChipView.swift` (`PlazaChipBoard.make`)
- Modify: `PlazaInteraction.swift` (`PlazaOverlayContent.chipTable`; `isGameTable` covers it), `PlazaWindowController.swift` (below), `TeamLocalization.swift` (strings below); the overlay switches in `PlazaCardTests.swift:20`, `PlazaCardTests+Controller.swift:20`, `Legacy/LegacyPlazaOverlay.swift:36,64`
- Test: `Tests/PokeTokenBarTests/PlazaChipControllerTests.swift`

**Interfaces:**
- Consumes: Tasks 2 to 12.
- Produces:
  ```swift
  extension PlazaChipBoard {
      @MainActor static func make(engine: PlazaGameEngine, now: Date, chatOpen: Bool,
                                  seat: (String) -> (name: String, color: PlazaColor, mon: TeamMonSummary)) -> PlazaChipBoard?
  }
  // PlazaWindowController
  init(…, pokemonName: @escaping (Int) async -> String? = { await PlazaChip.koreanName(dex: $0) })   // tests inject a stub
  var chipBoard: PlazaChipBoard? { get }; var isChipTableOpen: Bool { get }
  private(set) var chipTableKeys: [PlazaOverlayKey]   // Y and N that passed the chat guards (Task 15's selftest)
  extension PlazaChip { static func koreanName(dex: Int) async -> String? }   // PokemonNameClient.shared, `.pokemonSpecies`, resolved with AppLanguage.ko.apiCodes
  ```

What each part does:
- **Step glue:** `stepGame` passes `choices` (in-plaza members' `gameChoice`) to `tick` and `choice: game.chipChoice` to `updateGame`; the closed-copy rule (`:1272`) and the lost-connection banner (`:1287`) read `leavingKeepsTheGame`; while the chip table is open it calls `tableChat.expire(at: uptime())`.
- **Board:** seats rotated so I am index 0; `.left` when not in `chipPlaying` (after the end, `chip.left`), `.away` at `awayAfter`; `center` `.countdown`, `.playing` (card, pot, `cardsInPlay − takers.count − 1`, guide `plazaChipMyTurn` or `plazaChipTurnOf(nickname:)`, event from `last` by its `cause`: `plazaChipPassed`/`plazaChipTook`, `plazaChipTimedOut`, `plazaChipNoChipsTook`), `.result` (winner, tie or over line; `plazaChipResultLine` per standing, `plazaChipResultLeft` for a leaver; `plazaChipRemoved`; the close hint); `bar = PlazaChipTurnBar.make(left: engine.chipTurnLeft(now:))`, nil while the turn's seat is not active or has no chips (**Plan decision:** a 1.5 s no-chips turn shows no countdown); `mine` on my turn after my rest; `chatOpen = chatInput.isOpen`; `note` `plazaChipNoChipsNote` at 0 chips on my turn, `plazaChipAwayNote` while away. The board is rebuilt on each game step and set only when it differs, so the bar renders once per second.
- **Pictures and names:** when a chip game is first seen (recruiting), `chipPanel.prefetch(cards: Array(3...35))` and `pokemonName` for each into `chipModel.names` (kept across games). **Plan decision:** all 33, because the seed (and so the 24) is unknown until the lock and the countdown is 3 s. The picked chip item, if any, through `throwItem(PlazaChip.chipItem)`, `PlazaThrowItems.trimmed`, `swapped(_, PlazaChip.chipOutline)`.
- **Open** (as `openBerryTable`, without closing the chat): leave photo mode, `openOverlay(.chipTable)`, `hud.suppressed = PlazaTableChat.suppressed(…, table: .chipTable)`, the log rule from Task 3. **Close** `resultSeconds` after the result first showed, at Space or Esc during the result, when I stop being a player, or when the window closes; `restoreFocus: !chatInput.isOpen`; clear `tableChat`; never reopen for that game id.
- **Keys** (`handleOverlayKey(.chipTable)`, §6): `.yes`/`.no` → `chooseChip` through `stepGame`, dropped while `chatInput.isOpen` or within `chatGraceSeconds` of `chatClosedAt` on `uptime()`; `.enter` → `openChat()`; Space does nothing during play; during the result Space or Esc closes. Clicks on `"take"`/`"pass"` act whatever the field (§6).
- **Lines:** as Task 4 (`showChat`, `submitChat`, megaphone) for the chip table.
- **Strings:** `plazaChipMyTurn` "내 차례"; `plazaChipTurnOf(nickname:)` "하늘님 차례"; `plazaChipPassed(nickname:)` "민수님이 넘겼어요" (nil: "내가 넘겼어요"); `plazaChipTook(nickname:card:chips:)` "하늘님이 21을 가져갔어요 · 칩 +3" (**Plan decision:** 을/를 by the last digit: 을 for 0, 1, 3, 6, 7, 8; 를 for 2, 4, 5, 9); `plazaChipTimedOut(nickname:)` "지원님 시간 초과 · 자동으로 넘김"; `plazaChipNoChipsTook(nickname:)` "하늘님이 칩이 없어 가져갔어요" (nil: "칩이 없어 가져갔어요"); `plazaChipResultLine(name:cards:chips:score:)` "하늘 31 − 9 = 22점"; `plazaChipResultLeft(name:)` "하늘 나감"; `plazaChipRemoved(_:)` "빠진 카드 4 · 9 · 16"; `plazaChipWinner(nickname:)` "하늘님이 이겼어요!"; `plazaChipTie(names:)` "공동 1등 하늘 · 지아"; `plazaChipCloseHint` "스페이스나 Esc로 닫기"; `plazaChipNoChipsNote` "칩이 없어 가져가야 해요"; `plazaChipAwayNote` "자리 비움 · Y나 N을 누르면 돌아와요".

- [ ] **Step 1: Write the test world** as `PlazaBerryControllerTests` (`:40-120`), with `PlazaTypingChatInput`, `RecordingPlazaShell`, a settable `uptime`, a stub `pokemonName`.
- [ ] **Step 2: Write the failing tests:** `testTheTableOpensForPlayersAndHidesEveryPanelButTheLog`; `testTheTableTakesOverAnOverlayOrPhotoModeButKeepsAnOpenLine`; `testYTakesAndNPassesOnMyTurnOnly` (Review Focus 1; held keys repeat nothing); `testTypingAtTheTableNeverChooses` (Review Focus 2, §9 채팅: with the field open, `.yes` and `.no` at the table send no choice; after it closes they are dropped for 1 s of `uptime` and act at 1.01 s; a click on take works with the field open and inside the grace; Esc in the field closes only the field; the line survives the lock and the result's close with no `focusScene`); `testSpaceDoesNothingDuringPlay` (§6); `testAClickOnTheButtonsActsLikeTheKeys`; `testAtZeroChipsNIsOffAndTheLineSaysWhy` (Review Focus 4: on my turn at 0 chips `mine?.canPass == false`, `note == plazaChipNoChipsNote`, `bar == nil`, N sends nothing; 1.5 s later the event row is `plazaChipNoChipsTook(nickname: nil)`); `testAwayShowsOnTheSeatAndAKeyBringsMeBack`; `testTheBarCountsFromWhenIKnewTheStepAndRendersOncePerSecond` (15 lit at first sight; 3 s of 0.2-s steps give 3 renders; hidden: none; ended: no bar); `testASeatedLineIsABubbleAndOtherLinesStayInTheLog`; `testTheCardNamesArePrefetchedOnceWhenTheGameOpens` (the stub is asked for 3…35 once each while recruiting); `testTheResultShowsEightSecondsThenTheHUDComesBack`; `testSpaceOrEscClosesTheResultAtOnce`; `testClosingThePlazaLeavesTheGameAndReopeningWatches`; `testTheBoardSeatsMeAtTheBottomThenClockwise`; `testTheTookLinePicksItsParticle` (21을, 22를, 30을, 35를); `testALoudLineDuringTheTableShowsNoBanner`; `testAClosedPlazasRunningChipCopyIsNotAdopted`.
- [ ] **Step 3: Run** `swift test --filter PlazaChipControllerTests`: fail. **Step 4: Implement.** **Step 5: Run** `"PlazaChip|PlazaBerry|PlazaGame|PlazaHUD|PlazaCard|PlazaChat"`: pass.
- [ ] **Step 6: Inject three faults:** the grace left out; `chatInput.close()` at the opening; the board set on every step. See each fail; restore.
- [ ] **Step 7: Commit** `feat(team): play chip pass at the plaza table`.

### Task 14: What watchers and the result show

**Files:** Modify `PlazaGameView.swift` (a chip branch as `berryView`), `PlazaWindowController.swift` (`gameChanged` for chip; `chipResultBanner`), `TeamLocalization.swift` (`plazaChipStatus(cardsLeft:)` "싫어요, 아니 좋아요 진행 중 · 남은 11장", built from `plazaChipGameName`; `plazaChipTieBanner(names:)` "🏆 싫어요, 아니 좋아요 공동 1등: 하늘 · 지아"); Test `PlazaChipControllerTests.swift`.

What each part does (§5.5, §5.6): watchers get `alive` = the players playing, `status` = `plazaChipStatus`, no table; the invitation counts to 7 (generic). At the end the winner gets `.party`; a watcher gets `plazaGameWinBanner`, `plazaChipTieBanner` or `plazaGameOverBanner` at once, a player when the table closes; a lost connection shows the lost-connection banner instead.

- [ ] **Step 1: Write the failing tests:** `testWatchersSeeTheCardsLeftAndNoTable` ("· 남은 23장", then 22 after a take); `testTheResultIsABannerForWatchersAndForPlayersAfterTheTable`; `testTheInvitationClosesAtSevenPlayers`; `testPlayersAreRingedDuringTheGame`; `testBeingIsolatedMidGameShowsTheLostConnectionBannerAndClosesTheTable`.
- [ ] **Step 2: Run** `swift test --filter PlazaChipControllerTests`: fail. **Step 3: Implement.** **Step 4: Run** `"PlazaChip|PlazaGame|PlazaToggleModes"`: pass.
- [ ] **Step 5: Have the strings reviewed** (Tasks 5, 6, 8, 13, 14) by a fresh reviewer (sonnet) against §3, §5 and "a first-time player knows what to do from the line alone"; apply. If any visible text changed since Task 7, render the sheet again and show the user (#390).
- [ ] **Step 6: Commit** `feat(team): show chip pass to watchers and end it with a banner`. Run the plaza filter. Dispatch `windows-app` (full, not fast) and compare the two idle windows with `main`. Open **PR D** (Tasks 12 to 14) with the sheet and a render of the real board on my turn with a bubble and the open field; still not in the menu.

### Task 15: Into the menu, Windows checks, documents

**Files:**
- Modify: `PlazaGame.swift` (delete `offered`), `PlazaGameView.swift` (`kinds` back to `allCases`); `Sources/PokeTokenBar/Platform/Windows/WindowsSelftestPlazaInput.swift` (`plazaChipKeysCheck`), `WindowsSelftestPlaza.swift` (call it), `WindowsSelftestPlazaPanels.swift` (capture again); `assets/windows/SHOT-LIST.txt`, `assets/windows/SHOTS.txt` (through `scripts/import-windows-shots.sh`), `assets/screenshot-plaza-chip-pass.png`, `TEAM.md`, `docs/reference/windows-differences.md` (only for a difference)
- Test: `PlazaGameTests.swift`, `PlazaGameControllerTests.swift`, `PlazaHUDMenusTests.swift`

- [ ] **Step 1: Write the failing tests:** `testTheMenuOffersEveryGame` back; `testChoosingChipPassOpensItForEveryone` (M, down three times, Space: kind `"chip"`, the three rule lines on the teammate's card); `testTheGameMenuWithFourGamesFitsTheSmallestWindow` (600×372, scales 1 and 2, real and enlarged text: every row inside the window, none overlapping, "싫어요, 아니 좋아요 열기" whole).
- [ ] **Step 2: Implement** the menu change; run `"PlazaGame|PlazaChip|PlazaHUDMenus"`: pass.
- [ ] **Step 3: Windows selftest** (§11) `plaza.chipKeys`, shaped as `plazaBerrySpaceCheck` (real keys on CI only): a 3-seat FIXTURE table on my turn; `tap(PlazaKeyCode.y)` then `tap(PlazaKeyCode.n)` add `[.yes, .no]` to `chipTableKeys`; a 0.9 s hold of N adds one; Enter opens the field with focus and a typed Y lands in it with `chipTableKeys` unchanged; Esc closes it; Y at once adds nothing, Y after 1.2 s adds `.yes`; `drawList` holds the table (and the log when it has lines). Capture `plaza-chip-pass.png`; report `plaza.chipCost`. Dispatch `windows-app` (`level=light`, `fast=true`); read the results and the capture; a difference goes into `windows-differences.md`.
- [ ] **Step 4: Documents.** `SHOT-LIST.txt` line `plaza-chip-pass.png | windows-app | plaza-chip-pass.png`; `scripts/import-windows-shots.sh <run id>`; `assets/screenshot-plaza-chip-pass.png` from the sheet (960×640, 5 players, my turn, sample data). `TEAM.md`: the M row lists four games; the new game in user words (§3 numbers, the 15-segment bar, card faces with the dex-number Pokémon, Y takes and N passes on your turn, Space does nothing, Enter chats at the table with bubbles and the log, Y and N wait 1 s after the field closes, with no chips the card is taken for you after 1.5 s, two missed turns make you away until you press a key, closing the plaza leaves and ranks you out, watchers see the cards left); what goes to teammates gains the chip state and the choice (game, step, take or pass, serial); the mixed-version line (v2.5.638 up to the last version without the game see "앱을 업데이트하면 참가할 수 있어요"); both images. `python3 scripts/team_docs_check.py` passes.
- [ ] **Step 5: Run** the plaza filter. **Commit** `feat(team): add chip pass to the plaza minigames`. Open **PR E**.
- [ ] **Step 6: Tell the user what only people can check** (§9): one game on a Mac and a Windows PC; whether 15 s feels long or short and whether 4 to 6 minutes is bearable (`cardsInPlay` 16 is about 3); whether chatting at the table ever turned a typed letter into a choice. Do not release unasked.
