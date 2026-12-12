import AppKit
import Foundation

enum FileConflictResolution: Sendable {
    case replace
    case keepBoth
    case skip
}

struct FileTransferProgress: Sendable {
    let currentIndex: Int
    let totalCount: Int
    let currentFileName: String
}

struct FileTransferResult: Sendable {
    let destinationURLs: [URL]
    let movedPairs: [(source: URL, destination: URL)]
}

enum FileSystemError: LocalizedError {
    case directoryUnreadable(URL, Error)
    case creationFailed(URL, Error)
    case renameFailed(URL, String)
    case operationFailed(String)

    var errorDescription: String? {
        switch self {
        case .directoryUnreadable(let url, let error):
            return "无法读取目录 \(url.path)：\(error.localizedDescription)"
        case .creationFailed(let url, let error):
            return "无法创建 \(url.lastPathComponent)：\(error.localizedDescription)"
        case .renameFailed(let url, let reason):
            return "无法重命名 \(url.lastPathComponent)：\(reason)"
        case .operationFailed(let reason):
            return reason
        }
    }
}

final class FileSystemService: Sendable {
    static let shared = FileSystemService()

    private static let resourceKeys: [URLResourceKey] = [
        .isDirectoryKey,
        .isHiddenKey,
        .isPackageKey,
        .isSymbolicLinkKey,
        .fileSizeKey,
        .contentModificationDateKey,
        .localizedTypeDescriptionKey
    ]

