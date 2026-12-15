import AVFoundation
import FocusMeterCore
import Foundation

/// カメラ映像を取得し、フレームごとに顔の数値を取り出して 10 秒単位に集計する。
///
/// - 映像フレームは解析後すぐに破棄し、保存・送信しない。
/// - 状態はすべて `queue` 上でだけ読み書きする（そのため @unchecked Sendable）。
final class CameraAnalyzer: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    enum Event: Sendable {
        case started
        /// 画面表示用の直近の状態（0.5 秒ごと）。
        case live(CameraLiveSample)
        /// 10 秒窓の集計結果。
        case window(CameraFeature)
        case failed(String)
        case stopped
    }

    /// 解析する最大フレームレート。CPU 負荷とまばたき検出（8fps 以上が必要）のバランスで決めた値。
    static let targetFPS: Double = 15

    let captureSession = AVCaptureSession()
    private let queue = DispatchQueue(label: "app.focusmeter.camera", qos: .userInitiated)
    private let handler: @Sendable (Event) -> Void
    private var isConfigured = false
    private var aggregator: CameraFeatureAggregator?
    private var lastProcessedAt: CFTimeInterval = 0
    private var lastLiveEventAt: CFTimeInterval = 0
    private var recentFrameTimes: [CFTimeInterval] = []
    private var observers: [NSObjectProtocol] = []
    /// 開発用の診断ログ。環境変数 FOCUSMETER_SAMPLE_LOG にパスを指定したときだけ、
    /// フレームごとの数値（画像ではない）を CSV に書き出す。通常の利用では作られない。
    private let diagnosticLog = DiagnosticSampleLog(path: ProcessInfo.processInfo.environment["FOCUSMETER_SAMPLE_LOG"])

    init(handler: @escaping @Sendable (Event) -> Void) {
        self.handler = handler
        super.init()
        observers.append(NotificationCenter.default.addObserver(
            forName: AVCaptureSession.runtimeErrorNotification, object: captureSession, queue: nil
        ) { [weak self] note in
            guard let self else { return }
            let message = (note.userInfo?[AVCaptureSessionErrorKey] as? Error)?.localizedDescription ?? "不明なエラー"
            queue.async { self.failIfAnalyzing("カメラでエラーが発生しました: \(message)") }
        })
        observers.append(NotificationCenter.default.addObserver(
            forName: AVCaptureSession.wasInterruptedNotification, object: captureSession, queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            queue.async { self.failIfAnalyzing("カメラが他のアプリに使われているか、接続が切れました。") }
        })
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    enum SetupError: LocalizedError {
        case noCamera
        case cannotAddInput
        case cannotAddOutput

        var errorDescription: String? {
            switch self {
            case .noCamera: "使用できるカメラが見つかりません。"
            case .cannotAddInput: "カメラの映像を取得できませんでした。"
            case .cannotAddOutput: "カメラ映像の解析を開始できませんでした。"
            }
        }
    }

    /// 解析を開始する。権限の確認は呼び出し側で済ませておく。
    func start(sessionID: UUID) {
        queue.async { [self] in
            do {
                try configureIfNeeded()
                aggregator = CameraFeatureAggregator(
                    sessionID: sessionID, extractor: VisionFaceExtractor.identifier,
                    measuresBlinks: VisionFaceExtractor.measuresBlinks
                )
                recentFrameTimes = []
                if !captureSession.isRunning { captureSession.startRunning() }
                guard captureSession.isRunning else {
                    fail("カメラを起動できませんでした。")
                    return
                }
                handler(.started)
            } catch {
                fail(error.localizedDescription)
            }
        }
    }

    /// 解析を止める。途中の窓は 5 秒以上あれば集計して送る。
    func stop() {
        queue.async { [self] in
            if let feature = aggregator?.flush(at: Date()) { handler(.window(feature)) }
            aggregator = nil
            if captureSession.isRunning { captureSession.stopRunning() }
            handler(.stopped)
        }
    }

    private func failIfAnalyzing(_ message: String) {
        guard aggregator != nil else { return }
        fail(message)
    }

    private func fail(_ message: String) {
        aggregator = nil
        if captureSession.isRunning { captureSession.stopRunning() }
        handler(.failed(message))
    }

    private func configureIfNeeded() throws {
        guard !isConfigured else { return }
        guard let device = AVCaptureDevice.default(for: .video) else { throw SetupError.noCamera }
        let input = try AVCaptureDeviceInput(device: device)

        captureSession.beginConfiguration()
        defer { captureSession.commitConfiguration() }
        if captureSession.canSetSessionPreset(.vga640x480) {
            captureSession.sessionPreset = .vga640x480 // 顔の解析には十分で、負荷を抑えられる解像度
        }
        guard captureSession.canAddInput(input) else { throw SetupError.cannotAddInput }
        captureSession.addInput(input)

        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
        output.setSampleBufferDelegate(self, queue: queue)
        guard captureSession.canAddOutput(output) else { throw SetupError.cannotAddOutput }
        captureSession.addOutput(output)
        isConfigured = true
    }

    // MARK: - フレーム処理（queue 上で呼ばれる）

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard aggregator != nil else { return }
        let now = CACurrentMediaTime()
        guard now - lastProcessedAt >= 1 / Self.targetFPS else { return }
        lastProcessedAt = now
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }

        let timestamp = Date()
        let sample: FaceSample
        do {
            sample = try VisionFaceExtractor.sample(from: pixelBuffer, at: timestamp)
        } catch {
            // 1フレームの解析失敗は「顔なし」として扱わず、そのフレームを集計から除く。
            // 失敗が続く場合は画面の状態（データ取得待ち）で分かる。
            return
        }

        diagnosticLog?.write(sample)
        if let feature = aggregator?.add(sample) { handler(.window(feature)) }

        recentFrameTimes.append(now)
        recentFrameTimes.removeAll { now - $0 > 2 }
        if now - lastLiveEventAt >= 0.5 {
            lastLiveEventAt = now
            let fps = Double(recentFrameTimes.count) / 2
            handler(.live(CameraLiveSample(sample: sample, processedFPS: fps)))
        }
    }
}

/// 画面表示用の、直近フレームの状態。
struct CameraLiveSample: Sendable, Equatable {
    var sample: FaceSample
    var processedFPS: Double
}

/// 開発用: FaceSample を CSV に追記する。
private final class DiagnosticSampleLog {
    private let handle: FileHandle

    init?(path: String?) {
        guard let path, !path.isEmpty else { return nil }
        FileManager.default.createFile(atPath: path, contents: Data("t,face,yaw,pitch,roll,cx,cy,h,open,gx,gy\n".utf8))
        guard let handle = FileHandle(forWritingAtPath: path) else { return nil }
        handle.seekToEndOfFile()
        self.handle = handle
    }

    func write(_ s: FaceSample) {
        func f(_ v: Double?) -> String { v.map { String(format: "%.4f", $0) } ?? "" }
        let line = [String(format: "%.3f", s.timestamp.timeIntervalSince1970), s.faceDetected ? "1" : "0",
                    f(s.yaw), f(s.pitch), f(s.roll), f(s.faceCenterX), f(s.faceCenterY), f(s.faceHeight),
                    f(s.eyeOpenness), f(s.gazeX), f(s.gazeY)].joined(separator: ",") + "\n"
        handle.write(Data(line.utf8))
    }
}
