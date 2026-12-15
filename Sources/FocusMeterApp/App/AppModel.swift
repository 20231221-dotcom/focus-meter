import AVFoundation
import CoreGraphics
import FocusMeterCore
import Foundation
import Observation

/// サイドバーの画面。
enum Screen: String, CaseIterable, Identifiable, Hashable {
    case dashboard
    case sessionSetup
    case realtime
    case reports
    case advisor
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dashboard: "ダッシュボード"
        case .sessionSetup: "学習セッション設定"
        case .realtime: "リアルタイム分析"
        case .reports: "分析レポート"
        case .advisor: "AI学習アドバイザー"
        case .settings: "設定・プライバシー"
        }
    }

    var symbolName: String {
        switch self {
        case .dashboard: "gauge.with.dots.needle.67percent"
        case .sessionSetup: "slider.horizontal.3"
        case .realtime: "waveform.path.ecg"
        case .reports: "chart.bar.xaxis"
        case .advisor: "sparkles"
        case .settings: "lock.shield"
        }
    }
}

/// ユーザーに表示するエラー。エラーは握りつぶさず、必ずここを通して表示する。
struct PresentedError: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

/// アプリ全体の状態。画面はこのモデルを通してデータを読み書きする。
@MainActor
@Observable
final class AppModel {
    /// データベースを開けなかった場合は nil（その場合 `storeOpenError` に理由が入る）。
    private(set) var store: FocusMeterStore?
    private(set) var storeOpenError: String?
    /// デモデータ（別のデータベース）を表示中か。起動時は常に false（実際の記録を表示する）。
    private(set) var isDemoMode = false

    var selection: Screen = .dashboard
    private(set) var settings: UserSettings = .default
    private(set) var activeSession: StudySession?
    private(set) var sessions: [StudySession] = []
    private(set) var dataSummary: DataSummary?
    /// レポート用に読み込んだ全期間の記録。
    private(set) var reportScores: [FocusScore] = []
    private(set) var reportPCFeatures: [PCFeature] = []
    private(set) var reportSelfReports: [SelfReport] = []
    private(set) var reportLearningResults: [LearningResult] = []

    // MARK: 個人別分析
    /// 終了したセッションの要約（自己評価・学習成果を含む）。
    private(set) var sessionSummaries: [SessionSummary] = []
    /// 個人モデルの学習・検証結果（最新のデータで計算）。
    private(set) var personalEvaluation: PersonalModelEvaluation?
    private(set) var personalModels: [PersonalModel] = []
    /// 経過時間ごとの FMI の変化（集中低下の予測に使う）。
    private(set) var declinePattern: DeclinePattern?
    /// 本人の通常の中断頻度（回/時）。
    private(set) var personalPausesPerHour: Double?
    /// 使用中の個人モデル（共通モデルより有効と検証できたもの）。無ければ共通モデル。
    var activePersonalModel: PersonalModel? { personalModels.first { $0.isActive } }
    var draftPlan = SessionPlan()
    var presentedError: PresentedError?
    var isConfirmingFinish = false
    /// 前回のセッションが正常に終了しなかった場合の通知。
    var recoveryNotice: String?

    // MARK: カメラ分析の状態
    enum CameraRuntime: Equatable {
        case stopped
        case starting
        case running
        case failed(String)
    }

    private(set) var cameraAuthorization: PermissionState = PrivacyPermission.camera.currentState
    private(set) var cameraRuntime: CameraRuntime = .stopped
    /// 直近フレームの状態（画面表示用、保存しない）。
    private(set) var cameraLive: CameraLiveSample?
    /// 現在のセッションで記録した 10 秒窓（画面表示用に直近分だけ保持）。
    private(set) var recentCameraFeatures: [CameraFeature] = []
    /// カメラの許可を求める前の説明シート。
    var isShowingCameraExplanation = false
    private var cameraAnalyzer: CameraAnalyzer?
    private var cameraRunningSessionID: UUID?
    private var cameraFeaturesSessionID: UUID?
    private var hasShownCameraExplanation = false
    static let recentCameraFeatureLimit = 60

