# Plaza Obstacle Race — Ice Maze Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The ice section becomes a sliding maze: about 20 rocks, so a runner has to zig-zag several slides to get out. No ice tile is a trap.

**Architecture:** A new `PlazaRaceIceMaze` builds an ice section's rocks from the course's random generator. It blocks the current shortest way out until the way takes 5 to 7 slides, then adds decoy rocks up to 20. A small section-local solver judges each try. Separately, `isRunnable` starts requiring that every open ice tile can reach the finish, because a knock, a rival or a swap can put a runner on a tile it could never walk to.

**Tech Stack:** Swift 6, SwiftPM, XCTest. Shared code in `Sources/PokeTokenBar/Team` (Foundation only; Mac and Windows build it).

**Spec:** `docs/superpowers/specs/2026-12-11-plaza-obstacle-race-design.md` (§3.4 course, the check). The owner asked for this change on 2026-12-14: "얼음맵을 조금 적극적으로 활용 … 여러번 왔다갔다해야 빠져나갈 수 있는 구조", then "너무 어려우면 안될거같은데, 밸런스 적당히". The rendered try-out picked the easy level: shortest way 5 slides, never more than 7, and no forced trip back down.

## Global Constraints

- Integer arithmetic only, from the course's own `PlazaSplitMix64` (`Self.draw(n, &g)`), so the Mac and Windows make the same course. **Never let a decision depend on `Set` or `Dictionary` iteration order.** Swift seeds hashing per process, so a choice taken from set order makes the pinned hashes flaky and the two platforms disagree. Keep rocks in a `[Bool]` grid or a row-major sorted array while building; write `rocks` (a `Set`) only at the end.
- Numbers (verbatim): `fewestSlides = 5`, `mostSlides = 7`, `fewestRocks = 20`, `mostRocks = 34`, `budget = 200` iterations per section.
- A slide counts as one move, and the step from the band below onto the ice counts as the first. Slide rule (same as `PlazaRaceCheck.moveTable().stop`): the first step must be open. Then the runner goes on while the tile it is on is ice and the next tile is open, and ends on the first non-ice tile.
- An ice section keeps its cannons exactly as the slot draw places them today, and its obstacles stay `[.rock, .cannon]`. No rock goes on a cannon's row inside the section. A ball crosses its row, and today no ball ever crosses a rock.
- The course pins (`testPinnedCourses`) change in this plan. That is allowed only because the race has not shipped (spec §10). Update the three hashes from the Mac run; Windows CI (`windows.yml`) proves the two platforms match.
- Plaza filter F before every commit:
  `swift test --filter 'PlazaRace|PlazaGame|PlazaAuction|PlazaChip|PlazaBerry|PlazaDraw|PlazaSnowball|PlazaPullUnder|PlazaDrag|PlazaTackle|PlazaHUDMenus|PlazaWindow|PlazaScene|TeamWire|TeamSession|TeamHostile|TeamRuntime|TeamTransport|SpriteKit|Mirror|Sweep|TeamLocalization|ScanTests|GuardTests|GateTests|TestIsolationTests|WindowsScanRootPathTests|UsageEnvironment|SharedSources|PopoverParity|ToolLaunchArgument|AppWiring'`
- Commit messages in English, ending with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

1. **Platform drift.** A choice taken from `Set` order, or any floating point in the generator, makes Mac and Windows build different ice. The pinned hashes must be stable across two runs (`swift test --filter testPinnedCourses` twice).
2. **A hidden trap.** An ice tile no voluntary move reaches, but a knock mid-slide does (cannon ball, tackle, rolled log, a rival stopping the slide, a swap). Task 1 pins this with a fixture.
3. **Too hard.** A section whose shortest way is over 7 slides, or one that forces a trip back down. The 2,000-seed test checks 5…7 with its own solver, not the production one.
4. **Slow course making.** Every PC makes the course at round start, and the 2,000-seed tests make 2,000 of them. Report `PlazaRaceCourseTests` time before and after. It is about 25 s in debug today; keep it under 45 s.
5. **Rocks over the ball's path or the boxes.** No rock may land on a cannon row. Box rows are flag bands, not ice: `testEveryCourseCanBeFinishedAndItsBoxRowsAreClear` keeps holding.

---

### Task 1: No ice tile may trap a runner

