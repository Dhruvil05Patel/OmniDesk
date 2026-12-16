//
//  ClipboardHistoryManager.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 16/12/26.
//

import Foundation
import AppKit
import Combine
import CryptoKit

/// Nonisolated timer lifecycle holder guaranteeing safe `deinit` cleanup under Swift 6 `@MainActor` isolation.
private nonisolated final class ClipboardTimerResourceBox: @unchecked Sendable {
    private let lock = NSLock()
    private var timer: Timer?

    var hasTimer: Bool {
        lock.lock()
        defer { lock.unlock() }
        return timer != nil
    }

    func setTimer(_ newTimer: Timer?) {
        lock.lock()
        let old = timer
        timer = newTimer
        lock.unlock()
        old?.invalidate()
    }

    deinit {
        lock.lock()
        let old = timer
        timer = nil
        lock.unlock()
        old?.invalidate()
    }
}

/// Thread-safe, `nonisolated` coordinator suppressing clipboard self-capture during F3 text injection and internal writes.
private nonisolated final class ClipboardPasteboardSuppressionBox: @unchecked Sendable {
    private let lock = NSLock()
    private var suppressionDepth: Int = 0
    private var sequence: UInt64 = 0
    private var suppressedUntil: CFAbsoluteTime = 0
    private var acknowledgedChangeCounts: [String: Int] = [:]

    func begin() {
        lock.lock()
        suppressionDepth += 1
        sequence &+= 1
        lock.unlock()
    }

    func end(graceInterval: TimeInterval) {
        lock.lock()
        if suppressionDepth > 0 {
            suppressionDepth -= 1
        }
        sequence &+= 1
        if suppressionDepth == 0 && graceInterval > 0 {
            suppressedUntil = CFAbsoluteTimeGetCurrent() + graceInterval
        }
        lock.unlock()
    }

    func acknowledgeWrite(pasteboardName: String, changeCount: Int) {
        lock.lock()
        acknowledgedChangeCounts[pasteboardName] = changeCount
        lock.unlock()
    }

    var isSuppressionActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        return suppressionDepth > 0 || CFAbsoluteTimeGetCurrent() < suppressedUntil
    }

    func evaluateSuppression(
        pasteboardName: String?,
        currentChangeCount: Int,
        lastConsumedSequence: UInt64
    ) -> (shouldSuppress: Bool, nextConsumedSequence: UInt64) {
        lock.lock()
        defer { lock.unlock() }

        if suppressionDepth > 0 {
            return (true, sequence)
        }
        if let pasteboardName {
            if let recorded = acknowledgedChangeCounts[pasteboardName],
               recorded == currentChangeCount {
                return (true, sequence)
            }
            // Real NSPasteboard observers rely strictly on active suppressionDepth,
            // acknowledged changeCounts, and TransientType markers — never a timed grace window.
            return (false, lastConsumedSequence)
        }
        if CFAbsoluteTimeGetCurrent() < suppressedUntil && lastConsumedSequence != sequence {
            return (true, sequence)
        }
        return (false, lastConsumedSequence)
    }
}

/// Thread-safe lock box guarding encrypted persistence against clobbering disk after a startup load failure.
private nonisolated final class ClipboardPersistenceLoadGuard: @unchecked Sendable {
    private let lock = NSLock()
    private var _didFail: Bool = false

    var didFail: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _didFail
        }
        set {
            lock.lock()
            _didFail = newValue
            lock.unlock()
        }
    }
}

/// Manages privacy-filtered, SHA-256 deduplicated, encrypted clipboard history with bounded LRU eviction.
@MainActor
public final class ClipboardHistoryManager: ObservableObject {

    public static let shared = ClipboardHistoryManager(isShared: true)

    public static let enableClipboardHistoryDefaultsKey = "omni_enable_clipboard_history"
    public static let persistEncryptedHistoryDefaultsKey = "omni_persist_clipboard_history"
    public static let clipboardMaxItemsDefaultsKey = "omni_clipboard_max_items"
    public static let excludedAppsDefaultsKey = "omni_clipboard_excluded_apps"
    public static let allowedMaxItemsOptions: [Int] = [25, 50, 100]

