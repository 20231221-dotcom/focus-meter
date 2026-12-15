import AppKit
import Charts
import FocusMeterCore
import SwiftUI

/// 入力監視の許可を求める前に、目的と取得しない情報を説明するシート。
struct InputMonitoringPermissionSheet: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "keyboard")
                    .font(.system(size: 30))
                    .foregroundStyle(Theme.brand)
                VStack(alignment: .leading, spacing: 2) {
                    Text("キーボード・マウスの操作回数について").font(.title2.weight(.bold))
                    Text("「入力監視」の許可が必要です。").foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                bullet("checkmark.circle.fill", .green, "記録するのは、10秒ごとのキー押下・クリック・スクロールの「回数」と、マウスが動いた秒数だけです。")
                bullet("xmark.circle.fill", .red, "押したキーの種類、入力した文字、パスワード、メッセージ本文、クリックした場所は取得しません。")
                bullet("checkmark.circle.fill", .green, "学習中（一時停止中を除く）だけ数えます。")
                bullet("info.circle.fill", .blue, "アプリの切り替えと最後の操作からの時間は、この許可が無くても記録します。")
            }

            Text("「続ける」を押すと macOS の確認が表示され、システム設定の「入力監視」が開きます。一覧の FOCUS METER をオンにしてください。オンにした後、アプリの再起動が必要な場合があります。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Button("今は使わない") { model.isShowingInputMonitoringExplanation = false }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("続ける") { model.requestInputMonitoringAccess() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.brand)
            }
        }
        .padding(28)
        .frame(width: 540)
    }

    private func bullet(_ symbol: String, _ color: Color, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(color)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// 入力監視が許可されていないときの案内。
struct InputMonitoringNotice: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if !model.inputMonitoringGranted {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "info.circle").foregroundStyle(.blue)
                VStack(alignment: .leading, spacing: 4) {
                    Text("キーボード・マウスの操作回数は「入力監視」の許可が無いため記録していません。")
                    if model.hasRequestedInputMonitoring {
                        Text("システム設定で許可した場合は、FOCUS METER を再起動すると反映されます。")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.caption)
                Spacer()
                Button("許可について…") { model.showInputMonitoringExplanation() }
                    .controlSize(.small)
            }
            .padding(10)
            .background(Color.blue.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
        }
    }
}

/// 前面アプリの表示（対象・対象外のラベル付き）。
struct FrontmostAppLabel: View {
    let live: PCLiveState?

    var body: some View {
        if let live, let bundleID = live.frontmostBundleID {
            HStack(spacing: 8) {
                TargetAppLabel(app: TargetApp(bundleIdentifier: bundleID, name: AppCatalog.displayName(for: bundleID)))
                switch live.isTargetApp {
                case .some(true): tag("学習対象", .green)
                case .some(false): tag("対象外", .orange)
                case .none: EmptyView()
                }
            }
        } else {
            Text("—").foregroundStyle(.tertiary)
        }
    }

    private func tag(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(color.opacity(0.14), in: Capsule())
            .foregroundStyle(color)
    }
}

enum PCFormat {
    static func count(_ value: Int?) -> String? { value.map(String.init) }
    static func seconds(_ value: Double?) -> String? { value.map { String(format: "%.0f", $0) } }
}

