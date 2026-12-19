<div align="center">
  <img src="docs/app-icon.png" width="112" height="112" alt="Antigravity Quota App Icon" />
  <h1>Antigravity Quota</h1>
  <p><strong>A 100% local, zero-ban-risk native macOS dashboard for multi-account quota tracking & scheduling</strong></p>
  <p>
    <a href="README.md">简体中文</a> · <a href="README_EN.md">English</a>
  </p>
  <p>
    <img src="https://img.shields.io/badge/platform-macOS%2013%2B-111827?logo=apple" alt="macOS 13+" />
    <img src="https://img.shields.io/badge/Swift-WKWebView-2563eb" alt="Swift WKWebView" />
    <img src="https://img.shields.io/badge/size-~1.6MB-059669" alt="Size ~1.6MB" />
    <img src="https://img.shields.io/badge/license-MIT-64748b" alt="MIT License" />
  </p>
</div>

> **Disclaimer**: *Unofficial local companion tool, not affiliated with Google.* This project does not bypass limits or extract credentials—it only helps you organize and schedule quota resets across your own personal accounts using local data.

---

## Why This Tool?

Many third-party multi-account quota monitors trigger account bans because they **extract OAuth tokens, inspect Keychain entries, or poll undocumented endpoints in the background**.

**Antigravity Quota** takes a strictly safe native approach: built with **Swift + `WKWebView` + Apple Vision** (zero Electron, zero third-party dependencies, ~1.6 MB bundle). It optionally calls the official `agy` CLI once for the currently signed-in account when you open or focus the window, with everything else running 100% offline.

## Screenshots (Demo Data)

| Dark Mode | Light Mode |
| :---: | :---: |
| ![Dark Mode Preview](docs/screenshot-dark.png) | ![Light Mode Preview](docs/screenshot-light.png) |

---

## Four Anti-Ban Safety Guardrails

1. **Strict Offline WebView**: Only loads the bundled local `ui.html`. External URLs are blocked inside WebView and delegated to your default browser.
2. **Zero Credential or Database Access**: Never touches Antigravity App's SQLite database, Keychain, cookies, or OAuth tokens.
3. **Zero Background Polling**: No background timers run while the window is hidden or closed. Sync runs only on launch/focus (**60s native cooldown**) or manual `⌘R` (**20s native cooldown**).
4. **Official CLI Only**: Only invokes `agy login --status` and `agy usage --json` for the single account currently signed in on your machine.

---

## Key Features

- **Linear-Style Horizontal Strip List & Live Countdown**: Prominent monospace ticking countdowns for every account, active account pinned to the top, click-to-copy email, and hover tooltips showing exact decimal fractions from `agy`.
- **Dual-Bucket Quota Tracking**: Tracks both **5-hour rolling windows** and **weekly quotas** for `PRO` / `ULTRA` plans (single weekly bucket for `FREE`). Toggle `Claude / GPT` quota visibility from the `···` menu.
- **Three Scheduling Strategies** (built-in `?` guide modal):
  | Strategy | Idea | Best For |
  | :--- | :--- | :--- |
  | **FEFO** *(default)* | Drink the milk expiring soonest | Avoiding wasted quota right before a weekly reset |
  | **Stagger** | Don't put all eggs on the same day | Spreading multiple PRO reset days across the 7-day calendar |
  | **Balanced** | Pick the fullest tank for long trips | Long coding sessions where `min(5h, weekly)` matters most |
- **Smart Sort & Burn-Rate Estimate**: Switch between `smart` sorting (active → ready → expiring soon → running → unstarted → throttled/exhausted) and manual order; automatically estimates remaining days from historical snapshots.
- **Offline Apple Vision OCR Fallback**: No `agy` CLI? Open `Settings > Models & Usage` in the official app, capture a screenshot (`⌘⌃⇧4`), and press `⇧⌘V` (or drag & drop an image) inside Antigravity Quota to parse quotas completely offline (supports mixed English/Chinese text).
- **Clean Empty State & Demo Data**: Ships with 4 `@example.com` demo accounts on first launch. Use the `···` menu to clear all accounts or restore demo data anytime.

---

## Installation

### Option 1: Download Prebuilt Release (Recommended)

1. Download `Antigravity-Quota-macOS-arm64.zip` from **Releases**.
2. Unzip and move `Antigravity Quota.app` into `/Applications`.
3. Because the app is ad-hoc signed (without a paid Apple Developer notarization certificate), run once if macOS blocks the first launch:
   ```bash
   xattr -cr "/Applications/Antigravity Quota.app"
   ```
   Or right-click the app and choose **Open**.

### Option 2: Build from Source (macOS 13+)

Requires Xcode Command Line Tools (`xcode-select --install`):

```bash
git clone https://github.com/IsTianyu/antigravity-quota.git
cd antigravity-quota
bash scripts/build_app.sh --install
```

### Optional: Install Official `agy` CLI

```bash
bash scripts/install_agy_cli.sh
```

Installs to `~/.local/bin/agy` by default. At runtime, the app searches for `agy` in this order:
1. Custom path chosen via menu (`Sync → Choose agy CLI Path…`)
2. `AGY_BIN` environment variable
3. `~/.local/bin/agy`, `/opt/homebrew/bin/agy`, `/usr/local/bin/agy`, `/usr/bin/agy`
4. Directories in `PATH`

---

## Local Data & Backups

- **Default JSON path**: `~/Library/Application Support/AntigravityQuota/antigravity-accounts.json` (bind any custom JSON via `⌘O`).
- **Atomic writes & daily rolling backups**: Every save writes atomically and keeps daily snapshots under `backups/` (auto-prunes daily backups older than 30 days).

---

## Windows / Cross-Platform Releases

You can maintain and release this repo from a **Windows** machine:
- Open `app/ui.html` directly in Chrome/Edge to preview the full UI and interactions (falls back to `localStorage`).
- `.gitattributes` enforces `LF` line endings for scripts/source files.
- `.github/workflows/release.yml` builds, verifies signatures, zips, and publishes releases automatically on GitHub's `macos-15` runner when you push a version tag:
  ```bash
  git tag v1.0.0
  git push origin v1.0.0
  ```

---

## License

[MIT License](LICENSE)
