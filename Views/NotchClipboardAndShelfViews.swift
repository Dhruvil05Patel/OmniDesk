//
//  NotchClipboardAndShelfViews.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 16/12/26.
//

import SwiftUI
import AppKit

// MARK: - Clipboard Filter & Formatting Helpers

private enum ClipboardFilterOption: String, CaseIterable, Identifiable {
    case all
    case pinned
    case links
    case filesAndImages

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "All"
        case .pinned: return "Pinned"
        case .links: return "Links"
        case .filesAndImages: return "Files/Img"
        }
    }

    var iconName: String {
        switch self {
        case .all: return "tray.full"
        case .pinned: return "pin.fill"
        case .links: return "link"
        case .filesAndImages: return "photo.on.rectangle.angled"
        }
    }

    var accessibilityName: String {
        switch self {
        case .all: return "All items"
        case .pinned: return "Pinned items"
        case .links: return "Links"
        case .filesAndImages: return "Files and images"
        }
    }
}

private enum ClipboardFormatting {
    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter
    }()

    static func relativeTime(from date: Date, relativeTo now: Date = Date()) -> String {
        let delta = now.timeIntervalSince(date)
        if abs(delta) < 5 {
            return "now"
        }
        return relativeFormatter.localizedString(for: date, relativeTo: now)
    }
}

@MainActor
private final class ClipboardThumbnailCache {
    static let shared = ClipboardThumbnailCache()

    private let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 60
        return c
    }()

    func image(forData data: Data, key: String) -> NSImage? {
        let nsKey = key as NSString
        if let cached = cache.object(forKey: nsKey) {
            return cached
        }
        guard let decoded = NSImage(data: data) else {
            return nil
        }
        cache.setObject(decoded, forKey: nsKey)
        return decoded
    }
}

private struct ClipboardListHeightPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 {
            value = next
        }
    }
}

private struct ClipboardChromeHeightPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 {
            value = next
        }
    }
}

@MainActor
private final class ShelfIconCache {
    static let shared = ShelfIconCache()

    private let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 60
        return c
    }()

    func icon(forFilePath path: String) -> NSImage {
        let key = path as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        let resolved = NSWorkspace.shared.icon(forFile: path)
        cache.setObject(resolved, forKey: key)
        return resolved
    }
}

// MARK: - Dynamic Island Clipboard History View

/// Searchable, keyboard-navigable clipboard history view rendered inside the expanded Dynamic Island.
struct DynamicIslandClipboardView: View {
    @ObservedObject var controller: DynamicIslandPanelController
    @ObservedObject var viewModel: MainViewModel
    @ObservedObject var clipboardManager: ClipboardHistoryManager
    var maxAvailableHeight: CGFloat = 320

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    @State private var searchQuery: String = ""
    @State private var activeFilter: ClipboardFilterOption = .all
    @State private var selectedEntryID: UUID?
    @State private var measuredListHeight: CGFloat = 0
    @State private var measuredTopChromeHeight: CGFloat = 0
    @State private var localFeedback: (message: String, isError: Bool)?
    @State private var localFeedbackDismissWorkItem: DispatchWorkItem?

    @FocusState private var isSearchFieldFocused: Bool
    @FocusState private var isListFocused: Bool

    private var increaseContrast: Bool {
        colorSchemeContrast == .increased
    }

    private var baseStroke: Color {
        increaseContrast ? DynamicIslandPalette.highContrastInputStroke : DynamicIslandPalette.inputStroke
    }

    private var strokeWidth: CGFloat {
        increaseContrast ? 1.5 : 1.0
    }

    private var filteredEntries: [ClipboardHistoryEntry] {
        switch activeFilter {
        case .all:
            return clipboardManager.search(query: searchQuery)
        case .pinned:
            return clipboardManager.search(query: searchQuery, pinnedOnly: true)
        case .links:
            return clipboardManager.search(query: searchQuery, kind: .url)
        case .filesAndImages:
            return clipboardManager.search(query: searchQuery).filter { $0.kind == .file || $0.kind == .image }
        }
    }

    private var selectedEntry: ClipboardHistoryEntry? {
        let current = filteredEntries
        if let selectedEntryID, let match = current.first(where: { $0.id == selectedEntryID }) {
            return match
        }
        return current.first
    }

    private var activeToast: (message: String, isError: Bool)? {
        if let localFeedback {
            return localFeedback
        }
        if let managerFeedback = clipboardManager.lastActionFeedback, !managerFeedback.isEmpty {
            return (managerFeedback, false)
        }
        if let persistenceError = clipboardManager.lastPersistenceError, !persistenceError.isEmpty {
            return (persistenceError, true)
        }
        return nil
    }

    private var maxListScrollHeight: CGFloat {
        let dynamicChrome = measuredTopChromeHeight > 0 ? ceil(measuredTopChromeHeight + 28) : 108
        let chromeAllowance = max(108, dynamicChrome)
        let floorHeight: CGFloat = maxAvailableHeight < 220 ? 64 : 88
        return max(floorHeight, maxAvailableHeight - chromeAllowance)
    }

    var body: some View {
        let currentEntries = filteredEntries

        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                searchAndClearBar

                filterAndToastBar(matchingCount: currentEntries.count)
            }
            .background(
                GeometryReader { geo in
                    Color.clear.preference(key: ClipboardChromeHeightPreferenceKey.self, value: geo.size.height)
                }
            )

