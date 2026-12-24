import Foundation
import Observation

/// What the drawing quiz panel shows right now; the controller derives it on every game step.
struct PlazaDrawBoard: Equatable {
    /// "그림 퀴즈 3/6 · 그리는 사람 민수"
    var head: String
    /// "⏱ 52"
    var time: String
    /// Text over an empty canvas (the word is being entered); nil shows the canvas.
    var cover: String?
    enum Foot: Equatable {
        /// The drawer's: the word and the colour and tool buttons.
        case tools(word: String)
        /// A guesser's (or a result's): plain lines.
        case lines([String])
    }
    var foot: Foot
    /// The canvas takes strokes and the tool buttons act.
    var canDraw: Bool
    /// The reveal's result across the finished drawing (the model's `kept` canvas): one line, wrapped to the canvas. The foot then holds the
    /// next-turn line and, only if the foot stays within two lines, the points line.
    var band: String? = nil
}

@MainActor @Observable final class PlazaDrawModel {
    /// nil hides the panel.
    var board: PlazaDrawBoard?
    var canvas = PlazaDrawCanvas()
    /// The finished drawing of the turn that just ended, shown under the board's band during the reveal; nil falls back to `canvas`.
    var kept: PlazaDrawCanvas?
    enum Tool: Equatable { case pen, eraser, fill }
    var tool: Tool = .pen
    /// 1...16: always a pen colour; the eraser draws paper whatever it is. The fill pours it.
    var color = 1
    /// One of `PlazaDrawCanvas.penWidths`.
    var penWidth = 3
    /// One of `PlazaDrawCanvas.eraserWidths`.
    var eraserWidth = 5
}

/// The drawing quiz's panel: a head line (turn, drawer, time), the canvas, and under it the drawer's tools or a guesser's lines. It sits under the
/// pills, as near the window's middle as the other panels allow: the chat log is never covered, and it slides sideways just enough to clear the
/// minimap, the clock and the shortcuts guide. The canvas is one image layer the hosts enlarge with nearest sampling; its cell is a whole number
/// of device pixels, so the picture is never uneven at 125 % or 150 %. A press on the canvas is captured like a scroller's track
/// (`scrollerContains` / `scrollerMouse`) and each point of the drag becomes a cell. A change of the canvas renders at most 30 times a second and
/// once more after the last change.
@MainActor final class PlazaDrawPanel: PlazaPanel {
    let id = PlazaPanelID.drawBoard
    var onChange: (() -> Void)?
    /// A stroke the user just drew on this machine, already applied to `model.canvas`: canvas points, colour, width.
    var onStroke: ((_ points: [Int], _ color: Int, _ width: Int) -> Void)?
    var onClear: (() -> Void)?
    /// A fill the user just made on this machine, already applied to `model.canvas` (called only when it changed a cell).
    var onFill: (() -> Void)?
    /// A stroke ended (the button came up, the board stopped taking strokes, or `cancelStroke`): what was held back can go out.
    /// The pen leaving the canvas does not call it (the held points go at the next flush or when the stroke ends).
    var onStrokeEnd: (() -> Void)?
    /// The panel was laid out with a cell under 2 points: it asks for room (called once per such layout, on the main actor's next turn).
    var onNeedsRoom: (() -> Void)?
    private let model: PlazaDrawModel
    /// The frames (window points) of the panels in `Self.neighbours` that are shown, for a window size and backing scale.
    private let neighbourFrames: (CGSize, CGFloat) -> [PlazaPanelID: CGRect]
    private var observer: PlazaChangeObserver?

    /// The panels whose frames the layout reads.
    static let neighbours: [PlazaPanelID] = [.pills, .gameCard, .chatLog, .minimap, .clock, .shortcuts, .backgroundToggle, .nameColorPicker]
    static let padding: CGFloat = 4, rowGap: CGFloat = 3, clear: CGFloat = 4, swatch: CGFloat = 16, swatchGap: CGFloat = 2
    static let buttonPadding = CGSize(width: 3, height: 2), buttonGap: CGFloat = 2
    /// The smallest cell: 2 device pixels. Before it asks for room the panel wants 2 points (a cell of 2 pixels at 2x would make a 96-point canvas).
    static let minCell = 2
    static func roomyCell(scale: CGFloat) -> Int { max(minCell, Int((2 * scale).rounded(.up))) }
    static let minInterval = Duration.milliseconds(33)
    private static let gold = PlazaPanelStyle.countdown.stroke
    private static let line = PlazaPanelStyle.banner.stroke
    private static let ink = PlazaColor(hex: 0x2B2233)

