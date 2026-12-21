import SwiftUI
import SwiftData

/// 练习册管理：左边练习册，右边递归章节树，支持增删改与同级排序
struct WorkbookManagerView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @Query(sort: \Workbook.createdAt) private var workbooks: [Workbook]
    @Query(sort: \WorkbookChapter.sortIndex) private var chapters: [WorkbookChapter]
    @Query private var mistakes: [Mistake]

    @State private var selectedWorkbookID: UUID?
    @State private var prompt: PromptTarget?
    @State private var deleteTarget: DeleteTarget?

    /// 待删除的对象（删除前先弹确认，把影响条数算清楚）
    private enum DeleteTarget: Identifiable {
        case workbook(UUID)
        case chapter(UUID)

        var id: String {
            switch self {
            case .workbook(let id): return "wb-\(id)"
            case .chapter(let id): return "ch-\(id)"
            }
        }
    }

    private enum PromptTarget: Identifiable {
        case newWorkbook
        case editWorkbook(UUID)
        case newChapter(workbookID: UUID, parentID: UUID?)
        case renameChapter(UUID)
        case changeNumber(UUID)

        var id: String {
            switch self {
            case .newWorkbook: return "newWorkbook"
            case .editWorkbook(let id): return "editWorkbook-\(id)"
            case .newChapter(let wb, let p): return "newChapter-\(wb)-\(p?.uuidString ?? "root")"
            case .renameChapter(let id): return "renameChapter-\(id)"
            case .changeNumber(let id): return "changeNumber-\(id)"
            }
        }
    }

    private var currentWorkbook: Workbook? {
        workbooks.first { $0.id == selectedWorkbookID }
    }

    private var currentTree: [ChapterNode] {
        guard let id = selectedWorkbookID else { return [] }
        return ChapterTree.tree(for: id, in: chapters)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if workbooks.isEmpty {
                emptyState
            } else {
                HStack(spacing: 0) {
                    workbookList
                    Divider()
                    chapterPane
                }
            }
        }
        .frame(minWidth: 760, minHeight: 540)
        .onAppear {
            if selectedWorkbookID == nil { selectedWorkbookID = workbooks.first?.id }
        }
        .sheet(item: $prompt) { target in
            promptSheet(for: target)
        }
        .alert(deleteAlertTitle,
               isPresented: Binding(get: { deleteTarget != nil },
                                    set: { if !$0 { deleteTarget = nil } })) {
            Button("取消", role: .cancel) { deleteTarget = nil }
            Button("删除", role: .destructive) { performDelete() }
        } message: {
            Text(deleteAlertMessage)
        }
    }

    // MARK: - 头部

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "book.closed")
                .font(.title2).foregroundStyle(.tint)
            Text("练习册").font(.title2.bold())
            Spacer()
            Button {
                prompt = .newWorkbook
            } label: {
                Label("新建练习册", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
        }
        .padding(16)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "book.closed")
                .font(.system(size: 44)).foregroundStyle(.secondary)
            Text("还没有练习册").font(.title3.bold())
            Text("建一本练习册，按目录建章节（1 / 1.2 / 1.2.3 / A / A1），录入错题时直接归类")
                .font(.caption).foregroundStyle(.secondary)
            Button("新建练习册") { prompt = .newWorkbook }
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 左：练习册列表

    private var workbookList: some View {
        List(selection: $selectedWorkbookID) {
            ForEach(workbooks) { wb in
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(wb.name).lineLimit(1)
                            if wb.hasSubject {
                                Text(wb.subject ?? "")
                                    .font(.system(size: 9, weight: .semibold))
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(FolderMeta.color(for: wb.colorName).opacity(0.16))
                                    .foregroundStyle(FolderMeta.color(for: wb.colorName))
                                    .clipShape(Capsule())
                            }
                        }
                        Text("\(chapterCount(of: wb)) 节 · \(mistakeCount(of: wb)) 题")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: wb.icon)
                        .foregroundStyle(FolderMeta.color(for: wb.colorName))
                }
                .tag(wb.id)
                .contextMenu {
                    Button("编辑…") { prompt = .editWorkbook(wb.id) }
                    Button("删除练习册…", role: .destructive) { deleteTarget = .workbook(wb.id) }
                }
            }
        }
        .listStyle(.sidebar)
        .frame(width: 220)
    }

    private func chapterCount(of wb: Workbook) -> Int {
        chapters.filter { $0.workbookID == wb.id }.count
    }

    private func mistakeCount(of wb: Workbook) -> Int {
        let scope = Set(chapters.filter { $0.workbookID == wb.id }.map(\.id))
        return mistakes.filter { $0.belongs(to: scope) }.count
    }

    // MARK: - 右：章节树

    @ViewBuilder
    private var chapterPane: some View {
        if let wb = currentWorkbook {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Text(wb.name).font(.headline)
                    Text("\(chapterCount(of: wb)) 个章节").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        sortByNumber(wb)
                    } label: {
                        Label("按编号重排", systemImage: "arrow.up.arrow.down")
                    }
                    .help("按章节编号（1 < 1.2 < 1.10）重新排列同级顺序")
                    Button {
                        prompt = .newChapter(workbookID: wb.id, parentID: nil)
                    } label: {
                        Label("新建章节", systemImage: "plus")
                    }
                }
                .padding(12)
                Divider()
                if currentTree.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "list.number").font(.system(size: 32)).foregroundStyle(.secondary)
                        Text("还没有章节").foregroundStyle(.secondary)
                        Text("点「新建章节」建第 1 节，之后可以在每节下面加子章节")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        OutlineGroup(currentTree, children: \.children) { node in
                            chapterRow(node)
                        }
                    }
                    .listStyle(.inset)
                }
            }
        } else {
            Text("选一本练习册")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func chapterRow(_ node: ChapterNode) -> some View {
        HStack(spacing: 8) {
            Button {
                prompt = .changeNumber(node.chapter.id)
            } label: {
                HStack(spacing: 3) {
                    Text(node.number)
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                    Image(systemName: "pencil")
                        .font(.system(size: 9, weight: .semibold))
                }
                .foregroundStyle(Color.green)
                .frame(minWidth: 44, alignment: .trailing)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(node.chapter.hasCustomNumber
                  ? "手动编号 \(node.number)：点一下修改，可恢复自动编号"
                  : "自动编号 \(node.number)：点一下手动指定")

            Text(node.chapter.title)
                .lineLimit(1)
            Spacer()
            Button {
                prompt = .newChapter(workbookID: node.chapter.workbookID, parentID: node.chapter.id)
            } label: {
                Image(systemName: "plus.circle")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("在这节下面加子章节")
            Menu {
                Button("重命名") { prompt = .renameChapter(node.chapter.id) }
                Button("改编号…") { prompt = .changeNumber(node.chapter.id) }
                if node.chapter.hasCustomNumber {
                    Button("恢复自动编号") { setNumber(node.chapter, custom: nil) }
                }
                Divider()
                Button("上移") { move(node.chapter, offset: -1) }
                    .disabled(!canMove(node.chapter, offset: -1))
                Button("下移") { move(node.chapter, offset: 1) }
                    .disabled(!canMove(node.chapter, offset: 1))
                Divider()
                Button("删除（含子章节）", role: .destructive) { deleteTarget = .chapter(node.chapter.id) }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 20)
        }
        .padding(.vertical, 2)
    }

    // MARK: - 操作

    private func addChapter(workbookID: UUID, parentID: UUID?, title: String) {
        let idx = ChapterTree.nextSortIndex(workbookID: workbookID, parentID: parentID, in: chapters)
        context.insert(WorkbookChapter(workbookID: workbookID,
                                       parentID: parentID,
                                       title: title,
                                       sortIndex: idx))
        try? context.save()
    }

    /// 设置/清除手动编号，并顺手清掉不再符合父编号的后代手动编号
    private func setNumber(_ c: WorkbookChapter, custom: String?) {
        let trimmed = custom?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        c.customNumber = trimmed.isEmpty ? nil : trimmed

        let entries = ChapterTree.entries(for: c.workbookID, in: chapters)
        let scope = ChapterTree.subtreeIDs(of: c.id, in: chapters)
        for d in chapters where scope.contains(d.id) && d.id != c.id {
            guard let raw = d.customNumber, !raw.isEmpty else { continue }
            let parentNumber = d.parentID.flatMap { pid in
                entries.first { $0.chapter.id == pid }?.number
            }
            if !ChapterNumber.conforms(ChapterNumber.normalize(raw), parent: parentNumber) {
                d.customNumber = nil
            }
        }
        try? context.save()
    }

    /// 按编号把每一层同级章节重排（1 < 1.2 < 1.10）
    private func sortByNumber(_ wb: Workbook) {
        for (c, idx) in ChapterTree.numberSortPlan(for: wb.id, in: chapters) {
            c.sortIndex = idx
        }
        try? context.save()
    }

    private func canMove(_ node: WorkbookChapter, offset: Int) -> Bool {        let sibs = ChapterTree.siblings(of: node, in: chapters)
        guard let i = sibs.firstIndex(where: { $0.id == node.id }) else { return false }
        let t = i + offset
        return t >= 0 && t < sibs.count
    }

    private func move(_ node: WorkbookChapter, offset: Int) {
        let sibs = ChapterTree.siblings(of: node, in: chapters)
        guard let i = sibs.firstIndex(where: { $0.id == node.id }) else { return }
        let t = i + offset
        guard t >= 0 && t < sibs.count else { return }
        let other = sibs[t]
        let a = node.sortIndex
        node.sortIndex = other.sortIndex
        other.sortIndex = a
        try? context.save()
    }

    // MARK: - 删除确认

    private var deleteAlertTitle: String {
        switch deleteTarget {
        case .workbook(let id):
            return "删除练习册「\(workbooks.first { $0.id == id }?.name ?? "")」？"
        case .chapter(let id):
            return "删除章节「\(chapters.first { $0.id == id }?.title ?? "")」？"
        case nil:
            return ""
        }
    }

    private var deleteAlertMessage: String {
        switch deleteTarget {
        case .workbook(let id):
            guard let wb = workbooks.first(where: { $0.id == id }) else { return "" }
            let ids = Set(chapters.filter { $0.workbookID == wb.id }.map(\.id))
            let im = impact(of: ids)
            var text = "整本练习册和它的 \(ids.count) 个章节都会删除。"
            if im.hits > 0 {
                text += "\(im.hits) 道题会从这些章节里移出"
                text += im.orphaned > 0
                    ? "，其中 \(im.orphaned) 道没有别的归属，会变成「未归类」。"
                    : "，它们在别的练习册或章节下的归属保留。"
            } else {
                text += "目前没有题目挂在这些章节下。"
            }
            text += "题目本身、图片和复习记录都不受影响；删除后不可撤销。"
            if WorkbookCatalog.isBuiltIn(wb.name) {
                text += "这是内置练习册，删掉后本机不会自动重建（内置目录仍会随程序分发给别人）。"
            }
            return text

        case .chapter(let id):
            guard let c = chapters.first(where: { $0.id == id }) else { return "" }
            let ids = ChapterTree.subtreeIDs(of: c.id, in: chapters)
            let im = impact(of: ids)
            var text = ids.count > 1
                ? "这一节和它下面的 \(ids.count - 1) 个子章节都会删除。"
                : "这一节没有子章节，会直接删除。"
            if im.hits > 0 {
                text += "\(im.hits) 道题会从这些章节里移出"
                text += im.orphaned > 0
                    ? "，其中 \(im.orphaned) 道没有别的归属，会变成「未归类」。"
                    : "，它们在别的章节下的归属保留。"
            }
            text += "题目本身和复习记录不受影响；删除后不可撤销。"
            return text

        case nil:
            return ""
        }
    }

    /// 被删章节涉及多少题、其中多少题会失去全部归属
    private func impact(of ids: Set<UUID>) -> (hits: Int, orphaned: Int) {
        var hits = 0
        var orphaned = 0
        for m in mistakes where !m.chapterIDSet.isDisjoint(with: ids) {
            hits += 1
            if m.chapterIDList.allSatisfy({ ids.contains($0) }) { orphaned += 1 }
        }
        return (hits, orphaned)
    }

    private func performDelete() {
        guard let target = deleteTarget else { return }
        deleteTarget = nil
        switch target {
        case .workbook(let id):
            if let wb = workbooks.first(where: { $0.id == id }) { deleteWorkbook(wb) }
        case .chapter(let id):
            if let c = chapters.first(where: { $0.id == id }) { deleteChapter(c) }
        }
    }

    private func deleteChapter(_ node: WorkbookChapter) {
        let ids = ChapterTree.subtreeIDs(of: node.id, in: chapters)
        detachChapters(ids)
        for c in chapters where ids.contains(c.id) {
            context.delete(c)
        }
        try? context.save()
    }

    private func deleteWorkbook(_ wb: Workbook) {
        // 内置册：记一笔，以后初始化不再种回来（内置目录本身仍随包分发）
        WorkbookCatalog.markRemoved(wb.name)
        let ids = Set(chapters.filter { $0.workbookID == wb.id }.map(\.id))
        detachChapters(ids)
        for c in chapters where c.workbookID == wb.id {
            context.delete(c)
        }
        context.delete(wb)
        if selectedWorkbookID == wb.id { selectedWorkbookID = nil }
        try? context.save()
    }

    /// 把一批章节从每道题的归属里摘掉（一道题可能同时挂在别的章节下，不能整体清空）
    private func detachChapters(_ ids: Set<UUID>) {
        for m in mistakes {
            m.detachChapters(ids)
        }
    }

    // MARK: - 输入弹窗

    @ViewBuilder
    private func promptSheet(for target: PromptTarget) -> some View {
        switch target {
        case .newWorkbook:
            WorkbookEditorSheet(workbook: nil)
        case .editWorkbook(let id):
            if let wb = workbooks.first(where: { $0.id == id }) {
                WorkbookEditorSheet(workbook: wb)
            }
        case .newChapter(let wbID, let parentID):
            TextPromptSheet(title: parentID == nil ? "新建顶层章节" : "新建子章节",
                            prompt: "章节名称，例如：匀变速直线运动",
                            confirmLabel: "创建") { name in
                addChapter(workbookID: wbID, parentID: parentID, title: name)
            }
        case .renameChapter(let id):
            if let c = chapters.first(where: { $0.id == id }) {
                TextPromptSheet(title: "重命名章节",
                                prompt: "章节名称",
                                initialText: c.title) { name in
                    c.title = name
                    try? context.save()
                }
            }
        case .changeNumber(let id):
            if let c = chapters.first(where: { $0.id == id }) {
                numberSheet(for: c)
            }
        }
    }

    /// 编号编辑弹窗（普通函数返回具体类型，避免 ViewBuilder 里出现 for 循环）
    private func numberSheet(for c: WorkbookChapter) -> ChapterNumberSheet {
        let entries = ChapterTree.entries(for: c.workbookID, in: chapters)
        let current = entries.first { $0.chapter.id == c.id }?.number ?? ""
        let parentNumber = c.parentID.flatMap { pid in
            entries.first { $0.chapter.id == pid }?.number
        }
        var taken: [String: String] = [:]
        for e in entries where e.chapter.id != c.id {
            taken[e.number] = e.chapter.title
        }

        return ChapterNumberSheet(chapterTitle: c.title,
                           parentNumber: parentNumber,
                           initialNumber: current,
                           takenNumbers: taken) { newNumber in
            setNumber(c, custom: newNumber)
        }
    }
}
