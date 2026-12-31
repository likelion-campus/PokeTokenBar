import XCTest
@testable import PokeTokenBar

private func newCode() -> TeamCode {
    var rng = SystemRandomNumberGenerator()
    return TeamCode.generate(using: &rng)
}

@MainActor
private final class TestClock {
    var now = Date(timeIntervalSince1970: 1_793_242_800) // 2026-10-29 12:00 KST
    func advance(_ seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }
}

/// One simulated Mac: settings, feed, fake transport and the session on top.
@MainActor
private final class Node {
    let settings: TeamSettings
    let feed: TeamFeedStore
    let transport: FakeTeamTransport
    let session: TeamSession
    let nickname: String
    var memberID: String { settings.memberID }
    var bigEvents: [TeamEvent] = []
    var reactionsToMine: [(TeamReaction, TeamEvent)] = []
    var emotes: [(memberID: String, emote: TeamEmote)] = []
    var chats: [(memberID: String, text: String)] = []
    var loudChats: [String] = []
    var draws: [(memberID: String, draw: TeamDraw)] = []
    var paints: [(memberID: String, note: PlazaPaintNote)] = []

    static let pikachu = TeamMonSummary(speciesID: 25, isShiny: false, form: nil, speciesName: "Pikachu", gender: nil)
    static let eevee = TeamMonSummary(speciesID: 133, isShiny: true, form: nil, speciesName: "Eevee", gender: nil)

    init(_ name: String, hub: FakeTransportHub, clock: TestClock, code: TeamCode?, defaults: UserDefaults, feedURL: URL, enabled: Bool = true, stage: Int = 1) {
        nickname = name
        settings = TeamSettings(defaults: defaults)
        if let code { settings.code = code }
        settings.nickname = name
        settings.isEnabled = enabled
        feed = TeamFeedStore(fileURL: feedURL, myMemberID: settings.memberID, clock: { clock.now })
        transport = hub.makeTransport()
        let settings = settings
        let nickname = name
        session = TeamSession(settings: settings, feed: feed, transport: transport,
                              profileProvider: {
                                  TeamMemberProfile(memberID: settings.memberID, nickname: nickname, current: Node.pikachu,
                                                    dex: [TeamDexSpecies(speciesID: 25, form: nil, name: "Pikachu", rarity: .common,
                                                                         hasShiny: false, hasNormal: true)])
                              },
                              evolutionStage: { stage },
                              clock: { clock.now })
        session.onBigEvent = { [unowned self] in bigEvents.append($0) }
        session.onReactionToMine = { [unowned self] in reactionsToMine.append(($0, $1)) }
        session.onEmote = { [unowned self] in emotes.append(($0, $1)) }
        session.onChat = { [unowned self] in
            chats.append(($0, $1))
            if $2 { loudChats.append($1) }
        }
        session.onDraw = { [unowned self] in draws.append(($0, $1)) }
        session.onPaint = { [unowned self] in paints.append(($0, $1)) }
        session.applySettings()
    }

    var presencesSent: Int {
        transport.sentMessages { if case .presence = $0 { true } else { false } }
    }

    var expectedProfile: TeamMemberProfile {
        TeamMemberProfile(memberID: memberID, nickname: nickname, current: Node.pikachu,
                          dex: [TeamDexSpecies(speciesID: 25, form: nil, name: "Pikachu", rarity: .common,
                                               hasShiny: false, hasNormal: true)])
    }
}

/// A bare transport endpoint the test drives by hand (a peer with no session behind it).
@MainActor
private final class RawPeer {
    let transport: FakeTeamTransport
    var received: [TeamMessage] = []
    var peerID: TeamPeerID?

    init(hub: FakeTransportHub) {
        transport = hub.makeTransport()
        transport.start(code: newCode())
        transport.onMessage = { [unowned self] _, m in received.append(m) }
        transport.onPeerConnected = { [unowned self] peer, _ in peerID = peer }
    }

    func say(_ m: TeamMessage) { transport.send(m, to: peerID!) }

    func hello(memberID: String = UUID().uuidString, nickname: String = "Raw", version: Int = TeamWire.protocolVersion) {
        say(.hello(TeamHello(memberID: memberID, nickname: nickname, protocolVersion: version, current: Node.eevee)))
    }
}

@MainActor
final class TeamSessionTests: XCTestCase {
    private var hub: FakeTransportHub!
    private var clock: TestClock!
    private var code: TeamCode!
    private var dirs: [URL] = []

    override func setUp() async throws {
        hub = FakeTransportHub()
        clock = TestClock()
        code = newCode()
    }

    override func tearDown() async throws {
        for d in dirs { try? FileManager.default.removeItem(at: d) }
        dirs = []
    }

    private func makeDefaults() -> UserDefaults {
        let name = UUID().uuidString
        return TestDefaults.make(suite: name)
    }

    private func makeFeedURL() -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("TeamSessionTests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        dirs.append(dir)
        return dir.appendingPathComponent("team-feed.json")
    }

    private func node(_ name: String, code: TeamCode? = nil, enabled: Bool = true, stage: Int = 1) -> Node {
        Node(name, hub: hub, clock: clock, code: code ?? self.code, defaults: makeDefaults(), feedURL: makeFeedURL(), enabled: enabled, stage: stage)
    }

    private func hatch() -> CompanionTeamEvent { companion(.hatch) }

    private func companion(_ kind: TeamEventKind) -> CompanionTeamEvent {
        CompanionTeamEvent(kind: kind, speciesID: 25, fromSpeciesID: nil, speciesName: "Pikachu", fromSpeciesName: nil,
                           form: nil, isShiny: false, nature: nil, rarity: .common)
    }

    @discardableResult
    private func connect(_ a: Node, _ b: Node) -> FakeConnection { hub.connect(a.transport, to: b.transport) }

    // MARK: - News and reactions

    /// A full feed (300 events, 3000 reactions) synced to an empty Mac over two links at once (a duplicate link while one is
    /// being closed): every row arrives, none stopped by the per-link rate limit on synced frames.
    func testAFullFeedSyncsToAnEmptyMacOverDuplicateLinks() async {
        let a = node("A"), b = node("B")
        let c = Calendar.current.dateComponents([.year, .month, .day], from: clock.now)
        let day = String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
        let events = (0..<TeamFeedStore.maxEvents).map {
            TeamEvent(id: "e\($0)", authorID: "au0", authorNickname: "au", kind: .hatch, speciesID: 25, fromSpeciesID: nil,
                      speciesName: "Pikachu", fromSpeciesName: nil, form: nil, isShiny: false, nature: nil, rarity: .common,
                      day: day, occurredAt: clock.now.addingTimeInterval(-Double($0)))
        }
        _ = a.feed.insert(events)
        let kinds: [TeamReactionKind] = [.cute, .lol, .congrats]
        let reactions = (0..<TeamFeedStore.maxEvents).flatMap { e in
            (0..<10).map { k in
                TeamReaction(id: "r\(e)-\(k)", eventID: "e\(e)", authorID: "au\(k % 4)", authorNickname: "au", kind: kinds[k % 3],
                             text: nil, createdAt: clock.now.addingTimeInterval(-Double(e * 10 + k)))
            }
        }
        _ = a.feed.insert(reactions)
        XCTAssertEqual(a.feed.reactionIDs.count, TeamFeedStore.maxReactions)
        connect(a, b)
        connect(b, a)
        XCTAssertEqual(b.feed.events.count, TeamFeedStore.maxEvents)
        XCTAssertEqual(b.feed.reactionIDs.count, TeamFeedStore.maxReactions)
    }

    func testHelloThenInventorySyncFillsMissingEvents() async {
        let a = node("A"), b = node("B")
        a.session.publish(hatch())
        a.session.publish(companion(.graduate))
        XCTAssertEqual(a.feed.events.count, 2)
        connect(a, b)
        XCTAssertEqual(Set(b.feed.events.map(\.id)), Set(a.feed.events.map(\.id)))
        XCTAssertEqual(b.bigEvents.count, 0)
    }

