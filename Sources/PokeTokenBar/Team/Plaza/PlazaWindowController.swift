import Foundation
import Observation

/// 광장 창. 창을 만들지 않고도 장면을 만들 수 있게(`prepareScene`) 나눠 두었다.
/// Shared: every plaza decision lives here. The window itself (AppKit, `SKView`, the SwiftUI HUD) is the platform's
/// `PlazaWindowShell` (`PlazaMacWindow` on the Mac), which only shows what this controller says and reports its events.
@MainActor final class PlazaWindowController {
    private let map = PlazaMapData.map
    private let session: TeamSession?
    private let preferences: PlazaPreferences
    private let loader: PlazaCharacterLoader
    private let nickname: () -> String
    private let memberID: () -> String
    private let subject: () -> CompanionStore.RepresentativeSubject
    private let myRosterEntry: () -> PlazaRosterEntry?
    /// 지금 팀의 저장된 이름. 창 제목에 붙인다.
    private let teamName: () -> String?
    /// 내가 고른 이름 색. nil이면 멤버 ID의 색.
    private let nameColor: () -> UInt32?
    private let schedule: () -> PlazaSchedule?
    /// 고른 이름 색을 저장한다(팀 설정). 팀원에게는 세션이 보낸다.
    private let chooseNameColor: (UInt32) -> Void
    /// 내 광장 캐릭터의 진화 단계(1부터). 몸통박치기가 미는 칸 수다.
    private let evolutionStage: () -> Int
    /// 종 번호의 타입 목록. 물 타입이면 잠수를 더 오래 한다. 못 구하면 nil.
    private let pokemonTypes: (Int) async -> [String]?
    /// 포켓몬 아이템 그림을 이름으로 받는다(캐시에 없으면 내려받는다). 봄·여름에 던지는 것이다.
    private let throwItem: (String) async -> PlazaImage?
    private let uptime: () -> TimeInterval
    /// 받은 아이템 그림으로 만든 공. 한 번 받으면 광장을 다시 열어도 그대로 쓴다.
    private var throwBalls: [PlazaSeason: [PlazaImage]] = [:]
    /// 광장에서 주운 아이템을 가방에 넣는다.
    private let grantItem: (ItemKind) -> Void
    /// 내 알에 기도 한 번을 더한다(데스크톱 펫에서 알을 누르는 것과 같은 횟수).
    private let pray: () -> Void
    /// 지금 알에 쌓인 기도 횟수. 위쪽 안내 줄에 쓴다.
    private let prayerCount: () -> Int
    /// 오늘의 기도 부화를 이미 썼는가(`CompanionStore.isPrayerHatchUsedToday`). 기도는 막지 않고 안내 줄만 바뀐다.
    private let prayerHatchUsedToday: () -> Bool
    /// 누군가 주운 것으로 아는 아이템 칸: 내가 주운 것, 팀원이 알려 온 것, 팀원 presence가 전해 준 것. 저장하고, 가장 최근
    /// 것을 내 presence로 다시 전한다. 그래서 주운 사람이 떠난 뒤 광장을 연 팀원도 그때 있던 누군가에게서 전해 듣는다.
    private var takenItemSlots: Set<Int> = []
    /// 지금 칸까지 저장해 두는 지난 칸 수. 아이템은 지금 칸 것만 보이니 몇 칸이면 충분하다.
    private static let keptTakenSlots = 8
    private let nameColorModel = PlazaNameColorModel()
    let rosterModel = PlazaRosterModel()
    private let clock: () -> Date
    private let profileTimeout: Duration
    private let overlayModel = PlazaOverlayModel()
    /// The window on this platform. It holds this controller weakly (`events`).
    private let shell: any PlazaWindowShell
    private let feed: TeamFeedStore?
    /// 큰 소식 배너를 보여 주는 시간.
    static let bannerDuration: Duration = .seconds(4)
    private let bannerSleep: @MainActor (Duration) async -> Void
    /// 단체 사진 카운트다운의 1초. 테스트에서 바꿔 끼운다.
    private let groupPhotoSleep: @MainActor (Duration) async -> Void
    private let frontmostOverride: (@MainActor () -> Bool)?
    private let spriteRetrySleep: @MainActor (Duration) async -> Void
    /// 그리기 감시의 간격. 테스트에서 바꿔 끼운다.
    private let renderCheckSleep: @MainActor (Duration) async -> Void
    /// 창이 열려 있는 동안 1초마다 모닥불·타이머·안내를 다시 맞추는 틱. 테스트에서 바꿔 끼운다.
    private let focusTickSleep: @MainActor (Duration) async -> Void
    private var focusTick: Task<Void, Never>?
    /// 온천에 든 뒤 마감(`flushAfter`)을 기다리는 잠. 마감 하나뿐이라 세는 반복이 없다. 테스트에서 바꿔 끼운다.
    private let soakSleep: @MainActor (Duration) async -> Void
    private var soak = PlazaSoak()
    private var soakTask: Task<Void, Never>?
    /// 창이 열려 있는 동안 0.05초마다 메타몽을 한 걸음 진행하는 틱. 테스트에서 바꿔 끼운다.
    private let dittoLoopSleep: @MainActor (Duration) async -> Void
    private var dittoLoop: Task<Void, Never>?
    /// 내가 호스트일 때만 있는 메타몽 두뇌.
    private var dittoBrain: PlazaDittoBrain?
    /// 내가 찾은 복사본의 `since`. 호스트의 소식이 따라잡기 전에 온 옛 복사본 소식을 다시 그리지 않는다.
    private var foundDittoSince: Date?
    /// Per sender, the `mimicSeenAt` of the disguise already announced as found: one banner per disguise.
    private var foundMimics: [String: Date] = [:]
    /// 메타몽에게 메뉴를 열 때 보인 메타몽. 고를 때 누구 모습인지가 바뀌었으면 고른 일을 하지 않는다.
    private var menuDitto: PlazaDittoState?
    /// 이 Mac이 지금 보여 주는 메타몽. 호스트가 바뀌어도 이어 받는다.
    private(set) var shownDitto: PlazaDittoState?
    /// `shownDitto`에 입힌 이름·색·칭호·그림. 둘 다 그대로면 0.05초 틱마다 장면과 지도를 다시 건드리지 않는다.
    private var shownDittoLook: DittoLook?
    private let dittoSeed: () -> UInt64
    /// 마지막으로 잰 내 몸 크기 등급. 광장이 닫힌 동안에는 그대로 두고, 새 장면에 심고 열 때 다시 잰다.
    private(set) var myBodySize = 1

    private struct DittoLook: Equatable {
        var name: String
        var color: PlazaColor
        var title: String?
        var subject: CompanionStore.RepresentativeSubject
        var bodySize: Int
    }
    /// 지금 모닥불에 앉아 집중 중인 나. 앉으면 저장하고, 끝나거나 일어서면 지운다.
    private(set) var focus: PlazaFocus?
    /// 앉은 자리가 바라보는 방향. 다시 열거나 닫을 때 그대로 알린다.
    private var focusFacing: PlazaDirection = .down
    /// 아는 마지막 얼음 깨짐. 어느 연못이 언 채인지는 이것과 시계로 정해진다. 다시 켜도 기억한다.
    private(set) var iceBreak: PlazaIceBreak?
    /// 오늘 광장에서 한 일. 팀원 목록에서 마우스를 올리면 보인다.
    private(set) var activity = PlazaActivity(day: "")
    /// 내가 보냈고 아직 땅에 닿지 않은 깨는 점프. 닿아서 배운 것이 이 가운데 하나일 때만 내가 깬 것으로 센다.
    private var pendingBreaks: [PlazaIceBreak] = []
    /// 아는 마지막 모닥불 스위치. 창이 닫혀 있어도 배운다.
    private var campfireSwitch: PlazaCampfireSwitch?
    /// 집중이 끝났다(시간이 다 됐거나 일어섰다). 조용히 끝낼 때는 부르지 않는다.
    var onFocusEnd: ((PlazaFocusEnd) -> Void)?
    /// A failed sprite request is made again after this long, while the plaza stays open.
    static let spriteRetryDelay: Duration = .seconds(30)
    /// 뒷모습은 원래 없는 그림일 수 있어(404와 오프라인을 구분할 수 없다) 몇 번만 다시 묻는다.
    static let backRetryLimit = 3
    /// 배너를 새로 띄우거나 창을 닫을 때마다 올린다. 낡은 타이머가 새 배너를 지우지 못하게 한다.
    private var bannerGeneration = 0
    private var bannerTask: Task<Void, Never>?
    /// 안 읽은 소식 관찰의 세대. 닫거나 다시 열면 올려서 낡은 관찰 콜백을 버린다.
    private var unreadGeneration = 0
    /// 판을 열거나 닫을 때마다 올린다. 닫힌 뒤(또는 다른 판이 뜬 뒤) 도착한 카드 결과를 버린다.
    private var overlayGeneration = 0
    /// 말풍선 연타 제한: 마지막으로 받아들인 키의 시각부터 잰다.
    static let emoteInterval: TimeInterval = 0.3
    /// 왼쪽 아래 대화 기록과 오른쪽 아래 작은 지도가 겹치지 않는 폭, 펼친 단축키 안내가 다 보이는 높이.
    static let minContentSize = CGSize(width: 600, height: 372)
    private var lastEmoteAt: Date?
    /// 오늘 큰 나무를 친 횟수와 받은 사탕(내 Mac 에만 저장한다). `prepareScene` 이 저장된 값으로 채운다.
    private var treeDays = PlazaTreeDays()
    /// 기도 소식 연타 제한: 마지막으로 팀원에게 보낸 시각부터 잰다. 횟수는 제한 없이 센다.
    private var lastPraySentAt: Date?
    /// 기도한 직후 위쪽 안내 줄에 횟수를 보여 주는 시간. 알은 걷지 못해 대개 소식판 옆에 서 있고, 그 자리에서는
    /// 소식판 안내가 늘 떠 있어서 횟수가 가려진다. 그래서 이 동안은 횟수가 다른 안내보다 먼저다.
    static let prayedHintDuration: TimeInterval = 2
    private var prayedHintUntil: Date?
    private var lastChatAt: Date?
    private var lastLoudAt: Date?
    static let loudInterval: TimeInterval = 60
    private let minimap = PlazaMinimapModel()
    /// The panels drawn through the canvas over the scene, bottom first: the countdown/banner/hint pills (above the
    /// overlay) and the clock on the minimap. `setRendering` switches their rendering with the scene's.
    private(set) lazy var hud: PlazaHUD = PlazaHUD(panels: [rosterPanel, drawPanel] + [boardPanel].compactMap { $0 } + [cardPanel, photoFramePanel, menuPanel, gameTitlePanel, gameCardPanel, pillsPanel, berryPanel, chipPanel, auctionPanel, chatLogPanel, minimapPanel, clockPanel, shortcutsPanel, togglePanel, pickerPanel])
    /// The pictures the roster and the card show (the platform's loaders; a test hands in its own).
    private let iconSource: any PlazaIconSource
    private lazy var rosterPanel = PlazaRosterPanel(model: rosterModel, icons: iconSource)
    /// The news board (no feed, no board: the plaza of a test that has none). It knows my member ID from when the HUD is made.
    private lazy var boardPanel: PlazaBoardPanel? = feed.map { PlazaBoardPanel(model: overlayModel, feed: $0, myMemberID: memberID()) }
    private lazy var cardPanel = PlazaCardPanel(model: overlayModel, icons: iconSource)
    private lazy var photoFramePanel = PlazaPhotoFramePanel(model: overlayModel)
    private lazy var shortcutsPanel = PlazaShortcutGuidePanel(model: shortcutModel, toggle: togglePanel)
    private lazy var togglePanel = PlazaBackgroundTogglePanel(model: backgroundModel)
    private lazy var pickerPanel = PlazaNameColorPickerPanel(model: nameColorModel, toggle: togglePanel, background: backgroundModel)
    private lazy var pillsPanel = PlazaPillsPanel(model: overlayModel)
    private lazy var chatLogPanel: PlazaChatLogPanel = {
        let panel = PlazaChatLogPanel(log: chatLog)
        panel.onInputHeightChange = { [weak self] in self?.tableChatFieldChanged() }   // the field's real height follows its emoji grid
        return panel
    }()
    private lazy var menuPanel = PlazaMenuPanel(model: overlayModel, pills: pillsPanel)
    private let gameModel = PlazaGameModel()
    private lazy var gameCardPanel = PlazaGameCardPanel(game: gameModel, overlay: overlayModel, pills: pillsPanel)
    private lazy var gameTitlePanel = PlazaGameTitlePanel(game: gameModel)
    private let berryModel = PlazaBerryModel()
    /// What a table shows of the chat: the bubbles at its seats, the badge and the corner the open field and log take.
    let tableChat = PlazaTableChatModel()
    /// The game whose table I closed (it never reopens for it), when I first saw its end, and the picture loads.
    fileprivate var tableClosedGame: String?
    fileprivate var tableOpenFor: String?
    /// The log's reduced flag as it was when the table opened.
    fileprivate var tableLogWasReduced: Bool?
    /// The unplaced bubbles already counted for the badge (member id and the bubble's `until`).
    private var tableCounted: Set<String> = []
    /// A selftest's fixture board is on the table: the game tick leaves the table as the test set it.
    fileprivate var berryFixtureShown = false
    /// A selftest's fixture board is on the chip table (`setChipBoardForTesting`): the engine has no game, so the sync leaves the table alone.
    fileprivate var chipFixtureShown = false
    /// A selftest's fixture invitation is under the pills: the game loop leaves it as the test set it until the test clears it.
    fileprivate var gameCardFixtureShown = false
    fileprivate var tableResultSeen: (game: String, at: Date)?
    /// The ended state the table showed: a newer invitation replaces the engine's state while the plate is up, and the result banner still comes
    /// from this one when the table closes.
    fileprivate var tableEnded: PlazaGameState?
    /// When a table last closed on its own timer (uptime): Esc and Space are dropped for `keysDroppedAfterAutoClose` after it, so a key meant
    /// for the plate does not act on what is behind it (Esc with nothing open does nothing anyway: the window closes with Cmd+W only).
    fileprivate var tableAutoClosedAt: TimeInterval?
    static let keysDroppedAfterAutoClose: TimeInterval = 1
    var dropsEscapeAndSpace: Bool { tableAutoClosedAt.map { uptime() - $0 < Self.keysDroppedAfterAutoClose } ?? false }
    fileprivate var berryPicturesGame: String?
    fileprivate var berryPicturesLoading: Set<String> = []
    private lazy var berryPanel: PlazaBerryTablePanel = {
        let panel = PlazaBerryTablePanel(model: berryModel, chat: tableChat, icons: iconSource, reduceMotion: reduceMotion)
        panel.onBell = { [weak self] in self?.ringBerryBell() }   // a press on the bell rings at the press
        return panel
    }()
    private let chipModel = PlazaChipModel()
    private let auctionModel = PlazaAuctionModel()
    private lazy var auctionPanel = PlazaAuctionTablePanel(model: auctionModel, chat: tableChat, icons: iconSource, reduceMotion: reduceMotion, clock: chipClock.sibling(interval: 1.0 / 30))
    /// The auction game whose pictures and names I asked for (once per game I join), and the lookups in flight.
    fileprivate var auctionAssetsGame: String?
    fileprivate var auctionNamesLoading: Set<Int> = []
    /// The card of my hand that is selected: the board keeps it while held (`PlazaAuction.selection`), the arrows and clicks move it.
    fileprivate var auctionSelected: Int?
    /// A selftest's fixture board is on the auction table (`setAuctionBoardForTesting`): the engine has no game, so the sync leaves the table alone.
    fileprivate var auctionFixtureShown = false
    fileprivate var auctionEventLayout: (key: String, layout: PlazaAuctionTableLayout)?
    /// How many ←, → and ↑ reached the open auction table past the chat guard (my field is closed). Counted before the engine is asked, so it does not
    /// say a card was played: the Windows selftest proves key routing and focus on a fixture table with it.
    private(set) var auctionTableKeyCount = 0
    /// The Korean species name of a dex number (the card's name); tests hand in a stub.
    private let pokemonName: (Int) async -> String?
    /// The chip game whose pictures and names I asked for (once per game I join), and the lookups in flight.
    fileprivate var chipAssetsGame: String?
    fileprivate var chipNamesLoading: Set<Int> = []
    fileprivate var chipPictureLoading = false
    /// What the log's line count was chosen for, so a step that changed nothing asks the layout nothing.
    fileprivate var chipLogLinesKey: String?
    /// How many Y and N reached the open chip table past the chat guards (my field is closed and its 1 s grace is over). Counted before the engine is
    /// asked, so it does not say a choice was made: the Windows selftest proves key routing, focus and the grace on a fixture table with it.
    private(set) var chipTableKeyCount = 0
    /// The chip table's motion clock (a test hands in one whose beats it fires by hand).
    private let chipClock: PlazaAnimationClock
    /// Whether the tables' motion is off (the platform's Reduce Motion; a test forces it).
    private let reduceMotion: () -> Bool
    /// The text engine the typing log's line count is measured with (nil: the platform's; a test hands in fixed metrics so a count does not depend on the system's fonts).
    private let tableText: (any PlazaTextEngine)?
    private lazy var chipPanel = PlazaChipTablePanel(model: chipModel, chat: tableChat, icons: iconSource, reduceMotion: reduceMotion, clock: chipClock)
    /// The drawing quiz board's model (the game sets `board`; tests read the panel through `hud`).
    let drawModel = PlazaDrawModel()
    /// The log and the guide are held small while the board does not fit with them as they are; see `makeRoomForDrawBoard`.
    private var isDrawRoomMade = false
    private var drawBoardObserver: PlazaChangeObserver?
    private lazy var drawPanel = PlazaDrawPanel(model: drawModel, neighbours: { [unowned self] viewport, scale in
        hud.frames(of: PlazaDrawPanel.neighbours, viewport: viewport, scale: scale) })
    private lazy var minimapPanel = PlazaMinimapPanel(model: minimap, background: backgroundModel, worldSize: map.pixelSize,
                                                      mapImage: { [unowned self] in minimapImage(for: .summer) })
    private lazy var clockPanel = PlazaClockPanel(worldSize: map.pixelSize)
    private let chatInput: any PlazaChatInputHost
    private let chatLog = PlazaChatLog()
    private let backgroundModel = PlazaBackgroundModel()
    private let shortcutModel = PlazaShortcutGuideModel()
    /// 사진 PNG를 내보낸다. 성공하면 true. 테스트가 클립보드를 건드리지 않게 바꿔 끼운다.
    private let photoWriter: (Data) -> Bool
    /// 인사하기로 띄우는 말풍선. 누를 때마다 이 가운데 하나를 고른다.
    static let greetingKinds: [TeamEmoteKind] = [.heart, .party]
    /// 테스트에서 고정한다.
    private let greetingKind: () -> TeamEmoteKind

    /// 프로세스에서 한 번만 만든다. 다시 열 때(와 테스트마다) 메인 스레드에서 지도를 다시 그리지 않는다. 앱의 지도는 하나뿐이다.
    /// 시트를 못 읽으면 단색 잔디로 대신한다.
    private static var cachedMapImage: PlazaImage?
    /// 연못 그림은 타일 시트의 물 칸을 쓰므로 시트를 읽었을 때만 켠다. `mapImage`가 채운다.
    private static var cachedHasTileSheet = false
    /// 풀숲 조각 그림도 프로세스당 한 번만 읽는다. 못 읽으면 바깥 nil(=읽어 봤지만 없음)로 기억한다.
    private static var cachedTallGrass: PlazaTallGrassArt??

    /// 얼음 그림은 프로세스당 한 번만 읽는다.
    private static var cachedIceArt: PlazaIceArt?
    private static func iceArt() -> PlazaIceArt {
        if let art = cachedIceArt { return art }
        let art = PlatformPlaza.iceArt()
        cachedIceArt = art
        return art
    }
    private static let icePonds: [PlazaIce.Pond] = PlazaIce.ponds(in: PlazaMapData.map)

    private static func tallGrassArt() -> PlazaTallGrassArt? {
        if let loaded = cachedTallGrass { return loaded }
        let art = PlatformPlaza.tallGrassArt()
        cachedTallGrass = .some(art)
        return art
    }

    /// 계절의 그림도 프로세스당 한 번만 만든다. 안쪽 nil은 만들어 봤지만 없음(타일 시트가 없거나 원본 그대로인 여름)이다.
    private static var cachedSeasonLooks: [PlazaSeason: PlazaSnowLook?] = [:]

    private static func seasonLook(for map: PlazaMap, season: PlazaSeason) -> PlazaSnowLook? {
        if let built = cachedSeasonLooks[season] { return built }
        var look: PlazaSnowLook?
        if season != .summer, let sheet = PlatformPlaza.tileSheet() {
            look = PlazaSeasonSheet.look(map, sheet: sheet, tallGrassSheet: PlatformPlaza.tallGrassSheet(), season: season)
        }
        cachedSeasonLooks[season] = .some(look)
        return look
    }

    /// 작은 지도 그림(나무를 얹은 것)은 지금 계절 것 하나만 쥔다(전체 크기 6MB라 계절마다 쥐면 안 놓는다). 같은 그림이어야 작은 지도가
    /// 줄여 둔 그림을 다시 쓴다. 창을 닫으면 놓는다(`handleClose`).
    private static var cachedMinimapImage: (season: PlazaSeason, image: PlazaImage)?
    private lazy var treeArtRects = PlazaTree.runs(in: map).compactMap { PlazaTree.artRect(of: $0) }

    /// 그 계절의 지도 그림에 큰 나무를 얹은 것. 나무나 그림이 없으면 지도 그림 그대로.
    func minimapImage(for season: PlazaSeason) -> PlazaImage {
        let plain = season == .summer ? mapImage : (Self.seasonLook(for: map, season: season)?.mapImage ?? mapImage)
        guard !treeArtRects.isEmpty else { return plain }
        if let cached = Self.cachedMinimapImage, cached.season == season { return cached.image }
        guard let sheet = PlatformPlaza.tallGrassSheet(), let tree = PlazaTree.image(sheet, season: season) else { return plain }
        let baked = treeArtRects.reduce(plain) { PlazaTree.baked($0, tree: tree, at: $1) }
        Self.cachedMinimapImage = (season, baked)
        return baked
    }

    /// 테스트용: 작은 지도가 평소 지도 대신 쓰는 계절 그림(여름은 nil).
    var minimapSeasonImage: PlazaImage? { minimap.seasonMapImage }

    private func seasonChanged(_ season: PlazaSeason) {
        minimap.seasonMapImage = season == .summer ? nil : minimapImage(for: season)
        shortcutModel.season = season
    }

    /// The season the shortcut guide shows (its V line names what is thrown; `shortcutThrowLabel` reads it).
    var shortcutSeason: PlazaSeason { shortcutModel.season }

    /// 테스트용: 단축키 안내의 V 줄에 적힌 던지는 것.
    var shortcutThrowLabel: String? { PlazaShortcutGuide.entries(season: shortcutSeason).first { $0.key == "V" }?.label }

    var minimapShowsSnow: Bool { minimap.seasonMapImage != nil && scene?.isSnowShown == true }

    private var mapImage: PlazaImage {
        if let cached = Self.cachedMapImage { return cached }
        let tallGrass = Self.tallGrassArt()
        let sheet = PlatformPlaza.tileSheet()
        let image = sheet.map { PlazaTileArt.mapImage(map, sheet: $0, tallGrass: tallGrass) } ?? PlazaTileArt.plainGrassImage(map)
        Self.cachedMapImage = image
        Self.cachedHasTileSheet = sheet != nil
        return image
    }

    /// The shell's window is open (what `window != nil` was).
    private var isWindowOpen = false
    /// The shell draws the scene's stage. Set by `show()`; `scene`'s `willSet` clears it.
    private var isPresenting = false
    /// 가려지면 멈추는 그리기 루프. 창을 열면 셸의 그리기 루프(`SKView`)가 들어간다.
    var renderLoop: (any PlazaPausableView)?
    private var refreshGeneration = 0
    /// 팀원 관찰의 세대. 닫거나 다시 열면 올려서 낡은 관찰 콜백을 버린다.
    private var membersGeneration = 0
    private var members: [String: TeamMemberState] = [:]
    /// 팀원별로 마지막에 받으러 간 캐릭터와 그 요청 번호(낡은 결과를 버린다).
    private var memberSubjects: [String: CompanionStore.RepresentativeSubject] = [:]
    /// Member -> the member whose look they are drawn with now.
    private(set) var shownMimics: [String: String] = [:]
    /// The member whose menu is open and who they were drawn as then; a choice is dropped if that changed.
    private var menuLook: (id: String, shownAs: String?)?
    private var memberLoadTokens: [String: Int] = [:]
    /// The pictures last loaded for each teammate: a race scene built later draws its rivals with them.
    private var memberFrames: [String: PlazaCharacterFrames] = [:]
    /// The running sprite load of each teammate. A newer one replaces it and a teammate who left ends it, so a peer that
    /// keeps changing its character cannot leave requests piling up.
    private var memberLoadTasks: [String: Task<Void, Never>] = [:]
    private var nextLoadToken = 0
    /// 장면에 들어간 팀원 그림의 종 번호를 순서대로 남긴다(테스트용 읽기 전용).
    private var appliedMemberLoads: [(id: String, speciesID: Int?)] = []
    /// 닫혀 있으면 nil
    /// The Mac's `SKView` retains only the stage's SpriteKit scene, not this scene (the stage's delegate, held weakly):
    /// a released scene would leave the window frozen and swallowing keys. So the shell stops presenting before the
    /// scene is let go of or replaced.
    private(set) var scene: PlazaScene? {
        willSet {
            guard isPresenting, newValue !== scene else { return }
            isPresenting = false
            shell.stopPresenting()
        }
    }

    init(preferences: PlazaPreferences,
         loader: PlazaCharacterLoader,
         nickname: @escaping () -> String,
         memberID: @escaping () -> String,
         subject: @escaping () -> CompanionStore.RepresentativeSubject,
         myRosterEntry: @escaping () -> PlazaRosterEntry? = { nil },
         teamName: @escaping () -> String? = { nil },
         nameColor: @escaping () -> UInt32? = { nil },
         chooseNameColor: @escaping (UInt32) -> Void = { _ in },
         schedule: @escaping () -> PlazaSchedule? = { nil },
         evolutionStage: @escaping () -> Int = { 1 },
         pokemonTypes: @escaping (Int) async -> [String]? = { _ in nil },
         throwItem: @escaping (String) async -> PlazaImage? = { _ in nil },
         grantItem: @escaping (ItemKind) -> Void = { _ in },
         pray: @escaping () -> Void = {},
         prayerCount: @escaping () -> Int = { 0 },
         prayerHatchUsedToday: @escaping () -> Bool = { false },
         session: TeamSession? = nil,
         feed: TeamFeedStore? = nil,
         clock: @escaping () -> Date = Date.init,
         uptime: @escaping () -> TimeInterval = PlazaBerry.uptime,
         photoWriter: @escaping (Data) -> Bool = { PlatformPlaza.clipboard.writePNG($0) },
         greetingKind: @escaping () -> TeamEmoteKind = { PlazaWindowController.greetingKinds.randomElement() ?? .heart },
         profileTimeout: Duration = .seconds(5),
         bannerSleep: @escaping @MainActor (Duration) async -> Void = { try? await Task.sleep(for: $0) },
         groupPhotoSleep: @escaping @MainActor (Duration) async -> Void = { try? await Task.sleep(for: $0) },
         spriteRetrySleep: @escaping @MainActor (Duration) async -> Void = { try? await Task.sleep(for: $0) },
         renderCheckSleep: @escaping @MainActor (Duration) async -> Void = { try? await Task.sleep(for: $0) },
         focusTickSleep: @escaping @MainActor (Duration) async -> Void = { try? await Task.sleep(for: $0) },
         soakSleep: @escaping @MainActor (Duration) async -> Void = { try? await Task.sleep(for: $0) },
         dittoLoopSleep: @escaping @MainActor (Duration) async -> Void = { try? await Task.sleep(for: $0) },
         dittoSeed: @escaping () -> UInt64 = { UInt64.random(in: .min ... .max) },
         isFrontmost: (@MainActor () -> Bool)? = nil,
         shell: (any PlazaWindowShell)? = nil,
         chatInput: (any PlazaChatInputHost)? = nil,
         icons: (any PlazaIconSource)? = nil,
         pokemonName: @escaping (Int) async -> String? = { await PlazaChip.koreanName(dex: $0) },
         chipClock: PlazaAnimationClock = PlazaAnimationClock(interval: 1.0 / 30),
         reduceMotion: @escaping () -> Bool = { PlatformPlaza.reduceMotion() },
         tableText: (any PlazaTextEngine)? = nil) {
        self.chipClock = chipClock
        self.reduceMotion = reduceMotion
        self.tableText = tableText
        self.pokemonName = pokemonName
        self.iconSource = icons ?? PlatformPlaza.iconSource()
        self.shell = shell ?? PlatformPlaza.makeShell()
        self.chatInput = chatInput ?? PlatformPlaza.makeChatInput()
        self.frontmostOverride = isFrontmost
        self.focusTickSleep = focusTickSleep
        self.soakSleep = soakSleep
        self.dittoLoopSleep = dittoLoopSleep
        self.dittoSeed = dittoSeed
        self.spriteRetrySleep = spriteRetrySleep
        self.renderCheckSleep = renderCheckSleep
        self.session = session
        self.feed = feed
        self.bannerSleep = bannerSleep
        self.groupPhotoSleep = groupPhotoSleep
        self.profileTimeout = profileTimeout
        self.clock = clock
        self.photoWriter = photoWriter
        self.greetingKind = greetingKind
        self.preferences = preferences
        self.loader = loader
        self.nickname = nickname
        self.memberID = memberID
        self.subject = subject
        self.myRosterEntry = myRosterEntry
        self.teamName = teamName
        self.nameColor = nameColor
        self.schedule = schedule
        self.chooseNameColor = chooseNameColor
        self.evolutionStage = evolutionStage
        self.pokemonTypes = pokemonTypes
        self.throwItem = throwItem
        self.uptime = uptime
        self.grantItem = grantItem
        self.pray = pray
        self.prayerCount = prayerCount
        self.prayerHatchUsedToday = prayerHatchUsedToday
        self.shell.events = self
        // 다시 켜도 주운 것으로 아는 아이템을 기억하고 팀원에게 전한다.
        takenItemSlots = keptSlots(Set(preferences.takenItemSlots))
        session?.updateTakenItemSlot(takenItemSlots.max())
        iceBreak = PlazaIce.accepted(preferences.iceBreak, now: clock(), ponds: Self.icePonds)
        session?.updateIceBreak(iceBreak)
        campfireSwitch = PlazaCampfire.accepted(preferences.campfire, now: clock())
        session?.updateCampfire(campfireSwitch)
        activity = (preferences.activity ?? PlazaActivity(day: "")).rolled(to: PlazaActivity.dayKey(clock()))
        treeDays = preferences.tree ?? PlazaTreeDays()
        session?.updateActivity(activity)
        restoreFocus()
        _ = hud   // the pills follow the overlay model from now on
        hud.onAction = { [weak self] id, hit in self?.panelClicked(id, hit) }
        drawPanel.onNeedsRoom = { [weak self] in self?.makeRoomForDrawBoard() }
        drawPanel.onStroke = { [weak self] points, color, width in self?.drewStroke(points, color: color, width: width) }
        drawPanel.onStrokeEnd = { [weak self] in self?.endedStroke() }
        drawPanel.onClear = { [weak self] in self?.clearedCanvas() }
        drawPanel.onFill = { [weak self] in self?.filledCanvas() }
        drawBoardObserver = PlazaChangeObserver(track: { [drawModel] in _ = drawModel.board },
                                                changed: { [weak self] in if self?.drawModel.board == nil { self?.giveBackDrawRoom() } })
        minimapPanel.update(date: clock())   // the map is lit for the right minute from its first drawing
        self.chatInput.onSubmit = { [weak self] in self?.submitChat($0) ?? true }
        self.chatInput.onClose = { [weak self] in
            guard let self else { return }
            self.quiz.keptLine = false
            self.shell.setChatLogAboveInput(false)
            self.tableChatFieldChanged()
            refreshHint()
            self.shell.focusScene()
        }
    }

