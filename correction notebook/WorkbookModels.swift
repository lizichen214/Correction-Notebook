import Foundation
import SwiftData
import SwiftUI

// MARK: - 练习册

/// 练习册：一本练习册下面挂一棵章节树。与「题目夹」的区别在于
/// 章节是**递归树**、有 1.2.3 这样的层级编号，用来对应练习册真实目录。
@Model
final class Workbook {
    @Attribute(.unique) var id: UUID
    var name: String
    var icon: String
    var colorName: String
    /// 关联学科：nil / 空 = 不限学科；设了以后只允许该学科的题归入
    var subject: String? = nil
    var createdAt: Date

    init(name: String,
         icon: String = "book.closed",
         colorName: String = "indigo",
         subject: String? = nil,
         createdAt: Date = .now) {
        self.id = UUID()
        self.name = name
        self.icon = icon
        self.colorName = colorName
        self.subject = subject
        self.createdAt = createdAt
    }

    /// 有没有绑定学科
    var hasSubject: Bool {
        guard let s = subject else { return false }
        return !s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 该学科的题能不能进这本练习册
    func accepts(subjectName: String) -> Bool {
        guard let s = subject, !s.isEmpty else { return true }
        return s == subjectName
    }
}

/// 练习册里的一个章节节点。parentID == nil 表示顶层章节；
/// 编号默认按「同级顺序」递归算出来（重排后自动跟着变），
/// 也可以用 `customNumber` 手动指定（跳过练习册里没有错题的章节时用）。
/// 手动编号受父章节锁定：子编号必须以「父编号.」开头。
@Model
final class WorkbookChapter {
    @Attribute(.unique) var id: UUID
    var workbookID: UUID
    var parentID: UUID?
    var title: String
    var sortIndex: Int
    var createdAt: Date
    /// 用户自定义编号，如 "1.3"。nil / 空 = 自动编号
    var customNumber: String? = nil

    init(workbookID: UUID,
         parentID: UUID? = nil,
         title: String,
         sortIndex: Int = 0,
         customNumber: String? = nil,
         createdAt: Date = .now) {
        self.id = UUID()
        self.workbookID = workbookID
        self.parentID = parentID
        self.title = title
        self.sortIndex = sortIndex
        self.customNumber = customNumber
        self.createdAt = createdAt
    }

