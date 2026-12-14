import Foundation

/// `PlazaActor.place`가 위치를 계산하는 데 필요한 장면 쪽 값.
struct PlazaActorContext {
    /// 월드 높이(월드 y를 장면 y로 바꿀 때 쓴다).
    let worldHeight: CGFloat
    /// 장면 좌표의 카메라 위치.
    let cameraPosition: CGPoint
    let zoom: Int
    /// 포인트당 기기 픽셀 수.
    let backing: CGFloat
    /// 뷰(카메라 공간) 크기.
    let viewport: CGSize
}

/// 광장에 서는 캐릭터 하나: 그림, 발밑 그림자, 머리 위 이름표, 프레임 순환, 텍스처 캐시.
/// 그림과 그림자는 월드에, 이름표는 카메라 자식이라 배율과 무관하게 또렷하다.
@MainActor final class PlazaActor {
    /// GIF는 지연 0 또는 0.01초가 흔하다.
    private static let minFrameDelay: TimeInterval = 0.02
    /// 캐릭터 그림을 월드 단위로 키우는 배율. 발 위치(아래 가운데)는 그대로이고 이름·그림자는 키운 크기에 맞춘다.
    static let characterScale: CGFloat = 1.5

    /// Race: the box the front picture is scaled to fit (the back by the same factor). nil, the plaza: the fixed `characterScale`.
    var fitted: CGSize? {
        didSet {
            guard fitted != oldValue else { return }
            refreshShadow()
            applyFrame()
        }
    }
    /// Race: false drops the ripple only (a pit); the body is still cut and the shadow still hidden.
    var showsSwimRing = true
    /// Flag game: true draws the body in grey (the submerged part as before).
    var greyed = false {
        didSet {
            guard greyed != oldValue else { return }
            if !greyed { greyCache.removeAll() }
            applyFrame()
        }
    }
    /// Flag game: camera points the name plate (and what follows it) is raised by.
    var plateLift: CGFloat = 0
    private var greyCache: [ObjectIdentifier: PlazaTexture] = [:]

    private let characterNode = PlazaSprite()
    private let plateNode = PlazaSprite()
    private let shadowNode = PlazaSprite()
    /// 헤엄칠 때 몸이 물에 잠기는 높이에 얹는 물결 고리.
    private let swimRingNode = PlazaSprite()
    /// 발이 선 칸이 온천인가. 바뀔 때만 잠긴 아랫부분의 색과 헤엄 고리 그림을 갈아 끼운다.
    private var isInSpring = false
    /// 물에 잠긴 아랫부분(알은 몸통 전체)을 물 아래에 비치게 그리는 반투명 스프라이트. 연못 사각형으로 자르는 크롭 노드 안에 둔다.
    private let ghostCrop = PlazaCropNode()
    private let ghostNode = PlazaSprite()
    /// 아래쪽 월드 픽셀을 잘라 낸 양(헤엄). 0이면 온전하다. 알은 자르지 않아도 0보다 크면 물에 든 것이다.
    private var swimSink: CGFloat = 0
    /// 알이 물에 들었다(헤엄 높이가 있는 알). 알은 자르지 않고 통째로 물빛에 잠긴다.
    private var eggSunk: Bool { shadowIsNest && swimSink > 0 }
    /// 알일 때 알 앞에 얹는 둥지 앞 테두리. 알이 둥지 안에 앉아 보이게 한다.
    private let nestFrontNode = PlazaSprite()
    private var nestFrontImage: PlazaImage?
    /// 말풍선은 이름표처럼 카메라 공간에 둔다.
    private let emoteNode = PlazaSprite()
    /// 물보라에 젖었을 때 이름표 옆에 잠깐 뜨는 💧. 말풍선과 별개의 노드라 말풍선을 지우지도 가리지도 않는다.
    private let wetNode = PlazaSprite()
    private var wetRemaining: TimeInterval = 0
    private static let wetSize = CGSize(width: 16, height: 16)
    private static let wetTexture = PlazaTexture(PlazaPondArt.wetImage(scale: 4))
    /// 미니게임에 든 캐릭터 발밑의 고리(남은 참가자, 폭탄을 든 사람, 탈락한 사람). 그림자 바로 위에 깔린다. 폭탄처럼 표시가
    /// 있는 동안에만 월드에 들어가서, 판 밖의 캐릭터는 노드가 예전과 같다.
    private let markNode = PlazaSprite()
    private(set) var gameMark: PlazaGameMark?
    private var markKey: (mark: PlazaGameMark, width: Int, height: Int)?
    private weak var worldParent: PlazaNode?
    /// 미니게임 폭탄. 들고 있는 캐릭터의 이름표 위(말풍선이 떠 있으면 그 위)에 뜬다. 말풍선과 별개의 노드다.
    private let bombNode = PlazaSprite()
    static let bombSize = CGSize(width: 48, height: 48)   // 16px 시트 × 3
    static let bombTextures: [PlazaTexture] = {
        guard let sheet = PlatformPlaza.graphics.assetURL(PlazaResources.bombSheetName, ext: "png").flatMap({ PlatformPlaza.graphics.decodeImage(at: $0) }) else { return [] }
        return PlazaResources.bombFrames.compactMap { sheet.cropping(to: $0) }.map { PlazaTexture($0) }
    }()
    /// 폭탄을 든 뒤 흐른 시간. nil이면 폭탄이 없다.
    private var bombElapsed: TimeInterval?
    private(set) var isBombUrgent = false
    var hasBomb: Bool { bombElapsed != nil }
    /// 불꽃이 깜빡이는 간격. 곧 터질 때는 빨라진다.
    static let bombFrameDuration: TimeInterval = 0.14, bombUrgentFrameDuration: TimeInterval = 0.05
    /// 폭발에 날아가는 시간과 높이, 도는 바퀴 수. 그 뒤 `sootDuration` 동안 그을려 있다가 마지막 `sootFade` 동안 돌아온다.
    /// 탈락 표시(`gameMark == .out`)가 있는 동안은 그 시간이 흐르지 않는다: 게임이 끝날 때까지 그을려 있다.
    static let blastDuration: TimeInterval = 0.9, blastHeight: CGFloat = 56, blastTurns: CGFloat = 2
    /// 곧 터질 폭탄이 붉게 부푸는 빠르기(rad/s). |sin|이라 초당 약 2.9번: 초당 세 번을 넘는 깜빡임은 쓰지 않는다.
    static let bombPulseRate: Double = 9
    static let sootDuration: TimeInterval = 20, sootFade: TimeInterval = 10, sootBlend: CGFloat = 0.8
    private static let sootColor = PlazaColor(hex: 0x1A1A1E)
    private var blastElapsed: TimeInterval?
    private(set) var sootRemaining: TimeInterval = 0
    var isBlasting: Bool { blastElapsed != nil }
    /// 그림자 텍스처는 크기가 바뀔 때만 다시 만든다.
    private var shadowTextureSize: (width: Int, height: Int)?
    /// 발밑 그림: 그림자나 알의 둥지. 기념사진도 같은 그림을 쓴다.
    private var shadowImage: PlazaImage?
    private var shadowIsNest = false
    /// 이름판은 닉네임이나 배율이 바뀔 때만 다시 만든다.
    private var plateKey: (nickname: String, title: String?, backing: CGFloat, color: PlazaColor)?
    /// 말풍선을 보여 주는 시간.
    static let emoteDuration: TimeInterval = 2.5
    private var emoteKey: (kind: TeamEmoteKind, backing: CGFloat)?
    private var emoteRemaining: TimeInterval = 0
    private(set) var emoteKind: TeamEmoteKind?
    /// 글 말풍선을 보여 주는 시간. 읽어야 하므로 이모트보다 길다. 이모트와 같은 자리를 쓰고 나중 것이 이긴다.
    static let chatDuration: TimeInterval = 6
    private var chatKey: (text: String, backing: CGFloat)?
    private(set) var chatText: String?
    /// 포춘쿠키: 말풍선 자리에 쿠키가 떠올라 갈라지고 쪽지가 펴진다(`reveal`). 다시 볼 때는 쿠키 없이 쪽지만 펴진다.
    private var fortune: (line: String, action: String, elapsed: TimeInterval, reveal: Bool)?
    private var fortuneKey: (stage: PlazaFortuneArt.Stage, line: String, action: String, backing: CGFloat)?
    /// 지금 보이는 포춘쿠키 단계. 없으면 nil.
    var fortuneStage: PlazaFortuneArt.Stage? { fortune.map { Self.fortuneStage(elapsed: $0.elapsed, reveal: $0.reveal) } }
    var fortuneText: (line: String, action: String)? { fortune.map { ($0.line, $0.action) } }

