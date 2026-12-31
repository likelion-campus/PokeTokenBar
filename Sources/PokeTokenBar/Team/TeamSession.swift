import Foundation
import Observation

/// What this Mac knows about one connected teammate. Never persisted.
struct TeamMemberState: Equatable, Sendable {
    var memberID: String
    var nickname: String
    var character: TeamMonSummary
    var inPlaza: Bool
    var tile: TilePoint?
    var facing: PlazaDirection?
    var isWalking: Bool
    /// No keyboard or mouse input for a while, with the plaza open or closed. Shown as zZ, in place.
    var isIdle = false
    /// The picked name colour as received; `PlazaNameColor` decides whether it can be shown.
    var nameColor: UInt32?
    /// Running on the current step, so their character here follows at running pace.
    var isRunning = false
    /// The latest plaza item slot they know was taken.
    var takenItemSlot: Int?
    /// When their focus ends, kept only if it passed `PlazaFocus.accepted` on receipt.
    var focusEndsAt: Date?
    /// Diving in the pond.
    var isDiving = false
    /// Their evolution stage, 1...3.
    var evolutionStage = 1
    /// The Ditto they host, kept only if it passed `PlazaDittoState.accepted` on receipt.
    var ditto: PlazaDittoState?
    /// Their plaza window is open and runs the Ditto.
    var dittoReady = false
    /// As received, at most `TeamWire.maxFieldBytes` bytes.
    var mimicOf: String?
    /// This Mac's clock when the current `mimicOf` first arrived; nil with no `mimicOf`.
    var mimicSeenAt: Date?
    /// The last ice break they know, as received; the plaza filters it.
    var iceBreak: PlazaIceBreak?
    /// The last campfire switch they know, as received; the plaza filters it.
    var campfire: PlazaCampfireSwitch?
    /// What they did in the plaza today, kept within `PlazaActivity.bounded`. nil from an earlier version.
    var activity: PlazaActivity?
    /// The size class they sent, 1...3 (1 when none).
    var bodySize = 1
    /// They claim the hot-spring flush (a literal true on the wire). The plaza draws it only on a spring tile.
    var isFlushed = false
    /// The minigame they know, kept only if it passed `PlazaGame.accepted` on receipt.
    var game: PlazaGameState?
    /// The game they said yes to, at most `TeamWire.maxFieldBytes` bytes.
    var gameJoin: String?
    /// Their berry five bell, kept only if it passed `PlazaBerryBell.accepted` on receipt.
    var gameBell: PlazaBerryBell?
    /// Their chip pass choice, kept only if it passed `PlazaChipChoice.accepted` on receipt.
    var gameChoice: PlazaChipChoice?
    /// Their number auction bid, kept only if it passed `PlazaAuctionBid.accepted` on receipt.
    var gameBid: PlazaAuctionBid?
    /// Their obstacle race run, kept only if it passed `PlazaRaceRun.accepted` on receipt.
    var gameRun: PlazaRaceRun?
    /// Their flag game report, kept only if it passed `PlazaFlagReport.accepted` on receipt.
    var gameFlag: PlazaFlagReport?
}

/// Sits on a `TeamTransporting`: syncs news and reactions, keeps the member table, passes presence and
/// emotes. Saves no connection or presence history (the asleep list lives in memory only); emotes, chat and
/// profiles are never stored or forwarded.
@MainActor @Observable
final class TeamSession {
    static let heartbeatInterval: TimeInterval = 10
    static let silenceLimit: TimeInterval = 30
    static let inventoryInterval: TimeInterval = 300
    static let batchSize = 100
    /// More than a team has. A modified app can leave under new IDs for as long as it likes.
    static let maxAsleepMembers = 128
    /// One tiny frame asks for the whole feed back. An honest peer asks at connect and then every five minutes.
    nonisolated static let inventoryReplyBurst = 3
    nonisolated static let inventoryReplyInterval: TimeInterval = 30
    /// A profile is the whole dex, asked for when someone opens a card.
    nonisolated static let profileReplyBurst = 5
    nonisolated static let profileReplyInterval: TimeInterval = 2
    /// Drawing messages one link may send per second (and in a burst): a stroke is a few points, a hand makes a handful a second.
    nonisolated static let drawPerSecond = 40
    /// Race moves a link may send: a burst, then so many a second. The honest most is about 4 a second (C or V every 0.3 s,
    /// Space every 3 s).
    nonisolated static let raceSignalBurst = 20, raceSignalsPerSecond = 10
    /// Paint notes a link may send: a burst, then so many a second. The honest most is about 10 a second (5 step notes, a
    /// burst of resends every 2 s, one map every 2 s).
    nonisolated static let paintBurst = 60, paintPerSecond = 20
    /// A link that has not said `hello` by now is not a teammate. An honest app says it the moment the link is ready, so
    /// this is only the time a bad network needs; the check runs on the tick, so the link may live one tick longer.
    static let helloDeadline: TimeInterval = silenceLimit
    /// Rows a link may sync (`live: false`) in a burst. A full feed is 300 events and 3000 reactions in frames of 100: 33
    /// frames, and an honest peer may be asked for it `inventoryReplyBurst` (3) times at once: 99, rounded up.
    nonisolated static let syncedFrameBurst = 120
    /// Synced frames a link may send per second, after the burst. The inventory limit lets an honest peer ask for
    /// 33 frames every `inventoryReplyInterval` (30 s): 1.1 a second. Past this the frame is ignored, the link stays,
    /// and the next inventory (every five minutes) brings the rows again.
    nonisolated static let syncedFramesPerSecond = 2.0
    /// Changes to a shared value (schedule, team name, campfire, ice break) one link may make in a burst. A person
    /// changes one of these by hand, a few times a minute at most; 20 covers a team settling on one value at connect.
    nonisolated static let sharedValueBurst = 20
    /// Seconds to earn one more change on a link. A change that does not fit is ignored, and since the sender repeats its
    /// value with every presence, it is taken at the next one that fits.
    nonisolated static let sharedValueInterval: TimeInterval = 4
    /// Presences sent because an adopted shared value changed are at most this far apart; the rest wait for the tick.
    static let adoptionBroadcastInterval: TimeInterval = 2
    static let pruneInterval: TimeInterval = 3600
    /// `hasIncompatiblePeer` clears when no mismatch was seen for this long.
    static let incompatibleNoticeLifetime: TimeInterval = 600

