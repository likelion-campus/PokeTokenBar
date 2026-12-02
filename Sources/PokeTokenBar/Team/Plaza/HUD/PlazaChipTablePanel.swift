import Foundation
import Observation

/// How the chip is drawn. `disc` is the drawn gold disc, the fallback; `item` is a Pokémon item picture by item name, which shows once it has
/// loaded (`PlazaChip.chipPicture`) and is the disc until then, and when it cannot be fetched.
enum PlazaChipArt: Equatable, Sendable { case disc, item(String) }

/// What the chip pass table shows; the controller derives it after every game step.
struct PlazaChipBoard: Equatable {
    struct Seat: Equatable {
        var id: String
        var name: String
        var nameColor: PlazaColor
        var mon: TeamMonSummary
        var chips: Int
        /// The cards this seat took.
        var cards: [Int]
        /// Cards minus chips, as the rules count them.
        var score: Int
        var state: State
        /// `away` is the controller's reading of the state's timeouts; the panel only draws what it is told.
        enum State: Equatable { case playing, away, left }
    }

    enum Center: Equatable {
        case countdown(Int)
        case playing(card: Int, pot: Int, deckLeft: Int, guide: String, event: String?)
        /// The headline first, then the ranks, then the removed-cards line when there is one, and last the close hint (never shed). A line is
        /// shed from the bottom of the middle when there is no room: the removed line first, then the ranks.
        case result(lines: [String])
    }

    /// My turn: the two buttons. The controller leaves `mine` nil until the turn has started, after the rest that follows a take: the buttons then
    /// never offer a choice on a card that is not shown yet (the panel also ignores clicks on them while its own take motion runs).
    struct Mine: Equatable {
        var canPass: Bool
        var pot: Int
        var scoreIfTaken: Int
    }

    /// The move that made this board, `step` being the game's step it came with.
    struct Last: Equatable {
        var seat: Int
        var take: Bool
        var chips: Int
        var step: Int
    }

    /// Index 0 is me, at the bottom, then clockwise in seat order.
    var seats: [Seat]
    var center: Center
    var turn: Int?
    var bar: PlazaChipTurnBar?
    var mine: Mine?
    var chatOpen: Bool
    var note: String?
    /// The motion animates once when `last.step == step` and the board before this one had step `step - 1`.
    var step: Int
    var last: Last?
}

@MainActor @Observable final class PlazaChipModel {
    /// nil hides the panel.
    var board: PlazaChipBoard?
    /// The picked item picture, once loaded (for `PlazaChipArt.item`).
    var chip: PlazaImage?
    /// The Korean species names by dex number, as they arrive.
    var names: [Int: String] = [:]
}

/// The chip pass table: a full-window overlay with a dark scrim, the felt table, in the middle the card (face (다): colour bands, the number, the
/// Pokémon of that dex number and its name), the deck, the pot and the turn bar, under them the guide with my two buttons, and around the table each
/// seat (sprite, name, chips, points) with a hand of number tiles; my chips and score sit in a block of my own. Everything is panel shapes and the
/// apps' own pictures; each part is a picture of its own, cached, so a render draws only what changed.
///
/// Motion (never under Reduce Motion): a pass flies a chip from the seat to the card over `PlazaChip.passAnimation`; a take slides the card and its
/// chips to the taker's hand over `takeAnimation`, then the next card unfolds over the rest of `restSeconds`. The clock runs only during such a
/// motion, only when the step grew by exactly one and the board says what moved; the bar, a bubble and the badge never run it.
///
/// Whose turn it is: that seat stands in a gold spotlight and its name sits on a gold plate. The spotlight breathes on a clock of its own
/// (`pulse`, one step each `PlazaChip.turnPulseBeat`), which runs only while a seat has the turn and never under Reduce Motion.
@MainActor final class PlazaChipTablePanel: PlazaPanel {
    let id = PlazaPanelID.chipTable
    let anchor = PlazaPanelAnchor.fill
    let offset = CGPoint.zero
    var onChange: (() -> Void)?

    private let model: PlazaChipModel
    private let chat: PlazaTableChatModel
    private let pictures: PlazaPictureCache
    private let art: PlazaChipArt
    private let reduceMotion: () -> Bool
    private let clock: PlazaAnimationClock
    /// The spotlight's clock, on the same timer source as `clock` (a test's hand-driven one stays hand-driven).
    let pulse: PlazaAnimationClock
    private var observer: PlazaChangeObserver?

    private static let gold = PlazaColor(hex: 0xFFD76A)
    private static let ink = PlazaColor(hex: 0x2A2A2A)
    private static let guideColor = PlazaColor(srgbRed: 41 / 255, green: 88 / 255, blue: 104 / 255, alpha: 0.95)

    init(model: PlazaChipModel, chat: PlazaTableChatModel, icons: any PlazaIconSource, art: PlazaChipArt = PlazaChip.art,
         reduceMotion: @escaping () -> Bool = { PlatformPlaza.reduceMotion() }, clock: PlazaAnimationClock = PlazaAnimationClock(interval: 1.0 / 30)) {
        self.model = model
        self.chat = chat
        self.art = art
        pictures = PlazaPictureCache(source: icons)
        self.reduceMotion = reduceMotion
        self.clock = clock
        pulse = clock.sibling(interval: PlazaChip.turnPulseBeat)
        observer = PlazaChangeObserver(track: { _ = model.board; _ = model.chip; _ = model.names; _ = chat.bubbles; _ = chat.missed; _ = chat.fieldOpen; _ = chat.logHeight; _ = chat.barHeight },
                                       changed: { [weak self] in self?.modelChanged() })
        pictures.onArrival = { [weak self] in self?.onChange?() }
        self.clock.onTick = { [weak self] in self?.beat() }
        pulse.onTick = { [weak self] in self?.pulseBeat() }
    }

    var isVisible: Bool { model.board != nil }
    var isAnimating: Bool { clock.isRunning }
    func didAppear() { pictures.forgetFailures() }

    /// Asks for each card's Pokémon once, so they are here when the card comes up (the table opens with the game's 24 cards in hand).
    func prefetch(cards: [Int]) {
        for n in Set(cards) { _ = pictures.sprite(Self.mon(n)) }
    }

    /// A sprite with its transparent margin cut away (once per picture), so the Pokémon fills the space it is drawn into.
    private var trims: [ObjectIdentifier: (source: PlazaImage, image: PlazaImage)] = [:]
    private func sprite(_ mon: TeamMonSummary) -> PlazaImage? {
        guard let image = pictures.sprite(mon) else { return nil }
        if let known = trims[ObjectIdentifier(image)] { return known.image }
        let cut = PlazaSpriteCrop.trimmed([image]).first ?? image
        trims[ObjectIdentifier(image)] = (image, cut)
        return cut
    }

    private static func mon(_ n: Int) -> TeamMonSummary { TeamMonSummary(speciesID: n, isShiny: false, form: nil, speciesName: nil, gender: nil) }

    // MARK: what the last render placed (tests)

