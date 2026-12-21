import SwiftUI

/// 间隔重复引擎：0-10 掌握评分驱动下次复习间隔。
/// 核心：7 分 = 保持（间隔 ×1.0），每 +1 分间隔 ×1.22，每 -1 分 ÷1.22；
/// 首次复习按评分给初始间隔；重要性高的题复习更勤（间隔更短）。
enum ReviewEngine {
    /// 重要性加权因子：重要题复习更勤（1 → 1.0，5 → 0.8）
    static func importanceFactor(_ importance: Int) -> Double {
        1.0 - 0.05 * Double(min(max(importance, 1), 5) - 1)
    }

    /// 难度加权因子：以「M 中等」为基准 1.0，每档 ±5%
    /// XXXE 1.20（最易，间隔拉长）→ XXXH 0.80（最难，复习更勤）
    static func difficultyFactor(_ level: Difficulty) -> Double {
        1.0 + 0.05 * Double(Difficulty.defaultValue.rawValue - level.rawValue)
    }

    /// 评分 → 下次间隔（未加权天数）
    static func nextInterval(score: Int, current: Int) -> Int {
        let s = min(max(score, 0), 10)
        if current <= 0 {
            switch s {
            case 0...3:  return 1
            case 4...5:  return 2
            case 6...7:  return 3
            default:     return 5
            }
        }
        // 忘了（≤3 分）：无论之前间隔多久，都打回 1 天（明天再复习），绝不"直接不复习"
        if s <= 3 { return 1 }
        let factor = pow(2.0, Double(s - 7) / 3.5)
        return Int((Double(current) * factor).rounded())
    }

    /// 加权（含重要性 + 难度）后的最终间隔天数
    static func finalInterval(score: Int,
                              current: Int,
                              importance: Int,
                              difficulty: Difficulty = .defaultValue) -> Int {
        let raw = nextInterval(score: score, current: current)
        let weight = importanceFactor(importance) * difficultyFactor(difficulty)
        return max(1, Int((Double(raw) * weight).rounded()))
    }

    /// 评分语义标签
    static func label(for score: Int) -> String {
        switch score {
        case 0...3:  return "忘了"
        case 4...6:  return "模糊"
        case 7...8:  return "会"
        default:     return "秒出"
        }
    }

    /// 评分配色
    static func color(for score: Int) -> Color {
        switch score {
        case 0...3:  return .red
        case 4...6:  return .orange
        case 7...8:  return .blue
        default:     return .green
        }
    }

    /// 掌握判定：连续 N 次评到「会」以上（≥8 分）算子稳定掌握。
    /// 只看"最近连续"，所以一直错的题永远攒不出连续记录 —— 不会因为某一次运气好就被判成已掌握。
    static let masteredScore = 8
    static let masteredStreak = 3
    /// 评分历史最多留这么多条（够算连续 + 回看趋势）
    static let maxRecentScores = 8

    /// 能否把一道题标成「已掌握」的判定结果
    struct MasteryGate {
        let allowed: Bool
        let streak: Int
        let required: Int
        let wrongCount: Int

        /// 不允许时的完整说明（给弹窗用）
        var reason: String? {
            guard !allowed else { return nil }
            return """
            这道题在复习里已经错过 \(wrongCount) 次，最近连续达标只有 \(streak)/\(required) 次。

            要标成「已掌握」，需要连续 \(required) 次自评 8 分以上（「会」到「秒出」）。中间只要再错一次，连续记录就清零从头算。
            """
        }
    }

    /// 手动标记掌握的准入检查
    /// - 连续 3 次 ≥8 分：放行（真的会了）
    /// - 还没复习过 / 每次都在 8 分线上（从没错过）：放行，你自己判断
    /// - 其余（尤其是一直错的）：拦下，先把连续记录攒回来
    static func masteryGate(for m: Mistake) -> MasteryGate {
        let streak = m.masteredStreak
        var allowed = false
        if streak >= masteredStreak {
            allowed = true
        } else if m.reviewCount == 0 || m.wrongCount == 0 {
            allowed = true
        }
        return MasteryGate(allowed: allowed,
                           streak: streak,
                           required: masteredStreak,
                           wrongCount: m.wrongCount)
    }

    /// 应用一次复习：更新评分、间隔、次数、下次日期；连续达标自动掌握
    static func apply(score: Int, to m: Mistake) {
        let s = min(max(score, 0), 10)
        var scores = m.recentScores ?? []
        scores.insert(s, at: 0)
        if scores.count > maxRecentScores { scores.removeLast(scores.count - maxRecentScores) }
        m.recentScores = scores
        m.lastScore = s
        m.intervalDays = finalInterval(score: s,
                                       current: m.intervalDays,
                                       importance: m.importance,
                                       difficulty: m.difficultyLevel)
        m.reviewCount += 1
        if s < 7 {
            m.wrongCount += 1       // 低于"会"的及格线，记一次"又错了"
            m.isMastered = false    // 保险：已掌握又答错，立刻打回复习队列
        }
        m.reviewedAt = .now
        m.nextReviewDate = Calendar.current.date(byAdding: .day, value: m.intervalDays, to: .now)
        // 自动掌握：最近连续 3 次 ≥8 分（中间错一次就重新攒）
        if m.masteredStreak >= masteredStreak {
            m.isMastered = true
        }
    }
}
