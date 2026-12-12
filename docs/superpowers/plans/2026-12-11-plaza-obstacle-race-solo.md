# Obstacle Race, Part 1: the Course and the Solo Run — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Stages 1 and 2 of the spec (§8): random courses drawn with the plaza's own tiles, and a hidden solo run the owner plays on their Mac to judge speed and difficulty.

**Architecture:** The course, the moving hazards and the runner are pure value types driven by race milliseconds, with no drawing and no wall clock. `PlazaRaceScene` draws them on the same `PlazaStage` the plaza uses: it covers the plaza's tree with an opaque root, takes the stage's camera and delegate, and gives both back when it ends. Nothing is sent to teammates and nothing appears in the menu.

**Tech Stack:** Swift 6 (SwiftPM), XCTest; shared sources under `Sources/PokeTokenBar/Team` (Mac and Windows).

**Spec:** `docs/superpowers/specs/2026-12-11-plaza-obstacle-race-design.md` (Korean, approved 2026-12-11, binding).

**Not in this plan:** stages 3–5 (teammates, blocking, C/V/Space, boxes and items, rounds, menu, release). They get their own plan after the owner has run the course, because that run sets the numbers they depend on.

## Global Constraints

- Work in a worktree under `.worktrees/`, never the main checkout; never bare `git stash`. Every `gh` call passes `--repo likelion-campus/PokeTokenBar`.
- Commits and PR text in English, Conventional Commits, PR text per `.agents/skills/prepare-pr/SKILL.md`, with images for visible changes (renders labelled sample data; no Pokémon picture in the repository).
- Korean user-visible strings only in `Team/TeamLocalization.swift` (`TeamLocalizationTests`).
- Shared files import only `Foundation` and `Observation`, no body-level `#if os` (`SharedSourcesScanTests`). Mac-only tests are listed in `Tests/PokeTokenBarTests/mac-only.txt`. `@MainActor` tests are `async`. A test that builds `PlazaScene(` calls `pinPlazaClock(scene)`.
- No `default:` in a `switch` over tiles or floors (`PlazaPondSweepTests` class).
- Course generation uses integer arithmetic only (`PlazaSplitMix64`): the same seed must give the same course on both systems.
- The plaza itself must not change: every existing plaza test passes unedited.
- No new timer. The race draws from the stage's frames, which stop with the window; nothing remains after the race ends.
- No code-drawn pixel art: everything on the course is cut from `plaza-tiles.png` (spec §7) or existing plaza art.
- `race` is **not** added to `PlazaGameKind` in this plan: an app that knows the kind could join a finished game later (spec §8).
- One `swift build`/`swift test` at a time. Before a task is done: `swift test --filter "PlazaRace|PlazaScene|PlazaActor|PlazaWalker|SpriteKit|Mirror|Sweep|TeamLocalization|ScanTests|GuardTests|GateTests|TestIsolationTests|WindowsScanRootPathTests|UsageEnvironment|SharedSources"`.
- Windows compiles all shared files but has no local machine: a PR's `windows` run must be green.

## Review Focus

1. **The window is covered or minimised mid-run, then shown:** keys are released, the runner has not teleported, and hazards that passed while hidden do not all hit at once (Task 4).
2. **A key is released while stunned or sliding:** the runner does not walk off by itself afterwards (Task 4).
3. **The window is resized mid-run:** the same 18×11 tiles stay visible and the runner stays on its tile (Task 6).
4. **The shown Pokémon is an egg, or its picture has not arrived:** the run still starts and the picture appears when it comes (Task 6).
5. **The plaza window is closed mid-run and opened again:** the plaza is as it was, with keys, camera and HUD working (Task 6).

## File Structure

