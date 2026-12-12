import AppKit
import Quartz
import UniformTypeIdentifiers

@MainActor
final class MainWindowController: NSWindowController, NSSplitViewDelegate, QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    private static let showHiddenFilesKey = "MacFileWindows.showHiddenFiles"
    private static let showPreviewPaneKey = "MacFileWindows.showPreviewPane"
    private static let previewWidthKey = "MacFileWindows.previewPaneWidth"

    private let tabBar = TabBarView()
    private let navBar = NavigationBarView()
    private let toolbar = CommandToolbarView()
    private let mainSplitView = NSSplitView()
    private let panesSplitView = NSSplitView()
    private let sidebar = SidebarView()
    private let primaryListVC = FileListViewController()
    private let secondaryListVC = FileListViewController()
    private let previewPane = PreviewPaneView()
    private let statusBar = StatusBarView()

    // Toast 与 传输进度浮层
    private let toastLabel = NSTextField(labelWithString: "")
    private let progressBanner = NSView()
    private let progressLabel = NSTextField(labelWithString: "")
    private let progressCancelButton = NSButton()

    private var tabs: [TabState] = []
    private var activeTabID: UUID!
    private var showHiddenFiles: Bool
    private var isPreviewVisible: Bool
    private var previewWidth: CGFloat

    private var currentSearchQuery: String = ""
    private var isSpotlightActive: Bool = false
    private var spotlightResults: [FileItem] = []

    private let primaryWatcher = DirectoryWatcher()
    private let secondaryWatcher = DirectoryWatcher()
    private let spotlightService = SpotlightSearchService()
    private let fileUndoManager = UndoManager()

    private var primaryLoadTask: Task<Void, Never>?
    private var secondaryLoadTask: Task<Void, Never>?
    private var deferredBackgroundReloadSides: Set<PaneSide> = []
    private var transferTask: Task<Void, Never>?
    private var toastHideWorkItem: DispatchWorkItem?
    private var quickLookURLs: [URL] = []
    private var quickAccessObserver: NSObjectProtocol?
    private var clipboardObserver: NSObjectProtocol?

    init(initialURL: URL = FileManager.default.homeDirectoryForCurrentUser) {
        let defaults = UserDefaults.standard
        self.showHiddenFiles = defaults.bool(forKey: Self.showHiddenFilesKey)
        if defaults.object(forKey: Self.showPreviewPaneKey) == nil {
            self.isPreviewVisible = true
        } else {
            self.isPreviewVisible = defaults.bool(forKey: Self.showPreviewPaneKey)
        }
        let savedWidth = defaults.double(forKey: Self.previewWidthKey)
        self.previewWidth = savedWidth >= 200 && savedWidth <= 420 ? CGFloat(savedWidth) : 268

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1240, height: 740),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "MacFileWindows"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.minSize = NSSize(width: 860, height: 500)
        window.center()

        super.init(window: window)

        let firstTab = TabState(initialURL: initialURL)
        self.tabs = [firstTab]
        self.activeTabID = firstTab.id

        setupLayout()
        wireCallbacks()
        toolbar.updateHiddenFilesState(showHiddenFiles)
        toolbar.updatePreviewPaneState(isPreviewVisible)
        reloadAllVisiblePanes()

        quickAccessObserver = NotificationCenter.default.addObserver(
            forName: QuickAccessStore.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.syncChrome()
            }
        }
        clipboardObserver = NotificationCenter.default.addObserver(
            forName: ClipboardManager.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.updateStatusBar()
            }
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let obs = quickAccessObserver { NotificationCenter.default.removeObserver(obs) }
        if let obs = clipboardObserver { NotificationCenter.default.removeObserver(obs) }
    }

    private var activeTabIndex: Int {
        tabs.firstIndex(where: { $0.id == activeTabID }) ?? 0
    }

    private var activeTab: TabState {
        get { tabs[activeTabIndex] }
        set { tabs[activeTabIndex] = newValue }
    }

    private var activeListVC: FileListViewController {
        (activeTab.isDualPane && activeTab.activeSide == .secondary) ? secondaryListVC : primaryListVC
    }

    // MARK: - Layout

    private func setupLayout() {
        guard let contentView = window?.contentView else { return }
        contentView.wantsLayer = true
        contentView.layer?.backgroundColor = Theme.windowBackground.cgColor

        let rootStack = NSStackView()
        rootStack.orientation = .vertical
        rootStack.spacing = 0
        rootStack.translatesAutoresizingMaskIntoConstraints = false

        // 中间文件区（支持单栏 / 左右双栏）
        panesSplitView.isVertical = true
        panesSplitView.dividerStyle = .thin
        panesSplitView.translatesAutoresizingMaskIntoConstraints = false

        primaryListVC.view.translatesAutoresizingMaskIntoConstraints = false
        secondaryListVC.view.translatesAutoresizingMaskIntoConstraints = false
        panesSplitView.addArrangedSubview(primaryListVC.view)
        panesSplitView.addArrangedSubview(secondaryListVC.view)
        secondaryListVC.view.isHidden = true

        // 主三段分栏：左侧栏 + 中间文件区 + 右侧预览框
        mainSplitView.isVertical = true
        mainSplitView.dividerStyle = .thin
        mainSplitView.delegate = self
        mainSplitView.translatesAutoresizingMaskIntoConstraints = false

        sidebar.translatesAutoresizingMaskIntoConstraints = false
        previewPane.translatesAutoresizingMaskIntoConstraints = false

        mainSplitView.addArrangedSubview(sidebar)
        mainSplitView.addArrangedSubview(panesSplitView)
        mainSplitView.addArrangedSubview(previewPane)
        mainSplitView.setHoldingPriority(.defaultHigh, forSubviewAt: 0)
        mainSplitView.setHoldingPriority(.defaultLow, forSubviewAt: 1)
        mainSplitView.setHoldingPriority(.defaultHigh, forSubviewAt: 2)
        previewPane.isHidden = !isPreviewVisible

        tabBar.translatesAutoresizingMaskIntoConstraints = false
        navBar.translatesAutoresizingMaskIntoConstraints = false
        toolbar.translatesAutoresizingMaskIntoConstraints = false
        statusBar.translatesAutoresizingMaskIntoConstraints = false

        rootStack.addArrangedSubview(tabBar)
        rootStack.addArrangedSubview(navBar)
        rootStack.addArrangedSubview(toolbar)
        rootStack.addArrangedSubview(mainSplitView)
        rootStack.addArrangedSubview(statusBar)
        contentView.addSubview(rootStack)

        // Toast 轻量提示条
        toastLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        toastLabel.textColor = .white
        toastLabel.alignment = .center
        toastLabel.wantsLayer = true
        toastLabel.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.78).cgColor
        toastLabel.layer?.cornerRadius = 8
        toastLabel.isHidden = true
        toastLabel.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(toastLabel)

        // 异步复制/移动进度浮层
        progressBanner.wantsLayer = true
        progressBanner.layer?.backgroundColor = Theme.toolbarBackground.cgColor
        progressBanner.layer?.cornerRadius = 8
        progressBanner.layer?.borderWidth = 1
        progressBanner.layer?.borderColor = Theme.border.cgColor
        progressBanner.isHidden = true
        progressBanner.translatesAutoresizingMaskIntoConstraints = false

        progressLabel.font = NSFont.systemFont(ofSize: 12)
        progressLabel.textColor = Theme.primaryText
        progressLabel.translatesAutoresizingMaskIntoConstraints = false

        progressCancelButton.bezelStyle = .accessoryBarAction
        progressCancelButton.title = "取消"
        progressCancelButton.font = NSFont.systemFont(ofSize: 11.5)
        progressCancelButton.target = self
        progressCancelButton.action = #selector(handleCancelTransfer)
        progressCancelButton.translatesAutoresizingMaskIntoConstraints = false

        progressBanner.addSubview(progressLabel)
        progressBanner.addSubview(progressCancelButton)
        contentView.addSubview(progressBanner)

        NSLayoutConstraint.activate([
            rootStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            rootStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            rootStack.topAnchor.constraint(equalTo: contentView.topAnchor),
            rootStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            tabBar.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            navBar.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            toolbar.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            mainSplitView.widthAnchor.constraint(equalTo: rootStack.widthAnchor),
            statusBar.widthAnchor.constraint(equalTo: rootStack.widthAnchor),

            sidebar.widthAnchor.constraint(greaterThanOrEqualToConstant: Theme.Layout.sidebarMinWidth),
            sidebar.widthAnchor.constraint(lessThanOrEqualToConstant: Theme.Layout.sidebarMaxWidth),

            toastLabel.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            toastLabel.topAnchor.constraint(equalTo: navBar.bottomAnchor, constant: 10),
            toastLabel.heightAnchor.constraint(equalToConstant: 30),

            progressBanner.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            progressBanner.bottomAnchor.constraint(equalTo: statusBar.topAnchor, constant: -10),
            progressBanner.heightAnchor.constraint(equalToConstant: 36),

            progressLabel.leadingAnchor.constraint(equalTo: progressBanner.leadingAnchor, constant: 12),
            progressLabel.centerYAnchor.constraint(equalTo: progressBanner.centerYAnchor),

            progressCancelButton.leadingAnchor.constraint(equalTo: progressLabel.trailingAnchor, constant: 10),
            progressCancelButton.trailingAnchor.constraint(equalTo: progressBanner.trailingAnchor, constant: -10),
            progressCancelButton.centerYAnchor.constraint(equalTo: progressBanner.centerYAnchor)
        ])

        DispatchQueue.main.async { [weak self] in
            self?.applySplitPositions()
        }
    }

    private func applySplitPositions() {
        mainSplitView.setPosition(Theme.Layout.sidebarWidth, ofDividerAt: 0)
        if isPreviewVisible {
            let totalWidth = mainSplitView.bounds.width
            if totalWidth > 460 {
                mainSplitView.setPosition(totalWidth - previewWidth, ofDividerAt: 1)
            }
        }
    }

    // MARK: - NSSplitViewDelegate（限制右侧预览框宽度 200-420px 并记忆）

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        if splitView === mainSplitView {
            if dividerIndex == 0 { return Theme.Layout.sidebarMinWidth }
            if dividerIndex == 1 { return max(proposedMinimumPosition, splitView.bounds.width - 420) }
        }
        return proposedMinimumPosition
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        if splitView === mainSplitView {
            if dividerIndex == 0 { return Theme.Layout.sidebarMaxWidth }
            if dividerIndex == 1 { return min(proposedMaximumPosition, splitView.bounds.width - 200) }
        }
        return proposedMaximumPosition
    }

    func splitViewDidResizeSubviews(_ notification: Notification) {
        guard isPreviewVisible, !previewPane.isHidden else { return }
        let width = previewPane.frame.width
        if width >= 200 && width <= 420 {
            previewWidth = width
            UserDefaults.standard.set(Double(width), forKey: Self.previewWidthKey)
        }
    }

    // MARK: - Wiring Callbacks

    private func wireCallbacks() {
        tabBar.onSelectTab = { [weak self] id in self?.selectTab(id: id) }
        tabBar.onCloseTab = { [weak self] id in self?.closeTab(id: id) }
        tabBar.onNewTab = { [weak self] in self?.openNewTab() }

        navBar.onBack = { [weak self] in self?.goBack() }
        navBar.onForward = { [weak self] in self?.goForward() }
        navBar.onUp = { [weak self] in self?.goUp() }
        navBar.onSearchChanged = { [weak self] query, mode in
            self?.handleSearch(query: query, mode: mode)
        }
        navBar.onSearchModeChanged = { [weak self] mode in
            if mode == .currentDirectory {
                self?.spotlightService.cancel()
                self?.isSpotlightActive = false
                self?.renderPane(side: self?.activeTab.activeSide ?? .primary)
            }
        }

        navBar.addressBar.onSelectBreadcrumb = { [weak self] url in self?.navigate(to: url) }
        navBar.addressBar.onSubmitPath = { [weak self] input in self?.handleSubmittedPath(input) ?? true }
        navBar.addressBar.onCopyPath = { [weak self] in self?.copyCurrentOrSelectedPath() }
        navBar.addressBar.onPastePath = { [weak self] in self?.pasteAndNavigateFromClipboard() }
        navBar.addressBar.onTogglePin = { [weak self] in
            guard let self else { return }
            self.togglePin(url: self.activeTab.activePane.currentURL)
        }

        toolbar.onNewFolder = { [weak self] in self?.createNewFolder() }
        toolbar.onNewTextFile = { [weak self] in self?.createNewFile(baseName: "新建文本文档", ext: "txt") }
        toolbar.onCut = { [weak self] in self?.cutSelectedItems() }
        toolbar.onCopy = { [weak self] in self?.copySelectedItems() }
        toolbar.onPaste = { [weak self] in self?.pasteIntoActivePane() }
        toolbar.onRename = { [weak self] in self?.beginRenameInActivePane() }
        toolbar.onTrash = { [weak self] in self?.trashSelectedItems() }
        toolbar.onOpenTerminal = { [weak self] in
            guard let self else { return }
            TerminalLauncher.openTerminal(at: self.activeTab.activePane.currentURL)
        }
        toolbar.onToggleHiddenFiles = { [weak self] in self?.toggleHiddenFiles() }
        toolbar.onToggleDualPane = { [weak self] in self?.toggleDualPane() }
        toolbar.onTogglePreviewPane = { [weak self] in self?.togglePreviewPane() }

        sidebar.onSelectURL = { [weak self] url in self?.navigate(to: url) }
        sidebar.onOpenInNewTab = { [weak self] url in self?.openNewTab(at: url) }
        sidebar.onOpenInOtherPane = { [weak self] url in self?.openInOtherPane(url: url) }
        sidebar.onShowInfo = { [weak self] url in self?.showItemInfo(for: [url]) }
        sidebar.onRevealInFinder = { url in FileSystemService.shared.revealInFinder([url]) }
        sidebar.onOpenTerminal = { url in TerminalLauncher.openTerminal(at: url) }
        sidebar.onCopyPath = { [weak self] url in self?.copyPaths([url]) }
        sidebar.onCompress = { [weak self] url in
            self?.performCompress(sources: [url], in: url.deletingLastPathComponent())
        }
        sidebar.onTogglePin = { [weak self] url in self?.togglePin(url: url) }
        sidebar.onPinCurrentDirectory = { [weak self] in
            guard let self else { return }
            self.togglePin(url: self.activeTab.activePane.currentURL)
        }

        previewPane.onOpenFolder = { [weak self] url in self?.navigate(to: url) }
        previewPane.onTogglePin = { [weak self] url in self?.togglePin(url: url) }
        previewPane.onCopyPath = { [weak self] path in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(path, forType: .string)
            self?.showToast("已复制路径：\(path)")
        }
        previewPane.onQuickLookExpand = { [weak self] in
            guard let self else { return }
            self.toggleQuickLook(for: self.activeListVC.selectedItems())
        }

        spotlightService.onResults = { [weak self] items in
            guard let self, self.isSpotlightActive else { return }
            self.spotlightResults = items
            self.activeListVC.update(
                directoryURL: self.activeTab.activePane.currentURL,
                items: items,
                sortDescriptor: .default,
                isSearchResultMode: true,
                emptyMessage: items.isEmpty ? "Spotlight 未找到匹配项" : nil
            )
            self.updateStatusBar()
        }

        wireFileList(primaryListVC, side: .primary)
        wireFileList(secondaryListVC, side: .secondary)
    }

    private func wireFileList(_ vc: FileListViewController, side: PaneSide) {
        vc.actions.onBecomeActive = { [weak self] in
            self?.setActivePaneSide(side)
        }
        vc.actions.onOpenItem = { [weak self] item in
            guard let self else { return }
            self.setActivePaneSide(side)
            if self.isSpotlightActive {
                // Spotlight 搜索结果双击：直接进入父目录并高亮选中该项
                self.exitSearchMode()
                if item.isFolderForSorting {
                    self.navigate(to: item.url)
                } else {
                    self.navigate(to: item.url.deletingLastPathComponent(), revealURL: item.url, flashReveal: true)
                }
                return
            }
            if item.isFolderForSorting {
                self.navigate(to: item.url)
            } else {
                FileSystemService.shared.openFile(item.url)
            }
        }
        vc.actions.onOpenItems = { [weak self] items in
            guard let self else { return }
            self.setActivePaneSide(side)
            self.openMultipleItems(items)
        }
        vc.actions.onOpenWithApp = { urls, appURL in
            FileSystemService.shared.openFiles(urls, withApplicationAt: appURL)
        }
        vc.actions.onOpenWithOtherApp = { [weak self] urls in
            self?.chooseApplicationAndOpen(urls)
        }
        vc.actions.onOpenInNewTab = { [weak self] url in
            self?.openNewTab(at: url)
        }
        vc.actions.onOpenInOtherPane = { [weak self] url in
            self?.setActivePaneSide(side)
            self?.openInOtherPane(url: url)
        }
        vc.actions.onSelectionChanged = { [weak self] selected in
            guard let self else { return }
            self.updateSelection(selected, for: side)
        }
        vc.actions.onSortChanged = { [weak self] descriptor in
            guard let self else { return }
            self.setActivePaneSide(side)
            self.mutatePane(side) { pane in
                pane.sortDescriptor = descriptor
                pane.items = FileItem.sort(pane.items, by: descriptor)
            }
            self.renderPane(side: side)
        }
        vc.actions.onGoUp = { [weak self] in
            self?.setActivePaneSide(side)
            self?.goUp()
        }
        vc.actions.onQuickLook = { [weak self] items in
            self?.setActivePaneSide(side)
            self?.toggleQuickLook(for: items)
        }
        vc.actions.onShowInfo = { [weak self] urls in
            self?.showItemInfo(for: urls)
        }
        vc.actions.onRevealInFinder = { urls in
            FileSystemService.shared.revealInFinder(urls)
        }
        vc.actions.onOpenFolderInFinder = { dirURL in
            FileSystemService.shared.openFolderInFinder(dirURL)
        }
        vc.actions.onRenameCommit = { [weak self] item, newName in
            self?.setActivePaneSide(side)
            self?.performRename(item: item, to: newName)
        }
        vc.actions.onRenameCancel = { [weak self] in
            guard let self else { return }
            if self.deferredBackgroundReloadSides.remove(side) != nil {
                self.reloadPane(side: side, isBackgroundRefresh: true)
            }
        }
        vc.actions.onCut = { [weak self] items in
            self?.setActivePaneSide(side)
            ClipboardManager.shared.cut(items.map(\.url))
            self?.showToast("已剪切 \(items.count) 项")
        }
        vc.actions.onCopy = { [weak self] items in
            self?.setActivePaneSide(side)
            ClipboardManager.shared.copy(items.map(\.url))
            self?.showToast("已复制 \(items.count) 项")
        }
        vc.actions.onPaste = { [weak self] in
            self?.setActivePaneSide(side)
            self?.pasteIntoActivePane()
        }
        vc.actions.onPasteIntoFolder = { [weak self] folderURL in
            self?.setActivePaneSide(side)
            self?.pasteIntoDirectory(folderURL)
        }
        vc.actions.onDuplicate = { [weak self] items in
            self?.setActivePaneSide(side)
            self?.performDuplicate(items: items)
        }
        vc.actions.onCompress = { [weak self] urls, destDir in
            self?.setActivePaneSide(side)
            self?.performCompress(sources: urls, in: destDir)
        }
        vc.actions.onExtract = { [weak self] urls, destDir in
            self?.setActivePaneSide(side)
            self?.performExtract(archives: urls, in: destDir)
        }
        vc.actions.onTrash = { [weak self] items in
            self?.setActivePaneSide(side)
            self?.performTrash(items: items)
        }
        vc.actions.onDeleteImmediately = { [weak self] items in
            self?.setActivePaneSide(side)
            self?.performDeleteImmediately(items: items)
        }
        vc.actions.onNewFolder = { [weak self] in
            self?.setActivePaneSide(side)
            self?.createNewFolder()
        }
        vc.actions.onNewTextFile = { [weak self] in
            self?.setActivePaneSide(side)
            self?.createNewFile(baseName: "新建文本文档", ext: "txt")
        }
        vc.actions.onNewMarkdownFile = { [weak self] in
            self?.setActivePaneSide(side)
            self?.createNewFile(baseName: "新建文档", ext: "md", initialContent: "# \n")
        }
        vc.actions.onTogglePin = { [weak self] url in
            self?.togglePin(url: url)
        }
        vc.actions.onCopyPath = { [weak self] urls in
            self?.copyPaths(urls)
        }
        vc.actions.onCopyName = { [weak self] items in
            self?.copyNames(of: items)
        }
        vc.actions.onOpenTerminal = { url in
            TerminalLauncher.openTerminal(at: url)
        }
        vc.actions.onToggleHiddenFiles = { [weak self] in
            self?.toggleHiddenFiles()
        }
        vc.actions.onRefresh = { [weak self] in
            self?.reloadAllVisiblePanes()
            self?.showToast("已刷新")
        }
        vc.actions.isShowingHiddenFiles = { [weak self] in
            self?.showHiddenFiles ?? false
        }
        vc.actions.onDropFiles = { [weak self] sources, destDir, isMove in
            self?.setActivePaneSide(side)
            self?.executeTransfer(sources: sources, to: destDir, isMove: isMove)
        }
    }

    // MARK: - Pane State Helpers

    private func paneState(for side: PaneSide) -> PaneState {
        if side == .secondary, let sec = activeTab.secondaryPane {
            return sec
        }
        return activeTab.primaryPane
    }

    private func mutatePane(_ side: PaneSide, _ block: (inout PaneState) -> Void) {
        if side == .secondary {
            if activeTab.secondaryPane == nil {
                activeTab.secondaryPane = PaneState(initialURL: activeTab.primaryPane.currentURL)
            }
            var sec = activeTab.secondaryPane!
            block(&sec)
            activeTab.secondaryPane = sec
        } else {
            var pri = activeTab.primaryPane
            block(&pri)
            activeTab.primaryPane = pri
        }
    }

    private func setActivePaneSide(_ side: PaneSide) {
        let effectiveSide: PaneSide = activeTab.isDualPane ? side : .primary
        guard activeTab.activeSide != effectiveSide else { return }
        activeTab.activeSide = effectiveSide
        syncChrome()
        updatePreviewAndStatus()
    }

    // MARK: - Navigation & Loading

    func navigate(to url: URL, revealURL: URL? = nil, flashReveal: Bool = false) {
        let side = activeTab.activeSide
        let normalized = url.standardizedFileURL
        mutatePane(side) { pane in
            if pane.currentURL != normalized {
                pane.selectedURLs = []
            }
            pane.history.push(normalized)
            pane.pendingHighlightURL = revealURL
        }
        exitSearchMode()
        reloadPane(side: side, flashReveal: flashReveal)
    }

    func goBack() {
        let side = activeTab.activeSide
        let previous = paneState(for: side).currentURL
        var moved = false
        mutatePane(side) { pane in
            if pane.history.goBack() != nil {
                pane.selectedURLs = []
                pane.pendingHighlightURL = previous
                moved = true
            }
        }
        if moved { reloadPane(side: side) }
    }

    func goForward() {
        let side = activeTab.activeSide
        var moved = false
        mutatePane(side) { pane in
            if pane.history.goForward() != nil {
                pane.selectedURLs = []
                pane.pendingHighlightURL = nil
                moved = true
            }
        }
        if moved { reloadPane(side: side) }
    }

    func goUp() {
        let current = activeTab.activePane.currentURL
        let parent = current.deletingLastPathComponent().standardizedFileURL
        guard parent != current else { return }
        navigate(to: parent, revealURL: current, flashReveal: false)
    }

    func reloadAllVisiblePanes(flashReveal: Bool = false) {
        secondaryListVC.view.isHidden = !activeTab.isDualPane
        toolbar.updateDualPaneState(activeTab.isDualPane)
        reloadPane(side: .primary, flashReveal: flashReveal)
        if activeTab.isDualPane {
            reloadPane(side: .secondary, flashReveal: flashReveal)
        } else {
            secondaryWatcher.stop()
        }
    }

    func reloadPane(side: PaneSide, flashReveal: Bool = false, isBackgroundRefresh: Bool = false) {
        let vc = (side == .primary) ? primaryListVC : secondaryListVC
        if isBackgroundRefresh && vc.isInlineRenaming {
            deferredBackgroundReloadSides.insert(side)
            return
        }

        if side == .primary {
            primaryLoadTask?.cancel()
        } else {
            secondaryLoadTask?.cancel()
        }

        let capturedTabID = activeTabID
        let pane = paneState(for: side)
        let targetURL = pane.currentURL
        let previousItems = pane.items
        let sortDesc = pane.sortDescriptor
        let hidden = showHiddenFiles
        let revealURL = pane.pendingHighlightURL
        mutatePane(side) { $0.pendingHighlightURL = nil }

        if !isBackgroundRefresh {
            syncChrome()
        }

        let watcher = (side == .primary) ? primaryWatcher : secondaryWatcher
        watcher.watch(directory: targetURL) { [weak self] in
            self?.reloadPane(side: side, isBackgroundRefresh: true)
        }

        let task = Task { [weak self] in
            do {
                let items = try await FileSystemService.shared.listDirectory(
                    at: targetURL,
                    showHiddenFiles: hidden,
                    sortDescriptor: sortDesc
                )
                guard !Task.isCancelled, let self else { return }
                guard self.activeTabID == capturedTabID,
                      self.paneState(for: side).currentURL == targetURL else {
                    return
                }
                let listVC = (side == .primary) ? self.primaryListVC : self.secondaryListVC
                if isBackgroundRefresh && listVC.isInlineRenaming {
                    self.deferredBackgroundReloadSides.insert(side)
                    return
                }
                if isBackgroundRefresh && revealURL == nil && items == previousItems {
                    return
                }
                self.mutatePane(side) { $0.items = items }
                self.renderPane(side: side, revealURL: revealURL, flashReveal: flashReveal)
                if !isBackgroundRefresh && side == self.activeTab.activeSide {
                    self.activeListVC.focusTable()
                }
            } catch {
                guard !Task.isCancelled, let self else { return }
                guard self.activeTabID == capturedTabID,
                      self.paneState(for: side).currentURL == targetURL else {
                    return
                }
                self.mutatePane(side) { $0.items = [] }
                let vc = (side == .primary) ? self.primaryListVC : self.secondaryListVC
                vc.update(
                    directoryURL: targetURL,
                    items: [],
                    sortDescriptor: sortDesc,
                    emptyMessage: error.localizedDescription,
                    selectedURLs: []
                )
                self.updatePreviewAndStatus()
            }
        }

        if side == .primary {
            primaryLoadTask = task
        } else {
            secondaryLoadTask = task
        }
    }

    private func renderPane(side: PaneSide, revealURL: URL? = nil, flashReveal: Bool = false) {
        let pane = paneState(for: side)
        let vc = (side == .primary) ? primaryListVC : secondaryListVC

        if side == activeTab.activeSide, isSpotlightActive {
            return
        }

        let displayed: [FileItem]
        let emptyMsg: String?
        if side == activeTab.activeSide, !currentSearchQuery.isEmpty {
            displayed = pane.items.filter { $0.name.localizedCaseInsensitiveContains(currentSearchQuery) }
            emptyMsg = "未找到匹配「\(currentSearchQuery)」的项目"
        } else {
            displayed = pane.items
            emptyMsg = nil
        }

        vc.update(
            directoryURL: pane.currentURL,
            items: displayed,
            sortDescriptor: pane.sortDescriptor,
            isSearchResultMode: false,
            emptyMessage: emptyMsg,
            revealURL: revealURL,
            flashReveal: flashReveal,
            selectedURLs: pane.selectedURLs
        )
        syncDualPaneHeaders()
        if side != activeTab.activeSide {
            updateStatusBar()
        }
    }

    private func syncChrome() {
        let pane = activeTab.activePane
        tabBar.update(tabs: tabs, activeTabID: activeTabID)
        navBar.addressBar.update(
            url: pane.currentURL,
            isPinned: QuickAccessStore.shared.isPinned(pane.currentURL)
        )
        navBar.updateNavigationState(
            canGoBack: pane.history.canGoBack,
            canGoForward: pane.history.canGoForward,
            canGoUp: pane.currentURL.path != "/"
        )
        sidebar.updateActiveURL(pane.currentURL)
        syncDualPaneHeaders()
        window?.title = "\(activeTab.title) — MacFileWindows"
    }

    private func syncDualPaneHeaders() {
        let dual = activeTab.isDualPane
        primaryListVC.setDualPaneHeader(
            visible: dual,
            isActive: activeTab.activeSide == .primary,
            path: activeTab.primaryPane.currentURL.path
        )
        if let sec = activeTab.secondaryPane {
            secondaryListVC.setDualPaneHeader(
                visible: dual,
                isActive: activeTab.activeSide == .secondary,
                path: sec.currentURL.path
            )
        }
    }

    private func updateSelection(_ selected: [FileItem], for side: PaneSide) {
        mutatePane(side) { $0.selectedURLs = Set(selected.map(\.url)) }
        if side == activeTab.activeSide {
            updatePreviewAndStatus()
            if QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared(), panel.isVisible {
                quickLookURLs = selected.map(\.url)
                panel.reloadData()
            }
        }
    }

    private func updatePreviewAndStatus() {
        updateStatusBar()
        let selected = activeListVC.selectedItems()
        let activePane = activeTab.activePane
        previewPane.update(
            selectedItems: selected,
            currentDirectoryURL: activePane.currentURL,
            directoryItemCount: activePane.items.count
        )
    }

    private func updateStatusBar() {
        let selected = activeListVC.selectedItems()
        let count = isSpotlightActive ? spotlightResults.count : activeTab.activePane.items.count
        statusBar.update(
            totalCount: count,
            selectedItems: selected,
            currentURL: activeTab.activePane.currentURL
        )
    }

    // MARK: - Address Bar & Search

    private func handleSubmittedPath(_ rawInput: String) -> Bool {
        let currentDir = activeTab.activePane.currentURL
        let result = PathResolver.resolve(rawInput, relativeTo: currentDir)
        switch result {
        case .empty:
            return true
        case .directory(let dirURL):
            navigate(to: dirURL)
            return true
        case .file(let fileURL, let parentURL):
            if parentURL == currentDir {
                renderPane(side: activeTab.activeSide, revealURL: fileURL, flashReveal: true)
                activeListVC.focusTable()
            } else {
                navigate(to: parentURL, revealURL: fileURL, flashReveal: true)
            }
            return true
        case .notFound(let missingPath):
            showToast("路径不存在：\(missingPath)")
            return false
        }
    }

    private func handleSearch(query: String, mode: SearchMode) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        currentSearchQuery = trimmed

        if trimmed.isEmpty {
            exitSearchMode()
            renderPane(side: activeTab.activeSide)
            return
        }

        switch mode {
        case .currentDirectory:
            isSpotlightActive = false
            spotlightService.cancel()
            renderPane(side: activeTab.activeSide)
        case .spotlight:
            isSpotlightActive = true
            spotlightService.searchSpotlight(query: trimmed)
        }
    }

    private func exitSearchMode() {
        currentSearchQuery = ""
        isSpotlightActive = false
        spotlightResults = []
        spotlightService.cancel()
        navBar.clearSearch()
    }

    // MARK: - File Operations, Undo & Conflicts

    func createNewFolder() {
        let dir = activeTab.activePane.currentURL
        do {
            let created = try FileSystemService.shared.createNewFolder(in: dir)
            mutatePane(activeTab.activeSide) { $0.pendingHighlightURL = created }
            reloadPane(side: activeTab.activeSide, flashReveal: true)
            showToast("已创建：\(created.lastPathComponent)")
        } catch {
            showToast(error.localizedDescription)
        }
    }

    func createNewFile(baseName: String, ext: String, initialContent: String = "") {
        let dir = activeTab.activePane.currentURL
        do {
            let created = try FileSystemService.shared.createNewFile(
                in: dir,
                baseName: baseName,
                fileExtension: ext,
                initialContent: initialContent
            )
            mutatePane(activeTab.activeSide) { $0.pendingHighlightURL = created }
            reloadPane(side: activeTab.activeSide, flashReveal: true)
            showToast("已创建：\(created.lastPathComponent)")
        } catch {
            showToast(error.localizedDescription)
        }
    }

    func beginRenameInActivePane() {
        activeListVC.beginRenameSelectedItem()
    }

    private func performRename(item: FileItem, to newName: String) {
        let oldURL = item.url
        do {
            let newURL = try FileSystemService.shared.renameItem(at: oldURL, to: newName)
            registerRenameUndo(from: newURL, backToName: oldURL.lastPathComponent)
            mutatePane(activeTab.activeSide) { $0.pendingHighlightURL = newURL }
            reloadAllVisiblePanes()
            showToast("已重命名为「\(newURL.lastPathComponent)」")
        } catch {
            showToast(error.localizedDescription)
            reloadPane(side: activeTab.activeSide)
        }
    }

    private func registerRenameUndo(from currentURL: URL, backToName originalName: String) {
        fileUndoManager.registerUndo(withTarget: self) { target in
            Task { @MainActor in
                if let reverted = try? FileSystemService.shared.renameItem(at: currentURL, to: originalName) {
                    target.registerRenameUndo(from: reverted, backToName: currentURL.lastPathComponent)
                    target.reloadAllVisiblePanes()
                    target.showToast("已撤销重命名")
                }
            }
        }
        fileUndoManager.setActionName("重命名")
    }

    func cutSelectedItems() {
        let items = activeListVC.selectedItems()
        guard !items.isEmpty else { return }
        ClipboardManager.shared.cut(items.map(\.url))
        showToast("已剪切 \(items.count) 项")
    }

    func copySelectedItems() {
        let items = activeListVC.selectedItems()
        guard !items.isEmpty else { return }
        ClipboardManager.shared.copy(items.map(\.url))
        showToast("已复制 \(items.count) 项")
    }

    func pasteIntoActivePane() {
        pasteIntoDirectory(activeTab.activePane.currentURL)
    }

    func pasteIntoDirectory(_ destinationDirectory: URL) {
        let payload = ClipboardManager.shared.currentPastePayload()
        guard !payload.urls.isEmpty else {
            showToast("剪贴板中没有可粘贴的文件")
            return
        }
        executeTransfer(sources: payload.urls, to: destinationDirectory, isMove: payload.isCut)
    }

    private func executeTransfer(sources: [URL], to destinationDirectory: URL, isMove: Bool) {
        transferTask?.cancel()
        var applyAllResolution: FileConflictResolution?

        progressBanner.isHidden = false
        progressLabel.stringValue = isMove ? "正在移动..." : "正在复制..."

        transferTask = Task { [weak self] in
            guard let self else { return }
            defer {
                Task { @MainActor in
                    self.progressBanner.isHidden = true
                    self.transferTask = nil
                }
            }
            do {
                let result = try await FileSystemService.shared.transferItems(
                    sources,
                    to: destinationDirectory,
                    isMove: isMove,
                    resolveConflict: { [weak self] sourceURL, destURL in
                        if let cached = applyAllResolution {
                            return cached
                        }
                        guard let self else { return .skip }
                        let (decision, applyToAll) = await self.askConflictResolution(
                            fileName: sourceURL.lastPathComponent,
                            destinationPath: destURL.deletingLastPathComponent().path
                        )
                        if applyToAll {
                            applyAllResolution = decision
                        }
                        return decision
                    },
                    onProgress: { [weak self] progress in
                        await MainActor.run {
                            let verb = isMove ? "移动" : "复制"
                            self?.progressLabel.stringValue = "正在\(verb) (\(progress.currentIndex)/\(progress.totalCount))：\(progress.currentFileName)"
                        }
                    }
                )

                if isMove {
                    ClipboardManager.shared.clearCutStateIfNeeded()
                    if !result.movedPairs.isEmpty {
                        self.registerMoveUndo(pairs: result.movedPairs)
                    }
                }
                if let firstDest = result.destinationURLs.first {
                    self.mutatePane(self.activeTab.activeSide) { $0.pendingHighlightURL = firstDest }
                }
                self.reloadAllVisiblePanes()
                let verb = isMove ? "移动" : "复制"
                self.showToast("已\(verb) \(result.destinationURLs.count) 项")
            } catch is CancellationError {
                self.reloadAllVisiblePanes()
                self.showToast("已取消文件操作")
            } catch {
                self.reloadAllVisiblePanes()
                self.showToast(error.localizedDescription)
            }
        }
    }

    private func registerMoveUndo(pairs: [(source: URL, destination: URL)]) {
        fileUndoManager.registerUndo(withTarget: self) { target in
            Task { @MainActor in
                var reversePairs: [(URL, URL)] = []
                for pair in pairs {
                    if FileManager.default.fileExists(atPath: pair.destination.path),
                       !FileManager.default.fileExists(atPath: pair.source.path) {
                        try? FileManager.default.moveItem(at: pair.destination, to: pair.source)
                        reversePairs.append((pair.destination, pair.source))
                    }
                }
                if !reversePairs.isEmpty {
                    target.registerMoveUndo(pairs: reversePairs)
                    target.reloadAllVisiblePanes()
                    target.showToast("已撤销移动")
                }
            }
        }
        fileUndoManager.setActionName("移动")
    }

    private func askConflictResolution(fileName: String, destinationPath: String) async -> (FileConflictResolution, Bool) {
        let alert = NSAlert()
        alert.messageText = "目标位置已存在「\(fileName)」"
        alert.informativeText = "目标目录：\(destinationPath)\n请选择处理方式："
        alert.alertStyle = .warning
        alert.addButton(withTitle: "保留两者")
        alert.addButton(withTitle: "替换")
        alert.addButton(withTitle: "跳过")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "应用到全部冲突项"

        let response = alert.runModal()
        let applyAll = alert.suppressionButton?.state == .on
        switch response {
        case .alertFirstButtonReturn:
            return (.keepBoth, applyAll)
        case .alertSecondButtonReturn:
            return (.replace, applyAll)
        default:
            return (.skip, applyAll)
        }
    }

    func trashSelectedItems() {
        let items = activeListVC.selectedItems()
        guard !items.isEmpty else { return }
        performTrash(items: items)
    }

    private func performTrash(items: [FileItem]) {
        do {
            try FileSystemService.shared.trashItems(items.map(\.url))
            reloadAllVisiblePanes()
            showToast("已将 \(items.count) 项移到废纸篓")
        } catch {
            showToast(error.localizedDescription)
        }
    }

    private func performDeleteImmediately(items: [FileItem]) {
        guard !items.isEmpty else { return }
        let alert = NSAlert()
        alert.alertStyle = .critical
        if items.count == 1 {
            alert.messageText = "确定要立即永久删除“\(items[0].name)”吗？"
        } else {
            alert.messageText = "确定要立即永久删除这 \(items.count) 个项目吗？"
        }
        alert.informativeText = "此操作无法撤销，项目将不会移到废纸篓。"
        alert.addButton(withTitle: "取消")
        let deleteButton = alert.addButton(withTitle: "立即删除")
        deleteButton.hasDestructiveAction = true

        guard alert.runModal() == .alertSecondButtonReturn else { return }

        do {
            try FileSystemService.shared.deleteItemsImmediately(items.map(\.url))
            reloadAllVisiblePanes()
            showToast("已永久删除 \(items.count) 项")
        } catch {
            presentErrorAlert(title: "立即删除失败", message: error.localizedDescription)
            reloadAllVisiblePanes()
        }
    }

    private func performDuplicate(items: [FileItem]) {
        guard !items.isEmpty else { return }
        let urls = items.map(\.url)
        if transferTask != nil {
            showToast("当前有文件任务正在进行，请稍候")
            return
        }

        progressBanner.isHidden = false
        progressLabel.stringValue = items.count == 1
            ? "正在制作副本：\(items[0].name)…"
            : "正在制作 \(items.count) 个项目的副本…"

        transferTask = Task { [weak self] in
            guard let self else { return }
            defer {
                Task { @MainActor in
                    self.progressBanner.isHidden = true
                    self.transferTask = nil
                }
            }
            do {
                let created = try await FileSystemService.shared.duplicateItems(urls)
                if let first = created.first {
                    self.scheduleRevealIfParentVisible(first)
                }
                self.reloadAllVisiblePanes(flashReveal: true)
                self.showToast(created.count == 1 ? "已创建副本：\(created[0].lastPathComponent)" : "已创建 \(created.count) 个副本")
            } catch is CancellationError {
                self.reloadAllVisiblePanes()
                self.showToast("已取消制作副本")
            } catch {
                self.reloadAllVisiblePanes()
                self.presentErrorAlert(title: "制作副本失败", message: error.localizedDescription)
            }
        }
    }

    private func performCompress(sources: [URL], in destinationDirectory: URL) {
        guard !sources.isEmpty else { return }
        guard ArchiveService.canCompress(sources) else {
            presentErrorAlert(title: "无法压缩所选项目", message: "不支持压缩系统根目录或卷根目录。")
            return
        }
        if transferTask != nil {
            showToast("当前有文件任务正在进行，请稍候")
            return
        }

        progressBanner.isHidden = false
        progressLabel.stringValue = sources.count == 1
            ? "正在压缩：\(sources[0].lastPathComponent)…"
            : "正在压缩 \(sources.count) 个项目…"

        transferTask = Task { [weak self] in
            guard let self else { return }
            defer {
                Task { @MainActor in
                    self.progressBanner.isHidden = true
                    self.transferTask = nil
                }
            }
            do {
                let archiveURL = try await ArchiveService.shared.compress(
                    sources: sources,
                    toDirectory: destinationDirectory
                )
                self.scheduleRevealIfParentVisible(archiveURL)
                self.reloadAllVisiblePanes(flashReveal: true)
                self.showToast("已压缩：\(archiveURL.lastPathComponent)")
            } catch is CancellationError {
                self.reloadAllVisiblePanes()
                self.showToast("已取消压缩")
            } catch {
                self.reloadAllVisiblePanes()
                self.presentErrorAlert(title: "压缩失败", message: error.localizedDescription)
            }
        }
    }

    private func performExtract(archives: [URL], in destinationDirectory: URL) {
        guard !archives.isEmpty else { return }
        if transferTask != nil {
            showToast("当前有文件任务正在进行，请稍候")
            return
        }

        progressBanner.isHidden = false
        progressLabel.stringValue = archives.count == 1
            ? "正在解压：\(archives[0].lastPathComponent)…"
            : "正在解压 \(archives.count) 个压缩包…"

        transferTask = Task { [weak self] in
            guard let self else { return }
            defer {
                Task { @MainActor in
                    self.progressBanner.isHidden = true
                    self.transferTask = nil
                }
            }
            var extractedURLs: [URL] = []
            do {
                for (index, archiveURL) in archives.enumerated() {
                    try Task.checkCancellation()
                    if archives.count > 1 {
                        self.progressLabel.stringValue = "正在解压 (\(index + 1)/\(archives.count))：\(archiveURL.lastPathComponent)…"
                    }
                    let extracted = try await ArchiveService.shared.extract(
                        archiveURL: archiveURL,
                        toDirectory: destinationDirectory
                    )
                    extractedURLs.append(extracted)
                }
                if let first = extractedURLs.first {
                    self.scheduleRevealIfParentVisible(first)
                }
                self.reloadAllVisiblePanes(flashReveal: true)
                if extractedURLs.count == 1 {
                    self.showToast("已解压：\(extractedURLs[0].lastPathComponent)")
                } else {
                    self.showToast("已解压 \(extractedURLs.count) 个压缩包")
                }
            } catch is CancellationError {
                self.reloadAllVisiblePanes()
                self.showToast("已取消解压")
            } catch {
                self.reloadAllVisiblePanes()
                self.presentErrorAlert(title: "解压失败", message: error.localizedDescription)
            }
        }
    }

    private func scheduleRevealIfParentVisible(_ createdURL: URL) {
        let parentPath = DirectoryWatcher.normalizePath(createdURL.deletingLastPathComponent().standardizedFileURL.path)
        let primaryPath = DirectoryWatcher.normalizePath(activeTab.primaryPane.currentURL.standardizedFileURL.path)
        if primaryPath == parentPath {
            mutatePane(.primary) { $0.pendingHighlightURL = createdURL }
        }
        if activeTab.isDualPane, let secondary = activeTab.secondaryPane {
            let secondaryPath = DirectoryWatcher.normalizePath(secondary.currentURL.standardizedFileURL.path)
            if secondaryPath == parentPath {
                mutatePane(.secondary) { $0.pendingHighlightURL = createdURL }
            }
        }
    }

    private func openMultipleItems(_ items: [FileItem]) {
        guard !items.isEmpty else { return }
        if items.count == 1 {
            let item = items[0]
            if item.isFolderForSorting {
                navigate(to: item.url)
            } else {
                FileSystemService.shared.openFile(item.url)
            }
            return
        }
        for item in items {
            if item.isFolderForSorting {
                openNewTab(at: item.url)
            } else {
                FileSystemService.shared.openFile(item.url)
            }
        }
    }

    private func chooseApplicationAndOpen(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let panel = NSOpenPanel()
        panel.title = "选择应用程序"
        panel.prompt = "打开"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowedContentTypes = [.application]
        guard panel.runModal() == .OK, let appURL = panel.url else { return }
        FileSystemService.shared.openFiles(urls, withApplicationAt: appURL)
    }

    func openInOtherPane(url: URL) {
        let target = url.standardizedFileURL
        if !activeTab.isDualPane {
            activeTab.isDualPane = true
            activeTab.secondaryPane = PaneState(initialURL: target)
            activeTab.activeSide = .secondary
            reloadAllVisiblePanes()
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.panesSplitView.setPosition(self.panesSplitView.bounds.width / 2, ofDividerAt: 0)
            }
        } else {
            let targetSide: PaneSide = (activeTab.activeSide == .primary) ? .secondary : .primary
            mutatePane(targetSide) { pane in
                if pane.currentURL != target {
                    pane.selectedURLs = []
                }
                pane.history.push(target)
                pane.pendingHighlightURL = nil
            }
            activeTab.activeSide = targetSide
            reloadPane(side: targetSide)
        }
    }

    private func showItemInfo(for urls: [URL]) {
        ItemInfoPanelController.present(for: urls) { [weak self] _ in
            self?.showToast("已复制路径")
        }
    }

    private func copyPaths(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let text = urls.map(\.path).joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        showToast(urls.count > 1 ? "已复制 \(urls.count) 项路径" : "已复制路径")
    }

    private func copyNames(of items: [FileItem]) {
        guard !items.isEmpty else { return }
        let text = items.map(\.name).joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        showToast(items.count > 1 ? "已复制 \(items.count) 个文件名" : "已复制文件名：\(items[0].name)")
    }

    private func presentErrorAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    func performUndo() {
        if fileUndoManager.canUndo {
            fileUndoManager.undo()
        } else {
            showToast("没有可撤销的文件操作")
        }
    }

    func togglePin(url: URL) {
        let pinned = QuickAccessStore.shared.togglePin(url)
        showToast(pinned ? "已固定到快速访问：\(url.lastPathComponent)" : "已从快速访问取消固定")
    }

    // MARK: - Tabs, Dual Pane, Preview Pane & Quick Look

    func focusAddressBar() { navBar.addressBar.beginEditingPath() }
    func focusSearchBar() { navBar.focusSearch() }

    func openNewTab(at url: URL? = nil) {
        let target = url ?? activeTab.activePane.currentURL
        let newTab = TabState(initialURL: target)
        tabs.append(newTab)
        activeTabID = newTab.id
        exitSearchMode()
        reloadAllVisiblePanes()
    }

    func closeActiveTab() {
        if tabs.count > 1 {
            closeTab(id: activeTabID)
        } else {
            window?.performClose(nil)
        }
    }

    func selectTab(id: UUID) {
        guard id != activeTabID, tabs.contains(where: { $0.id == id }) else { return }
        activeTabID = id
        exitSearchMode()
        reloadAllVisiblePanes()
    }

    func closeTab(id: UUID) {
        guard tabs.count > 1, let idx = tabs.firstIndex(where: { $0.id == id }) else { return }
        let wasActive = (activeTabID == id)
        tabs.remove(at: idx)
        if wasActive {
            activeTabID = tabs[min(idx, tabs.count - 1)].id
            exitSearchMode()
            reloadAllVisiblePanes()
        } else {
            syncChrome()
        }
    }

    func toggleDualPane() {
        activeTab.isDualPane.toggle()
        if activeTab.isDualPane && activeTab.secondaryPane == nil {
            activeTab.secondaryPane = PaneState(initialURL: activeTab.primaryPane.currentURL)
        }
        if !activeTab.isDualPane {
            activeTab.activeSide = .primary
        }
        reloadAllVisiblePanes()
        if activeTab.isDualPane {
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.panesSplitView.setPosition(self.panesSplitView.bounds.width / 2, ofDividerAt: 0)
            }
        }
    }

    func togglePreviewPane() {
        isPreviewVisible.toggle()
        UserDefaults.standard.set(isPreviewVisible, forKey: Self.showPreviewPaneKey)
        previewPane.isHidden = !isPreviewVisible
        toolbar.updatePreviewPaneState(isPreviewVisible)
        if isPreviewVisible {
            updatePreviewAndStatus()
            DispatchQueue.main.async { [weak self] in
                self?.applySplitPositions()
            }
        }
    }

    func toggleHiddenFiles() {
        showHiddenFiles.toggle()
        UserDefaults.standard.set(showHiddenFiles, forKey: Self.showHiddenFilesKey)
        toolbar.updateHiddenFilesState(showHiddenFiles)
        reloadAllVisiblePanes()
        showToast(showHiddenFiles ? "已显示隐藏文件" : "已隐藏点文件")
    }

    func copyCurrentOrSelectedPath() {
        let selected = activeListVC.selectedItems()
        let pathToCopy = selected.isEmpty
            ? activeTab.activePane.currentURL.path
            : selected.map(\.url.path).joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(pathToCopy, forType: .string)
        showToast("已复制路径：\(selected.count > 1 ? "\(selected.count) 项" : pathToCopy)")
    }

    func pasteAndNavigateFromClipboard() {
        let pasteboard = NSPasteboard.general
        var rawPath: String?

        if let str = pasteboard.string(forType: .string) {
            let firstNonEmptyLine = str
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty }
            rawPath = firstNonEmptyLine
        }

        if rawPath == nil,
           let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let firstURL = urls.first {
            rawPath = firstURL.path
        }

        guard let candidate = rawPath, !candidate.isEmpty else {
            showToast("剪贴板中没有可粘贴的路径")
            return
        }

        if handleSubmittedPath(candidate) {
            navBar.addressBar.endEditingPath()
        } else {
            navBar.addressBar.beginEditingPath(initialText: candidate)
        }
    }

    func toggleQuickLook(for items: [FileItem]) {
        guard !items.isEmpty else { return }
        quickLookURLs = items.map(\.url)
        guard let panel = QLPreviewPanel.shared() else { return }
        if QLPreviewPanel.sharedPreviewPanelExists() && panel.isVisible {
            panel.orderOut(nil)
        } else {
            panel.dataSource = self
            panel.delegate = self
            panel.reloadData()
            panel.makeKeyAndOrderFront(nil)
        }
    }

    // MARK: - QLPreviewPanelDataSource & Delegate

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = self
        panel.delegate = self
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        panel.dataSource = nil
        panel.delegate = nil
    }

    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        MainActor.assumeIsolated {
            quickLookURLs.count
        }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        MainActor.assumeIsolated {
            guard index >= 0 && index < quickLookURLs.count else { return nil }
            return quickLookURLs[index] as NSURL
        }
    }

    @objc private func handleCancelTransfer() {
        transferTask?.cancel()
    }

    private func showToast(_ message: String) {
        toastHideWorkItem?.cancel()
        toastLabel.stringValue = "  \(message)  "
        toastLabel.alphaValue = 1
        toastLabel.isHidden = false

        let workItem = DispatchWorkItem { [weak self] in
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.25
                self?.toastLabel.animator().alphaValue = 0
            } completionHandler: { [weak self] in
                Task { @MainActor in
                    self?.toastLabel.isHidden = true
                }
            }
        }
        toastHideWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: workItem)
    }
}
