import Foundation
import Combine
import SwiftUI
import AppKit
import ClipCore
import GRDB

public enum FilterMode: String, CaseIterable, Identifiable, Sendable {
    case all = "Recent"
    case pinned = "Pinned"

    public var id: String { rawValue }
}

@MainActor
public final class ClipBarViewModel: ObservableObject {
    public static let shared = ClipBarViewModel()

    // Ultra-lightweight metadata-only projection for SwiftUI (~200 bytes per row instead of 50KB+)
    @Published public var clips: [ClipListSummary] = []
    @Published public var pinnedClips: [ClipListSummary] = []
    @Published private(set) var pinnedTotalCount = 0
    @Published private(set) var loadingPins = false
    @Published private(set) var pageRevision = 0
    @Published private(set) var previewImage: NSImage?
    private var previewRevision = 0
    @Published public var unpinnedTotalCount: Int = 0
    @Published public var accordionPages: [Int: [ClipListSummary]] = [:]
    @Published public var loadingAccordionPages: Set<Int> = []
    @Published public var expandedClipID: Int64?
    @Published public var expandedClipItem: ClipItem?
    nonisolated public static let accordionPageSize = 20
    @Published public var searchQuery: String = ""
    @Published public var filterMode: FilterMode = .all
    @Published public var typeFilter: ClipType?
    @Published public var sizeFilter: ClipSizeFilter = .all
    @Published public var selectionMode = false
    @Published public var selectedClips: [Int64: Int64] = [:] {
        didSet { selectedIDs = Set(selectedClips.keys); selectedBytes = selectedClips.values.reduce(0, +) }
    }
    @Published public private(set) var selectedIDs: Set<Int64> = []
    @Published public private(set) var selectedBytes: Int64 = 0
    @Published public var aggregates: [ClipAggregate] = []
    @Published public var errorMessage: String?
    @Published public var selectedIndex: Int = 0
    @Published public var settings: AppSettings = .default
    @Published public var databaseStats: DatabaseStats?
    @Published public var copiedClipId: Int64?
    @Published public var showingSettings: Bool = false

    public private(set) var hasMorePages: Bool = true
    public private(set) var isPopoverVisible: Bool = false

    public var dbPath: String? { dbManager.dbPath }

    private let dbManager: DatabaseManager
    private let pasteboardService: PasteboardService
    private var settingsCancellable: AnyDatabaseCancellable?
    private var searchDebounce: AnyCancellable?
    private var clipRecordedSub: AnyCancellable?
    private var clipRejectedSub: AnyCancellable?
    private var isLoadingNextPage: Bool = false
    private let queryQueue = DispatchQueue(label: "com.fluxbar.clipQueries", qos: .userInitiated)
    private var generation = 0
    private var loadedQuery: ClipQuery?
    var resultsMatchQuery: Bool { loadedQuery == query }
    private var selectionAnchor: Int?
    private var controlVisible = false
    public var query: ClipQuery {
        ClipQuery(pinned: filterMode == .pinned, search: searchQuery, type: typeFilter,
                  minimumBytes: sizeFilter.range.minimum, maximumBytes: sizeFilter.range.maximum)
    }
    public func tabCount(pinned: Bool) -> Int { aggregates.filter { $0.pinned == pinned }.reduce(0) { $0 + $1.count } }
    public func typeCount(_ type: ClipType) -> Int { aggregates.filter { $0.pinned == (filterMode == .pinned) && $0.type == type.rawValue }.reduce(0) { $0 + $1.count } }
    public func setControlVisible(_ value: Bool) {
        controlVisible = value
        if value { refreshClips() } else if !isPopoverVisible { releaseCachedSearchResults() }
    }

    public init(
        databaseManager: DatabaseManager = .shared,
        pasteboardService: PasteboardService? = nil
    ) {
        self.dbManager = databaseManager
        let service = pasteboardService ?? PasteboardService.shared
        self.pasteboardService = service

        settings = (try? databaseManager.fetchSettings()) ?? .default
        errorMessage = databaseManager.startupError
        setupObservations()
        // Lists are loaded when the workspace opens, not in a menu-bar-only launch.

        // One refresh per capture notification, only while a surface is visible.
        clipRecordedSub = NotificationCenter.default.publisher(for: .clipSuiteDidRecordClip)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self = self, (self.isPopoverVisible || self.controlVisible) else { return }
                self.errorMessage = nil
                self.refreshClips()
            }

