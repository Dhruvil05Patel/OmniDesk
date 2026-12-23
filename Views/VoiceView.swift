//
//  VoiceView.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 31/03/26.
//

import SwiftUI

struct VoiceView: View {
    @ObservedObject var voiceService: VoiceService
    @ObservedObject private var activationEngine: VoiceActivationEngine = .shared
    @ObservedObject private var providerManager: AIProviderManager = .shared
    @ObservedObject private var viewModel: MainViewModel = .shared
    @ObservedObject private var policyGate: SafetyPolicyGate = .shared
    var isShortcutsDisabled: Bool = false
    let onCommitTranscript: (String) -> Void
    
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @State private var isHoveringMic: Bool = false
    
    private var increaseContrast: Bool {
        colorSchemeContrast == .increased
    }
    
    var isRecording: Bool {
        voiceService.state == .recording || activationEngine.state == .recording
    }
    
    private var liveLevel: Float {
        max(voiceService.audioLevel, activationEngine.audioLevel)
    }

    private var voiceMarkState: OmniMarkState {
        if case .permissionDenied = voiceService.state {
            return .error
        }
        return OmniMarkState.fromLiveSession(
            viewModel: viewModel,
            voiceService: voiceService,
            activationEngine: activationEngine,
            policyGate: policyGate
        )
    }

    private var waveformTroughStroke: Color {
        if isRecording {
            return Color.omniRed.opacity(increaseContrast ? 0.85 : 0.45)
        }
        return increaseContrast ? Color.omniBorderHover : Color.omniBorder
    }
    