**Files:**
- Modify: `Sources/PokeTokenBar/Team/Plaza/Race/PlazaRaceCheck.swift` (`isRunnable`; `moveTable` may also return its `ice` array)
- Modify: `Tests/PokeTokenBarTests/PlazaRaceTestSupport.swift` (new fixture)
- Modify: `Tests/PokeTokenBarTests/PlazaRaceCourseTests.swift`
- Modify: `docs/reference/defect-log.md` (one entry)
- Modify: `docs/superpowers/specs/2026-12-11-plaza-obstacle-race-design.md` (the check paragraph in §3.4)

**Interfaces:**
- Produces: `isRunnable` is also false when an open ice tile below the finish line cannot reach the finish line. Task 2's generator relies on the course check agreeing with its own rule.
- Produces: `PlazaRaceTestCourses.iceHiddenPocket() -> PlazaRaceCourse`.

- [ ] **Step 1: The fixture.** `iceHiddenPocket()` is `iceTrap()` plus a rock at `(5, y - 1)`, where `y = iceTrapRow`. The pocket `(0, y)`, `(5, y)`, `(9, y)` can then no longer be entered from above (column 5 stops at `y - 2`) or from below (`(5, y + 1)` is a rock). No voluntary move from the start reaches it. A ball, a tackle or a rival that stops a slide on row `y` still can. Say so in its doc comment.

- [ ] **Step 2: Write the failing test.**

```swift
/// Knocks, rivals and swaps can leave a runner on any ice tile, not only the ones it can walk to.
func testAnIcePocketNoWalkReachesStillFailsTheCheck() {
    let c = PlazaRaceTestCourses.iceHiddenPocket(), y = PlazaRaceTestCourses.iceTrapRow(c)
    XCTAssertFalse(c.finishable().contains(TilePoint(x: 0, y: y)))
    XCTAssertFalse(c.isRunnable)
}
```

- [ ] **Step 3: Run it.** Run `swift test --filter testAnIcePocketNoWalkReachesStillFailsTheCheck`. Expected: FAIL. `isRunnable` is true today, because only tiles reachable from the start are checked.

- [ ] **Step 4: Implement.** In `isRunnable`, after the forward search passes, also return false when any tile below `PlazaRace.finishLine` is ice, not blocked and not `good`. Reuse `canFinish`'s `good`; do not run a second search.

- [ ] **Step 5: Run filter F.** Expected: all pass, except `testPinnedCourses` if a pinned seed had such a pocket. In that case update only the hash that moved and say which one in the report. `testAnIceTrapCannotBeFinished`, `testBareCoursesAreRunnable` and the 2,000-seed test must still pass.

- [ ] **Step 6: Inject the defect once.** Comment out the new check, see the Step 2 test fail, then restore it. Say so in the report.

- [ ] **Step 7: Spec and defect log.**
  - In the spec's check paragraph (§3.4, "만든 코스는 **갈 수 있는지 검사한다.**"), add one sentence: "얼음 위에서는 걸어서 닿지 않는 칸도 모두 결승선까지 갈 수 있어야 한다(밀려나기, 다른 사람에게 막히기, 자리 바꾸기로 어느 칸에든 설 수 있다)."
  - Add a defect-log entry, class "a reachability check that models only voluntary moves". Root cause: the check walked from the start; knocks, rival blocks and swaps place runners elsewhere. Why the tests missed it: the trap fixture was reachable from the start. Sweep: `finishable()` is the only other user, and it already reads `good` for every tile. Regression test: the Step 2 test.

- [ ] **Step 8: Commit.**

```bash
git add Sources/PokeTokenBar/Team/Plaza/Race/PlazaRaceCheck.swift Tests/PokeTokenBarTests/PlazaRaceTestSupport.swift Tests/PokeTokenBarTests/PlazaRaceCourseTests.swift docs/reference/defect-log.md docs/superpowers/specs/2026-12-11-plaza-obstacle-race-design.md
git commit -m "fix(team): reject race courses with an ice tile only a knock reaches"
```

---

### Task 2: The ice maze

**Files:**
- Create: `Sources/PokeTokenBar/Team/Plaza/Race/PlazaRaceIceMaze.swift`
- Modify: `Sources/PokeTokenBar/Team/Plaza/Race/PlazaRaceCourse.swift` (`fill(section:)`, `generate`, `make`)
- Create: `Tests/PokeTokenBarTests/PlazaRaceIceMazeTests.swift`
- Modify: `Tests/PokeTokenBarTests/PlazaRaceCourseTests.swift` (pins; a shared course cache)
- Modify: `docs/superpowers/specs/2026-12-11-plaza-obstacle-race-design.md` (§3.4 tables and an "얼음길 미로" paragraph; §7 acceptance line)

