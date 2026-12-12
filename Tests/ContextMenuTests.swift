import AppKit
import XCTest
@testable import MacFileWindows

final class ContextMenuTests: XCTestCase {
    private func makeFileItem(
        name: String,
        isDirectory: Bool = false,
        isPackage: Bool = false
    ) -> FileItem {
        FileItem(
            url: URL(fileURLWithPath: "/tmp/workspace/\(name)"),
            name: name,
            isDirectory: isDirectory,
            isHidden: name.hasPrefix("."),
            isPackage: isPackage,
            isSymbolicLink: false,
            size: isDirectory ? nil : 1024,
            dateModified: Date(timeIntervalSince1970: 1_700_000_000),
            kindDescription: isDirectory ? "文件夹" : "文稿"
        )
    }

    private func actions(in nodes: [ContextMenuNode]) -> [ContextMenuActionID] {
        nodes.compactMap { node in
            if case .item(_, let action, _, _, _, _) = node {
                return action
            }
            return nil
        }
    }

    private func titles(in nodes: [ContextMenuNode]) -> [String] {
        nodes.compactMap { node in
            switch node {
            case .item(let title, _, _, _, _, _):
                return title
            case .submenu(let title, _, _):
                return title
            case .separator:
                return nil
            }
        }
    }

    // MARK: - 单选目录

    func testSingleFolderMenuIncludesCompressOpenInOtherPaneAndPasteIntoFolder() {
        let folder = makeFileItem(name: "设计文档", isDirectory: true)
        let context = FileListItemsMenuContext(
            selectedItems: [folder],
            currentDirectory: URL(fileURLWithPath: "/tmp/workspace"),
            hasPasteboardFiles: true,
            isPinned: false,
            openWithApps: []
        )

        let nodes = ContextMenuPlanner.buildItemsMenu(context: context)
        let actionList = actions(in: nodes)
        let titleList = titles(in: nodes)

        // 打开组：包含新标签页、另一栏、快速查看，不含打开方式
        XCTAssertTrue(actionList.contains(.open))
        XCTAssertTrue(actionList.contains(.openInNewTab))
        XCTAssertTrue(actionList.contains(.openInOtherPane))
        XCTAssertTrue(actionList.contains(.quickLook))
        XCTAssertFalse(titleList.contains("打开方式"))

        // 信息与定位组
        XCTAssertTrue(actionList.contains(.getInfo))
        XCTAssertTrue(actionList.contains(.revealInFinder))
        XCTAssertTrue(actionList.contains(.openTerminal))
        XCTAssertTrue(titleList.contains("固定到快速访问"))

        // 编辑与压缩组
        XCTAssertTrue(actionList.contains(.pasteIntoFolder))
        XCTAssertTrue(actionList.contains(.duplicate))
        XCTAssertTrue(actionList.contains(.compress))
        XCTAssertTrue(titleList.contains("压缩“设计文档”"))
        XCTAssertFalse(actionList.contains(.extract))
        XCTAssertTrue(actionList.contains(.rename))
        XCTAssertTrue(actionList.contains(.copyPath))
        XCTAssertTrue(actionList.contains(.copyName))

        // 分享与删除组
        XCTAssertTrue(actionList.contains(.share))
        XCTAssertTrue(actionList.contains(.moveToTrash))
        XCTAssertTrue(actionList.contains(.deleteImmediately))
    }

    func testSingleFolderHidesPasteIntoFolderWhenClipboardEmptyAndShowsUnpinWhenPinned() {
        let folder = makeFileItem(name: "工作区", isDirectory: true)
        let context = FileListItemsMenuContext(
            selectedItems: [folder],
            currentDirectory: URL(fileURLWithPath: "/tmp/workspace"),
            hasPasteboardFiles: false,
            isPinned: true,
            openWithApps: []
        )

        let nodes = ContextMenuPlanner.buildItemsMenu(context: context)
        XCTAssertFalse(actions(in: nodes).contains(.pasteIntoFolder))
        XCTAssertTrue(titles(in: nodes).contains("从快速访问移除"))
    }