    /// 有没有手动设过编号
    var hasCustomNumber: Bool {
        guard let c = customNumber else { return false }
        return !c.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

// MARK: - 编号规则

enum ChapterNumber {
    /// 输入整理：全角转半角、中文句号/逗号当点、去掉所有空白、去掉首尾多余的点、字母统一大写
    static func normalize(_ raw: String) -> String {
        var s = raw.folding(options: [.widthInsensitive], locale: Locale(identifier: "zh_CN"))
        s = s.replacingOccurrences(of: "。", with: ".")
        s = s.replacingOccurrences(of: "，", with: ".")
        s = s.replacingOccurrences(of: "、", with: ".")
        s = s.replacingOccurrences(of: ",", with: ".")
        s = s.filter { !$0.isWhitespace }
        s = s.uppercased()                             // 字母标号只接受大写，输入小写自动转
        while s.hasPrefix(".") { s.removeFirst() }
        while s.hasSuffix(".") { s.removeLast() }
        return s
    }

    /// 必须是「段(.段)*」的形式，例如 1 / 1.2 / 1.2.10 / 2.6.A / A1
    /// 每段可以是纯数字，也可以是 1~4 位「大写字母 + 数字」的混合（A / AB / A1 / 1A）
    static func isValid(_ s: String) -> Bool {
        guard !s.isEmpty else { return false }
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty else { return false }
        for p in parts {
            guard isValidSegment(p) else { return false }
        }
        return true
    }

    /// 段内只允许「大写字母 + 数字」，可纯数字、纯字母或混合（A / AB / A1 / 1A），最长 4 位
    private static func isValidSegment(_ seg: Substring) -> Bool {
        guard !seg.isEmpty, seg.count <= 4 else { return false }
        for ch in seg {
            guard ch.isASCII else { return false }        // 排除中文与全角残留（normalize 已折半角）
            if ch.isNumber { continue }
            guard ch.isLetter, ch.isUppercase else { return false }   // 仅允许大写
        }
        return true
    }

    /// 父编号锁定：子编号必须写成「父编号.xxx」
    static func conforms(_ child: String, parent: String?) -> Bool {
        guard let parent, !parent.isEmpty else { return isValid(child) }
        return child.hasPrefix(parent + ".") && isValid(child)
    }

    /// 编号比较：先比第一段，相同再比下一段（"1.10" 排在 "1.9" 后面，"2.6.A" 排在 "2.6" 后面）
    /// 段内规则：纯数字段按数值比；其余按字典序（0-9 在 A-Z 之前）
    static func isOrderedBefore(_ a: String, _ b: String) -> Bool {
        let x = a.split(separator: ".")
        let y = b.split(separator: ".")
        for i in 0..<min(x.count, y.count) {
            let p = String(x[i])
            let q = String(y[i])
            if p == q { continue }
            return segmentBefore(p, q)
        }
        return x.count < y.count
    }

    /// 段内比较：
    /// 1. 两个纯数字段：按**数值**（1.9 在 1.10 之前）
    /// 2. 纯数字段**永远排在带字母的段之前**（2.6 在 A 之前）
    /// 3. 其余（都带字母）：自然序——拆成「数字块 / 字母块」逐块比，
    ///    数字块按数值（A2 在 A10 前）、字母块按字典序（1A 在 1B 前），
    ///    同位置数字块先于字母块（A1 在 AB 前），前缀短者在前（1A 在 1A1、1AA 前）
    private static func segmentBefore(_ p: String, _ q: String) -> Bool {
        if let a = Int(p), let b = Int(q) { return a < b }
        let pPureNumber = Int(p) != nil
        let qPureNumber = Int(q) != nil
        if pPureNumber != qPureNumber { return pPureNumber }
        return naturalBefore(p, q)
    }

    /// 自然序比较用的一个「块」：一串数字或一串字母
    private struct Piece {
        let isDigits: Bool
        let number: Int
        let text: String
    }

    private static func pieces(_ s: String) -> [Piece] {
        var out: [Piece] = []
        var buffer = ""
        var bufferIsDigits: Bool?
        for ch in s {
            let isDigits = ch.isNumber
            if let current = bufferIsDigits, current != isDigits {
                out.append(makePiece(buffer, digits: current))
                buffer = ""
            }
            bufferIsDigits = isDigits
            buffer.append(ch)
        }
        if !buffer.isEmpty, let current = bufferIsDigits {
            out.append(makePiece(buffer, digits: current))
        }
        return out
    }

    private static func makePiece(_ s: String, digits: Bool) -> Piece {
        Piece(isDigits: digits, number: Int(s) ?? 0, text: s)
    }

    private static func naturalBefore(_ p: String, _ q: String) -> Bool {
        let a = pieces(p)
        let b = pieces(q)
        for i in 0..<min(a.count, b.count) {
            let x = a[i]
            let y = b[i]
            if x.isDigits != y.isDigits { return x.isDigits }     // 数字块先于字母块
            if x.isDigits {
                if x.number != y.number { return x.number < y.number }
            } else if x.text != y.text {
                return x.text < y.text
            }
        }
        return a.count < b.count
    }
}

// MARK: - 递归编号 / 树结构

/// 树上的一个节点（带算好的编号）
struct ChapterNode: Identifiable {
    let chapter: WorkbookChapter
    let number: String      // "1" / "1.2" / "1.2.3"
    let depth: Int          // 0 = 顶层
    let children: [ChapterNode]?

    var id: UUID { chapter.id }
    var numberedTitle: String { "\(number) \(chapter.title)" }
}

enum ChapterTree {
    /// 按深度优先展开成扁平列表（顺序与编号一致，侧边栏/Picker 直接用）
    /// 一棵树上百个节点，先按父节点分组再递归，避免每层都全表过滤
    static func entries(for workbookID: UUID, in chapters: [WorkbookChapter]) -> [ChapterNode] {
        let grouped = groupedChildren(workbookID: workbookID, in: chapters)
        var result: [ChapterNode] = []
        func walk(_ parent: UUID?, _ prefix: String, _ depth: Int) {
            let kids = grouped[parent] ?? []
            for item in assignNumbers(kids, prefix: prefix) {
                result.append(ChapterNode(chapter: item.node, number: item.number, depth: depth, children: nil))
                walk(item.node.id, item.number, depth + 1)
            }
        }
        walk(nil, "", 0)
        return result
    }

    /// 构建带 children 的树（OutlineGroup 用）
    static func tree(for workbookID: UUID, in chapters: [WorkbookChapter]) -> [ChapterNode] {
        let grouped = groupedChildren(workbookID: workbookID, in: chapters)
        func build(_ parent: UUID?, _ prefix: String, _ depth: Int) -> [ChapterNode] {
            let kids = grouped[parent] ?? []
            return assignNumbers(kids, prefix: prefix).map { item in
                let sub = build(item.node.id, item.number, depth + 1)
                return ChapterNode(chapter: item.node, number: item.number, depth: depth,
                                   children: sub.isEmpty ? nil : sub)
            }
        }
        return build(nil, "", 0)
    }

    /// 按父节点分好组，每组内部保持「sortIndex → createdAt」顺序
    private static func groupedChildren(workbookID: UUID,
                                        in chapters: [WorkbookChapter]) -> [UUID?: [WorkbookChapter]] {
        var grouped: [UUID?: [WorkbookChapter]] = [:]
        for c in chapters where c.workbookID == workbookID {
            grouped[c.parentID, default: []].append(c)
        }
        for key in Array(grouped.keys) {
            grouped[key]?.sort {
                if $0.sortIndex != $1.sortIndex { return $0.sortIndex < $1.sortIndex }
                return $0.createdAt < $1.createdAt
            }
        }
        return grouped
    }

    /// 折叠后仍应显示的章节：跳过「祖先被折叠」的整棵子树
    /// - collapsed 里没有的章节视为展开；折叠一个叶子节点无副作用
    static func visibleEntries(for workbookID: UUID,
                              in chapters: [WorkbookChapter],
                              collapsed: Set<UUID>) -> [ChapterNode] {
        let all = entries(for: workbookID, in: chapters)
        guard !collapsed.isEmpty else { return all }
        // 只保留本册的父子关系，避免跨册 UUID 混进来
        var parents: [UUID: UUID?] = [:]
        for c in chapters where c.workbookID == workbookID {
            parents[c.id] = c.parentID
        }
        return all.filter { node in
            var cursor = node.chapter.parentID
            while let pid = cursor {
                if collapsed.contains(pid) { return false }
                guard let next = parents[pid] else { return true }  // 异册/丢失的父节点：按已展开处理
                cursor = next
            }
            return true
        }
    }

    /// 单个章节的编号（找不到返回 nil）
    static func number(of id: UUID, in chapters: [WorkbookChapter]) -> String? {
        guard let target = chapters.first(where: { $0.id == id }) else { return nil }
        return entries(for: target.workbookID, in: chapters).first { $0.chapter.id == id }?.number
    }

    /// 某章节 + 它所有子孙的 id（筛选时要把子章节的题一起算进来）
    static func subtreeIDs(of id: UUID, in chapters: [WorkbookChapter]) -> Set<UUID> {
        var childrenMap: [UUID: [UUID]] = [:]
        for c in chapters {
            if let p = c.parentID { childrenMap[p, default: []].append(c.id) }
        }
        var result: Set<UUID> = [id]
        var frontier: [UUID] = [id]
        while let current = frontier.popLast() {
            for child in childrenMap[current] ?? [] where result.insert(child).inserted {
                frontier.append(child)
            }
        }
        return result
    }

    /// 同级最大 sortIndex + 1，用于"追加到末尾"
    static func nextSortIndex(workbookID: UUID, parentID: UUID?, in chapters: [WorkbookChapter]) -> Int {
        let siblings = chapters.filter { $0.workbookID == workbookID && $0.parentID == parentID }
        return (siblings.map(\.sortIndex).max() ?? -1) + 1
    }

    /// 同级兄弟（按顺序）
    static func siblings(of node: WorkbookChapter, in chapters: [WorkbookChapter]) -> [WorkbookChapter] {
        children(of: node.parentID, workbookID: node.workbookID, in: chapters)
    }

    /// 按当前编号给每一层重排 sortIndex（顶层与各层都按数字大小），
    /// 返回 (章节, 新序号)，由调用方写回。
    static func numberSortPlan(for workbookID: UUID, in chapters: [WorkbookChapter]) -> [(WorkbookChapter, Int)] {
        var plan: [(WorkbookChapter, Int)] = []
        func walk(_ parent: UUID?, _ prefix: String) {
            let kids = children(of: parent, workbookID: workbookID, in: chapters)
            let numbered = assignNumbers(kids, prefix: prefix)
            let ordered = numbered.sorted {
                if $0.number == $1.number { return $0.node.createdAt < $1.node.createdAt }
                return ChapterNumber.isOrderedBefore($0.number, $1.number)
            }
            for (i, item) in ordered.enumerated() {
                plan.append((item.node, i))
            }
            for item in numbered {
                walk(item.node.id, item.number)
            }
        }
        walk(nil, "")
        return plan
    }

    /// 给一组同级章节算编号：手动编号优先（须符合父编号、且不撞号），
    /// 其余按顺序自动编号并跳过已占用的号。
    private static func assignNumbers(_ kids: [WorkbookChapter],
                                      prefix: String) -> [(node: WorkbookChapter, number: String)] {
        var used = Set<String>()
        var auto = 0
        var result: [(node: WorkbookChapter, number: String)] = []

        for node in kids {
            let custom = node.customNumber.map(ChapterNumber.normalize) ?? ""
            let customOK = !custom.isEmpty
                && ChapterNumber.isValid(custom)
                && ChapterNumber.conforms(custom, parent: prefix.isEmpty ? nil : prefix)
                && !used.contains(custom)

            var number: String
            if customOK {
                number = custom
            } else {
                repeat {
                    auto += 1
                    number = prefix.isEmpty ? "\(auto)" : "\(prefix).\(auto)"
                } while used.contains(number)
            }
            used.insert(number)
            result.append((node, number))
        }
        return result
    }

    private static func children(of parent: UUID?,
                                 workbookID: UUID,
                                 in chapters: [WorkbookChapter]) -> [WorkbookChapter] {
        chapters
            .filter { $0.workbookID == workbookID && $0.parentID == parent }
            .sorted {
                if $0.sortIndex != $1.sortIndex { return $0.sortIndex < $1.sortIndex }
                return $0.createdAt < $1.createdAt
            }
    }
}

// MARK: - 通用文本输入弹窗（新建/重命名共用）

struct TextPromptSheet: View {
    @Environment(\.dismiss) private var dismiss

    let title: String
    let prompt: String
    let initialText: String
    let confirmLabel: String
    let onCommit: (String) -> Void

    @State private var text: String

    init(title: String,
         prompt: String,
         initialText: String = "",
         confirmLabel: String = "保存",
         onCommit: @escaping (String) -> Void) {
        self.title = title
        self.prompt = prompt
        self.initialText = initialText
        self.confirmLabel = confirmLabel
        self.onCommit = onCommit
        _text = State(initialValue: initialText)
    }

    private var trimmed: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(confirmLabel) {
                    onCommit(trimmed)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(trimmed.isEmpty)
            }
            .padding(16)
            Divider()
            TextField(prompt, text: $text)
                .textFieldStyle(.roundedBorder)
                .padding(16)
        }
        .frame(width: 360)
    }
}

// MARK: - 章节编号编辑弹窗

/// 手动给章节标号。父编号锁定：子章节只能写「父编号.xxx」。
struct ChapterNumberSheet: View {
    @Environment(\.dismiss) private var dismiss