    private nonisolated static let suppressionBox = ClipboardPasteboardSuppressionBox()

    @Published public private(set) var entries: [ClipboardHistoryEntry] = []
    @Published public var isEnabled: Bool {
        didSet {
            if isSharedInstance {
                UserDefaults.standard.set(isEnabled, forKey: Self.enableClipboardHistoryDefaultsKey)
            }
            if isEnabled {
                lastChangeCount = pasteboardObserver.currentChangeCount
                if hasStarted {
                    installPollingTimerIfNeeded()
                }
            } else {
                stopPollingTimer()
            }
        }
    }
    @Published public var persistEncryptedHistory: Bool {
        didSet {
            if isSharedInstance {
                UserDefaults.standard.set(persistEncryptedHistory, forKey: Self.persistEncryptedHistoryDefaultsKey)
            }
            if persistEncryptedHistory {
                persistEntriesIfNeeded()
            } else if !didPersistenceLoadFail {
                wipePersistedStoreIfNeeded()
            }
        }
    }
    @Published public var maxItems: Int {
        didSet {
            let clamped = max(1, maxItems)
            if maxItems != clamped {
                maxItems = clamped
                return
            }
            if isSharedInstance {
                UserDefaults.standard.set(maxItems, forKey: Self.clipboardMaxItemsDefaultsKey)
            }
            if evictOverflowIfNeeded() {
                persistEntriesIfNeeded()
            }
        }
    }
    @Published public var excludedBundleIdentifiers: Set<String> {
        didSet {
            if isSharedInstance {
                let customOnly = Array(excludedBundleIdentifiers.subtracting(ClipboardPrivacyConstants.defaultExcludedBundleIdentifiers)).sorted()
                UserDefaults.standard.set(customOnly, forKey: Self.excludedAppsDefaultsKey)
            }
        }
    }
    @Published public private(set) var lastActionFeedback: String?
    @Published public private(set) var lastPersistenceError: String?
    @Published public private(set) var didPersistenceLoadFail: Bool = false
    @Published public private(set) var isTransformingEntryID: UUID?

    public var isPollingActive: Bool {
        timerBox.hasTimer
    }

    private let isSharedInstance: Bool
    private let pasteboardObserver: any PasteboardObserving
    private let persistenceStore: (any ClipboardPersistenceProviding)?
    private let textTransformer: any ClipboardTextTransforming
    private let pollInterval: TimeInterval
    private let pollTolerance: TimeInterval
    private let clock: @Sendable () -> Date
    private let timerBox = ClipboardTimerResourceBox()
    private let persistenceQueue = DispatchQueue(label: "com.omnidesk.clipboard.persistence", qos: .utility)
    private let persistenceLoadGuard = ClipboardPersistenceLoadGuard()

    private var hasStarted: Bool = false
    private var lastChangeCount: Int
    private var lastConsumedSuppressionSequence: UInt64 = 0
    private var localSuppressionDepth: Int = 0

    // MARK: - Initialization

    public convenience init(
        pasteboardObserver: any PasteboardObserving = SystemPasteboardObserver(),
        persistenceStore: (any ClipboardPersistenceProviding)? = nil,
        textTransformer: (any ClipboardTextTransforming)? = nil,
        isEnabled: Bool = true,
        persistEncryptedHistory: Bool = false,
        maxItems: Int = 50,
        excludedBundleIdentifiers: Set<String> = ClipboardPrivacyConstants.defaultExcludedBundleIdentifiers,
        pollInterval: TimeInterval = 0.75,
        pollTolerance: TimeInterval = 0.25,
        startPolling: Bool = false,
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.init(
            isShared: false,
            pasteboardObserver: pasteboardObserver,
            persistenceStore: persistenceStore,
            textTransformer: textTransformer ?? SystemClipboardTextTransformer(),
            isEnabled: isEnabled,
            persistEncryptedHistory: persistEncryptedHistory,
            maxItems: maxItems,
            excludedBundleIdentifiers: excludedBundleIdentifiers,
            pollInterval: pollInterval,
            pollTolerance: pollTolerance,
            startPolling: startPolling,
            clock: clock
        )
    }

