//
//  ShortcutsConnector.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 17/12/26.
//

import Foundation

/// Default `/usr/bin/shortcuts` CLI driver using `TimeoutCommandRunning` with isolated `0o700` temp I/O workspaces.
public nonisolated final class SystemShortcutsDriver: ShortcutsExecuting, Sendable {

    public static let defaultExecutablePath = "/usr/bin/shortcuts"
    public static let minTimeoutSeconds: TimeInterval = 5
    public static let maxTimeoutSeconds: TimeInterval = 60
    public static let maxOutputCharacters: Int = 6000
    private static let maxOutputReadBytes: Int = 64 * 1024

    private let commandRunner: any TimeoutCommandRunning
    private let executablePath: String
    private let temporaryRootDirectory: URL
    private let defaultTimeoutProvider: @Sendable () -> TimeInterval

    public init(
        commandRunner: any TimeoutCommandRunning = SystemTimeoutCommandRunner(),
        executablePath: String = SystemShortcutsDriver.defaultExecutablePath,
        temporaryRootDirectory: URL = FileManager.default.temporaryDirectory,
        defaultTimeoutProvider: @escaping @Sendable () -> TimeInterval = { 25 }
    ) {
        self.commandRunner = commandRunner
        self.executablePath = executablePath
        self.temporaryRootDirectory = temporaryRootDirectory
        self.defaultTimeoutProvider = defaultTimeoutProvider
    }

    public func listShortcuts(
        folderName: String?,
        includeFolders: Bool
    ) throws -> (shortcuts: [ShortcutDescriptor], folders: [String]) {
        let cleanedFolder = folderName?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let cleanedFolder, !cleanedFolder.isEmpty, cleanedFolder.hasPrefix("-") {
            let folderListResult = try commandRunner.run(
                executablePath: executablePath,
                arguments: ["list", "--folders"],
                timeoutSeconds: 15,
                toolNameForError: "shortcuts_list"
            )
            let knownFolders = folderListResult.exitCode == 0
                ? folderListResult.stdout
                    .components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                : []
            guard knownFolders.contains(cleanedFolder) else {
                throw ConnectorError.invalidArguments(
                    details: "Shortcuts folder '\(cleanedFolder)' cannot begin with '-' unless it matches an existing folder."
                )
            }
        }
        var listArgs = ["list"]
        if let cleanedFolder, !cleanedFolder.isEmpty {
            listArgs.append(contentsOf: ["--folder-name", cleanedFolder])
        }
        listArgs.append("--show-identifiers")

        let listResult = try commandRunner.run(
            executablePath: executablePath,
            arguments: listArgs,
            timeoutSeconds: 15,
            toolNameForError: "shortcuts_list"
        )
        if listResult.exitCode != 0 {
            throw Self.mapCLIError(
                exitCode: listResult.exitCode,
                stderr: listResult.stderr,
                stdout: listResult.stdout,
                targetName: cleanedFolder ?? "shortcuts",
                isFolderLookup: cleanedFolder != nil,
                closeMatches: []
            )
        }

        let shortcuts = listResult.stdout
            .components(separatedBy: .newlines)
            .compactMap { Self.parseShortcutListLine($0, folderName: cleanedFolder) }

        var folders: [String] = []
        if includeFolders {
            let folderResult = try commandRunner.run(
                executablePath: executablePath,
                arguments: ["list", "--folders"],
                timeoutSeconds: 15,
                toolNameForError: "shortcuts_list"
            )
            if folderResult.exitCode == 0 {
                folders = folderResult.stdout
                    .components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            }
        }

        return (shortcuts, folders)
    }

    public func runShortcut(
        nameOrIdentifier: String,
        inputText: String?,
        inputPaths: [String],
        outputTypeUTI: String?,
        timeoutSeconds: TimeInterval
    ) throws -> ShortcutExecutionResult {
        let trimmedTarget = nameOrIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTarget.isEmpty else {
            throw ConnectorError.invalidArguments(details: "shortcut_name is required for shortcuts_run.")
        }
        try ensureNotUnverifiedCLIFlag(trimmedTarget)

        let rawTimeout = timeoutSeconds > 0 ? timeoutSeconds : defaultTimeoutProvider()
        let clampedTimeout = Self.clampTimeout(rawTimeout)

        let resolvedUTI: String
        if let rawUTI = outputTypeUTI?.trimmingCharacters(in: .whitespacesAndNewlines), !rawUTI.isEmpty {
            guard !rawUTI.contains(where: { $0.isNewline || $0.isWhitespace }) else {
                throw ConnectorError.invalidArguments(details: "Invalid output_type UTI '\(rawUTI)'.")
            }
            resolvedUTI = rawUTI
        } else {
            resolvedUTI = "public.plain-text"
        }

        let expandedInputPaths = try Self.validateInputPaths(inputPaths)

        let workspaceURL = temporaryRootDirectory.appendingPathComponent(
            "omnidesk-shortcut-\(UUID().uuidString)",
            isDirectory: true
        )
        do {
            try FileManager.default.createDirectory(
                at: workspaceURL,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        } catch {
            throw ConnectorError.systemFailure(
                underlyingMessage: "Failed to prepare temporary workspace for shortcut execution: \(error.localizedDescription)"
            )
        }
        defer {
            try? FileManager.default.removeItem(at: workspaceURL)
        }

        var cliInputs: [String] = []
        if let inputText, !inputText.isEmpty {
            let inputFileURL = workspaceURL.appendingPathComponent("input.txt")
            let created = FileManager.default.createFile(
                atPath: inputFileURL.path,
                contents: Data(inputText.utf8),
                attributes: [.posixPermissions: 0o600]
            )
            guard created else {
                throw ConnectorError.systemFailure(underlyingMessage: "Failed to write temporary shortcut input file.")
            }
            cliInputs.append(inputFileURL.path)
        }
        cliInputs.append(contentsOf: expandedInputPaths)

        let outputFileURL = workspaceURL.appendingPathComponent("output.dat")
        var args: [String] = ["run", trimmedTarget]
        for inputPath in cliInputs {
            args.append(contentsOf: ["-i", inputPath])
        }
        args.append(contentsOf: ["-o", outputFileURL.path, "--output-type", resolvedUTI])

        let start = CFAbsoluteTimeGetCurrent()
        let result = try commandRunner.run(
            executablePath: executablePath,
            arguments: args,
            timeoutSeconds: clampedTimeout,
            toolNameForError: "shortcuts_run"
        )
        let durationMs = (CFAbsoluteTimeGetCurrent() - start) * 1000

        guard result.exitCode == 0 else {
            let suggestions = Self.suggestCloseMatchesIfMissing(
                for: trimmedTarget,
                stderr: result.stderr,
                stdout: result.stdout,
                using: self
            )
            throw Self.mapCLIError(
                exitCode: result.exitCode,
                stderr: result.stderr,
                stdout: result.stdout,
                targetName: trimmedTarget,
                isFolderLookup: false,
                closeMatches: suggestions
            )
        }

        let extracted = Self.readBoundedOutput(
            outputFileURL: outputFileURL,
            fallbackStdout: result.stdout,
            outputTypeUTI: resolvedUTI,
            maxChars: Self.maxOutputCharacters
        )

        return ShortcutExecutionResult(
            shortcutName: trimmedTarget,
            durationMs: durationMs,
            outputText: extracted.text,
            exitCode: result.exitCode,
            outputTruncated: extracted.truncated
        )
    }

    public func viewShortcut(nameOrIdentifier: String) throws {
        let trimmedTarget = nameOrIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTarget.isEmpty else {
            throw ConnectorError.invalidArguments(details: "shortcut_name is required to view a shortcut.")
        }
        try ensureNotUnverifiedCLIFlag(trimmedTarget)

        let result = try commandRunner.run(
            executablePath: executablePath,
            arguments: ["view", trimmedTarget],
            timeoutSeconds: 15,
            toolNameForError: "shortcuts_run"
        )

        guard result.exitCode == 0 else {
            let suggestions = Self.suggestCloseMatchesIfMissing(
                for: trimmedTarget,
                stderr: result.stderr,
                stdout: result.stdout,
                using: self
            )
            throw Self.mapCLIError(
                exitCode: result.exitCode,
                stderr: result.stderr,
                stdout: result.stdout,
                targetName: trimmedTarget,
                isFolderLookup: false,
                closeMatches: suggestions
            )
        }
    }

    // MARK: - Static Parsing & Safety Helpers

    public static func clampTimeout(_ seconds: TimeInterval) -> TimeInterval {
        min(max(seconds, minTimeoutSeconds), maxTimeoutSeconds)
    }

    /// Parses a single `/usr/bin/shortcuts list --show-identifiers` output line such as `"My Shortcut (UUID)"`.
    public static func parseShortcutListLine(_ rawLine: String, folderName: String? = nil) -> ShortcutDescriptor? {
        let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return nil }

        if line.hasSuffix(")"),
           let openRange = line.range(of: " (", options: .backwards) {
            let candidateId = String(line[openRange.upperBound..<line.index(before: line.endIndex)])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let candidateName = String(line[..<openRange.lowerBound])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !candidateName.isEmpty, looksLikeShortcutIdentifier(candidateId) {
                return ShortcutDescriptor(
                    name: candidateName,
                    identifier: candidateId,
                    folderName: folderName
                )
            }
        }

        return ShortcutDescriptor(name: line, identifier: nil, folderName: folderName)
    }

    /// Computes ranked close shortcut name matches to guide recovery after a typo.
    public static func closeMatches(
        for query: String,
        in shortcuts: [ShortcutDescriptor],
        limit: Int = 5
    ) -> [ShortcutDescriptor] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return Array(shortcuts.prefix(limit)) }
        let lower = trimmed.lowercased()

        let exact = shortcuts.filter {
            $0.name.localizedCaseInsensitiveCompare(trimmed) == .orderedSame ||
            ($0.identifier?.localizedCaseInsensitiveCompare(trimmed) == .orderedSame)
        }
        let prefix = shortcuts.filter {
            !exact.contains($0) && $0.name.lowercased().hasPrefix(lower)
        }
        let contains = shortcuts.filter {
            !exact.contains($0) && !prefix.contains($0) && $0.name.localizedCaseInsensitiveContains(trimmed)
        }
        return Array((exact + prefix + contains).prefix(max(1, limit)))
    }

    private static func looksLikeShortcutIdentifier(_ value: String) -> Bool {
        if UUID(uuidString: value) != nil {
            return true
        }
        guard value.count >= 8, value.contains("-") else { return false }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        return value.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    private func ensureNotUnverifiedCLIFlag(_ target: String) throws {
        guard target.hasPrefix("-") else { return }
        let listed = (try? listShortcuts(folderName: nil, includeFolders: false))?.shortcuts ?? []
        let matchesInstalled = listed.contains { $0.name == target || $0.identifier == target }
        guard matchesInstalled else {
            throw ConnectorError.invalidArguments(
                details: "Shortcut name '\(target)' cannot begin with '-' unless it matches an installed shortcut."
            )
        }
    }

    private static func validateInputPaths(_ rawPaths: [String]) throws -> [String] {
        var validated: [String] = []
        validated.reserveCapacity(rawPaths.count)

        for raw in rawPaths {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let expanded = (trimmed as NSString).expandingTildeInPath
            guard expanded.hasPrefix("/") else {
                throw ConnectorError.invalidArguments(details: "Shortcut input path '\(trimmed)' must be an absolute or '~/...' path.")
            }
            let canonicalURL = try FinderFileService.canonicalizeURL(URL(fileURLWithPath: expanded))
            if FinderFileService.isForbiddenSystemPath(canonicalURL) {
                throw ConnectorError.permissionDenied(
                    reason: "Refusing to pass protected system or credential path '\(canonicalURL.path)' into an external shortcut."
                )
            }
            guard FileManager.default.fileExists(atPath: canonicalURL.path) else {
                throw ConnectorError.targetNotFound(identifier: "Shortcut input file not found at '\(trimmed)'.")
            }
            validated.append(canonicalURL.path)
        }
        return validated
    }

    private static func readBoundedOutput(
        outputFileURL: URL,
        fallbackStdout: String,
        outputTypeUTI: String,
        maxChars: Int
    ) -> (text: String?, truncated: Bool) {
        if FileManager.default.fileExists(atPath: outputFileURL.path),
           let handle = try? FileHandle(forReadingFrom: outputFileURL) {
            defer { try? handle.close() }
            if let data = try? handle.read(upToCount: maxOutputReadBytes + 1), !data.isEmpty {
                let isByteTruncated = data.count > maxOutputReadBytes
                let boundedData = isByteTruncated ? data.prefix(maxOutputReadBytes) : data[...]

                if !boundedData.contains(0) {
                    let decoded = String(decoding: boundedData, as: UTF8.self)
                    return boundText(decoded, maxChars: maxChars, alreadyTruncated: isByteTruncated)
                }

                let notice = "[Binary shortcut output omitted (\(boundedData.count) bytes, UTI: \(outputTypeUTI))]"
                return (notice, isByteTruncated)
            }
        }

        let trimmedStdout = fallbackStdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedStdout.isEmpty else {
            return (nil, false)
        }
        return boundText(trimmedStdout, maxChars: maxChars, alreadyTruncated: false)
    }

    private static func boundText(
        _ raw: String,
        maxChars: Int,
        alreadyTruncated: Bool
    ) -> (text: String?, truncated: Bool) {
        let trimmed = raw.trimmingCharacters(in: .newlines)
        guard !trimmed.isEmpty else { return (nil, false) }

        if trimmed.count > maxChars {
            let marker = "\n...[truncated]"
            let limit = max(0, maxChars - marker.count)
            return (String(trimmed.prefix(limit)) + marker, true)
        }
        if alreadyTruncated {
            let marker = "\n...[truncated]"
            let limit = max(0, maxChars - marker.count)
            return (String(trimmed.prefix(limit)) + marker, true)
        }
        return (trimmed, false)
    }

    private static func suggestCloseMatchesIfMissing(
        for target: String,
        stderr: String,
        stdout: String,
        using driver: SystemShortcutsDriver
    ) -> [ShortcutDescriptor] {
        let combined = (stderr + "\n" + stdout).lowercased()
        let isMissing = combined.contains("could not be found")
            || combined.contains("couldn't be found")
            || combined.contains("not found")
            || combined.contains("doesn't exist")
        guard isMissing else { return [] }
        guard let listed = try? driver.listShortcuts(folderName: nil, includeFolders: false) else {
            return []
        }
        return closeMatches(for: target, in: listed.shortcuts, limit: 5)
    }

    private static func mapCLIError(
        exitCode: Int32,
        stderr: String,
        stdout: String,
        targetName: String,
        isFolderLookup: Bool,
        closeMatches: [ShortcutDescriptor]
    ) -> ConnectorError {
        let rawDetails = stderr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            : stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = rawDetails.lowercased()

        if lower.contains("-1743")
            || lower.contains("not authorized")
            || lower.contains("permission")
            || lower.contains("not permitted") {
            return .permissionDenied(
                reason: "Apple Shortcuts authorization was denied: \(rawDetails). Check System Settings → Privacy & Security → Automation."
            )
        }

        if lower.contains("could not be found")
            || lower.contains("couldn't be found")
            || lower.contains("not found")
            || lower.contains("doesn't exist") {
            let noun = isFolderLookup ? "Shortcuts folder" : "Shortcut"
            if closeMatches.isEmpty {
                return .targetNotFound(identifier: "\(noun) '\(targetName)' not found.")
            }
            let suggestions = closeMatches.map { "'\($0.name)'" }.joined(separator: ", ")
            return .targetNotFound(identifier: "\(noun) '\(targetName)' not found. Close matches: \(suggestions).")
        }

        let summary = rawDetails.isEmpty ? "shortcuts CLI exited with status \(exitCode)." : rawDetails
        return .systemFailure(underlyingMessage: summary)
    }
}

