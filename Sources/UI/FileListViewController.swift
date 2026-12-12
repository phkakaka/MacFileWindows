import AppKit

struct FileListActions {
    var onBecomeActive: (() -> Void)?
    var onOpenItem: ((FileItem) -> Void)?
    var onOpenItems: (([FileItem]) -> Void)?
    var onOpenWithApp: (([URL], URL) -> Void)?
    var onOpenWithOtherApp: (([URL]) -> Void)?
    var onOpenInNewTab: ((URL) -> Void)?
    var onOpenInOtherPane: ((URL) -> Void)?
    var onSelectionChanged: (([FileItem]) -> Void)?
    var onSortChanged: ((FileSortDescriptor) -> Void)?
    var onGoUp: (() -> Void)?
    var onQuickLook: (([FileItem]) -> Void)?
    var onShowInfo: (([URL]) -> Void)?
    var onRevealInFinder: (([URL]) -> Void)?
    var onOpenFolderInFinder: ((URL) -> Void)?
    var onRenameCommit: ((FileItem, String) -> Void)?
    var onRenameCancel: (() -> Void)?
    var onCut: (([FileItem]) -> Void)?
    var onCopy: (([FileItem]) -> Void)?
    var onPaste: (() -> Void)?
    var onPasteIntoFolder: ((URL) -> Void)?
    var onDuplicate: (([FileItem]) -> Void)?
    var onCompress: (([URL], URL) -> Void)?
    var onExtract: (([URL], URL) -> Void)?
    var onTrash: (([FileItem]) -> Void)?
    var onDeleteImmediately: (([FileItem]) -> Void)?
    var onNewFolder: (() -> Void)?
    var onNewTextFile: (() -> Void)?
    var onNewMarkdownFile: (() -> Void)?
    var onTogglePin: ((URL) -> Void)?
    var onCopyPath: (([URL]) -> Void)?
    var onCopyName: (([FileItem]) -> Void)?
    var onOpenTerminal: ((URL) -> Void)?
    var onToggleHiddenFiles: (() -> Void)?
    var onRefresh: (() -> Void)?
    var isShowingHiddenFiles: (() -> Bool)?
    var onDropFiles: (([URL], URL, Bool) -> Void)? // (sources, destinationDir, isMove)
}

