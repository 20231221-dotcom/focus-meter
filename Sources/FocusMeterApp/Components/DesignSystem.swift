import AppKit
import FocusMeterCore
import SwiftUI

// MARK: - 色・余白

enum Theme {
    /// ブランドカラー（落ち着いたインディゴ）。
    static let brand = Color(red: 0.33, green: 0.38, blue: 0.93)
    static let brandSecondary = Color(red: 0.20, green: 0.72, blue: 0.78)
    static let cardBackground = Color(nsColor: .controlBackgroundColor)
    static let pageBackground = Color(nsColor: .windowBackgroundColor)
    static let cardRadius: CGFloat = 14
    static let pagePadding: CGFloat = 28
    static let spacing: CGFloat = 20
}

// MARK: - 書式

enum Format {
    /// 例: 1:05:09 / 05:09
    static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }

    /// 例: 2時間5分 / 45分 / 0分
    static func duration(_ seconds: TimeInterval) -> String {
        let minutes = max(0, Int((seconds / 60).rounded(.down)))
        let h = minutes / 60, m = minutes % 60
        if h > 0 { return m > 0 ? "\(h)時間\(m)分" : "\(h)時間" }
        return "\(m)分"
    }

    static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }

    static let dateTime: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ja_JP")
        f.dateFormat = "M月d日(E) H:mm"
        return f
    }()
}

// MARK: - カード

struct Card<Content: View>: View {
    var title: String?
    var subtitle: String?
    var symbol: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let title {
                HStack(spacing: 8) {
                    if let symbol {
                        Image(systemName: symbol)
                            .foregroundStyle(Theme.brand)
                            .font(.system(size: 13, weight: .semibold))
                    }
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 0)
                }
                if let subtitle {
                    Text(subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, -8)
                }
            }
            content
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.cardBackground, in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06))
        )
        .shadow(color: .black.opacity(0.04), radius: 6, y: 2)
    }
}

// MARK: - 状態バッジ

struct StatusBadge: View {
    let status: AnalysisModuleStatus

    private var color: Color {
        switch status {
        case .active: .green
        case .waitingForData, .idle: .blue
        case .permissionRequired: .orange
        case .failed: .red
        case .disabledByUser, .notImplemented: .secondary
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(status.title)
                .font(.caption.weight(.semibold))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(color.opacity(0.12), in: Capsule())
        .foregroundStyle(color == .secondary ? Color.secondary : color)
    }
}

struct SessionStateBadge: View {
    let state: SessionState?

    var body: some View {
        let (title, color): (String, Color) = switch state {
        case .running: ("学習中", .green)
        case .paused: ("一時停止中", .orange)
        case .planned, .finished, .none: ("セッションなし", .secondary)
        }
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(title).font(.callout.weight(.semibold))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(color.opacity(0.12), in: Capsule())
    }
}

// MARK: - 指標

/// 値が無いときは「—」と理由を表示する（架空の値は出さない）。
struct MetricView: View {
    let label: String
    let value: String?
    var unit: String?
    var placeholder: String = "データ取得待ち"

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            if let value {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(value)
                        .font(.system(size: 22, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    if let unit {
                        Text(unit).font(.caption).foregroundStyle(.secondary)
                    }
                }
            } else {
                Text("—")
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .foregroundStyle(.tertiary)
                Text(placeholder)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// データが無い領域に表示する空状態。
struct EmptyStateView: View {
    let symbol: String
    let title: String
    let message: String
    var minHeight: CGFloat = 160

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(.tertiary)
            Text(title)
                .font(.callout.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(message)
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: minHeight)
        .padding(.horizontal, 20)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .foregroundStyle(Color.primary.opacity(0.12))
        )
    }
}

// MARK: - FMI ゲージ

/// FMI を大きな数字とリングで表示する。値が無い場合は点線のリングと「—」。
struct FMIGauge: View {
    let value: Double?
    var size: CGFloat = 190

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.primary.opacity(0.07), lineWidth: 14)
            if let value {
                Circle()
                    .trim(from: 0, to: max(0, min(1, value / 100)))
                    .stroke(
                        AngularGradient(colors: [Theme.brandSecondary, Theme.brand], center: .center),
                        style: StrokeStyle(lineWidth: 14, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.6), value: value)
            } else {
                Circle()
                    .stroke(style: StrokeStyle(lineWidth: 2, dash: [3, 6]))
                    .foregroundStyle(Color.primary.opacity(0.2))
                    .padding(6)
            }
            VStack(spacing: 2) {
                Text("FMI")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(value.map { String(Int($0.rounded())) } ?? "—")
                    .font(.system(size: size * 0.32, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(value == nil ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
                Text("/ 100")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("FMI")
        .accessibilityValue(value.map { "\(Int($0.rounded()))" } ?? "データなし")
    }
}

// MARK: - 画面の共通レイアウト

struct PageHeader<Accessory: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 26, weight: .bold))
                if let subtitle {
                    Text(subtitle)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            accessory
        }
    }
}

extension PageHeader where Accessory == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

struct Page<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.spacing) {
                content
            }
            .padding(Theme.pagePadding)
            .frame(maxWidth: 1200, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.pageBackground)
    }
}

// MARK: - アプリアイコン付きの行

struct TargetAppLabel: View {
    let app: TargetApp

    var body: some View {
        HStack(spacing: 8) {
            if let icon = AppCatalog.icon(for: app) {
                Image(nsImage: icon).resizable().frame(width: 20, height: 20)
            } else {
                Image(systemName: "app.dashed").frame(width: 20, height: 20).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(app.name)
                Text(app.bundleIdentifier).font(.caption2).foregroundStyle(.tertiary)
            }
        }
    }
}
