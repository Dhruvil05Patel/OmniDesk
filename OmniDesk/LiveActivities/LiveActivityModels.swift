//
//  LiveActivityModels.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 15/12/26.
//

import Foundation

/// Execution lifecycle state for the notch-resident focus/Pomodoro timer.
public nonisolated enum FocusTimerState: String, Codable, Sendable, Equatable {
    case running
    case paused
    case completed
}

/// Immutable snapshot describing the active focus timer state and remaining countdown.
public nonisolated struct FocusTimerSnapshot: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var label: String
    public var totalDurationSeconds: Int
    public var remainingSeconds: Int
    public var state: FocusTimerState
    public var targetEndDate: Date?
    public var completedAt: Date?

    public init(
        id: UUID = UUID(),
        label: String = "Focus",
        totalDurationSeconds: Int,
        remainingSeconds: Int,
        state: FocusTimerState,
        targetEndDate: Date? = nil,
        completedAt: Date? = nil
    ) {
        self.id = id
        self.label = label
        self.totalDurationSeconds = max(0, totalDurationSeconds)
        self.remainingSeconds = max(0, remainingSeconds)
        self.state = state
        self.targetEndDate = targetEndDate
        self.completedAt = completedAt
    }

    /// Formats remaining countdown as `mm:ss` under one hour or `h:mm:ss` for one hour and above.
    public var formattedRemaining: String {
        let clamped = max(0, remainingSeconds)
        let hours = clamped / 3600
        let minutes = (clamped % 3600) / 60
        let seconds = clamped % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    /// Completion fraction in `[0.0, 1.0]` for compact progress rings or bars.
    public var progress: Double {
        guard totalDurationSeconds > 0 else {
            return state == .completed ? 1.0 : 0.0
        }
        let elapsed = Double(totalDurationSeconds - remainingSeconds)
        return min(1.0, max(0.0, elapsed / Double(totalDurationSeconds)))
    }
}

/// Playback state of active desktop media or system audio output.
public nonisolated enum MediaPlaybackState: String, Codable, Sendable, Equatable {
    case stopped
    case playing
    case paused
}

/// Supported universal media transport commands.
public nonisolated enum MediaCommand: String, Codable, Sendable, CaseIterable, Equatable {
    case playPause = "play_pause"
    case play
    case pause
    case nextTrack = "next"
    case previousTrack = "previous"
}

/// Snapshot of active media playback metadata or generic system audio activity.
public nonisolated struct NowPlayingSnapshot: Codable, Sendable, Equatable {
    public var title: String
    public var artist: String?
    public var album: String?
    public var playerName: String
    public var bundleIdentifier: String?
    public var playbackState: MediaPlaybackState
    public var durationSeconds: Double?
    public var elapsedSeconds: Double?
    public var isGenericSystemAudio: Bool
    public var updatedAt: Date

    public init(
        title: String,
        artist: String? = nil,
        album: String? = nil,
        playerName: String,
        bundleIdentifier: String? = nil,
        playbackState: MediaPlaybackState,
        durationSeconds: Double? = nil,
        elapsedSeconds: Double? = nil,
        isGenericSystemAudio: Bool = false,
        updatedAt: Date = Date()
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.playerName = playerName
        self.bundleIdentifier = bundleIdentifier
        self.playbackState = playbackState
        self.durationSeconds = durationSeconds
        self.elapsedSeconds = elapsedSeconds
        self.isGenericSystemAudio = isGenericSystemAudio
        self.updatedAt = updatedAt
    }

    /// True whenever playback is actively playing or paused (not stopped).
    public var isActive: Bool {
        playbackState != .stopped
    }
}

/// Snapshot of the soonest non-all-day calendar meeting within the lead window.
public nonisolated struct UpcomingMeetingSnapshot: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    public let startDate: Date
    public let endDate: Date
    public let calendarTitle: String?
    public let location: String?
    public let meetingURL: URL?
    public let isAllDay: Bool

    public init(
        id: String,
        title: String,
        startDate: Date,
        endDate: Date,
        calendarTitle: String? = nil,
        location: String? = nil,
        meetingURL: URL? = nil,
        isAllDay: Bool = false
    ) {
        self.id = id
        self.title = title
        self.startDate = startDate
        self.endDate = endDate
        self.calendarTitle = calendarTitle
        self.location = location
        self.meetingURL = meetingURL
        self.isAllDay = isAllDay
    }

    /// Formats a compact countdown badge string (`"Now"` or `"in Xm"`).
    public func countdownLabel(relativeTo now: Date = Date()) -> String {
        let remaining = startDate.timeIntervalSince(now)
        if remaining <= 0 {
            return "Now"
        }
        let minutes = max(1, Int(ceil(remaining / 60.0)))
        return "in \(minutes)m"
    }

    /// Extracts the first strictly `https://` meeting URL from free-form text (location, notes, or URL string).
    /// Rejects non-HTTPS schemes such as `http://`, `javascript:`, `file:`, or `data:`.
    public static func extractSafeMeetingURL(from rawText: String?) -> URL? {
        guard let rawText else { return nil }
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            let nsString = trimmed as NSString
            let range = NSRange(location: 0, length: nsString.length)
            for match in detector.matches(in: trimmed, options: [], range: range) {
                if let url = match.url, isSafeHTTPSURL(url) {
                    return url
                }
            }
        }

        // Fallback token check for compact URL strings if data detector declines a host shape
        for token in trimmed.components(separatedBy: .whitespacesAndNewlines) {
            let cleaned = token.trimmingCharacters(in: CharacterSet(charactersIn: "()[]<>\"',;"))
            if let url = URL(string: cleaned), isSafeHTTPSURL(url) {
                return url
            }
        }

        return nil
    }

    private static func isSafeHTTPSURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" else {
            return false
        }
        guard let host = url.host?.trimmingCharacters(in: .whitespacesAndNewlines), !host.isEmpty else {
            return false
        }
        return true
    }
}

/// Controls how the notch Dynamic Island behaves when the user enters a fullscreen macOS Space or video.
public nonisolated enum FullscreenBehaviorMode: String, Codable, Sendable, CaseIterable, Equatable, Identifiable {
    case autoHide = "auto_hide"
    case suppressHoverOnly = "suppress_hover_only"
    case alwaysShow = "always_show"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .autoHide:
            return "Auto-hide in Fullscreen"
        case .suppressHoverOnly:
            return "Keep Visible (Disable Hover)"
        case .alwaysShow:
            return "Always Show"
        }
    }
}

/// Abstraction over universal HID media key dispatch and explicit running-player metadata sync.
public nonisolated protocol SystemMediaControlling: Sendable {
    func isPlayerRunning(bundleIdentifier: String) -> Bool
    func sendMediaCommand(_ command: MediaCommand) async -> Bool
    func fetchRunningPlayerMetadata(bundleId: String) async -> NowPlayingSnapshot?
}

/// Abstraction over macOS fullscreen Space / window detection signals.
public nonisolated protocol FullscreenDetecting: Sendable {
    func isCurrentSpaceFullscreen() async -> Bool
}

/// Read-only EventKit abstraction for passive upcoming-meeting countdown monitoring without TCC prompts.
public nonisolated protocol EventStoreLiveReading: Sendable {
    func isCalendarAuthorized() -> Bool
    func fetchEvents(from start: Date, to end: Date) -> [UpcomingMeetingSnapshot]
}
