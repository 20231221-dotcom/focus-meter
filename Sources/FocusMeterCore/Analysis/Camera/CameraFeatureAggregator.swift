import Foundation

/// フレームごとの `FaceSample` を 10 秒の窓にまとめて `CameraFeature` を作る。
///
/// 十分なデータが無い特徴量は nil にし、推測で埋めない。
/// 各特徴量の正規化のしきい値は研究開始時の仮説であり、`docs/phase2-camera.md` に根拠を記録している。
public struct CameraFeatureAggregator: Sendable {
    public static let windowLength: TimeInterval = 10
    /// 一時停止などで途中で閉じた窓は、この長さ以上ある場合だけ記録する。
    public static let minimumPartialWindow: TimeInterval = 5
    /// 向き・動き・視線・姿勢を計算するのに必要な、顔を検出できたフレーム数。
    public static let minimumDetectedFrames = 5
    /// まばたきの頻度を計算するのに必要なフレームレート（fps）。これ未満だとまばたきを取りこぼす。
    public static let minimumFPSForBlink = 8.0
    /// まばたきの頻度を計算するのに必要な、顔を検出できた割合。
    public static let minimumDetectedRatioForBlink = 0.5
    /// 頭部の動きと姿勢は、フレームごとの検出の揺れ（ノイズ）を除くため、この幅の区間平均で比べる（秒）。
    /// 実測では、静止時の yaw がフレームごとに ±2° 程度揺れ、そのまま差を取ると静止中でも 16°/秒 になった。
    public static let smoothingBin: TimeInterval = 2
    /// 区間平均を使うのに必要な、区間内のサンプル数。
    static let minimumSamplesPerBin = 3
    /// 視線のばらつきがこの値（目の幅に対する比率）で安定性 0 とする。
    public static let gazeDispersionForZeroStability = 0.15
    /// 顔の上下位置のばらつきがこの値（画像の高さに対する比率）で姿勢の安定性 0 とする。
    public static let postureVerticalSDForZero = 0.05
    /// 顔の大きさ（カメラとの距離）の相対的なばらつきがこの値で姿勢の安定性 0 とする。
    public static let postureSizeRelativeSDForZero = 0.10

    public let sessionID: UUID
    public let extractor: String
    /// 抽出方式がまばたきを測れるか。Vision の目の輪郭はまぶたの閉じ方を反映しないため false にする
    /// （docs/phase2-camera.md の検証結果を参照）。false のときは blinkRate を常に nil にする。
    public let measuresBlinks: Bool
    private var windowStart: Date?
    private var samples: [FaceSample] = []
    private var blinkDetector = BlinkDetector()
    private var blinkCount = 0

    public init(sessionID: UUID, extractor: String, measuresBlinks: Bool) {
        self.sessionID = sessionID
        self.extractor = extractor
        self.measuresBlinks = measuresBlinks
    }

    /// サンプルを追加する。前の窓が閉じた場合はその集計結果を返す。
    public mutating func add(_ sample: FaceSample) -> CameraFeature? {
        var closed: CameraFeature?
        if let start = windowStart {
            let end = start + Self.windowLength
            if sample.timestamp >= end {
                closed = summarize(start: start, end: end)
                // 窓が連続していれば境界から、長い空白があればこのサンプルから新しい窓を始める。
                windowStart = sample.timestamp < end + Self.windowLength ? end : sample.timestamp
                samples = []
                blinkCount = 0
            }
        } else {
            windowStart = sample.timestamp
        }
        samples.append(sample)
        if measuresBlinks, blinkDetector.process(openness: sample.faceDetected ? sample.eyeOpenness : nil, at: sample.timestamp) {
            blinkCount += 1
        }
        return closed
    }

    /// 現在の窓を閉じる（一時停止・終了時）。短すぎる窓は捨てる。
    public mutating func flush(at time: Date) -> CameraFeature? {
        defer { reset() }
        guard let start = windowStart, time.timeIntervalSince(start) >= Self.minimumPartialWindow else { return nil }
        return summarize(start: start, end: min(time, start + Self.windowLength))
    }

    public mutating func reset() {
        windowStart = nil
        samples = []
        blinkCount = 0
        blinkDetector.reset()
    }

    private func summarize(start: Date, end: Date) -> CameraFeature {
        Self.summarize(samples: samples.filter { $0.timestamp < end }, blinkCount: measuresBlinks ? blinkCount : nil,
                       start: start, end: end, sessionID: sessionID, extractor: extractor)
    }