    // MARK: - 单选普通文件与打开方式子菜单

    func testSingleRegularFileShowsOpenWithSubmenuWithDefaultApp() {
        let file = makeFileItem(name: "notes.md", isDirectory: false)
        let textEditURL = URL(fileURLWithPath: "/System/Applications/TextEdit.app")
        let vsCodeURL = URL(fileURLWithPath: "/Applications/Visual Studio Code.app")
        let context = FileListItemsMenuContext(
            selectedItems: [file],
            currentDirectory: URL(fileURLWithPath: "/tmp/workspace"),
            hasPasteboardFiles: true,
            isPinned: false,
            openWithApps: [
                OpenWithAppInfo(url: vsCodeURL, displayName: "Visual Studio Code", isDefault: true),
                OpenWithAppInfo(url: textEditURL, displayName: "文本编辑", isDefault: false)
            ]
        )

        let nodes = ContextMenuPlanner.buildItemsMenu(context: context)
        let actionList = actions(in: nodes)

        XCTAssertFalse(actionList.contains(.openInNewTab))
        XCTAssertFalse(actionList.contains(.openInOtherPane))
        XCTAssertFalse(actionList.contains(.togglePin))
        XCTAssertFalse(actionList.contains(.pasteIntoFolder))
        XCTAssertFalse(actionList.contains(.extract))
        XCTAssertTrue(titles(in: nodes).contains("压缩“notes.md”"))

        // 验证打开方式子菜单
        guard let openWithNode = nodes.first(where: {
            if case .submenu(let title, _, _) = $0 { return title == "打开方式" }
            return false
        }), case .submenu(_, _, let subItems) = openWithNode else {
            return XCTFail("单选普通文件应显示「打开方式」子菜单")
        }

        let subTitles = titles(in: subItems)
        XCTAssertEqual(subTitles, ["Visual Studio Code（默认）", "文本编辑", "其他…"])
        XCTAssertTrue(actions(in: subItems).contains(.openWithApp(vsCodeURL)))
        XCTAssertTrue(actions(in: subItems).contains(.openWithApp(textEditURL)))
        XCTAssertTrue(actions(in: subItems).contains(.openWithOther))
    }

    // MARK: - 单选压缩包

    func testSingleArchiveFileShowsExtractMenuItem() {
        let zipFile = makeFileItem(name: "release.zip", isDirectory: false)
        let context = FileListItemsMenuContext(
            selectedItems: [zipFile],
            currentDirectory: URL(fileURLWithPath: "/tmp/workspace"),
            hasPasteboardFiles: false,
            isPinned: false,
            openWithApps: []
        )

        let nodes = ContextMenuPlanner.buildItemsMenu(context: context)
        XCTAssertTrue(actions(in: nodes).contains(.extract))
        XCTAssertTrue(titles(in: nodes).contains("解压“release.zip”"))
        XCTAssertTrue(titles(in: nodes).contains("压缩“release.zip”"))
    }

    // MARK: - 多选菜单

    func testMultiSelectionMenuAdaptsTitlesAndHidesSingleOnlyItems() {
        let item1 = makeFileItem(name: "a.txt")
        let item2 = makeFileItem(name: "文件夹", isDirectory: true)
        let context = FileListItemsMenuContext(
            selectedItems: [item1, item2],
            currentDirectory: URL(fileURLWithPath: "/tmp/workspace"),
            hasPasteboardFiles: true,
            isPinned: false,
            openWithApps: []
        )

        let nodes = ContextMenuPlanner.buildItemsMenu(context: context)
        let actionList = actions(in: nodes)
        let titleList = titles(in: nodes)

        XCTAssertTrue(titleList.contains("压缩 2 个项目"))
        XCTAssertFalse(titleList.contains("打开方式"))
        XCTAssertFalse(actionList.contains(.rename))
        XCTAssertFalse(actionList.contains(.openInNewTab))
        XCTAssertFalse(actionList.contains(.openInOtherPane))
        XCTAssertFalse(actionList.contains(.pasteIntoFolder))
        XCTAssertFalse(actionList.contains(.extract))
        XCTAssertTrue(actionList.contains(.duplicate))
        XCTAssertTrue(actionList.contains(.getInfo))
        XCTAssertTrue(actionList.contains(.share))
        XCTAssertTrue(actionList.contains(.deleteImmediately))
    }

