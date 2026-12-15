import Foundation

/// 1フレームから抽出した顔の数値。映像そのものは含まない。
/// 座標は画像全体を 0〜1 に正規化した値（原点は左下）。
public struct FaceSample: Equatable, Sendable {
    public var timestamp: Date
    public var faceDetected: Bool
    /// 頭部の向き（度）。yaw: 左右、pitch: 上下（正がうつむき）、roll: 傾き。
    public var yaw: Double?
    public var pitch: Double?
    public var roll: Double?
    /// 顔の中心位置と大きさ（姿勢の変化の手がかり）。
    public var faceCenterX: Double?
    public var faceCenterY: Double?
    public var faceHeight: Double?
    /// 目の開き具合（目の輪郭の 高さ÷幅、両目の平均）。
    public var eyeOpenness: Double?
    /// 目の中心から見た瞳の位置（目の幅で正規化、両目の平均）。視線方向の推定値。
    public var gazeX: Double?
    public var gazeY: Double?

    public init(
        timestamp: Date, faceDetected: Bool,
        yaw: Double? = nil, pitch: Double? = nil, roll: Double? = nil,
        faceCenterX: Double? = nil, faceCenterY: Double? = nil, faceHeight: Double? = nil,
        eyeOpenness: Double? = nil, gazeX: Double? = nil, gazeY: Double? = nil
    ) {
        self.timestamp = timestamp; self.faceDetected = faceDetected
        self.yaw = yaw; self.pitch = pitch; self.roll = roll
        self.faceCenterX = faceCenterX; self.faceCenterY = faceCenterY; self.faceHeight = faceHeight
        self.eyeOpenness = eyeOpenness; self.gazeX = gazeX; self.gazeY = gazeY
    }

    public static func noFace(at timestamp: Date) -> FaceSample {
        FaceSample(timestamp: timestamp, faceDetected: false)
    }
}

/// 平均・標準偏差などの小さな統計関数。
public enum Stats {
    public static func mean(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }

    /// 母標準偏差。
    public static func standardDeviation(_ values: [Double]) -> Double? {
        guard let m = mean(values) else { return nil }
        return (values.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(values.count)).squareRoot()
    }

    public static func clamp01(_ value: Double) -> Double { min(1, max(0, value)) }

    /// ピアソンの相関係数。3 件未満、またはどちらかにばらつきが無ければ nil。
    public static func correlation(_ xs: [Double], _ ys: [Double]) -> Double? {
        guard xs.count == ys.count, xs.count >= 3, let mx = mean(xs), let my = mean(ys) else { return nil }
        var sxy = 0.0, sxx = 0.0, syy = 0.0
        for (x, y) in zip(xs, ys) {
            sxy += (x - mx) * (y - my); sxx += (x - mx) * (x - mx); syy += (y - my) * (y - my)
        }
        guard sxx > 1e-12, syy > 1e-12 else { return nil }
        return sxy / (sxx * syy).squareRoot()
    }
}