    private convenience init(isShared: Bool) {
        let defaults = UserDefaults.standard
        let resolvedEnabled: Bool = defaults.object(forKey: Self.enableClipboardHistoryDefaultsKey) == nil
            ? true
            : defaults.bool(forKey: Self.enableClipboardHistoryDefaultsKey)
        let resolvedPersist: Bool = defaults.object(forKey: Self.persistEncryptedHistoryDefaultsKey) == nil
            ? true
            : defaults.bool(forKey: Self.persistEncryptedHistoryDefaultsKey)
        let storedMax = defaults.object(forKey: Self.clipboardMaxItemsDefaultsKey) as? Int
        let resolvedMax = max(1, storedMax ?? 50)
        let customExcluded = defaults.stringArray(forKey: Self.excludedAppsDefaultsKey) ?? []
        let resolvedExcluded = ClipboardPrivacyConstants.defaultExcludedBundleIdentifiers.union(customExcluded)

        self.init(
            isShared: isShared,
            pasteboardObserver: SystemPasteboardObserver(),
            persistenceStore: ClipboardEncryptionStore(),
            textTransformer: SystemClipboardTextTransformer(),
            isEnabled: resolvedEnabled,
            persistEncryptedHistory: resolvedPersist,
            maxItems: resolvedMax,
            excludedBundleIdentifiers: resolvedExcluded,
            pollInterval: 0.75,
            pollTolerance: 0.25,
            startPolling: false,
            clock: { Date() }
        )
    }

    private init(
        isShared: Bool,
        pasteboardObserver: any PasteboardObserving,
        persistenceStore: (any ClipboardPersistenceProviding)?,
        textTransformer: any ClipboardTextTransforming,
        isEnabled: Bool,
        persistEncryptedHistory: Bool,
        maxItems: Int,
        excludedBundleIdentifiers: Set<String>,
        pollInterval: TimeInterval,
        pollTolerance: TimeInterval,
        startPolling: Bool,
        clock: @escaping @Sendable () -> Date
    ) {
        self.isSharedInstance = isShared
        self.pasteboardObserver = pasteboardObserver
        self.persistenceStore = persistenceStore
        self.textTransformer = textTransformer
        self.isEnabled = isEnabled
        self.persistEncryptedHistory = persistEncryptedHistory
        self.maxItems = max(1, maxItems)
        self.excludedBundleIdentifiers = excludedBundleIdentifiers
        self.pollInterval = max(0.1, pollInterval)
        self.pollTolerance = max(0, pollTolerance)
        self.clock = clock
        self.lastChangeCount = pasteboardObserver.currentChangeCount

        if startPolling {
            start()
        }
    }

    // MARK: - Internal Pasteboard Suppression API (F3 / Programmatic Writes)

    public nonisolated static func beginInternalPasteboardSuppression() {
        suppressionBox.begin()
    }

    public nonisolated static func endInternalPasteboardSuppression(graceInterval: TimeInterval = 0) {
        suppressionBox.end(graceInterval: graceInterval)
    }

    public nonisolated static func runWithInternalPasteboardSuppression<T>(
        graceInterval: TimeInterval = 0,
        _ body: () throws -> T
    ) rethrows -> T {
        beginInternalPasteboardSuppression()
        defer { endInternalPasteboardSuppression(graceInterval: graceInterval) }
        return try body()
    }

    public nonisolated static func acknowledgeInternalPasteboardWrite(on pasteboard: NSPasteboard) {
        suppressionBox.acknowledgeWrite(
            pasteboardName: pasteboard.name.rawValue,
            changeCount: pasteboard.changeCount
        )
    }

    public nonisolated static var isInternalPasteboardSuppressionActive: Bool {
        suppressionBox.isSuppressionActive
    }