@MainActor
final class FileListViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
    var actions = FileListActions()

    private let miniHeaderBar = NSView()
    private let miniPathLabel = NSTextField(labelWithString: "")
    private let focusIndicatorBar = NSView()
    private let scrollView = NSScrollView()
    private let tableView = ExplorerTableView()
    private let emptyLabel = NSTextField(labelWithString: "")
    private var miniHeaderHeightConstraint: NSLayoutConstraint?

    private var currentDirectoryURL: URL = FileManager.default.homeDirectoryForCurrentUser
    private var items: [FileItem] = []
    private var sortDescriptor: FileSortDescriptor = .default
    private var isSearchResultMode: Bool = false
    private var isUpdatingContent: Bool = false
    private(set) var isInlineRenaming: Bool = false
    private var clipboardObserver: NSObjectProtocol?
    private var lastContextMenuRow: Int = -1

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy/MM/dd HH:mm"
        return df
    }()

    private enum ColumnID {
        static let name = NSUserInterfaceItemIdentifier("name")
        static let dateModified = NSUserInterfaceItemIdentifier("dateModified")
        static let kind = NSUserInterfaceItemIdentifier("kind")
        static let size = NSUserInterfaceItemIdentifier("size")
    }

    override func loadView() {
        let container = NSView()
        container.wantsLayer = true
        container.layer?.backgroundColor = Theme.windowBackground.cgColor
        self.view = container
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        setupUI()

        clipboardObserver = NotificationCenter.default.addObserver(
            forName: ClipboardManager.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshCutVisualState()
            }
        }
    }

    deinit {
        if let obs = clipboardObserver {
            NotificationCenter.default.removeObserver(obs)
        }
    }

    private func setupUI() {
        // 双栏迷你路径条（单栏时高度为 0 隐藏）
        miniHeaderBar.wantsLayer = true
        miniHeaderBar.layer?.backgroundColor = Theme.toolbarBackground.cgColor
        miniHeaderBar.translatesAutoresizingMaskIntoConstraints = false

        focusIndicatorBar.wantsLayer = true
        focusIndicatorBar.layer?.backgroundColor = Theme.accent.cgColor
        focusIndicatorBar.translatesAutoresizingMaskIntoConstraints = false

        miniPathLabel.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        miniPathLabel.textColor = Theme.secondaryText
        miniPathLabel.lineBreakMode = .byTruncatingMiddle
        miniPathLabel.translatesAutoresizingMaskIntoConstraints = false

        miniHeaderBar.addSubview(focusIndicatorBar)
        miniHeaderBar.addSubview(miniPathLabel)

        // NSTableView
        tableView.style = .plain
        tableView.usesAlternatingRowBackgroundColors = false
        tableView.rowHeight = Theme.Layout.listRowHeight
        tableView.intercellSpacing = NSSize(width: 8, height: 0)
        tableView.allowsMultipleSelection = true
        tableView.allowsEmptySelection = true
        tableView.allowsColumnReordering = true
        tableView.allowsColumnResizing = true
        tableView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        tableView.gridStyleMask = []
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(handleDoubleClick)
        tableView.registerForDraggedTypes([.fileURL])
        tableView.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
        tableView.setDraggingSourceOperationMask([.copy, .move], forLocal: false)

        let contextMenu = NSMenu()
        contextMenu.delegate = self
        tableView.menu = contextMenu

        tableView.onMouseDownActivate = { [weak self] in self?.actions.onBecomeActive?() }
        tableView.onReturnKey = { [weak self] in self?.openPrimarySelectedItem() }
        tableView.onBackspaceKey = { [weak self] in self?.actions.onGoUp?() }
        tableView.onRenameKey = { [weak self] in self?.beginRenameSelectedItem() }
        tableView.onSpaceKey = { [weak self] in
            guard let self else { return }
            self.actions.onQuickLook?(self.selectedItems())
        }
        tableView.onTrashKey = { [weak self] in
            guard let self else { return }
            let sel = self.selectedItems()
            if !sel.isEmpty { self.actions.onTrash?(sel) }
        }
        tableView.onCutKey = { [weak self] in
            guard let self else { return }
            let sel = self.selectedItems()
            if !sel.isEmpty { self.actions.onCut?(sel) }
        }
        tableView.onCopyKey = { [weak self] in
            guard let self else { return }
            let sel = self.selectedItems()
            if !sel.isEmpty { self.actions.onCopy?(sel) }
        }
        tableView.onPasteKey = { [weak self] in self?.actions.onPaste?() }

        let nameCol = NSTableColumn(identifier: ColumnID.name)
        nameCol.title = "名称"
        nameCol.width = 320
        nameCol.minWidth = 150
        nameCol.sortDescriptorPrototype = NSSortDescriptor(key: FileSortColumn.name.rawValue, ascending: true)

        let dateCol = NSTableColumn(identifier: ColumnID.dateModified)
        dateCol.title = "修改日期"
        dateCol.width = 132
        dateCol.minWidth = 100
        dateCol.sortDescriptorPrototype = NSSortDescriptor(key: FileSortColumn.dateModified.rawValue, ascending: false)

        let kindCol = NSTableColumn(identifier: ColumnID.kind)
        kindCol.title = "类型"
        kindCol.width = 116
        kindCol.minWidth = 76
        kindCol.sortDescriptorPrototype = NSSortDescriptor(key: FileSortColumn.kind.rawValue, ascending: true)

        let sizeCol = NSTableColumn(identifier: ColumnID.size)
        sizeCol.title = "大小"
        sizeCol.width = 84
        sizeCol.minWidth = 64
        sizeCol.headerCell.alignment = .right
        sizeCol.sortDescriptorPrototype = NSSortDescriptor(key: FileSortColumn.size.rawValue, ascending: false)

        tableView.addTableColumn(nameCol)
        tableView.addTableColumn(dateCol)
        tableView.addTableColumn(kindCol)
        tableView.addTableColumn(sizeCol)

        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = Theme.windowBackground
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        emptyLabel.font = NSFont.systemFont(ofSize: 13)
        emptyLabel.textColor = Theme.mutedText
        emptyLabel.alignment = .center
        emptyLabel.isHidden = true
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(miniHeaderBar)
        view.addSubview(scrollView)
        view.addSubview(emptyLabel)

        let heightConstraint = miniHeaderBar.heightAnchor.constraint(equalToConstant: 0)
        miniHeaderHeightConstraint = heightConstraint

        NSLayoutConstraint.activate([
            miniHeaderBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            miniHeaderBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            miniHeaderBar.topAnchor.constraint(equalTo: view.topAnchor),
            heightConstraint,

            focusIndicatorBar.leadingAnchor.constraint(equalTo: miniHeaderBar.leadingAnchor),
            focusIndicatorBar.trailingAnchor.constraint(equalTo: miniHeaderBar.trailingAnchor),
            focusIndicatorBar.topAnchor.constraint(equalTo: miniHeaderBar.topAnchor),
            focusIndicatorBar.heightAnchor.constraint(equalToConstant: 2),

            miniPathLabel.leadingAnchor.constraint(equalTo: miniHeaderBar.leadingAnchor, constant: 10),
            miniPathLabel.trailingAnchor.constraint(equalTo: miniHeaderBar.trailingAnchor, constant: -10),
            miniPathLabel.centerYAnchor.constraint(equalTo: miniHeaderBar.centerYAnchor, constant: 1),

            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: miniHeaderBar.bottomAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            emptyLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            emptyLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
    }

    func setDualPaneHeader(visible: Bool, isActive: Bool, path: String) {
        miniHeaderHeightConstraint?.constant = visible ? 24 : 0
        miniHeaderBar.isHidden = !visible
        focusIndicatorBar.isHidden = !isActive
        miniPathLabel.stringValue = path
        miniPathLabel.textColor = isActive ? Theme.primaryText : Theme.mutedText
    }

    func focusTable() {
        view.window?.makeFirstResponder(tableView)
    }

    static func resolveSelectionIndexes(
        in items: [FileItem],
        revealURL: URL?,
        preservedURLs: Set<URL>
    ) -> (indexes: IndexSet, revealRow: Int?) {
        if let revealURL {
            let normalizedRevealPath = DirectoryWatcher.normalizePath(revealURL.standardizedFileURL.path)
            if let row = items.firstIndex(where: { DirectoryWatcher.normalizePath($0.url.standardizedFileURL.path) == normalizedRevealPath }) {
                return (IndexSet(integer: row), row)
            }
        }
        guard !preservedURLs.isEmpty else {
            return (IndexSet(), nil)
        }
        let normalizedPaths = Set(preservedURLs.map { DirectoryWatcher.normalizePath($0.standardizedFileURL.path) })
        var indexes = IndexSet()
        for (index, item) in items.enumerated()
            where normalizedPaths.contains(DirectoryWatcher.normalizePath(item.url.standardizedFileURL.path)) {
            indexes.insert(index)
        }
        return (indexes, nil)
    }

    func selectItems(urls: Set<URL>) {
        let resolution = Self.resolveSelectionIndexes(in: items, revealURL: nil, preservedURLs: urls)
        if !resolution.indexes.isEmpty {
            tableView.selectRowIndexes(resolution.indexes, byExtendingSelection: false)
        } else {
            tableView.deselectAll(nil)
        }
    }

    func update(
        directoryURL: URL,
        items: [FileItem],
        sortDescriptor: FileSortDescriptor,
        isSearchResultMode: Bool = false,
        emptyMessage: String? = nil,
        revealURL: URL? = nil,
        flashReveal: Bool = false,
        selectedURLs: Set<URL>? = nil
    ) {
        let previousDirectoryURL = self.currentDirectoryURL
        let normalizedDirectoryURL = directoryURL.standardizedFileURL
        let urlsToPreserve: Set<URL>
        if let selectedURLs {
            urlsToPreserve = selectedURLs
        } else if previousDirectoryURL == normalizedDirectoryURL {
            urlsToPreserve = Set(selectedItems().map(\.url))
        } else {
            urlsToPreserve = []
        }

        isUpdatingContent = true
        self.currentDirectoryURL = normalizedDirectoryURL
        self.items = items
        self.sortDescriptor = sortDescriptor
        self.isSearchResultMode = isSearchResultMode

        if let kindCol = tableView.tableColumn(withIdentifier: ColumnID.kind) {
            kindCol.title = isSearchResultMode ? "所在路径" : "类型"
        }

        tableView.reloadData()

        if items.isEmpty {
            emptyLabel.stringValue = emptyMessage ?? "此文件夹为空"
            emptyLabel.isHidden = false
        } else {
            emptyLabel.isHidden = true
        }

        let resolution = Self.resolveSelectionIndexes(
            in: items,
            revealURL: revealURL,
            preservedURLs: urlsToPreserve
        )

        if !resolution.indexes.isEmpty {
            tableView.selectRowIndexes(resolution.indexes, byExtendingSelection: false)
            if let revealRow = resolution.revealRow {
                tableView.scrollRowToVisible(revealRow)
                if flashReveal {
                    flashRow(revealRow)
                }
            }
        } else {
            tableView.deselectAll(nil)
        }
        isUpdatingContent = false

        actions.onSelectionChanged?(selectedItems())
    }

    func selectedItems() -> [FileItem] {
        tableView.selectedRowIndexes.compactMap { idx in
            guard idx >= 0 && idx < items.count else { return nil }
            return items[idx]
        }
    }

    /// Windows 风格行内重命名（文件自动仅全选扩展名之前的 basename）
    func beginRenameSelectedItem() {
        let row = tableView.selectedRow
        guard row >= 0 && row < items.count else { return }
        let item = items[row]
        tableView.scrollRowToVisible(row)
        guard let cell = tableView.view(atColumn: 0, row: row, makeIfNecessary: true) as? FileNameCellView else {
            return
        }
        isInlineRenaming = true
        cell.beginInlineRename(
            item: item,
            onCommit: { [weak self] newName in
                self?.isInlineRenaming = false
                self?.actions.onRenameCommit?(item, newName)
            },
            onCancel: { [weak self] in
                self?.isInlineRenaming = false
                self?.actions.onRenameCancel?()
            }
        )
    }

    private func refreshCutVisualState() {
        let visibleRows = tableView.rows(in: tableView.visibleRect)
        guard visibleRows.length > 0 else { return }
        tableView.reloadData(
            forRowIndexes: IndexSet(integersIn: visibleRows.location..<(visibleRows.location + visibleRows.length)),
            columnIndexes: IndexSet(integersIn: 0..<tableView.numberOfColumns)
        )
    }

    private func flashRow(_ row: Int) {
        DispatchQueue.main.async { [weak self] in
            guard let self, let rowView = self.tableView.rowView(atRow: row, makeIfNecessary: false) else { return }
            rowView.wantsLayer = true
            let anim = CABasicAnimation(keyPath: "backgroundColor")
            anim.fromValue = Theme.accent.withAlphaComponent(0.32).cgColor
            anim.toValue = NSColor.clear.cgColor
            anim.duration = 0.65
            rowView.layer?.add(anim, forKey: "revealFlash")
        }
    }

    private func openPrimarySelectedItem() {
        guard let first = selectedItems().first else { return }
        actions.onOpenItem?(first)
    }

    @objc private func handleDoubleClick() {
        let clicked = tableView.clickedRow
        guard clicked >= 0 && clicked < items.count else { return }
        actions.onOpenItem?(items[clicked])
    }

    // MARK: - Context Menu (NSMenuDelegate)

    func menuNeedsUpdate(_ menu: NSMenu) {
        actions.onBecomeActive?()

        let clickedRow = tableView.clickedRow
        lastContextMenuRow = clickedRow
        let targetItems: [FileItem]
        if clickedRow >= 0 && clickedRow < items.count {
            if !tableView.selectedRowIndexes.contains(clickedRow) {
                tableView.selectRowIndexes(IndexSet(integer: clickedRow), byExtendingSelection: false)
            }
            targetItems = selectedItems()
        } else {
            targetItems = []
        }

        let hasPasteboardFiles = !ClipboardManager.shared.currentPastePayload().urls.isEmpty

        if targetItems.isEmpty {
            let context = FileListEmptyMenuContext(
                currentDirectory: currentDirectoryURL,
                hasPasteboardFiles: hasPasteboardFiles,
                isPinned: QuickAccessStore.shared.isPinned(currentDirectoryURL),
                sortDescriptor: sortDescriptor,
                showHiddenFiles: actions.isShowingHiddenFiles?() ?? false
            )
            let nodes = ContextMenuPlanner.buildEmptyAreaMenu(context: context)
            ContextMenuRenderer.populate(menu: menu, with: nodes) { [weak self] action in
                self?.handleEmptyAreaMenuAction(action)
            }
        } else {
            let primary = targetItems[0]
            let isSingleFolder = targetItems.count == 1 && primary.isFolderForSorting
            let openWithApps: [OpenWithAppInfo] = (targetItems.count == 1 && !primary.isFolderForSorting)
                ? FileSystemService.shared.openWithApplications(for: primary.url)
                : []

            let context = FileListItemsMenuContext(
                selectedItems: targetItems,
                currentDirectory: currentDirectoryURL,
                hasPasteboardFiles: hasPasteboardFiles,
                isPinned: isSingleFolder ? QuickAccessStore.shared.isPinned(primary.url) : false,
                openWithApps: openWithApps
            )
            let nodes = ContextMenuPlanner.buildItemsMenu(context: context)
            ContextMenuRenderer.populate(menu: menu, with: nodes) { [weak self] action in
                self?.handleItemsMenuAction(action, targetItems: targetItems)
            }
        }
    }

    private func handleEmptyAreaMenuAction(_ action: ContextMenuActionID) {
        switch action {
        case .newFolder:
            actions.onNewFolder?()
        case .newTextFile:
            actions.onNewTextFile?()
        case .newMarkdownFile:
            actions.onNewMarkdownFile?()
        case .paste:
            actions.onPaste?()
        case .sortByColumn(let column):
            var updated = sortDescriptor
            updated.column = column
            if updated != sortDescriptor {
                sortDescriptor = updated
                actions.onSortChanged?(updated)
            }
        case .sortDirection(let ascending):
            var updated = sortDescriptor
            updated.ascending = ascending
            if updated != sortDescriptor {
                sortDescriptor = updated
                actions.onSortChanged?(updated)
            }
        case .toggleHiddenFiles:
            actions.onToggleHiddenFiles?()
        case .refresh:
            actions.onRefresh?()
        case .getInfo:
            actions.onShowInfo?([currentDirectoryURL])
        case .openInFinder:
            actions.onOpenFolderInFinder?(currentDirectoryURL)
        case .openTerminal:
            actions.onOpenTerminal?(currentDirectoryURL)
        case .togglePin:
            actions.onTogglePin?(currentDirectoryURL)
        case .copyPath:
            actions.onCopyPath?([currentDirectoryURL])
        default:
            break
        }
    }

    private func handleItemsMenuAction(_ action: ContextMenuActionID, targetItems: [FileItem]) {
        guard !targetItems.isEmpty else { return }
        let primary = targetItems[0]
        let urls = targetItems.map(\.url)

        switch action {
        case .open:
            if targetItems.count == 1 {
                actions.onOpenItem?(primary)
            } else if let onOpenItems = actions.onOpenItems {
                onOpenItems(targetItems)
            } else {
                actions.onOpenItem?(primary)
            }
        case .openWithApp(let appURL):
            actions.onOpenWithApp?(urls, appURL)
        case .openWithOther:
            actions.onOpenWithOtherApp?(urls)
        case .openInNewTab:
            if primary.isFolderForSorting {
                actions.onOpenInNewTab?(primary.url)
            }
        case .openInOtherPane:
            if primary.isFolderForSorting {
                actions.onOpenInOtherPane?(primary.url)
            }
        case .quickLook:
            actions.onQuickLook?(targetItems)
        case .getInfo:
            actions.onShowInfo?(urls)
        case .revealInFinder:
            actions.onRevealInFinder?(urls)
        case .openTerminal:
            let dir = (targetItems.count == 1 && primary.isFolderForSorting)
                ? primary.url
                : primary.url.deletingLastPathComponent()
            actions.onOpenTerminal?(dir)
        case .togglePin:
            if primary.isFolderForSorting {
                actions.onTogglePin?(primary.url)
            }
        case .cut:
            actions.onCut?(targetItems)
        case .copy:
            actions.onCopy?(targetItems)
        case .pasteIntoFolder:
            if primary.isFolderForSorting {
                actions.onPasteIntoFolder?(primary.url)
            }
        case .duplicate:
            actions.onDuplicate?(targetItems)
        case .compress:
            let destDir = isSearchResultMode
                ? primary.url.deletingLastPathComponent()
                : currentDirectoryURL
            actions.onCompress?(urls, destDir)
        case .extract:
            let destDir = isSearchResultMode
                ? primary.url.deletingLastPathComponent()
                : currentDirectoryURL
            actions.onExtract?(urls, destDir)
        case .rename:
            beginRenameSelectedItem()
        case .copyPath:
            actions.onCopyPath?(urls)
        case .copyName:
            actions.onCopyName?(targetItems)
        case .share:
            presentSharePicker(for: urls)
        case .moveToTrash:
            actions.onTrash?(targetItems)
        case .deleteImmediately:
            actions.onDeleteImmediately?(targetItems)
        default:
            break
        }
    }

    private func presentSharePicker(for urls: [URL]) {
        guard !urls.isEmpty else { return }
        let picker = NSSharingServicePicker(items: urls)
        let anchorRow = (lastContextMenuRow >= 0 && lastContextMenuRow < items.count)
            ? lastContextMenuRow
            : tableView.selectedRow
        let anchorRect: NSRect
        if anchorRow >= 0 && anchorRow < items.count {
            let rowRect = tableView.rect(ofRow: anchorRow)
            anchorRect = NSRect(
                x: min(rowRect.minX + 180, max(rowRect.minX + 24, rowRect.midX)),
                y: rowRect.midY,
                width: 1,
                height: 1
            )
        } else {
            anchorRect = NSRect(x: tableView.bounds.midX, y: tableView.bounds.midY, width: 1, height: 1)
        }
        picker.show(relativeTo: anchorRect, of: tableView, preferredEdge: .maxY)
    }

    // MARK: - NSTableViewDataSource

    func numberOfRows(in tableView: NSTableView) -> Int {
        items.count
    }

    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        guard let first = tableView.sortDescriptors.first,
              let key = first.key,
              let column = FileSortColumn(rawValue: key) else { return }
        let updated = FileSortDescriptor(column: column, ascending: first.ascending)
        if updated != sortDescriptor {
            sortDescriptor = updated
            actions.onSortChanged?(updated)
        }
    }

    // Drag & Drop
    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard row >= 0 && row < items.count else { return nil }
        return items[row].url as NSURL
    }

    func tableView(
        _ tableView: NSTableView,
        validateDrop info: NSDraggingInfo,
        proposedRow row: Int,
        proposedDropOperation dropOperation: NSTableView.DropOperation
    ) -> NSDragOperation {
        guard !isSearchResultMode else { return [] }
        let readOptions: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        guard let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: readOptions) as? [URL],
              let firstSource = urls.first else {
            return []
        }

        // 若悬停在某文件夹行上则投放到该文件夹，否则投放到当前目录
        if dropOperation == .on, row >= 0, row < items.count, items[row].isFolderForSorting {
            // keep .on target
        } else {
            tableView.setDropRow(-1, dropOperation: .on)
        }

        let optionPressed = NSEvent.modifierFlags.contains(.option)
        if optionPressed {
            return .copy
        }
        return FileSystemService.shared.isSameVolume(firstSource, currentDirectoryURL) ? .move : .copy
    }

    func tableView(
        _ tableView: NSTableView,
        acceptDrop info: NSDraggingInfo,
        row: Int,
        dropOperation: NSTableView.DropOperation
    ) -> Bool {
        let readOptions: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        guard let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: readOptions) as? [URL],
              !urls.isEmpty else {
            return false
        }

        let targetDir: URL
        if dropOperation == .on, row >= 0, row < items.count, items[row].isFolderForSorting {
            targetDir = items[row].url
        } else {
            targetDir = currentDirectoryURL
        }

        let optionPressed = NSEvent.modifierFlags.contains(.option)
        let isMove = !optionPressed && FileSystemService.shared.isSameVolume(urls[0], targetDir)
        actions.onDropFiles?(urls, targetDir, isMove)
        return true
    }

    // MARK: - NSTableViewDelegate

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row >= 0 && row < items.count, let colID = tableColumn?.identifier else { return nil }
        let item = items[row]
        let isCut = ClipboardManager.shared.isCut(item.url)
        let rowAlpha: CGFloat = isCut ? 0.45 : (item.isHidden ? 0.6 : 1.0)

        switch colID {
        case ColumnID.name:
            let cellID = NSUserInterfaceItemIdentifier("NameCell")
            let cell = (tableView.makeView(withIdentifier: cellID, owner: self) as? FileNameCellView)
                ?? FileNameCellView(identifier: cellID)
            cell.configure(
                name: item.name,
                icon: FileSystemService.shared.icon(for: item.url),
                alpha: rowAlpha
            )
            return cell

        case ColumnID.dateModified:
            let text = item.dateModified.map { Self.dateFormatter.string(from: $0) } ?? "--"
            return makeTextCell(tableView: tableView, id: "DateCell", text: text, alignment: .left, color: Theme.secondaryText, alpha: rowAlpha)

        case ColumnID.kind:
            return makeTextCell(tableView: tableView, id: "KindCell", text: item.kindDescription, alignment: .left, color: Theme.secondaryText, alpha: rowAlpha)

        case ColumnID.size:
            return makeTextCell(tableView: tableView, id: "SizeCell", text: item.formattedSize, alignment: .right, color: Theme.secondaryText, alpha: rowAlpha)

        default:
            return nil
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isUpdatingContent else { return }
        actions.onSelectionChanged?(selectedItems())
    }

    private func makeTextCell(
        tableView: NSTableView,
        id: String,
        text: String,
        alignment: NSTextAlignment,
        color: NSColor,
        alpha: CGFloat
    ) -> NSTableCellView {
        let identifier = NSUserInterfaceItemIdentifier(id)
        if let existing = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView {
            existing.textField?.stringValue = text
            existing.textField?.alignment = alignment
            existing.textField?.textColor = color
            existing.textField?.alphaValue = alpha
            return existing
        }

        let cell = NSTableCellView()
        cell.identifier = identifier
        let label = NSTextField(labelWithString: text)
        label.font = NSFont.systemFont(ofSize: 12.5)
        label.textColor = color
        label.alphaValue = alpha
        label.alignment = alignment
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(label)
        cell.textField = label

        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }
}

