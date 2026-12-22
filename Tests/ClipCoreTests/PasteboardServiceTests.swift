import AppKit
import Foundation
import Testing
@testable import ClipCore

@Suite(.serialized)
final class PasteboardServiceTests {
    @Test
    @MainActor
    func testExtractsPlainTextAndBrowserImageWithHTMLAndRTFText() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        // 1. Plain text
        pasteboard.clearContents()
        pasteboard.setString("Hello Auvylet", forType: .string)
        let textPayload = PasteboardService.extractPayload(from: pasteboard)
        #expect(textPayload?.content == "Hello Auvylet")
        #expect(textPayload?.formatType == "text")

        // 2. Browser "Copy Image" (PNG + HTML + image URL string, no RTF)
        let image = NSImage(size: NSSize(width: 8, height: 8))
        image.lockFocus()
        NSColor.systemMint.setFill()
        NSRect(x: 0, y: 0, width: 8, height: 8).fill()
        image.unlockFocus()
        let tiff = try #require(image.tiffRepresentation)
        let rep = try #require(NSBitmapImageRep(data: tiff))
        let png = try #require(rep.representation(using: .png, properties: [:]))

        pasteboard.clearContents()
        pasteboard.setData(png, forType: .png)
        pasteboard.setString("<img src=\"https://example.com/photo.png\">", forType: .html)
        pasteboard.setString("https://example.com/photo.png", forType: .string)
        let browserImagePayload = PasteboardService.extractPayload(from: pasteboard)
        #expect(browserImagePayload?.formatType == "image")
        #expect(browserImagePayload?.imageData == png)

        // 3. TIFF-only image is normalized to PNG
        pasteboard.clearContents()
        pasteboard.setData(tiff, forType: .tiff)
        let tiffPayload = PasteboardService.extractPayload(from: pasteboard)
        #expect(tiffPayload?.formatType == "image")
        #expect(tiffPayload?.imageData?.starts(with: [0x89, 0x50, 0x4E, 0x47]) == true)

        // 4. Rich text (RTF + string + TIFF) keeps text + RTF
        let rtf = try #require(NSAttributedString(string: "Rich Note").rtf(
            from: NSRange(location: 0, length: 9),
            documentAttributes: [:]
        ))
        pasteboard.clearContents()
        pasteboard.setString("Rich Note", forType: .string)
        pasteboard.setData(rtf, forType: .rtf)
        pasteboard.setData(tiff, forType: .tiff)
        let rtfPayload = PasteboardService.extractPayload(from: pasteboard)
        #expect(rtfPayload?.formatType == "text")
        #expect(rtfPayload?.content == "Rich Note")
        #expect(rtfPayload?.payload == rtf)
    }

    @Test @MainActor
    func testLargeTIFFAndRTFWorkerDecoding() async throws {
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let raster = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 3840, pixelsHigh: 2160,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 32))
        let pixels = try #require(raster.bitmapData)
        memset(pixels, 0xff, raster.bytesPerRow * raster.pixelsHigh)
        let tiff = try #require(raster.tiffRepresentation)
        let text = String(repeating: "Auvylet review. ", count: 65_536)
        let rtf = Data(("{\\rtf1\\ansi " + text + "}").utf8)
        for (type, data) in [(NSPasteboard.PasteboardType.tiff, tiff), (.rtf, rtf)] {
            board.clearContents()
            try #require(board.setData(data, forType: type))
            let clock = ContinuousClock()
            let start = clock.now
            let snapshot = try #require(PasteboardService.snapshotPasteboard(board))
            let read = clock.now
            let result = await Task.detached { PasteboardService.processSnapshot(snapshot) }.value
            print("Synthetic \(type.rawValue) snapshot \(start.duration(to: read)), worker + scheduling \(read.duration(to: clock.now))")
            guard case .accepted(let clip) = result else {
                Issue.record("Expected large clip to decode")
                continue
            }
            if type == .tiff {
                #expect(clip.imageData?.starts(with: [0x89, 0x50, 0x4E, 0x47]) == true)
            } else {
                #expect(clip.content == text)
                #expect(clip.payload == rtf)
            }
        }
    }

    @Test
    @MainActor
    func testCheckForChangesRecordsClipToDatabase() async throws {
        let db = try DatabaseManager(inMemory: true)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let service = PasteboardService(databaseManager: db, pasteboard: pasteboard)
        pasteboard.clearContents()
        pasteboard.setString("Copied from test", forType: .string)

        service.checkForChanges()
        try await Task.sleep(for: .milliseconds(150))

        let clips = try db.listClips(ClipQuery())
        let firstID = try #require(clips.first?.id)
        let saved = try #require(try db.fetchClip(id: firstID))
        #expect(saved.content == "Copied from test")
    }

    @Test
    @MainActor
    func testMultipleFilesRoundTripInOrder() async throws {
        let db = try DatabaseManager(inMemory: true)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("auvylet-files-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let first = dir.appendingPathComponent("first.txt")
        let second = dir.appendingPathComponent("second.txt")
        try Data("one".utf8).write(to: first)
        try Data("two".utf8).write(to: second)

        let service = PasteboardService(databaseManager: db, pasteboard: pasteboard)
        pasteboard.clearContents()
        pasteboard.writeObjects([first as NSURL, second as NSURL])

        service.checkForChanges()
        try await Task.sleep(for: .milliseconds(150))

        let clips = try db.listClips(ClipQuery())
        let id = try #require(clips.first?.id)
        let saved = try #require(try db.fetchClip(id: id))
        #expect(saved.formatType == "file")
        #expect(saved.fileURLs == [first.absoluteString, second.absoluteString])
        #expect(saved.content == "first.txt (+1 more)")

        pasteboard.clearContents()
        service.copyToPasteboard(item: saved)
        let restored = (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        #expect(restored.map(\.absoluteString) == [first.absoluteString, second.absoluteString])
    }

    @Test
    @MainActor
    func testOversizedCaptureIsRejectedBeforePersisting() async throws {
        let db = try DatabaseManager(inMemory: true)
        var settings = try db.fetchSettings()
        settings.maxClipMegabytes = 1
        try db.updateSettings(settings)

        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }

        let service = PasteboardService(databaseManager: db, pasteboard: pasteboard)
        let oversized = String(repeating: "A", count: 1_200_000)
        pasteboard.clearContents()
        pasteboard.setString(oversized, forType: .string)

        service.checkForChanges()
        try await Task.sleep(for: .milliseconds(150))

        #expect(try db.listClips(ClipQuery()).isEmpty)
        #expect(service.lastCaptureError?.contains("exceeds your 1 MB clip limit") == true)
    }

    @Test
    func testWhitespaceDistinctAndPlainRecaptureClearsHTML() throws {
        let db = try DatabaseManager(inMemory: true)
        let plain = try db.recordClip(content: "token", htmlContent: "<b>token</b>")
        let padded = try db.recordClip(content: " token ")
        #expect(plain.id != padded.id)

        let updated = try db.recordClip(content: "token")
        #expect(updated.id == plain.id)
        #expect(updated.htmlContent == nil)
    }
}
