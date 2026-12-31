import Foundation

enum PlazaDirection: String, CaseIterable, Codable, Sendable { case up, down, left, right }

/// 지금 가고 있는 한 칸. `progress`는 0–1.
struct PlazaStep: Equatable, Sendable {
    let from: TilePoint
    let to: TilePoint
    let progress: Double
}

/// 한 칸씩 걷는 규칙. SpriteKit과 무관한 값 타입이다.
/// 키를 누른 순서대로 쌓고 마지막에 누른 키가 이긴다. 한 칸을 가는 도중에는 멈추지 않는다.
struct PlazaWalker: Sendable {
    /// 한 칸에 걸리는 시간. 걷는 도중에는 멈추거나 돌지 않으므로, 짧을수록 키를 떼거나 바꿨을 때 바로 반응한다.
    static let stepDuration: TimeInterval = 0.15
    /// 달릴 때(Shift) 한 칸에 걸리는 시간. 걷기의 절반이다.
    static let runStepDuration: TimeInterval = 0.075

    /// 걷는 중이면 도착할 칸
    private(set) var tile: TilePoint
    private(set) var facing: PlazaDirection

    private var held: [PlazaDirection] = []
    /// 다음 `advance`가 쓸 탭. 같은 프레임 안에 눌렀다 뗀 키도 한 칸은 간다.
    private var pendingTap: PlazaDirection?
    /// 몸통박치기로 밀려 갈 방향과 남은 칸 수. 누른 키보다 먼저 쓴다.
    private var pendingPush: (direction: PlazaDirection, tiles: Int)?
    /// 걷는 중이면 출발한 칸
    private var stepFrom: TilePoint?
    private var stepElapsed: TimeInterval = 0
    /// 지금 가는 칸에 걸리는 시간. 칸을 출발할 때 정한다.
    private var stepLength: TimeInterval = Self.stepDuration
    /// 다음 `advance`에서 canEnter와 상관없이 한 칸 뛰어들 방향
    private var pendingPlunge: PlazaDirection?
    /// 뛰어드는 걸음의 고정 길이. nil이면 `stepDuration` 규칙을 따른다.
    private var pendingPlungeDuration: TimeInterval?
    /// Shift를 누르고 있다. 다음에 출발하는 칸부터 달린다. 밀려 가는 칸은 늘 걷는 빠르기다.
    var wantsToRun = false
    /// On: every tile `advance` enters is recorded for `takeEntered()`. Off: nothing is recorded.
    var tracksEntered = false {
        didSet { if !tracksEntered { entered = [] } }
    }
    private var entered: [TilePoint] = []
    /// 지금 가는 칸이 밀려 가는 칸이다.
    private var stepSlides = false
    /// 지금 가는 칸을 Shift로 달려서 간다(걷는 칸보다 짧을 때만: 물속에서는 Shift를 눌러도 헤엄이다).
    private var stepRuns = false

    var isWalking: Bool { stepFrom != nil }
    /// 지금 가는 칸이 밀려 미끄러지는 칸이다(뛰어들기와 걷기는 아니다).
    var isSliding: Bool { stepFrom != nil && stepSlides }
    /// 걸음을 시작하려고 기다리는 탭, 밀림, 뛰어들기가 있다. 다음 `advance`에서 걷기 시작한다.
    var hasPendingMove: Bool { pendingTap != nil || pendingPush != nil || pendingPlunge != nil }
    /// 방향키를 누르고 있다.
    var isHoldingKey: Bool { !held.isEmpty }
    /// 지금 가는 칸을 달리고 있다.
    // Shift asked for it and the step is shorter than a walking one: a run, at the usual pace or a bomb holder's. A
    // holder's walking step is short too, and is still a walk.
    var isRunning: Bool { stepFrom != nil && stepRuns }

    init(tile: TilePoint, facing: PlazaDirection = .down) {
        self.tile = tile
        self.facing = facing
    }

    /// The tiles entered since the last call, in order; empties the list.
    mutating func takeEntered() -> [TilePoint] {
        defer { entered = [] }
        return entered
    }

    mutating func press(_ d: PlazaDirection) {
        held.removeAll { $0 == d }
        held.append(d)
        pendingTap = d
    }

    /// 키 없이 한 칸 걷는다(목록에서 팀원을 골라 걸어갈 때).
    mutating func step(_ d: PlazaDirection) {
        pendingTap = d
    }

    /// 다른 캐릭터에게 밀려 `tiles`칸 미끄러진다. 누른 키보다 먼저 가고 돌아서지 않는다. 못 들어가는 칸을 만나면 그 앞에 선다.
    mutating func push(_ d: PlazaDirection, tiles: Int = 1) {
        pendingPush = (d, tiles)
    }

    /// 연못으로 뛰어든다: 다음 걸음은 `canEnter`와 상관없이 `d`로 한 칸, 누른 키와 탭보다 먼저다.
    /// 그 칸이 빈 물 칸인지는 부르는 쪽이 확인한다.
    /// `duration`을 주면 그 걸음은 그 시간 동안 간다.
    mutating func plunge(_ d: PlazaDirection, duration: TimeInterval? = nil) {
        pendingPlunge = d
        pendingPlungeDuration = duration
    }

