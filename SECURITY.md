# Security Policy

## Supported Versions

Security fixes are released on the latest `1.x` version of QuietBar:

| Version | Supported |
| :--- | :---: |
| `1.0.x` (latest) | Yes |
| `< 1.0.0` | Upgrade to latest |

---

## Reporting a Vulnerability

**Please do not report security vulnerabilities through public GitHub issues.**

Instead, submit a private report through GitHub Security Advisories:

- **Private report**: https://github.com/mustafasahin0/QuietBar/security/advisories/new

Please include:
- A clear description of the vulnerability and its potential impact.
- Your macOS version, architecture (Apple Silicon / Intel), and QuietBar version.
- Minimal reproduction steps (for example, a crafted `quietbar://` URL or audio configuration).

You can expect an initial acknowledgment within **7 days** (best-effort for an open-source solo project), followed by a coordinated fix before public disclosure.

---

## Privacy & Attack Surface Protections

QuietBar is a local-only macOS menu bar utility with zero third-party dependencies, zero listening network sockets, and zero telemetry:

- **100% local acoustic processing**: Audio samples from the built-in microphone are filtered in-memory via a pure-C IEC 61672-1 A-weighting filter to compute a single numeric dBA scalar every ~200 ms. Raw PCM audio is **never recorded, written to disk, buffered for playback, or transmitted over any network**.
- **Event-driven microphone teardown**: In default **Auto (Playing)** mode, QuietBar stops and destroys the CoreAudio HAL input IOProc whenever playback stops or headphones connect (turning off the macOS orange microphone indicator).
- **`quietbar://` URL scheme parsing**: All URL commands are validated by a hardened pure-C parser with strict bounds checking and percent-decoding controls, covered by unit tests in `tests/test_quietbar.m`.
- **Update checks**: Runs an out-of-process `/usr/bin/curl --proto =https --max-redirs 0 -sI` check against `https://github.com/mustafasahin0/QuietBar/releases/latest`, strictly validating the HTTPS redirect prefix (never loads `CFNetwork` into RAM and never auto-downloads or executes remote binaries).

---

## Verifying Release Integrity

Every GitHub Release publishes a `SHA256SUMS.txt` alongside the universal DMG. Verify downloads locally before installing:

```bash
shasum -a 256 -c SHA256SUMS.txt
```

---

## Out of Scope

- **macOS Gatekeeper prompts**: Open-source builds are ad-hoc signed rather than notarized with a paid Apple Developer ID; macOS prompting for one-time *Open Anyway* approval is expected.
- **Same-user local preferences**: Threshold, schedule, and calibration settings stored in standard macOS `NSUserDefaults` rely on OS-level user isolation.
