# Contributing to QuietBar

Thanks for your interest in contributing to **QuietBar**!

## Design Philosophy

QuietBar is a Pure Objective-C + C macOS menu bar room noise & loudness guard engineered to sit right at the native macOS memory and CPU floor:

- **Zero bloat**: No Swift, SwiftUI, Electron, `AVAudioEngine`, `AudioToolbox`/`AudioUnits`, `NSSound`, `CFNetwork`/`NSURLSession`, TextKit (`NSTextField`/`NSTextView`), `NSMenu`, `NSVisualEffectView`, or third-party dependencies.
- **Strict guardrails**: Universal binary (`arm64` + `x86_64`) ≤ 350 KB, strictly 11 allowed macOS system libraries (`otool -L`), `~13.5 MB` physical footprint, `0.0%` standby CPU, and `~0.1%` active monitoring CPU.

Before writing code, please read [AGENTS.md](AGENTS.md) for the complete architecture invariants and CI checks.

---

## Before Opening a Pull Request

- For bug fixes and small refinements, feel free to open a PR directly.
- For new features or UI changes, please open an issue first to make sure they fit QuietBar's ultra-minimal scope.
- If a change affects user-facing behavior or controls, keep `README.md` and the interactive web demo in `docs/index.html` in sync.

---

## Local Development & Verification

Prerequisites: macOS 13+ with Xcode Command Line Tools (`clang`).

Run the exact CI checks locally before submitting a PR:

```bash
# Run pure-C unit tests (A-weighting, dBA, state machine, Quiet Hours, LAeq, URLs, update check)
make test

# Strict universal build (-Werror + LTO)
make universal

# Verify signature, <= 350 KB size, and 11-library otool -L guardrail
codesign --verify --deep --strict QuietBar.app
stat -f%z QuietBar.app/Contents/MacOS/QuietBar
otool -L QuietBar.app/Contents/MacOS/QuietBar
```

---

## Reporting Bugs & Security Issues

- **Bugs**: Open a GitHub Issue with your macOS version, architecture (Apple Silicon / Intel), QuietBar version, audio output device, and clear reproduction steps.
- **Security vulnerabilities**: Please report privately via [SECURITY.md](SECURITY.md) instead of opening a public issue.