**Interfaces:**
- Consumes: Task 1's stricter `isRunnable`.
- Produces: `enum PlazaRaceIceMaze` with `static let fewestSlides = 5, mostSlides = 7, fewestRocks = 20, mostRocks = 34, budget = 200`, and
  `static func rocks(rows: Range<Int>, cannons: [TilePoint], _ g: inout PlazaSplitMix64) -> [TilePoint]?`.
  It returns rock tiles in course coordinates, row-major order, or nil when the budget runs out. `cannons` are the section's cannon tiles, which are blocked.
- Produces: `static func slides(rows: Int, blocked: [Bool]) -> (count: Int, path: [TilePoint])?` on a local grid. The grid is `PlazaRace.columns` wide and `rows` tall, row-major, local row 0 at the section's top. It returns the shortest way's slide count and its resting tiles: the entry tile `(x, rows)` first, the exit tile `(x, -1)` last. It returns nil when there is no way out, when the count is over `mostSlides`, or when any open tile cannot get out.
  "Get out": some sequence of slides ends on local row -1, or on local row `rows`. The band below counts as out, because the entry leads on from there.
  `internal` so tests can call it.

- [ ] **Step 1: Write the failing tests** in `PlazaRaceIceMazeTests.swift`:
  - `testABareIceSectionIsOneSlide`: an all-open 14×13 grid gives `count == 1`.
  - `testASlideStopsBeforeARockAndAtTheWall`: the grid below (`#` blocked, local row 0 first) gives `count == 3` and `path == [(0,13), (0,1), (6,1), (6,-1)]`.
    ```text
    ######.#######
    .......#......
    ..............
    ..............
    ..............
    ......#.......
    (rows 6–12 all open)
    ```
  - `testAPocketMakesTheGridUnusable`: blocked tiles `(5,7) (10,6) (0,7) (9,5) (9,7) (0,5) (5,5)` give nil. This is Task 1's hidden pocket on local row 6; the way out from the entry alone is 1 slide.
  - `testMoreThanSevenSlidesIsRefused`: the grid below gives nil. Its shortest way is 9 slides, `(6,13) (6,6) (13,6) (13,7) (10,7) (10,5) (9,5) (9,4) (0,4) (0,-1)`, and every open tile can get out.
    ```text
    ...........#.#
    ..........#...
    ............#.
    .........#..#.
    ..........#...
    #.....#.#.....
    .#.#.#........
    ....#....#....
    .............#
    ..........#...
    ..............
    .......#......
    ..#...........
    ```
  - `testTheSameGeneratorMakesTheSameRocks`: two `PlazaSplitMix64(seed: 42)` give equal `rocks(rows: 20..<33, cannons: [TilePoint(x: 0, y: 22)], &g)`.
  - `testGeneratedRocksMeetEveryRule`: for 300 seeds and `rows: 20..<33`, with cannons on local rows 2 and 8 at the edges, the result is non-nil. Its count is in 20...34. No rock is on a cannon row or outside the rows. Then `slides` on the built grid gives a count in 5...7.

- [ ] **Step 2: Run them.** Run `swift test --filter PlazaRaceIceMazeTests`. Expected: FAIL, does not compile (no `PlazaRaceIceMaze`).

- [ ] **Step 3: Implement `slides`.** Breadth-first search.
  - Entries: `x` ascending, each the slide from `(x, rows)` going up.
  - Directions in this order: up, down, left, right.
  - A slide ending on row `rows` is not a state. A slide ending on row -1 returns `dist + 1` and the path.
  - Then the escape check: a reverse search from "out" over every open tile's four slide ends. Any open tile left unreached gives nil.
  - Use flat `[Int]` and `[Bool]` arrays. It runs about 25 times per ice section.

- [ ] **Step 4: Implement `rocks`.** The climb below is the algorithm the owner saw rendered. Keep its order of draws: the pins and the Windows parity depend on it.

```text
local grid: columns × 13, blocked = cannons; cannonRows = the cannons' local rows
free = local tiles not on a cannon row, row-major
best = slides(blocked)                      // bare ice with edge cannons: always 1 slide, valid
repeat budget times:
  if best.count >= fewestSlides:
    if rockCount >= fewestRocks: return rocks (course coordinates, row-major)
    c = free[draw(free.count)]
    if c is not a rock, and slides(with c) gives a count >= fewestSlides: add c, best = that result
    continue
  candidates = for each slide of best.path, in order: the tiles it passes over strictly between its two ends,
               kept only if on the ice (local row 0..<13) and not on a cannon row
  if candidates is empty or rockCount >= mostRocks:
    if rockCount > 0: r = rocksRowMajor[draw(rockCount)]; if slides(without r) is non-nil: remove r, best = it
    continue
  c = candidates[draw(candidates.count)]
  if slides(with c) gives a count >= best.count: add c, best = it
  else if rockCount > 0 and draw(4) == 0:
    r = rocksRowMajor[draw(rockCount)]; if slides(without r) is non-nil: remove r, best = it
return nil
```

