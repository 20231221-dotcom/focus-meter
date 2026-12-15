import AppKit
import SwiftUI

@main
struct FocusMeterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("FOCUS METER", id: "main") {
            ContentView()
                .environment(appDelegate.model)
                .frame(minWidth: 980, minHeight: 680)
        }
        .defaultSize(width: 1180, height: 800)
        .commands {
            SessionCommands(model: appDelegate.model)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Swift Package から直接実行した場合でも Dock とメニューバーに表示されるようにする。
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {
        // 終了時に学習中のセッションを一時停止して保存し、アプリが閉じている時間を学習時間に含めない。
        model.pauseForTermination()
    }
}

/// メニューバーの「学習」メニュー。
struct SessionCommands: Commands {
    let model: AppModel

    var body: some Commands {
        CommandMenu("学習") {
            Button("新しい学習セッション…") { model.selection = .sessionSetup }
                .keyboardShortcut("n")
                .disabled(model.activeSession != nil)
            Divider()
            Button("一時停止") { model.pauseSession() }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(model.activeSession?.state != .running)
            Button("再開") { model.resumeSession() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(model.activeSession?.state != .paused)
            Button("セッションを終了…") { model.isConfirmingFinish = true }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(model.activeSession == nil)
        }
    }
}
