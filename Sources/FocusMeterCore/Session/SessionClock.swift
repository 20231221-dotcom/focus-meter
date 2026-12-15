import Foundation

public enum SessionState: String, Codable, Sendable {
    case planned
    case running
    case paused
    case finished

    public var displayName: String {
        switch self {
        case .planned: "開始前"
        case .running: "学習中"
        case .paused: "一時停止中"
        case .finished: "終了"
        }
    }
}

/// 一時停止の区間。学習リズムスコア R（中断頻度・再開状況）の計算に使う。
public struct PauseInterval: Codable, Equatable, Sendable {
    public var start: Date
    public var end: Date?

    public init(start: Date, end: Date? = nil) {
        self.start = start
        self.end = end
    }

    public func duration(now: Date) -> TimeInterval {
        max(0, (end ?? now).timeIntervalSince(start))
    }
}

/// セッションの状態遷移と経過時間を管理する純粋な値型。
/// 時刻はすべて引数で受け取るため、テストで時間を自由に進められる。
public struct SessionClock: Codable, Equatable, Sendable {
    public private(set) var state: SessionState = .planned
    public private(set) var startedAt: Date?
    public private(set) var endedAt: Date?
    public private(set) var pauses: [PauseInterval] = []
    /// 直近の再開（または開始）時刻より前に積み上げた学習時間。
    private var accumulated: TimeInterval = 0
    private var runningSince: Date?

    public init() {}

    public enum TransitionError: Error, Equatable, LocalizedError {
        case invalidTransition(from: SessionState, action: String)
        case timeWentBackwards

        public var errorDescription: String? {
            switch self {
            case let .invalidTransition(from, action):
                "「\(from.displayName)」の状態では「\(action)」できません。"
            case .timeWentBackwards:
                "時刻が前の操作より過去になっています。"
            }
        }
    }

    public mutating func start(at date: Date) throws {
        guard state == .planned else { throw TransitionError.invalidTransition(from: state, action: "開始") }
        state = .running
        startedAt = date
        runningSince = date
    }

    public mutating func pause(at date: Date) throws {
        guard state == .running, let since = runningSince else {
            throw TransitionError.invalidTransition(from: state, action: "一時停止")
        }
        guard date >= since else { throw TransitionError.timeWentBackwards }
        accumulated += date.timeIntervalSince(since)
        runningSince = nil
        pauses.append(PauseInterval(start: date))
        state = .paused
    }

    public mutating func resume(at date: Date) throws {
        guard state == .paused, let last = pauses.last else {
            throw TransitionError.invalidTransition(from: state, action: "再開")
        }
        guard date >= last.start else { throw TransitionError.timeWentBackwards }
        pauses[pauses.count - 1].end = date
        runningSince = date
        state = .running
    }

    public mutating func finish(at date: Date) throws {
        switch state {
        case .running:
            guard let since = runningSince, date >= since else { throw TransitionError.timeWentBackwards }
            accumulated += date.timeIntervalSince(since)
            runningSince = nil
        case .paused:
            guard let last = pauses.last, date >= last.start else { throw TransitionError.timeWentBackwards }
            pauses[pauses.count - 1].end = date
        case .planned, .finished:
            throw TransitionError.invalidTransition(from: state, action: "終了")
        }
        endedAt = date
        state = .finished
    }

    /// 一時停止時間を除いた学習時間。
    public func activeDuration(now: Date) -> TimeInterval {
        if let since = runningSince {
            return accumulated + max(0, now.timeIntervalSince(since))
        }
        return accumulated
    }

    /// 一時停止を含めた全体の経過時間。
    public func wallClockDuration(now: Date) -> TimeInterval {
        guard let startedAt else { return 0 }
        return max(0, (endedAt ?? now).timeIntervalSince(startedAt))
    }

    public var pauseCount: Int { pauses.count }

    /// 指定した時刻までの学習時間（一時停止を除く）。過去の記録が学習開始から何分の時点かを求めるのに使う。
    public func activeElapsed(at date: Date) -> TimeInterval {
        guard let startedAt, date > startedAt else { return 0 }
        let end = min(date, endedAt ?? date)
        let paused = pauses.reduce(0.0) { total, pause in
            let pauseEnd = min(pause.end ?? end, end)
            return total + max(0, pauseEnd.timeIntervalSince(pause.start))
        }
        return max(0, end.timeIntervalSince(startedAt) - paused)
    }

    /// 直近の開始または再開の時刻。
    public var currentSegmentStart: Date? {
        if let last = pauses.last { return last.end }
        return startedAt
    }

    public var isActive: Bool { state == .running || state == .paused }
}
