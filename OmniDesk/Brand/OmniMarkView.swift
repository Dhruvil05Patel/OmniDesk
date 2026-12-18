//
//  OmniMarkView.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 18/12/26.
//

import SwiftUI
import AppKit
import CoreGraphics

// MARK: - Unified Brand Mark State

/// Operational visual states rendered by `OmniMarkView` across the Dynamic Island and Dashboard.
public nonisolated enum OmniMarkState: Sendable, Equatable {
    case idle(wakeArmed: Bool)
    case awake
    case listening(level: Float)
    case thinking
    case dictating
    case approvalRequired
    case muted
    case error

    /// Resolves the canonical brand mark state from live voice, assistant, and safety policy signals.
    public static func resolve(
        isMuted: Bool,
        hasError: Bool,
        isDictating: Bool,
        isAwake: Bool,
        isRecording: Bool,
        audioLevel: Float,
        hasApprovalRequest: Bool,
        isProcessing: Bool,
        isWakeWordEnabled: Bool
    ) -> OmniMarkState {
        if isMuted {
            return .muted
        }
        if hasError {
            return .error
        }
        if hasApprovalRequest {
            return .approvalRequired
        }
        if isDictating {
            return .dictating
        }
        if isAwake {
            return .awake
        }
        if isRecording {
            return .listening(level: max(0, min(1, audioLevel)))
        }
        if isProcessing {
            return .thinking
        }
        return .idle(wakeArmed: isWakeWordEnabled)
    }

    public var isThinking: Bool {
        if case .thinking = self { return true }
        return false
    }

    public var isListening: Bool {
        if case .listening = self { return true }
        return false
    }

    /// Concise semantic status string for VoiceOver and accessibility status labels.
    public var accessibilityDescription: String {
        switch self {
        case .idle(let wakeArmed):
            return wakeArmed ? "Ready, wake word armed" : "Idle"
        case .awake:
            return "Awake and listening"
        case .listening:
            return "Listening to voice"
        case .thinking:
            return "Thinking"
        case .dictating:
            return "Dictating at cursor"
        case .approvalRequired:
            return "Action approval required"
        case .muted:
            return "Microphone muted"
        case .error:
            return "Attention required"
        }
    }
}

@MainActor
extension OmniMarkState {
    static func fromLiveSession(
        viewModel: MainViewModel,
        voiceService: VoiceService,
        activationEngine: VoiceActivationEngine,
        policyGate: SafetyPolicyGate
    ) -> OmniMarkState {
        let hasMicError: Bool = {
            if case .error = activationEngine.state { return true }
            return false
        }()
        let hasAssistantError: Bool = {
            if case .error = viewModel.status { return true }
            return false
        }()
        let isDictating: Bool = {
            if case .cursorDictation = viewModel.captureMode { return true }
            return false
        }()
        let isRecording = (voiceService.state == .recording || activationEngine.state == .recording)
        let audioLevel = max(voiceService.audioLevel, activationEngine.audioLevel)
        let isProcessing = (viewModel.status == .processing
            || activationEngine.state == .processing
            || activationEngine.state == .executing)
        return OmniMarkState.resolve(
            isMuted: activationEngine.isMuted,
            hasError: hasMicError || hasAssistantError,
            isDictating: isDictating,
            isAwake: activationEngine.state == .awake,
            isRecording: isRecording,
            audioLevel: audioLevel,
            hasApprovalRequest: policyGate.activeRequest != nil,
            isProcessing: isProcessing,
            isWakeWordEnabled: activationEngine.isWakeWordEnabled
        )
    }
}

// MARK: - Shared Pure-Vector Split-Prism Geometry

