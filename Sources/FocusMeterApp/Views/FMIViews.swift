import Charts
import FocusMeterCore
import SwiftUI

enum FMIFormat {
    static func score(_ value: Double?) -> String? { value.map { String(Int($0.rounded())) } }
    static func percent(_ value: Double) -> String { String(Int((value * 100).rounded())) }

    static func color(for fmi: Double) -> Color {
        fmi >= 70 ? .green : fmi >= 45 ? .orange : .red
    }
}

/// 推定信頼度と状態。
struct FMIConfidenceRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack {
            if let result = model.latestFMI {
                MetricView(label: "推定信頼度", value: FMIFormat.percent(result.confidence), unit: "%")
            } else {
                MetricView(label: "推定信頼度", value: nil, placeholder: model.fmiStatus.title)
            }
            if let result = model.latestFMI {
                FMIStatusBadge(status: result.status)
            } else {
                StatusBadge(status: model.fmiStatus)
            }
        }
    }
}

struct FMIStatusBadge: View {
    let status: FMIStatus

    var body: some View {
        let color: Color = switch status {
        case .available: .green
        case .collecting: .blue
        case .insufficientData: .orange
        }
        Text(status.title)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.14), in: Capsule())
            .foregroundStyle(color)
    }
}

/// FMI の推移。データ不足の区間は線を切って表示する（値を補間しない）。
struct FMIChart: View {
    let scores: [FocusScore]
    var height: CGFloat = 200

    private struct Point: Identifiable {
        let id: UUID
        let time: Date
        let value: Double
        let segment: Int
    }

    private var points: [Point] {
        var segment = 0
        var result: [Point] = []
        var previous: FocusScore?
        for score in scores {
            // 値が無い記録、または 30 秒以上の空白（一時停止など）で線を切る。
            if let previous, score.timestamp.timeIntervalSince(previous.timestamp) > 30 { segment += 1 }
            if let value = score.smoothedFMI {
                result.append(Point(id: score.id, time: score.timestamp, value: value, segment: segment))
            } else {
                segment += 1
            }
            previous = score
        }
        return result
    }

    var body: some View {
        let points = points
        if points.isEmpty {
            EmptyStateView(
                symbol: "chart.line.uptrend.xyaxis",
                title: "データ取得待ち",
                message: "信頼度が十分な推定値が出ると、ここに推移を表示します。",
                minHeight: height
            )
        } else {
            Chart(points) { point in
                LineMark(
                    x: .value("時刻", point.time),
                    y: .value("FMI", point.value),
                    series: .value("区間", point.segment)
                )
                .foregroundStyle(Theme.brand)
                .interpolationMethod(.monotone)
                if points.count == 1 || isIsolated(point, in: points) {
                    PointMark(x: .value("時刻", point.time), y: .value("FMI", point.value))
                        .foregroundStyle(Theme.brand)
                }
            }
            .chartYScale(domain: 0...100)
            .chartYAxis { AxisMarks(position: .trailing, values: [0, 25, 50, 75, 100]) }
            .frame(height: height)
        }
    }

    private func isIsolated(_ point: Point, in points: [Point]) -> Bool {
        points.filter { $0.segment == point.segment }.count == 1
    }
}

/// V・P・R と内訳。
struct FMIComponentsView: View {
    let result: FMIResult

