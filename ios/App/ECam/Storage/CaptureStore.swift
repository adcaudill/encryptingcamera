import Foundation

/// Stores encrypted captures (`.age` files) in a single directory.
///
/// In the app this is `Documents/`, which the Files app exposes
/// (`UIFileSharingEnabled`), so users can move captures to any File Provider,
/// AirDrop them, or copy them off over USB. Only ciphertext is ever written
/// here; this type never sees plaintext.
final class CaptureStore: Sendable {
    static let fileExtension = "age"

    let directory: URL

    /// - Parameter directory: Created if missing, and marked excluded from
    ///   device backups so ciphertext does not end up in iCloud or computer
    ///   backups by default.
    init(directory: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        var url = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
        self.directory = directory
    }

    /// The store backed by the app's Documents directory.
    static func documents() throws -> CaptureStore {
        let docs = try FileManager.default.url(
            for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        return try CaptureStore(directory: docs)
    }

    /// Writes one encrypted capture under a random name and returns its URL.
    /// The write is atomic, and the file is protected with `.complete` data
    /// protection (defense in depth; the content is already encrypted).
    @discardableResult
    func save(ciphertext: Data) throws -> URL {
        let url = directory
            .appendingPathComponent(UUID().uuidString.lowercased())
            .appendingPathExtension(Self.fileExtension)
        // Atomic so a partially written file never appears in Files. (Foundation
        // disallows combining .atomic with .withoutOverwriting; random UUID
        // names make collisions a non-issue.)
        try ciphertext.write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    /// All captures, oldest first. Ignores anything that isn't an `.age` file.
    func captures() throws -> [URL] {
        let keys: [URLResourceKey] = [.creationDateKey, .isRegularFileKey]
        let urls = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
        )
        let files = urls.filter {
            $0.pathExtension == Self.fileExtension
                && (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
        }
        return files.sorted { a, b in
            let da = (try? a.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            let db = (try? b.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
            return da < db
        }
    }

    /// Total size in bytes of the given captures.
    func totalSize(of urls: [URL]) -> Int64 {
        urls.reduce(0) { sum, url in
            sum + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    /// Deletes the given captures. Only files inside this store's directory are touched.
    func delete(_ urls: [URL]) throws {
        let fm = FileManager.default
        let dir = directory.standardizedFileURL.path
        for url in urls where url.deletingLastPathComponent().standardizedFileURL.path == dir {
            if fm.fileExists(atPath: url.path) {
                try fm.removeItem(at: url)
            }
        }
    }

    func deleteAll() throws {
        try delete(captures())
    }
}
