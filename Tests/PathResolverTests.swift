import XCTest
@testable import MacFileWindows

final class PathResolverTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacFileWindowsTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    func testResolveExistingDirectory() throws {
        let sub = tempDir.appendingPathComponent("SubFolder", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)

        let result = PathResolver.resolve(sub.path, relativeTo: tempDir)
        XCTAssertEqual(result, .directory(sub.standardizedFileURL))
    }

    func testResolveExistingFileReturnsParent() throws {
        let file = tempDir.appendingPathComponent("readme.md")
        try "hello".write(to: file, atomically: true, encoding: .utf8)

        let result = PathResolver.resolve(file.path, relativeTo: tempDir)
        XCTAssertEqual(result, .file(url: file.standardizedFileURL, parent: tempDir.standardizedFileURL))
    }

    func testResolveQuotedAndEscapedPath() throws {
        let spacedDir = tempDir.appendingPathComponent("My Folder", isDirectory: true)
        try FileManager.default.createDirectory(at: spacedDir, withIntermediateDirectories: true)

        let quoted = "\"\(spacedDir.path)\""
        XCTAssertEqual(PathResolver.resolve(quoted, relativeTo: tempDir), .directory(spacedDir.standardizedFileURL))

        let escaped = spacedDir.path.replacingOccurrences(of: " ", with: "\\ ")
        XCTAssertEqual(PathResolver.resolve(escaped, relativeTo: tempDir), .directory(spacedDir.standardizedFileURL))
    }

    func testResolveRelativeAndTildePath() throws {
        let sub = tempDir.appendingPathComponent("Child", isDirectory: true)
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)

        XCTAssertEqual(PathResolver.resolve("..", relativeTo: sub), .directory(tempDir.standardizedFileURL))
        XCTAssertEqual(PathResolver.resolve("Child", relativeTo: tempDir), .directory(sub.standardizedFileURL))

        let homeResult = PathResolver.resolve("~", relativeTo: tempDir)
        XCTAssertEqual(homeResult, .directory(FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL))
    }

    func testResolveNonExistentPath() {
        let missing = tempDir.appendingPathComponent("does-not-exist-999").path
        XCTAssertEqual(PathResolver.resolve(missing, relativeTo: tempDir), .notFound(missing))
        XCTAssertEqual(PathResolver.resolve("   ", relativeTo: tempDir), .empty)
    }
}
