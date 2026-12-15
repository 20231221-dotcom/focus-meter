import Foundation

/// FMI の計算に使う重みと基準値（共通モデル）。
///
/// すべて研究開始時の仮説であり、科学的に確立した値ではない。
/// 個人別モデル（Phase 5）では、このうち重みと基準値を本人のデータで調整する。
/// 各値の根拠は docs/phase4-fmi.md に記録している。
public struct FMIConfiguration: Equatable, Sendable {
    public var modelVersion = "common-v1"

    // MARK: FMI = 0.40V + 0.40P + 0.20R
    public var cameraWeight = 0.40
    public var pcWeight = 0.40
    public var rhythmWeight = 0.20

    // MARK: V（カメラ）の内訳
    public var orientationWeight = 0.30
    public var gazeWeight = 0.25
    public var postureWeight = 0.20
    public var motionWeight = 0.15
    public var blinkWeight = 0.10

    /// 顔の向きが正面からこの角度以内なら満点、`orientationZeroDegrees` で 0 点（直線で下げる）。
    public var yawFullDegrees = 15.0
    public var yawZeroDegrees = 45.0
    public var pitchFullDegrees = 20.0
    public var pitchZeroDegrees = 45.0
    /// 頭部の動きがこの値（度/秒）以下なら満点、`motionZero` で 0 点。
    /// 実測（docs/phase2-camera.md）: 静止時 約1.7、首振り時 約4.5。
    public var motionFull = 2.0
    public var motionZero = 8.0
    /// まばたき回数の本人の基準からのずれ（相対）がこの値で 0 点。
    public var blinkDeviationZero = 1.0

    // MARK: P（PC 操作）の内訳
    public var targetRatioWeight = 0.35
    public var nonTargetSwitchWeight = 0.25
    public var continuityWeight = 0.20
    public var idleWeight = 0.20

    /// 学習対象外への切り替えがこの回数/分で 0 点。
    public var nonTargetSwitchesPerMinuteZero = 4.0
    /// アプリ切り替え全体がこの回数/分で「継続性」0 点（操作が少ない学習スタイルで使う）。
    public var switchesPerMinuteZero = 6.0

    // MARK: R（学習リズム）の内訳
    public var sessionContinuityWeight = 0.35
    public var interruptionWeight = 0.30
    public var resumeWeight = 0.20
    public var personalRhythmWeight = 0.15

    /// 学習時間 ÷ 経過時間 がこの値以上なら満点。
    public var activeRatioFull = 0.9
    /// 中断がこの回数/時間で 0 点。
    public var pausesPerHourZero = 6.0
    /// 中断の平均時間がこの分数以下なら満点、`resumeZeroMinutes` で 0 点。
    public var resumeFullMinutes = 10.0
    public var resumeZeroMinutes = 30.0
    /// 本人の通常の中断頻度より、この回数/時間多いと「通常との差」が 0 点。
    public var personalExtraPausesPerHourZero = 4.0

    // MARK: 計算の範囲・信頼度・表示
    /// 指数の計算に使う直近の時間（秒）。
    public var lookback: TimeInterval = 60
    /// 直近 `lookback` 秒にある 10 秒窓の期待数。
    public var expectedWindows = 6
    /// 学習を始めて（再開して）からこの秒数までは「分析中」とする。
    public var warmup: TimeInterval = 30
    /// 信頼度がこれ未満なら FMI を表示せず「データ不足」とする。
    public var minimumConfidence = 0.35
    /// 表示用の指数移動平均の係数（大きいほど新しい値に追従する）。
    public var smoothingAlpha = 0.4
    /// 新しい値が平滑化済みの値よりこれ以上低いときは、すぐ追従する（古い高スコアを残さない）。
    public var dropSnapThreshold = 15.0

    public init() {}

    public static let common = FMIConfiguration()

    /// 個人モデルの重みを適用した設定。内訳の重みと基準値は共通モデルのまま。
    public func applying(_ weights: ComponentWeights, modelVersion: String) -> FMIConfiguration {
        var copy = self
        copy.cameraWeight = weights.camera
        copy.pcWeight = weights.pc
        copy.rhythmWeight = weights.rhythm
        copy.modelVersion = modelVersion
        return copy
    }
}

/// 学習スタイルごとの PC 操作の評価方法。
public struct PCEvaluationProfile: Equatable, Sendable {
    /// キーボード・マウス操作が続くことを想定するか（false なら操作が少なくても減点しない）。
    public var expectsContinuousInput: Bool
    /// 最後の操作からこの秒数までは減点しない。3 倍の時間で 0 点。
    public var idleToleranceSeconds: TimeInterval

    public static func profile(for style: LearningStyle) -> PCEvaluationProfile {
        switch style {
        case .readingMemorization: PCEvaluationProfile(expectsContinuousInput: false, idleToleranceSeconds: 120)
        case .videoWatching: PCEvaluationProfile(expectsContinuousInput: false, idleToleranceSeconds: 600)
        case .problemSolving: PCEvaluationProfile(expectsContinuousInput: false, idleToleranceSeconds: 120)
        case .programming: PCEvaluationProfile(expectsContinuousInput: true, idleToleranceSeconds: 90)
        case .reportWriting: PCEvaluationProfile(expectsContinuousInput: true, idleToleranceSeconds: 90)
        case .other: PCEvaluationProfile(expectsContinuousInput: false, idleToleranceSeconds: 180)
        }
    }
}
