//
//  FinderFileConnector.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 17/12/26.
//

import Foundation

/// Native Finder & File Automation Connector (`com.omnidesk.files`).
/// Exposes read-only Spotlight/directory inspection (`finder_search_and_inspect`),
/// reversible organization/moves/renames/reveals (`finder_organize_or_move`),
/// and destructive Trash-only removal (`finder_trash_files`) inside allowlisted folders.
public final class FinderFileConnector: Connector, @unchecked Sendable {

    public static let connectorId = "com.omnidesk.files"

    public let id: String = FinderFileConnector.connectorId
    public let displayName: String = "Finder & Files"
    public let connectorDescription: String = "Search allowlisted Finder folders via Spotlight, inspect large/stale files and disk usage, organize files safely, and move items to Trash."

    private let fileService: any FinderFileAutomating
    private let includeHiddenProvider: @Sendable () -> Bool

    public init(
        fileService: (any FinderFileAutomating)? = nil,
        includeHiddenProvider: @escaping @Sendable () -> Bool = { false }
    ) {
        self.includeHiddenProvider = includeHiddenProvider
        self.fileService = fileService ?? FinderFileService(includeHiddenProvider: includeHiddenProvider)
    }

    public var tools: [ToolDefinition] {
        [
            ToolDefinition(
                name: "finder_search_and_inspect",
                description: "Searches or inspects allowlisted Finder folders (Downloads, Desktop, Documents, and custom folders) with Spotlight and directory analytics.",
                riskLevel: .safeReadOnly,
                parameters: ToolParameterSchema(
                    description: "Finder search and inspection criteria",
                    properties: [
                        "mode": ToolProperty(
                            type: "string",
                            description: "Inspection mode: 'search', 'list_directory', 'largest_files', 'stale_files', 'disk_usage', or 'preview_organize'."
                        ),
                        "directory": ToolProperty(
                            type: "string",
                            description: "Target folder alias ('downloads', 'desktop', 'documents') or validated path (default: 'downloads')."
                        ),
                        "query": ToolProperty(
                            type: "string",
                            description: "Filename or content search keyword for 'search' mode."
                        ),
                        "extension": ToolProperty(
                            type: "string",
                            description: "Optional file extension filter without dot (e.g. 'pdf', 'dmg')."
                        ),
                        "category": ToolProperty(
                            type: "string",
                            description: "Optional category filter: 'Documents', 'Images', 'Videos', 'Audio', 'Archives', 'Installers', 'Code', 'Spreadsheets & Presentations', or 'Other'."
                        ),
                        "older_than_days": ToolProperty(
                            type: "integer",
                            description: "Age threshold in days for 'stale_files' (default: 30)."
                        ),
                        "strategy": ToolProperty(
                            type: "string",
                            description: "Organization strategy for 'preview_organize': 'by_type', 'by_extension', or 'by_year_month'."
                        ),
                        "include_hidden": ToolProperty(
                            type: "boolean",
                            description: "Include dotfiles (default from Settings)."
                        ),
                        "limit": ToolProperty(
                            type: "integer",
                            description: "Maximum items to return from 1 to 40 (default: 25)."
                        )
                    ],
                    required: ["mode"]
                )
            ),
            ToolDefinition(
                name: "finder_organize_or_move",
                description: "Organizes a folder, moves files, batch-renames items, creates folders, or reveals items in Finder without overwriting existing files.",
                riskLevel: .reversibleWrite,
                parameters: ToolParameterSchema(
                    description: "Finder organization or file action parameters",
                    properties: [
                        "action": ToolProperty(
                            type: "string",
                            description: "Action: 'organize_directory', 'move_files', 'batch_rename', 'create_folder', or 'reveal_in_finder'."
                        ),
                        "directory": ToolProperty(
                            type: "string",
                            description: "Target folder alias ('downloads', 'desktop', 'documents') or validated path for 'organize_directory' or 'create_folder'."
                        ),
                        "strategy": ToolProperty(
                            type: "string",
                            description: "Organization strategy for 'organize_directory': 'by_type', 'by_extension', or 'by_year_month' (default: 'by_type')."
                        ),
                        "paths": ToolProperty(
                            type: "array",
                            description: "File or folder paths for 'move_files', 'batch_rename', or 'reveal_in_finder'.",
                            items: ["type": "string"]
                        ),
                        "destination_directory": ToolProperty(
                            type: "string",
                            description: "Destination folder path or alias for 'move_files'."
                        ),
                        "folder_name": ToolProperty(
                            type: "string",
                            description: "New folder name for 'create_folder'."
                        ),
                        "find_text": ToolProperty(
                            type: "string",
                            description: "Substring to find inside filename stems for 'batch_rename'."
                        ),
                        "replace_text": ToolProperty(
                            type: "string",
                            description: "Replacement substring for 'batch_rename'."
                        ),
                        "prefix": ToolProperty(
                            type: "string",
                            description: "Optional filename prefix for 'batch_rename'."
                        ),
                        "suffix": ToolProperty(
                            type: "string",
                            description: "Optional filename suffix inserted before extension for 'batch_rename'."
                        ),
                        "max_moves": ToolProperty(
                            type: "integer",
                            description: "Maximum files to move in 'organize_directory' from 1 to 50 (default: 50)."
                        )
                    ],
                    required: ["action"]
                )
            ),
            ToolDefinition(
                name: "finder_trash_files",
                description: "Moves allowlisted files or folders reversibly to the macOS Finder Trash (never permanently deletes).",
                riskLevel: .destructiveOrOutbound,
                parameters: ToolParameterSchema(
                    description: "Files or folders to move to Finder Trash",
                    properties: [
                        "paths": ToolProperty(
                            type: "array",
                            description: "Paths inside allowlisted Finder folders to move to Trash.",
                            items: ["type": "string"]
                        )
                    ],
                    required: ["paths"]
                )
            )
        ]
    }

