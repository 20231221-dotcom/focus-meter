import Foundation

/// FMI = camera × V + pc × P + rhythm × R の重み。
public struct ComponentWeights: Codable, Equatable, Sendable {
    public var camera: Double
    public var pc: Double
    public var rhythm: Double

    public init(camera: Double, pc: Double, rhythm: Double) {
        self.camera = camera; self.pc = pc; self.rhythm = rhythm
    }

    public static let common = ComponentWeights(camera: 0.40, pc: 0.40, rhythm: 0.20)

    public func fmi(camera v: Double, pc p: Double, rhythm r: Double) -> Double {
        camera * v + pc * p + rhythm * r
    }

    func distance(to other: ComponentWeights) -> Double {
        abs(camera - other.camera) + abs(pc - other.pc) + abs(rhythm - other.rhythm)
    }
}

/// 個人モデルの学習と検証の結果。
public struct PersonalModelEvaluation: Equatable, Sendable {
    public enum Outcome: Equatable, Sendable {
        /// 自己評価のあるセッション・日数が足りない。
        case insufficientData
        /// 自己評価がすべて同じなど、比較に使えるばらつきが無い。
        case noVariance
        /// 別の日のデータで検証できた。
        case evaluated
    }

    public var outcome: Outcome
    /// 学習に使えるセッション数（自己評価と V・P・R の平均がそろったもの）。
    public var sampleCount: Int
    public var dayCount: Int
    /// 別の日のデータで検証した、個人モデルの FMI と自己評価の相関。
    public var personalScore: Double?
    /// 同じ方法で計算した、共通モデルの FMI と自己評価の相関。
    public var commonScore: Double?
    /// 全データで学習した個人モデルの重み。
    public var weights: ComponentWeights?
    /// 個人モデルを使うべきか（共通モデルより明らかに良い場合だけ true）。
    public var shouldActivate: Bool
}

/// 個人モデル（V・P・R の重み）を本人の自己評価から学習し、共通モデルと比較する。
///
/// - 学習: 重みの組み合わせ（0.05 刻み、各 0.1 以上）のうち、セッション平均の FMI と
///   自己評価（1〜5）の相関が最も高いものを選ぶ。
/// - 検証: 1 日ずつ取り除いて残りの日で学習し、取り除いた日のセッションで予測する（leave-one-day-out）。
///   同じ日のデータで学習・評価しないため、別の日に対しても通用するかを確かめられる。
/// - 適用: 検証の相関が共通モデルより `activationMargin` 以上高く、かつ `minimumScore` 以上の場合だけ使う。
public enum PersonalModelTrainer {
    public static let minimumSessions = 8
    public static let minimumDays = 3
    public static let minimumTrainingSessions = 5
    public static let activationMargin = 0.1
    public static let minimumScore = 0.3
    static let step = 0.05
    static let minimumWeight = 0.1

    public static let modelVersion = "personal-weights-v1"

    struct Sample {
        let day: Date
        let v: Double, p: Double, r: Double
        let rating: Double
    }

    public static func evaluate(summaries: [SessionSummary], calendar: Calendar = .current) -> PersonalModelEvaluation {
        let samples = summaries.compactMap { s -> Sample? in
            guard let rating = s.focusRating, let v = s.meanCamera, let p = s.meanPC, let r = s.meanRhythm else { return nil }
            return Sample(day: calendar.startOfDay(for: s.startedAt), v: v, p: p, r: r, rating: Double(rating))
        }
        let days = Set(samples.map(\.day))
        var result = PersonalModelEvaluation(
            outcome: .insufficientData, sampleCount: samples.count, dayCount: days.count,
            personalScore: nil, commonScore: nil, weights: nil, shouldActivate: false
        )
        guard samples.count >= minimumSessions, days.count >= minimumDays else { return result }

        // 別の日で検証する。
        var predicted: [Double] = []
        var common: [Double] = []
        var ratings: [Double] = []
        for day in days {
            let train = samples.filter { $0.day != day }
            let test = samples.filter { $0.day == day }
            guard train.count >= minimumTrainingSessions, let weights = fit(train) else { continue }
            for s in test {
                predicted.append(weights.fmi(camera: s.v, pc: s.p, rhythm: s.r))
                common.append(ComponentWeights.common.fmi(camera: s.v, pc: s.p, rhythm: s.r))
                ratings.append(s.rating)
            }
        }
        guard let personal = Stats.correlation(predicted, ratings), let weights = fit(samples) else {
            result.outcome = .noVariance
            return result
        }
        let baseline = Stats.correlation(common, ratings) ?? 0
        result.outcome = .evaluated
        result.personalScore = personal
        result.commonScore = baseline
        result.weights = weights
        result.shouldActivate = personal >= baseline + activationMargin && personal >= minimumScore
        return result
    }

    /// 相関が最も高い重み。同じなら共通モデルに近いものを選ぶ。評価にばらつきが無ければ nil。
    static func fit(_ samples: [Sample]) -> ComponentWeights? {
        let ratings = samples.map(\.rating)
        var best: (weights: ComponentWeights, score: Double)?
        for weights in candidates() {
            let values = samples.map { weights.fmi(camera: $0.v, pc: $0.p, rhythm: $0.r) }
            guard let score = Stats.correlation(values, ratings) else { continue }
            if let current = best {
                let better = score > current.score + 1e-9
                    || (abs(score - current.score) <= 1e-9
                        && weights.distance(to: .common) < current.weights.distance(to: .common))
                if better { best = (weights, score) }
            } else {
                best = (weights, score)
            }
        }
        return best?.weights
    }

    static func candidates() -> [ComponentWeights] {
        let steps = Int((1 / step).rounded())
        let minimum = Int((minimumWeight / step).rounded())
        var result: [ComponentWeights] = []
        for c in minimum...(steps - 2 * minimum) {
            for p in minimum...(steps - c - minimum) {
                let r = steps - c - p
                result.append(ComponentWeights(camera: Double(c) * step, pc: Double(p) * step, rhythm: Double(r) * step))
            }
        }
        return result
    }
}
