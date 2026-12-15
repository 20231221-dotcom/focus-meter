import FocusMeterCore
import SwiftUI

struct DashboardView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Page {
            PageHeader(title: "ダッシュボード", subtitle: model.activeSession.map { "\($0.plan.learningStyle.displayName)・\($0.plan.subject)" }) {
                SessionControls()
            }

            if let notice = model.recoveryNotice {
                RecoveryBanner(message: notice) { model.recoveryNotice = nil }
            }

            BreakSuggestionBanner()

            HStack(alignment: .top, spacing: Theme.spacing) {
                FMIHeroCard()
                    .frame(width: 360)
                VStack(spacing: Theme.spacing) {
                    SessionTimeCard()
                    HStack(alignment: .top, spacing: Theme.spacing) {
                        CameraSummaryCard()
                        PCSummaryCard()
                    }
                }
            }

            Card(title: "リアルタイムFMI", subtitle: "直近60秒のデータから10秒ごとに計算した推定指数の推移（このセッション）", symbol: "chart.xyaxis.line") {
                if model.activeSession != nil {
                    FMIChart(scores: model.recentFocusScores)
                } else if let last = model.sessionSummaries.last(where: { $0.scoredCount > 0 }) {
                    LastSessionView(summary: last, scores: model.reportScores.filter { $0.sessionID == last.id })
                } else {
                    EmptyStateView(
                        symbol: "chart.line.uptrend.xyaxis",
                        title: "学習セッションはありません",
                        message: "セッションを開始すると、推定指数の推移を表示します。",
                        minHeight: 200
                    )
                }
            }
        }
    }
}

// MARK: - セッション操作ボタン

private struct SessionControls: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 10) {
            switch model.activeSession?.state {
            case .running:
                Button { model.pauseSession() } label: { Label("一時停止", systemImage: "pause.fill") }
                    .controlSize(.large)
                Button(role: .destructive) { model.isConfirmingFinish = true } label: { Label("終了", systemImage: "stop.fill") }
                    .controlSize(.large)
            case .paused:
                Button { model.resumeSession() } label: { Label("再開", systemImage: "play.fill") }
                    .controlSize(.large)
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.brand)
                Button(role: .destructive) { model.isConfirmingFinish = true } label: { Label("終了", systemImage: "stop.fill") }
                    .controlSize(.large)
            case .planned, .finished, .none:
                Button { model.selection = .sessionSetup } label: { Label("学習を開始", systemImage: "play.fill") }
                    .controlSize(.large)
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.brand)
            }
        }
    }
}

// MARK: - FMI

private struct FMIHeroCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Card(title: "現在の集中状態（推定）", symbol: "scope") {
            VStack(spacing: 18) {
                FMIGauge(value: model.displayedFMI)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 6)

                FMIConfidenceRow()

                Divider()

                Text(model.fmiDescription)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

// MARK: - 経過時間

private struct SessionTimeCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Card(title: "学習セッション", symbol: "timer") {
            if let session = model.activeSession {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let active = session.clock.activeDuration(now: context.date)
                    let planned = session.plan.plannedDuration
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(Format.clock(active))
                                .font(.system(size: 46, weight: .bold, design: .rounded))
                                .monospacedDigit()
                            Text("/ 予定 \(Format.duration(planned))")
                                .foregroundStyle(.secondary)
                            Spacer()
                            SessionStateBadge(state: session.state)
                        }
                        ProgressView(value: min(active, planned), total: planned)
                            .tint(active > planned ? .orange : Theme.brand)
                        HStack(spacing: 24) {
                            MetricView(label: "一時停止", value: "\(session.clock.pauseCount)", unit: "回")
                            MetricView(label: "経過（休憩含む）", value: Format.clock(session.clock.wallClockDuration(now: context.date)))
                            MetricView(label: "学習スタイル", value: session.plan.learningStyle.displayName)
                        }
                        if !session.plan.goal.isEmpty {
                            Label(session.plan.goal, systemImage: "flag")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } else {
                EmptyStateView(
                    symbol: "play.circle",
                    title: "学習セッションはありません",
                    message: "「学習を開始」から科目や学習スタイルを設定して始めましょう。",
                    minHeight: 130
                )
            }
        }
    }
}


private struct CameraSummaryCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let latest = model.recentCameraFeatures.last
        Card(title: "カメラ分析", symbol: "camera") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    StatusBadge(status: model.cameraStatus)
                    Spacer()
                    CameraStatusActions().controlSize(.small)
                }
                if model.cameraStatus == .active || model.cameraStatus == .waitingForData {
                    CameraLiveIndicator(live: model.cameraLive)
                }
                if let latest, model.cameraStatus == .active {
                    HStack(spacing: 14) {
                        MetricView(label: "顔の検出率", value: CameraFormat.percent(latest.faceDetectedRatio), unit: "%")
                        MetricView(label: "姿勢の安定性", value: CameraFormat.percent(latest.postureStability), unit: "%", placeholder: "データ不足")
                    }
                } else {
                    Text(model.cameraStatus.detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

private struct RecoveryBanner: View {
    let message: String
    let dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(message).font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button("閉じる", action: dismiss)
        }
        .padding(14)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// 学習中でないときに、前回のセッションの推移を表示する。
private struct LastSessionView: View {
    let summary: SessionSummary
    let scores: [FocusScore]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 24) {
                MetricView(label: "前回の学習", value: summary.subject)
                MetricView(label: "日時", value: Format.dateTime.string(from: summary.startedAt))
                MetricView(label: "学習時間", value: Format.duration(summary.activeDuration))
                MetricView(label: "平均FMI", value: FMIFormat.score(summary.meanFMI), unit: "/ 100", placeholder: "データ不足")
                MetricView(label: "自己評価", value: summary.focusRating.map { "\($0)" }, unit: "/ 5", placeholder: "未記録")
            }
            FMIChart(scores: scores, height: 180)
        }
    }
}