/// Native Apple Shortcuts Connector (`com.omnidesk.shortcuts`).
/// Discovers installed Apple Shortcuts (`shortcuts_list`) and runs or views them under Zero-Trust confirmation (`shortcuts_run`).
public final class ShortcutsConnector: Connector, @unchecked Sendable {

    public static let connectorId = "com.omnidesk.shortcuts"

    public let id: String = ShortcutsConnector.connectorId
    public let displayName: String = "Apple Shortcuts"
    public let connectorDescription: String = "List installed Apple Shortcuts and run or open them safely with bounded subprocess timeouts."

    private let driver: any ShortcutsExecuting
    private let defaultTimeoutProvider: @Sendable () -> TimeInterval
    private let availabilityChecker: @Sendable () -> Bool

    public init(
        driver: (any ShortcutsExecuting)? = nil,
        defaultTimeoutProvider: @escaping @Sendable () -> TimeInterval = { 25 },
        availabilityChecker: @escaping @Sendable () -> Bool = {
            FileManager.default.isExecutableFile(atPath: SystemShortcutsDriver.defaultExecutablePath)
        }
    ) {
        self.defaultTimeoutProvider = defaultTimeoutProvider
        self.driver = driver ?? SystemShortcutsDriver(defaultTimeoutProvider: defaultTimeoutProvider)
        self.availabilityChecker = availabilityChecker
    }

