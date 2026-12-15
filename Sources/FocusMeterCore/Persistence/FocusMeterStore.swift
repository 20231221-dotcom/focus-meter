import Foundation

/// 保存データの件数とサイズ。
public struct DataSummary: Equatable, Sendable {
    public var sessionCount: Int
    public var cameraFeatureCount: Int
    public var pcFeatureCount: Int
    public var focusScoreCount: Int
    /// FMI（nil でない値）が1件以上記録されたセッション数。
    public var scoredSessionCount: Int
    public var selfReportCount: Int
    public var learningResultCount: Int
    public var personalModelCount: Int
    /// DB ファイル（WAL 含む）の合計バイト数。インメモリの場合は nil。
    public var fileSizeBytes: Int64?

    public var totalRecordCount: Int {
        sessionCount + cameraFeatureCount + pcFeatureCount + focusScoreCount
            + selfReportCount + learningResultCount + personalModelCount
    }
}

/// エクスポート用のデータ一式。
public struct ExportBundle: Codable, Sendable {
    public var format: String = "focusmeter-export"
    public var schemaVersion: Int
    public var exportedAt: Date
    public var settings: UserSettings
    public var sessions: [StudySession]
    public var cameraFeatures: [CameraFeature]
    public var pcFeatures: [PCFeature]
    public var focusScores: [FocusScore]
    public var selfReports: [SelfReport]
    public var learningResults: [LearningResult]
    public var personalModels: [PersonalModel]
}

