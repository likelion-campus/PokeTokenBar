#if os(Windows)
import CPlazaD2D
import Foundation
import WinSDK

/// Stage 6 Task 10: the HUD's panels in the plaza window (`plaza.panels`, `plaza.clicks`, `plaza.cover`, `plaza.photo`,
/// `plaza.wheel`, `plaza.hover`, `plaza.dpiPanels`, `plaza.sizes`). The window shows the controller's real panels over
/// FIXTURE data (sample teammates, board events and chat lines); clicks are real window messages (`SendMessage`) at the
/// pixel of each panel's own accessibility items; captures go to the artifact (`plaza-panels-*.png`).
extension WindowsSelftest {
    private static func pText(_ v: Double) -> String { String(format: "%.2f", v) }

    private static func pumpPanels(_ seconds: TimeInterval = 0.3) async { _ = await waitUntil(timeout: seconds) { false } }

    private static func packed(_ px: CGPoint) -> LPARAM { LPARAM((Int(px.y.rounded()) << 16) | (Int(px.x.rounded()) & 0xFFFF)) }

    private static func screenParam(_ hwnd: HWND, client px: CGPoint) -> LPARAM {
        var p = POINT(x: Int32(px.x.rounded()), y: Int32(px.y.rounded()))
        _ = ClientToScreen(hwnd, &p)
        return LPARAM(Int(UInt32(UInt16(truncatingIfNeeded: p.y)) << 16 | UInt32(UInt16(truncatingIfNeeded: p.x))))
    }

    @MainActor private static func wheelMessage(_ hwnd: HWND, _ delta: Int16, at px: CGPoint) {
        _ = SendMessageW(hwnd, 0x020A, WPARAM(UInt16(bitPattern: delta)) << 16, screenParam(hwnd, client: px))
    }

    /// A window point (points) as a client pixel.
    @MainActor private static func pixel(_ shell: WinPlazaWindow, _ p: CGPoint) -> CGPoint {
        let s = CGFloat(shell.dpiForTesting) / 96
        return CGPoint(x: p.x * s, y: p.y * s)
    }

    @MainActor private static func clickPixel(_ hwnd: HWND, _ px: CGPoint) {
        let l = packed(px)
        _ = SendMessageW(hwnd, 0x0200, 0, l)
        _ = SendMessageW(hwnd, 0x0201, 1, l)
        _ = SendMessageW(hwnd, 0x0202, 0, l)
    }

    /// The buttons of the panel's drawing (enabled ones carry an action, disabled ones none), as window points (the centre of each
    /// item). Items of a scroll area count only when their centre is inside the area's frame (the rest is scrolled out of sight).
    @MainActor private static func buttons(_ panels: WinPlazaPanels, _ id: PlazaPanelID) -> [(centre: CGPoint, hit: PlazaPanelHit?, enabled: Bool, label: String)] {
        guard let e = panels.entries[id] else { return [] }
        var out: [(CGPoint, PlazaPanelHit?, Bool, String)] = []
        var area: CGRect?
        for item in e.drawing.accessibility {
            if item.role == .scrollArea { area = item.frame; continue }
            guard item.action != nil || (item.role == .button && !item.isEnabled) else { continue }
            let hit = item.action
            let centre = CGPoint(x: item.frame.midX, y: item.frame.midY)
            if item.inScrollArea, let area, !area.contains(centre) { continue }
            out.append((CGPoint(x: e.frame.minX + centre.x, y: e.frame.minY + centre.y), hit, item.isEnabled, item.label))
        }
        return out
    }

