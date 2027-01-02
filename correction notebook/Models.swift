import Foundation
import SwiftData
import SwiftUI

enum QuestionType: String, CaseIterable, Identifiable {
    case subjective = "主观题"
    case choice = "选择题"
    var id: String { rawValue }
}

enum SourceType: String, CaseIterable, Identifiable {
    case homework = "作业"
    case accumulation = "积累"
    case quiz = "小型考试测试"
    case exam = "期中期末"
    case external = "校外"
    var id: String { rawValue }
    /// 导出第三关键字排序优先级（按列举顺序升序）
    var rank: Int {
        switch self {
        case .homework: return 0
        case .accumulation: return 1
        case .quiz: return 2
        case .exam: return 3
        case .external: return 4
        }
    }
    /// 考前突击来源权重：期中期末 > 小型考试 > 作业/积累 > 校外（校外不参与突击）
    var crashWeight: Double {
        switch self {
        case .exam: return 1.0
        case .quiz: return 0.7
        case .homework: return 0.4
        case .accumulation: return 0.4
        case .external: return 0.0
        }
    }
}

/// 题目难度梯度：XXXE 最易 → XXXH 最难（E = Easy，M = Medium，H = Hard）
enum Difficulty: Int, CaseIterable, Identifiable {
    case xxxEasy = 0, xxEasy = 1, xEasy = 2, easy = 3, medium = 4
    case hard = 5, xHard = 6, xxHard = 7, xxxHard = 8

    var id: Int { rawValue }

    /// 新建题目默认「中等」
    static let defaultValue: Difficulty = .medium

    var code: String {
        switch self {
        case .xxxEasy: return "XXXE"
        case .xxEasy:  return "XXE"
        case .xEasy:   return "XE"
        case .easy:    return "E"
        case .medium:  return "M"
        case .hard:    return "H"
        case .xHard:   return "XH"
        case .xxHard:  return "XXH"
        case .xxxHard: return "XXXH"
        }
    }

    /// 中文释义（提示 / 详情页用）
    var name: String {
        switch self {
        case .xxxEasy: return "送分"
        case .xxEasy:  return "很简单"
        case .xEasy:   return "简单"
        case .easy:    return "偏易"
        case .medium:  return "中等"
        case .hard:    return "偏难"
        case .xHard:   return "困难"
        case .xxHard:  return "很难"
        case .xxxHard: return "极难"
        }
    }

    /// 由易到难的色阶：青绿 → 绿 → 蓝 → 橙 → 红 → 紫
    var color: Color {
        switch self {
        case .xxxEasy: return .mint
        case .xxEasy:  return .teal
        case .xEasy:   return .green
        case .easy:    return Color(red: 0.42, green: 0.60, blue: 0.20)
        case .medium:  return .blue
        case .hard:    return .orange
        case .xHard:   return Color(red: 0.88, green: 0.45, blue: 0.10)
        case .xxHard:  return .red
        case .xxxHard: return .purple
        }
    }

    /// 色阶位置 0~1（渐变条定位用）
    var ratio: Double { Double(rawValue) / Double(Difficulty.allCases.count - 1) }

    /// 存库值是 Int?（旧数据为 nil）→ 还原成难度，默认中等
    static func resolve(_ raw: Int?) -> Difficulty {
        guard let raw, let d = Difficulty(rawValue: raw) else { return .defaultValue }
        return d
    }

    /// 「XXH · 很难」
    var fullText: String { "\(code) · \(name)" }
}