    static func fortuneStage(elapsed: TimeInterval, reveal: Bool) -> PlazaFortuneArt.Stage {
        let since = elapsed - (reveal ? PlazaFortune.splitStart : 0)
        if since < 0 { return .whole }
        let step = Int(since / PlazaFortune.splitStepDuration) + 1
        return step > PlazaFortuneArt.splitSteps ? .open : .split(step)
    }

    static func fortuneDuration(reveal: Bool) -> TimeInterval {
        (reveal ? PlazaFortune.splitStart : 0) + Double(PlazaFortuneArt.splitSteps) * PlazaFortune.splitStepDuration + PlazaFortune.readDuration
    }
    private(set) var name: String
    private(set) var title: String?
    private(set) var nameColor: PlazaColor

    /// 점프: 그림과 이름표가 위로 폴짝 뛰었다 내려온다. 그림자는 땅에 남는다.
    static let jumpDuration: TimeInterval = 0.36
    /// 가장 높이 떴을 때의 월드 픽셀.
    static let jumpHeight: CGFloat = 14
    private var jumpElapsed: TimeInterval?

    /// 기도: 알이 제자리에서 좌우로 두 번 흔들리다 멎는다.
    static let wobbleDuration: TimeInterval = 0.5
    /// 가장 크게 기울었을 때의 각도(라디안).
    static let wobbleAngle: CGFloat = 0.18
    private var wobbleElapsed: TimeInterval?

    /// 몸통박치기: 상대 쪽으로 잠깐 뛰어들었다 돌아온다.
    static let lungeDuration: TimeInterval = 0.24
    /// 가장 멀리 나갔을 때의 월드 픽셀.
    static let lungeDistance: CGFloat = 8
    /// `level` 가 있으면 나무를 치는 돌진이다(`PlazaTree.lungeOffset`: 닿고, 멈추고, 물러났다 돌아온다). nil 이면 위의 사인 곡선.
    private var lunge: (direction: PlazaDirection, elapsed: TimeInterval, level: Int?)?

    /// 마지막 `place`가 받은 풀숲 가림 정도와 내 캐릭터 여부. 기념사진이 같은 값으로 그린다.
    private(set) var concealment: CGFloat = 0
    private(set) var isMeForConcealment = false

    private var frames: PlazaCharacterFrames?
    private var showingBack = false
    private var frameIndex = 0
    private var frameElapsed: TimeInterval = 0
    private var textureCache: [ObjectIdentifier: PlazaTexture] = [:]
    /// 붉은 기운의 단계(`PlazaHotSpring.flushStep`)와, 그 단계로 구워 낸 (프레임, 단계)별 그림. 붉은 동안에만 늦게 만들고
    /// 0단계로 돌아오거나 프레임이 바뀌면 버린다. 몸 텍스처가 곧 붉은 그림이라 따로 얹는 노드가 없다.
    private(set) var flushStep = 0
    private struct FlushKey: Hashable { let image: ObjectIdentifier; let step: Int }
    private var flushCache: [FlushKey: (image: PlazaImage, texture: PlazaTexture)] = [:]

    init(name: String, color: PlazaColor) {
        self.name = name
        self.nameColor = color
        shadowNode.anchorPoint = .zero
        shadowNode.zPosition = 0.5
        shadowNode.isHidden = true
        swimRingNode.texture = Self.swimRingTexture
        swimRingNode.size = CGSize(width: 24, height: 6)   // 12×3 시트 픽셀 × 2
        swimRingNode.isHidden = true
        ghostNode.anchorPoint = CGPoint(x: 0.5, y: 1)
        ghostNode.color = PlazaPondArt.waterColor
        ghostNode.colorBlendFactor = PlazaPondArt.submergedBlend
        ghostCrop.isHidden = true
        ghostCrop.addChild(ghostNode)
        nestFrontNode.anchorPoint = .zero
        nestFrontNode.isHidden = true
        characterNode.anchorPoint = CGPoint(x: 0.5, y: 0)
        characterNode.zPosition = 1
        characterNode.isHidden = true
        plateNode.anchorPoint = CGPoint(x: 0.5, y: 0)
        plateNode.zPosition = 10
        emoteNode.anchorPoint = CGPoint(x: 0.5, y: 0)
        emoteNode.zPosition = 11
        emoteNode.isHidden = true
        wetNode.texture = Self.wetTexture
        wetNode.size = Self.wetSize
        wetNode.anchorPoint = CGPoint(x: 0, y: 0.5)
        wetNode.zPosition = 11
        wetNode.isHidden = true
        markNode.anchorPoint = .zero
        markNode.zPosition = 0.6
        bombNode.size = Self.bombSize
        bombNode.anchorPoint = CGPoint(x: 0.5, y: 0)
        bombNode.zPosition = 12
        bombNode.color = PlazaColor(hex: 0xE8402A)
        bombNode.isHidden = true
    }

