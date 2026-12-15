# F4 Plan: Notch Live Activities, Media Controls & Fullscreen Auto-Hide

- **Branch**: `feat/f4-notch-live-activities` (branched cleanly off `main` `bed37b7`)
- **Required Skills**:
  - `.agents/skills/macos-media-now-playing/SKILL.md` (`[NEW]`)
  - `.agents/skills/macos-notch-fullscreen/SKILL.md` (`[NEW]`)
  - `.agents/skills/eventkit-calendar/SKILL.md` (updated passive countdown & read-only auth check)
  - `.agents/skills/macos-accessibility-automation/SKILL.md`
  - `.agents/skills/macos-applescript-bridge/SKILL.md`
  - `.agents/skills/groq-tool-orchestration/SKILL.md`
  - `.agents/skills/local-tts-engine/SKILL.md`
  - `.agents/skills/macos-security-tcc/SKILL.md`
  - `swift-test` & `.agents/skills/compact/SKILL.md`

## Phase Checklist & Subagent Owners

1. **Logic & Backend (`logic-backend`)**:
   - `OmniDesk/LiveActivities/LiveActivityModels.swift` (`[NEW]`): `FocusTimerState`, `FocusTimerSnapshot`, `MediaPlaybackState`, `MediaCommand`, `NowPlayingSnapshot`, `UpcomingMeetingSnapshot`, `FullscreenBehaviorMode`, plus `Sendable` test-isolation protocols `SystemMediaControlling`, `FullscreenDetecting`, `EventStoreLiveReading`.
   - `OmniDesk/LiveActivities/FocusTimerManager.swift` (`[NEW]`): Wall-clock deadline countdown timers (no drift), 1Hz tick strictly while `.running`, pause/resume/`+5m`/stop, completion sound + spoken summary callback.
   - `OmniDesk/LiveActivities/MediaPlaybackMonitor.swift` (`[NEW]`): Passive `NSDistributedNotificationCenter` (`com.apple.Music.playerInfo`, `com.spotify.client.PlaybackStateChanged`, `com.apple.iTunes.playerInfo`) + `NSWorkspace.didTerminateApplication` cleanup + CoreAudio `kAudioDevicePropertyDeviceIsRunningSomewhere` listener (`1.5s` debounce, excluding `WakeAcknowledgementPlayer.isAudioOutputPlaying`) + HID media key controls (`NX_KEYTYPE_PLAY/NEXT/PREVIOUS`) & explicit running-app AppleScript sync.
   - `OmniDesk/LiveActivities/CalendarCountdownMonitor.swift` (`[NEW]`): Read-only EventKit auth guard, `EKEventStoreChanged` refresh, non-all-day imminent event tracking + safe `https://` meeting link extraction.
   - `OmniDesk/LiveActivities/FullscreenSpaceMonitor.swift` (`[NEW]`): `SystemFullscreenDetector` combining presentation options + `AXFullScreen` + notch-aware `CGWindowListCopyWindowInfo` coordinate normalization, debounced `0.35s` off Space/app notifications.
   - `OmniDesk/LiveActivities/LiveActivitiesConnector.swift` (`[NEW]`): `com.omnidesk.live_activities` (`live_activity_status`, `live_activity_timer_start`, `live_activity_timer_control`, `live_activity_media_control`).
   - `ActionRouters/ActionHandler.swift`: Register `LiveActivitiesConnector()`.
   - `Services/Safety/SafetyPolicyGate.swift`: Add `autoApproveLiveActivityTools` (default `true`) and clean human descriptions for `live_activity_*`.
   - `Controllers/DynamicIslandPanelController.swift`: Preserve idle `targetCollapsedSize(on:)`, add clamped `collapsedWingWidth`, full `FullscreenBehaviorMode` auto-hide & summon override (`setExpanded(.pinned)`, wake word, safety requests).
   - `ViewModels/MainViewModel.swift` & `OmniDesk/Agent/AgentOrchestrator.swift`: Wire monitors, F4 UserDefaults prefs (`enableNotchLiveActivities`, `showCollapsedNotchWings`, `calendarLeadMinutes`), wing calculation, timer TTS summary, and terse system prompt guidance for timers/media.
2. **UI/UX (`ui`)**:
   - `Views/DynamicIslandContainerView.swift`: Add symmetrical collapsed notch wings (preserving stealth center notch cutout when idle or flanking center notch cutout when active), compact non-notch active pill width, single sleek expanded `liveActivityStrip` (Timer / Media / Upcoming Meeting controls), and `AgentToolTraceStrip` labels (`Media`, `Timer`, `Activity`).
   - `Views/DashboardView.swift`: Add `"NOTCH LIVE ACTIVITIES & FULLSCREEN"` Settings card (`enableNotchLiveActivities`, `showCollapsedNotchWings`, `fullscreenBehavior`, `calendarLeadMinutes`, `autoApproveLiveActivityTools`, quick `"25m Focus"` & `"Sync Media"` actions), keeping Settings frame bounds & theme sync untouched.
3. **Testing (`testing`)**:
   - `OmniDeskTests/LiveActivitiesAndFullscreenTests.swift` (`[NEW]`): Deterministic Swift Testing suite with mocked providers + full `xcodebuild -project OmniDesk.xcodeproj -scheme OmniDesk -destination 'platform=macOS' clean test -only-testing:OmniDeskTests`.
4. **Docs & GitHub (`github`)**:
   - Phase-wise Conventional Commits on `feat/f4-notch-live-activities`, update `README.md` + `walkthrough.md`, secret & `git merge-tree` checks, pause before push/PR unless user confirms.
