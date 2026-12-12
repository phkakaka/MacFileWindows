import AppKit

private extension NSPasteboard.PasteboardType {
    static let quickAccessIndex = NSPasteboard.PasteboardType("com.macfilewindows.quickaccess.index")
}

enum SidebarTreeScrollPolicy {
    static func normalizedPath(for url: URL) -> String {
        DirectoryWatcher.normalizePath(url.standardizedFileURL.path)
    }

    /// 仅当活动目录真正变化时才在目录树中重新定位，避免同一目录刷新时打断用户滚动位置。
    static func shouldReveal(targetURL: URL, lastRevealedURL: URL?) -> Bool {
        guard let lastRevealedURL else { return true }
        return normalizedPath(for: targetURL) != normalizedPath(for: lastRevealedURL)
    }

    /// 仅当目标行并非由目录树自身点选触发、且尚未完整处于可视区域内时才滚动到可见。
    static func shouldScrollRowToVisible(
        rowRect: NSRect,
        visibleRect: NSRect,
        triggeredByTreeSelection: Bool
    ) -> Bool {
        guard !triggeredByTreeSelection else { return false }
        guard !rowRect.isEmpty else { return false }
        guard !visibleRect.isEmpty else { return true }
        return !visibleRect.contains(rowRect)
    }
}

enum SidebarSplitLayoutPolicy {
    static let defaultQuickSectionHeight: CGFloat = 228
    static let minQuickSectionHeight: CGFloat = 96
    static let minTreeSectionHeight: CGFloat = 140
    static let dividerThickness: CGFloat = 7
    static let quickHeightUserDefaultsKey = "MacFileWindows.sidebarQuickAccessHeight"

    /// 根据容器总高度与分隔条厚度，计算快速访问区域允许的 [min, max] 高度区间。
    static func heightBounds(totalHeight: CGFloat, dividerThickness: CGFloat = Self.dividerThickness) -> ClosedRange<CGFloat> {
        let available = max(0, totalHeight - dividerThickness)
        if available <= minQuickSectionHeight + minTreeSectionHeight {
            let half = available / 2
            let lower = min(minQuickSectionHeight, half)
            let upper = max(lower, available - lower)
            return lower...upper
        }
        return minQuickSectionHeight...(available - minTreeSectionHeight)
    }

    /// 将期望高度夹紧在当前总高度允许的合理范围内。
    static func clampedQuickSectionHeight(
        desired: CGFloat,
        totalHeight: CGFloat,
        dividerThickness: CGFloat = Self.dividerThickness
    ) -> CGFloat {
        let bounds = heightBounds(totalHeight: totalHeight, dividerThickness: dividerThickness)
        return min(max(desired, bounds.lowerBound), bounds.upperBound)
    }

    /// 读取持久化的快速访问区域高度（首次未设置或非法值时回退默认高度）。
    static func loadSavedHeight(defaults: UserDefaults = .standard) -> CGFloat {
        let raw = defaults.double(forKey: quickHeightUserDefaultsKey)
        guard raw > 0 else { return defaultQuickSectionHeight }
        return max(minQuickSectionHeight, CGFloat(raw))
    }

    /// 持久化用户拖拽后的快速访问区域高度。
    static func saveHeight(_ height: CGFloat, defaults: UserDefaults = .standard) {
        guard height >= minQuickSectionHeight else { return }
        defaults.set(Double(height), forKey: quickHeightUserDefaultsKey)
    }
}

