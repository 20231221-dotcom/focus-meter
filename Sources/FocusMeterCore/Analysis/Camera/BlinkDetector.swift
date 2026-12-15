import Foundation

/// 目の開き具合の時系列から、まばたきを検出する。
///
/// 個人や照明で目の開き具合の絶対値は変わるため、固定のしきい値ではなく
/// 「本人の開いているときの値（基準）」に対する比率で判定する。
/// - 基準の 60% を下回ったら「閉じた」、80% を上回ったら「開いた」（ヒステリシス）。
/// - 閉じていた時間が 0.04〜0.5 秒ならまばたきとして数える（長い閉眼は数えない）。
/// これらの値は暫定のしきい値であり、検証で見直す。
public struct BlinkDetector: Sendable {
    public static let closeRatio = 0.6
    public static let reopenRatio = 0.8
    public static let blinkDurationRange: ClosedRange<TimeInterval> = 0.04...0.5
    /// 基準値の更新の速さ（指数移動平均の係数）。
    static let baselineSmoothing = 0.05

    public private(set) var baseline: Double?
    private var closedSince: Date?

    public init() {}

    /// 1フレーム分を処理する。まばたきが完了したフレームで true を返す。
    /// - Parameter openness: 目の開き具合。顔や目が見えない場合は nil（状態をリセットする）。
    public mutating func process(openness: Double?, at time: Date) -> Bool {
        guard let openness, openness > 0 else {
            closedSince = nil
            return false
        }
        guard let base = baseline else {
            baseline = openness
            return false
        }

        if let since = closedSince {
            if openness > base * Self.reopenRatio {
                closedSince = nil
                updateBaseline(with: openness)
                return Self.blinkDurationRange.contains(time.timeIntervalSince(since))
            }
            return false
        }

        if openness < base * Self.closeRatio {
            closedSince = time
        } else {
            updateBaseline(with: openness)
        }
        return false
    }

    private mutating func updateBaseline(with openness: Double) {
        guard let base = baseline else { baseline = openness; return }
        baseline = base * (1 - Self.baselineSmoothing) + openness * Self.baselineSmoothing
    }

    public mutating func reset() {
        baseline = nil
        closedSince = nil
    }
}
