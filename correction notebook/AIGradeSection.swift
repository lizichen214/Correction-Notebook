import SwiftUI

/// 详情页（主观题）：输入答案 → AI 评分（0~10）+ 点评 + 作答对比
/// 对比用色与复习/整卷批改一致：加粗=答对保留，蓝粗=亮点（带批注），绿=应补充，红删线=应删去。
struct AIGradeSection: View {
    let mistake: Mistake

    @State private var answer = ""
    @State private var grading = false
    @State private var result: AIGradeResult?
    @State private var errorText: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.purple)
                Text("自测 · AI 评分")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.purple)
                    .textCase(.uppercase)
                    .kerning(0.4)
                Text("输入你的答案，AI 对照正解打分并逐段批注")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Spacer()
                if result != nil {
                    Button("再答一次") {
                        answer = ""
                        result = nil
                        errorText = nil
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
            }

            if let result {
                resultBlock(result)
            } else {
                inputBlock
            }
        }
    }

    private var inputBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextEditor(text: $answer)
                .font(.system(size: 13.5))
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(minHeight: 110, maxHeight: 190)
                .background(Color.secondary.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(Color.secondary.opacity(0.2), lineWidth: 1)
                )
                .overlay(alignment: .topLeading) {
                    if answer.isEmpty {
                        Text("在这里写你的答案、关键步骤（支持 $...$ 公式）…")
                            .font(.system(size: 13))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 16)
                            .allowsHitTesting(false)
                    }
                }
                .disabled(grading)

            HStack(spacing: 10) {
                if !AIKeychain.hasKey {
                    Text("还没填 API Key，先去「AI 设置…」")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else if !mistake.correctSolution.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("AI 会对照上面填写的正解判分，分数不写回复习记录")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else {
                    Text("这道题还没填正解，AI 会先自己解一遍再对照评分")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    Task { await grade() }
                } label: {
                    if grading {
                        HStack(spacing: 5) {
                            ProgressView().controlSize(.mini)
                            Text("AI 正在评分…")
                        }
                    } else {
                        Label("提交，AI 评分", systemImage: "sparkles")
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(grading || answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !AIKeychain.hasKey)
            }
            if let errorText {
                Text(errorText)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func resultBlock(_ grade: AIGradeResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("AI 评分")
                    .font(.subheadline.bold())
                Text("\(grade.score) / 10")
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .foregroundStyle(ReviewEngine.color(for: grade.score))
                Text(ReviewEngine.label(for: grade.score))
                    .font(.caption)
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
            if let errorText {
                Text(errorText).font(.caption).foregroundStyle(.red)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.purple.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private func grade() async {
        let a = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !a.isEmpty, !grading else { return }
        errorText = nil
        let settings = AISettings.load()
        guard AIKeychain.hasKey else {
            errorText = "还没填 API Key（先到「AI 设置…」里填）"
            return
        }
        guard AIQuota.remaining(limit: settings.dailyLimit) > 0 else {
            errorText = "今日 AI 额度用完，明天再试。"
            return
        }
        grading = true
        do {
            let r = try await AIService.gradeAnswer(questionTitle: mistake.title,
                                                    options: mistake.isChoice ? mistake.options : [],
                                                    referenceAnswer: mistake.correctSolution,
                                                    studentAnswer: a,
                                                    subject: mistake.subject,
                                                    mode: .mastery,
                                                    settings: settings)
            result = r
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        grading = false
    }
}
