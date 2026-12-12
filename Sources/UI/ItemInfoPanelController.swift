import AppKit

@MainActor
final class ItemInfoPanelController: NSWindowController, NSWindowDelegate {
    private static var activeControllers: Set<ItemInfoPanelController> = []

    private let urls: [URL]
    private var sizeCalculationTask: Task<Void, Never>?

    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let headerSizeLabel = NSTextField(labelWithString: "")
    private let sizeValueLabel = NSTextField(wrappingLabelWithString: "")
    private let onCopyPath: ((String) -> Void)?

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy年MM月dd日 HH:mm:ss"
        return df
    }()

    private static let byteNumberFormatter: NumberFormatter = {
        let nf = NumberFormatter()
        nf.numberStyle = .decimal
        return nf
    }()

    static func present(for urls: [URL], onCopyPath: ((String) -> Void)? = nil) {
        guard !urls.isEmpty else { return }
        let controller = ItemInfoPanelController(urls: urls.map(\.standardizedFileURL), onCopyPath: onCopyPath)
        activeControllers.insert(controller)
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    init(urls: [URL], onCopyPath: ((String) -> Void)? = nil) {
        self.urls = urls
        self.onCopyPath = onCopyPath

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 390, height: 390),
            styleMask: [.titled, .closable, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.level = .normal
        panel.isReleasedWhenClosed = false
        if urls.count == 1 {
            let name = Self.displayName(for: urls[0])
            panel.title = "“\(name)”简介"
        } else {
            panel.title = "多选简介（\(urls.count) 个项目）"
        }
        panel.center()

        super.init(window: panel)
        panel.delegate = self
        setupContent()
        startAsyncSizeCalculationIfNeeded()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func windowWillClose(_ notification: Notification) {
        sizeCalculationTask?.cancel()
        sizeCalculationTask = nil
        Self.activeControllers.remove(self)
    }

    // MARK: - UI

    private func setupContent() {
        guard let contentView = window?.contentView else { return }
        contentView.wantsLayer = true
        contentView.layer?.backgroundColor = Theme.windowBackground.cgColor

        let rootStack = NSStackView()
        rootStack.orientation = .vertical
        rootStack.alignment = .leading
        rootStack.spacing = 12
        rootStack.edgeInsets = NSEdgeInsets(top: 16, left: 18, bottom: 14, right: 18)
        rootStack.translatesAutoresizingMaskIntoConstraints = false

        // 顶部图标 + 名称 + 大小
        let headerRow = NSStackView()
        headerRow.orientation = .horizontal
        headerRow.alignment = .centerY
        headerRow.spacing = 12
        headerRow.translatesAutoresizingMaskIntoConstraints = false

        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        if urls.count == 1 {
            let img = NSWorkspace.shared.icon(forFile: urls[0].path)
            img.size = NSSize(width: 48, height: 48)
            iconView.image = img
        } else {
            let img = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
            iconView.image = img
            iconView.contentTintColor = Theme.accent
        }

        titleLabel.font = NSFont.systemFont(ofSize: 14.5, weight: .semibold)
        titleLabel.textColor = Theme.primaryText
        titleLabel.lineBreakMode = .byTruncatingMiddle
        titleLabel.stringValue = urls.count == 1 ? Self.displayName(for: urls[0]) : "已选择 \(urls.count) 个项目"

        headerSizeLabel.font = NSFont.systemFont(ofSize: 12)
        headerSizeLabel.textColor = Theme.secondaryText

        let titleColumn = NSStackView(views: [titleLabel, headerSizeLabel])
        titleColumn.orientation = .vertical
        titleColumn.alignment = .leading
        titleColumn.spacing = 3

        headerRow.addArrangedSubview(iconView)
        headerRow.addArrangedSubview(titleColumn)

        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 48),
            iconView.heightAnchor.constraint(equalToConstant: 48)
        ])

        rootStack.addArrangedSubview(headerRow)
        rootStack.addArrangedSubview(makeDivider())

        // 详细属性表格
        let grid = NSGridView()
        grid.rowSpacing = 7
        grid.columnSpacing = 12
        grid.yPlacement = .top
        grid.translatesAutoresizingMaskIntoConstraints = false

        if urls.count == 1 {
            populateSingleItemGrid(grid, for: urls[0])
        } else {
            populateMultipleItemsGrid(grid, for: urls)
        }

        rootStack.addArrangedSubview(grid)
        rootStack.addArrangedSubview(makeDivider())

        // 底部操作按钮
        let revealButton = NSButton(title: "在访达中显示", target: self, action: #selector(handleRevealInFinder))
        revealButton.bezelStyle = .rounded

        let copyPathButton = NSButton(title: "复制路径", target: self, action: #selector(handleCopyPath))
        copyPathButton.bezelStyle = .rounded

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let closeButton = NSButton(title: "关闭", target: self, action: #selector(handleClose))
        closeButton.bezelStyle = .rounded
        closeButton.keyEquivalent = "\u{1b}"

        let footerRow = NSStackView(views: [revealButton, copyPathButton, spacer, closeButton])
        footerRow.orientation = .horizontal
        footerRow.alignment = .centerY
        footerRow.spacing = 8
        footerRow.translatesAutoresizingMaskIntoConstraints = false

        rootStack.addArrangedSubview(footerRow)

        contentView.addSubview(rootStack)
        NSLayoutConstraint.activate([
            rootStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            rootStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            rootStack.topAnchor.constraint(equalTo: contentView.topAnchor),
            rootStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            headerRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -36),
            grid.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -36),
            footerRow.widthAnchor.constraint(equalTo: rootStack.widthAnchor, constant: -36)
        ])

        window?.layoutIfNeeded()
        if let window {
            let fitting = rootStack.fittingSize
            let targetHeight = max(310, min(520, fitting.height + 28))
            window.setContentSize(NSSize(width: 410, height: targetHeight))
        }
    }

    private func populateSingleItemGrid(_ grid: NSGridView, for url: URL) {
        let keys: Set<URLResourceKey> = [
            .isDirectoryKey,
            .isPackageKey,
            .isHiddenKey,
            .isSymbolicLinkKey,
            .fileSizeKey,
            .creationDateKey,
            .contentModificationDateKey,
            .localizedTypeDescriptionKey,
            .isWritableKey
        ]
        let values = try? url.resourceValues(forKeys: keys)
        let isDir = values?.isDirectory ?? false
        let isPackage = values?.isPackage ?? false
        let isFolder = isDir && !isPackage
        let kind = values?.localizedTypeDescription ?? (isFolder ? "文件夹" : "文稿")

        addInfoRow(grid, label: "种类", value: kind)

        if isFolder || isPackage {
            headerSizeLabel.stringValue = "正在计算大小…"
            sizeValueLabel.stringValue = "正在计算…"
            addInfoRow(grid, label: "大小", valueView: sizeValueLabel)
        } else {
            let bytes = Int64(values?.fileSize ?? 0)
            let formatted = Self.formatByteCountWithExact(bytes)
            headerSizeLabel.stringValue = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
            sizeValueLabel.stringValue = formatted
            addInfoRow(grid, label: "大小", valueView: sizeValueLabel)
        }

        let parentPath = url.path == "/" ? "/" : url.deletingLastPathComponent().path
        addInfoRow(grid, label: "位置", value: parentPath, monospace: true)
        addInfoRow(grid, label: "完整路径", value: url.path, monospace: true)

        let created = values?.creationDate.map { Self.dateFormatter.string(from: $0) } ?? "--"
        let modified = values?.contentModificationDate.map { Self.dateFormatter.string(from: $0) } ?? "--"
        addInfoRow(grid, label: "创建时间", value: created)
        addInfoRow(grid, label: "修改时间", value: modified)

        let permsText = Self.formatPermissions(for: url, isWritable: values?.isWritable)
        addInfoRow(grid, label: "权限", value: permsText)

        if values?.isSymbolicLink == true,
           let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: url.path) {
            addInfoRow(grid, label: "链接目标", value: destination, monospace: true)
        }

        if values?.isHidden == true {
            addInfoRow(grid, label: "状态", value: "隐藏项目")
        }
    }

    private func populateMultipleItemsGrid(_ grid: NSGridView, for urls: [URL]) {
        headerSizeLabel.stringValue = "正在计算总大小…"
        sizeValueLabel.stringValue = "正在计算…"

        let parents = Set(urls.map { $0.deletingLastPathComponent().path })
        let locationText = parents.count == 1 ? (parents.first ?? "") : "多个位置（\(parents.count) 处）"

        addInfoRow(grid, label: "项目数", value: "\(urls.count) 个项目")
        addInfoRow(grid, label: "总大小", valueView: sizeValueLabel)
        addInfoRow(grid, label: "位置", value: locationText, monospace: true)
    }

    private func addInfoRow(_ grid: NSGridView, label: String, value: String, monospace: Bool = false) {
        let valueLabel = NSTextField(wrappingLabelWithString: value)
        valueLabel.font = monospace
            ? NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular)
            : NSFont.systemFont(ofSize: 12)
        valueLabel.textColor = Theme.primaryText
        valueLabel.isSelectable = true
        addInfoRow(grid, label: label, valueView: valueLabel)
    }

    private func addInfoRow(_ grid: NSGridView, label: String, valueView: NSTextField) {
        let keyLabel = NSTextField(labelWithString: "\(label)：")
        keyLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        keyLabel.textColor = Theme.secondaryText
        keyLabel.alignment = .right
        keyLabel.setContentHuggingPriority(.required, for: .horizontal)
        keyLabel.widthAnchor.constraint(equalToConstant: 72).isActive = true

        valueView.font = valueView.font ?? NSFont.systemFont(ofSize: 12)
        valueView.textColor = Theme.primaryText
        valueView.isSelectable = true
        valueView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        grid.addRow(with: [keyLabel, valueView])
    }

    private func makeDivider() -> NSView {
        let line = NSView()
        line.wantsLayer = true
        line.layer?.backgroundColor = Theme.border.cgColor
        line.translatesAutoresizingMaskIntoConstraints = false
        line.heightAnchor.constraint(equalToConstant: 1).isActive = true
        line.widthAnchor.constraint(equalToConstant: 374).isActive = true
        return line
    }

    // MARK: - Async Directory / Multi-item Size Calculation

    private func startAsyncSizeCalculationIfNeeded() {
        let shouldCompute: Bool
        if urls.count > 1 {
            shouldCompute = true
        } else if let first = urls.first {
            let vals = try? first.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            shouldCompute = (vals?.isDirectory ?? false) || (vals?.isPackage ?? false)
        } else {
            shouldCompute = false
        }

        guard shouldCompute else { return }

        let targetURLs = urls
        sizeCalculationTask = Task { [weak self] in
            var totalBytes: Int64 = 0
            var totalItems = 0
            for url in targetURLs {
                if Task.isCancelled { return }
                let summary = await FileSystemService.shared.calculateSize(at: url)
                totalBytes += summary.bytes
                totalItems += summary.itemCount
            }
            guard !Task.isCancelled, let self else { return }
            let human = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
            self.headerSizeLabel.stringValue = targetURLs.count == 1
                ? "\(human)（含 \(totalItems) 项）"
                : "\(human)"
            self.sizeValueLabel.stringValue = "\(Self.formatByteCountWithExact(totalBytes))（共 \(totalItems) 项）"
        }
    }

    // MARK: - Actions

    @objc private func handleRevealInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    @objc private func handleCopyPath() {
        let text = urls.map(\.path).joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        onCopyPath?(text)
    }

    @objc private func handleClose() {
        window?.close()
    }

    // MARK: - Formatting

    private static func displayName(for url: URL) -> String {
        if url.path == "/" { return "Macintosh HD" }
        let name = url.lastPathComponent
        return name.isEmpty ? url.path : name
    }

    private static func formatByteCountWithExact(_ bytes: Int64) -> String {
        let human = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        let exact = byteNumberFormatter.string(from: NSNumber(value: bytes)) ?? "\(bytes)"
        return "\(human)（\(exact) 字节）"
    }

    static func formatPosixPermissions(_ posix: Int) -> String {
        let chars: [Character] = ["r", "w", "x"]
        var result = ""
        for shift in [6, 3, 0] {
            let bits = (posix >> shift) & 0b111
            for (idx, mask) in [4, 2, 1].enumerated() {
                result.append((bits & mask) != 0 ? chars[idx] : "-")
            }
        }
        return String(format: "%@ (%03o)", result, posix & 0o777)
    }

    private static func formatPermissions(for url: URL, isWritable: Bool?) -> String {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let posix = (attrs?[.posixPermissions] as? NSNumber)?.intValue
        let writable = isWritable ?? FileManager.default.isWritableFile(atPath: url.path)
        let accessLabel = writable ? "可读可写" : "只读"
        if let posix {
            return "\(accessLabel)  ·  \(formatPosixPermissions(posix))"
        }
        return accessLabel
    }
}
