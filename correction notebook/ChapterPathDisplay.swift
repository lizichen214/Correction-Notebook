import SwiftUI
import AppKit

// MARK: - 标签

/// 主页列表行里的一个章节标签
struct ChapterTag: Identifiable, Hashable {
    let id: UUID
    /// 短标签（编号，如「2.6.1」；无编号时用标题前几个字）
    let text: String
    /// 悬停提示用的完整路径
    let full: String
}

/// 自动换行的标签容器（Layout 实现，避免横向溢出被截断）
struct FlowLayout: Layout {
    var spacing: CGFloat = 4
    var lineSpacing: CGFloat = 3

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        var widest: CGFloat = 0

        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                widest = max(widest, x - spacing)
                x = 0
                y += lineHeight + lineSpacing
                lineHeight = 0
            }
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        widest = max(widest, x - spacing)
        return CGSize(width: min(widest, maxWidth), height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        var x = bounds.minX
        var y = bounds.minY
        var lineHeight: CGFloat = 0

        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += lineHeight + lineSpacing
                lineHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}

/// 一条题目行上的全部章节标签（不折叠成「+N」）
struct ChapterTagFlow: View {
    let tags: [ChapterTag]

    var body: some View {
        FlowLayout(spacing: 4, lineSpacing: 3) {
            ForEach(tags) { tag in
                HStack(spacing: 3) {
                    Image(systemName: "book.closed")
                        .font(.system(size: 8, weight: .semibold))
                    Text(tag.text)
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(Color.teal.opacity(0.12))
                .foregroundStyle(Color.teal)
                .clipShape(Capsule())
                .help(tag.full.isEmpty ? "练习册章节" : "练习册章节：\(tag.full)")
            }
        }
    }
}

// MARK: - 路径树

/// 章节路径树上的一行
struct ChapterPathRow: Identifiable {
    let id: UUID
    /// 册行：册名；章节行：编号（无编号时为空）
    let number: String
    let title: String
    let isBookRow: Bool
    /// 是否是这道题真正挂着的章节（祖先不算）
    let isTarget: Bool
    let depth: Int
    /// 每一位祖先后面是否还有同层节点（决定竖线要不要往下延长）
    let continuations: [Bool]
    let isLast: Bool
    let tint: Color?
    let icon: String?
}

/// 把若干章节 id 展开成「册 → … → 目标章节」的祖先链森林：
/// 只保留祖先与目标本身，同级里无关的兄弟节点一律不出现。
enum ChapterPathBuilder {