    // MARK: PC 操作分析の状態
    private(set) var inputMonitoringGranted = PCActivityMonitor.isInputMonitoringGranted
    private(set) var pcLive: PCLiveState?
    /// 現在のセッションで記録した 10 秒窓（画面表示用に直近分だけ保持）。
    private(set) var recentPCFeatures: [PCFeature] = []
    var isShowingInputMonitoringExplanation = false
    /// 入力監視の許可を求めた後（macOS では、許可の反映にアプリの再起動が必要な場合がある）。
    private(set) var hasRequestedInputMonitoring = false
    private var pcMonitor: PCActivityMonitor?
    private var pcRunningSessionID: UUID?
    private var pcFeaturesSessionID: UUID?

    // MARK: FMI の状態
    /// 最新の計算結果（平滑化前の値・内訳・信頼度）。学習中でなければ nil。
    private(set) var latestFMI: FMIResult?
    /// 表示用の平滑化した FMI。データ不足のときは nil（古い値を残さない）。
    private(set) var displayedFMI: Double?
    /// 現在のセッションの FMI の記録（グラフ用）。
    private(set) var recentFocusScores: [FocusScore] = []
    private var fmiTimer: Timer?
    private var fmiSmoother = FMISmoother()
    private var fmiSessionID: UUID?
    static let fmiInterval: TimeInterval = 10

    init() {
        do {
            let store = try FocusMeterStore(fileURL: FocusMeterStore.defaultFileURL())
            self.store = store
            settings = try store.loadSettings()
            draftPlan = SessionPlan(
                learningStyle: settings.defaultLearningStyle,
                plannedDuration: settings.defaultPlannedDuration,
                targetApps: settings.defaultTargetApps
            )
            restoreUnfinishedSession(from: store)
            reload()
            updateAnalysisModules()
        } catch {
            storeOpenError = error.localizedDescription
        }
    }

    /// テスト・プレビュー用。
    init(store: FocusMeterStore) {
        self.store = store
        reload()
    }

    private func restoreUnfinishedSession(from store: FocusMeterStore) {
        do {
            let unfinished = try store.fetchUnfinishedSessions()
            guard let latest = unfinished.first else { return }
            activeSession = latest
            if latest.state == .running {
                recoveryNotice = "前回の学習セッション「\(latest.plan.subject)」は正常に終了されませんでした。アプリが閉じていた時間が学習時間に含まれている可能性があります。"
            }
            if unfinished.count > 1 {
                recoveryNotice = (recoveryNotice.map { $0 + "\n" } ?? "")
                    + "終了していないセッションが他に \(unfinished.count - 1) 件あります。"
            }
        } catch {
            report("前回のセッションを復元できませんでした", error)
        }
    }

    // MARK: - 読み込み

    func reload() {
        guard let store else { return }
        do {
            sessions = try store.fetchSessions()
            dataSummary = try store.summary()
            reportScores = try store.fetchFocusScores()
            reportPCFeatures = try store.fetchPCFeatures()
            reportSelfReports = try store.fetchSelfReports()
            reportLearningResults = try store.fetchLearningResults()
            personalModels = try store.fetchPersonalModels()
            loadActivePersonalWeights()
            refreshPersonalAnalysis()
        } catch {
            report("データを読み込めませんでした", error)
        }
    }

    // MARK: - 学習セッション

    func startSession(plan: SessionPlan) {
        guard let store else { return }
        guard !isDemoMode else {
            presentedError = PresentedError(title: "デモデータの表示中です", message: "学習セッションを記録するには、設定・プライバシー画面で「デモデータの表示を終了」してください。")
            return
        }
        guard activeSession == nil else {
            presentedError = PresentedError(title: "セッションを開始できません", message: "すでに進行中の学習セッションがあります。終了してから新しいセッションを開始してください。")
            return
        }
        do {
            try plan.validate()
            var session = StudySession(plan: plan)
            try session.clock.start(at: Date())
            try store.saveSession(session)
            activeSession = session
            selection = .dashboard
            reload()
            clearCameraFailure()
            updateAnalysisModules()
        } catch {
            report("セッションを開始できませんでした", error)
        }
    }

    func pauseSession() {
        mutateActiveSession("一時停止できませんでした") { try $0.clock.pause(at: Date()) }
        updateAnalysisModules()
    }

