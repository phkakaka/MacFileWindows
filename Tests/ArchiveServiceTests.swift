import XCTest
@testable import MacFileWindows

final class ArchiveServiceTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacFileWindowsArchive-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    // MARK: - Naming & Conflict Avoidance

    func testUniqueArchiveDestinationNamingForSingleAndMultipleItems() {
        let dir = URL(fileURLWithPath: "/tmp/work")
        let folder = dir.appendingPathComponent("项目资料.v2")
        let file = dir.appendingPathComponent("会议纪要.docx")
        let dotfile = dir.appendingPathComponent(".gitignore")

        let folderMap: Set<String> = [folder.path]
        let isFolder: (URL) -> Bool = { folderMap.contains($0.standardizedFileURL.path) }

        // 1. 单个文件夹保留完整名称（即使含点号也不截断）
        let zip1 = ArchiveService.uniqueArchiveDestinationURL(
            for: [folder],
            in: dir,
            isDirectoryCheck: isFolder,
            fileExists: { _ in false }
        )
        XCTAssertEqual(zip1.lastPathComponent, "项目资料.v2.zip")

        // 2. 单个文件去扩展名，重名时递增 "foo 2.zip"、"foo 3.zip"
        let existingPaths: Set<String> = [
            dir.appendingPathComponent("会议纪要.zip").path,
            dir.appendingPathComponent("会议纪要 2.zip").path
        ]
        let zip2 = ArchiveService.uniqueArchiveDestinationURL(
            for: [file],
            in: dir,
            isDirectoryCheck: isFolder,
            fileExists: { existingPaths.contains($0) }
        )
        XCTAssertEqual(zip2.lastPathComponent, "会议纪要 3.zip")

        // 3. 点文件不截断为空
        let zip3 = ArchiveService.uniqueArchiveDestinationURL(
            for: [dotfile],
            in: dir,
            isDirectoryCheck: isFolder,
            fileExists: { _ in false }
        )
        XCTAssertEqual(zip3.lastPathComponent, ".gitignore.zip")

        // 4. 多选命名为 归档.zip，冲突递增 归档 2.zip
        let existingArchive: Set<String> = [dir.appendingPathComponent("归档.zip").path]
        let multiZip = ArchiveService.uniqueArchiveDestinationURL(
            for: [folder, file],
            in: dir,
            isDirectoryCheck: isFolder,
            fileExists: { existingArchive.contains($0) }
        )
        XCTAssertEqual(multiZip.lastPathComponent, "归档 2.zip")
    }

    func testExtractionNamingAndFormatDetection() {
        XCTAssertTrue(ArchiveService.isSupportedArchive(URL(fileURLWithPath: "/tmp/a.zip")))
        XCTAssertTrue(ArchiveService.isSupportedArchive(URL(fileURLWithPath: "/tmp/a.ZIP")))
        XCTAssertTrue(ArchiveService.isSupportedArchive(URL(fileURLWithPath: "/tmp/a.tar.gz")))
        XCTAssertTrue(ArchiveService.isSupportedArchive(URL(fileURLWithPath: "/tmp/a.tgz")))
        XCTAssertTrue(ArchiveService.isSupportedArchive(URL(fileURLWithPath: "/tmp/a.tar.xz")))
        XCTAssertFalse(ArchiveService.isSupportedArchive(URL(fileURLWithPath: "/tmp/folder.zip"), isFolder: true))
        XCTAssertFalse(ArchiveService.isSupportedArchive(URL(fileURLWithPath: "/tmp/readme.md")))

        XCTAssertEqual(ArchiveService.extractionBaseName(for: URL(fileURLWithPath: "/tmp/demo.tar.gz")), "demo")
        XCTAssertEqual(ArchiveService.extractionBaseName(for: URL(fileURLWithPath: "/tmp/备份包.zip")), "备份包")

        let dir = URL(fileURLWithPath: "/tmp/out")
        let existing: Set<String> = [
            dir.appendingPathComponent("report.txt").path,
            dir.appendingPathComponent("folder").path
        ]
        let uniqueFile = ArchiveService.uniqueExtractionDestinationURL(
            preferredName: "report.txt",
            in: dir,
            isDirectory: false,
            fileExists: { existing.contains($0) }
        )
        XCTAssertEqual(uniqueFile.lastPathComponent, "report 2.txt")

        let uniqueDir = ArchiveService.uniqueExtractionDestinationURL(
            preferredName: "folder",
            in: dir,
            isDirectory: true,
            fileExists: { existing.contains($0) }
        )
        XCTAssertEqual(uniqueDir.lastPathComponent, "folder 2")
    }

    func testRootPathsCannotBeCompressed() {
        XCTAssertFalse(ArchiveService.canCompress([]))
        XCTAssertFalse(ArchiveService.canCompress([URL(fileURLWithPath: "/")]))
        XCTAssertFalse(ArchiveService.canCompress([URL(fileURLWithPath: "/Volumes")]))
        XCTAssertTrue(ArchiveService.canCompress([tempDir]))
    }

    // MARK: - Path Traversal Protection

    func testValidateArchiveEntryPathsRejectsTraversalAndAbsolutePaths() {
        let dest = URL(fileURLWithPath: "/tmp/safe-extract")

        XCTAssertNoThrow(try ArchiveService.validateArchiveEntryPaths([
            "项目/",
            "项目/说明.txt",
            "项目/子目录/数据.json",
            "__MACOSX/._说明.txt"
        ], destinationDirectory: dest))

        XCTAssertThrowsError(try ArchiveService.validateArchiveEntryPaths([
            "safe.txt",
            "../evil.txt"
        ], destinationDirectory: dest))

        XCTAssertThrowsError(try ArchiveService.validateArchiveEntryPaths([
            "a/b/../../../etc/passwd"
        ], destinationDirectory: dest))

        XCTAssertThrowsError(try ArchiveService.validateArchiveEntryPaths([
            "/etc/hosts"
        ], destinationDirectory: dest))

        XCTAssertThrowsError(try ArchiveService.validateArchiveEntryPaths([
            "..\\windows-slip.txt"
        ], destinationDirectory: dest))
    }

    // MARK: - End-to-End Compression & Extraction (ditto / tar)

    func testCompressAndExtractDirectoryWithChineseNamesAndConflictAvoidance() async throws {
        let folder = tempDir.appendingPathComponent("测试目录", isDirectory: true)
        let nested = folder.appendingPathComponent("子目录", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let file = nested.appendingPathComponent("中文文档.txt")
        try "你好，MacFileWindows！".write(to: file, atomically: true, encoding: .utf8)

        let service = ArchiveService()

        // 第一次压缩 -> 测试目录.zip
        let zip1 = try await service.compress(sources: [folder], toDirectory: tempDir)
        XCTAssertEqual(zip1.lastPathComponent, "测试目录.zip")
        XCTAssertTrue(FileManager.default.fileExists(atPath: zip1.path))

        // 第二次压缩 -> 自动避重名 测试目录 2.zip
        let zip2 = try await service.compress(sources: [folder], toDirectory: tempDir)
        XCTAssertEqual(zip2.lastPathComponent, "测试目录 2.zip")
        XCTAssertTrue(FileManager.default.fileExists(atPath: zip2.path))

        // 原目录已存在，解压应自动避重名 -> 测试目录 2
        let extractedDir = try await service.extract(archiveURL: zip1, toDirectory: tempDir)
        XCTAssertEqual(extractedDir.lastPathComponent, "测试目录 2")
        let restoredFile = extractedDir
            .appendingPathComponent("子目录")
            .appendingPathComponent("中文文档.txt")
        XCTAssertEqual(try String(contentsOf: restoredFile, encoding: .utf8), "你好，MacFileWindows！")
    }

    func testCompressMultipleItemsAndExtractIntoNamedFolder() async throws {
        let f1 = tempDir.appendingPathComponent("alpha.txt")
        let f2 = tempDir.appendingPathComponent("beta.txt")
        try "AAA".write(to: f1, atomically: true, encoding: .utf8)
        try "BBB".write(to: f2, atomically: true, encoding: .utf8)

        let service = ArchiveService()
        let zipURL = try await service.compress(sources: [f1, f2], toDirectory: tempDir)
        XCTAssertEqual(zipURL.lastPathComponent, "归档.zip")

        // 多顶层项压缩包解压时，自动归拢到同名文件夹「归档」中，不污染当前目录
        let extractedFolder = try await service.extract(archiveURL: zipURL, toDirectory: tempDir)
        XCTAssertEqual(extractedFolder.lastPathComponent, "归档")
        XCTAssertEqual(try String(contentsOf: extractedFolder.appendingPathComponent("alpha.txt"), encoding: .utf8), "AAA")
        XCTAssertEqual(try String(contentsOf: extractedFolder.appendingPathComponent("beta.txt"), encoding: .utf8), "BBB")
    }

    func testExtractTarGzArchive() async throws {
        let srcDir = tempDir.appendingPathComponent("tar_src", isDirectory: true)
        try FileManager.default.createDirectory(at: srcDir, withIntermediateDirectories: true)
        try "tar payload".write(to: srcDir.appendingPathComponent("hello.txt"), atomically: true, encoding: .utf8)

        let tarGzURL = tempDir.appendingPathComponent("bundle.tar.gz")
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        proc.arguments = ["-czf", tarGzURL.path, "-C", tempDir.path, "tar_src"]
        try proc.run()
        proc.waitUntilExit()
        XCTAssertEqual(proc.terminationStatus, 0)

        let outDir = tempDir.appendingPathComponent("tar_out", isDirectory: true)
        try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

        let extracted = try await ArchiveService().extract(archiveURL: tarGzURL, toDirectory: outDir)
        XCTAssertEqual(extracted.lastPathComponent, "tar_src")
        XCTAssertEqual(
            try String(contentsOf: extracted.appendingPathComponent("hello.txt"), encoding: .utf8),
            "tar payload"
        )
    }
}
