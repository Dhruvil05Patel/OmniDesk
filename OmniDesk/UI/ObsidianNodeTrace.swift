//
//  ObsidianNodeTrace.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 23/12/26.
//

import CoreGraphics
import Foundation
import SwiftUI

/// Presentation surface style for Obsidian node execution workflow traces.
public nonisolated enum ObsidianNodeTraceStyle: Sendable, Equatable {
    case dynamicIsland
    case dashboard
}

/// Pure, non-isolated formatting and aggregation helpers for workflow node trace strips.
public nonisolated enum ObsidianNodeTraceMetrics: Sendable {

    /// Returns the non-negative sum of step execution durations in milliseconds.
    public static func totalDurationMs(for steps: [AgentToolTraceStep]) -> Double {
        steps.reduce(0.0) { partial, step in
            partial + max(0.0, step.durationMs)
        }
    }

    /// Formats a millisecond latency metric matching trace badge granularity.
    public static func formattedDuration(ms: Double) -> String {
        let clamped = max(0.0, ms)
        let rounded = Int(clamped.rounded())
        if clamped > 0 && rounded == 0 {
            return "<1ms"
        }
        if rounded >= 1000 {
            return String(format: "%.1fs", clamped / 1000.0)
        }
        return "\(max(0, rounded))ms"
    }

    /// Counts unsuccessful execution nodes within a workflow trace.
    public static func failureCount(in steps: [AgentToolTraceStep]) -> Int {
        steps.reduce(into: 0) { count, step in
            if !step.success {
                count += 1
            }
        }
    }

    /// Builds an accessible summary label describing workflow node count and cumulative duration.
    public static func workflowSummaryText(for steps: [AgentToolTraceStep]) -> String {
        guard !steps.isEmpty else { return "0 steps" }
        let stepNoun = steps.count == 1 ? "step" : "steps"
        let total = formattedDuration(ms: totalDurationMs(for: steps))
        let failures = failureCount(in: steps)
        if failures > 0 {
            return "\(steps.count) \(stepNoun) • \(total) • \(failures) failed"
        }
        return "\(steps.count) \(stepNoun) • \(total)"
    }
}

/// Connected Obsidian node workflow trace showing directional execution flow across connectors.
public struct ObsidianNodeTraceStrip: View {
    public let steps: [AgentToolTraceStep]
    public let style: ObsidianNodeTraceStyle

    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    public init(
        steps: [AgentToolTraceStep],
        style: ObsidianNodeTraceStyle
    ) {
        self.steps = steps
        self.style = style
    }

    private var increaseContrast: Bool {
        colorSchemeContrast == .increased
    }

    private var isDynamicIsland: Bool {
        style == .dynamicIsland
    }

    private var labelColor: Color {
        isDynamicIsland ? DynamicIslandPalette.textPrimary : Color.omniTextPrimary
    }

    private var secondaryColor: Color {
        isDynamicIsland ? DynamicIslandPalette.textSecondary : Color.omniTextSecondary
    }

    private var mutedColor: Color {
        isDynamicIsland ? DynamicIslandPalette.textMuted : Color.omniTextMuted
    }

    public var body: some View {
        if steps.isEmpty {
            EmptyView()
        } else if isDynamicIsland {
            stripBody
                .environment(\.colorScheme, .dark)
        } else {
            stripBody
        }
    }

    private var stripBody: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                workflowOriginBadge

                ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                    nodeRailConnector(
                        allSucceeded: (index == 0 ? true : steps[index - 1].success) && step.success
                    )

