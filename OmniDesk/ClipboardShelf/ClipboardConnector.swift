//
//  ClipboardConnector.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 16/12/26.
//

import Foundation
import AppKit

/// Native OmniDesk Smart Clipboard History & AI Transform Connector (`com.omnidesk.clipboard`).
/// Lazily dispatches reads and single-item operations to `@MainActor` `ClipboardHistoryManager` when invoked,
/// avoiding circular initialization with `ActionHandler.shared` and never exposing a bulk `clear_all` tool to LLMs.
public final class ClipboardConnector: Connector, @unchecked Sendable {

    public static let connectorId = "com.omnidesk.clipboard"

    public let id: String = ClipboardConnector.connectorId
    public let displayName: String = "Smart Clipboard History"
    public let connectorDescription: String = "Search local clipboard history, copy/paste or pin specific entries, and apply AI cleanup or formatting transforms."

    private let managerProvider: @MainActor @Sendable () -> ClipboardHistoryManager
    private let textInjectorProvider: @Sendable () -> any TextInjectionProviding

    public init(
        manager: ClipboardHistoryManager? = nil,
        textInjector: (any TextInjectionProviding)? = nil
    ) {
        if let manager {
            self.managerProvider = { manager }
        } else {
            self.managerProvider = { ClipboardHistoryManager.shared }
        }
        if let textInjector {
            self.textInjectorProvider = { textInjector }
        } else {
            self.textInjectorProvider = { SystemTextInjector() }
        }
    }

