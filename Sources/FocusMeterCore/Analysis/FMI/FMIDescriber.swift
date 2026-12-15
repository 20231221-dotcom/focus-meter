import Foundation

/// FMI の計算結果から、現在の状態の短い説明文を作る。
/// 断定を避け、「推定」「可能性」の表現を使う。
public enum FMIDescriber {
    /// 内訳の名前と、点数が低いときの説明。
    enum Component: Sendable { case camera, pc, rhythm }

    static let partMessages: [(component: Component, key: String, message: String)] = [
        (.camera, "orientation", "顔の向きが画面から外れがちです"),
        (.camera, "gaze", "視線の位置が安定していません"),
        (.camera, "posture", "姿勢の変化が大きくなっています"),
        (.camera, "motion", "頭の動きが大きくなっています"),
        (.pc, "targetRatio", "学習対象外のアプリを使う時間が増えています"),
        (.pc, "nonTargetSwitch", "学習対象外のアプリへの切り替えが多くなっています"),
        (.pc, "continuity", "操作の流れが途切れがちです"),
        (.pc, "idle", "しばらく操作がありません"),
        (.rhythm, "interruption", "中断が多くなっています"),
        (.rhythm, "resume", "中断の時間が長くなっています"),
    ]

    /// 低いとみなす内訳の点数。
    static let lowPartThreshold = 0.5

    public static func describe(_ result: FMIResult) -> String {
        switch result.status {
        case .collecting:
            return "データを集めています。開始・再開から30秒ほどで推定を始めます。"
        case .insufficientData:
            var missing: [String] = []
            if result.camera.coverage < 0.3 { missing.append("カメラ") }
            if result.pc.coverage < 0.3 { missing.append("PC操作") }
            let reason = missing.isEmpty ? "分析に使えるデータが少ない" : "\(missing.joined(separator: "・"))のデータが少ない"
            return "\(reason)ため、集中状態を推定できません（信頼度 \(Int((result.confidence * 100).rounded()))%）。"
        case .available:
            guard let fmi = result.fmi else { return "" }
            let level = fmi >= 70 ? "集中状態は安定していると推定されます。"
                : fmi >= 45 ? "集中状態はやや不安定と推定されます。"
                : "集中が途切れている可能性があります。"
            let lowest = partMessages
                .compactMap { item -> (Double, String)? in
                    let score = switch item.component {
                    case .camera: result.camera
                    case .pc: result.pc
                    case .rhythm: result.rhythm
                    }
                    guard let value = score.parts[item.key] ?? nil else { return nil }
                    return value < lowPartThreshold ? (value, item.message) : nil
                }
                .min { $0.0 < $1.0 }
            return lowest.map { level + $0.1 + "。" } ?? level
        }
    }
}