/// 一道错题。图片以文件形式落盘（见 ImageStore），这里只存文件名列表。
@Model
final class Mistake {
    @Attribute(.unique) var id: UUID
    var subject: String          // 学科名
    var title: String            // 题目简述/题目内容（可为空；纯文字题直接写题干）
    var reason: String           // 错因（所有题型通用）
    var questionType: String = QuestionType.subjective.rawValue
    // 主观题
    var wrongSolution: String    // 错解
    var correctSolution: String  // 正解
    // 选择题
    var options: [String] = []         // 选项内容
    var correctOptions: [Int] = []     // 正确选项索引
    var userOptions: [Int] = []        // 我的答案索引（错误选择）
    // 重要性 & 来源
    var importance: Int = 3            // 1~5，对应 ! ~ !!!!!
    var difficulty: Int? = nil         // 难度 0=XXXE … 8=XXXH；nil = 旧数据，按中等处理
    var sourceXXX: String = ""         // 来源说明（用户填写）
    var sourceType: String = SourceType.homework.rawValue
    var sourceDate: Date? = nil        // 来源日期
    var folderID: UUID? = nil          // 所属题目夹（nil = 未归档）
    /// 旧版单归属字段：仅为兼容老数据保留，新逻辑一律走 chapterIDs
    var workbookID: UUID? = nil
    var chapterID: UUID? = nil
    /// 所属练习册章节（**可多个**，甚至跨练习册）；nil = 从未设置，[] = 明确不归类
    var chapterIDs: [UUID]? = nil
    // 通用
    var imageFileNames: [String] = []  // 图片文件名
    var createdAt: Date
    var reviewedAt: Date?
    var reviewCount: Int
    var isMastered: Bool
    // 复习排期（0-10 掌握评分驱动的间隔重复）
    var nextReviewDate: Date? = nil   // 下次复习日期；nil = 从未排期，视为立即到期
    var intervalDays: Int = 0         // 当前复习间隔（天）
    var lastScore: Int? = nil         // 最近一次掌握评分（0-10）
    var wrongCount: Int = 0           // 累计"又错了"次数（复习评分 <7 记一次）
    /// 最近若干次掌握评分（新→旧，最多 8 条）；旧数据为 nil，视为"没有记录"
    var recentScores: [Int]? = nil
    // AI 生成的答案草稿（只走 DeepSeek 官方）
    var aiRawJSON: String? = nil      // 模型原始 JSON 输出（含答案、步骤、置信度）
    var aiState: String? = nil        // "draft" 草稿 / "adopted" 已采纳
    var aiModel: String? = nil        // 生成时用的模型名
    var aiPromptVersion: Int? = nil   // 生成时的提示词版本（用于事后对比哪版更准）
    var aiReasoning: String? = nil    // 推理模型返回的内置思考过程（reasoning_content）
    var aiGeneratedAt: Date? = nil
    var aiDetail: Int? = nil          // 生成时的解题详细度（1 精简 ~ 5 详细）；nil = 3
    /// 与 AI 的追问聊天记录（JSON 数组，见 AIChatLog）。首轮答案仍存 aiRawJSON，不重复存
    var aiChatJSON: String? = nil

    init(subject: String,
         title: String = "",
         reason: String = "",
         questionType: QuestionType = .subjective,
         wrongSolution: String = "",
         correctSolution: String = "",
         options: [String] = [],
         correctOptions: [Int] = [],
         userOptions: [Int] = [],
         importance: Int = 3,
         difficulty: Difficulty = .defaultValue,
         sourceXXX: String = "",
         sourceType: SourceType = .homework,
         sourceDate: Date? = nil,
         folderID: UUID? = nil,
         chapterIDs: [UUID]? = nil,
         imageFileNames: [String] = [],
         createdAt: Date = .now) {
        self.id = UUID()
        self.subject = subject
        self.title = title
        self.reason = reason
        self.questionType = questionType.rawValue
        self.wrongSolution = wrongSolution
        self.correctSolution = correctSolution
        self.options = options
        self.correctOptions = correctOptions
        self.userOptions = userOptions
        self.importance = min(max(importance, 1), 5)
        self.difficulty = difficulty.rawValue
        self.sourceXXX = sourceXXX
        self.sourceType = sourceType.rawValue
        self.sourceDate = sourceDate
        self.folderID = folderID
        self.workbookID = nil
        self.chapterID = nil
        self.chapterIDs = chapterIDs
        self.imageFileNames = imageFileNames
        self.createdAt = createdAt
        self.reviewedAt = nil
        self.reviewCount = 0
        self.isMastered = false
        self.nextReviewDate = .now
        self.intervalDays = 0
        self.lastScore = nil
        self.wrongCount = 0
        self.recentScores = nil
    }

    var isChoice: Bool { questionType == QuestionType.choice.rawValue }

