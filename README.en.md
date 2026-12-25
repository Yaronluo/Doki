<div align="center">

<img src="docs/assets/doki-icon.png" width="116" height="116" alt="Doki App Icon" />

# Doki

**Your personal Apple cinema for anime.**

*A native anime client crafted for Apple TV, iPhone, and Apple Silicon Mac.*

<p>
  <a href="README.md">简体中文</a> · <b>English</b>
</p>

<p>
  <img src="https://img.shields.io/badge/Platform-tvOS%2026%2B%20%7C%20iOS%2026%2B%20%7C%20macOS%2026%2B-0A84FF?style=flat-square&logo=apple&logoColor=white" alt="Platforms" />
  <img src="https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6" />
  <img src="https://img.shields.io/badge/Design-Liquid%20Glass%20%26%20Metal-AF52DE?style=flat-square" alt="Liquid Glass & Metal" />
  <img src="https://img.shields.io/badge/Sources-Zero%20Built--in%20Rules-34C759?style=flat-square" alt="Zero Built-in Rules" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-5856D6?style=flat-square" alt="MIT License" /></a>
</p>

<p>
  <a href="#screenshots">Screenshots</a> ·
  <a href="#why-doki">Why Doki</a> ·
  <a href="#tailored-for-every-screen">Three Platforms</a> ·
  <a href="#getting-started">Getting Started</a> ·
  <a href="#contributing--building-from-source">Contributing &amp; Build</a> ·
  <a href="#acknowledgements--license">License &amp; Disclaimer</a>
</p>

</div>

---

Opening **Doki** feels like stepping into a private anime theater built just for your Apple devices.

Every series paints the screen in its own ambient palette extracted from high-resolution artwork. From **Apple TV 4K** in your living room, to **iPhone** in your pocket, to **Apple Silicon Mac** on your desk, each app is crafted natively from the ground up with Apple's **Liquid Glass** aesthetic — never a cramped one-size-fits-all port.

**No NAS, no home server, and no always-on backend required.** Jump straight in to browse seasonal anime, explore curated Studio Halls like Kyoto Animation, sync your watchlist with **Bangumi**, watch silky-smooth **DanDanPlay danmaku**, sharpen classic shows with **real-time Metal super-resolution**, and on iPhone chat with a context-aware **AI Companion** who actually knows what you're watching.

