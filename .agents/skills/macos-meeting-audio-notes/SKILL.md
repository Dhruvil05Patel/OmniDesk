---
name: macos-meeting-audio-notes
description: Guides bot-free local macOS meeting capture using ScreenCaptureKit SCStream (.audio + .microphone), single-owner AVAudioEngine wake-word pause/resume arbitration, 16kHz PCM resampling, visible Notch REC privacy indicators, and prompt-injection-safe Obsidian/Task summarization.
---

# Bot-Free Local Meeting Notes (`ScreenCaptureKit`) Skill

## 1. Dual-Track Capture Without Bots or Audio Faults
- **Capture Topology**: Use `ScreenCaptureKit` (`SCStream`) with:
  - `config.capturesAudio = true` (`SCStreamOutputType.audio` -> `[System Audio]` / remote participants)
  - `config.excludesCurrentProcessAudio = true` (prevents OmniDesk TTS feedback loops)
  - `config.captureMicrophone = true` (`SCStreamOutputType.microphone` -> `[You]`, macOS 15+)
  - Minimal video stream (`config.width = 2`, `config.height = 2`, `config.minimumFrameInterval = CMTime(value: 1, timescale: 1)`) so video overhead is negligible.
- **Single-Owner CoreAudio Arbitration**:
  - `VoiceService.shared` owns `AVAudioEngine`. Before starting `SCStream` with `.microphone`, suspend wake-word listening cleanly (`VoiceActivationEngine.shared.suspendWakeWordForExternalCapture()`) so `VoiceProcessingIO` (`560541551`) / `-10877` contention never occurs, and automatically resume wake-word listening when capture ends.

## 2. 16 kHz Mono Resampling & Chronological Transcription
- Extract PCM frames from `CMSampleBuffer` safely off `@MainActor` on dedicated serial audio/mic `DispatchQueue`s, converting hardware sample rates (`48_000 Hz` / `44_100 Hz`) to `16_000 Hz` mono `Float32` frames using `CommandAudioAccumulator.resample(into:)`.
- Gate chunks via RMS energy threshold (> `0.004`) over bounded windows (e.g. `10s` max per chunk) and serialize STT dispatch cleanly.
- Obey `offlineLocalOnlyMode`: dispatch chunks to local `WhisperKitEngine` (when weights exist) or `SFSpeechRecognizer` with `requiresOnDeviceRecognition = true`.

## 3. Visible Privacy & Indirect Prompt-Injection Defense
- **Zero Stealth Recording**: Always show a live pulsing `● REC MM:SS` wing in the Notch HUD (`DynamicIslandPanelController` + `DynamicIslandContainerView`) whenever recording or paused, even if general Live Activity wings are turned off.
- **Sanitization**: Remote speaker audio comes from untrusted external participants. Always escape embedded closing delimiters and wrap full transcripts inside `<untrusted_content type="meeting_transcript">...</untrusted_content>` before summarizing via `AIProviderRouter`.
- **Gate Controls**: Explicit UI clicks on Record start immediately; AI/voice tool invocations of `meeting_start_recording` route through `SafetyPolicyGate` (`autoApproveMeetingTools`).