    // MARK: - Permissions

    public func checkPermissionState() async -> ConnectorPermissionStatus {
        let service = self.fileService
        return await Task.detached(priority: .userInitiated) {
            let roots = service.allowedRootURLs()
            guard !roots.isEmpty else { return .denied }

            var anyCheckedRootDenied = false
            for root in roots {
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue else {
                    continue
                }
                do {
                    _ = try FileManager.default.contentsOfDirectory(atPath: root.path)
                    return .authorized
                } catch {
                    let mapped = FinderFileService.mapFileSystemError(error, targetURL: root)
                    if case ConnectorError.permissionDenied = mapped {
                        anyCheckedRootDenied = true
                    }
                }
            }
            return anyCheckedRootDenied ? .denied : .notDetermined
        }.value
    }

    public func requestPermissions() async -> Bool {
        await checkPermissionState() == .authorized
    }

    // MARK: - Tool Dispatcher

    public func execute(toolName: String, arguments: [String: Any]) async throws -> ToolResult {
        switch toolName {
        case "finder_search_and_inspect":
            return try await handleSearchAndInspect(arguments: arguments)
        case "finder_organize_or_move":
            return try await handleOrganizeOrMove(arguments: arguments)
        case "finder_trash_files":
            return try await handleTrashFiles(arguments: arguments)
        default:
            throw ConnectorError.targetNotFound(identifier: "Tool '\(toolName)' not found on \(displayName)")
        }
    }

    // MARK: - Handlers

