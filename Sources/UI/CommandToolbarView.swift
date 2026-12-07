import AppKit

@MainActor
final class CommandToolbarView: NSView {
    var onNewFolder: (() -> Void)?
    var onNewTextFile: (() -> Void)?
    var onCut: (() -> Void)?
    var onCopy: (() -> Void)?
    var onPaste: (() -> Void)?
    var onRename: (() -> Void)?
    var onTrash: (() -> Void)?
    var onOpenTerminal: (() -> Void)?
    var onToggleHiddenFiles: (() -> Void)?
    var onToggleDualPane: (() -> Void)?
    var onTogglePreviewPane: (() -> Void)?

    private let leftStack = NSStackView()
    private let rightStack = NSStackView()
    private let hiddenToggleButton = NSButton()
    private let dualPaneButton = NSButton()
    private let previewButton = NSButton()
    private let bottomBorder = NSView()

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

        leftStack.orientation = .horizontal
        leftStack.alignment = .centerY
        leftStack.spacing = 4
        leftStack.translatesAutoresizingMaskIntoConstraints = false

        rightStack.orientation = .horizontal
        rightStack.alignment = .centerY
        rightStack.spacing = 4
        rightStack.translatesAutoresizingMaskIntoConstraints = false

        leftStack.addArrangedSubview(makeActionButton(title: "新建文件夹", symbol: "folder.badge.plus", tip: "新建文件夹 (⇧⌘N)", action: #selector(handleNewFolder)))
        leftStack.addArrangedSubview(makeActionButton(title: "新建文本", symbol: "doc.badge.plus", tip: "新建文本文档 (.txt)", action: #selector(handleNewText)))
        leftStack.addArrangedSubview(makeSeparator())
        leftStack.addArrangedSubview(makeActionButton(title: "剪切", symbol: "scissors", tip: "剪切 (⌘X)", action: #selector(handleCut)))
        leftStack.addArrangedSubview(makeActionButton(title: "复制", symbol: "doc.on.doc", tip: "复制 (⌘C)", action: #selector(handleCopy)))
        leftStack.addArrangedSubview(makeActionButton(title: "粘贴", symbol: "doc.on.clipboard", tip: "粘贴 (⌘V)", action: #selector(handlePaste)))
        leftStack.addArrangedSubview(makeSeparator())
        leftStack.addArrangedSubview(makeActionButton(title: "重命名", symbol: "pencil", tip: "重命名 (F2 / ⌥Enter)", action: #selector(handleRename)))
        leftStack.addArrangedSubview(makeActionButton(title: "删除", symbol: "trash", tip: "移至废纸篓 (⌘⌫)", action: #selector(handleTrash)))
        leftStack.addArrangedSubview(makeSeparator())
        leftStack.addArrangedSubview(makeActionButton(title: "终端", symbol: "terminal", tip: "在当前目录打开终端", action: #selector(handleTerminal)))

        configureToggle(hiddenToggleButton, tip: "显示/隐藏隐藏文件 (⇧⌘.)", action: #selector(handleToggleHidden))
        configureToggle(dualPaneButton, tip: "开启/关闭左右双栏", action: #selector(handleToggleDualPane))
        configureToggle(previewButton, tip: "开启/关闭右侧预览框 (⌥P)", action: #selector(handleTogglePreview))

        updateHiddenFilesState(false)
        updateDualPaneState(false)
        updatePreviewPaneState(true)

        rightStack.addArrangedSubview(hiddenToggleButton)
        rightStack.addArrangedSubview(dualPaneButton)
        rightStack.addArrangedSubview(previewButton)

        bottomBorder.wantsLayer = true
        bottomBorder.layer?.backgroundColor = Theme.border.cgColor
        bottomBorder.translatesAutoresizingMaskIntoConstraints = false

        addSubview(leftStack)
        addSubview(rightStack)
        addSubview(bottomBorder)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Theme.Layout.toolbarHeight),

            leftStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            leftStack.centerYAnchor.constraint(equalTo: centerYAnchor),

            rightStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            rightStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            leftStack.trailingAnchor.constraint(lessThanOrEqualTo: rightStack.leadingAnchor, constant: -8),

            bottomBorder.leadingAnchor.constraint(equalTo: leadingAnchor),
            bottomBorder.trailingAnchor.constraint(equalTo: trailingAnchor),
            bottomBorder.bottomAnchor.constraint(equalTo: bottomAnchor),
            bottomBorder.heightAnchor.constraint(equalToConstant: 1)
        ])
    }

    override func updateLayer() {
        super.updateLayer()
        layer?.backgroundColor = Theme.toolbarBackground.cgColor
        bottomBorder.layer?.backgroundColor = Theme.border.cgColor
    }

    func updateHiddenFilesState(_ showingHidden: Bool) {
        hiddenToggleButton.title = "隐藏"
        hiddenToggleButton.image = NSImage(systemSymbolName: showingHidden ? "eye" : "eye.slash", accessibilityDescription: nil)
        hiddenToggleButton.contentTintColor = showingHidden ? Theme.accent : Theme.secondaryText
    }

    func updateDualPaneState(_ enabled: Bool) {
        dualPaneButton.title = "双栏"
        dualPaneButton.image = NSImage(systemSymbolName: "rectangle.split.2x1", accessibilityDescription: nil)
        dualPaneButton.contentTintColor = enabled ? Theme.accent : Theme.secondaryText
    }

    func updatePreviewPaneState(_ enabled: Bool) {
        previewButton.title = "预览"
        previewButton.image = NSImage(systemSymbolName: "sidebar.right", accessibilityDescription: nil)
        previewButton.contentTintColor = enabled ? Theme.accent : Theme.secondaryText
    }

    private func configureToggle(_ button: NSButton, tip: String, action: Selector) {
        button.bezelStyle = .accessoryBarAction
        button.font = NSFont.systemFont(ofSize: 11.5)
        button.imagePosition = .imageLeading
        button.toolTip = tip
        button.target = self
        button.action = action
    }

    private func makeActionButton(title: String, symbol: String, tip: String, action: Selector) -> NSButton {
        let button = NSButton(title: title, target: self, action: action)
        button.bezelStyle = .accessoryBarAction
        button.font = NSFont.systemFont(ofSize: 11.5)
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        button.imagePosition = .imageLeading
        button.toolTip = tip
        return button
    }

    private func makeSeparator() -> NSView {
        let sep = NSView()
        sep.wantsLayer = true
        sep.layer?.backgroundColor = Theme.border.cgColor
        sep.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            sep.widthAnchor.constraint(equalToConstant: 1),
            sep.heightAnchor.constraint(equalToConstant: 16)
        ])
        return sep
    }

    @objc private func handleNewFolder() { onNewFolder?() }
    @objc private func handleNewText() { onNewTextFile?() }
    @objc private func handleCut() { onCut?() }
    @objc private func handleCopy() { onCopy?() }
    @objc private func handlePaste() { onPaste?() }
    @objc private func handleRename() { onRename?() }
    @objc private func handleTrash() { onTrash?() }
    @objc private func handleTerminal() { onOpenTerminal?() }
    @objc private func handleToggleHidden() { onToggleHiddenFiles?() }
    @objc private func handleToggleDualPane() { onToggleDualPane?() }
    @objc private func handleTogglePreview() { onTogglePreviewPane?() }
}