    // MARK: - Lifecycle

    public func start() {
        hasStarted = true
        lastChangeCount = pasteboardObserver.currentChangeCount
        if persistEncryptedHistory {
            if isSharedInstance {
                loadPersistedEntriesAsynchronously()
            } else {
                loadPersistedEntriesSynchronously()
            }
        }
        if isEnabled {
            installPollingTimerIfNeeded()
        }
    }

    public func stop() {
        hasStarted = false
        stopPollingTimer()
        if isSharedInstance {
            persistenceQueue.sync {}
        }
    }

    public func syncBaselineChangeCount() {
        lastChangeCount = pasteboardObserver.currentChangeCount
    }

    // MARK: - Privacy Filtering

    /// Enforces `nspasteboard.org` marker types and excluded password manager bundle identifiers.
    public nonisolated static func shouldIgnoreCandidate(
        _ candidate: PasteboardCandidate,
        excludedBundleIDs: Set<String> = ClipboardPrivacyConstants.defaultExcludedBundleIdentifiers
    ) -> Bool {
        if !candidate.typeIdentifiers.isDisjoint(with: ClipboardPrivacyConstants.excludedMarkerIdentifiers) {
            return true
        }
        if let bundleID = candidate.sourceBundleIdentifier?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
           !bundleID.isEmpty {
            let normalizedExcluded = Set(excludedBundleIDs.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
            if normalizedExcluded.contains(bundleID) {
                return true
            }
        }
        return false
    }

    // MARK: - Polling & Capture

    /// Performs one deterministic poll cycle against `pasteboardObserver`.
    @discardableResult
    public func pollPasteboardOnce() -> ClipboardHistoryEntry? {
        guard isEnabled else { return nil }

        let currentCount = pasteboardObserver.currentChangeCount
        guard currentCount != lastChangeCount else {
            return nil
        }

        let pbName = (pasteboardObserver as? SystemPasteboardObserver)?.pasteboardNameRawValue
        let suppression = Self.suppressionBox.evaluateSuppression(
            pasteboardName: pbName,
            currentChangeCount: currentCount,
            lastConsumedSequence: lastConsumedSuppressionSequence
        )
        if localSuppressionDepth > 0 || suppression.shouldSuppress {
            lastConsumedSuppressionSequence = suppression.nextConsumedSequence
            lastChangeCount = currentCount
            return nil
        }

        lastChangeCount = currentCount
        guard let candidate = pasteboardObserver.readCandidateSnapshot() else {
            return nil
        }
        return recordCandidate(candidate)
    }

    /// Validates, deduplicates, and records a `PasteboardCandidate` into bounded history.
    @discardableResult
    public func recordCandidate(_ candidate: PasteboardCandidate) -> ClipboardHistoryEntry? {
        guard !Self.shouldIgnoreCandidate(candidate, excludedBundleIDs: excludedBundleIdentifiers) else {
            return nil
        }
        guard let built = Self.buildContentMetadata(from: candidate) else {
            return nil
        }

        let now = clock()
        if let existingIndex = entries.firstIndex(where: { $0.contentHash == built.contentHash }) {
            var updated = entries.remove(at: existingIndex)
            updated.lastCopiedAt = now
            updated.copyCount += 1
            entries.insert(updated, at: 0)
            _ = evictOverflowIfNeeded()
            persistEntriesIfNeeded()
            return updated
        }

        let entry = ClipboardHistoryEntry(
            kind: candidate.kind,
            contentHash: built.contentHash,
            previewText: built.previewText,
            plainText: built.plainText,
            urlString: built.urlString,
            filePaths: built.filePaths,
            imagePNGData: built.imagePNGData,
            sourceAppName: candidate.sourceAppName,
            sourceBundleIdentifier: candidate.sourceBundleIdentifier,
            createdAt: now,
            lastCopiedAt: now,
            copyCount: 1,
            isPinned: false
        )
        entries.insert(entry, at: 0)
        _ = evictOverflowIfNeeded()
        persistEntriesIfNeeded()
        return entry
    }

    // MARK: - Query & Lookup

    public func search(
        query: String = "",
        kind: ClipboardContentKind? = nil,
        pinnedOnly: Bool = false,
        limit: Int? = nil
    ) -> [ClipboardHistoryEntry] {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)

        let filtered = entries.filter { entry in
            if pinnedOnly && !entry.isPinned {
                return false
            }
            if let kind, entry.kind != kind {
                return false
            }
            if !trimmedQuery.isEmpty {
                return entry.searchableText.localizedCaseInsensitiveContains(trimmedQuery)
            }
            return true
        }

        if let limit, limit > 0 {
            return Array(filtered.prefix(limit))
        }
        return filtered
    }

