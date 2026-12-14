import XCTest
import AppKit
import ImageIO
import UniformTypeIdentifiers
@testable import PokeTokenBar

/// The picture the owner checks the flag game's look on: the plaza at 600×372 and 960×640 (backing 2), four moments each, drawn offscreen by
/// `SKRenderer` with no window. Written to `PTB_RENDER_OUT/flag-game.png`. Sample names; the top line and the banner are HUD pills and are not drawn here.
@MainActor
final class PlazaFlagRenderTests: XCTestCase {
    private struct Moment { let label: String; let ms: Int }

    /// The first seed in 1…200 where exactly two bots are out by 20 s (me never out).
    private func seed() -> UInt64? {
        (1...200).map { UInt64($0) }.first { seed in
            let calls = PlazaFlagCalls.make(seed: seed)
            let out = (0..<7).filter { PlazaFlagRun(presses: PlazaFlagBots.presses(seed: seed, bot: $0, calls: calls)).out(calls: calls, at: 20_000) != nil }
            return out.count == 2
        }
    }

    func testWriteTheFlagGame() async throws {
        guard let dir = ProcessInfo.processInfo.environment["PTB_RENDER_OUT"] else { throw XCTSkip("PTB_RENDER_OUT not set") }
        let sheet = try XCTUnwrap(PlatformPlaza.tileSheet(), "bundled plaza-tiles.png missing")
        let art = try XCTUnwrap(PlazaFlagArt(sheet: sheet))
        let renderer = try XCTUnwrap(PlazaOffscreenRenderer(), "no Metal device")
        let seed = try XCTUnwrap(seed(), "no seed with exactly two bots out by 20 s")
        let calls = PlazaFlagCalls.make(seed: seed)
        let species = PlazaFlagBots.species
        let real = (species + [122, 25]).map { PlazaRenderScenes.realFrames($0) }
        let usingReal = real.allSatisfy { $0 != nil }
        print("flag render: seed \(seed); \(usingReal ? "real sprites from PTB_PLAZA_RENDER_SPRITES" : "fixture sprite blocks, no caller")")

        let plain = calls.indices.first { $0 >= 2 && calls[$0].kind == .plain }!
        let trick = calls.indices.first { calls[$0].kind != .plain }!
        let moments = [Moment(label: "plain call, call \(plain)", ms: calls[plain].answerAt + calls[plain].limit * 6 / 10 + 20),
                       Moment(label: "a trick's first motion, call \(trick)", ms: calls[trick].start + 200),
                       Moment(label: "two fallen, 20 s", ms: 20_000),
                       Moment(label: "countdown, 45 s", ms: 45_000)].sorted { $0.ms < $1.ms }
        let sizes = [CGSize(width: 600, height: 372), CGSize(width: 960, height: 640)]
        var cells: [[CGImage]] = []
        for size in sizes {
            renderer.startFresh()
            let pin = PlazaFixtureTime.pin()
            defer { pin.restore() }
            var o = PlazaRenderScenes.Options()
            o.me = TilePoint(x: 24, y: 19)
            let stage = PlazaRenderScenes.stage(o, on: SpriteKitStage(size: size))
            let scene = stage.scene
            scene.size = size
            if usingReal { scene.setCharacter(real[species.count + 1]!) }
            let zero = 100.0
            var now = zero
            let play = PlazaFlagPlay.solo(seed: seed, me: (id: "me", name: "Me"), scene: scene, art: art, uptime: { now }, reduceMotion: true)
            play.start()
            for (i, seat) in play.seats.enumerated() where seat.ownsActor {
                let b = i < PlazaFlagPlay.soloSeat ? i : i - 1
                seat.actor.setFrames(real[b] ?? PlazaRenderScenes.frames([.ash, .brock, .misty, .dawn, .ditto, .mixed, .me][b]))
            }
            if usingReal, let caller = real[species.count] { play.show.setCallerFrames(caller) }
            let pixels = (width: Int(size.width) * 2, height: Int(size.height) * 2)
            var row: [CGImage] = []
            var pressed = 0, frameT = 0.0, ms = -PlazaFlag.countdown, next = 0
            while next < moments.count {
                now = zero + Double(ms + PlazaFlag.countdown) / 1000 + 0.0001
                if pressed < calls.count, ms >= calls[pressed].answerAt + 50 {
                    scene.handleKeyDown(keyCode: calls[pressed].answer == .blue ? PlazaKeyCode.left : PlazaKeyCode.right, characters: nil, isRepeat: false)
                    pressed += 1
                }
                frameT += 0.016
                scene.update(PlazaOffscreenRenderer.clockBase + frameT)
                if ms >= moments[next].ms {
                    let sk = PlazaRenderHarness.skScene(of: scene)
                    for _ in 0..<PlazaRenderRun.warmUpPasses { renderer.pass(sk, points: size, pixels: pixels, time: frameT) }
                    let png = try XCTUnwrap(PlazaRenderRun.png(bgra: renderer.bytes(), width: pixels.width, height: pixels.height))
                    let source = try XCTUnwrap(CGImageSourceCreateWithData(png as CFData, nil))
                    row.append(try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil)))
                    print("flag render: \(Int(size.width))x\(Int(size.height)) \(moments[next].label) at \(ms) ms, zoom \(scene.zoom), me out: \(scene.myActor.greyed)")
                    next += 1
                }
                ms += 16
            }
            XCTAssertFalse(scene.myActor.greyed, "I press perfectly")
            play.stop()
            cells.append(row)
        }

        // The grid: a label strip over each column, a label on each row; every cell 900 px wide.
        let cellW = 900, gap = 16, header = 36
        let heights = sizes.map { Int(Double(cellW) * Double($0.height / $0.width)) }
        let width = gap + moments.count * (cellW + gap)
        let height = header + heights.reduce(0) { $0 + header + $1 } + gap
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let ctx = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue))
        ctx.setFillColor(CGColor(red: 0.13, green: 0.14, blue: 0.18, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.interpolationQuality = .none
        func label(_ text: String, x: Int, top: Int) {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 20, weight: .medium), .foregroundColor: NSColor.white])
                .draw(at: CGPoint(x: x, y: height - top - 28))
            NSGraphicsContext.restoreGraphicsState()
        }
        var top = 0
        label("Sample names and sprites; the top line and the banner are HUD pills and are not drawn. seed \(seed)", x: gap, top: top)
        top += header
        for (r, row) in cells.enumerated() {
            label("\(Int(sizes[r].width))×\(Int(sizes[r].height)), zoom \(PlazaFlagLayout.view(players: 8, viewport: sizes[r]).zoom)", x: gap, top: top)
            top += header
            for (c, image) in row.enumerated() {
                let x = gap + c * (cellW + gap)
                ctx.draw(image, in: CGRect(x: x, y: height - top - heights[r], width: cellW, height: heights[r]))
                label(moments[c].label, x: x + 8, top: top + heights[r] - 30)
            }
            top += heights[r]
        }
        let out = try XCTUnwrap(ctx.makeImage())
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let url = URL(fileURLWithPath: dir).appendingPathComponent("flag-game.png")
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, out, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        print("flag render written to \(url.path)")
    }
}
