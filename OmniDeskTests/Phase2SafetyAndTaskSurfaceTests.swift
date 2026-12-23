//
//  Phase2SafetyAndTaskSurfaceTests.swift
//  OmniDeskTests
//
//  Created by Dhruvil Patel on 23/12/26.
//

import AppKit
import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import OmniDesk

private final class SafetyModalStubConnector: @unchecked Sendable, Connector {
    let id = "com.omnidesk.test.mail"
    let displayName = "Test Mail"
    let connectorDescription = "Stub connector for ActionConfirmationModalView tests"
    let tools: [ToolDefinition] = []

    func checkPermissionState() async -> ConnectorPermissionStatus {
        .authorized
    }

    func requestPermissions() async -> Bool {
        true
    }

    func execute(toolName: String, arguments: [String: Any]) async throws -> ToolResult {
        .success()
    }
}

@Suite("Phase 2 Safety Modal & Task Surface", .serialized)
@MainActor
struct Phase2SafetyAndTaskSurfaceTests {

    @Test("SafetyAuthorizationMetrics formats risk badges, symbols, and sorted parameter rows cleanly")
    func testSafetyAuthorizationMetrics() {
        let levels: [ActionRiskLevel] = [.destructiveOrOutbound, .reversibleWrite, .safeReadOnly]
        let badges = levels.map { SafetyAuthorizationMetrics.riskBadgeTitle(for: $0) }
        let symbols = levels.map { SafetyAuthorizationMetrics.riskSymbolName(for: $0) }
        let descriptions = levels.map { SafetyAuthorizationMetrics.riskAccessibilityDescription(for: $0) }

        #expect(Set(badges).count == 3)
        #expect(Set(symbols).count == 3)
        #expect(Set(descriptions).count == 3)
        #expect(badges.allSatisfy { !$0.isEmpty })
        #expect(symbols.allSatisfy { !$0.isEmpty })
        #expect(descriptions.allSatisfy { !$0.isEmpty })

        #expect(SafetyAuthorizationMetrics.formattedParameters(from: [:]).isEmpty)

        let rows = SafetyAuthorizationMetrics.formattedParameters(from: [
            "subject": "Quarterly\nReview",
            "recipient": "team@example.com",
            "body": "   "
        ])
        #expect(rows.map(\.key) == ["body", "recipient", "subject"])
        #expect(rows[0].valueText == "(empty)")
        #expect(rows[1].valueText == "team@example.com")
        #expect(rows[2].valueText == "Quarterly Review")
    }

    @Test("SafetyAuthorizationDialogContent hosts across all risk tiers in Dark and Light modes")
    func testSafetyAuthorizationDialogContentHosting() {
        let sampleRows = [
            SafetyAuthorizationParameterRow(key: "recipient", valueText: "team@example.com"),
            SafetyAuthorizationParameterRow(key: "subject", valueText: "Architecture Sync")
        ]

        for level in [ActionRiskLevel.destructiveOrOutbound, .reversibleWrite, .safeReadOnly] {
            for scheme in [ColorScheme.dark, .light] {
                let host = NSHostingView(
                    rootView: SafetyAuthorizationDialogContent(
                        toolName: "mail_send_message",
                        connectorId: "com.omnidesk.mail",
                        riskLevel: level,
                        descriptionText: "Send an email message to team@example.com",
                        parameters: sampleRows,
                        timeoutRemaining: 45,
                        onReject: {},
                        onApprove: {}
                    )
                    .environment(\.colorScheme, scheme)
                )
                host.layoutSubtreeIfNeeded()
                #expect(host.fittingSize.width >= 420)
                #expect(host.fittingSize.width <= 540)
                #expect(host.fittingSize.height > 180)
            }
        }
    }

    @Test("ActionConfirmationModalView integrates cleanly with an isolated SafetyPolicyGate request and rejection flow")
    func testActionConfirmationModalViewIsolatedGateFlow() async {
        let isolatedGate = SafetyPolicyGate()
        isolatedGate.defaultTimeoutSeconds = 30

        let idleHost = NSHostingView(
            rootView: ActionConfirmationModalView(policyGate: isolatedGate)
                .frame(width: 560, height: 480)
        )
        idleHost.layoutSubtreeIfNeeded()
        #expect(isolatedGate.activeRequest == nil)

        let connector = SafetyModalStubConnector()
        let tool = ToolDefinition(
            name: "mail_send_message",
            description: "Send an email externally",
            riskLevel: .destructiveOrOutbound,
            parameters: ToolParameterSchema(
                description: "Mail send parameters",
                properties: [
                    "recipient": ToolProperty(type: "string", description: "Recipient email", items: nil)
                ],
                required: ["recipient"]
            )
        )

        let decisionTask = Task { @MainActor in
            await isolatedGate.evaluatePolicyWithDecision(
                connector: connector,
                tool: tool,
                arguments: ["recipient": "lead@example.com", "subject": "Status Update"]
            )
        }

        // Yield cleanly on MainActor until promptUserConfirmation sets activeRequest
        for _ in 0..<25 where isolatedGate.activeRequest == nil {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(10))
        }
        defer {
            if isolatedGate.activeRequest != nil {
                isolatedGate.rejectActiveRequest()
            }
        }

        #expect(isolatedGate.activeRequest != nil)

        for scheme in [ColorScheme.dark, .light] {
            let modalHost = NSHostingView(
                rootView: ActionConfirmationModalView(policyGate: isolatedGate)
                    .frame(width: 560, height: 480)
                    .environment(\.colorScheme, scheme)
            )
            modalHost.layoutSubtreeIfNeeded()
            #expect(modalHost.fittingSize.width > 0)
            #expect(modalHost.fittingSize.height >= 480)
        }

        isolatedGate.rejectActiveRequest()
        let decision = await decisionTask.value
        #expect(decision.status == .userRejected)
        #expect(isolatedGate.activeRequest == nil)
    }

    @Test("TaskListView hosts empty, scheduled, and completed states across Dark and Light modes without clipping")
    func testTaskListViewStatesAcrossSchemes() {
        let tasksDefaultsKey = "omni_saved_tasks_v1"
        let previousSavedTasks = UserDefaults.standard.object(forKey: tasksDefaultsKey)
        defer {
            if let previousSavedTasks {
                UserDefaults.standard.set(previousSavedTasks, forKey: tasksDefaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: tasksDefaultsKey)
            }
        }

        let isolatedViewModel = MainViewModel()
        isolatedViewModel.tasks = []

        for scheme in [ColorScheme.dark, .light] {
            let emptyHost = NSHostingView(
                rootView: TaskListView(viewModel: isolatedViewModel)
                    .frame(width: 540)
                    .environment(\.colorScheme, scheme)
            )
            emptyHost.layoutSubtreeIfNeeded()
            #expect(emptyHost.fittingSize.width <= 540)
            #expect(emptyHost.fittingSize.height > 120)
        }

        isolatedViewModel.tasks = [
            TodoTask(
                title: "Review Liquid Titanium accessibility audit",
                date: "2026-12-23",
                time: "14:30",
                isCompleted: false
            ),
            TodoTask(
                title: "Publish release notes draft",
                date: "2026-12-23",
                isCompleted: true
            )
        ]

        for scheme in [ColorScheme.dark, .light] {
            let populatedHost = NSHostingView(
                rootView: TaskListView(viewModel: isolatedViewModel)
                    .frame(width: 540)
                    .environment(\.colorScheme, scheme)
            )
            populatedHost.layoutSubtreeIfNeeded()
            #expect(populatedHost.fittingSize.width <= 540)
            #expect(populatedHost.fittingSize.height > 160)
        }
    }
}
