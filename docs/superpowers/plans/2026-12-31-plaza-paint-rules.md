# Plaza Paint Game, Stage 2: Rules and Sync — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** "색칠 땅따먹기" (`PlazaGameKind.paint`) can be opened, joined, played and ended between apps of this version, with every PC converging on the dealer's map and showing the same result. It stays hidden: not in the M menu and not joinable without `--paint-unlock`, and nothing is drawn yet.

**Architecture:** Each player's PC reports the cells it stepped on in a dedicated message (`TeamMessage.paint`), numbered per sender. Every PC applies a seat's batches strictly in order and keeps later ones until the gap fills; the dealer is only the PC whose full map is broadcast every 2 s and with the end. A PC that gets a full map replaces its board with it and replays the batches the map does not include. The lobby's shared state (`PlazaGameState.paint`) is written once, with the end: per-seat counts and the seats that left. No clock of one PC is compared with another's.

**Tech Stack:** Swift 6 (SwiftPM), XCTest; shared sources under `Sources/PokeTokenBar/Team` (Mac and Windows).

**Spec:** `docs/superpowers/specs/2026-12-31-plaza-paint-design.md` (Korean, binding). §3 (rules), §4 (who decides what, with "구현 계획에서 정한 것"), §9, §10 and §12 are this plan's. §5 and §7 (what is drawn) are stage 3.

**Order:** Tasks 1–3 are pure values with no lobby edits. Task 4 adds the kind, hidden. Task 5 is the engine. Task 6 wires the plaza to it. Task 7 runs bots for the numbers the spec left unmeasured. Every commit passes filter F.

**Not in this plan:** stage 1 (the rendered candidate sheet of the paint look; the designer makes it, it is a throwaway harness and the owner picks from it); stage 3 (paint layer, minimap, score panel, result card, player marks, the "n명 · 팀전/개인전" line on the invitation); stage 4 (TEAM.md, captures, Windows selftest, the menu, the release). The PR for this stage is opened by the designer after the final review.

## Global Constraints

- Work only in `.worktrees/paint-game` (branch `feat/plaza-paint-rules`). Never edit the main checkout. Never use bare `git stash`. Every `gh` call passes `--repo likelion-campus/PokeTokenBar`.
- Commits are English Conventional Commits. Implementers sign `Co-Authored-By: Claude Sonnet 5.6 <noreply@anthropic.com>`.
- Shared sources under `Sources/PokeTokenBar/Team` import only `Foundation`/`Observation` (`SharedSourcesScanTests`). Hangul literals appear only in `Team/TeamLocalization.swift` (`TeamLocalizationTests`). New `@MainActor` test methods are `async`. No `default:` in a `switch` over `PlazaTile` or `PlazaGameKind` (`…SweepTests`): switches are exhaustive.
- A received value is treated as chosen by a modified app and is bounded on receipt (`docs/reference/defect-log.md`, "팀 네트워크 (피어 입력)"): every field of a note and of the payload has a bound, and a sender counts only if it is a player of the game who is in the plaza now.
- Integer arithmetic only in anything two PCs must agree on (sides, the result). No decision depends on `Set` or `Dictionary` iteration order: seats are array indices of `PlazaGameState.players`.
- Never take keyboard focus, launch the app or open windows in tests. Tests never read or write `~/Library/Preferences` or real user data.
- With no paint game held, the plaza does what it did: no new timer, no node, no walker bookkeeping.
- Numbers pinned by the spec: play 90 s; the dealer waits 2 s more; full map every 2 s; steps go out on the game tick (0.2 s); at most 64 cells per steps note; bucket 20 notes/s with a burst of 60 per link; resend at most 8 batches per full map, only batches first sent at least 1 s ago; a kept batch is dropped when two full maps in a row do not include it; leaving is final after `PlazaBomb.absenceGrace` (3 s).
- One `swift build`/`swift test` at a time. Filter **F** must pass before every commit:
  `swift test --filter 'PlazaPaint|PlazaGame|PlazaHUDMenus|PlazaWindow|PlazaScene|PlazaWalker|TeamWire|TeamSession|TeamRuntime|TeamHostilePeer|SpriteKit|Mirror|Sweep|TeamLocalization|ScanTests|GuardTests|GateTests|TestIsolationTests|SharedSources|UsageEnvironment|PopoverParity|ToolLaunchArgument|AppWiring'`
  New test classes are named `PlazaPaint…` so that F covers them. Task 6 also needs the whole `Plaza` filter and `scripts/plaza-render-cross.sh --check`; both take longer than a foreground command allows, so the implementer reports "ready for the long checks" and the designer runs them.
- Each new guard is checked once by injecting the defect it guards against (remove the guard, see the test fail, restore it), and the report says which test failed.

## Review Focus