    /// 창이 없으면 만들고, 앱을 앞으로 가져와 창을 앞에 둔다. 이미 열려 있으면 앞으로만.
    func show() {
        if !isWindowOpen {
            prepareScene()
            guard let scene else { return }
            shell.open(stage: scene.stage, title: title, overlays: overlayBindings)
            isPresenting = true
            renderLoop = shell.renderLoop
            isWindowOpen = true
            startRenderWatchdog()
            applyBackground()
            Task { await refreshCharacter() }
        }
        shell.bringToFront()
    }

    /// What the shell's overlay views read and call. The actions hold the controller weakly.
    var overlayBindings: PlazaOverlayBindings {
        PlazaOverlayBindings(rosterModel: rosterModel, overlayModel: overlayModel, chatLog: chatLog, hud: hud, chatInput: chatInput)
    }

    /// 창 제목. 팀 이름이 바뀌면 `refreshTitle`로 다시 붙인다.
    var title: String { L(.ko).plazaWindowTitle(teamName: teamName()) }

    func refreshTitle() {
        shell.setTitle(title)
    }

    /// 창 없이 장면만 만든다. 창이 열려 있을 때만 불러야 한다(`show()`뿐): 여기서 메타몽 준비를 알리면 이 Mac이 호스트 후보가 된다.
    func prepareScene() {
        guard scene == nil else { return }
        let image = mapImage
        let s = PlazaScene(map: map, mapImage: image,
                           start: preferences.lastTile(validIn: map),
                           zoom: preferences.zoom, nickname: nickname(),
                           tallGrass: Self.tallGrassArt(), pondVisuals: Self.cachedHasTileSheet,
                           iceArt: Self.iceArt())
        s.now = clock   // 낮밤·날씨도 컨트롤러와 같은 시계를 쓴다
        applyThrowItems(to: s)
        for m in session?.members.values.map({ $0 }) ?? [] { learnIceBreak(m.iceBreak) }
        s.setIceBreak(iceBreak)
        s.onIceLanding = { [weak self] in self?.learnIceBreak($0, hit: $1) }
        s.onIceChange = { [weak self] in self?.refreshHint() }
        if let focus { s.sit(at: .init(tile: focus.seat, facing: focusFacing)) }
        s.setNameColor(PlazaNameColor.color(forMemberID: memberID(), chosen: nameColor()))
        nameColorModel.current = PlazaNameColor.hex(forMemberID: memberID(), chosen: nameColor())
        nameColorModel.isOpen = false
        s.canWalk = subject().speciesID != nil
        s.myEvolutionStage = evolutionStage()
        s.myBodySize = myBodySize   // 닫힌 동안 바뀐 크기는 열 때 다시 잰다
        s.onDivingChange = { [weak self] in self?.session?.updateDiving($0); self?.refreshHint() }
        s.onZoomChange = { [weak self, preferences] in
            preferences.zoom = $0
            self?.refreshMinimap()
        }
        s.onCloseRequest = { [weak self] in self?.shell.requestClose() }
        s.onEmoteKey = { [weak self] in self?.handleEmoteKey($0) }
        s.onInteractKey = { [weak self] in self?.handleInteractKey() }
        s.dropsEscapeAndSpace = { [weak self] in self?.dropsEscapeAndSpace ?? false }
        s.onPhotoKey = { [weak self] in self?.handlePhotoKey() }
        s.onPhotoModeChange = { [weak self] in self?.photoModeChanged($0) }
        s.onJumpKey = { [weak self] in self?.handleJumpKey() }
        s.onPrayKey = { [weak self] in self?.handlePrayKey() }
        s.onGreetKey = { [weak self] in
            if let self, let id = self.faceNearbyMember() { self.greet(id) }
        }
        s.onTackleKey = { [weak self] in
            guard let self, !self.isFocusing else { return }
            if self.pullUnder() { return }
            if self.scene?.isDiving == true { return }   // a diver cannot tackle: nothing to pull means nothing happens, not even a turn
            // The tree before a teammate: facing it hits it even with someone beside, but not through someone standing on the faced tile.
            if !self.teammateOnFacedTile(), self.hitTree() { return }
            if let id = self.faceNearbyMember(in: self.scene?.interactionTiles) { self.tackle(id) }
        }
        s.onSnowballKey = { [weak self] in self?.handleSnowballKey() }
        s.onDragKey = { [weak self] in
            guard let self, !self.isFocusing else { return }
            if let id = self.faceNearbyMember() { self.drag(id) }
        }
        s.onGroupPhotoKey = { [weak self] in self?.handleGroupPhotoKey() }
        s.onGameKey = { [weak self] in self?.handleGameKey($0) }
        s.onFireworkKey = { [weak self] in self?.handleFireworkKey() }
        s.onDanceRound = { [weak self] in
            self?.session?.sendEmote(.dance, target: nil, danceStyle: $0, danceSince: self?.scene?.danceStartedAt)
            self?.danceAlong(with: nil, style: $0)
        }
        s.danceLeaderStyle = { [weak self] in self?.danceLeader().flatMap { self?.scene?.danceStyle(memberID: $0) } }
        s.isFocusing = { [weak self] in self?.isFocusing ?? false }
        s.onItemPickup = { [weak self] in self?.pickUp($0) }
        s.onItemChange = { [weak self] _ in self?.refreshMinimap() }
        s.onFrameClockStall = { [weak self] in self?.logState($0 ? "frame clock stalled" : "frame clock resumed") }
        s.pickedItemSlots = takenItemSlots
        s.onChatKey = { [weak self] in self?.openChat() }
        s.onInteractionTargetChange = { [weak self] _ in self?.refreshHint() }
        s.onFollowChange = { [weak self] _ in self?.refreshHint() }
        // 일정을 먼저 넣어야 낮밤·날씨·모닥불빛이 기본값으로 한 번 그려졌다가 다시 만들어지지 않는다.
        scene = s
        s.seasonLook = { [map] in Self.seasonLook(for: map, season: $0) }
        s.onSeasonChange = { [weak self] in self?.seasonChanged($0) }
        applySchedule()
        s.refreshSnowDay()
        seasonChanged(s.shownSeason)
        s.setBackgroundHidden(preferences.isBackgroundHidden)
        backgroundModel.isHidden = preferences.isBackgroundHidden
        shortcutModel.isFolded = preferences.areShortcutsFolded
        backgroundModel.isUIHidden = preferences.isUIHidden
        if preferences.isUIHidden { applyHiddenPanels() }   // the window opens shown: only a remembered hide needs telling
        s.onOverlayKey = { [weak self] in self?.handleOverlayKey($0) }
        s.onWalkKey = { [weak self] in self?.standUp() }
        if let feed {
            unreadGeneration += 1
            observeUnread(feed: feed, generation: unreadGeneration)
        }
        if let session {
            sendPosition(inPlaza: true, scene: s)
            s.onLocalPositionChange = { [weak self] _, _, _ in
                guard let self, !(self.flagPlay != nil && self.teamFlagGame == nil), let scene = self.scene else { return }   // a solo flag game sends nothing; a team game sends my seat
                self.sendPosition(inPlaza: true, scene: scene)
                self.refreshMinimap()
                self.refreshHint()
            }
            membersGeneration += 1
            observeMembers(session: session, generation: membersGeneration)
        }
        refreshRoster()
        refreshMinimap()
        s.refreshInteractionTarget()
        refreshCampfire()
        startFocusTick()
        // 내가 가장 작은 ID로 막 열었다면 첫 틱에 호스트가 된다. 옛 호스트는 내 준비 소식을 보는 즉시 물러나 그 전에 소식을
        // 거둘 수 있으므로, 알리는 쪽을 지금 한 번 받아 그린다. 호스트 두뇌는 보이는 모습에서 이어 간다(명세 §5.6).
        showReceivedDitto(smallestReceivedDitto())
        session?.updateDitto(ready: true, state: nil)
        startDittoLoop()
        game.returned(now: clock())
        startGameLoop()
        advanceGame()
    }

    /// 내 말풍선은 바로 띄운다. ♥, ㅋㅋ, 🎉는 바라보거나 바로 옆에 있는 팀원을 표적으로 보내고, !, ?는 표적 없이 보낸다.
    private func handleEmoteKey(_ kind: TeamEmoteKind) {
        guard let scene else { return }
        let now = clock()
        if let last = lastEmoteAt, now.timeIntervalSince(last) < Self.emoteInterval { return }
        lastEmoteAt = now
        scene.stopDance(memberID: nil)
        scene.showEmote(memberID: nil, kind: kind)
        var target = kind.notifiesTarget
            ? PlazaTargeting.member(me: scene.myBody, facing: scene.walker.facing, members: scene.bodies(targetTiles)) : nil
        if target == PlazaDitto.sceneKey { target = nil }   // 복사본에게 보낸 마음은 진짜 팀원에게 가지 않는다
        session?.sendEmote(kind, target: target)
    }

    /// 내가 알일 때만 기도한다. 누를 때마다 한 번씩 세고 내 화면에 바로 보이며, 팀원에게 보내는 것만 연타를 제한한다.
    private func handlePrayKey() {
        guard let scene, subject().speciesID == nil else { return }
        pray()
        scene.playPray(memberID: nil)
        let now = clock()
        prayedHintUntil = now.addingTimeInterval(Self.prayedHintDuration)
        refreshHint()
        if let last = lastPraySentAt, now.timeIntervalSince(last) < Self.emoteInterval { return }
        lastPraySentAt = now
        session?.sendEmote(.pray, target: nil)
    }

    /// 기도 횟수 안내의 시간이 다 됐으면 평소 안내로 돌아간다. 1초 틱이 부른다(테스트는 직접 부른다).
    func endPrayedHintIfDue() {
        guard let until = prayedHintUntil, clock() >= until else { return }
        prayedHintUntil = nil
        refreshHint()
    }

    private func openChat() {
        guard let scene else { return }
        raceScene?.releaseAllKeys()   // the field takes the keyboard: no key-up of a held arrow will come
        scene.clearInput()
        chatInput.open()
        refreshHint()
        shell.setChatLogAboveInput(true)
        shell.focusChatInput()
        tableChatFieldChanged()
    }

    /// A click (or VoiceOver's press) on a panel: what the SwiftUI buttons of the HUD controls did.
    private func panelClicked(_ id: PlazaPanelID, _ hit: PlazaPanelHit) {
        switch (id, hit.action) {
        case (.menu, "choose"):
            guard let i = hit.index else { break }
            switch overlayModel.content {
            case .memberMenu(let menu): if menu.actions.indices.contains(i) { chooseMenu(menu.actions[i], memberID: menu.memberID) }
            case .campfireMenu: chooseCampfire(index: i)
            case .gameMenu: chooseGame(index: i)
            default: break
            }
        case (.menu, "cancel"): closeOverlay()   // a click outside the menu (the old tap-outside area)
        case (.roster, "select"):   // a teammate's slot walks to them; my slot and the plate take the click and do nothing
            if let entry = rosterPanel.entry(forHit: hit) { walkToMember(entry.id) }
        case (.roster, "previous"): turnRosterPage(by: -1)
        case (.roster, "next"): turnRosterPage(by: 1)
        case (.board, "react"):   // the other board clicks ("board": the plate, my own reaction) are taken and do nothing
            if let r = boardPanel?.reaction(forHit: hit) { session?.react(to: r.eventID, kind: r.kind) }
        case (.drawBoard, _): drawPanel.clicked(hit)
        case (.berryTable, "bell"): ringBerryBell()   // VoiceOver's press; the mouse press rings at `onBell`
        case (.berryTable, "chat"), (.chipTable, "chat"), (.auctionTable, "chat"): openChat()   // the badge of the lines that had no bubble
        case (.chipTable, "take"): chooseChipKey(take: true)   // the buttons act whatever the field and the grace
        case (.chipTable, "pass"): chooseChipKey(take: false)
        case (.auctionTable, "card"): if let n = hit.index { auctionCardClicked(n) }   // acts whatever the field
        case (.gameCard, _): gameAction(hit.action)   // the plate's own clicks ("card") are taken and do nothing
        case (.chatLog, "toggle"): toggleChatLog()   // the log's own clicks ("log") are taken and do nothing
        case (.shortcuts, "toggle"): toggleShortcuts()
        case (.backgroundToggle, "toggle"): cycleDisplayMode()
        case (.nameColorPicker, "toggle"): toggleNameColorPicker()
        case (.nameColorPicker, "choose"):
            if let i = hit.index, PlazaNameColor.hexes.indices.contains(i) { pickNameColor(PlazaNameColor.hexes[i]) }
        default: break
        }
    }

    /// 이름 색 팔레트를 펼치거나 접는다. 누른 뒤에도 키는 장면이 받는다.
    func toggleNameColorPicker() {
        nameColorModel.isOpen.toggle()
        shell.focusScene()
    }

    /// 고른 색을 저장하고 내 이름표에 바로 칠한 뒤 팔레트를 접는다. 팀원에게는 세션이 다음 위치 소식으로 보낸다.
    func pickNameColor(_ hex: UInt32) {
        chooseNameColor(hex)
        nameColorModel.current = PlazaNameColor.hex(forMemberID: memberID(), chosen: hex)
        nameColorModel.isOpen = false
        scene?.setNameColor(PlazaNameColor.color(forMemberID: memberID(), chosen: hex))
        redrawCopiesOfMe()
        refreshMinimap()
        shell.focusScene()
    }

    /// 테스트용 읽기 전용 값.
    var isNameColorPickerOpen: Bool { nameColorModel.isOpen }
    var shownNameColor: UInt32 { nameColorModel.current }

    /// 지도와 바탕을 숨기거나 되살린다. 창도 투명하게 바꿔 뒤의 작업 화면이 비치게 한다. 왼쪽 위 단추는 `cycleDisplayMode`를 부르고, 이건 배경만 바꾸는 테스트가 쓴다.
    func toggleBackground() {
        preferences.isBackgroundHidden.toggle()
        applyBackground()
        shell.focusScene()
    }

    /// 왼쪽 위 단추를 한 번 누른다: 모두 표시 → UI 숨기기 → 배경 숨기기 → UI·배경 숨김 → 모두 표시. 누른 뒤에도 키는 장면이 받는다.
    func cycleDisplayMode() {
        // 모드 번호: UI 숨김이 1, 배경 숨김이 2. 0, 1, 2, 3 순으로 돈다.
        let mode = ((preferences.isUIHidden ? 1 : 0) + (preferences.isBackgroundHidden ? 2 : 0) + 1) % 4
        let ui = mode & 1 != 0, background = mode & 2 != 0
        let backgroundChanged = background != preferences.isBackgroundHidden
        preferences.isUIHidden = ui
        backgroundModel.isUIHidden = ui
        applyHiddenPanels()
        if backgroundChanged {
            preferences.isBackgroundHidden = background
            applyBackground()
        }
        shell.focusScene()
    }

    /// 사진 모드는 단추까지 숨기고, 나가면 단추의 모드가 가리키는 상태로 돌아간다. 열린 이름 색 팔레트는 사진 모드처럼 그대로 둔다.
    private func applyHiddenPanels() {
        if overlayModel.isPhotoMode { giveBackDrawRoom() }   // the board is hidden: the log and the guide are as the user left them
        shell.setHiddenPanels(overlayModel.isPhotoMode ? PlazaPanelID.hiddenInPhotoMode : backgroundModel.isUIHidden ? PlazaPanelID.hiddenWithUI : [])
    }

    /// The drawing quiz's board is on screen and does not fit with the chat log and the shortcuts guide as they are (a small window): the log shows
    /// three lines and the guide is folded, for as long as the board shows. Nothing is saved: the preferences and the log's own fold are untouched,
    /// and `giveBackDrawRoom` puts both back as they were. Once made, the room stays made (nothing flips back on a later resize).
    private func makeRoomForDrawBoard() {
        guard !isDrawRoomMade, drawModel.board != nil, !overlayModel.isPhotoMode else { return }
        isDrawRoomMade = true
        chatLog.isReduced = true
        shortcutModel.isForcedFolded = true
    }

    private func giveBackDrawRoom() {
        guard isDrawRoomMade else { return }
        isDrawRoomMade = false
        chatLog.isReduced = false
        shortcutModel.isForcedFolded = false
    }

    /// 단축키 안내를 접거나 펼치고 기억한다.
    func toggleShortcuts() {
        preferences.areShortcutsFolded.toggle()
        shortcutModel.isFolded = preferences.areShortcutsFolded
        shell.focusScene()
    }

    /// 테스트용 읽기 전용 값.
    var areShortcutsFolded: Bool { shortcutModel.isFolded }
    /// What the guide shows now (folded by the saved choice or held folded for the drawing quiz's board).
    var showsShortcutsFolded: Bool { shortcutModel.showsFolded }
    /// How many lines the chat log shows now.
    var chatLogVisibleCount: Int { chatLog.visible.count }
    var isChatLogReduced: Bool { chatLog.isReduced }

    private func applyBackground() {
        let hidden = preferences.isBackgroundHidden
        backgroundModel.isHidden = hidden
        scene?.setBackgroundHidden(hidden)
        shell.setTransparent(hidden)
    }

    /// 테스트용 읽기 전용 값.
    var chatLogLines: [PlazaChatLog.Line] { chatLog.lines }
    var isBackgroundHidden: Bool { backgroundModel.isHidden }
    var isUIHidden: Bool { backgroundModel.isUIHidden }

    /// 내 말풍선은 바로 띄운다. 보낼 글이 없으면 true(입력창을 닫는다), 너무 빠르면 false(글을 남겨 둔다).
    private func submitChat(_ raw: String) -> Bool {
        guard let scene else { return true }
        // While I guess in the drawing quiz the line stays open: a field that closed after every guess sent the next guess's
        // letters to the plaza's keys (photo mode, the dance, the game menu). Enter on an empty line does not close it either.
        let guessing = isGuessing
        if guessing { quiz.keptLine = true }
        guard let text = TeamChat.prepared(raw) else { return !guessing }
        if game.blocksOwnLine(text) {   // the drawer may not give the word away
            showBanner(L(.ko).plazaDrawOwnWordBlocked)
            return false
        }
        let now = clock()
        let loud = chatInput.isLoud
        if let last = lastChatAt, now.timeIntervalSince(last) < Self.emoteInterval { return false }
        if loud, let last = lastLoudAt, now.timeIntervalSince(last) < Self.loudInterval {
            showBanner(L(.ko).plazaLoudTooSoon)
            return false
        }
        lastChatAt = now
        if loud { lastLoudAt = now }
        raceScene?.showChat(memberID: nil, text: text)   // a runner's line shows over its runner on the course
        scene.showChat(memberID: nil, text: text)   // 춤은 멈추지 않는다. 말풍선이 떠 있는 동안 ♪만 가려진다
        chatLog.append(time: now, name: nickname(), text: text, color: scene.nameColor, isLoud: loud)
        tableChatSpoke(text, by: memberID())
        session?.sendChat(text, loud: loud)
        if loud { showMegaphoneBanner(L(.ko).teamMegaphoneNotice(nickname: nickname(), text: text)) }
        guard guessing else { return true }
        chatInput.clear()
        return false
    }

    /// 떠 있는 동안 또 뛰지 않는다.
    private var lastJumpAt: Date?

    /// 나를 폴짝 뛰게 하고 팀원들에게 보낸다. 내려오기 전에는 다시 뛰지 않는다.
    private func handleJumpKey() {
        guard let scene else { return }
        let now = clock()
        if let last = lastJumpAt, now.timeIntervalSince(last) < PlazaActor.jumpDuration { return }
        lastJumpAt = now
        switch scene.pondAction(canMove: scene.canWalk && !isFocusing) {
        case .jump, .shoreJump:
            scene.stopDance(memberID: nil)
            scene.playJump(memberID: nil)
            session?.sendEmote(.jump, target: nil)
        case .plunge(let d):
            scene.plunge(d)
            session?.sendEmote(.jump, target: nil)
        case .dive:
            // 미니게임 중에는 잠수로 숨을 수 없다(잠수한 팀원은 맞지 않는다).
            if game.isPlaying { showBanner(L(.ko).plazaGameNoDive); break }
            scene.setDiving(true)
            session?.updateDiving(true)
        case .surface:
            scene.setDiving(false)
            session?.updateDiving(false)
        case .breakIce:
            breakIce(scene, now: now, leap: nil)
        case .leapOntoIce(let d):
            breakIce(scene, now: now, leap: d)
        }
        refreshHint()
    }

    /// 얼음을 깨는 점프: 보내고, 내 착지(0.36초 뒤)에서 깨짐을 배운다. `leap`이 있으면 물가에서 그 칸의 얼음으로 뛰어오른다.
    private func breakIce(_ scene: PlazaScene, now: Date, leap: PlazaDirection?) {
        guard let pond = scene.frozenPondAnchor else { return }
        let b = PlazaIceBreak(at: now.timeIntervalSince1970, pond: pond)
        scene.stopDance(memberID: nil)
        if let leap { scene.leapOntoIce(leap) } else { scene.playJump(memberID: nil) }
        session?.sendEmote(.jump, target: nil, iceBreak: b)
        pendingBreaks.append(b)
        scene.queueIceLanding(b, jumper: nil)
    }

    /// X와 C, B가 메뉴 없이 바로 할 팀원. 말풍선 키와 같이 바라보거나 바로 옆에 있는 팀원이고, 옆이면 그쪽으로 돌아선다.
    /// 옆에 팀원이 없으면 nil이라 아무것도 하지 않는다. C는 메타몽 모습도 고르도록 `tiles`에 `interactionTiles`를 준다.
    private func faceNearbyMember(in tiles: [String: TilePoint]? = nil) -> String? {
        guard let scene else { return nil }
        let me = scene.walker.tile
        let tiles = tiles ?? targetTiles
        guard let id = PlazaTargeting.member(me: scene.myBody, facing: scene.walker.facing, members: scene.bodies(tiles)),
              let tile = tiles[id] else { return nil }
        scene.face(PlazaTargeting.turn(from: me, to: tile, facing: scene.walker.facing))
        return id
    }

    /// 말을 걸 수 있는 팀원의 칸. 메타몽은 팀원 흉내를 내는 동안에만 들어간다.
    private var targetTiles: [String: TilePoint] { scene?.targetTiles ?? [:] }

    /// 안내 문구에 쓰는 이름. 복사본은 따라 한 팀원의 이름이라 진짜와 같은 문구가 나온다. 메타몽 모습이면 메타몽.
    private func hintName(of id: String) -> String? {
        guard id == PlazaDitto.sceneKey else {
            // A member drawn as someone else is named as that someone.
            if let copied = shownMimics[id] { return realLook(of: copied)?.name }
            return members[id]?.nickname
        }
        guard let copied = shownDitto?.decoyOf else { return L(.ko).plazaDittoName }
        return copied == memberID() ? nickname() : members[copied]?.nickname
    }

    /// 런타임이 부른다. 창이 닫혀 있으면(장면이 없으면) 아무것도 안 한다. 기도는 알만 하므로, 알이 아닌 팀원이나
    /// 광장에 없는 팀원이 보낸 것은 버린다(정직한 앱은 보내지 않는다).
    func showPray(memberID: String) {
        guard let member = members[memberID], member.inPlaza, member.character.speciesID == nil else { return }
        scene?.playPray(memberID: memberID)
    }

    /// 런타임이 부른다. 창이 닫혀 있으면(장면이 없으면) 아무것도 안 한다.
    func showJump(memberID: String, iceBreak b: PlazaIceBreak? = nil) {
        scene?.playJump(memberID: memberID)
        startleMe(by: memberID)
        guard let b = PlazaIce.accepted(b, now: clock(), ponds: Self.icePonds) else { return }
        if let scene { scene.queueIceLanding(b, jumper: memberID) } else { learnIceBreak(b) }
    }

    /// 받았거나 내가 깬 얼음 깨짐을 배운다. 걸러서 합친 값이 달라질 때만 저장하고 알리고 장면에 넣는다.
    private func learnIceBreak(_ received: PlazaIceBreak?, hit: TilePoint? = nil) {
        let isMine = received.flatMap { pendingBreaks.firstIndex(of: $0) }.map { pendingBreaks.remove(at: $0) } != nil
        guard let b = PlazaIce.accepted(received, now: clock(), ponds: Self.icePonds) else { return }
        let merged = PlazaIce.merged(iceBreak, b, ponds: Self.icePonds)
        guard merged != iceBreak else { return }
        iceBreak = merged
        preferences.iceBreak = merged
        session?.updateIceBreak(merged)
        scene?.setIceBreak(merged, hit: hit)
        if isMine { record(.iceBreak) }
    }

    /// 오늘 한 일에 하나를 더한다. 날짜가 바뀌었으면 0에서 다시 시작하고, 바로 저장하고 팀원에게 알린다.
    private func record(_ kind: PlazaActivity.Kind) {
        var next = activity.rolled(to: PlazaActivity.dayKey(clock()))
        next.record(kind)
        commitActivity(next, save: true)
    }

    private func commitActivity(_ next: PlazaActivity, save: Bool) {
        activity = next
        if save { preferences.activity = next }
        session?.updateActivity(next)
    }

    /// 1초 틱마다: 날짜가 바뀌었으면 넘기고, 자리비움이 아니면 1초를 더한다. 시간은 1분마다 저장한다(세는 것은 바로 저장한다).
    private func tickActivity() {
        var next = activity.rolled(to: PlazaActivity.dayKey(clock()))
        if session?.isIdle != true { next.addSeconds(1) }
        guard next != activity else { return }
        commitActivity(next, save: !next.countsMatch(activity) || next.seconds % 60 == 0)
    }

    private var lastStartledAt: Date?

    /// 풀숲에서 뛴 팀원이 내 바로 옆이면 그쪽으로 돌아서 "!"와 함께 펄쩍 뛰고 팀원들에게 보낸다. 사진 모드에서는 놀라지 않는다.
    /// 풀숲 옆에는 물도 모닥불 자리도 없어서 헤엄치거나 집중하는 중에는 이 조건이 맞지 않는다.
    private func startleMe(by id: String) {
        guard let scene, let from = scene.memberTiles[id], !isPhotoMode,
              PlazaStartle.startles(jumper: from, victim: scene.walker.tile, isGrass: scene.isGrass) else { return }
        let now = clock()
        if let last = lastStartledAt, now.timeIntervalSince(last) < PlazaStartle.cooldown { return }
        lastStartledAt = now
        lastJumpAt = now
        scene.face(PlazaPathfinder.direction(from: scene.walker.tile, to: from))
        scene.stopDance(memberID: nil)
        scene.playJump(memberID: nil)
        scene.showEmote(memberID: nil, kind: .exclaim)
        session?.sendEmote(.jump, target: nil)
        session?.sendEmote(.exclaim, target: nil)
    }

    /// 풀숲에 숨은 내가 Z로 놀래킬 수 있을 때의 안내. 옆에 놀랄 팀원이 없으면 숨었다는 것과 방법만 알린다. 숨지 않았으면 nil.
    private func startleHint() -> (text: String, hasTarget: Bool)? {
        guard let scene, scene.isGrass(scene.walker.tile) else { return nil }
        let ids = PlazaStartle.targets(me: scene.walker.tile, members: scene.memberTiles, isGrass: scene.isGrass)
        if ids.isEmpty { return (L(.ko).plazaHiddenHint, false) }
        if ids.count == 1, let name = hintName(of: ids[0]) { return (L(.ko).plazaStartleHint(nickname: name), true) }
        return (L(.ko).plazaStartleManyHint, true)
    }

    /// 직전에 쏜 불꽃 종류. 같은 종류가 연달아 나오지 않게 기억한다.
    private var lastFireworkStyle: String?

    /// 무작위 종류로 한 발을 쏘고 팀원들에게 보낸다. 쏜 지 0.5초가 안 지났으면 장면이 거절해 아무에게도 보내지 않는다.
    private func handleFireworkKey() {
        var rng = SystemRandomNumberGenerator()
        let style = PlazaFireworks.next(after: lastFireworkStyle, using: &rng)
        guard scene?.playFirework(memberID: nil, style: style.id) == true else { return }
        record(.firework)
        scene?.stopDance(memberID: nil)
        lastFireworkStyle = style.id
        session?.sendEmote(.firework, target: nil, fireworkStyle: style.id)
    }

    private var hasOpenedFortuneToday: Bool { preferences.fortuneDay == PlazaActivity.dayKey(clock()) }

    /// 가판대에서 오늘의 포춘쿠키를 깬다. 하루에 한 번만 깨고 팀원에게 보이며, 같은 날 다시 오면 내 화면에 쪽지만 다시 펴진다.
    private func openFortune() {
        guard scene?.shownFortune(memberID: nil) == nil else { return }   // 깨는 중이나 쪽지가 떠 있는 동안 다시 누르면 그대로 둔다
        let day = PlazaActivity.dayKey(clock())
        let draw = PlazaFortune.draw(day: day, memberID: memberID())
        let isFirst = preferences.fortuneDay != day
        guard scene?.showFortune(memberID: nil, draw: draw, reveal: isFirst) == true, isFirst else { return }
        preferences.fortuneDay = day
        scene?.stopDance(memberID: nil)
        session?.sendEmote(.fortune, target: nil, fortune: draw)
        refreshHint()   // 안내가 "다시 보기"로 바뀐다
    }

    /// 런타임이 부른다. 팀원이 포춘쿠키를 깼다. 창이 닫혀 있으면 아무것도 안 한다.
    func showFortune(memberID: String, draw: PlazaFortuneDraw) {
        scene?.showFortune(memberID: memberID, draw: draw, reveal: true)
    }

