import Foundation

enum SearchMode: Equatable, Sendable {
    case currentDirectory
    case spotlight
}

struct SpotlightResultItem: Identifiable, Hashable, Sendable {
    let url: URL
    let name: String
    let parentPath: String
    let isDirectory: Bool
    let size: Int64?
    let dateModified: Date?
    let kindDescription: String

    var id: URL { url }

    func toFileItem() -> FileItem {
        FileItem(
            url: url,
            name: name,
            isDirectory: isDirectory,
            isHidden: name.hasPrefix("."),
            isPackage: false,
            isSymbolicLink: false,
            size: isDirectory ? nil : size,
            dateModified: dateModified,
            kindDescription: kindDescription
        )
    }
}

@MainActor
final class SpotlightSearchService {
    var onResults: (([FileItem]) -> Void)?

    private var metadataQuery: NSMetadataQuery?
    private var observers: [NSObjectProtocol] = []
    private var localTask: Task<Void, Never>?

    func cancel() {
        localTask?.cancel()
        localTask = nil
        stopSpotlightQuery()
    }

    func searchSpotlight(query text: String, maxResults: Int = 200) {
        cancel()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            onResults?([])
            return
        }

        let query = NSMetadataQuery()
        query.searchScopes = [NSMetadataQueryLocalComputerScope]
        query.predicate = NSPredicate(format: "%K CONTAINS[cd] %@", NSMetadataItemFSNameKey, trimmed)
        query.sortDescriptors = [
            NSSortDescriptor(key: NSMetadataItemFSContentChangeDateKey, ascending: false)
        ]

        let center = NotificationCenter.default
        let updateObs = center.addObserver(
            forName: .NSMetadataQueryDidUpdate,
            object: query,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.emitSpotlightResults(from: query, limit: maxResults)
            }
        }
        let finishObs = center.addObserver(
            forName: .NSMetadataQueryDidFinishGathering,
            object: query,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.emitSpotlightResults(from: query, limit: maxResults)
            }
        }

        self.observers = [updateObs, finishObs]
        self.metadataQuery = query
        query.start()
    }

    /// 本地目录递归文件名搜索（当用户在当前目录输入较长关键词时也可快速匹配子目录）
    func searchLocalRecursive(in directory: URL, query text: String, showHidden: Bool, maxResults: Int = 300) {
        cancel()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            onResults?([])
            return
        }

        localTask = Task { [weak self] in
            let matches: [FileItem] = await Task.detached(priority: .userInitiated) {
                let fm = FileManager.default
                let keys: [URLResourceKey] = [
                    .isDirectoryKey, .isHiddenKey, .isPackageKey,
                    .fileSizeKey, .contentModificationDateKey, .localizedTypeDescriptionKey
                ]
                var opts: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
                if !showHidden {
                    opts.insert(.skipsHiddenFiles)
                }
                guard let enumerator = fm.enumerator(
                    at: directory,
                    includingPropertiesForKeys: keys,
                    options: opts
                ) else {
                    return []
                }

                var found: [FileItem] = []
                while let nextURL = enumerator.nextObject() as? URL {
                    if Task.isCancelled || found.count >= maxResults { break }
                    let name = nextURL.lastPathComponent
                    guard name.localizedCaseInsensitiveContains(trimmed) else { continue }
                    let vals = try? nextURL.resourceValues(forKeys: Set(keys))
                    let isDir = vals?.isDirectory ?? false
                    let isPkg = vals?.isPackage ?? false
                    found.append(FileItem(
                        url: nextURL.standardizedFileURL,
                        name: name,
                        isDirectory: isDir,
                        isHidden: vals?.isHidden ?? name.hasPrefix("."),
                        isPackage: isPkg,
                        isSymbolicLink: false,
                        size: (isDir && !isPkg) ? nil : vals?.fileSize.map { Int64($0) },
                        dateModified: vals?.contentModificationDate,
                        kindDescription: vals?.localizedTypeDescription ?? (isDir ? "文件夹" : "文稿")
                    ))
                }
                return FileItem.sort(found, by: .default)
            }.value

            guard !Task.isCancelled else { return }
            self?.onResults?(matches)
        }
    }

    private func emitSpotlightResults(from query: NSMetadataQuery, limit: Int) {
        query.disableUpdates()
        defer { query.enableUpdates() }

        let count = min(query.resultCount, limit)
        var items: [FileItem] = []
        items.reserveCapacity(count)

        for idx in 0..<count {
            guard let mdItem = query.result(at: idx) as? NSMetadataItem,
                  let path = mdItem.value(forAttribute: NSMetadataItemPathKey) as? String else { continue }
            let url = URL(fileURLWithPath: path).standardizedFileURL
            let name = (mdItem.value(forAttribute: NSMetadataItemFSNameKey) as? String) ?? url.lastPathComponent
            let contentType = mdItem.value(forAttribute: NSMetadataItemContentTypeKey) as? String
            let isDir = contentType == "public.folder"
            let size = (mdItem.value(forAttribute: NSMetadataItemFSSizeKey) as? NSNumber)?.int64Value
            let date = mdItem.value(forAttribute: NSMetadataItemFSContentChangeDateKey) as? Date
            let parent = url.deletingLastPathComponent().path

            items.append(FileItem(
                url: url,
                name: name,
                isDirectory: isDir,
                isHidden: name.hasPrefix("."),
                isPackage: false,
                isSymbolicLink: false,
                size: isDir ? nil : size,
                dateModified: date,
                kindDescription: parent
            ))
        }
        onResults?(items)
    }

    private func stopSpotlightQuery() {
        for obs in observers {
            NotificationCenter.default.removeObserver(obs)
        }
        observers.removeAll()
        metadataQuery?.stop()
        metadataQuery = nil
    }
}
