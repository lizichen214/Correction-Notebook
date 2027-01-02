import SwiftUI
import SwiftData
import AppKit
import UniformTypeIdentifiers

/// 「AI 错题」入口：只有图片上传框，不填任何字段。
/// 点击或拖入题目图片 → 点「AI 识别作答」→ 识别完直接进入经典编辑页（Pro 版：预填 + AI 标注）等待确认 →
/// 保存后自动打开详情页等待追问。
/// 每次重新上传都会清掉并删除上一轮的图片（不留孤儿文件）。
struct AIMistakeView: View {
    @Environment(\.dismiss) private var dismiss

    /// 保存成功后回调（主界面据此自动打开详情看 AI 解答 / 追问）
    var onSaved: ((Mistake) -> Void)?

    @State private var images: [String] = []
    /// 本次新存进磁盘的图（还没保存成错题）；换图 / 关闭 / 丢弃时删掉，不留孤儿文件
    @State private var addedImages: Set<String> = []
    @State private var showingImporter = false
    @State private var dropTargeted = false
    @State private var busy = false
    @State private var result: AIFillResult?
    @State private var errorText: String?
    /// 已交给编辑页并保存 → 图片归错题所有，关闭时不能再删
    @State private var didSave = false

    var body: some View {
        Group {
            if let r = result, !busy {
                // 识别完 → 经典编辑页的 Pro 版（预填 + AI 标注），等用户核对保存
                MistakeEditorView(mistake: nil,
                                  prefill: r,
                                  extraImages: images,
                                  onBack: {
                                      clearImages()
                                      discardResult()
                                  },
                                  onSaved: { m in
                                      didSave = true
                                      onSaved?(m)
                                  })
            } else {
                uploadScreen
            }
        }
        .onDisappear {
            // 整个入口关闭时还没保存：删掉本次上传的图，不留孤儿
            if !didSave { clearImages() }
        }
    }

    // MARK: - 上传屏

    private var uploadScreen: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    uploadBox
                    runButton
                    statusLine
                    if let errorText {
                        Label(errorText, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(16)
            }
        }
        .frame(width: 640, height: 620)
        .fileImporter(
            isPresented: $showingImporter,
            allowedContentTypes: [.image],
            allowsMultipleSelection: true
        ) { res in
            if case .success(let urls) = res { importURLs(urls) }
        }
        .onDrop(of: [UTType.fileURL], isTargeted: $dropTargeted) { providers in
            handleDrop(providers)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "wand.and.stars")
                .font(.title3)
                .foregroundStyle(.purple)
            VStack(alignment: .leading, spacing: 2) {
                Text("AI 错题")
                    .font(.title2.bold())
                Text("只传图片：AI 识别作答，填好整道题 → 进编辑页核对 → 保存后自动打开题目")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("关闭") { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(16)
    }

    // MARK: - 上传框（点击 / 拖入）

    private var uploadBox: some View {
        Group {
            if images.isEmpty {
                Button {
                    showingImporter = true
                } label: {
                    VStack(spacing: 10) {
                        ZStack {
                            Circle()
                                .fill(LinearGradient(colors: [Color.purple.opacity(0.18), Color.indigo.opacity(0.12)],
                                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                                .frame(width: 72, height: 72)
                            Image(systemName: dropTargeted ? "arrow.down.circle.fill" : "photo.on.rectangle.angled")
                                .font(.system(size: 30, weight: .medium))
                                .foregroundStyle(.purple)
                        }
                        Text(dropTargeted ? "松手就加进来" : "点击上传，或把图片拖到这里")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text("一次可以放多张，不设上限；没有作答、只有题目也能传（错解留空，不编）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 220)
                    .background(
                        LinearGradient(colors: [Color.purple.opacity(dropTargeted ? 0.14 : 0.05),
                                                Color.indigo.opacity(dropTargeted ? 0.10 : 0.02)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(style: StrokeStyle(lineWidth: dropTargeted ? 2.5 : 1.5, dash: [7]))
                            .foregroundStyle(Color.purple.opacity(dropTargeted ? 0.9 : 0.4))
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(busy)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(images, id: \.self) { name in
                                thumb(name)
                            }
                            replaceTile
                        }
                        .padding(.vertical, 4)
                        .padding(.horizontal, 2)
                    }
                    Text(dropTargeted
                         ? "松手就把当前这些图换成拖进来的"
                         : "共 \(images.count) 张。再拖入图片或点「换图」会清掉并删除当前这些图（替换成新的）")
                        .font(.caption2)
                        .foregroundStyle(dropTargeted ? Color.purple : Color.secondary)
                }
                .padding(10)
                .background(Color.purple.opacity(dropTargeted ? 0.10 : 0.04))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(style: StrokeStyle(lineWidth: dropTargeted ? 2.5 : 1.5, dash: [7]))
                        .foregroundStyle(Color.purple.opacity(dropTargeted ? 0.9 : 0.35))
                }
            }
        }
    }

    private func thumb(_ name: String) -> some View {
        ZStack(alignment: .topTrailing) {
            if let img = ImageStore.loadImage(named: name) {
                ZoomableImage(image: img, contentMode: .fill, size: CGSize(width: 96, height: 96))
            } else {
                RoundedRectangle(cornerRadius: 8)
                    .fill(.quaternary)
                    .frame(width: 96, height: 96)
            }
            if !busy {
                Button {
                    removeImage(name)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.white, .black.opacity(0.6))
                }
                .buttonStyle(.plain)
                .padding(4)
                .help("移除这张图（同时删掉文件）")
            }
        }
    }

    private var replaceTile: some View {
        Button {
            showingImporter = true
        } label: {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5]))
                .foregroundStyle(.secondary)
                .frame(width: 96, height: 96)
                .overlay {
                    VStack(spacing: 4) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.title3)
                        Text("换图").font(.caption2)
                    }
                    .foregroundStyle(.secondary)
                }
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .help("重新上传：会清掉并删除当前这批图片，换成新选的")
    }

