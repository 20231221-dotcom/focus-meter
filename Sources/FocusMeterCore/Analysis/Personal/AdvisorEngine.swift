import Foundation

/// アドバイザーが表示する 1 項目。データが足りなければ `body` は nil で、`basis` に足りないものを書く。
public struct AdviceItem: Equatable, Identifiable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case declineTiming, breakTiming, sessionLength, timeOfDay, method, comparison, suggestions
    }

    public var kind: Kind
    public var title: String
    public var symbol: String
    /// 分析結果。データ不足なら nil。
    public var body: String?
    /// 根拠になったデータ、または不足しているデータ。
    public var basis: String
    /// 具体的な提案（`suggestions` 項目で使う）。
    public var actions: [String] = []

    public var id: Kind { kind }
    public var isAvailable: Bool { body != nil }
}

public struct AdvisorInput: Sendable {
    public var sessions: [StudySession]
    public var scores: [FocusScore]
    public var reports: [SelfReport]
    public var results: [LearningResult]
    public var pcFeatures: [PCFeature]
    public var now: Date

    public init(sessions: [StudySession], scores: [FocusScore], reports: [SelfReport], results: [LearningResult], pcFeatures: [PCFeature], now: Date) {
        self.sessions = sessions; self.scores = scores; self.reports = reports
        self.results = results; self.pcFeatures = pcFeatures; self.now = now
    }
}

/// 過去の学習記録から、統計的な傾向にもとづくアドバイスを作る。
/// 生成 AI は使わず、すべてのアドバイスは記録から計算した数値とその根拠を示す。
/// データが足りない項目は断定せず「データ不足」とする。
public enum AdvisorEngine {
    /// 比較に使うグループ（学習時間・学習スタイル）ごとに必要なセッション数。
    public static let minimumSessionsPerGroup = 2

    public static func advise(_ input: AdvisorInput, calendar: Calendar = .current) -> [AdviceItem] {
        let summaries = SessionSummary.build(sessions: input.sessions, scores: input.scores, reports: input.reports, results: input.results)
        let scored = summaries.filter { $0.meanFMI != nil }
        let pattern = DeclineAnalyzer.analyze(sessions: input.sessions, scores: input.scores)

        var items = [
            declineTiming(pattern, input: input),
            breakTiming(pattern),
            sessionLength(scored),
            timeOfDay(input.scores, calendar: calendar),
            method(scored, pcFeatures: input.pcFeatures),
            comparison(input, calendar: calendar),
        ]
        items.append(suggestions(from: items, pattern: pattern, scored: scored, pcFeatures: input.pcFeatures))
        return items
    }

    // MARK: - 各項目

    static func declineTiming(_ pattern: DeclinePattern?, input: AdvisorInput) -> AdviceItem {
        var item = AdviceItem(kind: .declineTiming, title: "集中状態が低下しやすいタイミング", symbol: "chart.line.downtrend.xyaxis", body: nil, basis: "")
        guard let pattern else {
            let long = input.sessions.filter { session in
                guard session.state == .finished, let end = session.clock.endedAt else { return false }
                return session.clock.activeDuration(now: end) >= Double(DeclineAnalyzer.minimumSessionMinutes * 60)
            }.count
            item.basis = "推定値のある \(DeclineAnalyzer.minimumSessionMinutes)分以上のセッションが \(DeclineAnalyzer.minimumSessions)回必要です（現在 \(long)回）。"
            return item
        }
        if let minute = pattern.declineMinute, let bin = pattern.bins.first(where: { $0.minute == minute }) {
            item.body = "学習開始から約\(minute)分以降、FMI が開始直後（最初の\(DeclineAnalyzer.baselineMinutes)分）より平均 \(Int((-bin.meanChange).rounded())) 低くなる傾向があります。"
        } else {
            item.body = "記録のある範囲（開始から\(pattern.observedMinutes)分まで）では、はっきりした低下は見られません。"
        }
        item.basis = "\(pattern.sessionCount)回のセッションの、一時停止を除いた経過時間ごとの平均から集計（推定値であり、必ず低下するという意味ではありません）。"
        return item
    }

    static func breakTiming(_ pattern: DeclinePattern?) -> AdviceItem {
        var item = AdviceItem(kind: .breakTiming, title: "休憩を検討するタイミング", symbol: "cup.and.saucer", body: nil, basis: "")
        guard let pattern else {
            item.basis = "集中状態が低下しやすいタイミングが分かると表示します。"
            return item
        }
        if let minute = pattern.declineMinute {
            item.body = "開始から約\(max(10, minute - 5))分を目安に、5分ほどの短い休憩を検討してください。低下が始まる前に区切ると、再開後の状態を比べやすくなります。"
            item.basis = "低下しやすいタイミング（約\(minute)分）の少し前を目安にしています。"
        } else {
            item.body = "これまでの記録では低下がはっきりしないため、時間で区切る必要は小さいと考えられます。疲れを感じたら休憩してください。"
            item.basis = "開始から\(pattern.observedMinutes)分までの記録にもとづきます。"
        }
        return item
    }