    static func rows(for ids: [UUID],
                     chapters: [WorkbookChapter],
                     workbooks: [Workbook]) -> [ChapterPathRow] {
        guard !ids.isEmpty else { return [] }
        let byID = Dictionary(chapters.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        // 1. 目标 + 全部祖先
        var included = Set<UUID>()
        for id in ids {
            var cursor: UUID? = id
            var hops = 0
            while let cid = cursor, let chapter = byID[cid], hops < 16 {
                included.insert(cid)
                cursor = chapter.parentID
                hops += 1
            }
        }
        guard !included.isEmpty else { return [] }

        // 2. 只统计被包含的父子关系
        var childrenOf: [UUID: [UUID]] = [:]
        var roots: [UUID] = []
        for chapter in chapters where included.contains(chapter.id) {
            if let parent = chapter.parentID, included.contains(parent) {
                childrenOf[parent, default: []].append(chapter.id)
            } else {
                roots.append(chapter.id)
            }
        }

        // 3. 根节点按册分组
        var rootsByBook: [UUID: [UUID]] = [:]
        for root in roots {
            guard let chapter = byID[root] else { continue }
            rootsByBook[chapter.workbookID, default: []].append(root)
        }

        let orderedBookIDs: [UUID] = {
            var result = workbooks.map(\.id).filter { rootsByBook[$0] != nil }
            for id in rootsByBook.keys where !result.contains(id) {
                result.append(id)
            }
            return result
        }()

        var result: [ChapterPathRow] = []
        let targets = Set(ids)

        func walk(_ cid: UUID, depth: Int, continuations: [Bool], isLast: Bool) {
            guard let chapter = byID[cid] else { return }
            let number = ChapterTree.number(of: cid, in: chapters) ?? ""
            result.append(ChapterPathRow(id: cid,
                                         number: number,
                                         title: chapter.title,
                                         isBookRow: false,
                                         isTarget: targets.contains(cid),
                                         depth: depth,
                                         continuations: continuations,
                                         isLast: isLast,
                                         tint: nil,
                                         icon: nil))
            let kids = childrenOf[cid] ?? []
            for (index, kid) in kids.enumerated() {
                walk(kid, depth: depth + 1,
                     continuations: continuations + [!isLast],
                     isLast: index == kids.count - 1)
            }
        }

        for (bookIndex, bookID) in orderedBookIDs.enumerated() {
            let book = workbooks.first { $0.id == bookID }
            let isLastBook = bookIndex == orderedBookIDs.count - 1
            result.append(ChapterPathRow(id: bookID,
                                         number: "",
                                         title: book?.name ?? "（已删除的练习册）",
                                         isBookRow: true,
                                         isTarget: false,
                                         depth: 0,
                                         continuations: [],
                                         isLast: isLastBook,
                                         tint: book.map { FolderMeta.color(for: $0.colorName) } ?? .gray,
                                         icon: book?.icon ?? "book.closed"))
            let bookRoots = rootsByBook[bookID] ?? []
            for (index, root) in bookRoots.enumerated() {
                walk(root, depth: 1,
                     continuations: [!isLastBook],
                     isLast: index == bookRoots.count - 1)
            }
        }
        return result
    }
}

/// 章节路径树：祖先全部展开、无关兄弟不显示；可点击跳转到对应章节
struct ChapterPathTree: View {
    enum Style {
        case interactive
        case print
    }

    let rows: [ChapterPathRow]
    var style: Style = .interactive
    /// 为空则只展示、不可跳转（导出 PDF 用）
    var onJump: ((UUID) -> Void)? = nil

    private var rowHeight: CGFloat { style == .print ? 14 : 22 }
    private var indent: CGFloat { style == .print ? 9 : 15 }
    private var lineWidth: CGFloat { style == .print ? 0.5 : 1 }

