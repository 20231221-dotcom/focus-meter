import Charts
import FocusMeterCore
import SwiftUI

struct AdvisorView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let items = AdvisorEngine.advise(AdvisorInput(
            sessions: model.sessions, scores: model.reportScores, reports: model.reportSelfReports,
            results: model.reportLearningResults, pcFeatures: model.reportPCFeatures, now: Date()
        ))
        let available = items.filter(\.isAvailable).count

        Page {
            PageHeader(title: "AI学習アドバイザー", subtitle: "あなたの学習記録から計算した傾向にもとづいて提案します。") {
                Button { model.reload() } label: { Label("再読み込み", systemImage: "arrow.clockwise") }
            }

            Card {
                HStack(alignment: .top, spacing: 16) {
                    Image(systemName: available > 0 ? "sparkles" : "hourglass")
                        .font(.system(size: 30))
                        .foregroundStyle(available > 0 ? Theme.brand : .orange)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(available > 0 ? "\(items.count)項目中 \(available)項目を分析できました" : "データ不足のため、まだアドバイスはできません")
                            .font(.title3.weight(.semibold))
                        Text("アドバイスは保存された記録から統計的に計算したもので、文章を生成する AI は使っていません。データが足りない項目は断定せず「データ不足」と表示します。基準の数値は研究開始時の仮の値です。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: Theme.spacing), GridItem(.flexible())], alignment: .leading, spacing: Theme.spacing) {
                ForEach(items.filter { $0.kind != .suggestions }) { item in
                    AdviceCard(item: item)
                }
            }

            if let suggestions = items.first(where: { $0.kind == .suggestions }) {
                AdviceCard(item: suggestions)
            }

            DeclinePatternCard()

            PersonalModelCard()
        }
        .onAppear { model.reload() }
    }
}

private struct AdviceCard: View {
    let item: AdviceItem