            if currentEntries.isEmpty {
                emptyStateCard
            } else {
                entriesListView(entries: currentEntries)
            }
        }
        .onPreferenceChange(ClipboardChromeHeightPreferenceKey.self) { newHeight in
            DispatchQueue.main.async {
                if abs(measuredTopChromeHeight - newHeight) > 1 {
                    measuredTopChromeHeight = newHeight
                }
            }
        }
        .onAppear {
            syncSelection(with: currentEntries)
            if controller.isExpanded && controller.activeIslandTab == .clipboard {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                    guard controller.isExpanded, controller.activeIslandTab == .clipboard, !isSearchFieldFocused else {
                        return
                    }
                    isListFocused = true
                }
            }
        }
        .onDisappear {
            isSearchFieldFocused = false
            isListFocused = false
            localFeedbackDismissWorkItem?.cancel()
            localFeedbackDismissWorkItem = nil
        }
        .onChange(of: currentEntries.map(\.id)) { _, _ in
            syncSelection(with: currentEntries)
        }
        .onChange(of: currentEntries.isEmpty) { _, isEmpty in
            if isEmpty {
                measuredListHeight = 0
            }
        }
        .onChange(of: clipboardManager.lastActionFeedback) { _, newValue in
            if newValue != nil, localFeedback?.isError == false {
                localFeedback = nil
            }
        }
        .onChange(of: isSearchFieldFocused) { _, focused in
            if focused {
                controller.pinExpansion()
            }
        }
        .onChange(of: searchQuery) { _, newValue in
            let hasSearch = !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if hasSearch {
                controller.pinExpansion()
            }
        }
        .onKeyPress(phases: .down) { keyPress in
            if keyPress.key == KeyEquivalent("f") && keyPress.modifiers == .command {
                controller.pinExpansion()
                isListFocused = false
                isSearchFieldFocused = true
                return .handled
            }
            return .ignored
        }
    }

    // MARK: - Search & Clear Bar

    private var searchAndClearBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                searchFieldBox
                if !clipboardManager.entries.isEmpty {
                    clearButtonsStrip
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                searchFieldBox
                if !clipboardManager.entries.isEmpty {
                    HStack(spacing: 6) {
                        clearButtonsStrip
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    private var searchFieldBox: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(isSearchFieldFocused ? Color.omniAccent : DynamicIslandPalette.textMuted)
                .accessibilityHidden(true)

            ZStack(alignment: .leading) {
                if searchQuery.isEmpty {
                    Text("Search clipboard...")
                        .font(.system(size: 11.5))
                        .foregroundColor(DynamicIslandPalette.textMuted)
                        .allowsHitTesting(false)
                }

                TextField("", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                    .foregroundColor(DynamicIslandPalette.textPrimary)
                    .focused($isSearchFieldFocused)
                    .accessibilityLabel("Search clipboard history")
                    .accessibilityHint("Filter copied text, links, files, and source apps")
                    .onSubmit {
                        if let target = selectedEntry {
                            copyEntry(target)
                        }
                    }
            }
            .onKeyPress(phases: [.down, .repeat]) { keyPress in
                handleSearchFieldKeyPress(keyPress)
            }

            if !searchQuery.isEmpty {
                Button(action: {
                    controller.pinExpansion()
                    searchQuery = ""
                }) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(DynamicIslandPalette.textMuted)
                        .frame(width: 22, height: 22)
                        .contentShape(Circle())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .help("Clear search query")
                .accessibilityLabel("Clear search query")
            }
        }
        .padding(.horizontal, 9)
        .frame(minHeight: 28)
        .background(reduceTransparency ? DynamicIslandPalette.opaqueSurface : DynamicIslandPalette.inputFill)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(
                    isSearchFieldFocused
                        ? Color.omniAccent.opacity(increaseContrast ? 0.95 : 0.70)
                        : baseStroke,
                    lineWidth: strokeWidth
                )
        )
    }

    private var clearButtonsStrip: some View {
        let hasUnpinned = clipboardManager.entries.contains { !$0.isPinned }
        return HStack(spacing: 5) {
            Button(action: {
                controller.pinExpansion()
                viewModel.clearClipboardHistory(includePinned: false)
            }) {
                Text("Clear Unpinned")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundColor(hasUnpinned ? DynamicIslandPalette.textPrimary : DynamicIslandPalette.textMuted)
                    .padding(.horizontal, 8)
                    .frame(minHeight: 26)
                    .background(DynamicIslandPalette.controlFill)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(baseStroke, lineWidth: strokeWidth))
                    .contentShape(Capsule())
            }
            .buttonStyle(OmniTactileButtonStyle())
            .disabled(!hasUnpinned)
            .opacity(hasUnpinned ? 1.0 : 0.55)
            .help("Remove all unpinned clipboard entries")
            .accessibilityLabel("Clear unpinned clipboard items")
            .accessibilityHint("Deletes unpinned clipboard history while preserving pinned entries")

            Button(action: {
                controller.pinExpansion()
                viewModel.clearClipboardHistory(includePinned: true)
                selectedEntryID = nil
            }) {
                Text("Clear All")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundColor(.white)
                    .padding(.horizontal, 8)
                    .frame(minHeight: 26)
                    .background(Color.omniDestructiveFill)
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .stroke(
                                increaseContrast ? DynamicIslandPalette.highContrastSurfaceStroke : Color.clear,
                                lineWidth: increaseContrast ? 1.5 : 0
                            )
                    )
                    .contentShape(Capsule())
            }
            .buttonStyle(OmniTactileButtonStyle())
            .help("Clear all clipboard history including pinned items")
            .accessibilityLabel("Clear all clipboard history")
            .accessibilityHint("Permanently deletes all clipboard history entries including pinned items")
        }
    }

    // MARK: - Filter Chips & Feedback Toast

    private func filterAndToastBar(matchingCount: Int) -> some View {
        HStack(spacing: 5) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(ClipboardFilterOption.allCases) { option in
                        let isSelected = (activeFilter == option)
                        Button(action: {
                            controller.pinExpansion()
                            if reduceMotion {
                                activeFilter = option
                            } else {
                                withAnimation(.easeInOut(duration: 0.14)) {
                                    activeFilter = option
                                }
                            }
                            isSearchFieldFocused = false
                            isListFocused = true
                        }) {
                            HStack(spacing: 4) {
                                Image(systemName: option.iconName)
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundColor(isSelected ? Color.omniAccent : DynamicIslandPalette.textMuted)
                                    .accessibilityHidden(true)

                                Text(option.title)
                                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                                    .fixedSize(horizontal: true, vertical: false)
                                    .foregroundColor(isSelected ? DynamicIslandPalette.textPrimary : DynamicIslandPalette.textSecondary)
                            }
                            .padding(.horizontal, 8)
                            .frame(minHeight: 24)
                            .background(
                                isSelected
                                    ? Color.omniAccent.opacity(reduceTransparency ? 0.30 : 0.20)
                                    : DynamicIslandPalette.controlFill
                            )
                            .clipShape(Capsule())
                            .overlay(
                                Capsule()
                                    .stroke(
                                        isSelected ? Color.omniAccent.opacity(increaseContrast ? 0.95 : 0.72) : baseStroke,
                                        lineWidth: strokeWidth
                                    )
                            )
                            .contentShape(Capsule())
                        }
                        .buttonStyle(OmniTactileButtonStyle())
                        .accessibilityLabel("Filter: \(option.accessibilityName)")
                        .accessibilityValue(isSelected ? "Selected" : "Available")
                        .accessibilityHint("Filters clipboard history to \(option.accessibilityName)")
                        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                    }
                }
            }

            if let toast = activeToast {
                HStack(spacing: 4) {
                    Image(systemName: toast.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundColor(toast.isError ? Color.omniRed : Color.omniEmerald)
                        .accessibilityHidden(true)

                    Text(toast.message)
                        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                        .foregroundColor(DynamicIslandPalette.textPrimary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    (toast.isError ? Color.omniRed : Color.omniEmerald)
                        .opacity(reduceTransparency ? 0.28 : 0.16)
                )
                .clipShape(Capsule())
                .overlay(
                    Capsule().stroke(
                        (toast.isError ? Color.omniRed : Color.omniEmerald)
                            .opacity(increaseContrast ? 0.85 : 0.45),
                        lineWidth: strokeWidth
                    )
                )
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.94)))
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Clipboard status: \(toast.message)")
            } else {
                Text("\(matchingCount)")
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(DynamicIslandPalette.textMuted)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(DynamicIslandPalette.controlFill)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(baseStroke, lineWidth: strokeWidth))
                    .accessibilityLabel("\(matchingCount) clipboard items")
            }
        }
    }

    // MARK: - Entries List & Empty State

    private func entriesListView(entries: [ClipboardHistoryEntry]) -> some View {
        let resolvedListHeight: CGFloat = {
            if entries.count <= 5, measuredListHeight > 0 {
                return min(measuredListHeight, maxListScrollHeight)
            }
            return maxListScrollHeight
        }()

        return VStack(alignment: .leading, spacing: 5) {
            ScrollViewReader { scrollProxy in
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(spacing: 6) {
                        ForEach(entries) { entry in
                            ClipboardEntryRow(
                                entry: entry,
                                isSelected: selectedEntry?.id == entry.id,
                                isTransforming: clipboardManager.isTransformingEntryID == entry.id,
                                increaseContrast: increaseContrast,
                                reduceTransparency: reduceTransparency,
                                reduceMotion: reduceMotion,
                                onSelect: {
                                    controller.pinExpansion()
                                    selectedEntryID = entry.id
                                    isSearchFieldFocused = false
                                    isListFocused = true
                                },
                                onCopy: {
                                    copyEntry(entry)
                                },
                                onPaste: {
                                    pasteEntry(entry)
                                },
                                onTogglePin: {
                                    controller.pinExpansion()
                                    _ = clipboardManager.togglePin(id: entry.id)
                                },
                                onTransform: { preset in
                                    controller.pinExpansion()
                                    selectedEntryID = entry.id
                                    viewModel.transformClipboardEntry(id: entry.id, preset: preset)
                                },
                                onDelete: {
                                    deleteEntry(entry, currentList: entries)
                                }
                            )
                            .id(entry.id)
                        }
                    }
                    .padding(.vertical, 1)
                    .background(
                        GeometryReader { geo in
                            Color.clear.preference(key: ClipboardListHeightPreferenceKey.self, value: geo.size.height)
                        }
                    )
                }
                .onPreferenceChange(ClipboardListHeightPreferenceKey.self) { newHeight in
                    DispatchQueue.main.async {
                        if abs(measuredListHeight - newHeight) > 1 {
                            measuredListHeight = newHeight
                        }
                    }
                }
                .onChange(of: selectedEntryID) { _, newID in
                    guard let newID else { return }
                    if reduceMotion {
                        scrollProxy.scrollTo(newID)
                    } else {
                        withAnimation(.easeInOut(duration: 0.14)) {
                            scrollProxy.scrollTo(newID)
                        }
                    }
                }
            }
            .frame(height: resolvedListHeight)
            .focusable(true)
            .focused($isListFocused)
            .focusEffectDisabled()
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Clipboard history list")
            .accessibilityValue(selectedEntry.map { "Selected: \($0.previewText)" } ?? "No selection")
            .onKeyPress(phases: [.down, .repeat]) { keyPress in
                handleListKeyPress(keyPress, entries: entries)
            }

            // Keyboard shortcut legend
            HStack(spacing: 8) {
                Text("↑↓ Select")
                Text("⏎ Copy")
                Text("⌘⏎ Paste")
                Text("⌫ Delete")
                Spacer(minLength: 0)
                Text("⌘F Search")
            }
            .font(.system(size: 9, weight: .medium, design: .monospaced))
            .foregroundColor(DynamicIslandPalette.textMuted)
            .accessibilityHidden(true)
        }
    }

    private var emptyStateCard: some View {
        let isFilteredEmpty = !clipboardManager.entries.isEmpty
        return VStack(spacing: 7) {
            Image(systemName: isFilteredEmpty ? "magnifyingglass" : "doc.on.clipboard")
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(Color.omniAccent)
                .accessibilityHidden(true)

            Text(isFilteredEmpty ? "No Matching Clipboard Entries" : "Clipboard History is Empty")
                .font(.system(size: 11.5, weight: .bold, design: .rounded))
                .foregroundColor(DynamicIslandPalette.textPrimary)

            Text(
                isFilteredEmpty
                    ? "Try a different keyword or reset your active filter."
                    : (clipboardManager.isEnabled
                        ? "Copy text, links, images, or files in any app. Password managers and transient pastes are skipped automatically."
                        : "Clipboard capture is paused. Enable Capture Clipboard History in Settings.")
            )
            .font(.system(size: 10))
            .foregroundColor(DynamicIslandPalette.textSecondary)
            .multilineTextAlignment(.center)
            .lineSpacing(1.5)
            .fixedSize(horizontal: false, vertical: true)

            if isFilteredEmpty {
                Button(action: {
                    controller.pinExpansion()
                    searchQuery = ""
                    activeFilter = .all
                }) {
                    Text("Reset Filters")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .fixedSize(horizontal: true, vertical: false)
                        .foregroundColor(DynamicIslandPalette.textPrimary)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 24)
                        .background(Color.omniAccent.opacity(0.24))
                        .clipShape(Capsule())
                        .overlay(
                            Capsule().stroke(Color.omniAccent.opacity(increaseContrast ? 0.90 : 0.55), lineWidth: strokeWidth)
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .accessibilityLabel("Reset clipboard filters")
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 14)
        .padding(.vertical, 16)
        .background(reduceTransparency ? DynamicIslandPalette.opaqueSurface : DynamicIslandPalette.inputFill)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(baseStroke, lineWidth: strokeWidth)
        )
        .accessibilityElement(children: .contain)
    }

    // MARK: - Actions & Keyboard Handling

    private func syncSelection(with entries: [ClipboardHistoryEntry]) {
        guard !entries.isEmpty else {
            selectedEntryID = nil
            return
        }
        if let selectedEntryID, entries.contains(where: { $0.id == selectedEntryID }) {
            return
        }
        selectedEntryID = entries.first?.id
    }

    private func handleSearchFieldKeyPress(_ keyPress: KeyPress) -> KeyPress.Result {
        // Handle Command+Return to paste without interfering with normal text editing or cursor movement.
        if keyPress.key == .return && keyPress.modifiers.contains(.command) {
            guard keyPress.phase == .down, let target = selectedEntry else { return .ignored }
            pasteEntry(target)
            return .handled
        }
        // Leave cursor navigation (Left/Right/Up), Backspace, and text entry untouched inside Search TextField.
        if keyPress.key == .downArrow && keyPress.modifiers.isEmpty {
            let current = filteredEntries
            guard !current.isEmpty else { return .ignored }
            if selectedEntryID == nil || !current.contains(where: { $0.id == selectedEntryID }) {
                selectedEntryID = current.first?.id
            }
            isSearchFieldFocused = false
            isListFocused = true
            return .handled
        }
        return .ignored
    }

    private func handleListKeyPress(_ keyPress: KeyPress, entries: [ClipboardHistoryEntry]) -> KeyPress.Result {
        if keyPress.key == KeyEquivalent("f") && keyPress.modifiers.contains(.command) {
            controller.pinExpansion()
            isListFocused = false
            isSearchFieldFocused = true
            return .handled
        }

        if keyPress.key == .upArrow && keyPress.modifiers.isEmpty {
            moveSelection(delta: -1, in: entries)
            return .handled
        }

        if keyPress.key == .downArrow && keyPress.modifiers.isEmpty {
            moveSelection(delta: 1, in: entries)
            return .handled
        }

        guard keyPress.phase == .down else {
            return .ignored
        }

        if keyPress.key == .return {
            guard let target = selectedEntry else { return .ignored }
            if keyPress.modifiers.contains(.command) {
                pasteEntry(target)
                return .handled
            } else if keyPress.modifiers.isEmpty {
                copyEntry(target)
                return .handled
            }
        }

        let isBackspaceOrDelete = (keyPress.key == .delete)
            || keyPress.characters == "\u{7F}"
            || keyPress.characters == "\u{08}"
            || keyPress.characters == "\u{F728}"
        if isBackspaceOrDelete && !isSearchFieldFocused {
            guard let target = selectedEntry else { return .ignored }
            deleteEntry(target, currentList: entries)
            return .handled
        }

        return .ignored
    }

    private func moveSelection(delta: Int, in entries: [ClipboardHistoryEntry]) {
        guard !entries.isEmpty else {
            selectedEntryID = nil
            return
        }
        guard let currentID = selectedEntryID,
              let currentIndex = entries.firstIndex(where: { $0.id == currentID }) else {
            selectedEntryID = delta >= 0 ? entries.first?.id : entries.last?.id
            return
        }
        let nextIndex = min(max(0, currentIndex + delta), entries.count - 1)
        selectedEntryID = entries[nextIndex].id
    }

    private func copyEntry(_ entry: ClipboardHistoryEntry) {
        controller.pinExpansion()
        selectedEntryID = entry.id
        if !clipboardManager.copyToPasteboard(id: entry.id) {
            showLocalFeedback("Unable to copy entry", isError: true)
        }
    }

    private func pasteEntry(_ entry: ClipboardHistoryEntry) {
        controller.pinExpansion()
        selectedEntryID = entry.id
        localFeedbackDismissWorkItem?.cancel()
        localFeedback = nil
        Task {
            do {
                let result = try await clipboardManager.pasteEntryToActiveApp(id: entry.id)
                let managerFeedback = clipboardManager.lastActionFeedback
                let isImageCopyFallback = entry.kind == .image
                    && (managerFeedback?.localizedCaseInsensitiveContains("Copied image") == true)
                if isImageCopyFallback {
                    showLocalFeedback(managerFeedback ?? "Copied image to clipboard (press ⌘V to paste)", isError: false)
                } else {
                    if let managerFeedback, !managerFeedback.isEmpty {
                        showLocalFeedback(managerFeedback, isError: false)
                    } else if entry.kind == .image {
                        showLocalFeedback("Pasted image to \(result.targetAppName ?? "Active App")", isError: false)
                    }
                    controller.setExpanded(false, reason: .collapsed)
                }
            } catch {
                showLocalFeedback(error.localizedDescription, isError: true)
            }
        }
    }

    private func deleteEntry(_ entry: ClipboardHistoryEntry, currentList: [ClipboardHistoryEntry]) {
        controller.pinExpansion()
        let currentIndex = currentList.firstIndex(where: { $0.id == entry.id })
        let deleted = clipboardManager.delete(id: entry.id)
        guard deleted else { return }

        let remaining = currentList.filter { $0.id != entry.id }
        if remaining.isEmpty {
            selectedEntryID = nil
        } else if let currentIndex {
            let nextIndex = min(currentIndex, remaining.count - 1)
            selectedEntryID = remaining[nextIndex].id
        } else {
            selectedEntryID = remaining.first?.id
        }
    }

    private func showLocalFeedback(_ message: String, isError: Bool) {
        localFeedbackDismissWorkItem?.cancel()
        localFeedback = (message, isError)
        let work = DispatchWorkItem {
            if localFeedback?.message == message {
                localFeedback = nil
            }
        }
        localFeedbackDismissWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0, execute: work)
    }
}

