import Foundation
import Observation

/// How a point card is drawn. `plain` is the panel's own card (a gold body for a plus, a purple one for a minus); `items` is a Pokémon item
/// picture by item name for each sign, which shows once it has loaded (`PlazaAuctionModel.items`) and is the plain card until then.
enum PlazaAuctionPointArt: Equatable, Sendable { case plain, items(plus: String, minus: String) }

/// What the number auction table shows; the controller derives it after every game step.
struct PlazaAuctionBoard: Equatable {
    struct Seat: Equatable {
        var id: String
        var name: String
        var nameColor: PlazaColor
        var mon: TeamMonSummary
        /// The strip: the cards not yet revealed as played (a two-player opponent's removed cards stay). For me: my hand.
        var held: [Int]
        /// The point cards this seat took, in the order it took them.
        var taken: [Int]
        /// This round's card is down (face-down until the reveal).
        var played: Bool
        var state: State
        /// `away` is the controller's reading of the state's timeouts; the panel only draws what it is told.
        enum State: Equatable { case playing, away, left }
    }

    /// The reveal scene of one round. `cards` and `winner` are by board seat (0 is me); a card of 0 is none.
    struct Reveal: Equatable {
        var cards: [Int]
        var cancelled: Set<Int>
        var winner: Int?
        /// The point cards that were on the table, the card of this round last; the ones before it were carried over.
        var pot: [Int]
    }

    enum Center: Equatable {
        case countdown(Int)
        /// `pot`: the card of this round last, the cards carried over before it. `event` is the first guide row (the last reveal's sentence), `line`
        /// the second (what to do, who is awaited).
        case playing(pot: [Int], deckLeft: Int, event: String?, line: String, reveal: Reveal?)
        /// The headline first, then the ranks and the other lines, and last the close hint (never shed). An empty line is left out.
        case result(lines: [String])
    }

    /// Index 0 is me, at the bottom, then clockwise in seat order.
    var seats: [Seat]
    var center: Center
    var bar: PlazaTableBar?
    /// The card of my hand that is selected, and whether a click on a card plays it.
    var selected: Int?
    var canPlay: Bool
    var score: Int
    var twoPlayer: Bool
    var chatOpen: Bool
    var note: String?
    /// How many rounds have been revealed: the reveal's motion runs once, when this grew by exactly one.
    var revealed: Int
}

@MainActor @Observable final class PlazaAuctionModel {
    /// nil hides the panel.
    var board: PlazaAuctionBoard?
    /// The Korean species names by dex number, as they arrive.
    var names: [Int: String] = [:]
    /// The item pictures by item name, once loaded (for `PlazaAuctionPointArt.items`).
    var items: [String: PlazaImage] = [:]
}

/// The number auction table: a full-window overlay with a dark scrim and the felt table (layout ① of the approved mock), in the middle the point
/// card that is up (cards carried over lie behind it), the deck, the turn bar and a two-row guide, around the table each other seat (sprite, name,
/// where its card lies, a strip of the number cells it still holds, the point cards it took), and at the bottom my block and my hand of number
/// cards (face (다)). Everything is panel shapes and the apps' own pictures; each part is a picture of its own, cached, so a render draws only
/// what changed.
///
/// Motion (never under Reduce Motion): one reveal turns every played card over (`PlazaAuction.flipAnimation`) and flies the point card to the
/// winner's taken row (`flyStart`, `flyAnimation`). The clock runs only during that, only when `revealed` grew by exactly one; the bar, a bubble
/// and the badge never run it.
@MainActor final class PlazaAuctionTablePanel: PlazaPanel {
    let id = PlazaPanelID.auctionTable
    let anchor = PlazaPanelAnchor.fill
    let offset = CGPoint.zero
    var onChange: (() -> Void)?

    private let model: PlazaAuctionModel
    private let chat: PlazaTableChatModel
    private let pictures: PlazaPictureCache
    private let art: PlazaAuctionPointArt
    private let reduceMotion: () -> Bool
    private let clock: PlazaAnimationClock
    private var observer: PlazaChangeObserver?

    private static let gold = PlazaTablePlate.gold
    private static let ink = PlazaColor(hex: 0x2A2A2A)
    private static let guideColor = PlazaColor(srgbRed: 41 / 255, green: 88 / 255, blue: 104 / 255, alpha: 0.95)
    private static let cancelColor = PlazaColor(hex: 0xFF6B57, alpha: 0.75)
    /// Where a hand card's picture needs it to be at least wide: narrower, only the selected card carries one.
    static let pictureWidth: CGFloat = 32

    init(model: PlazaAuctionModel, chat: PlazaTableChatModel, icons: any PlazaIconSource, art: PlazaAuctionPointArt = PlazaAuction.pointArt,
         reduceMotion: @escaping () -> Bool = { PlatformPlaza.reduceMotion() }, clock: PlazaAnimationClock = PlazaAnimationClock(interval: 1.0 / 30)) {
        self.model = model
        self.chat = chat
        self.art = art
        pictures = PlazaPictureCache(source: icons)
        self.reduceMotion = reduceMotion
        self.clock = clock
        observer = PlazaChangeObserver(track: { _ = model.board; _ = model.names; _ = model.items; _ = chat.bubbles; _ = chat.missed; _ = chat.fieldOpen; _ = chat.logHeight; _ = chat.barHeight },
                                       changed: { [weak self] in self?.modelChanged() })
        pictures.onArrival = { [weak self] in self?.onChange?() }
        self.clock.onTick = { [weak self] in self?.beat() }
    }

    var isVisible: Bool { model.board != nil }
    var isAnimating: Bool { clock.isRunning }
    func didAppear() { pictures.forgetFailures() }