    public var tools: [ToolDefinition] {
        [
            ToolDefinition(
                name: "shortcuts_list",
                description: "Lists installed Apple Shortcuts with optional folder filtering and keyword matching.",
                riskLevel: .safeReadOnly,
                parameters: ToolParameterSchema(
                    description: "Optional shortcut discovery filters",
                    properties: [
                        "folder": ToolProperty(
                            type: "string",
                            description: "Optional Shortcuts folder name (or 'none' for unfiled shortcuts)."
                        ),
                        "query": ToolProperty(
                            type: "string",
                            description: "Optional case-insensitive substring to filter shortcut names or identifiers."
                        ),
                        "include_folders": ToolProperty(
                            type: "boolean",
                            description: "Set true to also return available Shortcut folder names (default: false)."
                        )
                    ],
                    required: []
                )
            ),
            ToolDefinition(
                name: "shortcuts_run",
                description: "Runs an Apple Shortcut with optional text/file inputs and bounded timeout, or opens it in Shortcuts app.",
                riskLevel: .destructiveOrOutbound,
                parameters: ToolParameterSchema(
                    description: "Shortcut execution parameters",
                    properties: [
                        "action": ToolProperty(
                            type: "string",
                            description: "Execution mode: 'run' or 'view' (default: 'run')."
                        ),
                        "shortcut_name": ToolProperty(
                            type: "string",
                            description: "Exact shortcut name or UUID identifier to run or view."
                        ),
                        "input_text": ToolProperty(
                            type: "string",
                            description: "Optional plain text input passed securely via temporary input file."
                        ),
                        "input_paths": ToolProperty(
                            type: "array",
                            description: "Optional local file paths passed to the shortcut.",
                            items: ["type": "string"]
                        ),
                        "output_type": ToolProperty(
                            type: "string",
                            description: "Optional output UTI (default: 'public.plain-text')."
                        ),
                        "timeout_seconds": ToolProperty(
                            type: "integer",
                            description: "Subprocess timeout in seconds clamped to 5...60 (default from Settings)."
                        )
                    ],
                    required: ["shortcut_name"]
                )
            )
        ]
    }