    func attach(world: PlazaNode, camera: PlazaNode) {
        for node in worldNodes { world.addChild(node) }
        for node in cameraNodes { camera.addChild(node) }
        cameraParent = camera
        worldParent = world
        if hasBomb { camera.addChild(bombNode) }
        if gameMark != nil { world.addChild(markNode) }
    }

    /// What `attach` adds to the world, in this order: shadow, character, swim ring, submerged ghost (in its crop), nest rim.
    var worldNodes: [PlazaNode] { [shadowNode, characterNode, swimRingNode, ghostCrop, nestFrontNode] }
    /// What `attach` adds to the camera, in this order: name plate, bubble, 💧. The minigame bomb joins the camera only
    /// while this actor holds one (`setBomb`), so an actor outside a game has the same nodes as before.
    var cameraNodes: [PlazaNode] { [plateNode, emoteNode, wetNode] }
    private weak var cameraParent: PlazaNode?

    func detach() {
        shadowNode.removeFromParent()
        characterNode.removeFromParent()
        swimRingNode.removeFromParent()
        ghostCrop.removeFromParent()
        nestFrontNode.removeFromParent()
        plateNode.removeFromParent()
        emoteNode.removeFromParent()
        wetNode.removeFromParent()
        bombNode.removeFromParent()
        markNode.removeFromParent()
    }

    /// 💧를 `PlazaPond.wetDuration`초 동안 이름표 옆에 띄운다. 다시 젖으면 시간을 처음부터 잰다.
    func showWet() {
        wetRemaining = PlazaPond.wetDuration
        wetNode.isHidden = false
    }

    var isWet: Bool { wetRemaining > 0 }

    /// 캐릭터 위 말풍선은 모두 인사하기와 같은 큰 그림(1.5배)으로 그린다. 새 말풍선이 옛것을 바꾸고 시간을 처음부터 다시 잰다. 그림은 `place`에서 그린다.
    func showFortune(line: String, action: String, reveal: Bool) {
        emoteKind = nil
        emoteKey = nil
        chatText = nil
        chatKey = nil
        fortune = (line, action, 0, reveal)
        fortuneKey = nil
        emoteNode.isHidden = false
    }

    func showEmote(_ kind: TeamEmoteKind) {
        fortune = nil
        chatText = nil
        chatKey = nil
        emoteKind = kind
        emoteRemaining = Self.emoteDuration
        emoteNode.isHidden = false
    }

    func showChat(_ text: String) {
        fortune = nil
        emoteKind = nil
        emoteKey = nil
        chatText = text
        emoteRemaining = Self.chatDuration
        emoteNode.isHidden = false
    }

    func setFrames(_ f: PlazaCharacterFrames) {
        frames = f
        textureCache.removeAll()
        flushCache.removeAll()
        greyCache.removeAll()
        frameIndex = 0
        frameElapsed = 0
        characterNode.isHidden = false
        shadowNode.isHidden = false
        refreshShadow()
        applyFrame()
    }

    func setName(_ name: String, color: PlazaColor) {
        self.name = name
        self.nameColor = color
    }

    /// 이름 위에 쓰는 줄(성격). nil이면 이름만 쓴다.
    func setTitle(_ title: String?) {
        self.title = title
    }

    func lunge(toward d: PlazaDirection) {
        lunge = (d, 0, nil)
    }

    /// 큰 나무를 치는 돌진. 닿는 순간 멈췄다가(타격 멈춤) 물러나고 돌아온다.
    func treeLunge(toward d: PlazaDirection, level: Int) {
        lunge = (d, 0, level)
    }

    func jump() {
        jumpElapsed = 0
    }

    func wobble() {
        wobbleElapsed = 0
    }

    /// 미니게임 고리를 발밑에 깔거나(표시가 바뀌면 색을 바꾸고) 지운다. 자리와 크기는 다음 `place`가 그림자에 맞춘다.
    func setGameMark(_ mark: PlazaGameMark?) {
        if mark == gameMark { return }
        let was = gameMark
        gameMark = mark
        if mark == nil { markNode.removeFromParent() } else if was == nil { worldParent?.addChild(markNode) }
    }

    /// 고리를 그림자 둘레에 맞춘다. 그림자 크기나 표시가 바뀔 때만 그림을 새로 만든다. 풀숲에 가린 만큼 같이 흐려진다.
    private func placeMark(alpha: CGFloat) {
        guard let mark = gameMark else { return }
        let size = PlazaGameMarkArt.size(forShadow: shadowNode.size)
        if markKey?.mark != mark || markKey?.width != size.width || markKey?.height != size.height {
            markKey = (mark, size.width, size.height)
            markNode.texture = PlazaTexture(PlazaGameMarkArt.image(width: size.width, height: size.height, mark: mark))
            markNode.size = CGSize(width: size.width, height: size.height)
        }
        markNode.isHidden = shadowNode.isHidden   // 그림이 오기 전에는 그림자도 고리도 없다
        markNode.alpha = alpha
        markNode.position = CGPoint(x: shadowNode.position.x - (CGFloat(size.width) - shadowNode.size.width) / 2,
                                    y: shadowNode.position.y - (CGFloat(size.height) - shadowNode.size.height) / 2)
    }

    /// 미니게임 폭탄을 머리 위에 띄우거나 지운다. `urgent`면 곧 터진다: 불꽃이 빨리 깜빡이고 폭탄이 붉게 부푼다.
    func setBomb(_ on: Bool, urgent: Bool = false) {
        isBombUrgent = on && urgent
        if on == hasBomb { return }
        bombElapsed = on ? 0 : nil
        bombNode.isHidden = !on || Self.bombTextures.isEmpty
        if on { cameraParent?.addChild(bombNode) } else { bombNode.removeFromParent() }
    }

    /// 폭발에 맞았다: 빙글 돌며 솟았다 떨어지고, 한동안 그을린다.
    func blast() {
        characterNode.color = Self.sootColor
        blastElapsed = 0
        sootRemaining = Self.sootDuration
    }

    /// 폭발로 솟은 높이와 도는 각도.
    private var blastLift: CGFloat {
        guard let blastElapsed else { return 0 }
        return (sin(.pi * min(blastElapsed / Self.blastDuration, 1)) * Self.blastHeight).rounded()
    }
    private var blastSpin: CGFloat {
        guard let blastElapsed else { return 0 }
        return min(blastElapsed / Self.blastDuration, 1) * Self.blastTurns * 2 * .pi
    }
    /// 그을린 정도(0...`sootBlend`).
    var sootAmount: CGFloat {
        guard sootRemaining > 0 else { return 0 }
        return Self.sootBlend * min(1, sootRemaining / Self.sootFade)
    }

    /// 지금 흔들려 기운 각도(라디안). 흔들리지 않으면 0. 뒤로 갈수록 작아진다.
    var wobbleTilt: CGFloat {
        guard let wobbleElapsed else { return 0 }
        let progress = min(wobbleElapsed / Self.wobbleDuration, 1)
        return sin(progress * 4 * .pi) * (1 - progress) * Self.wobbleAngle
    }

