<p align="center">
  <img width="1456" height="484" alt="Holeberry" src="Assets/README header.png"/>
</p>

<p align="center">
  <a href="README.md">English</a> ·
  <a href="README.zh-CN.md">简体中文</a> ·
  <a href="README.ja.md">日本語</a> ·
  <a href="https://holeberryapp.com">Website</a>
</p>

<p align="center">
  <b>Your Pi-hole, right in the menu bar.</b><br />
  A native and modern macOS menu bar app to monitor and control your Pi-hole® servers. No browser tab required.
</p>

<p align="center">
  <a href="https://github.com/pedrovieira/Holeberry/releases">
    <img width="216" src="https://img.shields.io/github/downloads/pedrovieira/Holeberry/total?style=for-the-badge&label=Downloads&labelColor=2A0E52&color=C2318F" alt="Total downloads" />
  </a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white&style=flat-square" alt="macOS 14+" />
  <img src="https://img.shields.io/badge/license-MIT-blue.svg?style=flat-square" alt="MIT License" />
  <img src="https://img.shields.io/github/v/release/pedrovieira/Holeberry?style=flat-square" alt="Latest release" />
  <img src="https://img.shields.io/badge/Pi--hole-v5%20%26%20v6-96C93C.svg?style=flat-square" alt="Pi-hole v5 & v6" />
</p>

## What is Holeberry?

<picture>
  <source media="(max-width: 600px)" srcset="Assets/menu.png" width="600">
  <img width="299" align="right" alt="The Holeberry menu, with two Pi-hole servers" src="Assets/menu.png"/>
</picture>

Holeberry is a lightweight macOS menu bar app that puts your Pi-hole® at your fingertips. Check blocking status and query stats, disable blocking for a specific amount of time or indefinitely, unblock the domain in your current browser tab, and allowlist or unblock recently-blocked domains — all without opening the Pi-hole web interface.

It supports Pi-hole® **v6** and **v5** (*not fully tested*), multiple servers, and global keyboard shortcuts.

Open the menu to see your Pi-hole®'s health, with per-server status when you have two, and the **total queries and blocked queries** across all your servers.

### Installation

