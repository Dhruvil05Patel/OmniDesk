//
//  GmailConnector.swift
//  OmniDesk
//
//  Created by Dhruvil Patel on 17/12/26.
//

import Foundation

/// Native Gmail REST + OAuth 2.0 PKCE Connector (`com.omnidesk.gmail`) enforcing Keychain tokens,
/// offline lock checks, prompt-injection wrapping, and `SafetyPolicyGate` outbound confirmation.
public final class GmailConnector: Connector, @unchecked Sendable {

    public static let connectorId = "com.omnidesk.gmail"

    public let id: String = GmailConnector.connectorId
    public let displayName: String = "Gmail (OAuth PKCE)"
    public let connectorDescription: String = "Search Gmail threads, read messages, create drafts, and send confirmed emails via Gmail API."

    private let gmailService: GmailService

    public init(gmailService: GmailService = .shared) {
        self.gmailService = gmailService
    }

    public var tools: [ToolDefinition] {
        [
            ToolDefinition(
                name: "gmail_search_messages",
                description: "Searches Gmail messages using Gmail search syntax (e.g. 'from:alex is:unread').",
                riskLevel: .safeReadOnly,
                parameters: ToolParameterSchema(
                    description: "Gmail search filters",
                    properties: [
                        "query": ToolProperty(type: "string", description: "Gmail search query string"),
                        "limit": ToolProperty(type: "integer", description: "Maximum messages to return (default 5)")
                    ],
                    required: ["query"]
                )
            ),
            ToolDefinition(
                name: "gmail_read_message",
                description: "Reads the decoded subject, sender, and body of a specific Gmail message by ID.",
                riskLevel: .safeReadOnly,
                parameters: ToolParameterSchema(
                    description: "Message lookup",
                    properties: [
                        "message_id": ToolProperty(type: "string", description: "Gmail message identifier from search results")
                    ],
                    required: ["message_id"]
                )
            ),
            ToolDefinition(
                name: "gmail_create_draft",
                description: "Creates an unsent email draft in the connected Gmail account.",
                riskLevel: .reversibleWrite,
                parameters: ToolParameterSchema(
                    description: "Draft email payload",
                    properties: [
                        "recipient": ToolProperty(type: "string", description: "Recipient email address"),
                        "subject": ToolProperty(type: "string", description: "Email subject line"),
                        "body": ToolProperty(type: "string", description: "Plain text body content")
                    ],
                    required: ["recipient", "subject", "body"]
                )
            ),
            ToolDefinition(
                name: "gmail_send_message",
                description: "Sends an outbound email directly via the connected Gmail account (always requires user confirmation).",
                riskLevel: .destructiveOrOutbound,
                parameters: ToolParameterSchema(
                    description: "Outbound email payload",
                    properties: [
                        "recipient": ToolProperty(type: "string", description: "Recipient email address"),
                        "subject": ToolProperty(type: "string", description: "Email subject line"),
                        "body": ToolProperty(type: "string", description: "Plain text body content")
                    ],
                    required: ["recipient", "subject", "body"]
                )
            )
        ]
    }

    public func checkPermissionState() async -> ConnectorPermissionStatus {
        gmailService.hasConnectedAccount() ? .authorized : .notDetermined
    }

    public func requestPermissions() async -> Bool {
        if gmailService.hasConnectedAccount() {
            return true
        }
        return (try? await gmailService.connectAccount()) != nil
    }

    public func execute(toolName: String, arguments: [String: Any]) async throws -> ToolResult {
        switch toolName {
        case "gmail_search_messages":
            let query = (arguments["query"] as? String) ?? ""
            let limit = (arguments["limit"] as? Int) ?? 5
            let matches = try await gmailService.searchMessages(query: query, maxResults: limit)
            let formatted = matches.map { item -> [String: Any] in
                [
                    "id": item.id,
                    "subject": GmailService.wrapUntrustedEmailContent(item.subject, maxChars: 240),
                    "from": GmailService.wrapUntrustedEmailContent(item.from, maxChars: 160),
                    "date": item.dateString,
                    "snippet": GmailService.wrapUntrustedEmailContent(item.snippet, maxChars: 400)
                ]
            }
            return ToolResult.success(
                data: [
                    "count": AnyCodableValue(matches.count),
                    "messages": AnyCodableValue(formatted)
                ],
                message: "Found \(matches.count) Gmail message(s)."
            )

        case "gmail_read_message":
            guard let messageId = arguments["message_id"] as? String,
                  !messageId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ConnectorError.invalidArguments(details: "Parameter 'message_id' is required.")
            }
            let message = try await gmailService.readMessage(id: messageId)
            return ToolResult.success(
                data: [
                    "id": AnyCodableValue(message.id),
                    "from": AnyCodableValue(GmailService.wrapUntrustedEmailContent(message.from, maxChars: 200)),
                    "subject": AnyCodableValue(GmailService.wrapUntrustedEmailContent(message.subject, maxChars: 300)),
                    "date": AnyCodableValue(message.dateString),
                    "body": AnyCodableValue(GmailService.wrapUntrustedEmailContent(message.bodyText ?? message.snippet))
                ],
                message: "Loaded Gmail message '\(message.id)'."
            )

        case "gmail_create_draft":
            guard let recipient = arguments["recipient"] as? String,
                  let subject = arguments["subject"] as? String,
                  let body = arguments["body"] as? String else {
                throw ConnectorError.invalidArguments(details: "Parameters 'recipient', 'subject', and 'body' are required.")
            }
            let result = try await gmailService.createDraft(to: recipient, subject: subject, body: body)
            return ToolResult.success(
                data: ["draft_id": AnyCodableValue(result.draftId)],
                message: "Created Gmail draft to \(recipient)."
            )

        case "gmail_send_message":
            guard let recipient = arguments["recipient"] as? String,
                  let subject = arguments["subject"] as? String,
                  let body = arguments["body"] as? String else {
                throw ConnectorError.invalidArguments(details: "Parameters 'recipient', 'subject', and 'body' are required.")
            }
            let result = try await gmailService.sendMessage(to: recipient, subject: subject, body: body)
            return ToolResult.success(
                data: ["message_id": AnyCodableValue(result.messageId)],
                message: "Sent Gmail message to \(recipient)."
            )

        default:
            throw ConnectorError.targetNotFound(identifier: "Tool '\(toolName)' not found on \(displayName).")
        }
    }
}