    private static let partNames: [String: String] = [
        "orientation": "顔の向き", "gaze": "視線の安定性", "posture": "姿勢の安定性", "motion": "頭部の動き", "blink": "まばたき",
        "targetRatio": "学習対象アプリ", "nonTargetSwitch": "対象外への切替", "continuity": "操作の継続性", "idle": "アイドル時間",
        "interruption": "中断頻度", "resume": "再開状況", "personal": "通常との差",
    ]
    private static let order: [String] = [
        "orientation", "gaze", "posture", "motion", "blink",
        "targetRatio", "nonTargetSwitch", "continuity", "idle",
        "interruption", "resume", "personal",
    ]

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            column("V カメラ", weight: percent(result.weights.camera), score: result.camera, keys: ["orientation", "gaze", "posture", "motion", "blink"])
            column("P PC操作", weight: percent(result.weights.pc), score: result.pc, keys: ["targetRatio", "nonTargetSwitch", "continuity", "idle"])
            column("R 学習リズム", weight: percent(result.weights.rhythm), score: result.rhythm, keys: ["continuity", "interruption", "resume", "personal"], rhythm: true)
        }
    }

    private func percent(_ weight: Double) -> Int { Int((weight * 100).rounded()) }

    private func column(_ title: String, weight: Int, score: ComponentScore, keys: [String], rhythm: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            MetricView(
                label: "\(title)（\(weight)%）",
                value: FMIFormat.score(score.value),
                unit: score.value == nil ? nil : "/ 100",
                placeholder: "データ取得待ち"
            )
            Text("データのそろい具合 \(FMIFormat.percent(score.coverage))%")
                .font(.caption2)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 4) {
                ForEach(keys, id: \.self) { key in
                    let value = score.parts[key] ?? nil
                    HStack {
                        Text(rhythm && key == "continuity" ? "継続性" : (Self.partNames[key] ?? key))
                        Spacer()
                        Text(value.map { "\(Int(($0 * 100).rounded()))" } ?? "—")
                            .monospacedDigit()
                            .foregroundStyle(value == nil ? .tertiary : .primary)
                    }
                    .font(.caption)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - レポート

/// 分析レポートの FMI に関する部分。記録が少ない期間・時間帯は表示しない。
struct FMIReportSection: View {
    @Environment(AppModel.self) private var model
    let now: Date

    var body: some View {
        let scores = model.reportScores
        let daily = FMIStatistics.daily(scores: scores, days: 14, now: now)
        let weekly = FMIStatistics.weekly(scores: scores, weeks: 8, now: now)
        let hourly = FMIStatistics.hourly(scores: scores)
        let subjects = FMIStatistics.subjectAverages(scores: scores, sessions: model.sessions)
        let switches = FMIStatistics.dailySwitchRate(pcFeatures: model.reportPCFeatures, days: 14, now: now)

        VStack(alignment: .leading, spacing: Theme.spacing) {
            Text("FMIは行動の特徴から推定した指数です。1日・1週の平均は推定値が1分以上ある期間、時間帯と科目は5分以上ある場合だけ表示します。")
                .font(.callout)
                .foregroundStyle(.secondary)

            HStack(alignment: .top, spacing: Theme.spacing) {
                Card(title: "日ごとのFMI推移", subtitle: "直近14日間の平均", symbol: "chart.line.uptrend.xyaxis") {
                    periodChart(daily, unit: .day, emptyMessage: "推定値が記録された日がありません。")
                }
                Card(title: "週ごとのFMI推移", subtitle: "直近8週間の平均", symbol: "calendar") {
                    periodChart(weekly, unit: .weekOfYear, emptyMessage: "推定値が記録された週がありません。")
                }
            }

            HStack(alignment: .top, spacing: Theme.spacing) {
                Card(title: "集中状態が安定しやすい時間帯", subtitle: "時間帯ごとの平均（線の幅はばらつき）", symbol: "clock.badge.checkmark") {
                    if hourly.isEmpty {
                        EmptyStateView(symbol: "clock", title: "データ不足", message: "1つの時間帯に5分以上の推定値がたまると表示します。", minHeight: 160)
                    } else {
                        Chart(hourly) { item in
                            RuleMark(
                                x: .value("時", item.hour),
                                yStart: .value("下限", max(0, item.average - item.standardDeviation)),
                                yEnd: .value("上限", min(100, item.average + item.standardDeviation))
                            )
                            .foregroundStyle(Theme.brand.opacity(0.25))
                            .lineStyle(StrokeStyle(lineWidth: 8, lineCap: .round))
                            PointMark(x: .value("時", item.hour), y: .value("平均FMI", item.average))
                                .foregroundStyle(Theme.brand)
                        }
                        .chartXScale(domain: 0...23)
                        .chartYScale(domain: 0...100)
                        .chartXAxisLabel("時")
                        .frame(height: 180)
                        if let best = hourly.max(by: { $0.average - $0.standardDeviation < $1.average - $1.standardDeviation }) {
                            Text("\(best.hour)時台が、平均が高くばらつきが小さい傾向です（\(best.count / 6)分の記録から推定）。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Card(title: "科目別の傾向", subtitle: "科目ごとの平均FMI", symbol: "books.vertical") {
                    if subjects.isEmpty {
                        EmptyStateView(symbol: "books.vertical", title: "データ不足", message: "1つの科目に5分以上の推定値がたまると表示します。", minHeight: 160)
                    } else {
                        Chart(subjects.prefix(8), id: \.subject) { item in
                            BarMark(x: .value("平均FMI", item.average), y: .value("科目", item.subject))
                                .foregroundStyle(Theme.brandSecondary.gradient)
                                .cornerRadius(4)
                                .annotation(position: .trailing) {
                                    Text("\(Int(item.average.rounded()))").font(.caption2).foregroundStyle(.secondary)
                                }
                        }
                        .chartXScale(domain: 0...100)
                        .frame(height: max(120, CGFloat(min(subjects.count, 8)) * 34))
                    }
                }
            }

            Card(title: "アプリ切り替えの傾向", subtitle: "日ごとの切り替え回数（10分あたり）", symbol: "arrow.left.arrow.right") {
                if switches.allSatisfy({ $0.average == nil }) {
                    EmptyStateView(symbol: "arrow.left.arrow.right", title: "データ不足", message: "PC操作分析の記録が1分以上ある日を表示します。", minHeight: 140)
                } else {
                    Chart(switches.filter { $0.average != nil }) { item in
                        BarMark(x: .value("日付", item.start, unit: .day), y: .value("回/10分", item.average ?? 0))
                            .foregroundStyle(Color.orange.gradient)
                            .cornerRadius(4)
                    }
                    .chartYAxisLabel("回/10分")
                    .frame(height: 160)
                }
            }
        }
    }

    @ViewBuilder
    private func periodChart(_ items: [FMIPeriodAverage], unit: Calendar.Component, emptyMessage: String) -> some View {
        let values = items.filter { $0.average != nil }
        if values.isEmpty {
            EmptyStateView(symbol: "chart.line.uptrend.xyaxis", title: "データ不足", message: emptyMessage, minHeight: 160)
        } else {
            Chart(values) { item in
                LineMark(x: .value("期間", item.start, unit: unit), y: .value("平均FMI", item.average ?? 0))
                    .foregroundStyle(Theme.brand)
                PointMark(x: .value("期間", item.start, unit: unit), y: .value("平均FMI", item.average ?? 0))
                    .foregroundStyle(Theme.brand)
            }
            .chartYScale(domain: 0...100)
            .frame(height: 180)
        }
    }
}

/// 休憩の提案。根拠があるときだけ表示する。
struct BreakSuggestionBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        TimelineView(.periodic(from: .now, by: 10)) { context in
            if let message = model.breakSuggestion(now: context.date) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "cup.and.saucer.fill")
                        .foregroundStyle(.orange)
                    Text(message)
                        .font(.callout)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(12)
                .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }
}