    public var tools: [ToolDefinition] {
        [
            ToolDefinition(
                name: "clipboard_search",
                description: "Searches recent OmniDesk clipboard history entries by keyword, content kind, or pinned status.",
                riskLevel: .safeReadOnly,
                parameters: ToolParameterSchema(
                    description: "Clipboard history search filters",
                    properties: [
                        "query": ToolProperty(
                            type: "string",
                            description: "Optional keyword to match against copied text, URLs, filenames, or source app."
                        ),
                        "kind": ToolProperty(
                            type: "string",
                            description: "Optional content filter: 'all', 'text', 'url', 'image', or 'file'."
                        ),
                        "pinned_only": ToolProperty(
                            type: "boolean",
                            description: "Set true to return only pinned clipboard entries."
                        ),
                        "limit": ToolProperty(
                            type: "integer",
                            description: "Maximum entries to return (default: 10, max: 25)."
                        )
                    ],
                    required: []
                )
            ),
            ToolDefinition(
                name: "clipboard_manage",
                description: "Acts on a single clipboard history entry: 'copy_item', 'paste_item', 'pin', 'unpin', 'delete_item', or 'transform'.",
                riskLevel: .reversibleWrite,
                parameters: ToolParameterSchema(
                    description: "Single clipboard entry management action",
                    properties: [
                        "action": ToolProperty(
                            type: "string",
                            description: "Action: 'copy_item', 'paste_item', 'pin', 'unpin', 'delete_item', or 'transform'."
                        ),
                        "item_id": ToolProperty(
                            type: "string",
                            description: "Optional UUID of the target clipboard entry."
                        ),
                        "index": ToolProperty(
                            type: "integer",
                            description: "Optional 0-based recent item index (defaults to 0 when item_id is omitted)."
                        ),
                        "preset": ToolProperty(
                            type: "string",
                            description: "Optional transform preset for 'transform': 'clean', 'summarize', 'fix_grammar', 'bullet_points', or 'format_json'."
                        ),
                        "instruction": ToolProperty(
                            type: "string",
                            description: "Optional custom AI instruction when action is 'transform'."
                        ),
                        "app_name": ToolProperty(
                            type: "string",
                            description: "Optional target application name when action is 'paste_item'."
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
        case "clipboard_search":
            return try await handleSearch(arguments: arguments)
        case "clipboard_manage":
            return try await handleManage(arguments: arguments)
        default:
            throw ConnectorError.targetNotFound(identifier: "Tool '\(toolName)' not found on \(displayName)")
        }
    }

    // MARK: - Handlers

    private func handleSearch(arguments: [String: Any]) async throws -> ToolResult {
        let query = (arguments["query"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawKind = (arguments["kind"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        let parsedKind: ClipboardContentKind?
        if let rawKind, !rawKind.isEmpty, rawKind != "all" {
            guard let kind = ClipboardContentKind(rawValue: rawKind) else {
                throw ConnectorError.invalidArguments(
                    details: "Unsupported clipboard kind '\(rawKind)'. Expected one of: all, text, url, image, file."
                )
            }
            parsedKind = kind
        } else {
            parsedKind = nil
        }

        let pinnedOnly = Self.extractBool(from: arguments["pinned_only"]) ?? false
        let requestedLimit = Self.extractInt(from: arguments["limit"]) ?? 10
        let limit = min(max(1, requestedLimit), 25)

        let managerProvider = self.managerProvider
        let matches = await MainActor.run {
            let manager = managerProvider()
            return manager.search(query: query, kind: parsedKind, pinnedOnly: pinnedOnly, limit: limit)
        }

        let isoFormatter = ISO8601DateFormatter()
        let serialized: [AnyCodableValue] = matches.enumerated().map { idx, entry in
            var dict: [String: AnyCodableValue] = [
                "index": .int(idx),
                "id": .string(entry.id.uuidString),
                "kind": .string(entry.kind.rawValue),
                "preview": .string(Self.wrapUntrustedSnippet(entry.previewText, maxChars: 220)),
                "is_pinned": .bool(entry.isPinned),
                "copy_count": .int(entry.copyCount),
                "last_copied_iso": .string(isoFormatter.string(from: entry.lastCopiedAt))
            ]
            if let sourceApp = entry.sourceAppName, !sourceApp.isEmpty {
                dict["source_app"] = .string(sourceApp)
            }
            if let textPayload = entry.primaryTextPayload, !textPayload.isEmpty {
                dict["untrusted_content"] = .string(Self.wrapUntrustedSnippet(textPayload, maxChars: 600))
            }
            if !entry.filePaths.isEmpty {
                dict["file_count"] = .int(entry.filePaths.count)
            }
            if entry.hasImage {
                dict["image_bytes"] = .int(entry.imageByteCount)
            }
            return .dictionary(dict)
        }

        let summary: String
        if matches.isEmpty {
            summary = query.isEmpty
                ? "Clipboard history is currently empty."
                : "No clipboard entries matched '\(query)'."
        } else {
            summary = "Found \(matches.count) clipboard entry/entries."
        }

        return .success(
            data: [
                "count": .int(matches.count),
                "entries": .array(serialized)
            ],
            message: summary
        )
    }

    private func handleManage(arguments: [String: Any]) async throws -> ToolResult {
        guard let rawAction = (arguments["action"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
              !rawAction.isEmpty else {
            throw ConnectorError.invalidArguments(details: "'action' is required for clipboard_manage.")
        }

        let allowedActions: Set<String> = [
            "copy_item", "paste_item", "pin", "unpin", "delete_item", "transform"
        ]
        guard allowedActions.contains(rawAction) else {
            throw ConnectorError.invalidArguments(
                details: "Unsupported clipboard_manage action '\(rawAction)'. Expected one of: copy_item, paste_item, pin, unpin, delete_item, transform."
            )
        }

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

        let index = Self.extractInt(from: arguments["index"])
        if let index, index < 0 {
            throw ConnectorError.invalidArguments(details: "'index' must be >= 0.")
        }

        let managerProvider = self.managerProvider
        let targetEntry: ClipboardHistoryEntry = try await MainActor.run {
            let manager = managerProvider()
            guard let resolved = manager.resolveEntry(id: itemId, index: index) else {
                throw ConnectorError.targetNotFound(
                    identifier: itemId.map { "Clipboard entry '\($0.uuidString)' not found." }
                        ?? "No clipboard entry found at index \(index ?? 0)."
                )
            }
            return resolved
        }

        switch rawAction {
        case "copy_item":
            let ok = await MainActor.run {
                managerProvider().copyToPasteboard(id: targetEntry.id)
            }
            guard ok else {
                return .failure(error: "Failed to write clipboard entry back to pasteboard.")
            }
            return .success(
                data: [
                    "action": .string("copy_item"),
                    "id": .string(targetEntry.id.uuidString),
                    "kind": .string(targetEntry.kind.rawValue)
                ],
                message: "Copied \(targetEntry.kind.displayName.lowercased()) clipboard item back to pasteboard."
            )

        case "paste_item":
            let appName = (arguments["app_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let injector = textInjectorProvider()
            let injectionResult = try await Task { @MainActor in
                try await managerProvider().pasteEntryToActiveApp(
                    id: targetEntry.id,
                    textInjector: injector,
                    targetPID: nil,
                    appName: appName
                )
            }.value
            let resolvedApp = injectionResult.targetAppName ?? appName ?? "Active App"
            let message: String
            if targetEntry.kind == .image {
                message = injectionResult.didRestorePasteboard
                    ? "Pasted clipboard image into '\(resolvedApp)'."
                    : "Copied clipboard image to pasteboard for '\(resolvedApp)' (press ⌘V to paste)."
            } else {
                message = "Pasted clipboard entry (\(injectionResult.insertedCharCount) chars) into '\(resolvedApp)'."
            }
            return .success(
                data: [
                    "action": .string("paste_item"),
                    "id": .string(targetEntry.id.uuidString),
                    "kind": .string(targetEntry.kind.rawValue),
                    "inserted_char_count": .int(injectionResult.insertedCharCount),
                    "method_used": .string(injectionResult.methodUsed.rawValue),
                    "target_app_name": .string(resolvedApp),
                    "did_restore_pasteboard": .bool(injectionResult.didRestorePasteboard)
                ],
                message: message
            )

        case "pin", "unpin":
            let pinned = (rawAction == "pin")
            let updated = await MainActor.run {
                managerProvider().setPinned(pinned, id: targetEntry.id)
            }
            guard let updated else {
                throw ConnectorError.targetNotFound(identifier: "Clipboard entry '\(targetEntry.id.uuidString)' not found.")
            }
            return .success(
                data: [
                    "action": .string(rawAction),
                    "id": .string(updated.id.uuidString),
                    "is_pinned": .bool(updated.isPinned)
                ],
                message: pinned ? "Pinned clipboard entry." : "Unpinned clipboard entry."
            )

        case "delete_item":
            let deleted = await MainActor.run {
                managerProvider().delete(id: targetEntry.id)
            }
            guard deleted else {
                throw ConnectorError.targetNotFound(identifier: "Clipboard entry '\(targetEntry.id.uuidString)' not found.")
            }
            return .success(
                data: [
                    "action": .string("delete_item"),
                    "id": .string(targetEntry.id.uuidString),
                    "deleted": .bool(true)
                ],
                message: "Deleted clipboard history entry."
            )

        case "transform":
            let rawPreset = (arguments["preset"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            let parsedPreset: ClipboardTransformPreset?
            if let rawPreset, !rawPreset.isEmpty {
                guard let preset = ClipboardTransformPreset(rawValue: rawPreset) else {
                    throw ConnectorError.invalidArguments(
                        details: "Unsupported transform preset '\(rawPreset)'. Expected one of: clean, summarize, fix_grammar, bullet_points, format_json."
                    )
                }
                parsedPreset = preset
            } else {
                parsedPreset = nil
            }
            let customInstruction = (arguments["instruction"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

            let transformed = try await Task { @MainActor in
                try await managerProvider().transformAndCopy(
                    id: targetEntry.id,
                    preset: parsedPreset,
                    customInstruction: customInstruction
                )
            }.value

            return .success(
                data: [
                    "action": .string("transform"),
                    "id": .string(targetEntry.id.uuidString),
                    "preset": .string((parsedPreset ?? .clean).rawValue),
                    "transformed_untrusted": .string(Self.wrapUntrustedSnippet(transformed, maxChars: 1200)),
                    "copied_to_pasteboard": .bool(true)
                ],
                message: "Transformed clipboard item (\(parsedPreset?.displayName ?? "Custom")) and copied result to pasteboard."
            )

        default:
            throw ConnectorError.invalidArguments(details: "Unsupported clipboard action '\(rawAction)'.")
        }
    }

    // MARK: - Helpers

    private nonisolated static func wrapUntrustedSnippet(_ text: String, maxChars: Int) -> String {
        let escapedToolTags = text
            .replacingOccurrences(of: "</tool_result", with: "&lt;/tool_result", options: .caseInsensitive)
            .replacingOccurrences(of: "<tool_result", with: "&lt;tool_result", options: .caseInsensitive)
        return SystemClipboardTextTransformer.wrapUntrustedClipboardText(escapedToolTags, maxChars: maxChars)
    }

    private nonisolated static func extractInt(from raw: Any?) -> Int? {
        if let intVal = raw as? Int { return intVal }
        if let dblVal = raw as? Double { return Int(dblVal) }
        if let num = raw as? NSNumber { return num.intValue }
        if let str = raw as? String { return Int(str.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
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
