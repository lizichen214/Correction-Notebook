import SwiftUI
import SwiftData
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillTerminate(_ notification: Notification) {
        BackupService.autoBackup()
    }
}

@main
struct CorrectionNotebookApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let container: ModelContainer

    init() {
        BackupService.applyPendingRestoreIfNeeded()
        do {
            container = try ModelContainer(for: Mistake.self,
                                           Folder.self,
                                           Workbook.self,
                                           WorkbookChapter.self,
                                           Paper.self)
        } catch {
            fatalError("无法初始化数据存储：\(error)")
        }
        // 清理没有任何题目引用的孤儿图片（点 ✗ 移除的新图漏删 / 异常退出留下的文件）
        if let mistakes = try? container.mainContext.fetch(FetchDescriptor<Mistake>()) {
            let referenced = Set(mistakes.flatMap(\.imageFileNames))
            let removed = ImageStore.deleteOrphans(keeping: referenced)
            if removed > 0 { print("已清理 \(removed) 张无题目的图片") }
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .modelContainer(container)
        .defaultSize(width: 1180, height: 740)
        .windowResizability(.contentMinSize)
    }
}