    func testMultiSelectionAllArchivesShowsBatchExtract() {
        let z1 = makeFileItem(name: "a.zip")
        let z2 = makeFileItem(name: "b.tar.gz")
        let context = FileListItemsMenuContext(
            selectedItems: [z1, z2],
            currentDirectory: URL(fileURLWithPath: "/tmp/workspace"),
            hasPasteboardFiles: false,
            isPinned: false,
            openWithApps: []
        )

        let nodes = ContextMenuPlanner.buildItemsMenu(context: context)
        XCTAssertTrue(actions(in: nodes).contains(.extract))
        XCTAssertTrue(titles(in: nodes).contains("解压 2 个项目"))
    }

    // MARK: - 空白区域菜单

    func testEmptyAreaMenuHasSortSubmenuHiddenToggleAndPasteState() {
        let context = FileListEmptyMenuContext(
            currentDirectory: URL(fileURLWithPath: "/tmp/workspace"),
            hasPasteboardFiles: false,
            isPinned: false,
            sortDescriptor: FileSortDescriptor(column: .dateModified, ascending: false),
            showHiddenFiles: true
        )

        let nodes = ContextMenuPlanner.buildEmptyAreaMenu(context: context)
        let actionList = actions(in: nodes)

        XCTAssertTrue(actionList.contains(.newFolder))
        XCTAssertTrue(actionList.contains(.newTextFile))
        XCTAssertTrue(actionList.contains(.newMarkdownFile))
        XCTAssertTrue(actionList.contains(.toggleHiddenFiles))
        XCTAssertTrue(actionList.contains(.refresh))
        XCTAssertTrue(actionList.contains(.getInfo))
        XCTAssertTrue(actionList.contains(.openInFinder))
        XCTAssertTrue(actionList.contains(.openTerminal))

        // 剪贴板为空时「粘贴」应禁用
        if case .item(_, .paste, _, _, let enabled, _) = nodes.first(where: {
            if case .item(_, .paste, _, _, _, _) = $0 { return true }
            return false
        }) {
            XCTAssertFalse(enabled)
        } else {
            XCTFail("空白区域菜单应包含粘贴项")
        }

        // 验证排序方式子菜单勾选状态
        guard let sortNode = nodes.first(where: {
            if case .submenu(let title, _, _) = $0 { return title == "排序方式" }
            return false
        }), case .submenu(_, _, let sortItems) = sortNode else {
            return XCTFail("空白区域菜单应包含「排序方式」子菜单")
        }

        let checkedActions = sortItems.compactMap { node -> ContextMenuActionID? in
            if case .item(_, let act, _, _, _, let checked) = node, checked {
                return act
            }
            return nil
        }
        XCTAssertEqual(Set(checkedActions), Set([.sortByColumn(.dateModified), .sortDirection(ascending: false)]))
    }

    // MARK: - 侧边栏菜单（快速访问 & 目录树）