@MainActor
final class SidebarView: NSView, NSSplitViewDelegate, NSTableViewDataSource, NSTableViewDelegate, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
    var onSelectURL: ((URL) -> Void)?
    var onOpenInNewTab: ((URL) -> Void)?
    var onOpenInOtherPane: ((URL) -> Void)?
    var onShowInfo: ((URL) -> Void)?
    var onRevealInFinder: ((URL) -> Void)?
    var onOpenTerminal: ((URL) -> Void)?
    var onCopyPath: ((URL) -> Void)?
    var onCompress: ((URL) -> Void)?
    var onTogglePin: ((URL) -> Void)?
    var onPinCurrentDirectory: (() -> Void)?

    private let splitView = SidebarSplitView()
    private let quickSectionContainer = NSView()
    private let treeSectionContainer = NSView()

    private let quickHeaderView = NSView()
    private let pinCurrentButton = NSButton()
    private let quickScrollView = NSScrollView()
    private let quickTableView = NSTableView()

    private let treeHeaderLabel = NSTextField(labelWithString: "目录树")
    private let treeScrollView = NSScrollView()
    private let outlineView = NSOutlineView()

    private let quickContextMenu = NSMenu()
    private let treeContextMenu = NSMenu()

    private let userDefaults: UserDefaults
    private var savedQuickSectionHeight: CGFloat
    private var hasAppliedInitialSplitPosition = false
    private var isApplyingSplitPosition = false

    private var currentURL: URL = FileManager.default.homeDirectoryForCurrentUser
    private var lastRevealedURL: URL?
    private var userSelectedTreeURL: URL?
    private var isSyncingSelection = false
    private var rootNodes: [DirectoryTreeNode] = []
    private var quickAccessObserver: NSObjectProtocol?
    private(set) var treeScrollCallCount: Int = 0

    override convenience init(frame frameRect: NSRect) {
        self.init(frame: frameRect, userDefaults: .standard)
    }

    init(frame frameRect: NSRect = .zero, userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        self.savedQuickSectionHeight = SidebarSplitLayoutPolicy.loadSavedHeight(defaults: userDefaults)
        super.init(frame: frameRect)
        setupUI()
        rebuildTreeRoots()
        reloadQuickAccess()

        quickAccessObserver = NotificationCenter.default.addObserver(
            forName: QuickAccessStore.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.reloadQuickAccess()
            }
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let obs = quickAccessObserver {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    private func setupUI() {
        wantsLayer = true
        layer?.backgroundColor = Theme.sidebarBackground.cgColor

        // 顶部「快速访问」标题栏
        quickHeaderView.translatesAutoresizingMaskIntoConstraints = false
        let quickTitle = NSTextField(labelWithString: "快速访问")
        quickTitle.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        quickTitle.textColor = Theme.mutedText
        quickTitle.translatesAutoresizingMaskIntoConstraints = false

        pinCurrentButton.bezelStyle = .accessoryBarAction
        pinCurrentButton.isBordered = false
        pinCurrentButton.title = "+ 固定当前"
        pinCurrentButton.font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
        pinCurrentButton.contentTintColor = Theme.accent
        pinCurrentButton.target = self
        pinCurrentButton.action = #selector(handlePinCurrent)
        pinCurrentButton.translatesAutoresizingMaskIntoConstraints = false

        quickHeaderView.addSubview(quickTitle)
        quickHeaderView.addSubview(pinCurrentButton)

        // 快速访问列表（支持拖拽排序 + 悬停移除）
        quickTableView.headerView = nil
        quickTableView.backgroundColor = .clear
        quickTableView.rowHeight = 28
        quickTableView.intercellSpacing = NSSize(width: 0, height: 1)
        quickTableView.style = .sourceList
        quickTableView.dataSource = self
        quickTableView.delegate = self
        quickTableView.registerForDraggedTypes([.quickAccessIndex, .fileURL])
        quickTableView.setDraggingSourceOperationMask(.move, forLocal: true)
        quickContextMenu.delegate = self
        quickTableView.menu = quickContextMenu

        let quickCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("quickCol"))
        quickCol.resizingMask = .autoresizingMask
        quickTableView.addTableColumn(quickCol)

        quickScrollView.documentView = quickTableView
        quickScrollView.drawsBackground = false
        quickScrollView.hasVerticalScroller = true
        quickScrollView.autohidesScrollers = true
        quickScrollView.borderType = .noBorder
        quickScrollView.translatesAutoresizingMaskIntoConstraints = false

        // 上下可拖拽分隔容器（快速访问 / 目录树）
        splitView.isVertical = false
        splitView.dividerStyle = .thin
        splitView.delegate = self
        splitView.translatesAutoresizingMaskIntoConstraints = false

        quickSectionContainer.translatesAutoresizingMaskIntoConstraints = false
        treeSectionContainer.translatesAutoresizingMaskIntoConstraints = false

        // 下方目录树标题 + NSOutlineView
        treeHeaderLabel.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        treeHeaderLabel.textColor = Theme.mutedText
        treeHeaderLabel.translatesAutoresizingMaskIntoConstraints = false

        outlineView.headerView = nil
        outlineView.backgroundColor = .clear
        outlineView.rowHeight = 25
        outlineView.indentationPerLevel = 14
        outlineView.style = .sourceList
        outlineView.dataSource = self
        outlineView.delegate = self
        treeContextMenu.delegate = self
        outlineView.menu = treeContextMenu

        let treeCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("treeCol"))
        treeCol.resizingMask = .autoresizingMask
        outlineView.addTableColumn(treeCol)
        outlineView.outlineTableColumn = treeCol

        treeScrollView.documentView = outlineView
        treeScrollView.drawsBackground = false
        treeScrollView.hasVerticalScroller = true
        treeScrollView.autohidesScrollers = true
        treeScrollView.borderType = .noBorder
        treeScrollView.translatesAutoresizingMaskIntoConstraints = false

        quickSectionContainer.addSubview(quickHeaderView)
        quickSectionContainer.addSubview(quickScrollView)

        treeSectionContainer.addSubview(treeHeaderLabel)
        treeSectionContainer.addSubview(treeScrollView)

        splitView.addArrangedSubview(quickSectionContainer)
        splitView.addArrangedSubview(treeSectionContainer)
        splitView.setHoldingPriority(.defaultHigh, forSubviewAt: 0)
        splitView.setHoldingPriority(.defaultLow, forSubviewAt: 1)

        addSubview(splitView)

        NSLayoutConstraint.activate([
            splitView.leadingAnchor.constraint(equalTo: leadingAnchor),
            splitView.trailingAnchor.constraint(equalTo: trailingAnchor),
            splitView.topAnchor.constraint(equalTo: topAnchor),
            splitView.bottomAnchor.constraint(equalTo: bottomAnchor),

            quickHeaderView.leadingAnchor.constraint(equalTo: quickSectionContainer.leadingAnchor, constant: 10),
            quickHeaderView.trailingAnchor.constraint(equalTo: quickSectionContainer.trailingAnchor, constant: -8),
            quickHeaderView.topAnchor.constraint(equalTo: quickSectionContainer.topAnchor, constant: 8),
            quickHeaderView.heightAnchor.constraint(equalToConstant: 20),

            quickTitle.leadingAnchor.constraint(equalTo: quickHeaderView.leadingAnchor),
            quickTitle.centerYAnchor.constraint(equalTo: quickHeaderView.centerYAnchor),

            pinCurrentButton.trailingAnchor.constraint(equalTo: quickHeaderView.trailingAnchor),
            pinCurrentButton.centerYAnchor.constraint(equalTo: quickHeaderView.centerYAnchor),

            quickScrollView.leadingAnchor.constraint(equalTo: quickSectionContainer.leadingAnchor),
            quickScrollView.trailingAnchor.constraint(equalTo: quickSectionContainer.trailingAnchor),
            quickScrollView.topAnchor.constraint(equalTo: quickHeaderView.bottomAnchor, constant: 4),
            quickScrollView.bottomAnchor.constraint(equalTo: quickSectionContainer.bottomAnchor, constant: -2),

            treeHeaderLabel.leadingAnchor.constraint(equalTo: treeSectionContainer.leadingAnchor, constant: 10),
            treeHeaderLabel.topAnchor.constraint(equalTo: treeSectionContainer.topAnchor, constant: 6),

            treeScrollView.leadingAnchor.constraint(equalTo: treeSectionContainer.leadingAnchor),
            treeScrollView.trailingAnchor.constraint(equalTo: treeSectionContainer.trailingAnchor),
            treeScrollView.topAnchor.constraint(equalTo: treeHeaderLabel.bottomAnchor, constant: 4),
            treeScrollView.bottomAnchor.constraint(equalTo: treeSectionContainer.bottomAnchor, constant: -6)
        ])
    }

    override func layout() {
        super.layout()
        if !hasAppliedInitialSplitPosition && splitView.bounds.height > 100 {
            hasAppliedInitialSplitPosition = true
            applyQuickSectionHeight(savedQuickSectionHeight)
        }
    }

    override func updateLayer() {
        super.updateLayer()
        layer?.backgroundColor = Theme.sidebarBackground.cgColor
        splitView.needsDisplay = true
    }

    func applyQuickSectionHeight(_ desiredHeight: CGFloat) {
        let clamped = SidebarSplitLayoutPolicy.clampedQuickSectionHeight(
            desired: desiredHeight,
            totalHeight: splitView.bounds.height,
            dividerThickness: splitView.dividerThickness
        )
        isApplyingSplitPosition = true
        splitView.setPosition(clamped, ofDividerAt: 0)
        isApplyingSplitPosition = false
    }

    /// 用于测试：读取当前快速访问区域高度
    var currentQuickSectionHeight: CGFloat {
        quickSectionContainer.frame.height
    }

    // MARK: - NSSplitViewDelegate（快速访问与目录树上下分隔条）

    func splitView(_ splitView: NSSplitView, canCollapseSubview subview: NSView) -> Bool {
        false
    }

    func splitView(_ splitView: NSSplitView, shouldAdjustSizeOfSubview view: NSView) -> Bool {
        if view === treeSectionContainer {
            return true
        }
        // 窗口缩小时优先压缩目录树；若剩余空间不足再协同缩放快速访问区域，避免被压扁
        let minNeeded = quickSectionContainer.frame.height
            + SidebarSplitLayoutPolicy.minTreeSectionHeight
            + splitView.dividerThickness
        return splitView.bounds.height < minNeeded
    }

    func splitView(
        _ splitView: NSSplitView,
        constrainMinCoordinate proposedMinimumPosition: CGFloat,
        ofSubviewAt dividerIndex: Int
    ) -> CGFloat {
        guard dividerIndex == 0 else { return proposedMinimumPosition }
        let bounds = SidebarSplitLayoutPolicy.heightBounds(
            totalHeight: splitView.bounds.height,
            dividerThickness: splitView.dividerThickness
        )
        return max(proposedMinimumPosition, bounds.lowerBound)
    }

    func splitView(
        _ splitView: NSSplitView,
        constrainMaxCoordinate proposedMaximumPosition: CGFloat,
        ofSubviewAt dividerIndex: Int
    ) -> CGFloat {
        guard dividerIndex == 0 else { return proposedMaximumPosition }
        let bounds = SidebarSplitLayoutPolicy.heightBounds(
            totalHeight: splitView.bounds.height,
            dividerThickness: splitView.dividerThickness
        )
        return min(proposedMaximumPosition, bounds.upperBound)
    }

    func splitViewDidResizeSubviews(_ notification: Notification) {
        guard hasAppliedInitialSplitPosition, !isApplyingSplitPosition else { return }
        let minRequiredTotal = SidebarSplitLayoutPolicy.minQuickSectionHeight
            + SidebarSplitLayoutPolicy.minTreeSectionHeight
            + splitView.dividerThickness
        guard splitView.bounds.height >= minRequiredTotal else { return }

        let currentHeight = quickSectionContainer.frame.height
        let clamped = SidebarSplitLayoutPolicy.clampedQuickSectionHeight(
            desired: currentHeight,
            totalHeight: splitView.bounds.height,
            dividerThickness: splitView.dividerThickness
        )
        savedQuickSectionHeight = clamped
        SidebarSplitLayoutPolicy.saveHeight(clamped, defaults: userDefaults)
    }

    func reloadQuickAccess() {
        quickTableView.reloadData()
        syncQuickSelection()
    }

    func updateActiveURL(_ url: URL) {
        let normalized = url.standardizedFileURL
        currentURL = normalized
        syncQuickSelection()

        let triggeredByTree = userSelectedTreeURL.map {
            SidebarTreeScrollPolicy.normalizedPath(for: $0) == SidebarTreeScrollPolicy.normalizedPath(for: normalized)
        } ?? false
        userSelectedTreeURL = nil

        guard SidebarTreeScrollPolicy.shouldReveal(
            targetURL: normalized,
            lastRevealedURL: lastRevealedURL
        ) else {
            return
        }

        lastRevealedURL = normalized
        if !triggeredByTree {
            revealInDirectoryTree(normalized)
        }
    }

    /// 用于测试：读取目录树当前可视区域纵向滚动偏移
    var treeScrollOffsetY: CGFloat {
        treeScrollView.contentView.bounds.origin.y
    }

    /// 用于测试：模拟用户将目录树滚动到指定纵向偏移
    func scrollTreeToOffsetY(_ y: CGFloat) {
        treeScrollView.contentView.scroll(to: NSPoint(x: 0, y: y))
        treeScrollView.reflectScrolledClipView(treeScrollView.contentView)
    }

    private func syncQuickSelection() {
        isSyncingSelection = true
        defer { isSyncingSelection = false }
        let items = QuickAccessStore.shared.items
        if let idx = items.firstIndex(where: { $0.url == currentURL }) {
            quickTableView.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
        } else {
            quickTableView.deselectAll(nil)
        }
    }

    private func rebuildTreeRoots() {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        var nodes: [DirectoryTreeNode] = [
            DirectoryTreeNode(url: home, customTitle: "主目录 (\(home.lastPathComponent))"),
            DirectoryTreeNode(url: URL(fileURLWithPath: "/"), customTitle: "Macintosh HD")
        ]
        let volumesURL = URL(fileURLWithPath: "/Volumes")
        if let vols = try? FileManager.default.contentsOfDirectory(
            at: volumesURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for vol in vols.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                if vol.standardizedFileURL.path != "/" {
                    nodes.append(DirectoryTreeNode(url: vol.standardizedFileURL, customTitle: vol.lastPathComponent))
                }
            }
        }
        rootNodes = nodes
        outlineView.reloadData()
        if let first = rootNodes.first {
            outlineView.expandItem(first)
        }
    }

    private func revealInDirectoryTree(_ targetURL: URL) {
        let targetPath = targetURL.standardizedFileURL.path
        guard let root = rootNodes.first(where: { targetPath == $0.url.path || targetPath.hasPrefix($0.url.path + "/") })
            ?? rootNodes.first(where: { $0.url.path == "/" }) else {
            return
        }

        var currentNode = root
        if !outlineView.isItemExpanded(currentNode) {
            outlineView.expandItem(currentNode)
        }

        if targetPath != currentNode.url.path {
            let relative = targetPath.dropFirst(currentNode.url.path == "/" ? 1 : currentNode.url.path.count + 1)
            let parts = relative.split(separator: "/").map(String.init)
            for part in parts {
                let children = currentNode.loadChildrenIfNeeded()
                guard let next = children.first(where: { $0.url.lastPathComponent == part }) else { break }
                if !outlineView.isItemExpanded(currentNode) {
                    outlineView.expandItem(currentNode)
                }
                currentNode = next
            }
        }

        let row = outlineView.row(forItem: currentNode)
        if row >= 0 {
            isSyncingSelection = true
            outlineView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            isSyncingSelection = false

            let rowRect = outlineView.rect(ofRow: row)
            let visibleRect = treeScrollView.documentVisibleRect
            if SidebarTreeScrollPolicy.shouldScrollRowToVisible(
                rowRect: rowRect,
                visibleRect: visibleRect,
                triggeredByTreeSelection: false
            ) {
                treeScrollCallCount += 1
                outlineView.scrollRowToVisible(row)
            }
        }
    }

    // MARK: - Menus (NSMenuDelegate)

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        if menu === quickContextMenu {
            let row = quickTableView.clickedRow
            let items = QuickAccessStore.shared.items
            guard row >= 0 && row < items.count else { return }
            let pinned = items[row]
            let context = SidebarMenuContext(
                url: pinned.url,
                displayName: pinned.displayName,
                source: .quickAccess,
                exists: pinned.exists,
                isPinned: true
            )
            let nodes = ContextMenuPlanner.buildSidebarMenu(context: context)
            ContextMenuRenderer.populate(menu: menu, with: nodes) { [weak self] action in
                self?.handleSidebarMenuAction(action, url: pinned.url, pinnedID: pinned.id)
            }
        } else if menu === treeContextMenu {
            let row = outlineView.clickedRow
            guard row >= 0, let node = outlineView.item(atRow: row) as? DirectoryTreeNode else { return }
            var isDir: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: node.url.path, isDirectory: &isDir) && isDir.boolValue
            let context = SidebarMenuContext(
                url: node.url,
                displayName: node.displayTitle,
                source: .directoryTree,
                exists: exists,
                isPinned: QuickAccessStore.shared.isPinned(node.url)
            )
            let nodes = ContextMenuPlanner.buildSidebarMenu(context: context)
            ContextMenuRenderer.populate(menu: menu, with: nodes) { [weak self] action in
                self?.handleSidebarMenuAction(action, url: node.url, pinnedID: nil)
            }
        }
    }

    private func handleSidebarMenuAction(_ action: ContextMenuActionID, url: URL, pinnedID: UUID?) {
        switch action {
        case .open:
            onSelectURL?(url)
        case .openInNewTab:
            onOpenInNewTab?(url)
        case .openInOtherPane:
            onOpenInOtherPane?(url)
        case .getInfo:
            onShowInfo?(url)
        case .revealInFinder:
            onRevealInFinder?(url)
        case .openTerminal:
            onOpenTerminal?(url)
        case .copyPath:
            onCopyPath?(url)
        case .compress:
            onCompress?(url)
        case .unpinQuickAccess:
            if let pinnedID {
                QuickAccessStore.shared.unpin(id: pinnedID)
            } else {
                QuickAccessStore.shared.unpin(url)
            }
        case .togglePin:
            if let onTogglePin {
                onTogglePin(url)
            } else {
                QuickAccessStore.shared.togglePin(url)
            }
        default:
            break
        }
    }

    @objc private func handlePinCurrent() {
        onPinCurrentDirectory?()
    }

    // MARK: - Quick Access NSTableViewDataSource / Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        QuickAccessStore.shared.items.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let items = QuickAccessStore.shared.items
        guard row >= 0 && row < items.count else { return nil }
        let pinned = items[row]
        let cellID = NSUserInterfaceItemIdentifier("QuickAccessCell")
        let cell = (tableView.makeView(withIdentifier: cellID, owner: self) as? QuickAccessCellView)
            ?? QuickAccessCellView(identifier: cellID)
        cell.configure(folder: pinned) {
            QuickAccessStore.shared.unpin(id: pinned.id)
        }
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isSyncingSelection else { return }
        guard let tv = notification.object as? NSTableView, tv === quickTableView else { return }
        let row = quickTableView.selectedRow
        let items = QuickAccessStore.shared.items
        guard row >= 0 && row < items.count else { return }
        let target = items[row]
        if target.url != currentURL {
            onSelectURL?(target.url)
        }
    }

    // 拖拽重排 & 拖入文件夹固定
    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        let pbItem = NSPasteboardItem()
        pbItem.setString(String(row), forType: .quickAccessIndex)
        return pbItem
    }

    func tableView(
        _ tableView: NSTableView,
        validateDrop info: NSDraggingInfo,
        proposedRow row: Int,
        proposedDropOperation dropOperation: NSTableView.DropOperation
    ) -> NSDragOperation {
        if info.draggingPasteboard.types?.contains(.quickAccessIndex) == true {
            tableView.setDropRow(row, dropOperation: .above)
            return .move
        }
        if info.draggingPasteboard.types?.contains(.fileURL) == true {
            tableView.setDropRow(row, dropOperation: .above)
            return .copy
        }
        return []
    }

    func tableView(
        _ tableView: NSTableView,
        acceptDrop info: NSDraggingInfo,
        row: Int,
        dropOperation: NSTableView.DropOperation
    ) -> Bool {
        if let str = info.draggingPasteboard.string(forType: .quickAccessIndex),
           let sourceRow = Int(str) {
            let dest = sourceRow < row ? row - 1 : row
            QuickAccessStore.shared.move(from: sourceRow, to: dest)
            return true
        }
        let readOptions: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        if let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: readOptions) as? [URL] {
            var pinnedAny = false
            for url in urls {
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                    QuickAccessStore.shared.pin(url)
                    pinnedAny = true
                }
            }
            return pinnedAny
        }
        return false
    }

    // MARK: - Directory Tree NSOutlineViewDataSource / Delegate

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let node = item as? DirectoryTreeNode else {
            return rootNodes.count
        }
        return node.loadChildrenIfNeeded().count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let node = item as? DirectoryTreeNode else {
            return rootNodes[index]
        }
        return node.loadChildrenIfNeeded()[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        guard let node = item as? DirectoryTreeNode else { return false }
        return node.hasSubdirectories()
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? DirectoryTreeNode else { return nil }
        let cellID = NSUserInterfaceItemIdentifier("TreeCell")
        let cell = (outlineView.makeView(withIdentifier: cellID, owner: self) as? NSTableCellView) ?? {
            let v = NSTableCellView()
            v.identifier = cellID
            let icon = NSImageView()
            icon.translatesAutoresizingMaskIntoConstraints = false
            let label = NSTextField(labelWithString: "")
            label.font = NSFont.systemFont(ofSize: 12)
            label.lineBreakMode = .byTruncatingTail
            label.translatesAutoresizingMaskIntoConstraints = false
            v.addSubview(icon)
            v.addSubview(label)
            v.imageView = icon
            v.textField = label
            NSLayoutConstraint.activate([
                icon.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 2),
                icon.centerYAnchor.constraint(equalTo: v.centerYAnchor),
                icon.widthAnchor.constraint(equalToConstant: 14),
                icon.heightAnchor.constraint(equalToConstant: 14),
                label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 5),
                label.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -4),
                label.centerYAnchor.constraint(equalTo: v.centerYAnchor)
            ])
            return v
        }()

        cell.textField?.stringValue = node.displayTitle
        cell.textField?.textColor = Theme.primaryText
        cell.imageView?.image = NSImage(systemSymbolName: node.symbolName, accessibilityDescription: nil)
        cell.imageView?.contentTintColor = Theme.secondaryText
        return cell
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !isSyncingSelection else { return }
        let row = outlineView.selectedRow
        guard row >= 0, let node = outlineView.item(atRow: row) as? DirectoryTreeNode else { return }
        if node.url != currentURL {
            userSelectedTreeURL = node.url.standardizedFileURL
            onSelectURL?(node.url)
        }
    }
}

