import XCTest
import AppKit
import ImageIO
import UniformTypeIdentifiers
@testable import PokeTokenBar

/// The picture the owner checks the flag game's look on, drawn offscreen by `SKRenderer` with no window (backing 2, the campfire lit):
/// `flag-game.png` (600×372 and 960×640, four moments of the follow-the-sequence rounds).
/// Written to `PTB_RENDER_OUT`. Sample names; the top line and the banner are HUD pills and are not drawn here.
@MainActor
final class PlazaFlagRenderTests: XCTestCase {
    private struct Moment { let label: String; let ms: Int }
    private let sizes = [CGSize(width: 600, height: 372), CGSize(width: 960, height: 640)]

    /// The first seed in 1…200 where exactly two bots are out by the end of round 3's input (me never out).
    private func seed() -> UInt64? {
        (1...200).map { UInt64($0) }.first { seed in
            let rounds = PlazaFlagRounds.make(seed: seed)
            let out = (0..<7).filter { PlazaFlagRun(presses: PlazaFlagBots.presses(seed: seed, bot: $0, rounds: rounds)).out(rounds: rounds, at: rounds[3].deadline) != nil }
            return out.count == 2
        }
    }

    /// Me, perfect: flag j of every round at `inputAt + 400 + j·450`, as one flat schedule.
    private func myPresses(_ rounds: [PlazaFlagRound]) -> [(at: Int, side: PlazaFlagSide)] {
        rounds.flatMap { r in r.flags.enumerated().map { (at: r.inputAt + 400 + $0 * 450, side: $1) } }
    }

