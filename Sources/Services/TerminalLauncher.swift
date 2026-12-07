import AppKit

enum TerminalLauncher {
    /// 优先使用 iTerm2，若未安装则回退系统 Terminal.app 打开指定目录
    @MainActor
    static func openTerminal(at directoryURL: URL) {
        let dir = directoryURL.standardizedFileURL
        let candidates = [
            "com.googlecode.iterm2",
            "com.apple.Terminal"
        ]

        for bundleID in candidates {
            if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                let config = NSWorkspace.OpenConfiguration()
                NSWorkspace.shared.open([dir], withApplicationAt: appURL, configuration: config)
                return
            }
        }

        // 兜底：open -a Terminal
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-a", "Terminal", dir.path]
        try? process.run()
    }
}