@MainActor
private final class SidebarSplitView: NSSplitView {
    override var dividerThickness: CGFloat {
        SidebarSplitLayoutPolicy.dividerThickness
    }

    override func drawDivider(in rect: NSRect) {
        // 柔和全宽分隔线 + 居中微弱拖拽指示条，适配明暗主题
        Theme.border.setFill()
        let horizontalInset: CGFloat = 10
        let lineWidth = max(0, rect.width - horizontalInset * 2)
        let lineRect = NSRect(
            x: rect.minX + horizontalInset,
            y: rect.midY - 0.5,
            width: lineWidth,
            height: 1
        )
        lineRect.fill()

        let handleWidth: CGFloat = min(28, lineWidth)
        let handleHeight: CGFloat = 3
        let handleRect = NSRect(
            x: rect.midX - handleWidth / 2,
            y: rect.midY - handleHeight / 2,
            width: handleWidth,
            height: handleHeight
        )
        Theme.mutedText.withAlphaComponent(0.28).setFill()
        NSBezierPath(roundedRect: handleRect, xRadius: 1.5, yRadius: 1.5).fill()
    }
}

@MainActor
private final class QuickAccessCellView: NSTableCellView {
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let removeButton = NSButton()
    private var onRemove: (() -> Void)?
    private var trackingAreaRef: NSTrackingArea?

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        iconView.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = NSFont.systemFont(ofSize: 12.5)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        removeButton.isBordered = false
        removeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "移除")
        removeButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 9, weight: .semibold)
        removeButton.contentTintColor = Theme.mutedText
        removeButton.isHidden = true
        removeButton.target = self
        removeButton.action = #selector(handleRemove)
        removeButton.translatesAutoresizingMaskIntoConstraints = false

        addSubview(iconView)
        addSubview(titleLabel)
        addSubview(removeButton)

        NSLayoutConstraint.activate([
            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 15),
            iconView.heightAnchor.constraint(equalToConstant: 15),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 7),
            titleLabel.trailingAnchor.constraint(equalTo: removeButton.leadingAnchor, constant: -4),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            removeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            removeButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            removeButton.widthAnchor.constraint(equalToConstant: 16),
            removeButton.heightAnchor.constraint(equalToConstant: 16)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(folder: PinnedFolder, onRemove: @escaping () -> Void) {
        self.onRemove = onRemove
        let exists = folder.exists
        titleLabel.stringValue = exists ? folder.displayName : "\(folder.displayName)（失效）"
        titleLabel.textColor = exists ? Theme.primaryText : Theme.mutedText
        iconView.image = NSImage(
            systemSymbolName: exists ? "star.fill" : "exclamationmark.triangle",
            accessibilityDescription: nil
        )
        iconView.contentTintColor = exists ? Theme.pinColor : Theme.mutedText
        toolTip = folder.path
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        removeButton.isHidden = false
    }

    override func mouseExited(with event: NSEvent) {
        removeButton.isHidden = true
    }

    @objc private func handleRemove() {
        onRemove?()
    }
}

