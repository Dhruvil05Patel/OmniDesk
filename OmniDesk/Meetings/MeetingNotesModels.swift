//
//  MeetingNotesModels.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 17/12/26.
//

import Foundation

/// Operational lifecycle states for bot-free local meeting capture & summarization.
public nonisolated enum MeetingRecordingState: Sendable, Equatable {
    case idle
    case preparing
    case recording
    case paused
    case summarizing
    case error(String)

    public var isRecordingOrPaused: Bool {
        self == .recording || self == .paused
    }

    public var isBusy: Bool {
        self == .preparing || self == .summarizing
    }
}

/// Hardware audio stream origin enabling speaker separation without external cloud diarization.
public nonisolated enum MeetingSpeakerSource: String, Codable, Sendable, Equatable {
    case you = "you"
    case remoteAudio = "remote_audio"

    public var displayName: String {
        switch self {
        case .you:
            return "You"
        case .remoteAudio:
            return "Call Audio"
        }
    }
}

/// 16 kHz mono Float32 audio window ready for local WhisperKit / Speech recognition.
public nonisolated struct MeetingAudioChunk: Sendable, Equatable {
    public let speaker: MeetingSpeakerSource
    public let samples: [Float]
    public let startOffsetSeconds: TimeInterval
    public let durationSeconds: TimeInterval

    public init(
        speaker: MeetingSpeakerSource,
        samples: [Float],
        startOffsetSeconds: TimeInterval,
        durationSeconds: TimeInterval
    ) {
        self.speaker = speaker
        self.samples = samples
        self.startOffsetSeconds = max(0, startOffsetSeconds)
        self.durationSeconds = max(0, durationSeconds)
    }
}

/// Timestamped utterance captured during a local meeting.
public nonisolated struct MeetingTranscriptSegment: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let speaker: MeetingSpeakerSource
    public let startOffsetSeconds: TimeInterval
    public let endOffsetSeconds: TimeInterval
    public let text: String

    public init(
        id: UUID = UUID(),
        speaker: MeetingSpeakerSource,
        startOffsetSeconds: TimeInterval,
        endOffsetSeconds: TimeInterval,
        text: String
    ) {
        self.id = id
        self.speaker = speaker
        self.startOffsetSeconds = startOffsetSeconds
        self.endOffsetSeconds = max(startOffsetSeconds, endOffsetSeconds)
        self.text = text
    }

    public var formattedTimestamp: String {
        let total = max(0, Int(startOffsetSeconds))
        let mins = total / 60
        let secs = total % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}

/// User-bookmarked important moment flagged during a call.
public nonisolated struct MeetingHighlightMarker: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let timestampSeconds: TimeInterval
    public let note: String

    public init(id: UUID = UUID(), timestampSeconds: TimeInterval, note: String = "Key Moment") {
        self.id = id
        self.timestampSeconds = max(0, timestampSeconds)
        self.note = note
    }

    public var formattedTimestamp: String {
        let total = max(0, Int(timestampSeconds))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

/// Actionable follow-up extracted from meeting notes and importable into `TaskConnector`.
public nonisolated struct MeetingActionItem: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public let title: String
    public let dueDateHint: String?
    public var importedToTasks: Bool

    public init(
        id: UUID = UUID(),
        title: String,
        dueDateHint: String? = nil,
        importedToTasks: Bool = false
    ) {
        self.id = id
        self.title = title
        self.dueDateHint = dueDateHint
        self.importedToTasks = importedToTasks
    }
}

/// Complete persisted record for a locally captured meeting.
public nonisolated struct MeetingNoteRecord: Identifiable, Codable, Sendable, Equatable {
    public let id: UUID
    public var title: String
    public let startedAt: Date
    public var endedAt: Date
    public var durationSeconds: TimeInterval
    public var segments: [MeetingTranscriptSegment]
    public var highlights: [MeetingHighlightMarker]
    public var summary: String
    public var keyDecisions: [String]
    public var actionItems: [MeetingActionItem]
    public var modelUsed: String?
    public var exportedObsidianPath: String?

    public init(
        id: UUID = UUID(),
        title: String,
        startedAt: Date = Date(),
        endedAt: Date = Date(),
        durationSeconds: TimeInterval = 0,
        segments: [MeetingTranscriptSegment] = [],
        highlights: [MeetingHighlightMarker] = [],
        summary: String = "",
        keyDecisions: [String] = [],
        actionItems: [MeetingActionItem] = [],
        modelUsed: String? = nil,
        exportedObsidianPath: String? = nil
    ) {
        self.id = id
        self.title = title
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.durationSeconds = durationSeconds
        self.segments = segments
        self.highlights = highlights
        self.summary = summary
        self.keyDecisions = keyDecisions
        self.actionItems = actionItems
        self.modelUsed = modelUsed
        self.exportedObsidianPath = exportedObsidianPath
    }

    public var formattedDuration: String {
        let total = max(0, Int(durationSeconds))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    public var plainTranscriptText: String {
        segments
            .sorted { $0.startOffsetSeconds < $1.startOffsetSeconds }
            .map { "[\($0.formattedTimestamp)] \($0.speaker.displayName): \($0.text)" }
            .joined(separator: "\n")
    }
}
