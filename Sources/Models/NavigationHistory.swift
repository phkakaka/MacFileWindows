import Foundation

struct NavigationHistory: Equatable, Sendable {
    private(set) var entries: [URL]
    private(set) var currentIndex: Int

    init(initialURL: URL) {
        let normalized = initialURL.standardizedFileURL
        self.entries = [normalized]
        self.currentIndex = 0
    }

    var currentURL: URL {
        entries[currentIndex]
    }

    var canGoBack: Bool {
        currentIndex > 0
    }

    var canGoForward: Bool {
        currentIndex < entries.count - 1
    }

    mutating func push(_ url: URL) {
        let normalized = url.standardizedFileURL
        if normalized == currentURL {
            return
        }
        if currentIndex < entries.count - 1 {
            entries.removeSubrange((currentIndex + 1)..<entries.count)
        }
        entries.append(normalized)
        currentIndex = entries.count - 1
    }

    @discardableResult
    mutating func goBack() -> URL? {
        guard canGoBack else { return nil }
        currentIndex -= 1
        return currentURL
    }

    @discardableResult
    mutating func goForward() -> URL? {
        guard canGoForward else { return nil }
        currentIndex += 1
        return currentURL
    }
}
