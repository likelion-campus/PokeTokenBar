import Foundation

/// 팀 UI 문구 — 한국어 고정. 팀 기능은 한국어만 지원하므로 `t(...)` 를 쓰지 않는다.
/// Team 쪽 한글 문자열 리터럴은 이 파일에만 둔다 (TeamLocalizationTests 가 검사).
extension L {
    var teamSectionTitle: String { "팀" }
    /// 이름 앞에 붙여 읽는 성격. 본가 이름("의젓")은 뒤에 이름이 오면 어색해 꾸미는 말로 바꾼다.
    func plazaNatureTitle(_ nature: PokemonNature) -> String {
        switch nature {
        case .hardy: "노력하는"
        case .lonely: "외로운"
        case .brave: "용감한"
        case .adamant: "고집스러운"
        case .naughty: "개구쟁이"
        case .bold: "대담한"
        case .docile: "온순한"
        case .relaxed: "무사태평한"
        case .impish: "장난꾸러기"
        case .lax: "촐랑대는"
        case .timid: "겁쟁이"
        case .hasty: "성급한"
        case .serious: "성실한"
        case .jolly: "명랑한"
        case .naive: "천진난만한"
        case .modest: "조심스러운"
        case .mild: "의젓한"
        case .quiet: "냉정한"
        case .bashful: "수줍은"
        case .rash: "덜렁대는"
        case .calm: "차분한"
        case .gentle: "얌전한"
        case .sassy: "건방진"
        case .careful: "신중한"
        case .quirky: "변덕스러운"
        }
    }
    var teamEnable: String { "팀 기능 켜기" }
    var teamCreate: String { "팀 만들기" }
    var teamCreateNamePlaceholder: String { "새 팀 이름" }
    var teamNameInvalid: String { "팀 이름은 1~12자로 입력해 주세요" }
    var teamNameSharedCaption: String { "바꾸면 팀원 모두의 팀 이름이 바뀌어요" }
    var teamJoin: String { "코드로 참여" }
    var teamCodePlaceholder: String { "팀 코드 붙여 넣기" }
    var teamCodeInvalid: String { "팀 코드가 올바르지 않아요" }
    var teamCopyCode: String { "코드 복사" }
    var teamLeave: String { "팀 나가기" }
    var teamName: String { "팀 이름" }
    var teamSwitch: String { "팀 바꾸기" }
    var teamStepOut: String { "다른 팀 만들기·참여" }
    var teamSaved: String { "저장한 팀" }
    var teamEnterSaved: String { "들어가기" }
    func teamDefaultName(_ n: Int) -> String { "팀 \(n)" }
    var teamNickname: String { "닉네임" }
    var teamNicknameInvalid: String { "닉네임은 1~12자로 입력해 주세요" }
    var teamNotifications: String { "팀 알림" }
    var teamCoreTime: String { "코어타임" }
    var teamSeason: String { "광장 계절" }
    func teamSeasonName(_ choice: PlazaSeasonChoice) -> String {
        switch choice {
        case .auto: "달력 따라 자동"
        case .spring: "봄"
        case .summer: "여름"
        case .autumn: "가을"
        case .winter: "겨울"
        }
    }
    func teamHour(_ h: Int) -> String { "\(h)시" }
    /// "11월 5일 14:02" — 사용자의 달력과 시간대로.
    func teamScheduleDate(_ date: Date, calendar: Calendar = .current) -> String {
        Self.scheduleDateLock.lock()
        defer { Self.scheduleDateLock.unlock() }
        if Self.scheduleDateFormatter.calendar != calendar {
            Self.scheduleDateFormatter.calendar = calendar
            Self.scheduleDateFormatter.timeZone = calendar.timeZone
        }
        return Self.scheduleDateFormatter.string(from: date)
    }
    /// 설정 화면이 그려질 때마다 만들지 않도록 하나만 둔다. 달력이 바뀐 때만 다시 맞춘다.
    private static let scheduleDateLock = NSLock()
    nonisolated(unsafe) private static let scheduleDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "M월 d일 HH:mm"
        return f
    }()
    var teamScheduleDefaultCaption: String { "모든 팀원에게 같이 적용돼요 · 앞뒤 1시간은 노을이 져요" }
    func teamScheduleChangedCaption(name: String, when: String) -> String {
        "모든 팀원에게 같이 적용돼요 · \(name)님이 \(when)에 바꿨어요"
    }
    /// 팀이 준비된 기기가 사용량을 회사 대시보드로 보낸다는 안내. 보낸 적이 없으면 그렇게 말한다.
    func teamUsageReportCaption(lastSent: Date?) -> String {
        guard let date = lastSent else { return "회사 대시보드로 보내는 중 · 아직 안 보냄" }
        return "회사 대시보드로 보내는 중 · \(teamScheduleDate(date))"
    }
    var teamIncompatiblePeer: String { "다른 버전을 쓰는 팀원이 있어요. 모두 최신 버전으로 업데이트해 주세요" }
    var plazaOpen: String { "광장 열기" }
    var plazaWindowTitle: String { "팀 광장" }
    var plazaDittoName: String { "메타몽" }
    func plazaDecoyFound(nickname: String) -> String { "\(nickname)님이 메타몽을 찾았어요!" }
    func plazaMimicFound(finder: String, owner: String) -> String { "\(finder)님이 \(owner)의 메타몽을 찾았어요!" }
    /// 창 제목. 저장한 팀 이름이 있으면 함께 보인다.
    func plazaWindowTitle(teamName: String?) -> String { teamName.map { "\(plazaWindowTitle) · \($0)" } ?? plazaWindowTitle }
    var plazaBoardHint: String { "스페이스바를 눌러 소식판 보기" }
    var plazaFortuneHint: String { "스페이스바를 눌러 포춘쿠키 깨기" }
    var plazaFortuneAgainHint: String { "스페이스바를 눌러 쪽지 다시 보기" }
    func plazaFortuneAction(_ action: String) -> String { "행운의 행동 · \(action)" }
    var plazaFortuneLines: [String] { [
        "오래 바라던 일이 곧 이루어져요",
        "귀한 인연이 가까이 와 있어요",
        "좋은 기회가 문을 두드려요",
        "뜻밖의 곳에서 도움이 와요",
        "오늘은 천천히 가도 괜찮아요",
        "뜻밖의 칭찬이 찾아올 거예요",
        "오랜 고민이 스르르 풀려요",
        "당신의 노력이 곧 열매를 맺어요",
        "멀리서 좋은 소식이 오고 있어요",
        "새로운 길이 눈앞에 열려요",
        "마음먹은 일이 뜻대로 풀려요",
        "행운이 당신 쪽으로 오고 있어요",
        "머지않아 큰 박수를 받게 돼요",
        "당신의 진심이 곧 전해져요",
        "좋은 변화가 이미 시작됐어요",
        "오늘 저녁은 발걸음이 가벼워요",
        "즐거운 여행이 당신을 기다려요",
        "잘될 일만 남아 있어요",
        "좋은 사람이 당신 곁에 머물러요",
        "기분 좋은 우연이 찾아와요",
        "당신의 때가 다가오고 있어요",
        "따뜻한 말 한마디를 듣게 돼요",
        "꿈꾸던 일에 한 걸음 다가서요",
        "작은 기적이 오늘 일어나요",
        "작은 친절이 크게 돌아와요",
        "당신 편이 한 명 더 생겨요",
        "당신의 노력을 하늘이 알아요",
        "마음 맞는 벗을 만나게 돼요",
        "행운의 여신이 당신에게 미소 지어요",
        "복이 제 발로 찾아오는 날이에요",
        "근심은 줄고 웃음은 늘어요",
        "남은 하루는 순조롭게 흘러가요",
        "호박이 넝쿨째 굴러들어와요",
        "꿩 먹고 알 먹는 일이 생겨요",
        "당신의 하루는 헛되지 않았어요",
        "경사가 겹치는 날이에요",
        "만사가 술술 풀리는 날이에요",
        "지금까지 정말 잘해 왔어요",
        "가장 힘든 구간은 이미 지났어요",
        "지갑이 두둑해질 운이에요",
        "횡재수가 있는 날이에요",
        "설레는 일이 곧 찾아와요",
        "오늘 하루가 가뿐하게 지나가요",
        "누군가 당신을 좋게 보고 있어요",
        "몸도 마음도 가뿐한 날이에요",
        "웃음소리가 끊이지 않는 날이에요",
        "손대는 것마다 잘 풀려요",
        "올해 가장 크게 웃을 날이 와요",
        "오래 간직할 순간이 찾아와요",
        "고대하던 날이 성큼 다가와요",
        "조금만 더 가면 좋은 일이 있어요",
        "근사한 제안을 받게 될 거예요",
        "웃으며 손뼉 칠 일이 생겨요",
        "발 닿는 곳마다 꽃길이에요",
        "돼지꿈 같은 행운이 찾아와요",
        "잔칫날 같은 하루가 와요",
        "쉬어 가도 늦지 않아요",
        "오늘의 운세는 대길이에요",
        "마음먹은 만큼 해내는 날이에요",
        "마음 가는 대로 해도 좋아요",
        "좋은 날이 생각보다 가까워요",
        "한턱낼 만큼 좋은 일이 생겨요",
        "어깨춤이 절로 나는 날이에요",
        "입꼬리가 내려올 틈이 없어요",
        "조용한 응원이 곁에 있어요",
        "콧노래가 나오는 하루예요",
        "반가운 연락이 올 거예요",
        "당신의 솜씨는 정말 훌륭해요",
        "오늘의 당신은 누구보다 든든해요",
        "당신은 곁에 두고 싶은 사람이에요",
        "당신의 미소가 주변을 밝혀요",
        "당신은 생각보다 훨씬 강해요",
        "당신의 따뜻함을 모두가 알아요",
        "당신은 많은 사람에게 사랑받아요",
        "당신은 누군가의 자랑이에요",
        "당신의 용기가 길을 열어요",
        "당신은 믿음직한 사람이에요",
        "답은 이미 당신 안에 있어요",
        "당신의 친절은 잊히지 않아요",
        "당신은 복을 나누는 사람이에요",
        "당신의 진가가 곧 드러나요",
        "당신을 믿는 사람이 많아요",
        "당신의 말에는 온기가 있어요",
        "당신은 누군가의 좋은 기억이에요",
        "당신 덕분에 웃는 사람이 있어요",
        "따뜻한 눈길이 당신을 향해요",
        "사람을 끄는 매력이 있어요",
        "어디에 있어도 당신은 빛나요",
        "오늘도 수고한 당신, 복 받아요",
        "인복이 많은 사람이에요",
        "당신의 오늘은 분명 잘될 거예요",
        "당신은 크게 될 사람이에요",
        "볼수록 정이 가는 사람이에요",
        "생각보다 일이 빨리 풀려요",
        "당신은 좋은 판단을 하는 사람이에요",
        "오늘 하루는 생각보다 잘 끝나요",
        "하늘이 아끼는 사람이에요",
        "오늘의 주인공은 당신이에요",
        "고단함을 잊게 할 일이 생겨요",
        "당신이 오면 분위기가 살아나요",
        "당신 손을 거치면 뭐든 좋아져요",
        "오늘의 수고는 꼭 보답받아요",
        "웃으면 복이 와요",
        "고생 끝에 낙이 와요",
        "뜻이 있는 곳에 길이 있어요",
        "당신은 오늘도 잘하고 있어요",
        "당신은 옳은 길 위에 있어요",
        "지금 애쓰는 일이 곧 빛을 봐요",
        "쌓였던 피로가 오늘 풀려요",
        "오늘은 뭐든 해낼 수 있는 날이에요",
        "비 온 뒤에 땅이 굳어요",
        "지성이면 감천이에요",
        "힘든 고비는 오늘로 끝이에요",
        "공든 탑은 무너지지 않아요",
        "걱정하던 일은 별일 없이 지나가요",
        "오늘의 운은 온전히 당신 편이에요",
        "버틴 만큼 좋은 날이 길어져요",
        "무거운 짐을 곧 내려놓게 돼요",
        "곧 한숨 돌릴 여유가 생겨요",
        "당신이라서 해낼 수 있어요",
        "해 온 대로만 해도 충분해요",
        "애쓴 하루 끝에 좋은 일이 와요",
        "두드리는 문은 열려요",
        "애쓴 보람을 곧 느끼게 돼요",
        "꿈은 이루어져요",
        "누군가 당신의 수고를 알고 있어요",
        "오늘 흘린 땀은 배신하지 않아요",
        "당신의 끈기가 결국 이겨요",
        "막막하던 일에 실마리가 보여요",
        "어깨가 가벼워지는 소식이 와요",
        "지친 마음에 기운이 차올라요",
        "기운이 샘솟는 하루가 돼요",
        "당신이 맡으면 일이 잘 굴러가요",
        "하는 일마다 손발이 척척 맞아요",
        "당신은 오늘도 한 뼘 자랐어요",
        "오늘의 당신은 참 대견해요",
        "겨울이 깊을수록 봄이 가까워요",
        "자신을 믿어도 좋은 날이에요",
        "오늘의 걱정은 금세 작아져요",
        "당신은 지금도 충분히 멋져요",
        "든든한 지원군이 나타나요",
        "오늘의 당신에게 박수를 보내요",
        "당신이 해낸 일은 오래 남아요",
        "지금 하는 일은 잘될 일이에요",
        "깜짝 놀랄 만큼 좋은 일이 와요",
        "행운이 어깨를 톡톡 두드려요",
        "달력에 동그라미 칠 날이 생겨요",
        "당신의 내일은 오늘보다 더 좋아요",
        "당신의 목소리는 사람을 편하게 해요",
        "마음씨가 고와 복을 받아요",
        "어려운 일도 당신 앞에선 쉬워져요",
        "애정운이 활짝 피는 날이에요",
        "사람이 따르는 운이 들어와요",
        "오늘은 운수대통이에요",
        "오늘은 유난히 운이 좋아요",
        "오늘은 하는 일마다 순조로워요",
        "뜻을 함께할 사람을 만나요",
        "오늘 당신은 꼭 필요한 사람이에요",
        "당신 덕분에 모두가 한숨 돌려요",
        "두 손 가득 좋은 것을 들게 돼요",
        "좋은 사람들 속에서 크게 웃어요",
        "한 고비 넘으면 평지가 나와요",
        "생각지 못한 덤이 따라와요",
        "뭘 골라도 당첨인 날이에요",
        "웃을 일이 차곡차곡 쌓여요",
        "좋은 벗이 좋은 소식을 들고 와요",
        "오늘은 운도 당신 일을 거들어요",
        "엉킨 일이 가지런히 정리돼요",
        "배꼽 잡고 웃을 일이 생겨요",
        "좋은 사람이 먼저 손을 내밀어요",
        "좋은 흐름이 한동안 이어져요",
        "오늘 하루는 복이 가득해요",
        "행운의 열쇠는 당신 손에 있어요",
        "당신이 있어 든든한 사람이 많아요",
        "당신의 별이 유난히 밝은 날이에요",
        "잔잔한 기쁨이 하루를 채워요",
        "오늘은 말이 잘 통하는 날이에요",
        "좋은 것만 눈에 들어오는 날이에요",
        "누구를 만나도 반가운 날이에요",
        "행운이 당신 뒤를 졸졸 따라다녀요",
        "마음이 봄날처럼 포근해져요",
        "반짝이는 생각이 떠오르는 날이에요",
        "기다린 보람이 있는 날이에요",
        "당신은 운을 타고난 사람이에요",
        "당신의 한마디에 힘이 실려요",
        "당신의 꾸준함이 큰일을 해내요",
        "오늘 밤은 마음 편히 쉬게 돼요",
        "당신이 지나간 자리는 따뜻해요",
        "힘이 나는 소식이 곧 도착해요",
        "당신의 인사는 하루를 환하게 해요",
        "기대하지 않은 선물이 와요",
        "좋은 예감이 그대로 맞아요",
        "오늘의 작은 성공이 크게 자라요",
        "오늘 해낸 일이 내일의 힘이 돼요",
        "새로 시작하기 좋은 날이에요",
        "망설이던 일에 용기가 나요",
        "날마다 좋은 날이에요",
        "지나고 보면 잘한 선택이에요",
        "당신은 끝까지 해내는 사람이에요",
        "지금 이 순간도 충분히 좋아요",
        // 201번째부터는 두 줄 운세다. \n 이 쪽지의 줄바꿈이다.
        "기대하지 않은 곳에서\n오늘 가장 좋은 일이 생겨요",
        "지금 걷는 길 끝에는\n바라던 풍경이 기다려요",
        "우연히 스친 만남이\n오래가는 인연이 돼요",
        "좋은 일은 늦는 법이 없어요\n꼭 맞는 때에 도착해요",
        "당신이 걱정하는 그 일은\n생각보다 훨씬 잘 풀려요",
        "행운은 준비된 사람을 찾아요\n당신은 이미 준비됐어요",
        "올해가 가기 전에\n소원 하나가 꼭 이루어져요",
        "멀리 돌아온 것 같아도\n그것이 가장 빠른 길이었어요",
        "잘하고 있는지 걱정된다면\n잘하고 있다는 뜻이에요",
        "오늘 밤 하늘의 별 하나는\n당신의 소원을 듣고 있어요",
        "조금 늦게 피는 꽃이\n더 오래 향기로워요",
        "당신이 건넨 따뜻한 말은\n오래도록 누군가를 지켜 줘요",
        "한 걸음 내디딜 용기만 있으면\n나머지 길은 저절로 열려요",
        "당신은 스스로 아는 것보다\n훨씬 더 많은 것을 해냈어요",
        "어려워 보이던 일도\n막상 해 보면 금방 풀려요",
        "오늘 누군가는\n당신을 만난 것을 고마워해요",
        "오늘 하루를 버틴 당신에게\n내일은 더 다정해요",
        "당신의 정직함은\n어디서나 믿음으로 돌아와요",
        "가장 좋은 날은\n아직 달력에 남아 있어요",
        "새 친구 한 명이\n당신의 세상을 넓혀 줘요",
        "오늘 내미는 손을\n누군가 꼭 잡아 줄 거예요",
        "당신이 가는 곳마다\n좋은 사람들이 모여들어요",
        "한 번 더 해 보려는 마음이\n당신을 끝까지 데려다줘요",
        "잃어버린 줄 알았던 기회가\n다른 모습으로 돌아와요",
        "기쁜 일은 혼자 오지 않아요\n좋은 일 하나가 더 따라와요",
        "오늘 견딘 시간은\n고스란히 당신의 실력이 돼요",
        "당신의 다정함은\n돌고 돌아 당신에게 와요",
        "오늘의 작은 용기가\n내일의 큰 자랑이 돼요",
        "기다림이 길었던 만큼\n기쁨도 오래 머물러요",
        "당신의 눈이 머문 곳에\n오늘의 행운이 숨어 있어요",
        "당신이 아끼는 사람들도\n당신을 그만큼 아껴요",
        "조용히 쌓아 온 것들이\n어느 날 한꺼번에 빛나요",
        "당신이 믿어 준 사람이\n그 믿음에 꼭 답해요",
        "마음이 무거운 날일수록\n좋은 소식은 더 빨리 와요",
        "잠시 구름이 끼어도\n당신의 하늘은 곧 개어요",
        "사랑받고 있다는 사실을\n오늘 다시 알게 돼요",
        "오늘 하루도 당신답게 빛나요\n그것만으로 충분해요",
        "작은 것에 기뻐하는 당신에게\n더 큰 기쁨이 찾아와요",
        "오늘 지친 만큼\n내일은 더 크게 웃게 돼요",
        "꿈은 달아나지 않아요\n당신이 다가가는 만큼 가까워져요",
        "오늘 어깨에 얹힌 무게는\n밤이 오면 스르르 내려가요",
        "올해의 당신은\n작년의 당신이 바라던 사람이에요",
        "좋은 소문이 당신을 앞질러 가요\n가는 곳마다 환영받아요",
        "당신이 고른 사람들은\n당신을 실망시키지 않아요",
        "이 쪽지를 읽은 순간부터\n운이 좋아지기 시작했어요",
        "오늘은 조금 쉬어도 좋아요\n좋은 일은 당신을 기다려 줘요",
        "오늘이 유난히 길었다면\n그만큼 많이 해낸 날이에요",
        "당신의 하루가 고단했다면\n좋은 일이 그만큼 가까워요",
        "당신은 혼자가 아니에요\n같이 가는 사람들이 있어요",
        "해야 할 일이 많은 날에도\n당신은 잘 헤쳐 나가요",
        "잘 풀리지 않던 그 일도\n곧 당신 손에서 마무리돼요",
        "오늘 들인 수고 하나하나가\n좋은 일이 되어 돌아와요",
        "당신이 포기하지 않은 일은\n반드시 좋은 끝을 봐요",
        "오늘 하루도 무사히 끝나요\n돌아가는 길이 가벼워요",
        "지금 하는 고생은\n훗날 가장 든든한 자랑이 돼요",
        "숨 한번 크게 쉬어요\n좋은 일이 바로 뒤에 와 있어요",
        "아무도 몰라주는 것 같아도\n당신의 애씀은 다 쌓이고 있어요",
        "당신이 버텨 낸 하루하루가\n곧 큰 보람으로 돌아와요",
        "힘든 날은 길지 않아요\n좋은 날이 벌써 다음 차례예요",
        "지금 숨이 찬 건\n오르막을 거의 다 올라서예요",
        "한 걸음씩만 가도 충분해요\n당신은 이미 멀리 왔어요",
        "오늘의 귀인은\n당신에게 먼저 웃어 주는 사람이에요",
        "세상은 애쓰는 사람을\n끝내 모른 척하지 않아요",
        "곧 축하받을 일이 생겨요\n축하는 넉넉히 받아 두세요",
        "당신이 심은 나무 그늘에서\n훗날 여러 사람이 쉬어요",
        "만날 사람은 꼭 만나게 돼요\n좋은 인연이 오고 있어요",
        "당신의 한 해는\n끝으로 갈수록 좋아져요",
        "지금 하려는 그 일은\n하늘이 돕는 일이에요",
        "눈에 띄지 않는 수고일수록\n가장 오래 빛나요",
        "한 사람의 진심 어린 응원이\n당신에게 닿는 날이에요",
        "소원은 말하는 순간부터\n이루어질 준비를 해요",
        "운명은 용기 있는 사람 편이에요\n오늘은 당신 편이에요",
        "착한 일을 쌓은 집에는\n반드시 기쁜 일이 찾아와요",
        "오늘의 걱정은 오늘까지예요\n내일은 새 기운이 와요",
        "당신은 이미 충분히 잘했어요\n남은 일은 운이 거들어요",
        "오늘 못다 한 일은\n내일의 당신이 거뜬히 해내요",
        "큰돈보다 귀한 것이\n곧 당신 손에 들어와요",
        "당신이 지나온 어려움은\n모두 당신의 힘이 됐어요",
        "당신 차례가 오고 있어요\n줄은 생각보다 짧아요",
        "복 받을 일을 했으니\n복 받을 일만 남았어요",
        "웃을 준비를 해 두세요\n재미있는 일이 오고 있어요",
        "지금 이 순간에도\n좋은 일은 당신을 향해 오고 있어요",
        "오늘 당신이 한 일은\n누군가에게 큰 힘이 됐어요",
        "오늘의 당신이 있어서\n내일의 당신이 편안해요",
        "급한 일이 몰려와도\n당신은 하나씩 다 해내요",
        "기운이 없는 날에도\n행운은 당신 곁을 지켜요",
        "느린 것 같아도\n당신의 속도가 가장 정확해요",
        "지금은 보이지 않아도\n당신은 분명 나아가고 있어요",
        "좋은 일이 생기려는지\n괜히 기분이 좋아지는 날이에요",
        "오늘 가장 애쓴 사람에게\n가장 좋은 운이 돌아가요",
        "당신이 웃으면\n오늘 하루도 따라 웃어요",
        "바람이 등을 밀어 주는 날이에요\n어디로 가든 수월해요",
        "작은 행운이 줄지어 와요\n첫 번째는 이미 도착했어요",
        "먼 훗날 오늘을 떠올리며\n참 좋은 날이었다고 말해요",
        "쉬운 길은 아니었지만\n당신은 여기까지 잘 왔어요",
        "한숨이 나오는 날에도\n당신 편은 생각보다 많아요",
        "당신의 성실함은\n가장 필요한 순간에 빛나요",
        "심은 줄도 몰랐던 씨앗이\n오늘 조용히 싹을 틔워요",
        "문 하나가 닫힌 자리에서\n더 넓은 창이 열려요",
        "오늘 하루의 끝에는\n웃으며 돌아볼 일이 남아요",
    ] }
    var plazaFortuneActions: [String] { [
        "온천 들르기",
        "팀원에게 인사",
        "불꽃 한 발",
        "큰 나무 흔들기",
        "모닥불 옆에 앉기",
        "춤 한 곡",
        "연못에 풍덩",
        "풀숲에 숨기",
        "단체 사진",
        "점프 세 번",
        "하트 보내기",
        "광장 한 바퀴",
    ] }
    var plazaCampfireLightHint: String { "스페이스바를 눌러 모닥불 피우기" }
    /// 집중 남은 시간. 1분 미만도 "1분"으로 올림해 보인다.
    func plazaFocusRemaining(seconds: TimeInterval) -> String {
        let minutes = max(1, Int((seconds / 60).rounded(.up)))
        guard minutes >= 60 else { return "\(minutes)분 남음" }
        let h = minutes / 60, m = minutes % 60
        return m == 0 ? "\(h)시간 남음" : "\(h)시간 \(m)분 남음"
    }
    /// 집중 중인 팀원 메뉴의 상태 줄.
    func plazaFocusStatus(seconds: TimeInterval) -> String { "🔥 집중 중 · " + plazaFocusRemaining(seconds: seconds) }
    func plazaFocusDuration(minutes: Int) -> String { minutes % 60 == 0 ? "\(minutes / 60)시간" : "\(minutes)분" }
    var plazaCampfireJoinHint: String { "스페이스바를 눌러 같이 집중하기" }
    /// 앉아 있는 동안의 안내. `remaining`은 `plazaFocusRemaining`의 결과.
    func plazaFocusHint(remaining: String) -> String { "🔥 \(remaining) · 방향키로 일어나기" }
    func plazaCampfireMenuTitle(isJoin: Bool) -> String { isJoin ? "같이 집중하기" : "모닥불" }
    func plazaCampfireRow(minutes: Int) -> String { "\(plazaFocusDuration(minutes: minutes)) 집중" }
    var plazaCampfireFull: String { "자리가 없어요" }
    func plazaCampfireToggle(isLit: Bool) -> String { isLit ? "불 끄기" : "불 켜기" }
    func plazaMemberHint(nickname: String) -> String { "스페이스바를 눌러 \(nickname)에게 말 걸기" }
    /// While I am disguised as a teammate: who, and the time left (rounded up, never below 0:00).
    func plazaMimicHint(nickname: String, seconds: TimeInterval) -> String {
        let left = max(0, Int(seconds.rounded(.up)))
        return "\(KoreanParticle.direction.attach(to: nickname)) 변신 중 · \(left / 60):\(String(format: "%02d", left % 60))"
    }
    var plazaDivingHint: String { "잠수 중 · 물가 팀원을 바라보고 C로 끌어들이기" }
    func plazaPullHint(nickname: String) -> String { "C를 눌러 \(nickname) 물속으로 끌어들이기" }
    var plazaIceHint: String { "얼음 위예요 · Z로 얼음 깨기" }
    var plazaHiddenHint: String { "풀숲에 숨었어요 · 팀원이 옆에 오면 Z로 놀래키기" }
    func plazaStartleHint(nickname: String) -> String { "Z를 눌러 \(nickname) 놀래키기" }
    var plazaStartleManyHint: String { "Z를 눌러 옆에 있는 팀원 놀래키기" }
    var plazaMenuGreet: String { "인사하기" }
    var plazaMenuTackle: String { "몸통박치기" }
    var plazaMenuDrag: String { "끌어당기기" }
    var plazaJump: String { "점프 · 물놀이" }
    var plazaShortcutsTitle: String { "단축키" }
    func plazaShortcutThrow(_ season: PlazaSeason) -> String {
        switch season {
        case .spring: "분홍 꽃"
        case .summer: "풍선"
        case .autumn: "낙엽 뭉치"
        case .winter: "눈뭉치"
        }
    }
    var plazaShortcutArrows: String { "방향키" }
    var plazaShortcutWalk: String { "걷기" }
    var plazaShortcutRun: String { "달리기" }
    var plazaShortcutTalk: String { "말 걸기" }
    var plazaShortcutChat: String { "한마디" }
    var plazaShortcutEmotes: String { "말풍선" }
    var plazaShortcutZoom: String { "확대·축소" }
    var plazaShortcutDanceFirework: String { "춤 · 불꽃" }
    var plazaShortcutPray: String { "기도(알)" }
    /// 오늘의 기도 부화를 이미 썼을 때 알의 안내 줄 앞에 붙는 말. 기도 자체는 그대로 된다.
    var plazaPrayerHatchUsedHint: String { "오늘은 기도로 이미 부화시켰어요 · 내일 다시 기도로 부화할 수 있어요" }
    /// 기도한 직후 잠깐 보이는 횟수.
    func plazaPrayedHint(prayers: Int, hatchUsed: Bool = false) -> String {
        hatchUsed ? plazaPrayerHatchUsedHint + " · 기도 \(prayers)번" : "기도 \(prayers)번"
    }
    /// 알일 때 위쪽 안내 줄. 아직 기도한 적이 없으면 방법만 보인다.
    func plazaPrayHint(prayers: Int, hatchUsed: Bool = false) -> String {
        let how = hatchUsed ? "A를 눌러 기도하기 · " + plazaPrayerHatchUsedHint : "A를 눌러 기도하기"
        return prayers > 0 ? how + " · 기도 \(prayers)번" : how
    }
    /// 광장에서 주운 아이템. 조사까지 붙인 목적어 꼴이다.
    func plazaItemObject(_ kind: ItemKind) -> String {
        switch kind {
        case .rareCandy: "이상한 사탕을"
        case .mint: "민트를"
        case .shinyCharm: "이로치 부적을"
        }
    }
    func plazaPickedUp(_ kind: ItemKind) -> String { "\(plazaItemObject(kind)) 주웠어요! 가방에 넣었어요" }
    /// 나무 세 번째 때림에서 떨어진 아이템을 가방에 넣었다(받은 것이라 주울 것이 남지 않으니 "주웠어요" 대신).
    func plazaTreeDropped(_ kind: ItemKind) -> String {
        let subject = switch kind {
        case .rareCandy: "이상한 사탕이"
        case .mint: "민트가"
        case .shinyCharm: "이로치 부적이"
        }
        return "나무에서 \(subject) 떨어졌어요! 가방에 넣었어요"
    }
    func plazaMemberPickedUp(nickname: String, kind: ItemKind) -> String { "\(nickname)님이 \(plazaItemObject(kind)) 주웠어요" }
    /// 이름을 아직 모르는 팀원.
    var plazaGroupPhotoSomeone: String { "팀원" }
    /// 단체 사진 카운트다운. joined는 사진 모드인지, frontmost는 광장 창이 맨 앞인지다. 0에 사진이 클립보드에 들어가는 건 둘 다일 때뿐이라,
    /// 사진 모드인데 창이 뒤에 있으면 찍히지 않는다고 알린다. 내가 시작했으면 이름 없이, 팀원이 시작했으면 이름과 함께 알려 준다.
    func plazaGroupPhotoCountdown(starter: String?, seconds: Int, joined: Bool, frontmost: Bool) -> String {
        let head = starter.map { "\($0)님의 단체 사진 \(seconds) · " } ?? "단체 사진 \(seconds) · "
        guard joined else { return head + "P를 누르면 함께 찍어요" }
        guard frontmost else { return head + "광장 창을 앞에 두면 함께 찍혀요" }
        return head + (starter == nil ? "모두 모여요!" : "함께 찍는 중")
    }
    // 미니게임. 처음 하는 사람이 카드만 보고 바로 할 수 있게, 규칙은 세 줄로 초대 카드에 늘 같이 보인다.
    var plazaShortcutGame: String { "미니게임" }
    /// 안내판은 가장 작은 창에 꼭 맞는 줄 수라서, 미니게임 줄을 넣으며 사진 모드(P)와 단체 사진(G)을 한 줄로 합쳤다.
    var plazaShortcutPhotos: String { "사진 · 단체" }
    var plazaGameMenuTitle: String { "미니게임" }
    func plazaGameName(_ kind: PlazaGameKind) -> String {
        switch kind {
        case .bomb: "폭탄 돌리기"
        case .draw: "그림 퀴즈"
        case .berry: "열매 다섯"
        case .chip: plazaChipGameName
        case .auction: plazaAuctionGameName
        case .race: plazaRaceGameName
        case .flags: plazaFlagGameName
        case .paint: plazaPaintGameName
        }
    }
    /// Chip pass's name: the one string the game is called by (code and docs say chip).
    var plazaChipGameName: String { "싫어요, 아니 좋아요" }
    /// A run of consecutive cards held as one tile: "12–14".
    func plazaChipRun(from: Int, to: Int) -> String { "\(from)–\(to)" }
    /// The last tile of a hand with no room for the rest: "+5" cards.
    func plazaChipMore(_ n: Int) -> String { "+\(n)" }
    // The chip pass table: the deck, the chips on the card, the two buttons, the seats and my block.
    func plazaChipDeckLeft(_ n: Int) -> String { "남은 \(n)장" }
    var plazaChipOnCard: String { "카드 위 칩" }
    func plazaChipCount(_ n: Int) -> String { "×\(n)" }
    var plazaChipPassButton: String { "← 넘기기 · 칩−1" }
    func plazaChipTakeButton(chips: Int) -> String { "→ 가져가기 · 칩+\(chips)" }
    var plazaChipChatOpenHint: String { "입력 중엔 단추 클릭 · Esc 뒤 ←·→" }
    var plazaChipTurnMark: String { "◀ 차례" }
    var plazaChipMyTurn: String { "내 차례" }
    var plazaChipAway: String { "자리 비움" }
    /// The shorter form of "자리 비움" for a narrow seat box.
    var plazaChipAwayShort: String { "비움" }
    var plazaChipLeft: String { "나감" }
    func plazaChipPoints(_ n: Int) -> String { "\(n)점" }
    func plazaChipMyScore(now: Int, ifTaken: Int?) -> String { ifTaken.map { "지금 \(now)점 · 가져가면 \($0)점" } ?? "지금 \(now)점" }
    /// The second half of my score line when it breaks in two: "가져가면 51점".
    func plazaChipIfTaken(_ n: Int) -> String { "가져가면 \(n)점" }
    /// My score line when even the two halves do not fit: "33점 → 51점" (nil: "33점").
    func plazaChipMyScoreCompact(now: Int, ifTaken: Int?) -> String { ifTaken.map { "\(now)점 → \($0)점" } ?? "\(now)점" }
    /// `score` nil: an opponent's seat, whose points do not show while the game runs.
    func plazaChipSeatLabel(name: String, chips: Int, score: Int?, hidden: String? = nil) -> String {
        "\(name) 칩 \(chips)개" + (score.map { " · \($0)점" } ?? "") + (hidden.map { " · \($0)" } ?? "")
    }
    /// A seat's hidden card for the accessibility label: its number, or nil for one lying face down.
    func plazaChipHiddenLabel(_ card: Int?) -> String { card.map { "숨긴 카드 \($0)" } ?? "숨긴 카드 1장" }
    func plazaChipCardLabel(card: Int, name: String?, chips: Int) -> String { "가운데 카드 \(card)\(name.map { " \($0)" } ?? "") · 칩 \(chips)개" }
    var plazaChipCountdownNote: String { "내 차례에 ← 넘기기 · → 가져가기" }
    func plazaChipNoChipsTook(nickname: String?) -> String { "\(nickname.map { "\($0)님이 " } ?? "")칩이 없어 가져갔어요" }
    func plazaChipTurnOf(nickname: String) -> String { "\(nickname)님 차례" }
    /// The event row: `nickname` nil is me.
    func plazaChipPassed(nickname: String?) -> String { nickname.map { "\($0)님이 넘겼어요" } ?? "내가 넘겼어요" }
    /// "21 가져갔어요": no object particle, so no number needs the 을/를 choice.
    func plazaChipTook(nickname: String?, card: Int, chips: Int) -> String {
        "\(nickname.map { "\($0)님이 " } ?? "내가 ")\(card) 가져갔어요 · 칩 +\(chips)"
    }
    func plazaChipTimedOut(nickname: String?) -> String { nickname.map { "\($0)님 시간 초과 · 대신 넘겼어요" } ?? "시간이 지나 대신 넘겼어요" }
    /// `hidden`: the seat's hidden card, already counted in `cards`; nil in a game without them.
    func plazaChipResultLine(name: String, cards: Int, chips: Int, score: Int, hidden: Int? = nil) -> String {
        "\(name) 카드 \(cards) - 칩 \(chips) = \(score)점" + (hidden.map { "\(plazaChipResultHiddenMark)\($0)" } ?? "")
    }
    /// What comes before the hidden card's number at the end of a result line.
    var plazaChipResultHiddenMark: String { " · 숨김 " }
    /// A result line without its hidden card's tail (the plate drops it when the line has no room); nil when the line has none.
    func plazaChipResultLineWithoutHidden(_ line: String) -> String? {
        guard let r = line.range(of: plazaChipResultHiddenMark, options: .backwards), !line[r.upperBound...].isEmpty,
              line[r.upperBound...].allSatisfy(\.isNumber) else { return nil }
        return String(line[..<r.lowerBound])
    }
    func plazaChipResultLeft(name: String) -> String { "\(name) 나감" }
    func plazaChipWinner(nickname: String?) -> String { nickname.map { "\($0)님이 이겼어요!" } ?? "내가 이겼어요!" }
    func plazaChipTie(names: [String]) -> String { "공동 1등 \(names.joined(separator: " · "))" }
    var plazaChipCloseHint: String { "스페이스나 Esc로 닫기" }
    var plazaChipNoChipsNote: String { "칩이 없어요 · 곧 자동으로 가져가요" }
    var plazaChipAwayNote: String { "자리 비움 · ←나 →를 누르면 돌아와요" }
    /// The roster line for a teammate who is not at the table. `cardsLeft` is the deck's count as the table shows it; nil for a copy that has no payload.
    func plazaChipStatus(cardsLeft: Int?) -> String { "\(plazaChipGameName) 진행 중" + (cardsLeft.map { " · \(plazaChipDeckLeft($0))" } ?? "") }
    /// The top banner when the game ends level; a single winner gets `plazaGameWinBanner`.
    func plazaChipTieBanner(names: [String]) -> String { "🏆 \(plazaChipGameName) 공동 1등: \(names.joined(separator: " · "))" }
    /// The count piece of a taken row that is too narrow for every point card: "+4" then "외 3장" (the cards after the first).
    func plazaAuctionTakenMore(_ n: Int) -> String { "외 \(n)장" }
    var plazaAuctionGameName: String { "숫자 경매" }
    var plazaRaceGameName: String { "장애물 달리기" }
    /// The roster line for a teammate who is not racing.
    var plazaRaceStatus: String { "\(plazaRaceGameName) 진행 중" }
    /// The top banner when the race ends level; a single winner gets `plazaGameWinBanner`.
    func plazaRaceTieBanner(names: [String]) -> String { "🏆 \(plazaRaceGameName) 공동 1등: \(names.joined(separator: " · "))" }
    var plazaAuctionPickGuide: String { "←→ 고르기 · ↑ 내기" }
    var plazaAuctionPicking: String { "고르는 중…" }
    func plazaAuctionDeckLeft(_ n: Int) -> String { "남은 \(n)장" }
    /// The point cards' range as the rules state it ("-5~+10"): the lowest and highest of the deck, never a typed number.
    func plazaAuctionRangeNumbers(of cards: [Int] = PlazaAuction.pointCards) -> String {
        "\(PlazaAuction.label(cards.min() ?? 0))~\(PlazaAuction.label(cards.max() ?? 0))"
    }
    /// The line above the table's point card ("점수 카드 -5~+10"): the game's whole range, not what is left of it.
    func plazaAuctionRange(of cards: [Int] = PlazaAuction.pointCards) -> String { "점수 카드 \(plazaAuctionRangeNumbers(of: cards))" }
    /// The note beside the pot's point card while cards are carried over: their sum, as a point label.
    func plazaAuctionCarried(sum: Int) -> String { "함께 걸림 · 합 \(PlazaAuction.label(sum))" }
    func plazaAuctionMyScore(_ n: Int) -> String { "지금 \(n)점" }
    var plazaAuctionRemovedNote: String { "이 가운데 3장은 빠져 있어요" }
    var plazaAuctionAway: String { "자리 비움" }
    var plazaAuctionLeft: String { "나감" }
    /// VoiceOver: "지아 · 카드 9장 · 가져감 +4 -2 · 냈어요"; what is empty is left out.
    func plazaAuctionSeatLabel(name: String, held: Int, taken: [Int], played: Bool) -> String {
        var parts = [name, "카드 \(held)장"]
        if !taken.isEmpty { parts.append("가져감 " + taken.map(PlazaAuction.label).joined(separator: " ")) }
        if played { parts.append("냈어요") }
        return parts.joined(separator: " · ")
    }
    /// VoiceOver: "걸린 점수 카드 +6 +7 · 합 +13".
    func plazaAuctionPotLabel(_ pot: [Int]) -> String {
        "걸린 점수 카드 " + pot.map(PlazaAuction.label).joined(separator: " ") + " · 합 " + PlazaAuction.label(pot.reduce(0, +))
    }
    /// VoiceOver: "14 딱충이, 선택됨" (the name once its picture is known; "선택됨" for the selected card).
    func plazaAuctionHandLabel(card: Int, name: String?, selected: Bool) -> String {
        (name.map { "\(card) \($0)" } ?? "\(card)") + (selected ? ", 선택됨" : "")
    }
    /// The guide's second row after my pick: "냈어요 · 2명 기다리는 중" (`n` seats still waited for; none: "냈어요").
    func plazaAuctionWaiting(_ n: Int) -> String { n > 0 ? "냈어요 · \(n)명 기다리는 중" : "냈어요" }
    /// The event row, `nickname` nil is me. "15 내고 +13 가져갔어요": no particle after a number (a number reads 십오 or 열다섯, so it takes no 을/를 choice).
    func plazaAuctionTook(nickname: String?, card: Int, pot: Int) -> String {
        "\(nickname.map { "\($0)님이 " } ?? "내가 ")\(card) 내고 \(PlazaAuction.label(pot)) 가져갔어요"
    }
    /// A value more than one seat played: "12 꽝(지아, 민수)".
    func plazaAuctionCancelled(card: Int, names: [String]) -> String { "\(card) 꽝(\(names.joined(separator: ", ")))" }
    /// The same without who played it, when the full form does not fit the guide.
    func plazaAuctionCancelledBare(card: Int) -> String { "\(card) 꽝" }
    var plazaAuctionAllCancelled: String { "모두 꽝 · 다음 카드와 함께 걸려요" }
    /// The last round's: nothing is carried on.
    var plazaAuctionNobodyTook: String { "모두 꽝 · 아무도 못 가져가요" }
    /// Who was played for: `names` are the other seats; empty is me alone.
    func plazaAuctionTimedOut(names: [String]) -> String {
        names.isEmpty ? "시간 초과 · 가장 작은 카드를 대신 냈어요" : "\(names.map { "\($0)님" }.joined(separator: ", ")) 시간 초과 · 가장 작은 카드"
    }
    var plazaAuctionAwayNote: String { "자리 비움 · ←→나 ↑를 누르면 돌아와요" }
    /// The away note stepped down for a guide line too narrow for it (the seat itself already says "자리 비움").
    var plazaAuctionAwayNoteShort: String { "자리 비움 · ←→↑ 누르면 돌아와요" }
    var plazaAuctionAwayNoteShortest: String { "←→↑ 누르면 돌아와요" }
    /// A rank row: "유진 14점 · +13 +1" (what the seat took, in the order taken; none: "유진 0점").
    func plazaAuctionResultLine(name: String, score: Int, taken: [Int]) -> String {
        "\(name) \(score)점" + (taken.isEmpty ? "" : " · " + taken.map(PlazaAuction.label).joined(separator: " "))
    }
    func plazaAuctionResultLeft(name: String) -> String { "\(name) 나감" }
    /// Two players: the point cards that were not played and each seat's removed number cards, "빠진 점수 카드 +3 -2 +7 · 뺀 숫자 하늘 2 5 9 · 지아 1 4 15".
    func plazaAuctionRemoved(points: [Int], cards: [(name: String, cards: [Int])]) -> String {
        (["빠진 점수 카드 " + points.map(PlazaAuction.label).joined(separator: " ")]
            + cards.enumerated().map { ($0.offset == 0 ? "뺀 숫자 " : "") + "\($0.element.name) " + $0.element.cards.map(String.init).joined(separator: " ") })
            .joined(separator: " · ")
    }
    /// The point cards still on the table at the end, which belong to nobody.
    func plazaAuctionNobody(_ pot: [Int]) -> String { "아무도 못 가져감 " + pot.map(PlazaAuction.label).joined(separator: " ") }
    func plazaAuctionWinner(nickname: String?) -> String { nickname.map { "\($0)님이 이겼어요!" } ?? "내가 이겼어요!" }
    /// The top banner when the game ends level; a single winner gets `plazaGameWinBanner`.
    func plazaAuctionTieBanner(names: [String]) -> String { "🏆 \(plazaAuctionGameName) 공동 1등: \(names.joined(separator: " · "))" }
    func plazaAuctionTie(names: [String]) -> String { "공동 1등 \(names.joined(separator: " · "))" }
    var plazaAuctionCloseHint: String { "스페이스나 Esc로 닫기" }
    /// The roster line for a teammate who is not at the table. `cardsLeft` is the deck's count as the table shows it; nil for a copy that has no payload.
    func plazaAuctionStatus(cardsLeft: Int?) -> String { "\(plazaAuctionGameName) 진행 중" + (cardsLeft.map { " · \(plazaAuctionDeckLeft($0))" } ?? "") }
    var plazaGameUnknownName: String { "새 미니게임" }
    /// A game's name by its kind on the wire: an older host's chip pass is still chip pass, a kind this version does not know is a new game.
    func plazaGameName(ofKind raw: String) -> String {
        PlazaGameKind(rawValue: raw).map(plazaGameName) ?? (raw == PlazaGameKind.legacyDraw ? plazaGameName(.draw) : raw == PlazaGameKind.legacyChip || raw == PlazaGameKind.legacyChip2 ? plazaChipGameName : raw == PlazaGameKind.legacyRace ? plazaRaceGameName : plazaGameUnknownName)
    }
    func plazaGameRules(_ kind: PlazaGameKind) -> [String] {
        switch kind {
        case .bomb: ["폭탄은 몸통박치기(C)로 넘길 수 있어요", "터질 때 들고 있으면 탈락!", "마지막 한 명이 이겨요 · 한 판 1~3분"]
        case .draw: ["돌아가며 한 명씩 무작위 제시어를 그림으로 그려요", "나머지는 한마디(Enter)로 맞혀요 · 맞히면 +10점, 그린 사람 +5점", "그림에 글자·숫자로 정답을 쓰면 반칙! · 한 판 2~12분"]
        case .berry: ["탁자에 보이는 같은 열매가 딱 5개면 스페이스로 종을 쳐요", "가장 먼저 치면 +1점, 잘못 치면 −1점이고 1초 쉬어요", "먼저 5점을 내면 이겨요 · 한 판 1~2분"]
        case .chip: ["내 차례에 칩 1개를 올리고 넘기거나(←), 가운데 카드를 가져가요(→)", "카드는 숫자만큼 벌점, 칩은 개당 -1점 · 이어진 숫자는 가장 작은 것만 세요", "숨긴 카드 1장도 벌점(끝에 공개) · 점수가 가장 낮으면 이겨요 · 한 판 5~8분"]
        case .auction: ["점수 카드(\(plazaAuctionRangeNumbers()))를 걸고 모두 1~15 카드를 몰래 한 장씩 내요", "플러스는 가장 큰 수, 마이너스는 가장 작은 수가 가져가요", "같은 수끼리는 꽝 · 점수가 가장 높으면 이겨요 · 한 판 2~4분"]
        case .race: ["장애물을 피해 위로 달려요 · 코스는 매번 달라요", "스페이스로 통나무를 뛰어넘고, 상자의 아이템은 Z로 써요", "한 판 2분 · 먼저 도착하면 이겨요"]
        case .flags: ["마임맨이 든 깃발 순서를 기억해요", "← 청기 · → 백기 · 순서대로 똑같이 눌러요", "틀리거나 늦으면 탈락 · 마지막 한 명이 이겨요"]
        case .paint: ["걸어 다닌 칸이 내 색으로 칠해져요 · 남의 칸도 밟으면 내 것", "짝수면 두 팀, 홀수면 개인전 · 90초", "가장 많이 칠한 쪽이 이겨요 · 2~20명"]
        }
    }
    func plazaGameMenuRow(_ kind: PlazaGameKind) -> String { "\(plazaGameName(kind)) 열기" }
    var plazaGameMenuBusy: String { "지금 다른 판이 열려 있어요" }
    func plazaGameMenuWait(seconds: Int) -> String { "\(seconds)초 뒤에 판을 열 수 있어요" }
    var plazaGameMenuEgg: String { "알은 걸을 수 없어 판을 열 수 없어요" }
    var plazaGameMenuHowTo: String { "판을 열면 30초 동안 참가할 팀원을 모아요" }
    // Berry five's table: the head, the rule, the bell's stand-in word, the wrong-bell marks and the VoiceOver label of a seat.
    var plazaBerryHead: String { "열매 다섯 · 먼저 5점" }
    var plazaBerryRule: String { "탁자 위 같은 열매 딱 5개면 스페이스!" }
    var plazaBerryBellFallback: String { "종" }
    var plazaBerryWrongMark: String { "✕" }
    var plazaBerryWrongRest: String { "1초 쉬기" }
    var plazaBerryBellMark: String { "🔔" }
    func plazaBerrySeatLabel(name: String, score: Int) -> String { "\(name) \(score)점" }
    /// The table's chat badge: how many lines showed no bubble; pressing it opens the chat field.
    func plazaTableChatBadgeLabel(missed: Int) -> String { "말풍선 없이 지나간 대화 \(missed)개, 눌러서 대화 입력창 열기" }
    // The event line, the result and the closing hint. `nickname` nil: me.
    func plazaBerryRang(nickname: String?, ms: Int) -> String {
        "\(nickname.map { "\($0)님이" } ?? "내가") 종을 쳤어요 · \(String(format: "%.2f", Double(ms) / 1000))초 · +1점"
    }
    func plazaBerryMissed(nickname: String?, tookPoint: Bool) -> String {
        "\(nickname.map { "\($0)님이" } ?? "내가") 잘못 쳤어요 · \(tookPoint ? "−1점" : plazaBerryWrongRest)"
    }
    func plazaBerryWinner(nickname: String?) -> String { nickname.map { "\($0)님이 이겼어요!" } ?? "내가 이겼어요!" }
    func plazaBerryTie(names: [String]) -> String { "공동 1등 \(names.joined(separator: " · "))" }
    func plazaBerryRank(place: Int, nickname: String, score: Int, tied: Bool) -> String { "\(tied ? "공동 " : "")\(place)등 \(nickname) \(score)점" }
    /// Under the countdown digit on the centre plate: nothing else tells a first-time player the cards turn by themselves.
    var plazaBerryCountdownNote: String { "카드는 저절로 넘어가요" }
    var plazaBerryCloseHint: String { "스페이스나 Esc로 닫기" }
    /// The name line for a teammate who is not at the table, best score first.
    func plazaBerryStatus(scores: [(name: String, score: Int)]) -> String {
        "열매 다섯 진행 중 · " + scores.map { "\($0.name) \($0.score)" }.joined(separator: " · ")
    }
    /// The top banner when the game ends level; a single winner gets `plazaGameWinBanner`.
    func plazaBerryTieBanner(names: [String]) -> String { "🏆 열매 다섯 공동 1등: \(names.joined(separator: " · "))" }
    func plazaGameCardTitle(host: String?, game: String) -> String { host.map { "\($0)님의 \(game)" } ?? "내가 연 \(game)" }
    func plazaGameRecruiting(players: Int, seconds: Int) -> String { "참가 \(players)명 · \(seconds)초 뒤 시작" }
    func plazaGameNeedsTwo(seconds: Int) -> String { "두 명부터 시작돼요 · \(seconds)초 남음" }
    var plazaGameJoined: String { "참가했어요!" }
    var plazaGameEggNote: String { "알은 걸을 수 없어 구경만 해요" }
    var plazaGameUpdateNote: String { "앱을 업데이트하면 참가할 수 있어요" }
    /// The invitation of a game an older version opened, which this version cannot join.
    var plazaGameHostOutdatedNote: String { "판을 연 사람의 앱이 예전 버전이에요 · 그쪽이 업데이트하면 같이 할 수 있어요" }
    /// 참가자 이름 줄. 셋까지 이름을 적고 나머지는 수로 줄인다.
    func plazaGamePlayers(_ names: [String]) -> String {
        let shown = names.prefix(3).joined(separator: ", ")
        return names.count > 3 ? "참가: \(shown) 외 \(names.count - 3)명" : "참가: \(shown)"
    }
    var plazaGameButtonJoin: String { "Y 참가" }
    var plazaGameButtonDecline: String { "N 안 함" }
    var plazaGameButtonLeave: String { "N 빠지기" }
    var plazaGameButtonStart: String { "M 바로 시작" }
    // The drawing quiz panel: its tool buttons, the word's label and the pen colours' names (VoiceOver reads them).
    var plazaDrawToolPen: String { "펜" }
    var plazaDrawToolEraser: String { "지우개" }
    var plazaDrawToolFill: String { "채우기" }
    var plazaDrawToolClear: String { "모두 지우기" }
    var plazaDrawSizeSmall: String { "작게" }
    var plazaDrawSizeMedium: String { "중간" }
    var plazaDrawSizeLarge: String { "크게" }
    var plazaDrawWord: String { "제시어" }
    /// A word of typical length: the panel is as wide for a guesser as for the drawer, who sees "제시어 <word>".
    var plazaDrawWordSample: String { "가나다라" }
    /// A three-syllable name: the guesser's head line is kept wide enough for it.
    var plazaDrawNameSample: String { "가나다" }
    func plazaDrawColorName(_ index: Int) -> String {
        ["", "검정", "빨강", "주황", "노랑", "초록", "파랑", "보라", "갈색", "회색", "분홍", "살구", "흰색", "연두", "하늘", "남색", "청록"][min(max(index, 0), 16)]
    }
    // The drawing quiz while it runs. Every line is read on its own by a first-time player, so each says what to do or what happened.
    /// The board's head line. The drawer's own board names no drawer (it is me).
    func plazaDrawHead(turn: Int, of total: Int, drawer: String?) -> String {
        "차례 \(turn)/\(total) · " + (drawer.map { "그리는 사람 \($0)" } ?? "내가 그려요")
    }
    func plazaDrawTime(seconds: Int) -> String { "⏱ \(seconds)" }
    /// My turn's first frame, when drawing is about to open.
    func plazaDrawMyTurn(word: String) -> String { "내 차례! 제시어 \"\(word)\"" }
    func plazaDrawOtherEntry(nickname: String, seconds: Int) -> String { "\(nickname)님이 제시어를 정하고 있어요 · \(seconds)초" }
    var plazaDrawMyDrawing: String { "글자 없이 그림으로만 그리세요" }
    var plazaDrawOtherDrawing: String { "Enter로 정답을 말해요" }
    func plazaDrawHintLater(seconds: Int) -> String { "힌트는 \(seconds)초가 남으면 나와요" }
    func plazaDrawHintLetters(_ count: Int) -> String { "힌트 " + String(repeating: "□", count: count) + " · \(count)글자" }
    func plazaDrawHintInitials(_ initials: String) -> String { "힌트 \(initials)" }
    func plazaDrawResultSolved(word: String, solver: String) -> String { "정답은 \(word) · \(solver)님이 맞혔어요" }
    func plazaDrawResultPoints(solver: String, solverPoints: Int, drawer: String, drawerPoints: Int) -> String {
        "\(solver) +\(solverPoints)점 · \(drawer) +\(drawerPoints)점"
    }
    func plazaDrawResultTimeout(word: String) -> String { "정답은 \(word) · 아무도 못 맞혔어요" }
    /// The band across the finished drawing during the reveal.
    func plazaDrawBandSolved(word: String, drawer: String, solver: String) -> String { "정답 \(word) · 그린 사람 \(drawer) · 맞힌 사람 \(solver)" }
    func plazaDrawBandTimeout(word: String, drawer: String) -> String { "정답 \(word) · 그린 사람 \(drawer) · 아무도 못 맞혔어요" }
    var plazaDrawResultNoPoints: String { "이번 차례는 점수가 없어요" }
    var plazaDrawResultUnknown: String { "이번 차례는 건너뛰었어요" }
    /// Over the empty canvas between turns; `nickname` nil is me.
    func plazaDrawNext(nickname: String?, seconds: Int) -> String {
        nickname.map { "다음은 \($0)님 차례 · \(seconds)초" } ?? "다음은 내 차례 · \(seconds)초"
    }
    /// Over my own empty canvas while I wait: the word I will draw.
    func plazaDrawNextWord(word: String, seconds: Int) -> String { "다음은 내 차례 · 제시어 \"\(word)\" · \(seconds)초" }
    /// The name line while the quiz runs. A teammate who is not playing is told what is going on; a player sees the scores only.
    func plazaDrawStatus(scores: [(name: String, score: Int)], watching: Bool) -> String {
        let list = scores.map { "\($0.name) \($0.score)" }.joined(separator: " · ")
        return watching ? "그림 퀴즈 진행 중 · \(list)" : list
    }
    var plazaDrawRankingTitle: String { "그림 퀴즈 결과" }
    func plazaDrawRankLine(rank: Int, name: String, score: Int, tied: Bool) -> String { "\(tied ? "공동 " : "")\(rank)등 \(name) \(score)점" }
    func plazaDrawRecruiting(players: Int, seconds: Int) -> String { plazaRecruitingOf(players: players, of: PlazaDraw.maxPlayers, seconds: seconds) }
    func plazaRecruitingOf(players: Int, of cap: Int, seconds: Int) -> String { "참가 \(players)/\(cap)명 · \(seconds)초 뒤 시작" }
    var plazaDrawFull: String { "자리가 찼어요" }
    var plazaDrawOwnWordBlocked: String { "제시어가 들어 있는 말은 보낼 수 없어요" }
    var plazaDrawRight: String { "정답!" }
    /// What everyone but the solver reads when a turn is solved.
    func plazaDrawRightBy(nickname: String) -> String { "\(nickname)님 정답!" }
    var plazaDrawTimeUp: String { "시간 초과" }
    /// The drawing quiz's words: everyday nouns that can be drawn. The user chose on 2026-12-01 that the drawer is handed one of these at
    /// random instead of typing a word, and that the list holds everyday words only. Hangul syllables only, so the initials hint never
    /// shows "○"; each passes `PlazaDraw.word` unchanged and appears once (`PlazaDrawTests` checks all three). On 2026-12-15 the user asked
    /// for many more (583 became 1,633). A guess must match the word letter for letter, so a word whose synonym is already listed (경찰관
    /// beside 경찰) stays out, and a loanword is spelled the way people type it (라떼, not 라테).
    var plazaDrawWords: [String] { """
        강아지 고양이 토끼 호랑이 사자 코끼리 기린 원숭이 곰 판다 여우 늑대 다람쥐 고슴도치 하마 악어
        캥거루 코알라 펭귄 돌고래 고래 상어 문어 오징어 거북이 개구리 뱀 달팽이 나비 꿀벌 개미 거미
        잠자리 무당벌레 닭 병아리 오리 독수리 부엉이 앵무새 참새 비둘기 돼지 소 양 염소 사슴 낙타
        박쥐 쥐 햄스터 고릴라 얼룩말 코뿔소 공룡 용 해파리 꽃게 새우 금붕어 불가사리 백조 공작 홍학
        두더지 너구리 수달 물개 북극곰
        치타 하이에나 미어캣 나무늘보 개미핥기 아르마딜로 라마 들소 순록 스컹크 비버 오랑우탄 레서판다 바다코끼리 범고래 일각고래
        갈치 복어 가오리 뱀장어 메기 피라냐 해마 성게 소라 랍스터 말미잘 해삼 투구게 소라게 가리비 굴비
        날치 개복치 흰동가리 바다거북 까마귀 제비 갈매기 펠리컨 타조 두루미 딱따구리 벌새 칠면조 수탉 암탉 매미
        메뚜기 사마귀 반딧불이 장수풍뎅이 사슴벌레 쇠똥구리 모기 파리 바퀴벌레 지렁이 애벌레 번데기 전갈 지네 도마뱀 카멜레온
        코브라 방울뱀 올챙이 당나귀 젖소 말 오리너구리 날다람쥐 푸들 닥스훈트 유니콘 페가수스 불사조 구미호 해태 익룡
        매머드 사막여우
        김밥 떡볶이 라면 비빔밥 김치 불고기 삼겹살 치킨 피자 햄버거 핫도그 샌드위치 스파게티 초밥 만두 짜장면
        돈가스 카레 계란프라이 국수 떡 붕어빵 호떡 팥빙수 아이스크림 케이크 도넛 쿠키 초콜릿 사탕 솜사탕 팝콘
        감자튀김 커피 우유 주스 빵 식빵 치즈 소시지 계란 두부 미역국 삼계탕 냉면 떡국 송편 와플
        마카롱 젤리 껌
        김치찌개 부대찌개 감자탕 수제비 쫄면 우동 짬뽕 탕수육 깐풍기 마파두부 볶음밥 오므라이스 유부초밥 김말이 순대 어묵
        튀김 파전 동그랑땡 잡채 갈비 닭갈비 족발 곱창 생선회 생선구이 계란말이 깍두기 단무지 콩나물 쌈 고추장
        스테이크 햄 베이컨 팬케이크 베이글 바게트 애플파이 푸딩 컵케이크 롤케이크 에그타르트 츄러스 나초 타코 케밥 라자냐
        그라탕 스프 샐러드 시리얼 토스트 감자칩 프레첼 요거트 꿀 잼 버터 케찹 약과 인절미 가래떡 떡꼬치
        핫바 뻥튀기 달고나 호두과자 계란빵 콜라 녹차 식혜 밀크티 버블티 핫초코 라떼 생수 맥주 소주 막걸리
        와인 샴페인 칵테일 쌀 고기 생선 컵라면 라볶이 군만두 찐빵 꽈배기 고로케 단팥빵 카스텔라 슈크림 마들렌
        티라미수 타코야키 팟타이 월남쌈 훠궈 마라탕 양꼬치 탕후루 크레페 마시멜로 막대사탕 과자 아이스바 팥죽 삼각김밥 샤브샤브
        닭강정 닭꼬치 도시락 소보로빵
        사과 바나나 포도 딸기 수박 참외 복숭아 귤 오렌지 레몬 파인애플 체리 키위 감 토마토 당근
        오이 가지 옥수수 고구마 감자 양파 마늘 고추 버섯 호박 배추 무 브로콜리 땅콩 망고 코코넛
        블루베리 도토리
        배 자두 석류 대추 밤 호두 아몬드 피스타치오 아보카도 멜론 자몽 한라봉 용과 두리안 파파야 크랜베리
        산딸기 앵두 곶감 양배추 상추 깻잎 파 생강 연근 콩 완두콩 팥 피망 파프리카 아스파라거스 단호박
        죽순 고사리 팽이버섯 올리브 밤송이 솔방울
        우산 안경 시계 가방 지갑 열쇠 휴대폰 컴퓨터 노트북 키보드 마우스 텔레비전 리모컨 냉장고 세탁기 전자레인지
        선풍기 에어컨 청소기 다리미 전구 촛불 손전등 거울 빗 칫솔 치약 비누 수건 휴지 침대 베개
        이불 의자 책상 소파 옷걸이 책 연필 지우개 가위 공책 붓 크레파스 달력 편지 우표 카메라
        망원경 현미경 돋보기 자석 나침반 지도 저울 망치 톱 사다리 삽 양동이 빗자루 쓰레기통 냄비 프라이팬
        주전자 컵 접시 숟가락 젓가락 포크 칼 도마 풍선 선물 인형 로봇 주사위 퍼즐 팽이 저금통
        이어폰 마이크 스피커 건전지 텐트 침낭 낚싯대 그물 왕관 반지 목걸이 트로피 메달 깃발 종 모래시계
        온도계 주사기 반창고 청진기 휠체어 소화기 신호등 표지판 우체통 벤치 분수 가로등 계산기 스테이플러 클립 압정
        테이프 물감 팔레트 액자 꽃병 화분 물뿌리개 호루라기 확성기 쌍안경 열쇠고리 자물쇠 밧줄 닻 부채 양초
        성냥
        밥솥 믹서기 토스터 커피포트 오븐 가스레인지 식기세척기 정수기 국자 뒤집개 거품기 집게 강판 병따개 머그컵 텀블러
        물병 보온병 쟁반 밥그릇 뚝배기 빨대 이쑤시개 고무장갑 행주 수세미 식탁 옷장 서랍 책장 신발장 화장대
        커튼 블라인드 카펫 방석 쿠션 담요 알람시계 스탠드 샹들리에 형광등 콘센트 멀티탭 스위치 초인종 현관문 창문
        문고리 열쇠구멍 우편함 상자 바구니 쇼핑백 비닐봉지 종이봉투 변기 세면대 욕조 샤워기 수도꼭지 샴푸 면도기 드라이기
        고데기 머리끈 머리핀 머리띠 화장품 립스틱 매니큐어 향수 로션 선크림 면봉 손톱깎이 체중계 볼펜 샤프 형광펜
        자 각도기 컴퍼스 필통 책가방 실내화 칠판 분필 교과서 메모지 봉투 모니터 프린터 복사기 태블릿 충전기
        케이블 공유기 헤드폰 명함 도장 풀 연필깎이 드라이버 렌치 펜치 못 나사 드릴 줄자 공구함 손수레
        곡괭이 호미 낫 도끼 갈퀴 물통 고무호스 사포 페인트 라디오 게임기 조이스틱 드론 스마트워치 가습기 공기청정기
        난로 전기장판 비눗방울 연 요요 큐브 블록 곰인형 인형뽑기 물총 새총 활 화살 방패 갑옷 투구
        대포 폭탄 다이너마이트 귀걸이 팔찌 브로치 지팡이 양산 손수건 배낭 캐리어 동전 지폐 신용카드 영수증 티켓
        여권 알약 약병 붕대 깁스 목발 구급상자 깡통 유리병 페트병 종이컵 고깔모자 폭죽 꽃다발 소화전 비상구
        우쿨렐레 첼로 하프 색소폰 클라리넷 오카리나 캐스터네츠 트라이앵글 심벌즈 오르간 아코디언 가야금 거문고 해금 피리 단소
        꽹과리 메트로놈 악보 지휘봉 화투 장기 보드게임 잔디깎이 랜턴 버너 아이스박스 해먹 장작 돗자리 파라솔 축구공
        야구공 농구공 배구공 탁구공 골프공 볼링공 셔틀콕 라켓 글러브 야구방망이 골대 아령 러닝머신 스톱워치 귀이개 족집게
        치실 안약 매트리스 이층침대 흔들의자 빨래집게 빨래건조대 다리미판 세제 대걸레 먼지떨이 쓰레받기 파리채 모기향 모기장 살충제
        라이터 핫팩 보조배터리 콘택트렌즈 화이트보드 사원증 이름표 서류가방 파쇄기 커피머신 마우스패드 회전의자 벽돌 타자기 전화기 공중전화
        지구본 모빌 오르골 부적 복주머니 앨범 일기장 색연필 스케치북 이젤 조각칼 바늘 실 골무 재봉틀 털실
        뜨개바늘 안전핀 고무줄
        자동차 버스 택시 트럭 기차 지하철 비행기 헬리콥터 돛단배 요트 잠수함 로켓 자전거 오토바이 킥보드 스케이트보드
        썰매 구급차 소방차 경찰차 트랙터 열기구 케이블카 유모차 우주선 카누 뗏목 포클레인
        스포츠카 이층버스 덤프트럭 레미콘 지게차 크레인 견인차 쓰레기차 캠핑카 오픈카 탱크 전투기 글라이더 낙하산 비행선 인공위성
        유람선 화물선 어선 군함 항공모함 해적선 나룻배 보트 바나나보트 증기기관차 모노레일 세발자전거 외발자전거 롤러스케이트 인력거 마차
        곤돌라 소달구지 경운기 기찻길 활주로
        집 학교 병원 도서관 놀이터 놀이공원 수영장 영화관 편의점 시장 은행 우체국 경찰서 소방서 공항 기차역
        주유소 동물원 박물관 교회 성 등대 터널 탑 피라미드 이글루 농장 캠핑장 목욕탕 주차장 엘리베이터 에스컬레이터
        계단 굴뚝 울타리 우물 풍차 오두막 미로
        아파트 빌딩 한옥 초가집 기와집 궁궐 절 신전 카페 식당 빵집 꽃집 정육점 과일가게 문구점 서점
        약국 미용실 이발소 세탁소 노래방 오락실 찜질방 헬스장 체육관 운동장 경기장 야구장 축구장 스키장 마트 백화점
        쇼핑몰 공원 광장 정원 식물원 수족관 천문대 과학관 미술관 공연장 유치원 대학교 교실 치과 응급실 수술실
        감옥 법원 항구 다리 육교 횡단보도 고속도로 톨게이트 정류장 과수원 논 밭 비닐하우스 닭장 마구간 해수욕장
        계곡 호수 연못 늪 갯벌 절벽 언덕 초원 정글 빙하 워터파크 눈썰매장 키즈카페 방탈출 거실 부엌
        안방 화장실 베란다 다락방 지하실 옥상 마당 차고 현관 복도 사무실 회의실 전봇대 맨홀 하수구 에펠탑
        스핑크스 만리장성 첨성대 호텔 글램핑 무인도 오아시스 북극 남극 광산 공장 발전소 댐 온천
        의사 간호사 경찰 소방관 요리사 선생님 화가 가수 농부 어부 우주인 과학자 마술사 해적 왕 공주
        마녀 유령 천사 탐정 군인 미용사 심판 광대 닌자 산타 눈사람 허수아비 인어 외계인 요정 거인
        도깨비 쌍둥이 아기 할머니 할아버지
        형사 변호사 판사 검사 기자 아나운서 사진작가 작가 시인 배우 개그맨 댄서 발레리나 피아니스트 지휘자 래퍼
        아이돌 유튜버 운동선수 골키퍼 감독 조종사 승무원 선장 선원 택시기사 버스기사 집배원 환경미화원 목수 대장장이 배관공
        정비사 건축가 디자이너 개발자 회사원 은행원 바리스타 제빵사 웨이터 수의사 약사 치과의사 구급대원 광부 사냥꾼 나무꾼
        양치기 장군 사무라이 궁수 카우보이 바이킹 여왕 왕자 도둑 스파이 신랑 신부 학생 히어로 악당 좀비
        뱀파이어 미라 강시 늑대인간 해골 괴물 사이보그 마법사 엘프 난쟁이 산신령 저승사자 어린이 해녀 사육사 조련사
        경호원 고고학자 발명가 탐험가 낚시꾼 관광객 부자 대통령 선비 암행어사 스님 수녀 루돌프 마라토너 치어리더 응원단
        합창단 오케스트라 군악대
        해 달 별 구름 비 번개 무지개 바람 태풍 산 화산 강 바다 섬 폭포 동굴
        사막 숲 나무 꽃 장미 해바라기 튤립 민들레 선인장 대나무 소나무 낙엽 씨앗 돌 모래 얼음
        불 연기 지구 은하수 파도 고드름 눈송이 이슬 안개 노을 그림자 발자국 둥지 거미줄 조개 산호
        빙산 오로라 유성
        일출 초승달 반달 혜성 행성 토성 목성 화성 블랙홀 우주 우박 서리 눈보라 토네이도 미세먼지 협곡
        들판 물방울 소용돌이 벚꽃 개나리 진달래 무궁화 국화 백합 연꽃 코스모스 나팔꽃 수국 라벤더 카네이션 은행나무
        단풍나무 야자수 버드나무 네잎클로버 이끼 덩굴 갈대 잔디 가시 꽃잎 줄기 뿌리 열매 새싹 바위 보석
        다이아몬드 진주 화석 용암 먹구름 나뭇잎 나뭇가지 통나무 그루터기 단풍잎 은행잎 꽃밭 연잎 미역 눈 별자리
        북두칠성 일식 지평선 수평선 오솔길 징검다리 모래성 눈사태
        코 입 귀 손 발 이빨 수염 머리카락 심장 뼈 근육 눈썹 혀 엄지 주먹 배꼽
        머리 얼굴 이마 볼 턱 목 어깨 팔 팔꿈치 손목 손가락 손톱 손바닥 허리 엉덩이 무릎
        발목 발가락 발톱 발바닥 콧구멍 입술 보조개 주근깨 여드름 콧수염 속눈썹 눈동자 귓불 갈비뼈 뇌 쌍꺼풀
        곱슬머리 단발머리 포니테일 양갈래 상투 콧물 지문
        모자 장갑 양말 신발 운동화 장화 슬리퍼 구두 치마 바지 청바지 티셔츠 잠옷 수영복 한복 넥타이
        목도리 벨트 단추 지퍼 안대 마스크 헬멧 선글라스 가면 앞치마 우비 귀마개 리본
        코트 패딩 재킷 조끼 셔츠 원피스 정장 턱시도 드레스 웨딩드레스 기모노 교복 체육복 군복 가운 스웨터
        카디건 후드티 반바지 레깅스 트레이닝복 속옷 러닝셔츠 야구모자 밀짚모자 중절모 베레모 비니 하이힐 샌들 고무신 등산화
        축구화 나비넥타이 망토 기저귀 턱받이 벙어리장갑 스타킹 갓 족두리 비녀 멜빵 배꼽티
        축구 야구 농구 배구 탁구 테니스 골프 볼링 수영 스키 스케이트 권투 태권도 양궁 낚시 등산
        줄넘기 훌라후프 그네 시소 미끄럼틀 회전목마 관람차 롤러코스터 피아노 기타 바이올린 드럼 트럼펫 플루트 하모니카 탬버린
        실로폰 장구 북 씨름 줄다리기 숨바꼭질 가위바위보 윷놀이 제기차기 연날리기 눈싸움 불꽃놀이 서핑 번지점프 다이빙 요가
        체스 바둑 당구 다트
        배드민턴 럭비 하키 아이스하키 미식축구 펜싱 유도 레슬링 역도 체조 마라톤 달리기 허들 높이뛰기 멀리뛰기 장대높이뛰기
        창던지기 원반던지기 승마 스노보드 봅슬레이 컬링 피겨스케이팅 쇼트트랙 스카이다이빙 암벽등반 패러글라이딩 스쿠버다이빙 수상스키 얼음땡 땅따먹기 고무줄놀이
        공기놀이 딱지치기 구슬치기 비석치기 소꿉놀이 모래놀이 물놀이 노래 춤 발레 탭댄스 뮤지컬 연극 마술 서커스 인형극
        조각 만화 낙서 종이접기 뜨개질 바느질 도예 서예 팔씨름 닭싸움 기차놀이 강강술래 널뛰기 투호 보물찾기
        생일 결혼식 소풍 캠핑 크리스마스 방학 숙제 시험 회의 야근 퇴근 출근 월급 휴가 택배 알람
        지각 감기 두통 하품 재채기 딸꾹질 낮잠 다이어트 이사 청소 설거지 빨래 요리 산책 운전 쇼핑
        세수 양치 샤워 이발 악수 박수 윙크 포옹 눈물 땀 한숨 비밀 약속 소원 행운 정전
        야식 간식 배달 회식 재택근무 화상회의 발표 면접 졸업식 입학식 운동회 수학여행 소개팅 데이트 프러포즈 신혼여행
        돌잔치 집들이 설날 추석 어린이날 할로윈 점프 꿈 코골이 잠꼬대 기지개 하이파이브 경례 업기 목마 엄지척
        손하트 웃음 배고픔 배부름 사랑 짝사랑 분리수거 다림질 목욕 화장 면도 염색 파마 펑크 주차 세차
        주유 지진 홍수 산불 칼퇴 셀카 단체사진 생방송 좋아요 이모티콘 와이파이 배터리 버그 코딩 바이러스 인공지능
        챗봇 로봇청소기 줄서기 새치기 조퇴 성적표 졸업장 용돈 세뱃돈 복권 깜짝파티
        """.split(whereSeparator: \.isWhitespace).map(String.init) }
    var plazaGameButtonCancel: String { "N 취소" }
    var plazaGameButtonClose: String { "N 닫기" }
    var plazaGameGo: String { "시작!" }
    var plazaGameNextBomb: String { "다음 폭탄!" }
    func plazaGameOut(nickname: String?) -> String { nickname.map { "\($0) 탈락!" } ?? "탈락!" }
    func plazaGameWin(nickname: String?) -> String { nickname.map { "\($0) 승리!" } ?? "승리!" }
    var plazaGameHoldHint: String { "💣 폭탄! 몸통박치기(C)로 넘기세요" }
    func plazaGameNoReturnHint(nickname: String) -> String { "💣 \(nickname)님에겐 잠깐 뒤에 돌려줄 수 있어요" }
    /// 판이 도는 동안 안내 줄 아래에 늘 보이는 명단. 폭탄을 든 사람 이름 앞에는 💣가 붙는다.
    func plazaGameStatus(alive: [String], out: [String], holder: String?) -> String {
        let names = alive.map { $0 == holder ? "💣\($0)" : $0 }.joined(separator: " · ")
        let left = "남은 \(alive.count)명 \(names)"
        return out.isEmpty ? left : "\(left)  |  탈락 \(out.joined(separator: " · "))"
    }
    var plazaGameScatterHint: String { "곧 폭탄이 나와요 · 서로 흩어지세요" }
    func plazaGameRunHint(nickname: String) -> String { "\(nickname)님이 폭탄을 들었어요 · 도망치세요!" }
    func plazaGameOutHint(left: Int) -> String { "탈락 · 남은 \(left)명을 구경해요" }
    var plazaGameNoDive: String { "미니게임 중에는 잠수할 수 없어요" }
    func plazaGameStartedBanner(game: String, players: Int) -> String { "\(game) 시작 · \(players)명" }
    func plazaGameOutBanner(nickname: String) -> String { "💥 \(nickname)님 탈락!" }
    func plazaGameWinBanner(nickname: String, game: String) -> String { "🏆 \(nickname)님이 \(game)에서 이겼어요!" }
    func plazaGameOverBanner(game: String) -> String { "\(game) 판이 끝났어요" }
    /// `closed`: 판을 연 사람이 접었다. 아니면 모집이 끝났는데 참가자가 모자랐다.
    func plazaGameCancelledBanner(game: String, closed: Bool) -> String {
        closed ? "\(game) 판이 취소됐어요" : "참가자가 모자라 \(game) 판이 취소됐어요"
    }
    func plazaGameLeftBanner(nickname: String) -> String { "\(nickname)님이 판에서 나갔어요" }
    var plazaGameLostConnectionBanner: String { "팀원과 연결이 끊겨 판에서 빠졌어요" }
    var plazaGameLostPlayersBanner: String { "다른 참가자와 연결이 끊겨 판에서 빠졌어요" }
    func teamGameInviteNotice(nickname: String, game: String) -> String { "💣 \(nickname)님이 \(game) 판을 열었어요. 광장에서 Y를 눌러 참가하세요" }
    var plazaPhotoGuide: String { "📷 사진 모드 · 방향키 이동 · Shift 빠르게 · −/+ 확대 · Space 찍기 · G 단체 사진 · Esc 나가기" }
    var plazaPhotoCopied: String { "사진을 클립보드에 담았어요 · ⌘V로 붙여 넣기" }
    var plazaMenuFollow: String { "따라가기" }
    func plazaFollowHint(nickname: String) -> String { "\(nickname) 따라가는 중 · 방향키로 멈추기" }
    var plazaMenuViewCard: String { "포켓몬 보기" }
    var plazaRosterTitle: String { "팀원" }
    var plazaStatusOnline: String { "접속" }
    var plazaStatusFocus: String { "🔥집중" }
    var plazaStatusIdle: String { "자리비움" }
    var plazaStatusAsleep: String { "잠" }
    func plazaRosterCount(online: Int, total: Int) -> String { "접속 \(online) / \(total)" }
    var plazaEggName: String { "알" }
    var plazaAwaySuffix: String { "zZ" }
    var plazaChatPlaceholder: String { "한마디 (Enter 전송, Tab 확성기, Esc 취소)" }
    var plazaLoudPlaceholder: String { "📢 확성기: 광장 밖 팀원도 알림 (Tab 끄기)" }
    var plazaLoudTooSoon: String { "확성기는 1분에 한 번만 쓸 수 있어요" }
    var plazaChatEmoji: String { "이모지" }
    var plazaChatLogTitle: String { "대화 기록" }
    var plazaRosterWalkHint: String { "누르면 이 팀원에게 걸어가요" }
    var plazaActivityTime: String { "접속시간" }
    var plazaActivityIceBreaks: String { "얼음 깬 횟수" }
    var plazaActivityFireworks: String { "폭죽" }
    var plazaActivityTackles: String { "몸통박치기" }
    var plazaActivitySnowballHits: String { "던져서 맞힌 횟수" }
    var plazaActivityGreetings: String { "인사" }
    var plazaActivityPickups: String { "주운 아이템" }
    var plazaActivityNone: String { "기록 없음" }
    var plazaCardActivityTitle: String { "오늘 광장" }
    func plazaActivityDuration(hours: Int, minutes: Int) -> String { hours > 0 ? "\(hours)시간 \(minutes)분" : "\(minutes)분" }
    var plazaChatLogExpand: String { "펼치기 ▴" }
    var plazaChatLogCollapse: String { "접기 ▾" }
    func teamMegaphoneNotice(nickname: String, text: String) -> String { "📢 \(nickname): \(text)" }
    /// The background toggle's label is its current mode: it cycles shown, UI hidden, background hidden, both hidden.
    var plazaModeShown: String { "모두 표시" }
    var plazaModeUIHidden: String { "UI 숨기기" }
    var plazaModeBackgroundHidden: String { "배경 숨기기" }
    var plazaModeBothHidden: String { "UI·배경 숨김" }
    var plazaNameColor: String { "이름 색" }
    func plazaClock(phase: PlazaDaylight.Phase, time: String) -> String {
        let name = switch phase {
        case .dawn: "아침"
        case .day: "낮"
        case .dusk: "저녁"
        case .night: "밤"
        }
        return "\(name) \(time)"
    }
    func plazaNameColorChoice(_ n: Int) -> String { "이름 색 \(n)" }
    var plazaRaceGo: String { "출발!" }
    func plazaRaceFinished(time: String) -> String { "도착! \(time)" }
    /// 팀 달리기에서 맞은 러너 머리 위에 잠깐 뜨는 소리.
    var plazaRaceBump: String { "퍽!" }
    var plazaRaceHint: String { "스페이스 다시 · N 새 코스 · Esc 나가기" }
    func plazaRaceClock(time: String) -> String { time }
    func plazaRaceLeft(seconds: Int) -> String { "\(seconds)초 남음" }
    func plazaRaceRankNow(_ rank: Int) -> String { "지금 \(rank)등" }
    func plazaRaceFinishRank(_ rank: Int) -> String { "\(rank)등!" }
    var plazaRaceTeamHint: String { "스페이스 점프 · 상자를 밟으면 아이템" }
    /// The hint while holding an item: Space names it.
    func plazaRaceItemHint(_ name: String) -> String { "스페이스 점프 · Z \(name)" }
    /// The banner's tail after the user's name (drawn white): "이름 → 아이템!". `item` is the item's name.
    func plazaRaceBannerTail(_ item: String) -> String { "→ \(item)!" }
    func plazaRaceItemName(_ item: PlazaRaceItem) -> String {
        switch item {
        case .bigLog: "큰 통나무"
        case .timeBomb: "시한폭탄"
        case .gather: "끌어당기기"
        case .slow: "느림보"
        case .blackout: "깜깜이"
        }
    }
    /// The notice when the item key finds nobody to aim at (the item stays).
    var plazaRaceNobodyLeft: String { "남은 사람이 없어요" }
    var plazaRaceBarFinish: String { "도착" }
    var plazaRaceBarStart: String { "출발" }
    func plazaRaceResultLeft(name: String) -> String { "\(name) 나감" }
    var plazaRaceFinalHead: String { "최종 결과" }
    /// A rank row of the final board; `time` nil: the seat did not finish.
    func plazaRaceFinalLine(rank: Int, name: String, time: String?) -> String { "\(rank)등 \(name) \(time ?? "기록 없음")" }
    func plazaRaceWinner(nickname: String?) -> String { nickname.map { "\($0)님이 이겼어요!" } ?? "내가 이겼어요!" }
    func plazaRaceTie(names: [String]) -> String { "공동 1등 \(names.joined(separator: " · "))" }
    var plazaRaceCloseHint: String { "스페이스나 Esc로 닫기" }
    var plazaEmoteLol: String { "ㅋㅋ" }
    var plazaEmoteDance: String { "♪" }
    var plazaCardLoading: String { "불러오는 중…" }
    /// 카드 맨 위. 누구의 카드인지 보인다.
    func plazaCardTitle(nickname: String) -> String { "\(nickname)의 포켓몬" }
    var plazaCardShiny: String { "★ 이로치" }
    var plazaCardFailed: String { "도감을 받지 못했어요" }
    var plazaBoardTitle: String { "소식판" }
    var plazaBoardEmpty: String { "아직 소식이 없어요" }
    var plazaBoardShinyPrefix: String { "이로치 " }

    /// 소식판, 안내, 알림이 함께 쓰는 한 줄. 수치는 넣지 않는다.
    func teamEventText(_ e: TeamEvent) -> String {
        let nick = e.authorNickname
        switch e.kind {
        case .hatch:
            let name = (e.isShiny ? plazaBoardShinyPrefix : "") + KoreanParticle.subject.attach(to: e.speciesName)
            return "\(nick)의 알에서 \(name) 나왔어요!"
        case .dittoReveal:
            return "\(nick)의 포켓몬은 사실 메타몽이었어요!"
        case .graduate:
            return "\(nick)의 \(KoreanParticle.subject.attach(to: e.speciesName)) 졸업했어요!"
        case .evolve:
            let from = KoreanParticle.subject.attach(to: e.fromSpeciesName ?? e.speciesName)
            return "\(nick)의 \(from) \(KoreanParticle.direction.attach(to: e.speciesName)) 진화했어요"
        }
    }

    func plazaFocusDoneLine(minutes: Int) -> String { "🔥 \(plazaFocusDuration(minutes: minutes)) 집중 끝!" }
    func plazaFocusEarlyLine(minutes: Int) -> String { "집중을 마쳤어요 · \(minutes)분" }
    /// 집중 중 모아 둔 알림 요약. 0인 항목은 뺀다. 모은 게 없으면 nil.
    func plazaFocusSummary(_ t: TeamFocusTally) -> String? {
        let parts = [("♥", t.hearts), ("ㅋㅋ", t.lols), ("🎉", t.parties), ("반응", t.reactions), ("소식", t.news)]
            .filter { $0.1 > 0 }.map { "\($0.0) \($0.1)" }
        return parts.isEmpty ? nil : "그동안 " + parts.joined(separator: " · ")
    }

    /// 팀 알림. 제목과 본문에 사용량 수치는 넣지 않는다.
    var teamNoticeTitle: String { "팀 광장" }
    func teamReactionNotice(nickname: String) -> String { "\(KoreanParticle.subject.attach(to: nickname)) 내 소식에 반응했어요" }
    func teamEmoteNotice(nickname: String, kind: TeamEmoteKind) -> String {
        "\(KoreanParticle.subject.attach(to: nickname)) 내 포켓몬에게 \(teamEmoteLabel(kind))"
    }
    /// 말풍선의 글자 표기. 반응 버튼과 같은 글자를 쓴다.
    func teamEmoteLabel(_ kind: TeamEmoteKind) -> String {
        switch kind {
        case .heart: teamReactionLabel(.cute)
        case .lol: plazaEmoteLol
        case .party: teamReactionLabel(.congrats)
        case .exclaim: "!"
        case .question: "?"
        case .tackle: "💥"
        case .jump: "점프"
        case .groupPhoto: "단체 사진"
        case .pickup: "아이템"
        case .firework: "불꽃놀이"
        case .decoyFound: "찾았다"
        case .decoyJump: "점프"
        case .pull: "끌어들이기"
        case .snowball: "눈뭉치"
        case .decoyTackle: "💥"
        case .mimicTackle: "💥"
        case .mimicFound: "찾았다"
        case .dance: "춤"
        case .pray: "기도"
        case .drag: "끌어당기기"
        case .treeShake: "나무 흔들기"
        case .fortune: "포춘쿠키"
        }
    }
    /// `others`는 첫 사람을 뺀 서로 다른 닉네임 수. 0이면 한 사람이다.
    func teamNoticeSummary(first: String, others: Int) -> String {
        others > 0 ? "\(first) 외 \(others)명이 반응했어요" : "\(KoreanParticle.subject.attach(to: first)) 반응했어요"
    }

    /// 소식 날짜. 시각을 모르면 날짜만.
    func teamBoardDate(month: Int, day: Int, time: String?) -> String {
        time.map { "\(month)월 \(day)일 \($0)" } ?? "\(month)월 \(day)일"
    }

    /// 소식에 달린 반응과 반응 버튼의 글자. 댓글은 화면에 내지 않는다.
    func teamReactionLabel(_ kind: TeamReactionKind) -> String {
        switch kind {
        case .cute: "♥"
        case .lol: plazaEmoteLol
        case .congrats: "🎉"
        case .comment: ""
        }
    }
}

extension L {
    /// 색칠 땅따먹기: the words on the plaza stage.
    var plazaPaintGameName: String { "색칠 땅따먹기" }
    var plazaPaintPlaying: String { "\(plazaPaintGameName) 진행 중" }

    /// 청기백기: the words on the plaza stage.
    var plazaFlagGood: String { "좋아!" }
    var plazaFlagOut: String { "탈락" }
    var plazaFlagKeys: String { "← 청기 · → 백기" }
    var plazaFlagGameName: String { "청기백기" }
    var plazaFlagWatching: String { "\(plazaFlagGameName) 진행 중" }
    func plazaFlagStatus(round: Int, remaining n: Int) -> String { "\(plazaFlagGameName) · \(round)판 · 남은 사람 \(n)명" }
    func plazaFlagProgress(done: Int, total: Int) -> String { String(repeating: "●", count: done) + String(repeating: "○", count: total - done) }
    func plazaFlagWinners(_ names: [String]) -> String { "\(names.joined(separator: ", ")) 승리!" }
    var plazaFlagDraw: String { "무승부" }
    func plazaFlagBot(_ n: Int) -> String { "봇 \(n)" }
}
