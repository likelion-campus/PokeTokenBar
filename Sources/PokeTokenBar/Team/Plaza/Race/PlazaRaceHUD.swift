import Foundation

/// What the team HUD says now. `board` set means the result board and its dark cover show and nothing else does.
struct PlazaRaceHUDTexts: Equatable {
    var top: String?
    var rank: String?
    var center: String?
    var sub: String?
    var hint: String?
    var board: PlazaRaceBoard?
    var banner: PlazaRaceBanner?
}

/// "Who used what" on every racer's screen, or the notice that nobody is left to aim at.
enum PlazaRaceBanner: Equatable {
    case used(name: String, color: PlazaColor, item: PlazaRaceItem)
    case nobody
}

/// A text on the camera: its picture is drawn again only when the text or the scale changes. Wider than `maxWidth` it is shown smaller.
@MainActor final class CameraText {
    let sprite = PlazaSprite()
    private(set) var shown: String?
    private(set) var builds = 0
    private var key: (text: String, scale: CGFloat)?
    private var natural = CGSize.zero

    init() { sprite.isHidden = true }

    /// `scale` is the picture's device pixels a point; the sprite is its pixels / `backing` points.
    func show(_ text: String?, color: PlazaColor, scale: CGFloat, backing: CGFloat, maxWidth: CGFloat? = nil) {
        guard let text else {
            shown = nil
            sprite.isHidden = true
            return
        }
        if key?.text != text || key?.scale != scale {
            key = (text, scale)
            builds += 1
            if let image = PlazaNamePlate.image(text: text, color: color, scale: scale) {
                sprite.texture = PlazaTexture(image)
                natural = CGSize(width: CGFloat(image.width) / backing, height: CGFloat(image.height) / backing)
            } else {
                sprite.texture = nil
                natural = .zero
            }
        }
        let shrink = maxWidth.map { natural.width > $0 && natural.width > 0 ? $0 / natural.width : 1 } ?? 1
        sprite.size = CGSize(width: natural.width * shrink, height: natural.height * shrink)
        shown = text
        sprite.isHidden = sprite.texture == nil
    }
}

/// The team race's flat-colour HUD (the mockup's pills, the progress bar, the dark cover) and its texts, all on the camera and made
/// once. `PlazaRaceScene` gives it the words and the rows; it places everything inside the 18 × 11 tiles.
@MainActor final class PlazaRaceHUD {
    static let coverZ: CGFloat = 26, backZ: CGFloat = 27, markerZ: CGFloat = 28, textZ: CGFloat = 30
    private static let markerSide: CGFloat = 0.6   // tiles
    private static let boardLines = 11              // the head, a winner line, eight seats, the foot

    private let top = CameraText(), rank = CameraText(), center = CameraText(), sub = CameraText(), hint = CameraText()
    private let barFinish = CameraText(), barStart = CameraText()
    private let bannerName = CameraText(), bannerTail = CameraText()
    private let boardTexts = (0..<boardLines).map { _ in CameraText() }
    private let dim = PlazaSprite(), topPill = PlazaSprite(), rankPill = PlazaSprite(), hintPill = PlazaSprite(), barPill = PlazaSprite()
    private let track = PlazaSprite()
    private var ticks: [PlazaSprite] = []
    private struct Marker { let sprite: PlazaSprite; let color: PlazaColor; var front: PlazaTexture? }
    private var markers: [String: Marker] = [:]
    private let camera: PlazaNode
    private(set) var markerFrames: [String: CGRect] = [:]
    private var barFrame = CGRect.zero

