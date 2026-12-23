//
//  SafetyAuthorizationCard.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 23/12/26.
//

import CoreGraphics
import Foundation
import SwiftUI

/// Structured key-value parameter row rendered inside `SafetyAuthorizationDialogContent`.
public nonisolated struct SafetyAuthorizationParameterRow: Identifiable, Sendable, Equatable {
    public let id: String
    public let key: String
    public let valueText: String

    public init(key: String, valueText: String) {
        self.id = key
        self.key = key
        self.valueText = valueText
    }
}

/// Pure, non-isolated formatting and semantic risk metadata helpers for Action Authorization modals.
public nonisolated enum SafetyAuthorizationMetrics: Sendable {

    /// Human-readable uppercase pill title for each `ActionRiskLevel`.
    public static func riskBadgeTitle(for level: ActionRiskLevel) -> String {
        switch level {
        case .destructiveOrOutbound:
            return "HIGH RISK · OUTBOUND"
        case .reversibleWrite:
            return "REVERSIBLE WRITE"
        case .safeReadOnly:
            return "SAFE READ-ONLY"
        }
    }

    /// Distinct SF Symbol per risk tier for `Differentiate Without Color` compliance.
    public static func riskSymbolName(for level: ActionRiskLevel) -> String {
        switch level {
        case .destructiveOrOutbound:
            return "xmark.octagon.fill"
        case .reversibleWrite:
            return "pencil.circle.fill"
        case .safeReadOnly:
            return "checkmark.shield.fill"
        }
    }

    /// Spoken VoiceOver classification summary for the active action risk tier.
    public static func riskAccessibilityDescription(for level: ActionRiskLevel) -> String {
        switch level {
        case .destructiveOrOutbound:
            return "High risk destructive or outbound action"
        case .reversibleWrite:
            return "Reversible write action"
        case .safeReadOnly:
            return "Safe read-only action"
        }
    }

    /// Converts untyped Foundation action arguments into deterministic, sorted display rows.
    public static func formattedParameters(from arguments: [String: Any]) -> [SafetyAuthorizationParameterRow] {
        arguments.keys.sorted().map { key in
            let rawString = String(describing: arguments[key] ?? "")
            let normalized = rawString
                .replacingOccurrences(of: "\r\n", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return SafetyAuthorizationParameterRow(
                key: key,
                valueText: normalized.isEmpty ? "(empty)" : normalized
            )
        }
    }
}

/// Liquid Titanium Zero-Trust action authorization card pairing `OmniMarkView` with accessible risk indicators.
public struct SafetyAuthorizationDialogContent: View {
    public let toolName: String
    public let connectorId: String
    public let riskLevel: ActionRiskLevel
    public let descriptionText: String
    public let parameters: [SafetyAuthorizationParameterRow]
    public let timeoutRemaining: Int?
    public let onReject: () -> Void
    public let onApprove: () -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    public init(
        toolName: String,
        connectorId: String,
        riskLevel: ActionRiskLevel,
        descriptionText: String,
        parameters: [SafetyAuthorizationParameterRow],
        timeoutRemaining: Int? = nil,
        onReject: @escaping () -> Void,
        onApprove: @escaping () -> Void
    ) {
        self.toolName = toolName
        self.connectorId = connectorId
        self.riskLevel = riskLevel
        self.descriptionText = descriptionText
        self.parameters = parameters
        self.timeoutRemaining = timeoutRemaining
        self.onReject = onReject
        self.onApprove = onApprove
    }

    private var increaseContrast: Bool {
        colorSchemeContrast == .increased
    }

    private var strokeColor: Color {
        increaseContrast ? Color.omniBorderHover : Color.omniBorder
    }

    private var strokeWidth: CGFloat {
        increaseContrast ? 1.5 : 1.0
    }

    private var riskAccentColor: Color {
        switch riskLevel {
        case .destructiveOrOutbound:
            return Color.omniRed
        case .reversibleWrite:
            return Color.omniAmber
        case .safeReadOnly:
            return Color.omniEmerald
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            headerSection

            Divider()
                .background(Color.omniBorder)

            actionSummarySection

            if !parameters.isEmpty {
                parametersSection
            }

            Divider()
                .background(Color.omniBorder)

            actionFooterBar
        }
        .padding(20)
        .frame(minWidth: 420, idealWidth: 480, maxWidth: 520)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.omniCardSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            increaseContrast ? Color.omniTextSecondary : Color.omniBorderHover,
                            strokeColor
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: strokeWidth
                )
                .allowsHitTesting(false)
        )
        .shadow(color: Color.black.opacity(reduceTransparency ? 0.14 : 0.26), radius: 24, y: 12)
    }

    private var headerSection: some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(reduceTransparency ? Color.omniCardSurface : Color.omniInputSurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(
                                riskAccentColor.opacity(increaseContrast ? 0.85 : 0.42),
                                lineWidth: strokeWidth
                            )
                    )

                OmniMarkView(state: .approvalRequired, size: 22)
            }
            .frame(width: 36, height: 36)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("Action Authorization Required")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundColor(Color.omniTextPrimary)

                Text("Confirm before OmniDesk executes this desktop action.")
                    .font(.system(size: 11))
                    .foregroundColor(Color.omniTextSecondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 6)

            riskBadgeView
        }
    }

    private var riskBadgeView: some View {
        let isDashedDestructive = differentiateWithoutColor && riskLevel == .destructiveOrOutbound

        return HStack(spacing: 4) {
            Image(systemName: SafetyAuthorizationMetrics.riskSymbolName(for: riskLevel))
                .font(.system(size: 9.5, weight: .bold))
                .foregroundColor(riskAccentColor)
                .accessibilityHidden(true)

            Text(SafetyAuthorizationMetrics.riskBadgeTitle(for: riskLevel))
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundColor(Color.omniTextPrimary)
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .frame(minHeight: 24)
        .background(
            Capsule()
                .fill(riskAccentColor.opacity(reduceTransparency ? 0.20 : 0.12))
        )
        .overlay(
            Capsule()
                .strokeBorder(
                    riskAccentColor.opacity(increaseContrast ? 0.90 : 0.50),
                    style: StrokeStyle(
                        lineWidth: strokeWidth,
                        dash: isDashedDestructive ? [4, 2] : []
                    )
                )
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(SafetyAuthorizationMetrics.riskAccessibilityDescription(for: riskLevel))
    }

    private var actionSummarySection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Text("TOOL")
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundColor(Color.omniTextMuted)

                Text(toolName)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundColor(Color.omniTextPrimary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(reduceTransparency ? Color.omniCardSurface : Color.omniPillBackground)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .stroke(strokeColor, lineWidth: strokeWidth)
                    )
                    .lineLimit(1)

                Spacer(minLength: 4)

                if let remaining = timeoutRemaining, remaining > 0 {
                    Text("\(remaining)s")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundColor(Color.omniTextSecondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            Capsule()
                                .fill(reduceTransparency ? Color.omniCardSurface : Color.omniInputSurface)
                        )
                        .overlay(
                            Capsule()
                                .stroke(strokeColor, lineWidth: strokeWidth)
                        )
                        .accessibilityLabel("Expires in \(remaining) seconds")
                }

                Text(connectorId)
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundColor(Color.omniTextMuted)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Text(descriptionText)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(Color.omniTextPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(reduceTransparency ? Color.omniCardSurface : Color.omniInputSurface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(strokeColor, lineWidth: strokeWidth)
                )

            HStack(spacing: 5) {
                Image(systemName: "mic.fill")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(Color.omniAccent)
                    .accessibilityHidden(true)

                Text("Say \"Confirm\" or \"Cancel\" to respond hands-free")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(Color.omniTextSecondary)
            }
            .padding(.top, 1)
            .accessibilityElement(children: .combine)
        }
    }

    private var parametersSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("PARAMETERS")
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .foregroundColor(Color.omniTextSecondary)
                .tracking(0.6)

            VStack(spacing: 0) {
                ForEach(Array(parameters.enumerated()), id: \.element.id) { index, row in
                    if index > 0 {
                        Divider()
                            .background(Color.omniBorder)
                    }

                    HStack(alignment: .top, spacing: 8) {
                        Text("\(row.key):")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundColor(Color.omniTextSecondary)
                            .frame(width: 112, alignment: .leading)

                        Text(row.valueText)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(Color.omniTextPrimary)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)

                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(reduceTransparency ? Color.omniCardSurface : Color.omniInputSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(strokeColor, lineWidth: strokeWidth)
            )
        }
    }

    private var actionFooterBar: some View {
        HStack(spacing: 12) {
            Button(action: onReject) {
                HStack(spacing: 6) {
                    KeyboardShortcutBadge(shortcut: "ESC")
                    Text("Cancel / Deny")
                        .font(.system(size: 12, weight: .medium))
                }
                .foregroundColor(Color.omniTextPrimary)
                .padding(.horizontal, 14)
                .frame(minHeight: 32)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(reduceTransparency ? Color.omniCardSurface : Color.omniPillBackground)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(strokeColor, lineWidth: strokeWidth)
                        .allowsHitTesting(false)
                )
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(OmniTactileButtonStyle(pressedScale: 0.96, focusCornerRadius: 8))
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("Cancel and deny \(toolName)")
            .accessibilityHint("Rejects the requested action using Escape")

            Spacer()

            Button(action: onApprove) {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.shield.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .accessibilityHidden(true)

                    Text("Authorize Action")
                        .font(.system(size: 12, weight: .semibold))

                    Text("↵")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .foregroundColor(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(reduceTransparency ? DynamicIslandPalette.opaqueSurface : DynamicIslandPalette.controlFill)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .stroke(
                                    increaseContrast ? DynamicIslandPalette.highContrastSurfaceStroke : DynamicIslandPalette.surfaceStroke,
                                    lineWidth: increaseContrast ? 1.0 : 0.75
                                )
                        )
                }
                .foregroundColor(.white)
                .padding(.horizontal, 16)
                .frame(minHeight: 32)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.omniDestructiveFill)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(
                            increaseContrast ? DynamicIslandPalette.highContrastSurfaceStroke : Color.clear,
                            lineWidth: strokeWidth
                        )
                        .allowsHitTesting(false)
                )
                .shadow(color: Color.omniDestructiveFill.opacity(0.32), radius: 6, y: 2)
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(OmniTactileButtonStyle(pressedScale: 0.96, focusCornerRadius: 8))
            .keyboardShortcut(.defaultAction)
            .accessibilityLabel("Authorize \(toolName)")
            .accessibilityHint("Approves and executes the requested action using Return")
        }
    }
}
