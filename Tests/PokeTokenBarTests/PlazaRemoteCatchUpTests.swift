import XCTest
@testable import PokeTokenBar

/// A plaza teammate whose position news arrives late and in bursts (a slow Wi-Fi): the motion walks the backlog faster than the sender's
/// pace and walks the tiles a burst skipped, and it is moved at once only when it is far behind.
final class PlazaRemoteCatchUpTests: XCTestCase {
    private func p(_ x: Int, _ y: Int) -> TilePoint { TilePoint(x: x, y: y) }
    private let pace = PlazaWalker.runStepDuration
    private let tick = 0.005

    /// Walks until the motion stands still and returns every tile it went to, in order, with the time it took.
    private func walk(_ m: inout PlazaRemoteMotion) -> (tiles: [TilePoint], seconds: Double) {
        var seen: [TilePoint] = [], t = 0.0
        while m.isWalking, t < 5 {
            m.advance(by: tick); t += tick
            if seen.last != m.tile { seen.append(m.tile) }
        }
        return (seen, t)
    }

    /// Six steps told at once, twice the old limit: every tile is walked, in less time than the sender took.
    func testALateBurstIsWalkedTileByTileFasterThanTheSender() {
        var m = PlazaRemoteMotion(tile: p(0, 0), facing: .down, catchesUp: true)
        m.senderIsRunning = true
        for x in 1...6 { m.moveTo(p(x, 0)) }
        XCTAssertEqual(m.tile, p(0, 0), "not moved at once")
        let (tiles, seconds) = walk(&m)
        XCTAssertEqual(tiles, (1...6).map { p($0, 0) })
        // waiting 5, 4, 3 tiles: half a step each; 2: 0.6; 1: 0.75; none: a whole step
        XCTAssertEqual(seconds, pace * (0.5 * 3 + 0.6 + 0.75 + 1), accuracy: 2 * tick)
    }

    /// Four steps arrive together (a 0.3 s hiccup), then the sender keeps running. The backlog is walked off: every tile is walked and the
    /// motion ends less than a step after the sender, not the three steps it was behind.
    func testABacklogIsWalkedOffWhileTheSenderKeepsRunning() {
        var m = PlazaRemoteMotion(tile: p(0, 0), facing: .right, catchesUp: true)
        m.senderIsRunning = true
        let steps = 24
        for x in 1...4 { m.moveTo(p(x, 0)) }   // t = 0: step 4 leaves the sender, and steps 1...4 are heard at once
        var seen: [TilePoint] = [], t = 0.0, told = 4
        while (told < steps || m.isWalking), t < 10 {
            while told < steps, t + 1e-9 >= Double(told - 3) * pace {   // step k leaves the sender at (k - 4) * pace
                told += 1
                m.moveTo(p(told, 0))
            }
            m.advance(by: tick); t += tick
            if seen.last != m.tile { seen.append(m.tile) }
        }
        XCTAssertEqual(seen, (1...steps).map { p($0, 0) }, "every tile walked, none skipped")
        // the sender's last step ends (steps - 3) * pace after the burst
        XCTAssertLessThan(t, Double(steps - 3) * pace + pace)
    }

    /// The race's rivals (the default) keep the old rule: the fourth queued tile moves them at once, and the sender's pace is kept.
    func testWithoutCatchingUpTheOldLimitAndPaceStay() {
        var m = PlazaRemoteMotion(tile: p(0, 0), facing: .down)
        m.senderIsRunning = true
        m.moveTo(p(1, 0)); m.moveTo(p(2, 0)); m.moveTo(p(3, 0))
        let (tiles, seconds) = walk(&m)
        XCTAssertEqual(tiles, [p(1, 0), p(2, 0), p(3, 0)])
        XCTAssertEqual(seconds, 3 * pace, accuracy: 2 * tick)
        m.moveTo(p(4, 0)); m.moveTo(p(5, 0)); m.moveTo(p(6, 0)); m.moveTo(p(7, 0))
        XCTAssertEqual(m.tile, p(7, 0)); XCTAssertFalse(m.isWalking)
    }

