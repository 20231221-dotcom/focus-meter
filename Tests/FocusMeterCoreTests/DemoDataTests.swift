import Foundation
import Testing
@testable import FocusMeterCore

@Suite("デモデータ")
struct DemoDataTests {
    let now = PersonalFixture.day(25, hour: 12)

    @Test func 約3週間分を作り分析が動く() throws {
        let store = try FocusMeterStore(fileURL: nil)
        let summary = try DemoDataGenerator.populate(store, now: now, calendar: PersonalFixture.calendar)
        let sessions = try store.fetchSessions()
        #expect(sessions.count == summary.sessionCount)
        #expect(summary.sessionCount >= DemoDataGenerator.days)
        #expect(sessions.allSatisfy { $0.state == .finished && $0.plan.goal == "デモデータ" })
        #expect(sessions.allSatisfy { ($0.clock.endedAt ?? .distantFuture) < now })

        let scores = try store.fetchFocusScores()
        #expect(scores.count == summary.scoreCount)
        #expect(scores.allSatisfy { $0.modelVersion == "demo" && ($0.fmi ?? -1) >= 0 && ($0.fmi ?? 101) <= 100 })

        // 個人別分析がデモデータで結果を出せること（発表で画面を見せるため）。
        let summaries = SessionSummary.build(sessions: sessions, scores: scores, reports: try store.fetchSelfReports(), results: try store.fetchLearningResults())
        #expect(PersonalModelTrainer.evaluate(summaries: summaries, calendar: PersonalFixture.calendar).outcome == .evaluated)
        #expect(DeclineAnalyzer.analyze(sessions: sessions, scores: scores)?.declineMinute != nil)
        let items = AdvisorEngine.advise(AdvisorInput(
            sessions: sessions, scores: scores, reports: try store.fetchSelfReports(), results: try store.fetchLearningResults(),
            pcFeatures: try store.fetchPCFeatures(), now: now
        ), calendar: PersonalFixture.calendar)
        #expect(items.filter(\.isAvailable).count >= 5)
    }

    @Test func 同じ種なら同じデータ() throws {
        let a = try FocusMeterStore(fileURL: nil)
        let b = try FocusMeterStore(fileURL: nil)
        let sa = try DemoDataGenerator.populate(a, now: now, calendar: PersonalFixture.calendar)
        let sb = try DemoDataGenerator.populate(b, now: now, calendar: PersonalFixture.calendar)
        #expect(sa == sb)
        #expect(try a.fetchFocusScores().map(\.fmi) == b.fetchFocusScores().map(\.fmi))
    }

    @Test func 記録のあるデータベースには書き込まない() throws {
        let store = try FocusMeterStore(fileURL: nil)
        var session = StudySession(plan: SessionPlan(subject: "実際の記録"))
        try session.clock.start(at: now)
        try store.saveSession(session)
        #expect(throws: DemoDataGenerator.DemoError.self) {
            try DemoDataGenerator.populate(store, now: now, calendar: PersonalFixture.calendar)
        }
        #expect(try store.fetchSessions().count == 1)
    }
}