    /// 所属章节（可能多个，可能跨练习册）：新字段优先，老数据回退到单值字段
    var chapterIDList: [UUID] {
        if let ids = chapterIDs { return ids }
        return chapterID.map { [$0] } ?? []
    }

    var chapterIDSet: Set<UUID> { Set(chapterIDList) }

    var belongsToAnyChapter: Bool { !chapterIDList.isEmpty }

    /// 是否归在给定章节集合里的任意一节
    func belongs(to scope: Set<UUID>) -> Bool {
        !chapterIDSet.isDisjoint(with: scope)
    }

    /// 章节被删除时调用：只摘掉这些 id，题目挂在其它章节下的归属保留
    func detachChapters(_ deleted: Set<UUID>) {
        guard !chapterIDSet.isDisjoint(with: deleted) else { return }
        chapterIDs = chapterIDList.filter { !deleted.contains($0) }
        chapterID = nil       // 老字段不再保留，否则回退逻辑会把它又算回来
        workbookID = nil
    }

    /// 最近连续评到「会」以上（≥8 分）的次数；中间只要掉到 8 分以下就清零重计
    var masteredStreak: Int {
        guard let scores = recentScores else { return 0 }
        var n = 0
        for s in scores {
            if s >= ReviewEngine.masteredScore { n += 1 } else { break }
        }
        return n
    }

    /// 最近评分（新→旧），旧数据没有记录时为空
    var scoreHistory: [Int] { recentScores ?? [] }

    var importanceText: String { String(repeating: "!", count: importance) }

    /// 难度等级（旧数据无值 → 中等）
    var difficultyLevel: Difficulty { Difficulty.resolve(difficulty) }

    /// 用于导出排序 / 时间筛选的日期：来源日期优先，回退创建时间
    var effectiveDate: Date { sourceDate ?? createdAt }

    /// 出处标签（类型 · 用户说明），用于列表灰字括号展示
    var sourceLabel: String {
        let t = sourceType.trimmingCharacters(in: .whitespacesAndNewlines)
        let x = sourceXXX.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return x }
        if x.isEmpty { return t }
        return "\(t) · \(x)"
    }

    /// 是否到期该复习（未掌握 + 下次复习时间已到）；按天判断
    var isDue: Bool {
        if isMastered { return false }
        guard let d = nextReviewDate else { return true }
        let cal = Calendar.current
        return cal.startOfDay(for: d) <= cal.startOfDay(for: TestClock.shared.now)
    }

    /// 距下次复习还有几天（已到期返回负数）
    var daysUntilReview: Int {
        guard let d = nextReviewDate else { return 0 }
        let cal = Calendar.current
        return cal.dateComponents([.day], from: cal.startOfDay(for: TestClock.shared.now), to: cal.startOfDay(for: d)).day ?? 0
    }
}

/// 题目夹：跨学科收集错题，支持自定义名字/图标/颜色/重要性。
@Model
final class Folder {
    @Attribute(.unique) var id: UUID
    var name: String
    var icon: String
    var colorName: String
    var importance: Int
    var createdAt: Date

    init(name: String,
         icon: String = "folder",
         colorName: String = "blue",
         importance: Int = 3,
         createdAt: Date = .now) {
        self.id = UUID()
        self.name = name
        self.icon = icon
        self.colorName = colorName
        self.importance = min(max(importance, 1), 5)
        self.createdAt = createdAt
    }

    var importanceText: String { String(repeating: "!", count: importance) }
}

/// 题目夹元信息：预设颜色与图标。
enum FolderMeta {
    static let colors: [(name: String, color: Color)] = [
        ("blue", .blue), ("purple", .purple), ("green", .green),
        ("orange", .orange), ("red", .red), ("teal", .teal),
        ("indigo", .indigo), ("pink", .pink), ("brown", .brown), ("gray", .gray)
    ]

    static func color(for name: String) -> Color {
        colors.first { $0.name == name }?.color ?? .gray
    }

    static let icons: [String] = [
        "folder", "star", "flame", "book", "bookmark", "graduationcap",
        "target", "bolt", "heart", "puzzlepiece", "trophy", "lightbulb",
        "paperclip", "flag", "tag", "leaf"
    ]
}

