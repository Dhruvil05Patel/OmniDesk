---
name: local-tts-engine
description: Guides instant-latency audio acknowledgement playback via AVAudioPlayer and on-device natural text-to-speech synthesis using Apple AVSpeechSynthesizer and local neural models with acoustic echo-cancellation locks.
---

# Local TTS Engine Skill

Provides architectural patterns and Swift implementations for instant voice feedback and dynamic spoken responses in OmniDesk.

## 1. Dual-Tier Hybrid Architecture
To achieve instantaneous response times without synthesis delay:

1. **Tier 1 (Instant Wake Acknowledgement)**:
   - Use pre-rendered, lossless 16-bit 48kHz audio clips (WAV/CAF) bundled in the app bundle.
   - Phrases: *"Yes boss"*, *"Listening"*, *"Right here"*, *"On it"*.
   - Playback via `AVAudioPlayer` or `AVAudioPlayerNode`:
     - Latency: < 10ms.
     - 0% CPU synthesis overhead.
     - 100% natural, human studio fidelity.
2. **Tier 2 (Human-Sounding Dynamic Responses — Hybrid Architecture)**:
   - **Primary Cloud Neural Voice (`GroqOrpheusTTSService`)**: Uses Groq's `canopylabs/orpheus-v1-english` (`https://api.groq.com/openai/v1/audio/speech`, personas: `troy`, `diana`, `hannah`, `autumn`, `austin`, `daniel`, `response_format: "wav"`), capped safely at `<= 195` chars per utterance and played via `AVAudioPlayer` under the exact same `isAudioOutputPlaying` lock + `500ms` cooldown barrier. If Groq returns `HTTP 400` (`requires terms acceptance`) or network/rate error, fall back in `< 5ms` to Tier 2 Local without throwing or silencing feedback.
   - **Enhanced/Premium Local Neural Fallback (`AVSpeechSynthesizer`)**: Never settle for `super-compact` voices (`com.apple.voice.super-compact.*`) when higher quality voices exist:
     - Auto-rank `AVSpeechSynthesisVoice.speechVoices()` by `quality == .premium` → `.enhanced` (including `com.apple.siri.natural.*`) → non-novelty standard voices.
     - Filter novelty robotic voices (`eloquence.*`, `Albert`, `Zarvox`, `Bubbles`, `Bells`, `Trinoids`, `BadNews`, `GoodNews`, `Boing`, `Kathy`, `Ralph`) out of default voice selection & top picker.
     - Surface a 1-click System Settings → Accessibility → Spoken Content link so users can download Apple `Ava (Premium)` / `Zoe (Premium)` offline voices.
   - *(Future Offline Neural Alternative — Wave 3 / F8)*: `Kokoro-82M` via `KokoroSwift` MLX or `FluidInference/kokoro-82m-coreml` (~300–350 MB weights, 1–2.5 GB RAM) for 100% cloud-free studio speech.

## 2. Echo Cancellation & Audio Session Locking
To prevent the assistant's own voice from re-triggering the microphone tap or wake word detector:

```swift
// Lock wake-word detection during playback
WakeWordDetector.shared.isAudioOutputPlaying = true
audioPlayer.play()

// In AVAudioPlayerDelegate / completion:
func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
    // Enforce 500ms refractory cooldown before re-enabling microphone listening
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
        WakeWordDetector.shared.isAudioOutputPlaying = false
    }
}
```

## 3. macOS VoiceProcessingIO Integration
Always set:
```swift
audioEngine.inputNode.isVoiceProcessingEnabled = true
```
This instructs macOS CoreAudio to engage hardware DSP acoustic echo cancellation (AEC), subtracting speaker output from the microphone stream.
