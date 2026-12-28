<p align="center"><img src="docs/screenshots/icon.png" width="92" alt=""></p>
<h1 align="center">TokenBar</h1>
<p align="center">
  <strong>An open-source macOS menu bar app for tracking AI coding usage.</strong><br>
  <sub>macOS 14+ &nbsp;·&nbsp; Apple Silicon &nbsp;·&nbsp; MIT</sub>
</p>
<p align="center"><b>English</b> · <a href="README.ko.md">한국어</a> · <a href="README.zh-TW.md">繁體中文</a> · <a href="README.zh-CN.md">简体中文</a></p>

<p align="center">
  <img src="docs/screenshots/dashboard.png" width="100%" alt="TokenBar showing estimated costs for nine models, daily token usage by model and a 3D activity chart with 30 days of sample data">
</p>

TokenBar reads the session logs that **Claude Code**, **Codex**, **Cursor**, **OpenCode**, **Gemini CLI** and other tools already save on your Mac. Put today’s tokens, estimated cost, live tokens per minute or remaining quota in the menu bar. The meter fills as your token rate climbs.

## Inside the dashboard

Click the menu bar icon to see all your tools together, or pick one to narrow the view.

- **Usage** — Switch between a trend line, stacked bars, a heatmap and a 3D activity graph. In **Bars**, compare tokens or estimated cost by model or agent over the last 7, 14 or 30 days. Hover over a day to see its top contributors or click the bar for the full breakdown.
- **Quota** — Check when your allowance resets and compare the current pace with past sessions on supported subscriptions.
- **Cost** — Rank models and agents by estimated spend, then inspect input, output and cache tokens.

<details>
<summary><strong>View screenshots</strong> · Overview, Quota, Hourly, Agents and Settings</summary>

<p align="center"><sub>All screenshots use sample data.</sub></p>
<table>
  <tr>
    <td align="center" width="50%"><b>Overview</b><br>Today’s usage and tightest limits<br><br><img src="docs/screenshots/overview.png" width="340" alt="Usage trend and remaining quotas"></td>
    <td align="center" width="50%"><b>Quota</b><br>Session and weekly resets<br><br><img src="docs/screenshots/quota.png" width="340" alt="Claude Code session quota over time"></td>
  </tr>
  <tr>
    <td align="center"><b>Hourly</b><br>Token volume and cost by hour<br><br><img src="docs/screenshots/hourly.png" width="340" alt="Hourly usage timeline"></td>
    <td align="center"><b>Agents</b><br>Messages, tokens and cost per agent<br><br><img src="docs/screenshots/agents.png" width="340" alt="Agent cost breakdown"></td>
  </tr>
  <tr><td colspan="2" align="center"><b>Settings</b><br>Choose a menu bar title, icon and animation pace<br><br><img src="docs/screenshots/settings.png" width="760" alt="Menu bar settings with Meter selected"></td></tr>
</table>
</details>

While the dashboard is open, press <kbd>⌘</kbd> + <kbd>1</kbd> for all tools, <kbd>⌘</kbd> + <kbd>2</kbd>–<kbd>9</kbd> to select a tool, or <kbd>⌘</kbd> + <kbd>G</kbd> to cycle charts in Overview.

## Install or update

**First install:** Download the DMG from the [latest release](https://github.com/ddarkr/TokenBar/releases/latest). Quit any older copy, open the DMG and drag `TokenBar.app` into Applications. Versions before 2.5.0 need one manual upgrade. Ad-hoc builds aren’t notarized by Apple. If Gatekeeper blocks the first launch, use **System Settings → Privacy & Security → Open Anyway** only if you trust the download.

**Updates:** By default, Sparkle checks GitHub Releases daily for stable updates, downloads them and installs them when you quit TokenBar. In **Settings → About**, you can turn off automatic installation or automatic checks, or check now. Updates keep your settings and local usage history.

**From source:** Install Xcode 27 and Rust, then run this from the repository root:

```sh
make bundle
```

Quit TokenBar and copy `dist/TokenBar.app` into Applications. Source builds without an [update feed and public key](docs/knowledge/release.md#sparkle-setup) require manual updates.

## Data and network access

TokenBar parses logs and stores usage history on your Mac. It can fetch model prices over the network and uses your signed-in account to query supported providers for live quotas. Cost estimates may differ from your bill.

## License and credits

[MIT License](LICENSE) · [Contributing](CONTRIBUTING.md) · [Developer documentation](docs/knowledge/README.md)

TokenBar builds on Nanako’s native macOS rewrite of a fork of handlecusion’s tokcat. The Rust engine derives from Junho Yeo’s tokscale and Nanako’s tokscale-core fork. The menu bar cat and quota projections draw inspiration from Takuto Nakamura’s RunCat and Peter Steinberger’s CodexBar, respectively.
