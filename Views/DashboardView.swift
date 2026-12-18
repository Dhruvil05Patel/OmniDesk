//
//  DashboardView.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 31/03/26.
//

import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct DashboardView: View {
    
    @ObservedObject private var voiceService: VoiceService = .shared
    @ObservedObject private var activationEngine: VoiceActivationEngine = .shared
    @ObservedObject private var viewModel: MainViewModel = .shared
    @ObservedObject private var themeManager = ThemeManager.shared
    @ObservedObject private var providerManager = AIProviderManager.shared
    @ObservedObject private var policyGate = SafetyPolicyGate.shared
    @ObservedObject private var timerManager: FocusTimerManager = .shared
    @ObservedObject private var mediaMonitor: MediaPlaybackMonitor = .shared
    @ObservedObject private var meetingManager: MeetingNotesManager = .shared
    
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @State private var isTaskInputFocused: Bool = false
    
    private var increaseContrast: Bool {
        colorSchemeContrast == .increased
    }
    
    private var hasActiveLiveActivity: Bool {
        meetingManager.isRecordingOrPaused || timerManager.activeTimer != nil || mediaMonitor.nowPlaying?.isActive == true
    }

    private var dashboardMarkState: OmniMarkState {
        OmniMarkState.fromLiveSession(
            viewModel: viewModel,
            voiceService: voiceService,
            activationEngine: activationEngine,
            policyGate: policyGate
        )
    }
    
    var body: some View {
        let strokeColor = increaseContrast ? Color.omniBorderHover : Color.omniBorder
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0
        
        VStack(spacing: 0) {
            // Minimalist Top Window Bar (Includes space for macOS traffic lights)
            HStack(alignment: .center) {
                HStack(spacing: 8) {
                    OmniMarkView(state: dashboardMarkState, size: 16)
                    
                    Text("OmniDesk")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .foregroundColor(Color.omniTextPrimary)
                        .tracking(0.3)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("OmniDesk")
                .accessibilityValue(dashboardMarkState.accessibilityDescription)
                
                Spacer()
                
                HStack(spacing: 8) {
                    // Status Pill
                    let headerSeverity = providerManager.headerStatusSeverity
                    HStack(spacing: 6) {
                        Group {
                            switch headerSeverity {
                            case .unavailable:
                                Image(systemName: "exclamationmark.octagon.fill")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundColor(Color.omniRed)
                            case .warning:
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundColor(Color.omniAmber)
                            default:
                                if providerManager.isOfflinePrivacyLocked {
                                    Image(systemName: "lock.fill")
                                        .font(.system(size: 8.5, weight: .semibold))
                                        .foregroundColor(Color.omniEmerald)
                                } else {
                                    Circle()
                                        .fill(Color.omniEmerald)
                                        .frame(width: 6, height: 6)
                                        .shadow(color: Color.omniEmerald.opacity(0.5), radius: 3)
                                }
                            }
                        }
                        .accessibilityHidden(true)
                        
                        Text(providerManager.headerStatusText)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundColor(Color.omniTextSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.omniPillBackground)
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .stroke(strokeColor, lineWidth: strokeWidth)
                    )
                    .help(providerManager.headerStatusText)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Inference backend status: \(headerSeverity.message)")
                    
                    // Settings Button (opens dedicated SettingsWindowController consistently with ⌘, and Dynamic Island)
                    Button(action: { SettingsWindowController.shared.show() }) {
                        Image(systemName: "gearshape")
                            .symbolRenderingMode(.hierarchical)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(Color.omniTextSecondary)
                            .frame(width: 28, height: 28)
                            .background(Color.omniPillBackground)
                            .clipShape(Circle())
                            .overlay(
                                Circle()
                                    .stroke(strokeColor, lineWidth: strokeWidth)
                            )
                            .contentShape(Circle())
                    }
                    .buttonStyle(OmniTactileButtonStyle())
                    .help("Settings & Customization (⌘,)")
                    .accessibilityLabel("Open Settings")
                    .accessibilityHint("Opens the OmniDesk Settings and Customization window")
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 24)
            .padding(.bottom, 14)
            
            Divider()
                .background(Color.omniBorder)
            
            // Main Content Area
            ScrollView {
                VStack(spacing: 16) {
                    // Status Alert Banner (Linear style subtle bar)
                    if viewModel.status != .idle {
                        HStack(spacing: 8) {
                            statusIcon
                            
                            Text(statusMessage)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(Color.omniTextPrimary)
                            
                            Spacer()
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(statusBackgroundColor)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(strokeColor, lineWidth: strokeWidth)
                        )
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("Status: \(statusMessage)")
                    }
                    
                    // Active Live Activity Status Banner (Timer & Media)
                    if hasActiveLiveActivity {
                        liveActivityBanner
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
                    }
                    
                    // Voice Capture Section
                    VoiceView(
                        voiceService: voiceService,
                        isShortcutsDisabled: isTaskInputFocused || policyGate.activeRequest != nil
                    ) { transcript in
                        viewModel.processVoiceInput(transcript)
                    }
                    
                    // Assistant Response & Tool Trace Card
                    if !viewModel.latestAssistantReply.isEmpty || !viewModel.latestToolTrace.isEmpty {
                        assistantResponseCard
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
                    }
                    
                    // Task Management Section
                    TaskListView(viewModel: viewModel) { focused in
                        isTaskInputFocused = focused
                    }
                }
                .padding(22)
            }
            .animation(reduceMotion ? .easeInOut(duration: 0.12) : .spring(response: 0.28, dampingFraction: 0.84), value: hasActiveLiveActivity)
            
            Divider()
                .background(Color.omniBorder)
            
            // Footer Navigation Legend (Raycast style)
            HStack(spacing: 16) {
                HStack(spacing: 6) {
                    KeyboardShortcutBadge(shortcut: "SPACE")
                    Text("Record Voice")
                        .font(.system(size: 11))
                        .foregroundColor(Color.omniTextSecondary)
                }
                
                HStack(spacing: 6) {
                    KeyboardShortcutBadge(shortcut: "↵")
                    Text("Add Task")
                        .font(.system(size: 11))
                        .foregroundColor(Color.omniTextSecondary)
                }
                
                Spacer()
                
                Text("Personal AI OS • v1.0")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(Color.omniTextMuted)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 10)
            .background(Color.omniFooterBackground)
        }
        .frame(minWidth: 540, maxWidth: 660, minHeight: 620, maxHeight: 720)
        .background(Color.omniBackground.ignoresSafeArea())
        .preferredColorScheme(themeManager.currentTheme.colorScheme)
        .overlay {
            if policyGate.activeRequest != nil {
                ActionConfirmationModalView(policyGate: policyGate)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .asymmetric(
                                insertion: .opacity.combined(with: .scale(scale: 0.96)),
                                removal: .opacity.combined(with: .scale(scale: 0.98))
                            )
                    )
            }
        }
        .animation(
            reduceMotion ? .easeInOut(duration: 0.12) : .spring(response: 0.28, dampingFraction: 0.82),
            value: policyGate.activeRequest != nil
        )
    }
    
    @ViewBuilder
    private var liveActivityBanner: some View {
        let isMeetingRecording = meetingManager.isRecordingOrPaused
        let timer = timerManager.activeTimer
        let media = (mediaMonitor.nowPlaying?.isActive == true) ? mediaMonitor.nowPlaying : nil
        
        VStack(alignment: .leading, spacing: 10) {
            if isMeetingRecording {
                dashboardMeetingRecordingRow
                if timer != nil || media != nil {
                    Divider()
                        .background(Color.omniBorder)
                }
            }
            if let timer {
                dashboardTimerRow(timer)
            }
            
            if timer != nil && media != nil {
                Divider()
                    .background(Color.omniBorder)
            }
            
            if let media {
                dashboardMediaRow(media)
            }
        }
        .minimalCard(padding: 12, cornerRadius: 12)
    }
    
    private var dashboardMeetingRecordingRow: some View {
        let isPaused = (meetingManager.state == .paused)
        return HStack(spacing: 10) {
            Image(systemName: "circle.fill")
                .font(.system(size: 8))
                .foregroundColor(isPaused ? Color.omniAmber : Color.omniRed)
                .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion && !isPaused)
                .accessibilityHidden(true)
            
            VStack(alignment: .leading, spacing: 2) {
                Text("\(isPaused ? "PAUSED" : "REC") \(meetingManager.formattedElapsedDuration) • \(meetingManager.activeTitle)")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(Color.omniTextPrimary)
                Text("Bot-Free Call Audio + Mic (\(meetingManager.liveSegments.count) segments)")
                    .font(.system(size: 10))
                    .foregroundColor(Color.omniTextMuted)
            }
            
            Spacer()
            
            Button(action: { meetingManager.addHighlightMarker() }) {
                Text("Highlight")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(Color.omniTextPrimary)
                    .padding(.horizontal, 9)
                    .frame(minHeight: 26)
                    .background(Color.omniPillBackground)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(Color.omniBorder, lineWidth: 1))
                    .contentShape(Capsule())
            }
            .buttonStyle(OmniTactileButtonStyle())
            .accessibilityLabel("Highlight meeting moment")
            
            Button(action: {
                Task { _ = await meetingManager.stopAndSummarize() }
            }) {
                Text("Stop & Save")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 26)
                    .background(Color.omniDestructiveFill)
                    .clipShape(Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(OmniTactileButtonStyle())
            .accessibilityLabel("Stop meeting capture and summarize")
        }
    }
    
    private func dashboardTimerRow(_ timer: FocusTimerSnapshot) -> some View {
        let accent: Color = {
            switch timer.state {
            case .running: return Color.omniAccent
            case .paused: return Color.omniAmber
            case .completed: return Color.omniEmerald
            }
        }()
        let iconName: String = {
            switch timer.state {
            case .running: return "timer"
            case .paused: return "pause.circle.fill"
            case .completed: return "checkmark.circle.fill"
            }
        }()
        let subtitle: String = {
            switch timer.state {
            case .running: return "Focus timer running"
            case .paused: return "Timer paused"
            case .completed: return "Session complete"
            }
        }()
        let strokeColor = increaseContrast ? Color.omniBorderHover : Color.omniBorder
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0
        
        return HStack(spacing: 10) {
            Image(systemName: iconName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(accent)
                .frame(width: 28, height: 28)
                .background(accent.opacity(0.14))
                .clipShape(Circle())
                .accessibilityHidden(true)
            
            VStack(alignment: .leading, spacing: 2) {
                Text(timer.label)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundColor(Color.omniTextPrimary)
                    .lineLimit(1)
                
                Text(subtitle)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(Color.omniTextSecondary)
                    .lineLimit(1)
            }
            
            Spacer(minLength: 6)
            
            Text(timer.state == .completed ? "Done" : timer.formattedRemaining)
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .monospacedDigit()
                .contentTransition(reduceMotion ? .identity : .numericText())
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: timer.remainingSeconds)
                .foregroundColor(timer.state == .completed ? Color.omniEmerald : Color.omniTextPrimary)
                .accessibilityLabel(timer.state == .completed ? "\(timer.label) completed" : "\(timer.label) remaining time \(timer.formattedRemaining)")
            
            HStack(spacing: 6) {
                if timer.state != .completed {
                    Button(action: {
                        if timer.state == .running {
                            timerManager.pauseTimer()
                        } else {
                            timerManager.resumeTimer()
                        }
                    }) {
                        Image(systemName: timer.state == .running ? "pause.fill" : "play.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(Color.omniTextPrimary)
                            .frame(width: 28, height: 28)
                            .background(Color.omniPillBackground)
                            .clipShape(Circle())
                            .overlay(Circle().stroke(strokeColor, lineWidth: strokeWidth))
                            .contentShape(Circle())
                    }
                    .buttonStyle(OmniTactileButtonStyle())
                    .help(timer.state == .running ? "Pause focus timer" : "Resume focus timer")
                    .accessibilityLabel(timer.state == .running ? "Pause focus timer" : "Resume focus timer")
                    .accessibilityValue(timer.state == .running ? "Running" : "Paused")
                    .accessibilityHint(timer.state == .running ? "Pauses the active focus timer" : "Resumes the paused focus timer")
                }
                
                Button(action: {
                    timerManager.addTime(seconds: 300)
                }) {
                    Text("+5m")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(Color.omniTextPrimary)
                        .padding(.horizontal, 8)
                        .frame(minWidth: 32, minHeight: 28)
                        .background(Color.omniPillBackground)
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(strokeColor, lineWidth: strokeWidth))
                        .contentShape(Capsule())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .help("Add 5 minutes to timer")
                .accessibilityLabel("Add 5 minutes")
                .accessibilityHint("Extends the active focus timer by five minutes")
                
                Button(action: {
                    if timer.state == .completed {
                        timerManager.dismissCompletedBanner()
                    } else {
                        timerManager.stopTimer()
                    }
                }) {
                    Image(systemName: timer.state == .completed ? "xmark" : "stop.fill")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundColor(Color.omniRed)
                        .frame(width: 28, height: 28)
                        .background(Color.omniRed.opacity(0.14))
                        .clipShape(Circle())
                        .overlay(Circle().stroke(Color.omniRed.opacity(increaseContrast ? 0.75 : 0.35), lineWidth: strokeWidth))
                        .contentShape(Circle())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .help(timer.state == .completed ? "Dismiss completed timer" : "Stop focus timer")
                .accessibilityLabel(timer.state == .completed ? "Dismiss completed timer" : "Stop focus timer")
                .accessibilityHint(timer.state == .completed ? "Clears the completed timer notification" : "Stops and clears the active focus timer")
            }
        }
    }
    
    private func dashboardMediaRow(_ media: NowPlayingSnapshot) -> some View {
        let isPlaying = (media.playbackState == .playing)
        let strokeColor = increaseContrast ? Color.omniBorderHover : Color.omniBorder
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0
        let subtitle: String = {
            if let artist = media.artist, !artist.isEmpty {
                return "\(artist) • \(media.playerName)"
            }
            return media.playerName
        }()
        
        return HStack(spacing: 10) {
            Image(systemName: media.isGenericSystemAudio ? "waveform" : "music.note")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(isPlaying ? Color.omniEmerald : Color.omniTextSecondary)
                .frame(width: 28, height: 28)
                .background((isPlaying ? Color.omniEmerald : Color.omniTextMuted).opacity(0.14))
                .clipShape(Circle())
                .accessibilityHidden(true)
            
            VStack(alignment: .leading, spacing: 2) {
                Text(media.title)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundColor(Color.omniTextPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                
                Text("\(subtitle) • \(isPlaying ? "Playing" : "Paused")")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(Color.omniTextSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            
            Spacer(minLength: 6)
            
            HStack(spacing: 6) {
                Button(action: {
                    Task { await mediaMonitor.sendCommand(.previousTrack) }
                }) {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(Color.omniTextPrimary)
                        .frame(width: 28, height: 28)
                        .background(Color.omniPillBackground)
                        .clipShape(Circle())
                        .overlay(Circle().stroke(strokeColor, lineWidth: strokeWidth))
                        .contentShape(Circle())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .help("Previous track")
                .accessibilityLabel("Previous track")
                .accessibilityHint("Skips to the previous media track")
                
                Button(action: {
                    Task { await mediaMonitor.sendCommand(.playPause) }
                }) {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundColor(Color.omniTextPrimary)
                        .frame(width: 28, height: 28)
                        .background(isPlaying ? Color.omniEmerald.opacity(0.20) : Color.omniPillBackground)
                        .clipShape(Circle())
                        .overlay(
                            Circle()
                                .stroke(isPlaying ? Color.omniEmerald.opacity(increaseContrast ? 0.85 : 0.45) : strokeColor, lineWidth: strokeWidth)
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .help(isPlaying ? "Pause media" : "Play media")
                .accessibilityLabel(isPlaying ? "Pause media" : "Play media")
                .accessibilityValue(isPlaying ? "Playing \(media.title)" : "Paused \(media.title)")
                .accessibilityHint("Toggles active media playback")
                
                Button(action: {
                    Task { await mediaMonitor.sendCommand(.nextTrack) }
                }) {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(Color.omniTextPrimary)
                        .frame(width: 28, height: 28)
                        .background(Color.omniPillBackground)
                        .clipShape(Circle())
                        .overlay(Circle().stroke(strokeColor, lineWidth: strokeWidth))
                        .contentShape(Circle())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .help("Next track")
                .accessibilityLabel("Next track")
                .accessibilityHint("Skips to the next media track")
            }
        }
    }
    
    @ViewBuilder
    private var statusIcon: some View {
        switch viewModel.status {
        case .idle:
            EmptyView()
        case .listening:
            Image(systemName: "waveform")
                .symbolRenderingMode(.hierarchical)
                .foregroundColor(Color.omniRed)
                .font(.system(size: 12))
                .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
                .accessibilityHidden(true)
        case .processing:
            ProgressView()
                .scaleEffect(0.6)
                .frame(width: 14, height: 14)
        case .actionSuccess:
            Image(systemName: "checkmark")
                .symbolRenderingMode(.hierarchical)
                .foregroundColor(Color.omniEmerald)
                .font(.system(size: 11, weight: .bold))
                .accessibilityHidden(true)
        case .error:
            Image(systemName: "exclamationmark.triangle")
                .symbolRenderingMode(.hierarchical)
                .foregroundColor(Color.omniAmber)
                .font(.system(size: 12))
                .accessibilityHidden(true)
        }
    }
    
    private var statusMessage: String {
        switch viewModel.status {
        case .idle:
            return ""
        case .listening:
            return "Listening..."
        case .processing:
            return "Synthesizing with \(providerManager.effectiveProvider.shortBadgeName)..."
        case .actionSuccess(let msg):
            return msg
        case .error(let err):
            return err
        }
    }
    
    private var statusBackgroundColor: Color {
        switch viewModel.status {
        case .idle:
            return .clear
        case .listening:
            return Color.omniRed.opacity(0.15)
        case .processing:
            return Color.omniAccent.opacity(0.15)
        case .actionSuccess:
            return Color.omniEmerald.opacity(0.15)
        case .error:
            return Color.omniAmber.opacity(0.15)
        }
    }
    
    private var assistantResponseCard: some View {
        let trimmedReply = viewModel.latestAssistantReply.trimmingCharacters(in: .whitespacesAndNewlines)
        let strokeColor = increaseContrast ? Color.omniBorderHover : Color.omniBorder
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0
        
        return VStack(alignment: .leading, spacing: 12) {
            // Card Header
            HStack(alignment: .center, spacing: 8) {
                HStack(spacing: 7) {
                    OmniMarkView(
                        state: dashboardMarkState.isThinking ? .thinking : .idle(wakeArmed: false),
                        size: 13
                    )
                    
                    Text("Assistant Response")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundColor(Color.omniTextPrimary)
                    
                    if viewModel.hasActiveConversation {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(Color.omniEmerald)
                                .frame(width: 5, height: 5)
                            Text("Context active")
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundColor(Color.omniTextSecondary)
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Color.omniPillBackground)
                        .clipShape(Capsule())
                        .overlay(
                            Capsule()
                                .stroke(strokeColor, lineWidth: strokeWidth)
                        )
                    }
                }
                
                Spacer()
                
                Button(action: {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                        viewModel.resetConversation()
                    }
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 10, weight: .semibold))
                        Text("New Chat")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundColor(Color.omniTextSecondary)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 26)
                    .background(Color.omniPillBackground)
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .stroke(strokeColor, lineWidth: strokeWidth)
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .keyboardShortcut("k", modifiers: .command)
                .help("Clear conversation history (⌘K)")
                .accessibilityLabel("New Chat")
                .accessibilityHint("Clears the assistant response and conversation history")
            }
            
            // Tool Execution Trace Chips
            if !viewModel.latestToolTrace.isEmpty {
                AgentToolTraceStrip(steps: viewModel.latestToolTrace, style: .dashboard)
            }
            
            // Selectable Reply Body
            if !trimmedReply.isEmpty {
                Text(trimmedReply)
                    .font(.system(size: 13, weight: .regular))
                    .lineSpacing(3)
                    .foregroundColor(Color.omniTextPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(Color.omniInputSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(strokeColor, lineWidth: strokeWidth)
                    )
                    .accessibilityLabel("Assistant reply")
            }
        }
        .minimalCard(padding: 18, cornerRadius: 14)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: viewModel.latestAssistantReply)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: viewModel.latestToolTrace.count)
    }
}

// MARK: - Dedicated Settings & Customization View
struct SettingsView: View {
    @ObservedObject private var themeManager = ThemeManager.shared
    @ObservedObject private var activationEngine = VoiceActivationEngine.shared
    @ObservedObject private var ackPlayer = WakeAcknowledgementPlayer.shared
    @ObservedObject private var viewModel = MainViewModel.shared
    @ObservedObject private var panelController = DynamicIslandPanelController.shared
    @ObservedObject private var timerManager = FocusTimerManager.shared
    @ObservedObject private var mediaMonitor = MediaPlaybackMonitor.shared
    @ObservedObject private var clipboardManager = ClipboardHistoryManager.shared
    @ObservedObject private var shelfManager = NotchShelfManager.shared
    @ObservedObject private var whisperModelManager = WhisperKitModelManager.shared
    @ObservedObject private var providerManager = AIProviderManager.shared
    @State private var whisperConfig = WhisperKitEngine.shared.currentConfig()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @State private var isTaskInputFocused: Bool = false
    
    private var increaseContrast: Bool {
        colorSchemeContrast == .increased
    }
    
    var body: some View {
        ScrollView(showsIndicators: true) {
            VStack(alignment: .leading, spacing: 16) {
                // Header
                HStack {
                    HStack(spacing: 8) {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(Color.omniAccent)
                            .accessibilityHidden(true)
                        
                        Text("Settings & Customization")
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                            .foregroundColor(Color.omniTextPrimary)
                    }
                    
                    Spacer()
                    
                    Button(action: closeSettings) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundColor(Color.omniTextMuted)
                            .frame(width: 28, height: 28)
                            .contentShape(Circle())
                    }
                    .buttonStyle(OmniTactileButtonStyle())
                    .help("Close Settings")
                    .accessibilityLabel("Close Settings")
                    .accessibilityHint("Closes the Settings and Customization window")
                }
                
                Divider()
                    .background(Color.omniBorder)
                
                // Voice Activation & Wake Word Section
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "waveform.and.mic")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(Color.omniAccent)
                        
                        Text("VOICE ACTIVATION & WAKE WORD")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundColor(Color.omniTextSecondary)
                            .tracking(0.6)
                    }
                    
                    // Enable Wake Word Toggle
                    Toggle(isOn: $activationEngine.isWakeWordEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Always-On Wake Word (\"Nexus\")")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(Color.omniTextPrimary)
                            Text("Hands-free voice trigger alongside ⌘⌥O hotkey")
                                .font(.system(size: 10))
                                .foregroundColor(Color.omniTextMuted)
                        }
                    }
                    .toggleStyle(SwitchToggleStyle(tint: Color.omniAccent))
                    
                    if activationEngine.isWakeWordEnabled {
                        Divider()
                            .background(Color.omniBorder)
                        
                        // Active Keyword Selection
                        HStack {
                            Text("Wake Phrase")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(Color.omniTextSecondary)
                            Spacer()
                            Picker("", selection: Binding(
                                get: { activationEngine.wakeDetector.config.activeKeyword },
                                set: { activationEngine.setActiveKeywordPhrase($0) }
                            )) {
                                Text("Nexus").tag("NEXUS")
                                Text("Hey Nexus").tag("HEY NEXUS")
                                Text("Dhuli").tag("DHULI")
                            }
                            .pickerStyle(SegmentedPickerStyle())
                            .frame(width: 200)
                        }
                        
                        // Sensitivity Selection
                        HStack {
                            Text("Sensitivity")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(Color.omniTextSecondary)
                            Spacer()
                            Picker("", selection: Binding(
                                get: { activationEngine.wakeDetector.config.sensitivity },
                                set: { activationEngine.setWakeWordSensitivity($0) }
                            )) {
                                ForEach(WakeWordSensitivity.allCases, id: \.self) { sens in
                                    Text(sens.rawValue).tag(sens)
                                }
                            }
                            .pickerStyle(SegmentedPickerStyle())
                            .frame(width: 180)
                        }
                        
                        // Acknowledgment Sound Selection
                        HStack {
                            Text("Spoken Reply")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(Color.omniTextSecondary)
                            Spacer()
                            Picker("", selection: $ackPlayer.selectedPhrase) {
                                ForEach(WakeAcknowledgementPlayer.AckPhrase.allCases, id: \.self) { phrase in
                                    Text(phrase.rawValue).tag(phrase)
                                }
                            }
                            .pickerStyle(MenuPickerStyle())
                            .frame(width: 120)
                        }
                        
                        // Randomize toggle
                        Toggle(isOn: $ackPlayer.randomizePhrase) {
                            Text("Randomize Acknowledgement")
                                .font(.system(size: 11))
                                .foregroundColor(Color.omniTextSecondary)
                        }
                        .toggleStyle(SwitchToggleStyle(tint: Color.omniAccent))
                    }
                    
                    // Privacy disclosure note
                    Text("OmniDesk processes audio 100% locally in-memory for wake detection. Audio is never recorded to disk or sent to the cloud. macOS displays an orange dot in the menu bar when active.")
                        .font(.system(size: 9.5))
                        .foregroundColor(Color.omniTextMuted)
                        .lineSpacing(2)
                        .padding(.top, 2)
                }
                .minimalCard(padding: 14, cornerRadius: 10)
                
                // Speech Recognition (STT) Section
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "captions.bubble.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(Color.omniAccent)
                        
                        Text("SPEECH RECOGNITION (STT)")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundColor(Color.omniTextSecondary)
                            .tracking(0.6)
                    }
                    
                    // Engine Picker
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Engine")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(Color.omniTextSecondary)
                            Text(whisperConfig.selectedEngine.summary)
                                .font(.system(size: 9.5))
                                .foregroundColor(Color.omniTextMuted)
                        }
                        Spacer()
                        Picker("", selection: Binding(
                            get: { whisperConfig.selectedEngine },
                            set: {
                                whisperConfig.selectedEngine = $0
                                WhisperKitEngine.shared.updateConfig(whisperConfig)
                            }
                        )) {
                            ForEach(SpeechEngineType.allCases) { engine in
                                Text(engine.rawValue).tag(engine)
                            }
                        }
                        .pickerStyle(MenuPickerStyle())
                        .frame(width: 220)
                    }
                    
                    if whisperConfig.selectedEngine == .whisperKit {
                        Divider()
                            .background(Color.omniBorder)
                        
                        // Whisper Model Size
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Model Tier")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundColor(Color.omniTextSecondary)
                                Text(whisperConfig.modelTier.description)
                                    .font(.system(size: 9.5))
                                    .foregroundColor(Color.omniTextMuted)
                            }
                            Spacer()
                            Picker("", selection: Binding(
                                get: { whisperConfig.modelTier },
                                set: {
                                    whisperConfig.modelTier = $0
                                    WhisperKitEngine.shared.updateConfig(whisperConfig)
                                    whisperModelManager.refreshStatus()
                                }
                            )) {
                                ForEach(WhisperModelTier.allCases) { tier in
                                    Text(tier.displayName).tag(tier)
                                }
                            }
                            .pickerStyle(MenuPickerStyle())
                            .frame(width: 200)
                        }

                        WhisperKitWeightsManagerRow(selectedTier: whisperConfig.modelTier)
                        
                        // Whisper Language Option
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Language Target")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundColor(Color.omniTextSecondary)
                                Text("Select Auto for seamless Hinglish code-switching")
                                    .font(.system(size: 9.5))
                                    .foregroundColor(Color.omniTextMuted)
                            }
                            Spacer()
                            Picker("", selection: Binding(
                                get: { whisperConfig.languageOption },
                                set: {
                                    whisperConfig.languageOption = $0
                                    WhisperKitEngine.shared.updateConfig(whisperConfig)
                                }
                            )) {
                                ForEach(WhisperLanguageOption.allCases) { lang in
                                    Text(lang.displayName).tag(lang)
                                }
                            }
                            .pickerStyle(MenuPickerStyle())
                            .frame(width: 200)
                        }
                        
                        // Fallback toggle
                        Toggle(isOn: Binding(
                            get: { whisperConfig.fallbackToSystemSpeech },
                            set: {
                                whisperConfig.fallbackToSystemSpeech = $0
                                WhisperKitEngine.shared.updateConfig(whisperConfig)
                            }
                        )) {
                            Text("Fallback to System Speech if Unparsed")
                                .font(.system(size: 11))
                                .foregroundColor(Color.omniTextSecondary)
                        }
                        .toggleStyle(SwitchToggleStyle(tint: Color.omniAccent))
                    }
                    
                    // Offline privacy disclosure
                    HStack(spacing: 5) {
                        Image(systemName: "lock.shield.fill")
                            .font(.system(size: 9.5))
                            .foregroundColor(Color.omniAccent)
                            .accessibilityHidden(true)
                        Text(whisperConfig.selectedEngine == .whisperKit
                             ? (whisperModelManager.downloadedTiers.contains(whisperConfig.modelTier) || WhisperKitEngine.shared.hasModelWeightsLoaded
                                ? "100% On-Device: Audio is tokenized in local RAM via Apple Neural Engine (ANE). Zero bytes sent to cloud."
                                : "Local Whisper weights not downloaded yet — automatically using Apple System Speech until downloaded above.")
                             : "Native Apple Speech recognition active. On-device or Siri dictation depending on macOS locale availability.")
                            .font(.system(size: 9.5))
                            .foregroundColor(Color.omniTextMuted)
                            .lineSpacing(2)
                    }
                    .padding(.top, 2)
                    .accessibilityElement(children: .combine)
                }
                .minimalCard(padding: 14, cornerRadius: 10)
                
                // Audio & Voice Output (TTS) Section
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "speaker.wave.2.bubble.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(Color.omniAccent)
                        
                        Text("AUDIO & VOICE OUTPUT (TTS)")
                            .font(.system(size: 10, weight: .bold, design: .monospaced))
                            .foregroundColor(Color.omniTextSecondary)
                            .tracking(0.6)
                    }
                    
                    // Dynamic Voice Feedback Toggle
                    Toggle(isOn: Binding(
                        get: { ackPlayer.ttsConfig.isVoiceFeedbackEnabled },
                        set: {
                            var cfg = ackPlayer.ttsConfig
                            cfg.isVoiceFeedbackEnabled = $0
                            ackPlayer.updateTTSConfig(cfg)
                        }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Spoken Task Feedback")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(Color.omniTextPrimary)
                            Text("Vocalizes action results and task confirmations aloud")
                                .font(.system(size: 10))
                                .foregroundColor(Color.omniTextMuted)
                        }
                    }
                    .toggleStyle(SwitchToggleStyle(tint: Color.omniAccent))
                    
                    if ackPlayer.ttsConfig.isVoiceFeedbackEnabled {
                        Divider()
                            .background(Color.omniBorder)
                        
                        if providerManager.config.offlineLocalOnlyMode {
                            HStack(spacing: 5) {
                                Image(systemName: "lock.fill")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundColor(Color.omniEmerald)
                                    .accessibilityHidden(true)
                                Text("Offline Local Lock active — voice feedback uses 100% offline Apple Natural speech instead of Groq Orpheus.")
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundColor(Color.omniEmerald)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .accessibilityElement(children: .combine)
                        }

                        // Voice Engine Picker (Auto / Groq Orpheus / Apple Natural)
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Voice Engine")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundColor(Color.omniTextSecondary)
                                Text(ttsProviderModeSummary(ackPlayer.ttsConfig.providerMode))
                                    .font(.system(size: 9.5))
                                    .foregroundColor(Color.omniTextMuted)
                            }
                            Spacer()
                            Picker("", selection: Binding(
                                get: { ackPlayer.ttsConfig.providerMode },
                                set: {
                                    var cfg = ackPlayer.ttsConfig
                                    cfg.providerMode = $0
                                    ackPlayer.updateTTSConfig(cfg)
                                }
                            )) {
                                ForEach(TTSProviderMode.allCases) { mode in
                                    Text(ttsProviderModeLabel(mode)).tag(mode)
                                }
                            }
                            .pickerStyle(MenuPickerStyle())
                            .frame(width: 220)
                            .accessibilityLabel("Voice Engine")
                            .accessibilityHint("Selects between Groq Orpheus neural voice, offline Apple natural voice, or automatic fallback")
                        }
                        
                        if ackPlayer.ttsConfig.providerMode != .appleSystem {
                            // Orpheus Persona Picker
                            HStack {
                                Text("Orpheus Persona")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundColor(Color.omniTextSecondary)
                                Spacer()
                                Picker("", selection: Binding(
                                    get: {
                                        let current = ackPlayer.ttsConfig.orpheusVoiceName
                                        return TTSVoiceConfig.defaultOrpheusVoices.contains(current) ? current : "troy"
                                    },
                                    set: {
                                        var cfg = ackPlayer.ttsConfig
                                        cfg.orpheusVoiceName = $0
                                        ackPlayer.updateTTSConfig(cfg)
                                    }
                                )) {
                                    ForEach(TTSVoiceConfig.defaultOrpheusVoices, id: \.self) { voice in
                                        Text(voice.capitalized).tag(voice)
                                    }
                                }
                                .pickerStyle(MenuPickerStyle())
                                .frame(width: 220)
                                .accessibilityLabel("Orpheus Persona")
                                .accessibilityHint("Selects the Groq Orpheus speaking voice persona")
                            }
                            
                            if ackPlayer.orpheusTermsRequired {
                                HStack(alignment: .center, spacing: 8) {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .font(.system(size: 10.5))
                                        .foregroundColor(Color.omniAmber)
                                    
                                    Text("Accept Groq Orpheus terms once in Groq Console to activate cloud neural speech. Apple Natural is used meanwhile.")
                                        .font(.system(size: 9.5))
                                        .foregroundColor(Color.omniTextSecondary)
                                        .lineSpacing(1.5)
                                        .fixedSize(horizontal: false, vertical: true)
                                    
                                    Spacer(minLength: 4)
                                    
                                    Button(action: openOrpheusTermsConsole) {
                                        HStack(spacing: 3) {
                                            Text("Accept Terms")
                                                .font(.system(size: 10, weight: .semibold))
                                            Image(systemName: "arrow.up.forward.square")
                                                .font(.system(size: 9, weight: .semibold))
                                        }
                                        .foregroundColor(Color.omniTextPrimary)
                                        .padding(.horizontal, 9)
                                        .frame(minHeight: 26)
                                        .background(Color.omniAmber.opacity(0.22))
                                        .clipShape(Capsule())
                                        .overlay(
                                            Capsule()
                                                .stroke(Color.omniAmber.opacity(increaseContrast ? 0.85 : 0.55), lineWidth: increaseContrast ? 1.5 : 1)
                                        )
                                        .contentShape(Capsule())
                                    }
                                    .buttonStyle(OmniTactileButtonStyle())
                                    .help("Open Groq Console to accept Orpheus model terms")
                                    .accessibilityLabel("Accept Terms")
                                    .accessibilityHint("Opens Groq Console in your browser to accept Orpheus model terms")
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(Color.omniAmber.opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .stroke(Color.omniAmber.opacity(0.35), lineWidth: 1)
                                )
                                .accessibilityElement(children: .contain)
                            }
                        }
                        
                        // System Voice Selection (sorted Premium -> Enhanced -> Standard)
                        let availableVoices = ackPlayer.fetchAvailableVoices()
                        HStack {
                            Text("System Voice")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(Color.omniTextSecondary)
                            Spacer()
                            Picker("", selection: Binding(
                                get: {
                                    if let savedId = ackPlayer.ttsConfig.selectedVoiceIdentifier,
                                       availableVoices.contains(where: { $0.id == savedId }) {
                                        return savedId
                                    }
                                    return "default"
                                },
                                set: {
                                    var cfg = ackPlayer.ttsConfig
                                    cfg.selectedVoiceIdentifier = ($0 == "default" ? nil : $0)
                                    ackPlayer.updateTTSConfig(cfg)
                                }
                            )) {
                                Text("Auto Best Natural Voice").tag("default")
                                ForEach(availableVoices) { voice in
                                    Text("\(voice.name) (\(voice.language) • \(voice.quality))").tag(voice.id)
                                }
                            }
                            .pickerStyle(MenuPickerStyle())
                            .frame(width: 220)
                            .accessibilityLabel("System Voice")
                            .accessibilityHint("Selects an installed offline Apple voice or automatically picks the highest quality natural voice")
                        }
                        
                        // Speech Rate Slider
                        HStack {
                            Text("Speech Speed")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(Color.omniTextSecondary)
                            Spacer()
                            HStack(spacing: 6) {
                                Text("Slow")
                                    .font(.system(size: 9))
                                    .foregroundColor(Color.omniTextMuted)
                                Slider(
                                    value: Binding(
                                        get: { ackPlayer.ttsConfig.speechRate },
                                        set: {
                                            var cfg = ackPlayer.ttsConfig
                                            cfg.speechRate = $0
                                            ackPlayer.updateTTSConfig(cfg)
                                        }
                                    ),
                                    in: 0.35...0.60,
                                    step: 0.02
                                )
                                .frame(width: 120)
                                .accessibilityLabel("Speech Speed")
                                .accessibilityHint("Adjusts offline speech synthesis rate")
                                Text("Fast")
                                    .font(.system(size: 9))
                                    .foregroundColor(Color.omniTextMuted)
                            }
                        }
                        
                        // Voice Preview, Apple Premium Voices Link & Active Provider Badge
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) {
                                testVoiceButton
                                downloadAppleVoicesButton
                                Spacer(minLength: 4)
                                ttsProviderReadoutBadge
                            }
                            
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 8) {
                                    testVoiceButton
                                    Spacer(minLength: 4)
                                    downloadAppleVoicesButton
                                }
                                ttsProviderReadoutBadge
                            }
                        }
                        .padding(.top, 2)
                    }
                    
                    Divider()
                        .background(Color.omniBorder)
                    
                    // Hardware DSP Echo Cancellation Toggle
                    Toggle(isOn: Binding(
                        get: { ackPlayer.ttsConfig.isEchoCancellationEnabled },
                        set: {
                            var cfg = ackPlayer.ttsConfig
                            cfg.isEchoCancellationEnabled = $0
                            ackPlayer.updateTTSConfig(cfg)
                        }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Hardware Acoustic Echo Cancellation (AEC)")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(Color.omniTextPrimary)
                            Text("macOS VoiceProcessingIO DSP prevents speaker bleed into microphone")
                                .font(.system(size: 9.5))
                                .foregroundColor(Color.omniTextMuted)
                        }
                    }
                    .toggleStyle(SwitchToggleStyle(tint: Color.omniAccent))
                }
                .minimalCard(padding: 14, cornerRadius: 10)
                
                // Cursor Dictation & Inline Rewrite Section
                cursorDictationSection
                
                // Screen & Selection Context Section
                screenContextSection
                
                // Notch Live Activities & Fullscreen Section
                liveActivitiesSection
                
                // Bot-Free Meeting Notes & Local Archive Section
                MeetingNotesSettingsSection()
                
                // System Controls & Window Tiling Section
                systemAndWindowControlsSection
                
                // Smart Clipboard & Notch File Shelf Section
                clipboardAndShelfSection
                
                // Shortcuts & File Automation Section
                shortcutsAndFilesSection
                
                // Appearance Section
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "circle.righthalf.filled")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Color.omniAccent)
                    
                    Text("COLOR SCHEME")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(Color.omniTextSecondary)
                        .tracking(0.6)
                }
                
                // Theme Selector Cards (System / Dark / Light)
                HStack(spacing: 8) {
                    ForEach(AppTheme.allCases) { theme in
                        let isSelected = (themeManager.currentTheme == theme)
                        Button(action: {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.15)) {
                                themeManager.setTheme(theme)
                            }
                        }) {
                            VStack(spacing: 7) {
                                Image(systemName: theme.iconName)
                                    .font(.system(size: 16, weight: .medium))
                                    .foregroundColor(isSelected ? Color.omniAccent : Color.omniTextSecondary)
                                
                                Text(theme.displayName)
                                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                                    .foregroundColor(isSelected ? Color.omniTextPrimary : Color.omniTextSecondary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(
                                isSelected
                                    ? Color.omniAccent.opacity(0.12)
                                    : Color.omniInputSurface
                            )
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .stroke(
                                        isSelected
                                            ? Color.omniAccent.opacity(increaseContrast ? 0.90 : 0.60)
                                            : (increaseContrast ? Color.omniBorderHover : Color.omniBorder),
                                        lineWidth: (isSelected || increaseContrast) ? 1.5 : 1.0
                                    )
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(OmniTactileButtonStyle(focusCornerRadius: 8))
                        .accessibilityLabel("\(theme.displayName) appearance")
                        .accessibilityValue(isSelected ? "Selected" : "Available")
                        .accessibilityHint(theme.description)
                        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                    }
                }
                
                Text(themeManager.currentTheme.description)
                    .font(.system(size: 11))
                    .foregroundColor(Color.omniTextMuted)
                    .padding(.top, 2)
            }
            .minimalCard(padding: 14, cornerRadius: 10)
            
            // Intelligence Engine & AI Provider Hub
            AIProviderSettingsSection()
            
            // Native Gmail REST + OAuth 2.0 PKCE Section
            GmailSettingsSection()
            
            // Unified macOS TCC Permissions & Capabilities Hub
            PermissionsHubSection()
            
            // Safety & Live Connectors Testing Section
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "shield.checkered")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Color.omniAmber)
                        .accessibilityHidden(true)
                    
                    Text("SAFETY & ACTION GATEWAY")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(Color.omniTextSecondary)
                        .tracking(0.6)
                }
                
                Text("Test the Zero-Trust confirmation modal for high-risk outbound actions.")
                    .font(.system(size: 10))
                    .foregroundColor(Color.omniTextMuted)
                
                Button(action: {
                    closeSettings()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        Task {
                            _ = try? await ActionHandler.shared.dispatchTool(
                                named: "mail_send_message",
                                arguments: [
                                    "recipient": "recruiter@apple.com",
                                    "subject": "Senior macOS Systems Architect Proposal",
                                    "body": "Please review the attached privacy-preserving assistant architecture."
                                ]
                            )
                        }
                    }
                }) {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.shield.fill")
                            .font(.system(size: 12))
                            .foregroundColor(Color.omniRed)
                        Text("Trigger Test Confirmation Modal")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(Color.omniTextPrimary)
                        Spacer()
                        KeyboardShortcutBadge(shortcut: "TEST")
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(Color.omniInputSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(increaseContrast ? Color.omniBorderHover : Color.omniBorder, lineWidth: increaseContrast ? 1.5 : 1.0)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(OmniTactileButtonStyle(focusCornerRadius: 8))
                .accessibilityLabel("Trigger Test Confirmation Modal")
                .accessibilityHint("Simulates a high-risk mail send action to preview the authorization modal")
            }
            .minimalCard(padding: 14, cornerRadius: 10)
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        }
        .frame(minWidth: 440, idealWidth: 456, maxWidth: 520, minHeight: 480, idealHeight: 540, maxHeight: 640)
        .background(Color.omniBackground.ignoresSafeArea())
        .preferredColorScheme(themeManager.currentTheme.colorScheme)
        .onAppear {
            viewModel.refreshContextPermissions()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            viewModel.refreshContextPermissions()
        }
    }
    
    private var testVoiceButton: some View {
        Button(action: {
            ackPlayer.previewCurrentVoice()
        }) {
            HStack(spacing: 5) {
                Image(systemName: "speaker.wave.2.fill")
                    .font(.system(size: 10, weight: .semibold))
                Text("Test Voice")
                    .font(.system(size: 10, weight: .semibold))
                    .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundColor(Color.omniAccent)
            .padding(.horizontal, 9)
            .frame(minHeight: 26)
            .background(Color.omniAccent.opacity(0.10))
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(Color.omniAccent.opacity(increaseContrast ? 0.85 : 0.45), lineWidth: increaseContrast ? 1.5 : 1)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(OmniTactileButtonStyle())
        .help("Preview the active voice engine and persona")
        .accessibilityLabel("Test Voice")
        .accessibilityHint("Plays a short spoken preview using your current voice settings")
    }
    
    private var downloadAppleVoicesButton: some View {
        Button(action: openSpokenContentSettings) {
            HStack(spacing: 4) {
                Text("Download Apple Premium Voices…")
                    .font(.system(size: 10, weight: .medium))
                    .fixedSize(horizontal: true, vertical: false)
                Image(systemName: "arrow.up.forward.square")
                    .font(.system(size: 9, weight: .medium))
            }
            .foregroundColor(Color.omniTextSecondary)
            .padding(.horizontal, 8)
            .frame(minHeight: 26)
            .background(Color.omniPillBackground)
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(increaseContrast ? Color.omniBorderHover : Color.omniBorder, lineWidth: increaseContrast ? 1.5 : 1)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(OmniTactileButtonStyle())
        .help("Open macOS Accessibility Spoken Content settings to download Premium offline voices")
        .accessibilityLabel("Download Apple Premium Voices")
        .accessibilityHint("Opens macOS System Settings Spoken Content to download high-quality offline voices")
    }
    
    private var ttsProviderReadoutBadge: some View {
        Text(ackPlayer.lastTTSProviderUsed)
            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
            .foregroundColor(Color.omniTextMuted)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 7)
            .padding(.vertical, 3.5)
            .background(Color.omniPillBackground)
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(Color.omniBorder, lineWidth: 1)
            )
            .help("Last active voice output provider")
            .accessibilityLabel("Last TTS provider used: \(ackPlayer.lastTTSProviderUsed)")
    }
    
    private var cursorDictationSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "text.cursor")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Color.omniAccent)
                
                Text("CURSOR DICTATION & REWRITE")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(Color.omniTextSecondary)
                    .tracking(0.6)
            }
            
            Toggle(isOn: $viewModel.autoApproveCursorDictation) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Insert dictation without confirmation")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Color.omniTextPrimary)
                    Text("⌥⇧D pastes cleaned speech directly; ⌥⇧R selection rewrite keeps confirmation preview enabled")
                        .font(.system(size: 10))
                        .foregroundColor(Color.omniTextMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(SwitchToggleStyle(tint: Color.omniAccent))
            .accessibilityLabel("Insert dictation without confirmation")
            .accessibilityHint("Pastes Option Shift D dictation directly at the cursor while keeping confirmation preview enabled for Option Shift R selection rewrites")
            
            Divider()
                .background(Color.omniBorder)
            
            ContextPermissionRow(
                title: "PostEvent & Accessibility (AX)",
                subtitle: "Required for ⌥⇧D cursor paste and ⌥⇧R inline selection rewrite",
                isAuthorized: viewModel.hasTextInjectionPermission,
                onRequestPermission: {
                    viewModel.requestTextInjectionPermission()
                },
                onOpenSettings: {
                    openSystemPrivacySettings(anchor: "Privacy_Accessibility")
                }
            )
            
            Divider()
                .background(Color.omniBorder)
            
            HStack(spacing: 14) {
                HStack(spacing: 6) {
                    KeyboardShortcutBadge(shortcut: "⌥⇧D")
                    Text("Dictate at Cursor")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(Color.omniTextSecondary)
                }
                
                HStack(spacing: 6) {
                    KeyboardShortcutBadge(shortcut: "⌥⇧R")
                    Text("Rewrite Selection")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(Color.omniTextSecondary)
                }
                
                Spacer(minLength: 0)
            }
            .padding(.top, 2)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Keyboard shortcuts: Option Shift D to dictate at cursor, Option Shift R to rewrite selection")
        }
        .minimalCard(padding: 14, cornerRadius: 10)
    }
    
    private func ttsProviderModeLabel(_ mode: TTSProviderMode) -> String {
        switch mode {
        case .auto:
            return "Auto (Orpheus + Local)"
        case .groqOrpheus:
            return "Groq Orpheus Neural"
        case .appleSystem:
            return "Apple Natural (Offline)"
        }
    }
    
    private func ttsProviderModeSummary(_ mode: TTSProviderMode) -> String {
        switch mode {
        case .auto:
            return "Groq Orpheus cloud neural voice with offline Apple fallback"
        case .groqOrpheus:
            return "Expressive Groq Orpheus cloud neural voice"
        case .appleSystem:
            return "100% offline Apple Premium & Enhanced speech synthesis"
        }
    }
    
    private func openOrpheusTermsConsole() {
        let targetURL = GroqOrpheusTTSService.termsConsoleURL
            ?? URL(string: "https://console.groq.com/playground?model=canopylabs%2Forpheus-v1-english")
        if let url = targetURL {
            NSWorkspace.shared.open(url)
        }
    }
    
    private func openSpokenContentSettings() {
        let candidateURLs = [
            "x-apple.systempreferences:com.apple.Accessibility-Settings.extension?SpokenContent",
            "x-apple.systempreferences:com.apple.Accessibility",
            "x-apple.systempreferences:com.apple.preference.universalaccess?Speaking"
        ]
        for urlString in candidateURLs {
            if let url = URL(string: urlString), NSWorkspace.shared.open(url) {
                return
            }
        }
        if let settingsAppURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.systempreferences") {
            NSWorkspace.shared.open(settingsAppURL)
        }
    }
    
    private var screenContextSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "macwindow")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Color.omniAccent)
                
                Text("SCREEN & SELECTION CONTEXT")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(Color.omniTextSecondary)
                    .tracking(0.6)
            }
            
            Toggle(isOn: $viewModel.includeScreenContextByDefault) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Include active app & selected text")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Color.omniTextPrimary)
                    Text("Attaches frontmost app, window title, and highlighted text to commands")
                        .font(.system(size: 10))
                        .foregroundColor(Color.omniTextMuted)
                }
            }
            .toggleStyle(SwitchToggleStyle(tint: Color.omniAccent))
            .accessibilityLabel("Include active app and selected text")
            .accessibilityHint("Automatically sends active application, window title, and selected text context with commands")
            
            Divider()
                .background(Color.omniBorder)
            
            ContextPermissionRow(
                title: "Accessibility (AXUIElement)",
                subtitle: "Reads focused window title and selected text",
                isAuthorized: viewModel.isAccessibilityTrusted,
                onRequestPermission: {
                    viewModel.requestAccessibilityPermission()
                },
                onOpenSettings: {
                    openSystemPrivacySettings(anchor: "Privacy_Accessibility")
                }
            )
            
            Divider()
                .background(Color.omniBorder)
            
            ContextPermissionRow(
                title: "Screen Recording (On-Demand OCR)",
                subtitle: "Captures a single window frame only when OCR is triggered",
                isAuthorized: viewModel.isScreenRecordingAuthorized,
                onRequestPermission: {
                    viewModel.requestScreenRecordingPermission()
                },
                onOpenSettings: {
                    openSystemPrivacySettings(anchor: "Privacy_ScreenCapture")
                }
            )
            
            HStack(alignment: .top, spacing: 5) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 9.5))
                    .foregroundColor(Color.omniAccent)
                    .padding(.top, 1.5)
                Text("Context is captured strictly on demand when you trigger a command — OmniDesk never records your screen in the background.")
                    .font(.system(size: 9.5))
                    .foregroundColor(Color.omniTextMuted)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 2)
        }
        .minimalCard(padding: 14, cornerRadius: 10)
    }
    
    private var liveActivitiesSection: some View {
        let leadOptions: [Int] = {
            let defaults = [0, 5, 15, 30, 60]
            if defaults.contains(viewModel.calendarLeadMinutes) {
                return defaults
            }
            return (defaults + [viewModel.calendarLeadMinutes]).sorted()
        }()
        
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "rectangle.topthird.inset.filled")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Color.omniAccent)
                
                Text("NOTCH LIVE ACTIVITIES & FULLSCREEN")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(Color.omniTextSecondary)
                    .tracking(0.6)
            }
            
            Toggle(isOn: $viewModel.enableNotchLiveActivities) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Show Notch Live Activities")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Color.omniTextPrimary)
                    Text("Displays active focus timers, media playback, and upcoming meetings in the Dynamic Island")
                        .font(.system(size: 10))
                        .foregroundColor(Color.omniTextMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(SwitchToggleStyle(tint: Color.omniAccent))
            .accessibilityLabel("Show Notch Live Activities")
            .accessibilityHint("Enables timer, media, and upcoming meeting live activities inside the Dynamic Island")
            
            Toggle(isOn: $viewModel.showCollapsedNotchWings) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Compact Notch Wings When Active")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Color.omniTextPrimary)
                    Text("Shows symmetrical side cues around the camera cutout while active; idle returns strictly flush to the hardware notch")
                        .font(.system(size: 10))
                        .foregroundColor(Color.omniTextMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(SwitchToggleStyle(tint: Color.omniAccent))
            .accessibilityLabel("Compact Notch Wings When Active")
            .accessibilityHint("Toggles symmetrical collapsed notch wings when a live activity is active while keeping idle flush to the notch")
            
            Divider()
                .background(Color.omniBorder)
            
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Fullscreen Behavior")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(Color.omniTextSecondary)
                    Text(fullscreenBehaviorSummary(panelController.fullscreenBehavior))
                        .font(.system(size: 9.5))
                        .foregroundColor(Color.omniTextMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Picker("", selection: $panelController.fullscreenBehavior) {
                    ForEach(FullscreenBehaviorMode.allCases) { mode in
                        Text(fullscreenBehaviorLabel(mode)).tag(mode)
                    }
                }
                .pickerStyle(MenuPickerStyle())
                .frame(width: 175)
                .accessibilityLabel("Fullscreen Behavior")
                .accessibilityHint("Chooses how the notch panel behaves while a fullscreen app or video is active")
            }
            
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Upcoming Meeting Lead Time")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(Color.omniTextSecondary)
                    Text("Passively shows the next non-all-day Calendar event when authorized")
                        .font(.system(size: 9.5))
                        .foregroundColor(Color.omniTextMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Picker("", selection: $viewModel.calendarLeadMinutes) {
                    ForEach(leadOptions, id: \.self) { minutes in
                        Text(calendarLeadTimeLabel(minutes)).tag(minutes)
                    }
                }
                .pickerStyle(MenuPickerStyle())
                .frame(width: 130)
                .accessibilityLabel("Upcoming Meeting Lead Time")
                .accessibilityHint("Selects how early upcoming Calendar meetings appear in Notch Live Activities")
            }
            
            Divider()
                .background(Color.omniBorder)
            
            Toggle(isOn: $viewModel.autoApproveLiveActivityTools) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Allow Instant Voice Timer & Media Controls")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Color.omniTextPrimary)
                    Text("Runs reversible voice timer and playback controls without an approval prompt")
                        .font(.system(size: 10))
                        .foregroundColor(Color.omniTextMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(SwitchToggleStyle(tint: Color.omniAccent))
            .accessibilityLabel("Allow Instant Voice Timer and Media Controls")
            .accessibilityHint("Skips confirmation prompts when controlling focus timers or media playback by voice")
            
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    focusTimerActionCapsule
                    syncMediaActionCapsule
                    Spacer(minLength: 0)
                }
                
                VStack(alignment: .leading, spacing: 6) {
                    focusTimerActionCapsule
                    syncMediaActionCapsule
                }
            }
            .padding(.top, 2)
        }
        .minimalCard(padding: 14, cornerRadius: 10)
    }
    
    private var focusTimerActionCapsule: some View {
        let hasActiveTimer = (timerManager.activeTimer != nil)
        let accentColor = hasActiveTimer ? Color.omniRed : Color.omniAccent
        return Button(action: {
            if hasActiveTimer {
                timerManager.stopTimer()
            } else {
                timerManager.startTimer(durationSeconds: 25 * 60, label: "Focus")
            }
        }) {
            HStack(spacing: 5) {
                Image(systemName: hasActiveTimer ? "stop.circle.fill" : "timer")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(accentColor)
                Text(hasActiveTimer ? "Stop Focus Timer" : "Start 25m Focus")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(Color.omniTextPrimary)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 26)
            .background(accentColor.opacity(0.14))
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(accentColor.opacity(increaseContrast ? 0.85 : 0.45), lineWidth: increaseContrast ? 1.5 : 1)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(OmniTactileButtonStyle())
        .help(hasActiveTimer ? "Stop and clear the active focus timer" : "Start a 25-minute Focus timer in the Dynamic Island")
        .accessibilityLabel(hasActiveTimer ? "Stop Focus Timer" : "Start 25m Focus")
        .accessibilityHint(hasActiveTimer ? "Stops and dismisses the current focus countdown timer" : "Starts a 25-minute focus timer in the notch Dynamic Island")
    }
    
    private var syncMediaActionCapsule: some View {
        Button(action: {
            Task { await mediaMonitor.syncRunningPlayersMetadata() }
        }) {
            HStack(spacing: 5) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(Color.omniTextSecondary)
                Text("Sync Music / Spotify")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(Color.omniTextPrimary)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 26)
            .background(Color.omniPillBackground)
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(increaseContrast ? Color.omniBorderHover : Color.omniBorder, lineWidth: increaseContrast ? 1.5 : 1)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(OmniTactileButtonStyle())
        .help("Fetch current track metadata from already-running Music or Spotify apps")
        .accessibilityLabel("Sync Music or Spotify")
        .accessibilityHint("Refreshes Now Playing track info from running Music or Spotify apps without launching closed apps")
    }
    
    private var systemAndWindowControlsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "macwindow.on.rectangle")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Color.omniAccent)
                    .accessibilityHidden(true)
                
                Text("SYSTEM CONTROLS & WINDOW TILING")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(Color.omniTextSecondary)
                    .tracking(0.6)
            }
            
            systemAccessibilityStatusRow
            
            Divider()
                .background(Color.omniBorder)
            
            Toggle(isOn: $viewModel.autoApproveSystemAndWindowControls) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Instant Safe Controls & Tiling")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Color.omniTextPrimary)
                    Text("Runs window snapping, Dark Mode, volume, and brightness immediately; Lock Screen, Sleep, and Wi-Fi power actions still require explicit confirmation")
                        .font(.system(size: 10))
                        .foregroundColor(Color.omniTextMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(SwitchToggleStyle(tint: Color.omniAccent))
            .accessibilityLabel("Instant Safe Controls and Tiling")
            .accessibilityValue(viewModel.autoApproveSystemAndWindowControls ? "Enabled" : "Disabled")
            .accessibilityHint("Automatically runs reversible window tiling, appearance, volume, and brightness controls while keeping Lock Screen, Sleep, and Wi-Fi power confirmation prompts enabled")
            
            Divider()
                .background(Color.omniBorder)
            
            windowSnapGapSelector
        }
        .minimalCard(padding: 14, cornerRadius: 10)
    }
    
    private var clipboardAndShelfSection: some View {
        let maxOptions = ClipboardHistoryManager.allowedMaxItemsOptions
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0
        
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "doc.on.clipboard.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Color.omniAccent)
                    .accessibilityHidden(true)
                
                Text("CLIPBOARD & NOTCH SHELF")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(Color.omniTextSecondary)
                    .tracking(0.6)
                
                Spacer(minLength: 6)
                
                Text("\(clipboardManager.entries.count) saved")
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundColor(Color.omniTextSecondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Color.omniPillBackground)
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .stroke(increaseContrast ? Color.omniBorderHover : Color.omniBorder, lineWidth: strokeWidth)
                    )
                    .accessibilityLabel("\(clipboardManager.entries.count) clipboard entries stored")
            }
            
            Toggle(isOn: $viewModel.enableClipboardHistory) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Capture Clipboard History")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Color.omniTextPrimary)
                    Text("Saves copied text, links, images, and files while skipping password managers and transient pastes")
                        .font(.system(size: 10))
                        .foregroundColor(Color.omniTextMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(SwitchToggleStyle(tint: Color.omniAccent))
            .accessibilityLabel("Capture Clipboard History")
            .accessibilityValue(viewModel.enableClipboardHistory ? "Enabled" : "Disabled")
            .accessibilityHint("Observes macOS pasteboard changes while excluding concealed password manager entries")
            
            Toggle(isOn: $viewModel.persistEncryptedClipboardHistory) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Persist Encrypted History (AES-GCM)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Color.omniTextPrimary)
                    Text("Encrypts history with a 256-bit macOS Keychain key; disabling wipes the encrypted file")
                        .font(.system(size: 10))
                        .foregroundColor(Color.omniTextMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(SwitchToggleStyle(tint: Color.omniAccent))
            .accessibilityLabel("Persist Encrypted History (AES-GCM)")
            .accessibilityValue(viewModel.persistEncryptedClipboardHistory ? "Enabled" : "Disabled")
            .accessibilityHint("Stores clipboard history encrypted at rest on disk using AES-GCM")
            
            // Max Items Picker (25 / 50 / 100)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text("Max Items")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(Color.omniTextPrimary)
                    Spacer(minLength: 8)
                    Text("\(viewModel.clipboardMaxItems) entries")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundColor(Color.omniAccent)
                        .accessibilityHidden(true)
                }
                
                HStack(spacing: 6) {
                    ForEach(maxOptions, id: \.self) { option in
                        let isSelected = (viewModel.clipboardMaxItems == option)
                        Button(action: {
                            if reduceMotion {
                                viewModel.clipboardMaxItems = option
                            } else {
                                withAnimation(.easeInOut(duration: 0.15)) {
                                    viewModel.clipboardMaxItems = option
                                }
                            }
                        }) {
                            Text("\(option)")
                                .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium, design: .monospaced))
                                .fixedSize(horizontal: true, vertical: false)
                                .foregroundColor(isSelected ? Color.omniTextPrimary : Color.omniTextSecondary)
                                .frame(maxWidth: .infinity, minHeight: 28)
                                .background(
                                    isSelected
                                        ? Color.omniAccent.opacity(increaseContrast ? 0.20 : 0.14)
                                        : Color.omniInputSurface
                                )
                                .clipShape(Capsule())
                                .overlay(
                                    Capsule()
                                        .stroke(
                                            isSelected
                                                ? Color.omniAccent.opacity(increaseContrast ? 0.95 : 0.65)
                                                : (increaseContrast ? Color.omniBorderHover : Color.omniBorder),
                                            lineWidth: isSelected ? 1.5 : strokeWidth
                                        )
                                )
                                .contentShape(Capsule())
                        }
                        .buttonStyle(OmniTactileButtonStyle())
                        .help("Retain up to \(option) unpinned clipboard items")
                        .accessibilityLabel("Max clipboard items \(option)")
                        .accessibilityValue(isSelected ? "Selected" : "Available")
                        .accessibilityHint("Caps unpinned clipboard history at \(option) items")
                        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                    }
                }
            }
            
            Divider()
                .background(Color.omniBorder)
            
            Toggle(isOn: $viewModel.enableNotchFileShelf) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Enable Notch Drop Shelf")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Color.omniTextPrimary)
                    Text("Adds a drag-and-drop staging shelf tab inside the notch Dynamic Island (\(shelfManager.items.count) staged)")
                        .font(.system(size: 10))
                        .foregroundColor(Color.omniTextMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(SwitchToggleStyle(tint: Color.omniAccent))
            .accessibilityLabel("Enable Notch Drop Shelf")
            .accessibilityValue(viewModel.enableNotchFileShelf ? "Enabled" : "Disabled")
            .accessibilityHint("Shows the Shelf tab in the Dynamic Island for staging files, links, and snippets")
            
            Toggle(isOn: $viewModel.enableDragToNotchAutoExpand) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Auto-Expand Shelf on Notch Drag")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(viewModel.enableNotchFileShelf ? Color.omniTextPrimary : Color.omniTextMuted)
                    Text("Expands directly to the Shelf when dragging items toward the camera notch (honors Fullscreen Behavior)")
                        .font(.system(size: 10))
                        .foregroundColor(Color.omniTextMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(SwitchToggleStyle(tint: Color.omniAccent))
            .disabled(!viewModel.enableNotchFileShelf)
            .opacity(viewModel.enableNotchFileShelf ? 1.0 : 0.6)
            .accessibilityLabel("Auto-Expand Shelf on Notch Drag")
            .accessibilityValue(viewModel.enableDragToNotchAutoExpand ? "Enabled" : "Disabled")
            .accessibilityHint("Automatically opens the Shelf tab when dragging external items toward the top notch")
            
            Divider()
                .background(Color.omniBorder)
            
            Toggle(isOn: $viewModel.autoApproveClipboardAndShelf) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Instant Agent Clipboard & Shelf Actions")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Color.omniTextPrimary)
                    Text("Auto-approves copy, pin, transform, and shelf stage/reveal; paste, delete, and shelf clear confirm via Safety Gate")
                        .font(.system(size: 10))
                        .foregroundColor(Color.omniTextMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(SwitchToggleStyle(tint: Color.omniAccent))
            .accessibilityLabel("Instant Agent Clipboard and Shelf Actions")
            .accessibilityValue(viewModel.autoApproveClipboardAndShelf ? "Enabled" : "Disabled")
            .accessibilityHint("Auto-approves copy, pin, transform, and shelf staging or reveal while requiring confirmation for paste, delete, and shelf clear")
            
            Divider()
                .background(Color.omniBorder)
            
            excludedClipboardAppsSection
            
            Divider()
                .background(Color.omniBorder)
            
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    openClipboardCapsuleButton
                    openShelfCapsuleButton
                    Spacer(minLength: 4)
                    clearClipboardHistoryCapsuleButton
                }
                
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        openClipboardCapsuleButton
                        openShelfCapsuleButton
                        Spacer(minLength: 0)
                    }
                    clearClipboardHistoryCapsuleButton
                }
            }
            .padding(.top, 2)
        }
        .minimalCard(padding: 14, cornerRadius: 10)
    }
    
    private var openClipboardCapsuleButton: some View {
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0
        return Button(action: {
            viewModel.openClipboardHistoryInNotch()
        }) {
            HStack(spacing: 5) {
                Image(systemName: "doc.on.clipboard")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(Color.omniAccent)
                    .accessibilityHidden(true)
                Text("Open Clipboard (⌥⇧V)")
                    .font(.system(size: 10, weight: .semibold))
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundColor(Color.omniTextPrimary)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 26)
            .background(Color.omniAccent.opacity(0.12))
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(Color.omniAccent.opacity(increaseContrast ? 0.90 : 0.45), lineWidth: strokeWidth)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(OmniTactileButtonStyle())
        .help("Open Clipboard History inside the Dynamic Island (⌥⇧V)")
        .accessibilityLabel("Open Clipboard History")
        .accessibilityHint("Expands the Dynamic Island to the Clipboard tab using Option Shift V")
    }
    
    private var openShelfCapsuleButton: some View {
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0
        return Button(action: {
            viewModel.openNotchShelfInNotch()
        }) {
            HStack(spacing: 5) {
                Image(systemName: "tray.and.arrow.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(viewModel.enableNotchFileShelf ? Color.omniTextSecondary : Color.omniTextMuted)
                    .accessibilityHidden(true)
                Text("Open Shelf")
                    .font(.system(size: 10, weight: .semibold))
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundColor(viewModel.enableNotchFileShelf ? Color.omniTextPrimary : Color.omniTextMuted)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 26)
            .background(Color.omniPillBackground)
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(increaseContrast ? Color.omniBorderHover : Color.omniBorder, lineWidth: strokeWidth)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(OmniTactileButtonStyle())
        .disabled(!viewModel.enableNotchFileShelf)
        .opacity(viewModel.enableNotchFileShelf ? 1.0 : 0.55)
        .help(viewModel.enableNotchFileShelf ? "Open Notch Drop Shelf inside the Dynamic Island" : "Enable Notch Drop Shelf above first")
        .accessibilityLabel("Open Notch Shelf")
        .accessibilityHint("Expands the Dynamic Island to the Notch Drop Shelf tab")
    }
    
    private var clearClipboardHistoryCapsuleButton: some View {
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 0
        return Button(action: {
            viewModel.clearClipboardHistory(includePinned: true)
        }) {
            HStack(spacing: 5) {
                Image(systemName: "trash.fill")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(.white)
                    .accessibilityHidden(true)
                Text("Clear History")
                    .font(.system(size: 10, weight: .bold))
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundColor(.white)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 26)
            .background(Color.omniDestructiveFill)
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(increaseContrast ? Color.omniBorderHover : Color.clear, lineWidth: strokeWidth)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(OmniTactileButtonStyle())
        .help("Clear all stored clipboard history and wipe the encrypted store")
        .accessibilityLabel("Clear Clipboard History")
        .accessibilityHint("Deletes all saved clipboard history entries and wipes the encrypted disk file")
    }
    
    private var excludedClipboardAppsSection: some View {
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0
        let customBundleIDs = clipboardManager.excludedBundleIdentifiers
            .subtracting(ClipboardPrivacyConstants.defaultExcludedBundleIdentifiers)
            .sorted()
        let builtInLabels = ["1Password", "Bitwarden", "Keychain Access", "KeePassXC"]
        
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Excluded Apps")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(Color.omniTextPrimary)
                    Text("Never capture copies from built-in password managers or custom excluded apps")
                        .font(.system(size: 9.5))
                        .foregroundColor(Color.omniTextMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                
                Spacer(minLength: 8)
                
                Button(action: chooseExcludedClipboardApps) {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 9.5, weight: .bold))
                            .accessibilityHidden(true)
                        Text("Add App…")
                            .font(.system(size: 10, weight: .semibold))
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .foregroundColor(Color.omniAccent)
                    .padding(.horizontal, 9)
                    .frame(minHeight: 26)
                    .background(Color.omniAccent.opacity(0.10))
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .stroke(Color.omniAccent.opacity(increaseContrast ? 0.90 : 0.45), lineWidth: strokeWidth)
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .help("Choose an application to exclude from Clipboard History")
                .accessibilityLabel("Add excluded application")
                .accessibilityHint("Opens a file picker to exclude a macOS application from clipboard capture")
            }
            
            SettingsChipFlowLayout(spacing: 6) {
                ForEach(builtInLabels, id: \.self) { label in
                    HStack(spacing: 4) {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundColor(Color.omniTextSecondary)
                            .accessibilityHidden(true)
                        Text(label)
                            .font(.system(size: 9.5, weight: .medium, design: .rounded))
                            .fixedSize(horizontal: true, vertical: false)
                            .foregroundColor(Color.omniTextSecondary)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .background(Color.omniPillBackground)
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .stroke(increaseContrast ? Color.omniBorderHover : Color.omniBorder, lineWidth: strokeWidth)
                    )
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Built-in excluded app: \(label)")
                }
                
                ForEach(customBundleIDs, id: \.self) { bundleID in
                    let appDisplayName = excludedAppDisplayName(for: bundleID)
                    Button(action: {
                        clipboardManager.excludedBundleIdentifiers.remove(bundleID)
                    }) {
                        HStack(spacing: 4) {
                            Text(appDisplayName)
                                .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                                .fixedSize(horizontal: true, vertical: false)
                                .foregroundColor(Color.omniTextPrimary)
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundColor(Color.omniTextSecondary)
                                .accessibilityHidden(true)
                        }
                        .padding(.horizontal, 8)
                        .frame(minHeight: 24)
                        .background(Color.omniAccent.opacity(0.12))
                        .clipShape(Capsule())
                        .overlay(
                            Capsule()
                                .stroke(Color.omniAccent.opacity(increaseContrast ? 0.85 : 0.40), lineWidth: strokeWidth)
                        )
                        .contentShape(Capsule())
                    }
                    .buttonStyle(OmniTactileButtonStyle())
                    .help("Remove \(appDisplayName) (\(bundleID)) from excluded apps")
                    .accessibilityLabel("Remove \(appDisplayName) from excluded apps")
                    .accessibilityHint("Allows Clipboard History to capture items copied from \(appDisplayName)")
                }
            }
        }
    }
    
    private func chooseExcludedClipboardApps() {
        let panel = NSOpenPanel()
        panel.title = "Exclude Applications from Clipboard History"
        panel.message = "Select macOS applications whose copied items OmniDesk should ignore."
        panel.prompt = "Exclude"
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        
        let applySelection: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK else { return }
            var updated = clipboardManager.excludedBundleIdentifiers
            for appURL in panel.urls {
                if let bundleID = Bundle(url: appURL)?.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !bundleID.isEmpty {
                    updated.insert(bundleID)
                }
            }
            clipboardManager.excludedBundleIdentifiers = updated
        }
        
        if let hostWindow = NSApp.keyWindow ?? SettingsWindowController.shared.window {
            panel.beginSheetModal(for: hostWindow, completionHandler: applySelection)
        } else {
            panel.begin(completionHandler: applySelection)
        }
    }
    
    private func excludedAppDisplayName(for bundleID: String) -> String {
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let name = FileManager.default.displayName(atPath: appURL.path)
            if name.hasSuffix(".app") {
                return String(name.dropLast(4))
            }
            if !name.isEmpty {
                return name
            }
        }
        return bundleID
    }
    
    private var shortcutsAndFilesSection: some View {
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0
        let totalAllowlistedFolders = 3 + viewModel.finderCustomFolderPaths.count
        
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "folder.badge.gearshape")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Color.omniAccent)
                    .accessibilityHidden(true)
                
                Text("SHORTCUTS & FILE AUTOMATION")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(Color.omniTextSecondary)
                    .tracking(0.6)
                
                Spacer(minLength: 6)
                
                Text("\(totalAllowlistedFolders) folders")
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundColor(Color.omniTextSecondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Color.omniPillBackground)
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .stroke(increaseContrast ? Color.omniBorderHover : Color.omniBorder, lineWidth: strokeWidth)
                    )
                    .accessibilityLabel("\(totalAllowlistedFolders) allowlisted Finder folders")
            }
            
            defaultProtectedFoldersSection
            
            Divider()
                .background(Color.omniBorder)
            
            customAllowedFoldersSection
            
            Divider()
                .background(Color.omniBorder)
            
            shortcutTimeoutSelector
            
            Divider()
                .background(Color.omniBorder)
            
            Toggle(isOn: $viewModel.finderIncludeHiddenFiles) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Include Hidden Dotfiles")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Color.omniTextPrimary)
                    Text("Includes files starting with '.' during Spotlight searches, directory inspections, and cleanup previews")
                        .font(.system(size: 10))
                        .foregroundColor(Color.omniTextMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(SwitchToggleStyle(tint: Color.omniAccent))
            .accessibilityLabel("Include Hidden Dotfiles")
            .accessibilityValue(viewModel.finderIncludeHiddenFiles ? "Enabled" : "Disabled")
            .accessibilityHint("Controls whether hidden dotfiles are included in Finder searches, inspections, and organization previews")
            
            Toggle(isOn: $viewModel.autoApproveSafeFileReveal) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Auto-Approve Reveal in Finder")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Color.omniTextPrimary)
                    Text("Reveals matched files in Finder immediately; organizing, moves, renames, Trash, and running Shortcuts always require confirmation")
                        .font(.system(size: 10))
                        .foregroundColor(Color.omniTextMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(SwitchToggleStyle(tint: Color.omniAccent))
            .accessibilityLabel("Auto-Approve Reveal in Finder")
            .accessibilityValue(viewModel.autoApproveSafeFileReveal ? "Enabled" : "Disabled")
            .accessibilityHint("Skips confirmation for revealing items in Finder while always requiring confirmation for organizing, moves, renames, Trash, and running Shortcuts")
            
            Divider()
                .background(Color.omniBorder)
            
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    listShortcutsCapsuleButton
                    previewDownloadsCleanupCapsuleButton
                    Spacer(minLength: 0)
                }
                
                VStack(alignment: .leading, spacing: 6) {
                    listShortcutsCapsuleButton
                    previewDownloadsCleanupCapsuleButton
                }
            }
            .padding(.top, 2)
        }
        .minimalCard(padding: 14, cornerRadius: 10)
    }
    
    private var defaultProtectedFoldersSection: some View {
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0
        let defaultFolders = ["Downloads", "Desktop", "Documents"]
        
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Default Protected Folders")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(Color.omniTextPrimary)
                    Text("Standard user folders allowlisted for Finder search and governed by macOS Files & Folders privacy")
                        .font(.system(size: 9.5))
                        .foregroundColor(Color.omniTextMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                
                Spacer(minLength: 8)
                
                Button(action: {
                    viewModel.openFilesAndFoldersPrivacySettings()
                }) {
                    HStack(spacing: 3) {
                        Text("Privacy Settings")
                            .font(.system(size: 10, weight: .medium))
                            .fixedSize(horizontal: true, vertical: false)
                        Image(systemName: "arrow.up.forward.square")
                            .font(.system(size: 9.5, weight: .medium))
                            .accessibilityHidden(true)
                    }
                    .foregroundColor(Color.omniTextPrimary)
                    .padding(.horizontal, 9)
                    .frame(minHeight: 26)
                    .background(Color.omniPillBackground)
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .stroke(increaseContrast ? Color.omniBorderHover : Color.omniBorder, lineWidth: strokeWidth)
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .help("Open macOS Privacy & Security Files and Folders settings")
                .accessibilityLabel("Files and Folders Privacy Settings")
                .accessibilityHint("Opens macOS System Settings Privacy and Security Files and Folders pane")
            }
            
            SettingsChipFlowLayout(spacing: 6) {
                ForEach(defaultFolders, id: \.self) { folderName in
                    HStack(spacing: 4) {
                        Image(systemName: "folder.fill")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundColor(Color.omniAccent)
                            .accessibilityHidden(true)
                        Text(folderName)
                            .font(.system(size: 9.5, weight: .medium, design: .rounded))
                            .fixedSize(horizontal: true, vertical: false)
                            .foregroundColor(Color.omniTextPrimary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.omniPillBackground)
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .stroke(increaseContrast ? Color.omniBorderHover : Color.omniBorder, lineWidth: strokeWidth)
                    )
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Default protected folder: \(folderName)")
                    .accessibilityValue("Allowlisted; governed by macOS Files and Folders privacy")
                }
            }
        }
    }
    
    private var customAllowedFoldersSection: some View {
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0
        
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Custom Allowed Folders")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(Color.omniTextPrimary)
                    Text("Grant persistent Security-Scoped Bookmark access to extra folders")
                        .font(.system(size: 9.5))
                        .foregroundColor(Color.omniTextMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                
                Spacer(minLength: 8)
                
                Button(action: {
                    viewModel.addFinderCustomFolder()
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 9.5, weight: .bold))
                            .accessibilityHidden(true)
                        Text("Add Folder…")
                            .font(.system(size: 10, weight: .semibold))
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .foregroundColor(Color.omniAccent)
                    .padding(.horizontal, 9)
                    .frame(minHeight: 26)
                    .background(Color.omniAccent.opacity(0.10))
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .stroke(Color.omniAccent.opacity(increaseContrast ? 0.90 : 0.45), lineWidth: strokeWidth)
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .help("Choose an additional folder to allow for Finder search and organization")
                .accessibilityLabel("Add custom allowed folder")
                .accessibilityHint("Opens a directory picker to grant Finder automation access to another folder")
            }
            
            if viewModel.finderCustomFolderPaths.isEmpty {
                Text("No custom folders added — file automation stays scoped to Downloads, Desktop, and Documents.")
                    .font(.system(size: 9.5))
                    .foregroundColor(Color.omniTextMuted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                SettingsChipFlowLayout(spacing: 6) {
                    ForEach(viewModel.finderCustomFolderPaths, id: \.self) { folderPath in
                        let folderName = customFolderDisplayName(for: folderPath)
                        Button(action: {
                            if reduceMotion {
                                viewModel.removeFinderCustomFolder(path: folderPath)
                            } else {
                                withAnimation(.easeInOut(duration: 0.15)) {
                                    viewModel.removeFinderCustomFolder(path: folderPath)
                                }
                            }
                        }) {
                            HStack(spacing: 4) {
                                Image(systemName: "folder.fill")
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .foregroundColor(Color.omniAccent)
                                    .accessibilityHidden(true)
                                Text(folderName)
                                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                                    .foregroundColor(Color.omniTextPrimary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .frame(maxWidth: 220, alignment: .leading)
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundColor(Color.omniTextSecondary)
                                    .accessibilityHidden(true)
                            }
                            .padding(.horizontal, 8)
                            .frame(minHeight: 26)
                            .background(Color.omniAccent.opacity(increaseContrast ? 0.18 : 0.12))
                            .clipShape(Capsule())
                            .overlay(
                                Capsule()
                                    .stroke(Color.omniAccent.opacity(increaseContrast ? 0.85 : 0.40), lineWidth: strokeWidth)
                            )
                            .contentShape(Capsule())
                        }
                        .buttonStyle(OmniTactileButtonStyle())
                        .help("Remove \(folderPath) from allowed Finder folders")
                        .accessibilityLabel("Remove custom folder \(folderName)")
                        .accessibilityValue(folderPath)
                        .accessibilityHint("Removes \(folderPath) from OmniDesk custom Finder automation folders")
                    }
                }
            }
        }
    }
    
    private var shortcutTimeoutSelector: some View {
        let timeoutOptions = [15, 25, 45, 60]
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0
        
        return VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("Shortcut Execution Timeout")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(Color.omniTextPrimary)
                    Spacer(minLength: 8)
                    Text("\(viewModel.shortcutExecutionTimeoutSeconds)s")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundColor(Color.omniAccent)
                        .accessibilityHidden(true)
                }
                Text("Maximum runtime before cancelling unresponsive Apple Shortcuts runs")
                    .font(.system(size: 9.5))
                    .foregroundColor(Color.omniTextMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            
            HStack(spacing: 6) {
                ForEach(timeoutOptions, id: \.self) { seconds in
                    let isSelected = (viewModel.shortcutExecutionTimeoutSeconds == seconds)
                    Button(action: {
                        if reduceMotion {
                            viewModel.shortcutExecutionTimeoutSeconds = seconds
                        } else {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                viewModel.shortcutExecutionTimeoutSeconds = seconds
                            }
                        }
                    }) {
                        Text("\(seconds)s")
                            .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium, design: .monospaced))
                            .fixedSize(horizontal: true, vertical: false)
                            .foregroundColor(isSelected ? Color.omniTextPrimary : Color.omniTextSecondary)
                            .frame(maxWidth: .infinity, minHeight: 28)
                            .background(
                                isSelected
                                    ? Color.omniAccent.opacity(increaseContrast ? 0.20 : 0.14)
                                    : Color.omniInputSurface
                            )
                            .clipShape(Capsule())
                            .overlay(
                                Capsule()
                                    .stroke(
                                        isSelected
                                            ? Color.omniAccent.opacity(increaseContrast ? 0.95 : 0.65)
                                            : (increaseContrast ? Color.omniBorderHover : Color.omniBorder),
                                        lineWidth: isSelected ? 1.5 : strokeWidth
                                    )
                            )
                            .contentShape(Capsule())
                    }
                    .buttonStyle(OmniTactileButtonStyle())
                    .help("Set Apple Shortcuts execution timeout to \(seconds) seconds")
                    .accessibilityLabel("Shortcut execution timeout \(seconds) seconds")
                    .accessibilityValue(isSelected ? "Selected" : "Available")
                    .accessibilityHint("Cancels unresponsive Apple Shortcuts executions after \(seconds) seconds")
                    .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                }
            }
        }
    }
    
    private var listShortcutsCapsuleButton: some View {
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0
        return Button(action: {
            let vm = viewModel
            runIslandQuickActionFromSettings {
                vm.runListShortcutsInIsland()
            }
        }) {
            HStack(spacing: 5) {
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(Color.omniAccent)
                    .accessibilityHidden(true)
                Text("List Shortcuts")
                    .font(.system(size: 10, weight: .semibold))
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundColor(Color.omniTextPrimary)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 26)
            .background(Color.omniAccent.opacity(0.12))
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(Color.omniAccent.opacity(increaseContrast ? 0.90 : 0.45), lineWidth: strokeWidth)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(OmniTactileButtonStyle())
        .help("List installed Apple Shortcuts inside the Dynamic Island")
        .accessibilityLabel("List Shortcuts")
        .accessibilityHint("Closes Settings, loads installed Apple Shortcuts, and displays them in the Dynamic Island")
    }
    
    private var previewDownloadsCleanupCapsuleButton: some View {
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0
        return Button(action: {
            let vm = viewModel
            runIslandQuickActionFromSettings {
                vm.runDownloadsCleanupPreviewInIsland()
            }
        }) {
            HStack(spacing: 5) {
                Image(systemName: "sparkles")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(Color.omniTextSecondary)
                    .accessibilityHidden(true)
                Text("Preview Downloads Cleanup")
                    .font(.system(size: 10, weight: .semibold))
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundColor(Color.omniTextPrimary)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 26)
            .background(Color.omniPillBackground)
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(increaseContrast ? Color.omniBorderHover : Color.omniBorder, lineWidth: strokeWidth)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(OmniTactileButtonStyle())
        .help("Run a dry-run Downloads organization preview inside the Dynamic Island without moving any files")
        .accessibilityLabel("Preview Downloads Cleanup")
        .accessibilityHint("Closes Settings and generates a dry-run preview of how top-level Downloads files would be categorized in the Dynamic Island without moving files")
    }
    
    private func runIslandQuickActionFromSettings(_ action: @escaping @MainActor @Sendable () -> Void) {
        closeSettings()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            MainActor.assumeIsolated {
                action()
            }
        }
    }
    
    private func customFolderDisplayName(for path: String) -> String {
        let name = URL(fileURLWithPath: path).lastPathComponent
        return name.isEmpty ? path : name
    }
    
    private var systemAccessibilityStatusRow: some View {
        let isTrusted = viewModel.isAccessibilityTrusted
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0
        let statusTint = isTrusted ? Color.omniEmerald : Color.omniAmber
        
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                Text("Accessibility (AXUIElement)")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(Color.omniTextPrimary)
                    .lineLimit(1)
                
                Spacer(minLength: 6)
                
                HStack(spacing: 4) {
                    Image(systemName: isTrusted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .font(.system(size: 9.5, weight: .semibold))
                        .accessibilityHidden(true)
                    Text(isTrusted ? "Granted" : "Required")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                }
                .foregroundColor(statusTint)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(statusTint.opacity(0.12))
                .clipShape(Capsule())
                .overlay(
                    Capsule()
                        .stroke(statusTint.opacity(increaseContrast ? 0.80 : 0.35), lineWidth: strokeWidth)
                )
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Accessibility permission")
                .accessibilityValue(isTrusted ? "Granted" : "Required")
            }
            
            HStack(alignment: .center, spacing: 8) {
                Text("Required for window tiling, multi-display moves, and Lock Screen hotkey")
                    .font(.system(size: 9.5))
                    .foregroundColor(Color.omniTextMuted)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                
                Spacer(minLength: 8)
                
                HStack(spacing: 6) {
                    if !isTrusted {
                        Button(action: {
                            _ = viewModel.requestAccessibilityPermission()
                        }) {
                            Text("Grant")
                                .font(.system(size: 10, weight: .semibold))
                                .fixedSize(horizontal: true, vertical: false)
                                .foregroundColor(Color.omniAccent)
                                .padding(.horizontal, 9)
                                .frame(minHeight: 26)
                                .background(Color.omniAccent.opacity(0.12))
                                .clipShape(Capsule())
                                .overlay(
                                    Capsule()
                                        .stroke(Color.omniAccent.opacity(increaseContrast ? 0.90 : 0.45), lineWidth: strokeWidth)
                                )
                                .contentShape(Capsule())
                        }
                        .buttonStyle(OmniTactileButtonStyle())
                        .help("Prompt macOS for Accessibility permission")
                        .accessibilityLabel("Grant Accessibility permission")
                        .accessibilityValue("Required")
                        .accessibilityHint("Prompts macOS to grant Accessibility access for window tiling and system controls")
                    }
                    
                    Button(action: {
                        viewModel.refreshContextPermissions()
                        openSystemPrivacySettings(anchor: "Privacy_Accessibility")
                    }) {
                        HStack(spacing: 3) {
                            Text("Settings")
                                .font(.system(size: 10, weight: .medium))
                                .fixedSize(horizontal: true, vertical: false)
                            Image(systemName: "arrow.up.forward.square")
                                .font(.system(size: 9.5, weight: .medium))
                                .accessibilityHidden(true)
                        }
                        .foregroundColor(Color.omniTextSecondary)
                        .padding(.horizontal, 8)
                        .frame(minHeight: 26)
                        .background(Color.omniPillBackground)
                        .clipShape(Capsule())
                        .overlay(
                            Capsule()
                                .stroke(increaseContrast ? Color.omniBorderHover : Color.omniBorder, lineWidth: strokeWidth)
                        )
                        .contentShape(Capsule())
                    }
                    .buttonStyle(OmniTactileButtonStyle())
                    .help("Open macOS Privacy & Security Accessibility settings")
                    .accessibilityLabel("Open Accessibility in System Settings")
                    .accessibilityValue(isTrusted ? "Granted" : "Required")
                    .accessibilityHint("Opens macOS Privacy and Security Accessibility settings")
                }
            }
        }
    }
    
    private var windowSnapGapSelector: some View {
        let gapOptions: [Double] = [0, 4, 8, 12, 16]
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0
        
        return VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("Window Snap Gap")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(Color.omniTextPrimary)
                    Spacer(minLength: 8)
                    Text("\(Int(viewModel.windowTilingGap.rounded())) pt")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundColor(Color.omniAccent)
                        .accessibilityHidden(true)
                }
                Text("Outer screen margin and split gap between tiled windows")
                    .font(.system(size: 9.5))
                    .foregroundColor(Color.omniTextMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            
            HStack(spacing: 6) {
                ForEach(gapOptions, id: \.self) { gap in
                    let isSelected = abs(viewModel.windowTilingGap - gap) < 0.25
                    let gapLabel = "\(Int(gap)) pt"
                    
                    Button(action: {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.15)) {
                            viewModel.windowTilingGap = gap
                        }
                    }) {
                        Text(gapLabel)
                            .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium, design: .monospaced))
                            .foregroundColor(isSelected ? Color.omniTextPrimary : Color.omniTextSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.9)
                            .frame(maxWidth: .infinity, minHeight: 28)
                            .background(
                                isSelected
                                    ? Color.omniAccent.opacity(increaseContrast ? 0.20 : 0.14)
                                    : Color.omniInputSurface
                            )
                            .clipShape(Capsule())
                            .overlay(
                                Capsule()
                                    .stroke(
                                        isSelected
                                            ? Color.omniAccent.opacity(increaseContrast ? 0.95 : 0.65)
                                            : (increaseContrast ? Color.omniBorderHover : Color.omniBorder),
                                        lineWidth: isSelected ? 1.5 : strokeWidth
                                    )
                            )
                            .contentShape(Capsule())
                    }
                    .buttonStyle(OmniTactileButtonStyle())
                    .help("Set window tiling snap gap to \(Int(gap)) points")
                    .accessibilityLabel("Window snap gap \(Int(gap)) points")
                    .accessibilityValue(isSelected ? "Selected" : "Available")
                    .accessibilityHint("Sets outer screen margin and split spacing between tiled windows to \(Int(gap)) points")
                    .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                }
            }
        }
    }
    
    private func fullscreenBehaviorLabel(_ mode: FullscreenBehaviorMode) -> String {
        switch mode {
        case .autoHide:
            return "Auto-Hide Panel"
        case .suppressHoverOnly:
            return "Disable Hover Only"
        case .alwaysShow:
            return "Always Show"
        }
    }
    
    private func fullscreenBehaviorSummary(_ mode: FullscreenBehaviorMode) -> String {
        switch mode {
        case .autoHide:
            return "Hides notch panel during fullscreen apps or videos; hotkeys and wake word still summon it"
        case .suppressHoverOnly:
            return "Keeps notch visible in fullscreen while blocking accidental hover expansion"
        case .alwaysShow:
            return "Keeps notch hover expansion and Live Activities active in fullscreen Spaces"
        }
    }
    
    private func calendarLeadTimeLabel(_ minutes: Int) -> String {
        minutes <= 0 ? "Off (0)" : "\(minutes) min"
    }
    
    private func openSystemPrivacySettings(anchor: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") else {
            return
        }
        NSWorkspace.shared.open(url)
    }
    
    private func closeSettings() {
        dismiss()
        if SettingsWindowController.shared.window?.isVisible == true {
            SettingsWindowController.shared.window?.close()
        }
    }
}

