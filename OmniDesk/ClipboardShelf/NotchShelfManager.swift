//
//  NotchShelfManager.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 16/12/26.
//

import Foundation
import AppKit
import Combine

/// Manages staged files and materialized drop snippets for the optional Dynamic Island Notch Drop Shelf.
@MainActor
public final class NotchShelfManager: ObservableObject {

    public static let shared = NotchShelfManager()

    public static var defaultTemporaryCacheDirectoryURL: URL {
        let cachesBase = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library", isDirectory: true)
                .appendingPathComponent("Caches", isDirectory: true)
        return cachesBase
            .appendingPathComponent("OmniDesk", isDirectory: true)
            .appendingPathComponent("NotchShelf", isDirectory: true)
    }

    @Published public private(set) var items: [NotchShelfItem] = []
    @Published public private(set) var lastShelfFeedback: String?

    public let temporaryCacheDirectoryURL: URL
    public let maxItems: Int
    private let clock: @Sendable () -> Date

    public init(
        temporaryCacheDirectoryURL: URL? = nil,
        maxItems: Int = 30,
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.temporaryCacheDirectoryURL = (temporaryCacheDirectoryURL ?? Self.defaultTemporaryCacheDirectoryURL).standardizedFileURL
        self.maxItems = max(1, maxItems)
        self.clock = clock
    }

    /// Returns file URLs for staged items that still exist on disk.
    public var existingFileURLs: [URL] {
        items.compactMap { item in
            let path = item.fileURL.path
            return FileManager.default.fileExists(atPath: path) ? item.fileURL : nil
        }
    }

    // MARK: - Staging Operations

    /// Stages local Finder file URLs by reference without copying user source files.
    @discardableResult
    public func addFileURLs(_ urls: [URL]) -> [NotchShelfItem] {
        var addedOrUpdated: [NotchShelfItem] = []
        let now = clock()

        for rawURL in urls {
            guard rawURL.isFileURL else { continue }
            let standardized = rawURL.standardizedFileURL
            let path = standardized.path
            guard !path.isEmpty, FileManager.default.fileExists(atPath: path) else {
                continue
            }

            if let existingIndex = items.firstIndex(where: { $0.standardizedPath == path }) {
                let existing = items.remove(at: existingIndex)
                let refreshed = NotchShelfItem(
                    id: existing.id,
                    displayName: existing.displayName,
                    fileURL: existing.fileURL,
                    isTemporaryMaterializedFile: existing.isTemporaryMaterializedFile,
                    fileSizeBytes: Self.resolveFileSizeBytes(at: standardized),
                    addedAt: now,
                    kindBadge: existing.kindBadge,
                    sourceURLString: existing.sourceURLString
                )
                items.insert(refreshed, at: 0)
                addedOrUpdated.append(refreshed)
                continue
            }

            let displayName = standardized.lastPathComponent.isEmpty ? standardized.path : standardized.lastPathComponent
            let badge = Self.resolveKindBadge(for: standardized)
            let sizeBytes = Self.resolveFileSizeBytes(at: standardized)
            let isManagedTemp = path.hasPrefix(temporaryCacheDirectoryURL.path + "/")
            let item = NotchShelfItem(
                displayName: displayName,
                fileURL: standardized,
                isTemporaryMaterializedFile: isManagedTemp,
                fileSizeBytes: sizeBytes,
                addedAt: now,
                kindBadge: badge,
                sourceURLString: nil
            )
            items.insert(item, at: 0)
            addedOrUpdated.append(item)
        }

        evictOverflowIfNeeded()
        if !addedOrUpdated.isEmpty {
            let count = addedOrUpdated.count
            showFeedback(count == 1 ? "Staged \(addedOrUpdated[0].displayName)" : "Staged \(count) files")
        }
        return addedOrUpdated
    }

    /// Stages a dropped URL (either referencing a local file URL or materializing a temporary `.webloc` file).
    @discardableResult
    public func addDroppedURL(_ url: URL) -> NotchShelfItem? {
        if url.isFileURL {
            return addFileURLs([url]).first
        }

        guard let scheme = url.scheme?.lowercased(),
              ["http", "https", "mailto"].contains(scheme),
              !url.absoluteString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }

        if let existingIndex = items.firstIndex(where: { $0.sourceURLString == url.absoluteString }) {
            let existing = items.remove(at: existingIndex)
            let refreshed = NotchShelfItem(
                id: existing.id,
                displayName: existing.displayName,
                fileURL: existing.fileURL,
                isTemporaryMaterializedFile: existing.isTemporaryMaterializedFile,
                fileSizeBytes: existing.fileSizeBytes,
                addedAt: clock(),
                kindBadge: existing.kindBadge,
                sourceURLString: existing.sourceURLString
            )
            items.insert(refreshed, at: 0)
            showFeedback("Staged \(refreshed.displayName)")
            return refreshed
        }

