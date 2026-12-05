<div align="right">
  <a href="./README.md">简体中文</a> · <strong>English</strong>
</div>

<div align="center">
  <img src="./assets/app-icon.png" alt="Firefly" width="96" height="96" />
  <h1>Firefly</h1>
  <p><strong>Lightweight Native macOS Multi-Agent Quota Monitor</strong><br/>
  Auto-detects Antigravity (`agy`) · OpenAI Codex (`codex`) · Claude Code (`claude`)<br/>
  100% Native SwiftUI + AppKit · Frosted Glass Cards · Burn-Down Curve · 1-Click Self-Update</p>
  <p>
    <img src="https://img.shields.io/badge/macOS-14%2B_Universal_(Apple_Silicon_%26_Intel)-18181B?style=flat-square&logo=apple&logoColor=white" alt="macOS 14+ Universal" />
    <img src="https://img.shields.io/badge/Swift-100%25_Native-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift Native" />
    <img src="https://img.shields.io/badge/License-MIT-2563EB?style=flat-square" alt="MIT License" />
  </p>
  <p>
    <a href="https://github.com/9Ashwin/firefly/releases/latest">Download Release (macOS Universal .dmg / .zip)</a>
  </p>
</div>

> **Why Firefly?** — Quietly perched in your macOS menu bar, Firefly keeps your remaining quotas across Antigravity, OpenAI Codex, and Claude Code visible at a glance. Built with zero Electron and zero WebView, invoking only official local CLIs without touching OAuth tokens.

| Light Mode (Native macOS Frosted Glass) | Dark Mode (Adaptive Appearance) |
| :---: | :---: |
| <img src="./docs/images/preview-light.png" alt="Firefly Light Mode Preview" width="360" /> | <img src="./docs/images/preview-dark.png" alt="Firefly Dark Mode Preview" width="360" /> |

---

## Supported Agent CLIs (Auto-Detected)

| Agent CLI | Official Interface | What's Shown |
| --- | --- | --- |
| **Antigravity (`agy`)** | `agy usage --json` (`agy >= 1.5.22`) | Gemini and Claude & GPT 5-hour & 7-day quotas (with stale-replica protection) |
| **OpenAI Codex (`codex`)** | `codex app-server` stdio JSON-RPC | Plan badge (Pro 100 / Plus / Pro) and 5-hour / 7-day / Monthly limits |
| **Claude Code (`claude`)** | `claude -p "/usage"` | Subscription 5-hour & 7-day windows, or clean API/pay-as-you-go status |

## Highlights

- **Clean Icon-Only Menu Bar**: A crisp monochrome geometric firefly silhouette sits quietly in your macOS menu bar; click to inspect all quotas without cluttering the bar.
- **All-in-One + Agent Tabs + Collapsible Cards**: Switch seamlessly between `All` and individual agents with a rock-solid flicker-free popover frame, or fold any provider/model pool.
- **Burn-Down Sparkline**: Local compacted history plotted against an even-pace reference line.
- **Safe & Resilient Refresh**: Concurrent single-flight fetch, automatic macOS System Proxy forwarding, `keepLast` fallback cache on transient errors, and conservative 15-minute default cadence.
- **Built-In Auto-Updater**: Silent startup release check, SHA-256 checksum verification, atomic DMG swap with rollback, and clean relaunch.

## Install

### Option 1: Download Release (Recommended)
1. Download `Firefly-macOS-Universal.dmg` from [GitHub Releases](https://github.com/9Ashwin/firefly/releases/latest).
2. Drag `Firefly.app` into `Applications`.
3. Clear quarantine on first launch if macOS prompts:
```bash
xattr -cr /Applications/Firefly.app && open /Applications/Firefly.app
```

### Option 2: Build from Source
```bash
git clone https://github.com/9Ashwin/firefly.git
cd firefly
make test
make install
```

## License

MIT
