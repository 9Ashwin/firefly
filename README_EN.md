<div align="right">
  <a href="./README.md">简体中文</a> · <strong>English</strong>
</div>

<div align="center">
  <img src="./assets/app-icon.png" alt="AgyQuota" width="96" height="96" />
  <h1>AgyQuota</h1>
  <p><strong>Lightweight Native macOS Menu Bar Quota Monitor for Antigravity CLI</strong><br/>
  100% Native SwiftUI + AppKit · Authentic Frosted Glass · Cycle Burn-Down Curve · Zero Dependencies</p>
  <p>
    <img src="https://img.shields.io/badge/macOS-14%2B_Universal_(Apple_Silicon_%26_Intel)-18181B?style=flat-square&logo=apple&logoColor=white" alt="macOS 14+ Universal" />
    <img src="https://img.shields.io/badge/Swift-100%25_Native-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift Native" />
    <img src="https://img.shields.io/badge/License-MIT-2563EB?style=flat-square" alt="MIT License" />
  </p>
  <p>
    <a href="https://github.com/9Ashwin/agy-quota/releases/latest">Download Release (macOS Universal .dmg / .zip)</a>
  </p>
</div>

> **Why AgyQuota?** — No Electron, no WebView. Built with pure SwiftUI and `NSVisualEffectView` to keep your `agy` 5-hour and weekly quotas visible in the macOS menu bar. Invokes only the official `agy -p "/usage"` CLI with conservative caching and stale-replica protection.

---

## Highlights

- **Authentic macOS Frosted Glass**: Uses `MenuBarExtra(.window)` + `NSVisualEffectView` with adaptive Light/Dark tinting and hairline edge highlights.
- **Compact Stacked Menu Bar Display**: Renders 5-hour and weekly percentages stacked right in the menu bar for at-a-glance monitoring.
- **Remaining / Used Toggle**: Switch between remaining and used percentages synchronously across the menu bar and popover cards.
- **Cycle Burn-Down Curve**: Stores compacted local snapshots to plot your actual usage trajectory against an even-pace dashed reference line.
- **Safe & Resilient Refresh**:
  - Executes only the official `agy -p "/usage" --print-timeout 15s` binary — never touches OAuth tokens or private endpoints.
  - Single-flight guard prevents overlapping `agy` processes.
  - Preserves the last valid cached snapshot on transient timeouts, network hiccups, or rate limits.
  - Filters out stale backend replica rollbacks after a quota window resets.
  - Conservative **15-minute** default refresh interval (`5m` / `15m` / `30m` / `60m` / `Manual`).

---

## Requirements

- macOS 14.0+
- Swift 6 toolchain (Xcode or Command Line Tools)
- Official `agy` CLI installed and signed in (`agy -p "/usage"` works in your terminal)

## Install

### Option 1: Download Release (Recommended)
1. Download `AgyQuota-macOS-Universal.dmg` from [GitHub Releases](https://github.com/9Ashwin/agy-quota/releases/latest) (supports Apple Silicon & Intel).
2. Drag `AgyQuota.app` into `Applications`.
3. Since releases are ad-hoc signed, clear quarantine on first launch if macOS prompts:
```bash
xattr -cr /Applications/AgyQuota.app && open /Applications/AgyQuota.app
```

### Option 2: Build from Source
```bash
git clone https://github.com/9Ashwin/agy-quota.git
cd agy-quota
make test
make install
```

This builds a release binary, generates `AppIcon.icns` from `assets/app-icon.png`, bundles and ad-hoc signs `/Applications/AgyQuota.app`, and launches it into the menu bar.

To uninstall:

```bash
make uninstall
```

## License

MIT
