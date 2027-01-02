import SwiftUI
import SwiftData

// MARK: - 数据

/// 一条追问记录（用户问 / AI 答）。首轮答案**不存这里**——它仍在 `aiRawJSON`，
/// 避免两份副本不一致；展示和发上下文时再拼到一起。
struct AIChatMessage: Codable, Identifiable, Equatable {
    var id: UUID
    /// "user" | "assistant"
    var role: String
    var text: String
    /// 仅 assistant：推理模型返回的 reasoning_content
    var reasoning: String?
    var date: Date

    var isUser: Bool { role == "user" }

    init(id: UUID = UUID(), role: String, text: String, reasoning: String? = nil, date: Date = .now) {
        self.id = id
        self.role = role
        self.text = text
        self.reasoning = reasoning
        self.date = date
    }
}

/// 一次追问的产出
struct AIChatReply {
    var text: String
    var reasoning: String
    var usage: AIUsage
}

enum AIChatLog {
    static func decode(_ raw: String?) -> [AIChatMessage] {
        guard let raw, !raw.isEmpty, let data = raw.data(using: .utf8) else { return [] }
        return (try? JSONDecoder().decode([AIChatMessage].self, from: data)) ?? []
    }

    /// 空数组存成 nil：字段干净，也没必要落一段 `[]`
    static func encode(_ messages: [AIChatMessage]) -> String? {
        guard !messages.isEmpty else { return nil }
        guard let data = try? JSONEncoder().encode(messages) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

/// 首轮（AI 生成的答案）的读取口，复习/突击/详情共用
enum AIFirstRound {
    static func answer(from mistake: Mistake) -> AIAnswer? {
        guard let raw = mistake.aiRawJSON, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return AIService.parse(raw)
    }

    static func rawText(from mistake: Mistake) -> String {
        (mistake.aiRawJSON ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - 共用展示：第一轮（重点突出）+ 后续追问

/// 复习背页、考前突击、详情页都能用的「AI 解答与追问」整块。
/// 第一轮用紫色强调卡（左边竖条 + 加粗大字），追问用左右气泡。
struct AIChatHistoryView: View {
    let mistake: Mistake
    /// 复习/突击里字号略收一点
    var compact = false

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()

    var body: some View {
        let messages = AIChatLog.decode(mistake.aiChatJSON)
        let answer = AIFirstRound.answer(from: mistake)
        let raw = AIFirstRound.rawText(from: mistake)
        if answer != nil || !messages.isEmpty || !raw.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(.purple)
                    Text("AI 解答与追问")
                        .font(compact ? .subheadline.bold() : .headline)
                    let rounds = messages.filter(\.isUser).count
                    if rounds > 0 {
                        Text("第一轮答案 + \(rounds) 轮追问")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                if let answer {
                    firstRoundCard(answer)
                } else if !raw.isEmpty {
                    rawFirstRoundCard(raw)
                }

                ForEach(messages) { message in
                    AIChatMessageRow(message: message, compact: compact, onDelete: nil)
                }
            }
        }
    }

    // 第一轮：整块紫卡 + 左侧竖条，字号比追问大一档
    private func firstRoundCard(_ answer: AIAnswer) -> some View {
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 2)
                .fill(Color.purple)
                .frame(width: 3)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text("第一轮 · AI 答案")
                        .font(.caption2.bold())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.purple.opacity(0.15))
                        .foregroundStyle(.purple)
                        .clipShape(Capsule())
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
                    if let t = mistake.aiGeneratedAt {
                        Text(Self.timeFormatter.string(from: t))
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                }

                // 答案 + 编号步骤 + 注：拼成 Markdown 文档渲染（marked + KaTeX）
                let doc = answer.markdownDocument
                if !doc.isEmpty {
                    SelfSizingMarkdownView(markdown: doc, fontSize: compact ? 13 : 14)
                }

                if let reasoning = mistake.aiReasoning, !reasoning.isEmpty {
                    AIChatFoldText(title: "思考过程（\(reasoning.count) 字）", text: reasoning)
                }
            }
            .padding(.vertical, 10)
            .padding(.trailing, 10)
        }
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.purple.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(Color.purple.opacity(0.25), lineWidth: 0.8)
        )
    }

    /// 首轮 JSON 解析不出来时：原样显示，不吞内容
    private func rawFirstRoundCard(_ raw: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("第一轮 · AI 答案（未解析成结构化）")
                .font(.caption2.bold())
                .foregroundStyle(.orange)
            Text(raw)
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private func confidenceColor(_ value: String) -> Color {
        switch value {
        case "high": return .green
        case "low": return .red
        default: return .orange
        }
    }
}

// MARK: - 单条气泡（详情页可删，复习/突击只读）

struct AIChatMessageRow: View {
    let message: AIChatMessage
    var compact = false
    /// nil = 只读（复习/突击）；给了才显示删除
    var onDelete: (() -> Void)?

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    var body: some View {
        VStack(alignment: message.isUser ? .trailing : .leading, spacing: 3) {
            HStack(spacing: 5) {
                if message.isUser { timeText }
                Text(message.isUser ? "我追问" : "AI 回答")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(message.isUser ? Color.blue : Color.purple)
                if !message.isUser { timeText }
                if let onDelete {
                    Button(action: onDelete) {
                        Image(systemName: "trash")
                            .font(.system(size: 10))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("删除这一条")
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                if message.isUser {
                    Text(message.text)
                        .font(.system(size: compact ? 12 : 12.5))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    // AI 回复用 Markdown + LaTeX（marked + KaTeX，离线渲染）
                    SelfSizingMarkdownView(markdown: message.text, fontSize: compact ? 12 : 13)
                }
                if let r = message.reasoning, !r.isEmpty {
                    AIChatFoldText(title: "思考过程（\(r.count) 字）", text: r)
                }
            }
            .padding(8)
            .frame(maxWidth: 560, alignment: .leading)
            .background((message.isUser ? Color.blue : Color.purple).opacity(message.isUser ? 0.07 : 0.05))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .frame(maxWidth: .infinity, alignment: message.isUser ? .trailing : .leading)
    }

    private var timeText: some View {
        Text(Self.timeFormatter.string(from: message.date))
            .font(.system(size: 9.5))
            .foregroundStyle(.tertiary)
    }
}

// MARK: - 折叠文本

/// 「思考过程」这类可折叠文字，气泡与首轮卡共用
struct AIChatFoldText: View {
    let title: String
    let text: String
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Button {
                withAnimation(.easeInOut(duration: 0.12)) { open.toggle() }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: open ? "chevron.down" : "chevron.right")
                        .font(.system(size: 8, weight: .semibold))
                    Text(open ? "\(title)（点收起）" : title)
                        .font(.system(size: 10.5))
                    Spacer()
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if open {
                Text(text)
                    .font(.system(size: 11))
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
}
