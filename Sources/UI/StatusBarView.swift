import AppKit

@MainActor
final class StatusBarView: NSView {
    private let leftLabel = NSTextField(labelWithString: "")
    private let rightLabel = NSTextField(labelWithString: "")
    private let topBorder = NSView()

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

        leftLabel.font = NSFont.systemFont(ofSize: 11.5)
        leftLabel.textColor = Theme.secondaryText
        leftLabel.lineBreakMode = .byTruncatingTail
        leftLabel.translatesAutoresizingMaskIntoConstraints = false

        rightLabel.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
        rightLabel.textColor = Theme.mutedText
        rightLabel.lineBreakMode = .byTruncatingMiddle
        rightLabel.alignment = .right
        rightLabel.translatesAutoresizingMaskIntoConstraints = false

        topBorder.wantsLayer = true
        topBorder.layer?.backgroundColor = Theme.border.cgColor
        topBorder.translatesAutoresizingMaskIntoConstraints = false

        addSubview(topBorder)
        addSubview(leftLabel)
        addSubview(rightLabel)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Theme.Layout.statusBarHeight),

            topBorder.leadingAnchor.constraint(equalTo: leadingAnchor),
            topBorder.trailingAnchor.constraint(equalTo: trailingAnchor),
            topBorder.topAnchor.constraint(equalTo: topAnchor),
            topBorder.heightAnchor.constraint(equalToConstant: 1),

            leftLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            leftLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            rightLabel.leadingAnchor.constraint(greaterThanOrEqualTo: leftLabel.trailingAnchor, constant: 12),
            rightLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            rightLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    override func updateLayer() {
        super.updateLayer()
        layer?.backgroundColor = Theme.toolbarBackground.cgColor
        topBorder.layer?.backgroundColor = Theme.border.cgColor
    }

    func update(totalCount: Int, selectedItems: [FileItem], currentURL: URL) {
        var leftParts = ["\(totalCount) 个项目"]
        if !selectedItems.isEmpty {
            let totalBytes = selectedItems.compactMap(\.size).reduce(0, +)
            if totalBytes > 0 {
                let sizeText = ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
                leftParts.append("已选择 \(selectedItems.count) 项（\(sizeText)）")
            } else {
                leftParts.append("已选择 \(selectedItems.count) 项")
            }
        }
        if let clipStatus = ClipboardManager.shared.statusSummary {
            leftParts.append("剪贴板：\(clipStatus)")
        }
        leftLabel.stringValue = leftParts.joined(separator: "  ·  ")
        rightLabel.stringValue = "文件夹置顶  |  \(currentURL.path)"
    }
}