    init(camera: PlazaNode) {
        self.camera = camera
        let ink = PlazaColor(srgbRed: 0.05, green: 0.06, blue: 0.1, alpha: 0.6)
        for (sprite, z, color) in [(dim, Self.coverZ, PlazaColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.72)), (topPill, Self.backZ, ink),
                                   (rankPill, Self.backZ, ink), (hintPill, Self.backZ, ink), (barPill, Self.backZ, ink),
                                   (track, Self.backZ + 0.1, PlazaColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.55))] {
            sprite.color = color
            sprite.zPosition = z
            sprite.isHidden = true
            camera.addChild(sprite)
        }
        for text in [top, rank, center, sub, hint, barFinish, barStart, bannerName, bannerTail] + boardTexts {
            text.sprite.zPosition = Self.textZ
            camera.addChild(text.sprite)
        }
    }

    /// Makes the ticks for `course` (once) and a marker for every member that is new; drops the markers of those gone.
    func setMembers(_ members: [(id: String, color: PlazaColor)], course: PlazaRaceCourse) {
        if ticks.isEmpty {
            ticks = (0..<(course.flagBands.count + 2)).map { _ in
                let tick = PlazaSprite()
                tick.color = PlazaColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.8)
                tick.zPosition = Self.backZ + 0.1
                tick.isHidden = true
                camera.addChild(tick)
                return tick
            }
        }
        for gone in markers.keys where !members.contains(where: { $0.id == gone }) {
            markers[gone]?.sprite.removeFromParent()
            markers[gone] = nil
        }
        for member in members where markers[member.id] == nil {
            let sprite = PlazaSprite()
            sprite.color = member.color
            sprite.isHidden = true
            camera.addChild(sprite)
            markers[member.id] = Marker(sprite: sprite, color: member.color, front: nil)
        }
    }

    func setFront(_ id: String, _ image: PlazaImage?) { markers[id]?.front = image.map { PlazaTexture($0) } }

    /// The visible text sprites' frames and the pills' and the bar's, in camera space (test hooks).
    var textFrames: [CGRect] {
        ([top, rank, center, sub, hint, barFinish, barStart, bannerName, bannerTail] + boardTexts).filter { !$0.sprite.isHidden }.map { Self.frame($0.sprite) }
    }
    var bannerSprites: [PlazaSprite] { [bannerName.sprite, bannerTail.sprite] }
    var bannerFrames: [CGRect] { [bannerName, bannerTail].filter { !$0.sprite.isHidden }.map { Self.frame($0.sprite) } }
    var pillFrames: [CGRect] { [topPill, rankPill, hintPill].filter { !$0.isHidden }.map(Self.frame) }
    var barPillFrame: CGRect { barPill.isHidden ? .zero : barFrame }

    private static func frame(_ s: PlazaSprite) -> CGRect {
        CGRect(x: s.position.x - s.size.width / 2, y: s.position.y - s.size.height / 2, width: s.size.width, height: s.size.height)
    }

    /// The sprite's middle at `p` (camera space), its left and bottom edges on the device pixel grid.
    static func put(_ sprite: PlazaSprite, at p: CGPoint, backing: CGFloat, size: CGSize) {
        func snapView(_ v: CGFloat) -> CGFloat { (v * backing).rounded() / backing }
        let w = sprite.size.width, h = sprite.size.height
        sprite.position = CGPoint(x: snapView(p.x - w / 2 + size.width / 2) - size.width / 2 + w / 2,
                                  y: snapView(p.y - h / 2 + size.height / 2) - size.height / 2 + h / 2)
    }

    private func box(_ sprite: PlazaSprite, _ rect: CGRect) {
        sprite.size = rect.size
        sprite.position = CGPoint(x: rect.midX, y: rect.midY)
        sprite.isHidden = false
    }

    // What the current layout call draws with.
    private var scale: CGFloat = 1, backing: CGFloat = 1, canvas = CGSize.zero

    private func show(_ text: CameraText, _ string: String?, _ color: PlazaColor, textScale: CGFloat = 1, at p: CGPoint, maxWidth: CGFloat? = nil) {
        text.show(string, color: color, scale: scale * textScale, backing: backing, maxWidth: maxWidth)
        Self.put(text.sprite, at: p, backing: backing, size: canvas)
    }

    private func pill(_ back: PlazaSprite, around text: CameraText, side s: CGFloat) {
        guard !text.sprite.isHidden else { back.isHidden = true; return }
        box(back, Self.frame(text.sprite).insetBy(dx: -0.3 * s, dy: -0.06 * s))
    }

    /// `rows`: each member's row on the course (a finished runner's is 0). `mine` is my own marker's member id.
    func layout(_ texts: PlazaRaceHUDTexts, view r: CGRect, side s: CGFloat, backing: CGFloat, size: CGSize, course: PlazaRaceCourse,
                rows: [String: Int], mine: String) {
        self.backing = backing
        canvas = size
        scale = backing * s / 32
        let white = PlazaColor(hex: 0xFFFFFF), gold = PlazaColor(hex: 0xFFE14D)
        let allTexts = [top, rank, center, sub, hint, barFinish, barStart, bannerName, bannerTail]

        if let board = texts.board {
            for sprite in [topPill, rankPill, hintPill, barPill, track] + ticks + markers.values.map(\.sprite) { sprite.isHidden = true }
            for text in allTexts { text.show(nil, color: white, scale: scale, backing: backing) }
            markerFrames = [:]
            barFrame = .zero
            box(dim, CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
            let entries = [board.head] + board.lines + (board.foot.map { [$0] } ?? [])
            let step = 0.95 * s, maxWidth = r.width - s
            let first = r.midY + step * CGFloat(entries.count - 1) / 2
            for (i, text) in boardTexts.enumerated() {
                guard i < entries.count else { text.show(nil, color: white, scale: scale, backing: backing); continue }
                let isFoot = board.foot != nil && i == entries.count - 1
                show(text, entries[i], i == 0 ? gold : (isFoot ? PlazaColor(hex: 0xC8D0DC) : white),
                     at: CGPoint(x: r.midX, y: first - step * CGFloat(i)), maxWidth: maxWidth)
            }
            return
        }
        dim.isHidden = true
        for text in boardTexts { text.show(nil, color: white, scale: scale, backing: backing) }

        show(top, texts.top, white, at: CGPoint(x: r.midX, y: r.maxY - 0.7 * s))
        pill(topPill, around: top, side: s)
        // The right pill's right edge stands 0.25 tile inside the view.
        rank.show(texts.rank, color: white, scale: scale, backing: backing)
        show(rank, texts.rank, white, at: CGPoint(x: r.maxX - 0.55 * s - rank.sprite.size.width / 2, y: r.maxY - 0.7 * s))
        pill(rankPill, around: rank, side: s)
        let finished = texts.sub != nil
        show(center, texts.center, finished ? white : gold, textScale: finished ? 2 : 3, at: CGPoint(x: r.midX, y: finished ? r.midY + 1.9 * s : r.midY))
        show(sub, texts.sub, white, at: CGPoint(x: r.midX, y: r.midY + 0.5 * s))
        show(hint, texts.hint, white, at: CGPoint(x: r.midX, y: r.minY + 0.7 * s), maxWidth: r.width - 4.2 * s)   // never reaches the bar: its edge 1.75 tiles in, the pill 0.3 more
        pill(hintPill, around: hint, side: s)
        layoutBanner(texts.banner, view: r, side: s)
        layoutBar(view: r, side: s, course: course, rows: rows, mine: mine)
    }

    /// Under the top pill: the name in its colour, then the white tail, side by side and centred; wider than the view minus the bar, both shrink.
    private func layoutBanner(_ banner: PlazaRaceBanner?, view r: CGRect, side s: CGFloat) {
        let white = PlazaColor(hex: 0xFFFFFF)
        let y = r.maxY - 1.9 * s
        switch banner {
        case nil:
            bannerName.show(nil, color: white, scale: scale, backing: backing)
            bannerTail.show(nil, color: white, scale: scale, backing: backing)
        case .nobody?:
            bannerTail.show(nil, color: white, scale: scale, backing: backing)
            show(bannerName, L(.ko).plazaRaceNobodyLeft, white, at: CGPoint(x: r.midX, y: y), maxWidth: r.width - 4.2 * s)
        case .used(let name, let color, let item)?:
            let l = L(.ko), limit = r.width - 4.2 * s
            bannerName.show(name, color: color, scale: scale, backing: backing)
            bannerTail.show(l.plazaRaceBannerTail(l.plazaRaceItemName(item)), color: white, scale: scale, backing: backing)
            let natural = bannerName.sprite.size.width + bannerTail.sprite.size.width
            let k = natural > limit && natural > 0 ? limit / natural : 1
            let nameW = bannerName.sprite.size.width * k, tailW = bannerTail.sprite.size.width * k
            let left = r.midX - (nameW + tailW) / 2
            show(bannerName, name, color, at: CGPoint(x: left + nameW / 2, y: y), maxWidth: nameW)
            show(bannerTail, l.plazaRaceBannerTail(l.plazaRaceItemName(item)), white, at: CGPoint(x: left + nameW + tailW / 2, y: y), maxWidth: tailW)
        }
    }

    /// The bar stands in the left forest margin: 도착 at its top, 출발 at its bottom, the track and its ticks between. A runner's marker
    /// stands at its row's share of the way from the start; markers on the same row stand side by side, in member order.
    private func layoutBar(view r: CGRect, side s: CGFloat, course: PlazaRaceCourse, rows: [String: Int], mine: String) {
        let width = 1.5 * s, cx = r.minX + s
        let top = r.maxY - 0.4 * s, bottom = r.minY + 0.4 * s
        barFrame = CGRect(x: cx - width / 2, y: bottom, width: width, height: top - bottom)
        box(barPill, barFrame)
        let white = PlazaColor(hex: 0xFFFFFF)
        barFinish.show(L(.ko).plazaRaceBarFinish, color: white, scale: scale, backing: backing, maxWidth: width - 0.1 * s)
        barStart.show(L(.ko).plazaRaceBarStart, color: white, scale: scale, backing: backing, maxWidth: width - 0.1 * s)
        Self.put(barFinish.sprite, at: CGPoint(x: cx, y: top - 0.1 * s - barFinish.sprite.size.height / 2), backing: backing, size: canvas)
        Self.put(barStart.sprite, at: CGPoint(x: cx, y: bottom + 0.1 * s + barStart.sprite.size.height / 2), backing: backing, size: canvas)
        let trackTop = top - 0.45 * s - barFinish.sprite.size.height, trackBottom = bottom + 0.45 * s + barStart.sprite.size.height
        func y(_ row: Int) -> CGFloat {
            trackBottom + min(max(CGFloat(course.startRow - row) / CGFloat(max(course.startRow, 1)), 0), 1) * (trackTop - trackBottom)
        }
        let line = max(0.08 * s, 1 / backing)
        box(track, CGRect(x: cx - line / 2, y: trackBottom, width: line, height: trackTop - trackBottom))
        let tickRows = [course.startRow] + course.flagBands.map { ($0.lowerBound + $0.upperBound) / 2 } + [0]
        for (tick, row) in zip(ticks, tickRows) { box(tick, CGRect(x: cx - 0.25 * s, y: y(row) - line / 2, width: 0.5 * s, height: line)) }

        let side = Self.markerSide * s
        var frames: [String: CGRect] = [:]
        let groups = Dictionary(grouping: markers.keys.sorted(), by: { rows[$0] ?? course.startRow })
        for (row, ids) in groups {
            let span = width - side - 0.1 * s
            let step = ids.count > 1 ? min(0.3 * s, span / CGFloat(ids.count - 1)) : 0
            for (k, id) in ids.enumerated() {
                let middle = CGPoint(x: cx + (CGFloat(k) - CGFloat(ids.count - 1) / 2) * step, y: y(row))
                frames[id] = CGRect(x: middle.x - side / 2, y: middle.y - side / 2, width: side, height: side)
            }
        }
        for (id, marker) in markers {
            guard let frame = frames[id] else { continue }
            let sprite = marker.sprite
            sprite.texture = marker.front
            var drawn = frame
            if let image = marker.front?.image, image.width > 0, image.height > 0 {
                let fit = side / CGFloat(max(image.width, image.height))
                drawn = CGRect(x: frame.midX - CGFloat(image.width) * fit / 2, y: frame.midY - CGFloat(image.height) * fit / 2,
                               width: CGFloat(image.width) * fit, height: CGFloat(image.height) * fit)
            }
            box(sprite, drawn)
            sprite.zPosition = Self.markerZ + (id == mine ? 1 : 0)
        }
        markerFrames = frames
    }
}
