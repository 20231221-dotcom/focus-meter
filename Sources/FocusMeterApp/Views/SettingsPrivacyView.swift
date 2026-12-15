import AppKit
import FocusMeterCore
import SwiftUI
import UniformTypeIdentifiers

struct SettingsPrivacyView: View {
    @Environment(AppModel.self) private var model
    @State private var permissionStates: [PrivacyPermission: PermissionState] = [:]
    @State private var isConfirmingDelete = false
    @State private var runningApps: [TargetApp] = []

    var body: some View {
        Page {
            PageHeader(title: "設定・プライバシー", subtitle: "分析はすべてこのMacの中で行い、外部には送信しません。")

            MasterSwitchCard()

            DemoModeCard()

            Card(
                title: "macOSの権限",
                subtitle: "各機能を使う前に、目的を説明してから許可をお願いします。権限が無い機能は自動的に無効になります。",
                symbol: "hand.raised"
            ) {
                VStack(spacing: 0) {
                    ForEach(PrivacyPermission.allCases) { permission in
                        PermissionRow(permission: permission, state: permissionStates[permission] ?? .unknown)
                        if permission != PrivacyPermission.allCases.last { Divider().padding(.vertical, 10) }
                    }
                }
                HStack {
                    Spacer()
                    Button { refreshPermissions() } label: { Label("状態を更新", systemImage: "arrow.clockwise") }
                }
            }

            AnalysisTogglesCard()

            Card(
                title: "分析対象アプリ（初期設定）",
                subtitle: "新しい学習セッションで最初から選択されるアプリです。",
                symbol: "macwindow.on.rectangle"
            ) {
                TargetAppPicker(
                    selection: Binding(
                        get: { model.settings.defaultTargetApps },
                        set: { apps in model.updateSettings { $0.defaultTargetApps = apps } }
                    ),
                    runningApps: runningApps
                )
            }

            DataCard(isConfirmingDelete: $isConfirmingDelete)
        }
        .onAppear {
            refreshPermissions()
            runningApps = AppCatalog.runningApps()
            model.reload()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // システム設定で権限を変えて戻ってきたときに状態を更新する。
            refreshPermissions()
        }
    }

    private func refreshPermissions() {
        model.refreshCameraAuthorization()
        permissionStates = Dictionary(uniqueKeysWithValues: PrivacyPermission.allCases.map { ($0, $0.currentState) })
    }
}

// MARK: - 全停止スイッチ

private struct MasterSwitchCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let enabled = model.settings.analysisEnabled
        Card {
            HStack(spacing: 16) {
                Image(systemName: enabled ? "waveform.path.ecg" : "pause.circle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(enabled ? Theme.brand : .orange)
                VStack(alignment: .leading, spacing: 4) {
                    Text(enabled ? "分析機能は有効です" : "すべての分析機能を停止しています")
                        .font(.headline)
                    Text(enabled
                        ? "停止すると、カメラ・PC操作・画面の分析をすぐにすべて止めます。学習時間の記録は続きます。"
                        : "カメラ・PC操作・画面の分析は行いません。学習時間の記録のみ行います。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if enabled {
                    Button(role: .destructive) { model.stopAllAnalysis() } label: {
                        Label("すべての分析機能を停止", systemImage: "stop.circle")
                    }
                    .controlSize(.large)
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                } else {
                    Button { model.resumeAnalysis() } label: { Label("分析を再開", systemImage: "play.circle") }
                        .controlSize(.large)
                }
            }
        }
    }
}

// MARK: - 権限

private struct PermissionRow: View {
    @Environment(AppModel.self) private var model
    let permission: PrivacyPermission
    let state: PermissionState

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: permission.symbolName)
                .font(.system(size: 18))
                .frame(width: 28)
                .foregroundStyle(Theme.brand)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(permission.title).font(.body.weight(.semibold))
                    PermissionStateBadge(state: state)
                }
                Text(permission.purpose)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(permission.isImplemented
                    ? "学習セッション中（一時停止中を除く）だけ使用します。"
                    : "この権限を使う機能（画面分析）はまだ実装していません。現在このアプリは許可を要求しません。")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            if permission == .camera, state == .notDetermined {
                Button("許可をリクエスト…") { model.showCameraExplanation() }
            } else if permission == .inputMonitoring, state != .granted {
                Button("許可をリクエスト…") { model.showInputMonitoringExplanation() }
            } else {
                Button("システム設定を開く") { permission.openSystemSettings() }
            }
        }
    }
}

private struct PermissionStateBadge: View {
    let state: PermissionState

    var body: some View {
        let color: Color = switch state {
        case .granted: .green
        case .denied, .restricted: .red
        case .notDetermined, .notGranted, .unknown: .secondary
        }
        Text(state.title)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(color.opacity(0.12), in: Capsule())
            .foregroundStyle(color)
    }
}

