//
//  RelayVoiceStrip.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 23/12/26.
//

import CoreGraphics
import Foundation
import SwiftUI

// MARK: - Deterministic Symmetrical Waveform Geometry

/// Computes strictly bounded, center-weighted harmonic bar heights for Relay voice visualizers.
public nonisolated enum RelayWaveformMetrics: Sendable {

    /// Returns clamped bar heights strictly within `[4, maxHeight]` across idle, active, and reduced-motion modes.
    public static func barHeights(
        count: Int,
        level: Float,
        isActive: Bool,
        reduceMotion: Bool,
        maxHeight: CGFloat
    ) -> [CGFloat] {
        guard count > 0 else { return [] }
        let upperBound = max(4.0, maxHeight)
        let floorHeight: CGFloat = 4.0
        let clampedLevel = CGFloat(max(0.0, min(1.0, level)))
        let harmonicModifiers: [CGFloat] = [0.72, 0.94, 0.80, 1.00, 0.86, 0.96, 0.74]

        return (0..<count).map { index in
            let normalizedPosition: CGFloat = count == 1
                ? 0.5
                : CGFloat(index) / CGFloat(count - 1)
            let centerDistance = abs(normalizedPosition - 0.5) * 2.0 // 0 at center, 1 at edges
            let bellWeight = max(0.24, 1.0 - centerDistance * 0.72)

            if !isActive {
                let calmPeak = min(upperBound, max(floorHeight, upperBound * 0.42))
                let height = floorHeight + (calmPeak - floorHeight) * bellWeight
                return min(upperBound, max(floorHeight, height))
            }

            if reduceMotion {
                let staticRatio = 0.36 + bellWeight * 0.52
                return min(upperBound, max(floorHeight, upperBound * staticRatio))
            }

            let harmonic = harmonicModifiers[index % harmonicModifiers.count]
            let restingActive = min(upperBound, max(floorHeight, upperBound * (0.20 + bellWeight * 0.14)))
            let dynamicSpan = max(0.0, upperBound - restingActive) * clampedLevel * bellWeight * harmonic
            return min(upperBound, max(floorHeight, restingActive + dynamicSpan))
        }
    }
}

// MARK: - Shared Audio-Reactive Waveform View

/// Reusable symmetrical Cobalt-Indigo / Crimson bar visualizer driven by normalized audio level (`0...1`).
public struct RelayWaveformVisualizer: View {
    public let level: Float
    public let isActive: Bool
    public var barCount: Int = 7
    public var barWidth: CGFloat = 2.5
    public var barSpacing: CGFloat = 2.5
    public var maxHeight: CGFloat = 14
    public var activeColor: Color? = nil
    public var idleColor: Color? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    public init(
        level: Float,
        isActive: Bool,
        barCount: Int = 7,
        barWidth: CGFloat = 2.5,
        barSpacing: CGFloat = 2.5,
        maxHeight: CGFloat = 14,
        activeColor: Color? = nil,
        idleColor: Color? = nil
    ) {
        self.level = level
        self.isActive = isActive
        self.barCount = barCount
        self.barWidth = barWidth
        self.barSpacing = barSpacing
        self.maxHeight = maxHeight
        self.activeColor = activeColor
        self.idleColor = idleColor
    }

    private var resolvedActiveColor: Color {
        activeColor ?? Color.omniAccent
    }

    private var resolvedIdleColor: Color {
        if let idleColor {
            return idleColor
        }
        return Color.omniTextMuted.opacity(colorSchemeContrast == .increased ? 0.58 : 0.38)
    }

    public var body: some View {
        let heights = RelayWaveformMetrics.barHeights(
            count: barCount,
            level: level,
            isActive: isActive,
            reduceMotion: reduceMotion,
            maxHeight: maxHeight
        )
        let centerIndex = max(0, (barCount - 1) / 2)

        HStack(alignment: .center, spacing: barSpacing) {
            ForEach(0..<heights.count, id: \.self) { index in
                let isCenterFocus = abs(index - centerIndex) <= 1
                let barFill: Color = isActive
                    ? (isCenterFocus ? resolvedActiveColor : Color.omniAccent.opacity(0.86))
                    : resolvedIdleColor

                RoundedRectangle(cornerRadius: max(1.0, barWidth / 2.0), style: .continuous)
                    .fill(barFill)
                    .frame(width: barWidth, height: heights[index])
            }
        }
        .frame(height: max(4.0, maxHeight))
        .animation(
            reduceMotion ? nil : .spring(response: 0.14, dampingFraction: 0.72),
            value: level
        )
        .animation(
            reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.80),
            value: isActive
        )
        .accessibilityHidden(true)
    }
}

