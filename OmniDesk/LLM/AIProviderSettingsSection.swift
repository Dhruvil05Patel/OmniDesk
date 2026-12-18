//
//  AIProviderSettingsSection.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 17/12/26.
//

import SwiftUI

/// Interactive AI Provider Hub & privacy routing settings card rendered inside `SettingsView`.
struct AIProviderSettingsSection: View {

    @ObservedObject private var providerManager = AIProviderManager.shared

    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var apiKeyDraft: String = ""
    @State private var showKeySaveConfirmation: Bool = false
    @State private var ollamaPullModelName: String = ""
    @State private var isAdvancedRoutingExpanded: Bool = false

    private var increaseContrast: Bool {
        colorSchemeContrast == .increased
    }

    private var strokeColor: Color {
        increaseContrast ? Color.omniBorderHover : Color.omniBorder
    }

    private var strokeWidth: CGFloat {
        increaseContrast ? 1.5 : 1.0
    }

    private var selectedProvider: LLMProviderKind {
        providerManager.config.activeProvider
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerRow

            privacyRoutingToggles

            Divider()
                .background(Color.omniBorder)

            providerSelectorRow

            selectedProviderDetails

            Divider()
                .background(Color.omniBorder)

            connectionTestFooter
        }
        .minimalCard(padding: 14, cornerRadius: 10)
        .onChange(of: providerManager.config.activeProvider) { _, _ in
            apiKeyDraft = ""
            showKeySaveConfirmation = false
        }
        .task {
            await providerManager.refreshEnvironmentStatus(probeInactiveLocalServers: true)
        }
    }

    // MARK: - Header & Status Pill

    private var headerRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "cpu")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(Color.omniAccent)
                .accessibilityHidden(true)

            Text("INTELLIGENCE ENGINE & AI HUB")
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundColor(Color.omniTextSecondary)
                .tracking(0.6)

            Spacer()

            let severity = providerManager.headerStatusSeverity
            let tintColor: Color = {
                switch severity {
                case .unavailable:
                    return Color.omniRed
                case .warning:
                    return Color.omniAmber
                default:
                    return providerManager.isOfflinePrivacyLocked ? Color.omniEmerald : Color.omniAccent
                }
            }()
            let symbolName: String = {
                switch severity {
                case .unavailable:
                    return "exclamationmark.octagon.fill"
                case .warning:
                    return "exclamationmark.triangle.fill"
                default:
                    return providerManager.isOfflinePrivacyLocked ? "lock.fill" : providerManager.effectiveProvider.symbolName
                }
            }()

            HStack(spacing: 5) {
                Image(systemName: symbolName)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(tintColor)
                    .accessibilityHidden(true)

                Text(providerManager.headerStatusText)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundColor(providerManager.isOfflinePrivacyLocked || severity != .ready(providerManager.headerStatusText) ? tintColor : Color.omniTextPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(tintColor.opacity(0.12))
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .stroke(tintColor.opacity(increaseContrast ? 0.70 : 0.30), lineWidth: strokeWidth)
            )
            .help(providerManager.headerStatusText)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Active AI engine: \(providerManager.headerStatusText)")
        }
    }

    // MARK: - Offline & Privacy Routing

    private var privacyRoutingToggles: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(
                get: { providerManager.config.offlineLocalOnlyMode },
                set: { newValue in
                    providerManager.config.offlineLocalOnlyMode = newValue
                    if newValue && !providerManager.config.activeProvider.isLocalOnDevice {
                        providerManager.config.activeProvider = .ollama
                    }
                }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("100% Offline Local-Only Mode")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(Color.omniTextPrimary)
                    Text("Locks all reasoning & transforms to local Ollama / LM Studio — zero bytes leave your Mac")
                        .font(.system(size: 9.5))
                        .foregroundColor(Color.omniTextMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(SwitchToggleStyle(tint: Color.omniEmerald))
            .accessibilityLabel("100% Offline Local-Only Mode")
            .accessibilityHint("Forces OmniDesk to run strictly on local Ollama or LM Studio servers without cloud fallbacks")

            if !providerManager.config.offlineLocalOnlyMode {
                Toggle(isOn: $providerManager.config.routeSensitiveDataLocally) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Route Private Mail, Notes, Clipboard & Files Locally")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(Color.omniTextSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("Uses Ollama automatically for private local context when reachable")
                            .font(.system(size: 9.5))
                            .foregroundColor(Color.omniTextMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(SwitchToggleStyle(tint: Color.omniAccent))
                .accessibilityLabel("Route Private Mail, Notes, Clipboard and Files Locally")
                .accessibilityHint("When enabled and Ollama is running, private data stays off cloud APIs")
            }
        }
    }

    // MARK: - Provider Selector

    private var providerSelectorRow: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("AI Backend Provider")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(Color.omniTextPrimary)
                Text(selectedProvider.isLocalOnDevice
                     ? "Runs privately on your Mac"
                     : (selectedProvider == .claudeCodeCLI
                        ? "Runs via local unmodified 'claude' CLI"
                        : "Connects via HTTPS API with Keychain key"))
                    .font(.system(size: 9.5))
                    .foregroundColor(Color.omniTextMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Picker("", selection: $providerManager.config.activeProvider) {
                ForEach(LLMProviderKind.allCases) { provider in
                    if !providerManager.config.offlineLocalOnlyMode || provider.isLocalOnDevice {
                        Text(provider.displayName).tag(provider)
                    }
                }
            }
            .pickerStyle(MenuPickerStyle())
            .frame(width: 200)
            .accessibilityLabel("AI Backend Provider")
        }
    }

    // MARK: - Provider-Specific Fields

    @ViewBuilder
    private var selectedProviderDetails: some View {
        let targetProvider = providerManager.effectiveProvider
        VStack(alignment: .leading, spacing: 10) {
            switch targetProvider {
            case .ollama:
                ollamaConfigurationSection
            case .lmStudio:
                openAICompatibleEndpointSection(
                    provider: .lmStudio,
                    urlBinding: $providerManager.config.lmStudioBaseURL,
                    isReachable: providerManager.lmStudioReachable,
                    discoveredModels: providerManager.lmStudioModels,
                    refreshAccessibilityLabel: "Refresh local LM Studio models",
                    onRefresh: {
                        Task { await providerManager.refreshLMStudioModels() }
                    }
                )
            case .customOpenAI:
                openAICompatibleEndpointSection(
                    provider: .customOpenAI,
                    urlBinding: $providerManager.config.customEndpointURL,
                    isReachable: nil,
                    discoveredModels: [],
                    refreshAccessibilityLabel: "Refresh custom server models",
                    onRefresh: nil
                )
            case .claudeCodeCLI:
                claudeCLISection
            case .groq, .anthropicAPI, .openAI, .gemini:
                cloudAPIKeyAndModelSection(for: targetProvider)
            }
        }
        .padding(10)
        .background(Color.omniInputSurface.opacity(0.65))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(strokeColor, lineWidth: strokeWidth)
        )
    }

    private func cloudAPIKeyAndModelSection(for provider: LLMProviderKind) -> some View {
        let activeModel = providerManager.config.model(for: provider)
        let hasKeychain = providerManager.hasKeychainItem(for: provider)
        let hasAnyCredential = providerManager.hasStoredCredential(for: provider)

        return VStack(alignment: .leading, spacing: 9) {
            modelPickerAndAdvancedRow(
                for: provider,
                currentModel: activeModel,
                suggestions: provider.suggestedModels,
                advancedContent: { EmptyView() }
            )

            Divider().background(Color.omniBorder)

            keychainCredentialRow(
                for: provider,
                hasKeychainItem: hasKeychain,
                hasResolvedCredential: hasAnyCredential
            )
        }
    }

    private var ollamaConfigurationSection: some View {
        let activeModel = providerManager.config.model(for: .ollama)
        let availableModels = providerManager.ollamaModels.map(\.name)
        let mergedOptions = Array(NSOrderedSet(array: ([activeModel] + availableModels + LLMProviderKind.ollama.suggestedModels))) as? [String] ?? [activeModel]

        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: providerManager.ollamaReachable ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                        .foregroundColor(providerManager.ollamaReachable ? Color.omniEmerald : Color.omniAmber)
                        .accessibilityHidden(true)
                    Text(providerManager.ollamaReachable
                         ? "Ollama Online (\(providerManager.ollamaModels.count) installed)"
                         : "Ollama Offline — launch Ollama or run `ollama serve`")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(providerManager.ollamaReachable ? Color.omniEmerald : Color.omniAmber)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)

                Spacer()

                Button {
                    Task { await providerManager.refreshOllamaModels() }
                } label: {
                    HStack(spacing: 4) {
                        if providerManager.isRefreshingModels {
                            ProgressView().controlSize(.mini)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 10, weight: .semibold))
                                .accessibilityHidden(true)
                        }
                        Text("Refresh")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .padding(.horizontal, 9)
                    .frame(minHeight: 26)
                    .background(Color.omniPillBackground)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(strokeColor.opacity(increaseContrast ? 0.9 : 0.35), lineWidth: strokeWidth)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(OmniTactileButtonStyle(focusCornerRadius: 6))
                .accessibilityLabel("Refresh local Ollama models")
            }

            modelPickerAndAdvancedRow(
                for: .ollama,
                currentModel: activeModel,
                suggestions: mergedOptions,
                advancedContent: {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Server URL")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundColor(Color.omniTextSecondary)
                                .frame(width: 78, alignment: .leading)
                            TextField("http://localhost:11434", text: $providerManager.config.ollamaBaseURL)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 11, design: .monospaced))
                                .accessibilityLabel("Ollama base URL")
                        }

                        if let meta = providerManager.ollamaModels.first(where: { $0.name == activeModel }),
                           !meta.summaryLabel.isEmpty {
                            Text("Installed details: \(meta.summaryLabel)")
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundColor(Color.omniTextMuted)
                        }

                        HStack(spacing: 8) {
                            TextField("Pull model tag (e.g. qwen2.5:7b)", text: $ollamaPullModelName)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 10.5, design: .monospaced))
                                .accessibilityLabel("Ollama model tag to download")

                            Button {
                                let target = ollamaPullModelName.trimmingCharacters(in: .whitespacesAndNewlines)
                                Task { await providerManager.pullOllamaModel(target) }
                            } label: {
                                HStack(spacing: 4) {
                                    if providerManager.isPullingOllamaModel {
                                        ProgressView().controlSize(.mini)
                                    }
                                    Text(providerManager.isPullingOllamaModel ? "Pulling..." : "Pull")
                                        .font(.system(size: 10.5, weight: .semibold))
                                }
                                .padding(.horizontal, 10)
                                .frame(minHeight: 26)
                                .background(Color.omniAccent.opacity(0.16))
                                .foregroundColor(Color.omniAccent)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .stroke(Color.omniAccent.opacity(increaseContrast ? 0.70 : 0.25), lineWidth: strokeWidth)
                                )
                                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                            .buttonStyle(OmniTactileButtonStyle(focusCornerRadius: 6))
                            .disabled(providerManager.isPullingOllamaModel || ollamaPullModelName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .accessibilityLabel("Pull Ollama model")
                        }

                        if let pullMsg = providerManager.pullStatusMessage {
                            Text(pullMsg)
                                .font(.system(size: 9.5))
                                .foregroundColor(Color.omniTextMuted)
                        }
                    }
                }
            )
        }
    }

    private func openAICompatibleEndpointSection(
        provider: LLMProviderKind,
        urlBinding: Binding<String>,
        isReachable: Bool?,
        discoveredModels: [String],
        refreshAccessibilityLabel: String,
        onRefresh: (() -> Void)?
    ) -> some View {
        let activeModel = providerManager.config.model(for: provider)
        let options = Array(NSOrderedSet(array: [activeModel] + discoveredModels + provider.suggestedModels)) as? [String] ?? [activeModel]

        return VStack(alignment: .leading, spacing: 9) {
            if let isReachable, let onRefresh {
                HStack {
                    HStack(spacing: 5) {
                        Image(systemName: isReachable ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .font(.system(size: 10))
                            .foregroundColor(isReachable ? Color.omniEmerald : Color.omniAmber)
                            .accessibilityHidden(true)
                        Text(isReachable ? "Server reachable (\(discoveredModels.count) models)" : "Server offline at \(urlBinding.wrappedValue)")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(isReachable ? Color.omniEmerald : Color.omniAmber)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .accessibilityElement(children: .combine)
                    Spacer()
                    Button(action: onRefresh) {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 10, weight: .semibold))
                                .accessibilityHidden(true)
                            Text("Refresh")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .padding(.horizontal, 9)
                        .frame(minHeight: 26)
                        .background(Color.omniPillBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(strokeColor.opacity(increaseContrast ? 0.9 : 0.35), lineWidth: strokeWidth)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(OmniTactileButtonStyle(focusCornerRadius: 6))
                    .accessibilityLabel(refreshAccessibilityLabel)
                }
            }

            HStack {
                Text("Base URL")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(Color.omniTextSecondary)
                    .frame(width: 78, alignment: .leading)
                TextField(provider.defaultBaseURL ?? "http://localhost:1234/v1", text: urlBinding)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, design: .monospaced))
                    .accessibilityLabel("\(provider.displayName) base URL")
            }

            modelPickerAndAdvancedRow(for: provider, currentModel: activeModel, suggestions: options) {
                EmptyView()
            }

            if provider.supportsOptionalAPIKey {
                Divider().background(Color.omniBorder)
                keychainCredentialRow(
                    for: provider,
                    hasKeychainItem: providerManager.hasKeychainItem(for: provider),
                    hasResolvedCredential: providerManager.hasStoredCredential(for: provider),
                    isOptional: true
                )
            }
        }
    }

    private var claudeCLISection: some View {
        let activeModel = providerManager.config.model(for: .claudeCodeCLI)
        let availability = providerManager.claudeAvailability

        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: availability.isAvailable ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundColor(availability.isAvailable ? Color.omniEmerald : Color.omniAmber)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(availability.isAvailable
                             ? "Claude Code Detected (\(availability.versionString ?? "ready"))"
                             : "Claude Code CLI Not Found")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(availability.isAvailable ? Color.omniEmerald : Color.omniAmber)
                        if let path = availability.executablePath {
                            Text(path)
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundColor(Color.omniTextMuted)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
                Spacer()
                Button {
                    Task { await providerManager.refreshEnvironmentStatus() }
                } label: {
                    Text("Detect")
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 10)
                        .frame(minHeight: 26)
                        .background(Color.omniPillBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(strokeColor.opacity(increaseContrast ? 0.9 : 0.35), lineWidth: strokeWidth)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(OmniTactileButtonStyle(focusCornerRadius: 6))
                .accessibilityLabel("Re-detect Claude Code executable")
            }

            modelPickerAndAdvancedRow(
                for: .claudeCodeCLI,
                currentModel: activeModel,
                suggestions: LLMProviderKind.claudeCodeCLI.suggestedModels,
                advancedContent: {
                    HStack {
                        Text("CLI Path")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(Color.omniTextSecondary)
                            .frame(width: 78, alignment: .leading)
                        TextField("Auto-detect (~/.local/bin/claude)", text: $providerManager.config.claudeCLIPath)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 10.5, design: .monospaced))
                            .accessibilityLabel("Custom Claude Code executable path")
                    }
                }
            )

            HStack(alignment: .top, spacing: 5) {
                Image(systemName: "shield.lefthalf.filled")
                    .font(.system(size: 9.5))
                    .foregroundColor(Color.omniAccent)
                    .padding(.top, 1.5)
                    .accessibilityHidden(true)
                Text("Invokes your local unmodified `claude -p --tools \"\"` binary directly. Built-in Claude Code shell/file tools are disabled so all macOS actions remain protected by OmniDesk's SafetyPolicyGate.")
                    .font(.system(size: 9.5))
                    .foregroundColor(Color.omniTextMuted)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: - Shared Model & Credential Controls

    private func modelPickerAndAdvancedRow<AdvancedContent: View>(
        for provider: LLMProviderKind,
        currentModel: String,
        suggestions: [String],
        @ViewBuilder advancedContent: @escaping () -> AdvancedContent
    ) -> some View {
        let pickerValues = suggestions.contains(currentModel) ? suggestions : ([currentModel] + suggestions)

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Model")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(Color.omniTextSecondary)
                    .frame(width: 78, alignment: .leading)

                Picker("", selection: Binding(
                    get: { currentModel },
                    set: { providerManager.config.setModel($0, for: provider) }
                )) {
                    ForEach(pickerValues, id: \.self) { modelId in
                        Text(modelId).tag(modelId)
                    }
                }
                .pickerStyle(MenuPickerStyle())
                .accessibilityLabel("Suggested models for \(provider.displayName)")
            }

            DisclosureGroup(
                isExpanded: Binding(
                    get: { isAdvancedRoutingExpanded },
                    set: { nextValue in
                        if reduceMotion {
                            isAdvancedRoutingExpanded = nextValue
                        } else {
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.88)) {
                                isAdvancedRoutingExpanded = nextValue
                            }
                        }
                    }
                )
            ) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Model ID")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(Color.omniTextSecondary)
                            .frame(width: 78, alignment: .leading)

                        TextField(provider.defaultModel, text: Binding(
                            get: { providerManager.config.model(for: provider) },
                            set: { providerManager.config.setModel($0, for: provider) }
                        ))
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 10.5, design: .monospaced))
                        .accessibilityLabel("Custom model identifier for \(provider.displayName)")
                    }

                    advancedContent()
                }
                .padding(.top, 6)
            } label: {
                Text("Advanced Model & Server Options")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(Color.omniTextMuted)
            }
        }
    }

    private func keychainCredentialRow(
        for provider: LLMProviderKind,
        hasKeychainItem: Bool,
        hasResolvedCredential: Bool,
        isOptional: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(isOptional ? "API Token (Optional)" : "API Key (Keychain)")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(Color.omniTextSecondary)

                Spacer()

                HStack(spacing: 4) {
                    Image(systemName: hasResolvedCredential ? "checkmark.shield.fill" : "key.slash")
                        .font(.system(size: 9.5))
                        .foregroundColor(hasResolvedCredential ? Color.omniEmerald : Color.omniAmber)
                        .accessibilityHidden(true)
                    Text(hasKeychainItem
                         ? "Saved in Keychain"
                         : (hasResolvedCredential ? "Using Env / Secrets" : (isOptional ? "Not set" : "Key Missing")))
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .foregroundColor(hasResolvedCredential ? Color.omniEmerald : Color.omniAmber)
                }
                .accessibilityElement(children: .combine)
            }

            HStack(spacing: 6) {
                SecureField(provider.apiKeyPlaceholder, text: $apiKeyDraft)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 10.5, design: .monospaced))
                    .accessibilityLabel("Enter API key for \(provider.displayName)")

                Button {
                    if providerManager.saveAPIKey(apiKeyDraft, for: provider) {
                        apiKeyDraft = ""
                        showKeySaveConfirmation = true
                    } else {
                        showKeySaveConfirmation = false
                    }
                } label: {
                    Text("Save")
                        .font(.system(size: 10.5, weight: .semibold))
                        .padding(.horizontal, 10)
                        .frame(minHeight: 26)
                        .background(Color.omniAccent.opacity(0.16))
                        .foregroundColor(Color.omniAccent)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(Color.omniAccent.opacity(increaseContrast ? 0.70 : 0.25), lineWidth: strokeWidth)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(OmniTactileButtonStyle(focusCornerRadius: 6))
                .disabled(apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Save \(provider.displayName) API key to macOS Keychain")

                if hasKeychainItem {
                    Button {
                        providerManager.clearAPIKey(for: provider)
                        showKeySaveConfirmation = false
                    } label: {
                        Text("Clear")
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 9)
                            .frame(minHeight: 26)
                            .background(Color.omniRed.opacity(0.12))
                            .foregroundColor(Color.omniRed)
                            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .stroke(Color.omniRed.opacity(increaseContrast ? 0.70 : 0.25), lineWidth: strokeWidth)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(OmniTactileButtonStyle(focusCornerRadius: 6))
                    .accessibilityLabel("Remove \(provider.displayName) API key from Keychain")
                }
            }

            Text(showKeySaveConfirmation
                 ? "Credential saved securely to macOS Keychain."
                 : "Encrypted in macOS Keychain — never stored in UserDefaults, telemetry, or Git.")
                .font(.system(size: 9.5))
                .foregroundColor(showKeySaveConfirmation ? Color.omniEmerald : Color.omniTextMuted)
        }
    }

    // MARK: - Connection Test Footer

    private var connectionTestFooter: some View {
        HStack(spacing: 10) {
            Button {
                Task { await providerManager.testActiveConnection() }
            } label: {
                HStack(spacing: 6) {
                    if providerManager.healthStatus == .checking {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "waveform.path.ecg")
                            .font(.system(size: 11, weight: .semibold))
                            .accessibilityHidden(true)
                    }
                    Text("Test Connection")
                        .font(.system(size: 11, weight: .semibold))
                        .fixedSize(horizontal: true, vertical: false)
                }
                .padding(.horizontal, 11)
                .frame(minHeight: 26)
                .background(Color.omniInputSurface)
                .foregroundColor(Color.omniTextPrimary)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .stroke(strokeColor, lineWidth: strokeWidth)
                )
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(OmniTactileButtonStyle(focusCornerRadius: 7))
            .disabled(providerManager.healthStatus == .checking)
            .accessibilityLabel("Test connection for \(providerManager.effectiveProvider.displayName)")

            healthStatusLabel

            Spacer()
        }
    }

    @ViewBuilder
    private var healthStatusLabel: some View {
        switch providerManager.healthStatus {
        case .unknown:
            Text("Ready to verify active provider")
                .font(.system(size: 10))
                .foregroundColor(Color.omniTextMuted)
        case .checking:
            Text("Verifying provider & model...")
                .font(.system(size: 10))
                .foregroundColor(Color.omniAccent)
        case .ready(let msg):
            HStack(spacing: 4) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 10))
                    .foregroundColor(Color.omniEmerald)
                    .accessibilityHidden(true)
                Text(msg)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(Color.omniEmerald)
                    .lineLimit(2)
            }
            .accessibilityElement(children: .combine)
        case .warning(let msg):
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10))
                    .foregroundColor(Color.omniAmber)
                    .accessibilityHidden(true)
                Text(msg)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(Color.omniAmber)
                    .lineLimit(2)
            }
            .accessibilityElement(children: .combine)
        case .unavailable(let msg):
            HStack(spacing: 4) {
                Image(systemName: "xmark.octagon.fill")
                    .font(.system(size: 10))
                    .foregroundColor(Color.omniRed)
                    .accessibilityHidden(true)
                Text(msg)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(Color.omniRed)
                    .lineLimit(2)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// Interactive Core ML WhisperKit download, progress, and cache cleanup controls inside Speech Recognition settings.
struct WhisperKitWeightsManagerRow: View {

    let selectedTier: WhisperModelTier

    @ObservedObject private var modelManager = WhisperKitModelManager.shared
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private var increaseContrast: Bool {
        colorSchemeContrast == .increased
    }

    private var strokeWidth: CGFloat {
        increaseContrast ? 1.5 : 1.0
    }

    var body: some View {
        let isDownloaded = modelManager.downloadedTiers.contains(selectedTier)
        let sizeBytes = modelManager.cachedSizesByTier[selectedTier]
        let displayTier = modelManager.activeDownloadTier ?? selectedTier

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("On-Device Core ML Weights")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(Color.omniTextSecondary)

                    statusLine(isDownloaded: isDownloaded, sizeBytes: sizeBytes, displayTier: displayTier)
                }

                Spacer()

                actionButtons(isDownloaded: isDownloaded)
            }

            if case .downloading(let progress) = modelManager.downloadState {
                ProgressView(value: min(max(progress, 0.0), 1.0))
                    .progressViewStyle(.linear)
                    .tint(Color.omniAccent)
                    .accessibilityLabel("WhisperKit Core ML model download progress for \(displayTier.shortName)")
                    .accessibilityValue("\(Int(progress * 100)) percent")
            } else if case .compilingCoreML = modelManager.downloadState {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Specializing Core ML weights for \(displayTier.shortName)")
            }
        }
        .padding(.vertical, 4)
        .onAppear {
            modelManager.refreshStatus()
        }
    }

    @ViewBuilder
    private func statusLine(isDownloaded: Bool, sizeBytes: Int64?, displayTier: WhisperModelTier) -> some View {
        switch modelManager.downloadState {
        case .downloading(let progress):
            Text("Downloading \(displayTier.shortName) (\(Int(progress * 100))%)...")
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundColor(Color.omniAccent)
        case .compilingCoreML:
            Text("Compiling \(displayTier.shortName) Core ML graph for ANE...")
                .font(.system(size: 9.5))
                .foregroundColor(Color.omniAccent)
        case .failed(let reason):
            Text("Error: \(reason)")
                .font(.system(size: 9.5))
                .foregroundColor(Color.omniRed)
                .lineLimit(2)
        case .ready, .notDownloaded:
            if isDownloaded {
                let sizeLabel = sizeBytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "\(selectedTier.modelSizeMB) MB"
                Text("Downloaded (\(sizeLabel)) • Cached in Application Support")
                    .font(.system(size: 9.5))
                    .foregroundColor(Color.omniEmerald)
            } else {
                Text("Not downloaded (~\(selectedTier.modelSizeMB) MB on demand)")
                    .font(.system(size: 9.5))
                    .foregroundColor(Color.omniTextMuted)
            }
        }
    }

    @ViewBuilder
    private func actionButtons(isDownloaded: Bool) -> some View {
        if modelManager.downloadState.isDownloadingOrCompiling {
            Button {
                modelManager.cancelDownload()
            } label: {
                Text("Cancel")
                    .font(.system(size: 10.5, weight: .semibold))
                    .padding(.horizontal, 10)
                    .frame(minHeight: 26)
                    .background(Color.omniRed.opacity(0.14))
                    .foregroundColor(Color.omniRed)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(Color.omniRed.opacity(increaseContrast ? 0.70 : 0.25), lineWidth: strokeWidth)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(OmniTactileButtonStyle(focusCornerRadius: 6))
            .accessibilityLabel("Cancel Whisper model download")
        } else if isDownloaded {
            Button {
                modelManager.deleteModel(for: selectedTier)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "trash")
                        .font(.system(size: 10))
                        .accessibilityHidden(true)
                    Text("Delete")
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .padding(.horizontal, 9)
                .frame(minHeight: 26)
                .background(Color.omniRed.opacity(0.12))
                .foregroundColor(Color.omniRed)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(Color.omniRed.opacity(increaseContrast ? 0.70 : 0.25), lineWidth: strokeWidth)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(OmniTactileButtonStyle(focusCornerRadius: 6))
            .accessibilityLabel("Delete cached \(selectedTier.shortName) Whisper weights")
        } else {
            Button {
                modelManager.startDownload(for: selectedTier)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 10.5))
                        .accessibilityHidden(true)
                    Text("Download")
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .padding(.horizontal, 10)
                .frame(minHeight: 26)
                .background(Color.omniAccent.opacity(0.16))
                .foregroundColor(Color.omniAccent)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(Color.omniAccent.opacity(increaseContrast ? 0.70 : 0.25), lineWidth: strokeWidth)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(OmniTactileButtonStyle(focusCornerRadius: 6))
            .accessibilityLabel("Download \(selectedTier.shortName) WhisperKit weights")
            .accessibilityHint("Downloads on-device Core ML weights into Application Support")
        }
    }
}
