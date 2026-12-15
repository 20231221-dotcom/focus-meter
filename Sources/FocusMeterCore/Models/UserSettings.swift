import Foundation

/// ユーザー設定。1件だけ保存する。
public struct UserSettings: Codable, Equatable, Sendable {
    /// すべての分析機能のマスタースイッチ。false の間はカメラ・PC 操作・画面分析をすべて行わない。
    public var analysisEnabled: Bool
    public var cameraAnalysisEnabled: Bool
    public var pcActivityAnalysisEnabled: Bool
    /// 画面分析（ScreenCaptureKit）。プライバシー配慮のため初期状態は無効。
    public var screenAnalysisEnabled: Bool
    /// 新しいセッションの初期値として使う分析対象アプリ。
    public var defaultTargetApps: [TargetApp]
    public var defaultLearningStyle: LearningStyle
    public var defaultPlannedDuration: TimeInterval

    public init(
        analysisEnabled: Bool = true,
        cameraAnalysisEnabled: Bool = true,
        pcActivityAnalysisEnabled: Bool = true,
        screenAnalysisEnabled: Bool = false,
        defaultTargetApps: [TargetApp] = [],
        defaultLearningStyle: LearningStyle = .problemSolving,
        defaultPlannedDuration: TimeInterval = 50 * 60
    ) {
        self.analysisEnabled = analysisEnabled
        self.cameraAnalysisEnabled = cameraAnalysisEnabled
        self.pcActivityAnalysisEnabled = pcActivityAnalysisEnabled
        self.screenAnalysisEnabled = screenAnalysisEnabled
        self.defaultTargetApps = defaultTargetApps
        self.defaultLearningStyle = defaultLearningStyle
        self.defaultPlannedDuration = defaultPlannedDuration
    }

    public static let `default` = UserSettings()

    /// マスタースイッチを考慮した、各分析の実効的な有効状態。
    public var isCameraAnalysisActive: Bool { analysisEnabled && cameraAnalysisEnabled }
    public var isPCActivityAnalysisActive: Bool { analysisEnabled && pcActivityAnalysisEnabled }
    public var isScreenAnalysisActive: Bool { analysisEnabled && screenAnalysisEnabled }
}
