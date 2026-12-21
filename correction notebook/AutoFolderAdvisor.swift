import Foundation

/// 一条「同来源」的扫描结果。
/// 扫描口径：同一学科下、同一个来源说明（`sourceXXX`）出现 ≥ `threshold` 道题。
/// 不管这些题有没有归档都会扫出来，只是状态不同：
/// - `ready`   还没归档的题够阈值，可以建夹
/// - `partial` 只有 1 道游离、其余已在别的夹里，不建夹，仅提示
/// - `archived` 全部已归档（或已有同名夹），无需再动
struct AutoFolderSuggestion: Identifiable, Hashable {
    enum State: String {
        case ready
        case partial
        case archived
    }

    let subject: String          // 学科
    let source: String           // 来源的原始写法（展示用）
    let name: String             // 夹名：「学科·来源」
    let key: String              // 归一化 key（学科|来源），忽略记录用
    let mistakeIDs: [UUID]       // 尚未归档、会被归入的题
    let totalCount: Int          // 该来源的题总数
    let archivedCount: Int       // 已经在别的夹里的题数
    let archiveNames: [String]   // 已归入的夹名（去重）
    let existsSameNameFolder: Bool
    let state: State
    let ignored: Bool

    var count: Int { mistakeIDs.count }
    var id: String { key }
}

enum AutoFolderAdvisor {
    /// 触发阈值：同一来源出现这么多道题才扫出来
    static let threshold = 2
    /// 夹名里来源最多保留的字数，超出用省略号（避免侧边栏被长句子撑爆）
    static let maxSourceLength = 24

    // MARK: - 扫描

    /// 全库扫描（含已归档、含忽略过的，由调用方按 `state` / `ignored` 决定怎么展示）
    static func suggestions(for mistakes: [Mistake], folders: [Folder]) -> [AutoFolderSuggestion] {
        let existingNames = Set(folders.map(\.name))
        let folderNames = Dictionary(uniqueKeysWithValues: folders.map { ($0.id, $0.name) })
        let ignored = ignoredKeys

        // 按「学科 + 归一化来源」分桶（先不筛，保证一条不漏）
        var groups: [String: (subject: String, source: String, items: [Mistake])] = [:]
        for m in mistakes {
            let raw = m.sourceXXX.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.isEmpty else { continue }
            let norm = normalize(raw)
            guard !norm.isEmpty else { continue }

            let subject = m.subject.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = "\(subject)|\(norm)"

            if var g = groups[key] {
                g.items.append(m)
                groups[key] = g
            } else {
                groups[key] = (subject, raw, [m])
            }
        }

        var result: [AutoFolderSuggestion] = []
        for (key, g) in groups {
            guard g.items.count >= threshold else { continue }

            let free = g.items.filter { $0.folderID == nil }
            let archived = g.items.filter { $0.folderID != nil }
            let archivedNames = Array(Set(archived.compactMap { m in
                m.folderID.flatMap { folderNames[$0] }
            })).sorted()

            let name = "\(g.subject)·\(shorten(g.source))"
            let sameName = existingNames.contains(name)

            let state: AutoFolderSuggestion.State
            if sameName || free.isEmpty {
                // 已有同名夹，或者全部题都已经在别的夹里 → 不用再动
                state = .archived
            } else if free.count >= threshold {
                state = .ready
            } else {
                state = .partial
            }

            result.append(AutoFolderSuggestion(
                subject: g.subject,
                source: g.source,
                name: name,
                key: key,
                mistakeIDs: free.map(\.id),
                totalCount: g.items.count,
                archivedCount: archived.count,
                archiveNames: archivedNames,
                existsSameNameFolder: sameName,
                state: state,
                ignored: ignored.contains(key)
            ))
        }

        // 同名（来源被截断后撞车）只留题多的那条
        var seenNames = Set<String>()
        result = result
            .sorted { $0.totalCount > $1.totalCount }
            .filter { seenNames.insert($0.name).inserted }
            .sorted(by: ordering)
        return result
    }

    /// 排序：待处理 → 部分归档 → 已归档；同类按题数、学科、名称
    private static func ordering(_ a: AutoFolderSuggestion, _ b: AutoFolderSuggestion) -> Bool {
        func rank(_ s: AutoFolderSuggestion.State) -> Int {
            switch s {
            case .ready: return 0
            case .partial: return 1
            case .archived: return 2
            }
        }
        if a.ignored != b.ignored { return !a.ignored }
        if a.state != b.state { return rank(a.state) < rank(b.state) }
        if a.totalCount != b.totalCount { return a.totalCount > b.totalCount }
        if a.subject != b.subject { return a.subject < b.subject }
        return a.name < b.name
    }

    // MARK: - 文本归一化

    /// 全角/半角统一、大小写不敏感、**去掉所有空白**。
    /// 「期中  卷（一）」「期中 卷（一）」「期中卷（一）」都会被视作同一个来源。
    static func normalize(_ raw: String) -> String {
        let folded = raw.folding(options: [.widthInsensitive, .caseInsensitive],
                                 locale: Locale(identifier: "zh_CN"))
        return folded.filter { !$0.isWhitespace }
    }

    static func shorten(_ s: String) -> String {
        s.count <= maxSourceLength ? s : String(s.prefix(maxSourceLength)) + "…"
    }

    // MARK: - 忽略记录（UserDefaults）

    private static let ignoredDefaultsKey = "autoFolder.ignoredKeys"

    static var ignoredKeys: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: ignoredDefaultsKey) ?? [])
    }

    static var ignoredCount: Int { ignoredKeys.count }

    static func ignore(_ keys: [String]) {
        guard !keys.isEmpty else { return }
        var all = ignoredKeys
        all.formUnion(keys)
        UserDefaults.standard.set(Array(all).sorted(), forKey: ignoredDefaultsKey)
    }

    static func restore(_ keys: [String]) {
        guard !keys.isEmpty else { return }
        var all = ignoredKeys
        all.subtract(keys)
        if all.isEmpty {
            UserDefaults.standard.removeObject(forKey: ignoredDefaultsKey)
        } else {
            UserDefaults.standard.set(Array(all).sorted(), forKey: ignoredDefaultsKey)
        }
    }

    static func restoreIgnored() {
        UserDefaults.standard.removeObject(forKey: ignoredDefaultsKey)
    }
}

extension Notification.Name {
    /// 错题保存完成（新建或编辑），用于触发自动归档检测
    static let mistakeDidSave = Notification.Name("MistakeDidSave")
}
