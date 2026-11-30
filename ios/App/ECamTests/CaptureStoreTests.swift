import XCTest
@testable import ECam

final class CaptureStoreTests: XCTestCase {
    private var dir: URL!
    private var store: CaptureStore!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        store = try CaptureStore(directory: dir)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
    }

    func testDirectoryExcludedFromBackup() throws {
        let values = try dir.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true)
    }

    func testSaveUsesRandomAgeFilenames() throws {
        let a = try store.save(ciphertext: Data("one".utf8))
        let b = try store.save(ciphertext: Data("two".utf8))
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(a.pathExtension, "age")
        XCTAssertNotNil(UUID(uuidString: a.deletingPathExtension().lastPathComponent))
        XCTAssertEqual(try Data(contentsOf: a), Data("one".utf8))
    }

    func testListsOnlyAgeFiles() throws {
        let saved = try store.save(ciphertext: Data("x".utf8))
        try Data("y".utf8).write(to: dir.appendingPathComponent("notes.txt"))
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("folder.age"), withIntermediateDirectories: true)
        XCTAssertEqual(try store.captures().map(\.lastPathComponent), [saved.lastPathComponent])
    }

    func testDeleteOnlyTouchesStoreDirectory() throws {
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).age")
        try Data("keep".utf8).write(to: outside)
        defer { try? FileManager.default.removeItem(at: outside) }

        let saved = try store.save(ciphertext: Data("x".utf8))
        try store.delete([saved, outside])
        XCTAssertFalse(FileManager.default.fileExists(atPath: saved.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path))
    }

    func testDeleteAll() throws {
        for i in 0..<3 { try store.save(ciphertext: Data([UInt8(i)])) }
        XCTAssertEqual(try store.captures().count, 3)
        try store.deleteAll()
        XCTAssertEqual(try store.captures().count, 0)
    }
}