| File (under `Sources/PokeTokenBar/Team/Plaza/Race/` unless noted) | Holds |
|---|---|
| `PlazaRace.swift` | every number of the game, in one place |
| `PlazaRaceCourse.swift` | the course value and its generator |
| `PlazaRaceCheck.swift` | "can this course be finished" |
| `PlazaRaceArt.swift` | the ground picture and the cut-out pictures |
| `PlazaRaceHazards.swift` | where logs, balls and doors are at a moment, and what they hit |
| `PlazaRaceRunner.swift` | one runner: steps, swimming, sliding, being hit |
| `PlazaRaceStars.swift` | the three stars over a hit runner |
| `PlazaRaceScene.swift` | drawing, camera, keys, taking and returning the stage |
| `../PlazaActor.swift` (modify) | a picture fitted to a box; the swim ring optional |
| `../PlazaScene.swift` (modify) | `takeStage()` |
| `../PlazaWindowController.swift` (modify) | `startSoloRace`, `endSoloRace`, the render watchdog follows the race |
| `PokeTokenBarApp.swift`, `scripts/plaza-dev.sh` (modify) | `--race-solo`, `plaza-dev.sh race` |

Course coordinates are `TilePoint`s in the lane: `x` 0…13 left to right, `y` 0 at the **finish**, growing downwards to the start. Times are `Int` milliseconds from the moment the run starts.

PRs: **A** = the spec and this plan; **B** = Tasks 1–2; **C** = Tasks 3–6. Each leaves `main` releasable.

---

### Task 1: A course that can always be finished

**Files:**
- Create: `Race/PlazaRace.swift`, `Race/PlazaRaceCourse.swift`, `Race/PlazaRaceCheck.swift`
- Test: `Tests/PokeTokenBarTests/PlazaRaceCourseTests.swift`

**Interfaces:**
- Produces:

```swift
enum PlazaRace {
    static let columns = 14, finishRows = 8, startRows = 6, flagRows = 3, sectionRows = 13, waterRows = 11, sections = 5
    static let finishLine = 7                       // a runner on this row or above it has finished
    static let boxColumns = [1, 3, 5, 8, 10, 12]
    static let maxTries = 20                        // then the bare course
}

struct PlazaRaceCourse: Equatable, Sendable {
    enum Floor: CaseIterable, Sendable { case grass, dirt, stone, brick, ice, water }
    enum Obstacle: Sendable { case hedge, rock, log, cannon, pit, gate, bridge }
    struct Section: Equatable, Sendable { var floor: Floor; var obstacles: [Obstacle]; var rows: Range<Int> }
    struct Cannon: Equatable, Sendable { var tile: TilePoint; var direction: PlazaDirection; var phase: Int }  // ms, 0..<2000
    struct Gate: Equatable, Sendable { var row: Int; var phase: Int; var openings: [Set<Int>] }                // 8 entries, doors 0...2
    struct LogHill: Equatable, Sendable { var rows: Range<Int>; var phase: Int; var gaps: [Int] }              // 8 entries, each 0, 3, 6 or 9
    struct Bridge: Equatable, Sendable { var rows: Range<Int>; var wood: Int; var stone: Int }                 // stone covers stone..<stone + 3
    var sections: [Section]                          // top first
    var rows: Int
    var hedges, rocks, pits: Set<TilePoint>          // pits: every tile of every 2×2 pit
    var cannons: [Cannon]; var gates: [Gate]; var logHills: [LogHill]; var bridges: [Bridge]
    var flagBands: [Range<Int>]                      // one below each section, top first
    var boxRows: [Int]                               // the middle row of every band but the last
    var startRow: Int                                // the first row of the start zone
    static func make(seed: UInt64, round: Int) -> PlazaRaceCourse
    static func bare(floors: [Floor]) -> PlazaRaceCourse
    func floor(at p: TilePoint) -> Floor             // grass outside sections and on a water section's island
    func isDeck(_ p: TilePoint) -> Bool
    func isSoft(_ p: TilePoint) -> Bool              // a pit, or water with no deck: swum through
    func blocks(_ p: TilePoint) -> Bool              // off the lane, hedge, rock, cannon, a gate's wall; a door never
    static func doorColumns(_ door: Int) -> ClosedRange<Int>   // 1...3, 6...8, 10...12
    var isRunnable: Bool
}
```

- [ ] **Step 1: Write the failing tests**

