import AppKit
import FocusMeterCore
import UniformTypeIdentifiers

/// 分析対象アプリを選ぶための候補一覧。
/// ここでは起動中アプリの名前と Bundle ID を読むだけで、利用状況の記録は行わない（記録は Phase 3）。
@MainActor
enum AppCatalog {
    /// Dock に表示される起動中のアプリ（自分自身を除く）。
    static func runningApps() -> [TargetApp] {
        let ownID = Bundle.main.bundleIdentifier
        let apps = NSWorkspace.shared.runningApplications.compactMap { app -> TargetApp? in
            guard app.activationPolicy == .regular,
                  let bundleID = app.bundleIdentifier, bundleID != ownID else { return nil }
            return TargetApp(bundleIdentifier: bundleID, name: app.localizedName ?? bundleID)
        }
        var seen = Set<String>()
        return apps.filter { seen.insert($0.bundleIdentifier).inserted }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Bundle ID からアプリの表示名を求める（見つからなければ Bundle ID）。
    static func displayName(for bundleID: String) -> String {
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
           let name = running.localizedName {
            return name
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        return bundleID
    }

    static func icon(for app: TargetApp) -> NSImage? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleIdentifier) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    enum PickError: LocalizedError {
        case noBundleIdentifier(String)
        var errorDescription: String? {
            switch self {
            case let .noBundleIdentifier(name): "「\(name)」からアプリの識別子を読み取れませんでした。"
            }
        }
    }

    /// Finder のパネルでアプリを選ぶ。キャンセル時は空配列。
    static func pickApplications() throws -> [TargetApp] {
        let panel = NSOpenPanel()
        panel.title = "分析対象アプリを選択"
        panel.prompt = "追加"
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK else { return [] }
        return try panel.urls.map { url in
            guard let bundle = Bundle(url: url), let bundleID = bundle.bundleIdentifier else {
                throw PickError.noBundleIdentifier(url.lastPathComponent)
            }
            let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? url.deletingPathExtension().lastPathComponent
            return TargetApp(bundleIdentifier: bundleID, name: name)
        }
    }
}