    func resumeSession() {
        mutateActiveSession("再開できませんでした") { try $0.clock.resume(at: Date()) }
        clearCameraFailure()
        updateAnalysisModules()
    }

    /// セッションを終了する。振り返り（自己評価・学習成果）があれば一緒に保存する。
    func finishSession(review: SessionReview? = nil) {
        guard let sessionID = activeSession?.id else { return }
        let now = Date()
        mutateActiveSession("セッションを終了できませんでした") { try $0.clock.finish(at: now) }
        guard activeSession?.state == .finished else { return }
        activeSession = nil
        updateAnalysisModules()
        if let review {
            saveReview(review, sessionID: sessionID, at: now)
        }
        reload()
        if review?.focusRating != nil { retrainPersonalModel(automatic: true) }
    }

    private func saveReview(_ review: SessionReview, sessionID: UUID, at date: Date) {
        guard let store else { return }
        do {
            try store.database.transaction {
                if let rating = review.focusRating {
                    try store.insert(SelfReport(sessionID: sessionID, createdAt: date, focusRating: rating, fatigueRating: review.fatigueRating, note: review.note))
                }
                for result in review.results {
                    try store.insert(LearningResult(sessionID: sessionID, createdAt: date, kind: result.kind, value: result.value, maxValue: result.maxValue, note: result.note))
                }
            }
        } catch {
            report("振り返りを保存できませんでした", error)
        }
    }

    func pauseForTermination() {
        if activeSession?.state == .running { pauseSession() }
        stopCamera()
        stopPCActivity()
        stopFMIEngine()
    }

    private func mutateActiveSession(_ failureTitle: String, _ mutate: (inout StudySession) throws -> Void) {
        guard let store, var session = activeSession else { return }
        do {
            try mutate(&session)
            try store.saveSession(session)
            activeSession = session
        } catch {
            report(failureTitle, error)
        }
    }

    // MARK: - 設定

    func updateSettings(_ mutate: (inout UserSettings) -> Void) {
        guard let store else { return }
        var updated = settings
        mutate(&updated)
        do {
            try store.saveSettings(updated)
            settings = updated
        } catch {
            report("設定を保存できませんでした", error)
        }
        updateAnalysisModules()
    }

    /// すべての分析機能を停止する（学習時間の記録は続ける）。
    func stopAllAnalysis() { updateSettings { $0.analysisEnabled = false } }
    func resumeAnalysis() { updateSettings { $0.analysisEnabled = true } }

    // MARK: - 分析機能の状態（実装済みの範囲を正直に表示する）

    var cameraStatus: AnalysisModuleStatus {
        guard settings.isCameraAnalysisActive else { return .disabledByUser }
        guard cameraAuthorization == .granted else { return .permissionRequired("カメラ") }
        if case let .failed(message) = cameraRuntime { return .failed(message) }
        guard activeSession?.state == .running else { return .idle }
        guard cameraRuntime == .running, recentCameraFeatures.last != nil else { return .waitingForData }
        return .active
    }

    // MARK: - カメラ分析

    /// 現在の設定・権限・セッション状態に合わせて、各分析機能を開始または停止する。
    func updateAnalysisModules() {
        updateCameraAnalysis()
        updatePCActivityAnalysis()
        updateFMIEngine()
    }

    /// カメラ分析を開始または停止する。
    private func updateCameraAnalysis() {
        let wanted = settings.isCameraAnalysisActive
        let running = activeSession?.state == .running ? activeSession : nil

        // 許可を求める前に、必ず目的を説明する（起動ごとに1回まで）。
        if wanted, running != nil, cameraAuthorization == .notDetermined, !hasShownCameraExplanation {
            hasShownCameraExplanation = true
            isShowingCameraExplanation = true
        }

        if wanted, cameraAuthorization == .granted, let session = running {
            if case .failed = cameraRuntime { return } // 失敗後は利用者の「再試行」か状態変化まで再起動しない
            if cameraRunningSessionID != session.id { startCamera(sessionID: session.id) }
        } else if cameraRunningSessionID != nil {
            stopCamera()
        }
    }

