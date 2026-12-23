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
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    
    public init(policyGate: SafetyPolicyGate) {
        self.policyGate = policyGate
    }
    
    public init() {
        self.policyGate = .shared
    }
    
    public var body: some View {
        if let request = policyGate.activeRequest {
            ZStack {
                // Opaque (under Reduce Transparency) or dimmed backdrop blocking background interactions
                (reduceTransparency ? Color.omniBackground : Color.black.opacity(0.50))
                    .edgesIgnoringSafeArea(.all)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        // Prevent dismissing by tapping outside to enforce explicit choice
                    }
                    .accessibilityHidden(true)
                
                SafetyAuthorizationDialogContent(
                    toolName: request.toolName,
                    connectorId: request.connectorId,
                    riskLevel: request.riskLevel,
                    descriptionText: request.descriptionText,
                    parameters: SafetyAuthorizationMetrics.formattedParameters(from: request.arguments),
                    timeoutRemaining: request.timeoutRemaining > 0 ? request.timeoutRemaining : nil,
                    onReject: {
                        policyGate.rejectActiveRequest()
                    },
                    onApprove: {
                        policyGate.approveActiveRequest()
                    }
                )
                .padding(.horizontal, 24)
                .accessibilityAddTraits(.isModal)
                .accessibilityAction(.escape) {
                    policyGate.rejectActiveRequest()
                }
            }
        }
    }
}
