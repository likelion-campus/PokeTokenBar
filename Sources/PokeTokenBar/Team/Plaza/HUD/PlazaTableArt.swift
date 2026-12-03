import Foundation

/// Drawing both table games share: the felt, a name cut to fit, a picture fitted into a box, outlined text.
@MainActor enum PlazaTableArt {
    /// The felt and its wood rim, flat concentric ellipses with a shadow (the canvas has no gradients). `felt` is the felt's box in the image.
    static func drawTable(on canvas: any PlazaCanvas, felt: CGRect, size: CGSize, u: CGFloat, scale: CGFloat) {
        let rim = felt.insetBy(dx: -1.4 * u, dy: -1.4 * u)
        canvas.setShadow(PlazaShadow(offset: CGSize(width: 0, height: -1.5 * u * scale), blur: 3 * u * scale, color: PlazaColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.55)))
        canvas.setFillColor(PlazaColor(hex: 0x4F331D))
        canvas.fillEllipse(in: canvasRect(rim, size))
        canvas.setShadow(nil)
        canvas.setFillColor(PlazaColor(hex: 0x7A5232))
        canvas.fillEllipse(in: canvasRect(felt.insetBy(dx: -1.1 * u, dy: -1.1 * u), size))
        for (k, hex) in [(0.0, 0x1B4A31), (0.22, 0x23603F), (0.55, 0x2F7A55)] as [(CGFloat, UInt32)] {
            canvas.setFillColor(PlazaColor(hex: hex))
            canvas.fillEllipse(in: canvasRect(felt.insetBy(dx: felt.width * k / 2, dy: felt.height * k / 2), size))
        }
    }

    /// `s` broken at spaces only, greedy by `width` of each candidate line; a word wider than a line breaks between its characters. The
    /// engines' own `wrappedLines` also break between a digit and the Korean after it ("5 / 개면"), which the plate must not do.
    static func wordLines(_ s: String, width: CGFloat, measure: (String) -> CGFloat) -> [String] {
        var lines: [String] = [], current = ""
        for word in s.split(separator: " ", omittingEmptySubsequences: true).map(String.init) {
            let joined = current.isEmpty ? word : current + " " + word
            if measure(joined) <= width { current = joined; continue }
            if !current.isEmpty { lines.append(current); current = "" }
            var rest = word[...]
            while measure(String(rest)) > width, rest.count > 1 {
                var cut = rest.startIndex
                for i in rest.indices.dropFirst() where measure(String(rest[..<rest.index(after: i)])) <= width { cut = rest.index(after: i) }
                if cut == rest.startIndex { cut = rest.index(after: rest.startIndex) }
                lines.append(String(rest[..<cut]))
                rest = rest[cut...]
            }
            current = String(rest)
        }
        if !current.isEmpty { lines.append(current) }
        return lines.isEmpty ? [""] : lines
    }

    private static func canvasRect(_ r: CGRect, _ size: CGSize) -> CGRect { CGRect(x: r.minX, y: size.height - r.maxY, width: r.width, height: r.height) }

    /// `name` cut with "…" so that it is at most `width` wide; its drawn text and width.
    static func fitName(_ name: String, width: CGFloat, text: any PlazaTextEngine, font: PlazaFont) -> (text: String, line: PlazaTextLine) {
        let whole = text.line(name, font: font)
        if whole.width <= width { return (name, whole) }
        let chars = Array(name)
        var lo = 0, hi = chars.count
        while lo < hi {   // the longest prefix that still fits with the ellipsis
            let mid = (lo + hi + 1) / 2
            if text.line(String(chars[..<mid]) + "…", font: font).width <= width { lo = mid } else { hi = mid - 1 }
        }
        let cut = String(chars[..<lo]) + "…"
        return (cut, text.line(cut, font: font))
    }

    /// A picture fitted into `box` (canvas coordinates) without distortion; nearest sampling where it is enlarged.
    static func drawFitted(_ image: PlazaImage, in box: CGRect, on canvas: any PlazaCanvas, scale: CGFloat) {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        guard w > 0, h > 0 else { return }
        let k = min(box.width / w, box.height / h)
        let target = CGRect(x: box.midX - w * k / 2, y: box.midY - h * k / 2, width: w * k, height: h * k)
        canvas.saveState()
        if k * scale >= 1 { canvas.setInterpolationNone() }
        canvas.draw(image, in: target)
        canvas.restoreState()
    }

    static func drawText(_ line: PlazaTextLine, at p: CGPoint, color: PlazaColor, outline: Bool, on canvas: any PlazaCanvas) {
        if outline {
            canvas.setFillColor(PlazaColor(hex: 0x16242B))
            for (dx, dy) in [(-1, 0), (1, 0), (0, -1), (0, 1)] as [(CGFloat, CGFloat)] { canvas.draw(line, at: CGPoint(x: p.x + dx, y: p.y + dy)) }
        }
        canvas.setFillColor(color)
        canvas.draw(line, at: p)
    }
}

