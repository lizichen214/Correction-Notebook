import SwiftUI
import SwiftData

/// 新建 / 编辑练习册：名称、关联学科、图标、颜色。
/// 关联学科后，只有该学科的题能归入这本练习册。
struct WorkbookEditorSheet: View {
    /// nil = 新建
    let workbook: Workbook?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context

    @State private var name: String
    @State private var icon: String
    @State private var colorName: String
    @State private var subject: String      // "" = 不限学科

    private static let iconChoices: [String] = [
        "book.closed", "book", "text.book.closed", "graduationcap",
        "function", "atom", "flask", "leaf", "globe.asia.australia",
        "paintpalette", "music.note", "figure.run", "hammer",
        "chevron.left.forwardslash.chevron.right", "lightbulb", "square.stack.3d.up"
    ]

    init(workbook: Workbook?) {
        self.workbook = workbook
        _name = State(initialValue: workbook?.name ?? "")
        _icon = State(initialValue: workbook?.icon ?? "book.closed")
        _colorName = State(initialValue: workbook?.colorName ?? "indigo")
        _subject = State(initialValue: workbook?.subject ?? "")
    }

    private var allSubjects: [String] {
        SubjectMeta.groups.flatMap { $0.subjects.map(\.name) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(workbook == nil ? "新建练习册" : "编辑练习册")
                    .font(.title3.bold())
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("保存") { save() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(16)
            Divider()

            Form {
                Section("名称") {
                    TextField("例如：数学 · 人教B版", text: $name)
                }

                Section {
                    Picker("学科", selection: $subject) {
                        Text("不限学科（任何题都能归入）").tag("")
                        ForEach(allSubjects, id: \.self) { s in
                            Text(s).tag(s)
                        }
                    }
                } header: {
                    Text("关联学科")
                } footer: {
                    Text(subject.isEmpty
                         ? "不限学科时，任何学科的题都能归到这本练习册。"
                         : "只有「\(subject)」的题能归入；匹配章节时也会优先推荐这本。")
                        .font(.caption)
                }

                Section("图标") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 8),
                              spacing: 8) {
                        ForEach(Self.iconChoices, id: \.self) { symbol in
                            Button {
                                icon = symbol
                            } label: {
                                Image(systemName: symbol)
                                    .font(.system(size: 15))
                                    .frame(width: 30, height: 30)
                                    .background(icon == symbol
                                                ? FolderMeta.color(for: colorName).opacity(0.18)
                                                : Color.secondary.opacity(0.06))
                                    .foregroundStyle(icon == symbol
                                                     ? FolderMeta.color(for: colorName)
                                                     : Color.secondary)
                                    .clipShape(RoundedRectangle(cornerRadius: 7))
                                    .overlay {
                                        if icon == symbol {
                                            RoundedRectangle(cornerRadius: 7)
                                                .stroke(FolderMeta.color(for: colorName), lineWidth: 1.5)
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                            .help(symbol)
                        }
                    }
                    .padding(.vertical, 2)
                }

                Section("颜色") {
                    HStack(spacing: 8) {
                        ForEach(FolderMeta.colors, id: \.name) { item in
                            Button {
                                colorName = item.name
                            } label: {
                                Circle()
                                    .fill(item.color)
                                    .frame(width: 18, height: 18)
                                    .overlay {
                                        Circle()
                                            .strokeBorder(Color.primary.opacity(colorName == item.name ? 0.55 : 0),
                                                          lineWidth: 2)
                                    }
                            }
                            .buttonStyle(.plain)
                            .help(item.name)
                        }
                        Spacer()
                    }
                }

                Section("预览") {
                    HStack(spacing: 8) {
                        Image(systemName: icon)
                            .font(.system(size: 16))
                            .foregroundStyle(FolderMeta.color(for: colorName))
                        Text(name.isEmpty ? "（未命名）" : name)
                            .font(.body.bold())
                        if !subject.isEmpty {
                            Text(subject)
                                .font(.caption2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(FolderMeta.color(for: colorName).opacity(0.15))
                                .foregroundStyle(FolderMeta.color(for: colorName))
                                .clipShape(Capsule())
                        }
                        Spacer()
                    }
                }
            }
            .formStyle(.grouped)
        }
        .frame(width: 470, height: 580)
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let subjectValue = subject.isEmpty ? nil : subject

        if let wb = workbook {
            wb.name = trimmed
            wb.icon = icon
            wb.colorName = colorName
            wb.subject = subjectValue
        } else {
            let wb = Workbook(name: trimmed, icon: icon, colorName: colorName, subject: subjectValue)
            context.insert(wb)
        }
        try? context.save()
        dismiss()
    }
}
