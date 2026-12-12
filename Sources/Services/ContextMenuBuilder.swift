import AppKit
import Foundation

struct OpenWithAppInfo: Equatable, Sendable {
    let url: URL
    let displayName: String
    let isDefault: Bool
}

enum ContextMenuActionID: Hashable, Sendable {
    // 打开与视图
    case open
    case openWithApp(URL)
    case openWithOther
    case openInNewTab
    case openInOtherPane
    case quickLook

    // 信息与定位
    case getInfo
    case revealInFinder
    case openInFinder
    case openTerminal
    case togglePin
    case unpinQuickAccess

    // 编辑与文件操作
    case cut
    case copy
    case paste
    case pasteIntoFolder
    case duplicate
    case compress
    case extract
    case rename
    case copyPath
    case copyName

    // 分享与删除
    case share
    case moveToTrash
    case deleteImmediately

    // 空白区域专属
    case newFolder
    case newTextFile
    case newMarkdownFile
    case sortByColumn(FileSortColumn)
    case sortDirection(ascending: Bool)
    case toggleHiddenFiles
    case refresh
}

indirect enum ContextMenuNode: Equatable, Sendable {
    case item(
        title: String,
        action: ContextMenuActionID,
        symbolName: String? = nil,
        appIconURL: URL? = nil,
        isEnabled: Bool = true,
        isChecked: Bool = false
    )
    case submenu(
        title: String,
        symbolName: String? = nil,
        items: [ContextMenuNode]
    )
    case separator
}

struct FileListItemsMenuContext: Sendable {
    let selectedItems: [FileItem]
    let currentDirectory: URL
    let hasPasteboardFiles: Bool
    let isPinned: Bool
    let openWithApps: [OpenWithAppInfo]
}

struct FileListEmptyMenuContext: Sendable {
    let currentDirectory: URL
    let hasPasteboardFiles: Bool
    let isPinned: Bool
    let sortDescriptor: FileSortDescriptor
    let showHiddenFiles: Bool
}

struct SidebarMenuContext: Sendable {
    enum Source: Equatable, Sendable {
        case quickAccess
        case directoryTree
    }

    let url: URL
    let displayName: String
    let source: Source
    let exists: Bool
    let isPinned: Bool
}

enum ContextMenuPlanner {
    /// 截断过长文件名用于菜单标题（如 `压缩“很长的文件…名.zip”`）
    static func menuDisplayName(_ name: String, maxLength: Int = 28) -> String {
        guard name.count > maxLength, maxLength >= 10 else { return name }
        let headCount = (maxLength - 1) / 2
        let tailCount = maxLength - 1 - headCount
        return "\(name.prefix(headCount))…\(name.suffix(tailCount))"
    }

    // MARK: - 主列表：文件 / 目录项右键

    static func buildItemsMenu(context: FileListItemsMenuContext) -> [ContextMenuNode] {
        let items = context.selectedItems
        guard !items.isEmpty else { return [] }

        let isSingle = items.count == 1
        let primary = items[0]
        let isSingleFolder = isSingle && primary.isFolderForSorting
        let isSingleRegularFile = isSingle && !primary.isFolderForSorting
        let allArchives = items.allSatisfy { ArchiveService.isSupportedArchive($0) }
        let canCompressAll = ArchiveService.canCompress(items.map(\.url))

        var nodes: [ContextMenuNode] = []

        // 1. 打开组
        nodes.append(.item(title: "打开", action: .open, symbolName: "arrow.up.forward.app"))

        if isSingleRegularFile {
            nodes.append(buildOpenWithSubmenu(apps: context.openWithApps))
        }

        if isSingleFolder {
            nodes.append(.item(title: "在新标签页中打开", action: .openInNewTab, symbolName: "plus.square.on.square"))
            nodes.append(.item(title: "在另一栏中打开", action: .openInOtherPane, symbolName: "rectangle.split.2x1"))
        }

        nodes.append(.item(title: "快速查看", action: .quickLook, symbolName: "eye"))

        // 2. 信息与定位组
        nodes.append(.separator)
        nodes.append(.item(title: "显示简介", action: .getInfo, symbolName: "info.circle"))
        nodes.append(.item(title: "在访达中显示", action: .revealInFinder, symbolName: "folder"))
        nodes.append(.item(title: "在此打开终端", action: .openTerminal, symbolName: "terminal"))

        if isSingleFolder {
            nodes.append(.item(
                title: context.isPinned ? "从快速访问移除" : "固定到快速访问",
                action: .togglePin,
                symbolName: context.isPinned ? "pin.slash" : "pin"
            ))
        }

        // 3. 编辑与文件操作组
        nodes.append(.separator)
        nodes.append(.item(title: "剪切", action: .cut, symbolName: "scissors"))
        nodes.append(.item(title: "复制", action: .copy, symbolName: "doc.on.doc"))

        if isSingleFolder && context.hasPasteboardFiles {
            nodes.append(.item(title: "粘贴到此文件夹", action: .pasteIntoFolder, symbolName: "doc.on.clipboard"))
        }

        nodes.append(.item(title: "制作副本", action: .duplicate, symbolName: "plus.square.on.square.dashed"))

        let compressTitle = isSingle
            ? "压缩“\(menuDisplayName(primary.name))”"
            : "压缩 \(items.count) 个项目"
        nodes.append(.item(
            title: compressTitle,
            action: .compress,
            symbolName: "archivebox",
            isEnabled: canCompressAll
        ))

        if allArchives {
            let extractTitle = isSingle
                ? "解压“\(menuDisplayName(primary.name))”"
                : "解压 \(items.count) 个项目"
            nodes.append(.item(title: extractTitle, action: .extract, symbolName: "arrow.up.bin"))
        }

        if isSingle {
            nodes.append(.item(title: "重命名", action: .rename, symbolName: "pencil"))
        }

        nodes.append(.item(title: "复制路径", action: .copyPath, symbolName: "link"))
        nodes.append(.item(title: "复制文件名", action: .copyName, symbolName: "textformat"))

        // 4. 分享与删除组
        nodes.append(.separator)
        nodes.append(.item(title: "共享…", action: .share, symbolName: "square.and.arrow.up"))
        nodes.append(.separator)
        nodes.append(.item(title: "移到废纸篓", action: .moveToTrash, symbolName: "trash"))
        nodes.append(.item(title: "立即删除…", action: .deleteImmediately, symbolName: "trash.slash"))

        return nodes
    }

