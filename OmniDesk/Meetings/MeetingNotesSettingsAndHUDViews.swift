//
//  MeetingNotesSettingsAndHUDViews.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 17/12/26.
//

import SwiftUI
import AppKit

/// Preference key tracking dynamic top chrome height in the Notch Meetings tab so note scrolling never clips.
private struct MeetingNotchTopChromeHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Settings section configuring bot-free ScreenCaptureKit meeting capture, safety approval, and local archive exports.
public struct MeetingNotesSettingsSection: View {
    @ObservedObject private var meetingManager: MeetingNotesManager
    @ObservedObject private var viewModel: MainViewModel
    @ObservedObject private var permissionsManager: PermissionsManager
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var draftTitle: String = ""
    @State private var searchQuery: String = ""
    @State private var pendingDeleteNoteId: UUID? = nil

    public init(
        meetingManager: MeetingNotesManager? = nil,
        viewModel: MainViewModel? = nil,
        permissionsManager: PermissionsManager? = nil
    ) {
        self._meetingManager = ObservedObject(wrappedValue: meetingManager ?? .shared)
        self._viewModel = ObservedObject(wrappedValue: viewModel ?? .shared)
        self._permissionsManager = ObservedObject(wrappedValue: permissionsManager ?? .shared)
    }

    private var increaseContrast: Bool {
        colorSchemeContrast == .increased
    }

    private var filteredNotes: [MeetingNoteRecord] {
        meetingManager.searchSavedNotes(query: searchQuery, limit: 15)
    }

    private var resolvedStatusIsError: Bool {
        if case .error = meetingManager.state { return true }
        return meetingManager.lastStatusIsError
    }

    public var body: some View {
        let borderColor = increaseContrast ? Color.omniBorderHover : Color.omniBorder
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0
        let audioReady = permissionsManager.snapshot(for: .screenAndSystemAudio).state.isReady
            && permissionsManager.snapshot(for: .microphone).state.isReady

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "record.circle.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(meetingManager.isRecordingOrPaused ? Color.omniRed : Color.omniAccent)
                    .accessibilityHidden(true)

                Text("BOT-FREE MEETING NOTES")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(Color.omniTextSecondary)
                    .tracking(0.6)

                Spacer()

                HStack(spacing: 5) {
                    Image(systemName: audioReady ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(audioReady ? Color.omniEmerald : Color.omniAmber)
                        .accessibilityHidden(true)
                    Text(audioReady ? "Audio Ready" : "Check Screen & Mic")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(audioReady ? Color.omniEmerald : Color.omniAmber)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.omniPillBackground)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(borderColor, lineWidth: strokeWidth))
            }

            Text("Captures system call audio + microphone locally via macOS ScreenCaptureKit with no Zoom/Meet bot joining your call. Always displays a pulsing Notch REC indicator while recording.")
                .font(.system(size: 10.5))
                .foregroundColor(Color.omniTextMuted)

