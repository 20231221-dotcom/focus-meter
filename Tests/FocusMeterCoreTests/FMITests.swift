import Foundation
import Testing
@testable import FocusMeterCore

@Suite("FMIの計算")
struct FMICalculatorTests {
    let sessionID = UUID()
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    /// 直近60秒の 10 秒窓を 6 つ作る。
    func cameraWindows(now: Date, yaw: Double = 0, faceRatio: Double = 1, motion: Double = 1, gaze: Double = 0.9, posture: Double = 0.9) -> [CameraFeature] {
        (0..<6).map { i in
            let end = now - Double(i * 10)
            return CameraFeature(
                sessionID: sessionID, windowStart: end - 10, windowEnd: end, frameCount: 120, faceDetectedRatio: faceRatio,
                headYawMean: faceRatio > 0 ? yaw : nil, headPitchMean: faceRatio > 0 ? 5 : nil, headRollMean: 0,
                headMotion: faceRatio > 0 ? motion : nil, gazeStability: faceRatio > 0 ? gaze : nil,
                postureStability: faceRatio > 0 ? posture : nil, extractor: "test"
            )
        }
    }

    func pcWindows(now: Date, ratio: Double = 1, nonTarget: Int = 0, switches: Int = 0, idle: Double = 1, active: Int = 8) -> [PCFeature] {
        (0..<6).map { i in
            let end = now - Double(i * 10)
            return PCFeature(
                sessionID: sessionID, windowStart: end - 10, windowEnd: end, dominantAppBundleID: "a",
                targetAppRatio: ratio, appSwitchCount: switches, nonTargetSwitchCount: nonTarget,
                keyEventCount: 10, mouseEventCount: 5, idleSeconds: idle, activeInputSeconds: active
            )
        }
    }

    func runningClock(startedAt: Date) throws -> SessionClock {
        var clock = SessionClock()
        try clock.start(at: startedAt)
        return clock
    }

    func input(
        now: Date, camera: [CameraFeature], pc: [PCFeature], style: LearningStyle = .problemSolving,
        cameraEnabled: Bool = true, pcEnabled: Bool = true, hasTargets: Bool = true, idle: Double? = 1,
        clock: SessionClock? = nil, segmentStart: Date? = nil
    ) throws -> FMIInput {
        let start = t0
        return FMIInput(
            now: now, cameraFeatures: camera, pcFeatures: pc, cameraEnabled: cameraEnabled, pcEnabled: pcEnabled,
            clock: try clock ?? runningClock(startedAt: start), learningStyle: style, hasTargetApps: hasTargets,
            currentIdleSeconds: idle, segmentStartedAt: segmentStart ?? start
        )
    }

    @Test func 理想的な状態では高い値と高い信頼度() throws {
        let now = t0 + 600
        let result = FMICalculator.calculate(try input(now: now, camera: cameraWindows(now: now), pc: pcWindows(now: now)))
        #expect(result.status == .available)
        let fmi = try #require(result.fmi)
        #expect(fmi > 85)
        // まばたき（10%）と「通常のリズムとの差」は計算できないため、信頼度は 1 未満。
        #expect(result.confidence > 0.85 && result.confidence < 1)
        #expect(result.camera.parts["blink"] == .some(nil))
    }

    @Test func FMIは重み付き和になる() throws {
        let now = t0 + 600
        let result = FMICalculator.calculate(try input(now: now, camera: cameraWindows(now: now), pc: pcWindows(now: now)))
        let v = try #require(result.camera.value), p = try #require(result.pc.value), r = try #require(result.rhythm.value)
        #expect(abs((result.fmi ?? 0) - (0.4 * v + 0.4 * p + 0.2 * r)) < 1e-9)
    }

    @Test func 顔が写っていなければカメラスコアは下がる() throws {
        let now = t0 + 600
        let away = FMICalculator.calculate(try input(now: now, camera: cameraWindows(now: now, faceRatio: 0), pc: pcWindows(now: now)))
        // 顔の向きだけ 0 点で計算でき、他の内訳は計算できない。
        #expect(away.camera.value == 0)
        #expect(away.camera.coverage < 0.4)
        let lookingAway = FMICalculator.calculate(try input(now: now, camera: cameraWindows(now: now, yaw: 50), pc: pcWindows(now: now)))
        #expect(lookingAway.camera.parts["orientation"] == .some(0))
    }