/// FOCUS METER のローカルデータストア。外部への送信は一切行わない。
public final class FocusMeterStore: Sendable {
    public let database: SQLiteDatabase

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    /// 既定の保存場所: ~/Library/Application Support/FocusMeter/focusmeter.sqlite
    public static func defaultFileURL() throws -> URL {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        let directory = base.appendingPathComponent("FocusMeter", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("focusmeter.sqlite")
    }

    /// - Parameter fileURL: nil の場合はインメモリ（テスト用）。
    public init(fileURL: URL?) throws {
        database = try SQLiteDatabase(fileURL: fileURL)
        try Schema.migrate(database)
    }

    // MARK: - UserSettings

    public func loadSettings() throws -> UserSettings {
        let rows = try database.query("SELECT json FROM user_settings WHERE id = 1") { $0.string(0) }
        guard let json = rows.first else { return .default }
        return try JSONDecoder().decode(UserSettings.self, from: Data(json.utf8))
    }

    public func saveSettings(_ settings: UserSettings) throws {
        let json = try String(decoding: Self.makeEncoder().encode(settings), as: UTF8.self)
        try database.execute(
            "INSERT INTO user_settings (id, json) VALUES (1, ?) ON CONFLICT(id) DO UPDATE SET json = excluded.json",
            [.text(json)]
        )
    }

    // MARK: - StudySessions

    public func saveSession(_ session: StudySession, now: Date = Date()) throws {
        let encoder = Self.makeEncoder()
        let planJSON = try String(decoding: encoder.encode(session.plan), as: UTF8.self)
        let clockJSON = try String(decoding: encoder.encode(session.clock), as: UTF8.self)
        try database.execute(
            """
            INSERT INTO study_sessions
                (id, subject, learning_style, state, started_at, ended_at, active_duration, pause_count, created_at, plan_json, clock_json)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                subject = excluded.subject, learning_style = excluded.learning_style, state = excluded.state,
                started_at = excluded.started_at, ended_at = excluded.ended_at,
                active_duration = excluded.active_duration, pause_count = excluded.pause_count,
                plan_json = excluded.plan_json, clock_json = excluded.clock_json
            """,
            [
                .text(session.id.uuidString), .text(session.plan.subject), .text(session.plan.learningStyle.rawValue),
                .text(session.state.rawValue), .optionalDate(session.clock.startedAt), .optionalDate(session.clock.endedAt),
                .real(session.clock.activeDuration(now: now)), .integer(Int64(session.clock.pauseCount)),
                .date(session.createdAt), .text(planJSON), .text(clockJSON),
            ]
        )
    }

    private func decodeSession(_ row: SQLRow) throws -> StudySession {
        guard let id = UUID(uuidString: row.string(0)) else {
            throw SQLiteError(code: -1, message: "不正なセッションIDが保存されています: \(row.string(0))", sql: nil)
        }
        let decoder = JSONDecoder()
        let plan = try decoder.decode(SessionPlan.self, from: Data(row.string(1).utf8))
        let clock = try decoder.decode(SessionClock.self, from: Data(row.string(2).utf8))
        return StudySession(id: id, plan: plan, clock: clock, createdAt: row.date(3))
    }

    /// セッションを新しい順に取得する。
    public func fetchSessions(limit: Int? = nil) throws -> [StudySession] {
        var sql = "SELECT id, plan_json, clock_json, created_at FROM study_sessions ORDER BY created_at DESC"
        var bindings: [SQLValue] = []
        if let limit {
            sql += " LIMIT ?"
            bindings.append(.integer(Int64(limit)))
        }
        return try database.query(sql, bindings, map: decodeSession)
    }

    public func fetchSession(id: UUID) throws -> StudySession? {
        try database.query(
            "SELECT id, plan_json, clock_json, created_at FROM study_sessions WHERE id = ?",
            [.text(id.uuidString)], map: decodeSession
        ).first
    }

    /// 終了していない（学習中・一時停止中）セッション。アプリ再起動時の復元に使う。
    public func fetchUnfinishedSessions() throws -> [StudySession] {
        try database.query(
            "SELECT id, plan_json, clock_json, created_at FROM study_sessions WHERE state IN ('running', 'paused') ORDER BY created_at DESC",
            map: decodeSession
        )
    }

    /// セッションと、それに紐づく全レコードを削除する。
    public func deleteSession(id: UUID) throws {
        try database.execute("DELETE FROM study_sessions WHERE id = ?", [.text(id.uuidString)])
    }

    // MARK: - CameraFeatures

    public func insert(_ f: CameraFeature) throws {
        try database.execute(
            """
            INSERT INTO camera_features (id, session_id, window_start, window_end, frame_count, face_detected_ratio,
                head_yaw_mean, head_pitch_mean, head_roll_mean, head_motion, gaze_stability, posture_stability, blink_rate, extractor)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            [
                .text(f.id.uuidString), .text(f.sessionID.uuidString), .date(f.windowStart), .date(f.windowEnd),
                .integer(Int64(f.frameCount)), .real(f.faceDetectedRatio),
                .optional(f.headYawMean), .optional(f.headPitchMean), .optional(f.headRollMean), .optional(f.headMotion),
                .optional(f.gazeStability), .optional(f.postureStability), .optional(f.blinkRate), .text(f.extractor),
            ]
        )
    }

    public func fetchCameraFeatures(sessionID: UUID? = nil) throws -> [CameraFeature] {
        let (whereClause, bindings) = Self.sessionFilter(sessionID)
        return try database.query(
            """
            SELECT id, session_id, window_start, window_end, frame_count, face_detected_ratio, head_yaw_mean, head_pitch_mean,
                head_roll_mean, head_motion, gaze_stability, posture_stability, blink_rate, extractor
            FROM camera_features \(whereClause) ORDER BY window_start
            """, bindings
        ) { r in
            CameraFeature(
                id: try Self.uuid(r, 0), sessionID: try Self.uuid(r, 1), windowStart: r.date(2), windowEnd: r.date(3),
                frameCount: r.int(4), faceDetectedRatio: r.double(5), headYawMean: r.optionalDouble(6),
                headPitchMean: r.optionalDouble(7), headRollMean: r.optionalDouble(8), headMotion: r.optionalDouble(9),
                gazeStability: r.optionalDouble(10), postureStability: r.optionalDouble(11), blinkRate: r.optionalDouble(12),
                extractor: r.string(13)
            )
        }
    }

    // MARK: - PCFeatures

    public func insert(_ f: PCFeature) throws {
        try database.execute(
            """
            INSERT INTO pc_features (id, session_id, window_start, window_end, dominant_app_bundle_id, target_app_ratio,
                app_switch_count, non_target_switch_count, key_event_count, mouse_event_count, idle_seconds,
                mouse_click_count, scroll_event_count, mouse_move_seconds, active_input_seconds, max_idle_seconds)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            [
                .text(f.id.uuidString), .text(f.sessionID.uuidString), .date(f.windowStart), .date(f.windowEnd),
                .optional(f.dominantAppBundleID), .optional(f.targetAppRatio),
                .integer(Int64(f.appSwitchCount)), .integer(Int64(f.nonTargetSwitchCount)),
                .optional(f.keyEventCount), .optional(f.mouseEventCount), .optional(f.idleSeconds),
                .optional(f.mouseClickCount), .optional(f.scrollEventCount), .optional(f.mouseMoveSeconds),
                .optional(f.activeInputSeconds), .optional(f.maxIdleSeconds),
            ]
        )
    }

    public func fetchPCFeatures(sessionID: UUID? = nil) throws -> [PCFeature] {
        let (whereClause, bindings) = Self.sessionFilter(sessionID)
        return try database.query(
            """
            SELECT id, session_id, window_start, window_end, dominant_app_bundle_id, target_app_ratio, app_switch_count,
                non_target_switch_count, key_event_count, mouse_event_count, idle_seconds,
                mouse_click_count, scroll_event_count, mouse_move_seconds, active_input_seconds, max_idle_seconds
            FROM pc_features \(whereClause) ORDER BY window_start
            """, bindings
        ) { r in
            PCFeature(
                id: try Self.uuid(r, 0), sessionID: try Self.uuid(r, 1), windowStart: r.date(2), windowEnd: r.date(3),
                dominantAppBundleID: r.optionalString(4), targetAppRatio: r.optionalDouble(5),
                appSwitchCount: r.int(6), nonTargetSwitchCount: r.int(7), keyEventCount: r.optionalInt(8),
                mouseEventCount: r.optionalInt(9), idleSeconds: r.optionalDouble(10),
                mouseClickCount: r.optionalInt(11), scrollEventCount: r.optionalInt(12),
                mouseMoveSeconds: r.optionalInt(13), activeInputSeconds: r.optionalInt(14),
                maxIdleSeconds: r.optionalDouble(15)
            )
        }
    }

    // MARK: - FocusScores

    public func insert(_ s: FocusScore) throws {
        try database.execute(
            """
            INSERT INTO focus_scores (id, session_id, timestamp, fmi, camera_score, pc_score, rhythm_score, confidence,
                model_version, smoothed_fmi, status)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """,
            [
                .text(s.id.uuidString), .text(s.sessionID.uuidString), .date(s.timestamp), .optional(s.fmi),
                .optional(s.cameraScore), .optional(s.pcScore), .optional(s.rhythmScore), .real(s.confidence),
                .text(s.modelVersion), .optional(s.smoothedFMI), .optional(s.status?.rawValue),
            ]
        )
    }

    public func fetchFocusScores(sessionID: UUID? = nil) throws -> [FocusScore] {
        let (whereClause, bindings) = Self.sessionFilter(sessionID)
        return try database.query(
            """
            SELECT id, session_id, timestamp, fmi, camera_score, pc_score, rhythm_score, confidence, model_version,
                smoothed_fmi, status
            FROM focus_scores \(whereClause) ORDER BY timestamp
            """, bindings
        ) { r in
            FocusScore(
                id: try Self.uuid(r, 0), sessionID: try Self.uuid(r, 1), timestamp: r.date(2), fmi: r.optionalDouble(3),
                cameraScore: r.optionalDouble(4), pcScore: r.optionalDouble(5), rhythmScore: r.optionalDouble(6),
                confidence: r.double(7), modelVersion: r.string(8),
                smoothedFMI: r.optionalDouble(9), status: r.optionalString(10).flatMap(FMIStatus.init(rawValue:))
            )
        }
    }

    // MARK: - SelfReports

    public func insert(_ s: SelfReport) throws {
        try database.execute(
            "INSERT INTO self_reports (id, session_id, created_at, focus_rating, fatigue_rating, note) VALUES (?, ?, ?, ?, ?, ?)",
            [
                .text(s.id.uuidString), .text(s.sessionID.uuidString), .date(s.createdAt),
                .integer(Int64(s.focusRating)), .optional(s.fatigueRating), .text(s.note),
            ]
        )
    }

    public func fetchSelfReports(sessionID: UUID? = nil) throws -> [SelfReport] {
        let (whereClause, bindings) = Self.sessionFilter(sessionID)
        return try database.query(
            "SELECT id, session_id, created_at, focus_rating, fatigue_rating, note FROM self_reports \(whereClause) ORDER BY created_at",
            bindings
        ) { r in
            SelfReport(
                id: try Self.uuid(r, 0), sessionID: try Self.uuid(r, 1), createdAt: r.date(2),
                focusRating: r.int(3), fatigueRating: r.optionalInt(4), note: r.string(5)
            )
        }
    }

    // MARK: - LearningResults

    public func insert(_ l: LearningResult) throws {
        try database.execute(
            "INSERT INTO learning_results (id, session_id, created_at, kind, value, max_value, note) VALUES (?, ?, ?, ?, ?, ?, ?)",
            [
                .text(l.id.uuidString), .text(l.sessionID.uuidString), .date(l.createdAt), .text(l.kind.rawValue),
                .real(l.value), .optional(l.maxValue), .text(l.note),
            ]
        )
    }

    public func fetchLearningResults(sessionID: UUID? = nil) throws -> [LearningResult] {
        let (whereClause, bindings) = Self.sessionFilter(sessionID)
        return try database.query(
            "SELECT id, session_id, created_at, kind, value, max_value, note FROM learning_results \(whereClause) ORDER BY created_at",
            bindings
        ) { r in
            guard let kind = LearningResult.Kind(rawValue: r.string(3)) else {
                throw SQLiteError(code: -1, message: "不明な学習成果の種類: \(r.string(3))", sql: nil)
            }
            return LearningResult(
                id: try Self.uuid(r, 0), sessionID: try Self.uuid(r, 1), createdAt: r.date(2),
                kind: kind, value: r.double(4), maxValue: r.optionalDouble(5), note: r.string(6)
            )
        }
    }

    // MARK: - PersonalModels

    public func savePersonalModel(_ m: PersonalModel) throws {
        try database.execute(
            """
            INSERT INTO personal_models (id, created_at, version, trained_session_count, parameters_json, validation_score, baseline_score, is_active)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                version = excluded.version, trained_session_count = excluded.trained_session_count,
                parameters_json = excluded.parameters_json, validation_score = excluded.validation_score,
                baseline_score = excluded.baseline_score, is_active = excluded.is_active
            """,
            [
                .text(m.id.uuidString), .date(m.createdAt), .text(m.version), .integer(Int64(m.trainedSessionCount)),
                .text(m.parametersJSON), .optional(m.validationScore), .optional(m.baselineScore), .bool(m.isActive),
            ]
        )
    }

    public func fetchPersonalModels() throws -> [PersonalModel] {
        try database.query(
            """
            SELECT id, created_at, version, trained_session_count, parameters_json, validation_score, baseline_score, is_active
            FROM personal_models ORDER BY created_at DESC
            """
        ) { r in
            PersonalModel(
                id: try Self.uuid(r, 0), createdAt: r.date(1), version: r.string(2), trainedSessionCount: r.int(3),
                parametersJSON: r.string(4), validationScore: r.optionalDouble(5), baselineScore: r.optionalDouble(6),
                isActive: r.int(7) != 0
            )
        }
    }

    // MARK: - 管理（件数・エクスポート・削除）

    public func summary() throws -> DataSummary {
        func count(_ table: String) throws -> Int { try database.scalarInt("SELECT COUNT(*) FROM \(table)") }
        return DataSummary(
            sessionCount: try count("study_sessions"),
            cameraFeatureCount: try count("camera_features"),
            pcFeatureCount: try count("pc_features"),
            focusScoreCount: try count("focus_scores"),
            scoredSessionCount: try database.scalarInt("SELECT COUNT(DISTINCT session_id) FROM focus_scores WHERE fmi IS NOT NULL"),
            selfReportCount: try count("self_reports"),
            learningResultCount: try count("learning_results"),
            personalModelCount: try count("personal_models"),
            fileSizeBytes: try fileSize()
        )
    }

    private func fileSize() throws -> Int64? {
        guard let url = database.fileURL else { return nil }
        var total: Int64 = 0
        for suffix in ["", "-wal", "-shm"] {
            let path = url.path + suffix
            guard FileManager.default.fileExists(atPath: path) else { continue }
            let attributes = try FileManager.default.attributesOfItem(atPath: path)
            total += (attributes[.size] as? NSNumber)?.int64Value ?? 0
        }
        return total
    }

    public func makeExportBundle(now: Date = Date()) throws -> ExportBundle {
        ExportBundle(
            schemaVersion: Schema.currentVersion,
            exportedAt: now,
            settings: try loadSettings(),
            sessions: try fetchSessions(),
            cameraFeatures: try fetchCameraFeatures(),
            pcFeatures: try fetchPCFeatures(),
            focusScores: try fetchFocusScores(),
            selfReports: try fetchSelfReports(),
            learningResults: try fetchLearningResults(),
            personalModels: try fetchPersonalModels()
        )
    }

    /// 全データを人が読める JSON（日付は ISO 8601）で書き出す。
    public func exportJSON(now: Date = Date()) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(makeExportBundle(now: now))
    }

    /// 学習データをすべて削除する。`includingSettings` が true なら設定も初期化する。
    public func deleteAllData(includingSettings: Bool) throws {
        try database.transaction {
            for table in Schema.dataTables {
                try database.execute("DELETE FROM \(table)")
            }
            if includingSettings {
                try database.execute("DELETE FROM user_settings")
            }
        }
        // 削除した内容がファイル上に残らないよう領域を詰める。
        try database.execute("VACUUM")
        if database.fileURL != nil {
            try database.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        }
    }

    // MARK: - Helpers

    private static func sessionFilter(_ sessionID: UUID?) -> (String, [SQLValue]) {
        guard let sessionID else { return ("", []) }
        return ("WHERE session_id = ?", [.text(sessionID.uuidString)])
    }

    private static func uuid(_ row: SQLRow, _ index: Int32) throws -> UUID {
        guard let id = UUID(uuidString: row.string(index)) else {
            throw SQLiteError(code: -1, message: "不正なIDが保存されています: \(row.string(index))", sql: nil)
        }
        return id
    }
}
