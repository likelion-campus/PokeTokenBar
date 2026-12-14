import XCTest
import AppKit
import ImageIO
import UniformTypeIdentifiers
@testable import PokeTokenBar

/// The pictures the owner checks the flag game's look on, drawn offscreen by `SKRenderer` with no window (backing 2, the campfire lit):
/// `flag-game.png` (today's seats at 600×372 and 960×640, four moments) and `seat-candidates.png` (three seat layouts, mid-game, two fallen).
/// Written to `PTB_RENDER_OUT`. Sample names; the top line and the banner are HUD pills and are not drawn here.
@MainActor
final class PlazaFlagRenderTests: XCTestCase {
    private struct Moment { let label: String; let ms: Int }
    private let sizes = [CGSize(width: 600, height: 372), CGSize(width: 960, height: 640)]

    /// Where the eight seats stand and which way they face. Seat 3 is me in every layout.
    private enum Layout: Int, CaseIterable {
        case oneRow = 1, twoRows, halfRing

        var caption: String {
            switch self {
            case .oneRow: "1 지금: 한 줄"
            case .twoRows: "2 두 줄 엇갈림"
            case .halfRing: "3 모닥불 둘레 반원"
            }
        }

        /// The half ring: a U under the fire, two tiles apart, round the caller at (24, 17).
        static let ring: [(tile: TilePoint, facing: PlazaDirection)] = [
            (TilePoint(x: 19, y: 18), .right), (TilePoint(x: 20, y: 19), .right), (TilePoint(x: 21, y: 21), .up), (TilePoint(x: 23, y: 22), .up),
            (TilePoint(x: 25, y: 22), .up), (TilePoint(x: 27, y: 21), .up), (TilePoint(x: 28, y: 19), .left), (TilePoint(x: 29, y: 18), .left),
        ]

        var seats: [(tile: TilePoint, facing: PlazaDirection)] {
            switch self {
            case .oneRow: PlazaFlagLayout.seats(8).map { (tile: $0, facing: PlazaDirection.up) }
            case .twoRows:
                // Back row (seats 1, 3, 5, 7) on row 20 at x 21, 23, 25, 27; front row (seats 0, 2, 4, 6) on row 22 at x 20, 22, 24, 26.
                (0..<8).map { i in (tile: i % 2 == 1 ? TilePoint(x: 21 + (i / 2) * 2, y: 20) : TilePoint(x: 20 + (i / 2) * 2, y: 22), facing: PlazaDirection.up) }
            case .halfRing: Self.ring
            }
        }

        /// Tiles between neighbouring plates, for the plate stagger.
        var plateSpacing: CGFloat { self == .oneRow ? 1 : 2 }
    }

    /// The first seed in 1…200 where exactly two bots are out by 20 s (me never out).
    private func seed() -> UInt64? {
        (1...200).map { UInt64($0) }.first { seed in
            let calls = PlazaFlagCalls.make(seed: seed)
            let out = (0..<7).filter { PlazaFlagRun(presses: PlazaFlagBots.presses(seed: seed, bot: $0, calls: calls)).out(calls: calls, at: 20_000) != nil }
            return out.count == 2
        }
    }

    /// What the held camera must show for `tiles` and the caller: the row's width (a tile left and two right of the ends), the caller four rows
    /// up to the last row plus 8 points, left of the roster, with the same reserves as `PlazaFlagLayout.view`.
    private func view(tiles: [TilePoint], viewport: CGSize) -> (zoom: Int, focus: CGPoint) {
        let t = CGFloat(PlazaMap.tileSize)
        let minX = CGFloat(tiles.map(\.x).min()! - 1) * t, maxX = CGFloat(tiles.map(\.x).max()! + 2) * t
        let minY = CGFloat(PlazaFlagLayout.callerRow - 4) * t, maxY = CGFloat(tiles.map(\.y).max()! + 1) * t + 8
        let rect = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        let covered = PlazaRosterMetrics.coveredWidth
        let zoom = [3, 2, 1].first {
            let z = CGFloat($0)
            return rect.width * z <= viewport.width - covered && rect.height * z <= viewport.height - PlazaFlagLayout.topReserve - PlazaFlagLayout.bottomReserve
        } ?? 1
        let z = CGFloat(zoom)
        return (zoom, CGPoint(x: rect.midX + covered / (2 * z), y: rect.midY - (PlazaFlagLayout.topReserve - PlazaFlagLayout.bottomReserve) / (2 * z)))
    }