/// Shared geometric primitives generating OmniDesk's Liquid Titanium Split-Prism emblem on a normalized `[0, 1]` unit canvas.
public nonisolated enum OmniBrandPrismGeometry {

    public struct EmblemPaths {
        public let upperLeftBlade: CGPath
        public let lowerRightBlade: CGPath
        public let prismCore: CGPath
    }

    /// Generates scaled `CGPath` geometry matching `omnidesk-symbol.svg` (parallel `-42°` channel Split-Prism + 4-point core).
    public static func makePaths(
        in rect: CGRect,
        outerRadiusRatio: CGFloat = 0.44,
        innerRadiusRatio: CGFloat = 0.255,
        halfGapRatio: CGFloat = 0.066,
        coreTipRatio: CGFloat = 0.168
    ) -> EmblemPaths {
        let side = min(rect.width, rect.height)
        let cx = rect.midX
        let cy = rect.midY
        let rOut = side * outerRadiusRatio
        let rIn = side * innerRadiusRatio
        let halfGap = side * halfGapRatio
        let coreTip = side * coreTipRatio
        let curvePull = coreTip * 0.21

        let rad = -42.0 * CGFloat.pi / 180.0
        let ux = cos(rad)
        let uy = sin(rad)
        let nx = -uy
        let ny = ux

        func intersection(sideSign: CGFloat, alongSign: CGFloat, radius: CGFloat) -> CGPoint {
            let d = sideSign * halfGap
            let clamped = min(radius * 0.96, abs(d))
            let along = alongSign * sqrt(max(0.0001, radius * radius - clamped * clamped))
            return CGPoint(x: cx + ux * along + nx * d, y: cy + uy * along + ny * d)
        }

        // Upper-Left Blade (sideSign = -1) in top-down SwiftUI / flipped CG coordinates
        let ulOuterStart = intersection(sideSign: -1, alongSign: -1, radius: rOut)
        let ulOuterEnd = intersection(sideSign: -1, alongSign: 1, radius: rOut)
        let ulInnerEnd = intersection(sideSign: -1, alongSign: 1, radius: rIn)
        let ulInnerStart = intersection(sideSign: -1, alongSign: -1, radius: rIn)

        let ulAngleOut1 = atan2(ulOuterStart.y - cy, ulOuterStart.x - cx)
        let ulAngleOut2 = atan2(ulOuterEnd.y - cy, ulOuterEnd.x - cx)
        let ulAngleIn2 = atan2(ulInnerEnd.y - cy, ulInnerEnd.x - cx)
        let ulAngleIn1 = atan2(ulInnerStart.y - cy, ulInnerStart.x - cx)

        let ulPath = CGMutablePath()
        ulPath.move(to: ulOuterStart)
        ulPath.addArc(center: CGPoint(x: cx, y: cy), radius: rOut, startAngle: ulAngleOut1, endAngle: ulAngleOut2, clockwise: false)
        ulPath.addLine(to: ulInnerEnd)
        ulPath.addArc(center: CGPoint(x: cx, y: cy), radius: rIn, startAngle: ulAngleIn2, endAngle: ulAngleIn1, clockwise: true)
        ulPath.closeSubpath()

        // Lower-Right Blade (sideSign = +1)
        let lrOuterStart = intersection(sideSign: 1, alongSign: 1, radius: rOut)
        let lrOuterEnd = intersection(sideSign: 1, alongSign: -1, radius: rOut)
        let lrInnerEnd = intersection(sideSign: 1, alongSign: -1, radius: rIn)
        let lrInnerStart = intersection(sideSign: 1, alongSign: 1, radius: rIn)

        let lrAngleOut1 = atan2(lrOuterStart.y - cy, lrOuterStart.x - cx)
        let lrAngleOut2 = atan2(lrOuterEnd.y - cy, lrOuterEnd.x - cx)
        let lrAngleIn2 = atan2(lrInnerEnd.y - cy, lrInnerEnd.x - cx)
        let lrAngleIn1 = atan2(lrInnerStart.y - cy, lrInnerStart.x - cx)

        let lrPath = CGMutablePath()
        lrPath.move(to: lrOuterStart)
        lrPath.addArc(center: CGPoint(x: cx, y: cy), radius: rOut, startAngle: lrAngleOut1, endAngle: lrAngleOut2, clockwise: false)
        lrPath.addLine(to: lrInnerEnd)
        lrPath.addArc(center: CGPoint(x: cx, y: cy), radius: rIn, startAngle: lrAngleIn2, endAngle: lrAngleIn1, clockwise: true)
        lrPath.closeSubpath()

        // 4-point faceted Prism Core
        let top = CGPoint(x: cx, y: cy - coreTip)
        let right = CGPoint(x: cx + coreTip, y: cy)
        let bottom = CGPoint(x: cx, y: cy + coreTip)
        let left = CGPoint(x: cx - coreTip, y: cy)

        let corePath = CGMutablePath()
        corePath.move(to: top)
        corePath.addQuadCurve(to: right, control: CGPoint(x: cx + curvePull, y: cy - curvePull))
        corePath.addQuadCurve(to: bottom, control: CGPoint(x: cx + curvePull, y: cy + curvePull))
        corePath.addQuadCurve(to: left, control: CGPoint(x: cx - curvePull, y: cy + curvePull))
        corePath.addQuadCurve(to: top, control: CGPoint(x: cx - curvePull, y: cy - curvePull))
        corePath.closeSubpath()

        return EmblemPaths(
            upperLeftBlade: ulPath,
            lowerRightBlade: lrPath,
            prismCore: corePath
        )
    }

    /// Computes strictly bounded audio waveform bar rectangles centered inside `rect` (never overflowing at `11–12pt`).
    public static func waveformBarRects(in rect: CGRect, level: Float, reduceMotion: Bool) -> [CGRect] {
        let side = min(rect.width, rect.height)
        guard side > 0 else { return [] }

        let barCount = 5
        let usableWidth = side * 0.88
        let barWidth = max(1.0, usableWidth / 9.0)
        let spacing = max(0.6, (usableWidth - CGFloat(barCount) * barWidth) / CGFloat(barCount - 1))
        let totalWidth = CGFloat(barCount) * barWidth + CGFloat(barCount - 1) * spacing
        let startX = rect.midX - totalWidth / 2.0

        let clampedLevel = CGFloat(max(0.08, min(1.0, level)))
        let harmonicWeights: [CGFloat] = [0.46, 0.78, 1.0, 0.82, 0.50]

        return (0..<barCount).map { index in
            let weight = harmonicWeights[index]
            let heightFactor = reduceMotion
                ? (0.38 + weight * 0.42)
                : max(0.24, min(0.92, 0.24 + clampedLevel * weight * 0.72))
            let barHeight = side * heightFactor
            let x = startX + CGFloat(index) * (barWidth + spacing)
            let y = rect.midY - barHeight / 2.0
            return CGRect(x: x, y: y, width: barWidth, height: barHeight)
        }
    }
}

