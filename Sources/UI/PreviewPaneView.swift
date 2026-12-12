import AppKit
import ImageIO
import Quartz

@MainActor
final class PreviewPaneView: NSView {
    var onOpenFolder: ((URL) -> Void)?
    var onTogglePin: ((URL) -> Void)?
    var onCopyPath: ((String) -> Void)?
    var onQuickLookExpand: (() -> Void)?

    private let headerView = NSView()
    private let iconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let subtitleLabel = NSTextField(labelWithString: "")
    private let expandButton = NSButton()

    private let bodyContainer = NSView()
    private var qlPreviewView: QLPreviewView?
    private let summaryScrollView = NSScrollView()
    private let summaryStack = NSStackView()

    private let footerView = NSView()
    private let metaLabel = NSTextField(wrappingLabelWithString: "")
    private let pathButton = NSButton()

    private enum PreviewState: Equatable {
        case none
        case directoryOverview(url: URL, count: Int)
        case singleFile(url: URL, name: String, size: Int64?, dateModified: Date?, kindDescription: String)
        case singleFolder(url: URL, name: String, dateModified: Date?, isPinned: Bool)
        case multiple(urls: [URL], directoryURL: URL)
    }

    private var currentPathToCopy: String = ""
    private var folderLoadTask: Task<Void, Never>?
    private var currentPreviewState: PreviewState = .none
    private var currentQLPreviewURL: URL?
    private(set) var previewLoadCount: Int = 0