    private var guideColor: Color {
        style == .print ? Color.black.opacity(0.22) : Color.secondary.opacity(0.35)
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            connectors
                .allowsHitTesting(false)

            VStack(alignment: .leading, spacing: 0) {
                ForEach(rows) { row in
                    ChapterPathRowView(row: row,
                                       style: style,
                                       indent: indent,
                                       onJump: onJump)
                        .frame(height: rowHeight)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 连接线：父级竖线 + 指向本行的肘线
    private var connectors: some View {
        Canvas { context, _ in
            for (index, row) in rows.enumerated() {
                guard row.depth > 0 else { continue }
                let midY = CGFloat(index) * rowHeight + rowHeight / 2

                for level in 0..<row.depth {
                    let x = CGFloat(level) * indent + indent / 2 + 3
                    let continues = level < row.continuations.count ? row.continuations[level] : false
                    var path = Path()
                    if level == row.depth - 1 {
                        path.move(to: CGPoint(x: x, y: midY - rowHeight / 2))
                        path.addLine(to: CGPoint(x: x, y: midY))
                    } else if continues {
                        path.move(to: CGPoint(x: x, y: midY - rowHeight / 2))
                        path.addLine(to: CGPoint(x: x, y: midY + rowHeight / 2))
                    } else {
                        continue
                    }
                    context.stroke(path, with: .color(guideColor), lineWidth: lineWidth)
                }

                let elbowX = CGFloat(row.depth - 1) * indent + indent / 2 + 3
                var elbow = Path()
                elbow.move(to: CGPoint(x: elbowX, y: midY))
                elbow.addLine(to: CGPoint(x: CGFloat(row.depth) * indent + 2, y: midY))
                context.stroke(elbow, with: .color(guideColor), lineWidth: lineWidth)
            }
        }
    }
}

private struct ChapterPathRowView: View {
    let row: ChapterPathRow
    let style: ChapterPathTree.Style
    let indent: CGFloat
    var onJump: ((UUID) -> Void)?

    @State private var hovering = false

    private var canJump: Bool { onJump != nil && !row.isBookRow }

    private var fontSize: CGFloat { style == .print ? 8.5 : 12 }
    private var numberFontSize: CGFloat { style == .print ? 7.5 : 9.5 }

    var body: some View {
        HStack(spacing: 5) {
            if row.isBookRow {
                Image(systemName: row.icon ?? "book.closed")
                    .font(.system(size: style == .print ? 8 : 10))
                    .foregroundStyle(row.tint ?? .secondary)
                Text(row.title)
                    .font(.system(size: style == .print ? 8.5 : 11.5, weight: .semibold))
                    .foregroundStyle(row.tint ?? .secondary)
                    .lineLimit(1)
            } else {
                if !row.number.isEmpty {
                    Text(row.number)
                        .font(.system(size: numberFontSize, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .padding(.horizontal, style == .print ? 3 : 4)
                        .padding(.vertical, style == .print ? 0 : 1)
                        .background(numberBackground)
                        .foregroundStyle(numberForeground)
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                }
                Text(row.title)
                    .font(.system(size: fontSize, weight: row.isTarget ? .medium : .regular))
                    .foregroundStyle(titleColor)
                    .lineLimit(1)
                if row.isTarget && !row.isBookRow {
                    Circle()
                        .fill(Color.teal)
                        .frame(width: style == .print ? 3 : 4, height: style == .print ? 3 : 4)
                }
            }

            Spacer(minLength: 0)

            if canJump && hovering {
                Image(systemName: "arrow.up.forward.square")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .help("跳到这个章节")
            }
        }
        .padding(.leading, CGFloat(row.depth) * indent + (row.depth == 0 ? 2 : 8))
        .padding(.trailing, 4)
        .background(background)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .contentShape(Rectangle())
        .onHover { inside in
            guard canJump else { return }
            hovering = inside
        }
        .onTapGesture {
            guard canJump, let onJump else { return }
            onJump(row.id)
        }
    }

    private var titleColor: Color {
        if style == .print {
            return row.isTarget ? Color.black : Color.black.opacity(0.62)
        }
        return row.isTarget ? .primary : .secondary
    }

    private var numberBackground: Color {
        if style == .print { return Color.black.opacity(0.06) }
        return row.isTarget ? Color.teal.opacity(0.18) : Color.secondary.opacity(0.12)
    }

    private var numberForeground: Color {
        if style == .print { return Color.black.opacity(0.75) }
        return row.isTarget ? Color.teal : .secondary
    }

    @ViewBuilder
    private var background: some View {
        if hovering && canJump {
            (style == .print ? Color.clear : Color.accentColor.opacity(0.08))
        } else {
            Color.clear
        }
    }
}

// MARK: - 导出用章节索引

/// PDF 渲染发生在 ImageRenderer 里，拿不到 SwiftUI 环境，
/// 所以导出前把章节与练习册快照放到这里，ExportCardView 直接读。
enum ExportChapterIndex {
    static var chapters: [WorkbookChapter] = []
    static var workbooks: [Workbook] = []

    static func update(chapters: [WorkbookChapter], workbooks: [Workbook]) {
        self.chapters = chapters
        self.workbooks = workbooks
    }

    static func rows(for mistake: Mistake) -> [ChapterPathRow] {
        let ids = mistake.chapterIDList
        guard !ids.isEmpty else { return [] }
        return ChapterPathBuilder.rows(for: ids, chapters: chapters, workbooks: workbooks)
    }
}