    // MARK: - Permissions

    public func checkPermissionState() async -> ConnectorPermissionStatus {
        let checker = self.availabilityChecker
        let available = await Task.detached(priority: .userInitiated) {
            checker()
        }.value
        return available ? .authorized : .denied
    }

    public func requestPermissions() async -> Bool {
        await checkPermissionState() == .authorized
    }

    // MARK: - Tool Dispatcher

    public func execute(toolName: String, arguments: [String: Any]) async throws -> ToolResult {
        switch toolName {
        case "shortcuts_list":
            return try await handleList(arguments: arguments)
        case "shortcuts_run":
            return try await handleRun(arguments: arguments)
        default:
            throw ConnectorError.targetNotFound(identifier: "Tool '\(toolName)' not found on \(displayName)")
        }
    }

    // MARK: - Handlers

    private func handleList(arguments: [String: Any]) async throws -> ToolResult {
        let folder = (arguments["folder"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveFolder = (folder?.isEmpty == false) ? folder : nil
        let query = (arguments["query"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveQuery = (query?.isEmpty == false) ? query : nil
        let includeFolders = Self.extractBool(from: arguments["include_folders"]) ?? false

        let driver = self.driver
        let listed = try await Task.detached(priority: .userInitiated) {
            try driver.listShortcuts(folderName: effectiveFolder, includeFolders: includeFolders)
        }.value

        let filtered: [ShortcutDescriptor]
        if let effectiveQuery {
            filtered = listed.shortcuts.filter { item in
                item.name.localizedCaseInsensitiveContains(effectiveQuery)
                    || (item.identifier?.localizedCaseInsensitiveContains(effectiveQuery) == true)
                    || (item.folderName?.localizedCaseInsensitiveContains(effectiveQuery) == true)
            }
        } else {
            filtered = listed.shortcuts
        }

        let serializedShortcuts: [AnyCodableValue] = filtered.map { item in
            var dict: [String: AnyCodableValue] = [
                "name": .string(Self.escapeToolDelimiters(item.name))
            ]
            if let id = item.identifier {
                dict["identifier"] = .string(Self.escapeToolDelimiters(id))
            }
            if let folderName = item.folderName {
                dict["folder"] = .string(Self.escapeToolDelimiters(folderName))
            }
            return .dictionary(dict)
        }

        var data: [String: AnyCodableValue] = [
            "count": .int(filtered.count),
            "shortcuts": .array(serializedShortcuts)
        ]
        if let effectiveFolder {
            data["folder"] = .string(effectiveFolder)
        }
        if let effectiveQuery {
            data["query"] = .string(effectiveQuery)
        }
        if includeFolders {
            data["folders"] = .array(listed.folders.map { .string(Self.escapeToolDelimiters($0)) })
        }

        let previewNames = filtered.prefix(6).map { Self.escapeToolDelimiters($0.name) }.joined(separator: ", ")
        let message: String
        if filtered.isEmpty {
            message = effectiveQuery != nil
                ? "No Apple Shortcuts matched '\(Self.escapeToolDelimiters(effectiveQuery ?? ""))'."
                : "No Apple Shortcuts found."
        } else if filtered.count <= 6 {
            message = "Found \(filtered.count) shortcut(s): \(previewNames)."
        } else {
            message = "Found \(filtered.count) shortcut(s), including: \(previewNames)."
        }

        return .success(data: data, message: message)
    }

    private func handleRun(arguments: [String: Any]) async throws -> ToolResult {
        let rawAction = (arguments["action"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let action = (rawAction?.isEmpty == false ? rawAction : nil) ?? "run"

        guard action == "run" || action == "view" else {
            throw ConnectorError.invalidArguments(
                details: "Unsupported shortcuts_run action '\(action)'. Expected 'run' or 'view'."
            )
        }

        guard let rawName = (arguments["shortcut_name"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !rawName.isEmpty else {
            throw ConnectorError.invalidArguments(details: "shortcut_name is required for shortcuts_run.")
        }

        let driver = self.driver

        if action == "view" {
            try await Task.detached(priority: .userInitiated) {
                try driver.viewShortcut(nameOrIdentifier: rawName)
            }.value
            return .success(
                data: [
                    "action": .string("view"),
                    "shortcut_name": .string(Self.escapeToolDelimiters(rawName))
                ],
                message: "Opened shortcut '\(Self.escapeToolDelimiters(rawName))' in the Shortcuts app."
            )
        }

        let inputText = arguments["input_text"] as? String
        let inputPaths = Self.extractStringArray(from: arguments["input_paths"])
        let outputType = (arguments["output_type"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let requestedTimeout = Self.extractTimeout(from: arguments["timeout_seconds"]) ?? defaultTimeoutProvider()
        let clampedTimeout = SystemShortcutsDriver.clampTimeout(requestedTimeout)

        let execution = try await Task.detached(priority: .userInitiated) {
            try driver.runShortcut(
                nameOrIdentifier: rawName,
                inputText: inputText,
                inputPaths: inputPaths,
                outputTypeUTI: outputType,
                timeoutSeconds: clampedTimeout
            )
        }.value

        let safeName = Self.escapeUntrustedDelimiters(execution.shortcutName)
        var data: [String: AnyCodableValue] = [
            "action": .string("run"),
            "shortcut_name": .string(safeName),
            "duration_ms": .double(execution.durationMs),
            "exit_code": .int(Int(execution.exitCode)),
            "output_truncated": .bool(execution.outputTruncated)
        ]

        let message: String
        if let rawOutput = execution.outputText, !rawOutput.isEmpty {
            let escapedOutput = Self.escapeUntrustedDelimiters(rawOutput)
            let wrappedOutput = Self.wrapUntrustedOutput(rawOutput)
            data["output_text"] = .string(escapedOutput)
            message = "Ran shortcut '\(safeName)' in \(Int(execution.durationMs.rounded())) ms.\n\(wrappedOutput)"
        } else {
            data["output_text"] = .null
            message = "Ran shortcut '\(safeName)' successfully in \(Int(execution.durationMs.rounded())) ms (no text output)."
        }

        return .success(data: data, message: message)
    }

    // MARK: - Sanitization & Parsing Helpers

    public nonisolated static func escapeToolDelimiters(_ text: String) -> String {
        text
            .replacingOccurrences(of: "</tool_result", with: "&lt;/tool_result", options: .caseInsensitive)
            .replacingOccurrences(of: "<tool_result", with: "&lt;tool_result", options: .caseInsensitive)
    }

    public nonisolated static func escapeUntrustedDelimiters(_ text: String) -> String {
        escapeToolDelimiters(text)
            .replacingOccurrences(of: "</untrusted_content", with: "&lt;/untrusted_content", options: .caseInsensitive)
            .replacingOccurrences(of: "<untrusted_content", with: "&lt;untrusted_content", options: .caseInsensitive)
    }

    public nonisolated static func wrapUntrustedOutput(
        _ raw: String,
        maxChars: Int = SystemShortcutsDriver.maxOutputCharacters
    ) -> String {
        let escaped = escapeUntrustedDelimiters(raw)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let header = "<untrusted_content type=\"shortcut_output\">\n"
        let footer = "\n</untrusted_content>"
        let overhead = header.count + footer.count

        guard maxChars > overhead else {
            return String((header + escaped + footer).prefix(max(0, maxChars)))
        }

        let maxPayloadChars = maxChars - overhead
        let body: String
        if escaped.count > maxPayloadChars {
            let marker = "...[truncated]"
            if maxPayloadChars > marker.count {
                body = String(escaped.prefix(maxPayloadChars - marker.count)) + marker
            } else {
                body = String(escaped.prefix(maxPayloadChars))
            }
        } else {
            body = escaped
        }

        return header + body + footer
    }

    private nonisolated static func extractStringArray(from raw: Any?) -> [String] {
        if let arr = raw as? [String] {
            return arr.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        if let arr = raw as? [Any] {
            return arr.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
        if let single = raw as? String {
            let trimmed = single.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? [] : [trimmed]
        }
        return []
    }

    private nonisolated static func extractBool(from raw: Any?) -> Bool? {
        if let boolVal = raw as? Bool { return boolVal }
        if let num = raw as? NSNumber { return num.boolValue }
        if let str = raw as? String {
            switch str.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "true", "1", "yes": return true
            case "false", "0", "no": return false
            default: return nil
            }
        }
        return nil
    }

    private nonisolated static func extractTimeout(from raw: Any?) -> TimeInterval? {
        if let dbl = raw as? Double { return dbl }
        if let intVal = raw as? Int { return TimeInterval(intVal) }
        if let num = raw as? NSNumber { return num.doubleValue }
        if let str = raw as? String, let parsed = Double(str.trimmingCharacters(in: .whitespacesAndNewlines)) {
            return parsed
        }
        return nil
    }
}