    /// More than `maxQueuedCatchingUp` tiles behind: moved at once, as before.
    func testFarBehindIsStillMovedAtOnce() {
        var m = PlazaRemoteMotion(tile: p(0, 0), facing: .down, catchesUp: true)
        for x in 1...PlazaRemoteMotion.maxQueuedCatchingUp { m.moveTo(p(x, 0)) }
        XCTAssertEqual(m.tile, p(0, 0)); XCTAssertTrue(m.isWalking)
        m.moveTo(p(PlazaRemoteMotion.maxQueuedCatchingUp + 1, 0))
        XCTAssertEqual(m.tile, p(PlazaRemoteMotion.maxQueuedCatchingUp + 1, 0)); XCTAssertFalse(m.isWalking)
    }

    // MARK: A burst that kept only its last tile

    private func straight(_ from: TilePoint, _ to: TilePoint) -> [TilePoint]? {
        guard from.y == to.y, from.x != to.x else { return nil }
        return stride(from: from.x, to: to.x, by: to.x > from.x ? 1 : -1).map { TilePoint(x: $0 + (to.x > from.x ? 1 : -1), y: from.y) }
    }

    func testASkippedStretchIsWalkedAlongTheRoute() {
        var m = PlazaRemoteMotion(tile: p(0, 0), facing: .down, catchesUp: true)
        m.moveTo(p(3, 0), route: straight)
        XCTAssertEqual(m.tile, p(0, 0), "not moved at once")
        XCTAssertEqual(walk(&m).tiles, [p(1, 0), p(2, 0), p(3, 0)])
    }

    /// The walked route's last step can differ from the step the sender really took: standing again, the teammate faces what the sender said.
    func testAfterWalkingTheBacklogTheTeammateFacesWhatTheSenderSaid() {
        var m = PlazaRemoteMotion(tile: p(0, 0), facing: .down, catchesUp: true)
        m.moveTo(p(3, 0), route: straight)
        m.facing = .up
        m.toldFacing = .up
        m.advance(by: tick)
        XCTAssertEqual(m.facing, .right, "walking: the step's direction")
        XCTAssertEqual(walk(&m).tiles.last, p(3, 0))
        XCTAssertEqual(m.facing, .up)
        // nothing told (the race's rivals, the plaza Ditto): the last step's direction stays
        var plain = PlazaRemoteMotion(tile: p(0, 0), facing: .down)
        plain.moveTo(p(1, 0))
        _ = walk(&plain)
        XCTAssertEqual(plain.facing, .right)
    }

    /// The route continues from the last queued tile, not from where the motion is drawn.
    func testASkippedStretchContinuesFromTheLastToldTile() {
        var m = PlazaRemoteMotion(tile: p(0, 0), facing: .down, catchesUp: true)
        m.moveTo(p(1, 0))
        m.moveTo(p(4, 0), route: straight)
        XCTAssertEqual(walk(&m).tiles, [p(1, 0), p(2, 0), p(3, 0), p(4, 0)])
    }

    func testASkippedStretchIsMovedAtOnceWithoutARouteOrWhenFarOrBroken() {
        var none = PlazaRemoteMotion(tile: p(0, 0), facing: .down, catchesUp: true)
        none.moveTo(p(3, 0))                                     // no route given
        XCTAssertEqual(none.tile, p(3, 0)); XCTAssertFalse(none.isWalking)

        var noWay = PlazaRemoteMotion(tile: p(0, 0), facing: .down, catchesUp: true)
        noWay.moveTo(p(3, 0), route: { _, _ in nil })            // the scene found no way
        XCTAssertEqual(noWay.tile, p(3, 0)); XCTAssertFalse(noWay.isWalking)

        var far = PlazaRemoteMotion(tile: p(0, 0), facing: .down, catchesUp: true)
        far.moveTo(p(PlazaRemoteMotion.maxBridged + 1, 0), route: straight)
        XCTAssertEqual(far.tile, p(PlazaRemoteMotion.maxBridged + 1, 0)); XCTAssertFalse(far.isWalking)

        var broken = PlazaRemoteMotion(tile: p(0, 0), facing: .down, catchesUp: true)
        broken.moveTo(p(3, 0), route: { _, to in [TilePoint(x: 2, y: 0), to] })   // does not start beside the last tile
        XCTAssertEqual(broken.tile, p(3, 0)); XCTAssertFalse(broken.isWalking)

        var rival = PlazaRemoteMotion(tile: p(0, 0), facing: .down)               // the race's default
        rival.moveTo(p(3, 0), route: straight)
        XCTAssertEqual(rival.tile, p(3, 0)); XCTAssertFalse(rival.isWalking)
    }
}