    func listDirectory(
        at url: URL,
        showHiddenFiles: Bool,
        sortDescriptor: FileSortDescriptor
    ) async throws -> [FileItem] {
        try await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let options: FileManager.DirectoryEnumerationOptions = showHiddenFiles ? [] : [.skipsHiddenFiles]
            let urls: [URL]
            do {
                urls = try fm.contentsOfDirectory(
                    at: url,
                    includingPropertiesForKeys: Self.resourceKeys,
                    options: options
                )
            } catch {
                throw FileSystemError.directoryUnreadable(url, error)
            }

            let keySet = Set(Self.resourceKeys)
            var items: [FileItem] = []
            items.reserveCapacity(urls.count)

            for childURL in urls {
                let values = try? childURL.resourceValues(forKeys: keySet)
                let isDirectory = values?.isDirectory ?? false
                let isHidden = values?.isHidden ?? childURL.lastPathComponent.hasPrefix(".")
                let isPackage = values?.isPackage ?? false
                let isSymlink = values?.isSymbolicLink ?? false
                let fileSize = values?.fileSize.map { Int64($0) }
                let modDate = values?.contentModificationDate
                let kind = values?.localizedTypeDescription ?? (isDirectory ? "文件夹" : "文稿")

                let item = FileItem(
                    url: childURL.standardizedFileURL,
                    name: childURL.lastPathComponent,
                    isDirectory: isDirectory,
                    isHidden: isHidden,
                    isPackage: isPackage,
                    isSymbolicLink: isSymlink,
                    size: (isDirectory && !isPackage) ? nil : fileSize,
                    dateModified: modDate,
                    kindDescription: kind
                )
                items.append(item)
            }

            return FileItem.sort(items, by: sortDescriptor)
        }.value
    }

    func createNewFolder(in directory: URL, baseName: String = "新建文件夹") throws -> URL {
        let fm = FileManager.default
        var candidate = directory.appendingPathComponent(baseName, isDirectory: true)
        var index = 1
        while fm.fileExists(atPath: candidate.path) {
            index += 1
            candidate = directory.appendingPathComponent("\(baseName) \(index)", isDirectory: true)
        }
        do {
            try fm.createDirectory(at: candidate, withIntermediateDirectories: false)
            return candidate.standardizedFileURL
        } catch {
            throw FileSystemError.creationFailed(candidate, error)
        }
    }

    func createNewFile(in directory: URL, baseName: String, fileExtension: String, initialContent: String = "") throws -> URL {
        let fm = FileManager.default
        var candidate = directory.appendingPathComponent("\(baseName).\(fileExtension)")
        var index = 1
        while fm.fileExists(atPath: candidate.path) {
            index += 1
            candidate = directory.appendingPathComponent("\(baseName) \(index).\(fileExtension)")
        }
        do {
            try initialContent.write(to: candidate, atomically: true, encoding: .utf8)
            return candidate.standardizedFileURL
        } catch {
            throw FileSystemError.creationFailed(candidate, error)
        }
    }

    func renameItem(at url: URL, to newName: String) throws -> URL {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("/") else {
            throw FileSystemError.renameFailed(url, "名称无效或包含非法字符 '/'")
        }
        let parent = url.deletingLastPathComponent()
        let destination = parent.appendingPathComponent(trimmed).standardizedFileURL
        if destination == url.standardizedFileURL {
            return destination
        }
        if FileManager.default.fileExists(atPath: destination.path) {
            throw FileSystemError.renameFailed(url, "已存在同名项目「\(trimmed)」")
        }
        do {
            try FileManager.default.moveItem(at: url, to: destination)
            return destination
        } catch {
            throw FileSystemError.renameFailed(url, error.localizedDescription)
        }
    }

    @discardableResult
    func trashItems(_ urls: [URL]) throws -> [URL] {
        var trashed: [URL] = []
        for url in urls {
            var resultingURL: NSURL?
            do {
                try FileManager.default.trashItem(at: url, resultingItemURL: &resultingURL)
                if let res = resultingURL as URL? {
                    trashed.append(res)
                }
            } catch {
                throw FileSystemError.operationFailed("移至废纸篓失败（\(url.lastPathComponent)）：\(error.localizedDescription)")
            }
        }
        return trashed
    }

    /// 永久立即删除指定文件/文件夹（不经过废纸篓）
    func deleteItemsImmediately(_ urls: [URL]) throws {
        for url in urls {
            do {
                try FileManager.default.removeItem(at: url)
            } catch {
                throw FileSystemError.operationFailed("立即删除失败（\(url.lastPathComponent)）：\(error.localizedDescription)")
            }
        }
    }

    /// 原地制作副本（支持单选/多选，自动避重名）
    func duplicateItems(_ urls: [URL]) async throws -> [URL] {
        let normalized = urls.map(\.standardizedFileURL)
        return try await Task.detached(priority: .userInitiated) {
            var created: [URL] = []
            created.reserveCapacity(normalized.count)
            for source in normalized {
                try Task.checkCancellation()
                let parent = source.deletingLastPathComponent().standardizedFileURL
                let target = self.uniqueDestinationURL(for: source, in: parent)
                do {
                    try FileManager.default.copyItem(at: source, to: target)
                    created.append(target)
                } catch {
                    throw FileSystemError.operationFailed("制作副本失败（\(source.lastPathComponent)）：\(error.localizedDescription)")
                }
            }
            return created
        }.value
    }

    /// 异步计算单个文件或整个目录树的大小及包含项数（支持 Task 取消）
    func calculateSize(at url: URL) async -> (bytes: Int64, itemCount: Int) {
        let target = url.standardizedFileURL
        return await Task.detached(priority: .utility) {
            Self.calculateSizeSync(at: target)
        }.value
    }

    private static func calculateSizeSync(at target: URL) -> (bytes: Int64, itemCount: Int) {
        let fm = FileManager.default
        let vals = try? target.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey])
        if vals?.isSymbolicLink == true || vals?.isDirectory != true {
            return (Int64(vals?.fileSize ?? 0), 1)
        }

        var totalBytes: Int64 = 0
        var count = 0
        guard let enumerator = fm.enumerator(
            at: target,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey],
            options: [],
            errorHandler: { _, _ in true }
        ) else {
            return (0, 0)
        }

        while let item = enumerator.nextObject() {
            if Task.isCancelled { break }
            guard let fileURL = item as? URL else { continue }
            count += 1
            let childVals = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
            if childVals?.isSymbolicLink != true, childVals?.isRegularFile == true, let size = childVals?.fileSize {
                totalBytes += Int64(size)
            }
        }
        return (totalBytes, count)
    }

    /// 唯一目标路径生成器（用于同目录副本或「保留两者」）
    func uniqueDestinationURL(for sourceURL: URL, in directory: URL, suffix: String = "副本") -> URL {
        let fm = FileManager.default
        let isDir = (try? sourceURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        let isPackage = (try? sourceURL.resourceValues(forKeys: [.isPackageKey]).isPackage) ?? false
        let treatsAsFile = !isDir || isPackage

        let ext = treatsAsFile ? sourceURL.pathExtension : ""
        let baseName = ext.isEmpty
            ? sourceURL.lastPathComponent
            : sourceURL.deletingPathExtension().lastPathComponent

        var candidate = directory.appendingPathComponent(sourceURL.lastPathComponent)
        var counter = 0
        while fm.fileExists(atPath: candidate.path) {
            counter += 1
            let namePart: String
            if counter == 1 {
                namePart = "\(baseName) \(suffix)"
            } else {
                namePart = "\(baseName) \(suffix) \(counter)"
            }
            let fullName = ext.isEmpty ? namePart : "\(namePart).\(ext)"
            candidate = directory.appendingPathComponent(fullName)
        }
        return candidate.standardizedFileURL
    }

    /// 判断两个路径是否位于同一磁盘卷（用于拖拽默认移动 vs 复制）
    func isSameVolume(_ urlA: URL, _ urlB: URL) -> Bool {
        let volA = try? urlA.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
        let volB = try? urlB.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
        if let volA, let volB {
            return volA.isEqual(volB)
        }
        return true
    }

    /// 异步执行批量复制或移动（支持同名冲突回调、进度汇报与 Task 取消）
    func transferItems(
        _ sourceURLs: [URL],
        to destinationDirectory: URL,
        isMove: Bool,
        resolveConflict: @escaping @Sendable (URL, URL) async -> FileConflictResolution,
        onProgress: @escaping @Sendable (FileTransferProgress) async -> Void
    ) async throws -> FileTransferResult {
        let destDir = destinationDirectory.standardizedFileURL
        var createdDestinations: [URL] = []
        var movedPairs: [(URL, URL)] = []

        for (index, rawSource) in sourceURLs.enumerated() {
            try Task.checkCancellation()
            let source = rawSource.standardizedFileURL
            await onProgress(FileTransferProgress(
                currentIndex: index + 1,
                totalCount: sourceURLs.count,
                currentFileName: source.lastPathComponent
            ))

            // 防止将文件夹复制/移动到自身或子目录中
            if destDir == source || destDir.path.hasPrefix(source.path + "/") {
                throw FileSystemError.operationFailed("不能将「\(source.lastPathComponent)」放入其自身目录中")
            }

            let sourceParent = source.deletingLastPathComponent().standardizedFileURL
            var targetURL = destDir.appendingPathComponent(source.lastPathComponent).standardizedFileURL

            if sourceParent == destDir {
                if isMove {
                    // 原地移动无变化，跳过
                    continue
                } else {
                    // 同目录复制：自动生成副本名称
                    targetURL = uniqueDestinationURL(for: source, in: destDir)
                }
            } else if FileManager.default.fileExists(atPath: targetURL.path) {
                let decision = await resolveConflict(source, targetURL)
                switch decision {
                case .skip:
                    continue
                case .keepBoth:
                    targetURL = uniqueDestinationURL(for: source, in: destDir)
                case .replace:
                    try FileManager.default.removeItem(at: targetURL)
                }
            }

            try await Task.detached(priority: .userInitiated) {
                if isMove {
                    try FileManager.default.moveItem(at: source, to: targetURL)
                } else {
                    try FileManager.default.copyItem(at: source, to: targetURL)
                }
            }.value

            createdDestinations.append(targetURL)
            if isMove {
                movedPairs.append((source, targetURL))
            }
        }

        return FileTransferResult(destinationURLs: createdDestinations, movedPairs: movedPairs)
    }

    @MainActor
    func openFile(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    @MainActor
    func openFiles(_ urls: [URL], withApplicationAt appURL: URL) {
        guard !urls.isEmpty else { return }
        let config = NSWorkspace.OpenConfiguration()
        NSWorkspace.shared.open(urls, withApplicationAt: appURL, configuration: config)
    }

    @MainActor
    func openWithApplications(for url: URL) -> [OpenWithAppInfo] {
        let workspace = NSWorkspace.shared
        let defaultURL = workspace.urlForApplication(toOpen: url)?.standardizedFileURL
        let rawApps = workspace.urlsForApplications(toOpen: url).map(\.standardizedFileURL)

        var seenPaths = Set<String>()
        var defaultEntry: OpenWithAppInfo?
        var otherEntries: [OpenWithAppInfo] = []

        func makeDisplayName(for appURL: URL) -> String {
            let raw = FileManager.default.displayName(atPath: appURL.path)
            if raw.lowercased().hasSuffix(".app") {
                return String(raw.dropLast(4))
            }
            return raw
        }

        if let defaultURL {
            seenPaths.insert(defaultURL.path)
            defaultEntry = OpenWithAppInfo(
                url: defaultURL,
                displayName: makeDisplayName(for: defaultURL),
                isDefault: true
            )
        }

        for appURL in rawApps where seenPaths.insert(appURL.path).inserted {
            otherEntries.append(OpenWithAppInfo(
                url: appURL,
                displayName: makeDisplayName(for: appURL),
                isDefault: false
            ))
        }

        otherEntries.sort {
            $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
        }

        if let defaultEntry {
            return [defaultEntry] + otherEntries
        }
        return otherEntries
    }

    @MainActor
    func revealInFinder(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls.map(\.standardizedFileURL))
    }

    @MainActor
    func openFolderInFinder(_ directoryURL: URL) {
        NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: directoryURL.standardizedFileURL.path)
    }

    @MainActor
    func icon(for url: URL) -> NSImage {
        let img = NSWorkspace.shared.icon(forFile: url.path)
        img.size = NSSize(width: 18, height: 18)
        return img
    }
}
