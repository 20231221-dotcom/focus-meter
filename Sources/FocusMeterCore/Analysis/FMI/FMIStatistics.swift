import Foundation

/// 期間ごとの FMI の平均。
public struct FMIPeriodAverage: Equatable, Identifiable, Sendable {
    /// 期間の開始（日・週の始まり）。時間帯の集計では、その日の 0 時 + 時間。
    public var start: Date
    /// 平均 FMI。記録が少ない期間は nil。
    public var average: Double?
    /// 平均に使った記録数（10 秒単位）。
    public var count: Int
    public var id: Date { start }
}

public struct HourlyFMI: Equatable, Identifiable, Sendable {
    public var hour: Int
    public var average: Double
    /// FMI のばらつき（標準偏差）。小さいほど安定。
    public var standardDeviation: Double
    public var count: Int
    public var id: Int { hour }
}

/// 保存された FMI・PC 操作の記録から、レポート用の集計を作る。
/// 記録が少ない期間は平均を出さない（nil）。
public enum FMIStatistics {
    /// 1 つの期間の平均を出すのに必要な記録数（10 秒単位。6 件 = 1 分）。
    public static let minimumScoresPerPeriod = 6
    /// 時間帯の傾向を出すのに必要な記録数（30 件 = 5 分）。
    public static let minimumScoresPerHour = 30

    static func usable(_ scores: [FocusScore]) -> [FocusScore] {
        scores.filter { $0.fmi != nil }
    }

    public static func daily(scores: [FocusScore], days: Int, now: Date, calendar: Calendar = .current) -> [FMIPeriodAverage] {
        let today = calendar.startOfDay(for: now)
        let starts = (0..<days).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
        return group(usable(scores), starts: starts) { calendar.startOfDay(for: $0) }
    }

    public static func weekly(scores: [FocusScore], weeks: Int, now: Date, calendar: Calendar = .current) -> [FMIPeriodAverage] {
        func weekStart(_ date: Date) -> Date {
            calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
        }
        let thisWeek = weekStart(now)
        let starts = (0..<weeks).reversed().compactMap { calendar.date(byAdding: .weekOfYear, value: -$0, to: thisWeek) }
        return group(usable(scores), starts: starts, key: weekStart)
    }

    private static func group(_ scores: [FocusScore], starts: [Date], key: (Date) -> Date) -> [FMIPeriodAverage] {
        var buckets: [Date: [Double]] = [:]
        for score in scores {
            guard let fmi = score.fmi else { continue }
            buckets[key(score.timestamp), default: []].append(fmi)
        }
        return starts.map { start in
            let values = buckets[start] ?? []
            return FMIPeriodAverage(
                start: start,
                average: values.count >= minimumScoresPerPeriod ? Stats.mean(values) : nil,
                count: values.count
            )
        }
    }

    /// 時間帯（0〜23 時）ごとの平均とばらつき。記録が十分な時間帯だけ返す。
    public static func hourly(scores: [FocusScore], calendar: Calendar = .current) -> [HourlyFMI] {
        var buckets: [Int: [Double]] = [:]
        for score in usable(scores) {
            guard let fmi = score.fmi else { continue }
            buckets[calendar.component(.hour, from: score.timestamp), default: []].append(fmi)
        }
        return buckets.compactMap { hour, values in
            guard values.count >= minimumScoresPerHour,
                  let mean = Stats.mean(values), let sd = Stats.standardDeviation(values) else { return nil }
            return HourlyFMI(hour: hour, average: mean, standardDeviation: sd, count: values.count)
        }
        .sorted { $0.hour < $1.hour }
    }

    /// 全期間の平均 FMI。推定値が 1 分（6 件）未満なら nil。
    public static func overallAverage(scores: [FocusScore]) -> Double? {
        let values = scores.compactMap(\.fmi)
        return values.count >= minimumScoresPerPeriod ? Stats.mean(values) : nil
    }

    /// 科目ごとの平均 FMI。記録が `minimumScoresPerHour` 件未満の科目は除く。
    public static func subjectAverages(scores: [FocusScore], sessions: [StudySession]) -> [(subject: String, average: Double, count: Int)] {
        let subjectByID = Dictionary(sessions.map { ($0.id, $0.plan.subject) }, uniquingKeysWith: { first, _ in first })
        var buckets: [String: [Double]] = [:]
        for score in usable(scores) {
            guard let fmi = score.fmi, let subject = subjectByID[score.sessionID] else { continue }
            buckets[subject, default: []].append(fmi)
        }
        return buckets.compactMap { subject, values in
            guard values.count >= minimumScoresPerHour, let mean = Stats.mean(values) else { return nil }
            return (subject, mean, values.count)
        }
        .sorted { $0.average > $1.average }
    }

    /// 日ごとのアプリ切り替え回数（10 分あたり）。記録が 1 分未満の日は nil。
    public static func dailySwitchRate(pcFeatures: [PCFeature], days: Int, now: Date, calendar: Calendar = .current) -> [FMIPeriodAverage] {
        let today = calendar.startOfDay(for: now)
        var seconds: [Date: TimeInterval] = [:]
        var switches: [Date: Int] = [:]
        for f in pcFeatures {
            let day = calendar.startOfDay(for: f.windowStart)
            seconds[day, default: 0] += f.windowEnd.timeIntervalSince(f.windowStart)
            switches[day, default: 0] += f.appSwitchCount
        }
        return (0..<days).reversed().compactMap { offset -> FMIPeriodAverage? in
            guard let day = calendar.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let total = seconds[day] ?? 0
            return FMIPeriodAverage(
                start: day,
                average: total >= 60 ? Double(switches[day] ?? 0) / total * 600 : nil,
                count: Int(total / 10)
            )
        }
    }
}
