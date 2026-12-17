//
//  DynamicIslandContainerView.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 31/10/26.
//

import SwiftUI
import Combine
import AppKit

private struct IslandHeightPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 {
            value = next
        }
    }
}

private struct ExpandedBodyHeightPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 {
            value = next
        }
    }
}

private struct ReplyContentHeightPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 {
            value = next
        }
    }
}

private struct HeaderHeightPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 {
            value = next
        }
    }
}

/// Custom continuous Bezier Dynamic Island silhouette with top concave bezel ears and deep rounded bottom corners.
struct DynamicIslandNotchShape: Shape, InsettableShape {
    var topCurveRadius: CGFloat
    var bottomCornerRadius: CGFloat
    var insetAmount: CGFloat = 0
    
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topCurveRadius, bottomCornerRadius) }
        set {
            topCurveRadius = newValue.first
            bottomCornerRadius = newValue.second
        }
    }
    
    func inset(by amount: CGFloat) -> some InsettableShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }
    
    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: insetAmount, dy: insetAmount)
        guard r.width > 4, r.height > 4 else { return Path() }
        
        let topR = min(topCurveRadius, min(r.height * 0.35, r.width * 0.22))
        let botR = min(bottomCornerRadius, min(max(4, r.height - topR), r.width * 0.35))
        
        var path = Path()
        // Outer top-left flare starting flush at top bezel
        path.move(to: CGPoint(x: r.minX, y: r.minY))
        // Concave flare curving inward into the left edge
        path.addQuadCurve(
            to: CGPoint(x: r.minX + topR, y: r.minY + topR),
            control: CGPoint(x: r.minX + topR, y: r.minY)
        )
        // Left vertical edge down to bottom-left curve
        path.addLine(to: CGPoint(x: r.minX + topR, y: r.maxY - botR))
        // Generous rounded bottom-left Dynamic Island curve
        path.addQuadCurve(
            to: CGPoint(x: r.minX + topR + botR, y: r.maxY),
            control: CGPoint(x: r.minX + topR, y: r.maxY)
        )
        // Flat bottom edge
        path.addLine(to: CGPoint(x: r.maxX - topR - botR, y: r.maxY))
        // Generous rounded bottom-right Dynamic Island curve
        path.addQuadCurve(
            to: CGPoint(x: r.maxX - topR, y: r.maxY - botR),
            control: CGPoint(x: r.maxX - topR, y: r.maxY)
        )
        // Right vertical edge up to top-right flare
        path.addLine(to: CGPoint(x: r.maxX - topR, y: r.minY + topR))
        // Concave flare outward into top-right bezel
        path.addQuadCurve(
            to: CGPoint(x: r.maxX, y: r.minY),
            control: CGPoint(x: r.maxX - topR, y: r.minY)
        )
        path.closeSubpath()
        return path
    }
}

/// Active Live Activity tab selector for the expanded Dynamic Island strip.
private enum LiveActivitySourceKind: String, CaseIterable, Identifiable {
    case recording
    case timer
    case media
    case meeting

    var id: String { rawValue }

    var tabTitle: String {
        switch self {
        case .recording: return "Recording"
        case .timer: return "Timer"
        case .media: return "Media"
        case .meeting: return "Next Up"
        }
    }

    var iconName: String {
        switch self {
        case .recording: return "record.circle.fill"
        case .timer: return "timer"
        case .media: return "music.note"
        case .meeting: return "calendar.badge.clock"
        }
    }
}

/// Compact equalizer indicator responsive to active media playback state without continuous GPU redraws.
private struct LiveActivityEqualizerBars: View {
    let isPlaying: Bool
    var barCount: Int = 3
    var barWidth: CGFloat = 2
    var maxHeight: CGFloat = 11
    var spacing: CGFloat = 1.5
    var activeColor: Color = .omniEmerald

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .center, spacing: spacing) {
            ForEach(0..<barCount, id: \.self) { index in
                RoundedRectangle(cornerRadius: barWidth / 2)
                    .fill(isPlaying ? activeColor : DynamicIslandPalette.textMuted)
                    .frame(width: barWidth, height: barHeight(for: index))
            }
        }
        .frame(height: maxHeight)
        .animation(
            reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.82),
            value: isPlaying
        )
        .accessibilityHidden(true)
    }

    private func barHeight(for index: Int) -> CGFloat {
        guard isPlaying else {
            return max(3, maxHeight * 0.32)
        }
        let activeRatios: [CGFloat] = [0.92, 0.56, 0.84, 0.64]
        return max(3, maxHeight * activeRatios[index % activeRatios.count])
    }
}

/// Primary resident SwiftUI container rendering the Dynamic Island panel anchored to the notch.
public struct DynamicIslandContainerView: View {
    @ObservedObject var controller: DynamicIslandPanelController
    @ObservedObject var policyGate: SafetyPolicyGate = .shared
    @ObservedObject var activationEngine: VoiceActivationEngine = .shared
    @ObservedObject private var viewModel: MainViewModel = .shared
    @ObservedObject private var voiceService: VoiceService = .shared
    @ObservedObject private var timerManager: FocusTimerManager = .shared
    @ObservedObject private var mediaMonitor: MediaPlaybackMonitor = .shared
    @ObservedObject private var calendarMonitor: CalendarCountdownMonitor = .shared
    @ObservedObject private var clipboardManager: ClipboardHistoryManager = .shared
    @ObservedObject private var shelfManager: NotchShelfManager = .shared
    @ObservedObject private var meetingManager: MeetingNotesManager = .shared
    
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    
    @State private var textInput: String = ""
    @State private var isEditingArguments: Bool = false
    @State private var editedArgumentsText: String = ""
    @State private var argumentEditError: String? = nil
    @State private var isHovered: Bool = false
    @State private var measuredReplyHeight: CGFloat = 0
    @State private var measuredHeaderHeight: CGFloat = 28
    @State private var measuredExpandedBodyHeight: CGFloat = 0
    @State private var preferredLiveActivitySource: LiveActivitySourceKind?
    @FocusState private var isCommandFieldFocused: Bool
    @FocusState private var isArgumentsEditorFocused: Bool
    
    public init(controller: DynamicIslandPanelController) {
        self.controller = controller
    }
    
    private var increaseContrast: Bool {
        colorSchemeContrast == .increased
    }
    