            Toggle(isOn: $viewModel.autoApproveMeetingTools) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Auto-Approve Voice Meeting Start / Stop")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(Color.omniTextPrimary)
                    Text("Keep OFF so voice/AI triggers require SafetyPolicyGate confirmation")
                        .font(.system(size: 10))
                        .foregroundColor(Color.omniTextMuted)
                }
            }
            .toggleStyle(SwitchToggleStyle(tint: Color.omniAccent))

            Divider()
                .background(Color.omniBorder)

            // Active or Idle Recording Bar
            if meetingManager.isRecordingOrPaused {
                activeRecordingControls(borderColor: borderColor, strokeWidth: strokeWidth)
            } else {
                HStack(spacing: 8) {
                    TextField("Optional meeting title (e.g. Design Sync)…", text: $draftTitle)
                        .textFieldStyle(PlainTextFieldStyle())
                        .font(.system(size: 11))
                        .foregroundColor(Color.omniTextPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(Color.omniInputSurface)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(borderColor, lineWidth: strokeWidth)
                        )
                        .accessibilityLabel("Meeting title")

                    Button(action: {
                        let title = draftTitle
                        draftTitle = ""
                        Task {
                            await meetingManager.startRecording(title: title.isEmpty ? nil : title)
                        }
                    }) {
                        HStack(spacing: 5) {
                            Image(systemName: "record.circle")
                                .font(.system(size: 10.5, weight: .semibold))
                                .accessibilityHidden(true)
                            Text(meetingManager.state == .preparing ? "Starting…" : "Start Capture")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 11)
                        .frame(minHeight: 28)
                        .background(Color.omniDestructiveFill)
                        .clipShape(Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(OmniTactileButtonStyle())
                    .disabled(meetingManager.state == .preparing || meetingManager.state == .summarizing)
                    .accessibilityLabel("Start local meeting capture")
                }
            }

            if let status = meetingManager.lastStatusMessage, !status.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: resolvedStatusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(resolvedStatusIsError ? Color.omniRed : Color.omniEmerald)
                        .accessibilityHidden(true)

                    Text(status)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(resolvedStatusIsError ? Color.omniRed : Color.omniTextSecondary)
                        .lineLimit(2)
                }
                .accessibilityElement(children: .combine)
            }

            if !meetingManager.savedNotes.isEmpty {
                Divider()
                    .background(Color.omniBorder)

                HStack {
                    Text("SAVED ARCHIVE (\(meetingManager.savedNotes.count))")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundColor(Color.omniTextSecondary)

                    Spacer()

                    TextField("Filter saved notes…", text: $searchQuery)
                        .textFieldStyle(PlainTextFieldStyle())
                        .font(.system(size: 10.5))
                        .foregroundColor(Color.omniTextPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .frame(width: 170)
                        .background(Color.omniInputSurface)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(borderColor, lineWidth: strokeWidth)
                        )
                        .accessibilityLabel("Filter saved meeting notes")
                }

                VStack(spacing: 6) {
                    ForEach(filteredNotes.prefix(5)) { note in
                        savedNoteCard(note, borderColor: borderColor, strokeWidth: strokeWidth)
                    }
                }
            }
        }
        .minimalCard(padding: 14, cornerRadius: 10)
    }

    private func activeRecordingControls(borderColor: Color, strokeWidth: CGFloat) -> some View {
        let isPaused = (meetingManager.state == .paused)
        return HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "circle.fill")
                    .font(.system(size: 8))
                    .foregroundColor(isPaused ? Color.omniAmber : Color.omniRed)
                    .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion && !isPaused)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 1) {
                    Text(isPaused ? "PAUSED" : "REC \(meetingManager.formattedElapsedDuration)")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundColor(isPaused ? Color.omniAmber : Color.omniRed)
                    Text(meetingManager.activeTitle)
                        .font(.system(size: 10))
                        .foregroundColor(Color.omniTextSecondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            Button(action: {
                meetingManager.addHighlightMarker()
            }) {
                HStack(spacing: 4) {
                    Image(systemName: "star.fill")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundColor(Color.omniAmber)
                        .accessibilityHidden(true)
                    Text("Highlight")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(Color.omniTextPrimary)
                }
                .padding(.horizontal, 9)
                .frame(minHeight: 26)
                .background(Color.omniPillBackground)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(borderColor, lineWidth: strokeWidth))
                .contentShape(Capsule())
            }
            .buttonStyle(OmniTactileButtonStyle())
            .accessibilityLabel("Add highlight marker at current timestamp")

            Button(action: {
                Task { await meetingManager.togglePauseResume() }
            }) {
                Image(systemName: isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(Color.omniTextPrimary)
                    .frame(minWidth: 28, minHeight: 26)
                    .background(Color.omniPillBackground)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(borderColor, lineWidth: strokeWidth))
                    .contentShape(Capsule())
            }
            .buttonStyle(OmniTactileButtonStyle())
            .accessibilityLabel(isPaused ? "Resume meeting recording" : "Pause meeting recording")

            Button(action: {
                Task { _ = await meetingManager.stopAndSummarize() }
            }) {
                HStack(spacing: 4) {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 9, weight: .bold))
                        .accessibilityHidden(true)
                    Text("Stop & Save")
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 10)
                .frame(minHeight: 26)
                .background(Color.omniDestructiveFill)
                .clipShape(Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(OmniTactileButtonStyle())
            .accessibilityLabel("Stop meeting recording and summarize")
        }
        .padding(10)
        .background(Color.omniInputSurface)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(isPaused ? Color.omniAmber.opacity(0.6) : Color.omniRed.opacity(0.6), lineWidth: strokeWidth)
        )
    }

    private func savedNoteCard(
        _ note: MeetingNoteRecord,
        borderColor: Color,
        strokeWidth: CGFloat
    ) -> some View {
        let isConfirmingDelete = (pendingDeleteNoteId == note.id)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(note.title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(Color.omniTextPrimary)
                        .lineLimit(1)

                    Text("\(note.formattedDuration) • \(note.segments.count) segments • \(note.actionItems.count) action item(s)")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundColor(Color.omniTextMuted)
                }

                Spacer()

                Button(action: {
                    Task { await meetingManager.saveNoteToObsidian(noteId: note.id) }
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: note.exportedObsidianPath == nil ? "arrow.up.doc" : "checkmark.circle.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                            .accessibilityHidden(true)
                        Text(note.exportedObsidianPath == nil ? "Obsidian" : "Exported")
                            .font(.system(size: 9.5, weight: .semibold))
                    }
                    .foregroundColor(note.exportedObsidianPath == nil ? Color.omniAccent : Color.omniEmerald)
                    .padding(.horizontal, 8)
                    .frame(minHeight: 26)
                    .background(Color.omniPillBackground)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(borderColor, lineWidth: strokeWidth))
                    .contentShape(Capsule())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .accessibilityLabel("Export '\(note.title)' to Obsidian")

                if isConfirmingDelete {
                    Button(action: {
                        pendingDeleteNoteId = nil
                        meetingManager.deleteSavedNote(id: note.id)
                    }) {
                        Text("Confirm Delete")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 8)
                            .frame(minHeight: 26)
                            .background(Color.omniDestructiveFill)
                            .clipShape(Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(OmniTactileButtonStyle())
                    .accessibilityLabel("Confirm delete meeting note '\(note.title)'")

                    Button(action: {
                        pendingDeleteNoteId = nil
                    }) {
                        Text("Cancel")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundColor(Color.omniTextSecondary)
                            .padding(.horizontal, 7)
                            .frame(minHeight: 26)
                            .background(Color.omniPillBackground)
                            .clipShape(Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(OmniTactileButtonStyle())
                    .accessibilityLabel("Cancel delete")
                } else {
                    Button(action: {
                        pendingDeleteNoteId = note.id
                    }) {
                        Image(systemName: "trash")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(Color.omniTextMuted)
                            .frame(width: 26, height: 26)
                            .background(Color.omniPillBackground)
                            .clipShape(Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(OmniTactileButtonStyle())
                    .accessibilityLabel("Delete meeting note '\(note.title)'")
                }
            }

            if !note.summary.isEmpty {
                Text(note.summary)
                    .font(.system(size: 10.5))
                    .foregroundColor(Color.omniTextSecondary)
                    .lineLimit(3)
            }

            if !note.actionItems.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(note.actionItems) { item in
                        HStack(spacing: 6) {
                            Image(systemName: item.importedToTasks ? "checkmark.square.fill" : "square")
                                .font(.system(size: 10))
                                .foregroundColor(item.importedToTasks ? Color.omniEmerald : Color.omniTextMuted)
                                .accessibilityHidden(true)

                            Text(item.title)
                                .font(.system(size: 10))
                                .foregroundColor(Color.omniTextPrimary)
                                .lineLimit(1)

                            Spacer()

                            if !item.importedToTasks {
                                Button(action: {
                                    Task { await meetingManager.importActionItemAsTask(item, noteId: note.id) }
                                }) {
                                    Text("+ Task")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundColor(Color.omniAccent)
                                        .padding(.horizontal, 7)
                                        .frame(minHeight: 26)
                                        .background(Color.omniAccent.opacity(0.10))
                                        .clipShape(Capsule())
                                        .contentShape(Capsule())
                                }
                                .buttonStyle(OmniTactileButtonStyle())
                                .accessibilityLabel("Add '\(item.title)' to OmniDesk tasks")
                            }
                        }
                    }
                }
            }
        }
        .padding(10)
        .background(Color.omniInputSurface)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(borderColor, lineWidth: strokeWidth)
        )
    }
}

