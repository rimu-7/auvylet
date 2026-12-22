import AppKit
import ClipCore
import SwiftUI
import Testing
@testable import Auvylet

struct WorkspaceTests {
    @Test func adjustableGlassHonorsSystemPreferences() {
        func glass(_ amount: Double, reduced: Bool = false, contrast: Bool = false) -> GlassStrength {
            GlassStrength(percent: amount, reduceTransparency: reduced, highContrast: contrast)
        }
        #expect(glass(-10).amount == 0)
        #expect(glass(150).amount == 1)
        #expect(glass(50).amount == 0.5)
        #expect(glass(.nan).amount == 0.75)
        #expect(glass(100, reduced: true).opaque)
        #expect(glass(100, contrast: true).opaque)
        #expect(glass(100, reduced: true).amount == 0)
    }

    @Test func freshClipHasStableTimestamp() {
        #expect(ClipFormatting.relativeTime(Date()) == "Just now")
    }

    @Test func navigationIncludesEveryTool() {
        let tabs = NotchTab.orderedNavigableTabs
        #expect(Set(tabs).count == tabs.count)
        #expect(Set(tabs + [.settings]) == Set(NotchTab.allCases))
    }

    @Test func meterVisibilityIsIndependentOfMonitoring() {
        var settings = AppSettings.default
        settings.networkMeterVisible = false
        #expect(!settings.showInMenuBar && !settings.showNetworkModule)
        #expect(!MenuBarPresentation.isVisible(.speedMeter, settings: settings, caffeineActive: false))
        #expect(settings.isSpeedMeterEnabled)
        settings.isSpeedMeterEnabled = false
        settings.networkMeterVisible = true
        #expect(settings.showInMenuBar && settings.showNetworkModule)
        #expect(MenuBarPresentation.isVisible(.speedMeter, settings: settings, caffeineActive: false))
        #expect(!settings.isSpeedMeterEnabled)
    }

    @Test @MainActor func shortcutSaveFailureRestoresRegistrationAndConflictSkipsSave() {
        let old = AppSettings.default
        var candidate = old
        candidate.shortcutKeyCode = 22
        var registered: [Int] = []
        let failure = ClipBarViewModel.commitShortcut(previous: old, candidate: candidate, register: {
            registered.append($0.shortcutKeyCode)
            return nil
        }, save: { _ in throw CocoaError(.fileWriteOutOfSpace) })
        #expect(failure != nil)
        #expect(registered == [22, old.shortcutKeyCode])
        let conflict = ClipBarViewModel.commitShortcut(previous: old, candidate: candidate, register: { _ in "Conflict" },
                                                        save: { _ in Issue.record("Saved an unavailable shortcut") })
        #expect(conflict == "Conflict")
    }

