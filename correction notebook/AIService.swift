import Foundation
import AppKit
import Security

// MARK: - 设置（非敏感项存 UserDefaults，Key 存 Keychain）

struct AISettings: Equatable {
    var baseURL: String
    var model: String
    var temperature: Double
    /// 每天最多调用次数（超额直接拦住，防止误刷）
    var dailyLimit: Int
    /// 追加到请求体里的 JSON（供应商私有开关，如 {"thinking":{"type":"disabled"}}）
    var extraJSON: String
    /// 是否把题目截图一并发送（需模型支持图像输入）
    var sendImages: Bool
    /// 解题详细度：1 精简 ~ 5 详细（生成答案时写进提示词）
    var detailLevel: Int

    static let defaultBaseURL = "https://api.deepseek.com"

    static func load() -> AISettings {
        let d = UserDefaults.standard
        let rawDetail = d.object(forKey: "ai.detailLevel") as? Int ?? 3
        return AISettings(
            baseURL: d.string(forKey: "ai.baseURL") ?? defaultBaseURL,
            model: d.string(forKey: "ai.model") ?? "deepseek-flash",
            temperature: d.object(forKey: "ai.temperature") as? Double ?? 0.2,
            dailyLimit: d.object(forKey: "ai.dailyLimit") as? Int ?? 20,
            extraJSON: d.string(forKey: "ai.extraJSON") ?? "",
            sendImages: d.object(forKey: "ai.sendImages") as? Bool ?? false,
            detailLevel: min(max(rawDetail, 1), 5)
        )
    }

    func save() {
        let d = UserDefaults.standard
        d.set(baseURL, forKey: "ai.baseURL")
        d.set(model, forKey: "ai.model")
        d.set(temperature, forKey: "ai.temperature")
        d.set(dailyLimit, forKey: "ai.dailyLimit")
        d.set(extraJSON, forKey: "ai.extraJSON")
        d.set(sendImages, forKey: "ai.sendImages")
        d.set(min(max(detailLevel, 1), 5), forKey: "ai.detailLevel")
    }
}

// MARK: - Keychain

enum AIKeychain {
    private static let service = "CorrectionNotebook.DeepSeek"
    /// 「有没有 key」的本地缓存。界面只读它，绝不为了画界面去碰钥匙串。
    private static let cachedFlagKey = "ai.hasKey.cached"

    static func saveKey(_ key: String) {
        let data = Data(key.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "apiKey"
        ]
        SecItemDelete(query as CFDictionary)
        guard !key.isEmpty else {
            UserDefaults.standard.set(false, forKey: cachedFlagKey)
            return
        }
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        // 让「钥匙串访问」里能看懂这是什么：名字 + 说明（Passwords.app 不列这类条目）
        add[kSecAttrLabel as String] = "错题本 · AI API Key"
        add[kSecAttrDescription as String] = "Correction Notebook 的 AI 凭据，任意 OpenAI 兼容服务（仅本机）"
        let status = SecItemAdd(add as CFDictionary, nil)
        UserDefaults.standard.set(status == errSecSuccess, forKey: cachedFlagKey)
    }

    /// 界面用：只读本地布尔，不触发钥匙串授权弹窗
    static var hasKey: Bool { UserDefaults.standard.bool(forKey: cachedFlagKey) }

    static func loadKey() -> String { loadKeyDetailed().key }

    /// 取 key 并转成可读错误：被系统/用户拒绝 ≠ 没填，报错要分开
    static func requireKey() throws -> String {
        let (key, status) = loadKeyDetailed()
        if !key.isEmpty { return key }
        switch status {
        case errSecItemNotFound: throw AIError.noKey
        case errSecUserCanceled, errSecAuthFailed: throw AIError.keychainDenied
        default: throw AIError.noKey
        }
    }

    /// 真正读取（首次会弹「允许访问钥匙串」）。返回状态码，便于区分「没填」和「被拒绝」。
    static func loadKeyDetailed() -> (key: String, status: OSStatus) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: "apiKey",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data,
              let key = String(data: data, encoding: .utf8),
              !key.isEmpty else {
            // 条目真的不存在 → 把缓存纠正过来；只是被拒绝授权则不动缓存（key 还在）
            if status == errSecItemNotFound {
                UserDefaults.standard.set(false, forKey: cachedFlagKey)
            }
            return ("", status)
        }
        UserDefaults.standard.set(true, forKey: cachedFlagKey)
        return (key, status)
    }
}

// MARK: - 结果模型

/// 一次生成的全部产出：答案、原始 JSON、用量、模型内心独白（推理模型才有）
struct AIResult {
    var answer: AIAnswer
    var raw: String
    var usage: AIUsage
    var reasoning: String
}

/// 一次 OCR 的产出：识别出的题干文字、选项（无选项为空）、模型思考过程、原始正文
struct AIOCRResult {
    var text: String
    var options: [String] = []
    var reasoning: String
    var raw: String
}

struct AIAnswer {
    var thinking: String = ""
    var answer: String
    var steps: [String]
    var confidence: String     // high / medium / low
    var needsReview: Bool
    var notes: String

    var asPlainText: String {
        var parts: [String] = []
        if !answer.isEmpty { parts.append("答案：\(answer)") }
        if !steps.isEmpty {
            parts.append("步骤：")
            for (i, step) in steps.enumerated() {
                parts.append("\(i + 1). \(step)")
            }
        }
        if !notes.isEmpty { parts.append("注：\(notes)") }
        return parts.joined(separator: "\n")
    }

