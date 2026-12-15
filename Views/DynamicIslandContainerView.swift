//
//  DynamicIslandContainerView.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 31/10/26.
//

import SwiftUI
import Combine
import AppKit

private struct IslandHeightPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 176
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct ReplyContentHeightPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Custom continuous Bezier Dynamic Island silhouette with top concave bezel ears and deep rounded bottom corners.
struct DynamicIslandNotchShape: Shape, InsettableShape {
    var topCurveRadius: CGFloat
    var bottomCornerRadius: CGFloat
    var insetAmount: CGFloat = 0
    
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topCurveRadius, bottomCornerRadius) }
        set {
            topCurveRadius = newValue.first
            bottomCornerRadius = newValue.second
        }
    }
    
    func inset(by amount: CGFloat) -> some InsettableShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }
    
    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: insetAmount, dy: insetAmount)
        guard r.width > 4, r.height > 4 else { return Path() }
        
        let topR = min(topCurveRadius, min(r.height * 0.35, r.width * 0.22))
        let botR = min(bottomCornerRadius, min(max(4, r.height - topR), r.width * 0.35))
        
        var path = Path()
        // Outer top-left flare starting flush at top bezel
        path.move(to: CGPoint(x: r.minX, y: r.minY))
        // Concave flare curving inward into the left edge
        path.addQuadCurve(
            to: CGPoint(x: r.minX + topR, y: r.minY + topR),
            control: CGPoint(x: r.minX + topR, y: r.minY)
        )
        // Left vertical edge down to bottom-left curve
        path.addLine(to: CGPoint(x: r.minX + topR, y: r.maxY - botR))
        // Generous rounded bottom-left Dynamic Island curve
        path.addQuadCurve(
            to: CGPoint(x: r.minX + topR + botR, y: r.maxY),
            control: CGPoint(x: r.minX + topR, y: r.maxY)
        )
        // Flat bottom edge
        path.addLine(to: CGPoint(x: r.maxX - topR - botR, y: r.maxY))
        // Generous rounded bottom-right Dynamic Island curve
        path.addQuadCurve(
            to: CGPoint(x: r.maxX - topR, y: r.maxY - botR),
            control: CGPoint(x: r.maxX - topR, y: r.maxY)
        )
        // Right vertical edge up to top-right flare
        path.addLine(to: CGPoint(x: r.maxX - topR, y: r.minY + topR))
        // Concave flare outward into top-right bezel
        path.addQuadCurve(
            to: CGPoint(x: r.maxX, y: r.minY),
            control: CGPoint(x: r.maxX - topR, y: r.minY)
        )
        path.closeSubpath()
        return path
    }
}

/// Primary resident SwiftUI container rendering the Dynamic Island panel anchored to the notch.
public struct DynamicIslandContainerView: View {
    @ObservedObject var controller: DynamicIslandPanelController
    @ObservedObject var policyGate: SafetyPolicyGate = .shared
    @ObservedObject var activationEngine: VoiceActivationEngine = .shared
    @ObservedObject private var viewModel: MainViewModel = .shared
    @ObservedObject private var voiceService: VoiceService = .shared
    
    @State private var textInput: String = ""
    @State private var isEditingArguments: Bool = false
    @State private var editedArgumentsText: String = ""
    @State private var isHovered: Bool = false
    @State private var measuredReplyHeight: CGFloat = 0
    @FocusState private var isCommandFieldFocused: Bool
    
    public init(controller: DynamicIslandPanelController) {
        self.controller = controller
    }
    
