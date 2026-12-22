import AppKit
import CryptoKit
import Foundation
import GRDB
import Testing
@testable import ClipCore

struct ProtectedHistoryTests {
    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func migrationProtectsHistoryAndRejectsUnavailableOrWrongKey() throws {
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("clips.db")
        let legacy = try DatabaseQueue(path: url.path)
        try Migrations.migrator.migrate(legacy)
        let marker = "confidential" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let rich = Data(("{\\rtf " + marker + "}").utf8)
        try legacy.write { db in
            try db.execute(sql: """
                INSERT INTO clip_items(id, content, contentHash, charCount, lineCount, isPinned, copyCount,
                previewText, sourceAppName, rtfData, htmlContent, createdAt, updatedAt)
                VALUES (77, ?, 'legacy', 44, 1, 1, 3, ?, ?, ?, ?, ?, ?)
                """, arguments: [marker, marker, marker, rich, "<i>\(marker)</i>", Date(), Date()])
            try db.execute(sql: """
                INSERT INTO clip_items(id, content, contentHash, charCount, lineCount, fileURL, formatType, createdAt, updatedAt)
                VALUES (78, 'one', 'other', 3, 1, ?, 'file', ?, ?)
                """, arguments: ["file:///tmp/\(marker)", Date(), Date()])
        }
        try legacy.close()
        #expect(try Data(contentsOf: url).range(of: Data(marker.utf8)) != nil)
        let unavailable = ClipEncryptionManager(ephemeralKey: nil)
        #expect(throws: (any Error).self) { try DatabaseManager(databaseURL: url, encryption: unavailable) }
        let key = ClipEncryptionManager(ephemeralKey: SymmetricKey(size: .bits256))
        let db = try DatabaseManager(databaseURL: url, encryption: key)
        let item = try #require(try db.fetchClip(id: 77))
        #expect(item.isPinned && item.copyCount == 3)
        #expect(item.content == marker)
        #expect(item.rtfData == rich)
        #expect(item.htmlContent == "<i>\(marker)</i>")
        #expect(try db.fetchClip(id: 78)?.fileURLs == ["file:///tmp/\(marker)"])
        #expect(try db.queryClips(searchQuery: "confidential", pinnedOnly: true).first?.id == 77)
        let image = try db.recordClip(content: "Image", formatType: "image", rtfData: Data(marker.utf8))
        let files = ["file:///tmp/one", "file:///tmp/\(marker)"]
        let group = try db.recordClip(content: "Files", fileURLs: files)
        for suffix in ["", "-wal", "-shm", "-journal"] {
            let path = url.path + suffix
            guard FileManager.default.fileExists(atPath: path) else { continue }
            let bytes = try Data(contentsOf: URL(fileURLWithPath: path))
            #expect(bytes.range(of: Data(marker.utf8)) == nil)
        }
        let wrong = ClipEncryptionManager(ephemeralKey: SymmetricKey(size: .bits256))
        #expect(throws: (any Error).self) { try DatabaseManager(databaseURL: url, encryption: wrong) }
        #expect(throws: (any Error).self) { try DatabaseManager(databaseURL: url, encryption: unavailable) }
        let second = try DatabaseManager(databaseURL: url, encryption: key)
        #expect(try second.fetchClip(id: image.id!)?.rtfData == Data(marker.utf8))
        #expect(try second.fetchClip(id: group.id!)?.fileURLs == files)
        #expect(try second.recordClip(content: marker).id == 77)
        #expect(try db.fetchClip(id: 77)?.htmlContent == nil)
        #expect(try db.fetchClip(id: 77)?.rtfData == nil)
        #expect(try db.queryClips(searchQuery: "versioned").isEmpty)
        let added = try second.recordClip(content: "versioned material")
        #expect(try db.listClips(ClipQuery(search: "versioned")).first?.id == added.id)
        try second.deleteClip(id: added.id!)
        #expect(try db.queryClips(searchQuery: "versioned").isEmpty)
    }