    init(model: PlazaDrawModel, neighbours: @escaping (CGSize, CGFloat) -> [PlazaPanelID: CGRect]) {
        self.model = model
        neighbourFrames = neighbours
        observer = PlazaChangeObserver(track: { _ = model.board; _ = model.canvas; _ = model.kept; _ = model.tool; _ = model.color; _ = model.penWidth; _ = model.eraserWidth },
                                       changed: { [weak self] in self?.modelChanged() })
    }

    // MARK: change reports

    private struct Look: Equatable { let board: PlazaDrawBoard?, tool: PlazaDrawModel.Tool, color: Int, penWidth: Int, eraserWidth: Int }
    private var look: Look { Look(board: model.board, tool: model.tool, color: model.color, penWidth: model.penWidth, eraserWidth: model.eraserWidth) }
    private var reported: Look?
    private var lastReport: ContinuousClock.Instant?
    private var trailing: Task<Void, Never>?

    private func modelChanged() {
        let now = look
        // A stroke does not outlive the board, the right to draw or the canvas's cover.
        if now.board?.canDraw != true || now.board?.cover != nil { endStroke() }
        if now != reported {   // a tool or the board: shown at once
            reported = now
            report()
            return
        }
        // only the canvas: at most 30 times a second, and once more when the burst ends
        let clock = ContinuousClock()
        if let last = lastReport, clock.now - last < Self.minInterval {
            guard trailing == nil else { return }
            let wait = Self.minInterval - (clock.now - last)
            trailing = Task { @MainActor [weak self] in
                try? await Task.sleep(for: wait)
                self?.report()
            }
            return
        }
        report()
    }

    private func report() {
        trailing = nil
        lastReport = ContinuousClock().now
        onChange?()
    }

    // MARK: place

    let anchor = PlazaPanelAnchor.topLeading
    let offset = CGPoint.zero

    func offset(in viewport: CGSize, scale: CGFloat, text: any PlazaTextEngine) -> CGPoint { layout(in: viewport, scale: scale, text: text).origin }

    var isVisible: Bool { model.board != nil }

    func didAppear() { endStroke() }

    // MARK: layout

    struct Button {
        let hit: PlazaPanelHit
        let label: String
        let line: PlazaTextLine
        let frame: CGRect
        let selected: Bool
        /// Drawn at the disabled alpha and does nothing (a size button while the fill tool is chosen).
        let dimmed: Bool
    }

    struct Placed {
        let scale: CGFloat
        /// The canvas cell, in device pixels.
        let cell: Int
        /// The panel's top-left corner in the window, in points.
        let origin: CGPoint
        let size: CGSize
        /// False when even the smallest cell does not fit: the panel sits under the pills in the middle and covers what it must.
        let fits: Bool
        /// The cell is at least 2 points: nothing needs to make room. False asks the controller for room (`onNeedsRoom`).
        let isRoomy: Bool
        let head: (line: PlazaTextLine, frame: CGRect)
        let time: (line: PlazaTextLine, frame: CGRect)
        let canvas: CGRect
        let cover: [(line: PlazaTextLine, text: String, frame: CGRect)]
        let word: (line: PlazaTextLine, text: String, frame: CGRect)?
        let swatches: [(index: Int, frame: CGRect)]
        let buttons: [Button]
        let lines: [(line: PlazaTextLine, text: String, frame: CGRect)]
        /// The reveal's band across the canvas: its frame and its lines.
        let band: (frame: CGRect, lines: [(line: PlazaTextLine, frame: CGRect)])?
    }

    private struct Key: Equatable { let viewport: CGSize, scale: CGFloat, board: PlazaDrawBoard?, tool: PlazaDrawModel.Tool, color: Int, penWidth: Int, eraserWidth: Int, engine: String, around: [PlazaPanelID: CGRect] }
    private var laidOut: (key: Key, placed: Placed)?
    /// The layout of the last `size` or `render`: what `hit` and `cell(at:)` read.
    private var placed: Placed? { laidOut?.placed }

