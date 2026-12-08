import AppKit

@MainActor
final class AddressBarView: NSView, NSTextFieldDelegate {
    var onSelectBreadcrumb: ((URL) -> Void)?
    var onSubmitPath: ((String) -> Bool)?
    var onCopyPath: (() -> Void)?
    var onPastePath: (() -> Void)?
    var onTogglePin: (() -> Void)?

    private var currentURL: URL = FileManager.default.homeDirectoryForCurrentUser
    private var isEditingPath = false
    private var editingGuardDeadline: Date = .distantPast

    private let breadcrumbScrollView = NSScrollView()
    private let breadcrumbStack = NSStackView()
    private let textField = NSTextField()
    private let pinButton = FirstMouseButton()
    private let copyButton = FirstMouseButton()
    private let pasteButton = FirstMouseButton()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupUI() {
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.borderWidth = 1
        updateAppearanceColors()

        // 面包屑容器
        breadcrumbScrollView.hasHorizontalScroller = false
        breadcrumbScrollView.hasVerticalScroller = false
        breadcrumbScrollView.drawsBackground = false
        breadcrumbScrollView.borderType = .noBorder
        breadcrumbScrollView.translatesAutoresizingMaskIntoConstraints = false

        breadcrumbStack.orientation = .horizontal
        breadcrumbStack.alignment = .centerY
        breadcrumbStack.spacing = 2
        breadcrumbStack.translatesAutoresizingMaskIntoConstraints = false

        let docView = BreadcrumbClickableView { [weak self] in
            self?.beginEditingPath()
        }
        docView.translatesAutoresizingMaskIntoConstraints = false
        docView.addSubview(breadcrumbStack)
        breadcrumbScrollView.documentView = docView

        // 路径输入框（编辑态）
        textField.isBordered = false
        textField.drawsBackground = false
        textField.focusRingType = .none
        textField.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        textField.textColor = Theme.primaryText
        textField.lineBreakMode = .byTruncatingHead
        textField.usesSingleLineMode = true
        textField.delegate = self
        textField.isHidden = true
        textField.translatesAutoresizingMaskIntoConstraints = false

        // 星标按钮（M2 接入 QuickAccessStore 持久化）
        pinButton.isBordered = false
        pinButton.image = NSImage(systemSymbolName: "star", accessibilityDescription: "固定到快速访问")
        pinButton.contentTintColor = Theme.mutedText
        pinButton.toolTip = "固定当前目录到快速访问"
        pinButton.target = self
        pinButton.action = #selector(handleTogglePin)
        pinButton.translatesAutoresizingMaskIntoConstraints = false

        // 复制路径按钮
        copyButton.isBordered = false
        copyButton.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "复制完整路径")
        copyButton.contentTintColor = Theme.secondaryText
        copyButton.toolTip = "复制当前完整路径 (⌥⌘C)"
        copyButton.target = self
        copyButton.action = #selector(handleCopyPath)
        copyButton.translatesAutoresizingMaskIntoConstraints = false

