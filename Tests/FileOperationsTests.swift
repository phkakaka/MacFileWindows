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
}
