import Foundation
import GRDB

/// Build a private, memory-only index on first search. Compare revisions inside the
/// caller's read snapshot so app and CLI edits never return stale search results.
final class ClipSearch: Sendable {
    private let index: DatabaseQueue

    init() throws {
        var config = Configuration()
        config.prepareDatabase { try $0.execute(sql: "PRAGMA temp_store = MEMORY") }
        index = try DatabaseQueue(configuration: config)
        try index.write { db in
            try db.execute(sql: """
                CREATE VIRTUAL TABLE words USING fts5(content, source, content='');
                CREATE TABLE snapshot(revision INTEGER);
                """)
        }
    }

    func matchingIDs(_ search: String, in db: Database) throws -> String {
        let version = try Int64.fetchOne(db, sql: "SELECT revision FROM clip_protection")
        return try index.write { memory in
            if try Int64.fetchOne(memory, sql: "SELECT revision FROM snapshot") != version {
                try memory.execute(sql: "INSERT INTO words(words) VALUES('delete-all')")
                let insert = try memory.makeStatement(sql: "INSERT INTO words(rowid, content, source) VALUES (?, ?, ?)")
                let rows = try Row.fetchCursor(db, sql: """
                    SELECT id, clip_read(content, 'content', contentHash),
                           clip_read(sourceAppName, 'sourceAppName', contentHash) FROM clip_items
                    """)
                while let row = try rows.next() {
                    try insert.execute(arguments: [row[0] as Int64, row[1] as String, row[2] as String?])
                }
                try memory.execute(sql: "DELETE FROM snapshot")
                try memory.execute(sql: "INSERT INTO snapshot VALUES (?)", arguments: [version])
            }
            let ids = try Int64.fetchAll(memory, sql: "SELECT rowid FROM words WHERE words MATCH ?",
                                         arguments: [DatabaseManager.sanitizeFTS5Query(search)])
            return String(decoding: try JSONEncoder().encode(ids), as: UTF8.self)
        }
    }

    func release() throws {
        try index.write { db in
            try db.execute(sql: "INSERT INTO words(words) VALUES('delete-all'); DELETE FROM snapshot")
        }
        index.releaseMemory()
    }
}