    func layout(in viewport: CGSize, scale: CGFloat, text: any PlazaTextEngine) -> Placed {
        let around = neighbourFrames(viewport, scale)
        let key = Key(viewport: viewport, scale: scale, board: model.board, tool: model.tool, color: model.color,
                      penWidth: model.penWidth, eraserWidth: model.eraserWidth,
                      engine: String(describing: type(of: text)), around: around)
        if let laidOut, laidOut.key == key { return laidOut.placed }
        let made = build(viewport: viewport, scale: scale, text: text, around: around)
        laidOut = (key, made)
        if !made.isRoomy, model.board != nil { Task { @MainActor [weak self] in self?.onNeedsRoom?() } }
        return made
    }

    private func build(viewport: CGSize, scale: CGFloat, text: any PlazaTextEngine, around: [PlazaPanelID: CGRect]) -> Placed {
        let l = L(.ko)
        let font = PlazaFont.plaza(.body)
        let metrics = text.metrics(font)
        let lineH = (metrics.ascender - metrics.descender).rounded()
        let pad = Self.padding, gap = Self.rowGap, margin = PlazaRosterMetrics.margin, clear = Self.clear
        let board = model.board ?? PlazaDrawBoard(head: "", time: "", cover: nil, foot: .lines([]), canDraw: false)
        func width(_ line: PlazaTextLine) -> CGFloat { PlazaPanelStyle.pixelUp(line.width, scale: scale) }
        func centered(_ rowWidth: CGFloat, in inner: CGFloat) -> CGFloat { pad + PlazaPanelStyle.pixel((inner - rowWidth) / 2, scale: scale) }

        var head = text.line(board.head, font: font)
        let time = text.line(board.time, font: font)
        let buttonH = lineH + 2 * Self.buttonPadding.height

        struct B { let hit: PlazaPanelHit; let label: String; let line: PlazaTextLine; let selected: Bool; let dimmed: Bool }
        func b(_ action: String, _ index: Int?, _ label: String, selected: Bool = false, dimmed: Bool = false) -> B {
            B(hit: PlazaPanelHit(action: action, index: index), label: label, line: text.line(label, font: font), selected: selected, dimmed: dimmed)
        }
        let tool = model.tool
        let currentWidth = tool == .eraser ? model.eraserWidth : model.penWidth
        let currentWidths = tool == .eraser ? PlazaDrawCanvas.eraserWidths : PlazaDrawCanvas.penWidths
        let sizeLabels = [l.plazaDrawSizeSmall, l.plazaDrawSizeMedium, l.plazaDrawSizeLarge]
        let tools = [b("pen", nil, l.plazaDrawToolPen, selected: tool == .pen), b("erase", nil, l.plazaDrawToolEraser, selected: tool == .eraser),
                     b("fill", nil, l.plazaDrawToolFill, selected: tool == .fill)]
        let sizes = sizeLabels.indices.map { b("size", $0, sizeLabels[$0], selected: tool != .fill && currentWidths[$0] == currentWidth, dimmed: tool == .fill) }
        let clearButton = [b("clear", nil, l.plazaDrawToolClear)]
        func buttonWidth(_ x: B) -> CGFloat { PlazaPanelStyle.pixelUp(x.line.width, scale: scale) + 2 * Self.buttonPadding.width }
        func rowWidth(_ items: [B]) -> CGFloat { items.map(buttonWidth).reduce(0, +) + CGFloat(max(0, items.count - 1)) * Self.buttonGap }

        var word: (PlazaTextLine, String)?
        if case .tools(let w) = board.foot {
            let shown = "\(l.plazaDrawWord) \(w)"
            word = (text.line(shown, font: font), shown)
        }
        // A guesser's head line (a three-syllable drawer's name and the time) is never cut short.
        let headRef = width(text.line(l.plazaDrawHead(turn: 3, of: 6, drawer: l.plazaDrawNameSample), font: font)) + width(time) + 2 * clear
        let wordRef = width(text.line("\(l.plazaDrawWord) \(l.plazaDrawWordSample)", font: font))
        let colors = PlazaDraw.palette.count - 1, rows = colors / 2

        /// The board's texts break at spaces only (`PlazaTableArt.wordLines`): the engines' own `wrappedLines` also break between a
        /// number and the Korean after it ("… 20" and then "초" alone), which the stub engine of the tests does not do.
        func wordLines(_ s: String, _ width: CGFloat) -> [PlazaTextLine] {
            PlazaTableArt.wordLines(s, width: width) { text.line($0, font: font).width }.map { text.line($0, font: font) }
        }
        func footLines(_ inner: CGFloat) -> [(PlazaTextLine, String)] {
            guard case .lines(let strings) = board.foot else { return [] }
            var out: [(PlazaTextLine, String)] = []
            for (i, s) in strings.enumerated() {
                let ls = wordLines(s, inner).map { ($0, s) }
                // Under a band the foot stays within the two lines it had: a later line that would make it longer is left out.
                if board.band != nil, i > 0, out.count + ls.count > 2 { break }
                out += ls
            }
            return out
        }
        func canvasSize(_ n: Int) -> CGSize { CGSize(width: CGFloat(PlazaDrawCanvas.width * n) / scale, height: CGFloat(PlazaDrawCanvas.height * n) / scale) }
        /// The colour strip: two columns of eight beside the canvas, no taller than it.
        func swatchSide(_ n: Int) -> CGFloat {
            min(Self.swatch, ((canvasSize(n).height - CGFloat(rows - 1) * Self.swatchGap) * scale / CGFloat(rows)).rounded(.down) / scale)
        }
        func bodyWidth(_ n: Int) -> CGFloat { canvasSize(n).width + clear + 2 * swatchSide(n) + Self.swatchGap }
        /// The drawer's two foot rows: the word and the sizes, the tools and the clear button.
        let footRows = max(wordRef + 2 * clear + rowWidth(sizes), rowWidth(tools) + 2 * clear + rowWidth(clearButton))
        /// The drawer's panel holds the canvas with its colour strip; a guesser's has no strip and is as it was before the tools (the canvas, the
        /// drawer's foot rows and the head line, whichever is widest).
        func innerWidth(_ n: Int) -> CGFloat {
            word != nil ? max(bodyWidth(n), footRows) : max(canvasSize(n).width, footRows, headRef)
        }
        /// The drawer's: two rows of buttons. A guesser's: its hint lines only.
        func footHeight(_ inner: CGFloat) -> CGFloat {
            if word != nil { return 2 * buttonH + gap }
            // Under a band the foot is always two lines tall, whatever the texts: the panel is as big as the board of the empty canvas with the
            // result under it was, and does not change with the names.
            let n = board.band != nil ? 2 : footLines(inner).count
            return n == 0 ? 0 : CGFloat(n) * lineH + CGFloat(n - 1) * 2
        }
        func panelSize(_ n: Int) -> CGSize {
            let inner = innerWidth(n), foot = footHeight(inner)
            return CGSize(width: PlazaPanelStyle.pixelUp(2 * pad + inner, scale: scale),
                          height: PlazaPanelStyle.pixelUp(2 * pad + lineH + gap + canvasSize(n).height + (foot > 0 ? gap + foot : 0), scale: scale))
        }

        // Under the pills and the game card; as near the middle as the panels around allow. The chat log is never covered.
        let top = PlazaPanelStyle.pixelUp(max(margin, ([PlazaPanelID.pills, .gameCard].compactMap { around[$0]?.maxY }.max()).map { $0 + clear } ?? margin), scale: scale)
        let obstacles = [PlazaPanelID.chatLog, .minimap, .clock, .shortcuts, .backgroundToggle, .nameColorPicker].compactMap { around[$0] }
        func place(_ size: CGSize) -> (origin: CGPoint, fits: Bool) {
            let middle = PlazaPanelStyle.pixel((viewport.width - size.width) / 2, scale: scale)
            let low = margin, high = viewport.width - margin - size.width
            guard top + size.height <= viewport.height - margin, high >= low else { return (CGPoint(x: middle, y: top), false) }
            func free(_ x: CGFloat) -> Bool {
                !obstacles.contains { o in
                    x < o.maxX + clear - 0.001 && x + size.width > o.minX - clear + 0.001 && top < o.maxY + clear - 0.001 && top + size.height > o.minY - clear + 0.001
                }
            }
            // The middle, or flush against the side of a panel it would meet.
            var xs = [min(max(middle, low), high)]
            for o in obstacles {
                xs.append(((o.maxX + clear) * scale).rounded(.up) / scale)
                xs.append(((o.minX - clear - size.width) * scale).rounded(.down) / scale)
            }
            let best = xs.filter { $0 >= low - 0.001 && $0 <= high + 0.001 && free($0) }.min { abs($0 - middle) < abs($1 - middle) }
            return (CGPoint(x: best ?? middle, y: top), best != nil)
        }

        // The largest cell, in whole device pixels, whose panel fits: of at least 2 points if possible, else down to 2 pixels.
        var n = Self.minCell, fits = false, roomy = false
        let widest = max(Self.minCell, Int((viewport.width * scale).rounded(.down)) / PlazaDrawCanvas.width)
        search: for floor in [Self.roomyCell(scale: scale), Self.minCell] {
            var candidate = widest
            while candidate >= floor {
                if place(panelSize(candidate)).fits { (n, fits, roomy) = (candidate, true, floor == Self.roomyCell(scale: scale)); break search }
                candidate -= 1
            }
        }
        let size = panelSize(n)
        let at = place(size).origin
        let inner = innerWidth(n), canvasW = canvasSize(n)
        // A narrow canvas cuts the head short of the time.
        let headRoom = inner - width(time) - 2 * clear
        if width(head) > headRoom { head = text.truncated(head, width: max(0, headRoom), ellipsis: text.line("…", font: font)) ?? head }
        var y = pad
        let headFrame = CGRect(x: pad, y: y, width: width(head), height: lineH)
        let timeFrame = CGRect(x: pad + inner - width(time), y: y, width: width(time), height: lineH)
        y += lineH + gap
        // On whole device pixels in the window, so the cells are even.
        let canvasY = PlazaPanelStyle.pixel(at.y + y, scale: scale) - at.y
        let canvas = CGRect(x: PlazaPanelStyle.pixel(at.x + centered(word == nil ? canvasW.width : bodyWidth(n), in: inner), scale: scale) - at.x, y: canvasY, width: canvasW.width, height: canvasW.height)
        y = canvas.maxY + gap

        var cover: [(PlazaTextLine, String, CGRect)] = []
        if let text0 = board.cover {
            let lines = wordLines(text0, max(1, canvas.width - 2 * pad))
            let block = CGFloat(lines.count) * lineH
            var cy = canvas.minY + max(0, (canvas.height - block) / 2)
            for line in lines {
                let w = width(line)
                cover.append((line, text0, CGRect(x: canvas.minX + (canvas.width - w) / 2, y: cy, width: w, height: lineH)))
                cy += lineH
            }
        }

        var bandPlaced: (CGRect, [(PlazaTextLine, CGRect)])?
        if let text0 = board.band {
            // As many lines as the canvas holds (the longest nickname and word wrap to more in a small window): the rest ends in "…".
            let room = max(1, canvas.width - 2 * pad - 8), bandPad: CGFloat = 12
            let fitting = max(1, Int(((canvas.height - bandPad) / lineH).rounded(.down)))
            var strings = PlazaTableArt.wordLines(text0, width: room) { text.line($0, font: font).width }
            if strings.count > fitting {
                strings = Array(strings.prefix(fitting))
                strings[fitting - 1] += "…"
            }
            let lines = strings.map { s -> PlazaTextLine in
                let line = text.line(s, font: font)
                return text.truncated(line, width: room, ellipsis: text.line("…", font: font)) ?? line
            }
            let h = min(canvas.height, CGFloat(max(2, lines.count)) * lineH + bandPad)
            let frame = CGRect(x: canvas.minX, y: canvas.minY + PlazaPanelStyle.pixel((canvas.height - h) / 2, scale: scale), width: canvas.width, height: h)
            var cy = frame.minY + (h - CGFloat(lines.count) * lineH) / 2
            var placedLines: [(PlazaTextLine, CGRect)] = []
            for line in lines {
                let w = width(line)
                placedLines.append((line, CGRect(x: canvas.minX + PlazaPanelStyle.pixel((canvas.width - w) / 2, scale: scale), y: cy, width: w, height: lineH)))
                cy += lineH
            }
            bandPlaced = (frame, placedLines)
        }

        var wordPlaced: (PlazaTextLine, String, CGRect)?
        var swatches: [(Int, CGRect)] = []
        var buttons: [Button] = []
        var lines: [(PlazaTextLine, String, CGRect)] = []
        func lay(_ items: [B], x: CGFloat, y: CGFloat) {
            var bx = x
            for it in items {
                let w = buttonWidth(it)
                buttons.append(Button(hit: it.hit, label: it.label, line: it.line, frame: CGRect(x: bx, y: y, width: w, height: buttonH), selected: it.selected, dimmed: it.dimmed))
                bx += w + Self.buttonGap
            }
        }
        if let word {
            let side = swatchSide(n), sx = canvas.maxX + clear
            for i in 1...colors {
                let col = (i - 1) / rows, row = (i - 1) % rows
                swatches.append((i, CGRect(x: sx + CGFloat(col) * (side + Self.swatchGap), y: canvas.minY + CGFloat(row) * (side + Self.swatchGap), width: side, height: side)))
            }
            // Row 1: the word at the left (cut short of the sizes), the sizes at the right. Row 2: the tools at the left, the clear button at the right.
            var wordLine = word.0
            let wordRoom = inner - rowWidth(sizes) - 2 * clear
            if width(wordLine) > wordRoom { wordLine = text.truncated(wordLine, width: max(0, wordRoom), ellipsis: text.line("…", font: font)) ?? wordLine }
            wordPlaced = (wordLine, word.1, CGRect(x: pad, y: y + (buttonH - lineH) / 2, width: width(wordLine), height: lineH))
            lay(sizes, x: pad + inner - rowWidth(sizes), y: y)
            y += buttonH + gap
            lay(tools, x: pad, y: y)
            lay(clearButton, x: pad + inner - rowWidth(clearButton), y: y)
        } else {
            for (line, s) in footLines(inner) {
                let w = width(line)
                lines.append((line, s, CGRect(x: centered(w, in: inner), y: y, width: w, height: lineH)))
                y += lineH + 2
            }
        }
        return Placed(scale: scale, cell: n, origin: at, size: size, fits: fits, isRoomy: roomy, head: (head, headFrame), time: (time, timeFrame), canvas: canvas, cover: cover,
                      word: wordPlaced, swatches: swatches, buttons: buttons, lines: lines, band: bandPlaced)
    }

