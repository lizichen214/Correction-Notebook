import SwiftUI
import SwiftData
import Charts
import Combine

// MARK: - 复习会话（持有进度状态，切换板块不丢失）

@MainActor
final class ReviewSession: ObservableObject {
    @Published var queue: [Mistake] = []
    @Published var index = 0
    @Published var revealed = false
    @Published var score: Double = 7
    @Published var finished = false
    @Published var scoreCounts = Array(repeating: 0, count: 11)
    @Published var userSelection: Set<Int> = []   // 选择题本次作答的选项
    @Published var isCorrect: Bool? = nil          // 选择题判定结果；nil = 未判定/主观题
    // 主观题作答与 AI 判分（V5）
    @Published var userAnswer: String = ""
    @Published var aiGrade: AIGradeResult? = nil
    @Published var aiGrading = false
    @Published var gradeError: String? = nil
    // 选择题复习（V5.2.2）：思路（必填）+ 每个选项的分析（选填）
    @Published var choiceReasoning: String = ""
    @Published var optionAnalyses: [Int: String] = [:]

    /// 本次填写了内容的选项分析（下标 → 文本）
    var filledOptionAnalyses: [Int: String] {
        optionAnalyses.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var current: Mistake? { index < queue.count ? queue[index] : nil }
    var total: Int { queue.count }

    var averageScore: Double {
        let n = scoreCounts.reduce(0, +)
        guard n > 0 else { return 0 }
        let sum = scoreCounts.enumerated().reduce(0) { $0 + $1.offset * $1.element }
        return Double(sum) / Double(n)
    }

    /// 本次评分的允许范围：AI 判分按 0-10；否则选择题对 → 6-10，错 → 0-5，未判定/主观题 → 0-10
    var scoreRange: ClosedRange<Double> {
        if aiGrade != nil { return 0.0...10.0 }
        switch isCorrect {
        case true: return 6.0...10.0
        case false: return 0.0...5.0
        case nil: return 0.0...10.0
        }
    }

    func load(_ mistakes: [Mistake]) {
        queue = mistakes.filter { $0.isDue }
        index = 0
        revealed = false
        score = 7
        finished = false
        scoreCounts = Array(repeating: 0, count: 11)
        userSelection = []
        isCorrect = nil
        userAnswer = ""
        aiGrade = nil
        aiGrading = false
        gradeError = nil
        choiceReasoning = ""
        optionAnalyses = [:]
    }

    func rate(_ m: Mistake, context: ModelContext) {
        let s = Int(score)
        ReviewEngine.apply(score: s, to: m)
        scoreCounts[s] += 1
        try? context.save()
        advance()
    }

    /// 选择题本地判定并翻面：对 8 / 错 3（跳过 AI 评分或 AI 不可用时）
    func revealChoiceLocally(for m: Mistake) {
        isCorrect = (userSelection == Set(m.correctOptions))
        score = (isCorrect == true) ? 8 : 3
        revealed = true
    }

    func advance() {
        revealed = false
        score = 7
        userSelection = []
        isCorrect = nil
        userAnswer = ""
        aiGrade = nil
        aiGrading = false
        gradeError = nil
        choiceReasoning = ""
        optionAnalyses = [:]
        if index + 1 < queue.count { index += 1 } else { finished = true }
    }
}

// MARK: - 复习系统外壳

struct ReviewSystemView: View {
    @Environment(\.dismiss) private var dismiss
    let mistakes: [Mistake]
    /// 考前突击详情里点章节时回主界面跳转
    var onJumpToChapter: ((UUID) -> Void)? = nil

    @StateObject private var session = ReviewSession()
    @State private var tab: ReviewTab