    /// 서 있을 때만 돌아선다.
    mutating func face(_ d: PlazaDirection) {
        if stepFrom == nil { facing = d }
    }

    mutating func release(_ d: PlazaDirection) {
        held.removeAll { $0 == d }
    }

    /// 눌린 키를 모두 놓는다. 아직 쓰지 않은 탭은 남긴다.
    mutating func releaseAll() {
        held.removeAll()
    }

    /// 눌린 키와 아직 쓰지 않은 탭을 모두 지운다. 걷던 칸은 마저 간다.
    mutating func clearInput() {
        held.removeAll()
        pendingTap = nil
    }

    mutating func advance(by dt: TimeInterval, canEnter: (TilePoint) -> Bool,
                          stepDuration: ((TilePoint, TilePoint, Bool) -> TimeInterval)? = nil) {
        advance(by: dt, canEnterFrom: { _, to in canEnter(to) }, stepDuration: stepDuration)
    }

    /// `canEnterFrom(출발 칸, 도착 칸)`: 걸음마다 지금 서 있는 칸을 알려 준다(물속인지에 따라 갈 수 있는 칸이 달라진다).
    /// `canPushInto`: 밀려 가는 걸음만 따로 판단한다(밀리면 땅에서 물로 떨어질 수 있다). 없으면 `canEnter`와 같다.
    mutating func advance(by dt: TimeInterval, canEnterFrom canEnter: (TilePoint, TilePoint) -> Bool,
                          canPushInto: ((TilePoint, TilePoint) -> Bool)? = nil,
                          stepDuration: ((TilePoint, TilePoint, Bool) -> TimeInterval)? = nil) {
        func length(_ from: TilePoint, _ to: TilePoint, running: Bool) -> TimeInterval {
            stepDuration?(from, to, running) ?? (running ? Self.runStepDuration : Self.stepDuration)
        }
        var remaining = dt
        while true {
            if stepFrom != nil {
                let need = stepLength - stepElapsed
                if remaining < need {
                    stepElapsed += remaining
                    return
                }
                remaining -= need
                stepFrom = nil
                stepElapsed = 0
            }
            if let d = pendingPlunge {
                pendingPlunge = nil
                pendingTap = nil
                pendingPush = nil   // 헤엄치는 쪽은 밀리지 않는다
                facing = d
                let target = Self.offset(tile, d)
                stepLength = pendingPlungeDuration ?? length(tile, target, running: false)
                pendingPlungeDuration = nil
                stepSlides = false
                stepRuns = false
                stepFrom = tile
                tile = target
                if tracksEntered { entered.append(target) }
                stepElapsed = 0
                continue
            }
            if let push = pendingPush {
                let target = Self.offset(tile, push.direction)
                if canPushInto?(tile, target) ?? canEnter(tile, target) {
                    pendingPush = push.tiles > 1 ? (push.direction, push.tiles - 1) : nil
                    stepLength = length(tile, target, running: false)
                    stepSlides = true
                    stepRuns = false
                    stepFrom = tile
                    tile = target
                    if tracksEntered { entered.append(target) }
                    stepElapsed = 0
                    continue
                }
                pendingPush = nil
            }
            guard let d = held.last ?? pendingTap else { return }
            pendingTap = nil
            facing = d
            let target = Self.offset(tile, d)
            // 못 들어가면 돌아서기만 한다.
            guard canEnter(tile, target) else { return }
            stepLength = length(tile, target, running: wantsToRun)
            stepSlides = false
            stepRuns = wantsToRun && stepLength < Self.stepDuration
            stepFrom = tile
            tile = target
            if tracksEntered { entered.append(target) }
            stepElapsed = 0
        }
    }

    /// 월드 픽셀(y 아래로). 칸 가로 가운데, 세로 0.875 지점. 걷는 중이면 보간한다.
    var footPoint: CGPoint {
        let t = stepFrom == nil ? 0 : min(1, stepElapsed / stepLength)
        return Self.footPoint(from: stepFrom ?? tile, to: tile, progress: t)
    }

    /// 걷는 중이면 지금 걸음, 서 있으면 nil
    var currentStep: PlazaStep? {
        guard let from = stepFrom else { return nil }
        return PlazaStep(from: from, to: tile, progress: min(1, stepElapsed / stepLength))
    }

    /// `from`에서 `to`로 `progress`(0–1)만큼 간 발 위치. 팀원 보간도 같은 식을 쓴다.
    static func footPoint(from: TilePoint, to: TilePoint, progress t: Double) -> CGPoint {
        let x = Double(from.x) + Double(to.x - from.x) * t
        let y = Double(from.y) + Double(to.y - from.y) * t
        let s = Double(PlazaMap.tileSize)
        return CGPoint(x: (x + 0.5) * s, y: (y + 0.875) * s)
    }

    /// `p`에서 `d` 방향으로 한 칸 옆.
    static func offset(_ p: TilePoint, _ d: PlazaDirection) -> TilePoint {
        switch d {
        case .up: TilePoint(x: p.x, y: p.y - 1)
        case .down: TilePoint(x: p.x, y: p.y + 1)
        case .left: TilePoint(x: p.x - 1, y: p.y)
        case .right: TilePoint(x: p.x + 1, y: p.y)
        }
    }
}
