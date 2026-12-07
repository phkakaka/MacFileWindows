import AppKit

@MainActor
final class NavigationBarView: NSView {
    let addressBar = AddressBarView()
    let searchField = NSSearchField()

    var onBack: (() -> Void)?
    var onForward: (() -> Void)?
    var onUp: (() -> Void)?
    var onSearchChanged: ((String, SearchMode) -> Void)?
    var onSearchModeChanged: ((SearchMode) -> Void)?

    private(set) var searchMode: SearchMode = .currentDirectory

    private let backButton = NSButton()
    private let forwardButton = NSButton()
    private let upButton = NSButton()
    private let searchModeButton = NSButton()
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

        configureNavButton(backButton, symbol: "chevron.left", tip: "后退 (⌘[)", action: #selector(handleBack))
        configureNavButton(forwardButton, symbol: "chevron.right", tip: "前进 (⌘])", action: #selector(handleForward))
        configureNavButton(upButton, symbol: "arrow.up", tip: "返回上一级 (⌫)", action: #selector(handleUp))

        addressBar.translatesAutoresizingMaskIntoConstraints = false

        searchModeButton.bezelStyle = .accessoryBarAction
        searchModeButton.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        searchModeButton.target = self
        searchModeButton.action = #selector(handleToggleSearchMode)
        searchModeButton.translatesAutoresizingMaskIntoConstraints = false
        updateSearchModeAppearance()

        searchField.font = NSFont.systemFont(ofSize: 12)
        searchField.controlSize = .regular
        searchField.sendsSearchStringImmediately = true
        searchField.target = self
        searchField.action = #selector(handleSearchChanged)
        searchField.translatesAutoresizingMaskIntoConstraints = false

        bottomBorder.wantsLayer = true
        bottomBorder.layer?.backgroundColor = Theme.softBorder.cgColor
        bottomBorder.translatesAutoresizingMaskIntoConstraints = false

        addSubview(backButton)
        addSubview(forwardButton)
        addSubview(upButton)
        addSubview(addressBar)
        addSubview(searchModeButton)
        addSubview(searchField)
        addSubview(bottomBorder)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Theme.Layout.navBarHeight),

            backButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            backButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            backButton.widthAnchor.constraint(equalToConstant: 26),
            backButton.heightAnchor.constraint(equalToConstant: 26),

            forwardButton.leadingAnchor.constraint(equalTo: backButton.trailingAnchor, constant: 2),
            forwardButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            forwardButton.widthAnchor.constraint(equalToConstant: 26),
            forwardButton.heightAnchor.constraint(equalToConstant: 26),

            upButton.leadingAnchor.constraint(equalTo: forwardButton.trailingAnchor, constant: 2),
            upButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            upButton.widthAnchor.constraint(equalToConstant: 26),
            upButton.heightAnchor.constraint(equalToConstant: 26),

            addressBar.leadingAnchor.constraint(equalTo: upButton.trailingAnchor, constant: 8),
            addressBar.centerYAnchor.constraint(equalTo: centerYAnchor),

            searchModeButton.leadingAnchor.constraint(equalTo: addressBar.trailingAnchor, constant: 8),
            searchModeButton.centerYAnchor.constraint(equalTo: centerYAnchor),

            searchField.leadingAnchor.constraint(equalTo: searchModeButton.trailingAnchor, constant: 4),
            searchField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            searchField.centerYAnchor.constraint(equalTo: centerYAnchor),
            searchField.widthAnchor.constraint(equalToConstant: 190),

            bottomBorder.leadingAnchor.constraint(equalTo: leadingAnchor),
            bottomBorder.trailingAnchor.constraint(equalTo: trailingAnchor),
            bottomBorder.bottomAnchor.constraint(equalTo: bottomAnchor),
            bottomBorder.heightAnchor.constraint(equalToConstant: 1)
        ])
    }

    override func updateLayer() {
        super.updateLayer()
        layer?.backgroundColor = Theme.toolbarBackground.cgColor
        bottomBorder.layer?.backgroundColor = Theme.softBorder.cgColor
    }

    private func configureNavButton(_ button: NSButton, symbol: String, tip: String, action: Selector) {
        button.isBordered = false
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)
        button.contentTintColor = Theme.primaryText
        button.toolTip = tip
        button.target = self
        button.action = action
        button.translatesAutoresizingMaskIntoConstraints = false
    }

    private func updateSearchModeAppearance() {
        switch searchMode {
        case .currentDirectory:
            searchModeButton.title = "当前目录"
            searchModeButton.toolTip = "点击切换为 Spotlight 全盘搜索"
            searchField.placeholderString = "当前目录过滤 (⌘F)"
        case .spotlight:
            searchModeButton.title = "Spotlight"
            searchModeButton.toolTip = "点击切回当前目录搜索"
            searchField.placeholderString = "全盘 Spotlight 搜索..."
        }
    }

    func updateNavigationState(canGoBack: Bool, canGoForward: Bool, canGoUp: Bool) {
        backButton.isEnabled = canGoBack
        forwardButton.isEnabled = canGoForward
        upButton.isEnabled = canGoUp
        backButton.alphaValue = canGoBack ? 1.0 : 0.35
        forwardButton.alphaValue = canGoForward ? 1.0 : 0.35
        upButton.alphaValue = canGoUp ? 1.0 : 0.35
    }

    func focusSearch() {
        window?.makeFirstResponder(searchField)
    }

    func clearSearch() {
        searchField.stringValue = ""
    }

    @objc private func handleBack() { onBack?() }
    @objc private func handleForward() { onForward?() }
    @objc private func handleUp() { onUp?() }
    @objc private func handleSearchChanged() { onSearchChanged?(searchField.stringValue, searchMode) }
    @objc private func handleToggleSearchMode() {
        searchMode = (searchMode == .currentDirectory) ? .spotlight : .currentDirectory
        updateSearchModeAppearance()
        onSearchModeChanged?(searchMode)
        if !searchField.stringValue.isEmpty {
            onSearchChanged?(searchField.stringValue, searchMode)
        }
    }
}