    var confidenceText: String {
        switch confidence {
        case "high": return "置信度 高"
        case "low": return "置信度 低"
        default: return "置信度 中"
        }
    }

    /// 首轮答案拼成 Markdown 文档（答案 + 编号步骤 + 注），交给 marked + KaTeX 渲染。
    /// 字段本身可能是 Markdown/LaTeX（提示词 v9 起），这里只负责接成一份文档。
    var markdownDocument: String {
        var parts: [String] = []
        if !answer.isEmpty { parts.append("**答案**：\(answer)") }
        if !steps.isEmpty {
            parts.append(steps.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n"))
        }
        if !notes.isEmpty { parts.append("注：\(notes)") }
        return parts.joined(separator: "\n\n")
    }
}

struct AIUsage {
    var promptTokens: Int
    var completionTokens: Int
    var total: Int { promptTokens + completionTokens }

    static let zero = AIUsage(promptTokens: 0, completionTokens: 0)
}

/// 本地额度台账：每日调用次数 + 本月累计 token。超额直接拦住，不发请求。
enum AIQuota {
    private static let dayKey = "ai.usage.day"
    private static let dayCountKey = "ai.usage.dayCount"
    private static let monthKey = "ai.usage.month"
    private static let monthTokensKey = "ai.usage.monthTokens"

    private static var dayStamp: String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    private static var monthStamp: String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM"
        return f.string(from: Date())
    }

    static func usedToday() -> Int {
        let d = UserDefaults.standard
        guard d.string(forKey: dayKey) == dayStamp else { return 0 }
        return d.integer(forKey: dayCountKey)
    }

    static func tokensThisMonth() -> Int {
        let d = UserDefaults.standard
        guard d.string(forKey: monthKey) == monthStamp else { return 0 }
        return d.integer(forKey: monthTokensKey)
    }

    static func remaining(limit: Int) -> Int {
        max(0, limit - usedToday())
    }

    static func ensureAvailable(limit: Int) throws {
        let used = usedToday()
        guard used < limit else {
            throw AIError.quotaExceeded(used: used, limit: limit)
        }
    }

    static func record(_ usage: AIUsage) {
        let d = UserDefaults.standard
        if d.string(forKey: dayKey) != dayStamp {
            d.set(dayStamp, forKey: dayKey)
            d.set(0, forKey: dayCountKey)
        }
        if d.string(forKey: monthKey) != monthStamp {
            d.set(monthStamp, forKey: monthKey)
            d.set(0, forKey: monthTokensKey)
        }
        d.set(d.integer(forKey: dayCountKey) + 1, forKey: dayCountKey)
        d.set(d.integer(forKey: monthTokensKey) + usage.total, forKey: monthTokensKey)
    }

    /// 「今日 3/20 次 · 本月 12.3k tokens」
    static func summary(limit: Int) -> String {
        let tokens = tokensThisMonth()
        let tokenText = tokens >= 1000 ? String(format: "%.1fk", Double(tokens) / 1000) : "\(tokens)"
        return "今日 \(usedToday())/\(limit) 次 · 本月 \(tokenText) tokens"
    }
}

enum AIError: LocalizedError {
    case noKey
    case badURL
    case imageNotSupported(String)
    case http(Int, String)
    case emptyResponse
    case badJSON(String)
    case noText
    case quotaExceeded(used: Int, limit: Int)
    case keychainDenied
    case outputTruncated(reasoningChars: Int)
    case imageUnavailable

    var errorDescription: String? {
        switch self {
        case .imageNotSupported(let raw):
            return "这个模型不接受图片输入（服务端原话：\(raw.prefix(120))）。到「AI 设置…」关掉「发送题目截图」，或换成带视觉的模型 id。"
        case .imageUnavailable:
            return "没有可识别的图片：题目图片文件丢失或读取失败，重新添加图片再试。"
        case .noKey: return "还没有填写 API Key（在「AI 设置…」里填）"
        case .badURL: return "Base URL 格式不对"
        case .http(let code, let msg):
            return "接口返回 \(code)：\(msg.isEmpty ? "无错误信息" : msg)"
        case .emptyResponse: return "模型没有返回内容"
        case .badJSON(let raw):
            return "返回内容不是预期的 JSON：\(raw.prefix(120))"
        case .noText:
            return "这道题没有文字题干（只有截图）。按当前设置，AI 只处理文字，先把题干写成文字再生成。"
        case .outputTruncated(let reasoningChars):
            if reasoningChars > 0 {
                return "模型把输出额度基本都花在思考上了（推理 \(reasoningChars) 字），正文没输出或没写完（finish_reason=length）。整卷批改已会自动把 max_tokens 提到 32768 并在被截断时关掉思考重试一次；仍失败时，把卷子拆成两次上传（每次少几页）、换一个思考更克制的模型，或在「AI 设置 → 额外请求参数」里设 {\"thinking\":{\"type\":\"disabled\"}} 或调高 max_tokens。"
            }
            return "输出被截断，正文为空（finish_reason=length）。整卷批改可把卷子拆成两次上传（每次少几页），或在「AI 设置 → 额外请求参数」里显式设置更高的 max_tokens。"
        case .keychainDenied:
            return "系统没有把你的 API Key 交给 App（钥匙串授权被拒绝）。再点一次生成，在弹窗上选「始终允许」；如果弹窗里没有这个选项，说明本次构建的签名变了（每次重新编译都会变），需要重新授权一次。"
        case .quotaExceeded(let used, let limit):
            return "今日额度已用完（\(used)/\(limit) 次），明天自动重置；需要更多可在「AI 设置…」里调高。"
        }
    }
}

