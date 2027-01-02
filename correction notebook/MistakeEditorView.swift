import SwiftUI
import SwiftData
import AppKit
import UniformTypeIdentifiers

/// 新建 / 编辑错题。mistake 为 nil 表示新建。
struct MistakeEditorView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Folder.name) private var folders: [Folder]
    @Query(sort: \Workbook.createdAt) private var workbooks: [Workbook]
    @Query(sort: \WorkbookChapter.sortIndex) private var chapters: [WorkbookChapter]

    var mistake: Mistake?
    /// 「AI 错题」入口传来的识别结果：作为「Pro 版」初值 + 显示 AI 标注（紫标 / AI 解答 / 思考过程）
    var prefill: AIFillResult?
    /// 「重新上传」：AI 错题入口里回到上传框（仅 prefill 有值时显示）
    var onBack: (() -> Void)?
    /// 保存成功后回调
    var onSaved: ((Mistake) -> Void)?

    /// 有没有 AI 预填（Pro 版）
    private var hasAIFill: Bool { prefill != nil }

    @State private var subject: String
    @State private var title: String
    @State private var reason: String
    @State private var questionType: QuestionType
    // 主观题
    @State private var wrongSolution: String
    @State private var correctSolution: String
    // 选择题
    @State private var options: [String]
    @State private var correctOptions: Set<Int>
    @State private var userOptions: Set<Int>
    // 重要性 & 来源
    @State private var importance: Int
    @State private var difficulty: Difficulty
    @State private var sourceXXX: String
    @State private var sourceType: SourceType
    @State private var sourceDate: Date
    @State private var folderID: UUID?
    // 练习册 / 章节（多选，可跨练习册）
    @State private var chapterIDs: Set<UUID>
    // 图片
    @State private var imageFileNames: [String]
    /// 本次编辑中新存进磁盘的图片文件名。移除时立刻删文件；取消编辑时也删它们。
    /// （已有题目的旧图不在此列：取消编辑不该动它们，保存时才删被移出的旧图。）
    @State private var addedImageNames: Set<String> = []
    @State private var showingImporter = false
    @State private var showingSubjectPicker = false
    // AI 自动归类章节
    @State private var aiMatching = false
    @State private var aiMatchNote: String?
    @State private var aiMatchReason: String?
    @State private var aiMatchError: String?
    /// 模型的思考过程（reasoning_content）与原始正文，折叠展示
    @State private var aiMatchReasoning = ""
    @State private var aiRawText = ""
    @State private var showMatchThinking = false
    @State private var showMatchRaw = false
    // AI 识别题目图片文字（OCR）：结果先预览，点「采用」才写入
    @State private var ocrBusy = false
    @State private var ocrText: String?
    @State private var ocrOptions: [String] = []
    @State private var ocrReasoning: String?
    @State private var ocrError: String?
    @State private var showOCRThinking = false
    /// 本次归类新建出来的章节（取消时一并撤销，别在库里留孤儿节）
    @State private var aiCreatedIDs: [UUID] = []
    /// 归类前的选中文档，用于「撤销」
    @State private var aiUndoSelection: Set<UUID>?
    /// AI 错题（Pro 版）进入时是否已经自动跑过一次 AI 归类
    @State private var didAutoChapterMatch = false
    /// AI 识题时模型的思考过程（Pro 版折叠展示）
    @State private var showAIFillThinking = false

    /// prefill = AI 错题入口的识别结果（nil = 普通新建 / 编辑）；
    /// extraImages = 入口里已经存好的临时图片（取消编辑时一并删掉，避免孤儿图）
    init(mistake: Mistake?,
         prefill: AIFillResult? = nil,
         extraImages: [String] = [],
         onBack: (() -> Void)? = nil,
         onSaved: ((Mistake) -> Void)? = nil) {
        self.mistake = mistake
        self.prefill = prefill
        self.onBack = onBack
        self.onSaved = onSaved
        let kind = prefill?.questionType ?? QuestionType(rawValue: mistake?.questionType ?? "") ?? .subjective
        let preWrong: String
        if let r = prefill, kind != .choice {
            preWrong = r.studentCorrect ? "（原作答正确，仅作收藏）" : r.studentAnswer
        } else {
            preWrong = mistake?.wrongSolution ?? ""
        }
        _subject = State(initialValue: prefill?.subject ?? mistake?.subject ?? "数学")
        _title = State(initialValue: prefill?.title ?? mistake?.title ?? "")
        _reason = State(initialValue: prefill?.reason ?? mistake?.reason ?? "")
        _questionType = State(initialValue: kind)
        _wrongSolution = State(initialValue: preWrong)
        _correctSolution = State(initialValue: mistake?.correctSolution ?? prefill?.referenceAnswer ?? "")
        let existing: [String]
        if let r = prefill {
            existing = r.options.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        } else {
            existing = mistake?.options ?? []
        }
        _options = State(initialValue: existing.isEmpty ? ["", "", "", ""] : existing)
        let validIdx = Set(0..<existing.count)
        let preCorrect = (prefill?.correctOptions ?? []).filter { validIdx.contains($0) }
        let preStudent = (prefill?.studentOptions ?? []).filter { validIdx.contains($0) }
        _correctOptions = State(initialValue: Set(prefill != nil ? preCorrect : (mistake?.correctOptions ?? [])))
        _userOptions = State(initialValue: Set(prefill != nil ? preStudent : (mistake?.userOptions ?? [])))
        _importance = State(initialValue: mistake?.importance ?? 3)
        let preDifficulty = prefill?.difficulty.flatMap { Difficulty(rawValue: min(max($0, 0), 8)) }
        _difficulty = State(initialValue: preDifficulty ?? mistake?.difficultyLevel ?? .defaultValue)
        _sourceXXX = State(initialValue: mistake?.sourceXXX ?? "")
        _sourceType = State(initialValue: SourceType(rawValue: mistake?.sourceType ?? "") ?? .homework)
        _sourceDate = State(initialValue: mistake?.sourceDate ?? .now)
        _folderID = State(initialValue: mistake?.folderID)
        _chapterIDs = State(initialValue: Set(mistake?.chapterIDList ?? []))
        _imageFileNames = State(initialValue: mistake?.imageFileNames ?? extraImages)
        _addedImageNames = State(initialValue: Set(extraImages))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                form
                    .padding(16)
            }
        }
        .frame(width: 640, height: 760)
        .sheet(isPresented: $showingSubjectPicker) {
            SubjectPickerSheet(subject: $subject)
        }
        .fileImporter(
            isPresented: $showingImporter,
            allowedContentTypes: [.image],
            allowsMultipleSelection: true
        ) { result in
            handleImport(result)
        }
        .onChange(of: subject) { _, _ in
            // 换学科后，不适用于该学科的练习册章节自动摘掉
            chapterIDs = chapterIDs.intersection(allowedChapterIDs)
        }
        .task {
            await autoMatchChaptersIfNeeded()
        }
    }

    /// AI 错题（Pro 版）进来后自动归类一次练习册章节：模型选章节 / 缺的按「父类 › 子类 › …」逐级新建；
    /// 普通新建 / 编辑不自动跑，仍由用户点「AI 归类」。
    private func autoMatchChaptersIfNeeded() async {
        guard hasAIFill, mistake == nil, !didAutoChapterMatch else { return }
        guard AIKeychain.hasKey, !aiMatching else { return }
        guard !outlineIsEmpty, !chapterMatchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        didAutoChapterMatch = true
        await runChapterMatch()
    }

    /// 能归入的章节：练习册绑定学科时，只允许同学科的题
    /// 现取一遍（不用 @Query 的缓存）：AI 刚新建的章节还没进 Query，直接过滤会把它们误删
    private var allowedChapterIDs: Set<UUID> {
        let allowedBooks = Set(workbooks.filter { $0.accepts(subjectName: subject) }.map(\.id))
        let all = (try? context.fetch(FetchDescriptor<WorkbookChapter>())) ?? chapters
        var ids = Set(all.filter { allowedBooks.contains($0.workbookID) }.map(\.id))
        // 本批刚建、上下文里还没落盘的，也算合法
        ids.formUnion(aiCreatedIDs.filter { id in
            guard let chapter = all.first(where: { $0.id == id }) else { return true }
            return allowedBooks.contains(chapter.workbookID)
        })
        return ids
    }

    /// 章节推荐的输入文本：题目简述 + 错因 + 正误解法
    private var chapterQuery: String {
        [title, reason, wrongSolution, correctSolution]
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// 发给归类模型的题目正文（带标签，比搜索用的 chapterQuery 更好读）
    private var chapterMatchText: String {
        var lines: [String] = []
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { lines.append("题干：\n\(t)") }

        let filled = options.enumerated()
            .filter { !$0.element.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .map { (index: $0.offset, text: $0.element) }
        if questionType == .choice, !filled.isEmpty {
            let body = filled.map { "\(Letter.of($0.index)). \($0.text)" }.joined(separator: "\n")
            lines.append("选项：\n\(body)")
        }

        let r = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        if !r.isEmpty { lines.append("错因：\n\(r)") }
        let wrong = wrongSolution.trimmingCharacters(in: .whitespacesAndNewlines)
        if !wrong.isEmpty { lines.append("错解：\n\(wrong)") }
        let correct = correctSolution.trimmingCharacters(in: .whitespacesAndNewlines)
        if !correct.isEmpty { lines.append("正解：\n\(correct)") }
        return lines.joined(separator: "\n")
    }

    /// 这个学科有没有可归的章节（没有就别让按钮亮着骗人）
    private var outlineIsEmpty: Bool {
        ChapterOutline.entries(workbooks: workbooks, chapters: chapters, subject: subject).isEmpty
    }

    // MARK: - 实时 Markdown 预览

    /// 编辑时边输边渲染：内容含 Markdown / LaTeX 标记（$...$、$$...$$、**、列表…）才显示，
    /// 纯文字不重复占一块地方。公式统一用 $...$（行内）/ $$...$$（独立）。
    @ViewBuilder
    private func livePreview(_ text: String, fontSize: CGFloat = 13) -> some View {
        if MarkdownSyntax.looksRich(text) {
            VStack(alignment: .leading, spacing: 4) {
                Label("实时预览 · Markdown + LaTeX", systemImage: "eye")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                SelfSizingMarkdownView(markdown: text, fontSize: fontSize)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.purple.opacity(0.05))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .padding(.top, 2)
        }
    }

    // MARK: - AI 识别图片文字（OCR）

    /// 题目简述下面的一行：识别按钮 + 当前状态提示
    private var ocrBar: some View {
        HStack(spacing: 8) {
            Button {
                Task { await runOCR() }
            } label: {
                if ocrBusy {
                    HStack(spacing: 5) {
                        ProgressView().controlSize(.mini)
                        Text("识别中…")
                    }
                } else {
                    Label("AI 识别图片文字", systemImage: "text.viewfinder")
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(ocrBusy || imageFileNames.isEmpty || !AIKeychain.hasKey)
            .help(imageFileNames.isEmpty
                  ? "先在下面「题目图片」加图"
                  : "把题目图片发给模型：识别题干和选项；结果先预览，点「采用」才写入")

            Group {
                if ocrBusy {
                    Text("把 \(min(imageFileNames.count, 3)) 张图发给模型识别，通常 5–30 秒")
                } else if imageFileNames.isEmpty {
                    Text("先在下面「题目图片」添加图片，再回来识别")
                } else if !AIKeychain.hasKey {
                    Text("还没填 API Key：打开任意一道题的「AI 设置…」填一次")
                } else {
                    Text("识别题干与选项（手写批注、红笔不算）；选择题题干→简述、选项→下方选项框，主观题全进简述")
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    /// 识别结果预览卡：先看，再一键「采用」；采用后写哪里由当前题型决定：
    /// 选择题 → 题干进「题目简述」，选项填进下面的选项框；主观题 → 题干和选项全放「题目简述」。
    private func ocrResultCard(_ text: String) -> some View {
        let hasTitle = !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let cleanedOptions = ocrOptions
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let isChoice = questionType == .choice
        let splitToOptions = isChoice && !cleanedOptions.isEmpty
        let merged = mergedOCRText(text)
        let adoptLabel: String = {
            if splitToOptions { return hasTitle ? "替换题目简述 + 选项" : "采用到题目简述 + 选项" }
            if !cleanedOptions.isEmpty { return hasTitle ? "替换题目简述（含选项）" : "采用到题目简述（含选项）" }
            return hasTitle ? "替换题目简述" : "采用到题目简述"
        }()

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "text.viewfinder")
                    .font(.system(size: 11))
                    .foregroundStyle(.purple)
                Text("AI 识别结果")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.purple)
                Text("题干 \(text.count) 字" + (cleanedOptions.isEmpty ? "" : " · 选项 \(cleanedOptions.count) 个"))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
            }

            if splitToOptions {
                // 选择题：上面题干、下面选项，和采用后的落位一一对应
                VStack(alignment: .leading, spacing: 2) {
                    Text("题干 → 题目简述")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    ScrollView {
                        MarkdownText(text: text.isEmpty ? "（题干为空）" : text, fontSize: 12, lineSpacing: 2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 96)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.secondary.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 6))

                VStack(alignment: .leading, spacing: 4) {
                    Text("选项 → 下方选项框（\(cleanedOptions.count) 个）")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                    ForEach(Array(cleanedOptions.enumerated()), id: \.offset) { index, option in
                        HStack(alignment: .top, spacing: 5) {
                            Text("\(Letter.of(index)).")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.purple)
                                .frame(width: 18, alignment: .leading)
                            MarkdownText(text: option, fontSize: 12, lineSpacing: 2)
                        }
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.purple.opacity(0.04))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            } else {
                ScrollView {
                    MarkdownText(text: isChoice ? text : merged, fontSize: 12, lineSpacing: 2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 132)
                .padding(8)
                .background(Color.secondary.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 6))

                if !cleanedOptions.isEmpty {
                    Text("主观题：题干和选项全部写进「题目简述」")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                } else if isChoice {
                    Text("没识别到选项，采用后只填题干")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 8) {
                Button(adoptLabel) { adoptOCRAll(text) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                if hasTitle {
                    Text("会替换现有题目简述")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Button("复制") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(merged, forType: .string)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Spacer()
                Button("丢弃") { clearOCRResult() }
                    .buttonStyle(.link)
                    .controlSize(.small)
            }

            if let reasoning = ocrReasoning, !reasoning.isEmpty {
                foldRow(title: "识别时的思考过程（\(reasoning.count) 字）",
                        isOpen: $showOCRThinking,
                        text: reasoning,
                        mono: false)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.purple.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    /// 题干 + 选项按字母拼成全文字（主观题直接放简述、复制也用这份）
    private func mergedOCRText(_ text: String) -> String {
        let options = ocrOptions
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let body = options.enumerated()
            .map { "\(Letter.of($0.offset)). \($0.element)" }
            .joined(separator: "\n")
        if text.isEmpty { return body }
        if body.isEmpty { return text }
        return text + "\n" + body
    }

    /// 识别：把当前编辑中的题目图片发给模型，结果只放预览（不动 title / options）
    private func runOCR() async {
        guard !ocrBusy else { return }
        guard !imageFileNames.isEmpty else {
            ocrError = "还没有题目图片，先在下面「题目图片」添加。"
            return
        }
        guard AIKeychain.hasKey else {
            ocrError = "还没填 API Key：打开任意一道题的「AI 设置…」填一次即可。"
            return
        }
        let settings = AISettings.load()
        ocrBusy = true
        ocrError = nil
        ocrText = nil
        ocrOptions = []
        ocrReasoning = nil
        showOCRThinking = false
        do {
            let result = try await AIService.ocr(imageFileNames: imageFileNames, settings: settings)
            let cleaned = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let options = result.options
            if cleaned.isEmpty && options.isEmpty {
                ocrError = "模型没认出文字。换张更清晰的图再试；也确认「AI 设置…」里的模型支持图片输入。"
            } else {
                ocrText = cleaned
                ocrOptions = options
                ocrReasoning = result.reasoning.isEmpty ? nil : result.reasoning
            }
        } catch let error as AIError {
            if case .imageNotSupported = error {
                ocrError = "当前模型（\(settings.model)）不支持图片输入，到「AI 设置…」换一个能看图的模型。"
            } else {
                ocrError = error.errorDescription ?? error.localizedDescription
            }
        } catch {
            ocrError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        ocrBusy = false
    }

    /// 一键采用（一个按钮管完全部）：
    /// 选择题 → 题干进「题目简述」、选项填进下方选项框；主观题 → 题干+选项全进「题目简述」
    private func adoptOCRAll(_ text: String) {
        let cleaned = ocrOptions
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if questionType == .choice, !cleaned.isEmpty {
            title = text
            let current = options.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            if current != cleaned {
                options = cleaned
                // 选项换了一批：把已勾的正解/错解裁到新范围内，避免指向不存在的选项
                let valid = Set(cleaned.indices)
                correctOptions = correctOptions.intersection(valid)
                userOptions = userOptions.intersection(valid)
            }
        } else if questionType == .choice {
            title = text      // 选择题但图上没认出选项：只填题干
        } else {
            title = mergedOCRText(text)   // 主观题：全都放上面
        }
        clearOCRResult()
    }

    private func clearOCRResult() {
        ocrText = nil
        ocrOptions = []
        ocrReasoning = nil
        ocrError = nil
        showOCRThinking = false
    }


    // MARK: 归类结果展示

    /// 一口气说清「AI 干了什么 / 为什么 / 它当时在想什么 / 原话是什么」。
    /// reason 与思考过程都放这儿，而不是塞在 Section footer —— footer 字小、还容易被挤没。
    private var matchResultBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 11))
                    .foregroundStyle(.purple)
                Text(aiMatchNote ?? "")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.purple)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                if aiUndoSelection != nil {
                    Button("撤销") { undoChapterMatch() }
                        .buttonStyle(.link)
                        .font(.caption)
                }
            }

            if let aiMatchReason, !aiMatchReason.isEmpty {
                HStack(alignment: .top, spacing: 6) {
                    Text("依据")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(Color.secondary.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 3))
                    Text(aiMatchReason)
                        .font(.system(size: 11.5))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if aiMatchNote != nil {
                Text("模型这次没给依据（reason 为空）")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
            }

            if !aiMatchReasoning.isEmpty {
                foldRow(title: "思考过程（\(aiMatchReasoning.count) 字）",
                        isOpen: $showMatchThinking,
                        text: aiMatchReasoning,
                        mono: false)
            }

            if !aiRawText.isEmpty {
                foldRow(title: "模型原始返回",
                        isOpen: $showMatchRaw,
                        text: aiRawText,
                        mono: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.purple.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func foldRow(title: String, isOpen: Binding<Bool>, text: String, mono: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.12)) { isOpen.wrappedValue.toggle() }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: isOpen.wrappedValue ? "chevron.down" : "chevron.right")
                        .font(.system(size: 8, weight: .semibold))
                    Text(isOpen.wrappedValue ? "\(title)（点收起）" : title)
                        .font(.system(size: 11))
                    Spacer()
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isOpen.wrappedValue {
                ScrollView {
                    Text(text)
                        .font(.system(size: mono ? 11 : 12, design: mono ? .monospaced : .default))
                        .italic(!mono)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 200)
                .padding(8)
                .background(Color.secondary.opacity(0.07))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text(hasAIFill ? "AI 错题 · 核对后保存" : (mistake == nil ? "新建错题" : "编辑错题"))
                .font(.title2.bold())
            if hasAIFill { aiTag }
            Spacer()
            if let onBack {
                Button("重新上传") {
                    // 自动归类新建的章节不能留着（还没保存）
                    if !aiCreatedIDs.isEmpty {
                        discardCreatedChapters()
                        try? context.save()
                    }
                    onBack()
                }
                .help("回到上传框，重新选图（会删掉这次上传的图）")
            }
            Button("取消") { cancel() }
                .keyboardShortcut(.cancelAction)
            Button(hasAIFill ? "确认并保存" : "保存") { save() }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
        }
        .padding(16)
    }

    // MARK: - AI 标注（Pro 版：仅 AI 错题入口进来时显示）

    private var aiTag: some View {
        Text("AI")
            .font(.system(size: 9, weight: .heavy))
            .foregroundStyle(.purple)
            .padding(.horizontal, 4).padding(.vertical, 1)
            .background(Color.purple.opacity(0.13))
            .clipShape(Capsule())
            .help("由 AI 识别 / 给出，可直接修改")
    }

    @ViewBuilder
    private func sectionTitle(_ title: String) -> some View {
        if hasAIFill {
            HStack(spacing: 5) {
                Text(title)
                aiTag
            }
        } else {
            Text(title)
        }
    }

    private func aiChip(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(color.opacity(0.12))
            .clipShape(Capsule())
    }

    /// 表单最上面的 AI 说明卡：AI 做了什么、哪些要你自己核对、做对了怎么办
    @ViewBuilder
    private var aiBanner: some View {
        if let r = prefill {
            let kind = questionType
            let answered = kind == .choice ? !r.studentOptions.isEmpty
                : !r.studentAnswer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 12))
                        .foregroundStyle(.purple)
                    Text("AI 已识别并填好这道题 — 核对后保存")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.purple)
                    Spacer()
                }
                Text("带紫色「AI」小标的字段都是 AI 填的（学科 / 题型 / 题干 / 你的作答 / 正解 / 错因 / 难度 / AI 解答），可直接修改。点「确认并保存」后自动打开题目详情页，可接着追问。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 6) {
                    if r.studentCorrect {
                        aiChip("AI 判定：图上你的作答是对的", color: .green)
                    } else if answered {
                        aiChip("已识别到你的作答", color: .blue)
                    } else {
                        aiChip("未识别到你的作答：错解留空", color: .secondary)
                    }
                    if let s = r.subject {
                        aiChip("学科：\(s)", color: .purple)
                    }
                    if let d = r.difficulty, let dd = Difficulty(rawValue: min(max(d, 0), 8)) {
                        aiChip("难度：\(dd.name)", color: .orange)
                    }
                }

                if r.studentCorrect {
                    Label("这不是错题：做对的题默认不该收。仍要收录的话，把下面「错解」改成收藏它的原因再保存。",
                          systemImage: "checkmark.seal.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                        .fixedSize(horizontal: false, vertical: true)
                } else if !answered {
                    Label("图里没有识别到你的作答：错解留空，不替你编；「错因」里改成了本题的关键思路与易错点。",
                          systemImage: "minus.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !r.reasoning.isEmpty {
                    foldRow(title: "AI 识题时的思考过程（\(r.reasoning.count) 字）",
                            isOpen: $showAIFillThinking,
                            text: r.reasoning,
                            mono: false)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                LinearGradient(colors: [Color.purple.opacity(0.08), Color.indigo.opacity(0.05)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            )
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.purple.opacity(0.22), lineWidth: 0.8)
            }
        }
    }

    private func aiAnswerPreviewText(_ r: AIFillResult) -> String {
        var parts: [String] = []
        let a = r.answer.trimmingCharacters(in: .whitespacesAndNewlines)
        if !a.isEmpty { parts.append("**答案**：\(a)") }
        if !r.steps.isEmpty {
            parts.append(r.steps.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n"))
        }
        let n = r.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !n.isEmpty { parts.append("注：\(n)") }
        return parts.joined(separator: "\n\n")
    }

    /// AI 解答（答案 + 步骤 + 注）：随保存写入，详情页「AI 答案」直接可看、可追问
    @ViewBuilder
    private var aiAnswerSection: some View {
        if let r = prefill, r.aiAnswerRawJSON != nil {
            Section {
                ScrollView {
                    MarkdownText(text: aiAnswerPreviewText(r), fontSize: 13, lineSpacing: 3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 220)
                .padding(8)
                .background(Color.purple.opacity(0.05))
                .clipShape(RoundedRectangle(cornerRadius: 6))
            } header: {
                sectionTitle("AI 解答（答案 + 步骤）")
            } footer: {
                Text("随保存写入这道题：详情页「AI 答案」直接可看，可继续追问；不用再点「生成答案」。")
            }
        }
    }

    private var form: some View {
        Form {
            aiBanner
            Section {
                HStack {
                    Text("学科")
                    Spacer()
                    subjectButton
                }
                Picker("题型", selection: $questionType) {
                    ForEach(QuestionType.allCases) { t in
                        Text(t.rawValue).tag(t)
                    }
                }
                .pickerStyle(.segmented)
            } header: { sectionTitle("基本信息") }

            Section {
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $title)
                        .frame(minHeight: 64)
                        .font(.body)
                    if title.isEmpty {
                        Text("例如：二次函数最值；纯文字题也可以直接把整道题干粘进来，不用加图片")
                            .font(.body)
                            .foregroundStyle(.tertiary)
                            .padding(.top, 4)
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                    }
                }
                livePreview(title, fontSize: 14)
                ocrBar
                if let ocrError {
                    Label(ocrError, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if ocrText != nil || !ocrOptions.isEmpty {
                    ocrResultCard(ocrText ?? "")
                }
            } header: { sectionTitle("题目简述/题目内容") }

            Section("重要性") {
                ImportancePicker(level: $importance)
            }

            Section {
                DifficultyPicker(level: $difficulty)
            } header: { sectionTitle("难度") }

            Section("来源") {
                DatePicker("日期", selection: $sourceDate, displayedComponents: .date)
                TextField("来源说明（XXX）", text: $sourceXXX, prompt: Text("例如：周测、月考、课外班"))
                Picker("类型", selection: $sourceType) {
                    ForEach(SourceType.allCases) { t in
                        Text(t.rawValue).tag(t)
                    }
                }
            }

            Section("题目夹") {
                Picker("归档到", selection: $folderID) {
                    Text("（不归档）").tag(UUID?.none)
                    ForEach(folders) { f in
                        Label(f.name, systemImage: f.icon).tag(UUID?.some(f.id))
                    }
                }
            }

            Section {
                if workbooks.isEmpty {
                    Text("还没有练习册。到侧边栏「练习册 → 管理练习册…」里建一本。")
                        .font(.caption).foregroundStyle(.secondary)
                } else if chapters.isEmpty {
                    Text("练习册里还没有章节，到「管理练习册…」里加几节。")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    ChapterMultiPicker(workbooks: workbooks,
                                       chapters: chapters,
                                       selection: $chapterIDs,
                                       query: chapterQuery,
                                       subject: subject)
                }

                if aiMatchNote != nil {
                    matchResultBlock
                }
            } header: {
                HStack(spacing: 8) {
                    Text("练习册章节")
                    Spacer()
                    if !chapterIDs.isEmpty {
                        Text("已选 \(chapterIDs.count) 节")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Button {
                        Task { await runChapterMatch() }
                    } label: {
                        if aiMatching {
                            HStack(spacing: 5) {
                                ProgressView().controlSize(.mini)
                                Text("归类中…")
                            }
                        } else {
                            Label("AI 归类", systemImage: "sparkles")
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(aiMatching || !AIKeychain.hasKey || chapterMatchText.isEmpty || outlineIsEmpty)
                    .help(AIKeychain.hasKey
                          ? "把题目和这个学科的练习册目录一起发给模型，让它选章节（没有合适的就新建）"
                          : "先到「AI 设置…」里填 API Key")
                }
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("可以同时归到多本练习册、多个章节；点一下切换选中。")
                        .font(.caption)
                    if let aiMatchError {
                        Label(aiMatchError, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            Section {
                TextEditor(text: $reason)
                    .frame(minHeight: 48)
                    .font(.body)
                livePreview(reason)
            } header: { sectionTitle("错因") }

            if questionType == .choice {
                choiceSections
            } else {
                subjectiveSections
            }
            aiAnswerSection

            Section {
                imagePicker
            } header: {
                Text("题目图片")
            } footer: {
                Text("纯文字题目可以不加图片，题干写在上面「题目简述/题目内容」里即可。")
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - 学科

    private var subjectButton: some View {
        Button {
            showingSubjectPicker = true
        } label: {
            HStack(spacing: 7) {
                Image(systemName: SubjectMeta.icon(for: subject))
                    .foregroundStyle(SubjectMeta.color(for: subject))
                Text(subject.isEmpty ? "选择学科" : subject)
                    .foregroundStyle(.primary)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .font(.body)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(SubjectMeta.color(for: subject).opacity(0.13))
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("点开学科网格，按图标挑选")
    }

    // MARK: - 主观题

    @ViewBuilder
    private var subjectiveSections: some View {
        Section {
            TextEditor(text: $wrongSolution)
                .frame(minHeight: 56)
                .font(.body)
            livePreview(wrongSolution)
        } header: { sectionTitle("错解") }
        Section {
            TextEditor(text: $correctSolution)
                .frame(minHeight: 56)
                .font(.body)
            livePreview(correctSolution)
        } header: { sectionTitle("正解") }
        if !wrongSolution.isEmpty && !correctSolution.isEmpty
            && !MarkdownSyntax.looksRich(wrongSolution) && !MarkdownSyntax.looksRich(correctSolution) {
            Section("答案对比") {
                LineDiffView(lines: DiffEngine.lineDiff(old: wrongSolution, new: correctSolution))
                    .font(.body)
                    .padding(.vertical, 4)
            }
        }
    }

    // MARK: - 选择题

    @ViewBuilder
    private var choiceSections: some View {
        Section {
            ForEach(options.indices, id: \.self) { i in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 10) {
                        Text(DiffEngine.optionLetter(i))
                            .font(.subheadline.bold())
                            .frame(width: 22)
                            .foregroundStyle(.secondary)
                        TextField("选项内容（可直接写 Markdown / LaTeX，如 $x^2$）",
                                  text: $options[i], axis: .vertical)
                            .lineLimit(1...8)
                            .textFieldStyle(.roundedBorder)
                        Button {
                            toggleCorrect(i)
                        } label: {
                            Image(systemName: correctOptions.contains(i) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(.green)
                        }
                        .buttonStyle(.plain)
                        .help("标记为正确选项")
                        Button {
                            toggleUser(i)
                        } label: {
                            Image(systemName: userOptions.contains(i) ? "xmark.circle.fill" : "circle")
                                .foregroundStyle(.red)
                        }
                        .buttonStyle(.plain)
                        .help("标记为你的答案（错误的）")
                        Button {
                            removeOption(i)
                        } label: {
                            Image(systemName: "minus.circle")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("删除该选项")
                    }
                    livePreview(options[i], fontSize: 12)
                }
            }
            Button {
                options.append("")
            } label: {
                Label("添加选项", systemImage: "plus")
            }
        } header: {
            sectionTitle("选项与答案")
        } footer: {
            Text("绿 ✓ = 正确答案，红 ✗ = 你选的错误答案。单选/多选由正确选项数量自动判断。选项支持 Markdown / LaTeX（行内 $...$、独立 $$...$$），下方会实时预览。")
        }

        if !correctOptions.isEmpty || !userOptions.isEmpty {
            Section("答题卡") {
                AnswerCardView(options: options, correct: correctOptions, user: userOptions)
                    .padding(.vertical, 4)
            }
        }
    }

    // MARK: - 图片

    private var imagePicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(imageFileNames, id: \.self) { name in
                    imageThumb(name)
                }
                addButton
            }
            .padding(.vertical, 2)
        }
    }

    private func imageThumb(_ name: String) -> some View {
        ZStack(alignment: .topTrailing) {
            if let img = ImageStore.loadImage(named: name) {
                ZoomableImage(image: img, contentMode: .fill, size: CGSize(width: 88, height: 88))
            } else {
                RoundedRectangle(cornerRadius: 8)
                    .fill(.quaternary)
                    .frame(width: 88, height: 88)
            }
            Button {
                removeImage(name)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.white, .black.opacity(0.6))
            }
            .buttonStyle(.plain)
            .padding(4)
        }
    }

    private var addButton: some View {
        Button {
            showingImporter = true
        } label: {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5]))
                .foregroundStyle(.secondary)
                .frame(width: 88, height: 88)
                .overlay {
                    VStack(spacing: 4) {
                        Image(systemName: "photo.badge.plus")
                            .font(.title3)
                        Text("添加图片").font(.caption2)
                    }
                    .foregroundStyle(.secondary)
                }
        }
        .buttonStyle(.plain)
    }

    // MARK: - 行为

    /// 点缩略图上的 ✗：
    /// - 本次新加的图 → 立刻删磁盘文件，别留孤儿；
    /// - 题目原有的图 → 只从列表移除，保存时再删（取消编辑就还在）。
    private func removeImage(_ name: String) {
        imageFileNames.removeAll { $0 == name }
        if addedImageNames.remove(name) != nil {
            ImageStore.delete([name])
        }
    }

    private func toggleCorrect(_ i: Int) {
        if correctOptions.contains(i) { correctOptions.remove(i) } else { correctOptions.insert(i) }
    }

    private func toggleUser(_ i: Int) {
        if userOptions.contains(i) { userOptions.remove(i) } else { userOptions.insert(i) }
    }

    private func removeOption(_ i: Int) {
        options.remove(at: i)
        correctOptions = Set(correctOptions.filter { $0 != i }.map { $0 > i ? $0 - 1 : $0 })
        userOptions = Set(userOptions.filter { $0 != i }.map { $0 > i ? $0 - 1 : $0 })
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            for url in urls {
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                if let data = ImageStore.jpegData(from: url) {
                    let name = ImageStore.save(data: data)
                    imageFileNames.append(name)
                    addedImageNames.insert(name)
                }
            }
        case .failure(let error):
            print("导入图片失败：\(error)")
        }
    }

    private func save() {
        let trimmedSubject = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSubject.isEmpty else { return }
        subject = trimmedSubject

        let isChoice = questionType == .choice
        let opts = isChoice ? options : []
        let corr = isChoice ? Array(correctOptions).sorted() : []
        let usr = isChoice ? Array(userOptions).sorted() : []
        let imp = min(max(importance, 1), 5)
        // 学科换过的话，只保留仍适用于当前学科的章节
        let finalChapterIDs = chapterIDs.intersection(allowedChapterIDs).sorted { $0.uuidString < $1.uuidString }

        let saved: Mistake
        if let m = mistake {
            let removed = Set(m.imageFileNames).subtracting(imageFileNames)
            ImageStore.delete(Array(removed))
            m.subject = subject
            m.title = title
            m.reason = reason
            m.questionType = questionType.rawValue
            m.wrongSolution = wrongSolution
            m.correctSolution = correctSolution
            m.options = opts
            m.correctOptions = corr
            m.userOptions = usr
            m.importance = imp
            m.difficulty = difficulty.rawValue
            m.sourceXXX = sourceXXX
            m.sourceType = sourceType.rawValue
            m.sourceDate = sourceDate
            m.folderID = folderID
            m.chapterIDs = finalChapterIDs
            m.chapterID = nil          // 老字段清空，统一走数组
            m.workbookID = nil
            m.imageFileNames = imageFileNames
            saved = m
        } else {
            let m = Mistake(
                subject: subject,
                title: title,
                reason: reason,
                questionType: questionType,
                wrongSolution: wrongSolution,
                correctSolution: correctSolution,
                options: opts,
                correctOptions: corr,
                userOptions: usr,
                importance: imp,
                difficulty: difficulty,
                sourceXXX: sourceXXX,
                sourceType: sourceType,
                sourceDate: sourceDate,
                folderID: folderID,
                chapterIDs: finalChapterIDs,
                imageFileNames: imageFileNames
            )
            context.insert(m)
            saved = m
        }
        applyAIFill(to: saved)
        try? context.save()
        addedImageNames = []       // 已保存 → 新图归题目所有，不再是「本次编辑的临时图」
        aiCreatedIDs = []          // 已保存 → 这些新章节就归题目所有了，别再被撤销逻辑带走
        NotificationCenter.default.post(name: .mistakeDidSave, object: nil)
        onSaved?(saved)
        dismiss()
    }

    /// 「AI 错题」入口：把 AI 解答随保存写入题目（详情页「AI 答案」直接可看、可追问，不用再生成）
    private func applyAIFill(to m: Mistake) {
        guard let r = prefill, let raw = r.aiAnswerRawJSON, !raw.isEmpty else { return }
        m.aiRawJSON = raw
        m.aiState = "draft"
        m.aiModel = AISettings.load().model
        m.aiPromptVersion = AIService.promptVersion
        m.aiReasoning = r.reasoning.isEmpty ? nil : r.reasoning
        m.aiGeneratedAt = .now
        m.aiDetail = AISettings.load().detailLevel
        // 追问围绕旧答案：换了新答案就把旧聊天清掉
        m.aiChatJSON = nil
    }

    private func cancel() {
        // 新题：本次会话添加的全部图片；改题：只删本次新加、还没保存的图片（原有图保持不动）
        var toDelete = addedImageNames
        if mistake == nil { toDelete.formUnion(imageFileNames) }
        if !toDelete.isEmpty { ImageStore.delete(Array(toDelete)) }
        addedImageNames = []
        // 归类时顺手新建的章节不该留在库里（界面上没保存的编辑一律不算数）
        if !aiCreatedIDs.isEmpty {
            discardCreatedChapters()
            try? context.save()
        }
        dismiss()
    }

    // MARK: - AI 归类

    /// 题目 + 该学科目录一起发给模型，命中的直接勾上，缺的按它的提议新建
    private func runChapterMatch() async {
        guard !aiMatching else { return }
        let settings = AISettings.load()
        aiMatching = true
        aiMatchError = nil
        aiMatchNote = nil
        aiMatchReason = nil
        aiMatchReasoning = ""
        aiRawText = ""
        showMatchThinking = false
        showMatchRaw = false

        let entries = ChapterOutline.entries(workbooks: workbooks, chapters: chapters, subject: subject)
        guard !entries.isEmpty else {
            aiMatchError = "「\(subject)」下还没有练习册章节，先去「管理练习册…」建几节。"
            aiMatching = false
            return
        }
        guard !chapterMatchText.isEmpty else {
            aiMatchError = "先把题干写进去，模型得看着题目才知道归哪节。"
            aiMatching = false
            return
        }

        do {
            let result = try await AIService.matchChapters(text: chapterMatchText,
                                                          outline: ChapterOutline.text(entries),
                                                          settings: settings)
            // 视图已经关掉（.task 被取消）就别再往库里建章节
            guard !Task.isCancelled else {
                aiMatching = false
                return
            }
            let outcome = ChapterMatchPlan.apply(result.match,
                                                 entries: entries,
                                                 workbooks: workbooks,
                                                 chapters: chapters,
                                                 context: context)
            aiUndoSelection = chapterIDs
            chapterIDs.formUnion(outcome.chapterIDs)
            aiCreatedIDs.append(contentsOf: outcome.createdChapterIDs)
            aiMatchNote = outcome.summary
            aiMatchReason = result.match.reason
            aiMatchReasoning = result.reasoning
            aiRawText = result.raw
            // 模型给了思考过程就默认展开，省一次点击
            showMatchThinking = !result.reasoning.isEmpty
            try? context.save()
        } catch {
            aiMatchError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        aiMatching = false
    }

    private func undoChapterMatch() {
        if let snapshot = aiUndoSelection { chapterIDs = snapshot }
        discardCreatedChapters()
        aiUndoSelection = nil
        aiMatchNote = nil
        aiMatchReason = nil
        aiMatchError = nil
        aiMatchReasoning = ""
        aiRawText = ""
        try? context.save()
    }

    /// 删掉本次归类新建的章节。按 id 重新取一遍，避免 @Query 还没刷新时漏删
    private func discardCreatedChapters() {
        guard !aiCreatedIDs.isEmpty else { return }
        let ids = Set(aiCreatedIDs)
        let all = (try? context.fetch(FetchDescriptor<WorkbookChapter>())) ?? []
        for chapter in all where ids.contains(chapter.id) {
            context.delete(chapter)
        }
        aiCreatedIDs = []
    }
}

// MARK: - 学科网格选择窗口

struct SubjectPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var subject: String

    @State private var query = ""
    @State private var customName = ""

    private let columns = [GridItem(.adaptive(minimum: 92), spacing: 10)]

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 按分组过滤后的学科；搜索时忽略空分组
    private var groups: [(name: String, items: [SubjectInfo])] {
        let q = trimmedQuery
        return SubjectMeta.groups.compactMap { g in
            let items = q.isEmpty ? g.subjects : g.subjects.filter { $0.name.localizedCaseInsensitiveContains(q) }
            return items.isEmpty ? nil : (g.name, items)
        }
    }

    private var totalShown: Int {
        groups.reduce(0) { $0 + $1.items.count }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(groups, id: \.name) { group in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(group.name)
                                .font(.caption.bold())
                                .foregroundStyle(.secondary)
                            LazyVGrid(columns: columns, spacing: 10) {
                                ForEach(group.items) { s in
                                    tile(s)
                                }
                            }
                        }
                    }
                    if totalShown == 0 {
                        VStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .font(.title2)
                                .foregroundStyle(.secondary)
                            Text("没有匹配「\(trimmedQuery)」的学科，可以直接用下面自定义")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 30)
                    }
                }
                .padding(18)
            }
            Divider()
            footer
        }
        .frame(width: 660, height: 640)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Text("选择学科")
                .font(.title3.bold())
            Spacer()
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("搜索学科", text: $query)
                    .textFieldStyle(.plain)
                    .frame(width: 150)
                if !query.isEmpty {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(.quaternary.opacity(0.5), in: Capsule())

            Button("关闭") { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(16)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Image(systemName: "square.and.pencil")
                .foregroundStyle(.secondary)
            TextField("自定义学科名（如「生物竞赛」）", text: $customName)
                .textFieldStyle(.roundedBorder)
                .onSubmit { applyCustom() }
            Button("使用") { applyCustom() }
                .disabled(customName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(16)
    }

    private func tile(_ s: SubjectInfo) -> some View {
        let color = SubjectMeta.color(for: s.name)
        let selected = s.name == subject
        return Button {
            subject = s.name
            dismiss()
        } label: {
            VStack(spacing: 6) {
                Image(systemName: s.icon)
                    .font(.system(size: 17))
                    .foregroundStyle(color)
                    .frame(width: 34, height: 34)
                    .background(color.opacity(0.16), in: RoundedRectangle(cornerRadius: 9))
                Text(s.name)
                    .font(.caption)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(selected ? color.opacity(0.14) : Color.secondary.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(selected ? color : Color.clear, lineWidth: 1.6)
            )
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(color)
                        .padding(4)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(s.name)
    }

    private func applyCustom() {
        let name = customName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        subject = name
        dismiss()
    }
}

// MARK: - 难度选择器（XXXE → XXXH，九档）

struct DifficultyPicker: View {
    @Binding var level: Difficulty

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 4) {
                ForEach(Difficulty.allCases) { d in
                    Button {
                        level = d
                    } label: {
                        Text(d.code)
                            .font(.system(size: 11, weight: level == d ? .bold : .medium, design: .rounded))
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(level == d ? d.color.opacity(0.16) : Color.secondary.opacity(0.07))
                            .foregroundStyle(level == d ? d.color : Color.secondary)
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                            .overlay(
                                RoundedRectangle(cornerRadius: 7)
                                    .strokeBorder(level == d ? d.color.opacity(0.6) : Color.clear, lineWidth: 1.5)
                            )
                    }
                    .buttonStyle(.plain)
                    .help("\(d.code) · \(d.name)")
                }
            }

            // 色阶条 + 游标：九档深浅一眼看清
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    LinearGradient(colors: Difficulty.allCases.map(\.color),
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(height: 4)
                        .clipShape(Capsule())
                        .opacity(0.9)
                    Circle()
                        .fill(Color(nsColor: .controlBackgroundColor))
                        .overlay(Circle().strokeBorder(level.color, lineWidth: 2))
                        .frame(width: 11, height: 11)
                        .offset(x: level.ratio * max(0, geo.size.width - 11))
                }
                .frame(maxHeight: .infinity, alignment: .center)
            }
            .frame(height: 13)

            HStack {
                Text("XXXE 最易").font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Text(level.fullText)
                    .font(.caption.bold())
                    .foregroundStyle(level.color)
                Spacer()
                Text("XXXH 最难").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

// MARK: - 重要性选择器（! ~ !!!!!）

struct ImportancePicker: View {
    @Binding var level: Int
    var body: some View {
        HStack(spacing: 10) {
            ForEach(1...5, id: \.self) { l in
                Button {
                    level = l
                } label: {
                    VStack(spacing: 3) {
                        Text(String(repeating: "!", count: l))
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .foregroundStyle(level == l ? Color.red : Color.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(level == l ? Color.red.opacity(0.12) : Color.clear)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(level == l ? Color.red.opacity(0.55) : Color.clear, lineWidth: 1.5)
                    )
                }
                .buttonStyle(.plain)
                .help("重要程度 \(l)/5")
            }
        }
    }
}
