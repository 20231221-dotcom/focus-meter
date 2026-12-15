import Foundation

// 10秒単位で集計して保存する分析レコード。
// 映像・キー入力文字・画面キャプチャ画像は保存しない。数値の特徴量だけを持つ。
// 取得できなかった特徴量は nil とし、架空の値で埋めない。

/// 10秒窓のカメラ特徴量（Phase 2 で記録開始）。
public struct CameraFeature: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var sessionID: UUID
    public var windowStart: Date
    public var windowEnd: Date
    /// 窓内で処理したフレーム数。
    public var frameCount: Int
    /// 顔を検出できたフレームの割合（0〜1）。
    public var faceDetectedRatio: Double
    /// 頭部の向き（度）。
    public var headYawMean: Double?
    public var headPitchMean: Double?
    public var headRollMean: Double?
    /// 頭部・顔の動きの大きさ（窓内のばらつき）。
    public var headMotion: Double?
    /// 視線方向の安定性（0〜1）。
    public var gazeStability: Double?
    /// 姿勢の安定性（0〜1）。
    public var postureStability: Double?
    /// まばたき回数／分。
    public var blinkRate: Double?
    /// 特徴量の抽出元（例: "vision", "mediapipe"）。
    public var extractor: String

    public init(
        id: UUID = UUID(), sessionID: UUID, windowStart: Date, windowEnd: Date,
        frameCount: Int, faceDetectedRatio: Double,
        headYawMean: Double? = nil, headPitchMean: Double? = nil, headRollMean: Double? = nil,
        headMotion: Double? = nil, gazeStability: Double? = nil, postureStability: Double? = nil,
        blinkRate: Double? = nil, extractor: String
    ) {
        self.id = id; self.sessionID = sessionID; self.windowStart = windowStart; self.windowEnd = windowEnd
        self.frameCount = frameCount; self.faceDetectedRatio = faceDetectedRatio
        self.headYawMean = headYawMean; self.headPitchMean = headPitchMean; self.headRollMean = headRollMean
        self.headMotion = headMotion; self.gazeStability = gazeStability; self.postureStability = postureStability
        self.blinkRate = blinkRate; self.extractor = extractor
    }
}

/// 10秒窓の PC 操作特徴量（Phase 3 で記録開始）。
/// キーボード・マウスはイベントの「回数」のみ。入力された文字・クリック位置は扱わない。
/// 定義の詳細は docs/phase3-pc-activity.md。
public struct PCFeature: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var sessionID: UUID
    public var windowStart: Date
    public var windowEnd: Date
    /// 窓内で最も長く前面にあったアプリ。
    public var dominantAppBundleID: String?
    /// 学習対象アプリが前面にあった時間の割合（0〜1）。FOCUS METER 自身が前面の時間は分母から除く。
    /// 学習対象アプリが未設定、または窓全体が FOCUS METER だった場合は nil。
    public var targetAppRatio: Double?
    public var appSwitchCount: Int
    /// 学習対象外アプリへの切り替え回数（学習対象アプリが未設定なら 0）。
    public var nonTargetSwitchCount: Int
    /// キー押下の回数。入力監視の権限が無い場合は nil。
    public var keyEventCount: Int?
    /// マウス操作の量 = クリック数 + スクロールイベント数 + マウスが動いた秒数。権限が無い場合は nil。
    public var mouseEventCount: Int?
    /// 窓の終わり時点での、最後の操作からの経過秒数。
    public var idleSeconds: Double?
    // --- スキーマ v2 で追加 ---
    public var mouseClickCount: Int?
    public var scrollEventCount: Int?
    /// マウスが動いた秒数。
    public var mouseMoveSeconds: Int?
    /// 何らかの操作（キーボード・マウス）があった秒数。
    public var activeInputSeconds: Int?
    /// 窓内で最も長かった無操作の時間（秒）。
    public var maxIdleSeconds: Double?

    public init(
        id: UUID = UUID(), sessionID: UUID, windowStart: Date, windowEnd: Date,
        dominantAppBundleID: String? = nil, targetAppRatio: Double? = nil,
        appSwitchCount: Int = 0, nonTargetSwitchCount: Int = 0,
        keyEventCount: Int? = nil, mouseEventCount: Int? = nil, idleSeconds: Double? = nil,
        mouseClickCount: Int? = nil, scrollEventCount: Int? = nil, mouseMoveSeconds: Int? = nil,
        activeInputSeconds: Int? = nil, maxIdleSeconds: Double? = nil
    ) {
        self.id = id; self.sessionID = sessionID; self.windowStart = windowStart; self.windowEnd = windowEnd
        self.dominantAppBundleID = dominantAppBundleID; self.targetAppRatio = targetAppRatio
        self.appSwitchCount = appSwitchCount; self.nonTargetSwitchCount = nonTargetSwitchCount
        self.keyEventCount = keyEventCount; self.mouseEventCount = mouseEventCount; self.idleSeconds = idleSeconds
        self.mouseClickCount = mouseClickCount; self.scrollEventCount = scrollEventCount
        self.mouseMoveSeconds = mouseMoveSeconds; self.activeInputSeconds = activeInputSeconds
        self.maxIdleSeconds = maxIdleSeconds
    }
}

