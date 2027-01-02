import SwiftUI

// MARK: - 主观题逐行 diff

enum LineDiff: Equatable {
    case common(String)                    // 相同行 → 黑
    case replace(old: String, new: String) // 错：红划掉 + 旁边绿重写（非子串关系）
    case inline([InlineSegment])           // 同行互为子串：行内红删 / 绿加
    case delete(String)                    // 多了 → 红划掉
    case insert(String)                    // 少了 → 绿加
}

/// 行内差异片段（同行互为连续子串时使用）
struct InlineSegment: Equatable {
    enum Kind: Equatable { case common, add, remove }
    let kind: Kind
    let text: String
}

// MARK: - 选择题选项标记

enum OptionMark: Equatable {
    case common  // 黑：你的答案与正确答案都选了它（选对）
    case correct // 绿：正确答案（单选答对 / 漏选）
    case wrong   // 红：你选了但正确答案没有（错选）
    case none    // 灰：都没选
}

enum DiffEngine {
    /// 行级 LCS diff。old = 错解，new = 正解。
    static func lineDiff(old: String, new: String) -> [LineDiff] {
        let a = old.components(separatedBy: "\n")
        let b = new.components(separatedBy: "\n")
        let n = a.count, m = b.count
        var dp = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                if a[i] == b[j] {
                    dp[i][j] = dp[i + 1][j + 1] + 1
                } else {
                    dp[i][j] = max(dp[i + 1][j], dp[i][j + 1])
                }
            }
        }

        enum Op { case common(String), del(String), ins(String) }
        var ops: [Op] = []
        var i = 0, j = 0
        while i < n && j < m {
            if a[i] == b[j] {
                ops.append(.common(a[i])); i += 1; j += 1
            } else if dp[i + 1][j] >= dp[i][j + 1] {
                ops.append(.del(a[i])); i += 1
            } else {
                ops.append(.ins(b[j])); j += 1
            }
        }
        while i < n { ops.append(.del(a[i])); i += 1 }
        while j < m { ops.append(.ins(b[j])); j += 1 }

        var result: [LineDiff] = []
        var k = 0
        while k < ops.count {
            switch ops[k] {
            case .common(let s):
                result.append(.common(s)); k += 1
            case .del(let s):
                if k + 1 < ops.count, case .ins(let t) = ops[k + 1] {
                    // 同行：若互为连续子串，做行内红删/绿加；否则整行替换
                    if let segs = inlineSegments(old: s, new: t) {
                        result.append(.inline(segs))
                    } else {
                        result.append(.replace(old: s, new: t))
                    }
                    k += 2
                } else {
                    result.append(.delete(s)); k += 1
                }
            case .ins(let s):
                result.append(.insert(s)); k += 1
            }
        }
        return result
    }

    /// 若 old/new 互为连续子串（substring，非子序列），返回行内着色片段；否则 nil。
    /// - old 是 new 的子串：old 保持黑，new 多出的前后缀标绿（添加）。
    /// - new 是 old 的子串：new 保持黑，old 多出的前后缀标红（删除）。
    static func inlineSegments(old: String, new: String) -> [InlineSegment]? {
        if !old.isEmpty, let r = new.range(of: old) {
            let prefix = String(new[new.startIndex..<r.lowerBound])
            let suffix = String(new[r.upperBound..<new.endIndex])
            var segs: [InlineSegment] = []
            if !prefix.isEmpty { segs.append(InlineSegment(kind: .add, text: prefix)) }
            segs.append(InlineSegment(kind: .common, text: old))
            if !suffix.isEmpty { segs.append(InlineSegment(kind: .add, text: suffix)) }
            return segs
        }
        if !new.isEmpty, let r = old.range(of: new) {
            let prefix = String(old[old.startIndex..<r.lowerBound])
            let suffix = String(old[r.upperBound..<old.endIndex])
            var segs: [InlineSegment] = []
            if !prefix.isEmpty { segs.append(InlineSegment(kind: .remove, text: prefix)) }
            segs.append(InlineSegment(kind: .common, text: new))
            if !suffix.isEmpty { segs.append(InlineSegment(kind: .remove, text: suffix)) }
            return segs
        }
        return nil
    }

    /// 选择题某个选项的标记。
    /// 「正确∩我的」一律走 .common（黑）——表示你和答案都选了它，单选答对也是黑。
    /// 绿色只表示「正确答案，但你没选」（即漏选），这样黑/绿语义不重叠。
    static func optionMark(index: Int, correct: Set<Int>, user: Set<Int>) -> OptionMark {
        let inC = correct.contains(index)
        let inU = user.contains(index)
        if inC && inU {
            return .common
        } else if inC {
            return .correct
        } else if inU {
            return .wrong
        } else {
            return .none
        }
    }

    /// 索引转选项字母：0→A、25→Z、26→AA…
    static func optionLetter(_ index: Int) -> String {
        var n = index
        var s = ""
        repeat {
            s = String(UnicodeScalar(65 + n % 26)!) + s
            n = n / 26 - 1
        } while n >= 0
        return s
    }
}