    public func resolveEntry(id: UUID? = nil, index: Int? = nil) -> ClipboardHistoryEntry? {
        if let id {
            return entries.first(where: { $0.id == id })
        }
        let targetIndex = index ?? 0
        guard targetIndex >= 0, targetIndex < entries.count else {
            return nil
        }
        return entries[targetIndex]
    }

    // MARK: - User & Connector Mutations

    @discardableResult
    public func copyToPasteboard(id: UUID) -> Bool {
        guard let entry = entries.first(where: { $0.id == id }) else {
            return false
        }
        return copyEntryToPasteboard(entry)
    }

    @discardableResult
    public func copyEntryToPasteboard(_ entry: ClipboardHistoryEntry) -> Bool {
        let wrote = runWithLocalSuppression {
            pasteboardObserver.writeEntryToPasteboard(entry, markTransient: false)
        }
        if wrote {
            showFeedback("Copied to clipboard")
        }
        return wrote
    }

    public func pasteEntryToActiveApp(
        id: UUID,
        textInjector: any TextInjectionProviding = SystemTextInjector(),
        targetPID: pid_t? = nil,
        appName: String? = nil
    ) async throws -> TextInjectionResult {
        guard let entry = entries.first(where: { $0.id == id }) else {
            throw ConnectorError.targetNotFound(identifier: "Clipboard entry '\(id.uuidString)' not found.")
        }

        var resolvedPID = targetPID
        var resolvedAppName = appName?.trimmingCharacters(in: .whitespacesAndNewlines)
        if resolvedPID == nil, let requestedApp = resolvedAppName, !requestedApp.isEmpty {
            let ownBundle = Bundle.main.bundleIdentifier
            if let match = NSWorkspace.shared.runningApplications.first(where: {
                $0.activationPolicy != .prohibited
                    && $0.bundleIdentifier != ownBundle
                    && ($0.localizedName?.localizedCaseInsensitiveCompare(requestedApp) == .orderedSame
                        || $0.bundleIdentifier?.localizedCaseInsensitiveCompare(requestedApp) == .orderedSame
                        || $0.localizedName?.localizedCaseInsensitiveContains(requestedApp) == true)
            }) {
                resolvedPID = match.processIdentifier
                resolvedAppName = match.localizedName ?? requestedApp
            }
        } else if resolvedPID == nil && (resolvedAppName == nil || resolvedAppName?.isEmpty == true) {
            if let tracked = ActiveAppTracker.shared.lastExternalApp {
                resolvedPID = tracked.pid
                resolvedAppName = tracked.appName
            } else if let visible = ActiveAppTracker.topVisibleExternalWindowSnapshot() {
                resolvedPID = visible.pid
                resolvedAppName = visible.appName
            }
        }

        if entry.kind == .image {
            guard let pngData = entry.imagePNGData, !pngData.isEmpty else {
                throw ConnectorError.invalidArguments(details: "Clipboard image entry has no image payload.")
            }
            if let richInjector = textInjector as? any RichPasteboardInjecting,
               let targetPid = resolvedPID, targetPid > 0,
               richInjector.hasInjectionPermission() {
                let result = try await richInjector.insertImagePNGData(
                    pngData,
                    intoTargetPID: targetPid,
                    appName: resolvedAppName
                )
                lastChangeCount = pasteboardObserver.currentChangeCount
                showFeedback("Pasted image to \(result.targetAppName ?? "Active App")")
                return result
            }
            _ = copyEntryToPasteboard(entry)
            showFeedback("Copied image to clipboard (press ⌘V to paste)")
            return TextInjectionResult(
                insertedCharCount: 0,
                methodUsed: .pasteboardCmdV,
                targetAppName: resolvedAppName,
                didRestorePasteboard: false
            )
        }

        guard let text = entry.primaryTextPayload, !text.isEmpty else {
            throw ConnectorError.invalidArguments(details: "Selected clipboard entry has no text or image payload to paste.")
        }

        let result = try await textInjector.insertText(text, intoTargetPID: resolvedPID, appName: resolvedAppName)
        lastChangeCount = pasteboardObserver.currentChangeCount
        showFeedback("Pasted to \(result.targetAppName ?? "Active App")")
        return result
    }

