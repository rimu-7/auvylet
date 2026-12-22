import SwiftUI
import AppKit
import ClipCore

/// Full-width accordion clipboard workspace: Pinned section at top, unlimited 20-clip range
/// accordions below, inline expandable previews, type filter menu, and pinned delete confirmation.
public struct PopoverRootView: View {
    @ObservedObject public var viewModel: ClipBarViewModel
    @State private var searchFocused = false
    @State private var pinnedExpanded = true
    @State private var openPages: Set<Int> = [0]
    private var allExpanded: Bool {
        hasAnyClips && (viewModel.pinnedClips.isEmpty || pinnedExpanded)
            && (totalPages == 0 || openPages.count == totalPages)
    }
    @State private var confirmClear = false
    @State private var pendingBulkDeletion = Set<Int64>()
    @State private var focusedID: Int64?
    @State private var confirmBulkDeletion = false
    @State private var pendingDeleteClip: ClipListSummary?
    @State private var keyMonitor: Any?
    @State private var windowReference = ClipWindowReference()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(viewModel: ClipBarViewModel) { self.viewModel = viewModel }

    private var totalPages: Int {
        guard viewModel.unpinnedTotalCount > 0 else { return 0 }
        return (viewModel.unpinnedTotalCount + ClipBarViewModel.accordionPageSize - 1) / ClipBarViewModel.accordionPageSize
    }

    private var hasAnyClips: Bool {
        !viewModel.pinnedClips.isEmpty || viewModel.unpinnedTotalCount > 0
    }

    private func typeCount(_ type: ClipType) -> Int {
        viewModel.aggregates.filter { $0.type == type.rawValue }.reduce(0) { $0 + $1.count }
    }

    private var totalClipCount: Int {
        viewModel.aggregates.reduce(0) { $0 + $1.count }
    }

