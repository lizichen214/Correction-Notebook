import SwiftUI
import SwiftData
import Charts
import Combine

/// 侧边栏筛选状态
enum MistakeFilter: Hashable {
    case all
    case mastered
    case subject(String)
    case folder(UUID)
    case difficulty(Difficulty)
    case workbook(UUID)
    case chapter(UUID)
}

struct ContentView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Mistake.createdAt, order: .reverse) private var mistakes: [Mistake]
    @Query(sort: \Folder.createdAt) private var folders: [Folder]
    @Query(sort: \Workbook.createdAt) private var workbooks: [Workbook]
    @Query(sort: \WorkbookChapter.sortIndex) private var chapters: [WorkbookChapter]
    @ObservedObject private var clock = TestClock.shared

    @State private var filter: MistakeFilter? = .all
    @State private var searchText = ""
    @State private var selection: Set<UUID> = []
    @State private var editingMistake: Mistake?
    @State private var openedMistake: Mistake?
    @State private var showingNew = false
    /// 「AI 错题」入口：只有图片上传框
    @State private var showingAIMistake = false
    /// AI 错题保存后 → 等 sheet 收起自动打开详情（直接看 AI 答案 / 追问）
    @State private var pendingOpenAfterNew: Mistake?
    @State private var showingPapers = false
    @State private var similarMistake: Mistake?
    @State private var showingExport = false
    @State private var showingDeleteConfirm = false
    @State private var showingReview = false
    @State private var showingCrash = false
    @State private var showingFolders = false
    @State private var showingWorkbooks = false
    @State private var showingAutoFolders = false
    @State private var showingAISettings = false
    @State private var ignoredRevision = 0
    /// 侧边栏练习册里被折叠的章节（只存内存，重启后恢复全展开）
    @State private var collapsedChapters: Set<UUID> = []
    /// 内置教材体系只自动收起一次册级节点，之后尊重用户操作
    @State private var didInitVolumeCollapse = false

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            detail
        }
        .navigationSplitViewStyle(.balanced)
        .onAppear {
            migrateLegacySourceType()
            WorkbookCatalog.seedIfNeeded(context: context)
            collapseCatalogVolumesIfNeeded()
        }
        .onReceive(NotificationCenter.default.publisher(for: .mistakeDidSave)) { _ in
            scheduleAutoFolderPrompt()
        }
        .onChange(of: chapters.count) { _, _ in
            collapseCatalogVolumesIfNeeded()
        }
        .sheet(item: $editingMistake) { m in
            MistakeEditorView(mistake: m)
        }
        .sheet(item: $openedMistake) { m in
            MistakeDetailView(list: detailList(containing: m), start: m) { cid in
                jumpToChapter(cid)
            }
        }
        .sheet(isPresented: $showingNew, onDismiss: { openPendingAfterNew() }) {
            MistakeEditorView(mistake: nil) { m in pendingOpenAfterNew = m }
        }
        .sheet(isPresented: $showingAIMistake, onDismiss: { openPendingAfterNew() }) {
            AIMistakeView { m in
                pendingOpenAfterNew = m
            }
        }
        .sheet(item: $similarMistake) { m in
            SimilarQuestionView(source: m)
        }
        .sheet(isPresented: $showingPapers) {
            PaperGradingView()
        }
        .sheet(isPresented: $showingExport) {
            ExportView(mistakes: exportCandidates)
        }
        .sheet(isPresented: $showingReview) {
            ReviewSystemView(mistakes: mistakes) { cid in
                showingReview = false
                jumpToChapter(cid)
            }
        }
        .sheet(isPresented: $showingCrash) {
            ReviewSystemView(mistakes: mistakes, initialTab: .crash) { cid in
                showingCrash = false
                jumpToChapter(cid)
            }
        }
        .sheet(isPresented: $showingAISettings) {
            AISettingsSheet()
        }
        .sheet(isPresented: $showingFolders) {
            FolderManagerView()
        }
        .sheet(isPresented: $showingWorkbooks) {
            WorkbookManagerView()
        }
        .sheet(isPresented: $showingAutoFolders) {
            AutoFolderSheet(suggestions: autoSuggestions)
                .onDisappear { ignoredRevision += 1 }
        }
        .alert("删除 \(selection.count) 道错题？", isPresented: $showingDeleteConfirm) {
            Button("删除", role: .destructive) { performDelete() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("删除后无法恢复，题目图片也会一并删除。")
        }
    }

    // MARK: - 派生状态

    private var selectedSubject: String? {
        if let f = filter, case .subject(let s) = f { return s }
        return nil
    }

    private var selectedFolderID: UUID? {
        if let f = filter, case .folder(let id) = f { return id }
        return nil
    }

    private var selectedDifficulty: Difficulty? {
        if let f = filter, case .difficulty(let d) = f { return d }
        return nil
    }

    private var selectedWorkbookID: UUID? {
        if let f = filter, case .workbook(let id) = f { return id }
        return nil
    }

    private var selectedChapterID: UUID? {
        if let f = filter, case .chapter(let id) = f { return id }
        return nil
    }

    /// 章节的「1.2.3 标题」（找不到返回 nil）
    private func chapterNumberedTitle(_ cid: UUID) -> String? {
        guard let c = chapters.first(where: { $0.id == cid }) else { return nil }
        return ChapterTree.entries(for: c.workbookID, in: chapters)
            .first { $0.chapter.id == cid }?
            .numberedTitle
    }

    /// 一次算出所有章节的「编号 标题」（按册各遍历一次，避免搜索时逐节重算）
    private func numberedTitlesMap() -> [UUID: String] {
        var map: [UUID: String] = [:]
        var visited = Set<UUID>()
        for c in chapters where !visited.contains(c.workbookID) {
            visited.insert(c.workbookID)
            for node in ChapterTree.entries(for: c.workbookID, in: chapters) {
                map[node.chapter.id] = node.numberedTitle
            }
        }
        return map
    }

    /// 列表行上的章节短标签：第一节的编号，多归属时附「+N」
    /// 这道题的全部章节标签（不折叠成「+N」）
    private func chapterTags(for m: Mistake) -> [ChapterTag] {
        let numbers = numberedTitlesMap()
        let bookNames = Dictionary(workbooks.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        return m.chapterIDList.compactMap { cid in
            guard let numbered = numbers[cid] else { return nil }
            let number = numbered.split(separator: " ").first.map(String.init) ?? numbered
            let book = chapters.first { $0.id == cid }.flatMap { bookNames[$0.workbookID] }
            let full = book.map { "\($0) · \(numbered)" } ?? numbered
            return ChapterTag(id: cid, text: number, full: full)
        }
    }

    /// 从任意地方跳到某个章节：关详情、展开祖先、切筛选
    private func jumpToChapter(_ cid: UUID) {
        openedMistake = nil
        searchText = ""
        var cursor = chapters.first { $0.id == cid }?.parentID
        var hops = 0
        while let parent = cursor, hops < 16 {
            collapsedChapters.remove(parent)
            cursor = chapters.first { $0.id == parent }?.parentID
            hops += 1
        }
        filter = .chapter(cid)
    }

    private func workbookMistakeCount(_ wid: UUID) -> Int {
        let scope = Set(chapters.filter { $0.workbookID == wid }.map(\.id))
        guard !scope.isEmpty else { return 0 }
        return mistakes.filter { $0.belongs(to: scope) }.count
    }

    private func chapterMistakeCount(_ cid: UUID) -> Int {
        let scope = ChapterTree.subtreeIDs(of: cid, in: chapters)
        return mistakes.filter { $0.belongs(to: scope) }.count
    }

    // MARK: - 练习册侧边栏折叠

    private func chapterHasChildren(_ id: UUID) -> Bool {
        chapters.contains { $0.parentID == id }
    }

    /// 折叠后仍应显示的章节：跳过「祖先被折叠」的整棵子树
    private func visibleChapterEntries(for workbookID: UUID) -> [ChapterNode] {
        ChapterTree.visibleEntries(for: workbookID, in: chapters, collapsed: collapsedChapters)
    }

    private func toggleChapterCollapse(_ id: UUID) {
        if collapsedChapters.contains(id) {
            collapsedChapters.remove(id)
        } else {
            collapsedChapters.insert(id)
        }
    }

    /// 教材体系一建就是几百个节点，首次加载把「册」先收起来（书 → 册 → 章 → 节）
    private func collapseCatalogVolumesIfNeeded() {
        guard !didInitVolumeCollapse else { return }
        let volumes = chapters.filter { $0.parentID == nil && $0.title.hasSuffix("册") }
        guard !volumes.isEmpty else { return }   // @Query 还没回来，等下次
        didInitVolumeCollapse = true
        collapsedChapters.formUnion(volumes.map(\.id))
    }

    /// 单行章节：有子章节时前面带箭头；没有子章节留等宽空位，保证标题对齐
    @ViewBuilder
    private func chapterSidebarRow(_ node: ChapterNode) -> some View {
        let hasChildren = chapterHasChildren(node.chapter.id)
        let isCollapsed = collapsedChapters.contains(node.chapter.id)
        HStack(spacing: 4) {
            Group {
                if hasChildren {
                    Button {
                        toggleChapterCollapse(node.chapter.id)
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                            .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                            .foregroundStyle(.secondary)
                            .frame(width: 11, height: 14, alignment: .center)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(isCollapsed ? "展开子章节" : "收起子章节")
                } else {
                    Color.clear
                        .frame(width: 11, height: 14)
                }
            }
            Image(systemName: "list.number")
                .foregroundStyle(.secondary)
            Text(node.numberedTitle)
                .lineLimit(1)
        }
        .padding(.leading, CGFloat(node.depth) * 12)
        .badge(chapterMistakeCount(node.chapter.id))
    }

    private var dueMistakes: [Mistake] { mistakes.filter { $0.isDue } }
    private var dueCount: Int { dueMistakes.count }

    private var masteredCount: Int {
        mistakes.filter { $0.isMastered }.count
    }

    /// 出现过的学科（预设顺序在前，自定义在后）
    private var subjects: [String] {
        var present = Set<String>()
        for m in mistakes { present.insert(m.subject) }
        var list = SubjectMeta.presets.filter { present.contains($0) }
        let custom = present.subtracting(SubjectMeta.presets).sorted()
        list.append(contentsOf: custom)
        return list
    }

    private func count(of subject: String) -> Int {
        mistakes.filter { $0.subject == subject }.count
    }

    private func folderCount(of id: UUID) -> Int {
        mistakes.filter { $0.folderID == id }.count
    }

    /// 自动题目夹：全库扫描（含已归档的，便于确认没漏扫）
    private var autoSuggestions: [AutoFolderSuggestion] {
        _ = ignoredRevision
        return AutoFolderAdvisor.suggestions(for: mistakes, folders: folders)
    }

    /// 真正可以建夹的条数（侧边栏角标用）
    private var readySuggestionCount: Int {
        autoSuggestions.filter { $0.state == .ready && !$0.ignored }.count
    }

    /// 新建 / AI 错题保存关窗后：等 sheet 完全收起，再自动打开题目详情（直接看 AI 答案 / 追问）
    private func openPendingAfterNew() {
        guard let m = pendingOpenAfterNew else { return }
        pendingOpenAfterNew = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            openedMistake = m
        }
    }

    /// 保存错题后延迟检查一次：等编辑窗口关闭、@Query 刷新完再弹
    private func scheduleAutoFolderPrompt() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !showingAutoFolders,
                  readySuggestionCount > 0,
                  editingMistake == nil,
                  openedMistake == nil,
                  !showingNew,
                  !showingAIMistake else { return }
            showingAutoFolders = true
        }
    }

    /// 当前已有题目的难度档（按 XXXE → XXXH 排序）
    private var presentDifficulties: [Difficulty] {
        let set = Set(mistakes.map(\.difficultyLevel))
        return Difficulty.allCases.filter { set.contains($0) }
    }

    private func difficultyCount(_ d: Difficulty) -> Int {
        mistakes.filter { $0.difficultyLevel == d }.count
    }

    private var filtered: [Mistake] {
        let q = searchText
        // 搜索也能命中章节：按编号（2.6）或章节名（函数）找到章节，再带出挂在它下面的题
        let matchedChapterIDs: Set<UUID> = q.isEmpty ? [] : Set(
            numberedTitlesMap().filter { _, numbered in
                numbered.localizedCaseInsensitiveContains(q)
            }.keys
        ).union(
            chapters.filter { $0.title.localizedCaseInsensitiveContains(q) }.map(\.id)
        )
        return mistakes.filter { m in
            if filter == .mastered && !m.isMastered { return false }
            if let s = selectedSubject, m.subject != s { return false }
            if let fid = selectedFolderID, m.folderID != fid { return false }
            if let d = selectedDifficulty, m.difficultyLevel != d { return false }
            if let wid = selectedWorkbookID {
                let scope = Set(chapters.filter { $0.workbookID == wid }.map(\.id))
                if scope.isEmpty || !m.belongs(to: scope) { return false }
            }
            if let cid = selectedChapterID {
                let scope = ChapterTree.subtreeIDs(of: cid, in: chapters)
                if !m.belongs(to: scope) { return false }
            }
            if !q.isEmpty {
                let hit = m.title.localizedCaseInsensitiveContains(q)
                    || m.reason.localizedCaseInsensitiveContains(q)
                    || m.wrongSolution.localizedCaseInsensitiveContains(q)
                    || m.correctSolution.localizedCaseInsensitiveContains(q)
                    || !m.chapterIDSet.isDisjoint(with: matchedChapterIDs)
                if !hit { return false }
            }
            return true
        }
    }

    /// 详情页的前后翻页列表：保证当前题一定在列表里（刚新建、或当前筛选不含它时也不至于错位）
    private func detailList(containing m: Mistake) -> [Mistake] {
        let base = filtered
        return base.contains(where: { $0.id == m.id }) ? base : [m] + base
    }

    private var exportCandidates: [Mistake] {
        if !selection.isEmpty {
            return mistakes.filter { selection.contains($0.id) }
        }
        return filtered
    }

    private var titleText: String {
        if let s = selectedSubject { return s }
        if filter == .mastered { return "已掌握" }
        if let fid = selectedFolderID, let f = folders.first(where: { $0.id == fid }) { return f.name }
        if let d = selectedDifficulty { return "难度 \(d.fullText)" }
        if let wid = selectedWorkbookID, let wb = workbooks.first(where: { $0.id == wid }) { return wb.name }
        if let cid = selectedChapterID, let t = chapterNumberedTitle(cid) { return t }
        return "全部错题"
    }

    // MARK: - 侧边栏

    private var sidebar: some View {
        List(selection: $filter) {
            Section {
                statsHeader
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                reviewEntry
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }
            Section("错题") {
                Label("全部错题", systemImage: "tray.full")
                    .badge(mistakes.count)
                    .tag(MistakeFilter.all)
                Label("已掌握", systemImage: "checkmark.seal")
                    .badge(masteredCount)
                    .tag(MistakeFilter.mastered)
            }
            Section("学科") {
                ForEach(subjects, id: \.self) { subj in
                    Label {
                        Text(subj)
                    } icon: {
                        Image(systemName: SubjectMeta.icon(for: subj))
                            .foregroundStyle(SubjectMeta.color(for: subj))
                    }
                    .badge(count(of: subj))
                    .tag(MistakeFilter.subject(subj))
                }
            }
            if !presentDifficulties.isEmpty {
                Section("难度") {
                    ForEach(presentDifficulties, id: \.self) { d in
                        Label {
                            Text("\(d.code) · \(d.name)")
                        } icon: {
                            Circle()
                                .fill(d.color)
                                .frame(width: 8, height: 8)
                        }
                        .badge(difficultyCount(d))
                        .tag(MistakeFilter.difficulty(d))
                    }
                }
            }
            Section("题目夹") {
                ForEach(folders) { f in
                    Label {
                        Text(f.name)
                    } icon: {
                        Image(systemName: f.icon)
                            .foregroundStyle(FolderMeta.color(for: f.colorName))
                    }
                    .badge(folderCount(of: f.id))
                    .tag(MistakeFilter.folder(f.id))
                }
                Button {
                    showingAutoFolders = true
                } label: {
                    HStack(spacing: 6) {
                        Label("自动归档建议", systemImage: "wand.and.stars")
                            .foregroundStyle(readySuggestionCount > 0 ? Color.orange : Color.secondary)
                        Spacer()
                        if readySuggestionCount > 0 {
                            Text("\(readySuggestionCount)")
                                .font(.caption2.bold())
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Color.orange.opacity(0.15))
                                .clipShape(Capsule())
                        } else if autoSuggestions.isEmpty {
                            Text("无")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        } else {
                            Text("\(autoSuggestions.count) 组已归档")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(readySuggestionCount > 0
                      ? "有 \(readySuggestionCount) 个来源攒够了 \(AutoFolderAdvisor.threshold) 道题，可以合并成题目夹"
                      : "全库扫描：目前没有需要新建的题目夹")
                Button {
                    showingFolders = true
                } label: {
                    Label("管理题目夹…", systemImage: "folder.badge.gearshape")
                }
            }
            Section("练习册") {
                ForEach(workbooks) { wb in
                    Group {
                        Label {
                            Text(wb.name)
                        } icon: {
                            Image(systemName: wb.icon)
                                .foregroundStyle(FolderMeta.color(for: wb.colorName))
                        }
                        .badge(workbookMistakeCount(wb.id))
                        .tag(MistakeFilter.workbook(wb.id))

                        ForEach(visibleChapterEntries(for: wb.id)) { node in
                            chapterSidebarRow(node)
                                .tag(MistakeFilter.chapter(node.chapter.id))
                        }
                    }
                }
                Button {
                    showingWorkbooks = true
                } label: {
                    Label("管理练习册…", systemImage: "book.closed")
                }
            }
            Section("AI") {
                Button {
                    showingPapers = true
                } label: {
                    Label("试卷批改…", systemImage: "doc.viewfinder")
                }
                Button {
                    showingAISettings = true
                } label: {
                    Label("AI 设置…", systemImage: "sparkles")
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("错题本")
    }

    private struct SubjectCount {
        let name: String
        let count: Int
    }

    private var subjectsWithCount: [SubjectCount] {
        subjects.compactMap { s in
            let c = count(of: s)
            return c > 0 ? SubjectCount(name: s, count: c) : nil
        }
    }

    private var statsHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(mistakes.count)")
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                    Text("道错题").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    filter = .mastered
                } label: {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("\(masteredCount)")
                            .font(.system(size: 20, weight: .semibold, design: .rounded))
                            .foregroundStyle(.green)
                        HStack(spacing: 2) {
                            Text("已掌握").font(.caption).foregroundStyle(.secondary)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("只看已掌握的题目")
            }
            if !subjectsWithCount.isEmpty {
                Chart {
                    ForEach(subjectsWithCount, id: \.name) { item in
                        SectorMark(
                            angle: .value("数量", item.count),
                            innerRadius: .ratio(0.6),
                            angularInset: 1.5
                        )
                        .foregroundStyle(SubjectMeta.color(for: item.name))
                    }
                }
                .frame(height: 120)
                .chartLegend(position: .bottom, spacing: 6)
            }
        }
        .padding(.vertical, 6)
    }

    private var reviewEntry: some View {
        Button {
            showingReview = true
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "brain.head.profile")
                    .font(.title3)
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("复习系统")
                        .font(.headline)
                    Text(dueCount > 0 ? "\(dueCount) 题今日到期" : "今日无到期")
                        .font(.caption)
                        .foregroundStyle(dueCount > 0 ? Color.orange : Color.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.accentColor.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 主内容区

    private var detail: some View {
        Group {
            if filtered.isEmpty {
                emptyState
            } else {
                List(selection: $selection) {
                    ForEach(filtered) { m in
                        MistakeRowView(mistake: m,
                                       chapterTags: chapterTags(for: m)) {
                            openedMistake = m
                        }
                            .tag(m.id)
                            .simultaneousGesture(TapGesture(count: 2).onEnded { openedMistake = m })
                            .contextMenu { rowContextMenu(for: m) }
                    }
                }
                .listStyle(.inset)
            }
        }
        .navigationTitle(titleText)
        .searchable(text: $searchText, placement: .toolbar, prompt: "搜索错因 / 题目 / 解法 / 章节（如 2.6）")
        .toolbar { toolbarContent }
    }

    @ViewBuilder
    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "text.book.closed")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
            Text(emptyText)
                .font(.title3)
                .foregroundStyle(.secondary)
            if mistakes.isEmpty {
                HStack(spacing: 10) {
                    Button("AI 错题") { showingAIMistake = true }
                        .buttonStyle(.borderedProminent)
                    Button("手动新建") { showingNew = true }
                        .buttonStyle(.bordered)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyText: String {
        if mistakes.isEmpty { return "还没有错题" }
        if filter == .mastered && masteredCount == 0 { return "还没有标记为「已掌握」的题目" }
        return "没有符合条件的错题"
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if selection.count == 1,
               let m = mistakes.first(where: { selection.contains($0.id) }) {
                Button {
                    openedMistake = m
                } label: {
                    Label("打开", systemImage: "book")
                }
                .help("打开选中题目的详情（也可以双击题目打开）")
            }
            if !selection.isEmpty {
                Menu {
                    if folders.isEmpty {
                        Button("还没有题目夹，去创建…") { showingFolders = true }
                    } else {
                        ForEach(folders) { f in
                            Button {
                                addSelection(to: f.id)
                            } label: {
                                Label(f.name, systemImage: f.icon)
                            }
                        }
                        Divider()
                        Button("移出题目夹") { addSelection(to: nil) }
                    }
                    Divider()
                    Button("新建题目夹…") { showingFolders = true }
                } label: {
                    Label("归档到夹", systemImage: "folder.badge.plus")
                }
                .help("把选中的错题批量加入题目夹")
                Button {
                    showingDeleteConfirm = true
                } label: {
                    Label("删除", systemImage: "trash")
                }
                .help("删除选中的错题")
            }
            Menu {
                Button("导出备份到文件夹…") { BackupService.exportToFolder() }
                Button("导入备份…") { BackupService.restoreFromFolder() }
                Divider()
                Button(BackupService.hasAutoBackup ? "更改自动备份目录…" : "设置自动备份目录…") {
                    BackupService.chooseAutoBackupLocation()
                }
                if BackupService.hasAutoBackup {
                    Button("立即自动备份") { BackupService.autoBackup() }
                }
            } label: {
                Label("备份", systemImage: "externaldrive.badge.icloud")
            }
            .help("导出或自动备份错题数据")
            Button {
                showingExport = true
            } label: {
                Label("导出 PDF", systemImage: "square.and.arrow.up")
            }
            .disabled(exportCandidates.isEmpty)
            .help("导出选中的错题为 PDF（未选中则导出当前列表全部）")
            Menu {
                Button("推进 1 天") { clock.advance() }
                Button("推进 7 天") { clock.advance(days: 7) }
                Divider()
                Button("重置到真实时间") { clock.reset() }
            } label: {
                Label(clock.offsetDays == 0 ? "推进时间" : "虚拟 +\(clock.offsetDays) 天",
                      systemImage: "clock.arrow.circlepath")
            }
            .help("测试用：推进虚拟时间，验证「忘了→明天到期」等复习排期逻辑")
            Button {
                showingCrash = true
            } label: {
                Label("考前突击", systemImage: "flame")
            }
            .disabled(mistakes.isEmpty)
            .help("一键挑出「反复错 + 校内考试/作业 + 高重要性」的题，考前重点看")
            Button {
                showingReview = true
            } label: {
                Label("开始复习", systemImage: "brain.head.profile")
            }
            .disabled(dueCount == 0)
            .help("进入复习系统（今日 \(dueCount) 题到期）")
            Button {
                showingPapers = true
            } label: {
                Label("批改试卷", systemImage: "doc.viewfinder")
            }
            .help("上传整张卷子 / 整篇作业：自动识别作答、逐题判分与错因分析")
            Button {
                showingAIMistake = true
            } label: {
                Label("AI 错题", systemImage: "wand.and.stars")
            }
            .help("AI 错题：只传题目图片（可拖入、不限张数），AI 识别作答并给出题干、正解、错因、难度与解答（做对的题默认不收）")
            Button {
                showingNew = true
            } label: {
                Label("新建错题", systemImage: "plus")
            }
            .keyboardShortcut("n")
            .help("手动新建错题（⌘N）")
        }
    }

    @ViewBuilder
    private func rowContextMenu(for m: Mistake) -> some View {
        Button("打开题目") { openedMistake = m }
        Button("编辑") { editingMistake = m }
        Button("生成同类题") { similarMistake = m }
        if m.isMastered {
            Button("重新加入复习") {
                m.isMastered = false
                m.nextReviewDate = .now
                m.intervalDays = 0
            }
        }
        Divider()
        Button("删除", role: .destructive) {
            ImageStore.delete(m.imageFileNames)
            context.delete(m)
        }
    }

    private func performDelete() {
        let targets = mistakes.filter { selection.contains($0.id) }
        for t in targets {
            ImageStore.delete(t.imageFileNames)
            context.delete(t)
        }
        try? context.save()
        selection = []
    }

    /// 批量归档：把选中的题加入指定题目夹（传 nil 表示移出题目夹）
    private func addSelection(to folderID: UUID?) {
        for m in mistakes where selection.contains(m.id) {
            m.folderID = folderID
        }
        try? context.save()
        selection = []
    }

    /// 一次性迁移：旧版「作业积累」来源类型拆分为「作业」，把历史数据校正过来
    private func migrateLegacySourceType() {
        var changed = false
        for m in mistakes where m.sourceType == "作业积累" {
            m.sourceType = SourceType.homework.rawValue
            changed = true
        }
        if changed { try? context.save() }
    }
}

// MARK: - 错题行

struct MistakeRowView: View {
    @Bindable var mistake: Mistake
    /// 全部章节标签（每个归属一个，不折叠）
    var chapterTags: [ChapterTag] = []
    /// 点击行尾箭头时打开详情
    var onOpen: () -> Void = {}
    @ObservedObject private var clock = TestClock.shared
    @State private var showingMasteryBlock = false
    @State private var masteryBlockText = ""

    /// 灰色括号里的内容：**日期在前**，出处随后
    /// 日期取 effectiveDate（作业/考试日期，缺失时回退录入时间）——右侧栏仍显示录入日期，两者可对照
    private var greyMeta: String {
        let day = Self.metaDayFormatter.string(from: mistake.effectiveDate)
        return mistake.sourceLabel.isEmpty ? day : "\(day) · \(mistake.sourceLabel)"
    }

    private static let metaDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "MM-dd"
        return f
    }()

    var body: some View {
        HStack(spacing: 14) {
            thumbnail
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    subjectBadge
                    questionTypeBadge
                    difficultyBadge
                    if mistake.aiRawJSON != nil {
                        Image(systemName: "sparkles")
                            .font(.system(size: 9))
                            .foregroundStyle(.purple)
                            .help(mistake.aiState == "adopted" ? "AI 答案已采纳到正解" : "有 AI 生成的答案草稿")
                    }
                }
                if !chapterTags.isEmpty {
                    ChapterTagFlow(tags: chapterTags)
                }
                if !mistake.title.isEmpty || !mistake.sourceLabel.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("(\(greyMeta))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .layoutPriority(0)
                            .help("作业日期 \(Self.metaDayFormatter.string(from: mistake.effectiveDate))"
                                  + (mistake.sourceLabel.isEmpty ? "" : " · 出处 \(mistake.sourceLabel)")
                                  + " · 录入 \(Self.metaDayFormatter.string(from: mistake.createdAt))")
                        if !mistake.title.isEmpty {
                            Text(MarkdownSyntax.plain(mistake.title))
                                .font(.headline)
                                .lineLimit(2)
                                .layoutPriority(1)
                        }
                    }
                }
                Text(mistake.reason.isEmpty ? "(未填写错因)" : MarkdownSyntax.plain(mistake.reason))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 6) {
                if mistake.importance > 0 {
                    Text(mistake.importanceText)
                        .font(.caption.bold())
                        .foregroundStyle(.red)
                }
                Text(mistake.createdAt, format: .dateTime.month(.abbreviated).day())
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !mistake.isMastered {
                    if mistake.isDue {
                        Text("今天复习")
                            .font(.caption2.bold())
                            .foregroundStyle(.red)
                    } else if mistake.daysUntilReview > 0 {
                        Text("\(mistake.daysUntilReview) 天后复习")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                }
                if mistake.reviewCount > 0 {
                    Label("复习 \(mistake.reviewCount)", systemImage: "arrow.clockwise")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                masteredButton
            }
            Button {
                onOpen()
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("打开题目详情")
        }
        .padding(.vertical, 8)
        .help("双击打开题目详情")
        .alert("还不能标为已掌握", isPresented: $showingMasteryBlock) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text(masteryBlockText)
        }
    }

    private var masteredButton: some View {
        // 一直错的题不给直接标掌握，先看准入检查
        let gate = ReviewEngine.masteryGate(for: mistake)
        return Button {
            toggleMastered(gate)
        } label: {
            Label(mistake.isMastered ? "已掌握" : (gate.allowed ? "标记掌握" : "未达标"),
                  systemImage: mistake.isMastered ? "checkmark.circle.fill" : (gate.allowed ? "circle" : "lock.circle"))
                .font(.caption2)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(mistake.isMastered ? Color.green.opacity(0.15) : Color.secondary.opacity(0.1))
                .clipShape(Capsule())
                .foregroundStyle(mistake.isMastered ? Color.green : Color.secondary)
        }
        .buttonStyle(.plain)
        .help(mistake.isMastered
              ? "取消掌握，重新加入复习"
              : (gate.allowed ? "手动标记为已掌握" : "还差 \(gate.required - gate.streak) 次连续达标，点一下看原因"))
    }

    private func toggleMastered(_ gate: ReviewEngine.MasteryGate) {
        if mistake.isMastered {
            mistake.isMastered = false
            mistake.nextReviewDate = .now
            mistake.intervalDays = 0
        } else if gate.allowed {
            mistake.isMastered = true
        } else {
            masteryBlockText = gate.reason ?? "还没达到掌握标准。"
            showingMasteryBlock = true
        }
    }

    @ViewBuilder
    private var thumbnail: some View {
        if let name = mistake.imageFileNames.first,
           let img = ImageStore.loadImage(named: name) {
            ZoomableImage(image: img, contentMode: .fill, size: CGSize(width: 62, height: 62))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary))
        } else {
            RoundedRectangle(cornerRadius: 8)
                .fill(SubjectMeta.color(for: mistake.subject).opacity(0.15))
                .frame(width: 62, height: 62)
                .overlay {
                    Image(systemName: SubjectMeta.icon(for: mistake.subject))
                        .font(.title2)
                        .foregroundStyle(SubjectMeta.color(for: mistake.subject))
                }
        }
    }

    private var subjectBadge: some View {
        HStack(spacing: 4) {
            Image(systemName: SubjectMeta.icon(for: mistake.subject))
            Text(mistake.subject)
        }
        .font(.caption)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(SubjectMeta.color(for: mistake.subject).opacity(0.14))
        .foregroundStyle(SubjectMeta.color(for: mistake.subject))
        .clipShape(Capsule())
    }

    private var questionTypeBadge: some View {
        HStack(spacing: 4) {
            Image(systemName: mistake.isChoice ? "list.bullet.rectangle" : "text.alignleft")
            Text(mistake.isChoice ? "选择题" : "主观题")
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    /// 难度梯度徽章（XXXE → XXXH）
    private var difficultyBadge: some View {
        DifficultyChip(level: mistake.difficultyLevel, compact: true, showName: false)
    }

}
