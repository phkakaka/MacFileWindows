import AppKit

enum ClipboardOperation: Equatable, Sendable {
    case none
    case copy
    case cut
}

@MainActor
final class ClipboardManager {
    static let shared = ClipboardManager()
    static let didChangeNotification = Notification.Name("MacFileWindows.ClipboardDidChange")

    private(set) var operation: ClipboardOperation = .none
    private(set) var cutURLs: Set<URL> = []
    private var lastPasteboardChangeCount: Int = -1

    func copy(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let normalized = urls.map(\.standardizedFileURL)
        writeToSystemPasteboard(normalized)
        operation = .copy
        cutURLs = []
        notify()
    }

    func cut(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let normalized = urls.map(\.standardizedFileURL)
        // 同时写入系统剪贴板，在外部应用粘贴时自动退化为复制
        writeToSystemPasteboard(normalized)
        operation = .cut
        cutURLs = Set(normalized)
        notify()
    }

    func clearCutStateIfNeeded() {
        if operation == .cut || !cutURLs.isEmpty {
            operation = .none
            cutURLs = []
            notify()
        }
    }

    func isCut(_ url: URL) -> Bool {
        syncWithSystemPasteboard()
        return operation == .cut && cutURLs.contains(url.standardizedFileURL)
    }

    /// 读取当前可粘贴的文件列表及操作类型（支持从 Finder 复制后粘贴到 MacFileWindows）
    func currentPastePayload() -> (urls: [URL], isCut: Bool) {
        syncWithSystemPasteboard()
        let pb = NSPasteboard.general
        let readOptions: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        let pbURLs = (pb.readObjects(forClasses: [NSURL.self], options: readOptions) as? [URL])?
            .map(\.standardizedFileURL) ?? []
        if pbURLs.isEmpty {
            return ([], false)
        }
        let isCutActive = (operation == .cut) && !cutURLs.isEmpty && Set(pbURLs) == cutURLs
        return (pbURLs, isCutActive)
    }

    var statusSummary: String? {
        let payload = currentPastePayload()
        guard !payload.urls.isEmpty else { return nil }
        return payload.isCut
            ? "待剪切 \(payload.urls.count) 项"
            : "已复制 \(payload.urls.count) 项"
    }

    private func writeToSystemPasteboard(_ urls: [URL]) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects(urls as [NSURL])
        lastPasteboardChangeCount = pb.changeCount
    }

    private func syncWithSystemPasteboard() {
        let currentCount = NSPasteboard.general.changeCount
        if lastPasteboardChangeCount != -1 && currentCount != lastPasteboardChangeCount {
            // 外部应用修改了系统剪贴板，自动清除内部剪切态
            operation = .none
            cutURLs = []
            lastPasteboardChangeCount = currentCount
        }
    }

    private func notify() {
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }
}