    /// 窓内のサンプルを `smoothingBin` 秒ごとに区切り、各区間の平均を返す（サンプルが少ない区間は除く）。
    static func binMeans(_ samples: [FaceSample], start: Date, value: (FaceSample) -> Double?) -> [(bin: Int, mean: Double)] {
        var bins: [Int: [Double]] = [:]
        for sample in samples {
            guard let v = value(sample) else { continue }
            bins[Int(sample.timestamp.timeIntervalSince(start) / smoothingBin), default: []].append(v)
        }
        return bins.filter { $0.value.count >= minimumSamplesPerBin }
            .compactMap { bin, values in Stats.mean(values).map { (bin, $0) } }
            .sorted { $0.bin < $1.bin }
    }

    /// 窓内のサンプルから特徴量を計算する。
    /// - Parameter blinkCount: まばたきを測れない抽出方式では nil（blinkRate も nil になる）。
    public static func summarize(
        samples: [FaceSample], blinkCount: Int?, start: Date, end: Date, sessionID: UUID, extractor: String
    ) -> CameraFeature {
        let duration = max(end.timeIntervalSince(start), 0.001)
        let detected = samples.filter(\.faceDetected)
        let detectedRatio = samples.isEmpty ? 0 : Double(detected.count) / Double(samples.count)

        func meanOf(_ key: KeyPath<FaceSample, Double?>) -> Double? {
            let values = detected.compactMap { $0[keyPath: key] }
            return values.count >= minimumDetectedFrames ? Stats.mean(values) : nil
        }

        // 頭部の動き: 隣り合う区間（2秒）の平均の |Δyaw| + |Δpitch| を時間あたりにした値（度/秒）。
        var headMotion: Double?
        let yawBins = binMeans(detected, start: start) { $0.yaw }
        let pitchBins = Dictionary(uniqueKeysWithValues: binMeans(detected, start: start) { $0.pitch }.map { ($0.bin, $0.mean) })
        var change = 0.0, pairs = 0
        for (a, b) in zip(yawBins, yawBins.dropFirst()) where b.bin == a.bin + 1 {
            guard let pa = pitchBins[a.bin], let pb = pitchBins[b.bin] else { continue }
            change += abs(b.mean - a.mean) + abs(pb - pa)
            pairs += 1
        }
        if pairs >= 2 { headMotion = change / (Double(pairs) * smoothingBin) }

        // 視線方向の安定性: 瞳の位置のばらつきが小さいほど 1 に近い。
        var gazeStability: Double?
        let gazes = detected.compactMap { s -> (Double, Double)? in
            guard let x = s.gazeX, let y = s.gazeY else { return nil }
            return (x, y)
        }
        if gazes.count >= minimumDetectedFrames,
           let sx = Stats.standardDeviation(gazes.map(\.0)), let sy = Stats.standardDeviation(gazes.map(\.1)) {
            gazeStability = Stats.clamp01(1 - (sx * sx + sy * sy).squareRoot() / gazeDispersionForZeroStability)
        }

        // 姿勢の安定性: 区間（2秒）平均で見た、顔の上下位置と大きさ（距離）の変化が小さいほど 1 に近い。
        var postureStability: Double?
        let ys = binMeans(detected, start: start) { $0.faceCenterY }.map(\.mean)
        let sizes = binMeans(detected, start: start) { $0.faceHeight }.map(\.mean)
        if ys.count >= 3, sizes.count >= 3,
           let sdY = Stats.standardDeviation(ys), let sdSize = Stats.standardDeviation(sizes),
           let meanSize = Stats.mean(sizes), meanSize > 0 {
            let penalty = (sdY / postureVerticalSDForZero + (sdSize / meanSize) / postureSizeRelativeSDForZero) / 2
            postureStability = Stats.clamp01(1 - penalty)
        }

        // まばたき: 顔が見えていた時間あたりの回数（回/分）。フレームレートが低いと取りこぼすため計算しない。
        var blinkRate: Double?
        let fps = Double(samples.count) / duration
        let opennessCount = detected.filter { $0.eyeOpenness != nil }.count
        if let blinkCount, fps >= minimumFPSForBlink, detectedRatio >= minimumDetectedRatioForBlink, opennessCount >= minimumDetectedFrames {
            let visibleMinutes = duration * detectedRatio / 60
            blinkRate = Double(blinkCount) / visibleMinutes
        }

        return CameraFeature(
            sessionID: sessionID, windowStart: start, windowEnd: end,
            frameCount: samples.count, faceDetectedRatio: detectedRatio,
            headYawMean: meanOf(\.yaw), headPitchMean: meanOf(\.pitch), headRollMean: meanOf(\.roll),
            headMotion: headMotion, gazeStability: gazeStability, postureStability: postureStability,
            blinkRate: blinkRate, extractor: extractor
        )
    }
}