    private struct Link {
        let initiatedByMe: Bool
        let connectedAt: Date
        /// Higher is newer.
        let sequence: Int
        /// Nil until the peer's `hello` arrives.
        var memberID: String?
        var lastReceived: Date
        var lastSent: Date
        var lastInventory: Date
        var inventoryReplies = TeamTokenBucket(capacity: Double(TeamSession.inventoryReplyBurst),
                                               perSecond: 1 / TeamSession.inventoryReplyInterval)
        var profileReplies = TeamTokenBucket(capacity: Double(TeamSession.profileReplyBurst),
                                             perSecond: 1 / TeamSession.profileReplyInterval)
        var syncedFrames = TeamTokenBucket(capacity: Double(TeamSession.syncedFrameBurst),
                                           perSecond: TeamSession.syncedFramesPerSecond)
        var draws = TeamTokenBucket(capacity: Double(TeamSession.drawPerSecond),
                                    perSecond: Double(TeamSession.drawPerSecond))
        var raceSignals = TeamTokenBucket(capacity: Double(TeamSession.raceSignalBurst),
                                          perSecond: Double(TeamSession.raceSignalsPerSecond))
        var paints = TeamTokenBucket(capacity: Double(TeamSession.paintBurst),
                                     perSecond: Double(TeamSession.paintPerSecond))
        var sharedValueChanges = TeamTokenBucket(capacity: Double(TeamSession.sharedValueBurst),
                                                 perSecond: 1 / TeamSession.sharedValueInterval)
        /// The shared values this link last sent, to tell a change from a repeat.
        var lastSchedule: PlazaSchedule?
        var lastTeamName: TeamNameStamp?
        var lastCampfire: PlazaCampfireSwitch?
        var lastIceBreak: PlazaIceBreak?
    }

    private struct PendingProfile {
        let memberID: String
        let continuation: CheckedContinuation<TeamMemberProfile?, Never>
        let timeout: Task<Void, Never>
    }

    /// Connected teammates, without me.
    private(set) var members: [String: TeamMemberState] = [:]
    /// Teammates seen since the team started whose connection is gone (Mac asleep, app quit), as last known.
    /// Memory only: cleared when the team stops or changes, and a teammate leaves it when they connect again.
    private(set) var asleepMembers: [String: TeamMemberState] = [:]
    /// No keyboard or mouse input on this Mac for a while (`TeamRuntime` decides). Sent with every presence.
    private(set) var isIdle = false
    private(set) var hasIncompatiblePeer = false
    var hasOnlinePeers: Bool { !members.isEmpty }

    @ObservationIgnored var onBigEvent: ((TeamEvent) -> Void)?
    @ObservationIgnored var onReactionToMine: ((TeamReaction, TeamEvent) -> Void)?
    @ObservationIgnored var onEmote: ((_ memberID: String, TeamEmote) -> Void)?
    @ObservationIgnored var onRace: ((_ memberID: String, PlazaRaceSignal) -> Void)?
    @ObservationIgnored var onPaint: ((_ memberID: String, PlazaPaintNote) -> Void)?
    @ObservationIgnored var onDraw: ((_ memberID: String, TeamDraw) -> Void)?
    @ObservationIgnored var onChat: ((_ memberID: String, _ text: String, _ isLoud: Bool) -> Void)?

