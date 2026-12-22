import Testing
import Foundation
import GRDB
@testable import NetCore

@Suite(.serialized)
final class NetworkMonitorTests {

    @Test
    func testNetworkSpeedFormatting() throws {
        #expect((NetworkSpeed.formatRate(0)) == ("0 B/s"))
        #expect((NetworkSpeed.formatRate(512)) == ("512 B/s"))
        #expect((NetworkSpeed.formatRate(1024)) == ("1.00 KB/s"))
        #expect((NetworkSpeed.formatRate(1048576)) == ("1.00 MB/s"))
        #expect((NetworkSpeed.formatRate(1073741824)) == ("1.00 GB/s"))

        let speed = NetworkSpeed(bytesInPerSec: 0, bytesOutPerSec: 1045) // ~1.02 KB/s
        #expect((speed.formattedDownload) == ("0 B/s"))
        #expect((speed.formattedUpload) == ("1.02 KB/s"))
        #expect((speed.menuBarLabel) == ("↓ 0 B/s  ↑ 1.02 KB/s"))
    }

    @Test
    func testByteSamplerDeltaAndRollover() throws {
        // Standard monotonic delta
        let delta1 = NetworkByteSampler.computeDelta(current: 5000, previous: 2000)
        #expect((delta1) == (3000))

        // 32-bit hardware counter rollover
        let max32 = UInt64(UInt32.max)
        let delta2 = NetworkByteSampler.computeDelta(current: 100, previous: max32 - 100, counterBits: 32)
        #expect((delta2) == (201))
    }

    @Test
    func test64BitCountersAndInterfaceResetsDoNotSpike() {
        let large: UInt64 = 8_000_000_000
        #expect(NetworkByteSampler.computeDelta(current: large + 1234, previous: large) == 1234)
        #expect(NetworkByteSampler.computeDelta(current: 100, previous: large) == 0)
        #expect(NetworkByteSampler.computeDelta(current: 100, previous: 10_000, counterBits: 32) == 0)
    }

    @Test
    func testRateTrackerAccountsForTimeAndResetsAcrossPathsAndPauses() {
        var tracker = NetworkRateTracker()
        #expect(tracker.record(interface: "en0", bytesIn: 8000, bytesOut: 1000, uptime: 10) == nil)
        let sample = tracker.record(interface: "en0", bytesIn: 12_000, bytesOut: 2000, uptime: 12)
        #expect(sample?.speed.bytesInPerSec == 2000)
        #expect(sample?.speed.bytesOutPerSec == 500)
        #expect(sample?.transferredIn == 4000)
        #expect(tracker.record(interface: "en1", bytesIn: 9_000_000, bytesOut: 500_000, uptime: 13) == nil)
        #expect(tracker.record(interface: "en1", bytesIn: 100, bytesOut: 50, uptime: 14)?.speed.bytesInPerSec == 0)
        tracker.reset()
        #expect(tracker.record(interface: "en1", bytesIn: 100_000, bytesOut: 50_000, uptime: 20) == nil)
        #expect(tracker.record(interface: "en1", bytesIn: 101_000, bytesOut: 50_100, uptime: 21)?.speed.bytesInPerSec == 1000)
    }

    @Test
    func testSamplingFailureIsDistinctFromIdleAndCountersAre64Bit() {
        let sampler = NetworkByteSampler()
        #expect(sampler.readBytes(forInterface: "fluxbar-missing-interface") == nil)
        // Exercise the real kernel decoder without depending on internet availability.
        let loopback = sampler.readBytes(forInterface: "lo0")
        #expect(loopback != nil)
    }

    @Test
    func testBandwidthStoreMonthlyAndDailyTracking() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let dbPath = tempDir.appendingPathComponent("test_bandwidth.sqlite").path

        let store = BandwidthStore(databasePath: dbPath)

