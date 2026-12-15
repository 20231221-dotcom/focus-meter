import Foundation

/// 発表・操作説明用のデモデータを作る。
///
/// - 実際の記録とは別のデータベース（デモ専用ファイル）にだけ書き込む。
/// - アプリはデモデータの表示中、すべての画面に「デモデータ」であることを表示する。
/// - 値は乱数の種を固定して作るため、毎回同じデータになる。分析の傾向（朝に高い・約45分で下がる など）は
///   説明のために意図して作ったものであり、実際の学習者の傾向を示すものではない。
public enum DemoDataGenerator {
    public struct Summary: Equatable, Sendable {
        public var sessionCount: Int
        public var scoreCount: Int
        public var selfReportCount: Int
    }

    public static let days = 21

    /// `store` に約 3 週間分のデモデータを書き込む。`store` は空であること。
    @discardableResult
    public static func populate(_ store: FocusMeterStore, now: Date, calendar: Calendar = .current, seed: UInt64 = 20261215) throws -> Summary {
        guard try store.fetchSessions(limit: 1).isEmpty else { throw DemoError.storeNotEmpty }
        var rng = SeededGenerator(seed: seed)
        let plans: [(subject: String, style: LearningStyle, apps: [TargetApp])] = [
            ("数学", .problemSolving, [TargetApp(bundleIdentifier: "com.apple.Preview", name: "プレビュー")]),
            ("英語", .readingMemorization, [TargetApp(bundleIdentifier: "com.apple.iBooksX", name: "ブック")]),
            ("物理", .videoWatching, [TargetApp(bundleIdentifier: "com.apple.Safari", name: "Safari")]),
            ("プログラミング", .programming, [TargetApp(bundleIdentifier: "com.microsoft.VSCode", name: "Visual Studio Code")]),
            ("レポート", .reportWriting, [TargetApp(bundleIdentifier: "com.apple.iWork.Pages", name: "Pages")]),
        ]
        let today = calendar.startOfDay(for: now)
        var summary = Summary(sessionCount: 0, scoreCount: 0, selfReportCount: 0)

        try store.database.transaction {
            for dayOffset in stride(from: days, through: 1, by: -1) {
                guard let day = calendar.date(byAdding: .day, value: -dayOffset, to: today) else { continue }
                let sessionsToday = Int.random(in: 1...2, using: &rng)
                var hours = [9, 14, 20].shuffled(using: &rng).prefix(sessionsToday)
                hours.sort()
                for hour in hours {
                    let plan = plans[Int.random(in: 0..<plans.count, using: &rng)]
                    let start = day + Double(hour * 3600 + Int.random(in: 0...40, using: &rng) * 60)
                    let minutes = [25, 40, 50, 60, 75, 90][Int.random(in: 0..<6, using: &rng)]
                    let (counts, reported) = try makeSession(
                        store: store, start: start, minutes: minutes, hour: hour,
                        subject: plan.subject, style: plan.style, apps: plan.apps, rng: &rng
                    )
                    summary.sessionCount += 1
                    summary.scoreCount += counts
                    if reported { summary.selfReportCount += 1 }
                }
            }
        }
        return summary
    }

    public enum DemoError: Error, LocalizedError {
        case storeNotEmpty
        public var errorDescription: String? { "デモデータは空のデータベースにだけ作成できます。" }
    }

