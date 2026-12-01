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
