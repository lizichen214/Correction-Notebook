import Foundation
import AppKit
import SwiftUI

// MARK: - 章节相似度

/// 按题目文字找相似章节：中文没有空格，用「相邻两字」的二元组重合度（Dice 系数）算分。
/// 纯本地、无词典，够用且快——几百个章节算一遍是微秒级。
enum ChapterFinder {

    /// 去掉标点/数字/编号，只留汉字和字母
    private static func cleaned(_ text: String) -> String {
        text.filter { ch in
            guard ch.isLetter else { return false }
            // 去掉全角/半角标点之外，`isLetter` 已排除数字
            return true
        }
    }

    private static func bigrams(_ text: String) -> Set<String> {
        let chars = Array(cleaned(text).lowercased())
        guard chars.count >= 2 else { return [] }
        var set: Set<String> = []
        for i in 0..<(chars.count - 1) {
            set.insert(String(chars[i...i + 1]))
        }
        return set
    }

    /// 0…1：两个文本的相邻字重合度
    static func score(query: String, title: String) -> Double {
        let q = bigrams(query)
        let t = bigrams(title)
        guard !q.isEmpty, !t.isEmpty else { return 0 }
        // 题目里原样出现了整个章节名 → 直接给满分
        let plainTitle = cleaned(title)
        if plainTitle.count >= 3, cleaned(query).contains(plainTitle) { return 1 }
        let inter = q.intersection(t).count
        guard inter > 0 else { return 0 }
        return 2.0 * Double(inter) / Double(q.count + t.count)
    }

    /// 推荐章节：按分数排序，去掉太低的和几乎无重合的
    /// - priorityBookIDs：同学科练习册，命中时加权靠前
    static func recommend(query: String,
                          chapters: [WorkbookChapter],
                          priorityBookIDs: Set<UUID> = [],
                          limit: Int = 6,
                          minimum: Double = 0.12) -> [(id: UUID, score: Double)] {
        guard cleaned(query).count >= 2 else { return [] }
        var scored: [(UUID, Double)] = []
        for c in chapters {
            let base = score(query: query, title: c.title)
            guard base >= minimum else { continue }
            let adjusted = min(1.0, priorityBookIDs.contains(c.workbookID) ? base * 1.3 : base)
            scored.append((c.id, adjusted))
        }
        scored.sort { $0.1 > $1.1 }
        return scored.prefix(limit).map { (id: $0.0, score: $0.1) }
    }
}

// MARK: - 章节多选（错题编辑器用）

/// 按练习册分组的章节树，支持：
/// - 三级/四级折叠（册 → 章 → 大节 → 小节）
/// - 搜索框按标题过滤（连同册名、章名一起匹配）
/// - 依据题目文字自动推荐相似章节（置顶）
struct ChapterMultiPicker: View {
    let workbooks: [Workbook]
    let chapters: [WorkbookChapter]
    @Binding var selection: Set<UUID>
    /// 题目文字（简述 + 错因 + 答案），用来推荐章节
    var query: String = ""
    /// 当前题目的学科：只允许归入「不限学科」或同学科的练习册
    var subject: String = ""

    @State private var search = ""
    @State private var collapsed: Set<UUID> = []
    @State private var didInitCollapse = false

    /// 适用于当前学科题的练习册（同学科 or 未绑定学科）
    private var allowedBooks: [Workbook] {
        workbooks.filter { $0.accepts(subjectName: subject) }
    }

    /// 章节 id → 展示用「编号 标题」
    private var entries: [UUID: ChapterNode] {
        var map: [UUID: ChapterNode] = [:]
        for wb in allowedBooks {
            for node in ChapterTree.entries(for: wb.id, in: chapters) {
                map[node.chapter.id] = node
            }
        }
        return map
    }

    private var recommendations: [(id: UUID, score: Double)] {
        let allowedIDs = Set(allowedBooks.map(\.id))
        let pool = chapters.filter { allowedIDs.contains($0.workbookID) }
        let priority = Set(allowedBooks.filter { $0.subject == subject }.map(\.id))
        return ChapterFinder.recommend(query: query,
                                       chapters: pool,
                                       priorityBookIDs: priority,
                                       limit: 6,
                                       minimum: 0.12)
    }

