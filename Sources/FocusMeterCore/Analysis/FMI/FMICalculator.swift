import Foundation

/// V・P・R それぞれの計算結果。
public struct ComponentScore: Equatable, Sendable {
    /// 0〜100。計算に使えるデータが無ければ nil。
    public var value: Double?
    /// データのそろい具合（0〜1）。内訳のうち計算できた割合 × 期待するデータ量に対する割合。
    public var coverage: Double
    /// 内訳ごとの点数（0〜1）。計算できなかった内訳は nil。表示と検証用。
    public var parts: [String: Double?]

    public static let unavailable = ComponentScore(value: nil, coverage: 0, parts: [:])
}

public enum FMIStatus: String, Codable, Sendable {
    /// 開始・再開の直後でデータを集めている。
    case collecting
    /// 信頼度が低く、指数を表示しない。
    case insufficientData
    /// 指数を表示できる。
    case available

    public var title: String {
        switch self {
        case .collecting: "分析中"
        case .insufficientData: "データ不足"
        case .available: "推定中"
        }
    }
}

public struct FMIResult: Equatable, Sendable {
    public var timestamp: Date
    /// 平滑化前の指数。`status` が `.available` でなければ nil。
    public var fmi: Double?
    public var camera: ComponentScore
    public var pc: ComponentScore
    public var rhythm: ComponentScore
    /// 推定信頼度（0〜1）。
    public var confidence: Double
    public var status: FMIStatus
    public var modelVersion: String
    /// 計算に使った V・P・R の重み。
    public var weights: ComponentWeights = .common
}

/// FMI の計算に必要な入力。
public struct FMIInput: Sendable {
    public var now: Date
    public var cameraFeatures: [CameraFeature]
    public var pcFeatures: [PCFeature]
    /// カメラ分析・PC 操作分析が有効か（無効なら、その分は信頼度が下がる）。
    public var cameraEnabled: Bool
    public var pcEnabled: Bool
    public var clock: SessionClock
    public var learningStyle: LearningStyle
    public var hasTargetApps: Bool
    /// 現在の「最後の操作からの秒数」（あれば最新の値を使う）。
    public var currentIdleSeconds: Double?
    /// 直近の開始・再開の時刻（分析中の判定に使う）。
    public var segmentStartedAt: Date
    /// 本人のまばたき回数の基準（回/分）。個人データが無ければ nil。
    public var blinkBaseline: Double?
    /// 本人の通常の中断頻度（回/時、過去のセッションの中央値）。個人データが足りなければ nil。
    public var personalPausesPerHour: Double?

    public init(
        now: Date, cameraFeatures: [CameraFeature], pcFeatures: [PCFeature],
        cameraEnabled: Bool, pcEnabled: Bool, clock: SessionClock, learningStyle: LearningStyle,
        hasTargetApps: Bool, currentIdleSeconds: Double?, segmentStartedAt: Date, blinkBaseline: Double? = nil,
        personalPausesPerHour: Double? = nil
    ) {
        self.now = now; self.cameraFeatures = cameraFeatures; self.pcFeatures = pcFeatures
        self.cameraEnabled = cameraEnabled; self.pcEnabled = pcEnabled; self.clock = clock
        self.learningStyle = learningStyle; self.hasTargetApps = hasTargetApps
        self.currentIdleSeconds = currentIdleSeconds; self.segmentStartedAt = segmentStartedAt
        self.blinkBaseline = blinkBaseline
        self.personalPausesPerHour = personalPausesPerHour
    }
}

/// FMI = 0.40V + 0.40P + 0.20R を計算する（共通モデル）。
///
/// - 直近 60 秒の 10 秒窓だけを使う。古いデータは使わない。
/// - 計算できない内訳は除き、残りの重みで按分する。その分は信頼度（coverage）に反映する。
/// - V・P・R のどれかが計算できない場合も同様に按分し、信頼度を下げる。
public enum FMICalculator {
    public static func calculate(_ input: FMIInput, configuration c: FMIConfiguration = .common) -> FMIResult {
        // 直近 60 秒のうち、最後の開始・再開より後のデータだけを使う（中断前の古い値を持ち越さない）。
        let from = max(input.now - c.lookback, input.segmentStartedAt)
        let cameraWindows = input.cameraEnabled ? input.cameraFeatures.filter { $0.windowEnd > from && $0.windowEnd <= input.now } : []
        let pcWindows = input.pcEnabled ? input.pcFeatures.filter { $0.windowEnd > from && $0.windowEnd <= input.now } : []

        let v = cameraScore(cameraWindows, input: input, c: c)
        let p = pcScore(pcWindows, input: input, c: c)
        let r = rhythmScore(input, c: c)

        let confidence = c.cameraWeight * v.coverage + c.pcWeight * p.coverage + c.rhythmWeight * r.coverage
        let combined = weightedMean([(c.cameraWeight, v.value), (c.pcWeight, p.value), (c.rhythmWeight, r.value)]).value

        let status: FMIStatus
        if input.now.timeIntervalSince(input.segmentStartedAt) < c.warmup {
            status = .collecting
        } else if confidence < c.minimumConfidence || combined == nil {
            status = .insufficientData
        } else {
            status = .available
        }
        return FMIResult(
            timestamp: input.now, fmi: status == .available ? combined : nil,
            camera: v, pc: p, rhythm: r, confidence: confidence, status: status, modelVersion: c.modelVersion,
            weights: ComponentWeights(camera: c.cameraWeight, pc: c.pcWeight, rhythm: c.rhythmWeight)
        )
    }