    public var body: some View {
        VStack(spacing: 10) {
            toolbar
            statusBanners
            if viewModel.selectionMode { selectionBar }
            history.disabled(!viewModel.resultsMatchQuery)
        }
        .padding(.horizontal, 22)
        .padding(.bottom, 14)
        .background(ClipWindowProbe { window in windowReference.window = window })
        .onAppear {
            setupKeyboard()
            if openPages.isEmpty { openPages = [0] }
        }
        .onDisappear {
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
            keyMonitor = nil
        }
        .onChange(of: viewModel.pageRevision) { _ in
            if totalPages == 0 { openPages = [0] }
            else { openPages = openPages.filter { $0 < totalPages } }
            if let focusedID, !keyboardRows.contains(where: { $0.id == focusedID }) {
                self.focusedID = nil
            }
        }
        .onChange(of: viewModel.searchQuery) { _ in resetRanges() }
        .onChange(of: viewModel.typeFilter) { _ in resetRanges() }
        .onChange(of: viewModel.sizeFilter) { _ in resetRanges() }
        .confirmationDialog("Delete \(pendingBulkDeletion.count) selected clips?", isPresented: $confirmBulkDeletion) {
            Button("Delete selected clips", role: .destructive) {
                viewModel.deleteConfirmed(pendingBulkDeletion)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This includes any selected pinned clips. Deletion cannot be undone.")
        }
        .confirmationDialog(
            "Delete pinned clip?",
            isPresented: Binding(
                get: { pendingDeleteClip != nil },
                set: { if !$0 { pendingDeleteClip = nil } }
            ),
            presenting: pendingDeleteClip
        ) { clip in
            Button("Delete pinned clip", role: .destructive) {
                viewModel.deleteClip(clip)
                pendingDeleteClip = nil
            }
            Button("Cancel", role: .cancel) {
                pendingDeleteClip = nil
            }
        } message: { clip in
            Text("“\(String(clip.previewText.prefix(80)))” is pinned. Deleting it cannot be undone.")
        }
        .confirmationDialog("Clear all unpinned clipboard history?", isPresented: $confirmClear) {
            Button("Clear unpinned history", role: .destructive, action: viewModel.clearUnpinned)
        }
    }

    private var history: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: true) {
                if !hasAnyClips {
                    emptyState
                        .padding(.top, 56)
                } else {
                    LazyVStack(spacing: 10) {
                        if !viewModel.pinnedClips.isEmpty {
                            pinnedAccordion
                        }
                        ForEach(0..<totalPages, id: \.self) { pageIndex in
                            rangeAccordion(pageIndex: pageIndex)
                        }
                    }
                    .padding(.bottom, 12)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onChange(of: focusedID) { id in
                if let id { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }

    private func resetRanges() {
        openPages = [0]
        pinnedExpanded = true
        focusedID = nil
        viewModel.finishSelection()
    }

    private var selectionBar: some View {
        HStack(spacing: 12) {
            Text("\(viewModel.selectedIDs.count) selected").monospacedDigit()
            Button("Select all", action: viewModel.selectAllResults)
            Spacer()
            Group {
                Button("Pin") { viewModel.pinSelection(true) }
                Button("Unpin") { viewModel.pinSelection(false) }
                Button("Delete…", role: .destructive) { requestBulkDeletion() }
            }.disabled(viewModel.selectedIDs.isEmpty)
            Button("Done", action: viewModel.finishSelection)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    private func requestBulkDeletion() {
        pendingBulkDeletion = viewModel.selectedIDs
        confirmBulkDeletion = !pendingBulkDeletion.isEmpty
    }

    // MARK: - Toolbar (exact same width as accordions)

    private var toolbar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13))
                    .foregroundStyle(searchFocused ? Color.cyan : .secondary)
                NoAutoFillSearchField(
                    placeholder: "Search your clipboard…",
                    text: $viewModel.searchQuery,
                    onSubmit: { pasteFocused() },
                    onArrowDown: { moveFocus(1) },
                    onArrowUp: { moveFocus(-1) },
                    onEscape: { viewModel.searchQuery = "" },
                    onFocusChange: { searchFocused = $0 }
                )
                .frame(height: 22)
                if !viewModel.searchQuery.isEmpty {
                    Button { viewModel.searchQuery = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                    .help("Clear search")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(searchFocused ? Color.cyan.opacity(0.85) : Color.white.opacity(0.11), lineWidth: searchFocused ? 1.6 : 0.75)
            )

            HStack(spacing: 8) {
                Menu {
                    Button {
                        viewModel.typeFilter = nil
                    } label: {
                        Label("All types (\(totalClipCount))", systemImage: "square.grid.2x2")
                    }
                    Divider()
                    ForEach(ClipType.allCases) { type in
                        Button {
                            viewModel.typeFilter = type
                        } label: {
                            Label("\(type.title) (\(typeCount(type)))", systemImage: type.symbol)
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: viewModel.typeFilter?.symbol ?? "line.3.horizontal.decrease.circle")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(viewModel.typeFilter?.tint ?? .mint)
                        Text(viewModel.typeFilter?.title ?? "All types")
                            .font(.system(size: 11.5, weight: .medium))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.white.opacity(0.1), lineWidth: 0.7))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                Menu {
                    ForEach(ClipSizeFilter.allCases) { size in
                        Button(size.rawValue) { viewModel.sizeFilter = size }
                    }
                } label: {
                    Label(viewModel.sizeFilter.rawValue, systemImage: "line.3.horizontal.decrease.circle")
                }.menuStyle(.borderlessButton).fixedSize()
                .accessibilityLabel("Filter by size")

                Button {
                    toggleExpandAll()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: allExpanded ? "rectangle.compress.vertical" : "rectangle.expand.vertical")
                            .font(.system(size: 11.5, weight: .medium))
                        Text(allExpanded ? "Collapse all" : "Expand all")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .foregroundStyle(.white.opacity(0.88))
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.white.opacity(0.1), lineWidth: 0.7))
                }
                .buttonStyle(.plain)
                .disabled(!hasAnyClips)

                Text("\(viewModel.pinnedTotalCount) pinned · \(viewModel.unpinnedTotalCount) recent")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.75))
                    .monospacedDigit()
                    .lineLimit(1)

                Spacer(minLength: 4)

                Button(viewModel.settings.isPaused ? "Resume" : "Pause", action: viewModel.togglePause)
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .foregroundStyle(viewModel.settings.isPaused ? Color.orange : .mint)
                    .background((viewModel.settings.isPaused ? Color.orange : Color.mint).opacity(0.12), in: Capsule())

