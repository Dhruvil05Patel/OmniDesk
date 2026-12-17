//
//  AutomationModels.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 17/12/26.
//

import Foundation

/// Metadata describing an installed Apple Shortcut returned by `/usr/bin/shortcuts list`.
public nonisolated struct ShortcutDescriptor: Codable, Sendable, Equatable, Identifiable {
    public var id: String { identifier ?? name }
    public let name: String
    public let identifier: String?
    public let folderName: String?

    public init(
        name: String,
        identifier: String? = nil,
        folderName: String? = nil
    ) {
        self.name = name
        self.identifier = identifier
        self.folderName = folderName
    }
}

/// Structured output returned after executing an Apple Shortcut with a bounded timeout.
public nonisolated struct ShortcutExecutionResult: Codable, Sendable, Equatable {
    public let shortcutName: String
    public let durationMs: Double
    public let outputText: String?
    public let exitCode: Int32
    public let outputTruncated: Bool

    public init(
        shortcutName: String,
        durationMs: Double,
        outputText: String?,
        exitCode: Int32,
        outputTruncated: Bool = false
    ) {
        self.shortcutName = shortcutName
        self.durationMs = durationMs
        self.outputText = outputText
        self.exitCode = exitCode
        self.outputTruncated = outputTruncated
    }
}

/// Strategy used for organizing top-level files inside an allowlisted Finder directory.
public nonisolated enum FinderOrganizationStrategy: String, Codable, Sendable, CaseIterable, Equatable {
    case byType = "by_type"
    case byExtension = "by_extension"
    case byYearMonth = "by_year_month"
}

/// High-level semantic category assigned to a file when inspecting or organizing folders.
public nonisolated enum FinderFileCategory: String, Codable, Sendable, CaseIterable, Equatable {
    case documents = "Documents"
    case images = "Images"
    case videos = "Videos"
    case audio = "Audio"
    case archives = "Archives"
    case installers = "Installers"
    case code = "Code"
    case spreadsheetsAndSlides = "Spreadsheets & Presentations"
    case other = "Other"
}

/// Bounded file or directory metadata snapshot inside an allowlisted Finder folder.
public nonisolated struct FinderFileMetadata: Codable, Sendable, Equatable, Identifiable {
    public var id: String { path }
    public let name: String
    public let path: String
    public let sizeBytes: Int64
    public let isDirectory: Bool
    public let modifiedAt: Date?
    public let fileExtension: String
    public let category: FinderFileCategory

    public init(
        name: String,
        path: String,
        sizeBytes: Int64,
        isDirectory: Bool,
        modifiedAt: Date?,
        fileExtension: String,
        category: FinderFileCategory
    ) {
        self.name = name
        self.path = path
        self.sizeBytes = sizeBytes
        self.isDirectory = isDirectory
        self.modifiedAt = modifiedAt
        self.fileExtension = fileExtension
        self.category = category
    }
}

/// Category-level disk usage summary for an allowlisted Finder folder.
public nonisolated struct FinderDiskUsageSummary: Codable, Sendable, Equatable {
    public let directoryPath: String
    public let totalFiles: Int
    public let totalDirectories: Int
    public let totalBytes: Int64
    public let categoryBytes: [String: Int64]
    public let categoryCounts: [String: Int]
    public let scannedLimitReached: Bool

    public init(
        directoryPath: String,
        totalFiles: Int,
        totalDirectories: Int,
        totalBytes: Int64,
        categoryBytes: [String: Int64],
        categoryCounts: [String: Int],
        scannedLimitReached: Bool
    ) {
        self.directoryPath = directoryPath
        self.totalFiles = totalFiles
        self.totalDirectories = totalDirectories
        self.totalBytes = totalBytes
        self.categoryBytes = categoryBytes
        self.categoryCounts = categoryCounts
        self.scannedLimitReached = scannedLimitReached
    }
}

/// Represents a planned or executed collision-safe file move or rename.
public nonisolated struct FinderPlannedMove: Codable, Sendable, Equatable {
    public let sourcePath: String
    public let destinationPath: String
    public let category: String

    public init(
        sourcePath: String,
        destinationPath: String,
        category: String
    ) {
        self.sourcePath = sourcePath
        self.destinationPath = destinationPath
        self.category = category
    }
}

/// Supported read-only inspection modes for `finder_search_and_inspect`.
public nonisolated enum FinderInspectMode: String, Codable, Sendable, CaseIterable, Equatable {
    case search = "search"
    case listDirectory = "list_directory"
    case largestFiles = "largest_files"
    case staleFiles = "stale_files"
    case diskUsage = "disk_usage"
    case previewOrganize = "preview_organize"
}

