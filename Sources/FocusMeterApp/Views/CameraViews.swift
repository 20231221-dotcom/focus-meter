import AppKit
import Charts
import FocusMeterCore
import SwiftUI

/// macOS の許可ダイアログを出す前に、カメラを使う目的を説明するシート。
struct CameraPermissionSheet: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "camera.viewfinder")
                    .font(.system(size: 34))
                    .foregroundStyle(Theme.brand)
                VStack(alignment: .leading, spacing: 2) {
                    Text("カメラの使用について").font(.title2.weight(.bold))
                    Text("許可する前に、使い方を確認してください。").foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                bullet("checkmark.circle.fill", .green, "顔・頭部の向き、視線、姿勢の変化を数値にします。")
                bullet("checkmark.circle.fill", .green, "解析はこのMacの中だけで行います。")
                bullet("checkmark.circle.fill", .green, "学習中（一時停止中を除く）だけカメラを使います。")
                bullet("xmark.circle.fill", .red, "映像や写真は保存しません。外部にも送信しません。")
                bullet("info.circle.fill", .blue, "保存するのは10秒ごとの数値だけです。「設定・プライバシー」からいつでも削除・停止できます。")
            }

            Text("「続ける」を押すと、macOS の許可ダイアログが表示されます。許可しなくても、学習時間の記録などほかの機能は使えます。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Button("今は使わない") { model.isShowingCameraExplanation = false }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("続ける") { Task { await model.requestCameraAccess() } }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.brand)
            }
        }
        .padding(28)
        .frame(width: 520)
    }

    private func bullet(_ symbol: String, _ color: Color, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(color)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// カメラの状態に応じた操作ボタン（許可・システム設定・再試行）。
struct CameraStatusActions: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        switch model.cameraStatus {
        case .permissionRequired:
            if model.cameraAuthorization == .notDetermined {
                Button("カメラの使用を許可…") { model.showCameraExplanation() }
            } else {
                Button("システム設定を開く") { PrivacyPermission.camera.openSystemSettings() }
            }
        case .failed:
            Button("再試行") { model.retryCamera() }
        default:
            EmptyView()
        }
    }
}

/// 直近の顔検出の状態（毎フレームではなく 0.5 秒ごとに更新）。
struct CameraLiveIndicator: View {
    let live: CameraLiveSample?

    var body: some View {
        if let live {
            HStack(spacing: 6) {
                Image(systemName: live.sample.faceDetected ? "face.smiling" : "person.crop.circle.badge.questionmark")
                    .foregroundStyle(live.sample.faceDetected ? .green : .orange)
                Text(live.sample.faceDetected ? "顔を検出しています" : "顔が見つかりません")
                    .font(.caption.weight(.medium))
                Text(String(format: "%.0f fps", live.processedFPS))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

enum CameraFormat {
    static func percent(_ value: Double?) -> String? { value.map { String(format: "%.0f", $0 * 100) } }
    static func degrees(_ value: Double?) -> String? { value.map { String(format: "%+.0f", $0) } }
    static func decimal(_ value: Double?) -> String? { value.map { String(format: "%.1f", $0) } }
}

/// 10 秒窓のカメラ特徴量の一覧。値が計算できなかった項目は「—」で表示する。
struct CameraFeatureGrid: View {
    let feature: CameraFeature?
    var columns = 3

    var body: some View {
        let waiting = feature == nil ? "データ取得待ち" : "データ不足"
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .topLeading), count: columns), alignment: .leading, spacing: 14) {
            MetricView(label: "顔の検出率", value: CameraFormat.percent(feature?.faceDetectedRatio), unit: "%")
            MetricView(label: "顔の向き（左右）", value: CameraFormat.degrees(feature?.headYawMean), unit: "°", placeholder: waiting)
            MetricView(label: "顔の向き（上下）", value: CameraFormat.degrees(feature?.headPitchMean), unit: "°", placeholder: waiting)
            MetricView(label: "視線方向の安定性", value: CameraFormat.percent(feature?.gazeStability), unit: "%", placeholder: waiting)
            MetricView(label: "姿勢の安定性", value: CameraFormat.percent(feature?.postureStability), unit: "%", placeholder: waiting)
            MetricView(label: "頭部の動き", value: CameraFormat.decimal(feature?.headMotion), unit: "°/秒", placeholder: waiting)
            MetricView(
                label: "まばたき", value: CameraFormat.decimal(feature?.blinkRate), unit: "回/分",
                placeholder: VisionFaceExtractor.measuresBlinks ? waiting : "現在の方式では測定できません"
            )
            MetricView(label: "顔の傾き", value: CameraFormat.degrees(feature?.headRollMean), unit: "°", placeholder: waiting)
            MetricView(label: "解析したフレーム", value: feature.map { "\($0.frameCount)" }, unit: "枚")
        }
    }
}

/// リアルタイム分析画面のカメラ領域。
struct CameraAnalysisCard: View {
    @Environment(AppModel.self) private var model
    @AppStorage("showCameraPreview") private var showPreview = true

    var body: some View {
        let latest = model.recentCameraFeatures.last
        Card(title: "カメラ特徴量", subtitle: "直近10秒の集計値。映像は保存しません。", symbol: "camera") {
            HStack {
                StatusBadge(status: model.cameraStatus)
                CameraLiveIndicator(live: model.cameraLive)
                Spacer()
                CameraStatusActions()
                if model.cameraCaptureSession != nil {
                    Toggle("プレビュー", isOn: $showPreview).toggleStyle(.switch).controlSize(.small)
                }
            }
            if model.cameraStatus != .active {
                Text(model.cameraStatus.detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(alignment: .top, spacing: 18) {
                if showPreview, let session = model.cameraCaptureSession {
                    CameraPreviewView(session: session)
                        .frame(width: 240, height: 180)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(alignment: .bottomLeading) {
                            Text("プレビュー（保存されません）")
                                .font(.caption2)
                                .padding(4)
                                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 4))
                                .padding(6)
                        }
                }
                CameraFeatureGrid(feature: latest)
            }

            if model.recentCameraFeatures.count >= 2 {
                Chart(model.recentCameraFeatures) { feature in
                    LineMark(
                        x: .value("時刻", feature.windowEnd),
                        y: .value("顔の検出率（%）", feature.faceDetectedRatio * 100)
                    )
                    .foregroundStyle(Theme.brand)
                    .interpolationMethod(.monotone)
                }
                .chartYScale(domain: 0...100)
                .chartYAxisLabel("顔の検出率 %")
                .frame(height: 120)
            }
        }
    }
}
