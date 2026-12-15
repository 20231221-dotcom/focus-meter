import CoreVideo
import FocusMeterCore
import Foundation
import Vision

/// Vision フレームワークで 1 フレームから顔の数値を取り出す。
/// 画像は解析に使うだけで、保持・保存しない。
///
/// MediaPipe Face Landmarker は macOS 向けの公式 SDK が無いため、macOS 標準の Vision を使っている
/// （経緯は docs/phase2-camera.md）。
enum VisionFaceExtractor {
    static let identifier = "vision-rev3"
    /// Vision の目の輪郭は、まぶたを閉じても形がほとんど変わらない（実測: 意図的なまばたき中も開き具合 0.22〜0.27）。
    /// そのため、この方式ではまばたきを測定しない。
    static let measuresBlinks = false

    static func sample(from pixelBuffer: CVPixelBuffer, at timestamp: Date) throws -> FaceSample {
        let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up)

        // 1. 顔の検出と頭部の向き（rev3 で yaw・pitch・roll が得られる）。
        let rectangles = VNDetectFaceRectanglesRequest()
        rectangles.revision = VNDetectFaceRectanglesRequestRevision3
        try handler.perform([rectangles])
        // 複数の顔が写っている場合は、一番大きい（＝最も手前の）顔を本人とみなす。
        guard let face = rectangles.results?.max(by: { area($0.boundingBox) < area($1.boundingBox) }) else {
            return .noFace(at: timestamp)
        }

        // 2. その顔の特徴点（目の輪郭・瞳）。
        let landmarksRequest = VNDetectFaceLandmarksRequest()
        landmarksRequest.revision = VNDetectFaceLandmarksRequestRevision3
        landmarksRequest.inputFaceObservations = [face]
        try handler.perform([landmarksRequest])
        let landmarks = landmarksRequest.results?.first?.landmarks

        let box = face.boundingBox
        var sample = FaceSample(
            timestamp: timestamp,
            faceDetected: true,
            yaw: face.yaw.map { degrees($0.doubleValue) },
            pitch: face.pitch.map { degrees($0.doubleValue) },
            roll: face.roll.map { degrees($0.doubleValue) },
            faceCenterX: box.midX,
            faceCenterY: box.midY,
            faceHeight: box.height
        )

        if let landmarks {
            let left = eyeMeasures(eye: landmarks.leftEye, pupil: landmarks.leftPupil)
            let right = eyeMeasures(eye: landmarks.rightEye, pupil: landmarks.rightPupil)
            let measures = [left, right].compactMap { $0 }
            if !measures.isEmpty {
                sample.eyeOpenness = measures.map(\.openness).reduce(0, +) / Double(measures.count)
                let gazes = measures.compactMap(\.gaze)
                if !gazes.isEmpty {
                    sample.gazeX = gazes.map(\.x).reduce(0, +) / Double(gazes.count)
                    sample.gazeY = gazes.map(\.y).reduce(0, +) / Double(gazes.count)
                }
            }
        }
        return sample
    }

    private struct EyeMeasures {
        var openness: Double
        var gaze: (x: Double, y: Double)?
    }

    /// 目の輪郭の外接矩形から開き具合（高さ÷幅）を、瞳の位置から視線のずれを求める。
    /// 座標は顔の矩形に対する正規化座標（縦横の比率は顔の矩形に依存するが、同じ人の時系列比較には使える）。
    private static func eyeMeasures(eye: VNFaceLandmarkRegion2D?, pupil: VNFaceLandmarkRegion2D?) -> EyeMeasures? {
        guard let eye, eye.pointCount >= 4 else { return nil }
        let points = eye.normalizedPoints
        let xs = points.map { Double($0.x) }, ys = points.map { Double($0.y) }
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return nil }
        let width = maxX - minX, height = maxY - minY
        guard width > 0 else { return nil }
        var result = EyeMeasures(openness: height / width)
        if let pupil, pupil.pointCount >= 1 {
            let p = pupil.normalizedPoints[0]
            result.gaze = ((Double(p.x) - (minX + maxX) / 2) / width, (Double(p.y) - (minY + maxY) / 2) / width)
        }
        return result
    }

    private static func area(_ rect: CGRect) -> CGFloat { rect.width * rect.height }
    private static func degrees(_ radians: Double) -> Double { radians * 180 / .pi }
}
