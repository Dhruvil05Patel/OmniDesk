//
//  GmailSettingsSection.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 17/12/26.
//

import SwiftUI

/// Gmail OAuth 2.0 PKCE + macOS Keychain account configuration section inside Settings.
public struct GmailSettingsSection: View {
    @ObservedObject private var coordinator: GmailAccountCoordinator
    @ObservedObject private var providerManager: AIProviderManager
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    @State private var clientSecretDraft: String = ""

    public init(
        coordinator: GmailAccountCoordinator? = nil,
        providerManager: AIProviderManager? = nil
    ) {
        self._coordinator = ObservedObject(wrappedValue: coordinator ?? .shared)
        self._providerManager = ObservedObject(wrappedValue: providerManager ?? .shared)
    }

    private var increaseContrast: Bool {
        colorSchemeContrast == .increased
    }

    private var isOfflineLocked: Bool {
        providerManager.config.offlineLocalOnlyMode
    }

    public var body: some View {
        let borderColor = increaseContrast ? Color.omniBorderHover : Color.omniBorder
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0
        let hasClientID = !coordinator.clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "envelope.badge.shield.half.filled")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Color.omniAccent)
                    .accessibilityHidden(true)

                Text("GMAIL (OAUTH 2.0 PKCE)")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(Color.omniTextSecondary)
                    .tracking(0.6)

                Spacer()

                statusBadge(borderColor: borderColor, strokeWidth: strokeWidth)
            }

            Text("Connect Gmail via Google OAuth 2.0 PKCE (tokens and optional Desktop secret reside encrypted in macOS Keychain). Outbound sends always confirm at SafetyPolicyGate.")
                .font(.system(size: 10.5))
                .foregroundColor(Color.omniTextMuted)

            if isOfflineLocked {
                HStack(spacing: 6) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(Color.omniAmber)
                        .accessibilityHidden(true)
                    Text("Offline Local-Only privacy mode is enabled: Gmail network calls are blocked.")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(Color.omniAmber)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.omniAmber.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            HStack(spacing: 8) {
                Text("Client Type")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Color.omniTextSecondary)
                Spacer()
                Picker("", selection: $coordinator.clientMode) {
                    ForEach(GmailOAuthClientMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(SegmentedPickerStyle())
                .frame(width: 260)
                .accessibilityLabel("Google OAuth Client Type")
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(coordinator.clientMode == .iosReversed ? "Google iOS OAuth Client ID (Secretless PKCE)" : "Google Desktop OAuth Client ID")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Color.omniTextSecondary)

                TextField("1234567890-xxxx.apps.googleusercontent.com", text: $coordinator.clientID)
                    .textFieldStyle(PlainTextFieldStyle())
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(Color.omniTextPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.omniInputSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(borderColor, lineWidth: strokeWidth)
                    )
                    .accessibilityLabel("Google OAuth Client ID")

                if coordinator.clientMode == .iosReversed {
                    let previewRedirect = GmailOAuthConfiguration.deriveIOSRedirectURI(from: coordinator.clientID)
                        ?? "com.googleusercontent.apps.<client_id_prefix>:/oauth2redirect"
                    Text("Derived Redirect URI: \(previewRedirect) (no client secret needed)")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundColor(Color.omniTextMuted)
                } else {
                    Text("Loopback Redirect: http://127.0.0.1:<ephemeral-port>/oauth2redirect")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundColor(Color.omniTextMuted)
                }
            }

            if coordinator.clientMode == .desktopLoopback {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Desktop Client Secret (Stored in Keychain)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Color.omniTextSecondary)

                    HStack(spacing: 6) {
                        SecureField(
                            coordinator.hasStoredClientSecret ? "•••••••• (Saved in Keychain — enter to replace)" : "GOCSPX-...",
                            text: $clientSecretDraft
                        )
                        .textFieldStyle(PlainTextFieldStyle())
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(Color.omniTextPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(Color.omniInputSurface)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(borderColor, lineWidth: strokeWidth)
                        )
                        .accessibilityLabel("Google Desktop OAuth Client Secret")

                        Button(action: {
                            coordinator.saveClientSecret(clientSecretDraft)
                            clientSecretDraft = ""
                        }) {
                            Text("Save")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(Color.omniAccent)
                                .padding(.horizontal, 10)
                                .frame(minHeight: 26)
                                .background(Color.omniAccent.opacity(0.12))
                                .clipShape(Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(OmniTactileButtonStyle())
                        .disabled(clientSecretDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityLabel("Save Desktop client secret to Keychain")

                        if coordinator.hasStoredClientSecret {
                            Button(action: {
                                clientSecretDraft = ""
                                coordinator.saveClientSecret("")
                            }) {
                                Text("Clear")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundColor(Color.omniRed)
                                    .padding(.horizontal, 9)
                                    .frame(minHeight: 26)
                                    .background(Color.omniRed.opacity(0.10))
                                    .clipShape(Capsule())
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(OmniTactileButtonStyle())
                            .accessibilityLabel("Clear stored Desktop client secret")
                        }
                    }
                }
            }

            HStack(spacing: 8) {
                if coordinator.isConnected {
                    Button(action: { coordinator.disconnect() }) {
                        HStack(spacing: 5) {
                            Image(systemName: "link.badge.minus")
                                .font(.system(size: 10, weight: .semibold))
                                .accessibilityHidden(true)
                            Text("Disconnect Gmail")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 11)
                        .frame(minHeight: 28)
                        .background(Color.omniDestructiveFill)
                        .clipShape(Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(OmniTactileButtonStyle())
                    .accessibilityLabel("Disconnect Gmail")
                    .accessibilityHint("Removes stored Gmail OAuth tokens from Keychain")
                } else {
                    Button(action: {
                        Task { await coordinator.connect() }
                    }) {
                        HStack(spacing: 5) {
                            if coordinator.isAuthenticating {
                                ProgressView()
                                    .controlSize(.mini)
                            } else {
                                Image(systemName: "person.badge.key.fill")
                                    .font(.system(size: 10, weight: .semibold))
                                    .accessibilityHidden(true)
                            }
                            Text(coordinator.isAuthenticating ? "Authorizing…" : "Connect Gmail with Google")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundColor(Color.omniAccent)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 28)
                        .background(Color.omniAccent.opacity(0.14))
                        .clipShape(Capsule())
                        .overlay(
                            Capsule()
                                .stroke(Color.omniAccent.opacity(increaseContrast ? 0.90 : 0.60), lineWidth: strokeWidth)
                        )
                        .contentShape(Capsule())
                    }
                    .buttonStyle(OmniTactileButtonStyle())
                    .disabled(!hasClientID || isOfflineLocked || coordinator.isAuthenticating)
                    .accessibilityLabel("Connect Gmail with Google")
                }

                Spacer()
            }

            if let status = coordinator.statusMessage, !status.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: coordinator.statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(coordinator.statusIsError ? Color.omniRed : Color.omniEmerald)
                        .accessibilityHidden(true)

                    Text(status)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(coordinator.statusIsError ? Color.omniRed : Color.omniTextSecondary)
                        .lineLimit(2)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .minimalCard(padding: 14, cornerRadius: 10)
        .onAppear {
            coordinator.refreshConnectionState()
        }
    }

    private func statusBadge(borderColor: Color, strokeWidth: CGFloat) -> some View {
        let color: Color = {
            if isOfflineLocked { return Color.omniAmber }
            return coordinator.isConnected ? Color.omniEmerald : Color.omniTextMuted
        }()
        let text: String = {
            if isOfflineLocked { return "Offline Locked" }
            if coordinator.isConnected {
                return coordinator.connectedEmail ?? "Connected"
            }
            return "Disconnected"
        }()

        return HStack(spacing: 4) {
            Image(systemName: isOfflineLocked ? "lock.fill" : (coordinator.isConnected ? "checkmark.circle.fill" : "circle"))
                .font(.system(size: 8.5, weight: .bold))
                .foregroundColor(color)
                .accessibilityHidden(true)
            Text(text)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundColor(color)
                .lineLimit(1)
                .truncationMode(.middle)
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
        .accessibilityLabel("Gmail connection status: \(text)")
    }
}