// MARK: - AppKit Menu Bar Template Renderer

/// Renders monochrome macOS menu bar `NSImage` templates from `OmniBrandPrismGeometry`.
public nonisolated enum OmniBrandIconRenderer {

    /// Returns a crisp `18×18 pt` (`isTemplate = true`) macOS Menu Bar image matching the Liquid Titanium Split-Prism emblem.
    public static func menuBarTemplateImage(size: NSSize = NSSize(width: 18, height: 18)) -> NSImage {
        let image = NSImage(size: size, flipped: true) { bounds in
            let insetBounds = bounds.insetBy(dx: 1.0, dy: 1.0)
            let paths = OmniBrandPrismGeometry.makePaths(
                in: insetBounds,
                outerRadiusRatio: 0.46,
                innerRadiusRatio: 0.255,
                halfGapRatio: 0.068,
                coreTipRatio: 0.175
            )
            guard let ctx = NSGraphicsContext.current?.cgContext else {
                return false
            }
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)
            ctx.setFillColor(CGColor(gray: 0.0, alpha: 1.0))
            ctx.addPath(paths.upperLeftBlade)
            ctx.fillPath()
            ctx.addPath(paths.lowerRightBlade)
            ctx.fillPath()
            ctx.addPath(paths.prismCore)
            ctx.fillPath()
            return true
        }
        image.isTemplate = true
        return image
    }
}

// MARK: - Morphing SwiftUI Brand Mark

/// Morphing Liquid Titanium Split-Prism glyph inspired by Scrolltide's Mull constellation and Bencho's state orbs.
public struct OmniMarkView: View {
    public let state: OmniMarkState
    public var size: CGFloat = 15
    public var forceDarkSurface: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    public init(state: OmniMarkState, size: CGFloat = 15, forceDarkSurface: Bool = false) {
        self.state = state
        self.size = size
        self.forceDarkSurface = forceDarkSurface
    }

    private var increaseContrast: Bool {
        colorSchemeContrast == .increased
    }

    private var usesDarkPalette: Bool {
        forceDarkSurface || colorScheme == .dark
    }

