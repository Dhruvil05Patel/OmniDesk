//
//  NotchShelfConnector.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 16/12/26.
//

import Foundation

/// Native OmniDesk Notch Drag-and-Drop File Shelf Connector (`com.omnidesk.shelf`).
/// Lazily dispatches shelf reads and mutations to `@MainActor` `NotchShelfManager` on tool invocation.
public final class NotchShelfConnector: Connector, @unchecked Sendable {

    public static let connectorId = "com.omnidesk.shelf"

    public let id: String = NotchShelfConnector.connectorId
    public let displayName: String = "Notch Drop Shelf"
    public let connectorDescription: String = "Inspect files staged on the Dynamic Island Notch Drop Shelf, stage paths, reveal in Finder, or clear shelf references."

    private let managerProvider: @MainActor @Sendable () -> NotchShelfManager

    public init(manager: NotchShelfManager? = nil) {
        if let manager {
            self.managerProvider = { manager }
        } else {
            self.managerProvider = { NotchShelfManager.shared }
        }
    }

    public var tools: [ToolDefinition] {
        [
            ToolDefinition(
                name: "shelf_list",
                description: "Lists files and dropped snippets currently staged on the OmniDesk Notch Drop Shelf.",
                riskLevel: .safeReadOnly,
                parameters: ToolParameterSchema(
                    description: "Optional shelf listing filter",
                    properties: [
                        "include_missing": ToolProperty(
                            type: "boolean",
                            description: "Include items whose disk files are no longer present (default: false)."
                        )
                    ],
                    required: []
                )
            ),
            ToolDefinition(
                name: "shelf_manage",
                description: "Stages paths on the Notch Drop Shelf, removes an item, reveals in Finder, or clears the shelf without deleting user files.",
                riskLevel: .reversibleWrite,
                parameters: ToolParameterSchema(
                    description: "Notch shelf management action",
                    properties: [
                        "action": ToolProperty(
                            type: "string",
                            description: "Action: 'add_paths', 'remove_item', 'clear', or 'reveal_in_finder'."
                        ),
                        "paths": ToolProperty(
                            type: "array",
                            description: "File paths to stage when action is 'add_paths'.",
                            items: ["type": "string"]
                        ),
                        "item_id": ToolProperty(
                            type: "string",
                            description: "Optional UUID of staged shelf item."
                        ),
                        "query": ToolProperty(
                            type: "string",
                            description: "Optional filename or path query matching a staged shelf item."
                        )
                    ],
                    required: ["action"]
                )
            )
        ]
    }

    // MARK: - Permissions

    public func checkPermissionState() async -> ConnectorPermissionStatus {
        .authorized
    }

    public func requestPermissions() async -> Bool {
        true
    }

    // MARK: - Tool Execution

    public func execute(toolName: String, arguments: [String: Any]) async throws -> ToolResult {
        switch toolName {
        case "shelf_list":
            return await handleList(arguments: arguments)
        case "shelf_manage":
            return try await handleManage(arguments: arguments)
        default:
            throw ConnectorError.targetNotFound(identifier: "Tool '\(toolName)' not found on \(displayName)")
        }
    }

    // MARK: - Handlers

    private func handleList(arguments: [String: Any]) async -> ToolResult {
        let includeMissing = Self.extractBool(from: arguments["include_missing"]) ?? false
        let managerProvider = self.managerProvider

        let items = await MainActor.run {
            let manager = managerProvider()
            if !includeMissing {
                manager.pruneMissingFiles()
            }
            return manager.items
        }

        let isoFormatter = ISO8601DateFormatter()
        let serialized: [AnyCodableValue] = items.map { item in
            var dict: [String: AnyCodableValue] = [
                "id": .string(item.id.uuidString),
                "display_name": .string(item.displayName),
                "path": .string(item.fileURL.path),
                "kind_badge": .string(item.kindBadge),
                "size_bytes": .int(Int(item.fileSizeBytes)),
                "formatted_size": .string(item.formattedFileSize),
                "is_temporary": .bool(item.isTemporaryMaterializedFile),
                "exists_on_disk": .bool(item.existsOnDisk),
                "added_iso": .string(isoFormatter.string(from: item.addedAt))
            ]
            if let sourceURL = item.sourceURLString {
                dict["source_url"] = .string(sourceURL)
            }
            return .dictionary(dict)
        }

        let summary = items.isEmpty
            ? "Notch Drop Shelf is empty."
            : "\(items.count) item(s) staged on Notch Drop Shelf."

        return .success(
            data: [
                "count": .int(items.count),
                "items": .array(serialized)
            ],
            message: summary
        )
    }