    var body: some View {
        let strokeColor = increaseContrast ? Color.omniBorderHover : Color.omniBorder
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0
        
        VStack(spacing: 16) {
            // Header Bar
            HStack(alignment: .center) {
                HStack(spacing: 7) {
                    OmniMarkView(state: voiceMarkState, size: 14)
                    
                    Text(statusText.uppercased())
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(statusTextColor)
                        .tracking(0.8)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Voice status: \(statusText)")
                
                Spacer()
                
                // Model Tag + Shortcut Badge
                HStack(spacing: 8) {
                    HStack(spacing: 4) {
                        if providerManager.isOfflinePrivacyLocked {
                            Image(systemName: "lock.fill")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundColor(Color.omniEmerald)
                                .accessibilityHidden(true)
                        }
                        Text(providerManager.compactBadgeTitle)
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundColor(providerManager.isOfflinePrivacyLocked ? Color.omniEmerald : Color.omniTextSecondary)
                            .lineLimit(1)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Active model: \(providerManager.compactBadgeTitle)")
                    
                    KeyboardShortcutBadge(shortcut: isRecording ? "ESC" : "SPACE")
                        .accessibilityLabel(isRecording ? "Shortcut Escape to stop" : "Shortcut Space to record")
                }
            }
            
            // Relay Cobalt-Indigo Audio Waveform Trough (decorative)
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.omniInputSurface)
                if !reduceTransparency {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(
                            (isRecording ? Color.omniRed : Color.omniAccent)
                                .opacity(colorScheme == .dark ? 0.12 : 0.07)
                        )
                }
                RelayWaveformVisualizer(
                    level: liveLevel,
                    isActive: isRecording,
                    barCount: 17,
                    barWidth: 3.0,
                    barSpacing: 4.5,
                    maxHeight: 28,
                    activeColor: isRecording ? Color.omniRed : Color.omniAccent
                )
            }
            .frame(height: 44)
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(waveformTroughStroke, lineWidth: strokeWidth)
            )
            .accessibilityHidden(true)
            
            // Live Transcription Surface
            VStack(alignment: .leading, spacing: 4) {
                if let errorNotice = activeErrorNotice {
                    Text(errorNotice)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Color.omniAmber)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, alignment: .center)
                } else if voiceService.recognizedText.isEmpty {
                    Text(isRecording ? "Listening to your voice..." : "Click microphone or press Space to capture voice command...")
                        .font(.system(size: 13, weight: .regular))
                        .foregroundColor(Color.omniTextMuted)
                        .frame(maxWidth: .infinity, alignment: .center)
                } else {
                    Text(voiceService.recognizedText)
                        .font(.system(size: 14, weight: .medium, design: .rounded))
                        .foregroundColor(Color.omniTextPrimary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(Color.omniInputSurface)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(
                        isRecording
                            ? Color.omniAccent.opacity(increaseContrast ? 0.85 : 0.4)
                            : strokeColor,
                        lineWidth: strokeWidth
                    )
            )
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Voice transcription")
            .accessibilityValue(transcriptionAccessibilityValue)
            
            // Primary Control Bar (Accessible & Keyboard-Focusable Tactile Pill)
            Button(action: handleVoiceToggle) {
                HStack(spacing: 8) {
                    Image(systemName: isRecording ? "stop.fill" : "mic.fill")
                        .symbolRenderingMode(.hierarchical)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(isRecording ? .white : Color.omniTextPrimary)
                        .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion && isRecording)
                    
                    Text(isRecording ? "Stop & Process" : "Start Speaking")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(isRecording ? .white : Color.omniTextPrimary)
                }
                .padding(.horizontal, 18)
                .frame(minHeight: 34)
                .background(
                    isRecording
                        ? Color.omniDestructiveFill
                        : (isHoveringMic ? Color.omniBorderHover : Color.omniPillBackground)
                )
                .clipShape(Capsule())
                .overlay(
                    Capsule()
                        .stroke(
                            isRecording
                                ? Color.omniDestructiveFill.opacity(increaseContrast ? 1.0 : 0.75)
                                : (isHoveringMic ? Color.omniBorderHover : strokeColor),
                            lineWidth: strokeWidth
                        )
                )
                .shadow(
                    color: isRecording ? Color.omniDestructiveFill.opacity(0.4) : Color.black.opacity(0.12),
                    radius: 6,
                    y: 2
                )
                .contentShape(Capsule())
            }
            .buttonStyle(OmniTactileButtonStyle())
            .keyboardShortcut(
                !isShortcutsDisabled
                    ? KeyboardShortcut(.space, modifiers: [])
                    : nil
            )
            .background {
                if isRecording && !isShortcutsDisabled {
                    Button(action: { activationEngine.concludeCommandRecording() }) {
                        EmptyView()
                    }
                    .buttonStyle(PlainButtonStyle())
                    .frame(width: 0, height: 0)
                    .opacity(0)
                    .focusable(false)
                    .accessibilityHidden(true)
                    .keyboardShortcut(KeyboardShortcut(.escape, modifiers: []))
                }
            }
            .onHover { hovering in
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.12)) {
                    isHoveringMic = hovering
                }
            }
            .accessibilityLabel(isRecording ? "Stop and process voice command" : "Start speaking voice command")
            .accessibilityValue(isRecording ? "Recording" : "Ready")
            .accessibilityHint(isRecording ? "Stops recording and submits your spoken command" : "Starts microphone capture for a voice command")
        }
        .minimalCard(padding: 18, cornerRadius: 14, isHovered: isRecording)
    }
    
    private var transcriptionAccessibilityValue: String {
        if let errorNotice = activeErrorNotice {
            return errorNotice
        }
        if voiceService.recognizedText.isEmpty {
            return isRecording ? "Listening to your voice" : "Empty"
        }
        return voiceService.recognizedText
    }
    
    private func handleVoiceToggle() {
        if isRecording {
            activationEngine.concludeCommandRecording()
        } else {
            activationEngine.beginCommandRecording()
        }
    }
    
    private var activeErrorNotice: String? {
        if case .error(let msg) = activationEngine.state {
            return msg
        }
        if case .permissionDenied(let msg) = voiceService.state {
            return msg
        }
        return activationEngine.lastErrorMessage
    }
    
    private var statusTextColor: Color {
        switch voiceService.state {
        case .idle, .idleListening:
            return Color.omniTextSecondary
        case .recording:
            return Color.omniRed
        case .permissionDenied:
            return Color.omniAmber
        }
    }
    
    private var statusText: String {
        switch voiceService.state {
        case .idle:
            return "Ready"
        case .idleListening:
            return "Wake Word Ready"
        case .recording:
            return "Listening"
        case .permissionDenied(let msg):
            return msg
        }
    }
}
