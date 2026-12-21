import SwiftUI
import SwiftData

// MARK: - 题目夹管理

struct FolderManagerView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Folder.createdAt) private var folders: [Folder]
    @Query private var mistakes: [Mistake]

    @State private var showingEditor = false
    @State private var editingFolder: Folder?
    @State private var showingMove = false
    @State private var moveSource: Folder?
    @State private var showingMerge = false
    @State private var mergeSource: Folder?
    @State private var showingDelete = false
    @State private var folderToDelete: Folder?

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if folders.isEmpty {
                emptyState
            } else {
                List {
                    ForEach(folders) { f in
                        FolderRow(folder: f, count: count(in: f))
                            .contextMenu { folderMenu(for: f) }
                    }
                }
                .listStyle(.inset)
            }
        }
        .frame(minWidth: 560, minHeight: 460)
        .sheet(isPresented: $showingEditor) {
            FolderEditorView(folder: editingFolder)
        }
        .sheet(isPresented: $showingMove) {
            if let src = moveSource {
                FolderMoveSheet(source: src, folders: folders, mistakes: mistakes, mode: .move)
            }
        }
        .sheet(isPresented: $showingMerge) {
            if let src = mergeSource {
                FolderMoveSheet(source: src, folders: folders, mistakes: mistakes, mode: .merge)
            }
        }
        .alert("删除题目夹？", isPresented: $showingDelete) {
            Button("删除（保留题目）", role: .destructive) { confirmDelete() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("「\(folderToDelete?.name ?? "")」里的 \(count(in: folderToDelete)) 道题会保留，只是不再属于任何题目夹。")
        }
    }

    private func count(in f: Folder?) -> Int {
        guard let f else { return 0 }
        return mistakes.filter { $0.folderID == f.id }.count
    }

    private func confirmDelete() {
        guard let f = folderToDelete else { return }
        for m in mistakes where m.folderID == f.id {
            m.folderID = nil
        }
        context.delete(f)
        try? context.save()
    }

    private var header: some View {
        HStack {
            Image(systemName: "folder.badge.gearshape")
                .font(.title2).foregroundStyle(.tint)
            Text("题目夹").font(.title2.bold())
            Spacer()
            Button {
                editingFolder = nil
                showingEditor = true
            } label: {
                Label("新建题目夹", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
        }
        .padding(16)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "folder.badge.plus")
                .font(.system(size: 44)).foregroundStyle(.secondary)
            Text("还没有题目夹").font(.title3.bold())
            Text("建一个题目夹，把不同科目的错题按主题收集起来")
                .foregroundStyle(.secondary)
            Button("新建题目夹") { editingFolder = nil; showingEditor = true }
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func folderMenu(for f: Folder) -> some View {
        Button("编辑") { editingFolder = f; showingEditor = true }
        Button("移动所有题目到…") { moveSource = f; showingMove = true }
        Button("合并到…") { mergeSource = f; showingMerge = true }
        Divider()
        Button("删除（保留题目）", role: .destructive) { folderToDelete = f; showingDelete = true }
    }
}

// MARK: - 题目夹行

struct FolderRow: View {
    let folder: Folder
    let count: Int

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: folder.icon)
                .font(.title3)
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(FolderMeta.color(for: folder.colorName))
                .clipShape(RoundedRectangle(cornerRadius: 7))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(folder.name).font(.body)
                    if folder.importance > 0 {
                        Text(folder.importanceText).font(.caption.bold()).foregroundStyle(.red)
                    }
                }
                Text("\(count) 道题").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.vertical, 4)
    }
}

// MARK: - 新建/编辑题目夹

struct FolderEditorView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    var folder: Folder?

    @State private var name: String
    @State private var icon: String
    @State private var colorName: String
    @State private var importance: Int

    init(folder: Folder?) {
        self.folder = folder
        _name = State(initialValue: folder?.name ?? "")
        _icon = State(initialValue: folder?.icon ?? "folder")
        _colorName = State(initialValue: folder?.colorName ?? "blue")
        _importance = State(initialValue: folder?.importance ?? 3)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(folder == nil ? "新建题目夹" : "编辑题目夹").font(.title3.bold())
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("保存") { save() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(16)
            Divider()
            Form {
                TextField("题目夹名称", text: $name)
                Picker("图标", selection: $icon) {
                    ForEach(FolderMeta.icons, id: \.self) { ic in
                        Label(ic, systemImage: ic).tag(ic)
                    }
                }
                Picker("颜色", selection: $colorName) {
                    ForEach(FolderMeta.colors, id: \.name) { c in
                        Label(c.name, systemImage: "circle.fill").tint(c.color).tag(c.name)
                    }
                }
                ImportancePicker(level: $importance)
            }
            .formStyle(.grouped)
        }
        .frame(width: 420, height: 400)
    }

    private func save() {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return }
        if let f = folder {
            f.name = n
            f.icon = icon
            f.colorName = colorName
            f.importance = min(max(importance, 1), 5)
        } else {
            context.insert(Folder(name: n, icon: icon, colorName: colorName, importance: importance))
        }
        try? context.save()
        dismiss()
    }
}

// MARK: - 迁移/合并目标选择

struct FolderMoveSheet: View {
    enum Mode { case move, merge }

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    let source: Folder
    let folders: [Folder]
    let mistakes: [Mistake]
    let mode: Mode

    @State private var targetID: UUID?

    private var targets: [Folder] { folders.filter { $0.id != source.id } }

    private var movingCount: Int {
        mistakes.filter { $0.folderID == source.id }.count
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(mode == .move ? "移动题目" : "合并题目夹").font(.title3.bold())
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(16)
            Divider()
            Text("把「\(source.name)」里的 \(movingCount) 道题\(mode == .move ? "移动" : "合并")到…")
                .font(.caption).foregroundStyle(.secondary)
                .padding(.vertical, 8)
            if targets.isEmpty {
                Text("没有其他题目夹")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(targets) { f in
                        Button {
                            targetID = f.id
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: f.icon)
                                    .foregroundStyle(FolderMeta.color(for: f.colorName))
                                Text(f.name)
                                Spacer()
                                if targetID == f.id {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .listStyle(.inset)
            }
            Divider()
            HStack {
                Spacer()
                Button {
                    execute()
                } label: {
                    Text(mode == .move ? "移动" : "合并")
                }
                .buttonStyle(.borderedProminent)
                .disabled(targetID == nil)
            }
            .padding(14)
        }
        .frame(width: 420, height: 420)
    }

    private func execute() {
        guard let tid = targetID else { return }
        for m in mistakes where m.folderID == source.id {
            m.folderID = tid
        }
        if mode == .merge {
            context.delete(source)
        }
        try? context.save()
        dismiss()
    }
}