    /// 춤: `elapsed`는 박자 격자에서 지난 시간에서 시작한다. `danceLength`를 채우면 끝난다(내 춤은 한 판, 팀원 춤은 한 판 + 여유).
    private(set) var dance: (style: PlazaDance.Style, elapsed: TimeInterval)?
    private var danceLength = PlazaDance.round
    /// 춤이 시간이 다 돼 끝났다(걷기 같은 이유로 멈춘 것은 아니다). `takeFinishedDance`가 읽고 지운다.
    private var danceFinished = false

    var isDancing: Bool { dance != nil }

    /// 새 춤을 시작한다. 하던 춤은 버린다. ♪는 춤추는 동안 계속 떠 있으므로 지우지 않고 그대로 이어 간다.
    func startDance(_ style: PlazaDance.Style, offset: TimeInterval, length: TimeInterval) {
        dance = (style, max(0, min(offset, PlazaDance.beat)))
        danceLength = length
        danceFinished = false
        showDanceNotesIfFree()
    }

    func stopDance() {
        clearDanceNotes()
        dance = nil
        danceFinished = false
    }

    /// 춤이 저절로 끝났으면 true를 한 번 돌려준다.
    func takeFinishedDance() -> Bool {
        defer { danceFinished = false }
        return danceFinished
    }

    /// 춤추는 동안 다른 말풍선이 없으면 머리 위에 ♪를 띄운다. 시간이 다해 사라지지 않고 춤이 멈출 때 지워진다.
    private func showDanceNotesIfFree() {
        guard isDancing, !isBubbleShown else { return }
        chatKey = nil   // 말풍선 노드를 ♪가 쓰므로, 같은 글이 다시 오면 글 그림을 새로 그리게 한다
        emoteKind = .dance
        emoteNode.isHidden = false
    }

    private func clearDanceNotes() {
        if emoteKind == .dance { hideEmote() }
    }

    /// 말풍선(이모트나 글)이 떠 있다. 춤의 ♪도 센다.
    var isBubbleShown: Bool { emoteKind != nil || chatText != nil || fortune != nil }

    /// 지금 걸음의 자세. 춤추지 않으면 `rest`.
    var dancePose: PlazaDancePose {
        guard let dance else { return .rest }
        return PlazaDancePose.pose(dance.style, tick: PlazaDance.tick(elapsed: dance.elapsed))
    }

    /// 지금 떠 있는 높이(월드 픽셀). 땅에 있으면 0.
    var jumpLift: CGFloat {
        guard let jumpElapsed else { return 0 }
        return (sin(.pi * min(jumpElapsed / Self.jumpDuration, 1)) * Self.jumpHeight).rounded()
    }

    /// 지금 뛰어든 만큼(월드 픽셀, y가 아래로). 뛰어들지 않았으면 0.
    var lungeOffset: CGPoint {
        guard let lunge else { return .zero }
        let amount = (lunge.level.map { PlazaTree.lungeOffset(at: lunge.elapsed, level: $0) }
                      ?? sin(.pi * min(lunge.elapsed / Self.lungeDuration, 1)) * Self.lungeDistance).rounded()
        switch lunge.direction {
        case .right: return CGPoint(x: amount, y: 0)
        case .left: return CGPoint(x: -amount, y: 0)
        case .down: return CGPoint(x: 0, y: amount)
        case .up: return CGPoint(x: 0, y: -amount)
        }
    }

    func animate(by dt: TimeInterval, useBack: Bool) {
        if var d = dance {
            d.elapsed += dt
            if PlazaDance.isOver(elapsed: d.elapsed, length: danceLength) {
                clearDanceNotes()
                dance = nil
                danceFinished = true
            } else {
                dance = d
            }
        }
        let useBack = dancePose.back ?? useBack
        if var l = lunge {
            l.elapsed += dt
            lunge = l.elapsed >= (l.level.map { PlazaTree.lungeLength(level: $0) } ?? Self.lungeDuration) ? nil : l
        }
        if let e = jumpElapsed {
            jumpElapsed = e + dt >= Self.jumpDuration ? nil : e + dt
        }
        if let e = wobbleElapsed {
            wobbleElapsed = e + dt >= Self.wobbleDuration ? nil : e + dt
        }
        if let e = blastElapsed {
            blastElapsed = e + dt >= Self.blastDuration ? nil : e + dt
        }
        if sootRemaining > 0, gameMark != .out { sootRemaining = max(0, sootRemaining - dt) }
        if characterNode.colorBlendFactor != sootAmount { characterNode.colorBlendFactor = sootAmount }
        if let e = bombElapsed { bombElapsed = e + dt }
        if wetRemaining > 0 {
            wetRemaining -= dt
            if wetRemaining <= 0 { wetNode.isHidden = true }
        }
        if let f = fortune {
            fortune?.elapsed = f.elapsed + dt
            if f.elapsed + dt >= Self.fortuneDuration(reveal: f.reveal) { hideEmote() }
        }
        if (emoteKind != nil && emoteKind != .dance) || chatText != nil {
            emoteRemaining -= dt
            if emoteRemaining <= 0 { hideEmote() }
        }
        showDanceNotesIfFree()   // 다른 말풍선이 사라졌는데 아직 춤추면 ♪가 돌아온다
        if useBack != showingBack {
            showingBack = useBack
            frameIndex = 0
            frameElapsed = 0
        }
        guard let list = currentFrames, !list.isEmpty else { return }
        frameElapsed += dt
        var guardCount = 0
        while guardCount < list.count {
            let delay = max(list[frameIndex % list.count].delay, Self.minFrameDelay)
            guard frameElapsed >= delay else { break }
            frameElapsed -= delay
            frameIndex = (frameIndex + 1) % list.count
            guardCount += 1
        }
        applyFrame()
    }

    /// 그림, 그림자, 이름표 위치를 정한다. 위치는 기기 픽셀 단위로 맞춘다. `foot`은 월드 좌표(y가 아래로)다.
    /// `concealment`(0–1)는 풀숲에 가려진 정도다. 그림·그림자·둥지 앞 테두리를 흐리게 하고 이름표를 풀숲 위로 내린다. `isMe`면 내 화면에서 40%까지만 흐려진다.
    /// `swimSink`가 0보다 크면 헤엄이다: 그림 아래를 그만큼 잘라 윗부분만 보이고, 그림자는 숨기고, 물높이 고리를 얹는다.
    /// 알(`eggSunk`)은 자르지 않고 몸통을 숨긴 채 통째로 잠긴 그림 하나만 그리며, 고리는 그 꼭대기에 둔다.
    func place(foot: CGPoint, pose: PlazaSpriteChoice, in context: PlazaActorContext, concealment: CGFloat = 0, isMe: Bool = false,
               swimSink: CGFloat = 0, waterRect: CGRect? = nil) {
        place(foot: foot, pose: pose, in: context, concealment: concealment, isMe: isMe, swimSink: swimSink, waterRect: waterRect, hotSpring: false)
    }