> [!NOTE]
> **Clean by Design · Zero Built-in Sources**: The main Doki repository ships with **zero built-in streaming site rules**. You can subscribe to the separately maintained [doki-sources](https://github.com/Yaronluo/doki-sources) feed or add any public HTTPS subscription URL (compatible with Doki, Kazumi, Animeko, and MacCMS). See the [Source Subscription Specification](Sources/OnlineRules/README.md).

### Platform Status, Priority & Installation Notes

- **Maintenance Priority: `iPhone > Mac >> Apple TV`** — **iPhone** and **Mac** are the primary focus with fewer bugs and a more polished day-to-day experience. **Apple TV (tvOS)** is not a primary focus right now and may have more bugs; fixes will still arrive gradually, and if you urgently rely on Apple TV, feel free to pull the source code and submit a PR.
- **Installation** — **Only macOS can be installed and used directly.** Both **iPhone** and **Apple TV** are not on the App Store and require sideloading or building/signing yourself with Xcode.
- **AI Companion Scope** — **The AI Companion (*Doki-chan*) is currently iPhone-only** and is not yet available on Mac or Apple TV.

---

## Screenshots

> Every screenshot is captured from live **Bangumi + TMDB + DanDanPlay** data and automatically adapts to your GitHub Light / Dark theme.

### Apple TV (Living-Room 4K Cinema)

<table>
  <tr>
    <td width="50%" align="center">
      <img src="docs/assets/screenshots/tv-detail-frieren.jpg" alt="Apple TV 4K Cinema Detail" width="100%" />
      <br />
      <sub><b>Your 4K Living-Room Theater</b> · Textless cinema stills, official transparent logos &amp; soft ambient glow</sub>
    </td>
    <td width="50%" align="center">
      <img src="docs/assets/screenshots/tv-studio-kyoani.jpg" alt="Apple TV Studio Hall" width="100%" />
      <br />
      <sub><b>Curated Studio Halls</b> · Explore Kyoto Animation, ufotable &amp; MAPPA with signature works and pilgrimage progress</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/assets/screenshots/tv-broadcast-dark.jpg" />
        <source media="(prefers-color-scheme: light)" srcset="docs/assets/screenshots/tv-broadcast-light.jpg" />
        <img src="docs/assets/screenshots/tv-broadcast-dark.jpg" alt="Apple TV 4K Broadcast Cinema Calendar" width="100%" />
      </picture>
      <br />
      <sub><b>What's Airing Tonight, at a Glance</b> · Glide across full-bleed focus stills and press Play to watch instantly</sub>
    </td>
    <td width="50%" align="center">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/assets/screenshots/tv-catalog-dark.jpg" />
        <source media="(prefers-color-scheme: light)" srcset="docs/assets/screenshots/tv-catalog-light.jpg" />
        <img src="docs/assets/screenshots/tv-catalog-dark.jpg" alt="Apple TV Catalog Focus Wall" width="100%" />
      </picture>
      <br />
      <sub><b>Effortless Remote Focus Wall</b> · Filter by genre, year, season, or rating without ever losing your place</sub>
    </td>
  </tr>
</table>

### Apple Silicon Mac (Desktop Elegance Meets Speed)

<table>
  <tr>
    <td width="50%" align="center">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/assets/screenshots/mac-detail-frieren-dark.jpg" />
        <source media="(prefers-color-scheme: light)" srcset="docs/assets/screenshots/mac-detail-frieren-light.jpg" />
        <img src="docs/assets/screenshots/mac-detail-frieren-dark.jpg" alt="macOS Dynamic-Tint Anime Detail" width="100%" />
      </picture>
      <br />
      <sub><b>A Palette for Every Story</b> · Live color extraction from artwork, episode stills &amp; auto-matched danmaku</sub>
    </td>
    <td width="50%" align="center">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/assets/screenshots/mac-studio-kyoani-dark.jpg" />
        <source media="(prefers-color-scheme: light)" srcset="docs/assets/screenshots/mac-studio-kyoani-light.jpg" />
        <img src="docs/assets/screenshots/mac-studio-kyoani-dark.jpg" alt="macOS Studio Hall" width="100%" />
      </picture>
      <br />
      <sub><b>Anime Studio Halls</b> · Ambient studio canvas, signature works showcase &amp; full chronological archive</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/assets/screenshots/mac-broadcast-desk-dark.jpg" />
        <source media="(prefers-color-scheme: light)" srcset="docs/assets/screenshots/mac-broadcast-desk-light.jpg" />
        <img src="docs/assets/screenshots/mac-broadcast-desk-dark.jpg" alt="macOS Broadcast Desk" width="100%" />
      </picture>
      <br />
      <sub><b>24-Hour Broadcast Desk</b> · Scrub the timeline rail to preview tonight's episodes or flip to a full weekly matrix</sub>
    </td>
    <td width="50%" align="center">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/assets/screenshots/mac-catalog-inspector-dark.jpg" />
        <source media="(prefers-color-scheme: light)" srcset="docs/assets/screenshots/mac-catalog-inspector-light.jpg" />
        <img src="docs/assets/screenshots/mac-catalog-inspector-dark.jpg" alt="macOS Catalog with Native Inspector" width="100%" />
      </picture>
      <br />
      <sub><b>Fast Desktop Catalog</b> · Instant multi-filters and press <code>Space</code> to open the side quick-look inspector</sub>
    </td>
  </tr>
</table>

### iPhone (Liquid Glass Cinema in Your Pocket)

<table>
  <tr>
    <td width="25%" align="center">
      <img src="docs/assets/screenshots/ios-detail-frieren.jpg" alt="iPhone Immersive Anime Detail" width="100%" />
      <br />
      <sub><b>Immersive Detail</b><br />Full-bleed art &amp; Liquid Glass chrome</sub>
    </td>
    <td width="25%" align="center">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/assets/screenshots/ios-broadcast-dark.jpg" />
        <source media="(prefers-color-scheme: light)" srcset="docs/assets/screenshots/ios-broadcast-light.jpg" />
        <img src="docs/assets/screenshots/ios-broadcast-dark.jpg" alt="iPhone ON-AIR Broadcast Console" width="100%" />
      </picture>
      <br />
      <sub><b>ON-AIR Broadcast</b><br />Glowing timeline &amp; one-hand fan date dial</sub>
    </td>
    <td width="25%" align="center">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/assets/screenshots/ios-catalog-dark.jpg" />
        <source media="(prefers-color-scheme: light)" srcset="docs/assets/screenshots/ios-catalog-light.jpg" />
        <img src="docs/assets/screenshots/ios-catalog-dark.jpg" alt="iPhone Anime Catalog" width="100%" />
      </picture>
      <br />
      <sub><b>Clean Poster Wall</b><br />Distraction-free grid with 2/3-column view</sub>
    </td>
    <td width="25%" align="center">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/assets/screenshots/ios-ai-chat-dark.jpg" />
        <source media="(prefers-color-scheme: light)" srcset="docs/assets/screenshots/ios-ai-chat-light.jpg" />
        <img src="docs/assets/screenshots/ios-ai-chat-dark.jpg" alt="iPhone AI Companion Glass Stage" width="100%" />
      </picture>
      <br />
      <sub><b>AI Companion</b><br />Frosted glass overlay that knows your taste</sub>
    </td>
  </tr>
</table>

<details>
<summary><b>More Real-Data Highlights (iPhone Kyoto Animation Hall &amp; Apple TV Violet Evergarden 4K Detail)</b></summary>
<br />
<table>
  <tr>
    <td width="30%" align="center">
      <img src="docs/assets/screenshots/ios-studio-kyoani.jpg" alt="iPhone Kyoto Animation Studio Hall" width="100%" />
      <br />
      <sub><b>iPhone Studio Hall</b> · Soft-blurred brand mist &amp; 16:9 widescreen signature works carousel</sub>
    </td>
    <td width="70%" align="center">
      <img src="docs/assets/screenshots/tv-detail-violet.jpg" alt="Apple TV Violet Evergarden Cinema Detail" width="100%" />
      <br />
      <sub><b>Apple TV Cinema Detail</b> · Textless 4K stills with effortless living-room typography</sub>
    </td>
  </tr>
</table>
</details>

---

## Why Doki

### 1. Designed Like an Art Book, Not a Spreadsheet

- **Every anime gets its own color world**: Doki samples each poster and episode still to tint the page in a soft, harmonious atmosphere — crisp in Light Mode, rich in Dark Mode (plus optional Pure Black OLED).
- **Textless HD stills & official logos**: Pairs **Bangumi's** ratings, reviews, and community tracking with **TMDB's** clean artwork, episode stills, and transparent title logos.
- **Tactile Apple-native craft**: Built natively for OS 26 **Liquid Glass**, smooth zoom transitions, and a custom prism-lattice reveal animation, while fully respecting Reduce Motion and Reduce Transparency.

### 2. Explore the Whole Anime Universe

- **20 Curated Studio Halls**: Step into dedicated showcases for Kyoto Animation, ufotable, MAPPA, BONES, MADHOUSE, and more — complete with official wordmarks, signature works, studio history, genre DNA, and your personal **studio pilgrimage progress**.
- **Search everything in one place**: A single search concurrently finds **Anime, Studios, Voice Actors, Staff, and Characters**. Tap any voice actor or director to explore their complete career chronology.
- **Broadcast calendars you'll actually enjoy opening**: A 4K theater lobby on Apple TV, a one-handed **radial fan date dial & glowing timeline** on iPhone, and an interactive **24-hour hover timeline & weekly matrix** on Mac.

### 3. An AI Companion Who Actually Watches Anime With You (iPhone Only)

- **Summon anywhere with frosted glass**: Tap the corner orb on Discover, Broadcast, Detail, or Studio pages — she already knows the show you're looking at, with no copy-pasting needed.
- **Smart recommendations & watch-order guides**: Suggests shows tailored to your Bangumi watchlist, maps out *Main Series → Sequels → Movies* roadmaps, and returns tappable rich anime cards that jump straight to detail pages.
- **Character contracts & Tea Party mode**: Chat with the built-in *Doki-chan*, form contracts with favorite anime characters with custom avatars, or invite two characters into a **Tea Party** together.
- **In-player frame watch-along**: Capture the current video frame right inside the player to discuss a scene together. Bring your own API key for DeepSeek, OpenAI, Claude, Gemini, OpenAI-compatible gateways, or local Ollama — stored safely in your device Keychain.

### 4. Cinema Playback, Silky Danmaku & Real-Time Upscaling

- **Thoughtful playback controls**: Automatic intro/outro skipping (while smartly preserving post-credits scenes), background source probing with seamless progress-preserving switching, gesture controls, A-B looping, frame stepping, external `.srt/.vtt` subtitles, and AirPlay. On iPhone, the seek bar weaves in a **live danmaku hype curve** so you can spot iconic moments instantly.
- **High-FPS DanDanPlay danmaku**: Auto-matches episodes with smooth, subtitle-safe scrolling, per-source toggles and `±300s` timing offsets, burst deduplication, Traditional/Simplified conversion, and keyword/regex filters (*view-only across all platforms*).
- **Make classic anime look crisp again**: Apple Silicon GPU-accelerated real-time enhancement offers **2× anime super-resolution (ArtCNN)**, light sharpening, debanding, and HDR tone boost — with live split-screen comparison so you can see the difference immediately.

### 5. Standalone Today, Seamlessly Synced Whenever You Want

- **Zero backend required**: Works out of the box with no NAS or always-on PC. Sign in with **Bangumi** to sync watchlists, ratings, reviews, and watched episodes — or browse freely as a guest.
- **Open external subscriptions**: Zero built-in streaming rules. Paste any public HTTPS subscription URL (Doki, Kazumi, Animeko, or MacCMS) or open `doki://subscribe` preview links with full confirmation before adding.
- **Optional millisecond cross-device sync**: Watching on Apple TV, iPhone, and Mac? Pair with our tiny zero-dependency `SyncServer` to keep exact playback timestamps, history, source subscriptions, and danmaku filters in sync across every screen.

---

## Tailored for Every Screen

| Device | Status &amp; Installation | Best For | Signature Experience |
|---|---|---|---|
| **iPhone** (`iOS 26.0+`) | **Top Priority** · Fewer bugs<br/>Requires sideloading or Xcode signing | Commutes &amp; cozy watching | 4+1 Liquid Glass tab bar with floating search orb; **one-hand fan date dial**; dark Liquid Glass landscape player with **danmaku hype curve** &amp; touch gestures; **exclusive AI Companion**; **offline downloads with danmaku snapshots**; Home/Lock Widgets, Live Activities, airing reminders &amp; danmaku screenshots |
| **Apple Silicon Mac** (`macOS 26.0+`) | **Primary Focus** · Fewer bugs<br/>**Direct install, ready to use** | Desktop multitasking | Native sidebar &amp; `Space` quick-look inspector; **24h Broadcast Desk** &amp; weekly matrix; **always-on-top floating mini player with danmaku**; menu bar tonight-airing companion; **drag local videos to attach danmaku**; Spotlight search &amp; full keyboard shortcuts |
| **Apple TV** (`tvOS 26.0+`) | **Lower Priority** · May have more bugs (slow fixes, PRs welcome)<br/>Requires sideloading or Xcode signing | 4K couch cinema | Translucent sidebar &amp; effortless focus navigation; **4K Broadcast Cinema** with Play-button instant launch; native AVKit menus &amp; swipe-down *Chapters / Episode / Episodes* panels; TopShelf continue-watching; HLG HDR |

---

## Getting Started

### Supported Devices

- **Supported**: Apple TV (`tvOS 26.0+`), iPhone (`iOS 26.0+`), Apple Silicon Mac (`macOS 26.0+`, `arm64`)
- **Not currently targeted**: Dedicated iPad multi-column layout, Intel Macs, non-Retina 1x displays

### Add Playback Sources in 10 Seconds

The main Doki repo ships zero built-in site rules. A separately maintained public subscription feed is available at **[Yaronluo/doki-sources](https://github.com/Yaronluo/doki-sources)** — rule updates apply automatically when you refresh in-app, with no app rebuild needed:

1. Open Doki → **Settings → Sources → Subscriptions → Add Subscription URL**
2. Paste either URL below, tap **Fetch & Preview**, and confirm:

```text
# CDN Accelerated (jsDelivr, Recommended)
https://cdn.jsdelivr.net/gh/Yaronluo/doki-sources@main/doki-sources.json

# GitHub Raw (Fallback)
https://raw.githubusercontent.com/Yaronluo/doki-sources/main/doki-sources.json
```

> **Tip**: On iPhone and Mac, you can also use the `doki://subscribe` deep links on [doki-sources](https://github.com/Yaronluo/doki-sources) for one-tap preview confirmation. Doki also natively supports community **Kazumi rule repos (`index.json`)**, **Animeko bundles**, and **MacCMS JSON** feeds.

### Optional Services (100% Under Your Control)

| Feature | How to Enable | Guide |
|---|---|---|
| **Online Playback Sources** | Add the [doki-sources](https://github.com/Yaronluo/doki-sources) URL above or any compatible HTTPS subscription feed | [Subscription Spec](Sources/OnlineRules/README.md) |
| **Watchlist & Ratings** | Browse public catalogs with zero keys; sign in to Bangumi (email/OTP or personal token in system Keychain) to sync collections | [SETUP §3](docs/SETUP.md#3-服务凭据与账号) |
| **HD Artwork & Danmaku** | Add your own TMDB / DanDanPlay credentials in *Settings → Custom Credential Overrides*, or host a personal Cloudflare Worker Relay | [Relay Config Template](docs/build-config.example.json) |
| **AI Companion (iPhone Only)** | Add your own API key in iPhone *Settings → Companion* (DeepSeek / OpenAI / Claude / Gemini / local Ollama) | [Project Spec](docs/PROJECT_SPEC.md) |
| **Cross-Device Sync (Optional)** | Self-host the zero-dependency Python 3 + SQLite `SyncServer` (VPS + Cloudflare Tunnel recommended) | [SyncServer Guide](SyncServer/README.md) |

<details>
<summary><b>Frequently Asked Questions (FAQ)</b></summary>

- **Why are there no playback sources right after installing?**
  The main Doki repository intentionally ships zero built-in streaming rules. Follow *Add Playback Sources in 10 Seconds* above to subscribe to [doki-sources](https://github.com/Yaronluo/doki-sources) or any compatible community feed (Kazumi / Animeko / MacCMS).
- **Can I use Doki without Bangumi, TMDB, or DanDanPlay credentials?**
  Yes. Public Bangumi catalogs, search, and broadcast schedules work out of the box with zero keys. Adding free personal TMDB / DanDanPlay keys (or a self-hosted Cloudflare Relay) unlocks full textless HD stills, studio wordmarks, and live danmaku.
- **How do I install Doki on Mac, iPhone, or Apple TV?**
  **macOS can be installed (or built from source) and used directly.** **iPhone** and **Apple TV** are not on the App Store and require sideloading or signing/building with Xcode using your own Apple Team ID.
- **Do all three platforms share the same stability and maintenance pace?**
  No. Maintenance priority is **iPhone > Mac >> Apple TV**: iPhone and Mac are the primary focus with fewer bugs, while Apple TV is lower priority and may currently have more bugs (fixes are still planned gradually; PRs are very welcome if you need Apple TV fixes urgently). The AI Companion is also currently iPhone-only.
- **Why does Doki require OS 26.0+ and skip iPad multi-column / Intel Macs?**
  Doki's interface and video pipeline rely heavily on OS 26 Liquid Glass APIs and Apple Silicon Metal acceleration; keeping a focused baseline ensures native speed and polish across Apple TV, iPhone, and Apple Silicon Mac.
- **Does Doki support posting danmaku, BitTorrent/magnet links, or Emby/Jellyfin/NAS?**
  No. Doki is designed as a lightweight, zero-backend anime client focused purely on viewing — danmaku posting, BT/PT, seeding, and server-side transcoding are intentionally out of scope.

</details>

---

## Contributing & Building from Source

Contributors — including those developing with **AI coding agents** — are warmly welcome! Before setting up TMDB / DanDanPlay / Cloudflare Relay, deploying optional servers, or opening a PR, please check **[CONTRIBUTING.md](CONTRIBUTING.md)** (Simplified Chinese, covering AI agent onboarding prompts, service setup, architecture guardrails, and verification).

Doki is written in **Swift 6** (`SWIFT_STRICT_CONCURRENCY: complete`) and generated declaratively via [`project.yml`](project.yml) + XcodeGen. All three native apps share seven platform-neutral Swift packages:

```mermaid
flowchart TB
    subgraph Clients["Native Apple Clients"]
        TV["DokiTV + TopShelf<br/>tvOS 26.0+"]
        IOS["DokiiOS + Widget / Live Activity<br/>iOS 26.0+"]
        MAC["DokiMac + Menu Bar Helper<br/>macOS 26.0+ (arm64)"]
    end

    subgraph Packages["Packages/ Pure Swift 6 Core"]
        AppCore["DokiAppCore<br/>App & Playback State Machines"]
        UI["DokiUI<br/>Design Tokens · Studio Stages · Shaders"]
        Core["DokiCore<br/>Bangumi · TMDB · Rules · SQLite WAL"]
        AI["DokiAI<br/>Multi-LLM Protocols · SSE · Agent Tools"]
        Play["DokiPlayback<br/>Timeline · HLS Ad-Strip · Range Proxy"]
        DM["DokiDanmaku<br/>Track Scheduler · Clock Smoother · Filters"]
        VE["DokiVideoEnhance<br/>FP16 Metal · ArtCNN 2× SR · HDR"]
    end

    subgraph Services["External APIs & Optional Self-Hosted Services"]
        BGM["Bangumi & bgmlist<br/>Catalog · Watchlists · Schedules"]
        TMDB["TMDB & DanDanPlay<br/>Direct or Cloudflare Relay"]
        SUB["User HTTPS Subscriptions<br/>Doki / Kazumi / Animeko / MacCMS"]
        SYNC["SyncServer v4 (Optional)<br/>Python 3 + SQLite WAL"]
    end

    TV & IOS & MAC --> AppCore
    TV & IOS & MAC --> UI
    TV & IOS & MAC --> VE
    AppCore --> Core & AI & Play & DM
    Core --> BGM & TMDB & SUB & SYNC
```

### Build from Source

Requires **Xcode `27.3+`** (with iOS / tvOS Simulator runtimes), **[XcodeGen](https://github.com/yonaskolb/XcodeGen) `2.43+`**, and **Python 3**.

```sh
# 1. Clone and generate the Xcode project (never hand-edit project.pbxproj)
git clone https://github.com/Yaronluo/Doki.git
cd Doki
xcodegen generate --spec project.yml

# 2. Open in Xcode and run DokiMacApp, DokiiOS, or DokiTV
open Doki.xcodeproj
```

Or use the included thermal-friendly CLI build lanes (defaults to 4 jobs for fanless MacBook Airs; override with `DOKI_BUILD_JOBS=8`):

```sh
# Fast incremental macOS app build
scripts/mac-lane.sh build-app

# Build optimized local macOS app and install to ~/Applications/Doki.app
scripts/mac-lane.sh install-personal --launch

# Run pure-Swift host unit tests
swift test --package-path Packages/DokiCore -j 4
```

<details>
<summary><b>Device Signing, Repository Layout &amp; Developer Docs</b></summary>

#### Physical Device Signing (Optional)

Simulator targets and local macOS `Debug`/`Personal` builds compile out of the box. For physical iPhone/Apple TV deployment or `Release`:

```sh
cp Config/Signing.local.example.xcconfig .local/Signing.xcconfig
chmod 600 .local/Signing.xcconfig
# Replace YOUR_APPLE_TEAM_ID in .local/Signing.xcconfig with your Apple Developer Team ID
```

#### Repository Layout

| Path | Purpose |
|---|---|
| `App/tvOS` + `App/TopShelf` | Apple TV client and TopShelf extension |
| `App/iOS` + `App/Widget` | iPhone client, Home/Lock Screen Widgets, and Live Activities |
| `App/macOS` | Apple Silicon Mac desktop client and menu bar helper |
| `App/AppleShared` | Shared iOS/macOS adapters (Metal shaders, dynamic tinting, `WKWebView` sniffer, danmaku screenshots, external subtitles) |
| `Packages/DokiCore` | Domain models, Bangumi/TMDB/DanDanPlay clients, rule parser/matcher, and SQLite WAL persistence |
| `Packages/DokiAppCore` | Platform-independent app and player state machines (zero SwiftUI/UIKit/AppKit dependencies) |
| `Packages/DokiAI` | Multi-provider LLM client, SSE parser, GFM Markdown parser, and AI agent services |
| `Packages/DokiPlayback` | Playback sessions, checkpoints, skip coordinator, HLS ad removal, and local loopback media proxy |
| `Packages/DokiDanmaku` | Danmaku normalization, per-source offsets, track layout scheduler, and media clock smoothing |
| `Packages/DokiUI` | Shared SwiftUI design tokens, dynamic color palettes, and animation primitives |
| `Packages/DokiVideoEnhance` | Native FP16 Metal enhancement pipeline, ArtCNN tiled super-resolution, and HDR rendering |
| `SyncServer/` | Optional zero-dependency Python 3 + SQLite WAL sync server (`/v2/sync`) |
| `scripts/cloudflare/` | Optional Cloudflare Worker relay signing and edge SWR caching scripts |
| `Sources/OnlineRules/` | External source subscription format specification (zero bundled site rules) |
| `docs/` | Project specification, build/setup guide, and live handoff status |

#### Detailed Engineering Docs (Simplified Chinese)

- **[Contributing & AI Collaboration Guide](CONTRIBUTING.md)** — Start here: local setup, TMDB/DanDanPlay/Relay, optional servers, guardrails & PR checks
- [Development & Build Setup](docs/SETUP.md) — Toolchain, signing, build lanes, simulator tests & Cloudflare Relay
- [Project Specification](docs/PROJECT_SPEC.md) — Product scope, architecture boundaries, Apple-native UI contracts & protocols
- [Current Status](docs/handoff/CURRENT_STATE.md) — Live delivery status across platforms, verification baseline & open items
- [Engineering Guidelines](AGENTS.md) — Contributor & AI coding workflow conventions
- [Documentation Index](docs/README.md) — Active documents and read-only historical archives

</details>

---

## Acknowledgements & License

### Upstream Data & Open-Source Credits

Doki builds upon open-source projects and community infrastructure (full attributions in [NOTICE.md](NOTICE.md)):

- **[Bangumi](https://bgm.tv)** & **[bangumi/Archive](https://github.com/bangumi/Archive)** — Anime metadata, episodes, ratings, collections, and archive datasets
- **[TMDB](https://www.themoviedb.org)** — High-resolution stills, clean artwork, studio wordmarks, and localized metadata (*This product uses the TMDB API but is not endorsed or certified by TMDB.*)
- **[DanDanPlay](https://www.dandanplay.com)** — Open danmaku network and episode matching API
- **[bangumi-data](https://github.com/bangumi-data/bangumi-data)** & **[bgmlist](https://bgmlist.com)** — Broadcast schedules and multilingual search alias seeds (CC BY 4.0)
- **[TheIntroDB](https://theintrodb.org)**, **[AniSkip](https://aniskip.com)** & **[ARM](https://arm.haglund.dev)** — Community intro/outro skip timestamps and ID mapping APIs
- **[ArtCNN](https://github.com/Artoriuz/ArtCNN)** & **[Anime4K](https://github.com/bloc97/Anime4K)** — Real-time anime super-resolution weights and shader architecture inspiration (MIT)
- **[SwiftSoup](https://github.com/scinfu/SwiftSoup)** — Pure Swift HTML/CSS parser (MIT)
- **[Kazumi](https://github.com/Predidit/Kazumi)** & **[Animeko](https://github.com/open-ani/animeko)** — Community subscription format compatibility and ecosystem inspiration (no upstream code included)

### License, Security & Disclaimer

- Source code is licensed under the **[MIT License](LICENSE)**; third-party components and external data sources remain subject to their respective terms listed in [NOTICE.md](NOTICE.md). Please report security vulnerabilities privately via [SECURITY.md](SECURITY.md).
- Doki is strictly a client application. It **does not host, provide, or distribute any media content**, ships **zero built-in streaming site rules**, and does not implement BitTorrent/PT, magnet downloads, seeding, or server-side transcoding.
- Users are solely responsible for any external subscription URLs, API credentials, or media sources they configure. Please comply with applicable local laws and support official anime releases.
- All anime posters, stills, characters, and titles shown in screenshots remain the copyright of their respective owners and production committees, displayed solely to demonstrate the client UI. Apple, Apple TV, iPhone, and macOS are trademarks of Apple Inc.; Doki is not affiliated with or endorsed by Apple, Bangumi, TMDB, or DanDanPlay.
- This project is provided for educational exploration of multi-platform native Apple development and lawful personal use.
