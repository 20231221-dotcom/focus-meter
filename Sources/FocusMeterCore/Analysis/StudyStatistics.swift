import Foundation

/// 1日あたりの学習時間。
public struct DailyStudyTime: Equatable, Identifiable, Sendable {
    public var day: Date
    public var seconds: TimeInterval
    public var id: Date { day }
}

/// 科目別の学習時間。
public struct SubjectStudyTime: Equatable, Identifiable, Sendable {
    public var subject: String
    public var seconds: TimeInterval
    public var sessionCount: Int
    public var id: String { subject }
}

/// 保存済みセッションから学習時間の統計を作る（実データのみを使う）。
/// セッションは開始日の学習時間として集計する（日付をまたぐ場合も開始日に計上）。
public enum StudyStatistics {
    /// 直近 `days` 日分の日別学習時間（学習していない日は 0 秒として含める）。
    public static func dailyTotals(
        sessions: [StudySession], days: Int, now: Date, calendar: Calendar = .current
    ) -> [DailyStudyTime] {
        guard days > 0 else { return [] }
        let today = calendar.startOfDay(for: now)
        var totals: [Date: TimeInterval] = [:]
        for session in sessions {
            guard let started = session.clock.startedAt else { continue }
            totals[calendar.startOfDay(for: started), default: 0] += session.clock.activeDuration(now: now)
        }
        return (0..<days).reversed().compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            return DailyStudyTime(day: day, seconds: totals[day] ?? 0)
        }
    }

    /// 科目別の学習時間（多い順）。科目名は前後の空白を除いて同一視する。
    public static func subjectTotals(sessions: [StudySession], now: Date) -> [SubjectStudyTime] {
        var map: [String: (TimeInterval, Int)] = [:]
        for session in sessions where session.clock.startedAt != nil {
            let subject = session.plan.subject.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = subject.isEmpty ? "（未設定）" : subject
            let current = map[key] ?? (0, 0)
            map[key] = (current.0 + session.clock.activeDuration(now: now), current.1 + 1)
        }
        return map.map { SubjectStudyTime(subject: $0.key, seconds: $0.value.0, sessionCount: $0.value.1) }
            .sorted { $0.seconds == $1.seconds ? $0.subject < $1.subject : $0.seconds > $1.seconds }
    }

    /// 学習した日数（重複を除く）。
    public static func distinctStudyDays(sessions: [StudySession], calendar: Calendar = .current) -> Int {
        Set(sessions.compactMap { $0.clock.startedAt.map(calendar.startOfDay(for:)) }).count
    }
}