    @ObservationIgnored private let settings: TeamSettings
    @ObservationIgnored private let feed: TeamFeedStore
    @ObservationIgnored private let transport: TeamTransporting
    @ObservationIgnored private let profileProvider: () -> TeamMemberProfile
    @ObservationIgnored private let clock: () -> Date

    @ObservationIgnored private var links: [TeamPeerID: Link] = [:]
    @ObservationIgnored private var linkCounter = 0
    @ObservationIgnored private var pendingProfiles: [UUID: PendingProfile] = [:]
    @ObservationIgnored private var running = false
    @ObservationIgnored private var lastIncompatible: Date?
    @ObservationIgnored private var lastPrune = Date.distantPast
    @ObservationIgnored private var lastAdoptionBroadcast = Date.distantPast
    /// An adopted shared value changed what I send, and the presence that says so is waiting for the tick.
    @ObservationIgnored private var presenceOwed = false
    /// The code the app had last time `applySettings` looked; the baseline for "did the team change".
    @ObservationIgnored private var knownCode: TeamCode?
    @ObservationIgnored private var sentNickname: String?
    @ObservationIgnored private var sentNameColor: UInt32?
    @ObservationIgnored private var sentSchedule: PlazaSchedule?
    @ObservationIgnored private var sentTeamName: TeamNameStamp?
    @ObservationIgnored private var character: TeamMonSummary?
    @ObservationIgnored private var inPlaza = false
    @ObservationIgnored private var tile: TilePoint?
    @ObservationIgnored private var facing: PlazaDirection?
    @ObservationIgnored private var isWalking = false
    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private var takenItemSlot: Int?
    @ObservationIgnored private var focusEndsAt: Date?
    @ObservationIgnored private var isDiving = false
    @ObservationIgnored private var dittoReady = false
    @ObservationIgnored private var dittoState: PlazaDittoState?
    @ObservationIgnored private var mimicOf: String?
    @ObservationIgnored private var iceBreak: PlazaIceBreak?
    @ObservationIgnored private var campfire: PlazaCampfireSwitch?
    @ObservationIgnored private var game: PlazaGameState?
    @ObservationIgnored private var gameJoin: String?
    @ObservationIgnored private var gameBell: PlazaBerryBell?
    @ObservationIgnored private var gameChoice: PlazaChipChoice?
    @ObservationIgnored private var gameBid: PlazaAuctionBid?
    @ObservationIgnored private var gameRun: PlazaRaceRun?
    @ObservationIgnored private var gameFlag: PlazaFlagReport?
    /// My plaza activity as last handed over; teammates get it with every presence.
    @ObservationIgnored private(set) var activity: PlazaActivity?
    @ObservationIgnored private var activitySentAt: Date?
    /// The size I send, nil at 1 (left out on the wire).
    @ObservationIgnored private(set) var bodySize: Int?
    /// Whether I send the hot-spring flush.
    @ObservationIgnored private var isFlushed = false
    /// A change in the time alone is sent at most this often.
    static let activityTimeInterval: TimeInterval = 60
    @ObservationIgnored private let evolutionStage: () -> Int

    init(settings: TeamSettings, feed: TeamFeedStore, transport: TeamTransporting,
         profileProvider: @escaping () -> TeamMemberProfile,
         evolutionStage: @escaping () -> Int = { 1 }, clock: @escaping () -> Date = Date.init) {
        self.settings = settings
        self.feed = feed
        self.transport = transport
        self.profileProvider = profileProvider
        self.evolutionStage = evolutionStage
        self.clock = clock
        knownCode = settings.code
        transport.onPeerConnected = { [weak self] peer, initiatedByMe in
            self?.peerConnected(peer, initiatedByMe: initiatedByMe)
        }
        transport.onPeerDisconnected = { [weak self] peer in self?.dropLink(peer) }
        transport.onMessage = { [weak self] peer, message in self?.receive(message, from: peer) }
        transport.onPeerBadFrame = { [weak self] peer in self?.receiveBadFrame(from: peer) }
    }

    // MARK: - Settings

    func applySettings() {
        let code = settings.code
        let codeChanged = code != knownCode
        if codeChanged {
            if knownCode != nil { feed.reset() }
            knownCode = code
        }
        guard settings.isReady, let code, let nickname = TeamSettings.validNickname(settings.nickname) else {
            if running {
                transport.stop()
                running = false
                resetConnections()
            }
            return
        }
        if running && !codeChanged {
            if nickname != sentNickname || settings.nameColor != sentNameColor || settings.schedule != sentSchedule
                || settings.teamNameStamp != sentTeamName {
                sentNickname = nickname
                sentNameColor = settings.nameColor
                sentSchedule = settings.schedule
                sentTeamName = settings.teamNameStamp
                broadcast(.presence(makePresence()))
            }
            return
        }
        if running { transport.stop() }
        resetConnections()
        pruneFeed()
        sentNickname = nickname
        sentNameColor = settings.nameColor
        sentSchedule = settings.schedule
        sentTeamName = settings.teamNameStamp
        transport.start(code: code)
        running = true
    }