    /// 런타임이 부른다. 팀원이 불꽃을 쐈다. 창이 닫혀 있으면 아무것도 안 한다.
    func showFirework(memberID: String, style: String?) {
        scene?.playFirework(memberID: memberID, style: style)
    }

    /// 런타임이 부른다. 팀원이 다른 동작(말풍선, 점프 같은)을 해 그 팀원의 춤을 멈춘다. 한마디는 춤을 멈추지 않아 이걸 부르지 않는다. 창이 닫혀 있으면 아무것도 안 한다.
    func stopDance(memberID: String) {
        scene?.stopDance(memberID: memberID)
    }

    /// 런타임이 부른다. 팀원이 춤 한 판을 춘다. 집중 중인 팀원은 앉아 있으니 추지 않는다. 창이 닫혀 있으면 아무것도 안 한다.
    /// `since`는 그 팀원이 춤을 시작한 시각이다. 안 보내는 이전 버전이면 내 화면에서 그 춤이 시작된 때로 친다.
    func showDance(memberID: String, style: String?, since: Date? = nil) {
        guard focusRemaining(of: memberID) == nil else { return }
        danceSince = danceSince.filter { scene?.memberTiles[$0.key] != nil }   // 떠난 팀원의 값이 쌓이지 않게 한다
        if let since {
            danceSince[memberID] = since
        } else if danceSince[memberID] == nil || scene?.isDancing(memberID: memberID) != true {
            danceSince[memberID] = clock()
        }
        scene?.playDance(memberID: memberID, style: style)
        // 팀원의 춤이 내 화면에서 아직 안 시작됐어도(걸음을 마치는 중, 창이 가려져 장면이 멈춤) 메타몽 쪽은 자리로 정한다.
        danceAlong(with: memberID, style: style)
        // 내가 따라 추는 팀원의 새 판이면 나도 같은 춤으로 새 판을 시작한다.
        if danceLeader(alsoDancing: memberID) == memberID { scene?.followDance(PlazaDance.Style.style(id: style)) }
    }

    /// 내가 따라 출 팀원(`PlazaDance.leader`). 내 화면에서 춤추는 팀원과, 방금 춤 소식을 보낸 `extra`(걸음을 마치는 중이라 아직
    /// 안 추고 있을 수 있다)를 춤추는 팀원으로 본다. 메타몽은 팀원이 아니라 들어가지 않는다.
    private func danceLeader(alsoDancing extra: String? = nil) -> String? {
        guard let scene else { return nil }
        var dancers: [String: (tile: TilePoint, since: Date)] = [:]
        for (id, tile) in scene.memberTiles where id == extra || scene.isDancing(memberID: id) {
            if let since = danceSince[id] { dancers[id] = (tile, since) }
        }
        // 내 시각은 장면이 새 판마다 이걸 묻기 전에 정해 둔다(판이 끝나 이어 출 때는 그 순간 내가 안 추는 중이다). 춤을 멈춘 뒤의
        // 지난 값은 남의 판 소식에만 쓰이고, 그때는 내가 안 추니 따라 추지도 않는다.
        return PlazaDance.leader(me: memberID(), since: scene.danceStartedAt, at: scene.walker.tile, dancers: dancers)
    }

    /// 팀원이 춤을 시작한 시각(`showDance`). 춤을 멈춘 팀원의 값은 남아 있어도 춤추는 팀원만 보므로 쓰이지 않는다.
    private var danceSince: [String: Date] = [:]

    /// 메타몽 둘레 세 칸 안에서 누가(nil이면 나) 춤 한 판을 시작했으면 메타몽도 같은 춤을 같은 박자에 춘다. 메타몽 모습이든
    /// 복사본이든 같다. 춤 소식은 판마다 오므로 판마다 다시 추고, 소식이 끊기면 팀원 춤처럼 한 판과 여유 뒤에 멈춘다.
    /// 호스트는 그동안 메타몽을 세워 둔다(달아나는 중이면 그대로 간다). 창이 가려져 내 장면이 그리지 않아도 다른 Mac에서는
    /// 춤추고 있으므로, 세워 두기는 그리기와 따로 자리만으로 정한다.
    private func danceAlong(with dancer: String?, style: String?) {
        guard let scene, let ditto = scene.dittoTile else { return }
        let tile: TilePoint? = if let dancer { scene.memberTiles[dancer] } else { scene.walker.tile }
        guard let tile, PlazaDitto.dancesAlong(ditto: ditto, dancer: tile) else { return }
        scene.playDance(memberID: PlazaDitto.sceneKey, style: style)
        dittoBrain?.hold(until: clock().addingTimeInterval(PlazaDitto.danceHold))
    }

    /// 사진 모드 밖이면 연다. 안이면 찍는다.
    private func handlePhotoKey() {
        if scene?.isPhotoMode == true { takePhoto() } else { scene?.enterPhotoMode() }
    }

    var isPhotoMode: Bool { scene?.isPhotoMode ?? false }
    var overlayIsPhotoMode: Bool { overlayModel.isPhotoMode }

    /// 사진 모드를 열고 닫을 때: 틀을 그리고 HUD를 숨기거나 되살린다.
    private func photoModeChanged(_ on: Bool) {
        overlayModel.isPhotoMode = on
        if on { drawPanel.cancelStroke() }
        applyHiddenPanels()
        refreshHint()
        refreshCountdown()
        refreshMinimap()   // 나가면 지도의 보이는 영역도 따라가기 화면으로 돌아와야 한다(1초 뒤 틱을 기다리지 않는다)
    }

    /// 보이는 장면(사진 모드면 틀 안)을 사진으로 합성해 클립보드에 PNG로 넣고 번쩍인다. 합성이나 인코딩이 실패하면 클립보드를 그대로 두고 번쩍이지 않는다.
    /// 클립보드에 넣었으면 true.
    @discardableResult
    private func takePhoto() -> Bool {
        guard let scene, let input = scene.photoInput(), let png = PlazaPhotoRenderer.pngData(for: input), photoWriter(png) else { return false }
        scene.playShutterFlash()
        showBanner(L(.ko).plazaPhotoCopied)
        return true
    }

    /// 주운 것으로 아는 칸을 더한다. 새로 알게 됐으면 저장하고, 장면에 바로 넘기고, 가장 최근 칸을 presence로 전한다.
    private func learnTaken<S: Sequence>(_ slots: S) where S.Element == Int {
        let kept = keptSlots(takenItemSlots.union(slots))
        guard kept != takenItemSlots else { return }
        takenItemSlots = kept
        preferences.takenItemSlots = kept.sorted()
        scene?.pickedItemSlots = kept
        session?.updateTakenItemSlot(kept.max())
    }

    /// 내 시계로 지금 칸까지 몇 칸과, 시계가 조금 앞선 팀원이 먼저 넘어간 다음 칸 하나만 남긴다. 시계가 크게 틀린 팀원이
    /// 알려 온 먼 칸은 버린다. 가장 큰 칸을 기준으로 자르면 그런 칸이 방금 주운 지금 칸을 밀어내, 아이템이 사라지지 않고
    /// 서 있는 동안 화면마다 다시 주워진다. 그 칸이 내 presence로 모두에게 퍼지고 저장돼 재시작해도 남는다.
    private func keptSlots(_ slots: Set<Int>) -> Set<Int> {
        let now = PlazaItems.slot(at: clock())
        return slots.filter { (now - Self.keptTakenSlots + 1)...(now + 1) ~= $0 }
    }

    /// 내가 아이템 칸에 섰다. 가방에 넣고, 팀원들에게 알리고, 반짝이며 배너를 띄운다. 주운 칸을 장면에 바로 넘겨,
    /// 장면은 다음 화면부터 그 아이템을 없애고 다시 부르지 않는다.
    private func pickUp(_ spawn: PlazaItems.Spawn) {
        learnTaken([spawn.slot])
        grantItem(spawn.kind)
        record(.pickup)
        session?.sendEmote(.pickup, target: nil, itemSlot: spawn.slot)
        scene?.playSparkle(memberID: nil)
        showBanner(L(.ko).plazaPickedUp(spawn.kind))
    }

    /// 런타임이 부른다. 팀원이 아이템을 주웠다. 창이 닫혀 있어도 기억하고, 그 아이템이 떠 있었으면 배너로 알린다.
    func showPickup(from memberID: String, slot: Int) {
        let wasShown = scene?.shownItem?.slot == slot ? scene?.shownItem : nil
        learnTaken([slot])
        guard let spawn = wasShown else { return }
        let name = session?.members[memberID]?.nickname ?? ""
        scene?.playSparkle(memberID: memberID)
        showBanner(L(.ko).plazaMemberPickedUp(nickname: name.isEmpty ? L(.ko).plazaGroupPhotoSomeone : name, kind: spawn.kind))
    }

    /// 테스트용 읽기 전용 값.
    var minimapItem: TilePoint? { minimap.item }

    static let groupPhotoSeconds = 5
    /// 끝난 뒤 이만큼은 G가 새 단체 사진을 시작하지 않는다. 함께 찍으려고 늦게 누른 G가 모두에게 새 카운트다운을 띄우지 않게 한다.
    static let groupPhotoCooldown: TimeInterval = 2
    private var groupPhotoEndedAt: Date?

    /// 진행 중인 단체 사진. 시작한 팀원(나면 nil), 남은 초. 함께 찍는지는 사진 모드인지로 정한다.
    private var groupPhoto: (starter: String?, left: Int, task: Task<Void, Never>)?

    /// G. 사진 모드가 아니면 먼저 들어간다. 진행 중인 단체 사진이 있으면 들어간 것이 곧 함께 찍는 것이라 더 하지 않고(팀원에게 다시 보내지 않는다), 아니면 시작해 팀원들에게 알린다.
    private func handleGroupPhotoKey() {
        guard raceScene == nil else { return }   // the plaza under a race is frozen and unseen
        if !isPhotoMode { scene?.enterPhotoMode() }
        if groupPhoto != nil { return }
        if let ended = groupPhotoEndedAt, clock().timeIntervalSince(ended) < Self.groupPhotoCooldown { return }
        session?.sendEmote(.groupPhoto, target: nil)
        startGroupPhoto(starter: nil)
    }

    /// 런타임이 부른다. 팀원이 단체 사진을 시작했다. 이미 진행 중이면 그대로 둔다. 창이 닫혀 있으면 아무것도 안 한다.
    func showGroupPhoto(from memberID: String) {
        guard scene != nil, groupPhoto == nil, raceScene == nil else { return }
        // 막 연결된 팀원은 이름이 담긴 presence가 오기 전이라 이름이 빌 수 있다.
        let name = session?.members[memberID]?.nickname ?? ""
        startGroupPhoto(starter: name.isEmpty ? L(.ko).plazaGroupPhotoSomeone : name)
    }

    /// 5초를 세고 0에 모두의 화면이 번쩍인다. 사진 모드에서 앞에 있는 사람은 기념사진처럼 클립보드에도 넣는다.
    private func startGroupPhoto(starter: String?) {
        let task = Task { [weak self] in
            for _ in 0..<Self.groupPhotoSeconds {
                await self?.groupPhotoSleep(.seconds(1))
                guard !Task.isCancelled, let self, self.groupPhoto != nil else { return }
                self.groupPhoto?.left -= 1
                if self.groupPhoto?.left ?? 0 > 0 { self.refreshCountdown() }
            }
            self?.finishGroupPhoto()
        }
        groupPhoto = (starter, Self.groupPhotoSeconds, task)
        refreshCountdown()
    }

    private func refreshCountdown() {
        overlayModel.countdown = groupPhoto.map {
            L(.ko).plazaGroupPhotoCountdown(starter: $0.starter, seconds: $0.left, joined: isPhotoMode,
                                               frontmost: isFrontmost)
        }
    }

    private func finishGroupPhoto() {
        guard groupPhoto != nil else { return }
        groupPhoto = nil
        groupPhotoEndedAt = clock()
        overlayModel.countdown = nil
        // 찍지 못했어도(합성·인코딩·쓰기 실패) 0에는 모두의 화면이 번쩍인다.
        if !(isPhotoMode && isFrontmost && takePhoto()) { scene?.playShutterFlash() }
    }

    /// 테스트용 읽기 전용 값.
    var countdown: String? { overlayModel.countdown }

    /// 바라보거나 바로 옆에 있는 대상에 말을 건다. 그쪽으로 돌아선 뒤, 소식판이면 소식판을 열고(열 때 모두 읽음),
    /// 팀원이면 인사하기와 포켓몬 보기 메뉴를 띄운다.
    private func handleInteractKey() {
        guard let scene else { return }
        guard let hit = PlazaInteraction.target(me: scene.myBody, facing: scene.walker.facing, map: map,
                                                members: scene.bodies(scene.interactionTiles)) else {
            // 자리는 불에서 떨어져 있어 말을 걸 대상이 없다. 앉은 채로는 불을 켜고 끄는 줄만 있는 모닥불 메뉴를 연다.
            if isFocusing {
                openOverlay(.campfireMenu(PlazaCampfireMenu(isJoin: true, minutes: [], selection: 0, isLit: isCampfireLit, isSeated: true)))
            }
            return
        }
        if !isFocusing { scene.face(hit.facing) }   // 앉아 있는 동안은 불을 바라본 채로 둔다
        switch hit.target {
        case .board:
            feed?.markAllRead()
            openOverlay(.board)
        case .stall:
            openFortune()
        case .campfire:
            let free = PlazaCampfire.nearestFreeSeat(from: scene.walker.tile, occupied: scene.occupiedTiles()) != nil
            openOverlay(.campfireMenu(PlazaCampfireMenu(isJoin: isAnyoneFocusing,
                                                         minutes: free ? PlazaCampfire.durations : [],
                                                         selection: 0, isLit: isCampfireLit)))
        case .member(let id):
            // 복사본의 메뉴는 따라 한 팀원의 이름과 색으로 연다. 나를 따라 했다면 카드는 없다.
            // 메타몽 모습의 메뉴에는 몸통박치기만 있다.
            let isDitto = id == PlazaDitto.sceneKey
            let isCopy = isDitto && shownDitto?.isDecoy == true
            let copied = isDitto ? shownDitto?.decoyOf : id
            var menu: PlazaMemberMenu
            if isDitto, !isCopy {
                menu = PlazaMemberMenu(memberID: id, nickname: L(.ko).plazaDittoName, nameColor: PlazaDitto.nameHex)
                menu.actions = [.tackle]
                menu.selection = .tackle
            } else if isCopy, copied == memberID() {
                menu = PlazaMemberMenu(memberID: id, nickname: nickname(), nameColor: nameColorModel.current)
                menu.actions.removeAll { $0 == .viewCard }
            } else if !isDitto, let shownAs = shownMimics[id], let look = realLook(of: shownAs) {
                // A member drawn as x gets x's name and colour and x's card; if x is me there is no card.
                menu = PlazaMemberMenu(memberID: id, nickname: look.name, nameColor: look.nameHex)
                if shownAs == memberID() { menu.actions.removeAll { $0 == .viewCard } }
            } else if let state = copied.flatMap({ members[$0] }) {
                menu = PlazaMemberMenu(memberID: id, nickname: state.nickname, nameColor: state.nameColor)
            } else {
                return
            }
            if scene.canWalk == false { menu.actions.removeAll { $0 == .follow } }
            let remaining = copied.flatMap { focusRemaining(of: $0) }
            if let remaining { menu.status = L(.ko).plazaFocusStatus(seconds: remaining) }
            if isFocusing || remaining != nil { menu.actions.removeAll { $0 == .tackle || $0 == .follow } }
            // 물속에서는 따라갈 수 없다(내가 물속이어도 따라가기는 멈춘다). 몸통박치기는 헤엄치는 쪽끼리도 되지만 잠수한 쪽은 못 한다.
            if scene.isMeInWater || scene.memberIsInWater(id) == true { menu.actions.removeAll { $0 == .follow } }
            if scene.isDiving || scene.memberIsDiving(id) == true { menu.actions.removeAll { $0 == .tackle } }
            if dragStep(scene, to: id) == nil { menu.actions.removeAll { $0 == .drag } }
            guard !menu.actions.isEmpty else { return }   // 집중 중이거나 잠수 중에 메타몽 모습을 보면 할 일이 없다
            if isDitto { menuDitto = shownDitto }
            menuLook = (id, shownMimics[id])
            openOverlay(.memberMenu(menu))
        }
    }

    /// 소식판과 카드는 스페이스와 Esc로 닫는다. 메뉴는 방향키로 고르고 스페이스나 Enter로 하고 Esc로 닫는다.
    private func handleOverlayKey(_ key: PlazaOverlayKey) {
        switch overlayModel.content {
        case .none:
            break
        case .board, .card:
            if key == .space || key == .escape { closeOverlay() }
        case .memberMenu(var menu):
            switch key {
            case .up, .down:
                menu.move(by: key == .up ? -1 : 1)
                overlayModel.content = .memberMenu(menu)
            case .space, .enter:
                chooseMenu(menu.selection, memberID: menu.memberID)
            case .escape:
                closeOverlay()
            case .left, .right:
                break   // the chip table's keys; a menu does nothing with them
            }
        case .campfireMenu(var menu):
            switch key {
            case .up, .down:
                menu.move(by: key == .up ? -1 : 1)
                overlayModel.content = .campfireMenu(menu)
            case .space, .enter:
                chooseCampfire(index: menu.selection)
            case .escape:
                closeOverlay()
            case .left, .right:
                break   // the chip table's keys; a menu does nothing with them
            }
        case .gameMenu(var menu):
            switch key {
            case .up, .down:
                menu.move(by: key == .up ? -1 : 1)
                overlayModel.content = .gameMenu(menu)
            case .space, .enter:
                chooseGame(index: menu.selection)
            case .escape:
                closeOverlay()
            case .left, .right:
                break   // the chip table's keys; a menu does nothing with them
            }
        case .berryTable:
            // Enter opens the chat. Space rings, or closes the result; Esc closes only the result. While my field is open
            // the keys are its own (Space types), so the table takes none.
            if chatInput.isOpen { return }
            if key == .enter { return openChat() }
            let over = game.berryPhase(now: clock()) == .over
            if key == .space { berryTableSpaces += 1 }
            if key == .space, !over { ringBerryBell() } else if over, key == .space || key == .escape { closeTable(.berryTable) }
        case .chipTable:
            // The field has the keyboard while it is open (the arrows move its caret). Left passes and Right takes; they are not letters, so a
            // line typed with the field closed never chooses. Enter opens the field. Space does nothing during play; the result closes at
            // Space or Esc.
            if chatInput.isOpen { return }
            switch key {
            case .left, .right:
                chipTableKeyCount += 1
                chooseChipKey(take: key == .right)
            case .enter: openChat()
            case .space, .escape: if game.chipPhase(now: clock()) == .over { closeTable(.chipTable) }
            case .up, .down: break
            }
        case .auctionTable:
            // The field has the keyboard while it is open (the arrows move its caret), so none of these is a card. Left and Right select, Up plays;
            // Enter opens the field. Space and Esc do nothing during play; the result closes at either.
            if chatInput.isOpen { return }
            switch key {
            case .left, .right:
                auctionTableKeyCount += 1
                if auctionAway { returnToAuction() } else { moveAuctionSelection(by: key == .right ? 1 : -1) }
            case .up:
                auctionTableKeyCount += 1
                if auctionAway { returnToAuction() } else { playAuctionCard(auctionModel.board?.selected) }
            case .enter: openChat()
            case .space, .escape: if game.auctionPhase(now: clock()) == .over { closeTable(.auctionTable) }
            case .down: break
            }
        }
    }

    // MARK: - 미니게임

    /// 이 Mac의 미니게임 엔진. 팀원 소식에서 배우고, 내가 할 수 있는 수(열기, 대답, 넘겨받기, 터지기)를 둔다.
    private lazy var game = PlazaGameEngine(me: memberID())
    /// 지금 그리는 미니게임 모습. `advanceGame`이 틱마다 다시 만든다.
    private(set) var gameView = PlazaGameView()
    /// 가운데 큰 글씨로 차례로 보여 줄 것(탈락, 승리)과 보이는 동안.
    private var gameFlashes: [(title: PlazaGameView.Title, from: Date, until: Date)] = []
    private var gameLoop: Task<Void, Never>?
    /// What the drawing quiz keeps on this side of the wire (its section is at the end of this file).
    private var quiz = DrawQuiz()
    static let gameOutFlash: TimeInterval = 2, gameWinFlash: TimeInterval = 4
    /// 테스트용 읽기 전용 값.
    var gameState: PlazaGameState? { game.state }
    var gameJoined: String? { game.joined }
    var gameCard: PlazaGameView.Card? { gameModel.card }
    /// 판이 도는 동안 안내 아래에 보이는 명단.
    var gameStatus: String? { overlayModel.gameStatus }
    var gameTitle: PlazaGameView.Title? { gameModel.title }

    /// 판이 살아 있는 동안은 0.2초마다, 없으면 1초마다 본다(팀원 소식이 올 때도 `observeMembers`가 부른다).
    private func startGameLoop() {
        gameLoop?.cancel()
        gameLoop = Task { [weak self] in
            while !Task.isCancelled {
                guard let delay = self?.gameLoopDelay else { return }
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled, let self else { return }
                self.advanceGame()
            }
        }
    }

    private var gameLoopDelay: Duration { game.state == nil ? .seconds(1) : .milliseconds(200) }

    /// 광장에 있는 팀원(나 빼고).
    private var gamePresent: Set<String> { Set(members.values.filter(\.inPlaza).map(\.memberID)) }

    /// Tells teammates what my engine holds: the game, my yes, my bell, pick, bid, run and flag report. The one place it is sent.
    private func publishGame() {
        session?.updateGame(game.state, join: game.joined, bell: game.berryBell, choice: game.chipChoice, bid: game.auctionBid, run: game.raceRun, flag: game.flagReport)
    }

    /// 미니게임 한 걸음: 팀원이 아는 것을 듣고, 내 수를 두고, 알리고, 다시 그린다.
    func advanceGame() { stepGame { _, _ in } }

    private func stepGame(_ move: (inout PlazaGameEngine, Date) -> Void) {
        guard scene != nil else { return }
        let now = clock()
        let before = game.state
        move(&game, now)
        let lostBefore = game.lostConnection
        for m in members.values where m.inPlaza { if let id = m.gameJoin { game.heardPlaying(id) } }
        for m in members.values {
            // A plaza that is closed cannot follow a game: its running copy is whatever it held at the close. A quiz's, a
            // berry five's, a chip pass's or an auction's is never taken. A bomb's carries the leave its owner wrote while closing, so it is taken for the
            // game I already hold, and never starts one here. An ended copy always counts.
            if !m.inPlaza, let g = m.game, g.startsAt != nil, g.endedAt == nil,
               PlazaGameKind(rawValue: g.kind)?.leavingKeepsTheGame == true || g.id != game.state?.id { continue }
            game.learn(m.game, from: m.memberID, now: now)
        }
        // My late fall goes out with no frame: the report is mine at this moment, and the tick below sees it.
        if let play = flagPlay, let s = game.state, teamFlagGame == s.id { game.setFlagReport(play.report(game: s.id)) }
        let present = gamePresent
        let id = game.state?.id
        game.tick(now: now, present: present, joins: Set(members.values.filter { $0.inPlaza && id != nil && $0.gameJoin == id }.map(\.memberID)),
                  connected: !members.isEmpty, heard: Set(members.keys),
                  bells: Dictionary(uniqueKeysWithValues: members.values.filter(\.inPlaza).compactMap { m in m.gameBell.map { (m.memberID, $0) } }),
                  choices: Dictionary(uniqueKeysWithValues: members.values.filter(\.inPlaza).compactMap { m in m.gameChoice.map { (m.memberID, $0) } }),
                  bids: auctionBids,
                  runs: Dictionary(uniqueKeysWithValues: members.values.filter(\.inPlaza).compactMap { m in m.gameRun.map { (m.memberID, $0) } }),
                  flags: Dictionary(uniqueKeysWithValues: members.values.filter(\.inPlaza).compactMap { m in m.gameFlag.map { (m.memberID, $0) } }))
        game.berrySeen(at: hud.isRendering ? uptime() : nil)
        publishGame()
        if game.state != before { gameChanged(from: before, now: now) }
        refreshGame(now: now)
        syncBerryTable(now: now)
        syncChipTable(now: now)
        syncAuctionTable(now: now)
        syncRace(now: now)
        syncFlags(now: now)
        syncPaint(now: now)
        if overlayModel.content.isGameTable {
            tableChat.expire(at: uptime())   // the only clock a bubble has
            countUnplacedBubbles()
            if overlayModel.content == .chipTable || overlayModel.content == .auctionTable { refreshTableChatLogHeight() }   // a resized window moves the corner
        }
        // After the table has closed, which hides every banner. The quiz and berry five keep their state when I step out, so `gameChanged` does not see it.
        if let lost = game.lostConnection, lost != lostBefore, lost == game.state?.id,
           game.state.flatMap({ PlazaGameKind(rawValue: $0.kind) })?.leavingKeepsTheGame == true {
            showBanner(game.lostWithTeammates ? L(.ko).plazaGameLostPlayersBanner : L(.ko).plazaGameLostConnectionBanner)
        }
    }

    /// 판이 바뀌었다: 시작, 폭탄 넘기기, 폭발, 끝을 그리고 알린다. 참가자에게는 가운데 큰 글씨로, 구경하는 사람에게는 위쪽 배너로.
    private func gameChanged(from old: PlazaGameState?, now: Date) {
        guard let scene, let s = game.state else { return }
        let l = L(.ko), me = memberID()
        let same = old?.id == s.id
        let iPlay = game.isPlayer
        let gameName = l.plazaGameName(ofKind: s.kind)
        func name(_ id: String) -> String { (id == me ? nickname() : members[id]?.nickname) ?? l.plazaGroupPhotoSomeone }
        func flash(_ title: PlazaGameView.Title, for seconds: TimeInterval) {
            let from = max(now, gameFlashes.last?.until ?? now)
            gameFlashes.append((title, from, from.addingTimeInterval(seconds)))
        }
        if !same { gameFlashes = [] }
        if iPlay, same, let last = s.draw?.last, last != old?.draw?.last {   // the drawing quiz's turn ended
            if let solver = last.solver {
                flash(.init(text: solver == me ? l.plazaDrawRight : l.plazaDrawRightBy(nickname: name(solver)), tone: .win), for: Self.gameWinFlash)
            } else if last.word != nil {   // a skipped turn has no word: the board's foot already says so
                flash(.init(text: l.plazaDrawTimeUp, tone: .out), for: Self.gameOutFlash)
            }
        }
        if s.startsAt != nil, !(same && old?.startsAt != nil), s.endedAt == nil {
            if iPlay {
                if scene.isDiving { scene.setDiving(false); session?.updateDiving(false) }   // 잠수한 채로는 시작하지 않는다
            } else {
                showBanner(l.plazaGameStartedBanner(game: gameName, players: s.players.count))
            }
        }
        // 새로 빠진 사람 가운데 살아 있는 폭탄을 들고 있던 사람만 터진 것이다. 나머지는 판에서 나갔다(광장을 닫았거나 떠났다).
        // 참가하겠다고 한 적 없는 사람은 누가 명단에 넣었든 터지지도, 이름이 불리지도 않는다.
        func saidYes(_ id: String) -> Bool { id == me ? game.joined == s.id : members[id]?.gameJoin == s.id }
        let oldBomb = same ? old?.bomb : nil
        let newlyOut = (s.bomb?.out ?? []).filter { !(oldBomb?.out ?? []).contains($0) && saidYes($0) }
        let blown = newlyOut.first { $0 == oldBomb?.holder && now.timeIntervalSince1970 >= (oldBomb?.roundStartsAt ?? .infinity) }
        for id in newlyOut where id != blown {
            if id != me {
                showBanner(l.plazaGameLeftBanner(nickname: name(id)))
            } else if game.lostConnection == s.id {
                showBanner(l.plazaGameLostConnectionBanner)
            }
        }
        if let blown {
            scene.playBlast(memberID: blown == me ? nil : blown, shake: iPlay && !PlatformPlaza.reduceMotion())
            if iPlay {
                flash(.init(text: l.plazaGameOut(nickname: blown == me ? nil : name(blown)), tone: .out), for: Self.gameOutFlash)
            } else {
                showBanner(l.plazaGameOutBanner(nickname: name(blown)))
            }
        }
        // The results of a flag game I hold arrive after an old app's results-less end: the winners' party is still due.
        let resultsArrived = same && teamFlagGame == s.id && s.kind == PlazaGameKind.flags.rawValue
            && (old?.flags?.results ?? []).isEmpty && !(s.flags?.results ?? []).isEmpty
        if s.endedAt != nil, !(same && old?.endedAt != nil) || resultsArrived {
            if game.lostConnection == s.id {
                // 연결이 끊겨 내가 빠진 판: 누가 이겼는지는 이 Mac이 알 수 없다.
            } else if s.kind == PlazaGameKind.race.rawValue, s.startsAt != nil {
                // A racer reads the board and gets the banner when `endRace` closes it; a watcher gets it now.
                if let winner = s.winner { scene.showEmote(memberID: winner == me ? nil : winner, kind: .party) }
                if !iPlay { showBanner(raceResultBanner(s)) }
            } else if s.kind == PlazaGameKind.auction.rawValue, s.startsAt != nil {
                // A player reads the result on the table and gets the banner when it closes; a watcher gets it now.
                if let winner = s.winner { scene.showEmote(memberID: winner == me ? nil : winner, kind: .party) }
                if !iPlay { showBanner(auctionResultBanner(s)) }
            } else if s.kind == PlazaGameKind.chip.rawValue, s.startsAt != nil {
                // A player reads the result on the table and gets the banner when it closes; a watcher gets it now.
                if let winner = s.winner { scene.showEmote(memberID: winner == me ? nil : winner, kind: .party) }
                if !iPlay { showBanner(chipResultBanner(s)) }
            } else if s.kind == PlazaGameKind.berry.rawValue, s.startsAt != nil {
                // A player reads the result on the table and gets the banner when it closes; a watcher gets it now.
                if let winner = s.winner { scene.showEmote(memberID: winner == me ? nil : winner, kind: .party) }
                if !iPlay { showBanner(berryResultBanner(s)) }
            } else if s.kind == PlazaGameKind.flags.rawValue, s.startsAt != nil {
                // A play shows its own banner after its last frame; anyone else gets it now.
                for winner in PlazaFlag.ending(of: s)?.winners ?? [] { scene.showEmote(memberID: winner == me ? nil : winner, kind: .party) }
                if teamFlagGame != s.id { showBanner(flagResultBanner(s), for: .milliseconds(PlazaFlag.endShow)) }
            } else if let winner = s.winner {
                scene.showEmote(memberID: winner == me ? nil : winner, kind: .party)
                if iPlay {
                    flash(.init(text: l.plazaGameWin(nickname: winner == me ? nil : name(winner)), tone: .win), for: Self.gameWinFlash)
                } else {
                    showBanner(l.plazaGameWinBanner(nickname: name(winner), game: gameName))
                }
            } else if s.startsAt == nil {
                // 참가하겠다고 한 사람에게만 알린다(대답하지 않은 팀원에게는 카드가 사라질 뿐이다). 내가 접은 판은 알릴 것이 없다.
                let closed = (s.endedAt ?? 0) < s.opensAt + PlazaGame.recruitSeconds
                if game.joined == s.id { showBanner(l.plazaGameCancelledBanner(game: gameName, closed: closed)) }
            } else {
                showBanner(l.plazaGameOverBanner(game: gameName))
            }
        } else if same, let holder = s.bomb?.holder, holder != old?.bomb?.holder, s.bomb?.round == old?.bomb?.round {
            scene.showEmote(memberID: holder == me ? nil : holder, kind: .exclaim)   // 폭탄이 넘어갔다
        }
        // A right bell: 🔔 over the ringer, in the chat bubble (it draws emoji on both systems).
        if same, let v = s.berry?.last, v.right, v != old?.berry?.last, s.players.indices.contains(v.seat) {
            scene.showChat(memberID: s.players[v.seat] == me ? nil : s.players[v.seat], text: l.plazaBerryBellMark)
        }
    }