// MARK: - 请求

enum AIService {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 90
        config.timeoutIntervalForResource = 120
        return URLSession(configuration: config)
    }()

    /// 长耗时请求（整卷批改这类要模型思考很久的）：单次请求 7 分钟、整体 20 分钟
    static let longSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 420
        config.timeoutIntervalForResource = 1200
        return URLSession(configuration: config)
    }()

    /// 拉取可用模型列表（GET /models）
    static func fetchModels(settings: AISettings) async throws -> [String] {
        let key = try AIKeychain.requireKey()
        guard let url = URL(string: settings.baseURL.trimmedSlash + "/models") else { throw AIError.badURL }
        var request = URLRequest(url: url)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")

        let (data, response) = try await session.data(for: request)
        try validate(response: response, data: data)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = obj["data"] as? [[String: Any]] else { return [] }
        return list.compactMap { $0["id"] as? String }.sorted()
    }

    /// 生成答案：题目文字 + 可选截图
    static func generate(for mistake: Mistake,
                         settings: AISettings) async throws -> AIResult {
        let key = try AIKeychain.requireKey()
        guard let url = URL(string: settings.baseURL.trimmedSlash + "/chat/completions") else { throw AIError.badURL }

        guard Self.canSend(mistake, sendImages: settings.sendImages) else { throw AIError.noText }
        try AIQuota.ensureAvailable(limit: settings.dailyLimit)

        let body = try makeBody(for: mistake, settings: settings)

        let first = try await send(body: body, url: url, key: key, withJSONMode: true)
        if let answer = parse(first.content) {
            AIQuota.record(first.usage)
            return AIResult(answer: answer, raw: first.content, usage: first.usage, reasoning: first.reasoning)
        }

        // 空内容或不合法 JSON 都再试一次：去掉 response_format（部分模型/网关不支持 JSON 模式，
        // 或推理模型会把额度全花在 reasoning 上导致 content 为空）
        let second = try await send(body: body, url: url, key: key, withJSONMode: false)
        let spent = AIUsage(promptTokens: first.usage.promptTokens + second.usage.promptTokens,
                            completionTokens: first.usage.completionTokens + second.usage.completionTokens)
        if let answer = parse(second.content) {
            AIQuota.record(spent)
            return AIResult(answer: answer, raw: second.content, usage: spent,
                            reasoning: second.reasoning.isEmpty ? first.reasoning : second.reasoning)
        }

        // 两次都没拿到可用正文 —— 把原因说清楚，别只报「没有返回内容」
        AIQuota.record(spent)
        throw explainFailure(first: first, second: second, settings: settings)
    }

    /// 归类章节：发题目 + 该学科的练习册目录，让模型挑序号（或提议新建章节）
    /// 返回的都是「目录序号」，由 ChapterMatchPlan 落成真实 UUID
    static func matchChapters(text: String, outline: String, settings: AISettings) async throws -> AIMatchResult {
        let key = try AIKeychain.requireKey()
        guard let url = URL(string: settings.baseURL.trimmedSlash + "/chat/completions") else { throw AIError.badURL }
        try AIQuota.ensureAvailable(limit: settings.dailyLimit)

        let userText = "题目：\n\(text)\n\n练习册目录：\n\(outline)"
        var body: [String: Any] = [
            "model": settings.model,
            "temperature": 0,          // 归类要稳定，不要发挥
            "messages": [
                ["role": "system", "content": chapterSystemPrompt],
                ["role": "user", "content": userText]
            ]
        ]
        if let extra = parseExtraParams(settings.extraJSON) {
            for (k, v) in extra { body[k] = v }
        }

        let first = try await send(body: body, url: url, key: key, withJSONMode: true)
        AIQuota.record(first.usage)
        if let match = AIChapterMatch.parse(first.content) {
            return AIMatchResult(match: match, reasoning: first.reasoning, raw: first.content)
        }

        // 网关不认 response_format：去掉再试一次
        let second = try await send(body: body, url: url, key: key, withJSONMode: false)
        AIQuota.record(second.usage)
        if let match = AIChapterMatch.parse(second.content) {
            return AIMatchResult(match: match,
                                 reasoning: second.reasoning.isEmpty ? first.reasoning : second.reasoning,
                                 raw: second.content)
        }
        throw explainFailure(first: first, second: second, settings: settings)
    }

    /// 归类用的提示词（和解题那份分开，互不干扰）
    /// 明确鼓励多选：综合题本来就横跨几节，只归一节会让复习时漏掉其余考点
    private static let chapterSystemPrompt = """
    你是把错题归入练习册章节的助教。用户给你一道错题和一份练习册目录，每行格式是「序号. 编号 标题」，缩进表示层级，【】是册名。
    任务：把这道题归到**所有真正考到的知识点所在的那一节**。综合题常常同时用好几个知识点，只挑一节会让复习时漏掉其余考点。
    只输出一个 JSON 对象，不要代码块、不要解释：
    {"picks":[序号,序号],"newChapters":[{"under":序号,"path":["父类","子类","目标章节"]}],"reason":"一句话依据"}

    规则：
    1. **优先多选**：解题真正用到几个知识点，就选几节，通常 1~3 个，最多 4 个。按贴切程度排序，最核心的那节放第一个。
    2. 判断标准是「解题必须用到它」：题干里出现某个词、或某节只是一笔带过的背景（如计算里顺便用了下的公式），都不算。不许为凑数多选。
    3. 选最具体的层级：同一支路上父章节和子章节都合适时，只选子章节（按父章节筛选时也能看到它的题），别把父子一起选。不同支路、不同册的章节，只要都真的考到了，可以同时选。
    4. 目录里确实没有合适位置时，才在 newChapters 里提议新建，最多 2 条。**新建必须按知识体系放对层级**——不要为了省事把很具体的知识点直接建在顶层、和「几何」「函数」这些大类并列：
       - 挂到已有章节下面：写 "under": 序号（必须是目录里已有的序号），path 写它下面要新建的层级（从粗到细，最后一项就是这道题实际归属的章节）；
       - 顶层新建（目录里连合适的父类都没有）：写 "workbook":"册名"（必须是【】里的原文，不写 under），path 从顶层写起；
       - 例：一道「整式与分式的互换实际类问题」的题，目录顶层只有「几何」「函数」等、没有代数分支时，应写
         {"workbook":"数学","path":["代数","代数式","整式与分式","整式与分式的互换实际类问题"]}
         而不是 {"workbook":"数学","path":["整式与分式的互换实际类问题"]}（那样它会和「几何」「函数」平级，层级不对）；
       - path 每一级用知识点短名（不写教材章号），每级不超过 14 个字；path 2~5 级（确属顶层大类时可以是 1 级）；同一层已有同名章节会自动复用，不会重复建；
       - 目录里已经有合适的父级章节时优先用 "under" 挂到它下面，path 只写缺的下级；旧的单级写法 {"under":序号,"title":"节名"} 也兼容，但只要有层级就优先用 path。
    5. 只看考查的知识点，不看难度、来源、题型。
    6. reason 一句话，引用题干或解法里的关键词，说明为什么是这几节；可以用 Markdown + LaTeX 排版（行内公式 $...$，独立公式 $$...$$）。
    7. 序号必须来自目录，禁止自己编。
    """

    /// 图片转文字（OCR）：把题目截图发给视觉模型，返回题干文字 +（选择题时）选项。
    /// 和「发送题目截图」开关无关 —— 用户点这个按钮，意图就是把图发出去识别。
    static func ocr(imageFileNames: [String], settings: AISettings) async throws -> AIOCRResult {
        let key = try AIKeychain.requireKey()
        guard let url = URL(string: settings.baseURL.trimmedSlash + "/chat/completions") else { throw AIError.badURL }
        try AIQuota.ensureAvailable(limit: settings.dailyLimit)

        var parts: [[String: Any]] = [
            ["type": "text", "text": "识别这些图片里的题目文字和选项，整理成可编辑的题干。"]
        ]
        for name in imageFileNames.prefix(3) {
            if let dataURL = Self.imageDataURL(named: name) {
                parts.append(["type": "image_url", "image_url": ["url": dataURL]])
            }
        }
        guard parts.count > 1 else { throw AIError.imageUnavailable }

        var body: [String: Any] = [
            "model": settings.model,
            "temperature": 0,          // 照抄，别发挥
            "messages": [
                ["role": "system", "content": ocrSystemPrompt],
                ["role": "user", "content": parts]
            ]
        ]
        if let extra = parseExtraParams(settings.extraJSON) {
            for (k, v) in extra { body[k] = v }
        }

        let first = try await send(body: body, url: url, key: key, withJSONMode: true)
        AIQuota.record(first.usage)
        if let parsed = parseOCR(first.content) {
            return AIOCRResult(text: parsed.text, options: parsed.options,
                               reasoning: first.reasoning, raw: first.content)
        }

        // 网关不认 response_format：去掉再试一次
        let second = try await send(body: body, url: url, key: key, withJSONMode: false)
        AIQuota.record(second.usage)
        if let parsed = parseOCR(second.content) {
            return AIOCRResult(text: parsed.text, options: parsed.options,
                               reasoning: second.reasoning.isEmpty ? first.reasoning : second.reasoning,
                               raw: second.content)
        }
        throw explainFailure(first: first, second: second, settings: settings)
    }

    /// OCR 提示词：只照抄题目本身，手写批注/老师红笔不算；选择题把选项单独拆出来。
    /// 输出是 Markdown + LaTeX（题目内容、选项现在都走 Markdown 渲染）。
    private static let ocrSystemPrompt = """
    你是 OCR 助手，把学生提供的题目图片转成可编辑的文字（Markdown + LaTeX）。只输出一个 JSON 对象，不要代码块、不要解释：
    {"text":"题干文字（Markdown + LaTeX）","options":["选项内容","选项内容"]}

    规则：
    1. 逐字照抄题干、公式；看不清的字写「□」占位，不要猜、不要补全题目。
    2. 排版（默认必须遵守）：text 与 options 都是 Markdown，数学式子必须写成 LaTeX —— 行内公式用 $...$，独立公式单独成行用 $$...$$，必须能被 KaTeX 渲染，不要写成 x^2、sqrt(3) 这类纯文本凑合；可用加粗、列表、表格。只有纯文字、无公式的句子才省略标记。
    3. 这是 JSON：字符串里的反斜杠必须按 JSON 规则转义（每个 \\ 写成 \\\\），否则解析失败。
    4. **选择题**：选项不要写进 text，按图中顺序放进 options 数组；每条只写选项内容，去掉「A.」「A、」「(A)」这类字母标号（字母由程序按顺序补），公式同样用 $...$。图上的字母顺序和数量以图为准，对/错判断题也算选项。
    5. 不是选择题、图上没有选项时，options 写 []。多小问的题干（含 (1)(2)）按顺序留在 text 里，保留原有换行与题号。
    6. 手写批注、涂改、草稿、老师红笔和得分不是题目内容，不要识别；只识别题目本身。
    7. 多张图片按顺序拼接（题干接题干，选项按出现顺序接进 options），图与图之间空一行。
    8. 图里没有题目文字就输出 {"text":"","options":[]}。
    """

    /// 容错解析 OCR 返回：优先取 JSON；模型直接给裸文本也接受（options 空）。
    /// 返回 nil 只代表「模型没给出可用正文」。
    static func parseOCR(_ raw: String) -> (text: String, options: [String])? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.hasPrefix("```") {
            if let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end {
                text = String(text[start...end])
            }
        }
        if let data = text.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let body = ((obj["text"] as? String) ?? (obj["content"] as? String)
                ?? (obj["result"] as? String) ?? (obj["ocr"] as? String) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let rawOptions = (obj["options"] as? [Any]) ?? (obj["choices"] as? [Any]) ?? []
            let options = rawOptions.compactMap { item -> String? in
                if let s = item as? String { return normalizeOption(s) }
                if let dict = item as? [String: Any] {
                    return normalizeOption((dict["text"] as? String) ?? (dict["content"] as? String) ?? "")
                }
                return nil
            }.filter { !$0.isEmpty }
            return (body, options)
        }
        return (text, [])
    }

    /// 去掉选项前的字母标号：「A. xxx」「A、xxx」「(A) xxx」「A：xxx」→「xxx」
    static func normalizeOption(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return s }
        let chars = Array(s)

        // 带括号：(A) / （A）
        if let first = chars.first, "([（".contains(first) {
            var j = 1
            while j < chars.count, chars[j] == " " { j += 1 }
            if j < chars.count, isLatinLetter(chars[j]) {
                var k = j + 1
                while k < chars.count, chars[k] == " " { k += 1 }
                if k < chars.count, ")]）".contains(chars[k]) {
                    var rest = String(chars[(k + 1)...]).trimmingCharacters(in: .whitespaces)
                    if let r = rest.first, ".、．:：".contains(r) {
                        rest = String(rest.dropFirst()).trimmingCharacters(in: .whitespaces)
                    }
                    s = rest
                    return s
                }
            }
        }

        // 裸字母 + 标点：A. / A、/ A) / A：
        if let first = chars.first, isLatinLetter(first) {
            var j = 1
            while j < chars.count, chars[j] == " " { j += 1 }
            if j < chars.count, ".、．:：)）".contains(chars[j]) {
                let rest = String(chars[(j + 1)...]).trimmingCharacters(in: .whitespaces)
                if !rest.isEmpty { return rest }
            }
        }
        return s
    }

    private static func isLatinLetter(_ ch: Character) -> Bool {
        guard let a = ch.asciiValue else { return false }
        return (a >= 65 && a <= 90) || (a >= 97 && a <= 122)
    }

    /// 两次尝试都失败时，判断到底是「截断」「只有思考没正文」还是「不是 JSON」
    static func explainFailure(first: (content: String, reasoning: String, finish: String, usage: AIUsage),
                                       second: (content: String, reasoning: String, finish: String, usage: AIUsage),
                                       settings: AISettings) -> AIError {
        let body = second.content.trimmingCharacters(in: .whitespacesAndNewlines)
        let hitLength = first.finish == "length" || second.finish == "length"

        if body.isEmpty {
            if hitLength || (!second.reasoning.isEmpty && second.content.isEmpty) {
                // 常见于推理模型：max_tokens 被 reasoning 吃光，正文还没开始就截断了
                return .outputTruncated(reasoningChars: second.reasoning.count)
            }
            return .emptyResponse
        }
        if hitLength { return .outputTruncated(reasoningChars: second.reasoning.count) }
        return .badJSON(body)
    }

    // MARK: 内部

    /// 图片 → base64 data URI（长边压到 1600、JPEG 0.7，避免几十 MB 原图直传）
    static func imageDataURL(named name: String, maxEdge: CGFloat = 1600, quality: CGFloat = 0.7) -> String? {
        guard let image = ImageStore.loadImage(named: name) else { return nil }
        var size = image.size
        if size.width < 1 || size.height < 1, let rep = image.representations.first {
            size = NSSize(width: rep.pixelsWide, height: rep.pixelsHigh)
        }
        guard size.width >= 1, size.height >= 1 else { return nil }

        let scale = min(1, maxEdge / max(size.width, size.height))
        let target = NSSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())

        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                                         pixelsWide: Int(target.width),
                                         pixelsHigh: Int(target.height),
                                         bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: target))
        NSGraphicsContext.restoreGraphicsState()

        guard let data = rep.representation(using: .jpeg, properties: [.compressionFactor: quality]) else { return nil }
        return "data:image/jpeg;base64," + data.base64EncodedString()
    }

    /// 把用户填的额外参数 JSON 解析成字典；空/非法返回 nil（非法时不发、不报错）
    static func parseExtraParams(_ raw: String) -> [String: Any]? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty,
              let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              !obj.isEmpty else { return nil }
        return obj
    }

    /// 能不能发：有文字，或允许发图且确实有图
    static func canSend(_ mistake: Mistake, sendImages: Bool) -> Bool {
        if hasUsableText(mistake) { return true }
        return sendImages && !mistake.imageFileNames.isEmpty
    }

    /// 有没有可用的文字题面（题干或选项）
    static func hasUsableText(_ mistake: Mistake) -> Bool {
        let title = mistake.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { return true }
        return mistake.options.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private static func validate(response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200..<300).contains(http.statusCode) else {
            let text = String(data: data, encoding: .utf8) ?? ""
            let lower = text.lowercased()
            if http.statusCode == 400,
               lower.contains("image") || lower.contains("vision") || lower.contains("modal") || lower.contains("multi") {
                throw AIError.imageNotSupported(text)
            }
            throw AIError.http(http.statusCode, text)
        }
    }

    static func send(body: [String: Any], url: URL, key: String, withJSONMode: Bool, longRunning: Bool = false) async throws -> (content: String, reasoning: String, finish: String, usage: AIUsage) {
        var payload = body
        if withJSONMode { payload["response_format"] = ["type": "json_object"] }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        if longRunning { request.timeoutInterval = 420 }

        let (data, response) = try await (longRunning ? longSession : session).data(for: request)
        try validate(response: response, data: data)

        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = obj["choices"] as? [[String: Any]],
              let first = choices.first else {
            AIDebugLog.logSend(url: url, body: body, jsonMode: withJSONMode,
                               status: (response as? HTTPURLResponse)?.statusCode ?? -1,
                               finish: "-", content: "", reasoning: "", raw: data)
            throw AIError.emptyResponse
        }

        let message = (first["message"] as? [String: Any]) ?? [:]
        let content = (message["content"] as? String) ?? ""
        // 推理类模型：思考过程单独放在 reasoning_content，正文可能很长一段后才出现
        let reasoning = (message["reasoning_content"] as? String) ?? ""
        let finish = (first["finish_reason"] as? String) ?? ""

        let usageObj = obj["usage"] as? [String: Any]
        let usage = AIUsage(promptTokens: usageObj?["prompt_tokens"] as? Int ?? 0,
                            completionTokens: usageObj?["completion_tokens"] as? Int ?? 0)

        AIDebugLog.logSend(url: url, body: body, jsonMode: withJSONMode,
                           status: (response as? HTTPURLResponse)?.statusCode ?? -1,
                           finish: finish, content: content, reasoning: reasoning, raw: data)
        return (content, reasoning, finish, usage)
    }

    private static func makeBody(for mistake: Mistake, settings: AISettings) throws -> [String: Any] {
        var text = ""
        // 只要填了选项就一起发（不依赖「题型」标记，避免标成主观题时选项被吞掉）
        let filledOptions = mistake.options.enumerated()
            .filter { !$0.element.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .map { (index: $0.offset, text: $0.element) }

        text += "学科：\(mistake.subject)\n"
        text += "题型：\(filledOptions.isEmpty ? "主观题" : "选择题（\(filledOptions.count) 个选项）")\n"
        if !mistake.title.isEmpty {
            text += "题目：\n\(mistake.title)\n"
        }
        if !filledOptions.isEmpty {
            text += "选项：\n"
            for option in filledOptions {
                text += "\(Letter.of(option.index)). \(option.text)\n"
            }
            text += "（字母即选项序号）\n"
        }
        // 错因与错误答案：都是学生自述，提示词里已声明「可能有错、只用来定位卡点」
        let reason = mistake.reason.trimmingCharacters(in: .whitespacesAndNewlines)
        if !reason.isEmpty {
            text += "错因（学生自述，可能有错）：\n\(reason)\n"
        }
        let wrong = mistake.wrongSolution.trimmingCharacters(in: .whitespacesAndNewlines)
        if !wrong.isEmpty {
            text += "错答（学生自述，可能是错的）：\n\(wrong)\n"
        }
        if mistake.sourceXXX.isEmpty == false {
            text += "来源：\(mistake.sourceXXX)\n"
        }

        // 正文部分：默认只发文字；开启「发送截图」时把前 3 张图压缩后附上
        let userContent = Self.multimodal(text: text, mistake: mistake, settings: settings)

        var payload: [String: Any] = [
            "model": settings.model,
            "temperature": settings.temperature,
            "messages": [
                ["role": "system", "content": Self.systemPrompt(detail: settings.detailLevel)],
                ["role": "user", "content": userContent]
            ]
        ]

        // 供应商私有参数（原样合并，覆盖同名键）：例如关掉思考、调 reasoning effort
        if let extra = Self.parseExtraParams(settings.extraJSON) {
            for (k, v) in extra { payload[k] = v }
        }
        return payload
    }

    /// 纯文字 → 多模态内容（开了发送截图且确实取到图时）。
    /// 生成答案与追问共用：追问的第一条 user 消息也得带上图，否则纯图题没法聊
    static func multimodal(text: String, mistake: Mistake, settings: AISettings) -> Any {
        guard settings.sendImages else { return text }
        var parts: [[String: Any]] = [["type": "text", "text": text]]
        for name in mistake.imageFileNames.prefix(3) {
            if let dataURL = Self.imageDataURL(named: name) {
                parts.append(["type": "image_url", "image_url": ["url": dataURL]])
            }
        }
        return parts.count > 1 ? parts : text
    }

    /// 追问用的题目上下文：题干、选项、错因、错答、正解、来源
    static func questionContextText(for mistake: Mistake) -> String {
        var text = ""
        let filledOptions = mistake.options.enumerated()
            .filter { !$0.element.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        text += "学科：\(mistake.subject)\n"
        text += "题型：\(filledOptions.isEmpty ? "主观题" : "选择题（\(filledOptions.count) 个选项）")\n"
        if !mistake.title.isEmpty {
            text += "题目：\n\(mistake.title)\n"
        }
        if !filledOptions.isEmpty {
            text += "选项：\n"
            for option in filledOptions {
                text += "\(Letter.of(option.offset)). \(option.element)\n"
            }
            text += "（字母即选项序号）\n"
        }
        let reason = mistake.reason.trimmingCharacters(in: .whitespacesAndNewlines)
        if !reason.isEmpty { text += "错因（学生自述，可能有错）：\n\(reason)\n" }
        let wrong = mistake.wrongSolution.trimmingCharacters(in: .whitespacesAndNewlines)
        if !wrong.isEmpty { text += "错答（学生自述，可能是错的）：\n\(wrong)\n" }
        let correct = mistake.correctSolution.trimmingCharacters(in: .whitespacesAndNewlines)
        if !correct.isEmpty { text += "正解（学生已记录）：\n\(correct)\n" }
        if !mistake.sourceXXX.isEmpty { text += "来源：\(mistake.sourceXXX)\n" }
        return text
    }

    /// 追问：题目 + 首轮答案 + 已有聊天记录 + 新问题，走标准多轮上下文
    static func followUp(for mistake: Mistake,
                         history: [AIChatMessage],
                         question: String,
                         settings: AISettings) async throws -> AIChatReply {
        let key = try AIKeychain.requireKey()
        guard let url = URL(string: settings.baseURL.trimmedSlash + "/chat/completions") else { throw AIError.badURL }
        guard canSend(mistake, sendImages: settings.sendImages) else { throw AIError.noText }
        try AIQuota.ensureAvailable(limit: settings.dailyLimit)

        var messages: [[String: Any]] = [["role": "system", "content": chatSystemPrompt]]

        // 第一条 user：题目（开图时同首轮一样附图）
        messages.append(["role": "user",
                         "content": Self.multimodal(text: "我做的这道错题：\n" + questionContextText(for: mistake),
                                                    mistake: mistake,
                                                    settings: settings)])

        // 首轮答案当 assistant 上下文（存的是 JSON，转成可读文本；解析不了就原样给）
        if let raw = mistake.aiRawJSON, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let firstText: String
            if let parsed = parse(raw) {
                firstText = "（我之前给出的答案）\n" + parsed.asPlainText
            } else {
                firstText = "（我之前给出的答案，原始输出）\n" + raw
            }
            messages.append(["role": "assistant", "content": firstText])
        }

        for item in history {
            messages.append(["role": item.isUser ? "user" : "assistant", "content": item.text])
        }
        messages.append(["role": "user", "content": question])

        var body: [String: Any] = [
            "model": settings.model,
            "temperature": settings.temperature,
            "messages": messages
        ]
        if let extra = parseExtraParams(settings.extraJSON) {
            for (k, v) in extra { body[k] = v }
        }

        let reply = try await send(body: body, url: url, key: key, withJSONMode: false)
        AIQuota.record(reply.usage)
        let text = reply.content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            if reply.finish == "length" || !reply.reasoning.isEmpty {
                throw AIError.outputTruncated(reasoningChars: reply.reasoning.count)
            }
            throw AIError.emptyResponse
        }
        return AIChatReply(text: text, reasoning: reply.reasoning, usage: reply.usage)
    }

    /// 追问的系统提示词：老师接着讲，不重新解题、不写客套话。
    /// 回复按 MathCalc 的约定用 Markdown + LaTeX（界面用 marked + KaTeX 的 WKWebView 渲染）。
    private static let chatSystemPrompt = """
    你是中国中学理科老师，正在和学生就一道错题追问讨论。对话里先给了题目和此前给出的答案，学生接着提问，你负责把这个问题讲透。
    规则：
    1. 先给结论，再给理由；不要从头重讲整道题，只在需要时引用其中一步或一个式子。
    2. 排版（默认必须遵守）：用 Markdown 与 LaTeX —— 行内公式用 $...$，独立公式单独成行用 $$...$$，必须能被 KaTeX 渲染，不要写成 x^2、sqrt(3) 这类纯文本凑合；列表、加粗、表格等 Markdown 语法正常使用。只有纯文字、无公式的短句才可省略标记。
    3. 直接输出回答正文（Markdown 原文），不要 JSON、不要代码围栏。
    4. 学生指出此前答案有误：先自己核对，确实错了就明确承认并给出更正；没错就说明为什么，并点出学生哪一步理解偏了。
    5. 学生问的内容和本题无关时，一句话拉回本题。
    6. 长度随问题大小，写完整句子，不写「好问题」「希望对你有帮助」这类客套，结尾不要反问。
    7. 不提你是 AI。
    """

    /// 解题详细度对应到提示词里的一行字（1 精简 ~ 5 详细）
    static func detailName(_ level: Int) -> String {
        switch level {
        case 1: return "极简"
        case 2: return "精简"
        case 3: return "标准"
        case 4: return "详细"
        default: return "极详细"
        }
    }

    private static func detailRule(_ level: Int) -> String {
        switch level {
        case 1: return "步骤 1~2 步：只写最关键的式子与结论，能省的解释全省，notes 最多一句。"
        case 2: return "步骤 2~3 步：每步一行写清算式，不展开说明。"
        case 3: return "步骤 3~5 步：每步一句话，写清算式或依据；不写「解得」「易知」。"
        case 4: return "步骤 5~7 步：每步写清用了什么公式/定理/变形依据，关键处点明为什么。"
        default: return "步骤 6~10 步：每一步的依据、易错点都写透；notes 给出检查要点或另一种思路的提示。"
        }
    }

    /// 提示词版本：10 = 明确 confidence 三档标准（避免一律填 medium）；9 = steps/notes（及 answer）要求 Markdown + LaTeX（界面用 marked + KaTeX 渲染）；8 = 详细度并入提示词
    static let promptVersion = 10

    static func systemPrompt(detail: Int) -> String {
        let level = min(max(detail, 1), 5)
        return """
        你是中国中学理科老师，帮学生核对错题答案。只输出一个 JSON 对象，不要额外文字、不要代码块：
        {"answer":"最终答案，简短；数学用精确形式（如 2√3、3/2），不用近似小数","steps":["步骤1","步骤2"],"confidence":"high|medium|low","needsReview":true,"notes":"补充，无则空串"}

        规则：
        1. 不要复述题目，不要解释你在想什么；过程只放 steps。
        2. 解题详细度 \(level)/5（\(detailName(level))）：\(detailRule(level))
        3. 排版（默认必须遵守）：steps 与 notes 用 Markdown + LaTeX —— 行内公式用 $...$，独立公式单独成行用 $$...$$，必须能被 KaTeX 渲染，不要写成 x^2、sqrt(3) 这类纯文本凑合；列表、加粗、表格可正常用。只有纯文字、无公式的句子才省略标记。steps 每项只写这一步内容，不要自带序号。answer 只写简短结论本身（选择题写字母），不要 Markdown 结构，含公式时同样用 $...$ 包住。
        4. 这是 JSON：字符串里的反斜杠必须按 JSON 规则转义（每个 \\ 写成 \\\\），否则解析失败。
        5. 有选项时 answer 填字母（B 或 AC），notes 说明最易误选项为何排除；字母沿用题目标注，勿重编号。
        6. 学生自述的错因/错答可能有错：以题目为准独立求解，只用它定位卡点，别顺着错误思路推；与题目矛盾时在 notes 一句指出。
        7. confidence 按你对答案的实际把握填 high / medium / low：high = 条件充分、能独立完整解出并复核一致（绝大多数正常题目都应是 high，不要为求稳一律填 medium）；medium = 基本能解，但有一步或一个条件不太确定；low = 无图片 / 条件不足 / 题目有歧义，此时 needsReview=true 并在 notes 写明缺什么，绝不编造。
        8. 不提你是 AI。
        """
    }

    /// 容错解析：模型偶尔会在 JSON 外包一层 ```json
    static func parse(_ raw: String) -> AIAnswer? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            if let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}") {
                text = String(text[start...end])
            }
        }
        guard let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }

        let thinking = (obj["thinking"] as? String) ?? (obj["analysis"] as? String) ?? (obj["reasoning"] as? String) ?? ""
        let answer = (obj["answer"] as? String) ?? ""
        let steps = (obj["steps"] as? [Any])?.compactMap { value -> String? in
            if let s = value as? String { return s }
            if let d = value as? [String: Any] { return (d["text"] as? String) ?? (d["step"] as? String) }
            return nil
        } ?? []
        let confidence = (obj["confidence"] as? String)?.lowercased() ?? "medium"
        let needsReview = (obj["needsReview"] as? Bool) ?? (obj["needs_review"] as? Bool) ?? false
        let notes = (obj["notes"] as? String) ?? ""

        guard !answer.isEmpty || !steps.isEmpty else { return nil }
        return AIAnswer(thinking: thinking, answer: answer, steps: steps, confidence: confidence,
                        needsReview: needsReview, notes: notes)
    }
}