1. **A batch dropped on the way** (the bucket dropping a note, a short hiccup). The seat's later batches wait, the sender resends, and after the next full map every board equals the dealer's; cells nobody retook are in the final counts. (Task 2: `testALaterBatchWaitsForTheGapAndThenApplies`; Task 5: `testOneDroppedBatchConvergesAndCounts`.) The limit: resends cover the sender's newest 64 batches (about 13 s), 8 per map. A link to the dealer that stalls longer without closing leaves that seat uncounted for the rest of the game, while every board and the result still agree (`testASeatTheDealerStoppedHearingStillEndsEqualEverywhere`; spec §12). A link that was gone for 3 s or more puts the seat in `left`, and a seat in `left` paints no more (spec §3.5; `testStepsFromASeatIMarkedLeftAreDropped`).
2. **The plaza closed and reopened during play.** I come back as a watcher: I paint nothing, I take the map from the dealer, and the cells I painted before still count for my side. (Task 5: `testAPlayerWhoReopensThePlazaWatchesAndKeepsItsCells`.)
3. **A note for a game I do not hold, or before the lock reached me.** It is dropped without touching anything, and the next full map brings me level. (Task 5: `testNotesForAGameIDoNotHoldAreDropped`, `testAMapHealsABoardThatMissedTheFirstSteps`.)
4. **The game goes away with no result** (abandoned, cut off for 10 s, a newer game's id). The board, my pending cells and my outbox go with it, and the scene stops recording my tiles. (Task 5: `testLosingTheGameClearsEverything`; Task 6: `testTheSceneStopsRecordingWhenTheGameIsGone`.)
5. **Tiles entered without my own key**: pushed several tiles, pulled, slid, or pushed while the scene is paused (the whole push happens in one call). Every tile crossed is painted, in order. (Task 6: `testAPushOfThreeTilesReportsEachTile`, `testAPushWhileTheSceneIsPausedPaintsEveryTileCrossed`.)

## File Structure

| File | Change |
|---|---|
| `Sources/PokeTokenBar/Team/Plaza/Paint/PlazaPaint.swift` (new, T1) | numbers, cells, which tiles take paint, sides, the result |
| `…/Paint/PlazaPaintBoard.swift` (new, T2) | the map one PC keeps: in-order batches, kept batches, full-map replace and replay, counts |
| `…/Paint/PlazaPaintNote.swift` (new, T3) | the wire note and its bounds |
| `…/Paint/PlazaPaintGame.swift` (new, T4; T5 adds `PlazaPaintLocal`) | `PlazaPaintState`, its bounds, merge keys, `ended`, `result(of:)` |
| `Sources/PokeTokenBar/Team/TeamWire.swift`, `TeamSession.swift` (T3) | `TeamMessage.paint`, `sendPaint`, `onPaint`, the bucket |
| `Sources/PokeTokenBar/Team/Plaza/PlazaGame.swift` (T4, T5) | the kind, the payload in `accepted`/`precedes`, the lock, `paintUnlocked`, the paint engine extension |
| `Sources/PokeTokenBar/Team/Plaza/PlazaGameView.swift`, `Team/TeamLocalization.swift` (T4) | the name, the three rule lines, a plain status while it runs |
| `Sources/PokeTokenBar/Team/Plaza/PlazaWalker.swift`, `PlazaScene.swift` (T6) | the tiles I entered, reported to the controller |
| `Sources/PokeTokenBar/Team/Plaza/PlazaWindowController.swift`, `Team/TeamRuntime.swift`, `PokeTokenBarApp.swift`, `Tests/PopoverParity/members.txt`, `scripts/plaza-dev.sh` (T6) | wiring, `--paint-unlock`, no campfire focus while I play |
| `Tests/PokeTokenBarTests/PlazaPaint…Tests.swift`, `PlazaPaintNet.swift` (test helper, T5) | one test file per source file; the fake network |

**Seats and cells.** A seat is an index into `PlazaGameState.players` (the host's seeded order; the paint game does not sort it). A cell is `y * 48 + x` on `PlazaMapData.map` (48 × 32, 1,536 cells). An owner byte is a seat, or 255 for an unpainted cell. Engine times are `Date`s on this PC's wall clock, as in the other games; a PC's **play clock** is `now − (its first sight of the lock + PlazaGame.countdownSeconds)`.

---

### Task 1: The rules as pure values

**Files:**
- Create: `Sources/PokeTokenBar/Team/Plaza/Paint/PlazaPaint.swift`
- Test: `Tests/PokeTokenBarTests/PlazaPaintRulesTests.swift`

**Interfaces:**
- Consumes: `PlazaMapData.map` (`width`, `height`, `tile(at:)`), `PlazaTile`, `TilePoint`, `PlazaGame.maxPlayers`.
- Produces:

```swift
enum PlazaPaint {
    static let maxPlayers = PlazaGame.maxPlayers
    static let playSeconds: TimeInterval = 90
    static let endWait: TimeInterval = 2
    static let mapEvery: TimeInterval = 2
    static let stepsEvery: TimeInterval = 0.2
    static let maxStepCells = 64
    static let maxSeq = 100_000
    static let columns: Int, rows: Int, cellCount: Int        // 48, 32, 1536, read from PlazaMapData.map
    static func cell(_ p: TilePoint) -> Int?                   // nil off the map
    static func tile(ofCell c: Int) -> TilePoint
    static func takesPaint(_ t: PlazaTile) -> Bool             // grass, flowers, tallGrass
    static let paintable: [Bool]                               // by cell
    static let paintableCount: Int
    static func isTeamGame(players: Int) -> Bool               // an even count
    static func side(seat: Int, players: Int) -> Int           // team game: 0 for the first half of the seats, 1 for the rest; solo: the seat
}

struct PlazaPaintResult: Equatable, Sendable {
    var scores: [Int]     // by side: two entries in a team game, one per seat in solo
    var winners: [Int]    // winning seats, ascending; empty for a draw or when nobody is left
    var isDraw: Bool      // a team game with equal scores and both teams still there
}

extension PlazaPaint {
    static func result(players: Int, counts: [Int], left: Set<Int>) -> PlazaPaintResult
}
```

- [ ] **Step 1: Write the failing tests** in `PlazaPaintRulesTests`:
  - `testTheMapIs48By32`: `columns == 48`, `rows == 32`, `cellCount == 1536`; `cell(TilePoint(x: 47, y: 31)) == 1535`; `cell(TilePoint(x: 48, y: 0)) == nil`; `cell(TilePoint(x: -1, y: 0)) == nil`; `tile(ofCell: 49) == TilePoint(x: 1, y: 1)`.
  - `testOnlyGrassFlowersAndTallGrassTakePaint`: loop over every `PlazaTile` named in an exhaustive list; true for `.grass`, `.flowers`, `.tallGrass`, false for `.shelter`, `.tree`, `.bush`, `.board`, `.campfire`, `.pond`, `.hotSpring`, `.bigTree`, `.stall`.
  - `testThePaintableCountIsTheMapsOwn`: `paintableCount == 939`, and it equals the number of cells of `PlazaMapData.map` whose tile takes paint, counted in the test.
  - `testEvenCountsAreTeamGames`: for 2...20, `isTeamGame` is true exactly for even counts; with 6 players seats 0, 1, 2 are side 0 and 3, 4, 5 side 1; with 5 players `side(seat: 3, players: 5) == 3`.
  - `testTheTeamWithMoreCellsWins`: 4 players, counts `[10, 5, 7, 7]`, nobody left → `scores == [15, 14]`, `winners == [0, 1]`, `isDraw == false`.
  - `testEqualTeamsDraw`: counts `[10, 4, 7, 7]` → `winners == []`, `isDraw == true`.
  - `testATeamThatAllLeftCannotWin`: 4 players, counts `[50, 50, 1, 0]`, left `[0, 1]` → `winners == [2, 3]`, `isDraw == false`. With left `[0]` only, the first team still wins with `[0, 1]`.
  - `testBothTeamsGoneHasNoWinner`: left `[0, 1, 2, 3]` → `winners == []`, `isDraw == false`.
  - `testSoloTopCountWinsAndTiesShare`: 3 players, counts `[4, 9, 9]` → `winners == [1, 2]`, `scores == [4, 9, 9]`.
  - `testASoloLeaverDoesNotRank`: counts `[20, 9, 3]`, left `[0]` → `winners == [1]`.
  - `testAGameEndsInsideTwoMinutesFiveSeconds` (spec §3.6): `PlazaGame.recruitSeconds + PlazaGame.countdownSeconds + playSeconds + endWait == 125`, and it is below `PlazaGame.maxLife`.
- [ ] **Step 2: Run** `swift test --filter PlazaPaintRulesTests`. Expected: build failure, `PlazaPaint` not found.
- [ ] **Step 3: Implement `PlazaPaint.swift`.** `takesPaint` is an exhaustive `switch` with no `default:`. A team's score is the sum over all its seats, leavers included; a team forfeits only when every one of its seats left.
- [ ] **Step 4: Run** the same filter. Expected: 11 tests pass.
- [ ] **Step 5: Commit** `feat(team): add the paint game's rules as pure values`.

---

### Task 2: The board every PC keeps

**Files:**
- Create: `Sources/PokeTokenBar/Team/Plaza/Paint/PlazaPaintBoard.swift`
- Test: `Tests/PokeTokenBarTests/PlazaPaintBoardTests.swift`

**Interfaces:**
- Consumes: Task 1 (`PlazaPaint.side`, `cellCount`, `paintable`).
- Produces:

```swift
struct PlazaPaintBatch: Equatable, Sendable {
    var seq: Int          // this seat's batch number, from 1
    var cells: [Int]      // in the order they were stepped on
    var again = false     // a resend: it fills empty cells only
}

struct PlazaPaintBoard: Equatable, Sendable {
    static let unpainted: UInt8 = 255
    static let keepLimit = 64                       // waiting batches kept per seat
    let players: Int
    private(set) var owners: [UInt8]                // cellCount entries
    private(set) var have: [Int]                    // by seat: the last batch applied in order; 0 at the start
    private(set) var mapSeq: Int                    // the last full map applied or sent; 0 at the start
    init(players: Int)
    /// One cell stepped on by `seat`, now. True when the owner changed.
    @discardableResult mutating func stamp(seat: Int, cell: Int, again: Bool = false) -> Bool
    /// A batch of `seat`. The next one in order (have + 1) is applied, with any kept ones that now follow it. A later one is kept. Anything else is dropped. True when owners changed.
    @discardableResult mutating func hear(seat: Int, _ batch: PlazaPaintBatch) -> Bool
    /// Records a batch of my own whose cells were already stamped one by one: `have[seat]` becomes its number and it is kept for replay.
    mutating func keepOwn(seat: Int, _ batch: PlazaPaintBatch)
    /// A full map: the owners are replaced, `have` becomes `included`, and the kept batches after it are replayed in order.
    mutating func apply(owners: [UInt8], included: [Int], seq: Int)
    /// The dealer numbers the map it is about to send, and forgets the kept batches that map includes (those at or below `have`).
    mutating func nextMapSeq() -> Int
    var counts: [Int]                               // cells by owner seat
}
```

**The stamp rule** (one place, used by all of the above): a cell that does not take paint is never changed. A cell owned by a seat of the same side as `seat` keeps its owner (in a team game a teammate's cell stays the teammate's; my own stays mine). An `again` stamp changes only an unpainted cell. Otherwise the owner becomes `seat`.

**Kept batches**: every batch heard with a number above the last full map's `included[seat]` stays kept, applied or not, at most `keepLimit` per seat. A batch in order is always applied; when the seat already keeps `keepLimit`, the oldest kept one is forgotten. A batch ahead of the gap is kept only up to `have[seat] + keepLimit`, and dropped beyond. `apply` drops those at or below `included`, drops any that two full maps in a row did not include, and replays the rest in order for as long as the numbers are contiguous from `included[seat] + 1`.

- [ ] **Step 1: Write the failing tests** in `PlazaPaintBoardTests` (cells below are paintable ones picked by a helper `paintableCells(_ n: Int) -> [Int]` that returns the first `n` true indices of `PlazaPaint.paintable`):
  - `testAStampTakesAnOpponentsCell`: 3 players (solo); seat 0 stamps `c`, seat 1 stamps `c` → owner 1; `counts == [0, 1, 0]`.
  - `testATeammatesCellKeepsItsOwner`: 4 players; seat 0 stamps `c`, seat 1 stamps `c` → owner still 0; seat 2 stamps it → owner 2.
  - `testACellThatTakesNoPaintIsNeverOwned`: stamping the first non-paintable cell returns false and leaves it `unpainted`.
  - `testAnAgainStampFillsOnlyEmptyCells`: seat 1 owns `a`; seat 0 stamps `a` and `b` with `again: true` → `a` stays 1, `b` becomes 0.
  - `testBatchesApplyInOrder`: `hear(seat: 0, seq 1)` applies, `have[0] == 1`; hearing seq 1 again changes nothing and returns false.
  - `testALaterBatchWaitsForTheGapAndThenApplies`: hear seq 2 (cell `b`) → `b` unpainted, `have[0] == 0`; hear seq 1 (cell `a`) → both painted, `have[0] == 2`.
  - `testAMapReplacesTheBoardAndReplaysWhatItLacks`: seat 0 heard seq 1 (`a`) and seq 2 (`b`); a map whose owners have only `a` (owner 0) and `c` (owner 1), `included == [1, 4]` → after `apply`, `a` is 0, `c` is 1, `b` is 0 again (replayed), `have == [2, 4]`, `mapSeq` is the map's.
  - `testAMapDropsWhatItAlreadyIncludes`: after a map with `included[0] == 2`, hearing seq 2 again returns false.
  - `testAKeptBatchGoesAfterTwoMapsWithoutIt`: seat 0 seq 1 kept and applied; two maps with `included[0] == 0` and empty owners → after the first, the cell is painted again by replay; after the second, it is unpainted and `have[0] == 0`.
  - `testTheKeepLimitHolds`: hearing seq 2...200 for one seat keeps 2...64; then seq 1 applies 1...64 and no more (`have[0] == 64`).
  - `testBatchesInOrderKeepApplyingPastTheLimit`: hearing seq 1...200 in order, one new cell each (wrap over the paintable cells) → `have[0] == 200` and the last batch's cell is seat 0's.
  - `testOwnBatchesReplayAfterAMap`: stamp `a`, `b` for seat 0, `keepOwn(seat: 0, seq 1 [a, b])`; a map with empty owners and `included == [0, 0, 0]` → `a` and `b` are seat 0's again.
  - `testAnyArrivalOrderEndsAtTheSameBoardAfterTheDealersMap`: a seeded loop (`PlazaSplitMix64`, 200 rounds): three seats' batches delivered to a "dealer" board in order and to a second board shuffled with some dropped; after applying the dealer's `owners`/`have` as a map, the second board's `owners` equal the dealer's.
- [ ] **Step 2: Run** `swift test --filter PlazaPaintBoardTests`. Expected: build failure.
- [ ] **Step 3: Implement `PlazaPaintBoard.swift`.**
- [ ] **Step 4: Run** the same filter. Expected: 13 tests pass.
- [ ] **Step 5: Commit** `feat(team): add the paint game's board with ordered batches and map replay`.

---

### Task 3: The note on the wire

**Files:**
- Create: `Sources/PokeTokenBar/Team/Plaza/Paint/PlazaPaintNote.swift`
- Modify: `Sources/PokeTokenBar/Team/TeamWire.swift` (`TeamMessage`, `knownKinds`, the lossy list in `decode`'s `catch`), `Sources/PokeTokenBar/Team/TeamSession.swift` (beside `drawPerSecond`/`raceSignalBurst`, the link's buckets, `sendDraw`/`sendRace`, the `.race` receive case)
- Test: `Tests/PokeTokenBarTests/PlazaPaintNoteTests.swift`, and additions to `TeamWireTests.swift`, `TeamSessionTests.swift`, `TeamHostilePeerTests.swift`

**Interfaces:**
- Consumes: Task 1.
- Produces:

```swift
struct PlazaPaintNote: Codable, Equatable, Sendable {
    enum Op: String, Codable, Sendable { case steps, map }
    var game: String        // PlazaGameState.id
    var op: Op
    var seq: Int            // steps: the sender's batch number. map: the map's number
    var cells: [Int]?       // steps
    var again: Bool?        // steps: true on a resend, left out otherwise
    var owners: String?     // map: base64 of cellCount owner bytes
    var included: [Int]?    // map: by seat, the last batch number the map includes
    var final: Bool?        // map: true on the one sent with the end, left out otherwise
    static func steps(game: String, _ batch: PlazaPaintBatch) -> PlazaPaintNote
    static func map(game: String, board: PlazaPaintBoard, seq: Int, final: Bool) -> PlazaPaintNote
    /// Bounds that need no game: nil drops the note.
    static func accepted(_ n: PlazaPaintNote) -> PlazaPaintNote?
    var batch: PlazaPaintBatch?                              // steps
    var ownerBytes: [UInt8]?                                 // map, decoded
}
// TeamMessage: case paint(PlazaPaintNote)
// TeamSession: nonisolated static let paintBurst = 60, paintPerSecond = 20
//              var onPaint: ((String, PlazaPaintNote) -> Void)?
//              func sendPaint(_ note: PlazaPaintNote)        // broadcast, like sendDraw
```

**`accepted`'s bounds:** `game` is not empty and at most `TeamWire.maxFieldBytes` bytes; `seq` is in `1...PlazaPaint.maxSeq`. Steps: 1...64 cells, each in `0..<cellCount` and paintable; `owners`, `included` and `final` are nil. Map: `owners` is exactly 2,048 characters and decodes to 1,536 bytes, each 255 or below 20, with a seat only on a paintable cell; `included` has 2...20 entries, each in `0...maxSeq`; `cells` and `again` are nil.

- [ ] **Step 1: Write the failing tests.**
  - `PlazaPaintNoteTests`: `testAStepsNoteRoundTrips` (encode with `TeamWire.encode(.paint(note))`, decode through `TeamWire.FrameDecoder`, equal); `testAMapNoteCarriesTheBoard` (`map(game:board:seq:final:)` then `ownerBytes == board.owners`, `included == board.have`); `testBoundsDropBadNotes`: one case per bound above, each `accepted == nil`: empty game, a 65-byte game, `seq` 0, `seq` 100_001, no cells, 65 cells, a cell 1536, a cell that takes no paint, steps with `owners`, a map with 2,047 characters, a map with a seat byte 20, a seat on a non-paintable cell, `included` with 1 entry, with 21, with a negative number, a map with `cells`.
  - `TeamWireTests`: extend the test that pins the message kinds with `"paint"`; `testAnOlderVersionSkipsAPaintNote` builds the frame by hand with the top-level key `"paint2"` and gets no message and no error; `testAPaintNoteWithAnUnknownOpIsSkipped` (op `"spray"` → no message, no throw).
  - `TeamSessionTests`: `testPaintNotesReachThePlazaCallback` (two sessions on `FakeTransportHub`, `sendPaint` → `onPaint` with the sender's member id); `testTheBucketPassesTwentySendersWorthOfOneLink` (one link, 92 s of simulated clock, 5 steps notes/s plus a burst of 8 resends every 2 s plus one map every 2 s: none dropped); `testAFloodOfPaintNotesIsCut` (200 notes at one instant → exactly 60 delivered).
  - `TeamHostilePeerTests`: `testAPaintNoteOutOfBoundsNeverReachesThePlaza` (a 65-cell steps note sent raw is not delivered to `onPaint`).
- [ ] **Step 2: Run** `swift test --filter 'PlazaPaintNote|TeamWire|TeamSession|TeamHostilePeer'`. Expected: build failure.
- [ ] **Step 3: Implement.** In `TeamWire.decode`'s `catch`, add `kind == "paint"` to the kinds that return nil. In `TeamSession`'s receive switch: take from the link's `paints` bucket, then `PlazaPaintNote.accepted`, then `onPaint?(memberID, accepted)`.
- [ ] **Step 4: Run** the same filter, then F. Expected: all pass.
- [ ] **Step 5: Commit** `feat(team): carry paint game notes between teammates`.

---

### Task 4: The kind and its shared state, hidden

**Files:**
- Create: `Sources/PokeTokenBar/Team/Plaza/Paint/PlazaPaintGame.swift`
- Modify: `Sources/PokeTokenBar/Team/Plaza/PlazaGame.swift`, `PlazaGameView.swift`, `Sources/PokeTokenBar/Team/TeamLocalization.swift`
- Test: `Tests/PokeTokenBarTests/PlazaPaintGameTests.swift`, additions to `PlazaGameTests.swift`, `PlazaHUDMenusTests.swift`, `TeamLocalizationTests.swift`

**Interfaces:**
- Consumes: Task 1.
- Produces:

```swift
/// Written once, by the dealer, with the end. Empty while it plays.
struct PlazaPaintState: Codable, Hashable, Sendable {
    var counts: [Int] = []    // by seat
    var left: [Int] = []      // seats that left, ascending
}
extension PlazaPaint {
    static func accepted(_ p: PlazaPaintState, players: Int) -> PlazaPaintState?
    static func keys(_ p: PlazaPaintState?) -> [Double]       // [-1] without a payload, else [Double(counts.count)]
    static func tie(_ p: PlazaPaintState?) -> String          // the payload's sorted-keys JSON, "" without
    static func ended(_ s: PlazaGameState, counts: [Int], left: Set<Int>, at t: Double) -> PlazaGameState
    static func result(of s: PlazaGameState) -> PlazaPaintResult?   // nil until the counts are in
}
// PlazaGameKind: case paint; static func offered(paintUnlocked: Bool) -> [PlazaGameKind]
// PlazaGameState: var paint: PlazaPaintState?
// PlazaGameEngine: var paintUnlocked = false
// L: var plazaPaintGameName: String; var plazaPaintPlaying: String
```

**Edits in `PlazaGame.swift`**, each beside the flag game's line of the same purpose:
1. `PlazaGameKind`: `case … flags, paint`; `maxPlayers` → `PlazaPaint.maxPlayers`; `offered(paintUnlocked:)` returns `allCases` without `.paint` unless unlocked.
2. `PlazaGameState`: `var paint: PlazaPaintState?`; `paint` in `CodingKeys`.
3. `accepted`: `s.paint == nil` joins the recruiting nil-check; a block like the flag game's: for kind `paint`, `PlazaPaint.accepted(p, players: s.players.count)` and `p.counts.isEmpty || s.endedAt != nil`; for any other kind `s.paint == nil`.
4. `precedes`: `PlazaPaint.keys` after the flag keys; `a.paint == b.paint` in the equal-payloads check; `PlazaPaint.tie` last.
5. Engine: `joinableKind` returns nil for `.paint` unless `paintUnlocked`. At the lock, `s.paint = PlazaPaintState()` for kind `paint`; the players stay in the seeded order (only the bomb and the quiz sort). `dropAbandoned`'s payload list gains `s.paint != nil`.

**`PlazaPaint.accepted`:** `players` in `2...maxPlayers`; `counts` empty or exactly `players` entries, each in `0...paintableCount`, summing to at most `paintableCount`; `left` strictly ascending seats below `players`, and empty when `counts` is empty.

**`ended`:** sets `endedAt`, the payload, and `winner`: the single winner's id in a solo game with exactly one winner, else nil.

**View and words:** `plazaGameName(.paint)` is "색칠 땅따먹기"; `plazaGameRules(.paint)` is the three lines of spec §3.7, verbatim. `PlazaGameView` for a locked paint game follows the flag game's branch: an empty view whose `status` is `l.plazaPaintPlaying` ("색칠 땅따먹기 진행 중") while it runs and nothing once it ended (stage 3 replaces this).

- [ ] **Step 1: Write the failing tests.**
  - `PlazaPaintGameTests`: `testBoundsOfThePayload` (accepted: empty; `[3, 4]` for 2 players; rejected: 3 counts for 2 players, a count of 940, counts summing to 940, `left == [1, 0]`, `left == [2]` for 2 players, `left == [0]` with empty counts); `testACopyWithoutThePayloadLoses` (`keys(nil) == [-1]`, `keys(PlazaPaintState()) == [0]`, with counts `[2.0]` for two players); `testTheEndNamesASoloWinnerOnly` (3 players `[4, 9, 2]` → `winner == players[1]`; `[9, 9, 2]` → nil; 4 players → nil even when a team wins); `testTheResultReadsTheLeaversFromThePayload`.
  - `PlazaGameTests`: `testAPaintGameIsLockedInTheSeededOrderWithItsPayload` (host opens `.paint` with `paintUnlocked`, three join, tick past recruiting → `state.paint == PlazaPaintState()`, `state.players == PlazaGame.drawn(joiners, seed:)`, not sorted when the draw is not); `testARunningPaintStateWithCountsIsRefused` (`accepted` nil when counts are set and `endedAt` is nil); `testAStrayPaintPayloadOnAnotherKindIsRefused`; `testPrecedesPrefersThePaintCopyWithCounts` both ways round; `testThePaintInvitationSaysToUpdateWhileLocked` (`joinableKind("paint") == nil`, and `answer(join: true)` leaves `joined` nil; with `paintUnlocked` it joins); `testTheMenuOffersPaintOnlyWhenUnlocked` (`offered(paintUnlocked: false)` has 7 kinds and no `.paint`; `true` has 8).
  - `PlazaHUDMenusTests`: the default menu still lists seven rows.
  - `TeamLocalizationTests`: the paint game's three rule lines equal spec §3.7's.
- [ ] **Step 2: Run** `swift test --filter 'PlazaPaintGame|PlazaGameTests|PlazaHUDMenus|TeamLocalization'`. Expected: build failure.
- [ ] **Step 3: Implement.** `PlazaGameMenu.kinds` defaults to `PlazaGameKind.offered(paintUnlocked: false)`. Fix every `switch` over `PlazaGameKind` the compiler now reports, with a real case and no `default:`.
- [ ] **Step 4: Run** the same filter, then F. Expected: all pass. Injection check: delete the `else { guard s.paint == nil … }` branch and see `testAStrayPaintPayloadOnAnotherKindIsRefused` fail; restore.
- [ ] **Step 5: Commit** `feat(team): add the hidden paint game kind and its shared state`.

---

### Task 5: The engine

**Files:**
- Modify: `Sources/PokeTokenBar/Team/Plaza/PlazaGame.swift` (a `// MARK: - 색칠 땅따먹기` extension after the flag game's; `paintLocal` beside `flagLocal`; `observePaint` wherever `observeFlags` is called; a `tickPaint` branch in `tick` after the flag branch), `…/Paint/PlazaPaintGame.swift` (`PlazaPaintLocal`)
- Create: `Tests/PokeTokenBarTests/PlazaPaintNet.swift` (test helper), `Tests/PokeTokenBarTests/PlazaPaintEngineTests.swift`

**Interfaces:**
- Consumes: Tasks 1–4; in `PlazaGame.swift` the file-scoped `Self.dealer(host:playing:hostAbsentSince:at:)`, `Self.reached(_:_:_:)`, `isolated(_:playing:connected:heard:at:)`, `recruitingSeen`.
- Produces (all on `PlazaGameEngine`):

```swift
var paintBoard: PlazaPaintBoard? { get }                 // of the paint game I hold with its payload, running or ended
var paintDealer: String? { get }                         // as this PC saw it at the last tick
var paintLeft: Set<String> { get }
/// My play clock's zero: my first sight of the lock + the countdown. nil unless I play, or this engine saw the game recruit.
func paintPlayStart(now: Date) -> Date?
/// 90 s minus my play clock, held to 0...90. nil when `paintPlayStart` is.
func paintTimeLeft(now: Date) -> TimeInterval?
/// I entered these tiles, in order. They count while I play and my play clock is in 0..<90 s.
mutating func paintStepped(_ tiles: [TilePoint], now: Date)
/// A note from a teammate. `sender` must be a player in `playing` (steps) or the dealer as I see it (map).
mutating func paintHeard(_ note: PlazaPaintNote, from sender: String, now: Date)
/// What I send now: my steps, my resends, and as the dealer the full map. The controller broadcasts each.
mutating func paintOutbox(now: Date) -> [PlazaPaintNote]
```

`PlazaPaintLocal` (never sent) holds: the game id; my first sight of the lock; whether this engine saw it recruit; the board; `playing`, `dealer`, `hostAbsentSince`, `absentSince`, `left` as the flag game keeps them; my cells not yet in a batch; my sent batches with the time each was first sent; when I last sent steps and a map; the resend watch; one held final map; whether I sent the final map.

**Rules of the engine** (each has a test below):
- **In play, for a receiver**: the game is locked, has its `paint` payload and is not ended. `PlazaGame.phase` is never asked: it compares my wall clock with the host's `startsAt`.
- **`observePaint`** creates `PlazaPaintLocal` (with an empty board of `players.count`) on the first sight of a locked paint game with its payload, and clears it when the state is not that game any more.
- **`tickPaint`** runs on every PC that holds the game: `playing = joins ∩ players`, plus me if I play; the dealer by `Self.dealer`; a seat absent from `playing` for `PlazaBomb.absenceGrace` is in `left` for good. A watcher stops there, and never calls `isolated` (it would clear a watcher's `joined` and set `lostConnection`). A player calls `isolated` as the other games do and, cut off, sees no dealer and writes nothing.
- **The dealer ends the game**, once: when its play clock reaches `playSeconds + endWait`; or at once when the seats not in `left` are one or fewer, or in a team game are all on one side. It writes `PlazaPaint.ended(s, counts: board.counts, left: seats of left, at: t)`.
- **`paintStepped`**: only while I play, in play, with my play clock in `0..<playSeconds`. Each tile that is a paintable cell is stamped on my board at once and queued.
- **`paintOutbox`**: (1) if cells are queued and `stepsEvery` passed since my last steps note (or 64 are queued), cut a batch of at most 64 with the next number, `keepOwn` it, and emit it; (2) emit the resends queued by the last map; (3) as the dealer in play, when `mapEvery` passed since my last map, emit a map with `board.nextMapSeq()`; (4) once, as the dealer when the state is ended, emit the map with `final: true`.
- **`paintHeard`, steps**: dropped unless the game id is the one I hold, it is in play, the sender is a player in `playing` and is not me. Then `board.hear(seat:batch)` with `again` from the note.
- **`paintHeard`, map**: dropped unless the game id is the one I hold, the sender is the dealer as I see it and is not me, `included.count == players`, every seat byte is below `players`, and (not final) the map is newer: its `seq` is above `board.mapSeq`, or it comes from another sender than my last map did. Applied with `board.apply`, after which my queued cells are stamped again. Then resends are queued: my batches numbered above `included[my seat]` that were first sent at least 1 s ago, lowest first, at most 8, as `again` copies; none once three maps in a row showed the same `included[my seat]` (until it moves).
- **A final map** is applied only when the state is ended and the map's cell counts by seat equal `state.paint.counts`; then nothing is replayed and the kept batches are cleared. Its sender only has to be a player of the game other than me, not the dealer as I see it: when two PCs each took themselves for the dealer and both ended, the merge keeps one end, and the PC whose end lost must take the other's map (the counts are the check). One that arrives before the end, or that disagrees with the ended state I hold, is held — one note per sending seat, a newer one from the same seat replaces it, and applying one final map does not drop the others — and every held note is judged again when the end arrives or the ended payload changes (so a PC that applied the losing end's map first still takes the winner's when the merge reaches it; `testAHeldFinalMapSurvivesAnotherSeatsFinalMap`). At most one note per player is kept, and all are dropped when the game is cleared. After the end, `paintLeft` is the ended payload's `left`, not the local view. (`testTwoDealersBothEndingKeepOneEnd` covers both merge outcomes: whichever end wins, both boards show the winning counts.) After the end, steps are ignored and nothing more is queued.

**The test network** (`PlazaPaintNet.swift`): `@MainActor final class PlazaPaintNet` with `nodes: [Node]` (an engine, `inPlaza`, a `joined` flag as the plaza would publish it), a simulated wall clock, and `step(seconds:)` that, every 0.2 s of simulated time, for each node in the plaza: learns every other node's state, ticks with the right `present`/`joins`/`heard`, takes `paintOutbox`, and delivers each note to every other node in the plaza through `paintHeard` after that link's delay. Per link: `delay: TimeInterval`, `drop: (PlazaPaintNote) -> Bool`. Helpers: `start(players: Int)` (the first node hosts, all join, runs to the lock), `walk(_ node: Int, _ tiles: [TilePoint])`.

- [ ] **Step 1: Write `PlazaPaintNet.swift` and the failing tests** in `PlazaPaintEngineTests` (`@MainActor`, every method `async`):
  - `testMyStepsPaintMyBoardAtOnceAndReachTheOthers`: 3 nodes; node 1 walks three paintable tiles after the countdown; its board shows them at once; after 0.4 s every board does.
  - `testStepsBeforeTheCountdownEndsAndAfterNinetySecondsDoNotCount`.
  - `testAWatcherSeesTheBoardAndPaintsNothing`: a fourth node in the plaza that declined: its `paintBoard` follows; `paintStepped` on it changes nothing; its `paintOutbox` is always empty.
  - `testAWatcherWhoOpenedThePlazaLateHasNoClock`: a node that joins the plaza 20 s in: `paintTimeLeft == nil`, and within 2.2 s its board equals the dealer's.
  - `testNotesForAGameIDoNotHoldAreDropped`: steps and a map with another game id leave the board equal.
  - `testAMapHealsABoardThatMissedTheFirstSteps`: node 2's incoming link drops every steps note for 3 s; after the next map its board equals the dealer's.
  - `testOneDroppedBatchConvergesAndCounts`: the dealer's link from node 1 drops node 1's batch 2 only; after 5 s every board equals the dealer's, the dealer's `have` for that seat is node 1's last number, and every cell node 1 stepped on that nobody else touched is node 1's.
  - `testAResendFillsOnlyEmptyCells`: node 1's batch 2 holds cell `c` and is dropped at the dealer; node 2 then paints `c`; after the resend `c` is node 2's on every board.
  - `testResendsStopWhenTheDealerNeverTakesThem`: every note from node 1 to the dealer is dropped; node 1 emits `again` notes after at most three maps and then none.
  - `testAMapFromSomeoneWhoIsNotTheDealerIsDropped`.
  - `testAnOlderOrRepeatedMapFromTheSameDealerIsDropped`: node 2 applied the dealer's map numbered 2; delivering map 1 again, and then map 2 a second time, leaves its board, `have` and kept batches as they were (a batch it holds that neither map included still applies when the gap fills). `PlazaPaintBoard.apply` itself does not order maps; this gate is the only one.
  - `testAMapFromANewDealerIsAppliedWhateverItsNumber`: the dealer leaves after its map numbered 5; the next dealer's first map carries a lower number and node 2 applies it.
  - `testAStepsNoteFromAPlayerWhoLeftThePlazaIsDropped`.
  - `testTheDealerEndsAtNinetyTwoSecondsWithItsCounts`: `endedAt` set between 92 s and 92.4 s on the dealer's clock; `state.paint.counts == dealer board counts`; every node's board equals the dealer's after the final map; `PlazaPaint.result(of:)` is the same on every node.
  - `testAFinalMapBeforeTheEndIsHeldAndThenApplied`: deliver the final map to node 2 before the ended state; its board is unchanged until it learns the end, then equals the map.
  - `testAFinalMapThatDisagreesWithTheCountsIsRefused`.
  - `testTheHostLeavingHandsTheDealOver`: the host closes its plaza at 30 s; after `absenceGrace` the smallest id deals; maps keep coming with rising numbers; the game ends once, at the new dealer's 92 s, and the host's cells are still in the counts.
  - `testATeamGameEndsAtOnceWhenOneTeamIsGone`: 4 nodes; both seats of one side close the plaza; within `absenceGrace + 0.4` s the game is ended and `result.winners` are the other side's seats, whatever the counts.
  - `testASoloGameEndsWhenOneIsLeft`, and the leaver is not in `winners`.
  - `testAPlayerWhoReopensThePlazaWatchesAndKeepsItsCells`: node 1 closes at 20 s (`leave`), reopens at 30 s (`returned`): it is in `left`, `paintStepped` does nothing, its board follows the dealer's again, and its earlier cells count for its side at the end.
  - `testACutOffPlayerWritesNothing`: a node with `connected: false` for 12 s writes no end and no map, and is out of the game.
  - `testLosingTheGameClearsEverything`: after the state goes nil (abandoned), `paintBoard == nil`, `paintOutbox` is empty and `paintStepped` does nothing; the same when a newer game of another kind replaces it.
  - `testTwoDealersBothEndingKeepOneEnd`: two nodes each write an end with different counts; after they learn each other's state both hold the same one, and each board's counts equal that state's counts once the final maps crossed.
- [ ] **Step 2: Run** `swift test --filter PlazaPaintEngineTests`. Expected: build failure.
- [ ] **Step 3: Implement** `PlazaPaintLocal` and the engine extension.
- [ ] **Step 4: Run** the same filter, then F. Expected: all pass. Injection checks, one at a time, each restored: (a) accept a map from any player → `testAMapFromSomeoneWhoIsNotTheDealerIsDropped` fails; (b) apply a batch whatever its number → `testOneDroppedBatchConvergesAndCounts` or `testAResendFillsOnlyEmptyCells` fails; (c) call `isolated` for watchers → `testAWatcherSeesTheBoardAndPaintsNothing` fails or the watcher's `joined`/`lostConnection` changes (assert both in that test).
- [ ] **Step 5: Commit** `feat(team): run the paint game: steps, the dealer's map and the end`.

---

### Task 6: The plaza reports my steps and carries the notes

**Files:**
- Modify: `Sources/PokeTokenBar/Team/Plaza/PlazaWalker.swift` (`advance`'s three `tile = target` sites), `PlazaScene.swift` (after each `walker.advance`: near lines 2003, 2026 and 2200), `PlazaWindowController.swift` (`stepGame`, `openGameMenu`, `startFocus`, a `// MARK: - 색칠 땅따먹기` section), `Sources/PokeTokenBar/Team/TeamRuntime.swift` (beside `session.onRace`), `Sources/PokeTokenBar/PokeTokenBarApp.swift` (beside `--flags-solo`), `Tests/PopoverParity/members.txt`, `scripts/plaza-dev.sh` (`ARGS`)
- Test: `Tests/PokeTokenBarTests/PlazaPaintWalkerTests.swift`, `PlazaPaintSceneHooksTests.swift`, `PlazaPaintTeamControllerTests.swift`

**Interfaces:**
- Consumes: Task 5's engine API; `TeamSession.sendPaint`/`onPaint` (Task 3).
- Produces:

```swift
// PlazaWalker
var tracksEntered = false                       // off: nothing is recorded
mutating func takeEntered() -> [TilePoint]      // the tiles entered since the last call, in order; empties the list
// PlazaScene
var onEnteredTiles: (([TilePoint]) -> Void)?    // set: the walker records, and every advance reports what it entered
// PlazaWindowController
var paintUnlocked = false                       // didSet: game.paintUnlocked = paintUnlocked
var isPaintPlaying: Bool { get }                // I am a player of a locked, unended paint game
func showPaint(from sender: String, _ note: PlazaPaintNote)
var paintBoardForTesting: PlazaPaintBoard? { get }
```

**Wiring:**
- `PlazaWalker.advance` appends the new tile at each of its three `tile = target` assignments (plunge, push, own step) when `tracksEntered`.
- `PlazaScene`: `onEnteredTiles`'s `didSet` sets `walker.tracksEntered` and empties the list; after each of the three `walker.advance` calls, a non-empty `walker.takeEntered()` is handed to the closure.
- `PlazaWindowController.stepGame`, after `game.tick`: `syncPaint(now:)`. It sets `scene.onEnteredTiles` (to a closure that calls `game.paintStepped(tiles, now: clock())`) exactly while `isPaintPlaying`, and clears it otherwise; the first time my play clock is at or past 0 in a game, it reports the tile I stand on once; then it sends every note of `game.paintOutbox(now:)` with `session?.sendPaint`.
- `showPaint`: `guard scene != nil`, then `game.paintHeard(note, from: sender, now: clock())`. No `stepGame` per note; the 0.2 s loop sends what it queued. There is no `isPlayer` guard: watchers take notes too.
- `TeamRuntime`: `session.onPaint = { [weak self] id, n in self?.plaza?.showPaint(from: id, n) }`.
- `startFocus` gains `!isPaintPlaying` beside `!isFlagSeated` (spec §3.3: campfire focus would move me to the seat).
- `openGameMenu` sets `menu.kinds = PlazaGameKind.offered(paintUnlocked: paintUnlocked)`. `PokeTokenBarApp`: `plaza.paintUnlocked = CommandLine.arguments.contains("--paint-unlock")`. `members.txt`: `PlazaWindowController.paintUnlocked | A7 | n/a: a hidden dev launch argument (--paint-unlock) of the Mac app; the Windows app has no such argument`. `plaza-dev.sh`: `ARGS=(--open-plaza --paint-unlock)` and one header line saying the dev app offers the hidden paint game.

- [ ] **Step 1: Write the failing tests.**
  - `PlazaPaintWalkerTests`: `testNothingIsRecordedUnlessAsked` (walk 5 tiles with `tracksEntered` false → `takeEntered()` is empty); `testOwnStepsAreRecordedInOrder`; `testAPushOfThreeTilesReportsEachTile` (`push(.right, tiles: 3)`, one `advance(by: 2, …)` → three tiles in order); `testAPlungeIsRecorded`; `testTakingEmptiesTheList`.
  - `PlazaPaintSceneHooksTests` (`@MainActor`, `async`, the scene's clock fixed as the other scene tests do): `testTheSceneReportsWhatIEntered` (hold right for 0.5 s of frames → the closure got the tiles the walker crossed, no duplicates); `testAPushWhileTheSceneIsPausedPaintsEveryTileCrossed` (`isPaused = true`, `pushMe(.right, tiles: 2)` → the closure got both tiles); `testTheSceneStopsRecordingWhenTheGameIsGone` (set the closure nil → `walker.tracksEntered == false` and later steps record nothing).
  - `PlazaPaintTeamControllerTests` (the world of `PlazaFlagTeamControllerTests`: my plaza is a real controller, teammates are bare sessions each driving its own engine): `testMyStepsGoOutAsNotes` (I am a player; I walk; a teammate's `onPaint` got a steps note with my cells); `testATeammatesStepsPaintMyBoard`; `testATeammatesPositionAlonePaintsNothing` (spec §2, §9: a teammate's presence moves across five tiles and no note arrives → my board has none of them); `testTheTileIStandOnIsPaintedWhenPlayBegins`; `testAWatchersPlazaFollowsTheDealersMap` (I declined; the host's map note arrives; `paintBoardForTesting` equals it); `testCampfireFocusIsRefusedWhileIPlay` (`startFocus(minutes: 25)` leaves `isFocusing` false; after the end it works); `testDivingStaysRefusedWhileIPlay`; `testTheMenuHasNoPaintRowUnlessUnlocked`; `testNothingIsRecordedWithoutAPaintGame` (a bomb game running: `scene.onEnteredTiles == nil`).
- [ ] **Step 2: Run** `swift test --filter 'PlazaPaintWalker|PlazaPaintSceneHooks|PlazaPaintTeamController'`. Expected: build failure.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** the same filter, then F. Expected: all pass. Injection check: report entered tiles only after the first of the three `advance` call sites → `testAPushWhileTheSceneIsPausedPaintsEveryTileCrossed` fails; restore.
- [ ] **Step 5: Report "ready for the long checks".** The designer runs the whole `Plaza` filter and `scripts/plaza-render-cross.sh --check`; both must pass with no reference regenerated (nothing drawn changed).
- [ ] **Step 6: Commit** `feat(team): wire the plaza to the paint game behind --paint-unlock`.

---

### Task 7: Bots on the real map: is 90 s right, and how much is sent

**Files:**
- Create: `Tests/PokeTokenBarTests/PlazaPaintBotRunTests.swift`

**Interfaces:**
- Consumes: `PlazaPaintNet` (Task 5), `PlazaMapData.map`, `PlazaSplitMix64`, `PlazaWalker.runStepDuration`.
- Produces: a report for the designer (spec §3.4 and §4 "크기" say these numbers are unmeasured).

A bot stands on a seeded paintable tile and, every `runStepDuration` (0.075 s) of simulated time, steps to a walkable neighbour: the one nearest to the closest cell that is not its side's (breadth-first over walkable tiles, ties by the seeded generator). Bots do not block each other. The run is a whole game on `PlazaPaintNet` with every link's delay 0.05 s.

- [ ] **Step 1: Write the tests.**
  - `testEveryBoardEndsEqualForEveryPlayerCount`: for 2, 3, 4, 6, 10 and 20 players, seed 1: after the end and the final map every node's board equals the dealer's, `counts` sum to the painted cells, and no link's notes in any one second exceed `TeamSession.paintPerSecond`.
  - `testTheReport` (skips unless `PTB_PAINT_REPORT` names a file; the path is the only thing read from the environment, through the same helper the other env-gated plaza tests use): for the same player counts and seeds 1...5, writes one line per run: players, share of paintable cells painted at 30, 60 and 90 s, cells that changed side at least once, the winning margin, steps notes per second per link (mean and max), bytes per second received by one PC (mean and max, measured with `TeamWire.encode`).
- [ ] **Step 2: Run** `swift test --filter PlazaPaintBotRunTests`, then with `PTB_PAINT_REPORT` set to a file in the scratch directory the designer names. Expected: the first passes; the second writes 30 lines.
- [ ] **Step 3: Run F. Commit** `test(team): run paint games with bots on the real map`. Hand the report file's path and its 30 lines to the designer; change no game number.

---

## After the tasks (the designer)

- Final whole-branch review, then the long checks again on the final commit.
- Put the report's numbers in spec §3.4 and §4 "크기" in place of "재지 않았다", and tell the owner what 90 s looks like for 2 and for 20 players before stage 3.
- PR: `feat(team): add the paint game's rules and sync, hidden`. Nothing visible changes without `--paint-unlock`, so the PR needs no UI image; the body says so.
