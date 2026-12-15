import Foundation

/// 分析対象（学習用）として登録されたアプリ。
public struct TargetApp: Codable, Hashable, Identifiable, Sendable {
    public var bundleIdentifier: String
    public var name: String

    public var id: String { bundleIdentifier }

    public init(bundleIdentifier: String, name: String) {
        self.bundleIdentifier = bundleIdentifier
        self.name = name
    }
}

/// 学習セッション開始前にユーザーが入力する設定。
public struct SessionPlan: Codable, Equatable, Sendable {
    public var subject: String
    public var learningStyle: LearningStyle
    public var goal: String
    /// 予定学習時間（秒）。
    public var plannedDuration: TimeInterval
    public var targetApps: [TargetApp]

    public init(
        subject: String = "",
        learningStyle: LearningStyle = .problemSolving,
        goal: String = "",
        plannedDuration: TimeInterval = 50 * 60,
        targetApps: [TargetApp] = []
    ) {
        self.subject = subject
        self.learningStyle = learningStyle
        self.goal = goal
        self.plannedDuration = plannedDuration
        self.targetApps = targetApps
    }

    public enum ValidationError: Error, Equatable, LocalizedError {
        case emptySubject
        case invalidDuration

        public var errorDescription: String? {
            switch self {
            case .emptySubject: "科目・学習内容を入力してください。"
            case .invalidDuration: "学習予定時間は1分〜8時間の範囲で設定してください。"
            }
        }
    }

    public static let durationRange: ClosedRange<TimeInterval> = 60...(8 * 3600)

    public func validate() throws {
        if subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw ValidationError.emptySubject
        }
        if !Self.durationRange.contains(plannedDuration) {
            throw ValidationError.invalidDuration
        }
    }
}

/// 保存される学習セッション。
public struct StudySession: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var plan: SessionPlan
    public var clock: SessionClock
    public var createdAt: Date

    public init(id: UUID = UUID(), plan: SessionPlan, clock: SessionClock = SessionClock(), createdAt: Date = Date()) {
        self.id = id
        self.plan = plan
        self.clock = clock
        self.createdAt = createdAt
    }

    public var state: SessionState { clock.state }
}