    @Test func 学習対象外の利用と切り替えでPが下がる() throws {
        let now = t0 + 600
        let good = FMICalculator.calculate(try input(now: now, camera: [], pc: pcWindows(now: now)))
        let bad = FMICalculator.calculate(try input(now: now, camera: [], pc: pcWindows(now: now, ratio: 0.2, nonTarget: 1, switches: 2)))
        #expect((bad.pc.value ?? 100) < (good.pc.value ?? 0) - 40)
    }

    @Test func 学習スタイルでアイドル時間の評価が変わる() throws {
        let now = t0 + 600
        let video = FMICalculator.calculate(try input(now: now, camera: [], pc: pcWindows(now: now, idle: 300, active: 0), style: .videoWatching, idle: 300))
        let programming = FMICalculator.calculate(try input(now: now, camera: [], pc: pcWindows(now: now, idle: 300, active: 0), style: .programming, idle: 300))
        #expect(video.pc.parts["idle"] == .some(1))     // 動画視聴では 5 分操作が無くても減点しない
        #expect(programming.pc.parts["idle"] == .some(0))
        #expect((video.pc.value ?? 0) > (programming.pc.value ?? 100))
    }

    @Test func 学習対象アプリが未設定なら関連の内訳は使わない() throws {
        let now = t0 + 600
        let result = FMICalculator.calculate(try input(now: now, camera: [], pc: pcWindows(now: now, ratio: 0), hasTargets: false))
        #expect(result.pc.parts["targetRatio"] == .some(nil))
        #expect(result.pc.parts["nonTargetSwitch"] == .some(nil))
        #expect(result.pc.coverage < 0.5)
    }

    @Test func データが無ければデータ不足で値を出さない() throws {
        let now = t0 + 600
        let result = FMICalculator.calculate(try input(now: now, camera: [], pc: [], cameraEnabled: false, pcEnabled: false))
        #expect(result.status == .insufficientData)
        #expect(result.fmi == nil)
        #expect(result.rhythm.value != nil)          // R だけでは信頼度 0.2 未満
        #expect(result.confidence < 0.35)
    }

    @Test func 古い窓は使わない() throws {
        let now = t0 + 600
        let stale = cameraWindows(now: now - 120)       // 2 分前に終わった窓だけ
        let result = FMICalculator.calculate(try input(now: now, camera: stale, pc: []))
        #expect(result.camera.value == nil)
        #expect(result.fmi == nil)
    }

    @Test func 再開前の窓は使わず開始直後は分析中() throws {
        let now = t0 + 600
        var clock = try runningClock(startedAt: t0)
        try clock.pause(at: t0 + 500)
        try clock.resume(at: t0 + 590)
        let result = FMICalculator.calculate(try input(now: now, camera: cameraWindows(now: now - 20), pc: [], clock: clock, segmentStart: t0 + 590))
        #expect(result.status == .collecting)
        #expect(result.fmi == nil)
        #expect(result.camera.value == nil)
    }

    @Test func 中断が多いとRが下がる() throws {
        let now = t0 + 3600
        var clock = try runningClock(startedAt: t0)
        for i in 0..<6 {
            let at = t0 + Double(i * 500 + 100)
            try clock.pause(at: at)
            try clock.resume(at: at + 300)
        }
        let busy = FMICalculator.calculate(try input(now: now, camera: [], pc: [], clock: clock))
        let calm = FMICalculator.calculate(try input(now: now, camera: [], pc: []))
        #expect((busy.rhythm.value ?? 100) < (calm.rhythm.value ?? 0) - 30)
    }
}

@Suite("FMIの平滑化")
struct FMISmootherTests {
    @Test func 緩やかに追従し大きな低下にはすぐ追従する() {
        var smoother = FMISmoother()
        #expect(smoother.update(with: 80) == 80)
        let next = smoother.update(with: 70) ?? 0
        #expect(abs(next - 76) < 1e-9)                  // 0.4 × 70 + 0.6 × 80
        #expect(smoother.update(with: 30) == 30)        // 15 以上の低下は平滑化しない
    }