    private func handleManage(arguments: [String: Any]) async throws -> ToolResult {
        guard let rawAction = (arguments["action"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
              !rawAction.isEmpty else {
            throw ConnectorError.invalidArguments(details: "'action' is required for shelf_manage.")
        }

        let allowedActions: Set<String> = ["add_paths", "remove_item", "clear", "reveal_in_finder"]
        guard allowedActions.contains(rawAction) else {
            throw ConnectorError.invalidArguments(
                details: "Unsupported shelf_manage action '\(rawAction)'. Expected one of: add_paths, remove_item, clear, reveal_in_finder."
            )
        }

        let managerProvider = self.managerProvider

        switch rawAction {
        case "add_paths":
            let rawPaths = Self.extractStringArray(from: arguments["paths"])
            guard !rawPaths.isEmpty else {
                throw ConnectorError.invalidArguments(details: "'paths' array is required for shelf_manage(add_paths).")
            }
            let urls = rawPaths.map { path -> URL in
                let expanded = NSString(string: path).expandingTildeInPath
                return URL(fileURLWithPath: expanded)
            }
            let staged = await MainActor.run {
                managerProvider().addFileURLs(urls)
            }
            guard !staged.isEmpty else {
                throw ConnectorError.targetNotFound(identifier: "None of the supplied paths exist on disk.")
            }
            return .success(
                data: [
                    "action": .string("add_paths"),
                    "staged_count": .int(staged.count),
                    "names": .array(staged.map { .string($0.displayName) }),
                    "paths": .array(staged.map { .string($0.fileURL.path) })
                ],
                message: "Staged \(staged.count) file(s) onto the Notch Drop Shelf."
            )

        case "remove_item":
            let target = try await resolveTargetItem(arguments: arguments)
            let removed = await MainActor.run {
                managerProvider().remove(id: target.id)
            }
            guard removed else {
                throw ConnectorError.targetNotFound(identifier: "Shelf item '\(target.id.uuidString)' not found.")
            }
            return .success(
                data: [
                    "action": .string("remove_item"),
                    "id": .string(target.id.uuidString),
                    "display_name": .string(target.displayName)
                ],
                message: "Removed '\(target.displayName)' from Notch Drop Shelf."
            )

        case "reveal_in_finder":
            let target = try await resolveTargetItem(arguments: arguments)
            let revealed = await MainActor.run {
                managerProvider().revealInFinder(id: target.id)
            }
            guard revealed else {
                throw ConnectorError.targetNotFound(identifier: "Shelf file '\(target.displayName)' no longer exists on disk.")
            }
            return .success(
                data: [
                    "action": .string("reveal_in_finder"),
                    "id": .string(target.id.uuidString),
                    "path": .string(target.fileURL.path)
                ],
                message: "Revealed '\(target.displayName)' in Finder."
            )

        case "clear":
            let previousCount = await MainActor.run {
                let manager = managerProvider()
                let count = manager.items.count
                manager.clear()
                return count
            }
            return .success(
                data: [
                    "action": .string("clear"),
                    "cleared_count": .int(previousCount)
                ],
                message: previousCount == 0
                    ? "Notch Drop Shelf was already empty."
                    : "Cleared \(previousCount) item(s) from the Notch Drop Shelf."
            )

        default:
            throw ConnectorError.invalidArguments(details: "Unsupported shelf_manage action '\(rawAction)'.")
        }
    }

    private func resolveTargetItem(arguments: [String: Any]) async throws -> NotchShelfItem {
        let itemId: UUID?
        if let rawId = (arguments["item_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawId.isEmpty {
            guard let parsed = UUID(uuidString: rawId) else {
                throw ConnectorError.invalidArguments(details: "Invalid 'item_id' UUID '\(rawId)'.")
            }
            itemId = parsed
        } else {
            itemId = nil
        }

        let query = (arguments["query"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let managerProvider = self.managerProvider
        return try await MainActor.run {
            guard let resolved = managerProvider().resolveItem(id: itemId, query: query) else {
                throw ConnectorError.targetNotFound(
                    identifier: itemId.map { "Shelf item '\($0.uuidString)' not found." }
                        ?? "Matching Notch Shelf item not found."
                )
            }
            return resolved
        }
    }

    // MARK: - Helpers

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
}
