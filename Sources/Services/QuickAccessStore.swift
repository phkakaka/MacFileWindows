import Foundation

struct PinnedFolder: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    var path: String
    var customName: String?

    init(id: UUID = UUID(), url: URL, customName: String? = nil) {
        self.id = id
        self.path = url.standardizedFileURL.path
        self.customName = customName
    }

    var url: URL {
        URL(fileURLWithPath: path).standardizedFileURL
    }

    var displayName: String {
        if let customName, !customName.isEmpty {
            return customName
        }
        if path == "/" { return "Macintosh HD" }
        let name = url.lastPathComponent
        return name.isEmpty ? path : name
    }

    var exists: Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
    }
}

@MainActor
final class QuickAccessStore {
    static let shared = QuickAccessStore()
    static let didChangeNotification = Notification.Name("MacFileWindows.QuickAccessDidChange")

    private let storageURL: URL
    private(set) var items: [PinnedFolder] = []

    init(storageURL: URL? = nil) {
        if let storageURL {
            self.storageURL = storageURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
            self.storageURL = appSupport
                .appendingPathComponent("MacFileWindows", isDirectory: true)
                .appendingPathComponent("quick-access.json")
        }
        load()
    }

    func isPinned(_ url: URL) -> Bool {
        let target = url.standardizedFileURL.path
        return items.contains { $0.path == target }
    }

    @discardableResult
    func togglePin(_ url: URL) -> Bool {
        if isPinned(url) {
            unpin(url)
            return false
        } else {
            pin(url)
            return true
        }
    }

    func pin(_ url: URL, customName: String? = nil) {
        let normalized = url.standardizedFileURL
        guard !isPinned(normalized) else { return }
        items.append(PinnedFolder(url: normalized, customName: customName))
        saveAndNotify()
    }

    func unpin(_ url: URL) {
        let target = url.standardizedFileURL.path
        items.removeAll { $0.path == target }
        saveAndNotify()
    }

    func unpin(id: UUID) {
        items.removeAll { $0.id == id }
        saveAndNotify()
    }

    func move(from sourceIndex: Int, to destinationIndex: Int) {
        guard sourceIndex != destinationIndex,
              sourceIndex >= 0, sourceIndex < items.count else { return }
        let item = items.remove(at: sourceIndex)
        let clamped = max(0, min(destinationIndex, items.count))
        items.insert(item, at: clamped)
        saveAndNotify()
    }

    private func load() {
        if FileManager.default.fileExists(atPath: storageURL.path),
           let data = try? Data(contentsOf: storageURL),
           let decoded = try? JSONDecoder().decode([PinnedFolder].self, from: data) {
            self.items = decoded
            return
        }

        // 首次启动使用常用目录作为默认快速访问
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        let defaults: [(URL, String?)] = [
            (home, "主目录"),
            (home.appendingPathComponent("Desktop"), "桌面"),
            (home.appendingPathComponent("Documents"), "文稿"),
            (home.appendingPathComponent("Downloads"), "下载"),
            (URL(fileURLWithPath: "/Applications"), "应用程序")
        ]
        self.items = defaults
            .filter { FileManager.default.fileExists(atPath: $0.0.path) }
            .map { PinnedFolder(url: $0.0, customName: $0.1) }
        save()
    }

    private func save() {
        let dir = storageURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: storageURL, options: .atomic)
        }
    }

    private func saveAndNotify() {
        save()
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }
}
