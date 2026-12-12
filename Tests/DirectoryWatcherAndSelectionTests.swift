import AppKit
import CoreServices
import XCTest
@testable import MacFileWindows

final class DirectoryWatcherAndSelectionTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacFileWindowsSelection-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    // MARK: - DirectoryWatcher FSEvents Filtering

    func testDirectoryWatcherIgnoresDeepSubdirectoryEvents() {
        let watched = "/Users/tester"
        let deepPath = "/Users/tester/Library/Caches/com.apple.quicklook/cache.db"
        let flags = FSEventStreamEventFlags(kFSEventStreamEventFlagItemModified)

        XCTAssertFalse(
            DirectoryWatcher.shouldNotify(
                watchedPath: watched,
                eventPaths: [deepPath],
                eventFlags: [flags]
            )
        )
    }

    func testDirectoryWatcherIgnoresMetadataOnlyNoiseOnDirectChild() {
        let watched = "/Users/tester/Documents"
        let child = "/Users/tester/Documents/report.pdf"
        let xattrOnly = FSEventStreamEventFlags(
            kFSEventStreamEventFlagItemXattrMod
            | kFSEventStreamEventFlagItemFinderInfoMod
            | kFSEventStreamEventFlagItemChangeOwner
            | kFSEventStreamEventFlagItemIsFile
        )

        XCTAssertFalse(
            DirectoryWatcher.shouldNotify(
                watchedPath: watched,
                eventPaths: [child],
                eventFlags: [xattrOnly]
            )
        )
    }

    func testDirectoryWatcherIgnoresHistoryDoneControlEvent() {
        let watched = "/Users/tester/Documents"
        let historyDone = FSEventStreamEventFlags(kFSEventStreamEventFlagHistoryDone)

        XCTAssertFalse(
            DirectoryWatcher.shouldNotify(
                watchedPath: watched,
                eventPaths: [watched],
                eventFlags: [historyDone]
            )
        )
    }

    func testDirectoryWatcherNotifiesOnDirectChildStructureOrContentChange() {
        let watched = "/Users/tester/Documents/"
        let child = "/Users/tester/Documents/notes.md"

        let relevantFlags: [FSEventStreamEventFlags] = [
            FSEventStreamEventFlags(kFSEventStreamEventFlagItemCreated),
            FSEventStreamEventFlags(kFSEventStreamEventFlagItemRemoved),
            FSEventStreamEventFlags(kFSEventStreamEventFlagItemRenamed),
            FSEventStreamEventFlags(kFSEventStreamEventFlagItemModified),
            FSEventStreamEventFlags(kFSEventStreamEventFlagItemInodeMetaMod)
        ]

        for flag in relevantFlags {
            XCTAssertTrue(
                DirectoryWatcher.shouldNotify(
                    watchedPath: watched,
                    eventPaths: [child],
                    eventFlags: [flag]
                ),
                "Expected flag \(flag) on direct child to trigger reload"
            )
        }
    }

    func testDirectoryWatcherNotifiesOnForceReloadFlags() {
        let watched = "/Users/tester/Documents"
        let mustScan = FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs)
        let rootChanged = FSEventStreamEventFlags(kFSEventStreamEventFlagRootChanged)

        XCTAssertTrue(
            DirectoryWatcher.shouldNotify(
                watchedPath: watched,
                eventPaths: ["/Users/tester/Documents/sub/nested"],
                eventFlags: [mustScan]
            )
        )
        XCTAssertTrue(
            DirectoryWatcher.shouldNotify(
                watchedPath: watched,
                eventPaths: [watched],
                eventFlags: [rootChanged]
            )
        )
    }

    // MARK: - FileListViewController Selection Preservation

    @MainActor
    func testFileListPreservesSelectionAcrossSameDirectoryReloadWithoutTransientEmptyCallback() {
        let vc = FileListViewController()
        _ = vc.view

        let fileA = makeFileItem(name: "a.txt", size: 10)
        let fileB = makeFileItem(name: "b.txt", size: 20)
        let fileC = makeFileItem(name: "c.txt", size: 30)

        var recordedSelections: [[URL]] = []
        vc.actions.onSelectionChanged = { selected in
            recordedSelections.append(selected.map(\.url))
        }

        // 初次加载并点选 b.txt
        vc.update(directoryURL: tempDir, items: [fileA, fileB], sortDescriptor: .default)
        vc.selectItems(urls: [fileB.url])
        XCTAssertEqual(vc.selectedItems().map(\.url), [fileB.url])

        recordedSelections.removeAll()

        // 模拟目录刷新（新增 c.txt 且重新排序导致 b.txt 行号变化），不传 revealURL
        vc.update(
            directoryURL: tempDir,
            items: [fileC, fileB, fileA],
            sortDescriptor: FileSortDescriptor(column: .name, ascending: false),
            selectedURLs: [fileB.url]
        )

        XCTAssertEqual(vc.selectedItems().map(\.url), [fileB.url])
        XCTAssertEqual(recordedSelections, [[fileB.url]], "刷新过程中不应发出中间态空选中回调")
    }

    @MainActor
    func testFileListPreservesMultiSelectionAndDropsDeletedItems() {
        let vc = FileListViewController()
        _ = vc.view

        let fileA = makeFileItem(name: "a.txt", size: 10)
        let fileB = makeFileItem(name: "b.txt", size: 20)
        let fileC = makeFileItem(name: "c.txt", size: 30)

        vc.update(directoryURL: tempDir, items: [fileA, fileB, fileC], sortDescriptor: .default)
        vc.selectItems(urls: [fileA.url, fileC.url])
        XCTAssertEqual(Set(vc.selectedItems().map(\.url)), Set([fileA.url, fileC.url]))

        // 删除 c.txt 后同目录刷新（不显式传 selectedURLs 也应自动沿用当前目录残留选中）
        vc.update(directoryURL: tempDir, items: [fileA, fileB], sortDescriptor: .default)
        XCTAssertEqual(vc.selectedItems().map(\.url), [fileA.url])

        // 切换到新目录时清空旧目录选中
        let otherDir = tempDir.appendingPathComponent("other", isDirectory: true)
        vc.update(directoryURL: otherDir, items: [fileB], sortDescriptor: .default)
        XCTAssertTrue(vc.selectedItems().isEmpty)
    }

    @MainActor
    func testFileListRevealURLTakesPrecedenceOverPreservedSelection() {
        let vc = FileListViewController()
        _ = vc.view

        let fileA = makeFileItem(name: "a.txt", size: 10)
        let fileB = makeFileItem(name: "b.txt", size: 20)

        vc.update(
            directoryURL: tempDir,
            items: [fileA, fileB],
            sortDescriptor: .default,
            revealURL: fileB.url,
            selectedURLs: [fileA.url]
        )
        XCTAssertEqual(vc.selectedItems().map(\.url), [fileB.url])
    }

    // MARK: - PreviewPaneView Idempotency

    @MainActor
    func testPreviewPaneDoesNotReloadSameUnchangedFile() {
        let previewPane = PreviewPaneView(frame: NSRect(x: 0, y: 0, width: 280, height: 480))
        let modDate = Date(timeIntervalSince1970: 1_700_000_000)
        let fileA = makeFileItem(name: "sample.txt", size: 128, dateModified: modDate)

        previewPane.update(selectedItems: [fileA], currentDirectoryURL: tempDir, directoryItemCount: 3)
        XCTAssertEqual(previewPane.displayedPreviewFileURL, fileA.url)
        XCTAssertEqual(previewPane.previewLoadCount, 1)

        // 模拟同目录刷新后再次传入相同的选中项，不应重复重载 QLPreviewView
        previewPane.update(selectedItems: [fileA], currentDirectoryURL: tempDir, directoryItemCount: 4)
        XCTAssertEqual(previewPane.displayedPreviewFileURL, fileA.url)
        XCTAssertEqual(previewPane.previewLoadCount, 1)

        // 当文件本身修改（size 变化）时仍保持预览 URL 且不重新清空
        let modifiedA = makeFileItem(name: "sample.txt", size: 256, dateModified: modDate.addingTimeInterval(60))
        previewPane.update(selectedItems: [modifiedA], currentDirectoryURL: tempDir, directoryItemCount: 4)
        XCTAssertEqual(previewPane.displayedPreviewFileURL, fileA.url)
        XCTAssertEqual(previewPane.previewLoadCount, 1)

        // 清空选中后退出文件预览
        previewPane.update(selectedItems: [], currentDirectoryURL: tempDir, directoryItemCount: 4)
        XCTAssertNil(previewPane.displayedPreviewFileURL)
    }

    // MARK: - Helpers

    private func makeFileItem(name: String, size: Int64, dateModified: Date? = nil) -> FileItem {
        let url = tempDir.appendingPathComponent(name).standardizedFileURL
        return FileItem(
            url: url,
            name: name,
            isDirectory: false,
            isHidden: false,
            isPackage: false,
            isSymbolicLink: false,
            size: size,
            dateModified: dateModified,
            kindDescription: "文本文稿"
        )
    }
}