/// Flowing horizontal layout wrapping variable-width capsule chips cleanly onto subsequent rows.
private struct SettingsChipFlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > 0 && currentX + size.width > maxWidth {
                currentX = 0
                currentY += rowHeight + spacing
                rowHeight = 0
            }
            usedWidth = max(usedWidth, currentX + size.width)
            currentX += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: proposal.width ?? usedWidth, height: currentY + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > bounds.minX && currentX + size.width > bounds.maxX {
                currentX = bounds.minX
                currentY += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: currentX, y: currentY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: size.width, height: size.height)
            )
            currentX += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// Reusable permission row displaying macOS TCC status and direct grant / System Settings actions.
private struct ContextPermissionRow: View {
    let title: String
    let subtitle: String
    let isAuthorized: Bool
    let onRequestPermission: () -> Void
    let onOpenSettings: () -> Void
    
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    
    var body: some View {
        let increaseContrast = (colorSchemeContrast == .increased)
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0
        
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 8) {
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(Color.omniTextPrimary)
                    .lineLimit(1)
                
                Spacer(minLength: 6)
                
                HStack(spacing: 4) {
                    Image(systemName: isAuthorized ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text(isAuthorized ? "Authorized" : "Not Granted")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                }
                .foregroundColor(isAuthorized ? Color.omniEmerald : Color.omniAmber)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background((isAuthorized ? Color.omniEmerald : Color.omniAmber).opacity(0.12))
                .clipShape(Capsule())
                .overlay(
                    Capsule()
                        .stroke((isAuthorized ? Color.omniEmerald : Color.omniAmber).opacity(increaseContrast ? 0.75 : 0.35), lineWidth: strokeWidth)
                )
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(title) status: \(isAuthorized ? "Authorized" : "Not Granted")")
            }
            
            HStack(alignment: .center, spacing: 8) {
                Text(subtitle)
                    .font(.system(size: 9.5))
                    .foregroundColor(Color.omniTextMuted)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                
                Spacer(minLength: 8)
                
                HStack(spacing: 6) {
                    if !isAuthorized {
                        Button(action: onRequestPermission) {
                            Text("Grant")
                                .font(.system(size: 10, weight: .semibold))
                                .fixedSize(horizontal: true, vertical: false)
                                .foregroundColor(Color.omniAccent)
                                .padding(.horizontal, 9)
                                .frame(minHeight: 26)
                                .background(Color.omniAccent.opacity(0.10))
                                .clipShape(Capsule())
                                .overlay(
                                    Capsule()
                                        .stroke(Color.omniAccent.opacity(increaseContrast ? 0.85 : 0.45), lineWidth: strokeWidth)
                                )
                                .contentShape(Capsule())
                        }
                        .buttonStyle(OmniTactileButtonStyle())
                        .help("Prompt macOS for \(title) permission")
                        .accessibilityLabel("Grant \(title) permission")
                        .accessibilityHint("Triggers the macOS permission prompt")
                    }
                    
                    Button(action: onOpenSettings) {
                        HStack(spacing: 3) {
                            Text("Settings")
                                .font(.system(size: 10, weight: .medium))
                                .fixedSize(horizontal: true, vertical: false)
                            Image(systemName: "arrow.up.forward.square")
                                .font(.system(size: 9.5, weight: .medium))
                        }
                        .foregroundColor(Color.omniTextSecondary)
                        .padding(.horizontal, 8)
                        .frame(minHeight: 26)
                        .background(Color.omniPillBackground)
                        .clipShape(Capsule())
                        .overlay(
                            Capsule()
                                .stroke(increaseContrast ? Color.omniBorderHover : Color.omniBorder, lineWidth: strokeWidth)
                        )
                        .contentShape(Capsule())
                    }
                    .buttonStyle(OmniTactileButtonStyle())
                    .help("Open System Settings for \(title)")
                    .accessibilityLabel("Open \(title) in System Settings")
                    .accessibilityHint("Opens macOS Privacy & Security settings")
                }
            }
        }
    }
}

#Preview {
    DashboardView()
}