        let hostLabel = url.host?.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawLabel = (hostLabel?.isEmpty == false ? hostLabel : nil) ?? "Web Link"
        let sanitizedBase = Self.sanitizeFilenameComponent(rawLabel, fallback: "Link")
        let plistDict: [String: String] = ["URL": url.absoluteString]

        guard let plistData = try? PropertyListSerialization.data(
            fromPropertyList: plistDict,
            format: .xml,
            options: 0
        ) else {
            return nil
        }

        guard let cacheURL = writeMaterializedCacheFile(
            data: plistData,
            baseName: sanitizedBase,
            fileExtension: "webloc"
        ) else {
            return nil
        }

        let item = NotchShelfItem(
            displayName: rawLabel,
            fileURL: cacheURL,
            isTemporaryMaterializedFile: true,
            fileSizeBytes: Int64(plistData.count),
            addedAt: clock(),
            kindBadge: "Link",
            sourceURLString: url.absoluteString
        )
        items.insert(item, at: 0)
        evictOverflowIfNeeded()
        showFeedback("Staged \(item.displayName)")
        return item
    }

    /// Materializes a raw dropped text snippet into a managed `.txt` cache file for drag-out.
    @discardableResult
    public func addDroppedText(_ text: String, suggestedName: String? = nil) -> NotchShelfItem? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }

        let boundedText = SystemPasteboardObserver.boundedUTF8String(trimmed, maxBytes: 250_000)
        guard let data = boundedText.data(using: .utf8), !data.isEmpty else {
            return nil
        }

        let firstLine = boundedText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? "Snippet"
        let displayCandidate = (suggestedName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? (suggestedName ?? "Snippet")
            : String(firstLine.prefix(28))
        let displayName = displayCandidate.isEmpty ? "Text Snippet" : displayCandidate
        let sanitizedBase = Self.sanitizeFilenameComponent(displayName, fallback: "Snippet")

        guard let cacheURL = writeMaterializedCacheFile(
            data: data,
            baseName: sanitizedBase,
            fileExtension: "txt"
        ) else {
            return nil
        }

        let item = NotchShelfItem(
            displayName: "\(displayName).txt",
            fileURL: cacheURL,
            isTemporaryMaterializedFile: true,
            fileSizeBytes: Int64(data.count),
            addedAt: clock(),
            kindBadge: "Text",
            sourceURLString: nil
        )
        items.insert(item, at: 0)
        evictOverflowIfNeeded()
        showFeedback("Staged text snippet")
        return item
    }

    /// Materializes dropped PNG or TIFF image bytes into a managed `.png` cache file for drag-out.
    @discardableResult
    public func addDroppedImageData(
        _ data: Data,
        formatExtension: String = "png",
        suggestedName: String? = nil
    ) -> NotchShelfItem? {
        guard !data.isEmpty else {
            return nil
        }

        let normalizedExt = formatExtension
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let finalData: Data
        let finalExtension: String

        if normalizedExt == "png" && Self.hasPNGSignature(data) {
            finalData = data
            finalExtension = "png"
        } else if let convertedPNG = SystemPasteboardObserver.downscaledPNGData(from: data, maxBytes: 8_000_000) {
            finalData = convertedPNG
            finalExtension = "png"
        } else if normalizedExt == "png" {
            finalData = data
            finalExtension = "png"
        } else {
            finalData = data
            finalExtension = Self.sanitizeFilenameComponent(normalizedExt, fallback: "png")
        }

        let baseLabel = (suggestedName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? (suggestedName ?? "Dropped Image")
            : "Dropped Image"
        let sanitizedBase = Self.sanitizeFilenameComponent(baseLabel, fallback: "Image")

        guard let cacheURL = writeMaterializedCacheFile(
            data: finalData,
            baseName: sanitizedBase,
            fileExtension: finalExtension
        ) else {
            return nil
        }

        let item = NotchShelfItem(
            displayName: "\(sanitizedBase).\(finalExtension)",
            fileURL: cacheURL,
            isTemporaryMaterializedFile: true,
            fileSizeBytes: Int64(finalData.count),
            addedAt: clock(),
            kindBadge: "Image",
            sourceURLString: nil
        )
        items.insert(item, at: 0)
        evictOverflowIfNeeded()
        showFeedback("Staged image")
        return item
    }

    // MARK: - Maintenance, Removal & Finder Reveal

    /// Removes staged shelf items whose underlying files no longer exist on disk.
    @discardableResult
    public func pruneMissingFiles() -> Int {
        let beforeCount = items.count
        items.removeAll { item in
            !FileManager.default.fileExists(atPath: item.fileURL.path)
        }
        return beforeCount - items.count
    }

    @discardableResult
    public func remove(id: UUID) -> Bool {
        guard let index = items.firstIndex(where: { $0.id == id }) else {
            return false
        }
        let removed = items.remove(at: index)
        deleteManagedTemporaryFileIfNeeded(for: removed)
        showFeedback("Removed \(removed.displayName)")
        return true
    }

    public func clear() {
        let removed = items
        items.removeAll()
        for item in removed {
            deleteManagedTemporaryFileIfNeeded(for: item)
        }
        showFeedback("Cleared shelf")
    }

    @discardableResult
    public func revealInFinder(id: UUID) -> Bool {
        guard let item = items.first(where: { $0.id == id }),
              FileManager.default.fileExists(atPath: item.fileURL.path) else {
            return false
        }
        NSWorkspace.shared.activateFileViewerSelecting([item.fileURL])
        return true
    }

    public func resolveItem(id: UUID? = nil, query: String? = nil) -> NotchShelfItem? {
        if let id {
            return items.first(where: { $0.id == id })
        }
        let trimmedQuery = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmedQuery.isEmpty {
            return items.first(where: {
                $0.displayName.localizedCaseInsensitiveContains(trimmedQuery)
                    || $0.fileURL.path.localizedCaseInsensitiveContains(trimmedQuery)
            })
        }
        return items.count == 1 ? items.first : nil
    }

    // MARK: - Private Helpers

    private func writeMaterializedCacheFile(
        data: Data,
        baseName: String,
        fileExtension: String
    ) -> URL? {
        do {
            try FileManager.default.createDirectory(at: temporaryCacheDirectoryURL, withIntermediateDirectories: true)
            let shortUUID = String(UUID().uuidString.prefix(8))
            let safeExt = Self.sanitizeFilenameComponent(fileExtension, fallback: "dat")
            let filename = "\(shortUUID)_\(baseName).\(safeExt)"
            let targetURL = temporaryCacheDirectoryURL.appendingPathComponent(filename, isDirectory: false).standardizedFileURL
            try data.write(to: targetURL, options: [.atomic])
            return targetURL
        } catch {
            print("⚠️ [NotchShelfManager] Failed to materialize drop cache file: \(error.localizedDescription)")
            return nil
        }
    }

    private func deleteManagedTemporaryFileIfNeeded(for item: NotchShelfItem) {
        guard item.isTemporaryMaterializedFile else { return }
        let cacheRootPath = temporaryCacheDirectoryURL.standardizedFileURL.path
        let itemPath = item.fileURL.standardizedFileURL.path
        // Safety guard: never remove files outside our managed NotchShelf cache directory
        guard itemPath.hasPrefix(cacheRootPath + "/") || itemPath == cacheRootPath else {
            return
        }
        if FileManager.default.fileExists(atPath: itemPath) {
            try? FileManager.default.removeItem(at: item.fileURL)
        }
    }

    private func evictOverflowIfNeeded() {
        while items.count > maxItems {
            let evicted = items.removeLast()
            deleteManagedTemporaryFileIfNeeded(for: evicted)
        }
    }

    private func showFeedback(_ message: String) {
        lastShelfFeedback = message
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard let self, self.lastShelfFeedback == message else { return }
            self.lastShelfFeedback = nil
        }
    }

    private nonisolated static func resolveFileSizeBytes(at url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
        if values?.isDirectory == true {
            return 0
        }
        return Int64(values?.fileSize ?? 0)
    }

    private nonisolated static func resolveKindBadge(for url: URL) -> String {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isApplicationKey])
        if values?.isApplication == true || url.pathExtension.lowercased() == "app" {
            return "App"
        }
        if values?.isDirectory == true {
            return "Folder"
        }
        let ext = url.pathExtension.trimmingCharacters(in: .whitespacesAndNewlines)
        if ext.isEmpty {
            return "File"
        }
        return ext.uppercased()
    }

    private nonisolated static func hasPNGSignature(_ data: Data) -> Bool {
        let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        return data.count >= signature.count && data.prefix(signature.count).elementsEqual(signature)
    }

    public nonisolated static func sanitizeFilenameComponent(_ raw: String, fallback: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_ "))
        let filteredScalars = raw.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let collapsed = String(filteredScalars)
            .replacingOccurrences(of: "..", with: "_")
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: "_")
            .trimmingCharacters(in: CharacterSet(charactersIn: "._-"))

        let bounded = String(collapsed.prefix(40))
        return bounded.isEmpty ? fallback : bounded
    }
}
