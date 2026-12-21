# AGENTS.md — QuietBar

Guide for coding agents and contributors working on **QuietBar** — an ultra-lightweight native macOS menu bar room loudness guard (dBA) written in **Pure Objective-C + C**.

---

## Non-Negotiable Engineering Guardrails

- **Pure Objective-C + C only** (`clang`, `-Oz -flto -fvisibility=hidden -Wall -Wextra -Werror -Wno-unused-parameter -fobjc-arc -mmacosx-version-min=13.0`, `LSUIElement = true`).
- **Forbidden**: Swift, SwiftUI, Electron, `AVAudioEngine`, `AVCaptureSession`, `AudioToolbox` / `AudioQueue` / `AudioUnit`, `NSSound`, `NSURLSession` / `CFNetwork`, `NSTextField` / `NSTextView` / TextKit, `NSMenu`, third-party dependencies, Dock icons, or active polling timers during Standby.
- **Allowed linked frameworks only** (`otool -L`): `AppKit`, `AVFoundation` (static `AVCaptureDevice` permission queries only), `CoreAudio`, `CoreFoundation`, `CoreGraphics`, `CoreText`, `Foundation`, `QuartzCore`, `ServiceManagement`, `libobjc.A`, `libSystem.B`.
- **Targets**: Universal binary (`arm64` + `x86_64`) **≤ 350 KB** (`~301 KB`), **`0.0%` standby / `0.1%` active CPU**, **`~13.5 MB` physical footprint** (`~17 MB` while popover is open).

---

## Architecture Invariants (Do Not Regress)

1. **Bluetooth-safe built-in mic selection**: Always prefer `kAudioDeviceTransportTypeBuiltIn` input devices (never Bluetooth HFP) in `QBAudioEngine` so AirPods/Bluetooth headphones never drop into mono call quality.
2. **Event-driven standby**: In `Auto` mode, tear down the HAL IOProc (`AudioDeviceStop` + `AudioDeviceDestroyIOProcID`) and cancel the 4 Hz UI timer whenever no audio is playing, output is muted, or headphones are active (`0.0%` CPU and orange mic dot off).
3. **Zero-allocation real-time audio callback**: Keep `qb_input_io_proc` in `src/QBAudioEngine.m` strictly pure C — no ObjC messages, no `malloc`, no locks — publishing ~200ms A-weighted dBA via `_Atomic`.
4. **Pure-C deterministic testability**: Keep all DSP, state machine, Quiet Hours schedule, headphone classification, and URL parsing inside `src/QBAudioMath.c` with zero framework dependencies so `make test` runs fast and deterministically.
5. **Ephemeral zero-Metal UI + heap trimming**: Lazily create and immediately destroy `QBKeyPanel`/`QBPopoverView` and `QBAlertBanner`, rendering directly into CPU `CGBitmapContext` → `CALayer.contents` (never override `NSView.drawRect:` or use `NSVisualEffectView` so macOS 27 never spins up the ~85 MB `AGXMetalG17X`/`CA::CG::AccelQueue` GPU pipeline), and call `malloc_zone_pressure_relief(NULL, 0)` on close/dismiss.

---

## Verification Commands

```bash
make test
make icon && make universal
codesign --verify --deep --strict QuietBar.app
stat -f%z QuietBar.app/Contents/MacOS/QuietBar
otool -L QuietBar.app/Contents/MacOS/QuietBar
```