                Menu {
                    Button("Select clips") { viewModel.selectionMode = true }
                    Button("Select all results", action: viewModel.selectAllResults)
                    Divider()
                    Button("Clear unpinned history…") { confirmClear = true }
                    Button("Optimize storage", action: viewModel.optimizeStorage)
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityLabel("Clipboard actions")
                .help("Select clips or manage history")
            }
        }
    }

    @ViewBuilder
    private var statusBanners: some View {
        if !viewModel.settings.isClipboardEnabled {
            HStack {
                Label("Clipboard history is turned off.", systemImage: "pause.circle")
                    .font(.caption)
                Spacer()
                Button("Enable") {
                    var updated = viewModel.settings
                    updated.isClipboardEnabled = true
                    updated.isPaused = false
                    viewModel.updateSettings(updated)
                    PasteboardService.shared.checkForChanges()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(10)
            .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.orange.opacity(0.35), lineWidth: 0.75))
        } else if viewModel.settings.isPaused {
            HStack {
                Label("Clipboard recording is paused.", systemImage: "pause.circle")
                    .font(.caption)
                Spacer()
                Button("Resume") {
                    viewModel.togglePause()
                    PasteboardService.shared.checkForChanges()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .padding(10)
            .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.orange.opacity(0.35), lineWidth: 0.75))
        }
        if let message = viewModel.errorMessage {
            HStack {
                Label(message, systemImage: "info.circle").font(.caption)
                Spacer()
                Button("Dismiss") { viewModel.errorMessage = nil }.buttonStyle(.borderless).font(.caption)
            }
            .padding(10)
            .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    // MARK: - Pinned Accordion

    private var pinnedAccordion: some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86)) {
                    pinnedExpanded.toggle()
                }
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: pinnedExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.orange)
                        .frame(width: 14)
                    Image(systemName: "pin.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                    Text("Pinned")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                    Text("\(viewModel.pinnedTotalCount)")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Color.orange.opacity(0.16), in: Capsule())
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if pinnedExpanded {
                Divider().overlay(Color.white.opacity(0.07))
                LazyVStack(spacing: 0) {
                    ForEach(Array(viewModel.pinnedClips.enumerated()), id: \.element.stableId) { index, item in
                        accordionRow(item, rowNumber: index + 1)
                        if index < viewModel.pinnedClips.count - 1 {
                            Divider().overlay(Color.white.opacity(0.05)).padding(.leading, 48)
                        }
                    }
                }
                if viewModel.pinnedClips.count < viewModel.pinnedTotalCount {
                    Button("Show more pinned clips", action: viewModel.loadMorePins)
                        .buttonStyle(.borderless).disabled(viewModel.loadingPins).padding(10)
                }
            }
        }
        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.orange.opacity(0.24), lineWidth: 0.75))
    }

    // MARK: - Range Accordions (20 clips each, unlimited)

    private func rangeAccordion(pageIndex: Int) -> some View {
        let size = ClipBarViewModel.accordionPageSize
        let start = pageIndex * size + 1
        let end = min((pageIndex + 1) * size, viewModel.unpinnedTotalCount)
        let count = max(0, end - start + 1)
        let isOpen = openPages.contains(pageIndex)
        let rows = viewModel.accordionPages[pageIndex] ?? []
        let isLoading = viewModel.loadingAccordionPages.contains(pageIndex)

        return VStack(spacing: 0) {
            Button {
                let willOpen = !isOpen
                withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86)) {
                    if willOpen {
                        openPages.insert(pageIndex)
                    } else {
                        openPages.remove(pageIndex)
                    }
                }
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(isOpen ? .mint : .secondary)
                        .frame(width: 14)
                    Text("\(start)–\(end)")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                    Text("\(count) \(count == 1 ? "clip" : "clips")")
                        .font(.system(size: 11, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.06), in: Capsule())
                    Spacer()
                    if isLoading {
                        ProgressView().scaleEffect(0.6).frame(width: 16, height: 16)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isOpen {
                Divider().overlay(Color.white.opacity(0.07))
                if rows.isEmpty {
                    HStack {
                        Spacer()
                        if isLoading {
                            ProgressView().controlSize(.small)
                            Text("Loading clips…").font(.callout)
                        } else {
                            Button("Reload clips") { viewModel.loadAccordionPage(pageIndex) }
                        }
                        Spacer()
                    }
                    .padding(.vertical, 18)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(rows.enumerated()), id: \.element.stableId) { idx, item in
                            accordionRow(item, rowNumber: start + idx)
                            if idx < rows.count - 1 {
                                Divider().overlay(Color.white.opacity(0.05)).padding(.leading, 48)
                            }
                        }
                    }
                }
            }
        }
        .notchSurface(radius: 14)
        .task(id: isOpen ? viewModel.pageRevision : -1) {
            if isOpen { viewModel.loadAccordionPage(pageIndex) }
        }
    }

    // MARK: - Single Accordion Row + Inline Expansion

    private func accordionRow(_ item: ClipListSummary, rowNumber: Int) -> some View {
        let isExpanded = viewModel.expandedClipID == item.id
        let isCopied = viewModel.copiedClipId == item.id
        let type = ClipType(rawValue: item.formatType) ?? .text

        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                if viewModel.selectionMode {
                    Button { toggleSelection(item) } label: {
                        Image(systemName: viewModel.selectedIDs.contains(item.stableId) ? "checkmark.circle.fill" : "circle")
                    }.buttonStyle(.plain).accessibilityLabel(viewModel.selectedIDs.contains(item.stableId) ? "Deselect clip" : "Select clip")
                }
                if let filename = item.thumbnailFilename {
                    ClipThumbnail(filename: filename)
                        .frame(width: 30, height: 30)
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                } else {
                    FluxIconBadge(symbol: type.symbol, tint: type == .text ? .mint : (type == .link ? .cyan : type.tint), size: 30)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(item.previewText)
                        .font(item.isCodeSnippet ? .system(size: 12, design: .monospaced) : .system(size: 13))
                        .lineLimit(isExpanded ? 1 : 2)
                        .foregroundStyle(.white.opacity(0.94))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 6) {
                        Text(item.isPinned ? "Pin \(rowNumber)" : (rowNumber < 10 ? "⌘\(rowNumber)" : "#\(rowNumber)"))
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.8))
                        Text(type.title)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.8))
                        Text("·").foregroundStyle(.tertiary)
                        Text(ClipFormatting.bytes(item.byteSize))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.72))
                        Text("·").foregroundStyle(.tertiary)
                        Text(item.relativeTimeText)
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.72))
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    focusedID = item.id
                    if viewModel.selectionMode { toggleSelection(item) }
                    else { viewModel.copyClip(item) }
                }

                HStack(spacing: 6) {
                    actionIcon(
                        symbol: isExpanded ? "chevron.up" : "chevron.down",
                        tint: isExpanded ? .mint : .white.opacity(0.65),
                        help: isExpanded ? "Collapse preview" : "Expand preview"
                    ) {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.88)) {
                            viewModel.toggleExpandClip(item)
                        }
                    }

                    actionIcon(
                        symbol: isCopied ? "checkmark" : "doc.on.doc",
                        tint: isCopied ? .mint : .white.opacity(0.75),
                        help: "Copy clip"
                    ) {
                        viewModel.copyClip(item)
                    }

                    actionIcon(
                        symbol: item.isPinned ? "pin.fill" : "pin",
                        tint: item.isPinned ? .orange : .white.opacity(0.65),
                        help: item.isPinned ? "Unpin clip" : "Pin clip"
                    ) {
                        viewModel.togglePin(item)
                    }

                    actionIcon(
                        symbol: "trash",
                        tint: .red.opacity(0.85),
                        help: item.isPinned ? "Delete pinned clip…" : "Delete clip"
                    ) {
                        if item.isPinned {
                            pendingDeleteClip = item
                        } else {
                            viewModel.deleteClip(item)
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(Color.mint.opacity(focusedID == item.id ? 0.14 : 0))
            .id(item.stableId)

            if isExpanded {
                expandedDetail(for: item)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    @ViewBuilder
    private func expandedDetail(for summary: ClipListSummary) -> some View {
        let loaded = viewModel.expandedClipItem?.id == summary.id ? viewModel.expandedClipItem : nil
        VStack(alignment: .leading, spacing: 10) {
            if let clip = loaded {
                if clip.formatType == "image", let img = viewModel.previewImage {
                    VStack(alignment: .leading, spacing: 6) {
                        Image(nsImage: img)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: 220)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                        Text("Original · \(ClipFormatting.bytes(clip.byteSize))")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                } else if !clip.fileURLs.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(clip.fileURLs, id: \.self) { urlString in
                            let path = URL(string: urlString)?.path ?? urlString
                            HStack(spacing: 6) {
                                Image(systemName: "doc").font(.system(size: 11)).foregroundStyle(.mint)
                                Text(path)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .textSelection(.enabled)
                                    .lineLimit(2)
                            }
                        }
                    }
                } else {
                    ScrollView(.vertical, showsIndicators: true) {
                        Text(clip.content)
                            .font(clip.formatType == "code" ? .system(size: 12, design: .monospaced) : .system(size: 12.5))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 180)
                }

                if clip.content.count < clip.charCount {
                    Text("Preview shortened. Copy keeps the full clip.").font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Text("\(clip.charCount) chars · \(clip.lineCount) \(clip.lineCount == 1 ? "line" : "lines") · \(ClipFormatting.bytes(clip.byteSize))")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        viewModel.copyClip(summary)
                    } label: {
                        Label("Copy", systemImage: "doc.on.doc")
                            .font(.system(size: 11.5, weight: .semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .foregroundStyle(.black)
                            .background(Color.mint, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            } else {
                HStack(spacing: 8) {
                    ProgressView().scaleEffect(0.7)
                    Text("Loading full clip…").font(.caption).foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.black.opacity(0.32), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.6))
    }

    private func actionIcon(symbol: String, tint: Color, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 26, height: 26)
                .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }

    private func toggleExpandAll() {
        withAnimation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.86)) {
            if allExpanded {
                pinnedExpanded = false
                openPages = []
            } else {
                pinnedExpanded = true
                openPages = Set(0..<totalPages)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            FluxIconBadge(
                symbol: viewModel.searchQuery.isEmpty ? "doc.on.clipboard" : "magnifyingglass",
                tint: FluxPalette.clipboard,
                size: 50
            )
            Text(viewModel.searchQuery.isEmpty ? "A little space for your ideas" : "No matching clips")
                .font(.headline)
            Text("Copy something, or adjust your search and type filter.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func toggleSelection(_ item: ClipListSummary) {
        if viewModel.selectedClips.removeValue(forKey: item.stableId) == nil {
            viewModel.selectedClips[item.stableId] = item.byteSize
        }
    }

    private var keyboardRows: [ClipListSummary] {
        guard viewModel.resultsMatchQuery else { return [] }
        let recent = viewModel.accordionPages.keys.sorted()
            .filter { openPages.contains($0) }
            .flatMap { viewModel.accordionPages[$0] ?? [] }
        return (pinnedExpanded ? viewModel.pinnedClips : []) + recent
    }

    private var focused: ClipListSummary? {
        let rows = keyboardRows
        return rows.first { $0.id == focusedID } ?? rows.first
    }

    private func moveFocus(_ delta: Int) {
        let rows = keyboardRows
        guard !rows.isEmpty else { return }
        if searchFocused { windowReference.window?.makeFirstResponder(nil) }
        let current = rows.firstIndex { $0.id == focusedID } ?? (delta > 0 ? -1 : rows.count)
        focusedID = rows[min(rows.count - 1, max(0, current + delta))].id
    }

    private func pasteFocused() {
        if let focused { viewModel.copyClip(focused, paste: true) }
    }

    private func setupKeyboard() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard let window = windowReference.window, event.window === window,
                  window.attachedSheet == nil, !confirmBulkDeletion, !confirmClear, pendingDeleteClip == nil else { return event }
            let editing = window.firstResponder is NSTextView
            let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
            if event.keyCode == 53, viewModel.selectionMode {
                viewModel.finishSelection()
                return nil
            }
            if modifiers == .command, let number = Int(event.charactersIgnoringModifiers ?? ""), (1...9).contains(number) {
                guard viewModel.resultsMatchQuery, let page = viewModel.accordionPages[0], page.indices.contains(number - 1) else { return event }
                viewModel.copyClip(page[number - 1])
                return nil
            }
            guard !editing else { return event }
            if modifiers == .command {
                if event.charactersIgnoringModifiers == "a" { viewModel.selectAllResults(); return nil }
                if event.charactersIgnoringModifiers == "p", let focused, focused.id == focusedID { viewModel.togglePin(focused); return nil }
                if event.keyCode == 51 {
                    if !viewModel.selectedIDs.isEmpty { requestBulkDeletion() }
                    else if let focused, focused.id == focusedID {
                        if focused.isPinned { pendingDeleteClip = focused }
                        else { viewModel.deleteClip(focused) }
                    }
                    return nil
                }
            }
            guard modifiers.isEmpty else { return event }
            switch event.keyCode {
            case 125: moveFocus(1)
            case 126: moveFocus(-1)
            case 36: pasteFocused()
            case 49:
                guard let focusedID, let focused, focused.id == focusedID else { return event }
                viewModel.toggleExpandClip(focused)
            default: return event
            }
            return nil
        }
    }
}

private final class ClipWindowReference {
    weak var window: NSWindow?
}

private struct ClipWindowProbe: NSViewRepresentable {
    let onWindow: (NSWindow?) -> Void
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { onWindow(view.window) }
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { onWindow(nsView.window) }
    }
}