    @discardableResult
    public func togglePin(id: UUID) -> ClipboardHistoryEntry? {
        guard let index = entries.firstIndex(where: { $0.id == id }) else {
            return nil
        }
        entries[index].isPinned.toggle()
        let updated = entries[index]
        persistEntriesIfNeeded()
        showFeedback(updated.isPinned ? "Pinned item" : "Unpinned item")
        return updated
    }

    @discardableResult
    public func setPinned(_ pinned: Bool, id: UUID) -> ClipboardHistoryEntry? {
        guard let index = entries.firstIndex(where: { $0.id == id }) else {
            return nil
        }
        entries[index].isPinned = pinned
        let updated = entries[index]
        persistEntriesIfNeeded()
        showFeedback(pinned ? "Pinned item" : "Unpinned item")
        return updated
    }

    @discardableResult
    public func delete(id: UUID) -> Bool {
        guard let index = entries.firstIndex(where: { $0.id == id }) else {
            return false
        }
        entries.remove(at: index)
        persistEntriesIfNeeded()
        showFeedback("Deleted item")
        return true
    }

    public func clearAll(includePinned: Bool = false) {
        if includePinned {
            entries.removeAll()
            didPersistenceLoadFail = false
            persistenceLoadGuard.didFail = false
            lastPersistenceError = nil
            wipePersistedStoreIfNeeded()
        } else {
            entries.removeAll { !$0.isPinned }
            if entries.isEmpty && !didPersistenceLoadFail {
                wipePersistedStoreIfNeeded()
            } else {
                persistEntriesIfNeeded()
            }
        }
        showFeedback(includePinned ? "Cleared clipboard history" : "Cleared unpinned history")
    }

    /// Explicitly deletes the encrypted store file and clears any startup decryption failure lock.
    public func wipePersistedStoreAndResetFailure() {
        didPersistenceLoadFail = false
        persistenceLoadGuard.didFail = false
        lastPersistenceError = nil
        wipePersistedStoreIfNeeded()
    }

    @discardableResult
    public func transformAndCopy(
        id: UUID,
        preset: ClipboardTransformPreset? = nil,
        customInstruction: String? = nil
    ) async throws -> String {
        guard let entry = entries.first(where: { $0.id == id }) else {
            throw ConnectorError.targetNotFound(identifier: "Clipboard entry '\(id.uuidString)' not found.")
        }
        guard let sourceText = entry.primaryTextPayload, !sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ConnectorError.invalidArguments(details: "Selected clipboard entry does not contain text to transform.")
        }

        isTransformingEntryID = id
        defer {
            if isTransformingEntryID == id {
                isTransformingEntryID = nil
            }
        }

        let transformed = try await textTransformer.transformText(
            sourceText,
            preset: preset,
            customInstruction: customInstruction
        )

