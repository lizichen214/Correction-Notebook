import Foundation
import SwiftData
import SwiftUI

// MARK: - 试卷/作业批改的数据模型（V5）

/// 主观题作答对比片段：
/// - keep   = 学生答案中正确、可保留的部分（界面加粗）
/// - add    = 学生缺失、应补上的内容（绿色）
/// - remove = 学生写错、应删去的内容（红色删除线）
struct PaperDiffSegment: Codable, Hashable {
    var t: String          // keep / add / remove / praise
    var text: String
    var note: String? = nil // 批注（praise 段必带；其它段可空）
}

/// 一道题的批改结果（整个数组序列化进 Paper.payloadJSON）
struct PaperQuestionResult: Codable, Hashable {
    var number: String = ""
    var type: String = "subjective"      // "choice" / "subjective"
    var title: String = ""
    var options: [String] = []
    var correctOptions: [Int] = []
    var studentOptions: [Int] = []
    var studentAnswer: String = ""
    var referenceAnswer: String = ""
    var score: Double = 0
    var fullScore: Double = 0
    var correct: Bool = false
    var analysis: String = ""
    var diff: [PaperDiffSegment] = []
    var difficulty: Int? = nil

    var isChoice: Bool { type.lowercased() == "choice" }

    var difficultyLevel: Difficulty? {
        guard let d = difficulty else { return nil }
        return Difficulty(rawValue: min(max(d, 0), 8))
    }

    /// 得分文字：「3 / 5」；整数省掉 .0
    var scoreText: String {
        "\(PaperFormat.num(score)) / \(PaperFormat.num(fullScore))"
    }
}

/// 整份卷子的批改结果
struct PaperPayload: Codable, Hashable {
    var summary: String = ""
    var totalScore: Double = 0
    var fullScore: Double = 0
    var questions: [PaperQuestionResult] = []
}

enum PaperFormat {
    static func num(_ v: Double) -> String {
        if abs(v.rounded() - v) < 0.001 { return String(Int(v.rounded())) }
        return String(format: "%.1f", v)
    }
}

/// 一份已记录（或正在查看）的试卷批改记录。
/// 题目明细与「已加入错题本」的映射都以 JSON 字符串存，避免频繁改表结构。
@Model
final class Paper {
    @Attribute(.unique) var id: UUID
    var title: String
    var subject: String
    var sourceType: String = SourceType.homework.rawValue
    var sourceDate: Date? = nil
    var createdAt: Date
    var imageFileNames: [String] = []
    var payloadJSON: String = ""
    /// JSON：{"0":"<Mistake uuid>", "3":"..."}，键是题目在 questions 里的下标
    var linkedJSON: String? = nil
    /// 批改后追问记录（JSON：[AIChatMessage]，与错题追问同格式）
    var chatJSON: String? = nil
    var model: String? = nil
    var gradedAt: Date? = nil

    init(title: String,
         subject: String,
         sourceType: SourceType = .homework,
         sourceDate: Date? = nil,
         imageFileNames: [String] = [],
         payloadJSON: String = "",
         model: String? = nil,
         createdAt: Date = .now) {
        self.id = UUID()
        self.title = title
        self.subject = subject
        self.sourceType = sourceType.rawValue
        self.sourceDate = sourceDate
        self.createdAt = createdAt
        self.imageFileNames = imageFileNames
        self.payloadJSON = payloadJSON
        self.model = model
        self.gradedAt = createdAt
    }

    var payload: PaperPayload? {
        guard let data = payloadJSON.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(PaperPayload.self, from: data)
    }

    /// 题目下标 → 已加入错题本的题目 id
    var linkedMap: [Int: UUID] {
        guard let json = linkedJSON,
              let data = json.data(using: .utf8),
              let raw = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        var map: [Int: UUID] = [:]
        for (k, v) in raw {
            if let idx = Int(k), let uuid = UUID(uuidString: v) { map[idx] = uuid }
        }
        return map
    }

    func storeLinked(_ map: [Int: UUID]) {
        var raw: [String: String] = [:]
        for (k, v) in map { raw[String(k)] = v.uuidString }
        guard let data = try? JSONEncoder().encode(raw),
              let text = String(data: data, encoding: .utf8) else { return }
        linkedJSON = text
    }