    enum ReviewTab: String, CaseIterable, Identifiable {
        case today = "今日复习"
        case queue = "复习队列"
        case stats = "统计"
        case crash = "考前突击"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .today: return "brain.head.profile"
            case .queue: return "calendar"
            case .stats: return "chart.bar"
            case .crash: return "flame"
            }
        }
    }

    init(mistakes: [Mistake],
         initialTab: ReviewTab = .today,
         onJumpToChapter: ((UUID) -> Void)? = nil) {
        self.mistakes = mistakes
        self.onJumpToChapter = onJumpToChapter
        _tab = State(initialValue: initialTab)
    }

    private var dueMistakes: [Mistake] { mistakes.filter { $0.isDue } }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            Picker("", selection: $tab) {
                ForEach(ReviewTab.allCases) { t in
                    Label(t.rawValue, systemImage: t.icon).tag(t)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(12)
            Divider()
            content
        }
        .frame(minWidth: 920, minHeight: 660)
        .onAppear {
            if session.queue.isEmpty { session.load(mistakes) }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "brain.head.profile")
                .font(.title2)
                .foregroundStyle(.tint)
            Text("复习系统")
                .font(.title2.bold())
            Spacer()
            if tab == .today && !dueMistakes.isEmpty {
                Label("\(dueMistakes.count) 题到期", systemImage: "clock.badge.exclamationmark")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
            Button("关闭") { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(16)
    }

    @ViewBuilder
    private var content: some View {
        switch tab {
        case .today:
            TodayReviewView(session: session)
        case .queue:
            QueueView(mistakes: mistakes)
        case .stats:
            StatsView(mistakes: mistakes)
        case .crash:
            CrashReviewView(mistakes: mistakes, onJumpToChapter: onJumpToChapter)
        }
    }
}

// MARK: - 今日复习（闪卡流）

struct TodayReviewView: View {
    @Environment(\.modelContext) private var context
    @ObservedObject var session: ReviewSession

    var body: some View {
        Group {
            if session.queue.isEmpty {
                emptyState
            } else if session.finished {
                finishedState
            } else if let m = session.current {
                card(m)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 48))
                .foregroundStyle(.green)
            Text("今天没有到期的题")
                .font(.title3.bold())
            Text("去「错题本」记录新错题，或稍后再来看看")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var finishedState: some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 52))
                .foregroundStyle(.green)
            Text("今日复习完成")
                .font(.title2.bold())
            Text("共复习 \(session.total) 道题 · 平均掌握 \(session.averageScore, specifier: "%.1f") / 10")
                .foregroundStyle(.secondary)
            scoreDistribution
                .frame(height: 180)
                .padding(.horizontal, 60)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var scoreDistribution: some View {
        Chart {
            ForEach(0...10, id: \.self) { s in
                BarMark(
                    x: .value("分数", s),
                    y: .value("数量", session.scoreCounts[s])
                )
                .foregroundStyle(ReviewEngine.color(for: s))
            }
        }
        .chartXScale(domain: 0...10)
    }

    // MARK: 闪卡

    @ViewBuilder
    private func card(_ m: Mistake) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    metaHeader(m)
                    if !m.title.isEmpty {
                        MarkdownText(text: m.title, fontSize: 16, weight: .bold, lineSpacing: 3)
                    }
                    images(m)
                    if m.isChoice {
                        if session.revealed { choiceReveal(m) } else { choiceFront(m) }
                    } else {
                        if session.revealed { subjectiveReveal(m) } else { subjectiveFront(m) }
                    }
                }
                .padding(24)
            }
            Divider()
            footer(m)
        }
    }

    private func metaHeader(_ m: Mistake) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                Image(systemName: SubjectMeta.icon(for: m.subject))
                Text(m.subject)
            }
            .font(.caption)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(SubjectMeta.color(for: m.subject).opacity(0.14))
            .foregroundStyle(SubjectMeta.color(for: m.subject))
            .clipShape(Capsule())
            Text(m.isChoice ? "选择题" : "主观题")
                .font(.caption).foregroundStyle(.secondary)
            DifficultyChip(level: m.difficultyLevel)
            Spacer()
            if m.importance > 0 {
                Text(m.importanceText).font(.caption.bold()).foregroundStyle(.red)
            }
        }
    }

    @ViewBuilder
    private func images(_ m: Mistake) -> some View {
        let imgs = m.imageFileNames.compactMap { ImageStore.loadImage(named: $0) }
        if !imgs.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Array(imgs.enumerated()), id: \.offset) { _, img in
                        ZoomableImage(image: img)
                            .frame(maxHeight: 200)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
        }
    }

    // 选择题正面：勾选选项 + 每个选项下选填分析 + 必填思路（MD 对照输入框）
    private func choiceFront(_ m: Mistake) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(m.options.indices, id: \.self) { i in
                    VStack(alignment: .leading, spacing: 5) {
                        Button {
                            toggleSelection(i)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: session.userSelection.contains(i) ? "checkmark.square.fill" : "square")
                                    .font(.title3)
                                    .foregroundStyle(session.userSelection.contains(i) ? Color.accentColor : Color.secondary)
                                Text(DiffEngine.optionLetter(i))
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.secondary)
                                    .frame(width: 22)
                                MarkdownText(text: m.options[i].isEmpty ? "（空）" : m.options[i],
                                             fontSize: 13, lineSpacing: 2)
                                    // WebView 会吞掉点击：让事件穿透到外层 Button，点选项才能勾选
                                    .allowsHitTesting(false)
                                Spacer()
                            }
                            .padding(.horizontal, 12).padding(.vertical, 10)
                            .background(session.userSelection.contains(i) ? Color.accentColor.opacity(0.10) : Color.secondary.opacity(0.06))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                        .disabled(session.aiGrading)

                        optionAnalysisField(i)
                    }
                }
                Text("每个选项下方的分析是选填：不填也不影响拿高分；填了能帮 AI 判断你是不是真懂。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "pencil.and.outline")
                        .foregroundStyle(.secondary)
                    Text("写出你的大致思路（必填）：为什么选它，其它选项为什么不选")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                MarkdownCompareEditor(text: $session.choiceReasoning,
                                      placeholder: "写出你的思路（支持 $...$ 公式）…",
                                      disabled: session.aiGrading)
            }

            if let err = session.gradeError {
                Label(err, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// 每个选项下方的选填分析输入框
    private func optionAnalysisField(_ i: Int) -> some View {
        let current = session.optionAnalyses[i] ?? ""
        return HStack(alignment: .top, spacing: 6) {
            Image(systemName: "text.bubble")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.top, 2)
            TextField("", text: Binding(
                get: { session.optionAnalyses[i] ?? "" },
                set: { session.optionAnalyses[i] = $0 }
            ), axis: .vertical)
            .textFieldStyle(.plain)
            .font(.system(size: 12))
            .lineLimit(1...3)
            .disabled(session.aiGrading)
            .overlay(alignment: .leading) {
                if current.isEmpty {
                    Text("选项 \(DiffEngine.optionLetter(i)) 分析（选填）：它为什么对 / 错？")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                        .allowsHitTesting(false)
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Color.secondary.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(Color.secondary.opacity(0.12), lineWidth: 0.8)
        )
        .padding(.leading, 34)
    }

    private func toggleSelection(_ i: Int) {
        if session.userSelection.contains(i) {
            session.userSelection.remove(i)
        } else {
            session.userSelection.insert(i)
        }
    }

    // 选择题背面：对错横幅 + 你的思路/选项分析 + AI 判分 + 答题卡 + 错因 + AI 记录
    private func choiceReveal(_ m: Mistake) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            resultBanner
            if !session.choiceReasoning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("你的思路").font(.headline)
                    MarkdownText(text: session.choiceReasoning, fontSize: 13)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.accentColor.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }
            let analyses = m.options.indices.compactMap { i -> (Int, String)? in
                let t = (session.optionAnalyses[i] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                return t.isEmpty ? nil : (i, t)
            }
            if !analyses.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("你的选项分析").font(.headline)
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(analyses, id: \.0) { i, t in
                            HStack(alignment: .top, spacing: 6) {
                                Text(DiffEngine.optionLetter(i))
                                    .font(.caption.bold())
                                    .foregroundStyle(.secondary)
                                    .frame(width: 16, alignment: .leading)
                                MarkdownText(text: t, fontSize: 12.5)
                            }
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }
            if let grade = session.aiGrade {
                aiGradeCard(grade, note: "AI 已判分，分数已填入下方熟练度，可手动调整后再确认。")
            }
            AnswerCardView(options: m.options, correct: Set(m.correctOptions), user: session.userSelection)
            reasonField(m)
            AIChatHistoryView(mistake: m, compact: true)
        }
    }

    private var resultBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: session.isCorrect == true ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.title3)
            Text(session.isCorrect == true ? "回答正确" : "回答错误")
                .font(.headline)
        }
        .foregroundStyle(session.isCorrect == true ? Color.green : Color.red)
        .padding(10)
        .frame(maxWidth: .infinity)
        .background((session.isCorrect == true ? Color.green : Color.red).opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func subjectiveFront(_ m: Mistake) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "pencil.and.outline")
                    .foregroundStyle(.secondary)
                Text("写出你的解答；提交后由 AI 判分（0~10 对应掌握度，之后还能手动调整）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            TextEditor(text: $session.userAnswer)
                .font(.system(size: 13.5))
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(minHeight: 140, maxHeight: 220)
                .background(Color.secondary.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(Color.secondary.opacity(0.2), lineWidth: 1)
                )
                .overlay(alignment: .topLeading) {
                    if session.userAnswer.isEmpty {
                        Text("在这里写你的答案、关键步骤（支持 $...$ 公式）…")
                            .font(.system(size: 13))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 16)
                            .allowsHitTesting(false)
                    }
                }
                .disabled(session.aiGrading)
            if let err = session.gradeError {
                Label(err, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // 主观题背面：本次作答 + AI 判分 + diff + 错因
    private func subjectiveReveal(_ m: Mistake) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if !session.userAnswer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("你的作答").font(.headline)
                    MarkdownText(text: session.userAnswer, fontSize: 13)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.accentColor.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }
            if let grade = session.aiGrade {
                aiGradeCard(grade, note: "分数已填入下方熟练度，可手动调整后再确认。")
            }
            if !m.wrongSolution.isEmpty && !m.correctSolution.isEmpty
                && !MarkdownSyntax.looksRich(m.wrongSolution) && !MarkdownSyntax.looksRich(m.correctSolution) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("答案对比").font(.headline)
                    LineDiffView(lines: DiffEngine.lineDiff(old: m.wrongSolution, new: m.correctSolution))
                        .font(.body)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.secondary.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            } else {
                if !m.wrongSolution.isEmpty && !m.correctSolution.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("错解").font(.headline).foregroundStyle(.orange)
                        MarkdownText(text: m.wrongSolution, fontSize: 13)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.orange.opacity(0.06))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("正解").font(.headline).foregroundStyle(.green)
                    MarkdownText(text: m.correctSolution.isEmpty ? "（空）" : m.correctSolution, fontSize: 13)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.green.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }
            reasonField(m)
            AIChatHistoryView(mistake: m, compact: true)
        }
    }

    /// AI 判分卡（主观题 / 选择题复习共用）：掌握度 + 点评 + 作答/思路对比
    private func aiGradeCard(_ grade: AIGradeResult, note: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles").foregroundStyle(.purple)
                Text("AI 判分").font(.headline)
                Text("掌握度 \(grade.score) / 10")
                    .font(.headline)
                    .foregroundStyle(ReviewEngine.color(for: grade.score))
                Spacer()
            }
            if !grade.comment.isEmpty {
                MarkdownText(text: grade.comment, fontSize: 13)
            }
            if !grade.diff.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        Text("作答对比").font(.caption.bold()).foregroundStyle(.secondary)
                        Text("加粗=保留").font(.caption2).foregroundStyle(.secondary)
                        Text("蓝=亮点").font(.caption2).foregroundStyle(.blue)
                        Text("绿=应补").font(.caption2).foregroundStyle(.green)
                        Text("红删=应删").font(.caption2).foregroundStyle(.red)
                    }
                    PaperDiffTextView(segments: grade.diff, fontSize: 13)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.secondary.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }
            Text(note)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.purple.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func reasonField(_ m: Mistake) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle().fill(.red).frame(width: 8, height: 8)
                Text("错因").font(.headline).foregroundStyle(.red)
            }
            MarkdownText(text: m.reason.isEmpty ? "（未填写）" : m.reason, fontSize: 13)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    // MARK: 底部操作区

    @ViewBuilder
    private func footer(_ m: Mistake) -> some View {
        if !session.revealed {
            if m.isChoice {
                choiceSubmitFooter(m)
            } else {
                subjectiveSubmitFooter(m)
            }
        } else {
            ratingFooter(m)
        }
    }

    /// 主观题底部：提交给 AI 判分 / 跳过直接看答案
    private func subjectiveSubmitFooter(_ m: Mistake) -> some View {
        HStack(spacing: 12) {
            Button {
                session.revealed = true
            } label: {
                Label("跳过 AI 评分，自己打分", systemImage: "eye")
            }
            .disabled(session.aiGrading)
            Spacer()
            Button {
                Task { await submitSubjective(m) }
            } label: {
                if session.aiGrading {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("AI 正在判分…")
                    }
                } else {
                    Label("提交，AI 判分", systemImage: "sparkles")
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(session.aiGrading || session.userAnswer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(20)
    }

    /// 主观题 AI 判分：成功则把 0~10 填入熟练度并翻面；没 Key / 额度用完 / 失败时退化为自己对照
    private func submitSubjective(_ m: Mistake) async {
        guard !session.aiGrading else { return }
        let answer = session.userAnswer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !answer.isEmpty else { return }
        session.gradeError = nil

        let settings = AISettings.load()
        guard AIKeychain.hasKey else {
            session.gradeError = "还没填 API Key（到「AI 设置…」里填）；先自己对照正解评分。"
            session.revealed = true
            return
        }
        guard AIQuota.remaining(limit: settings.dailyLimit) > 0 else {
            session.gradeError = "今日 AI 额度用完；先自己对照正解评分。"
            session.revealed = true
            return
        }

        session.aiGrading = true
        do {
            let result = try await AIService.gradeAnswer(questionTitle: m.title,
                                                         options: m.options,
                                                         referenceAnswer: m.correctSolution,
                                                         studentAnswer: answer,
                                                         subject: m.subject,
                                                         mode: .mastery,
                                                         settings: settings)
            session.aiGrade = result
            session.score = Double(result.score)
        } catch {
            session.gradeError = "AI 判分失败：" + ((error as? LocalizedError)?.errorDescription ?? error.localizedDescription) + "（可以直接看答案、自己评分）"
        }
        session.aiGrading = false
        session.revealed = true
    }

    private var revealFooter: some View {
        HStack {
            Spacer()
            Button {
                session.revealed = true
            } label: {
                Label("显示答案", systemImage: "eye")
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.space, modifiers: [])
            Spacer()
        }
        .padding(20)
    }

    /// 选择题底部：提交给 AI 判分（必填思路）/ 跳过 AI 评分，自己打分
    private func choiceSubmitFooter(_ m: Mistake) -> some View {
        HStack(spacing: 12) {
            Button {
                session.revealChoiceLocally(for: m)
            } label: {
                Label("跳过 AI 评分，自己打分", systemImage: "eye")
            }
            .disabled(session.aiGrading)
            Spacer()
            Button {
                Task { await submitChoice(m) }
            } label: {
                if session.aiGrading {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("AI 正在判分…")
                    }
                } else {
                    Label("提交，AI 判分", systemImage: "sparkles")
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(session.aiGrading
                      || session.userSelection.isEmpty
                      || session.choiceReasoning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .keyboardShortcut(.defaultAction)
        }
        .padding(20)
    }

    /// 选择题 AI 判分：把所选选项、思路、选项分析（选填）与本题错因一起发给 AI，判断是否真懂
    private func submitChoice(_ m: Mistake) async {
        guard !session.aiGrading else { return }
        let reasoning = session.choiceReasoning.trimmingCharacters(in: .whitespacesAndNewlines)
        let selected = session.userSelection
        guard !reasoning.isEmpty, !selected.isEmpty else { return }
        session.gradeError = nil
        session.isCorrect = (selected == Set(m.correctOptions))

        let settings = AISettings.load()
        guard AIKeychain.hasKey else {
            session.gradeError = "还没填 API Key（到「AI 设置…」里填）；先自己对照答案评分。"
            session.revealChoiceLocally(for: m)
            return
        }
        guard AIQuota.remaining(limit: settings.dailyLimit) > 0 else {
            session.gradeError = "今日 AI 额度用完；先自己对照答案评分。"
            session.revealChoiceLocally(for: m)
            return
        }

        session.aiGrading = true
        do {
            let result = try await AIService.gradeChoiceReview(questionTitle: m.title,
                                                               options: m.options,
                                                               correctOptions: m.correctOptions,
                                                               selectedOptions: Array(selected),
                                                               referenceAnswer: m.correctSolution,
                                                               reason: m.reason,
                                                               studentReasoning: reasoning,
                                                               optionAnalyses: session.filledOptionAnalyses,
                                                               subject: m.subject,
                                                               settings: settings)
            session.aiGrade = result
            session.score = Double(result.score)
        } catch {
            session.gradeError = "AI 判分失败：" + ((error as? LocalizedError)?.errorDescription ?? error.localizedDescription) + "（可以自己对照答案和解析评分）"
            session.score = (session.isCorrect == true) ? 8 : 3
        }
        session.aiGrading = false
        session.revealed = true
    }

    private func ratingFooter(_ m: Mistake) -> some View {
        VStack(spacing: 14) {
            HStack {
                Text(session.aiGrade == nil ? "本题掌握评分" : "本题掌握评分（AI 已判分，可手动调整）").font(.subheadline.bold())
                Spacer()
                Text("\(Int(session.score))")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(ReviewEngine.color(for: Int(session.score)))
                Text("/ 10").foregroundStyle(.secondary)
            }
            Slider(value: $session.score, in: session.scoreRange, step: 1)
                .tint(ReviewEngine.color(for: Int(session.score)))
            HStack {
                Text(rangeLabels.low).font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Text(ReviewEngine.label(for: Int(session.score)))
                    .font(.caption.bold())
                    .foregroundStyle(ReviewEngine.color(for: Int(session.score)))
                Spacer()
                Text(rangeLabels.high).font(.caption2).foregroundStyle(.secondary)
            }
            if let err = session.gradeError {
                Label(err, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 6) {
                Image(systemName: "arrow.clockwise")
                Text("下次复习：约 \(previewDays(for: m)) 天后")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                if let hint = streakHint(for: m, score: Int(session.score)) {
                    Image(systemName: hint.done ? "checkmark.seal.fill" : "lock.circle")
                        .font(.caption2)
                        .foregroundStyle(hint.done ? Color.green : Color.secondary)
                    Text(hint.text)
                        .font(.caption)
                        .foregroundStyle(hint.done ? Color.green : Color.secondary)
                }
            }
            Button {
                session.rate(m, context: context)
            } label: {
                Label("确认，下一题", systemImage: "arrow.right.circle.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
        }
        .padding(20)
    }

    private func previewDays(for m: Mistake) -> Int {
        ReviewEngine.finalInterval(score: Int(session.score),
                                   current: m.intervalDays,
                                   importance: m.importance,
                                   difficulty: m.difficultyLevel)
    }

    /// 这一评分确认后的掌握进度预览：连续 3 次 ≥8 分才自动掌握
    private func streakHint(for m: Mistake, score: Int) -> (text: String, done: Bool)? {
        guard !m.isMastered else { return nil }
        let need = ReviewEngine.masteredStreak
        let projected = score >= ReviewEngine.masteredScore ? m.masteredStreak + 1 : 0
        if projected >= need {
            return ("确认后自动标为已掌握", true)
        }
        if projected == 0, m.masteredStreak > 0 {
            return ("这一次会清零连续记录 0/\(need)", false)
        }
        return ("连续达标 \(projected)/\(need) → 满 \(need) 次自动掌握", false)
    }

    /// 评分条两端标签：AI 判分的选择题按 0-10；否则随"选择题对/错"锁定范围而变化
    private var rangeLabels: (low: String, high: String) {
        if session.aiGrade != nil, session.isCorrect != nil {
            return ("0 没懂", "10 真懂")
        }
        switch session.isCorrect {
        case true: return ("6 勉强会", "10 秒出")
        case false: return ("0 全忘", "5 还错")
        case nil: return ("0 忘了", "10 秒出")
        }
    }
}

// MARK: - Markdown 对照输入框（左输入 · 右实时渲染）

/// 复习时输入思路用：左侧 TextEditor，右侧实时 KaTeX/Markdown 渲染，边写边对照。
private struct MarkdownCompareEditor: View {
    @Binding var text: String
    let placeholder: String
    var disabled: Bool = false

    private var trimmed: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            TextEditor(text: $text)
                .font(.system(size: 13.5))
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(minHeight: 130, maxHeight: 210)
                .background(Color.secondary.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(Color.secondary.opacity(0.2), lineWidth: 1)
                )
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text(placeholder)
                            .font(.system(size: 13))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 16)
                            .allowsHitTesting(false)
                    }
                }
                .disabled(disabled)
                .frame(maxWidth: .infinity, alignment: .topLeading)

            VStack(alignment: .leading, spacing: 4) {
                Label("实时预览 · Markdown + LaTeX", systemImage: "eye")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                if trimmed.isEmpty {
                    Text("在左侧输入后，这里会显示渲染效果，方便对照公式有没有写对")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    MarkdownText(text: text, fontSize: 13)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, minHeight: 130, alignment: .topLeading)
            .background(Color.purple.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.purple.opacity(0.12), lineWidth: 1)
            )
        }
    }
}

// MARK: - 复习队列（未来排期）

struct QueueView: View {
    let mistakes: [Mistake]

    private var active: [Mistake] { mistakes.filter { !$0.isMastered } }

    private struct Group {
        let title: String
        let items: [Mistake]
    }

    private var groups: [Group] {
        let cal = Calendar.current
        let startToday = cal.startOfDay(for: TestClock.shared.now)
        func days(_ d: Date) -> Int {
            cal.dateComponents([.day], from: startToday, to: cal.startOfDay(for: d)).day ?? 0
        }
        var overdue: [Mistake] = []
        var today: [Mistake] = []
        var tomorrow: [Mistake] = []
        var week: [Mistake] = []
        var month: [Mistake] = []
        var later: [Mistake] = []
        for m in active {
            guard let d = m.nextReviewDate else { overdue.append(m); continue }
            let n = days(d)
            if n < 0 { overdue.append(m) }
            else if n == 0 { today.append(m) }
            else if n == 1 { tomorrow.append(m) }
            else if n <= 7 { week.append(m) }
            else if n <= 30 { month.append(m) }
            else { later.append(m) }
        }
        var result: [Group] = []
        if !overdue.isEmpty { result.append(Group(title: "已逾期", items: overdue)) }
        if !today.isEmpty { result.append(Group(title: "今天", items: today)) }
        if !tomorrow.isEmpty { result.append(Group(title: "明天", items: tomorrow)) }
        if !week.isEmpty { result.append(Group(title: "未来 7 天", items: week)) }
        if !month.isEmpty { result.append(Group(title: "未来 30 天", items: month)) }
        if !later.isEmpty { result.append(Group(title: "更久之后", items: later)) }
        return result
    }

    var body: some View {
        if active.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 44)).foregroundStyle(.green)
                Text("没有待复习的题").font(.title3.bold())
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                ForEach(groups, id: \.title) { g in
                    Section(g.title) {
                        ForEach(g.items) { m in
                            QueueRow(mistake: m)
                        }
                    }
                }
            }
            .listStyle(.inset)
        }
    }
}

