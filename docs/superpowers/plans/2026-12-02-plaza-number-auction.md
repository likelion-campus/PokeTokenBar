# Plaza Number Auction ("숫자 경매") Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship the fifth plaza minigame "숫자 경매" (code: auction): a point card lies on the table, every player secretly plays one of their number cards 1–15 at once, equal numbers cancel, the highest remaining number (the lowest on a minus pot) takes the pot, and the highest total wins; then release it.

**Architecture:**
- **Lift first, chip stays byte-identical.** Card face (다) over any number range, the 15-segment bar, the result plate, seat-box placement and the drawing ink move out of the chip panel into shared pieces; the chip sheet renders the same bytes before and after.
- **Lobby reuse, out of the menu until PR D.** `PlazaGameKind.auction`; payload `PlazaGameState.auction: PlazaAuctionState?`; `PlazaGameKind.offered` keeps it out of the M menu (its only gate).
- **One writer, bids on presence.** The dealer (the shared `dealer(host:playing:hostAbsentSince:at:)`) writes only revealed rows, timeouts, returns and the end. A bid `{game, round, card}` rides its sender's presence (`TeamPresence.gameBid`); unrevealed bids are never written to the shared state. Every machine replays the rows (with the seed's point order) to get hands, pots, takes and standings, and times the 2.5 s reveal scene and the 15 s pick from its own first sight of each row count.
- **Pure rules, thin glue.** `PlazaAuction.swift` (constants, deck, judging, moves, bounds), `PlazaAuctionLocal.swift` (one machine's unsent memory), `// MARK: - 숫자 경매` in `PlazaGame.swift`, `PlazaAuctionView.swift` (the board), one full-window `PlazaAuctionTablePanel` (mockup ①).
- **No new timer.** The bar, the reveal scene's end and bubble expiry are read on the existing game step; the panel's clock runs only for one reveal's motion.

**Tech Stack:** Swift 6 (SwiftPM), XCTest; shared sources under `Sources/PokeTokenBar/Team` (Mac and Windows), AppKit only under `Team/UI` and `Platform/Mac`, Win32 under `Platform/Windows`.

**Spec:** `docs/superpowers/specs/2026-12-02-plaza-number-auction-design.md` (Korean, approved 2026-12-03, binding) and layout ① of `2026-12-02-plaza-number-auction-mock.html`. It takes the chip spec's §4, §5, §7 and §10 (`2026-12-01-plaza-chip-pass-design.md`) and berry five's §4 and §10 as they are. § numbers below are the auction spec's. Where this plan and the spec disagree, the spec wins; a `Plan decision:` line settles what the spec leaves open and is listed for the owner. The mock's guide line "스페이스 내기" predates the ↑ decision; the spec's "↑ 내기" wins.

## Global Constraints

- Work in a worktree under `.worktrees/`, never the main checkout; never bare `git stash`. One branch per PR from fresh `origin/main`; merge `origin/main` again before opening it, then recount every pinned panel list and count ("16 대 15"). Every `gh` call passes `--repo likelion-campus/PokeTokenBar`; nothing goes upstream.
- Commits and PR text in English, Conventional Commits, PR text per `.agents/skills/prepare-pr/SKILL.md` with images for any visible change (renders labelled sample data). Every commit ends with the attribution line the dispatching controller gives.
- Korean user-visible strings live only in `Team/TeamLocalization.swift` (`TeamLocalizationTests.testTeamSourcesHaveNoHangulLiterals`). The name is the one string `plazaAuctionGameName` ("숫자 경매"); code and docs say auction. Text changed after the owner saw a render is rendered again and shown (#390). Guide and result text break at spaces only (`PlazaTableArt.wordLines`); line-break tests use the real text engine; layout tests also run under 1.5× text (`PlazaBerryTablePanelTests.EnlargedGraphics`, #393). **Galmuri14 has no U+2212:** every point label is `"+8"` / `"-3"` with the ASCII hyphen (`PlazaAuction.label(_:)`).
- Shared files (`Team/Plaza/**`, `Team/*.swift`) import only `Foundation` and `Observation` (`SharedSourcesScanTests`). Apple-only tests go in `Tests/PokeTokenBarTests/mac-only.txt`. Shared tests compare rectangles only with `PlazaTestGeometry.inside`/`overlaps` (`testSharedTestsCompareRectanglesWithPlazaTestGeometry`), never `import CoreGraphics` in a shared helper, and keep every `func test…` inside its `XCTestCase` class. No `default:` in a switch in `PlazaInteraction.swift` (`PlazaPondSweepTests`).
- `@MainActor` test methods are `async`; defaults from `TestDefaults`; a test that builds `PlazaScene(` calls `pinPlazaClock(scene)`. Unit tests never reach the network: the controller's `pokemonName`, icon source and item loader are injected.
- Numbers (§3), all in `PlazaAuction`: 2 to 6 players; number cards 1…15 per seat; point cards +1…+10 and −5…−1 (15); at 2 players the seed removes 3 point cards and 3 number cards per seat and 12 rounds are played; pick **15 s** on the shared 15-segment bar (red with the seconds from 5 left); reveal scene **2.5 s** (flip 0.3 s, fly 0.4 s); a timeout plays the seat's smallest card; 2 timeouts in a row make a seat away (not waited for, still auto-played; ←, → or ↑ sends a return); a pot of mixed cards goes by its sum (≥ 0 highest, < 0 lowest); cards on the table when the game ends belong to nobody; leavers unranked ("나감"); ends when fewer than 2 seats are neither left nor away for `PlazaBomb.absenceGrace`; result 8 s; dealer takeover after 3 s.
- Each designer's call (§13) lives in one place: 2-player removal → `twoPlayerRemoved`, `rounds(players:)`; 15 s / 2.5 s → `pickSeconds`, `revealSeconds`; smallest on timeout → `autoCard(_:)`; away after 2 → `awayAfter`; the sum rule → `winner(bids:potSum:)`; nobody's cards → `outcome`; leavers → `ranksLeavers`; card face → `PlazaCardFace` with `1...15`; two clicks to play → the controller's one `"card"` case; Space idle → the one `.auctionTable` case of `handleOverlayKey`; rule lines → `plazaGameRules(.auction)`; 8 s → `resultSeconds`.
- §4 is fixed: the dealer is the only writer and measures only its own intervals; timestamps from different machines are never compared; table chat sends nothing new.
- §2 must-nots: nothing of the original game's name, art or box; no Pokémon or item image in the repository or bundle; no code-drawn pixel art (table, cards, cells, pieces are panel shapes); no hidden gate (`offered` until Task 12 is the only one).
- **The owner picks the point-card art** from one rendered sheet with numbered candidates (Task 4). Never choose, rank or drop a candidate; code before the pick uses `PlazaAuction.pointArt = .plain`, commented `PLACEHOLDER until the owner's pick`. If a layout limit cannot hold at 600×372 with 1.5× text, stop and show the failing cells with options; never drop a piece of information on your own.
- **Idle cost.** No new timer. The bar, the reveal's end and bubble expiry change the board only on the existing game step (`stepGame`, 0.2 s while a game exists, cancelled when the plaza closes) and render only when their value changes and `hud.isRendering`; the panel's clock runs only during one reveal's motion (`flyStart + flyAnimation`), never under Reduce Motion, and a beat nobody drew ends it. Nothing runs while the plaza is closed, covered (`setRendering(visible: false)`) or after the table closes. The Windows idle gate (`plaza-closed-120s`, 19 run-loop wakes per 120 s today; `plaza-covered-120s`) must not move. Proofs to follow: `PlazaChipTablePanelTests.testAHiddenTableCostsNothing`, `testABeatNobodyDrewEndsTheClock`, `testTheBarRedrawsOnlyWhenASegmentGoesOut`; `PlazaChipControllerTests.testNothingOfTheTableRunsWhileHidden`; `PlazaHUDTests.testAHiddenPlazaRendersNoPanels`, `testAnIdleMinuteRendersOnlyTheClockOnce`.
- No protocol bump (`TeamWire.protocolVersion` stays 1). The only new wire field is `TeamPresence.gameBid`.
- Reduce Motion turns the flip and the fly into instant changes (§5.5). Renders are offscreen in XCTest, never a window, shown with `open -g <full path>`.
- Mac and Windows behave the same (`docs/reference/windows-differences.md` lists any difference with its reason). Windows-only files do not compile on the Mac: after editing them grep their pinned lists (`zOrder`, `drawList.count`, panel id lists) by hand. A PR that changes plaza layout or text waits for its finished `windows` run and never merges over a red or unfinished check (Mac `build-test` included, defect log 2026-12-01). PRs A and D also run `gh workflow run windows-app.yml --repo likelion-campus/PokeTokenBar --ref <branch> -f level=full -f fast=false` and compare `plaza-closed-120s` and `plaza-covered-120s` with `main`'s.
- One `swift build`/`swift test` at a time (`pgrep -x 'swift-build|swift-test|xctest'` empty first); none while `scripts/team-release.sh` runs.
- Before each PR: `swift test --filter "Plaza|Team|PokemonName|SpriteKit|Mirror|Sweep|ScanTests|GuardTests|GateTests|TestIsolationTests|WindowsScanRootPathTests|UsageEnvironment|SharedSources"`. Implementer briefs name these scan suites and the Windows pinned lists.
- Every new guard gets one injected fault (named per task) that makes its test fail, then is restored. A guard-removal check never touches a real secret or keychain item.
- PRs: A = Tasks 1–4, B = Tasks 5–8, C = Tasks 9–11, D = Task 12; then Task 13 releases. Each merges on its own and leaves `main` releasable.

## What main has (read on `2a338608`, v2.5.648)

Paths are under `Sources/PokeTokenBar/Team/Plaza/` unless they start otherwise.

| Name | Where, and its shape |
|---|---|
| Kinds, menu | `PlazaGameKind { bomb, draw, berry, chip }`, `maxPlayers` `PlazaGame.swift:5-20`. **No `offered`**: `PlazaGameMenu.kinds = PlazaGameKind.allCases` (`PlazaGameView.swift:9`); `leavingKeepsTheGame` (every kind but bomb) `PlazaChip.swift:330-333`. |
| State, bounds, merge | `PlazaGameState` `:24-45` (`chip` `:44`); `accepted` `:101` (recruiting guard `:113`, chip branch `:134-142`, "24th take ends" `:145`); `precedes` `:168` (chip keys `:176`, equal-payload shortcut `:185`, chip tie `:188`). |
| Engine | `tick(…bells:choices:)` `:495` (chip branch `:512`, lock `:536-567`, chip payload `:558-561`); `leave` `:444`; `dropAbandoned` guard `:728`; `reached` `:831`; `dealer` `:903`; `isolated` `:909`; chip section `:994-1130` (`chipPhase` `:1003`, `chooseChip` `:1047`, `tickChip` `:1061`); `PlazaChipLocal.turnStart` `PlazaChipLocal.swift:42`. |
| Chip pieces to lift | `PlazaChip.bandColor` `PlazaChip.swift:33`; `PlazaChipTurnBar` `:340-352` (+ `turnSegments`, `lowSegments` `:23`); in `HUD/PlazaChipTablePanel.swift` the private `Ink` `:323-353`, `Scene` `:356-399` (its text half: fonts, metrics, `line`, `words`, `fit`), `drawCard` `:588-639`, `drawBar` `:667-686`, `drawPlate` `:750-840`; `seatBox` rule in `HUD/PlazaChipTableLayout.swift:169-179`. Shared already: `PlazaTableStage`, `PlazaTableGeometry` (`HUD/PlazaTableStage.swift`), `PlazaTableArt.drawTable`, `wordLines`, `fitName`, `drawFitted`, `drawText`, `PlazaPanelPictures` (`HUD/PlazaTableArt.swift`), `PlazaTableChatModel`, `PlazaTableChat.badge/inputBar/corner/suppressed`, `PlazaTableBubbleBoard`, `badgeDrawing` (`PlazaTableChat.swift`). |
| Panels, overlay, keys | `PlazaPanelID` `HUD/PlazaPanel.swift:5`, `stackOrder` `:11` (`.chipTable` before `.chatLog`), `swallowingWholeWindow` `:14`; Windows reads them (`Platform/Windows/Plaza/WinPlazaPanels.swift:44-46`). `PlazaOverlayContent … berryTable, chipTable` and `tablePanel` (no `default`) `PlazaInteraction.swift:139-151`. **`PlazaOverlayKey` already has `.up`** (`:154`); `PlazaScene.swift:841-847` forwards it with any modifiers (only `.left`/`.right` are plain-only), `overlayKey` `:2034`. |
| Controller | `hud` list `PlazaWindowController.swift:139`; `chipModel`, asset state, `chipPanel` `:192-208`; `pokemonName` `:194`; hits `:658-660`; `handleOverlayKey` `:1225` (chip `:1275-1287`); `stepGame` `:1332` (closed-copy kinds `:1343-1344`, `tick` `:1349-1353`, `updateGame` `:1355` and `:1551`, lost banner kinds `:1366-1368`); `gameChanged` chip result `:1423-1426`; `setChipBoardForTesting` `:2067`; `openTable` `:3369`; `tableChatFieldChanged` `:3384`; `countUnplacedBubbles` `:3398`; `refreshTableChatLogHeight` `:3411`; `chooseTableChatLog` `:3419` (chip-only middle rule `:3426-3442`); `tableChatSpoke` `:3449`; `closeTable` `:3462`; `chipResultBanner` `:3508`; `syncChipTable` `:3543`; `loadChipAssets` `:3571`; `PlazaChip.koreanName` `:3597`. |
| Strings, watchers | `plazaGameName` `TeamLocalization.swift:520`, chip strings `:529-577`, `plazaGameRules` `:579`; chip watcher branch `PlazaGameView.swift:89-96`. |
| Wire | `TeamPresence.gameBell` / `gameChoice` (`@LossyOptional`) `Team/TeamWire.swift:71-74`; `TeamMemberState.gameChoice` `Team/TeamSession.swift:52`; `updateGame(_:join:bell:choice:)` `:392`; receive `:548`; `makePresence` `:677-692` (each game field sent only with its game). |
| Windows selftest | chip capture, cost, name pieces `Platform/Windows/WindowsSelftestPlazaPanels.swift:195-290`; `plazaChipKeysCheck` `WindowsSelftestPlazaInput.swift:140-205`, called at `WindowsSelftestPlaza.swift:289`; `assets/windows/SHOT-LIST.txt:40-42`. |
| Tests | Room `PlazaChipEngineTests.swift:13`; Rig `PlazaChipTablePanelTests.swift:58`; sheet `PlazaChipTableRenderTests+Mac.swift:653`; cost `PlazaPanelCostTests+Mac.swift:135`; `PlazaOverlayKeysTests.testLeftAndRightReachAnOpenOverlayOnlyPlain` `:26`. Pinned lists: `WindowsPlazaPanelsTests.swift:95`, `:207`, `:210`, `:220`; `PlazaWindowTests+Mac.swift:92-100`, `:143-144` (19 subviews, chat bar at `subs[18]`); `PlazaPanelRenderTests+Mac.swift:393`; `PlazaHUDTests.swift:574`; `PlazaHUDControlsTests.swift:344`; overlay switches `PlazaCardTests.swift:20`, `PlazaCardTests+Controller.swift:20`, `Legacy/LegacyPlazaOverlay.swift:36,64`; menu `PlazaGameTests.swift:827`, `PlazaHUDMenusTests.swift:92` (iterates `allCases`). |

## Review Focus

Inputs a person will meet that the spec implies and no task would otherwise test, most likely first; each has its test in the task named.

1. **↑ in the last instant, or a bid that lags past the dealer's 15 s.** The dealer plays that seat's smallest card; the late bid never plays in the next round; my screen afterwards shows what was really played and I still hold the card I tried. Task 7 `testABidThatArrivesAfterTheDealersClockIsNotPlayed`; Task 9 `testMyLateBidShowsTheCardThatWasPlayed`.
2. **↑ pressed twice or held across a reveal.** One card is played; nothing happens during the reveal scene; the next round needs a new press. Task 7 `testABidForAnOldRoundIsNeverPlayedInTheNextOne`; Task 9 `testUpTwiceOrHeldPlaysOneCardAndNothingDuringTheReveal`.
3. **Six seats at 600×372 with Windows-wide text, during a reveal, with the field open and a bubble at every seat.** Strips and pieces stay legible; nothing covers the pot, the bar, the guide or my hand. Task 2 `testSixSeatsStayLegibleAndApartAtEverySize`; Task 3 `testTheRevealWithSixSeatsTheFieldAndBubblesNeverOverlaps`.
4. **A machine that sees two reveals at once** (a covered window, a slow link). It shows the last reveal without motion, both rounds' takes are on the seats, and its pick starts 2.5 s after its own sight. Task 3 `testTwoRevealsAtOnceShowTheLastWithoutMotion`; Task 7 `testAMachineThatMissedARevealCountsFromItsOwnSight`.
5. **A two-player game.** My hand has 12 cards and the arrows never land on a removed one; the opponent's strip keeps 15 cells with "이 가운데 3장은 빠져 있어요"; the result lists every removed card. Task 6 `testTwoPlayersPlayTwelveRoundsWithoutTheRemovedCards`; Task 9 `testATwoPlayerTableHidesMyRemovedCardsAndNotesTheirs`.

---

### Task 1: Lift what both table games draw

**Files:**
- Create: `HUD/PlazaCardFace.swift`, `HUD/PlazaTablePlate.swift`; Test `Tests/PokeTokenBarTests/PlazaCardFaceTests.swift`
- Modify: `HUD/PlazaTableArt.swift` (`PlazaTableInk`, `PlazaTableText`), `HUD/PlazaTableStage.swift` (`seatBox`), `PlazaChip.swift` (`bandColor` calls the face; bar type moves), `HUD/PlazaChipTablePanel.swift`, `HUD/PlazaChipTableLayout.swift`, `PlazaChipView.swift`, `Platform/Windows/WindowsSelftestPlazaPanels.swift`, `WindowsSelftestPlazaInput.swift` and the chip tests (the bar type's name only)

**Interfaces (Produces):**
```swift
@MainActor struct PlazaTableInk { let canvas: any PlazaCanvas; let size: CGSize }   // chip's private Ink, moved whole (flip, fill, stroke, ellipse, text)
@MainActor struct PlazaTableText { init(_ text: any PlazaTextEngine) }   // the text half of chip's Scene: text, small, body, ms, mb, lineS, lineB, line, words, fit
@MainActor enum PlazaCardFace {
    /// hsl(140 − (n − lo) / (hi − lo) · 140, 62 %, 42 %) in whole sRGB bytes; n clamped into the range.
    static func bandColor(_ n: Int, in range: ClosedRange<Int>) -> PlazaColor
    struct Face: Equatable { var inner: CGRect; var topBand: CGFloat; var bottomBand: CGFloat; var number: CGRect; var magnify: CGFloat }
    static func face(_ n: Int, size: CGSize, margin: CGFloat, picture: Bool, name: Bool, text: PlazaTableText) -> Face
    static func draw(_ n: Int, _ face: Face, band: PlazaColor, picture: PlazaImage?, name: String?, widthScale: CGFloat,
                     u: CGFloat, scale: CGFloat, on ink: PlazaTableInk, text: PlazaTableText)
}
struct PlazaTableBar: Equatable {   // was PlazaChipTurnBar; PlazaChip.turnSegments/lowSegments move here
    var lit: Int; var low: Bool
    static let segments = 15, lowSegments = 5
    static func make(left: TimeInterval?) -> PlazaTableBar?
    @MainActor func draw(on ink: PlazaTableInk, segment: CGSize, gap: CGFloat)
}
@MainActor enum PlazaTablePlate {
    enum Content: Equatable { case countdown(Int, note: String), result([String]) }
    struct Laid: Equatable   // the plate frame, the head and each row's piece, frame, magnify and group: what drawPlate computes before it draws
    static func lay(head: String, _ content: Content, in area: CGRect, u: CGFloat, scale: CGFloat, text: PlazaTableText) -> Laid
    static func draw(_ laid: Laid, on ink: PlazaTableInk, text: PlazaTableText)
}
extension PlazaTableGeometry {
    /// A box of `size` centred at `centre`, kept in the window, shrunk by `k` away from `middle` (its outer edge stays put).
    static func seatBox(centre: CGPoint, size: CGSize, middle: CGPoint, viewport: CGSize, shrink k: CGFloat, snap: (CGRect) -> CGRect) -> CGRect
}
```
Each chip panel's `Scene` keeps its own `layers`, `access`, `placed` and `part` caching and holds a `PlazaTableText`; its picture keys stay as they are. Not lifted: hands, tiles, guide, seats, motion (auction's differ). **Plan decision:** the bar type is renamed rather than shared under a chip name, so the auction never depends on chip's turn length; chip test assertions do not change, only that identifier.

- [ ] **Step 1:** Render the chip sheet before any change: `PTB_PLAZA_HUD_OUT=<dir A outside the repo> swift test --filter PlazaChipTableRenderTests`.
- [ ] **Step 2: Write the failing tests** in `PlazaCardFaceTests`: `testBandsSpanTheRangeGreenToRed` (`bandColor(1, in: 1...15) == bandColor(3, in: 3...35)`, the hue-140 bytes; `bandColor(15, in: 1...15)` the hue-0 bytes; `bandColor(8, in: 1...15)` the hue-70 bytes; for n in 3...35 `PlazaChip.bandColor(n) == bandColor(n, in: 3...35)`); `testTheFaceFallsBackToNumberAndBands` (`face(n, picture: false, name: false)` has `bottomBand == topBand` and a larger `magnify` than with a picture).
- [ ] **Step 3: Lift.** **Step 4: Run** `swift test --filter "PlazaCardFace|PlazaChip|PlazaTable|PlazaBerry"`: pass with no chip assertion edited.
- [ ] **Step 5:** Render the sheet again into dir B; `cmp` every PNG: identical (re-run both if the sprite cache changed in between).
- [ ] **Step 6: Inject a fault:** `bandColor` divides by `hi − lo + 1`; see `testBandsSpanTheRangeGreenToRed` fail; restore.
- [ ] **Step 7: Commit** `refactor(team): share the card face, bar and plate of the plaza tables`.

### Task 2: The auction table layout

**Files:** Create `PlazaAuction.swift` (this task: display constants, `label`, selection), `HUD/PlazaAuctionTableLayout.swift`; Test `Tests/PokeTokenBarTests/PlazaAuctionTableLayoutTests.swift`; Modify `TeamLocalization.swift` (`plazaAuctionTakenMore(_:)` "외 3장").

**Interfaces (Produces):**
```swift
enum PlazaAuction {
    static let maxPlayers = 6, lowestCard = 1, highestCard = 15
    static let flipAnimation: TimeInterval = 0.3, flyStart: TimeInterval = 0.8, flyAnimation: TimeInterval = 0.4
    static func label(_ v: Int) -> String                                // "+8", "-3" (ASCII hyphen)
    static func selection(previous: Int?, hand: [Int]) -> Int?            // previous if held; else the nearest held value (ties: lower); nil previous: hand[(count − 1) / 2]
    static func moved(_ selected: Int, by step: Int, hand: [Int]) -> Int  // to the neighbour in the hand, clamped at the ends (no wrap)
}
struct PlazaAuctionTableLayout: Equatable {
    struct Seat: Equatable { var box: CGRect; var sprite: CGRect; var name: CGRect; var status: CGRect; var strip: CGRect; var stripRows: Int; var taken: CGRect }
    var stage: PlazaTableStage; var felt: CGRect
    var card: CGRect, carry: CGRect, deck: CGRect, bar: CGRect, guide: CGRect, guideEvent: CGRect, guideLine: CGRect, result: CGRect
    var seats: [Seat]            // 0 is my block (sprite, name, score, taken; `status` is where my played card lies), then clockwise
    var hand: CGRect; var handRows: Int; var handCard: CGSize; var selectedCard: CGSize; var cell: CGSize
    var badge: CGRect; var corner: CGRect?; var seatShrink: CGFloat
    enum Limit: CaseIterable { case seatSeat, seatWindow, seatCentre, seatHand, handCentre, cellLegible, handLegible, badge, cornerHand, cornerCentre }
    @MainActor static func make(viewport: CGSize, seats: Int, scale: CGFloat, text: any PlazaTextEngine, corner: CGRect?) -> PlazaAuctionTableLayout
    func isClear(in viewport: CGSize, limits: Set<Limit>) -> Bool
    func cornerClearsCentre(_ corner: CGRect) -> Bool     // card, carry, bar, guide
    var centre: [[CGPoint]] { get }                      // card, carry, deck, bar, guide: what a bubble never covers
    static func handCards(_ hand: [Int], selected: Int?, in area: CGRect, rows: Int, card: CGSize, selectedCard: CGSize) -> [(card: Int, frame: CGRect)]
    static func pieces(_ taken: [Int], in area: CGRect, measure: (String) -> CGFloat) -> [(label: String, frame: CGRect)]
}
```
Geometry from mock ① (frame 960×600 = the stage, u = 9.6 px; x in u, y in % of the stage height): felt x 15.6…84.4, y 16…71; another seat's centre `(50 + 35.1 cos a, 40 + 26.3 sin a)`, box 26u × 17.2u holding, top to bottom, sprite 7.5u, name, status (face-down card 2.7u × 3.75u, mock `#2B4F8A`/`#3C66AA` stripes in white, or `plazaAuctionPicking`), strip, taken; my block at x 2.9u, top 78.3, sprite 8.75u with name, score and taken right of it, 18.6u wide; the pot card 10.2u × 13.8u centred at (50u, 44), a carried card behind it at (+1.5u, −0.6u) turned −6°, `carry` 1.4u right of the card, 13u wide; the deck 5.4u × 7.5u, 2.3u left of the card, its count under it; the bar as chip's (1.5u × 1.3u segments, 0.3u gaps, room for "15") 0.8u under the card; the guide 42u wide, 0.4u under the bar, two rows (`guideEvent`, `guideLine`); my hand from x 21.5u to 97u, bottom at 93, cards 5.2u × 7.3u with 0.6u gaps, the selected 7.5u × 10.4u raised 1.7u; strip cells 1.46u × 1.77u, 0.1u apart; taken pieces 2.7u × 2.1u, 0.3u apart. What that gives before any shrink: at 600×372 (u 5.952, origin (2.4, 0)) felt (95.3, 59.5, 409.5 × 204.6), card (269.6, 122.6, 60.7 × 82.1), seat 154.8 × 102.4, hand x 130.4…579.7; at 960×640 (u 9.6, origin (0, 20)) felt (149.8, 116, 660.5 × 330), card (431, 217.8, 97.9 × 132.5), seat 249.6 × 165.1, hand x 206.4…931.2.

**Plan decisions** (legibility first, #393): a cell is at least `measure("15") + 2` wide and `lineSmall + 4` tall in the small font; a hand card at least `measure("15") + 4` wide in the body font. In order, as far as the limits need: a strip folds 1 → 2 (1–8 / 9–15) → 3 rows (5 each); hand cards narrow; sprites shrink to `lineSmall + 2`; seat boxes shrink in 2 % steps away from the middle (`seatBox`). Taken pieces show in order; what does not fit becomes one `plazaAuctionTakenMore(n)` piece after the first ("+4 외 3장", §5.3). While the field is open the hand flows into the room right of the corner, bottom-aligned, in up to two rows (`cornerHand`); the corner may cover my block and other seats, never the middle (§5.7). The closed field's badge keeps clear of my hand, name, score and taken row (it may cover my sprite's lower part).

- [ ] **Step 1: Write the failing tests** (`@MainActor`, `async`):
  - `testTheMockNumbersAtBothSizes`: 4 seats, field closed, real text: felt, card and hand x-range as above (accuracy 0.5); `seatShrink == 1` at 960×640.
  - `testSixSeatsStayLegibleAndApartAtEverySize` (Review Focus 3): n in 2...6; 600×372, 760×480, 960×640; scales 1 and 2; real and 1.5× text; field closed, open with the bar alone, open with the tallest log `cornerClearsCentre` allows: `isClear(limits: Set(Limit.allCases))`; every cell and all 15 hand cards at their minimums; `stripRows == 1` for n ≤ 4 at 960×640 with real text.
  - `testTheHandMovesRightOfTheOpenCorner`: 600×372, field open: `hand` apart from the corner and the middle, `handRows <= 2`, 15 cards legible.
  - `testTakenPiecesShortenToTheFirstAndACount`: `[8, -3, 10, 4, 1]` in a two-piece room → `["+8", "외 4장"]`; in a wide room every label; no label contains U+2212.
  - `testTheSelectionStartsInTheMiddleAndFollowsTheNearestCard`: `selection(previous: nil, hand: Array(1...15)) == 8`; 12 cards → the 6th; previous 14 gone from `[4, 5, 13, 15]` → 13; `moved(15, by: 1, …) == 15`; `moved(5, by: -1, hand: [4, 5, 13]) == 4`.
- [ ] **Step 2: Run** `swift test --filter PlazaAuctionTableLayoutTests`: fails to compile. **Step 3: Implement.** **Step 4: Run** it: pass.
- [ ] **Step 5: Inject two faults, one at a time:** strips never fold; the badge limit dropped. See a test fail for each; restore.
- [ ] **Step 6: Commit** `feat(team): lay out the number auction table`.

### Task 3: The auction table panel

**Files:**
- Create: `HUD/PlazaAuctionTablePanel.swift` (`PlazaAuctionBoard`, `PlazaAuctionModel`, `PlazaAuctionPointArt`, `PlazaAuctionTablePanel`); Test `Tests/PokeTokenBarTests/PlazaAuctionTablePanelTests.swift`
- Modify: `HUD/PlazaPanel.swift` (`.auctionTable` right after `.chipTable` in `stackOrder`, in `swallowingWholeWindow`, not in `hiddenInPhotoMode`), `PlazaInteraction.swift` (`PlazaOverlayContent.auctionTable`, its `tablePanel`, no `default`), `PlazaWindowController.swift` (`auctionModel`, `auctionPanel` in the `hud` list in stack order, `setAuctionBoardForTesting`, an `.auctionTable` case in `handleOverlayKey` that Task 9 fills), `PlazaAuction.swift` (`pointArt`), `TeamLocalization.swift` (strings below); the pinned lists and overlay switches of *What main has* (Windows counts 17 → 18, `.auctionTable` in the shown set at `:210`; Mac 19 → 20 subviews, chat bar at `subs[19]`)

**Interfaces (Produces):**
```swift
enum PlazaAuctionPointArt: Equatable, Sendable { case plain, items(plus: String, minus: String) }
extension PlazaAuction { static let pointArt: PlazaAuctionPointArt = .plain }   // PLACEHOLDER until the owner's pick (Task 11)
struct PlazaAuctionBoard: Equatable {
    struct Seat: Equatable {
        var id: String; var name: String; var nameColor: PlazaColor; var mon: TeamMonSummary
        var held: [Int]      // the strip: cards not yet revealed as played (a two-player opponent's removed cards stay); mine: my hand
        var taken: [Int]; var played: Bool; var state: State
        enum State: Equatable { case playing, away, left }
    }
    struct Reveal: Equatable { var cards: [Int]; var cancelled: Set<Int>; var winner: Int?; var pot: [Int] }   // by board seat, 0: none
    enum Center: Equatable {
        case countdown(Int)
        case playing(pot: [Int], deckLeft: Int, event: String?, line: String, reveal: Reveal?)
        case result(lines: [String])
    }
    var seats: [Seat]; var center: Center; var bar: PlazaTableBar?
    var selected: Int?; var canPlay: Bool; var score: Int; var twoPlayer: Bool
    var chatOpen: Bool; var note: String?; var revealed: Int   // revealed rows: the motion runs once when it grew by exactly one
}
@MainActor @Observable final class PlazaAuctionModel { var board: PlazaAuctionBoard?; var names: [Int: String] = [:]; var items: [String: PlazaImage] = [:] }
@MainActor final class PlazaAuctionTablePanel: PlazaPanel {   // id .auctionTable, anchor .fill
    init(model: PlazaAuctionModel, chat: PlazaTableChatModel, icons: any PlazaIconSource, art: PlazaAuctionPointArt = PlazaAuction.pointArt,
         reduceMotion: @escaping () -> Bool = { PlatformPlaza.reduceMotion() }, clock: PlazaAnimationClock = PlazaAnimationClock(interval: 1.0 / 30))
    func prefetch(cards: [Int]); var isAnimating: Bool { get }
    private(set) var placed: Placed; private(set) var unplaced: [String: TimeInterval]; func forgetUnplaced()
}
func setAuctionBoardForTesting(_ board: PlazaAuctionBoard?)   // PlazaWindowController: opens the table as a game does
```
Hits: `"card"` with `index` = the card's number on a hand card (the raised selected card first), only while `canPlay` or the seat is away; `"chat"` on the badge; `"table"` elsewhere, and everywhere while a reveal's motion runs. Drawing (§5): the scrim and felt as chip; the plate through `PlazaTablePlate` with `plazaAuctionGameName` (countdown note `plazaAuctionPickGuide`); the pot card as the art says (`.plain`: plus body `#F3D77A` with an inner `#FFF6D6` panel and `#4A3505` text, minus `#5B3A8C` with `#E7DCF6` and `#2A1450`; the label in the body font, magnified, always the largest thing), carried cards behind it and `plazaAuctionCarried(sum:)` in `carry`; the deck as chip's backs with `plazaAuctionDeckLeft`; the bar through `PlazaTableBar.draw`; the guide's two rows; seats (sprite, name, status, strip, taken, faded 0.45 with `plazaAuctionAway` or `plazaAuctionLeft`, `plazaAuctionRemovedNote` under a two-player opponent's strip); my block with `plazaAuctionMyScore`; my hand as card faces (다) over `1...15` with dex-`n` pictures and `model.names[n]`. **Plan decision:** a hand card carries its picture only while it is at least 32 pt wide; narrower, only the selected card does (§7 leaves it to the render; Task 4 shows both). The reveal: every played seat's card turns over in its `status` slot as number and bands (no picture) over `flipAnimation`; a cancelled card gets two `#FF6B57` strokes at 0.75 alpha, the winner's a `#FFD76A` rim; from `flyStart` the pot flies to the winner's taken row over `flyAnimation`, or stays with the carry label. A face-down card never carries a number. Bubbles as chip (`PlazaTableBubbleBoard`, avoiding `centre`, my hand, other seats and the corner).

Strings: `plazaAuctionGameName` "숫자 경매"; `plazaAuctionPickGuide` "←→ 고르기 · ↑ 내기"; `plazaAuctionPicking` "고르는 중…"; `plazaAuctionDeckLeft(_:)` "남은 8장"; `plazaAuctionCarried(sum:)` "함께 걸림 · 합 +13"; `plazaAuctionMyScore(_:)` "지금 12점"; `plazaAuctionRemovedNote` "이 가운데 3장은 빠져 있어요"; `plazaAuctionAway` "자리 비움"; `plazaAuctionLeft` "나감"; `plazaAuctionSeatLabel(name:held:taken:played:)` "지아 · 카드 9장 · 가져감 +4 -2 · 냈어요"; `plazaAuctionPotLabel(_:)` "걸린 점수 카드 +6 +7 · 합 +13"; `plazaAuctionHandLabel(card:name:selected:)` "14 딱충이, 고름".

- [ ] **Step 1: Write the failing tests** (a `Rig` as `PlazaChipTablePanelTests.Rig`):
  - `testThePanelShowsOnlyWithABoard`; `testFaceDownCardsCarryNoNumber` (a played seat's `.status` item has empty text; no placed text in any seat equals a number outside its `held` strip).
  - `testTheRevealWithSixSeatsTheFieldAndBubblesNeverOverlaps` (Review Focus 3): n in 2...6, the three viewports, scales 1 and 2, real and 1.5× text, boards "early", "late", "reveal" (a cancelled pair, a carried pot, a winner) and "result", field open and closed, a two-line bubble at every seat: no two placed frames overlap except a bubble over a neighbour's strip; no bubble meets `centre`; every text row is at least as wide as its measured line.
  - `testTwoRevealsAtOnceShowTheLastWithoutMotion` (Review Focus 4): `revealed` 3 → 5 renders once, `isAnimating` false, the reveal drawn is board 5's; 5 → 6 runs the clock for `(flyStart + flyAnimation) / clock.interval` driven beats, then stops; Reduce Motion runs nothing.
  - `testTheBarRedrawsOnlyWhenASegmentGoesOut`, `testAHiddenTableCostsNothing`, `testABeatNobodyDrewEndsTheClock` (as chip's).
  - `testHandCardsAreHitByNumberOnlyWhileICanPlay` (the raised card's frame wins; `canPlay == false` → `"table"`; during the motion → `"table"`).
  - `testANarrowHandKeepsThePictureOnTheSelectedCardOnly`; `testTheResultFitsAndKeepsTheCloseHint` (head, six ranks, the removed line, the nobody line, both sizes, 1.5× text); `testGuideTextBreaksAtSpacesOnly` (real engine, 600×372: the event row's pieces joined by " " equal the board's `"가나다라마바사님이 15 내고 +13 가져갔어요 · 12 꽝(지아, 민수)"`).
  - Update the pinned lists.
- [ ] **Step 2: Run** `swift test --filter "PlazaAuctionTablePanelTests|PlazaHUDControlsTests"`: fails to compile. **Step 3: Implement.** **Step 4: Run** `swift test --filter "PlazaAuctionTable|PlazaChipTable|PlazaTableChat|PlazaHUD|PlazaPanelRender|PlazaWindowTests|PlazaCard"`: pass.
- [ ] **Step 5: Inject two faults, one at a time:** the panel rendering on every equal board; the motion starting on a jump of two. See a test fail for each; restore.
- [ ] **Step 6: Commit** `feat(team): add the number auction table panel`.

### Task 4: The sheet, the long texts and the point-card candidates

**Files:** Create `Tests/PokeTokenBarTests/PlazaAuctionTableRenderTests+Mac.swift` (in `mac-only.txt`); Modify `PlazaPanelCostTests+Mac.swift` (`testAuctionTableRenderCost`), `Platform/Windows/WindowsSelftestPlazaPanels.swift` (capture, `plaza.auctionCost`, `plaza.auctionName`), `assets/windows/SHOT-LIST.txt` (`plaza-number-auction.png`; `plaza-auction-name.png | … | not-for-docs`).

- [ ] **Step 1: Write the sheet** `testWriteTableSheet`, gated on `PTB_PLAZA_HUD_OUT` (plaza map behind, scale 2), ONE png labelled "sample data": rows 600×372 and 960×640; columns 2, 4 and 6 players at "초반 · 고르는 중" (round 1, 15 cards, selected 8), "후반 · 낸 뒤" (round 11, two seats played, bar at 4 and red), "공개 · 꽝과 가져감" (12 12 cancelled, 15 takes a carried +7 +6) and "결과" (with a two-player removed line and a nobody line); at 600×372 also "말풍선 · 대화 줄 · 입력창" (6 seats, bubbles at three seats, four log lines, the field open while picking). Names and Pokémon from the mock (하늘 25, 지아 133, 민수 7, 유진 39, then 1 and 4) plus one long name; card pictures and names through `PlazaStoreIconSource()` and `PokemonNameClient.shared`. Then **the hand strip** (decided, not a choice): 15 and 9 cards at both sizes, pictures on every card and on the selected only. Then **the long-text strip** at 600×372 with real and 1.5× text: the invitation (`plazaGameCardTitle(host: "가나다라마바사아자차카타", game: plazaAuctionGameName)` with the three rule lines), the roster line, the result banner, the table head; any cut piece outlined in red. Then **the point-card candidate strip**, numbered, none marked: **1** (가) number and colour only; **2–4** (나) item pairs with the black outline swapped for a darker tone of each body (`PlazaThrowItems.trimmed`, `swapped`): `nugget` / `black-sludge`, `star-piece` / `poison-barb`, `big-nugget` / `smoke-ball`; each candidate as the pot card (+8 and −3) at 960×640, a taken row ("+8 -3 +10") and the card alone at 4×; an item that did not download keeps its cell marked "(받지 못함)".
- [ ] **Step 2: Measure** `testAuctionTableRenderCost` (6 seats, 960×640, scale 2: the mean of 200 renders after a step and of 200 motion beats; print both; beats above 4 ms: clock to 20 per second, said in the PR).
- [ ] **Step 3: Windows** (§11): after the chip block, a 6-seat FIXTURE board through `setAuctionBoardForTesting`, `expect("number auction table with 6 seats", present: [.auctionTable], png: "plaza-number-auction.png")`, `plaza.auctionCost`, and the long-name pieces at 600×372 into `plaza-auction-name.png` (as `plaza.chipName`). Dispatch `windows-app` (`-f level=light -f fast=true`); read the cost and look at both captures for cut text.
- [ ] **Step 4: Commit** `test(team): render the number auction table sheet`. Run the plaza filter; dispatch `windows-app` full and compare the idle windows with `main`.
- [ ] **Step 5: STOP. Show the sheet and both Windows captures** (`open -g`, full paths) and ask the owner in Korean: does the table match mock ① and is every cell readable with six seats; which point-card number. Do not choose. Start Task 5 at once; do not wait for the art answer.
- [ ] **Step 6:** Once the layout answer is yes (or its changes are in), open **PR A** (Tasks 1–4, not reachable; images: the sheet and the captures, labelled sample data, the art marked placeholder) and merge it after its checks finish green.

### Task 5: Kind, cards, judging, state, bounds and merge

**Files:** Modify `PlazaAuction.swift`; `PlazaGame.swift` (`PlazaGameKind.auction`, `maxPlayers`, `offered`; `PlazaGameState.auction`; `accepted`; `precedes`); `PlazaGameView.swift` (`PlazaGameMenu.kinds = PlazaGameKind.offered`); `TeamLocalization.swift` (`plazaGameName(.auction)` → `plazaAuctionGameName`; `plazaGameRules(.auction)` = the three §3.8 lines, verbatim); Test `Tests/PokeTokenBarTests/PlazaAuctionTests.swift`, `PlazaGameTests.swift`, `PlazaHUDMenusTests.swift:92` (iterates `offered`).

**Interfaces (Produces):**
```swift
struct PlazaAuctionState: Codable, Hashable, Sendable {
    var rows: [[Int]] = []      // one per revealed round, by seat; 0: no card (not playing at that reveal). rows.count is the round in play
    var auto: [Int] = []        // seats the dealer waited for and played the smallest card for in the last reveal, ascending
    var timeouts: [Int]         // by seat, timeouts in a row, 0...awayAfter
    var left: [Int] = []        // seats out, ascending; written once, with the end
    var step = 0                // +1 with every write
    init(players: Int)
}
struct PlazaAuctionBid: Codable, Hashable, Sendable {   // rides its sender's presence
    var game: String; var round: Int; var card: Int     // card 0: "I'm back" only
    static func accepted(_ b: PlazaAuctionBid?) -> PlazaAuctionBid?   // game 1...maxFieldBytes bytes, round 0..<15, card 0...15
}
struct PlazaAuctionOutcome: Equatable { var taken: [[Int]]; var pot: [Int]; var nobody: [Int] }
struct PlazaAuctionStanding: Equatable { var id: String; var seat: Int; var taken: [Int]; var score: Int; var left: Bool }
extension PlazaAuction {
    static let pointCards = Array(1...10) + Array(-5 ... -1), twoPlayerRemoved = 3
    static let pickSeconds: TimeInterval = 15, revealSeconds: TimeInterval = 2.5, resultSeconds: TimeInterval = 8
    static let awayAfter = 2, ranksLeavers = false, maxStep = 1_000
    static func rounds(players: Int) -> Int                          // 15; 12 at 2 players
    static func points(seed: UInt64, players: Int) -> [Int]          // the point cards in play, in order
    static func removedPoints(seed: UInt64, players: Int) -> [Int]   // ascending; empty above 2 players
    static func removedCards(seed: UInt64, players: Int, seat: Int) -> [Int]
    static func hand(_ s: PlazaGameState, seat: Int) -> [Int]        // 1...15 minus removed minus played, ascending
    static func autoCard(_ hand: [Int]) -> Int?                      // the smallest
    static func winner(bids: [Int], potSum: Int) -> Int?             // values played once survive; ≥ 0 highest, < 0 lowest; nil: all cancelled
    static func outcome(rows: [[Int]], points: [Int], ended: Bool) -> PlazaAuctionOutcome
    static func outcome(_ s: PlazaGameState) -> PlazaAuctionOutcome
    static func standings(_ s: PlazaGameState) -> [PlazaAuctionStanding]   // highest score first, then id; unranked leavers last
    static func accepted(_ a: PlazaAuctionState, players: Int, seed: UInt64) -> PlazaAuctionState?
    static func keys(_ a: PlazaAuctionState?) -> [Double]; static func tie(_ a: PlazaAuctionState?) -> String   // as PlazaChip's
}
extension PlazaGameKind { static var offered: [PlazaGameKind] { get } }   // every kind but .auction; deleted in Task 12
```
Shuffles as chip's deck (`for i in stride(from: a.count - 1, to: 0, by: -1) { a.swapAt(i, Int(g.next() % UInt64(i + 1))) }`): points from `PlazaSplitMix64(seed: seed ^ 0xA0C7_10A5)` over `pointCards`, the first `rounds` in play, the rest removed; a seat's removed cards the last 3 of `1...15` shuffled by `PlazaSplitMix64(seed: seed ^ 0x5EA7_C0DE &+ UInt64(seat))`. `outcome` replays rows: the pot is the carried cards plus the round's card; `winner` takes it all; nil carries it; with `ended` the cards on the table belong to `nobody`. **Plan decisions:** `auto` leaves out seats that were already away (the dealer did not wait for them; their seat already says so), so the line names a real timeout; an early end (fewer than two active) leaves the carried pot and the round's card to nobody, as the last round's cancel does; `maxStep` bounds only what arrives (a game writes at most about 70 steps: 15 reveals, a return needs two timeouts first, one end), so no step-cap path. `accepted` refuses: players outside 2...6; more rows than `rounds`; a row whose length ≠ players or a value outside 0...15; a seat that plays a non-zero card twice; a removed card played at 2 players; `timeouts` of another length or outside `0...awayAfter`; `auto`/`left` unsorted, repeated or out of range; `step` outside `rows.count...maxStep`; a payload while recruiting or on another kind (and auction refuses `draw`, `berry`, `chip`); all rows revealed without `endedAt`. `precedes` compares `PlazaAuction.keys` after chip's; the shortcut becomes `a.berry == b.berry && a.chip == b.chip && a.auction == b.auction`; the auction tie comes last.

- [ ] **Step 1: Write the failing tests** in `PlazaAuctionTests`: `testThePointCardsAreShuffledBySeed` (`points(seed: 1, players: 4).sorted() == pointCards.sorted()`; at 2 players 12 in play, `removedPoints.count == 3`, together all 15; `removedCards(…seat:)` 3 distinct values in 1...15, two seats differ for some seed in 1...20; above 2 players both empty); `testTheSameSeedDealsTheSameOnEverySystem` (FNV-1a 64 as `PlazaChipTests.fnv1a64` over `points(seed: 7, players: 4)`, `points(seed: 7, players: 2)`, `removedCards(seed: 7, players: 2, seat: 1)`, pinned once on the Mac; the Windows run proves them); `testTheWinnerFollowsTheSpecExamples` (`winner(bids: [15, 15, 12, 9], potSum: 6) == 2`; `[1, 1, 2, 2, 5]` at −3 → 4; `[7, 7, 7, 3]` at 4 → 3; `[4, 4, 9, 9]` → nil; `[3, 8]` at 0 → 1; `[0, 5, 0, 2]` at −1 → 3); `testCarriedCardsJoinTheNextRoundAndTheSumDecides` (points `[3, -2, 5]`, rows `[[4,4],[6,6],[2,9]]` → seat 1 takes `[3, -2, 5]`; points `[-5, 2, 1]`, rows `[[4,4],[3,8]]` → sum −3, seat 0 takes `[-5, 2]`; points `[2, -2, 1]`, rows `[[5,5],[3,8]]` → sum 0, seat 1); `testTheLastRoundAllCancelledGoesToNobody` (points `[7, 1]`, rows `[[4, 4], [9, 9]]`, ended: `nobody == [7, 1]`, every `taken` empty); `testAnEarlyEndLeavesTheTableToNobody` (points `[7, 1, 3]`, rows `[[4, 4]]`, ended: `nobody == [7, 1]`); `testHandsLosePlayedAndRemovedCards`; `testStandingsRankHighestFirstAndPutLeaversLast` (a 14, b 20 left, c 14 → a and c level, b last); `testAPayloadOutOfBoundsIsRefused` (each refusal above; an honest 6-seat payload passes); `testABidOutOfBoundsIsDropped` (empty or 65-byte game, round −1 or 15, card −1 or 16). In `PlazaGameTests`: `testAnAuctionStateWithMoreStepsWins`; `testTwoAuctionDealersWithTheSameStepAgreeEverywhere` (`merged(a, b) == merged(b, a)`); `testACopyWithoutTheAuctionPayloadLoses` (§10); `testARecruitingGameCarriesNoAuctionPayload`; `testAnAuctionPayloadOnAnotherKindIsRefused`; `testTheNumberAuctionIsCappedAtSixPlayers`; `testTheMenuDoesNotOfferTheNumberAuctionYet` replacing `testTheMenuOffersEveryGame` (`== [.bomb, .draw, .berry, .chip]`).
- [ ] **Step 2: Run** `swift test --filter "PlazaAuctionTests|PlazaGameTests|PlazaHUDMenus"`: fail. **Step 3: Implement.** **Step 4: Run** it and `"PlazaGame|PlazaChip|PlazaBerry|PlazaDraw"`: pass.
- [ ] **Step 5: Inject three faults:** `winner` without cancelling equal values; `accepted` without the repeated-card check; the shortcut without `auction`. See each fail; restore.
- [ ] **Step 6: Commit** `feat(team): add the number auction cards, judging and state`.

### Task 6: The moves

**Files:** Modify `PlazaAuction.swift`; Test `PlazaAuctionTests.swift`.

**Interfaces (Produces;** each returns the next state with `step + 1`, or nil when `s` does not allow it; `playing` = seats in play; active = playing with `timeouts < awayAfter`**):**
```swift
extension PlazaAuction {
    static func active(_ a: PlazaAuctionState, playing: Set<Int>) -> Set<Int>
    /// The dealer's reveal of the round in play: each playing seat's card from `bids` (seat → a card in its hand), the smallest for every other
    /// playing seat, 0 for the rest. A seat with a bid: timeouts 0; a waited-for seat without one: +1 (max awayAfter) and into `auto`; an away
    /// seat: unchanged. The last round ends the game in the same write.
    static func revealed(_ s: PlazaGameState, bids: [Int: Int], playing: Set<Int>, at t: Double) -> PlazaGameState?
    static func returned(_ s: PlazaGameState, seat: Int) -> PlazaGameState?   // an away seat: timeouts 0; nil when not away (the same 0 twice)
    static func ended(_ s: PlazaGameState, playing: Set<Int>, at t: Double) -> PlazaGameState   // left = not playing; winner = single best ranked
}
```
- [ ] **Step 1: Write the failing tests:** `testARevealPlaysTheBidsAndTheSmallestForTheRest` (seats 0, 1 bid 12 and 9, seat 2 playing without a bid, seat 3 not playing: row `[12, 9, 1, 0]`, `auto == [2]`, `timeouts == [0, 0, 1, 0]`); `testTwoTimeoutsInARowMakeASeatAwayThatIsNotListedAgain` (second reveal: `timeouts[2] == 2`, `auto == [2]`; third: `auto == []`, `timeouts[2] == 2`, its smallest still played); `testAReturnClearsAwayOnceAndTheSameZeroTwiceChangesNothing`; `testTheLastRevealEndsTheGameInTheSameWrite` (row 15 → `endedAt == t`, winner the single best, `accepted` passes); `testTheEndRanksWithoutLeavers` (`left == [1]`, winner among 0 and 2); `testTwoPlayersPlayTwelveRoundsWithoutTheRemovedCards` (Review Focus 5: a 2-seat game revealing each seat's smallest every round ends after row 12, no row holds a removed card, `hand` is empty at the end).
- [ ] **Step 2: Run** `swift test --filter PlazaAuctionTests`: fail. **Step 3: Implement.** **Step 4: Run** it: pass.
- [ ] **Step 5: Inject two faults:** an away seat counted into `auto`; a reveal that leaves `timeouts` of a bidding seat as they were. See each fail; restore.
- [ ] **Step 6: Commit** `feat(team): add the number auction moves`.

### Task 7: The engine: dealer, clocks and bids

**Files:** Create `PlazaAuctionLocal.swift`; Modify `PlazaGame.swift` (`// MARK: - 숫자 경매`; the `tick` branch beside chip's; `bids:` parameter; the lock payload `PlazaAuctionState(players:)`; `dropAbandoned`'s guard gains `|| s.auction != nil`); Test `Tests/PokeTokenBarTests/PlazaAuctionEngineTests.swift`.

**Interfaces (Produces, on `PlazaGameEngine`):**
```swift
enum PlazaAuctionPhase: Equatable, Sendable { case countdown(left: TimeInterval), picking, reveal(left: TimeInterval), over }
enum PlazaAuctionAnswer: Equatable, Sendable { case ignored, sent, back }   // back: an away player's key, which only returns them
func auctionPhase(now: Date) -> PlazaAuctionPhase?
var auctionDealer: String? { get }; var auctionPlaying: Set<String> { get }; var auctionBid: PlazaAuctionBid? { get }
func auctionPickLeft(now: Date) -> TimeInterval?        // seconds of the pick on my clock; nil outside picking
mutating func bidAuction(card: Int, now: Date) -> PlazaAuctionAnswer
// tick(...) gains `bids: [String: PlazaAuctionBid] = [:]`
```
`PlazaAuctionLocal`: `game`, `lockSeen`, `revealed` (rows last observed), `roundSeen` (first sight of that count; the lock for round 0), `hostAbsentSince`, `lackSince`, `playing`, `dealer`, `bid`; `pickStart = roundSeen + (revealed == 0 ? PlazaGame.countdownSeconds : PlazaAuction.revealSeconds)`. **Clocks (§3.3, §4), Plan decision:** a machine stamps `roundSeen` when it first sees a new row count, however many rows arrived (two at once count once), so the reveal scene and the next pick run from its own sight. Phase: `.over` once ended, except `.reveal` for `revealSeconds` after the last row when the end came with it (the last reveal shows before the result); `.countdown` before `pickStart` at round 0; `.reveal(left)` before `pickStart` later; else `.picking`. A new dealer keeps its own `roundSeen` (never reset on becoming dealer); the round grows by at most the 3 s handover (§12). **Dealer tick** (its own `.picking` or `.reveal`, only while `isolated` is false), in order: (1) end when active seats have been fewer than two for `PlazaBomb.absenceGrace`; (2) `returned` for each away playing seat whose bid (the others' from `bids`, mine from local) has this game and `round == rows.count`; (3) at or after its own `pickStart`, `revealed` when every active seat has a valid card bid (this game, this round, a card in its hand), or when `pickStart + pickSeconds` has passed. **My key** (`bidAuction`): `.ignored` outside my `.picking`, when not a player, for a card not in my hand, or after a non-zero bid for this round; away → bid `{round, 0}` and `.back` whatever the card; else `.sent`.

- [ ] **Step 1: Write the test room** as `PlazaChipEngineTests.Room` (`:13`), `Entry` carrying `bid`; `bid(_ id:, card:)`; `forge(_ id:, bid:)`.
- [ ] **Step 2: Write the failing tests:** `testFourPlayersPlayAGameToTheEnd` (bids 2 s into each pick: 15 rows, every engine the same state and standings); `testThePickWaitsForTheCountdownAndTheRevealScene` (a bid at lock + 2.9 s `.ignored`, + 3.1 s `.sent`; after a reveal 2.4 s from my sight `.ignored`, 2.6 s `.sent`); `testAllBidsRevealWithoutWaiting`; `testATimeoutPlaysTheSmallestAndAnAwaySeatIsNotWaitedFor`; `testAnArrowBringsAnAwaySeatBackAndItMayStillBid` (`.back`, then after the return a card for the same round `.sent` and played); `testABidForAnOldRoundIsNeverPlayedInTheNextOne` (Review Focus 2: a forged `{round r, 11}` with 11 still in hand is ignored in round r + 1, which times out); `testABidFromAnotherGameOrWithAPlayedCardIsDropped`; `testABidThatArrivesAfterTheDealersClockIsNotPlayed` (Review Focus 1: `lag["c"] = 0.4`, c bids 14 at 14.9 s on its clock: the row has c's smallest, `auto == [c's seat]`, 14 is still in c's hand); `testAMachineThatMissedARevealCountsFromItsOwnSight` (Review Focus 4: c hears nothing for two reveals, then both: its phase is `.reveal(left: 2.5)` at that moment and `auctionPickLeft == 15` 2.5 s later); `testALeaverIsNotWaitedForAndFewerThanTwoActiveSeatsEndTheGame` (`left == [c's seat]`, its taken cards kept, ranked out); `testATakeoverMidRoundRevealsTheBidsAlreadyOut` (§9: b and c bid, the host a vanishes; after 3 s b deals and reveals b's and c's cards with a's 0); `testTheNewDealerTimesThePickFromItsOwnSightOfTheRound`; `testTheLastRevealShowsBeforeTheResult`; `testTheLongestGameEndsInsideTheGameLife` (`XCTAssertLessThan(PlazaGame.recruitSeconds + PlazaGame.hostGrace + PlazaGame.countdownSeconds + 15 * (PlazaAuction.pickSeconds + PlazaAuction.revealSeconds + PlazaBomb.absenceGrace) + PlazaAuction.resultSeconds + 2 * 45, PlazaGame.maxLife)`, and a run with `skew = ["a": 45, "b": -45]` bidding 14 s into each pick ends while every engine's `phase(now:)` is not nil); `testTheSameGameEndsTheSameWithClocksFortyFiveSecondsApart`; `testACutOffDealerWritesNothingAndStepsOut`; `testACopyWithoutTheAuctionPayloadIsNeverDealt` (§10); `testAnEndedAuctionNeverComesBack` (#396); `testWhenAllPlayersLeaveTogetherAWatcherDropsTheGame`.
- [ ] **Step 3: Run** `swift test --filter PlazaAuctionEngineTests`: fail. **Step 4: Implement.** **Step 5: Run** `"PlazaAuction|PlazaGame|PlazaChip|PlazaBerry|PlazaDraw"`: pass.
- [ ] **Step 6: Inject four faults:** a bid for an old round accepted; `dropAbandoned` without `s.auction`; `roundSeen` reset on becoming dealer; an away seat waited for. See each fail; restore.
- [ ] **Step 7: Commit** `feat(team): deal the number auction in the game engine`.

### Task 8: The bid in my presence

**Files:** Modify `Team/TeamWire.swift` (`@LossyOptional var gameBid: PlazaAuctionBid?` after `gameChoice`), `Team/TeamSession.swift` (`TeamMemberState.gameBid` through `PlazaAuctionBid.accepted`; `updateGame(_:join:bell:choice:bid:)`; `makePresence` sends the bid only with its game); Test `TeamWireTests.swift`, `TeamSessionTests.swift`, `TeamHostilePeerTests.swift`.

**Plan decision:** a field of its own rather than a generalised `gameChoice`. A new shape in `gameChoice` would reach v2.5.647–648 machines as an unreadable chip choice and break chip games between versions; three optional fields cost nothing on the wire because only one game runs at a time and each is sent only with its game.

- [ ] **Step 1: Write the failing tests:** `testAPresenceWithABidRoundTrips`; `testAPresenceWithoutABidDecodesAsBefore`; `testALaterBidShapeIsDroppedAndTheFrameKept`; `testMyBidReachesTeammatesAtOnce`; `testABidIsNotSentWithoutItsGame`; `testAnAbsurdBidIsDropped`.
- [ ] **Step 2: Run** `swift test --filter "TeamWireTests|TeamSessionTests|TeamHostilePeerTests"`: fail. **Step 3: Implement** (`testWireJSONCarriesNoUsageOrHostWords` still passes). **Step 4: Run** it: pass.
- [ ] **Step 5: Commit** `feat(team): carry the number auction bid in the plaza presence`. Run the plaza filter. Open **PR B** (Tasks 5–8; not reachable, not in the menu).

### Task 9: A player's plaza becomes the auction table

**Files:**
- Create: `PlazaAuctionView.swift` (`PlazaAuctionBoard.make`); Test `Tests/PokeTokenBarTests/PlazaAuctionControllerTests.swift`, `PlazaOverlayKeysTests.swift`
- Modify: `PlazaScene.swift:845` (`.up` joins `.left`/`.right` as plain-only), `PlazaWindowController.swift` (below), `TeamLocalization.swift` (below)

**Interfaces (Produces):**
```swift
extension PlazaAuctionBoard {
    @MainActor static func make(engine: PlazaGameEngine, now: Date, chatOpen: Bool, selected: Int?,
                                seat: (String) -> (name: String, color: PlazaColor, mon: TeamMonSummary)) -> PlazaAuctionBoard?
}
var auctionBoard: PlazaAuctionBoard? { get }; var isAuctionTableOpen: Bool { get }   // PlazaWindowController
private(set) var auctionTableKeyCount: Int   // ←, → and ↑ that passed the chat guard (Task 12's selftest)
```
What each part does:
- **Board:** seats rotated so I am index 0; an opponent's `held` is 1...15 minus its revealed cards (removed cards stay), so a bid never shows before its reveal; `played` from that seat's presence bid for this round (or mine); `.left` when not in `auctionPlaying` (after the end, `left`), `.away` at `awayAfter`; `.playing` carries the pot from `outcome`, `deckLeft = rounds − rows.count − 1`, `event` the last reveal's line, `line` `plazaAuctionPickGuide` or `plazaAuctionWaiting(n)` (active seats without a bid), and during `.reveal` the last row as `Reveal` with `line` the timeout line; `bar = PlazaTableBar.make(left: engine.auctionPickLeft(now:))`; `canPlay` while picking, not bid, not away; `note` `plazaAuctionAwayNote` while away. Built on each game step and set only when it differs.
- **Selection:** the controller keeps `auctionSelected`, set to `PlazaAuction.selection(previous:hand:)` on each board (Plan decision: the first round starts on the middle card, each next one on the held card nearest the last selected, so the cursor stays where the eye is).
- **Keys** (`handleOverlayKey(.auctionTable)`, §6): nothing while `chatInput.isOpen`; ←/→ move the selection while `canPlay`; ↑ bids the selected card through `stepGame`; while away ←, → and ↑ call `bidAuction(card: 0, …)` (a return only); Enter opens the field; Space, Y, N and Esc do nothing during play; during the result Space or Esc closes. The menus already ignore `.left`/`.right`. **Plan decision:** ↑ reaches an overlay only without Command, Control or Option, as ← and → do, so a system shortcut never plays a card; a modified ↑ in the plaza menus stops moving their selection.
- **Clicks** (`"card"`): while away a return only; on the selected card a bid; on another card it becomes selected; they act whatever the field (§6).
- **Glue:** `stepGame` passes `bids` (in-plaza members' `gameBid`) and `bid: game.auctionBid` to `updateGame` at both calls; the closed-copy rule (`:1343`) and the lost-connection banner (`:1366`) read `PlazaGameKind(rawValue:)?.leavingKeepsTheGame == true` instead of listing kinds; `syncAuctionTable` and `closeTable`, `tableChatFieldChanged`, `countUnplacedBubbles`, `refreshTableChatLogHeight`, `tableChatSpoke` handle `.auctionTable` as they handle `.chipTable`. **Plan decision:** `chooseTableChatLog`'s chip-only rule becomes "the open table's layout keeps its middle and hand clear" for chip and auction alike (3, 2, 1, then no log lines). When I join, `auctionPanel.prefetch(cards: Array(1...15))` and `pokemonName` for each into `auctionModel.names`, and the picked art's items through `throwItem`, once per game.
- **Strings:** `plazaAuctionWaiting(_:)` "냈어요 · 2명 기다리는 중" (0: "냈어요"); `plazaAuctionTook(nickname:card:pot:)` "유진님이 15 내고 +13 가져갔어요" (nil: "내가 15 내고 +13 가져갔어요"); `plazaAuctionCancelled(card:names:)` "12 꽝(지아, 민수)", joined to the took line with " · "; `plazaAuctionAllCancelled` "모두 꽝 · 다음 카드와 함께 걸려요"; `plazaAuctionNobodyTook` "모두 꽝 · 아무도 못 가져가요" (the last round); `plazaAuctionTimedOut(names:)` "지아님 시간 초과 · 가장 작은 카드" (me alone: "시간 초과 · 가장 작은 카드를 냈어요"); `plazaAuctionAwayNote` "자리 비움 · ←→나 ↑를 누르면 돌아와요"; `plazaAuctionResultLine(name:score:taken:)` "유진 14점 · +13 +1"; `plazaAuctionResultLeft(name:)` "하늘 나감"; `plazaAuctionRemoved(points:cards:)` "빠진 카드 +3 -2 +7 · 하늘 2 5 9 · 지아 1 4 15"; `plazaAuctionNobody(_:)` "아무도 못 가져감 +7"; `plazaAuctionWinner(nickname:)` "유진님이 이겼어요!" (nil: "내가 이겼어요!"); `plazaAuctionTie(names:)` "공동 1등 유진 · 지아"; `plazaAuctionCloseHint` "스페이스나 Esc로 닫기". **Plan decision:** no particle right after a number (the spec's example reads "15로 +13을"), as chip's lines (`testTheEventLinesHaveNoObjectParticle`): a number read 십오 or 열다섯 takes a different particle.

- [ ] **Step 1: Write the test world** as `PlazaChipControllerTests` (`PlazaTypingChatInput`, `RecordingPlazaShell`, a settable `uptime`, a stub `pokemonName`).
- [ ] **Step 2: Write the failing tests:** `testUpReachesAnOpenOverlayOnlyPlain` (in `PlazaOverlayKeysTests`: ↑ → `[.up]`; Command-↑, Control-↑, Option-↑ and repeats → nothing; a plain ↑ still moves the game menu); `testTheTableOpensForPlayersAndHidesEveryPanelButTheLog`; `testArrowsSelectAndUpPlaysOnlyWhilePicking`; `testUpTwiceOrHeldPlaysOneCardAndNothingDuringTheReveal` (Review Focus 2); `testACardClickSelectsAndASecondClickPlays` (also with the field open); `testTypingAtTheTableNeverPlays` (§9: with the field open ←, → and ↑ change neither selection nor bid; Esc closes only the field; the line survives the lock and the result's close with no `focusScene`); `testSpaceYNAndEscDoNothingDuringPlay`; `testAwayShowsOnMySeatAndAnyArrowBringsMeBack`; `testMyLateBidShowsTheCardThatWasPlayed` (Review Focus 1: after the reveal my hand lacks my smallest card, still holds the one I tried, and the line says my timeout); `testATwoPlayerTableHidesMyRemovedCardsAndNotesTheirs` (Review Focus 5); `testABidNeverShowsBeforeTheReveal` (§9: a teammate's bid of 12 rides presence: their `held` still has 12, `played` is true; after the reveal it has not); `testTheSelectionStartsInTheMiddleThenFollowsMyLastCard`; `testTheBarCountsFromWhenISawTheRoundAndRendersOncePerSecond`; `testTheNamesAndPicturesAreAskedOnceWhenIJoin` (1...15 once each); `testTheResultShowsEightSecondsThenTheHUDComesBack`; `testSpaceOrEscClosesTheResultAtOnce`; `testEscAndSpaceAreDroppedForASecondAfterTheResultClosesByItself`; `testASeatedLineIsABubbleAndOtherLinesStayInTheLog`; `testTheLogShowsAsManyLinesAsTheMiddleAndMyHandAllow`; `testClosingThePlazaLeavesTheGameAndReopeningWatches`; `testNothingOfTheTableRunsWhileHidden`; `testTheRevealLinesHaveNoParticleAfterANumber`; `testNoAuctionTextHasTheTrueMinus` (every auction string and the rule lines: no U+2212).
- [ ] **Step 3: Run** `swift test --filter "PlazaAuctionControllerTests|PlazaOverlayKeysTests"`: fail. **Step 4: Implement.** **Step 5: Run** `"PlazaAuction|PlazaChip|PlazaBerry|PlazaGame|PlazaHUD|PlazaCard|PlazaChat|PlazaOverlayKeys"`: pass.
- [ ] **Step 6: Inject three faults:** arrows reaching the game while the field is open; ↑ forwarded with Command; an opponent's `held` dropping its bid card before the reveal. See each fail; restore.
- [ ] **Step 7: Commit** `feat(team): play the number auction at the plaza table`.

### Task 10: What watchers and the result show

**Files:** Modify `PlazaGameView.swift` (an auction branch as chip's: `alive`, `status`, no table), `PlazaWindowController.swift` (`gameChanged`: the winner's `.party`, a watcher's banner now, a player's when the table closes; `auctionResultBanner`), `TeamLocalization.swift` (`plazaAuctionStatus(cardsLeft:)` "숫자 경매 진행 중 · 남은 8장"; `plazaAuctionTieBanner(names:)` "🏆 숫자 경매 공동 1등: 유진 · 지아"); Test `PlazaAuctionControllerTests.swift`.

- [ ] **Step 1: Write the failing tests:** `testWatchersSeeTheCardsLeftAndNoTable` ("· 남은 14장", then 13 after a reveal); `testTheResultIsABannerForWatchersAndForPlayersAfterTheTable`; `testALeaverIsNeverNamedInATieOrAsAWinner`; `testTheInvitationClosesAtSixPlayers`; `testPlayersAreRingedDuringTheGame`; `testBeingIsolatedMidGameShowsTheLostConnectionBannerAndClosesTheTable`; `testAClosedPlazasRunningAuctionCopyIsNotAdopted`.
- [ ] **Step 2: Run** `swift test --filter PlazaAuctionControllerTests`: fail. **Step 3: Implement.** **Step 4: Run** `"PlazaAuction|PlazaGame|PlazaToggleModes"`: pass (`testInTheSmallestWindowThePillNeverCoversABannersText` included).
- [ ] **Step 5: Inject a fault:** the banner names a leaver; see it fail; restore.
- [ ] **Step 6: Have the strings reviewed** (Tasks 2, 3, 5, 9, 10) by a fresh reviewer (sonnet) against §3, §5 and "a first-time player knows what to do from the line alone"; apply. If any visible text changed since Task 4, render the sheet again and show the owner (#390).
- [ ] **Step 7: Commit** `feat(team): show the number auction to watchers and end it with a banner`.

### Task 11: The owner's point-card art

Do this as soon as the owner answers Task 4's question; it must land before PR D.

**Files:** Modify `PlazaAuction.swift` (`pointArt`; for an item pair `plusOutline`, `minusOutline` measured from the downloaded pictures as `PlazaChip.chipOutline` was), `HUD/PlazaAuctionTablePanel.swift` (drop the unpicked art), `PlazaAuctionTableRenderTests+Mac.swift` (drop the candidate strip; the sheet shows the pick).

- [ ] **Step 1: Write the failing test** `testThePointCardDrawsThePickedArtOrThePlainCardBefore` (with `.items`: before the pictures load the plain card draws; once loaded the picture with the outline swapped exactly, as `testTheChipPictureSwapsExactlyTheOutline`).
- [ ] **Step 2: Implement; run** `"PlazaAuctionTable"`: pass. Render the sheet and show the owner the picked card (`open -g`).
- [ ] **Step 3: Commit** `feat(team): draw the point cards with the owner's pick`. Run the plaza filter. Open **PR C** (Tasks 9–11, or 9–10 with Task 11 as its own small PR when the answer comes later), with the sheet and a render of a real board mid-reveal with a bubble and the open field; still not in the menu. Wait for its `windows` run to finish green.

### Task 12: Into the menu, Windows checks, documents

**Files:** Modify `PlazaGame.swift` (delete `offered`), `PlazaGameView.swift` (`kinds` back to `allCases`), `PlazaHUDMenusTests.swift` (`testTheGameMenuWithFiveGamesFitsTheSmallestWindow`), `PlazaGameTests.swift`, `PlazaGameControllerTests.swift`; `Platform/Windows/WindowsSelftestPlazaInput.swift` (`plazaAuctionKeysCheck`), `WindowsSelftestPlaza.swift` (call it after the chip check), `WindowsSelftestPlazaPanels.swift` (capture again); `assets/windows/SHOTS.txt` (through `scripts/import-windows-shots.sh`), `assets/screenshot-plaza-number-auction.png`, `TEAM.md`, `docs/reference/windows-differences.md` (only for a difference), the spec's status list (a dated line: shipped in PRs A–D).

- [ ] **Step 1: Write the failing tests:** `testTheMenuOffersEveryGame` back; `testChoosingTheNumberAuctionOpensItForEveryone` (M, ↓ four times, Space: kind `"auction"`, the three rule lines on the teammate's card); `testTheGameMenuWithFiveGamesFitsTheSmallestWindow` (600×372, scales 1 and 2, real and 1.5× text: every row inside the window, none overlapping, "숫자 경매 열기" whole).
- [ ] **Step 2: Implement** the menu change; run `"PlazaGame|PlazaAuction|PlazaHUDMenus"`: pass.
- [ ] **Step 3: Windows selftest** (§11) `plaza.auctionKeys`, shaped as `plazaChipKeysCheck` (real keys on CI only): a 3-seat FIXTURE table while picking; `tap` ← then → then ↑ add three to `auctionTableKeyCount`; a 0.9 s hold of ↑ adds one; Enter opens the field with focus and a typed ← lands in it with the count unchanged; Esc closes it; ↑ then counts at once; `drawList` holds the table (and the log when it has lines). Capture `plaza-number-auction.png`; report `plaza.auctionCost`. Dispatch `windows-app` (`level=full`, `fast=false`); read the check, the capture and the idle windows against `main`; a difference goes into `windows-differences.md`.
- [ ] **Step 4: Documents.** `scripts/import-windows-shots.sh <run id>`; `assets/screenshot-plaza-number-auction.png` from the sheet (960×640, 4 players, mid-reveal, sample data). `TEAM.md`: the M row lists five games; the new game in user words (§3's numbers, card faces with the dex-number Pokémon, ←→ to choose and ↑ to play or click twice, Space does nothing, Enter chats with bubbles, a timeout plays your smallest card and two make you away until an arrow, closing the plaza leaves and ranks you out, watchers see the cards left); what goes to teammates gains the auction state and the bid (game, round, card); the mixed-version line (v2.5.638 up to the last version without it see "앱을 업데이트하면 참가할 수 있어요"); both images. `python3 scripts/team_docs_check.py` passes.
- [ ] **Step 5: Run** the plaza filter. **Commit** `feat(team): add the number auction to the plaza minigames`. Open **PR D**; merge only after `build-test`, `windows` and the `windows-app` run are finished and green.

### Task 13: Release (patch)

Per `docs/reference/team-release.md` and `CLAUDE.md`'s release rules.

- [ ] **Step 1: Read every merged PR's checks** since the last `v*` tag (`gh pr checks <n> --repo likelion-campus/PokeTokenBar` for PRs A–D and any other): Mac `build-test`, `windows` and any `windows-app` finished green. Red anywhere: fix forward first; never release over red.
- [ ] **Step 2: Check nobody else is releasing:** the version in `scripts/build-app.sh` on `origin/main` is a published tag and no bump PR is open (`gh pr list --repo likelion-campus/PokeTokenBar --state open --search 'bump the team version'`).
- [ ] **Step 3: Bump:** the next patch after the latest tag (today v2.5.648 → 2.5.649); a PR `chore(release): bump the team version to <x.y.z>` changing only `scripts/build-app.sh` (as #420); merge; then `python3 scripts/team_release.py start --sha <main HEAD> --version <x.y.z>`.
- [ ] **Step 4: Notes** from `docs/reference/team-release-notes-template.md` (English): New — the number auction (PRs A–D, authors), both systems; Fixed/Other from every PR since the tag; Contributors verified from those PRs' authors and real co-authors (never copied). `python3 scripts/team_notes.py check <notes>` and `python3 scripts/team_docs_check.py` pass.
- [ ] **Step 5: Show the owner the version and a short notes summary once (Korean), then run** `./scripts/team-release.sh <notes>` in the background from a clean clone of `origin/main` in the scratchpad (not the main checkout). Read its log in chunks (no `pgrep` wait loops); act on exit codes as the doc says.
- [ ] **Step 6: After it:** read the smoke run; tell the owner what only people can check (§9): one game on a Mac and a Windows PC; whether 15 s and 2.5 s feel right and 2–4 minutes is bearable; whether six seats read well on a small window.