@MainActor
private final class FileNameCellView: NSTableCellView, NSTextFieldDelegate {
    private let iconImageView = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")
    private var renameCallback: ((String) -> Void)?
    private var renameCancelCallback: (() -> Void)?
    private var originalName: String = ""

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        iconImageView.imageScaling = .scaleProportionallyDown
        iconImageView.translatesAutoresizingMaskIntoConstraints = false

        nameLabel.font = NSFont.systemFont(ofSize: 13)
        nameLabel.textColor = Theme.primaryText
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.isEditable = false
        nameLabel.isBordered = false
        nameLabel.drawsBackground = false
        nameLabel.delegate = self
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        addSubview(iconImageView)
        addSubview(nameLabel)
        self.imageView = iconImageView
        self.textField = nameLabel

        NSLayoutConstraint.activate([
            iconImageView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            iconImageView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconImageView.widthAnchor.constraint(equalToConstant: 18),
            iconImageView.heightAnchor.constraint(equalToConstant: 18),

            nameLabel.leadingAnchor.constraint(equalTo: iconImageView.trailingAnchor, constant: 8),
            nameLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            nameLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(name: String, icon: NSImage, alpha: CGFloat) {
        originalName = name
        nameLabel.stringValue = name
        nameLabel.isEditable = false
        nameLabel.isBezeled = false
        nameLabel.drawsBackground = false
        iconImageView.image = icon
        nameLabel.alphaValue = alpha
        iconImageView.alphaValue = alpha
    }

    func beginInlineRename(item: FileItem, onCommit: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
        self.renameCallback = onCommit
        self.renameCancelCallback = onCancel
        self.originalName = item.name
        nameLabel.isEditable = true
        nameLabel.isBezeled = true
        nameLabel.drawsBackground = true
        nameLabel.backgroundColor = Theme.inputBackground
        window?.makeFirstResponder(nameLabel)

        // Windows 风格细节：对文件仅全选扩展名之前的 basename
        if let editor = nameLabel.currentEditor() {
            let nsName = item.name as NSString
            if !item.isFolderForSorting {
                let ext = nsName.pathExtension
                if !ext.isEmpty && nsName.length > ext.count + 1 {
                    let baseLength = nsName.length - ext.count - 1
                    editor.selectedRange = NSRange(location: 0, length: baseLength)
                    return
                }
            }
            editor.selectAll(nil)
        }
    }

    private func finishEditing(commit: Bool) {
        let newValue = nameLabel.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        nameLabel.isEditable = false
        nameLabel.isBezeled = false
        nameLabel.drawsBackground = false

        let callback = renameCallback
        let cancelCallback = renameCancelCallback
        renameCallback = nil
        renameCancelCallback = nil

        if commit && !newValue.isEmpty && newValue != originalName {
            callback?(newValue)
        } else {
            nameLabel.stringValue = originalName
            cancelCallback?()
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            finishEditing(commit: true)
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            finishEditing(commit: false)
            return true
        }
        return false
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        if renameCallback != nil {
            finishEditing(commit: true)
        }
    }
}

@MainActor
private final class ExplorerTableView: NSTableView {
    var onMouseDownActivate: (() -> Void)?
    var onReturnKey: (() -> Void)?
    var onBackspaceKey: (() -> Void)?
    var onRenameKey: (() -> Void)?
    var onSpaceKey: (() -> Void)?
    var onTrashKey: (() -> Void)?
    var onCutKey: (() -> Void)?
    var onCopyKey: (() -> Void)?
    var onPasteKey: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        onMouseDownActivate?()
        super.mouseDown(with: event)
    }

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // F2 重命名（MacBook 有时会附带 .function 修饰键）
        if event.keyCode == 120 {
            onRenameKey?()
            return
        }

        // ⌥Enter 备用重命名
        if modifiers == .option && (event.keyCode == 36 || event.keyCode == 76) {
            onRenameKey?()
            return
        }

        // ⌘⌫ 移到废纸篓
        if modifiers == .command && event.keyCode == 51 {
            onTrashKey?()
            return
        }

        // ⌘X / ⌘C / ⌘V 文件操作
        if modifiers == .command, let chars = event.charactersIgnoringModifiers?.lowercased() {
            switch chars {
            case "x":
                onCutKey?()
                return
            case "c":
                onCopyKey?()
                return
            case "v":
                onPasteKey?()
                return
            default:
                break
            }
        }

        if modifiers.isEmpty || modifiers == .function {
            switch event.keyCode {
            case 36, 76: // Return / Enter
                onReturnKey?()
                return
            case 51: // Backspace (⌫)
                onBackspaceKey?()
                return
            case 49: // Space
                onSpaceKey?()
                return
            case 117: // Forward Delete (⌦)
                onTrashKey?()
                return
            default:
                break
            }
        }

        super.keyDown(with: event)
    }
}
