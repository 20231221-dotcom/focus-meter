import FocusMeterCore
import SwiftUI

/// セッション終了時の振り返り。自己評価と学習成果は任意で、記録せずに終了することもできる。
struct FinishSessionSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var review = SessionReview()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("学習を振り返る")
                    .font(.title2.weight(.semibold))
                Text("自己評価と学習成果は、FMI が本人の感覚や成果と合っているかの検証と、個人モデルの学習に使います。どれも任意です。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            RatingRow(
                title: "集中できたと感じますか",
                lowLabel: "まったく", highLabel: "とても",
                selection: $review.focusRating
            )
            RatingRow(
                title: "疲れを感じますか",
                lowLabel: "まったく", highLabel: "とても",
                selection: $review.fatigueRating
            )

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("学習成果").font(.headline)
                    Spacer()
                    Button {
                        review.results.append(.init(value: 0))
                    } label: {
                        Label("追加", systemImage: "plus")
                    }
                    .disabled(review.results.count >= 4)
                }
                if review.results.isEmpty {
                    Text("問題数・正答率など。比較に使えるのは、正答率と「全体の数」を入れた成果です。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach($review.results) { $result in
                    ResultRow(result: $result) {
                        review.results.removeAll { $0.id == result.id }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("メモ").font(.headline)
                TextField("気づいたこと（任意）", text: $review.note, axis: .vertical)
                    .lineLimit(2...4)
                    .textFieldStyle(.roundedBorder)
            }

            if let problem = validationProblem {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            HStack {
                Button("キャンセル", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("記録せずに終了") {
                    dismiss()
                    model.finishSession()
                }
                Button("記録して終了") {
                    dismiss()
                    model.finishSession(review: review)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.brand)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
            }
            Text("終了したセッションは再開できません。")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(24)
        .frame(width: 520)
    }

    private var canSave: Bool {
        validationProblem == nil
            && (review.focusRating != nil || review.fatigueRating != nil || !review.results.isEmpty || !review.note.isEmpty)
    }

    private var validationProblem: String? {
        if review.fatigueRating != nil, review.focusRating == nil {
            return "疲労度を記録するときは、集中度の自己評価も選んでください。"
        }
        for result in review.results {
            if result.value < 0 { return "学習成果に負の値は入力できません。" }
            if result.kind == .correctRate, result.value > 100 { return "正答率は 0〜100 で入力してください。" }
            if let max = result.maxValue, result.kind.acceptsMaxValue {
                if max <= 0 { return "「全体の数」は 1 以上にしてください。" }
                if result.value > max { return "成果が「全体の数」を超えています。" }
            }
        }
        return nil
    }
}

private struct RatingRow: View {
    let title: String
    let lowLabel: String
    let highLabel: String
    @Binding var selection: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            HStack(spacing: 8) {
                Text(lowLabel).font(.caption).foregroundStyle(.secondary)
                ForEach(1...5, id: \.self) { value in
                    Button {
                        selection = selection == value ? nil : value
                    } label: {
                        Text("\(value)")
                            .font(.body.weight(.semibold))
                            .frame(width: 40, height: 30)
                            .background(
                                selection == value ? Theme.brand : Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 7)
                            )
                            .foregroundStyle(selection == value ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(title) \(value)")
                    .accessibilityAddTraits(selection == value ? .isSelected : [])
                }
                Text(highLabel).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct ResultRow: View {
    @Binding var result: SessionReview.Result
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Picker("種類", selection: $result.kind) {
                ForEach(LearningResult.Kind.allCases, id: \.self) { kind in
                    Text(kind.displayName).tag(kind)
                }
            }
            .labelsHidden()
            .frame(width: 150)
            TextField("値", value: $result.value, format: .number)
                .textFieldStyle(.roundedBorder)
                .frame(width: 70)
            if result.kind.acceptsMaxValue {
                Text("/").foregroundStyle(.secondary)
                TextField("全体の数", value: $result.maxValue, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 80)
            } else {
                Text("%").foregroundStyle(.secondary)
            }
            Spacer()
            Button(role: .destructive, action: onDelete) {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("この成果を削除")
        }
    }
}
