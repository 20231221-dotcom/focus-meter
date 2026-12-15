import Foundation

/// 各分析機能（カメラ・PC 操作・FMI など）の現在の状態。
/// UI はこの状態をそのまま表示し、取得できていない値を架空の値で埋めない。
public enum AnalysisModuleStatus: Equatable, Sendable {
    /// まだ実装されていない（実装予定の Phase）。
    case notImplemented(plannedPhase: Int)
    /// ユーザーが設定で無効にしている。
    case disabledByUser
    /// macOS の権限が必要（権限の名前）。
    case permissionRequired(String)
    /// 学習セッションが始まっていない。
    case idle
    /// 動作しているが、まだ十分なデータが無い。
    case waitingForData
    /// 動作中。
    case active
    /// エラーで停止した（内容）。
    case failed(String)

    public var title: String {
        switch self {
        case .notImplemented: "未実装"
        case .disabledByUser: "停止中"
        case .permissionRequired: "権限が必要"
        case .idle: "待機中"
        case .waitingForData: "データ取得待ち"
        case .active: "分析中"
        case .failed: "エラー"
        }
    }

    public var detail: String {
        switch self {
        case let .notImplemented(phase): "この機能は Phase \(phase) で実装予定です。"
        case .disabledByUser: "設定で無効になっています。"
        case let .permissionRequired(name): "「\(name)」の許可が必要です。"
        case .idle: "学習セッションを開始すると分析を始めます。"
        case .waitingForData: "分析に必要なデータを集めています。"
        case .active: "許可された範囲で分析しています。"
        case let .failed(message): message
        }
    }

    public var isProducingData: Bool { self == .active }
}
