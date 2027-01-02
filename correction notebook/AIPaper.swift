import Foundation

// MARK: - V5 · AI 能力：同类题、主观题判分、整卷批改

/// 判分场景：复习掌握度 / 同类题对错
enum AIGradeMode {
    case mastery
    case similar
}

/// 一次主观题判分的结果
struct AIGradeResult {
    /// 0~10 的掌握度 / 得分（整数）
    var score: Int
    /// 是否基本做对（同类题据此决定是否加入错题本）
    var correct: Bool
    /// 一两句点评（Markdown + LaTeX）
    var comment: String
    /// 作答对比：keep 加粗 / add 绿 / remove 红删除线 / praise 蓝粗体 + 批注（note）
    var diff: [PaperDiffSegment] = []
    var reasoning: String
    var raw: String
}

/// AI 出的一道同类题（不落库，作答后才决定是否变成错题）
struct AISimilarQuestion {
    var questionType: QuestionType
    var title: String
    var options: [String]
    var correctOptions: [Int]
    /// 参考答案（主观题简短结论 / 选择题字母）
    var answer: String
    /// 完整解答（Markdown + LaTeX）
    var solution: String
    /// 易错点，用来填错题的错因
    var pitfall: String
    /// 0~8（同 Difficulty.rawValue）
    var difficulty: Int
}

struct AIPaperResult {
    var payload: PaperPayload
    var reasoning: String
    var raw: String
}

/// 编辑页「一键 AI 补充」的结果：看题目图片（或已填文字），识别（或补出）学生的错误作答，
/// 并补齐整条错题记录 + 结构化 AI 解答（保存后详情页「AI 答案」直接可看、可追问）。
struct AIFillResult {
    /// 识别到的题型（nil = 没识别出来，保持编辑器当前值）
    var questionType: QuestionType? = nil
    /// 题干（选择题不含选项）
    var title: String = ""
    /// 选择题选项（已去字母标号）
    var options: [String] = []
    /// 选择题正确选项下标
    var correctOptions: [Int] = []
    /// 选择题学生所选下标（图上没有作答时 = AI 补的典型错选）
    var studentOptions: [Int] = []
    /// 主观题：学生的作答/错误解法（图里没有作答时 = AI 补的典型错解）
    var studentAnswer: String = ""
    /// AI 判定的学科（预设学科名；拿不准为 nil）
    var subject: String? = nil
    /// 图上/文字里的学生作答其实是对的（AI 独立判定）→ 默认不当错题保存
    var studentCorrect: Bool = false
    /// 简短最终答案（给详情页「AI 答案」卡）
    var answer: String = ""
    /// 标准解答步骤（给详情页「AI 答案」卡）
    var steps: [String] = []
    /// 额外注解（可空）
    var notes: String = ""
    /// 主观题：正解 / 完整解答
    var referenceAnswer: String = ""
    /// 错因分析
    var reason: String = ""
    /// 0~8（同 Difficulty.rawValue）
    var difficulty: Int? = nil
    /// AI 对自己这道题解答的置信度：high / medium / low（写入详情页「AI 答案」卡）
    var confidence: String = ""
    var reasoning: String = ""
    var raw: String = ""

    var hasAnything: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !options.isEmpty
            || !studentAnswer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !referenceAnswer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !steps.isEmpty
    }

    /// 给详情页「AI 答案」卡用的 raw JSON（与 AIService.generate 的返回结构一致，AIService.parse 能解析）
    var aiAnswerRawJSON: String? {
        let a = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !a.isEmpty || !steps.isEmpty else { return nil }
        let conf: String
        switch confidence.lowercased() {
        case "high", "medium", "low": conf = confidence.lowercased()
        default: conf = "medium"
        }
        var obj: [String: Any] = [
            "answer": a,
            "steps": steps,
            "confidence": conf,
            "needsReview": conf == "low"
        ]
        let n = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if !n.isEmpty { obj["notes"] = n }
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return nil }
        return text
    }
}

extension AIService {

    // MARK: 同类题

    /// 根据一道已有错题出一道同类题（考点、题型一致，换个问法/数字）
    static func generateSimilar(for mistake: Mistake,
                                settings: AISettings) async throws -> AISimilarQuestion {
        let key = try AIKeychain.requireKey()
        guard let url = URL(string: settings.baseURL.trimmedSlash + "/chat/completions") else { throw AIError.badURL }
        guard canSend(mistake, sendImages: settings.sendImages) else { throw AIError.noText }
        try AIQuota.ensureAvailable(limit: settings.dailyLimit)

        var text = "原题：\n" + questionContextText(for: mistake)
        let correctLetters = mistake.correctOptions.map { Letter.of($0) }.joined()
        if !correctLetters.isEmpty { text += "正确选项：\(correctLetters)\n" }

        let userContent = Self.multimodal(text: text, mistake: mistake, settings: settings)

        var body: [String: Any] = [
            "model": settings.model,
            "temperature": settings.temperature,
            "messages": [
                ["role": "system", "content": similarSystemPrompt],
                ["role": "user", "content": userContent]
            ]
        ]
        if let extra = parseExtraParams(settings.extraJSON) {
            for (k, v) in extra where k != "response_format" { body[k] = v }
        }

        let first = try await send(body: body, url: url, key: key, withJSONMode: true)
        AIQuota.record(first.usage)
        if let q = parseSimilar(first.content) {
            return q
        }
        let second = try await send(body: body, url: url, key: key, withJSONMode: false)
        AIQuota.record(second.usage)
        if let q = parseSimilar(second.content) {
            return q
        }
        throw explainFailure(first: first, second: second, settings: settings)
    }

    private static let similarSystemPrompt = """
    你是出题老师。根据用户给的一道原题（含题干、选项、正解、错因），出一道考查同一知识点、同一题型的「同类题」。
    只输出一个 JSON 对象，不要代码块、不要解释：
    {"type":"choice|subjective","title":"题干","options":["选项内容","选项内容"],"answer":"","solution":"","pitfall":"","difficulty":4}

    规则：
    1. 题型与原题一致：原题是选择题就出选择题（一般 4 个选项）；原题是主观题就出主观题（options 写 []）。
    2. 必须换数字、换情境或换问法，不能只改一两个字；考点与原题一致。difficulty 为 0~8 的整数（0 送分、2 简单、4 中等、6 困难、8 极难），与原题相当或略作变化。
    3. 选择题：options 按顺序写选项内容，去掉「A.」「A、」这类字母标号；answer 只写正确选项字母（多选连写，如 "AC"）；solution 写清为什么选它、其它选项错在哪。
    4. 主观题：answer 写最终答案（简短，含公式用 $...$）；solution 写完整解答步骤；pitfall 写这道题最容易踩的坑（一句话，会用作错题的错因提示）。
    5. 排版（默认必须遵守）：title、options、solution 用 Markdown + LaTeX —— 行内公式用 $...$，独立公式单独成行用 $$...$$，必须能被 KaTeX 渲染，不要写成 x^2、sqrt(3) 这类纯文本凑合；列表、加粗可正常用。只有纯文字、无公式的句子才省略标记。
    6. 这是 JSON：字符串里的反斜杠必须按 JSON 规则转义（每个 \\ 写成 \\\\），否则解析失败。
    7. 题目必须自洽、条件充分、答案确定；不提你是 AI。
    """

    /// 容错解析同类题
    static func parseSimilar(_ raw: String) -> AISimilarQuestion? {
        let text = jsonCore(raw)
        guard let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }

        let title = (obj["title"] as? String ?? obj["question"] as? String ?? obj["stem"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }

        let rawOptions = (obj["options"] as? [Any]) ?? (obj["choices"] as? [Any]) ?? []
        let options = rawOptions.compactMap { optionText($0) }
            .map { AIService.normalizeOption($0) }
            .filter { !$0.isEmpty }

        let typeRaw = (obj["type"] as? String ?? obj["question_type"] as? String ?? "").lowercased()
        let isChoice = (typeRaw.contains("choice") || typeRaw.contains("选择") || typeRaw.contains("select"))
            && !options.isEmpty

        let solution = (obj["solution"] as? String ?? obj["explanation"] as? String ?? obj["analysis"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let answerRaw = obj["answer"] ?? obj["correct_answer"] ?? obj["correct_options"] ?? ""
        let answer = stringValue(answerRaw)?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? (describeAnswerArray(answerRaw, options: options)) ?? ""

        let pitfall = (obj["pitfall"] as? String ?? obj["common_error"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let difficulty = intValue(obj["difficulty"]) ?? Difficulty.defaultValue.rawValue

        var correctOptions: [Int] = []
        if isChoice {
            // answer 可能是 "AC"、["A","C"]、[0,2]
            var lettersSource: Any = answerRaw
            if let s = answerRaw as? String, s.contains("$") || s.count > 6 {
                // answer 被写成了长文本：再找一次 correct_options
                lettersSource = obj["correct_options"] ?? answerRaw
            }
            correctOptions = optionIndices(from: lettersSource, count: options.count)
            if correctOptions.isEmpty {
                correctOptions = optionIndices(from: answer, count: options.count)
            }
            guard !correctOptions.isEmpty else { return nil }
        } else if answer.isEmpty && solution.isEmpty {
            return nil
        }

        return AISimilarQuestion(
            questionType: isChoice ? .choice : .subjective,
            title: title,
            options: isChoice ? options : [],
            correctOptions: correctOptions,
            answer: answer,
            solution: solution,
            pitfall: pitfall,
            difficulty: min(max(difficulty, 0), 8)
        )
    }

    // MARK: 主观题判分（复习 & 同类题共用）

    /// 判一道主观题的作答：返回 0~10 掌握度、对错和点评。
    /// - mastery：复习场景，重点给出 0~10 熟练度；
    /// - similar：同类题场景，重点判断做对没做对（score ≥ 8 视为基本做对）。
    static func gradeAnswer(questionTitle: String,
                            options: [String],
                            referenceAnswer: String,
                            studentAnswer: String,
                            subject: String,
                            mode: AIGradeMode,
                            settings: AISettings) async throws -> AIGradeResult {
        let key = try AIKeychain.requireKey()
        guard let url = URL(string: settings.baseURL.trimmedSlash + "/chat/completions") else { throw AIError.badURL }
        try AIQuota.ensureAvailable(limit: settings.dailyLimit)

        var userText = "学科：\(subject)\n"
        userText += "题目：\n\(questionTitle)\n"
        if !options.isEmpty {
            userText += "选项：\n"
            for (i, o) in options.enumerated() { userText += "\(Letter.of(i)). \(o)\n" }
        }
        let ref = referenceAnswer.trimmingCharacters(in: .whitespacesAndNewlines)
        userText += "参考答案：\n\(ref.isEmpty ? "（未提供参考答案，请你按题目自行判断）" : ref)\n"
        let mine = studentAnswer.trimmingCharacters(in: .whitespacesAndNewlines)
        userText += "学生作答：\n\(mine.isEmpty ? "（空白，未作答）" : mine)\n"

        var body: [String: Any] = [
            "model": settings.model,
            "temperature": 0.1,
            "messages": [
                ["role": "system", "content": gradingSystemPrompt(mode: mode)],
                ["role": "user", "content": userText]
            ]
        ]
        if let extra = parseExtraParams(settings.extraJSON) {
            for (k, v) in extra where k != "response_format" { body[k] = v }
        }

        let first = try await send(body: body, url: url, key: key, withJSONMode: true)
        AIQuota.record(first.usage)
        if let g = parseGrade(first.content) {
            return AIGradeResult(score: g.score, correct: g.correct, comment: g.comment,
                                 diff: g.diff,
                                 reasoning: first.reasoning, raw: first.content)
        }
        let second = try await send(body: body, url: url, key: key, withJSONMode: false)
        AIQuota.record(second.usage)
        if let g = parseGrade(second.content) {
            return AIGradeResult(score: g.score, correct: g.correct, comment: g.comment,
                                 diff: g.diff,
                                 reasoning: second.reasoning.isEmpty ? first.reasoning : second.reasoning,
                                 raw: second.content)
        }
        throw explainFailure(first: first, second: second, settings: settings)
    }

    private static func gradingSystemPrompt(mode: AIGradeMode) -> String {
        let modeLine: String
        switch mode {
        case .mastery:
            modeLine = "这是复习场景：score 直接对应学生对这道题的掌握度（0~10），用来排下次复习时间，请严格按上面的档位打分。"
        case .similar:
            modeLine = "这是同类题练习：correct 直接决定这道题要不要加入错题本，只要核心结论/关键步骤正确就算 true（score ≥ 8）；答案错、空白或答非所问给 false。"
        }
        return """
        你是中国中学老师，正在批改学生的一道题。给你题目、参考答案和学生的作答。
        只输出一个 JSON 对象，不要代码块、不要解释：
        {"score":8,"correct":true,"comment":"点评","diff":[{"t":"keep","text":"答对的片段"},{"t":"praise","text":"亮点片段","note":"为什么值得肯定"},{"t":"remove","text":"写错的片段"},{"t":"add","text":"应补充的内容"}]}

        规则：
        1. score 为 0~10 的整数：10 = 完全正确、步骤完整且简洁；8~9 = 正确，只有小遗漏或表述瑕疵；6~7 = 思路正确但关键步骤不全或有小错；3~5 = 方向对但错误较多；0~2 = 基本不会、答非所问或空白。
        2. correct：是否基本做对（score ≥ 8 记为 true）。
        3. \(modeLine)
        4. comment：一两句话总评——对在哪、错在哪（尽量对齐参考答案的关键步骤），指出缺了哪一步或哪一步错了；可用 Markdown + LaTeX（行内公式 $...$，独立公式 $$...$$）。不要客套、不要复述题目。
        5. diff：只呈现「学生作答 ↔ 参考答案」的**纯内容替换**（公式、数值、文字结论），不写分析、理由、步骤或思路——那些一律写进 comment。按阅读顺序排列，每段 {"t":"keep|add|remove|praise","text":"..."}：
           - keep：学生答案中正确、可保留的内容（界面显示为加粗）；
           - remove：学生写错、应删去的内容（红色删除线），照抄学生原话；
           - add：参考答案中对应的正确内容（绿色），只抄参考答案里的结论/式子，不加任何解释；
           - praise：学生答得有可圈可点之处（思路亮点、关键步骤/定理/方法用对、表述规范、有好的检查习惯等，界面显示为蓝色粗体），**必须**带 "note" 字段写一句批注说明好在哪里；text 写那段学生原话或概括。
           铁律：diff 里只允许出现作答文本本身，禁止出现「应/因为/所以/需要/说明/恒大于/讨论」等讲解性词句；整段拼起来应是「把学生的答案改成参考答案」的一句话，而不是讲解。
           例（学生填 "[1,2]"，参考答案 "(1/2,5/8) 并 (3/2,+∞)"）：
           [{"t":"remove","text":"[1,2]"},{"t":"add","text":"(1/2,5/8) 并 (3/2,+∞)"}]  ✅
           写成 add 里带「答案写成[1,2]应分a>1与0<a<1讨论…」 ❌（讲解请放 comment）
           keep/remove 尽量用学生原话（可稍作整理）；全错/空白可写 [] 或只给 remove/add。diff 的 text 只用普通文字与简单符号（如 x²、√3、³），不要写 $、反斜杠或 Markdown 标记，公式细节放 comment。
        6. 学生答案可能有错别字、简写、公式写法不规范；按学科含义判断，不因格式扣分。只写了最终答案且正确给 8~10 分；只写最终答案但错了按思路给 0~4 分。
        7. 参考答案可能有误或题目条件不足时，以题目为准独立判断，并在 comment 里说明。
        8. 这是 JSON：字符串里的反斜杠必须按 JSON 规则转义（每个 \\ 写成 \\\\），否则解析失败。
        9. 不提你是 AI。
        """
    }

    // MARK: 选择题复习判分（结合思路 + 选项分析 + 错因，判断「是否真懂」）

    /// 选择题复习：学生先勾选选项，再写一段思路（必填）、可在每个选项下写选项分析（选填，不是必填项）；
    /// AI 结合这道题原来的错因判断学生是否真的明白怎么做，给出 0~10 掌握度。
    static func gradeChoiceReview(questionTitle: String,
                                  options: [String],
                                  correctOptions: [Int],
                                  selectedOptions: [Int],
                                  referenceAnswer: String,
                                  reason: String,
                                  studentReasoning: String,
                                  optionAnalyses: [Int: String],
                                  subject: String,
                                  settings: AISettings) async throws -> AIGradeResult {
        let key = try AIKeychain.requireKey()
        guard let url = URL(string: settings.baseURL.trimmedSlash + "/chat/completions") else { throw AIError.badURL }
        try AIQuota.ensureAvailable(limit: settings.dailyLimit)

        var userText = "学科：\(subject)\n"
        userText += "题目：\n\(questionTitle)\n"
        userText += "选项：\n"
        for (i, o) in options.enumerated() {
            userText += "\(Letter.of(i)). \(o)\n"
            let a = (optionAnalyses[i] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !a.isEmpty { userText += "   学生的选项分析：\(a)\n" }
        }
        let correctLetters = correctOptions.sorted().map { Letter.of($0) }.joined()
        let selectedLetters = selectedOptions.sorted().map { Letter.of($0) }.joined()
        userText += "正确答案：\(correctLetters.isEmpty ? "（未填写）" : correctLetters)\n"
        let ref = referenceAnswer.trimmingCharacters(in: .whitespacesAndNewlines)
        if !ref.isEmpty { userText += "参考答案 / 解析：\n\(ref)\n" }
        let oldReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        userText += "学生之前做错这道题时记录的错因：\n\(oldReason.isEmpty ? "（未填写）" : oldReason)\n"
        userText += "本次作答：\n"
        userText += "- 学生所选选项：\(selectedLetters.isEmpty ? "（未选）" : selectedLetters)"
        userText += "（与正确答案\(selectedLetters == correctLetters && !correctLetters.isEmpty ? "一致" : "不一致")）\n"
        userText += "- 学生的思路：\n\(studentReasoning.trimmingCharacters(in: .whitespacesAndNewlines))\n"
        let filledCount = options.indices.filter {
            !(optionAnalyses[$0] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }.count
        userText += "- 选项分析：\(filledCount == 0 ? "学生没有填写（选填项，不得因此扣分）" : "已填 \(filledCount)/\(options.count) 个选项（见上方各项）")\n"

        var body: [String: Any] = [
            "model": settings.model,
            "temperature": 0.1,
            "messages": [
                ["role": "system", "content": choiceGradingSystemPrompt],
                ["role": "user", "content": userText]
            ]
        ]
        if let extra = parseExtraParams(settings.extraJSON) {
            for (k, v) in extra where k != "response_format" { body[k] = v }
        }

        let first = try await send(body: body, url: url, key: key, withJSONMode: true)
        AIQuota.record(first.usage)
        if let g = parseGrade(first.content) {
            return AIGradeResult(score: g.score, correct: g.correct, comment: g.comment,
                                 diff: g.diff,
                                 reasoning: first.reasoning, raw: first.content)
        }
        let second = try await send(body: body, url: url, key: key, withJSONMode: false)
        AIQuota.record(second.usage)
        if let g = parseGrade(second.content) {
            return AIGradeResult(score: g.score, correct: g.correct, comment: g.comment,
                                 diff: g.diff,
                                 reasoning: second.reasoning.isEmpty ? first.reasoning : second.reasoning,
                                 raw: second.content)
        }
        throw explainFailure(first: first, second: second, settings: settings)
    }

    private static let choiceGradingSystemPrompt = """
    你是中国中学老师，正在检查学生复习一道选择题时是否**真的明白这道题怎么做**。
    给你题目、全部选项、正确答案、学生所选选项、学生写的思路、学生选填的各选项分析，以及学生之前做错这道题时记录的错因。
    只输出一个 JSON 对象，不要代码块、不要解释：
    {"score":8,"correct":true,"comment":"点评","diff":[{"t":"keep","text":"思路里对的部分"},{"t":"praise","text":"亮点片段","note":"为什么值得肯定"},{"t":"remove","text":"思路里错的部分"},{"t":"add","text":"应补充的内容"}]}

    判分（score 为 0~10 的整数，衡量「是否真懂」，不是只看选对没选对）：
    - 10：选对，且思路清晰完整——能讲清正确选项为什么对、关键干扰项为什么错，没有概念错误；若填了选项分析，也准确无误。
    - 8~9：选对，思路基本正确，只有小遗漏或表述瑕疵。
    - 6~7：选对，但思路方向对而关键处含糊、不完整（例如只说「感觉选 B」而没讲出理由）。
    - 3~5：选对但理由错、靠蒙、思路与正确答案矛盾；或选错但思路里有一部分是对的。
    - 0~2：选错且思路也错、答非所问或没写思路。

    规则：
    1. **选项分析是选填的辅助材料，不是必填**：没填不扣分——只要思路足以证明学生真懂了，照样可以给 10；填了就核对，若把错误选项当成对的、或理由说错，要扣分并在 comment 里指出是哪一项。
    2. **结合错因**：错因是学生之前做错这道题的记录。若本次思路仍然犯了原来的错误（或没能绕开那个坑），不能给高分（≤5），并在 comment 里点明「仍踩了原来的错因」；若已经避开原错因、说到了关键，可在 comment 里肯定。
    3. 不要因为「选对了」就给高分，也不要因为「选错了」就一律 0 分：以思路是否反映真正理解为准。选错一般给 0~5 分。
    4. correct：只有「选对且思路也正确」（score ≥ 8）才为 true，其余为 false。
    5. comment：2~4 句话。先下结论（选对/选错、是否真懂），再指出思路对在哪、错在哪（对齐正确答案与解析），说明选项分析是否准确（若填了）、有没有踩原来的错因。不要复述题目、不要客套。可用 Markdown + LaTeX（行内公式 $...$，独立公式 $$...$$）。
    6. diff：只对学生「思路」做纯内容替换式的批改，按阅读顺序排列，每段 {"t":"keep|add|remove|praise","text":"..."}：
       - keep：思路中正确、可保留的内容（界面显示为加粗）；
       - remove：思路中想错/写错的内容（红色删除线），照抄学生原话；
       - add：应补充或改正的正确内容（绿色），只写内容本身，不加解释；
       - praise：思路里的亮点（抓住了关键、避开了原错因、正确排除了干扰项等，界面显示为蓝色粗体），**必须**带 "note" 字段写一句批注说明好在哪里；
       - 铁律：diff 里只出现学生思路文本与应改成的文本，不写「因为/所以/应该/说明」之类讲解（讲解放 comment）；学生思路很短或没有可对照的，diff 给 []。
       diff 的 text 只用普通文字与简单符号（如 x²、√3、³），不要写 $、反斜杠或 Markdown 标记，公式细节放 comment。
    7. 学生思路可能有错别字、简写、公式写法不规范；按学科含义判断，不因格式扣分。
    8. 参考答案可能有误或题目条件不足时，以题目为准独立判断，并在 comment 里说明。
    9. 这是 JSON：字符串里的反斜杠必须按 JSON 规则转义（每个 \\ 写成 \\\\），否则解析失败。
    10. 不提你是 AI。
    """

    private static func parseGrade(_ raw: String) -> (score: Int, correct: Bool, comment: String, diff: [PaperDiffSegment])? {
        let text = jsonCore(raw)
        guard let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let scoreRaw = doubleValue(obj["score"] ?? obj["rating"] ?? obj["mastery"] ?? obj["level"])
        let correctRaw = boolValue(obj["correct"] ?? obj["is_correct"] ?? obj["right"])
        let comment = (obj["comment"] as? String ?? obj["feedback"] as? String ?? obj["analysis"] as? String ?? obj["reason"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let diff = parseDiffSegments(obj["diff"] ?? obj["comparison"] ?? obj["answer_diff"])
        guard scoreRaw != nil || correctRaw != nil || !comment.isEmpty || !diff.isEmpty else { return nil }
        var score = Int((scoreRaw ?? 0).rounded())
        score = min(max(score, 0), 10)
        let correct = correctRaw ?? (score >= 8)
        if correctRaw == nil, scoreRaw != nil { return (score, correct, comment, diff) }
        if scoreRaw == nil, let c = correctRaw { return (c ? 8 : 3, c, comment, diff) }
        return (score, correct, comment, diff)
    }

    // MARK: 整卷/整篇作业批改

    /// 上传整份卷子（最多 9 页图片），让视觉模型逐题识别、判分并写错因分析。
    /// 这是一次重请求：长超时（请求 7 分钟 / 整体 20 分钟）。
    ///
    /// max_tokens 不再固定 8192（思考型模型逐题推理很容易把 8192 全吃光、正文一字不出，finish=length）：
    /// 默认显式给 32768，服务端不认这个上限就逐级降档（16384 → 8192 → 不传）；
    /// 两次都被截断（finish=length）时再加 `thinking: {"type":"disabled"}` 关思考重试一次。
    static func gradePaper(imageFileNames: [String],
                           subject: String,
                           extraRequirement: String = "",
                           settings: AISettings) async throws -> AIPaperResult {
        let key = try AIKeychain.requireKey()
        guard let url = URL(string: settings.baseURL.trimmedSlash + "/chat/completions") else { throw AIError.badURL }
        try AIQuota.ensureAvailable(limit: settings.dailyLimit)

        var intro = "学科：\(subject)\n这是学生上传的整份试卷/作业，共 \(min(imageFileNames.count, 9)) 页，按页顺序排列。请逐题识别并批改。"
        let requirement = extraRequirement.trimmingCharacters(in: .whitespacesAndNewlines)
        if !requirement.isEmpty {
            intro += "\n\n学生的额外要求（本次批改必须遵守；与默认判分偏好冲突时以这条为准；但仍严格保持上面的 JSON 结构与字段定义，也不要在输出里复述这条要求）：\n\(requirement)"
        }
        var parts: [[String: Any]] = [
            ["type": "text", "text": intro]
        ]
        for name in imageFileNames.prefix(9) {
            if let dataURL = imageDataURL(named: name, maxEdge: 2000, quality: 0.8) {
                parts.append(["type": "image_url", "image_url": ["url": dataURL]])
            }
        }
        guard parts.count > 1 else { throw AIError.imageUnavailable }

        var body: [String: Any] = [
            "model": settings.model,
            "temperature": 0.1,
            "messages": [
                ["role": "system", "content": paperSystemPrompt],
                ["role": "user", "content": parts]
            ]
        ]
        let extra = parseExtraParams(settings.extraJSON)
        if let extra {
            for (k, v) in extra where k != "response_format" { body[k] = v }
        }
        // 用户在「额外请求参数」里自己写了 max_tokens / max_completion_tokens → 完全听用户的，不自动加
        let userSetLimit = extra?.keys.contains("max_tokens") == true
            || extra?.keys.contains("max_completion_tokens") == true
        let candidateLimits: [Int?] = [32768, 16384, 8192, nil]

        /// 发一次整卷请求：max_tokens 逐级降档（服务端 400 不认就换下一档）；disableThinking 时附 thinking 开关。
        func sendPaper(jsonMode: Bool, disableThinking: Bool) async throws
            -> (content: String, reasoning: String, finish: String, usage: AIUsage) {
            var requestBody = body
            if disableThinking { requestBody["thinking"] = ["type": "disabled"] }
            // 用户自己写了 max_tokens / max_completion_tokens：原样发一次，不自动改也不删
            if userSetLimit {
                return try await send(body: requestBody, url: url, key: key,
                                      withJSONMode: jsonMode, longRunning: true)
            }
            var lastError: Error = AIError.emptyResponse
            for limit in candidateLimits {
                if let limit { requestBody["max_tokens"] = limit }
                else { requestBody.removeValue(forKey: "max_tokens") }
                do {
                    return try await send(body: requestBody, url: url, key: key,
                                          withJSONMode: jsonMode, longRunning: true)
                } catch let error as AIError {
                    if case .http(let code, let msg) = error, code == 400 {
                        let lower = msg.lowercased()
                        // 上限不被接受 → 换下一档
                        if lower.contains("max_tokens") || lower.contains("max_completion_tokens") {
                            lastError = error
                            continue
                        }
                        // 关思考的开关不被接受（或其它 400）→ 不再换档，直接放弃
                    }
                    throw error
                }
            }
            throw lastError
        }

        let first = try await sendPaper(jsonMode: true, disableThinking: false)
        AIQuota.record(first.usage)
        if let payload = parsePaper(first.content) {
            return AIPaperResult(payload: payload, reasoning: first.reasoning, raw: first.content)
        }

        // 网关不认 response_format 或 JSON 被包了壳：去掉 JSON 模式再试一次（同样给长超时）
        let second = try await sendPaper(jsonMode: false, disableThinking: false)
        AIQuota.record(second.usage)
        if let payload = parsePaper(second.content) {
            return AIPaperResult(payload: payload,
                                 reasoning: second.reasoning.isEmpty ? first.reasoning : second.reasoning,
                                 raw: second.content)
        }

        // 两次都是「想太久把额度用光」（finish=length）：关掉思考模式再试一次（只有支持该开关的供应商才有效）
        let truncated = first.finish == "length" || second.finish == "length"
        if truncated, let third = try? await sendPaper(jsonMode: true, disableThinking: true) {
            AIQuota.record(third.usage)
            if let payload = parsePaper(third.content) {
                return AIPaperResult(payload: payload,
                                     reasoning: third.reasoning.isEmpty ? first.reasoning : third.reasoning,
                                     raw: third.content)
            }
        }
        throw explainFailure(first: first, second: second, settings: settings)
    }

    // MARK: 批改后追问

    /// 整卷批改后的追问：对话上下文 = 整卷概览 + 当前选中题的完整批改详情，再附历史追问。
    static func paperFollowUp(paper: Paper,
                              focusIndex: Int?,
                              history: [AIChatMessage],
                              question: String,
                              settings: AISettings) async throws -> AIChatReply {
        let key = try AIKeychain.requireKey()
        guard let url = URL(string: settings.baseURL.trimmedSlash + "/chat/completions") else { throw AIError.badURL }
        try AIQuota.ensureAvailable(limit: settings.dailyLimit)

        var messages: [[String: Any]] = [["role": "system", "content": paperChatSystemPrompt]]
        messages.append(["role": "user", "content": paperContextText(paper: paper, focusIndex: focusIndex)])
        messages.append(["role": "assistant",
                         "content": "好的，这份卷子的批改结果我已经看过了。你想问哪道题、哪一步就直说。"])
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

    /// 追问上下文：整卷总评/小分条 + 当前重点题的题目、作答、参考、对比、错因。
    static func paperContextText(paper: Paper, focusIndex: Int?) -> String {
        guard let payload = paper.payload else {
            return "试卷：\(paper.title)\n（批改结果暂时读不出来）"
        }
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        var text = ""
        text += "试卷：\(paper.title.isEmpty ? "未命名" : paper.title)\n"
        text += "学科：\(paper.subject)　日期：\(df.string(from: paper.effectiveDate))　来源：\(paper.sourceTypeValue.rawValue)\n"
        text += "得分：\(PaperFormat.num(payload.totalScore)) / \(PaperFormat.num(payload.fullScore))，共 \(payload.questions.count) 题\n"
        if !payload.summary.isEmpty {
            text += "整卷总评：\n\(payload.summary)\n"
        }
        text += "\n各题小分条：\n"
        let focus = focusIndex.flatMap { $0 >= 0 && $0 < payload.questions.count ? $0 : nil }
        for (i, q) in payload.questions.enumerated() {
            let kind = q.isChoice ? "选择" : "主观"
            text += "\(q.number). [\(kind)] \(q.scoreText) \(q.correct ? "正确" : "错误")"
            if i == focus { text += "  ← 学生当前正在看这题" }
            text += "\n"
        }
        if let focus {
            let q = payload.questions[focus]
            text += "\n------ 当前重点题：第 \(q.number) 题（\(q.isChoice ? "选择题" : "主观题")）------\n"
            text += "题目：\n\(q.title)\n"
            if q.isChoice {
                if !q.options.isEmpty {
                    text += "选项：\n"
                    for (i, o) in q.options.enumerated() { text += "\(Letter.of(i)). \(o)\n" }
                }
                let correct = q.correctOptions.map { Letter.of($0) }.joined(separator: "、")
                let mine = q.studentOptions.map { Letter.of($0) }.joined(separator: "、")
                text += "正确答案：\(correct.isEmpty ? "未标注" : correct)\n"
                text += "学生作答：\(mine.isEmpty ? "未作答" : mine)\n"
            } else {
                text += "学生作答：\n\(q.studentAnswer.isEmpty ? "（空白）" : q.studentAnswer)\n"
                text += "参考答案：\n\(q.referenceAnswer.isEmpty ? "（未提供）" : q.referenceAnswer)\n"
                if !q.diff.isEmpty {
                    let pieces = q.diff.map { seg -> String in
                        let label: String
                        switch seg.t {
                        case "add": label = "应补充"
                        case "remove": label = "应删去"
                        case "praise": label = "亮点"
                        default: label = "保留"
                        }
                        var piece = "[\(label)] \(seg.text)"
                        if let note = seg.note, !note.isEmpty { piece += "（批注：\(note)）" }
                        return piece
                    }
                    text += "作答对比：\(pieces.joined(separator: " "))\n"
                }
            }
            text += "得分：\(q.scoreText)（\(q.correct ? "判对" : "判错")）\n"
            if !q.analysis.isEmpty {
                text += "\(q.correct ? "点评" : "错因分析")：\n\(q.analysis)\n"
            }
        }
        return text
    }

    /// 批改后追问的系统提示词
    private static let paperChatSystemPrompt = """
    你是中国中学老师，刚批改完学生上传的整份试卷/作业。对话里先给了整卷得分、每题小分条，以及学生当前正在看的那道题的详细批改结果（题目、学生作答、参考答案、作答对比、错因分析）。学生就这份批改继续追问，你负责讲清楚。
    规则：
    1. 先给结论，再给理由；不要从头重讲整张卷子，只在需要时引用某一题或某一步。
    2. 批改结果（分数、对错）以对话里给的为准；如果学生指出某题批错了或给分不合理，先自己认真核对：确实错了就明确承认，说明应该怎么改、该给多少分；没错就解释为什么原来的判断是对的。
    3. 学生问到其它题或整卷情况时，按「各题小分条」给的得分/对错回答；需要讲某题细节但上下文里没有该题作答时，提醒学生先在「小分条」里点选那题，再把问题接着问一遍。
    4. 排版（默认必须遵守）：用 Markdown 与 LaTeX —— 行内公式用 $...$，独立公式单独成行用 $$...$$，必须能被 KaTeX 渲染，不要写成 x^2、sqrt(3) 这类纯文本；列表、加粗、表格等 Markdown 语法正常使用。只有纯文字、无公式的短句才可省略标记。
    5. 直接输出回答正文（Markdown 原文），不要 JSON、不要代码围栏。
    6. 长度随问题大小，写完整句子，不写「好问题」「希望对你有帮助」这类客套，结尾不要反问。
    7. 不提你是 AI。
    """

    private static let paperSystemPrompt = """
    你是批改试卷的老师。学生上传了整份试卷/作业的照片（可能多页），你要逐题识别题目、识别学生的手写作答，并给每题评分、写错因分析。

    只输出一个 JSON 对象，不要代码块、不要额外文字：
    {"summary":"整卷总评","questions":[{"number":"1","type":"choice","title":"题干","options":["选项内容"],"correct_options":"AC","student_options":"B","student_answer":"","reference_answer":"参考答案","score":0,"full_score":5,"correct":false,"analysis":"错因分析","diff":[],"difficulty":4}]}

    字段说明：
    - number：题号，按卷面原样（如 "1"、"12(1)"）。整道大题有多个小问时，每个小问单独成一项，题号写 "12(1)"、"12(2)"。
    - type："choice"（有选项的选择题，含判断对错、单选、多选）或 "subjective"（填空、计算、解答、证明、实验、简答、作文等）。填空题判为 subjective。
    - title：题干，完整抄录（含该小题的已知条件与设问）。
    - options：仅选择题用，按卷面顺序写选项内容并去掉「A.」「A、」「(A)」这类字母标号；非选择题写 []。
    - correct_options / student_options：仅选择题用，只写字母（如 "A"、"AC"；多选按字母连写；学生未作答写 ""）。
    - student_answer：主观题学生的作答，尽量完整照抄手写内容（含步骤、公式），不要替学生改答案或"脑补"；空白写 ""。公式用行内 $...$。
    - reference_answer：参考答案与关键步骤（完整、清晰）。
    - score / full_score：该题得分与满分。卷面若有老师给分或标注满分，以卷面为准；没有标注就合理估计（选择/填空默认 3~5 分，主观题按题量与步骤 6~12 分）。score 允许过程分：部分步骤正确给部分分。
    - correct：该题是否基本全对（得满分或仅差无关紧要的表述）。
    - analysis：错因分析——错题要写得详细、具体：错在哪一步、为什么错（概念不清/计算失误/审题漏条件/漏步骤/方向错），以及正确思路的关键点；全对的题写一句简短点评即可（可为空串）。
    - diff：仅主观题作答题；只呈现「学生作答 ↔ 参考答案」的**纯内容替换**（公式、数值、文字结论），不写分析、理由、步骤——那些放 analysis。每段 {"t":"keep|add|remove|praise","text":"...","note":"可选批注"}：keep = 学生答案中正确、可保留的部分（加粗）；remove = 学生写错、应删掉的内容（红色删除线），照抄学生原话；add = 参考答案中对应的正确内容（绿色），只抄结论/式子，不加任何解释；praise = 学生答得有可圈可点之处（思路亮点、关键步骤/方法用对等，蓝色粗体），此时必须在该段加 "note" 写一句批注。铁律：diff 里只允许出现作答文本本身，禁止出现「应/因为/所以/需要/说明/恒大于/讨论」等讲解性词句；拼起来应是「把学生的答案改成参考答案」，不是讲解。
    - difficulty：该题难度 0~8 的整数（0 送分、1 很简单、2 简单、3 偏易、4 中等、5 偏难、6 困难、7 很难、8 极难）。

    规则：
    1. 按卷面顺序逐题输出；不要漏掉学生作答错误的题，也不要凭空编造卷面上没有的题。看不清的地方宁可在 analysis 里说明，也不要编造。
    2. 选择题之间（1~N）若学生涂改，以最终清晰的答案为准。
    3. 排版（默认必须遵守）：title、options、reference_answer、analysis、summary 用 Markdown + LaTeX —— 行内公式用 $...$，独立公式单独成行用 $$...$$，必须能被 KaTeX 渲染，不要写成 x^2、sqrt(3) 这类纯文本；列表、加粗可正常用。只有纯文字、无公式的句子才省略标记。
    4. diff 的 text 只用普通文字与简单符号（如 x²、√3、³），不要写 $、反斜杠或 Markdown 标记；公式细节放在 analysis / reference_answer 里。diff 最多 14 段，没有差异就写 []。例：学生答 "[1,2]"，参考答案 "(1/2,5/8) 并 (3/2,+∞)" → diff 只有两段：remove "[1,2]" + add "(1/2,5/8) 并 (3/2,+∞)"；讲解（为什么、怎么讨论）写进 analysis，不许写进 add。
    5. 这是 JSON：字符串里的反斜杠必须按 JSON 规则转义（每个 \\ 写成 \\\\），换行写成 \\n，否则解析失败。
    6. 不要把选项字母、题号写进 title；多选题漏选可按常见规则给一半分或酌情给分。
    7. 不要输出总评分数之外的客套话；summary 用 1~3 句话总评整卷（整体表现、主要问题、建议），可用 Markdown。
    8. 不提你是 AI。
    9. 思考要克制，严禁过度思考：先快速通览全卷列出题号与题型，再逐题「读题 → 对照学生作答 → 定分 → 一句话错因」，一次判定即可；不要重抄题干、不要反复验算、不要尝试多种解法、不要纠结措辞。整卷的思考过程尽量控制在 2000 字以内，然后直接输出最终 JSON。遇到看不清或不确定的题，按保守判分并一句话说明即可，不要反复纠结。
    10. 若用户消息里附带了「学生的额外要求」，在不破坏上述 JSON 结构与字段定义的前提下遵守它（例如评分尺度松紧、某题的特殊判法、是否给过程分、只重点分析某些题等）；额外要求只影响内容与判分，不改变输出格式，也不要在 JSON 外输出任何解释。
    """

    /// 容错解析整卷批改 JSON
    static func parsePaper(_ raw: String) -> PaperPayload? {
        let text = jsonCore(raw)
        guard let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let list = (obj["questions"] as? [Any]) ?? (obj["items"] as? [Any]) ?? (obj["results"] as? [Any]) ?? []
        guard !list.isEmpty else { return nil }

        var questions: [PaperQuestionResult] = []
        for (i, item) in list.enumerated() {
            guard let d = item as? [String: Any] else { continue }
            var q = PaperQuestionResult()

            q.number = stringValue(d["number"] ?? d["no"] ?? d["index"] ?? d["label"])?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? "\(i + 1)"
            if q.number.isEmpty { q.number = "\(i + 1)" }

            let rawOptions = (d["options"] as? [Any]) ?? (d["choices"] as? [Any]) ?? []
            let options = rawOptions.compactMap { optionText($0) }
                .map { AIService.normalizeOption($0) }
                .filter { !$0.isEmpty }

            let typeRaw = (stringValue(d["type"] ?? d["question_type"]) ?? "").lowercased()
            let saysChoice = typeRaw.contains("choice") || typeRaw.contains("select") || typeRaw.contains("选择") || typeRaw.contains("judge") || typeRaw.contains("判断")
            let isChoice = !options.isEmpty && (saysChoice || typeRaw.isEmpty)
            q.type = isChoice ? "choice" : "subjective"
            q.options = isChoice ? options : []

            var correct = isChoice ? optionIndices(from: d["correct_options"] ?? d["correctAnswers"] ?? d["correct_answer"] ?? d["answer"] ?? d["correct"], count: options.count) : []
            var student = isChoice ? optionIndices(from: d["student_options"] ?? d["studentAnswers"] ?? d["student_answer"] ?? d["selected"], count: options.count) : []
            if isChoice {
                if correct.isEmpty {
                    correct = optionIndices(from: stringValue(d["correct_options"]) ?? "", count: options.count)
                }
                if student.isEmpty {
                    student = optionIndices(from: stringValue(d["student_options"]) ?? stringValue(d["student_answer"]) ?? "", count: options.count)
                }
            }
            q.correctOptions = correct
            q.studentOptions = student

            q.title = (d["title"] as? String ?? d["question"] as? String ?? d["stem"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            q.studentAnswer = stringValue(d["student_answer"] ?? d["studentAnswer"] ?? d["student_solution"] ?? d["answer_text"])?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            q.referenceAnswer = stringValue(d["reference_answer"] ?? d["correct_answer"] ?? d["solution"] ?? d["answer"] ?? d["reference"])?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if isChoice && !isChoiceText(q.referenceAnswer) && q.referenceAnswer.isEmpty {
                // 选择题 answer 字段可能被当作字母读走了；留空即可
            }

            q.fullScore = doubleValue(d["full_score"] ?? d["max_score"] ?? d["points"] ?? d["total_score"]) ?? 0
            let scoreGiven = doubleValue(d["score"] ?? d["got_score"] ?? d["earned"])
            q.score = scoreGiven ?? 0
            if q.fullScore <= 0 {
                q.fullScore = isChoice ? 5 : 10
            }
            q.score = min(max(q.score, 0), q.fullScore)

            let rawCorrect = boolValue(d["correct"] ?? d["is_correct"] ?? d["right"] ?? d["passed"])
            if isChoice && !correct.isEmpty {
                // 以选项集合为准（本题选项都在），避免模型误判
                let computed = !student.isEmpty && Set(student) == Set(correct)
                q.correct = computed
                if computed && q.score <= 0 { q.score = q.fullScore }
                if !computed && q.score >= q.fullScore { q.score = 0 }
            } else if let c = rawCorrect {
                q.correct = c
            } else {
                q.correct = q.score >= q.fullScore * 0.999
            }
            // 判对但没给分 → 默认给满分
            if scoreGiven == nil && q.correct && !(isChoice && !correct.isEmpty) {
                q.score = q.fullScore
            }

            q.analysis = stringValue(d["analysis"] ?? d["error_analysis"] ?? d["reason"] ?? d["comment"] ?? d["explanation"])?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

            q.diff = isChoice ? [] : parseDiffSegments(d["diff"] ?? d["comparison"] ?? d["answer_diff"])
            q.difficulty = intValue(d["difficulty"]).map { min(max($0, 0), 8) }

            if q.title.isEmpty && q.studentAnswer.isEmpty && q.referenceAnswer.isEmpty && !isChoice { continue }
            questions.append(q)
        }
        guard !questions.isEmpty else { return nil }

        var payload = PaperPayload()
        payload.summary = stringValue(obj["summary"] ?? obj["overall"] ?? obj["comment"])?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        payload.questions = questions
        payload.totalScore = questions.reduce(0) { $0 + $1.score }
        payload.fullScore = questions.reduce(0) { $0 + $1.fullScore }
        return payload
    }

    private static func isChoiceText(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return !t.isEmpty && t.allSatisfy { $0 == "A" || $0 == "B" || $0 == "C" || $0 == "D" || $0 == "E" || $0 == "F" || $0 == "," || $0 == "、" || $0 == " " }
    }

    // MARK: 同类题判分后的追问

    /// 同类题判分后追问：上下文 = 原题 + 这道同类题（题干/选项/正解/解析/易错点）+ 学生作答 + 判分结果 + 历史对话
    static func similarFollowUp(origin: Mistake,
                                similar: AISimilarQuestion,
                                studentAnswer: String,
                                correct: Bool,
                                score: Int?,
                                comment: String,
                                diff: [PaperDiffSegment],
                                history: [AIChatMessage],
                                question: String,
                                settings: AISettings) async throws -> AIChatReply {
        let key = try AIKeychain.requireKey()
        guard let url = URL(string: settings.baseURL.trimmedSlash + "/chat/completions") else { throw AIError.badURL }
        try AIQuota.ensureAvailable(limit: settings.dailyLimit)

        var ctx = ""
        ctx += "原题（这道同类题是根据它出的）：\n"
        ctx += questionContextText(for: origin)
        ctx += "\n------ 本次同类题 --------\n"
        ctx += "题型：\(similar.questionType == .choice ? "选择题" : "主观题")\n"
        ctx += "题目：\n\(similar.title)\n"
        if similar.questionType == .choice {
            for (i, o) in similar.options.enumerated() { ctx += "\(Letter.of(i)). \(o)\n" }
            ctx += "正确选项：\(similar.correctOptions.map { Letter.of($0) }.joined())\n"
        }
        if !similar.answer.isEmpty { ctx += "参考答案：\n\(similar.answer)\n" }
        if !similar.solution.isEmpty { ctx += "解析：\n\(similar.solution)\n" }
        if !similar.pitfall.isEmpty { ctx += "易错点：\(similar.pitfall)\n" }
        ctx += "学生作答：\n\(studentAnswer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "（空白）" : studentAnswer)\n"
        ctx += "判分结果：\(correct ? "正确" : "错误")" + (score.map { "（掌握度 \($0)/10）" } ?? "") + "\n"
        if !comment.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            ctx += "判分点评：\n\(comment)\n"
        }
        if !diff.isEmpty {
            let pieces = diff.map { seg -> String in
                let label: String
                switch seg.t {
                case "add": label = "应补充"
                case "remove": label = "应删去"
                case "praise": label = "亮点"
                default: label = "保留"
                }
                var piece = "[\(label)] \(seg.text)"
                if let note = seg.note, !note.isEmpty { piece += "（批注：\(note)）" }
                return piece
            }
            ctx += "作答对比：\(pieces.joined(separator: " "))\n"
        }

        var messages: [[String: Any]] = [["role": "system", "content": similarChatSystemPrompt]]
        messages.append(["role": "user", "content": ctx])
        messages.append(["role": "assistant", "content": "好的，原题、这道同类题和你的作答、判分我都看过了。你想问哪一步就直说。"])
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

    /// 同类题追问的系统提示词
    private static let similarChatSystemPrompt = """
    你是中国中学老师，刚根据学生的一道错题出了一道「同类题」，学生作答后你已经判了分（正确/错误，附点评）。对话里先给了原题、这道同类题（题干、选项、正确答案、解析、易错点）、学生的作答和判分结果。学生接着追问，你负责讲清楚。
    规则：
    1. 先给结论，再给理由；不要从头重讲整道题，只在需要时引用其中一步或一个式子。
    2. 判分结果以对话里给的为准；如果学生指出判错了或给分不合理，先自己认真核对：确实错了就明确承认，说明应当如何判断、正确答案是什么；没错就解释为什么原来的判断是对的。
    3. 学生问「这题怎么做 / 为什么错」时，按自己的解答讲关键步骤与易错点，可对照参考答案的解析；不要直接丢一堆答案而不解释。
    4. 排版（默认必须遵守）：用 Markdown 与 LaTeX —— 行内公式用 $...$，独立公式单独成行用 $$...$$，必须能被 KaTeX 渲染，不要写成 x^2、sqrt(3) 这类纯文本；列表、加粗、表格正常使用。只有纯文字、无公式的短句才可省略标记。
    5. 直接输出回答正文（Markdown 原文），不要 JSON、不要代码围栏。
    6. 长度随问题大小，写完整句子，不写「好问题」「希望对你有帮助」这类客套，结尾不要反问。
    7. 不提你是 AI。
    """

    // MARK: 编辑页「一键 AI 补充」（单题一条龙）

    /// 看题目图片（或已填文字）：识别题干/选项/学生的错误作答（没有就补典型错解），
    /// 并自己解出正解、错因、难度与结构化 AI 解答（answer + steps，保存后详情页「AI 答案」直接可看、可追问）。
    /// hint = 编辑器里已手打的文字（可为空；只作参考，识别仍以图片为准）。
    static func fillAll(imageFileNames: [String],
                        hint: String,
                        settings: AISettings) async throws -> AIFillResult {
        let key = try AIKeychain.requireKey()
        guard let url = URL(string: settings.baseURL.trimmedSlash + "/chat/completions") else { throw AIError.badURL }
        try AIQuota.ensureAvailable(limit: settings.dailyLimit)

        let trimmedHint = hint.trimmingCharacters(in: .whitespacesAndNewlines)
        var parts: [[String: Any]] = []
        if imageFileNames.isEmpty {
            // 没有图片：只按已填文字补全（题干/选项/错因等）
            guard !trimmedHint.isEmpty else { throw AIError.imageUnavailable }
            parts = [["type": "text",
                      "text": "没有题目图片。请根据下面已填写的题目信息，补全这道错题的题干、选项（若为选择题）、学生错误作答（没有就留空，不要编）、正解、错因、难度与解答：\n\n" + trimmedHint]]
        } else {
            var ask = "识别这些错题图片：题干、选项、学生的错误作答；并自己解出正解、错因与难度，给出完整解答。"
            if !trimmedHint.isEmpty {
                ask += "\n\n学生已经手打过一些信息（可能不准、不完整，仅作参考）：\n" + trimmedHint
            }
            parts = [["type": "text", "text": ask]]
            for name in imageFileNames {
                if let dataURL = Self.imageDataURL(named: name, maxEdge: 2000, quality: 0.8) {
                    parts.append(["type": "image_url", "image_url": ["url": dataURL]])
                }
            }
            guard parts.count > 1 else { throw AIError.imageUnavailable }
        }

        var body: [String: Any] = [
            "model": settings.model,
            "temperature": 0.1,
            "messages": [
                ["role": "system", "content": fillSystemPrompt],
                ["role": "user", "content": parts]
            ]
        ]
        if let extra = parseExtraParams(settings.extraJSON) {
            for (k, v) in extra where k != "response_format" { body[k] = v }
        }

        let first = try await send(body: body, url: url, key: key, withJSONMode: true)
        AIQuota.record(first.usage)
        if let parsed = parseFill(first.content) {
            var out = parsed
            out.reasoning = first.reasoning
            out.raw = first.content
            return out
        }

        // 网关不认 response_format 或 JSON 被包了壳：去掉 JSON 模式再试一次
        let second = try await send(body: body, url: url, key: key, withJSONMode: false)
        AIQuota.record(second.usage)
        if let parsed = parseFill(second.content) {
            var out = parsed
            out.reasoning = second.reasoning.isEmpty ? first.reasoning : second.reasoning
            out.raw = second.content
            return out
        }
        throw explainFailure(first: first, second: second, settings: settings)
    }

    /// 识题提示词：识别卷面（含学生自己的作答），也自己解题给正解、错因/思路与结构化解答；
    /// 没有学生作答就留空错解/错选——绝不替学生编一个「典型错解」。
    private static let fillSystemPrompt = """
    你是中国中学老师兼阅卷助手。学生发来一道题的图片（可能有自己的手写作答与红笔批改），或者只有文字题干。请判断题型、照录学生的作答（没有就留空），并补齐一条错题记录需要的信息，同时给出标准解答。
    只输出一个 JSON 对象，不要代码块、不要解释：
    {"type":"choice|subjective","subject":"数学","title":"题干","options":["选项内容"],"correct_options":"","student_options":"","student_answer":"","student_correct":false,"answer":"最终答案","steps":["步骤1","步骤2"],"reference_answer":"正解/完整解答","reason":"错因分析","difficulty":4,"confidence":"high|medium|low"}

    规则：
    1. type：有供选择的选项（含对错判断、多选）→ "choice"；填空、计算、解答、证明、实验、简答、作文等 → "subjective"。subject：按题目内容判断学科，优先从这些里选：数学、物理、化学、生物、语文、英语、历史、地理、政治、信息/编程、数学竞赛、物理竞赛、化学竞赛、生物竞赛、信息学竞赛；拿不准填空字符串。
    2. title：完整抄录题干（含已知条件、设问与各小问）；选择题不要把选项写进 title；不要抄题号、得分、老师批语。看不清的字写「□」，不要编造。
    3. options（仅选择题）：按顺序写选项内容，去掉「A.」「A、」「(A)」这类字母标号；每项一条。非选择题写 []。
    4. correct_options（仅选择题）：正确选项字母，多个连写（如 "AC"）；凭你自己的解答独立判定，不要被学生的错误答案带偏。
    5. 学生的作答（**有就照抄，没有就留空**）：
       - 选择题：student_options 填图/文字里学生实际选的字母；看不出或学生没作答就写 ""，**不要替学生编一个错选**。
       - 主观题：student_answer 填学生自己的手写作答/错误解法，**逐字照抄**（包括写错的式子、断掉的步骤、算错的数），不要替学生改对、不要脑补；红笔、老师批改、标准答案不算学生作答；图里没有学生作答（或只有文字题干）就写 ""，**不要编一个典型错解来凑数**。
       - student_correct：只有确实看到了学生作答、且你独立解出答案后判定它**正确**时才填 true（此时 student_answer / student_options 照实填学生的正确作答，reference_answer 仍给完整正确解答）；做错、或没有学生作答一律 false。不要为了凑一道错题把对的判成错的。
    6. reference_answer：你自己解出的完整正确解答（含关键步骤，不要照抄学生的错误答案）；选择题写 ""。
    7. answer：这道题的最终答案（简短：选择题写选项字母；主观题写结论，含公式用 $...$）。
    8. steps：标准解答步骤数组（3~6 步；每步一句话或一个式子，不写序号；用 Markdown + LaTeX）；选择题也给简要解析步骤。
    9. reason：学生作答与正确答案的对比点评，并点出正确思路的关键。有学生作答且错了：写清错在哪一步、为什么错（概念不清/计算失误/审题漏条件/漏步骤/思路错等）；有学生作答且 student_correct=true：不要编错因，只写「学生作答正确」并点出本题关键思路（1~3 条）；没有学生作答：不要编错因，写本题的关键思路与易错点（1~3 条）。可用 Markdown 列表。
    10. difficulty：0~8 的整数（0 送分、1 很简单、2 简单、3 偏易、4 中等、5 偏难、6 困难、7 很难、8 极难）。
    11. confidence：你对自己解出的这道题答案的把握，按实际情况填 high / medium / low——high = 题干清楚、能独立完整解出并复核过，答案确定（绝大多数正常题目都应是 high）；medium = 基本能解，但有一步或一个条件不太确定；low = 题目条件缺失、图片看不清或必须靠猜。**不要为了保守一律填 medium**；实在拿不准才填 medium/low。
    12. 排版（默认必须遵守）：title、options、student_answer、reference_answer、answer、steps、reason 用 Markdown + LaTeX —— 行内公式用 $...$，独立公式单独成行用 $$...$$，必须能被 KaTeX 渲染，不要写成 x^2、sqrt(3) 这类纯文本；只有纯文字、无公式的句子才省略标记。
    13. 这是 JSON：字符串里的反斜杠必须按 JSON 规则转义（每个 \\ 写成 \\\\），换行写成 \\n，否则解析失败。
    14. 既没有题目图片也没有给出题目文字时，返回字段全空的对象。
    15. 不提你是 AI。
    """

    /// 容错解析一键补充的返回
    static func parseFill(_ raw: String) -> AIFillResult? {
        let text = jsonCore(raw)
        guard let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var r = AIFillResult()

        let typeRaw = (stringValue(obj["type"] ?? obj["question_type"]) ?? "").lowercased()
        let rawOptions = (obj["options"] as? [Any]) ?? (obj["choices"] as? [Any]) ?? []
        let options = rawOptions.compactMap { optionText($0) }
            .map { normalizeOption($0) }
            .filter { !$0.isEmpty }
        if typeRaw.contains("choice") || typeRaw.contains("select") || typeRaw.contains("选择") || typeRaw.contains("judge") || typeRaw.contains("判断") {
            r.questionType = .choice
        } else if typeRaw.contains("subjective") || typeRaw.contains("主观") || typeRaw.contains("fill") || typeRaw.contains("solve") || typeRaw.contains("解答") || typeRaw.contains("填空") {
            r.questionType = .subjective
        } else if !options.isEmpty {
            r.questionType = .choice
        }

        r.title = (stringValue(obj["title"] ?? obj["stem"] ?? obj["question"]) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // 学科：只认预设学科名，别的（含糊、自造）一律忽略
        let subjRaw = (stringValue(obj["subject"] ?? obj["学科"]) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !subjRaw.isEmpty, SubjectMeta.presets.contains(subjRaw) { r.subject = subjRaw }

        if r.questionType == .choice {
            r.options = options
            r.correctOptions = optionIndices(from: obj["correct_options"] ?? obj["correct_answer"] ?? obj["correct"] ?? obj["answer"],
                                             count: options.count)
            r.studentOptions = optionIndices(from: obj["student_options"] ?? obj["selected_options"] ?? obj["selected"] ?? obj["student_choice"],
                                             count: options.count)
            if r.studentOptions.isEmpty, let s = obj["student_answer"] as? String,
               s.trimmingCharacters(in: .whitespacesAndNewlines).count <= 4 {
                r.studentOptions = optionIndices(from: s, count: options.count)
            }
        }

        r.studentAnswer = (stringValue(obj["student_answer"] ?? obj["wrong_answer"] ?? obj["student_solution"] ?? obj["wrong_solution"]) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // 结构化 AI 解答（详情页「AI 答案」卡用）
        r.answer = (stringValue(obj["answer"] ?? obj["final_answer"]) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let arr = obj["steps"] as? [Any] {
            r.steps = arr.compactMap { item -> String? in
                if let s = item as? String { return s }
                if let d = item as? [String: Any] { return (d["text"] as? String) ?? (d["step"] as? String) }
                return nil
            }.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        } else if let s = obj["steps"] as? String {
            r.steps = s.split(whereSeparator: { $0 == "\n" })
                .map { String($0).trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        }
        r.notes = (stringValue(obj["notes"] ?? obj["note"]) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        r.referenceAnswer = (stringValue(obj["reference_answer"] ?? obj["correct_answer"] ?? obj["solution"] ?? obj["correct_solution"]) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if r.referenceAnswer.isEmpty && r.questionType != .choice {
            // 没单独给 reference_answer → 用 answer + steps 拼一份
            var built: [String] = []
            if !r.answer.isEmpty { built.append("答案：\(r.answer)") }
            if !r.steps.isEmpty {
                built.append(r.steps.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n"))
            }
            r.referenceAnswer = built.joined(separator: "\n\n")
        }

        r.reason = (stringValue(obj["reason"] ?? obj["analysis"] ?? obj["error_analysis"] ?? obj["comment"]) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        r.difficulty = intValue(obj["difficulty"]).map { min(max($0, 0), 8) }
        let confRaw = (stringValue(obj["confidence"] ?? obj["ai_confidence"]) ?? "").lowercased()
        if ["high", "medium", "low"].contains(confRaw) { r.confidence = confRaw }

        // 图上作答其实正确：优先看 student_correct；没这个字段时看 reason 的结论句（老模型只会在 reason 里写「学生作答正确」）
        let answered = r.questionType == .choice ? !r.studentOptions.isEmpty : !r.studentAnswer.isEmpty
        let explicitCorrect = boolValue(obj["student_correct"] ?? obj["student_answer_correct"] ?? obj["student_is_correct"])
        let saidCorrect = r.reason.hasPrefix("学生作答正确") || r.reason.hasPrefix("**学生作答正确")
        r.studentCorrect = answered && (explicitCorrect ?? saidCorrect)
        return r.hasAnything ? r : nil
    }

    // MARK: 解析小工具

    /// 去掉 Markdown 代码围栏、取最外层 JSON 对象
    private static func jsonCore(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            if let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end {
                text = String(text[start...end])
            }
        }
        return text
    }

    private static func stringValue(_ any: Any?) -> String? {
        if let s = any as? String { return s }
        if let n = any as? NSNumber, !(any is Bool) { return n.stringValue }
        return nil
    }

    private static func doubleValue(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        if let n = any as? NSNumber, !(any is Bool) { return n.doubleValue }
        if let s = any as? String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if let d = Double(t) { return d }
            // "3/5" 这种写法取前一个
            if let first = t.split(whereSeparator: { $0 == "/" }).first, let d = Double(first) { return d }
        }
        return nil
    }

    private static func intValue(_ any: Any?) -> Int? {
        if let i = any as? Int { return i }
        if let n = any as? NSNumber, !(any is Bool) { return n.intValue }
        if let s = any as? String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if let i = Int(t) { return i }
            if let d = Double(t) { return Int(d.rounded()) }
            let codes: [String: Int] = ["XXXE": 0, "XXE": 1, "XE": 2, "E": 3, "M": 4, "H": 5, "XH": 6, "XXH": 7, "XXXH": 8]
            if let v = codes[t.uppercased()] { return v }
        }
        return nil
    }

    private static func boolValue(_ any: Any?) -> Bool? {
        if let b = any as? Bool { return b }
        if let n = any as? NSNumber { return n.boolValue }
        if let s = any as? String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if ["true", "yes", "1", "对", "正确", "是"].contains(t) { return true }
            if ["false", "no", "0", "错", "错误", "否"].contains(t) { return false }
        }
        return nil
    }

    private static func optionText(_ any: Any) -> String? {
        if let s = any as? String { return s }
        if let d = any as? [String: Any] {
            return (d["text"] as? String) ?? (d["content"] as? String) ?? (d["label"] as? String)
        }
        return nil
    }

    private static func describeAnswerArray(_ any: Any?, options: [String]) -> String? {
        guard let arr = any as? [Any], !arr.isEmpty else { return nil }
        let letters = arr.compactMap { item -> String? in
            if let s = item as? String { return s }
            if let i = item as? Int, i >= 0, i < options.count { return Letter.of(i) }
            if let n = item as? NSNumber, !(item is Bool) {
                let i = n.intValue
                return (i >= 0 && i < options.count) ? Letter.of(i) : nil
            }
            return nil
        }
        return letters.isEmpty ? nil : letters.joined()
    }

    /// 把 "AC" / ["A","C"] / [0,2] / 0 等写法统一成选项下标（去重、排序、越界过滤）
    static func optionIndices(from any: Any?, count: Int) -> [Int] {
        var set = Set<Int>()
        func consumeLetter(_ ch: Character) {
            guard let ascii = ch.asciiValue, ascii >= 65, ascii <= 90 else { return }
            let i = Int(ascii) - 65
            if count <= 0 || i < count { set.insert(i) }
        }
        func consumeString(_ s: String) {
            let up = s.uppercased()
            for ch in up { consumeLetter(ch) }
        }
        if let s = any as? String {
            // 纯字母/逗号串才当作选项字母；长文本不算
            let cleaned = s.replacingOccurrences(of: " ", with: "")
                .replacingOccurrences(of: "、", with: ",")
                .replacingOccurrences(of: "，", with: ",")
            if !cleaned.isEmpty, cleaned.count <= 12 {
                consumeString(cleaned)
            }
        } else if let arr = any as? [Any] {
            for item in arr {
                if let s = item as? String { consumeString(s) }
                else if let n = item as? NSNumber, !(item is Bool) {
                    let v = n.intValue
                    if v >= 0, count <= 0 || v < count { set.insert(v) }
                }
            }
        } else if let n = any as? NSNumber, !(any is Bool) {
            let v = n.intValue
            if v >= 0, count <= 0 || v < count { set.insert(v) }
        }
        var result = Array(set)
        if count > 0 { result = result.filter { $0 < count } }
        return result.sorted()
    }

    /// 容错解析对比片段数组（整卷批改 / 主观题判分共用）。
    /// 支持 t ∈ keep / add / remove / praise（蓝色粗体 + note 批注）。
    static func parseDiffSegments(_ any: Any?) -> [PaperDiffSegment] {
        var segments: [PaperDiffSegment] = []
        if let arr = any as? [Any] {
            for item in arr {
                guard let d = item as? [String: Any] else { continue }
                let rawType = (stringValue(d["t"] ?? d["type"] ?? d["kind"]) ?? "keep").lowercased()
                let t: String
                if rawType.contains("praise") || rawType.contains("highlight") || rawType.contains("blue") || rawType.contains("亮") || rawType.contains("赞") || rawType.contains("好") {
                    t = "praise"
                } else if rawType.contains("add") || rawType.contains("ins") || rawType.contains("补") || rawType.contains("缺") {
                    t = "add"
                } else if rawType.contains("remove") || rawType.contains("del") || rawType.contains("删") || rawType.contains("错") {
                    t = "remove"
                } else {
                    t = "keep"
                }
                let text = stringValue(d["text"] ?? d["content"] ?? d["value"]) ?? ""
                if text.isEmpty { continue }
                let note = stringValue(d["note"] ?? d["annotation"] ?? d["批注"] ?? d["comment"])?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                segments.append(PaperDiffSegment(t: t, text: text, note: (note?.isEmpty ?? true) ? nil : note))
            }
        } else if let s = any as? String, !s.isEmpty {
            segments.append(PaperDiffSegment(t: "keep", text: s))
        }
        if segments.count > 24 { segments = Array(segments.prefix(24)) }
        return segments
    }
}
