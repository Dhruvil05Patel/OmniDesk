//
//  ActionConfirmationModalView.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 30/10/26.
//

import SwiftUI

/// Modal overlay rendered when a high-risk or destructive action requires explicit human authorization.
public struct ActionConfirmationModalView: View {
    @ObservedObject var policyGate: SafetyPolicyGate
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    
    public init(policyGate: SafetyPolicyGate) {
        self.policyGate = policyGate
    }
    
    public init() {
        self.policyGate = .shared
    }
    
    private var increaseContrast: Bool {
        colorSchemeContrast == .increased
    }
    
    public var body: some View {
        let strokeColor = increaseContrast ? Color.omniBorderHover : Color.omniBorder
        let strokeWidth: CGFloat = increaseContrast ? 1.5 : 1.0
        
        if let request = policyGate.activeRequest {
            ZStack {
                // Dimmed glassmorphic backdrop blocking background interactions
                Color.black.opacity(0.55)
                    .edgesIgnoringSafeArea(.all)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        // Prevent dismissing by tapping outside to enforce explicit choice
                    }
                    .accessibilityHidden(true)
                
                // Centered Confirmation Dialog Card
                VStack(alignment: .leading, spacing: 16) {
                    // Header with warning icon and risk badge
                    HStack(alignment: .center, spacing: 12) {
                        Image(systemName: "exclamationmark.shield.fill")
                            .symbolRenderingMode(.multicolor)
                            .font(.system(size: 26))
                            .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
                            .accessibilityHidden(true)
                        
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Action Authorization Required")
                                .font(.system(size: 14, weight: .bold, design: .rounded))
                                .foregroundColor(Color.omniTextPrimary)
                            
                            Text("OmniDesk assistant is requesting permission to execute an action on your Mac.")
                                .font(.system(size: 11))
                                .foregroundColor(Color.omniTextSecondary)
                        }
                        
                        Spacer()
                        
                        Text(request.riskLevel.rawValue.uppercased())
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(riskBadgeBackground(for: request.riskLevel))
                            .foregroundColor(riskBadgeTextColor(for: request.riskLevel))
                            .clipShape(Capsule())
                            .overlay(
                                Capsule()
                                    .stroke(riskBadgeBorderColor(for: request.riskLevel), lineWidth: strokeWidth)
                            )
                            .accessibilityLabel("Risk level: \(request.riskLevel.rawValue)")
                    }
                    
                    Divider()
                        .background(Color.omniBorder)
                    
                    // Action Details Box
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Text("TOOL:")
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundColor(Color.omniTextMuted)
                            
                            Text(request.toolName)
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundColor(Color.omniTextPrimary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.omniPillBackground)
                                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                            
                            Spacer()
                            
                            Text("ID: \(request.connectorId)")
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundColor(Color.omniTextMuted)
                        }
                        
                        Text(request.descriptionText)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(Color.omniTextPrimary)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.omniInputSurface)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .stroke(strokeColor, lineWidth: strokeWidth)
                            )
                        
                        // Hands-free voice confirmation badge
                        HStack(spacing: 5) {
                            Image(systemName: "mic.fill")
                                .font(.system(size: 9))
                                .foregroundColor(Color.omniAccent)
                                .accessibilityHidden(true)
                            Text("Say \"Confirm\" or \"Cancel\" to respond hands-free")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundColor(Color.omniTextSecondary)
                        }
                        .padding(.top, 2)
                    }
                    
                    // Parameters Breakdown
                    if !request.arguments.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("PARAMETERS:")
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundColor(Color.omniTextMuted)
                            
                            VStack(spacing: 4) {
                                ForEach(Array(request.arguments.keys.sorted()), id: \.self) { key in
                                    HStack(alignment: .top, spacing: 8) {
                                        Text("\(key):")
                                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                            .foregroundColor(Color.omniTextSecondary)
                                            .frame(width: 110, alignment: .leading)
                                        
                                        Text(String(describing: request.arguments[key] ?? ""))
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundColor(Color.omniTextPrimary)
                                            .lineLimit(2)
                                        
                                        Spacer()
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                }
                            }
                            .padding(6)
                            .background(Color.omniInputSurface)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .stroke(strokeColor, lineWidth: strokeWidth)
                            )
                        }
                    }
                    
                    Divider()
                        .background(Color.omniBorder)
                    
                    // Action Buttons with standard keyboard shortcuts
                    HStack(spacing: 12) {
                        Button(action: {
                            policyGate.rejectActiveRequest()
                        }) {
                            HStack(spacing: 6) {
                                KeyboardShortcutBadge(shortcut: "ESC")
                                Text("Cancel / Deny")
                                    .font(.system(size: 12, weight: .medium))
                            }
                            .foregroundColor(Color.omniTextSecondary)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 30)
                            .background(Color.omniPillBackground)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .stroke(strokeColor, lineWidth: strokeWidth)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(OmniTactileButtonStyle(focusCornerRadius: 8))
                        .keyboardShortcut(.cancelAction)
                        .accessibilityLabel("Cancel and deny \(request.toolName)")
                        .accessibilityHint("Rejects the requested action using Escape")
                        
                        Spacer()
                        
                        Button(action: {
                            policyGate.approveActiveRequest()
                        }) {
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark.shield.fill")
                                    .font(.system(size: 11))
                                Text("Authorize Action")
                                    .font(.system(size: 12, weight: .semibold))
                                Text("↵")
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2.5)
                                    .background(Color.black.opacity(0.22))
                                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                                            .stroke(Color.white.opacity(increaseContrast ? 0.65 : 0.25), lineWidth: increaseContrast ? 1 : 0.6)
                                    )
                            }
                            .foregroundColor(.white)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 30)
                            .background(Color.omniDestructiveFill)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .stroke(increaseContrast ? Color.white.opacity(0.65) : Color.clear, lineWidth: strokeWidth)
                            )
                            .shadow(color: Color.omniDestructiveFill.opacity(0.35), radius: 6, y: 2)
                            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(OmniTactileButtonStyle(focusCornerRadius: 8))
                        .keyboardShortcut(.defaultAction)
                        .accessibilityLabel("Authorize \(request.toolName)")
                        .accessibilityHint("Approves and executes the requested action using Return")
                    }
                }
                .padding(20)
                .frame(minWidth: 420, idealWidth: 480, maxWidth: 520)
                .background(Color.omniCardSurface)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(
                            increaseContrast ? Color.omniTextSecondary.opacity(0.65) : Color.omniBorderHover,
                            lineWidth: strokeWidth
                        )
                )
                .shadow(color: Color.black.opacity(0.25), radius: 24, y: 12)
                .padding(.horizontal, 24)
                .accessibilityAddTraits(.isModal)
                .accessibilityAction(.escape) {
                    policyGate.rejectActiveRequest()
                }
            }
        }
    }
    
    private func riskBadgeBackground(for level: ActionRiskLevel) -> Color {
        switch level {
        case .destructiveOrOutbound:
            return Color.omniRed.opacity(0.12)
        case .reversibleWrite:
            return Color.omniAmber.opacity(0.12)
        case .safeReadOnly:
            return Color.omniEmerald.opacity(0.12)
        }
    }
    
    private func riskBadgeTextColor(for level: ActionRiskLevel) -> Color {
        switch level {
        case .destructiveOrOutbound:
            return Color.omniRed
        case .reversibleWrite:
            return Color.omniAmber
        case .safeReadOnly:
            return Color.omniEmerald
        }
    }
    
    private func riskBadgeBorderColor(for level: ActionRiskLevel) -> Color {
        let opacity: Double = increaseContrast ? 0.75 : 0.3
        switch level {
        case .destructiveOrOutbound:
            return Color.omniRed.opacity(opacity)
        case .reversibleWrite:
            return Color.omniAmber.opacity(opacity)
        case .safeReadOnly:
            return Color.omniEmerald.opacity(opacity)
        }
    }
}
