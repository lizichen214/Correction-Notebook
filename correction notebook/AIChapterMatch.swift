import Foundation
import SwiftData

// MARK: - 发给模型的目录清单

/// 目录里的一个节点。发给模型的只是 `index`（序号），回来时按序号反查，
/// 这样模型不用抄 UUID，也不会因为抄错 UUID 而把题归到别的册里。
struct ChapterOutlineEntry {
    let index: Int
    let chapterID: UUID
    let workbookID: UUID
    let workbookName: String
    let number: String
    let title: String
    let depth: Int
}

enum ChapterOutline {
    /// 只取「接受这个学科」的练习册（`Workbook.accepts`），按册顺序 + 章节编号顺序展开
    static func entries(workbooks: [Workbook],
                        chapters: [WorkbookChapter],
                        subject: String) -> [ChapterOutlineEntry] {
        let books = workbooks
            .filter { $0.accepts(subjectName: subject) }
            .sorted { $0.createdAt < $1.createdAt }

        var out: [ChapterOutlineEntry] = []
        var index = 0
        for book in books {
            for node in ChapterTree.entries(for: book.id, in: chapters) {
                index += 1
                out.append(ChapterOutlineEntry(index: index,
                                               chapterID: node.chapter.id,
                                               workbookID: book.id,
                                               workbookName: book.name,
                                               number: node.number,
                                               title: node.chapter.title,
                                               depth: node.depth))
            }
        }
        return out
    }

