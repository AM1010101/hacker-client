import CryptoKit
import Foundation
import SQLite3

struct CachedSummary: Equatable {
    var storyID: Int
    var kind: String
    var promptHash: String
    var osVersion: String
    var text: String
    var skipped: Int = 0
    var commentCount: Int = 0
    var coveredCount: Int = 0
    var updatedAt: TimeInterval = Date().timeIntervalSince1970
}

final class NativeDatabase {
    static let shared = NativeDatabase()
    private var connection: OpaquePointer?
    private let lock = NSRecursiveLock()

    static func stableHash(_ value: String) -> String {
        let digest = SHA256.hash(data: Data(value.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static var currentOSVersion: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }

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
        sqlite3_exec(connection, """
            CREATE TABLE IF NOT EXISTS ai_summaries (
                story_id INTEGER NOT NULL,
                kind TEXT NOT NULL,
                prompt_hash TEXT NOT NULL,
                os_version TEXT NOT NULL,
                text TEXT NOT NULL,
                skipped INTEGER NOT NULL DEFAULT 0,
                comment_count INTEGER NOT NULL DEFAULT 0,
                covered_count INTEGER NOT NULL DEFAULT 0,
                updated_at REAL NOT NULL DEFAULT 0,
                PRIMARY KEY (story_id, kind, prompt_hash, os_version)
            )
            """, nil, nil, nil)
    }

    deinit { if let connection { sqlite3_close(connection) } }

    func cachedSummary(storyID: Int, kind: String, promptHash: String, osVersion: String = NativeDatabase.currentOSVersion) -> CachedSummary? {
        lock.lock(); defer { lock.unlock() }
        guard let connection else { return nil }
        var statement: OpaquePointer?
        let sql = "SELECT text, skipped, comment_count, covered_count, updated_at FROM ai_summaries WHERE story_id = ? AND kind = ? AND prompt_hash = ? AND os_version = ?"
        guard sqlite3_prepare_v2(connection, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_int64(statement, 1, sqlite3_int64(storyID))
        sqlite3_bind_text(statement, 2, kind, -1, transient)
        sqlite3_bind_text(statement, 3, promptHash, -1, transient)
        sqlite3_bind_text(statement, 4, osVersion, -1, transient)
        guard sqlite3_step(statement) == SQLITE_ROW, let cText = sqlite3_column_text(statement, 0) else { return nil }
        return CachedSummary(
            storyID: storyID,
            kind: kind,
            promptHash: promptHash,
            osVersion: osVersion,
            text: String(cString: cText),
            skipped: Int(sqlite3_column_int(statement, 1)),
            commentCount: Int(sqlite3_column_int(statement, 2)),
            coveredCount: Int(sqlite3_column_int(statement, 3)),
            updatedAt: sqlite3_column_double(statement, 4)
        )
    }

    func saveCachedSummary(_ summary: CachedSummary) {
        lock.lock(); defer { lock.unlock() }
        guard let connection else { return }
        var statement: OpaquePointer?
        let sql = """
            INSERT INTO ai_summaries(story_id, kind, prompt_hash, os_version, text, skipped, comment_count, covered_count, updated_at)
            VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(story_id, kind, prompt_hash, os_version) DO UPDATE SET
                text = excluded.text,
                skipped = excluded.skipped,
                comment_count = excluded.comment_count,
                covered_count = excluded.covered_count,
                updated_at = excluded.updated_at
            """
        guard sqlite3_prepare_v2(connection, sql, -1, &statement, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_int64(statement, 1, sqlite3_int64(summary.storyID))
        sqlite3_bind_text(statement, 2, summary.kind, -1, transient)
        sqlite3_bind_text(statement, 3, summary.promptHash, -1, transient)
        sqlite3_bind_text(statement, 4, summary.osVersion, -1, transient)
        sqlite3_bind_text(statement, 5, summary.text, -1, transient)
        sqlite3_bind_int(statement, 6, Int32(summary.skipped))
        sqlite3_bind_int(statement, 7, Int32(summary.commentCount))
        sqlite3_bind_int(statement, 8, Int32(summary.coveredCount))
        sqlite3_bind_double(statement, 9, summary.updatedAt)
        sqlite3_step(statement)
    }

    func removeCachedSummary(storyID: Int, kind: String? = nil) {
        lock.lock(); defer { lock.unlock() }
        guard let connection else { return }
        var statement: OpaquePointer?
        let sql = kind == nil
            ? "DELETE FROM ai_summaries WHERE story_id = ?"
            : "DELETE FROM ai_summaries WHERE story_id = ? AND kind = ?"
        guard sqlite3_prepare_v2(connection, sql, -1, &statement, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        sqlite3_bind_int64(statement, 1, sqlite3_int64(storyID))
        if let kind { sqlite3_bind_text(statement, 2, kind, -1, transient) }
        sqlite3_step(statement)
    }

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
