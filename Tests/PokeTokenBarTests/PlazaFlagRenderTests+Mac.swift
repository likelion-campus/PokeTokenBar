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
}