    let chapterTitle: String
    let parentNumber: String?
    let initialNumber: String
    /// 同册其他章节已占用的编号 → 标题（用于撞号提示）
    let takenNumbers: [String: String]
    /// nil 表示恢复自动编号
    let onCommit: (String?) -> Void

    @State private var text: String

    init(chapterTitle: String,
         parentNumber: String?,
         initialNumber: String,
         takenNumbers: [String: String],
         onCommit: @escaping (String?) -> Void) {
        self.chapterTitle = chapterTitle
        self.parentNumber = parentNumber
        self.initialNumber = initialNumber
        self.takenNumbers = takenNumbers
        self.onCommit = onCommit
        _text = State(initialValue: initialNumber)
    }

    private var normalized: String { ChapterNumber.normalize(text) }

    private var errorText: String? {
        guard !normalized.isEmpty else { return "请填写编号，或点左下角恢复自动编号" }
        guard ChapterNumber.isValid(normalized) else {
            return "只能填数字和大写字母，用点分隔，例如 1.3 / 2.6.A / A1（小写会自动转大写）"
        }
        if let p = parentNumber, !p.isEmpty, !ChapterNumber.conforms(normalized, parent: p) {
            return "子章节编号必须以「\(p).」开头，例如 \(p).1"
        }
        if let owner = takenNumbers[normalized] {
            return "编号 \(normalized) 已被「\(owner)」占用"
        }
        return nil
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("章节编号").font(.headline)
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") {
                    onCommit(normalized)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(errorText != nil)
            }
            .padding(16)

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                Text(chapterTitle)
                    .font(.callout.weight(.medium))
                    .lineLimit(2)

                HStack(spacing: 8) {
                    TextField("例如 1.3 或 2.6.A", text: $text)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 13, weight: .bold, design: .monospaced))
                        .frame(width: 140)
                    if let p = parentNumber, !p.isEmpty {
                        Text("父章节锁定 \(p)，子编号须以 \(p). 开头")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("可填任意编号，如 2 / 3.1 / A / A1")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if let e = errorText {
                    Label(e, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16)

            Divider()

            HStack {
                if !initialNumber.isEmpty {
                    Button("恢复自动编号") {
                        onCommit(nil)
                        dismiss()
                    }
                    .buttonStyle(.link)
                }
                Spacer()
                Text("自动编号 = 同级顺序")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(12)
        }
        .frame(width: 440)
    }
}