    /// 错题（未答对）的下标，按题号顺序
    var wrongIndices: [Int] {
        guard let qs = payload?.questions else { return [] }
        return qs.enumerated().filter { !$0.element.correct }.map(\.offset)
    }

    var sourceTypeValue: SourceType {
        SourceType(rawValue: sourceType) ?? .homework
    }

    var effectiveDate: Date { sourceDate ?? createdAt }
}

/// 把批改结果落成错题、放入题目夹的纯逻辑（界面与测试共用）
enum PaperMistakeBuilder {
    /// 用一道题的批改结果建一个 Mistake（不 insert，由调用方插入上下文）
    static func makeMistake(from q: PaperQuestionResult, paper: Paper, folderID: UUID?) -> Mistake {
        let sourceText = paper.title.isEmpty ? "试卷批改" : paper.title
        let wrongText = q.isChoice ? "" : q.studentAnswer.trimmingCharacters(in: .whitespacesAndNewlines)
        let reasonText = q.analysis.trimmingCharacters(in: .whitespacesAndNewlines)
        let m = Mistake(
            subject: paper.subject,
            title: q.title,
            reason: reasonText,
            questionType: q.isChoice ? .choice : .subjective,
            wrongSolution: wrongText,
            correctSolution: q.isChoice ? "" : q.referenceAnswer,
            options: q.isChoice ? q.options : [],
            correctOptions: q.isChoice ? q.correctOptions : [],
            userOptions: q.isChoice ? q.studentOptions : [],
            importance: 3,
            difficulty: q.difficultyLevel ?? .defaultValue,
            sourceXXX: "\(sourceText) · 第 \(q.number) 题",
            sourceType: paper.sourceTypeValue,
            sourceDate: paper.effectiveDate,
            folderID: folderID,
            chapterIDs: nil,
            imageFileNames: [],
            createdAt: .now
        )
        // 批改时 AI 已经给了参考答案与错因分析 → 直接当作这道题的 AI 解答写进去：
        // 详情页「AI 答案」卡直接有内容、可追问，不用再点一次「生成答案」
        if let raw = aiAnswerJSON(from: q) {
            m.aiRawJSON = raw
            m.aiState = "draft"
            m.aiModel = paper.model
            m.aiGeneratedAt = paper.gradedAt ?? paper.createdAt
            m.aiReasoning = nil
            m.aiDetail = nil
            m.aiChatJSON = nil
        }
        return m
    }

    /// 把批改结果拼成「AI 答案」卡认的 JSON（与 AIService.generate 的返回同结构，AIService.parse 能解析）
    /// - 选择题：answer = 正确选项字母；主观题：answer = 参考答案（含关键步骤）
    /// - notes = 错因分析 / 思路点拨；没有可用答案时返回 nil（详情页会退回「生成答案」按钮）
    static func aiAnswerJSON(from q: PaperQuestionResult) -> String? {
        let answer: String
        if q.isChoice {
            answer = q.correctOptions.sorted().map { Letter.of($0) }.joined()
        } else {
            answer = q.referenceAnswer.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !answer.isEmpty else { return nil }
        let notes = q.analysis.trimmingCharacters(in: .whitespacesAndNewlines)
        var obj: [String: Any] = [
            "answer": answer,
            "steps": [String](),
            "confidence": "high",
            "needsReview": false
        ]
        if !notes.isEmpty { obj["notes"] = notes }
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return nil }
        return text
    }

    /// 把指定下标的错题加入错题本；返回新增数量。
    /// 已加入过的下标会跳过，不重复建题。
    @discardableResult
    static func add(indices: [Int],
                    paper: Paper,
                    folderID: UUID?,
                    context: ModelContext) -> Int {
        guard let qs = paper.payload?.questions else { return 0 }
        var linked = paper.linkedMap
        var added = 0
        for idx in indices where idx >= 0 && idx < qs.count {
            if linked[idx] != nil { continue }
            let m = makeMistake(from: qs[idx], paper: paper, folderID: folderID)
            context.insert(m)
            linked[idx] = m.id
            added += 1
        }
        if added > 0 {
            paper.storeLinked(linked)
            try? context.save()
        }
        return added
    }
}