    var body: some View {
        Card(title: item.title, symbol: item.symbol) {
            VStack(alignment: .leading, spacing: 10) {
                if let body = item.body {
                    Text(body)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(Array(item.actions.enumerated()), id: \.offset) { index, action in
                        HStack(alignment: .top, spacing: 8) {
                            Text("\(index + 1)")
                                .font(.caption.weight(.bold))
                                .frame(width: 20, height: 20)
                                .background(Theme.brand.opacity(0.15), in: Circle())
                                .foregroundStyle(Theme.brand)
                            Text(action)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                } else {
                    Label("データ不足", systemImage: "hourglass")
                        .font(.headline)
                        .foregroundStyle(.orange)
                }
                Text(item.basis)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// 経過時間ごとの FMI の変化（集中状態の変化パターン）。
private struct DeclinePatternCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Card(title: "集中状態の変化パターン", subtitle: "学習開始（最初の\(DeclineAnalyzer.baselineMinutes)分）と比べた、経過時間ごとの FMI の変化", symbol: "waveform.path.ecg") {
            if let pattern = model.declinePattern {
                Chart {
                    RuleMark(y: .value("基準", 0))
                        .foregroundStyle(.secondary.opacity(0.5))
                    ForEach(pattern.bins) { bin in
                        BarMark(
                            x: .value("経過（分）", "\(bin.minute)〜\(bin.minute + DeclineAnalyzer.binMinutes)分"),
                            y: .value("変化", bin.meanChange)
                        )
                        .foregroundStyle(bin.meanChange <= -DeclineAnalyzer.declineThreshold ? Color.orange : Theme.brand)
                        .annotation(position: bin.meanChange < 0 ? .bottom : .top) {
                            Text("\(bin.sessionCount)回").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
                .chartYAxisLabel("FMI の差")
                .frame(height: 180)
                Text("オレンジは開始直後より \(Int(DeclineAnalyzer.declineThreshold)) 以上低い区間です。棒の下の数字は集計に使ったセッション数です。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                EmptyStateView(
                    symbol: "waveform.path.ecg",
                    title: "データ不足",
                    message: "推定値のある\(DeclineAnalyzer.minimumSessionMinutes)分以上のセッションが\(DeclineAnalyzer.minimumSessions)回たまると表示します。",
                    minHeight: 140
                )
            }
        }
    }
}

/// 個人モデルの状態と、共通モデルとの比較。
private struct PersonalModelCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Card(title: "個人モデル", subtitle: "あなたの自己評価に合わせて V・P・R の重みを調整したモデル", symbol: "person.crop.circle.badge.checkmark") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("使用中のモデル").font(.caption).foregroundStyle(.secondary)
                        Text(model.activePersonalModel == nil ? "共通モデル" : "個人モデル")
                            .font(.title3.weight(.semibold))
                        Text(weightsText(model.fmiConfiguration))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if model.activePersonalModel != nil {
                        Button("共通モデルに戻す") { model.deactivatePersonalModel() }
                    }
                    Button("学習・検証する") { model.retrainPersonalModel() }
                        .disabled(model.personalEvaluation?.outcome == .insufficientData)
                }

                Divider()

                if let evaluation = model.personalEvaluation {
                    switch evaluation.outcome {
                    case .insufficientData:
                        requirement("自己評価のあるセッション", evaluation.sampleCount, PersonalModelTrainer.minimumSessions)
                        requirement("学習した日数（別の日で検証するため）", evaluation.dayCount, PersonalModelTrainer.minimumDays)
                        Text("データが少ないうちは個人モデルを使わず、共通モデルで計算します。セッション終了時に集中度の自己評価を記録すると、ここに反映されます。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    case .noVariance:
                        Text("自己評価がすべて同じため、どの重みが合うかを比べられません。共通モデルを使い続けます。")
                            .foregroundStyle(.secondary)
                    case .evaluated:
                        HStack(spacing: 24) {
                            MetricView(label: "個人モデルの一致度", value: evaluation.personalScore.map { String(format: "%.2f", $0) })
                            MetricView(label: "共通モデルの一致度", value: evaluation.commonScore.map { String(format: "%.2f", $0) })
                            MetricView(label: "検証に使ったセッション", value: "\(evaluation.sampleCount)", unit: "回")
                        }
                        Text(verdict(evaluation))
                            .fixedSize(horizontal: false, vertical: true)
                        Text("一致度は、1日ずつ取り除いて残りの日で学習し、取り除いた日のセッションの FMI と自己評価の相関（-1〜1）を求めたものです。個人モデルは共通モデルより \(String(format: "%.1f", PersonalModelTrainer.activationMargin)) 以上高く、かつ \(String(format: "%.1f", PersonalModelTrainer.minimumScore)) 以上の場合だけ使います。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func requirement(_ title: String, _ current: Int, _ required: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: current >= required ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(current >= required ? .green : .secondary)
                Text(title)
                Spacer()
                Text("\(current) / \(required)").monospacedDigit().foregroundStyle(.secondary)
            }
            ProgressView(value: min(1, Double(current) / Double(required)))
                .tint(current >= required ? .green : Theme.brand)
        }
    }

    private func verdict(_ evaluation: PersonalModelEvaluation) -> String {
        if evaluation.shouldActivate, let weights = evaluation.weights {
            return "別の日のデータでも、個人モデルのほうが自己評価とよく一致しました（重み V \(Int((weights.camera * 100).rounded()))%・P \(Int((weights.pc * 100).rounded()))%・R \(Int((weights.rhythm * 100).rounded()))%）。"
        }
        return "個人モデルは共通モデルより明らかに良いとは言えないため、共通モデルを使います。"
    }

    private func weightsText(_ c: FMIConfiguration) -> String {
        "V \(Int((c.cameraWeight * 100).rounded()))%・P \(Int((c.pcWeight * 100).rounded()))%・R \(Int((c.rhythmWeight * 100).rounded()))%"
    }
}