```swift
final class PlazaRaceCourseTests: XCTestCase {
    private let seeds: [UInt64] = (0..<2000).map { UInt64($0) &* 0x9E37_79B9 }

    func testTheSameSeedAndRoundMakeTheSameCourse() {
        XCTAssertEqual(PlazaRaceCourse.make(seed: 7, round: 1), .make(seed: 7, round: 1))
        XCTAssertNotEqual(PlazaRaceCourse.make(seed: 7, round: 1), .make(seed: 7, round: 2))
        XCTAssertNotEqual(PlazaRaceCourse.make(seed: 7, round: 1), .make(seed: 8, round: 1))
    }

    func testFiveDifferentFloorsAndTheRightLength() {
        for s in seeds.prefix(300) {
            let c = PlazaRaceCourse.make(seed: s, round: 1)
            XCTAssertEqual(Set(c.sections.map(\.floor)).count, 5)
            XCTAssertEqual(c.rows, c.sections.contains { $0.floor == .water } ? 92 : 94)
            XCTAssertEqual(c.startRow, c.rows - 6)
            XCTAssertEqual(c.boxRows.count, 4)
        }
    }

    func testEveryFloorCarriesOnlyItsOwnObstacles() {
        let allowed: [PlazaRaceCourse.Floor: Set<PlazaRaceCourse.Obstacle>] = [
            .grass: [.hedge, .rock, .log, .gate, .cannon], .dirt: [.log, .rock, .pit, .cannon, .hedge],
            .stone: [.cannon, .pit, .log, .gate, .rock], .brick: [.pit, .cannon, .gate, .log], .ice: [.rock, .cannon], .water: [.bridge]]
        for s in seeds.prefix(300) {
            for x in PlazaRaceCourse.make(seed: s, round: 1).sections {
                XCTAssertTrue(Set(x.obstacles).isSubset(of: allowed[x.floor]!), "\(x)")
                XCTAssertEqual(x.obstacles.count, x.floor == .water ? 1 : 2)
            }
        }
    }

    func testEveryCourseCanBeFinishedAndItsBoxRowsAreClear() {
        for s in seeds {
            let c = PlazaRaceCourse.make(seed: s, round: 1)
            XCTAssertTrue(c.isRunnable, "seed \(s)")
            for y in c.boxRows { for x in 0..<14 { XCTAssertFalse(c.blocks(TilePoint(x: x, y: y)) || c.isSoft(TilePoint(x: x, y: y))) } }
        }
    }

    func testASealedRowCannotBeFinished() {
        var c = PlazaRaceCourse.make(seed: 1, round: 1)
        c.rocks.formUnion((0..<14).map { TilePoint(x: $0, y: c.startRow - 2) })
        XCTAssertFalse(c.isRunnable)
    }

    /// A pocket of ice a runner can slide into and never leave: reachable, but the finish is not reachable from it.
    func testAnIceTrapCannotBeFinished() {
        XCTAssertFalse(Self.iceTrap().isRunnable)
        XCTAssertTrue(Self.iceTrap(open: true).isRunnable)
    }

    func testWaterAndPitsAreSwumThroughAndDecksAreNot() {
        let c = seeds.lazy.map { PlazaRaceCourse.make(seed: $0, round: 1) }.first { !$0.bridges.isEmpty && !$0.pits.isEmpty }!
        let b = c.bridges[0], y = b.rows.lowerBound
        XCTAssertTrue(c.isDeck(TilePoint(x: b.wood, y: y))); XCTAssertFalse(c.isSoft(TilePoint(x: b.wood, y: y)))
        for x in b.stone..<b.stone + 3 { XCTAssertTrue(c.isDeck(TilePoint(x: x, y: y))) }
        XCTAssertTrue(c.isSoft(c.pits.first!)); XCTAssertFalse(c.blocks(c.pits.first!))
    }

    /// Pinned so the Mac and Windows make the same course. IF THIS FAILS, players on different versions would run different courses:
    /// once the game has shipped, a change here needs a new `PlazaGameKind` raw value (spec §10).
    func testPinnedCourses() { /* SHA-256 (PlazaParityGoldens.sha256Hex) of `Self.text(course)` for (seed, round) (1,1), (1,2), (0xDEAD_BEEF,3) */ }
}
```

