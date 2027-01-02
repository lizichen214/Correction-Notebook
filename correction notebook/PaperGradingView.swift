import SwiftUI
import SwiftData
import AppKit
import UniformTypeIdentifiers

// MARK: - 试卷批改（V5 主推）

struct PaperGradingView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Paper.createdAt, order: .reverse) private var papers: [Paper]

    private enum Mode { case new, existing }
    @State private var mode: Mode = .new
    @State private var selectedPaperID: UUID?

    // 新建批改草稿
    @State private var draftImages: [String] = []
    @State private var draftTitle = ""
    @State private var draftSubject = "数学"
    @State private var draftSourceType: SourceType = .homework
    @State private var draftDate = Date()
    /// 给 AI 的额外要求（选填，只用于本次整卷批改）
    @State private var draftRequirement = ""
    @State private var showingImporter = false
    @State private var showingSubjectPicker = false

    // 批改状态
    @State private var grading = false
    @State private var gradingStartedAt = Date()
    @State private var gradeError: String?
    @State private var sidebarDeleteTarget: Paper?

    private var sidebarDeleteAlert: Binding<Bool> {
        Binding(get: { sidebarDeleteTarget != nil },
                set: { if !$0 { sidebarDeleteTarget = nil } })
    }

    private var selectedPaper: Paper? {
        guard let id = selectedPaperID else { return papers.first }
        return papers.first { $0.id == id } ?? papers.first
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                sidebar
                    .frame(width: 250)
                Divider()
                mainArea
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 1080, idealWidth: 1120, minHeight: 720, idealHeight: 800)
        .fileImporter(isPresented: $showingImporter,
                      allowedContentTypes: [.image],
                      allowsMultipleSelection: true) { result in
            handleImport(result)
        }
        .sheet(isPresented: $showingSubjectPicker) {
            SubjectPickerSheet(subject: $draftSubject)
        }
        .alert("删除这份试卷记录？", isPresented: sidebarDeleteAlert) {
            Button("删除", role: .destructive) {
                if let p = sidebarDeleteTarget { deletePaper(p) }
                sidebarDeleteTarget = nil
            }
            Button("取消", role: .cancel) { sidebarDeleteTarget = nil }
        } message: {
            Text("原卷图片和批改结果会被删除；已经加入错题本的题目会保留在错题本里。")
        }
        .onDisappear { cleanupDraftIfNeeded() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.viewfinder")
                .font(.title2)
                .foregroundStyle(.tint)
            Text("试卷批改")
                .font(.title2.bold())
            Text("整张卷子 / 整篇作业上传，自动识别作答、逐题判分")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Button("关闭") { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(16)
    }

    // MARK: 左侧：新建 + 历史记录

    private var sidebar: some View {
        VStack(spacing: 0) {
            Button {
                mode = .new
                gradeError = nil
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "plus.circle.fill")
                    Text("新建批改")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                }
                .padding(10)
                .frame(maxWidth: .infinity)
                .background(mode == .new ? Color.accentColor.opacity(0.14) : Color.secondary.opacity(0.06))
                .foregroundStyle(mode == .new ? Color.accentColor : Color.primary)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .padding(10)
            .disabled(grading)

            Divider()

            if papers.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "tray")
                        .font(.title2)
                        .foregroundStyle(.tertiary)
                    Text("还没有批改记录")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("右侧新建一次批改后，记录会出现在这里，可随时回看或删除。")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                }
                .padding(16)
                Spacer()
            } else {
                Text("记录（\(papers.count)）")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                    .padding(.bottom, 4)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(papers) { p in
                            paperRow(p)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                }
            }
        }
        .background(Color.secondary.opacity(0.03))
    }

    private func paperRow(_ p: Paper) -> some View {
        let isActive = mode == .existing && selectedPaper?.id == p.id
        let payload = p.payload
        let wrongCount = p.wrongIndices.count
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(p.title.isEmpty ? "未命名试卷" : p.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text(p.subject).font(.caption2).foregroundStyle(.secondary)
                    if let payload {
                        Text("· \(PaperFormat.num(payload.totalScore))/\(PaperFormat.num(payload.fullScore)) 分")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                        if wrongCount > 0 {
                            Text("· 错 \(wrongCount)")
                                .font(.caption2)
                                .foregroundStyle(.red)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            Button {
                sidebarDeleteTarget = p
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("删除这份记录（连同原卷图片）")
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isActive ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle())
        .onTapGesture {
            guard !grading else { return }
            selectedPaperID = p.id
            mode = .existing
            gradeError = nil
        }
        .contextMenu {
            Button("删除记录", role: .destructive) { sidebarDeleteTarget = p }
        }
    }

    // MARK: 右侧主体

    @ViewBuilder
    private var mainArea: some View {
        if grading {
            gradingView
        } else if mode == .new {
            newDraftForm
        } else if let p = selectedPaper {
            PaperDetailView(paper: p) {
                selectedPaperID = papers.first(where: { $0.id != p.id })?.id
                mode = papers.contains(where: { $0.id != p.id }) ? .existing : .new
            }
            .id(p.id)
        } else {
            newDraftForm
        }
    }

    private var gradingView: some View {
        VStack(spacing: 16) {
            Spacer()
            ProgressView()
                .scaleEffect(1.4)
            Text("正在识别卷面并逐题批改…")
                .font(.title3.bold())
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                let elapsed = max(0, Int(ctx.date.timeIntervalSince(gradingStartedAt)))
                Text("已等待 \(elapsed / 60) 分 \(elapsed % 60) 秒")
                    .font(.system(size: 13, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 6) {
                Label("整卷识别比较慢：模型要看完 \(draftImages.count) 页图片，再逐题识别、判分、写错因分析。", systemImage: "hourglass")
                Label("带思考过程的视觉模型通常 1~3 分钟；最长会等 7 分钟。", systemImage: "clock")
                Label("请别关窗口；结果出来后会自动保存为一条记录。", systemImage: "tray.and.arrow.down")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(14)
            .background(Color.secondary.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    // MARK: 新建草稿

    private var newDraftForm: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let gradeError {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("批改失败", systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline.bold())
                            .foregroundStyle(.orange)
                        Text(gradeError)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.07))
                    .clipShape(RoundedRectangle(cornerRadius: 9))
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("基本信息").font(.headline)

                    HStack(spacing: 10) {
                        Text("标题").frame(width: 52, alignment: .leading).font(.caption).foregroundStyle(.secondary)
                        TextField("例如：数学第 3 章作业（留空自动命名）", text: $draftTitle)
                            .textFieldStyle(.roundedBorder)
                    }

                    HStack(spacing: 10) {
                        Text("学科").frame(width: 52, alignment: .leading).font(.caption).foregroundStyle(.secondary)
                        Button {
                            showingSubjectPicker = true
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: SubjectMeta.icon(for: draftSubject))
                                    .foregroundStyle(SubjectMeta.color(for: draftSubject))
                                Text(draftSubject)
                                Image(systemName: "chevron.down").font(.caption2).foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(SubjectMeta.color(for: draftSubject).opacity(0.12))
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                        }
                        .buttonStyle(.plain)
                        Spacer()
                    }

                    HStack(spacing: 10) {
                        Text("来源").frame(width: 52, alignment: .leading).font(.caption).foregroundStyle(.secondary)
                        Picker("来源", selection: $draftSourceType) {
                            ForEach(SourceType.allCases) { t in
                                Text(t.rawValue).tag(t)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 150)
                        DatePicker("日期", selection: $draftDate, displayedComponents: .date)
                            .labelsHidden()
                        Spacer()
                    }
                }
                .padding(14)
                .background(Color.secondary.opacity(0.04))
                .clipShape(RoundedRectangle(cornerRadius: 10))

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("试卷 / 作业图片").font(.headline)
                        Text("\(draftImages.count)/9 页")
                            .font(.caption)
                            .foregroundStyle(draftImages.isEmpty ? .orange : .secondary)
                        Spacer()
                        Button {
                            showingImporter = true
                        } label: {
                            Label("选择图片…", systemImage: "photo.badge.plus")
                        }
                        .disabled(draftImages.count >= 9)
                    }
                    if draftImages.isEmpty {
                        Button {
                            showingImporter = true
                        } label: {
                            VStack(spacing: 8) {
                                Image(systemName: "doc.viewfinder")
                                    .font(.system(size: 34))
                                    .foregroundStyle(.secondary)
                                Text("点这里上传整张卷子 / 整篇作业（可多张，最多 9 页）")
                                    .font(.subheadline)
                                Text("每页拍全：题目、你的手写作答都要在画面里，尽量清晰、别歪斜")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 28)
                            .background(Color.secondary.opacity(0.05))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6]))
                                    .foregroundStyle(.quaternary)
                            )
                        }
                        .buttonStyle(.plain)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(draftImages, id: \.self) { name in
                                    draftThumb(name)
                                }
                                Button {
                                    showingImporter = true
                                } label: {
                                    RoundedRectangle(cornerRadius: 8)
                                        .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5]))
                                        .foregroundStyle(.secondary)
                                        .frame(width: 92, height: 92)
                                        .overlay {
                                            VStack(spacing: 3) {
                                                Image(systemName: "plus")
                                                Text("加页").font(.caption2)
                                            }
                                            .foregroundStyle(.secondary)
                                        }
                                }
                                .buttonStyle(.plain)
                                .disabled(draftImages.count >= 9)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
                .padding(14)
                .background(Color.secondary.opacity(0.04))
                .clipShape(RoundedRectangle(cornerRadius: 10))

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Text("给 AI 的额外要求").font(.headline)
                        Text("选填").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                    }
                    ZStack(alignment: .topLeading) {
                        if draftRequirement.isEmpty {
                            Text("例如：作文按中考评分标准；第 18 题只写答案不给过程分；这次只看错题，对题不用分析……")
                                .font(.body)
                                .foregroundStyle(.tertiary)
                                .padding(.top, 8)
                                .padding(.leading, 5)
                                .allowsHitTesting(false)
                        }
                        TextEditor(text: $draftRequirement)
                            .font(.body)
                            .frame(minHeight: 64, maxHeight: 96)
                            .scrollContentBackground(.hidden)
                    }
                    .padding(6)
                    .background(Color.secondary.opacity(0.05))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(Color.secondary.opacity(0.18), lineWidth: 0.8)
                    )
                    Text("会随这次批改一起发给 AI（只影响判分/分析，不改变输出格式）；批改成功后自动清空。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(14)
                .background(Color.secondary.opacity(0.04))
                .clipShape(RoundedRectangle(cornerRadius: 10))

                HStack(spacing: 10) {
                    Button {
                        startGrading()
                    } label: {
                        Label("开始识别并批改", systemImage: "wand.and.stars")
                            .frame(minWidth: 150)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(draftImages.isEmpty || grading)
                    if !AIKeychain.hasKey {
                        Text("还没填 API Key，先去「AI 设置…」")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    } else {
                        let settings = AISettings.load()
                        Text("将发送 \(draftImages.count) 张图（长边 2000·JPEG），需要支持图像输入的模型 · \(AIQuota.summary(limit: settings.dailyLimit))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(20)
        }
    }

    private func draftThumb(_ name: String) -> some View {
        ZStack(alignment: .topTrailing) {
            if let img = ImageStore.loadImage(named: name) {
                ZoomableImage(image: img, contentMode: .fill, size: CGSize(width: 92, height: 92))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            } else {
                RoundedRectangle(cornerRadius: 8)
                    .fill(.quaternary)
                    .frame(width: 92, height: 92)
            }
            Button {
                if let idx = draftImages.firstIndex(of: name) {
                    draftImages.remove(at: idx)
                    ImageStore.delete([name])
                }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.white, .black.opacity(0.6))
            }
            .buttonStyle(.plain)
            .padding(4)
        }
    }

    // MARK: 行为

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            for url in urls {
                guard draftImages.count < 9 else { break }
                let accessed = url.startAccessingSecurityScopedResource()
                defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                if let data = ImageStore.jpegData(from: url) {
                    draftImages.append(ImageStore.save(data: data))
                }
            }
        case .failure(let error):
            gradeError = "导入图片失败：\(error.localizedDescription)"
        }
    }

    private func startGrading() {
        gradeError = nil
        guard !draftImages.isEmpty else { return }
        let settings = AISettings.load()
        guard AIKeychain.hasKey else {
            gradeError = "还没有填写 API Key：先到「AI 设置…」里填好再批改。"
            return
        }
        guard AIQuota.remaining(limit: settings.dailyLimit) > 0 else {
            gradeError = "今日 AI 额度已用完（\(settings.dailyLimit) 次/天），明天自动重置，或到「AI 设置…」里调高上限。"
            return
        }

        grading = true
        gradingStartedAt = Date()
        let images = draftImages
        let subject = draftSubject
        let titleInput = draftTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let sourceType = draftSourceType
        let date = draftDate
        let requirement = draftRequirement.trimmingCharacters(in: .whitespacesAndNewlines)

        Task { @MainActor in
            defer { grading = false }
            do {
                let result = try await AIService.gradePaper(imageFileNames: images,
                                                            subject: subject,
                                                            extraRequirement: requirement,
                                                            settings: settings)
                let payloadData = try JSONEncoder().encode(result.payload)
                guard let payloadJSON = String(data: payloadData, encoding: .utf8) else {
                    gradeError = "批改结果编码失败，请重试。"
                    return
                }
                let title = titleInput.isEmpty ? defaultTitle(subject: subject, type: sourceType, date: date) : titleInput
                let paper = Paper(title: title,
                                  subject: subject,
                                  sourceType: sourceType,
                                  sourceDate: date,
                                  imageFileNames: images,
                                  payloadJSON: payloadJSON,
                                  model: settings.model)
                paper.gradedAt = .now
                context.insert(paper)
                try? context.save()

                // 图片所有权转给记录，草稿清空
                draftImages = []
                draftTitle = ""
                draftRequirement = ""
                gradeError = nil
                selectedPaperID = paper.id
                mode = .existing
            } catch {
                gradeError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    private func defaultTitle(subject: String, type: SourceType, date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "MM-dd"
        return "\(subject)\(type.rawValue) \(f.string(from: date))"
    }

    /// 关闭窗口时：草稿图片没转成记录就清掉，别留孤儿文件
    private func cleanupDraftIfNeeded() {
        guard !grading, !draftImages.isEmpty else { return }
        ImageStore.delete(draftImages)
        draftImages = []
    }

    private func deletePaper(_ p: Paper) {
        ImageStore.delete(p.imageFileNames)
        context.delete(p)
        try? context.save()
        if selectedPaperID == p.id { selectedPaperID = nil }
        if mode == .existing && papers.count <= 1 { mode = .new }
    }
}

// MARK: - 单份试卷批改结果

struct PaperDetailView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Folder.createdAt) private var folders: [Folder]
    @Bindable var paper: Paper
    var onDeleted: () -> Void = {}

    @State private var selectedIndex = 0
    @State private var showingDeleteConfirm = false
    @State private var actionMessage: String?
    @State private var messageTask: Task<Void, Never>?
    // 批改后追问
    @State private var chatMessages: [AIChatMessage] = []
    @State private var chatInput = ""
    @State private var chatSending = false
    @State private var chatError: String?

    init(paper: Paper, onDeleted: @escaping () -> Void = {}) {
        self.paper = paper
        self.onDeleted = onDeleted
        let qs = paper.payload?.questions ?? []
        let firstWrong = qs.firstIndex(where: { !$0.correct }) ?? 0
        _selectedIndex = State(initialValue: firstWrong)
    }

    private var payload: PaperPayload? { paper.payload }

    var body: some View {
        if let payload {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    hero(payload)
                    scoreStrip(payload)
                    if !payload.summary.isEmpty { summaryCard(payload.summary) }
                    questionCard(payload)
                    actionBar(payload)
                    followUpSection(payload)
                    originalImages
                }
                .padding(20)
            }
            .onAppear { chatMessages = AIChatLog.decode(paper.chatJSON) }
            .alert("删除这份试卷记录？", isPresented: $showingDeleteConfirm) {
                Button("删除", role: .destructive) { deletePaper() }
                Button("取消", role: .cancel) {}
            } message: {
                Text("原卷图片和批改结果会被删除；已经加入错题本的题目会保留在错题本里。")
            }
        } else {
            VStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.title)
                    .foregroundStyle(.orange)
                Text("这份记录的数据无法读取")
                    .font(.headline)
                Button("删除记录", role: .destructive) { deletePaper() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: 头部概览

    private func hero(_ payload: PaperPayload) -> some View {
        let correctCount = payload.questions.filter(\.correct).count
        let wrongCount = payload.questions.count - correctCount
        let pct = payload.fullScore > 0 ? Int((payload.totalScore / payload.fullScore * 100).rounded()) : 0
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(paper.title.isEmpty ? "未命名试卷" : paper.title)
                        .font(.title3.bold())
                    HStack(spacing: 6) {
                        HStack(spacing: 4) {
                            Image(systemName: SubjectMeta.icon(for: paper.subject))
                            Text(paper.subject)
                        }
                        .font(.caption)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(SubjectMeta.color(for: paper.subject).opacity(0.14))
                        .foregroundStyle(SubjectMeta.color(for: paper.subject))
                        .clipShape(Capsule())
                        Text(paper.sourceTypeValue.rawValue).font(.caption).foregroundStyle(.secondary)
                        Text(Self.dateFormatter.string(from: paper.effectiveDate))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("共 \(payload.questions.count) 题 · 对 \(correctCount) · 错 \(wrongCount)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(PaperFormat.num(payload.totalScore))
                            .font(.system(size: 32, weight: .bold, design: .rounded))
                            .foregroundStyle(scoreColor(pct))
                        Text("/ \(PaperFormat.num(payload.fullScore))")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Text("得分 · \(pct)%")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Divider()
            HStack(spacing: 8) {
                Spacer()
                Button(role: .destructive) {
                    showingDeleteConfirm = true
                } label: {
                    Label("删除这份记录", systemImage: "trash")
                }
                .controlSize(.small)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func scoreColor(_ pct: Int) -> Color {
        if pct >= 80 { return .green }
        if pct >= 60 { return .orange }
        return .red
    }

    // MARK: 小分条

    private func scoreStrip(_ payload: PaperPayload) -> some View {
        let linked = paper.linkedMap
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "list.number")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("小分条")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
                Text("点任意一题查看该题详情、作答对比与错因分析")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Spacer()
            }
            // 矩阵排布：按内容宽度自动换行，铺满整行；题号再长也不截断
            ChipFlowLayout(spacing: 8) {
                ForEach(Array(payload.questions.enumerated()), id: \.offset) { idx, q in
                    scoreChip(idx: idx, q: q, linked: linked[idx] != nil)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func scoreChip(idx: Int, q: PaperQuestionResult, linked: Bool) -> some View {
        let isSelected = idx == selectedIndex
        let tint: Color = q.correct ? .green : (q.score > 0 ? .orange : .red)
        return Button {
            selectedIndex = idx
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text("第 \(q.number) 题")
                        .font(.system(size: 11.5, weight: .bold))
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Image(systemName: q.correct ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .font(.system(size: 10.5))
                }
                .foregroundStyle(tint)
                HStack(spacing: 4) {
                    Text(q.scoreText)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    if linked {
                        Image(systemName: "book.closed.fill")
                            .font(.system(size: 9))
                            .foregroundStyle(.purple)
                            .help("已加入错题本")
                    }
                    // 难度直接挂在小分条上（点开详情前就能看到每题难度）
                    if let d = q.difficultyLevel {
                        DifficultyChip(level: d, compact: true, showName: false)
                    }
                }
                .foregroundStyle(.secondary)
            }
            .frame(minWidth: 88, alignment: .leading)
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .background(tint.opacity(isSelected ? 0.2 : 0.08))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(tint.opacity(isSelected ? 0.9 : 0.25), lineWidth: isSelected ? 1.6 : 0.8)
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: 总评

    private func summaryCard(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "text.quote").font(.caption).foregroundStyle(.secondary)
                Text("整体评价").font(.caption.bold()).foregroundStyle(.secondary)
            }
            MarkdownText(text: text, fontSize: 13)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 9))
    }

    // MARK: 单题详情

    @ViewBuilder
    private func questionCard(_ payload: PaperPayload) -> some View {
        let qs = payload.questions
        if !qs.isEmpty {
            let idx = min(max(selectedIndex, 0), qs.count - 1)
            let q = qs[idx]
            let linked = paper.linkedMap[idx] != nil
            VStack(alignment: .leading, spacing: 12) {
                // 标题行
                HStack(spacing: 8) {
                    Text("第 \(q.number) 题")
                        .font(.title3.bold())
                    Text(q.isChoice ? "选择题" : "主观题")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.1))
                        .clipShape(Capsule())
                    if let d = q.difficultyLevel {
                        DifficultyChip(level: d, compact: true)
                    }
                    Spacer()
                    Label(q.correct ? "正确" : "错误", systemImage: q.correct ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .font(.caption.bold())
                        .foregroundStyle(q.correct ? .green : .red)
                    Text(q.scoreText)
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(q.correct ? .green : (q.score > 0 ? .orange : .red))
                }

                // 题干
                MarkdownText(text: q.title.isEmpty ? "（题干为空）" : q.title, fontSize: 15, lineSpacing: 4)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.05))
                    .clipShape(RoundedRectangle(cornerRadius: 9))

                if q.isChoice {
                    choiceBlock(q)
                } else {
                    subjectiveBlock(q)
                }

                // 错因分析
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 5) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(q.correct ? Color.secondary : Color.red)
                        Text(q.correct ? "点评" : "错因分析")
                            .font(.headline)
                            .foregroundStyle(q.correct ? Color.secondary : Color.red)
                    }
                    MarkdownText(text: q.analysis.isEmpty ? "（无）" : q.analysis, fontSize: 13, lineSpacing: 3)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background((q.correct ? Color.secondary : Color.red).opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }

                // 单题操作
                if !q.correct {
                    HStack(spacing: 10) {
                        Spacer()
                        if linked {
                            Label("已加入错题本", systemImage: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.green)
                        } else {
                            Button {
                                addMistakes(indices: [idx], folderID: nil)
                            } label: {
                                Label("把这道题加入错题本", systemImage: "plus.circle")
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    }
                }
            }
            .padding(14)
            .background(Color.secondary.opacity(0.03))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.quaternary, lineWidth: 0.8))
        }
    }

    private func letters(_ indices: [Int]) -> String {
        indices.sorted().map { DiffEngine.optionLetter($0) }.joined(separator: "、")
    }

    private func choiceBlock(_ q: PaperQuestionResult) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if q.options.isEmpty {
                Text("（没有识别到选项）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                AnswerCardView(options: q.options,
                               correct: Set(q.correctOptions),
                               user: Set(q.studentOptions))
            }
            HStack(spacing: 16) {
                HStack(spacing: 5) {
                    Text("正确答案").font(.caption).foregroundStyle(.secondary)
                    Text(q.correctOptions.isEmpty ? "—" : letters(q.correctOptions))
                        .font(.caption.bold())
                        .foregroundStyle(.green)
                }
                HStack(spacing: 5) {
                    Text("你的答案").font(.caption).foregroundStyle(.secondary)
                    Text(q.studentOptions.isEmpty ? "未作答" : letters(q.studentOptions))
                        .font(.caption.bold())
                        .foregroundStyle(q.correct ? Color.green : Color.red)
                }
                Spacer()
            }
        }
    }

    private func subjectiveBlock(_ q: PaperQuestionResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                Text("你的作答").font(.caption.bold()).foregroundStyle(.secondary)
                MarkdownText(text: q.studentAnswer.isEmpty ? "（未作答 / 空白）" : q.studentAnswer,
                             fontSize: 13, lineSpacing: 3)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.accentColor.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            if !q.diff.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text("作答对比").font(.caption.bold()).foregroundStyle(.secondary)
                        Text("加粗 = 答对保留").font(.caption2).foregroundStyle(.secondary)
                        Text("蓝 = 亮点").font(.caption2).foregroundStyle(.blue)
                        Text("绿 = 应补充").font(.caption2).foregroundStyle(.green)
                        Text("红删线 = 应删去").font(.caption2).foregroundStyle(.red)
                    }
                    PaperDiffTextView(segments: q.diff)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.secondary.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("参考答案").font(.caption.bold()).foregroundStyle(.green)
                MarkdownText(text: q.referenceAnswer.isEmpty ? "（无）" : q.referenceAnswer,
                             fontSize: 13, lineSpacing: 3)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.green.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    // MARK: 底部批量操作

    private var unlinkedWrongIndices: [Int] {
        let linked = paper.linkedMap
        return paper.wrongIndices.filter { linked[$0] == nil }
    }

    private func actionBar(_ payload: PaperPayload) -> some View {
        let pending = unlinkedWrongIndices
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(pending.isEmpty ? "所有错题都已加入错题本" : "还有 \(pending.count) 道错题未加入错题本")
                        .font(.subheadline.bold())
                        .foregroundStyle(pending.isEmpty ? .green : .primary)
                    Text("加入后会自动填好学科、题目、正解/错解、错因、难度与日期。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    addMistakes(indices: pending, folderID: nil)
                } label: {
                    Label("全部加入错题本", systemImage: "plus.rectangle.on.folder")
                }
                .buttonStyle(.borderedProminent)
                .disabled(pending.isEmpty)

                Menu {
                    if folders.isEmpty {
                        Button("还没有题目夹，新建一个并放入") { createFolderAndAdd(pending) }
                    } else {
                        Section("加入已有题目夹") {
                            ForEach(folders) { f in
                                Button {
                                    addMistakes(indices: pending, folderID: f.id)
                                } label: {
                                    Label(f.name, systemImage: f.icon)
                                }
                            }
                        }
                        Divider()
                        Button {
                            createFolderAndAdd(pending)
                        } label: {
                            Label("新建题目夹「\(paper.title.isEmpty ? "试卷错题" : paper.title)」并放入", systemImage: "folder.badge.plus")
                        }
                    }
                } label: {
                    Label("一键进入题目夹", systemImage: "folder.badge.plus")
                }
                .disabled(pending.isEmpty)
            }
            if let actionMessage {
                Label(actionMessage, systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    // MARK: 批改后追问

    private func followUpSection(_ payload: PaperPayload) -> some View {
        let idx = payload.questions.isEmpty ? nil : min(max(selectedIndex, 0), payload.questions.count - 1)
        let focusLabel = idx == nil
            ? "当前上下文：整卷结果"
            : "当前上下文：整卷结果 + 第 \(payload.questions[idx!].number) 题详情"
        let placeholder = idx == nil
            ? "就这份卷子继续提问…"
            : "接着问，比如：第 \(payload.questions[idx!].number) 题为什么扣分？"
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles").foregroundStyle(.purple)
                Text("追问 AI").font(.headline)
                Text(focusLabel).font(.caption2).foregroundStyle(.secondary)
                Spacer()
                if !chatMessages.isEmpty {
                    Button("清空追问", role: .destructive) { clearChat() }
                        .buttonStyle(.link)
                        .font(.caption2)
                        .help("只删追问记录，批改结果保留")
                }
            }
            if chatMessages.isEmpty {
                Text("批改结果或某道题的错因没看懂，可以在这里接着问；会带上整卷得分、当前这题的作答/参考/错因，以及之前的对话。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(chatMessages) { message in
                        AIChatMessageRow(message: message, onDelete: { deleteChatMessage(message.id) })
                    }
                }
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField(placeholder, text: $chatInput, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...4)
                    .font(.system(size: 12.5))
                    .disabled(chatSending)
                    .onSubmit { Task { await sendFollowUp(payload) } }
                Button {
                    Task { await sendFollowUp(payload) }
                } label: {
                    if chatSending {
                        HStack(spacing: 4) {
                            ProgressView().controlSize(.mini)
                            Text("回复中")
                        }
                    } else {
                        Text("发送")
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(chatSending || chatInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if chatSending {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("AI 正在回复…（推理模型可能要 10–40 秒）")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            if let chatError {
                Label(chatError, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.purple.opacity(0.03))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.purple.opacity(0.15), lineWidth: 0.8))
    }

    private func deleteChatMessage(_ id: UUID) {
        chatMessages.removeAll { $0.id == id }
        paper.chatJSON = AIChatLog.encode(chatMessages)
        try? context.save()
    }

    private func clearChat() {
        chatMessages = []
        paper.chatJSON = nil
        chatError = nil
        try? context.save()
    }

    private func sendFollowUp(_ payload: PaperPayload) async {
        let question = chatInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !chatSending else { return }
        let settings = AISettings.load()
        guard AIKeychain.hasKey else {
            chatError = "还没有填写 API Key：先到「AI 设置…」里填好再追问。"
            return
        }
        guard AIQuota.remaining(limit: settings.dailyLimit) > 0 else {
            chatError = "今日 AI 额度已用完（\(settings.dailyLimit) 次/天），明天自动重置，或到「AI 设置…」里调高上限。"
            return
        }
        chatSending = true
        chatError = nil
        let history = chatMessages
        let idx = payload.questions.isEmpty ? nil : min(max(selectedIndex, 0), payload.questions.count - 1)
        // 失败不落库：问题留在输入框里，重试不会把同一句话发两遍
        do {
            let reply = try await AIService.paperFollowUp(paper: paper, focusIndex: idx,
                                                          history: history, question: question,
                                                          settings: settings)
            var list = history
            list.append(AIChatMessage(role: "user", text: question))
            list.append(AIChatMessage(role: "assistant", text: reply.text,
                                      reasoning: reply.reasoning.isEmpty ? nil : reply.reasoning))
            chatMessages = list
            paper.chatJSON = AIChatLog.encode(list)
            chatInput = ""
            try? context.save()
        } catch {
            chatError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        chatSending = false
    }

    // MARK: 原卷

    @ViewBuilder
    private var originalImages: some View {
        let imgs = paper.imageFileNames.compactMap { ImageStore.loadImage(named: $0) }
        if !imgs.isEmpty {
            DisclosureGroup {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Array(imgs.enumerated()), id: \.offset) { _, img in
                            ZoomableImage(image: img)
                                .frame(maxHeight: 220)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    .padding(.top, 8)
                }
            } label: {
                Label("查看原卷（\(imgs.count) 页）", systemImage: "photo.on.rectangle")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: 行为

    private func addMistakes(indices: [Int], folderID: UUID?) {
        guard !indices.isEmpty else { return }
        let n = PaperMistakeBuilder.add(indices: indices, paper: paper, folderID: folderID, context: context)
        if n > 0 {
            showMessage("已加入 \(n) 道错题" + (folderID != nil ? "，并放入题目夹" : ""))
        } else {
            showMessage("这些题已经在错题本里了")
        }
    }

    private func createFolderAndAdd(_ indices: [Int]) {
        let name = paper.title.isEmpty ? "试卷错题" : paper.title
        let folder = Folder(name: name,
                            icon: "doc.text",
                            colorName: SubjectMeta.colorName(for: paper.subject),
                            importance: 3)
        context.insert(folder)
        try? context.save()
        addMistakes(indices: indices, folderID: folder.id)
        showMessage("已新建题目夹「\(name)」并放入 \(indices.count) 道错题")
    }

    private func showMessage(_ text: String) {
        actionMessage = text
        messageTask?.cancel()
        messageTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if !Task.isCancelled { actionMessage = nil }
        }
    }

    private func deletePaper() {
        ImageStore.delete(paper.imageFileNames)
        context.delete(paper)
        try? context.save()
        onDeleted()
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}

// MARK: - 作答对比：加粗保留 / 绿色补充 / 红色删除线

/// 小分条矩阵布局：每块按自身内容宽度排，排满一行自动换行（代替横向滚动条）。
struct ChipFlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            maxX = max(maxX, x - spacing)
        }
        return CGSize(width: maxX, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for sub in subviews {
            let size = sub.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > bounds.width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            sub.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y),
                      proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

struct PaperDiffTextView: View {
    let segments: [PaperDiffSegment]
    var fontSize: CGFloat = 14

    private var notes: [PaperDiffSegment] {
        segments.filter { !($0.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(attributed)
                .font(.system(size: fontSize))
                .lineSpacing(5)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if !notes.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(notes.enumerated()), id: \.offset) { _, seg in
                        HStack(alignment: .top, spacing: 5) {
                            Image(systemName: noteIcon(seg.t))
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(noteColor(seg.t))
                                .padding(.top, 2)
                            Text((notePrefix(seg.t)) + (seg.note ?? ""))
                                .font(.system(size: fontSize - 2))
                                .foregroundStyle(noteColor(seg.t))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
    }

    private var attributed: AttributedString {
        var out = AttributedString()
        for seg in segments {
            var part = AttributedString(seg.text)
            switch seg.t {
            case "add":
                part.foregroundColor = .green
                part.font = .system(size: fontSize, weight: .medium)
            case "remove":
                part.foregroundColor = .red
                part.strikethroughStyle = .single
            case "praise":
                part.foregroundColor = .blue
                part.font = .system(size: fontSize, weight: .bold)
            default:
                part.foregroundColor = .primary
                part.font = .system(size: fontSize, weight: .bold)
            }
            out.append(part)
        }
        return out
    }

    private func noteColor(_ t: String) -> Color {
        switch t {
        case "praise": return .blue
        case "add": return .green
        case "remove": return .red
        default: return .secondary
        }
    }

    private func noteIcon(_ t: String) -> String {
        switch t {
        case "praise": return "hand.thumbsup.fill"
        case "add": return "plus.circle.fill"
        case "remove": return "minus.circle.fill"
        default: return "text.bubble"
        }
    }

    private func notePrefix(_ t: String) -> String {
        switch t {
        case "praise": return "亮点："
        case "add": return "补充："
        case "remove": return "应删："
        default: return "批注："
        }
    }
}
