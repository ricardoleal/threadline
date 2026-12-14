import Foundation

@main
struct StoreLocationTests {
    static func main() throws {
        let fileManager = FileManager.default
        let directory = fileManager.temporaryDirectory
            .appending(path: "Threadline-store-tests-\(UUID().uuidString)")
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: directory) }

        let destination = directory.appending(path: StoreLocation.fileName)
        let legacy = directory.appending(path: StoreLocation.legacyFileName)
        func path(_ url: URL, _ suffix: String = "") -> String {
            url.path(percentEncoded: false) + suffix
        }

        // Nothing to migrate: the app-specific name is used and nothing is created.
        let fresh = StoreLocation.resolvedURL(in: directory)
        precondition(fresh == destination, "resolvedURL should point at the app-specific store")
        precondition(!fileManager.fileExists(atPath: path(destination)),
                     "resolvedURL must not create the store")
        print("ok: fresh install uses \(StoreLocation.fileName)")

        // Legacy store with both sidecars is migrated wholesale.
        let payloads: [(String, Data)] = [
            ("", Data("store".utf8)),
            ("-wal", Data("wal".utf8)),
            ("-shm", Data("shm".utf8))
        ]
        for (suffix, data) in payloads {
            try data.write(to: URL(fileURLWithPath: path(legacy, suffix)))
        }
        let migratedURL = StoreLocation.resolvedURL(in: directory)
        precondition(migratedURL == destination, "resolvedURL should migrate the legacy store")
        for (suffix, data) in payloads {
            let migrated = try Data(contentsOf: URL(fileURLWithPath: path(destination, suffix)))
            precondition(migrated == data,
                         "migrated \(StoreLocation.fileName)\(suffix) should keep its contents")
            precondition(!fileManager.fileExists(atPath: path(legacy, suffix)),
                         "migrated \(StoreLocation.legacyFileName)\(suffix) should be gone")
        }
        print("ok: legacy store migrated with sidecars")

        // A second call is a no-op rather than overwriting the migrated store.
        try Data("new".utf8).write(to: destination)
        try Data("stale".utf8).write(to: legacy)
        let second = try StoreLocation.migrate(in: directory)
        let kept = try Data(contentsOf: destination)
        precondition(second == destination, "migrate should return the app-specific store")
        precondition(kept == Data("new".utf8), "existing app-specific store must not be overwritten")
        precondition(fileManager.fileExists(atPath: path(legacy)),
                     "legacy store must be left alone when the destination exists")
        print("ok: existing store wins over a leftover legacy store")

        // Unwritable directory: migration fails and the legacy store stays in use.
        try fileManager.removeItem(at: destination)
        let unwritable = fileManager.temporaryDirectory
            .appending(path: "Threadline-store-tests-\(UUID().uuidString)")
        try fileManager.createDirectory(at: unwritable, withIntermediateDirectories: true)
        defer {
            try? fileManager.setAttributes([.posixPermissions: 0o700],
                                           ofItemAtPath: unwritable.path(percentEncoded: false))
            try? fileManager.removeItem(at: unwritable)
        }
        let unwritableLegacy = unwritable.appending(path: StoreLocation.legacyFileName)
        try Data("store".utf8).write(to: unwritableLegacy)
        try fileManager.setAttributes([.posixPermissions: 0o500],
                                      ofItemAtPath: unwritable.path(percentEncoded: false))
        let fallback = StoreLocation.resolvedURL(in: unwritable)
        precondition(fallback == unwritableLegacy,
                     "a failed migration must fall back to the legacy store")
        precondition(fileManager.fileExists(atPath: unwritableLegacy.path(percentEncoded: false)),
                     "a failed migration must leave the legacy store in place")
        print("ok: failed migration falls back to \(StoreLocation.legacyFileName)")

        print("StoreLocationTests passed")
    }
}