`Self.text(_:)` (test helper) prints one character per tile per row, then every cannon, gate and log hill, so a failure can be read. `Self.iceTrap(open:)` builds a course by hand on an ice section; `open` removes the one rock that closes the pocket.

- [ ] **Step 2: Run them.** `swift test --filter PlazaRaceCourseTests` → FAIL, `PlazaRaceCourse` not found.

- [ ] **Step 3: Implement.** Generator state: `PlazaSplitMix64(seed: seed ^ (UInt64(round) &* 0x9E37_79B9_7F4A_7C15) ^ 0x5241_4345)`, drawn with `Int(next() % UInt64(n))`. Layout top to bottom: finish (8) → for each section: section rows, flag band (3) → start (6). A 13-row section has slots at rows +1, +4, +7, +10; each slot holds one of the section's two obstacles, both used at least once, at most one gate. A section with `log` gets one `LogHill` over all its rows and its slots hold only the other obstacle (two or three of the four). Per slot:
  - hedge: one row, holes `a, a+1` with `a` in 0…5 and `b, b+1` with `b` in 7…12
  - rock: 2–4 distinct columns, each on the slot's first or second row; on ice one extra slot at +12, first row only
  - pit: 2–4 of the seven two-column lanes, rows +0 and +1
  - cannon: column 0 firing right or 13 firing left, alternating within a section from a random side
  - gate: `row` = slot + 2; eight openings of one or two doors each
  - water: rows 0–3 water, 4–6 grass, 7–10 water; a `Bridge` per water, `wood` = p + 1 and `stone` = q for two distinct p, q of the columns {1, 5, 9}

  `isRunnable`: breadth-first from all 14 tiles of `startRow` over the tiles a runner can *stop* on (on ice a move goes on until the next tile is blocked or not ice, ending on that first non-ice tile); true when every reached tile above the finish line's reach can still reach `finishLine`. `make` retries with the same generator up to `maxTries`, then `bare`.

- [ ] **Step 4: Run them.** → PASS; write the three hashes into `testPinnedCourses`, run again → PASS. Inject: make `isRunnable` return `true` → the sealed-row and ice-trap tests FAIL; restore.

- [ ] **Step 5: Commit.** `feat(team): make the obstacle race's random courses`

---

### Task 2: The course drawn with the plaza's tiles

**Files:**
- Create: `Race/PlazaRaceArt.swift`
- Test: `Tests/PokeTokenBarTests/PlazaRaceArtTests.swift`, `Tests/PokeTokenBarTests/PlazaRaceRenderTests+Mac.swift` (add to `mac-only.txt`)

**Interfaces:**
- Consumes: `PlazaRaceCourse` (Task 1)
- Produces:

```swift
struct PlazaRaceArt {
    static let margin = 2, tile = 32                 // forest columns on each side; picture pixels per tile
    let log, ball, gateOpen, gateClosed, wall, crate: PlazaImage    // sheet pixels, doubled
    init?(sheet: PlazaImage, iceGloss: PlazaImage?)  // nil for a sheet too small to cut from (a test's synthetic sheet)
    /// Everything that never moves: terrain, forest, hedges, rocks, pits, bridges, cannons, flags, the finish. (14 + 2·margin) × rows tiles.
    func ground(_ course: PlazaRaceCourse) -> PlazaImage
}
```

- [ ] **Step 1: Write the failing tests** (bundled sheet through `PlatformPlaza.tileSheet()`, skipped when absent):
  - `testTheGroundIsOpaqueAndTheRightSize`: 18 × 32 wide, `rows` × 32 high, every alpha 255.
  - `testEachFloorIsItsOwnPicture`: the centre tile of a bare course's section differs between all six floors.
  - `testIceHasNoWaterBlue`: no pixel of an ice section equals the sheet's water colour at pixel (56, 120).
  - `testASheetTooSmallMakesNoArt`: `PlazaRaceArt(sheet: 16×16 image, iceGloss: nil)` is nil.

- [ ] **Step 2: Run** `swift test --filter PlazaRaceArtTests` → FAIL.

