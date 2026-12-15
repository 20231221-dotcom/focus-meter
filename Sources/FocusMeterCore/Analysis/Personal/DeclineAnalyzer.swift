import Foundation

/// 学習開始からの経過時間と FMI の変化の傾向（本人の過去のセッションから集計）。
public struct DeclinePattern: Equatable, Sendable {
    public struct Bin: Equatable, Identifiable, Sendable {
        /// 区間の開始（学習開始からの分。一時停止を除く）。
        public var minute: Int
        /// 開始直後（最初の 20 分）の平均からの変化（FMI の差。マイナスが低下）。
        public var meanChange: Double
        public var sessionCount: Int
        public var id: Int { minute }
    }

    public var bins: [Bin]
    /// 低下が始まる区間の開始（分）。はっきりした低下が見られなければ nil。
    public var declineMinute: Int?
    /// 集計に使えた最も長い経過時間（分）。
    public var observedMinutes: Int
    public var sessionCount: Int
}

/// 集中状態が低下しやすいタイミングと、学習中の短期的な低下傾向を推定する。
/// 予測は過去の傾向にもとづく目安であり、断定しない。
public enum DeclineAnalyzer {
    public static let binMinutes = 10
    /// 開始直後の基準とする時間（分）。
    public static let baselineMinutes = 20
    public static let minimumSessions = 3
    public static let minimumSessionMinutes = 30
    /// 1 つの区間に必要な推定値の数（3 分）。
    public static let minimumScoresPerBin = 18
    /// これ以上下がった区間を「低下」とみなす（FMI の差）。
    public static let declineThreshold = 8.0

    public static func analyze(sessions: [StudySession], scores: [FocusScore]) -> DeclinePattern? {
        let scoresBySession = Dictionary(grouping: scores.filter { $0.fmi != nil }, by: \.sessionID)
        var changes: [Int: [Double]] = [:]
        var usedSessions = 0
        var observed = 0

        for session in sessions where session.state == .finished {
            guard let rows = scoresBySession[session.id], let endedAt = session.clock.endedAt,
                  session.clock.activeDuration(now: endedAt) >= Double(minimumSessionMinutes * 60) else { continue }
            var byBin: [Int: [Double]] = [:]
            var baseline: [Double] = []
            for row in rows {
                guard let fmi = row.fmi else { continue }
                let minute = Int(session.clock.activeElapsed(at: row.timestamp) / 60)
                if minute < baselineMinutes {
                    baseline.append(fmi)
                } else {
                    byBin[minute / binMinutes * binMinutes, default: []].append(fmi)
                }
            }
            guard baseline.count >= minimumScoresPerBin, let base = Stats.mean(baseline) else { continue }
            var contributed = false
            for (minute, values) in byBin where values.count >= minimumScoresPerBin {
                guard let mean = Stats.mean(values) else { continue }
                changes[minute, default: []].append(mean - base)
                observed = max(observed, minute + binMinutes)
                contributed = true
            }
            if contributed { usedSessions += 1 }
        }

        guard usedSessions >= minimumSessions else { return nil }
        let bins = changes.compactMap { minute, values -> DeclinePattern.Bin? in
            guard values.count >= minimumSessions, let mean = Stats.mean(values) else { return nil }
            return DeclinePattern.Bin(minute: minute, meanChange: mean, sessionCount: values.count)
        }
        .sorted { $0.minute < $1.minute }
        guard !bins.isEmpty else { return nil }
        return DeclinePattern(
            bins: bins,
            declineMinute: bins.first { $0.meanChange <= -declineThreshold }?.minute,
            observedMinutes: bins.last.map { $0.minute + binMinutes } ?? observed,
            sessionCount: usedSessions
        )
    }

    /// 学習中の短期的な傾向。直近 3 分の平均から、その前の 7 分の平均を引いた値。
    /// どちらかの推定値が 2 分（12 件）未満なら nil。
    public static func recentChange(scores: [FocusScore], now: Date) -> Double? {
        let recent = scores.filter { $0.timestamp > now - 180 && $0.timestamp <= now }.compactMap(\.fmi)
        let before = scores.filter { $0.timestamp > now - 600 && $0.timestamp <= now - 180 }.compactMap(\.fmi)
        guard recent.count >= 12, before.count >= 12, let a = Stats.mean(recent), let b = Stats.mean(before) else { return nil }
        return a - b
    }
}
