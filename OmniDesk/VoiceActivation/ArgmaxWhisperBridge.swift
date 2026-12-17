//
//  ArgmaxWhisperBridge.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 17/12/26.
//

import Foundation
import class WhisperKit.WhisperKit
import struct WhisperKit.DecodingOptions
import class WhisperKit.TranscriptionResult

/// Isolates Argmax `WhisperKit` module symbols (`WhisperKit`, `WhisperKitConfig`) from OmniDesk's own `WhisperKitConfig` struct.
internal nonisolated final class ArgmaxWhisperPipelineSession: @unchecked Sendable {
    private let pipeline: WhisperKit

    init(pipeline: WhisperKit) {
        self.pipeline = pipeline
    }

    static func downloadModel(
        variant: String,
        downloadBase: URL,
        progressHandler: @escaping @Sendable (Double) -> Void
    ) async throws -> URL {
        try await WhisperKit.download(
            variant: variant,
            downloadBase: downloadBase,
            progressCallback: { progress in
                progressHandler(progress.fractionCompleted)
            }
        )
    }

    static func loadPipeline(
        variant: String,
        downloadBase: URL,
        modelFolder: URL
    ) async throws -> ArgmaxWhisperPipelineSession {
        let instance = try await WhisperKit(
            model: variant,
            downloadBase: downloadBase,
            modelFolder: modelFolder.path,
            verbose: false,
            prewarm: true,
            load: true,
            download: false
        )
        return ArgmaxWhisperPipelineSession(pipeline: instance)
    }

    func transcribe(
        audioSamples: [Float],
        language: String?,
        temperature: Float
    ) async throws -> String {
        let decodeOptions = DecodingOptions(
            verbose: false,
            task: .transcribe,
            language: language,
            temperature: temperature,
            usePrefillPrompt: language != nil,
            detectLanguage: language == nil,
            skipSpecialTokens: true,
            withoutTimestamps: true
        )
        let results: [TranscriptionResult] = try await pipeline.transcribe(
            audioArray: audioSamples,
            decodeOptions: decodeOptions
        )
        return results
            .map(\.text)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func clearState() {
        pipeline.clearState()
    }
}