// MARK: - Clipboard Entry Row

private struct ClipboardEntryRow: View {
    let entry: ClipboardHistoryEntry
    let isSelected: Bool
    let isTransforming: Bool
    let increaseContrast: Bool
    let reduceTransparency: Bool
    let reduceMotion: Bool
    let onSelect: () -> Void
    let onCopy: () -> Void
    let onPaste: () -> Void
    let onTogglePin: () -> Void
    let onTransform: (ClipboardTransformPreset) -> Void
    let onDelete: () -> Void

    @State private var isHovered: Bool = false

    private var strokeColor: Color {
        if isSelected {
            return Color.omniAccent.opacity(increaseContrast ? 0.95 : 0.78)
        }
        if isHovered {
            return increaseContrast ? DynamicIslandPalette.highContrastInputStroke : DynamicIslandPalette.surfaceStroke
        }
        return increaseContrast ? DynamicIslandPalette.highContrastInputStroke : DynamicIslandPalette.inputStroke
    }

    private var fillColor: Color {
        if reduceTransparency {
            return DynamicIslandPalette.opaqueSurface
        }
        if isSelected {
            return Color.omniAccent.opacity(0.16)
        }
        if isHovered {
            return DynamicIslandPalette.controlFill
        }
        return DynamicIslandPalette.inputFill
    }

