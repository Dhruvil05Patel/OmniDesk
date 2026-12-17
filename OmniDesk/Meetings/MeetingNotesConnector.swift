//
//  MeetingNotesConnector.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 17/12/26.
//

import Foundation

/// MCP & Agent connector exposing bot-free ScreenCaptureKit meeting recording, summarization, and note search (`com.omnidesk.meetings`).
public final class MeetingNotesConnector: Connector, @unchecked Sendable {

    public static let connectorId = "com.omnidesk.meetings"

    public let id: String = MeetingNotesConnector.connectorId
    public let displayName: String = "Bot-Free Meeting Notes"
    public let connectorDescription: String = "Record system call audio and mic locally via ScreenCaptureKit, summarize transcripts, and search saved meeting notes."

    private let statusProvider: @MainActor @Sendable () -> ToolResult
    private let startRecordingHandler: @MainActor @Sendable (String?) async -> ToolResult
    private let stopRecordingHandler: @MainActor @Sendable () async -> ToolResult
    private let searchNotesHandler: @MainActor @Sendable (String, Int) -> ToolResult

    public init(
        statusProvider: (@MainActor @Sendable () -> ToolResult)? = nil,
        startRecordingHandler: (@MainActor @Sendable (String?) async -> ToolResult)? = nil,
        stopRecordingHandler: (@MainActor @Sendable () async -> ToolResult)? = nil,
        searchNotesHandler: (@MainActor @Sendable (String, Int) -> ToolResult)? = nil
    ) {
        self.statusProvider = statusProvider ?? {
            let mgr = MeetingNotesManager.shared
            let recentTitles = mgr.savedNotes.prefix(5).map(\.title)
            var data: [String: AnyCodableValue] = [
                "is_recording": AnyCodableValue(mgr.isRecordingOrPaused),
                "duration": AnyCodableValue(mgr.formattedElapsedDuration),
                "segment_count": AnyCodableValue(mgr.liveSegments.count),
                "saved_notes_count": AnyCodableValue(mgr.savedNotes.count),
                "recent_titles": AnyCodableValue(recentTitles)
            ]
            if !mgr.activeTitle.isEmpty {
                data["active_title"] = AnyCodableValue(mgr.activeTitle)
            }
            let message = mgr.isRecordingOrPaused
                ? "Recording '\(mgr.activeTitle)' (\(mgr.formattedElapsedDuration), \(mgr.liveSegments.count) segments captured)."
                : "Idle. \(mgr.savedNotes.count) saved meeting note(s)."
            return ToolResult.success(data: data, message: message)
        }

        self.startRecordingHandler = startRecordingHandler ?? { title in
            let mgr = MeetingNotesManager.shared
            guard !mgr.isRecordingOrPaused else {
                return ToolResult.failure(error: "A meeting recording ('\(mgr.activeTitle)') is already active.")
            }
            let ok = await mgr.startRecording(title: title)
            if ok {
                return ToolResult.success(
                    data: ["title": AnyCodableValue(mgr.activeTitle)],
                    message: "Started bot-free meeting capture for '\(mgr.activeTitle)'. Visible REC badge is active in the Notch."
                )
            }
            return ToolResult.failure(error: mgr.lastStatusMessage ?? "Failed to start meeting capture.")
        }

        self.stopRecordingHandler = stopRecordingHandler ?? {
            let mgr = MeetingNotesManager.shared
            guard mgr.isRecordingOrPaused else {
                return ToolResult.failure(error: "No active meeting recording is running.")
            }
            guard let record = await mgr.stopAndSummarize() else {
                return ToolResult.failure(error: "Failed to finalize meeting recording.")
            }
            return ToolResult.success(
                data: [
                    "title": AnyCodableValue(record.title),
                    "duration": AnyCodableValue(record.formattedDuration),
                    "summary": AnyCodableValue(record.summary),
                    "action_items_count": AnyCodableValue(record.actionItems.count)
                ],
                message: "Stopped and summarized '\(record.title)' (\(record.segments.count) segments, \(record.actionItems.count) action items)."
            )
        }

        self.searchNotesHandler = searchNotesHandler ?? { query, limit in
            let matches = MeetingNotesManager.shared.searchSavedNotes(query: query, limit: limit)
            let formatted = matches.map { note -> [String: Any] in
                [
                    "id": note.id.uuidString,
                    "title": note.title,
                    "duration": note.formattedDuration,
                    "summary": note.summary,
                    "action_items": note.actionItems.map(\.title)
                ]
            }
            return ToolResult.success(
                data: [
                    "count": AnyCodableValue(matches.count),
                    "notes": AnyCodableValue(formatted)
                ],
                message: "Found \(matches.count) saved meeting note(s)."
            )
        }
    }

