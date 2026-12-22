import Foundation
import Combine
import IOKit.pwr_mgt
import ClipCore
import PowerCore

/// Keeps the display awake while active, using a `PreventUserIdleDisplaySleep` power assertion.
///
/// The assertion is owned by this process: it is released on `deactivate()`, on app quit
/// (`AppDelegate.applicationWillTerminate`), and by the kernel automatically if FluxBar crashes,
/// so the Mac can never be left stuck awake.
@MainActor
public final class CaffeineManager: ObservableObject {
    public static let shared = CaffeineManager()

    /// Bind to this from SwiftUI. Setting it creates / releases the assertion.
    @Published public var isActive: Bool = false {
        didSet {
            guard isActive != oldValue else { return }
            isActive ? activate() : deactivate()
        }
    }

    /// When the current assertion was taken (nil while inactive).
    @Published public private(set) var activeSince: Date?

    @Published public private(set) var endsAt: Date?
    @Published public private(set) var totalDuration: TimeInterval?
    private var expiryTimer: Timer?
    private var batterySubscription: AnyCancellable?
    private var settingsSubscription: AnyCancellable?
    private var assertionID: IOPMAssertionID = IOPMAssertionID(kIOPMNullAssertionID)

    private init() {
        batterySubscription = BatteryMonitor.shared.telemetryPublisher.receive(on: RunLoop.main).sink { [weak self] telemetry in
            Task { @MainActor in
                let threshold = ClipBarViewModel.shared.settings.caffeineLowBattery
                if threshold > 0 && !telemetry.isPluggedIn && telemetry.percentage <= threshold { self?.releaseAssertion() }
            }
        }
        settingsSubscription = ClipBarViewModel.shared.$settings.sink { [weak self] settings in
            if !settings.isCaffeineEnabled { self?.releaseAssertion() }
        }
    }

    public func toggle() {
        isActive.toggle()
    }

    public func start(minutes: Int) {
        var settings = ClipBarViewModel.shared.settings
        settings.caffeineMinutes = max(0, minutes)
        settings.isCaffeineEnabled = true
        ClipBarViewModel.shared.updateSettings(settings)
        if isActive {
            releaseAssertion()
        }
        isActive = true
    }

    public func extend(byMinutes minutes: Int) {
        guard minutes > 0 else { return }
        guard isActive else {
            start(minutes: minutes)
            return
        }
        let added = TimeInterval(minutes * 60)
        let base = max(Date(), endsAt ?? Date())
        let nextEnd = base.addingTimeInterval(added)
        if let start = activeSince {
            totalDuration = max(added, nextEnd.timeIntervalSince(start))
        } else {
            totalDuration = max(added, nextEnd.timeIntervalSinceNow)
        }
        scheduleExpiry(at: nextEnd)
    }

    public func remainingSeconds(at date: Date) -> TimeInterval? {
        guard isActive, let endsAt else { return nil }
        return max(0, endsAt.timeIntervalSince(date))
    }

    public func remainingFraction(at date: Date) -> Double {
        guard isActive else { return 0 }
        guard let remaining = remainingSeconds(at: date), let total = totalDuration, total > 0 else {
            return 1.0
        }
        return min(1.0, max(0.0, remaining / total))
    }

    public func remainingText(at date: Date) -> String? {
        guard let remaining = remainingSeconds(at: date) else { return nil }
        let total = Int(ceil(remaining))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    public func compactRemainingText(at date: Date) -> String? {
        guard let remaining = remainingSeconds(at: date) else { return nil }
        let total = Int(ceil(remaining))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%dh %02dm", h, m)
        }
        return String(format: "%d:%02d", m, s)
    }

    private func scheduleExpiry(at date: Date) {
        expiryTimer?.invalidate()
        endsAt = date
        let interval = max(1, date.timeIntervalSinceNow)
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.releaseAssertion() }
        }
        RunLoop.main.add(timer, forMode: .common)
        expiryTimer = timer
    }

    private func activate() {
        let settings = ClipBarViewModel.shared.settings
        guard settings.isCaffeineEnabled else { isActive = false; return }
        let telemetry = BatteryMonitor.shared.currentTelemetry
        guard settings.caffeineLowBattery == 0 || telemetry.isPluggedIn || telemetry.percentage > settings.caffeineLowBattery else { isActive = false; return }
        guard assertionID == IOPMAssertionID(kIOPMNullAssertionID) else { return }

        var newID = IOPMAssertionID(kIOPMNullAssertionID)
        let result = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            "Auvylet Caffeine is keeping the display awake" as CFString,
            &newID
        )

        if result == kIOReturnSuccess {
            assertionID = newID
            activeSince = Date()
            if settings.caffeineMinutes > 0 {
                let duration = Double(settings.caffeineMinutes) * 60
                totalDuration = duration
                scheduleExpiry(at: Date().addingTimeInterval(duration))
            } else {
                totalDuration = nil
                endsAt = nil
            }
        } else {
            print("Caffeine: failed to create power assertion (IOReturn \(result))")
            assertionID = IOPMAssertionID(kIOPMNullAssertionID)
            activeSince = nil
            // Reflect the failure back to the UI without re-entering activate().
            DispatchQueue.main.async { [weak self] in self?.isActive = false }
        }
    }

    private func deactivate() {
        releaseAssertion()
    }

    /// Releases the assertion if one is held. Safe to call any number of times.
    public func releaseAssertion() {
        if assertionID != IOPMAssertionID(kIOPMNullAssertionID) {
            IOPMAssertionRelease(assertionID)
            assertionID = IOPMAssertionID(kIOPMNullAssertionID)
        }
        expiryTimer?.invalidate(); expiryTimer = nil; endsAt = nil; totalDuration = nil
        activeSince = nil
        if isActive { isActive = false }
    }
}
