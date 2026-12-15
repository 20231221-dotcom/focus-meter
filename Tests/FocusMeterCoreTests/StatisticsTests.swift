import Foundation
import Testing
@testable import FocusMeterCore

@Suite("StudyStatistics / AdvisorReadiness")
struct StatisticsTests {
    var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return c
    }()

    private func date(_ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    private func session(_ subject: String, start: Date, minutes: Double) throws -> StudySession {
        var s = StudySession(plan: SessionPlan(subject: subject), createdAt: start)
        try s.clock.start(at: start)
        try s.clock.finish(at: start + minutes * 60)
        return s
    }

    @Test func 日別の学習時間_学習していない日は0() throws {
        let sessions = [
            try session("数学", start: date(10, 9), minutes: 30),
            try session("英語", start: date(10, 20), minutes: 15),
            try session("数学", start: date(12, 9), minutes: 60),
        ]
        let totals = StudyStatistics.dailyTotals(sessions: sessions, days: 3, now: date(12, 23), calendar: calendar)
        #expect(totals.map(\.seconds) == [45 * 60, 0, 60 * 60])
        #expect(totals.first?.day == calendar.startOfDay(for: date(10, 0)))
    }

    @Test func 開始していないセッションは集計しない() {
        let planned = StudySession(plan: SessionPlan(subject: "数学"))
        #expect(StudyStatistics.subjectTotals(sessions: [planned], now: Date()).isEmpty)
        #expect(StudyStatistics.distinctStudyDays(sessions: [planned], calendar: calendar) == 0)
    }

    @Test func 科目別の学習時間は多い順_空白は同一視() throws {
        let sessions = [
            try session("数学", start: date(10, 9), minutes: 30),
            try session(" 数学 ", start: date(11, 9), minutes: 30),
            try session("英語", start: date(11, 12), minutes: 40),
        ]
        let totals = StudyStatistics.subjectTotals(sessions: sessions, now: date(12, 0))
        #expect(totals.map(\.subject) == ["数学", "英語"])
        #expect(totals[0].sessionCount == 2)
        #expect(StudyStatistics.distinctStudyDays(sessions: sessions, calendar: calendar) == 2)
    }

    @Test func アドバイザーはデータが揃うまで準備未完了() {
        let none = AdvisorReadiness.evaluate(finishedSessions: 0, distinctDays: 0, scoredSessions: 0, selfReports: 0)
        #expect(!none.isReady)
        let partial = AdvisorReadiness.evaluate(finishedSessions: 10, distinctDays: 5, scoredSessions: 0, selfReports: 10)
        #expect(!partial.isReady)
        let ready = AdvisorReadiness.evaluate(finishedSessions: 5, distinctDays: 3, scoredSessions: 5, selfReports: 5)
        #expect(ready.isReady)
    }

    @Test func 分析状態の表示() {
        #expect(AnalysisModuleStatus.notImplemented(plannedPhase: 2).detail.contains("Phase 2"))
        #expect(!AnalysisModuleStatus.waitingForData.isProducingData)
        #expect(AnalysisModuleStatus.active.isProducingData)
    }
}