    private var kindBadgeTint: Color {
        switch entry.kind {
        case .text: return Color.omniAccent
        case .url: return Color.omniEmerald
        case .image: return Color.omniAmber
        case .file: return Color.omniAccent
        }
    }

    private var kindIconName: String {
        switch entry.kind {
        case .text: return "doc.text"
        case .url: return "link"
        case .image: return "photo"
        case .file: return "doc.fill"
        }
    }

    private var canTransformText: Bool {
        guard let payload = entry.primaryTextPayload else { return false }
        return !payload.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        let strokeWidth: CGFloat = (isSelected || increaseContrast) ? 1.5 : 1.0
        let relativeTimeText = ClipboardFormatting.relativeTime(from: entry.lastCopiedAt)

        VStack(alignment: .leading, spacing: 6) {
            // Top selectable content row (isolated from trailing/bottom action buttons)
            HStack(alignment: .top, spacing: 8) {
                leadingVisual

                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.previewText)
                        .font(.system(size: 11, weight: .medium, design: entry.kind == .url ? .monospaced : .default))
                        .foregroundColor(DynamicIslandPalette.textPrimary)
                        .lineLimit(2)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    HStack(spacing: 5) {
                        Text(entry.kind.displayName)
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .fixedSize(horizontal: true, vertical: false)
                            .foregroundColor(DynamicIslandPalette.textPrimary)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(kindBadgeTint.opacity(0.20))
                            .clipShape(Capsule())
                            .overlay(
                                Capsule().stroke(
                                    kindBadgeTint.opacity(increaseContrast ? 0.80 : 0.50),
                                    lineWidth: increaseContrast ? 1.25 : 0.8
                                )
                            )

                        if let appName = entry.sourceAppName, !appName.isEmpty {
                            Text(appName)
                                .font(.system(size: 9, weight: .semibold, design: .rounded))
                                .foregroundColor(DynamicIslandPalette.textSecondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 1.5)
                                .background(DynamicIslandPalette.controlFill)
                                .clipShape(Capsule())
                        }

                        if entry.copyCount > 1 {
                            Text("×\(entry.copyCount)")
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .fixedSize(horizontal: true, vertical: false)
                                .foregroundColor(DynamicIslandPalette.textSecondary)
                        }

                        Spacer(minLength: 4)

                        if entry.isPinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundColor(Color.omniAmber)
                                .accessibilityLabel("Pinned")
                        }

                        Text(relativeTimeText)
                            .font(.system(size: 9, weight: .medium, design: .monospaced))
                            .fixedSize(horizontal: true, vertical: false)
                            .foregroundColor(DynamicIslandPalette.textMuted)
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(count: 2) {
                onSelect()
                onCopy()
            }
            .onTapGesture {
                onSelect()
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(entry.kind.displayName): \(entry.previewText)")
            .accessibilityValue(
                [
                    entry.sourceAppName.map { "from \($0)" },
                    relativeTimeText,
                    entry.isPinned ? "Pinned" : nil
                ]
                .compactMap { $0 }
                .joined(separator: ", ")
            )
            .accessibilityHint("Click to select, double-click to copy to clipboard")
            .accessibilityAddTraits(isSelected ? [.isSelected] : [])

            // Explicit Row Action Controls
            HStack(spacing: 5) {
                Button(action: onCopy) {
                    HStack(spacing: 3.5) {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 9, weight: .semibold))
                            .accessibilityHidden(true)
                        Text("Copy")
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .foregroundColor(DynamicIslandPalette.textPrimary)
                    .padding(.horizontal, 8)
                    .frame(minHeight: 24)
                    .background(DynamicIslandPalette.controlFill)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(baseActionStroke, lineWidth: strokeWidth))
                    .contentShape(Capsule())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .help("Copy item to system clipboard (⏎)")
                .accessibilityLabel("Copy \(entry.kind.displayName)")
                .accessibilityHint("Writes this entry back to the system clipboard")

                Button(action: onPaste) {
                    HStack(spacing: 3.5) {
                        Image(systemName: "doc.on.clipboard")
                            .font(.system(size: 9, weight: .semibold))
                            .accessibilityHidden(true)
                        Text("Paste")
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .foregroundColor(DynamicIslandPalette.textPrimary)
                    .padding(.horizontal, 8)
                    .frame(minHeight: 24)
                    .background(Color.omniAccent.opacity(0.22))
                    .clipShape(Capsule())
                    .overlay(
                        Capsule().stroke(
                            Color.omniAccent.opacity(increaseContrast ? 0.90 : 0.50),
                            lineWidth: strokeWidth
                        )
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .help("Paste directly into the active application (⌘⏎)")
                .accessibilityLabel("Paste \(entry.kind.displayName)")
                .accessibilityHint("Inserts this entry into the previously active application")

                Button(action: onTogglePin) {
                    HStack(spacing: 3.5) {
                        Image(systemName: entry.isPinned ? "pin.slash" : "pin.fill")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundColor(entry.isPinned ? Color.omniAmber : DynamicIslandPalette.textSecondary)
                            .accessibilityHidden(true)
                        Text(entry.isPinned ? "Unpin" : "Pin")
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                            .fixedSize(horizontal: true, vertical: false)
                            .foregroundColor(DynamicIslandPalette.textPrimary)
                    }
                    .padding(.horizontal, 8)
                    .frame(minHeight: 24)
                    .background(entry.isPinned ? Color.omniAmber.opacity(0.18) : DynamicIslandPalette.controlFill)
                    .clipShape(Capsule())
                    .overlay(
                        Capsule().stroke(
                            entry.isPinned ? Color.omniAmber.opacity(increaseContrast ? 0.85 : 0.45) : baseActionStroke,
                            lineWidth: strokeWidth
                        )
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .help(entry.isPinned ? "Unpin clipboard entry" : "Pin clipboard entry to keep across clears")
                .accessibilityLabel(entry.isPinned ? "Unpin item" : "Pin item")
                .accessibilityValue(entry.isPinned ? "Pinned" : "Unpinned")

                if canTransformText {
                    Menu {
                        ForEach(ClipboardTransformPreset.allCases) { preset in
                            Button(preset.displayName) {
                                onTransform(preset)
                            }
                        }
                    } label: {
                        HStack(spacing: 3.5) {
                            if isTransforming {
                                ProgressView()
                                    .controlSize(.mini)
                                    .scaleEffect(0.65)
                            } else {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundColor(Color.omniAccent)
                                    .accessibilityHidden(true)
                            }
                            Text("AI")
                                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                .fixedSize(horizontal: true, vertical: false)
                                .foregroundColor(DynamicIslandPalette.textPrimary)
                        }
                        .padding(.horizontal, 8)
                        .frame(minHeight: 24)
                        .background(DynamicIslandPalette.controlFill)
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(baseActionStroke, lineWidth: strokeWidth))
                        .contentShape(Capsule())
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .disabled(isTransforming)
                    .help("Transform clipboard text with AI and copy result")
                    .accessibilityLabel("AI transform clipboard text")
                    .accessibilityHint("Opens AI cleanup and formatting presets")
                }

                Spacer(minLength: 4)

                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundColor(Color.omniRed)
                        .frame(width: 24, height: 24)
                        .background(Color.omniRed.opacity(0.14))
                        .clipShape(Circle())
                        .overlay(
                            Circle().stroke(
                                Color.omniRed.opacity(increaseContrast ? 0.80 : 0.35),
                                lineWidth: strokeWidth
                            )
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .help("Delete clipboard entry (⌫)")
                .accessibilityLabel("Delete clipboard entry")
                .accessibilityHint("Removes this entry from clipboard history")
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(fillColor)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(strokeColor, lineWidth: strokeWidth)
        )
        .onHover { hovering in
            if reduceMotion {
                isHovered = hovering
            } else {
                withAnimation(.easeInOut(duration: 0.12)) {
                    isHovered = hovering
                }
            }
        }
    }

    private var baseActionStroke: Color {
        increaseContrast ? DynamicIslandPalette.highContrastInputStroke : DynamicIslandPalette.inputStroke
    }

    @ViewBuilder
    private var leadingVisual: some View {
        if entry.hasImage,
           let imageData = entry.imagePNGData,
           let nsImage = ClipboardThumbnailCache.shared.image(forData: imageData, key: entry.contentHash) {
            Image(nsImage: nsImage)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: 32, height: 32)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(baseActionStroke, lineWidth: increaseContrast ? 1.5 : 0.8)
                )
                .accessibilityHidden(true)
        } else {
            Image(systemName: kindIconName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(kindBadgeTint)
                .frame(width: 28, height: 28)
                .background(kindBadgeTint.opacity(0.16))
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .accessibilityHidden(true)
        }
    }
}

// MARK: - AppKit Drag-Out Source (NSDraggingSource)

/// Transparent AppKit `NSViewRepresentable` initiating genuine Finder/Mail/Slack/Xcode `NSDraggingSession`
/// drag-outs from OmniDesk's `.nonactivatingPanel` using `[NSURL]` pasteboard writers and Finder icons.
struct ShelfDragSourceRepresentable: NSViewRepresentable {
    let fileURLs: [URL]
    var helpText: String = "Drag to Finder, Mail, Slack, or Xcode"
    var onClick: (() -> Void)? = nil

    func makeNSView(context: Context) -> ShelfDragSourceNSView {
        let view = ShelfDragSourceNSView()
        view.fileURLs = fileURLs
        view.toolTip = helpText
        view.onClick = onClick
        return view
    }

    func updateNSView(_ nsView: ShelfDragSourceNSView, context: Context) {
        nsView.fileURLs = fileURLs
        nsView.toolTip = helpText
        nsView.onClick = onClick
    }
}

/// AppKit `NSView` implementing `NSDraggingSource` and `ShelfDragInitiatingView`
/// for reliable non-activating single-item and batch `[NSURL]` drag-out.
final class ShelfDragSourceNSView: NSView, NSDraggingSource, ShelfDragInitiatingView {
    var fileURLs: [URL] = []
    var onClick: (() -> Void)?

    private var dragStartPoint: NSPoint?
    private var mouseDownEvent: NSEvent?
    private var didStartDragSession: Bool = false

    override var isOpaque: Bool { false }
    override var mouseDownCanMoveWindow: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        dragStartPoint = convert(event.locationInWindow, from: nil)
        mouseDownEvent = event
        didStartDragSession = false
    }

    override func mouseUp(with event: NSEvent) {
        if !didStartDragSession {
            onClick?()
            DynamicIslandPanelController.shared.endInternalPanelDragInteraction()
        }
        resetDragTracking()
    }

    override func mouseDragged(with event: NSEvent) {
        guard !didStartDragSession, let startPoint = dragStartPoint else {
            return
        }
        let currentPoint = convert(event.locationInWindow, from: nil)
        let distance = hypot(currentPoint.x - startPoint.x, currentPoint.y - startPoint.y)
        guard distance >= 3.0 else {
            return
        }

        let existingURLs = fileURLs.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !existingURLs.isEmpty else {
            return
        }

        var draggingItems: [NSDraggingItem] = []
        draggingItems.reserveCapacity(existingURLs.count)

        for (index, url) in existingURLs.enumerated() {
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            let rawIcon = ShelfIconCache.shared.icon(forFilePath: url.path)
            let iconCopy = (rawIcon.copy() as? NSImage) ?? rawIcon
            iconCopy.size = NSSize(width: 36, height: 36)

            let stackOffset = CGFloat(min(index, 4))
            let origin = NSPoint(
                x: currentPoint.x - 18 + (stackOffset * 5),
                y: currentPoint.y - 18 - (stackOffset * 4)
            )
            item.setDraggingFrame(NSRect(origin: origin, size: NSSize(width: 36, height: 36)), contents: iconCopy)
            draggingItems.append(item)
        }

        didStartDragSession = true
        DynamicIslandPanelController.shared.isInternalShelfDragInProgress = true
        let session = beginDraggingSession(
            with: draggingItems,
            event: mouseDownEvent ?? event,
            source: self
        )
        session.animatesToStartingPositionsOnCancelOrFail = true
    }

    // MARK: - NSDraggingSource

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        switch context {
        case .outsideApplication:
            return .copy
        case .withinApplication:
            return []
        @unknown default:
            return .copy
        }
    }

    func draggingSession(
        _ session: NSDraggingSession,
        endedAt screenPoint: NSPoint,
        operation: NSDragOperation
    ) {
        session.draggingPasteboard.clearContents()
        DynamicIslandPanelController.shared.isInternalShelfDragInProgress = false
        DynamicIslandPanelController.shared.endInternalPanelDragInteraction()
        resetDragTracking()
    }

    private func resetDragTracking() {
        dragStartPoint = nil
        mouseDownEvent = nil
        didStartDragSession = false
    }
}

// MARK: - Dynamic Island Notch Drop Shelf View

private struct ShelfListHeightPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 {
            value = next
        }
    }
}

private struct ShelfChromeHeightPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 {
            value = next
        }
    }
}

