import Foundation

enum ArchiveFormat: Equatable, Sendable {
    case zip
    case tar
}

enum ArchiveError: LocalizedError {
    case emptySelection
    case unsupportedTarget(String)
    case unsupportedArchiveFormat(String)
    case unsafeArchivePath(String)
    case commandFailed(String)

    var errorDescription: String? {
        switch self {
        case .emptySelection:
            return "未选择需要处理的项目"
        case .unsupportedTarget(let path):
            return "不支持压缩系统根目录：\(path)"
        case .unsupportedArchiveFormat(let name):
            return "不支持的压缩包格式：\(name)"
        case .unsafeArchivePath(let entry):
            return "压缩包包含不安全的路径「\(entry)」，已中止解压以保护系统文件"
        case .commandFailed(let detail):
            return detail
        }
    }
}

final class ArchiveService: Sendable {
    static let shared = ArchiveService()

    private static let doubleTarExtensions = [".tar.gz", ".tar.bz2", ".tar.xz"]
    private static let singleTarExtensions: Set<String> = ["tar", "tgz", "tbz2", "txz"]

    // MARK: - Format & Validation Helpers

    static func archiveFormat(for url: URL) -> ArchiveFormat? {
        let lowerName = url.lastPathComponent.lowercased()
        if lowerName.hasSuffix(".zip") {
            return .zip
        }
        if doubleTarExtensions.contains(where: { lowerName.hasSuffix($0) }) {
            return .tar
        }
        let ext = url.pathExtension.lowercased()
        if singleTarExtensions.contains(ext) {
            return .tar
        }
        return nil
    }

    static func isSupportedArchive(_ url: URL, isFolder: Bool = false) -> Bool {
        guard !isFolder else { return false }
        return archiveFormat(for: url) != nil
    }

    static func isSupportedArchive(_ item: FileItem) -> Bool {
        isSupportedArchive(item.url, isFolder: item.isFolderForSorting)
    }

    static func canCompress(_ urls: [URL]) -> Bool {
        guard !urls.isEmpty else { return false }
        for url in urls {
            let path = url.standardizedFileURL.path
            if path == "/" || path == "/Volumes" {
                return false
            }
        }
        return true
    }

    /// 计算单个或多个项目的压缩包基础名（不含 .zip 后缀）
    static func compressionBaseName(
        for sources: [URL],
        isDirectoryCheck: (URL) -> Bool = ArchiveService.defaultIsFolderCheck
    ) -> String {
        guard sources.count == 1, let single = sources.first?.standardizedFileURL else {
            return "归档"
        }

        let name = single.lastPathComponent
        if name.isEmpty || name == "/" {
            return "归档"
        }

        if isDirectoryCheck(single) {
            return name
        }

        // 隐藏点文件（如 .gitignore）保留原名，不截断成空字符串
        if name.hasPrefix("."), !name.dropFirst().contains(".") {
            return name
        }

        let stripped = single.deletingPathExtension().lastPathComponent
        return stripped.isEmpty ? name : stripped
    }

