import Foundation
import Testing
@testable import Auvylet

struct NotchIntegrationTests {
    @Test func meetingLinksRequireAnExactHostOrSubdomain() {
        #expect(NotchMeetingLink.find(in: "Join https://us02web.zoom.us/j/123")?.host == "us02web.zoom.us")
        #expect(NotchMeetingLink.find(in: "https://meet.google.com/abc-defg-hij") != nil)
        #expect(NotchMeetingLink.find(in: "https://teams.microsoft.com/l/meetup-join/example") != nil)
        #expect(NotchMeetingLink.find(in: "https://zoom.us.evil.example/steal") == nil)
        #expect(NotchMeetingLink.find(in: "https://fakezoom.us/meeting") == nil)
        #expect(NotchMeetingLink.find(in: "file://zoom.us/local") == nil)
    }
    @Test func progressProtocolAcceptsDeterminateAndIndeterminateUpdates() throws {
        let data = Data(#"{"id":"export","title":"Export video","fraction":0.42,"status":"running","updatedAt":"2026-12-19T10:00:00Z"}"#.utf8)
        let item = try NotchProgressRecord.decode(data)
        #expect(item.fraction == 0.42)
        #expect(item.updatedAt != nil)
        let indeterminate = try NotchProgressRecord.decode(Data(#"{"id":"job","title":"Waiting","fraction":null,"status":"running"}"#.utf8))
        #expect(indeterminate.fraction == nil)
    }
    @Test func progressProtocolRejectsInvalidFractionsIdentitiesAndStatuses() {
        let payloads = [
            #"{"id":"job","title":"Job","fraction":1.5,"status":"running"}"#,
            #"{"id":"job","title":"Job","fraction":-0.1,"status":"running"}"#,
            #"{"id":"","title":"Job","status":"running"}"#,
            #"{"id":"job","title":"","status":"running"}"#,
            #"{"id":"job","title":"Job","status":"unknown"}"#,
            #"{"id":"job","title":"Job"}"#
        ]
        for payload in payloads {
            #expect(throws: (any Error).self) { try NotchProgressRecord.decode(Data(payload.utf8)) }
        }
    }

    @Test func progressURLParserSupportsAuvyletAndNotchallSchemes() throws {
        let startURL = try #require(URL(string: "auvylet://progress?id=export&title=Video%20export&value=42"))
        guard case .upsert(let start)? = NotchProgressURLParser.parse(startURL) else {
            Issue.record("Expected upsert action"); return
        }
        #expect(start.id == "export")
        #expect(start.title == "Video export")
        #expect(start.fraction == 0.42)
        #expect(start.status == "running")

        let doneURL = try #require(URL(string: "notchall://progress?id=export&done=1"))
        guard case .upsert(let done)? = NotchProgressURLParser.parse(doneURL, existingTitle: { $0 == "export" ? "Video export" : nil }) else {
            Issue.record("Expected done upsert action"); return
        }
        #expect(done.title == "Video export")
        #expect(done.status == "completed")
        #expect(done.fraction == 1.0)

        let removeURL = try #require(URL(string: "auvylet://progress?id=export&remove=1"))
        #expect(NotchProgressURLParser.parse(removeURL) == .remove(id: "export"))
        #expect(NotchProgressURLParser.safeFilename(for: "../bad/id") == "_bad_id")
    }

    @Test func progressRejectsInvalidMeasurementsInURLsAndFiles() throws {
        let queries = [
            "speed=1e30", "speed=9223372036854775808", "speed=nan", "speed=inf",
            "speed=-1", "speed=unknown", "speed", "received=-1", "loaded=-1",
            "total=-1", "total=9223372036854775808", "fraction=nan", "percent=inf"
        ]
        for query in queries {
            let url = try #require(URL(string: "auvylet://progress?id=job&\(query)"))
            #expect(NotchProgressURLParser.parse(url) == nil)
        }
        for field in [
            #""speedBytesPerSec":1e30"#, #""speedBytesPerSec":9223372036854775808"#,
            #""speedBytesPerSec":-1"#, #""bytesCompleted":-9223372036854775808"#,
            #""bytesTotal":-1"#, #""bytesTotal":9223372036854775808"#
        ] {
            let json = #"{"id":"job","title":"Job","status":"running",\#(field)}"#
            #expect(throws: (any Error).self) { try NotchProgressRecord.decode(Data(json.utf8)) }
        }
    }

    @Test func progressFormattingOmitsUnsafeMeasurementsAndPreservesValidOnes() throws {
        var item = NotchProgressRecord(id: "job", title: "Job", fraction: 0.42, status: "running")
        for speed in [1e30, Double(Int64.max), .infinity, .nan, -1] {
            item.speedBytesPerSec = speed
            #expect(item.formattedCompactRight == "42%")
            #expect(item.formattedDetailLine == nil)
        }
        item.fraction = .nan
        item.speedBytesPerSec = Double(Int64.max).nextDown
        item.bytesCompleted = .min
        item.bytesTotal = .max
        #expect(item.formattedPercentage == nil)
        #expect(item.formattedCompactRight.hasSuffix("/s"))
        #expect(item.formattedDetailLine == item.formattedCompactRight)

        let url = try #require(URL(string: "notchall://progress?id=job&loaded=4096&total=8192&speed=2048.5"))
        guard case .upsert(let valid)? = NotchProgressURLParser.parse(url) else {
            Issue.record("Expected a fractional transfer rate to be accepted")
            return
        }
        let rate = ByteCountFormatter.string(fromByteCount: 2048, countStyle: .file) + "/s"
        #expect(valid.formattedCompactRight == "50% · \(rate)")
        #expect(valid.formattedDetailLine?.hasSuffix("\(rate) · 2s left") == true)
    }

    @Test @MainActor func progressRateRecoversAfterAnUnrepresentableSample() {
        let store = NotchProgressStore(watchDownloads: false)
        let start = Date(timeIntervalSinceReferenceDate: 0)
        var item = NotchProgressRecord(id: "job", title: "Job", fraction: 0, status: "running", bytesTotal: .max)
        #expect(store.applySpeed(to: item, now: start).speedBytesPerSec == nil)
        item.fraction = 1
        #expect(item.transferredBytes == Int64.max)
        let peak = store.applySpeed(to: item, now: start.addingTimeInterval(0.5))
        #expect(peak.formattedCompactRight == "100%")
        #expect(peak.speedBytesPerSec == nil)
        item.bytesCompleted = 0
        _ = store.applySpeed(to: item, now: start.addingTimeInterval(1))
        item.bytesCompleted = 4096
        #expect(store.applySpeed(to: item, now: start.addingTimeInterval(2)).speedBytesPerSec == 4096)
    }

    @Test @MainActor func progressReloadSkipsInvalidFilesAndKeepsLastValidUpdate() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = NotchProgressStore(directory: root, watchDownloads: false)
        let valid = try #require(URL(string: "auvylet://progress?id=job&fraction=1&total=9223372036854775807"))
        #expect(store.handle(url: valid))
        let originalItems = store.items
        let file = root.appendingPathComponent("job.json")
        let saved = try Data(contentsOf: file)
        let invalid = try #require(URL(string: "notchall://progress?id=job&speed=1e30"))
        #expect(!store.handle(url: invalid))
        #expect(store.items == originalItems)
        #expect(try Data(contentsOf: file) == saved)

        let badFile = root.appendingPathComponent("old.json")
        let badData = Data(#"{"id":"old","title":"Old","status":"running","speedBytesPerSec":1e30}"#.utf8)
        try badData.write(to: badFile)
        let reloaded = NotchProgressStore(directory: root, watchDownloads: false)
        await reloaded.refresh()?.value
        #expect(reloaded.items.map(\.id) == ["job"])
        #expect(reloaded.items.first?.formattedCompactRight == "100%")
        #expect(reloaded.items.first?.transferredBytes == Int64.max)
        #expect(reloaded.error?.contains("old.json") == true)
        #expect(try Data(contentsOf: badFile) == badData)
    }

    @Test func browserDownloadScannerReadsSafariBundleProgressAndChromePartFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("auvylet-downloads-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let chrome = root.appendingPathComponent("archive.zip.crdownload")
        try Data(repeating: 0xAA, count: 2048).write(to: chrome)

        let safariBundle = root.appendingPathComponent("movie.mp4.download", isDirectory: true)
        try FileManager.default.createDirectory(at: safariBundle, withIntermediateDirectories: true)
        let plist: [String: Any] = ["DownloadEntryProgressBytesSoFar": 250, "DownloadEntryProgressTotalToLoad": 1000]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0)
        try plistData.write(to: safariBundle.appendingPathComponent("Info.plist"))

        let items = try NotchProgressStore.scanBrowserDownloads(in: root)
        #expect(items.count == 2)
        let safariItem = try #require(items.first { $0.title == "movie.mp4" })
        #expect(safariItem.fraction == 0.25)
        #expect(safariItem.detail?.contains("Safari download") == true)
        let chromeItem = try #require(items.first { $0.title == "archive.zip" })
        #expect(chromeItem.fraction == nil)
        #expect(chromeItem.detail?.contains("Chrome download") == true)
    }
}
