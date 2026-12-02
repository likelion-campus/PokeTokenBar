import Foundation

/// The plate in the middle of a table: the game's name over a countdown or a result, as big as its content.
@MainActor enum PlazaTablePlate {
    static let gold = PlazaColor(hex: 0xFFD76A)

    enum Content: Equatable { case countdown(Int, note: String), result([String]) }

    /// What `lay` works out before anything is drawn.
    struct Laid: Equatable {
        struct Row: Equatable {
            var piece: String
            var color: PlazaColor
            var magnify: CGFloat
            var group: Int
            var body: Bool
            /// The piece's width in its font, before the magnify.
            var width: CGFloat
            /// The row's box inside the plate (top-left origin).
            var frame: CGRect
        }
        /// The plate in the area's coordinates; `.zero` while there is nothing to show.
        var plate: CGRect
        var pad: CGFloat
        var head: String
        var headBody: Bool
        var headWidth: CGFloat
        var headHeight: CGFloat
        var rows: [Row]
        /// What each group of rows says whole, for VoiceOver.
        var groupTexts: [String]
        var groups: [Int]
        var isResult: Bool
        var key: String
        var u: CGFloat
        var scale: CGFloat
        var isEmpty: Bool { rows.isEmpty }
        var innerWidth: CGFloat { plate.width - 2 * pad }
    }

    static func lay(head name: String, _ content: Content, in area: CGRect, u: CGFloat, scale: CGFloat, text s: PlazaTableText) -> Laid {
        let platePad = max(4, (0.9 * u).rounded()), inner = area.width - 2 * platePad
        // The head is the game's name, in the body font when it fits and the small one when it does not; it is never shortened here.
        let headBody = s.line(name, s.body).width <= inner
        let headFont = headBody ? s.body : s.small
        let headMetrics = headBody ? s.mb : s.ms
        let headH = (headMetrics.ascender - headMetrics.descender).rounded()
        let head = s.fit(name, width: inner, headFont)
        let textTop = platePad + headH + 3, room = area.height - platePad - textTop

        struct Row { var piece: String, line: PlazaTextLine, color: PlazaColor, magnify: CGFloat, group: Int, body: Bool }
        func rowHeight(_ r: Row) -> CGFloat { r.magnify > 1 ? s.lineB * r.magnify : (r.body ? s.lineB : s.lineS) }
        func wrapped(_ text: String, _ color: PlazaColor, group: Int, body: Bool) -> [Row] {
            let font = body ? s.body : s.small
            return PlazaTableArt.wordLines(text, width: inner) { s.line($0, font).width }.map { piece in
                let f = s.fit(piece, width: inner, font)
                return Row(piece: f.text, line: f.line, color: color, magnify: 1, group: group, body: body)
            }
        }
        var groups: [[Row]] = []
        var groupTexts: [String] = []
        var isResult = false
        func total() -> CGFloat { groups.flatMap { $0 }.map(rowHeight).reduce(0, +) }
        func build(body: Bool) {
            switch content {
            case .countdown(let n, let noteText):
                let note = wrapped(noteText, .white, group: 1, body: body)
                let digit = s.line("\(n)", s.body)
                let others = note.map(rowHeight).reduce(0, +)
                let k = [CGFloat(3), 2].first { others + s.lineB * $0 <= room && digit.width * $0 <= inner } ?? 1
                groups = [[Row(piece: "\(n)", line: digit, color: gold, magnify: k, group: 0, body: true)], note]
                groupTexts = ["\(n)", noteText]
            case .result(let lines):
                isResult = true
                groups = lines.enumerated().map { wrapped($1, $0 == 0 ? gold : .white, group: $0, body: body) }
                groupTexts = lines
            }
        }
        build(body: true)
        if total() > room { build(body: false) }   // the body font where it fits, else the small one
        func snap(_ v: CGFloat) -> CGFloat { (v * scale).rounded() / scale }
        guard !groups.isEmpty else {
            return Laid(plate: .zero, pad: platePad, head: head.text, headBody: headBody, headWidth: head.line.width, headHeight: headH,
                        rows: [], groupTexts: [], groups: [], isResult: isResult, key: "", u: u, scale: scale)
        }
        // Too little room: a result sheds from the bottom of its middle (the removed line, then the ranks), then its headline; its close hint never.
        while total() > room, groups.count > 1 {
            if isResult, groups.count > 2 {
                groups.remove(at: groups.count - 2)
                groupTexts.remove(at: groupTexts.count - 2)
            } else if isResult {
                groups.remove(at: 0)
                groupTexts.remove(at: 0)
            } else {
                groups.removeLast()
                groupTexts.removeLast()
            }
        }
        let rows = groups.flatMap { $0 }
        // The plate is as big as its content (never bigger than the middle's room), centred in it.
        let contentW = min(area.width, max(head.line.width, rows.map { $0.line.width * $0.magnify }.max() ?? 0) + 2 * platePad)
        let contentH = min(area.height, textTop + total() + platePad)
        let plate = CGRect(x: snap(area.midX - contentW / 2), y: snap(area.midY - contentH / 2), width: ceil(contentW * scale) / scale, height: ceil(contentH * scale) / scale)
        let innerW = plate.width - 2 * platePad
        var laidRows: [Laid.Row] = []
        var y = textTop
        for r in rows {
            let frame = CGRect(x: platePad + (innerW - r.line.width * r.magnify) / 2, y: y, width: r.line.width * r.magnify, height: rowHeight(r))
            laidRows.append(Laid.Row(piece: r.piece, color: r.color, magnify: r.magnify, group: r.group, body: r.body, width: r.line.width, frame: frame))
            y += rowHeight(r)
        }
        let key = "plate \(name) \(head.text) \(rows.map(\.piece)) \(rows.map(\.magnify)) \(rows.map(\.body)) \(isResult)"
        return Laid(plate: plate, pad: platePad, head: head.text, headBody: headBody, headWidth: head.line.width, headHeight: headH,
                    rows: laidRows, groupTexts: groupTexts, groups: groups.map { $0.first?.group ?? 0 }, isResult: isResult, key: key, u: u, scale: scale)
    }

    /// Draws the plate into `ink`, a picture of `laid.plate`'s size.
    static func draw(_ laid: Laid, on ink: PlazaTableInk, text s: PlazaTableText) {
        let u = laid.u, scale = laid.scale
        let plate = laid.plate, platePad = laid.pad, innerW = laid.innerWidth
        ink.canvas.setShadow(PlazaShadow(offset: CGSize(width: 0, height: -0.6 * u * scale), blur: 1.6 * u * scale, color: PlazaColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.45)))
        ink.fill(CGRect(origin: .zero, size: plate.size).insetBy(dx: 0.6 * u, dy: 0.6 * u), PlazaColor(srgbRed: 41 / 255, green: 88 / 255, blue: 104 / 255, alpha: 0.94), radius: 1.2 * u)
        ink.canvas.setShadow(nil)
        let headLine = s.line(laid.head, laid.headBody ? s.body : s.small)
        ink.text(headLine, laid.headBody ? s.mb : s.ms, x: platePad + (innerW - laid.headWidth) / 2, y: platePad, color: PlazaColor(hex: 0xF8F8F0))
        for row in laid.rows {
            ink.text(s.line(row.piece, row.body ? s.body : s.small), row.magnify > 1 || row.body ? s.mb : s.ms, x: row.frame.minX, y: row.frame.minY, color: row.color, magnify: row.magnify)
        }
    }
}