// MARK: - HUD Relay Voice Strip

/// Frosted Cobalt-Indigo voice capture and semantic status strip for the expanded Dynamic Island HUD.
public struct RelayHUDVoiceStrip: View {
    public let isRecording: Bool
    public let audioLevel: Float
    public let markState: OmniMarkState
    public let statusMessage: String
    public let onToggleRecording: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    public init(
        isRecording: Bool,
        audioLevel: Float,
        markState: OmniMarkState,
        statusMessage: String,
        onToggleRecording: @escaping () -> Void
    ) {
        self.isRecording = isRecording
        self.audioLevel = audioLevel
        self.markState = markState
        self.statusMessage = statusMessage
        self.onToggleRecording = onToggleRecording
    }

    private var increaseContrast: Bool {
        colorSchemeContrast == .increased
    }

    private var resolvedStatusText: String {
        let trimmed = statusMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return trimmed
        }
        switch markState {
        case .idle(let wakeArmed):
            return wakeArmed ? "Wake Armed" : "Ready"
        case .awake:
            return "Awake"
        case .listening:
            return "Listening..."
        case .thinking:
            return "Thinking..."
        case .dictating:
            return "Dictating..."
        case .approvalRequired:
            return "Approval"
        case .muted:
            return "Muted"
        case .error:
            return "Audio Error"
        }
    }

    private var stripTintColor: Color {
        if isRecording {
            return Color.omniRed
        }
        switch markState {
        case .idle:
            return Color.omniAccent
        case .awake, .thinking, .dictating:
            return Color.omniAccent
        case .listening:
            return Color.omniEmerald
        case .approvalRequired:
            return Color.omniAmber
        case .muted, .error:
            return Color.omniRed
        }
    }

    private var stripFill: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return ZStack {
            shape.fill(reduceTransparency ? DynamicIslandPalette.opaqueSurface : DynamicIslandPalette.inputFill)

            if !reduceTransparency {
                shape.fill(
                    LinearGradient(
                        colors: [
                            stripTintColor.opacity(isRecording || !markState.isIdle ? 0.16 : 0.08),
                            Color.clear
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
            }
        }
    }

    private var stripBorderColor: Color {
        if increaseContrast {
            return isRecording || !markState.isIdle
                ? stripTintColor.opacity(0.88)
                : DynamicIslandPalette.highContrastInputStroke
        }
        if isRecording || !markState.isIdle {
            return stripTintColor.opacity(0.42)
        }
        return DynamicIslandPalette.inputStroke
    }

    private var statusPillAccent: Color {
        markState.semanticTintColor
    }

    private var isEmphasizedStatus: Bool {
        !markState.isIdle || !statusMessage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var body: some View {
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0

        HStack(spacing: 8) {
            Button(action: onToggleRecording) {
                HStack(spacing: 5.5) {
                    Image(systemName: isRecording ? "stop.circle.fill" : "mic.fill")
                        .foregroundColor(isRecording ? Color.omniRed : Color.omniAccent)
                        .font(.system(size: 13.5, weight: .semibold))
                        .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion && isRecording)
                        .accessibilityHidden(true)

                    Text(isRecording ? "Stop Speaking" : "Click to Speak")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundColor(increaseContrast ? .white : DynamicIslandPalette.textPrimary)
                        .fixedSize(horizontal: true, vertical: false)

                    if isRecording {
                        RelayWaveformVisualizer(
                            level: audioLevel,
                            isActive: true,
                            barCount: 7,
                            barWidth: 2.0,
                            barSpacing: 1.8,
                            maxHeight: 13,
                            activeColor: Color.omniRed
                        )
                    }
                }
                .padding(.horizontal, 10)
                .frame(minHeight: 28)
                .background(
                    Capsule()
                        .fill(
                            isRecording
                                ? Color.omniRed.opacity(reduceTransparency ? 0.30 : 0.20)
                                : DynamicIslandPalette.controlFill
                        )
                )
                .overlay(
                    Capsule()
                        .stroke(
                            isRecording
                                ? Color.omniRed.opacity(increaseContrast ? 0.90 : 0.58)
                                : (increaseContrast ? DynamicIslandPalette.highContrastInputStroke : DynamicIslandPalette.inputStroke),
                            lineWidth: strokeWidth
                        )
                )
                .contentShape(Capsule())
            }
            .buttonStyle(OmniTactileButtonStyle())
            .accessibilityLabel(isRecording ? "Stop speaking" : "Click to speak")
            .accessibilityValue(isRecording ? "Recording voice command" : "Idle")
            .accessibilityHint(isRecording ? "Stops recording and processes your command" : "Starts voice command capture")

            Spacer(minLength: 4)

            // Semantic Brand Mark + Live Status Pill (replaces legacy ProgressView and 5.5pt circle dot)
            HStack(spacing: 5) {
                OmniMarkView(state: markState, size: 12, forceDarkSurface: true)

                Text(resolvedStatusText)
                    .font(.system(size: 10, weight: isEmphasizedStatus ? .semibold : .medium, design: .rounded))
                    .foregroundColor(
                        isEmphasizedStatus
                            ? (increaseContrast ? .white : DynamicIslandPalette.textPrimary)
                            : DynamicIslandPalette.textSecondary
                    )
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                Capsule()
                    .fill(
                        !markState.isIdle
                            ? statusPillAccent.opacity(reduceTransparency ? 0.26 : 0.14)
                            : DynamicIslandPalette.controlFill.opacity(reduceTransparency ? 1.0 : 0.72)
                    )
            )
            .overlay(
                Capsule()
                    .stroke(
                        !markState.isIdle
                            ? statusPillAccent.opacity(increaseContrast || differentiateWithoutColor ? 0.85 : 0.45)
                            : (increaseContrast ? DynamicIslandPalette.highContrastInputStroke : DynamicIslandPalette.inputStroke.opacity(0.7)),
                        lineWidth: increaseContrast || (!markState.isIdle && differentiateWithoutColor) ? 1.5 : 0.8
                    )
            )
            .accessibilityElement(children: .combine)
            .accessibilityLabel(resolvedStatusText)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .frame(minHeight: 38)
        .background(stripFill)
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .inset(by: strokeWidth * 0.5)
                .stroke(stripBorderColor, lineWidth: strokeWidth)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .inset(by: 0.75)
                .stroke(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(increaseContrast ? 0.24 : 0.12),
                            Color.clear
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.75
                )
        )
        .environment(\.colorScheme, .dark)
        .animation(
            reduceMotion ? nil : .easeInOut(duration: 0.16),
            value: isRecording
        )
    }
}

// MARK: - Live Transcript Framing Surface

/// Cobalt-Indigo frosted quote card presenting live speech recognition transcripts in the HUD.
public struct RelayTranscriptSurface: View {
    public let transcript: String

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    public init(transcript: String) {
        self.transcript = transcript
    }

    private var increaseContrast: Bool {
        colorSchemeContrast == .increased
    }

    public var body: some View {
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0

        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "quote.opening")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundColor(Color.omniAccent)
                .padding(.top, 1.5)
                .accessibilityHidden(true)

            Text("\"\(transcript)\"")
                .font(.system(size: 10.5, design: .rounded))
                .foregroundColor(increaseContrast ? .white : DynamicIslandPalette.textPrimary.opacity(0.92))
                .italic()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(reduceTransparency ? DynamicIslandPalette.opaqueSurface : DynamicIslandPalette.inputFill)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.omniAccent.opacity(reduceTransparency ? 0.10 : 0.06))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(
                    increaseContrast ? DynamicIslandPalette.highContrastInputStroke : Color.omniAccent.opacity(0.28),
                    lineWidth: strokeWidth
                )
        )
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Live voice transcript: \(transcript)")
    }
}