    struct Placed {
        enum Kind: Equatable {
            case sprite, name, chips, score, state, tile
            case spot, namePlate
            case card, deck, pot, bar, seconds
            case event, turn, hint, take, pass
            case mineChip, mineScore, mineNote
            case plateHead, plateRow
            case bubble, badge
        }
        /// One leaf the render drew: a shape or a row of text. `textWidth` is the drawn text's measured width (0 for a shape); the frame is at least as wide.
        struct Item: Equatable {
            var kind: Kind
            var seat: Int?
            var text: String
            var frame: CGRect
            var textWidth: CGFloat
        }
        var items: [Item] = []
        var layout: PlazaChipTableLayout?
        var cardShowsPicture = false
        /// The countdown or result plate, as big as its content.
        var plate: CGRect?
        /// The settled card's top band's lower edge and its number's box (nil while it flies).
        var cardBandBottom: CGFloat?
        var cardNumber: CGRect?
        /// The seats drawn faded (away or left).
        var dimmed: Set<Int> = []
    }
    private(set) var placed = Placed()
    /// Where the last render drew the chat badge (nil: none).
    private(set) var placedBadge: CGRect?
    /// Member id → that bubble's `until`, for each bubble the last render had no room for (their line is in the chat log only). A plain property
    /// assigned once the render has decided, not observed state: the controller reads it on the game step and counts each such bubble once for the
    /// badge; the panel never calls `miss()` while it renders.
    private(set) var unplaced: [String: TimeInterval] = [:]
    /// How many times the bubbles were placed (tests): a render with the same inputs reuses the last placement.
    var placementRuns: Int { bubbleBoard.runs }
    /// The table closed: its verdicts are about bubbles that are gone.
    func forgetUnplaced() {
        unplaced = [:]
        bubbleBoard.forget()
    }

    // MARK: animation

    private struct Motion {
        var beat: Int
        var take: Bool
        var seat: Int
        var chips: Int
        /// The card taken (a take).
        var card: Int?
        var duration: TimeInterval
    }
    private var motion: Motion?
    /// The board the last `modelChanged` saw (an equal board never reaches it: `@Observable` does not notify for an equal value, so ten equal
    /// boards cost no render).
    private var before: PlazaChipBoard?
    /// Whether a render happened since the last beat: a beat nobody drew (no window, plaza hidden) ends the clock.
    private var drewSinceBeat = true

    private func identity(_ image: PlazaImage?) -> Int { image.map { ObjectIdentifier($0).hashValue } ?? 0 }

    private func modelChanged() {
        defer {
            syncPulse()
            onChange?()
        }
        guard let board = model.board else {
            before = nil
            stopMotion()
            return
        }
        let previous = before
        before = board
        guard let previous else { return }   // the first board of a game is a start, not a step
        if board.step != previous.step { motion = nil }
        if reduceMotion() { return }
        if board.step == previous.step + 1, let last = board.last, last.step == board.step, board.seats.indices.contains(last.seat) {
            var card: Int?
            if last.take, previous.seats.indices.contains(last.seat) {
                card = board.seats[last.seat].cards.first { !previous.seats[last.seat].cards.contains($0) }
            }
            startClock()
            motion = Motion(beat: clock.beats, take: last.take, seat: last.seat, chips: last.chips, card: card,
                            duration: last.take ? PlazaChip.restSeconds : PlazaChip.passAnimation)
        }
    }

    private func startClock() {
        if !clock.isRunning { drewSinceBeat = true }
        clock.setRunning(true)
    }

    private func stopMotion() {
        motion = nil
        clock.setRunning(false)
    }

    private func elapsed(since beat: Int) -> TimeInterval { Double(clock.beats - beat) * clock.interval }

    /// Whether a render happened since the last pulse beat, as `drewSinceBeat` for the motion.
    private var drewSincePulse = true
    /// How bright the spotlight is now: the first level while the pulse does not run.
    private var spotLevel: CGFloat { pulse.isRunning ? PlazaChip.turnPulse[pulse.beats % PlazaChip.turnPulse.count] : PlazaChip.turnPulse[0] }

    /// Runs the pulse while a seat has the turn. A pulse that stopped because nobody drew stays stopped until the next render.
    private func syncPulse() {
        var run = false
        if let board = model.board, case .playing = board.center { run = board.turn != nil && !reduceMotion() }
        pulse.setRunning(run && (pulse.isRunning || drewSincePulse))
    }

    private func pulseBeat() {
        guard drewSincePulse else { return pulse.setRunning(false) }   // nobody draws (no window, plaza hidden)
        drewSincePulse = false
        onChange?()
    }

    private func beat() {
        guard drewSinceBeat else {
            stopMotion()
            onChange?()
            return
        }
        drewSinceBeat = false
        if let m = motion, elapsed(since: m.beat) >= m.duration - 1e-9 { motion = nil }
        if motion == nil { clock.setRunning(false) }
        onChange?()
    }

    // MARK: layout

    private struct LayoutKey: Equatable { let viewport: CGSize, scale: CGFloat, seats: Int, corner: CGRect?, metrics: PlazaChipTableLayout.Metrics }
    private var laidOut: (key: LayoutKey, layout: PlazaChipTableLayout)?
    /// The measured sizes the layout is built from: measured again only when the engine's own font metrics change (another engine or text size),
    /// not on every render.
    private var measured: (small: PlazaFontMetrics, body: PlazaFontMetrics, metrics: PlazaChipTableLayout.Metrics)?
    private func metrics(_ text: any PlazaTextEngine) -> PlazaChipTableLayout.Metrics {
        let small = text.metrics(.plaza(.small)), body = text.metrics(.plaza(.body))
        if let measured, measured.small == small, measured.body == body { return measured.metrics }
        let made = PlazaChipTableLayout.Metrics(text)
        measured = (small, body, made)
        return made
    }

    private func layout(viewport: CGSize, scale: CGFloat, text: any PlazaTextEngine) -> PlazaChipTableLayout {
        let corner = PlazaTableChat.corner(viewport: viewport, barHeight: chat.barHeight, fieldOpen: chat.fieldOpen, logHeight: chat.logHeight)
        let key = LayoutKey(viewport: viewport, scale: scale, seats: max(1, model.board?.seats.count ?? 0), corner: corner, metrics: metrics(text))
        if let laidOut, laidOut.key == key { return laidOut.layout }
        let made = PlazaChipTableLayout.make(viewport: viewport, seats: key.seats, scale: scale, text: text, corner: corner)
        laidOut = (key, made)
        return made
    }

    func size(in viewport: CGSize, scale: CGFloat, text: any PlazaTextEngine) -> CGSize { model.board == nil ? .zero : viewport }

    // MARK: hits

    /// A button acts on a click (the HUD reports a click when the press and the release land on an equal hit), not at the press as berry's bell
    /// does, because a take cannot be undone.
    func hit(_ point: CGPoint) -> PlazaPanelHit? {
        guard let board = model.board else { return nil }
        if let badge = placedBadge, badge.contains(point) { return PlazaPanelHit(action: "chat", index: nil) }
        // While any seat's take flies and the rest lasts the next card is not shown yet. When the take is mine I play first on it: a second click
        // (or Y) would carry the new step and the dealer would accept it unseen; after a teammate's take the card is just as unseen. So neither
        // button answers until the motion is over (under Reduce Motion there is none: the controller leaves `mine` nil until the turn has started).
        if let m = motion, m.take { return PlazaPanelHit(action: "table", index: nil) }
        if case .playing = board.center, let mine = board.mine, let layout = placed.layout {
            if layout.take.contains(point) { return PlazaPanelHit(action: "take", index: nil) }
            if mine.canPass, layout.pass.contains(point) { return PlazaPanelHit(action: "pass", index: nil) }
        }
        return PlazaPanelHit(action: "table", index: nil)
    }

    // MARK: drawing

    private let tablePictures = PlazaPanelPictures()
    private let bubbleBoard = PlazaTableBubbleBoard()

    /// Drawing in top-left coordinates into a canvas of `size` (the canvas's own origin is at the bottom).
    @MainActor private struct Ink {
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

    /// What one render collects: the layers, the VoiceOver items and the placed frames.
    @MainActor private final class Scene {
        let scale: CGFloat, graphics: any PlazaGraphics, pictures: PlazaPanelPictures
        let text: any PlazaTextEngine
        let l = L(.ko)
        let small = PlazaFont.plaza(.small), body = PlazaFont.plaza(.body)
        let ms: PlazaFontMetrics, mb: PlazaFontMetrics
        let lineS: CGFloat, lineB: CGFloat
        let u: CGFloat
        var layers: [PlazaPanelLayer] = []
        var access: [PlazaAccessibilityItem] = []
        var placed = Placed()