    func size(in viewport: CGSize, scale: CGFloat, text: any PlazaTextEngine) -> CGSize {
        guard model.board != nil else { return .zero }
        return layout(in: viewport, scale: scale, text: text).size
    }

    // MARK: drawing

    private var plate: (key: String, image: PlazaImage?) = ("", nil)

    func render(scale: CGFloat, viewport: CGSize, graphics: any PlazaGraphics) -> PlazaPanelDrawing {
        guard let board = model.board else { return PlazaPanelDrawing() }
        let text = graphics.text
        let p = layout(in: viewport, scale: scale, text: text)
        let font = PlazaFont.plaza(.body)
        let m = text.metrics(font)
        let space = PlazaPanelSpace(content: p.size, room: 0)
        let l = L(.ko)

        // The plate and everything on it but the canvas changes with the board and the tools only, not with every stroke.
        let key = "\(p.size) \(scale) \(String(describing: type(of: text))) \(board) \(model.tool) \(model.color) \(model.penWidth) \(model.eraserWidth) \(p.canvas) \(p.buttons.map(\.frame))"
        if plate.key != key {
            plate = (key, space.image(scale: scale, graphics: graphics) { canvas in
                let all = space.canvas(CGRect(origin: .zero, size: p.size))
                canvas.setFillColor(PlazaColor(hex: 0x1D4F55, alpha: 0.96))
                canvas.fillRoundedRect(all, radius: 8)
                canvas.setStrokeColor(Self.line)
                canvas.strokeRoundedRect(all.insetBy(dx: 1, dy: 1), radius: 7, lineWidth: 2)
                func draw(_ line: PlazaTextLine, in frame: CGRect, _ color: PlazaColor) {
                    canvas.setFillColor(color)
                    canvas.draw(line, at: space.canvas(CGPoint(x: frame.minX, y: frame.minY + m.ascender)))
                }
                draw(p.head.line, in: p.head.frame, Self.gold)
                draw(p.time.line, in: p.time.frame, .white)
                canvas.setFillColor(PlazaColor(hex: 0x0B2326))
                canvas.fill(space.canvas(p.canvas.insetBy(dx: -2, dy: -2)))
                if let w = p.word { draw(w.line, in: w.frame, .white) }
                for l in p.lines { draw(l.line, in: l.frame, .white) }
                canvas.saveState()
                if !board.canDraw { canvas.setAlpha(0.45) }
                for s in p.swatches {
                    let c = PlazaDraw.palette[s.index]
                    let r = space.canvas(s.frame)
                    if model.color == s.index, model.tool != .eraser {
                        canvas.setFillColor(.white)
                        canvas.fill(r.insetBy(dx: -2, dy: -2))
                    }
                    canvas.setFillColor(PlazaColor(hex: 0x0B2326))
                    canvas.fill(r.insetBy(dx: -1, dy: -1))
                    canvas.setFillColor(PlazaColor(srgbRed: Double(c.r) / 255, green: Double(c.g) / 255, blue: Double(c.b) / 255, alpha: 1))
                    canvas.fill(r)
                }
                for b in p.buttons {
                    canvas.saveState()
                    if b.dimmed { canvas.setAlpha(0.45) }
                    defer { canvas.restoreState() }
                    let r = space.canvas(b.frame)
                    canvas.setFillColor(b.selected ? PlazaColor(hex: 0x2D7F87) : PlazaColor(hex: 0x14393D))
                    canvas.fillRoundedRect(r, radius: 5)
                    canvas.setStrokeColor(b.selected ? Self.gold : Self.line)
                    canvas.strokeRoundedRect(r, radius: 5, lineWidth: b.selected ? 2 : 1)
                    draw(b.line, in: CGRect(x: b.frame.minX + (b.frame.width - b.line.width) / 2, y: b.frame.minY + Self.buttonPadding.height,
                                            width: b.line.width, height: b.frame.height), .white)
                }
                canvas.restoreState()
            })
        }
        var layers: [PlazaPanelLayer] = []
        if let image = plate.image { layers.append(.image(image, frame: CGRect(origin: .zero, size: p.size))) }
        var items = [PlazaAccessibilityItem(frame: p.head.frame, role: .staticText, label: board.head),
                     PlazaAccessibilityItem(frame: p.time.frame, role: .staticText, label: board.time)]
        if board.cover == nil {
            layers.append(.image(PlazaImage(bitmap: (board.band != nil ? model.kept ?? model.canvas : model.canvas).bitmap(palette: PlazaDraw.palette)), frame: p.canvas))
            if let band = p.band {
                if let image = PlazaPanelSpace(content: band.frame.size, room: 0).image(scale: scale, graphics: graphics, { canvas in
                    let all = CGRect(origin: .zero, size: band.frame.size)
                    canvas.setFillColor(PlazaColor(hex: 0x1D4F55, alpha: 0.96))
                    canvas.fillRoundedRect(all, radius: 8)
                    canvas.setStrokeColor(Self.line)
                    canvas.strokeRoundedRect(all.insetBy(dx: 1, dy: 1), radius: 7, lineWidth: 2)
                }) { layers.append(.image(image, frame: band.frame)) }
                for t in band.lines {
                    if let image = PlazaPanelSpace(content: t.frame.size, room: 0).image(scale: scale, graphics: graphics, { canvas in
                        canvas.setFillColor(.white)
                        canvas.draw(t.line, at: CGPoint(x: 0, y: t.frame.height - m.ascender))
                    }) { layers.append(.image(image, frame: t.frame)) }
                }
                items.append(PlazaAccessibilityItem(frame: band.frame, role: .staticText, label: board.band ?? ""))
            }
        } else {
            let paper = PlazaDraw.palette[0]
            layers.append(.color(PlazaColor(srgbRed: Double(paper.r) / 255, green: Double(paper.g) / 255, blue: Double(paper.b) / 255, alpha: 1), frame: p.canvas))
            for c in p.cover {
                if let image = PlazaPanelSpace(content: c.frame.size, room: 0).image(scale: scale, graphics: graphics, { canvas in
                    canvas.setFillColor(Self.ink)
                    canvas.draw(c.line, at: CGPoint(x: 0, y: c.frame.height - m.ascender))
                }) { layers.append(.image(image, frame: c.frame)) }
            }
            items.append(PlazaAccessibilityItem(frame: p.canvas, role: .staticText, label: board.cover ?? ""))
        }
        if let w = p.word { items.append(PlazaAccessibilityItem(frame: w.frame, role: .staticText, label: w.text)) }
        for s in p.swatches {
            items.append(PlazaAccessibilityItem(frame: s.frame, role: .button, label: l.plazaDrawColorName(s.index),
                                                action: PlazaPanelHit(action: "color", index: s.index), isEnabled: board.canDraw))
        }
        for b in p.buttons { items.append(PlazaAccessibilityItem(frame: b.frame, role: .button, label: b.label, action: b.hit, isEnabled: board.canDraw && !b.dimmed)) }
        for line in p.lines { items.append(PlazaAccessibilityItem(frame: line.frame, role: .staticText, label: line.text)) }
        return PlazaPanelDrawing(layers: layers, accessibility: items)
    }