/// Floating non-activating Notch Drop Shelf backed by `InteractiveIslandHostingView`'s `NSDraggingDestination`,
/// single-file & batch drag-out (`beginDraggingSession`), Finder reveal, and AI inspection.
struct DynamicIslandNotchShelfView: View {
    @ObservedObject var controller: DynamicIslandPanelController
    @ObservedObject var viewModel: MainViewModel
    @ObservedObject var shelfManager: NotchShelfManager
    var maxAvailableHeight: CGFloat = 320

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    @State private var measuredListHeight: CGFloat = 0
    @State private var measuredTopChromeHeight: CGFloat = 0

    private var increaseContrast: Bool {
        colorSchemeContrast == .increased
    }

    private var baseStroke: Color {
        increaseContrast ? DynamicIslandPalette.highContrastInputStroke : DynamicIslandPalette.inputStroke
    }

    private var strokeWidth: CGFloat {
        increaseContrast ? 1.5 : 1.0
    }

    private var isDropActive: Bool {
        controller.isFileDragHoveredOverNotch
    }

    private var maxListScrollHeight: CGFloat {
        let dynamicChrome = measuredTopChromeHeight > 0 ? ceil(measuredTopChromeHeight + 12) : 140
        let chromeAllowance = max(140, dynamicChrome)
        let floorHeight: CGFloat = maxAvailableHeight < 220 ? 64 : 88
        return max(floorHeight, maxAvailableHeight - chromeAllowance)
    }

