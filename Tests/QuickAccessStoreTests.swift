import XCTest
@testable import MacFileWindows

@MainActor
final class QuickAccessStoreTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacFileWindowsQA-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    func testPinUnpinReorderAndPersistence() throws {
        let storageFile = tempDir.appendingPathComponent("quick-access.json")
        let folderA = tempDir.appendingPathComponent("Alpha", isDirectory: true)
        let folderB = tempDir.appendingPathComponent("Beta", isDirectory: true)
        try FileManager.default.createDirectory(at: folderA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folderB, withIntermediateDirectories: true)

        let store = QuickAccessStore(storageURL: storageFile)
        let initialCount = store.items.count

        store.pin(folderA)
        store.pin(folderB)
        XCTAssertTrue(store.isPinned(folderA))
        XCTAssertTrue(store.isPinned(folderB))
        XCTAssertEqual(store.items.count, initialCount + 2)

        // 拖拽重排：把 Beta 移到 index 0
        store.move(from: store.items.count - 1, to: 0)
        XCTAssertEqual(store.items.first?.url, folderB.standardizedFileURL)

        // 重新从磁盘加载，校验持久化
        let reloaded = QuickAccessStore(storageURL: storageFile)
        XCTAssertEqual(reloaded.items.first?.url, folderB.standardizedFileURL)
        XCTAssertTrue(reloaded.isPinned(folderA))

        // 取消固定
        reloaded.unpin(folderA)
        XCTAssertFalse(reloaded.isPinned(folderA))
    }
}
