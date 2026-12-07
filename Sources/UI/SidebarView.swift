import AppKit

private extension NSPasteboard.PasteboardType {
    static let quickAccessIndex = NSPasteboard.PasteboardType("com.macfilewindows.quickaccess.index")
}

@MainActor
final class SidebarView: NSView, NSTableViewDataSource, NSTableViewDelegate, NSOutlineViewDataSource, NSOutlineViewDelegate {
    var onSelectURL: ((URL) -> Void)?
    var onOpenInNewTab: ((URL) -> Void)?
    var onPinCurrentDirectory: (() -> Void)?

    private let quickHeaderView = NSView()
    private let pinCurrentButton = NSButton()
    private let quickScrollView = NSScrollView()
    private let quickTableView = NSTableView()

    private let dividerView = NSView()
    private let treeHeaderLabel = NSTextField(labelWithString: "目录树")
    private let treeScrollView = NSScrollView()
    private let outlineView = NSOutlineView()

    private var currentURL: URL = FileManager.default.homeDirectoryForCurrentUser
    private var rootNodes: [DirectoryTreeNode] = []
    private var quickAccessObserver: NSObjectProtocol?

    override init(frame frameRect: NSRect) {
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
        quickTableView.menu = buildQuickAccessMenu()

        let quickCol = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("quickCol"))
        quickCol.resizingMask = .autoresizingMask
        quickTableView.addTableColumn(quickCol)

        quickScrollView.documentView = quickTableView
        quickScrollView.drawsBackground = false
        quickScrollView.hasVerticalScroller = true
        quickScrollView.autohidesScrollers = true
        quickScrollView.borderType = .noBorder
        quickScrollView.translatesAutoresizingMaskIntoConstraints = false

        // 分割线
        dividerView.wantsLayer = true
        dividerView.layer?.backgroundColor = Theme.border.cgColor
        dividerView.translatesAutoresizingMaskIntoConstraints = false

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
        outlineView.menu = buildTreeMenu()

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

        addSubview(quickHeaderView)
        addSubview(quickScrollView)
        addSubview(dividerView)
        addSubview(treeHeaderLabel)
        addSubview(treeScrollView)

        NSLayoutConstraint.activate([
            quickHeaderView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            quickHeaderView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            quickHeaderView.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            quickHeaderView.heightAnchor.constraint(equalToConstant: 20),

            quickTitle.leadingAnchor.constraint(equalTo: quickHeaderView.leadingAnchor),
            quickTitle.centerYAnchor.constraint(equalTo: quickHeaderView.centerYAnchor),

            pinCurrentButton.trailingAnchor.constraint(equalTo: quickHeaderView.trailingAnchor),
            pinCurrentButton.centerYAnchor.constraint(equalTo: quickHeaderView.centerYAnchor),

            quickScrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            quickScrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            quickScrollView.topAnchor.constraint(equalTo: quickHeaderView.bottomAnchor, constant: 4),
            quickScrollView.heightAnchor.constraint(equalToConstant: 196),

            dividerView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            dividerView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            dividerView.topAnchor.constraint(equalTo: quickScrollView.bottomAnchor, constant: 4),
            dividerView.heightAnchor.constraint(equalToConstant: 1),

            treeHeaderLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            treeHeaderLabel.topAnchor.constraint(equalTo: dividerView.bottomAnchor, constant: 8),

            treeScrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            treeScrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            treeScrollView.topAnchor.constraint(equalTo: treeHeaderLabel.bottomAnchor, constant: 4),
            treeScrollView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6)
        ])
    }

    override func updateLayer() {
        super.updateLayer()
        layer?.backgroundColor = Theme.sidebarBackground.cgColor
        dividerView.layer?.backgroundColor = Theme.border.cgColor
    }

    func reloadQuickAccess() {
        quickTableView.reloadData()
        syncQuickSelection()
    }

    func updateActiveURL(_ url: URL) {
        currentURL = url.standardizedFileURL
        syncQuickSelection()
        revealInDirectoryTree(currentURL)
    }

    private func syncQuickSelection() {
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
        outlineView.expandItem(currentNode)

        if targetPath != currentNode.url.path {
            let relative = targetPath.dropFirst(currentNode.url.path == "/" ? 1 : currentNode.url.path.count + 1)
            let parts = relative.split(separator: "/").map(String.init)
            for part in parts {
                let children = currentNode.loadChildrenIfNeeded()
                guard let next = children.first(where: { $0.url.lastPathComponent == part }) else { break }
                outlineView.expandItem(currentNode)
                currentNode = next
            }
        }

        let row = outlineView.row(forItem: currentNode)
        if row >= 0 {
            outlineView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            outlineView.scrollRowToVisible(row)
        }
    }

    // MARK: - Menus

    private func buildQuickAccessMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: "在新标签页打开", action: #selector(quickMenuOpenInNewTab), keyEquivalent: "").target = self
        menu.addItem(withTitle: "从快速访问取消固定", action: #selector(quickMenuUnpin), keyEquivalent: "").target = self
        return menu
    }

    private func buildTreeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: "在新标签页打开", action: #selector(treeMenuOpenInNewTab), keyEquivalent: "").target = self
        menu.addItem(withTitle: "固定到快速访问 / 取消固定", action: #selector(treeMenuTogglePin), keyEquivalent: "").target = self
        return menu
    }

    @objc private func handlePinCurrent() {
        onPinCurrentDirectory?()
    }

    @objc private func quickMenuOpenInNewTab() {
        let row = quickTableView.clickedRow
        let items = QuickAccessStore.shared.items
        guard row >= 0 && row < items.count else { return }
        onOpenInNewTab?(items[row].url)
    }

    @objc private func quickMenuUnpin() {
        let row = quickTableView.clickedRow
        let items = QuickAccessStore.shared.items
        guard row >= 0 && row < items.count else { return }
        QuickAccessStore.shared.unpin(id: items[row].id)
    }

    @objc private func treeMenuOpenInNewTab() {
        let row = outlineView.clickedRow
        guard row >= 0, let node = outlineView.item(atRow: row) as? DirectoryTreeNode else { return }
        onOpenInNewTab?(node.url)
    }

    @objc private func treeMenuTogglePin() {
        let row = outlineView.clickedRow
        guard row >= 0, let node = outlineView.item(atRow: row) as? DirectoryTreeNode else { return }
        QuickAccessStore.shared.togglePin(node.url)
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
        let row = outlineView.selectedRow
        guard row >= 0, let node = outlineView.item(atRow: row) as? DirectoryTreeNode else { return }
        if node.url != currentURL {
            onSelectURL?(node.url)
        }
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