- [ ] **Step 3: Implement** with the sheet coordinates of spec §7. Grass, shore (`PlazaPond.shore`) and the staggered forest follow `PlazaTileArt`; dirt and stone are nine-slices; ice is water recoloured as `PlazaIceArt` does (`overlay(mapImage:pond:gloss:)` when its contract fits a 14-wide rectangle, otherwise the same three colours). Trim the empty border of every cut. The finish gate's and the flags' positions are those of `2026-12-11-plaza-obstacle-race-courses.png`.

- [ ] **Step 4: Run** → PASS.

- [ ] **Step 5: Render for the owner.** `PlazaRaceRenderTests+Mac` (skipped unless `PTB_RENDER_OUT` is set) writes one PNG of six courses side by side, with gates, a wave of logs and the crates drawn in place. Look at it beside the spec's picture: nothing cut off, no seam between floors, nothing hidden behind a gate. Show it with `open -g`.

- [ ] **Step 6: Commit and open PR B.** `feat(team): draw the obstacle race's course`. Image: the render, which holds no Pokémon.

---

### Task 3: Logs, balls and doors

**Files:**
- Create: `Race/PlazaRaceHazards.swift`
- Test: `Tests/PokeTokenBarTests/PlazaRaceHazardsTests.swift`

**Interfaces:**
- Consumes: `PlazaRaceCourse`
- Produces:

```swift
extension PlazaRace {
    static let logEvery = 3000, logSpeed = 3.5, logGap = 5          // ms, tiles a second, columns
    static let ballEvery = 2000, ballSpeed = 8.0
    static let doorEvery = 2500, doorWarning = 500
}
enum PlazaRaceHazards {
    struct LogRow: Equatable { var y: Double; var gap: Int }
    enum Hit: Equatable { case log, ball(PlazaDirection) }
    static func logs(_ hill: PlazaRaceCourse.LogHill, at ms: Int) -> [LogRow]
    static func ball(_ cannon: PlazaRaceCourse.Cannon, at ms: Int) -> Double?       // its column, nil between shots
    static func openDoors(_ gate: PlazaRaceCourse.Gate, at ms: Int) -> Set<Int>
    static func doorsAboutToChange(_ gate: PlazaRaceCourse.Gate, at ms: Int) -> Bool
    static func isClosedDoor(_ course: PlazaRaceCourse, _ p: TilePoint, at ms: Int) -> Bool
    /// What reached `tile` after `from` and up to `to`. Swept, so a slow frame lets nothing pass through a runner.
    static func hit(_ course: PlazaRaceCourse, tile: TilePoint, from: Int, to: Int) -> Hit?
}
```

- [ ] **Step 1: Write the failing tests**, each on a course built by hand:
  - `testAWaveRollsFromTheTopOfItsSectionToTheBottom`: hill rows 10..<23, phase 0: at 0 ms `y == 10`; at 2000 ms `y == 17`; one wave leaves as `y` passes 23; a new one enters at 3000.
  - `testTheHillIsAlreadyRollingAtTheStart`: at 0 ms with phase 1500, a wave that entered at −1500 is at 15.25.
  - `testALogHitsEveryColumnButTheGap`: gap 3: columns 3…7 are never hit, 0…2 and 8…13 are.
  - `testASlowFrameLetsNoLogThrough`: `hit(tile: (0, 14), from: 0, to: 2000) == .log`.
  - `testABallCrossesItsRowOnce`: a cannon at column 0 firing right, phase 0: at 1000 ms its column is 8.5; nil at 1900; `.ball(.right)` on its row, nil on the next.
  - `testDoorsFollowTheirCycleAndWarn`: `openDoors` changes exactly at multiples of 2500 (+ phase); the warning is on for the last 500 ms of each.
  - `testNothingMovesBeforeTheStart`: `hit(from: -1000, to: -1) == nil`.

- [ ] **Step 2: Run** → FAIL. **Step 3: Implement.** Everything is a function of `ms` alone; wave `w` (any integer) enters at `phase + 3000·w` with `gaps[w mod 8]`. **Step 4: Run** → PASS. Inject: judge only `to` instead of sweeping → `testASlowFrameLetsNoLogThrough` FAILS; restore.