    var body: some View {
        let validBatchURLs = shelfManager.existingFileURLs

        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 8) {
                dropZoneBanner(isEmpty: shelfManager.items.isEmpty)

                if !shelfManager.items.isEmpty {
                    shelfToolbar(validBatchURLs: validBatchURLs)
                }
            }
            .background(
                GeometryReader { geo in
                    Color.clear.preference(key: ShelfChromeHeightPreferenceKey.self, value: geo.size.height)
                }
            )

            if !shelfManager.items.isEmpty {
                shelfItemsList
            } else if let feedback = shelfManager.lastShelfFeedback, !feedback.isEmpty {
                feedbackPill(feedback)
            }
        }
        .onPreferenceChange(ShelfChromeHeightPreferenceKey.self) { newHeight in
            DispatchQueue.main.async {
                if abs(measuredTopChromeHeight - newHeight) > 1 {
                    measuredTopChromeHeight = newHeight
                }
            }
        }
        .onAppear {
            shelfManager.pruneMissingFiles()
        }
        .onChange(of: shelfManager.items.isEmpty) { _, isEmpty in
            if isEmpty {
                measuredListHeight = 0
            }
        }
    }

    // MARK: - Drop Zone Banner

    private func dropZoneBanner(isEmpty: Bool) -> some View {
        let borderColor: Color = isDropActive
            ? Color.omniAccent
            : (increaseContrast ? DynamicIslandPalette.highContrastInputStroke : DynamicIslandPalette.surfaceStroke)
        let borderWidth: CGFloat = isDropActive
            ? (increaseContrast ? 2.5 : 2.0)
            : (increaseContrast ? 1.5 : 1.0)
        let fillColor: Color = {
            if reduceTransparency {
                return DynamicIslandPalette.opaqueSurface
            }
            return isDropActive
                ? Color.omniAccent.opacity(0.18)
                : DynamicIslandPalette.inputFill
        }()

        return HStack(spacing: 10) {
            Image(systemName: isDropActive ? "arrow.down.doc.fill" : "tray.and.arrow.down.fill")
                .font(.system(size: isEmpty ? 18 : 14, weight: .semibold))
                .foregroundColor(isDropActive ? Color.omniAccent : DynamicIslandPalette.textSecondary)
                .frame(width: isEmpty ? 32 : 26, height: isEmpty ? 32 : 26)
                .background(
                    (isDropActive ? Color.omniAccent : DynamicIslandPalette.controlFill)
                        .opacity(isDropActive ? 0.22 : 1.0)
                )
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(isDropActive ? "Release to Stage on Notch Shelf" : "Drop Files, Links, Images, or Snippets")
                    .font(.system(size: 11.5, weight: .bold, design: .rounded))
                    .foregroundColor(DynamicIslandPalette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Text(
                    isEmpty
                        ? "Drag anything from Finder, Safari, or screenshots here — drag out anytime without moving originals."
                        : "Drop more items above, or drag staged files straight out to Finder, Mail, Slack, or Xcode."
                )
                .font(.system(size: 9.5))
                .foregroundColor(DynamicIslandPalette.textSecondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, isEmpty ? 13 : 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(fillColor)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(
                    borderColor,
                    style: StrokeStyle(lineWidth: borderWidth, dash: [6, 4])
                )
        )
        .animation(
            reduceMotion ? nil : .easeInOut(duration: 0.16),
            value: isDropActive
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Notch Drop Shelf drop zone")
        .accessibilityValue(isDropActive ? "Drop target active" : "\(shelfManager.items.count) items staged")
        .accessibilityHint("Drag files, URLs, images, or text snippets here to stage them")
    }

    // MARK: - Shelf Toolbar (Drag All / Ask AI / Clear Shelf)

    private func shelfToolbar(validBatchURLs: [URL]) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                dragAllBatchHandle(validBatchURLs: validBatchURLs)

                if let feedback = shelfManager.lastShelfFeedback, !feedback.isEmpty {
                    feedbackPill(feedback)
                }

                Spacer(minLength: 4)

                askAllAIButton
                clearShelfButton
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    dragAllBatchHandle(validBatchURLs: validBatchURLs)
                    Spacer(minLength: 4)
                    askAllAIButton
                    clearShelfButton
                }
                if let feedback = shelfManager.lastShelfFeedback, !feedback.isEmpty {
                    feedbackPill(feedback)
                }
            }
        }
    }

    private func dragAllBatchHandle(validBatchURLs: [URL]) -> some View {
        let count = validBatchURLs.count
        let isEnabled = count > 0

        return HStack(spacing: 5) {
            Image(systemName: "square.stack.3d.up.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(isEnabled ? Color.omniAccent : DynamicIslandPalette.textMuted)
                .accessibilityHidden(true)

            Text("Drag All (\(count))")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .fixedSize(horizontal: true, vertical: false)
                .foregroundColor(isEnabled ? DynamicIslandPalette.textPrimary : DynamicIslandPalette.textMuted)
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 26)
        .background(
            isEnabled
                ? Color.omniAccent.opacity(reduceTransparency ? 0.28 : 0.20)
                : DynamicIslandPalette.controlFill
        )
        .clipShape(Capsule())
        .overlay(
            Capsule()
                .stroke(
                    isEnabled ? Color.omniAccent.opacity(increaseContrast ? 0.95 : 0.65) : baseStroke,
                    lineWidth: strokeWidth
                )
        )
        .overlay {
            if isEnabled {
                ShelfDragSourceRepresentable(
                    fileURLs: validBatchURLs,
                    helpText: "Drag all \(count) staged files out to Finder, Mail, Slack, or Xcode"
                )
                .accessibilityHidden(true)
            }
        }
        .contentShape(Capsule())
        .help(isEnabled ? "Drag all \(count) staged files to another app" : "No staged files available on disk")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Drag All \(count) files")
        .accessibilityHint("Drag this handle onto Finder, Mail, Slack, or Xcode to move or attach all staged items")
    }

    private var askAllAIButton: some View {
        Button(action: {
            controller.pinExpansion()
            viewModel.askAssistantAboutShelfItems()
        }) {
            HStack(spacing: 4) {
                Image(systemName: "sparkles")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(Color.omniAccent)
                    .accessibilityHidden(true)
                Text("Ask AI")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundColor(DynamicIslandPalette.textPrimary)
            }
            .padding(.horizontal, 9)
            .frame(minHeight: 26)
            .background(DynamicIslandPalette.controlFill)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(baseStroke, lineWidth: strokeWidth))
            .contentShape(Capsule())
        }
        .buttonStyle(OmniTactileButtonStyle())
        .help("Ask OmniDesk Assistant about all staged shelf items")
        .accessibilityLabel("Ask AI about shelf items")
        .accessibilityHint("Sends all staged shelf filenames and paths to the Assistant tab")
    }

    private var clearShelfButton: some View {
        Button(action: {
            controller.pinExpansion()
            shelfManager.clear()
        }) {
            Text("Clear Shelf")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .fixedSize(horizontal: true, vertical: false)
                .foregroundColor(.white)
                .padding(.horizontal, 9)
                .frame(minHeight: 26)
                .background(Color.omniDestructiveFill)
                .clipShape(Capsule())
                .overlay(
                    Capsule().stroke(
                        increaseContrast ? DynamicIslandPalette.highContrastSurfaceStroke : Color.clear,
                        lineWidth: increaseContrast ? 1.5 : 0
                    )
                )
                .contentShape(Capsule())
        }
        .buttonStyle(OmniTactileButtonStyle())
        .help("Clear all items from the Notch Drop Shelf (keeps original user files intact)")
        .accessibilityLabel("Clear Shelf")
        .accessibilityHint("Removes staged references and temporary snippets from the shelf without deleting user files")
    }

    private func feedbackPill(_ text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundColor(Color.omniEmerald)
                .accessibilityHidden(true)
            Text(text)
                .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                .foregroundColor(DynamicIslandPalette.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Color.omniEmerald.opacity(reduceTransparency ? 0.28 : 0.16))
        .clipShape(Capsule())
        .overlay(
            Capsule().stroke(Color.omniEmerald.opacity(increaseContrast ? 0.85 : 0.45), lineWidth: strokeWidth)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Shelf status: \(text)")
    }

    // MARK: - Staged Items List

    private var shelfItemsList: some View {
        let items = shelfManager.items
        let resolvedHeight: CGFloat = {
            if items.count <= 4, measuredListHeight > 0 {
                return min(measuredListHeight, maxListScrollHeight)
            }
            return maxListScrollHeight
        }()

        return ScrollView(.vertical, showsIndicators: true) {
            LazyVStack(spacing: 6) {
                ForEach(items) { item in
                    ShelfItemRow(
                        item: item,
                        increaseContrast: increaseContrast,
                        reduceTransparency: reduceTransparency,
                        reduceMotion: reduceMotion,
                        onAskAI: {
                            controller.pinExpansion()
                            viewModel.askAssistantAboutShelfItems(
                                instruction: "Check metadata for staged shelf item '\(item.displayName)' at '\(item.fileURL.path)' via `shelf_list` and suggest organizing, Finder, or Obsidian workflows for this file."
                            )
                        },
                        onRevealInFinder: {
                            controller.pinExpansion()
                            _ = shelfManager.revealInFinder(id: item.id)
                        },
                        onRemove: {
                            controller.pinExpansion()
                            _ = shelfManager.remove(id: item.id)
                        }
                    )
                }
            }
            .padding(.vertical, 1)
            .background(
                GeometryReader { geo in
                    Color.clear.preference(key: ShelfListHeightPreferenceKey.self, value: geo.size.height)
                }
            )
        }
        .frame(height: resolvedHeight)
        .onPreferenceChange(ShelfListHeightPreferenceKey.self) { newHeight in
            DispatchQueue.main.async {
                if abs(measuredListHeight - newHeight) > 1 {
                    measuredListHeight = newHeight
                }
            }
        }
    }
}

