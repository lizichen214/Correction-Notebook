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
                                           WorkbookChapter.self)
        } catch {
            fatalError("无法初始化数据存储：\(error)")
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