- [ ] **Step 5: Commit.** `feat(team): move the obstacle race's logs, balls and doors`

---

### Task 4: The runner

**Files:**
- Create: `Race/PlazaRaceRunner.swift`
- Test: `Tests/PokeTokenBarTests/PlazaRaceRunnerTests.swift`

**Interfaces:**
- Consumes: `PlazaWalker` (unchanged), `PlazaRaceCourse`, `PlazaRaceHazards`
- Produces:

```swift
extension PlazaRace {
    static let step = 0.2, plungeStep = 0.36, swimStep = 0.33, iceStep = 0.12, knockStep = 0.07   // seconds a tile
    static let logKnock = 3, logStun = 800, ballKnock = 2, ballStun = 600, protection = 2000      // tiles, ms
    static let maxFrame = 50, longGap = 1000                                                       // ms
}
struct PlazaRaceRunner: Sendable {
    init(start: TilePoint)                           // faces up
    private(set) var finishedAt: Int?
    var tile: TilePoint { get }                      // where it stands, or is stepping to
    var bodyTile: TilePoint { get }                  // the tile most of it is on now: what hazards hit
    var foot: CGPoint { get }                        // in tiles: column + 0.5, row + 0.875, between two while stepping
    var facing: PlazaDirection { get }
    var isMoving: Bool { get }
    func isSwimming(_ course: PlazaRaceCourse) -> Bool
    func isStunned(at ms: Int) -> Bool
    func isProtected(at ms: Int) -> Bool
    mutating func press(_ d: PlazaDirection)
    mutating func release(_ d: PlazaDirection)
    mutating func releaseAll()
    /// `others`: tiles other runners stand on (empty in this plan). `speedUp`: 1 for the leader (always, in this plan).
    mutating func advance(from: Int, to: Int, course: PlazaRaceCourse, others: Set<TilePoint> = [], speedUp: Double = 1)
}
```

- [ ] **Step 1: Write the failing tests.** A helper runs the runner in 16 ms frames from `a` to `b` ms.
  - Moving: one tile up takes 200 ms; nothing moves before 0 ms, and a key held since before starts at 0; a hedge, a rock, the lane's edge and a closed door stop it and only turn it; `others` stop it the same way.
  - Soft ground: entering water takes 360 ms, a tile inside 330, stepping out 200; a deck is 200; a pit behaves as water.
  - Ice: pressing up slides to the tile before a rock, or to the first tile off the ice; pressing left mid-slide does nothing until it stops; one slid tile takes 120 ms; another runner on the ice stops it.
  - Hit: a log knocks it 3 tiles down and stuns it 800 ms; a ball 2 tiles its way and 600 ms; the knock stops before a rock and ends at the first soft tile; a second log within 2000 ms of the first does nothing, and one after does; being protected does not keep it out of water.
  - Doors: standing in a door that closes puts it one tile below, without a stun.
  - Finish: reaching row 7 sets `finishedAt` to that moment, once; keys do nothing after.
  - `testAKeyReleasedWhileStunnedDoesNotWalkAfterwards` and `testAKeyStillHeldWhenTheStunEndsWalksOn`.
  - `testAKeyReleasedWhileSlidingDoesNotWalkAfterwards`.
  - `testALongGapJudgesOnlyTheMomentItEnds`: `advance(from: 5000, to: 65_000)` moves at most one tile and reports no hit unless a hazard is on the tile at 65 000.

- [ ] **Step 2: Run** → FAIL. **Step 3: Implement** around a `PlazaWalker`: its step closure gives the durations above (divided by `speedUp`, the plunge excepted), `push` gives knocks and slides. The runner keeps its own list of held keys and presses them again when a stun ends. A slide is `push` along the step that entered the ice, for as many tiles as are free and icy, plus the first free tile beyond. **Step 4: Run** → PASS. Inject: forget to release the walker's keys on a stun → the first key test FAILS; restore.

- [ ] **Step 5: Commit.** `feat(team): run, swim, slide and get hit on the obstacle course`

---

### Task 5: A fitted picture and the stars

