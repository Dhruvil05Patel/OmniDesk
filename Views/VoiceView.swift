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
    var isShortcutsDisabled: Bool = false
    let onCommitTranscript: (String) -> Void
    
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
    
    var body: some View {
        let strokeColor = increaseContrast ? Color.omniBorderHover : Color.omniBorder
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0
        
        VStack(spacing: 16) {
            // Header Bar
            HStack(alignment: .center) {
                HStack(spacing: 6) {
                    Image(systemName: "circle.fill")
                        .font(.system(size: 7))
                        .foregroundColor(statusDotColor)
                        .shadow(color: isRecording ? Color.omniRed.opacity(0.8) : Color.omniEmerald.opacity(0.4), radius: 4)
                        .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion && isRecording)
                        .accessibilityHidden(true)
                    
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
            
            // Ultra-Slim Minimalist Audio Waveform (decorative)
            HStack(spacing: 5) {
                ForEach(0..<15, id: \.self) { index in
                    MinimalWaveformBar(
                        level: liveLevel,
                        index: index,
                        isRecording: isRecording,
                        reduceMotion: reduceMotion
                    )
                }
            }
            .frame(height: 28)
            .padding(.vertical, 2)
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
    
    private var statusDotColor: Color {
        switch voiceService.state {
        case .idle:
            return Color.omniEmerald
        case .idleListening:
            return Color.omniAccent
        case .recording:
            return Color.omniRed
        case .permissionDenied:
            return Color.omniAmber
        }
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

// MARK: - Ultra-Slim Minimalist Audio Bar
private struct MinimalWaveformBar: View {
    let level: Float
    let index: Int
    let isRecording: Bool
    let reduceMotion: Bool
    
    // Wave heights pattern for idle state
    private let idleHeights: [CGFloat] = [4, 6, 10, 14, 8, 16, 12, 18, 14, 10, 16, 8, 12, 6, 4]
    private let activeReducedHeights: [CGFloat] = [8, 14, 20, 12, 22, 16, 26, 18, 24, 14, 20, 10, 16, 12, 8]
    
    var computedHeight: CGFloat {
        if !isRecording {
            return idleHeights[index % idleHeights.count]
        }
        if reduceMotion {
            return activeReducedHeights[index % activeReducedHeights.count]
        }
        let waveOffsets: [CGFloat] = [0.4, 0.7, 1.0, 1.3, 0.8, 1.5, 1.1, 0.9, 1.4, 1.0, 1.2, 0.7, 1.1, 0.6, 0.4]
        let offset = waveOffsets[index % waveOffsets.count]
        let baseHeight = CGFloat(level) * 28.0 * offset
        return max(4, min(28, baseHeight))
    }
    
    var body: some View {
        RoundedRectangle(cornerRadius: 1, style: .continuous)
            .fill(
                isRecording
                    ? Color.omniAccent
                    : Color.omniTextMuted.opacity(0.35)
            )
            .frame(width: 2.5, height: computedHeight)
            .animation(reduceMotion ? nil : .spring(response: 0.12, dampingFraction: 0.6), value: level)
    }
}