/// Typed request payload for read-only Finder inspection and search operations.
public nonisolated struct FinderInspectRequest: Codable, Sendable, Equatable {
    public let mode: FinderInspectMode
    public let directory: String?
    public let query: String?
    public let fileExtension: String?
    public let category: FinderFileCategory?
    public let olderThanDays: Int?
    public let strategy: FinderOrganizationStrategy?
    public let includeHidden: Bool
    public let limit: Int

    public init(
        mode: FinderInspectMode,
        directory: String? = nil,
        query: String? = nil,
        fileExtension: String? = nil,
        category: FinderFileCategory? = nil,
        olderThanDays: Int? = nil,
        strategy: FinderOrganizationStrategy? = nil,
        includeHidden: Bool = false,
        limit: Int = 25
    ) {
        self.mode = mode
        self.directory = directory
        self.query = query
        self.fileExtension = fileExtension
        self.category = category
        self.olderThanDays = olderThanDays
        self.strategy = strategy
        self.includeHidden = includeHidden
        self.limit = limit
    }
}

/// Structured result returned by `FinderFileAutomating.searchAndInspect(request:)`.
public nonisolated struct FinderInspectResult: Codable, Sendable, Equatable {
    public let mode: FinderInspectMode
    public let directoryPath: String
    public let items: [FinderFileMetadata]
    public let plannedMoves: [FinderPlannedMove]
    public let diskUsage: FinderDiskUsageSummary?
    public let usedSpotlight: Bool
    public let truncated: Bool
    public let scannedCount: Int

    public init(
        mode: FinderInspectMode,
        directoryPath: String,
        items: [FinderFileMetadata] = [],
        plannedMoves: [FinderPlannedMove] = [],
        diskUsage: FinderDiskUsageSummary? = nil,
        usedSpotlight: Bool = false,
        truncated: Bool = false,
        scannedCount: Int = 0
    ) {
        self.mode = mode
        self.directoryPath = directoryPath
        self.items = items
        self.plannedMoves = plannedMoves
        self.diskUsage = diskUsage
        self.usedSpotlight = usedSpotlight
        self.truncated = truncated
        self.scannedCount = scannedCount
    }
}

/// Abstraction over local macOS CLI subprocess execution with an enforced timeout ceiling.
public nonisolated protocol TimeoutCommandRunning: Sendable {
    func run(
        executablePath: String,
        arguments: [String],
        timeoutSeconds: TimeInterval,
        toolNameForError: String
    ) throws -> (exitCode: Int32, stdout: String, stderr: String)
}

/// Abstraction over Apple Shortcuts discovery, execution, and UI viewing (`/usr/bin/shortcuts`).
public nonisolated protocol ShortcutsExecuting: Sendable {
    func listShortcuts(
        folderName: String?,
        includeFolders: Bool
    ) throws -> (shortcuts: [ShortcutDescriptor], folders: [String])

    func runShortcut(
        nameOrIdentifier: String,
        inputText: String?,
        inputPaths: [String],
        outputTypeUTI: String?,
        timeoutSeconds: TimeInterval
    ) throws -> ShortcutExecutionResult

    func viewShortcut(nameOrIdentifier: String) throws
}

/// Abstraction over symlink-jailed macOS Finder search, inspection, organization, and Trash operations.
public nonisolated protocol FinderFileAutomating: Sendable {
    func allowedRootURLs() -> [URL]
    func resolveValidatedURL(_ rawPath: String) throws -> URL
    func searchAndInspect(request: FinderInspectRequest) throws -> FinderInspectResult
    func previewOrganization(
        directory: String,
        strategy: FinderOrganizationStrategy,
        includeHidden: Bool,
        limit: Int
    ) throws -> [FinderPlannedMove]
    func organizeDirectory(
        directory: String,
        strategy: FinderOrganizationStrategy,
        includeHidden: Bool,
        maxMoves: Int
    ) throws -> [FinderPlannedMove]
    func moveFiles(paths: [String], destinationDirectory: String) throws -> [FinderPlannedMove]
    func batchRename(
        paths: [String],
        findText: String?,
        replaceText: String?,
        prefix: String?,
        suffix: String?
    ) throws -> [FinderPlannedMove]
    func createFolder(directory: String, folderName: String) throws -> URL
    func trashFiles(paths: [String]) throws -> [(originalPath: String, trashedPath: String?)]
    func revealInFinder(paths: [String]) throws -> Int
}
