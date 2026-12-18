//
//  OmniNotchEdgeLight.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 18/12/26.
//

import CoreGraphics
import Foundation
import SwiftUI

// MARK: - OmniMarkState Collapsed Wing Metadata

public nonisolated extension OmniMarkState {
    /// True when the assistant mark represents standby readiness (wake-armed or unarmed).
    var isIdle: Bool {
        if case .idle = self { return true }
        return false
    }

    /// Concise single-word label calibrated for compact 76-80 pt collapsed notch wings.
    var compactWingLabel: String {
        switch self {
        case .idle(let wakeArmed):
            return wakeArmed ? "Armed" : "Ready"
        case .awake:
            return "Awake"
        case .listening:
            return "Listen"
        case .thinking:
            return "Think"
        case .dictating:
            return "Dictate"
        case .approvalRequired:
            return "Approve"
        case .muted:
            return "Muted"
        case .error:
            return "Error"
        }
    }
}

public extension OmniMarkState {
    /// Adaptive semantic accent aligned with `OmniMarkView` and `DesignTokens`.
    var semanticTintColor: Color {
        switch self {
        case .idle(let wakeArmed):
            return wakeArmed ? Color.omniAccent : Color.omniEmerald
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
}

// MARK: - Edge Light State Resolution

/// Resolved collapsed notch perimeter illumination state matching Liquid Titanium and operational status cues.
public nonisolated enum OmniNotchEdgeLightMode: Sendable, Equatable {
    case stealth
    case titaniumSpecular
    case awake
    case listening(level: Float)
    case thinking
    case dictating
    case approvalRequired
    case muted
    case error
    case dragDropReady
    case meetingRecording(paused: Bool)

    /// Deterministically resolves the collapsed notch Edge Light mode from live HUD, voice, and Live Activity signals.
    public static func resolve(
        markState: OmniMarkState,
        isHovered: Bool,
        isDragHovered: Bool,
        isMeetingRecording: Bool,
        isMeetingPaused: Bool,
        hasHardwareNotch: Bool,
        hasWings: Bool
    ) -> OmniNotchEdgeLightMode {
        if isDragHovered {
            return .dragDropReady
        }

        switch markState {
        case .muted:
            return .muted
        case .error:
            return .error
        case .approvalRequired:
            return .approvalRequired
        case .dictating:
            return .dictating
        case .awake:
            return .awake
        case .listening(let level):
            return .listening(level: max(0, min(1, level)))
        case .thinking:
            return .thinking
        case .idle:
            break
        }

        if isMeetingRecording {
            return .meetingRecording(paused: isMeetingPaused)
        }

        if isHovered || hasWings || !hasHardwareNotch {
            return .titaniumSpecular
        }

        return .stealth
    }

    /// True when the mode requires continuous beam animation (gated strictly on active thinking).
    public var isAnimatedBeam: Bool {
        if case .thinking = self { return true }
        return false
    }
}

// MARK: - Edge Light Rim Overlay

/// Renders an inset Liquid Titanium & semantic Edge Light rim strictly inside a collapsed notch shape.
public struct OmniNotchEdgeLightOverlay<ShapeType: InsettableShape>: View {
    public let shape: ShapeType
    public let mode: OmniNotchEdgeLightMode
    public var isHovered: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    public init(shape: ShapeType, mode: OmniNotchEdgeLightMode, isHovered: Bool = false) {
        self.shape = shape
        self.mode = mode
        self.isHovered = isHovered
    }

    private var increaseContrast: Bool {
        colorSchemeContrast == .increased
    }

    public var body: some View {
        Group {
            if mode.isAnimatedBeam && !reduceMotion {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                    rimContent(time: timeline.date.timeIntervalSinceReferenceDate)
                }
            } else {
                rimContent(time: 0)
            }
        }
        .environment(\.colorScheme, .dark)
        .animation(
            reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.84),
            value: mode
        )
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func rimContent(time: TimeInterval) -> some View {
        let width = resolvedLineWidth
        let insetAmount = width * 0.5

        if width <= 0 {
            EmptyView()
        } else if case .thinking = mode {
            thinkingRim(insetAmount: insetAmount, lineWidth: width, time: time)
        } else {
            ZStack {
                shape
                    .inset(by: insetAmount)
                    .stroke(primaryRimGradient, style: primaryStrokeStyle(lineWidth: width))

                if let lowerAccent = lowerChamferAccentColor {
                    shape
                        .inset(by: max(0.75, width))
                        .stroke(
                            LinearGradient(
                                colors: [Color.clear, lowerAccent.opacity(increaseContrast ? 0.55 : 0.36), Color.clear],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.9
                        )
                }
            }
        }
    }

    private func thinkingRim(insetAmount: CGFloat, lineWidth: CGFloat, time: TimeInterval) -> some View {
        let degrees = reduceMotion ? 45.0 : (time.truncatingRemainder(dividingBy: 2.2) / 2.2) * 360.0
        return ZStack {
            shape
                .inset(by: insetAmount)
                .stroke(
                    AngularGradient(
                        colors: [
                            Color.omniAccent.opacity(0.24),
                            Color.omniAccent,
                            Color.white.opacity(0.92),
                            Color.omniEmerald,
                            Color.omniAccent.opacity(0.24)
                        ],
                        center: .center,
                        angle: .degrees(degrees)
                    ),
                    style: primaryStrokeStyle(lineWidth: lineWidth)
                )

            shape
                .inset(by: max(0.75, lineWidth))
                .stroke(
                    LinearGradient(
                        colors: [Color.clear, Color.omniAccent.opacity(0.32), Color.clear],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.85
                )
        }
    }

    private var resolvedLineWidth: CGFloat {
        switch mode {
        case .stealth:
            return increaseContrast ? 1.5 : 0.0
        case .titaniumSpecular:
            return increaseContrast ? 1.5 : (isHovered ? 1.15 : 1.0)
        case .awake, .approvalRequired, .error, .dragDropReady, .thinking:
            return increaseContrast ? 1.75 : 1.35
        case .listening(let level):
            let base: CGFloat = 1.1 + CGFloat(level) * 0.4
            return increaseContrast ? max(1.65, base + 0.25) : base
        case .dictating, .muted, .meetingRecording:
            return increaseContrast ? 1.65 : 1.2
        }
    }

    private func primaryStrokeStyle(lineWidth: CGFloat) -> StrokeStyle {
        if differentiateWithoutColor {
            switch mode {
            case .approvalRequired, .dragDropReady:
                return StrokeStyle(lineWidth: lineWidth, lineCap: .round, dash: [6, 3])
            case .muted, .error:
                return StrokeStyle(lineWidth: lineWidth, lineCap: .round, dash: [4, 3])
            case .meetingRecording(let paused) where paused:
                return StrokeStyle(lineWidth: lineWidth, lineCap: .round, dash: [5, 3])
            default:
                return StrokeStyle(lineWidth: lineWidth, lineCap: .round)
            }
        }
        return StrokeStyle(lineWidth: lineWidth, lineCap: .round)
    }

    private var primaryRimGradient: LinearGradient {
        switch mode {
        case .stealth:
            return LinearGradient(
                colors: [DynamicIslandPalette.highContrastSurfaceStroke],
                startPoint: .top,
                endPoint: .bottom
            )
        case .titaniumSpecular:
            let topOpacity: Double = increaseContrast ? 0.82 : (isHovered ? 0.42 : 0.24)
            let midOpacity: Double = increaseContrast ? 0.56 : (isHovered ? 0.28 : 0.16)
            let bottomOpacity: Double = increaseContrast ? 0.72 : (isHovered ? 0.30 : 0.14)
            return LinearGradient(
                colors: [
                    Color.white.opacity(topOpacity),
                    Color.omniAccent.opacity(midOpacity),
                    Color.white.opacity(bottomOpacity)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .awake:
            return LinearGradient(
                colors: [
                    Color.white.opacity(0.62),
                    Color.omniAccent,
                    Color.omniEmerald.opacity(0.88)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .listening(let level):
            let intensity = 0.58 + Double(level) * 0.42
            return LinearGradient(
                colors: [
                    Color.omniAccent.opacity(intensity * 0.75),
                    Color.omniEmerald.opacity(intensity),
                    Color.white.opacity(0.55 + Double(level) * 0.35)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        case .thinking:
            return LinearGradient(
                colors: [Color.omniAccent, Color.omniEmerald],
                startPoint: .leading,
                endPoint: .trailing
            )
        case .dictating:
            return LinearGradient(
                colors: [
                    Color.omniAccent.opacity(0.62),
                    Color.omniEmerald.opacity(0.95)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        case .approvalRequired:
            return LinearGradient(
                colors: [Color.omniAmber, Color.omniRed.opacity(0.92), Color.omniAmber],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .muted:
            return LinearGradient(
                colors: [
                    Color.omniRed.opacity(increaseContrast ? 0.95 : 0.72),
                    Color.omniRed.opacity(increaseContrast ? 0.85 : 0.52)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        case .error:
            return LinearGradient(
                colors: [Color.omniRed, Color.omniAmber, Color.omniRed],
                startPoint: .leading,
                endPoint: .trailing
            )
        case .dragDropReady:
            return LinearGradient(
                colors: [
                    Color.white.opacity(0.86),
                    Color.omniAccent,
                    Color.omniEmerald
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .meetingRecording(let paused):
            let primary = paused ? Color.omniAmber : Color.omniRed
            return LinearGradient(
                colors: [
                    primary.opacity(0.45),
                    primary.opacity(increaseContrast ? 0.95 : 0.82)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }

    private var lowerChamferAccentColor: Color? {
        switch mode {
        case .stealth, .titaniumSpecular:
            return nil
        case .awake, .thinking:
            return Color.omniAccent
        case .listening, .dictating, .dragDropReady:
            return Color.omniEmerald
        case .approvalRequired:
            return Color.omniAmber
        case .muted, .error:
            return Color.omniRed
        case .meetingRecording(let paused):
            return paused ? Color.omniAmber : Color.omniRed
        }
    }
}

// MARK: - Collapsed Wing Micro-State Badge

/// Compact brand-synchronized status badge for collapsed notch wings (`~76-80 pt` budget).
public struct OmniNotchWingMicroBadge: View {
    public let state: OmniMarkState
    public var label: String? = nil
    public var alignment: Alignment = .trailing
    public var showMark: Bool = true

    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    public init(state: OmniMarkState, label: String? = nil, alignment: Alignment = .trailing, showMark: Bool = true) {
        self.state = state
        self.label = label
        self.alignment = alignment
        self.showMark = showMark
    }

    private var increaseContrast: Bool {
        colorSchemeContrast == .increased
    }

    public var body: some View {
        HStack(spacing: 3.5) {
            if showMark {
                OmniMarkView(state: state, size: 11, forceDarkSurface: true)
            }

            Text(label ?? state.compactWingLabel)
                .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                .foregroundColor(increaseContrast ? .white : DynamicIslandPalette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 1.5)
        .background(
            Capsule()
                .fill(state.semanticTintColor.opacity(increaseContrast ? 0.24 : 0.14))
        )
        .overlay(
            Capsule()
                .stroke(
                    state.semanticTintColor.opacity(increaseContrast ? 0.55 : 0.28),
                    lineWidth: increaseContrast ? 1.0 : 0.5
                )
        )
        .frame(maxWidth: .infinity, alignment: alignment)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label ?? state.accessibilityDescription)
    }
}
