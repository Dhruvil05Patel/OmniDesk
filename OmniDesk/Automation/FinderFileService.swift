//
//  FinderFileService.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 17/12/26.
//

import Foundation
import AppKit
import Darwin
import UniformTypeIdentifiers

/// Symlink-jailed macOS Finder & File automation service supporting Spotlight `mdfind`,
/// bounded `FileManager` inspection, dry-run organization previews, collision-safe mutations,
/// and strictly reversible Finder Trash deletion.
public nonisolated final class FinderFileService: FinderFileAutomating, Sendable {

    public static let customFolderBookmarksDefaultsKey = "omni_finder_custom_folder_bookmarks"
    public static let defaultMdfindExecutablePath = "/usr/bin/mdfind"
    public static let maxScannedItemsLimit = 2000
    public static let maxReturnedItemsLimit = 40
    public static let maxBatchMutationLimit = 50

    private let rootURLsProvider: @Sendable () -> [URL]
    private let includeHiddenProvider: @Sendable () -> Bool
    private let commandRunner: any TimeoutCommandRunning
    private let trashHandler: @Sendable (URL) throws -> URL?
    private let revealHandler: @Sendable ([URL]) -> Void
    private let mdfindExecutablePath: String
    private let maxScannedItems: Int
    private let maxReturnedItems: Int
    private let maxBatchMutations: Int

    public init(
        rootURLsProvider: @escaping @Sendable () -> [URL] = { FinderFileService.defaultAndCustomRootURLs() },
        includeHiddenProvider: @escaping @Sendable () -> Bool = { false },
        commandRunner: any TimeoutCommandRunning = SystemTimeoutCommandRunner(),
        trashHandler: @escaping @Sendable (URL) throws -> URL? = FinderFileService.defaultTrashItemHandler,
        revealHandler: @escaping @Sendable ([URL]) -> Void = FinderFileService.defaultRevealInFinderHandler,
        mdfindExecutablePath: String = FinderFileService.defaultMdfindExecutablePath,
        maxScannedItems: Int = FinderFileService.maxScannedItemsLimit,
        maxReturnedItems: Int = FinderFileService.maxReturnedItemsLimit,
        maxBatchMutations: Int = FinderFileService.maxBatchMutationLimit
    ) {
        self.rootURLsProvider = rootURLsProvider
        self.includeHiddenProvider = includeHiddenProvider
        self.commandRunner = commandRunner
        self.trashHandler = trashHandler
        self.revealHandler = revealHandler
        self.mdfindExecutablePath = mdfindExecutablePath
        self.maxScannedItems = max(1, maxScannedItems)
        self.maxReturnedItems = max(1, min(maxReturnedItems, Self.maxReturnedItemsLimit))
        self.maxBatchMutations = max(1, min(maxBatchMutations, Self.maxBatchMutationLimit))
    }

    // MARK: - Default System Handlers & Security-Scoped Bookmarks

    public static func defaultTrashItemHandler(_ url: URL) throws -> URL? {
        var resultingURL: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resultingURL)
        return resultingURL as URL?
    }

    public static func defaultRevealInFinderHandler(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                NSWorkspace.shared.activateFileViewerSelecting(urls)
            }
        } else {
            DispatchQueue.main.sync {
                MainActor.assumeIsolated {
                    NSWorkspace.shared.activateFileViewerSelecting(urls)
                }
            }
        }
    }

    public static func defaultSystemRootURLs() -> [URL] {
        let fm = FileManager.default
        let candidates: [URL?] = [
            fm.urls(for: .downloadsDirectory, in: .userDomainMask).first,
            fm.urls(for: .desktopDirectory, in: .userDomainMask).first,
            fm.urls(for: .documentDirectory, in: .userDomainMask).first
        ]
        return deduplicateCanonicalURLs(candidates.compactMap { $0 })
    }

    public static func defaultAndCustomRootURLs(userDefaults: UserDefaults = .standard) -> [URL] {
        let defaults = defaultSystemRootURLs()
        let custom = resolveStoredCustomFolderURLs(userDefaults: userDefaults)
        return deduplicateCanonicalURLs(defaults + custom)
    }

    public static func resolveStoredCustomFolderURLs(userDefaults: UserDefaults = .standard) -> [URL] {
        SecurityScopedBookmarkTracker.shared.resolveStoredURLs(userDefaults: userDefaults)
    }

    @discardableResult
    public static func saveCustomFolderBookmark(
        for url: URL,
        userDefaults: UserDefaults = .standard
    ) throws -> [String] {
        let canonical = try canonicalizeURL(url)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: canonical.path, isDirectory: &isDir), isDir.boolValue else {
            throw ConnectorError.invalidArguments(details: "'\(url.path)' is not an existing directory.")
        }
        guard !isForbiddenSystemPath(canonical) && !isAppBundle(canonical) && !isInsideAppBundle(canonical) else {
            throw ConnectorError.permissionDenied(
                reason: "Refusing to add protected system or application path '\(canonical.path)' to Finder automation roots."
            )
        }

        var existing = resolveStoredCustomFolderURLs(userDefaults: userDefaults)
        if !existing.contains(where: { isSamePath($0, canonical) }) {
            existing.append(canonical)
        }

        let bookmarks = try existing.map { try createBookmarkData(for: $0) }
        userDefaults.set(bookmarks, forKey: customFolderBookmarksDefaultsKey)
        return resolveStoredCustomFolderURLs(userDefaults: userDefaults).map(\.path)
    }

    @discardableResult
    public static func removeCustomFolderBookmark(
        matchingPath path: String,
        userDefaults: UserDefaults = .standard
    ) -> [String] {
        let rawURL = URL(fileURLWithPath: path)
        let targetCanonical = (try? canonicalizeURL(rawURL)) ?? rawURL.standardized
        let existing = resolveStoredCustomFolderURLs(userDefaults: userDefaults)
        let remaining = existing.filter { !isSamePath($0, targetCanonical) && !isSamePath($0, rawURL) }

        let bookmarks = remaining.compactMap { try? createBookmarkData(for: $0) }
        userDefaults.set(bookmarks, forKey: customFolderBookmarksDefaultsKey)
        return resolveStoredCustomFolderURLs(userDefaults: userDefaults).map(\.path)
    }

    public static func listCustomFolderPaths(userDefaults: UserDefaults = .standard) -> [String] {
        resolveStoredCustomFolderURLs(userDefaults: userDefaults).map(\.path)
    }

    fileprivate static func createBookmarkData(for url: URL) throws -> Data {
        do {
            return try url.bookmarkData(
                options: .withSecurityScope,
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
        } catch {
            return try url.bookmarkData(
                options: [],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
        }
    }

    // MARK: - Root Jail & Path Validation

    public func allowedRootURLs() -> [URL] {
        Self.deduplicateCanonicalURLs(rootURLsProvider())
    }

    public func resolveValidatedURL(_ rawPath: String) throws -> URL {
        let canonicalRoots = allowedRootURLs()
        return try resolveValidatedURL(rawPath, canonicalRoots: canonicalRoots)
    }

    private func resolveValidatedURL(_ rawPath: String, canonicalRoots: [URL]) throws -> URL {
        guard !canonicalRoots.isEmpty else {
            throw ConnectorError.permissionDenied(
                reason: "No allowlisted Finder folders are configured. Check Settings → Shortcuts & File Automation."
            )
        }

        let candidateURL = try expandCandidateURL(rawPath, canonicalRoots: canonicalRoots)
        let canonicalTarget = try Self.canonicalizeURL(candidateURL)

        guard !Self.isForbiddenSystemPath(canonicalTarget) else {
            throw ConnectorError.permissionDenied(
                reason: "Access to protected system or credential path '\(canonicalTarget.path)' is forbidden."
            )
        }

        guard Self.isContained(canonicalTarget, withinAnyOf: canonicalRoots) else {
            throw ConnectorError.permissionDenied(
                reason: "Path '\(rawPath)' is outside allowlisted Finder folders (\(canonicalRoots.map(\.lastPathComponent).joined(separator: ", ")))."
            )
        }

        return canonicalTarget
    }

    private func expandCandidateURL(_ rawPath: String, canonicalRoots: [URL]) throws -> URL {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("\0") else {
            throw ConnectorError.invalidArguments(details: "File or directory path cannot be empty.")
        }

        if let aliasResolution = try resolveAliasPathIfMatched(trimmed, canonicalRoots: canonicalRoots) {
            return aliasResolution
        }

        let expanded = (trimmed as NSString).expandingTildeInPath
        guard expanded.hasPrefix("/") else {
            throw ConnectorError.invalidArguments(
                details: "Path '\(rawPath)' must be an absolute path, '~/...' path, or folder alias ('downloads', 'desktop', 'documents')."
            )
        }
        return URL(fileURLWithPath: expanded)
    }

    private func resolveAliasPathIfMatched(
        _ trimmed: String,
        canonicalRoots: [URL]
    ) throws -> URL? {
        let lower = trimmed.lowercased()
        let aliasPrefixes: [(alias: String, searchPathDir: FileManager.SearchPathDirectory)] = [
            ("downloads", .downloadsDirectory),
            ("desktop", .desktopDirectory),
            ("documents", .documentDirectory)
        ]

        for entry in aliasPrefixes {
            let matchedSubpath: String?
            if lower == entry.alias || lower == "~/\(entry.alias)" {
                matchedSubpath = ""
            } else if lower.hasPrefix("\(entry.alias)/") {
                matchedSubpath = String(trimmed.dropFirst(entry.alias.count + 1))
            } else if lower.hasPrefix("~/\(entry.alias)/") {
                matchedSubpath = String(trimmed.dropFirst(entry.alias.count + 3))
            } else {
                matchedSubpath = nil
            }

            guard let subpath = matchedSubpath else { continue }

            let systemDirCanonical = FileManager.default.urls(for: entry.searchPathDir, in: .userDomainMask)
                .first
                .flatMap { try? Self.canonicalizeURL($0) }

            let matchedRoot = canonicalRoots.first(where: { root in
                if let sys = systemDirCanonical, Self.isSamePath(root, sys) {
                    return true
                }
                return root.lastPathComponent.lowercased() == entry.alias
            })

            guard let root = matchedRoot else {
                throw ConnectorError.permissionDenied(
                    reason: "Alias '\(entry.alias)' is not in the active allowlisted Finder roots."
                )
            }

            return subpath.isEmpty ? root : root.appendingPathComponent(subpath)
        }

        return nil
    }

    private func resolveTargetDirectoryURL(_ rawDirectory: String?, canonicalRoots: [URL]) throws -> URL {
        if let rawDirectory, !rawDirectory.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let resolved = try resolveValidatedURL(rawDirectory, canonicalRoots: canonicalRoots)
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: resolved.path, isDirectory: &isDir) else {
                throw ConnectorError.targetNotFound(identifier: "Directory not found at '\(rawDirectory)'.")
            }
            guard isDir.boolValue else {
                throw ConnectorError.invalidArguments(details: "Path '\(rawDirectory)' is a file, not a directory.")
            }
            return resolved
        }

        for root in canonicalRoots {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue {
                return root
            }
        }
        guard let first = canonicalRoots.first else {
            throw ConnectorError.permissionDenied(reason: "No allowlisted Finder directories are available.")
        }
        throw ConnectorError.targetNotFound(identifier: "Default Finder directory not found at '\(first.path)'.")
    }

    // MARK: - Search & Inspect

    public func searchAndInspect(request: FinderInspectRequest) throws -> FinderInspectResult {
        let canonicalRoots = allowedRootURLs()
        let targetDir = try resolveTargetDirectoryURL(request.directory, canonicalRoots: canonicalRoots)
        let effectiveIncludeHidden = request.includeHidden || includeHiddenProvider()
        let effectiveLimit = min(max(1, request.limit), maxReturnedItems)

        switch request.mode {
        case .search:
            return try performSearch(
                in: targetDir,
                canonicalRoots: canonicalRoots,
                request: request,
                includeHidden: effectiveIncludeHidden,
                limit: effectiveLimit
            )

        case .listDirectory:
            return try performListDirectory(
                in: targetDir,
                canonicalRoots: canonicalRoots,
                request: request,
                includeHidden: effectiveIncludeHidden,
                limit: effectiveLimit
            )

        case .largestFiles:
            return try performLargestFiles(
                in: targetDir,
                canonicalRoots: canonicalRoots,
                request: request,
                includeHidden: effectiveIncludeHidden,
                limit: effectiveLimit
            )

        case .staleFiles:
            return try performStaleFiles(
                in: targetDir,
                canonicalRoots: canonicalRoots,
                request: request,
                includeHidden: effectiveIncludeHidden,
                limit: effectiveLimit
            )

        case .diskUsage:
            return try performDiskUsage(
                in: targetDir,
                canonicalRoots: canonicalRoots,
                includeHidden: effectiveIncludeHidden,
                topItemsLimit: min(effectiveLimit, 10)
            )

        case .previewOrganize:
            let strategy = request.strategy ?? .byType
            let cappedLimit = min(max(1, request.limit), maxBatchMutations)
            let planned = try previewOrganization(
                in: targetDir,
                strategy: strategy,
                includeHidden: effectiveIncludeHidden,
                limit: cappedLimit
            )
            return FinderInspectResult(
                mode: .previewOrganize,
                directoryPath: targetDir.path,
                plannedMoves: planned,
                usedSpotlight: false,
                truncated: planned.count >= cappedLimit,
                scannedCount: planned.count
            )
        }
    }

    private func performSearch(
        in targetDir: URL,
        canonicalRoots: [URL],
        request: FinderInspectRequest,
        includeHidden: Bool,
        limit: Int
    ) throws -> FinderInspectResult {
        let query = request.query?.trimmingCharacters(in: .whitespacesAndNewlines)
        let extFilter = Self.normalizedExtensionFilter(request.fileExtension)

        if let query, !query.isEmpty,
           let spotlightResult = trySpotlightSearch(
               in: targetDir,
               canonicalRoots: canonicalRoots,
               query: query,
               extensionFilter: extFilter,
               categoryFilter: request.category,
               olderThanDays: request.olderThanDays,
               includeHidden: includeHidden,
               limit: limit
           ) {
            return spotlightResult
        }

        // Pure FileManager fallback when Spotlight returns nothing or is unindexed (e.g. /tmp in unit tests)
        let scan = try boundedRecursiveScan(
            in: targetDir,
            canonicalRoots: canonicalRoots,
            includeHidden: includeHidden,
            includeDirectories: false
        )

        let cutoffDate = request.olderThanDays.map { Date().addingTimeInterval(-TimeInterval(max(1, $0)) * 86_400) }
        let matched = scan.items.filter { item in
            Self.matchesFilters(
                item: item,
                query: query,
                extensionFilter: extFilter,
                categoryFilter: request.category,
                olderThanCutoff: cutoffDate
            )
        }
        let sorted = matched.sorted {
            ($0.modifiedAt ?? .distantPast) > ($1.modifiedAt ?? .distantPast)
        }
        let limited = Array(sorted.prefix(limit))

        return FinderInspectResult(
            mode: .search,
            directoryPath: targetDir.path,
            items: limited,
            usedSpotlight: false,
            truncated: scan.scannedLimitReached || matched.count > limit,
            scannedCount: scan.scannedCount
        )
    }

    private func trySpotlightSearch(
        in targetDir: URL,
        canonicalRoots: [URL],
        query: String,
        extensionFilter: String?,
        categoryFilter: FinderFileCategory?,
        olderThanDays: Int?,
        includeHidden: Bool,
        limit: Int
    ) -> FinderInspectResult? {
        let escapedQuery = Self.escapeSpotlightString(query)
        var predicate = "(kMDItemFSName == \"*\(escapedQuery)*\"cd || kMDItemTextContent == \"*\(escapedQuery)*\"cd)"
        if let extensionFilter, !extensionFilter.isEmpty {
            let escapedExt = Self.escapeSpotlightString(extensionFilter)
            predicate += " && kMDItemFSName == \"*.\(escapedExt)\"cd"
        }

        guard let runResult = try? commandRunner.run(
            executablePath: mdfindExecutablePath,
            arguments: ["-onlyin", targetDir.path, predicate],
            timeoutSeconds: 10,
            toolNameForError: "finder_search_and_inspect"
        ),
        runResult.exitCode == 0 else {
            return nil
        }

        let rawLines = runResult.stdout
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        guard !rawLines.isEmpty else {
            return nil
        }

        let cutoffDate = olderThanDays.map { Date().addingTimeInterval(-TimeInterval(max(1, $0)) * 86_400) }
        var metadataItems: [FinderFileMetadata] = []
        var seenPaths = Set<String>()
        var scanned = 0

        for line in rawLines {
            scanned += 1
            if scanned > maxScannedItems { break }

            guard let validated = try? resolveValidatedURL(line, canonicalRoots: canonicalRoots),
                  Self.isContained(validated, withinAnyOf: [targetDir]),
                  !Self.isSamePath(validated, targetDir),
                  seenPaths.insert(validated.path).inserted else {
                continue
            }
            if !includeHidden && Self.hasHiddenPathComponent(validated, relativeTo: targetDir) {
                continue
            }
            guard let metadata = try? readMetadata(for: validated) else {
                continue
            }
            guard Self.matchesFilters(
                item: metadata,
                query: nil,
                extensionFilter: extensionFilter,
                categoryFilter: categoryFilter,
                olderThanCutoff: cutoffDate
            ) else {
                continue
            }

            metadataItems.append(metadata)
            if metadataItems.count >= limit {
                break
            }
        }

        guard !metadataItems.isEmpty else {
            return nil
        }

        return FinderInspectResult(
            mode: .search,
            directoryPath: targetDir.path,
            items: metadataItems,
            usedSpotlight: true,
            truncated: rawLines.count > metadataItems.count || scanned >= maxScannedItems,
            scannedCount: scanned
        )
    }

    private func performListDirectory(
        in targetDir: URL,
        canonicalRoots: [URL],
        request: FinderInspectRequest,
        includeHidden: Bool,
        limit: Int
    ) throws -> FinderInspectResult {
        let entries = try readImmediateDirectoryContents(of: targetDir, includeHidden: includeHidden)
        let extFilter = Self.normalizedExtensionFilter(request.fileExtension)
        let query = request.query?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cutoffDate = request.olderThanDays.map { Date().addingTimeInterval(-TimeInterval(max(1, $0)) * 86_400) }

        var items: [FinderFileMetadata] = []
        var scanned = 0
        for entryURL in entries {
            scanned += 1
            if scanned > maxScannedItems { break }
            guard let validated = try? resolveValidatedURL(entryURL.path, canonicalRoots: canonicalRoots),
                  let meta = try? readMetadata(for: validated) else {
                continue
            }
            if Self.matchesFilters(
                item: meta,
                query: query,
                extensionFilter: extFilter,
                categoryFilter: request.category,
                olderThanCutoff: cutoffDate
            ) {
                items.append(meta)
            }
        }

        items.sort { lhs, rhs in
            if lhs.isDirectory != rhs.isDirectory {
                return lhs.isDirectory && !rhs.isDirectory
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }

        return FinderInspectResult(
            mode: .listDirectory,
            directoryPath: targetDir.path,
            items: Array(items.prefix(limit)),
            usedSpotlight: false,
            truncated: items.count > limit || scanned >= maxScannedItems,
            scannedCount: scanned
        )
    }

    private func performLargestFiles(
        in targetDir: URL,
        canonicalRoots: [URL],
        request: FinderInspectRequest,
        includeHidden: Bool,
        limit: Int
    ) throws -> FinderInspectResult {
        let scan = try boundedRecursiveScan(
            in: targetDir,
            canonicalRoots: canonicalRoots,
            includeHidden: includeHidden,
            includeDirectories: false
        )
        let extFilter = Self.normalizedExtensionFilter(request.fileExtension)
        let query = request.query?.trimmingCharacters(in: .whitespacesAndNewlines)

        let filtered = scan.items.filter { item in
            Self.matchesFilters(
                item: item,
                query: query,
                extensionFilter: extFilter,
                categoryFilter: request.category,
                olderThanCutoff: nil
            )
        }
        let sorted = filtered.sorted { lhs, rhs in
            if lhs.sizeBytes != rhs.sizeBytes {
                return lhs.sizeBytes > rhs.sizeBytes
            }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }

        return FinderInspectResult(
            mode: .largestFiles,
            directoryPath: targetDir.path,
            items: Array(sorted.prefix(limit)),
            usedSpotlight: false,
            truncated: scan.scannedLimitReached || filtered.count > limit,
            scannedCount: scan.scannedCount
        )
    }

    private func performStaleFiles(
        in targetDir: URL,
        canonicalRoots: [URL],
        request: FinderInspectRequest,
        includeHidden: Bool,
        limit: Int
    ) throws -> FinderInspectResult {
        let scan = try boundedRecursiveScan(
            in: targetDir,
            canonicalRoots: canonicalRoots,
            includeHidden: includeHidden,
            includeDirectories: false
        )
        let days = max(1, request.olderThanDays ?? 30)
        let cutoff = Date().addingTimeInterval(-TimeInterval(days) * 86_400)
        let extFilter = Self.normalizedExtensionFilter(request.fileExtension)
        let query = request.query?.trimmingCharacters(in: .whitespacesAndNewlines)

        let stale = scan.items.filter { item in
            Self.matchesFilters(
                item: item,
                query: query,
                extensionFilter: extFilter,
                categoryFilter: request.category,
                olderThanCutoff: cutoff
            )
        }
        let sorted = stale.sorted {
            ($0.modifiedAt ?? .distantPast) < ($1.modifiedAt ?? .distantPast)
        }

        return FinderInspectResult(
            mode: .staleFiles,
            directoryPath: targetDir.path,
            items: Array(sorted.prefix(limit)),
            usedSpotlight: false,
            truncated: scan.scannedLimitReached || stale.count > limit,
            scannedCount: scan.scannedCount
        )
    }

    private func performDiskUsage(
        in targetDir: URL,
        canonicalRoots: [URL],
        includeHidden: Bool,
        topItemsLimit: Int
    ) throws -> FinderInspectResult {
        let scan = try boundedRecursiveScan(
            in: targetDir,
            canonicalRoots: canonicalRoots,
            includeHidden: includeHidden,
            includeDirectories: true
        )

        var totalFiles = 0
        var totalDirectories = 0
        var totalBytes: Int64 = 0
        var categoryBytes: [String: Int64] = [:]
        var categoryCounts: [String: Int] = [:]
        var regularFiles: [FinderFileMetadata] = []

        for item in scan.items {
            if item.isDirectory {
                totalDirectories += 1
            } else {
                totalFiles += 1
                totalBytes += item.sizeBytes
                let key = item.category.rawValue
                categoryBytes[key, default: 0] += item.sizeBytes
                categoryCounts[key, default: 0] += 1
                regularFiles.append(item)
            }
        }

        let topItems = regularFiles
            .sorted { $0.sizeBytes > $1.sizeBytes }
            .prefix(max(1, topItemsLimit))

        let summary = FinderDiskUsageSummary(
            directoryPath: targetDir.path,
            totalFiles: totalFiles,
            totalDirectories: totalDirectories,
            totalBytes: totalBytes,
            categoryBytes: categoryBytes,
            categoryCounts: categoryCounts,
            scannedLimitReached: scan.scannedLimitReached
        )

        return FinderInspectResult(
            mode: .diskUsage,
            directoryPath: targetDir.path,
            items: Array(topItems),
            diskUsage: summary,
            usedSpotlight: false,
            truncated: scan.scannedLimitReached,
            scannedCount: scan.scannedCount
        )
    }

    // MARK: - Dry-Run Preview & Organization

    public func previewOrganization(
        directory: String,
        strategy: FinderOrganizationStrategy,
        includeHidden: Bool,
        limit: Int
    ) throws -> [FinderPlannedMove] {
        let canonicalRoots = allowedRootURLs()
        let targetDir = try resolveTargetDirectoryURL(directory, canonicalRoots: canonicalRoots)
        return try previewOrganization(
            in: targetDir,
            strategy: strategy,
            includeHidden: includeHidden,
            limit: limit
        )
    }

    private func previewOrganization(
        in targetDir: URL,
        strategy: FinderOrganizationStrategy,
        includeHidden: Bool,
        limit: Int
    ) throws -> [FinderPlannedMove] {
        guard !Self.isAppBundle(targetDir) && !Self.isInsideAppBundle(targetDir) else {
            throw ConnectorError.invalidArguments(details: "Refusing to inspect or organize inside an application (.app) bundle.")
        }

        let entries = try readImmediateDirectoryContents(of: targetDir, includeHidden: includeHidden)
        let cappedLimit = min(max(1, limit), maxBatchMutations)

        let sortedEntries = entries.sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }

        var reservedDestinations = Set<String>()
        var plannedMoves: [FinderPlannedMove] = []
        let yearMonthFormatter = Self.makeYearMonthFormatter()

        for entryURL in sortedEntries {
            let name = entryURL.lastPathComponent
            if name == ".DS_Store" || name == ".localized" {
                continue
            }
            if !includeHidden && name.hasPrefix(".") {
                continue
            }
            if Self.isAppBundle(entryURL) {
                continue
            }

            guard let values = try? entryURL.resourceValues(forKeys: [
                .isRegularFileKey,
                .isDirectoryKey,
                .isPackageKey,
                .isSymbolicLinkKey,
                .contentModificationDateKey,
                .creationDateKey
            ]) else {
                continue
            }

            if values.isDirectory == true || values.isPackage == true || values.isSymbolicLink == true || values.isRegularFile != true {
                continue
            }

            let folderLabel = Self.organizationFolderName(
                for: entryURL,
                modifiedAt: values.contentModificationDate ?? values.creationDate,
                strategy: strategy,
                yearMonthFormatter: yearMonthFormatter
            )
            let destFolder = targetDir.appendingPathComponent(folderLabel, isDirectory: true)
            let destinationURL = Self.uniqueDestinationURL(
                forFileNamed: name,
                inDirectory: destFolder,
                reservedPaths: &reservedDestinations
            )

            plannedMoves.append(
                FinderPlannedMove(
                    sourcePath: entryURL.path,
                    destinationPath: destinationURL.path,
                    category: folderLabel
                )
            )
            if plannedMoves.count >= cappedLimit {
                break
            }
        }

        return plannedMoves
    }

    public func organizeDirectory(
        directory: String,
        strategy: FinderOrganizationStrategy,
        includeHidden: Bool,
        maxMoves: Int
    ) throws -> [FinderPlannedMove] {
        let canonicalRoots = allowedRootURLs()
        let targetDir = try resolveTargetDirectoryURL(directory, canonicalRoots: canonicalRoots)
        guard !Self.isAppBundle(targetDir) && !Self.isInsideAppBundle(targetDir) else {
            throw ConnectorError.invalidArguments(details: "Refusing to organize inside an application (.app) bundle.")
        }

        let effectiveMax = min(max(1, maxMoves), maxBatchMutations)
        let plan = try previewOrganization(
            in: targetDir,
            strategy: strategy,
            includeHidden: includeHidden,
            limit: effectiveMax
        )

        var completed: [FinderPlannedMove] = []
        completed.reserveCapacity(plan.count)

        for move in plan {
            let sourceURL = try resolveValidatedURL(move.sourcePath, canonicalRoots: canonicalRoots)
            let destURL = try resolveValidatedURL(move.destinationPath, canonicalRoots: canonicalRoots)
            guard !Self.isInsideAppBundle(sourceURL) && !Self.isInsideAppBundle(destURL) else {
                continue
            }

            let destParent = destURL.deletingLastPathComponent()
            do {
                if !FileManager.default.fileExists(atPath: destParent.path) {
                    try FileManager.default.createDirectory(at: destParent, withIntermediateDirectories: true)
                }
                var reserved = Set<String>()
                let safeDestURL = Self.uniqueDestinationURL(
                    forFileNamed: sourceURL.lastPathComponent,
                    inDirectory: destParent,
                    reservedPaths: &reserved
                )
                try FileManager.default.moveItem(at: sourceURL, to: safeDestURL)
                completed.append(
                    FinderPlannedMove(
                        sourcePath: sourceURL.path,
                        destinationPath: safeDestURL.path,
                        category: move.category
                    )
                )
            } catch {
                throw Self.mapFileSystemError(error, targetURL: sourceURL)
            }
        }

        return completed
    }

    // MARK: - Safe File Mutations

    public func moveFiles(paths: [String], destinationDirectory: String) throws -> [FinderPlannedMove] {
        guard !paths.isEmpty else {
            throw ConnectorError.invalidArguments(details: "At least one file path is required for move_files.")
        }
        guard paths.count <= maxBatchMutations else {
            throw ConnectorError.invalidArguments(details: "Cannot move more than \(maxBatchMutations) items in a single operation.")
        }

        let canonicalRoots = allowedRootURLs()
        let destDirURL = try resolveValidatedURL(destinationDirectory, canonicalRoots: canonicalRoots)
        guard !Self.isAppBundle(destDirURL) && !Self.isInsideAppBundle(destDirURL) else {
            throw ConnectorError.invalidArguments(details: "Refusing to move files into an application (.app) bundle.")
        }

        var destIsDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: destDirURL.path, isDirectory: &destIsDir) {
            guard destIsDir.boolValue else {
                throw ConnectorError.invalidArguments(details: "Destination '\(destinationDirectory)' is an existing file, not a directory.")
            }
        } else {
            do {
                try FileManager.default.createDirectory(at: destDirURL, withIntermediateDirectories: true)
            } catch {
                throw Self.mapFileSystemError(error, targetURL: destDirURL)
            }
        }

        var validatedSources: [URL] = []
        var seenSourcePaths = Set<String>()
        validatedSources.reserveCapacity(paths.count)

        for rawPath in paths {
            let sourceURL = try resolveValidatedURL(rawPath, canonicalRoots: canonicalRoots)
            guard !Self.isInsideAppBundle(sourceURL) else {
                throw ConnectorError.invalidArguments(details: "Refusing to move files from inside an application (.app) bundle.")
            }
            guard !canonicalRoots.contains(where: { Self.isSamePath($0, sourceURL) }) else {
                throw ConnectorError.permissionDenied(reason: "Refusing to move top-level allowlisted root '\(sourceURL.lastPathComponent)'.")
            }
            guard FileManager.default.fileExists(atPath: sourceURL.path) else {
                throw ConnectorError.targetNotFound(identifier: "File not found at '\(rawPath)'.")
            }
            if Self.isContained(destDirURL, withinAnyOf: [sourceURL]) {
                throw ConnectorError.invalidArguments(details: "Cannot move directory '\(sourceURL.lastPathComponent)' into itself.")
            }
            if seenSourcePaths.insert(sourceURL.path).inserted {
                validatedSources.append(sourceURL)
            }
        }

        var reserved = Set<String>()
        var executedMoves: [FinderPlannedMove] = []
        executedMoves.reserveCapacity(validatedSources.count)

        for sourceURL in validatedSources {
            if Self.isSamePath(sourceURL.deletingLastPathComponent(), destDirURL) {
                continue
            }
            let targetURL = Self.uniqueDestinationURL(
                forFileNamed: sourceURL.lastPathComponent,
                inDirectory: destDirURL,
                reservedPaths: &reserved
            )
            do {
                try FileManager.default.moveItem(at: sourceURL, to: targetURL)
                executedMoves.append(
                    FinderPlannedMove(
                        sourcePath: sourceURL.path,
                        destinationPath: targetURL.path,
                        category: destDirURL.lastPathComponent
                    )
                )
            } catch {
                throw Self.mapFileSystemError(error, targetURL: sourceURL)
            }
        }

        return executedMoves
    }

    public func batchRename(
        paths: [String],
        findText: String?,
        replaceText: String?,
        prefix: String?,
        suffix: String?
    ) throws -> [FinderPlannedMove] {
        guard !paths.isEmpty else {
            throw ConnectorError.invalidArguments(details: "At least one file path is required for batch_rename.")
        }
        guard paths.count <= maxBatchMutations else {
            throw ConnectorError.invalidArguments(details: "Cannot rename more than \(maxBatchMutations) items in a single operation.")
        }

        let hasFind = !(findText ?? "").isEmpty
        let hasPrefix = !(prefix ?? "").isEmpty
        let hasSuffix = !(suffix ?? "").isEmpty
        guard hasFind || hasPrefix || hasSuffix else {
            throw ConnectorError.invalidArguments(
                details: "Specify at least one non-empty transform ('find_text', 'prefix', or 'suffix') for batch_rename."
            )
        }

        for fragment in [replaceText, prefix, suffix].compactMap({ $0 }) where !fragment.isEmpty {
            try Self.validateFilenameFragment(fragment)
        }

        let canonicalRoots = allowedRootURLs()
        var plannedPairs: [(source: URL, destination: URL)] = []
        var reservedKeys = Set<String>()

        for rawPath in paths {
            let sourceURL = try resolveValidatedURL(rawPath, canonicalRoots: canonicalRoots)
            guard !Self.isInsideAppBundle(sourceURL) else {
                throw ConnectorError.invalidArguments(details: "Refusing to rename items inside an application (.app) bundle.")
            }
            guard !canonicalRoots.contains(where: { Self.isSamePath($0, sourceURL) }) else {
                throw ConnectorError.permissionDenied(reason: "Refusing to rename top-level allowlisted root '\(sourceURL.lastPathComponent)'.")
            }

            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: sourceURL.path, isDirectory: &isDir) else {
                throw ConnectorError.targetNotFound(identifier: "Item not found at '\(rawPath)'.")
            }

            let newFileName = try Self.computeRenamedFilename(
                originalName: sourceURL.lastPathComponent,
                isDirectory: isDir.boolValue,
                findText: findText,
                replaceText: replaceText,
                prefix: prefix,
                suffix: suffix
            )

            guard newFileName != sourceURL.lastPathComponent else {
                continue
            }

            let destURL = sourceURL.deletingLastPathComponent().appendingPathComponent(newFileName)
            let caseSensitive = Self.isVolumeCaseSensitive(for: sourceURL)
            let isSameTargetIgnoringCase = Self.isSamePath(destURL, sourceURL)

            if !isSameTargetIgnoringCase && FileManager.default.fileExists(atPath: destURL.path) {
                throw ConnectorError.invalidArguments(
                    details: "Rename collision: '\(newFileName)' already exists in '\(sourceURL.deletingLastPathComponent().lastPathComponent)'."
                )
            }
            let reservedKey = caseSensitive ? destURL.path : destURL.path.lowercased()
            guard reservedKeys.insert(reservedKey).inserted else {
                throw ConnectorError.invalidArguments(
                    details: "Batch rename collision: multiple items resolve to '\(destURL.path)'."
                )
            }

            plannedPairs.append((sourceURL, destURL))
        }

        var completed: [FinderPlannedMove] = []
        completed.reserveCapacity(plannedPairs.count)

        for pair in plannedPairs {
            do {
                try FileManager.default.moveItem(at: pair.source, to: pair.destination)
                completed.append(
                    FinderPlannedMove(
                        sourcePath: pair.source.path,
                        destinationPath: pair.destination.path,
                        category: "Renamed"
                    )
                )
            } catch {
                throw Self.mapFileSystemError(error, targetURL: pair.source)
            }
        }

        return completed
    }

    public func createFolder(directory: String, folderName: String) throws -> URL {
        let canonicalRoots = allowedRootURLs()
        let parentURL = try resolveTargetDirectoryURL(directory, canonicalRoots: canonicalRoots)
        guard !Self.isAppBundle(parentURL) && !Self.isInsideAppBundle(parentURL) else {
            throw ConnectorError.invalidArguments(details: "Refusing to create folders inside an application (.app) bundle.")
        }

        let cleanName = folderName.trimmingCharacters(in: .whitespacesAndNewlines)
        try Self.validateCompleteFilename(cleanName)

        let candidateURL = parentURL.appendingPathComponent(cleanName, isDirectory: true)
        let validatedNewURL = try resolveValidatedURL(candidateURL.path, canonicalRoots: canonicalRoots)

        if FileManager.default.fileExists(atPath: validatedNewURL.path) {
            throw ConnectorError.invalidArguments(details: "An item named '\(cleanName)' already exists in '\(parentURL.lastPathComponent)'.")
        }

        do {
            try FileManager.default.createDirectory(at: validatedNewURL, withIntermediateDirectories: false)
            return validatedNewURL
        } catch {
            throw Self.mapFileSystemError(error, targetURL: validatedNewURL)
        }
    }

    public func revealInFinder(paths: [String]) throws -> Int {
        guard !paths.isEmpty else {
            throw ConnectorError.invalidArguments(details: "At least one path is required for reveal_in_finder.")
        }
        guard paths.count <= maxBatchMutations else {
            throw ConnectorError.invalidArguments(details: "Cannot reveal more than \(maxBatchMutations) items at once.")
        }

        let canonicalRoots = allowedRootURLs()
        var validatedURLs: [URL] = []
        var seenPaths = Set<String>()
        validatedURLs.reserveCapacity(paths.count)
        for rawPath in paths {
            let resolved = try resolveValidatedURL(rawPath, canonicalRoots: canonicalRoots)
            guard FileManager.default.fileExists(atPath: resolved.path) else {
                throw ConnectorError.targetNotFound(identifier: "Item not found at '\(rawPath)'.")
            }
            if seenPaths.insert(resolved.path).inserted {
                validatedURLs.append(resolved)
            }
        }

        revealHandler(validatedURLs)
        return validatedURLs.count
    }

    public func trashFiles(paths: [String]) throws -> [(originalPath: String, trashedPath: String?)] {
        guard !paths.isEmpty else {
            throw ConnectorError.invalidArguments(details: "At least one path is required for finder_trash_files.")
        }
        guard paths.count <= maxBatchMutations else {
            throw ConnectorError.invalidArguments(details: "Cannot trash more than \(maxBatchMutations) items in a single operation.")
        }

        let canonicalRoots = allowedRootURLs()
        var targets: [URL] = []
        var seenPaths = Set<String>()
        targets.reserveCapacity(paths.count)

        for rawPath in paths {
            let resolved = try resolveTrashTargetURL(rawPath, canonicalRoots: canonicalRoots)
            if seenPaths.insert(resolved.trashURL.path).inserted {
                targets.append(resolved.trashURL)
            }
        }

        var results: [(originalPath: String, trashedPath: String?)] = []
        results.reserveCapacity(targets.count)

        for url in targets {
            do {
                let trashedURL = try trashHandler(url)
                results.append((originalPath: url.path, trashedPath: trashedURL?.path))
            } catch {
                throw Self.mapFileSystemError(error, targetURL: url)
            }
        }

        return results
    }

    private func resolveTrashTargetURL(
        _ rawPath: String,
        canonicalRoots: [URL]
    ) throws -> (trashURL: URL, isSymlink: Bool, resolvedTargetURL: URL) {
        guard !canonicalRoots.isEmpty else {
            throw ConnectorError.permissionDenied(
                reason: "No allowlisted Finder folders are configured. Check Settings → Shortcuts & File Automation."
            )
        }

        let candidateURL = try expandCandidateURL(rawPath, canonicalRoots: canonicalRoots)
        let rawSegments = candidateURL.path.split(separator: "/", omittingEmptySubsequences: true)
        if let lastSeg = rawSegments.last, (lastSeg == "." || lastSeg == "..") {
            let canonical = try resolveValidatedURL(rawPath, canonicalRoots: canonicalRoots)
            try ensureSafeTrashLeaf(canonical, canonicalRoots: canonicalRoots)
            guard (try? FileManager.default.attributesOfItem(atPath: canonical.path)) != nil else {
                throw ConnectorError.targetNotFound(identifier: "File not found at '\(rawPath)'.")
            }
            return (canonical, false, canonical)
        }

        let parentURL = candidateURL.deletingLastPathComponent()
        let leafName = candidateURL.lastPathComponent
        let canonicalParent = try Self.canonicalizeURL(parentURL)

        guard !Self.isForbiddenSystemPath(canonicalParent) else {
            throw ConnectorError.permissionDenied(
                reason: "Access to protected system or credential path '\(canonicalParent.path)' is forbidden."
            )
        }
        guard Self.isContained(canonicalParent, withinAnyOf: canonicalRoots) else {
            throw ConnectorError.permissionDenied(
                reason: "Path '\(rawPath)' is outside allowlisted Finder folders (\(canonicalRoots.map(\.lastPathComponent).joined(separator: ", ")))."
            )
        }

        let leafURL = canonicalParent.appendingPathComponent(leafName)
        let attrs: [FileAttributeKey: Any]
        do {
            attrs = try FileManager.default.attributesOfItem(atPath: leafURL.path)
        } catch {
            throw Self.mapFileSystemError(error, targetURL: leafURL)
        }

        try ensureSafeTrashLeaf(leafURL, canonicalRoots: canonicalRoots)

        if let fileType = attrs[.type] as? FileAttributeType, fileType == .typeSymbolicLink {
            let resolvedTarget = try Self.canonicalizeURL(leafURL)
            guard !Self.isForbiddenSystemPath(resolvedTarget) else {
                throw ConnectorError.permissionDenied(
                    reason: "Refusing to trash symlink '\(leafURL.lastPathComponent)' whose target points to protected path '\(resolvedTarget.path)'."
                )
            }
            return (leafURL, true, resolvedTarget)
        }

        return (leafURL, false, leafURL)
    }

    private func ensureSafeTrashLeaf(_ leafURL: URL, canonicalRoots: [URL]) throws {
        guard !Self.isForbiddenSystemPath(leafURL) else {
            throw ConnectorError.permissionDenied(
                reason: "Access to protected system or credential path '\(leafURL.path)' is forbidden."
            )
        }
        guard Self.isContained(leafURL, withinAnyOf: canonicalRoots) else {
            throw ConnectorError.permissionDenied(
                reason: "Path '\(leafURL.path)' is outside allowlisted Finder folders."
            )
        }
        guard !Self.isInsideAppBundle(leafURL) else {
            throw ConnectorError.invalidArguments(details: "Refusing to trash items inside an application (.app) bundle.")
        }
        guard !canonicalRoots.contains(where: { Self.isSamePath($0, leafURL) }) else {
            throw ConnectorError.permissionDenied(
                reason: "Refusing to move top-level allowlisted Finder root '\(leafURL.lastPathComponent)' to Trash."
            )
        }
    }

    /// Resolves a raw path for UI/confirmation display so symlink Trash prompts warn about resolved targets.
    public static func inspectSymlinkForDisplay(rawPath: String) -> (displayName: String, isSymlink: Bool, targetPath: String?) {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("\0") else {
            return (rawPath, false, nil)
        }

        let expanded: String
        let lower = trimmed.lowercased()
        if lower == "downloads" || lower.hasPrefix("downloads/") {
            let base = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?.path ?? ("~/Downloads" as NSString).expandingTildeInPath
            let sub = lower == "downloads" ? "" : String(trimmed.dropFirst("downloads/".count))
            expanded = sub.isEmpty ? base : (base as NSString).appendingPathComponent(sub)
        } else if lower == "desktop" || lower.hasPrefix("desktop/") {
            let base = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first?.path ?? ("~/Desktop" as NSString).expandingTildeInPath
            let sub = lower == "desktop" ? "" : String(trimmed.dropFirst("desktop/".count))
            expanded = sub.isEmpty ? base : (base as NSString).appendingPathComponent(sub)
        } else if lower == "documents" || lower.hasPrefix("documents/") {
            let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.path ?? ("~/Documents" as NSString).expandingTildeInPath
            let sub = lower == "documents" ? "" : String(trimmed.dropFirst("documents/".count))
            expanded = sub.isEmpty ? base : (base as NSString).appendingPathComponent(sub)
        } else {
            expanded = (trimmed as NSString).expandingTildeInPath
        }

        let candidateURL = URL(fileURLWithPath: expanded)
        let leafName = candidateURL.lastPathComponent
        guard let canonicalParent = try? canonicalizeURL(candidateURL.deletingLastPathComponent()) else {
            return (leafName, false, nil)
        }
        let leafURL = canonicalParent.appendingPathComponent(leafName)
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: leafURL.path),
              let fileType = attrs[.type] as? FileAttributeType,
              fileType == .typeSymbolicLink else {
            return (leafName, false, nil)
        }

        let targetPath = (try? canonicalizeURL(leafURL))?.path
            ?? (try? FileManager.default.destinationOfSymbolicLink(atPath: leafURL.path))
        return (leafName, true, targetPath)
    }

    // MARK: - Enumeration & Metadata Helpers

    private func readImmediateDirectoryContents(of dirURL: URL, includeHidden: Bool) throws -> [URL] {
        let options: FileManager.DirectoryEnumerationOptions = includeHidden ? [] : [.skipsHiddenFiles]
        do {
            return try FileManager.default.contentsOfDirectory(
                at: dirURL,
                includingPropertiesForKeys: [
                    .isDirectoryKey,
                    .isRegularFileKey,
                    .isPackageKey,
                    .fileSizeKey,
                    .contentModificationDateKey
                ],
                options: options
            )
        } catch {
            throw Self.mapFileSystemError(error, targetURL: dirURL)
        }
    }

    private func boundedRecursiveScan(
        in dirURL: URL,
        canonicalRoots: [URL],
        includeHidden: Bool,
        includeDirectories: Bool
    ) throws -> (items: [FinderFileMetadata], scannedCount: Int, scannedLimitReached: Bool) {
        // Trigger immediate directory read first so macOS TCC denial raises NSFileReadNoPermissionError cleanly.
        _ = try readImmediateDirectoryContents(of: dirURL, includeHidden: includeHidden)

        var options: FileManager.DirectoryEnumerationOptions = [.skipsPackageDescendants]
        if !includeHidden {
            options.insert(.skipsHiddenFiles)
        }

        var capturedPermissionError: Error?
        guard let enumerator = FileManager.default.enumerator(
            at: dirURL,
            includingPropertiesForKeys: [
                .isDirectoryKey,
                .isRegularFileKey,
                .isPackageKey,
                .isSymbolicLinkKey,
                .fileSizeKey,
                .contentModificationDateKey
            ],
            options: options,
            errorHandler: { url, error in
                let mapped = Self.mapFileSystemError(error, targetURL: url)
                if case ConnectorError.permissionDenied = mapped {
                    capturedPermissionError = mapped
                    return false
                }
                return true
            }
        ) else {
            return ([], 0, false)
        }

        var collected: [FinderFileMetadata] = []
        var scannedCount = 0
        var scannedLimitReached = false

        while let itemURL = enumerator.nextObject() as? URL {
            scannedCount += 1
            if scannedCount > maxScannedItems {
                scannedLimitReached = true
                break
            }

            guard let validated = try? resolveValidatedURL(itemURL.path, canonicalRoots: canonicalRoots),
                  Self.isContained(validated, withinAnyOf: [dirURL]) else {
                continue
            }

            guard let metadata = try? readMetadata(for: validated) else {
                continue
            }
            if metadata.isDirectory && !includeDirectories {
                continue
            }
            collected.append(metadata)
        }

        if let capturedPermissionError, collected.isEmpty {
            throw capturedPermissionError
        }

        return (collected, min(scannedCount, maxScannedItems), scannedLimitReached)
    }

    private func readMetadata(for url: URL) throws -> FinderFileMetadata {
        do {
            let values = try url.resourceValues(forKeys: [
                .isDirectoryKey,
                .isPackageKey,
                .fileSizeKey,
                .totalFileAllocatedSizeKey,
                .contentModificationDateKey
            ])
            let isDir = (values.isDirectory == true) && (values.isPackage != true)
            let size = isDir ? Int64(0) : Int64(values.fileSize ?? values.totalFileAllocatedSize ?? 0)
            let ext = isDir ? "" : url.pathExtension.lowercased()
            let category: FinderFileCategory = isDir ? .other : Self.categorizeFileExtension(ext)

            return FinderFileMetadata(
                name: url.lastPathComponent,
                path: url.path,
                sizeBytes: max(0, size),
                isDirectory: isDir,
                modifiedAt: values.contentModificationDate,
                fileExtension: ext,
                category: category
            )
        } catch {
            throw Self.mapFileSystemError(error, targetURL: url)
        }
    }

    // MARK: - Static Classification, Naming & Security Helpers

    public static func escapeSpotlightString(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "'", with: "\\'")
    }

    public static func categorizeFileExtension(_ rawExtension: String) -> FinderFileCategory {
        let ext = rawExtension
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
            .lowercased()
        guard !ext.isEmpty else { return .other }

        switch ext {
        case "pdf", "doc", "docx", "txt", "rtf", "rtfd", "md", "markdown", "pages", "odt", "tex", "epub":
            return .documents
        case "xls", "xlsx", "csv", "tsv", "numbers", "ppt", "pptx", "key", "odp", "ods":
            return .spreadsheetsAndSlides
        case "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tiff", "tif", "bmp", "svg",
             "raw", "cr2", "nef", "arw", "ico", "icns", "psd", "ai", "fig", "sketch":
            return .images
        case "mp4", "mov", "m4v", "mkv", "avi", "webm", "flv", "wmv", "mpeg", "mpg":
            return .videos
        case "mp3", "wav", "m4a", "aac", "flac", "ogg", "opus", "aiff", "caf", "wma", "mid", "midi":
            return .audio
        case "zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "rar", "zst":
            return .archives
        case "dmg", "pkg", "mpkg", "iso", "img", "xip":
            return .installers
        case "swift", "py", "js", "jsx", "ts", "tsx", "java", "kt", "c", "cc", "cpp", "h", "hpp",
             "rs", "go", "rb", "php", "sh", "zsh", "bash", "json", "yaml", "yml", "toml", "xml",
             "html", "css", "scss", "sql", "pbxproj", "xcconfig", "entitlements", "plist":
            return .code
        default:
            if let utType = UTType(filenameExtension: ext) {
                if utType.conforms(to: .image) { return .images }
                if utType.conforms(to: .movie) || utType.conforms(to: .video) { return .videos }
                if utType.conforms(to: .audio) { return .audio }
                if utType.conforms(to: .archive) { return .archives }
                if utType.conforms(to: .sourceCode) { return .code }
                if utType.conforms(to: .spreadsheet) || utType.conforms(to: .presentation) {
                    return .spreadsheetsAndSlides
                }
                if utType.conforms(to: .pdf) || utType.conforms(to: .plainText) { return .documents }
            }
            return .other
        }
    }

    public static func uniqueDestinationURL(
        forFileNamed fileName: String,
        inDirectory directoryURL: URL,
        reservedPaths: inout Set<String>
    ) -> URL {
        let caseSensitive = isVolumeCaseSensitive(for: directoryURL)
        func reservationKey(_ url: URL) -> String {
            caseSensitive ? url.path : url.path.lowercased()
        }

        let initial = directoryURL.appendingPathComponent(fileName)
        if !FileManager.default.fileExists(atPath: initial.path)
            && !reservedPaths.contains(reservationKey(initial)) {
            reservedPaths.insert(reservationKey(initial))
            return initial
        }

        let nsName = fileName as NSString
        let ext = nsName.pathExtension
        let stem = ext.isEmpty ? fileName : nsName.deletingPathExtension

        for index in 2...10_000 {
            let candidateName = ext.isEmpty ? "\(stem) (\(index))" : "\(stem) (\(index)).\(ext)"
            let candidateURL = directoryURL.appendingPathComponent(candidateName)
            if !FileManager.default.fileExists(atPath: candidateURL.path)
                && !reservedPaths.contains(reservationKey(candidateURL)) {
                reservedPaths.insert(reservationKey(candidateURL))
                return candidateURL
            }
        }

        let fallbackName = ext.isEmpty
            ? "\(stem) (\(UUID().uuidString.prefix(6)))"
            : "\(stem) (\(UUID().uuidString.prefix(6))).\(ext)"
        let fallbackURL = directoryURL.appendingPathComponent(fallbackName)
        reservedPaths.insert(reservationKey(fallbackURL))
        return fallbackURL
    }

    public static func computeRenamedFilename(
        originalName: String,
        isDirectory: Bool,
        findText: String?,
        replaceText: String?,
        prefix: String?,
        suffix: String?
    ) throws -> String {
        let ext: String
        var stem: String

        if isDirectory || (originalName.hasPrefix(".") && !originalName.dropFirst().contains(".")) {
            ext = ""
            stem = originalName
        } else {
            let ns = originalName as NSString
            ext = ns.pathExtension
            stem = ext.isEmpty ? originalName : ns.deletingPathExtension
        }

        if let find = findText, !find.isEmpty {
            stem = stem.replacingOccurrences(of: find, with: replaceText ?? "")
        }
        if let p = prefix, !p.isEmpty {
            stem = p + stem
        }
        if let s = suffix, !s.isEmpty {
            stem = stem + s
        }

        let wasVisibleWithExtension = !originalName.hasPrefix(".") && !ext.isEmpty
        if wasVisibleWithExtension && stem.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw ConnectorError.invalidArguments(
                details: "Rename would remove the entire filename stem of '\(originalName)' and turn it into a hidden dotfile '.\(ext)'."
            )
        }

        let candidate = ext.isEmpty ? stem : "\(stem).\(ext)"
        try validateCompleteFilename(candidate)
        return candidate
    }

    private static func validateFilenameFragment(_ fragment: String) throws {
        guard !fragment.contains("/")
                && !fragment.contains(":")
                && !fragment.contains("\\")
                && !fragment.contains("\0")
                && !fragment.contains("..") else {
            throw ConnectorError.invalidArguments(
                details: "Filename fragment '\(fragment)' contains forbidden path characters ('/', ':', '\\', '..')."
            )
        }
    }

    private static func validateCompleteFilename(_ filename: String) throws {
        let trimmed = filename.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw ConnectorError.invalidArguments(details: "Resulting filename or folder name cannot be empty.")
        }
        guard trimmed != "." && trimmed != ".." else {
            throw ConnectorError.invalidArguments(details: "Filename '\(trimmed)' is invalid.")
        }
        try validateFilenameFragment(trimmed)
    }

    private static func organizationFolderName(
        for url: URL,
        modifiedAt: Date?,
        strategy: FinderOrganizationStrategy,
        yearMonthFormatter: DateFormatter
    ) -> String {
        switch strategy {
        case .byType:
            return categorizeFileExtension(url.pathExtension).rawValue
        case .byExtension:
            let ext = url.pathExtension.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            return ext.isEmpty ? "No Extension" : ext
        case .byYearMonth:
            return yearMonthFormatter.string(from: modifiedAt ?? Date())
        }
    }

    private static func makeYearMonthFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM"
        return formatter
    }

    /// Walks path components strictly left-to-right resolving symlinks BEFORE collapsing `..`,
    /// preventing `symlink_dir/../target` lexical bypasses and resolving dangling symlinks safely.
    public static func canonicalizeURL(_ url: URL, depth: Int = 0) throws -> URL {
        guard depth <= 32 else {
            throw ConnectorError.invalidArguments(details: "Symlink resolution exceeded maximum depth for '\(url.path)'.")
        }

        let rawPath = url.path
        guard rawPath.hasPrefix("/") else {
            throw ConnectorError.invalidArguments(details: "Path '\(rawPath)' must be absolute.")
        }

        var remaining = rawPath
            .split(separator: "/", omittingEmptySubsequences: true)
            .map(String.init)
        var resolvedParts: [String] = []
        var hops = depth
        var index = 0

        while index < remaining.count {
            let component = remaining[index]
            index += 1

            if component == "." || component.isEmpty {
                continue
            }
            if component == ".." {
                if !resolvedParts.isEmpty {
                    resolvedParts.removeLast()
                }
                continue
            }

            let candidatePath = "/" + (resolvedParts + [component]).joined(separator: "/")
            if let attrs = try? FileManager.default.attributesOfItem(atPath: candidatePath),
               let fileType = attrs[.type] as? FileAttributeType,
               fileType == .typeSymbolicLink,
               let linkDest = try? FileManager.default.destinationOfSymbolicLink(atPath: candidatePath) {
                hops += 1
                guard hops <= 32 else {
                    throw ConnectorError.invalidArguments(
                        details: "Symlink resolution exceeded maximum depth for '\(url.path)'."
                    )
                }

                let destParts = linkDest
                    .split(separator: "/", omittingEmptySubsequences: true)
                    .map(String.init)
                if linkDest.hasPrefix("/") {
                    resolvedParts.removeAll(keepingCapacity: true)
                }
                let tail = Array(remaining[index...])
                remaining = destParts + tail
                index = 0
                continue
            }

            resolvedParts.append(component)
        }

        let finalPath = resolvedParts.isEmpty ? "/" : "/" + resolvedParts.joined(separator: "/")
        return URL(fileURLWithPath: finalPath)
    }

    public static func isVolumeCaseSensitive(for url: URL) -> Bool {
        var probe = url.standardized
        while true {
            if let values = try? probe.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]),
               let caseSensitive = values.volumeSupportsCaseSensitiveNames {
                return caseSensitive
            }
            let parent = probe.deletingLastPathComponent()
            if parent.path == probe.path {
                break
            }
            probe = parent
        }
        // macOS APFS defaults to case-insensitive when volume capability cannot be inspected.
        return false
    }

    public static func isSamePath(_ lhs: URL, _ rhs: URL) -> Bool {
        let caseSensitive = isVolumeCaseSensitive(for: rhs)
        let left = lhs.standardized.path
        let right = rhs.standardized.path
        return caseSensitive ? (left == right) : (left.lowercased() == right.lowercased())
    }

    private static func pathsEqualOrPrefix(_ candidatePath: String, prefix: String, caseSensitive: Bool) -> Bool {
        guard !prefix.isEmpty && prefix != "/" else { return false }
        let lhs = caseSensitive ? candidatePath : candidatePath.lowercased()
        let rhs = caseSensitive ? prefix : prefix.lowercased()
        return lhs == rhs || lhs.hasPrefix(rhs + "/")
    }

    public static func isForbiddenSystemPath(_ canonicalURL: URL) -> Bool {
        let path = canonicalURL.standardized.path
        let caseSensitive = isVolumeCaseSensitive(for: canonicalURL)
        let home = ((try? canonicalizeURL(FileManager.default.homeDirectoryForCurrentUser))
            ?? FileManager.default.homeDirectoryForCurrentUser.standardized)

        let forbiddenPrefixes: [String] = [
            "/System",
            "/Library",
            "/Applications",
            "/usr",
            "/bin",
            "/sbin",
            "/etc",
            "/private/etc",
            home.appendingPathComponent(".ssh").path,
            home.appendingPathComponent(".gnupg").path,
            home.appendingPathComponent(".aws").path,
            home.appendingPathComponent(".Trash").path,
            home.appendingPathComponent("Library/Keychains").path,
            home.appendingPathComponent("Library/Application Support/OmniDesk").path,
            home.appendingPathComponent("Library/Logs/OmniDesk").path
        ]

        for prefix in forbiddenPrefixes {
            let resolvedPrefix = (try? canonicalizeURL(URL(fileURLWithPath: prefix)))?.path ?? prefix
            if pathsEqualOrPrefix(path, prefix: prefix, caseSensitive: caseSensitive)
                || pathsEqualOrPrefix(path, prefix: resolvedPrefix, caseSensitive: caseSensitive) {
                return true
            }
        }
        return false
    }

    public static func isAppBundle(_ canonicalURL: URL) -> Bool {
        canonicalURL.pathExtension.lowercased() == "app"
    }

    public static func isInsideAppBundle(_ canonicalURL: URL) -> Bool {
        canonicalURL.deletingLastPathComponent().pathComponents.contains { component in
            component.lowercased().hasSuffix(".app")
        }
    }

    public static func isContained(_ candidate: URL, withinAnyOf roots: [URL]) -> Bool {
        let candidatePath = candidate.standardized.path
        return roots.contains { root in
            let rootPath = root.standardized.path
            let caseSensitive = isVolumeCaseSensitive(for: root)
            return pathsEqualOrPrefix(candidatePath, prefix: rootPath, caseSensitive: caseSensitive)
        }
    }

    private static func deduplicateCanonicalURLs(_ urls: [URL]) -> [URL] {
        var seen = Set<String>()
        var result: [URL] = []
        for url in urls {
            let canonical = (try? canonicalizeURL(url)) ?? url.standardized
            let caseSensitive = isVolumeCaseSensitive(for: canonical)
            let key = caseSensitive ? canonical.path : canonical.path.lowercased()
            if seen.insert(key).inserted {
                result.append(canonical)
            }
        }
        return result
    }

    private static func hasHiddenPathComponent(_ candidate: URL, relativeTo root: URL) -> Bool {
        let rootPrefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
        let caseSensitive = isVolumeCaseSensitive(for: root)
        let matchesPrefix = caseSensitive
            ? candidate.path.hasPrefix(rootPrefix)
            : candidate.path.lowercased().hasPrefix(rootPrefix.lowercased())
        let relative = matchesPrefix
            ? String(candidate.path.dropFirst(rootPrefix.count))
            : candidate.lastPathComponent
        return relative.split(separator: "/").contains { $0.hasPrefix(".") }
    }

    private static func normalizedExtensionFilter(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let cleaned = raw
            .trimmingCharacters(in: CharacterSet(charactersIn: ". \t\n\r"))
            .lowercased()
        return cleaned.isEmpty ? nil : cleaned
    }

    private static func matchesFilters(
        item: FinderFileMetadata,
        query: String?,
        extensionFilter: String?,
        categoryFilter: FinderFileCategory?,
        olderThanCutoff: Date?
    ) -> Bool {
        if let query, !query.isEmpty {
            let matchesName = item.name.localizedCaseInsensitiveContains(query)
            let matchesPath = item.path.localizedCaseInsensitiveContains(query)
            guard matchesName || matchesPath else { return false }
        }
        if let extensionFilter, !extensionFilter.isEmpty {
            guard !item.isDirectory && item.fileExtension.lowercased() == extensionFilter else {
                return false
            }
        }
        if let categoryFilter {
            guard !item.isDirectory && item.category == categoryFilter else {
                return false
            }
        }
        if let olderThanCutoff {
            guard let modDate = item.modifiedAt, modDate <= olderThanCutoff else {
                return false
            }
        }
        return true
    }

    public static func mapFileSystemError(_ error: Error, targetURL: URL) -> Error {
        if let connectorError = error as? ConnectorError {
            return connectorError
        }
        if isPermissionError(error) {
            return ConnectorError.permissionDenied(
                reason: "macOS denied access to '\(targetURL.path)'. Grant permission in System Settings → Privacy & Security → Files and Folders."
            )
        }
        if isNotFoundError(error) {
            return ConnectorError.targetNotFound(identifier: "Item not found at '\(targetURL.path)'.")
        }
        return ConnectorError.systemFailure(underlyingMessage: error.localizedDescription)
    }

    private static func isPermissionError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain &&
            (nsError.code == NSFileReadNoPermissionError || nsError.code == NSFileWriteNoPermissionError) {
            return true
        }
        if nsError.domain == NSPOSIXErrorDomain &&
            (nsError.code == Int(EACCES) || nsError.code == Int(EPERM)) {
            return true
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error {
            return isPermissionError(underlying)
        }
        return false
    }

    private static func isNotFoundError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSCocoaErrorDomain &&
            (nsError.code == NSFileNoSuchFileError || nsError.code == NSFileReadNoSuchFileError) {
            return true
        }
        if nsError.domain == NSPOSIXErrorDomain && nsError.code == Int(ENOENT) {
            return true
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error {
            return isNotFoundError(underlying)
        }
        return false
    }
}

