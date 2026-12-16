//
//  TextInjectionModels.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 14/12/26.
//

import Foundation
import Darwin

/// Strategy used by `TextInjectionProviding` to insert or replace text in the active application.
public nonisolated enum TextInjectionMethod: String, Codable, Sendable, Equatable {
    case accessibilityDirect
    case pasteboardCmdV
}

/// Structured outcome describing a completed text insertion or selection replacement.
public nonisolated struct TextInjectionResult: Codable, Sendable, Equatable {
    public let insertedCharCount: Int
    public let methodUsed: TextInjectionMethod
    public let targetAppName: String?
    public let didRestorePasteboard: Bool
    
    public init(
        insertedCharCount: Int,
        methodUsed: TextInjectionMethod,
        targetAppName: String? = nil,
        didRestorePasteboard: Bool = false
    ) {
        self.insertedCharCount = insertedCharCount
        self.methodUsed = methodUsed
        self.targetAppName = targetAppName
        self.didRestorePasteboard = didRestorePasteboard
    }
}

/// Abstraction over macOS cursor text injection and TCC permission verification for test isolation.
public nonisolated protocol TextInjectionProviding: Sendable {
    func hasInjectionPermission() -> Bool
    func requestInjectionPermission() -> Bool
    func insertText(_ text: String, intoTargetPID pid: pid_t?, appName: String?) async throws -> TextInjectionResult
}

/// Optional extension protocol for injecting rich pasteboard payloads (such as PNG images) via transient `Cmd+V`.
public nonisolated protocol RichPasteboardInjecting: TextInjectionProviding {
    func insertImagePNGData(_ pngData: Data, intoTargetPID pid: pid_t?, appName: String?) async throws -> TextInjectionResult
}
