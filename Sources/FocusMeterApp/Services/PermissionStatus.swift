import AppKit
import AVFoundation
import CoreGraphics

/// macOS のプライバシー権限。
/// ここでは「現在の状態の確認」と「システム設定を開く」だけを行う。
/// 許可の要求（ダイアログ表示）は、目的を説明する画面を挟んで各 Phase で実装する。
enum PrivacyPermission: String, CaseIterable, Identifiable {
    case camera
    case inputMonitoring
    case screenRecording

    var id: String { rawValue }

    var title: String {
        switch self {
        case .camera: "カメラ"
        case .inputMonitoring: "入力監視"
        case .screenRecording: "画面収録"
        }
    }

    var symbolName: String {
        switch self {
        case .camera: "camera"
        case .inputMonitoring: "keyboard"
        case .screenRecording: "rectangle.dashed.badge.record"
        }
    }

    /// 権限を求める前にユーザーへ示す目的の説明。
    var purpose: String {
        switch self {
        case .camera:
            "顔・頭部の向き、視線、姿勢の変化を Mac の中で数値化するために使います。映像そのものは保存も送信もしません。"
        case .inputMonitoring:
            "キーボードとマウスの「操作回数」を数えるために使います。押したキー・入力した文字・パスワード・メッセージ本文・クリックした場所は取得しません。"
        case .screenRecording:
            "任意機能です。有効にした場合のみ、学習画面の種類を判定するために使います。初期状態では使用しません。画像は保存しません。"
        }
    }

    /// この権限を使う機能の実装予定。
    var plannedPhase: Int {
        switch self {
        case .camera: 2
        case .inputMonitoring: 3
        case .screenRecording: 6
        }
    }

    /// この権限を使う機能が実装済みか。
    var isImplemented: Bool { self == .camera || self == .inputMonitoring }

    /// システム設定の該当ページ。
    var settingsURL: URL? {
        let anchor = switch self {
        case .camera: "Privacy_Camera"
        case .inputMonitoring: "Privacy_ListenEvent"
        case .screenRecording: "Privacy_ScreenCapture"
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")
    }

    /// 現在の状態。確認のみで、許可ダイアログは表示しない。
    var currentState: PermissionState {
        switch self {
        case .camera:
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .authorized: .granted
            case .denied: .denied
            case .restricted: .restricted
            case .notDetermined: .notDetermined
            @unknown default: .unknown
            }
        case .inputMonitoring:
            // CGPreflight は「未確認」と「拒否」を区別できない。
            CGPreflightListenEventAccess() ? .granted : .notGranted
        case .screenRecording:
            CGPreflightScreenCaptureAccess() ? .granted : .notGranted
        }
    }

    func openSystemSettings() {
        guard let settingsURL else { return }
        NSWorkspace.shared.open(settingsURL)
    }
}

enum PermissionState: Equatable {
    case granted
    case denied
    case restricted
    case notDetermined
    /// 未確認か拒否かを OS から判別できない状態。
    case notGranted
    case unknown

    var title: String {
        switch self {
        case .granted: "許可済み"
        case .denied: "拒否されています"
        case .restricted: "制限されています"
        case .notDetermined: "未確認"
        case .notGranted: "未許可"
        case .unknown: "不明"
        }
    }
}