    /// One layout at one size, rendered at each moment (ascending). Me presses perfectly.
    private func render(_ layout: Layout, size: CGSize, moments: [Moment], seed: UInt64, art: PlazaFlagArt, renderer: PlazaOffscreenRenderer,
                        real: [PlazaCharacterFrames?], callerPicture: Bool = true) throws -> [CGImage] {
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

        let calls = PlazaFlagCalls.make(seed: seed)
        let spots = layout.seats
        XCTAssertEqual(Set(spots.map { "\($0.tile.x),\($0.tile.y)" }).count, 8, "eight different tiles")
        for spot in spots { XCTAssertTrue(PlazaMapData.map.isWalkable(spot.tile), "\(layout.caption): \(spot.tile) is walkable") }
        var presses: [[PlazaFlagPress?]?] = []
        let seats = spots.enumerated().map { i, spot -> PlazaFlagSeat in
            if i == PlazaFlagPlay.soloSeat {
                presses.append(nil)
                return PlazaFlagSeat(id: "me", name: "Me", tile: spot.tile, actor: scene.myActor, ownsActor: false, facing: spot.facing)
            }
            let b = i < PlazaFlagPlay.soloSeat ? i : i - 1
            presses.append(PlazaFlagBots.presses(seed: seed, bot: b, calls: calls))
            let name = L(.ko).plazaFlagBot(b + 1)
            let actor = PlazaActor(name: name, color: PlazaNameColor.color(forMemberID: "flag-bot-\(b + 1)"))
            actor.setFrames(real[b] ?? PlazaRenderScenes.frames([.ash, .brock, .misty, .dawn, .ditto, .mixed, .me][b]))
            return PlazaFlagSeat(id: "flag-bot-\(b + 1)", name: name, tile: spot.tile, actor: actor, ownsActor: true, facing: spot.facing)
        }
        let zero = 100.0
        var now = zero
        let tiles = spots.map(\.tile)
        let play = PlazaFlagPlay(seed: seed, seats: seats, me: PlazaFlagPlay.soloSeat, presses: presses, scene: scene, art: art, uptime: { now },
                                 reduceMotion: true, plateSpacing: layout.plateSpacing,
                                 heldView: layout == .oneRow ? nil : { [self] in view(tiles: tiles, viewport: $0) })
        play.start()
        if usingReal, callerPicture, let caller = real[species.count] { play.show.setCallerFrames(caller) }
        let pixels = (width: Int(size.width) * 2, height: Int(size.height) * 2)
        var images: [CGImage] = []
        var pressed = 0, frameT = 0.0, ms = -PlazaFlag.countdown, next = 0
        while next < moments.count {
            now = zero + Double(ms + PlazaFlag.countdown) / 1000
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
                images.append(try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil)))
                print("flag render: \(layout.caption) \(Int(size.width))x\(Int(size.height)) \(moments[next].label) at \(ms) ms, zoom \(scene.zoom), campfire shown \(scene.isCampfirePitShown), lit \(scene.campfireLit)")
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
        let seed = try XCTUnwrap(seed(), "no seed with exactly two bots out by 20 s")
        let calls = PlazaFlagCalls.make(seed: seed)
        let real = (PlazaFlagBots.species + [122, 25]).map { PlazaRenderScenes.realFrames($0) }
        print("flag render: seed \(seed); \(real.allSatisfy { $0 != nil } ? "real sprites from PTB_PLAZA_RENDER_SPRITES" : "fixture sprite blocks, no caller")")
        let url = URL(fileURLWithPath: dir)

        let plain = calls.indices.first { $0 >= 2 && calls[$0].kind == .plain }!
        let trick = calls.indices.first { calls[$0].kind != .plain }!
        let moments = [Moment(label: "plain call, call \(plain)", ms: calls[plain].answerAt + calls[plain].limit * 6 / 10 + 20),
                       Moment(label: "a trick's first motion, call \(trick)", ms: calls[trick].start + 200),
                       Moment(label: "two fallen, 20 s", ms: 20_000),
                       Moment(label: "countdown, 45 s", ms: 45_000)].sorted { $0.ms < $1.ms }
        let today = try sizes.map { try render(.oneRow, size: $0, moments: moments, seed: seed, art: art, renderer: renderer, real: real) }
        try sheet(today, title: "Sample names and sprites; the top line and the banner are HUD pills and are not drawn. seed \(seed)",
                  columns: moments.map(\.label), to: url.appendingPathComponent("flag-game.png"))

        let mid = [Moment(label: "two fallen, 20 s", ms: 20_000)]
        var byLayout: [[CGImage]] = [[], []]
        for layout in Layout.allCases {
            for (r, size) in sizes.enumerated() {
                byLayout[r] += try render(layout, size: size, moments: mid, seed: seed, art: art, renderer: renderer, real: real)
            }
        }
        try sheet(byLayout, title: "Seat candidates, mid-game (20 s), two bots fallen, campfire lit. Sample names and sprites. seed \(seed)",
                  columns: Layout.allCases.map(\.caption), to: url.appendingPathComponent("seat-candidates.png"))
        // The caller stands on row 17, right in front of the fire (rows 15-16) and hides it; the same sheet without his picture shows the fire.
        var bare: [[CGImage]] = [[], []]
        for layout in Layout.allCases {
            for (r, size) in sizes.enumerated() {
                bare[r] += try render(layout, size: size, moments: mid, seed: seed, art: art, renderer: renderer, real: real, callerPicture: false)
            }
        }
        try sheet(bare, title: "The same without the caller's picture (his flags and bar stay), so the lit campfire behind him shows. seed \(seed)",
                  columns: Layout.allCases.map(\.caption), to: url.appendingPathComponent("seat-candidates-no-caller-picture.png"))
        print("flag render: half-ring tiles \(Layout.ring.map { "(\($0.tile.x),\($0.tile.y)) \($0.facing)" })")
    }
}
