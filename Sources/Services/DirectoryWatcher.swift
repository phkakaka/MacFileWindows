import CoreServices
import Foundation

/// 基于 macOS FSEvents 的实时目录变更监听器（带防抖）
@MainActor
final class DirectoryWatcher {
    private var streamRef: FSEventStreamRef?
    private var debounceWorkItem: DispatchWorkItem?
    private var watchedPath: String?
    private var onChange: (() -> Void)?

    private static let forceReloadFlags: FSEventStreamEventFlags = FSEventStreamEventFlags(
        kFSEventStreamEventFlagMustScanSubDirs
        | kFSEventStreamEventFlagUserDropped
        | kFSEventStreamEventFlagKernelDropped
        | kFSEventStreamEventFlagRootChanged
        | kFSEventStreamEventFlagMount
        | kFSEventStreamEventFlagUnmount
    )

    private static let ignoredControlFlags: FSEventStreamEventFlags = FSEventStreamEventFlags(
        kFSEventStreamEventFlagHistoryDone
        | kFSEventStreamEventFlagEventIdsWrapped
    )

    private static let relevantContentFlags: FSEventStreamEventFlags = FSEventStreamEventFlags(
        kFSEventStreamEventFlagItemCreated
        | kFSEventStreamEventFlagItemRemoved
        | kFSEventStreamEventFlagItemRenamed
        | kFSEventStreamEventFlagItemModified
        | kFSEventStreamEventFlagItemInodeMetaMod
    )

    nonisolated static func normalizePath(_ path: String) -> String {
        guard path != "/" else { return "/" }
        var normalized = URL(fileURLWithPath: path).standardizedFileURL.path
        while normalized.count > 1 && normalized.hasSuffix("/") {
            normalized.removeLast()
        }
        return normalized
    }

    nonisolated static func parentPath(of normalizedPath: String) -> String? {
        guard normalizedPath != "/" else { return nil }
        let parent = (normalizedPath as NSString).deletingLastPathComponent
        return parent.isEmpty ? "/" : parent
    }

    /// 过滤 FSEvents 事件：
    /// 1. 仅响应当前目录本身或其直接子项的事件，忽略深层子目录变动（避免子树噪音频繁触发刷新）；
    /// 2. 忽略纯扩展属性/FinderInfo/属主等元数据噪声（常见于 QuickLook 预览、Spotlight 读取）。
    nonisolated static func shouldNotify(
        watchedPath: String,
        eventPaths: [String],
        eventFlags: [FSEventStreamEventFlags]
    ) -> Bool {
        let watched = normalizePath(watchedPath)
        let count = min(eventPaths.count, eventFlags.count)
        for index in 0..<count {
            let flags = eventFlags[index]
            if (flags & forceReloadFlags) != 0 {
                return true
            }
            if flags != 0 && (flags & ~ignoredControlFlags) == 0 {
                continue
            }

            let eventPath = normalizePath(eventPaths[index])
            let isWatchedDir = (eventPath == watched)
            let isDirectChild = (parentPath(of: eventPath) == watched)
            guard isWatchedDir || isDirectChild else {
                continue
            }

            if flags == 0 || (flags & relevantContentFlags) != 0 {
                return true
            }
        }
        return false
    }

    func watch(directory url: URL, onChange: @escaping () -> Void) {
        let path = Self.normalizePath(url.resolvingSymlinksInPath().standardizedFileURL.path)
        if watchedPath == path && streamRef != nil {
            self.onChange = onChange
            return
        }
        stop()

        self.watchedPath = path
        self.onChange = onChange

        let pathsToWatch = [path] as CFArray
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )

        let callback: FSEventStreamCallback = { _, info, numEvents, eventPathsPointer, eventFlagsPointer, _ in
            guard let info, numEvents > 0 else { return }
            let watcher = Unmanaged<DirectoryWatcher>.fromOpaque(info).takeUnretainedValue()
            let cfPaths = Unmanaged<CFArray>.fromOpaque(eventPathsPointer).takeUnretainedValue()
            let paths = (cfPaths as? [String]) ?? []
            let flags = Array(UnsafeBufferPointer(start: eventFlagsPointer, count: numEvents))
            DispatchQueue.main.async {
                watcher.handleEvents(paths: paths, flags: flags)
            }
        }

        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes
            | kFSEventStreamCreateFlagNoDefer
            | kFSEventStreamCreateFlagFileEvents
        )

        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            pathsToWatch,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.25,
            flags
        ) else { return }

        FSEventStreamSetDispatchQueue(stream, DispatchQueue.global(qos: .utility))
        FSEventStreamStart(stream)
        self.streamRef = stream
    }

    func stop() {
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        if let stream = streamRef {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            streamRef = nil
        }
        watchedPath = nil
    }

    private func handleEvents(paths: [String], flags: [FSEventStreamEventFlags]) {
        guard let watchedPath else { return }
        guard Self.shouldNotify(watchedPath: watchedPath, eventPaths: paths, eventFlags: flags) else {
            return
        }
        scheduleNotify()
    }

    private func scheduleNotify() {
        debounceWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.onChange?()
        }
        debounceWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: work)
    }

    deinit {
        if let stream = streamRef {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }
}