struct QueueRow: View {
    let mistake: Mistake

    var body: some View {
        HStack(spacing: 12) {
            Circle().fill(SubjectMeta.color(for: mistake.subject)).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(mistake.subject).font(.caption).foregroundStyle(.secondary)
                    Text(mistake.isChoice ? "选择题" : "主观题").font(.caption2).foregroundStyle(.secondary)
                    DifficultyChip(level: mistake.difficultyLevel)
                    if mistake.importance > 0 {
                        Text(mistake.importanceText).font(.caption2.bold()).foregroundStyle(.red)
                    }
                }
                Text(mistake.title.isEmpty ? "(无标题)" : mistake.title)
                    .font(.body).lineLimit(1)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                Text(dateText).font(.caption).foregroundStyle(.secondary)
                if let s = mistake.lastScore {
                    Text("上次 \(s)/10").font(.caption2).foregroundStyle(ReviewEngine.color(for: s))
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var dateText: String {
        guard let d = mistake.nextReviewDate else { return "待排期" }
        let f = DateFormatter()
        f.dateFormat = "MM-dd"
        return f.string(from: d)
    }
}

// MARK: - 统计

struct StatsView: View {
    let mistakes: [Mistake]

    private var total: Int { mistakes.count }
    private var mastered: Int { mistakes.filter { $0.isMastered }.count }
    private var due: Int { mistakes.filter { $0.isDue }.count }
    private var reviewed: Int { mistakes.filter { $0.reviewCount > 0 }.count }

    private var scoreHistogram: [Int] {
        var h = Array(repeating: 0, count: 11)
        for m in mistakes {
            if let s = m.lastScore, s >= 0, s <= 10 { h[s] += 1 }
        }
        return h
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(spacing: 12) {
                    metricCard("总错题", total, .blue)
                    metricCard("已掌握", mastered, .green)
                    metricCard("今日到期", due, .orange)
                    metricCard("复习过", reviewed, .purple)
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text("上次掌握评分分布").font(.headline)
                    if scoreHistogram.reduce(0, +) == 0 {
                        Text("还没有复习记录，先去「今日复习」做一轮")
                            .foregroundStyle(.secondary).font(.caption)
                    } else {
                        Chart {
                            ForEach(0...10, id: \.self) { s in
                                BarMark(x: .value("分数", s), y: .value("数量", scoreHistogram[s]))
                                    .foregroundStyle(ReviewEngine.color(for: s))
                            }
                        }
                        .chartXScale(domain: 0...10)
                        .frame(height: 180)
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text("各学科今日到期").font(.headline)
                    subjectDue
                }
            }
            .padding(20)
        }
    }

    @ViewBuilder
    private var subjectDue: some View {
        let counts = Dictionary(grouping: mistakes.filter { $0.isDue }, by: \.subject)
            .map { ($0.key, $0.value.count) }
            .sorted { $0.1 > $1.1 }
        if counts.isEmpty {
            Text("今天没有到期的题").foregroundStyle(.secondary).font(.caption)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(counts, id: \.0) { subject, n in
                    HStack(spacing: 8) {
                        Circle().fill(SubjectMeta.color(for: subject)).frame(width: 8, height: 8)
                        Text(subject).font(.body)
                        Spacer()
                        Text("\(n) 题").foregroundStyle(.secondary).font(.body)
                    }
                }
            }
        }
    }