    @MainActor private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(condition())
    }

    @Test @MainActor func pinsAndRecentPagesSurviveLargeHistories() async throws {
        let db = try DatabaseManager(inMemory: true)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        var pins = Set<Int64>()
        for index in 0..<501 {
            let item = try db.recordClip(content: "Pinned \(index)")
            pins.insert(try #require(item.id))
        }
        try db.setPinned(ids: pins, pinned: true)
        for index in 0..<45 { try db.recordClip(content: "Recent \(index)") }
        let model = ClipBarViewModel(databaseManager: db, pasteboardService: PasteboardService(databaseManager: db, pasteboard: board))
        model.refreshClips()
        try await waitUntil { model.pinnedTotalCount == 501 }
        #expect(model.pinnedClips.count == 20)
        #expect(model.accordionPages.count == 1)
        for _ in 0..<25 {
            model.loadMorePins()
            model.loadMorePins()
            try await waitUntil { !model.loadingPins }
        }
        #expect(Set(model.pinnedClips.compactMap(\.id)) == pins)
        #expect(model.pinnedClips.count == 501)
        model.loadAccordionPage(1)
        try await waitUntil { model.accordionPages[1]?.count == 20 }
        let snapshot = model.pageRevision
        try db.recordClip(content: "Another recent clip")
        model.refreshClips()
        try await waitUntil { model.pageRevision != snapshot }
        #expect(model.unpinnedTotalCount == 46)
        model.loadAccordionPage(1)
        try await waitUntil { model.accordionPages[1]?.count == 20 }
        let first = try #require(model.accordionPages[0])
        let second = try #require(model.accordionPages[1])
        #expect(Set((first + second).compactMap(\.id)).count == 40)
        model.releaseCachedSearchResults()
        #expect(model.pinnedClips.isEmpty && model.accordionPages.isEmpty)
    }

    @Test @MainActor func filterChangesInvalidateResultsAndClosingCancelsPendingSearch() async throws {
        let db = try DatabaseManager(inMemory: true)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let pin = try db.recordClip(content: "Review pinned")
        try db.setPinned(ids: [try #require(pin.id)], pinned: true)
        try db.recordClip(content: "Review notes")
        try db.recordClip(content: "Unrelated")
        let model = ClipBarViewModel(databaseManager: db, pasteboardService: PasteboardService(databaseManager: db, pasteboard: board))
        model.setControlVisible(true)
        try await waitUntil { model.resultsMatchQuery }
        model.searchQuery = "Review"
        #expect(!model.resultsMatchQuery)
        try await waitUntil { model.resultsMatchQuery }
        #expect(model.pinnedTotalCount == 1 && model.unpinnedTotalCount == 1)
        model.selectAllResults()
        try await waitUntil { model.selectedIDs.count == 2 }
        let pinID = try #require(pin.id)
        #expect(model.selectedIDs.contains(pinID))
        model.searchQuery = "Unrelated"
        model.setControlVisible(false)
        try await Task.sleep(for: .milliseconds(300))
        #expect(model.selectedIDs.isEmpty && model.accordionPages.isEmpty && !model.resultsMatchQuery)
    }

    #if DEBUG
    @Test @MainActor func renderSyntheticWorkspaceWhenRequested() async throws {
        guard let folder = ProcessInfo.processInfo.environment["AUVYLET_TEST_RENDER_DIR"] else { return }
        let db = try DatabaseManager(inMemory: true)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let note = try db.recordClip(content: "Design review · Thursday at 10 AM")
        try db.setPinned(ids: [try #require(note.id)], pinned: true)
        try db.recordClip(content: "https://developer.apple.com/design/")
        try db.recordClip(content: "The latest draft is ready for review.")
        let model = ClipBarViewModel(databaseManager: db, pasteboardService: PasteboardService(databaseManager: db, pasteboard: board))
        model.refreshClips()
        try await waitUntil { model.pinnedTotalCount == 1 }
        let suite = "Auvylet.Render.\(UUID().uuidString)"
        let preferences = try #require(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        for value in [0, 75, 100] {
            preferences.set(Double(value), forKey: GlassStrength.preference)
            let scene = VStack(spacing: 8) {
                WorkspaceNavigation(selectedTab: .constant(.clipboard))
                GlassPreference().padding(12).notchSurface().padding(.horizontal, 22)
                PopoverRootView(viewModel: model)
            }
            .padding(.vertical, 18)
            .frame(width: 840, height: 600)
            .background(WorkspaceBackdrop(notch: true))
            .background(Color(red: 0.18, green: 0.34, blue: 0.54))
            .environment(\.colorScheme, .dark)
            .tint(.mint)
            .defaultAppStorage(preferences)
            let hosting = NSHostingView(rootView: scene)
            hosting.frame = NSRect(x: 0, y: 0, width: 840, height: 600)
            let window = NSWindow(contentRect: hosting.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = hosting
            try await Task.sleep(for: .milliseconds(150))
            hosting.layoutSubtreeIfNeeded()
            let png = try #require(FluxUICapture.png(window: nil, view: hosting))
            try png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("workspace-\(value).png"))
            window.contentView = nil
        }
    }
    #endif
}