private final class DirectoryTreeNode {
    let url: URL
    let customTitle: String?
    private var cachedChildren: [DirectoryTreeNode]?

    init(url: URL, customTitle: String? = nil) {
        self.url = url.standardizedFileURL
        self.customTitle = customTitle
    }

    var displayTitle: String {
        customTitle ?? (url.path == "/" ? "Macintosh HD" : url.lastPathComponent)
    }

    var symbolName: String {
        if url.path == "/" { return "internaldrive" }
        if url.path == FileManager.default.homeDirectoryForCurrentUser.path { return "house" }
        if url.deletingLastPathComponent().path == "/Volumes" { return "externaldrive" }
        return "folder"
    }

    func hasSubdirectories() -> Bool {
        if let cachedChildren {
            return !cachedChildren.isEmpty
        }
        // 懒加载：避免展开主目录时提前扫描 ~/Desktop、~/Documents 等受保护目录触发 TCC 权限弹窗或卡顿
        return true
    }

    func loadChildrenIfNeeded() -> [DirectoryTreeNode] {
        if let cachedChildren {
            return cachedChildren
        }
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
            options: [.skipsHiddenFiles]
        ) else {
            cachedChildren = []
            return []
        }

        let dirs = urls.compactMap { childURL -> DirectoryTreeNode? in
            let vals = try? childURL.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            guard (vals?.isDirectory ?? false), !(vals?.isPackage ?? false) else { return nil }
            return DirectoryTreeNode(url: childURL)
        }.sorted { $0.displayTitle.localizedStandardCompare($1.displayTitle) == .orderedAscending }

        cachedChildren = dirs
        return dirs
    }
}
