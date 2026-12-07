import XCTest
@testable import MacFileWindows

final class FileSystemServiceTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacFileWindowsFS-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        try FileManager.default.createDirectory(at: tempDir.appendingPathComponent("z_folder"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: tempDir.appendingPathComponent("a_folder"), withIntermediateDirectories: true)
        try "small".write(to: tempDir.appendingPathComponent("a_file.txt"), atomically: true, encoding: .utf8)
        try "larger content here".write(to: tempDir.appendingPathComponent("z_file.txt"), atomically: true, encoding: .utf8)
        try "secret".write(to: tempDir.appendingPathComponent(".hidden"), atomically: true, encoding: .utf8)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    func testFoldersAlwaysPinnedOnTopRegardlessOfSortOrder() async throws {
        let service = FileSystemService()

        let asc = try await service.listDirectory(
            at: tempDir,
            showHiddenFiles: false,
            sortDescriptor: FileSortDescriptor(column: .name, ascending: true)
        )
        XCTAssertEqual(asc.map(\.name), ["a_folder", "z_folder", "a_file.txt", "z_file.txt"])

        let desc = try await service.listDirectory(
            at: tempDir,
            showHiddenFiles: false,
            sortDescriptor: FileSortDescriptor(column: .name, ascending: false)
        )
        XCTAssertEqual(desc.map(\.name), ["z_folder", "a_folder", "z_file.txt", "a_file.txt"])
    }

    func testShowHiddenFilesToggle() async throws {
        let service = FileSystemService()

        let hiddenOff = try await service.listDirectory(
            at: tempDir,
            showHiddenFiles: false,
            sortDescriptor: .default
        )
        XCTAssertFalse(hiddenOff.contains { $0.name == ".hidden" })

        let hiddenOn = try await service.listDirectory(
            at: tempDir,
            showHiddenFiles: true,
            sortDescriptor: .default
        )
        XCTAssertTrue(hiddenOn.contains { $0.name == ".hidden" })
    }
}
