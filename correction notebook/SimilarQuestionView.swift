import SwiftUI
import SwiftData
import AppKit

/// 一键生成同类题：先不给答案，作答后自动判对错；对了不加错题，错了自动建错题。
struct SimilarQuestionView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let source: Mistake

    @State private var settings = AISettings.load()
    @State private var phase: Phase = .idle
    @State private var question: AISimilarQuestion?
    @State private var errorText: String?

    // 作答
    @State private var selected: Set<Int> = []
    @State private var textAnswer = ""
    @State private var submitting = false
    @State private var judged: JudgeResult?
    // 判分后追问（本弹窗内有效；换一题会清空）
    @State private var chatMessages: [AIChatMessage] = []
    @State private var chatInput = ""
    @State private var chatSending = false
    @State private var chatError: String?

    private enum Phase { case idle, generating, ready, judging, judged }

    private struct JudgeResult {
        var correct: Bool
        var score: Int?          // 主观题 AI 给的 0~10
        var comment: String      // AI 点评 / 空
        var diff: [PaperDiffSegment] = []
        var addedMistake: Bool
        var difficulty: Difficulty
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    sourceCard
                    content
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            footer
        }
        .frame(width: 760, height: 780)
        .onAppear {
            settings = AISettings.load()
            if phase == .idle && errorText == nil { Task { await generate() } }
        }
    }

    // MARK: 顶部

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "square.stack.3d.up.fill")
                .foregroundStyle(.purple)
            Text("AI 同类题")
                .font(.title3.bold())
            if AIKeychain.hasKey {
                Text(settings.model)
                    .font(.caption2)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Color.purple.opacity(0.12))
                    .foregroundStyle(.purple)
                    .clipShape(Capsule())
            }
            Spacer()
            Button("关闭") { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(16)
    }

    private var sourceCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: SubjectMeta.icon(for: source.subject))
                    .foregroundStyle(SubjectMeta.color(for: source.subject))
                Text("原题")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
                Text(source.subject).font(.caption).foregroundStyle(.secondary)
                Text(source.isChoice ? "选择题" : "主观题").font(.caption).foregroundStyle(.secondary)
                DifficultyChip(level: source.difficultyLevel, compact: true)
            }
            if !source.title.isEmpty {
                Text(MarkdownSyntax.plain(source.title))
                    .font(.subheadline)
                    .lineLimit(2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    // MARK: 主体

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .idle, .generating:
            if let errorText, phase == .idle {
                errorCard(errorText)
            } else {
                generatingCard
            }
        case .ready:
            if let q = question { questionCard(q) }
        case .judging:
            if let q = question { questionCard(q) }
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("AI 正在判分，推理模型可能要 10~40 秒…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .judged:
            if let q = question, let j = judged {
                judgedCard(q, j)
                chatSection(q, j)
            }
        }
    }

    private var generatingCard: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text("AI 正在根据原题出一道同类题…")
                .font(.subheadline)
            Text("考点、题型与原题一致，换个数字或问法；推理模型通常要 20~60 秒。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
    }

    private func errorCard(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("出题失败", systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.bold())
                .foregroundStyle(.orange)
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Button("重试") { Task { await generate() } }
                .buttonStyle(.borderedProminent)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func questionCard(_ q: AISimilarQuestion) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(q.questionType == .choice ? "选择题" : "主观题")
                    .font(.caption.bold())
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Color.purple.opacity(0.12))
                    .foregroundStyle(.purple)
                    .clipShape(Capsule())
                if let d = Difficulty(rawValue: q.difficulty) {
                    DifficultyChip(level: d, compact: true)
                }
                Spacer()
                Text("答案已隐藏 · 作答后自动判分")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            MarkdownText(text: q.title, fontSize: 16, lineSpacing: 4)

            if q.questionType == .choice {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(q.options.indices, id: \.self) { i in
                        Button {
                            guard phase == .ready else { return }
                            if selected.contains(i) { selected.remove(i) } else { selected.insert(i) }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: selected.contains(i) ? "checkmark.square.fill" : "square")
                                    .font(.title3)
                                    .foregroundStyle(selected.contains(i) ? Color.accentColor : Color.secondary)
                                Text(DiffEngine.optionLetter(i))
                                    .font(.subheadline.bold())
                                    .foregroundStyle(.secondary)
                                    .frame(width: 22)
                                MarkdownText(text: q.options[i], fontSize: 13, lineSpacing: 2)
                                    .allowsHitTesting(false)
                                Spacer()
                            }
                            .padding(.horizontal, 12).padding(.vertical, 9)
                            .background(selected.contains(i) ? Color.accentColor.opacity(0.10) : Color.secondary.opacity(0.06))
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                        .disabled(phase != .ready)
                    }
                    Text("单选或多选：按你判断勾选，提交后自动判断。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            } else {
                TextEditor(text: $textAnswer)
                    .font(.system(size: 13.5))
                    .scrollContentBackground(.hidden)
                    .padding(8)
                    .frame(minHeight: 130, maxHeight: 200)
                    .background(Color.secondary.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.secondary.opacity(0.2), lineWidth: 1))
                    .overlay(alignment: .topLeading) {
                        if textAnswer.isEmpty {
                            Text("写出你的答案和关键步骤（支持 $...$ 公式）…")
                                .font(.system(size: 13))
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 13).padding(.vertical, 16)
                                .allowsHitTesting(false)
                        }
                    }
                    .disabled(phase != .ready)
                Text("提交后由 AI 对照参考答案判断对错。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if let errorText {
                Text(errorText)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.purple.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.purple.opacity(0.15), lineWidth: 0.8))
    }

    private func judgedCard(_ q: AISimilarQuestion, _ j: JudgeResult) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            // 结果横幅
            HStack(spacing: 8) {
                Image(systemName: j.correct ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(j.correct ? "回答正确 —— 不加入错题本" : "回答错误 —— 已自动加入错题本")
                        .font(.headline)
                    if j.correct {
                        Text("这题你已经会了，继续保持。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("已填入：今天 · \(j.difficulty.fullText) · 出处「AI 同类题」\(j.score.map { " · AI 评分 \($0)/10" } ?? "")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
            .foregroundStyle(j.correct ? Color.green : Color.red)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background((j.correct ? Color.green : Color.red).opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 8))

            // 题面回顾
            MarkdownText(text: q.title, fontSize: 14, lineSpacing: 3)

            if q.questionType == .choice {
                AnswerCardView(options: q.options,
                               correct: Set(q.correctOptions),
                               user: selected)
                HStack(spacing: 8) {
                    Text("正确答案：\(q.correctOptions.map { DiffEngine.optionLetter($0) }.joined())")
                        .font(.caption.bold())
                        .foregroundStyle(.green)
                    if !selected.isEmpty {
                        Text("你的答案：\(selected.sorted().map { DiffEngine.optionLetter($0) }.joined())")
                            .font(.caption.bold())
                            .foregroundStyle(j.correct ? .green : .red)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("你的作答").font(.caption.bold()).foregroundStyle(.secondary)
                    MarkdownText(text: textAnswer, fontSize: 13)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.accentColor.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                if !j.comment.isEmpty || !j.diff.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 5) {
                            Image(systemName: "sparkles").foregroundStyle(.purple)
                            Text("AI 点评").font(.caption.bold())
                        }
                        if !j.comment.isEmpty {
                            MarkdownText(text: j.comment, fontSize: 13)
                        }
                        if !j.diff.isEmpty {
                            HStack(spacing: 8) {
                                Text("作答对比").font(.caption.bold()).foregroundStyle(.secondary)
                                Text("加粗=保留").font(.caption2).foregroundStyle(.secondary)
                                Text("蓝=亮点").font(.caption2).foregroundStyle(.blue)
                                Text("绿=应补").font(.caption2).foregroundStyle(.green)
                                Text("红删=应删").font(.caption2).foregroundStyle(.red)
                            }
                            PaperDiffTextView(segments: j.diff, fontSize: 13)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color.secondary.opacity(0.06))
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.purple.opacity(0.05))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }

            // 参考答案 / 解析
            if !q.answer.isEmpty || !q.solution.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("参考答案与解析").font(.headline).foregroundStyle(.green)
                    if !q.answer.isEmpty {
                        Text("答案：\(MarkdownSyntax.plain(q.answer))")
                            .font(.subheadline.bold())
                    }
                    if !q.solution.isEmpty {
                        MarkdownText(text: q.solution, fontSize: 13)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.green.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            if !q.pitfall.isEmpty {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("易错点").font(.caption.bold()).foregroundStyle(.orange)
                        Text(MarkdownSyntax.plain(q.pitfall))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    // MARK: 判分后追问

    private func chatSection(_ q: AISimilarQuestion, _ j: JudgeResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles").foregroundStyle(.purple)
                Text("追问 AI").font(.headline)
                Text("带着原题、这道同类题、你的作答和判分继续问")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                if !chatMessages.isEmpty {
                    Button("清空追问", role: .destructive) { clearChat() }
                        .buttonStyle(.link)
                        .font(.caption2)
                }
            }
            if chatMessages.isEmpty {
                Text("判分没看懂、答案为什么不对、某一步怎么想到——都可以在这里接着问。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(chatMessages) { message in
                        AIChatMessageRow(message: message, onDelete: { deleteChatMessage(message.id) })
                    }
                }
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField("接着问，比如：这题为什么选 C？我的步骤错在哪一步？", text: $chatInput, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...4)
                    .font(.system(size: 12.5))
                    .disabled(chatSending)
                    .onSubmit { Task { await sendChat(q, j) } }
                Button {
                    Task { await sendChat(q, j) }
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
    }

    private func clearChat() {
        chatMessages = []
        chatError = nil
    }

    private func sendChat(_ q: AISimilarQuestion, _ j: JudgeResult) async {
        let questionText = chatInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !questionText.isEmpty, !chatSending else { return }
        settings = AISettings.load()
        guard AIKeychain.hasKey else {
            chatError = "还没有填写 API Key：先到「AI 设置…」里填好再追问。"
            return
        }
        guard AIQuota.remaining(limit: settings.dailyLimit) > 0 else {
            chatError = "今日 AI 额度已用完（\(settings.dailyLimit) 次/天），明天自动重置。"
            return
        }
        chatSending = true
        chatError = nil
        let history = chatMessages
        let answer: String
        if q.questionType == .choice {
            answer = selected.sorted().map { DiffEngine.optionLetter($0) }.joined()
        } else {
            answer = textAnswer.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // 失败不落库：问题留在输入框里，重试不会把同一句话发两遍
        do {
            let reply = try await AIService.similarFollowUp(origin: source,
                                                            similar: q,
                                                            studentAnswer: answer,
                                                            correct: j.correct,
                                                            score: j.score,
                                                            comment: j.comment,
                                                            diff: j.diff,
                                                            history: history,
                                                            question: questionText,
                                                            settings: settings)
            var list = history
            list.append(AIChatMessage(role: "user", text: questionText))
            list.append(AIChatMessage(role: "assistant", text: reply.text,
                                      reasoning: reply.reasoning.isEmpty ? nil : reply.reasoning))
            chatMessages = list
            chatInput = ""
        } catch {
            chatError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        chatSending = false
    }

    // MARK: 底部按钮

    @ViewBuilder
    private var footer: some View {
        HStack(spacing: 12) {
            if phase == .ready || phase == .judging {
                Button {
                    Task { await generate() }
                } label: {
                    Label("换一题", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(phase == .judging)
                Spacer()
                if phase == .ready {
                    Button {
                        Task { await submit() }
                    } label: {
                        Label("提交答案", systemImage: "checkmark.circle")
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(question == nil || submitting || !canSubmit)
                }
            } else if phase == .judged {
                Button {
                    Task { await generate() }
                } label: {
                    Label("再来一题", systemImage: "arrow.triangle.2.circlepath")
                }
                Spacer()
                Button("完成") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            } else {
                Spacer()
            }
        }
        .padding(16)
    }

    private var canSubmit: Bool {
        guard let q = question else { return false }
        if q.questionType == .choice { return !selected.isEmpty }
        return !textAnswer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: 行为

    private func generate() async {
        guard phase != .generating, phase != .judging else { return }
        settings = AISettings.load()
        phase = .generating
        question = nil
        judged = nil
        errorText = nil
        selected = []
        textAnswer = ""
        chatMessages = []
        chatInput = ""
        chatError = nil
        chatSending = false
        do {
            let q = try await AIService.generateSimilar(for: source, settings: settings)
            question = q
            phase = .ready
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            phase = .idle
        }
    }

    private func submit() async {
        guard let q = question, !submitting else { return }
        errorText = nil

        if q.questionType == .choice {
            let correctSet = Set(q.correctOptions)
            let isRight = selected == correctSet
            var j = JudgeResult(correct: isRight, score: nil, comment: "",
                                addedMistake: false,
                                difficulty: Difficulty(rawValue: q.difficulty) ?? .defaultValue)
            if !isRight {
                addWrongMistake(q, wrongText: "", userOptions: selected, comment: "")
                j.addedMistake = true
            }
            judged = j
            phase = .judged
            return
        }

        // 主观题：发给 AI 判对错
        submitting = true
        phase = .judging
        let answer = textAnswer.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let reference = [q.answer.isEmpty ? "" : "答案：\(q.answer)", q.solution]
                .filter { !$0.isEmpty }
                .joined(separator: "\n\n")
            let g = try await AIService.gradeAnswer(questionTitle: q.title,
                                                    options: [],
                                                    referenceAnswer: reference,
                                                    studentAnswer: answer,
                                                    subject: source.subject,
                                                    mode: .similar,
                                                    settings: settings)
            var j = JudgeResult(correct: g.correct, score: g.score, comment: g.comment,
                                diff: g.diff,
                                addedMistake: false,
                                difficulty: Difficulty(rawValue: q.difficulty) ?? .defaultValue)
            if !g.correct {
                addWrongMistake(q, wrongText: answer, userOptions: [], comment: g.comment)
                j.addedMistake = true
            }
            judged = j
            phase = .judged
        } catch {
            errorText = "判分失败：" + ((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
            phase = .ready
        }
        submitting = false
    }

    /// 答错时自动建错题：学科、题目、正解、错解、难度、日期、出处等一并填好
    private func addWrongMistake(_ q: AISimilarQuestion,
                                 wrongText: String,
                                 userOptions: Set<Int>,
                                 comment: String) {
        let difficulty = Difficulty(rawValue: q.difficulty) ?? .defaultValue
        var reasonParts: [String] = []
        if !comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            reasonParts.append(comment.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if !q.pitfall.isEmpty {
            reasonParts.append("易错点：\(q.pitfall)")
        }
        let reasonText = reasonParts.joined(separator: "\n\n")

        let m = Mistake(
            subject: source.subject,
            title: q.title,
            reason: reasonText,
            questionType: q.questionType,
            wrongSolution: q.questionType == .choice ? "" : wrongText,
            correctSolution: q.questionType == .choice ? "" : (q.solution.isEmpty ? q.answer : q.solution),
            options: q.questionType == .choice ? q.options : [],
            correctOptions: q.questionType == .choice ? q.correctOptions : [],
            userOptions: q.questionType == .choice ? userOptions.sorted() : [],
            importance: source.importance,
            difficulty: difficulty,
            sourceXXX: "AI 同类题",
            sourceType: .homework,
            sourceDate: .now,
            folderID: source.folderID,
            chapterIDs: source.chapterIDList.isEmpty ? nil : source.chapterIDList,
            imageFileNames: [],
            createdAt: .now
        )
        context.insert(m)
        try? context.save()
    }
}