    /// The solo game at one size, rendered at each moment (ascending). Me presses perfectly.
    private func render(size: CGSize, moments: [Moment], seed: UInt64, art: PlazaFlagArt, renderer: PlazaOffscreenRenderer,
                        real: [PlazaCharacterFrames?]) throws -> [CGImage] {
        renderer.startFresh()
        let pin = PlazaFixtureTime.pin()
        defer { pin.restore() }
        var o = PlazaRenderScenes.Options()
        o.me = TilePoint(x: 24, y: 19)
        let stage = PlazaRenderScenes.stage(o, on: SpriteKitStage(size: size))
        let scene = stage.scene
        scene.size = size
        scene.campfireLit = true
        let species = PlazaFlagBots.species
        let usingReal = real.allSatisfy { $0 != nil }
        if usingReal { scene.setCharacter(real[species.count + 1]!) }

        let mine = myPresses(PlazaFlagRounds.make(seed: seed))
        let zero = 100.0
        var now = zero
        let play = PlazaFlagPlay.solo(seed: seed, me: (id: "me", name: "Me"), scene: scene, art: art, uptime: { now }, reduceMotion: true)
        for seat in play.seats { XCTAssertTrue(PlazaMapData.map.isWalkable(seat.tile), "\(seat.tile) is walkable") }
        play.start()
        for (i, seat) in play.seats.enumerated() {
            guard case .bot(let actor, _) = seat.kind else { continue }
            let b = i < PlazaFlagPlay.soloSeat ? i : i - 1
            actor.setFrames(real[b] ?? PlazaRenderScenes.frames([.ash, .brock, .misty, .dawn, .ditto, .mixed, .me][b]))
        }
        if usingReal, let caller = real[species.count] { play.show.setCallerFrames(caller) }
        let pixels = (width: Int(size.width) * 2, height: Int(size.height) * 2)
        var images: [CGImage] = []
        var pressed = 0, frameT = 0.0, ms = -PlazaFlag.countdown, next = 0
        while next < moments.count {
            now = zero + Double(ms + PlazaFlag.countdown) / 1000
            while pressed < mine.count, ms >= mine[pressed].at {
                scene.handleKeyDown(keyCode: mine[pressed].side == .blue ? PlazaKeyCode.left : PlazaKeyCode.right, characters: nil, isRepeat: false)
                pressed += 1
            }
            frameT += 0.016
            scene.update(PlazaOffscreenRenderer.clockBase + frameT)
            if ms >= moments[next].ms {
                let sk = PlazaRenderHarness.skScene(of: scene)
                for _ in 0..<PlazaRenderRun.warmUpPasses { renderer.pass(sk, points: size, pixels: pixels, time: frameT) }
                let png = try XCTUnwrap(PlazaRenderRun.png(bgra: renderer.bytes(), width: pixels.width, height: pixels.height))
                let source = try XCTUnwrap(CGImageSourceCreateWithData(png as CFData, nil))
                images.append(try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil)))
                print("flag render: \(Int(size.width))x\(Int(size.height)) \(moments[next].label) at \(ms) ms, zoom \(scene.zoom), campfire shown \(scene.isCampfirePitShown), lit \(scene.campfireLit)")
                next += 1
            }
            ms += 16
        }
        XCTAssertFalse(scene.myActor.greyed, "I press perfectly")
        play.stop()
        return images
    }

    /// Columns by moment/layout, rows by size; every cell 900 px wide.
    private func sheet(_ cells: [[CGImage]], title: String, columns: [String], to url: URL) throws {
        let cellW = 900, gap = 16, header = 36
        let heights = sizes.map { Int(Double(cellW) * Double($0.height / $0.width)) }
        let width = gap + columns.count * (cellW + gap)
        let height = header * 2 + heights.reduce(0) { $0 + header + $1 } + gap
        let ctx = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue))
        ctx.setFillColor(CGColor(red: 0.13, green: 0.14, blue: 0.18, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.interpolationQuality = .none
        func label(_ text: String, x: Int, top: Int, size: CGFloat = 20) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: NSColor.white])
                .draw(at: CGPoint(x: x, y: height - top - 28))
            NSGraphicsContext.restoreGraphicsState()
        }
        var top = 0
        label(title, x: gap, top: top)
        top += header
        for (c, caption) in columns.enumerated() { label(caption, x: gap + c * (cellW + gap), top: top, size: 24) }
        top += header
        for (r, row) in cells.enumerated() {
            label("\(Int(sizes[r].width))×\(Int(sizes[r].height))", x: gap, top: top)
            top += header
            for (c, image) in row.enumerated() {
                ctx.draw(image, in: CGRect(x: gap + c * (cellW + gap), y: height - top - heights[r], width: cellW, height: heights[r]))
            }
            top += heights[r]
        }
        let out = try XCTUnwrap(ctx.makeImage())
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, out, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        print("flag render written to \(url.path)")
    }

    func testWriteTheFlagGame() async throws {
        guard let dir = ProcessInfo.processInfo.environment["PTB_RENDER_OUT"] else { throw XCTSkip("PTB_RENDER_OUT not set") }
        let art = try XCTUnwrap(PlazaFlagArt(sheet: XCTUnwrap(PlatformPlaza.tileSheet(), "bundled plaza-tiles.png missing")))
        let renderer = try XCTUnwrap(PlazaOffscreenRenderer(), "no Metal device")
        let seed = try XCTUnwrap(seed(), "no seed with exactly two bots out by round 3's deadline")
        let rounds = PlazaFlagRounds.make(seed: seed)
        let mine = myPresses(rounds)
        let first = rounds[0..<2].reduce(0) { $0 + $1.flags.count }   // index of round 3's first press in my schedule
        let falls = (0..<7).compactMap { PlazaFlagRun(presses: PlazaFlagBots.presses(seed: seed, bot: $0, rounds: rounds)).out(rounds: rounds, at: rounds[3].deadline)?.at }
        let real = (PlazaFlagBots.species + [122, 25]).map { PlazaRenderScenes.realFrames($0) }
        print("flag render: seed \(seed); \(real.allSatisfy { $0 != nil } ? "real sprites from PTB_PLAZA_RENDER_SPRITES" : "fixture sprite blocks, no caller")")
        let url = URL(fileURLWithPath: dir)

        let moments = [Moment(label: "the caller shows flag 2 of round 2", ms: rounds[1].showAt + rounds[1].step + rounds[1].up / 2),
                       Moment(label: "input, round 3: my dots 2 of 5", ms: mine[first + 1].at + 100),
                       Moment(label: "탈락 over a bot", ms: falls.max()! + 100),
                       Moment(label: "좋아! over me", ms: mine[first + rounds[2].flags.count - 1].at + 100)].sorted { $0.ms < $1.ms }
        let today = try sizes.map { try render(size: $0, moments: moments, seed: seed, art: art, renderer: renderer, real: real) }
        try sheet(today, title: "Sample names and sprites; the top line and the banner are HUD pills and are not drawn. seed \(seed)",
                  columns: moments.map(\.label), to: url.appendingPathComponent("flag-game.png"))
        print("flag render: ring tiles \(PlazaFlagLayout.seats(8).map { "(\($0.x),\($0.y)) \(PlazaFlagLayout.facing(of: $0))" })")
    }
    // MARK: the screenshot (TEAM.md)

    /// The picture the `TEAM.md` shows: a six-seat play (me "하늘", sample names) in round 3's input at 960x640, backing 1, drawn offscreen by `SKRenderer`
    /// with no window. Written to `PTB_PLAZA_SHOT_OUT/screenshot-plaza-flag-game.png` and only then; `PTB_PLAZA_RENDER_SPRITES` gives real sprites.
    func testWriteFlagScreenshot() async throws {
        guard let dir = ProcessInfo.processInfo.environment["PTB_PLAZA_SHOT_OUT"] else { throw XCTSkip("PTB_PLAZA_SHOT_OUT not set") }
        let art = try XCTUnwrap(PlazaFlagArt(sheet: XCTUnwrap(PlatformPlaza.tileSheet(), "bundled plaza-tiles.png missing")))
        let renderer = try XCTUnwrap(PlazaOffscreenRenderer(), "no Metal device")
        let size = CGSize(width: 960, height: 640)
        let names = ["지아", "민수", "하늘", "도윤", "서연", "준호"], mySeat = 2
        let bots = [0, 1, 2, 3, 4]                                     // PlazaFlagBots indices of the five bot seats, in seat order
        let real = (PlazaFlagBots.species + [122, 25]).map { PlazaRenderScenes.realFrames($0) }
        let usingReal = real.allSatisfy { $0 != nil }
        print("flag screenshot: \(usingReal ? "real sprites from PTB_PLAZA_RENDER_SPRITES" : "fixture sprite blocks (PlazaRenderScenes.frames)")")

        // The moment: my second press of round 3 plus 100 ms, with exactly one bot out for less than `verdictShow` (its "탈락" still up) and a bot's flag still up.
        func picks(_ seed: UInt64) -> (rounds: [PlazaFlagRound], at: Int)? {
            let rounds = PlazaFlagRounds.make(seed: seed)
            let at = rounds[2].inputAt + 400 + 450 + 100
            let runs = bots.map { PlazaFlagRun(presses: PlazaFlagBots.presses(seed: seed, bot: $0, rounds: rounds)) }
            let falls = runs.compactMap { $0.out(rounds: rounds, at: at) }
            guard falls.count == 1, at - falls[0].at < PlazaFlag.verdictShow,
                  runs.contains(where: { $0.raised(rounds: rounds, at: at) != nil }) else { return nil }
            return (rounds, at)
        }
        let seed = try XCTUnwrap((1...3000).map { UInt64($0) }.first { picks($0) != nil }, "no seed with one bot out and one flag up at round 3's second press")
        let (rounds, momentMs) = try XCTUnwrap(picks(seed))
        print("flag screenshot: seed \(seed), moment \(momentMs) ms")

        renderer.startFresh()
        let pin = PlazaFixtureTime.pin()
        defer { pin.restore() }
        var o = PlazaRenderScenes.Options()
        o.me = TilePoint(x: 24, y: 19)
        o.nickname = names[mySeat]
        let stage = PlazaRenderScenes.stage(o, on: SpriteKitStage(size: size))
        let scene = stage.scene
        scene.size = size
        scene.backingOverride = 1
        scene.campfireLit = true
        if usingReal { scene.setCharacter(real[PlazaFlagBots.species.count + 1]!) }
        let tiles = PlazaFlagLayout.seats(names.count)
        var seats: [PlazaFlagSeat] = []
        var botOf: [Int: Int] = [:]
        for i in names.indices {
            if i == mySeat {
                seats.append(PlazaFlagSeat(id: "me", name: names[i], tile: tiles[i], kind: .me, facing: PlazaFlagLayout.facing(of: tiles[i])))
            } else {
                let b = bots[i < mySeat ? i : i - 1]
                botOf[i] = b
                let id = "flag-bot-\(b + 1)"
                seats.append(PlazaFlagSeat(id: id, name: names[i], tile: tiles[i],
                                           kind: .bot(PlazaActor(name: names[i], color: PlazaNameColor.color(forMemberID: id)),
                                                      presses: PlazaFlagBots.presses(seed: seed, bot: b, rounds: rounds)),
                                           facing: PlazaFlagLayout.facing(of: tiles[i])))
            }
        }
        let zero = 100.0
        var now = zero
        let play = PlazaFlagPlay(seed: seed, seats: seats, scene: scene, art: art, uptime: { now }, reduceMotion: true, endsItself: true)
        for seat in play.seats { XCTAssertTrue(PlazaMapData.map.isWalkable(seat.tile), "\(seat.tile) is walkable") }
        play.start()
        let looks: [PlazaRenderLook] = [.ash, .brock, .misty, .dawn, .ditto]
        for (i, seat) in play.seats.enumerated() {
            guard case .bot(let actor, _) = seat.kind, let b = botOf[i] else { continue }
            actor.setFrames(real[b] ?? PlazaRenderScenes.frames(looks[bots.firstIndex(of: b)!]))
        }
        if usingReal, let caller = real[PlazaFlagBots.species.count] { play.show.setCallerFrames(caller) }

        let mine = rounds.flatMap { r in r.flags.enumerated().map { (at: r.inputAt + 400 + $0 * 450, side: $1) } }
        let pixels = (width: Int(size.width), height: Int(size.height))
        var pressed = 0, frameT = 0.0, ms = -PlazaFlag.countdown
        while ms < momentMs {
            now = zero + Double(ms + PlazaFlag.countdown) / 1000
            while pressed < mine.count, ms >= mine[pressed].at {
                scene.handleKeyDown(keyCode: mine[pressed].side == .blue ? PlazaKeyCode.left : PlazaKeyCode.right, characters: nil, isRepeat: false)
                pressed += 1
            }
            frameT += 0.016
            scene.update(PlazaOffscreenRenderer.clockBase + frameT)
            ms += 16
        }
        now = zero + Double(momentMs + PlazaFlag.countdown) / 1000
        scene.update(PlazaOffscreenRenderer.clockBase + frameT + 0.016)
        let sk = PlazaRenderHarness.skScene(of: scene)
        for _ in 0..<PlazaRenderRun.warmUpPasses { renderer.pass(sk, points: size, pixels: pixels, time: frameT) }
        let png = try XCTUnwrap(PlazaRenderRun.png(bgra: renderer.bytes(), width: pixels.width, height: pixels.height))
        let url = URL(fileURLWithPath: dir).appendingPathComponent("screenshot-plaza-flag-game.png")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try png.write(to: url)
        print("flag screenshot written to \(url.path)")
        XCTAssertFalse(scene.myActor.greyed, "I press perfectly")
        play.stop()
    }
}