    /// 学習時間の長さごとの平均 FMI。
    static func sessionLength(_ scored: [SessionSummary]) -> AdviceItem {
        var item = AdviceItem(kind: .sessionLength, title: "自分に合った学習時間", symbol: "timer", body: nil, basis: "")
        let groups: [(label: String, range: Range<Double>)] = [("30分未満", 0..<1800), ("30〜60分", 1800..<3600), ("60〜90分", 3600..<5400), ("90分以上", 5400..<Double.infinity)]
        let stats = groups.compactMap { group -> (label: String, mean: Double, count: Int)? in
            let values = scored.filter { group.range.contains($0.activeDuration) }.compactMap(\.meanFMI)
            guard values.count >= minimumSessionsPerGroup, let mean = Stats.mean(values) else { return nil }
            return (group.label, mean, values.count)
        }
        guard stats.count >= 2, let best = stats.max(by: { $0.mean < $1.mean }), let worst = stats.min(by: { $0.mean < $1.mean }) else {
            item.basis = "長さの異なるセッション（30分未満・30〜60分・60〜90分・90分以上のうち2種類）が、それぞれ\(minimumSessionsPerGroup)回以上必要です。"
            return item
        }
        item.body = "\(best.label)のセッションで平均 FMI が最も高く（\(Int(best.mean.rounded()))）、\(worst.label)で最も低い（\(Int(worst.mean.rounded()))）傾向です。"
        item.basis = stats.map { "\($0.label) \($0.count)回" }.joined(separator: "・") + " の平均から比較。"
        return item
    }

    static func timeOfDay(_ scores: [FocusScore], calendar: Calendar) -> AdviceItem {
        var item = AdviceItem(kind: .timeOfDay, title: "集中状態が安定しやすい時間帯", symbol: "clock.badge.checkmark", body: nil, basis: "")
        let hourly = FMIStatistics.hourly(scores: scores, calendar: calendar)
        guard hourly.count >= 2,
              let best = hourly.max(by: { $0.average - $0.standardDeviation < $1.average - $1.standardDeviation }),
              let worst = hourly.min(by: { $0.average < $1.average }) else {
            item.basis = "2つ以上の時間帯に、それぞれ5分以上の推定値が必要です（現在 \(hourly.count)つ）。"
            return item
        }
        item.body = "\(best.hour)時台は平均 FMI が高く、ばらつきも小さい傾向です（平均 \(Int(best.average.rounded()))）。\(worst.hour)時台は低めです（平均 \(Int(worst.average.rounded()))）。"
        item.basis = "\(hourly.count)つの時間帯の記録（合計 \(hourly.reduce(0) { $0 + $1.count } / 6)分）から比較。"
        return item
    }

    static func method(_ scored: [SessionSummary], pcFeatures: [PCFeature]) -> AdviceItem {
        var item = AdviceItem(kind: .method, title: "学習方法の改善案", symbol: "lightbulb", body: nil, basis: "")
        guard scored.count >= 3 else {
            item.basis = "推定値のある終了したセッションが3回必要です（現在 \(scored.count)回）。"
            return item
        }
        var lines: [String] = []
        // 学習スタイルの比較
        let styles = Dictionary(grouping: scored, by: \.learningStyle).compactMap { style, list -> (LearningStyle, Double, Int)? in
            let values = list.compactMap(\.meanFMI)
            guard values.count >= minimumSessionsPerGroup, let mean = Stats.mean(values) else { return nil }
            return (style, mean, values.count)
        }
        if styles.count >= 2, let best = styles.max(by: { $0.1 < $1.1 }), let worst = styles.min(by: { $0.1 < $1.1 }), best.1 - worst.1 >= 5 {
            lines.append("「\(best.0.displayName)」の学習で平均 FMI が高く（\(Int(best.1.rounded()))）、「\(worst.0.displayName)」では低めです（\(Int(worst.1.rounded()))）。")
        }
        // 最も低い成分
        let components: [(name: String, value: Double?)] = [
            ("カメラ（V）", Stats.mean(scored.compactMap(\.meanCamera))),
            ("PC操作（P）", Stats.mean(scored.compactMap(\.meanPC))),
            ("学習リズム（R）", Stats.mean(scored.compactMap(\.meanRhythm))),
        ]
        if let weakest = components.compactMap({ c in c.value.map { (c.name, $0) } }).min(by: { $0.1 < $1.1 }) {
            lines.append("3つの指標のうち \(weakest.0) が最も低い傾向です（平均 \(Int(weakest.1.rounded()))）。")
        }
        item.body = lines.joined(separator: "")
        item.basis = "推定値のある \(scored.count)回のセッションの平均から。"
        return item
    }

