<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="QuietBar App Icon" />
</p>

<h1 align="center">QuietBar</h1>

<p align="center">
  A free, open-source, ultra-lightweight native macOS menu bar room noise &amp; loudness guard (dBA).<br/>
  Pure Objective-C + C · 13.5 MB physical footprint · 0.0% standby / 0.1% active CPU · 334 KB Universal Binary · Zero dependencies.
</p>

<p align="center">
  <a href="https://github.com/mustafasahin0/QuietBar/releases/latest/download/QuietBar-1.1.0-universal.dmg"><strong>Download DMG (Universal · Apple Silicon &amp; Intel)</strong></a>
  &nbsp;·&nbsp;
  <a href="https://mustafasahin0.github.io/QuietBar/"><strong>Live Website &amp; Interactive Demo</strong></a>
  &nbsp;·&nbsp;
  <a href="https://mustafasahin0.github.io/QuietBar/llms.txt"><strong>llms.txt</strong></a>
  &nbsp;·&nbsp;
  <a href="https://github.com/mustafasahin0/QuietBar/actions/workflows/ci.yml"><img src="https://github.com/mustafasahin0/QuietBar/actions/workflows/ci.yml/badge.svg" alt="CI" valign="middle" /></a>
</p>

<p align="center">
  <img src="docs/preview.png" width="780" alt="QuietBar macOS menu bar popover, standby mode, and floating Too Loud HUD warning banner preview" />
</p>

---

## Why QuietBar?

Listening to a quiet podcast makes you turn up your speakers — then a loud track or video starts playing and triggers a late-night neighbor noise complaint. **QuietBar** sits quietly in your macOS menu bar, measures real room acoustics (IEC 61672-1 A-weighted dBA) and rolling `LAeq` average locally using your MacBook's built-in microphone, and warns you with a 1-click **Lower Volume** HUD before sustained loudness disturbs your neighbors — with zero audio recording, zero telemetry, and near-zero battery impact:

| Metric | QuietBar | Typical Native / Electron Meter |
| :--- | :---: | :---: |
| **Physical Memory (`footprint`)** | **13.5 MB** (`~0.1%` RAM) | 60 – 250+ MB |
| **CPU (Standby / Active Mic)** | **0.0% / 0.1%** | 2% – 8%+ |
| **Universal Binary Size** | **334 KB** (`arm64` + `x86_64`) | 5 – 150 MB |
| **Third-Party Dependencies** | **0** | Many |
| **Dock Icon / Cloud Audio** | **None** (`LSUIElement`, 100% local) | Often present |