    @Test func interruptedCleanupRetriesAndOldWritersCannotInsertText() throws {
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("clips.db")
        let queue = try DatabaseQueue(path: path.path)
        let key = SymmetricKey(size: .bits256)
        let protection = ClipProtection(key: key)
        #expect(throws: (any Error).self) {
            try protection.prepare(queue) { throw DatabaseError(message: "Simulated interruption") }
        }
        #expect(try queue.read { try Bool.fetchOne($0, sql: "SELECT needsCleanup FROM clip_protection") } == true)
        try queue.close()
        let db = try DatabaseManager(databaseURL: path, encryption: ClipEncryptionManager(ephemeralKey: key))
        #expect(try db.dbWriter.read { try Bool.fetchOne($0, sql: "SELECT needsCleanup FROM clip_protection") } == false)
        #expect(throws: (any Error).self) {
            try db.dbWriter.write { db in
                try db.execute(sql: """
                    INSERT INTO clip_items(content, contentHash, charCount, lineCount, createdAt, updatedAt)
                    VALUES ('plain', 'old', 5, 1, ?, ?)
                    """, arguments: [Date(), Date()])
            }
        }
    }

    @Test func legacyMediaIsProtectedAndMigrationCanRunTwice() throws {
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let bytes = Data(("fixture" + UUID().uuidString).utf8)
        let hash = ClipBlobManager.computeHash(data: bytes)
        let thumb = root.appendingPathComponent(hash + ".png")
        let blob = root.appendingPathComponent(hash + ".bin")
        try bytes.write(to: thumb)
        try bytes.write(to: blob)
        let encryption = ClipEncryptionManager(ephemeralKey: SymmetricKey(size: .bits256))
        let blobs = ClipBlobManager(customDirectoryURL: root)
        for _ in 0..<2 {
            try blobs.protectLegacyFiles(using: encryption)
            try ThumbnailService.protectLegacyFiles(in: root, using: encryption)
            #expect(try Data(contentsOf: thumb).range(of: bytes) == nil)
            let protected = try Data(contentsOf: blob)
            #expect(protected.range(of: bytes) == nil)
            #expect(try encryption.decrypt(data: protected.dropFirst(4)) == bytes)
            #expect(try ThumbnailService.read(thumb, using: encryption) == bytes)
        }
    }

    @Test @MainActor func plainAndRichRecapturesRestoreOnlyCurrentRepresentations() throws {
        let db = try DatabaseManager(inMemory: true)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let service = PasteboardService(databaseManager: db, pasteboard: board)
        let html = "<b>example</b>"
        let rtf = Data(#"{\rtf1 example}"#.utf8)
        let first = try db.recordClip(content: "example", rtfData: rtf, htmlContent: html)
        let plain = try db.recordClip(content: "example")
        #expect(plain.id == first.id)
        service.copyToPasteboard(item: plain)
        #expect(board.string(forType: .string) == "example")
        #expect(board.data(forType: .rtf) == nil)
        #expect(board.string(forType: .html) == nil)
        let rich = try db.recordClip(content: "example", rtfData: rtf, htmlContent: html)
        service.copyToPasteboard(item: rich)
        #expect(board.data(forType: .rtf) == rtf)
        #expect(board.string(forType: .html) == html)
        for text in ["\texample", "example\n", " example", "example "] {
            let variant = try db.recordClip(content: text)
            #expect(variant.id != first.id)
            #expect(try db.fetchClip(id: variant.id!)?.content == text)
        }
        #expect(try db.countClips(ClipQuery()) == 5)
    }

    @Test @MainActor func captureBoundsCombinedRichDataAndImageDimensions() throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("hello", forType: .string)
        board.setString("<b>hello</b>", forType: .html)
        let copy = try #require(PasteboardService.snapshotPasteboard(board))
        guard case .rejected = PasteboardService.processSnapshot(copy, maxBytes: 15) else {
            Issue.record("The combined plain and HTML representations exceed the limit")
            return
        }
        #expect(PasteboardService.acceptsDimensions(width: 7680, height: 4320))
        #expect(!PasteboardService.acceptsDimensions(width: 16384, height: 16384))
        #expect(!PasteboardService.acceptsDimensions(width: 20000, height: 1))
        #expect(!PasteboardService.acceptsDimensions(width: 1, height: 0))
        board.clearContents()
        board.setData(Data("unreadable".utf8), forType: .tiff)
        let bad = try #require(PasteboardService.snapshotPasteboard(board))
        guard case .rejected = PasteboardService.processSnapshot(bad) else {
            Issue.record("An unreadable image must not be saved")
            return
        }
    }
}