    func tick() {
        guard running else { return }
        let now = clock()
        if hasIncompatiblePeer, let seen = lastIncompatible, now.timeIntervalSince(seen) >= Self.incompatibleNoticeLifetime {
            hasIncompatiblePeer = false
        }
        if now.timeIntervalSince(lastPrune) >= Self.pruneInterval { pruneFeed() }
        for (peer, link) in links where now.timeIntervalSince(link.lastReceived) >= Self.silenceLimit {
            transport.disconnect(peer, coveredBy: nil)
            dropLink(peer)
        }
        for (peer, link) in links where link.memberID == nil && now.timeIntervalSince(link.connectedAt) >= Self.helloDeadline {
            transport.disconnect(peer, coveredBy: nil)
            dropLink(peer)
        }
        if presenceOwed, now.timeIntervalSince(lastAdoptionBroadcast) >= Self.adoptionBroadcastInterval {
            sendAdoptedPresence()
        }
        for (peer, link) in links where link.memberID != nil {
            if now.timeIntervalSince(link.lastSent) >= Self.heartbeatInterval { send(.presence(makePresence()), to: peer) }
            if now.timeIntervalSince(link.lastInventory) >= Self.inventoryInterval { sendInventory(to: peer) }
        }
    }

    private func pruneFeed() {
        feed.prune()
        lastPrune = clock()
    }

    // MARK: - My state

    func updateCharacter(_ c: TeamMonSummary) {
        let changed = c != currentCharacter
        character = c
        if changed { broadcast(.presence(makePresence())) }
    }

    func updatePlazaPosition(inPlaza: Bool, tile: TilePoint?, facing: PlazaDirection?, isWalking: Bool,
                             isRunning: Bool = false, isFlushed: Bool) {
        // 달리기는 칸을 출발할 때나 멈출 때만 바뀌므로 칸·걷기 변화 없이 혼자 바뀌지 않는다.
        let changed = inPlaza != self.inPlaza || tile != self.tile || facing != self.facing || isWalking != self.isWalking
            || isFlushed != self.isFlushed
        self.inPlaza = inPlaza
        self.tile = tile
        self.facing = facing
        self.isWalking = isWalking
        self.isRunning = isRunning
        self.isFlushed = isFlushed
        if changed { broadcast(.presence(makePresence())) }
    }

    /// Tells teammates at once when I go idle or come back, whether or not the plaza is open.
    func updateIdle(_ idle: Bool) {
        guard idle != isIdle else { return }
        isIdle = idle
        broadcast(.presence(makePresence()))
    }

    // MARK: - News, reactions, emotes

    func publish(_ e: CompanionTeamEvent) {
        guard settings.isReady, let nickname = TeamSettings.validNickname(settings.nickname) else { return }
        let event = TeamEventFactory.make(e, authorID: settings.memberID, nickname: nickname, now: clock(),
                                          hasOnlinePeers: hasOnlinePeers)
        guard feed.insert(event) else { return }
        broadcast(.events([event], live: true))
        if event.kind.isBig, event.occurredAt != nil { onBigEvent?(event) }
    }

    func react(to eventID: String, kind: TeamReactionKind) {
        guard settings.isReady, let nickname = TeamSettings.validNickname(settings.nickname) else { return }
        let reaction = TeamReaction(id: UUID().uuidString, eventID: eventID, authorID: settings.memberID,
                                    authorNickname: nickname, kind: kind, text: nil,
                                    createdAt: Calendar.current.startOfDay(for: clock()))
        guard feed.insert(reaction) else { return }
        broadcast(.reactions([reaction], live: true))
    }

    func sendEmote(_ kind: TeamEmoteKind, target: String?, shared: Bool = false, pushTiles: Int = 1, itemSlot: Int? = nil, fireworkStyle: String? = nil,
                   danceStyle: String? = nil, danceSince: Date? = nil, overDecoy: Bool = false,
                   snowballDirection: PlazaDirection? = nil, iceBreak: PlazaIceBreak? = nil, treeDrop: ItemKind? = nil,
                   fortune: PlazaFortuneDraw? = nil) {
        broadcast(.emote(TeamEmote(kind: kind, targetMemberID: target, isShared: shared ? true : nil,
                                   pushTiles: pushTiles > 1 ? pushTiles : nil, itemSlot: itemSlot, fireworkStyle: fireworkStyle,
                                   danceStyle: danceStyle, danceSince: danceSince?.timeIntervalSince1970,
                                   overDecoy: overDecoy ? true : nil, snowballDirection: snowballDirection,
                                   iceBreak: iceBreak, treeDrop: treeDrop, fortune: fortune)))
    }

    /// The latest plaza item slot I know was taken, told to teammates in my presence (also to those who connect later).
    func updateTakenItemSlot(_ slot: Int?) {
        guard slot != takenItemSlot else { return }
        takenItemSlot = slot
        broadcast(.presence(makePresence()))
    }