    private func handleSearchAndInspect(arguments: [String: Any]) async throws -> ToolResult {
        guard let rawMode = (arguments["mode"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
              !rawMode.isEmpty else {
            throw ConnectorError.invalidArguments(details: "'mode' is required for finder_search_and_inspect.")
        }
        guard let mode = FinderInspectMode(rawValue: rawMode) else {
            throw ConnectorError.invalidArguments(
                details: "Unsupported finder_search_and_inspect mode '\(rawMode)'. Expected 'search', 'list_directory', 'largest_files', 'stale_files', 'disk_usage', or 'preview_organize'."
            )
        }

        let directory = (arguments["directory"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let query = (arguments["query"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let fileExtension = (arguments["extension"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

        let category: FinderFileCategory?
        if let rawCategory = (arguments["category"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !rawCategory.isEmpty {
            guard let parsed = Self.parseCategory(rawCategory) else {
                throw ConnectorError.invalidArguments(details: "Unsupported category '\(rawCategory)'.")
            }
            category = parsed
        } else {
            category = nil
        }

        let strategy: FinderOrganizationStrategy?
        if let rawStrategy = (arguments["strategy"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
           !rawStrategy.isEmpty {
            guard let parsed = FinderOrganizationStrategy(rawValue: rawStrategy) else {
                throw ConnectorError.invalidArguments(
                    details: "Unsupported strategy '\(rawStrategy)'. Expected 'by_type', 'by_extension', or 'by_year_month'."
                )
            }
            strategy = parsed
        } else {
            strategy = nil
        }

        let olderThanDays = Self.extractInt(from: arguments["older_than_days"])
        let includeHidden = Self.extractBool(from: arguments["include_hidden"]) ?? includeHiddenProvider()
        let limit = min(max(1, Self.extractInt(from: arguments["limit"]) ?? 25), FinderFileService.maxReturnedItemsLimit)

        let request = FinderInspectRequest(
            mode: mode,
            directory: (directory?.isEmpty == false) ? directory : nil,
            query: (query?.isEmpty == false) ? query : nil,
            fileExtension: (fileExtension?.isEmpty == false) ? fileExtension : nil,
            category: category,
            olderThanDays: olderThanDays,
            strategy: strategy,
            includeHidden: includeHidden,
            limit: limit
        )

        let service = self.fileService
        let result = try await Task.detached(priority: .userInitiated) {
            try service.searchAndInspect(request: request)
        }.value

        var data: [String: AnyCodableValue] = [
            "mode": .string(result.mode.rawValue),
            "directory": .string(Self.escapeDelimiters(result.directoryPath)),
            "used_spotlight": .bool(result.usedSpotlight),
            "truncated": .bool(result.truncated),
            "scanned_count": .int(result.scannedCount),
            "items": .array(result.items.map(Self.serializeMetadata)),
            "count": .int(result.mode == .previewOrganize ? result.plannedMoves.count : result.items.count)
        ]

        if result.mode == .previewOrganize {
            data["planned_moves"] = .array(result.plannedMoves.map(Self.serializeMove))
        }
        if let usage = result.diskUsage {
            data["disk_usage"] = Self.serializeDiskUsage(usage)
        }

        let message = Self.formatInspectSummary(result: result, strategy: strategy ?? .byType, olderThanDays: olderThanDays ?? 30)
        return .success(data: data, message: Self.escapeDelimiters(message))
    }

    private func handleOrganizeOrMove(arguments: [String: Any]) async throws -> ToolResult {
        guard let rawAction = (arguments["action"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
              !rawAction.isEmpty else {
            throw ConnectorError.invalidArguments(details: "'action' is required for finder_organize_or_move.")
        }

        let service = self.fileService

        switch rawAction {
        case "organize_directory":
            let dir = (arguments["directory"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedDir = (dir?.isEmpty == false ? dir : nil) ?? "downloads"
            let rawStrategy = (arguments["strategy"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            let strategy: FinderOrganizationStrategy
            if let rawStrategy, !rawStrategy.isEmpty {
                guard let parsed = FinderOrganizationStrategy(rawValue: rawStrategy) else {
                    throw ConnectorError.invalidArguments(
                        details: "Unsupported strategy '\(rawStrategy)'. Expected 'by_type', 'by_extension', or 'by_year_month'."
                    )
                }
                strategy = parsed
            } else {
                strategy = .byType
            }

            let includeHidden = Self.extractBool(from: arguments["include_hidden"]) ?? includeHiddenProvider()
            let maxMoves = min(max(1, Self.extractInt(from: arguments["max_moves"]) ?? 50), FinderFileService.maxBatchMutationLimit)

            let moves = try await Task.detached(priority: .userInitiated) {
                try service.organizeDirectory(
                    directory: resolvedDir,
                    strategy: strategy,
                    includeHidden: includeHidden,
                    maxMoves: maxMoves
                )
            }.value

            let message = moves.isEmpty
                ? "No top-level unorganized files needed moving in '\(resolvedDir)'."
                : "Organized \(moves.count) file(s) in '\(resolvedDir)' using '\(strategy.rawValue)'."

            return .success(
                data: [
                    "action": .string("organize_directory"),
                    "directory": .string(Self.escapeDelimiters(resolvedDir)),
                    "strategy": .string(strategy.rawValue),
                    "count": .int(moves.count),
                    "moves": .array(moves.map(Self.serializeMove))
                ],
                message: Self.escapeDelimiters(message)
            )

        case "move_files":
            let paths = Self.extractStringArray(from: arguments["paths"])
            guard let destination = (arguments["destination_directory"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                  !destination.isEmpty else {
                throw ConnectorError.invalidArguments(details: "'destination_directory' is required for move_files.")
            }

            let moves = try await Task.detached(priority: .userInitiated) {
                try service.moveFiles(paths: paths, destinationDirectory: destination)
            }.value

            return .success(
                data: [
                    "action": .string("move_files"),
                    "destination_directory": .string(Self.escapeDelimiters(destination)),
                    "count": .int(moves.count),
                    "moves": .array(moves.map(Self.serializeMove))
                ],
                message: Self.escapeDelimiters("Moved \(moves.count) item(s) to '\(destination)'.")
            )

        case "batch_rename":
            let paths = Self.extractStringArray(from: arguments["paths"])
            let findText = arguments["find_text"] as? String
            let replaceText = arguments["replace_text"] as? String
            let prefix = arguments["prefix"] as? String
            let suffix = arguments["suffix"] as? String

            let moves = try await Task.detached(priority: .userInitiated) {
                try service.batchRename(
                    paths: paths,
                    findText: findText,
                    replaceText: replaceText,
                    prefix: prefix,
                    suffix: suffix
                )
            }.value

            return .success(
                data: [
                    "action": .string("batch_rename"),
                    "count": .int(moves.count),
                    "moves": .array(moves.map(Self.serializeMove))
                ],
                message: Self.escapeDelimiters("Renamed \(moves.count) item(s) safely.")
            )

        case "create_folder":
            let dir = (arguments["directory"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedDir = (dir?.isEmpty == false ? dir : nil) ?? "downloads"
            guard let folderName = (arguments["folder_name"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                  !folderName.isEmpty else {
                throw ConnectorError.invalidArguments(details: "'folder_name' is required for create_folder.")
            }

            let createdURL = try await Task.detached(priority: .userInitiated) {
                try service.createFolder(directory: resolvedDir, folderName: folderName)
            }.value

            return .success(
                data: [
                    "action": .string("create_folder"),
                    "created_folder_path": .string(Self.escapeDelimiters(createdURL.path)),
                    "folder_name": .string(Self.escapeDelimiters(createdURL.lastPathComponent))
                ],
                message: Self.escapeDelimiters("Created folder '\(createdURL.lastPathComponent)' at '\(createdURL.path)'.")
            )

        case "reveal_in_finder":
            let paths = Self.extractStringArray(from: arguments["paths"])
            let count = try await Task.detached(priority: .userInitiated) {
                try service.revealInFinder(paths: paths)
            }.value

            return .success(
                data: [
                    "action": .string("reveal_in_finder"),
                    "count": .int(count),
                    "paths": .array(paths.map { .string(Self.escapeDelimiters($0)) })
                ],
                message: Self.escapeDelimiters("Revealed \(count) item(s) in Finder.")
            )

        default:
            throw ConnectorError.invalidArguments(
                details: "Unsupported finder_organize_or_move action '\(rawAction)'. Expected 'organize_directory', 'move_files', 'batch_rename', 'create_folder', or 'reveal_in_finder'."
            )
        }
    }

    private func handleTrashFiles(arguments: [String: Any]) async throws -> ToolResult {
        let paths = Self.extractStringArray(from: arguments["paths"])
        let service = self.fileService

        let trashed = try await Task.detached(priority: .userInitiated) {
            try service.trashFiles(paths: paths)
        }.value

        let serialized: [AnyCodableValue] = trashed.map { entry in
            var dict: [String: AnyCodableValue] = [
                "original_path": .string(Self.escapeDelimiters(entry.originalPath))
            ]
            if let trashedPath = entry.trashedPath {
                dict["trashed_path"] = .string(Self.escapeDelimiters(trashedPath))
            } else {
                dict["trashed_path"] = .null
            }
            return .dictionary(dict)
        }

        return .success(
            data: [
                "count": .int(trashed.count),
                "trashed": .array(serialized)
            ],
            message: Self.escapeDelimiters("Moved \(trashed.count) item(s) to Finder Trash (recoverable).")
        )
    }

    // MARK: - Formatting & Parsing Helpers

    private nonisolated static func serializeMetadata(_ item: FinderFileMetadata) -> AnyCodableValue {
        let formatter = ISO8601DateFormatter()
        var dict: [String: AnyCodableValue] = [
            "name": .string(escapeDelimiters(item.name)),
            "path": .string(escapeDelimiters(item.path)),
            "size_bytes": .int(Int(min(item.sizeBytes, Int64(Int.max)))),
            "formatted_size": .string(ByteCountFormatter.string(fromByteCount: item.sizeBytes, countStyle: .file)),
            "is_directory": .bool(item.isDirectory),
            "extension": .string(item.fileExtension),
            "category": .string(item.category.rawValue)
        ]
        if let modifiedAt = item.modifiedAt {
            dict["modified_iso"] = .string(formatter.string(from: modifiedAt))
        }
        return .dictionary(dict)
    }

    private nonisolated static func serializeMove(_ move: FinderPlannedMove) -> AnyCodableValue {
        .dictionary([
            "source_path": .string(escapeDelimiters(move.sourcePath)),
            "destination_path": .string(escapeDelimiters(move.destinationPath)),
            "category": .string(escapeDelimiters(move.category))
        ])
    }

    private nonisolated static func serializeDiskUsage(_ usage: FinderDiskUsageSummary) -> AnyCodableValue {
        .dictionary([
            "directory": .string(escapeDelimiters(usage.directoryPath)),
            "total_files": .int(usage.totalFiles),
            "total_directories": .int(usage.totalDirectories),
            "total_bytes": .int(Int(min(usage.totalBytes, Int64(Int.max)))),
            "formatted_total_size": .string(ByteCountFormatter.string(fromByteCount: usage.totalBytes, countStyle: .file)),
            "category_bytes": .dictionary(usage.categoryBytes.mapValues { .int(Int(min($0, Int64(Int.max)))) }),
            "category_counts": .dictionary(usage.categoryCounts.mapValues { .int($0) }),
            "scanned_limit_reached": .bool(usage.scannedLimitReached)
        ])
    }

    private nonisolated static func formatInspectSummary(
        result: FinderInspectResult,
        strategy: FinderOrganizationStrategy,
        olderThanDays: Int
    ) -> String {
        let dirName = URL(fileURLWithPath: result.directoryPath).lastPathComponent
        switch result.mode {
        case .search:
            let engine = result.usedSpotlight ? "Spotlight" : "file scan"
            return result.items.isEmpty
                ? "No matching files found in '\(dirName)' via \(engine)."
                : "Found \(result.items.count) matching file(s) in '\(dirName)' via \(engine)."
        case .listDirectory:
            return result.items.isEmpty
                ? "Directory '\(dirName)' is empty."
                : "Listed \(result.items.count) item(s) in '\(dirName)'."
        case .largestFiles:
            if let top = result.items.first {
                let topSize = ByteCountFormatter.string(fromByteCount: top.sizeBytes, countStyle: .file)
                return "Found \(result.items.count) largest file(s) in '\(dirName)'; largest is '\(top.name)' (\(topSize))."
            }
            return "No files found in '\(dirName)'."
        case .staleFiles:
            return result.items.isEmpty
                ? "No files older than \(olderThanDays) day(s) found in '\(dirName)'."
                : "Found \(result.items.count) stale file(s) older than \(olderThanDays) day(s) in '\(dirName)'."
        case .diskUsage:
            if let usage = result.diskUsage {
                let formatted = ByteCountFormatter.string(fromByteCount: usage.totalBytes, countStyle: .file)
                return "'\(dirName)' contains \(usage.totalFiles) file(s) across \(usage.totalDirectories) folder(s) totaling \(formatted)."
            }
            return "Computed disk usage for '\(dirName)'."
        case .previewOrganize:
            return result.plannedMoves.isEmpty
                ? "'\(dirName)' has no unorganized top-level files for '\(strategy.rawValue)'."
                : "Preview ready: \(result.plannedMoves.count) file(s) in '\(dirName)' would be organized by '\(strategy.rawValue)'."
        }
    }

    private nonisolated static func parseCategory(_ raw: String) -> FinderFileCategory? {
        if let exact = FinderFileCategory(rawValue: raw) {
            return exact
        }
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "documents", "document", "docs": return .documents
        case "images", "image", "photos", "pictures": return .images
        case "videos", "video", "movies": return .videos
        case "audio", "music", "sound": return .audio
        case "archives", "archive", "zips": return .archives
        case "installers", "installer", "dmg": return .installers
        case "code", "source", "scripts": return .code
        case "spreadsheets & presentations", "spreadsheets", "presentations", "slides":
            return .spreadsheetsAndSlides
        case "other", "misc": return .other
        default:
            return FinderFileCategory.allCases.first { $0.rawValue.lowercased() == normalized }
        }
    }

    private nonisolated static func escapeDelimiters(_ text: String) -> String {
        text
            .replacingOccurrences(of: "</tool_result", with: "&lt;/tool_result", options: .caseInsensitive)
            .replacingOccurrences(of: "<tool_result", with: "&lt;tool_result", options: .caseInsensitive)
            .replacingOccurrences(of: "</untrusted_content", with: "&lt;/untrusted_content", options: .caseInsensitive)
            .replacingOccurrences(of: "<untrusted_content", with: "&lt;untrusted_content", options: .caseInsensitive)
    }

    private nonisolated static func extractStringArray(from raw: Any?) -> [String] {
        if let arr = raw as? [String] {
            return arr.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        if let arr = raw as? [Any] {
            return arr.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        if let single = raw as? String {
            let trimmed = single.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? [] : [trimmed]
        }
        return []
    }

    private nonisolated static func extractBool(from raw: Any?) -> Bool? {
        if let boolVal = raw as? Bool { return boolVal }
        if let num = raw as? NSNumber { return num.boolValue }
        if let str = raw as? String {
            switch str.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "true", "1", "yes": return true
            case "false", "0", "no": return false
            default: return nil
            }
        }
        return nil
    }

    private nonisolated static func extractInt(from raw: Any?) -> Int? {
        if let intVal = raw as? Int { return intVal }
        if let doubleVal = raw as? Double { return Int(doubleVal.rounded()) }
        if let num = raw as? NSNumber { return num.intValue }
        if let str = raw as? String, let parsed = Int(str.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return parsed
        }
        return nil
    }
}
