import AppKit
import XCTest
@testable import PokeTokenBar

/// Task 17w review item 10: what one render of the board (300 events) and of a card with a big dex costs, and what a change check costs.
/// Printed as `COST ...` lines; run with `-c release` for the numbers that matter.
@MainActor final class PlazaPanelCostTests: XCTestCase {
    private var dirs: [URL] = []
    override func tearDown() async throws { for d in dirs { try? FileManager.default.removeItem(at: d) }; dirs = [] }

    func testBoardWith300EventsAndACardWithABigDexCostPerRender() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PlazaPanelCostTests-\(UUID())")
        dirs.append(dir)
        let now = Date(timeIntervalSince1970: 1_793_400_000)
        let feed = TeamFeedStore(fileURL: dir.appendingPathComponent("team-feed.json"), myMemberID: "me", clock: { now })
        for i in 0..<300 {
            feed.insert(TeamEvent(id: "e\(i)", authorID: "a", authorNickname: "민수", kind: .hatch, speciesID: 25, fromSpeciesID: nil, speciesName: "포켓몬\(i)", fromSpeciesName: nil,
                                  form: nil, isShiny: i % 7 == 0, nature: nil, rarity: .common, day: "2026-10-30", occurredAt: now.addingTimeInterval(-3600 - Double(i) * 60)))
            if i % 3 == 0 { feed.insert(TeamReaction(id: "r\(i)", eventID: "e\(i)", authorID: "x\(i)", authorNickname: "친구", kind: .cute, text: nil, createdAt: now)) }
        }
        let model = PlazaOverlayModel()
        model.content = .board
        let board = PlazaBoardPanel(model: model, feed: feed, myMemberID: "me")
        board.scrollIndicator.isDisabled = true
        let g = PlatformPlaza.graphics
        let viewport = CGSize(width: 960, height: 640)
        _ = board.render(scale: 2, viewport: viewport, graphics: g)   // warm: wraps every row once
        let clock = ContinuousClock()
        func ms(_ d: Duration) -> Double { Double(d.components.attoseconds) / 1e15 + Double(d.components.seconds) * 1000 }
        var t0 = clock.now
        for _ in 0..<20 { _ = board.render(scale: 2, viewport: viewport, graphics: g) }
        let render = ms(clock.now - t0) / 20
        t0 = clock.now
        for _ in 0..<20 { _ = board.scroll(dx: 0, dy: -3, at: CGPoint(x: 170, y: 200)); _ = board.render(scale: 2, viewport: viewport, graphics: g) }
        let scrollStep = ms(clock.now - t0) / 20
        // A change check: the feed gained a reaction; what the panel does to find out is observed through one model change.
        let renders = board.renderCountForTesting
        t0 = clock.now
        for i in 0..<20 { feed.insert(TeamReaction(id: "n\(i)", eventID: "e1", authorID: "y\(i)", authorNickname: "친구\(i)", kind: .lol, text: nil, createdAt: now)); for _ in 0..<3 { await Task.yield() } }
        let change = ms(clock.now - t0) / 20
        print("COST board 300 events: render \(String(format: "%.2f", render)) ms, scroll step incl. render \(String(format: "%.2f", scrollStep)) ms, change detection per feed change \(String(format: "%.2f", change)) ms (renders seen \(board.renderCountForTesting - renders))")