        init(scale: CGFloat, graphics: any PlazaGraphics, pictures: PlazaPanelPictures, u: CGFloat) {
            self.scale = scale
            self.graphics = graphics
            self.pictures = pictures
            self.u = u
            text = graphics.text
            ms = text.metrics(small)
            mb = text.metrics(body)
            lineS = (ms.ascender - ms.descender).rounded()
            lineB = (mb.ascender - mb.descender).rounded()
        }

        func snap(_ v: CGFloat) -> CGFloat { (v * scale).rounded() / scale }

        /// One picture of `frame`'s size, drawn once per `key` (the key does not name the place, so a moving picture is drawn once).
        func part(_ key: String, _ frame: CGRect, _ draw: (Ink) -> Void) {
            guard frame.width > 0, frame.height > 0 else { return }
            if let image = pictures.picture("\(key) \(frame.size) \(scale)", size: frame.size, scale: scale, graphics: graphics, { canvas in
                draw(Ink(canvas: canvas, size: frame.size))
            }) { layers.append(.image(image, frame: frame)) }
        }

        func place(_ kind: Placed.Kind, seat: Int? = nil, _ text: String, _ frame: CGRect, width: CGFloat = 0) {
            placed.items.append(Placed.Item(kind: kind, seat: seat, text: text, frame: frame, textWidth: width))
        }

        func line(_ s: String, _ font: PlazaFont) -> PlazaTextLine { text.line(s, font: font) }
        func words(_ s: String, width: CGFloat) -> [String] { PlazaTableArt.wordLines(s, width: width) { text.line($0, font: small).width } }
        func fit(_ s: String, width: CGFloat, _ font: PlazaFont? = nil) -> (text: String, line: PlazaTextLine) {
            PlazaTableArt.fitName(s, width: max(0, width), text: text, font: font ?? small)
        }
    }

    private var chipKey: String { "\(art) \(identity(model.chip))" }

    func render(scale: CGFloat, viewport: CGSize, graphics: any PlazaGraphics) -> PlazaPanelDrawing {
        guard let board = model.board else {
            unplaced = [:]
            return PlazaPanelDrawing()
        }
        drewSinceBeat = true
        drewSincePulse = true
        if !pulse.isRunning { syncPulse() }
        tablePictures.begin()
        defer { tablePictures.end() }
        let layout = layout(viewport: viewport, scale: scale, text: graphics.text)
        let s = Scene(scale: scale, graphics: graphics, pictures: tablePictures, u: layout.stage.unit)
        let u = s.u
        s.placed.layout = layout
        s.layers = [.color(PlazaColor(srgbRed: 0.02, green: 0.04, blue: 0.04, alpha: 0.66), frame: CGRect(origin: .zero, size: viewport))]

        // The table.
        let pad = ceil(5 * u)
        let tableFrame = layout.felt.insetBy(dx: -pad, dy: -pad)
        if let image = tablePictures.picture("table \(tableFrame.size) \(scale)", size: tableFrame.size, scale: scale, graphics: graphics, { canvas in
            PlazaTableArt.drawTable(on: canvas, felt: CGRect(x: pad, y: pad, width: layout.felt.width, height: layout.felt.height), size: tableFrame.size, u: u, scale: scale)
        }) { s.layers.append(.image(image, frame: tableFrame)) }

        let moving = motion
        let motionT = moving.map { elapsed(since: $0.beat) }
        var playing: (card: Int, pot: Int, deckLeft: Int, guide: String, event: String?)?
        if case let .playing(card, pot, deckLeft, guide, event) = board.center { playing = (card, pot, deckLeft, guide, event) }
        let seatSprites = board.seats.map { sprite($0.mon) }
        let flyingTake: Motion? = moving.flatMap { m in m.take && (motionT ?? 0) < PlazaChip.takeAnimation ? m : nil }

        if let playing {
            drawDeck(s, layout.deck, left: playing.deckLeft)
            if let flyingTake {
                // The taken card and its chips slide to the taker's hand; the middle is empty until the next card unfolds.
                let t = motionT ?? 0, p = min(1, t / PlazaChip.takeAnimation), e = p * p * (3 - 2 * p)
                let to = flyTarget(seat: flyingTake.seat, layout: layout)
                if let n = flyingTake.card {
                    let at = CGPoint(x: layout.card.midX + (to.x - layout.card.midX) * e, y: layout.card.midY + (to.y - layout.card.midY) * e)
                    drawCard(s, n, in: CGRect(x: s.snap(at.x - layout.card.width / 2), y: s.snap(at.y - layout.card.height / 2), width: layout.card.width, height: layout.card.height))
                }
                let potAt = CGPoint(x: layout.pot.midX + (to.x - layout.pot.midX) * e, y: layout.pot.midY + (to.y - layout.pot.midY) * e)
                drawFlyingChips(s, min(flyingTake.chips, 5), at: potAt)
            } else {
                var widthScale: CGFloat = 1
                if let m = moving, m.take {   // the next card unfolds over what is left of the rest
                    let q = min(1, ((motionT ?? 0) - PlazaChip.takeAnimation) / max(0.01, PlazaChip.restSeconds - PlazaChip.takeAnimation))
                    widthScale = ((0.2 + 0.8 * q) * 10).rounded() / 10
                }
                drawCard(s, playing.card, widthScale: widthScale, in: layout.card)
                s.place(.card, "\(playing.card)", layout.card)
                let shows = sprite(Self.mon(playing.card)) != nil
                s.placed.cardShowsPicture = shows
                s.access.append(PlazaAccessibilityItem(frame: layout.card, role: .staticText,
                                                       label: s.l.plazaChipCardLabel(card: playing.card, name: shows ? model.names[playing.card] : nil, chips: playing.pot)))
            }
            drawPot(s, layout.pot, chips: flyingTake == nil ? playing.pot : 0)
            if let bar = board.bar { drawBar(s, bar, layout: layout) }
            drawGuide(s, board: board, playing: playing, layout: layout)
        } else {
            drawPlate(s, board: board, layout: layout)
        }

        // The seats and their hands.
        let currentCard = playing?.card
        let pieces: [[PlazaChipPiece]] = board.seats.indices.map { i in
            let font = i == 0 ? s.body : s.small
            return PlazaChipHand.arrange(board.seats[i].cards, current: currentCard, in: layout.seats[i].hand, tile: i == 0 ? layout.myTile : layout.tile, mine: i == 0, minHeight: i == 0 ? layout.myTileMinHeight : layout.tileMinHeight,
                                         measure: { s.text.line($0, font: font).width })
        }
        let hidden: (seat: Int, card: Int)? = flyingTake.flatMap { m in m.card.map { (m.seat, $0) } }
        for i in board.seats.indices {
            drawSeat(s, i, board: board, layout: layout, sprite: seatSprites[i], playing: playing != nil)
            drawHand(s, i, pieces: pieces[i].filter { piece in !(hidden?.seat == i && piece.cards == [hidden?.card ?? -1]) }, layout: layout)
        }
        drawMine(s, board: board, layout: layout)

        // A pass: the chip flies from the seat to the card.
        if let m = moving, !m.take, let t = motionT, board.seats.indices.contains(m.seat) {
            let from = flyTarget(seat: m.seat, layout: layout), to = CGPoint(x: layout.card.midX, y: layout.card.midY)
            let p = min(1, t / PlazaChip.passAnimation), e = p * p * (3 - 2 * p)
            drawFlyingChips(s, 1, at: CGPoint(x: from.x + (to.x - from.x) * e, y: from.y + (to.y - from.y) * e))
        }

        // The chat bubbles at their seats and the badge. A bubble keeps clear of every other seat, my chips and cards, the middle, its own tiles, the
        // field's corner and the badge; it may cover a neighbour's tiles.
        let badgeFrame: CGRect? = !chat.fieldOpen && chat.missed > 0 ? PlazaTableChat.badge(viewport: viewport) : nil
        let corner = PlazaTableChat.corner(viewport: viewport, barHeight: chat.barHeight, fieldOpen: chat.fieldOpen, logHeight: chat.logHeight)
        let bubbles = bubbleBoard.place(chat: chat, seats: board.seats.indices.map { .init(id: board.seats[$0].id, box: layout.seats[$0].box) },
                                        centre: CGPoint(x: layout.felt.midX, y: layout.felt.midY), viewport: viewport, scale: scale, graphics: graphics, avoid: { i in
            var shapes: [[CGPoint]] = []
            for j in board.seats.indices where j != i { shapes.append(PlazaTableGeometry.corners(of: layout.seats[j].box)) }
            shapes.append(PlazaTableGeometry.corners(of: layout.mine))
            shapes.append(PlazaTableGeometry.corners(of: layout.seats[0].hand))
            if playing != nil {
                shapes += layout.centre + [layout.deck, layout.pot].map { PlazaTableGeometry.corners(of: $0) }
            } else {
                shapes.append(PlazaTableGeometry.corners(of: layout.result))
            }
            shapes += pieces[i].map { PlazaTableGeometry.corners(of: $0.frame) }
            if let corner { shapes.append(PlazaTableGeometry.corners(of: corner)) }
            if let badgeFrame { shapes.append(PlazaTableGeometry.corners(of: badgeFrame)) }
            return shapes
        })
        s.layers += bubbles.layers
        for b in bubbles.placed { s.place(.bubble, seat: b.seat, "", b.frame) }
        unplaced = bubbles.unplaced
        let badge = PlazaTableChat.badgeDrawing(missed: chat.missed, fieldOpen: chat.fieldOpen, viewport: viewport, scale: scale, graphics: graphics, pictures: tablePictures)
        placedBadge = badge?.frame
        if let badge {
            s.layers.append(badge.layer)
            s.access.append(badge.item)
            s.place(.badge, "", badge.frame)
        }
        placed = s.placed
        return PlazaPanelDrawing(layers: s.layers, accessibility: s.access)
    }