    public var body: some View {
        ZStack(alignment: .top) {
            if controller.isExpanded {
                expandedView
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .scale(scale: 0.96, anchor: .top)),
                        removal: .opacity.combined(with: .scale(scale: 0.96, anchor: .top))
                    ))
            } else {
                collapsedPillView
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .preferredColorScheme(.dark)
        .animation(.spring(response: 0.26, dampingFraction: 0.84), value: controller.isExpanded)
        .animation(.easeInOut(duration: 0.2), value: policyGate.activeRequest?.id)
        .onPreferenceChange(IslandHeightPreferenceKey.self) { newHeight in
            DispatchQueue.main.async {
                controller.updateExpandedHeight(newHeight)
            }
        }
        .onChange(of: controller.isExpanded) { _, expanded in
            if expanded && controller.expansionReason == .pinned && policyGate.activeRequest == nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                    isCommandFieldFocused = true
                }
            } else if !expanded {
                isCommandFieldFocused = false
            }
        }
        .onChange(of: controller.expansionReason) { _, reason in
            if controller.isExpanded && reason == .pinned && policyGate.activeRequest == nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    isCommandFieldFocused = true
                }
            }
        }
        .onChange(of: isCommandFieldFocused) { _, focused in
            let hasDraft = !textInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            controller.setCommandInputActive(focused || hasDraft)
        }
        .onChange(of: textInput) { _, newValue in
            let hasDraft = !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            controller.setCommandInputActive(isCommandFieldFocused || hasDraft)
        }
        .onChange(of: viewModel.latestAssistantReply) { _, newValue in
            if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                measuredReplyHeight = 0
            }
        }
        .onAppear {
            setupVoiceBinding()
        }
    }
    
    private var isVoiceRecording: Bool {
        voiceService.state == .recording || activationEngine.state == .recording
    }
    
    private var liveAudioLevel: Float {
        max(voiceService.audioLevel, activationEngine.audioLevel)
    }
    
    // MARK: - Collapsed Notch Pill View
    
    private var collapsedPillView: some View {
        let notchShape = DynamicIslandNotchShape(topCurveRadius: controller.hasNotch ? 2 : 4, bottomCornerRadius: controller.hasNotch ? 8 : 11)
        let strokeOpacity: Double = {
            if isHovered { return 0.28 }
            return controller.hasNotch ? 0.0 : 0.14
        }()
        return ZStack {
            if controller.hasNotch {
                // Hidden stealth cutout matching physical notch bounds until hovered or active
                notchShape
                    .fill(Color.black)
                    .overlay(
                        notchShape
                            .inset(by: 0.5)
                            .stroke(Color.white.opacity(strokeOpacity), lineWidth: 1)
                    )
            } else {
                HStack(spacing: 4) {
                    collapsedStatusGlyph
                    
                    Text(collapsedCompactText)
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundColor(DynamicIslandPalette.textPrimary)
                        .lineLimit(1)
                    
                    Spacer(minLength: 4)
                    
                    Image(systemName: "chevron.down")
                        .font(.system(size: 7.5, weight: .bold))
                        .foregroundColor(DynamicIslandPalette.textSecondary)
                }
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    notchShape
                        .fill(Color.black)
                        .overlay(
                            notchShape
                                .inset(by: 0.5)
                                .stroke(Color.white.opacity(strokeOpacity), lineWidth: 1)
                        )
                        .shadow(color: Color.black.opacity(0.4), radius: 2, y: 1)
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(notchShape)
        .onTapGesture {
            controller.setExpanded(true, reason: .pinned)
        }
        .onHover { hovering in
            isHovered = hovering
        }
    }
    
    private var isCursorDictating: Bool {
        if case .cursorDictation = viewModel.captureMode {
            return true
        }
        return false
    }
    
    private var cursorDictationTargetAppName: String? {
        if case .cursorDictation(_, let targetApp) = viewModel.captureMode {
            let trimmed = targetApp?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let trimmed, !trimmed.isEmpty {
                return trimmed
            }
        }
        return nil
    }
    
    private var collapsedCompactText: String {
        if activationEngine.isMuted {
            return "Muted"
        } else if case .error = activationEngine.state {
            return "Mic Error"
        } else if isCursorDictating {
            return "Dictating..."
        } else if activationEngine.state == .awake {
            return "Yes Boss"
        } else if isVoiceRecording {
            return "Listening..."
        } else if policyGate.activeRequest != nil {
            return "Approval"
        } else if viewModel.status != .idle || activationEngine.state == .processing {
            return "Thinking..."
        } else if activationEngine.isWakeWordEnabled {
            let kw = activationEngine.wakeDetector.config.activeKeyword
            return kw == "HEY NEXUS" ? "Hey Nexus" : (kw == "NEXUS" ? "Nexus" : "Dhuli")
        } else {
            return "OmniDesk"
        }
    }
    
    @ViewBuilder
    private var collapsedStatusGlyph: some View {
        if activationEngine.isMuted {
            Image(systemName: "mic.slash.fill")
                .foregroundColor(Color.omniRed)
                .font(.system(size: 8.5, weight: .bold))
        } else if case .error = activationEngine.state {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(Color.omniAmber)
                .font(.system(size: 8.5, weight: .bold))
        } else if activationEngine.state == .awake {
            Image(systemName: "sparkles")
                .foregroundColor(Color.omniAccent)
                .font(.system(size: 8.5, weight: .bold))
        } else if isVoiceRecording {
            HStack(spacing: 1.5) {
                ForEach(0..<3) { index in
                    RoundedRectangle(cornerRadius: 1)
                        .fill(Color.omniAccent)
                        .frame(width: 2, height: max(4, CGFloat(liveAudioLevel * 16) + CGFloat(index * 2)))
                }
            }
            .frame(height: 12)
        } else if isCursorDictating {
            Image(systemName: "text.cursor")
                .foregroundColor(Color.omniAccent)
                .font(.system(size: 8.5, weight: .bold))
        } else if policyGate.activeRequest != nil {
            Image(systemName: "exclamationmark.shield.fill")
                .symbolRenderingMode(.multicolor)
                .font(.system(size: 8.5, weight: .bold))
        } else if activationEngine.isWakeWordEnabled {
            Circle()
                .fill(Color.omniAccent)
                .frame(width: 5.5, height: 5.5)
                .shadow(color: Color.omniAccent.opacity(0.8), radius: 3)
        } else {
            Circle()
                .fill(viewModel.status == .idle ? Color.omniEmerald : Color.omniAmber)
                .frame(width: 5.5, height: 5.5)
                .shadow(color: (viewModel.status == .idle ? Color.omniEmerald : Color.omniAmber).opacity(0.6), radius: 2.5)
        }
    }
    
    // MARK: - Expanded Island View
    
    private var expandedView: some View {
        let expandedShape = DynamicIslandNotchShape(topCurveRadius: 10, bottomCornerRadius: 24)
        return VStack(spacing: 12) {
            // Header Bar (splits cleanly around physical notch when present)
            headerBar
            
            // Content Card: Switches based on Active Gate Request vs Normal Assistant State
            if let request = policyGate.activeRequest {
                approvalCard(request)
            } else {
                standardAssistantBody
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, controller.hasNotch ? 8 : 12)
        .padding(.bottom, 16)
        .frame(width: controller.expandedContentWidth)
        .background(
            ZStack(alignment: .top) {
                VisualEffectBlur(material: .hudWindow, blendingMode: .behindWindow)
                LinearGradient(
                    colors: [Color.black.opacity(0.98), DynamicIslandPalette.surface],
                    startPoint: .top,
                    endPoint: .bottom
                )
            }
            .clipShape(expandedShape)
            .overlay(
                expandedShape
                    .inset(by: 0.5)
                    .stroke(DynamicIslandPalette.surfaceStroke, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.50), radius: 12, y: 5)
        )
        .padding(.bottom, 14)
        .background(
            GeometryReader { proxy in
                Color.clear.preference(key: IslandHeightPreferenceKey.self, value: proxy.size.height + 2)
            }
        )
    }
    
    private var headerBar: some View {
        HStack {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .symbolRenderingMode(.hierarchical)
                    .foregroundColor(Color.omniAccent)
                    .font(.system(size: 13, weight: .bold))
                
                Text(controller.hasNotch ? "OmniDesk" : "OmniDesk Assistant")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundColor(DynamicIslandPalette.textPrimary)
                    .lineLimit(1)
            }
            
            if controller.hasNotch {
                Spacer()
                    .frame(minWidth: max(120, controller.activeNotchRect.width + 6))
            } else {
                Spacer()
            }
            
            HStack(spacing: 5) {
                // Microphone mute toggle button
                Button(action: {
                    controller.pinExpansion()
                    activationEngine.toggleMute()
                }) {
                    Image(systemName: activationEngine.isMuted ? "mic.slash.fill" : "mic.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(activationEngine.isMuted ? Color.omniRed : DynamicIslandPalette.textSecondary)
                        .frame(width: 26, height: 26)
                        .background(DynamicIslandPalette.controlFill)
                        .clipShape(Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(PlainButtonStyle())
                .help("Toggle microphone listening (⌥⇧M)")
                
                // Dashboard & Tasks button
                Button(action: openDashboard) {
                    Image(systemName: "checklist")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(DynamicIslandPalette.textSecondary)
                        .frame(width: 26, height: 26)
                        .background(DynamicIslandPalette.controlFill)
                        .clipShape(Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(PlainButtonStyle())
                .help("Open Dashboard & Tasks (⌘D)")
                
                // Settings button
                Button(action: openSettings) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(DynamicIslandPalette.textSecondary)
                        .frame(width: 26, height: 26)
                        .background(DynamicIslandPalette.controlFill)
                        .clipShape(Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(PlainButtonStyle())
                .help("Settings & Customization")
                
                // Collapse button
                Button(action: { controller.setExpanded(false, reason: .collapsed) }) {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundColor(DynamicIslandPalette.textSecondary)
                        .frame(width: 26, height: 26)
                        .background(DynamicIslandPalette.controlFill)
                        .clipShape(Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(PlainButtonStyle())
                .keyboardShortcut(.escape, modifiers: [])
                .help("Collapse Island (Esc)")
            }
        }
        .frame(minHeight: controller.hasNotch ? max(28, controller.activeNotchRect.height - 8) : 28)
    }
    
    // MARK: - Approval Card View
    
    private func approvalCard(_ request: PendingConfirmationRequest) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            // Header with Risk & Timeout Countdown
            HStack {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.shield.fill")
                        .symbolRenderingMode(.multicolor)
                        .font(.system(size: 15))
                    
                    Text("Action Approval Required")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundColor(DynamicIslandPalette.textPrimary)
                }
                
                Spacer()
                
                // Timeout Badge
                HStack(spacing: 4) {
                    Image(systemName: "timer")
                        .font(.system(size: 9))
                    Text("\(request.timeoutRemaining)s")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                }
                .foregroundColor(request.timeoutRemaining <= 10 ? Color.omniRed : Color.omniAmber)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(DynamicIslandPalette.controlFill)
                .clipShape(Capsule())
                
                Text(request.riskLevel.rawValue.uppercased())
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Color.omniRed.opacity(0.24))
                    .foregroundColor(Color.omniRed)
                    .clipShape(Capsule())
            }
            
            // Description & Tool
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Tool: \(request.toolName)")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundColor(DynamicIslandPalette.textSecondary)
                    Spacer()
                    Text("ID: \(request.connectorId)")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundColor(DynamicIslandPalette.textMuted)
                }
                
                Text(request.descriptionText)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(DynamicIslandPalette.textPrimary)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DynamicIslandPalette.inputFill)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            
            // Parameter Editor Toggle / View
            if isEditingArguments {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Edit Arguments (JSON):")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundColor(DynamicIslandPalette.textMuted)
                    
                    TextEditor(text: $editedArgumentsText)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(DynamicIslandPalette.textPrimary)
                        .frame(height: 55)
                        .padding(4)
                        .background(Color.black.opacity(0.55))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
            }
            
            // Action Buttons
            HStack(spacing: 8) {
                // Deny Button
                Button(action: { policyGate.rejectActiveRequest(timedOut: false) }) {
                    Text("Deny (⎋)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(DynamicIslandPalette.textPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(DynamicIslandPalette.controlFill)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .contentShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(PlainButtonStyle())
                .keyboardShortcut(.escape, modifiers: [])
                
                // Edit Button
                Button(action: toggleEditMode) {
                    Text(isEditingArguments ? "Done" : "Edit (E)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Color.omniAccent)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(Color.omniAccent.opacity(0.20))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .contentShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(PlainButtonStyle())
                .keyboardShortcut("e", modifiers: [])
                
                // Allow for Session (if reversible)
                if request.allowsSessionWhitelist {
                    Button(action: { policyGate.allowForSession() }) {
                        Text("Session")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(DynamicIslandPalette.textSecondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 7)
                            .background(DynamicIslandPalette.controlFill)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .contentShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(PlainButtonStyle())
                }
                
                // Approve Button
                Button(action: commitApproval) {
                    Text("Approve (⏎)")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(Color.black)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(Color.omniEmerald)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .contentShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(PlainButtonStyle())
                .keyboardShortcut(.return, modifiers: [])
            }
            
            // Hands-Free Speech Cue
            HStack(spacing: 4) {
                Image(systemName: "mic.fill")
                    .font(.system(size: 8))
                    .foregroundColor(Color.omniAccent)
                Text("Say \"Confirm\" or \"Cancel\" to respond hands-free")
                    .font(.system(size: 9))
                    .foregroundColor(DynamicIslandPalette.textMuted)
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.top, 2)
        }
    }
    
    private func toggleEditMode() {
        if !isEditingArguments, let req = policyGate.activeRequest {
            if let data = try? JSONSerialization.data(withJSONObject: req.arguments, options: [.prettyPrinted]),
               let str = String(data: data, encoding: .utf8) {
                editedArgumentsText = str
            }
            isEditingArguments = true
        } else {
            isEditingArguments = false
        }
    }
    
    private func commitApproval() {
        if isEditingArguments,
           let data = editedArgumentsText.data(using: .utf8),
           let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            policyGate.resolveActiveRequestWithEdit(newArguments: json)
            isEditingArguments = false
        } else {
            policyGate.approveActiveRequest()
        }
    }
    
    // MARK: - Standard Assistant Body
    
    private var standardAssistantBody: some View {
        VStack(spacing: 10) {
            // Live Voice Visualizer Bar
            HStack(spacing: 8) {
                Button(action: toggleVoiceRecording) {
                    HStack(spacing: 6) {
                        Image(systemName: isVoiceRecording ? "stop.circle.fill" : "mic.fill")
                            .foregroundColor(isVoiceRecording ? Color.omniRed : Color.omniAccent)
                            .font(.system(size: 14))
                        
                        Text(isVoiceRecording ? "Stop Speaking" : "Click to Speak")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(DynamicIslandPalette.textPrimary)
                        
                        if isVoiceRecording {
                            HStack(spacing: 2) {
                                ForEach(0..<4) { idx in
                                    RoundedRectangle(cornerRadius: 1)
                                        .fill(Color.omniRed)
                                        .frame(width: 2, height: max(4, CGFloat(liveAudioLevel * 16) + CGFloat(idx * 2)))
                                }
                            }
                            .frame(height: 14)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(isVoiceRecording ? Color.omniRed.opacity(0.18) : DynamicIslandPalette.controlFill)
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .stroke(isVoiceRecording ? Color.omniRed.opacity(0.55) : DynamicIslandPalette.inputStroke, lineWidth: 1)
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(PlainButtonStyle())
                
                Spacer()
                
                // Status indicator
                if !statusMessage.isEmpty {
                    HStack(spacing: 5) {
                        if viewModel.status == .processing {
                            ProgressView()
                                .controlSize(.mini)
                                .scaleEffect(0.75)
                        } else if isCursorDictating {
                            Circle()
                                .fill(Color.omniAccent)
                                .frame(width: 5.5, height: 5.5)
                        }
                        Text(statusMessage)
                            .font(.system(size: 10, weight: isCursorDictating ? .semibold : .medium))
                            .foregroundColor(isCursorDictating ? Color.omniAccent : DynamicIslandPalette.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .padding(.horizontal, isCursorDictating ? 8 : 0)
                    .padding(.vertical, isCursorDictating ? 3 : 0)
                    .background(isCursorDictating ? Color.omniAccent.opacity(0.14) : Color.clear)
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .stroke(isCursorDictating ? Color.omniAccent.opacity(0.45) : Color.clear, lineWidth: 1)
                    )
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(statusMessage)
                }
            }
            
            // Context & One-Shot OCR Controls
            contextControlsBar
            
            // Text Command Input Field
            HStack(spacing: 8) {
                ZStack(alignment: .leading) {
                    if textInput.isEmpty {
                        Text("Ask OmniDesk or type a command...")
                            .font(.system(size: 12))
                            .foregroundColor(DynamicIslandPalette.textMuted)
                            .allowsHitTesting(false)
                    }
                    TextField("", text: $textInput)
                        .textFieldStyle(PlainTextFieldStyle())
                        .font(.system(size: 12))
                        .foregroundColor(DynamicIslandPalette.textPrimary)
                        .focused($isCommandFieldFocused)
                        .accessibilityLabel("Ask OmniDesk or type a command")
                        .onSubmit {
                            submitTextCommand()
                        }
                }
                
                Button(action: submitTextCommand) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 18))
                        .foregroundColor(textInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? DynamicIslandPalette.textMuted : Color.omniAccent)
                        .contentShape(Circle())
                }
                .buttonStyle(PlainButtonStyle())
                .disabled(textInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .help("Send command (Return)")
                .accessibilityLabel("Send command")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(DynamicIslandPalette.inputFill)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(isCommandFieldFocused ? Color.omniAccent.opacity(0.65) : DynamicIslandPalette.inputStroke, lineWidth: 1)
            )
            
            // Active Error or Permission Banner
            if let errorMsg = activeDiagnosticMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                        .foregroundColor(Color.omniAmber)
                    
                    Text(errorMsg)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(DynamicIslandPalette.textSecondary)
                        .lineLimit(2)
                    
                    Spacer()
                    
                    if errorMsg.localizedCaseInsensitiveContains("permission") || errorMsg.localizedCaseInsensitiveContains("Settings") {
                        Button(action: openPrivacySettings) {
                            Text("Privacy")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundColor(DynamicIslandPalette.textPrimary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.omniAccent.opacity(0.35))
                                .clipShape(Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(PlainButtonStyle())
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.omniAmber.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(Color.omniAmber.opacity(0.35), lineWidth: 1)
                )
            }
            
            // Active Voice Transcript Preview
            if !voiceService.recognizedText.isEmpty {
                Text("\"\(voiceService.recognizedText)\"")
                    .font(.system(size: 10.5, design: .rounded))
                    .foregroundColor(DynamicIslandPalette.textSecondary)
                    .italic()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(7)
                    .background(DynamicIslandPalette.inputFill)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            
            // Compact Tool Execution Trace Strip
            if !viewModel.latestToolTrace.isEmpty {
                AgentToolTraceStrip(steps: viewModel.latestToolTrace, style: .dynamicIsland)
            }
            
            // Assistant Reply Card
            if !viewModel.latestAssistantReply.isEmpty || viewModel.hasActiveConversation {
                assistantReplyCard
            }
        }
    }
    
    private var maxReplyScrollHeight: CGFloat {
        min(135, max(64, controller.maxExpandedContentHeight - 320))
    }
    
    private var contextChipLabel: String {
        guard viewModel.includeScreenContextByDefault else {
            return "Context: Off"
        }
        return viewModel.activeExternalAppName.isEmpty
            ? "Context: Ready"
            : "Context: \(viewModel.activeExternalAppName)"
    }
    
    private var contextChipAccessibilityValue: String {
        guard viewModel.includeScreenContextByDefault else {
            return "Off"
        }
        return viewModel.activeExternalAppName.isEmpty
            ? "On, waiting for external application"
            : "On, \(viewModel.activeExternalAppName)"
    }
    
    private var contextChipHelpText: String {
        if viewModel.includeScreenContextByDefault {
            let target = viewModel.activeExternalAppName.isEmpty ? "the active external app" : viewModel.activeExternalAppName
            return "Sharing active window & selection context from \(target) (click to turn off)"
        }
        return "Screen context sharing is off (click to include active app & selected text)"
    }
    
    private var contextControlsBar: some View {
        HStack(spacing: 6) {
            Button(action: {
                controller.pinExpansion()
                viewModel.includeScreenContextByDefault.toggle()
            }) {
                HStack(spacing: 5) {
                    Image(systemName: "macwindow")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(viewModel.includeScreenContextByDefault ? Color.omniAccent : DynamicIslandPalette.textMuted)
                    
                    Text(contextChipLabel)
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundColor(viewModel.includeScreenContextByDefault ? DynamicIslandPalette.textPrimary : DynamicIslandPalette.textMuted)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4.5)
                .background(
                    ZStack {
                        DynamicIslandPalette.controlFill
                        if viewModel.includeScreenContextByDefault {
                            Color.omniAccent.opacity(0.14)
                        }
                    }
                )
                .clipShape(Capsule())
                .overlay(
                    Capsule()
                        .stroke(
                            viewModel.includeScreenContextByDefault
                                ? Color.omniAccent.opacity(0.45)
                                : DynamicIslandPalette.inputStroke,
                            lineWidth: 1
                        )
                )
                .contentShape(Capsule())
            }
            .buttonStyle(PlainButtonStyle())
            .help(contextChipHelpText)
            .accessibilityLabel("Active screen context")
            .accessibilityValue(contextChipAccessibilityValue)
            .accessibilityHint("Toggles sharing the active application and selected text with commands")
            
            Button(action: {
                controller.pinExpansion()
                viewModel.attachScreenOCRForNextTurn.toggle()
            }) {
                HStack(spacing: 4) {
                    Image(systemName: "doc.text.viewfinder")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(viewModel.attachScreenOCRForNextTurn ? Color.omniAccent : DynamicIslandPalette.textSecondary)
                    
                    Text("OCR")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundColor(viewModel.attachScreenOCRForNextTurn ? DynamicIslandPalette.textPrimary : DynamicIslandPalette.textSecondary)
                    
                    if viewModel.attachScreenOCRForNextTurn {
                        Circle()
                            .fill(Color.omniAccent)
                            .frame(width: 5, height: 5)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4.5)
                .background(
                    ZStack {
                        DynamicIslandPalette.controlFill
                        if viewModel.attachScreenOCRForNextTurn {
                            Color.omniAccent.opacity(0.20)
                        }
                    }
                )
                .clipShape(Capsule())
                .overlay(
                    Capsule()
                        .stroke(
                            viewModel.attachScreenOCRForNextTurn
                                ? Color.omniAccent.opacity(0.85)
                                : DynamicIslandPalette.inputStroke,
                            lineWidth: 1
                        )
                )
                .contentShape(Capsule())
            }
            .buttonStyle(PlainButtonStyle())
            .layoutPriority(1)
            .help(viewModel.attachScreenOCRForNextTurn
                  ? "Window OCR armed for next command (click to disarm)"
                  : "Attach on-demand window OCR for next command")
            .accessibilityLabel("Window OCR for next command")
            .accessibilityValue(viewModel.attachScreenOCRForNextTurn ? "Armed" : "Off")
            .accessibilityHint("Captures a single frame of the active window for OCR on your next command")
            
            Button(action: {
                controller.pinExpansion()
                viewModel.startCursorDictation()
            }) {
                HStack(spacing: 4) {
                    Image(systemName: "text.cursor")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(isCursorDictating ? Color.omniAccent : DynamicIslandPalette.textSecondary)
                    
                    Text(isCursorDictating ? "Dictating..." : "Dictate")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundColor(isCursorDictating ? DynamicIslandPalette.textPrimary : DynamicIslandPalette.textSecondary)
                        .lineLimit(1)
                    
                    if isCursorDictating {
                        Circle()
                            .fill(Color.omniAccent)
                            .frame(width: 5, height: 5)
                    } else {
                        Text("⌥⇧D")
                            .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                            .foregroundColor(DynamicIslandPalette.textMuted)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 4.5)
                .background(
                    ZStack {
                        DynamicIslandPalette.controlFill
                        if isCursorDictating {
                            Color.omniAccent.opacity(0.20)
                        }
                    }
                )
                .clipShape(Capsule())
                .overlay(
                    Capsule()
                        .stroke(
                            isCursorDictating
                                ? Color.omniAccent.opacity(0.85)
                                : DynamicIslandPalette.inputStroke,
                            lineWidth: 1
                        )
                )
                .contentShape(Capsule())
            }
            .buttonStyle(PlainButtonStyle())
            .layoutPriority(1)
            .help(isCursorDictating
                  ? "Finish dictating into \(cursorDictationTargetAppName ?? "Cursor") (⌥⇧D)"
                  : "Dictate directly at active cursor (⌥⇧D)")
            .accessibilityLabel("Dictate at cursor")
            .accessibilityValue(isCursorDictating ? "Dictating to \(cursorDictationTargetAppName ?? "Cursor")" : "Off")
            .accessibilityHint("Starts or stops hands-free speech dictation directly into the focused app using Option Shift D")
            
            Spacer(minLength: 0)
        }
    }
    
    private var assistantReplyCard: some View {
        let trimmedReply = viewModel.latestAssistantReply.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "bubble.left.and.text.bubble.right.fill")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundColor(Color.omniAccent)
                    
                    Text("Assistant")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundColor(DynamicIslandPalette.textSecondary)
                }
                
                if viewModel.hasActiveConversation {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(Color.omniEmerald)
                            .frame(width: 5, height: 5)
                        Text("Context active")
                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                            .foregroundColor(DynamicIslandPalette.textSecondary)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(DynamicIslandPalette.controlFill)
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .stroke(DynamicIslandPalette.inputStroke, lineWidth: 1)
                    )
                }
                
                Spacer()
                
                Button(action: {
                    controller.pinExpansion()
                    withAnimation(.easeInOut(duration: 0.18)) {
                        viewModel.resetConversation()
                    }
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("New Chat")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundColor(DynamicIslandPalette.textSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(DynamicIslandPalette.controlFill)
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .stroke(DynamicIslandPalette.inputStroke, lineWidth: 1)
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(PlainButtonStyle())
                .keyboardShortcut("k", modifiers: .command)
                .help("Clear conversation history")
                .accessibilityLabel("New Chat")
                .accessibilityHint("Clears conversation history and current assistant response")
            }
            
            if !trimmedReply.isEmpty {
                ScrollView(.vertical, showsIndicators: true) {
                    Text(trimmedReply)
                        .font(.system(size: 11.5, weight: .regular))
                        .lineSpacing(3)
                        .foregroundColor(DynamicIslandPalette.textPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(
                            GeometryReader { geo in
                                Color.clear.preference(key: ReplyContentHeightPreferenceKey.self, value: geo.size.height)
                            }
                        )
                }
                .frame(height: min(max(measuredReplyHeight, 30), maxReplyScrollHeight))
                .background(DynamicIslandPalette.inputFill)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(DynamicIslandPalette.inputStroke, lineWidth: 1)
                )
                .onPreferenceChange(ReplyContentHeightPreferenceKey.self) { newHeight in
                    if abs(measuredReplyHeight - newHeight) > 0.5 {
                        measuredReplyHeight = newHeight
                    }
                }
                .accessibilityLabel("Assistant reply")
            } else {
                Text("Conversation context active — ask a follow-up or tap New Chat.")
                    .font(.system(size: 10.5, weight: .regular))
                    .foregroundColor(DynamicIslandPalette.textMuted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(DynamicIslandPalette.inputFill)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(DynamicIslandPalette.inputStroke, lineWidth: 1)
                    )
            }
        }
    }
    
    private var activeDiagnosticMessage: String? {
        if case .error(let err) = activationEngine.state {
            return err
        }
        if case .permissionDenied(let err) = voiceService.state {
            return err
        }
        return activationEngine.lastErrorMessage
    }
    
    private var statusMessage: String {
        if case .error = activationEngine.state {
            return "Audio Error"
        }
        if case .cursorDictation(_, let targetApp) = viewModel.captureMode {
            let trimmedTarget = targetApp?.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedTarget = (trimmedTarget?.isEmpty == false) ? (trimmedTarget ?? "Cursor") : "Cursor"
            return "Dictating -> \(resolvedTarget)"
        }
        switch viewModel.status {
        case .idle:
            return activationEngine.state == .processing ? "Transcribing..." : ""
        case .listening:
            return "Listening..."
        case .processing:
            return "Thinking..."
        case .actionSuccess(let msg):
            return msg
        case .error(let msg):
            return msg
        }
    }
    
    private func toggleVoiceRecording() {
        controller.pinExpansion()
        if isVoiceRecording {
            activationEngine.concludeCommandRecording()
        } else {
            activationEngine.beginCommandRecording()
        }
    }
    
    private func submitTextCommand() {
        controller.pinExpansion()
        let trimmed = textInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        textInput = ""
        viewModel.processVoiceInput(trimmed)
    }
    
    private func setupVoiceBinding() {
        // Automatically forward speech to MainViewModel voice gate when approval is active
        voiceService.$recognizedText
            .filter { !$0.isEmpty }
            .sink { newTranscript in
                if policyGate.activeRequest != nil {
                    viewModel.handleActiveVoiceApprovalInput(newTranscript)
                }
            }
            .store(in: &cancellables)
            
        // Expand notch panel when assistant wakes up
        activationEngine.$state
            .receive(on: DispatchQueue.main)
            .sink { newState in
                if newState == .awake || newState == .recording {
                    controller.setExpanded(true)
                }
            }
            .store(in: &cancellables)
    }
    
    @State private var cancellables = Set<AnyCancellable>()
    
    private func openDashboard() {
        DashboardWindowController.shared.show()
    }
    
    private func openSettings() {
        SettingsWindowController.shared.show()
    }
    
    private func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - Shared Tool Trace Strip & Formatting Helpers

extension AgentToolTraceStep {
    /// Human-readable connector category derived from `toolName` for compact UI chips.
    var readableConnectorLabel: String {
        if toolName.hasPrefix("calendar_") {
            return "Calendar"
        } else if toolName.hasPrefix("mail_") {
            return "Mail"
        } else if toolName.hasPrefix("obsidian_") {
            return "Obsidian"
        } else if toolName.hasPrefix("tasks_") {
            return "Tasks"
        } else if toolName.hasPrefix("apps_") {
            return "Apps"
        } else if toolName.hasPrefix("screen_") {
            return "Screen"
        } else if toolName.hasPrefix("text_") {
            return "Text"
        }
        let prefix = toolName.split(separator: "_").first.map(String.init) ?? toolName
        return prefix.isEmpty ? "Tool" : prefix.capitalized
    }
    
    /// Formatted execution duration badge string.
    var formattedDurationText: String {
        let roundedMs = Int(durationMs.rounded())
        if durationMs > 0 && roundedMs == 0 {
            return "<1ms"
        }
        if roundedMs >= 1000 {
            return String(format: "%.1fs", durationMs / 1000.0)
        }
        return "\(max(0, roundedMs))ms"
    }
}

/// Reusable horizontal capsule strip summarizing tool execution steps across HUD and Dashboard surfaces.
struct AgentToolTraceStrip: View {
    enum Style {
        case dynamicIsland
        case dashboard
        
        var labelColor: Color {
            switch self {
            case .dynamicIsland: return DynamicIslandPalette.textPrimary
            case .dashboard: return Color.omniTextPrimary
            }
        }
        
        var durationColor: Color {
            switch self {
            case .dynamicIsland: return DynamicIslandPalette.textMuted
            case .dashboard: return Color.omniTextSecondary
            }
        }
        
        func pillFill(success: Bool) -> Color {
            if !success {
                return Color.omniRed.opacity(self == .dynamicIsland ? 0.14 : 0.10)
            }
            switch self {
            case .dynamicIsland: return DynamicIslandPalette.controlFill
            case .dashboard: return Color.omniPillBackground
            }
        }
        
        func pillStroke(success: Bool) -> Color {
            if !success {
                return Color.omniRed.opacity(0.45)
            }
            switch self {
            case .dynamicIsland: return DynamicIslandPalette.inputStroke
            case .dashboard: return Color.omniBorder
            }
        }
    }
    
    let steps: [AgentToolTraceStep]
    let style: Style
    
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(steps) { step in
                    HStack(spacing: 5) {
                        Image(systemName: step.success ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(step.success ? Color.omniEmerald : Color.omniRed)
                        
                        Text(step.readableConnectorLabel)
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundColor(style.labelColor)
                            .lineLimit(1)
                        
                        Text(step.formattedDurationText)
                            .font(.system(size: 9, weight: .medium, design: .monospaced))
                            .foregroundColor(style.durationColor)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(style.pillFill(success: step.success))
                    .clipShape(Capsule())
                    .overlay(
                        Capsule()
                            .stroke(style.pillStroke(success: step.success), lineWidth: 1)
                    )
                    .help("\(step.toolName) — \(step.summary)")
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(step.readableConnectorLabel), \(step.success ? "succeeded" : "failed") in \(step.formattedDurationText)")
                    .accessibilityHint(step.summary)
                }
            }
            .padding(.vertical, 1)
        }
    }
}
