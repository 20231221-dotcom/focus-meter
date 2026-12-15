import Foundation
import Testing
@testable import FocusMeterCore

/// 個人別分析のテスト用データを作る。
enum PersonalFixture {
    static let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return c
    }()

    static func day(_ offset: Int, hour: Int = 9) -> Date {
        let base = calendar.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: hour))!
        return calendar.date(byAdding: .day, value: offset, to: base)!
    }

    /// 終了したセッション。`pauses` は（開始からの分, 長さ分）。
    static func session(start: Date, minutes: Int, pauses: [(Int, Int)] = [], subject: String = "数学",
                        style: LearningStyle = .problemSolving) throws -> StudySession {
        var s = StudySession(plan: SessionPlan(subject: subject, learningStyle: style))
        try s.clock.start(at: start)
        var end = start + Double(minutes * 60)
        for (at, length) in pauses {
            try s.clock.pause(at: start + Double(at * 60))
            try s.clock.resume(at: start + Double((at + length) * 60))
            end += Double(length * 60)
        }
        try s.clock.finish(at: end)
        return s
    }

    /// 学習時間（一時停止を除く）の各 10 秒に推定値を置く。`fmi` は経過分から値を返す。
    static func scores(for session: StudySession, v: Double = 60, p: Double = 60, r: Double = 60,
                       fmi: ((Double) -> Double)? = nil) -> [FocusScore] {
        guard let start = session.clock.startedAt, let end = session.clock.endedAt else { return [] }
        var result: [FocusScore] = []
        var t = start + 10
        while t <= end {
            let inPause = session.clock.pauses.contains { $0.start < t && t <= ($0.end ?? end) }
            if !inPause {
                let minute = session.clock.activeElapsed(at: t) / 60
                let value = fmi?(minute) ?? (0.4 * v + 0.4 * p + 0.2 * r)
                result.append(FocusScore(sessionID: session.id, timestamp: t, fmi: value, cameraScore: v, pcScore: p,
                                         rhythmScore: r, confidence: 0.8, modelVersion: "common-v1"))
            }
            t += 10
        }
        return result
    }
}

@Suite("セッションの要約と個人のリズム")
struct SessionSummaryTests {
    @Test func 経過時間は一時停止を除く() throws {
        let s = try PersonalFixture.session(start: PersonalFixture.day(0), minutes: 40, pauses: [(10, 5)])
        let start = try #require(s.clock.startedAt)
        #expect(s.clock.activeElapsed(at: start + 9 * 60) == 9 * 60)
        #expect(s.clock.activeElapsed(at: start + 12 * 60) == 10 * 60)       // 一時停止中は増えない
        #expect(s.clock.activeElapsed(at: start + 20 * 60) == 15 * 60)
        #expect(s.clock.activeElapsed(at: start + 999 * 60) == 40 * 60)      // 終了後は学習時間の合計
    }

    @Test func 要約は自己評価と成果をまとめる() throws {
        let s = try PersonalFixture.session(start: PersonalFixture.day(0), minutes: 30)
        let report1 = SelfReport(sessionID: s.id, createdAt: PersonalFixture.day(0, hour: 8), focusRating: 2)
        let report2 = SelfReport(sessionID: s.id, createdAt: PersonalFixture.day(0, hour: 10), focusRating: 4, fatigueRating: 3)
        let results = [
            LearningResult(sessionID: s.id, createdAt: Date(), kind: .correctRate, value: 80),
            LearningResult(sessionID: s.id, createdAt: Date(), kind: .problemsSolved, value: 6, maxValue: 10),
            LearningResult(sessionID: s.id, createdAt: Date(), kind: .pagesRead, value: 12),   // 上限なしは使わない
        ]
        let summary = try #require(SessionSummary.build(
            sessions: [s], scores: PersonalFixture.scores(for: s, v: 50, p: 70, r: 90), reports: [report1, report2], results: results
        ).first)
        #expect(summary.focusRating == 4)                    // 最後の自己評価
        #expect(summary.fatigueRating == 3)
        #expect(abs((summary.outcome ?? 0) - 0.7) < 1e-9)    // (0.8 + 0.6) / 2
        #expect(summary.meanCamera == 50)
        #expect(abs((summary.meanFMI ?? 0) - 66) < 1e-9)
    }

    @Test func 推定値が少ないセッションは平均を出さない() throws {
        let s = try PersonalFixture.session(start: PersonalFixture.day(0), minutes: 2)   // 12 件
        let summary = try #require(SessionSummary.build(sessions: [s], scores: PersonalFixture.scores(for: s), reports: [], results: []).first)
        #expect(summary.meanFMI == nil)
        #expect(summary.scoredCount == 12)
    }

    @Test func 通常の中断頻度は5回分の中央値() throws {
        var sessions: [StudySession] = []
        for i in 0..<4 { sessions.append(try PersonalFixture.session(start: PersonalFixture.day(i), minutes: 60, pauses: [(20, 0)])) }
        let summaries4 = SessionSummary.build(sessions: sessions, scores: [], reports: [], results: [])
        #expect(PersonalRhythm.baselinePausesPerHour(summaries4) == nil)
        sessions.append(try PersonalFixture.session(start: PersonalFixture.day(5), minutes: 60, pauses: [(10, 0), (20, 0), (30, 0)]))
        let summaries5 = SessionSummary.build(sessions: sessions, scores: [], reports: [], results: [])
        #expect(PersonalRhythm.baselinePausesPerHour(summaries5) == 1)
    }

    @Test func 通常より中断が多いとRの個人項目が下がる() throws {
        var clock = SessionClock()
        let t0 = PersonalFixture.day(0)
        try clock.start(at: t0)
        for i in 0..<4 {
            try clock.pause(at: t0 + Double(i * 600 + 300))
            try clock.resume(at: t0 + Double(i * 600 + 360))
        }
        let now = t0 + 3600
        func rhythm(_ baseline: Double?) -> Double?? {
            let input = FMIInput(now: now, cameraFeatures: [], pcFeatures: [], cameraEnabled: false, pcEnabled: false, clock: clock,
                                 learningStyle: .other, hasTargetApps: false, currentIdleSeconds: nil, segmentStartedAt: t0,
                                 personalPausesPerHour: baseline)
            return FMICalculator.calculate(input).rhythm.parts["personal"]
        }
        #expect(rhythm(nil) == .some(nil))
        #expect(rhythm(4) == .some(1))          // いつも通り
        #expect(rhythm(0) == .some(0))          // いつもより 4 回/時 多い
    }
}