    // MARK: input

    func hit(_ point: CGPoint) -> PlazaPanelHit? {
        guard let p = placed, CGRect(origin: .zero, size: p.size).contains(point) else { return nil }
        if let s = p.swatches.first(where: { $0.frame.insetBy(dx: -Self.swatchGap / 2, dy: -Self.rowGap / 2).contains(point) }) {
            return PlazaPanelHit(action: "color", index: s.index)
        }
        if let b = p.buttons.first(where: { $0.frame.contains(point) }) { return b.hit }
        if p.canvas.contains(point) { return PlazaPanelHit(action: "canvas", index: nil) }
        return PlazaPanelHit(action: "board", index: nil)
    }

    /// A click the HUD reported on this panel (`PlazaWindowController.panelClicked` passes every `.drawBoard` hit here). The tools act only while the
    /// board lets me draw.
    func clicked(_ hit: PlazaPanelHit) {
        guard model.board?.canDraw == true else { return }
        switch hit.action {
        case "color":
            guard let i = hit.index, (1..<PlazaDrawCanvas.colorCount).contains(i) else { return }
            model.color = i
            if model.tool == .eraser { model.tool = .pen }
        case "pen": model.tool = .pen
        case "erase": model.tool = .eraser
        case "fill": model.tool = .fill
        case "size":
            guard let i = hit.index, (0..<3).contains(i) else { return }
            switch model.tool {
            case .pen: model.penWidth = PlazaDrawCanvas.penWidths[i]
            case .eraser: model.eraserWidth = PlazaDrawCanvas.eraserWidths[i]
            case .fill: break
            }
        case "clear":
            model.canvas.clear()
            onClear?()
        default: break
        }
    }

