//
//  LiveActivitiesConnector.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 15/12/26.
//

import Foundation

/// Read-only snapshot bundle returned by `live_activity_status`.
public nonisolated struct LiveActivityStatusSnapshot: Sendable, Equatable {
    public let timer: FocusTimerSnapshot?
    public let nowPlaying: NowPlayingSnapshot?
    public let upcomingMeeting: UpcomingMeetingSnapshot?
    public let referenceDate: Date

    public init(
        timer: FocusTimerSnapshot? = nil,
        nowPlaying: NowPlayingSnapshot? = nil,
        upcomingMeeting: UpcomingMeetingSnapshot? = nil,
        referenceDate: Date = Date()
    ) {
        self.timer = timer
        self.nowPlaying = nowPlaying
        self.upcomingMeeting = upcomingMeeting
        self.referenceDate = referenceDate
    }
}

/// Native OmniDesk Notch Live Activities, Focus Timer, and Media Control Connector (`com.omnidesk.live_activities`).
/// Lazily dispatches state reads and mutations to `@MainActor` monitors only when a tool is invoked,
/// preventing circular initialization with `ActionHandler.shared`.
public final class LiveActivitiesConnector: Connector, @unchecked Sendable {

    public static let connectorId = "com.omnidesk.live_activities"

    public let id: String = LiveActivitiesConnector.connectorId
    public let displayName: String = "Notch Live Activities & Media"
    public let connectorDescription: String = "Inspect active notch live activities, manage focus/Pomodoro countdown timers, and control media playback."

    private let statusProvider: @Sendable () async -> LiveActivityStatusSnapshot
    private let startTimerHandler: @Sendable (Int, String) async -> FocusTimerSnapshot
    private let controlTimerHandler: @Sendable (String, Double?) async throws -> FocusTimerSnapshot?
    private let controlMediaHandler: @Sendable (String) async throws -> (succeeded: Bool, nowPlaying: NowPlayingSnapshot?)

    public convenience init(
        timerManager: FocusTimerManager,
        mediaMonitor: MediaPlaybackMonitor,
        calendarMonitor: CalendarCountdownMonitor
    ) {
        self.init(
            statusProvider: {
                LiveActivityStatusSnapshot(
                    timer: timerManager.activeTimer,
                    nowPlaying: mediaMonitor.nowPlaying,
                    upcomingMeeting: calendarMonitor.nextMeeting,
                    referenceDate: Date()
                )
            },
            startTimer: { durationSeconds, label in
                timerManager.startTimer(durationSeconds: durationSeconds, label: label)
            },
            controlTimer: { action, minutes in
                try Self.performTimerControl(action: action, minutes: minutes, on: timerManager)
            },
            controlMedia: { action in
                try await Self.performMediaControl(action: action, on: mediaMonitor)
            }
        )
    }

    public init(
        statusProvider: (@MainActor @Sendable () async -> LiveActivityStatusSnapshot)? = nil,
        startTimer: (@MainActor @Sendable (Int, String) async -> FocusTimerSnapshot)? = nil,
        controlTimer: (@MainActor @Sendable (String, Double?) async throws -> FocusTimerSnapshot?)? = nil,
        controlMedia: (@MainActor @Sendable (String) async throws -> (succeeded: Bool, nowPlaying: NowPlayingSnapshot?))? = nil
    ) {
        if let statusProvider {
            self.statusProvider = {
                await Task { @MainActor in
                    await statusProvider()
                }.value
            }
        } else {
            self.statusProvider = {
                await Task { @MainActor in
                    LiveActivityStatusSnapshot(
                        timer: FocusTimerManager.shared.activeTimer,
                        nowPlaying: MediaPlaybackMonitor.shared.nowPlaying,
                        upcomingMeeting: CalendarCountdownMonitor.shared.nextMeeting,
                        referenceDate: Date()
                    )
                }.value
            }
        }

        if let startTimer {
            self.startTimerHandler = { durationSeconds, label in
                await Task { @MainActor in
                    await startTimer(durationSeconds, label)
                }.value
            }
        } else {
            self.startTimerHandler = { durationSeconds, label in
                await Task { @MainActor in
                    FocusTimerManager.shared.startTimer(durationSeconds: durationSeconds, label: label)
                }.value
            }
        }

        if let controlTimer {
            self.controlTimerHandler = { action, minutes in
                try await Task { @MainActor in
                    try await controlTimer(action, minutes)
                }.value
            }
        } else {
            self.controlTimerHandler = { action, minutes in
                try await Task { @MainActor in
                    try Self.performTimerControl(action: action, minutes: minutes, on: FocusTimerManager.shared)
                }.value
            }
        }

        if let controlMedia {
            self.controlMediaHandler = { action in
                try await Task { @MainActor in
                    try await controlMedia(action)
                }.value
            }
        } else {
            self.controlMediaHandler = { action in
                try await Task { @MainActor in
                    try await Self.performMediaControl(action: action, on: MediaPlaybackMonitor.shared)
                }.value
            }
        }
    }