// MARK: - 小工具

enum Letter {
    static func of(_ index: Int) -> String {
        guard index >= 0, index < 26 else { return "\(index + 1)" }
        return String(UnicodeScalar(UInt8(65 + index)))
    }
}

extension String {
    var trimmedSlash: String {
        var s = trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }
}

// MARK: - 诊断日志（只记报文，不含 API Key）

/// 排查「模型没返回内容」这类问题用。写到 /tmp/cn-ai.log，不含 Key、不含题干。
enum AIDebugLog {
    /// 沙箱应用写不了 /tmp，必须用容器内的临时目录
    private static let url = FileManager.default.temporaryDirectory.appendingPathComponent("cn-ai.log")

    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    static func logSend(url endpoint: URL,
                        body: [String: Any],
                        jsonMode: Bool,
                        status: Int,
                        finish: String,
                        content: String,
                        reasoning: String,
                        raw: Data) {
        let model = (body["model"] as? String) ?? "-"
        let maxTokens = (body["max_tokens"] as? Int).map(String.init) ?? "-"
        let text = String(data: raw, encoding: .utf8) ?? "(非 UTF-8)"
        let brief = text.count > 700 ? String(text.prefix(700)) + "…" : text

        var lines: [String] = []
        lines.append("[\(stamp.string(from: Date()))] \(endpoint.host ?? "?")\(endpoint.path)")
        lines.append("  model=\(model) max_tokens=\(maxTokens) jsonMode=\(jsonMode) status=\(status) finish=\(finish)")
        lines.append("  contentLen=\(content.count) reasoningLen=\(reasoning.count) rawLen=\(text.count)")
        if !content.isEmpty { lines.append("  content头部：\(content.prefix(160))") }
        if !reasoning.isEmpty { lines.append("  reasoning头部：\(reasoning.prefix(160))") }
        lines.append("  raw：\(brief)")
        lines.append("")

        guard let data = lines.joined(separator: "\n").data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }
}