        clipRejectedSub = NotificationCenter.default.publisher(for: .clipSuiteDidRejectClip)
            .receive(on: RunLoop.main)
            .sink { [weak self] note in
                guard let self, let reason = note.object as? String else { return }
                self.errorMessage = reason
            }
    }

    public func setPopoverVisible(_ visible: Bool) {
        self.isPopoverVisible = visible
        if visible {
            // The menu HUD owns its own compact/paged history query.
            refreshStats()
        } else {
            if !controlVisible { releaseCachedSearchResults() }
        }
    }

    public func setupObservations() {
        // Observe settings reactively
        settingsCancellable = dbManager.makeSettingsObservation().start(
            in: dbManager.dbWriter,
            onError: { error in
                print("Settings observation error: \(error)")
            },
            onChange: { [weak self] newSettings in
                Task { @MainActor [weak self] in
                    self?.settings = newSettings
                }
            }
        )

        // A delayed search must not repopulate history after the workspace closes.
        searchDebounce = Publishers.CombineLatest4($searchQuery, $filterMode, $typeFilter, $sizeFilter)
            .dropFirst()
            .debounce(for: .milliseconds(150), scheduler: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.isPopoverVisible || self.controlVisible else { return }
                self.selectedClips = [:]
                self.selectedIndex = 0
                self.selectionAnchor = nil
                self.refreshClips()
            }
    }

    // MARK: - Keyset Pagination (Page 1)

    public func refreshClips() {
        generation += 1
        let token = generation
        let request = query
        let pinnedRequest = ClipQuery(pinned: true, search: searchQuery, type: typeFilter,
                                      minimumBytes: sizeFilter.range.minimum, maximumBytes: sizeFilter.range.maximum)
        let unpinnedRequest = ClipQuery(pinned: false, search: searchQuery, type: typeFilter,
                                        minimumBytes: sizeFilter.range.minimum, maximumBytes: sizeFilter.range.maximum)
        let db = dbManager
        isLoadingNextPage = false
        let pinLimit = resultsMatchQuery ? min(10_000, max(Self.accordionPageSize, pinnedClips.count)) : Self.accordionPageSize
        queryQueue.async { [weak self] in
            do {
                let items = try db.listClips(request, limit: 50)
                let pinCount = try db.countClips(pinnedRequest)
                let pinnedItems = try db.listClips(pinnedRequest, limit: pinLimit)
                let unpinnedCount = try db.countClips(unpinnedRequest)
                let firstPage = try db.listClipsPage(unpinnedRequest, offset: 0, limit: Self.accordionPageSize)
                let aggregates = try db.clipAggregates()
                let stats = try db.getDatabaseStats(aggregates: aggregates)
                Task { @MainActor [weak self] in
                    guard let self, self.generation == token else { return }
                    self.loadedQuery = request
                    self.clips = items
                    self.pinnedClips = pinnedItems
                    self.pinnedTotalCount = pinCount
                    self.loadingPins = false
                    self.pageRevision += 1
                    self.unpinnedTotalCount = unpinnedCount
                    self.accordionPages = [0: firstPage]
                    self.loadingAccordionPages = []
                    // A recapture can replace rich content while keeping the same ID.
                    if let expandedID = self.expandedClipID {
                        self.expandedClipID = nil
                        self.previewImage = nil
                        self.expandedClipItem = nil
                        if let current = (pinnedItems + firstPage).first(where: { $0.id == expandedID }) {
                            self.toggleExpandClip(current)
                        }
                    }
                    if self.aggregates != aggregates { self.aggregates = aggregates }
                    if self.databaseStats != stats { self.databaseStats = stats }
                    self.hasMorePages = items.count == 50
                    self.selectedIndex = min(self.selectedIndex, max(0, items.count - 1))
                }
            } catch {
                Task { @MainActor [weak self] in self?.errorMessage = error.localizedDescription }
            }
        }
    }

    public func loadAccordionPage(_ pageIndex: Int) {
        guard resultsMatchQuery, pageIndex >= 0, pageIndex < (unpinnedTotalCount + Self.accordionPageSize - 1) / Self.accordionPageSize,
              accordionPages[pageIndex] == nil,
              !loadingAccordionPages.contains(pageIndex) else { return }
        loadingAccordionPages.insert(pageIndex)
        let token = generation
        let unpinnedRequest = ClipQuery(pinned: false, search: searchQuery, type: typeFilter,
                                        minimumBytes: sizeFilter.range.minimum, maximumBytes: sizeFilter.range.maximum)
        let db = dbManager
        let offset = pageIndex * Self.accordionPageSize
        queryQueue.async { [weak self] in
            do {
                let pageItems = try db.listClipsPage(unpinnedRequest, offset: offset, limit: Self.accordionPageSize)
                Task { @MainActor [weak self] in
                    guard let self, self.generation == token else { return }
                    self.accordionPages[pageIndex] = pageItems
                    self.loadingAccordionPages.remove(pageIndex)
                }
            } catch {
                Task { @MainActor [weak self] in
                    guard let self, self.generation == token else { return }
                    self.loadingAccordionPages.remove(pageIndex)
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    func loadMorePins() {
        guard resultsMatchQuery, !loadingPins, pinnedClips.count < pinnedTotalCount, let cursor = pinnedClips.last else { return }
        loadingPins = true
        let token = generation
        var filter = query
        filter.pinned = true
        let request = filter
        let db = dbManager
        queryQueue.async { [weak self] in
            do {
                let next = try db.listClips(request, after: cursor, limit: 20)
                Task { @MainActor [weak self] in
                    guard let self, self.generation == token else { return }
                    self.pinnedClips.append(contentsOf: next)
                    if next.isEmpty { self.pinnedTotalCount = self.pinnedClips.count }
                    self.loadingPins = false
                }
            } catch {
                Task { @MainActor [weak self] in
                    guard let self, self.generation == token else { return }
                    self.loadingPins = false
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    public func toggleExpandClip(_ item: ClipListSummary) {
        guard let id = item.id else { return }
        previewRevision += 1
        let revision = previewRevision
        previewImage = nil
        expandedClipItem = nil
        if expandedClipID == id {
            expandedClipID = nil
            return
        }
        expandedClipID = id
        let db = dbManager
        queryQueue.async { [weak self] in
            do {
                guard var clip = try db.fetchClip(id: id) else {
                    throw DatabaseError(message: "This clip is no longer in history.")
                }
                var thumbnail: NSImage?
                if clip.formatType == "image" {
                    guard let bytes = clip.resolvedRtfData,
                          let preview = ThumbnailService.createDownsampledThumbnailData(from: bytes, maxPixelSize: 900),
                          let image = NSImage(data: preview) else {
                        throw DatabaseError(message: "Could not load the image preview. Check clipboard storage.")
                    }
                    thumbnail = image
                }
                // The preview never holds full image data or unbounded body text.
                clip.rtfData = nil
                clip.htmlContent = nil
                clip.content = String(clip.content.prefix(50_000))
                let ready = clip
                let image = thumbnail
                Task { @MainActor [weak self] in
                    guard let self, self.previewRevision == revision, self.expandedClipID == id else { return }
                    self.previewImage = image
                    self.expandedClipItem = ready
                }
            } catch {
                Task { @MainActor [weak self] in
                    guard let self, self.previewRevision == revision, self.expandedClipID == id else { return }
                    self.expandedClipID = nil
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    public func fetchNextPageIfNeeded() {
        guard isPopoverVisible || controlVisible, !isLoadingNextPage, hasMorePages, let last = clips.last else { return }
        isLoadingNextPage = true
        let token = generation
        let request = query
        let db = dbManager
        queryQueue.async { [weak self] in
            do {
                let items = try db.listClips(request, after: last, limit: 50)
                Task { @MainActor [weak self] in
                    guard let self, self.generation == token else { return }
                    self.clips.append(contentsOf: items)
                    self.hasMorePages = items.count == 50
                    self.isLoadingNextPage = false
                }
            } catch {
                Task { @MainActor [weak self] in self?.isLoadingNextPage = false; self?.errorMessage = error.localizedDescription }
            }
        }
    }

    public func click(_ item: ClipListSummary, index: Int, modifiers: NSEvent.ModifierFlags) {
        NSApp.keyWindow?.makeFirstResponder(nil)
        if modifiers.contains(.shift), let anchor = selectionAnchor,
           clips.indices.contains(anchor), clips.indices.contains(index) {
            var selection = selectedClips
            for clip in clips[min(anchor, index)...max(anchor, index)] { selection[clip.stableId] = clip.byteSize }
            selectedClips = selection
        } else if selectionMode || modifiers.contains(.command) {
            if selectedClips.removeValue(forKey: item.stableId) == nil { selectedClips[item.stableId] = item.byteSize }
            selectionAnchor = index
        } else { copyClip(item); selectionAnchor = index }
        selectedIndex = index
    }
    public func selectMatching(type: ClipType? = nil, largerThan: Int64? = nil, largest: Int? = nil) {
        var request = query
        if let type { request.type = type }
        let db = dbManager
        let token = generation
        queryQueue.async { [weak self] in
            do {
                let selection = try db.selectClips(request, largerThan: largerThan, largest: largest)
                Task { @MainActor [weak self] in
                    guard let self, self.generation == token else { return }
                    self.selectedClips = selection
                    self.selectionMode = true
                    NSApp.keyWindow?.makeFirstResponder(nil)
                }
            } catch { Task { @MainActor [weak self] in self?.errorMessage = error.localizedDescription } }
        }
    }
    func selectAllResults() {
        let token = generation
        let db = dbManager
        let request = query
        queryQueue.async { [weak self] in
            do {
                var filter = request
                filter.pinned = false
                let recent = try db.selectClips(filter)
                filter.pinned = true
                let result = recent.merging(try db.selectClips(filter)) { first, _ in first }
                Task { @MainActor [weak self] in
                    guard let self, self.generation == token else { return }
                    self.selectionMode = true
                    self.selectedClips = result
                }
            } catch {
                Task { @MainActor [weak self] in self?.errorMessage = error.localizedDescription }
            }
        }
    }

    func finishSelection() {
        selectedClips = [:]
        selectionMode = false
    }

    func pinSelection(_ pinned: Bool) {
        let ids = selectedIDs
        mutate { try $0.setPinned(ids: ids, pinned: pinned) }
    }

    func deleteConfirmed(_ ids: Set<Int64>) {
        mutate { _ = try $0.deleteClips(ids: ids) }
    }

    public func bulkPin() {
        let ids = selectedIDs
        let pinned = filterMode != .pinned
        mutate { try $0.setPinned(ids: ids, pinned: pinned) }
    }
    public func bulkDelete() {
        let ids = selectedIDs
        mutate { _ = try $0.deleteClips(ids: ids) }
    }
    private func mutate(_ action: @escaping @Sendable (DatabaseManager) throws -> Void) {
        let db = dbManager
        queryQueue.async { [weak self] in
            do {
                try action(db)
                Task { @MainActor [weak self] in self?.finishSelection(); self?.refreshClips() }
            } catch { Task { @MainActor [weak self] in self?.errorMessage = error.localizedDescription } }
        }
    }

    /// Releases cached search results when popover closes to keep memory <15 MB
    public func releaseCachedSearchResults() {
        generation += 1
        loadedQuery = nil
        clips = []
        pinnedClips = []
        pinnedTotalCount = 0
        unpinnedTotalCount = 0
        previewImage = nil
        previewRevision += 1
        loadingPins = false
        accordionPages = [:]
        loadingAccordionPages = []
        expandedClipID = nil
        expandedClipItem = nil
        selectedClips = [:]
        selectionAnchor = nil
        selectionMode = false
        ThumbnailCache.shared.clear()
    }

    public func refreshStats() {
        let db = dbManager
        queryQueue.async { [weak self] in
            do {
                let aggregates = try db.clipAggregates()
                let stats = try db.getDatabaseStats(aggregates: aggregates)
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if self.aggregates != aggregates { self.aggregates = aggregates }
                    if self.databaseStats != stats { self.databaseStats = stats }
                }
            } catch { Task { @MainActor [weak self] in self?.errorMessage = error.localizedDescription } }
        }
    }

    // MARK: - Actions (Lazy Full Fetch)

    /// Lazy fetch: only query the full content or blob column for a single ID at the exact millisecond user clicks Copy
    public func copyClip(_ item: ClipListSummary, paste: Bool = false) {
        guard let id = item.id else { return }
        let db = dbManager
        queryQueue.async { [weak self] in
            do {
                guard var clip = try db.fetchClip(id: id) else { return }
                if clip.rtfData != nil {
                    guard let bytes = clip.resolvedRtfData else {
                        throw DatabaseError(message: "The original clip is unavailable. Check your Keychain and clipboard files.")
                    }
                    clip.rtfData = bytes
                }
                let ready = clip
                Task { @MainActor [weak self] in
                    self?.copyClip(ready)
                    if paste, let message = ClipboardPasteTarget.shared.paste() { self?.errorMessage = message }
                }
            } catch { Task { @MainActor [weak self] in self?.errorMessage = error.localizedDescription } }
        }
    }

    public func copyClip(_ item: ClipItem) {
        pasteboardService.copyToPasteboard(item: item)
        copiedClipId = item.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            if self?.copiedClipId == item.id {
                self?.copiedClipId = nil
            }
        }
    }

    public func pasteSelected() {
        guard clips.indices.contains(selectedIndex) else { return }
        copyClip(clips[selectedIndex], paste: true)
    }

    public func copySelected() {
        guard !clips.isEmpty, selectedIndex >= 0, selectedIndex < clips.count else { return }
        copyClip(clips[selectedIndex])
    }

    public func copyQuick(index: Int) {
        guard index >= 0, index < clips.count else { return }
        copyClip(clips[index])
    }

    public func togglePin(_ item: ClipListSummary) {
        guard let id = item.id else { return }
        mutate { _ = try $0.togglePin(id: id) }
    }

    public func togglePin(_ item: ClipItem) {
        guard let id = item.id else { return }
        mutate { _ = try $0.togglePin(id: id) }
    }

    public func togglePinSelected() {
        guard !clips.isEmpty, selectedIndex >= 0, selectedIndex < clips.count else { return }
        togglePin(clips[selectedIndex])
    }

    public func deleteClip(_ item: ClipListSummary) {
        guard let id = item.id else { return }
        mutate { _ = try $0.deleteClips(ids: [id]) }
    }

    public func deleteClip(_ item: ClipItem) {
        guard let id = item.id else { return }
        mutate { _ = try $0.deleteClips(ids: [id]) }
    }

    public func deleteSelected() {
        guard !clips.isEmpty, selectedIndex >= 0, selectedIndex < clips.count else { return }
        deleteClip(clips[selectedIndex])
    }

    public func clearUnpinned() {
        mutate { try $0.clearUnpinned() }
    }

    public func deleteAllClips() {
        mutate { try $0.deleteAllClips() }
    }

    public func optimizeStorage() {
        mutate { try $0.optimizeDatabase() }
    }

    func saveShortcut(code: Int, modifiers: Int) -> String? {
        var candidate = settings
        candidate.shortcutKeyCode = code
        candidate.shortcutModifiers = modifiers
        return Self.commitShortcut(previous: settings, candidate: candidate, register: GlobalShortcut.shared.configure) {
            try dbManager.updateSettings($0)
            settings = $0
        }
    }

    static func commitShortcut(previous: AppSettings, candidate: AppSettings,
                               register: (AppSettings) -> String?, save: (AppSettings) throws -> Void) -> String? {
        if let error = register(candidate) { return error }
        do { try save(candidate); return nil }
        catch {
            if let rollback = register(previous) {
                return "Could not save or restore your shortcut. " + rollback
            }
            return "Could not save your shortcut. The previous shortcut is still active."
        }
    }

    public func updateSettings(_ newSettings: AppSettings) {
        do {
            try dbManager.updateSettings(newSettings)
            self.settings = newSettings
        } catch { errorMessage = error.localizedDescription }
    }

    public func togglePause() {
        var updated = settings
        updated.isPaused.toggle()
        updateSettings(updated)
    }

    // MARK: - Keyboard Navigation

    public func selectPrevious() {
        if selectedIndex > 0 {
            selectedIndex -= 1
        }
    }

    public func selectNext() {
        if selectedIndex < clips.count - 1 {
            selectedIndex += 1
        }
    }
}
