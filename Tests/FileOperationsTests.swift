import XCTest
@testable import MacFileWindows

final class FileOperationsTests: XCTestCase {
    private var tempDir: URL!
    private var destDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacFileWindowsOps-\(UUID().uuidString)", isDirectory: true)
        destDir = tempDir.appendingPathComponent("Dest", isDirectory: true)
        try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    func testCreateAndRenameFiles() throws {
        let service = FileSystemService()
        let txt1 = try service.createNewFile(in: tempDir, baseName: "笔记", fileExtension: "txt", initialContent: "abc")
        let txt2 = try service.createNewFile(in: tempDir, baseName: "笔记", fileExtension: "txt")
        XCTAssertEqual(txt1.lastPathComponent, "笔记.txt")
        XCTAssertEqual(txt2.lastPathComponent, "笔记 2.txt")

        let renamed = try service.renameItem(at: txt1, to: "说明.md")
        XCTAssertEqual(renamed.lastPathComponent, "说明.md")
        XCTAssertTrue(FileManager.default.fileExists(atPath: renamed.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: txt1.path))

        // 重名为已存在文件名应报错
        XCTAssertThrowsError(try service.renameItem(at: renamed, to: "笔记 2.txt"))
    }

    func testSameDirectoryCopyCreatesUniqueCopyAndCrossDirectoryMoveConflict() async throws {
        let service = FileSystemService()
        let src = try service.createNewFile(in: tempDir, baseName: "report", fileExtension: "txt", initialContent: "v1")

        // 1. 同目录复制自动生成副本
        let copyResult = try await service.transferItems(
            [src],
            to: tempDir,
            isMove: false,
            resolveConflict: { _, _ in .skip },
            onProgress: { _ in }
        )
        XCTAssertEqual(copyResult.destinationURLs.count, 1)
        XCTAssertEqual(copyResult.destinationURLs[0].lastPathComponent, "report 副本.txt")

        // 2. 跨目录重名移动 -> 选择保留两者
        _ = try service.createNewFile(in: destDir, baseName: "report", fileExtension: "txt", initialContent: "old")
        let moveResult = try await service.transferItems(
            [src],
            to: destDir,
            isMove: true,
            resolveConflict: { _, _ in .keepBoth },
            onProgress: { _ in }
        )
        XCTAssertEqual(moveResult.destinationURLs.count, 1)
        XCTAssertEqual(moveResult.destinationURLs[0].lastPathComponent, "report 副本.txt")
        XCTAssertFalse(FileManager.default.fileExists(atPath: src.path))
    }

    func testDuplicateItemsCreatesUniqueCopiesForFilesAndDirectories() async throws {
        let service = FileSystemService()
        let file = try service.createNewFile(in: tempDir, baseName: "memo", fileExtension: "md", initialContent: "# hi")
        let folder = try service.createNewFolder(in: tempDir, baseName: "资料包")
        _ = try service.createNewFile(in: folder, baseName: "inner", fileExtension: "txt", initialContent: "12345")

        let firstDup = try await service.duplicateItems([file, folder])
        XCTAssertEqual(firstDup.map(\.lastPathComponent), ["memo 副本.md", "资料包 副本"])

        let secondDup = try await service.duplicateItems([file, folder])
        XCTAssertEqual(secondDup.map(\.lastPathComponent), ["memo 副本 2.md", "资料包 副本 2"])

        // 目录大小计算
        let summary = await service.calculateSize(at: folder)
        XCTAssertEqual(summary.bytes, 5)
        XCTAssertEqual(summary.itemCount, 1)

        // 立即删除（永久删除）
        try service.deleteItemsImmediately(secondDup)
        XCTAssertFalse(FileManager.default.fileExists(atPath: secondDup[0].path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: secondDup[1].path))
    }
}