- [ ] **Step 5: Wire it into `fill(section:)`.** For ice:
  - Keep the slot draw. Cannon slots place cannons as today; rock slots place nothing on ice.
  - Remove the ice-only `placeRocks(rows: [r.lowerBound + 12])`.
  - Then call `PlazaRaceIceMaze.rocks(rows: r, cannons: <this section's cannon tiles>, &g)` and insert its tiles into `rocks`.
  - Grass and stone `.rock` slots are unchanged.
  - When the maze returns nil, that try of `generate` fails the same way an unrunnable course does. `make` goes on to its next try, and still falls back to `bare(floors:)` after `maxTries`.

- [ ] **Step 6: Make the existing 2,000-seed tests reuse one set of courses.** Add `private static let courses = seeds.map { PlazaRaceCourse.make(seed: $0, round: 1) }` (seeds becomes static) and read it in every test that loops over `seeds` or a prefix of it. The assertions stay the same.

- [ ] **Step 7: Add the course-level test** to `PlazaRaceCourseTests`. `testEveryIceSectionIsAMazeOfFiveToSevenSlides`: for every cached course, every ice section has rocks in 20...34, none on a cannon row of that section, and a shortest way of 5...7 slides.
  - The way out is measured by a **test-side solver**: a plain BFS written in the test from the slide rule in Global Constraints. It does not call `PlazaRaceIceMaze.slides`.
  - Also assert that no course is the bare fallback: every non-water section has two placed obstacles. That is already `testEverySectionPlacesBothOfItsObstacles`, so leave it as is.

- [ ] **Step 8: Run filter F, then update the pins.** Update the three `testPinnedCourses` hashes from the failure messages. Run `swift test --filter testPinnedCourses` a second time and confirm the hashes did not move. Some other test may have relied on a seed's exact tiles. Change it to pick its course by property, the way `testWaterAndPitsAreSwumThroughAndDecksAreNot` does, and keep its assertion. List every such change in the report.

- [ ] **Step 9: Time it.** Report the `PlazaRaceCourseTests` time from the base commit and from this one (debug, `swift test --filter PlazaRaceCourseTests`). The limit is 45 s.

- [ ] **Step 10: Spec.** In §3.4:
  - The 얼음길 row becomes "바위 미로와 대포(늘 둘 다)".
  - The 바위 row gets "(얼음길에서는 아래의 미로)".
  - Add an "**얼음길 미로**" paragraph after the obstacle table, with these points:
    - 바위 20~34개가 구간 전체에 놓이고, 대포가 있는 줄에는 놓지 않는다.
    - 아래 깃발 줄에서 위 깃발 줄까지 가장 짧은 길이 5~7번 미끄러짐이다(얼음에 올라서는 첫 걸음도 한 번).
    - 지금 가장 짧은 길을 막는 바위를 하나씩 놓아 만들고, 20개가 될 때까지 길을 쉽게 하지 않는 바위를 더한다.
    - 판마다 새로 만든다.
    - 아래로 되돌아가야만 하는 판은 일부러 만들지 않는다.
    - Mark the numbers **[주인 요청 2026-12-14 · 설계자 판단]**.
  - In the acceptance list (around "씨앗 2,000개의 코스가 모두 검사를 통과한다"), add: "얼음길은 모두 바위 20~34개, 가장 짧은 길 5~7번이다(테스트의 따로 만든 풀이로 잰다)."

- [ ] **Step 11: Commit.**

```bash
git add Sources/PokeTokenBar/Team/Plaza/Race/PlazaRaceIceMaze.swift Sources/PokeTokenBar/Team/Plaza/Race/PlazaRaceCourse.swift Tests/PokeTokenBarTests/PlazaRaceIceMazeTests.swift Tests/PokeTokenBarTests/PlazaRaceCourseTests.swift docs/superpowers/specs/2026-12-11-plaza-obstacle-race-design.md
git commit -m "feat(team): make the race's ice section a sliding maze of five to seven slides"
```
