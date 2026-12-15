---
name: macos-media-now-playing
description: Detects active macOS media playback and dispatches universal play/pause/skip controls on macOS 15.4–27+ without internal MediaRemote entitlements or unprompted Automation TCC spam. Use when implementing Now Playing Live Activities, Music/Spotify listeners, CoreAudio output detection, or HID media key synthesis.
---

# macOS Media Now Playing & Control Skill (macOS 15.4–27+)

Provides hardened, zero-private-SPI patterns for observing playback metadata and controlling media players reliably on modern macOS (`15.4` Sequoia through `26` Tahoe / `27`).

## 1. Why Private `MediaRemote` Fails on macOS 15.4+
Starting in macOS 15.4, `mediaremoted` enforces internal Apple entitlements for direct calls to `MRMediaRemoteGetNowPlayingInfo` (`Operation not permitted` / `nil`). Never rely on direct private `MediaRemote.framework` symbols inside OmniDesk.

## 2. Three-Layer Zero-Surprise Media Architecture

### Layer 1: Passive `NSDistributedNotificationCenter` (Zero Permissions)
Observe media player state transitions with zero TCC prompts:
- Apple Music: `com.apple.Music.playerInfo` (and legacy `com.apple.iTunes.playerInfo`)
- Spotify: `com.spotify.client.PlaybackStateChanged`
- Cleanup trigger: Observe `NSWorkspace.shared.notificationCenter` `didTerminateApplicationNotification` so quitting Music or Spotify clears stale Now Playing state immediately.

> [!IMPORTANT]
> Normalize duration keys carefully: Apple Music often sets `"Total Time"` in **milliseconds** (e.g. `214000`), whereas Spotify / other sources may emit `"Duration"` in **seconds** (e.g. `214.0`). Convert values above `36_000` (10 hours in seconds) or explicit `Total Time` ms values consistently into seconds when parsing.

### Layer 2: Event-Driven CoreAudio Output Listener (No Polling)
Use CoreAudio property callbacks on `kAudioHardwarePropertyDefaultOutputDevice` + `kAudioDevicePropertyDeviceIsRunningSomewhere` so browser/video audio (Safari/Chrome YouTube, IINA, VLC, Podcasts) lights up a Live Activity without Automation prompts:
1. Debounce state changes (`~1.5s`) before promoting generic audio so short OS alert dings don't flicker UI wings.
2. Always exclude OmniDesk's own speech playback (`WakeAcknowledgementPlayer.shared.isAudioOutputPlaying`) so TTS acknowledgements don't trigger a false Now Playing indicator.
3. Also re-register when `kAudioHardwarePropertyDefaultOutputDevice` changes (e.g., connecting AirPods).

### Layer 3: Universal HID Media Keys + Running-App AppleScript Sync
- **Universal Controls**: Synthesize `NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: ..., subtype: 8, data1: Int((keyCode << 16) | flags), data2: -1)` where:
  - `NX_KEYTYPE_PLAY = 16`
  - `NX_KEYTYPE_NEXT = 17`
  - `NX_KEYTYPE_PREVIOUS = 18`
  - Down flag = `0xA00`, Up flag = `0xB00`.
  - Check `CGPreflightPostEventAccess()` first so failures fall back gracefully without silently misreporting success.
- **Explicit Running-App Sync**: Only run `NSAppleScript` queries against `com.apple.Music` or `com.spotify.client` **after confirming the app is already present** in `NSWorkspace.shared.runningApplications` (never launch closed apps!) and only upon explicit user sync or tool invocation (`live_activity_media_control` with `"sync_metadata"`).
