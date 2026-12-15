import Foundation

/// 1秒ごとの操作の回数（前回の計測からの増分）。入力した内容は含まない。
public struct InputCounts: Equatable, Sendable {
    public var keyDown: Int
    public var mouseClicks: Int
    public var scrolls: Int
    public var mouseMoves: Int

    public init(keyDown: Int = 0, mouseClicks: Int = 0, scrolls: Int = 0, mouseMoves: Int = 0) {
        self.keyDown = keyDown; self.mouseClicks = mouseClicks; self.scrolls = scrolls; self.mouseMoves = mouseMoves
    }
}

/// 1秒ごとの計測値。
public struct InputTick: Equatable, Sendable {
    public var time: Date
    /// 最後の操作（キーボード・マウス）からの経過秒数。取得できない場合は nil。
    public var idleSeconds: Double?
    /// 操作の回数。入力監視の権限が無い場合は nil。
    public var counts: InputCounts?

    public init(time: Date, idleSeconds: Double?, counts: InputCounts?) {
        self.time = time; self.idleSeconds = idleSeconds; self.counts = counts
    }
}

/// 前面アプリの切り替えと 1 秒ごとの操作量を、10 秒の窓にまとめて `PCFeature` を作る。
///
/// - 前面アプリの時間は、切り替えの時刻から時間で重み付けして求める。
/// - FOCUS METER 自身（`neutralBundleIDs`）が前面の時間は、学習対象でも対象外でもない「中立」として扱う。
/// - 1つの窓のどこかで入力監視の権限が無かった場合、その窓の操作回数は nil（部分的な数を記録しない）。
public struct PCActivityAggregator: Sendable {
    public static let windowLength: TimeInterval = 10
    public static let minimumPartialWindow: TimeInterval = 5
    /// 1秒の計測間隔のうちに操作があったとみなす、アイドル時間の上限（秒）。
    static let activeIdleThreshold: TimeInterval = 1.0

    public let sessionID: UUID
    public let targetBundleIDs: Set<String>
    public let neutralBundleIDs: Set<String>

    private var windowStart: Date?
    private var currentApp: String?
    /// 窓内の前面アプリの区間（アプリ, 開始時刻）。
    private var segments: [(app: String?, start: Date)] = []
    private var switchCount = 0
    private var nonTargetSwitchCount = 0
    private var tickCount = 0
    private var allTicksHadCounts = true
    private var counts = InputCounts()
    private var mouseMoveSeconds = 0
    private var activeSeconds = 0
    private var idleTicks = 0
    private var lastIdle: Double?
    private var maxIdle: Double?

    public init(
        sessionID: UUID, targetBundleIDs: Set<String>, neutralBundleIDs: Set<String>,
        frontmostApp: String?, start: Date
    ) {
        self.sessionID = sessionID
        self.targetBundleIDs = targetBundleIDs
        self.neutralBundleIDs = neutralBundleIDs
        currentApp = frontmostApp
        beginWindow(at: start)
    }

    private mutating func beginWindow(at start: Date) {
        windowStart = start
        segments = [(currentApp, start)]
        switchCount = 0
        nonTargetSwitchCount = 0
        tickCount = 0
        allTicksHadCounts = true
        counts = InputCounts()
        mouseMoveSeconds = 0
        activeSeconds = 0
        idleTicks = 0
        lastIdle = nil
        maxIdle = nil
    }

    /// `time` が窓の終わりを過ぎていれば、窓を閉じて結果を返す。
    private mutating func advance(to time: Date) -> PCFeature? {
        guard let start = windowStart else { return nil }
        let end = start + Self.windowLength
        guard time >= end else { return nil }
        let feature = summarize(start: start, end: end)
        // 連続していれば境界から、長い空白（スリープ等）があればこの時刻から新しい窓を始める。
        beginWindow(at: time < end + Self.windowLength ? end : time)
        return feature
    }

    /// 前面アプリが切り替わった。前の窓が閉じた場合はその結果を返す。
    public mutating func appActivated(_ bundleID: String?, at time: Date) -> PCFeature? {
        let closed = advance(to: time)
        guard bundleID != currentApp else { return closed }
        currentApp = bundleID
        segments.append((bundleID, time))
        switchCount += 1
        if let bundleID, !targetBundleIDs.isEmpty, !targetBundleIDs.contains(bundleID), !neutralBundleIDs.contains(bundleID) {
            nonTargetSwitchCount += 1
        }
        return closed
    }

    /// 1秒ごとの計測値を加える。前の窓が閉じた場合はその結果を返す。
    public mutating func tick(_ tick: InputTick) -> PCFeature? {
        let closed = advance(to: tick.time)
        tickCount += 1
        if let c = tick.counts {
            counts.keyDown += c.keyDown
            counts.mouseClicks += c.mouseClicks
            counts.scrolls += c.scrolls
            counts.mouseMoves += c.mouseMoves
            if c.mouseMoves > 0 { mouseMoveSeconds += 1 }
        } else {
            allTicksHadCounts = false
        }
        if let idle = tick.idleSeconds {
            idleTicks += 1
            lastIdle = idle
            maxIdle = max(maxIdle ?? 0, idle)
            if idle < Self.activeIdleThreshold { activeSeconds += 1 }
        }
        return closed
    }

    /// 現在の窓を閉じる（一時停止・終了時）。短すぎる窓は捨てる。
    public mutating func flush(at time: Date) -> PCFeature? {
        guard let start = windowStart else { return nil }
        windowStart = nil
        guard time.timeIntervalSince(start) >= Self.minimumPartialWindow else { return nil }
        return summarize(start: start, end: min(time, start + Self.windowLength))
    }

    private func summarize(start: Date, end: Date) -> PCFeature {
        // 前面アプリごとの時間
        var durations: [String?: TimeInterval] = [:]
        for (index, segment) in segments.enumerated() {
            let from = max(segment.start, start)
            let to = min(index + 1 < segments.count ? segments[index + 1].start : end, end)
            if to > from { durations[segment.app, default: 0] += to.timeIntervalSince(from) }
        }
        let dominant = durations.max { $0.value < $1.value }?.key ?? nil

        var targetRatio: Double?
        if !targetBundleIDs.isEmpty {
            var counted = 0.0, target = 0.0
            for (app, seconds) in durations {
                if let app, neutralBundleIDs.contains(app) { continue }
                counted += seconds
                if let app, targetBundleIDs.contains(app) { target += seconds }
            }
            if counted >= 1 { targetRatio = target / counted }
        }

        let hasCounts = tickCount > 0 && allTicksHadCounts
        return PCFeature(
            sessionID: sessionID, windowStart: start, windowEnd: end,
            dominantAppBundleID: dominant, targetAppRatio: targetRatio,
            appSwitchCount: switchCount, nonTargetSwitchCount: nonTargetSwitchCount,
            keyEventCount: hasCounts ? counts.keyDown : nil,
            mouseEventCount: hasCounts ? counts.mouseClicks + counts.scrolls + mouseMoveSeconds : nil,
            idleSeconds: lastIdle,
            mouseClickCount: hasCounts ? counts.mouseClicks : nil,
            scrollEventCount: hasCounts ? counts.scrolls : nil,
            mouseMoveSeconds: hasCounts ? mouseMoveSeconds : nil,
            activeInputSeconds: idleTicks > 0 ? activeSeconds : nil,
            maxIdleSeconds: maxIdle
        )
    }
}
