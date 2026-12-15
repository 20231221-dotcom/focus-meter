import FocusMeterCore
import SwiftUI

struct SessionSetupView: View {
    @Environment(AppModel.self) private var model
    @State private var runningApps: [TargetApp] = []

    private static let durationPresets: [Int] = [25, 50, 90, 120]

    var body: some View {
        @Bindable var model = model
        Page {
            PageHeader(title: "学習セッション設定", subtitle: "学習を始める前に、内容と分析対象を設定します。")

            if model.activeSession != nil {
                Label("進行中のセッションがあります。新しいセッションは、現在のセッションを終了してから開始できます。", systemImage: "info.circle")
                    .font(.callout)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.brand.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            }

            Card(title: "学習内容", symbol: "book.closed") {
                VStack(alignment: .leading, spacing: 14) {
                    LabeledField("科目・学習内容") {
                        TextField("例：数学 ― 微分の演習", text: $model.draftPlan.subject)
                            .textFieldStyle(.roundedBorder)
                    }
                    LabeledField("学習目標（任意）") {
                        TextField("例：問題集 p.40〜48 を解き終える", text: $model.draftPlan.goal, axis: .vertical)
                            .lineLimit(2...4)
                            .textFieldStyle(.roundedBorder)
                    }
                }
            }

            Card(title: "学習スタイル", subtitle: "スタイルに応じて、PC操作の評価方法を変えます。", symbol: "square.grid.2x2") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 12)], spacing: 12) {
                    ForEach(LearningStyle.allCases) { style in
                        StyleTile(style: style, isSelected: model.draftPlan.learningStyle == style) {
                            model.draftPlan.learningStyle = style
                        }
                    }
                }
                Text(model.draftPlan.learningStyle.expectedPCActivity)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Card(title: "学習予定時間", symbol: "clock") {
                HStack(spacing: 16) {
                    let minutes = Binding<Int>(
                        get: { Int(model.draftPlan.plannedDuration / 60) },
                        set: { model.draftPlan.plannedDuration = TimeInterval($0 * 60) }
                    )
                    Stepper(value: minutes, in: 5...480, step: 5) {
                        Text(Format.duration(model.draftPlan.plannedDuration))
                            .font(.system(size: 24, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .frame(minWidth: 120, alignment: .leading)
                    }
                    Spacer()
                    ForEach(Self.durationPresets, id: \.self) { preset in
                        Button("\(preset)分") { minutes.wrappedValue = preset }
                            .buttonStyle(.bordered)
                    }
                }
            }

            Card(
                title: "学習対象アプリ",
                subtitle: "ここで選んだアプリを使っている時間を「学習中」として扱います。",
                symbol: "macwindow.on.rectangle"
            ) {
                TargetAppPicker(selection: $model.draftPlan.targetApps, runningApps: runningApps)
            }

            HStack {
                Spacer()
                Button {
                    model.startSession(plan: model.draftPlan)
                } label: {
                    Label("この設定で学習を開始", systemImage: "play.fill")
                        .padding(.horizontal, 10)
                }
                .controlSize(.large)
                .buttonStyle(.borderedProminent)
                .tint(Theme.brand)
                .disabled(model.activeSession != nil || model.draftPlan.subject.trimmingCharacters(in: .whitespaces).isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .onAppear { runningApps = AppCatalog.runningApps() }
    }
}

private struct LabeledField<Content: View>: View {
    let label: String
    @ViewBuilder var content: Content

    init(_ label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.callout.weight(.medium))
            content
        }
    }
}

private struct StyleTile: View {
    let style: LearningStyle
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: style.symbolName)
                    .font(.system(size: 16, weight: .medium))
                    .frame(width: 24)
                Text(style.displayName)
                    .font(.callout.weight(.medium))
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                }
            }
            .padding(12)
            .foregroundStyle(isSelected ? Theme.brand : .primary)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? Theme.brand.opacity(0.1) : Color.primary.opacity(0.03))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isSelected ? Theme.brand : Color.primary.opacity(0.08), lineWidth: isSelected ? 1.5 : 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// 分析対象アプリの選択。起動中のアプリと、Finder から追加したアプリを表示する。
struct TargetAppPicker: View {
    @Environment(AppModel.self) private var model
    @Binding var selection: [TargetApp]
    let runningApps: [TargetApp]

    private var candidates: [TargetApp] {
        var seen = Set<String>()
        return (selection + runningApps).filter { seen.insert($0.bundleIdentifier).inserted }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if candidates.isEmpty {
                Text("候補のアプリがありません。「アプリを追加…」から選んでください。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), alignment: .leading)], alignment: .leading, spacing: 8) {
                    ForEach(candidates) { app in
                        Toggle(isOn: binding(for: app)) {
                            TargetAppLabel(app: app)
                        }
                        .toggleStyle(.checkbox)
                    }
                }
            }
            HStack {
                Button {
                    do {
                        for app in try AppCatalog.pickApplications()
                        where !selection.contains(where: { $0.bundleIdentifier == app.bundleIdentifier }) {
                            selection.append(app)
                        }
                    } catch {
                        model.report("アプリを追加できませんでした", error)
                    }
                } label: {
                    Label("アプリを追加…", systemImage: "plus")
                }
                Spacer()
                Text("\(selection.count) 件選択中")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func binding(for app: TargetApp) -> Binding<Bool> {
        Binding(
            get: { selection.contains { $0.bundleIdentifier == app.bundleIdentifier } },
            set: { isOn in
                if isOn {
                    if !selection.contains(where: { $0.bundleIdentifier == app.bundleIdentifier }) { selection.append(app) }
                } else {
                    selection.removeAll { $0.bundleIdentifier == app.bundleIdentifier }
                }
            }
        )
    }
}