    func testLivePublishReachesOthersOnce() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        a.session.publish(hatch())
        XCTAssertEqual(b.bigEvents.count, 1)
        XCTAssertEqual(a.bigEvents.count, 1)
        XCTAssertEqual(b.feed.events.count, 1)
        XCTAssertEqual(b.bigEvents.first?.authorID, a.memberID)
    }

    /// `publish` sends one event per live frame, so a live frame with more is not a moment that just happened.
    func testLiveFrameWithSeveralEventsStoresThemButShowsNoneAsBig() async {
        let a = node("A")
        let raw = RawPeer(hub: hub)
        hub.connect(raw.transport, to: a.transport)
        raw.hello(memberID: "z")
        func big(_ id: String) -> TeamEvent {
            TeamEvent(id: id, authorID: "z", authorNickname: "Z", kind: .hatch, speciesID: 1, fromSpeciesID: nil,
                      speciesName: "Bulbasaur", fromSpeciesName: nil, form: nil, isShiny: false, nature: nil,
                      rarity: .common, day: "2026-10-29", occurredAt: clock.now)
        }
        raw.say(.events([big("b1"), big("b2"), big("b3")], live: true))
        XCTAssertEqual(a.feed.events.count, 3)
        XCTAssertEqual(a.bigEvents.count, 0)
        raw.say(.events([big("b4")], live: true))
        XCTAssertEqual(a.bigEvents.map(\.id), ["b4"])
    }

    func testDuplicateEventFromTwoPeersFiresOnce() async {
        let a = node("A"), b = node("B"), c = node("C")
        connect(a, b); connect(a, c)
        let bc = connect(c, b)
        a.session.publish(hatch())
        let e = b.feed.events[0]
        let peer = bc.peerID(on: b.transport)
        b.transport.onMessage?(peer, .events([e], live: true))
        b.transport.onMessage?(peer, .events([e], live: false))
        XCTAssertEqual(b.bigEvents.count, 1)
        XCTAssertEqual(b.feed.events.count, 1)
    }

    func testEvolveFiresNoBigEvent() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        a.session.publish(companion(.evolve))
        XCTAssertEqual(a.bigEvents.count, 0)
        XCTAssertEqual(b.bigEvents.count, 0)
        XCTAssertEqual(b.feed.events.count, 1)
    }

    func testOfflinePublishIsDayOnlyAndSyncedLaterQuietly() async {
        let a = node("A"), b = node("B")
        a.session.publish(hatch())
        XCTAssertNil(a.feed.events[0].occurredAt)
        XCTAssertEqual(a.bigEvents.count, 0)
        connect(a, b)
        XCTAssertEqual(b.feed.events.count, 1)
        XCTAssertEqual(b.bigEvents.count, 0)
    }

    func testReactionToMyEventCallsBackOnce() async {
        let a = node("A"), b = node("B"), c = node("C")
        connect(a, b); connect(a, c); connect(b, c)
        a.session.publish(hatch())
        let id = a.feed.events[0].id
        b.session.react(to: id, kind: .cute)
        XCTAssertEqual(a.reactionsToMine.count, 1)
        XCTAssertEqual(a.reactionsToMine.first?.1.id, id)
        XCTAssertEqual(c.feed.reactions(for: id).count, 1)
        XCTAssertEqual(c.reactionsToMine.count, 0)
        b.session.react(to: id, kind: .cute)   // same author and kind: not new
        XCTAssertEqual(a.reactionsToMine.count, 1)
    }

    /// R26: a reaction carries the day it was made, never the time, on the wire and in every teammate's file.
    func testReactionCarriesOnlyTheDayOnWireAndOnDisk() async throws {
        let a = node("A"), b = node("B")
        connect(a, b)
        a.session.publish(hatch())
        clock.advance(5 * 3600 + 17.25)
        b.session.react(to: a.feed.events[0].id, kind: .cute)
        let dayStart = Calendar.current.startOfDay(for: clock.now)
        let sent = b.transport.sent.compactMap { sent -> TeamReaction? in
            if case .reactions(let r, _) = sent.message { return r.first }
            return nil
        }
        XCTAssertEqual(sent.map(\.createdAt), [dayStart])
        let body = try TeamWire.encode(.reactions(sent, live: true)).dropFirst(4)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let list = try XCTUnwrap((json["reactions"] as? [String: Any])?["_0"] as? [[String: Any]])
        XCTAssertEqual(list.first?["createdAt"] as? Double, dayStart.timeIntervalSinceReferenceDate)
        XCTAssertEqual(a.feed.reactions(for: a.feed.events[0].id).map(\.createdAt), [dayStart])
    }

    func testReactionWhileAuthorOfflineArrivesLaterQuietly() async {
        let a = node("A"), b = node("B"), c = node("C")
        let ab = connect(a, b); let ac = connect(a, c); connect(b, c)
        a.session.publish(hatch())
        let id = a.feed.events[0].id
        hub.disconnect(ab); hub.disconnect(ac)
        b.session.react(to: id, kind: .congrats)
        XCTAssertEqual(c.feed.reactions(for: id).count, 1)
        connect(a, b)
        XCTAssertEqual(a.feed.reactions(for: id).count, 1)
        XCTAssertEqual(a.reactionsToMine.count, 0)
    }

    func testReconnectResyncsWithoutDuplicates() async {
        let a = node("A"), b = node("B")
        let first = connect(a, b)
        a.session.publish(hatch())
        XCTAssertEqual(b.feed.events.count, 1)
        hub.disconnect(first)
        a.session.publish(companion(.graduate))
        a.session.publish(companion(.dittoReveal))
        connect(a, b)
        XCTAssertEqual(b.feed.events.count, 3)
        XCTAssertEqual(Set(b.feed.events.map(\.id)), Set(a.feed.events.map(\.id)))
    }

    func testInventorySyncSendsInBatchesOf100() async {
        let a = node("A"), b = node("B")
        for i in 0..<250 {
            a.feed.insert(TeamEvent(id: "e\(i)", authorID: a.memberID, authorNickname: "A", kind: .evolve, speciesID: 25,
                                    fromSpeciesID: nil, speciesName: "Pikachu", fromSpeciesName: nil, form: nil, isShiny: false,
                                    nature: nil, rarity: .common, day: "2026-10-29", occurredAt: nil))
        }
        connect(a, b)
        let batches = a.transport.sent.compactMap { sent -> Int? in
            if case .events(let events, let live) = sent.message, !live { return events.count }
            return nil
        }
        XCTAssertEqual(batches, [100, 100, 50])
        XCTAssertEqual(b.feed.events.count, 250)
    }

    // MARK: - Hello rules

    func testProtocolMismatchMarksIncompatibleAndDisconnects() async {
        let a = node("A")
        let raw = RawPeer(hub: hub)
        hub.connect(raw.transport, to: a.transport)
        raw.hello(version: TeamWire.protocolVersion + 1)
        XCTAssertTrue(a.session.hasIncompatiblePeer)
        XCTAssertEqual(a.transport.refuseCalls.count, 1)
        XCTAssertEqual(a.transport.linkCount, 0)
        XCTAssertTrue(a.session.members.isEmpty)
    }

    func testOwnMemberIDIsDisconnected() async {
        let a = node("A")
        let raw = RawPeer(hub: hub)
        hub.connect(raw.transport, to: a.transport)
        raw.hello(memberID: a.memberID)
        XCTAssertEqual(a.transport.refuseCalls.count, 1)
        XCTAssertTrue(a.session.members.isEmpty)
        XCTAssertFalse(a.session.hasIncompatiblePeer)
    }

    /// Another version costs one hello per attempt and never a resync.
    func testAnotherVersionGetsNothingButAHelloEveryTime() async {
        let a = node("A")
        let id = UUID().uuidString
        for attempt in 1...3 {
            let raw = RawPeer(hub: hub)
            hub.connect(raw.transport, to: a.transport)
            raw.hello(memberID: id, version: TeamWire.protocolVersion + 1)
            XCTAssertEqual(a.transport.refuseCalls.count, attempt)
            XCTAssertTrue(a.session.members.isEmpty)
            XCTAssertFalse(raw.received.contains { if case .hello = $0 { false } else { true } },
                           "only the hello: no inventory, no presence for another version")
        }
    }

    /// Someone who updates gets straight in, whenever they were last refused.
    func testAnUpdatedMemberIsServedAtOnce() async {
        let a = node("A")
        let id = UUID().uuidString
        let raw = RawPeer(hub: hub)
        hub.connect(raw.transport, to: a.transport)
        raw.hello(memberID: id, version: TeamWire.protocolVersion + 1)
        let updated = RawPeer(hub: hub)
        hub.connect(updated.transport, to: a.transport)
        updated.hello(memberID: id)
        XCTAssertEqual(a.transport.refuseCalls.count, 1)
        XCTAssertEqual(a.session.members.count, 1)
    }

    func testUndecodableFrameIsTreatedLikeARefusal() async {
        let a = node("A")
        let raw = RawPeer(hub: hub)
        hub.connect(raw.transport, to: a.transport)
        let id = UUID().uuidString
        raw.hello(memberID: id)
        XCTAssertEqual(a.session.members.count, 1)
        let peer = try! XCTUnwrap(raw.peerID)
        _ = peer
        let aPeer = a.transport.peerIDs.first!
        a.transport.onPeerBadFrame?(aPeer)
        XCTAssertTrue(a.session.hasIncompatiblePeer)
        XCTAssertEqual(a.transport.refuseCalls, [aPeer])
        XCTAssertTrue(a.session.members.isEmpty)
    }

    func testIncompatibleNoticeExpiresTenMinutesAfterTheLastMismatch() async {
        let a = node("A")
        let raw = RawPeer(hub: hub)
        hub.connect(raw.transport, to: a.transport)
        raw.hello(version: TeamWire.protocolVersion + 1)
        XCTAssertTrue(a.session.hasIncompatiblePeer)
        clock.advance(599)
        a.session.tick()
        XCTAssertTrue(a.session.hasIncompatiblePeer)
        clock.advance(2)
        a.session.tick()
        XCTAssertFalse(a.session.hasIncompatiblePeer)
    }

    func testMessageBeforeHelloIsIgnored() async {
        let a = node("A")
        let raw = RawPeer(hub: hub)
        hub.connect(raw.transport, to: a.transport)
        raw.say(.events([TeamEvent(id: "x", authorID: "z", authorNickname: "Z", kind: .hatch, speciesID: 1, fromSpeciesID: nil,
                                   speciesName: "Bulbasaur", fromSpeciesName: nil, form: nil, isShiny: false, nature: nil,
                                   rarity: .common, day: "2026-10-29", occurredAt: clock.now)], live: true))
        XCTAssertTrue(a.feed.events.isEmpty)
        XCTAssertEqual(a.bigEvents.count, 0)
        XCTAssertTrue(a.session.members.isEmpty)
    }

    func testDuplicateConnectionsKeepOneAndBothSidesAgree() async {
        let a = node("A"), b = node("B")
        let first = connect(a, b)
        let second = connect(b, a)
        XCTAssertEqual(a.session.members.count, 1)
        XCTAssertEqual(b.session.members.count, 1)
        let preferredInitiator = min(a.memberID, b.memberID)
        let expected = (a.memberID == preferredInitiator) ? first : second
        let dropped = (a.memberID == preferredInitiator) ? second : first
        for n in [a, b] {
            XCTAssertTrue(n.transport.hasLink(expected))
            XCTAssertFalse(n.transport.hasLink(dropped))
            XCTAssertEqual(n.transport.linkCount, 1)
        }
        a.session.publish(hatch())
        XCTAssertEqual(b.bigEvents.count, 1)
    }

    func testNewerConnectionReplacesStaleOne() async {
        let a = node("A"), b = node("B")
        let old = connect(a, b)
        hub.sever(old, silentlyOn: a.transport)   // A's transport forgot the link; B still holds it. Both links are dialed by A, so the newest wins whichever ID is smaller
        let fresh = connect(a, b)
        let freshPeer = fresh.peerID(on: b.transport)
        XCTAssertEqual(b.transport.disconnectCalls, [.init(peer: old.peerID(on: b.transport), kept: freshPeer)])
        XCTAssertTrue(b.transport.hasLink(fresh))
        XCTAssertFalse(b.transport.hasLink(old))
        XCTAssertEqual(b.session.members.count, 1)
        a.session.publish(hatch())
        XCTAssertEqual(b.bigEvents.count, 1)
    }

    /// `lo` has the smaller member ID, so a connection `lo` dials is the preferred one.
    private func orderedPair() -> (lo: Node, hi: Node) {
        let a = node("A"), b = node("B")
        return a.memberID < b.memberID ? (a, b) : (b, a)
    }

    /// Simulates a Mac restarting: its session and transport lose every connection, silently.
    private func restart(_ n: Node) {
        n.settings.isEnabled = false
        n.session.applySettings()
        n.settings.isEnabled = true
        n.session.applySettings()
    }

    func testStalePreferredConnectionBeatsFreshNonPreferredOneUntilRedialed() async {
        let (lo, hi) = orderedPair()
        let old = connect(lo, hi)   // dialed by lo: the preferred direction
        hub.sever(old, silentlyOn: hi.transport)
        restart(hi)                  // hi forgot it; lo still holds the dead link
        let fresh = connect(hi, lo)  // hi dials lo: not the preferred direction
        XCTAssertEqual(lo.transport.disconnectCalls,
                       [.init(peer: fresh.peerID(on: lo.transport), kept: old.peerID(on: lo.transport))])
        XCTAssertTrue(lo.transport.hasLink(old))
        XCTAssertFalse(lo.transport.hasLink(fresh))
        XCTAssertEqual(lo.session.members.count, 1)

        let redialed = connect(lo, hi)   // lo discovers hi's new name and dials it
        XCTAssertEqual(lo.transport.disconnectCalls.last,
                       .init(peer: old.peerID(on: lo.transport), kept: redialed.peerID(on: lo.transport)))
        for n in [lo, hi] {
            XCTAssertTrue(n.transport.hasLink(redialed))
            XCTAssertEqual(n.transport.linkCount, 1)
            XCTAssertEqual(n.session.members.count, 1)
        }
        lo.session.publish(hatch())
        XCTAssertEqual(hi.bigEvents.count, 1)
    }

    func testStalePreferredConnectionIsDroppedAfterSilenceAndLaterDialIsKept() async {
        let (lo, hi) = orderedPair()
        let old = connect(lo, hi)
        hub.sever(old, silentlyOn: hi.transport)
        restart(hi)
        clock.advance(31)
        lo.session.tick()
        XCTAssertTrue(lo.session.members.isEmpty)
        XCTAssertEqual(lo.transport.disconnectCalls.count, 1)

        let fresh = connect(hi, lo)
        for n in [lo, hi] {
            XCTAssertTrue(n.transport.hasLink(fresh))
            XCTAssertEqual(n.session.members.count, 1)
        }
        XCTAssertEqual(lo.transport.disconnectCalls.count, 1)
    }

    func testOnlyConnectionIsKeptEvenIfNotPreferred() async {
        let a = node("A"), b = node("B")
        let (high, low) = a.memberID > b.memberID ? (a, b) : (b, a)
        connect(high, low)
        XCTAssertTrue(a.transport.disconnectCalls.isEmpty)
        XCTAssertTrue(b.transport.disconnectCalls.isEmpty)
        XCTAssertEqual(a.session.members.count, 1)
        XCTAssertEqual(b.session.members.count, 1)
    }

    // MARK: - Pruning

    /// Stale rows leave while the app keeps running, not only at launch and on the next event.
    func testTickPrunesAboutHourly() async {
        let a = node("A")
        let cal = Calendar.current
        let day = cal.startOfDay(for: clock.now)
        func at(_ days: Int, hours: Double) -> Date { cal.date(byAdding: .day, value: days, to: day)!.addingTimeInterval(hours * 3600) }
        // An orphan reaction (its news never arrived) leaves only through `prune()`.
        a.feed.insert(TeamReaction(id: "orphan", eventID: "nowhere", authorID: "z", authorNickname: "Zed", kind: .cute,
                                   text: nil, createdAt: clock.now))
        clock.now = at(7, hours: 23.5)
        a.session.tick()                       // first tick since the start: prunes, nothing stale yet
        XCTAssertTrue(a.feed.reactionIDs.contains("orphan"))
        clock.now = at(8, hours: 0.2)          // the orphan is stale now, the last prune is 40 minutes old
        a.session.tick()
        XCTAssertTrue(a.feed.reactionIDs.contains("orphan"), "no second prune inside the hour")
        clock.now = at(8, hours: 0.7)
        a.session.tick()
        XCTAssertFalse(a.feed.reactionIDs.contains("orphan"))
    }

    func testTurningTheTeamOnPrunes() async {
        let a = node("A")
        let cal = Calendar.current
        a.feed.insert(TeamReaction(id: "orphan", eventID: "nowhere", authorID: "z", authorNickname: "Zed", kind: .cute,
                                   text: nil, createdAt: clock.now))
        a.settings.isEnabled = false
        a.session.applySettings()
        clock.now = cal.date(byAdding: .day, value: 9, to: clock.now)!
        XCTAssertTrue(a.feed.reactionIDs.contains("orphan"))
        a.settings.isEnabled = true
        a.session.applySettings()
        XCTAssertFalse(a.feed.reactionIDs.contains("orphan"))
    }

    // MARK: - Heartbeat and timeouts

    func testSilentPeerIsDroppedAfterTimeout() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        clock.advance(29)
        a.session.tick()
        XCTAssertEqual(a.session.members.count, 1)
        clock.advance(2)
        a.session.tick()
        XCTAssertTrue(a.session.members.isEmpty)
        XCTAssertEqual(a.transport.disconnectCalls.count, 1)
    }

    func testHeartbeatSendsPresence() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        let before = a.presencesSent
        clock.advance(11)
        a.session.tick()
        XCTAssertEqual(a.presencesSent, before + 1)
    }

    func testNoHeartbeatBeforeTenSeconds() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        let before = a.presencesSent
        clock.advance(9)
        a.session.tick()
        XCTAssertEqual(a.presencesSent, before)
    }

    func testInventoryIsResentEveryFiveMinutes() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        func inventories() -> Int { a.transport.sentMessages { if case .inventory = $0 { true } else { false } } }
        let before = inventories()
        for _ in 0..<29 {   // keep both sides talking so the 30 s silence rule stays out of the way
            clock.advance(10)
            a.session.tick(); b.session.tick()
        }
        XCTAssertEqual(inventories(), before)
        clock.advance(10)
        a.session.tick()
        XCTAssertEqual(inventories(), before + 1)
    }

    // MARK: - Presence

    func testScheduleChangeReachesTheOtherNode() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        a.settings.changeSchedule(coreStart: 8, coreEnd: 20, season: .autumn, now: clock.now)
        a.session.applySettings()
        XCTAssertNotNil(a.settings.schedule)
        XCTAssertEqual(b.settings.schedule, a.settings.schedule)
    }

    func testOlderScheduleIsNotAdoptedAndDoesNotRevert() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        a.settings.changeSchedule(coreStart: 8, coreEnd: 20, season: .autumn, now: clock.now)
        a.session.applySettings()
        let older = PlazaSchedule(coreStart: 1, coreEnd: 2, seasonPeriod: "day", changedAt: clock.now.addingTimeInterval(-60),
                                  changedBy: "zzz", changedByName: "Z")
        XCTAssertFalse(b.settings.adoptSchedule(older, now: clock.now))
        b.session.applySettings()
        XCTAssertEqual(a.settings.schedule?.coreStart, 8)
        XCTAssertEqual(b.settings.schedule?.coreStart, 8)
    }

    func testTwoChangesASecondApartConvergeOnTheLater() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        a.settings.changeSchedule(coreStart: 8, coreEnd: 20, season: .autumn, now: clock.now)
        a.session.applySettings()
        clock.advance(1)
        b.settings.changeSchedule(coreStart: 11, coreEnd: 15, season: .spring, now: clock.now)
        b.session.applySettings()
        XCTAssertEqual(a.settings.schedule, b.settings.schedule)
        XCTAssertEqual(a.settings.schedule?.coreStart, 11)
        // The same, made while apart: the later one wins on both once they meet.
        let c = node("C"), d = node("D")
        c.settings.changeSchedule(coreStart: 8, coreEnd: 20, season: .autumn, now: clock.now)
        clock.advance(1)
        d.settings.changeSchedule(coreStart: 12, coreEnd: 14, season: .winter, now: clock.now)
        connect(c, d)
        XCTAssertEqual(c.settings.schedule?.coreStart, 12)
        XCTAssertEqual(d.settings.schedule?.coreStart, 12)
    }

    func testScheduleRelaysThroughAMiddleNodeAndReachesALateJoiner() async {
        let a = node("A"), b = node("B"), c = node("C")
        connect(a, b)
        connect(b, c)            // c has no link to a
        a.settings.changeSchedule(coreStart: 8, coreEnd: 20, season: .autumn, now: clock.now)
        a.session.applySettings()
        XCTAssertEqual(c.settings.schedule, a.settings.schedule)
        let late = node("L")
        connect(b, late)         // offline during the change
        XCTAssertEqual(late.settings.schedule, a.settings.schedule)
    }

    /// The far-future guard runs against the session's clock, not the wall clock.
    func testScheduleStampedMoreThanTenMinutesAheadIsNotAdopted() async {
        let a = node("A")
        let raw = RawPeer(hub: hub)
        hub.connect(raw.transport, to: a.transport)
        raw.hello()
        func send(_ ahead: TimeInterval, start: Int) {
            let s = PlazaSchedule(coreStart: start, coreEnd: 20, seasonPeriod: "week",
                                  changedAt: clock.now.addingTimeInterval(ahead), changedBy: "x", changedByName: "X")
            raw.say(.presence(TeamPresence(nickname: "Raw", character: Node.eevee, inPlaza: true,
                                           tile: TilePoint(x: 1, y: 1), facing: .down, isWalking: false, schedule: s)))
        }
        send(601, start: 5)
        XCTAssertNil(a.settings.schedule)
        send(599, start: 6)
        XCTAssertEqual(a.settings.schedule?.coreStart, 6)
    }

    /// A peer's 900 KB name must not be adopted, or it would ride in every presence and push the frame past the limit.
    func testScheduleWithAHugeNameIsNeitherAdoptedNorRelayed() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        let raw = RawPeer(hub: hub)
        hub.connect(raw.transport, to: a.transport)
        raw.hello()
        let s = PlazaSchedule(coreStart: 5, coreEnd: 20, seasonPeriod: "week", changedAt: clock.now,
                              changedBy: "x", changedByName: String(repeating: "가", count: 300_000))
        raw.say(.presence(TeamPresence(nickname: "Raw", character: Node.eevee, inPlaza: true,
                                       tile: TilePoint(x: 1, y: 1), facing: .down, isWalking: false, schedule: s)))
        XCTAssertTrue(a.session.members.values.contains { $0.nickname == "Raw" }, "the presence itself still arrives")
        XCTAssertNil(a.settings.schedule)
        XCTAssertNil(b.settings.schedule)
    }

    /// settings.code moves before applySettings runs; the old team's links must not feed the new team's key.
    func testScheduleIsNotStoredUnderACodeThatTheLinksDoNotBelongTo() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        let oldCode = a.settings.code
        let otherCode = newCode()
        a.settings.code = otherCode
        b.settings.changeSchedule(coreStart: 8, coreEnd: 20, season: .autumn, now: clock.now)
        b.session.applySettings()
        XCTAssertNil(a.settings.schedule)
        a.settings.code = oldCode
        XCTAssertNil(a.settings.schedule)
    }

    /// The other direction: in the same window, my presence to the old team's links must not carry the new team's schedule.
    func testScheduleIsNotSentOnLinksOfAnotherTeam() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        a.settings.code = newCode()
        a.settings.changeSchedule(coreStart: 8, coreEnd: 20, season: .autumn, now: clock.now)   // stored under the new code
        XCTAssertNotNil(a.settings.schedule)
        a.session.updateTakenItemSlot(1)   // a presence broadcast on the old team's links
        XCTAssertEqual(b.session.members[a.memberID]?.takenItemSlot, 1, "the presence did arrive")
        XCTAssertNil(b.settings.schedule, "but without the other team's schedule")
    }

    func testPresenceWithoutScheduleLeavesMineUnchanged() async {
        let a = node("A")
        a.settings.changeSchedule(coreStart: 8, coreEnd: 20, season: .autumn, now: clock.now)
        let before = a.settings.schedule
        let raw = RawPeer(hub: hub)
        hub.connect(raw.transport, to: a.transport)
        raw.hello()
        raw.say(.presence(TeamPresence(nickname: "Raw", character: Node.eevee, inPlaza: true,
                                       tile: TilePoint(x: 1, y: 1), facing: .down, isWalking: false)))
        XCTAssertEqual(a.settings.schedule, before)
    }

    func testCharacterChangeIsSentImmediately() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        XCTAssertEqual(b.session.members[a.memberID]?.character, Node.pikachu)   // from hello, via the profile fallback
        a.session.updateCharacter(Node.eevee)
        XCTAssertEqual(b.session.members[a.memberID]?.character, Node.eevee)
    }

    func testSameCharacterIsNotResent() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        a.session.updateCharacter(Node.eevee)
        let before = a.presencesSent
        a.session.updateCharacter(Node.eevee)
        XCTAssertEqual(a.presencesSent, before)
    }

    func testHelloCarriesLastGivenCharacter() async {
        let a = node("A"), b = node("B")
        a.session.updateCharacter(Node.eevee)
        connect(a, b)
        XCTAssertEqual(b.session.members[a.memberID]?.character, Node.eevee)
    }

    func testPositionChangeReachesOthers() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        a.session.updatePlazaPosition(inPlaza: true, tile: TilePoint(x: 3, y: 4), facing: .left, isWalking: true, isFlushed: false)
        let m = b.session.members[a.memberID]
        XCTAssertEqual(m?.inPlaza, true)
        XCTAssertEqual(m?.tile, TilePoint(x: 3, y: 4))
        XCTAssertEqual(m?.facing, .left)
        XCTAssertEqual(m?.isWalking, true)
        XCTAssertEqual(m?.nickname, "A")
        let before = a.presencesSent
        a.session.updatePlazaPosition(inPlaza: true, tile: TilePoint(x: 3, y: 4), facing: .left, isWalking: true, isFlushed: false)
        XCTAssertEqual(a.presencesSent, before)
    }

    func testLeavingPlazaMarksAway() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        a.session.updatePlazaPosition(inPlaza: true, tile: TilePoint(x: 3, y: 4), facing: .up, isWalking: false, isFlushed: false)
        a.session.updatePlazaPosition(inPlaza: false, tile: nil, facing: nil, isWalking: false, isFlushed: false)
        let m = b.session.members[a.memberID]
        XCTAssertEqual(m?.inPlaza, false)
        XCTAssertNil(m?.tile)
        XCTAssertNil(m?.facing)
    }

    /// Idle is mine, not the plaza's: closing the plaza keeps it, and it is resent only when it changes.
    func testIdleIsSentWithThePlazaOpenOrClosed() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        a.session.updatePlazaPosition(inPlaza: true, tile: TilePoint(x: 3, y: 4), facing: .up, isWalking: false, isFlushed: false)
        a.session.updateIdle(true)
        XCTAssertEqual(b.session.members[a.memberID]?.isIdle, true)
        a.session.updatePlazaPosition(inPlaza: false, tile: nil, facing: nil, isWalking: false, isFlushed: false)
        XCTAssertEqual(b.session.members[a.memberID]?.isIdle, true, "closing the plaza does not clear idle")
        XCTAssertEqual(b.session.members[a.memberID]?.inPlaza, false)
        let before = a.presencesSent
        a.session.updateIdle(true)
        XCTAssertEqual(a.presencesSent, before, "no change, nothing sent")
        a.session.updateIdle(false)
        XCTAssertEqual(b.session.members[a.memberID]?.isIdle, false)
    }

    /// A received focus end time counts only inside (now, now + 8 h + 600 s] on this Mac's clock.
    func testReceivedFocusIsKeptOnlyInsideTheWindow() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        let t0 = clock.now
        a.session.updateFocus(endsAt: t0.addingTimeInterval(1500))
        XCTAssertEqual(b.session.members[a.memberID]?.focusEndsAt, t0.addingTimeInterval(1500))
        a.session.updateFocus(endsAt: t0.addingTimeInterval(9 * 3600))
        XCTAssertNil(b.session.members[a.memberID]?.focusEndsAt)
        a.session.updateFocus(endsAt: t0.addingTimeInterval(-60))
        XCTAssertNil(b.session.members[a.memberID]?.focusEndsAt)
    }

    private func dittoState(since: Date) -> PlazaDittoState {
        PlazaDittoState(tile: TilePoint(x: 3, y: 4), facing: .down, isWalking: nil, isRunning: nil,
                        decoyOf: nil, since: since, restUntil: nil)
    }

    func testPresenceCarriesMyDittoAndReadiness() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        let s = dittoState(since: clock.now)
        a.session.updateDitto(ready: true, state: s)
        XCTAssertEqual(b.session.members[a.memberID]?.ditto, s)
        XCTAssertEqual(b.session.members[a.memberID]?.dittoReady, true)
        a.session.updateDitto(ready: false, state: nil)
        XCTAssertNil(b.session.members[a.memberID]?.ditto)
        XCTAssertEqual(b.session.members[a.memberID]?.dittoReady, false)
    }

    func testUpdateDittoSendsOnlyOnChange() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        let s = dittoState(since: clock.now)
        let before = a.presencesSent
        a.session.updateDitto(ready: false, state: nil)
        XCTAssertEqual(a.presencesSent, before)
        a.session.updateDitto(ready: true, state: s)
        a.session.updateDitto(ready: true, state: s)
        XCTAssertEqual(a.presencesSent, before + 1)
        var moved = s
        moved.tile = TilePoint(x: 5, y: 4)
        a.session.updateDitto(ready: true, state: moved)
        XCTAssertEqual(a.presencesSent, before + 2)
    }

    func testPresenceCarriesMyMimic() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        a.session.updateMimic("x")
        XCTAssertEqual(b.session.members[a.memberID]?.mimicOf, "x")
        a.session.updateMimic(nil)
        XCTAssertNil(b.session.members[a.memberID]?.mimicOf)
    }

    func testABreakingJumpCarriesItsBreak() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        let x = PlazaIceBreak(at: 1_790_000_000.5, pond: TilePoint(x: 5, y: 13))
        a.session.sendEmote(.jump, target: nil, iceBreak: x)
        XCTAssertEqual(b.emotes.first?.emote.iceBreak, x)
    }

    func testMyLastBreakTravelsInPresence() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        let x = PlazaIceBreak(at: 1_790_000_000.5, pond: TilePoint(x: 5, y: 13))
        a.session.updateIceBreak(x)
        XCTAssertEqual(b.session.members[a.memberID]?.iceBreak, x)
    }

    func testMyCampfireSwitchTravelsInPresence() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        a.session.updateCampfire(PlazaCampfireSwitch(lit: false, at: 1_790_000_000.5))
        XCTAssertEqual(b.session.members[a.memberID]?.campfire, PlazaCampfireSwitch(lit: false, at: 1_790_000_000.5))
        a.session.updateCampfire(PlazaCampfireSwitch(lit: nil, at: 1_790_000_001))
        XCTAssertEqual(b.session.members[a.memberID]?.campfire, PlazaCampfireSwitch(lit: nil, at: 1_790_000_001))
    }

    private func activity(seconds: Int = 0, fireworks: Int = 0) -> PlazaActivity {
        var a = PlazaActivity(day: "2026-11-13")
        a.seconds = seconds
        a.fireworks = fireworks
        return a
    }

    func testPresenceCarriesMyActivityAndACountSendsAtOnce() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        XCTAssertNil(b.session.members[a.memberID]?.activity)
        let before = a.presencesSent
        a.session.updateActivity(activity())
        XCTAssertEqual(a.presencesSent, before + 1, "the first one goes out")
        a.session.updateActivity(activity())
        XCTAssertEqual(a.presencesSent, before + 1, "the same numbers are not sent again")
        a.session.updateActivity(activity(fireworks: 1))
        a.session.updateActivity(activity(fireworks: 2))
        XCTAssertEqual(a.presencesSent, before + 3, "every count is sent when it changes")
        XCTAssertEqual(b.session.members[a.memberID]?.activity, activity(fireworks: 2))
        XCTAssertEqual(a.session.activity, activity(fireworks: 2))
    }

    func testTimeAloneIsSentAtMostOncePerMinute() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        a.session.updateActivity(activity())
        let sent = a.presencesSent
        for second in 1...59 {
            clock.advance(1)
            a.session.updateActivity(activity(seconds: second))
        }
        XCTAssertEqual(a.presencesSent, sent, "59 seconds of time is held back")
        XCTAssertEqual(b.session.members[a.memberID]?.activity?.seconds, 0)
        clock.advance(1)
        a.session.updateActivity(activity(seconds: 60))
        XCTAssertEqual(a.presencesSent, sent + 1, "the minute is up")
        XCTAssertEqual(b.session.members[a.memberID]?.activity?.seconds, 60)
        clock.advance(5)
        a.session.updateActivity(activity(seconds: 65))
        XCTAssertEqual(a.presencesSent, sent + 1)
    }

    func testACountSendsAtOnceEvenRightAfterTheTimeWent() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        a.session.updateActivity(activity())
        let sent = a.presencesSent
        clock.advance(1)
        a.session.updateActivity(activity(seconds: 1, fireworks: 1))
        XCTAssertEqual(a.presencesSent, sent + 1)
        XCTAssertEqual(b.session.members[a.memberID]?.activity, activity(seconds: 1, fireworks: 1))
    }

    func testANewDayIsSentAtOnce() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        a.session.updateActivity(activity())
        let sent = a.presencesSent
        a.session.updateActivity(PlazaActivity(day: "2026-11-14"))
        XCTAssertEqual(a.presencesSent, sent + 1)
        XCTAssertEqual(b.session.members[a.memberID]?.activity?.day, "2026-11-14")
    }

    func testUpdateMimicSendsOnlyOnChange() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        let before = a.presencesSent
        a.session.updateMimic(nil)
        XCTAssertEqual(a.presencesSent, before)
        a.session.updateMimic("x")
        a.session.updateMimic("x")
        XCTAssertEqual(a.presencesSent, before + 1)
        a.session.updateMimic("y")
        XCTAssertEqual(a.presencesSent, before + 2)
    }

    func testTheSeenTimeIsTheFirstPresenceWithThatMimic() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        let t0 = clock.now
        a.session.updateMimic("x")
        XCTAssertEqual(b.session.members[a.memberID]?.mimicSeenAt, t0)
        clock.advance(10)
        a.session.updatePlazaPosition(inPlaza: true, tile: TilePoint(x: 2, y: 2), facing: .left, isWalking: false, isFlushed: false)
        XCTAssertEqual(b.session.members[a.memberID]?.mimicOf, "x")
        XCTAssertEqual(b.session.members[a.memberID]?.mimicSeenAt, t0, "a repeat of the same value keeps the stamp")
        clock.advance(10)
        a.session.updateMimic("y")
        XCTAssertEqual(b.session.members[a.memberID]?.mimicSeenAt, t0.addingTimeInterval(20))
        a.session.updateMimic(nil)
        XCTAssertNil(b.session.members[a.memberID]?.mimicSeenAt)
    }

    func testReceivedDittoIsKeptOnTheMember() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        let s = dittoState(since: clock.now)
        a.session.updateDitto(ready: true, state: s)
        XCTAssertEqual(b.session.members[a.memberID]?.ditto, s)
    }

    func testAHelloClaimingTheDittoKeyIsRefused() async {
        let a = node("A")
        let raw = RawPeer(hub: hub)
        hub.connect(raw.transport, to: a.transport)
        raw.hello(memberID: PlazaDitto.sceneKey)
        XCTAssertEqual(a.transport.refuseCalls.count, 1)
        XCTAssertTrue(a.session.members.isEmpty)
    }

    func testPresenceCarriesDivingAndStage() async {
        let a = node("A", stage: 3), b = node("B")
        connect(a, b)
        XCTAssertEqual(b.session.members[a.memberID]?.evolutionStage, 3)
        XCTAssertEqual(b.session.members[a.memberID]?.isDiving, false)
        let sentDiving = a.transport.sentMessages { if case .presence(let p) = $0, p.isDiving != nil { true } else { false } }
        XCTAssertEqual(sentDiving, 0, "isDiving stays off the wire until true")
        let before = a.presencesSent
        a.session.updateDiving(true)
        a.session.updateDiving(true)
        XCTAssertEqual(a.presencesSent, before + 1)
        XCTAssertEqual(b.session.members[a.memberID]?.isDiving, true)
        XCTAssertEqual(b.session.members[a.memberID]?.evolutionStage, 3)
        a.session.updateDiving(false)
        XCTAssertEqual(b.session.members[a.memberID]?.isDiving, false)
    }

    private func recruiting(host: String) -> PlazaGameState {
        PlazaGameState(id: "g1", kind: PlazaGameKind.berry.rawValue, host: host, opensAt: clock.now.timeIntervalSince1970)
    }

    func testMyBellReachesTeammatesAtOnce() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        let state = recruiting(host: a.memberID)
        let bell = PlazaBerryBell(game: state.id, clears: 1, flip: 4, ms: 380, right: true, serial: 1)
        a.session.updateGame(state, join: state.id, bell: bell)
        XCTAssertEqual(b.session.members[a.memberID]?.gameBell, bell)
        XCTAssertEqual(b.session.members[a.memberID]?.game, state)
    }

    func testABellIsNotSentWithoutItsGame() async {
        let a = node("A")
        let state = recruiting(host: a.memberID)
        let bell = PlazaBerryBell(game: state.id, clears: 1, flip: 4, ms: 380, right: true, serial: 1)
        a.session.updateGame(nil, join: nil, bell: bell)
        XCTAssertNil(a.session.makePresence().gameBell)
        a.session.updateGame(state, join: nil, bell: PlazaBerryBell(game: "other", clears: 1, flip: 4, ms: 380, right: true, serial: 1))
        XCTAssertNil(a.session.makePresence().gameBell)
        a.session.updateGame(state, join: nil, bell: bell)
        XCTAssertEqual(a.session.makePresence().gameBell, bell)
    }

    func testMyChoiceReachesTeammatesAtOnce() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        let state = recruiting(host: a.memberID)
        let choice = PlazaChipChoice(game: state.id, step: 3, take: false, serial: 1)
        a.session.updateGame(state, join: state.id, choice: choice)
        XCTAssertEqual(b.session.members[a.memberID]?.gameChoice, choice)
        XCTAssertEqual(b.session.members[a.memberID]?.game, state)
    }

    func testAChoiceIsNotSentWithoutItsGame() async {
        let a = node("A")
        let state = recruiting(host: a.memberID)
        let choice = PlazaChipChoice(game: state.id, step: 3, take: false, serial: 1)
        a.session.updateGame(nil, join: nil, choice: choice)
        XCTAssertNil(a.session.makePresence().gameChoice)
        a.session.updateGame(state, join: nil, choice: PlazaChipChoice(game: "other", step: 3, take: false, serial: 1))
        XCTAssertNil(a.session.makePresence().gameChoice)
        a.session.updateGame(state, join: nil, choice: choice)
        XCTAssertEqual(a.session.makePresence().gameChoice, choice)
    }

    func testMyBidReachesTeammatesAtOnce() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        let state = recruiting(host: a.memberID)
        let bid = PlazaAuctionBid(game: state.id, round: 2, card: 9)
        a.session.updateGame(state, join: state.id, bid: bid)
        XCTAssertEqual(b.session.members[a.memberID]?.gameBid, bid)
        XCTAssertEqual(b.session.members[a.memberID]?.game, state)
    }

    func testABidIsNotSentWithoutItsGame() async {
        let a = node("A")
        let state = recruiting(host: a.memberID)
        let bid = PlazaAuctionBid(game: state.id, round: 2, card: 9)
        a.session.updateGame(nil, join: nil, bid: bid)
        XCTAssertNil(a.session.makePresence().gameBid)
        a.session.updateGame(state, join: nil, bid: PlazaAuctionBid(game: "other", round: 2, card: 9))
        XCTAssertNil(a.session.makePresence().gameBid)
        a.session.updateGame(state, join: nil, bid: bid)
        XCTAssertEqual(a.session.makePresence().gameBid, bid)
    }

    func testMyRunReachesTeammatesAtOnce() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        let state = recruiting(host: a.memberID)
        let run = PlazaRaceRun(game: state.id, round: 1, tile: TilePoint(x: 4, y: 7), facing: .up, stunned: nil, protected: true, away: nil, finishMs: nil)
        a.session.updateGame(state, join: state.id, run: run)
        XCTAssertEqual(b.session.members[a.memberID]?.gameRun, run)
        XCTAssertEqual(b.session.members[a.memberID]?.game, state)
    }

    func testARunIsNotSentWithoutItsGame() async {
        let a = node("A")
        let state = recruiting(host: a.memberID)
        let run = PlazaRaceRun(game: state.id, round: 1, tile: TilePoint(x: 4, y: 7), facing: .up, stunned: nil, protected: nil, away: nil, finishMs: nil)
        a.session.updateGame(nil, join: nil, run: run)
        XCTAssertNil(a.session.makePresence().gameRun)
        var other = run
        other.game = "other"
        a.session.updateGame(state, join: nil, run: other)
        XCTAssertNil(a.session.makePresence().gameRun)
        a.session.updateGame(state, join: nil, run: run)
        XCTAssertEqual(a.session.makePresence().gameRun, run)
    }

    func testMyFlagReportReachesTeammatesAtOnce() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        let state = recruiting(host: a.memberID)
        let flag = PlazaFlagReport(game: state.id, passed: 3, out: nil, presses: 6, side: .white)
        a.session.updateGame(state, join: state.id, flag: flag)
        XCTAssertEqual(b.session.members[a.memberID]?.gameFlag, flag)
        XCTAssertEqual(b.session.members[a.memberID]?.game, state)
    }

    func testAFlagReportIsNotSentWithoutItsGame() async {
        let a = node("A")
        let state = recruiting(host: a.memberID)
        let flag = PlazaFlagReport(game: state.id, passed: 3, out: nil, presses: 6, side: .white)
        a.session.updateGame(nil, join: nil, flag: flag)
        XCTAssertNil(a.session.makePresence().gameFlag)
        var other = flag
        other.game = "other"
        a.session.updateGame(state, join: nil, flag: other)
        XCTAssertNil(a.session.makePresence().gameFlag)
        a.session.updateGame(state, join: nil, flag: flag)
        XCTAssertEqual(a.session.makePresence().gameFlag, flag)
    }

    func testARaceSignalReachesTeammates() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        var got: [(String, PlazaRaceSignal)] = []
        b.session.onRace = { got.append(($0, $1)) }
        let s = PlazaRaceSignal(game: "g1", round: 1, action: .pull, target: b.memberID, direction: .down, tiles: 1, tile: TilePoint(x: 2, y: 3))
        a.session.sendRace(s)
        XCTAssertEqual(got.map(\.0), [a.memberID])
        XCTAssertEqual(got.map(\.1), [s])
    }

    func testPresenceCarriesFlushedOnlyWhileOn() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        let tile = TilePoint(x: 34, y: 17)
        a.session.updatePlazaPosition(inPlaza: true, tile: tile, facing: .left, isWalking: false, isFlushed: true)
        XCTAssertEqual(b.session.members[a.memberID]?.isFlushed, true)
        a.session.updatePlazaPosition(inPlaza: true, tile: TilePoint(x: 31, y: 17), facing: .left, isWalking: false, isFlushed: false)
        XCTAssertEqual(b.session.members[a.memberID]?.isFlushed, false, "cleared by the presence that moves me")
        XCTAssertEqual(b.session.members[a.memberID]?.tile, TilePoint(x: 31, y: 17))
        let falseOnWire = a.transport.sentMessages { if case .presence(let p) = $0, p.isFlushed == false { true } else { false } }
        XCTAssertEqual(falseOnWire, 0, "false is left out, never sent")
        let before = a.presencesSent
        a.session.updateFlushed(true)
        a.session.updateFlushed(true)
        XCTAssertEqual(a.presencesSent, before + 1)
        XCTAssertEqual(b.session.members[a.memberID]?.isFlushed, true)
        a.session.updateFlushed(false)
        XCTAssertEqual(b.session.members[a.memberID]?.isFlushed, false)
    }

    func testReceivedStageIsClampedAndMissingIsOne() async {
        let a = node("A", stage: 7), b = node("B")
        connect(a, b)
        XCTAssertEqual(b.session.members[a.memberID]?.evolutionStage, 3)
        let c = node("C"), d = node("D")
        connect(c, d)
        XCTAssertEqual(d.session.members[c.memberID]?.evolutionStage, 1)
    }

    func testUpdateFocusSendsPresenceOnlyOnChange() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        let before = a.presencesSent
        let end = clock.now.addingTimeInterval(1500)
        a.session.updateFocus(endsAt: end)
        a.session.updateFocus(endsAt: end)
        XCTAssertEqual(a.presencesSent, before + 1)
    }

    /// A teammate whose connection is gone is kept as asleep (their last state) until they connect again.
    func testDisconnectedMemberIsKeptAsAsleepUntilBack() async {
        let a = node("A"), b = node("B")
        let ab = connect(a, b)
        b.session.updatePlazaPosition(inPlaza: true, tile: TilePoint(x: 3, y: 4), facing: .up, isWalking: false, isFlushed: false)
        hub.disconnect(ab)
        XCTAssertTrue(a.session.members.isEmpty)
        XCTAssertEqual(a.session.asleepMembers[b.memberID]?.nickname, "B")
        XCTAssertFalse(a.session.hasOnlinePeers, "asleep teammates do not hold App Nap off")
        connect(a, b)
        XCTAssertNotNil(a.session.members[b.memberID])
        XCTAssertNil(a.session.asleepMembers[b.memberID])
    }

    /// The asleep list belongs to one team: a code change or turning the team off forgets it.
    func testAsleepListIsForgottenWithTheTeam() async {
        let a = node("A"), b = node("B")
        hub.disconnect(connect(a, b))
        XCTAssertFalse(a.session.asleepMembers.isEmpty, "test precondition")
        a.settings.code = newCode()
        a.session.applySettings()
        XCTAssertTrue(a.session.asleepMembers.isEmpty)
        let c = node("C"), d = node("D")
        hub.disconnect(connect(c, d))
        c.settings.isEnabled = false
        c.session.applySettings()
        XCTAssertTrue(c.session.asleepMembers.isEmpty)
    }

    func testDisconnectRemovesMember() async {
        let a = node("A"), b = node("B")
        let ab = connect(a, b)
        XCTAssertTrue(a.session.hasOnlinePeers)
        hub.disconnect(ab)
        XCTAssertTrue(a.session.members.isEmpty)
        XCTAssertFalse(a.session.hasOnlinePeers)
        XCTAssertTrue(b.session.members.isEmpty)
        a.transport.onPeerDisconnected?(ab.peerID(on: a.transport))   // a second report is harmless
        XCTAssertTrue(a.session.members.isEmpty)
    }

    func testDisconnectKeepsMemberWhileAnotherConnectionRemains() async {
        let a = node("A"), b = node("B")
        let old = connect(a, b)
        hub.sever(old, silentlyOn: a.transport)
        // B holds a dead link and a fresh one; losing the dead one must not drop the member.
        let fresh = connect(a, b)
        b.transport.onPeerDisconnected?(old.peerID(on: b.transport))
        XCTAssertEqual(b.session.members.count, 1)
        XCTAssertTrue(b.transport.hasLink(fresh))
    }

    func testNicknameFromPeerIsValidated() async {
        let a = node("A")
        let raw = RawPeer(hub: hub)
        let id = UUID().uuidString
        hub.connect(raw.transport, to: a.transport)
        raw.hello(memberID: id, nickname: "Raw")
        func presence(_ nickname: String) -> TeamMessage {
            .presence(TeamPresence(nickname: nickname, character: Node.eevee, inPlaza: true,
                                   tile: TilePoint(x: 1, y: 1), facing: .down, isWalking: false))
        }
        raw.say(presence(String(repeating: "x", count: 13)))
        XCTAssertEqual(a.session.members[id]?.nickname, "Raw")
        XCTAssertEqual(a.session.members[id]?.inPlaza, true)
        raw.say(presence("  New  "))
        XCTAssertEqual(a.session.members[id]?.nickname, "New")
    }

    func testInvalidHelloNicknameIsEmptyWhenThereIsNoPrevious() async {
        let a = node("A")
        let raw = RawPeer(hub: hub)
        let id = UUID().uuidString
        hub.connect(raw.transport, to: a.transport)
        raw.hello(memberID: id, nickname: String(repeating: "x", count: 13))
        XCTAssertEqual(a.session.members[id]?.nickname, "")
    }

    // MARK: - Draw

    func testADrawReachesTheTeammatesOnDraw() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        let draw = TeamDraw(game: "g", turn: 1, seq: 0, op: .stroke, color: 2, width: 1, points: [0, 0, 5, 5])
        a.session.sendDraw(draw)
        XCTAssertEqual(b.draws.map(\.memberID), [a.memberID])
        XCTAssertEqual(b.draws.map(\.draw), [draw])
    }

    // MARK: - Paint

    func testPaintNotesReachThePlazaCallback() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        let cell = PlazaPaint.paintable.firstIndex(of: true)!
        let note = PlazaPaintNote.steps(game: "g", PlazaPaintBatch(seq: 1, cells: [cell]))
        a.session.sendPaint(note)
        XCTAssertEqual(b.paints.map(\.memberID), [a.memberID])
        XCTAssertEqual(b.paints.map(\.note), [note])
    }

    /// The honest most over one link in a 90 s game: 5 step notes a second, a burst of 8 resends every 2 s and one map
    /// every 2 s (about 9.5 a second, under the 20 a second the bucket refills at).
    func testTheBucketPassesTwentySendersWorthOfOneLink() async {
        let a = node("A")
        let raw = RawPeer(hub: hub)
        hub.connect(raw.transport, to: a.transport)
        raw.hello(memberID: "z")
        let cell = PlazaPaint.paintable.firstIndex(of: true)!
        let batch = PlazaPaintNote.steps(game: "g", PlazaPaintBatch(seq: 1, cells: [cell]))
        let again = PlazaPaintNote.steps(game: "g", PlazaPaintBatch(seq: 1, cells: [cell], again: true))
        let map = PlazaPaintNote.map(game: "g", board: PlazaPaintBoard(players: 4), seq: 1, final: false)
        var sent = 0
        for tenth in 0..<920 {
            if tenth % 2 == 0 { raw.say(.paint(batch)); sent += 1 }
            if tenth % 20 == 0 {
                for _ in 0..<8 { raw.say(.paint(again)); sent += 1 }
                raw.say(.paint(map)); sent += 1
            }
            clock.advance(0.1)
        }
        XCTAssertEqual(a.paints.count, sent, "none dropped")
    }

    func testAFloodOfPaintNotesIsCut() async {
        let a = node("A")
        let raw = RawPeer(hub: hub)
        hub.connect(raw.transport, to: a.transport)
        raw.hello(memberID: "z")
        let cell = PlazaPaint.paintable.firstIndex(of: true)!
        let note = PlazaPaintNote.steps(game: "g", PlazaPaintBatch(seq: 1, cells: [cell]))
        for _ in 0..<200 { raw.say(.paint(note)) }
        XCTAssertEqual(a.paints.count, TeamSession.paintBurst)
    }

    // MARK: - Chat

    func testChatIsNeitherStoredNorForwarded() async {
        let a = node("A"), b = node("B"), c = node("C")
        connect(a, b); connect(b, c)
        let feedBefore = b.feed.events
        a.session.sendChat("안녕")
        XCTAssertEqual(b.chats.map(\.text), ["안녕"])
        XCTAssertEqual(b.chats.first?.memberID, a.memberID)
        XCTAssertTrue(c.chats.isEmpty)
        XCTAssertEqual(b.feed.events, feedBefore)
        XCTAssertEqual(b.transport.sentMessages { if case .chat = $0 { true } else { false } }, 0)
    }

    func testMegaphoneFlagReachesTheTeammate() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        a.session.sendChat("점심!", loud: true)
        a.session.sendChat("그냥 말")
        XCTAssertEqual(b.chats.map(\.text), ["점심!", "그냥 말"])
        XCTAssertEqual(b.loudChats, ["점심!"])
    }

    func testLineOutOfFormIsDroppedAndTheLinkStays() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        for bad in ["둘\n줄", "  공백", "", String(repeating: "가", count: TeamChat.maxCharacters + 1)] {
            a.session.sendChat(bad)
        }
        XCTAssertTrue(b.chats.isEmpty)
        a.session.sendChat("정상")
        XCTAssertEqual(b.chats.map(\.text), ["정상"])
    }

    // MARK: - Emotes

    func testEmoteIsNeitherStoredNorForwarded() async {
        let a = node("A"), b = node("B"), c = node("C")
        connect(a, b); connect(b, c)
        let feedBefore = b.feed.events
        a.session.sendEmote(.heart, target: b.memberID)
        XCTAssertEqual(b.emotes.count, 1)
        XCTAssertEqual(b.emotes.first?.memberID, a.memberID)
        XCTAssertEqual(b.emotes.first?.emote, TeamEmote(kind: .heart, targetMemberID: b.memberID))
        XCTAssertEqual(c.emotes.count, 0)
        XCTAssertEqual(b.feed.events, feedBefore)
        XCTAssertEqual(b.transport.sentMessages { if case .emote = $0 { true } else { false } }, 0)
    }

    func testASnowballCarriesItsDirectionAndPush() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        a.session.sendEmote(.snowball, target: b.memberID, pushTiles: 3, snowballDirection: .up)
        XCTAssertEqual(b.emotes.count, 1)
        XCTAssertEqual(b.emotes.first?.emote.kind, .snowball)
        XCTAssertEqual(b.emotes.first?.emote.pushTiles, 3)
        XCTAssertEqual(b.emotes.first?.emote.snowballDirection, .up)
    }

    // MARK: - Profiles

    func testProfileRoundTrip() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        let profile = await b.session.requestProfile(memberID: a.memberID)
        XCTAssertEqual(profile, a.expectedProfile)
    }

    func testProfileForUnknownMemberIsNil() async {
        let b = node("B")
        let profile = await b.session.requestProfile(memberID: "nobody")
        XCTAssertNil(profile)
    }

    private func profileRequestsReceived(by raw: RawPeer) -> Int {
        raw.received.filter { if case .profileRequest = $0 { true } else { false } }.count
    }

    func testProfileTimesOut() async {
        let a = node("A")
        let raw = RawPeer(hub: hub)
        let id = UUID().uuidString
        hub.connect(raw.transport, to: a.transport)
        raw.hello(memberID: id)
        let start = ContinuousClock.now
        let profile = await a.session.requestProfile(memberID: id, timeout: .milliseconds(50))
        let elapsed = ContinuousClock.now - start
        XCTAssertNil(profile)
        XCTAssertEqual(profileRequestsReceived(by: raw), 1)   // it was really asked, then the timer ended it
        XCTAssertGreaterThanOrEqual(elapsed, .milliseconds(45))
    }

    func testProfileRequestEndsWhenMemberLeaves() async {
        let a = node("A")
        let raw = RawPeer(hub: hub)
        let id = UUID().uuidString
        let connection = hub.connect(raw.transport, to: a.transport)
        raw.hello(memberID: id)
        let finished = expectation(description: "request ended")
        var ended = false
        var profile: TeamMemberProfile?
        Task {
            profile = await a.session.requestProfile(memberID: id, timeout: .seconds(30))
            ended = true
            finished.fulfill()
        }
        for _ in 0..<20 where profileRequestsReceived(by: raw) == 0 { await Task.yield() }
        XCTAssertEqual(profileRequestsReceived(by: raw), 1)   // the request is pending before the member leaves
        XCTAssertFalse(ended)
        hub.disconnect(connection)
        await fulfillment(of: [finished], timeout: 2)          // far shorter than the 30 s timeout
        XCTAssertTrue(ended)
        XCTAssertNil(profile)
    }

    // MARK: - Settings

    func testDisabledSessionPublishesNothing() async {
        let a = node("A", enabled: false)
        a.session.publish(hatch())
        a.session.react(to: "x", kind: .cute)
        XCTAssertTrue(a.feed.events.isEmpty)
        XCTAssertEqual(a.bigEvents.count, 0)
        XCTAssertTrue(a.transport.startedCodes.isEmpty)
        XCTAssertFalse(a.transport.isRunning)
    }

    func testChangingTeamCodeClearsFeed() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        a.session.publish(hatch())
        XCTAssertEqual(a.feed.events.count, 1)
        let other = newCode()
        a.settings.code = other
        a.session.applySettings()
        XCTAssertTrue(a.feed.events.isEmpty)
        XCTAssertEqual(a.transport.startedCodes, [code, other])
        XCTAssertTrue(a.transport.isRunning)
        XCTAssertTrue(a.session.members.isEmpty)
    }

    func testLeavingTeamClearsFeed() async {
        let a = node("A")
        a.session.publish(hatch())
        a.settings.leaveTeam()
        a.session.applySettings()
        XCTAssertTrue(a.feed.events.isEmpty)
        XCTAssertFalse(a.transport.isRunning)
    }

    func testTurningOffKeepsFeed() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        a.session.publish(hatch())
        a.settings.isEnabled = false
        a.session.applySettings()
        XCTAssertEqual(a.feed.events.count, 1)
        XCTAssertTrue(a.session.members.isEmpty)
        XCTAssertFalse(a.transport.isRunning)
        a.settings.isEnabled = true
        a.session.applySettings()
        XCTAssertEqual(a.feed.events.count, 1)
        XCTAssertTrue(a.transport.isRunning)
    }

    func testLaunchDoesNotClearFeed() async {
        let defaults = makeDefaults()
        let url = makeFeedURL()
        let first = Node("A", hub: hub, clock: clock, code: code, defaults: defaults, feedURL: url)
        first.session.publish(hatch())
        XCTAssertEqual(first.feed.events.count, 1)
        let relaunched = Node("A", hub: hub, clock: clock, code: nil, defaults: defaults, feedURL: url)
        XCTAssertEqual(relaunched.settings.code, code)
        XCTAssertEqual(relaunched.feed.events.count, 1)
        XCTAssertTrue(relaunched.transport.isRunning)
    }

    /// A picked name colour goes out at once, and a teammate who connects later gets it with the first presence.
    func testNameColorChangeSendsPresence() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        XCTAssertNil(b.session.members[a.memberID]?.nameColor)
        a.settings.nameColor = 0xFF9ECF
        a.session.applySettings()
        XCTAssertEqual(b.session.members[a.memberID]?.nameColor, 0xFF9ECF)
        let before = a.presencesSent
        a.session.applySettings()
        XCTAssertEqual(a.presencesSent, before)
        let c = node("C")
        connect(a, c)
        XCTAssertEqual(c.session.members[a.memberID]?.nameColor, 0xFF9ECF)
    }

    func testNicknameChangeSendsPresence() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        a.settings.nickname = "Renamed"
        a.session.applySettings()
        XCTAssertEqual(b.session.members[a.memberID]?.nickname, "Renamed")
        XCTAssertEqual(a.transport.startedCodes.count, 1)
        let before = a.presencesSent
        a.session.applySettings()
        XCTAssertEqual(a.presencesSent, before)
    }

    // MARK: - 팀 이름 동기화

    private func rawNamePresence(_ stamp: TeamNameStamp) -> TeamMessage {
        .presence(TeamPresence(nickname: "Raw", character: Node.eevee, inPlaza: true,
                               tile: TilePoint(x: 1, y: 1), facing: .down, isWalking: false, teamName: stamp))
    }

    func testPresenceCarriesTheTeamNameOnlyWhenStamped() async {
        let a = node("A")
        XCTAssertNil(a.session.makePresence().teamName, "a default name is never sent")
        XCTAssertTrue(a.settings.renameCurrentTeam("개발팀", now: clock.now))
        XCTAssertEqual(a.session.makePresence().teamName, a.settings.teamNameStamp)
        XCTAssertEqual(a.session.makePresence().teamName?.name, "개발팀")
    }

    func testTeamNameChangeReachesTheOtherNode() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        XCTAssertTrue(a.settings.renameCurrentTeam("개발팀", now: clock.now))
        a.session.applySettings()
        XCTAssertEqual(b.settings.currentTeam?.name, "개발팀")
        XCTAssertEqual(b.settings.teamNameStamp, a.settings.teamNameStamp)
    }

    func testAdoptingATeamNameResendsMyPresenceExactlyOnce() async {
        let b = node("B")
        let raw = RawPeer(hub: hub)
        hub.connect(raw.transport, to: b.transport)
        raw.hello()
        let before = b.presencesSent
        raw.say(rawNamePresence(TeamNameStamp(name: "디자인", changedAt: clock.now, changedBy: "x")))
        XCTAssertEqual(b.settings.currentTeam?.name, "디자인")
        XCTAssertEqual(b.presencesSent, before + 1)
    }

    func testAnOlderTeamNameIsNeitherAdoptedNorResent() async {
        let b = node("B")
        XCTAssertTrue(b.settings.renameCurrentTeam("개발팀", now: clock.now))
        let raw = RawPeer(hub: hub)
        hub.connect(raw.transport, to: b.transport)
        raw.hello()
        let before = b.presencesSent
        raw.say(rawNamePresence(TeamNameStamp(name: "디자인", changedAt: clock.now.addingTimeInterval(-60), changedBy: "x")))
        XCTAssertEqual(b.settings.currentTeam?.name, "개발팀")
        XCTAssertEqual(b.presencesSent, before)
    }

    func testTeamNameIsNotStoredUnderACodeThatTheLinksDoNotBelongTo() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        a.settings.code = newCode()
        XCTAssertTrue(b.settings.renameCurrentTeam("개발팀", now: clock.now))
        b.session.applySettings()
        XCTAssertEqual(a.settings.currentTeam?.name, "팀 2")
        XCTAssertNil(a.settings.teamNameStamp)
    }

    /// The other direction for the name: in the window where the code has changed but the links are the old team's, my
    /// presence must not carry the new team's name.
    func testTeamNameIsNotSentOnLinksOfAnotherTeam() async {
        let a = node("A"), b = node("B")
        connect(a, b)
        a.settings.code = newCode()
        XCTAssertTrue(a.settings.renameCurrentTeam("개발팀", now: clock.now))   // stored under the new code
        XCTAssertNotNil(a.settings.teamNameStamp)
        a.session.updateTakenItemSlot(1)   // a presence broadcast on the old team's links
        XCTAssertEqual(b.session.members[a.memberID]?.takenItemSlot, 1, "the presence did arrive")
        XCTAssertNil(b.settings.teamNameStamp, "but without the other team's name")
        XCTAssertEqual(b.settings.currentTeam?.name, "팀 1")
    }

    /// A presence that brings both a newer schedule and a newer name is answered with one presence, not two.
    func testAdoptingAScheduleAndANameTogetherResendsOnce() async {
        let b = node("B")
        let raw = RawPeer(hub: hub)
        hub.connect(raw.transport, to: b.transport)
        raw.hello()
        let before = b.presencesSent
        let schedule = PlazaSchedule(coreStart: 8, coreEnd: 20, seasonPeriod: "week", changedAt: clock.now,
                                     changedBy: "x", changedByName: "X")
        raw.say(.presence(TeamPresence(nickname: "Raw", character: Node.eevee, inPlaza: true,
                                       tile: TilePoint(x: 1, y: 1), facing: .down, isWalking: false, schedule: schedule,
                                       teamName: TeamNameStamp(name: "디자인", changedAt: clock.now, changedBy: "x"))))
        XCTAssertEqual(b.settings.schedule?.coreStart, 8)
        XCTAssertEqual(b.settings.currentTeam?.name, "디자인")
        XCTAssertEqual(b.presencesSent, before + 1)
    }
}