    // MARK: - 主按钮

    private var canRun: Bool { !busy && !images.isEmpty && AIKeychain.hasKey }

    private var runButton: some View {
        Button {
            Task { await run() }
        } label: {
            HStack(spacing: 8) {
                if busy {
                    ProgressView().controlSize(.small).tint(.white)
                    Text("AI 识别作答中…")
                } else {
                    Image(systemName: "sparkles")
                        .font(.system(size: 14, weight: .semibold))
                    Text("AI 识别作答")
                }
            }
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(
                LinearGradient(colors: [Color.purple, Color.indigo.opacity(0.92)],
                               startPoint: .leading, endPoint: .trailing),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(.white.opacity(0.18), lineWidth: 0.8)
            }
            .shadow(color: Color.purple.opacity(canRun ? 0.38 : 0), radius: 10, y: 4)
            .opacity(canRun || busy ? 1 : 0.42)
        }
        .buttonStyle(.plain)
        .disabled(!canRun)
        .help("把图片发给模型：识别题干、选项和你图上的作答；自己解出正解、错因、难度与完整解答，填进编辑页等你核对")
    }

    private var statusLine: some View {
        Group {
            if busy {
                Text("看图识别 + 独立解题，通常 20–60 秒（图多会久一点）；完成后自动进入编辑页")
            } else if images.isEmpty {
                Text("先上传题目图片：点上面的框选图，或直接把图片拖进窗口")
            } else if !AIKeychain.hasKey {
                Text("还没填 API Key：打开任意一道题的「AI 设置…」填一次")
            } else {
                Text("点「AI 识别作答」：识别完直接进编辑页（已填好、带 AI 标注），核对后保存，自动打开题目")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - 行为

    private func run() async {
        guard !busy else { return }
        guard !images.isEmpty else {
            errorText = "先上传题目图片"
            return
        }
        guard AIKeychain.hasKey else {
            errorText = "还没填 API Key：打开任意一道题的「AI 设置…」填一次即可。"
            return
        }
        let settings = AISettings.load()
        guard AIQuota.remaining(limit: settings.dailyLimit) > 0 else {
            errorText = "今日 AI 额度已用完（\(settings.dailyLimit) 次/天），明天自动重置。"
            return
        }
        busy = true
        errorText = nil
        result = nil
        do {
            result = try await AIService.fillAll(imageFileNames: images, hint: "", settings: settings)
        } catch let error as AIError {
            if case .imageNotSupported = error {
                errorText = "当前模型（\(settings.model)）不支持图片输入，到「AI 设置…」换一个能看图的模型。"
            } else {
                errorText = error.errorDescription ?? error.localizedDescription
            }
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
        busy = false
    }

    /// 拖入图片：等所有拖进来的文件都读成 URL，再当成「一批」导入（否则会互相替换掉）
    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        let typeID = UTType.fileURL.identifier
        let usable = providers.filter { $0.hasItemConformingToTypeIdentifier(typeID) }
        guard !usable.isEmpty, !busy else { return false }
        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [URL] = []
        for p in usable {
            group.enter()
            p.loadItem(forTypeIdentifier: typeID, options: nil) { item, _ in
                var u: URL?
                if let data = item as? Data {
                    u = URL(dataRepresentation: data, relativeTo: nil)
                } else if let url = item as? URL {
                    u = url
                }
                if let u {
                    lock.lock(); urls.append(u); lock.unlock()
                }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            // 只收图片文件；拖一坨别的进来就忽略
            let imgs = urls.filter { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) ?? false }
            if !imgs.isEmpty { importURLs(imgs) }
        }
        return true
    }

    /// 导入一批图片（点击选图 / 拖入共用）：
    /// 每次新上传先清掉并删除上一轮的图片文件，再存这一批 —— 不留孤儿、不累积。
    private func importURLs(_ urls: [URL]) {
        guard !busy else { return }
        let imageURLs = urls.filter { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) ?? false }
        guard !imageURLs.isEmpty else { return }
        clearImages()
        var added: [String] = []
        for url in imageURLs {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            if let data = ImageStore.jpegData(from: url) {
                added.append(ImageStore.save(data: data))
            }
        }
        images = added
        addedImages = Set(added)
        discardResult()
    }

    /// 清掉并删除当前所有图片文件（它们都还没归属到任何错题）
    private func clearImages() {
        let toDelete = Set(images).union(addedImages)
        if !toDelete.isEmpty { ImageStore.delete(Array(toDelete)) }
        images = []
        addedImages = []
    }

    private func removeImage(_ name: String) {
        guard !busy else { return }
        images.removeAll { $0 == name }
        if addedImages.remove(name) != nil {
            ImageStore.delete([name])
        }
        discardResult()
    }

    private func discardResult() {
        result = nil
        errorText = nil
    }
}
