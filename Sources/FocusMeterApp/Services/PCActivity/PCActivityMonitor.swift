import AppKit
import CoreGraphics
import FocusMeterCore
import Foundation

/// PC 操作を監視して 10 秒単位に集計する。
///
/// - 前面アプリの切り替え: NSWorkspace の通知（権限不要）。
/// - アイドル時間: `CGEventSource.secondsSinceLastEventType`（最後の操作からの秒数のみ。権限不要）。
/// - キーボード・マウスの回数: システムのイベントカウンタの増分。入力監視の権限が許可されているときだけ読む。
///   イベントそのもの（押したキー・入力した文字・クリック位置）には一切アクセスしない。
@MainActor
final class PCActivityMonitor {
    enum Event {
        case window(PCFeature)
        case live(PCLiveState)
    }

    static let tickInterval: TimeInterval = 1

    private let handler: (Event) -> Void
    private var aggregator: PCActivityAggregator?
    private var timer: Timer?
    private var activationObserver: NSObjectProtocol?
    private var lastCounters: CounterSnapshot?
    private var targetBundleIDs: Set<String> = []
    private var ownBundleID: String? { Bundle.main.bundleIdentifier }
    /// セッション中の前面アプリごとの使用時間（画面表示用）。
    private var appUsage: [String: TimeInterval] = [:]
    private var currentApp: String?
    private var currentAppSince: Date?
    private var sessionSwitchCount = 0

    init(handler: @escaping (Event) -> Void) {
        self.handler = handler
    }

    /// 入力監視の権限があるか（確認のみ。ダイアログは出さない）。
    static var isInputMonitoringGranted: Bool { CGPreflightListenEventAccess() }

    /// - Parameter resetUsage: 新しいセッションなら true（再開時は false で使用時間を引き継ぐ）。
    func start(sessionID: UUID, targetBundleIDs: Set<String>, resetUsage: Bool) {
        stop()
        let now = Date()
        self.targetBundleIDs = targetBundleIDs
        if resetUsage {
            appUsage = [:]
            sessionSwitchCount = 0
        }
        let frontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        currentApp = frontmost
        currentAppSince = now
        aggregator = PCActivityAggregator(
            sessionID: sessionID, targetBundleIDs: targetBundleIDs,
            neutralBundleIDs: Set([ownBundleID].compactMap { $0 }),
            frontmostApp: frontmost, start: now
        )
        // 開始時点の値を基準にして、最初の1秒から回数を数えられるようにする（権限があるときだけ読む）。
        lastCounters = Self.isInputMonitoringGranted ? CounterSnapshot.read() : nil

        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            let bundleID = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated { self?.appActivated(bundleID) }
        }

        let timer = Timer(timeInterval: Self.tickInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        tick()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        activationObserver = nil
        accumulateUsage(until: Date())
        currentAppSince = nil
        if let feature = aggregator?.flush(at: Date()) { handler(.window(feature)) }
        aggregator = nil
    }

    private func appActivated(_ bundleID: String?) {
        let now = Date()
        if bundleID != currentApp {
            accumulateUsage(until: now)
            currentApp = bundleID
            currentAppSince = now
            sessionSwitchCount += 1
        }
        if let feature = aggregator?.appActivated(bundleID, at: now) { handler(.window(feature)) }
        publishLive(idle: nil)
    }

    private func accumulateUsage(until now: Date) {
        guard let app = currentApp, let since = currentAppSince else { return }
        appUsage[app, default: 0] += now.timeIntervalSince(since)
        currentAppSince = now
    }

    private func tick() {
        guard aggregator != nil else { return }
        let now = Date()
        let idle = Self.idleSeconds()
        let counts = readCountsIfPermitted()
        if let feature = aggregator?.tick(InputTick(time: now, idleSeconds: idle, counts: counts)) {
            handler(.window(feature))
        }
        accumulateUsage(until: now)
        publishLive(idle: idle)
    }

    private var lastIdle: Double?

    private func publishLive(idle: Double?) {
        if let idle { lastIdle = idle }
        handler(.live(PCLiveState(
            frontmostBundleID: currentApp,
            isTargetApp: currentApp.map { app in
                targetBundleIDs.isEmpty || app == ownBundleID ? nil : targetBundleIDs.contains(app)
            } ?? nil,
            idleSeconds: lastIdle,
            sessionSwitchCount: sessionSwitchCount,
            appUsage: appUsage,
            inputMonitoringGranted: Self.isInputMonitoringGranted
        )))
    }

    // MARK: - OS からの読み取り

    static func idleSeconds() -> Double? {
        guard let anyInput = CGEventType(rawValue: UInt32.max) else { return nil }
        let seconds = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        return seconds.isFinite && seconds >= 0 ? seconds : nil
    }

    private struct CounterSnapshot {
        var keyDown: UInt32
        var clicks: UInt32
        var scrolls: UInt32
        var moves: UInt32

        static func read() -> CounterSnapshot {
            func c(_ type: CGEventType) -> UInt32 { CGEventSource.counterForEventType(.combinedSessionState, eventType: type) }
            return CounterSnapshot(
                keyDown: c(.keyDown),
                clicks: c(.leftMouseDown) &+ c(.rightMouseDown) &+ c(.otherMouseDown),
                scrolls: c(.scrollWheel),
                moves: c(.mouseMoved) &+ c(.leftMouseDragged) &+ c(.rightMouseDragged) &+ c(.otherMouseDragged)
            )
        }
    }

    /// 権限があるときだけカウンタを読み、前回からの増分を返す。権限が無ければカウンタ自体を読まない。
    private func readCountsIfPermitted() -> InputCounts? {
        guard Self.isInputMonitoringGranted else {
            lastCounters = nil
            return nil
        }
        let current = CounterSnapshot.read()
        defer { lastCounters = current }
        guard let previous = lastCounters else { return nil } // 基準が無い最初の1回は数えない
        // カウンタは UInt32 なので、桁あふれしても差を正しく求められるよう &- を使う。
        return InputCounts(
            keyDown: Int(current.keyDown &- previous.keyDown),
            mouseClicks: Int(current.clicks &- previous.clicks),
            scrolls: Int(current.scrolls &- previous.scrolls),
            mouseMoves: Int(current.moves &- previous.moves)
        )
    }
}

/// 画面表示用の現在の状態（保存しない）。
struct PCLiveState: Equatable {
    var frontmostBundleID: String?
    /// 学習対象アプリか。対象未設定・FOCUS METER 自身の場合は nil。
    var isTargetApp: Bool?
    var idleSeconds: Double?
    var sessionSwitchCount: Int
    var appUsage: [String: TimeInterval]
    var inputMonitoringGranted: Bool
}