    /// 위와 같되 `hotSpring` 이면 잠긴 아랫부분과 헤엄 고리가 온천 물빛이다(발이 선 칸이 온천인가). 바뀔 때만 노드를 만진다.
    func place(foot: CGPoint, pose: PlazaSpriteChoice, in context: PlazaActorContext, concealment: CGFloat = 0, isMe: Bool = false,
               swimSink: CGFloat = 0, waterRect: CGRect? = nil, hotSpring: Bool) {
        if hotSpring != isInSpring {
            isInSpring = hotSpring
            ghostNode.color = hotSpring ? PlazaHotSpring.waterColor : PlazaPondArt.waterColor
            swimRingNode.texture = hotSpring ? Self.springSwimRingTexture : Self.swimRingTexture
        }
        if swimSink != self.swimSink {
            self.swimSink = swimSink
            applyFrame()
        }
        self.concealment = concealment
        isMeForConcealment = isMe
        let alpha = PlazaTallGrass.opacity(concealment: concealment, isMe: isMe)
        characterNode.alpha = alpha
        shadowNode.alpha = swimSink > 0 ? 0 : alpha
        nestFrontNode.alpha = swimSink > 0 ? 0 : alpha
        swimRingNode.alpha = alpha
        if eggSunk { characterNode.alpha = 0 }   // 몸통은 숨기되 `isHidden`은 건드리지 않는다(그림이 있다는 표시로 쓴다)
        let lunge = lungeOffset
        let dancePose = dancePose
        let foot = CGPoint(x: foot.x + lunge.x + dancePose.offsetX, y: foot.y + lunge.y)
        let backing = context.backing
        let zoom = context.zoom
        func snap(_ v: CGFloat) -> CGFloat { PlazaPixelSnap.snap(v, backing: backing, zoom: zoom) }

        characterNode.xScale = (pose.flipped != dancePose.flipped) ? -1 : 1
        characterNode.yScale = dancePose.squash
        characterNode.zRotation = dancePose.tilt + wobbleTilt + blastSpin
        characterNode.zPosition = 1 + foot.y / context.worldHeight   // 화면 아래쪽이 앞
        // 그림자는 발보다 조금 위(높이의 0.12)에 가운데를 두어 발 뒤에 깔리게 하고, 아래·왼쪽 모서리를 기기 픽셀에 맞춘다. 통통 튐은 받지 않는다.
        let shadowSize = shadowNode.size
        let shadowCenterY = context.worldHeight - (foot.y - (shadowSize.height * 0.12).rounded())
        shadowNode.position = CGPoint(x: snap(foot.x - shadowSize.width / 2), y: snap(shadowCenterY - shadowSize.height / 2))
        nestFrontNode.position = shadowNode.position
        placeMark(alpha: alpha)
        // 내 알 바로 앞. 더 아래(앞)에 선 캐릭터보다는 뒤다(한 칸 차이가 이 값보다 훨씬 크다).
        nestFrontNode.zPosition = characterNode.zPosition + 0.0001
        let footScene = CGPoint(x: snap(foot.x), y: snap(context.worldHeight - foot.y + CGFloat(pose.bob) + jumpLift + blastLift + dancePose.lift))
        characterNode.position = CGPoint(x: PlazaPixelSnap.centerX(footX: foot.x, width: characterNode.size.width, backing: backing, zoom: zoom),
                                         y: footScene.y)

        swimRingNode.isHidden = swimSink <= 0 || characterNode.isHidden || !showsSwimRing
        // 고리는 수면에 붙어 있다: 통통 튐은 따르되 점프 높이는 따르지 않는다.
        // 잠긴 알은 수면이 알의 꼭대기다. 점프로 뜨지 않고, 연못 맨 윗줄에서는 꼭대기가 연못 위 가장자리를 넘지 않게 내려앉는다.
        var eggTop = footScene.y - jumpLift + characterNode.size.height
        if let r = waterRect { eggTop = min(eggTop, r.maxY) }
        swimRingNode.position = CGPoint(x: characterNode.position.x,
                                        y: eggSunk ? eggTop - 2 : footScene.y - jumpLift)
        swimRingNode.zPosition = characterNode.zPosition + 0.0002

        // 잠긴 아랫부분: 수면 아래, 물결 고리 아래에 반투명하게. 연못 밖(`waterRect`가 nil)이면 그리지 않아 땅에 띠가 남지 않는다.
        if swimSink > 0, !characterNode.isHidden, let r = waterRect {
            ghostCrop.isHidden = false
            ghostNode.xScale = characterNode.xScale
            ghostNode.position = eggSunk ? CGPoint(x: characterNode.position.x, y: eggTop)
                                         : characterNode.position
            ghostNode.alpha = (eggSunk ? PlazaPondArt.submergedEggAlpha : PlazaPondArt.submergedAlpha) * alpha
            ghostCrop.zPosition = characterNode.zPosition + 0.0001
            ghostCrop.maskRect = r
        } else {
            ghostCrop.isHidden = true
        }

        // 이름표는 카메라 공간(화면 포인트)에 둔다.
        // 춤의 눌림은 이름표와 말풍선에 따르지 않는다(박자마다 덜컥거린다). 사진도 눌리지 않은 높이로 놓는다.
        let top = footScene.y + characterNode.size.height / characterNode.yScale
        let labelBacking = max(backing, 1)
        refreshPlate(backing: labelBacking)
        let plateBase = PlazaTallGrass.plateBaseY(spriteTopY: top, footSceneY: context.worldHeight - foot.y,
                                                 concealment: isMe ? 0 : concealment)   // 내 포켓몬은 40%로 보이니 이름표는 머리 위에 둔다
        plateNode.position = PlazaPixelSnap.platePosition(footSceneX: footScene.x, topY: plateBase, cameraPos: context.cameraPosition,
                                                          plateWidth: plateNode.size.width, viewport: context.viewport,
                                                          backing: labelBacking, zoom: zoom)
        plateNode.position.y += plateLift
        placeEmote(backing: labelBacking, viewport: context.viewport)
        wetNode.position = CGPoint(x: plateNode.position.x + plateNode.size.width / 2 + 1,
                                   y: plateNode.position.y + plateNode.size.height / 2)
        placeBomb()
    }