    @Test func データ不足で古い値を残さない() {
        var smoother = FMISmoother()
        _ = smoother.update(with: 90)
        #expect(smoother.update(with: nil) == nil)
        #expect(smoother.update(with: 50) == 50)        // 以前の 90 を引きずらない
    }
}

@Suite("FMIの集計")
struct FMIStatisticsTests {
    let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return c
    }()

    func scores(at start: Date, count: Int, fmi: Double?, session: UUID = UUID()) -> [FocusScore] {
        (0..<count).map {
            FocusScore(sessionID: session, timestamp: start + Double($0 * 10), fmi: fmi, cameraScore: nil, pcScore: nil,
                       rhythmScore: nil, confidence: 0.8, modelVersion: "common-v1")
        }
    }

    @Test func 日ごとの平均は記録が1分以上の日だけ() throws {
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 20)))
        let today = calendar.startOfDay(for: now)
        let yesterday = today - 86400
        let data = scores(at: today + 3600 * 9, count: 6, fmi: 60) + scores(at: yesterday + 3600 * 9, count: 5, fmi: 90)
            + scores(at: today + 3600 * 10, count: 3, fmi: nil)
        let daily = FMIStatistics.daily(scores: data, days: 3, now: now, calendar: calendar)
        #expect(daily.count == 3)
        #expect(daily[2].average == 60)
        #expect(daily[2].count == 6)                    // 値の無い記録は数えない
        #expect(daily[1].average == nil)                // 5 件では平均を出さない
    }

    @Test func 時間帯は5分以上の記録がある時間だけ() throws {
        let day = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 15)))
        let data = scores(at: day + 3600 * 9, count: 30, fmi: 70) + scores(at: day + 3600 * 21, count: 29, fmi: 40)
        let hourly = FMIStatistics.hourly(scores: data, calendar: calendar)
        #expect(hourly.map(\.hour) == [9])
        #expect(hourly.first?.average == 70)
        #expect(hourly.first?.standardDeviation == 0)
    }

    @Test func 科目別の平均() {
        let math = StudySession(plan: SessionPlan(subject: "数学"))
        let english = StudySession(plan: SessionPlan(subject: "英語"))
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let data = scores(at: start, count: 30, fmi: 80, session: math.id) + scores(at: start, count: 30, fmi: 50, session: english.id)
        let result = FMIStatistics.subjectAverages(scores: data, sessions: [math, english])
        #expect(result.map(\.subject) == ["数学", "英語"])
    }

    @Test func 状態とFMIの説明文() {
        let empty = ComponentScore.unavailable
        let collecting = FMIResult(timestamp: Date(), fmi: nil, camera: empty, pc: empty, rhythm: empty, confidence: 0, status: .collecting, modelVersion: "x")
        #expect(FMIDescriber.describe(collecting).contains("データを集めています"))
        var low = collecting
        low.status = .available
        low.fmi = 30
        low.pc = ComponentScore(value: 20, coverage: 1, parts: ["targetRatio": 0.1, "idle": 0.4])
        let text = FMIDescriber.describe(low)
        #expect(text.contains("可能性"))
        #expect(text.contains("学習対象外のアプリ"))
    }
}

@Suite("FMIの保存")
struct FMIStoreTests {
    @Test func 平滑化値と状態を保存して読み込める() throws {
        let store = try FocusMeterStore(fileURL: nil)
        var session = StudySession(plan: SessionPlan(subject: "数学"))
        try session.clock.start(at: Date(timeIntervalSince1970: 1_800_000_000))
        try store.saveSession(session)
        let score = FocusScore(
            sessionID: session.id, timestamp: Date(timeIntervalSince1970: 1_800_000_100), fmi: 72.5,
            cameraScore: 80, pcScore: 70, rhythmScore: 60, confidence: 0.9, modelVersion: "common-v1",
            smoothedFMI: 70.1, status: .available
        )
        try store.insert(score)
        #expect(try store.fetchFocusScores(sessionID: session.id) == [score])
        #expect(try store.summary().scoredSessionCount == 1)
    }
}
