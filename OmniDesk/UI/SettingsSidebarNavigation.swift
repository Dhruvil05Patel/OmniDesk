//
//  SettingsSidebarNavigation.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 23/12/26.
//

import CoreGraphics
import Foundation
import SwiftUI

/// Structured preference categories presented in the native macOS Settings split sidebar.
public nonisolated enum SettingsCategory: String, CaseIterable, Identifiable, Sendable {
    case general
    case voice
    case aiProviders
    case productivity
    case automation
    case privacy

    public var id: String { rawValue }

    /// Compact sidebar row title.
    public var title: String {
        switch self {
        case .general:
            return "General"
        case .voice:
            return "Voice & Audio"
        case .aiProviders:
            return "AI & Providers"
        case .productivity:
            return "Productivity"
        case .automation:
            return "Automation"
        case .privacy:
            return "Privacy & Mail"
        }
    }

    /// Descriptive detail header title displayed above the active category pane.
    public var fullTitle: String {
        switch self {
        case .general:
            return "General & Appearance"
        case .voice:
            return "Voice, Speech & Audio"
        case .aiProviders:
            return "AI Models & Providers"
        case .productivity:
            return "Productivity & Context"
        case .automation:
            return "System, Clipboard & Files"
        case .privacy:
            return "Privacy, Mail & Safety"
        }
    }

    /// Concise subtitle summarizing sections grouped inside the category.
    public var subtitle: String {
        switch self {
        case .general:
            return "Theme scheme, notch live activities & fullscreen behavior"
        case .voice:
            return "Wake word, WhisperKit speech recognition & voice output"
        case .aiProviders:
            return "Ollama, LM Studio, cloud keys, Claude CLI & offline lock"
        case .productivity:
            return "Cursor dictation, screen context & meeting notes archive"
        case .automation:
            return "System controls, window tiling, clipboard, shelf & files"
        case .privacy:
            return "macOS TCC permissions hub, Gmail OAuth & safety gateway"
        }
    }

    /// SF Symbol representing the category in sidebar and detail chrome.
    public var symbolName: String {
        switch self {
        case .general:
            return "slider.horizontal.3"
        case .voice:
            return "waveform.and.mic"
        case .aiProviders:
            return "cpu.fill"
        case .productivity:
            return "sparkles.rectangle.stack"
        case .automation:
            return "macwindow.on.rectangle"
        case .privacy:
            return "lock.shield.fill"
        }
    }
}

/// Native macOS split sidebar rail for navigating structured `SettingsCategory` panes.
public struct SettingsSidebarRail: View {
    @Binding public var selection: SettingsCategory
    public let offlinePrivacyLocked: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    public init(
        selection: Binding<SettingsCategory>,
        offlinePrivacyLocked: Bool = false
    ) {
        self._selection = selection
        self.offlinePrivacyLocked = offlinePrivacyLocked
    }

    private var increaseContrast: Bool {
        colorSchemeContrast == .increased
    }

    private var dividerStrokeColor: Color {
        increaseContrast ? Color.omniBorderHover : Color.omniBorder
    }

    public var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                sidebarHeader

                VStack(alignment: .leading, spacing: 6) {
                    ForEach(SettingsCategory.allCases) { category in
                        sidebarItem(for: category)
                    }
                }
                .padding(.horizontal, 10)

                Spacer(minLength: 8)

                sidebarFooter
            }
            .padding(.top, 16)
            .padding(.bottom, 14)
            .frame(width: 204)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(sidebarBackdrop)

            Rectangle()
                .fill(dividerStrokeColor)
                .frame(width: increaseContrast ? 1.5 : 1.0)
                .accessibilityHidden(true)
        }
    }

    private var sidebarHeader: some View {
        HStack(spacing: 8) {
            OmniMarkView(state: .idle(wakeArmed: false), size: 16)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text("OmniDesk")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundColor(Color.omniTextPrimary)
                Text("Preferences")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(Color.omniTextMuted)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("OmniDesk Preferences")
    }

    private func sidebarItem(for category: SettingsCategory) -> some View {
        let isSelected = (selection == category)

        return Button(action: {
            guard selection != category else { return }
            withAnimation(reduceMotion ? nil : .spring(response: 0.24, dampingFraction: 0.86)) {
                selection = category
            }
        }) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(isSelected ? Color.omniAccent : Color.clear)
                    .frame(width: 3, height: 16)
                    .accessibilityHidden(true)

                Image(systemName: category.symbolName)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                    .foregroundColor(isSelected ? Color.omniAccent : Color.omniTextSecondary)
                    .frame(width: 16)
                    .accessibilityHidden(true)

                Text(category.title)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium, design: .rounded))
                    .foregroundColor(isSelected ? Color.omniTextPrimary : Color.omniTextSecondary)
                    .lineLimit(1)

                Spacer(minLength: 0)

                if isSelected && differentiateWithoutColor {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(Color.omniAccent)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 34)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(itemBackground(isSelected: isSelected))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(
                        itemBorderColor(isSelected: isSelected),
                        lineWidth: (isSelected || increaseContrast) ? 1.25 : 0.75
                    )
                    .allowsHitTesting(false)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(OmniTactileButtonStyle(pressedScale: 0.98, focusCornerRadius: 8))
        .accessibilityLabel(category.fullTitle)
        .accessibilityValue(isSelected ? "Selected" : "")
        .accessibilityHint(category.subtitle)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private var sidebarFooter: some View {
        HStack(spacing: 6) {
            Image(systemName: offlinePrivacyLocked ? "lock.shield.fill" : "macwindow")
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(offlinePrivacyLocked ? Color.omniEmerald : Color.omniTextMuted)
                .accessibilityHidden(true)

            Text(offlinePrivacyLocked ? "Offline Local Lock" : "System Preferences")
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(offlinePrivacyLocked ? Color.omniEmerald : Color.omniTextMuted)
                .lineLimit(1)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(reduceTransparency ? Color.omniCardSurface : Color.omniInputSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(dividerStrokeColor, lineWidth: increaseContrast ? 1.5 : 0.75)
        )
        .padding(.horizontal, 10)
        .accessibilityElement(children: .combine)
    }

    private var sidebarBackdrop: Color {
        if reduceTransparency {
            return Color.omniCardSurface
        }
        return Color.omniCardSurface.opacity(0.84)
    }

    private func itemBackground(isSelected: Bool) -> Color {
        if isSelected {
            return Color.omniAccent.opacity(reduceTransparency ? 0.22 : 0.14)
        }
        return reduceTransparency ? Color.omniInputSurface.opacity(0.55) : Color.clear
    }

    private func itemBorderColor(isSelected: Bool) -> Color {
        if isSelected {
            return Color.omniAccent.opacity(increaseContrast ? 0.92 : 0.50)
        }
        return increaseContrast ? Color.omniBorderHover.opacity(0.45) : Color.clear
    }
}