    /// 説明シートで「続ける」を押したときに、macOS の許可ダイアログを表示する。
    func requestCameraAccess() async {
        isShowingCameraExplanation = false
        _ = await AVCaptureDevice.requestAccess(for: .video)
        refreshCameraAuthorization()
    }

    func showCameraExplanation() { isShowingCameraExplanation = true }

    func refreshCameraAuthorization() {
        cameraAuthorization = PrivacyPermission.camera.currentState
        updateAnalysisModules()
    }

    func retryCamera() {
        clearCameraFailure()
        updateAnalysisModules()
    }

    /// プレビュー表示用（分析中のみ）。
    var cameraCaptureSession: AVCaptureSession? {
        cameraRuntime == .running ? cameraAnalyzer?.captureSession : nil
    }

    private func clearCameraFailure() {
        if case .failed = cameraRuntime { cameraRuntime = .stopped }
    }

    private func startCamera(sessionID: UUID) {
        let analyzer = cameraAnalyzer ?? makeCameraAnalyzer()
        cameraAnalyzer = analyzer
        if cameraFeaturesSessionID != sessionID {
            cameraFeaturesSessionID = sessionID
            recentCameraFeatures = []
        }
        cameraRunningSessionID = sessionID
        cameraRuntime = .starting
        cameraLive = nil
        analyzer.start(sessionID: sessionID)
    }

    private func stopCamera() {
        guard cameraRunningSessionID != nil else { return }
        cameraRunningSessionID = nil
        cameraRuntime = .stopped
        cameraLive = nil
        cameraAnalyzer?.stop()
    }