@Suite("個人モデル")
struct PersonalModelTests {
    /// 自己評価が P だけで決まるデータ。共通モデルより P を重くしたほうが一致する。
    func pcDrivenSummaries(days: Int, perDay: Int) throws -> [SessionSummary] {
        var sessions: [StudySession] = []
        var scores: [FocusScore] = []
        var reports: [SelfReport] = []
        var index = 0
        for d in 0..<days {
            for k in 0..<perDay {
                let s = try PersonalFixture.session(start: PersonalFixture.day(d, hour: 9 + k * 2), minutes: 30)
                let rating = index % 5 + 1
                // V は評価と逆向き、P は評価と同じ向き、R は一定。
                let p = Double(rating) * 18
                let v = 100 - Double(rating) * 15 + Double(index % 3) * 4
                scores += PersonalFixture.scores(for: s, v: v, p: p, r: 50)
                reports.append(SelfReport(sessionID: s.id, createdAt: s.clock.endedAt!, focusRating: rating))
                sessions.append(s)
                index += 1
            }
        }
        return SessionSummary.build(sessions: sessions, scores: scores, reports: reports, results: [])
    }

    @Test func データが少なければ学習しない() throws {
        let few = try pcDrivenSummaries(days: 2, perDay: 5)          // 10 回だが 2 日
        let result = PersonalModelTrainer.evaluate(summaries: few, calendar: PersonalFixture.calendar)
        #expect(result.outcome == .insufficientData)
        #expect(result.shouldActivate == false)
        #expect(result.dayCount == 2)
    }

    @Test func 別の日の検証で共通モデルより良ければ使う() throws {
        let summaries = try pcDrivenSummaries(days: 4, perDay: 3)
        let result = PersonalModelTrainer.evaluate(summaries: summaries, calendar: PersonalFixture.calendar)
        #expect(result.outcome == .evaluated)
        let weights = try #require(result.weights)
        #expect(weights.pc > weights.camera)
        #expect(abs(weights.camera + weights.pc + weights.rhythm - 1) < 1e-9)
        #expect((result.personalScore ?? 0) > (result.commonScore ?? 1))
        #expect(result.shouldActivate)
    }

    @Test func 自己評価にばらつきが無ければ比べない() throws {
        let summaries = try pcDrivenSummaries(days: 4, perDay: 3).map { s -> SessionSummary in
            var copy = s
            copy.focusRating = 3
            return copy
        }
        let result = PersonalModelTrainer.evaluate(summaries: summaries, calendar: PersonalFixture.calendar)
        #expect(result.outcome == .noVariance)
        #expect(result.shouldActivate == false)
    }

    @Test func 共通モデルと同程度なら使わない() throws {
        // 評価が共通モデルの FMI と完全に一致するデータでは、個人モデルが明らかに良くなることはない。
        var sessions: [StudySession] = []
        var scores: [FocusScore] = []
        var reports: [SelfReport] = []
        for i in 0..<12 {
            let s = try PersonalFixture.session(start: PersonalFixture.day(i / 3, hour: 9 + (i % 3) * 2), minutes: 30)
            let rating = i % 5 + 1
            let level = Double(rating) * 15
            scores += PersonalFixture.scores(for: s, v: level, p: level, r: level)
            reports.append(SelfReport(sessionID: s.id, createdAt: s.clock.endedAt!, focusRating: rating))
            sessions.append(s)
        }
        let summaries = SessionSummary.build(sessions: sessions, scores: scores, reports: reports, results: [])
        let result = PersonalModelTrainer.evaluate(summaries: summaries, calendar: PersonalFixture.calendar)
        #expect(result.outcome == .evaluated)
        #expect(result.shouldActivate == false)
        #expect(result.weights == .common)                         // 同点なら共通モデルに近い重み
    }

