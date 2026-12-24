import Foundation

/// 팀원 한 명의 화면 위치. 받은 칸을 한 칸씩 부드럽게 따라가며 대각선으로 가로지르지 않는다.
struct PlazaRemoteMotion: Sendable {
    /// 대기열이 이보다 길어지면 따라가기를 포기하고 바로 옮긴다.
    static let maxQueued = 3
    /// 광장 팀원(`catchesUp`)의 대기열 한도. 폭탄을 들고 달리는 걸음(0.05초)으로 0.4초 늦게 몰려 온 소식까지 걸어서 따라간다.
    static let maxQueuedCatchingUp = 8
    /// 광장 팀원의 소식이 여러 칸을 건너뛰어 왔을 때 이 칸 수까지는 사이 칸을 이어 걷는다. 그보다 멀면 바로 옮긴다.
    static let maxBridged = 6
    /// 출발하는 칸 뒤에 기다리는 칸 수(0, 1, 2, 3 이상)에 따른 걸음 길이의 배수. 밀린 만큼 빨리 걸어 따라잡는다.
    static let catchUpPace: [Double] = [1, 0.75, 0.6, 0.5]

    /// 광장의 팀원이다: 밀린 칸을 빨리 걸어 따라잡고(`catchUpPace`), 건너뛴 소식은 사이 칸을 이어 걷는다(`moveTo`의 `route`).
    /// 늦게 몰려 오는 소식(느린 와이파이)에도 멈췄다가 순간 이동하지 않는다. 경주는 제 규칙을 쓴다(`PlazaRaceRivals.advance`).
    let catchesUp: Bool

    /// 서 있거나, 걷는 중이면 도착할 칸
    private(set) var tile: TilePoint
    var facing: PlazaDirection
    /// 그 팀원이 알려 온 방향. 밀린 칸을 다 걷고 서면 이 방향을 본다(이어 걸은 길의 마지막 걸음은 실제로 걸은 길과 다를 수 있다).
    /// nil이면 마지막으로 걸은 방향 그대로다.
    var toldFacing: PlazaDirection?
    var senderIsWalking = false
    /// 그 팀원이 달리고 있다. 다음에 출발하는 칸부터 달리는 빠르기로 따라간다.
    var senderIsRunning = false

    private var queue: [TilePoint] = []
    /// 걷는 중이면 출발한 칸
    private var stepFrom: TilePoint?
    private var stepElapsed: TimeInterval = 0
    /// 지금 가는 칸에 걸리는 시간. 칸을 출발할 때 정한다.
    private var stepLength: TimeInterval = PlazaWalker.stepDuration

    /// 아직 출발하지 않은 칸 수 (경주가 뒤처짐을 보고 걸음을 줄이는 데 쓴다)
    var queuedTiles: Int { queue.count }

    var isWalking: Bool { stepFrom != nil || !queue.isEmpty || senderIsWalking }

    init(tile: TilePoint, facing: PlazaDirection, catchesUp: Bool = false) {
        self.tile = tile
        self.facing = facing
        self.catchesUp = catchesUp
    }

    var footPoint: CGPoint {
        let t = stepFrom == nil ? 0 : min(1, stepElapsed / stepLength)
        return PlazaWalker.footPoint(from: stepFrom ?? tile, to: tile, progress: t)
    }

    /// 걷는 중이면 지금 걸음, 서 있으면 nil
    var currentStep: PlazaStep? {
        guard let from = stepFrom else { return nil }
        return PlazaStep(from: from, to: tile, progress: min(1, stepElapsed / stepLength))
    }

    /// `route`는 옆 칸이 아닌 `t`까지 이어 걸을 길을 준다(마지막 칸에서 한 칸씩 이어져 `t`로 끝난다). 길이 없거나 멀면 바로 옮긴다.
    mutating func moveTo(_ t: TilePoint, route: ((TilePoint, TilePoint) -> [TilePoint]?)? = nil) {
        let last = queue.last ?? tile
        if t == last { return }
        let distance = abs(t.x - last.x) + abs(t.y - last.y)
        if distance == 1 {
            queue.append(t)
        } else if catchesUp, distance <= Self.maxBridged, let path = route?(last, t), Self.connects(path, from: last, to: t) {
            queue.append(contentsOf: path)
        } else {
            return snap(to: t)
        }
        if queue.count > (catchesUp ? Self.maxQueuedCatchingUp : Self.maxQueued) { snap(to: t) }
    }

    /// `path`가 `from`의 옆 칸에서 시작해 한 칸씩 이어져 `to`로 끝난다.
    private static func connects(_ path: [TilePoint], from: TilePoint, to: TilePoint) -> Bool {
        guard path.last == to, path.count <= maxBridged else { return false }
        var at = from
        for next in path {
            guard abs(next.x - at.x) + abs(next.y - at.y) == 1 else { return false }
            at = next
        }
        return true
    }

    mutating func snap(to t: TilePoint) {
        tile = t
        queue.removeAll()
        stepFrom = nil
        stepElapsed = 0
    }

    mutating func advance(by dt: TimeInterval, stepDuration: ((TilePoint, TilePoint, Bool) -> TimeInterval)? = nil) {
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
                if queue.isEmpty, let told = toldFacing { facing = told }
            }
            guard !queue.isEmpty else { return }
            let next = queue.removeFirst()
            facing = Self.direction(from: tile, to: next)
            stepLength = stepDuration?(tile, next, senderIsRunning)
                ?? (senderIsRunning ? PlazaWalker.runStepDuration : PlazaWalker.stepDuration)
            if catchesUp { stepLength *= Self.catchUpPace[min(queue.count, Self.catchUpPace.count - 1)] }
            stepFrom = tile
            tile = next
        }
    }

    private static func direction(from a: TilePoint, to b: TilePoint) -> PlazaDirection {
        if b.x > a.x { return .right }
        if b.x < a.x { return .left }
        return b.y > a.y ? .down : .up
    }
}
