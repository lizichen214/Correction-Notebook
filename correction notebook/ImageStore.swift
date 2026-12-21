import Foundation
import AppKit

/// 图片落盘管理：存到 App 容器的 Application Support 下，数据库只记文件名。
enum ImageStore {
    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent("CorrectionNotebook/Images", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// 写入 JPEG 数据，返回文件名。
    @discardableResult
    static func save(data: Data) -> String {
        let name = UUID().uuidString + ".jpg"
        try? data.write(to: directory.appendingPathComponent(name), options: .atomic)
        return name
    }

    static func loadImage(named name: String) -> NSImage? {
        let url = directory.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return NSImage(contentsOf: url)
    }

    static func delete(_ names: [String]) {
        for name in names {
            let url = directory.appendingPathComponent(name)
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// 读取图片并压缩为 JPEG，缩小体积。
    static func jpegData(from url: URL) -> Data? {
        guard let image = NSImage(contentsOf: url),
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.82])
    }
}