    /// When my campfire focus ends (nil: not focusing), told to teammates in my presence.
    func updateFocus(endsAt: Date?) {
        guard endsAt != focusEndsAt else { return }
        focusEndsAt = endsAt
        broadcast(.presence(makePresence()))
    }

    /// Whether I am diving in the pond, told to teammates in my presence.
    func updateDiving(_ diving: Bool) {
        guard diving != isDiving else { return }
        isDiving = diving
        broadcast(.presence(makePresence()))
    }

    /// Whether my plaza runs the Ditto, and the Ditto I host (nil: not hosting), told to teammates in my presence.
    func updateDitto(ready: Bool, state: PlazaDittoState?) {
        guard ready != dittoReady || state != dittoState else { return }
        dittoReady = ready
        dittoState = state
        broadcast(.presence(makePresence()))
    }

    /// Whom my Ditto is disguised as (nil: nobody), told to teammates in my presence.
    func updateMimic(_ memberID: String?) {
        guard memberID != mimicOf else { return }
        mimicOf = memberID
        broadcast(.presence(makePresence()))
    }

    /// The last plaza ice break I know (nil: none), told to teammates in my presence.
    func updateIceBreak(_ b: PlazaIceBreak?) {
        guard b != iceBreak else { return }
        iceBreak = b
        broadcast(.presence(makePresence()))
    }

    /// The last plaza campfire switch I know (nil: none), told to teammates in my presence.
    func updateCampfire(_ s: PlazaCampfireSwitch?) {
        guard s != campfire else { return }
        campfire = s
        broadcast(.presence(makePresence()))
    }

    /// The plaza minigame as I know it (nil: none) and the game I said yes to, told to teammates in my presence.
    func updateGame(_ state: PlazaGameState?, join: String?, bell: PlazaBerryBell? = nil, choice: PlazaChipChoice? = nil, bid: PlazaAuctionBid? = nil, run: PlazaRaceRun? = nil, flag: PlazaFlagReport? = nil) {
        guard state != game || join != gameJoin || bell != gameBell || choice != gameChoice || bid != gameBid || run != gameRun || flag != gameFlag else { return }
        game = state
        gameJoin = join
        gameBell = bell
        gameChoice = choice
        gameBid = bid
        gameRun = run
        gameFlag = flag
        broadcast(.presence(makePresence()))
    }

    /// My plaza activity, told to teammates in my presence. A new count or day goes out at once; a change in time alone
    /// waits until a minute has passed since the last one sent here.
    func updateActivity(_ new: PlazaActivity) {
        let old = activity
        guard new != old else { return }
        activity = new
        let now = clock()
        if let old, old.countsMatch(new), let sent = activitySentAt, now.timeIntervalSince(sent) < Self.activityTimeInterval { return }
        activitySentAt = now
        broadcast(.presence(makePresence()))
    }

    /// My plaza body size class. Sent only on a change; 1 is left out.
    func updateBodySize(_ size: Int) {
        let new = PlazaBodySize.sent(size)
        guard new != bodySize else { return }
        bodySize = new
        broadcast(.presence(makePresence()))
    }

    /// The hot-spring flush alone, when my soak deadline passes. Sent only on a change; false is left out.
    func updateFlushed(_ on: Bool) {
        guard on != isFlushed else { return }
        isFlushed = on
        broadcast(.presence(makePresence()))
    }

    func sendChat(_ text: String, loud: Bool = false) {
        broadcast(.chat(TeamChat(text: text, isLoud: loud ? true : nil)))
    }

    func sendDraw(_ draw: TeamDraw) {
        broadcast(.draw(draw))
    }

    func sendRace(_ s: PlazaRaceSignal) {
        broadcast(.race(s))
    }

    func sendPaint(_ note: PlazaPaintNote) {
        broadcast(.paint(note))
    }

    func requestProfile(memberID: String, timeout: Duration = .seconds(5)) async -> TeamMemberProfile? {
        guard let peer = links.first(where: { $0.value.memberID == memberID })?.key else { return nil }
        let id = UUID()
        return await withCheckedContinuation { continuation in
            let task = Task { [weak self] in
                try? await Task.sleep(for: timeout)
                self?.finishProfileRequest(id, with: nil)
            }
            pendingProfiles[id] = PendingProfile(memberID: memberID, continuation: continuation, timeout: task)
            send(.profileRequest, to: peer)
        }
    }

    // MARK: - Connections

    private func peerConnected(_ peer: TeamPeerID, initiatedByMe: Bool) {
        guard running else { return }
        linkCounter += 1
        let now = clock()
        links[peer] = Link(initiatedByMe: initiatedByMe, connectedAt: now, sequence: linkCounter, memberID: nil,
                           lastReceived: now, lastSent: now, lastInventory: now)
        let hello = TeamHello(memberID: settings.memberID, nickname: TeamSettings.validNickname(settings.nickname) ?? "",
                              protocolVersion: TeamWire.protocolVersion, current: currentCharacter)
        send(.hello(hello), to: peer)
    }

