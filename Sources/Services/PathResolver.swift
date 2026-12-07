import Foundation

enum PathResolutionResult: Equatable, Sendable {
    case empty
    case directory(URL)
    case file(url: URL, parent: URL)
    case notFound(String)
}

enum PathResolver {
    /// 清洗用户粘贴或输入的路径字符串（去引号、解码 file://、还原 shell 空格转义、展开 ~）
    static func sanitize(_ rawInput: String) -> String {
        var text = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }

        // 处理包裹的单/双引号
        if text.count >= 2 {
            if (text.hasPrefix("\"") && text.hasSuffix("\""))
                || (text.hasPrefix("'") && text.hasSuffix("'")) {
                text = String(text.dropFirst().dropLast())
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        // 处理 file:// URL 粘贴
        if text.lowercased().hasPrefix("file://"), let url = URL(string: text), url.isFileURL {
            text = url.path
        }

        // 仅在路径本身不存在时尝试清理 shell 反斜杠转义（如 My\ Folder）
        if text.contains("\\") && !FileManager.default.fileExists(atPath: text) {
            text = unescapeShellPath(text)
        }

        // 展开 ~ 主目录
        if text == "~" || text.hasPrefix("~/") {
            text = (text as NSString).expandingTildeInPath
        }

        return text
    }

    static func resolve(
        _ rawInput: String,
        relativeTo currentDirectory: URL,
        fileManager: FileManager = .default
    ) -> PathResolutionResult {
        let cleaned = sanitize(rawInput)
        guard !cleaned.isEmpty else {
            return .empty
        }

        let targetURL: URL
        if cleaned.hasPrefix("/") {
            targetURL = URL(fileURLWithPath: cleaned).standardizedFileURL
        } else {
            targetURL = currentDirectory
                .appendingPathComponent(cleaned)
                .standardizedFileURL
        }

        var isDir: ObjCBool = false
        guard fileManager.fileExists(atPath: targetURL.path, isDirectory: &isDir) else {
            return .notFound(targetURL.path)
        }

        if isDir.boolValue {
            let isPackage = (try? targetURL.resourceValues(forKeys: [.isPackageKey]).isPackage) ?? false
            if isPackage {
                return .file(url: targetURL, parent: targetURL.deletingLastPathComponent().standardizedFileURL)
            }
            return .directory(targetURL)
        } else {
            return .file(url: targetURL, parent: targetURL.deletingLastPathComponent().standardizedFileURL)
        }
    }

    private static func unescapeShellPath(_ input: String) -> String {
        var result = ""
        result.reserveCapacity(input.count)
        var iterator = input.makeIterator()
        while let ch = iterator.next() {
            if ch == "\\", let next = iterator.next() {
                result.append(next)
            } else {
                result.append(ch)
            }
        }
        return result
    }
}
