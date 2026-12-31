import XCTest
@testable import PokeTokenBar

final class TeamWireTests: XCTestCase {
    private let event = TeamEvent(
        id: "e1", authorID: "m1", authorNickname: "Ash", kind: .hatch,
        speciesID: 25, fromSpeciesID: nil, speciesName: "Pikachu", fromSpeciesName: nil,
        form: nil, isShiny: true, nature: nil, rarity: .rare,
        day: "2026-10-29", occurredAt: Date(timeIntervalSince1970: 1_790_000_000.123))
    private let reaction = TeamReaction(
        id: "r1", eventID: "e1", authorID: "m2", authorNickname: "Misty",
        kind: .comment, text: "nice", createdAt: Date(timeIntervalSince1970: 1_790_000_100.5))
    private let mon = TeamMonSummary(speciesID: 25, isShiny: false, form: nil, speciesName: "Pikachu")

    private let presence = TeamPresence(
        nickname: "Ash", character: TeamMonSummary(speciesID: 25, isShiny: true, form: nil, speciesName: "Pikachu", gender: .female),
        inPlaza: true, tile: TilePoint(x: 3, y: 4), facing: .left, isWalking: true)

    /// A megaphone line reads as an ordinary line in v2.5.602 and earlier.
    func testMegaphoneFlagIsOptionalOnTheWire() throws {
        let loud = TeamMessage.chat(TeamChat(text: "점심!", isLoud: true))
        var decoder = TeamWire.FrameDecoder()
        XCTAssertEqual(try decoder.append(try TeamWire.encode(loud)), [loud])
        let plain = String(decoding: try TeamWire.encode(.chat(TeamChat(text: "a"))).dropFirst(4), as: UTF8.self)
        XCTAssertFalse(plain.contains("isLoud"))
    }

