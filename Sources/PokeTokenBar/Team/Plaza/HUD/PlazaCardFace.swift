import Foundation

/// The face of a numbered card both table games draw: a colour band top and bottom, the number and, when there is one, a picture and its name.
@MainActor enum PlazaCardFace {
    /// The air above the number, below it and below the picture, as a share of the number's height.
    nonisolated static let numberAir: CGFloat = 0.35

    /// hsl(140 - (n - lo) / (hi - lo) * 140, 62 %, 42 %) in whole sRGB bytes so every system draws the same one; `n` is clamped into the range.
    nonisolated static func bandColor(_ n: Int, in range: ClosedRange<Int>) -> PlazaColor {
        let lo = range.lowerBound, hi = range.upperBound
        let t = Double(min(max(n, lo), hi) - lo) / Double(hi - lo)
        let hue = (140 - t * 140) / 60, saturation = 0.62, lightness = 0.42
        let chroma = (1 - abs(2 * lightness - 1)) * saturation
        let x = chroma * (1 - abs(hue.truncatingRemainder(dividingBy: 2) - 1))
        let (r, g, b): (Double, Double, Double) = hue < 1 ? (chroma, x, 0) : hue < 2 ? (x, chroma, 0) : (0, chroma, x)
        let m = lightness - chroma / 2
        func byte(_ v: Double) -> UInt32 { UInt32(((v + m) * 255).rounded()) }
        return PlazaColor(hex: byte(r) << 16 | byte(g) << 8 | byte(b))
    }

    /// The geometry of one card in a picture `margin` larger than the card on every side: the same for every picture of this card size.
    struct Face: Equatable {
        /// Inside the border.
        var inner: CGRect
        var topBand: CGFloat
        var bottomBand: CGFloat
        /// Where the number is drawn (already magnified), in the picture's coordinates.
        var number: CGRect
        var magnify: CGFloat
        /// The card itself (white border included), in the picture's coordinates.
        var card: CGRect
    }

    static func face(_ n: Int, size: CGSize, margin: CGFloat, picture: Bool, name: Bool, text: PlazaTableText) -> Face {
        let r = CGRect(x: margin, y: margin, width: size.width, height: size.height)
        let border = max(1, (size.width * 0.04).rounded())
        let inner = r.insetBy(dx: border, dy: border)
        let topBand = max(4, (inner.height * 0.1).rounded()), bottomBand = name ? text.lineS + 2 : topBand
        let number = text.line("\(n)", text.body)
        let room = inner.height - topBand - bottomBand - 2
        // With the picture the number, the picture and the name band are evenly spaced: `air` above the number, below it and below the picture.
        var k: CGFloat = 1
        for candidate: CGFloat in [3, 2, 1] where number.width * candidate <= inner.width - 4
            && text.lineB * candidate * (1 + 3 * numberAir) <= (picture ? room * 0.5 : room) { k = candidate; break }
        let numberH = text.lineB * k
        let air = picture ? max(2, (numberH * numberAir).rounded()) : 0
        let numberY = picture ? inner.minY + topBand + air : inner.minY + topBand + 1 + (room - numberH) / 2
        let numberRect = CGRect(x: inner.midX - number.width * k / 2, y: numberY, width: number.width * k, height: numberH)
        return Face(inner: inner, topBand: topBand, bottomBand: bottomBand, number: numberRect, magnify: k, card: r)
    }

    /// Draws the card into `ink`, whose canvas is the card plus its margin. `widthScale` < 1 narrows it about its middle (a card turning over).
    static func draw(_ n: Int, _ face: Face, band: PlazaColor, picture: PlazaImage?, name: String?, widthScale: CGFloat,
                     u: CGFloat, scale: CGFloat, on ink: PlazaTableInk, text: PlazaTableText) {
        let r = face.card, inner = face.inner
        let border = max(1, (r.width * 0.04).rounded()), radius = r.width * 0.12
        let numberY = face.number.minY, numberH = face.number.height
        let air = picture == nil ? 0 : max(2, (numberH * numberAir).rounded())
        ink.canvas.saveState()
        ink.canvas.translate(x: ink.size.width / 2, y: 0)
        ink.canvas.scale(x: widthScale, y: 1)
        ink.canvas.translate(x: -ink.size.width / 2, y: 0)
        ink.canvas.setShadow(PlazaShadow(offset: CGSize(width: 0, height: -0.25 * u * scale), blur: 0.6 * u * scale, color: PlazaColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.45)))
        ink.fill(r, .white, radius: radius)
        ink.canvas.setShadow(nil)
        ink.fill(inner, PlazaColor(hex: 0xFBF8EF), radius: max(0, radius - border))
        ink.stroke(inner.insetBy(dx: 0.5, dy: 0.5), PlazaColor(hex: 0xD9D2BF), radius: max(0, radius - border), width: 1)
        ink.canvas.saveState()
        ink.canvas.clip(toRoundedRect: ink.flip(inner), radius: max(0, radius - border))
        ink.fill(CGRect(x: inner.minX, y: inner.minY, width: inner.width, height: face.topBand), band)
        ink.fill(CGRect(x: inner.minX, y: inner.maxY - face.bottomBand, width: inner.width, height: face.bottomBand), band)
        ink.canvas.restoreState()
        if let picture {
            let top = numberY + numberH + air, bottom = inner.maxY - face.bottomBand - air
            if bottom - top > 4 { PlazaTableArt.drawFitted(picture, in: ink.flip(CGRect(x: inner.minX + 1, y: top, width: inner.width - 2, height: bottom - top)), on: ink.canvas, scale: scale) }
        }
        ink.text(text.line("\(n)", text.body), text.mb, x: face.number.minX, y: numberY, color: PlazaColor(hex: 0x2A2A2A), magnify: face.magnify)
        if let name {
            let fitted = text.fit(name, width: inner.width - 2)
            ink.text(fitted.line, text.ms, x: inner.midX - fitted.line.width / 2, y: inner.maxY - face.bottomBand + (face.bottomBand - text.lineS) / 2, color: .white)
        }
        ink.canvas.restoreState()
    }
}
