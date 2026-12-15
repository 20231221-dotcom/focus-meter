import Charts
import FocusMeterCore
import SwiftUI

struct ReportsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let now = Date()
        let started = model.sessions.filter { $0.clock.startedAt != nil }
        let daily = StudyStatistics.dailyTotals(sessions: started, days: 14, now: now)
        let subjects = StudyStatistics.subjectTotals(sessions: started, now: now)
        let totalSeconds = started.reduce(0) { $0 + $1.clock.activeDuration(now: now) }

        Page {
            PageHeader(title: "分析レポート", subtitle: "保存された学習記録から作成しています。") {
                Button { model.reload() } label: { Label("再読み込み", systemImage: "arrow.clockwise") }
            }

            HStack(spacing: Theme.spacing) {
                Card { MetricView(label: "総学習時間", value: Format.duration(totalSeconds)) }
                Card { MetricView(label: "学習セッション", value: "\(started.count)", unit: "回") }
                Card { MetricView(label: "学習した日数", value: "\(StudyStatistics.distinctStudyDays(sessions: started))", unit: "日") }
                Card {
                    MetricView(
                        label: "平均FMI（推定）",
                        value: FMIFormat.score(FMIStatistics.overallAverage(scores: model.reportScores)),
                        unit: "/ 100",
                        placeholder: "推定値の記録なし"
                    )
                }
            }

            Card(title: "日ごとの学習時間", subtitle: "直近14日間（一時停止中の時間を除く）", symbol: "calendar") {
                if started.isEmpty {
                    EmptyStateView(symbol: "calendar", title: "学習記録がありません", message: "学習セッションを記録すると、ここに表示されます。")
                } else {
                    Chart(daily) { item in
                        BarMark(
                            x: .value("日付", item.day, unit: .day),
                            y: .value("学習時間（分）", item.seconds / 60)
                        )
                        .foregroundStyle(Theme.brand.gradient)
                        .cornerRadius(4)
                    }
                    .chartYAxisLabel("分")
                    .chartXAxis {
                        AxisMarks(values: .stride(by: .day, count: 2)) { _ in
                            AxisGridLine()
                            AxisValueLabel(format: .dateTime.month(.defaultDigits).day())
                        }
                    }
                    .frame(height: 220)
                }
            }

            HStack(alignment: .top, spacing: Theme.spacing) {
                Card(title: "科目別の学習時間", symbol: "books.vertical") {
                    if subjects.isEmpty {
                        EmptyStateView(symbol: "books.vertical", title: "学習記録がありません", message: "科目ごとの学習時間を表示します。")
                    } else {
                        Chart(subjects.prefix(8)) { item in
                            BarMark(
                                x: .value("学習時間（分）", item.seconds / 60),
                                y: .value("科目", item.subject)
                            )
                            .foregroundStyle(Theme.brandSecondary.gradient)
                            .cornerRadius(4)
                            .annotation(position: .trailing) {
                                Text(Format.duration(item.seconds)).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        .chartXAxisLabel("分")
                        .frame(height: max(120, CGFloat(min(subjects.count, 8)) * 34))
                    }
                }
                Card(title: "最近の学習セッション", symbol: "list.bullet.rectangle") {
                    if started.isEmpty {
                        EmptyStateView(symbol: "list.bullet", title: "学習記録がありません", message: "終了したセッションが一覧に表示されます。")
                    } else {
                        VStack(spacing: 0) {
                            ForEach(started.prefix(6)) { session in
                                SessionRow(session: session, now: now)
                                if session.id != started.prefix(6).last?.id { Divider() }
                            }
                        }
                    }
                }
            }

            Text("FMIに関する分析")
                .font(.title3.weight(.semibold))
                .padding(.top, 8)

            FMIReportSection(now: now)

            HStack(alignment: .top, spacing: Theme.spacing) {
                RelationCard(
                    title: "自己評価とFMIの関係", symbol: "person.crop.circle.badge.checkmark",
                    xLabel: "セッション平均FMI", yLabel: "集中度の自己評価（1〜5）", yDomain: 1...5,
                    points: model.sessionSummaries.compactMap { s in
                        guard let fmi = s.meanFMI, let rating = s.focusRating else { return nil }
                        return RelationPoint(id: s.id, x: fmi, y: Double(rating))
                    },
                    emptyMessage: "セッション終了時に集中度を自己評価すると、FMI と比べられます。"
                )
                RelationCard(
                    title: "学習成果との関係", symbol: "rosette",
                    xLabel: "セッション平均FMI", yLabel: "学習成果（正答率・達成率 %）", yDomain: 0...100,
                    points: model.sessionSummaries.compactMap { s in
                        guard let fmi = s.meanFMI, let outcome = s.outcome else { return nil }
                        return RelationPoint(id: s.id, x: fmi, y: outcome * 100)
                    },
                    emptyMessage: "正答率、または「全体の数」を入れた学習成果を記録すると表示します。"
                )
            }
        }
        .onAppear { model.reload() }
    }
}

private struct SessionRow: View {
    let session: StudySession
    let now: Date

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: session.plan.learningStyle.symbolName)
                .frame(width: 22)
                .foregroundStyle(Theme.brand)
            VStack(alignment: .leading, spacing: 2) {
                Text(session.plan.subject).lineLimit(1)
                if let started = session.clock.startedAt {
                    Text(Format.dateTime.string(from: started)).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if session.clock.isActive {
                SessionStateBadge(state: session.state)
            }
            Text(Format.duration(session.clock.activeDuration(now: now)))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 8)
    }
}

struct RelationPoint: Identifiable {
    let id: UUID
    let x: Double
    let y: Double
}

/// セッション平均 FMI と、自己評価・学習成果の散布図。5 回未満では相関を示さない。
private struct RelationCard: View {
    let title: String
    let symbol: String
    let xLabel: String
    let yLabel: String
    let yDomain: ClosedRange<Double>
    let points: [RelationPoint]
    let emptyMessage: String

    static let minimumPoints = 5

    var body: some View {
        Card(title: title, symbol: symbol) {
            if points.isEmpty {
                EmptyStateView(symbol: symbol, title: "データなし", message: emptyMessage, minHeight: 160)
            } else {
                Chart(points) { point in
                    PointMark(x: .value(xLabel, point.x), y: .value(yLabel, point.y))
                        .foregroundStyle(Theme.brand)
                }
                .chartXScale(domain: 0...100)
                .chartYScale(domain: yDomain)
                .chartXAxisLabel(xLabel)
                .chartYAxisLabel(yLabel)
                .frame(height: 180)
                Text(summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var summary: String {
        guard points.count >= Self.minimumPoints else {
            return "\(points.count)回分の記録です。関係を判断するには\(Self.minimumPoints)回以上必要です（データ不足）。"
        }
        guard let r = Stats.correlation(points.map(\.x), points.map(\.y)) else {
            return "\(points.count)回分の記録ですが、値にばらつきが無いため相関を計算できません。"
        }
        let strength = abs(r) >= 0.7 ? "強い" : abs(r) >= 0.4 ? "中程度の" : abs(r) >= 0.2 ? "弱い" : "ほとんど無い"
        let direction = r >= 0.2 ? "正の" : r <= -0.2 ? "負の" : ""
        return String(format: "相関係数 %.2f（%d回）: %@%@関係。記録が少ないうちは偶然の影響が大きいため、目安として見てください。", r, points.count, strength, direction)
    }
}