    public var body: some View {
        Group {
            if state.isThinking && !reduceMotion {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { timeline in
                    markCanvas(time: timeline.date.timeIntervalSinceReferenceDate)
                }
            } else {
                markCanvas(time: 0)
            }
        }
        .environment(\.colorScheme, usesDarkPalette ? .dark : colorScheme)
        .frame(width: size, height: size)
        .clipped()
        .scaleEffect(state == .awake && !reduceMotion ? 1.08 : 1.0)
        .animation(
            reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.72),
            value: state
        )
        .accessibilityHidden(true)
    }

    private func markCanvas(time: TimeInterval) -> some View {
        Canvas { context, canvasSize in
            let rect = CGRect(origin: .zero, size: canvasSize)
            context.clip(to: Path(rect))
            switch state {
            case .listening(let level):
                drawAudioWaveform(in: &context, rect: rect, level: level)
            case .thinking:
                drawThinkingConstellation(in: &context, rect: rect, time: time)
            case .muted:
                drawSplitPrism(
                    in: &context,
                    rect: rect,
                    titaniumColor: mutedBladeColor,
                    prismColors: [mutedBladeColor, mutedBladeColor],
                    coreColor: Color.omniRed,
                    showSlash: true
                )
            case .error:
                // Open inner aperture slightly (`0.295`) and render high-contrast core ink so `!` stays isolated from amber blades at 11-15pt.
                drawSplitPrism(
                    in: &context,
                    rect: rect,
                    titaniumColor: Color.omniAmber,
                    prismColors: [Color.omniAmber, Color.omniAmber.opacity(0.78)],
                    coreColor: usesDarkPalette ? .white : Color.omniTextPrimary,
                    innerRadiusRatio: 0.295,
                    showAlertCore: true
                )
            case .approvalRequired:
                // Distinct segmented hazard ring + inner dot differentiates approval from .awake without color.
                drawSplitPrism(
                    in: &context,
                    rect: rect,
                    titaniumColor: Color.omniAmber,
                    prismColors: [Color.omniAmber, Color.omniRed],
                    coreColor: usesDarkPalette ? .white : Color.omniTextPrimary,
                    innerRadiusRatio: 0.28,
                    haloColor: Color.omniAmber.opacity(increaseContrast ? 0.65 : 0.42),
                    dashedHalo: true,
                    showApprovalBadgeCore: true
                )
            case .dictating:
                drawSplitPrism(
                    in: &context,
                    rect: rect,
                    titaniumColor: titaniumBladeColor,
                    prismColors: [Color.omniAccent, Color.omniEmerald],
                    coreColor: Color.omniAccent,
                    showCursorCore: true
                )
            case .awake:
                drawSplitPrism(
                    in: &context,
                    rect: rect,
                    titaniumColor: usesDarkPalette ? .white : Color.omniTextPrimary,
                    prismColors: [Color.omniAccent, Color.omniEmerald],
                    coreColor: usesDarkPalette ? .white : Color.omniAccent,
                    haloColor: Color.omniAccent.opacity(increaseContrast ? 0.55 : 0.34)
                )
            case .idle(let wakeArmed):
                let prismColors: [Color] = wakeArmed
                    ? [Color.omniAccent, Color.omniEmerald]
                    : [Color.omniAccent, Color.omniAccent.opacity(0.80)]
                let coreColor = wakeArmed
                    ? (usesDarkPalette ? .white : Color.omniAccent)
                    : (usesDarkPalette ? Color.omniEmerald : Color.omniAccent)
                drawSplitPrism(
                    in: &context,
                    rect: rect,
                    titaniumColor: titaniumBladeColor,
                    prismColors: prismColors,
                    coreColor: coreColor,
                    hollowCore: differentiateWithoutColor && !wakeArmed
                )
            }
        }
    }

    private var titaniumBladeColor: Color {
        usesDarkPalette
            ? Color(white: increaseContrast ? 0.98 : 0.90)
            : Color.omniTextPrimary
    }

    private var mutedBladeColor: Color {
        usesDarkPalette
            ? Color.white.opacity(increaseContrast ? 0.55 : 0.38)
            : Color.omniTextMuted
    }

    private func drawSplitPrism(
        in context: inout GraphicsContext,
        rect: CGRect,
        titaniumColor: Color,
        prismColors: [Color],
        coreColor: Color,
        innerRadiusRatio: CGFloat = 0.255,
        haloColor: Color? = nil,
        dashedHalo: Bool = false,
        hollowCore: Bool = false,
        showSlash: Bool = false,
        showAlertCore: Bool = false,
        showApprovalBadgeCore: Bool = false,
        showCursorCore: Bool = false
    ) {
        let side = min(rect.width, rect.height)
        if let haloColor {
            let haloRect = rect.insetBy(dx: side * 0.04, dy: side * 0.04)
            let lineWidth = max(1.0, side * 0.08)
            let style = dashedHalo
                ? StrokeStyle(lineWidth: lineWidth, lineCap: .round, dash: [max(1.5, side * 0.14), max(1.2, side * 0.12)])
                : StrokeStyle(lineWidth: lineWidth)
            context.stroke(Path(ellipseIn: haloRect), with: .color(haloColor), style: style)
        }

        let paths = OmniBrandPrismGeometry.makePaths(in: rect, innerRadiusRatio: innerRadiusRatio)
        let prismGradient = Gradient(colors: prismColors)

        context.fill(Path(paths.upperLeftBlade), with: .color(titaniumColor))
        context.fill(
            Path(paths.lowerRightBlade),
            with: .linearGradient(
                prismGradient,
                startPoint: CGPoint(x: rect.maxX * 0.85, y: rect.minY + side * 0.25),
                endPoint: CGPoint(x: rect.minX + side * 0.25, y: rect.maxY * 0.85)
            )
        )

        if showCursorCore {
            let barW = max(1.4, side * 0.12)
            let barH = side * 0.32
            let barRect = CGRect(
                x: rect.midX - barW / 2,
                y: rect.midY - barH / 2,
                width: barW,
                height: barH
            )
            context.fill(
                Path(roundedRect: barRect, cornerRadius: barW / 2),
                with: .color(coreColor)
            )
        } else if showAlertCore || showApprovalBadgeCore {
            let stemW = max(1.3, side * 0.115)
            let stemH = side * 0.185
            let stemRect = CGRect(
                x: rect.midX - stemW / 2,
                y: rect.midY - side * 0.165,
                width: stemW,
                height: stemH
            )
            let dotR = max(0.75, min(side * 0.062, stemW * 0.58))
            let dotCenterY = rect.midY + side * 0.115
            let dotRect = CGRect(
                x: rect.midX - dotR,
                y: dotCenterY - dotR,
                width: dotR * 2,
                height: dotR * 2
            )
            context.fill(Path(roundedRect: stemRect, cornerRadius: stemW / 2), with: .color(coreColor))
            context.fill(Path(ellipseIn: dotRect), with: .color(coreColor))
        } else if hollowCore {
            context.stroke(
                Path(paths.prismCore),
                with: .color(coreColor),
                lineWidth: max(1.1, side * 0.09)
            )
        } else {
            context.fill(Path(paths.prismCore), with: .color(coreColor))
        }

        if showSlash {
            var slash = Path()
            let inset = side * 0.16
            slash.move(to: CGPoint(x: rect.minX + inset, y: rect.minY + inset))
            slash.addLine(to: CGPoint(x: rect.maxX - inset, y: rect.maxY - inset))
            context.stroke(
                slash,
                with: .color(Color.omniRed),
                style: StrokeStyle(lineWidth: max(1.5, side * 0.125), lineCap: .round)
            )
        }
    }

    private func drawAudioWaveform(in context: inout GraphicsContext, rect: CGRect, level: Float) {
        let bars = OmniBrandPrismGeometry.waveformBarRects(in: rect, level: level, reduceMotion: reduceMotion)
        for (index, barRect) in bars.enumerated() {
            let color: Color = (index == 2) ? Color.omniEmerald : Color.omniAccent
            context.fill(
                Path(roundedRect: barRect, cornerRadius: barRect.width / 2),
                with: .color(color)
            )
        }
    }

    private func drawThinkingConstellation(in context: inout GraphicsContext, rect: CGRect, time: TimeInterval) {
        let side = min(rect.width, rect.height)
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let dotCount = 6
        let baseOrbitRadius = side * 0.30
        let phase = reduceMotion ? 0.0 : time * 2.8

        let paths = OmniBrandPrismGeometry.makePaths(
            in: rect,
            outerRadiusRatio: 0.45,
            innerRadiusRatio: 0.36,
            halfGapRatio: 0.06,
            coreTipRatio: 0.11
        )
        context.fill(Path(paths.upperLeftBlade), with: .color(titaniumBladeColor.opacity(0.45)))
        context.fill(Path(paths.lowerRightBlade), with: .color(Color.omniAccent.opacity(0.55)))

        for idx in 0..<dotCount {
            let baseAngle = (CGFloat(idx) / CGFloat(dotCount)) * (2 * .pi) + CGFloat(phase)
            let breathe = reduceMotion ? 1.0 : (0.86 + 0.18 * sin(CGFloat(time * 3.6) + CGFloat(idx) * 1.05))
            let r = baseOrbitRadius * breathe
            let dotRadius = max(1.0, side * (idx % 2 == 0 ? 0.08 : 0.066))
            let pt = CGPoint(
                x: center.x + cos(baseAngle) * r,
                y: center.y + sin(baseAngle) * r
            )
            let dotRect = CGRect(
                x: pt.x - dotRadius,
                y: pt.y - dotRadius,
                width: dotRadius * 2,
                height: dotRadius * 2
            )
            let color: Color = (idx % 2 == 0) ? Color.omniAccent : Color.omniEmerald
            context.fill(Path(ellipseIn: dotRect), with: .color(color))
        }
    }
}
