import Foundation
import Testing
@testable import FocusMeterCore

/// 合成したサンプル列で、集計ロジックが仕様どおりに動くかを確かめる（テスト専用のデータ）。
@Suite("カメラ特徴量の集計")
struct CameraFeatureTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let sessionID = UUID()

    /// 15fps で `seconds` 秒分のサンプルを作る。
    private func samples(
        from start: Date, seconds: Double, fps: Double = 15,
        make: (Int, Date) -> FaceSample
    ) -> [FaceSample] {
        let count = Int(seconds * fps)
        return (0..<count).map { i in make(i, start + Double(i) / fps) }
    }

    private func steadyFace(_ t: Date, openness: Double = 0.30) -> FaceSample {
        FaceSample(timestamp: t, faceDetected: true, yaw: 5, pitch: -3, roll: 1,
                   faceCenterX: 0.5, faceCenterY: 0.5, faceHeight: 0.4,
                   eyeOpenness: openness, gazeX: 0.02, gazeY: 0.0)
    }

    // MARK: BlinkDetector

    @Test func まばたきを数える_長い閉眼は数えない() {
        var detector = BlinkDetector()
        var blinks = 0
        var t = t0
        func feed(_ openness: Double, frames: Int) {
            for _ in 0..<frames {
                if detector.process(openness: openness, at: t) { blinks += 1 }
                t += 1.0 / 15
            }
        }
        feed(0.30, frames: 15)   // 開眼（基準づくり）
        feed(0.08, frames: 3)    // 0.2秒の閉眼 → まばたき
        feed(0.30, frames: 15)
        feed(0.08, frames: 2)    // まばたき
        feed(0.30, frames: 15)
        feed(0.08, frames: 30)   // 2秒の閉眼 → まばたきではない
        feed(0.30, frames: 15)
        #expect(blinks == 2)
    }

    @Test func 顔が見えないとまばたき判定をリセットする() {
        var detector = BlinkDetector()
        _ = detector.process(openness: 0.3, at: t0)
        _ = detector.process(openness: 0.05, at: t0 + 0.1)
        _ = detector.process(openness: nil, at: t0 + 0.2) // 顔を見失う
        #expect(detector.process(openness: 0.3, at: t0 + 0.3) == false)
    }

    // MARK: Aggregator

    @Test func 安定した顔は10秒ごとに1件の特徴量になる() throws {
        var aggregator = CameraFeatureAggregator(sessionID: sessionID, extractor: "test", measuresBlinks: true)
        var windows: [CameraFeature] = []
        for s in samples(from: t0, seconds: 25, make: { steadyFace($1) }) {
            if let w = aggregator.add(s) { windows.append(w) }
        }
        #expect(windows.count == 2)
        let w = try #require(windows.first)
        #expect(w.windowStart == t0)
        #expect(w.windowEnd == t0 + 10)
        #expect(w.frameCount == 150)
        #expect(w.faceDetectedRatio == 1)
        #expect(w.headYawMean == 5)
        #expect(w.headMotion == 0)
        #expect(abs((w.gazeStability ?? 0) - 1) < 1e-9)
        #expect(abs((w.postureStability ?? 0) - 1) < 1e-9)
        #expect(w.blinkRate == 0)
        #expect(w.sessionID == sessionID)
        // 残り5秒は flush で記録される。
        let flushed = aggregator.flush(at: t0 + 25)
        let rest = try #require(flushed)
        #expect(rest.windowStart == t0 + 20)
        #expect(rest.windowEnd == t0 + 25)
    }

    @Test func 短すぎる窓は記録しない() {
        var aggregator = CameraFeatureAggregator(sessionID: sessionID, extractor: "test", measuresBlinks: true)
        for s in samples(from: t0, seconds: 3, make: { steadyFace($1) }) { _ = aggregator.add(s) }
        #expect(aggregator.flush(at: t0 + 3) == nil)
    }

    @Test func 顔が見えない窓は数値を推測で埋めない() throws {
        let all = samples(from: t0, seconds: 10, make: { .noFace(at: $1) })
        let w = CameraFeatureAggregator.summarize(samples: all, blinkCount: 0, start: t0, end: t0 + 10,
                                                  sessionID: sessionID, extractor: "test")
        #expect(w.faceDetectedRatio == 0)
        #expect(w.headYawMean == nil)
        #expect(w.headMotion == nil)
        #expect(w.gazeStability == nil)
        #expect(w.postureStability == nil)
        #expect(w.blinkRate == nil)
    }

    @Test func フレームレートが低いとまばたき頻度は計算しない() {
        let all = samples(from: t0, seconds: 10, fps: 4, make: { steadyFace($1) })
        let w = CameraFeatureAggregator.summarize(samples: all, blinkCount: 3, start: t0, end: t0 + 10,
                                                  sessionID: sessionID, extractor: "test")
        #expect(w.blinkRate == nil)
        #expect(w.headYawMean == 5) // 向きは計算できる
    }

    @Test func まばたき頻度は顔が見えていた時間あたり() {
        let all = samples(from: t0, seconds: 10, make: { steadyFace($1) })
        let w = CameraFeatureAggregator.summarize(samples: all, blinkCount: 3, start: t0, end: t0 + 10,
                                                  sessionID: sessionID, extractor: "test")
        #expect(abs((w.blinkRate ?? 0) - 18) < 0.001) // 10秒で3回 = 18回/分
    }

    @Test func 頭の動きと姿勢の変化を反映する() throws {
        // yaw が 1 秒あたり 10 度ずつ変化し、顔が 10 秒で画面の 20% 分ずれていく。視線は大きく揺れる。
        let all = samples(from: t0, seconds: 10, make: { i, t in
            var s = steadyFace(t)
            s.yaw = Double(i) * 10 / 15
            s.faceCenterY = 0.4 + Double(i) * 0.02 / 15
            s.gazeX = i.isMultiple(of: 2) ? -0.2 : 0.2
            return s
        })
        let w = CameraFeatureAggregator.summarize(samples: all, blinkCount: 0, start: t0, end: t0 + 10,
                                                  sessionID: sessionID, extractor: "test")
        #expect(abs((w.headMotion ?? 0) - 10) < 0.01)
        #expect((w.postureStability ?? 1) < 0.6) // 上下位置だけが動く（大きさは一定）ので0にはならない
        #expect(w.gazeStability == 0)
    }

    @Test func フレームごとの細かな揺れは頭の動きや姿勢の変化とみなさない() {
        // 実測に近いノイズ: yaw ±2°、顔の上下位置 ±0.01、大きさ ±4% がフレームごとに交互に揺れる。
        let all = samples(from: t0, seconds: 10, make: { i, t in
            var s = steadyFace(t)
            let sign = i.isMultiple(of: 2) ? 1.0 : -1.0
            s.yaw = 5 + 2 * sign
            s.pitch = -3 - 2 * sign
            s.faceCenterY = 0.5 + 0.01 * sign
            s.faceHeight = 0.4 * (1 + 0.04 * sign)
            return s
        })
        let w = CameraFeatureAggregator.summarize(samples: all, blinkCount: 0, start: t0, end: t0 + 10,
                                                  sessionID: sessionID, extractor: "test")
        #expect((w.headMotion ?? 99) < 0.5)
        #expect((w.postureStability ?? 0) > 0.9)
    }

    @Test func まばたきを測れない方式では常にnil() {
        var aggregator = CameraFeatureAggregator(sessionID: sessionID, extractor: "vision", measuresBlinks: false)
        var windows: [CameraFeature] = []
        for s in samples(from: t0, seconds: 11, make: { steadyFace($1) }) {
            if let w = aggregator.add(s) { windows.append(w) }
        }
        #expect(windows.count == 1)
        #expect(windows[0].blinkRate == nil)
        #expect(windows[0].headYawMean == 5)
    }

    @Test func 長い空白の後は新しい窓をそのサンプルから始める() throws {
        var aggregator = CameraFeatureAggregator(sessionID: sessionID, extractor: "test", measuresBlinks: true)
        for s in samples(from: t0, seconds: 5, make: { steadyFace($1) }) { _ = aggregator.add(s) }
        let added = aggregator.add(steadyFace(t0 + 60))
        let closed = try #require(added)
        #expect(closed.windowEnd == t0 + 10)
        for s in samples(from: t0 + 60, seconds: 8, make: { steadyFace($1) }).dropFirst() { _ = aggregator.add(s) }
        let flushed = aggregator.flush(at: t0 + 68)
        let next = try #require(flushed)
        #expect(next.windowStart == t0 + 60)
    }

    @Test func 集計結果は保存して読み戻せる() throws {
        let store = try FocusMeterStore(fileURL: nil)
        var session = StudySession(id: sessionID, plan: SessionPlan(subject: "数学"))
        try session.clock.start(at: t0)
        try store.saveSession(session)
        let all = samples(from: t0, seconds: 10, make: { steadyFace($1) })
        let w = CameraFeatureAggregator.summarize(samples: all, blinkCount: 2, start: t0, end: t0 + 10,
                                                  sessionID: sessionID, extractor: "vision-rev3")
        try store.insert(w)
        #expect(try store.fetchCameraFeatures(sessionID: sessionID) == [w])
    }
}