    /// Where a chip leaves from or a card arrives at: my block, or the middle of a seat's chips rows.
    private func flyTarget(seat: Int, layout: PlazaChipTableLayout) -> CGPoint {
        if seat == 0 { return CGPoint(x: layout.mine.midX, y: layout.mine.midY) }
        let box = layout.seats[seat].box
        return CGPoint(x: box.midX, y: box.maxY - min(layout.rowsHeight, box.height) / 2)
    }

    // MARK: the chip

    /// The chip in `r`: the item picture once loaded when the art is one, else the disc (an item still on its way, or never fetched).
    private func drawChip(_ ink: Ink, _ r: CGRect, scale: CGFloat) {
        if case .item = art, let image = model.chip {
            PlazaTableArt.drawFitted(image, in: ink.flip(r), on: ink.canvas, scale: scale)
            return
        }
        ink.ellipse(r, PlazaColor(hex: 0xB97F0C))
        ink.ellipse(r.insetBy(dx: r.width * 0.1, dy: r.height * 0.1), PlazaColor(hex: 0xF0B429))
        ink.ellipse(CGRect(x: r.minX + r.width * 0.27, y: r.minY + r.height * 0.2, width: r.width * 0.28, height: r.height * 0.2), PlazaColor(hex: 0xFFE9A0))
    }

    /// `count` chips overlapped from the left, `step` of a chip apart; `width` is what they take.
    private func chipsWidth(_ count: Int, d: CGFloat) -> CGFloat { count > 0 ? d + CGFloat(count - 1) * 0.55 * d : 0 }

    private func drawFlyingChips(_ s: Scene, _ count: Int, at centre: CGPoint) {
        guard count > 0 else { return }
        let d = max(8, s.lineS + 2), w = chipsWidth(count, d: d)
        let frame = CGRect(x: s.snap(centre.x - w / 2), y: s.snap(centre.y - d / 2), width: ceil(w * s.scale) / s.scale, height: ceil(d * s.scale) / s.scale)
        s.part("fly \(count) \(chipKey)", frame) { ink in
            for k in 0..<count { drawChip(ink, CGRect(x: CGFloat(k) * 0.55 * d, y: 0, width: d, height: d), scale: s.scale) }
        }
    }

    // MARK: the middle

    private func drawDeck(_ s: Scene, _ deck: CGRect, left: Int) {
        let label = s.l.plazaChipDeckLeft(left), u = s.u
        let border = max(1, (0.3 * u).rounded())
        let lines = s.words(label, width: deck.width - 2 * border - 2).map { s.fit($0, width: deck.width - 2 * border - 2) }
        s.part("deck \(label)", deck) { ink in
            let all = CGRect(origin: .zero, size: deck.size)
            ink.canvas.setShadow(PlazaShadow(offset: CGSize(width: 0, height: -0.25 * u * s.scale), blur: 0.6 * u * s.scale, color: PlazaColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.45)))
            ink.fill(all, .white, radius: 0.8 * u)
            ink.canvas.setShadow(nil)
            let inner = all.insetBy(dx: border, dy: border)
            ink.canvas.saveState()
            ink.canvas.clip(toRoundedRect: ink.flip(inner), radius: max(0, 0.8 * u - border))
            ink.fill(inner, PlazaColor(hex: 0x3D6FB8))
            ink.canvas.translate(x: inner.midX, y: ink.size.height - inner.midY)
            ink.canvas.rotate(by: .pi / 4)
            ink.canvas.setFillColor(PlazaColor(hex: 0x315B9C))
            let band = max(2, 0.7 * u), reach = deck.width + deck.height
            var x = -reach
            while x < reach {
                ink.canvas.fill(CGRect(x: x, y: -reach, width: band, height: 2 * reach))
                x += 2 * band
            }
            ink.canvas.restoreState()
            var y = (deck.height - CGFloat(lines.count) * s.lineS) / 2
            for line in lines {
                ink.text(line.line, s.ms, x: (deck.width - line.line.width) / 2, y: y, color: .white, outline: true)
                y += s.lineS
            }
        }
        s.place(.deck, label, deck, width: lines.map(\.line.width).max() ?? 0)
    }