/// リアルタイム分析画面の PC 操作領域。
struct PCActivityCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let latest = model.recentPCFeatures.last
        let live = model.pcLive
        let hasTargets = !(model.activeSession?.plan.targetApps.isEmpty ?? true)
        Card(title: "PC操作特徴量", subtitle: "直近10秒の集計値。入力した文字は取得しません。", symbol: "cursorarrow.motionlines") {
            HStack {
                StatusBadge(status: model.pcActivityStatus)
                Spacer()
            }
            if model.pcActivityStatus != .active {
                Text(model.pcActivityStatus.detail).font(.caption).foregroundStyle(.secondary)
            }

            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("いま前面にあるアプリ").font(.caption).foregroundStyle(.secondary)
                    FrontmostAppLabel(live: live)
                }
                MetricView(label: "最後の操作から", value: PCFormat.seconds(live?.idleSeconds), unit: "秒")
                MetricView(label: "アプリ切り替え（セッション累計）", value: live.map { "\($0.sessionSwitchCount)" }, unit: "回")
            }

            Divider()

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .topLeading), count: 4), alignment: .leading, spacing: 14) {
                MetricView(
                    label: "学習対象アプリの割合", value: CameraFormat.percent(latest?.targetAppRatio), unit: "%",
                    placeholder: hasTargets ? "データ取得待ち" : "学習対象アプリ未設定"
                )
                MetricView(label: "アプリ切り替え", value: PCFormat.count(latest?.appSwitchCount), unit: "回/10秒")
                MetricView(
                    label: "対象外への切り替え", value: hasTargets ? PCFormat.count(latest?.nonTargetSwitchCount) : nil, unit: "回/10秒",
                    placeholder: hasTargets ? "データ取得待ち" : "学習対象アプリ未設定"
                )
                MetricView(label: "操作のあった時間", value: PCFormat.count(latest?.activeInputSeconds), unit: "秒/10秒")
                MetricView(label: "キーボード操作", value: PCFormat.count(latest?.keyEventCount), unit: "回/10秒",
                           placeholder: inputPlaceholder(latest))
                MetricView(label: "クリック", value: PCFormat.count(latest?.mouseClickCount), unit: "回/10秒",
                           placeholder: inputPlaceholder(latest))
                MetricView(label: "スクロール", value: PCFormat.count(latest?.scrollEventCount), unit: "回/10秒",
                           placeholder: inputPlaceholder(latest))
                MetricView(label: "最長の無操作時間", value: PCFormat.seconds(latest?.maxIdleSeconds), unit: "秒")
            }

            InputMonitoringNotice()

            AppUsageList(usage: live?.appUsage ?? [:], targets: Set(model.activeSession?.plan.targetApps.map(\.bundleIdentifier) ?? []))
        }
    }

    private func inputPlaceholder(_ latest: PCFeature?) -> String {
        if !model.inputMonitoringGranted { return "入力監視の許可が必要" }
        return latest == nil ? "データ取得待ち" : "次の10秒から記録"
    }
}

/// セッション中の前面アプリ別の使用時間。
struct AppUsageList: View {
    let usage: [String: TimeInterval]
    let targets: Set<String>

    var body: some View {
        let items = usage.filter { $0.value >= 1 }.sorted { $0.value > $1.value }.prefix(6)
        if !items.isEmpty {
            let total = max(1, usage.values.reduce(0, +))
            VStack(alignment: .leading, spacing: 8) {
                Text("アプリ別の使用時間（このセッション）").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ForEach(Array(items), id: \.key) { bundleID, seconds in
                    HStack(spacing: 10) {
                        TargetAppLabel(app: TargetApp(bundleIdentifier: bundleID, name: AppCatalog.displayName(for: bundleID)))
                            .frame(width: 260, alignment: .leading)
                        GeometryReader { geo in
                            RoundedRectangle(cornerRadius: 3)
                                .fill(targets.contains(bundleID) ? Theme.brand : Color.secondary.opacity(0.4))
                                .frame(width: geo.size.width * seconds / total)
                        }
                        .frame(height: 8)
                        Text(Format.clock(seconds)).monospacedDigit().font(.caption).foregroundStyle(.secondary)
                            .frame(width: 60, alignment: .trailing)
                    }
                }
            }
        }
    }
}

/// ダッシュボードの PC 操作カード。
struct PCSummaryCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Card(title: "PC操作分析", symbol: "cursorarrow.motionlines") {
            VStack(alignment: .leading, spacing: 8) {
                StatusBadge(status: model.pcActivityStatus)
                if model.pcActivityStatus == .active || model.pcActivityStatus == .waitingForData {
                    FrontmostAppLabel(live: model.pcLive)
                    HStack(spacing: 14) {
                        MetricView(label: "最後の操作から", value: PCFormat.seconds(model.pcLive?.idleSeconds), unit: "秒")
                        MetricView(label: "切り替え", value: model.pcLive.map { "\($0.sessionSwitchCount)" }, unit: "回")
                    }
                    if !model.inputMonitoringGranted {
                        Text("キーボード・マウスの回数は未許可")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text(model.pcActivityStatus.detail)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}
