import FocusMeterCore
import Foundation

/// セッション終了時の振り返り（自己評価・学習成果）。
struct SessionReview: Equatable {
    struct Result: Equatable, Identifiable {
        var id = UUID()
        var kind: LearningResult.Kind = .problemsSolved
        var value: Double
        var maxValue: Double?
        var note: String = ""
    }

    /// 集中度の自己評価（1〜5）。未回答なら nil。
    var focusRating: Int?
    /// 疲労度（1〜5）。
    var fatigueRating: Int?
    var note: String = ""
    var results: [Result] = []
}

extension LearningResult.Kind {
    var displayName: String {
        switch self {
        case .problemsSolved: "解いた問題数"
        case .correctRate: "正答率（%）"
        case .pagesRead: "読んだページ数"
        case .custom: "その他"
        }
    }

    /// 上限（全体の数）を入力できるか。
    var acceptsMaxValue: Bool { self != .correctRate }
}