    @MainActor static func plazaPanelChecks(_ r: Recorder, _ c: PlazaWindowController, _ shell: WinPlazaWindow, _ hwnd: HWND,
                                                    feed: TeamFeedStore) async {
        guard let panels = shell.panelsForTesting else {
            r.add("plaza.panels", false, "the window has no panel host")
            return
        }
        let b = c.overlayBindings
        let hud = b.hud
        let model = b.overlayModel
        let originalAction = hud.onAction
        defer { hud.onAction = originalAction }
        var log: [(PlazaPanelID, PlazaPanelHit)] = []

        // The scripted state: a banner, the guide unfolded, three teammates, a chat log, a board with events.
        func entry(_ i: Int, me: Bool = false, presence: PlazaPresence = .online) -> PlazaRosterEntry {
            PlazaRosterEntry(id: me ? "selftest-me" : "fixture-\(i)", nickname: me ? "selftest" : "Fixture \(i)", speciesID: 25 + i, speciesName: "Pikachu",
                             gender: nil, isShiny: i == 2, presence: presence, isMe: me)
        }
        let fixtureRoster = [entry(0, me: true), entry(1), entry(2, presence: .idle)]
        // ONE writer of the roster: the controller's 1 s focus tick (`refreshRoster`) rewrites the roster from its own empty session
        // whenever it differs from the fixture, so the tick is held (`plazaTickGate`) for the length of these checks and only this
        // selftest writes the fixture. (A 40 ms "keeper" task used to fight the tick; a read between the two saw tool count 0.)
        func seedRoster() async {
            b.rosterModel.entries = fixtureRoster
            await pumpPanels(0.3)
        }
        plazaTickGate.hold()
        defer { plazaTickGate.release() }
        b.rosterModel.entries = fixtureRoster
        for i in 0..<40 {
            b.chatLog.append(time: Date(timeIntervalSince1970: 1_800_000_000 + Double(i) * 60), name: i % 2 == 0 ? "Fixture 1" : "selftest",
                             text: "line \(i) 안녕하세요 hello world, a longer line that wraps around the log's width", color: PlazaColor(hex: 0x66CCFF))
        }
        if c.areShortcutsFolded { c.toggleShortcuts() }
        model.banner = "selftest banner 소식"
        await pumpPanels(0.5)
        // ev0 is the newest row and MINE; I have already given it a "cute", so that button is disabled; the others are enabled.
        let now = Date()
        let dayKey: String = PlazaActivity.dayKey(now)
        var seed: [TeamEvent] = []
        for i in 0..<14 {
            let author: String = i == 0 ? "selftest-me" : "a\(i % 3)"
            let nick: String = i == 0 ? "selftest" : "민수\(i % 3)"
            let when: Date = now.addingTimeInterval(-Double(i) * 60)
            seed.append(TeamEvent(id: "ev\(i)", authorID: author, authorNickname: nick, kind: .hatch, speciesID: 25, fromSpeciesID: nil,
                                  speciesName: "깨봉이", fromSpeciesName: nil, form: nil, isShiny: i == 3, nature: nil, rarity: .common,
                                  day: dayKey, occurredAt: when))
        }
        let inserted = feed.insert(seed).count
        _ = feed.insert(TeamReaction(id: "r-mine", eventID: "ev0", authorID: "selftest-me", authorNickname: "selftest", kind: .cute, text: nil, createdAt: now))
        let boardPanel = hud.panels.first(where: { $0.id == .board }) as? PlazaBoardPanel

        func shot(_ name: String) -> String {
            shell.drawForTesting()
            guard let rgba = shell.frameRGBAForTesting(), let ws = shell.surfaceForTesting?.windowStats else { return "\(name): no frame" }
            return "\(name) written=\(writeFrame(rgba, Int(ws.bufferWidth), Int(ws.bufferHeight), name))"
        }
        func ids() -> String { WinPlazaPanels.zOrder.filter { panels.entries[$0] != nil }.map { "\($0)" }.joined(separator: ",") }

        // plaza.panels: every panel shows in its state.
        var lines: [String] = []
        var ok = true
        func expect(_ state: String, present: [PlazaPanelID], absent: [PlazaPanelID] = [], png: String) async {
            b.rosterModel.entries = fixtureRoster
            await pumpPanels(0.35)
            let have = Set(panels.entries.keys)
            let missing = present.filter { !have.contains($0) }, extra = absent.filter { have.contains($0) }
            ok = ok && missing.isEmpty && extra.isEmpty
            lines.append("\(state): shown [\(ids())] missing \(missing) unexpected \(extra) \(shot(png))")
        }
        await expect("default (banner, guide unfolded, roster of 3, chat log of 40, minimap, clock, toggle)",
                     present: [.pills, .shortcuts, .roster, .chatLog, .minimap, .clock, .backgroundToggle], absent: [.menu, .board, .card, .photoFrame],
                     png: "plaza-panels-default.png")
        model.content = .memberMenu(PlazaMemberMenu(memberID: "fixture-1", nickname: "Fixture 1"))
        await expect("member menu", present: [.menu, .roster], png: "plaza-panels-member-menu.png")
        model.content = .campfireMenu(PlazaCampfireMenu(isJoin: false, minutes: [10, 25, 50], selection: 0))
        await expect("campfire menu", present: [.menu], png: "plaza-panels-campfire-menu.png")
        let me = TeamMemberState(memberID: "fixture-1", nickname: "Fixture 1", character: TeamMonSummary(speciesID: 25, isShiny: false, form: nil, speciesName: "피카츄", gender: nil),
                                 inPlaza: true, tile: nil, facing: nil, isWalking: false)
        var withActivity = me
        var activity = PlazaActivity(day: PlazaActivity.dayKey(Date()))
        activity.addSeconds(3 * 3600 + 25 * 60)
        activity.record(.firework)
        activity.record(.greeting)
        withActivity.activity = activity
        model.content = .card(.loading(me))
        await expect("card loading", present: [.card], png: "plaza-panels-card-loading.png")
        model.content = .card(.loaded(withActivity, TeamMemberProfile(memberID: me.memberID, nickname: "Fixture 1", current: me.character, dex: [])))
        await expect("card loaded with activity", present: [.card], png: "plaza-panels-card-loaded.png")
        model.content = .card(.failed(me))
        await expect("card without a record", present: [.card], png: "plaza-panels-card-failed.png")
        model.content = .board
        await expect("board (\(inserted) FIXTURE events)", present: [.board], png: "plaza-panels-board.png")
        model.content = .none
        c.toggleNameColorPicker()
        await expect("name colour picker", present: [.nameColorPicker, .backgroundToggle], png: "plaza-panels-picker.png")
        c.toggleNameColorPicker()
        await pumpPanels(0.3)
        // The berry five table over an 8-seat FIXTURE board: the capture shows the rotated cards; `plaza.berryCost` reports (it is not a budget)
        // the mean render after a flip +1.
        let berrySeats: [PlazaBerryBoard.Seat] = (0..<8).map { i in
            PlazaBerryBoard.Seat(id: "berry\(i)", name: "Fixture \(i)", nameColor: PlazaColor(hex: 0xFF8A80),
                                 mon: TeamMonSummary(speciesID: 25 + i, isShiny: false, form: nil, speciesName: nil, gender: nil), score: i % 4,
                                 deckLeft: 10 + i, top: PlazaBerry.Card(berry: PlazaBerry.Berry.allCases[i % 4], count: 1 + i % 5), under: 2, isPlaying: true)
        }
        // Every seat's top card changes with `flip`, so each cost render draws new card pictures (the panel keeps what it drew for the same cards).
        func berryBoard(flip: Int) -> PlazaBerryBoard {
            var seats = berrySeats
            for i in seats.indices {
                seats[i].top = PlazaBerry.Card(berry: PlazaBerry.Berry.allCases[(i + flip) % 4], count: 1 + (i + flip) % 5)
            }
            return PlazaBerryBoard(seats: seats, center: .playing(event: nil), flip: flip, flippedSeat: flip % 8, ring: nil, wrong: false)
        }
        c.setBerryBoardForTesting(berryBoard(flip: 3))
        // The capture shows the table chat: one bubble at a seat and the badge (two lines that had no bubble). FIXTURE text.
        c.tableChat.show("Fixture line", by: "berry1", at: PlazaBerry.uptime())
        c.tableChat.miss()
        c.tableChat.miss()
        await expect("berry table with a bubble and the chat badge", present: [.berryTable], png: "plaza-berry-five.png")
        c.tableChat.clear()   // the cost report below is the table alone, as before
        if let table = hud.panels.first(where: { $0.id == .berryTable }) {
            var spent = 0.0
            for k in 0..<100 {
                c.setBerryBoardForTesting(berryBoard(flip: 4 + k))
                let t0 = Date()
                _ = table.render(scale: hud.scale, viewport: hud.viewport, graphics: hud.graphics)
                spent += Date().timeIntervalSince(t0)
                // Let the observer and the HUD take this step before the next one (the render above ran before them, on cards not drawn yet).
                for _ in 0..<20 { await Task.yield() }
            }
            r.add("plaza.berryCost", true, "FIXTURE 8-seat board, mean of 100 renders after a flip +1: \(pText(spent * 10)) ms (a report, not a budget)")
        } else {
            r.add("plaza.berryCost", false, "the controller's HUD has no berry table panel")
        }
        c.setBerryBoardForTesting(nil)
        await pumpPanels(0.3)
        // The chip pass table over a 7-seat FIXTURE board (the capture shows the hands, the pot, my block and the guide's buttons; my hidden card 26
        // sits in my hand next to the 27 it makes a run with, and every other seat's lies face down); `plaza.chipCost` reports (it is not a budget)
        // the mean render after a step +1 (a take: one seat's hand, its chips and the pot change).
        func chipBoard(step: Int, center: PlazaChipBoard.Center? = nil) -> PlazaChipBoard {
            let l = L(.ko)
            var hands: [[Int]] = [[12, 13, 14, 27], [4, 30], [8, 19], [5, 22, 23], [9, 31], [16], [24]]
            let taker = step % 7
            if step > 0 { hands[taker].append(100 + step) }
            let seats = (0..<7).map { i in
                PlazaChipBoard.Seat(id: "chip\(i)", name: i == 6 ? "Fixture with a long name" : "Fixture \(i)", nameColor: PlazaColor(hex: 0xFF8A80),
                                    mon: TeamMonSummary(speciesID: 25 + i, isShiny: false, form: nil, speciesName: nil, gender: nil), chips: 7 - i % 3,
                                    cards: hands[i], score: PlazaChip.score(cards: hands[i] + (i == 0 ? [26] : []), chips: 7 - i % 3), state: .playing,
                                    hidden: i == 0 ? .shown(26) : .faceDown)
            }
            let pot = 3 + step % 3
            return PlazaChipBoard(seats: seats, center: center ?? .playing(card: 21, pot: pot, deckLeft: 11, guide: l.plazaChipMyTurn, event: nil), turn: 0, bar: PlazaTableBar.make(left: 11),
                                  mine: PlazaChipBoard.Mine(canPass: true, pot: pot, scoreIfTaken: PlazaChip.score(cards: hands[0] + [26, 21], chips: 7 + pot)), chatOpen: false, note: nil,
                                  step: step, last: step > 0 ? PlazaChipBoard.Last(seat: taker, take: true, chips: pot, step: step) : nil)
        }
        // The fixture opens the table as a game does, so the controller suppresses what the berry table's open suppresses (the chat log, the minimap, the
        // clock, the guide, the toggle) and the close restores it.
        c.setChipBoardForTesting(chipBoard(step: 0))
        await expect("chip pass table with 7 seats", present: [.chipTable], png: "plaza-chip-pass.png")
        if let table = hud.panels.first(where: { $0.id == .chipTable }) {
            var spent = 0.0
            for k in 0..<100 {
                c.setChipBoardForTesting(chipBoard(step: 1 + k))
                let t0 = Date()
                _ = table.render(scale: hud.scale, viewport: hud.viewport, graphics: hud.graphics)
                spent += Date().timeIntervalSince(t0)
                for _ in 0..<20 { await Task.yield() }
            }
            r.add("plaza.chipCost", true, "FIXTURE 7-seat board, mean of 100 renders after a step +1: \(pText(spent * 10)) ms (a report, not a budget)")
        } else {
            r.add("plaza.chipCost", false, "the controller's HUD has no chip table panel")
        }
        // The same table at the result (a FIXTURE board): every seat's hidden card is turned up in its hand, and each rank line ends with it.
        do {
            let l = L(.ko)
            let turnedUp = [26, 3, 10, 33, 32, 15, 25]
            var revealed = chipBoard(step: 0)
            // The rank lines as a game writes them: lowest score first, the headline naming that seat.
            var ranks: [(score: Int, name: String, line: String)] = []
            for i in revealed.seats.indices {
                let seat = revealed.seats[i]
                let score = PlazaChip.score(cards: seat.cards + [turnedUp[i]], chips: seat.chips)
                revealed.seats[i].hidden = .shown(turnedUp[i])
                revealed.seats[i].score = score
                ranks.append((score, seat.name, l.plazaChipResultLine(name: seat.name, cards: score + seat.chips, chips: seat.chips, score: score, hidden: turnedUp[i])))
            }
            ranks.sort { $0.score < $1.score }
            revealed.center = .result(lines: [l.plazaChipWinner(nickname: ranks[0].name)] + ranks.map { $0.line } + [l.plazaChipRemoved([6, 29]), l.plazaChipCloseHint])
            revealed.turn = nil
            revealed.bar = nil
            revealed.mine = nil
            c.setChipBoardForTesting(revealed)
            await expect("chip pass result with the hidden cards turned up", present: [.chipTable], png: "plaza-chip-hidden.png")
            c.setChipBoardForTesting(chipBoard(step: 0))   // the table in play again, as the report below found it before this capture
            await pumpPanels(0.3)
        }
        hud.suppressed = []   // the invitation, the roster line and the banner below are what the next capture is about
        // The game's name in its places at 600x372 (a report with two captures): the invitation, the roster line and the result banner come together in
        // `plaza-chip-name.png`; the table's own head (the countdown plate) in `plaza-chip-name-table.png`. A piece is cut when the invitation leaves the
        // window, a one-line pill is shorter than its text, or the banner has a line wider than its pill.
        do {
            let l = L(.ko)
            let name = l.plazaChipGameName
            var original = RECT()
            _ = GetWindowRect(hwnd, &original)
            let f = WinPlazaWindow.frame(shell.dpiForTesting, Int32((600.0 * Double(shell.dpiForTesting) / 96).rounded()), Int32((372.0 * Double(shell.dpiForTesting) / 96).rounded()))
            _ = SetWindowPos(hwnd, nil, 0, 0, f.width, f.height, UINT(SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOMOVE))
            let savedBanner = model.banner, savedStatus = model.gameStatus
            c.setChipBoardForTesting(nil)
            c.setGameCardForTesting(PlazaGameView.Card(title: l.plazaGameCardTitle(host: "Fixture 1", game: name),
                                                       lines: l.plazaGameRules(.chip) + [l.plazaRecruitingOf(players: 3, of: PlazaGameKind.chip.maxPlayers, seconds: 24)],
                                                       buttons: [PlazaGameView.Button(label: l.plazaGameButtonJoin, action: "join"), PlazaGameView.Button(label: l.plazaGameButtonDecline, action: "decline")]))
            model.gameStatus = l.plazaChipStatus(cardsLeft: 11)
            model.banner = "\u{1F3C6} \(name) · Fixture 1 · Fixture 2"
            await pumpPanels(0.6)
            let viewport = hud.viewport
            var cut: [String] = []
            // The invitation must be there at the shot (the fixture stays until cleared); absent is a FAIL, not a skip.
            var invitationShown = true
            if let card = panels.entries[.gameCard] {
                if card.frame.minX < -1 || card.frame.maxX > viewport.width + 1 { cut.append("invitation \(card.frame)") }
            } else {
                invitationShown = false
                cut.append("invitation absent at the shot")
            }
            if let pills = hud.panels.first(where: { $0.id == .pills }) as? PlazaPillsPanel {
                for pill in pills.stack(in: viewport, scale: hud.scale, text: hud.graphics.text).pills {
                    let full = hud.graphics.text.line(pill.text, font: pill.style.font).width
                    let widest = pill.lines.map(\.line.width).max() ?? 0
                    if pill.lines.count == 1, widest + 0.5 < full { cut.append("one-line pill (\(Int(widest)) of \(Int(full)))") }
                    if pill.lines.count > 1, widest > PlazaPanelStyle.bannerWidth - 2 * pill.style.padding.width + 0.5 { cut.append("banner line (\(Int(widest)))") }
                }
            }
            let piecesShot = shot("plaza-chip-name.png")
            model.gameStatus = savedStatus
            model.banner = savedBanner
            c.setGameCardForTesting(nil)
            c.setChipBoardForTesting(chipBoard(step: 0, center: .countdown(3)))
            await pumpPanels(0.6)
            var head = "no head drawn"
            if let table = hud.panels.first(where: { $0.id == .chipTable }) as? PlazaChipTablePanel, let item = table.placed.items.first(where: { $0.kind == .plateHead }) {
                head = "head \"\(item.text == name ? "whole" : "shortened")\" (text \(Int(item.textWidth)), frame \(item.frame))"
                if item.text != name { cut.append("table head") }
            }
            let headShot = shot("plaza-chip-name-table.png")
            c.setChipBoardForTesting(nil)
            hud.suppressed = []
            _ = SetWindowPos(hwnd, nil, original.left, original.top, original.right - original.left, original.bottom - original.top, UINT(SWP_NOZORDER | SWP_NOACTIVATE))
            await pumpPanels(0.5)
            r.add("plaza.chipName", invitationShown, "viewport \(Int(viewport.width))x\(Int(viewport.height)); cut pieces \(cut.count) \(cut); \(head); \(piecesShot); \(headShot) (a report, not a budget)")
        }
        c.setChipBoardForTesting(nil)
        hud.suppressed = []
        await pumpPanels(0.3)
        // The number auction table over a 6-seat FIXTURE board (the capture shows the strips, the pot, the taken rows, my block and my hand);
        // `plaza.auctionCost` reports (it is not a budget) the mean render after a step (a new pot, a card taken, a new selection).
        func auctionBoard(step: Int, center: PlazaAuctionBoard.Center? = nil) -> PlazaAuctionBoard {
            let l = L(.ko)
            let seats = (0..<6).map { i in
                PlazaAuctionBoard.Seat(id: "auction\(i)", name: i == 5 ? "Fixture with a long name" : "Fixture \(i)", nameColor: PlazaColor(hex: 0xFF8A80),
                                       mon: TeamMonSummary(speciesID: 25 + i, isShiny: false, form: nil, speciesName: nil, gender: nil),
                                       held: Array(1...15).filter { $0 % 4 != i % 4 || step % 2 == 0 }, taken: i == step % 6 ? [8, -3, 10, step % 10 + 1] : [5, -2],
                                       played: i == 1 || i == 2, state: .playing)
            }
            return PlazaAuctionBoard(seats: seats, center: center ?? .playing(pot: [-3, step % 10 + 1], deckLeft: 8, event: nil, line: l.plazaAuctionPickGuide, reveal: nil),
                                     bar: PlazaTableBar.make(left: Double(4 + step % 8)), selected: 1 + step % 15, canPlay: true, score: 12, twoPlayer: false, chatOpen: false,
                                     note: nil, revealed: 3)
        }
        c.setAuctionBoardForTesting(auctionBoard(step: 0))
        await expect("number auction table with 6 seats", present: [.auctionTable], png: "plaza-number-auction.png")
        if let table = hud.panels.first(where: { $0.id == .auctionTable }) {
            var spent = 0.0
            for k in 0..<100 {
                c.setAuctionBoardForTesting(auctionBoard(step: 1 + k))
                let t0 = Date()
                _ = table.render(scale: hud.scale, viewport: hud.viewport, graphics: hud.graphics)
                spent += Date().timeIntervalSince(t0)
                for _ in 0..<20 { await Task.yield() }
            }
            r.add("plaza.auctionCost", true, "FIXTURE 6-seat board, mean of 100 renders after a step: \(pText(spent * 10)) ms (a report, not a budget)")
        } else {
            r.add("plaza.auctionCost", false, "the controller's HUD has no auction table panel")
        }
        hud.suppressed = []   // the invitation, the roster line and the banner below are what the next capture is about
        // The game's name in its places at 600x372 (a report with one capture, `plaza-auction-name.png`): the invitation, the roster line and the result
        // banner together; the table's own head (the countdown plate) is reported. A piece is cut when the invitation leaves the window, a one-line
        // pill is shorter than its text, a banner has a line wider than its pill, or the head is shortened.
        do {
            let l = L(.ko)
            let name = l.plazaAuctionGameName
            var original = RECT()
            _ = GetWindowRect(hwnd, &original)
            let f = WinPlazaWindow.frame(shell.dpiForTesting, Int32((600.0 * Double(shell.dpiForTesting) / 96).rounded()), Int32((372.0 * Double(shell.dpiForTesting) / 96).rounded()))
            _ = SetWindowPos(hwnd, nil, 0, 0, f.width, f.height, UINT(SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOMOVE))
            let savedBanner = model.banner, savedStatus = model.gameStatus
            c.setAuctionBoardForTesting(nil)
            c.setGameCardForTesting(PlazaGameView.Card(title: l.plazaGameCardTitle(host: "Fixture 1", game: name),
                                                       lines: ["Fixture rule line one", "Fixture rule line two, a little longer than the first", "Fixture rule line three",
                                                               l.plazaRecruitingOf(players: 3, of: PlazaAuction.maxPlayers, seconds: 24)],
                                                       buttons: [PlazaGameView.Button(label: l.plazaGameButtonJoin, action: "join"), PlazaGameView.Button(label: l.plazaGameButtonDecline, action: "decline")]))
            model.gameStatus = "\(name) Fixture status"
            model.banner = "\u{1F3C6} \(name) · Fixture 1 · Fixture 2"
            await pumpPanels(0.6)
            let viewport = hud.viewport
            var cut: [String] = []
            var invitationShown = true
            if let card = panels.entries[.gameCard] {
                if card.frame.minX < -1 || card.frame.maxX > viewport.width + 1 { cut.append("invitation \(card.frame)") }
            } else {
                invitationShown = false
                cut.append("invitation absent at the shot")
            }
            if let pills = hud.panels.first(where: { $0.id == .pills }) as? PlazaPillsPanel {
                for pill in pills.stack(in: viewport, scale: hud.scale, text: hud.graphics.text).pills {
                    let full = hud.graphics.text.line(pill.text, font: pill.style.font).width
                    let widest = pill.lines.map(\.line.width).max() ?? 0
                    if pill.lines.count == 1, widest + 0.5 < full { cut.append("one-line pill (\(Int(widest)) of \(Int(full)))") }
                    if pill.lines.count > 1, widest > PlazaPanelStyle.bannerWidth - 2 * pill.style.padding.width + 0.5 { cut.append("banner line (\(Int(widest)))") }
                }
            }
            let piecesShot = shot("plaza-auction-name.png")
            model.gameStatus = savedStatus
            model.banner = savedBanner
            c.setGameCardForTesting(nil)
            c.setAuctionBoardForTesting(auctionBoard(step: 0, center: .countdown(3)))
            await pumpPanels(0.6)
            var head = "no head drawn"
            if let table = hud.panels.first(where: { $0.id == .auctionTable }) as? PlazaAuctionTablePanel, let item = table.placed.items.first(where: { $0.kind == .plateHead }) {
                head = "head \"\(item.text == name ? "whole" : "shortened")\" (text \(Int(item.textWidth)), frame \(item.frame))"
                if item.text != name { cut.append("table head") }
            }
            c.setAuctionBoardForTesting(nil)
            hud.suppressed = []
            _ = SetWindowPos(hwnd, nil, original.left, original.top, original.right - original.left, original.bottom - original.top, UINT(SWP_NOZORDER | SWP_NOACTIVATE))
            await pumpPanels(0.5)
            r.add("plaza.auctionName", invitationShown, "viewport \(Int(viewport.width))x\(Int(viewport.height)); cut pieces \(cut.count) \(cut); \(head); \(piecesShot) (a report, not a budget)")
        }
        c.setAuctionBoardForTesting(nil)
        hud.suppressed = []
        await pumpPanels(0.3)
        r.add("plaza.panels", ok, "FIXTURE data; \(lines.joined(separator: "; ")); panel bitmaps \(panels.bitmapBytes / 1024) KB in \(panels.entries.count) panels; "
              + "board panel present: \(boardPanel != nil)")

        // plaza.clicks: a real click (WM_LBUTTONDOWN/UP) at the centre of every action item of every panel reaches its action.
        hud.onAction = { id, hit in log.append((id, hit)) }
        var clickLines: [String] = [], clicksOK = true
        func clickAll(_ id: PlazaPanelID) async {
            var matched = 0, total = 0, disabledActed = 0, disabledSeen = 0
            let items = buttons(panels, id)
            for item in items {
                log.removeAll()
                clickPixel(hwnd, pixel(shell, item.centre))
                total += 1
                if item.enabled, let hit = item.hit {
                    if log.contains(where: { $0.0 == id && $0.1 == hit }) { matched += 1 }
                } else {
                    disabledSeen += 1
                    // A disabled item may be taken (the inert "board" / "log" hits) but must not DO anything.
                    if log.contains(where: { $0.1.action != "board" && $0.1.action != "log" }) { disabledActed += 1 }
                }
            }
            let enabledCount = items.filter { $0.enabled && $0.hit != nil }.count
            clicksOK = clicksOK && total > 0 && matched == enabledCount && disabledActed == 0
            clickLines.append("\(id): \(matched)/\(enabledCount) enabled items acted, \(disabledSeen) disabled clicked and \(disabledActed) of them acted (\(total) items)")
        }
        for id in [PlazaPanelID.backgroundToggle, .shortcuts, .roster, .chatLog] { await clickAll(id) }
        c.toggleNameColorPicker()
        await pumpPanels(0.3)
        await clickAll(.nameColorPicker)
        c.toggleNameColorPicker()
        model.content = .memberMenu(PlazaMemberMenu(memberID: "fixture-1", nickname: "Fixture 1"))
        await pumpPanels(0.3)
        await clickAll(.menu)
        model.content = .board
        await pumpPanels(0.4)
        let boardItems = buttons(panels, .board)
        let boardEnabled = boardItems.filter { $0.enabled && $0.hit != nil }.count, boardDisabled = boardItems.filter { !$0.enabled }.count
        await clickAll(.board)
        clicksOK = clicksOK && boardEnabled >= 2 && boardDisabled >= 1   // the fixture really has enabled and disabled reactions
        clickLines.append("board fixture: \(boardEnabled) enabled and \(boardDisabled) disabled reaction buttons (one of them on my own event)")
        model.content = .card(.loaded(withActivity, TeamMemberProfile(memberID: me.memberID, nickname: "Fixture 1", current: me.character, dex: [])))
        await pumpPanels(0.3)
        let cardItems = buttons(panels, .card).count
        model.content = .none
        await pumpPanels(0.3)
        r.add("plaza.clicks", clicksOK, "real window messages at the item pixels: \(clickLines.joined(separator: "; ")); card action items \(cardItems)")

        // plaza.cover: with the card open (a full-window cover), the roster's own slot pixel takes no click and the card takes it.
        // `fault` leaves the card closed (a cover that does not cover): the check must then fail.
        func coverOnce(fault: Bool = false) async -> (ok: Bool, line: String, pixels: Int, intact: Bool) {
            await seedRoster()
            let rosterButtons = buttons(panels, .roster)
            model.content = fault ? PlazaOverlayContent.none : .card(.loading(me))
            await pumpPanels(0.35)
            log.removeAll()
            let intact = b.rosterModel.entries == fixtureRoster   // still the fixture: nothing else wrote the roster
            var coverOK = rosterButtons.filter({ $0.hit != nil }).count >= 2   // the fixture is still there
            for item in rosterButtons {
                clickPixel(hwnd, pixel(shell, item.centre))
                coverOK = coverOK && !log.contains { $0.0 == .roster } && panels.host(at: item.centre) == .card
            }
            let toggleButtons = buttons(panels, .backgroundToggle)
            log.removeAll()
            if let t = toggleButtons.first { clickPixel(hwnd, pixel(shell, t.centre)) }
            let aboveOK = log.contains { $0.0 == .backgroundToggle }
            model.content = .none
            await pumpPanels(0.3)
            return (coverOK && aboveOK && intact,
                    "card open: \(rosterButtons.count) roster pixels clicked, none reached the roster and the card hosts them: \(coverOK); "
                    + "the toggle above the cover still acts: \(aboveOK); roster tips suspended: \(panels.tips.isEmpty); fixture intact: \(intact)",
                    rosterButtons.count, intact)
        }
        let coverResult = await coverOnce()
        r.add("plaza.cover", coverResult.ok, coverResult.line)

        // plaza.photo: photo mode hides the Mac's set: not drawn, no click.
        let toggleButtons = buttons(panels, .backgroundToggle), rosterButtons = buttons(panels, .roster)
        let beforeCount = panels.drawList.count
        let beforeIDs = Set(panels.entries.keys).subtracting([.pills])
        shell.setHiddenPanels(WinPlazaPanels.hiddenInPhotoMode)
        model.isPhotoMode = true
        await pumpPanels(0.4)
        let drawnIDs = Set(panels.entries.keys).subtracting(WinPlazaPanels.hiddenInPhotoMode)
        log.removeAll()
        for item in toggleButtons { clickPixel(hwnd, pixel(shell, item.centre)) }
        for item in rosterButtons { clickPixel(hwnd, pixel(shell, item.centre)) }
        let hiddenClicks = log.count
        let photoShot = shot("plaza-panels-photo.png")
        let afterCount = panels.drawList.count
        shell.setHiddenPanels([])
        model.isPhotoMode = false
        await pumpPanels(0.4)
        r.add("plaza.photo", afterCount < beforeCount && hiddenClicks == 0 && Set(panels.entries.keys).subtracting([.pills]) == beforeIDs && afterCount == drawnIDs.count,
              "drawn panels \(beforeCount) -> \(afterCount) -> \(panels.drawList.count) after leaving; clicks on hidden panels: \(hiddenClicks); \(photoShot)")

        // plaza.wheel: the chat log (not a cover) takes the wheel while it can move and passes it on at its end; a cover swallows it.
        c.toggleChatLog()
        await pumpPanels(0.4)
        var wheelLine = ""
        var wheelOK = false
        if let chat = panels.entries[.chatLog], let logPanel = hud.panels.first(where: { $0.id == .chatLog }) as? PlazaChatLogPanel {
            let centre = pixel(shell, CGPoint(x: chat.frame.midX, y: chat.frame.midY))
            for _ in 0..<60 { wheelMessage(hwnd, -120, at: centre) }   // to the bottom
            await pumpPanels(0.2)
            let p0 = panels.counts.scrollsPassedOn
            let bottom = logPanel.scrollState.offset
            wheelMessage(hwnd, -120, at: centre)   // down at the bottom already: nothing to move, passed on
            let passedAtEnd = panels.counts.scrollsPassedOn - p0
            let stayed = logPanel.scrollState.offset == bottom
            wheelMessage(hwnd, 120, at: centre)    // up: the log moves by one notch (30 points)
            let up = logPanel.scrollState.offset
            wheelMessage(hwnd, 120, at: centre)
            let up2 = logPanel.scrollState.offset
            let moved = up < bottom && up2 < up && panels.counts.scrollsPassedOn - p0 == passedAtEnd
            wheelOK = passedAtEnd == 1 && stayed && moved && logPanel.scrollState.canScroll
            wheelLine = "chat log expanded (\(Int(chat.frame.width))x\(Int(chat.frame.height))): offset at the bottom \(bottom) (max \(logPanel.scrollState.maxOffset)); wheel down at its end passed on \(passedAtEnd) time(s) and left the offset: \(stayed); wheel up \(bottom) -> \(up) -> \(up2)"
        } else {
            wheelLine = "no chat log panel shown"
        }
        c.toggleChatLog()
        // the board is a cover: its wheel moves the list; at the end nothing goes on (swallowed), and the scene gets none
        var boardLine = "no board"
        var boardOK = false
        if let boardPanel {
            model.content = .board
            await pumpPanels(0.4)
            if let plate = panels.entries[.board] {
                let list = PlazaBoardStyle.list
                let centre = pixel(shell, CGPoint(x: plate.frame.minX + list.midX, y: plate.frame.minY + list.midY))
                let o0 = boardPanel.scrollState.offset
                wheelMessage(hwnd, -120, at: centre)
                await pumpPanels(0.2)
                let o1 = boardPanel.scrollState.offset
                for _ in 0..<40 { wheelMessage(hwnd, -120, at: centre) }
                await pumpPanels(0.2)
                let end = boardPanel.scrollState.offset
                let s0 = panels.counts.swallowed
                wheelMessage(hwnd, -120, at: centre)
                let swallowed = panels.counts.swallowed - s0
                let shotScrolled = shot("plaza-panels-board-scrolled.png")
                boardOK = o1 > o0 && end >= o1 && boardPanel.scrollState.isAtBottom && swallowed == 1
                boardLine = "board offset \(o0) -> \(o1) after one wheel notch, \(end) at the end (bottom \(boardPanel.scrollState.isAtBottom)); a wheel at the end was swallowed by the cover \(swallowed) time(s) and not passed on; \(shotScrolled)"
            }
            model.content = .none
        }
        r.add("plaza.wheel", wheelOK && boardOK, wheelLine + "; " + boardLine)

        // plaza.hover: the system tooltip of a roster slot after the mouse rests on it (TTM_GETTEXT; the popup is reported).
        // `fault` empties the roster (no slot, no tool): the check must then fail.
        func hoverOnce(fault: Bool = false, waitPopup: Bool = true) async -> (ok: Bool, line: String, tools: Int, intact: Bool) {
            b.rosterModel.entries = fault ? [] : fixtureRoster
            await pumpPanels(0.12)
            var hoverOK = false
            var hoverLine = "no tooltip tool"
            var tools = 0
            let intact = b.rosterModel.entries == (fault ? [] : fixtureRoster)
            if let tooltips = shell.tooltipsForTesting, let tip = panels.tips.first, let index = panels.tips.firstIndex(of: tip) {
                tooltips.setDelay(milliseconds: 80)
                let centre = pixel(shell, CGPoint(x: tip.frame.midX, y: tip.frame.midY))
                var screen = POINT(x: Int32(centre.x), y: Int32(centre.y))
                _ = ClientToScreen(hwnd, &screen)
                if onCI { _ = SetCursorPos(screen.x, screen.y) }
                let l = packed(centre)
                for _ in 0..<3 { _ = SendMessageW(hwnd, 0x0200, 0, l); await pumpPanels(0.05) }
                let text = tooltips.text(of: index)
                let count = tooltips.count, tipCount = panels.tips.count
                tools = count
                hoverOK = text == tip.text && count == tipCount && intact
                if waitPopup { _ = await waitUntil(timeout: 1.5) { tooltips.isShowing } }
                hoverLine = "tool \(index) of \(count): TTM_GETTEXT '\(text ?? "nil")' expected '\(tip.text)'; fixture intact: \(intact); popup showing after the rest: \(tooltips.isShowing), current tool \(tooltips.currentIndex.map(String.init) ?? "none") (reported, not judged: it needs the real cursor); rebuilds \(tooltips.rebuilds); focus stayed on the plaza: \(GetFocus() == hwnd || !onCI)"
            }
            return (hoverOK, hoverLine, tools, intact)
        }
        let hoverResult = await hoverOnce()
        r.add("plaza.hover", hoverResult.ok, hoverResult.line)

        // plaza.drawDrag / plaza.drawBoard / plaza.drawCost / plaza.drawWord: the drawing quiz's board in the drawer's state over FIXTURE text (the word is a fixture). The
        // controller's own game loop (1 s without a game) clears a board no game owns, so the board is set again until it is shown and the messages are
        // posted in one synchronous run right after (nothing else runs on the main actor in between). Everything is put back at the end.
        let quizText = L(.ko)
        let quizBoard = PlazaDrawBoard(head: quizText.plazaDrawHead(turn: 3, of: 6, drawer: nil), time: quizText.plazaDrawTime(seconds: 52), cover: nil,
                                       foot: .tools(word: "apple"), canDraw: true)
        let quizModel = c.drawModel
        let quizPanel = hud.panels.first(where: { $0.id == .drawBoard }) as? PlazaDrawPanel
        func showQuizBoard(_ canvas: PlazaDrawCanvas, board: PlazaDrawBoard) async -> WinPlazaPanels.Entry? {
            for _ in 0..<5 {
                quizModel.canvas = canvas
                quizModel.board = board
                await pumpPanels(0.35)
                if quizModel.board == board, let e = panels.entries[.drawBoard] { return e }
            }
            return nil
        }
        // The canvas image is the layer after the plate (the board has no cover here): its frame in panel points.
        func quizCanvasFrame(_ e: WinPlazaPanels.Entry) -> CGRect? {
            if case .image(_, let frame)? = e.drawing.layers.dropFirst().first { return frame }
            return nil
        }
        if let quizPanel, let entry = await showQuizBoard(PlazaDrawCanvas(), board: quizBoard), let canvasFrame = quizCanvasFrame(entry) {
            let fractions: [CGFloat] = [0.2, 0.4, 0.6, 0.8]
            let along = fractions.map { CGPoint(x: canvasFrame.minX + canvasFrame.width * $0, y: canvasFrame.minY + canvasFrame.height * $0) }   // panel points
            func quizPixel(_ p: CGPoint) -> CGPoint { pixel(shell, CGPoint(x: entry.frame.minX + p.x, y: entry.frame.minY + p.y)) }
            let first = packed(quizPixel(along[0]))
            _ = SendMessageW(hwnd, 0x0200, 0, first)
            _ = SendMessageW(hwnd, 0x0201, 1, first)
            for p in along.dropFirst() { _ = SendMessageW(hwnd, 0x0200, 1, packed(quizPixel(p))) }
            _ = SendMessageW(hwnd, 0x0202, 0, packed(quizPixel(along[along.count - 1])))
            let cellsUnder = along.compactMap { quizPanel.cell(at: $0) }
            let drawnUnder = cellsUnder.filter { quizModel.canvas[$0.x, $0.y] != 0 }.count
            let drawnTotal = quizModel.canvas.cells.filter { $0 != 0 }.count
            r.add("plaza.drawDrag", cellsUnder.count == along.count && drawnUnder == along.count && drawnTotal > along.count,
                  "WM_LBUTTONDOWN, \(along.count - 1) WM_MOUSEMOVE and WM_LBUTTONUP along the canvas diagonal (\(Int(canvasFrame.width))x\(Int(canvasFrame.height)) points): "
                  + "\(drawnUnder) of \(cellsUnder.count) cells under the points are inked, \(drawnTotal) inked cells in all")

            // plaza.drawBoard: the capture, with a sample drawing so the sheet is not empty.
            var sample = PlazaDrawCanvas()
            _ = sample.stroke(points: [0, 52, 95, 52], color: 8, width: 3)
            _ = sample.stroke(points: [20, 52, 20, 30, 50, 30, 50, 52], color: 1, width: 3)
            _ = sample.stroke(points: [16, 30, 35, 14, 54, 30], color: 2, width: 3)
            _ = sample.stroke(points: [78, 10, 78, 10], color: 4, width: 5)
            if let shown = await showQuizBoard(sample, board: quizBoard) {
                let picture = shot("plaza-draw-quiz.png")
                r.add("plaza.drawBoard", panels.entries[.drawBoard] != nil && quizModel.canvas == sample,
                      "FIXTURE drawing and word; board panel \(Int(shown.frame.width))x\(Int(shown.frame.height)) points at (\(Int(shown.frame.minX)), \(Int(shown.frame.minY))); \(picture)")

                // plaza.drawCost: the mean time of the panel's own redraw after a canvas change, over 100 changes (reported, not judged).
                let clock = ContinuousClock()
                var spent = Duration.zero
                for i in 0..<100 {
                    _ = quizModel.canvas.stroke(points: [i % 90, 5, i % 90, 6], color: 1 + i % 8, width: 1)
                    let t0 = clock.now
                    _ = quizPanel.render(scale: hud.scale, viewport: hud.viewport, graphics: hud.graphics)
                    spent += clock.now - t0
                }
                let micros = (Double(spent.components.seconds) * 1e6 + Double(spent.components.attoseconds) / 1e12) / 100
                r.add("plaza.drawCost", true, "mean of 100 redraws of the board after a canvas change: \(pText(micros / 1000)) ms (\(Int(micros)) us); reported, not a budget")
            } else {
                r.add("plaza.drawBoard", false, "the board did not stay on screen for the capture")
            }

            // plaza.drawWord: the six seconds after a turn on the machine that draws next: the finished drawing (the sample) under the band that names
            // the word, the drawer and the guesser, the next turn with the word the app picked (a fixture here) and the points under the canvas.
            let waitBoard = PlazaDrawBoard(head: quizBoard.head, time: quizText.plazaDrawTime(seconds: 4), cover: nil,
                                           foot: .lines([quizText.plazaDrawNextWord(word: "우산", seconds: 4),
                                                         quizText.plazaDrawResultPoints(solver: "지은", solverPoints: PlazaDraw.guessPoints, drawer: "민수",
                                                                                        drawerPoints: PlazaDraw.drawerPoints)]),
                                           canDraw: false, band: quizText.plazaDrawBandSolved(word: "오두막", drawer: "민수", solver: "지은"))
            if let shown = await showQuizBoard(sample, board: waitBoard) {
                let picture = shot("plaza-draw-quiz-word.png")
                r.add("plaza.drawWord", panels.entries[.drawBoard] != nil && quizModel.board == waitBoard,
                      "FIXTURE reveal band over the sample drawing; board panel \(Int(shown.frame.width))x\(Int(shown.frame.height)) points; \(picture)")
            } else {
                r.add("plaza.drawWord", false, "the board with the reveal band did not stay on screen for the capture")
            }
        } else {
            let why = "the board did not show (panel \(quizPanel != nil), entry \(panels.entries[.drawBoard] != nil))"
            r.add("plaza.drawDrag", false, why)
            r.add("plaza.drawBoard", false, "no capture: " + why)
            r.add("plaza.drawCost", false, "not measured: " + why)
            r.add("plaza.drawWord", false, "no capture: " + why)
        }
        quizModel.board = nil
        quizModel.canvas = PlazaDrawCanvas()
        await pumpPanels(0.4)


        // plaza.eyeGlyphs: which symbol font this machine has and what its candidate eye code points look like (one PNG each, to be read by eye).
        var surveyed = 0
        for code in Array(0xE7B0...0xE7B7) + Array(0xE880...0xE89F) + Array(0xED10...0xED1F) + [0xE8F4, 0xE8F5, 0xE7F7, 0xE9A9] {
            guard let scalar = Unicode.Scalar(UInt32(code)),
                  let g = WinPlazaSymbols.image(glyph: String(Character(scalar)), pointSize: 24, scale: 2, color: PlazaColor(srgbRed: 1, green: 1, blue: 1)),
                  let png = WinPlazaGraphics.shared.encodePNG(g.image) else { continue }
            try? png.write(to: selftestOutDirectory().appendingPathComponent("plaza-glyph-\(String(code, radix: 16, uppercase: true)).png"))
            surveyed += 1
        }
        r.add("plaza.eyeGlyphs", WinPlazaSymbols.installed != nil,
              "symbol font used: \(WinPlazaSymbols.installed.map { "\($0)" } ?? "none"); \(surveyed) candidate glyphs written as plaza-glyph-XXXX.png")

        // plaza.transparent: the background hidden (the toggle shows its other state); plaza.sizes: the minimum and a large window.
        c.cycleDisplayMode()   // mode 2 (UI hidden), then mode 3 (background hidden)
        c.cycleDisplayMode()
        await pumpPanels(0.5)
        let transparentShot = shot("plaza-panels-transparent.png")
        let toggleShown = panels.entries[.backgroundToggle] != nil
        c.cycleDisplayMode()   // mode 4, then back to mode 1
        c.cycleDisplayMode()
        await pumpPanels(0.4)
        r.add("plaza.transparent", toggleShown, "toggle still shown over the see-through window: \(toggleShown); \(transparentShot)")

        // plaza.uiHidden: the background toggle steps shown -> UI hidden -> background hidden -> both hidden -> shown (the Mac's four modes). The UI
        // modes hide `hiddenWithUI` and keep the pill and the banner; the capture is taken in the UI-hidden mode (only the pill left).
        let shownBefore = c.isBackgroundHidden || c.isUIHidden
        var modeLines: [String] = [], modesOK = !shownBefore
        var uiShot = ""
        for (step, want) in [(true, false), (false, true), (true, true), (false, false)].enumerated() {
            c.cycleDisplayMode()
            await pumpPanels(0.4)
            let uiOK = PlazaPanelID.hiddenWithUI.allSatisfy { hud.isShown($0) == !want.0 }
            let stateOK = c.isUIHidden == want.0 && c.isBackgroundHidden == want.1 && hud.isShown(.backgroundToggle) && hud.isShown(.pills)
            modesOK = modesOK && uiOK && stateOK
            modeLines.append("click \(step + 1): UI hidden \(c.isUIHidden) background hidden \(c.isBackgroundHidden) panels as wanted \(uiOK) pill and banner kept \(stateOK)")
            if step == 0 { uiShot = shot("plaza-ui-hidden.png") }
        }
        r.add("plaza.uiHidden", modesOK, "four clicks end back in mode 1 (everything shown); \(modeLines.joined(separator: "; ")); \(uiShot)")

        var original = RECT()
        _ = GetWindowRect(hwnd, &original)
        var sizeLines: [String] = [], sizesOK = true
        for (w, h, name) in [(600, 372, "plaza-panels-min.png"), (1600, 1000, "plaza-panels-large.png")] as [(Int32, Int32, String)] {
            let f = WinPlazaWindow.frame(shell.dpiForTesting, Int32((Double(w) * Double(shell.dpiForTesting) / 96).rounded()), Int32((Double(h) * Double(shell.dpiForTesting) / 96).rounded()))
            _ = SetWindowPos(hwnd, nil, 0, 0, f.width, f.height, UINT(SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOMOVE))
            await pumpPanels(0.5)
            let viewport = hud.viewport
            let allInside = panels.drawList.allSatisfy { d in d.frame.minX >= -1 && d.frame.minY >= -1 && d.frame.maxX <= viewport.width + 1 && d.frame.maxY <= viewport.height + 1 }
            let outside = WinPlazaPanels.zOrder.filter { id in
                guard let e = panels.entries[id] else { return false }
                return e.frame.minX < -1 || e.frame.minY < -1 || e.frame.maxX > viewport.width + 1 || e.frame.maxY > viewport.height + 1
            }
            sizesOK = sizesOK && (w == 600 ? Int(viewport.width) == 600 && Int(viewport.height) == 372 : viewport.width > 600) && !panels.drawList.isEmpty
            sizeLines.append("\(w)x\(h): outside the window \(outside), viewport \(Int(viewport.width))x\(Int(viewport.height)), \(panels.drawList.count) panels, all inside: \(allInside) \(shot(name))")
        }
        _ = SetWindowPos(hwnd, nil, original.left, original.top, original.right - original.left, original.bottom - original.top, UINT(SWP_NOZORDER | SWP_NOACTIVATE))
        await pumpPanels(0.5)
        r.add("plaza.sizes", sizesOK, sizeLines.joined(separator: "; "))

        // plaza.dpiPanels: a DPI change re-renders every shown panel once, at the new scale; the tooltip tools follow.
        // `fault` skips the DPI change itself but still expects its effects: the check must then fail.
        func dpiOnce(_ dpi: UInt32, fault: Bool = false, capture: Bool = true) async -> (ok: Bool, line: String, toolsOK: Bool, renders: Int, intact: Bool) {
            let shownCount = panels.entries.count
            let r0 = hud.renderCount, per0 = hud.renderCounts
            let shownIDs = Array(panels.entries.keys)
            var rect = original
            if !fault { _ = withUnsafeMutablePointer(to: &rect) { SendMessageW(hwnd, 0x02E0, WPARAM(dpi | (dpi << 16)), LPARAM(Int(bitPattern: $0))) } }
            await pumpPanels(0.5)
            let scale = CGFloat(dpi) / 96
            let rendered = hud.renderCount - r0
            // every shown panel rendered at the new scale at least once; more than 5 times would be a render storm (the roster and chat log
            // follow the changed content height once more: shared layout, not the host)
            let perPanel = shownIDs.map { (hud.renderCounts[$0] ?? 0) - (per0[$0] ?? 0) }
            let eachOK = perPanel.allSatisfy { $0 >= 1 && $0 <= 5 }
            let scales = panels.entries.values.allSatisfy { $0.scale == scale }
            let intact = b.rosterModel.entries == fixtureRoster   // one writer: still the fixture
            // The rectangles themselves, in client pixels at the new scale, worked out here from the panels' tips (a stale or unscaled tool fails).
            let expectedRects: [[Int32]] = panels.tips.map { t in
                [Int32(t.frame.minX * scale), Int32(t.frame.minY * scale), Int32((t.frame.maxX * scale).rounded(.up)), Int32((t.frame.maxY * scale).rounded(.up))]
            }
            let toolRects = shell.tooltipsForTesting?.tips.map(\.rect) ?? []
            let toolsOK = !expectedRects.isEmpty && toolRects == expectedRects && shell.tooltipsForTesting?.count == expectedRects.count
            let ok = scales && eachOK && toolsOK && hud.scale == scale && intact
            return (ok, "\(dpi) dpi: renders \(rendered) for \(shownCount) shown panels (per panel \(perPanel)), all at scale \(scale): \(scales), tool rectangles follow (\(expectedRects.count) tools, first \(expectedRects.first ?? [])): \(toolsOK), fixture intact: \(intact) \(capture ? shot("plaza-panels-\(dpi)dpi.png") : "")",
                    toolsOK, rendered, intact)
        }
        func dpiBack() async {
            var back = original
            _ = withUnsafeMutablePointer(to: &back) { SendMessageW(hwnd, 0x02E0, WPARAM(96 | (96 << 16)), LPARAM(Int(bitPattern: $0))) }
            await pumpPanels(0.3)
            _ = SetWindowPos(hwnd, nil, original.left, original.top, original.right - original.left, original.bottom - original.top, UINT(SWP_NOZORDER | SWP_NOACTIVATE))
            await pumpPanels(0.4)
        }
        b.rosterModel.entries = fixtureRoster
        await pumpPanels(0.3)
        var dpiLines: [String] = [], dpiOK = true
        for dpi: UInt32 in [120, 144] {
            let result = await dpiOnce(dpi)
            dpiOK = dpiOK && result.ok
            dpiLines.append(result.line)
        }
        await dpiBack()
        r.add("plaza.dpiPanels", dpiOK, dpiLines.joined(separator: "; "))

        if FlakeLoop.count > 0 {
            await flakeLoopPanels(r, c, b.rosterModel, fixtureRoster, cover: coverOnce, hover: hoverOnce,
                                  dpi: { dpi, fault in let x = await dpiOnce(dpi, fault: fault, capture: false); return (x.ok, x.toolsOK, x.renders, x.intact) },
                                  dpiBack: dpiBack)
        }
    }
}
#endif