    /// 초대 카드, 큰 글씨, 안내 줄, 머리 위 폭탄을 지금 판에 맞춘다.
    private func refreshGame(now: Date) {
        gameFlashes.removeAll { $0.until <= now }
        let me = memberID()
        var joined = 0
        if let s = game.state {
            joined = 1 + members.values.filter { $0.inPlaza && $0.gameJoin == s.id && $0.memberID != s.host }.count
                + (game.joined == s.id && s.host != me ? 1 : 0)
        }
        let playing = game.state.map { s in
            Set(members.values.filter { $0.inPlaza && $0.gameJoin == s.id }.map(\.memberID)).union(game.joined == s.id ? [me] : [])
        }
        let view = PlazaGameView.make(engine: game, now: now, joinedCount: joined, canPlay: subject().speciesID != nil,
                                      flash: gameFlashes.first(where: { $0.from <= now })?.title, playing: playing,
                                      name: { [members, nickname] in $0 == me ? nickname() : members[$0]?.nickname })
        let hintChanged = view.hint != gameView.hint || view.status != gameView.status
        let marksChanged = view.holder != gameView.holder || view.alive != gameView.alive || view.out != gameView.out
        gameView = view
        if marksChanged { refreshMinimap() }
        if !gameCardFixtureShown, gameModel.card != view.card { gameModel.card = view.card }
        if gameModel.title != view.title { gameModel.title = view.title }
        scene?.setBomb(holder: view.holder, isMe: view.holder == me, urgent: view.urgent)
        // 팀원이 뒤늦게 장면에 들어와도 고리가 깔리게 매번 맞춘다(바뀐 것만 노드를 만진다).
        scene?.setGameMarks(Dictionary(uniqueKeysWithValues: (view.alive + view.out).filter { $0 != me }.compactMap { id in
            view.mark(of: id).map { (id, $0) }
        }), mine: view.mark(of: me))
        if hintChanged { refreshHint() }
        drawStep(view: view, now: now)
    }

    /// M: 내가 연 판이 모집 중이면 바로 시작, 아니면 미니게임 메뉴. Y: 참가. N: 안 함(내가 연 판이면 취소).
    private func handleGameKey(_ key: PlazaGameKey) {
        guard !isPhotoMode else { return }   // 사진 모드는 초대 카드를 가린다: 보이지 않는 카드에 답하지 않는다
        switch key {
        case .menu:
            if game.isHost, game.phase(now: clock()) == .recruiting { gameAction("start") } else { openGameMenu() }
        case .yes: gameAction("join")
        case .no: gameAction("decline")
        }
    }

    /// 초대 카드의 단추와 Y·N·M 키가 하는 일. 모집 중이 아니면 아무 일도 없다. 알은 걸을 수 없어 참가하지 못한다.
    /// 끝난 그림 퀴즈의 순위 카드는 "N 닫기"로 닫는다.
    func gameAction(_ action: String) {
        if action == "decline", game.showsDrawRanking(now: clock()) {
            stepGame { game, now in _ = game.closeDrawRanking(now: now) }
            return shell.focusScene()
        }
        guard game.phase(now: clock()) == .recruiting else { return }
        if flagPlay != nil, teamFlagGame == nil, action == "join" || action == "start" { return }   // the solo try is not a lobby game's
        // A full drawing quiz shows the join button disabled; the Y key honours that too.
        if action == "join", gameView.card?.buttons.first(where: { $0.action == "join" })?.isEnabled == false { return }
        let present = gamePresent
        let canPlay = subject().speciesID != nil
        stepGame { game, now in
            switch action {
            case "join": if canPlay { game.answer(join: true, now: now) }
            case "decline": if game.isHost { game.leave(now: now, present: present) } else { game.answer(join: false, now: now) }
            case "start": game.requestStart()
            default: break
            }
        }
        shell.focusScene()
    }

    /// 미니게임 메뉴를 연다. 판을 열 수 없으면(알, 이미 열린 판) 고를 줄 대신 까닭을 보여 준다.
    private func openGameMenu() {
        guard scene != nil, overlayModel.content == .none, !isPhotoMode else { return }
        var menu = PlazaGameMenu()
        menu.kinds = PlazaGameKind.offered(paintUnlocked: paintUnlocked)
        if subject().speciesID == nil {
            menu.blocked = L(.ko).plazaGameMenuEgg
        } else if let wait = game.opensIn(now: clock()) {
            if wait > 0 { menu.blocked = L(.ko).plazaGameMenuWait(seconds: Int(wait.rounded(.up))) }
        } else {
            menu.blocked = L(.ko).plazaGameMenuBusy
        }
        _ = openOverlay(.gameMenu(menu))
    }

    /// 메뉴에서 고른 미니게임을 연다. 키로 고르든 눌러 고르든 여기로 온다.
    func chooseGame(index: Int) {
        guard case .gameMenu(let menu) = overlayModel.content else { return closeOverlay() }
        closeOverlay()
        guard menu.blocked == nil, menu.kinds.indices.contains(index), subject().speciesID != nil else { return }
        let kind = menu.kinds[index]
        stepGame { game, now in game.open(kind, now: now) }
    }

    /// 살아 있는 폭탄 돌리기에서 폭탄을 든 팀원의 공격이 내게 닿았다: 폭탄이 내게 넘어온다. 밀리는지와는 상관없다.
    private func takeBomb(from sender: String) {
        stepGame { game, now in _ = game.hit(by: sender, now: now) }
    }

    /// 광장을 닫는다: 모집 중인 내 판은 취소되고, 뛰던 판에서는 빠진다(폭탄을 들고 있었으면 터진다). 팀원에게 알린 뒤 그림을 지운다.
    private func leaveGame() {
        gameLoop?.cancel()
        gameLoop = nil
        game.leave(now: clock(), present: gamePresent)
        publishGame()
        closeTable(restoreFocus: false)
        gameFlashes = []
        gameView = PlazaGameView()
        if !gameCardFixtureShown { gameModel.card = nil }
        gameModel.title = nil
        leaveDrawQuiz()
    }

    /// 모닥불 메뉴에서 고른 시간으로 앉거나, 마지막 줄이면 불을 켜거나 끈다. 키로 고르든 눌러 고르든 여기로 온다.
    func chooseCampfire(index: Int) {
        guard case .campfireMenu(let menu) = overlayModel.content else { return closeOverlay() }
        closeOverlay()
        if menu.minutes.indices.contains(index) {
            startFocus(minutes: menu.minutes[index])
        } else if index == menu.toggleIndex {
            setCampfire(lit: !isCampfireLit)
        }
    }

    /// 메뉴에서 고른 일을 한다. 키로 고르든 눌러 고르든 여기로 온다.
    func chooseMenu(_ action: PlazaMemberAction, memberID id: String) {
        // 메뉴를 연 사이에 메타몽이 누구 모습인지가 바뀌었다면(복사본이 돌아왔거나, 메타몽이 누군가로 변했거나, 다른 팀원의
        // 복사본이 됐다) 메뉴의 이름과 할 일이 맞지 않으니 고른 일은 없던 일이다. 같은 모습으로 시각만 새로 찍힌 것은 괜찮다.
        if id == PlazaDitto.sceneKey {
            guard let opened = menuDitto, let shown = shownDitto, shown.decoyOf == opened.decoyOf else { return closeOverlay() }
        }
        // The same for a member drawn as someone else: the menu's name and card no longer match.
        if let opened = menuLook, opened.id == id, opened.shownAs != shownMimics[id] { return closeOverlay() }
        switch action {
        case .greet:
            closeOverlay()
            greet(id)
        case .tackle:
            closeOverlay()
            tackle(id)
        case .drag:
            closeOverlay()
            drag(id)
        case .follow:
            closeOverlay()
            scene?.follow(member: id)
        case .viewCard:
            // 메뉴를 연 사이에 연결이 끊긴 팀원이면 카드를 받을 수 없다.
            // 복사본에서 열었으면 따라 한 팀원의 카드다.
            let cardID = id == PlazaDitto.sceneKey ? shownDitto?.decoyOf : (shownMimics[id] ?? id)
            guard let session, let cardID, let state = members[cardID] else { return closeOverlay() }
            let generation = openOverlay(.card(.loading(state)))
            Task {
                let profile = await session.requestProfile(memberID: cardID, timeout: profileTimeout)
                guard generation == overlayGeneration else { return }
                overlayModel.content = .card(profile.map { .loaded(state, $0) } ?? .failed(state))
            }
        }
    }

    /// 그 팀원에게 뛰어들고 충격 그림을 띄운 뒤 팀원들에게 보낸다. 내 진화 단계만큼(1–3칸) 밀라고 보내고, 실제로 미는 것은
    /// 그 팀원의 Mac이 정한다. 말풍선 키와 같은 연타 제한을 쓴다.
    private func tackle(_ id: String) {
        // 장면의 메타몽과 `shownDitto`는 늘 같은 모습이라, 복사본이면 `copied`가 있고 메타몽 모습이면 nil이다.
        let isDitto = id == PlazaDitto.sceneKey
        let copied = isDitto ? shownDitto?.decoyOf : nil
        // 집중 중인 팀원은 건드리지 않는다. 다만 내가 든 폭탄은 같은 판의 참가자에게 넘길 수 있다(모닥불이 피난처가 되지 않게).
        // 받는 쪽 Mac은 밀리지 않고 폭탄만 받는다.
        let passesBomb = gameView.holder == memberID() && game.state.map { PlazaBomb.alive($0).contains(id) } == true
        guard let scene, let target = scene.interactionTiles[id], !isFocusing, focusRemaining(of: id) == nil || passesBomb,
              !scene.isDiving, scene.memberIsDiving(id) != true else { return }
        let now = clock()
        if let last = lastEmoteAt, now.timeIntervalSince(last) < Self.emoteInterval { return }
        lastEmoteAt = now
        scene.stopDance(memberID: nil)
        let me = scene.walker.tile
        let facing = scene.walker.facing
        let touching = scene.myBody.touches(scene.body(of: id) ?? PlazaBody(foot: target, size: 1))
        let direction = touching ? PlazaTargeting.turn(from: me, to: target, facing: facing) : facing
        scene.playTackle(by: nil, on: id, direction: direction)
        record(.tackle)
        if let copied {
            // 복사본은 밀리지 않고 정체를 드러낸다. 따라 한 팀원을 알려 모두가 같은 복사본을 찾았다고 안다.
            session?.sendEmote(.decoyFound, target: copied)
            showDecoyFound(from: memberID(), copied: copied)
            return
        }
        if isDitto {
            // 메타몽 모습은 밀리지 않고 나로 변한다. 정하는 것은 호스트다.
            session?.sendEmote(.tackle, target: id)
            dittoFormTackled(by: memberID())
            return
        }
        if PlazaMimic.isDitto(speciesID: subject().speciesID) {
            // A Ditto's tackle pushes nobody: it copies the teammate (or lets go of them).
            session?.sendEmote(.mimicTackle, target: id)
            switch PlazaMimic.tackle(id, mine: myMimic?.of, targetIsDisguised: shownMimics[id] != nil,
                                     targetCopyable: members[id].map { $0.inPlaza && $0.character.speciesID != nil } == true) {
            case .disguise(let target): beginMimic(as: target)
            case .release: endMimic()
            case .keep: break
            }
            return
        }
        session?.sendEmote(.tackle, target: id, pushTiles: TeamEmote.pushTiles(evolutionStage()))
    }

    /// 끌어당길 수 있을 때 내가 물러날 방향과 칸 수. 메뉴 줄과 고른 일이 모두 이 조건을 읽는다.
    /// 대상은 늘 광장에 있는 팀원이다(메타몽 모습이나 복사본은 `memberTiles`에 없고, 광장을 닫아 쉼터에 있는 팀원은 끌려올 수 없다. 몸통박치기
    /// 줄에는 이 검사가 없다). 둘 다 집중 중이 아니고 알이 아니며 물속이 아니고(잠수도 물속이다), 두 몸이 닿는 같은 줄에 있어야 하고,
    /// 내 뒤로 한 칸 이상 물러날 빈 땅(얼음 포함)이 있어야 하며, 그 팀원이 나만큼 미끄러져 올 길이 한 칸 이상 열려 있어야 한다(받는 쪽과 같은 계산).
    private func dragStep(_ scene: PlazaScene, to id: String) -> (direction: PlazaDirection, tiles: Int)? {
        guard let targetTile = scene.memberTiles[id], members[id]?.inPlaza == true, let target = scene.body(of: id), !isFocusing, focusRemaining(of: id) == nil,
              scene.canWalk, !scene.isMeInWater, scene.memberIsInWater(id) != true,
              let b = PlazaDrag.direction(puller: scene.myBody, target: target) else { return nil }
        let occupied = scene.occupiedTiles()
        let k = PlazaDrag.stepBack(from: scene.walker.tile, direction: b, stage: evolutionStage(),
                                   isOpen: { scene.isWalkableNow($0) && !occupied.contains($0) })
        guard k > 0 else { return nil }
        let slides = PlazaDrag.slide(victim: targetTile, puller: scene.walker.tile, direction: b, pushTiles: k,
                                     isOpen: { scene.isWalkableNow($0) && !occupied.contains($0) })
        return slides > 0 ? (b, k) : nil
    }

    /// 끌어당기기: 먼저 보내고(받는 쪽이 아직 내 옛 칸을 본다) 뛰어드는 그림을 띄운 뒤 내가 물러난다. 팀원이 따라오는 것은 그 팀원의 Mac이 정한다.
    /// 메뉴를 연 사이에 자리가 바뀌었으면 다시 따져 아무것도 하지 않는다(B로 바로 눌렀는데 끌 수 없을 때도 같다). 몸통박치기와 같은 연타 제한을 쓰고 활동 기록은 남기지 않는다.
    private func drag(_ id: String) {
        guard let scene, let step = dragStep(scene, to: id) else { return }
        let now = clock()
        if let last = lastEmoteAt, now.timeIntervalSince(last) < Self.emoteInterval { return }
        lastEmoteAt = now
        scene.stopDance(memberID: nil)
        // 따라가던 그 팀원을 끌면 따라가기가 나를 그 팀원이 미끄러져 들어올 칸으로 되돌려 보낸다.
        if scene.followingMember == id { scene.stopWalkingToMember() }
        session?.sendEmote(.drag, target: id, pushTiles: step.tiles)
        scene.playDrag(by: nil, on: id, direction: step.direction)
        scene.pushMe(step.direction, tiles: step.tiles)
    }

    /// 런타임이 부른다. 누군가 몸통박치기를 했다. 맞은 게 나이고 민 팀원이 내 바로 옆(또는 같은 칸)이면 그 반대쪽으로 `tiles`칸
    /// 밀린다. 메뉴를 연 사이에 내가 걸어가 버렸으면 충격 그림만 보이고 밀리지 않는다. 창이 닫혀 있으면 아무것도 안 한다.
    /// 메타몽 모습이 맞았으면 아무도 밀리지 않고, 호스트가 민 팀원으로 바꾼다. 내 화면에서 이미 복사본이면 그리지 않는다.
    func showTackle(from sender: String, on target: String?, tiles: Int = 1) {
        guard let scene, let target, let from = scene.memberTiles[sender] else { return }
        let isMe = target == memberID()
        let isDitto = target == PlazaDitto.sceneKey
        if isDitto, shownDitto?.isDecoy != false { return }
        guard let to = isMe ? scene.walker.tile : isDitto ? scene.dittoTile : scene.memberTiles[target],
              let targetBody = scene.body(of: isMe ? nil : target) else { return }
        // 몸이 닿으면 민 쪽에서 맞는 쪽으로, 아니면 민 쪽이 바라보던 쪽으로. 등급 1이면 예전 옆 칸 규칙과 같다.
        let senderFacing = members[sender]?.facing ?? .down
        let touching = PlazaBody(foot: from, size: scene.body(of: sender)?.size ?? 1).touches(targetBody)
        let direction = touching ? PlazaTargeting.turn(from: from, to: to, facing: senderFacing) : senderFacing
        scene.playTackle(by: sender, on: isMe ? nil : target, direction: direction)
        if isDitto { return dittoFormTackled(by: sender) }
        guard isMe else { return }
        // 폭탄은 내 화면에서 한두 칸 모자라도 넘어온다(`tackleReachesMe`). 밀리는 것은 내 화면에서 닿았을 때뿐이다.
        if tackleReachesMe(from: sender) { takeBomb(from: sender) }
        // 집중 중이거나 모닥불 메뉴를 연 내 Mac은 밀지 않는다(옛 버전이 보낸 몸통박치기도 같다). 충격 그림만 보인다.
        guard touching else { return }
        // A disguised me is found instead of pushed (not while I race: the plaza is still under the race).
        if myMimic != nil { return isRacing ? () : revealMe(by: sender) }
        if canBePushed { shove(by: sender) { scene.pushMe(direction, tiles: tiles) } }
    }

    /// 런타임이 부른다. 메타몽 팀원의 몸통박치기. 아무도 밀리지 않고 충격 그림만 보이며, 맞은 게 변장한 나이고 옆에 있으면 들킨다.
    /// 그린 자리에 없는 표적(모르는 ID, 메타몽 모습)은 아무것도 안 한다.
    func showMimicTackle(from sender: String, on target: String?) {
        guard let scene, let target, let from = scene.memberTiles[sender] else { return }
        let isMe = target == memberID()
        guard let to = isMe ? scene.walker.tile : scene.memberTiles[target],
              let targetBody = scene.body(of: isMe ? nil : target) else { return }
        let senderFacing = members[sender]?.facing ?? .down
        let touching = PlazaBody(foot: from, size: scene.body(of: sender)?.size ?? 1).touches(targetBody)
        let direction = touching ? PlazaTargeting.turn(from: from, to: to, facing: senderFacing) : senderFacing
        scene.playTackle(by: sender, on: isMe ? nil : target, direction: direction)
        if isMe, tackleReachesMe(from: sender) { takeBomb(from: sender) }
        if isMe, myMimic != nil, touching, !isRacing { revealMe(by: sender) }
    }

    /// 몸통박치기를 보낸 팀원이 내 몸에 닿았거나 `PlazaBomb.passSlack` 칸 안에 있다. 그 팀원은 자기 화면에서 나와 닿았을 때 쳤고, 내
    /// 화면은 서로 막 출발한 한 칸씩만큼 늦다. 그 팀원의 자리는 그려진 칸과 마지막으로 받은 칸을 둘 다 본다(그림은 받은 칸을 뒤따라 걷는다).
    private func tackleReachesMe(from sender: String) -> Bool {
        guard let scene else { return false }
        let size = scene.body(of: sender)?.size ?? 1
        return [scene.memberTiles[sender], members[sender]?.tile].contains { tile in
            tile.map { PlazaBomb.reaches(PlazaBody(foot: $0, size: size), scene.myBody) } == true
        }
    }

    /// 런타임이 부른다. 변장한 팀원이 들켰다. 변장 중이라고 그리고 있는 팀원의 소식만 믿는다.
    func showMimicFound(from sender: String, finder: String?) {
        guard scene != nil, let finder, finder != sender, shownMimics[sender] != nil,
              finder == memberID() || members[finder]?.inPlaza == true,
              let disguise = members[sender]?.mimicSeenAt, foundMimics[sender] != disguise else { return }
        foundMimics[sender] = disguise
        scene?.showEmote(memberID: sender, kind: .exclaim)
        let finderName = finder == memberID() ? nickname() : members[finder]?.nickname
        if let finderName, let owner = members[sender]?.nickname {
            showBanner(L(.ko).plazaMimicFound(finder: finderName, owner: owner))
        }
    }

    /// 변장한 내가 들켰다. 찾은 팀원에게 먼저 알린 뒤에 변장을 푼다(받는 쪽이 아직 변장한 모습으로 들킨 것을 보게).
    private func revealMe(by finder: String) {
        session?.sendEmote(.mimicFound, target: finder)
        endMimic()
        scene?.showEmote(memberID: nil, kind: .exclaim)
        if let name = members[finder]?.nickname { showBanner(L(.ko).plazaMimicFound(finder: name, owner: nickname())) }
    }

    /// V. 눈 오는 날에 바라보는 쪽으로 눈덩이를 던지고 팀원들에게 보낸다. 돌아서지 않는다. 집중 중, 알, 헤엄치는 중, 바로 앞이 막혔을 때는
    /// 아무것도 안 한다. 말풍선 키와 같은 연타 제한을 쓴다. 메타몽 모습이나 복사본을 맞히면 눈덩이가 닿을 때 몸통박치기처럼 반응한다.
    private func handleSnowballKey() {
        guard let scene, !isFocusing, scene.canWalk, !scene.isMeInWater else { return }
        let facing = scene.walker.facing
        guard let shot = PlazaSnowball.aim(from: scene.walker.tile, facing: facing, bodies: scene.bodies(scene.snowballTargets), map: map) else { return }
        let now = clock()
        if let last = lastEmoteAt, now.timeIntervalSince(last) < Self.emoteInterval { return }
        lastEmoteAt = now
        scene.stopDance(memberID: nil)
        var target: String?
        if case .actor(let id, _) = shot.end { target = id }
        session?.sendEmote(.snowball, target: target, pushTiles: TeamEmote.pushTiles(evolutionStage()), snowballDirection: facing)
        let copied = target == PlazaDitto.sceneKey ? shownDitto?.decoyOf : nil
        scene.playSnowball(by: nil, shot: shot) { [weak self] in
            guard let self else { return }
            // 닿을 때 겨눈 칸에 그 팀원(또는 메타몽)이 아직 있어야 맞힌 것이다. 비켜섰으면 빗나간 것이다.
            if let target, self.scene?.body(of: target)?.covers(shot.endTile) == true { self.record(.snowballHit) }
            // 복사본이 닿기 전에 비켜섰으면 빗나간 것이다.
            guard target == PlazaDitto.sceneKey, self.scene?.body(of: PlazaDitto.sceneKey)?.covers(shot.endTile) == true else { return }
            if let copied {
                // 복사본은 닿는 순간 정체를 드러낸다. 몸통박치기와 같이 따라 한 팀원을 알려 모두가 같은 복사본을 찾았다고 안다.
                guard self.shownDitto?.decoyOf == copied else { return }
                self.session?.sendEmote(.decoyFound, target: copied)
                self.showDecoyFound(from: self.memberID(), copied: copied)
            } else if self.shownDitto?.isDecoy == false {
                self.dittoFormTackled(by: self.memberID())
            }
        }
    }

    /// 런타임이 부른다. 누군가 눈덩이를 던졌다. 이 눈 오는 날의 내 화면에 날려 보내고, 맞은 게 나이고 던진 팀원과 같은 줄(11칸 안)이면
    /// 눈덩이가 닿을 때 `direction`으로 `tiles`칸 밀린다. 닿기 전에 창이 가려져도 눈덩이는 바로 닿는다. 눈 오는 날이 아니거나 방향이 없거나
    /// 던진 팀원이 내 광장에 보이지 않으면 버린다. 그린 자리에 없는 표적(모르는 ID, 잠수 중인 팀원)은 빗나간 것으로 날아간다.
    func showSnowball(from sender: String, on target: String?, tiles: Int, direction: PlazaDirection?) {
        guard let scene, let direction, let from = scene.memberTiles[sender] else { return }
        let isMe = target == memberID()
        let isDitto = target == PlazaDitto.sceneKey
        let resolved: (id: String?, body: PlazaBody)?
        if isMe {
            resolved = scene.isDiving ? nil : (nil, scene.myBody)
        } else if isDitto {
            resolved = scene.body(of: PlazaDitto.sceneKey).map { (PlazaDitto.sceneKey, $0) }
        } else if let target, let body = scene.body(of: target), scene.memberIsDiving(target) != true {
            resolved = (target, body)
        } else {
            resolved = nil
        }
        // 몸에 맞으면 던진 쪽 `aim`이 끝낸 칸에서 끝난다. 아니면 예전처럼 그 팀원의 발 칸까지 날아가 빗나간다.
        // 내 지도에서 공이 막히면(옛 지도의 팀원이 던진 공) 맞지 않고, 막는 칸 앞에서 멈추는 빗나감으로 그린다.
        let path = resolved.map { PlazaSnowball.trace(thrower: from, target: $0.body, direction: direction, map: map) }
        let entry = path?.hit
        let shot: PlazaSnowballShot
        if let resolved, path?.blocked != true {
            shot = PlazaSnowballShot(from: from, direction: direction, end: .actor(id: resolved.id, tile: entry ?? resolved.body.foot))
        } else if let miss = PlazaSnowball.aim(from: from, facing: direction, bodies: [:], map: map) {
            shot = miss
        } else {
            return
        }
        let hit = entry != nil
        let pushed = TeamEmote.pushTiles(tiles)
        scene.playSnowball(by: sender, shot: shot) { [weak self] in
            guard let self, hit else { return }
            // 닿을 때 겨눈 칸에 더는 없으면 빗나간 것이다(걸어서 피했다).
            if isMe {
                guard self.scene?.myBody.covers(shot.endTile) == true else { return }
                if self.myMimic != nil { if !self.isRacing { self.revealMe(by: sender) } }
                else if self.canBePushed { self.shove(by: sender) { self.scene?.pushMe(direction, tiles: pushed) ?? false } }
            } else if isDitto, self.shownDitto?.isDecoy == false, self.scene?.body(of: PlazaDitto.sceneKey)?.covers(shot.endTile) == true {
                self.dittoFormTackled(by: sender)
            }
        }
    }

    /// 나를 움직이는 이모트(몸통박치기·끌어당기기·물귀신·눈덩이)를 보낸 팀원마다 `PlazaShove.receiveCooldown`에 한 번만 움직인다(정직한 연타는 다 움직인다). 별과 당기는 그림은 늘 보인다.
    /// 모든 길에서 마지막 관문이다(변장 들킴 뒤, 움직이기 직전). 메타몽 복사본의 장난(`playDecoyTackle`)은 제 60초 규칙을 쓴다.
    private var shoves = PlazaShove()

    /// `sender`의 그 시간이 비어 있으면 `move`(나를 움직이는 일)를 하고, 실제로 움직였을 때만 그 시간을 시작한다.
    /// 벽이나 사람에 막혀 0칸이면 그 시간을 쓰지 않는다(그 직후의 진짜 이동까지 막지 않게).
    private func shove(by sender: String, _ move: () -> Bool) {
        guard shoves.allows(sender, now: clock()) else { return }
        if move() { shoves.record(sender, now: clock()) }
    }

    /// 집중 중이거나 모닥불 메뉴를 연 나는 밀리지 않는다.
    /// A participant of a race is neither pushed nor pulled in the plaza while it runs (spec §4): such moves are dropped, never queued.
    private var canBePushed: Bool { !isFocusing && !isCampfireMenuOpen && !isRacing && !isFlagSeated }

    /// 물속(헤엄치거나 잠수)의 내가 지금 C로 끌어들일 수 있는 팀원과 그 모양. 물 밖이면 nil.
    private func pullTarget(_ scene: PlazaScene) -> (id: String, pull: PlazaPullUnder.Pull)? {
        let occupied = scene.occupiedTiles()
        return PlazaPullUnder.target(me: scene.walker.tile, facing: scene.walker.facing, members: scene.memberTiles,
                                     isWater: { scene.isWaterNow($0) }, isWalkable: { scene.isWalkableNow($0) },
                                     isFree: { !occupied.contains($0) })
    }

    /// 물귀신: 잠수 중이면 떠오르고, 자기 칸으로 끌어들일 때는 한 칸 물러나며, 바라보는 쪽 세 칸 안이나 바로 옆 물가에 선 팀원에게 끌어들인다고 보낸다.
    /// 빠지는 것은 그 팀원의 Mac이 정한다. 끌어들일 팀원이 없으면 false(몸통박치기로 넘어간다). 말풍선 키와 같은 연타 제한을 쓴다.
    private func pullUnder() -> Bool {
        guard let scene, let (id, pull) = pullTarget(scene) else { return false }
        let now = clock()
        if let last = lastEmoteAt, now.timeIntervalSince(last) < Self.emoteInterval { return true }
        lastEmoteAt = now
        if scene.isDiving {
            scene.setDiving(false)
            session?.updateDiving(false)
        }
        if pull.stepsBack { scene.pushMe(pull.direction) }
        session?.sendEmote(.pull, target: id)
        refreshHint()
        return true
    }

    /// 런타임이 부른다. 물귀신이 나를 끌어들였다. 내가 땅에 서 있고 그 팀원이 같은 줄 4칸 안 물속에 있으며 그 사이가 모두 땅일 때만
    /// 첫 물 칸까지(3칸 안) 미끄러져 빠진다. 사진 모드에서는 끌려가지 않는다. 창이 닫혀 있으면 아무것도 안 한다.
    func showPull(from sender: String, on target: String?) {
        guard canBePushed, let scene, target == memberID(), !isPhotoMode, let from = scene.memberTiles[sender],
              let drag = PlazaPullUnder.drag(victim: scene.walker.tile, puller: from, isWater: { scene.isWaterNow($0) },
                                             isWalkable: { scene.isWalkableNow($0) }) else { return }
        // 끄는 팀원은 물러나는 중이라 그 칸이 비었는지 따지지 않는다
        shove(by: sender) {
            if drag.tiles == 1 { scene.plunge(drag.direction); return true }
            return scene.pushMe(drag.direction, tiles: drag.tiles, pulledBy: sender)
        }
    }

