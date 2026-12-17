//
//  GroqOrpheusTTSService.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 14/12/26.
//

import Foundation

/// Typed errors emitted by `GroqOrpheusTTSService` for graceful fallback handling.
public nonisolated enum OrpheusTTSError: Error, LocalizedError, Equatable, Sendable {
    case missingAPIKey
    case termsAcceptanceRequired(String)
    case httpError(Int, String)
    case invalidAudioResponse
    
    public var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "GROQ_API_KEY is missing."
        case .termsAcceptanceRequired(let message):
            return message
        case .httpError(let statusCode, let message):
            return "Groq Orpheus HTTP \(statusCode): \(message)"
        case .invalidAudioResponse:
            return "Groq Orpheus returned empty or invalid audio data."
        }
    }
}

/// Abstraction over expressive Orpheus cloud speech synthesis for unit test isolation.
public nonisolated protocol OrpheusSpeechProviding: Sendable {
    func synthesizeSpeech(text: String, voice: String) async throws -> Data
}

/// Calls Groq's `canopylabs/orpheus-v1-english` neural TTS endpoint (`response_format: "wav"`).
public nonisolated final class GroqOrpheusTTSService: OrpheusSpeechProviding, @unchecked Sendable {
    
    public static let defaultEndpointString = "https://api.groq.com/openai/v1/audio/speech"
    public static let modelName = "canopylabs/orpheus-v1-english"
    public static let defaultVoice = "troy"
    public static let maxInputChars = 195
    public static let termsConsoleURL = URL(string: "https://console.groq.com/playground?model=canopylabs%2Forpheus-v1-english")
    
    private let endpointURL: URL?
    private let session: URLSession
    private let apiKeyProvider: @Sendable () -> String?
    
    public init(
        endpointURL: URL? = URL(string: GroqOrpheusTTSService.defaultEndpointString),
        session: URLSession = .shared,
        apiKeyProvider: (@Sendable () -> String?)? = nil
    ) {
        self.endpointURL = endpointURL
        self.session = session
        self.apiKeyProvider = apiKeyProvider ?? { SystemProviderKeychainStore.shared.resolveCredential(for: .groq) }
    }
    
    /// Synthesizes natural-sounding WAV speech bytes capped at 195 characters for Orpheus compatibility.
    public func synthesizeSpeech(text: String, voice: String = GroqOrpheusTTSService.defaultVoice) async throws -> Data {
        let boundedInput = Self.truncateForOrpheus(text, maxChars: Self.maxInputChars)
        guard !boundedInput.isEmpty else {
            throw OrpheusTTSError.invalidAudioResponse
        }
        
        guard let apiKey = apiKeyProvider()?.trimmingCharacters(in: .whitespacesAndNewlines),
              !apiKey.isEmpty else {
            throw OrpheusTTSError.missingAPIKey
        }
        
        guard let url = endpointURL ?? URL(string: Self.defaultEndpointString) else {
            throw OrpheusTTSError.httpError(0, "Invalid Groq Orpheus endpoint URL.")
        }
        
        let trimmedVoice = voice.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let resolvedVoice = trimmedVoice.isEmpty ? Self.defaultVoice : trimmedVoice
        
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 4.5
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("OmniDesk/1.0", forHTTPHeaderField: "User-Agent")
        
        let body: [String: Any] = [
            "model": Self.modelName,
            "voice": resolvedVoice,
            "input": boundedInput,
            "response_format": "wav"
        ]
        
        guard JSONSerialization.isValidJSONObject(body),
              let httpBody = try? JSONSerialization.data(withJSONObject: body) else {
            throw OrpheusTTSError.invalidAudioResponse
        }
        request.httpBody = httpBody
        
        let (data, response) = try await session.data(for: request)
        
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            let rawBody = String(data: data, encoding: .utf8) ?? ""
            let parsedMessage = Self.extractErrorMessage(from: data) ?? rawBody
            
            if http.statusCode == 400 && Self.isTermsAcceptanceError(rawBody: rawBody, parsedMessage: parsedMessage) {
                throw OrpheusTTSError.termsAcceptanceRequired(parsedMessage)
            }
            throw OrpheusTTSError.httpError(http.statusCode, parsedMessage)
        }
        
        guard Self.isValidAudioData(data) else {
            throw OrpheusTTSError.invalidAudioResponse
        }
        
        return data
    }
    
    /// Cleanly bounds spoken utterance length within Orpheus's per-request character ceiling.
    public static func truncateForOrpheus(_ text: String, maxChars: Int = 195) -> String {
        let collapsed = text
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        
        guard maxChars > 0 else { return "" }
        guard collapsed.count > maxChars else { return collapsed }
        
        let prefixSlice = String(collapsed.prefix(maxChars))
        if let lastSentenceEnd = prefixSlice.lastIndex(where: { $0 == "." || $0 == "!" || $0 == "?" }) {
            let candidate = String(prefixSlice[...lastSentenceEnd]).trimmingCharacters(in: .whitespaces)
            if candidate.count >= 20 {
                return candidate
            }
        }
        
        if let lastSpace = prefixSlice.lastIndex(of: " "),
           prefixSlice.distance(from: prefixSlice.startIndex, to: lastSpace) > maxChars / 2 {
            return String(prefixSlice[..<lastSpace]).trimmingCharacters(in: .whitespaces)
        }
        
        return prefixSlice
    }
    
    /// Verifies that the HTTP payload looks like non-empty WAV/audio data rather than an error body.
    public static func isValidAudioData(_ data: Data) -> Bool {
        guard data.count >= 12 else { return false }
        if let firstByte = data.first,
           firstByte == UInt8(ascii: "{") || firstByte == UInt8(ascii: "[") || firstByte == UInt8(ascii: "<") {
            return false
        }
        if let header = String(data: data.prefix(4), encoding: .ascii) {
            return header == "RIFF" || header == "caff" || header == "OggS" || header == "fLaC"
        }
        return false
    }
    
    private static func isTermsAcceptanceError(rawBody: String, parsedMessage: String) -> Bool {
        let combined = "\(rawBody) \(parsedMessage)"
        return combined.localizedCaseInsensitiveContains("terms acceptance")
            || combined.localizedCaseInsensitiveContains("requires terms")
            || combined.localizedCaseInsensitiveContains("model_terms_required")
            || combined.localizedCaseInsensitiveContains("accept terms")
    }
    
    private static func extractErrorMessage(from data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let errorDict = json["error"] as? [String: Any],
              let message = errorDict["message"] as? String else {
            return nil
        }
        return message.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