    /// The cell under a panel point, nil outside the canvas.
    func cell(at point: CGPoint) -> (x: Int, y: Int)? {
        guard let p = placed, p.canvas.contains(point) else { return nil }
        // the cell is `p.cell` device pixels; the small bias keeps a point on a cell's edge from falling into the one before it
        let x = Int(((point.x - p.canvas.minX) * p.scale / CGFloat(p.cell) + 1e-6).rounded(.down))
        let y = Int(((point.y - p.canvas.minY) * p.scale / CGFloat(p.cell) + 1e-6).rounded(.down))
        guard (0..<PlazaDrawCanvas.width).contains(x), (0..<PlazaDrawCanvas.height).contains(y) else { return nil }
        return (x, y)
    }

    func scrollerContains(_ point: CGPoint) -> Bool {
        guard let board = model.board, board.canDraw, board.cover == nil, let p = placed else { return false }
        return p.canvas.contains(point)
    }

    /// The cell the pen is on while a stroke is under way, and whether the press that began it is still held (a drag with no press draws nothing).
    private var last: (x: Int, y: Int)?
    private var isPressed = false

    private func endStroke() {
        let wasUnderWay = isPressed || last != nil
        last = nil
        isPressed = false
        if wasUnderWay { onStrokeEnd?() }
    }

