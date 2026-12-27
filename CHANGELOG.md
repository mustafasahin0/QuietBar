# Changelog

All notable changes to **QuietBar** are documented in this file.

## [1.1.3] - 2026-12-26

### Improved
- **Asymmetric Auto Volume (Eager Lower, Careful Raise)**:
  - **Faster over-limit protection**: Switches over-target detection to `max(fastDBA, slowDBA)` with a `0.24s` attack hold (reacting on the first tick once active audio crosses your limit, while keeping a 2-tick clap guard when room `slowDBA` is `> 6 dB` below target), decisive `-6%` to `-22%` proportional cuts aiming `3 dB` below limit, a `0.35s` settling cadence, and independent lower/boost cooldowns so a recent boost never delays an immediate downward cut.
  - **Calmer, more careful boosting**: Switches upward boost detection to 1-second IEC `slowDBA` (ignoring brief dialogue/song dips) inside a `[limit − 9 dB, limit)` comfort band with `4 dB` fast-peak headroom, waiting `3.0s` of sustained quiet before nudging gently by `+2%` to `+4%` every `2.0s`.
  - **Anti-pumping & manual-down respect**: Adds a `4.0s` post-duck calm wait before any upward boost can start and extends manual Volume Down pause to `10s` — with zero extra CPU, timers, or memory overhead.

**Assets**: `QuietBar-1.1.3-universal.dmg` (macOS 13+ Apple Silicon & Intel, 1.6 MB) · `SHA256SUMS.txt`

## [1.1.2] - 2026-12-26

### Improved
- **~3× faster Auto Volume response**: Switched the Auto Volume control input from pure `1.0s` Slow weighting to a responsive blended level (`0.65 * fastDBA + 0.35 * slowDBA`) so loudness jumps react in `~0.5–1.0s` (`-5%` to `-18%` every `0.5s`) and quiet audio begins lifting in `~1.0–1.2s` (`+4%` to `+8%` every `1.0s`), while still requiring `≥ 2` consecutive ticks so single claps never false-trigger.
- Tightened manual override pauses (`4s` when overriding an active duck, `6s` on boosting after manual Volume Down) and aligned the acoustic Silence Guard to the faster blended level — with zero extra CPU, timers, or memory overhead.

**Assets**: `QuietBar-1.1.2-universal.dmg` (macOS 13+ Apple Silicon & Intel, 1.6 MB) · `SHA256SUMS.txt`

## [1.1.1] - 2026-12-26

### Improved & Fixed
- **Full Bidirectional Auto-Leveler (Boost Quiet + Lower Loud)**: Enabling **Auto Volume** when playing audio is already quiet now smoothly raises macOS speaker volume (`+3%` to `+6%` every `1.5s` after `2.5s` sustained quiet `≥ 8 dB` below your active limit, up to an `80%` safety cap) to keep loudness steady in a comfortable target band (`[limit − 8 dB, limit)`), while still smoothly stepping down loud audio (`-4%` to `-14%` every `0.9s`, `5%` floor).
- **Acoustic Silence Guard**: Verifies real room loudness gain (`≥ 0.8 dB`) during boosts so silent/muted video tabs or dead air stall safely (`Silent`) instead of cranking speaker volume up.
- **Fixed F12 Manual Volume Up pause bug**: Turning speaker volume up from normal listening (`!isDucking`) no longer pauses Auto Volume for 10 seconds — loud audio is caught immediately, while overriding an active duck briefly yields (`5s`) and manual Volume Down pauses boosting (`8s`).
- **Live Bidirectional Indicators**: Popover header & row show `Auto ↑ XX%` when boosting, `Auto ↓ XX%` when lowering, `Silent` when stalled on dead air, and `Max 80%` at the auto-boost ceiling — still with zero extra timers, zero heap allocations, and `0.0%` standby CPU.

**Assets**: `QuietBar-1.1.1-universal.dmg` (macOS 13+ Apple Silicon & Intel, 1.6 MB) · `SHA256SUMS.txt`

## [1.1.0] - 2026-12-26

### Added
- **Dynamic Auto Volume (Auto-Lower + Gentle Restore)**: Optional 1-click **`Auto Volume`** toggle row in the popover (plus **`V`** shortcut and `quietbar://autovol/on|off|toggle` URL automation) that smoothly steps macOS speaker volume down (`-3%` to `-12%` per `1.0s` settling step, `5%` minimum floor) whenever room loudness stays above your active dBA limit (`0.75s` confirmation hold), and gently restores volume (`+3%` every `2.0s` after `5.0s` sustained quiet `≥ 6 dB` below limit) back toward — never above — your pre-ducked volume ceiling.
- **Fallback-only HUD warning banner**: While Auto Volume is actively managing speaker volume, it adjusts quietly in the background (showing `Auto ↓ XX%` in the popover header and `↓ XX% / YY%` inline) and only falls back to the red floating "Too Loud" HUD banner if the output device lacks volume control, speakers are not playing in `Always On` mode, or loudness stays above limit after reaching the `5%` floor.
- **Manual override respect & zero-overhead HAL listener**: Event-driven `kAudioDevicePropertyVolumeScalar` CoreAudio HAL listener + pre-write live check immediately adopts lower manual volume ceilings and yields for `10s` on manual volume raises — powered by a 48-byte pure-C state machine with **0 extra timers, 0 heap allocations, 0 extra frameworks, and `0.0%` standby CPU**.
- Added comprehensive pure-C unit tests for dynamic ducking, settling cooldowns, hysteresis deadband, gentle ceiling-capped restore, manual override detection, floor fallback alerts, session resets, and `quietbar://autovol/...` URL parsing.