    // MARK: - 主列表：空白区域右键

    static func buildEmptyAreaMenu(context: FileListEmptyMenuContext) -> [ContextMenuNode] {
        let sortSubmenuItems: [ContextMenuNode] = [
            .item(
                title: "按名称",
                action: .sortByColumn(.name),
                isChecked: context.sortDescriptor.column == .name
            ),
            .item(
                title: "按修改日期",
                action: .sortByColumn(.dateModified),
                isChecked: context.sortDescriptor.column == .dateModified
            ),
            .item(
                title: "按类型",
                action: .sortByColumn(.kind),
                isChecked: context.sortDescriptor.column == .kind
            ),
            .item(
                title: "按大小",
                action: .sortByColumn(.size),
                isChecked: context.sortDescriptor.column == .size
            ),
            .separator,
            .item(
                title: "升序",
                action: .sortDirection(ascending: true),
                isChecked: context.sortDescriptor.ascending
            ),
            .item(
                title: "降序",
                action: .sortDirection(ascending: false),
                isChecked: !context.sortDescriptor.ascending
            )
        ]

        return [
            // 1. 新建组
            .item(title: "新建文件夹", action: .newFolder, symbolName: "folder.badge.plus"),
            .item(title: "新建文本文档 (.txt)", action: .newTextFile, symbolName: "doc.badge.plus"),
            .item(title: "新建 Markdown (.md)", action: .newMarkdownFile, symbolName: "doc.richtext"),
            .separator,

            // 2. 粘贴与视图组
            .item(
                title: "粘贴",
                action: .paste,
                symbolName: "doc.on.clipboard",
                isEnabled: context.hasPasteboardFiles
            ),
            .submenu(title: "排序方式", symbolName: "arrow.up.arrow.down", items: sortSubmenuItems),
            .item(
                title: context.showHiddenFiles ? "隐藏隐藏文件" : "显示隐藏文件",
                action: .toggleHiddenFiles,
                symbolName: context.showHiddenFiles ? "eye.slash" : "eye",
                isChecked: context.showHiddenFiles
            ),
            .item(title: "刷新", action: .refresh, symbolName: "arrow.clockwise"),
            .separator,

            // 3. 当前目录信息与定位组
            .item(title: "显示当前文件夹简介", action: .getInfo, symbolName: "info.circle"),
            .item(title: "在访达中打开", action: .openInFinder, symbolName: "folder"),
            .item(title: "在此打开终端", action: .openTerminal, symbolName: "terminal"),
            .item(
                title: context.isPinned ? "从快速访问移除当前目录" : "将当前目录固定到快速访问",
                action: .togglePin,
                symbolName: context.isPinned ? "pin.slash" : "pin"
            ),
            .item(title: "复制当前目录路径", action: .copyPath, symbolName: "link")
        ]
    }

    // MARK: - 侧边栏：快速访问 / 目录树右键

