import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var windowControllers: [MainWindowController] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        setupMainMenu()
        // 单元测试宿主模式下不自动弹出主窗口，避免触发系统目录访问弹窗阻塞测试
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil {
            openNewWindow()
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    private var activeWindowController: MainWindowController? {
        NSApp.keyWindow?.windowController as? MainWindowController ?? windowControllers.first
    }

    @objc func openNewWindow() {
        let controller = MainWindowController()
        windowControllers.append(controller)
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    // MARK: - Main Menu & Shortcuts

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App Menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "关于 MacFileWindows", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "退出 MacFileWindows", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // File Menu
        let fileMenuItem = NSMenuItem()
        let fileMenu = NSMenu(title: "文件")
        fileMenu.addItem(makeItem("新建窗口", action: #selector(openNewWindow), key: "n"))
        fileMenu.addItem(makeItem("新建标签页", action: #selector(menuNewTab), key: "t"))
        fileMenu.addItem(makeItem("新建文件夹", action: #selector(menuNewFolder), key: "n", modifiers: [.command, .shift]))
        fileMenu.addItem(makeItem("新建文本文档 (.txt)", action: #selector(menuNewTextFile), key: ""))
        fileMenu.addItem(.separator())
        fileMenu.addItem(makeItem("关闭标签页", action: #selector(menuCloseTab), key: "w"))
        fileMenuItem.submenu = fileMenu
        mainMenu.addItem(fileMenuItem)

        // Edit Menu
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(makeItem("撤销文件操作", action: #selector(menuUndo), key: "z"))
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "复制", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(.separator())
        editMenu.addItem(makeItem("重命名", action: #selector(menuRename), key: ""))
        editMenu.addItem(makeItem("复制完整路径", action: #selector(menuCopyPath), key: "c", modifiers: [.command, .option]))
        editMenu.addItem(makeItem("粘贴路径并前往", action: #selector(menuPastePath), key: "v", modifiers: [.command, .option]))
        editMenu.addItem(makeItem("移到废纸篓", action: #selector(menuTrash), key: String(UnicodeScalar(NSBackspaceCharacter)!)))
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        // Go / Navigation Menu
        let goMenuItem = NSMenuItem()
        let goMenu = NSMenu(title: "前往")
        goMenu.addItem(makeItem("聚焦地址栏", action: #selector(menuFocusAddressBar), key: "l"))
        goMenu.addItem(makeItem("搜索", action: #selector(menuFocusSearch), key: "f"))
        goMenu.addItem(.separator())
        goMenu.addItem(makeItem("后退", action: #selector(menuGoBack), key: "["))
        goMenu.addItem(makeItem("前进", action: #selector(menuGoForward), key: "]"))
        goMenu.addItem(makeItem("返回上一级", action: #selector(menuGoUp), key: String(UnicodeScalar(NSUpArrowFunctionKey)!)))
        goMenu.addItem(.separator())
        goMenu.addItem(makeItem("刷新", action: #selector(menuRefresh), key: "r"))
        goMenuItem.submenu = goMenu
        mainMenu.addItem(goMenuItem)

        // View Menu
        let viewMenuItem = NSMenuItem()
        let viewMenu = NSMenu(title: "显示")
        viewMenu.addItem(makeItem("显示/隐藏右侧预览框", action: #selector(menuTogglePreview), key: "p", modifiers: [.option]))
        viewMenu.addItem(makeItem("开启/关闭左右双栏", action: #selector(menuToggleDualPane), key: "d", modifiers: [.command, .option]))
        viewMenu.addItem(makeItem("显示/隐藏隐藏文件", action: #selector(menuToggleHiddenFiles), key: ".", modifiers: [.command, .shift]))
        viewMenuItem.submenu = viewMenu
        mainMenu.addItem(viewMenuItem)

        NSApp.mainMenu = mainMenu
    }

    private func makeItem(
        _ title: String,
        action: Selector,
        key: String,
        modifiers: NSEvent.ModifierFlags = [.command]
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.target = self
        return item
    }

    @objc private func menuNewTab() { activeWindowController?.openNewTab() }
    @objc private func menuCloseTab() { activeWindowController?.closeActiveTab() }
    @objc private func menuNewFolder() { activeWindowController?.createNewFolder() }
    @objc private func menuNewTextFile() { activeWindowController?.createNewFile(baseName: "新建文本文档", ext: "txt") }
    @objc private func menuUndo() { activeWindowController?.performUndo() }
    @objc private func menuRename() { activeWindowController?.beginRenameInActivePane() }
    @objc private func menuCopyPath() { activeWindowController?.copyCurrentOrSelectedPath() }
    @objc private func menuPastePath() { activeWindowController?.pasteAndNavigateFromClipboard() }
    @objc private func menuTrash() { activeWindowController?.trashSelectedItems() }
    @objc private func menuFocusAddressBar() { activeWindowController?.focusAddressBar() }
    @objc private func menuFocusSearch() { activeWindowController?.focusSearchBar() }
    @objc private func menuGoBack() { activeWindowController?.goBack() }
    @objc private func menuGoForward() { activeWindowController?.goForward() }
    @objc private func menuGoUp() { activeWindowController?.goUp() }
    @objc private func menuRefresh() { activeWindowController?.reloadAllVisiblePanes() }
    @objc private func menuTogglePreview() { activeWindowController?.togglePreviewPane() }
    @objc private func menuToggleDualPane() { activeWindowController?.toggleDualPane() }
    @objc private func menuToggleHiddenFiles() { activeWindowController?.toggleHiddenFiles() }
}