    private func metricCard(_ label: String, _ value: Int, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text("\(value)")
                .font(.system(size: 24, weight: .semibold, design: .rounded))
                .foregroundStyle(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.secondary.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

// MARK: - 考前突击

/// 打开突击详情的凭据：每次点开都换一个 id。
/// 之前用 `.sheet(isPresented:)` + `detailIndex` 传参，SwiftUI 会沿用第一次的
/// State（那次是 0），所以点哪题都开第一题；`.sheet(item:)` + `.id` 强制每次重建。
private struct CrashDetailTarget: Identifiable {
    let id = UUID()
    let index: Int
}

struct CrashReviewView: View {
    let mistakes: [Mistake]
    var onJumpToChapter: ((UUID) -> Void)? = nil
    @State private var threshold: Double = CrashReviewEngine.defaultThreshold
    @State private var detailTarget: CrashDetailTarget?

    private var scored: [ScoredMistake] {
        mistakes.map { ScoredMistake(mistake: $0, breakdown: CrashReviewEngine.breakdown(for: $0)) }
            .sorted { $0.breakdown.total > $1.breakdown.total }
    }

    private var selected: [ScoredMistake] { scored.filter { $0.breakdown.total >= threshold } }
    private var excluded: [ScoredMistake] { scored.filter { $0.breakdown.total < threshold } }

    var body: some View {
        VStack(spacing: 0) {
            thresholdBar
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if scored.isEmpty {
                        emptyState
                    } else if selected.isEmpty {
                        noHit
                    } else {
                        summary
                        ForEach(Array(selected.enumerated()), id: \.element.id) { idx, item in
                            CrashRow(rank: idx + 1, mistake: item.mistake, b: item.breakdown)
                                .contentShape(Rectangle())
                                .onTapGesture { openDetail(at: idx) }
                        }
                        if !excluded.isEmpty {
                            DisclosureGroup {
                                VStack(alignment: .leading, spacing: 8) {
                                    ForEach(excluded) { item in
                                        CrashRow(rank: 0, mistake: item.mistake, b: item.breakdown)
                                    }
                                }
                                .padding(.top, 4)
                            } label: {
                                Text("未达阈值（\(excluded.count) 题）")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .padding(20)
            }
        }
        .sheet(item: $detailTarget) { target in
            CrashDetailView(scored: selected, startIndex: target.index, onJumpToChapter: onJumpToChapter)
                .id(target.id)
        }
    }

    private func openDetail(at index: Int) {
        detailTarget = CrashDetailTarget(index: index)
    }

    private var thresholdBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "flame.fill")
                .foregroundStyle(.orange)
            Text("突击阈值").font(.subheadline.bold())
            Slider(value: $threshold, in: 0...100, step: 5)
                .frame(maxWidth: 240)
            Text("≥ \(Int(threshold))")
                .font(.subheadline.monospacedDigit().bold())
                .foregroundStyle(.orange)
            Spacer()
            Text("命中 \(selected.count) 题")
                .font(.subheadline.bold())
                .monospacedDigit()
        }
        .padding(16)
    }

    private var summary: some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle")
                .foregroundStyle(.secondary)
            Text("按「复习频率 30 + 错误 15 + 重要性 20 + 难度 15 + 来源 20」加权，越靠前越该考前重点看")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "flame")
                .font(.system(size: 44)).foregroundStyle(.secondary)
            Text("还没有错题").font(.title3.bold())
            Text("先记录错题，考前突击会自动挑出最值得复习的题")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.top, 60)
    }

    private var noHit: some View {
        VStack(spacing: 12) {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 44)).foregroundStyle(.secondary)
            Text("没有题达到 \(Int(threshold)) 分").font(.title3.bold())
            Text("把阈值调低一点，或先去复习几轮攒下「复习次数 / 错误次数」")
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.top, 60)
    }
}