    func testSidebarDirectoryTreeAndQuickAccessMenus() {
        let projectDir = URL(fileURLWithPath: "/Users/tester/Projects")
        let treeContext = SidebarMenuContext(
            url: projectDir,
            displayName: "Projects",
            source: .directoryTree,
            exists: true,
            isPinned: false
        )
        let treeNodes = ContextMenuPlanner.buildSidebarMenu(context: treeContext)
        XCTAssertTrue(actions(in: treeNodes).contains(.openInNewTab))
        XCTAssertTrue(actions(in: treeNodes).contains(.openInOtherPane))
        XCTAssertTrue(actions(in: treeNodes).contains(.getInfo))
        XCTAssertTrue(actions(in: treeNodes).contains(.revealInFinder))
        XCTAssertTrue(actions(in: treeNodes).contains(.openTerminal))
        XCTAssertTrue(actions(in: treeNodes).contains(.copyPath))
        XCTAssertTrue(actions(in: treeNodes).contains(.compress))
        XCTAssertTrue(titles(in: treeNodes).contains("固定到快速访问"))

        // 根目录 "/" 应禁用压缩选项，防止误压缩整个磁盘
        let rootContext = SidebarMenuContext(
            url: URL(fileURLWithPath: "/"),
            displayName: "Macintosh HD",
            source: .directoryTree,
            exists: true,
            isPinned: false
        )
        let rootNodes = ContextMenuPlanner.buildSidebarMenu(context: rootContext)
        if case .item(_, .compress, _, _, let enabled, _) = rootNodes.first(where: {
            if case .item(_, .compress, _, _, _, _) = $0 { return true }
            return false
        }) {
            XCTAssertFalse(enabled, "根目录 / 不应允许压缩")
        } else {
            XCTFail("侧边栏菜单应包含压缩项")
        }

        // 快速访问中失效目录：允许移除与复制路径，禁用打开与压缩
        let brokenQuickContext = SidebarMenuContext(
            url: URL(fileURLWithPath: "/Users/tester/Missing"),
            displayName: "Missing",
            source: .quickAccess,
            exists: false,
            isPinned: true
        )
        let brokenNodes = ContextMenuPlanner.buildSidebarMenu(context: brokenQuickContext)
        for node in brokenNodes {
            if case .item(_, let action, _, _, let enabled, _) = node {
                if action == .unpinQuickAccess || action == .copyPath {
                    XCTAssertTrue(enabled)
                } else {
                    XCTAssertFalse(enabled)
                }
            }
        }
    }

    // MARK: - NSMenu 渲染与动作分发

    @MainActor
    func testContextMenuRendererPopulatesNSMenuAndDispatchesAction() {
        let menu = NSMenu()
        var triggered: ContextMenuActionID?
        let nodes: [ContextMenuNode] = [
            .item(title: "压缩“Demo”", action: .compress, symbolName: "archivebox"),
            .separator,
            .item(title: "粘贴", action: .paste, isEnabled: false)
        ]

        ContextMenuRenderer.populate(menu: menu, with: nodes) { action in
            triggered = action
        }

        XCTAssertEqual(menu.items.count, 3)
        XCTAssertEqual(menu.items[0].title, "压缩“Demo”")
        XCTAssertTrue(menu.items[0].isEnabled)
        XCTAssertTrue(menu.items[1].isSeparatorItem)
        XCTAssertFalse(menu.items[2].isEnabled)

        if let box = menu.items[0].representedObject as? ContextMenuActionBox {
            box.invoke()
        }
        XCTAssertEqual(triggered, .compress)
    }

    @MainActor
    func testLongFilenameTruncationAndPosixFormatting() {
        let longName = "这是一个非常非常非常非常长的文件名用来验证菜单标题截断逻辑.tar.gz"
        let truncated = ContextMenuPlanner.menuDisplayName(longName, maxLength: 20)
        XCTAssertLessThanOrEqual(truncated.count, 20)
        XCTAssertTrue(truncated.contains("…"))

        XCTAssertEqual(ItemInfoPanelController.formatPosixPermissions(0o755), "rwxr-xr-x (755)")
        XCTAssertEqual(ItemInfoPanelController.formatPosixPermissions(0o644), "rw-r--r-- (644)")
    }
}