        let m = TeamMemberState(memberID: "m", nickname: "민수", character: TeamMonSummary(speciesID: 6, isShiny: false, form: nil, speciesName: "리자몽", gender: nil),
                                inPlaza: true, tile: nil, facing: nil, isWalking: false)
        let dex = (0..<1000).map { TeamDexSpecies(speciesID: 100_000 + $0, form: nil, name: "종\($0)", rarity: $0 % 9 == 0 ? .legendary : .common, hasShiny: $0 % 5 == 0, hasNormal: true) }
        let cardModel = PlazaOverlayModel()
        cardModel.content = .card(.loaded(m, TeamMemberProfile(memberID: "m", nickname: "민수", current: m.character, dex: dex)))
        let card = PlazaCardPanel(model: cardModel, icons: PlazaStubIconSource())
        card.scrollIndicator.isDisabled = true
        _ = card.render(scale: 2, viewport: viewport, graphics: g)
        t0 = clock.now
        for _ in 0..<20 { _ = card.render(scale: 2, viewport: viewport, graphics: g) }
        let cardRender = ms(clock.now - t0) / 20
        t0 = clock.now
        for _ in 0..<20 { _ = card.scroll(dx: 0, dy: -3, at: CGPoint(x: 190, y: 380)); _ = card.render(scale: 2, viewport: viewport, graphics: g) }
        print("COST card 1000-species dex: render \(String(format: "%.2f", cardRender)) ms, scroll step incl. render \(String(format: "%.2f", ms(clock.now - t0) / 20)) ms")
    }

    /// What the berry five table costs at its worst size: 8 seats at the default window on a 2x screen, after a flip (the new card's picture is
    /// drawn, the rest comes from the cache) and on the beats of a flip's animation. The beat mean above 4 ms would put the clock at 20 a second.
    func testBerryTableRenderCost() async throws {
        @MainActor final class Pictures: PlazaIconSource {
            let image = PlazaImage(bitmap: PlazaBitmap(width: 96, height: 96, fill: PlazaRGBA(r: 240, g: 200, b: 60, a: 255)))
            func cachedIcon(speciesID: Int?) -> PlazaImage? { image }
            func icon(speciesID: Int?) async -> PlazaImage? { image }
            func sprite(speciesID: Int?, shiny: Bool, form: PokemonForm?) async -> PlazaImage? { image }
        }
        let model = PlazaBerryModel()
        for name in PlazaBerry.Berry.allCases.map(\.itemName) + [PlazaBerry.bellItem] {
            model.items[name] = PlazaImage(bitmap: PlazaBitmap(width: 32, height: 32, fill: PlazaRGBA(r: 200, g: 60, b: 60, a: 255)))
        }
        let clock = PlazaAnimationClock(interval: 1.0 / 30, schedule: { _, _ in {} })
        let chat = PlazaTableChatModel()
        let panel = PlazaBerryTablePanel(model: model, chat: chat, icons: Pictures(), reduceMotion: { false }, clock: clock)
        func board(flip: Int) -> PlazaBerryBoard {
            var b = PlazaBerryTablePanelTests.board(seats: 8, flip: flip, flippedSeat: flip % 8)
            for i in b.seats.indices { b.seats[i].top = PlazaBerry.Card(berry: PlazaBerry.Berry.allCases[(i + flip) % 4], count: 1 + (i + flip) % 5) }
            return b
        }
        let g = PlatformPlaza.graphics, viewport = CGSize(width: 960, height: 640)
        let clockNow = ContinuousClock()
        func ms(_ d: Duration) -> Double { Double(d.components.attoseconds) / 1e15 + Double(d.components.seconds) * 1000 }
        model.board = board(flip: 0)
        for _ in 0..<20 { await Task.yield() }
        _ = panel.render(scale: 2, viewport: viewport, graphics: g)   // warm: the table is drawn once
        var spent = Duration.zero
        for k in 1...200 {
            model.board = board(flip: k)
            for _ in 0..<20 { await Task.yield() }
            let t0 = clockNow.now
            _ = panel.render(scale: 2, viewport: viewport, graphics: g)
            spent += clockNow.now - t0
        }
        let flipMean = ms(spent) / 200
        spent = .zero
        var beats = 0
        var next = 1000
        while beats < 200 {
            if !panel.isAnimating {
                next += 1
                model.board = board(flip: next)
                for _ in 0..<20 { await Task.yield() }
            }
            clock.driveForTesting()
            let t0 = clockNow.now
            _ = panel.render(scale: 2, viewport: viewport, graphics: g)
            spent += clockNow.now - t0
            beats += 1
        }
        print("COST berry table: render after a flip \(String(format: "%.3f", flipMean)) ms, render on an animation beat \(String(format: "%.3f", ms(spent) / 200)) ms (mean of 200 each, 8 seats, 960x640 at 2x)")

        // Three bubbles showing: the beats reuse the placement, so a beat costs the table again and no more.
        for (seat, text) in [(0, "안녕하세요 모두들"), (3, "한 판 더 해요!"), (5, "아주 긴 한마디가 두 줄을 넘기고도 남아서 줄임표로 끝납니다 정말로요")] { chat.show(text, by: "m\(seat)", at: 1e9) }
        for _ in 0..<20 { await Task.yield() }
        let runsBefore = panel.placementRuns
        spent = .zero
        beats = 0
        while beats < 200 {
            if !panel.isAnimating {
                next += 1
                model.board = board(flip: next)
                for _ in 0..<20 { await Task.yield() }
            }
            clock.driveForTesting()
            let t0 = clockNow.now
            _ = panel.render(scale: 2, viewport: viewport, graphics: g)
            spent += clockNow.now - t0
            beats += 1
        }
        print("COST berry table with three bubbles: render on an animation beat \(String(format: "%.3f", ms(spent) / 200)) ms (mean of 200), bubble placements computed: \(panel.placementRuns - runsBefore) of \(beats) beats, \(panel.placedBubbles.count) placed")
    }

    /// What the chip pass table costs at its worst size: 7 seats at the default window on a 2x screen, after a step +1 (a take: the seat's hand
    /// and the pot change) and on the beats of the take's animation. The beat mean above 4 ms would put the clock at 20 a second.
    func testChipTableRenderCost() async throws {
        @MainActor final class Pictures: PlazaIconSource {
            let image = PlazaImage(bitmap: PlazaBitmap(width: 96, height: 96, fill: PlazaRGBA(r: 240, g: 200, b: 60, a: 255)))
            func cachedIcon(speciesID: Int?) -> PlazaImage? { image }
            func icon(speciesID: Int?) async -> PlazaImage? { image }
            func sprite(speciesID: Int?, shiny: Bool, form: PokemonForm?) async -> PlazaImage? { image }
        }
        let model = PlazaChipModel()
        for n in 3...35 { model.names[n] = "포켓몬\(n)" }
        let clock = PlazaAnimationClock(interval: 1.0 / 30, schedule: { _, _ in {} })
        let panel = PlazaChipTablePanel(model: model, chat: PlazaTableChatModel(), icons: Pictures(), reduceMotion: { false }, clock: clock)
        func board(step: Int) -> PlazaChipBoard {
            var hands = PlazaChipTablePanelTests.hands("late", seats: 7)
            let seat = step % 7
            hands[seat].append(100 + step)
            var b = PlazaChipTablePanelTests.board(seats: 7, hands: hands, card: 3 + step % 33, pot: step % 5, step: step,
                                                   last: PlazaChipBoard.Last(seat: seat, take: step % 2 == 0, chips: step % 5, step: step))
            b.seats[seat].chips = 1 + step % 9
            return b
        }
        let g = PlatformPlaza.graphics, viewport = CGSize(width: 960, height: 640)
        let clockNow = ContinuousClock()
        func ms(_ d: Duration) -> Double { Double(d.components.attoseconds) / 1e15 + Double(d.components.seconds) * 1000 }
        model.board = board(step: 0)
        for _ in 0..<20 { await Task.yield() }
        _ = panel.render(scale: 2, viewport: viewport, graphics: g)   // warm: the table is drawn once
        var spent = Duration.zero
        for k in 1...200 {
            model.board = board(step: k)
            for _ in 0..<20 { await Task.yield() }
            let t0 = clockNow.now
            _ = panel.render(scale: 2, viewport: viewport, graphics: g)
            spent += clockNow.now - t0
        }
        let stepMean = ms(spent) / 200
        spent = .zero
        var beats = 0
        var next = 1000
        while beats < 200 {
            if !panel.isAnimating {
                next += 1
                model.board = board(step: next)
                for _ in 0..<20 { await Task.yield() }
            }
            clock.driveForTesting()
            let t0 = clockNow.now
            _ = panel.render(scale: 2, viewport: viewport, graphics: g)
            spent += clockNow.now - t0
            beats += 1
        }
        print("COST chip table: render after a step \(String(format: "%.3f", stepMean)) ms, render on an animation beat \(String(format: "%.3f", ms(spent) / 200)) ms (mean of 200 each, 7 seats, 960x640 at 2x)")
    }

    /// What the number auction table costs at its worst size: 6 seats at 960x640 on a 2x screen, after a step (a new round: pot, hands and bar change)
    /// and on the beats of a reveal's motion (flip, then the fly). A beat mean above 4 ms would put the clock at 20 a second.
    func testAuctionTableRenderCost() async throws {
        @MainActor final class Pictures: PlazaIconSource {
            let image = PlazaImage(bitmap: PlazaBitmap(width: 96, height: 96, fill: PlazaRGBA(r: 240, g: 200, b: 60, a: 255)))
            func cachedIcon(speciesID: Int?) -> PlazaImage? { image }
            func icon(speciesID: Int?) async -> PlazaImage? { image }
            func sprite(speciesID: Int?, shiny: Bool, form: PokemonForm?) async -> PlazaImage? { image }
        }
        let model = PlazaAuctionModel()
        for n in 1...15 { model.names[n] = "포켓몬\(n)" }
        let clock = PlazaAnimationClock(interval: 1.0 / 30, schedule: { _, _ in {} })
        let panel = PlazaAuctionTablePanel(model: model, chat: PlazaTableChatModel(), icons: Pictures(), reduceMotion: { false }, clock: clock)
        func board(step: Int, reveal: Bool) -> PlazaAuctionBoard {
            var b = PlazaAuctionTablePanelTests.board(seats: 6, kind: reveal ? "reveal" : "late", revealed: step, selected: 2 + step % 4)
            b.score = step % 40
            b.seats[1 + step % 5].taken.append(1 + step % 10)
            return b
        }
        let g = PlatformPlaza.graphics, viewport = CGSize(width: 960, height: 640)
        let clockNow = ContinuousClock()
        func ms(_ d: Duration) -> Double { Double(d.components.attoseconds) / 1e15 + Double(d.components.seconds) * 1000 }
        model.board = board(step: 0, reveal: false)
        for _ in 0..<20 { await Task.yield() }
        _ = panel.render(scale: 2, viewport: viewport, graphics: g)   // warm: the table is drawn once
        var spent = Duration.zero
        for k in 1...200 {
            model.board = board(step: k, reveal: false)
            for _ in 0..<20 { await Task.yield() }
            let t0 = clockNow.now
            _ = panel.render(scale: 2, viewport: viewport, graphics: g)
            spent += clockNow.now - t0
        }
        let stepMean = ms(spent) / 200
        spent = .zero
        var beats = 0
        var next = 1000
        while beats < 200 {
            if !panel.isAnimating {
                next += 1
                model.board = board(step: next, reveal: true)
                for _ in 0..<20 { await Task.yield() }
            }
            clock.driveForTesting()
            let t0 = clockNow.now
            _ = panel.render(scale: 2, viewport: viewport, graphics: g)
            spent += clockNow.now - t0
            beats += 1
        }
        print("COST auction table: render after a step \(String(format: "%.3f", stepMean)) ms, render on an animation beat \(String(format: "%.3f", ms(spent) / 200)) ms (mean of 200 each, 6 seats, 960x640 at 2x)")
    }

    /// Both tables with the chat field open and three bubbles showing at the smallest window on a 2x screen: a beat reuses the placement, a render
    /// after a change of the corner lays everything out again. The chip table's layout (a shrink search with my block's place search in each build)
    /// is timed on its own.
    func testOpenFieldTableCost() async throws {
        @MainActor final class Pictures: PlazaIconSource {
            let image = PlazaImage(bitmap: PlazaBitmap(width: 96, height: 96, fill: PlazaRGBA(r: 240, g: 200, b: 60, a: 255)))
            func cachedIcon(speciesID: Int?) -> PlazaImage? { image }
            func icon(speciesID: Int?) async -> PlazaImage? { image }
            func sprite(speciesID: Int?, shiny: Bool, form: PokemonForm?) async -> PlazaImage? { image }
        }
        let g = PlatformPlaza.graphics, viewport = CGSize(width: 600, height: 372)
        let clockNow = ContinuousClock()
        func ms(_ d: Duration) -> Double { Double(d.components.attoseconds) / 1e15 + Double(d.components.seconds) * 1000 }
        let bubbles = [(1, "안녕하세요 모두들"), (3, "한 판 더 해요!"), (5, "아주 긴 한마디가 두 줄을 넘기고도 남아서 줄임표로 끝납니다 정말로요")]
        func open(_ chat: PlazaTableChatModel, lines: CGFloat) {
            chat.fieldOpen = true
            chat.barHeight = PlazaChipTablePanelTests.barHeight(g.text)
            chat.logHeight = lines
        }

        let berryModel = PlazaBerryModel(), berryChat = PlazaTableChatModel()
        let berry = PlazaBerryTablePanel(model: berryModel, chat: berryChat, icons: Pictures(), reduceMotion: { false })
        berryModel.board = PlazaBerryTablePanelTests.board(seats: 8)
        for (seat, text) in bubbles { berryChat.show(text, by: "m\(seat)", at: 1e9) }
        open(berryChat, lines: 52)
        for _ in 0..<20 { await Task.yield() }
        _ = berry.render(scale: 2, viewport: viewport, graphics: g)
        var t0 = clockNow.now
        for _ in 0..<200 { _ = berry.render(scale: 2, viewport: viewport, graphics: g) }
        let berryBeat = ms(clockNow.now - t0) / 200
        t0 = clockNow.now
        for k in 0..<100 { berryChat.logHeight = 40 + CGFloat(k % 3) * 10; _ = berry.render(scale: 2, viewport: viewport, graphics: g) }
        let berryChange = ms(clockNow.now - t0) / 100

        let chipModel = PlazaChipModel(), chipChat = PlazaTableChatModel()
        let chip = PlazaChipTablePanel(model: chipModel, chat: chipChat, icons: Pictures(), reduceMotion: { false })
        chipModel.board = PlazaChipTablePanelTests.board(seats: 7, hands: PlazaChipTablePanelTests.hands("late", seats: 7))
        for (seat, text) in bubbles { chipChat.show(text, by: "m\(seat)", at: 1e9) }
        open(chipChat, lines: 52)
        for _ in 0..<20 { await Task.yield() }
        _ = chip.render(scale: 2, viewport: viewport, graphics: g)
        t0 = clockNow.now
        for _ in 0..<200 { _ = chip.render(scale: 2, viewport: viewport, graphics: g) }
        let chipBeat = ms(clockNow.now - t0) / 200
        t0 = clockNow.now
        for k in 0..<100 { chipChat.logHeight = 40 + CGFloat(k % 3) * 10; _ = chip.render(scale: 2, viewport: viewport, graphics: g) }
        let chipChange = ms(clockNow.now - t0) / 100
        let corner = PlazaTableChat.corner(viewport: viewport, barHeight: PlazaChipTablePanelTests.barHeight(g.text), fieldOpen: true, logHeight: 52)
        t0 = clockNow.now
        for _ in 0..<20 { _ = PlazaChipTableLayout.make(viewport: viewport, seats: 7, scale: 2, text: g.text, corner: corner) }
        let layoutOpen = ms(clockNow.now - t0) / 20
        t0 = clockNow.now
        for _ in 0..<20 { _ = PlazaChipTableLayout.make(viewport: viewport, seats: 7, scale: 2, text: g.text, corner: nil) }
        let layoutClosed = ms(clockNow.now - t0) / 20
        print("COST open field, 3 bubbles, 600x372 at 2x: berry beat \(String(format: "%.3f", berryBeat)) ms, berry after a log-height change \(String(format: "%.3f", berryChange)) ms; chip beat \(String(format: "%.3f", chipBeat)) ms, chip after a log-height change \(String(format: "%.3f", chipChange)) ms; chip layout make open \(String(format: "%.3f", layoutOpen)) ms, closed \(String(format: "%.3f", layoutClosed)) ms")
    }

    /// The drawing quiz panel while a stroke is under way: one render after each canvas change at the default window on a 2x screen. The
    /// panel caps its change reports at 30 a second; this is what each of them costs.
    func testDrawBoardRenderCost() async throws {
        let model = PlazaDrawModel()
        model.board = PlazaDrawBoard(head: "그림 퀴즈 3/6 · 그리는 사람 민수", time: "⏱ 52", cover: nil, foot: .tools(word: "사과"), canDraw: true)
        let panel = PlazaDrawPanel(model: model, neighbours: { _, _ in [:] })
        let g = PlatformPlaza.graphics, viewport = CGSize(width: 960, height: 640)
        _ = panel.render(scale: 2, viewport: viewport, graphics: g)   // warm: the plate is drawn once
        let clock = ContinuousClock()
        func ms(_ d: Duration) -> Double { Double(d.components.attoseconds) / 1e15 + Double(d.components.seconds) * 1000 }
        let t0 = clock.now
        for i in 0..<200 {
            model.canvas.stroke(points: [i % 96, (i * 7) % 64], color: 1 + i % 8, width: 3)
            _ = panel.render(scale: 2, viewport: viewport, graphics: g)
        }
        let mean = ms(clock.now - t0) / 200
        print("COST draw board: render after a canvas change \(String(format: "%.3f", mean)) ms (mean of 200, 960x640 at 2x)")
    }
}