    /// The card, face (다): a colour band top and bottom (by size, 3 green to 35 red), the number, the Pokémon of that dex number and its name in
    /// the bottom band. Without the picture it is the number and the bands, the number larger.
    private func drawCard(_ s: Scene, _ n: Int, widthScale: CGFloat = 1, in frame: CGRect) {
        let face = sprite(Self.mon(n))
        let name = face == nil ? nil : model.names[n]
        let margin: CGFloat = 3
        let outer = frame.insetBy(dx: -margin, dy: -margin)
        // The geometry first (it is the same for every picture of this card size): border, bands, the number and the room left for the Pokémon.
        let size = frame.size
        let r = CGRect(x: margin, y: margin, width: size.width, height: size.height)
        let border = max(1, (size.width * 0.04).rounded()), radius = size.width * 0.12
        let inner = r.insetBy(dx: border, dy: border)
        let topBand = max(4, (inner.height * 0.1).rounded()), bottomBand = name == nil ? topBand : s.lineS + 2
        let number = s.line("\(n)", s.body)
        let room = inner.height - topBand - bottomBand - 2
        // With the picture the number, the picture and the name band are evenly spaced: `air` above the number, below it and below the picture.
        var k: CGFloat = 1
        for candidate: CGFloat in [3, 2, 1] where number.width * candidate <= inner.width - 4
            && s.lineB * candidate * (1 + 3 * PlazaChipTableLayout.cardNumberAir) <= (face == nil ? room : room * 0.5) { k = candidate; break }
        let numberH = s.lineB * k
        let air = face == nil ? 0 : max(2, (numberH * PlazaChipTableLayout.cardNumberAir).rounded())
        let numberY = face == nil ? inner.minY + topBand + 1 + (room - numberH) / 2 : inner.minY + topBand + air
        s.part("card \(n) \(identity(face)) \(name ?? "") \(widthScale)", outer) { ink in
            ink.canvas.saveState()
            ink.canvas.translate(x: outer.width / 2, y: 0)
            ink.canvas.scale(x: widthScale, y: 1)
            ink.canvas.translate(x: -outer.width / 2, y: 0)
            ink.canvas.setShadow(PlazaShadow(offset: CGSize(width: 0, height: -0.25 * s.u * s.scale), blur: 0.6 * s.u * s.scale, color: PlazaColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.45)))
            ink.fill(r, .white, radius: radius)
            ink.canvas.setShadow(nil)
            ink.fill(inner, PlazaColor(hex: 0xFBF8EF), radius: max(0, radius - border))
            ink.stroke(inner.insetBy(dx: 0.5, dy: 0.5), PlazaColor(hex: 0xD9D2BF), radius: max(0, radius - border), width: 1)
            let band = PlazaChip.bandColor(n)
            ink.canvas.saveState()
            ink.canvas.clip(toRoundedRect: ink.flip(inner), radius: max(0, radius - border))
            ink.fill(CGRect(x: inner.minX, y: inner.minY, width: inner.width, height: topBand), band)
            ink.fill(CGRect(x: inner.minX, y: inner.maxY - bottomBand, width: inner.width, height: bottomBand), band)
            ink.canvas.restoreState()
            if let face {
                let top = numberY + numberH + air, bottom = inner.maxY - bottomBand - air
                if bottom - top > 4 { PlazaTableArt.drawFitted(face, in: ink.flip(CGRect(x: inner.minX + 1, y: top, width: inner.width - 2, height: bottom - top)), on: ink.canvas, scale: s.scale) }
            }
            ink.text(number, s.mb, x: inner.midX - number.width * k / 2, y: numberY, color: Self.ink, magnify: k)
            if let name {
                let fitted = s.fit(name, width: inner.width - 2)
                ink.text(fitted.line, s.ms, x: inner.midX - fitted.line.width / 2, y: inner.maxY - bottomBand + (bottomBand - s.lineS) / 2, color: .white)
            }
            ink.canvas.restoreState()
        }
        if widthScale == 1 {   // the settled card (not one flying or unfolding): what the tests read
            s.placed.cardBandBottom = frame.minY + (inner.minY - margin) + topBand
            s.placed.cardNumber = CGRect(x: frame.midX - number.width * k / 2, y: frame.minY + (numberY - margin), width: number.width * k, height: numberH)
        }
    }

    /// The pot: the label, up to five chips overlapped and their count, which shows at 0 too.
    private func drawPot(_ s: Scene, _ pot: CGRect, chips: Int) {
        let label = s.fit(s.l.plazaChipOnCard, width: pot.width - 2)
        // The count shows at 0 as well while `Shows.emptyPot` says so (the one place that decides it).
        let countText = chips > 0 || PlazaChip.Shows.emptyPot ? s.l.plazaChipCount(chips) : ""
        let count = s.line(countText, s.small)
        var d = max(8, s.lineS + 2)
        var shown = min(chips, 5)
        func rowWidth(_ c: Int, _ d: CGFloat) -> CGFloat { chipsWidth(c, d: d) + (c > 0 && !countText.isEmpty ? 4 : 0) + count.width }
        while rowWidth(shown, d) > pot.width {   // the chips get smaller first, then go; the count stays whole
            if d > 6 { d -= 1 } else if shown > 0 { shown -= 1 } else { break }
        }
        let rowW = rowWidth(shown, d), rowH = max(s.lineS, d)
        let top = max(0, (pot.height - s.lineS - 2 - rowH) / 2)
        let chipD = d
        s.part("pot \(shown) \(chipD) \(countText) \(label.text) \(chipKey)", pot) { ink in
            ink.text(label.line, s.ms, x: (pot.width - label.line.width) / 2, y: top, color: PlazaColor(hex: 0xCFE0E6), outline: true)
            var x = (pot.width - rowW) / 2
            let y = top + s.lineS + 2
            for k in 0..<shown { drawChip(ink, CGRect(x: x + CGFloat(k) * 0.55 * chipD, y: y + (rowH - chipD) / 2, width: chipD, height: chipD), scale: s.scale) }
            x += chipsWidth(shown, d: chipD) + (shown > 0 && !countText.isEmpty ? 4 : 0)
            if !countText.isEmpty { ink.text(count, s.ms, x: x, y: y + (rowH - s.lineS) / 2, color: Self.gold, outline: true) }
        }
        s.place(.pot, countText, pot, width: max(label.line.width, rowW))
    }

    private func drawBar(_ s: Scene, _ bar: PlazaChipTurnBar, layout: PlazaChipTableLayout) {
        let u = s.u
        let segW = PlazaChipTableLayout.segmentSize.width * u, gap = PlazaChipTableLayout.segmentGap * u, segH = PlazaChipTableLayout.segmentSize.height * u
        let total = CGFloat(PlazaChip.turnSegments) * segW + CGFloat(PlazaChip.turnSegments - 1) * gap
        let strip = CGRect(x: layout.bar.minX, y: layout.bar.minY, width: min(total, layout.bar.width), height: layout.bar.height)
        s.part("bar \(bar.lit) \(bar.low)", strip) { ink in
            for i in 0..<PlazaChip.turnSegments {
                let r = CGRect(x: CGFloat(i) * (segW + gap), y: (strip.height - segH) / 2, width: segW, height: segH)
                ink.fill(r, i < bar.lit ? (bar.low ? PlazaColor(hex: 0xFF6B57) : PlazaColor(hex: 0xF8F8F0)) : PlazaColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.35), radius: 1)
            }
        }
        s.place(.bar, "\(bar.lit)", strip)
        guard bar.low else { return }
        let seconds = s.line("\(bar.lit)", s.small)
        let frame = CGRect(x: strip.maxX + PlazaChipTableLayout.secondsGap * u, y: layout.bar.minY, width: max(0, layout.bar.maxX - strip.maxX - PlazaChipTableLayout.secondsGap * u), height: layout.bar.height)
        s.part("seconds \(bar.lit)", frame) { ink in
            ink.text(seconds, s.ms, x: 0, y: (frame.height - s.lineS) / 2, color: PlazaColor(hex: 0xFF9D8F), outline: true)
        }
        s.place(.seconds, "\(bar.lit)", frame, width: seconds.width)
    }

    /// The guide (in the HUD's panel colour): what just happened, whose turn it is and, on my turn, the two buttons, with a hint while the field is open.
    private func drawGuide(_ s: Scene, board: PlazaChipBoard, playing: (card: Int, pot: Int, deckLeft: Int, guide: String, event: String?), layout: PlazaChipTableLayout) {
        let g = layout.guide, l = s.l
        let mine = board.mine
        // The event row: wrapped at spaces only; rows the guide has no room for are cut with "…". While my field is open on my turn the row says
        // why Left and Right do nothing instead (what just happened is in the chat's wake and the log).
        let hinting = board.chatOpen && mine != nil
        var eventRows: [(text: String, line: PlazaTextLine)] = []
        if let event = hinting ? l.plazaChipChatOpenHint : playing.event {
            let rows = max(1, Int((layout.guideEvent.height / s.lineS).rounded(.down)))
            var pieces = s.words(event, width: layout.guideEvent.width)
            if pieces.count > rows { pieces = Array(pieces[..<(rows - 1)]) + [pieces[(rows - 1)...].joined(separator: " ")] }
            eventRows = pieces.map { s.fit($0, width: layout.guideEvent.width) }
        }
        let turnRoom = mine == nil ? layout.guideTurn.width : max(0, layout.pass.minX - PlazaChipTableLayout.guideRowGap - layout.guideTurn.minX)
        let turn = s.fit(playing.guide, width: turnRoom)
        let takeLabel = s.fit(l.plazaChipTakeButton(chips: mine?.pot ?? 0), width: layout.take.width - 2 * PlazaChipTableLayout.buttonPad)
        let passLabel = s.fit(l.plazaChipPassButton, width: layout.pass.width - 2 * PlazaChipTableLayout.buttonPad)
        let key = "guide \(hinting) \(eventRows.map(\.text)) \(turn.text) \(takeLabel.text) \(passLabel.text) \(mine != nil) \(mine?.canPass ?? false)"
        func local(_ r: CGRect) -> CGRect { r.offsetBy(dx: -g.minX, dy: -g.minY) }
        s.part(key, g) { ink in
            ink.fill(CGRect(origin: .zero, size: g.size), Self.guideColor, radius: 1.2 * s.u)
            for (k, row) in eventRows.enumerated() {
                ink.text(row.line, s.ms, x: local(layout.guideEvent).minX, y: local(layout.guideEvent).minY + CGFloat(k) * s.lineS, color: .white)
            }
            let turnBox = mine == nil ? local(layout.guideTurn) : local(CGRect(x: layout.guideTurn.minX, y: layout.pass.minY, width: layout.guideTurn.width, height: layout.pass.height))
            ink.text(turn.line, s.ms, x: turnBox.minX, y: turnBox.minY + (turnBox.height - s.lineS) / 2, color: mine == nil ? .white : Self.gold)
            if let mine {
                let dim: CGFloat = mine.canPass ? 1 : 0.45
                let passBox = local(layout.pass), takeBox = local(layout.take)
                ink.canvas.saveState()
                ink.canvas.setAlpha(dim)
                ink.fill(passBox, PlazaColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.25), radius: 4)
                ink.stroke(passBox.insetBy(dx: 1, dy: 1), PlazaColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.75), radius: 4, width: 2)
                ink.text(passLabel.line, s.ms, x: passBox.midX - passLabel.line.width / 2, y: passBox.midY - s.lineS / 2, color: .white)
                ink.canvas.restoreState()
                ink.fill(takeBox, PlazaColor(hex: 0xC8553D), radius: 4)
                ink.stroke(takeBox.insetBy(dx: 1, dy: 1), PlazaColor(hex: 0xFFD2C4), radius: 4, width: 2)
                ink.text(takeLabel.line, s.ms, x: takeBox.midX - takeLabel.line.width / 2, y: takeBox.midY - s.lineS / 2, color: .white)
            }
        }
        for (k, row) in eventRows.enumerated() {
            let frame = CGRect(x: layout.guideEvent.minX, y: layout.guideEvent.minY + CGFloat(k) * s.lineS, width: row.line.width, height: s.lineS)
            s.place(hinting ? .hint : .event, row.text, frame, width: row.line.width)
        }
        if let event = hinting ? l.plazaChipChatOpenHint : playing.event, !eventRows.isEmpty {
            s.access.append(PlazaAccessibilityItem(frame: layout.guideEvent, role: .staticText, label: event))
        }
        let turnRow = mine == nil ? layout.guideTurn : CGRect(x: layout.guideTurn.minX, y: layout.pass.minY, width: layout.guideTurn.width, height: layout.pass.height)
        let turnFrame = CGRect(x: turnRow.minX, y: turnRow.minY + (turnRow.height - s.lineS) / 2, width: turn.line.width, height: s.lineS)
        s.place(.turn, turn.text, turnFrame, width: turn.line.width)
        s.access.append(PlazaAccessibilityItem(frame: turnFrame, role: .staticText, label: playing.guide))
        if let mine {
            s.place(.pass, passLabel.text, layout.pass, width: passLabel.line.width)
            s.place(.take, takeLabel.text, layout.take, width: takeLabel.line.width)
            s.access.append(PlazaAccessibilityItem(frame: layout.pass, role: .button, label: l.plazaChipPassButton, action: PlazaPanelHit(action: "pass", index: nil), isEnabled: mine.canPass))
            s.access.append(PlazaAccessibilityItem(frame: layout.take, role: .button, label: l.plazaChipTakeButton(chips: mine.pot), action: PlazaPanelHit(action: "take", index: nil)))
        }
    }

    // MARK: the plate (the countdown and the result)

    private func drawPlate(_ s: Scene, board: PlazaChipBoard, layout: PlazaChipTableLayout) {
        let l = s.l, area = layout.result, u = s.u
        let platePad = max(4, (0.9 * u).rounded()), inner = area.width - 2 * platePad
        // The head is the game's name, in the body font when it fits and the small one when it does not; it is never shortened here.
        let name = l.plazaChipGameName
        let headFont = s.line(name, s.body).width <= inner ? s.body : s.small
        let headMetrics = headFont == s.body ? s.mb : s.ms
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
            switch board.center {
            case .countdown(let n):
                let note = wrapped(l.plazaChipCountdownNote, .white, group: 1, body: body)
                let digit = s.line("\(n)", s.body)
                let others = note.map(rowHeight).reduce(0, +)
                let k = [CGFloat(3), 2].first { others + s.lineB * $0 <= room && digit.width * $0 <= inner } ?? 1
                groups = [[Row(piece: "\(n)", line: digit, color: Self.gold, magnify: k, group: 0, body: true)], note]
                groupTexts = ["\(n)", l.plazaChipCountdownNote]
            case .result(let lines):
                isResult = true
                groups = lines.enumerated().map { wrapped($1, $0 == 0 ? Self.gold : .white, group: $0, body: body) }
                groupTexts = lines
            case .playing: break
            }
        }
        build(body: true)
        if total() > room { build(body: false) }   // the body font where it fits, else the small one
        guard !groups.isEmpty else { return }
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
        let plate = CGRect(x: s.snap(area.midX - contentW / 2), y: s.snap(area.midY - contentH / 2), width: ceil(contentW * s.scale) / s.scale, height: ceil(contentH * s.scale) / s.scale)
        let innerW = plate.width - 2 * platePad
        s.placed.plate = plate
        var frames: [CGRect] = []
        var y = textTop
        for r in rows {
            frames.append(CGRect(x: platePad + (innerW - r.line.width * r.magnify) / 2, y: y, width: r.line.width * r.magnify, height: rowHeight(r)))
            y += rowHeight(r)
        }
        let key = "plate \(name) \(head.text) \(rows.map(\.piece)) \(rows.map(\.magnify)) \(rows.map(\.body)) \(isResult)"
        s.part(key, plate) { ink in
            ink.canvas.setShadow(PlazaShadow(offset: CGSize(width: 0, height: -0.6 * u * s.scale), blur: 1.6 * u * s.scale, color: PlazaColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.45)))
            ink.fill(CGRect(origin: .zero, size: plate.size).insetBy(dx: 0.6 * u, dy: 0.6 * u), PlazaColor(srgbRed: 41 / 255, green: 88 / 255, blue: 104 / 255, alpha: 0.94), radius: 1.2 * u)
            ink.canvas.setShadow(nil)
            ink.text(head.line, headMetrics, x: platePad + (innerW - head.line.width) / 2, y: platePad, color: PlazaColor(hex: 0xF8F8F0))
            for (k, row) in rows.enumerated() {
                ink.text(row.line, row.magnify > 1 || row.body ? s.mb : s.ms, x: frames[k].minX, y: frames[k].minY, color: row.color, magnify: row.magnify)
            }
        }
        let headFrame = CGRect(x: plate.minX + platePad + (innerW - head.line.width) / 2, y: plate.minY + platePad, width: head.line.width, height: headH)
        s.place(.plateHead, head.text, headFrame, width: head.line.width)
        s.access.append(PlazaAccessibilityItem(frame: headFrame, role: .staticText, label: name))
        for (k, row) in rows.enumerated() {
            s.place(.plateRow, row.piece, frames[k].offsetBy(dx: plate.minX, dy: plate.minY), width: row.line.width * row.magnify)
        }
        for (g, group) in groups.enumerated() {
            let indices = rows.indices.filter { rows[$0].group == group.first?.group }
            guard let first = indices.first, let last = indices.last else { continue }
            s.access.append(PlazaAccessibilityItem(frame: frames[first].union(frames[last]).offsetBy(dx: plate.minX, dy: plate.minY), role: .staticText, label: groupTexts[g]))
        }
    }

    // MARK: seats and hands

    private func drawSeat(_ s: Scene, _ i: Int, board: PlazaChipBoard, layout: PlazaChipTableLayout, sprite: PlazaImage?, playing: Bool) {
        let l = s.l, seat = board.seats[i], box = layout.seats[i].box
        if seat.state != .playing { s.placed.dimmed.insert(i) }
        // What fits under the name: two rows (chips, points) while the sprite keeps a useful size, else one row with both, else only the name.
        let spriteMin = max(16, s.lineS + 2)
        let below = box.height - s.lineS
        // An away or left seat keeps its words and its count on two rows whenever the box has the height (its sprite is faded anyway).
        let words = i > 0 && seat.state != .playing
        // A playing seat whose points do not show has only its chips: one row, and the sprite takes the rest.
        let second = words || PlazaChip.Shows.seatScore
        let rowCount: Int = i == 0 ? 0 : (second && below - 2 * s.lineS >= (words ? 0 : spriteMin) ? 2 : (below >= s.lineS ? 1 : 0))
        let rowsH = CGFloat(rowCount) * s.lineS
        let nameY = max(0, box.height - rowsH - s.lineS)
        // The turn mark follows the name when both fit, else only the name is gold.
        let turn = board.turn == i && playing
        let mark = " " + l.plazaChipTurnMark
        let markW = s.line(mark, s.small).width
        let canMark = turn && box.width - markW >= s.line(String(seat.name.prefix(1)) + "…", s.small).width
        let fitted = s.fit(seat.name, width: canMark ? box.width - markW : box.width)
        let nameText = fitted.text + (canMark ? mark : "")
        let nameLine = canMark ? s.line(nameText, s.small) : fitted.line
        let nameX = max(0, (box.width - nameLine.width) / 2)
        let side = max(0, min(box.width, nameY - 1))
        let spriteRect = CGRect(x: (box.width - side) / 2, y: max(0, nameY - 1 - side), width: side, height: side)
        // Chips: up to three overlapped discs and the count; points, or "away" / "left", on the next row (or after the count when there is one row).
        let countText = l.plazaChipCount(seat.chips)
        // What the second thing says: the points, or for an away or left seat its words (the long form first, then a shorter one).
        let candidates: [String] = i == 0 ? [] : seat.state == .away ? [l.plazaChipAway, l.plazaChipAwayShort] : seat.state == .left ? [l.plazaChipLeft]
            : (PlazaChip.Shows.seatScore ? [l.plazaChipPoints(seat.score)] : [])
        let showChips = rowCount > 0 && (seat.chips > 0 || PlazaChip.Shows.emptyPot)
        let countLine = s.line(countText, s.small)
        let gap = s.line(" ", s.small).width
        // Only the name may end with "…": the chip count is always whole, the points show only when they fit whole, the words in their longest
        // form that fits (beside the count when there is one row).
        let used = rowCount == 1 && showChips ? countLine.width + gap : 0
        let status: (text: String, line: PlazaTextLine)? = rowCount == 0 ? nil : candidates.lazy.map { ($0, s.line($0, s.small)) }.first { $0.1.width <= box.width - used }
        var d = max(4, s.lineS - 2), discs = min(3, max(0, seat.chips))
        func chipsRow(_ c: Int, _ d: CGFloat) -> CGFloat { (c > 0 ? d + CGFloat(c - 1) * 0.6 * d + 3 : 0) + countLine.width }
        func total(_ c: Int, _ d: CGFloat) -> CGFloat { chipsRow(c, d) + (rowCount == 1 && status != nil ? gap + status!.line.width : 0) }
        while total(discs, d) > box.width {   // the discs get smaller first, then go
            if d > 6 { d -= 1 } else if discs > 0 { discs -= 1 } else { break }
        }
        let chipD = d
        let chipsW = chipsRow(discs, chipD)
        let rowW = total(discs, chipD)
        let key = "seat \(seat.name) \(seat.nameColor) \(nameText) \(canMark) \(turn) \(identity(sprite)) \(seat.chips) \(seat.score) \(seat.state) \(rowCount) \(chipKey)"
        let rowY = box.height - rowsH
        // The seat whose turn it is stands in a spotlight under its feet, a picture of its own so a pulse beat draws nothing else.
        if turn, side > 0 {
            let level = spotLevel
            let w = min(box.width, side * 1.15), h = max(6, side * 0.34)
            let spot = CGRect(x: s.snap(box.minX + (box.width - w) / 2), y: s.snap(box.minY + spriteRect.maxY - h * 0.62), width: w, height: h)
            s.part("spot \(level)", spot) { ink in
                let r = CGRect(origin: .zero, size: spot.size)
                ink.ellipse(r, PlazaColor(srgbRed: 1, green: 0.84, blue: 0.42, alpha: 0.95 * level))
                ink.ellipse(r.insetBy(dx: 2.5, dy: 2.5), PlazaColor(srgbRed: 0.75, green: 0.58, blue: 0.15, alpha: 0.85 * level))
            }
            s.place(.spot, seat: i, "\(level)", spot)
        }
        // Its name sits on a gold plate (dark letters, no outline).
        let plateW = min(box.width, nameLine.width + 8)
        let plate = CGRect(x: (box.width - plateW) / 2, y: nameY, width: plateW, height: s.lineS)
        s.part(key, box) { ink in
            if seat.state != .playing { ink.canvas.setAlpha(0.45) }
            if side > 0 {
                if let sprite {
                    PlazaTableArt.drawFitted(sprite, in: ink.flip(spriteRect), on: ink.canvas, scale: s.scale)
                } else {
                    ink.ellipse(spriteRect.insetBy(dx: side * 0.15, dy: side * 0.15), PlazaColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.2))
                }
            }
            if turn {
                ink.fill(plate, Self.gold, radius: s.lineS / 2)
                ink.text(nameLine, s.ms, x: nameX, y: nameY, color: Self.ink)
            } else {
                ink.text(nameLine, s.ms, x: nameX, y: nameY, color: seat.nameColor, outline: true)
            }
            guard rowCount > 0 else { return }
            let statusColor = seat.state == .playing ? PlazaColor(hex: 0xCFE0E6) : PlazaColor.white
            var x = (box.width - rowW) / 2
            for k in 0..<discs { drawChip(ink, CGRect(x: x + CGFloat(k) * 0.6 * chipD, y: rowY + (s.lineS - chipD) / 2, width: chipD, height: chipD), scale: s.scale) }
            if discs > 0 { x += chipD + CGFloat(discs - 1) * 0.6 * chipD + 3 }
            if showChips {
                ink.text(countLine, s.ms, x: x, y: rowY, color: Self.gold, outline: true)
                x += countLine.width + gap
            }
            if rowCount == 1, let status { ink.text(status.line, s.ms, x: x, y: rowY, color: statusColor, outline: true) }
            if rowCount == 2, let status {
                ink.text(status.line, s.ms, x: (box.width - status.line.width) / 2, y: rowY + s.lineS, color: statusColor, outline: true)
            }
        }
        s.place(.sprite, seat: i, "", spriteRect.offsetBy(dx: box.minX, dy: box.minY))
        s.place(.name, seat: i, nameText, CGRect(x: box.minX + nameX, y: box.minY + nameY, width: nameLine.width, height: s.lineS), width: nameLine.width)
        if turn { s.place(.namePlate, seat: i, "", plate.offsetBy(dx: box.minX, dy: box.minY)) }
        let statusKind: Placed.Kind = seat.state == .playing ? .score : .state
        if rowCount > 0 {
            let left = box.minX + (box.width - (rowCount == 1 ? rowW : chipsW)) / 2
            if showChips { s.place(.chips, seat: i, countText, CGRect(x: left, y: box.minY + rowY, width: chipsW, height: s.lineS), width: chipsW) }
            if let status {
                if rowCount == 1 {
                    s.place(statusKind, seat: i, status.text, CGRect(x: left + (showChips ? chipsW + gap : 0), y: box.minY + rowY, width: status.line.width, height: s.lineS), width: status.line.width)
                } else {
                    s.place(statusKind, seat: i, status.text, CGRect(x: box.minX + (box.width - status.line.width) / 2, y: box.minY + rowY + s.lineS, width: status.line.width, height: s.lineS), width: status.line.width)
                }
            }
        }
        s.access.append(PlazaAccessibilityItem(frame: box, role: .staticText, label: l.plazaChipSeatLabel(name: seat.name, chips: seat.chips, score: i == 0 || PlazaChip.Shows.seatScore ? seat.score : nil), key: seat.id))
    }

    /// A hand of number tiles: cream with the number and a bottom band; grey when the number is not counted; a gold rim on a tile next to the card in the middle.
    private func drawHand(_ s: Scene, _ i: Int, pieces: [PlazaChipPiece], layout: PlazaChipTableLayout) {
        guard !pieces.isEmpty else { return }
        let area = layout.seats[i].hand
        let font = i == 0 ? s.body : s.small, metrics = i == 0 ? s.mb : s.ms
        let lineH = (metrics.ascender - metrics.descender).rounded()
        let signature = pieces.map { "\($0.label)\($0.cards.first ?? 0)\($0.counts)\($0.rim)\($0.frame.minX - area.minX),\($0.frame.minY - area.minY),\($0.frame.size)" }.joined(separator: ";")
        s.part("hand \(i == 0) \(signature)", area) { ink in
            for piece in pieces {
                let r = piece.frame.offsetBy(dx: -area.minX, dy: -area.minY)
                let radius = max(2, r.height * 0.16), bandH = max(2, (r.height * 0.2).rounded())
                ink.canvas.setShadow(PlazaShadow(offset: CGSize(width: 0, height: -0.5), blur: 1.5 * s.scale, color: PlazaColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.5)))
                ink.fill(r, piece.rim ? Self.gold : PlazaColor(hex: 0xFBF8EF), radius: radius)
                ink.canvas.setShadow(nil)
                let face = piece.rim ? r.insetBy(dx: 2, dy: 2) : r
                ink.canvas.saveState()
                ink.canvas.clip(toRoundedRect: ink.flip(face), radius: radius)
                ink.fill(face, piece.counts ? PlazaColor(hex: 0xFBF8EF) : PlazaColor(hex: 0xCFD3CF))
                ink.fill(CGRect(x: face.minX, y: face.maxY - bandH, width: face.width, height: bandH),
                         piece.counts ? PlazaChip.bandColor(piece.cards.first ?? PlazaChip.lowestCard) : PlazaColor(hex: 0x9CA09C))
                ink.canvas.restoreState()
                let line = s.line(piece.label, font)
                ink.text(line, metrics, x: face.midX - line.width / 2, y: face.minY + (face.height - bandH - lineH) / 2, color: piece.counts ? Self.ink : PlazaColor(hex: 0x6B6F6B))
            }
        }
        for piece in pieces { s.place(.tile, seat: i, piece.label, piece.frame, width: s.line(piece.label, font).width) }
    }

    // MARK: me

    /// My chips as a big chip with the count doubled when it fits, my score and the note. The score is never cut: one line, else two lines (the
    /// second "가져가면 51점"), else the compact "33점 → 51점"; what does not fit goes: the note's last lines before the score.
    private func drawMine(_ s: Scene, board: PlazaChipBoard, layout: PlazaChipTableLayout) {
        let l = s.l, m = layout.mine, me = board.seats[0], pad: CGFloat = 2
        let available = m.height - 2 * pad, width = m.width - 2 * pad
        let ifTaken = PlazaChip.Shows.scoreIfTaken ? board.mine?.scoreIfTaken : nil
        func fits(_ t: String) -> Bool { s.line(t, s.small).width <= width }
        var scores: [[String]] = [[l.plazaChipMyScore(now: me.score, ifTaken: ifTaken)]]
        if let ifTaken { scores.append([l.plazaChipMyScore(now: me.score, ifTaken: nil), l.plazaChipIfTaken(ifTaken)]) }
        scores.append([l.plazaChipMyScoreCompact(now: me.score, ifTaken: ifTaken)])
        scores.append([l.plazaChipMyScore(now: me.score, ifTaken: nil)])
        let fitting = scores.filter { $0.allSatisfy(fits) }
        let notes = board.note.map { s.words($0, width: width) } ?? []
        let countText = l.plazaChipCount(me.chips)
        let count = s.line(countText, s.body)
        // The doubled count when its row fits the width; then the first score form that fits the height with the whole note, else the note loses lines.
        var k: CGFloat = 1
        var score: [String] = fitting.last ?? scores.last ?? []
        var shownNotes = notes
        func plan(_ k: CGFloat) -> (score: [String], notes: [String])? {
            guard s.lineB * k <= available else { return nil }
            let allowed = Int((available - s.lineB * k) / s.lineS)
            for candidate in fitting where candidate.count + notes.count <= allowed { return (candidate, notes) }
            return nil
        }
        let rowFits: (CGFloat) -> Bool = { k in max(6, s.lineB * k - 2) + 4 + count.width * k <= width }
        if rowFits(2), let p = plan(2) { k = 2; score = p.score; shownNotes = p.notes }
        else if let p = plan(1) { score = p.score; shownNotes = p.notes }
        else {
            score = fitting.last ?? score
            let allowed = max(0, Int((available - s.lineB) / s.lineS))
            shownNotes = Array(notes.prefix(max(0, allowed - score.count)))
        }
        let big = s.lineB * k
        let d = max(6, big - 2)
        let rowW = d + 4 + count.width * k
        let lines = score + shownNotes
        let key = "mine \(countText) \(lines) \(k) \(chipKey)"
        s.part(key, m) { ink in
            self.drawChip(ink, CGRect(x: pad, y: pad + (big - d) / 2, width: d, height: d), scale: s.scale)
            ink.text(count, s.mb, x: pad + d + 4, y: pad, color: Self.gold, outline: true, magnify: k)
            var y = pad + big
            for (index, line) in lines.enumerated() {
                ink.text(s.line(line, s.small), s.ms, x: pad, y: y, color: index < score.count ? .white : PlazaColor(hex: 0xFFD2C4), outline: true)
                y += s.lineS
            }
        }
        s.place(.mineChip, countText, CGRect(x: m.minX + pad, y: m.minY + pad, width: rowW, height: big), width: rowW)
        var y = m.minY + pad + big
        for (index, line) in lines.enumerated() {
            let w = s.line(line, s.small).width
            s.place(index < score.count ? .mineScore : .mineNote, line, CGRect(x: m.minX + pad, y: y, width: w, height: s.lineS), width: w)
            s.access.append(PlazaAccessibilityItem(frame: CGRect(x: m.minX + pad, y: y, width: w, height: s.lineS), role: .staticText, label: line))
            y += s.lineS
        }
    }
}
