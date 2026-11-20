---
name: audio-stability-debugging
description: Guides debugging and enforcing single-audio-owner topology, hardware CoreAudio sample-rate conversion (48kHz to 16kHz decimation), VoiceProcessingIO acoustic echo cancellation (AEC), and silence timer precision for macOS voice assistants.
---

# Audio Stability & Lifecycle Debugging Skill

This skill documents architectural invariants, common pitfalls, and resolution strategies for CoreAudio, `AVAudioEngine`, background listening, and Swift concurrency in OmniDesk.

## 1. Single Audio Owner Topology

### The Rule
Only **ONE** `AVAudioEngine` and microphone input tap (`inputNode.installTap(onBus: 0, ...)`) may exist per process.
- `VoiceService.shared` is the sole owner of `AVAudioEngine`.
- No SwiftUI View or secondary class may instantiate `VoiceService()` directly.
- Views must bind to `VoiceService.shared` via `@ObservedObject`.

### Failure Mode
Instantiating multiple `VoiceService()` objects causes:
- Audio hardware contention and CoreAudio `-10877` (`kAudioUnitErr_InvalidElement`) errors.
- Split-brain state where the UI listens to an un-started engine while background audio streams to another.

---

## 2. Hardware Sample Rate Decimation (48kHz $\rightarrow$ 16kHz)

### The Rule
Modern Mac microphones operate natively at 44.1 kHz or 48.0 kHz.
Keyword Spotting (KWS) models, `AudioRingBuffer`, and Speech-to-Text models (`WhisperKit`) strictly require **16,000 Hz Float32 linear PCM**.

### Resampling Invariant
Raw hardware audio buffers MUST be decimated or resampled to 16,000 Hz before passing into `AudioRingBuffer` or Whisper model tokenizers:
```swift
let resampled = resampleToTarget(
    rawPtr: channelData,
    count: Int(buffer.frameLength),
    from: recordingFormat.sampleRate,
    to: 16000.0
)
VoiceActivationEngine.shared.ringBuffer.append(samples: resampled)
```
Failure to resample compresses 100ms of real audio into 33ms, down-shifting perceived acoustic frequency by 3 octaves and corrupting wake-word posterior scoring.

---

## 3. Real-Time Tap Invariants
Inside the `installTap` block:
- **Zero Allocations**: Avoid heap allocations (`malloc`, class initializations, array bridging).
- **Zero Locks**: Never call blocking locks (`NSLock`, `pthread_mutex_lock`). Use `os_unfair_lock` only for immediate pointer increments.
- **Zero Actor Hops**: The tap callback runs on a high-priority CoreAudio real-time I/O thread. Do not call `@MainActor` methods directly from the tap.

---

## 4. Wall-Clock Silence Detection
Never increment a silence accumulator by a fixed fraction (e.g. `+= 0.05`) inside polling timers. Different timers fire at different cadences (30 Hz vs 10 Hz), causing artificial acceleration of the silence timeout.
Instead, track the actual wall-clock timestamp of the last detected speech frame:
```swift
if level > speechThreshold {
    lastSpeechDate = Date()
    hasDetectedSpeech = true
}

let silenceDuration = Date().timeIntervalSince(lastSpeechDate)
if hasDetectedSpeech && silenceDuration >= silenceCutoffThreshold {
    concludeCommandRecording()
}
```

---

## 5. MainViewModel Callback Longevity
Never attach singleton callbacks (`VoiceActivationEngine.shared.onCommandCaptured`) inside transient view models.
`MainViewModel` must be a persistent shared singleton (`MainViewModel.shared`) so that opening or closing secondary sheets/windows cannot deallocate the captured `[weak self]` receiver.