    // MARK: - V（カメラ）

    static func cameraScore(_ windows: [CameraFeature], input: FMIInput, c: FMIConfiguration) -> ComponentScore {
        guard !windows.isEmpty else { return .unavailable }

        // 顔の向き: 顔が写っていない時間は 0 点として扱う（離席・よそ見を反映する）。
        let orientation = Stats.mean(windows.compactMap { w -> Double? in
            if w.faceDetectedRatio == 0 { return 0 }
            guard let yaw = w.headYawMean, let pitch = w.headPitchMean else { return nil }
            let yawScore = linearScore(abs(yaw), full: c.yawFullDegrees, zero: c.yawZeroDegrees)
            let pitchScore = linearScore(abs(pitch), full: c.pitchFullDegrees, zero: c.pitchZeroDegrees)
            return w.faceDetectedRatio * yawScore * pitchScore
        })
        let gaze = Stats.mean(windows.compactMap(\.gazeStability))
        let posture = Stats.mean(windows.compactMap(\.postureStability))
        let motion = Stats.mean(windows.compactMap(\.headMotion)).map { linearScore($0, full: c.motionFull, zero: c.motionZero) }
        var blink: Double?
        if let baseline = input.blinkBaseline, baseline > 0, let rate = Stats.mean(windows.compactMap(\.blinkRate)) {
            blink = linearScore(abs(rate - baseline) / baseline, full: 0, zero: c.blinkDeviationZero)
        }

        let mean = weightedMean([
            (c.orientationWeight, orientation), (c.gazeWeight, gaze), (c.postureWeight, posture),
            (c.motionWeight, motion), (c.blinkWeight, blink),
        ])
        return ComponentScore(
            value: mean.value.map { $0 * 100 },
            coverage: mean.coverage * windowCoverage(windows.count, c),
            parts: ["orientation": orientation, "gaze": gaze, "posture": posture, "motion": motion, "blink": blink]
        )
    }

    // MARK: - P（PC 操作）

    static func pcScore(_ windows: [PCFeature], input: FMIInput, c: FMIConfiguration) -> ComponentScore {
        guard !windows.isEmpty else { return .unavailable }
        let profile = PCEvaluationProfile.profile(for: input.learningStyle)
        let minutes = max(windows.reduce(0) { $0 + $1.windowEnd.timeIntervalSince($1.windowStart) } / 60, 1.0 / 60)

        let targetRatio = input.hasTargetApps ? Stats.mean(windows.compactMap(\.targetAppRatio)) : nil
        var nonTarget: Double?
        if input.hasTargetApps {
            let perMinute = Double(windows.reduce(0) { $0 + $1.nonTargetSwitchCount }) / minutes
            nonTarget = linearScore(perMinute, full: 0, zero: c.nonTargetSwitchesPerMinuteZero)
        }

        // 操作パターンの継続性: 入力が続く学習スタイルでは「操作のあった時間の割合」、
        // それ以外ではアプリの切り替えが少ないことを継続性とみなす。
        var continuity: Double?
        if profile.expectsContinuousInput {
            continuity = Stats.mean(windows.compactMap { w -> Double? in
                guard let active = w.activeInputSeconds else { return nil }
                let length = max(w.windowEnd.timeIntervalSince(w.windowStart), 1)
                return min(1, Double(active) / length / 0.4) // 4割以上の時間で操作があれば満点
            })
        } else {
            let perMinute = Double(windows.reduce(0) { $0 + $1.appSwitchCount }) / minutes
            continuity = linearScore(perMinute, full: 0, zero: c.switchesPerMinuteZero)
        }

        // アイドル時間: 学習スタイルごとの許容時間までは減点しない（休憩・集中低下と断定しない）。
        let idleNow = input.currentIdleSeconds ?? windows.max { $0.windowEnd < $1.windowEnd }?.idleSeconds
        let idle = idleNow.map {
            linearScore($0, full: profile.idleToleranceSeconds, zero: profile.idleToleranceSeconds * 3)
        }

        let mean = weightedMean([
            (c.targetRatioWeight, targetRatio), (c.nonTargetSwitchWeight, nonTarget),
            (c.continuityWeight, continuity), (c.idleWeight, idle),
        ])
        return ComponentScore(
            value: mean.value.map { $0 * 100 },
            coverage: mean.coverage * windowCoverage(windows.count, c),
            parts: ["targetRatio": targetRatio, "nonTargetSwitch": nonTarget, "continuity": continuity, "idle": idle]
        )
    }