/// FMI（集中状態の推定指数）の記録（Phase 4 で記録開始）。
public struct FocusScore: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var sessionID: UUID
    public var timestamp: Date
    /// データ不足で計算できない場合は nil。
    public var fmi: Double?
    public var cameraScore: Double?
    public var pcScore: Double?
    public var rhythmScore: Double?
    /// 推定信頼度（0〜1）。
    public var confidence: Double
    /// 計算に使ったモデル（例: "common-v1", "personal-<id>"）。
    public var modelVersion: String
    // --- スキーマ v3 で追加 ---
    /// 表示用に平滑化した指数。
    public var smoothedFMI: Double?
    /// 計算時の状態（collecting / insufficientData / available）。
    public var status: FMIStatus?

    public init(
        id: UUID = UUID(), sessionID: UUID, timestamp: Date, fmi: Double?,
        cameraScore: Double?, pcScore: Double?, rhythmScore: Double?,
        confidence: Double, modelVersion: String, smoothedFMI: Double? = nil, status: FMIStatus? = nil
    ) {
        self.id = id; self.sessionID = sessionID; self.timestamp = timestamp; self.fmi = fmi
        self.cameraScore = cameraScore; self.pcScore = pcScore; self.rhythmScore = rhythmScore
        self.confidence = confidence; self.modelVersion = modelVersion
        self.smoothedFMI = smoothedFMI; self.status = status
    }
}

/// 本人による自己評価（Phase 5 で入力 UI を追加）。
public struct SelfReport: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var sessionID: UUID
    public var createdAt: Date
    /// 集中度の自己評価（1〜5）。
    public var focusRating: Int
    /// 疲労度の自己評価（1〜5）。
    public var fatigueRating: Int?
    public var note: String

    public init(id: UUID = UUID(), sessionID: UUID, createdAt: Date, focusRating: Int, fatigueRating: Int? = nil, note: String = "") {
        self.id = id; self.sessionID = sessionID; self.createdAt = createdAt
        self.focusRating = focusRating; self.fatigueRating = fatigueRating; self.note = note
    }
}

/// 学習成果（解いた問題数・正答率など）。
public struct LearningResult: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case problemsSolved
        case correctRate
        case pagesRead
        case custom
    }

    public var id: UUID
    public var sessionID: UUID
    public var createdAt: Date
    public var kind: Kind
    public var value: Double
    public var maxValue: Double?
    public var note: String

    public init(id: UUID = UUID(), sessionID: UUID, createdAt: Date, kind: Kind, value: Double, maxValue: Double? = nil, note: String = "") {
        self.id = id; self.sessionID = sessionID; self.createdAt = createdAt
        self.kind = kind; self.value = value; self.maxValue = maxValue; self.note = note
    }
}

/// 個人別モデル（Phase 5）。共通モデルより有効と検証できた場合にのみ有効化する。
public struct PersonalModel: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var createdAt: Date
    public var version: String
    /// 学習に使ったセッション数。
    public var trainedSessionCount: Int
    /// モデルのパラメータ（重みなど）を JSON で保持する。形式はモデルのバージョンごとに定義する。
    public var parametersJSON: String
    /// 別日のデータでの検証スコア（個人モデル）。
    public var validationScore: Double?
    /// 同じデータでの共通モデルの検証スコア（比較用）。
    public var baselineScore: Double?
    public var isActive: Bool

    public init(
        id: UUID = UUID(), createdAt: Date, version: String, trainedSessionCount: Int,
        parametersJSON: String, validationScore: Double? = nil, baselineScore: Double? = nil, isActive: Bool = false
    ) {
        self.id = id; self.createdAt = createdAt; self.version = version
        self.trainedSessionCount = trainedSessionCount; self.parametersJSON = parametersJSON
        self.validationScore = validationScore; self.baselineScore = baselineScore; self.isActive = isActive
    }
}