/// The same through the plaza scene: its teammates catch up, and it finds the way between the tiles.
@MainActor
final class PlazaRemoteCatchUpSceneTests: XCTestCase {
    private let map = PlazaMapData.map

    /// Six tiles to the right and one above and below each are open ground outside the shelter.
    private func openSpot() throws -> TilePoint {
        for y in 2..<(map.height - 2) {
            for x in 2..<(map.width - 8) {
                let tiles = (0...6).flatMap { dx in [-1, 0, 1].map { TilePoint(x: x + dx, y: y + $0) } }
                if tiles.allSatisfy({ map.isWalkable($0) && !map.shelterTiles.contains($0) }) { return TilePoint(x: x, y: y) }
            }
        }
        throw XCTSkip("the map has no open spot")
    }

    private func scene(start: TilePoint) -> PlazaScene {
        let s = PlazaScene(map: map, mapImage: PlazaTileArt.plainGrassImage(map), start: start, zoom: 2, nickname: "나")
        pinPlazaClock(s)
        s.size = CGSize(width: 800, height: 600)
        return s
    }

    private func member(_ tile: TilePoint, running: Bool = false) -> PlazaSceneMember {
        var m = PlazaSceneMember(memberID: "a", nickname: "a", isAway: false, tile: tile, facing: .right, isWalking: running)
        m.isRunning = running
        return m
    }

    private func foot(_ t: TilePoint) -> CGPoint { PlazaWalker.footPoint(from: t, to: t, progress: 0) }
    private func right(_ p: TilePoint, _ n: Int) -> TilePoint { TilePoint(x: p.x + n, y: p.y) }

    /// Position news that arrives in a burst reaches the scene as its last tile only (the window reads the member once per burst). The
    /// teammate walks the tiles between and is never drawn a whole tile further in one frame.
    func testATeammateToldFourTilesOnWalksThere() async throws {
        let p = try openSpot()
        let s = scene(start: TilePoint(x: p.x, y: p.y + 1))
        s.applyMembers([member(p)])
        s.update(0)
        s.applyMembers([member(right(p, 4), running: true)])
        XCTAssertEqual(s.memberFoot("a"), foot(p), "not moved at once")
        let tile = foot(right(p, 1)).x - foot(p).x
        var xs = [foot(p).x], t = 0.0
        while t < 1 {
            t += 1.0 / 60
            s.update(t)
            xs.append(try XCTUnwrap(s.memberFoot("a")).x)
        }
        XCTAssertEqual(xs.last, foot(right(p, 4)).x)
        XCTAssertTrue(zip(xs, xs.dropFirst()).allSatisfy { $1 >= $0 && $1 - $0 < tile }, "walked, frame by frame: \(xs)")
    }

    /// Further than `maxBridged`: the teammate is moved at once, as before.
    func testATeammateToldFarAwayIsMovedAtOnce() async throws {
        let p = try openSpot()
        let s = scene(start: TilePoint(x: p.x, y: p.y + 1))
        s.applyMembers([member(p)])
        s.update(0)
        let far = right(p, PlazaRemoteMotion.maxBridged + 1)
        s.applyMembers([member(far)])
        XCTAssertEqual(s.memberFoot("a"), foot(far))
    }
}