        let wrote = runWithLocalSuppression {
            pasteboardObserver.writeTextToPasteboard(transformed, markTransient: false)
        }
        if wrote {
            showFeedback("Transformed & copied")
        }
        return transformed
    }

    // MARK: - Persistence Helpers

    @discardableResult
    public func loadPersistedEntriesSynchronously() -> [ClipboardHistoryEntry] {
        guard let persistenceStore else { return [] }
        do {
            let loaded = try persistenceStore.loadEntries()
            persistenceLoadGuard.didFail = false
            didPersistenceLoadFail = false
            applyLoadedEntries(loaded)
            lastPersistenceError = nil
            return entries
        } catch {
            persistenceLoadGuard.didFail = true
            didPersistenceLoadFail = true
            lastPersistenceError = error.localizedDescription
            print("⚠️ [ClipboardHistoryManager] Failed to load encrypted clipboard history: \(error.localizedDescription)")
            return entries
        }
    }

    private func loadPersistedEntriesAsynchronously() {
        guard let persistenceStore else { return }
        let loadGuard = persistenceLoadGuard
        persistenceQueue.async { [weak self] in
            do {
                let loaded = try persistenceStore.loadEntries()
                loadGuard.didFail = false
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.didPersistenceLoadFail = false
                    self.applyLoadedEntries(loaded)
                    self.lastPersistenceError = nil
                }
            } catch {
                loadGuard.didFail = true
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.didPersistenceLoadFail = true
                    self.lastPersistenceError = error.localizedDescription
                    print("⚠️ [ClipboardHistoryManager] Failed to load encrypted clipboard history: \(error.localizedDescription)")
                }
            }
        }
    }

    private func applyLoadedEntries(_ loaded: [ClipboardHistoryEntry]) {
        guard !loaded.isEmpty else { return }
        var seenHashes = Set(entries.map(\.contentHash))
        for item in loaded where !seenHashes.contains(item.contentHash) {
            entries.append(item)
            seenHashes.insert(item.contentHash)
        }
        entries.sort { $0.lastCopiedAt > $1.lastCopiedAt }
        _ = evictOverflowIfNeeded()
    }

    private func persistEntriesIfNeeded() {
        guard persistEncryptedHistory, !didPersistenceLoadFail, !persistenceLoadGuard.didFail, let persistenceStore else {
            return
        }
        let snapshot = entries
        let loadGuard = persistenceLoadGuard
        if isSharedInstance {
            persistenceQueue.async { [weak self] in
                guard !loadGuard.didFail else { return }
                do {
                    try persistenceStore.saveEntries(snapshot)
                    DispatchQueue.main.async {
                        self?.lastPersistenceError = nil
                    }
                } catch {
                    DispatchQueue.main.async {
                        self?.lastPersistenceError = error.localizedDescription
                        print("⚠️ [ClipboardHistoryManager] Failed to persist encrypted clipboard history: \(error.localizedDescription)")
                    }
                }
            }
        } else {
            do {
                try persistenceStore.saveEntries(snapshot)
                lastPersistenceError = nil
            } catch {
                lastPersistenceError = error.localizedDescription
            }
        }
    }

    private func wipePersistedStoreIfNeeded() {
        guard let persistenceStore else { return }
        let loadGuard = persistenceLoadGuard
        if isSharedInstance {
            persistenceQueue.async { [weak self] in
                do {
                    try persistenceStore.wipePersistedEntries()
                    loadGuard.didFail = false
                    DispatchQueue.main.async {
                        self?.didPersistenceLoadFail = false
                        self?.lastPersistenceError = nil
                    }
                } catch {
                    DispatchQueue.main.async {
                        self?.lastPersistenceError = error.localizedDescription
                    }
                }
            }
        } else {
            do {
                try persistenceStore.wipePersistedEntries()
                loadGuard.didFail = false
                didPersistenceLoadFail = false
                lastPersistenceError = nil
            } catch {
                lastPersistenceError = error.localizedDescription
            }
        }
    }

    // MARK: - Private Polling, Deduplication & Eviction

    private func installPollingTimerIfNeeded() {
        guard !timerBox.hasTimer else { return }
        let timer = Timer(timeInterval: pollInterval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                _ = self?.pollPasteboardOnce()
            }
        }
        timer.tolerance = pollTolerance
        RunLoop.main.add(timer, forMode: .common)
        timerBox.setTimer(timer)
    }

    private func stopPollingTimer() {
        timerBox.setTimer(nil)
    }

    private func runWithLocalSuppression<T>(_ body: () -> T) -> T {
        localSuppressionDepth += 1
        Self.beginInternalPasteboardSuppression()
        let result = body()
        lastChangeCount = pasteboardObserver.currentChangeCount
        if let sysObserver = pasteboardObserver as? SystemPasteboardObserver {
            Self.suppressionBox.acknowledgeWrite(
                pasteboardName: sysObserver.pasteboardNameRawValue,
                changeCount: lastChangeCount
            )
        }
        Self.endInternalPasteboardSuppression(graceInterval: 0)
        localSuppressionDepth = max(0, localSuppressionDepth - 1)
        return result
    }

    @discardableResult
    private func evictOverflowIfNeeded() -> Bool {
        var didEvict = false
        while entries.count > maxItems,
              let oldestUnpinnedIndex = entries.lastIndex(where: { !$0.isPinned }) {
            entries.remove(at: oldestUnpinnedIndex)
            didEvict = true
        }
        return didEvict
    }

    private func showFeedback(_ message: String) {
        lastActionFeedback = message
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard let self, self.lastActionFeedback == message else { return }
            self.lastActionFeedback = nil
        }
    }

    private nonisolated static func buildContentMetadata(
        from candidate: PasteboardCandidate
    ) -> (
        contentHash: String,
        previewText: String,
        plainText: String?,
        urlString: String?,
        filePaths: [String],
        imagePNGData: Data?
    )? {
        switch candidate.kind {
        case .text:
            guard let raw = candidate.plainText,
                  !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return nil
            }
            let bounded = SystemPasteboardObserver.boundedUTF8String(raw, maxBytes: ClipboardPrivacyConstants.maxTextBytes)
            let hash = sha256Hex(Data(("text:" + bounded).utf8))
            let preview = singleLinePreview(from: bounded)
            return (hash, preview, bounded, nil, [], nil)

        case .url:
            guard let rawURL = (candidate.urlString ?? candidate.plainText)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawURL.isEmpty else {
                return nil
            }
            let bounded = SystemPasteboardObserver.boundedUTF8String(rawURL, maxBytes: ClipboardPrivacyConstants.maxTextBytes)
            let hash = sha256Hex(Data(("url:" + bounded).utf8))
            let preview = singleLinePreview(from: bounded)
            return (hash, preview, bounded, bounded, [], nil)

        case .file:
            let cleanPaths = candidate.filePaths
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            guard !cleanPaths.isEmpty else {
                return nil
            }
            let joined = cleanPaths.joined(separator: "\n")
            let hash = sha256Hex(Data(("file:" + joined).utf8))
            let preview: String
            if cleanPaths.count == 1 {
                preview = URL(fileURLWithPath: cleanPaths[0]).lastPathComponent
            } else {
                let first = URL(fileURLWithPath: cleanPaths[0]).lastPathComponent
                preview = "\(cleanPaths.count) files (\(first), ...)"
            }
            return (hash, preview, joined, nil, cleanPaths, nil)

        case .image:
            guard let imageData = candidate.imagePNGData, !imageData.isEmpty else {
                return nil
            }
            var hashInput = Data("image:".utf8)
            hashInput.append(imageData)
            let hash = sha256Hex(hashInput)
            let sizeText = ByteCountFormatter.string(fromByteCount: Int64(imageData.count), countStyle: .file)
            let preview = "Image (\(sizeText))"
            return (hash, preview, nil, nil, [], imageData)
        }
    }

    private nonisolated static func singleLinePreview(from text: String, maxChars: Int = 180) -> String {
        let collapsed = text
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard collapsed.count > maxChars else {
            return collapsed
        }
        return String(collapsed.prefix(max(0, maxChars - 3))) + "..."
    }

    public nonisolated static func sha256Hex(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02hhx", $0) }.joined()
    }
}
