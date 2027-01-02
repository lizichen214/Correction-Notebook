import SwiftUI

/// 考前突击引擎：综合「复习频率 + 错误次数 + 重要性 + 难度 + 来源」算出 0-100 的突击优先级分。
/// 用于一键找出「反复错 + 校内考试/作业来源 + 高重要性 + 高难度」的题，考前集中攻克。
enum CrashReviewEngine {
    /// 各因子权重（合计 100）
    static let wFrequency = 30.0   // 复习次数（反复接触）
    static let wWrong = 15.0       // 累计低分次数（反复错）
    static let wImportance = 20.0  // 重要性
    static let wDifficulty = 15.0  // 难度（越难越值得考前再看一遍）
    static let wSource = 20.0      // 来源权重（校内考试/作业）

    /// 默认阈值
    static let defaultThreshold = 45.0

    /// 来源权重（字符串入参，非法回退作业）
    static func sourceWeight(_ raw: String) -> Double {
        (SourceType(rawValue: raw) ?? .homework).crashWeight
    }

    /// 复习频率分（复习 5 次封顶）
    static func frequencyScore(_ count: Int) -> Double {
        wFrequency * min(1.0, Double(max(count, 0)) / 5.0)
    }

    /// 错误次数分（错 3 次封顶）
    static func wrongScore(_ count: Int) -> Double {
        wWrong * min(1.0, Double(max(count, 0)) / 3.0)
    }

    /// 重要性分（1~5 线性）
    static func importanceScore(_ importance: Int) -> Double {
        wImportance * (Double(min(max(importance, 1), 5)) / 5.0)
    }

    /// 难度分：XXXE 0 分 → XXXH 满权，按九档线性
    static func difficultyScore(_ level: Difficulty) -> Double {
        wDifficulty * level.ratio
    }

    /// 来源分
    static func sourceScore(_ type: String) -> Double {
        wSource * sourceWeight(type)
    }

    /// 总分 0-100
    static func score(for m: Mistake) -> Double {
        frequencyScore(m.reviewCount)
            + wrongScore(m.wrongCount)
            + importanceScore(m.importance)
            + difficultyScore(m.difficultyLevel)
            + sourceScore(m.sourceType)
    }

    /// 分项明细（供 UI 展示各因子贡献）
    struct Breakdown {
        let frequency: Double
        let wrong: Double
        let importance: Double
        let difficulty: Double
        let source: Double
        let total: Double
    }

    static func breakdown(for m: Mistake) -> Breakdown {
        Breakdown(
            frequency: frequencyScore(m.reviewCount),
            wrong: wrongScore(m.wrongCount),
            importance: importanceScore(m.importance),
            difficulty: difficultyScore(m.difficultyLevel),
            source: sourceScore(m.sourceType),
            total: score(for: m)
        )
    }
}

/// 一道题 + 其突击分，供考前突击列表与详情翻页使用。
struct ScoredMistake: Identifiable {
    let mistake: Mistake
    let breakdown: CrashReviewEngine.Breakdown
    var id: UUID { mistake.id }
}