    /// 런타임이 부른다. 팀원이 뒤로 물러나며 `target`을 끌어당긴다. 그림(뛰어들기와 먼지)은 늘 보인다. 끌려가는 것은 나일 때만이고,
    /// 그 팀원이 내 줄에서 몸이 닿는 거리에 있어야 하며, 변장한 나는 끌려가지 않고 들킨다. 내가 물속이거나 집중 중이면 움직이지 않는다.
    /// 슬라이드는 그 팀원이 물러난 새 자리 바로 옆까지이고, 막힌 칸·물·다른 캐릭터 앞에서 멈춘다. 창이 닫혀 있으면 아무것도 안 한다.
    func showDrag(from sender: String, on target: String?, tiles: Int) {
        guard let scene, let target, let from = scene.memberTiles[sender] else { return }
        let isMe = target == memberID()
        guard let to = isMe ? scene.walker.tile : scene.memberTiles[target] else { return }
        // 선 줄이 아니면(지연이나 거짓 송신) 끄는 쪽이 바라보는 쪽의 반대로 물러난다.
        scene.playDrag(by: sender, on: isMe ? nil : target,
                       direction: PlazaDrag.line(from: to, to: from) ?? (members[sender]?.facing ?? .down).opposite)
        guard isMe, let b = PlazaDrag.direction(puller: PlazaBody(foot: from, size: scene.body(of: sender)?.size ?? 1), target: scene.myBody) else { return }
        // A disguised me is found instead of dragged (not while I race: the plaza is still under the race).
        if myMimic != nil { return isRacing ? () : revealMe(by: sender) }
        guard !scene.isMeInWater, canBePushed else { return }
        let occupied = scene.occupiedTiles(except: sender)   // 끄는 쪽의 칸은 길을 막지 않는다(pushMe의 pulledBy와 같다)
        let n = PlazaDrag.slide(victim: scene.walker.tile, puller: from, direction: b, pushTiles: tiles,
                                isOpen: { scene.isWalkableNow($0) && !occupied.contains($0) })
        guard n > 0 else { return }
        shove(by: sender) { scene.pushMe(b, tiles: n, pulledBy: sender) }
    }

    /// 발 앞 칸이 나무 칸이 아니고 팀원 몸이 그 칸을 덮고 있다. 큰 몸의 다른 칸이 나무를 마주 보아도 그 팀원이 먼저다(나무 너머로 치지 않는다).
    private func teammateOnFacedTile() -> Bool {
        guard let scene else { return false }
        let faced = PlazaTargeting.facingTile(from: scene.myBody.foot, facing: scene.walker.facing)
        guard !scene.treeRuns.contains(where: { $0.contains(faced) }) else { return false }
        return PlazaTargeting.covering(faced, members: scene.bodies(scene.interactionTiles)) != nil
    }

    /// 큰 나무 치기(C): 나무를 바라보고 있으면(몸이 크면 몸이 나무에 닿고 그쪽을 바라보면) 팀원 대신 나무를 친다. 나무를 보고 있으면 true
    /// (연타 제한에 걸려도 true라 C가 옆 팀원으로 넘어가지 않는다). 그 나무의 하루 다섯 번째에는 이상한 사탕(`PlazaTree.dropItem`)이 떨어지는데, 정하고 주고 알리는 것은 여기서
    /// 한 번이고 장면이 그리는지와 상관없다. 몸통박치기가 아니라서 오늘 한 일의 몸통박치기에는 세지 않는다.
    private func hitTree() -> Bool {
        guard let scene, let tree = scene.treeRuns.firstIndex(where: { PlazaTree.isFacing(scene.myBody, facing: scene.walker.facing, tiles: $0) })
        else { return false }
        let now = clock()
        if let last = lastEmoteAt, now.timeIntervalSince(last) < Self.emoteInterval { return true }
        lastEmoteAt = now
        scene.stopDance(memberID: nil)
        let key = PlazaTree.key(of: scene.treeRuns[tree]), today = PlazaActivity.dayKey(now)
        let drops = treeDays.hit(tree: key, on: today)
        preferences.tree = treeDays
        let level = PlazaTree.level(hits: treeDays.hits(tree: key, on: today), drops: drops)
        let drop = drops ? PlazaTree.dropItem : nil
        scene.playTreeHit(tree: tree, by: nil, direction: scene.walker.facing, level: level, drop: drop)
        session?.sendEmote(.treeShake, target: nil, pushTiles: level, treeDrop: drop)
        if let drop {
            grantItem(drop)
            record(.pickup)
            showBanner(L(.ko).plazaTreeDropped(drop))
        }
        return true
    }

    /// 런타임이 부른다. 팀원이 나무를 쳤다. 그 팀원의 몸이 내 화면의 나무에 닿을 때만 그린다(아니면 무시). 아무도 움직이지 않고, 주지도
    /// 알리지도 기록하지도 않는다. 떨어지는 아이템은 그 팀원 발 앞에서 끝나는 그림일 뿐이다. 창이 닫혀 있으면 아무것도 안 한다.
    func showTreeShake(from sender: String, level: Int, drop: ItemKind?) {
        guard let scene, scene.memberTiles[sender] != nil, let body = scene.body(of: sender) else { return }
        let facing = members[sender]?.facing ?? .down
        // 어느 나무인지는 그 팀원의 몸과 바라보는 쪽에서 안다(새 필드가 없다). 어느 나무에도 닿지 않으면 그리지 않는다.
        guard let tree = scene.treeIndex(hitting: body, facing: facing) else { return }
        let direction = PlazaTree.hitDirection(body, facing: facing, tiles: scene.treeRuns[tree])
        // 받은 아이템은 진짜 떨어지는 때림(`dropItem` 이고 맨 위 단계)일 때만 그린다. 고친 앱이 보낸 이로치 부적, 옛 앱(v2.5.653 이하)이 보낸 민트, 낮은 단계의 아이템은
        // 흔들림만 그린다(아이템 자리를 붙들지 못한다).
        let level = TeamEmote.pushTiles(level)
        let shown = drop == PlazaTree.dropItem && level == PlazaTree.bend.count ? drop : nil
        scene.playTreeHit(tree: tree, by: sender, direction: direction, level: level, drop: shown)
    }

    /// 테스트용: 띄운 배너 수(닫을 때도 오른다)와 오늘 나무를 친 횟수.
    var bannersShown: Int { bannerGeneration }
    func treeHitsToday(tree: Int = 0) -> Int {
        guard let scene, scene.treeRuns.indices.contains(tree) else { return 0 }
        return treeDays.hits(tree: PlazaTree.key(of: scene.treeRuns[tree]), on: PlazaActivity.dayKey(clock()))
    }

    /// 하트나 폭죽을 나와 그 팀원 머리 위에 함께 띄우고 팀원들에게 보낸다. 말풍선 키와 같은 연타 제한을 쓴다.
    private func greet(_ id: String) {
        guard let scene else { return }
        let now = clock()
        if let last = lastEmoteAt, now.timeIntervalSince(last) < Self.emoteInterval { return }
        lastEmoteAt = now
        scene.stopDance(memberID: nil)
        let kind = greetingKind()
        scene.showEmote(memberID: nil, kind: kind)
        scene.showEmote(memberID: id, kind: kind)
        record(.greeting)
        if id == PlazaDitto.sceneKey {
            session?.sendEmote(kind, target: nil, overDecoy: true)   // 진짜 팀원은 인사받은 줄 모른다
        } else {
            session?.sendEmote(kind, target: id, shared: true)
        }
    }

    @discardableResult
    private func openOverlay(_ content: PlazaOverlayContent) -> Int {
        overlayGeneration += 1
        overlayModel.content = content
        drawPanel.cancelStroke()   // a stroke under way ends where the overlay opened
        scene?.isOverlayOpen = true
        refreshHint()
        return overlayGeneration
    }

    private func closeOverlay() {
        menuLook = nil
        if overlayModel.content == .board { feed?.markAllRead() }
        overlayGeneration += 1
        overlayModel.content = .none
        scene?.isOverlayOpen = false
        refreshHint()
        shell.focusScene()
    }

    /// 물속에서 C로 끌어들일 팀원이 있으면 그 안내, 잠수 중이면 방법 안내, 헤엄만 치면 nil.
    private func pullHint(_ scene: PlazaScene) -> String? {
        if let id = pullTarget(scene)?.id, let name = hintName(of: id) { return L(.ko).plazaPullHint(nickname: name) }
        return scene.isDiving ? L(.ko).plazaDivingHint : nil
    }

    /// 스페이스로 말을 걸 수 있으면 위쪽에 안내를 띄운다. 판이나 입력창이 열려 있으면 스페이스가 다른 일을 하므로 숨긴다.
    private func refreshHint() {
        var text: String?
        if isPhotoMode {
            text = nil
        } else if let play = flagPlay {
            text = play.hint
        } else if let hint = gameView.hint, overlayModel.content == .none, !chatInput.isOpen {
            text = hint   // 미니게임 중에는 누가 폭탄을 들었는지가 다른 안내보다 먼저다
        } else if let until = prayedHintUntil, clock() < until, subject().speciesID == nil, overlayModel.content == .none, !chatInput.isOpen {
            // 알일 때만: 열 번째 기도로 부화하면 횟수가 0으로 돌아가므로 "기도 0번"을 보이지 않는다.
            text = L(.ko).plazaPrayedHint(prayers: prayerCount(), hatchUsed: prayerHatchUsedToday())
        } else if let focus, overlayModel.content == .none, !chatInput.isOpen {
            text = L(.ko).plazaFocusHint(remaining: L(.ko).plazaFocusRemaining(seconds: focus.endsAt.timeIntervalSince(clock())))
        } else if let id = scene?.followingMember, overlayModel.content == .none, !chatInput.isOpen {
            text = hintName(of: id).map { L(.ko).plazaFollowHint(nickname: $0) }
        } else if let scene, overlayModel.content == .none, !chatInput.isOpen, let pullHint = pullHint(scene) {
            text = pullHint
        } else if overlayModel.content == .none, !chatInput.isOpen, let startle = startleHint(), startle.hasTarget {
            text = startle.text
        } else if let hit = scene?.interactionTarget, overlayModel.content == .none, !chatInput.isOpen {
            switch hit.target {
            case .board: text = L(.ko).plazaBoardHint
            case .stall: text = hasOpenedFortuneToday ? L(.ko).plazaFortuneAgainHint : L(.ko).plazaFortuneHint
            case .campfire: text = isAnyoneFocusing ? L(.ko).plazaCampfireJoinHint : L(.ko).plazaCampfireLightHint
            case .member(let id): text = hintName(of: id).map { L(.ko).plazaMemberHint(nickname: $0) }
            }
        }
        if text == nil, !isPhotoMode, focus == nil, overlayModel.content == .none, !chatInput.isOpen {
            text = startleHint()?.text ?? (scene?.isMeOnIce == true && scene?.canWalk == true && !isFocusing ? L(.ko).plazaIceHint : nil)
        }
        // The countdown only fills an otherwise empty hint: interaction and startle hints win.
        if text == nil, !isPhotoMode, let mimic = myMimic, let look = myShownLook, overlayModel.content == .none, !chatInput.isOpen {
            let left = min(PlazaMimic.duration, mimic.since.addingTimeInterval(PlazaMimic.duration).timeIntervalSince(clock()))
            text = L(.ko).plazaMimicHint(nickname: look.name, seconds: left)
        }
        // 알일 때의 기도 안내도 다른 안내가 없을 때만 채운다.
        if text == nil, !isPhotoMode, subject().speciesID == nil, overlayModel.content == .none, !chatInput.isOpen {
            text = L(.ko).plazaPrayHint(prayers: prayerCount(), hatchUsed: prayerHatchUsedToday())
        }
        if overlayModel.hint != text { overlayModel.hint = text }
        // 미니게임 명단은 다른 안내와 상관없이 판이 도는 동안 늘 보인다(사진 모드에서는 안내 줄과 함께 숨는다).
        let status = isPhotoMode || flagPlay != nil ? nil : gameView.status   // a flag play's own line says the same
        if overlayModel.gameStatus != status { overlayModel.gameStatus = status }
    }

    func refreshHintForTesting() { refreshHint() }

    /// 앱이 앞이고 광장 창이 키 창이다. 알림 대신 광장 안 안내를 쓸지 가른다.
    var isFrontmost: Bool { frontmostOverride?() ?? shell.isFrontmost }

    /// 테스트용 읽기 전용 값.
    var overlayContent: PlazaOverlayContent { overlayModel.content }
    var chatInputForTesting: any PlazaChatInputHost { chatInput }
    func setBerryBoardForTesting(_ board: PlazaBerryBoard?) {
        berryFixtureShown = board != nil
        guard let board else { return closeTable(.berryTable) }
        openTable(.berryTable)
        berryModel.board = board
    }
    /// Tests give the drawing quiz a fixed word instead of a random pick.
    func setDrawWordForTesting(_ pick: @escaping (Set<String>) -> String) { game.drawWord = pick }
    /// A selftest puts a chip board on the table directly, without a game; the table opens as a game's does (so its keys, its chat field and its
    /// suppressed panels are the real ones), as `setBerryBoardForTesting` does for berry five.
    func setChipBoardForTesting(_ board: PlazaChipBoard?) {
        chipFixtureShown = board != nil
        guard let board else { return closeTable(.chipTable) }
        openTable(.chipTable)
        chipModel.board = board
    }
    /// The same for the number auction table.
    func setAuctionBoardForTesting(_ board: PlazaAuctionBoard?) {
        auctionFixtureShown = board != nil
        guard let board else { return closeTable(.auctionTable) }
        openTable(.auctionTable)
        auctionModel.board = board
    }
    var auctionBoard: PlazaAuctionBoard? { auctionModel.board }
    var isAuctionTableOpen: Bool { overlayModel.content == .auctionTable }
    /// The names the controller has loaded for the auction's cards.
    var auctionNamesForTesting: [Int: String] { auctionModel.names }
    var chipBoard: PlazaChipBoard? { chipModel.board }
    var isChipTableOpen: Bool { overlayModel.content == .chipTable }
    /// The chip names the controller has loaded, and the picture of the chip.
    var chipNamesForTesting: [Int: String] { chipModel.names }
    var chipPictureForTesting: PlazaImage? { chipModel.chip }
    /// The invitation under the pills, put there directly by a selftest (no game is running). The game loop leaves it alone (as the berry fixture
    /// board) until this is called with nil.
    func setGameCardForTesting(_ card: PlazaGameView.Card?) {
        gameCardFixtureShown = card != nil
        gameModel.card = card
    }
    var berryBoard: PlazaBerryBoard? { berryModel.board }
    var isBerryTableOpen: Bool { overlayModel.content == .berryTable }
    /// Space presses that reached the table.
    private(set) var berryTableSpaces = 0

    /// 런타임이 부른다. 창이 닫혀 있으면(장면이 없으면) 아무것도 안 한다. 인사하기(`other`가 있다)면 받는 팀원(나일 수도
    /// 있다) 위에도 띄운다.
    func showEmote(memberID: String, kind: TeamEmoteKind, alsoOver other: String? = nil, overDecoy: Bool = false) {
        scene?.showEmote(memberID: memberID, kind: kind)
        if let other { scene?.showEmote(memberID: other == self.memberID() ? nil : other, kind: kind) }
        // 복사본에게 한 인사: 복사본이 보일 때만 그 머리 위에도 띄운다.
        if overDecoy, shownDitto?.isDecoy == true { scene?.showEmote(memberID: PlazaDitto.sceneKey, kind: kind) }
    }

    /// A teammate's race move. The scene on the stage judges it, and only when it comes from a player of this game who says so in their own
    /// presence, for the round the scene shows.
    func showRace(from sender: String, _ signal: PlazaRaceSignal) {
        guard let race = raceScene, let team = teamRace, let s = game.state, s.id == team.game, signal.game == s.id, signal.round == team.round,
              s.players.contains(sender), members[sender]?.gameJoin == s.id else { return }
        race.receive(signal, from: sender)
    }

    /// 런타임이 부른다. 창이 닫혀 있으면(장면이 없으면) 아무것도 안 한다.
    func showChat(memberID: String, text: String, isLoud: Bool = false) {
        guard let scene, let member = members[memberID] else { return }
        scene.showChat(memberID: memberID, text: text)
        raceScene?.showChat(memberID: memberID, text: text)   // a rival's bubble; a watcher is no rival and gets none (R15)
        // The log keeps the real name and colour, even while the member is drawn as someone else.
        chatLog.append(time: clock(), name: member.nickname, text: text,
                       color: PlazaNameColor.color(forMemberID: memberID, chosen: member.nameColor), isLoud: isLoud)
        tableChatSpoke(text, by: memberID)
        guessedByChat(memberID: memberID, text: text)
    }

    /// 목록에서 고른 팀원에게 걸어간다. 누른 뒤에도 키는 장면이 받는다.
    func walkToMember(_ id: String) {
        // 복사본이 된 팀원에게는 걸어가지 않는다. 진짜인지 묻는 ?만 띄운다(5번 키와 같다).
        // The same while someone is disguised as them or they are disguised as someone (me included).
        if shownDitto?.decoyOf == id || shownMimics[id] != nil || shownMimics.values.contains(id) || myMimic?.of == id {
            handleEmoteKey(.question)
            shell.focusScene()
            return
        }
        if isFlagSeated { shell.focusScene(); return }   // the flag game holds me on my seat
        standUp()
        scene?.walk(toMember: id)
        shell.focusScene()
    }

    /// 목록 페이지를 넘긴다. 누른 뒤에도 키는 장면이 받는다.
    func turnRosterPage(by delta: Int) {
        rosterModel.turnPage(by: delta)
        shell.focusScene()
    }

    /// 대화 기록을 펼치거나 접는다. 누른 뒤에도 키는 장면이 받는다.
    func toggleChatLog() {
        // Reduced (a table, the drawing quiz's board): the log is fixed at three lines and its fold does not show, so the header does nothing, and
        // taking the focus here would close an open field.
        guard !chatLog.isReduced else { return }
        chatLog.isExpanded.toggle()
        shell.focusScene()
    }

    var isChatLogExpanded: Bool { chatLog.isExpanded }

    // MARK: - 모닥불 집중

    var isFocusing: Bool { focus != nil }
    /// 테스트용 읽기 전용 값: 저장된 집중.
    var preferencesFocusForTesting: PlazaFocus? { preferences.focus }
    var memberIDForTesting: String { memberID() }
    var isCampfireMenuOpen: Bool { if case .campfireMenu = overlayModel.content { true } else { false } }

    /// 그 팀원이 아직 집중 중이면 남은 초. 끝 시각은 받을 때만 걸러지므로 지금과 다시 견준다.
    private func focusRemaining(of id: String) -> TimeInterval? {
        guard let end = members[id]?.focusEndsAt else { return nil }
        let left = end.timeIntervalSince(clock())
        return left > 0 ? left : nil
    }

    /// 내가 앉아 있거나 팀원 중 누가 집중 중이다. 팀원의 끝 시각은 받을 때만 걸러지므로 지금과 다시 견준다.
    var isAnyoneFocusing: Bool {
        let now = clock()
        return focus?.isActive(at: now) == true || members.values.contains { $0.focusEndsAt.map { $0 > now } ?? false }
    }

    /// 누가 켜거나 껐으면 그대로, 아니면 집중하는 사람이 있을 때 켜져 있다.
    var isCampfireLit: Bool { PlazaCampfire.isLit(campfireSwitch, anyoneFocusing: isAnyoneFocusing) }

    /// 내가 스위치를 바꾼다(nil: 손대지 않은 상태로). 저장하고 팀원에게 알리고 불을 맞춘다.
    func setCampfire(lit: Bool?) {
        let flipped = PlazaCampfire.flipped(to: lit, after: campfireSwitch, now: clock())
        campfireSwitch = flipped
        preferences.campfire = flipped
        session?.updateCampfire(flipped)
        refreshCampfire()
    }

    /// 받은 스위치를 배운다. 걸러서 합친 값이 달라질 때만 저장하고 알리고 불을 맞춘다.
    private func learnCampfire(_ received: PlazaCampfireSwitch?) {
        guard let s = PlazaCampfire.accepted(received, now: clock()) else { return }
        let merged = PlazaCampfire.merged(campfireSwitch, s)
        guard merged != campfireSwitch else { return }
        campfireSwitch = merged
        preferences.campfire = merged
        session?.updateCampfire(merged)
        refreshCampfire()
    }

    /// 지난 실행에서 저장한 집중을 되살린다. 아직 안 끝났으면 창이 없어도 팀원에게 앉은 모습을 알린다. 끝났으면 지운다.
    private func restoreFocus() {
        guard let saved = preferences.focus, saved.isActive(at: clock()),
              let seat = PlazaCampfire.nearestSeat(to: saved.seat) else {
            preferences.focus = nil
            return
        }
        // 모닥불이 옮겨지기 전 버전에서 저장한 자리면 가장 가까운 새 자리로 옮겨 앉힌다(8시간 집중을 잃지 않게).
        let restored = saved.seat == seat.tile ? saved : PlazaFocus(endsAt: saved.endsAt, minutes: saved.minutes, seat: seat.tile)
        if restored != saved { preferences.focus = restored }
        focus = restored
        focusFacing = seat.facing
        session?.updateFocus(endsAt: restored.endsAt)
        session?.updatePlazaPosition(inPlaza: true, tile: seat.tile, facing: seat.facing, isWalking: false, isFlushed: false)
    }

    /// 가장 가까운 빈 자리에 앉아 집중을 시작한다. 이미 앉아 있거나 빈 자리가 없으면 아무것도 안 한다.
    func startFocus(minutes: Int) {
        guard let scene, focus == nil, !isFlagSeated, !isPaintPlaying,   // a flag game holds me on my seat; a paint game wants me on my feet
              let seat = PlazaCampfire.nearestFreeSeat(from: scene.walker.tile, occupied: scene.occupiedTiles()) else { return }
        let started = PlazaFocus(endsAt: clock().addingTimeInterval(TimeInterval(minutes * 60)), minutes: minutes, seat: seat.tile)
        focus = started
        focusFacing = seat.facing
        preferences.focus = started
        if campfireSwitch?.lit == false { setCampfire(lit: nil) }   // 꺼 둔 불도 새 집중이 다시 켠다
        session?.updateFocus(endsAt: started.endsAt)   // 자리 위치보다 먼저: 자리만 알리고 끝 시각은 빠진 접속 알림이 나가지 않게
        scene.sit(at: seat)
        sendPosition(inPlaza: true, scene: scene)
        refreshCampfire()
    }

    /// 방향키나 목록 선택으로 일어선다. 앉아 있지 않으면 아무것도 안 한다.
    func standUp() {
        guard let focus else { return }
        if !focus.isActive(at: clock()) { endFocusIfDue(); return }   // 이미 끝 시각이 지났으면 마친 것으로 센다
        let total = TimeInterval(focus.minutes * 60)
        let elapsed = total - focus.endsAt.timeIntervalSince(clock())
        endFocus(focus, completed: false, elapsedMinutes: min(focus.minutes, max(0, Int(elapsed / 60))), silently: false)
    }

    /// 끝 시각이 지났으면 끝낸다. 여러 번 불러도 한 번만 끝난다.
    func endFocusIfDue() {
        guard let focus, !focus.isActive(at: clock()) else { return }
        endFocus(focus, completed: true, elapsedMinutes: focus.minutes, silently: false)
    }

    /// 알리지도 축하하지도 않고 끝낸다.
    func endFocusSilently() {
        guard let focus else { return }
        endFocus(focus, completed: false, elapsedMinutes: focus.minutes, silently: true)
    }

    private func endFocus(_ ended: PlazaFocus, completed: Bool, elapsedMinutes: Int, silently: Bool) {
        focus = nil
        preferences.focus = nil
        session?.updateFocus(endsAt: nil)
        // 손으로 켠 불도 집중이 끝나면 집중을 따르게 돌린다. 다른 사람이 아직 집중 중이면 켜져 있다가 마지막 집중과 함께 꺼진다.
        if campfireSwitch?.lit == true { setCampfire(lit: nil) }
        if scene == nil {
            // 창이 닫혀 있는 동안 앉은 모습으로 남아 있었다. 이제 광장을 떠난 것으로 알린다.
            session?.updatePlazaPosition(inPlaza: false, tile: nil, facing: nil, isWalking: false, isFlushed: false)
        } else {
            refreshCampfire()
        }
        if completed && !silently {
            scene?.showEmote(memberID: nil, kind: .party)
            session?.sendEmote(.party, target: nil)
        }
        if !silently { onFocusEnd?(PlazaFocusEnd(minutes: ended.minutes, elapsedMinutes: elapsedMinutes, completed: completed)) }
    }

    /// 불, 타이머 글, 안내를 이 순서로 지금에 맞춘다. 끝 시각이 지나도 새 소식은 오지 않으므로 목록의 🔥집중과 작은 지도의 불도 여기서 다시 맞춘다(둘 다 바뀔 때만 쓴다).
    private func refreshCampfire() {
        guard let scene else { return }
        scene.campfireLit = isCampfireLit
        scene.setCampfireTimer(focus.map { PlazaCampfire.clock($0.endsAt.timeIntervalSince(clock())) })
        refreshHint()
        refreshRoster()
        refreshMinimap()
    }

    private func startFocusTick() {
        focusTick?.cancel()
        let sleep = focusTickSleep
        focusTick = Task { [weak self] in
            while !Task.isCancelled {
                await sleep(.seconds(1))
                guard !Task.isCancelled, let self else { return }
                self.endFocusIfDue()
                self.endMimicIfDue()
                self.endPrayedHintIfDue()
                self.tickActivity()
                self.refreshCampfire()
                self.refreshClock()
            }
        }
    }

    // MARK: - 메타몽

    var isDittoHost: Bool { dittoBrain != nil }

    private func startDittoLoop() {
        dittoLoop?.cancel()
        let sleep = dittoLoopSleep
        dittoLoop = Task { [weak self] in
            while !Task.isCancelled {
                guard let delay = self?.dittoLoopDelay() else { return }   // 기다리는 동안 self 를 붙들지 않는다
                await sleep(delay)
                guard !Task.isCancelled, let self else { return }
                self.advanceDitto(now: self.clock())
            }
        }
    }

    /// 다음 틱까지. 호스트가 걷는 중일 때만 0.05초이고, 서 있으면 두뇌의 다음 할 일까지(최대 0.25초) 잔다. 호스트가 아니면
    /// 시계가 필요 없다: 팀원 소식이 올 때마다 `observeMembers` 가 `advanceDitto` 를 부르니 호스트가 사라진 것을 놓칠 때를 위해서만 1초.
    private func dittoLoopDelay() -> Duration {
        let now = clock()
        guard let brain = dittoBrain else {
            return dittoHost() == memberID() ? Self.dittoWalkingTick : Self.dittoIdleTick
        }
        if brain.isMoving { return Self.dittoWalkingTick }
        let wait = brain.nextWake(now: now).timeIntervalSince(now)
        let ms = Int((wait * 1000).rounded(.up))
        return .milliseconds(min(max(ms, 50), 250))
    }
    private static let dittoWalkingTick = Duration.milliseconds(50)
    private static let dittoIdleTick = Duration.seconds(1)

    /// 한 걸음. 가장 작은 ID의 준비된 Mac이 호스트다. 호스트면 두뇌를 돌려 알리고, 아니면 호스트의 메타몽을 따라 그린다.
    func advanceDitto(now: Date) {
        guard let scene else { return }
        let me = memberID()
        let host = dittoHost()
        let smallerHosts = members.contains { $0.key < me && $0.value.ditto != nil }
        guard host == me, !smallerHosts else {
            dittoBrain = nil
            session?.updateDitto(ready: true, state: nil)
            showReceivedDitto(host.flatMap { members[$0]?.ditto } ?? smallestReceivedDitto())
            return
        }
        let world = dittoWorld(scene: scene, now: now)
        var brain = dittoBrain ?? PlazaDittoBrain(resuming: shownDitto, world: world, now: now,
                                                  seed: dittoSeed())
        let events = brain.tick(now: now, world: world)
        dittoBrain = brain
        if events.contains(.jumped) {
            scene.playJump(memberID: PlazaDitto.sceneKey)
            session?.sendEmote(.decoyJump, target: nil)
        }
        session?.updateDitto(ready: true, state: brain.state)
        showDitto(brain.state, change: PlazaDitto.change(from: shownDitto, to: brain.state))
        // 복사본의 장난. 복사본이 어디서 어느 쪽을 보는지 먼저 알린 뒤에 보낸다.
        for case .pranked(let id) in events {
            playDecoyTackle(on: id)
            session?.sendEmote(.decoyTackle, target: id)
        }
    }

    /// 복사본에게 밀리는 것은 이만큼에 한 번뿐이다. 호스트는 한 번 변신에 몇 번만, 2분 넘게 띄워서 보낸다.
    static let decoyTackleInterval: TimeInterval = 60
    private var lastDecoyTackleAt: Date?

    /// 런타임이 부른다. 메타몽을 돌리는 팀원이 복사본의 몸통박치기를 알렸다. 다른 팀원이 보낸 것은 버린다.
    func showDecoyTackle(from sender: String, on target: String?) {
        guard sender == dittoHost(), let target else { return }
        playDecoyTackle(on: target)
    }

    /// 복사본이 바로 옆의 `target`에게 뛰어든다. 맞은 게 나이면 반대쪽으로 한 칸 밀린다(집중, 모닥불 메뉴, 사진 모드에서는 밀리지 않는다).
    /// 복사본이 지금 보이지 않거나 그 팀원 옆에 없으면 아무것도 안 한다.
    private func playDecoyTackle(on target: String) {
        guard let scene, shownDitto?.isDecoy == true, let from = scene.dittoTile else { return }
        let isMe = target == memberID()
        guard let to = isMe ? scene.walker.tile : scene.memberTiles[target], PlazaPathfinder.isAdjacent(from, to) else { return }
        let direction = PlazaPathfinder.direction(from: from, to: to)
        scene.playTackle(by: PlazaDitto.sceneKey, on: isMe ? nil : target, direction: direction)
        guard isMe, canBePushed, !isPhotoMode else { return }
        let now = clock()
        if let last = lastDecoyTackleAt, now.timeIntervalSince(last) < Self.decoyTackleInterval { return }
        lastDecoyTackleAt = now
        scene.pushMe(direction)
    }

    /// 알리는 팀원들 가운데 가장 작은 ID의 메타몽.
    private func smallestReceivedDitto() -> PlazaDittoState? {
        members.filter { $0.value.ditto != nil }.min { $0.key < $1.key }?.value.ditto
    }

    /// 받은 메타몽을 그린다. 소식이 아직 없으면 마지막 모습 그대로 둔다. 땅이 아닌 칸과 이미 들킨 복사본은 믿지 않는다.
    private func showReceivedDitto(_ state: PlazaDittoState?) {
        guard let state, PlazaDitto.isGround(state.tile, in: map),
              !(state.isDecoy && state.since == foundDittoSince) else { return }
        showDitto(state, change: PlazaDitto.change(from: shownDitto, to: state))
    }

    /// 지금 호스트: 광장에 있고 준비됐거나 메타몽을 알리는 팀원과 나 가운데 가장 작은 ID.
    private func dittoHost() -> String? {
        let others = members.filter { $0.value.inPlaza && ($0.value.dittoReady || $0.value.ditto != nil) }.mapValues { _ in true }
        return PlazaDitto.host(me: memberID(), meReady: true, others: others)
    }