    /// Asks for each card's Pokémon once, so they are here when the hand comes up (the table opens with the game's 15 cards in hand).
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
            case sprite, name, score, state, cell, taken, takenNote, removedNote
            /// Where a seat's card lies: a back (empty text), a face (its number) or a word.
            case status
            case handCard
            case deck, deckCount, pot, carry, bar, seconds, range
            case event, line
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
        var layout: PlazaAuctionTableLayout?
        /// The countdown or result plate, as big as its content.
        var plate: CGRect?
        /// The seats drawn faded (away or left).
        var dimmed: Set<Int> = []
        /// The hand's cards that carry a picture.
        var handPictures: Set<Int> = []
        /// The name band of each hand card that shows a name: the whole name, its measured width and the band's room (not in `items`: it lies inside its card).
        var handNames: [Item] = []
        /// The reveal the render drew, and how far its motion was (0 without motion; flip and fly are settled then).
        var reveal: PlazaAuctionBoard.Reveal?
    }
    private(set) var placed = Placed()
    /// Where the last render drew the chat badge (nil: none).
    private(set) var placedBadge: CGRect?
    /// Member id → that bubble's `until`, for each bubble the last render had no room for (their line is in the chat log only). A plain property
    /// assigned once the render has decided, not observed state: the controller reads it on the game step and counts each such bubble once.
    private(set) var unplaced: [String: TimeInterval] = [:]
    /// How many times the bubbles were placed (tests).
    var placementRuns: Int { bubbleBoard.runs }
    /// The table closed: its verdicts are about bubbles that are gone.
    func forgetUnplaced() {
        unplaced = [:]
        bubbleBoard.forget()
    }

    // MARK: animation

    private var motionBeat: Int?
    /// The board the last `modelChanged` saw (an equal board never reaches it: `@Observable` does not notify for an equal value).
    private var before: PlazaAuctionBoard?
    /// Whether a render happened since the last beat: a beat nobody drew (no window, plaza hidden) ends the clock.
    private var drewSinceBeat = true
    private static var motionSeconds: TimeInterval { PlazaAuction.flyStart + PlazaAuction.flyAnimation }

    private func identity(_ image: PlazaImage?) -> Int { image.map { ObjectIdentifier($0).hashValue } ?? 0 }

    private func modelChanged() {
        defer { onChange?() }
        guard let board = model.board else {
            before = nil
            stopMotion()
            return
        }
        let previous = before
        before = board
        guard let previous else { return }   // the first board of a game is a start, not a step
        if board.revealed != previous.revealed { stopMotion() }
        if reduceMotion() { return }
        if board.revealed == previous.revealed + 1, case .playing(_, _, _, _, let reveal?) = board.center, reveal.cards.contains(where: { $0 != 0 }) {
            if !clock.isRunning { drewSinceBeat = true }
            clock.setRunning(true)
            motionBeat = clock.beats
        }
    }

    private func stopMotion() {
        motionBeat = nil
        clock.setRunning(false)
    }

    private func elapsed(since beat: Int) -> TimeInterval { Double(clock.beats - beat) * clock.interval }

    private func beat() {
        guard drewSinceBeat else {
            stopMotion()
            onChange?()
            return
        }
        drewSinceBeat = false
        if let m = motionBeat, elapsed(since: m) >= Self.motionSeconds - 1e-9 { stopMotion() }
        onChange?()
    }

    // MARK: layout

    private struct LayoutKey: Equatable { let viewport: CGSize, scale: CGFloat, seats: Int, corner: CGRect?, small: PlazaFontMetrics, body: PlazaFontMetrics, name: CGFloat }
    private var laidOut: (key: LayoutKey, layout: PlazaAuctionTableLayout)?

    /// The widest whole name of the Pokémon the hand cards show: the selected card is made wide enough for it.
    private func longestName(_ text: any PlazaTextEngine) -> CGFloat {
        (PlazaAuction.lowestCard...PlazaAuction.highestCard).compactMap { model.names[$0] }.map { text.line($0, font: .plaza(.small)).width }.max() ?? 0
    }

    private func layout(viewport: CGSize, scale: CGFloat, text: any PlazaTextEngine) -> PlazaAuctionTableLayout {
        let corner = PlazaTableChat.corner(viewport: viewport, barHeight: chat.barHeight, fieldOpen: chat.fieldOpen, logHeight: chat.logHeight)
        let key = LayoutKey(viewport: viewport, scale: scale, seats: max(1, model.board?.seats.count ?? 0), corner: corner,
                            small: text.metrics(.plaza(.small)), body: text.metrics(.plaza(.body)), name: longestName(text))
        if let laidOut, laidOut.key == key { return laidOut.layout }
        let made = PlazaAuctionTableLayout.make(viewport: viewport, seats: key.seats, scale: scale, text: text, corner: corner, selectedName: key.name)
        laidOut = (key, made)
        return made
    }

    func size(in viewport: CGSize, scale: CGFloat, text: any PlazaTextEngine) -> CGSize { model.board == nil ? .zero : viewport }

    // MARK: hits

    /// A card of my hand is hit by its number while I can play (or am away: a card then sends the return); the raised selected card first. Everything
    /// else is the table, and so is everything while a reveal's motion runs.
    func hit(_ point: CGPoint) -> PlazaPanelHit? {
        guard let board = model.board else { return nil }
        if let badge = placedBadge, badge.contains(point) { return PlazaPanelHit(action: "chat", index: nil) }
        if motionBeat != nil { return PlazaPanelHit(action: "table", index: nil) }
        if board.canPlay || board.seats.first?.state == .away {
            let cards = placed.items.filter { $0.kind == .handCard }
            let ordered = cards.filter { Int($0.text) == board.selected } + cards.filter { Int($0.text) != board.selected }
            if let card = ordered.first(where: { $0.frame.contains(point) }), let n = Int(card.text) { return PlazaPanelHit(action: "card", index: n) }
        }
        return PlazaPanelHit(action: "table", index: nil)
    }

    // MARK: drawing

    private let tablePictures = PlazaPanelPictures()
    private let bubbleBoard = PlazaTableBubbleBoard()

    /// What one render collects: the layers, the VoiceOver items and the placed frames.
    @MainActor private final class Scene {
        let scale: CGFloat, graphics: any PlazaGraphics, pictures: PlazaPanelPictures
        let tt: PlazaTableText
        let l = L(.ko)
        var small: PlazaFont { tt.small }
        var body: PlazaFont { tt.body }
        var ms: PlazaFontMetrics { tt.ms }
        var mb: PlazaFontMetrics { tt.mb }
        var lineS: CGFloat { tt.lineS }
        var lineB: CGFloat { tt.lineB }
        let u: CGFloat
        var layers: [PlazaPanelLayer] = []
        var access: [PlazaAccessibilityItem] = []
        var placed = Placed()

        init(scale: CGFloat, graphics: any PlazaGraphics, pictures: PlazaPanelPictures, u: CGFloat) {
            self.scale = scale
            self.graphics = graphics
            self.pictures = pictures
            self.u = u
            tt = PlazaTableText(graphics.text)
        }

        func snap(_ v: CGFloat) -> CGFloat { (v * scale).rounded() / scale }

        /// One picture of `size`, drawn once per `key`, shown in `frame` (a picture shown smaller than it was drawn is a moving one).
        func part(_ key: String, size: CGSize, frame: CGRect, _ draw: (PlazaTableInk) -> Void) {
            guard size.width > 0, size.height > 0, frame.width > 0, frame.height > 0 else { return }
            if let image = pictures.picture("\(key) \(size) \(scale)", size: size, scale: scale, graphics: graphics, { canvas in
                draw(PlazaTableInk(canvas: canvas, size: size))
            }) { layers.append(.image(image, frame: frame)) }
        }

        func part(_ key: String, _ frame: CGRect, _ draw: (PlazaTableInk) -> Void) { part(key, size: frame.size, frame: frame, draw) }

        func place(_ kind: Placed.Kind, seat: Int? = nil, _ text: String, _ frame: CGRect, width: CGFloat = 0) {
            placed.items.append(Placed.Item(kind: kind, seat: seat, text: text, frame: frame, textWidth: width))
        }

        func line(_ s: String, _ font: PlazaFont) -> PlazaTextLine { tt.line(s, font) }
        func words(_ s: String, width: CGFloat) -> [String] { tt.words(s, width: width) }
        func fit(_ s: String, width: CGFloat, _ font: PlazaFont? = nil) -> (text: String, line: PlazaTextLine) { tt.fit(s, width: width, font) }
    }

    /// What the reveal scene looks like at this moment: how far the flip is (1: settled) and whether the point card is still, flying (0...1) or gone.
    private struct Scenery {
        var reveal: PlazaAuctionBoard.Reveal?
        var flip: CGFloat = 1
        var fly: CGFloat?
        var arrived = false
    }

    private func scenery(_ board: PlazaAuctionBoard) -> Scenery {
        guard case .playing(_, _, _, _, let reveal?) = board.center else { return Scenery() }
        var s = Scenery(reveal: reveal)
        let t = motionBeat.map { elapsed(since: $0) }
        if let t { s.flip = min(1, t / PlazaAuction.flipAnimation) }
        guard reveal.winner != nil else { return s }
        guard let t else { s.arrived = true; return s }
        if t >= PlazaAuction.flyStart + PlazaAuction.flyAnimation - 1e-9 { s.arrived = true } else if t >= PlazaAuction.flyStart {
            s.fly = min(1, (t - PlazaAuction.flyStart) / PlazaAuction.flyAnimation)
        }
        return s
    }

    func render(scale: CGFloat, viewport: CGSize, graphics: any PlazaGraphics) -> PlazaPanelDrawing {
        guard let board = model.board else {
            unplaced = [:]
            return PlazaPanelDrawing()
        }
        drewSinceBeat = true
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

        let scene = scenery(board)
        s.placed.reveal = scene.reveal
        var flying: (value: Int, from: CGRect, to: CGRect, p: CGFloat)?
        var playing = false
        if case .playing(let pot, let deckLeft, let event, let line, let reveal) = board.center {
            playing = true
            let cards = reveal?.pot ?? pot
            drawDeck(s, layout, left: deckLeft)
            if let value = cards.last, !scene.arrived {
                if let p = scene.fly, let winner = reveal?.winner, layout.seats.indices.contains(winner) {
                    let taken = layout.seats[winner].taken, h = taken.height, w = h * PlazaAuctionTableLayout.pieceSize.width / PlazaAuctionTableLayout.pieceSize.height
                    flying = (value, layout.card, CGRect(x: taken.midX - w / 2, y: taken.midY - h / 2, width: w, height: h), p)
                } else {
                    drawPot(s, cards, layout: layout)
                }
            }
            if let bar = board.bar { drawBar(s, bar, layout: layout) }
            drawGuide(s, board: board, event: event ?? board.note, line: line, layout: layout)
        } else {
            drawPlate(s, board: board, layout: layout)
        }

        // The seats, my block and my hand.
        let seatSprites = board.seats.map { sprite($0.mon) }
        for i in board.seats.indices { drawSeat(s, i, board: board, layout: layout, sprite: seatSprites[i], scene: scene) }
        drawHand(s, board: board, layout: layout)
        if playing { drawRange(s, layout) }
        if let f = flying {
            let e = f.p * f.p * (3 - 2 * f.p)
            func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * e }
            let frame = CGRect(x: s.snap(mix(f.from.minX, f.to.minX)), y: s.snap(mix(f.from.minY, f.to.minY)), width: s.snap(mix(f.from.width, f.to.width)), height: s.snap(mix(f.from.height, f.to.height)))
            drawPointCard(s, f.value, size: layout.card.size, frame: frame)
        }

        // The chat bubbles at their seats and the badge. A bubble keeps clear of every other seat, my hand, the middle, the field's corner and the
        // badge; it may cover a neighbour's strip.
        let badgeFrame: CGRect? = !chat.fieldOpen && chat.missed > 0 ? PlazaTableChat.badge(viewport: viewport) : nil
        let corner = PlazaTableChat.corner(viewport: viewport, barHeight: chat.barHeight, fieldOpen: chat.fieldOpen, logHeight: chat.logHeight)
        let bubbles = bubbleBoard.place(chat: chat, seats: board.seats.indices.map { .init(id: board.seats[$0].id, box: layout.seats[$0].box) },
                                        centre: CGPoint(x: layout.felt.midX, y: layout.felt.midY), viewport: viewport, scale: scale, graphics: graphics, avoid: { i in
            var shapes: [[CGPoint]] = []
            for j in board.seats.indices where j != i { shapes.append(PlazaTableGeometry.corners(of: layout.seats[j].box)) }
            shapes.append(PlazaTableGeometry.corners(of: layout.hand))
            if playing { shapes += layout.centre } else { shapes.append(PlazaTableGeometry.corners(of: layout.result)) }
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

    // MARK: the middle

    /// A card's back: white border, blue with diagonal stripes; `label` rows are written over it.
    private func drawBack(_ ink: PlazaTableInk, _ all: CGRect, u: CGFloat, scale: CGFloat) {
        let radius = min(0.8 * u, all.width * 0.2), border = max(1, (0.3 * u).rounded())
        ink.canvas.setShadow(PlazaShadow(offset: CGSize(width: 0, height: -0.25 * u * scale), blur: 0.6 * u * scale, color: PlazaColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.45)))
        ink.fill(all, .white, radius: radius)
        ink.canvas.setShadow(nil)
        let inner = all.insetBy(dx: border, dy: border)
        ink.canvas.saveState()
        ink.canvas.clip(toRoundedRect: ink.flip(inner), radius: max(0, radius - border))
        ink.fill(inner, PlazaColor(hex: 0x3D6FB8))
        ink.canvas.translate(x: inner.midX, y: ink.size.height - inner.midY)
        ink.canvas.rotate(by: .pi / 4)
        ink.canvas.setFillColor(PlazaColor(hex: 0x315B9C))
        let band = max(2, 0.7 * u), reach = all.width + all.height
        var x = -reach
        while x < reach {
            ink.canvas.fill(CGRect(x: x, y: -reach, width: band, height: 2 * reach))
            x += 2 * band
        }
        ink.canvas.restoreState()
    }

    private func drawDeck(_ s: Scene, _ layout: PlazaAuctionTableLayout, left: Int) {
        let deck = layout.deck, label = s.l.plazaAuctionDeckLeft(left)
        s.part("deck", deck) { ink in self.drawBack(ink, CGRect(origin: .zero, size: deck.size), u: s.u, scale: s.scale) }
        s.place(.deck, "", deck)
        let count = s.fit(label, width: layout.deckCount.width)
        s.part("deckCount \(count.text)", layout.deckCount) { ink in
            ink.text(count.line, s.ms, x: (layout.deckCount.width - count.line.width) / 2, y: 0, color: .white, outline: true)
        }
        s.place(.deckCount, count.text, CGRect(x: layout.deckCount.midX - count.line.width / 2, y: layout.deckCount.minY, width: count.line.width, height: s.lineS), width: count.line.width)
    }

    /// The range of the point cards, in the table's gold over the pot's card: part of the table, so it stays for the whole round. It is drawn after
    /// the seats and the hand, and takes the first of its forms ("점수 카드 -5~+10", then "-5~+10") that keeps `clearance` from every part drawn; with
    /// neither it is left out (a seat's taken row late in a game can reach into its place in the smallest window).
    private func drawRange(_ s: Scene, _ layout: PlazaAuctionTableLayout) {
        let step = 0.9 * s.u
        let parts = s.placed.items.map(\.frame) + [layout.card.offsetBy(dx: -2 * step, dy: -2 * step).union(layout.card), layout.guide]
        let clear = PlazaAuctionTableLayout.clearance
        for text in [s.l.plazaAuctionRange(), s.l.plazaAuctionRangeNumbers()] {
            let line = s.line(text, s.small), w = ceil((line.width + 2) * s.scale) / s.scale
            let area = CGRect(x: s.snap(layout.range.midX - w / 2), y: layout.range.minY, width: w, height: layout.range.height)
            let frame = CGRect(x: layout.range.midX - line.width / 2, y: area.minY, width: line.width, height: s.lineS)
            guard parts.allSatisfy({ $0.minX >= frame.maxX + clear || frame.minX >= $0.maxX + clear || $0.minY >= frame.maxY + clear || frame.minY >= $0.maxY + clear }) else { continue }
            s.part("range \(text)", area) { ink in ink.text(line, s.ms, x: (area.width - line.width) / 2, y: 0, color: Self.gold, outline: true) }
            s.place(.range, text, frame, width: line.width)
            s.access.append(PlazaAccessibilityItem(frame: frame, role: .staticText, label: s.l.plazaAuctionRange()))
            return
        }
    }

    /// A point card of `size` drawn into `frame` (the card with its margin for the shadow is `size` plus 3 on every side, scaled with the frame).
    private func drawPointCard(_ s: Scene, _ value: Int, size: CGSize, frame: CGRect) {
        // `.items` draws the plain card until the item pictures are drawn (Task 11).
        let plus = value > 0
        let body = plus ? PlazaColor(hex: 0xF3D77A) : PlazaColor(hex: 0x5B3A8C)
        let panel = plus ? PlazaColor(hex: 0xFFF6D6) : PlazaColor(hex: 0xE7DCF6)
        let ink = plus ? PlazaColor(hex: 0x4A3505) : PlazaColor(hex: 0x2A1450)
        let label = PlazaAuction.label(value)
        let margin: CGFloat = 3
        let outer = CGSize(width: size.width + 2 * margin, height: size.height + 2 * margin)
        let k = frame.width / size.width
        let shown = CGRect(x: frame.minX - margin * k, y: frame.minY - margin * k, width: outer.width * k, height: outer.height * k)
        let line = s.line(label, s.body)
        s.part("point \(label) \(art)", size: outer, frame: shown) { canvas in
            let r = CGRect(x: margin, y: margin, width: size.width, height: size.height)
            let radius = r.width * 0.12, inset = max(2, (r.width * 0.08).rounded())
            canvas.canvas.setShadow(PlazaShadow(offset: CGSize(width: 0, height: -0.25 * s.u * s.scale), blur: 0.6 * s.u * s.scale, color: PlazaColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.45)))
            canvas.fill(r, body, radius: radius)
            canvas.canvas.setShadow(nil)
            let p = r.insetBy(dx: inset, dy: inset)
            canvas.fill(p, panel, radius: max(1, radius - inset / 2))
            // The largest whole magnification that still fits: the label is the largest thing on the table.
            var m: CGFloat = 1
            for candidate: CGFloat in [8, 7, 6, 5, 4, 3, 2] where line.width * candidate <= p.width - 4 && s.lineB * candidate <= p.height - 4 { m = candidate; break }
            canvas.text(line, s.mb, x: p.midX - line.width * m / 2, y: p.midY - s.lineB * m / 2, color: ink, magnify: m)
        }
    }

    /// The pot: the card that is up, the cards carried over behind it and the note beside them.
    private func drawPot(_ s: Scene, _ pot: [Int], layout: PlazaAuctionTableLayout) {
        guard let value = pot.last else { return }
        let card = layout.card, step = 0.9 * s.u
        let carried = Array(pot.dropLast().suffix(2))
        for (k, c) in carried.enumerated() {
            let d = CGFloat(carried.count - k) * step
            drawPointCard(s, c, size: card.size, frame: card.offsetBy(dx: -d, dy: -d))
        }
        drawPointCard(s, value, size: card.size, frame: card)
        let line = s.line(PlazaAuction.label(value), s.body)
        s.place(.pot, PlazaAuction.label(value), card, width: line.width)
        s.access.append(PlazaAccessibilityItem(frame: card, role: .staticText, label: s.l.plazaAuctionPotLabel(pot)))
        guard pot.count > 1 else { return }
        let note = s.l.plazaAuctionCarried(sum: pot.reduce(0, +)), area = layout.carry
        let rows = max(1, Int((area.height / s.lineS).rounded(.down)))
        var pieces = s.words(note, width: area.width)
        if pieces.count > rows { pieces = Array(pieces[..<(rows - 1)]) + [pieces[(rows - 1)...].joined(separator: " ")] }
        let fitted = pieces.map { s.fit($0, width: area.width) }
        s.part("carry \(fitted.map(\.text))", area) { ink in
            for (k, row) in fitted.enumerated() { ink.text(row.line, s.ms, x: 0, y: CGFloat(k) * s.lineS, color: Self.gold, outline: true) }
        }
        for (k, row) in fitted.enumerated() {
            s.place(.carry, row.text, CGRect(x: area.minX, y: area.minY + CGFloat(k) * s.lineS, width: row.line.width, height: s.lineS), width: row.line.width)
        }
    }

    private func drawBar(_ s: Scene, _ bar: PlazaTableBar, layout: PlazaAuctionTableLayout) {
        let u = s.u, g = PlazaAuctionTableLayout.self
        let segW = g.segmentSize.width * u, gap = g.segmentGap * u, segH = g.segmentSize.height * u
        let total = CGFloat(PlazaTableBar.segments) * segW + CGFloat(PlazaTableBar.segments - 1) * gap
        let strip = CGRect(x: layout.bar.minX, y: layout.bar.minY, width: min(total, layout.bar.width), height: layout.bar.height)
        s.part("bar \(bar.lit) \(bar.low)", strip) { ink in bar.draw(on: ink, segment: CGSize(width: segW, height: segH), gap: gap) }
        s.place(.bar, "\(bar.lit)", strip)
        guard bar.low else { return }
        let seconds = s.line("\(bar.lit)", s.small)
        let frame = CGRect(x: strip.maxX + g.secondsGap * u, y: layout.bar.minY, width: max(0, layout.bar.maxX - strip.maxX - g.secondsGap * u), height: layout.bar.height)
        s.part("seconds \(bar.lit)", frame) { ink in
            ink.text(seconds, s.ms, x: 0, y: (frame.height - s.lineS) / 2, color: PlazaColor(hex: 0xFF9D8F), outline: true)
        }
        s.place(.seconds, "\(bar.lit)", frame, width: seconds.width)
    }

    /// The guide (in the HUD's panel colour): the first row says what just happened (or the note), the second what to do. Rows are cut with "…"
    /// where the guide has no room; the first row breaks at spaces only.
    private func drawGuide(_ s: Scene, board: PlazaAuctionBoard, event: String?, line: String, layout: PlazaAuctionTableLayout) {
        let g = layout.guide
        var eventRows: [(text: String, line: PlazaTextLine)] = []
        if let event, !event.isEmpty {
            // The event is the information: it takes the second row too when it needs three, and the follow-up line gives that row up.
            let rows = max(1, Int((layout.guideEvent.height / s.lineS).rounded(.down)))
            var pieces = s.words(event, width: layout.guideEvent.width)
            let most = pieces.count > rows ? rows + 1 : rows
            if pieces.count > most { pieces = Array(pieces[..<(most - 1)]) + [pieces[(most - 1)...].joined(separator: " ")] }
            eventRows = pieces.map { s.fit($0, width: layout.guideEvent.width) }
        }
        // A third event row lies in the follow-up line's row.
        func rowOffset(_ k: Int) -> CGFloat { k < 2 ? CGFloat(k) * s.lineS : layout.guideLine.minY - layout.guideEvent.minY }
        let second = line.isEmpty || eventRows.count > 2 ? nil : s.fit(line, width: layout.guideLine.width)
        func local(_ r: CGRect) -> CGRect { r.offsetBy(dx: -g.minX, dy: -g.minY) }
        s.part("guide \(eventRows.map(\.text)) \(second?.text ?? "")", g) { ink in
            ink.fill(CGRect(origin: .zero, size: g.size), Self.guideColor, radius: 1.2 * s.u)
            for (k, row) in eventRows.enumerated() {
                ink.text(row.line, s.ms, x: local(layout.guideEvent).minX, y: local(layout.guideEvent).minY + rowOffset(k), color: .white)
            }
            if let second { ink.text(second.line, s.ms, x: local(layout.guideLine).minX, y: local(layout.guideLine).minY, color: Self.gold) }
        }
        for (k, row) in eventRows.enumerated() {
            s.place(.event, row.text, CGRect(x: layout.guideEvent.minX, y: layout.guideEvent.minY + rowOffset(k), width: row.line.width, height: s.lineS), width: row.line.width)
        }
        if let event, !eventRows.isEmpty { s.access.append(PlazaAccessibilityItem(frame: layout.guideEvent, role: .staticText, label: event)) }
        if let second {
            let frame = CGRect(x: layout.guideLine.minX, y: layout.guideLine.minY, width: second.line.width, height: s.lineS)
            s.place(.line, second.text, frame, width: second.line.width)
            s.access.append(PlazaAccessibilityItem(frame: frame, role: .staticText, label: line))
        }
    }

    // MARK: the plate (the countdown and the result)

    private func drawPlate(_ s: Scene, board: PlazaAuctionBoard, layout: PlazaAuctionTableLayout) {
        let l = s.l
        let content: PlazaTablePlate.Content
        switch board.center {
        case .countdown(let n): content = .countdown(n, note: l.plazaAuctionPickGuide)
        // An empty line has no group in the plate: left out here.
        case .result(let lines): content = .result(lines.filter { !$0.isEmpty })
        case .playing: return
        }
        let name = l.plazaAuctionGameName
        let laid = PlazaTablePlate.lay(head: name, content, in: layout.result, u: s.u, scale: s.scale, text: s.tt)
        guard !laid.isEmpty else { return }
        let plate = laid.plate, platePad = laid.pad, innerW = laid.innerWidth
        s.placed.plate = plate
        s.part(laid.key, plate) { ink in PlazaTablePlate.draw(laid, on: ink, text: s.tt) }
        let headFrame = CGRect(x: plate.minX + platePad + (innerW - laid.headWidth) / 2, y: plate.minY + platePad, width: laid.headWidth, height: laid.headHeight)
        s.place(.plateHead, laid.head, headFrame, width: laid.headWidth)
        s.access.append(PlazaAccessibilityItem(frame: headFrame, role: .staticText, label: name))
        for row in laid.rows { s.place(.plateRow, row.piece, row.frame.offsetBy(dx: plate.minX, dy: plate.minY), width: row.frame.width) }
        for (g, group) in laid.groups.enumerated() {
            let indices = laid.rows.indices.filter { laid.rows[$0].group == group }
            guard let first = indices.first, let last = indices.last else { continue }
            s.access.append(PlazaAccessibilityItem(frame: laid.rows[first].frame.union(laid.rows[last].frame).offsetBy(dx: plate.minX, dy: plate.minY), role: .staticText, label: laid.groupTexts[g]))
        }
    }

    // MARK: seats

    private func band(_ n: Int) -> PlazaColor { PlazaCardFace.bandColor(n, in: PlazaAuction.lowestCard...PlazaAuction.highestCard) }

    /// One cell of a strip: the number on cream over a colour band, or an empty slot.
    private func drawCell(_ s: Scene, _ ink: PlazaTableInk, _ r: CGRect, _ n: Int, held: Bool) {
        guard held else { return ink.fill(r, PlazaColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.28), radius: 2) }
        ink.fill(r, PlazaColor(hex: 0xFBF8EF), radius: 2)
        let bandH = max(2, (r.height * 0.18).rounded())
        ink.canvas.saveState()
        ink.canvas.clip(toRoundedRect: ink.flip(r), radius: 2)
        ink.fill(CGRect(x: r.minX, y: r.maxY - bandH, width: r.width, height: bandH), band(n))
        ink.canvas.restoreState()
        let line = s.line("\(n)", s.small)
        ink.text(line, s.ms, x: r.midX - line.width / 2, y: r.minY + (r.height - bandH - s.lineS) / 2, color: Self.ink)
    }

    private func pieceColors(_ label: String) -> (body: PlazaColor, text: PlazaColor) {
        if label.hasPrefix("+") { return (PlazaColor(hex: 0xF3D77A), PlazaColor(hex: 0x4A3505)) }
        if label.hasPrefix("-") { return (PlazaColor(hex: 0x5B3A8C), PlazaColor(hex: 0xE7DCF6)) }
        return (PlazaColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.4), .white)
    }

    private func drawSeat(_ s: Scene, _ i: Int, board: PlazaAuctionBoard, layout: PlazaAuctionTableLayout, sprite: PlazaImage?, scene: Scenery) {
        let l = s.l, seat = board.seats[i], ly = layout.seats[i], box = ly.box, mine = i == 0
        let faded = seat.state != .playing && !mine
        if faded { s.placed.dimmed.insert(i) }
        // The picture of the seat covers all its parts, also where large text pushes a part (a strip of three rows) below the box: nothing is clipped.
        let area = ([ly.sprite, ly.name, ly.status, ly.strip, ly.taken] + (ly.note == .zero ? [] : [ly.note])).reduce(box) { $0.union($1) }
        func local(_ r: CGRect) -> CGRect { r.offsetBy(dx: -area.minX, dy: -area.minY) }
        let nameFont = mine ? s.body : s.small, nameMetrics = mine ? s.mb : s.ms
        let name = s.fit(seat.name, width: ly.name.width, nameFont)
        let beside = !mine && ly.name.minX >= ly.sprite.maxX - 0.01
        let nameX = mine || beside ? ly.name.minX : ly.name.minX + (ly.name.width - name.line.width) / 2
        let nameY = ly.name.minY + (mine || beside ? max(0, (ly.name.height - (mine ? s.lineB : s.lineS)) / 2) : 0)
        let pieces = PlazaAuctionTableLayout.pieces(seat.taken, in: ly.taken, measure: { s.line($0, s.small).width })
        let score = mine ? l.plazaAuctionMyScore(board.score) : ""
        // My score wraps at its space into the rows the layout reserved ("지금" / "-15점"), whole.
        var scoreRows: [(text: String, line: PlazaTextLine)] = []
        if mine {
            let rows = max(1, Int((ly.strip.height / s.lineS).rounded()))
            var pieces = s.words(score, width: ly.strip.width)
            if pieces.count > rows { pieces = Array(pieces[..<(rows - 1)]) + [pieces[(rows - 1)...].joined(separator: " ")] }
            scoreRows = pieces.map { s.fit($0, width: ly.strip.width) }
        }
        let held = Set(seat.held)
        // The note wraps at spaces into the rows the layout reserved; a row is fitted only when one word is wider than the box.
        var noteRows: [(text: String, line: PlazaTextLine)] = []
        if !mine && board.twoPlayer {
            let rows = max(1, Int((ly.note.height / s.lineS).rounded()))
            var pieces = s.words(l.plazaAuctionRemovedNote, width: box.width)
            if pieces.count > rows { pieces = Array(pieces[..<(rows - 1)]) + [pieces[(rows - 1)...].joined(separator: " ")] }
            noteRows = pieces.map { s.fit($0, width: box.width) }
        }
        let key = "seat \(i) \(name.text) \(seat.nameColor) \(identity(sprite)) \(seat.state) \(seat.held) \(pieces.map(\.label)) \(scoreRows.map(\.text)) \(noteRows.map(\.text)) "
            + "\(local(ly.sprite)) \(local(ly.name)) \(local(ly.strip)) \(ly.stripRows) \(ly.stripGap) \(local(ly.taken)) \(local(ly.note)) \(layout.cell)"
        s.part(key, area) { ink in
            if faded { ink.canvas.setAlpha(0.45) }
            let spriteRect = local(ly.sprite)
            if let sprite {
                PlazaTableArt.drawFitted(sprite, in: ink.flip(spriteRect), on: ink.canvas, scale: s.scale)
            } else {
                ink.ellipse(spriteRect.insetBy(dx: spriteRect.width * 0.15, dy: spriteRect.height * 0.15), PlazaColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.2))
            }
            ink.text(name.line, nameMetrics, x: nameX - area.minX, y: nameY - area.minY, color: seat.nameColor, outline: true)
            if mine {
                for (k, row) in scoreRows.enumerated() { ink.text(row.line, s.ms, x: local(ly.strip).minX, y: local(ly.strip).minY + CGFloat(k) * s.lineS, color: Self.gold, outline: true) }
            } else {
                let cols = (PlazaAuction.highestCard + ly.stripRows - 1) / ly.stripRows
                for n in PlazaAuction.lowestCard...PlazaAuction.highestCard {
                    let k = n - 1
                    let r = CGRect(x: ly.strip.minX + CGFloat(k % cols) * (layout.cell.width + ly.stripGap), y: ly.strip.minY + CGFloat(k / cols) * (layout.cell.height + ly.stripGap),
                                   width: layout.cell.width, height: layout.cell.height)
                    drawCell(s, ink, local(r), n, held: held.contains(n))
                }
            }
            for piece in pieces {
                let r = local(piece.frame), colors = pieceColors(piece.label), line = s.line(piece.label, s.small)
                ink.fill(r, colors.body, radius: max(2, r.height * 0.2))
                ink.text(line, s.ms, x: r.midX - line.width / 2, y: r.minY + (r.height - s.lineS) / 2, color: colors.text)
            }
            for (k, row) in noteRows.enumerated() {
                ink.text(row.line, s.ms, x: local(ly.note).minX + (ly.note.width - row.line.width) / 2, y: local(ly.note).minY + CGFloat(k) * s.lineS, color: PlazaColor(hex: 0xCFE0E6), outline: true)
            }
        }
        s.place(.sprite, seat: i, "", ly.sprite)
        s.place(.name, seat: i, name.text, CGRect(x: nameX, y: nameY, width: name.line.width, height: mine ? s.lineB : s.lineS), width: name.line.width)
        for (k, row) in scoreRows.enumerated() {
            s.place(.score, seat: i, row.text, CGRect(x: ly.strip.minX, y: ly.strip.minY + CGFloat(k) * s.lineS, width: row.line.width, height: s.lineS), width: row.line.width)
        }
        if !mine {
            let cols = (PlazaAuction.highestCard + ly.stripRows - 1) / ly.stripRows
            for n in seat.held.sorted() where (PlazaAuction.lowestCard...PlazaAuction.highestCard).contains(n) {
                let k = n - 1
                let r = CGRect(x: ly.strip.minX + CGFloat(k % cols) * (layout.cell.width + ly.stripGap), y: ly.strip.minY + CGFloat(k / cols) * (layout.cell.height + ly.stripGap),
                               width: layout.cell.width, height: layout.cell.height)
                s.place(.cell, seat: i, "\(n)", r, width: s.line("\(n)", s.small).width)
            }
        }
        for piece in pieces { s.place(.taken, seat: i, piece.label, piece.frame, width: s.line(piece.label, s.small).width) }
        for (k, row) in noteRows.enumerated() {
            s.place(.removedNote, seat: i, row.text, CGRect(x: ly.note.minX + (ly.note.width - row.line.width) / 2, y: ly.note.minY + CGFloat(k) * s.lineS, width: row.line.width, height: s.lineS), width: row.line.width)
        }
        s.access.append(PlazaAccessibilityItem(frame: box, role: .staticText, label: l.plazaAuctionSeatLabel(name: seat.name, held: seat.held.count, taken: seat.taken, played: seat.played), key: seat.id))
        drawStatus(s, i, seat: seat, ly: ly, faded: faded, scene: scene)
    }

    /// Where a seat's card lies: face-down once played, its face during and after the reveal, else the seat's words ("picking", away, left).
    private func drawStatus(_ s: Scene, _ i: Int, seat: PlazaAuctionBoard.Seat, ly: PlazaAuctionTableLayout.Seat, faded: Bool, scene: Scenery) {
        let l = s.l, slot = ly.status, h = slot.height
        let backW = min(slot.width, h * PlazaAuctionTableLayout.downSize.width / PlazaAuctionTableLayout.downSize.height)
        let revealed = scene.reveal.flatMap { $0.cards.indices.contains(i) && $0.cards[i] != 0 ? $0.cards[i] : nil }
        if seat.played || revealed != nil {
            let n = revealed
            let faceUp = n != nil && scene.flip >= 0.5
            // The flip: the back narrows to nothing, then the face widens.
            let p = scene.flip, widthScale: CGFloat = p >= 1 ? 1 : max(0.1, (abs(1 - 2 * p) * 10).rounded() / 10)
            let number = n.map { s.line("\($0)", s.small) }
            let w = faceUp ? min(slot.width, max(backW, (number?.width ?? 0) + 6)) : backW
            let frame = CGRect(x: s.snap(slot.midX - w / 2), y: slot.minY, width: s.snap(w), height: h)
            let cancelled = faceUp && p >= 1 && n.map { scene.reveal?.cancelled.contains($0) ?? false } == true
            let rim = faceUp && p >= 1 && scene.reveal?.winner == i
            let margin: CGFloat = 2
            let outer = CGRect(x: frame.minX - margin, y: frame.minY - margin, width: frame.width + 2 * margin, height: frame.height + 2 * margin)
            let squeezed = CGRect(x: outer.midX - outer.width * widthScale / 2, y: outer.minY, width: outer.width * widthScale, height: outer.height)
            s.part("slot \(faceUp ? "\(n ?? 0)" : "back") \(cancelled) \(rim) \(faded)", size: outer.size, frame: squeezed) { ink in
                let r = CGRect(x: margin, y: margin, width: frame.width, height: frame.height)
                if faded { ink.canvas.setAlpha(0.45) }
                guard faceUp, let n, let number else { return self.drawBack(ink, r, u: s.u, scale: s.scale) }
                let radius = max(2, r.width * 0.16), bandH = max(1, min(3, ((r.height - s.lineS) / 2).rounded(.down)))
                ink.fill(r, PlazaColor(hex: 0xFBF8EF), radius: radius)
                ink.canvas.saveState()
                ink.canvas.clip(toRoundedRect: ink.flip(r), radius: radius)
                ink.fill(CGRect(x: r.minX, y: r.minY, width: r.width, height: bandH), self.band(n))
                ink.fill(CGRect(x: r.minX, y: r.maxY - bandH, width: r.width, height: bandH), self.band(n))
                ink.canvas.restoreState()
                ink.text(number, s.ms, x: r.midX - number.width / 2, y: r.minY + (r.height - s.lineS) / 2, color: Self.ink)
                if cancelled {
                    ink.canvas.setStrokeColor(Self.cancelColor)
                    for (a, b) in [(CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY)), (CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.minX, y: r.maxY))] {
                        ink.canvas.strokePath(PlazaPath(points: [CGPoint(x: a.x, y: ink.size.height - a.y), CGPoint(x: b.x, y: ink.size.height - b.y)]), lineWidth: 2, cap: .round)
                    }
                }
                if rim { ink.stroke(r.insetBy(dx: 0.5, dy: 0.5), Self.gold, radius: radius, width: 2) }
            }
            s.place(.status, seat: i, faceUp && p >= 1 ? "\(n ?? 0)" : "", frame)
            return
        }
        guard i > 0 || seat.state != .playing else { return }
        let words = seat.state == .away ? l.plazaAuctionAway : seat.state == .left ? l.plazaAuctionLeft : l.plazaAuctionPicking
        let fitted = s.fit(words, width: slot.width)
        let frame = CGRect(x: slot.midX - fitted.line.width / 2, y: slot.minY + (slot.height - s.lineS) / 2, width: fitted.line.width, height: s.lineS)
        s.part("words \(fitted.text) \(faded)", CGRect(x: slot.minX, y: frame.minY, width: slot.width, height: s.lineS)) { ink in
            if faded { ink.canvas.setAlpha(0.45) }
            ink.text(fitted.line, s.ms, x: (slot.width - fitted.line.width) / 2, y: 0, color: PlazaColor(hex: 0xCFE0E6), outline: true)
        }
        s.place(.status, seat: i, fitted.text, frame, width: fitted.line.width)
    }

    // MARK: my hand

    private func drawHand(_ s: Scene, board: PlazaAuctionBoard, layout: PlazaAuctionTableLayout) {
        guard let me = board.seats.first else { return }
        let hand = me.held.filter { (PlazaAuction.lowestCard...PlazaAuction.highestCard).contains($0) }.sorted()
        let frames = PlazaAuctionTableLayout.handCards(hand, selected: board.selected, in: layout.hand, rows: layout.handRows, card: layout.handCard, selectedCard: layout.selectedCard)
        let away = me.state == .away, active = board.canPlay || away
        for (n, frame) in frames {
            let isSelected = n == board.selected
            // The selected card of a hand too short for the number over the name is a wide card with the number beside the name.
            let side = isSelected && layout.selectedSide
            // A narrow card carries no picture, the selected one does when its height holds it.
            var picture = !side && (frame.width >= Self.pictureWidth || isSelected) ? sprite(Self.mon(n)) : nil
            var name = picture == nil && !side ? nil : model.names[n]
            // A card shows its picture and name only when the whole name fits its band; else number and colour bands only. The selected card is
            // made wide enough by the layout and always keeps its number and its whole name.
            let border = max(1, (frame.width * 0.04).rounded())
            let numberLine = s.line("\(n)", s.small)
            var band = CGRect(x: frame.minX + border + 1, y: frame.maxY - border - 1 - s.lineS, width: frame.width - 2 * border - 2, height: s.lineS)
            if side { band = CGRect(x: frame.minX + border + 3 + numberLine.width + 4, y: frame.midY - s.lineS / 2, width: frame.maxX - border - 1 - (frame.minX + border + 3 + numberLine.width + 4), height: s.lineS) }
            if let whole = name {
                let width = s.line(whole, s.small).width
                if width > band.width + 0.01 && !isSelected { picture = nil; name = nil } else { s.placed.handNames.append(Placed.Item(kind: .handCard, seat: nil, text: whole, frame: band, textWidth: width)) }
            }
            let margin: CGFloat = 3
            let outer = frame.insetBy(dx: -margin, dy: -margin)
            var face = PlazaCardFace.face(n, size: frame.size, margin: margin, picture: picture != nil, name: name != nil, text: s.tt)
            if picture != nil {
                // The picture drops where the card's height cannot hold it above the name (the number and the name stay).
                let air = max(2, (face.number.height * PlazaCardFace.numberAir).rounded())
                if face.inner.maxY - face.bottomBand - air - (face.number.maxY + air) <= 4 {
                    picture = nil
                    face = PlazaCardFace.face(n, size: frame.size, margin: margin, picture: false, name: name != nil, text: s.tt)
                }
            }
            if picture != nil { s.placed.handPictures.insert(n) }
            let sideBand = self.band(n)
            s.part("hand \(n) \(identity(picture)) \(name ?? "") \(isSelected) \(active) \(side)", outer) { ink in
                if !active { ink.canvas.setAlpha(0.55) }
                if side {
                    let r = face.card, radius = r.width * 0.12, inner = face.inner, thin: CGFloat = 2
                    ink.canvas.saveState()
                    ink.fill(r, .white, radius: radius)
                    ink.fill(inner, PlazaColor(hex: 0xFBF8EF), radius: max(0, radius - border))
                    ink.canvas.saveState()
                    ink.canvas.clip(toRoundedRect: ink.flip(inner), radius: max(0, radius - border))
                    ink.fill(CGRect(x: inner.minX, y: inner.minY, width: inner.width, height: thin), sideBand)
                    ink.fill(CGRect(x: inner.minX, y: inner.maxY - thin, width: inner.width, height: thin), sideBand)
                    ink.canvas.restoreState()
                    ink.text(numberLine, s.ms, x: inner.minX + 3, y: inner.midY - s.lineS / 2, color: PlazaColor(hex: 0x2A2A2A))
                    if let name { ink.text(s.line(name, s.small), s.ms, x: inner.minX + 3 + numberLine.width + 4, y: inner.midY - s.lineS / 2, color: PlazaColor(hex: 0x2A2A2A)) }
                    ink.canvas.restoreState()
                } else {
                    PlazaCardFace.draw(n, face, band: sideBand, picture: picture, name: name, widthScale: 1, u: s.u, scale: s.scale, on: ink, text: s.tt)
                }
                if isSelected { ink.stroke(face.card.insetBy(dx: 1, dy: 1), Self.gold, radius: face.card.width * 0.12, width: 2) }
            }
            let numberWidth = s.line("\(n)", s.body).width
            s.place(.handCard, "\(n)", frame, width: numberWidth)
            s.access.append(PlazaAccessibilityItem(frame: frame, role: .button, label: s.l.plazaAuctionHandLabel(card: n, name: name, selected: isSelected),
                                                   action: PlazaPanelHit(action: "card", index: n), key: "card \(n)", isEnabled: active))
        }
    }
}
