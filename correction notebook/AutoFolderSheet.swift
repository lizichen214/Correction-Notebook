import SwiftUI
import SwiftData

/// 自动题目夹：全库扫描「同学科 + 同来源」的题，列出可建夹的与已经归档过的
struct AutoFolderSheet: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Folder.createdAt) private var folders: [Folder]
    @Query private var mistakes: [Mistake]

    let suggestions: [AutoFolderSuggestion]

    @State private var selected: Set<String>
    /// 本次打开时临时隐藏的（刚点过忽略的）
    @State private var hidden: Set<String> = []
    @State private var restoreRevision = 0
    @State private var showIgnored = false

    init(suggestions: [AutoFolderSuggestion]) {
        self.suggestions = suggestions
        _selected = State(initialValue: Set(suggestions.filter { $0.state == .ready && !$0.ignored }.map(\.id)))
    }

    private var rows: [AutoFolderSuggestion] {
        _ = restoreRevision
        let ignoredNow = AutoFolderAdvisor.ignoredKeys
        return suggestions.filter { s in
            if hidden.contains(s.id) { return false }
            return !ignoredNow.contains(s.key)
        }
    }

    private var readyRows: [AutoFolderSuggestion] { rows.filter { $0.state == .ready } }
    private var archivedRows: [AutoFolderSuggestion] { rows.filter { $0.state != .ready } }

    private var ignoredRows: [AutoFolderSuggestion] {
        let ignoredNow = AutoFolderAdvisor.ignoredKeys
        return suggestions.filter { ignoredNow.contains($0.key) || hidden.contains($0.id) }
    }

    private var selectedRows: [AutoFolderSuggestion] {
        readyRows.filter { selected.contains($0.id) }
    }

    private var totalSelectedCount: Int {
        selectedRows.reduce(0) { $0 + $1.count }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if rows.isEmpty && ignoredRows.isEmpty {
                emptyState
            } else {
                list
            }
            Divider()
            footer
        }
        .frame(width: 680, height: 580)
    }

    // MARK: - 头部

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "wand.and.stars")
                .font(.title2)
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 3) {
                Text("自动题目夹").font(.title3.bold())
                Text("扫全库：同一学科下同一来源出现 \(AutoFolderAdvisor.threshold) 道及以上。已归档的来源也会列出来，方便确认没有漏扫。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("稍后") { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(16)
    }

    // MARK: - 列表

    private var list: some View {
        List {
            if !readyRows.isEmpty {
                Section {
                    ForEach(readyRows) { s in
                        readyRow(s)
                            .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                    }
                } header: {
                    Text("可以创建（\(readyRows.count)）")
                }
            }

            if !archivedRows.isEmpty {
                Section {
                    ForEach(archivedRows) { s in
                        archivedRow(s)
                            .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                    }
                } header: {
                    Text("已经在题目夹里（\(archivedRows.count)）")
                } footer: {
                    Text("这些来源的题已经归到夹里，不会再建新夹；只是列出来让你确认扫描范围。")
                        .font(.caption2)
                }
            }

            if !ignoredRows.isEmpty {
                Section {
                    DisclosureGroup(isExpanded: $showIgnored) {
                        ForEach(ignoredRows) { s in
                            ignoredRow(s)
                                .listRowInsets(EdgeInsets(top: 4, leading: 12, bottom: 4, trailing: 12))
                        }
                    } label: {
                        Text("已忽略 \(ignoredRows.count) 个来源")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .listStyle(.inset)
    }

    // MARK: - 行

    private func readyRow(_ s: AutoFolderSuggestion) -> some View {
        let isOn = selected.contains(s.id)
        return HStack(spacing: 12) {
            Button {
                if isOn { selected.remove(s.id) } else { selected.insert(s.id) }
            } label: {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isOn ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.plain)

            subjectTile(s)

            VStack(alignment: .leading, spacing: 3) {
                Text(s.name)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 6) {
                    Text("待归档 \(s.count) 道")
                        .font(.caption.bold())
                        .foregroundStyle(SubjectMeta.color(for: s.subject))
                    if s.archivedCount > 0 {
                        Text("· 另有 \(s.archivedCount) 道已在别的夹")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer()
            ignoreButton(s)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .onTapGesture {
            if isOn { selected.remove(s.id) } else { selected.insert(s.id) }
        }
    }

    private func archivedRow(_ s: AutoFolderSuggestion) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 15))
                .foregroundStyle(.green.opacity(0.75))
                .frame(width: 20)

            subjectTile(s)

            VStack(alignment: .leading, spacing: 3) {
                Text(s.name)
                    .font(.body)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(detailText(s))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            ignoreButton(s)
        }
        .padding(.vertical, 2)
    }

    private func ignoredRow(_ s: AutoFolderSuggestion) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "eye.slash")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 18)
            Text(s.name)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
            Button("恢复") {
                AutoFolderAdvisor.restore([s.key])
                hidden.remove(s.id)
                restoreRevision += 1
                if s.state == .ready { selected.insert(s.id) }
            }
            .buttonStyle(.link)
            .font(.caption)
        }
    }

    private func subjectTile(_ s: AutoFolderSuggestion) -> some View {
        Image(systemName: SubjectMeta.icon(for: s.subject))
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 28, height: 28)
            .background(SubjectMeta.color(for: s.subject))
            .clipShape(RoundedRectangle(cornerRadius: 7))
    }

    private func ignoreButton(_ s: AutoFolderSuggestion) -> some View {
        Button {
            AutoFolderAdvisor.ignore([s.key])
            hidden.insert(s.id)
            selected.remove(s.id)
            restoreRevision += 1
        } label: {
            Label("忽略", systemImage: "eye.slash")
                .font(.caption)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.secondary.opacity(0.1))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help("以后不再为这个来源提示，可在「已忽略」里恢复")
    }

    private func detailText(_ s: AutoFolderSuggestion) -> String {
        if s.existsSameNameFolder {
            return "共 \(s.totalCount) 道 · 已有同名题目夹"
        }
        if s.archivedCount == s.totalCount {
            let names = s.archiveNames.isEmpty ? "题目夹" : s.archiveNames.joined(separator: "、")
            return "共 \(s.totalCount) 道 · 全部在「\(names)」"
        }
        let names = s.archiveNames.isEmpty ? "题目夹" : s.archiveNames.joined(separator: "、")
        return "共 \(s.totalCount) 道 · \(s.archivedCount) 道在「\(names)」，剩 \(s.count) 道不够 \(AutoFolderAdvisor.threshold) 道"
    }

    // MARK: - 空态

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 42))
                .foregroundStyle(.green)
            Text("全库扫过了，没有可合并的来源").font(.title3.bold())
            Text("同一学科下同一个来源攒够 \(AutoFolderAdvisor.threshold) 道题时，这里会给出建议")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 底部

    private var footer: some View {
        HStack(spacing: 10) {
            if readyRows.count > 1 {
                Button(selectedRows.count == readyRows.count ? "全不选" : "全选") {
                    if selectedRows.count == readyRows.count {
                        selected.subtract(readyRows.map(\.id))
                    } else {
                        selected.formUnion(readyRows.map(\.id))
                    }
                }
                .buttonStyle(.link)
            }

            if !readyRows.isEmpty || !archivedRows.isEmpty {
                Button("忽略全部（\(readyRows.count + archivedRows.count)）") {
                    let keys = (readyRows + archivedRows).map(\.key)
                    AutoFolderAdvisor.ignore(keys)
                    hidden.formUnion((readyRows + archivedRows).map(\.id))
                    selected.removeAll()
                    restoreRevision += 1
                }
                .buttonStyle(.link)
                .foregroundStyle(.secondary)
            }

            if !ignoredRows.isEmpty {
                Button("全部恢复") {
                    AutoFolderAdvisor.restoreIgnored()
                    hidden.removeAll()
                    selected = Set(readyRows.map(\.id))
                    restoreRevision += 1
                }
                .buttonStyle(.link)
                .foregroundStyle(.secondary)
            }

            Spacer()

            Text("共 \(totalSelectedCount) 道题")
                .font(.caption)
                .foregroundStyle(.secondary)

            Button("创建 \(selectedRows.count) 个题目夹") { create() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(selectedRows.isEmpty)
        }
        .padding(14)
    }

    // MARK: - 执行

    private func create() {
        for s in selectedRows {
            let folder: Folder
            if let exist = folders.first(where: { $0.name == s.name }) {
                folder = exist
            } else {
                let f = Folder(name: s.name,
                               icon: SubjectMeta.icon(for: s.subject),
                               colorName: SubjectMeta.colorName(for: s.subject))
                context.insert(f)
                folder = f
            }

            let ids = Set(s.mistakeIDs)
            for m in mistakes where ids.contains(m.id) && m.folderID == nil {
                m.folderID = folder.id
            }
        }

        try? context.save()
        dismiss()
    }
}
