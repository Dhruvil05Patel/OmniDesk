# Feature F9 Execution Plan — Bot-Free Meeting Notes, Unified Permissions Hub & Gmail PKCE Connector

- **Branch**: `feat/f9-meeting-notes-permissions-gmail` (branched off `main` `3d7a7bf`)
- **Locked Decisions**: Option 1 Full Gmail PKCE + Keychain REST Connector, confirmation gate on voice/agent recording starts (`autoApproveMeetingTools = false`), immediate start on UI button click, local Application Support archive + 1-click Obsidian/Tasks export.
- **Agents**: `logic-backend` -> `ui` -> `critics` -> `testing` -> `github`
- **Relevant Skills**:
  - `.agents/skills/macos-meeting-audio-notes/SKILL.md`
  - `.agents/skills/macos-tcc-hub-and-gmail-oauth/SKILL.md`
  - `.agents/skills/macos-security-tcc/SKILL.md`
  - `.agents/skills/audio-stability-debugging/SKILL.md`
  - `.agents/skills/local-stt-whisperkit/SKILL.md`
  - `.agents/skills/local-ai-ollama-whisperkit/SKILL.md`
  - `.agents/skills/security-scoped-bookmarks/SKILL.md`
  - `.agents/skills/swift-mcp-engine/SKILL.md`

## Phases
1. **Permissions (`Utilities/Permissions.swift`)**: Non-prompting TCC checks (`AEDeterminePermissionToAutomateTarget`, EventKit, AX/PostEvent, ScreenCapture, Mic, Speech, Bookmarks), `@MainActor PermissionsManager`, `project.pbxproj` Sources link.
2. **Meeting Notes (`OmniDesk/Meetings/`)**: `MeetingNotesModels`, `MeetingAudioCaptureService` (`SCStream` `.audio` + `.microphone`, `16kHz` mono), `MeetingNotesStore`, `MeetingNotesManager` (wake-word suspension/resume, WhisperKit/Apple offline STT, `<untrusted_content type="meeting_transcript">` AI summarization, Obsidian/Task export), `MeetingNotesConnector`.
3. **Gmail (`Services/GmailService.swift`, `OmniDesk/Gmail/`)**: `GmailModels`, `GmailPKCEHelper` + `ASWebAuthenticationSession` + Keychain tokens, Gmail REST v1 client + RFC 2822 base64url encoder, `GmailConnector` (`gmail_search_messages`, `gmail_read_message`, `gmail_create_draft`, `gmail_send_message`), offline lock guard, `Info.plist` (`NSAudioCaptureUsageDescription` + `CFBundleURLTypes`).
4. **UI/UX**: `PermissionsHubSection`, `MeetingNotesSettingsAndHUDViews`, `GmailSettingsSection`, `DynamicIslandContainerView` glowing `● REC MM:SS` wing + expanded controls, `MainViewModel` live-wing reservation & action-item helpers.
5. **Critic & Testing**: Grounded `critics` review -> resolve any findings -> `OmniDeskTests/MeetingNotesPermissionsAndGmailTests.swift` -> `xcodebuild clean test` (`0` failures) -> update `README.md`.