    public var tools: [ToolDefinition] {
        [
            ToolDefinition(
                name: "live_activity_status",
                description: "Returns the current status of notch live activities: active focus timer, now playing media, and upcoming calendar meeting countdown.",
                riskLevel: .safeReadOnly,
                parameters: ToolParameterSchema(
                    description: "No parameters required",
                    properties: [:],
                    required: []
                )
            ),
            ToolDefinition(
                name: "live_activity_timer_start",
                description: "Starts a focus or Pomodoro countdown timer displayed in the Dynamic Island notch live activity.",
                riskLevel: .reversibleWrite,
                parameters: ToolParameterSchema(
                    description: "Focus timer configuration",
                    properties: [
                        "duration_minutes": ToolProperty(
                            type: "number",
                            description: "Timer duration in minutes (e.g. 25 for a Pomodoro). Provide either duration_minutes or duration_seconds."
                        ),
                        "duration_seconds": ToolProperty(
                            type: "integer",
                            description: "Optional exact timer duration in seconds."
                        ),
                        "label": ToolProperty(
                            type: "string",
                            description: "Optional concise label for the timer (default: 'Focus')."
                        )
                    ],
                    required: []
                )
            ),
            ToolDefinition(
                name: "live_activity_timer_control",
                description: "Controls the active focus timer: pause, resume, stop, or add_minutes.",
                riskLevel: .reversibleWrite,
                parameters: ToolParameterSchema(
                    description: "Timer control action",
                    properties: [
                        "action": ToolProperty(
                            type: "string",
                            description: "Action to perform: 'pause', 'resume', 'stop', or 'add_minutes'."
                        ),
                        "minutes": ToolProperty(
                            type: "number",
                            description: "Number of minutes to add when action is 'add_minutes' (default: 5)."
                        )
                    ],
                    required: ["action"]
                )
            ),
            ToolDefinition(
                name: "live_activity_media_control",
                description: "Controls desktop media playback (play_pause, play, pause, next, previous) or syncs metadata from running Music/Spotify.",
                riskLevel: .reversibleWrite,
                parameters: ToolParameterSchema(
                    description: "Media playback transport command",
                    properties: [
                        "action": ToolProperty(
                            type: "string",
                            description: "Media action: 'play_pause', 'play', 'pause', 'next', 'previous', or 'sync_metadata'."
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
        case "live_activity_status":
            return await executeStatus()
        case "live_activity_timer_start":
            return try await executeTimerStart(arguments: arguments)
        case "live_activity_timer_control":
            return try await executeTimerControl(arguments: arguments)
        case "live_activity_media_control":
            return try await executeMediaControl(arguments: arguments)
        default:
            throw ConnectorError.targetNotFound(identifier: "Tool '\(toolName)' not found on \(displayName)")
        }
    }

    // MARK: - Individual Tool Handlers

    private func executeStatus() async -> ToolResult {
        let status = await statusProvider()
        var summaryParts: [String] = []

        let timerPayload: AnyCodableValue
        if let timer = status.timer {
            var dict: [String: AnyCodableValue] = [
                "active": .bool(true),
                "id": .string(timer.id.uuidString),
                "label": .string(timer.label),
                "state": .string(timer.state.rawValue),
                "total_duration_seconds": .int(timer.totalDurationSeconds),
                "remaining_seconds": .int(timer.remainingSeconds),
                "formatted_remaining": .string(timer.formattedRemaining)
            ]
            if let endDate = timer.targetEndDate {
                dict["target_end_iso"] = .string(ISO8601DateFormatter().string(from: endDate))
            }
            timerPayload = .dictionary(dict)
            summaryParts.append("Timer '\(timer.label)' (\(timer.state.rawValue), \(timer.formattedRemaining) left)")
        } else {
            timerPayload = .dictionary(["active": .bool(false)])
        }

        let mediaPayload: AnyCodableValue
        if let media = status.nowPlaying, media.isActive {
            var dict: [String: AnyCodableValue] = [
                "active": .bool(true),
                "title": .string(media.title),
                "player_name": .string(media.playerName),
                "playback_state": .string(media.playbackState.rawValue),
                "is_generic_system_audio": .bool(media.isGenericSystemAudio)
            ]
            if let artist = media.artist { dict["artist"] = .string(artist) }
            if let album = media.album { dict["album"] = .string(album) }
            if let bundleId = media.bundleIdentifier { dict["bundle_identifier"] = .string(bundleId) }
            mediaPayload = .dictionary(dict)

            if let artist = media.artist, !artist.isEmpty {
                summaryParts.append("Media: \(media.title) by \(artist) (\(media.playbackState.rawValue))")
            } else {
                summaryParts.append("Media: \(media.title) (\(media.playbackState.rawValue))")
            }
        } else {
            mediaPayload = .dictionary(["active": .bool(false)])
        }

        let meetingPayload: AnyCodableValue
        if let meeting = status.upcomingMeeting {
            let badge = meeting.countdownLabel(relativeTo: status.referenceDate)
            var dict: [String: AnyCodableValue] = [
                "active": .bool(true),
                "id": .string(meeting.id),
                "title": .string(meeting.title),
                "countdown": .string(badge),
                "start_iso": .string(ISO8601DateFormatter().string(from: meeting.startDate)),
                "end_iso": .string(ISO8601DateFormatter().string(from: meeting.endDate))
            ]
            if let calendarTitle = meeting.calendarTitle { dict["calendar_title"] = .string(calendarTitle) }
            if let url = meeting.meetingURL { dict["meeting_url"] = .string(url.absoluteString) }
            meetingPayload = .dictionary(dict)
            summaryParts.append("Meeting: \(meeting.title) (\(badge))")
        } else {
            meetingPayload = .dictionary(["active": .bool(false)])
        }

        let message = summaryParts.isEmpty
            ? "No active notch live activities."
            : summaryParts.joined(separator: "; ")

        return .success(
            data: [
                "timer": timerPayload,
                "media": mediaPayload,
                "upcoming_meeting": meetingPayload
            ],
            message: message
        )
    }

    private func executeTimerStart(arguments: [String: Any]) async throws -> ToolResult {
        let durationSecondsValue = Self.extractDouble(from: arguments["duration_seconds"])
        let durationMinutesValue = Self.extractDouble(from: arguments["duration_minutes"])

        let resolvedSeconds: Int
        if let secs = durationSecondsValue {
            resolvedSeconds = Int(secs.rounded())
        } else if let mins = durationMinutesValue {
            resolvedSeconds = Int((mins * 60.0).rounded())
        } else {
            throw ConnectorError.invalidArguments(
                details: "Provide 'duration_minutes' or 'duration_seconds' greater than 0 for live_activity_timer_start."
            )
        }

        guard resolvedSeconds > 0, resolvedSeconds <= 86_400 else {
            throw ConnectorError.invalidArguments(
                details: "Timer duration must be between 1 second and 24 hours."
            )
        }

        let rawLabel = (arguments["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = (rawLabel?.isEmpty == false ? rawLabel : nil) ?? "Focus"

        let snapshot = await startTimerHandler(resolvedSeconds, label)
        return .success(
            data: Self.timerDataPayload(from: snapshot),
            message: "Started '\(snapshot.label)' timer for \(snapshot.formattedRemaining)."
        )
    }

    private func executeTimerControl(arguments: [String: Any]) async throws -> ToolResult {
        guard let rawAction = (arguments["action"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !rawAction.isEmpty else {
            throw ConnectorError.invalidArguments(details: "'action' is required for live_activity_timer_control.")
        }

        let validActions: Set<String> = ["pause", "resume", "stop", "add_minutes"]
        guard validActions.contains(rawAction) else {
            throw ConnectorError.invalidArguments(
                details: "Unsupported timer action '\(rawAction)'. Expected one of: pause, resume, stop, add_minutes."
            )
        }

        let minutes = Self.extractDouble(from: arguments["minutes"])
        if rawAction == "add_minutes", let minutes, minutes <= 0 {
            throw ConnectorError.invalidArguments(details: "'minutes' must be positive for add_minutes.")
        }

        let updated = try await controlTimerHandler(rawAction, minutes)
        if let updated {
            let verb: String
            switch rawAction {
            case "pause": verb = "Paused"
            case "resume": verb = "Resumed"
            case "add_minutes": verb = "Added time to"
            default: verb = "Updated"
            }
            return .success(
                data: Self.timerDataPayload(from: updated),
                message: "\(verb) '\(updated.label)' timer (\(updated.formattedRemaining) remaining)."
            )
        } else {
            return .success(
                data: ["active": .bool(false)],
                message: "Stopped focus timer."
            )
        }
    }

    private func executeMediaControl(arguments: [String: Any]) async throws -> ToolResult {
        guard let rawAction = (arguments["action"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !rawAction.isEmpty else {
            throw ConnectorError.invalidArguments(details: "'action' is required for live_activity_media_control.")
        }

        let validActions: Set<String> = ["play_pause", "play", "pause", "next", "previous", "sync_metadata"]
        guard validActions.contains(rawAction) else {
            throw ConnectorError.invalidArguments(
                details: "Unsupported media action '\(rawAction)'. Expected one of: play_pause, play, pause, next, previous, sync_metadata."
            )
        }

        let outcome = try await controlMediaHandler(rawAction)
        guard outcome.succeeded else {
            return .failure(error: "Could not dispatch media command '\(rawAction)'. Verify Accessibility/PostEvent permission or ensure a media player is running.")
        }

        var data: [String: AnyCodableValue] = [
            "action": .string(rawAction),
            "dispatched": .bool(true)
        ]
        if let media = outcome.nowPlaying, media.isActive {
            data["title"] = .string(media.title)
            data["player_name"] = .string(media.playerName)
            data["playback_state"] = .string(media.playbackState.rawValue)
            if let artist = media.artist {
                data["artist"] = .string(artist)
            }
        }

        let summary: String
        if rawAction == "sync_metadata" {
            if let media = outcome.nowPlaying, media.isActive {
                let byArtist = media.artist.map { " by \($0)" } ?? ""
                summary = "Now playing on \(media.playerName): \(media.title)\(byArtist) (\(media.playbackState.rawValue))."
            } else {
                summary = "No active Music or Spotify track detected."
            }
        } else {
            summary = "Sent media command '\(rawAction)'."
        }

        return .success(data: data, message: summary)
    }

    // MARK: - MainActor Control Executors

    @MainActor
    private static func performTimerControl(
        action: String,
        minutes: Double?,
        on manager: FocusTimerManager
    ) throws -> FocusTimerSnapshot? {
        switch action {
        case "pause":
            guard let timer = manager.activeTimer else {
                throw ConnectorError.targetNotFound(identifier: "No active focus timer to pause.")
            }
            guard timer.state == .running else {
                throw ConnectorError.invalidArguments(details: "Timer '\(timer.label)' is not currently running.")
            }
            manager.pauseTimer()
            return manager.activeTimer

        case "resume":
            guard let timer = manager.activeTimer else {
                throw ConnectorError.targetNotFound(identifier: "No paused focus timer to resume.")
            }
            guard timer.state == .paused else {
                throw ConnectorError.invalidArguments(details: "Timer '\(timer.label)' is not paused.")
            }
            manager.resumeTimer()
            return manager.activeTimer

        case "stop":
            manager.stopTimer()
            return nil

        case "add_minutes":
            guard manager.activeTimer != nil else {
                throw ConnectorError.targetNotFound(identifier: "No active focus timer to extend.")
            }
            let addedMinutes = minutes ?? 5.0
            let addedSeconds = max(1, Int((addedMinutes * 60.0).rounded()))
            manager.addTime(seconds: addedSeconds)
            return manager.activeTimer

        default:
            throw ConnectorError.invalidArguments(details: "Unsupported timer action '\(action)'.")
        }
    }

    @MainActor
    private static func performMediaControl(
        action: String,
        on monitor: MediaPlaybackMonitor
    ) async throws -> (succeeded: Bool, nowPlaying: NowPlayingSnapshot?) {
        if action == "sync_metadata" {
            let synced = await monitor.syncRunningPlayersMetadata()
            return (true, synced)
        }

        guard let command = MediaCommand(rawValue: action) else {
            throw ConnectorError.invalidArguments(details: "Unsupported media action '\(action)'.")
        }

        let ok = await monitor.sendCommand(command)
        return (ok, monitor.nowPlaying)
    }

    // MARK: - Helpers

    private static func extractDouble(from raw: Any?) -> Double? {
        if let dbl = raw as? Double { return dbl }
        if let intVal = raw as? Int { return Double(intVal) }
        if let num = raw as? NSNumber { return num.doubleValue }
        if let str = raw as? String { return Double(str.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private static func timerDataPayload(from snapshot: FocusTimerSnapshot) -> [String: AnyCodableValue] {
        var data: [String: AnyCodableValue] = [
            "active": .bool(true),
            "id": .string(snapshot.id.uuidString),
            "label": .string(snapshot.label),
            "state": .string(snapshot.state.rawValue),
            "total_duration_seconds": .int(snapshot.totalDurationSeconds),
            "remaining_seconds": .int(snapshot.remainingSeconds),
            "formatted_remaining": .string(snapshot.formattedRemaining)
        ]
        if let endDate = snapshot.targetEndDate {
            data["target_end_iso"] = .string(ISO8601DateFormatter().string(from: endDate))
        }
        return data
    }
}
