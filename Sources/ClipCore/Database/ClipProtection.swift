import CryptoKit
import Foundation
import GRDB

/// Encrypt before binding SQL parameters. Only projections requested by a reader are opened.
struct ClipProtection: Sendable {
    private let encryptionKey: SymmetricKey
    private let identityKey: SymmetricKey

    init(key: SymmetricKey) {
        encryptionKey = HKDF<SHA256>.deriveKey(inputKeyMaterial: key, info: Data("Auvylet/fields/v1".utf8), outputByteCount: 32)
        identityKey = HKDF<SHA256>.deriveKey(inputKeyMaterial: key, info: Data("Auvylet/identity/v1".utf8), outputByteCount: 32)
    }

    func identity(content: String, files: [String], imageHash: String?) throws -> String {
        let bytes: Data
        if !files.isEmpty {
            bytes = Data("files:".utf8) + (try JSONEncoder().encode(files))
        } else if let imageHash {
            bytes = Data("image:\(imageHash)".utf8)
        } else {
            bytes = Data("text:".utf8) + Data(content.utf8)
        }
        return Data(HMAC<SHA256>.authenticationCode(for: bytes, using: identityKey)).base64EncodedString()
    }

    func seal(_ data: Data, _ field: String, _ hash: String) throws -> Data {
        let context = Data("\(field):\(hash)".utf8)
        let box = try AES.GCM.seal(data, using: encryptionKey, authenticating: context)
        guard let sealed = box.combined else { throw ClipEncryptionManager.EncryptionError.encryptionFailed }
        return sealed
    }

    func text(_ value: String?, _ field: String, _ hash: String) throws -> Data? {
        try value.map { try seal(Data($0.utf8), field, hash) }
    }