/// 单个学科的展示元信息
struct SubjectInfo: Identifiable, Hashable {
    let name: String
    let icon: String
    let colorName: String
    var id: String { name }
}

/// 学科分组（编辑器的分组下拉用）
struct SubjectGroup: Identifiable {
    let name: String
    let subjects: [SubjectInfo]
    var id: String { name }
}

/// 学科元信息：预设分组（50+ 学科）+ 配色 + 图标。自定义学科用稳定哈希兜底配色。
enum SubjectMeta {
    static let groups: [SubjectGroup] = [
        SubjectGroup(name: "数学与科学", subjects: [
            SubjectInfo(name: "数学", icon: "function", colorName: "blue"),
            SubjectInfo(name: "物理", icon: "atom", colorName: "purple"),
            SubjectInfo(name: "化学", icon: "flask", colorName: "green"),
            SubjectInfo(name: "生物", icon: "leaf", colorName: "teal"),
            SubjectInfo(name: "信息/编程", icon: "chevron.left.forwardslash.chevron.right", colorName: "indigo"),
            SubjectInfo(name: "计算机科学", icon: "cpu", colorName: "indigo"),
            SubjectInfo(name: "人工智能", icon: "brain.head.profile", colorName: "purple"),
            SubjectInfo(name: "数学建模", icon: "x.squareroot", colorName: "blue"),
            SubjectInfo(name: "统计学", icon: "chart.bar.xaxis", colorName: "blue"),
            SubjectInfo(name: "环境科学", icon: "leaf.circle", colorName: "green"),
            SubjectInfo(name: "地球科学", icon: "globe.americas", colorName: "brown"),
            SubjectInfo(name: "天文", icon: "moon.stars", colorName: "indigo"),
            SubjectInfo(name: "材料科学", icon: "cube", colorName: "brown"),
            SubjectInfo(name: "神经科学", icon: "brain", colorName: "teal")
        ]),
        SubjectGroup(name: "学科竞赛", subjects: [
            SubjectInfo(name: "数学竞赛", icon: "sum", colorName: "blue"),
            SubjectInfo(name: "物理竞赛", icon: "atom", colorName: "purple"),
            SubjectInfo(name: "化学竞赛", icon: "testtube.2", colorName: "green"),
            SubjectInfo(name: "生物竞赛", icon: "microbe", colorName: "teal"),
            SubjectInfo(name: "信息学竞赛", icon: "curlybraces", colorName: "indigo")
        ]),
        SubjectGroup(name: "语言", subjects: [
            SubjectInfo(name: "语文", icon: "character.book.closed", colorName: "red"),
            SubjectInfo(name: "英语", icon: "text.book.closed", colorName: "orange"),
            SubjectInfo(name: "英文写作", icon: "square.and.pencil", colorName: "orange"),
            SubjectInfo(name: "托福", icon: "graduationcap", colorName: "pink"),
            SubjectInfo(name: "雅思", icon: "graduationcap", colorName: "pink"),
            SubjectInfo(name: "SAT", icon: "graduationcap", colorName: "orange"),
            SubjectInfo(name: "法语", icon: "globe.europe.africa", colorName: "pink"),
            SubjectInfo(name: "德语", icon: "globe.europe.africa", colorName: "brown"),
            SubjectInfo(name: "西班牙语", icon: "globe.europe.africa", colorName: "orange"),
            SubjectInfo(name: "日语", icon: "globe.asia.australia", colorName: "red"),
            SubjectInfo(name: "韩语", icon: "globe.asia.australia", colorName: "purple"),
            SubjectInfo(name: "拉丁语", icon: "character.bubble", colorName: "gray")
        ]),
        SubjectGroup(name: "人文与社会", subjects: [
            SubjectInfo(name: "历史", icon: "books.vertical", colorName: "brown"),
            SubjectInfo(name: "地理", icon: "globe.asia.australia", colorName: "teal"),
            SubjectInfo(name: "政治", icon: "building.columns", colorName: "red"),
            SubjectInfo(name: "经济", icon: "chart.line.uptrend.xyaxis", colorName: "orange"),
            SubjectInfo(name: "哲学", icon: "lightbulb", colorName: "purple"),
            SubjectInfo(name: "社会学", icon: "person.3", colorName: "teal"),
            SubjectInfo(name: "心理学", icon: "brain", colorName: "indigo"),
            SubjectInfo(name: "法律", icon: "book.closed", colorName: "brown"),
            SubjectInfo(name: "商科/管理", icon: "briefcase", colorName: "orange"),
            SubjectInfo(name: "国际关系", icon: "globe", colorName: "blue")
        ]),
        SubjectGroup(name: "艺术与体育", subjects: [
            SubjectInfo(name: "音乐", icon: "music.note", colorName: "pink"),
            SubjectInfo(name: "美术", icon: "paintpalette", colorName: "purple"),
            SubjectInfo(name: "书法", icon: "paintbrush", colorName: "brown"),
            SubjectInfo(name: "设计", icon: "ruler", colorName: "blue"),
            SubjectInfo(name: "摄影", icon: "camera", colorName: "indigo"),
            SubjectInfo(name: "戏剧", icon: "theatermasks", colorName: "red"),
            SubjectInfo(name: "舞蹈", icon: "figure.wave", colorName: "pink"),
            SubjectInfo(name: "体育", icon: "sportscourt", colorName: "green")
        ]),
        SubjectGroup(name: "技术与实践", subjects: [
            SubjectInfo(name: "通用技术", icon: "wrench.and.screwdriver", colorName: "gray"),
            SubjectInfo(name: "工程", icon: "gearshape.2", colorName: "orange"),
            SubjectInfo(name: "创客", icon: "hammer", colorName: "indigo"),
            SubjectInfo(name: "综合实践", icon: "list.bullet.rectangle", colorName: "gray"),
            SubjectInfo(name: "竞赛专项", icon: "trophy", colorName: "red")
        ]),
        SubjectGroup(name: "其他", subjects: [
            SubjectInfo(name: "自学/兴趣", icon: "book", colorName: "gray"),
            SubjectInfo(name: "其他", icon: "square.grid.2x2", colorName: "gray")
        ])
    ]