    /// 런타임이 부른다. 누군가 `copied`의 복사본을 몸통박치기로 찾았다. 지금 그 복사본이 보일 때만 받는다. 받으면 바로 메타몽 모습이라 같은 복사본의 두 번째 소식은 저절로 무시된다.
    /// 먼지와 배너를 띄우고 메타몽으로 바로 돌아간다. 호스트의 소식이 따라잡기 전의 옛 복사본은 다시 그리지 않는다.
    func showDecoyFound(from sender: String, copied: String?) {
        guard let scene, let copied, let shown = shownDitto, shown.decoyOf == copied else { return }
        foundDittoSince = shown.since
        let now = clock()
        dittoBrain?.found(now: now)
        showDitto(dittoBrain?.state ?? shown.turnedBack(now: now), change: .turnedBack(shown.tile))
        scene.showEmote(memberID: PlazaDitto.sceneKey, kind: .exclaim)
        let finder = sender == memberID() ? nickname() : members[sender]?.nickname
        if let finder { showBanner(L(.ko).plazaDecoyFound(nickname: finder)) }
    }

    /// 누가 메타몽 모습을 몸통박치기했다. 호스트만 정한다: 반은 그 팀원 반대쪽으로 통통 튕겨 나가고, 반은 쉬는 중이어도,
    /// 옆에 다른 팀원이 있어도 바로 그 팀원으로 변해 달아난다. 호스트가 아니면 호스트의 소식을 기다린다.
    private func dittoFormTackled(by sender: String) {
        guard let scene, var brain = dittoBrain else { return }
        let now = clock()
        guard brain.tackled(by: sender, now: now, world: dittoWorld(scene: scene, now: now)) != .nothing else { return }
        dittoBrain = brain
        session?.updateDitto(ready: true, state: brain.state)
        showDitto(brain.state, change: PlazaDitto.change(from: shownDitto, to: brain.state))
    }

    /// 런타임이 부른다. 호스트의 복사본이 폴짝 뛰었다. 호스트가 아닌 팀원이 보낸 것은 무시한다.
    func showDecoyJump(from sender: String) {
        guard sender == dittoHost(), shownDitto?.isDecoy == true else { return }
        scene?.stopDance(memberID: PlazaDitto.sceneKey)
        scene?.playJump(memberID: PlazaDitto.sceneKey)
    }

    private func dittoWorld(scene: PlazaScene, now: Date) -> PlazaDittoWorld {
        let myID = memberID()
        let myTile = scene.walker.tile
        var copyable: [String: TilePoint] = [:]
        var present: [String: TilePoint] = [myID: myTile]
        for m in members.values {
            guard m.inPlaza, let tile = scene.memberTiles[m.memberID] else { continue }
            present[m.memberID] = tile
            if PlazaDitto.canBeCopied(inPlaza: true, ready: m.dittoReady, isIdle: m.isIdle,
                                      isFocusing: focusRemaining(of: m.memberID) != nil, isEgg: m.character.speciesID == nil) {
                copyable[m.memberID] = tile
            }
        }
        if PlazaDitto.canBeCopied(inPlaza: true, ready: true, isIdle: session?.isIdle ?? false, isFocusing: isFocusing,
                                  isEgg: subject().speciesID == nil) {
            copyable[myID] = myTile
        }
        return PlazaDittoWorld(map: map, blocked: scene.occupiedTiles(except: PlazaDitto.sceneKey).union([myTile]),
                               copyable: copyable, present: present)
    }

    /// 장면, 그림, 작은 지도, 먼지를 한꺼번에 맞춘다. 따라 하는 팀원을 아직 모르면 그리지 않고 이전 모습으로 둔다.
    private func showDitto(_ state: PlazaDittoState?, change: PlazaDittoChange) {
        guard let scene else { return }
        guard let state else {
            shownDitto = nil
            shownDittoLook = nil
            scene.applyDitto(nil)
            refreshMinimap()
            return
        }
        let look: DittoLook
        if let id = state.decoyOf {
            if id == memberID() {
                // 내 칸은 창을 열 때 `refreshRoster` 가 이미 캐시해 두었다. 틱마다 도감을 훑지 않는다.
                look = DittoLook(name: nickname(), color: scene.nameColor,
                                 title: (myEntryCache ?? nil)?.nature.map(L(.ko).plazaNatureTitle), subject: subject(),
                                 bodySize: myBodySize)
            } else if let m = members[id], m.inPlaza {
                look = DittoLook(name: m.nickname, color: PlazaNameColor.color(forMemberID: id, chosen: m.nameColor),
                                 title: m.character.nature.map(L(.ko).plazaNatureTitle),
                                 subject: .init(speciesID: m.character.speciesID, isShiny: m.character.isShiny, form: m.character.form),
                                 bodySize: m.bodySize)
            } else {
                return
            }
        } else {
            look = DittoLook(name: L(.ko).plazaDittoName,
                             color: PlazaNameColor.color(forMemberID: PlazaDitto.sceneKey, chosen: PlazaDitto.nameHex), title: nil,
                             subject: .init(speciesID: PlazaDitto.speciesID, isShiny: false, form: nil), bodySize: 1)
        }
        if state == shownDitto, look == shownDittoLook, change == .none { return }
        shownDitto = state
        shownDittoLook = look
        scene.applyDitto(PlazaDittoShown(tile: state.tile, facing: state.facing, isWalking: state.isWalking ?? false,
                                         isRunning: state.isRunning ?? false,
                                         isBouncing: state.isBouncing == true && !state.isDecoy, name: look.name, nameColor: look.color,
                                         title: look.title, isDecoy: state.isDecoy, bodySize: look.bodySize))
        if memberSubjects[PlazaDitto.sceneKey] != look.subject {
            memberSubjects[PlazaDitto.sceneKey] = look.subject
            startMemberLoad(PlazaDitto.sceneKey, subject: look.subject)
        }
        switch change {
        case .none:
            break
        case .transformed:
            scene.stopDance(memberID: PlazaDitto.sceneKey)
            scene.playDittoPoof()
            if let id = state.decoyOf, scene.walkingToMember == id { scene.stopWalkingToMember() }
        case .turnedBack:
            scene.stopDance(memberID: PlazaDitto.sceneKey)
            scene.playDittoPoof()
            if scene.followingMember == PlazaDitto.sceneKey { scene.stopWalkingToMember() }
        }
        // 메타몽 모습도 대상이라, 그 자리에서 모습만 바뀌면 바라보는 대상은 그대로여서 안내가 저절로 다시 그려지지 않는다.
        if change != .none { refreshHint() }
        refreshMinimap()
    }

    /// 큰 소식 연출: 쓴 사람 위에 반짝임, 위쪽에 배너. 창이 닫혀 있으면(장면이 없으면) 아무것도 안 한다. 진화는 연출하지 않는다.
    func showBigEvent(_ e: TeamEvent) {
        guard let scene, e.kind.isBig else { return }
        scene.playSparkle(memberID: e.authorID == memberID() ? nil : e.authorID)
        showBanner(L(.ko).teamEventText(e))
    }

    /// A megaphone line's banner. The berry table shows no banner (§5.1): the line stays in the chat log and is read after the game.
    func showMegaphoneBanner(_ text: String) {
        guard !overlayModel.content.isGameTable else { return }
        showBanner(text)
    }

    /// 배너를 띄우고 4초 뒤 지운다. 그 사이 새 배너가 오면 새 배너가 처음부터 4초를 받는다.
    func showBanner(_ text: String, for duration: Duration = PlazaWindowController.bannerDuration) {
        guard scene != nil else { return }
        bannerTask?.cancel()
        bannerGeneration += 1
        let generation = bannerGeneration
        overlayModel.banner = text
        bannerTask = Task { [weak self] in
            guard let self else { return }
            await self.bannerSleep(duration)
            guard !Task.isCancelled, generation == self.bannerGeneration else { return }
            self.overlayModel.banner = nil
        }
    }

    /// 테스트용 읽기 전용 값.
    var banner: String? { overlayModel.banner }
    var hint: String? { overlayModel.hint }

    /// 다시 등록을 먼저 하고 값을 반영한다. 안 읽은 소식이 있으면 소식판 위에 `!`를 띄운다.
    private func observeUnread(feed: TeamFeedStore, generation: Int) {
        guard generation == unreadGeneration else { return }
        let unread = withObservationTracking {
            feed.unreadCount
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeUnread(feed: feed, generation: generation) }
        }
        scene?.setBoardMarker(visible: unread > 0)
    }

    private func sendPosition(inPlaza: Bool, scene: PlazaScene) {
        // 붉은 기운은 내 칸을 알리는 바로 그 presence 에 실린다. 온천을 나오면 같은 presence 에서 빠진다.
        let now = clock()
        let inSpring = inPlaza && PlazaMapData.map.isHotSpring(scene.walker.tile)
        if soak.update(inSpring: inSpring, now: now) { armSoak() }
        let flushed = inSpring && soak.isFlushed(now: now)
        scene.setMyFlushed(flushed)
        session?.updatePlazaPosition(inPlaza: inPlaza, tile: scene.walker.tile, facing: scene.walker.facing,
                                     isWalking: scene.walker.isWalking, isRunning: scene.walker.isRunning, isFlushed: flushed)
    }

    /// 마감 하나를 건다(이전 것은 취소). 마감이 없으면(온천을 나왔으면) 아무것도 걸지 않는다.
    private func armSoak() {
        soakTask?.cancel()
        soakTask = nil
        guard let deadline = soak.deadline else { return }
        let wait = max(0, Int((deadline.timeIntervalSince(clock()) * 1000).rounded(.up)))
        let sleep = soakSleep
        soakTask = Task { [weak self] in   // 기다리는 동안 self 를 붙들지 않는다
            await sleep(.milliseconds(wait))
            guard !Task.isCancelled, let self else { return }
            self.flushIfDue()
        }
    }

    private func flushIfDue() {
        if soak.isFlushed(now: clock()) {
            scene?.setMyFlushed(true)
            session?.updateFlushed(true)
        } else if soak.deadline != nil {
            // 시계가 뒤로 갔다: 시작 시각이 지금보다 뒤면 지금부터 3분을 다시 센다(되돌린 시간만큼 늦어지지 않는다). 아니면 남은 만큼 기다린다.
            _ = soak.update(inSpring: true, now: clock())
            armSoak()
        }
    }

    /// 팀이 정한 밝은 시간대와 계절을 장면과 지도에 넣는다. 정한 적이 없으면 기본값.
    func applySchedule() {
        let current = schedule()
        let core = current?.coreTime ?? .standard

        if minimap.coreTime != core { minimap.coreTime = core }
        scene?.coreTime = core
        scene?.seasonChoice = current?.season ?? .winter
        refreshClock()
    }

    /// The clock's text for now. The panel renders only when it changed, so the 1 s tick renders it once a minute.
    private func refreshClock() {
        clockPanel.update(PlazaDaylight.clockText(clock(), core: minimap.coreTime))
        minimapPanel.update(date: clock())
    }

    /// 작은 지도의 점과 보이는 영역을 지금 상태로 맞춘다.
    private func refreshMinimap() {
        guard let scene else { return }
        var dots = members.values.sorted { $0.memberID < $1.memberID }.compactMap { m -> PlazaMinimapModel.Dot? in
            guard let tile = scene.memberTiles[m.memberID] else { return nil }
            return .init(id: m.memberID, tile: tile, color: scene.memberNameColor(m.memberID) ?? PlazaNameColor.palette[0],
                         isMe: false, isAway: m.isIdle, hasBomb: gameView.holder == m.memberID, game: gameView.mark(of: m.memberID))
        }
        if shownDitto?.isDecoy == true, let tile = scene.dittoTile, let color = scene.memberNameColor(PlazaDitto.sceneKey) {
            dots.append(.init(id: PlazaDitto.sceneKey, tile: tile, color: color, isMe: false, isAway: false))
        }
        dots.append(.init(id: memberID(), tile: scene.walker.tile, color: scene.nameColor, isMe: true, isAway: false,
                          hasBomb: gameView.holder == memberID(), game: gameView.mark(of: memberID())))
        if dots != minimap.dots { minimap.dots = dots }
        if scene.visibleWorldRect != minimap.view { minimap.view = scene.visibleWorldRect }
        if scene.itemTile != minimap.item { minimap.item = scene.itemTile }
        let fire = isCampfireLit ? map.campfireTiles.first : nil
        if fire != minimap.campfire { minimap.campfire = fire }
    }

    /// 테스트용 읽기 전용 값.
    var minimapDots: [PlazaMinimapModel.Dot] { minimap.dots }
    var minimapView: CGRect { minimap.view }
    var minimapCoreTime: PlazaCoreTime { minimap.coreTime }
    var minimapCampfire: TilePoint? { minimap.campfire }

    /// 직전에 본 내 자리비움. 자리비움이 막 시작됐을 때만 춤을 멈추려고 기억한다.
    private var wasIdle = false

    /// 다시 등록을 먼저 하고 값을 반영한다(그 사이 변경을 놓치지 않는다). 세대가 바뀌었으면 끝낸다.
    private func observeMembers(session: TeamSession, generation: Int) {
        guard generation == membersGeneration else { return }
        // 목록은 끊긴 팀원(잠)과 내 자리비움도 보므로 함께 지켜본다.
        let current = withObservationTracking {
            _ = session.asleepMembers
            _ = session.isIdle
            return session.members
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeMembers(session: session, generation: generation) }
        }
        members = current
        pushRivals()
        if session.isIdle && !wasIdle { scene?.stopDance(memberID: nil) }   // 자리비움이 되는 순간만(돌아온 뒤 새 춤은 건드리지 않는다)
        wasIdle = session.isIdle
        if let followed = scene?.followingMember, focusRemaining(of: followed) != nil { scene?.stopWalkingToMember() }
        for s in current.values.compactMap(\.campfire) { learnCampfire(s) }
        applyMembersToScene()
        endMimicIfDue()
        refreshMyLook()
        refreshCampfire()
        // 팀원 소식(들어옴·나감·위치·메타몽)이 올 때마다 메타몽도 따라간다. 루프가 돌기 전(광장을 여는 중)에는 건드리지 않는다.
        if dittoLoop != nil { advanceDitto(now: clock()) }
        if gameLoop != nil { advanceGame() }
    }

    /// A disguise runs out on its own, with no news from the teammate. The 1 s tick calls this: redraw when who is
    /// drawn as whom has changed.
    func endMimicIfDue() {
        guard scene != nil else { return }
        if let mine = myMimic,
           PlazaMimic.isOver(since: mine.since, now: clock(), targetInPlaza: realLook(of: mine.of) != nil,
                             amDitto: PlazaMimic.isDitto(speciesID: subject().speciesID)) {
            endMimic()
        }
        if mimicTargets() != shownMimics { applyMembersToScene() }
        if myMimic != nil { refreshHint() }   // the time left counts down
    }

    /// Who I am disguised as and since when, nil while I am myself.
    private var myMimic: (of: String, since: Date)?
    /// The look I am drawn with while disguised.
    private var myShownLook: PlazaMimicLook?
    var mimicking: String? { myMimic?.of }
    var myShownSubject: CompanionStore.RepresentativeSubject { myShownLook?.subject ?? subject() }

    private func beginMimic(as id: String) {
        if scene?.walkingToMember == id { scene?.stopWalkingToMember() }   // also a follow
        myMimic = (id, clock())
        session?.updateMimic(id)
        refreshMyLook()
        refreshHint()
    }

    private func endMimic() {
        guard myMimic != nil else { return }
        myMimic = nil
        session?.updateMimic(nil)
        refreshMyLook()
        refreshHint()
    }

    /// Follows the copied member's changes; reloads my sprite only when the drawn species changed.
    private func refreshMyLook() {
        let look = myMimic.flatMap { realLook(of: $0.of) }
        guard look != myShownLook else { return }
        let oldSubject = myShownSubject
        myShownLook = look
        scene?.setMyDisguise(look)
        if myShownSubject != oldSubject { Task { await refreshCharacter() } }
    }

    /// A member's real look, never a disguise: me, or a member in the plaza. Never an egg: a Ditto can't copy one.
    private func realLook(of id: String) -> PlazaMimicLook? {
        if id == memberID() {
            guard subject().speciesID != nil else { return nil }
            return PlazaMimicLook(memberID: id, name: nickname(), nameHex: PlazaNameColor.hex(forMemberID: id, chosen: nameColor()),
                                  nature: (myEntryCache ?? nil)?.nature, subject: subject())
        }
        guard let m = members[id], m.inPlaza, m.character.speciesID != nil else { return nil }
        return PlazaMimicLook(memberID: id, name: m.nickname, nameHex: PlazaNameColor.hex(forMemberID: id, chosen: m.nameColor),
                              nature: m.character.nature,
                              subject: .init(speciesID: m.character.speciesID, isShiny: m.character.isShiny, form: m.character.form))
    }

    /// Who each member is drawn as. Only members in the plaza (and me) can be copied, and never an egg: this must stay
    /// consistent with `realLook`, or the 1 s tick redraws every second.
    private func mimicTargets() -> [String: String] {
        var inPlaza = Set(members.values.filter { $0.inPlaza && $0.character.speciesID != nil }.map(\.memberID))
        if subject().speciesID != nil { inPlaza.insert(memberID()) }
        let now = clock()
        var targets: [String: String] = [:]
        for m in members.values {
            if let target = PlazaMimic.shownTarget(of: m, now: now, inPlaza: inPlaza) { targets[m.memberID] = target }
        }
        return targets
    }

    private func applyMembersToScene() {
        guard let scene else { return }
        learnTaken(members.values.compactMap(\.takenItemSlot))
        for b in members.values.compactMap(\.iceBreak) {
            // 내 쪽에서 곧 닿을 점프가 알린 깨짐은 그 착지에서 배운다.
            if let accepted = PlazaIce.accepted(b, now: clock(), ponds: Self.icePonds), scene.isIceLandingQueued(accepted) { continue }
            learnIceBreak(b)
        }
        let list = members.values.sorted { $0.memberID < $1.memberID }
        let targets = mimicTargets()
        let looks = targets.compactMapValues(realLook(of:))
        scene.applyMembers(list.map {
            let look = looks[$0.memberID]
            return PlazaSceneMember(memberID: $0.memberID, nickname: look?.name ?? $0.nickname, isAway: !$0.inPlaza, tile: $0.tile,
                                    facing: $0.facing ?? .down, isWalking: $0.isWalking, isIdle: $0.isIdle,
                                    nameColor: look?.nameHex ?? $0.nameColor,
                                    isRunning: $0.isRunning, isDiving: $0.isDiving, evolutionStage: $0.evolutionStage,
                                    nature: look != nil ? look?.nature : $0.character.nature, bodySize: $0.bodySize,
                                    isFlushed: $0.isFlushed)
        })
        let shown = targets.filter { looks[$0.key] != nil }
        for (id, target) in shown where shownMimics[id] != target {
            if let walking = scene.walkingToMember, walking == id || walking == target { scene.stopWalkingToMember() }
        }
        shownMimics = shown
        refreshMinimap()
        let ids = Set(members.keys)
        for id in memberSubjects.keys where !ids.contains(id) && id != PlazaDitto.sceneKey {
            memberSubjects[id] = nil
            memberLoadTokens[id] = nil
            memberFrames[id] = nil
            memberLoadTasks.removeValue(forKey: id)?.cancel()
        }
        for m in list {
            let subject = looks[m.memberID]?.subject ?? CompanionStore.RepresentativeSubject(
                speciesID: m.character.speciesID, isShiny: m.character.isShiny, form: m.character.form)
            guard memberSubjects[m.memberID] != subject else { continue }
            memberSubjects[m.memberID] = subject
            startMemberLoad(m.memberID, subject: subject)
        }
    }

    /// 앞모습은 받을 때까지, 뒷모습은 `backRetryLimit`번까지 다시 묻는다.
    private static func shouldRetry(_ frames: PlazaCharacterFrames, attempt: Int) -> Bool {
        frames.isPlaceholder || (frames.backIsFront && attempt < backRetryLimit)
    }

    /// 재시도 대기 중에는 컨트롤러를 붙들지 않는다(약한 참조). 붙들면 그림이 영영 안 오는 동안 컨트롤러가 닫혀도 안 죽고
    /// 광장 틱이 남의 테스트·옛 클로저를 계속 부른다.
    private func startMemberLoad(_ id: String, subject: CompanionStore.RepresentativeSubject, attempt: Int = 0) {
        nextLoadToken += 1
        let token = nextLoadToken
        memberLoadTokens[id] = token
        memberLoadTasks[id]?.cancel()
        memberLoadTasks[id] = Task { [weak self, sleep = spriteRetrySleep] in
            guard await self?.loadMemberFrames(id, subject: subject, token: token, attempt: attempt) == true else { return }
            await sleep(Self.spriteRetryDelay)
            guard !Task.isCancelled, let self, self.memberLoadTokens[id] == token, self.memberSubjects[id] == subject else { return }
            self.startMemberLoad(id, subject: subject, attempt: attempt + 1)
        }
    }

    /// 다시 물어야 하면 true.
    private func loadMemberFrames(_ id: String, subject: CompanionStore.RepresentativeSubject, token: Int, attempt: Int) async -> Bool {
        let frames = await loader.frames(for: subject)
        guard memberLoadTokens[id] == token, let scene else { return false }
        scene.setMemberFrames(id, frames)
        memberFrames[id] = frames
        raceScene?.setRivalFrames(id, frames)
        recordAppliedLoad(id, speciesID: subject.speciesID)
        return Self.shouldRetry(frames, attempt: attempt)
    }

    /// Test-only log of applied sprite loads, capped so it can't grow while the plaza stays open.
    func recordAppliedLoad(_ id: String, speciesID: Int?) {
        appliedMemberLoads.append((id, speciesID))
        if appliedMemberLoads.count > Self.appliedMemberLoadLimit { appliedMemberLoads.removeFirst(appliedMemberLoads.count - Self.appliedMemberLoadLimit) }
    }
    private static let appliedMemberLoadLimit = 64

    func appliedMemberSpecies(_ id: String) -> [Int?] { appliedMemberLoads.filter { $0.id == id }.map(\.speciesID) }

    /// 지금 대표 포켓몬 그림을 다시 받아 장면에 넣는다. 장면이 없으면 아무것도 안 한다.
    func refreshCharacter() async {
        await loadCharacter(attempt: 0)
    }

    private func loadCharacter(attempt: Int) async {
        guard let current = scene else { return }
        endMimicIfDue()
        redrawCopiesOfMe()
        // 그림 로딩을 기다리지 않고 바로 반영한다(알이면 지금 걷는 칸만 마치고 선다).
        current.canWalk = subject().speciesID != nil
        current.myEvolutionStage = evolutionStage()
        refreshGeneration += 1
        let generation = refreshGeneration
        applyDiveLimit(generation: generation, speciesID: subject().speciesID)
        let frames = await loader.frames(for: myShownSubject)
        // 기다리는 동안 닫혔거나 더 새 요청이 있었으면 버린다.
        guard generation == refreshGeneration, let scene else { return }
        scene.setCharacter(frames)
        lastCharacter = frames
        raceScene?.setCharacter(frames)
        // 내 보이는 그림이 오는 유일한 길이다. 처음·재시도·종 바뀜·변장 시작과 끝이 모두 여기를 지난다.
        myBodySize = PlazaBodySize.size(of: frames) ?? 1
        scene.myBodySize = myBodySize
        session?.updateBodySize(myBodySize)
        if Self.shouldRetry(frames, attempt: attempt) {
            Task { [weak self, sleep = spriteRetrySleep] in
                await sleep(Self.spriteRetryDelay)
                guard !Task.isCancelled, let self, generation == self.refreshGeneration else { return }
                await self.loadCharacter(attempt: attempt + 1)
            }
        }
    }

    /// 봄·여름에 던질 아이템 그림을 장면에 넘긴다: 이미 받은 것은 바로, 아닌 것은 받아서. 받지 못하면 번들 그림 그대로이고,
    /// 광장을 다시 열 때 다시 받아 본다.
    private func applyThrowItems(to s: PlazaScene) {
        for season in PlazaSeason.allCases {
            if let balls = throwBalls[season] { s.setItemBalls(balls, for: season); continue }
            guard let name = PlazaThrowItems.itemName(season) else { continue }
            Task { [weak self] in
                guard let self, let item = await throwItem(name) else { return }
                let balls = PlazaThrowItems.balls(season, item: item)
                guard !balls.isEmpty else { return }
                throwBalls[season] = balls
                scene?.setItemBalls(balls, for: season)
            }
        }
    }

    /// 종의 타입으로 잠수 한도를 정한다. 더 새 요청이나 닫기가 세대를 올렸으면 낡은 결과를 버린다.
    private func applyDiveLimit(generation: Int, speciesID: Int?) {
        guard let speciesID else { scene?.diveLimit = PlazaPond.diveLimit(types: nil); return }
        Task { [weak self] in
            guard let self else { return }
            let types = await pokemonTypes(speciesID)
            guard generation == refreshGeneration, let scene else { return }
            scene.diveLimit = PlazaPond.diveLimit(types: types)
        }
    }

    func refreshNickname() {
        scene?.setNickname(nickname())
        refreshMyEntry()
        redrawCopiesOfMe()
    }

    /// A teammate drawn as me shows my look on my screen too: redraw when my own look changed, without waiting for their update.
    private func redrawCopiesOfMe() {
        if shownMimics.values.contains(memberID()) { applyMembersToScene() }
    }

    /// 내 칸은 도감 전체를 훑어 만들므로 캐시한다. 내 쪽이 바뀔 때(`refreshMyEntry`)와 창을 열 때만 다시 만든다.
    private var myEntryCache: PlazaRosterEntry??

    /// 내 대표·닉네임이 바뀌었을 때 내 칸을 다시 만들어 목록에 넣는다.
    func refreshMyEntry() {
        myEntryCache = nil
        refreshRoster()
    }

    /// 목록을 다시 만든다. 내 칸은 캐시를 쓴다. 창이 닫혀 있으면 아무것도 안 한다.
    func refreshRoster() {
        guard isWindowOpen || scene != nil else { return }
        let me = myEntryCache ?? myRosterEntry()
        myEntryCache = .some(me)
        scene?.setNature(me?.nature)
        let next = PlazaRoster.entries(me: me, meIsIdle: session?.isIdle ?? false, meIsFocusing: isFocusing, myActivity: activity,
                                       members: Array(members.values),
                                       asleep: session.map { Array($0.asleepMembers.values) } ?? [], now: clock())
        if next != rosterModel.entries { rosterModel.entries = next }
    }

    /// 테스트용 읽기 전용 값.
    var rosterEntries: [PlazaRosterEntry] { rosterModel.entries }
    var rosterIsAnimating: Bool { rosterModel.isAnimating }

    // MARK: - Obstacle race (solo, and the team's)

    /// The race that has the stage; the plaza's scene waits under it, unseen. A solo race sends nothing to teammates.
    private(set) var raceScene: PlazaRaceScene?
    var isRacing: Bool { raceScene != nil }
    /// Made once and kept for the app's life, like the map image.
    private var raceArt: PlazaRaceArt?
    /// The race boxes' picture (`PlazaRace.boxPicture`), asked for once per controller and handed to every race scene.
    private var raceBoxPicture: PlazaImage?
    private var raceBoxPictureLoading = false
    /// The picture last loaded, for a race that starts after it.
    private var lastCharacter: PlazaCharacterFrames?
    /// The game and round the scene on the stage belongs to; nil for a solo race.
    private var teamRace: (game: String, round: Int)?
    /// The rivals last given to the scene, so an unchanged list does not lay the course out again.
    private var shownRivals: [PlazaRaceRival]?
    /// The final board's seconds on screen: only the steps while the HUD renders add to it. `last` is the previous step's time.
    private var raceFinalSeen: (game: String, last: Date, shown: TimeInterval)?

    private func makeRaceArt() -> PlazaRaceArt? {
        if let raceArt { return raceArt }
        guard let art = PlatformPlaza.tileSheet().flatMap({ PlazaRaceArt(sheet: $0, iceGloss: Self.iceArt().gloss) }) else {
            AppLog.write("plaza race: no tile sheet, no race")
            return nil
        }
        raceArt = art
        return art
    }

    func startSoloRace(seed: UInt64 = .random(in: .min ... .max)) {
        guard let scene, flagPlay == nil, let art = makeRaceArt() else { return }   // a flag game has the stage
        endRace()
        let race = PlazaRaceScene(course: .make(seed: seed, round: 1), art: art, stage: scene.stage, nickname: nickname(),
                                  color: PlazaNameColor.color(forMemberID: memberID(), chosen: nameColor()),
                                  uptime: uptime, reduceMotion: PlatformPlaza.reduceMotion())
        race.onAgain = { [weak self] newCourse in self?.startSoloRace(seed: newCourse ? .random(in: .min ... .max) : seed) }
        race.onExit = { [weak self] in self?.endRace() }
        presentRace(race, runningAt: nil)
    }

    /// The game id the fixture's scene and its rivals' runs carry.
    static let raceFixtureGame = "fixture-race"

    /// The Windows selftest's race (and its Mac test): a team scene of `seed`'s round 1 running at once (`presentRace(_:runningAt: uptime())`),
    /// me in seat 0 of `rivals.count + 1`, `rivals` set as given, the plaza's season ball for V. No game is behind it and `teamRace` stays nil,
    /// so game steps leave it, `onSignal`/`onRun` are nil (nothing reaches the session), and `endRace()` ends it. Nothing without a scene or a tile sheet.
    func startRaceFixtureForTesting(seed: UInt64, rivals: [PlazaRaceRival]) {
        guard let scene, let art = makeRaceArt() else { return }
        endRace()
        let race = PlazaRaceScene(course: .make(seed: seed, round: 1), art: art, stage: scene.stage, nickname: nickname(),
                                  color: PlazaNameColor.color(forMemberID: memberID(), chosen: nameColor()),
                                  uptime: uptime, reduceMotion: PlatformPlaza.reduceMotion(),
                                  mode: .team(game: Self.raceFixtureGame, round: 1, seat: 0, players: rivals.count + 1, stage: evolutionStage()),
                                  me: memberID())
        race.onCloseResult = { [weak self] in self?.endRace() }
        race.onChat = { [weak self] in self?.openChat() }
        race.setThrowBall(scene.currentBall)
        presentRace(race, runningAt: uptime())
        race.setRivals(rivals)
    }

    /// The one place a race takes the stage. The first one of a race clears the plaza's screen; a later round's scene only replaces the one before.
    /// `zero`: the uptime at which its run starts (nil: after its own countdown).
    private func presentRace(_ race: PlazaRaceScene, runningAt zero: TimeInterval?) {
        guard let scene else { return }
        if let old = raceScene {
            old.releaseAllKeys()
            old.leaveStage()
        } else {
            // A countdown under way ends here: no photo, no countdown pill, no flash on the frozen plaza.
            groupPhoto?.task.cancel()
            groupPhoto = nil
            overlayModel.countdown = nil
            if isPhotoMode { scene.exitPhotoMode() }
            chatInput.close()
            closeTable()
            if overlayModel.content != .none { closeOverlay() }
            scene.releaseAllKeys()
            hud.suppressed = Set(PlazaPanelID.stackOrder)   // after the table, which clears it
        }
        race.onCloseRequest = { [weak self] in self?.shell.requestClose() }
        raceScene = race   // before `lendStage`: the flights it lands are dropped, not pushed
        scene.lendStage()
        if let lastCharacter { race.setCharacter(lastCharacter) }
        race.setBoxPicture(raceBoxPicture)
        loadRaceBoxPicture()
        race.takeStage(runningAt: zero)
        if !chatInput.isOpen { shell.focusScene() }   // an open field keeps its focus
    }

    /// Asks for the box picture while none is here; the scene on the stage gets it when it arrives. Like the chip's picture, never bundled.
    private func loadRaceBoxPicture() {
        guard raceBoxPicture == nil, !raceBoxPictureLoading else { return }
        raceBoxPictureLoading = true
        Task { [weak self] in
            guard let self else { return }
            let item = await throwItem(PlazaRace.boxItem)
            raceBoxPictureLoading = false
            if let item, let picture = PlazaRace.boxPicture(item) {
                raceBoxPicture = picture
                raceScene?.setBoxPicture(picture)
            }
        }
    }

    func endSoloRace() { endRace() }

    /// Gives the plaza its stage back. `automatic`: the board closed on its own, so Space and Esc are dropped for a second.
    func endRace(automatic: Bool = false) {
        guard let race = raceScene else { return }
        // The result a racer read on the final board, now as the banner a watcher got when it ended.
        let ended = teamRace.flatMap { team in game.state.flatMap { $0.id == team.game && $0.endedAt != nil && game.lostConnection != $0.id ? $0 : nil } }
        race.releaseAllKeys()
        race.leaveStage()
        raceScene = nil
        teamRace = nil
        raceResultlessEndSince = nil
        shownRivals = nil
        raceFinalSeen = nil
        scene?.takeStage()
        hud.suppressed = []
        if !chatInput.isOpen { shell.focusScene() }   // an open field keeps its focus
        if automatic { tableAutoClosedAt = uptime() }
        if let ended { showBanner(raceResultBanner(ended)) }
    }

    // MARK: - Flag game (solo)

    /// The flag game that holds the plaza's camera and keys; nil outside one. A solo game sends nothing to teammates.
    private(set) var flagPlay: PlazaFlagPlay?
    /// Seated at a flag game as a player: held on my seat, not pushed, pulled or walked away.
    var isFlagSeated: Bool { flagPlay?.isPlayer == true }
    private var flagArt: PlazaFlagArt?
    /// The team game the shown play belongs to; nil for the solo try.
    private var teamFlagGame: String?
    /// The paint game whose first tile (the one I stand on when my play clock reaches 0) I already reported.
    private var paintStandReported: String?
    /// My uptime when I first held the play of an ended game whose copy had no results (an old app's relay).
    private var flagResultlessEndSince: TimeInterval?
    /// The same for a race whose end came without its payload.
    private var raceResultlessEndSince: TimeInterval?
    private static let flagResultWait: TimeInterval = 5

    private func makeFlagArt() -> PlazaFlagArt? {
        if let flagArt { return flagArt }
        guard let art = PlatformPlaza.tileSheet().flatMap({ PlazaFlagArt(sheet: $0) }) else {
            AppLog.write("plaza flags: no tile sheet, no game")
            return nil
        }
        flagArt = art
        return art
    }

    /// Hidden dev start (--flags-solo): me in seat 3 against seven bots.
    /// `pictures` nil: load Mr. Mime and the bots' species. Given: the caller and every bot wear it and nothing is loaded (the Windows selftest's FIXTURE blocks, R10).
    func startFlagSolo(seed: UInt64 = .random(in: .min ... .max), pictures: PlazaCharacterFrames? = nil) {
        guard let scene else { AppLog.write("plaza flags: no plaza, no game"); return }
        guard flagPlay == nil, !isRacing else { AppLog.write("plaza flags: a game or a race is already running"); return }
        guard subject().speciesID != nil else { AppLog.write("plaza flags: an egg cannot play"); return }
        guard !(game.isPlayer && game.state?.endedAt == nil) else { AppLog.write("plaza flags: a lobby game is running"); return }   // the lobby's table game is mine to play
        guard let art = makeFlagArt() else { return }
        if game.phase(now: clock()) == .recruiting {   // a try and a lobby cannot both be mine: step out of the one that recruits
            let present = gamePresent
            stepGame { game, now in if game.isHost { game.leave(now: now, present: present) } else { game.answer(join: false, now: now) } }
        }
        let play = PlazaFlagPlay.solo(seed: seed, me: (id: memberID(), name: nickname()), scene: scene, art: art,
                                      uptime: uptime, reduceMotion: PlatformPlaza.reduceMotion())
        presentFlagPlay(play, zero: nil, pictures: pictures)
    }

    /// The one place a play takes the plaza (solo, team player, watcher): the start chores, the hooks, the seat and the pictures.
    /// A team play's `teamFlagGame` is set by the caller before this, so that the seat reaches teammates.
    private func presentFlagPlay(_ play: PlazaFlagPlay, zero: TimeInterval?, pictures: PlazaCharacterFrames? = nil) {
        guard let scene else { return }
        if play.isPlayer {   // a watcher keeps whatever it was doing: its plaza, its keys and its photo
            groupPhoto?.task.cancel()
            groupPhoto = nil
            overlayModel.countdown = nil
            if isPhotoMode { scene.exitPhotoMode() }
            closeTable()
            if overlayModel.content != .none { closeOverlay() }
            if isFocusing { endFocusSilently() }
        }
        flagPlay = play   // before `start()`: its teleport meets the position guard
        if play.isPlayer { hud.suppressed = [.shortcuts] }
        play.onHintChange = { [weak self] in self?.refreshHint() }
        play.onEnded = { [weak self] text in self?.showBanner(text, for: .milliseconds(PlazaFlag.endShow)) }
        play.onFinished = { [weak self] in self?.endFlagGame() }
        play.start(zero: zero)
        refreshHint()
        if let pictures {
            play.show.setCallerFrames(pictures)
            for seat in play.seats { if case .bot(let actor, _) = seat.kind { actor.setFrames(pictures) } }
        } else {
            play.loadPictures(with: loader)
        }
    }

    func endFlagGame() {
        guard let play = flagPlay else { return }
        play.stop()
        flagPlay = nil
        teamFlagGame = nil
        flagResultlessEndSince = nil
        hud.suppressed = []
        refreshHint()
        if let scene { sendPosition(inPlaza: true, scene: scene) }
        refreshMinimap()   // the camera went back to following me
        if !chatInput.isOpen { shell.focusScene() }   // an open field keeps its focus
    }

    /// 마지막 칸을 저장하고 장면과 창 내용을 해제해 그리기를 멈춘다.
    func handleClose() {
        endSoloRace()   // the plaza gets its stage back first, so it closes as it always does
        endFlagGame()
        lastCharacter = nil
        logState("closing")   // 멈춘 광장을 닫아 되살리는 순간의 상태
        if scene?.isDiving == true { scene?.setDiving(false) }
        session?.updateDiving(false)
        renderWatchdog?.cancel()
        renderWatchdog = nil
        focusTick?.cancel()
        focusTick = nil
        soakTask?.cancel()
        soakTask = nil
        soak = PlazaSoak()
        // The minimap's full-size tree-baked map is not kept while the plaza is closed; the next open bakes it again.
        minimap.seasonMapImage = nil
        Self.cachedMinimapImage = nil
        dittoLoop?.cancel()
        dittoLoop = nil
        leaveGame()
        dittoBrain = nil
        foundDittoSince = nil
        foundMimics = [:]
        shownDitto = nil
        shownDittoLook = nil
        session?.updateDitto(ready: false, state: nil)
        myMimic = nil
        myShownLook = nil
        session?.updateMimic(nil)
        chatInput.close()
        if overlayModel.content == .board { feed?.markAllRead() }
        persistState()
        bannerTask?.cancel()
        bannerTask = nil
        bannerGeneration += 1
        overlayModel.banner = nil
        groupPhoto?.task.cancel()
        groupPhoto = nil
        overlayModel.countdown = nil
        unreadGeneration += 1
        if let scene, session != nil {
            // 앉아 있으면 창을 닫아도 팀원에게는 그 자리에 앉은 채로 남는다.
            if let focus {
                session?.updatePlazaPosition(inPlaza: true, tile: focus.seat, facing: focusFacing, isWalking: false, isFlushed: false)
            } else {
                session?.updatePlazaPosition(inPlaza: false, tile: nil, facing: nil, isWalking: false, isFlushed: false)
            }
            scene.onLocalPositionChange = nil
        }
        membersGeneration += 1
        overlayGeneration += 1
        overlayModel.content = .none
        overlayModel.hint = nil
        overlayModel.isPhotoMode = false
        members = [:]
        memberSubjects = [:]
        shownMimics = [:]
        memberLoadTokens = [:]
        for task in memberLoadTasks.values { task.cancel() }
        memberLoadTasks = [:]
        appliedMemberLoads = []
        if let scene {
            scene.releaseAllKeys()
            scene.onIceChange = nil
            scene.isPaused = true   // 기다리던 내 깨짐이 닿으며 배운다
            scene.onIceLanding = nil
            preferences.activity = activity   // 방금 닿은 내 깨짐과 쌓인 시간까지
            pendingBreaks = []
            scene.onZoomChange = nil
            scene.onCloseRequest = nil
            scene.onEmoteKey = nil
            scene.onInteractKey = nil
            scene.onPhotoKey = nil
            scene.onPhotoModeChange = nil
            scene.onJumpKey = nil
            scene.onGreetKey = nil
            scene.onTackleKey = nil
            scene.onSnowballKey = nil
            scene.onDragKey = nil
            scene.onGroupPhotoKey = nil
            scene.onGameKey = nil
            scene.onFireworkKey = nil
            scene.onPrayKey = nil
            scene.onDanceRound = nil
            scene.isFocusing = { false }
            scene.onItemPickup = nil
            scene.onItemChange = nil
            scene.onFrameClockStall = nil
            scene.onChatKey = nil
            scene.onOverlayKey = nil
            scene.onWalkKey = nil
            scene.onInteractionTargetChange = nil
            scene.isOverlayOpen = false
        }
        renderLoop = nil
        scene = nil   // the shell stops presenting first (`scene`'s willSet)
        rosterModel.entries = []
        rosterModel.page = 0
        rosterModel.isAnimating = true
        myEntryCache = nil
        refreshGeneration += 1
        shell.dismantle()
        hud.isRendering = true   // the next window starts drawing, as its render loop does (the old window has let go)
        isWindowOpen = false
    }

    /// 장면이 있으면 지금 칸을 저장한다. 아무것도 해제하지 않는다(앱 종료 때도 부른다).
    /// 창이 있으면 닫는다(`performClose`). 팀 준비가 풀릴 때 부른다.
    func closeIfOpen() {
        shell.requestClose()
    }

    func persistState() {
        if let scene { preferences.saveLastTile(scene.walker.tile) }
    }

    /// 최소화·완전히 가려진 동안은 그리지 않는다.
    func setRendering(visible: Bool) {
        rosterModel.isAnimating = visible
        renderLoop?.isPaused = !visible
        hud.isRendering = visible   // hidden: no panel renders; shown: the panels that changed render once
        game.berrySeen(at: visible ? uptime() : nil)   // a window shown again stamps its five at that moment
        syncBerryTable(now: clock())
        syncChipTable(now: clock())
        syncAuctionTable(now: clock())
        guard let scene else { return }
        if !visible { scene.releaseAllKeys(); raceScene?.releaseAllKeys() }
        raceScene?.setShown(visible)
        // 가려진 동안은 장면이 돌지 않아 잠수 제한 시간이 흐르지 않는다. 숨기면 잠수를 끝낸다.
        if !visible, scene.isDiving {
            scene.setDiving(false)
            session?.updateDiving(false)
        }
        scene.isPaused = !visible
        logState("rendering visible=\(visible)")
    }

    /// 광장이 멈추는 문제를 진단하려고, 그리기를 멈추거나 되살릴 때와 창이 키 창이 되거나 물러날 때 상태를 한 줄씩 남긴다.
    /// 상태 값만 남기고 내용은 남기지 않는다. `updates`는 장면이 돈 횟수라, 두 줄 사이에 늘지 않으면 장면이 멈춘 것이다.
    /// `t`는 마지막 프레임 시계라, `updates`는 늘어도 `t`가 그대로면 장면은 도는데 시계가 멈춘 것이다. 닫을 때와
    /// 시계가 2초 넘게 멈추거나 다시 흐를 때도 한 줄 남긴다.
    var stateLog: (String) -> Void = { AppLog.write($0) }

    private func logState(_ event: String) {
        func text(_ b: Bool?) -> String { b.map { "\($0)" } ?? "-" }
        let window = shell.diagnostics
        stateLog("plaza \(event): occlusionVisible=\(text(window.occlusionVisible)) "
            + "key=\(text(window.isKey)) viewPaused=\(text(renderLoop?.isPaused)) "
            + "scenePaused=\(text(scene?.isPaused)) updates=\(scene?.updateCount ?? 0) "
            + "t=\(scene?.lastFrameTime.map { String(format: "%.2f", $0) } ?? "-")")
    }

    /// 그리기를 켜 둔 동안 이만큼마다 장면이 돌았는지 본다.
    static let renderCheckInterval: Duration = .seconds(1)
    private var renderWatchdog: Task<Void, Never>?
    private var lastRenderCheckCount: Int?
    private weak var lastRenderCheckOwner: AnyObject?
    private var renderKicks = 0

    /// 창을 열면 그리기 감시를 시작하고 닫을 때 멈춘다. 다시 열면 새 장면이라 지난 확인 값을 버린다.
    func startRenderWatchdog() {
        renderWatchdog?.cancel()
        lastRenderCheckCount = nil
        renderKicks = 0
        let sleep = renderCheckSleep
        renderWatchdog = Task { [weak self] in
            while !Task.isCancelled {
                await sleep(Self.renderCheckInterval)
                guard !Task.isCancelled, let self else { return }
                self.checkRendering()
            }
        }
    }

    /// 그리기를 켜 두었는데 지난 확인 뒤로 장면이 한 번도 돌지 않았으면 일시정지했다 다시 풀어 깨운다.
    /// SpriteKit은 일시정지를 풀 때 화면 신호를 다른 큐에서 비동기로 다시 켜는데, 가끔 신호가 꺼진 채 남는다. 그러면
    /// `isPaused`는 false인데 `update`가 불리지 않아 아무도 움직이지 않고, 같은 값을 다시 넣어도 SpriteKit은 아무것도
    /// 하지 않는다. 창이 다시 가려졌다 보여 일시정지를 한 번 더 오가야 돌아왔다. 창 크기를 바꾸는 동안에는 SpriteKit이
    /// 일부러 그리지 않으므로 보지 않는다. 처음 세 번과 그 뒤 60번마다만 남긴다.
    func checkRendering() {
        guard let scene, let loop = renderLoop, !loop.isPaused, !scene.isPaused, !shell.isInLiveResize else {
            lastRenderCheckCount = nil
            return
        }
        // The frames come from whichever scene has the stage; a change of owner starts the count afresh.
        let owner: AnyObject = raceScene ?? scene
        let frames = raceScene?.updateCount ?? scene.updateCount
        defer { lastRenderCheckCount = frames; lastRenderCheckOwner = owner }
        guard let last = lastRenderCheckCount, lastRenderCheckOwner === owner else { return }
        if frames == last {
            renderKicks += 1
            if renderKicks <= 3 || renderKicks % 60 == 0 { logState("render loop stalled, kick \(renderKicks)") }
            loop.isPaused = true
            loop.isPaused = false
        } else if renderKicks > 0 {
            logState("render loop resumed after \(renderKicks) kick(s)")
            renderKicks = 0
        }
    }

    /// 눌린 키를 모두 뗀다.
    func handleResignKey() {
        scene?.releaseAllKeys()
        raceScene?.releaseAllKeys()
        refreshCountdown()   // 앞에 있는지가 카운트다운 문구를 바꾼다
    }

    func handleBecomeKey() {
        refreshCountdown()
    }

    func contentHeightDidChange(_ height: CGFloat) {
        rosterModel.capacity = PlazaRoster.capacity(forHeight: height)
        refreshMinimap()
    }
    func didResignKey() {
        handleResignKey()
        logState("resigned key")
    }
    func didBecomeKey() {
        handleBecomeKey()
        logState("became key")
    }
}