    /// Idempotent. The member leaves the table once its last connection is gone.
    private func dropLink(_ peer: TeamPeerID) {
        guard let link = links.removeValue(forKey: peer), let memberID = link.memberID else { return }
        guard !links.values.contains(where: { $0.memberID == memberID }) else { return }
        asleepMembers[memberID] = members[memberID]
        if asleepMembers.count > Self.maxAsleepMembers, let other = asleepMembers.keys.first(where: { $0 != memberID }) {
            asleepMembers[other] = nil
        }
        members[memberID] = nil
        for (id, pending) in pendingProfiles where pending.memberID == memberID { finishProfileRequest(id, with: nil) }
    }

    private func resetConnections() {
        links = [:]
        presenceOwed = false
        members = [:]
        asleepMembers = [:]
        hasIncompatiblePeer = false
        lastIncompatible = nil
        for id in Array(pendingProfiles.keys) { finishProfileRequest(id, with: nil) }
    }

    private func finishProfileRequest(_ id: UUID, with profile: TeamMemberProfile?) {
        guard let pending = pendingProfiles.removeValue(forKey: id) else { return }
        pending.timeout.cancel()
        pending.continuation.resume(returning: profile)
    }

    // MARK: - Receiving

    private func receive(_ message: TeamMessage, from peer: TeamPeerID) {
        guard running, links[peer] != nil else { return }
        links[peer]?.lastReceived = clock()
        if case .hello(let hello) = message {
            receiveHello(hello, from: peer)
            return
        }
        guard let memberID = links[peer]?.memberID else { return }
        switch message {
        case .hello:
            break
        case .presence(let presence):
            guard var member = members[memberID] else { return }
            // Schedule, team name, campfire and ice break are last-writer-wins: the newest stamp wins and a modified app can
            // always send a newer one. Each change costs a save, a re-draw of the plaza and a presence to everyone, so
            // a link may change them only so often; the rest is taken from its next presence (it repeats its values).
            var sharedAllowed = true
            if let link = links[peer],
               presence.schedule != link.lastSchedule || presence.teamName != link.lastTeamName
                || presence.campfire != link.lastCampfire || presence.iceBreak != link.lastIceBreak {
                sharedAllowed = links[peer]?.sharedValueChanges.take(now: clock()) == true
                if sharedAllowed {
                    links[peer]?.lastSchedule = presence.schedule
                    links[peer]?.lastTeamName = presence.teamName
                    links[peer]?.lastCampfire = presence.campfire
                    links[peer]?.lastIceBreak = presence.iceBreak
                }
            }
            if let nickname = TeamSettings.validNickname(presence.nickname) { member.nickname = nickname }
            member.character = presence.character.bounded
            member.inPlaza = presence.inPlaza
            member.tile = presence.tile
            member.facing = presence.facing
            member.isWalking = presence.isWalking
            member.isIdle = presence.isIdle ?? false
            member.nameColor = presence.nameColor
            member.isRunning = presence.isRunning ?? false
            member.takenItemSlot = presence.takenItemSlot
            member.focusEndsAt = PlazaFocus.accepted(presence.focusEndsAt, now: clock())
            member.isDiving = presence.isDiving ?? false
            member.evolutionStage = TeamEmote.pushTiles(presence.evolutionStage)
            member.ditto = PlazaDittoState.accepted(presence.ditto, now: clock())
            member.dittoReady = presence.dittoReady ?? false
            let mimic = presence.mimicOf.flatMap { $0.utf8.count <= TeamWire.maxFieldBytes ? $0 : nil }
            if mimic != member.mimicOf { member.mimicSeenAt = mimic == nil ? nil : clock() }
            member.mimicOf = mimic
            if sharedAllowed {
                member.iceBreak = presence.iceBreak
                member.campfire = presence.campfire
            }
            member.activity = presence.activity?.bounded
            member.bodySize = PlazaBodySize.clamped(presence.bodySize)
            member.isFlushed = presence.isFlushed == true
            member.game = PlazaGame.accepted(presence.game, now: clock())
            member.gameJoin = presence.gameJoin.flatMap { $0.utf8.count <= TeamWire.maxFieldBytes ? $0 : nil }
            member.gameBell = PlazaBerryBell.accepted(presence.gameBell)
            member.gameChoice = PlazaChipChoice.accepted(presence.gameChoice)
            member.gameBid = PlazaAuctionBid.accepted(presence.gameBid)
            member.gameRun = PlazaRaceRun.accepted(presence.gameRun)
            member.gameFlag = PlazaFlagReport.accepted(presence.gameFlag)
            members[memberID] = member
            // 코드가 막 바뀌어 이전 팀 링크가 아직 살아 있는 동안에는 받은 일정을 새 팀 몫으로 저장하지 않는다.
            // 팀 이름도 같다. 일정이나 이름 중 하나라도 받아들였으면 presence 는 한 번만 다시 보낸다.
            if sharedAllowed, settings.code == knownCode {
                var adopted = false
                if let schedule = presence.schedule, settings.adoptSchedule(schedule, now: clock()) {
                    sentSchedule = settings.schedule
                    adopted = true
                }
                if let name = presence.teamName, settings.adoptTeamName(name, now: clock()) {
                    sentTeamName = settings.teamNameStamp
                    adopted = true
                }
                if adopted { broadcastAdoption() }
            }
        case .inventory(let eventIDs, let reactionIDs):
            guard links[peer]?.inventoryReplies.take(now: clock()) == true else { return }
            sendMissing(eventIDs: Set(eventIDs), reactionIDs: Set(reactionIDs), to: peer)
        case .events(let events, let live):
            // Nothing honest sends more, and a store pass over a frame this size stops the main thread for seconds.
            guard events.count <= Self.batchSize else { return }
            // A synced frame is what an inventory asked for, so only so many come: each one is a pass over the store.
            if !live, links[peer]?.syncedFrames.take(now: clock()) != true { return }
            // A live frame is the sender's own news. Synced rows are other members' too, and nothing can check those.
            if live, events.contains(where: { $0.authorID != memberID }) { return }
            let added = feed.insert(events)
            // `publish` sends exactly one event per live frame, so a bigger "live" frame is not a moment
            // that just happened: store it, show nothing.
            if live, events.count == 1, let e = added.first, e.kind.isBig, e.occurredAt != nil { onBigEvent?(e) }
        case .reactions(let reactions, let live):
            guard reactions.count <= Self.batchSize else { return }
            if !live, links[peer]?.syncedFrames.take(now: clock()) != true { return }
            if live, reactions.contains(where: { $0.authorID != memberID }) { return }
            for r in feed.insert(reactions) {
                guard live, let event = feed.events.first(where: { $0.id == r.eventID }),
                      event.authorID == settings.memberID else { continue }
                onReactionToMine?(r, event)
            }
        case .emote(var emote):
            // A jump may carry an ice break, which the plaza adopts, saves and tells everyone in my next presence: the same
            // last-writer-wins value as in a presence, so it spends the same per-link budget. Out of budget the jump
            // still plays; the sender repeats its ice break in every presence, so the team converges.
            if let ice = emote.iceBreak, ice != links[peer]?.lastIceBreak {
                if links[peer]?.sharedValueChanges.take(now: clock()) == true {
                    links[peer]?.lastIceBreak = ice
                } else {
                    emote.iceBreak = nil
                }
            }
            onEmote?(memberID, emote)
        case .chat(let chat):
            if TeamChat.prepared(chat.text) == chat.text { onChat?(memberID, chat.text, chat.isLoud ?? false) }
        case .draw(let draw):
            guard links[peer]?.draws.take(now: clock()) == true else { return }
            onDraw?(memberID, draw)
        case .race(let signal):
            guard links[peer]?.raceSignals.take(now: clock()) == true, let accepted = PlazaRaceSignal.accepted(signal) else { return }
            onRace?(memberID, accepted)
        case .paint(let note):
            guard links[peer]?.paints.take(now: clock()) == true, let accepted = PlazaPaintNote.accepted(note) else { return }
            onPaint?(memberID, accepted)
        case .profileRequest:
            guard links[peer]?.profileReplies.take(now: clock()) == true else { return }
            send(.profile(profileProvider()), to: peer)
        case .profile(let profile):
            let bounded = profile.bounded
            for (id, pending) in pendingProfiles where pending.memberID == memberID {
                finishProfileRequest(id, with: bounded)
            }
        }
    }