                    nodeCard(for: step, index: index)
                }
            }
            .padding(.horizontal, 2)
            .padding(.vertical, 2)
        }
        .accessibilityElement(children: .contain)
    }

    private var workflowOriginBadge: some View {
        let failures = ObsidianNodeTraceMetrics.failureCount(in: steps)
        let originAccent: Color = failures > 0 ? Color.omniAmber : Color.omniAccent
        let originText = steps.count > 1
            ? "\(steps.count) nodes · \(ObsidianNodeTraceMetrics.formattedDuration(ms: ObsidianNodeTraceMetrics.totalDurationMs(for: steps)))"
            : "Trace"

        return HStack(spacing: 5) {
            Circle()
                .fill(originAccent)
                .frame(width: 5, height: 5)
                .accessibilityHidden(true)

            Text(originText)
                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                .foregroundColor(secondaryColor)
                .lineLimit(1)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(originFillColor)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(originBorderColor, lineWidth: increaseContrast ? 1.5 : 1.0)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Workflow summary: \(ObsidianNodeTraceMetrics.workflowSummaryText(for: steps))")
    }

    private func nodeRailConnector(allSucceeded: Bool) -> some View {
        let railColor: Color = {
            if !allSucceeded {
                return Color.omniRed.opacity(increaseContrast ? 0.85 : 0.48)
            }
            return isDynamicIsland
                ? (increaseContrast ? DynamicIslandPalette.highContrastInputStroke : DynamicIslandPalette.inputStroke)
                : (increaseContrast ? Color.omniBorderHover : Color.omniBorder)
        }()

        return HStack(spacing: 1) {
            Circle()
                .fill(railColor)
                .frame(width: 3, height: 3)

            Rectangle()
                .fill(railColor)
                .frame(width: 7, height: increaseContrast ? 1.5 : 1.0)

            Image(systemName: "chevron.right")
                .font(.system(size: 6.5, weight: .bold))
                .foregroundColor(mutedColor)

            Rectangle()
                .fill(railColor)
                .frame(width: 4, height: increaseContrast ? 1.5 : 1.0)
        }
        .padding(.horizontal, 1)
        .accessibilityHidden(true)
    }

    private func nodeCard(for step: AgentToolTraceStep, index: Int) -> some View {
        let statusColor: Color = step.success ? Color.omniEmerald : Color.omniRed
        let statusSymbol = step.success ? "checkmark.circle.fill" : "xmark.octagon.fill"
        let strokeLineWidth: CGFloat = increaseContrast ? 1.5 : 1.0
        let usesDashedFailureBorder = differentiateWithoutColor && !step.success

        return HStack(spacing: 5) {
            Image(systemName: statusSymbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(statusColor)
                .accessibilityHidden(true)

            Text(step.readableConnectorLabel)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundColor(labelColor)
                .lineLimit(1)

            Text(step.formattedDurationText)
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .foregroundColor(secondaryColor)
                .lineLimit(1)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(durationSubpillFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .stroke(durationSubpillStroke, lineWidth: increaseContrast ? 1.25 : 0.75)
                )
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(nodeCardBackground(success: step.success))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(
                    nodeBorderColor(success: step.success),
                    style: StrokeStyle(
                        lineWidth: strokeLineWidth,
                        dash: usesDashedFailureBorder ? [4, 2] : []
                    )
                )
        )
        .help("\(step.toolName) — \(step.summary)")
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            "Step \(index + 1): \(step.readableConnectorLabel), \(step.success ? "succeeded" : "failed") in \(step.formattedDurationText)"
        )
        .accessibilityHint(step.summary)
    }

    private var originFillColor: Color {
        if isDynamicIsland {
            return reduceTransparency ? DynamicIslandPalette.opaqueSurface : DynamicIslandPalette.inputFill
        }
        return reduceTransparency ? Color.omniCardSurface : Color.omniInputSurface
    }

    private var originBorderColor: Color {
        if isDynamicIsland {
            return increaseContrast ? DynamicIslandPalette.highContrastInputStroke : DynamicIslandPalette.inputStroke
        }
        return increaseContrast ? Color.omniBorderHover : Color.omniBorder
    }

    private var durationSubpillFill: Color {
        if isDynamicIsland {
            return reduceTransparency ? DynamicIslandPalette.opaqueSurface : DynamicIslandPalette.inputFill
        }
        return reduceTransparency ? Color.omniCardSurface : Color.omniInputSurface
    }

    private var durationSubpillStroke: Color {
        if isDynamicIsland {
            return increaseContrast ? DynamicIslandPalette.highContrastInputStroke : DynamicIslandPalette.inputStroke
        }
        return increaseContrast ? Color.omniBorderHover : Color.omniBorder
    }

    @ViewBuilder
    private func nodeCardBackground(success: Bool) -> some View {
        let corner = RoundedRectangle(cornerRadius: 8, style: .continuous)
        if !success {
            let tintOpacity: Double = reduceTransparency ? 0.22 : (isDynamicIsland ? 0.16 : 0.10)
            corner
                .fill(isDynamicIsland ? DynamicIslandPalette.opaqueSurface : Color.omniCardSurface)
                .overlay(corner.fill(Color.omniRed.opacity(tintOpacity)))
        } else if isDynamicIsland {
            if reduceTransparency {
                corner.fill(DynamicIslandPalette.opaqueSurface)
            } else {
                corner
                    .fill(
                        LinearGradient(
                            colors: [DynamicIslandPalette.controlFill, DynamicIslandPalette.surface],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
            }
        } else {
            corner.fill(reduceTransparency ? Color.omniCardSurface : Color.omniPillBackground)
        }
    }

    private func nodeBorderColor(success: Bool) -> Color {
        if !success {
            return Color.omniRed.opacity(increaseContrast ? 0.90 : 0.55)
        }
        if isDynamicIsland {
            return increaseContrast ? DynamicIslandPalette.highContrastSurfaceStroke : DynamicIslandPalette.inputStroke
        }
        return increaseContrast ? Color.omniBorderHover : Color.omniBorder
    }
}
