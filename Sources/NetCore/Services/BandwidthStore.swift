import Foundation
import AppKit
import GRDB

/// Thread-safe SQLite store for persisting monthly and daily network bandwidth usage statistics.
public final class BandwidthStore: @unchecked Sendable {
    public static let shared = BandwidthStore()

    private struct PeriodKey: Hashable {
        let type: String // "month" or "day"
        let key: String
    }

    private struct PendingTotals {
        var bytesIn: UInt64 = 0
        var bytesOut: UInt64 = 0
        var updatedAt: Date
    }

    private let dbQueue: DatabaseQueue?
    private let clock: () -> Date
    private let zone: () -> TimeZone
    private let dateFormatter: DateFormatter
    private let monthFormatter: DateFormatter
    // Strict lock ordering: always acquire ioLock before stateLock when both are needed.
    private let ioLock = NSLock()
    private let stateLock = NSLock()

    // Protected by ioLock. Pending deltas are added at read time and never cached twice.
    private var persisted: [String: BandwidthUsage] = [:]
    private var cachedSessionUsage: BandwidthUsage

    // Period-keyed low-energy batch write buffer (flushes every 5 minutes or on sleep/quit)
    private var pending: [PeriodKey: PendingTotals] = [:]
    private var lastFlushDate: Date = Date()
    public enum PersistenceIssue: Equatable, Sendable {
        case unavailable, read, write(String), reset

        public var message: String {
            switch self {
            case .unavailable: return "Usage storage is unavailable. Check disk space and restart Auvylet."
            case .read: return "Saved usage could not be read. Totals may be incomplete."
            case .write: return "Usage hasn’t been saved. Keep Auvylet open and retry after checking disk space."
            case .reset: return "Reset failed. Your usage was kept. Check storage and choose Reset again."
            }
        }
    }
    private var issue: PersistenceIssue?
    private var lifecycleObservers: [NSObjectProtocol] = []

    /// Optional internal hook for deterministic failure-injection testing.
    var beforeWriteHook: (() throws -> Void)?

    public var lastPersistenceError: String? {
        let current = persistenceIssue
        if case .write(let diagnostic) = current { return diagnostic }
        return current?.message
    }

