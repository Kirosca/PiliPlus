<div align="center">
  <img width="160" height="160" src="assets/images/logo/logo.png" alt="PiliPlus logo" />
  <h1>PiliPlus (Custom Edition)</h1>
  <p>A customized third-party Bilibili client built with Flutter — <b>No Algo Recommendations · Custom Curated Feeds · Boolean Filter Syntax · 12-Tier Video Quality Scoring</b></p>

  <p>
    <a href="README.md">中文</a> | English
  </p>

  <p>
    <a href="https://github.com/Kirosca/PiliPlus/releases"><img src="https://img.shields.io/github/v/release/Kirosca/PiliPlus?include_prereleases&label=Release" alt="Latest Release" /></a>
    <a href="https://github.com/Kirosca/PiliPlus/stargazers"><img src="https://img.shields.io/github/stars/Kirosca/PiliPlus" alt="GitHub Stars" /></a>
    <a href="https://github.com/Kirosca/PiliPlus/releases"><img src="https://img.shields.io/github/downloads/Kirosca/PiliPlus/total" alt="GitHub Downloads" /></a>
    <img src="https://img.shields.io/github/repo-size/Kirosca/PiliPlus" alt="Repo Size" />
    <a href="LICENSE"><img src="https://img.shields.io/github/license/Kirosca/PiliPlus" alt="License" /></a>
  </p>
</div>

<br/>

<div align="center">
  <img src="assets/screenshots/510shots_so.png" width="32%" alt="mobile screenshot 1" />
  <img src="assets/screenshots/174shots_so.png" width="32%" alt="mobile screenshot 2" />
  <img src="assets/screenshots/850shots_so.png" width="32%" alt="mobile screenshot 3" />
  <br/>
  <img src="assets/screenshots/main_screen.png" width="96%" alt="desktop screenshot" />
</div>

<br/>

## Key Custom Features

> [!NOTE]
> This README describes the latest source code on `main` (upcoming **v2.2.2-v5**). Several features — including anti-algorithm search, 12-tier video quality scoring & cloud rule hot-updates, per-channel curated feed sorting/filters/templates, single-video blacklist, thumbnail watch-history progress bars, and instant local dimming — are not yet included in the current Release (`v2.1.2-v4`) and will ship in v5 (or can be tried now by building from `main`).

Built on top of upstream [bggRGjQaUbCoE/PiliPlus](https://github.com/bggRGjQaUbCoE/PiliPlus) with continuous upstream sync and deep customization focused on noise reduction and deliberate video discovery:

- **Multi-Channel Curated Feeds**: Create unlimited custom home tabs driven by keyword, `#tag`, `@author`, and `-exclusion` rules. Supports per-channel sort orders, publish-time/duration/zone filters, curated-only mode, 8 built-in preset templates, share-code/JSON import & export, serialized anti-rate-limit scheduling, and floating quick-refresh controls.
- **Anti-Algorithm Search & Boolean Filter Syntax**: Strips irrelevant algorithmic recommendations from Bilibili search by default; supports OR (`|`), AND, 3D exclusions (`-word`, `-#tag`, `-@author`), exact quotes, Traditional/Simplified Chinese normalization, and instant 0ms local dimming mode for non-matching results.
- **12-Tier Video Quality Scoring & Hot-Updated Rules**: Evaluates video quality across 8 core pages (Search, Curated Feeds, Hot, Ranking, Related, Must-Watch, Weekly, Space Search) with per-page toggles and multi-source ETag cloud rule hot-updates.
- **Distraction-Free Viewing & Utilities**: Top-level Custom Settings page, one-click comment/danmaku toggles (with separate dynamic/article comment switches), global single-video blacklist, cross-page watch-history progress bars on video thumbnails, and lossless offline cache MP4 export.
- **Full Cross-Device WebDAV Sync**: Single-file `piliplus_settings.json` backup/restore covering both upstream settings and all custom data (curated channels, video blacklist, quality/purification toggles) with instant runtime reload.

## Download & Platforms

- **GitHub Releases**: [Download Latest](https://github.com/Kirosca/PiliPlus/releases)
- **Gitee Mirror**: [piliplus_download Releases](https://gitee.com/Kirosca/piliplus_download/releases)
- **FAQ (Chinese)**: [docs/FAQ.md](docs/FAQ.md)

Supported platforms: **Android**, **Windows** (EXE / ZIP), **Linux** (AppImage / DEB / RPM / tar.gz), **macOS** (DMG; run `xattr -cr /Applications/PiliPlus.app` if Gatekeeper warns), and **iOS** (unsigned IPA).

## License & Credits

Licensed under **[GNU General Public License v3.0 (GPL-3.0)](LICENSE)**.

This project is a derivative work of [bggRGjQaUbCoE/PiliPlus](https://github.com/bggRGjQaUbCoE/PiliPlus), developed for personal interest and learning purposes only (please delete within 24 hours of downloading; no cracked/paywalled content is provided).

Thanks to:
- [bggRGjQaUbCoE/PiliPlus](https://github.com/bggRGjQaUbCoE/PiliPlus) · [orz12/PiliPalaX](https://github.com/orz12/PiliPalaX) · [guozhigq/pilipala](https://github.com/guozhigq/pilipala)
- [bilibili-API-collect](https://github.com/SocialSisterYi/bilibili-API-collect) · [media-kit](https://github.com/media-kit/media-kit) · [flutter_meedu_videoplayer](https://github.com/zezo357/flutter_meedu_videoplayer) · [dio](https://pub.dev/packages/dio)

## Star History

<a href="https://www.star-history.com/#Kirosca/PiliPlus&Date">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=Kirosca/PiliPlus&type=Date&theme=dark" />
    <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/svg?repos=Kirosca/PiliPlus&type=Date" />
    <img alt="Star History Chart" src="https://api.star-history.com/svg?repos=Kirosca/PiliPlus&type=Date" />
  </picture>
</a>