Install with [Homebrew](https://brew.sh):

```bash
brew install --cask holeberry
```

Or install it manually:

1. Download the latest `Holeberry-<version>.dmg` from the [Releases](https://github.com/pedrovieira/Holeberry/releases) page.
2. Open the DMG and drag **Holeberry** into your `Applications` folder.

Holeberry is signed with a Developer ID and fully notarized by Apple.

### Requirements

- **macOS 14 (Sonoma) or later** — Holeberry is built with Swift 6 and takes advantage of modern macOS APIs.
- A Pi-hole® server (v6 or v5) reachable from your Mac, on your local network or elsewhere.

## Features

### Multiple servers

Manage up to **two Pi-hole® servers** from one menu. Every action — blocking, unblocking, allowlist changes, and more — is applied to **all servers at the same time**.

This matters because there's no guarantee your Mac only uses the first DNS server. With Holeberry, every server always stays in sync. Per-server status dots and aggregated stats are shown right in the menu.

<p align="center">
  <img width="700" height="351" src="Assets/max-connections.png"/>
</p>

### Disable blocking with a timer

A quick way to disable blocking **globally** on all your Pi-hole® servers for a specific amount of time, or indefinitely. A **timer pill** in the menu bar shows the countdown, and blocking re-enables automatically when time's up.

<p align="center">
  <img width="422" height="164" src="Assets/menu-unblock.png"/>
</p>

### Unblock the browser tab you're on

Holeberry detects the current tab in **WebKit (Safari, Orion), Chrome/Chromium, Gecko (Firefox, Zen, etc...)** and unblocks that domain and its `www.` version — perfect when a page fails to load because Pi-hole blocked it. The page loads while the rest of your network stays protected. You can also add the domain to your allowlist.

See the [supported browsers and how detection works](docs/SUPPORTED-BROWSERS.md).

<p align="center">
  <img width="668" height="251" src="Assets/browser-unblock.png"/>
</p>

### Gravity, right in your menu bar

Trigger a **gravity update** from the menu or with a global keyboard shortcut, on **all your servers simultaneously**. You can also schedule automatic updates: every 6 or 12 hours, daily, or weekly. Gravity updates need Pi-hole® **v6**.

### Glance the recently blocked domains

Browse the domains Pi-hole® blocked recently (from your Mac or all clients), and unblock or allowlist any of them straight from the menu.

<p align="center">
  <img width="400" height="316" src="Assets/recently-blocked.png"/>
</p>

### Let AI agents use Holeberry

AI agents can use the `holeberry` command to read status, statistics, blocked domains and devices, pause or resume blocking, unblock a domain, and update Gravity.

Agent access is off by default. Turn it on in Settings > AI. With access on, agents can only read. To let them pause and resume blocking, unblock domains, and update Gravity, set **Permission** to **Read & write**.

Agents can see server addresses, statistics, blocked domains, and device names and IP addresses, and can send them to their AI provider.

In Settings > AI, use **Install…** for the **Command line tool** and the **Agent skill**. Use **Remove** for both items before you delete the app. For a custom Claude Code folder, run:

```bash
mkdir -p "$CLAUDE_CONFIG_DIR/skills"
ln -s "/Applications/Holeberry.app/Contents/Resources/Skills/holeberry" "$CLAUDE_CONFIG_DIR/skills/holeberry"
```

See the [CLI reference](docs/CLI-REFERENCE.md) for every command, flag and exit code.

## Widgets

Add Holeberry to your desktop or Notification Center. Each widget covers the last 24 hours, for all your servers or for one that you choose.

### Query statistics

Your block rate, total queries, and blocked queries. The medium and large sizes add a chart, and the large size also shows each server when you have two.

<p align="center">
  <img width="150" align="top" alt="Query statistics widget, small" src="Assets/widget-query-statistics-small.png"/>
  <img width="315" align="top" alt="Query statistics widget, medium" src="Assets/widget-query-statistics-medium.png"/>
  <img width="315" align="top" alt="Query statistics widget, large" src="Assets/widget-query-statistics-large.png"/>
</p>

### Top blocked domains

The domains that Pi-hole® blocked most: the top 5 in the medium size and the top 10 in the large size.

<p align="center">
  <img width="315" align="top" alt="Top blocked domains widget, medium" src="Assets/widget-top-blocked-medium.png"/>
  <img width="315" align="top" alt="Top blocked domains widget, large" src="Assets/widget-top-blocked-large.png"/>
</p>

## What's next?

Future versions could support other DNS providers, such as AdGuard Home and Technitium, on their own or side by side with Pi-hole®.

This is a wishlist, not a commitment, and demand decides the order. If you'd like to see any of these, open an [issue](https://github.com/pedrovieira/Holeberry/issues).

## FAQ

### Where are my Pi-hole credentials stored?
In the macOS **Keychain** — the same secure storage used by Mail, Safari, and your system. Holeberry never stores passwords in plain text.

### Can I use a Pi-hole without a password?
Yes. Password-less servers (no web password set) are fully supported for both v5 and v6: just leave the Credential field empty when adding a server. Holeberry stores no credential at all for such servers.

### What permissions does Holeberry need, and why?
- **Local Network**: required to connect to your Pi-hole servers.
- **Automation**: optional, to read the current tab in WebKit/Chromium-based browsers. macOS asks on first use.
- **Files & Folders** (macOS 27 and later): optional, to read the current tab in Firefox/Gecko-based browsers. Turn it on once under System Settings → Privacy & Security → Files & Folders (Holeberry → your browser). Holeberry links to that setting when access is blocked.

**Browser tab missing from the menu?** Check the permission for your browser, and check that browser-tab unblocking is on in Settings → General.

## Building from source

```bash
git clone https://github.com/pedrovieira/Holeberry.git
cd Holeberry
open Holeberry.xcodeproj
```

Select the **Holeberry** scheme and hit Run (⌘R). You need Xcode 27 or later. For tests, lint, and project generation, see [CONTRIBUTING.md](CONTRIBUTING.md#build-and-test).

## Contributing

Bug reports and feature requests are welcome via [issues](https://github.com/pedrovieira/Holeberry/issues). PRs should target the `main` branch, and the existing test suites should pass. AI-assisted contributions are welcome — if your PR was produced with AI assistance, please note it in the PR description and name the tool and model you used. Please open an issue first if you're planning something substantial — it saves both of us time.

## AI-assisted development

AI wrote most of the code in this project, and I want to be upfront about that. I directed and reviewed the architecture, the features, the scope, and the design at every step. AI just made it faster to get there.

## Acknowledgements

Built with [Sparkle](https://github.com/sparkle-project/Sparkle), [KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts), [Defaults](https://github.com/sindresorhus/Defaults), [SymbolPicker](https://github.com/SzpakKamil/SymbolPicker), [XcodeGen](https://github.com/yonaskolb/XcodeGen), [SwiftLint](https://github.com/realm/SwiftLint), and `swift-format`.

---

*Pi-hole® is a registered trademark of Pi-hole LLC. Holeberry is an independent project and is not affiliated with Pi-hole LLC.*