struct CrashDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Query private var allChapters: [WorkbookChapter]
    @Query private var allBooks: [Workbook]
    let scored: [ScoredMistake]
    /// 点章节路径树时跳转（回主界面的对应章节）
    var onJumpToChapter: ((UUID) -> Void)? = nil
    @State private var index: Int

    init(scored: [ScoredMistake], startIndex: Int, onJumpToChapter: ((UUID) -> Void)? = nil) {
        self.scored = scored
        self.onJumpToChapter = onJumpToChapter
        _index = State(initialValue: max(0, min(startIndex, scored.count - 1)))
    }

    private var current: ScoredMistake? {
        index >= 0 && index < scored.count ? scored[index] : nil
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let item = current {
                ScrollView {
                    detail(item)
                }
                Divider()
                pager
            }
        }
        .frame(minWidth: 780, minHeight: 620)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "flame.fill").foregroundStyle(.orange)
            Text("考前突击").font(.title3.bold())
            Text("第 \(index + 1) / \(scored.count) 题")
                .font(.subheadline).foregroundStyle(.secondary)
            Spacer()
            Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
        }
        .padding(16)
    }

    private var pager: some View {
        HStack {
            Button {
                if index > 0 { index -= 1 }
            } label: {
                Label("上一题", systemImage: "chevron.left")
            }
            .disabled(index == 0)
            Spacer()
            Text("\(index + 1) / \(scored.count)")
                .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
            Spacer()
            Button {
                if index < scored.count - 1 { index += 1 }
            } label: {
                Label("下一题", systemImage: "chevron.right")
            }
            .disabled(index == scored.count - 1)
        }
        .padding(14)
    }

    private func detail(_ item: ScoredMistake) -> some View {
        let m = item.mistake
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        HStack(spacing: 4) {
                            Image(systemName: SubjectMeta.icon(for: m.subject))
                            Text(m.subject)
                        }
                        .font(.caption)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(SubjectMeta.color(for: m.subject).opacity(0.14))
                        .foregroundStyle(SubjectMeta.color(for: m.subject))
                        .clipShape(Capsule())
                        Text(m.isChoice ? "选择题" : "主观题").font(.caption).foregroundStyle(.secondary)
                        DifficultyChip(level: m.difficultyLevel)
                        if m.importance > 0 {
                            Text(m.importanceText).font(.caption.bold()).foregroundStyle(.red)
                        }
                    }
                    if !m.title.isEmpty {
                        MarkdownText(text: m.title, fontSize: 17, weight: .bold, lineSpacing: 3)
                    }
                    Text(sourceText(m)).font(.caption).foregroundStyle(.secondary)
                    Text(metaText(m)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(Int(item.breakdown.total.rounded()))")
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .foregroundStyle(scoreColor(item.breakdown.total))
                    Text("突击分").font(.caption2).foregroundStyle(.secondary)
                }
            }
            images(m)
            chapterSection(m)
            if m.isChoice {
                VStack(alignment: .leading, spacing: 8) {
                    Text("答案对照").font(.headline)
                    AnswerCardView(options: m.options, correct: Set(m.correctOptions), user: Set(m.userOptions))
                }
            } else {
                solution(m)
            }
            reason(m)
            AIChatHistoryView(mistake: m, compact: true)
        }
        .padding(20)
    }

    /// 章节路径树：祖先链 + 目标，可点跳转
    @ViewBuilder
    private func chapterSection(_ m: Mistake) -> some View {
        let rows = ChapterPathBuilder.rows(for: m.chapterIDList,
                                           chapters: allChapters,
                                           workbooks: allBooks)
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "book.closed")
                        .font(.caption)
                        .foregroundStyle(.teal)
                    Text("练习册章节").font(.headline)
                    if onJumpToChapter != nil {
                        Text("点任意一节跳到侧边栏")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                ChapterPathTree(rows: rows, style: .interactive, onJump: onJumpToChapter)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.teal.opacity(0.05))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    @ViewBuilder
    private func images(_ m: Mistake) -> some View {
        let imgs = m.imageFileNames.compactMap { ImageStore.loadImage(named: $0) }
        if !imgs.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Array(imgs.enumerated()), id: \.offset) { _, img in
                        ZoomableImage(image: img)
                            .frame(maxHeight: 220)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func solution(_ m: Mistake) -> some View {
        Group {
            if !m.wrongSolution.isEmpty && !m.correctSolution.isEmpty
                && !MarkdownSyntax.looksRich(m.wrongSolution) && !MarkdownSyntax.looksRich(m.correctSolution) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("答案对比").font(.headline)
                    LineDiffView(lines: DiffEngine.lineDiff(old: m.wrongSolution, new: m.correctSolution))
                        .font(.body)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.secondary.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    if !m.wrongSolution.isEmpty && !m.correctSolution.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("错解").font(.headline).foregroundStyle(.orange)
                            MarkdownText(text: m.wrongSolution, fontSize: 13)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.orange.opacity(0.06))
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("正解").font(.headline).foregroundStyle(.green)
                        MarkdownText(text: m.correctSolution.isEmpty ? "（空）" : m.correctSolution, fontSize: 13)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.green.opacity(0.06))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
        }
    }

    private func reason(_ m: Mistake) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Circle().fill(.red).frame(width: 8, height: 8)
                Text("错因").font(.headline).foregroundStyle(.red)
            }
            MarkdownText(text: m.reason.isEmpty ? "（未填写）" : m.reason, fontSize: 13)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.red.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    private static let dateFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private func sourceText(_ m: Mistake) -> String {
        let d = m.sourceDate ?? m.createdAt
        let xxx = m.sourceXXX.isEmpty ? "—" : m.sourceXXX
        return "来源 \(Self.dateFmt.string(from: d)) · \(xxx) · \(m.sourceType)"
    }

    private func metaText(_ m: Mistake) -> String {
        var parts = ["复习 \(m.reviewCount) 次", "错 \(m.wrongCount) 次"]
        if let s = m.lastScore { parts.append("最近 \(s)/10") }
        return parts.joined(separator: " · ")
    }

    private func scoreColor(_ t: Double) -> Color {
        if t >= 70 { return .red }
        if t >= 50 { return .orange }
        return .blue
    }
}