    static func buildSidebarMenu(context: SidebarMenuContext) -> [ContextMenuNode] {
        let canCompress = context.exists && ArchiveService.canCompress([context.url])
        let compressTitle = "压缩“\(menuDisplayName(context.displayName))”"

        var nodes: [ContextMenuNode] = [
            // 1. 打开组
            .item(title: "打开", action: .open, symbolName: "arrow.up.forward.app", isEnabled: context.exists),
            .item(title: "在新标签页中打开", action: .openInNewTab, symbolName: "plus.square.on.square", isEnabled: context.exists),
            .item(title: "在另一栏中打开", action: .openInOtherPane, symbolName: "rectangle.split.2x1", isEnabled: context.exists),
            .separator,

            // 2. 信息与定位组
            .item(title: "显示简介", action: .getInfo, symbolName: "info.circle", isEnabled: context.exists),
            .item(title: "在访达中显示", action: .revealInFinder, symbolName: "folder", isEnabled: context.exists),
            .item(title: "在此打开终端", action: .openTerminal, symbolName: "terminal", isEnabled: context.exists),
            .item(title: "复制路径", action: .copyPath, symbolName: "link"),
            .separator,

            // 3. 归档操作
            .item(title: compressTitle, action: .compress, symbolName: "archivebox", isEnabled: canCompress),
            .separator
        ]

        // 4. 快速访问组
        switch context.source {
        case .quickAccess:
            nodes.append(.item(title: "从快速访问移除", action: .unpinQuickAccess, symbolName: "pin.slash"))
        case .directoryTree:
            nodes.append(.item(
                title: context.isPinned ? "从快速访问移除" : "固定到快速访问",
                action: .togglePin,
                symbolName: context.isPinned ? "pin.slash" : "pin",
                isEnabled: context.exists
            ))
        }

        return nodes
    }

    private static func buildOpenWithSubmenu(apps: [OpenWithAppInfo]) -> ContextMenuNode {
        var subItems: [ContextMenuNode] = []
        for app in apps {
            let title = app.isDefault ? "\(app.displayName)（默认）" : app.displayName
            subItems.append(.item(
                title: title,
                action: .openWithApp(app.url),
                appIconURL: app.url
            ))
        }
        if !subItems.isEmpty {
            subItems.append(.separator)
        }
        subItems.append(.item(title: "其他…", action: .openWithOther, symbolName: "ellipsis.circle"))
        return .submenu(title: "打开方式", symbolName: "app.badge.checkmark", items: subItems)
    }
}

@MainActor
final class ContextMenuActionBox: NSObject {
    let actionID: ContextMenuActionID
    let handler: (ContextMenuActionID) -> Void

    init(actionID: ContextMenuActionID, handler: @escaping (ContextMenuActionID) -> Void) {
        self.actionID = actionID
        self.handler = handler
    }

    @objc func invoke() {
        handler(actionID)
    }
}

@MainActor
enum ContextMenuRenderer {
    /// 将规划好的节点树填充至目标 NSMenu，返回需要由调用方强引用的 action box 列表（或直接通过 representedObject 生命周期托管）
    static func populate(
        menu: NSMenu,
        with nodes: [ContextMenuNode],
        handler: @escaping (ContextMenuActionID) -> Void
    ) {
        menu.autoenablesItems = false
        menu.removeAllItems()
        for node in nodes {
            menu.addItem(makeMenuItem(from: node, handler: handler))
        }
    }

    private static func makeMenuItem(
        from node: ContextMenuNode,
        handler: @escaping (ContextMenuActionID) -> Void
    ) -> NSMenuItem {
        switch node {
        case .separator:
            return .separator()

        case .item(let title, let actionID, let symbolName, let appIconURL, let isEnabled, let isChecked):
            let box = ContextMenuActionBox(actionID: actionID, handler: handler)
            let item = NSMenuItem(
                title: title,
                action: isEnabled ? #selector(ContextMenuActionBox.invoke) : nil,
                keyEquivalent: ""
            )
            item.target = isEnabled ? box : nil
            item.representedObject = box
            item.isEnabled = isEnabled
            item.state = isChecked ? .on : .off

            if let appIconURL {
                let icon = NSWorkspace.shared.icon(forFile: appIconURL.path)
                icon.size = NSSize(width: 16, height: 16)
                item.image = icon
            } else if let symbolName,
                      let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) {
                let config = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .regular)
                item.image = img.withSymbolConfiguration(config) ?? img
            }
            return item

        case .submenu(let title, let symbolName, let children):
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            if let symbolName,
               let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) {
                let config = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .regular)
                item.image = img.withSymbolConfiguration(config) ?? img
            }
            let submenu = NSMenu(title: title)
            populate(menu: submenu, with: children, handler: handler)
            item.submenu = submenu
            return item
        }
    }
}