    public var body: some View {
        ZStack(alignment: .top) {
            if controller.isExpanded {
                expandedView
                    .allowsHitTesting(controller.isExpanded)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .asymmetric(
                                insertion: .opacity.combined(with: .scale(scale: 0.76, anchor: .top)),
                                removal: .opacity.combined(with: .scale(scale: 0.76, anchor: .top))
                            )
                    )
            } else {
                collapsedPillView
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .preferredColorScheme(.dark)
        .animation(
            reduceMotion ? .easeInOut(duration: 0.12) : .spring(response: 0.26, dampingFraction: 0.86),
            value: controller.isExpanded
        )
        .animation(
            reduceMotion ? .easeInOut(duration: 0.12) : .easeInOut(duration: 0.2),
            value: policyGate.activeRequest?.id
        )
        .onPreferenceChange(IslandHeightPreferenceKey.self) { newHeight in
            DispatchQueue.main.async {
                guard controller.isExpanded, newHeight > 0 else { return }
                controller.updateExpandedHeight(newHeight, deferShrink: !reduceMotion)
            }
        }
        .onChange(of: controller.isExpanded) { _, expanded in
            if expanded && controller.activeIslandTab == .assistant && controller.expansionReason == .pinned && policyGate.activeRequest == nil && !isCursorDictating {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                    guard controller.isExpanded,
                          controller.activeIslandTab == .assistant,
                          controller.expansionReason == .pinned,
                          policyGate.activeRequest == nil,
                          !isCursorDictating else { return }
                    isCommandFieldFocused = true
                }
            } else if !expanded {
                isCommandFieldFocused = false
                isArgumentsEditorFocused = false
            }
        }
        .onChange(of: controller.expansionReason) { _, reason in
            if controller.isExpanded && controller.activeIslandTab == .assistant && reason == .pinned && policyGate.activeRequest == nil && !isCursorDictating {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    guard controller.isExpanded,
                          controller.activeIslandTab == .assistant,
                          controller.expansionReason == .pinned,
                          policyGate.activeRequest == nil,
                          !isCursorDictating else { return }
                    isCommandFieldFocused = true
                }
            }
        }
        .onChange(of: controller.activeIslandTab) { _, newTab in
            if newTab == .assistant && controller.isExpanded && controller.expansionReason == .pinned && policyGate.activeRequest == nil && !isCursorDictating {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) {
                    guard controller.isExpanded,
                          controller.activeIslandTab == .assistant,
                          controller.expansionReason == .pinned,
                          policyGate.activeRequest == nil,
                          !isCursorDictating else { return }
                    isCommandFieldFocused = true
                }
            } else if newTab != .assistant {
                isCommandFieldFocused = false
            }
        }
        .onChange(of: policyGate.activeRequest?.id) { _, _ in
            isEditingArguments = false
            isArgumentsEditorFocused = false
            argumentEditError = nil
            editedArgumentsText = ""
        }
        .onChange(of: isCommandFieldFocused) { _, focused in
            let hasDraft = !textInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            controller.setCommandInputActive(focused || hasDraft)
        }
        .onChange(of: textInput) { _, newValue in
            let hasDraft = !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            controller.setCommandInputActive(isCommandFieldFocused || hasDraft)
        }
        .onChange(of: viewModel.latestAssistantReply) { _, newValue in
            if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                measuredReplyHeight = 0
            }
        }
        .onChange(of: timerManager.activeTimer?.id) { _, newTimerId in
            if newTimerId != nil {
                preferredLiveActivitySource = .timer
            }
        }
        .onAppear {
            setupVoiceBinding()
        }
    }
    
    private var isVoiceRecording: Bool {
        voiceService.state == .recording || activationEngine.state == .recording
    }
    
    private var liveAudioLevel: Float {
        max(voiceService.audioLevel, activationEngine.audioLevel)
    }
    
    // MARK: - Live Activity State Helpers
    
    private var activeTimer: FocusTimerSnapshot? {
        viewModel.enableNotchLiveActivities ? timerManager.activeTimer : nil
    }
    
    private var activeMedia: NowPlayingSnapshot? {
        guard viewModel.enableNotchLiveActivities,
              let snapshot = mediaMonitor.nowPlaying,
              snapshot.isActive else {
            return nil
        }
        return snapshot
    }
    
    private var activeMeeting: UpcomingMeetingSnapshot? {
        guard viewModel.enableNotchLiveActivities, viewModel.calendarLeadMinutes > 0 else {
            return nil
        }
        return calendarMonitor.nextMeeting
    }
    
    private var shouldShowLiveActivityStrip: Bool {
        meetingManager.isRecordingOrPaused || activeTimer != nil || activeMedia != nil || activeMeeting != nil
    }
    
    private var availableLiveActivitySources: [LiveActivitySourceKind] {
        var sources: [LiveActivitySourceKind] = []
        if meetingManager.isRecordingOrPaused {
            sources.append(.recording)
        }
        if activeTimer != nil {
            sources.append(.timer)
        }
        if activeMedia != nil {
            sources.append(.media)
        }
        if activeMeeting != nil {
            sources.append(.meeting)
        }
        return sources
    }
    
    private var resolvedLiveActivitySource: LiveActivitySourceKind? {
        let sources = availableLiveActivitySources
        if let preferred = preferredLiveActivitySource, sources.contains(preferred) {
            return preferred
        }
        return sources.first
    }
    
    private func timerAccentColor(_ timer: FocusTimerSnapshot) -> Color {
        switch timer.state {
        case .running: return Color.omniAccent
        case .paused: return Color.omniAmber
        case .completed: return Color.omniEmerald
        }
    }
    
    private func meetingCountdownLabel(_ meeting: UpcomingMeetingSnapshot) -> String {
        let cached = calendarMonitor.countdownBadgeText.trimmingCharacters(in: .whitespacesAndNewlines)
        return cached.isEmpty ? meeting.countdownLabel() : cached
    }
    
    // MARK: - Collapsed Notch Pill View
    
    private var collapsedPillView: some View {
        let notchShape = DynamicIslandNotchShape(topCurveRadius: controller.hasNotch ? 2 : 4, bottomCornerRadius: controller.hasNotch ? 8 : 11)
        let strokeOpacity: Double = {
            if increaseContrast { return controller.hasNotch && controller.collapsedWingWidth <= 0 && !isHovered ? 0.24 : 0.45 }
            if isHovered { return 0.28 }
            return controller.hasNotch ? 0.0 : 0.14
        }()
        let pillStrokeColor = increaseContrast
            ? DynamicIslandPalette.highContrastSurfaceStroke.opacity(strokeOpacity > 0 ? 1.0 : 0.0)
            : DynamicIslandPalette.textPrimary.opacity(strokeOpacity)
        let pillStrokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0
        
        return ZStack {
            if controller.hasNotch {
                if controller.collapsedWingWidth > 0 {
                    collapsedNotchWingsView(notchShape: notchShape, strokeOpacity: strokeOpacity)
                } else {
                    // Hidden stealth cutout matching physical notch bounds until hovered or active
                    notchShape
                        .fill(Color.black)
                        .overlay(
                            notchShape
                                .inset(by: 0.5)
                                .stroke(pillStrokeColor, lineWidth: pillStrokeWidth)
                        )
                }
            } else {
                HStack(spacing: 4) {
                    collapsedStatusGlyph
                    
                    Text(collapsedCompactText)
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundColor(DynamicIslandPalette.textPrimary)
                        .lineLimit(1)
                        .layoutPriority(1)
                    
                    if controller.collapsedWingWidth > 0, let liveCue = collapsedNonNotchLiveCue {
                        HStack(spacing: 3) {
                            Image(systemName: liveCue.iconName)
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundColor(liveCue.color)
                            
                            Text(liveCue.text)
                                .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .contentTransition(reduceMotion ? .identity : .numericText())
                                .foregroundColor(DynamicIslandPalette.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(DynamicIslandPalette.controlFill)
                        .clipShape(Capsule())
                    }
                    
                    Spacer(minLength: 4)
                    
                    Image(systemName: "chevron.down")
                        .font(.system(size: 7.5, weight: .bold))
                        .foregroundColor(DynamicIslandPalette.textSecondary)
                }
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    notchShape
                        .fill(Color.black)
                        .overlay(
                            notchShape
                                .inset(by: 0.5)
                                .stroke(pillStrokeColor, lineWidth: pillStrokeWidth)
                        )
                        .shadow(color: Color.black.opacity(0.4), radius: 2, y: 1)
                )
            }
        }
        .frame(
            width: max(100, controller.collapsedContentSize.width),
            height: max(24, controller.collapsedContentSize.height)
        )
        .animation(
            reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.86),
            value: controller.collapsedWingWidth
        )
        .contentShape(notchShape)
        .onTapGesture {
            controller.setExpanded(true, reason: .pinned)
        }
        .onHover { hovering in
            isHovered = hovering
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("OmniDesk Dynamic Island")
        .accessibilityValue(collapsedAccessibilityValue)
        .accessibilityHint("Click or hover to expand OmniDesk assistant and live activity controls")
        .accessibilityAddTraits(.isButton)
    }
    
    private func collapsedNotchWingsView(notchShape: DynamicIslandNotchShape, strokeOpacity: Double) -> some View {
        let centerNotchWidth = max(150, controller.activeNotchRect.width)
        return HStack(spacing: 0) {
            collapsedLeftWingContent
                .padding(.leading, 8)
                .padding(.trailing, 4)
                .frame(width: controller.collapsedWingWidth)
                .frame(maxHeight: .infinity)
            
            Color.black
                .frame(width: centerNotchWidth)
                .frame(maxHeight: .infinity)
            
            collapsedRightWingContent
                .padding(.leading, 4)
                .padding(.trailing, 8)
                .frame(width: controller.collapsedWingWidth)
                .frame(maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(notchShape.fill(Color.black))
        .clipShape(notchShape)
        .overlay(
            notchShape
                .inset(by: 0.5)
                .stroke(
                    increaseContrast
                        ? DynamicIslandPalette.highContrastSurfaceStroke
                        : DynamicIslandPalette.textPrimary.opacity(max(strokeOpacity, 0.16)),
                    lineWidth: increaseContrast ? 1.5 : 1
                )
        )
    }
    
    @ViewBuilder
    private var collapsedLeftWingContent: some View {
        if meetingManager.isRecordingOrPaused {
            let isPaused = (meetingManager.state == .paused)
            HStack(spacing: 3) {
                Image(systemName: "circle.fill")
                    .font(.system(size: 6.5))
                    .foregroundColor(isPaused ? Color.omniAmber : Color.omniRed)
                    .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion && !isPaused)
                    .accessibilityHidden(true)

                Text(isPaused ? "PAUSE" : "REC")
                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                    .foregroundColor(isPaused ? Color.omniAmber : Color.omniRed)
                    .lineLimit(1)

                Text(meetingManager.formattedElapsedDuration)
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundColor(DynamicIslandPalette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if let timer = activeTimer {
            HStack(spacing: 4) {
                Image(systemName: timer.state == .completed ? "checkmark.circle.fill" : "timer")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(timerAccentColor(timer))
                
                Text(timer.state == .completed ? "Done" : timer.formattedRemaining)
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(reduceMotion ? .identity : .numericText())
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: timer.remainingSeconds)
                    .foregroundColor(DynamicIslandPalette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if let meeting = activeMeeting {
            HStack(spacing: 4) {
                Image(systemName: "calendar.badge.clock")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(Color.omniAmber)
                
                Text(meetingCountdownLabel(meeting))
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(reduceMotion ? .identity : .numericText())
                    .foregroundColor(DynamicIslandPalette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else if let media = activeMedia {
            HStack(spacing: 4) {
                Image(systemName: media.isGenericSystemAudio ? "waveform" : "music.note")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(media.playbackState == .playing ? Color.omniEmerald : DynamicIslandPalette.textSecondary)
                
                Text(media.isGenericSystemAudio ? media.playerName : media.title)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundColor(DynamicIslandPalette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            collapsedStatusGlyph
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    
    @ViewBuilder
    private var collapsedRightWingContent: some View {
        if meetingManager.isRecordingOrPaused && activeMedia == nil && activeTimer == nil && activeMeeting == nil {
            if meetingManager.state == .paused {
                HStack(spacing: 3) {
                    Image(systemName: "pause.fill")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundColor(Color.omniAmber)
                    Text("Meeting")
                        .font(.system(size: 9, weight: .medium, design: .rounded))
                        .foregroundColor(DynamicIslandPalette.textSecondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                HStack(spacing: 4) {
                    LiveActivityEqualizerBars(
                        isPlaying: true,
                        barCount: 3,
                        barWidth: 2,
                        maxHeight: max(5, min(12, CGFloat(meetingManager.liveAudioLevel * 18) + 7)),
                        spacing: 1.5,
                        activeColor: Color.omniRed
                    )
                    Text("Mic")
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                        .foregroundColor(Color.omniRed)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        } else if let media = activeMedia {
            if media.playbackState == .playing {
                HStack(spacing: 4) {
                    if activeTimer != nil || activeMeeting != nil {
                        Image(systemName: media.isGenericSystemAudio ? "waveform" : "music.note")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundColor(Color.omniEmerald)
                    }
                    LiveActivityEqualizerBars(
                        isPlaying: true,
                        barCount: 3,
                        barWidth: 2,
                        maxHeight: 11,
                        spacing: 1.5,
                        activeColor: Color.omniEmerald
                    )
                    if activeTimer == nil && activeMeeting == nil {
                        Image(systemName: "play.fill")
                            .font(.system(size: 7.5, weight: .bold))
                            .foregroundColor(Color.omniEmerald)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                HStack(spacing: 3) {
                    Image(systemName: "pause.fill")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundColor(Color.omniAmber)
                    Text("Paused")
                        .font(.system(size: 9.5, weight: .medium, design: .rounded))
                        .foregroundColor(DynamicIslandPalette.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        } else if let timer = activeTimer, let meeting = activeMeeting {
            HStack(spacing: 3.5) {
                Image(systemName: "calendar.badge.clock")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(Color.omniAmber)
                
                Text(meetingCountdownLabel(meeting))
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(reduceMotion ? .identity : .numericText())
                    .foregroundColor(DynamicIslandPalette.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .accessibilityLabel("\(timer.label) active, meeting \(meetingCountdownLabel(meeting))")
        } else if let timer = activeTimer {
            HStack(spacing: 4) {
                ZStack {
                    Circle()
                        .stroke(DynamicIslandPalette.controlFill, lineWidth: 2)
                    Circle()
                        .trim(from: 0, to: timer.state == .completed ? 1.0 : max(0.06, timer.progress))
                        .stroke(
                            timerAccentColor(timer),
                            style: StrokeStyle(lineWidth: 2, lineCap: .round)
                        )
                        .rotationEffect(.degrees(-90))
                    if timer.state == .paused {
                        Image(systemName: "pause.fill")
                            .font(.system(size: 5.5, weight: .bold))
                            .foregroundColor(Color.omniAmber)
                    } else if timer.state == .completed {
                        Image(systemName: "checkmark")
                            .font(.system(size: 5.5, weight: .bold))
                            .foregroundColor(Color.omniEmerald)
                    } else {
                        Circle()
                            .fill(Color.omniAccent)
                            .frame(width: 3.5, height: 3.5)
                    }
                }
                .frame(width: 13, height: 13)
                
                Text(timer.state == .paused ? "Paused" : (timer.state == .completed ? "Done" : timer.label))
                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                    .foregroundColor(DynamicIslandPalette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        } else if let meeting = activeMeeting {
            HStack(spacing: 3.5) {
                Image(systemName: meeting.meetingURL != nil ? "video.fill" : "calendar")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(meeting.meetingURL != nil ? Color.omniEmerald : Color.omniAmber)
                
                Text(meeting.title)
                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                    .foregroundColor(DynamicIslandPalette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        } else {
            Circle()
                .fill(viewModel.status == .idle ? Color.omniEmerald : Color.omniAmber)
                .frame(width: 5.5, height: 5.5)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }
    
    private var collapsedNonNotchLiveCue: (iconName: String, text: String, color: Color)? {
        if meetingManager.isRecordingOrPaused {
            let isPaused = (meetingManager.state == .paused)
            return (
                isPaused ? "pause.circle.fill" : "record.circle.fill",
                isPaused ? "Paused \(meetingManager.formattedElapsedDuration)" : "REC \(meetingManager.formattedElapsedDuration)",
                isPaused ? Color.omniAmber : Color.omniRed
            )
        }
        if let timer = activeTimer {
            let text = timer.state == .completed ? "Done" : timer.formattedRemaining
            return (timer.state == .completed ? "checkmark.circle.fill" : "timer", text, timerAccentColor(timer))
        }
        if let meeting = activeMeeting {
            return ("calendar.badge.clock", meetingCountdownLabel(meeting), Color.omniAmber)
        }
        if let media = activeMedia {
            let label = media.isGenericSystemAudio ? media.playerName : media.title
            let icon = media.playbackState == .playing ? (media.isGenericSystemAudio ? "waveform" : "music.note") : "pause.fill"
            let color = media.playbackState == .playing ? Color.omniEmerald : Color.omniAmber
            return (icon, label, color)
        }
        return nil
    }
    
    private var collapsedAccessibilityValue: String {
        var parts = [collapsedCompactText]
        if meetingManager.isRecordingOrPaused {
            parts.append("Meeting recording \(meetingManager.state == .paused ? "paused" : "active") at \(meetingManager.formattedElapsedDuration)")
        }
        if let timer = activeTimer {
            parts.append("\(timer.label) \(timer.state == .completed ? "completed" : "\(timer.formattedRemaining) remaining")")
        }
        if let media = activeMedia {
            let stateWord = media.playbackState == .playing ? "Playing" : "Paused"
            parts.append("\(stateWord) \(media.title)")
        }
        if let meeting = activeMeeting {
            parts.append("\(meeting.title) \(meetingCountdownLabel(meeting))")
        }
        return parts.joined(separator: ", ")
    }
    
    private var isCursorDictating: Bool {
        if case .cursorDictation = viewModel.captureMode {
            return true
        }
        return false
    }
    
    private var cursorDictationTargetAppName: String? {
        if case .cursorDictation(_, let targetApp) = viewModel.captureMode {
            let trimmed = targetApp?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let trimmed, !trimmed.isEmpty {
                return trimmed
            }
        }
        return nil
    }
    
    private var collapsedCompactText: String {
        if activationEngine.isMuted {
            return "Muted"
        } else if case .error = activationEngine.state {
            return "Mic Error"
        } else if isCursorDictating {
            return "Dictating..."
        } else if activationEngine.state == .awake {
            return "Yes Boss"
        } else if isVoiceRecording {
            return "Listening..."
        } else if policyGate.activeRequest != nil {
            return "Approval"
        } else if viewModel.status != .idle || activationEngine.state == .processing {
            return "Thinking..."
        } else if activationEngine.isWakeWordEnabled {
            let kw = activationEngine.wakeDetector.config.activeKeyword
            return kw == "HEY NEXUS" ? "Hey Nexus" : (kw == "NEXUS" ? "Nexus" : "Dhuli")
        } else {
            return "OmniDesk"
        }
    }
    
    @ViewBuilder
    private var collapsedStatusGlyph: some View {
        if activationEngine.isMuted {
            Image(systemName: "mic.slash.fill")
                .foregroundColor(Color.omniRed)
                .font(.system(size: 8.5, weight: .bold))
        } else if case .error = activationEngine.state {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(Color.omniAmber)
                .font(.system(size: 8.5, weight: .bold))
        } else if activationEngine.state == .awake {
            Image(systemName: "sparkles")
                .foregroundColor(Color.omniAccent)
                .font(.system(size: 8.5, weight: .bold))
                .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
        } else if isVoiceRecording {
            HStack(spacing: 1.5) {
                ForEach(0..<3, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 1)
                        .fill(Color.omniAccent)
                        .frame(
                            width: 2,
                            height: reduceMotion
                                ? CGFloat(5 + (index % 2) * 3)
                                : max(4, CGFloat(liveAudioLevel * 16) + CGFloat(index * 2))
                        )
                }
            }
            .frame(height: 12)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: liveAudioLevel)
            .accessibilityHidden(true)
        } else if isCursorDictating {
            Image(systemName: "text.cursor")
                .foregroundColor(Color.omniAccent)
                .font(.system(size: 8.5, weight: .bold))
        } else if policyGate.activeRequest != nil {
            Image(systemName: "exclamationmark.shield.fill")
                .symbolRenderingMode(.multicolor)
                .font(.system(size: 8.5, weight: .bold))
        } else if activationEngine.isWakeWordEnabled {
            Circle()
                .fill(Color.omniAccent)
                .frame(width: 5.5, height: 5.5)
                .shadow(color: Color.omniAccent.opacity(0.8), radius: 3)
        } else {
            Circle()
                .fill(viewModel.status == .idle ? Color.omniEmerald : Color.omniAmber)
                .frame(width: 5.5, height: 5.5)
                .shadow(color: (viewModel.status == .idle ? Color.omniEmerald : Color.omniAmber).opacity(0.6), radius: 2.5)
        }
    }
    
    // MARK: - Expanded Island View
    
    private var expandedView: some View {
        let expandedShape = DynamicIslandNotchShape(topCurveRadius: 10, bottomCornerRadius: 24)
        let topPadding: CGFloat = controller.hasNotch ? 10 : 12
        let headerMinHeight: CGFloat = controller.hasNotch ? max(28, controller.activeNotchRect.height - 8) : 28
        let effectiveHeaderHeight = max(headerMinHeight, measuredHeaderHeight)
        let chromeOverhead: CGFloat = topPadding + effectiveHeaderHeight + 12 + 16 + 14 + 2
        let maxBodyHeight = max(120, controller.maxExpandedContentHeight - max(76, ceil(chromeOverhead)))
        let targetBodyHeight = min(
            max(measuredExpandedBodyHeight > 0 ? measuredExpandedBodyHeight : 120, 100),
            maxBodyHeight
        )
        let targetTotalHeight = topPadding + effectiveHeaderHeight + 12 + targetBodyHeight + 16 + 14 + 2
        
        return VStack(spacing: 12) {
            // Header Bar & Mode Tabs (pinned cleanly above scrolling body)
            VStack(spacing: 8) {
                headerBar
                    .frame(minHeight: headerMinHeight)

                if policyGate.activeRequest == nil {
                    islandTabSwitcher
                }
            }
            .background(
                GeometryReader { headerProxy in
                    Color.clear.preference(key: HeaderHeightPreferenceKey.self, value: headerProxy.size.height)
                }
            )
            
            // Content Card: bounded cleanly below headerBar so neither header nor bottom curves ever clip
            boundedExpandedBody(maxBodyHeight: maxBodyHeight)
        }
        .padding(.horizontal, 22)
        .padding(.top, topPadding)
        .padding(.bottom, 16)
        .frame(width: controller.expandedContentWidth)
        .background(
            expandedShape
                .fill(
                    LinearGradient(
                        colors: reduceTransparency
                            ? [DynamicIslandPalette.opaqueSurface, DynamicIslandPalette.opaqueSurface]
                            : [Color.black.opacity(0.96), DynamicIslandPalette.surface],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            .clipShape(expandedShape)
            .overlay(
                expandedShape
                    .inset(by: 0.75)
                    .stroke(
                        LinearGradient(
                            colors: [
                                DynamicIslandPalette.specularHighlight.opacity(increaseContrast ? 0.95 : 0.75),
                                Color.clear,
                                Color.clear
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
            )
            .overlay(
                expandedShape
                    .inset(by: 0.5)
                    .stroke(
                        increaseContrast ? DynamicIslandPalette.highContrastSurfaceStroke : DynamicIslandPalette.surfaceStroke,
                        lineWidth: increaseContrast ? 1.5 : 1
                    )
            )
            .shadow(color: Color.black.opacity(increaseContrast ? 0.65 : 0.50), radius: increaseContrast ? 8 : 12, y: 5)
        )
        .padding(.bottom, 14)
        .fixedSize(horizontal: false, vertical: true)
        .preference(key: IslandHeightPreferenceKey.self, value: controller.isExpanded ? targetTotalHeight : 0)
        .onPreferenceChange(HeaderHeightPreferenceKey.self) { newHeaderHeight in
            DispatchQueue.main.async {
                if abs(measuredHeaderHeight - newHeaderHeight) > 1 {
                    measuredHeaderHeight = newHeaderHeight
                }
            }
        }
        .onPreferenceChange(ExpandedBodyHeightPreferenceKey.self) { newHeight in
            DispatchQueue.main.async {
                if abs(measuredExpandedBodyHeight - newHeight) > 1 {
                    measuredExpandedBodyHeight = newHeight
                }
            }
        }
    }
    
    @ViewBuilder
    private func boundedExpandedBody(maxBodyHeight: CGFloat) -> some View {
        let isSelfScrollingTab = (policyGate.activeRequest == nil)
            && (controller.activeIslandTab == .clipboard || controller.activeIslandTab == .meetings || (controller.activeIslandTab == .shelf && viewModel.enableNotchFileShelf))
        let isOverflowing = !isSelfScrollingTab && (measuredExpandedBodyHeight > maxBodyHeight)
        let resolvedHeight = min(
            max(measuredExpandedBodyHeight > 0 ? measuredExpandedBodyHeight : 120, min(100, maxBodyHeight)),
            maxBodyHeight
        )
        
        ScrollView(.vertical, showsIndicators: isOverflowing) {
            expandedBodyMeasurer(maxBodyHeight: maxBodyHeight)
        }
        .scrollDisabled(!isOverflowing)
        .frame(height: resolvedHeight)
        .animation(
            reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.86),
            value: measuredExpandedBodyHeight
        )
    }
    
    private func expandedBodyMeasurer(maxBodyHeight: CGFloat) -> some View {
        expandedBodyContent(maxBodyHeight: maxBodyHeight)
            .fixedSize(horizontal: false, vertical: true)
            .background(
                GeometryReader { geo in
                    Color.clear.preference(key: ExpandedBodyHeightPreferenceKey.self, value: geo.size.height)
                }
            )
    }
    
    @ViewBuilder
    private func expandedBodyContent(maxBodyHeight: CGFloat) -> some View {
        if let request = policyGate.activeRequest {
            approvalCard(request)
        } else {
            switch controller.activeIslandTab {
            case .assistant:
                standardAssistantBody
            case .meetings:
                MeetingNotesNotchTabView(
                    controller: controller,
                    meetingManager: meetingManager,
                    maxAvailableHeight: maxBodyHeight
                )
            case .clipboard:
                DynamicIslandClipboardView(
                    controller: controller,
                    viewModel: viewModel,
                    clipboardManager: clipboardManager,
                    maxAvailableHeight: maxBodyHeight
                )
            case .shelf:
                if viewModel.enableNotchFileShelf {
                    DynamicIslandNotchShelfView(
                        controller: controller,
                        viewModel: viewModel,
                        shelfManager: shelfManager,
                        maxAvailableHeight: maxBodyHeight
                    )
                } else {
                    standardAssistantBody
                }
            }
        }
    }
    
    private var availableIslandTabs: [DynamicIslandTab] {
        if viewModel.enableNotchFileShelf {
            return [.assistant, .meetings, .clipboard, .shelf]
        }
        return [.assistant, .meetings, .clipboard]
    }
    
    private var islandTabSwitcher: some View {
        let strokeColor = increaseContrast ? DynamicIslandPalette.highContrastInputStroke : DynamicIslandPalette.inputStroke
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0
        
        return HStack(spacing: 6) {
            ForEach(availableIslandTabs) { tab in
                let isSelected = (controller.activeIslandTab == tab)
                let badgeCount: Int = {
                    switch tab {
                    case .assistant: return 0
                    case .meetings: return meetingManager.savedNotes.count
                    case .clipboard: return clipboardManager.entries.count
                    case .shelf: return shelfManager.items.count
                    }
                }()
                
                Button(action: {
                    controller.pinExpansion()
                    if reduceMotion {
                        controller.activeIslandTab = tab
                    } else {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            controller.activeIslandTab = tab
                        }
                    }
                }) {
                    HStack(spacing: 4.5) {
                        Image(systemName: tab.iconName)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(isSelected ? Color.omniAccent : DynamicIslandPalette.textSecondary)
                            .accessibilityHidden(true)
                        
                        Text(tab.displayName)
                            .font(.system(size: 10.5, weight: isSelected ? .bold : .semibold, design: .rounded))
                            .fixedSize(horizontal: true, vertical: false)
                            .foregroundColor(isSelected ? DynamicIslandPalette.textPrimary : DynamicIslandPalette.textSecondary)
                        
                        if badgeCount > 0 {
                            Text("\(badgeCount)")
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .fixedSize(horizontal: true, vertical: false)
                                .foregroundColor(isSelected ? DynamicIslandPalette.textPrimary : DynamicIslandPalette.textMuted)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(
                                    isSelected
                                        ? Color.omniAccent.opacity(0.28)
                                        : DynamicIslandPalette.inputFill
                                )
                                .clipShape(Capsule())
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(minHeight: 26)
                    .background(
                        isSelected
                            ? Color.omniAccent.opacity(reduceTransparency ? 0.30 : 0.20)
                            : DynamicIslandPalette.controlFill
                    )
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .stroke(
                                isSelected ? Color.omniAccent.opacity(increaseContrast ? 0.95 : 0.72) : strokeColor,
                                lineWidth: strokeWidth
                            )
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .help(tabHelpText(for: tab))
                .accessibilityLabel("\(tab.displayName) tab")
                .accessibilityValue(tabAccessibilityValue(tab: tab, isSelected: isSelected, count: badgeCount))
                .accessibilityHint("Switches the Dynamic Island view to \(tab.displayName)")
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            }
            
            Spacer(minLength: 0)
        }
    }
    
    private func tabHelpText(for tab: DynamicIslandTab) -> String {
        switch tab {
        case .assistant:
            return "Voice & command assistant"
        case .meetings:
            return "Bot-free local meeting recording & notes archive"
        case .clipboard:
            return "Smart Clipboard History (⌥⇧V)"
        case .shelf:
            return "Notch Drag-and-Drop File Shelf"
        }
    }
    
    private func tabAccessibilityValue(tab: DynamicIslandTab, isSelected: Bool, count: Int) -> String {
        let stateText = isSelected ? "Selected" : "Available"
        guard count > 0, tab != .assistant else {
            return stateText
        }
        return "\(stateText), \(count) items"
    }
    
    private var headerBar: some View {
        let strokeColor = increaseContrast ? DynamicIslandPalette.highContrastInputStroke : DynamicIslandPalette.inputStroke
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 0.8
        return HStack {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .symbolRenderingMode(.hierarchical)
                    .foregroundColor(Color.omniAccent)
                    .font(.system(size: 13, weight: .bold))
                    .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion && viewModel.status == .processing)
                    .accessibilityHidden(true)
                
                Text(controller.hasNotch ? "OmniDesk" : "OmniDesk Assistant")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundColor(DynamicIslandPalette.textPrimary)
                    .lineLimit(1)
            }
            
            if controller.hasNotch {
                Spacer()
                    .frame(minWidth: max(120, controller.activeNotchRect.width + 6))
            } else {
                Spacer()
            }
            
            HStack(spacing: 5) {
                // Microphone mute toggle button
                Button(action: {
                    controller.pinExpansion()
                    activationEngine.toggleMute()
                }) {
                    Image(systemName: activationEngine.isMuted ? "mic.slash.fill" : "mic.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(activationEngine.isMuted ? Color.omniRed : DynamicIslandPalette.textSecondary)
                        .frame(width: 26, height: 26)
                        .background(DynamicIslandPalette.controlFill)
                        .clipShape(Circle())
                        .overlay(Circle().stroke(strokeColor, lineWidth: strokeWidth))
                        .contentShape(Circle())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .help("Toggle microphone listening (⌥⇧M)")
                .accessibilityLabel(activationEngine.isMuted ? "Unmute microphone" : "Mute microphone")
                .accessibilityValue(activationEngine.isMuted ? "Muted" : "Active")
                .accessibilityHint("Toggles hands-free microphone listening using Option Shift M")
                
                // Dashboard & Tasks button
                Button(action: openDashboard) {
                    Image(systemName: "checklist")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(DynamicIslandPalette.textSecondary)
                        .frame(width: 26, height: 26)
                        .background(DynamicIslandPalette.controlFill)
                        .clipShape(Circle())
                        .overlay(Circle().stroke(strokeColor, lineWidth: strokeWidth))
                        .contentShape(Circle())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .keyboardShortcut("d", modifiers: .command)
                .help("Open Dashboard & Tasks (⌘D)")
                .accessibilityLabel("Open Dashboard and Tasks")
                .accessibilityHint("Opens the OmniDesk Dashboard window")
                
                // Settings button
                Button(action: openSettings) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(DynamicIslandPalette.textSecondary)
                        .frame(width: 26, height: 26)
                        .background(DynamicIslandPalette.controlFill)
                        .clipShape(Circle())
                        .overlay(Circle().stroke(strokeColor, lineWidth: strokeWidth))
                        .contentShape(Circle())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .help("Settings & Customization")
                .accessibilityLabel("Settings and Customization")
                .accessibilityHint("Opens the OmniDesk Settings window")
                
                // Collapse button
                Button(action: { controller.setExpanded(false, reason: .collapsed) }) {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(DynamicIslandPalette.textSecondary)
                        .frame(width: 26, height: 26)
                        .background(DynamicIslandPalette.controlFill)
                        .clipShape(Circle())
                        .overlay(Circle().stroke(strokeColor, lineWidth: strokeWidth))
                        .contentShape(Circle())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .keyboardShortcut(policyGate.activeRequest == nil ? KeyboardShortcut(.escape, modifiers: []) : nil)
                .help("Collapse Island (Esc)")
                .accessibilityLabel("Collapse Dynamic Island")
                .accessibilityHint("Collapses the Dynamic Island back to the notch using Escape")
            }
        }
    }
    
    // MARK: - Approval Card View
    
    private func approvalCard(_ request: PendingConfirmationRequest) -> some View {
        let strokeColor = increaseContrast ? DynamicIslandPalette.highContrastInputStroke : DynamicIslandPalette.inputStroke
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0
        
        return VStack(alignment: .leading, spacing: 10) {
            // Header with Risk & Timeout Countdown
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.shield.fill")
                        .symbolRenderingMode(.multicolor)
                        .font(.system(size: 15))
                        .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion && request.timeoutRemaining <= 10)
                        .accessibilityHidden(true)
                    
                    Text("Action Approval Required")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundColor(DynamicIslandPalette.textPrimary)
                }
                
                Spacer()
                
                // Timeout Badge
                HStack(spacing: 4) {
                    Image(systemName: "timer")
                        .font(.system(size: 9))
                        .accessibilityHidden(true)
                    Text("\(request.timeoutRemaining)s")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .monospacedDigit()
                        .contentTransition(reduceMotion ? .identity : .numericText())
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: request.timeoutRemaining)
                }
                .foregroundColor(request.timeoutRemaining <= 10 ? Color.omniRed : Color.omniAmber)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(DynamicIslandPalette.controlFill)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(strokeColor, lineWidth: increaseContrast ? 1.5 : 0.8))
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Expires in \(request.timeoutRemaining) seconds")
                
                Text(request.riskLevel.rawValue.uppercased())
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Color.omniRed.opacity(0.24))
                    .foregroundColor(Color.omniRed)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(Color.omniRed.opacity(increaseContrast ? 0.7 : 0.35), lineWidth: strokeWidth))
                    .accessibilityLabel("Risk level \(request.riskLevel.rawValue)")
            }
            
            // Description & Tool
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Tool: \(request.toolName)")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundColor(DynamicIslandPalette.textSecondary)
                    Spacer()
                    Text("ID: \(request.connectorId)")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundColor(DynamicIslandPalette.textMuted)
                }
                
                Text(request.descriptionText)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(DynamicIslandPalette.textPrimary)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DynamicIslandPalette.inputFill)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(strokeColor, lineWidth: strokeWidth))
            }
            
            // Parameter Editor Toggle / View
            if isEditingArguments {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Edit Arguments (JSON):")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundColor(DynamicIslandPalette.textMuted)
                    
                    TextEditor(text: $editedArgumentsText)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(DynamicIslandPalette.textPrimary)
                        .focused($isArgumentsEditorFocused)
                        .frame(height: 55)
                        .padding(4)
                        .background(Color.black.opacity(0.55))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .overlay(
                            RoundedRectangle(cornerRadius: 4)
                                .stroke(argumentEditError != nil ? Color.omniRed : strokeColor, lineWidth: strokeWidth)
                        )
                        .accessibilityLabel("Tool arguments JSON editor")
                        .onChange(of: editedArgumentsText) { _, _ in
                            if argumentEditError != nil {
                                argumentEditError = nil
                            }
                        }
                    
                    if let argumentEditError {
                        Text(argumentEditError)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(Color.omniRed)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityLabel("JSON syntax error: \(argumentEditError)")
                    }
                }
            }
            
            // Action Buttons
            HStack(spacing: 8) {
                // Deny Button
                Button(action: { policyGate.rejectActiveRequest(timedOut: false) }) {
                    Text("Deny (⎋)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(DynamicIslandPalette.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .background(DynamicIslandPalette.controlFill)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(strokeColor, lineWidth: strokeWidth))
                        .contentShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(OmniTactileButtonStyle(focusCornerRadius: 6))
                .keyboardShortcut(.escape, modifiers: [])
                .accessibilityLabel("Deny \(request.toolName)")
                .accessibilityHint("Cancels the requested action using Escape")
                
                // Edit Button
                Button(action: toggleEditMode) {
                    Text(isEditingArguments ? "Done" : "Edit (E)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(DynamicIslandPalette.textPrimary)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 28)
                        .background(Color.omniAccent.opacity(0.26))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.omniAccent.opacity(increaseContrast ? 0.9 : 0.55), lineWidth: strokeWidth))
                        .contentShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(OmniTactileButtonStyle(focusCornerRadius: 6))
                .keyboardShortcut(isEditingArguments ? nil : KeyboardShortcut("e", modifiers: []))
                .accessibilityLabel(isEditingArguments ? "Finish editing arguments" : "Edit arguments")
                .accessibilityHint("Toggles the JSON argument editor")
                
                // Allow for Session (if reversible)
                if request.allowsSessionWhitelist {
                    Button(action: { policyGate.allowForSession() }) {
                        Text("Session")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(DynamicIslandPalette.textSecondary)
                            .padding(.horizontal, 8)
                            .frame(minHeight: 28)
                            .background(DynamicIslandPalette.controlFill)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(strokeColor, lineWidth: strokeWidth))
                            .contentShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(OmniTactileButtonStyle(focusCornerRadius: 6))
                    .accessibilityLabel("Allow for this session")
                    .accessibilityHint("Approves this action and skips prompts for similar calls during the current session")
                }
                
                // Approve Button
                Button(action: commitApproval) {
                    Text(isEditingArguments ? "Approve (⌘⏎)" : "Approve (⏎)")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(Color.black)
                        .frame(maxWidth: .infinity, minHeight: 28)
                        .background(Color.omniEmerald)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .contentShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(OmniTactileButtonStyle(focusCornerRadius: 6))
                .keyboardShortcut(
                    (isEditingArguments || isArgumentsEditorFocused)
                        ? KeyboardShortcut(.return, modifiers: .command)
                        : KeyboardShortcut(.return, modifiers: [])
                )
                .accessibilityLabel("Approve \(request.toolName)")
                .accessibilityHint(
                    isEditingArguments
                        ? "Validates edited JSON and authorizes the requested action using Command Return"
                        : "Authorizes and executes the requested action using Return"
                )
            }
            
            // Hands-Free Speech Cue
            HStack(spacing: 4) {
                Image(systemName: "mic.fill")
                    .font(.system(size: 8))
                    .foregroundColor(Color.omniAccent)
                    .accessibilityHidden(true)
                Text("Say \"Confirm\" or \"Cancel\" to respond hands-free")
                    .font(.system(size: 9))
                    .foregroundColor(DynamicIslandPalette.textMuted)
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.top, 2)
        }
    }
    
    private func toggleEditMode() {
        argumentEditError = nil
        if !isEditingArguments, let req = policyGate.activeRequest {
            if let data = try? JSONSerialization.data(withJSONObject: req.arguments, options: [.prettyPrinted]),
               let str = String(data: data, encoding: .utf8) {
                editedArgumentsText = str
            }
            isEditingArguments = true
            DispatchQueue.main.async {
                isArgumentsEditorFocused = true
            }
        } else {
            isArgumentsEditorFocused = false
            isEditingArguments = false
        }
    }
    
    private func commitApproval() {
        if isEditingArguments {
            guard let data = editedArgumentsText.data(using: .utf8),
                  let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                argumentEditError = "Invalid JSON object — fix syntax before approving."
                return
            }
            argumentEditError = nil
            isArgumentsEditorFocused = false
            policyGate.resolveActiveRequestWithEdit(newArguments: json)
            isEditingArguments = false
        } else {
            argumentEditError = nil
            policyGate.approveActiveRequest()
        }
    }
    
    // MARK: - Standard Assistant Body
    
    private var standardAssistantBody: some View {
        let baseStrokeColor = increaseContrast ? DynamicIslandPalette.highContrastInputStroke : DynamicIslandPalette.inputStroke
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0
        
        return VStack(spacing: 10) {
            // Live Voice Visualizer Bar
            HStack(spacing: 8) {
                Button(action: toggleVoiceRecording) {
                    HStack(spacing: 6) {
                        Image(systemName: isVoiceRecording ? "stop.circle.fill" : "mic.fill")
                            .foregroundColor(isVoiceRecording ? Color.omniRed : Color.omniAccent)
                            .font(.system(size: 14))
                            .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion && isVoiceRecording)
                            .accessibilityHidden(true)
                        
                        Text(isVoiceRecording ? "Stop Speaking" : "Click to Speak")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(DynamicIslandPalette.textPrimary)
                        
                        if isVoiceRecording {
                            HStack(spacing: 2) {
                                ForEach(0..<4, id: \.self) { idx in
                                    RoundedRectangle(cornerRadius: 1)
                                        .fill(Color.omniRed)
                                        .frame(
                                            width: 2,
                                            height: reduceMotion
                                                ? CGFloat(6 + (idx % 2) * 4)
                                                : max(4, CGFloat(liveAudioLevel * 16) + CGFloat(idx * 2))
                                        )
                                }
                            }
                            .frame(height: 14)
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: liveAudioLevel)
                            .accessibilityHidden(true)
                        }
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 28)
                    .background(isVoiceRecording ? Color.omniRed.opacity(0.18) : DynamicIslandPalette.controlFill)
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .stroke(isVoiceRecording ? Color.omniRed.opacity(increaseContrast ? 0.85 : 0.55) : baseStrokeColor, lineWidth: strokeWidth)
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .accessibilityLabel(isVoiceRecording ? "Stop speaking" : "Click to speak")
                .accessibilityValue(isVoiceRecording ? "Recording voice command" : "Idle")
                .accessibilityHint(isVoiceRecording ? "Stops recording and processes your command" : "Starts voice command capture")
                
                Spacer()
                
                // Status indicator
                if !statusMessage.isEmpty {
                    HStack(spacing: 5) {
                        if viewModel.status == .processing {
                            ProgressView()
                                .controlSize(.mini)
                                .scaleEffect(0.75)
                        } else if isCursorDictating {
                            Circle()
                                .fill(Color.omniAccent)
                                .frame(width: 5.5, height: 5.5)
                        }
                        Text(statusMessage)
                            .font(.system(size: 10, weight: isCursorDictating ? .semibold : .medium))
                            .foregroundColor(isCursorDictating ? Color.omniAccent : DynamicIslandPalette.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .padding(.horizontal, isCursorDictating ? 8 : 0)
                    .padding(.vertical, isCursorDictating ? 3 : 0)
                    .background(isCursorDictating ? Color.omniAccent.opacity(0.14) : Color.clear)
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .stroke(isCursorDictating ? Color.omniAccent.opacity(increaseContrast ? 0.75 : 0.45) : Color.clear, lineWidth: strokeWidth)
                    )
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(statusMessage)
                }
            }
            
            // Context, One-Shot OCR, Dictation & Quick Focus Controls
            contextControlsBar
            
            // Live Activity Strip (Focus Timer / Media / Next Up)
            if shouldShowLiveActivityStrip {
                liveActivityStrip
            }
            
            // Text Command Input Field
            HStack(spacing: 8) {
                ZStack(alignment: .leading) {
                    if textInput.isEmpty {
                        Text("Ask OmniDesk or type a command...")
                            .font(.system(size: 12))
                            .foregroundColor(DynamicIslandPalette.textMuted)
                            .allowsHitTesting(false)
                    }
                    TextField("", text: $textInput)
                        .textFieldStyle(PlainTextFieldStyle())
                        .font(.system(size: 12))
                        .foregroundColor(DynamicIslandPalette.textPrimary)
                        .focused($isCommandFieldFocused)
                        .accessibilityLabel("Ask OmniDesk or type a command")
                        .onSubmit {
                            submitTextCommand()
                        }
                }
                
                Button(action: submitTextCommand) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 18))
                        .foregroundColor(textInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? DynamicIslandPalette.textMuted : Color.omniAccent)
                        .frame(width: 26, height: 26)
                        .contentShape(Circle())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .disabled(textInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .help("Send command (Return)")
                .accessibilityLabel("Send command")
                .accessibilityHint("Submits the typed command to OmniDesk")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(DynamicIslandPalette.inputFill)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(isCommandFieldFocused ? Color.omniAccent.opacity(increaseContrast ? 0.90 : 0.65) : baseStrokeColor, lineWidth: strokeWidth)
            )
            
            // Active Error or Permission Banner
            if let errorMsg = activeDiagnosticMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                        .foregroundColor(Color.omniAmber)
                        .accessibilityHidden(true)
                    
                    Text(errorMsg)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(DynamicIslandPalette.textSecondary)
                        .lineLimit(2)
                    
                    Spacer()
                    
                    if errorMsg.localizedCaseInsensitiveContains("permission") || errorMsg.localizedCaseInsensitiveContains("Settings") {
                        Button(action: openPrivacySettings) {
                            Text("Privacy")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundColor(DynamicIslandPalette.textPrimary)
                                .padding(.horizontal, 9)
                                .frame(minHeight: 26)
                                .background(Color.omniAccent.opacity(0.35))
                                .clipShape(Capsule())
                                .overlay(Capsule().stroke(Color.omniAccent.opacity(increaseContrast ? 0.85 : 0.4), lineWidth: strokeWidth))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(OmniTactileButtonStyle())
                        .accessibilityLabel("Open Privacy Settings")
                        .accessibilityHint("Opens macOS Microphone Privacy preferences")
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.omniAmber.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(Color.omniAmber.opacity(increaseContrast ? 0.65 : 0.35), lineWidth: strokeWidth)
                )
            }
            
            // Active Voice Transcript Preview
            if !voiceService.recognizedText.isEmpty {
                Text("\"\(voiceService.recognizedText)\"")
                    .font(.system(size: 10.5, design: .rounded))
                    .foregroundColor(DynamicIslandPalette.textSecondary)
                    .italic()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(7)
                    .background(DynamicIslandPalette.inputFill)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(baseStrokeColor, lineWidth: strokeWidth))
                    .accessibilityLabel("Live voice transcript: \(voiceService.recognizedText)")
            }
            
            // Compact Tool Execution Trace Strip
            if !viewModel.latestToolTrace.isEmpty {
                AgentToolTraceStrip(steps: viewModel.latestToolTrace, style: .dynamicIsland)
            }
            
            // Assistant Reply Card
            if !viewModel.latestAssistantReply.isEmpty || viewModel.hasActiveConversation {
                assistantReplyCard
            }
        }
    }
    
    private var maxReplyScrollHeight: CGFloat {
        let baselineDeduction: CGFloat = shouldShowLiveActivityStrip ? 406 : 354
        return min(135, max(48, controller.maxExpandedContentHeight - baselineDeduction))
    }
    
    private var contextChipLabel: String {
        guard viewModel.includeScreenContextByDefault else {
            return "Context: Off"
        }
        return viewModel.activeExternalAppName.isEmpty
            ? "Context: Ready"
            : "Context: \(viewModel.activeExternalAppName)"
    }
    
    private var contextChipAccessibilityValue: String {
        guard viewModel.includeScreenContextByDefault else {
            return "Off"
        }
        return viewModel.activeExternalAppName.isEmpty
            ? "On, waiting for external application"
            : "On, \(viewModel.activeExternalAppName)"
    }
    
    private var contextChipHelpText: String {
        if viewModel.includeScreenContextByDefault {
            let target = viewModel.activeExternalAppName.isEmpty ? "the active external app" : viewModel.activeExternalAppName
            return "Sharing active window & selection context from \(target) (click to turn off)"
        }
        return "Screen context sharing is off (click to include active app & selected text)"
    }
    
    private var contextControlsBar: some View {
        let baseStroke = increaseContrast ? DynamicIslandPalette.highContrastInputStroke : DynamicIslandPalette.inputStroke
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0
        
        return HStack(spacing: 6) {
            Button(action: {
                controller.pinExpansion()
                viewModel.includeScreenContextByDefault.toggle()
            }) {
                HStack(spacing: 5) {
                    Image(systemName: "macwindow")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(viewModel.includeScreenContextByDefault ? Color.omniAccent : DynamicIslandPalette.textMuted)
                    
                    Text(contextChipLabel)
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundColor(viewModel.includeScreenContextByDefault ? DynamicIslandPalette.textPrimary : DynamicIslandPalette.textMuted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .padding(.horizontal, 9)
                .frame(minHeight: 26)
                .background(
                    ZStack {
                        DynamicIslandPalette.controlFill
                        if viewModel.includeScreenContextByDefault {
                            Color.omniAccent.opacity(0.14)
                        }
                    }
                )
                .clipShape(Capsule())
                .overlay(
                    Capsule()
                        .stroke(
                            viewModel.includeScreenContextByDefault
                                ? Color.omniAccent.opacity(increaseContrast ? 0.85 : 0.45)
                                : baseStroke,
                            lineWidth: strokeWidth
                        )
                )
                .contentShape(Capsule())
            }
            .buttonStyle(OmniTactileButtonStyle())
            .help(contextChipHelpText)
            .accessibilityLabel("Active screen context")
            .accessibilityValue(contextChipAccessibilityValue)
            .accessibilityHint("Toggles sharing the active application and selected text with commands")
            
            Button(action: {
                controller.pinExpansion()
                viewModel.attachScreenOCRForNextTurn.toggle()
            }) {
                HStack(spacing: 4) {
                    Image(systemName: "doc.text.viewfinder")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(viewModel.attachScreenOCRForNextTurn ? Color.omniAccent : DynamicIslandPalette.textSecondary)
                    
                    Text("OCR")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundColor(viewModel.attachScreenOCRForNextTurn ? DynamicIslandPalette.textPrimary : DynamicIslandPalette.textSecondary)
                    
                    if viewModel.attachScreenOCRForNextTurn {
                        Circle()
                            .fill(Color.omniAccent)
                            .frame(width: 5, height: 5)
                    }
                }
                .padding(.horizontal, 9)
                .frame(minHeight: 26)
                .background(
                    ZStack {
                        DynamicIslandPalette.controlFill
                        if viewModel.attachScreenOCRForNextTurn {
                            Color.omniAccent.opacity(0.20)
                        }
                    }
                )
                .clipShape(Capsule())
                .overlay(
                    Capsule()
                        .stroke(
                            viewModel.attachScreenOCRForNextTurn
                                ? Color.omniAccent.opacity(increaseContrast ? 0.95 : 0.85)
                                : baseStroke,
                            lineWidth: strokeWidth
                        )
                )
                .contentShape(Capsule())
            }
            .buttonStyle(OmniTactileButtonStyle())
            .layoutPriority(1)
            .help(viewModel.attachScreenOCRForNextTurn
                  ? "Window OCR armed for next command (click to disarm)"
                  : "Attach on-demand window OCR for next command")
            .accessibilityLabel("Window OCR for next command")
            .accessibilityValue(viewModel.attachScreenOCRForNextTurn ? "Armed" : "Off")
            .accessibilityHint("Captures a single frame of the active window for OCR on your next command")
            
            Button(action: {
                controller.pinExpansion()
                viewModel.startCursorDictation()
            }) {
                HStack(spacing: 4) {
                    Image(systemName: "text.cursor")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(isCursorDictating ? Color.omniAccent : DynamicIslandPalette.textSecondary)
                    
                    Text(isCursorDictating ? "Dictating..." : "Dictate")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundColor(isCursorDictating ? DynamicIslandPalette.textPrimary : DynamicIslandPalette.textSecondary)
                        .lineLimit(1)
                    
                    if isCursorDictating {
                        Circle()
                            .fill(Color.omniAccent)
                            .frame(width: 5, height: 5)
                    } else {
                        ViewThatFits(in: .horizontal) {
                            Text("⌥⇧D")
                                .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                                .foregroundColor(DynamicIslandPalette.textMuted)
                            EmptyView()
                        }
                    }
                }
                .padding(.horizontal, 8)
                .frame(minHeight: 26)
                .background(
                    ZStack {
                        DynamicIslandPalette.controlFill
                        if isCursorDictating {
                            Color.omniAccent.opacity(0.20)
                        }
                    }
                )
                .clipShape(Capsule())
                .overlay(
                    Capsule()
                        .stroke(
                            isCursorDictating
                                ? Color.omniAccent.opacity(increaseContrast ? 0.95 : 0.85)
                                : baseStroke,
                            lineWidth: strokeWidth
                        )
                )
                .contentShape(Capsule())
            }
            .buttonStyle(OmniTactileButtonStyle())
            .layoutPriority(1)
            .help(isCursorDictating
                  ? "Finish dictating into \(cursorDictationTargetAppName ?? "Cursor") (⌥⇧D)"
                  : "Dictate directly at active cursor (⌥⇧D)")
            .accessibilityLabel("Dictate at cursor")
            .accessibilityValue(isCursorDictating ? "Dictating to \(cursorDictationTargetAppName ?? "Cursor")" : "Off")
            .accessibilityHint("Starts or stops hands-free speech dictation directly into the focused app using Option Shift D")
            
            focusShortcutButton
            
            Spacer(minLength: 0)
        }
    }
    
    private var focusShortcutButton: some View {
        let timer = timerManager.activeTimer
        let isActive = timer != nil
        let accent: Color = timer.map(timerAccentColor) ?? DynamicIslandPalette.textSecondary
        let baseStroke = increaseContrast ? DynamicIslandPalette.highContrastInputStroke : DynamicIslandPalette.inputStroke
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0
        let iconName: String = {
            guard let timer else { return "timer" }
            switch timer.state {
            case .running: return "timer"
            case .paused: return "pause.fill"
            case .completed: return "checkmark.circle.fill"
            }
        }()
        let labelText: String = {
            guard let timer else { return "25m" }
            return timer.state == .completed ? "Done" : timer.formattedRemaining
        }()
        
        return Button(action: handleFocusShortcutTap) {
            HStack(spacing: 4) {
                Image(systemName: iconName)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(accent)
                
                Text(labelText)
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(reduceMotion ? .identity : .numericText())
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: timer?.remainingSeconds ?? 0)
                    .foregroundColor(isActive ? DynamicIslandPalette.textPrimary : DynamicIslandPalette.textSecondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 26)
            .background(
                ZStack {
                    DynamicIslandPalette.controlFill
                    if isActive {
                        accent.opacity(0.18)
                    }
                }
            )
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(
                        isActive ? accent.opacity(increaseContrast ? 0.95 : 0.75) : baseStroke,
                        lineWidth: strokeWidth
                    )
            )
            .contentShape(Capsule())
        }
        .buttonStyle(OmniTactileButtonStyle())
        .layoutPriority(1)
        .help(focusShortcutHelpText)
        .accessibilityLabel(focusShortcutAccessibilityLabel)
        .accessibilityValue(focusShortcutAccessibilityValue)
        .accessibilityHint(focusShortcutAccessibilityHint)
    }
    
    private var focusShortcutHelpText: String {
        guard let timer = timerManager.activeTimer else {
            return "Start a 25-minute Focus timer"
        }
        switch timer.state {
        case .running:
            return "Pause \(timer.label) timer (\(timer.formattedRemaining) remaining)"
        case .paused:
            return "Resume \(timer.label) timer (\(timer.formattedRemaining) remaining)"
        case .completed:
            return "Dismiss completed \(timer.label) timer"
        }
    }
    
    private var focusShortcutAccessibilityLabel: String {
        timerManager.activeTimer == nil ? "Start 25-minute Focus timer" : "Focus timer shortcut"
    }
    
    private var focusShortcutAccessibilityValue: String {
        guard let timer = timerManager.activeTimer else { return "Idle" }
        switch timer.state {
        case .running: return "Running, \(timer.formattedRemaining) remaining"
        case .paused: return "Paused, \(timer.formattedRemaining) remaining"
        case .completed: return "Completed"
        }
    }
    
    private var focusShortcutAccessibilityHint: String {
        guard let timer = timerManager.activeTimer else {
            return "Starts a 25-minute focus countdown timer in the Dynamic Island"
        }
        switch timer.state {
        case .running: return "Pauses the active focus timer"
        case .paused: return "Resumes the paused focus timer"
        case .completed: return "Dismisses the completed timer alert"
        }
    }
    
    private func handleFocusShortcutTap() {
        controller.pinExpansion()
        guard let timer = timerManager.activeTimer else {
            timerManager.startTimer(durationSeconds: 25 * 60, label: "Focus")
            preferredLiveActivitySource = .timer
            return
        }
        switch timer.state {
        case .running:
            timerManager.pauseTimer()
            preferredLiveActivitySource = .timer
        case .paused:
            timerManager.resumeTimer()
            preferredLiveActivitySource = .timer
        case .completed:
            timerManager.dismissCompletedBanner()
        }
    }
    
    // MARK: - Expanded Live Activity Strip
    
    private var liveActivityStrip: some View {
        let sources = availableLiveActivitySources
        let selectedSource = resolvedLiveActivitySource
        let baseStroke = increaseContrast ? DynamicIslandPalette.highContrastInputStroke : DynamicIslandPalette.inputStroke
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0
        
        return VStack(alignment: .leading, spacing: 7) {
            if sources.count > 1 {
                HStack(spacing: 5) {
                    ForEach(sources) { source in
                        let isSelected = (selectedSource == source)
                        Button(action: {
                            controller.pinExpansion()
                            preferredLiveActivitySource = source
                        }) {
                            HStack(spacing: 4) {
                                Image(systemName: source.iconName)
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundColor(isSelected ? Color.omniAccent : DynamicIslandPalette.textMuted)
                                
                                Text(source.tabTitle)
                                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                                    .foregroundColor(isSelected ? DynamicIslandPalette.textPrimary : DynamicIslandPalette.textSecondary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 8)
                            .frame(minWidth: 26, minHeight: 26)
                            .background(isSelected ? Color.omniAccent.opacity(0.22) : DynamicIslandPalette.controlFill)
                            .clipShape(Capsule())
                            .overlay(
                                Capsule()
                                    .stroke(isSelected ? Color.omniAccent.opacity(increaseContrast ? 0.95 : 0.65) : baseStroke, lineWidth: strokeWidth)
                            )
                            .contentShape(Capsule())
                        }
                        .buttonStyle(OmniTactileButtonStyle())
                        .accessibilityLabel("\(source.tabTitle) live activity")
                        .accessibilityValue(isSelected ? "Selected" : "Available")
                        .accessibilityHint("Shows \(source.tabTitle) controls in the live activity strip")
                        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                    }
                    
                    Spacer(minLength: 0)
                }
            }
            
            if let source = selectedSource {
                switch source {
                case .recording:
                    NotchMeetingRecordingActivityCard(controller: controller, meetingManager: meetingManager)
                case .timer:
                    if let timer = timerManager.activeTimer {
                        timerActivityCard(timer)
                    }
                case .media:
                    if let media = mediaMonitor.nowPlaying, media.isActive {
                        mediaActivityCard(media)
                    }
                case .meeting:
                    if let meeting = calendarMonitor.nextMeeting {
                        meetingActivityCard(meeting)
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(DynamicIslandPalette.inputFill)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(baseStroke, lineWidth: strokeWidth)
        )
    }
    
    private func timerActivityCard(_ timer: FocusTimerSnapshot) -> some View {
        let accent = timerAccentColor(timer)
        let baseStroke = increaseContrast ? DynamicIslandPalette.highContrastInputStroke : DynamicIslandPalette.inputStroke
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0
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
        
        return HStack(spacing: 8) {
            Image(systemName: iconName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(accent)
                .frame(width: 26, height: 26)
                .background(accent.opacity(0.16))
                .clipShape(Circle())
                .accessibilityHidden(true)
            
            VStack(alignment: .leading, spacing: 1) {
                Text(timer.label)
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .foregroundColor(DynamicIslandPalette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                
                Text(subtitle)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundColor(DynamicIslandPalette.textSecondary)
                    .lineLimit(1)
            }
            
            Spacer(minLength: 4)
            
            Text(timer.formattedRemaining)
                .font(.system(size: 13.5, weight: .bold, design: .rounded))
                .monospacedDigit()
                .contentTransition(reduceMotion ? .identity : .numericText())
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: timer.remainingSeconds)
                .foregroundColor(timer.state == .completed ? Color.omniEmerald : DynamicIslandPalette.textPrimary)
                .accessibilityLabel("Remaining time \(timer.formattedRemaining)")
            
            HStack(spacing: 5) {
                if timer.state != .completed {
                    Button(action: {
                        controller.pinExpansion()
                        if timer.state == .running {
                            timerManager.pauseTimer()
                        } else {
                            timerManager.resumeTimer()
                        }
                    }) {
                        Image(systemName: timer.state == .running ? "pause.fill" : "play.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(DynamicIslandPalette.textPrimary)
                            .frame(width: 26, height: 26)
                            .background(DynamicIslandPalette.controlFill)
                            .clipShape(Circle())
                            .overlay(
                                Circle()
                                    .stroke(baseStroke, lineWidth: strokeWidth)
                            )
                            .contentShape(Circle())
                    }
                    .buttonStyle(OmniTactileButtonStyle())
                    .help(timer.state == .running ? "Pause timer" : "Resume timer")
                    .accessibilityLabel(timer.state == .running ? "Pause focus timer" : "Resume focus timer")
                    .accessibilityValue(timer.state == .running ? "Running" : "Paused")
                    .accessibilityHint(timer.state == .running ? "Pauses the active countdown timer" : "Resumes the paused countdown timer")
                }
                
                Button(action: {
                    controller.pinExpansion()
                    timerManager.addTime(seconds: 300)
                }) {
                    Text("+5m")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundColor(DynamicIslandPalette.textPrimary)
                        .padding(.horizontal, 7)
                        .frame(minWidth: 28, minHeight: 26)
                        .background(DynamicIslandPalette.controlFill)
                        .clipShape(Capsule())
                        .overlay(
                            Capsule()
                                .stroke(baseStroke, lineWidth: strokeWidth)
                        )
                        .contentShape(Capsule())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .help("Add 5 minutes to timer")
                .accessibilityLabel("Add 5 minutes")
                .accessibilityHint("Extends the focus timer by five minutes")
                
                Button(action: {
                    controller.pinExpansion()
                    if timer.state == .completed {
                        timerManager.dismissCompletedBanner()
                    } else {
                        timerManager.stopTimer()
                    }
                }) {
                    Image(systemName: timer.state == .completed ? "xmark" : "stop.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(Color.omniRed)
                        .frame(width: 26, height: 26)
                        .background(Color.omniRed.opacity(0.14))
                        .clipShape(Circle())
                        .overlay(
                            Circle()
                                .stroke(Color.omniRed.opacity(increaseContrast ? 0.75 : 0.35), lineWidth: strokeWidth)
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .help(timer.state == .completed ? "Dismiss completed timer" : "Stop timer")
                .accessibilityLabel(timer.state == .completed ? "Dismiss completed timer" : "Stop focus timer")
                .accessibilityHint(timer.state == .completed ? "Clears the completed timer notification" : "Stops and clears the active focus timer")
            }
        }
    }
    
    private func mediaActivityCard(_ media: NowPlayingSnapshot) -> some View {
        let baseStroke = increaseContrast ? DynamicIslandPalette.highContrastInputStroke : DynamicIslandPalette.inputStroke
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0
        let subtitle: String = {
            if let artist = media.artist, !artist.isEmpty {
                return "\(artist) • \(media.playerName)"
            }
            return media.playerName
        }()
        let isPlaying = (media.playbackState == .playing)
        
        return HStack(spacing: 8) {
            ZStack {
                Circle()
                    .fill((isPlaying ? Color.omniEmerald : DynamicIslandPalette.controlFill).opacity(isPlaying ? 0.16 : 1.0))
                if isPlaying {
                    LiveActivityEqualizerBars(
                        isPlaying: true,
                        barCount: 3,
                        barWidth: 2,
                        maxHeight: 11,
                        spacing: 1.5,
                        activeColor: Color.omniEmerald
                    )
                } else {
                    Image(systemName: media.isGenericSystemAudio ? "waveform" : "music.note")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(DynamicIslandPalette.textSecondary)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: 26, height: 26)
            
            VStack(alignment: .leading, spacing: 1) {
                Text(media.title)
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .foregroundColor(DynamicIslandPalette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                
                Text(subtitle)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundColor(DynamicIslandPalette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            
            Spacer(minLength: 4)
            
            HStack(spacing: 5) {
                Button(action: {
                    controller.pinExpansion()
                    Task { await mediaMonitor.sendCommand(.previousTrack) }
                }) {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundColor(DynamicIslandPalette.textPrimary)
                        .frame(width: 26, height: 26)
                        .background(DynamicIslandPalette.controlFill)
                        .clipShape(Circle())
                        .overlay(
                            Circle()
                                .stroke(baseStroke, lineWidth: strokeWidth)
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .help("Previous track")
                .accessibilityLabel("Previous track")
                .accessibilityHint("Skips to the previous media track")
                
                Button(action: {
                    controller.pinExpansion()
                    Task { await mediaMonitor.sendCommand(.playPause) }
                }) {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(DynamicIslandPalette.textPrimary)
                        .frame(width: 28, height: 28)
                        .background(isPlaying ? Color.omniEmerald.opacity(0.22) : DynamicIslandPalette.controlFill)
                        .clipShape(Circle())
                        .overlay(
                            Circle()
                                .stroke(isPlaying ? Color.omniEmerald.opacity(increaseContrast ? 0.85 : 0.55) : baseStroke, lineWidth: strokeWidth)
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .help(isPlaying ? "Pause media" : "Play media")
                .accessibilityLabel(isPlaying ? "Pause playback" : "Play playback")
                .accessibilityValue(isPlaying ? "Playing \(media.title)" : "Paused \(media.title)")
                .accessibilityHint("Toggles active desktop media playback")
                
                Button(action: {
                    controller.pinExpansion()
                    Task { await mediaMonitor.sendCommand(.nextTrack) }
                }) {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundColor(DynamicIslandPalette.textPrimary)
                        .frame(width: 26, height: 26)
                        .background(DynamicIslandPalette.controlFill)
                        .clipShape(Circle())
                        .overlay(
                            Circle()
                                .stroke(baseStroke, lineWidth: strokeWidth)
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .help("Next track")
                .accessibilityLabel("Next track")
                .accessibilityHint("Skips to the next media track")
                
                Button(action: {
                    controller.pinExpansion()
                    Task { await mediaMonitor.syncRunningPlayersMetadata() }
                }) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundColor(DynamicIslandPalette.textSecondary)
                        .frame(width: 26, height: 26)
                        .background(DynamicIslandPalette.controlFill)
                        .clipShape(Circle())
                        .overlay(
                            Circle()
                                .stroke(baseStroke, lineWidth: strokeWidth)
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .help("Sync Music / Spotify track metadata")
                .accessibilityLabel("Sync media metadata")
                .accessibilityHint("Refreshes track title and artist from running Music or Spotify players")
            }
        }
    }
    
    private func meetingActivityCard(_ meeting: UpcomingMeetingSnapshot) -> some View {
        let countdown = meetingCountdownLabel(meeting)
        let isNow = (countdown == "Now")
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0
        
        return HStack(spacing: 8) {
            Image(systemName: "calendar.badge.clock")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(isNow ? Color.omniEmerald : Color.omniAmber)
                .frame(width: 26, height: 26)
                .background((isNow ? Color.omniEmerald : Color.omniAmber).opacity(0.16))
                .clipShape(Circle())
                .accessibilityHidden(true)
            
            VStack(alignment: .leading, spacing: 1) {
                Text(meeting.title)
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .foregroundColor(DynamicIslandPalette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                
                if let calendarTitle = meeting.calendarTitle, !calendarTitle.isEmpty {
                    Text(calendarTitle)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundColor(DynamicIslandPalette.textSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            
            Spacer(minLength: 4)
            
            Text(countdown)
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .monospacedDigit()
                .contentTransition(reduceMotion ? .identity : .numericText())
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: countdown)
                .foregroundColor(isNow ? Color.omniEmerald : Color.omniAmber)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background((isNow ? Color.omniEmerald : Color.omniAmber).opacity(0.16))
                .clipShape(Capsule())
                .overlay(
                    Capsule()
                        .stroke((isNow ? Color.omniEmerald : Color.omniAmber).opacity(increaseContrast ? 0.85 : 0.45), lineWidth: strokeWidth)
                )
                .accessibilityLabel("Starts \(countdown)")
            
            if let meetingURL = meeting.meetingURL {
                Button(action: {
                    controller.pinExpansion()
                    NSWorkspace.shared.open(meetingURL)
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: "video.fill")
                            .font(.system(size: 9, weight: .bold))
                        Text("Join")
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                    }
                    .foregroundColor(Color.black)
                    .padding(.horizontal, 10)
                    .frame(minWidth: 26, minHeight: 26)
                    .background(Color.omniEmerald)
                    .clipShape(Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .help("Open meeting link in browser")
                .accessibilityLabel("Join \(meeting.title)")
                .accessibilityHint("Opens the HTTPS meeting link in your browser")
            }
        }
    }
    
    private var assistantReplyCard: some View {
        let trimmedReply = viewModel.latestAssistantReply.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseStroke = increaseContrast ? DynamicIslandPalette.highContrastInputStroke : DynamicIslandPalette.inputStroke
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0
        
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "bubble.left.and.text.bubble.right.fill")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundColor(Color.omniAccent)
                    
                    Text("Assistant")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundColor(DynamicIslandPalette.textSecondary)
                }
                
                if viewModel.hasActiveConversation {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(Color.omniEmerald)
                            .frame(width: 5, height: 5)
                        Text("Context active")
                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                            .foregroundColor(DynamicIslandPalette.textSecondary)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(DynamicIslandPalette.controlFill)
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .stroke(baseStroke, lineWidth: strokeWidth)
                    )
                }
                
                Spacer()
                
                Button(action: {
                    controller.pinExpansion()
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                        viewModel.resetConversation()
                    }
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("New Chat")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundColor(DynamicIslandPalette.textSecondary)
                    .padding(.horizontal, 8)
                    .frame(minHeight: 26)
                    .background(DynamicIslandPalette.controlFill)
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .stroke(baseStroke, lineWidth: strokeWidth)
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .keyboardShortcut("k", modifiers: .command)
                .help("Clear conversation history")
                .accessibilityLabel("New Chat")
                .accessibilityHint("Clears conversation history and current assistant response")
            }
            
            if !trimmedReply.isEmpty {
                ScrollView(.vertical, showsIndicators: true) {
                    Text(trimmedReply)
                        .font(.system(size: 11.5, weight: .regular))
                        .lineSpacing(3)
                        .foregroundColor(DynamicIslandPalette.textPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(
                            GeometryReader { geo in
                                Color.clear.preference(key: ReplyContentHeightPreferenceKey.self, value: geo.size.height)
                            }
                        )
                }
                .frame(height: min(max(measuredReplyHeight, 30), maxReplyScrollHeight))
                .background(DynamicIslandPalette.inputFill)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(baseStroke, lineWidth: strokeWidth)
                )
                .onPreferenceChange(ReplyContentHeightPreferenceKey.self) { newHeight in
                    DispatchQueue.main.async {
                        if abs(measuredReplyHeight - newHeight) > 0.5 {
                            measuredReplyHeight = newHeight
                        }
                    }
                }
                .accessibilityLabel("Assistant reply")
            } else {
                Text("Conversation context active — ask a follow-up or tap New Chat.")
                    .font(.system(size: 10.5, weight: .regular))
                    .foregroundColor(DynamicIslandPalette.textMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(DynamicIslandPalette.inputFill)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(baseStroke, lineWidth: strokeWidth)
                    )
            }
        }
    }
    
    private var activeDiagnosticMessage: String? {
        if case .error(let err) = activationEngine.state {
            return err
        }
        if case .permissionDenied(let err) = voiceService.state {
            return err
        }
        return activationEngine.lastErrorMessage
    }
    
    private var statusMessage: String {
        if case .error = activationEngine.state {
            return "Audio Error"
        }
        if case .cursorDictation(_, let targetApp) = viewModel.captureMode {
            let trimmedTarget = targetApp?.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedTarget = (trimmedTarget?.isEmpty == false) ? (trimmedTarget ?? "Cursor") : "Cursor"
            return "Dictating -> \(resolvedTarget)"
        }
        switch viewModel.status {
        case .idle:
            return activationEngine.state == .processing ? "Transcribing..." : ""
        case .listening:
            return "Listening..."
        case .processing:
            return "Thinking..."
        case .actionSuccess(let msg):
            return msg
        case .error(let msg):
            return msg
        }
    }
    
    private func toggleVoiceRecording() {
        controller.pinExpansion()
        if isVoiceRecording {
            activationEngine.concludeCommandRecording()
        } else if activationEngine.isExternalCaptureActive || meetingManager.isRecordingOrPaused {
            activationEngine.triggerHotkeyActivation()
        } else {
            activationEngine.beginCommandRecording()
        }
    }
    
    private func submitTextCommand() {
        controller.pinExpansion()
        let trimmed = textInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        textInput = ""
        viewModel.processVoiceInput(trimmed)
    }
    
    private func setupVoiceBinding() {
        // Automatically forward speech to MainViewModel voice gate when approval is active
        voiceService.$recognizedText
            .filter { !$0.isEmpty }
            .sink { newTranscript in
                if policyGate.activeRequest != nil {
                    viewModel.handleActiveVoiceApprovalInput(newTranscript)
                }
            }
            .store(in: &cancellables)
            
        // Expand notch panel when assistant wakes up
        activationEngine.$state
            .receive(on: DispatchQueue.main)
            .sink { newState in
                if newState == .awake || newState == .recording {
                    controller.setExpanded(true)
                }
            }
            .store(in: &cancellables)
    }
    
    @State private var cancellables = Set<AnyCancellable>()
    
    private func openDashboard() {
        DashboardWindowController.shared.show()
    }
    
    private func openSettings() {
        SettingsWindowController.shared.show()
    }
    
    private func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - Shared Tool Trace Strip & Formatting Helpers

extension AgentToolTraceStep {
    /// Human-readable connector category derived from `toolName` for compact UI chips.
    var readableConnectorLabel: String {
        if toolName.hasPrefix("calendar_") {
            return "Calendar"
        } else if toolName.hasPrefix("mail_") {
            return "Mail"
        } else if toolName.hasPrefix("obsidian_") {
            return "Obsidian"
        } else if toolName.hasPrefix("tasks_") {
            return "Tasks"
        } else if toolName.hasPrefix("apps_") {
            return "Apps"
        } else if toolName.hasPrefix("screen_") {
            return "Screen"
        } else if toolName.hasPrefix("text_") {
            return "Text"
        } else if toolName.hasPrefix("live_activity_media_") {
            return "Media"
        } else if toolName.hasPrefix("live_activity_timer_") {
            return "Timer"
        } else if toolName.hasPrefix("live_activity_") {
            return "Activity"
        } else if toolName.hasPrefix("system_") {
            return "System"
        } else if toolName.hasPrefix("window_") {
            return "Window"
        } else if toolName.hasPrefix("clipboard_") {
            return "Clipboard"
        } else if toolName.hasPrefix("shelf_") {
            return "Shelf"
        } else if toolName.hasPrefix("shortcuts_") {
            return "Shortcuts"
        } else if toolName.hasPrefix("finder_") {
            return "Files"
        } else if toolName.hasPrefix("meeting_") {
            return "Meetings"
        } else if toolName.hasPrefix("gmail_") {
            return "Gmail"
        }
        let prefix = toolName.split(separator: "_").first.map(String.init) ?? toolName
        return prefix.isEmpty ? "Tool" : prefix.capitalized
    }
    
    /// Formatted execution duration badge string.
    var formattedDurationText: String {
        let roundedMs = Int(durationMs.rounded())
        if durationMs > 0 && roundedMs == 0 {
            return "<1ms"
        }
        if roundedMs >= 1000 {
            return String(format: "%.1fs", durationMs / 1000.0)
        }
        return "\(max(0, roundedMs))ms"
    }
}

/// Reusable horizontal capsule strip summarizing tool execution steps across HUD and Dashboard surfaces.
struct AgentToolTraceStrip: View {
    enum Style {
        case dynamicIsland
        case dashboard
        
        var labelColor: Color {
            switch self {
            case .dynamicIsland: return DynamicIslandPalette.textPrimary
            case .dashboard: return Color.omniTextPrimary
            }
        }
        
        var durationColor: Color {
            switch self {
            case .dynamicIsland: return DynamicIslandPalette.textMuted
            case .dashboard: return Color.omniTextSecondary
            }
        }
        
        func pillFill(success: Bool) -> Color {
            if !success {
                return Color.omniRed.opacity(self == .dynamicIsland ? 0.14 : 0.10)
            }
            switch self {
            case .dynamicIsland: return DynamicIslandPalette.controlFill
            case .dashboard: return Color.omniPillBackground
            }
        }
        
        func pillStroke(success: Bool, increaseContrast: Bool = false) -> Color {
            if !success {
                return Color.omniRed.opacity(increaseContrast ? 0.85 : 0.45)
            }
            switch self {
            case .dynamicIsland:
                return increaseContrast ? DynamicIslandPalette.highContrastInputStroke : DynamicIslandPalette.inputStroke
            case .dashboard:
                return increaseContrast ? Color.omniBorderHover : Color.omniBorder
            }
        }
    }
    
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    let steps: [AgentToolTraceStep]
    let style: Style
    
    var body: some View {
        let increaseContrast = (colorSchemeContrast == .increased)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(steps) { step in
                    HStack(spacing: 5) {
                        Image(systemName: step.success ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(step.success ? Color.omniEmerald : Color.omniRed)
                        
                        Text(step.readableConnectorLabel)
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundColor(style.labelColor)
                            .lineLimit(1)
                        
                        Text(step.formattedDurationText)
                            .font(.system(size: 9, weight: .medium, design: .monospaced))
                            .foregroundColor(style.durationColor)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(style.pillFill(success: step.success))
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .stroke(style.pillStroke(success: step.success, increaseContrast: increaseContrast), lineWidth: increaseContrast ? 1.5 : 1)
                    )
                    .help("\(step.toolName) — \(step.summary)")
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(step.readableConnectorLabel), \(step.success ? "succeeded" : "failed") in \(step.formattedDurationText)")
                    .accessibilityHint(step.summary)
                }
            }
            .padding(.vertical, 1)
        }
    }
}
