import Foundation

/// 学習スタイル。PC 操作の評価方法（Phase 4 の P スコア）を切り替えるキーとして使う。
public enum LearningStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case readingMemorization
    case videoWatching
    case problemSolving
    case programming
    case reportWriting
    case other

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .readingMemorization: "読書・暗記型"
        case .videoWatching: "動画視聴型"
        case .problemSolving: "問題演習型"
        case .programming: "プログラミング型"
        case .reportWriting: "レポート作成型"
        case .other: "その他"
        }
    }

    /// SF Symbols 名。
    public var symbolName: String {
        switch self {
        case .readingMemorization: "book"
        case .videoWatching: "play.rectangle"
        case .problemSolving: "pencil.and.list.clipboard"
        case .programming: "chevron.left.forwardslash.chevron.right"
        case .reportWriting: "doc.text"
        case .other: "ellipsis.circle"
        }
    }

    /// このスタイルで想定される PC 操作の特徴（P スコアの評価方針の説明用）。
    /// 例：動画視聴型ではキーボード操作が少なくても集中低下とはみなさない。
    public var expectedPCActivity: String {
        switch self {
        case .readingMemorization: "画面操作は少なめ。操作が少ないこと自体は低評価にしません。"
        case .videoWatching: "キーボード・マウス操作がほぼ無い状態が普通です。"
        case .problemSolving: "閲覧と入力が交互に起きるのが一般的です。"
        case .programming: "キーボード入力とアプリ切り替え（エディタ⇄ブラウザ等）が多くなります。"
        case .reportWriting: "継続的なキーボード入力が中心です。"
        case .other: "共通の評価基準を使います。"
        }
    }
}