/// Drawn pictures by key, kept while renders keep asking for them: a render calls `begin()`, asks for its pictures, and calls `end()`, which
/// drops every picture that render did not ask for.
@MainActor final class PlazaPanelPictures {
    private var cache: [String: PlazaImage] = [:]
    private var used: Set<String> = []

    func begin() { used = [] }
    func end() { cache = cache.filter { used.contains($0.key) } }

    /// The picture for `key`, drawn into a canvas of `size` points the first time and kept while renders keep asking for it.
    func picture(_ key: String, size: CGSize, scale: CGFloat, graphics: any PlazaGraphics, _ draw: (any PlazaCanvas) -> Void) -> PlazaImage? {
        used.insert(key)
        if let image = cache[key] { return image }
        guard let image = PlazaPanelSpace(content: size, room: 0).image(scale: scale, graphics: graphics, draw) else { return nil }
        cache[key] = image
        return image
    }
}

/// Drawing in top-left coordinates into a canvas of `size` (the canvas's own origin is at the bottom).
@MainActor struct PlazaTableInk {
    let canvas: any PlazaCanvas
    let size: CGSize

    func flip(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: size.height - r.maxY, width: r.width, height: r.height) }
    func fill(_ r: CGRect, _ color: PlazaColor, radius: CGFloat = 0) {
        canvas.setFillColor(color)
        if radius > 0 { canvas.fillRoundedRect(flip(r), radius: radius) } else { canvas.fill(flip(r)) }
    }
    func stroke(_ r: CGRect, _ color: PlazaColor, radius: CGFloat, width: CGFloat) {
        canvas.setStrokeColor(color)
        canvas.strokeRoundedRect(flip(r), radius: radius, lineWidth: width)
    }
    func ellipse(_ r: CGRect, _ color: PlazaColor) {
        canvas.setFillColor(color)
        canvas.fillEllipse(in: flip(r))
    }
    /// A line whose box has its top-left corner at (`x`, `y`), `magnify` times as big (a pixel font, so no smoothing).
    func text(_ line: PlazaTextLine, _ m: PlazaFontMetrics, x: CGFloat, y: CGFloat, color: PlazaColor, outline: Bool = false, magnify: CGFloat = 1) {
        let lineH = (m.ascender - m.descender).rounded()
        canvas.saveState()
        canvas.translate(x: x, y: size.height - y - lineH * magnify)
        if magnify != 1 {
            canvas.scale(x: magnify, y: magnify)
            canvas.setShouldAntialias(false)
            canvas.setShouldSmoothFonts(false)
        }
        PlazaTableArt.drawText(line, at: CGPoint(x: 0, y: -m.descender), color: color, outline: outline, on: canvas)
        canvas.restoreState()
    }
}

/// The text half of a table panel's scene: the two fonts, their metrics and the measuring helpers.
@MainActor struct PlazaTableText {
    let engine: any PlazaTextEngine
    let small = PlazaFont.plaza(.small), body = PlazaFont.plaza(.body)
    let ms: PlazaFontMetrics, mb: PlazaFontMetrics
    let lineS: CGFloat, lineB: CGFloat

    init(_ text: any PlazaTextEngine) {
        engine = text
        ms = text.metrics(small)
        mb = text.metrics(body)
        lineS = (ms.ascender - ms.descender).rounded()
        lineB = (mb.ascender - mb.descender).rounded()
    }

    func line(_ s: String, _ font: PlazaFont) -> PlazaTextLine { engine.line(s, font: font) }
    func words(_ s: String, width: CGFloat) -> [String] { PlazaTableArt.wordLines(s, width: width) { engine.line($0, font: small).width } }
    func fit(_ s: String, width: CGFloat, _ font: PlazaFont? = nil) -> (text: String, line: PlazaTextLine) {
        PlazaTableArt.fitName(s, width: max(0, width), text: engine, font: font ?? small)
    }
}

/// What the turn bar shows; nil: no running turn. One segment per second left, red (with the seconds as a number) from `lowSegments` lit.
struct PlazaTableBar: Equatable {
    static let segments = 15, lowSegments = 5
    /// Segments lit from the left, 0...`segments`; the rest are dark.
    var lit: Int
    /// `lit <= lowSegments`: red, with `lit` written as the seconds left.
    var low: Bool

    /// One segment per second left, rounded up: a turn with 14.01 s left still shows all 15.
    static func make(left: TimeInterval?) -> PlazaTableBar? {
        guard let left else { return nil }
        let lit = min(max(Int(left.rounded(.up)), 0), segments)
        return PlazaTableBar(lit: lit, low: lit <= lowSegments)
    }

    /// The segments in `ink`, whose height is the strip's.
    @MainActor func draw(on ink: PlazaTableInk, segment: CGSize, gap: CGFloat) {
        for i in 0..<Self.segments {
            let r = CGRect(x: CGFloat(i) * (segment.width + gap), y: (ink.size.height - segment.height) / 2, width: segment.width, height: segment.height)
            ink.fill(r, i < lit ? (low ? PlazaColor(hex: 0xFF6B57) : PlazaColor(hex: 0xF8F8F0)) : PlazaColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.35), radius: 1)
        }
    }
}