    private func receiveHello(_ hello: TeamHello, from peer: TeamPeerID) {
        guard links[peer]?.memberID == nil else { return }
        guard hello.memberID.utf8.count <= TeamWire.maxFieldBytes else {
            refuse(peer)
            return
        }
        // A refusal holds this link only. Anyone can say any member ID, so remembering the ID would lock the real member out.
        if hello.protocolVersion != TeamWire.protocolVersion {
            markIncompatible()
            refuse(peer)
            return
        }
        if hello.memberID == settings.memberID || hello.memberID == PlazaDitto.sceneKey {
            refuse(peer)
            return
        }
        let memberID = hello.memberID
        links[peer]?.memberID = memberID
        let character = hello.current.bounded
        var member = members[memberID] ?? TeamMemberState(memberID: memberID, nickname: "", character: character,
                                                          inPlaza: false, tile: nil, facing: nil, isWalking: false)
        if let nickname = TeamSettings.validNickname(hello.nickname) { member.nickname = nickname }
        member.character = character
        members[memberID] = member
        asleepMembers[memberID] = nil

        // Both sides run the same rule, so they keep the same connection.
        let mine = settings.memberID
        let preferredInitiator = min(mine, memberID)
        let candidates = links.filter { $0.value.memberID == memberID }.sorted { $0.value.sequence > $1.value.sequence }
        let kept = candidates.first { ($0.value.initiatedByMe ? mine : memberID) == preferredInitiator } ?? candidates[0]
        for (other, _) in candidates where other != kept.key {
            transport.disconnect(other, coveredBy: kept.key)
            dropLink(other)
        }
        sendInventory(to: kept.key)
        send(.presence(makePresence()), to: kept.key)
    }

