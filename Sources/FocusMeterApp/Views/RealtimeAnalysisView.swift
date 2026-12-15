import FocusMeterCore
import SwiftUI

struct RealtimeAnalysisView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Page {
            PageHeader(title: "リアルタイム分析", subtitle: "取得できた特徴量だけを表示します。取得できていない値は「—」で示します。")

            Card(
                title: "FMIの推移",
                subtitle: model.activePersonalModel == nil
                    ? "FMI = 0.40 × V + 0.40 × P + 0.20 × R（共通モデル）。重みは研究開始時の仮説で、確立した値ではありません。"
                    : "個人モデルの重みで計算しています（別の日のデータで共通モデルより自己評価と一致することを確認済み）。",
                symbol: "chart.xyaxis.line"
            ) {
                HStack(alignment: .top) {
                    MetricView(label: "FMI（平滑化後）", value: FMIFormat.score(model.displayedFMI), unit: "/ 100", placeholder: model.latestFMI?.status.title ?? model.fmiStatus.title)
                    FMIConfidenceRow()
                }
                Text(model.fmiDescription)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if model.activeSession != nil {
                    FMIChart(scores: model.recentFocusScores, height: 170)
                }
                if let result = model.latestFMI {
                    Divider()
                    FMIComponentsView(result: result)
                }
            }

            CameraAnalysisCard()

            PCActivityCard()

            RhythmCard()
        }
    }
}

/// 学習リズム。セッションの記録（実データ）から表示できる項目のみ表示する。
private struct RhythmCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Card(title: "学習リズム", subtitle: "学習セッションの記録から計算しています。", symbol: "metronome") {
            if let session = model.activeSession {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let clock = session.clock
                    let wall = clock.wallClockDuration(now: context.date)
                    let active = clock.activeDuration(now: context.date)
                    let paused = clock.pauses.reduce(0) { $0 + $1.duration(now: context.date) }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), alignment: .leading, spacing: 14) {
                        MetricView(label: "学習時間", value: Format.clock(active))
                        MetricView(label: "中断回数", value: "\(clock.pauseCount)", unit: "回")
                        MetricView(label: "中断時間の合計", value: Format.clock(paused))
                        MetricView(
                            label: "学習時間の割合",
                            value: wall > 0 ? String(format: "%.0f", active / wall * 100) : nil,
                            unit: "%"
                        )
                        MetricView(
                            label: "リズムスコア R",
                            value: FMIFormat.score(model.latestFMI?.rhythm.value),
                            unit: "/ 100",
                            placeholder: session.state == .running ? "計算待ち" : "一時停止中"
                        )
                        MetricView(
                            label: "通常の中断頻度",
                            value: model.personalPausesPerHour.map { String(format: "%.1f", $0) },
                            unit: "回/時",
                            placeholder: "\(PersonalRhythm.minimumSessions)回の記録で計算"
                        )
                    }
                }
            } else {
                EmptyStateView(
                    symbol: "metronome",
                    title: "学習セッションはありません",
                    message: "セッションを開始すると、学習時間・中断回数などを表示します。",
                    minHeight: 110
                )
            }
        }
    }
}