    var displayedPreviewFileURL: URL? { currentQLPreviewURL }

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy/MM/dd HH:mm"
        return df
    }()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        wantsLayer = true
        layer?.backgroundColor = Theme.toolbarBackground.cgColor

        // 顶部信息区
        headerView.translatesAutoresizingMaskIntoConstraints = false
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = Theme.primaryText
        titleLabel.lineBreakMode = .byTruncatingMiddle
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        subtitleLabel.font = NSFont.systemFont(ofSize: 11)
        subtitleLabel.textColor = Theme.secondaryText
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false

        expandButton.bezelStyle = .accessoryBarAction
        expandButton.title = "放大 (Space)"
        expandButton.font = NSFont.systemFont(ofSize: 11)
        expandButton.target = self
        expandButton.action = #selector(handleExpand)
        expandButton.translatesAutoresizingMaskIntoConstraints = false

        headerView.addSubview(iconView)
        headerView.addSubview(titleLabel)
        headerView.addSubview(subtitleLabel)
        headerView.addSubview(expandButton)

        // 中部容器（QLPreviewView 或 文件夹/多选/空态速览）
        bodyContainer.wantsLayer = true
        bodyContainer.layer?.backgroundColor = Theme.windowBackground.cgColor
        bodyContainer.layer?.cornerRadius = 8
        bodyContainer.layer?.borderWidth = 1
        bodyContainer.layer?.borderColor = Theme.softBorder.cgColor
        bodyContainer.translatesAutoresizingMaskIntoConstraints = false

        if let ql = QLPreviewView(frame: .zero, style: .normal) {
            ql.autostarts = true
            ql.shouldCloseWithWindow = false
            ql.translatesAutoresizingMaskIntoConstraints = false
            bodyContainer.addSubview(ql)
            NSLayoutConstraint.activate([
                ql.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor, constant: 4),
                ql.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor, constant: -4),
                ql.topAnchor.constraint(equalTo: bodyContainer.topAnchor, constant: 4),
                ql.bottomAnchor.constraint(equalTo: bodyContainer.bottomAnchor, constant: -4)
            ])
            self.qlPreviewView = ql
        }

        summaryStack.orientation = .vertical
        summaryStack.alignment = .leading
        summaryStack.spacing = 6
        summaryStack.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        summaryStack.translatesAutoresizingMaskIntoConstraints = false

        let docView = PreviewFlippedView()
        docView.translatesAutoresizingMaskIntoConstraints = false
        docView.addSubview(summaryStack)

        summaryScrollView.documentView = docView
        summaryScrollView.drawsBackground = false
        summaryScrollView.hasVerticalScroller = true
        summaryScrollView.autohidesScrollers = true
        summaryScrollView.borderType = .noBorder
        summaryScrollView.translatesAutoresizingMaskIntoConstraints = false
        bodyContainer.addSubview(summaryScrollView)

        NSLayoutConstraint.activate([
            summaryScrollView.leadingAnchor.constraint(equalTo: bodyContainer.leadingAnchor),
            summaryScrollView.trailingAnchor.constraint(equalTo: bodyContainer.trailingAnchor),
            summaryScrollView.topAnchor.constraint(equalTo: bodyContainer.topAnchor),
            summaryScrollView.bottomAnchor.constraint(equalTo: bodyContainer.bottomAnchor),

            docView.widthAnchor.constraint(equalTo: summaryScrollView.widthAnchor),
            summaryStack.leadingAnchor.constraint(equalTo: docView.leadingAnchor),
            summaryStack.trailingAnchor.constraint(equalTo: docView.trailingAnchor),
            summaryStack.topAnchor.constraint(equalTo: docView.topAnchor),
            summaryStack.bottomAnchor.constraint(equalTo: docView.bottomAnchor)
        ])

        // 底部元信息区
        footerView.translatesAutoresizingMaskIntoConstraints = false
        metaLabel.font = NSFont.systemFont(ofSize: 11.5)
        metaLabel.textColor = Theme.secondaryText
        metaLabel.translatesAutoresizingMaskIntoConstraints = false

        pathButton.isBordered = false
        pathButton.alignment = .left
        pathButton.font = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular)
        pathButton.contentTintColor = Theme.accent
        pathButton.toolTip = "点击复制完整路径"
        pathButton.target = self
        pathButton.action = #selector(handleCopyPath)
        pathButton.translatesAutoresizingMaskIntoConstraints = false

        footerView.addSubview(metaLabel)
        footerView.addSubview(pathButton)

        addSubview(headerView)
        addSubview(bodyContainer)
        addSubview(footerView)

        NSLayoutConstraint.activate([
            headerView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            headerView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            headerView.topAnchor.constraint(equalTo: topAnchor, constant: 10),

            iconView.leadingAnchor.constraint(equalTo: headerView.leadingAnchor),
            iconView.topAnchor.constraint(equalTo: headerView.topAnchor, constant: 2),
            iconView.widthAnchor.constraint(equalToConstant: 28),
            iconView.heightAnchor.constraint(equalToConstant: 28),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 8),
            titleLabel.trailingAnchor.constraint(equalTo: headerView.trailingAnchor),
            titleLabel.topAnchor.constraint(equalTo: headerView.topAnchor),

            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(equalTo: headerView.trailingAnchor),
            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),

            expandButton.leadingAnchor.constraint(equalTo: headerView.leadingAnchor),
            expandButton.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 8),
            expandButton.bottomAnchor.constraint(equalTo: headerView.bottomAnchor),

            bodyContainer.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            bodyContainer.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            bodyContainer.topAnchor.constraint(equalTo: headerView.bottomAnchor, constant: 8),
            bodyContainer.bottomAnchor.constraint(equalTo: footerView.topAnchor, constant: -8),

            footerView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            footerView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            footerView.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),

            metaLabel.leadingAnchor.constraint(equalTo: footerView.leadingAnchor),
            metaLabel.trailingAnchor.constraint(equalTo: footerView.trailingAnchor),
            metaLabel.topAnchor.constraint(equalTo: footerView.topAnchor),

            pathButton.leadingAnchor.constraint(equalTo: footerView.leadingAnchor),
            pathButton.trailingAnchor.constraint(equalTo: footerView.trailingAnchor),
            pathButton.topAnchor.constraint(equalTo: metaLabel.bottomAnchor, constant: 6),
            pathButton.bottomAnchor.constraint(equalTo: footerView.bottomAnchor)
        ])
    }

    override func updateLayer() {
        super.updateLayer()
        layer?.backgroundColor = Theme.toolbarBackground.cgColor
        bodyContainer.layer?.backgroundColor = Theme.windowBackground.cgColor
        bodyContainer.layer?.borderColor = Theme.softBorder.cgColor
    }

    func update(selectedItems: [FileItem], currentDirectoryURL: URL, directoryItemCount: Int) {
        let normalizedDirURL = currentDirectoryURL.standardizedFileURL
        let nextState: PreviewState
        if selectedItems.isEmpty {
            nextState = .directoryOverview(url: normalizedDirURL, count: directoryItemCount)
        } else if selectedItems.count == 1 {
            let item = selectedItems[0]
            if item.isFolderForSorting {
                nextState = .singleFolder(
                    url: item.url,
                    name: item.name,
                    dateModified: item.dateModified,
                    isPinned: QuickAccessStore.shared.isPinned(item.url)
                )
            } else {
                nextState = .singleFile(
                    url: item.url,
                    name: item.name,
                    size: item.size,
                    dateModified: item.dateModified,
                    kindDescription: item.kindDescription
                )
            }
        } else {
            nextState = .multiple(urls: selectedItems.map(\.url), directoryURL: normalizedDirURL)
        }

        guard nextState != currentPreviewState else { return }
        currentPreviewState = nextState
        folderLoadTask?.cancel()

        if selectedItems.isEmpty {
            showDirectoryOverview(normalizedDirURL, count: directoryItemCount)
        } else if selectedItems.count == 1 {
            let item = selectedItems[0]
            if item.isFolderForSorting {
                showSingleFolder(item)
            } else {
                showSingleFile(item)
            }
        } else {
            showMultipleSelection(selectedItems, in: normalizedDirURL)
        }
    }

    private func showSingleFile(_ item: FileItem) {
        iconView.image = FileSystemService.shared.icon(for: item.url)
        titleLabel.stringValue = item.name
        subtitleLabel.stringValue = "\(item.kindDescription) · \(item.formattedSize)"
        expandButton.isHidden = false

        summaryScrollView.isHidden = true
        qlPreviewView?.isHidden = false
        if currentQLPreviewURL == item.url {
            qlPreviewView?.refreshPreviewItem()
        } else {
            currentQLPreviewURL = item.url
            previewLoadCount += 1
            qlPreviewView?.previewItem = item.url as NSURL
        }

        var metaLines: [String] = ["大小：\(item.formattedSize)"]
        if let mod = item.dateModified {
            metaLines.append("修改：\(Self.dateFormatter.string(from: mod))")
        }
        if let dims = imagePixelDimensions(for: item.url) {
            metaLines.append("尺寸：\(dims.width) × \(dims.height)")
        }
        metaLabel.stringValue = metaLines.joined(separator: "\n")
        setCopyablePath(item.url.path)
    }

    private func clearQLPreviewIfNeeded() {
        if currentQLPreviewURL != nil {
            currentQLPreviewURL = nil
            qlPreviewView?.previewItem = nil
        }
        qlPreviewView?.isHidden = true
    }

    private func showSingleFolder(_ item: FileItem) {
        iconView.image = FileSystemService.shared.icon(for: item.url)
        titleLabel.stringValue = item.name
        subtitleLabel.stringValue = "文件夹"
        expandButton.isHidden = true

        clearQLPreviewIfNeeded()
        summaryScrollView.isHidden = false
        clearSummaryStack()

        let modStr = item.dateModified.map { Self.dateFormatter.string(from: $0) } ?? "--"
        metaLabel.stringValue = "类型：文件夹\n修改：\(modStr)"
        setCopyablePath(item.url.path)

        let actionRow = NSStackView()
        actionRow.orientation = .horizontal
        actionRow.spacing = 6

        let openBtn = makeSmallButton("打开目录") { [weak self] in self?.onOpenFolder?(item.url) }
        let pinned = QuickAccessStore.shared.isPinned(item.url)
        let pinBtn = makeSmallButton(pinned ? "取消固定" : "固定快速访问") { [weak self] in
            self?.onTogglePin?(item.url)
        }
        actionRow.addArrangedSubview(openBtn)
        actionRow.addArrangedSubview(pinBtn)
        summaryStack.addArrangedSubview(actionRow)

        let loadingLabel = makeInfoLabel("正在读取子项...")
        summaryStack.addArrangedSubview(loadingLabel)

        folderLoadTask = Task { [weak self] in
            let children = (try? await FileSystemService.shared.listDirectory(
                at: item.url,
                showHiddenFiles: false,
                sortDescriptor: .default
            )) ?? []
            guard !Task.isCancelled, let self else { return }
            self.summaryStack.removeArrangedSubview(loadingLabel)
            loadingLabel.removeFromSuperview()

            self.subtitleLabel.stringValue = "文件夹 · \(children.count) 个可见项目"
            if children.isEmpty {
                self.summaryStack.addArrangedSubview(self.makeInfoLabel("（空文件夹）"))
            } else {
                for child in children.prefix(12) {
                    let prefix = child.isFolderForSorting ? "📁 " : "📄 "
                    let btn = self.makeLinkButton(prefix + child.name) { [weak self] in
                        if child.isFolderForSorting {
                            self?.onOpenFolder?(child.url)
                        } else {
                            FileSystemService.shared.openFile(child.url)
                        }
                    }
                    self.summaryStack.addArrangedSubview(btn)
                }
                if children.count > 12 {
                    self.summaryStack.addArrangedSubview(self.makeInfoLabel("… 还有 \(children.count - 12) 项"))
                }
            }
        }
    }

    private func showMultipleSelection(_ items: [FileItem], in directoryURL: URL) {
        iconView.image = NSImage(systemSymbolName: "square.stack.3d.up", accessibilityDescription: nil)
        titleLabel.stringValue = "已选择 \(items.count) 个项目"
        let folderCount = items.filter(\.isFolderForSorting).count
        let fileCount = items.count - folderCount
        let totalSize = items.compactMap(\.size).reduce(0, +)
        let sizeStr = ByteCountFormatter.string(fromByteCount: totalSize, countStyle: .file)
        subtitleLabel.stringValue = "\(folderCount) 个文件夹，\(fileCount) 个文件"
        expandButton.isHidden = false

        clearQLPreviewIfNeeded()
        summaryScrollView.isHidden = false
        clearSummaryStack()

        summaryStack.addArrangedSubview(makeInfoLabel("合并文件大小：\(sizeStr)"))
        for item in items.prefix(10) {
            summaryStack.addArrangedSubview(makeInfoLabel("• \(item.name)"))
        }
        if items.count > 10 {
            summaryStack.addArrangedSubview(makeInfoLabel("… 其余 \(items.count - 10) 项"))
        }

        metaLabel.stringValue = "共 \(items.count) 项 · 文件总计 \(sizeStr)"
        setCopyablePath(directoryURL.path)
    }

    private func showDirectoryOverview(_ url: URL, count: Int) {
        iconView.image = FileSystemService.shared.icon(for: url)
        titleLabel.stringValue = url.path == "/" ? "Macintosh HD" : url.lastPathComponent
        subtitleLabel.stringValue = "当前目录 · \(count) 个项目"
        expandButton.isHidden = true

        clearQLPreviewIfNeeded()
        summaryScrollView.isHidden = false
        clearSummaryStack()

        summaryStack.addArrangedSubview(makeInfoLabel("单击任意文件或使用 ↑ / ↓ 方向键即可在此实时预览。"))
        summaryStack.addArrangedSubview(makeInfoLabel("按 Space 可弹出 Quick Look 大窗预览。"))
        metaLabel.stringValue = "当前目录共 \(count) 个项目"
        setCopyablePath(url.path)
    }

    private func setCopyablePath(_ path: String) {
        currentPathToCopy = path
        pathButton.title = "📋 \(path)"
    }

    private func clearSummaryStack() {
        for v in summaryStack.arrangedSubviews {
            summaryStack.removeArrangedSubview(v)
            v.removeFromSuperview()
        }
    }

    private func makeInfoLabel(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = NSFont.systemFont(ofSize: 12)
        label.textColor = Theme.secondaryText
        return label
    }

    private func makeSmallButton(_ title: String, action: @escaping () -> Void) -> NSButton {
        let btn = ClosureButton(title: title, onClick: action)
        btn.bezelStyle = .accessoryBarAction
        btn.font = NSFont.systemFont(ofSize: 11.5)
        return btn
    }

    private func makeLinkButton(_ title: String, action: @escaping () -> Void) -> NSButton {
        let btn = ClosureButton(title: title, onClick: action)
        btn.isBordered = false
        btn.alignment = .left
        btn.font = NSFont.systemFont(ofSize: 12)
        btn.contentTintColor = Theme.primaryText
        return btn
    }

    private func imagePixelDimensions(for url: URL) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int else {
            return nil
        }
        return (w, h)
    }

    @objc private func handleExpand() { onQuickLookExpand?() }
    @objc private func handleCopyPath() { onCopyPath?(currentPathToCopy) }
}

private final class PreviewFlippedView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
private final class ClosureButton: NSButton {
    private let onClick: () -> Void

    init(title: String, onClick: @escaping () -> Void) {
        self.onClick = onClick
        super.init(frame: .zero)
        self.title = title
        self.target = self
        self.action = #selector(handleTap)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func handleTap() {
        onClick()
    }
}