**Files:**
- Modify: `PlazaActor.swift` (`scaledSize`, `applyFrame`, `refreshShadow`, `place`)
- Create: `Race/PlazaRaceStars.swift`
- Test: `Tests/PokeTokenBarTests/PlazaRaceActorTests.swift`

**Interfaces:**
- Produces:

```swift
// PlazaActor
var fitted: CGSize?          // nil (the plaza): the fixed 1.5×. Set: the front's first frame is scaled to fit inside this box, the back by the same factor.
var showsSwimRing = true     // false: no ripple (a pit)

@MainActor final class PlazaRaceStars {
    let root: PlazaNode      // three sprites of PlazaEmoteArt.impactImage at half size; hidden until placed
    func place(head: CGPoint, width: CGFloat, z: CGFloat, clock: TimeInterval, spins: Bool)   // scene coordinates; 1.5 turns a second
    func hide()
}
```

- [ ] **Step 1: Write the failing tests** (`@MainActor`, `async`):
  - `testAnActorWithoutABoxIsDrawnAsBefore`: a 20×30 picture is 30×45.
  - `testAFittedActorFillsItsBox`: box 64×80: a 20×30 picture is 53.3×80, a 60×30 one 64×32; changing the box resizes it at once; the shadow follows.
  - `testAPitShowsNoRipple`: `showsSwimRing = false` with `swimSink > 0` keeps the ring hidden and still cuts the body.
  - `testThreeStarsCircleTheHead`: three visible sprites 120° apart; after 1/6 s each has moved a quarter turn; the one at the back has a lower z than `z`, the one in front a higher one; with `spins: false` two clocks give the same positions.

- [ ] **Step 2: Run** → FAIL. **Step 3: Implement.** **Step 4: Run** this suite and every `PlazaActor`, `PlazaScene` and `SpriteKit` test → PASS with no existing test edited.

- [ ] **Step 5: Commit.** `feat(team): fit a runner's picture to the course and circle stars over a hit one`

---

### Task 6: The solo run

**Files:**
- Create: `Race/PlazaRaceScene.swift`
- Modify: `PlazaScene.swift` (`takeStage()`), `PlazaWindowController.swift` (`checkRendering`, `setRendering`, the close path, the two new methods), `Team/TeamLocalization.swift`, `PokeTokenBarApp.swift` (after `--open-plaza`), `scripts/plaza-dev.sh`
- Test: `Tests/PokeTokenBarTests/PlazaRaceSceneTests.swift`, `Tests/PokeTokenBarTests/PlazaRaceControllerTests.swift`

**Interfaces:**
- Consumes: everything above
- Produces:

```swift
extension PlazaRace { static let viewColumns = 18, viewRows = 11, countdown = 3000 }

@MainActor final class PlazaRaceScene: PlazaStageDelegate {
    init(course: PlazaRaceCourse, art: PlazaRaceArt, stage: any PlazaStage, nickname: String, color: PlazaColor,
         uptime: @escaping () -> TimeInterval, reduceMotion: Bool)
    /// The largest side that shows 18 × 11 tiles in `viewport` with a whole number of device pixels per sheet pixel (16 to a tile), at least 1.
    static func tileSide(viewport: CGSize, backing: CGFloat) -> CGFloat
    func takeStage()             // an opaque cover over the plaza's tree, my camera, my delegate
    func leaveStage()            // my nodes are gone; the caller gives the stage back (`PlazaScene.takeStage`)
    func setCharacter(_ frames: PlazaCharacterFrames)
    func releaseAllKeys()
    var backingOverride: CGFloat?
    private(set) var updateCount: Int
    private(set) var runner: PlazaRaceRunner
    var raceMilliseconds: Int { get }          // negative during the countdown
    var onAgain: ((_ newCourse: Bool) -> Void)?
    var onExit: (() -> Void)?                  // Esc
    var onCloseRequest: (() -> Void)?          // Cmd+W
}
// PlazaScene
func takeStage()                               // delegate and camera are mine again, no key held
// PlazaWindowController
private(set) var raceScene: PlazaRaceScene?
func startSoloRace(seed: UInt64 = .random(in: .min ... .max))
func endSoloRace()
```

