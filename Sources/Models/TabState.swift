import Foundation

enum PaneSide: Equatable, Sendable {
    case primary
    case secondary
}

struct PaneState: Sendable {
    var history: NavigationHistory
    var sortDescriptor: FileSortDescriptor
    var items: [FileItem]
    var selectedURLs: Set<URL>
    var pendingHighlightURL: URL?

    init(initialURL: URL, sortDescriptor: FileSortDescriptor = .default) {
        self.history = NavigationHistory(initialURL: initialURL)
        self.sortDescriptor = sortDescriptor
        self.items = []
        self.selectedURLs = []
        self.pendingHighlightURL = nil
    }

    var currentURL: URL {
        history.currentURL
    }

    var displayTitle: String {
        let path = currentURL.path
        if path == "/" {
            return "Macintosh HD"
        }
        let name = currentURL.lastPathComponent
        return name.isEmpty ? path : name
    }
}

struct TabState: Identifiable, Sendable {
    let id: UUID
    var primaryPane: PaneState
    var secondaryPane: PaneState?
    var isDualPane: Bool
    var activeSide: PaneSide

    init(id: UUID = UUID(), initialURL: URL) {
        self.id = id
        self.primaryPane = PaneState(initialURL: initialURL)
        self.secondaryPane = nil
        self.isDualPane = false
        self.activeSide = .primary
    }

    var activePane: PaneState {
        get {
            if isDualPane, activeSide == .secondary, let secondary = secondaryPane {
                return secondary
            }
            return primaryPane
        }
        set {
            if isDualPane, activeSide == .secondary {
                secondaryPane = newValue
            } else {
                primaryPane = newValue
            }
        }
    }

    var title: String {
        if isDualPane, let secondary = secondaryPane {
            return "\(primaryPane.displayTitle) | \(secondary.displayTitle)"
        }
        return primaryPane.displayTitle
    }
}