// MARK: - 分析機能ごとのオン・オフ

private struct AnalysisTogglesCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Card(title: "分析機能", symbol: "switch.2") {
            VStack(alignment: .leading, spacing: 12) {
                toggle(
                    "カメラ分析", detail: "顔・頭部の向き、視線、姿勢",
                    value: \.cameraAnalysisEnabled
                )
                toggle(
                    "PC操作分析", detail: "前面アプリ、切り替え回数、操作回数、最後の操作からの時間",
                    value: \.pcActivityAnalysisEnabled
                )
                toggle(
                    "画面分析（任意）", detail: "画面の種類の判定。プライバシーに配慮し初期状態は無効です（未実装）",
                    value: \.screenAnalysisEnabled
                )
            }
            .disabled(!model.settings.analysisEnabled)
            if !model.settings.analysisEnabled {
                Text("すべての分析機能を停止中のため変更できません。")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }

    private func toggle(_ title: String, detail: String, value: WritableKeyPath<UserSettings, Bool>) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Toggle(title, isOn: Binding(
                get: { model.settings[keyPath: value] },
                set: { newValue in model.updateSettings { $0[keyPath: value] = newValue } }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
        }
    }
}

// MARK: - データ

private struct DataCard: View {
    @Environment(AppModel.self) private var model
    @Binding var isConfirmingDelete: Bool

    var body: some View {
        Card(
            title: "保存データ",
            subtitle: "10秒単位の数値の特徴量だけを保存します。映像・入力した文字・画面の画像は保存しません。",
            symbol: "externaldrive"
        ) {
            if let summary = model.dataSummary {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), alignment: .leading, spacing: 14) {
                    MetricView(label: "学習セッション", value: "\(summary.sessionCount)", unit: "件")
                    MetricView(label: "カメラ特徴量", value: "\(summary.cameraFeatureCount)", unit: "件")
                    MetricView(label: "PC操作特徴量", value: "\(summary.pcFeatureCount)", unit: "件")
                    MetricView(label: "FMI記録", value: "\(summary.focusScoreCount)", unit: "件")
                    MetricView(label: "自己評価", value: "\(summary.selfReportCount)", unit: "件")
                    MetricView(label: "学習成果", value: "\(summary.learningResultCount)", unit: "件")
                    MetricView(label: "個人モデル", value: "\(summary.personalModelCount)", unit: "件")
                    MetricView(label: "ファイルサイズ", value: summary.fileSizeBytes.map(Format.bytes))
                }
            }

            if let url = model.databaseURL {
                HStack {
                    Text(url.path)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("Finderで表示") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                }
            }

            Divider()

            HStack {
                Button { export() } label: { Label("データをエクスポート（JSON）…", systemImage: "square.and.arrow.up") }
                Spacer()
                Button(role: .destructive) { isConfirmingDelete = true } label: { Label("データを削除…", systemImage: "trash") }
                    .disabled(model.activeSession != nil)
            }
            if model.activeSession != nil {
                Text("学習セッションの進行中はデータを削除できません。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .confirmationDialog("保存データを削除しますか？", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("学習データをすべて削除", role: .destructive) { model.deleteAllData(includingSettings: false) }
            Button("学習データと設定をすべて削除", role: .destructive) { model.deleteAllData(includingSettings: true) }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("削除したデータは元に戻せません。必要な場合は先にエクスポートしてください。")
        }
    }

    private func export() {
        let panel = NSSavePanel()
        panel.title = "学習データをエクスポート"
        panel.allowedContentTypes = [.json]
        let stamp = Date().formatted(.iso8601.year().month().day())
        panel.nameFieldStringValue = model.isDemoMode ? "FocusMeter-DEMO-export-\(stamp).json" : "FocusMeter-export-\(stamp).json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.exportData(to: url)
    }
}

// MARK: - デモデータ

private struct DemoModeCard: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Card(title: "デモデータ", subtitle: "発表や操作説明のために、約3週間分の架空の学習記録を表示します。", symbol: "theatermasks") {
            VStack(alignment: .leading, spacing: 10) {
                Text("デモデータは実際の記録とは別のファイル（demo.sqlite）に作るため、あなたの記録は変更されません。表示中はすべての画面に「デモデータ」と表示し、学習セッションの記録はできません。アプリを再起動すると、実際の記録の表示に戻ります。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    if model.isDemoMode {
                        Button { model.setDemoMode(false) } label: { Label("デモデータの表示を終了", systemImage: "xmark.circle") }
                            .buttonStyle(.borderedProminent)
                            .tint(.orange)
                    } else {
                        Button { model.setDemoMode(true) } label: { Label("デモデータを表示", systemImage: "play.rectangle") }
                            .disabled(model.activeSession?.state == .running)
                    }
                    Spacer()
                }
                if !model.isDemoMode, model.activeSession?.state == .running {
                    Text("学習中は切り替えできません。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}