extension PlazaWindowController: PlazaWindowEvents {}

extension PlazaWindowController: PlazaPresenting {}

// MARK: - 그림 퀴즈

/// What the plaza keeps for the drawing quiz on its side of the wire: the canvas's turn, the strokes held back for the next message, the
/// counters of both directions, and who was here at the last step.
fileprivate struct DrawQuiz {
    struct Key: Equatable { let game: String, turn: Int }
    var canvasKey: Key?
    /// The last message of this turn that I applied (as a guesser) and the last I sent (as the drawer); 0 before any.
    var receivedSeq = 0, sentSeq = 0
    /// The points of the stroke under way not yet sent. The first may be the last point already sent (`fresh` counts the ones not sent).
    var held: [Int] = []
    var fresh = 0
    var heldColor = 1, heldWidth = 3
    var lastFlush: Date?
    var changedSinceSnapshot = false
    var lastSnapshot: Date?
    var knownMembers: Set<String> = []
    var knownInPlaza: Set<String> = []
    /// The open chat line was kept open by a guess (it would have closed as a chat line does): it makes way for my drawing.
    var keptLine = false
}

extension PlazaWindowController {
    /// Strokes are sent when this long has passed since the last message, at 64 points, and when the stroke ends.
    static let drawFlushInterval: TimeInterval = 0.08
    /// A snapshot goes out this often while the picture changed.
    static let drawSnapshotInterval: TimeInterval = 10

    /// Test readers: what the board shows and the canvas I draw on.
    var drawBoard: PlazaDrawBoard? { drawModel.board }
    var drawCanvas: PlazaDrawCanvas { drawModel.canvas }

    private var drawPhaseNow: PlazaDrawPhase? { game.drawPhase(now: clock()) }

    /// A guess of mine can count now: I play, the picture is being drawn, and not by me.
    fileprivate var isGuessing: Bool {
        if game.isPlayer, !game.isDrawer, case .drawing? = drawPhaseNow { return true }
        return false
    }

    private var isDrawing: Bool {
        if game.isDrawer, case .drawing? = drawPhaseNow { return true }
        return false
    }

    // MARK: each step

    /// What the quiz does on every game step (after the view is made): the board, the canvas's turn, what is owed to teammates.
    fileprivate func drawStep(view: PlazaGameView, now: Date) {
        if drawModel.board != view.board { drawModel.board = view.board }
        if let s = game.state, let d = s.draw, game.isPlayer, view.board != nil {
            let key = DrawQuiz.Key(game: s.id, turn: d.turn)
            if let k = quiz.canvasKey, k.game == key.game {
                if key.turn > k.turn { resetDrawCanvas(to: key, now: now) }
            } else {
                resetDrawCanvas(to: key, now: now)
            }
        } else if quiz.canvasKey != nil, view.board == nil {
            resetDrawCanvas(to: nil, now: now)
        }
        // The kept drawing is shown by the reveal's band only: it goes when the next drawing begins (or the game ends, which has no board).
        if view.board?.band == nil, drawModel.kept != nil { drawModel.kept = nil }
        // The line a guess kept open was never asked for as a chat line: it closes when my own drawing begins. A line I opened myself stays.
        if isDrawing, quiz.keptLine, chatInput.isOpen { chatInput.close() }
        let here = Set(members.keys), inPlaza = gamePresent
        let newcomer = !here.subtracting(quiz.knownMembers).isEmpty || !inPlaza.subtracting(quiz.knownInPlaza).isEmpty
        quiz.knownMembers = here
        quiz.knownInPlaza = inPlaza
        guard isDrawing else { return }
        sendHeldStroke(now: now, all: false)
        let periodic = now.timeIntervalSince(quiz.lastSnapshot ?? now) >= Self.drawSnapshotInterval
        if newcomer || (periodic && quiz.changedSinceSnapshot) {
            sendSnapshot(now: now)
        } else if periodic {
            quiz.lastSnapshot = now   // nothing changed in this interval: the next one counts from here
        }
    }

    /// A new turn (or no quiz at all): a blank canvas, the tools as a turn starts (black, thick), nothing held, both counters at 0.
    private func resetDrawCanvas(to key: DrawQuiz.Key?, now: Date) {
        // The turn that ended leaves its drawing for the reveal's band; a new game, no game or a first canvas leaves none.
        let ended = drawModel.canvas
        let nextTurn = key != nil && quiz.canvasKey?.game == key?.game
        if drawModel.kept != (nextTurn ? ended : nil) { drawModel.kept = nextTurn ? ended : nil }
        if drawModel.canvas != PlazaDrawCanvas() { drawModel.canvas = PlazaDrawCanvas() }
        if drawModel.tool != .pen { drawModel.tool = .pen }
        if drawModel.color != 1 { drawModel.color = 1 }
        if drawModel.penWidth != 3 { drawModel.penWidth = 3 }
        if drawModel.eraserWidth != 5 { drawModel.eraserWidth = 5 }
        quiz.canvasKey = key
        quiz.receivedSeq = 0
        quiz.sentSeq = 0
        quiz.held = []
        quiz.fresh = 0
        quiz.lastFlush = nil
        quiz.changedSinceSnapshot = false
        quiz.lastSnapshot = now
    }

    /// The plaza closes or I leave the game: no board, nothing held.
    fileprivate func leaveDrawQuiz() {
        drawModel.board = nil
        resetDrawCanvas(to: nil, now: clock())
        quiz = DrawQuiz()
    }

    // MARK: guesses

    /// A teammate's line reached the plaza. Only the drawer's Mac judges it; it knows who is playing.
    fileprivate func guessedByChat(memberID sender: String, text: String) {
        guard game.myWord != nil, let id = game.state?.id else { return }
        let playing = Set(members.values.filter { $0.inPlaza && $0.gameJoin == id }.map(\.memberID))
        stepGame { game, now in _ = game.guess(text, from: sender, now: now, playing: playing) }
    }

    // MARK: strokes out

    /// A segment of my stroke ([x, y] for a dot, [x0, y0, x1, y1] for a step): held until a message is due.
    fileprivate func drewStroke(_ points: [Int], color: Int, width: Int) {
        guard isDrawing else { return }
        let now = clock()
        quiz.changedSinceSnapshot = true
        quiz.heldColor = color
        quiz.heldWidth = width
        if points.count == 2 || quiz.held.isEmpty {   // a new stroke: what was held goes out first
            sendHeldStroke(now: now, all: true)
            quiz.held = points
            quiz.fresh = points.count / 2
            quiz.lastFlush = now
        } else {
            quiz.held += points.dropFirst(2)   // the segment starts at the point already held
            quiz.fresh += points.count / 2 - 1
        }
        sendHeldStroke(now: now, all: false)
    }

    fileprivate func endedStroke() { sendHeldStroke(now: clock(), all: true) }

    fileprivate func clearedCanvas() {
        guard isDrawing else { return }
        sendHeldStroke(now: clock(), all: true)
        quiz.changedSinceSnapshot = true
        send(.clear)
    }

    /// A fill changes many cells at once: it goes out as a snapshot (which flushes what is held first and carries the last stroke's seq).
    fileprivate func filledCanvas() {
        guard isDrawing else { return }
        sendSnapshot(now: clock())
    }

    /// Sends what is held in messages of at most 64 points. `all`: whatever is held (the stroke ended); else only when 64 points are held or
    /// the interval has passed. The next message starts at the point this one ended on.
    private func sendHeldStroke(now: Date, all: Bool) {
        while quiz.fresh > 0 {
            let count = quiz.held.count / 2
            let full = count >= TeamDraw.maxPoints
            let due = all || full || now.timeIntervalSince(quiz.lastFlush ?? .distantPast) >= Self.drawFlushInterval
            guard due else { return }
            let n = min(count, TeamDraw.maxPoints)
            send(.stroke, points: Array(quiz.held.prefix(2 * n)))
            quiz.held = Array(quiz.held.suffix(from: 2 * (n - 1)))
            quiz.fresh = quiz.held.count / 2 - 1
            quiz.lastFlush = now
        }
        if all {
            quiz.held = []
            quiz.fresh = 0
        }
    }

    private func sendSnapshot(now: Date) {
        sendHeldStroke(now: now, all: true)
        quiz.changedSinceSnapshot = false
        quiz.lastSnapshot = now
        send(.snapshot, cells: drawModel.canvas.packed().base64EncodedString())
    }

    private func send(_ op: TeamDraw.Op, points: [Int]? = nil, cells: String? = nil) {
        guard let s = game.state, let d = s.draw else { return }
        if op != .snapshot { quiz.sentSeq += 1 }
        let stroke = op == .stroke
        session?.sendDraw(TeamDraw(game: s.id, turn: d.turn, seq: quiz.sentSeq, op: op, color: stroke ? quiz.heldColor : nil,
                                   width: stroke ? quiz.heldWidth : nil, points: points, cells: cells))
    }

    // MARK: strokes in

    /// The runtime hands in a drawing message. It counts only while I play this game and only from the turn's drawer, judged by the drawer's own
    /// presence (read from the session, which applies a presence the moment it arrives: this plaza's copy of the members follows a moment later
    /// and would throw away the first strokes of a turn).
    func showDraw(from sender: String, _ d: TeamDraw) {
        guard scene != nil, game.isPlayer, sender != memberID(), let mine = game.state, mine.id == d.game,
              mine.kind == PlazaGameKind.draw.rawValue, mine.players.contains(sender),
              let who = (session?.members ?? members)[sender], who.inPlaza, who.gameJoin == mine.id,
              let theirs = who.game, theirs.id == mine.id, theirs.endedAt == nil,
              let draw = theirs.draw, draw.order.indices.contains(draw.turn), draw.order[draw.turn] == sender,
              draw.drawAt != nil, draw.turn == d.turn else { return }
        let key = DrawQuiz.Key(game: d.game, turn: d.turn)
        if let k = quiz.canvasKey, k.game == key.game {
            if d.turn < k.turn { return }
            if d.turn > k.turn { resetDrawCanvas(to: key, now: clock()) }
        } else {
            resetDrawCanvas(to: key, now: clock())
        }
        switch d.op {
        case .stroke:
            guard d.seq > quiz.receivedSeq, let points = d.points, let color = d.color, let width = d.width,
                  drawModel.canvas.stroke(points: points, color: color, width: width) else { return }
        case .clear:
            guard d.seq > quiz.receivedSeq else { return }
            drawModel.canvas.clear()
        case .snapshot:
            guard d.seq >= quiz.receivedSeq, let cells = d.cells, cells.utf8.count <= TeamDraw.maxCellsBase64,
                  let data = Data(base64Encoded: cells), let canvas = PlazaDrawCanvas(packed: data) else { return }
            drawModel.canvas = canvas
        }
        quiz.receivedSeq = d.seq
    }
}

// MARK: - 열매 다섯 탁자

extension PlazaWindowController {
    private static let berryPictureNames = PlazaBerry.Berry.allCases.map(\.itemName) + [PlazaBerry.bellItem]

    /// Space or a press on the bell.
    fileprivate func ringBerryBell() {
        stepGame { game, now in _ = game.ringBerry(now: now, uptime: uptime()) }
    }

    /// Opens the table for a player, closes it at the end or when I am no longer one, and draws it from the engine.
    fileprivate func syncBerryTable(now: Date) {
        if berryFixtureShown { return }
        guard let s = game.state, s.kind == PlazaGameKind.berry.rawValue else {
            closeTable(.berryTable, automatic: tableEnded != nil)   // a result that was showing is closed for the player, not by the player
            return
        }
        loadBerryPictures(for: s.id)
        let phase = game.berryPhase(now: now)
        if !game.isPlayer || phase == nil { closeTable(.berryTable, automatic: tableEnded != nil); return }
        if phase == .over, overlayModel.content == .berryTable, tableOpenFor == s.id { tableEnded = s }
        if overlayModel.content != .berryTable {
            guard tableClosedGame != s.id else { return }
            openTable(.berryTable)
        }
        guard hud.isRendering else { return }   // a hidden window keeps the board it had: a jump of flips is one sudden change when it shows again
        if phase == .over {   // the five seconds count from when the result is on screen
            let seen = tableResultSeen?.game == s.id ? tableResultSeen!.at : now
            tableResultSeen = (s.id, seen)
            if now.timeIntervalSince(seen) >= PlazaBerry.resultSeconds - 1e-6 { return closeTable(.berryTable, automatic: true) }
        }
        let board = PlazaBerryBoard.make(engine: game, now: now, uptime: uptime()) { [self] in seatLook($0) }
        if berryModel.board != board { berryModel.board = board }
    }

    /// A seat's name, colour and Pokémon, as every table draws them.
    private func seatLook(_ id: String) -> (name: String, color: PlazaColor, mon: TeamMonSummary) {
        if id == memberID() {
            let subject = subject()
            return (nickname(), PlazaNameColor.color(forMemberID: id, chosen: nameColor()),
                    TeamMonSummary(speciesID: subject.speciesID, isShiny: subject.isShiny, form: subject.form, speciesName: nil, gender: nil))
        }
        let m = members[id]
        return (m?.nickname ?? L(.ko).plazaGroupPhotoSomeone, PlazaNameColor.color(forMemberID: id, chosen: m?.nameColor),
                m?.character ?? TeamMonSummary(speciesID: nil, isShiny: false, form: nil, speciesName: nil, gender: nil))
    }

    /// The table takes the window: another overlay is replaced, photo mode ends, every other panel is hidden. An open chat field stays open and
    /// keeps its focus (Enter opens it at the table).
    fileprivate func openTable(_ table: PlazaOverlayContent) {
        endSoloRace()   // a teammate's game ends a solo race
        if isPhotoMode { scene?.exitPhotoMode() }
        menuLook = nil
        openOverlay(table)
        tableEnded = nil
        tableOpenFor = game.state?.id
        if tableLogWasReduced == nil { tableLogWasReduced = chatLog.isReduced }   // a second open keeps what the first saw
        chatLog.isReduced = true   // the log shows three lines while it shows at all (the chip table chooses its own number)
        chatLog.reducedLines = PlazaChatLog.reducedCount
        chipLogLinesKey = nil
        tableChatFieldChanged()
    }

