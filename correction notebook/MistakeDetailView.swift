import SwiftUI
import SwiftData
import AppKit

/// 单题详情（阅读视图）。从首页双击题目打开，支持在当前列表内前后翻页。
/// 设计目标：一屏之内把「题干 → 图片 → 答案 → 错因 → 来源」按阅读顺序排清楚。
struct MistakeDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query private var allChapters: [WorkbookChapter]
    @Query private var allBooks: [Workbook]

    /// 当前列表快照（用于前后翻页）
    let list: [Mistake]

    /// 点章节路径树上的节点时跳转（传回章节 id）
    var onJumpToChapter: ((UUID) -> Void)? = nil

    @State private var index: Int
    @State private var showingEditor = false
    @State private var showingDeleteConfirm = false
    @State private var showingMasteryBlock = false
    @State private var showingSimilar = false
    @State private var masteryBlockText = ""

    init(list: [Mistake], start: Mistake, onJumpToChapter: ((UUID) -> Void)? = nil) {
        self.list = list
        self.onJumpToChapter = onJumpToChapter
        _index = State(initialValue: list.firstIndex(where: { $0.id == start.id }) ?? 0)
    }

    private var current: Mistake? {
        guard !list.isEmpty else { return nil }
        return list[min(max(index, 0), list.count - 1)]
    }

    var body: some View {
        VStack(spacing: 0) {
            if let m = current {
                header(m)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        titleSection(m)
                        imageSection(m)
                        if m.isChoice {
                            choiceSection(m)
                        } else {
                            solutionSection(m)
                            AIGradeSection(mistake: m)
                        }
                        reasonSection(m)
                        AIAnswerSection(mistake: m)
                            .padding(.horizontal, 14)
                        metaSection(m)
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                Divider()
                footer(m)
            } else {
                Text("题目已被删除")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: 780, height: 820)
        .sheet(isPresented: $showingEditor) {
            if let m = current { MistakeEditorView(mistake: m) }
        }
        .sheet(isPresented: $showingSimilar) {
            if let m = current { SimilarQuestionView(source: m) }
        }
        .alert("删除这道题？", isPresented: $showingDeleteConfirm) {
            Button("删除", role: .destructive) { deleteCurrent() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("删除后无法恢复，题目图片也会一并删除。")
        }
        .alert("还不能标为已掌握", isPresented: $showingMasteryBlock) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text(masteryBlockText)
        }
    }

    // MARK: - 顶部

    private func header(_ m: Mistake) -> some View {
        HStack(alignment: .center, spacing: 12) {
            HStack(spacing: 7) {
                Image(systemName: SubjectMeta.icon(for: m.subject))
                    .font(.system(size: 12, weight: .semibold))
                Text(m.subject)
                    .font(.system(size: 13, weight: .semibold))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(SubjectMeta.color(for: m.subject).opacity(0.14))
            .foregroundStyle(SubjectMeta.color(for: m.subject))
            .clipShape(Capsule())

            Text(m.isChoice ? "选择题" : "主观题")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.secondary.opacity(0.1))
                .clipShape(Capsule())

            difficultyBadge(m)

            if m.importance > 0 {
                Text(m.importanceText)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.red)
                    .help("重要性 \(m.importance)/5")
            }

            statusBadge(m)

            Spacer()

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .help("关闭（Esc）")
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
        .background(.bar)
    }

    /// 难度梯度徽章（XXXE → XXXH）
    private func difficultyBadge(_ m: Mistake) -> some View {
        let d = m.difficultyLevel
        return Text(d.fullText)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(d.color.opacity(0.15))
            .foregroundStyle(d.color)
            .clipShape(Capsule())
            .help("难度 \(d.code)：\(d.name)（XXXE 最易 → XXXH 最难）")
    }

    @ViewBuilder
    private func statusBadge(_ m: Mistake) -> some View {        if m.isMastered {
            Label("已掌握", systemImage: "checkmark.seal.fill")
                .font(.system(size: 11))
                .foregroundStyle(.green)
        } else if m.isDue {
            Label("今日复习", systemImage: "clock.fill")
                .font(.system(size: 11))
                .foregroundStyle(.orange)
        } else {
            Label("\(m.daysUntilReview) 天后复习", systemImage: "clock")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - 题干

    private func titleSection(_ m: Mistake) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionLabel("题目内容", icon: "text.alignleft", tint: .primary)
            let text = m.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty {
                Text("（未填写文字题目，见下方图片）")
                    .font(.system(size: 14))
                    .foregroundStyle(.tertiary)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.05))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            } else {
                MarkdownText(text: text, fontSize: 16, lineSpacing: 5)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    // MARK: - 图片

    @ViewBuilder
    private func imageSection(_ m: Mistake) -> some View {
        let imgs = m.imageFileNames.compactMap { ImageStore.loadImage(named: $0) }
        if !imgs.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                sectionLabel("题目图片（\(imgs.count)）· 点击放大", icon: "photo", tint: .primary)
                ForEach(Array(imgs.enumerated()), id: \.offset) { _, img in
                    ZoomableImage(image: img, contentMode: .fit, cornerRadius: 10)
                        .frame(maxWidth: .infinity)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .strokeBorder(.quaternary)
                        )
                }
            }
        }
    }

    // MARK: - 选择题

    private func choiceSection(_ m: Mistake) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                sectionLabel("答题卡", icon: "list.bullet.rectangle", tint: .primary)
                Spacer()
                verdictBadge(m)
            }

            AnswerCardView(options: m.options,
                           correct: Set(m.correctOptions),
                           user: Set(m.userOptions))

            HStack(spacing: 18) {
                answerPair("正确答案", text: letters(m.correctOptions), color: .green)
                answerPair("你的答案", text: m.userOptions.isEmpty ? "未作答" : letters(m.userOptions), color: .red)
                Spacer()
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.secondary.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
    }

    private func answerPair(_ label: String, text: String, color: Color) -> some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Text(text)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(color)
        }
    }

    private func letters(_ idx: [Int]) -> String {
        idx.sorted().map { DiffEngine.optionLetter($0) }.joined(separator: "、")
    }

    /// 这次的作答结论（答对 / 漏选 / 错选 / 未作答）
    private func verdictBadge(_ m: Mistake) -> some View {
        let c = Set(m.correctOptions)
        let u = Set(m.userOptions)
        var title = "错选"
        var color: Color = .red
        var icon = "xmark.circle.fill"

        if u.isEmpty {
            title = "未作答"; color = .secondary; icon = "circle.dashed"
        } else if u == c {
            title = "已答对"; color = .green; icon = "checkmark.circle.fill"
        } else if u.isSubset(of: c) {
            title = "漏选"; color = .orange; icon = "exclamationmark.circle.fill"
        } else if c.isSubset(of: u) {
            title = "多选"; color = .orange; icon = "exclamationmark.circle.fill"
        }

        return Label(title, systemImage: icon)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(color)
    }

    // MARK: - 主观题

    @ViewBuilder
    private func solutionSection(_ m: Mistake) -> some View {
        if !m.wrongSolution.isEmpty && !m.correctSolution.isEmpty
            && !MarkdownSyntax.looksRich(m.wrongSolution) && !MarkdownSyntax.looksRich(m.correctSolution) {
            // 两边都是纯文字：保留逐行 diff（红删绿增）
            VStack(alignment: .leading, spacing: 8) {
                sectionLabel("答案对比 · 红=原答案　绿=正确内容", icon: "arrow.left.arrow.right", tint: .primary)
                LineDiffView(lines: DiffEngine.lineDiff(old: m.wrongSolution, new: m.correctSolution))
                    .font(.system(size: 15))
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.05))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        } else {
            // 含 Markdown/LaTeX 时逐行 diff 会把公式切碎，改为两块各自渲染
            VStack(alignment: .leading, spacing: 14) {
                textBlock("错解", m.wrongSolution, tint: .orange, bg: Color.orange.opacity(0.07))
                textBlock("正解", m.correctSolution, tint: .green, bg: Color.green.opacity(0.07))
            }
        }
    }

    private func textBlock(_ label: String, _ text: String, tint: Color, bg: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionLabel(label, icon: "circle.fill", tint: tint, iconSize: 7)
            MarkdownText(text: text.isEmpty ? "（空）" : text, fontSize: 15, lineSpacing: 4)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(bg)
                .clipShape(RoundedRectangle(cornerRadius: 10))
        }
    }

    // MARK: - 错因

    private func reasonSection(_ m: Mistake) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionLabel("错因", icon: "exclamationmark.triangle.fill", tint: .red, iconSize: 11)
            MarkdownText(text: m.reason.isEmpty ? "（未填写错因）" : m.reason, fontSize: 15, lineSpacing: 4)
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 10))
        }
    }

    // MARK: - 来源与复习记录

    private func metaSection(_ m: Mistake) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionLabel("来源与记录", icon: "bookmark", tint: .secondary)
            VStack(spacing: 0) {
                metaRow("出处", value: m.sourceLabel.isEmpty ? "未填写" : m.sourceLabel)
                Divider().padding(.leading, 92)
                metaRow("题目日期", value: ExportService.sourceDateFormatter.string(from: m.effectiveDate))
                Divider().padding(.leading, 92)
                metaRow("难度", value: m.difficultyLevel.fullText)
                Divider().padding(.leading, 92)
                metaRow("录入时间", value: ExportService.sourceDateFormatter.string(from: m.createdAt))
                Divider().padding(.leading, 92)
                metaRow("复习情况", value: m.reviewCount == 0 ? "还没复习过" : "已复习 \(m.reviewCount) 次" + (m.wrongCount > 0 ? " · 又错 \(m.wrongCount) 次" : ""))
                if let score = m.lastScore {
                    Divider().padding(.leading, 92)
                    metaRow("上次自评", value: "\(score) / 10")
                }
                if !m.scoreHistory.isEmpty {
                    Divider().padding(.leading, 92)
                    metaRow("最近评分", value: m.scoreHistory.map(String.init).joined(separator: " · ") + "（新 → 旧）")
                }
                if !m.isMastered, m.reviewCount > 0 {
                    Divider().padding(.leading, 92)
                    metaRow("掌握进度", value: m.masteredStreak >= ReviewEngine.masteredStreak
                            ? "连续 \(ReviewEngine.masteredStreak) 次 ≥8 分 · 已达标"
                            : "连续达标 \(m.masteredStreak)/\(ReviewEngine.masteredStreak) 次（需 ≥8 分）")
                }
                if let fid = m.folderID,
                   let folder = folderName(fid) {
                    Divider().padding(.leading, 92)
                    metaRow("所属题目夹", value: folder)
                }
                if !m.chapterIDList.isEmpty {
                    Divider().padding(.leading, 92)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("练习册章节")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        if onJumpToChapter != nil {
                            Text("点任意一节可跳到侧边栏对应位置")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.tertiary)
                        }
                        ChapterPathTree(rows: chapterRows(for: m),
                                        style: .interactive,
                                        onJump: onJumpToChapter)
                            .padding(.vertical, 2)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                }
            }
            .background(Color.secondary.opacity(0.04))
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
    }

    private func folderName(_ id: UUID) -> String? {
        // 只需展示名字：从 SwiftData 上下文里查
        let descriptor = FetchDescriptor<Folder>()
        let folders = (try? context.fetch(descriptor)) ?? []
        return folders.first { $0.id == id }?.name
    }

    /// 章节路径树的数据（祖先链 + 目标节点，不含无关兄弟）
    private func chapterRows(for m: Mistake) -> [ChapterPathRow] {
        ChapterPathBuilder.rows(for: m.chapterIDList,
                                chapters: allChapters,
                                workbooks: allBooks)
    }

    private func metaRow(_ label: String, value: String) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 92, alignment: .leading)
            Text(value)
                .font(.system(size: 12))
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    // MARK: - 底部操作栏

    private func footer(_ m: Mistake) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Button {
                    index = max(0, index - 1)
                } label: {
                    Image(systemName: "chevron.left")
                }
                .disabled(index == 0)
                .keyboardShortcut(.leftArrow, modifiers: [])
                .help("上一题（←）")

                Text("\(index + 1) / \(list.count)")
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)

                Button {
                    index = min(list.count - 1, index + 1)
                } label: {
                    Image(systemName: "chevron.right")
                }
                .disabled(index >= list.count - 1)
                .keyboardShortcut(.rightArrow, modifiers: [])
                .help("下一题（→）")
            }
            .buttonStyle(.borderless)

            Spacer()

            Button {
                toggleMastered(m)
            } label: {
                Label(m.isMastered ? "取消掌握" : (canMaster(m) ? "标记已掌握" : "未达标"),
                      systemImage: m.isMastered ? "arrow.uturn.backward.circle"
                                 : (canMaster(m) ? "checkmark.circle" : "lock.circle"))
            }
            .help(m.isMastered
                  ? "取消掌握，重新加入复习"
                  : (canMaster(m) ? "这道题已经会了，不再排复习" : "连续 3 次评 8 分以上才能标为已掌握"))

            Button(role: .destructive) {
                showingDeleteConfirm = true
            } label: {
                Image(systemName: "trash")
            }
            .help("删除这道题")

            Button {
                showingSimilar = true
            } label: {
                Label("同类题", systemImage: "square.stack.3d.up")
            }
            .help("让 AI 根据这道题出一道同类题，答错会自动加入错题本")
            .disabled(!AIKeychain.hasKey)
            Button {
                showingEditor = true
            } label: {
                Label("编辑", systemImage: "pencil")
            }
            .keyboardShortcut("e")
            .help("编辑这道题（⌘E）")

            Button("关闭") { dismiss() }
                .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.bar)
    }

    private func canMaster(_ m: Mistake) -> Bool {
        m.isMastered || ReviewEngine.masteryGate(for: m).allowed
    }

    private func toggleMastered(_ m: Mistake) {
        if m.isMastered {
            m.isMastered = false
            m.nextReviewDate = .now
            m.intervalDays = 0
            try? context.save()
        } else {
            let gate = ReviewEngine.masteryGate(for: m)
            if gate.allowed {
                m.isMastered = true
                try? context.save()
            } else {
                masteryBlockText = gate.reason ?? "还没达到掌握标准。"
                showingMasteryBlock = true
            }
        }
    }

    private func deleteCurrent() {
        guard let m = current else { return }
        ImageStore.delete(m.imageFileNames)
        context.delete(m)
        try? context.save()
        dismiss()
    }

    // MARK: - 小组件

    private func sectionLabel(_ text: String,
                              icon: String,
                              tint: Color,
                              iconSize: CGFloat = 10) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: iconSize, weight: .semibold))
            Text(text)
                .font(.system(size: 11, weight: .semibold))
                .textCase(.uppercase)
                .kerning(0.4)
        }
        .foregroundStyle(tint == .primary ? Color.secondary : tint)
    }
}
