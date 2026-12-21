## Summary

<!-- Briefly describe what this PR changes and why. -->

## Testing

<!-- Describe the tests and manual verification you ran. -->

## Checklist

- [ ] Preserves Pure Objective-C + C zero-bloat architecture (no Swift, SwiftUI, `AVAudioEngine`, `AudioToolbox`, `NSSound`, `CFNetwork`, TextKit, `NSMenu`, `NSVisualEffectView`, or third-party dependencies)
- [ ] `make test` passes
- [ ] Strict `make universal` build passes (`-Werror`, `≤ 350 KB`, 11 allowed `otool -L` libraries)
- [ ] Documentation (`README.md`, `docs/index.html`, `CHANGELOG.md`) updated if user-facing behavior changed