// MARK: - Shelf Item Row

private struct ShelfItemRow: View {
    let item: NotchShelfItem
    let increaseContrast: Bool
    let reduceTransparency: Bool
    let reduceMotion: Bool
    let onAskAI: () -> Void
    let onRevealInFinder: () -> Void
    let onRemove: () -> Void

    @State private var isHovered: Bool = false

    private var strokeColor: Color {
        if isHovered {
            return increaseContrast ? DynamicIslandPalette.highContrastInputStroke : DynamicIslandPalette.surfaceStroke
        }
        return increaseContrast ? DynamicIslandPalette.highContrastInputStroke : DynamicIslandPalette.inputStroke
    }

    private var strokeWidth: CGFloat {
        increaseContrast ? 1.5 : 1.0
    }

    var body: some View {
        let exists = item.existsOnDisk
        let fileIcon = ShelfIconCache.shared.icon(forFilePath: item.fileURL.path)

        HStack(spacing: 8) {
            // Left Draggable Region (AppKit NSDraggingSource overlay kept clear of SwiftUI action buttons)
            HStack(spacing: 8) {
                Image(nsImage: fileIcon)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 28, height: 28)
                    .opacity(exists ? 1.0 : 0.55)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.displayName)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundColor(exists ? DynamicIslandPalette.textPrimary : DynamicIslandPalette.textMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    HStack(spacing: 5) {
                        Text(item.kindBadge)
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .fixedSize(horizontal: true, vertical: false)
                            .foregroundColor(DynamicIslandPalette.textPrimary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Color.omniAccent.opacity(0.20))
                            .clipShape(Capsule())
                            .overlay(
                                Capsule().stroke(
                                    Color.omniAccent.opacity(increaseContrast ? 0.80 : 0.50),
                                    lineWidth: increaseContrast ? 1.25 : 0.8
                                )
                            )

                        if item.fileSizeBytes > 0 {
                            Text(item.formattedFileSize)
                                .font(.system(size: 9, weight: .medium, design: .monospaced))
                                .fixedSize(horizontal: true, vertical: false)
                                .foregroundColor(DynamicIslandPalette.textSecondary)
                        }

                        if item.isTemporaryMaterializedFile {
                            Text("Snippet")
                                .font(.system(size: 8.5, weight: .semibold, design: .rounded))
                                .fixedSize(horizontal: true, vertical: false)
                                .foregroundColor(DynamicIslandPalette.textPrimary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(Color.omniAmber.opacity(0.20))
                                .clipShape(Capsule())
                                .overlay(
                                    Capsule().stroke(
                                        Color.omniAmber.opacity(increaseContrast ? 0.80 : 0.50),
                                        lineWidth: increaseContrast ? 1.25 : 0.8
                                    )
                                )
                        }

                        if !exists {
                            Text("Missing")
                                .font(.system(size: 8.5, weight: .bold, design: .rounded))
                                .fixedSize(horizontal: true, vertical: false)
                                .foregroundColor(DynamicIslandPalette.textPrimary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(Color.omniRed.opacity(0.20))
                                .clipShape(Capsule())
                                .overlay(
                                    Capsule().stroke(
                                        Color.omniRed.opacity(increaseContrast ? 0.80 : 0.50),
                                        lineWidth: increaseContrast ? 1.25 : 0.8
                                    )
                                )
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .overlay {
                if exists {
                    ShelfDragSourceRepresentable(
                        fileURLs: [item.fileURL],
                        helpText: "Drag \(item.displayName) out to Finder, Mail, Slack, or Xcode"
                    )
                    .accessibilityHidden(true)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(item.displayName), \(item.kindBadge)")
            .accessibilityValue(
                [
                    item.fileSizeBytes > 0 ? item.formattedFileSize : nil,
                    exists ? "Ready to drag out" : "Missing on disk"
                ]
                .compactMap { $0 }
                .joined(separator: ", ")
            )
            .accessibilityHint("Drag this item out onto another app such as Finder, Mail, or Slack")

            // Right Quick Action Buttons
            HStack(spacing: 5) {
                Button(action: onAskAI) {
                    HStack(spacing: 3) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundColor(Color.omniAccent)
                            .accessibilityHidden(true)
                        Text("Ask AI")
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                            .fixedSize(horizontal: true, vertical: false)
                            .foregroundColor(DynamicIslandPalette.textPrimary)
                    }
                    .padding(.horizontal, 7)
                    .frame(minHeight: 24)
                    .background(DynamicIslandPalette.controlFill)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(baseActionStroke, lineWidth: strokeWidth))
                    .contentShape(Capsule())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .disabled(!exists)
                .help("Ask OmniDesk Assistant about \(item.displayName)")
                .accessibilityLabel("Ask AI about \(item.displayName)")
                .accessibilityHint("Switches to Assistant and inspects this file")

                Button(action: onRevealInFinder) {
                    Image(systemName: "folder")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundColor(exists ? DynamicIslandPalette.textPrimary : DynamicIslandPalette.textMuted)
                        .frame(width: 24, height: 24)
                        .background(DynamicIslandPalette.controlFill)
                        .clipShape(Circle())
                        .overlay(Circle().stroke(baseActionStroke, lineWidth: strokeWidth))
                        .contentShape(Circle())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .disabled(!exists)
                .help("Reveal \(item.displayName) in Finder")
                .accessibilityLabel("Reveal \(item.displayName) in Finder")
                .accessibilityHint("Opens a Finder window selecting this file")

                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(Color.omniRed)
                        .frame(width: 24, height: 24)
                        .background(Color.omniRed.opacity(0.14))
                        .clipShape(Circle())
                        .overlay(
                            Circle().stroke(
                                Color.omniRed.opacity(increaseContrast ? 0.80 : 0.35),
                                lineWidth: strokeWidth
                            )
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .help("Remove \(item.displayName) from shelf")
                .accessibilityLabel("Remove \(item.displayName)")
                .accessibilityHint("Removes this item from the shelf without deleting original files")
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(
            reduceTransparency
                ? DynamicIslandPalette.opaqueSurface
                : (isHovered ? DynamicIslandPalette.controlFill : DynamicIslandPalette.inputFill)
        )
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .stroke(strokeColor, lineWidth: strokeWidth)
        )
        .onHover { hovering in
            if reduceMotion {
                isHovered = hovering
            } else {
                withAnimation(.easeInOut(duration: 0.12)) {
                    isHovered = hovering
                }
            }
        }
    }

    private var baseActionStroke: Color {
        increaseContrast ? DynamicIslandPalette.highContrastInputStroke : DynamicIslandPalette.inputStroke
    }
}
