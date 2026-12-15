import Foundation
import Testing
@testable import FocusMeterCore

@Suite("PC操作の集計")
struct PCActivityTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let sessionID = UUID()
    let editor = "com.apple.dt.Xcode"
    let browser = "com.google.Chrome"
    let game = "com.example.game"
    let me = "app.focusmeter.FocusMeter"

    private func makeAggregator(targets: Set<String>? = nil, frontmost: String? = nil) -> PCActivityAggregator {
        PCActivityAggregator(
            sessionID: sessionID, targetBundleIDs: targets ?? [editor, browser],
            neutralBundleIDs: [me], frontmostApp: frontmost ?? editor, start: t0
        )
    }

    /// 1秒ごとの tick を `from`〜`to` 秒に送る。
    private func ticks(_ a: inout PCActivityAggregator, from: Int, to: Int, idle: Double = 0.2,
                       counts: InputCounts? = InputCounts(keyDown: 3, mouseClicks: 1, scrolls: 2, mouseMoves: 10)) -> [PCFeature] {
        (from..<to).compactMap { a.tick(InputTick(time: t0 + Double($0), idleSeconds: idle, counts: counts)) }
    }

    @Test func 前面アプリの時間割合と切り替え回数() throws {
        var a = makeAggregator()
        var windows: [PCFeature] = []
        windows += ticks(&a, from: 0, to: 4)
        if let w = a.appActivated(game, at: t0 + 4) { windows.append(w) }      // 対象外へ
        windows += ticks(&a, from: 4, to: 6)
        if let w = a.appActivated(browser, at: t0 + 6) { windows.append(w) }   // 対象へ
        windows += ticks(&a, from: 6, to: 11)
        let w = try #require(windows.first)
        #expect(w.windowEnd == t0 + 10)
        #expect(w.appSwitchCount == 2)
        #expect(w.nonTargetSwitchCount == 1)
        #expect(abs((w.targetAppRatio ?? 0) - 0.8) < 1e-9)   // 10秒中 game が 2秒
        #expect(w.dominantAppBundleID == editor || w.dominantAppBundleID == browser)
        #expect(w.keyEventCount == 30)
        #expect(w.mouseClickCount == 10)
        #expect(w.scrollEventCount == 20)
        #expect(w.mouseMoveSeconds == 10)
        #expect(w.mouseEventCount == 10 + 20 + 10)
        #expect(w.activeInputSeconds == 10)
    }

    @Test func FOCUS_METER自身は中立として扱う() throws {
        var a = makeAggregator()
        _ = a.appActivated(me, at: t0 + 5)                    // 後半5秒は自分自身
        let w = try #require(ticks(&a, from: 0, to: 11).first)
        #expect(w.targetAppRatio == 1)                        // 分母から除くので 5/5
        #expect(w.nonTargetSwitchCount == 0)
        #expect(w.appSwitchCount == 1)
    }

    @Test func 学習対象アプリが未設定なら割合はnil() throws {
        var a = makeAggregator(targets: [])
        _ = a.appActivated(game, at: t0 + 2)
        let w = try #require(ticks(&a, from: 0, to: 11).first)
        #expect(w.targetAppRatio == nil)
        #expect(w.nonTargetSwitchCount == 0)
        #expect(w.dominantAppBundleID == game)
    }

    @Test func 権限が無い窓は操作回数をnilにする() throws {
        var a = makeAggregator()
        var windows = ticks(&a, from: 0, to: 5, counts: nil)
        windows += ticks(&a, from: 5, to: 21)                 // 途中で許可された
        #expect(windows.count == 2)
        #expect(windows[0].keyEventCount == nil)
        #expect(windows[0].mouseEventCount == nil)
        #expect(windows[0].activeInputSeconds == 10)          // アイドル時間は権限なしで取れる
        #expect(windows[1].keyEventCount == 30)
    }

    @Test func アイドル時間は最後と最長を記録() throws {
        var a = makeAggregator()
        var windows: [PCFeature] = []
        for second in 0..<11 {
            let idle = second < 3 ? 0.3 : Double(second - 2)  // 3秒目から操作が止まる
            if let w = a.tick(InputTick(time: t0 + Double(second), idleSeconds: idle, counts: InputCounts())) { windows.append(w) }
        }
        let w = try #require(windows.first)
        #expect(w.idleSeconds == 7)
        #expect(w.maxIdleSeconds == 7)
        #expect(w.activeInputSeconds == 3)
        #expect(w.keyEventCount == 0)                         // 権限はあるが操作は0回
    }

    @Test func 一時停止時は5秒以上の窓だけ記録() {
        var a = makeAggregator()
        _ = ticks(&a, from: 0, to: 3)
        #expect(a.flush(at: t0 + 3) == nil)

        var b = makeAggregator()
        _ = ticks(&b, from: 0, to: 7)
        let w = b.flush(at: t0 + 7)
        #expect(w?.windowEnd == t0 + 7)
        #expect(abs((w?.targetAppRatio ?? 0) - 1) < 1e-9)
    }

    @Test func スリープ後は新しい窓をその時刻から始める() throws {
        var a = makeAggregator()
        _ = ticks(&a, from: 0, to: 5)
        let closed = a.tick(InputTick(time: t0 + 300, idleSeconds: 290, counts: InputCounts()))
        #expect(closed?.windowEnd == t0 + 10)
        let flushed = a.flush(at: t0 + 306)
        let next = try #require(flushed)
        #expect(next.windowStart == t0 + 300)
    }

    @Test func 保存と読み込み_v2の列() throws {
        let store = try FocusMeterStore(fileURL: nil)
        var session = StudySession(id: sessionID, plan: SessionPlan(subject: "数学"))
        try session.clock.start(at: t0)
        try store.saveSession(session)
        var a = makeAggregator()
        let w = try #require(ticks(&a, from: 0, to: 11).first)
        try store.insert(w)
        #expect(try store.fetchPCFeatures(sessionID: sessionID) == [w])
    }
}

@Suite("スキーマのマイグレーション")
struct MigrationTests {
    @Test func v1のデータベースをv2に更新してもデータが残る() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("v1.sqlite")

        // v1 のスキーマだけを適用し、旧形式の行を入れる。
        let sid = UUID().uuidString
        do {
            let db = try SQLiteDatabase(fileURL: url)
            try db.executeScript(Schema.migrations[0])
            try db.setUserVersion(1)
            try db.execute(
                "INSERT INTO study_sessions (id, subject, learning_style, state, created_at, plan_json, clock_json) VALUES ('\(sid)', 'x', 'other', 'planned', 0, '{}', '{}')"
            )
            try db.execute(
                "INSERT INTO pc_features (id, session_id, window_start, window_end, app_switch_count, non_target_switch_count) VALUES ('\(UUID().uuidString)', '\(sid)', 0, 10, 2, 1)"
            )
        }

        let store = try FocusMeterStore(fileURL: url)
        #expect(try store.database.userVersion == Schema.currentVersion)
        let old = try #require(try store.fetchPCFeatures().first)
        #expect(old.appSwitchCount == 2)
        #expect(old.activeInputSeconds == nil)   // 新しい列は空のまま
    }
}
