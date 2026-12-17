//
//  PermissionsHubSection.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 17/12/26.
//

import SwiftUI
import AppKit

/// Unified macOS TCC & capability Permissions Hub rendered inside OmniDesk Settings.
public struct PermissionsHubSection: View {
    @ObservedObject private var permissionsManager: PermissionsManager
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    public init(permissionsManager: PermissionsManager? = nil) {
        self._permissionsManager = ObservedObject(wrappedValue: permissionsManager ?? .shared)
    }

    private var increaseContrast: Bool {
        colorSchemeContrast == .increased
    }

    public var body: some View {
        let borderColor = increaseContrast ? Color.omniBorderHover : Color.omniBorder
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0
        let readyCount = permissionsManager.grantedCount
        let totalCount = permissionsManager.totalCount
        let allReady = (readyCount == totalCount)

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Color.omniAccent)
                    .accessibilityHidden(true)

                Text("PERMISSIONS & CAPABILITIES HUB")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(Color.omniTextSecondary)
                    .tracking(0.6)

                Spacer()

                HStack(spacing: 4) {
                    Circle()
                        .fill(allReady ? Color.omniEmerald : Color.omniAmber)
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)

                    Text("\(readyCount)/\(totalCount) Ready")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundColor(allReady ? Color.omniEmerald : Color.omniAmber)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.omniPillBackground)
                .clipShape(Capsule())
                .overlay(
                    Capsule()
                        .stroke(borderColor, lineWidth: strokeWidth)
                )
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Permissions status: \(readyCount) of \(totalCount) capabilities ready")

                Button(action: {
                    permissionsManager.refreshAll()
                    MainViewModel.shared.refreshContextPermissions()
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 9.5, weight: .semibold))
                            .accessibilityHidden(true)
                        Text("Refresh")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundColor(Color.omniTextSecondary)
                    .padding(.horizontal, 9)
                    .frame(minHeight: 26)
                    .background(Color.omniPillBackground)
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .stroke(borderColor, lineWidth: strokeWidth)
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(OmniTactileButtonStyle())
                .help("Re-check all macOS privacy permissions without prompting")
                .accessibilityLabel("Refresh permissions status")
            }

            Text("Review macOS TCC privacy grants, link your Obsidian vault, and jump directly to Privacy & Security settings.")
                .font(.system(size: 10.5))
                .foregroundColor(Color.omniTextMuted)

            VStack(spacing: 6) {
                ForEach(permissionsManager.items) { snapshot in
                    permissionRow(snapshot, borderColor: borderColor, strokeWidth: strokeWidth)
                }
            }
        }
        .minimalCard(padding: 14, cornerRadius: 10)
        .onAppear {
            permissionsManager.refreshAll()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            permissionsManager.refreshAll()
        }
    }

    private func permissionRow(
        _ snapshot: PermissionItemSnapshot,
        borderColor: Color,
        strokeWidth: CGFloat
    ) -> some View {
        let domain = snapshot.domain
        let accent = statusColor(for: snapshot.state)
        let isBusy = (permissionsManager.isRequestingDomain == domain)

        return HStack(alignment: .center, spacing: 10) {
            Image(systemName: domain.symbolName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(snapshot.state.isReady ? Color.omniAccent : Color.omniTextSecondary)
                .frame(width: 24, height: 24)
                .background(Color.omniPillBackground)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(domain.displayName)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(Color.omniTextPrimary)
                        .lineLimit(1)

                    if domain.isCoreCapability {
                        Text("Core")
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .foregroundColor(Color.omniAccent)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Color.omniAccent.opacity(0.12))
                            .clipShape(Capsule())
                    }
                }

                Text(snapshot.detailNote ?? domain.subtitle)
                    .font(.system(size: 10))
                    .foregroundColor(Color.omniTextMuted)
                    .lineLimit(2)
            }

            Spacer(minLength: 6)

            HStack(spacing: 4) {
                Image(systemName: snapshot.state.symbolName)
                    .font(.system(size: 9, weight: .semibold))
                    .accessibilityHidden(true)
                Text(snapshot.state.displayBadge)
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .lineLimit(1)
            }
            .foregroundColor(accent)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(accent.opacity(0.11))
            .clipShape(Capsule())
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(domain.displayName): \(snapshot.state.displayBadge)")

            actionButton(for: snapshot, isBusy: isBusy, borderColor: borderColor, strokeWidth: strokeWidth)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.omniInputSurface)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(borderColor, lineWidth: strokeWidth)
        )
    }

    @ViewBuilder
    private func actionButton(
        for snapshot: PermissionItemSnapshot,
        isBusy: Bool,
        borderColor: Color,
        strokeWidth: CGFloat
    ) -> some View {
        let domain = snapshot.domain
        let labelTitle: String = {
            if domain == .obsidianVault {
                return snapshot.state.isReady ? "Relink Vault" : "Link Vault"
            }
            if snapshot.state == .notDetermined && domain.supportsDirectSystemPrompt {
                return "Allow"
            }
            if snapshot.state.isReady {
                return "Settings"
            }
            return "Open Settings"
        }()

        Button(action: {
            if snapshot.state == .denied || snapshot.state == .needsSystemSettings || snapshot.state == .restricted || (snapshot.state.isReady && domain != .obsidianVault) {
                permissionsManager.openSystemSettings(for: domain)
            } else if domain == .finderFolders {
                permissionsManager.openSystemSettings(for: domain)
            } else {
                Task {
                    await permissionsManager.requestPermission(for: domain)
                }
            }
        }) {
            HStack(spacing: 4) {
                if isBusy {
                    ProgressView()
                        .controlSize(.mini)
                }
                Text(labelTitle)
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundColor(snapshot.state.isReady ? Color.omniTextSecondary : Color.omniAccent)
            .padding(.horizontal, 9)
            .frame(minHeight: 26)
            .background(snapshot.state.isReady ? Color.omniPillBackground : Color.omniAccent.opacity(0.12))
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(snapshot.state.isReady ? borderColor : Color.omniAccent.opacity(0.55), lineWidth: strokeWidth)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(OmniTactileButtonStyle())
        .disabled(isBusy)
        .help("\(labelTitle) for \(domain.displayName)")
        .accessibilityLabel("\(labelTitle) \(domain.displayName)")
    }

    private func statusColor(for state: PermissionAuthorizationState) -> Color {
        switch state {
        case .granted:
            return Color.omniEmerald
        case .denied, .restricted:
            return Color.omniRed
        case .notDetermined, .needsSystemSettings:
            return Color.omniAmber
        case .notConfigured:
            return Color.omniTextSecondary
        }
    }
}