    public var persistenceIssue: PersistenceIssue? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return issue
    }

    public init(databasePath: String? = nil, clock: @escaping () -> Date = Date.init,
                timeZone: @escaping () -> TimeZone = { .current }) {
        self.clock = clock
        self.zone = timeZone
        lastFlushDate = clock()
        let path: String
        if let customPath = databasePath {
            path = customPath
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            let legacyDir = appSupport.appendingPathComponent("NotchKit", isDirectory: true)
            let fluxDir = appSupport.appendingPathComponent("FluxBar", isDirectory: true)
            let dir = FileManager.default.fileExists(atPath: legacyDir.appendingPathComponent("bandwidth.sqlite").path) ? legacyDir : fluxDir
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            path = dir.appendingPathComponent("bandwidth.sqlite").path
        }

        var config = Configuration()
        config.qos = .utility
        config.label = "FluxBar.BandwidthStore"
        config.prepareDatabase { db in
            try db.execute(sql: "PRAGMA journal_mode = WAL;")
            try db.execute(sql: "PRAGMA synchronous = NORMAL;")
            try db.execute(sql: "PRAGMA cache_size = -1024;")
        }

        // Initialize SQLite queue with WAL mode
        do {
            let queue = try DatabaseQueue(path: path, configuration: config)
            try queue.write { db in
                try db.execute(sql: """
                    CREATE TABLE IF NOT EXISTS bandwidth_records (
                        period_type TEXT NOT NULL,
                        period_key TEXT NOT NULL,
                        bytes_in INTEGER NOT NULL DEFAULT 0,
                        bytes_out INTEGER NOT NULL DEFAULT 0,
                        updated_at REAL NOT NULL,
                        PRIMARY KEY (period_type, period_key)
                    );
                """)
            }
            dbQueue = queue
        } catch {
            dbQueue = nil
            issue = .unavailable
        }

        dateFormatter = DateFormatter()
        monthFormatter = DateFormatter()
        for formatter in [dateFormatter, monthFormatter] {
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.timeZone = timeZone()
        }
        dateFormatter.dateFormat = "yyyy-MM-dd"
        monthFormatter.dateFormat = "yyyy-MM"
        cachedSessionUsage = BandwidthUsage(periodType: "session", periodKey: "session")
        setupLifecycleObservers()
    }

    deinit {
        for observer in lifecycleObservers {
            NotificationCenter.default.removeObserver(observer)
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        flushToDisk()
    }

    private func setupLifecycleObservers() {
        let termObs = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.flushToDisk()
        }

        let sleepObs = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.flushToDisk()
        }

        lifecycleObservers = [termObs, sleepObs]
    }

    /// Computes month and day keys using the current system timezone. Caller must hold stateLock.
    private func periodKeys(for date: Date) -> (month: String, day: String) {
        let tz = zone()
        if dateFormatter.timeZone != tz { dateFormatter.timeZone = tz }
        if monthFormatter.timeZone != tz { monthFormatter.timeZone = tz }
        return (monthFormatter.string(from: date), dateFormatter.string(from: date))
    }

    private static func saturatingAdd(_ lhs: UInt64, _ rhs: UInt64) -> UInt64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        return overflow ? UInt64.max : sum
    }

    /// Records transferred bytes into monthly, daily, and session totals keyed to `date`.
    /// Accumulates in RAM and flushes to SQLite every 5 minutes to prevent waking disk I/O.
    public func recordTransfer(bytesIn: UInt64, bytesOut: UInt64, date: Date = Date()) {
        guard bytesIn > 0 || bytesOut > 0 else { return }

        stateLock.lock()
        let keys = periodKeys(for: date)

        // Update in-memory session usage
        cachedSessionUsage.bytesIn = Self.saturatingAdd(cachedSessionUsage.bytesIn, bytesIn)
        cachedSessionUsage.bytesOut = Self.saturatingAdd(cachedSessionUsage.bytesOut, bytesOut)
        cachedSessionUsage.updatedAt = date

        // Accumulate into period-specific pending buffers so delayed flushes keep the original period.
        for periodKey in [PeriodKey(type: "month", key: keys.month), PeriodKey(type: "day", key: keys.day)] {
            var totals = pending[periodKey] ?? PendingTotals(updatedAt: date)
            totals.bytesIn = Self.saturatingAdd(totals.bytesIn, bytesIn)
            totals.bytesOut = Self.saturatingAdd(totals.bytesOut, bytesOut)
            if date > totals.updatedAt { totals.updatedAt = date }
            pending[periodKey] = totals
        }

        let shouldFlush = clock().timeIntervalSince(lastFlushDate) >= 300 // 5 minutes
        stateLock.unlock()

        if shouldFlush, ioLock.try() {
            defer { ioLock.unlock() }
            _ = flushLocked()
        }
    }

    /// Flushes accumulated period-keyed byte counters into SQLite in a single transaction.
    /// Retains the pending batch on failure so the next flush retries exactly once.
    @discardableResult
    public func flushToDisk() -> Bool {
        ioLock.lock()
        defer { ioLock.unlock() }

        return flushLocked()
    }

    private func flushLocked() -> Bool {
        stateLock.lock()
        let batch = pending
        stateLock.unlock()

        guard let dbQueue else { return false }
        guard !batch.isEmpty else { return true }

        do {
            try beforeWriteHook?()
            let sorted = batch.sorted {
                if $0.key.type != $1.key.type { return $0.key.type < $1.key.type }
                return $0.key.key < $1.key.key
            }
            try dbQueue.write { db in
                for (period, totals) in sorted {
                    let inInt = Int64(min(totals.bytesIn, UInt64(Int64.max)))
                    let outInt = Int64(min(totals.bytesOut, UInt64(Int64.max)))
                    let ts = totals.updatedAt.timeIntervalSince1970
                    try db.execute(
                        sql: """
                        INSERT INTO bandwidth_records (period_type, period_key, bytes_in, bytes_out, updated_at)
                        VALUES (?, ?, ?, ?, ?)
                        ON CONFLICT(period_type, period_key) DO UPDATE SET
                            bytes_in = min(9223372036854775807, bytes_in + excluded.bytes_in),
                            bytes_out = min(9223372036854775807, bytes_out + excluded.bytes_out),
                            updated_at = max(updated_at, excluded.updated_at);
                        """,
                        arguments: [period.type, period.key, inInt, outInt, ts]
                    )
                }
            }

            persisted.removeAll()
            stateLock.lock()
            discardCommitted(batch)
            lastFlushDate = clock()
            issue = nil
            stateLock.unlock()
            return true
        } catch {
            stateLock.lock()
            lastFlushDate = clock() // Keep automatic retries at the normal interval.
            issue = .write(error.localizedDescription)
            stateLock.unlock()
            NSLog("Auvylet BandwidthStore failed to flush usage: %@", error.localizedDescription)
            return false
        }
    }

    // Called under stateLock after SQL commits. Preserve arrivals during I/O.
    private func discardCommitted(_ snapshot: [PeriodKey: PendingTotals]) {
        for (period, old) in snapshot {
            guard var current = pending[period] else { continue }
            current.bytesIn -= min(current.bytesIn, old.bytesIn)
            current.bytesOut -= min(current.bytesOut, old.bytesOut)
            pending[period] = current.bytesIn == 0 && current.bytesOut == 0 ? nil : current
        }
    }

    private func currentUsage(_ type: String) -> BandwidthUsage {
        ioLock.lock()
        defer { ioLock.unlock() }
        stateLock.lock()
        let keys = periodKeys(for: clock())
        let key = PeriodKey(type: type, key: type == "day" ? keys.day : keys.month)
        stateLock.unlock()

        var value = BandwidthUsage(periodType: type, periodKey: key.key)
        if let cached = persisted[type], cached.periodKey == key.key {
            value = cached
        } else if let dbQueue {
            do {
                try dbQueue.read { db in
                    if let row = try Row.fetchOne(db, sql: """
                        SELECT bytes_in, bytes_out, updated_at FROM bandwidth_records
                        WHERE period_type = ? AND period_key = ?
                        """, arguments: [type, key.key]) {
                        value.bytesIn = UInt64(clamping: row["bytes_in"] as Int64)
                        value.bytesOut = UInt64(clamping: row["bytes_out"] as Int64)
                        value.updatedAt = Date(timeIntervalSince1970: row["updated_at"])
                    }
                }
                persisted[type] = value
                stateLock.lock()
                if issue == .read && persisted.count == 2 { issue = nil }
                stateLock.unlock()
            } catch {
                persisted[type] = nil
                stateLock.lock()
                issue = issue ?? .read
                stateLock.unlock()
            }
        }
        stateLock.lock()
        defer { stateLock.unlock() }
        if let delta = pending[key] {
            value.bytesIn = Self.saturatingAdd(value.bytesIn, delta.bytesIn)
            value.bytesOut = Self.saturatingAdd(value.bytesOut, delta.bytesOut)
            value.updatedAt = delta.updatedAt
        }
        return value
    }

    public func getCurrentMonthUsage() -> BandwidthUsage { currentUsage("month") }
    public func getTodayUsage() -> BandwidthUsage { currentUsage("day") }

    public func getSessionUsage() -> BandwidthUsage {
        stateLock.lock()
        defer { stateLock.unlock() }
        return cachedSessionUsage
    }

    @discardableResult
    public func resetCurrentMonthUsage() -> Bool { reset(all: false) }

    @discardableResult
    public func resetAllStatistics() -> Bool { reset(all: true) }

    private func reset(all: Bool) -> Bool {
        ioLock.lock()
        defer { ioLock.unlock() }
        guard let dbQueue else { return false }
        stateLock.lock()
        let month = PeriodKey(type: "month", key: periodKeys(for: clock()).month)
        let batch = all ? pending : pending.filter { $0.key == month }
        let session = cachedSessionUsage
        stateLock.unlock()

        do {
            try beforeWriteHook?()
            try dbQueue.write { db in
                if all {
                    try db.execute(sql: "DELETE FROM bandwidth_records")
                } else {
                    try db.execute(sql: "DELETE FROM bandwidth_records WHERE period_type = 'month' AND period_key = ?",
                                   arguments: [month.key])
                }
            }
            persisted.removeAll()
            stateLock.lock()
            discardCommitted(batch)
            if all {
                cachedSessionUsage.bytesIn -= session.bytesIn
                cachedSessionUsage.bytesOut -= session.bytesOut
                cachedSessionUsage.updatedAt = clock()
            }
            issue = nil
            stateLock.unlock()
            return true
        } catch {
            stateLock.lock()
            issue = .reset
            stateLock.unlock()
            return false
        }
    }
}