    var body: some View {
        Group {
            searchField

            if !search.isEmpty {
                searchResults
            } else if allowedBooks.isEmpty {
                Text("没有可归入的练习册：当前学科（\(subject)）没有绑定该学科的练习册。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    if !recommendations.isEmpty {
                        recommendationBlock
                        Divider()
                    }
                    ForEach(allowedBooks) { wb in
                        workbookBlock(wb)
                    }
                }
            }
        }
        .onAppear { collapseAllOnce() }
    }

    // MARK: 搜索

    /// 用 AppKit 的 NSSearchField，而不是 SwiftUI 的 TextField：
    /// 在 macOS 的 Form 行里，SwiftUI 输入框会被行本身的点击处理抢走焦点（表现为「点都点不了」），
    /// 而 NSSearchField 是真正的 NSView，自己处理鼠标与键盘，不经过 SwiftUI 命中测试。
    private var searchField: some View {
        MacSearchField(text: $search,
                       placeholder: "搜编号或名字：2.6 / 函数 / 电场 / 必修二")
            .frame(height: 22)
    }

    private var searchResults: some View {
        let hits = searchHits
        let shown = hits.prefix(60)
        return VStack(alignment: .leading, spacing: 3) {
            if hits.isEmpty {
                Text(emptySearchHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text(hits.count > shown.count
                     ? "匹配 \(hits.count) 节，先显示前 \(shown.count) 节（再输几个字缩小范围）"
                     : "匹配 \(hits.count) 节")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                ForEach(shown, id: \.chapter.id) { node in
                    chapterRow(node, showPath: true)
                }
            }
        }
    }

    private var emptySearchHint: String {
        if allowedBooks.isEmpty {
            return "当前没有可归入的练习册（学科「\(subject)」），所以搜不到东西。"
        }
        return "在 \(allowedBooks.count) 本练习册、\(chapters.count) 节里没找到「\(search)」。可以搜编号（2.6）、章节名（函数）、册名（必修二），多个词用空格分开。"
    }

    /// 搜索索引：编号 + 标题 + 册名 + 各级父章节标题
    /// （标题存的是裸名，编号只在渲染时拼接，所以必须把 numberedTitle 也算进来，否则搜「2.6」永远搜不到）
    private var searchHits: [ChapterNode] {
        let keys = search
            .split(whereSeparator: { $0 == " " || $0 == "　" })
            .map { normalizeForSearch(String($0)) }
            .filter { !$0.isEmpty }
        guard !keys.isEmpty else { return [] }

        var byID: [UUID: WorkbookChapter] = [:]
        for c in chapters { byID[c.id] = c }

        var hits: [ChapterNode] = []
        for wb in allowedBooks {
            let bookName = normalizeForSearch(wb.name)
            for node in ChapterTree.entries(for: wb.id, in: chapters) {
                var parts = [normalizeForSearch(node.numberedTitle), bookName]
                var parentID = node.chapter.parentID
                var hops = 0
                while let pid = parentID, let parent = byID[pid], hops < 8 {
                    parts.append(normalizeForSearch(parent.title))
                    parentID = parent.parentID
                    hops += 1
                }
                let haystack = parts.joined(separator: " ")
                if keys.allSatisfy({ haystack.contains($0) }) {
                    hits.append(node)
                }
            }
        }
        return hits
    }

    private func normalizeForSearch(_ text: String) -> String {
        text.lowercased().filter { !$0.isWhitespace }
    }

    // MARK: 推荐

    private var recommendationBlock: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                Text("按题目内容推荐")
                    .font(.caption2.bold())
                    .foregroundStyle(.orange)
                Spacer()
                Button("全部收起") { collapsed.formUnion(bookVolumeIDs) }
                    .buttonStyle(.link)
                    .font(.caption2)
            }
            ForEach(recommendations, id: \.id) { rec in
                if let node = entries[rec.id] {
                    HStack(spacing: 6) {
                        checkBox(node.chapter.id)
                        Text(node.numberedTitle)
                            .font(.system(size: 12))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text("\(Int(rec.score * 100))%")
                            .font(.system(size: 9, weight: .semibold, design: .rounded))
                            .foregroundStyle(.orange)
                    }
                    .padding(.leading, 2)
                    .contentShape(Rectangle())
                    .onTapGesture { toggle(node.chapter.id) }
                }
            }
        }
        .padding(8)
        .background(Color.orange.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    // MARK: 树

    @ViewBuilder
    private func workbookBlock(_ wb: Workbook) -> some View {
        let all = ChapterTree.entries(for: wb.id, in: chapters)
        if !all.isEmpty {
            let parentIDs = Set(chapters.filter { $0.workbookID == wb.id }.compactMap(\.parentID))
            let chosen = all.filter { selection.contains($0.chapter.id) }.count
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Image(systemName: wb.icon)
                        .foregroundStyle(FolderMeta.color(for: wb.colorName))
                    Text(wb.name)
                        .font(.caption.bold())
                    if wb.hasSubject {
                        Text(wb.subject ?? "")
                            .font(.system(size: 9, weight: .semibold))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(FolderMeta.color(for: wb.colorName).opacity(0.16))
                            .foregroundStyle(FolderMeta.color(for: wb.colorName))
                            .clipShape(Capsule())
                    }
                    Spacer()
                    Text("\(chosen)/\(all.count)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Button(chosen == all.count ? "全不选" : "全选") {
                        setAll(all, selected: chosen != all.count)
                    }
                    .buttonStyle(.link)
                    .font(.caption2)
                }
                ForEach(ChapterTree.visibleEntries(for: wb.id, in: chapters, collapsed: collapsed)) { node in
                    nodeRow(node, hasKids: parentIDs.contains(node.chapter.id))
                }
            }
        }
    }

    /// 单个节点（用扁平列表渲染，箭头只改折叠集合，避免递归视图）
    private func nodeRow(_ node: ChapterNode, hasKids: Bool) -> some View {
        let on = selection.contains(node.chapter.id)
        let expanded = !collapsed.contains(node.chapter.id)
        return HStack(spacing: 5) {
            if hasKids {
                Button {
                    if expanded { collapsed.insert(node.chapter.id) }
                    else { collapsed.remove(node.chapter.id) }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .foregroundStyle(.secondary)
                        .frame(width: 10, height: 12)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Color.clear.frame(width: 10, height: 12)
            }
            checkBox(node.chapter.id)
            Text(node.numberedTitle)
                .font(.system(size: 12, weight: hasKids ? .semibold : .regular))
                .foregroundStyle(on ? Color.accentColor : Color.primary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.leading, CGFloat(node.depth) * 14)
        .contentShape(Rectangle())
        .onTapGesture { toggle(node.chapter.id) }
    }

    private func chapterRow(_ node: ChapterNode, showPath: Bool) -> some View {
        let on = selection.contains(node.chapter.id)
        return HStack(spacing: 6) {
            checkBox(node.chapter.id)
            Text(node.numberedTitle)
                .font(.system(size: 12))
                .foregroundStyle(on ? Color.accentColor : Color.primary)
                .lineLimit(1)
            if showPath, let wbName = workbookName(of: node.chapter) {
                Text(wbName)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .onTapGesture { toggle(node.chapter.id) }
    }

    private func checkBox(_ id: UUID) -> some View {
        Image(systemName: selection.contains(id) ? "checkmark.square.fill" : "square")
            .font(.system(size: 12))
            .foregroundStyle(selection.contains(id) ? Color.accentColor : Color.secondary)
    }

    // MARK: 工具

    private func workbookName(of chapter: WorkbookChapter) -> String? {
        workbooks.first { $0.id == chapter.workbookID }?.name
    }

    private func setAll(_ nodes: [ChapterNode], selected: Bool) {
        for node in nodes {
            if selected { selection.insert(node.chapter.id) }
            else { selection.remove(node.chapter.id) }
        }
    }

    private func toggle(_ id: UUID) {
        if selection.contains(id) { selection.remove(id) }
        else { selection.insert(id) }
    }

    private var bookVolumeIDs: Set<UUID> {
        let ids = Set(allowedBooks.map(\.id))
        return Set(chapters.filter { $0.parentID == nil && ids.contains($0.workbookID) }.map(\.id))
    }

    /// 章节一多（数学 B 版近 200 个节点），首次打开先收起所有册级
    private func collapseAllOnce() {
        guard !didInitCollapse else { return }
        let volumes = bookVolumeIDs
        guard !volumes.isEmpty else { return }
        didInitCollapse = true
        collapsed.formUnion(volumes)
    }
}

// MARK: - AppKit 搜索框

/// SwiftUI 的 TextField 放在 Form 行里会被行的点击处理抢走焦点。
/// NSSearchField 是真正的 AppKit 控件，自带放大镜与清除按钮、Esc 清空，点击与输入都不经过 SwiftUI 命中测试。
struct MacSearchField: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String = ""

    func makeNSView(context: Context) -> NSSearchField {
        let field = NSSearchField(string: text)
        field.placeholderString = placeholder
        field.controlSize = .small
        field.font = .systemFont(ofSize: 12)
        field.focusRingType = .default
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: NSSearchField, context: Context) {
        if field.stringValue != text {
            field.stringValue = text
        }
        field.placeholderString = placeholder
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    final class Coordinator: NSObject, NSSearchFieldDelegate {
        private let text: Binding<String>

        init(text: Binding<String>) {
            self.text = text
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSSearchField else { return }
            if text.wrappedValue != field.stringValue {
                text.wrappedValue = field.stringValue
            }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if selector == #selector(NSResponder.cancelOperation(_:)) {
                control.stringValue = ""
                text.wrappedValue = ""
                return true
            }
            return false
        }
    }
}