    /// What the table has of the chat follows my field: the log (and the room bubbles leave for it) shows only while the field is open, and the room is the
    /// field's real height (the window's, which the emoji grid makes taller) under the log's. The "UI 숨기기" modes hide the log: no log height, no badge.
    private func tableChatFieldChanged() {
        guard let table = overlayModel.content.tablePanel else { return }
        tableChat.logHidden = backgroundModel.isUIHidden
        tableChat.barHeight = chatInput.isOpen ? chatLogPanel.inputHeight ?? 0 : 0
        tableChat.fieldOpen = chatInput.isOpen
        refreshTableChatLogHeight()
        if var board = chipModel.board, board.chatOpen != chatInput.isOpen {   // the board is rebuilt on the step; the field opens between steps
            board.chatOpen = chatInput.isOpen
            chipModel.board = board
        }
        if var board = auctionModel.board, board.chatOpen != chatInput.isOpen {
            board.chatOpen = chatInput.isOpen
            auctionModel.board = board
        }
    }

    /// A seated line whose bubble the table found no room for counts once for the badge: by member and the bubble's lifetime, so a bubble that
    /// stays unplaced counts once, a new line from the same member counts again, and one that later finds room is not uncounted.
    private func countUnplacedBubbles() {
        guard hud.isRendering else { return }   // a covered table decided nothing
        var live: Set<String> = []
        for (id, bubble) in tableChat.bubbles {
            let key = "\(id) \(bubble.until)"
            live.insert(key)
            let unplaced = overlayModel.content == .chipTable ? chipPanel.unplaced : overlayModel.content == .auctionTable ? auctionPanel.unplaced : berryPanel.unplaced
            if unplaced[id] == bubble.until, tableCounted.insert(key).inserted { tableChat.miss() }
        }
        tableCounted.formIntersection(live)
    }

    /// The one place that owns what the typing log shows: its lines, its height and whether its panel is drawn at all (no line: only the bar).
    private func refreshTableChatLogHeight() {
        chooseTableChatLog()
        guard let table = overlayModel.content.tablePanel else { return }
        var hidden = PlazaTableChat.suppressed(hud.panels.map(\.id), table: table, fieldOpen: chatInput.isOpen)
        if table == .chipTable || table == .auctionTable, chatInput.isOpen, tableChat.logHeight == 0 { hidden.insert(.chatLog) }
        if hud.suppressed != hidden { hud.suppressed = hidden }
    }

    private func chooseTableChatLog() {
        guard tableChat.fieldOpen, !tableChat.logHidden else {
            if tableChat.logHeight != 0 { tableChat.logHeight = 0 }
            chipLogLinesKey = nil
            return
        }
        let text = tableText ?? PlatformPlaza.graphics.text
        let open = overlayModel.content
        let seatCount = open == .chipTable ? chipModel.board?.seats.count : open == .auctionTable ? auctionModel.board?.seats.count : nil
        if let seats = seatCount, hud.viewport.width > 0, hud.viewport.height > 0 {
            // A table whose layout keeps its middle clear of the corner (chip and auction): the most lines (3, 2, 1, none) whose real log, over the real
            // bar, does.
            let key = "\(hud.viewport) \(hud.scale) \(text.metrics(PlazaChatLogStyle.rowFont).ascender) \(tableChat.barHeight) \(seats) \(chatLog.lines.last?.id ?? -1) \(chatLog.lines.count)"
            if chipLogLinesKey == key { return }
            chipLogLinesKey = key
            let clears: (CGRect) -> Bool
            if open == .chipTable {
                let layout = PlazaChipTableLayout.make(viewport: hud.viewport, seats: seats, scale: hud.scale, text: text, corner: nil)
                clears = { layout.cornerClearsCentre($0) }
            } else {
                let layout = PlazaAuctionTableLayout.make(viewport: hud.viewport, seats: seats, scale: hud.scale, text: text, corner: nil)
                clears = { layout.cornerClearsCentre($0) }
            }
            var chosen = 0, height: CGFloat = 0
            for lines in [PlazaChatLog.reducedCount, 2, 1] {
                chatLog.reducedLines = lines
                let h = chatLogPanel.size(in: hud.viewport, scale: hud.scale, text: text).height
                let corner = PlazaTableChat.corner(viewport: hud.viewport, barHeight: tableChat.barHeight, fieldOpen: true, logHeight: h)
                if let corner, clears(corner) { chosen = lines; height = h; break }
            }
            chatLog.reducedLines = chosen
            if tableChat.logHeight != height { tableChat.logHeight = height }
            return
        }
        let height = chatLogPanel.size(in: hud.viewport, scale: hud.scale, text: text).height
        if tableChat.logHeight != height { tableChat.logHeight = height }
    }

    /// A line spoken at a table (mine included). A seated speaker's is a bubble; a line from anyone else is a miss for the badge. A seated line
    /// whose bubble gets no room is counted by the panel, which is what places bubbles.
    private func tableChatSpoke(_ text: String, by id: String) {
        guard overlayModel.content.isGameTable else { return }
        let seated: Bool?
        switch overlayModel.content {
        case .chipTable: seated = chipModel.board?.seats.contains(where: { $0.id == id })
        case .auctionTable: seated = auctionModel.board?.seats.contains(where: { $0.id == id })
        case .berryTable: seated = berryModel.board?.seats.contains(where: { $0.id == id })
        case .none, .card, .board, .memberMenu, .campfireMenu, .gameMenu: return   // not a table (guarded above)
        }
        if seated == true {
            tableChat.show(text, by: id, at: uptime())
        } else {
            tableChat.miss()
        }
        refreshTableChatLogHeight()
    }

    /// Closes the table and remembers this game, so the table never reopens for it.
    /// `table`: only that table (nil: whichever shows).
    fileprivate func closeTable(_ table: PlazaOverlayContent? = nil, restoreFocus: Bool = true, automatic: Bool = false) {
        guard overlayModel.content.isGameTable, table == nil || overlayModel.content == table else { return }
        if automatic { tableAutoClosedAt = uptime() }
        tableClosedGame = tableOpenFor
        berryModel.board = nil
        chipModel.board = nil
        auctionModel.board = nil
        hud.suppressed = []
        tableChat.clear()
        tableCounted = []
        berryPanel.forgetUnplaced()
        chipPanel.forgetUnplaced()
        auctionPanel.forgetUnplaced()
        chipLogLinesKey = nil
        auctionSelected = nil
        if let reduced = tableLogWasReduced { chatLog.isReduced = reduced }
        chatLog.reducedLines = PlazaChatLog.reducedCount
        tableLogWasReduced = nil
        defer {   // the result a player read on the table, now as the banner a watcher got when it ended
            let shown = game.state?.id == tableOpenFor ? game.state : (tableEnded?.id == tableOpenFor ? tableEnded : nil)   // a newer game may have replaced it
            tableEnded = nil
            if let s = shown, s.endedAt != nil, s.startsAt != nil, game.lostConnection != s.id {
                if s.kind == PlazaGameKind.berry.rawValue { showBanner(berryResultBanner(s)) }
                if s.kind == PlazaGameKind.chip.rawValue { showBanner(chipResultBanner(s)) }
                if s.kind == PlazaGameKind.auction.rawValue { showBanner(auctionResultBanner(s)) }
            }
        }
        if restoreFocus, !chatInput.isOpen {   // an open field keeps its focus
            closeOverlay()
        } else {
            overlayGeneration += 1
            overlayModel.content = .none
            scene?.isOverlayOpen = false
            refreshHint()   // closeOverlay does this; an open field keeps its focus but the hint must follow the overlay
        }
    }

    /// The winner; everyone level at a top score above 0; otherwise the plain "game is over" line (a deck that ran out with no point scored).
    fileprivate func berryResultBanner(_ s: PlazaGameState) -> String {
        let l = L(.ko), me = memberID()
        func name(_ id: String) -> String { (id == me ? nickname() : members[id]?.nickname) ?? l.plazaGroupPhotoSomeone }
        if let winner = s.winner { return l.plazaGameWinBanner(nickname: name(winner), game: l.plazaGameName(.berry)) }
        let ranking = PlazaBerry.ranking(s), best = ranking.first?.score ?? 0
        let leaders = ranking.filter { $0.score == best }
        guard best > 0, leaders.count > 1 else { return l.plazaGameOverBanner(game: l.plazaGameName(.berry)) }
        return l.plazaBerryTieBanner(names: leaders.map { name($0.id) })
    }

    /// The winner; everyone level at the best score among those who stayed; otherwise the plain "game is over" line (no payload, or the step cap).
    /// A leaver is never named: the engine ranks only the seats that stayed, and so does this.
    fileprivate func chipResultBanner(_ s: PlazaGameState) -> String {
        let l = L(.ko), me = memberID()
        func name(_ id: String) -> String { (id == me ? nickname() : members[id]?.nickname) ?? l.plazaGroupPhotoSomeone }
        if let winner = s.winner { return l.plazaGameWinBanner(nickname: name(winner), game: l.plazaChipGameName) }
        let ranked = PlazaChip.standings(s).filter { PlazaChip.ranksLeavers || !$0.left }
        let leaders = ranked.filter { $0.score == ranked.first?.score }
        guard leaders.count > 1 else { return l.plazaGameOverBanner(game: l.plazaChipGameName) }
        return l.plazaChipTieBanner(names: leaders.map { name($0.id) })
    }

    /// The winner; everyone level at rank 1 (a leaver has no rank, so is never named); otherwise the plain "game is over" line.
    fileprivate func raceResultBanner(_ s: PlazaGameState) -> String {
        let l = L(.ko), me = memberID()
        func name(_ id: String) -> String { (id == me ? nickname() : members[id]?.nickname) ?? l.plazaGroupPhotoSomeone }
        if let winner = s.winner { return l.plazaGameWinBanner(nickname: name(winner), game: l.plazaRaceGameName) }
        let leaders = PlazaRace.standings(s).filter { $0.rank == 1 }
        guard leaders.count > 1 else { return l.plazaGameOverBanner(game: l.plazaRaceGameName) }
        return l.plazaRaceTieBanner(names: leaders.map { name($0.id) })
    }

    /// The winner; everyone level at the best score among those who stayed; otherwise the plain "game is over" line.
    fileprivate func auctionResultBanner(_ s: PlazaGameState) -> String {
        let l = L(.ko), me = memberID()
        func name(_ id: String) -> String { (id == me ? nickname() : members[id]?.nickname) ?? l.plazaGroupPhotoSomeone }
        if let winner = s.winner { return l.plazaGameWinBanner(nickname: name(winner), game: l.plazaAuctionGameName) }
        let ranked = PlazaAuction.standings(s).filter { PlazaAuction.ranksLeavers || !$0.left }
        let leaders = ranked.filter { $0.score == ranked.first?.score }
        guard leaders.count > 1 else { return l.plazaGameOverBanner(game: l.plazaAuctionGameName) }
        return l.plazaAuctionTieBanner(names: leaders.map { name($0.id) })
    }

    /// The four berries and the bell, once each per game; a failed one is tried again with the next berry game.
    private func loadBerryPictures(for game: String) {
        guard berryPicturesGame != game else { return }
        berryPicturesGame = game
        for name in Self.berryPictureNames where berryModel.items[name] == nil && berryPicturesLoading.insert(name).inserted {
            Task { [weak self] in
                guard let self else { return }
                let item = await throwItem(name)
                berryPicturesLoading.remove(name)
                if let item { berryModel.items[name] = item }
            }
        }
    }
}

// MARK: - 칩 넘기기 탁자

extension PlazaWindowController {
    /// Left or Right (a key or a press on a button): the engine decides whether it counts (my turn, started, not twice for one step; or I am away and it
    /// brings me back).
    fileprivate func chooseChipKey(take: Bool) {
        stepGame { game, now in _ = game.chooseChip(take: take, now: now) }
    }

    /// Opens the table for a player of a game that has begun, closes it when I stop being one or at the end, and draws it from the engine.
    fileprivate func syncChipTable(now: Date) {
        if chipFixtureShown { return }
        guard let s = game.state, s.kind == PlazaGameKind.chip.rawValue else {
            closeTable(.chipTable, automatic: tableEnded != nil)   // a result that was showing is closed for the player, not by the player
            return
        }
        if game.joined == s.id { loadChipAssets(for: s.id) }
        let phase = game.chipPhase(now: now)
        if !game.isPlayer || phase == nil { closeTable(.chipTable, automatic: tableEnded != nil); return }
        if phase == .over, overlayModel.content == .chipTable, tableOpenFor == s.id { tableEnded = s }
        if overlayModel.content == .chipTable, tableOpenFor != s.id { closeTable(.chipTable) }   // another game: the old table goes first
        if overlayModel.content != .chipTable {
            guard tableClosedGame != s.id else { return }
            openTable(.chipTable)
        }
        guard hud.isRendering else { return }   // a hidden window keeps the board it had
        if phase == .over {   // the result's seconds count from when it is on screen
            let seen = tableResultSeen?.game == s.id ? tableResultSeen!.at : now
            tableResultSeen = (s.id, seen)
            if now.timeIntervalSince(seen) >= PlazaChip.resultSeconds - 1e-6 { return closeTable(.chipTable, automatic: true) }
        }
        let board = PlazaChipBoard.make(engine: game, now: now, chatOpen: chatInput.isOpen) { [self] in seatLook($0) }
        if chipModel.board != board { chipModel.board = board }
        if board != nil, chipLogLinesKey == nil, tableChat.fieldOpen { tableChatFieldChanged() }   // the first board: the layout needs its seat count
    }

    /// When I join (or open) a chip game: the 33 cards' pictures and Korean names, and the chip's picture. A lookup that failed is asked again the
    /// next time I join a chip game, not on a timer.
    fileprivate func loadChipAssets(for gameID: String) {
        guard chipAssetsGame != gameID else { return }
        chipAssetsGame = gameID
        chipPanel.prefetch(cards: Array(PlazaChip.lowestCard...PlazaChip.highestCard))
        for dex in PlazaChip.lowestCard...PlazaChip.highestCard where chipModel.names[dex] == nil && chipNamesLoading.insert(dex).inserted {
            Task { [weak self] in
                guard let self else { return }
                let name = await pokemonName(dex)
                chipNamesLoading.remove(dex)
                if let name { chipModel.names[dex] = name }
            }
        }
        if chipModel.chip == nil, !chipPictureLoading {
            chipPictureLoading = true
            Task { [weak self] in
                guard let self else { return }
                let item = await throwItem(PlazaChip.chipItem)
                chipPictureLoading = false
                if let item, let picture = PlazaChip.chipPicture(item) { chipModel.chip = picture }
            }
        }
    }
}

// MARK: - 숫자 경매 탁자

extension PlazaWindowController {
    /// The bids that ride the presence of the teammates standing in the plaza.
    fileprivate var auctionBids: [String: PlazaAuctionBid] {
        Dictionary(uniqueKeysWithValues: members.values.filter(\.inPlaza).compactMap { m in m.gameBid.map { (m.memberID, $0) } })
    }

    /// Whether a reveal's sentence reads whole in the guide at this window and text size (the layout is kept until one of them changes).
    fileprivate func auctionEventFits(_ event: String, seats: Int) -> Bool {
        guard hud.viewport.width > 0, hud.viewport.height > 0, seats >= 2 else { return true }
        let text = tableText ?? PlatformPlaza.graphics.text
        let key = "\(hud.viewport) \(hud.scale) \(seats) \(text.metrics(PlazaFont.plaza(.small)).ascender) \(text.metrics(PlazaFont.plaza(.body)).ascender)"
        if auctionEventLayout?.key != key {
            auctionEventLayout = (key, PlazaAuctionTableLayout.make(viewport: hud.viewport, seats: seats, scale: hud.scale, text: text, corner: nil))
        }
        return auctionEventLayout!.layout.eventFits(event, text: PlazaTableText(text))
    }

    /// Whether a guide line reads whole in its one row at this window and text size (the same kept layout as `auctionEventFits`).
    fileprivate func auctionLineFits(_ line: String, seats: Int) -> Bool {
        guard auctionEventFits("", seats: seats), let layout = auctionEventLayout?.layout else { return true }
        return layout.lineFits(line, text: PlazaTableText(tableText ?? PlatformPlaza.graphics.text))
    }

    /// I am away in the running game: a key or a card then only brings me back.
    fileprivate var auctionAway: Bool { auctionModel.board?.seats.first?.state == .away }

    /// An away player's key or click: the engine sends the return (card 0) when the pick is open.
    fileprivate func returnToAuction() {
        stepGame { game, now in _ = game.bidAuction(card: 0, now: now) }
    }

    /// Plays `card` (the engine decides: it must be the pick, a card I hold, and the first of the round).
    fileprivate func playAuctionCard(_ card: Int?) {
        guard let card else { return }
        stepGame { game, now in _ = game.bidAuction(card: card, now: now) }
    }

    /// Left or Right: the selection moves along my hand while the pick is open and I have not played.
    fileprivate func moveAuctionSelection(by step: Int) {
        guard var board = auctionModel.board, board.canPlay, let selected = board.selected, let hand = board.seats.first?.held else { return }
        let next = PlazaAuction.moved(selected, by: step, hand: hand)
        auctionSelected = next
        board.selected = next
        auctionModel.board = board
    }

    /// A click on a hand card: a return while away, a play on the selected card, otherwise it becomes selected.
    fileprivate func auctionCardClicked(_ card: Int) {
        if auctionAway { return returnToAuction() }
        guard var board = auctionModel.board, board.seats.first?.held.contains(card) == true else { return }
        if board.selected == card { return playAuctionCard(card) }
        auctionSelected = card
        board.selected = card
        auctionModel.board = board
    }

    /// Opens the table for a player of a game that has begun, closes it when I stop being one or at the end, and draws it from the engine.
    fileprivate func syncAuctionTable(now: Date) {
        if auctionFixtureShown { return }
        guard let s = game.state, s.kind == PlazaGameKind.auction.rawValue else {
            closeTable(.auctionTable, automatic: tableEnded != nil)   // a result that was showing is closed for the player, not by the player
            return
        }
        if game.joined == s.id { loadAuctionAssets(for: s.id) }
        let phase = game.auctionPhase(now: now)
        if !game.isPlayer || phase == nil { closeTable(.auctionTable, automatic: tableEnded != nil); return }
        if phase == .over, overlayModel.content == .auctionTable, tableOpenFor == s.id { tableEnded = s }
        if overlayModel.content == .auctionTable, tableOpenFor != s.id { closeTable(.auctionTable) }   // another game: the old table goes first
        if overlayModel.content != .auctionTable {
            guard tableClosedGame != s.id else { return }
            openTable(.auctionTable)
        }
        guard hud.isRendering else { return }   // a hidden window keeps the board it had
        if phase == .over {   // the result's seconds count from when it is on screen
            let seen = tableResultSeen?.game == s.id ? tableResultSeen!.at : now
            tableResultSeen = (s.id, seen)
            if now.timeIntervalSince(seen) >= PlazaAuction.resultSeconds - 1e-6 { return closeTable(.auctionTable, automatic: true) }
        }
        let board = PlazaAuctionBoard.make(engine: game, now: now, chatOpen: chatInput.isOpen, selected: auctionSelected, bids: auctionBids,
                                              eventFits: { [self] in auctionEventFits($0, seats: game.state?.players.count ?? 0) },
                                              lineFits: { [self] in auctionLineFits($0, seats: game.state?.players.count ?? 0) }) { [self] in seatLook($0) }
        auctionSelected = board?.selected
        if auctionModel.board != board { auctionModel.board = board }
        if board != nil, chipLogLinesKey == nil, tableChat.fieldOpen { tableChatFieldChanged() }   // the first board: the layout needs its seat count
    }

    /// When I join (or open) an auction: the 15 number cards' pictures and Korean names. A lookup that failed is asked again the next time I join an
    /// auction, not on a timer. The point cards' art is not loaded yet (`PlazaAuction.pointArt` is the plain card).
    fileprivate func loadAuctionAssets(for gameID: String) {
        guard auctionAssetsGame != gameID else { return }
        auctionAssetsGame = gameID
        auctionPanel.prefetch(cards: Array(PlazaAuction.lowestCard...PlazaAuction.highestCard))
        for dex in PlazaAuction.lowestCard...PlazaAuction.highestCard where auctionModel.names[dex] == nil && auctionNamesLoading.insert(dex).inserted {
            Task { [weak self] in
                guard let self else { return }
                let name = await pokemonName(dex)
                auctionNamesLoading.remove(dex)
                if let name { auctionModel.names[dex] = name }
            }
        }
    }
}

extension PlazaChip {
    /// The Korean species name of a dex number, from the metadata names (the card's bottom band). nil while offline or unknown.
    static func koreanName(dex: Int) async -> String? {
        let names = try? await PokemonNameClient.shared.names(for: PokemonNameResource(kind: .pokemonSpecies, name: String(dex)))
        return names.flatMap { PokemonNameLocalization.resolve($0, preferredCodes: AppLanguage.ko.apiCodes) }
    }
}

// MARK: - 장애물 달리기 (team)

extension PlazaWindowController {
    /// The rivals of the race I play: teammates in the plaza who said yes and sit in its seats, with the run each last told.
    fileprivate func raceRivals(_ s: PlazaGameState) -> [PlazaRaceRival] {
        let me = memberID()
        return s.players.enumerated().compactMap { seat, id in
            guard id != me, let m = members[id], m.inPlaza, m.gameJoin == s.id else { return nil }
            return PlazaRaceRival(id: id, seat: seat, nickname: m.nickname, color: PlazaNameColor.color(forMemberID: id, chosen: m.nameColor), run: m.gameRun)
        }
    }

    /// Gives the scene on the stage the rivals as they stand, when they differ from what it has.
    fileprivate func pushRivals() {
        guard let race = raceScene, let team = teamRace, let s = game.state, s.id == team.game else { return }
        let rivals = raceRivals(s)
        guard rivals != shownRivals else { return }
        shownRivals = rivals
        race.setRivals(rivals)
    }

    /// Takes the stage for a player of a team race, one scene for its one round, and gives it back after the final board. Anyone else keeps the plaza.
    fileprivate func syncRace(now: Date) {
        // v2.5.651 and older relay a race2 end without its payload, and that copy outranks the running one. While I race this game, the dealer's
        // copy is on its way: wait for it, on my own clock and for a few seconds at most.
        if let s = game.state, s.kind == PlazaGameKind.race.rawValue, s.startsAt != nil, s.endedAt != nil, s.race == nil,
           teamRace?.game == s.id, game.isPlayer {
            let since = raceResultlessEndSince ?? uptime()
            raceResultlessEndSince = since
            if uptime() - since < Self.flagResultWait { return }
        } else {
            raceResultlessEndSince = nil
        }
        guard let s = game.state, s.kind == PlazaGameKind.race.rawValue, s.race != nil, s.startsAt != nil, game.isPlayer,
              let phase = game.racePhase(now: now), let seat = s.players.firstIndex(of: memberID()) else {
            if teamRace != nil { endRace() }   // a solo race is not mine to end here
            return
        }
        if let team = teamRace, team.game != s.id { endRace() }
        let round: Int
        switch phase {
        case .countdown(let k, _), .running(let k): round = k
        case .over:
            return syncRaceFinal(s, now: now)
        }
        guard (1...PlazaRace.rounds).contains(round) else { return }
        if teamRace?.game != s.id || teamRace?.round != round {
            guard let scene, let art = makeRaceArt(), let start = game.raceRunStart(now: now) else { return }
            if raceScene != nil, teamRace == nil { endRace() }   // a solo run ends when a team race seats me
            let race = PlazaRaceScene(course: .make(seed: s.seed, round: round), art: art, stage: scene.stage, nickname: nickname(),
                                      color: PlazaNameColor.color(forMemberID: memberID(), chosen: nameColor()),
                                      uptime: uptime, reduceMotion: PlatformPlaza.reduceMotion(),
                                      mode: .team(game: s.id, round: round, seat: seat, players: s.players.count, stage: evolutionStage()),
                                      me: memberID())
            race.onRun = { [weak self] run in
                self?.game.setRaceRun(run)
                self?.publishGame()
            }
            race.onCloseResult = { [weak self] in self?.endRace() }
            race.onSignal = { [weak self] signal in self?.session?.sendRace(signal) }
            race.onChat = { [weak self] in self?.openChat() }
            race.setThrowBall(scene.currentBall)
            teamRace = (s.id, round)
            shownRivals = nil
            presentRace(race, runningAt: uptime() + start.timeIntervalSince(now))
            pushRivals()   // the rivals exist before their cached pictures are given
            for (id, frames) in memberFrames where s.players.contains(id) { race.setRivalFrames(id, frames) }
            if !hud.isRendering { race.setShown(false) }
        }
        pushRivals()
    }

    /// The final board over the last course, closed after `PlazaRace.finalSeconds` of rendering or by the player.
    private func syncRaceFinal(_ s: PlazaGameState, now: Date) {
        guard let race = raceScene, teamRace?.game == s.id else { return }
        var seen: (game: String, last: Date, shown: TimeInterval) = raceFinalSeen?.game == s.id ? raceFinalSeen! : (s.id, now, 0)
        if raceFinalSeen?.game != s.id { race.setBoard(PlazaRaceBoard.final(s, me: memberID()) { [self] in seatLook($0).name }) }
        if hud.isRendering { seen.shown += max(0, now.timeIntervalSince(seen.last)) }   // a hidden window keeps the board it had
        seen.last = now
        raceFinalSeen = seen
        if seen.shown >= PlazaRace.finalSeconds - 1e-6 { endRace(automatic: true) }
    }
}

// MARK: - 청기백기 (team)

extension PlazaWindowController {
    /// The same text as the play's own banner (spec §5.3): the winners, a draw, or the plain "game over" for a result nobody can read.
    fileprivate func flagResultBanner(_ s: PlazaGameState) -> String {
        let l = L(.ko), me = memberID()
        func name(_ id: String) -> String { (id == me ? nickname() : members[id]?.nickname) ?? l.plazaGroupPhotoSomeone }
        guard let ending = PlazaFlag.ending(of: s) else { return l.plazaGameOverBanner(game: l.plazaFlagGameName) }
        switch ending.outcome {
        case .winners(let ids): return l.plazaFlagWinners(ids.map(name))
        case .draw: return l.plazaFlagDraw
        }
    }

    /// Takes the plaza for a player of a started flag game, feeds the play what teammates report, hands it the end, and gives the plaza back
    /// when the game is gone or no longer mine.
    fileprivate func syncFlags(now: Date) {
        let me = memberID()
        // A member the game lists plays it or has lost it; a watcher saw it recruit and is not in it (a lost connection ends my play, never turns it into a watch).
        // A watcher's show also waits for the results (`flagWatchable` is false for a copy without `flags`).
        guard let s = game.state, s.kind == PlazaGameKind.flags.rawValue, s.startsAt != nil,
              s.players.contains(me) ? game.isPlayer : (game.flagWatchable || (s.flags == nil && s.endedAt != nil && teamFlagGame == s.id)) else {
            if teamFlagGame != nil { endFlagGame() }
            return
        }
        if s.flags == nil {
            // An app that does not know `flags` relays the end without them, and that copy outranks the running one. While I hold this game's play,
            // the dealer's copy with the results is on its way: wait for it, on my own clock and for a few seconds at most.
            if s.endedAt != nil, teamFlagGame == s.id {
                let since = flagResultlessEndSince ?? uptime()
                flagResultlessEndSince = since
                if uptime() - since < Self.flagResultWait { return }
            }
            if teamFlagGame != nil { endFlagGame() }
            return
        }
        flagResultlessEndSince = nil
        let playing = s.players.contains(me)
        if let team = teamFlagGame, team != s.id { endFlagGame() }
        if teamFlagGame == nil {
            guard s.endedAt == nil, let lock = game.flagLockSeen, let scene, let art = makeFlagArt() else { return }
            if playing {
                if raceScene != nil, teamRace == nil { endRace() }   // a solo race on the stage ends when a team game seats me
                if flagPlay != nil { endFlagGame() }                  // so does a solo try
            } else if flagPlay != nil || raceScene != nil {
                return   // a solo try is mine to finish and a race holds the stage; a watcher joins no show over either
            }
            let names = s.players.map { id in id == me ? nickname() : (members[id]?.nickname ?? L(.ko).plazaGroupPhotoSomeone) }
            let play = PlazaFlagPlay.team(seed: s.seed, players: s.players, names: names, me: me, scene: scene, art: art,
                                          uptime: uptime, reduceMotion: PlatformPlaza.reduceMotion())
            play.onReport = { [weak self] in
                guard let self, let play = self.flagPlay, let s = self.game.state, self.teamFlagGame == s.id else { return }
                self.game.setFlagReport(play.report(game: s.id))
                self.publishGame()
            }
            teamFlagGame = s.id   // with `flagPlay` and before `start()`: the seat teleport must reach teammates
            presentFlagPlay(play, zero: uptime() - now.timeIntervalSince(lock))
        }
        guard let play = flagPlay, teamFlagGame == s.id else { return }
        let here = members.values.filter { $0.inPlaza && $0.gameJoin == s.id }
        play.take(playing: Set(here.map(\.memberID)),
                  reports: Dictionary(uniqueKeysWithValues: here.compactMap { m in m.gameFlag.map { (m.memberID, $0) } }))
        if s.endedAt != nil { play.end(with: s.flags?.results ?? []) }   // the end is final, so handing it over each step changes nothing
    }
}

// MARK: - 색칠 땅따먹기

extension PlazaWindowController {
    /// The paint game's menu row and joining stay hidden until this is on (`--paint-unlock`).
    var paintUnlocked: Bool {
        get { game.paintUnlocked }
        set { game.paintUnlocked = newValue }
    }

    /// I am a player of a locked, unended paint game.
    var isPaintPlaying: Bool {
        guard game.isPlayer, let s = game.state else { return false }
        return s.kind == PlazaGameKind.paint.rawValue && s.startsAt != nil && s.endedAt == nil && s.paint != nil
    }

    /// The board of the paint game I hold.
    var paintBoardForTesting: PlazaPaintBoard? { game.paintBoard }

    /// A teammate's paint note. Watchers take notes too; the engine judges the sender. The 0.2 s loop sends what this queued.
    func showPaint(from sender: String, _ note: PlazaPaintNote) {
        guard scene != nil else { return }
        game.paintHeard(note, from: sender, now: clock())
    }

    /// Hands my own steps to the engine exactly while I play, reports the tile I stand on once my play clock reaches 0, and sends the notes due.
    fileprivate func syncPaint(now: Date) {
        guard let scene else { return }
        if isPaintPlaying {
            if scene.onEnteredTiles == nil {
                scene.onEnteredTiles = { [weak self] tiles in
                    guard let self else { return }
                    self.game.paintStepped(tiles, now: self.clock())
                }
            }
            if let id = game.state?.id, paintStandReported != id, let start = game.paintPlayStart(now: now), now >= start {
                paintStandReported = id
                game.paintStepped([scene.walker.tile], now: now)
            }
        } else if scene.onEnteredTiles != nil {
            scene.onEnteredTiles = nil
        }
        for note in game.paintOutbox(now: now) { session?.sendPaint(note) }
    }
}
