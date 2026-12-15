import Foundation

/// 終了したセッション 1 回分の要約。個人別分析（個人モデル・低下予測・アドバイス）の基本単位。
public struct SessionSummary: Equatable, Identifiable, Sendable {
    public var id: UUID
    public var startedAt: Date
    public var subject: String
    public var learningStyle: LearningStyle
    public var activeDuration: TimeInterval
    public var wallDuration: TimeInterval
    public var pauseCount: Int
    /// 推定値（FMI）のある記録の数（10 秒単位）。
    public var scoredCount: Int
    /// 推定値が `minimumScores` 件未満なら nil。
    public var meanFMI: Double?
    public var meanCamera: Double?
    public var meanPC: Double?
    public var meanRhythm: Double?
    /// 集中度の自己評価（1〜5）。複数あれば最後のもの。
    public var focusRating: Int?
    public var fatigueRating: Int?
    /// 学習成果（0〜1）。正答率、または上限のある成果の達成率の平均。比べられる成果が無ければ nil。
    public var outcome: Double?

    /// セッションの平均を出すのに必要な推定値の数（3 分）。
    public static let minimumScores = 18

    /// 1 時間あたりの中断回数。15 分未満のセッションでは nil（短すぎて比較できない）。
    public var pausesPerHour: Double? {
        wallDuration >= 15 * 60 ? Double(pauseCount) / (wallDuration / 3600) : nil
    }

    public static func build(
        sessions: [StudySession], scores: [FocusScore], reports: [SelfReport], results: [LearningResult]
    ) -> [SessionSummary] {
        let scoresBySession = Dictionary(grouping: scores.filter { $0.fmi != nil }, by: \.sessionID)
        let reportsBySession = Dictionary(grouping: reports, by: \.sessionID)
        let resultsBySession = Dictionary(grouping: results, by: \.sessionID)

        return sessions.compactMap { session -> SessionSummary? in
            guard session.state == .finished, let startedAt = session.clock.startedAt, let endedAt = session.clock.endedAt else { return nil }
            let rows = scoresBySession[session.id] ?? []
            let enough = rows.count >= minimumScores
            let report = reportsBySession[session.id]?.max { $0.createdAt < $1.createdAt }
            let outcomes = (resultsBySession[session.id] ?? []).compactMap(\.normalizedValue)
            return SessionSummary(
                id: session.id,
                startedAt: startedAt,
                subject: session.plan.subject,
                learningStyle: session.plan.learningStyle,
                activeDuration: session.clock.activeDuration(now: endedAt),
                wallDuration: session.clock.wallClockDuration(now: endedAt),
                pauseCount: session.clock.pauseCount,
                scoredCount: rows.count,
                meanFMI: enough ? Stats.mean(rows.compactMap(\.fmi)) : nil,
                meanCamera: enough ? Stats.mean(rows.compactMap(\.cameraScore)) : nil,
                meanPC: enough ? Stats.mean(rows.compactMap(\.pcScore)) : nil,
                meanRhythm: enough ? Stats.mean(rows.compactMap(\.rhythmScore)) : nil,
                focusRating: report?.focusRating,
                fatigueRating: report?.fatigueRating,
                outcome: Stats.mean(outcomes)
            )
        }
        .sorted { $0.startedAt < $1.startedAt }
    }
}

extension LearningResult {
    /// 0〜1 に揃えた成果。正答率は 0〜100（%）として扱う。上限の無い成果は比べられないため nil。
    public var normalizedValue: Double? {
        if kind == .correctRate { return Stats.clamp01(value / 100) }
        guard let maxValue, maxValue > 0 else { return nil }
        return Stats.clamp01(value / maxValue)
    }
}

/// 本人の通常の学習リズム。
public enum PersonalRhythm {
    /// 基準を作るのに必要なセッション数（15 分以上のもの）。
    public static let minimumSessions = 5

    /// 過去のセッションの「1 時間あたりの中断回数」の中央値。セッションが足りなければ nil。
    public static func baselinePausesPerHour(_ summaries: [SessionSummary]) -> Double? {
        let rates = summaries.compactMap(\.pausesPerHour).sorted()
        guard rates.count >= minimumSessions else { return nil }
        let mid = rates.count / 2
        return rates.count.isMultiple(of: 2) ? (rates[mid - 1] + rates[mid]) / 2 : rates[mid]
    }
}
