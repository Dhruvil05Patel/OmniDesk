//
//  InletTabSwitcher.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 18/12/26.
//

import CoreGraphics
import Foundation
import SwiftUI

/// Unified recessed track and sliding liquid-glass tab switcher for the expanded Dynamic Island HUD.
public struct InletTabSwitcherView: View {
    public let tabs: [DynamicIslandTab]
    public let selectedTab: DynamicIslandTab
    public let markState: OmniMarkState
    public let badgeCounts: [DynamicIslandTab: Int]
    public let helpText: (DynamicIslandTab) -> String
    public let accessibilityValue: (DynamicIslandTab, Bool, Int) -> String
    public let onSelect: (DynamicIslandTab) -> Void

    @Namespace private var selectionNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    public init(
        tabs: [DynamicIslandTab],
        selectedTab: DynamicIslandTab,
        markState: OmniMarkState,
        badgeCounts: [DynamicIslandTab: Int],
        helpText: @escaping (DynamicIslandTab) -> String,
        accessibilityValue: @escaping (DynamicIslandTab, Bool, Int) -> String,
        onSelect: @escaping (DynamicIslandTab) -> Void
    ) {
        self.tabs = tabs
        self.selectedTab = selectedTab
        self.markState = markState
        self.badgeCounts = badgeCounts
        self.helpText = helpText
        self.accessibilityValue = accessibilityValue
        self.onSelect = onSelect
    }

    private var increaseContrast: Bool {
        colorSchemeContrast == .increased
    }

    private var trackFillColor: Color {
        reduceTransparency ? DynamicIslandPalette.opaqueSurface : DynamicIslandPalette.inputFill
    }

    private var trackStrokeColor: Color {
        increaseContrast ? DynamicIslandPalette.highContrastInputStroke : DynamicIslandPalette.inputStroke
    }

    private var activePillFillColor: Color {
        Color.omniAccent.opacity(reduceTransparency ? 0.36 : 0.24)
    }

    private var activePillBorderColor: Color {
        if increaseContrast || differentiateWithoutColor {
            return Color.omniAccent.opacity(0.95)
        }
        return Color.omniAccent.opacity(0.72)
    }

    public var body: some View {
        HStack(spacing: 4) {
            ForEach(tabs) { tab in
                let isSelected = (selectedTab == tab)
                let badgeCount = badgeCounts[tab] ?? 0
                let visualBadge = badgeCount > 99 ? "99+" : "\(badgeCount)"

                Button(action: {
                    onSelect(tab)
                }) {
                    HStack(spacing: 3.5) {
                        if tab == .assistant {
                            OmniMarkView(
                                state: isSelected ? markState : .idle(wakeArmed: false),
                                size: 11,
                                forceDarkSurface: true
                            )
                        } else {
                            Image(systemName: tab.iconName)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(isSelected ? Color.omniAccent : DynamicIslandPalette.textSecondary)
                                .accessibilityHidden(true)
                        }

                        Text(tab.displayName)
                            .font(.system(size: 10.5, weight: isSelected ? .bold : .semibold, design: .rounded))
                            .fixedSize(horizontal: true, vertical: false)
                            .foregroundColor(
                                isSelected
                                    ? (increaseContrast ? .white : DynamicIslandPalette.textPrimary)
                                    : DynamicIslandPalette.textSecondary
                            )

                        if badgeCount > 0 {
                            Text(visualBadge)
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .fixedSize(horizontal: true, vertical: false)
                                .foregroundColor(
                                    isSelected
                                        ? (increaseContrast ? .white : DynamicIslandPalette.textPrimary)
                                        : (increaseContrast ? DynamicIslandPalette.textSecondary : DynamicIslandPalette.textMuted)
                                )
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(
                                    isSelected
                                        ? Color.omniAccent.opacity(reduceTransparency ? 0.42 : 0.30)
                                        : DynamicIslandPalette.controlFill
                                )
                                .clipShape(Capsule())
                        }
                    }
                    .padding(.horizontal, 7.5)
                    .frame(minHeight: 26)
                    .background(
                        Color.clear
                            .matchedGeometryEffect(id: tab, in: selectionNamespace, isSource: true)
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .help(helpText(tab))
                .accessibilityLabel("\(tab.displayName) tab")
                .accessibilityValue(accessibilityValue(tab, isSelected, badgeCount))
                .accessibilityHint("Switches the Dynamic Island view to \(tab.displayName)")
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            }
        }
        .background {
            if tabs.contains(selectedTab) {
                selectedTabPill
                    .matchedGeometryEffect(id: selectedTab, in: selectionNamespace, isSource: false)
            }
        }
        .padding(4)
        .background(Capsule().fill(trackFillColor))
        .overlay(
            Capsule()
                .stroke(trackStrokeColor, lineWidth: increaseContrast ? 1.5 : 1.0)
        )
        .environment(\.colorScheme, .dark)
        .animation(
            reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.82),
            value: selectedTab
        )
    }

    private var selectedTabPill: some View {
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : (differentiateWithoutColor ? 1.25 : 1.0)
        return Capsule()
            .fill(activePillFillColor)
            .overlay(
                Capsule()
                    .inset(by: 0.5)
                    .stroke(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(increaseContrast ? 0.34 : 0.18),
                                Color.clear
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.85
                    )
            )
            .overlay(
                Capsule()
                    .inset(by: strokeWidth * 0.5)
                    .stroke(activePillBorderColor, lineWidth: strokeWidth)
            )
    }
}