    @Test func 候補の重みは合計1で各0点1以上() {
        let candidates = PersonalModelTrainer.candidates()
        #expect(candidates.contains(.common))
        #expect(candidates.allSatisfy { abs($0.camera + $0.pc + $0.rhythm - 1) < 1e-9 && min($0.camera, $0.pc, $0.rhythm) >= 0.1 - 1e-9 })
    }

    @Test func 個人モデルの重みを設定に適用できる() {
        let config = FMIConfiguration.common.applying(ComponentWeights(camera: 0.2, pc: 0.6, rhythm: 0.2), modelVersion: "personal-x")
        #expect(config.pcWeight == 0.6)
        #expect(config.modelVersion == "personal-x")
        #expect(config.gazeWeight == FMIConfiguration.common.gazeWeight)
    }
}

@Suite("集中低下の予測")
struct DeclineTests {
    func decliningData(sessions count: Int, minutes: Int = 60, dropAt: Double = 40) throws -> ([StudySession], [FocusScore]) {
        var sessions: [StudySession] = []
        var scores: [FocusScore] = []
        for i in 0..<count {
            let s = try PersonalFixture.session(start: PersonalFixture.day(i), minutes: minutes, pauses: [(25, 10)])
            sessions.append(s)
            scores += PersonalFixture.scores(for: s) { minute in minute < dropAt ? 75 : 55 }
        }
        return (sessions, scores)
    }

    @Test func 低下が始まる時間を見つける() throws {
        let (sessions, scores) = try decliningData(sessions: 3)
        let pattern = try #require(DeclineAnalyzer.analyze(sessions: sessions, scores: scores))
        #expect(pattern.declineMinute == 40)
        #expect(pattern.sessionCount == 3)
        #expect(pattern.observedMinutes == 60)
        #expect(pattern.bins.first { $0.minute == 20 }?.meanChange == 0)
    }

    @Test func 低下が無ければnil() throws {
        let (sessions, scores) = try decliningData(sessions: 3, dropAt: 999)
        let pattern = try #require(DeclineAnalyzer.analyze(sessions: sessions, scores: scores))
        #expect(pattern.declineMinute == nil)
    }

    @Test func セッションが足りなければ分析しない() throws {
        let (sessions, scores) = try decliningData(sessions: 2)
        #expect(DeclineAnalyzer.analyze(sessions: sessions, scores: scores) == nil)
        let (short, shortScores) = try decliningData(sessions: 3, minutes: 25)
        #expect(DeclineAnalyzer.analyze(sessions: short, scores: shortScores) == nil)
    }

    @Test func 直近の低下傾向() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let id = UUID()
        let scores = (0..<60).map { i -> FocusScore in
            let t = now - Double(590 - i * 10)
            return FocusScore(sessionID: id, timestamp: t, fmi: t > now - 180 ? 50 : 70, cameraScore: nil, pcScore: nil,
                              rhythmScore: nil, confidence: 0.8, modelVersion: "x")
        }
        #expect(DeclineAnalyzer.recentChange(scores: scores, now: now) == -20)
        #expect(DeclineAnalyzer.recentChange(scores: Array(scores.suffix(20)), now: now) == nil)
    }
}

@Suite("アドバイザー")
struct AdvisorTests {
    @Test func データが無ければすべてデータ不足() {
        let items = AdvisorEngine.advise(AdvisorInput(sessions: [], scores: [], reports: [], results: [], pcFeatures: [], now: Date()),
                                         calendar: PersonalFixture.calendar)
        #expect(items.count == AdviceItem.Kind.allCases.count)
        #expect(items.allSatisfy { !$0.isAvailable })
        #expect(items.allSatisfy { !$0.basis.isEmpty })
    }

    @Test func 低下傾向から休憩と提案を出す() throws {
        var sessions: [StudySession] = []
        var scores: [FocusScore] = []
        for i in 0..<3 {
            let s = try PersonalFixture.session(start: PersonalFixture.day(i), minutes: 60)
            sessions.append(s)
            scores += PersonalFixture.scores(for: s, v: 70, p: 40, r: 80) { $0 < 40 ? 75 : 55 }
        }
        let items = AdvisorEngine.advise(AdvisorInput(sessions: sessions, scores: scores, reports: [], results: [], pcFeatures: [], now: PersonalFixture.day(3)),
                                         calendar: PersonalFixture.calendar)
        let byKind = Dictionary(uniqueKeysWithValues: items.map { ($0.kind, $0) })
        #expect(byKind[.declineTiming]?.body?.contains("約40分") == true)
        #expect(byKind[.breakTiming]?.body?.contains("約35分") == true)
        #expect(byKind[.method]?.body?.contains("PC操作（P）") == true)
        let suggestions = try #require(byKind[.suggestions])
        #expect(suggestions.actions.count >= 2)
        #expect(byKind[.sessionLength]?.isAvailable == false)          // 長さが 1 種類しかない
    }
}