    /// Something else took the window (a menu, the board, photo mode) while the button was down: the stroke ends where it was, and the drags and the
    /// release that follow draw nothing. The next press draws again.
    func cancelStroke() { endStroke() }

    func scrollerMouse(_ phase: PlazaScrollerPhase, at point: CGPoint) {
        // Without the right to draw, or under a cover, nothing is drawn and no stroke goes on.
        guard let board = model.board, board.canDraw, board.cover == nil else { endStroke(); return }
        if model.tool == .fill {
            // A fill is one press: drags and the release draw nothing.
            if phase == .down, let c = cell(at: point), model.canvas.fill(x: c.x, y: c.y, color: model.color) { onFill?() }
            return
        }
        switch phase {
        case .down:
            isPressed = true
            last = nil
        case .drag:
            guard isPressed else { return }
        case .up:
            guard isPressed else { return }
        }
        extend(to: cell(at: point))
        if phase == .up { endStroke() }
    }

    /// One segment from the last cell (or a dot) to `cell`; outside the canvas ends the stroke.
    private func extend(to cell: (x: Int, y: Int)?) {
        guard let cell else { last = nil; return }
        if let last, last == cell { return }
        let points = last.map { [$0.x, $0.y, cell.x, cell.y] } ?? [cell.x, cell.y]
        last = cell
        let color: Int, width: Int
        switch model.tool {
        case .pen: (color, width) = (model.color, model.penWidth)
        case .eraser: (color, width) = (0, model.eraserWidth)
        case .fill: return
        }
        guard model.canvas.stroke(points: points, color: color, width: width) else { return }
        onStroke?(points, color, width)
    }
}
