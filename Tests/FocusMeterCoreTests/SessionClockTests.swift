import Foundation
import Testing
@testable import FocusMeterCore

@Suite("SessionClock: 状態遷移と経過時間")
struct SessionClockTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func 開始前は経過時間ゼロ() {
        let clock = SessionClock()
        #expect(clock.state == .planned)
        #expect(clock.activeDuration(now: t0.addingTimeInterval(100)) == 0)
        #expect(clock.wallClockDuration(now: t0) == 0)
    }

    @Test func 一時停止中の時間は学習時間に含めない() throws {
        var clock = SessionClock()
        try clock.start(at: t0)
        try clock.pause(at: t0 + 600)          // 10分学習
        #expect(clock.activeDuration(now: t0 + 900) == 600)
        try clock.resume(at: t0 + 900)         // 5分休憩
        #expect(clock.activeDuration(now: t0 + 1200) == 900)
        try clock.finish(at: t0 + 1500)        // さらに10分
        #expect(clock.state == .finished)
        #expect(clock.activeDuration(now: t0 + 99999) == 1200)
        #expect(clock.wallClockDuration(now: t0 + 99999) == 1500)
        #expect(clock.pauseCount == 1)
        #expect(clock.pauses[0].duration(now: t0 + 99999) == 300)
    }

    @Test func 一時停止中に終了すると休憩区間が閉じる() throws {
        var clock = SessionClock()
        try clock.start(at: t0)
        try clock.pause(at: t0 + 60)
        try clock.finish(at: t0 + 120)
        #expect(clock.activeDuration(now: t0 + 500) == 60)
        #expect(clock.pauses.last?.end == t0 + 120)
    }

    @Test func 不正な状態遷移はエラー() throws {
        var clock = SessionClock()
        #expect(throws: SessionClock.TransitionError.self) { try clock.pause(at: t0) }
        #expect(throws: SessionClock.TransitionError.self) { try clock.finish(at: t0) }
        try clock.start(at: t0)
        #expect(throws: SessionClock.TransitionError.self) { try clock.start(at: t0) }
        #expect(throws: SessionClock.TransitionError.self) { try clock.resume(at: t0) }
        try clock.finish(at: t0 + 1)
        #expect(throws: SessionClock.TransitionError.self) { try clock.resume(at: t0 + 2) }
    }

    @Test func 時刻の逆行はエラー() throws {
        var clock = SessionClock()
        try clock.start(at: t0)
        #expect(throws: SessionClock.TransitionError.timeWentBackwards) { try clock.pause(at: t0 - 1) }
    }

    @Test func JSONで往復しても状態が保たれる() throws {
        var clock = SessionClock()
        try clock.start(at: t0)
        try clock.pause(at: t0 + 30)
        let data = try JSONEncoder().encode(clock)
        let decoded = try JSONDecoder().decode(SessionClock.self, from: data)
        #expect(decoded == clock)
        #expect(decoded.activeDuration(now: t0 + 999) == 30)
    }
}

@Suite("SessionPlan: 入力チェック")
struct SessionPlanTests {
    @Test func 科目が空ならエラー() {
        #expect(throws: SessionPlan.ValidationError.emptySubject) { try SessionPlan(subject: "  ").validate() }
    }

    @Test func 予定時間の範囲チェック() {
        #expect(throws: SessionPlan.ValidationError.invalidDuration) {
            try SessionPlan(subject: "数学", plannedDuration: 10).validate()
        }
        #expect(throws: Never.self) { try SessionPlan(subject: "数学", plannedDuration: 3600).validate() }
    }
}