    public var tools: [ToolDefinition] {
        [
            ToolDefinition(
                name: "meeting_status",
                description: "Returns whether bot-free local meeting capture is active, elapsed duration, and recent meeting titles.",
                riskLevel: .safeReadOnly,
                parameters: ToolParameterSchema(
                    description: "No required arguments",
                    properties: [:],
                    required: []
                )
            ),
            ToolDefinition(
                name: "meeting_start_recording",
                description: "Starts bot-free local call audio + microphone capture for meeting notes with a visible Notch REC indicator.",
                riskLevel: .reversibleWrite,
                parameters: ToolParameterSchema(
                    description: "Meeting start options",
                    properties: [
                        "title": ToolProperty(type: "string", description: "Optional meeting title (e.g. 'Design Sync')")
                    ],
                    required: []
                )
            ),
            ToolDefinition(
                name: "meeting_stop_and_summarize",
                description: "Stops active meeting capture, transcribes final audio, generates structured decisions + action items, and saves locally.",
                riskLevel: .reversibleWrite,
                parameters: ToolParameterSchema(
                    description: "No required arguments",
                    properties: [:],
                    required: []
                )
            ),
            ToolDefinition(
                name: "meeting_search_notes",
                description: "Searches saved local meeting summaries, decisions, action items, and transcripts.",
                riskLevel: .safeReadOnly,
                parameters: ToolParameterSchema(
                    description: "Search parameters",
                    properties: [
                        "query": ToolProperty(type: "string", description: "Keyword or topic to search (empty lists latest meetings)"),
                        "limit": ToolProperty(type: "integer", description: "Maximum notes to return (default 5)")
                    ],
                    required: []
                )
            )
        ]
    }

    public func checkPermissionState() async -> ConnectorPermissionStatus {
        let status = await Task { @MainActor in
            PermissionsManager.shared.snapshot(for: .screenAndSystemAudio).state
        }.value
        switch status {
        case .granted: return .authorized
        case .denied, .restricted: return .denied
        case .notDetermined, .needsSystemSettings, .notConfigured: return .notDetermined
        }
    }

    public func requestPermissions() async -> Bool {
        await Task { @MainActor in
            await PermissionsManager.shared.requestPermission(for: .screenAndSystemAudio)
            return PermissionsManager.shared.snapshot(for: .screenAndSystemAudio).state.isReady
        }.value
    }

    public func execute(toolName: String, arguments: [String: Any]) async throws -> ToolResult {
        switch toolName {
        case "meeting_status":
            return await Task { @MainActor in
                statusProvider()
            }.value

        case "meeting_start_recording":
            let title = arguments["title"] as? String
            return await Task { @MainActor in
                await startRecordingHandler(title)
            }.value

        case "meeting_stop_and_summarize":
            return await Task { @MainActor in
                await stopRecordingHandler()
            }.value

        case "meeting_search_notes":
            let query = (arguments["query"] as? String) ?? ""
            let limit = (arguments["limit"] as? Int) ?? 5
            return await Task { @MainActor in
                searchNotesHandler(query, limit)
            }.value

        default:
            throw ConnectorError.targetNotFound(identifier: "Tool '\(toolName)' not found on \(displayName).")
        }
    }
}
