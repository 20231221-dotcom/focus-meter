import Foundation

/// スキーマ定義とマイグレーション。
/// 新しい列・表を追加するときは `migrations` に要素を追加する（既存の要素は変更しない）。
enum Schema {
    static let migrations: [String] = [
        // v1: 初期スキーマ
        """
        CREATE TABLE user_settings (
            id INTEGER PRIMARY KEY CHECK (id = 1),
            json TEXT NOT NULL
        );

        CREATE TABLE study_sessions (
            id TEXT PRIMARY KEY,
            subject TEXT NOT NULL,
            learning_style TEXT NOT NULL,
            state TEXT NOT NULL,
            started_at REAL,
            ended_at REAL,
            active_duration REAL NOT NULL DEFAULT 0,
            pause_count INTEGER NOT NULL DEFAULT 0,
            created_at REAL NOT NULL,
            plan_json TEXT NOT NULL,
            clock_json TEXT NOT NULL
        );
        CREATE INDEX idx_sessions_started ON study_sessions(started_at);

        CREATE TABLE camera_features (
            id TEXT PRIMARY KEY,
            session_id TEXT NOT NULL REFERENCES study_sessions(id) ON DELETE CASCADE,
            window_start REAL NOT NULL,
            window_end REAL NOT NULL,
            frame_count INTEGER NOT NULL,
            face_detected_ratio REAL NOT NULL,
            head_yaw_mean REAL,
            head_pitch_mean REAL,
            head_roll_mean REAL,
            head_motion REAL,
            gaze_stability REAL,
            posture_stability REAL,
            blink_rate REAL,
            extractor TEXT NOT NULL
        );
        CREATE INDEX idx_camera_session ON camera_features(session_id, window_start);

        CREATE TABLE pc_features (
            id TEXT PRIMARY KEY,
            session_id TEXT NOT NULL REFERENCES study_sessions(id) ON DELETE CASCADE,
            window_start REAL NOT NULL,
            window_end REAL NOT NULL,
            dominant_app_bundle_id TEXT,
            target_app_ratio REAL,
            app_switch_count INTEGER NOT NULL,
            non_target_switch_count INTEGER NOT NULL,
            key_event_count INTEGER,
            mouse_event_count INTEGER,
            idle_seconds REAL
        );
        CREATE INDEX idx_pc_session ON pc_features(session_id, window_start);

        CREATE TABLE focus_scores (
            id TEXT PRIMARY KEY,
            session_id TEXT NOT NULL REFERENCES study_sessions(id) ON DELETE CASCADE,
            timestamp REAL NOT NULL,
            fmi REAL,
            camera_score REAL,
            pc_score REAL,
            rhythm_score REAL,
            confidence REAL NOT NULL,
            model_version TEXT NOT NULL
        );
        CREATE INDEX idx_scores_session ON focus_scores(session_id, timestamp);

        CREATE TABLE self_reports (
            id TEXT PRIMARY KEY,
            session_id TEXT NOT NULL REFERENCES study_sessions(id) ON DELETE CASCADE,
            created_at REAL NOT NULL,
            focus_rating INTEGER NOT NULL CHECK (focus_rating BETWEEN 1 AND 5),
            fatigue_rating INTEGER CHECK (fatigue_rating BETWEEN 1 AND 5),
            note TEXT NOT NULL DEFAULT ''
        );

        CREATE TABLE learning_results (
            id TEXT PRIMARY KEY,
            session_id TEXT NOT NULL REFERENCES study_sessions(id) ON DELETE CASCADE,
            created_at REAL NOT NULL,
            kind TEXT NOT NULL,
            value REAL NOT NULL,
            max_value REAL,
            note TEXT NOT NULL DEFAULT ''
        );

        CREATE TABLE personal_models (
            id TEXT PRIMARY KEY,
            created_at REAL NOT NULL,
            version TEXT NOT NULL,
            trained_session_count INTEGER NOT NULL,
            parameters_json TEXT NOT NULL,
            validation_score REAL,
            baseline_score REAL,
            is_active INTEGER NOT NULL DEFAULT 0
        );
        """,
        // v2: PC 操作特徴量の内訳（Phase 3）
        """
        ALTER TABLE pc_features ADD COLUMN mouse_click_count INTEGER;
        ALTER TABLE pc_features ADD COLUMN scroll_event_count INTEGER;
        ALTER TABLE pc_features ADD COLUMN mouse_move_seconds INTEGER;
        ALTER TABLE pc_features ADD COLUMN active_input_seconds INTEGER;
        ALTER TABLE pc_features ADD COLUMN max_idle_seconds REAL;
        """,
        // v3: FMI の平滑化値と状態（Phase 4）
        """
        ALTER TABLE focus_scores ADD COLUMN smoothed_fmi REAL;
        ALTER TABLE focus_scores ADD COLUMN status TEXT;
        """,
    ]

    static var currentVersion: Int { migrations.count }

    /// データ削除時に中身を消す表（子テーブルから順に）。
    static let dataTables = [
        "camera_features", "pc_features", "focus_scores", "self_reports",
        "learning_results", "study_sessions", "personal_models",
    ]

    static func migrate(_ db: SQLiteDatabase) throws {
        let version = try db.userVersion
        guard version <= currentVersion else {
            throw SQLiteError(
                code: -1,
                message: "このデータベースは新しいバージョンのアプリで作成されています（v\(version)）。",
                sql: nil
            )
        }
        for index in version..<currentVersion {
            try db.transaction {
                try db.executeScript(migrations[index])
                try db.setUserVersion(index + 1)
            }
        }
    }
}
