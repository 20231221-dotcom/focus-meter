import Foundation

/// AI 学習アドバイザーが分析結果を出せるだけのデータがそろっているかを判定する。
/// 条件を満たさない間は、アドバイスを断定せず「データ不足」と表示する。
///
/// しきい値は暫定値（研究開始時の仮説）であり、Phase 5 で見直す。
public struct AdvisorReadiness: Equatable, Sendable {
    public struct Requirement: Equatable, Identifiable, Sendable {
        public var id: String
        public var title: String
        public var current: Int
        public var required: Int
        public var isSatisfied: Bool { current >= required }
        public var progress: Double { required == 0 ? 1 : min(1, Double(current) / Double(required)) }
    }

    public var requirements: [Requirement]

    public var isReady: Bool { requirements.allSatisfy(\.isSatisfied) }

    public static let minimumFinishedSessions = 5
    public static let minimumDistinctDays = 3
    public static let minimumScoredSessions = 5
    public static let minimumSelfReports = 5

    /// - Parameters:
    ///   - finishedSessions: 終了したセッション数
    ///   - distinctDays: 学習した日数
    ///   - scoredSessions: FMI が記録されたセッション数
    ///   - selfReports: 自己評価の件数
    public static func evaluate(finishedSessions: Int, distinctDays: Int, scoredSessions: Int, selfReports: Int) -> AdvisorReadiness {
        AdvisorReadiness(requirements: [
            Requirement(id: "sessions", title: "終了した学習セッション", current: finishedSessions, required: minimumFinishedSessions),
            Requirement(id: "days", title: "学習した日数（別の日のデータで比較するため）", current: distinctDays, required: minimumDistinctDays),
            Requirement(id: "scored", title: "FMI が記録されたセッション", current: scoredSessions, required: minimumScoredSessions),
            Requirement(id: "reports", title: "集中度の自己評価", current: selfReports, required: minimumSelfReports),
        ])
    }
}