    private func open(_ data: Data, _ field: String, _ hash: String) throws -> Data {
        try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: encryptionKey,
                         authenticating: Data("\(field):\(hash)".utf8))
    }

    static let summary = """
        id, formatType, isPinned, copyCount, charCount, lineCount, byte_size, createdAt, updatedAt, thumbnailFilename,
        clip_read(previewText, 'previewText', contentHash) AS previewText,
        clip_read(sourceAppBundleId, 'sourceAppBundleId', contentHash) AS sourceAppBundleId,
        clip_read(sourceAppName, 'sourceAppName', contentHash) AS sourceAppName,
        clip_read(fileURL, 'fileURL', contentHash) AS fileURL
        """
    static let full = summary + """
        , contentHash, clip_read(content, 'content', contentHash) AS content,
        clip_read(rtfData, 'rtfData', contentHash) AS rtfData,
        clip_read(htmlContent, 'htmlContent', contentHash) AS htmlContent,
        clip_read(additionalFileURLs, 'additionalFileURLs', contentHash) AS additionalFileURLs
        """

    func install(in db: Database) {
        db.add(function: DatabaseFunction("clip_read", argumentCount: 3) { values in
            if values[0].isNull { return nil }
            guard let bytes = Data.fromDatabaseValue(values[0]),
                  let field = String.fromDatabaseValue(values[1]),
                  let hash = String.fromDatabaseValue(values[2]) else {
                throw ClipEncryptionManager.EncryptionError.decryptionFailed
            }
            let data = try open(bytes, field, hash)
            if field == "rtfData" { return data }
            guard let text = String(data: data, encoding: .utf8) else {
                throw ClipEncryptionManager.EncryptionError.decryptionFailed
            }
            return text
        })
    }

    func prepare(_ writer: any DatabaseWriter, protectAssets: () throws -> Void = {}) throws {
        var migrator = Migrations.migrator
        migrator.registerMigration("v10_protected_history") { db in
            try db.execute(sql: """
                DROP TRIGGER IF EXISTS clip_items_ai;
                DROP TRIGGER IF EXISTS clip_items_au;
                DROP TRIGGER IF EXISTS clip_items_ad;
                DROP TABLE IF EXISTS clip_items_fts;
                ALTER TABLE clip_items ADD COLUMN additionalFileURLs BLOB;
                CREATE TABLE clip_protection (proof BLOB NOT NULL, needsCleanup INTEGER NOT NULL, revision INTEGER NOT NULL);
                """)
            let proof = try seal(Data("Auvylet".utf8), "keyCheck", "v1")
            try db.execute(sql: "INSERT INTO clip_protection VALUES (?, 1, 0)", arguments: [proof])
            // Read by stable row ID. A failed conversion rolls back the entire migration.
            for id in try Int64.fetchAll(db, sql: "SELECT id FROM clip_items") {
                guard let row = try Row.fetchOne(db, sql: "SELECT * FROM clip_items WHERE id = ?", arguments: [id]) else {
                    throw DatabaseError(message: "Could not load a clipboard record during migration.")
                }
                let content: String = row["content"]
                let url: String? = row["fileURL"]
                let raw: Data? = row["rtfData"]
                var imageHash: String?
                if row["formatType"] as String == "image", let raw {
                    if let ref = ClipBlobManager.reference(from: raw) {
                        imageHash = String(ref.dropFirst(7))
                    } else {
                        imageHash = ClipBlobManager.computeHash(data: raw)
                    }
                }
                let hash = try identity(content: content, files: url.map { [$0] } ?? [], imageHash: imageHash)
                let preview = String(content.prefix(150))
                try db.execute(sql: """
                    UPDATE clip_items SET contentHash = ?, content = ?, previewText = ?, sourceAppBundleId = ?,
                    sourceAppName = ?, fileURL = ?, htmlContent = ?, rtfData = ? WHERE id = ?
                    """, arguments: [
                        hash, try text(content, "content", hash), try text(preview, "previewText", hash),
                        try text(row["sourceAppBundleId"], "sourceAppBundleId", hash),
                        try text(row["sourceAppName"], "sourceAppName", hash), try text(url, "fileURL", hash),
                        try text(row["htmlContent"], "htmlContent", hash),
                        try raw.map { try seal($0, "rtfData", hash) }, id
                    ])
            }
            // Older clients must not silently write plaintext after an upgrade.
            for event in ["INSERT", "UPDATE"] {
                try db.execute(sql: """
                    CREATE TRIGGER guard_clip_\(event) BEFORE \(event) ON clip_items
                    WHEN typeof(new.content) != 'blob' OR typeof(new.previewText) != 'blob'
                    BEGIN SELECT RAISE(ABORT, 'Protected clipboard history requires an updated app'); END;
                    """)
            }
            for (name, event) in [("insert", "INSERT"), ("delete", "DELETE"), ("update", "UPDATE OF content, sourceAppName")] {
                try db.execute(sql: """
                    CREATE TRIGGER search_\(name) AFTER \(event) ON clip_items
                    BEGIN UPDATE clip_protection SET revision = revision + 1; END;
                    """)
            }
        }
        try migrator.migrate(writer)
        try writer.writeWithoutTransaction { db in
            guard let proof = try Data.fetchOne(db, sql: "SELECT proof FROM clip_protection"),
                  try open(proof, "keyCheck", "v1") == Data("Auvylet".utf8) else {
                throw ClipEncryptionManager.EncryptionError.keyUnavailable
            }
            guard try Bool.fetchOne(db, sql: "SELECT needsCleanup FROM clip_protection") == true else { return }
            // A crash or busy reader leaves the flag set so the next open retries.
            try protectAssets()
            try db.execute(sql: "VACUUM")
            guard try Int.fetchOne(db, sql: "PRAGMA wal_checkpoint(TRUNCATE)") == 0 else {
                throw DatabaseError(message: "Close other clipboard clients and restart Auvylet to finish upgrading history.")
            }
            try db.execute(sql: "UPDATE clip_protection SET needsCleanup = 0")
        }
    }
}