    /// A greeting reads as an ordinary targeted emote (over the sender only) in v2.5.605 and earlier.
    func testGreetingFlagIsOptionalOnTheWire() throws {
        let greeting = TeamMessage.emote(TeamEmote(kind: .heart, targetMemberID: "m", isShared: true))
        var decoder = TeamWire.FrameDecoder()
        XCTAssertEqual(try decoder.append(try TeamWire.encode(greeting)), [greeting])
        let plain = String(decoding: try TeamWire.encode(.emote(TeamEmote(kind: .heart, targetMemberID: "m"))).dropFirst(4),
                           as: UTF8.self)
        XCTAssertFalse(plain.contains("isShared"))
        let earlier = frame(#"{"emote":{"_0":{"kind":"heart","targetMemberID":"m"}}}"#)
        var earlierDecoder = TeamWire.FrameDecoder()
        guard case .emote(let e)? = try earlierDecoder.append(earlier).first else { return XCTFail("not an emote") }
        XCTAssertNil(e.isShared)
    }

    /// A one-tile tackle leaves the push out, so it reads the same in v2.5.610 and earlier, which push one tile.
    /// Whatever a teammate sends, a tackle pushes one to three tiles.
    func testTacklePushTilesAreOptionalAndKeptInRange() throws {
        let strong = TeamMessage.emote(TeamEmote(kind: .tackle, targetMemberID: "m", pushTiles: 3))
        var decoder = TeamWire.FrameDecoder()
        XCTAssertEqual(try decoder.append(try TeamWire.encode(strong)), [strong])
        let plain = String(decoding: try TeamWire.encode(.emote(TeamEmote(kind: .tackle, targetMemberID: "m"))).dropFirst(4),
                           as: UTF8.self)
        XCTAssertFalse(plain.contains("pushTiles"))
        let earlier = frame(#"{"emote":{"_0":{"kind":"tackle","targetMemberID":"m"}}}"#)
        var earlierDecoder = TeamWire.FrameDecoder()
        guard case .emote(let e)? = try earlierDecoder.append(earlier).first else { return XCTFail("not an emote") }
        XCTAssertNil(e.pushTiles)
        XCTAssertEqual([nil, 0, 1, 2, 3, 4, 99, -5].map(TeamEmote.pushTiles), [1, 1, 1, 2, 3, 3, 3, 1])
    }

    /// A drag's step-back count is optional like a tackle's, and it round-trips.
    func testDragPushTilesAreOptionalAndRoundTrip() throws {
        let two = TeamMessage.emote(TeamEmote(kind: .drag, targetMemberID: "m", pushTiles: 2))
        var decoder = TeamWire.FrameDecoder()
        XCTAssertEqual(try decoder.append(try TeamWire.encode(two)), [two])
        let plain = String(decoding: try TeamWire.encode(.emote(TeamEmote(kind: .drag, targetMemberID: "m"))).dropFirst(4), as: UTF8.self)
        XCTAssertFalse(plain.contains("pushTiles"))
        var again = TeamWire.FrameDecoder()
        guard case .emote(let e)? = try again.append(frame(#"{"emote":{"_0":{"kind":"drag","targetMemberID":"m","pushTiles":2}}}"#)).first
        else { return XCTFail("not an emote") }
        XCTAssertEqual(e, TeamEmote(kind: .drag, targetMemberID: "m", pushTiles: 2))
    }

    /// A picked name colour is sent only when there is one, and earlier versions' presence reads as none.
    func testNameColorIsOptionalOnTheWire() throws {
        var colored = presence
        colored.nameColor = 0xFF9ECF
        var decoder = TeamWire.FrameDecoder()
        XCTAssertEqual(try decoder.append(try TeamWire.encode(.presence(colored))), [.presence(colored)])
        let plain = String(decoding: try TeamWire.encode(.presence(presence)).dropFirst(4), as: UTF8.self)
        XCTAssertFalse(plain.contains("nameColor"))
        let earlier = frame(#"{"presence":{"_0":{"nickname":"Ash","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"isWalking":false}}}"#)
        var earlierDecoder = TeamWire.FrameDecoder()
        guard case .presence(let p)? = try earlierDecoder.append(earlier).first else { return XCTFail("not a presence") }
        XCTAssertNil(p.nameColor)
    }

    /// The shared plaza schedule is sent only when set; an unknown season period reads as a day.
    func testScheduleIsOptionalOnTheWire() throws {
        let plain = String(decoding: try TeamWire.encode(.presence(presence)).dropFirst(4), as: UTF8.self)
        XCTAssertFalse(plain.contains("schedule"))
        var withSchedule = presence
        withSchedule.schedule = PlazaSchedule(coreStart: 9, coreEnd: 18, seasonPeriod: "month",
                                              changedAt: Date(timeIntervalSince1970: 1_790_000_000.5),
                                              changedBy: "m1", changedByName: "Ash")
        var decoder = TeamWire.FrameDecoder()
        XCTAssertEqual(try decoder.append(try TeamWire.encode(.presence(withSchedule))), [.presence(withSchedule)])
        let json = #"{"presence":{"_0":{"nickname":"Ash","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"isWalking":false,"schedule":{"coreStart":10,"coreEnd":16,"seasonPeriod":"season","changedAt":1790000000,"changedBy":"m","changedByName":"A"}}}}"#
        var d2 = TeamWire.FrameDecoder()
        guard case .presence(let p)? = try d2.append(frame(json)).first, let sch = p.schedule else { return XCTFail("no schedule") }
        XCTAssertEqual(sch.season, .winter)
    }

    /// 손으로 쓴 Codable 은 새 선택 필드를 키 목록에 빼먹어도 컴파일되지만, 합성이면 모든 필드가 오간다.
    func testEveryOptionalFieldSurvivesARoundTrip() throws {
        var full = presence
        full.tile = TilePoint(x: 3, y: 4)
        full.facing = .left
        full.isIdle = true
        full.nameColor = 0xFF9ECF
        full.isRunning = true
        full.takenItemSlot = 2
        full.focusEndsAt = Date(timeIntervalSince1970: 1_790_000_000.5)
        full.isDiving = true
        full.evolutionStage = 2
        full.bodySize = 3
        full.isFlushed = true
        full.mimicOf = "m1"
        full.iceBreak = PlazaIceBreak(at: 1_790_000_000.5, pond: TilePoint(x: 5, y: 13))
        full.schedule = PlazaSchedule(coreStart: 9, coreEnd: 18, seasonPeriod: "week",
                                      changedAt: Date(timeIntervalSince1970: 1_790_000_000.5),
                                      changedBy: "m1", changedByName: "Ash")
        full.teamName = TeamNameStamp(name: "개발팀", changedAt: Date(timeIntervalSince1970: 1_790_000_000.5), changedBy: "m1")
        var decoder = TeamWire.FrameDecoder()
        XCTAssertEqual(try decoder.append(try TeamWire.encode(.presence(full))), [.presence(full)])
    }

    func testNatureIsOptionalOnTheWire() throws {
        let plain = String(decoding: try TeamWire.encode(.presence(presence)).dropFirst(4), as: UTF8.self)
        XCTAssertFalse(plain.contains("nature"), "earlier versions read the frame as before")
        var titled = presence
        titled.character.nature = .naive
        var decoder = TeamWire.FrameDecoder()
        XCTAssertEqual(try decoder.append(try TeamWire.encode(.presence(titled))), [.presence(titled)])
        let hello = TeamHello(memberID: "m", nickname: "Ash", protocolVersion: TeamWire.protocolVersion, current: titled.character)
        XCTAssertEqual(try decoder.append(try TeamWire.encode(.hello(hello))), [.hello(hello)])
    }

    /// A nature this version cannot read costs only the nature, never the member's position or character.
    func testUnreadableNatureDropsOnlyTheNature() throws {
        for nature in [#""sleepy""#, "7", "{}", "null"] {
            let json = #"{"presence":{"_0":{"nickname":"Ash","character":{"speciesID":25,"isShiny":false,"speciesName":"P","nature":"#
                + nature + #"},"inPlaza":true,"tile":{"x":3,"y":4},"isWalking":true}}}"#
            var decoder = TeamWire.FrameDecoder()
            guard case .presence(let p)? = try decoder.append(frame(json)).first else { return XCTFail("presence dropped: \(nature)") }
            XCTAssertNil(p.character.nature, nature)
            XCTAssertEqual(p.character.speciesID, 25)
            XCTAssertEqual(p.tile, TilePoint(x: 3, y: 4))
        }
    }

    /// A schedule this version cannot read costs only the schedule, never the member's position or name.
    func testMalformedScheduleDropsOnlyTheSchedule() throws {
        let head = #"{"presence":{"_0":{"nickname":"Ash","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"tile":{"x":3,"y":4},"facing":"left","isWalking":true,"nameColor":16752335,"schedule":"#
        let bad = [#"{"coreStart":"ten","coreEnd":16,"seasonPeriod":"day","changedAt":1790000000,"changedBy":"m","changedByName":"A"}"#,
                   #"{"coreStart":10,"coreEnd":16,"seasonPeriod":"day","changedAt":1790000000,"changedByName":"A"}"#]
        for schedule in bad {
            var decoder = TeamWire.FrameDecoder()
            guard case .presence(let p)? = try decoder.append(frame(head + schedule + "}}}")).first else {
                return XCTFail("presence dropped")
            }
            XCTAssertNil(p.schedule)
            XCTAssertEqual(p.nickname, "Ash")
            XCTAssertEqual(p.tile, TilePoint(x: 3, y: 4))
            XCTAssertEqual(p.facing, .left)
            XCTAssertTrue(p.isWalking)
            XCTAssertEqual(p.nameColor, 16752335)
        }
    }

    /// Running is sent only when true, and earlier versions' presence reads as walking.
    func testRunningFlagIsOptionalOnTheWire() throws {
        var running = presence
        running.isRunning = true
        var decoder = TeamWire.FrameDecoder()
        XCTAssertEqual(try decoder.append(try TeamWire.encode(.presence(running))), [.presence(running)])
        let plain = String(decoding: try TeamWire.encode(.presence(presence)).dropFirst(4), as: UTF8.self)
        XCTAssertFalse(plain.contains("isRunning"))
        let earlier = frame(#"{"presence":{"_0":{"nickname":"Ash","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"isWalking":true}}}"#)
        var earlierDecoder = TeamWire.FrameDecoder()
        guard case .presence(let p)? = try earlierDecoder.append(earlier).first else { return XCTFail("not a presence") }
        XCTAssertNil(p.isRunning)
    }

    /// A firework names its style. Plain emotes leave the field out, and an emote without one reads as none.
    func testFireworkStyleIsOptionalOnTheWire() throws {
        let firework = TeamMessage.emote(TeamEmote(kind: .firework, targetMemberID: nil, fireworkStyle: "willow"))
        var decoder = TeamWire.FrameDecoder()
        XCTAssertEqual(try decoder.append(try TeamWire.encode(firework)), [firework])
        let plain = String(decoding: try TeamWire.encode(.emote(TeamEmote(kind: .heart, targetMemberID: nil))).dropFirst(4),
                           as: UTF8.self)
        XCTAssertFalse(plain.contains("fireworkStyle"))
        let noStyle = TeamMessage.emote(TeamEmote(kind: .firework, targetMemberID: nil))
        XCTAssertEqual(try decoder.append(try TeamWire.encode(noStyle)), [noStyle])
    }

    /// Doing anything else stops the sender's dance, except the Ditto host's copy jump and the shared moments. A new kind must choose here.
    func testWhichEmotesEndTheSendersDance() {
        let ends: Set<TeamEmoteKind> = [.heart, .lol, .party, .exclaim, .question, .tackle, .jump, .firework, .decoyFound, .snowball, .mimicTackle, .pray, .drag, .treeShake, .fortune]
        for kind in TeamEmoteKind.allCases { XCTAssertEqual(kind.endsSendersDance, ends.contains(kind), "\(kind)") }
        XCTAssertEqual(Set(TeamEmoteKind.allCases.filter { !$0.endsSendersDance }), [.groupPhoto, .pickup, .dance, .decoyJump, .decoyTackle, .pull, .mimicFound])
        XCTAssertFalse(TeamEmoteKind.treeShake.notifiesTarget)
    }

    /// A tree shake carries the strength in `pushTiles` and, only when it dropped an item, `treeDrop`. Nothing else is added to it.
    func testTreeDropIsOptionalOnTheWire() throws {
        func json(_ e: TeamEmote) throws -> String { String(decoding: try TeamWire.encode(.emote(e)).dropFirst(4), as: UTF8.self) }
        var decoder = TeamWire.FrameDecoder()
        let plain = TeamEmote(kind: .treeShake, targetMemberID: nil)
        XCTAssertFalse(try json(plain).contains("treeDrop"))
        XCTAssertFalse(try json(plain).contains("pushTiles"), "level 1 is left out like every kind's")
        let drop = TeamEmote(kind: .treeShake, targetMemberID: nil, pushTiles: 3, treeDrop: .mint)
        XCTAssertTrue(try json(drop).contains("\"treeDrop\":\"mint\""))
        XCTAssertTrue(try json(drop).contains("\"pushTiles\":3"))
        XCTAssertEqual(try decoder.append(try TeamWire.encode(.emote(drop))), [.emote(drop)])
        XCTAssertEqual(try decoder.append(try TeamWire.encode(.emote(plain))), [.emote(plain)])
        XCTAssertTrue(try json(TeamEmote(kind: .treeShake, targetMemberID: nil, pushTiles: 2)).contains("\"pushTiles\":2"))
    }

    /// A snowball names the way it flew. Every other kind leaves the field out, and an earlier version's frame reads as none.
    func testSnowballDirectionIsOptionalOnTheWire() throws {
        let ball = TeamMessage.emote(TeamEmote(kind: .snowball, targetMemberID: "m", pushTiles: 2, snowballDirection: .left))
        var decoder = TeamWire.FrameDecoder()
        XCTAssertEqual(try decoder.append(try TeamWire.encode(ball)), [ball])
        let tackle = String(decoding: try TeamWire.encode(.emote(TeamEmote(kind: .tackle, targetMemberID: "m"))).dropFirst(4),
                            as: UTF8.self)
        XCTAssertFalse(tackle.contains("snowballDirection"), "An encoded tackle has no `snowballDirection` key")
        let old = frame(#"{"emote":{"_0":{"kind":"tackle","targetMemberID":"m"}}}"#)
        XCTAssertEqual(try decoder.append(old), [.emote(TeamEmote(kind: .tackle, targetMemberID: "m"))])
    }

    /// A direction this version does not know skips the frame, and the frames after it still decode.
    func testASnowballWithAnUnknownDirectionIsSkipped() throws {
        let bad = try rewritten(.emote(TeamEmote(kind: .snowball, targetMemberID: nil, snowballDirection: .up))) { json in
            var inner = json["emote"] as! [String: Any]
            var body = inner["_0"] as! [String: Any]
            body["snowballDirection"] = "north"
            inner["_0"] = body
            json["emote"] = inner
        }
        var decoder = TeamWire.FrameDecoder()
        let known = try TeamWire.encode(.profileRequest)
        XCTAssertEqual(try decoder.append(bad + known), [.profileRequest])
    }

    /// A dance names its style. Other emotes leave the field out, and an earlier version's frame reads as none.
    func testDanceStyleIsOptionalOnTheWire() throws {
        let dance = TeamMessage.emote(TeamEmote(kind: .dance, targetMemberID: nil, danceStyle: "bigHop"))
        var decoder = TeamWire.FrameDecoder()
        XCTAssertEqual(try decoder.append(try TeamWire.encode(dance)), [dance])
        let plain = String(decoding: try TeamWire.encode(.emote(TeamEmote(kind: .heart, targetMemberID: nil))).dropFirst(4),
                           as: UTF8.self)
        XCTAssertFalse(plain.contains("danceStyle"))
        let noStyle = String(decoding: try TeamWire.encode(.emote(TeamEmote(kind: .dance, targetMemberID: nil))).dropFirst(4),
                             as: UTF8.self)
        XCTAssertFalse(noStyle.contains("danceStyle"), "nil is left out of the JSON")
        XCTAssertTrue(String(decoding: try TeamWire.encode(dance).dropFirst(4), as: UTF8.self).contains("\"danceStyle\":\"bigHop\""))
    }

    /// A dance says when the dancer began. An earlier version's dance has no such field and reads as nil.
    func testDanceSinceIsOptionalOnTheWireAndComesBackExactly() throws {
        let since = 1_794_000_123.456789
        let dance = TeamMessage.emote(TeamEmote(kind: .dance, targetMemberID: nil, danceStyle: "spin", danceSince: since))
        var decoder = TeamWire.FrameDecoder()
        XCTAssertEqual(try decoder.append(try TeamWire.encode(dance)), [dance])
        let old = TeamMessage.emote(TeamEmote(kind: .dance, targetMemberID: nil, danceStyle: "spin"))
        XCTAssertFalse(String(decoding: try TeamWire.encode(old).dropFirst(4), as: UTF8.self).contains("danceSince"))
    }

    /// A pickup names its item slot, and presence carries the latest slot known taken. Both are left out when absent,
    /// and earlier versions' frames read as none.
    func testItemFieldsAreOptionalOnTheWire() throws {
        let pickup = TeamMessage.emote(TeamEmote(kind: .pickup, targetMemberID: nil, itemSlot: 160_000))
        var decoder = TeamWire.FrameDecoder()
        XCTAssertEqual(try decoder.append(try TeamWire.encode(pickup)), [pickup])
        var picked = presence
        picked.takenItemSlot = 160_000
        XCTAssertEqual(try decoder.append(try TeamWire.encode(.presence(picked))), [.presence(picked)])
        let plain = String(decoding: try TeamWire.encode(.presence(presence)).dropFirst(4), as: UTF8.self)
        XCTAssertFalse(plain.contains("takenItemSlot"))
        let plainEmote = String(decoding: try TeamWire.encode(.emote(TeamEmote(kind: .heart, targetMemberID: nil))).dropFirst(4),
                                as: UTF8.self)
        XCTAssertFalse(plainEmote.contains("itemSlot"))
    }

    /// An idle flag is sent only when true, so v2.5.602 and earlier read every other presence byte for byte.
    func testIdleFlagIsOptionalOnTheWire() throws {
        var idle = presence
        idle.isIdle = true
        var decoder = TeamWire.FrameDecoder()
        XCTAssertEqual(try decoder.append(try TeamWire.encode(.presence(idle))), [.presence(idle)])
        let plain = String(decoding: try TeamWire.encode(.presence(presence)).dropFirst(4), as: UTF8.self)
        XCTAssertFalse(plain.contains("isIdle"))
        let earlier = frame(#"{"presence":{"_0":{"nickname":"Ash","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"isWalking":false}}}"#)
        var earlierDecoder = TeamWire.FrameDecoder()
        guard case .presence(let p)? = try earlierDecoder.append(earlier).first else { return XCTFail("not a presence") }
        XCTAssertNil(p.isIdle)
    }

    /// Diving and the evolution stage are sent only when true / above 1; earlier JSON without the keys still decodes.
    func testPondFieldsAreOptionalAndOmitted() throws {
        let plain = String(decoding: try TeamWire.encode(.presence(presence)).dropFirst(4), as: UTF8.self)
        XCTAssertFalse(plain.contains("isDiving"))
        XCTAssertFalse(plain.contains("evolutionStage"))
        var pond = presence
        pond.isDiving = true
        pond.evolutionStage = 2
        var decoder = TeamWire.FrameDecoder()
        XCTAssertEqual(try decoder.append(try TeamWire.encode(.presence(pond))), [.presence(pond)])
        let earlier = frame(#"{"presence":{"_0":{"nickname":"Ash","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"isWalking":false}}}"#)
        var d2 = TeamWire.FrameDecoder()
        guard case .presence(let p)? = try d2.append(earlier).first else { return XCTFail("not a presence") }
        XCTAssertNil(p.isDiving)
        XCTAssertNil(p.evolutionStage)
    }

    /// The focus end time is left out when nil, and v2.5.613 ignores the key.
    func testPresenceFocusIsOptionalForEarlierVersions() throws {
        let plain = String(decoding: try TeamWire.encode(.presence(presence)).dropFirst(4), as: UTF8.self)
        XCTAssertFalse(plain.contains("focusEndsAt"))
        var focused = presence
        focused.focusEndsAt = Date(timeIntervalSince1970: 1_800_000_000)
        var decoder = TeamWire.FrameDecoder()
        XCTAssertEqual(try decoder.append(try TeamWire.encode(.presence(focused))), [.presence(focused)])
        let withoutKey = frame(#"{"presence":{"_0":{"nickname":"Ash","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"isWalking":false}}}"#)
        var d2 = TeamWire.FrameDecoder()
        guard case .presence(let p)? = try d2.append(withoutKey).first else { return XCTFail("not a presence") }
        XCTAssertNil(p.focusEndsAt)
        struct EarlierPresence: Codable {
            var nickname: String
            var character: TeamMonSummary
            var inPlaza: Bool
            var tile: TilePoint?
            var facing: PlazaDirection?
            var isWalking: Bool
            var isIdle: Bool?
            var nameColor: UInt32?
            var isRunning: Bool?
            var takenItemSlot: Int?
        }
        let body = try JSONEncoder().encode(focused)
        XCTAssertTrue(String(decoding: body, as: UTF8.self).contains("focusEndsAt"))
        XCTAssertEqual(try JSONDecoder().decode(EarlierPresence.self, from: body).nickname, "Ash")
    }

    private var allMessages: [TeamMessage] {
        [
            .hello(TeamHello(memberID: "m1", nickname: "Ash", protocolVersion: TeamWire.protocolVersion, current: mon)),
            .inventory(eventIDs: ["e1", "e2"], reactionIDs: ["r1"]),
            .events([event], live: true),
            .reactions([reaction], live: false),
            .profileRequest,
            .presence(presence),
            .emote(TeamEmote(kind: .heart, targetMemberID: "m2")),
            .emote(TeamEmote(kind: .question, targetMemberID: nil)),
            .chat(TeamChat(text: "같이 점심?")),
            .draw(TeamDraw(game: "g", turn: 2, seq: 7, op: .stroke, color: 3, width: 1, points: [1, 2, 3, 4])),
            .race(PlazaRaceSignal(game: "g", round: 1, action: .tackle, target: "m2", direction: .up, tiles: 1, tile: TilePoint(x: 1, y: 2))),
            .paint(PlazaPaintNote.steps(game: "g", PlazaPaintBatch(seq: 1, cells: [0, 1]))),
            .profile(TeamMemberProfile(memberID: "m1", nickname: "Ash", current: mon,
                dex: [TeamDexSpecies(speciesID: 25, form: nil, name: "Pikachu", rarity: .rare, hasShiny: true, hasNormal: false)])),
        ]
    }

    func testADrawMessageRoundTrips() throws {
        let draw = TeamMessage.draw(TeamDraw(game: "g", turn: 2, seq: 7, op: .stroke, color: 3, width: 1, points: [1, 2, 3, 4]))
        var decoder = TeamWire.FrameDecoder()
        XCTAssertEqual(try decoder.append(try TeamWire.encode(draw)), [draw])
    }

    func testAnUnreadableDrawIsSkippedAndTheLinkStays() throws {
        let chat = TeamMessage.chat(TeamChat(text: "hi"))
        var decoder = TeamWire.FrameDecoder()
        let bad = frame(#"{"draw":{"_0":{"game":"g","turn":0,"seq":0,"op":"fill"}}}"#)
        XCTAssertEqual(try decoder.append(bad + (try TeamWire.encode(chat))), [chat])
    }

    func testRoundTripEveryCase() throws {
        for m in allMessages {
            var decoder = TeamWire.FrameDecoder()
            let out = try decoder.append(try TeamWire.encode(m))
            XCTAssertEqual(out, [m])
        }
    }

    func testDecoderHandlesSplitAndCoalescedChunks() throws {
        let a = allMessages[1], b = allMessages[2]
        let bytes = try TeamWire.encode(a) + TeamWire.encode(b)
        var decoder = TeamWire.FrameDecoder()
        var out: [TeamMessage] = []
        for byte in bytes { out += try decoder.append(Data([byte])) }
        XCTAssertEqual(out, [a, b])
        var d2 = TeamWire.FrameDecoder()
        XCTAssertEqual(try d2.append(bytes), [a, b])
    }

    func testOversizedFrameThrows() {
        var len = UInt32(TeamWire.maxFrameBytes + 1).bigEndian
        let header = Data(bytes: &len, count: 4)
        var decoder = TeamWire.FrameDecoder()
        XCTAssertThrowsError(try decoder.append(header)) {
            XCTAssertEqual($0 as? TeamWire.WireError, .frameTooLarge)
        }
    }

    func testGarbageJSONThrowsMalformed() {
        let body = Data("not json!".utf8)
        var len = UInt32(body.count).bigEndian
        let frame = Data(bytes: &len, count: 4) + body
        var decoder = TeamWire.FrameDecoder()
        XCTAssertThrowsError(try decoder.append(frame)) {
            XCTAssertEqual($0 as? TeamWire.WireError, .malformed)
        }
    }

    func testPresenceRoundTrip() throws {
        var decoder = TeamWire.FrameDecoder()
        XCTAssertEqual(try decoder.append(try TeamWire.encode(.presence(presence))), [.presence(presence)])
        let away = TeamPresence(nickname: "Ash", character: mon, inPlaza: false, tile: nil, facing: nil, isWalking: false)
        var d2 = TeamWire.FrameDecoder()
        XCTAssertEqual(try d2.append(try TeamWire.encode(.presence(away))), [.presence(away)])
    }

    func testEmoteRoundTrip() throws {
        for target in ["m2", nil] as [String?] {
            let m = TeamMessage.emote(TeamEmote(kind: .party, targetMemberID: target))
            var decoder = TeamWire.FrameDecoder()
            XCTAssertEqual(try decoder.append(try TeamWire.encode(m)), [m])
        }
    }

    func testNotifyingEmotesAreOnlyHeartLolParty() {
        for kind in TeamEmoteKind.allCases {
            XCTAssertEqual(kind.notifiesTarget, [.heart, .lol, .party].contains(kind), "\(kind)")
        }
    }

    func testPresenceJSONHasOnlyPlazaFields() throws {
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(presence)) as? [String: Any]
        XCTAssertEqual(Set(json?.keys ?? [:].keys), ["nickname", "character", "inPlaza", "tile", "facing", "isWalking"])
    }

    private let bell = PlazaBerryBell(game: "g1", clears: 2, flip: 9, ms: 412, right: true, serial: 3)

    func testAPresenceWithABellRoundTrips() throws {
        var p = presence
        p.gameBell = bell
        var decoder = TeamWire.FrameDecoder()
        let got = try decoder.append(try TeamWire.encode(.presence(p)))
        XCTAssertEqual(got, [.presence(p)])
        guard case .presence(let back) = got[0] else { return XCTFail() }
        XCTAssertEqual(back.gameBell, bell)
    }

    func testAPresenceWithoutABellDecodesAsBefore() throws {
        let text = String(decoding: try TeamWire.encode(.presence(presence)).dropFirst(4), as: UTF8.self)
        XCTAssertFalse(text.contains("gameBell"))
        var decoder = TeamWire.FrameDecoder()
        let got = try decoder.append(try TeamWire.encode(.presence(presence)))
        guard case .presence(let back) = got[0] else { return XCTFail() }
        XCTAssertNil(back.gameBell)
        XCTAssertEqual(back.nickname, "Ash")
    }

    func testALaterBellShapeIsDroppedAndTheFrameKept() throws {
        let json = #"{"presence":{"_0":{"nickname":"Ash","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"tile":{"x":3,"y":4},"facing":"left","isWalking":true,"gameBell":{"game":3}}}}"#
        var decoder = TeamWire.FrameDecoder()
        let got = try decoder.append(frame(json))
        guard case .presence(let back) = got.first else { return XCTFail("frame lost") }
        XCTAssertNil(back.gameBell)
        XCTAssertEqual(back.nickname, "Ash")
        XCTAssertEqual(back.tile, TilePoint(x: 3, y: 4))
    }

    private let choice = PlazaChipChoice(game: "g1", step: 4, take: true, serial: 2)

    func testAPresenceWithAChoiceRoundTrips() throws {
        var p = presence
        p.gameChoice = choice
        var decoder = TeamWire.FrameDecoder()
        let got = try decoder.append(try TeamWire.encode(.presence(p)))
        XCTAssertEqual(got, [.presence(p)])
        guard case .presence(let back) = got[0] else { return XCTFail() }
        XCTAssertEqual(back.gameChoice, choice)
    }

    func testAPresenceWithoutAChoiceDecodesAsBefore() throws {
        let text = String(decoding: try TeamWire.encode(.presence(presence)).dropFirst(4), as: UTF8.self)
        XCTAssertFalse(text.contains("gameChoice"))
        var decoder = TeamWire.FrameDecoder()
        let got = try decoder.append(try TeamWire.encode(.presence(presence)))
        guard case .presence(let back) = got[0] else { return XCTFail() }
        XCTAssertNil(back.gameChoice)
        XCTAssertEqual(back.nickname, "Ash")
    }

    private let bid = PlazaAuctionBid(game: "g1", round: 3, card: 7)

    func testAPresenceWithABidRoundTrips() throws {
        var p = presence
        p.gameBid = bid
        var decoder = TeamWire.FrameDecoder()
        let got = try decoder.append(try TeamWire.encode(.presence(p)))
        XCTAssertEqual(got, [.presence(p)])
        guard case .presence(let back) = got[0] else { return XCTFail() }
        XCTAssertEqual(back.gameBid, bid)
    }

    func testAPresenceWithoutABidDecodesAsBefore() throws {
        let text = String(decoding: try TeamWire.encode(.presence(presence)).dropFirst(4), as: UTF8.self)
        XCTAssertFalse(text.contains("gameBid"))
        var decoder = TeamWire.FrameDecoder()
        let got = try decoder.append(try TeamWire.encode(.presence(presence)))
        guard case .presence(let back) = got[0] else { return XCTFail() }
        XCTAssertNil(back.gameBid)
        XCTAssertEqual(back.nickname, "Ash")
    }

    func testALaterBidShapeIsDroppedAndTheFrameKept() throws {
        let json = #"{"presence":{"_0":{"nickname":"Ash","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"tile":{"x":3,"y":4},"facing":"left","isWalking":true,"gameBid":{"game":3}}}}"#
        var decoder = TeamWire.FrameDecoder()
        let got = try decoder.append(frame(json))
        guard case .presence(let back) = got.first else { return XCTFail("frame lost") }
        XCTAssertNil(back.gameBid)
        XCTAssertEqual(back.nickname, "Ash")
        XCTAssertEqual(back.tile, TilePoint(x: 3, y: 4))
    }

    private let run = PlazaRaceRun(game: "g1", round: 2, tile: TilePoint(x: 5, y: 9), facing: .up, stunned: true, protected: nil, away: nil, finishMs: 12_345)
    private let raceSignal = PlazaRaceSignal(game: "g1", round: 2, action: .tackle, target: "m2", direction: .left, tiles: 2, tile: TilePoint(x: 5, y: 9))

    func testAPresenceWithARunRoundTrips() throws {
        var p = presence
        p.gameRun = run
        var decoder = TeamWire.FrameDecoder()
        let got = try decoder.append(try TeamWire.encode(.presence(p)))
        XCTAssertEqual(got, [.presence(p)])
        guard case .presence(let back) = got[0] else { return XCTFail() }
        XCTAssertEqual(back.gameRun, run)
    }

    func testAPresenceWithoutARunDecodesAsBefore() throws {
        let text = String(decoding: try TeamWire.encode(.presence(presence)).dropFirst(4), as: UTF8.self)
        XCTAssertFalse(text.contains("gameRun"))
        var decoder = TeamWire.FrameDecoder()
        let got = try decoder.append(try TeamWire.encode(.presence(presence)))
        guard case .presence(let back) = got[0] else { return XCTFail() }
        XCTAssertNil(back.gameRun)
        XCTAssertEqual(back.nickname, "Ash")
    }

    private let flagReport = PlazaFlagReport(game: "g1", passed: 4, out: nil, presses: 9, side: .blue)

    func testAPresenceWithAFlagReportRoundTrips() throws {
        var p = presence
        p.gameFlag = flagReport
        var decoder = TeamWire.FrameDecoder()
        let got = try decoder.append(try TeamWire.encode(.presence(p)))
        XCTAssertEqual(got, [.presence(p)])
        guard case .presence(let back) = got[0] else { return XCTFail() }
        XCTAssertEqual(back.gameFlag, flagReport)
    }

    func testAPresenceWithoutAFlagReportDecodesAsBefore() throws {
        let text = String(decoding: try TeamWire.encode(.presence(presence)).dropFirst(4), as: UTF8.self)
        XCTAssertFalse(text.contains("gameFlag"))
        var decoder = TeamWire.FrameDecoder()
        let got = try decoder.append(try TeamWire.encode(.presence(presence)))
        guard case .presence(let back) = got[0] else { return XCTFail() }
        XCTAssertNil(back.gameFlag)
        XCTAssertEqual(back.nickname, "Ash")
    }

    func testALaterFlagReportShapeIsDroppedAndTheFrameKept() throws {
        let json = #"{"presence":{"_0":{"nickname":"Ash","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"tile":{"x":3,"y":4},"facing":"left","isWalking":true,"gameFlag":{"game":3}}}}"#
        var decoder = TeamWire.FrameDecoder()
        let got = try decoder.append(frame(json))
        guard case .presence(let back) = got.first else { return XCTFail("frame lost") }
        XCTAssertNil(back.gameFlag)
        XCTAssertEqual(back.nickname, "Ash")
        XCTAssertEqual(back.tile, TilePoint(x: 3, y: 4))
    }

    func testALaterRunShapeIsDroppedAndTheFrameKept() throws {
        let json = #"{"presence":{"_0":{"nickname":"Ash","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"tile":{"x":3,"y":4},"facing":"left","isWalking":true,"gameRun":{"game":3}}}}"#
        var decoder = TeamWire.FrameDecoder()
        let got = try decoder.append(frame(json))
        guard case .presence(let back) = got.first else { return XCTFail("frame lost") }
        XCTAssertNil(back.gameRun)
        XCTAssertEqual(back.nickname, "Ash")
        XCTAssertEqual(back.tile, TilePoint(x: 3, y: 4))
    }

    func testARaceSignalWithTargetsRoundTrips() throws {
        let s = PlazaRaceSignal(game: "g1", round: 2, action: .blackout, target: nil, direction: nil, tiles: nil, tile: TilePoint(x: 5, y: 9),
                                targets: ["m2", "m3"])
        var decoder = TeamWire.FrameDecoder()
        XCTAssertEqual(try decoder.append(try TeamWire.encode(.race(s))), [.race(s)])
        let plain = String(decoding: try TeamWire.encode(.race(raceSignal)).dropFirst(4), as: UTF8.self)
        XCTAssertFalse(plain.contains("targets"))
    }

    func testARaceSignalRoundTrips() throws {
        let m = TeamMessage.race(raceSignal)
        var decoder = TeamWire.FrameDecoder()
        XCTAssertEqual(try decoder.append(try TeamWire.encode(m)), [m])
    }

    /// A version that renamed the key (here "paint2") is skipped by this one, and the frames after it still decode.
    func testAnOlderVersionSkipsAPaintNote() throws {
        let chat = TeamMessage.chat(TeamChat(text: "hi"))
        var decoder = TeamWire.FrameDecoder()
        let future = frame(#"{"paint2":{"_0":{"game":"g","op":"steps","seq":1,"cells":[0]}}}"#)
        XCTAssertEqual(try decoder.append(future + (try TeamWire.encode(chat))), [chat])
    }

    func testAPaintNoteWithAnUnknownOpIsSkipped() throws {
        let chat = TeamMessage.chat(TeamChat(text: "hi"))
        var decoder = TeamWire.FrameDecoder()
        let bad = frame(#"{"paint":{"_0":{"game":"g","op":"spray","seq":1,"cells":[0]}}}"#)
        XCTAssertEqual(try decoder.append(bad + (try TeamWire.encode(chat))), [chat])
    }

    func testAnUnreadableRaceSignalIsSkippedAndTheLinkStays() throws {
        let chat = TeamMessage.chat(TeamChat(text: "hi"))
        var decoder = TeamWire.FrameDecoder()
        let bad = frame(#"{"race":{"_0":{"game":"g","round":1,"action":"teleport","tile":{"x":1,"y":1}}}}"#)
        XCTAssertEqual(try decoder.append(bad + (try TeamWire.encode(chat))), [chat])
    }

    /// A mixed room (rework spec §8): v2.5.651 still sends "roll", "bomb", "swap" and "swapReply", which this version no longer knows, and
    /// reads none of the new actions. Each side skips what it cannot read and the frames after it still decode.
    func testARaceSignalOfAnActionThisVersionDoesNotKnowIsSkippedWhateverVersionSentIt() throws {
        let chat = TeamMessage.chat(TeamChat(text: "hi"))
        for action in ["roll", "bomb", "swap", "swapReply", "someFutureItem"] {
            var decoder = TeamWire.FrameDecoder()
            let old = frame(#"{"race":{"_0":{"game":"g","round":1,"action":""# + action + #"","tile":{"x":1,"y":1},"targets":["a"]}}}"#)
            XCTAssertEqual(try decoder.append(old + (try TeamWire.encode(chat))), [chat], action)
        }
        // The new actions round-trip under the same "race" key; a v2.5.651 Mac reads none of them and takes the skip above.
        for action in [PlazaRaceSignal.Action.bigLog, .timeBomb, .gather, .slow, .blackout] {
            let signal = PlazaRaceSignal(game: "g", round: 1, action: action, target: nil, direction: nil, tiles: nil,
                                         tile: TilePoint(x: 1, y: 1), targets: action == .bigLog ? nil : ["a"])
            var decoder = TeamWire.FrameDecoder()
            XCTAssertEqual(try decoder.append(try TeamWire.encode(.race(signal))), [.race(signal)], action.rawValue)
        }
    }

    func testALaterChoiceShapeIsDroppedAndTheFrameKept() throws {
        let json = #"{"presence":{"_0":{"nickname":"Ash","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"tile":{"x":3,"y":4},"facing":"left","isWalking":true,"gameChoice":{"game":3}}}}"#
        var decoder = TeamWire.FrameDecoder()
        let got = try decoder.append(frame(json))
        guard case .presence(let back) = got.first else { return XCTFail("frame lost") }
        XCTAssertNil(back.gameChoice)
        XCTAssertEqual(back.nickname, "Ash")
        XCTAssertEqual(back.tile, TilePoint(x: 3, y: 4))
    }

    func testWireJSONCarriesNoUsageOrHostWords() throws {
        var withActivity = presence
        withActivity.activity = PlazaActivity(day: "2026-11-13")
        for m in allMessages + [.presence(withActivity)] {
            let body = try TeamWire.encode(m).dropFirst(4)
            let text = String(decoding: body, as: UTF8.self).lowercased()
            for word in ["token", "cost", "usage", "limit", "progress", "host"] {
                XCTAssertFalse(text.contains(word), "\(word) in \(text)")
            }
        }
    }

    // MARK: - Compatibility with later versions

    private func frame(_ json: String) -> Data {
        let body = Data(json.utf8)
        var len = UInt32(body.count).bigEndian
        return Data(bytes: &len, count: 4) + body
    }

    /// The same message with its top-level case renamed or an item of its first list rewritten.
    private func rewritten(_ m: TeamMessage, _ edit: (inout [String: Any]) -> Void) throws -> Data {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: TeamWire.encode(m).dropFirst(4)) as? [String: Any])
        edit(&json)
        let body = try JSONSerialization.data(withJSONObject: json)
        var len = UInt32(body.count).bigEndian
        return Data(bytes: &len, count: 4) + body
    }

    func testUnknownMessageKindIsIgnoredAndLaterFramesStillDecode() throws {
        var decoder = TeamWire.FrameDecoder()
        let later = frame(#"{"hologram":{"_0":[1,2,3],"live":true}}"#)
        let known = try TeamWire.encode(.profileRequest)
        XCTAssertEqual(try decoder.append(later + known + later), [.profileRequest])
    }

    func testUnknownNestedValuesInEphemeralFramesAreIgnoredNotMalformed() throws {
        let emote = try rewritten(.emote(TeamEmote(kind: .heart, targetMemberID: nil))) { json in
            var inner = json["emote"] as! [String: Any]
            var body = inner["_0"] as! [String: Any]
            body["kind"] = "confetti"   // an emote a later version added
            inner["_0"] = body
            json["emote"] = inner
        }
        let walking = try rewritten(.presence(presence)) { json in
            var inner = json["presence"] as! [String: Any]
            var body = inner["_0"] as! [String: Any]
            body["facing"] = "sideways"
            inner["_0"] = body
            json["presence"] = inner
        }
        let chat = frame(#"{"chat":{"_0":{"sticker":7}}}"#)   // a line a later version changed
        var decoder = TeamWire.FrameDecoder()
        let known = try TeamWire.encode(.profileRequest)
        XCTAssertEqual(try decoder.append(emote + walking + chat + known), [.profileRequest])
        // Every other known key keeps failing loudly.
        let bad = frame(#"{"inventory":{"_0":"nope"}}"#)
        XCTAssertThrowsError(try decoder.append(bad))
    }

    /// v2.5.651 sent Space as "overtake"; the action is gone, so an old app's frame is skipped and the frames after it still decode.
    func testAnOldOvertakeFrameIsSkipped() throws {
        let old = frame(#"{"race":{"_0":{"game":"g","round":1,"action":"overtake","target":"m2","tile":{"x":1,"y":2}}}}"#)
        var decoder = TeamWire.FrameDecoder()
        let known = try TeamWire.encode(.profileRequest)
        XCTAssertEqual(try decoder.append(old + known), [.profileRequest])
    }

    func testUnknownItemsInEventAndReactionFramesAreSkipped() throws {
        let other = TeamEvent(id: "e2", authorID: "m1", authorNickname: "Ash", kind: .evolve, speciesID: 26,
                              fromSpeciesID: 25, speciesName: "Raichu", fromSpeciesName: "Pikachu", form: nil,
                              isShiny: false, nature: nil, rarity: .common, day: "2026-10-29", occurredAt: nil)
        let events = try rewritten(.events([event, other], live: true)) { json in
            var inner = json["events"] as! [String: Any]
            var list = inner["_0"] as! [[String: Any]]
            list[0]["kind"] = "teleport"   // a kind a later version added
            inner["_0"] = list
            json["events"] = inner
        }
        var decoder = TeamWire.FrameDecoder()
        XCTAssertEqual(try decoder.append(events), [.events([other], live: true)])

        let second = TeamReaction(id: "r2", eventID: "e1", authorID: "m3", authorNickname: "Brock", kind: .lol, text: nil,
                                  createdAt: Date(timeIntervalSince1970: 1_790_000_000))
        let reactions = try rewritten(.reactions([reaction, second], live: false)) { json in
            var inner = json["reactions"] as! [String: Any]
            var list = inner["_0"] as! [[String: Any]]
            list[0]["kind"] = "sparkle"
            inner["_0"] = list
            json["reactions"] = inner
        }
        var d2 = TeamWire.FrameDecoder()
        XCTAssertEqual(try d2.append(reactions), [.reactions([second], live: false)])
    }

    func testKnownMessageWithBrokenPayloadIsStillMalformed() {
        var decoder = TeamWire.FrameDecoder()
        XCTAssertThrowsError(try decoder.append(frame(#"{"hello":{"_0":"not a hello"}}"#))) {
            XCTAssertEqual($0 as? TeamWire.WireError, .malformed)
        }
        var d2 = TeamWire.FrameDecoder()
        XCTAssertThrowsError(try d2.append(frame(#"[1,2]"#))) {
            XCTAssertEqual($0 as? TeamWire.WireError, .malformed)
        }
    }

    private var sampleDitto: PlazaDittoState {
        PlazaDittoState(tile: TilePoint(x: 3, y: 4), facing: .left, isWalking: nil, isRunning: nil,
                        decoyOf: "m1", since: Date(timeIntervalSince1970: 1_790_000_000), restUntil: nil)
    }

    func testDittoFieldsAreOptionalOnTheWire() throws {
        let plain = String(decoding: try TeamWire.encode(.presence(presence)).dropFirst(4), as: UTF8.self)
        XCTAssertFalse(plain.contains("ditto"))
        XCTAssertFalse(plain.contains("dittoReady"))
        var withDitto = presence
        withDitto.ditto = sampleDitto
        withDitto.dittoReady = true
        var decoder = TeamWire.FrameDecoder()
        XCTAssertEqual(try decoder.append(try TeamWire.encode(.presence(withDitto))), [.presence(withDitto)])
    }

    func testUnreadableDittoDropsOnlyTheDitto() throws {
        let json = #"{"presence":{"_0":{"nickname":"Ash","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"tile":{"x":3,"y":4},"facing":"left","isWalking":true,"nameColor":16752335,"ditto":{"tile":"x"},"dittoReady":true}}}"#
        var decoder = TeamWire.FrameDecoder()
        guard case .presence(let p)? = try decoder.append(frame(json)).first else { return XCTFail("presence dropped") }
        XCTAssertNil(p.ditto)
        XCTAssertEqual(p.dittoReady, true)
        XCTAssertEqual(p.nickname, "Ash")
        XCTAssertEqual(p.tile, TilePoint(x: 3, y: 4))
        XCTAssertEqual(p.facing, .left)
        XCTAssertTrue(p.isWalking)
        XCTAssertEqual(p.nameColor, 16752335)
    }

    func testActivityIsOptionalOnTheWireAndHoldsTheSevenNumbers() throws {
        let plain = String(decoding: try TeamWire.encode(.presence(presence)).dropFirst(4), as: UTF8.self)
        XCTAssertFalse(plain.contains("activity"), "earlier versions read the frame as before")
        var shared = presence
        var activity = PlazaActivity(day: "2026-11-13")
        activity.seconds = 4_980
        activity.record(.iceBreak); activity.record(.firework); activity.record(.tackle)
        activity.record(.snowballHit); activity.record(.greeting); activity.record(.pickup)
        shared.activity = activity
        var decoder = TeamWire.FrameDecoder()
        XCTAssertEqual(try decoder.append(try TeamWire.encode(.presence(shared))), [.presence(shared)])
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(shared)) as? [String: Any]
        XCTAssertEqual(Set((json?["activity"] as? [String: Any] ?? [:]).keys),
                       ["day", "seconds", "iceBreaks", "fireworks", "tackles", "snowballHits", "greetings", "pickups"])
    }

    func testUnreadableActivityDropsOnlyTheActivity() throws {
        for bad in [#""lots""#, #"{"day":"2026-11-13","seconds":1.5,"iceBreaks":0,"fireworks":0,"tackles":0,"snowballHits":0,"greetings":0,"pickups":0}"#,
                    #"{"day":"2026-11-13"}"#] {
            let json = #"{"presence":{"_0":{"nickname":"Ash","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"tile":{"x":3,"y":4},"facing":"left","isWalking":true,"activity":"# + bad + "}}}"
            var decoder = TeamWire.FrameDecoder()
            guard case .presence(let p)? = try decoder.append(frame(json)).first else { return XCTFail("presence dropped: \(bad)") }
            XCTAssertNil(p.activity, bad)
            XCTAssertEqual(p.tile, TilePoint(x: 3, y: 4))
        }
    }

    /// v2.5.630 and v2.5.631 send `usage`. The field is gone here, and the rest of their presence still reads.
    func testAPresenceWithTheOldUsageFieldStillDecodes() throws {
        let json = #"{"presence":{"_0":{"nickname":"Ash","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"tile":{"x":3,"y":4},"facing":"left","isWalking":true,"usage":{"today":12300000,"week":340000000,"month":1170000000}}}}"#
        var decoder = TeamWire.FrameDecoder()
        guard case .presence(let p)? = try decoder.append(frame(json)).first else { return XCTFail("presence dropped") }
        XCTAssertEqual(p.nickname, "Ash")
        XCTAssertEqual(p.tile, TilePoint(x: 3, y: 4))
        XCTAssertNil(p.activity)
        let sent = String(decoding: try TeamWire.encode(.presence(p)).dropFirst(4), as: UTF8.self)
        XCTAssertFalse(sent.contains("usage"), "never sent on, either")
    }

    func testMimicIsOptionalOnTheWire() throws {
        let plain = String(decoding: try TeamWire.encode(.presence(presence)).dropFirst(4), as: UTF8.self)
        XCTAssertFalse(plain.contains("mimicOf"), "earlier versions read the frame as before")
        var disguised = presence
        disguised.mimicOf = "m1"
        var decoder = TeamWire.FrameDecoder()
        XCTAssertEqual(try decoder.append(try TeamWire.encode(.presence(disguised))), [.presence(disguised)])
    }

    func testUnreadableMimicDropsOnlyTheMimic() throws {
        let json = #"{"presence":{"_0":{"nickname":"Ash","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"tile":{"x":3,"y":4},"facing":"left","isWalking":true,"nameColor":16752335,"mimicOf":7}}}"#
        var decoder = TeamWire.FrameDecoder()
        guard case .presence(let p)? = try decoder.append(frame(json)).first else { return XCTFail("presence dropped") }
        XCTAssertNil(p.mimicOf)
        XCTAssertEqual(p.nickname, "Ash")
        XCTAssertEqual(p.tile, TilePoint(x: 3, y: 4))
        XCTAssertEqual(p.facing, .left)
        XCTAssertEqual(p.nameColor, 16752335)
    }

    func testBodySizeIsOptionalOnTheWire() throws {
        let plain = String(decoding: try TeamWire.encode(.presence(presence)).dropFirst(4), as: UTF8.self)
        XCTAssertFalse(plain.contains("\"bodySize\""))
        for n in [2, 3] {
            var big = presence
            big.bodySize = n
            let json = String(decoding: try TeamWire.encode(.presence(big)).dropFirst(4), as: UTF8.self)
            XCTAssertTrue(json.contains("\"bodySize\":\(n)"))
            var decoder = TeamWire.FrameDecoder()
            XCTAssertEqual(try decoder.append(try TeamWire.encode(.presence(big))), [.presence(big)])
        }
        let earlier = frame(#"{"presence":{"_0":{"nickname":"Ash","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"isWalking":false}}}"#)
        var d2 = TeamWire.FrameDecoder()
        guard case .presence(let p)? = try d2.append(earlier).first else { return XCTFail("not a presence") }
        XCTAssertNil(p.bodySize)
    }

    func testUnreadableBodySizeDropsOnlyTheSize() throws {
        for bad in [#""3""#, "true"] {
            let json = #"{"presence":{"_0":{"nickname":"Ash","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"tile":{"x":3,"y":4},"facing":"left","isWalking":true,"bodySize":\#(bad)}}}"#
            var decoder = TeamWire.FrameDecoder()
            guard case .presence(let p)? = try decoder.append(frame(json)).first else { return XCTFail("presence dropped") }
            XCTAssertNil(p.bodySize, bad)
            XCTAssertEqual(p.nickname, "Ash")
            XCTAssertEqual(p.tile, TilePoint(x: 3, y: 4))
        }
    }

    func testIsFlushedIsOptionalOnTheWire() throws {
        let plain = String(decoding: try TeamWire.encode(.presence(presence)).dropFirst(4), as: UTF8.self)
        XCTAssertFalse(plain.contains("\"isFlushed\""))
        var red = presence
        red.isFlushed = true
        let json = String(decoding: try TeamWire.encode(.presence(red)).dropFirst(4), as: UTF8.self)
        XCTAssertTrue(json.contains("\"isFlushed\":true"))
        var decoder = TeamWire.FrameDecoder()
        XCTAssertEqual(try decoder.append(try TeamWire.encode(.presence(red))), [.presence(red)])
        let earlier = frame(#"{"presence":{"_0":{"nickname":"Ash","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"isWalking":false}}}"#)
        var d2 = TeamWire.FrameDecoder()
        guard case .presence(let p)? = try d2.append(earlier).first else { return XCTFail("not a presence") }
        XCTAssertNil(p.isFlushed)
    }

    func testUnreadableIsFlushedDropsOnlyTheFlag() throws {
        for bad in [#""yes""#, "1", "{}"] {
            let json = #"{"presence":{"_0":{"nickname":"Ash","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"tile":{"x":3,"y":4},"facing":"left","isWalking":true,"isFlushed":\#(bad)}}}"#
            var decoder = TeamWire.FrameDecoder()
            guard case .presence(let p)? = try decoder.append(frame(json)).first else { return XCTFail("presence dropped") }
            XCTAssertNil(p.isFlushed, bad)
            XCTAssertEqual(p.nickname, "Ash")
            XCTAssertEqual(p.tile, TilePoint(x: 3, y: 4))
        }
    }

    func testIceBreakIsOptionalOnTheWire() throws {
        let x = PlazaIceBreak(at: 1_790_000_000.5, pond: TilePoint(x: 5, y: 13))
        var decoder = TeamWire.FrameDecoder()
        let breaking = TeamMessage.emote(TeamEmote(kind: .jump, targetMemberID: nil, iceBreak: x))
        XCTAssertEqual(try decoder.append(try TeamWire.encode(breaking)), [breaking])
        let plainJump = String(decoding: try TeamWire.encode(.emote(TeamEmote(kind: .jump, targetMemberID: nil))).dropFirst(4), as: UTF8.self)
        XCTAssertFalse(plainJump.contains("iceBreak"))
        let plain = String(decoding: try TeamWire.encode(.presence(presence)).dropFirst(4), as: UTF8.self)
        XCTAssertFalse(plain.contains("iceBreak"))
        var withBreak = presence
        withBreak.iceBreak = x
        XCTAssertEqual(try decoder.append(try TeamWire.encode(.presence(withBreak))), [.presence(withBreak)])
        XCTAssertEqual(try decoder.append(frame(#"{"emote":{"_0":{"kind":"jump"}}}"#)),
                       [.emote(TeamEmote(kind: .jump, targetMemberID: nil))])
    }

    func testUnreadableIceBreakDropsOnlyTheBreak() throws {
        var decoder = TeamWire.FrameDecoder()
        XCTAssertEqual(try decoder.append(frame(#"{"emote":{"_0":{"kind":"jump","iceBreak":{"pond":"x","at":1}}}}"#)),
                       [.emote(TeamEmote(kind: .jump, targetMemberID: nil))])
        // A v2.5.630 peer's shape: the pond is readable but the 3-minute turn replaced by `at`, so it reads as no break.
        XCTAssertEqual(try decoder.append(frame(#"{"emote":{"_0":{"kind":"jump","iceBreak":{"pond":{"x":5,"y":13},"turn":9960000}}}}"#)),
                       [.emote(TeamEmote(kind: .jump, targetMemberID: nil))])
        let old = #"{"presence":{"_0":{"nickname":"Ash","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"tile":{"x":3,"y":4},"facing":"left","isWalking":true,"nameColor":16752335,"iceBreak":{"pond":{"x":5,"y":13},"turn":9960000}}}}"#
        guard case .presence(let q)? = try decoder.append(frame(old)).first else { return XCTFail("old-shape presence dropped") }
        XCTAssertNil(q.iceBreak)
        XCTAssertEqual(q.nickname, "Ash")
        XCTAssertEqual(q.tile, TilePoint(x: 3, y: 4))
        let json = #"{"presence":{"_0":{"nickname":"Ash","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"tile":{"x":3,"y":4},"facing":"left","isWalking":true,"nameColor":16752335,"iceBreak":7}}}"#
        guard case .presence(let p)? = try decoder.append(frame(json)).first else { return XCTFail("presence dropped") }
        XCTAssertNil(p.iceBreak)
        XCTAssertEqual(p.nickname, "Ash")
        XCTAssertEqual(p.tile, TilePoint(x: 3, y: 4))
        XCTAssertEqual(p.facing, .left)
        XCTAssertEqual(p.nameColor, 16752335)
    }

    func testOverDecoyIsOmittedWhenFalse() throws {
        let plain = String(decoding: try TeamWire.encode(.emote(TeamEmote(kind: .heart, targetMemberID: "m"))).dropFirst(4), as: UTF8.self)
        XCTAssertFalse(plain.contains("overDecoy"))
        let over = TeamMessage.emote(TeamEmote(kind: .heart, targetMemberID: "m", overDecoy: true))
        var decoder = TeamWire.FrameDecoder()
        XCTAssertEqual(try decoder.append(try TeamWire.encode(over)), [over])
    }

    /// Every raw value below is part of the wire format. Changing one is a protocol change:
    /// bump `TeamWire.protocolVersion` with it, because older Macs would drop or skip what they cannot read.
    func testWireRawValuesArePinned() throws {
        XCTAssertEqual(TeamWire.protocolVersion, 1)
        let breakJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(PlazaIceBreak(at: 1, pond: TilePoint(x: 5, y: 13)))) as! [String: Any]
        XCTAssertEqual(Set(breakJSON.keys), ["at", "pond"])
        XCTAssertEqual(Set(allMessages.map { m -> String in
            let json = try! JSONSerialization.jsonObject(with: TeamWire.encode(m).dropFirst(4)) as! [String: Any]
            return json.keys.first!
        }), ["hello", "inventory", "events", "reactions", "profileRequest", "presence", "emote", "profile", "chat", "draw", "race", "paint"])
        XCTAssertEqual(["tackle", "pull", "hit", "bigLog", "timeBomb", "gather", "slow", "blackout"],
                       [PlazaRaceSignal.Action.tackle, .pull, .hit, .bigLog, .timeBomb, .gather, .slow, .blackout].map(\.rawValue))
        XCTAssertEqual([TeamDraw.Op.stroke, .clear, .snapshot].map(\.rawValue), ["stroke", "clear", "snapshot"])
        XCTAssertEqual([TeamEventKind.hatch, .evolve, .graduate, .dittoReveal].map(\.rawValue), ["hatch", "evolve", "graduate", "dittoReveal"])
        XCTAssertEqual([TeamReactionKind.cute, .lol, .congrats, .comment].map(\.rawValue), ["cute", "lol", "congrats", "comment"])
        XCTAssertEqual(TeamEmoteKind.allCases.map(\.rawValue), ["heart", "lol", "party", "exclaim", "question", "tackle", "jump", "groupPhoto", "pickup", "firework", "dance", "decoyFound", "decoyJump", "decoyTackle", "pull", "snowball", "mimicTackle", "mimicFound", "pray", "drag", "treeShake", "fortune"])
        XCTAssertEqual([Rarity.common, .uncommon, .rare, .legendary].map(\.rawValue), ["common", "uncommon", "rare", "legendary"])
        XCTAssertEqual(PokemonGender.allCases.map(\.rawValue), ["male", "female", "genderless"])
        XCTAssertEqual(PlazaDirection.allCases.map(\.rawValue), ["up", "down", "left", "right"])
        XCTAssertEqual(PokemonNature.allCases.map(\.rawValue), [
            "hardy", "lonely", "brave", "adamant", "naughty", "bold", "docile", "relaxed", "impish", "lax",
            "timid", "hasty", "serious", "jolly", "naive", "modest", "mild", "quiet", "bashful", "rash",
            "calm", "gentle", "sassy", "careful", "quirky"])
    }

    func testTeamNameIsOptionalOnTheWire() throws {
        let plain = String(decoding: try TeamWire.encode(.presence(presence)).dropFirst(4), as: UTF8.self)
        XCTAssertFalse(plain.contains("teamName"))
        var named = presence
        named.teamName = TeamNameStamp(name: "개발팀", changedAt: Date(timeIntervalSince1970: 1_790_000_000.5), changedBy: "m1")
        var decoder = TeamWire.FrameDecoder()
        XCTAssertEqual(try decoder.append(try TeamWire.encode(.presence(named))), [.presence(named)])
    }

    /// A frame from before the field, or one with a teamName this version cannot read, still carries everything else.
    func testMissingOrMalformedTeamNameDropsOnlyTheName() throws {
        let head = #"{"presence":{"_0":{"nickname":"Ash","character":{"speciesID":25,"isShiny":false,"speciesName":"P"},"inPlaza":true,"tile":{"x":3,"y":4},"facing":"left","isWalking":true,"nameColor":16752335"#
        let tails = ["", #","teamName":"개발팀""#, #","teamName":{"name":5,"changedAt":1790000000,"changedBy":"m"}"#,
                     #","teamName":{"name":"A","changedAt":1790000000}"#]
        for tail in tails {
            var decoder = TeamWire.FrameDecoder()
            guard case .presence(let p)? = try decoder.append(frame(head + tail + "}}}")).first else {
                return XCTFail("presence dropped: \(tail)")
            }
            XCTAssertNil(p.teamName, tail)
            XCTAssertEqual(p.nickname, "Ash")
            XCTAssertEqual(p.tile, TilePoint(x: 3, y: 4))
            XCTAssertEqual(p.nameColor, 16752335)
        }
    }
}
