---
name: macos-system-controls
description: Automates macOS 14–27 Appearance (Light/Dark), CoreAudio HAL volume/mute/output switching, HID brightness keys, Wi-Fi (`networksetup`), Focus Shortcuts, and safe Power/Lock controls (`⌃⌘Q`, `pmset`). Use when implementing OS-level system settings or hardware toggles without deprecated/private APIs.
---

# macOS System Controls Skill

Verified public API, AppleScript, CoreAudio HAL, and CLI integration guidelines for macOS 14 (Sonoma) through macOS 27+.

## 1. CoreAudio HAL Output Routing, Volume & Mute (`CoreAudio` / `AudioToolbox`)
- **Zero Mic TCC**: Reading/writing output device properties (`kAudioObjectPropertyScopeOutput`) does **not** require `NSMicrophoneUsageDescription`.
- **Enumerate Output Devices**:
  1. Query `kAudioObjectSystemObject` with `kAudioHardwarePropertyDevices` (`AudioObjectGetPropertyDataSize` + `AudioObjectGetPropertyData`).
  2. Filter to output-capable devices by checking `kAudioDevicePropertyStreams` in `kAudioObjectPropertyScopeOutput` (`status == noErr && dataSize > 0`).
  3. Read `kAudioDevicePropertyDeviceNameCFString` and `kAudioDevicePropertyDeviceUID` cleanly with **`.takeRetainedValue() as String`**. Persist/match against `UID` when possible since integer `AudioDeviceID` changes across reboots.
- **Default Output & Volume**:
  - Switch output device via `kAudioHardwarePropertyDefaultOutputDevice` (`kAudioObjectPropertyScopeGlobal`, `kAudioObjectPropertyElementMain`).
  - Prefer `kAudioHardwareServiceDeviceProperty_VirtualMainVolume` (`AudioToolbox`) when supported (handles Bluetooth AirPods / USB DACs automatically), falling back cleanly to `kAudioDevicePropertyVolumeScalar` checking `AudioObjectHasProperty` across channel `1` (`kAudioObjectPropertyScopeOutput`) and `kAudioObjectPropertyElementMain`.
  - Read/set mute via `kAudioDevicePropertyMute` (`ElementMain` fallback to channel `1`).

## 2. Public macOS 14–27 Automation Matrix
| Capability | Sanctioned Implementation | Forbidden / Deprecated Pattern |
| :--- | :--- | :--- |
| **Dark / Light Mode** | `tell application "System Events" to tell appearance preferences to set dark mode to ...` (+ sync `ThemeManager`) | Undocumented `CFPreferences` / SkyLight private calls |
| **Brightness Steps** | Post `CGEvent` `.systemDefined` subtype `8` (`NX_KEYTYPE_BRIGHTNESS_UP = 2`, `DOWN = 3`, flags `0xA00`/`0xB00`) matching `MediaPlaybackMonitor` | Private `@_silgen_name("DisplayServicesSetBrightness")` or nonexistent `System Events` `brightness` property |
| **Lock Screen** | `tell application "System Events" to key code 12 using {control down, command down}` (`⌃⌘Q`, requires Accessibility) | Removed `/System/Library/CoreServices/Menu Extras/User.menu/.../CGSession -suspend` |
| **Display / Mac Sleep** | `/usr/bin/pmset displaysleepnow` (display) or `tell application "System Events" to sleep` | Private `IOPMSystemPower` overrides without confirmation |
| **Wi-Fi Power** | Discover port via `/usr/sbin/networksetup -listallhardwareports` (`Wi-Fi`), toggle `/usr/sbin/networksetup -setairportpower <dev> on\|off`; read status via `CoreWLAN` | Unverified `en0` assumptions (Apple Silicon/Ethernet adapters vary) |
| **Focus / DND & Bluetooth** | Read BT power via `IOBluetoothHostController.default()?.powerState`; check `/usr/bin/shortcuts list` for Focus shortcuts (`shortcuts run`), or open `x-apple.systempreferences:com.apple.Focus-Settings.extension` / `com.apple.BluetoothSettings` | Deprecated/broken `IOBluetoothPreferenceSetControllerPowerState` or mutating `~/Library/DoNotDisturb/DB/` directly |

## 3. Zero-Trust Risk Classification
- **`.safeReadOnly`**: `system_get_status`
- **`.reversibleWrite`** (auto-approved only when Settings toggle enabled): `system_set_appearance`, `system_audio_control`, `system_display_brightness`
- **`.destructiveOrOutbound`** (**always mandatory confirmation via `SafetyPolicyGate`**): `system_power_and_connectivity` (`lock_screen`, `sleep_display`, `sleep_mac`, `wifi_off`, connectivity changes) — **never** run `pmset`, `sleep`, `⌃⌘Q`, or `networksetup` directly inside unit tests; inject `SystemCommandRunning`, `SystemAudioControlling`, `AppleScriptRunnerProtocol`, and `HIDKeyPosting`.