struct CrashRow: View {
    let rank: Int
    let mistake: Mistake
    let b: CrashReviewEngine.Breakdown

    private static let dateFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            rankBadge
            VStack(alignment: .leading, spacing: 6) {
                topLine
                if !mistake.title.isEmpty {
                    Text(MarkdownSyntax.plain(mistake.title))
                        .font(.headline)
                        .lineLimit(1)
                }
                Text(sourceText).font(.caption).foregroundStyle(.secondary)
                Text(metaText).font(.caption).foregroundStyle(.secondary)
                factorStrip
                legend
            }
            Spacer()
            scoreBadge
        }
        .padding(14)
        .background(Color.secondary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.quaternary, lineWidth: 1))
    }

    private var rankBadge: some View {
        ZStack {
            Circle()
                .fill(rankColor)
                .frame(width: 30, height: 30)
            Text(rank > 0 ? "\(rank)" : "·")
                .font(.subheadline.bold().monospacedDigit())
                .foregroundStyle(.white)
        }
    }

    private var rankColor: Color {
        switch rank {
        case 1: return .orange
        case 2: return .gray
        case 3: return .brown
        default: return .secondary
        }
    }

    private var topLine: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                Image(systemName: SubjectMeta.icon(for: mistake.subject))
                Text(mistake.subject)
            }
            .font(.caption)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(SubjectMeta.color(for: mistake.subject).opacity(0.14))
            .foregroundStyle(SubjectMeta.color(for: mistake.subject))
            .clipShape(Capsule())
            Text(mistake.isChoice ? "选择题" : "主观题")
                .font(.caption).foregroundStyle(.secondary)
            DifficultyChip(level: mistake.difficultyLevel)
            if mistake.importance > 0 {
                Text(mistake.importanceText).font(.caption.bold()).foregroundStyle(.red)
            }
            if mistake.isMastered {
                Label("已掌握", systemImage: "checkmark.circle.fill")
                    .font(.caption).foregroundStyle(.green)
            }
        }
    }

    private var sourceText: String {
        let d = mistake.sourceDate ?? mistake.createdAt
        let xxx = mistake.sourceXXX.isEmpty ? "—" : mistake.sourceXXX
        return "来源 \(Self.dateFmt.string(from: d)) · \(xxx) · \(mistake.sourceType)"
    }

    private var metaText: String {
        var parts = ["复习 \(mistake.reviewCount) 次", "错 \(mistake.wrongCount) 次"]
        if let s = mistake.lastScore {
            parts.append("最近 \(s)/10")
        }
        return parts.joined(separator: " · ")
    }

    private var scoreBadge: some View {
        VStack(alignment: .trailing, spacing: 2) {
            Text("\(Int(b.total.rounded()))")
                .font(.system(size: 28, weight: .bold, design: .rounded))
                .foregroundStyle(scoreColor)
            Text("突击分")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    private var scoreColor: Color {
        let t = b.total
        if t >= 70 { return .red }
        if t >= 50 { return .orange }
        return .blue
    }

    private var factorStrip: some View {
        let total = max(b.frequency + b.wrong + b.importance + b.difficulty + b.source, 0.001)
        return GeometryReader { geo in
            let w = geo.size.width
            HStack(spacing: 1) {
                segment(b.frequency / total, .blue, w)
                segment(b.wrong / total, .red, w)
                segment(b.importance / total, .orange, w)
                segment(b.difficulty / total, .purple, w)
                segment(b.source / total, .teal, w)
            }
        }
        .frame(height: 6)
        .clipShape(RoundedRectangle(cornerRadius: 3))
    }

    private func segment(_ ratio: Double, _ color: Color, _ totalW: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 1)
            .fill(color)
            .frame(width: max(0, totalW * ratio))
    }

    private var legend: some View {
        HStack(spacing: 12) {
            dot("复习", .blue)
            dot("错", .red)
            dot("重要", .orange)
            dot("难度", .purple)
            dot("来源", .teal)
        }
        .font(.caption2).foregroundStyle(.secondary)
    }

    private func dot(_ label: String, _ color: Color) -> some View {
        HStack(spacing: 3) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label)
        }
    }
}

// MARK: - 难度徽章（复习系统各处共用）

struct DifficultyChip: View {
    let level: Difficulty
    /// 紧凑模式：缩小字号，用于空间很窄的地方
    var compact: Bool = false
    /// 同时显示中文释义（「XXH 很难」），列表卡片默认开启，更直观
    var showName: Bool = true

    private var fontSize: CGFloat { compact ? 9.5 : 11 }

    var body: some View {
        HStack(spacing: 3) {
            // 难度色点：让色阶在卡片上一眼可见（不只是文字）
            Circle()
                .fill(level.color)
                .frame(width: compact ? 5 : 6, height: compact ? 5 : 6)
            Text(level.code)
                .font(.system(size: fontSize, weight: .bold, design: .rounded))
            if showName {
                Text(level.name)
                    .font(.system(size: fontSize - 1))
                    .opacity(0.85)
            }
        }
        .padding(.horizontal, compact ? 5 : 6)
        .padding(.vertical, compact ? 1 : 2)
        .background(level.color.opacity(0.15))
        .foregroundStyle(level.color)
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(level.color.opacity(0.35), lineWidth: 0.8))
        .help("难度 \(level.code)：\(level.name)（XXXE 最易 → XXXH 最难）")
    }
}