    /// 기념사진에 찍을 값. 그림을 아직 못 받았으면 nil이다. 이름표와 말풍선은 화면 배율과 상관없이 배율 2로 새로 만든다.
    /// `waterClip`은 헤엄칠 때 발이 선 연못의 사각형(월드, y 아래로)이다.
    func photoActor(foot rawFoot: CGPoint, pose: PlazaSpriteChoice, waterClip: CGRect? = nil) -> PlazaPhotoActor? {
        photoActor(foot: rawFoot, pose: pose, waterClip: waterClip, hotSpring: false)
    }

    /// 위와 같되 `hotSpring` 이면 잠긴 아랫부분의 물빛이 온천색이다.
    /// `flush` 는 온천의 붉은 기운(0...`flushBlend`)이다. 화면과 같은 단계의 구운 그림(`flushedImage`)을 몸통에만 쓰고 잠긴 아랫부분은 그대로다.
    func photoActor(foot rawFoot: CGPoint, pose: PlazaSpriteChoice, waterClip: CGRect?, hotSpring: Bool, flush: CGFloat = 0) -> PlazaPhotoActor? {
        guard let list = currentFrames, !list.isEmpty else { return nil }
        var flushedImage: PlazaImage?
        // 춤의 옆걸음은 그림자도 함께 간다(화면의 `place`와 같다).
        let dancePose = dancePose
        let foot = CGPoint(x: rawFoot.x + dancePose.offsetX, y: rawFoot.y)
        let frameImage = list[frameIndex % list.count].image
        let image = greyed ? greyTexture(for: frameImage).image : frameImage   // the fallen of a flag game are grey in a photo too
        let flushStep = greyed ? 0 : PlazaHotSpring.flushStep(forBlend: flush)   // as on screen, the grey body wins over the flush
        if flushStep > 0 { flushedImage = flushImage(for: image, step: flushStep).image }
        var shadow: PlazaImage?
        var shadowRect = CGRect.zero
        if let size = shadowTextureSize {
            shadow = shadowImage
            shadowRect = CGRect(x: foot.x - CGFloat(size.width) / 2,
                                y: foot.y - (CGFloat(size.height) * 0.12).rounded() - CGFloat(size.height) / 2,
                                width: CGFloat(size.width), height: CGFloat(size.height))
        }
        var opacity: CGFloat = 1
        var plateBaseY: CGFloat?
        if concealment > 0 {
            opacity = PlazaTallGrass.opacity(concealment: concealment, isMe: isMeForConcealment)
            // 화면과 같은 높이 규칙(PlazaTallGrass.plateBaseY)을 월드 y(아래로)로 옮긴 값.
            let height = CGFloat(image.height) * Self.characterScale - (eggSunk ? 0 : swimSink)
            if !isMeForConcealment { plateBaseY = foot.y - (height - (height - PlazaTallGrass.hiddenPlateLift) * min(1, concealment * 2)) }
        }
        return PlazaPhotoActor(image: image, flipped: pose.flipped != dancePose.flipped, foot: foot, bob: CGFloat(pose.bob),
                               scale: Self.characterScale, shadow: shadow, shadowRect: shadowRect,
                               front: shadowIsNest && !eggSunk ? nestFrontImage : nil,
                               plate: name.isEmpty ? nil : PlazaNamePlate.image(text: name, title: title, color: nameColor, scale: 2),
                               bubble: fortune.flatMap { PlazaFortuneArt.image(Self.fortuneStage(elapsed: $0.elapsed, reveal: $0.reveal), line: $0.line, action: $0.action, scale: 2, withCookie: $0.reveal) }
                                   ?? chatText.flatMap { PlazaChatBubble.image(text: $0, scale: 2) }
                                   ?? emoteKind.map { PlazaEmoteArt.image($0, scale: 2, large: true) },
                               opacity: opacity, plateBaseY: plateBaseY, sink: eggSunk ? 0 : swimSink, waterClip: swimSink > 0 ? waterClip : nil, eggSunk: eggSunk,
                               lift: dancePose.lift, squash: dancePose.squash, tilt: dancePose.tilt,
                               waterColor: hotSpring ? PlazaHotSpring.waterColor : PlazaPondArt.waterColor,
                               flushedImage: flushedImage)
    }

    /// 온천의 붉은 기운(0...`flushBlend`). `PlazaHotSpring.flushSteps` 단계로 반올림해, 단계가 바뀔 때만 몸 텍스처를 붉게 구운 그림으로
    /// 바꾼다(몸의 자식 노드를 얹지 않으므로 같은 줄 이웃과 그리는 순서가 얽히지 않고, 사진도 같은 그림을 쓴다). 헤엄칠 때는 몸이
    /// 잘린 만큼 수면 위 부분만 붉고, 잠긴 아랫부분 `ghostNode` 는 원래 그림에 물빛이다. 0단계로 돌아오면 구운 그림을 버린다.
    func setFlush(_ blend: CGFloat) {
        let step = PlazaHotSpring.flushStep(forBlend: blend)
        guard step != flushStep else { return }
        flushStep = step
        // Entries of other steps are never shown again (the fade only walks one way), so one teammate holds at most one step's frames.
        flushCache = flushCache.filter { $0.key.step == step && step != 0 }
        applyFrame()
    }

    private func greyTexture(for image: PlazaImage) -> PlazaTexture {
        if let cached = greyCache[ObjectIdentifier(image)] { return cached }
        let made = PlazaTexture(PlazaFlagArt.greyed(image))
        greyCache[ObjectIdentifier(image)] = made
        return made
    }

    /// (프레임, 단계)의 구운 그림과 텍스처. 없으면 지금 만든다.
    private func flushImage(for image: PlazaImage, step: Int) -> (image: PlazaImage, texture: PlazaTexture) {
        let key = FlushKey(image: ObjectIdentifier(image), step: step)
        if let cached = flushCache[key] { return cached }
        let baked = PlazaHotSpring.flushLerped(image, step: step)
        let made = (image: baked, texture: PlazaTexture(baked))
        flushCache[key] = made
        return made
    }

    /// 테스트용: 단계, 만들어 둔 구운 그림 수, 몸 노드의 자식 수(붉은 기운이 노드를 더하면 안 된다), 몸 텍스처의 첫 픽셀.
    var flushBlend: CGFloat { PlazaHotSpring.flushAmount(step: flushStep) }
    var flushCacheCount: Int { flushCache.count }
    var bodyChildCount: Int { characterNode.children.count }
    var submergedTexturePixel: (r: UInt8, g: UInt8, b: UInt8, a: UInt8)? {
        guard let bytes = ghostNode.texture?.image.pixels.bytes, bytes.count >= 4 else { return nil }
        return (bytes[0], bytes[1], bytes[2], bytes[3])
    }
    var bodyTexturePixel: (r: UInt8, g: UInt8, b: UInt8, a: UInt8)? {
        guard let bytes = characterNode.texture?.image.pixels.bytes, bytes.count >= 4 else { return nil }
        return (bytes[0], bytes[1], bytes[2], bytes[3])
    }

    // MARK: - 값 읽기