/// Manages balanced `startAccessingSecurityScopedResource()` / `stopAccessingSecurityScopedResource()`
/// lifecycles and caches resolved custom folder URLs to avoid per-item bookmark resolution overhead.
private nonisolated final class SecurityScopedBookmarkTracker: @unchecked Sendable {
    static let shared = SecurityScopedBookmarkTracker()

    private let lock = NSLock()
    private var activeScopedByDefaults: [ObjectIdentifier: [String: URL]] = [:]
    private var cachedBookmarksByDefaults: [ObjectIdentifier: (raw: [Data], urls: [URL])] = [:]

    func resolveStoredURLs(userDefaults: UserDefaults) -> [URL] {
        let defaultsKey = ObjectIdentifier(userDefaults)
        let bookmarkItems = userDefaults.array(forKey: FinderFileService.customFolderBookmarksDefaultsKey) as? [Data] ?? []

        lock.lock()
        if bookmarkItems.isEmpty {
            let previous = activeScopedByDefaults.removeValue(forKey: defaultsKey) ?? [:]
            cachedBookmarksByDefaults.removeValue(forKey: defaultsKey)
            lock.unlock()
            for scopedURL in previous.values {
                scopedURL.stopAccessingSecurityScopedResource()
            }
            return []
        }

        if userDefaults === UserDefaults.standard,
           let cached = cachedBookmarksByDefaults[defaultsKey],
           cached.raw == bookmarkItems {
            lock.unlock()
            return cached.urls
        }
        lock.unlock()

        var resolvedEntries: [(key: String, canonical: URL, scopedURL: URL)] = []
        var refreshedBookmarks: [Data] = []
        var didRefreshAny = false
        var seenKeys = Set<String>()

        for data in bookmarkItems {
            var isStale = false
            let resolved: URL?
            if let scoped = try? URL(
                resolvingBookmarkData: data,
                options: .withSecurityScope,
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            ) {
                resolved = scoped
            } else if let plain = try? URL(
                resolvingBookmarkData: data,
                options: [],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            ) {
                resolved = plain
            } else {
                resolved = nil
            }

            guard let url = resolved else {
                didRefreshAny = true
                continue
            }

            let canonical = (try? FinderFileService.canonicalizeURL(url)) ?? url.standardized
            guard !FinderFileService.isForbiddenSystemPath(canonical)
                    && !FinderFileService.isAppBundle(canonical)
                    && !FinderFileService.isInsideAppBundle(canonical) else {
                didRefreshAny = true
                continue
            }

            let caseSensitive = FinderFileService.isVolumeCaseSensitive(for: canonical)
            let normalizedKey = caseSensitive ? canonical.path : canonical.path.lowercased()
            guard seenKeys.insert(normalizedKey).inserted else {
                didRefreshAny = true
                continue
            }

            resolvedEntries.append((key: normalizedKey, canonical: canonical, scopedURL: url))

            if isStale, let fresh = try? FinderFileService.createBookmarkData(for: canonical) {
                refreshedBookmarks.append(fresh)
                didRefreshAny = true
            } else {
                refreshedBookmarks.append(data)
            }
        }

        if didRefreshAny {
            userDefaults.set(refreshedBookmarks, forKey: FinderFileService.customFolderBookmarksDefaultsKey)
        }

        let finalURLs = resolvedEntries.map(\.canonical)
        let activeKeySet = Set(resolvedEntries.map(\.key))
        var urlsToStop: [URL] = []

        lock.lock()
        var currentActive = activeScopedByDefaults[defaultsKey] ?? [:]
        for (existingKey, existingURL) in currentActive where !activeKeySet.contains(existingKey) {
            urlsToStop.append(existingURL)
            currentActive.removeValue(forKey: existingKey)
        }
        for entry in resolvedEntries where currentActive[entry.key] == nil {
            _ = entry.scopedURL.startAccessingSecurityScopedResource()
            currentActive[entry.key] = entry.scopedURL
        }
        activeScopedByDefaults[defaultsKey] = currentActive

        if userDefaults === UserDefaults.standard {
            cachedBookmarksByDefaults[defaultsKey] = (raw: refreshedBookmarks, urls: finalURLs)
        }
        lock.unlock()

        for oldURL in urlsToStop {
            oldURL.stopAccessingSecurityScopedResource()
        }

        return finalURLs
    }
}