- [ ] **Step 1: Write the failing scene tests** (`PlazaHeadlessStage`):
  - `testTheTileSide`: 600×372 at 2× → 32; 960×640 at 2× → 48; 1280×800 at 1× → 64; 960×640 at 1.25× → 51.2.
  - `testItCoversThePlazaAndGivesTheStageBack`: with a `PlazaScene` on the same stage, `takeStage()` makes the race the delegate and its camera the stage's, under a root whose z is above every plaza node, with an opaque sprite as large as the viewport; after `leaveStage()` and the plaza's `takeStage()` the root's children, the camera and the delegate are what they were.
  - `testArrowsRunAfterTheCountdown`: up held from the start; 3.0 s later the runner leaves its tile.
  - `testAResizeKeepsTheSameTilesInView`: after changing `stage.size` the runner's tile is unchanged and 18 × 11 tiles still span the picture.
  - `testAHitRunnerShowsStarsUntilItCanRun`.
  - `testARunnerIsDrawnBehindAGateItHasPassed`: z by the foot's row, as in the plaza.
  - Keys: Esc calls `onExit`, R `onAgain(false)`, N `onAgain(true)`, Cmd+W `onCloseRequest`; Cmd with an arrow does not walk.

- [ ] **Step 2: Write the failing controller tests** (`PlazaHeadlessShell`, as `PlazaBerryControllerTests` builds a controller):
  - `testASoloRaceHidesTheHUDAndEscBringsThePlazaBack`.
  - `testTheRenderWatchdogFollowsTheRace`: frames reach the race, not the plaza; two `checkRendering()` calls do not toggle the render loop. Without frames they do.
  - `testClosingTheWindowEndsTheRace`: reopening shows the plaza with its own camera and keys.
  - `testHidingTheWindowReleasesTheRacesKeys`.
  - `testAnEggAndALateArrivingPictureStillRace`.
  - `testNothingIsSentToTeammates`: the session's presence is the same before, during and after.

- [ ] **Step 3: Run both** → FAIL. **Step 4: Implement.**
  - World units are points: one tile is `tileSide`, the camera's scale is 1, so `PlazaActor.place` gets `zoom: 1`. The ground sprite is the Task 2 picture stretched to `18 × rows` tiles; gates, logs, balls and crates are sprites. The runner's `fitted` box is 2 × 1.9 tiles. The camera keeps the runner's foot on the third row from the bottom and stops at both ends of the course. Outside 18 × 11 tiles the window is the forest's dark green.
  - Swimming passes `PlazaPond.swimSink`; `waterRect` only in water, and `showsSwimRing = false` in a pit.
  - Time is `uptime()`; the walker's frame is the stage's. Texts ("3", "2", "1", "출발!", the running time, "도착! 0:31.2", "R 다시 · N 새 코스 · Esc 나가기") are `PlazaNamePlate.image` sprites on the camera, rebuilt only when the text changes; their strings go in `TeamLocalization` as `plazaRace…`.
  - The controller hides the HUD with `hud.suppressed`, and ends the race before its `scene` goes away.
  - `--race-solo` after `--open-plaza` calls `startSoloRace()` once the window is open; `bash scripts/plaza-dev.sh race` passes both.

- [ ] **Step 5: Run both suites**, then the Global Constraints filter → PASS. Inject: leave `checkRendering` on the plaza's count → the watchdog test FAILS; restore.

- [ ] **Step 6: Look at it.** Render the scene offscreen with `SKRenderer` (Metal, no window) at 960×640 and 600×372: before the start, beside a gate, swimming, hit with stars, and finished.

- [ ] **Step 7: Commit and open PR C.** `feat(team): run the obstacle course alone (hidden)`. Image: the offscreen render with a placeholder character, labelled sample data.

- [ ] **Step 8: The owner's turn.** Ask them to run `! bash scripts/plaza-dev.sh race` in the worktree, and ask about speed, difficulty, length and the look. Numbers change in `PlazaRace` and in the spec. **Do not start part 2 before they answer.**