    /// 배율을 적용한 앞모습 높이의 절반. 카메라가 큰 포켓몬의 머리를 자르지 않게 올려 보는 양이다(앞모습 기준).
    var cameraLift: CGFloat { frames?.front.first.map { scaledSize(of: $0.image).height / 2 } ?? 0 }
    var groundShadowSize: (width: Int, height: Int) { shadowTextureSize ?? (0, 0) }
    var isOnNest: Bool { shadowIsNest }
    /// 둥지 앞 테두리가 보이고 내 그림보다 앞에 있는지(테스트용).
    var nestFrontIsInFront: Bool { !nestFrontNode.isHidden && nestFrontNode.zPosition > characterNode.zPosition }
    var groundShadowY: CGFloat { shadowNode.position.y }
    var characterX: CGFloat { characterNode.position.x }
    var characterY: CGFloat { characterNode.position.y }
    var characterZ: CGFloat { characterNode.zPosition }
    /// The character's picture as drawn now (texture, size, which way it faces and where it stands, scene points); nil while it has none or is hidden.
    /// The race's afterimages copy it.
    var characterLook: (texture: PlazaTexture, size: CGSize, flipped: Bool, position: CGPoint, z: CGFloat)? {
        guard !characterNode.isHidden, let texture = characterNode.texture else { return nil }
        return (texture, characterNode.size, characterNode.xScale < 0, characterNode.position, characterNode.zPosition)
    }
    /// 테스트용: 풀숲에서 흐려진 그림과 둥지 앞 테두리의 투명도.
    var characterOpacity: CGFloat { characterNode.alpha }
    var nestFrontOpacity: CGFloat { nestFrontNode.alpha }
    var shadowOpacity: CGFloat { shadowNode.alpha }
    /// 지금 보이는 그림 높이(월드 픽셀). 헤엄이면 잘린 만큼 줄어든다. 물에 든 알은 자르지 않아 전체 높이(몸통은 투명).
    var visibleSpriteHeight: CGFloat { characterNode.size.height }
    /// 잠긴 아랫부분(테스트용).
    var isSubmergedBodyVisible: Bool { !ghostCrop.isHidden }
    var submergedBodyAlpha: CGFloat { ghostNode.alpha }
    var submergedBodyColor: PlazaColor { ghostNode.color }
    /// 테스트용: 헤엄 고리가 온천 그림인가.
    var isSwimRingSpring: Bool { swimRingNode.texture === Self.springSwimRingTexture }
    var submergedBodyTopY: CGFloat { ghostNode.position.y }
    var submergedBodySize: CGSize { ghostNode.size }
    var submergedBodyTextureRect: CGRect { ghostNode.texture?.rect ?? .zero }
    var submergedBodyClip: CGRect? { ghostCrop.isHidden ? nil : ghostCrop.maskRect }
    var isSwimRingVisible: Bool { !swimRingNode.isHidden }
    var swimRingY: CGFloat { swimRingNode.position.y }
    /// 자르기 전 지금 그림의 높이(월드 픽셀). 그림이 없으면 0.
    var fullSpriteHeight: CGFloat { currentFrames?.first.map { scaledSize(of: $0.image).height } ?? 0 }
    var characterSize: CGSize { characterNode.size }
    var namePlatePosition: CGPoint { plateNode.position }
    var namePlateWidth: CGFloat { plateNode.size.width }
    var namePlateTop: CGFloat { plateNode.position.y + plateNode.size.height }
    /// 보이는 말풍선의 카메라 공간 사각형(아래 가운데 기준). 없으면 nil.
    var emoteFrame: CGRect? {
        guard isBubbleShown, !emoteNode.isHidden else { return nil }
        return CGRect(x: emoteNode.position.x - emoteNode.size.width / 2, y: emoteNode.position.y,
                      width: emoteNode.size.width, height: emoteNode.size.height)
    }
    /// 닉네임이 비어 있으면 이름판을 숨긴다.
    var isNamePlateVisible: Bool { !plateNode.isHidden }

    // MARK: - 내부

    private func hideEmote() {
        fortune = nil
        emoteKind = nil
        chatText = nil
        emoteNode.isHidden = true
    }

    /// 이름표 바로 위에 놓는다. 왼쪽·아래 모서리를 기기 픽셀에 맞춘다(홀수 크기 뷰포트는 반 픽셀을 보정한다).
    private func placeEmote(backing: CGFloat, viewport: CGSize) {
        var nudge = CGPoint.zero
        if let f = fortune {
            let stage = Self.fortuneStage(elapsed: f.elapsed, reveal: f.reveal)
            if fortuneKey?.stage != stage || fortuneKey?.line != f.line || fortuneKey?.action != f.action || fortuneKey?.backing != backing {
                fortuneKey = (stage, f.line, f.action, backing)
                guard let image = PlazaFortuneArt.image(stage, line: f.line, action: f.action, scale: backing, withCookie: f.reveal) else { return hideEmote() }
                setBubble(image, backing: backing)
            }
            if stage == .whole {   // 떠오른 뒤 좌우로 흔들린다
                let rise = min(1, f.elapsed / PlazaFortune.wobbleStart)
                nudge.y = -((1 - rise) * 12).rounded()
                if f.elapsed > PlazaFortune.wobbleStart { nudge.x = (sin((f.elapsed - PlazaFortune.wobbleStart) * 28) * 2).rounded() }
            }
        } else if let text = chatText {
            if chatKey?.text != text || chatKey?.backing != backing {
                chatKey = (text, backing)
                guard let image = PlazaChatBubble.image(text: text, scale: backing) else { return hideEmote() }
                setBubble(image, backing: backing)
            }
        } else if let kind = emoteKind {
            if emoteKey?.kind != kind || emoteKey?.backing != backing {
                emoteKey = (kind, backing)
                setBubble(PlazaEmoteArt.image(kind, scale: backing, large: true), backing: backing)
            }
        } else {
            return
        }
        func snapView(_ v: CGFloat) -> CGFloat { (v * backing).rounded() / backing }
        let halfW = viewport.width / 2, halfH = viewport.height / 2
        var origin = CGPoint(x: snapView(plateNode.position.x - emoteNode.size.width / 2 + halfW) - halfW,
                             y: snapView(namePlateTop + halfH) - halfH)
        if chatText != nil || fortune != nil {
            origin = Self.chatBubbleOrigin(origin, size: emoteNode.size, plate: plateNode.position, viewport: viewport)
        }
        emoteNode.position = CGPoint(x: origin.x + emoteNode.size.width / 2 + nudge.x, y: origin.y + nudge.y)
    }