/// Compact expanded Dynamic Island Live Activity strip card during active ScreenCaptureKit meeting capture.
public struct NotchMeetingRecordingActivityCard: View {
    @ObservedObject var controller: DynamicIslandPanelController
    @ObservedObject var meetingManager: MeetingNotesManager
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var increaseContrast: Bool {
        colorSchemeContrast == .increased
    }

    public init(controller: DynamicIslandPanelController, meetingManager: MeetingNotesManager? = nil) {
        self.controller = controller
        self._meetingManager = ObservedObject(wrappedValue: meetingManager ?? .shared)
    }

    public var body: some View {
        let baseStroke = increaseContrast ? DynamicIslandPalette.highContrastInputStroke : DynamicIslandPalette.inputStroke
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0
        let isPaused = (meetingManager.state == .paused)

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "circle.fill")
                    .font(.system(size: 8))
                    .foregroundColor(isPaused ? Color.omniAmber : Color.omniRed)
                    .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion && !isPaused)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(isPaused ? "PAUSED" : "REC")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundColor(isPaused ? Color.omniAmber : Color.omniRed)

                        Text(meetingManager.formattedElapsedDuration)
                            .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                            .monospacedDigit()
                            .foregroundColor(DynamicIslandPalette.textPrimary)

                        Text("• \(meetingManager.activeTitle)")
                            .font(.system(size: 10.5, weight: .medium, design: .rounded))
                            .foregroundColor(DynamicIslandPalette.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    Text("Bot-Free Local Call Audio + Mic (\(meetingManager.liveSegments.count) segments)")
                        .font(.system(size: 9.5))
                        .foregroundColor(DynamicIslandPalette.textMuted)
                }

                Spacer(minLength: 4)

                HStack(spacing: 5) {
                    Button(action: {
                        controller.pinExpansion()
                        meetingManager.addHighlightMarker()
                    }) {
                        Image(systemName: "star.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(Color.omniAmber)
                            .frame(width: 26, height: 26)
                            .background(DynamicIslandPalette.controlFill)
                            .clipShape(Circle())
                            .overlay(Circle().stroke(baseStroke, lineWidth: strokeWidth))
                            .contentShape(Circle())
                    }
                    .buttonStyle(OmniTactileButtonStyle())
                    .help("Bookmark key moment highlight")
                    .accessibilityLabel("Highlight moment")

                    Button(action: {
                        controller.pinExpansion()
                        Task { await meetingManager.togglePauseResume() }
                    }) {
                        Image(systemName: isPaused ? "play.fill" : "pause.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(DynamicIslandPalette.textPrimary)
                            .frame(width: 26, height: 26)
                            .background(DynamicIslandPalette.controlFill)
                            .clipShape(Circle())
                            .overlay(Circle().stroke(baseStroke, lineWidth: strokeWidth))
                            .contentShape(Circle())
                    }
                    .buttonStyle(OmniTactileButtonStyle())
                    .help(isPaused ? "Resume recording" : "Pause recording")
                    .accessibilityLabel(isPaused ? "Resume meeting recording" : "Pause meeting recording")

                    Button(action: {
                        controller.pinExpansion()
                        Task { _ = await meetingManager.stopAndSummarize() }
                    }) {
                        HStack(spacing: 3.5) {
                            Image(systemName: "stop.fill")
                                .font(.system(size: 8.5, weight: .bold))
                                .accessibilityHidden(true)
                            Text("Stop")
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 9)
                        .frame(minHeight: 26)
                        .background(Color.omniDestructiveFill)
                        .clipShape(Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(OmniTactileButtonStyle())
                    .help("Stop capture and generate AI summary")
                    .accessibilityLabel("Stop and summarize meeting")
                }
            }

            if let latest = meetingManager.liveSegments.last {
                Text("\(latest.speaker.displayName): \(latest.text)")
                    .font(.system(size: 10, design: .rounded))
                    .foregroundColor(DynamicIslandPalette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
    }
}

/// Expanded Dynamic Island "Meetings" tab presenting local bot-free capture controls, live transcript, and saved notes.
public struct MeetingNotesNotchTabView: View {
    @ObservedObject var controller: DynamicIslandPanelController
    @ObservedObject var meetingManager: MeetingNotesManager
    let maxAvailableHeight: CGFloat

    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var newMeetingTitle: String = ""
    @State private var measuredTopChromeHeight: CGFloat = 0

    private var increaseContrast: Bool {
        colorSchemeContrast == .increased
    }

    private var resolvedStatusIsError: Bool {
        if case .error = meetingManager.state { return true }
        return meetingManager.lastStatusIsError
    }

    private var maxListScrollHeight: CGFloat {
        let chrome = measuredTopChromeHeight > 0 ? ceil(measuredTopChromeHeight + 12) : 64
        let floorHeight: CGFloat = maxAvailableHeight < 200 ? 64 : 84
        return max(floorHeight, maxAvailableHeight - chrome)
    }

    public init(
        controller: DynamicIslandPanelController,
        meetingManager: MeetingNotesManager? = nil,
        maxAvailableHeight: CGFloat
    ) {
        self.controller = controller
        self._meetingManager = ObservedObject(wrappedValue: meetingManager ?? .shared)
        self.maxAvailableHeight = maxAvailableHeight
    }

    public var body: some View {
        let baseStroke = increaseContrast ? DynamicIslandPalette.highContrastInputStroke : DynamicIslandPalette.inputStroke
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0

        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 6) {
                if meetingManager.isRecordingOrPaused {
                    NotchMeetingRecordingActivityCard(controller: controller, meetingManager: meetingManager)
                        .padding(9)
                        .background(DynamicIslandPalette.inputFill)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(Color.omniRed.opacity(0.55), lineWidth: strokeWidth)
                        )
                } else {
                    HStack(spacing: 6) {
                        TextField("Optional meeting title…", text: $newMeetingTitle)
                            .textFieldStyle(PlainTextFieldStyle())
                            .font(.system(size: 11))
                            .foregroundColor(DynamicIslandPalette.textPrimary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(DynamicIslandPalette.inputFill)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .stroke(baseStroke, lineWidth: strokeWidth)
                            )
                            .accessibilityLabel("New meeting title")

                        Button(action: {
                            controller.pinExpansion()
                            let title = newMeetingTitle
                            newMeetingTitle = ""
                            Task {
                                await meetingManager.startRecording(title: title.isEmpty ? nil : title)
                            }
                        }) {
                            HStack(spacing: 4) {
                                Image(systemName: "record.circle")
                                    .font(.system(size: 10, weight: .bold))
                                    .accessibilityHidden(true)
                                Text("Record")
                                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            }
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 26)
                            .background(Color.omniDestructiveFill)
                            .clipShape(Capsule())
                            .contentShape(Capsule())
                        }
                        .buttonStyle(OmniTactileButtonStyle())
                        .disabled(meetingManager.state == .preparing || meetingManager.state == .summarizing)
                        .accessibilityLabel("Start bot-free meeting recording")
                    }
                }

                if meetingManager.state == .summarizing {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.mini)
                        Text("Summarizing meeting transcript locally…")
                            .font(.system(size: 10.5))
                            .foregroundColor(DynamicIslandPalette.textSecondary)
                    }
                } else if let status = meetingManager.lastStatusMessage, !status.isEmpty {
                    HStack(spacing: 5) {
                        Image(systemName: resolvedStatusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(resolvedStatusIsError ? Color.omniRed : Color.omniEmerald)
                            .accessibilityHidden(true)
                        Text(status)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(resolvedStatusIsError ? Color.omniRed : DynamicIslandPalette.textSecondary)
                            .lineLimit(2)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(resolvedStatusIsError ? Color.omniRed.opacity(0.14) : DynamicIslandPalette.inputFill)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .accessibilityElement(children: .combine)
                }
            }
            .background(
                GeometryReader { geo in
                    Color.clear.preference(key: MeetingNotchTopChromeHeightKey.self, value: geo.size.height)
                }
            )

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 7) {
                    if meetingManager.isRecordingOrPaused && !meetingManager.liveSegments.isEmpty {
                        Text("LIVE TRANSCRIPT")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundColor(DynamicIslandPalette.textMuted)

                        ForEach(meetingManager.liveSegments.suffix(4)) { seg in
                            Text("[\(seg.formattedTimestamp)] \(seg.speaker.displayName): \(seg.text)")
                                .font(.system(size: 10))
                                .foregroundColor(DynamicIslandPalette.textSecondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }

                    if meetingManager.savedNotes.isEmpty && !meetingManager.isRecordingOrPaused {
                        Text("No saved meeting notes yet. Click Record to transcribe call audio + microphone silently on your Mac.")
                            .font(.system(size: 10.5))
                            .foregroundColor(DynamicIslandPalette.textMuted)
                            .padding(.vertical, 8)
                    } else {
                        ForEach(meetingManager.savedNotes.prefix(6)) { note in
                            notchNoteRow(note, baseStroke: baseStroke, strokeWidth: strokeWidth)
                        }
                    }
                }
            }
            .frame(maxHeight: maxListScrollHeight)
        }
        .onPreferenceChange(MeetingNotchTopChromeHeightKey.self) { newHeight in
            DispatchQueue.main.async {
                if abs(measuredTopChromeHeight - newHeight) > 1 {
                    measuredTopChromeHeight = newHeight
                }
            }
        }
    }

    private func notchNoteRow(
        _ note: MeetingNoteRecord,
        baseStroke: Color,
        strokeWidth: CGFloat
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(note.title)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundColor(DynamicIslandPalette.textPrimary)
                    .lineLimit(1)

                Spacer()

                Text(note.formattedDuration)
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundColor(DynamicIslandPalette.textMuted)

                Button(action: {
                    controller.pinExpansion()
                    Task { await meetingManager.saveNoteToObsidian(noteId: note.id) }
                }) {
                    Text(note.exportedObsidianPath == nil ? "Obsidian" : "Saved ✓")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundColor(note.exportedObsidianPath == nil ? Color.omniAccent : Color.omniEmerald)
                        .padding(.horizontal, 7)
                        .frame(minHeight: 26)
                        .background(DynamicIslandPalette.controlFill)
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(baseStroke, lineWidth: strokeWidth))
                        .contentShape(Capsule())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .accessibilityLabel("Export '\(note.title)' to Obsidian")
            }

            if !note.summary.isEmpty {
                Text(note.summary)
                    .font(.system(size: 10))
                    .foregroundColor(DynamicIslandPalette.textSecondary)
                    .lineLimit(2)
            }

            if let firstPendingItem = note.actionItems.first(where: { !$0.importedToTasks }) {
                HStack(spacing: 6) {
                    Text("Action: \(firstPendingItem.title)")
                        .font(.system(size: 9.5))
                        .foregroundColor(DynamicIslandPalette.textMuted)
                        .lineLimit(1)
                    Spacer()
                    Button(action: {
                        controller.pinExpansion()
                        Task { await meetingManager.importActionItemAsTask(firstPendingItem, noteId: note.id) }
                    }) {
                        Text("+ Task")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(Color.omniAccent)
                            .padding(.horizontal, 7)
                            .frame(minHeight: 26)
                            .background(Color.omniAccent.opacity(0.18))
                            .clipShape(Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(OmniTactileButtonStyle())
                    .accessibilityLabel("Add action item to tasks")
                }
            }
        }
        .padding(8)
        .background(DynamicIslandPalette.inputFill)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(baseStroke, lineWidth: strokeWidth)
        )
    }
}