    /// 计算不与目标目录现有项冲突的 .zip 目标路径（如 `foo.zip` -> `foo 2.zip`）
    static func uniqueArchiveDestinationURL(
        for sources: [URL],
        in directory: URL,
        isDirectoryCheck: (URL) -> Bool = ArchiveService.defaultIsFolderCheck,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> URL {
        let dir = directory.standardizedFileURL
        let baseName = compressionBaseName(for: sources, isDirectoryCheck: isDirectoryCheck)
        var candidate = dir.appendingPathComponent("\(baseName).zip").standardizedFileURL
        var index = 1
        while fileExists(candidate.path) {
            index += 1
            candidate = dir.appendingPathComponent("\(baseName) \(index).zip").standardizedFileURL
        }
        return candidate
    }

    /// 提取压缩包基础名（兼容 `.tar.gz` / `.tar.bz2` / `.tar.xz` 等双扩展名）
    static func extractionBaseName(for archiveURL: URL) -> String {
        let name = archiveURL.lastPathComponent
        let lower = name.lowercased()
        for suffix in doubleTarExtensions where lower.hasSuffix(suffix) {
            let trimmed = String(name.dropLast(suffix.count))
            return trimmed.isEmpty ? "解压内容" : trimmed
        }
        let stripped = archiveURL.deletingPathExtension().lastPathComponent
        return stripped.isEmpty ? "解压内容" : stripped
    }

    /// 生成解压产物的唯一目标路径（自动避重名，如 `foo` -> `foo 2`、`report.txt` -> `report 2.txt`）
    static func uniqueExtractionDestinationURL(
        preferredName: String,
        in directory: URL,
        isDirectory: Bool,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> URL {
        let dir = directory.standardizedFileURL
        let sanitized = preferredName.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveName = sanitized.isEmpty ? "解压内容" : sanitized

        var candidate = dir.appendingPathComponent(effectiveName, isDirectory: isDirectory).standardizedFileURL
        guard fileExists(candidate.path) else {
            return candidate
        }

        let nsName = effectiveName as NSString
        let ext = isDirectory ? "" : nsName.pathExtension
        let hasValidExt = !ext.isEmpty && !(effectiveName.hasPrefix(".") && !effectiveName.dropFirst().contains("."))
        let base = hasValidExt ? nsName.deletingPathExtension : effectiveName

        var index = 1
        while fileExists(candidate.path) {
            index += 1
            let nextName = hasValidExt ? "\(base) \(index).\(ext)" : "\(base) \(index)"
            candidate = dir.appendingPathComponent(nextName, isDirectory: isDirectory).standardizedFileURL
        }
        return candidate
    }

    /// 校验归档条目路径列表，严格阻止路径穿越（Zip Slip / Tar Slip）
    static func validateArchiveEntryPaths(_ entries: [String], destinationDirectory: URL) throws {
        let baseDir = destinationDirectory.standardizedFileURL.path
        let basePrefix = baseDir.hasSuffix("/") ? baseDir : baseDir + "/"

        for raw in entries {
            let trimmed = raw.trimmingCharacters(in: .newlines)
            if trimmed.isEmpty { continue }

            if trimmed.contains("\0") {
                throw ArchiveError.unsafeArchivePath(trimmed)
            }
            if trimmed.hasPrefix("/") || trimmed.hasPrefix("\\") {
                throw ArchiveError.unsafeArchivePath(trimmed)
            }

            let normalizedSeparators = trimmed.replacingOccurrences(of: "\\", with: "/")
            let components = normalizedSeparators.split(separator: "/", omittingEmptySubsequences: false)
            if components.contains("..") {
                throw ArchiveError.unsafeArchivePath(trimmed)
            }

            let resolved = destinationDirectory
                .appendingPathComponent(normalizedSeparators)
                .standardizedFileURL
                .path
            if resolved != baseDir && !resolved.hasPrefix(basePrefix) {
                throw ArchiveError.unsafeArchivePath(trimmed)
            }
        }
    }

    // MARK: - Compression

    /// 后台异步压缩单个或多个文件/目录为 `.zip`（使用 macOS 原生 `ditto` 兼容中文与资源叉）
    func compress(
        sources: [URL],
        toDirectory destinationDirectory: URL? = nil
    ) async throws -> URL {
        let normalizedSources = sources.map(\.standardizedFileURL)
        guard !normalizedSources.isEmpty else {
            throw ArchiveError.emptySelection
        }
        guard Self.canCompress(normalizedSources) else {
            throw ArchiveError.unsupportedTarget(normalizedSources[0].path)
        }

        let targetDir = (destinationDirectory ?? normalizedSources[0].deletingLastPathComponent()).standardizedFileURL
        let destinationZip = Self.uniqueArchiveDestinationURL(for: normalizedSources, in: targetDir)

        try Task.checkCancellation()

        if normalizedSources.count == 1 {
            let singleSource = normalizedSources[0]
            do {
                _ = try await Self.runProcess(
                    executable: "/usr/bin/ditto",
                    arguments: ["-c", "-k", "--sequesterRsrc", "--keepParent", singleSource.path, destinationZip.path]
                )
                return destinationZip
            } catch {
                try? FileManager.default.removeItem(at: destinationZip)
                throw error
            }
        }

        // 多选：在临时暂存目录汇集后调用 ditto，确保压缩包顶层直接包含所选项目且保留资源叉
        let stagingDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacFileWindows-Compress-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: stagingDir) }

            for source in normalizedSources {
                try Task.checkCancellation()
                let isDir = Self.defaultIsFolderCheck(source)
                let stagedTarget = Self.uniqueExtractionDestinationURL(
                    preferredName: source.lastPathComponent,
                    in: stagingDir,
                    isDirectory: isDir
                )
                try await Task.detached(priority: .userInitiated) {
                    try FileManager.default.copyItem(at: source, to: stagedTarget)
                }.value
            }

            try Task.checkCancellation()
            _ = try await Self.runProcess(
                executable: "/usr/bin/ditto",
                arguments: ["-c", "-k", "--sequesterRsrc", stagingDir.path, destinationZip.path]
            )
            return destinationZip
        } catch {
            try? FileManager.default.removeItem(at: destinationZip)
            throw error
        }
    }

    // MARK: - Extraction

    /// 后台异步安全解压压缩包到目标目录（防路径穿越 + 自动避重名）
    func extract(
        archiveURL: URL,
        toDirectory destinationDirectory: URL? = nil
    ) async throws -> URL {
        let normalizedArchive = archiveURL.standardizedFileURL
        guard let format = Self.archiveFormat(for: normalizedArchive) else {
            throw ArchiveError.unsupportedArchiveFormat(normalizedArchive.lastPathComponent)
        }

        let targetDir = (destinationDirectory ?? normalizedArchive.deletingLastPathComponent()).standardizedFileURL

        try Task.checkCancellation()

        // 1. 先列出条目并校验是否存在路径穿越
        let entries = try await listEntries(in: normalizedArchive, format: format)
        try Self.validateArchiveEntryPaths(entries, destinationDirectory: targetDir)

        try Task.checkCancellation()

        // 2. 解压到同级（或临时）隔离目录，避免半成品污染目标目录
        let stagingDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacFileWindows-Extract-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: stagingDir) }

        switch format {
        case .zip:
            _ = try await Self.runProcess(
                executable: "/usr/bin/ditto",
                arguments: ["-x", "-k", normalizedArchive.path, stagingDir.path]
            )
        case .tar:
            _ = try await Self.runProcess(
                executable: "/usr/bin/tar",
                arguments: ["-xf", normalizedArchive.path, "--no-same-owner", "-C", stagingDir.path]
            )
        }

        try Task.checkCancellation()

        // 3. 过滤 __MACOSX 等系统辅助项，按单根 / 多根智能落地并避重名
        return try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let rawTopItems = try fm.contentsOfDirectory(
                at: stagingDir,
                includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
                options: []
            )
            let meaningfulItems = rawTopItems.filter { url in
                let name = url.lastPathComponent
                return name != "__MACOSX" && name != ".DS_Store"
            }

            if meaningfulItems.count == 1, let singleItem = meaningfulItems.first {
                let isDir = Self.defaultIsFolderCheck(singleItem)
                let finalURL = Self.uniqueExtractionDestinationURL(
                    preferredName: singleItem.lastPathComponent,
                    in: targetDir,
                    isDirectory: isDir
                )
                try fm.moveItem(at: singleItem, to: finalURL)
                return finalURL
            }

            let folderBase = Self.extractionBaseName(for: normalizedArchive)
            let finalFolder = Self.uniqueExtractionDestinationURL(
                preferredName: folderBase,
                in: targetDir,
                isDirectory: true
            )
            try fm.createDirectory(at: finalFolder, withIntermediateDirectories: true)
            for item in meaningfulItems {
                let dest = finalFolder.appendingPathComponent(item.lastPathComponent)
                try fm.moveItem(at: item, to: dest)
            }
            return finalFolder
        }.value
    }

    // MARK: - Process Helpers

    private func listEntries(in archiveURL: URL, format: ArchiveFormat) async throws -> [String] {
        switch format {
        case .zip:
            // zipinfo -1 在空 zip 时返回 exit code 1 或警告，此处处理空列表并放行正常校验
            let result = try await Self.runProcessAllowingStatus(
                executable: "/usr/bin/zipinfo",
                arguments: ["-1", archiveURL.path]
            )
            if result.status == 0 {
                return result.stdout.components(separatedBy: .newlines).filter { !$0.isEmpty }
            }
            if result.stderr.localizedCaseInsensitiveContains("empty") || result.stdout.isEmpty && result.status == 1 {
                return []
            }
            // 回退 unzip -Z1
            let fallback = try await Self.runProcess(
                executable: "/usr/bin/unzip",
                arguments: ["-Z1", archiveURL.path]
            )
            return fallback.stdout.components(separatedBy: .newlines).filter { !$0.isEmpty }

        case .tar:
            let result = try await Self.runProcess(
                executable: "/usr/bin/tar",
                arguments: ["-tf", archiveURL.path]
            )
            return result.stdout.components(separatedBy: .newlines).filter { !$0.isEmpty }
        }
    }

    private static func defaultIsFolderCheck(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        let isDir = values?.isDirectory ?? false
        let isPackage = values?.isPackage ?? false
        return isDir && !isPackage
    }

    private struct ProcessOutput: Sendable {
        let status: Int32
        let stdout: String
        let stderr: String
    }

    private static func runProcess(executable: String, arguments: [String]) async throws -> ProcessOutput {
        let output = try await runProcessAllowingStatus(executable: executable, arguments: arguments)
        if output.status != 0 {
            let reason = output.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            let fallback = output.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            let message = !reason.isEmpty ? reason : (!fallback.isEmpty ? fallback : "进程退出码 \(output.status)")
            throw ArchiveError.commandFailed(message)
        }
        return output
    }

    private final class OutputBuffer: @unchecked Sendable {
        private let lock = NSLock()
        private var stdout = Data()
        private var stderr = Data()

        func setStdout(_ data: Data) {
            lock.lock()
            stdout = data
            lock.unlock()
        }

        func setStderr(_ data: Data) {
            lock.lock()
            stderr = data
            lock.unlock()
        }

        func snapshot() -> (stdout: String, stderr: String) {
            lock.lock()
            defer { lock.unlock() }
            return (
                String(data: stdout, encoding: .utf8) ?? "",
                String(data: stderr, encoding: .utf8) ?? ""
            )
        }
    }

    private static func runProcessAllowingStatus(executable: String, arguments: [String]) async throws -> ProcessOutput {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let lock = NSLock()
                var didResume = false
                let resumeOnce: (Result<ProcessOutput, Error>) -> Void = { result in
                    lock.lock()
                    defer { lock.unlock() }
                    guard !didResume else { return }
                    didResume = true
                    continuation.resume(with: result)
                }

                let readGroup = DispatchGroup()
                let buffer = OutputBuffer()

                readGroup.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    buffer.setStdout(stdoutPipe.fileHandleForReading.readDataToEndOfFile())
                    readGroup.leave()
                }

                readGroup.enter()
                DispatchQueue.global(qos: .userInitiated).async {
                    buffer.setStderr(stderrPipe.fileHandleForReading.readDataToEndOfFile())
                    readGroup.leave()
                }

                process.terminationHandler = { terminated in
                    readGroup.notify(queue: DispatchQueue.global(qos: .userInitiated)) {
                        if Task.isCancelled {
                            resumeOnce(.failure(CancellationError()))
                            return
                        }
                        let (out, err) = buffer.snapshot()
                        resumeOnce(.success(ProcessOutput(status: terminated.terminationStatus, stdout: out, stderr: err)))
                    }
                }

                do {
                    try process.run()
                } catch {
                    try? stdoutPipe.fileHandleForWriting.close()
                    try? stderrPipe.fileHandleForWriting.close()
                    resumeOnce(.failure(ArchiveError.commandFailed("无法启动命令 \(executable)：\(error.localizedDescription)")))
                }
            }
        } onCancel: {
            if process.isRunning {
                process.terminate()
            }
        }
    }
}