// MARK: - 主观题逐行 diff 视图

struct LineDiffView: View {
    let lines: [LineDiff]
    /// 窄栏（PDF 分栏导出）时开启：被替换的两段上下堆叠，避免在 160pt 宽的栏里各占一半宽度被挤成碎行
    var stacked: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: stacked ? 2 : 4) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                row(line)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func row(_ line: LineDiff) -> some View {
        switch line {
        case .common(let s):
            Text(s.isEmpty ? " " : s)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
        case .delete(let s):
            Text(s)
                .foregroundStyle(.red)
                .strikethrough()
                .textSelection(.enabled)
        case .insert(let s):
            Text(s)
                .foregroundStyle(.green)
                .textSelection(.enabled)
        case .replace(let old, let new):
            if stacked {
                VStack(alignment: .leading, spacing: 1) {
                    Text(old)
                        .foregroundStyle(.red)
                        .strikethrough()
                        .textSelection(.enabled)
                    Text(new)
                        .foregroundStyle(.green)
                        .textSelection(.enabled)
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(old)
                        .foregroundStyle(.red)
                        .strikethrough()
                        .textSelection(.enabled)
                    Image(systemName: "arrow.right")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(new)
                        .foregroundStyle(.green)
                        .textSelection(.enabled)
                }
            }
        case .inline(let segments):
            Text(inlineAttributed(segments))
                .textSelection(.enabled)
        }
    }

    private func inlineAttributed(_ segments: [InlineSegment]) -> AttributedString {
        var result = AttributedString()
        for seg in segments {
            var part = AttributedString(seg.text)
            switch seg.kind {
            case .common:
                part.foregroundColor = .primary
            case .add:
                part.foregroundColor = .green
            case .remove:
                part.foregroundColor = .red
                part.strikethroughStyle = .single
            }
            result.append(part)
        }
        return result
    }
}

// MARK: - 选择题答题卡

struct AnswerCardView: View {
    let options: [String]
    let correct: Set<Int>
    let user: Set<Int>

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(options.indices, id: \.self) { i in
                optionRow(i)
            }
        }
    }

    private func optionRow(_ i: Int) -> some View {
        let mark = DiffEngine.optionMark(index: i, correct: correct, user: user)
        return HStack(spacing: 10) {
            Text(DiffEngine.optionLetter(i))
                .font(.subheadline.bold())
                .frame(width: 24, height: 24)
                .background(letterBg(mark))
                .foregroundStyle(letterFg(mark))
                .clipShape(Circle())
            MarkdownText(text: options[i].isEmpty ? "（空）" : options[i],
                         fontSize: 13,
                         color: mark == .none ? .secondary : .primary,
                         lineSpacing: 2)
            Spacer()
            markIcon(mark)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(bg(mark))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(border(mark), lineWidth: mark == .none ? 1 : 1.5))
    }

    private func bg(_ mark: OptionMark) -> Color {
        switch mark {
        case .common: return Color.black.opacity(0.07)
        case .correct: return Color.green.opacity(0.12)
        case .wrong: return Color.red.opacity(0.12)
        case .none: return Color.clear
        }
    }

    private func border(_ mark: OptionMark) -> Color {
        switch mark {
        case .common: return Color.black.opacity(0.6)
        case .correct: return Color.green.opacity(0.65)
        case .wrong: return Color.red.opacity(0.65)
        case .none: return Color.secondary.opacity(0.3)
        }
    }

    private func letterFg(_ mark: OptionMark) -> Color {
        mark == .none ? Color.secondary : Color.white
    }

    private func letterBg(_ mark: OptionMark) -> Color {
        switch mark {
        case .common: return .black
        case .correct: return .green
        case .wrong: return .red
        case .none: return Color.secondary.opacity(0.2)
        }
    }

    @ViewBuilder
    private func markIcon(_ mark: OptionMark) -> some View {
        switch mark {
        case .common:
            Image(systemName: "checkmark").foregroundStyle(.primary)
        case .correct:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .wrong:
            Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
        case .none:
            EmptyView()
        }
    }
}
