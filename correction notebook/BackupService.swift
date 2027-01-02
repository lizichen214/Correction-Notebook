import Foundation
import AppKit

/// 数据备份：把数据库 + 图片导出到容器外的位置。
/// 数据全部位于 App 容器内的 Application Support 下：
///   - default.store / default.store-wal / default.store-shm（SwiftData 数据库）
///   - CorrectionNotebook/（含 Images/ 图片目录）
enum BackupService {
    private static let bookmarkKey = "backup.bookmark"

    /// 容器内数据根目录（Application Support）
    static var dataDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
    }

    /// 需要备份的内容（相对 dataDirectory）
    static let backupItems = ["default.store", "default.store-wal", "default.store-shm", "CorrectionNotebook"]

    // MARK: - 手动导出（选目录，带时间戳子文件夹）

    static func exportToFolder() {
        let panel = NSOpenPanel()
        panel.title = "选择备份目标文件夹"
        panel.message = "会把数据库和图片复制为「错题本备份-日期」子文件夹"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "备份到这里"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            copy(to: url.appendingPathComponent("错题本备份-\(dateString())", isDirectory: true))
        }
    }

    // MARK: - 导入备份（覆盖当前数据，需重启生效）

    private static let pendingRestoreKey = "backup.pendingRestore"
    private static let stagingDirName = ".pending-restore"

    /// 选备份文件夹 → 校验 → 确认 → 暂存到 staging → 重启应用
    static func restoreFromFolder() {
        let panel = NSOpenPanel()
        panel.title = "选择备份文件夹"
        panel.message = "选择之前导出的「错题本备份-日期」文件夹"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = false
        panel.prompt = "导入此备份"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            guard isValidBackup(url) else {
                showAlert(title: "不是有效的备份", message: "该文件夹里没有找到数据库文件 default.store")
                return
            }
            let alert = NSAlert()
            alert.messageText = "导入将覆盖当前所有错题数据"
            alert.informativeText = "当前数据会被备份文件夹里的内容替换，导入后需重启 App 生效。建议先「导出备份」保存当前数据。确定继续？"
            alert.addButton(withTitle: "导入并重启")
            alert.addButton(withTitle: "取消")
            if alert.runModal() == .alertFirstButtonReturn {
                stageRestore(from: url)
                UserDefaults.standard.set(true, forKey: pendingRestoreKey)
                restartApp()
            }
        }
    }

    private static func isValidBackup(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.appendingPathComponent("default.store").path)
    }

    /// 把备份文件暂存到容器内的 staging 目录（不直接覆盖运行中的数据库）
    private static func stageRestore(from src: URL) {
        let staging = dataDirectory.appendingPathComponent(stagingDirName, isDirectory: true)
        try? FileManager.default.removeItem(at: staging)
        try? FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        for item in backupItems {
            let s = src.appendingPathComponent(item)
            let d = staging.appendingPathComponent(item)
            guard FileManager.default.fileExists(atPath: s.path) else { continue }
            try? FileManager.default.copyItem(at: s, to: d)
        }
    }

    /// App 启动建库前调用：若存在待恢复的备份，先覆盖到正式位置
    static func applyPendingRestoreIfNeeded() {
        guard UserDefaults.standard.bool(forKey: pendingRestoreKey) else { return }
        let staging = dataDirectory.appendingPathComponent(stagingDirName, isDirectory: true)
        if FileManager.default.fileExists(atPath: staging.path) {
            for item in backupItems {
                let s = staging.appendingPathComponent(item)
                let d = dataDirectory.appendingPathComponent(item)
                guard FileManager.default.fileExists(atPath: s.path) else { continue }
                try? FileManager.default.removeItem(at: d)
                try? FileManager.default.copyItem(at: s, to: d)
            }
            try? FileManager.default.removeItem(at: staging)
        }
        UserDefaults.standard.set(false, forKey: pendingRestoreKey)
    }

    private static func restartApp() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        task.arguments = ["-n", Bundle.main.bundlePath]
        try? task.run()
        NSApp.terminate(nil)
    }

    private static func showAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    // MARK: - 自动备份（用户选一次目录，之后每次退出自动镜像）

    static var hasAutoBackup: Bool {
        UserDefaults.standard.data(forKey: bookmarkKey) != nil
    }

    static func chooseAutoBackupLocation() {
        let panel = NSOpenPanel()
        panel.title = "选择自动备份目录"
        panel.message = "设置后，每次退出 App 会自动把最新数据镜像到这里"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "设为自动备份目录"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            saveBookmark(for: url)
        }
    }

    /// 退出前自动备份到已设目录（未设置则跳过）
    static func autoBackup() {
        guard let url = resolveBookmark() else { return }
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        copy(to: url.appendingPathComponent("错题本自动备份", isDirectory: true))
    }

    // MARK: - 复制实现

    private static func copy(to dest: URL) {
        try? FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
        let src = dataDirectory
        for item in backupItems {
            let s = src.appendingPathComponent(item)
            let d = dest.appendingPathComponent(item)
            guard FileManager.default.fileExists(atPath: s.path) else { continue }
            try? FileManager.default.removeItem(at: d)
            try? FileManager.default.copyItem(at: s, to: d)
        }
    }

    // MARK: - security-scoped bookmark

    private static func saveBookmark(for url: URL) {
        guard let data = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) else { return }
        UserDefaults.standard.set(data, forKey: bookmarkKey)
    }

    private static func resolveBookmark() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        return url
    }

    private static func dateString() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: .now)
    }
}