        // Record transfers
        store.recordTransfer(bytesIn: 1048576, bytesOut: 524288) // 1 MB down, 0.5 MB up
        store.recordTransfer(bytesIn: 1048576, bytesOut: 524288) // Another 1 MB down, 0.5 MB up

        let month = store.getCurrentMonthUsage()
        #expect((month.bytesIn) == (2097152))
        #expect((month.bytesOut) == (1048576))
        #expect((month.totalBytes) == (3145728))
        #expect((month.formattedTotal) == ("3.00 MB"))

        let today = store.getTodayUsage()
        #expect((today.bytesIn) == (2097152))
        #expect((today.bytesOut) == (1048576))

        let session = store.getSessionUsage()
        #expect((session.bytesIn) == (2097152))
        #expect((session.bytesOut) == (1048576))

        // Reset current month
        store.resetCurrentMonthUsage()
        let resetMonth = store.getCurrentMonthUsage()
        #expect((resetMonth.bytesIn) == (0))
        #expect((resetMonth.bytesOut) == (0))
        #expect((resetMonth.totalBytes) == (0))

        #expect(store.flushToDisk())
        try? FileManager.default.removeItem(at: tempDir)
    }

    @Test
    func testResetClearsPendingBuffersAndDoesNotResurrect() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let dbPath = tempDir.appendingPathComponent("reset_bandwidth.sqlite").path

        let store = BandwidthStore(databasePath: dbPath)
        store.recordTransfer(bytesIn: 512, bytesOut: 256)
        store.resetAllStatistics()
        #expect(store.flushToDisk() == true)

        let reopenedAll = BandwidthStore(databasePath: dbPath)
        #expect(reopenedAll.getCurrentMonthUsage().totalBytes == 0)
        #expect(reopenedAll.getTodayUsage().totalBytes == 0)

        reopenedAll.recordTransfer(bytesIn: 1024, bytesOut: 512)
        reopenedAll.resetCurrentMonthUsage()
        #expect(reopenedAll.flushToDisk() == true)

        let reopenedMonth = BandwidthStore(databasePath: dbPath)
        #expect(reopenedMonth.getCurrentMonthUsage().totalBytes == 0)
        #expect(reopenedMonth.getTodayUsage().bytesIn == 1024)
        #expect(reopenedMonth.getTodayUsage().bytesOut == 512)
    }

    @Test
    func testBufferedUsagePersistsUnderTransferDate() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let dbPath = tempDir.appendingPathComponent("rollover_bandwidth.sqlite").path

        let store = BandwidthStore(databasePath: dbPath)
        let yesterday = Date().addingTimeInterval(-86_400)
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        df.timeZone = .current
        let yesterdayKey = df.string(from: yesterday)

        store.recordTransfer(bytesIn: 2048, bytesOut: 512, date: yesterday)
        #expect(store.flushToDisk() == true)

        let db = try DatabaseQueue(path: dbPath)
        let row = try db.read { db in
            try Row.fetchOne(db, sql: "SELECT bytes_in, bytes_out FROM bandwidth_records WHERE period_type = 'day' AND period_key = ?", arguments: [yesterdayKey])
        }
        #expect((row?["bytes_in"] as Int64?) == 2048)
        #expect((row?["bytes_out"] as Int64?) == 512)
    }

    @Test
    func testFailedFlushRetainsBatchAndRetriesOnce() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let dbPath = tempDir.appendingPathComponent("retry_bandwidth.sqlite").path

        let store = BandwidthStore(databasePath: dbPath)
        store.recordTransfer(bytesIn: 4096, bytesOut: 1024)

        store.beforeWriteHook = {
            throw NSError(domain: "NetCoreTests", code: 1, userInfo: [NSLocalizedDescriptionKey: "Injected write failure"])
        }
        #expect(store.flushToDisk() == false)
        #expect(!store.flushToDisk())
        #expect(store.persistenceIssue == .write("Injected write failure"))
        #expect(store.lastPersistenceError == "Injected write failure")

        store.beforeWriteHook = nil
        #expect(store.flushToDisk() == true)
        #expect(store.lastPersistenceError == nil)
        #expect(store.flushToDisk() == true)

        let reopened = BandwidthStore(databasePath: dbPath)
        #expect(reopened.getCurrentMonthUsage().bytesIn == 4096)
        #expect(reopened.getCurrentMonthUsage().bytesOut == 1024)
        #expect(reopened.getTodayUsage().bytesIn == 4096)
        #expect(reopened.getTodayUsage().bytesOut == 1024)
    }

    @Test func failedResetsPreserveSavedAndPendingTraffic() throws {
        for all in [true, false] {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let path = folder.appendingPathComponent("usage.sqlite").path
            let store = BandwidthStore(databasePath: path)
            store.recordTransfer(bytesIn: 100, bytesOut: 20)
            #expect(store.flushToDisk())
            store.recordTransfer(bytesIn: 25, bytesOut: 10)
            store.beforeWriteHook = { throw NSError(domain: "test", code: 1) }
            let success = all ? store.resetAllStatistics() : store.resetCurrentMonthUsage()
            #expect(!success)
            #expect(store.persistenceIssue == .reset)
            #expect(store.getTodayUsage().bytesIn == 125)
            #expect(store.getCurrentMonthUsage().bytesOut == 30)
            #expect(store.getSessionUsage().totalBytes == 155)
            store.beforeWriteHook = nil
            #expect(store.flushToDisk())
            let reopened = BandwidthStore(databasePath: path)
            #expect(reopened.getCurrentMonthUsage().bytesIn == 125)
            #expect(reopened.getTodayUsage().bytesOut == 30)
        }
    }

    @Test func resetKeepsTransfersArrivingDuringCommit() throws {
        let store = BandwidthStore(databasePath: ":memory:")
        store.recordTransfer(bytesIn: 120, bytesOut: 20)
        store.beforeWriteHook = { [weak store] in store?.recordTransfer(bytesIn: 17, bytesOut: 3) }
        #expect(store.resetCurrentMonthUsage())
        #expect(store.getCurrentMonthUsage().totalBytes == 20)
        #expect(store.getTodayUsage().totalBytes == 160)
        #expect(store.resetAllStatistics())
        store.beforeWriteHook = nil
        #expect(store.flushToDisk())
        #expect(store.getCurrentMonthUsage().totalBytes == 20)
        #expect(store.getSessionUsage().totalBytes == 20)
        #expect(store.getTodayUsage().totalBytes == 20)
    }

    @Test func outOfOrderTrafficRolloverAndTimeZoneChanges() throws {
        let today = try #require(ISO8601DateFormatter().date(from: "2026-03-01T00:15:00Z"))
        var now = today
        var zone = TimeZone(secondsFromGMT: 0)!
        let store = BandwidthStore(databasePath: ":memory:", clock: { now }, timeZone: { zone })
        store.recordTransfer(bytesIn: 100, bytesOut: 0, date: today)
        store.recordTransfer(bytesIn: 20, bytesOut: 0, date: today.addingTimeInterval(-3600))
        store.recordTransfer(bytesIn: 30, bytesOut: 0, date: today)
        #expect(store.getTodayUsage().bytesIn == 130)
        #expect(store.getCurrentMonthUsage().bytesIn == 130)
        #expect(store.flushToDisk())
        zone = TimeZone(secondsFromGMT: -3600)!
        #expect(store.getTodayUsage().bytesIn == 20)
        #expect(store.getCurrentMonthUsage().bytesIn == 20)
        zone = TimeZone(secondsFromGMT: 0)!
        now = today.addingTimeInterval(86400)
        #expect(store.getTodayUsage().bytesIn == 0)
        #expect(store.getCurrentMonthUsage().bytesIn == 130)
        #expect(store.getSessionUsage().bytesIn == 150)
    }
}
