# UI Bugfix, Modern Design/A11y/Animation Polish & `Critics` Agent Plan

- **Branch**: `feat/f4-notch-live-activities`
- **Artifacts Plan**: [`ui_polish_critics_and_bugfix_plan.md`](file:///Users/dhruvilpatel/.gemini/antigravity-cli/brain/ca7e7831-51b5-4b3c-a8a2-a2db945ba378/ui_polish_critics_and_bugfix_plan.md)

## Execution Phases

1. **Critics Agent & Governance**:
   - `[NEW] .agents/agents/critics.md`: Grounded read-only Principal Engineering & Apple HIG/WCAG Critic with strict anti-hallucination citations (`file:line` + `search_web` external URLs) and constructive severity tiers.
   - `[MODIFY] AGENTS.md`: Add **Critics** to Section 4 Team Roster and Section 5 Pipeline.
2. **Panel Auto-Sizing & Accessibility Tokens**:
   - `[MODIFY] Controllers/DynamicIslandPanelController.swift`: Disable conflicting `NSHostingView.sizingOptions`, atomically cancel stale resize animations before frame updates, widen notched expanded HUD cleanly (`>= 508pt`), preserve all idle & clamping invariants, honor `accessibilityDisplayShouldReduceMotion`.
   - `[MODIFY] Utilities/DesignTokens.swift`: Add `accessibilityReduceTransparency` solid fallback in `VisualEffectBlur`, `accessibilityIncreaseContrast` border boosts in `MinimalCardModifier`, shared tactile/accessible button styles (`OmniCapsuleButtonStyle`, `OmniCircleIconButtonStyle`), and continuous `KeyboardShortcutBadge`.
3. **Full-App UI Bug Fixes, Modern Animations & Accessibility (`ui`)**:
   - `[MODIFY] Views/DynamicIslandContainerView.swift`: Fix top/bottom clipping (`IslandHeightPreferenceKey` bidirectional shrink/grow, top-pinned measurement + overflow `ScrollView`, specular hairline highlight, `reduceMotion`, `increaseContrast`, `reduceTransparency`, `numericText()`, `symbolEffect(.pulse)`, full VoiceOver & keyboard accessibility).
   - `[MODIFY] Views/DashboardView.swift`: Route gear button to `SettingsWindowController.shared.show()`, replace stale hardcoded `"qwen-3.8-27b"` badge with `GroqToolTransport.defaultPrimaryModel`, add Dashboard Live Activity banner & accessibility polish across Dashboard + SettingsView.
   - `[MODIFY] Views/VoiceView.swift`, `Views/TaskListView.swift`, `Views/ActionConfirmationModalView.swift`: Dynamic LLM model readout, `.accessibilityHidden(true)` decorative waveforms + `reduceMotion`, non-hover-trapped accessible task delete button + `numericText()` counter, modal accessibility traits & contrast-aware badges.
4. **Live `Critics` Agent Review Pass (`critics`)**:
   - Invoke `Critics` against our complete UI/backend diff (`git diff`) + `search_web` HIG/WCAG checks; resolve all verified `[BLOCKER]` and valid `[WARNING]` items.
5. **QA & Regression Tests (`testing`)**:
   - Update `OmniDeskTests/LiveActivitiesAndFullscreenTests.swift` / `AudioStabilityAndLifecycleTests.swift` with panel shrink/grow, `sizingOptions`, and modern accessibility view instantiation coverage.
   - Verify clean `xcodebuild -project OmniDesk.xcodeproj -scheme OmniDesk -destination 'platform=macOS' clean test -only-testing:OmniDeskTests`.