### How It Stays Ultra-Light
- **Direct CoreAudio HAL Input (`AudioDeviceCreateIOProcID`)**: Zero `AVAudioEngine`, zero `AudioToolbox`/`AudioUnits`, zero `NSSound`, zero `CoreAudio.component`. All A-weighting DSP runs in pure C inside the audio callback with zero heap allocations.
- **Event-Driven `0.0%` Standby CPU**: In default **Auto (Playing)** mode, CoreAudio HAL listeners watch speaker playback and headphones. Whenever nothing is playing, output is muted, or headphones are connected, QuietBar tears down the microphone stream completely — dropping CPU to **`0.0%`** and turning off the macOS orange mic indicator.
- **Bluetooth-Safe**: Always targets your MacBook's built-in microphone so AirPods / Bluetooth headsets never drop into mono HFP call mode.
- **Direct `CALayer` Glyph-Atlas Renderer**: Pre-renders menu bar glyphs once into a Retina sprite sheet and updates only changed layer slots + a 1.5px level hairline.
- **Ephemeral Zero-Metal CPU-Bitmap UI**: Both the popover and floating warning HUD banner render into CPU `CGBitmapContext` → `CALayer.contents` (bypassing macOS's ~85 MB Metal `drawRect:`/`NSVisualEffectView` pipeline) and deallocate immediately on close, followed by `malloc_zone_pressure_relief`.

---

## Features

- **True IEC 61672-1 A-Weighted Room dBA**: 3-section bilinear pre-warped biquad filter tuned dynamically to your mic's hardware sample rate, automatic **-12 dB near-field MacBook speaker compensation** (estimating ~1m room loudness when Built-in Speakers play), automatic macOS mic input-gain compensation, plus a `-25..+15 dB` manual calibration trim.
- **Zero-Overhead Rolling Acoustic Average (`LAeq`)**: Static `2.4 KB` timestamped 1-second ring buffer computes true logarithmic energy averages across selectable **`30s` / `1m` / `5m`** windows (zero heap allocations, zero extra timers), shown in the menu bar by default (`Bar: Avg`, 1-click toggle to `Bar: Live`), in the popover, on the live meter bar, and in the warning HUD banner subtitle.
- **Dynamic Auto Volume (Auto-Lower + Gentle Restore)**: Optional 1-click toggle (`V` shortcut or `quietbar://autovol/on|off|toggle`) that smoothly ducks speaker volume (`-3%` to `-12%` per `1.0s` settling step, `5%` floor) whenever room loudness stays above your active dBA limit, gently restores volume back toward (never above) your pre-ducked level once audio quiets down (`6 dB` hysteresis), automatically yields to manual volume keypresses, and uses the red HUD banner purely as a fallback — powered by a 48-byte pure-C controller + event-driven HAL volume listener with zero extra timers or RAM/CPU overhead.
- **Anti-Spam Sustained Alert Engine**: Distinguishes brief clicks/coughs from sustained loud music using 1.0s Slow weighting + a 3-second sustained trigger, 4 dB auto-clear hysteresis, and a 45-second post-dismiss cooldown.
- **Menu Bar Red Pill + Floating HUD Warning Banner**: Non-activating top-right banner works even over full-screen video without stealing focus, featuring **1-click Lower Volume (-15%)**, **Snooze 15m**, and automatic dismissal once loudness drops.
- **Quick Presets, Custom Slider & Automatic Night Quiet Hours**:
  - 1-click presets: **Night (`55 dB`)**, **Apt (`65 dB`)**, **Day (`75 dB`)**
  - Custom drag slider (`35–90 dB`)
  - Automatic **Night Quiet Hours** (`22:00–08:00` default, clickable start/end hours) driven by a single sleep/clock-jump-aware one-shot timer
- **Auto (Playing) vs Always On**: Automatically monitors when speakers play (and whenever the popover is open so you can test thresholds live), or switch to **Always On** for external speakers/TV/room monitoring.
- **Quick Menu Bar Shortcuts**: **Right-click / `⌥`-click / `⌃`-click** the menu bar readout to toggle 15-minute Snooze.
- **`quietbar://` URL Automation**: Trigger controls from Apple Shortcuts, Raycast, Alfred, or Terminal (`quietbar://open`, `quietbar://preset/night`, `quietbar://limit/55`, `quietbar://snooze/30m`, `quietbar://resume`, `quietbar://mode/auto`, `quietbar://mode/always`, `quietbar://autovol/on|off|toggle`, `quietbar://avg/30s|1m|5m`, `quietbar://bar/live|avg`, `quietbar://lower`).
- **Zero-Overhead Update Check**: Runs a single out-of-process `/usr/bin/curl` strict-HTTPS `HEAD` check (zero `CFNetwork`/`NSURLSession` in RAM) once after launch and on-demand from the popover footer (`v1.1.0 · Update`), opening GitHub Releases when a newer version is available.

---

## Installation

### Option 1: Homebrew (Recommended for easy updates)
```bash
brew install --cask mustafasahin0/tap/quietbar
```
Update anytime with:
```bash
brew upgrade --cask quietbar
```

### Option 2: Download Release DMG
1. Download [`QuietBar-1.1.0-universal.dmg`](https://github.com/mustafasahin0/QuietBar/releases/latest/download/QuietBar-1.1.0-universal.dmg) from [Releases](https://github.com/mustafasahin0/QuietBar/releases/latest).
2. Open the DMG and drag **QuietBar** into **Applications**.

> **First launch (unsigned open-source build):** Because this free project is ad-hoc signed rather than notarized with a paid Apple Developer account, macOS will ask you to approve it on first launch. Open **System Settings → Privacy & Security** and click **Open Anyway** (or right-click `QuietBar.app` → **Open**). Then click QuietBar in the menu bar and click **Allow Microphone Access**.

### Option 3: Build from Source (macOS 13+, Xcode Command Line Tools)
```bash
git clone https://github.com/mustafasahin0/QuietBar.git
cd QuietBar
make install
open /Applications/QuietBar.app
```

Other Make targets:
- `make` — build native architecture `QuietBar.app`
- `make universal` — build Universal Binary (`arm64` + `x86_64`) `QuietBar.app`
- `make test` — run pure-C unit tests (IEC A-weighting, dBA calibration, alert state machine, Quiet Hours, rolling LAeq, URL parser, update checker)
- `make icon` — regenerate `Resources/AppIcon.icns` & `docs/icon.png` from `scripts/make_icon.m`
- `make preview` — regenerate `docs/preview.png` from `scripts/make_preview.m`
- `make dmg` — build `dist/QuietBar-1.1.0-universal.dmg`
- `make clean` — remove build artifacts

---

## License

MIT — see [LICENSE](LICENSE).