    /// 全部预设学科（按分组顺序展平）
    static let presets: [String] = groups.flatMap { $0.subjects.map(\.name) }

    private static let all: [SubjectInfo] = groups.flatMap(\.subjects)

    static func info(for name: String) -> SubjectInfo? {
        all.first { $0.name == name }
    }

    /// 自定义学科的兜底调色板（按名字稳定取色，跨启动一致）
    private static let fallbackColors: [String] = [
        "blue", "purple", "green", "orange", "red", "teal", "indigo", "pink", "brown"
    ]

    static func color(for name: String) -> Color {
        if let info = info(for: name) {
            let base = FolderMeta.color(for: info.colorName)
            // 竞赛学科与对应基础学科同色系，色环上分不出，统一加深一档
            return isContestSubject(name) ? Color(nsColor: NSColor(base).blended(withFraction: 0.3, of: .black) ?? NSColor(base)) : base
        }
        return FolderMeta.color(for: fallbackColors[stableIndex(name, mod: fallbackColors.count)])
    }

    /// 是否属于「学科竞赛」分组（按组判定，后续加学科自动跟随）
    private static func isContestSubject(_ name: String) -> Bool {
        guard let g = groups.first(where: { $0.name == "学科竞赛" }) else { return false }
        return g.subjects.contains { $0.name == name }
    }

    static func icon(for name: String) -> String {
        info(for: name)?.icon ?? "square.grid.2x2"
    }

    /// 学科配色名（建题目夹时继承学科的颜色）
    static func colorName(for name: String) -> String {
        if let info = info(for: name) { return info.colorName }
        return fallbackColors[stableIndex(name, mod: fallbackColors.count)]
    }

    /// 不用 hashValue（每次启动随机加盐），自己算稳定散列
    private static func stableIndex(_ s: String, mod: Int) -> Int {
        var h = 5381
        for u in s.unicodeScalars { h = (h &* 33 &+ Int(u.value)) & 0x7fff_ffff }
        return h % mod
    }
}