    /// 글 말풍선은 넓어서 화면 가장자리에서 잘리지 않게 안쪽으로 민다. 이름표가 화면 밖이면 누구 말인지 알 수 없으므로 같이 밖에 둔다.
    /// 좌표는 카메라 공간(가운데가 원점)이고 `origin`은 왼쪽 아래 모서리다.
    static func chatBubbleOrigin(_ origin: CGPoint, size: CGSize, plate: CGPoint, viewport: CGSize) -> CGPoint {
        let halfW = viewport.width / 2, halfH = viewport.height / 2
        guard abs(plate.x) <= halfW, abs(plate.y) <= halfH else { return origin }
        let margin: CGFloat = 4
        return CGPoint(x: min(max(origin.x, -halfW + margin), halfW - size.width - margin),
                       y: min(origin.y, halfH - size.height - margin))
    }

    /// 폭탄은 이름표 바로 위, 말풍선이 떠 있으면 그 위에 둔다. 살짝 까딱이고, 곧 터질 때는 붉게 부풀었다 줄어든다.
    private func placeBomb() {
        guard let elapsed = bombElapsed, !Self.bombTextures.isEmpty else { return }
        let frame = Int(elapsed / (isBombUrgent ? Self.bombUrgentFrameDuration : Self.bombFrameDuration)) % Self.bombTextures.count
        let texture = Self.bombTextures[frame]
        if bombNode.texture !== texture { bombNode.texture = texture }
        let base = isBubbleShown ? emoteNode.position.y + emoteNode.size.height : namePlateTop
        let bob = (sin(elapsed * 6) * 2).rounded()
        bombNode.position = CGPoint(x: plateNode.position.x, y: base + 2 + bob)
        let pulse = isBombUrgent ? 1 + 0.25 * abs(sin(elapsed * Self.bombPulseRate)) : 1
        bombNode.setScale(pulse)
        bombNode.colorBlendFactor = isBombUrgent ? 0.55 * abs(sin(elapsed * Self.bombPulseRate)) : 0
    }

    private func setBubble(_ image: PlazaImage, backing: CGFloat) {
        let texture = PlazaTexture(image)
        emoteNode.texture = texture
        emoteNode.size = CGSize(width: CGFloat(image.width) / backing, height: CGFloat(image.height) / backing)
    }

    private var currentFrames: [PlazaFrame]? {
        guard let frames else { return nil }
        return showingBack ? frames.back : frames.front
    }

    /// 배율을 적용한 그림 크기. 정확한 배율을 쓰고(반올림하면 홀수 크기에서 도트가 일그러진다) 위치만 기기 픽셀에 맞춘다.
    private func scaledSize(of image: PlazaImage) -> CGSize {
        CGSize(width: CGFloat(image.width) * pictureScale, height: CGFloat(image.height) * pictureScale)
    }

    /// World units per picture pixel: the plaza's constant, or the race's fit of the front's first frame to `fitted`.
    private var pictureScale: CGFloat {
        guard let box = fitted, let first = frames?.front.first, first.image.width > 0, first.image.height > 0 else { return Self.characterScale }
        return min(box.width / CGFloat(first.image.width), box.height / CGFloat(first.image.height))
    }

    private func applyFrame() {
        guard let list = currentFrames, !list.isEmpty else { return }
        let image = list[frameIndex % list.count].image
        let texture: PlazaTexture
        if let cached = textureCache[ObjectIdentifier(image)] {
            texture = cached
        } else {
            texture = PlazaTexture(image)
            textureCache[ObjectIdentifier(image)] = texture
        }
        let bodyTexture = greyed ? greyTexture(for: image) : flushStep > 0 ? flushImage(for: image, step: flushStep).texture : texture   // 몸은 붉게, 잠긴 부분은 원래 그림
        let scale = pictureScale
        let full = scaledSize(of: image)
        // `size`는 현재 배율을 곱한 값이라, 춤의 눌림이 남은 채 대입하면 눌림이 지워지거나 두 번 곱해진다. `place`가 눌림을 다시 건다.
        characterNode.yScale = 1
        let cut = swimSink > 0 && !shadowIsNest ? min((swimSink / scale).rounded(), CGFloat(image.height) - 1) : 0   // 그림 줄 단위로 자른다
        if cut > 0 {
            let f = cut / CGFloat(image.height)
            let top = PlazaTexture(rect: CGRect(x: 0, y: f, width: 1, height: 1 - f), in: bodyTexture)
            characterNode.texture = top
            characterNode.size = CGSize(width: full.width, height: full.height - cut * scale)
            let low = PlazaTexture(rect: CGRect(x: 0, y: 0, width: 1, height: f), in: texture)   // 잘려 나간 아래 줄
            ghostNode.texture = low
            ghostNode.size = CGSize(width: full.width, height: cut * scale)
        } else {
            characterNode.texture = bodyTexture
            characterNode.size = full
            if eggSunk {   // 물에 든 알: 통째로 물빛 몸통 하나
                ghostNode.texture = texture
                ghostNode.size = full
            }
        }
    }

    private static let swimRingTexture = PlazaTexture(PlazaPondArt.swimRing())
    static let springSwimRingTexture = PlazaTexture(PlazaHotSpring.recolored(PlazaPondArt.swimRing()))

    private func refreshShadow() {
        guard let frames, let first = frames.front.first else { return }
        let size = frames.isEgg ? PlazaNestArt.size
            : PlazaGroundShadow.size(forSpriteWidth: Int(scaledSize(of: first.image).width.rounded()))
        if let old = shadowTextureSize, old == size, shadowIsNest == frames.isEgg { return }
        shadowTextureSize = size
        shadowIsNest = frames.isEgg
        let image = frames.isEgg ? PlazaNestArt.image() : PlazaGroundShadow.image(width: size.width, height: size.height)
        shadowImage = image
        nestFrontImage = frames.isEgg ? PlazaNestArt.frontImage() : nil
        nestFrontNode.isHidden = !frames.isEgg
        if let front = nestFrontImage {
            let texture = PlazaTexture(front)
            nestFrontNode.texture = texture
            nestFrontNode.size = CGSize(width: size.width, height: size.height)
        }
        let texture = PlazaTexture(image)
        shadowNode.texture = texture
        shadowNode.size = CGSize(width: size.width, height: size.height)
    }

    private func refreshPlate(backing: CGFloat) {
        plateNode.isHidden = name.isEmpty
        if name.isEmpty { return }
        if let key = plateKey, key.nickname == name, key.title == title, key.backing == backing, key.color == nameColor { return }
        plateKey = (name, title, backing, nameColor)
        guard let image = PlazaNamePlate.image(text: name, title: title, color: nameColor, scale: backing) else {
            // The next frame un-hides the node before the key check, so nothing of the old name may remain.
            plateNode.isHidden = true
            plateNode.texture = nil
            plateNode.size = .zero
            return
        }
        let texture = PlazaTexture(image)
        plateNode.texture = texture
        plateNode.size = CGSize(width: CGFloat(image.width) / backing, height: CGFloat(image.height) / backing)
    }
}