    private func makeCameraAnalyzer() -> CameraAnalyzer {
        CameraAnalyzer { [weak self] event in
            // メインキューに順番どおりに渡す（窓の保存順を保つため Task ではなく DispatchQueue を使う）。
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.handleCameraEvent(event) }
            }
        }
    }

    private func handleCameraEvent(_ event: CameraAnalyzer.Event) {
        switch event {
        case .started:
            if cameraRunningSessionID != nil { cameraRuntime = .running }
        case let .live(sample):
            if cameraRunningSessionID != nil { cameraLive = sample }
        case let .window(feature):
            if feature.sessionID == cameraFeaturesSessionID {
                recentCameraFeatures.append(feature)
                if recentCameraFeatures.count > Self.recentCameraFeatureLimit {
                    recentCameraFeatures.removeFirst(recentCameraFeatures.count - Self.recentCameraFeatureLimit)
                }
            }
            do {
                try store?.insert(feature)
                dataSummary = try store?.summary()
            } catch {
                report("カメラ特徴量を保存できませんでした", error)
            }
        case let .failed(message):
            cameraRunningSessionID = nil
            cameraLive = nil
            cameraRuntime = .failed(message)
        case .stopped:
            break
        }
    }

    var pcActivityStatus: AnalysisModuleStatus {
        guard settings.isPCActivityAnalysisActive else { return .disabledByUser }
        guard activeSession?.state == .running else { return .idle }
        guard pcRunningSessionID != nil, recentPCFeatures.last != nil else { return .waitingForData }
        return .active
    }

    // MARK: - PC 操作分析

    private func updatePCActivityAnalysis() {
        let running = activeSession?.state == .running ? activeSession : nil
        if settings.isPCActivityAnalysisActive, let session = running {
            if pcRunningSessionID != session.id { startPCActivity(session: session) }
        } else if pcRunningSessionID != nil {
            stopPCActivity()
        }
    }

    private func startPCActivity(session: StudySession) {
        let monitor = pcMonitor ?? PCActivityMonitor { [weak self] event in self?.handlePCEvent(event) }
        pcMonitor = monitor
        let isNewSession = pcFeaturesSessionID != session.id
        if isNewSession {
            pcFeaturesSessionID = session.id
            recentPCFeatures = []
        }
        pcRunningSessionID = session.id
        monitor.start(
            sessionID: session.id,
            targetBundleIDs: Set(session.plan.targetApps.map(\.bundleIdentifier)),
            resetUsage: isNewSession
        )
    }

    private func stopPCActivity() {
        guard pcRunningSessionID != nil else { return }
        pcRunningSessionID = nil
        pcMonitor?.stop()
        pcLive = nil
    }

    private func handlePCEvent(_ event: PCActivityMonitor.Event) {
        switch event {
        case let .live(state):
            pcLive = state
            inputMonitoringGranted = state.inputMonitoringGranted
        case let .window(feature):
            if feature.sessionID == pcFeaturesSessionID {
                recentPCFeatures.append(feature)
                if recentPCFeatures.count > Self.recentCameraFeatureLimit {
                    recentPCFeatures.removeFirst(recentPCFeatures.count - Self.recentCameraFeatureLimit)
                }
            }
            do {
                try store?.insert(feature)
                dataSummary = try store?.summary()
            } catch {
                report("PC操作の特徴量を保存できませんでした", error)
            }
        }
    }

    func showInputMonitoringExplanation() { isShowingInputMonitoringExplanation = true }

    /// 説明シートで「続ける」を押したとき。macOS が入力監視の許可を求める（システム設定に案内される）。
    func requestInputMonitoringAccess() {
        isShowingInputMonitoringExplanation = false
        hasRequestedInputMonitoring = true
        if !CGRequestListenEventAccess() {
            // 許可済みでない場合、macOS はシステム設定での操作を求める。設定画面も開いておく。
            PrivacyPermission.inputMonitoring.openSystemSettings()
        }
        refreshInputMonitoring()
    }

    func refreshInputMonitoring() {
        inputMonitoringGranted = PCActivityMonitor.isInputMonitoringGranted
    }

    // MARK: - デモモード

    /// デモデータの表示を開始・終了する。デモデータは実際の記録とは別のファイルに作り、実際の記録には触れない。
    func setDemoMode(_ enabled: Bool) {
        guard enabled != isDemoMode else { return }
        guard activeSession?.state != .running else {
            presentedError = PresentedError(title: "切り替えできません", message: "学習中は切り替えできません。一時停止または終了してから操作してください。")
            return
        }
        stopCamera()
        stopPCActivity()
        stopFMIEngine()
        do {
            let newStore: FocusMeterStore
            if enabled {
                let url = try Self.demoStoreURL()
                for suffix in ["", "-wal", "-shm"] {
                    let file = URL(fileURLWithPath: url.path + suffix)
                    if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
                }
                newStore = try FocusMeterStore(fileURL: url)
                try DemoDataGenerator.populate(newStore, now: Date())
            } else {
                newStore = try FocusMeterStore(fileURL: FocusMeterStore.defaultFileURL())
            }
            store = newStore
            isDemoMode = enabled
            settings = try newStore.loadSettings()
            activeSession = nil
            recoveryNotice = nil
            recentCameraFeatures = []
            recentPCFeatures = []
            recentFocusScores = []
            cameraFeaturesSessionID = nil
            pcFeaturesSessionID = nil
            fmiSessionID = nil
            if !enabled { restoreUnfinishedSession(from: newStore) }
            reload()
            if enabled { retrainPersonalModel(automatic: true) }
            selection = .dashboard
            updateAnalysisModules()
        } catch {
            report(enabled ? "デモデータを作成できませんでした" : "実際の記録に戻れませんでした", error)
        }
    }

    static func demoStoreURL() throws -> URL {
        try FocusMeterStore.defaultFileURL().deletingLastPathComponent().appendingPathComponent("demo.sqlite")
    }

    // MARK: - 個人別分析

    /// 保存された記録から、個人別の分析結果を計算し直す。
    private func refreshPersonalAnalysis() {
        let finished = sessions.filter { $0.state == .finished }
        sessionSummaries = SessionSummary.build(sessions: finished, scores: reportScores, reports: reportSelfReports, results: reportLearningResults)
        personalEvaluation = PersonalModelTrainer.evaluate(summaries: sessionSummaries)
        declinePattern = DeclineAnalyzer.analyze(sessions: finished, scores: reportScores)
        personalPausesPerHour = PersonalRhythm.baselinePausesPerHour(sessionSummaries)
    }

    /// FMI の計算に使う設定。検証済みの個人モデルがあればその重みを使う。
    var fmiConfiguration: FMIConfiguration {
        guard let model = activePersonalModel, let weights = activePersonalWeights else { return .common }
        return FMIConfiguration.common.applying(weights, modelVersion: "\(PersonalModelTrainer.modelVersion)-\(model.id.uuidString.prefix(8))")
    }

    /// 使用中の個人モデルの重み。読み込めない場合は reload 時にエラーを表示し、共通モデルを使う。
    private(set) var activePersonalWeights: ComponentWeights?

    private func loadActivePersonalWeights() {
        activePersonalWeights = nil
        guard let model = activePersonalModel else { return }
        do {
            activePersonalWeights = try JSONDecoder().decode(ComponentWeights.self, from: Data(model.parametersJSON.utf8))
        } catch {
            report("個人モデルを読み込めないため、共通モデルで計算します", error)
        }
    }

    /// 個人モデルを学習し直して保存する。共通モデルより有効と検証できた場合だけ使う。
    /// - Parameter automatic: セッション終了時の自動実行なら true（データ不足でもエラーを表示しない）。
    func retrainPersonalModel(automatic: Bool = false) {
        guard let store else { return }
        refreshPersonalAnalysis()
        guard let evaluation = personalEvaluation else { return }
        guard evaluation.outcome == .evaluated, let weights = evaluation.weights else {
            if !automatic {
                presentedError = PresentedError(
                    title: "個人モデルを作れません",
                    message: evaluation.outcome == .noVariance
                        ? "自己評価にばらつきが無いため、どの重みが合うかを比べられません。共通モデルを使い続けます。"
                        : "自己評価のあるセッションが\(PersonalModelTrainer.minimumSessions)回（\(PersonalModelTrainer.minimumDays)日以上）必要です。現在 \(evaluation.sampleCount)回・\(evaluation.dayCount)日です。"
                )
            }
            return
        }
        do {
            let json = String(decoding: try JSONEncoder().encode(weights), as: UTF8.self)
            let model = PersonalModel(
                createdAt: Date(), version: PersonalModelTrainer.modelVersion, trainedSessionCount: evaluation.sampleCount,
                parametersJSON: json, validationScore: evaluation.personalScore, baselineScore: evaluation.commonScore,
                isActive: evaluation.shouldActivate
            )
            try store.database.transaction {
                for var old in personalModels where old.isActive {
                    old.isActive = false
                    try store.savePersonalModel(old)
                }
                try store.savePersonalModel(model)
            }
            personalModels = try store.fetchPersonalModels()
            loadActivePersonalWeights()
        } catch {
            report("個人モデルを保存できませんでした", error)
        }
    }

    /// 個人モデルの使用をやめて共通モデルに戻す。
    func deactivatePersonalModel() {
        guard let store, var model = activePersonalModel else { return }
        model.isActive = false
        do {
            try store.savePersonalModel(model)
            personalModels = try store.fetchPersonalModels()
            loadActivePersonalWeights()
        } catch {
            report("個人モデルの設定を変更できませんでした", error)
        }
    }

    /// 学習中の休憩の提案。過去の低下傾向、または直近の低下傾向にもとづく。根拠が無ければ nil。
    func breakSuggestion(now: Date = Date()) -> String? {
        guard let session = activeSession, session.state == .running else { return nil }
        let segmentMinutes = now.timeIntervalSince(session.clock.currentSegmentStart ?? now) / 60
        let activeMinutes = session.clock.activeDuration(now: now) / 60
        if let change = DeclineAnalyzer.recentChange(scores: recentFocusScores, now: now), change <= -12 {
            return "直近3分の FMI が、その前より \(Int((-change).rounded())) 下がっています。疲れを感じていれば、短い休憩を検討してください。"
        }
        if let minute = declinePattern?.declineMinute, activeMinutes >= Double(max(10, minute - 5)), segmentMinutes >= 10 {
            return "これまでの記録では、開始から約\(minute)分で FMI が下がりやすい傾向があります。そろそろ休憩を検討してもよいタイミングです。"
        }
        return nil
    }

    // MARK: - FMI

    var fmiStatus: AnalysisModuleStatus {
        guard settings.analysisEnabled else { return .disabledByUser }
        guard activeSession?.state == .running else { return .idle }
        guard let latestFMI, latestFMI.status == .available else { return .waitingForData }
        return .active
    }

    /// 現在の設定とセッション状態に合わせて、FMI の定期計算を開始・停止する。
    private func updateFMIEngine() {
        let running = activeSession?.state == .running ? activeSession : nil
        guard settings.analysisEnabled, let session = running else {
            stopFMIEngine()
            return
        }
        if fmiSessionID != session.id {
            fmiSessionID = session.id
            do {
                recentFocusScores = try store?.fetchFocusScores(sessionID: session.id) ?? []
            } catch {
                recentFocusScores = []
                report("FMI の記録を読み込めませんでした", error)
            }
        }
        guard fmiTimer == nil else { return }
        fmiSmoother.reset()
        let timer = Timer(timeInterval: Self.fmiInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.computeFMI() }
        }
        RunLoop.main.add(timer, forMode: .common)
        fmiTimer = timer
        computeFMI()
    }

    /// 一時停止・終了・分析停止のとき。古い値を表示し続けないよう、表示中の値も消す。
    private func stopFMIEngine() {
        fmiTimer?.invalidate()
        fmiTimer = nil
        fmiSmoother.reset()
        latestFMI = nil
        displayedFMI = nil
    }

    private func computeFMI(now: Date = Date()) {
        guard let session = activeSession, session.state == .running else { return }
        let input = FMIInput(
            now: now,
            cameraFeatures: recentCameraFeatures.filter { $0.sessionID == session.id },
            pcFeatures: recentPCFeatures.filter { $0.sessionID == session.id },
            cameraEnabled: settings.isCameraAnalysisActive && cameraRunningSessionID == session.id,
            pcEnabled: settings.isPCActivityAnalysisActive && pcRunningSessionID == session.id,
            clock: session.clock,
            learningStyle: session.plan.learningStyle,
            hasTargetApps: !session.plan.targetApps.isEmpty,
            currentIdleSeconds: pcLive?.idleSeconds,
            segmentStartedAt: session.clock.currentSegmentStart ?? now,
            personalPausesPerHour: personalPausesPerHour
        )
        let result = FMICalculator.calculate(input, configuration: fmiConfiguration)
        latestFMI = result
        displayedFMI = fmiSmoother.update(with: result.fmi)

        let score = FocusScore(
            sessionID: session.id, timestamp: now, fmi: result.fmi,
            cameraScore: result.camera.value, pcScore: result.pc.value, rhythmScore: result.rhythm.value,
            confidence: result.confidence, modelVersion: result.modelVersion,
            smoothedFMI: displayedFMI, status: result.status
        )
        recentFocusScores.append(score)
        do {
            try store?.insert(score)
            dataSummary = try store?.summary()
        } catch {
            report("FMI を保存できませんでした", error)
        }
    }

    /// 現在の状態の説明文。
    var fmiDescription: String {
        guard settings.analysisEnabled else { return "分析機能は停止しています。" }
        guard let session = activeSession else { return "学習セッションを開始すると、集中状態の推定を始めます。" }
        guard session.state == .running else { return "一時停止中です。一時停止中の時間は学習時間に含めません。" }
        guard let latestFMI else { return "データを集めています。" }
        return FMIDescriber.describe(latestFMI)
    }

    // MARK: - データ管理

    func exportData(to url: URL) {
        guard let store else { return }
        do {
            let data = try store.exportJSON()
            try data.write(to: url, options: .atomic)
        } catch {
            report("エクスポートに失敗しました", error)
        }
    }

    func deleteAllData(includingSettings: Bool) {
        guard let store else { return }
        if activeSession != nil {
            presentedError = PresentedError(title: "データを削除できません", message: "学習セッションの進行中はデータを削除できません。セッションを終了してから操作してください。")
            return
        }
        do {
            try store.deleteAllData(includingSettings: includingSettings)
            if includingSettings {
                settings = try store.loadSettings()
                draftPlan = SessionPlan()
            }
            reload()
        } catch {
            report("データを削除できませんでした", error)
        }
    }

    var databaseURL: URL? { store?.database.fileURL }

    // MARK: - エラー

    func report(_ title: String, _ error: Error) {
        presentedError = PresentedError(title: title, message: error.localizedDescription)
    }
}
