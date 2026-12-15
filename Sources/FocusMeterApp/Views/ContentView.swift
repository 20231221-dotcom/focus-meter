import AppKit
import FocusMeterCore
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Group {
            if let error = model.storeOpenError {
                StoreErrorView(message: error)
            } else {
                NavigationSplitView {
                    Sidebar()
                        .navigationSplitViewColumnWidth(min: 210, ideal: 230, max: 280)
                } detail: {
                    VStack(spacing: 0) {
                        if model.isDemoMode { DemoBanner() }
                        detail(for: model.selection)
                    }
                    .navigationTitle(model.selection.title)
                }
            }
        }
        .sheet(isPresented: $model.isShowingCameraExplanation) {
            CameraPermissionSheet()
        }
        .sheet(isPresented: $model.isShowingInputMonitoringExplanation) {
            InputMonitoringPermissionSheet()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // システム設定で権限を変更して戻ってきたときに反映する。
            model.refreshCameraAuthorization()
            model.refreshInputMonitoring()
        }
        .alert(item: $model.presentedError) { error in
            Alert(title: Text(error.title), message: Text(error.message), dismissButton: .default(Text("OK")))
        }
        .sheet(isPresented: $model.isConfirmingFinish) {
            FinishSessionSheet()
        }
    }

    @ViewBuilder
    private func detail(for screen: Screen) -> some View {
        switch screen {
        case .dashboard: DashboardView()
        case .sessionSetup: SessionSetupView()
        case .realtime: RealtimeAnalysisView()
        case .reports: ReportsView()
        case .advisor: AdvisorView()
        case .settings: SettingsPrivacyView()
        }
    }
}

private struct Sidebar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        List(selection: $model.selection) {
            Section {
                ForEach([Screen.dashboard, .sessionSetup, .realtime]) { screen in
                    Label(screen.title, systemImage: screen.symbolName).tag(screen)
                }
            }
            Section("振り返り") {
                ForEach([Screen.reports, .advisor]) { screen in
                    Label(screen.title, systemImage: screen.symbolName).tag(screen)
                }
            }
            Section {
                Label(Screen.settings.title, systemImage: Screen.settings.symbolName).tag(Screen.settings)
            }
        }
        .safeAreaInset(edge: .top) {
            HStack(spacing: 8) {
                Image(systemName: "scope")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.brand)
                VStack(alignment: .leading, spacing: 0) {
                    Text("FOCUS METER").font(.system(size: 14, weight: .heavy)).tracking(1.2)
                    Text("AIが、あなたの集中力を理解する。").font(.system(size: 9)).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .safeAreaInset(edge: .bottom) {
            SidebarSessionFooter()
        }
    }
}

/// サイドバー下部の、現在のセッション状態と分析停止状態の表示。
private struct SidebarSessionFooter: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !model.settings.analysisEnabled {
                Label("分析機能はすべて停止中", systemImage: "pause.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
            }
            if let session = model.activeSession {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    VStack(alignment: .leading, spacing: 2) {
                        SessionStateBadge(state: session.state)
                        Text(session.plan.subject).font(.caption).lineLimit(1)
                        Text(Format.clock(session.clock.activeDuration(now: context.date)))
                            .font(.system(.title3, design: .rounded).weight(.semibold))
                            .monospacedDigit()
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
    }
}

private struct StoreErrorView: View {
    let message: String

    var body: some View {
        ContentUnavailableView {
            Label("データベースを開けませんでした", systemImage: "externaldrive.badge.exclamationmark")
        } description: {
            Text("学習データを保存できないため、アプリを使用できません。\n\(message)")
        }
    }
}

/// デモデータの表示中、すべての画面の上部に表示する。
private struct DemoBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "theatermasks.fill")
            Text("デモデータを表示中です。架空の記録であり、実際の分析結果ではありません。")
                .font(.callout.weight(.medium))
            Spacer()
            Button("表示を終了") { model.setDemoMode(false) }
                .controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .foregroundStyle(.white)
        .background(Color.orange)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("デモデータを表示中。架空の記録です。")
    }
}
