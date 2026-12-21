import SwiftUI
import SwiftData

// MARK: - 详情页里的 AI 答案区块

struct AIAnswerSection: View {
    @Bindable var mistake: Mistake
    @Environment(\.modelContext) private var context

    @State private var settings = AISettings.load()
    @State private var loading = false
    @State private var errorText: String?
    @State private var showingSettings = false
    @State private var showingFullText = false
    @State private var showThinking = false
    /// 解题详细度（1 精简 ~ 5 详细），改动即存 UserDefaults
    @State private var detailLevel = AISettings.load().detailLevel
    // 追问
    @State private var chatInput = ""
    @State private var chatSending = false
    @State private var chatError: String?

    private var draft: AIAnswer? {
        guard let raw = mistake.aiRawJSON, !raw.isEmpty else { return nil }
        return AIService.parse(raw)
    }

    private var isAdopted: Bool { mistake.aiState == "adopted" }
    /// 库里是否存过 AI 内容（不管是不是草稿、能不能解析）
    private var hasSaved: Bool {
        guard let raw = mistake.aiRawJSON else { return false }
        return !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .foregroundStyle(.purple)
                Text("AI 答案")
                    .font(.headline)
                if AIKeychain.hasKey {
                    Text(settings.model)
                        .font(.caption2)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.purple.opacity(0.12))
                        .foregroundStyle(.purple)
                        .clipShape(Capsule())
                }
                Spacer()
                Button("AI 设置…") { showingSettings = true }
                    .buttonStyle(.link)
                    .font(.caption)
            }

            // 解题详细度：改的是提示词里要求的步骤数与展开程度
            HStack(spacing: 8) {
                Text("解题详细度")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Picker("解题详细度", selection: $detailLevel) {
                    ForEach(1...5, id: \.self) { level in
                        Text(AIService.detailName(level)).tag(level)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
                .frame(width: 250)
                .help("1 极简 ~ 5 极详细：越靠右步骤越多、依据写得越透")
                Text("1 精简 ←→ 5 详细")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Spacer()
            }
            .onChange(of: detailLevel) { _, new in
                settings.detailLevel = new
                settings.save()
            }

            if loading {
                generatingCard
            } else if let errorText {
                Text(errorText)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.06))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                generateButton("重试")
            } else if let answer = draft {
                draftCard(answer, isAdopted: isAdopted)
            } else if hasSaved, let raw = mistake.aiRawJSON {
                // JSON 解析不出来（模型返回被截断/多包了一层）→ 原样显示，不吞内容
                rawCard(raw)
            } else {
                HStack(spacing: 10) {
                    generateButton("用 \(settings.model) 生成答案")
                    Text(emptyHint)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }



            HStack(spacing: 8) {
                Image(systemName: "gauge.with.dots.needle.33percent")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(AIQuota.summary(limit: settings.dailyLimit))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                if !AIService.hasUsableText(mistake), !mistake.imageFileNames.isEmpty {
                    Text(settings.sendImages
                         ? "· 本题只有截图：会把 \(min(mistake.imageFileNames.count, 3)) 张图发给模型"
                         : "· 本题只有截图：在「AI 设置…」开启「发送题目截图」后才能走 AI")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
                Spacer()
            }

            Divider().padding(.top, 2)
            chatSection
        }
        .sheet(isPresented: $showingSettings) {
            AISettingsSheet()
        }
        .onAppear {
            settings = AISettings.load()
            detailLevel = settings.detailLevel
        }
    }

    // MARK: 追问 AI

    private var chatMessages: [AIChatMessage] { AIChatLog.decode(mistake.aiChatJSON) }

    @ViewBuilder
    private var chatSection: some View {
        let messages = chatMessages
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "bubble.left.and.bubble.right")
                    .font(.system(size: 11))
                    .foregroundStyle(.purple)
                Text("追问 AI")
                    .font(.system(size: 12, weight: .semibold))
                if !messages.isEmpty {
                    Text("\(messages.filter(\.isUser).count) 轮 · 每次都会带上首轮答案和全部聊天记录")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if !messages.isEmpty {
                    Button("清空聊天") { clearChat() }
                        .buttonStyle(.link)
                        .font(.caption2)
                        .help("只删追问记录，首轮 AI 答案保留")
                }
            }

            if !messages.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(messages) { message in
                        AIChatMessageRow(message: message, onDelete: { deleteChatMessage(message.id) })
                    }
                }
            }

            if hasSaved {
                HStack(alignment: .bottom, spacing: 8) {
                    TextField("接着问，比如：这一步为什么想到提公因式？", text: $chatInput, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(1...4)
                        .font(.system(size: 12.5))
                        .disabled(chatSending)
                        .onSubmit { Task { await sendFollowUp() } }
                    Button {
                        Task { await sendFollowUp() }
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
            } else {
                Text("先生成答案，再在这里追问 —— 追问会带上题目、首轮答案和之前的聊天记录。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if let chatError {
                Label(chatError, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.purple.opacity(0.03))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func deleteChatMessage(_ id: UUID) {
        var list = chatMessages
        list.removeAll { $0.id == id }
        mistake.aiChatJSON = AIChatLog.encode(list)
        try? context.save()
    }

    private func clearChat() {
        mistake.aiChatJSON = nil
        chatError = nil
        try? context.save()
    }

    private func sendFollowUp() async {
        let question = chatInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !chatSending else { return }
        guard hasSaved else {
            chatError = "先生成答案，AI 才有上下文可以接着讲。"
            return
        }
        settings = AISettings.load()
        if settings.detailLevel != detailLevel { settings.detailLevel = detailLevel }

        chatSending = true
        chatError = nil
        let history = chatMessages
        // 失败不落库：问题留在输入框里，重试不会把同一句话发两遍
        do {
            let reply = try await AIService.followUp(for: mistake, history: history,
                                                     question: question, settings: settings)
            var list = history
            list.append(AIChatMessage(role: "user", text: question))
            list.append(AIChatMessage(role: "assistant", text: reply.text,
                                      reasoning: reply.reasoning.isEmpty ? nil : reply.reasoning))
            mistake.aiChatJSON = AIChatLog.encode(list)
            chatInput = ""
            try? context.save()
        } catch {
            chatError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        chatSending = false
    }

    private var emptyHint: String {
        if !AIKeychain.hasKey { return "还没填 API Key，先打开「AI 设置…」" }
        if !AIService.canSend(mistake, sendImages: settings.sendImages) {
            return "这道题只有截图：去「AI 设置…」打开「发送题目截图」，或先把题干写成文字"
        }
        if AIQuota.remaining(limit: settings.dailyLimit) <= 0 { return "今日额度用完，明天自动重置" }
        return settings.sendImages
            ? "会发送文字 + 最多 3 张截图（长边压到 1600）"
            : "只发送文字（题干 / 选项 / 来源），截图不会外发"
    }

    private func generateButton(_ title: String) -> some View {
        Button {
            Task { await generate() }
        } label: {
            Label(title, systemImage: "sparkles")
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(!AIKeychain.hasKey
                  || !AIService.canSend(mistake, sendImages: settings.sendImages)
                  || AIQuota.remaining(limit: settings.dailyLimit) <= 0)
    }

    /// 生成中的占位：不再边收边渲染（逐字刷新会把整页重绘，反而更卡）
    private var generatingCard: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text("正在生成，推理模型通常要 20–60 秒…")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.purple.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    private func draftCard(_ answer: AIAnswer, isAdopted: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(answer.confidenceText)
                    .font(.caption2.bold())
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(confidenceColor(answer.confidence).opacity(0.15))
                    .foregroundStyle(confidenceColor(answer.confidence))
                    .clipShape(Capsule())
                if answer.needsReview {
                    Text("需要人工核对")
                        .font(.caption2.bold())
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.orange.opacity(0.15))
                        .foregroundStyle(.orange)
                        .clipShape(Capsule())
                }
                Spacer()
                if !isAdopted {
                    Text("草稿")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            let think = thinkingText(answer)
            if !think.isEmpty {
                thinkingBlock(think)
            }

            // 答案 / 步骤 / 注拼成一份 Markdown 文档，统一走 marked + KaTeX 渲染
            let doc = answer.markdownDocument
            if !doc.isEmpty {
                SelfSizingMarkdownView(markdown: doc, fontSize: 13)
            }

            if let saved = savedLine {
                Text(saved)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }

            HStack(spacing: 8) {
                if isAdopted {
                    Label("已写入正解（下方内容仍保留）", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                    Button("丢弃这条 AI 记录") { discard() }
                        .buttonStyle(.link)
                        .controlSize(.small)
                } else {
                    Button("采纳到正解") { adopt(answer) }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    Button("复制") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(answer.asPlainText, forType: .string)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    Button("丢弃") { discard() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                Spacer()
                Button("重新生成") { Task { await generate() } }
                    .buttonStyle(.link)
                    .controlSize(.small)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.purple.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Color.purple.opacity(0.15), lineWidth: 0.5)
        )
    }

    @ViewBuilder
    private func rawCard(_ raw: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("未解析成结构化答案")
                    .font(.caption2.bold())
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Color.orange.opacity(0.15))
                    .foregroundStyle(.orange)
                    .clipShape(Capsule())
                Spacer()
            }
            Text(raw)
                .font(.system(size: 12, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if let saved = savedLine {
                Text(saved)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Button("复制") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(raw, forType: .string)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                Button("丢弃") { discard() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Spacer()
                Button("重新生成") { Task { await generate() } }
                    .buttonStyle(.link)
                    .controlSize(.small)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Color.orange.opacity(0.15), lineWidth: 0.5)
        )
    }

    /// 推理模型返回的 reasoning_content + 模型写下的 thinking，合成一段
    /// 思考过程 = 模型自己返回的 reasoning_content；
    /// 早期草稿（提示词 v5）曾要求它另写一份 thinking，那个字段已废弃，只在没有 reasoning 时兜底显示。
    private func thinkingText(_ answer: AIAnswer) -> String {
        let reasoning = (mistake.aiReasoning ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !reasoning.isEmpty { return reasoning }
        return answer.thinking.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 可折叠的「思考过程」：折叠时露一句话，展开看全文（灰色斜体，像草稿纸）
    @ViewBuilder
    private func thinkingBlock(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.12)) { showThinking.toggle() }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "brain")
                        .font(.system(size: 10, weight: .medium))
                    Text(showThinking ? "思考过程（点收起）" : "思考过程 · \(thinkingPreview(text))")
                        .font(.system(size: 11))
                        .lineLimit(1)
                    Image(systemName: showThinking ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8, weight: .semibold))
                    Spacer()
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showThinking {
                Text(text)
                    .font(.system(size: 12))
                    .italic()
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.07))
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
        }
    }

    private func thinkingPreview(_ text: String) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: " ")
        return flat.count > 40 ? String(flat.prefix(40)) + "…" : flat
    }

    /// 「已存于本题 · flash · 提示词 v2 · 详细度 3/5 · 13:39 生成」
    private var savedLine: String? {
        guard mistake.aiRawJSON != nil else { return nil }
        var parts = ["已存于本题"]
        if let model = mistake.aiModel, !model.isEmpty { parts.append(model) }
        if let v = mistake.aiPromptVersion { parts.append("提示词 v\(v)") }
        if let d = mistake.aiDetail { parts.append("详细度 \(d)/5") }
        if let t = mistake.aiGeneratedAt {
            let f = DateFormatter()
            f.dateFormat = "MM-dd HH:mm"
            parts.append("\(f.string(from: t)) 生成")
        }
        return parts.joined(separator: " · ")
    }

    private func confidenceColor(_ value: String) -> Color {
        switch value {
        case "high": return .green
        case "low": return .red
        default: return .orange
        }
    }

    // MARK: 动作

    private func generate() async {
        guard !loading else { return }
        settings = AISettings.load()
        loading = true
        errorText = nil
        // 重新生成 = 放弃上一次：请求发出前就清空，失败也不会留下一份过期草稿
        clearDraft()
        try? context.save()
        do {
            let result = try await AIService.generate(for: mistake, settings: settings)
            mistake.aiRawJSON = result.raw
            mistake.aiState = "draft"
            mistake.aiModel = settings.model
            mistake.aiPromptVersion = AIService.promptVersion
            // 模型自己的思考（reasoning_content）就是展示用的「思考过程」
            mistake.aiReasoning = result.reasoning.isEmpty ? nil : result.reasoning
            mistake.aiGeneratedAt = .now
            mistake.aiDetail = detailLevel
            showThinking = false
            try? context.save()
            // needsReview 只在卡片里标黄，不占用错误位（否则卡片被顶掉，看着像没保存）
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        loading = false
    }

    /// 清掉这道题上保存的 AI 内容（首轮答案 + 追问记录；正解/错因不动）
    private func clearDraft() {
        mistake.aiRawJSON = nil
        mistake.aiState = nil
        mistake.aiModel = nil
        mistake.aiPromptVersion = nil
        mistake.aiReasoning = nil
        mistake.aiGeneratedAt = nil
        mistake.aiDetail = nil
        // 追问是围绕旧答案展开的：答案要重生成/丢弃，聊天记录一起清，免得上下文对不上
        mistake.aiChatJSON = nil
        chatError = nil
    }

    private func adopt(_ answer: AIAnswer) {
        let text = answer.asPlainText
        if mistake.correctSolution.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            mistake.correctSolution = text
        } else {
            mistake.correctSolution += "\n\n—— AI 补充 ——\n" + text
        }
        mistake.aiState = "adopted"
        // 有选项时把答案字母换算成索引（支持多选，如 "AC" → [0, 2]）
        let letters = answer.answer.uppercased().filter { $0.isLetter }
        let indices = letters.compactMap { ch -> Int? in
            guard let ascii = ch.asciiValue else { return nil }
            let index = Int(ascii) - 65
            return (index >= 0 && index < mistake.options.count) ? index : nil
        }
        if !indices.isEmpty {
            mistake.correctOptions = indices.sorted()
        }
        try? context.save()
    }

    private func discard() {
        clearDraft()
        try? context.save()
    }
}

// MARK: - AI 设置面板

struct AISettingsSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var settings = AISettings.load()
    @State private var keyInput = ""
    @State private var models: [String] = []
    @State private var status: String?
    @State private var busy = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "sparkles").foregroundStyle(.purple)
                Text("AI 设置").font(.title3.bold())
                Spacer()
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(16)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    labeled("API Key（任意 OpenAI 兼容服务）") {
                        SecureField(AIKeychain.hasKey ? "已保存（留空则不改）" : "sk-… 或中转站的 key", text: $keyInput)
                            .textFieldStyle(.roundedBorder)
                    }

                    labeled("Base URL") {
                        TextField("https://api.deepseek.com", text: $settings.baseURL)
                            .textFieldStyle(.roundedBorder)
                    }

                    labeled("模型（可自定义，填接口支持的任一 id）") {
                        HStack(spacing: 8) {
                            TextField("例如 deepseek-flash / deepseek-pro", text: $settings.model)
                                .textFieldStyle(.roundedBorder)
                            if !models.isEmpty {
                                Menu {
                                    ForEach(models, id: \.self) { id in
                                        Button(id) { settings.model = id }
                                    }
                                } label: {
                                    Image(systemName: "chevron.down.circle")
                                }
                                .menuStyle(.borderlessButton)
                                .frame(width: 24)
                                .help("从接口返回的模型里选")
                            }
                            Button(busy ? "拉取中…" : "拉取列表") { Task { await loadModels() } }
                                .controlSize(.small)
                                .disabled(busy)
                        }
                    }

                    Toggle("走 JSON 模式（部分模型不支持，失败会自动重试）", isOn: jsonMode)

                    Toggle(isOn: $settings.sendImages) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("发送题目截图（需模型支持图像输入）")
                                .font(.system(size: 12))
                            Text("开启后最多附 3 张图（长边压到 1600、JPEG）。模型不支持会报 400，届时关掉即可。截图含校内题目，是否外发自行判断。")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .onChange(of: settings.sendImages) { _, _ in settings.save() }

                    labeled("额外请求参数（JSON，可留空）") {
                        VStack(alignment: .leading, spacing: 4) {
                            TextEditor(text: $settings.extraJSON)
                                .font(.system(size: 11, design: .monospaced))
                                .frame(height: 46)
                                .padding(4)
                                .background(Color.secondary.opacity(0.06))
                                .clipShape(RoundedRectangle(cornerRadius: 5))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 5)
                                        .strokeBorder(Color.secondary.opacity(0.15), lineWidth: 0.5)
                                )
                            Text(extraJSONHint)
                                .font(.caption2)
                                .foregroundStyle(AIService.parseExtraParams(settings.extraJSON) == nil
                                                 && !settings.extraJSON.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                                 ? .orange : .secondary)
                        }
                    }

                    labeled("每日调用上限") {
                        HStack(spacing: 8) {
                            Stepper(value: $settings.dailyLimit, in: 1...200, step: 5) {
                                Text("\(settings.dailyLimit) 次/天")
                                    .font(.system(size: 12, design: .rounded))
                            }
                            Spacer()
                            Text(AIQuota.summary(limit: settings.dailyLimit))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Text("默认只发送文字（题干、选项、来源、错因）。开启「发送题目截图」后才会附图，纯图片题也就能用 AI 了。模型可自定义；换到更贵的模型时，每日次数与 token 台账会先把你拦住。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 8) {
                        Button("测试连接") { Task { await test() } }
                            .controlSize(.small)
                        if let status {
                            Text(status)
                                .font(.caption)
                                .foregroundStyle(status.hasPrefix("✓") ? .green : .red)
                        }
                    }

                    Text("Key 保存在 macOS 钥匙串（Keychain），不写进任何数据文件或日志；请求只在点「生成」时发出。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
            }

            Divider()

            HStack {
                Spacer()
                Button("保存") { saveAndClose() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 520, height: 460)
        .onAppear {
            if !AIKeychain.hasKey { keyInput = "" }
        }
    }

    @AppStorage("ai.useJSONMode") private var useJSONMode = true
    private var jsonMode: Binding<Bool> {
        Binding(get: { useJSONMode }, set: { useJSONMode = $0 })
    }

    /// 额外参数解析状态提示
    private var extraJSONHint: String {
        let raw = settings.extraJSON.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty {
            return "不同供应商关思考的字段不一样，例如 DeepSeek 系 {\"thinking\":{\"type\":\"disabled\"}}、通义系 {\"enable_thinking\":false}。填错不影响保存，但发请求前会被忽略。"
        }
        if AIService.parseExtraParams(raw) == nil {
            return "不是合法 JSON 对象，这次不会生效，检查一下括号和引号。"
        }
        return "会原样合并进请求体（同名键覆盖默认值）。"
    }

    /// 「标签 + 控件」的小排版，设置面板通用
    private func labeled<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            content()
        }
    }

    private func saveAndClose() {
        let trimmed = keyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { AIKeychain.saveKey(trimmed) }
        settings.save()
        dismiss()
    }

    private func loadModels() async {
        busy = true
        status = nil
        if !keyInput.isEmpty { AIKeychain.saveKey(keyInput.trimmingCharacters(in: .whitespacesAndNewlines)) }
        do {
            let list = try await AIService.fetchModels(settings: settings)
            models = list
            status = list.isEmpty ? "接口没有返回模型列表（可手填模型 id）" : "✓ 拿到 \(list.count) 个模型，点右侧箭头可选"
            if !list.isEmpty, !list.contains(settings.model), settings.model.isEmpty {
                settings.model = list[0]
            }
        } catch {
            status = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        busy = false
    }

    private func test() async {
        busy = true
        status = "测试中…"
        if !keyInput.isEmpty { AIKeychain.saveKey(keyInput.trimmingCharacters(in: .whitespacesAndNewlines)) }
        settings.save()
        do {
            let probe = Mistake(subject: "数学", title: "计算 1+1 的值。", reason: "", wrongSolution: "", correctSolution: "")
            let result = try await AIService.generate(for: probe, settings: settings)
            status = "✓ 通了：\(result.answer.answer.prefix(20))（\(result.usage.total) tokens）"
        } catch {
            status = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        busy = false
    }
}