**Assets**: `QuietBar-1.1.0-universal.dmg` (macOS 13+ Apple Silicon & Intel, 1.6 MB) · `SHA256SUMS.txt`

## [1.0.3] - 2026-12-20

### Fixed & Improved
- **Synced Night Hours active mode & slider UI**: While Night Hours is actively enforcing the `55 dB` limit, the **`Night · 55`** preset pill and threshold slider now sync to the active limit in indigo (matching **`Night Limit Active`**) with a subtle tick mark on the slider track showing your saved daytime limit.
- **Window-scoped temporary tonight override**: Manually selecting **`Apt · 65`**, **`Day · 75`**, dragging the slider, stepping with arrow keys, or invoking `quietbar://preset/...` / `quietbar://limit/...` during active Night Hours now switches the limit immediately for tonight only (`Night Overridden`) while preserving your saved daytime limit, keeping **`Night Hours: On`**, and automatically restoring your schedule at end of Night Hours and next night. Clicking **`Night · 55`** immediately re-engages the Night limit.
- Added pure-C unit tests for quiet-hours window IDs (across midnight, New Year's Eve, leap days, same-day windows, and schedule edits) and temporary override resolution, with zero CPU or memory overhead.

**Assets**: `QuietBar-1.0.3-universal.dmg` (macOS 13+ Apple Silicon & Intel, 1.6 MB) · `SHA256SUMS.txt`

## [1.0.2] - 2026-12-20

### Changed
- **Dedicated `Launch at Login` toggle row**: Replaced the compact `Login` button with a full-width **`Launch at Login`** row featuring a native-style pill switch (and `L` keyboard shortcut), plus explicit `SMAppServiceStatusRequiresApproval` handling (`Approve ↗` opens **System Settings → Login Items**).
- Improved utility row legibility with full **`Cal 0 dB`** and **`Test Banner`** labels, and updated the preview screenshot and interactive website demo.

**Assets**: `QuietBar-1.0.2-universal.dmg` (macOS 13+ Apple Silicon & Intel, 1.6 MB) · `SHA256SUMS.txt`

## [1.0.1] - 2026-12-20

### Changed
- **Menu bar defaults to rolling `LAeq` average (`Bar: Avg`)**: Displays the smoothed rolling `1m` acoustic average in the menu bar out of the box (reducing moment-to-moment jitter while automatically switching to live dBA during an active red warning pill). Still 1-click toggleable back to `Bar: Live` in the popover or via `quietbar://bar/live`.
- Updated the interactive web demo and documentation to reflect `Bar: Avg` as the default menu bar mode.

**Assets**: `QuietBar-1.0.1-universal.dmg` (macOS 13+ Apple Silicon & Intel, 1.6 MB) · `SHA256SUMS.txt`

## [1.0.0] - 2026-12-20

### Initial Release
- **Pure Objective-C + C macOS menu bar room noise & loudness guard (`LSUIElement`)**: Direct CoreAudio HAL microphone capture (`AudioDeviceCreateIOProcID`) with zero `AVAudioEngine`, zero `AudioToolbox`, zero `NSSound`, zero `CFNetwork`, and zero third-party dependencies.
- **IEC 61672-1 A-weighted room dBA**: 3-section bilinear pre-warped biquad filter tuned dynamically to hardware sample rate, automatic **-12 dB built-in speaker near-field → ~1m room compensation**, automatic macOS mic input-gain compensation, and `-25..+15 dB` manual calibration trim.
- **Zero-overhead rolling acoustic average (`LAeq`)**: Static `2.4 KB` timestamped 1-second ring buffer across selectable **`30s` / `1m` / `5m`** windows with a 1-click **`Bar: Live` / `Bar: Avg`** menu bar toggle and subtle meter marker tick.
- **Event-driven `0.0%` standby CPU & Bluetooth-safe**: Explicitly targets the built-in MacBook mic (never hijacking AirPods/Bluetooth headsets into HFP call mode) and tears down capture automatically in **Auto (Playing)** mode when silent or when headphones connect, plus an **Always On** toggle.
- **Menu bar alert + floating HUD warning banner**: Direct `CALayer` glyph-atlas menu bar readout (`13.5 MB` active footprint, `0.1%` CPU) + ephemeral zero-Metal CPU-bitmap popover and non-activating top-right warning banner with **1-click Lower Volume (-15%)**, **Snooze 15m**, and automatic quiet dismissal.
- **Quick presets, custom slider & Night Quiet Hours**: `Night (55 dB)`, `Apt (65 dB)`, `Day (75 dB)` presets, `35–90 dB` custom slider, automatic `22:00–08:00` Night Quiet Hours schedule, Launch at Login (`SMAppService`), `quietbar://` URL automation, and zero-overhead out-of-process GitHub Releases update checker.

**Assets**: `QuietBar-1.0.0-universal.dmg` (macOS 13+ Apple Silicon & Intel, 1.6 MB) · `SHA256SUMS.txt`
