import AppKit

enum TabMiddleClickPolicy {
    static let middleMouseButtonNumber = 2

    static func isMiddleClick(buttonNumber: Int) -> Bool {
        buttonNumber == middleMouseButtonNumber
    }

    static func shouldCloseOnMiddleMouseUp(
        buttonNumber: Int,
        wasPressedInside: Bool,
        isUpInsideBounds: Bool,
        canClose: Bool
    ) -> Bool {
        canClose && isMiddleClick(buttonNumber: buttonNumber) && wasPressedInside && isUpInsideBounds
    }
}

@MainActor
final class TabBarView: NSView {
    var onSelectTab: ((UUID) -> Void)?
    var onCloseTab: ((UUID) -> Void)?
    var onNewTab: (() -> Void)?

    private let stackView = NSStackView()
    private let newTabButton = NSButton()
    private let bottomBorder = NSView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupUI()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var mouseDownCanMoveWindow: Bool { true }

    private func setupUI() {
        wantsLayer = true
        layer?.backgroundColor = Theme.titleBarBackground.cgColor

        stackView.orientation = .horizontal
        stackView.alignment = .bottom
        stackView.spacing = 4
        stackView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stackView)

        newTabButton.bezelStyle = .regularSquare
        newTabButton.isBordered = false
        newTabButton.image = NSImage(systemSymbolName: "plus", accessibilityDescription: "新建标签页")
        newTabButton.contentTintColor = Theme.secondaryText
        newTabButton.toolTip = "新建标签页 (⌘T)"
        newTabButton.target = self
        newTabButton.action = #selector(handleNewTab)
        newTabButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(newTabButton)

        bottomBorder.wantsLayer = true
        bottomBorder.layer?.backgroundColor = Theme.border.cgColor
        bottomBorder.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bottomBorder)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Theme.Layout.tabBarHeight),

            stackView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Theme.Layout.trafficLightSafeWidth),
            stackView.bottomAnchor.constraint(equalTo: bottomAnchor),
            stackView.topAnchor.constraint(equalTo: topAnchor, constant: 6),

            newTabButton.leadingAnchor.constraint(equalTo: stackView.trailingAnchor, constant: 6),
            newTabButton.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 1),
            newTabButton.widthAnchor.constraint(equalToConstant: 24),
            newTabButton.heightAnchor.constraint(equalToConstant: 24),
            newTabButton.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),

            bottomBorder.leadingAnchor.constraint(equalTo: leadingAnchor),
            bottomBorder.trailingAnchor.constraint(equalTo: trailingAnchor),
            bottomBorder.bottomAnchor.constraint(equalTo: bottomAnchor),
            bottomBorder.heightAnchor.constraint(equalToConstant: 1)
        ])
    }

    override func updateLayer() {
        super.updateLayer()
        layer?.backgroundColor = Theme.titleBarBackground.cgColor
        bottomBorder.layer?.backgroundColor = Theme.border.cgColor
    }

    func update(tabs: [TabState], activeTabID: UUID) {
        for view in stackView.arrangedSubviews {
            stackView.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        let canClose = tabs.count > 1
        for tab in tabs {
            let itemView = TabChipView(
                title: tab.title,
                isActive: tab.id == activeTabID,
                canClose: canClose,
                onSelect: { [weak self] in self?.onSelectTab?(tab.id) },
                onClose: { [weak self] in self?.onCloseTab?(tab.id) }
            )
            stackView.addArrangedSubview(itemView)
        }
    }

    @objc private func handleNewTab() {
        onNewTab?()
    }
}

@MainActor
private final class TabChipView: NSView {
    private let isActive: Bool
    private let canClose: Bool
    private let onSelect: () -> Void
    private let onClose: () -> Void
    private var isMiddleMousePressed = false

    init(
        title: String,
        isActive: Bool,
        canClose: Bool,
        onSelect: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        self.isActive = isActive
        self.canClose = canClose
        self.onSelect = onSelect
        self.onClose = onClose
        super.init(frame: .zero)
        setupUI(title: title, canClose: canClose)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var mouseDownCanMoveWindow: Bool { false }

    private func setupUI(title: String, canClose: Bool) {
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        updateColors()

        let iconView = NSImageView()
        iconView.image = NSImage(systemSymbolName: "folder.fill", accessibilityDescription: nil)
        iconView.contentTintColor = isActive ? Theme.accent : Theme.secondaryText
        iconView.translatesAutoresizingMaskIntoConstraints = false

        let label = NSTextField(labelWithString: title)
        label.font = NSFont.systemFont(ofSize: 12, weight: isActive ? .medium : .regular)
        label.textColor = isActive ? Theme.primaryText : Theme.secondaryText
        label.lineBreakMode = .byTruncatingTail
        label.translatesAutoresizingMaskIntoConstraints = false

        addSubview(iconView)
        addSubview(label)

        var constraints: [NSLayoutConstraint] = [
            widthAnchor.constraint(greaterThanOrEqualToConstant: 112),
            widthAnchor.constraint(lessThanOrEqualToConstant: 200),
            heightAnchor.constraint(equalToConstant: 30),

            iconView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 13),
            iconView.heightAnchor.constraint(equalToConstant: 13),

            label.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6),
            label.centerYAnchor.constraint(equalTo: centerYAnchor)
        ]

        if canClose {
            let closeBtn = NSButton()
            closeBtn.isBordered = false
            closeBtn.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "关闭标签页")
            closeBtn.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 9, weight: .semibold)
            closeBtn.contentTintColor = Theme.mutedText
            closeBtn.target = self
            closeBtn.action = #selector(handleClose)
            closeBtn.translatesAutoresizingMaskIntoConstraints = false
            addSubview(closeBtn)

            constraints.append(contentsOf: [
                closeBtn.leadingAnchor.constraint(greaterThanOrEqualTo: label.trailingAnchor, constant: 6),
                closeBtn.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
                closeBtn.centerYAnchor.constraint(equalTo: centerYAnchor),
                closeBtn.widthAnchor.constraint(equalToConstant: 16),
                closeBtn.heightAnchor.constraint(equalToConstant: 16)
            ])
        } else {
            constraints.append(label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10))
        }

        NSLayoutConstraint.activate(constraints)
    }

    override func updateLayer() {
        super.updateLayer()
        updateColors()
    }

    private func updateColors() {
        if isActive {
            layer?.backgroundColor = Theme.toolbarBackground.cgColor
            layer?.borderWidth = 1
            layer?.borderColor = Theme.border.cgColor
        } else {
            layer?.backgroundColor = NSColor.clear.cgColor
            layer?.borderWidth = 0
        }
    }

    override func mouseDown(with event: NSEvent) {
        onSelect()
    }

    override func otherMouseDown(with event: NSEvent) {
        guard TabMiddleClickPolicy.isMiddleClick(buttonNumber: event.buttonNumber) else {
            super.otherMouseDown(with: event)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        isMiddleMousePressed = canClose && bounds.contains(point)
    }

    override func otherMouseUp(with event: NSEvent) {
        guard TabMiddleClickPolicy.isMiddleClick(buttonNumber: event.buttonNumber) else {
            super.otherMouseUp(with: event)
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        let wasPressed = isMiddleMousePressed
        isMiddleMousePressed = false
        if TabMiddleClickPolicy.shouldCloseOnMiddleMouseUp(
            buttonNumber: event.buttonNumber,
            wasPressedInside: wasPressed,
            isUpInsideBounds: bounds.contains(point),
            canClose: canClose
        ) {
            onClose()
        }
    }

    @objc private func handleClose() {
        onClose()
    }
}