    /// 今週と先週の比較（学習時間・平均 FMI）。
    static func comparison(_ input: AdvisorInput, calendar: Calendar) -> AdviceItem {
        var item = AdviceItem(kind: .comparison, title: "過去との比較", symbol: "arrow.left.arrow.right", body: nil, basis: "")
        let weekly = FMIStatistics.weekly(scores: input.scores, weeks: 2, now: input.now, calendar: calendar)
        let minutes = (0..<2).map { index -> Double in
            guard let start = weekly[safe: index]?.start,
                  let end = calendar.date(byAdding: .weekOfYear, value: 1, to: start) else { return 0 }
            return input.sessions.reduce(0) { total, session in
                guard let started = session.clock.startedAt, started >= start, started < end else { return total }
                return total + session.clock.activeDuration(now: session.clock.endedAt ?? input.now) / 60
            }
        }
        let minimumScores = 30
        guard weekly.count == 2, let last = weekly[0].average, let this = weekly[1].average,
              weekly[0].count >= minimumScores, weekly[1].count >= minimumScores else {
            item.basis = "先週と今週の両方に、5分以上の推定値が必要です（先週 \(weekly.first?.count ?? 0)件・今週 \(weekly.last?.count ?? 0)件 / 各30件）。"
            return item
        }
        let diff = this - last
        let trend = abs(diff) < 3 ? "ほぼ同じ" : diff > 0 ? "\(Int(diff.rounded()))高い" : "\(Int((-diff).rounded()))低い"
        item.body = "今週の平均 FMI は \(Int(this.rounded()))で、先週（\(Int(last.rounded()))）より\(trend)です。学習時間は先週 \(Int(minutes[0]))分、今週 \(Int(minutes[1]))分です。"
        item.basis = "週ごとの推定値の平均（先週 \(weekly[0].count / 6)分・今週 \(weekly[1].count / 6)分の記録）。"
        return item
    }

    static func suggestions(from items: [AdviceItem], pattern: DeclinePattern?, scored: [SessionSummary], pcFeatures: [PCFeature]) -> AdviceItem {
        var item = AdviceItem(kind: .suggestions, title: "改善のための具体的な提案", symbol: "checkmark.seal", body: nil, basis: "")
        var actions: [String] = []
        if let minute = pattern?.declineMinute {
            actions.append("次の学習では、開始から\(max(10, minute - 5))分でタイマーを鳴らし、5分の休憩を入れて FMI の変化を比べる。")
        }
        if let best = items.first(where: { $0.kind == .timeOfDay })?.body, best.contains("時台") {
            actions.append("集中状態が安定しやすい時間帯に、難しい科目や問題演習を予定する。")
        }
        if scored.count >= 3 {
            let pc = Stats.mean(scored.compactMap(\.meanPC))
            let rhythm = Stats.mean(scored.compactMap(\.meanRhythm))
            let camera = Stats.mean(scored.compactMap(\.meanCamera))
            let lowest = [("pc", pc), ("rhythm", rhythm), ("camera", camera)].compactMap { k, v in v.map { (k, $0) } }.min { $0.1 < $1.1 }
            switch lowest?.0 {
            case "pc":
                let ids = Set(scored.map(\.id))
                let features = pcFeatures.filter { ids.contains($0.sessionID) }
                let seconds = features.reduce(0) { $0 + $1.windowEnd.timeIntervalSince($1.windowStart) }
                if seconds >= 600 {
                    let rate = Double(features.reduce(0) { $0 + $1.nonTargetSwitchCount }) / seconds * 600
                    actions.append(String(format: "学習対象外のアプリへの切り替えが10分あたり平均 %.1f 回あります。学習中は通知を切り、使うアプリを「学習対象アプリ」に登録する。", rate))
                } else {
                    actions.append("学習に使うアプリを「学習対象アプリ」に登録し、それ以外のアプリを閉じてから始める。")
                }
            case "rhythm":
                actions.append("一時停止が多い傾向です。休憩は時間を決めてまとめて取り、細かい中断を減らす。")
            case "camera":
                actions.append("カメラの指標が低めです。画面の正面に座り、顔がカメラに写る位置で学習する（カメラの位置が原因の場合もあります）。")
            default:
                break
            }
        }
        if !actions.isEmpty {
            item.body = "記録から考えられる提案です。試した後の FMI と自己評価を比べて、効果を確かめてください。"
            item.actions = actions
            item.basis = "上の分析結果にもとづきます。"
        } else {
            item.basis = "上の項目のいずれかが分析できると、具体的な提案を表示します。"
        }
        return item
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