    /// A frame this version cannot read: the same as a mismatch, because resending it would only repeat it.
    private func receiveBadFrame(from peer: TeamPeerID) {
        guard running, links[peer] != nil else { return }
        markIncompatible()
        refuse(peer)
    }

    private func markIncompatible() {
        hasIncompatiblePeer = true
        lastIncompatible = clock()
    }

    /// Owner-initiated disconnects are silent, so the link leaves the table right here.
    private func refuse(_ peer: TeamPeerID) {
        transport.refuse(peer)
        dropLink(peer)
    }

    // MARK: - Sending

    private var currentCharacter: TeamMonSummary { character ?? profileProvider().current }

    /// Not private: a test reads what would go out.
    func makePresence() -> TeamPresence {
        // A game that is over (I left the plaza with its last state in hand) is not sent for ever.
        let game = PlazaGame.accepted(game, now: clock())
        let gameJoin = game == nil ? nil : gameJoin
        let gameBell = gameBell.flatMap { $0.game == game?.id ? $0 : nil }
        let gameChoice = gameChoice.flatMap { $0.game == game?.id ? $0 : nil }
        let gameBid = gameBid.flatMap { $0.game == game?.id ? $0 : nil }
        let gameRun = gameRun.flatMap { $0.game == game?.id ? $0 : nil }
        let gameFlag = gameFlag.flatMap { $0.game == game?.id ? $0 : nil }
        return TeamPresence(nickname: TeamSettings.validNickname(settings.nickname) ?? "", character: currentCharacter,
                     inPlaza: inPlaza, tile: tile, facing: facing, isWalking: isWalking, isIdle: isIdle ? true : nil,
                     nameColor: settings.nameColor, isRunning: isRunning ? true : nil, takenItemSlot: takenItemSlot,
                     focusEndsAt: focusEndsAt,
                     isDiving: isDiving ? true : nil, evolutionStage: { let n = evolutionStage(); return n > 1 ? n : nil }(),
                     schedule: settings.code == knownCode ? settings.schedule : nil,
                     teamName: settings.code == knownCode ? settings.teamNameStamp : nil,
                     ditto: dittoState, dittoReady: dittoReady ? true : nil, mimicOf: mimicOf, iceBreak: iceBreak, campfire: campfire,
                     activity: activity, bodySize: bodySize,
                     isFlushed: isFlushed ? true : nil, game: game, gameJoin: gameJoin, gameBell: gameBell, gameChoice: gameChoice, gameBid: gameBid, gameRun: gameRun, gameFlag: gameFlag)
    }

    private func send(_ message: TeamMessage, to peer: TeamPeerID) {
        guard links[peer] != nil else { return }
        links[peer]?.lastSent = clock()
        transport.send(message, to: peer)
    }

    private func broadcast(_ message: TeamMessage) {
        guard running else { return }
        for (peer, link) in links where link.memberID != nil { send(message, to: peer) }
    }

    /// An adopted shared value changed what I send: tell everyone at once, unless that was done a moment ago, then with the
    /// next tick, and once for all the changes in between.
    private func broadcastAdoption() {
        if clock().timeIntervalSince(lastAdoptionBroadcast) >= Self.adoptionBroadcastInterval {
            sendAdoptedPresence()
        } else {
            presenceOwed = true
        }
    }

    private func sendAdoptedPresence() {
        presenceOwed = false
        lastAdoptionBroadcast = clock()
        broadcast(.presence(makePresence()))
    }

    private func sendInventory(to peer: TeamPeerID) {
        links[peer]?.lastInventory = clock()
        send(.inventory(eventIDs: Array(feed.eventIDs), reactionIDs: Array(feed.reactionIDs)), to: peer)
    }

    private func sendMissing(eventIDs: Set<String>, reactionIDs: Set<String>, to peer: TeamPeerID) {
        let events = feed.events(notIn: eventIDs)
        for start in stride(from: 0, to: events.count, by: Self.batchSize) {
            send(.events(Array(events[start..<min(start + Self.batchSize, events.count)]), live: false), to: peer)
        }
        let reactions = feed.reactions(notIn: reactionIDs)
        for start in stride(from: 0, to: reactions.count, by: Self.batchSize) {
            send(.reactions(Array(reactions[start..<min(start + Self.batchSize, reactions.count)]), live: false), to: peer)
        }
    }
}
