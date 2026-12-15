# F3 Plan: Cursor-Anywhere Dictation, Inline Rewrite & Natural Human TTS

- **Branch**: `feat/f3-cursor-dictation` (branched cleanly off `main` `484625d`)
- **Required Skills**:
  - `.agents/skills/macos-text-injection/SKILL.md` (`[NEW]`)
  - `.agents/skills/local-tts-engine/SKILL.md` (updated for Orpheus + Apple `.premium`/`.enhanced` auto-ranking)
  - `.agents/skills/macos-accessibility-automation/SKILL.md`
  - `.agents/skills/macos-screen-ocr-vision/SKILL.md`
  - `.agents/skills/audio-stability-debugging/SKILL.md`
  - `.agents/skills/groq-tool-orchestration/SKILL.md`
  - `swift-test` & `.agents/skills/compact/SKILL.md`

## Phase Checklist & Subagent Owners

1. **Logic & Backend (`logic-backend`)**:
   - **Track A — Cursor Dictation & Inline Rewrite (`OmniDesk/TextInjection/`)**:
     - `TextInjectionModels.swift`: `TextInjectionMethod`, `TextInjectionResult`, `TextInjectionProviding` (`Sendable`).
     - `TextInjectionConnector.swift`: `SystemTextInjector` (target PID reactivation -> `kAXSelectedTextAttribute` if settable -> multi-UTI `NSPasteboard` save/restore + `CGEvent` `Cmd+V` with `250ms` async restore guard) + `TextInjectionConnector` (`com.omnidesk.text`: `text_insert_at_cursor`, `text_replace_selection`, `.reversibleWrite`).
     - `DictationTransformService.swift`: Clean speech disfluencies (`cleanDictation`) & rewrite selected text (`rewriteSelectedText`) using Groq model fallback chain (`qwen/qwen3.8-27b` -> `openai/gpt-oss-120b` -> `openai/gpt-oss-20b`), `<think>` stripping, and offline raw-text fallback.
     - `ActionHandler.swift`: Register `TextInjectionConnector()`.
     - `SafetyPolicyGate.swift`: Add clear previews in `formatActionDescription` for `text_insert_at_cursor` and `text_replace_selection`, plus optional `autoApproveCursorDictation: Bool` toggle for fast dictation mode while keeping `text_replace_selection` gated unless session-whitelisted.
     - `Utilities/GlobalHotKeyManager.swift` & `App/OmniDeskApp.swift`: Add `⌥⇧D` (`registerDictationHotKey`, ID `4`) and `⌥⇧R` (`registerRewriteHotKey`, ID `5`).
     - `ViewModels/MainViewModel.swift`: Track capture mode (`.assistantCommand`, `.cursorDictation(targetPID:targetAppName:)`, `.selectionRewrite(...)`), `startCursorDictation()`, `triggerSelectionRewrite(instruction:)`, clean post-dictation injection, and PostEvent/Accessibility permission status helpers.
   - **Track B — Human-Sounding Voice Upgrade**:
     - `OmniDesk/VoiceActivation/GroqOrpheusTTSService.swift`: Expressive Groq Orpheus (`canopylabs/orpheus-v1-english`, personas `troy`/`diana`/`hannah`/`autumn`/`austin`/`daniel`, `wav`, `<= 195` chars), detecting `HTTP 400` terms acceptance gracefully (`requiresTermsAcceptance` state without spamming errors).
     - `OmniDesk/VoiceActivation/TTSVoiceConfig.swift`: Add `TTSProviderMode` (`.auto`, `.groqOrpheus`, `.appleSystem`), `orpheusVoiceName` (default `"troy"`), `speechRate` default `0.50`, `UserDefaults` persistence.
     - `OmniDesk/VoiceActivation/WakeAcknowledgementPlayer.swift`: Add `bestLocalNaturalVoice()` ranking `.premium` -> `.enhanced` (`com.apple.siri.natural.*`) -> non-novelty standard; filter novelty robotic voices in `fetchAvailableVoices()`; synthesize via `GroqOrpheusTTSService` -> `AVAudioPlayer` under `isAudioOutputPlaying` + `500ms` cooldown lock, with instant `<5ms` Apple Natural Voice fallback and `previewCurrentVoice()` helper.
2. **UI/UX (`ui`)**:
   - `Views/DynamicIslandContainerView.swift`: Add `"Dictate (⌥⇧D)"` pill in `contextControlsBar`, dictating target indicator (`"Dictating -> <App>"`), `"Text"` trace pill for `text_*` tools.
   - `Views/DashboardView.swift`: Upgrade `Audio & Voice Output (TTS)` section in `SettingsView` with Voice Engine Picker (`Auto`, `Groq Orpheus`, `Apple Natural`), Orpheus Persona Picker, `"Test Voice"` preview button, 1-click Groq Orpheus Terms link (shown if needed), sorted Apple Voice Picker (Premium -> Enhanced -> Standard), `"Download Premium Apple Voices..."` link to *Spoken Content*, and Cursor Dictation settings (`autoApproveCursorDictation` toggle + `⌥⇧D` / `⌥⇧R` hints). Keep Settings height & Light/Dark sync untouched.
3. **Testing (`testing`)**:
   - `OmniDeskTests/TextInjectionAndHumanVoiceTests.swift`: Mock tests for AX direct injection, multi-UTI `NSPasteboard` restore + user-copy non-clobber guard, TCC denied errors, `DictationTransformService`, `ActionHandler`/`MCPBridge` registration, `SafetyPolicyGate`, `TTSVoiceConfig`, `bestLocalNaturalVoice()` novelty exclusion, `GroqOrpheusTTSService` terms detection + WAV playback fallback, and full `clean test -only-testing:OmniDeskTests`.
4. **GitHub (`github`)**:
   - Phase-wise Conventional Commits on `feat/f3-cursor-dictation`, secret/conflict checks, walkthrough update, pause before push/PR unless user confirms.
