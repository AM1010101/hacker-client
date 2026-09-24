import Foundation
import SQLite3

final class NativeDatabase {
    static let shared = NativeDatabase()
    private var connection: OpaquePointer?
    private let lock = NSRecursiveLock()

    init(databaseURL: URL? = nil) {
        let url: URL
        if let databaseURL {
            url = databaseURL
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
                .appendingPathComponent("NativeHackerClient", isDirectory: true)
            url = support.appendingPathComponent("client.sqlite")
        }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard sqlite3_open(url.path, &connection) == SQLITE_OK else { return }
        sqlite3_exec(connection, "CREATE TABLE IF NOT EXISTS bookmarks (id INTEGER PRIMARY KEY, story BLOB NOT NULL)", nil, nil, nil)
    }

    deinit { if let connection { sqlite3_close(connection) } }

    func bookmarks() -> [Story] {
        lock.lock(); defer { lock.unlock() }
        guard let connection else { return [] }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(connection, "SELECT story FROM bookmarks ORDER BY id", -1, &statement, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(statement) }
        var result: [Story] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let bytes = sqlite3_column_blob(statement, 0) else { continue }
            let size = Int(sqlite3_column_bytes(statement, 0))
            let data = Data(bytes: bytes, count: size)
            if let story = try? JSONDecoder().decode(Story.self, from: data) { result.append(story) }
        }
        return result
    }

    func saveBookmark(_ story: Story) {
        guard let data = try? JSONEncoder().encode(story) else { return }
        lock.lock(); defer { lock.unlock() }
        guard let connection else { return }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(connection, "INSERT INTO bookmarks(id, story) VALUES(?, ?) ON CONFLICT(id) DO UPDATE SET story=excluded.story", -1, &statement, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, sqlite3_int64(story.id))
        data.withUnsafeBytes { bytes in
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            sqlite3_bind_blob(statement, 2, bytes.baseAddress, Int32(data.count), transient)
            sqlite3_step(statement)
        }
    }

    func removeBookmark(id: Int) {
        lock.lock(); defer { lock.unlock() }
        guard let connection else { return }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(connection, "DELETE FROM bookmarks WHERE id = ?", -1, &statement, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, sqlite3_int64(id))
        sqlite3_step(statement)
    }
}