    // MARK: - R（学習リズム）

    static func rhythmScore(_ input: FMIInput, c: FMIConfiguration) -> ComponentScore {
        let clock = input.clock
        let wall = clock.wallClockDuration(now: input.now)
        guard wall > 0 else { return .unavailable }
        let active = clock.activeDuration(now: input.now)

        let continuity = min(1, (active / wall) / c.activeRatioFull)
        // 開始直後に1回中断しただけで極端な値にならないよう、15分未満は15分として計算する。
        let hours = max(wall, 15 * 60) / 3600
        let interruption = linearScore(Double(clock.pauseCount) / hours, full: 0, zero: c.pausesPerHourZero)
        let finished = clock.pauses.filter { $0.end != nil }
        let resume: Double = finished.isEmpty ? 1 : linearScore(
            finished.map { $0.duration(now: input.now) }.reduce(0, +) / Double(finished.count) / 60,
            full: c.resumeFullMinutes, zero: c.resumeZeroMinutes
        )
        // 本人の通常の中断頻度より多いほど減点する（少ない分は減点しない）。15 分未満のセッションでは比べない。
        var personal: Double?
        if let baseline = input.personalPausesPerHour, wall >= 15 * 60 {
            let current = Double(clock.pauseCount) / (wall / 3600)
            personal = linearScore(max(0, current - baseline), full: 0, zero: c.personalExtraPausesPerHourZero)
        }

        let mean = weightedMean([
            (c.sessionContinuityWeight, continuity), (c.interruptionWeight, interruption),
            (c.resumeWeight, resume), (c.personalRhythmWeight, personal),
        ])
        return ComponentScore(
            value: mean.value.map { $0 * 100 },
            coverage: mean.coverage,
            parts: ["continuity": continuity, "interruption": interruption, "resume": resume, "personal": personal]
        )
    }

    // MARK: - Helpers

    /// `value` が `full` 以下で 1、`zero` 以上で 0、その間は直線。
    static func linearScore(_ value: Double, full: Double, zero: Double) -> Double {
        guard zero != full else { return value <= full ? 1 : 0 }
        return Stats.clamp01((zero - value) / (zero - full))
    }

    /// 値のある項目だけで重み付き平均を取る。coverage は値のあった重みの割合。
    static func weightedMean(_ items: [(weight: Double, value: Double?)]) -> (value: Double?, coverage: Double) {
        let total = items.reduce(0) { $0 + $1.weight }
        let available = items.compactMap { item in item.value.map { (item.weight, $0) } }
        let weight = available.reduce(0) { $0 + $1.0 }
        guard weight > 0, total > 0 else { return (nil, 0) }
        return (available.reduce(0) { $0 + $1.0 * $1.1 } / weight, weight / total)
    }

    static func windowCoverage(_ count: Int, _ c: FMIConfiguration) -> Double {
        min(1, Double(count) / Double(max(c.expectedWindows, 1)))
    }
}

/// 表示用の平滑化（指数移動平均）。
/// データが無くなったら直ちにリセットし、値が大きく下がったときはすぐ追従して、古い高スコアを残さない。
public struct FMISmoother: Sendable {
    public private(set) var value: Double?
    let configuration: FMIConfiguration

    public init(configuration: FMIConfiguration = .common) {
        self.configuration = configuration
    }

    public mutating func update(with raw: Double?) -> Double? {
        guard let raw else {
            value = nil
            return nil
        }
        if let current = value, raw >= current - configuration.dropSnapThreshold {
            value = configuration.smoothingAlpha * raw + (1 - configuration.smoothingAlpha) * current
        } else {
            value = raw
        }
        return value
    }

    public mutating func reset() { value = nil }
}
