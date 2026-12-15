import Foundation
import Testing
@testable import FocusMeterCore

@Suite("FocusMeterStore: ローカル保存")
struct FocusMeterStoreTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeSession(subject: String = "数学", start: Date? = nil, finishAfter: TimeInterval? = nil) throws -> StudySession {
        var session = StudySession(
            plan: SessionPlan(subject: subject, learningStyle: .programming, goal: "演習", targetApps: [
                TargetApp(bundleIdentifier: "com.apple.dt.Xcode", name: "Xcode"),
            ]),
            createdAt: start ?? t0
        )
        if let start {
            try session.clock.start(at: start)
            if let finishAfter { try session.clock.finish(at: start + finishAfter) }
        }
        return session
    }

    @Test func 初期設定は既定値で画面分析は無効() throws {
        let store = try FocusMeterStore(fileURL: nil)
        let settings = try store.loadSettings()
        #expect(settings == .default)
        #expect(settings.screenAnalysisEnabled == false)
    }

    @Test func 設定の保存と読み込み() throws {
        let store = try FocusMeterStore(fileURL: nil)
        var settings = UserSettings.default
        settings.analysisEnabled = false
        settings.defaultTargetApps = [TargetApp(bundleIdentifier: "a.b", name: "A")]
        try store.saveSettings(settings)
        try store.saveSettings(settings) // 2回目は上書き
        #expect(try store.loadSettings() == settings)
        #expect(try store.loadSettings().isCameraAnalysisActive == false)
    }

    @Test func セッションの保存と更新() throws {
        let store = try FocusMeterStore(fileURL: nil)
        var session = try makeSession(start: t0)
        try store.saveSession(session, now: t0)
        #expect(try store.fetchUnfinishedSessions().map(\.id) == [session.id])

        try session.clock.finish(at: t0 + 1800)
        try store.saveSession(session, now: t0 + 1800)
        let loaded = try #require(try store.fetchSession(id: session.id))
        #expect(loaded == session)
        #expect(try store.fetchUnfinishedSessions().isEmpty)
        #expect(try store.fetchSessions().count == 1)
    }

    @Test func 分析レコードの保存と取得_欠損値はnilのまま() throws {
        let store = try FocusMeterStore(fileURL: nil)
        let session = try makeSession(start: t0)
        try store.saveSession(session)

        let camera = CameraFeature(sessionID: session.id, windowStart: t0, windowEnd: t0 + 10, frameCount: 50,
                                   faceDetectedRatio: 0.9, headYawMean: 3.5, extractor: "vision")
        let pc = PCFeature(sessionID: session.id, windowStart: t0, windowEnd: t0 + 10, appSwitchCount: 2,
                           nonTargetSwitchCount: 1, keyEventCount: nil, mouseEventCount: 12)
        let score = FocusScore(sessionID: session.id, timestamp: t0 + 10, fmi: nil, cameraScore: nil,
                               pcScore: 70, rhythmScore: nil, confidence: 0.2, modelVersion: "common-v1")
        let report = SelfReport(sessionID: session.id, createdAt: t0 + 20, focusRating: 4, fatigueRating: 2, note: "")
        let result = LearningResult(sessionID: session.id, createdAt: t0 + 30, kind: .problemsSolved, value: 12, maxValue: 15)
        try store.insert(camera)
        try store.insert(pc)
        try store.insert(score)
        try store.insert(report)
        try store.insert(result)

        #expect(try store.fetchCameraFeatures(sessionID: session.id) == [camera])
        #expect(try store.fetchPCFeatures(sessionID: session.id) == [pc])
        #expect(try store.fetchPCFeatures().first?.keyEventCount == nil)
        #expect(try store.fetchFocusScores() == [score])
        #expect(try store.fetchSelfReports() == [report])
        #expect(try store.fetchLearningResults() == [result])
        // FMI が nil の記録は「FMIが記録されたセッション」に数えない。
        #expect(try store.summary().scoredSessionCount == 0)
    }

    @Test func 自己評価の範囲外はDBが拒否する() throws {
        let store = try FocusMeterStore(fileURL: nil)
        let session = try makeSession(start: t0)
        try store.saveSession(session)
        #expect(throws: SQLiteError.self) {
            try store.insert(SelfReport(sessionID: session.id, createdAt: t0, focusRating: 9))
        }
    }

    @Test func 存在しないセッションへの記録は拒否される() throws {
        let store = try FocusMeterStore(fileURL: nil)
        #expect(throws: SQLiteError.self) {
            try store.insert(PCFeature(sessionID: UUID(), windowStart: t0, windowEnd: t0 + 10))
        }
    }

    @Test func セッション削除で関連レコードも消える() throws {
        let store = try FocusMeterStore(fileURL: nil)
        let session = try makeSession(start: t0)
        try store.saveSession(session)
        try store.insert(PCFeature(sessionID: session.id, windowStart: t0, windowEnd: t0 + 10))
        try store.deleteSession(id: session.id)
        #expect(try store.summary().totalRecordCount == 0)
    }

    @Test func 個人モデルの保存と更新() throws {
        let store = try FocusMeterStore(fileURL: nil)
        var model = PersonalModel(createdAt: t0, version: "p-v1", trainedSessionCount: 6, parametersJSON: "{}")
        try store.savePersonalModel(model)
        model.validationScore = 0.7
        model.isActive = true
        try store.savePersonalModel(model)
        #expect(try store.fetchPersonalModels() == [model])
    }

    @Test func エクスポートは全データを含むJSON() throws {
        let store = try FocusMeterStore(fileURL: nil)
        let session = try makeSession(start: t0, finishAfter: 600)
        try store.saveSession(session)
        try store.insert(SelfReport(sessionID: session.id, createdAt: t0, focusRating: 3))

        let data = try store.exportJSON(now: t0)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let bundle = try decoder.decode(ExportBundle.self, from: data)
        #expect(bundle.format == "focusmeter-export")
        #expect(bundle.sessions.map(\.id) == [session.id])
        #expect(bundle.selfReports.count == 1)
    }

    @Test func 全データ削除_設定は残すか選べる() throws {
        let store = try FocusMeterStore(fileURL: nil)
        var settings = UserSettings.default
        settings.cameraAnalysisEnabled = false
        try store.saveSettings(settings)
        let session = try makeSession(start: t0)
        try store.saveSession(session)
        try store.insert(PCFeature(sessionID: session.id, windowStart: t0, windowEnd: t0 + 10))

        try store.deleteAllData(includingSettings: false)
        #expect(try store.summary().totalRecordCount == 0)
        #expect(try store.loadSettings() == settings)

        try store.deleteAllData(includingSettings: true)
        #expect(try store.loadSettings() == .default)
    }

    @Test func ファイルDBは再オープンしてもデータが残る() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("test.sqlite")

        let session = try makeSession(start: t0, finishAfter: 60)
        do {
            let store = try FocusMeterStore(fileURL: url)
            try store.saveSession(session)
        }
        let reopened = try FocusMeterStore(fileURL: url)
        #expect(try reopened.fetchSession(id: session.id) == session)
        #expect(try reopened.database.userVersion == Schema.currentVersion)
        #expect((try reopened.summary().fileSizeBytes ?? 0) > 0)
    }
}