    private static func makeSession(
        store: FocusMeterStore, start: Date, minutes: Int, hour: Int,
        subject: String, style: LearningStyle, apps: [TargetApp], rng: inout SeededGenerator
    ) throws -> (Int, Bool) {
        var session = StudySession(plan: SessionPlan(subject: subject, learningStyle: style, goal: "デモデータ", plannedDuration: Double(minutes * 60), targetApps: apps), createdAt: start)
        try session.clock.start(at: start)
        // 中断（50 分を超えるセッションでは 1〜2 回）。
        var pauseAt: [Int] = []
        if minutes > 50 { pauseAt = minutes > 70 ? [30, 60] : [Int.random(in: 30...45, using: &rng)] }
        var cursor = start
        var elapsed = 0
        var pauses: [(Date, Date)] = []
        for at in pauseAt where at < minutes {
            cursor += Double((at - elapsed) * 60)
            let resume = cursor + Double(Int.random(in: 3...12, using: &rng) * 60)
            try session.clock.pause(at: cursor)
            try session.clock.resume(at: resume)
            pauses.append((cursor, resume))
            cursor = resume
            elapsed = at
        }
        let end = cursor + Double((minutes - elapsed) * 60)
        try session.clock.finish(at: end)
        try store.saveSession(session, now: end)

        // 傾向: 朝が高め・夜が低め、プログラミングがやや高め、開始から約 45 分以降に低下。
        let timeBonus: Double = hour < 12 ? 8 : hour < 18 ? 0 : -7
        let styleBonus: Double = style == .programming ? 5 : style == .videoWatching ? -4 : 0
        let sessionLevel = Double.random(in: -8...8, using: &rng)
        var vValues: [Double] = [], pValues: [Double] = [], rValues: [Double] = []
        var smoothed: Double?
        var count = 0
        var t = start + 30
        while t <= end {
            defer { t += 10 }
            if pauses.contains(where: { $0.0 < t && t <= $0.1 + 30 }) { continue }
            let minute = session.clock.activeElapsed(at: t) / 60
            let fatigue = minute > 45 ? (minute - 45) * 0.45 : 0
            let wave = sin(minute / 6) * 3
            let v = clamp(68 + timeBonus + sessionLevel * 0.5 - fatigue + wave + Double.random(in: -6...6, using: &rng))
            let p = clamp(72 + timeBonus + styleBonus + sessionLevel - fatigue * 1.2 + Double.random(in: -8...8, using: &rng))
            let r = clamp(90 - Double(session.clock.pauses.filter { $0.start < t }.count) * 12 + Double.random(in: -2...2, using: &rng))
            let fmi = 0.4 * v + 0.4 * p + 0.2 * r
            smoothed = smoothed.map { fmi < $0 - 15 ? fmi : 0.4 * fmi + 0.6 * $0 } ?? fmi
            try store.insert(FocusScore(
                sessionID: session.id, timestamp: t, fmi: fmi, cameraScore: v, pcScore: p, rhythmScore: r,
                confidence: Double.random(in: 0.78...0.9, using: &rng), modelVersion: "demo",
                smoothedFMI: smoothed, status: .available
            ))
            vValues.append(v); pValues.append(p); rValues.append(r)
            count += 1
        }

        // PC 操作（1 分ごとに 6 窓分をまとめて 1 件）。
        var w = start
        while w + 60 <= end {
            defer { w += 60 }
            if pauses.contains(where: { $0.0 < w + 60 && w < $0.1 }) { continue }
            let switches = Int.random(in: 0...(hour >= 18 ? 3 : 1), using: &rng)
            try store.insert(PCFeature(
                sessionID: session.id, windowStart: w, windowEnd: w + 60, dominantAppBundleID: apps.first?.bundleIdentifier,
                targetAppRatio: Double.random(in: hour >= 18 ? 0.6...0.95 : 0.8...1, using: &rng),
                appSwitchCount: switches, nonTargetSwitchCount: switches / 2,
                keyEventCount: Int.random(in: 20...140, using: &rng), mouseEventCount: Int.random(in: 10...60, using: &rng),
                idleSeconds: Double.random(in: 0...8, using: &rng), mouseClickCount: Int.random(in: 2...15, using: &rng),
                scrollEventCount: Int.random(in: 5...40, using: &rng), mouseMoveSeconds: Int.random(in: 5...30, using: &rng),
                activeInputSeconds: Int.random(in: 20...55, using: &rng), maxIdleSeconds: Double.random(in: 2...20, using: &rng)
            ))
        }

        // 自己評価（約 8 割のセッション）。P との関係を強めにしている。
        var reported = false
        if Double.random(in: 0...1, using: &rng) < 0.8, let p = Stats.mean(pValues), let v = Stats.mean(vValues) {
            let raw = 1 + (p - 45) / 11 + (v - 68) / 40 + Double.random(in: -0.6...0.6, using: &rng)
            let rating = Int(min(5, max(1, raw.rounded())))
            try store.insert(SelfReport(sessionID: session.id, createdAt: end, focusRating: rating,
                                        fatigueRating: min(5, max(1, minutes / 25 + Int.random(in: 0...1, using: &rng))), note: ""))
            reported = true
            if style == .problemSolving {
                let rate = min(100, max(20, 30 + (p - 40) * 1.1 + Double.random(in: -10...10, using: &rng)))
                try store.insert(LearningResult(sessionID: session.id, createdAt: end, kind: .correctRate, value: rate.rounded()))
            }
        }
        _ = rValues
        return (count, reported)
    }

    private static func clamp(_ value: Double) -> Double { min(100, max(0, value)) }
}

/// 種を固定した乱数（SplitMix64）。デモデータを毎回同じにするために使う。
public struct SeededGenerator: RandomNumberGenerator, Sendable {
    private var state: UInt64
    public init(seed: UInt64) { state = seed }
    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