    /// 一行一节：「12.   2.6.1 反函数」，缩进表示层级，【】开头是册名
    static func text(_ entries: [ChapterOutlineEntry]) -> String {
        var lines: [String] = []
        var lastBook: String?
        for e in entries {
            if lastBook != e.workbookName {
                lines.append("【\(e.workbookName)】")
                lastBook = e.workbookName
            }
            lines.append("\(e.index). \(String(repeating: "  ", count: e.depth))\(e.number) \(e.title)")
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - 模型返回的归类结果

/// 一次归类请求的全部产出：解析好的结果 + 模型的思考过程（reasoning_content）+ 原始正文
struct AIMatchResult {
    var match: AIChapterMatch
    var reasoning: String
    var raw: String
}

struct AIChapterMatch {
    struct NewChapter {
        /// 挂在哪一节下面（目录里的序号）；nil = 顶层新建
        var under: Int?
        /// 顶层新建时必须有册名
        var workbook: String?
        var title: String
    }

    var picks: [Int] = []
    var newChapters: [NewChapter] = []
    var reason: String = ""

    var isEmpty: Bool { picks.isEmpty && newChapters.isEmpty }

    /// 容错解析：允许 ```json 包裹、字段改名、数字写成字符串
    static func parse(_ raw: String) -> AIChapterMatch? {
        guard let obj = jsonObject(from: raw) else { return nil }

        var result = AIChapterMatch()
        let pickValues = firstArray(in: obj, keys: ["picks", "chapters", "selected", "ids"])
        result.picks = pickValues.compactMap { intValue($0) }

        let proposals = firstArray(in: obj, keys: ["newChapters", "new_chapters", "new", "create"])
        result.newChapters = proposals.compactMap { value -> NewChapter? in
            guard let dict = value as? [String: Any] else {
                // 允许直接写字符串（当作顶层新章节，册名后面再补）
                if let title = value as? String, !title.isEmpty {
                    return NewChapter(under: nil, workbook: nil, title: title)
                }
                return nil
            }
            let title = (firstString(in: dict, keys: ["title", "name", "章节", "节点"]) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return nil }
            let under = intValue(firstValue(in: dict, keys: ["under", "parent", "parentIndex", "挂到", "父章节"]))
            let book = firstString(in: dict, keys: ["workbook", "book", "册", "练习册"])
            return NewChapter(under: under, workbook: book, title: title)
        }

        result.reason = (firstString(in: obj, keys: ["reason", "why", "rationale", "explanation", "依据", "说明", "理由"]) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return result.isEmpty ? nil : result
    }

    // MARK: 小工具

    private static func jsonObject(from raw: String) -> [String: Any]? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end {
            text = String(text[start...end])
        }
        guard let data = text.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func firstValue(in dict: [String: Any], keys: [String]) -> Any? {
        for key in keys {
            if let v = dict[key], !(v is NSNull) { return v }
        }
        return nil
    }

    private static func firstString(in dict: [String: Any], keys: [String]) -> String? {
        firstValue(in: dict, keys: keys) as? String
    }

    private static func firstArray(in dict: [String: Any], keys: [String]) -> [Any] {
        (firstValue(in: dict, keys: keys) as? [Any]) ?? []
    }

    /// 模型可能把序号写成 3 / 3.0 / "3" / "#3"
    private static func intValue(_ value: Any?) -> Int? {
        switch value {
        case let n as Int: return n
        case let d as Double: return Int(d)
        case let s as String:
            let digits = s.filter { $0.isNumber }
            return Int(digits)
        default: return nil
        }
    }
}

// MARK: - 落地：选中 + 新建

enum ChapterMatchPlan {
    struct Outcome {
        var pickedNames: [String] = []
        var createdNames: [String] = []
        var notes: [String] = []
        var chapterIDs: [UUID] = []
        var createdChapterIDs: [UUID] = []

        /// 「选 2.6 函数… · 新建 韦达定理」——给界面一行话说清干了什么
        var summary: String {
            var parts: [String] = []
            if !pickedNames.isEmpty { parts.append("归入 " + pickedNames.joined(separator: "、")) }
            if !createdNames.isEmpty { parts.append("新建 " + createdNames.joined(separator: "、")) }
            if parts.isEmpty { parts.append("目录里没有合适的章节") }
            if !notes.isEmpty { parts.append("（" + notes.joined(separator: "；") + "）") }
            return parts.joined(separator: " · ")
        }
    }

    /// 把模型的选择落到数据上：命中的章节返回 id，提议的新章节真的建出来
    static func apply(_ match: AIChapterMatch,
                      entries: [ChapterOutlineEntry],
                      workbooks: [Workbook],
                      chapters: [WorkbookChapter],
                      context: ModelContext) -> Outcome {
        var outcome = Outcome()
        let byIndex = Dictionary(uniqueKeysWithValues: entries.map { ($0.index, $0) })
        // 本批新建的节点也要参与后续「去重 / 排同一层序号」，否则两条提议会撞号
        var pool = chapters

        func accept(_ id: UUID, name: String) {
            guard !outcome.chapterIDs.contains(id) else { return }
            outcome.chapterIDs.append(id)
            outcome.pickedNames.append(name)
        }

        // 提示词要求最多 4 个；真给了更多也只取前 6 个，防止一次归类把选择框塞满
        if match.picks.count > 6 {
            outcome.notes.append("模型给了 \(match.picks.count) 个序号，只取前 6 个")
        }
        for index in match.picks.prefix(6) {
            guard let entry = byIndex[index] else {
                outcome.notes.append("序号 \(index) 不在目录里")
                continue
            }
            accept(entry.chapterID, name: "\(entry.number) \(entry.title)")
        }

        for proposal in match.newChapters {
            let title = proposal.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty, title.count <= 30 else {
                outcome.notes.append("新章节名不合法")
                continue
            }

            var workbookID: UUID?
            var parentID: UUID?

            if let under = proposal.under {
                guard let parent = byIndex[under] else {
                    outcome.notes.append("找不到父章节 #\(under)")
                    continue
                }
                workbookID = parent.workbookID
                parentID = parent.chapterID
            } else {
                guard let raw = proposal.workbook?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !raw.isEmpty else {
                    outcome.notes.append("顶层新章节没给册名")
                    continue
                }
                let book = workbooks.first { $0.name == raw }
                    ?? workbooks.first { $0.name.contains(raw) || raw.contains($0.name) }
                guard let book else {
                    outcome.notes.append("找不到练习册「\(raw)」")
                    continue
                }
                workbookID = book.id
                parentID = nil
            }

            guard let workbookID else { continue }

            // 同一层已有同名章节就直接用，避免反复归类攒出一堆重复节
            if let existing = pool.first(where: {
                $0.workbookID == workbookID && $0.parentID == parentID
                    && $0.title.trimmingCharacters(in: .whitespacesAndNewlines) == title
            }) {
                accept(existing.id, name: title)
                continue
            }

            let chapter = WorkbookChapter(
                workbookID: workbookID,
                parentID: parentID,
                title: title,
                sortIndex: ChapterTree.nextSortIndex(workbookID: workbookID,
                                                     parentID: parentID,
                                                     in: pool)
            )
            context.insert(chapter)
            pool.append(chapter)
            outcome.createdChapterIDs.append(chapter.id)
            outcome.chapterIDs.append(chapter.id)
            outcome.createdNames.append(title)
        }

        return outcome
    }
}