        // 粘贴路径并前往按钮
        pasteButton.isBordered = false
        pasteButton.image = NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: "粘贴路径并前往")
        pasteButton.contentTintColor = Theme.secondaryText
        pasteButton.toolTip = "粘贴路径并前往 (⌥⌘V)"
        pasteButton.target = self
        pasteButton.action = #selector(handlePastePath)
        pasteButton.translatesAutoresizingMaskIntoConstraints = false

        addSubview(breadcrumbScrollView)
        addSubview(textField)
        addSubview(pinButton)
        addSubview(copyButton)
        addSubview(pasteButton)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 28),

            pasteButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            pasteButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            pasteButton.widthAnchor.constraint(equalToConstant: 22),
            pasteButton.heightAnchor.constraint(equalToConstant: 22),

            copyButton.trailingAnchor.constraint(equalTo: pasteButton.leadingAnchor, constant: -2),
            copyButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            copyButton.widthAnchor.constraint(equalToConstant: 22),
            copyButton.heightAnchor.constraint(equalToConstant: 22),

            pinButton.trailingAnchor.constraint(equalTo: copyButton.leadingAnchor, constant: -2),
            pinButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            pinButton.widthAnchor.constraint(equalToConstant: 22),
            pinButton.heightAnchor.constraint(equalToConstant: 22),

            breadcrumbScrollView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            breadcrumbScrollView.trailingAnchor.constraint(equalTo: pinButton.leadingAnchor, constant: -4),
            breadcrumbScrollView.topAnchor.constraint(equalTo: topAnchor),
            breadcrumbScrollView.bottomAnchor.constraint(equalTo: bottomAnchor),

            docView.heightAnchor.constraint(equalTo: breadcrumbScrollView.heightAnchor),
            docView.widthAnchor.constraint(greaterThanOrEqualTo: breadcrumbScrollView.widthAnchor),

            breadcrumbStack.leadingAnchor.constraint(equalTo: docView.leadingAnchor),
            breadcrumbStack.trailingAnchor.constraint(lessThanOrEqualTo: docView.trailingAnchor, constant: -16),
            breadcrumbStack.centerYAnchor.constraint(equalTo: docView.centerYAnchor),

            textField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            textField.trailingAnchor.constraint(equalTo: pinButton.leadingAnchor, constant: -6),
            textField.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    override func updateLayer() {
        super.updateLayer()
        updateAppearanceColors()
    }

    private func updateAppearanceColors() {
        layer?.backgroundColor = Theme.inputBackground.cgColor
        layer?.borderColor = isEditingPath ? Theme.accent.cgColor : Theme.inputBorder.cgColor
        layer?.borderWidth = isEditingPath ? 1.5 : 1
    }

    func update(url: URL, isPinned: Bool = false) {
        currentURL = url.standardizedFileURL
        pinButton.image = NSImage(
            systemSymbolName: isPinned ? "star.fill" : "star",
            accessibilityDescription: isPinned ? "取消固定" : "固定到快速访问"
        )
        pinButton.contentTintColor = isPinned ? Theme.pinColor : Theme.mutedText
        rebuildBreadcrumbs()
    }

    func beginEditingPath(initialText: String? = nil) {
        isEditingPath = true
        editingGuardDeadline = Date().addingTimeInterval(0.35)
        breadcrumbScrollView.isHidden = true
        textField.isHidden = false
        textField.stringValue = initialText ?? currentURL.path
        updateAppearanceColors()

        // 延迟到当前 mouseDown / 窗口激活事件循环结束后再锁定 FirstResponder，
        // 避免从其他应用切回点击地址栏时焦点被瞬时抢回导致立即退出编辑态。
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isEditingPath else { return }
            self.window?.makeFirstResponder(self.textField)
            self.textField.currentEditor()?.selectAll(nil)
        }
    }

    func endEditingPath() {
        guard isEditingPath else { return }
        isEditingPath = false
        editingGuardDeadline = .distantPast
        textField.isHidden = true
        breadcrumbScrollView.isHidden = false
        updateAppearanceColors()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        if !isEditingPath {
            beginEditingPath()
        } else {
            window?.makeFirstResponder(textField)
        }
    }

    private func rebuildBreadcrumbs() {
        for view in breadcrumbStack.arrangedSubviews {
            breadcrumbStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        let segments = buildSegments(for: currentURL)
        for (idx, segment) in segments.enumerated() {
            if idx > 0 {
                let sep = NSTextField(labelWithString: "›")
                sep.font = NSFont.systemFont(ofSize: 12, weight: .regular)
                sep.textColor = Theme.mutedText
                breadcrumbStack.addArrangedSubview(sep)
            }

            let button = BreadcrumbSegmentButton(title: segment.title, url: segment.url) { [weak self] url in
                self?.onSelectBreadcrumb?(url)
            }
            if idx == segments.count - 1 {
                button.setHighlightedStyle(true)
            }
            breadcrumbStack.addArrangedSubview(button)
        }

        // 自动滚动到最右侧以显示当前目录
        DispatchQueue.main.async { [weak self] in
            guard let self, let docView = self.breadcrumbScrollView.documentView else { return }
            let maxX = max(0, docView.frame.width - self.breadcrumbScrollView.contentView.bounds.width)
            self.breadcrumbScrollView.contentView.scroll(to: NSPoint(x: maxX, y: 0))
            self.breadcrumbScrollView.reflectScrolledClipView(self.breadcrumbScrollView.contentView)
        }
    }

    private func buildSegments(for url: URL) -> [(title: String, url: URL)] {
        let components = url.pathComponents
        guard !components.isEmpty else {
            return [("Macintosh HD", URL(fileURLWithPath: "/"))]
        }

        var result: [(String, URL)] = []
        var running = URL(fileURLWithPath: "/")
        for (idx, comp) in components.enumerated() {
            if idx == 0 && comp == "/" {
                result.append(("Macintosh HD", running))
            } else if !comp.isEmpty && comp != "/" {
                running = running.appendingPathComponent(comp, isDirectory: true)
                result.append((comp, running))
            }
        }
        return result
    }

    // MARK: - NSTextFieldDelegate

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            let submitted = textField.stringValue
            let shouldExit = onSubmitPath?(submitted) ?? true
            if shouldExit {
                endEditingPath()
            } else {
                // 路径不存在：不打断焦点，方便用户直接修改
                textField.currentEditor()?.selectAll(nil)
            }
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            endEditingPath()
            return true
        }
        return false
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        if isEditingPath && Date() < editingGuardDeadline {
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isEditingPath else { return }
                self.window?.makeFirstResponder(self.textField)
                self.textField.currentEditor()?.selectAll(nil)
            }
            return
        }
        endEditingPath()
    }

    @objc private func handleCopyPath() {
        onCopyPath?()
    }

    @objc private func handlePastePath() {
        onPastePath?()
    }

    @objc private func handleTogglePin() {
        onTogglePin?()
    }
}

@MainActor
private final class FirstMouseButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }
}

@MainActor
private final class BreadcrumbClickableView: NSView {
    private let onClickEmpty: () -> Void

    init(onClickEmpty: @escaping () -> Void) {
        self.onClickEmpty = onClickEmpty
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        onClickEmpty()
    }
}

@MainActor
private final class BreadcrumbSegmentButton: NSButton {
    private let targetURL: URL
    private let onSelect: (URL) -> Void
    private var trackingAreaRef: NSTrackingArea?

    init(title: String, url: URL, onSelect: @escaping (URL) -> Void) {
        self.targetURL = url
        self.onSelect = onSelect
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        font = NSFont.systemFont(ofSize: 12, weight: .regular)
        contentTintColor = Theme.secondaryText
        wantsLayer = true
        layer?.cornerRadius = 4
        target = self
        action = #selector(handleClick)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setHighlightedStyle(_ highlighted: Bool) {
        font = NSFont.systemFont(ofSize: 12, weight: highlighted ? .medium : .regular)
        contentTintColor = highlighted ? Theme.primaryText : Theme.secondaryText
    }

    override var intrinsicContentSize: NSSize {
        let base = super.intrinsicContentSize
        return NSSize(width: base.width + 10, height: 22)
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
        layer?.backgroundColor = Theme.hoverFill.cgColor
    }

    override func mouseExited(with event: NSEvent) {
        layer?.backgroundColor = NSColor.clear.cgColor
    }

    @objc private func handleClick() {
        onSelect(targetURL)
    }
}
