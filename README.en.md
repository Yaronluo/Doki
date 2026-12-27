<div align="center">

<img src="docs/assets/doki-icon.png" width="116" height="116" alt="Doki App Icon" />

# Doki

**Your personal Apple cinema for anime.**

*A native anime client crafted for iPhone, Apple Silicon Mac, and Apple TV.*

<p>
  <a href="README.md">简体中文</a> · <b>English</b>
</p>

<p>
  <img src="https://img.shields.io/badge/Platform-iOS%2026%2B%20%7C%20macOS%2026%2B%20%7C%20tvOS%2026%2B-0A84FF?style=flat-square&logo=apple&logoColor=white" alt="Platforms" />
  <img src="https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square&logo=swift&logoColor=white" alt="Swift 6" />
  <img src="https://img.shields.io/badge/Design-Liquid%20Glass%20%26%20Metal-AF52DE?style=flat-square" alt="Liquid Glass & Metal" />
  <img src="https://img.shields.io/badge/Sources-Zero%20Built--in%20Rules-34C759?style=flat-square" alt="Zero Built-in Rules" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-5856D6?style=flat-square" alt="MIT License" /></a>
</p>

<p>
  <a href="#read-first-how-to-unlock-the-full-doki-experience">Full-Experience Setup</a> ·
  <a href="#beginner-friendly-copy--paste-to-any-ai-for-1-on-1-setup">Beginner AI Setup</a> ·
  <a href="#out-of-the-box-incomplete-vs-fully-configured">Version Comparison</a> ·
  <a href="#screenshots">Screenshots</a> ·
  <a href="#why-doki">Why Doki</a> ·
  <a href="#tailored-for-every-screen">Three Platforms</a> ·
  <a href="#frequently-asked-questions-faq">FAQ</a> ·
  <a href="#contributing--building-from-source">Contributing &amp; Build</a> ·
  <a href="#acknowledgements--license">License &amp; Disclaimer</a>
</p>

</div>

---

Opening **Doki** feels like stepping into a private anime theater built just for your Apple devices — crafted natively from the ground up with Apple's **Liquid Glass** and **Metal** across **iPhone**, **Apple Silicon Mac**, and **Apple TV 4K**, with **no NAS or always-on backend required**. Enjoy textless 4K stills, dynamic ambient palettes, **Bangumi** watchlist sync, silky-smooth **DanDanPlay danmaku**, **ArtCNN 2× real-time super-resolution**, and a three-platform **AI Companion & AI search suite**.

---

## Read First: How to Unlock the Full Doki Experience

> [!IMPORTANT]
> **Please complete the setup steps below before using Doki!**
> By design, Doki is a clean open-source client: **the source repository ships zero built-in streaming site rules, and public builds ship zero bundled third-party API keys, accounts, or public cloud servers** *(Note: prebuilt **GitHub Releases** packages come pre-populated with the public [doki-sources](https://github.com/Yaronluo/doki-sources) subscription URL so you can refresh sources right away and remove/replace it anytime; building from source requires adding a feed once).*
> **You must complete the configuration checklist below to unlock every feature and get the full, best-in-class cinema experience shown in the screenshots. Otherwise, running Doki unconfigured gives you an incomplete, stripped-down version missing textless 4K artwork, live danmaku, watchlist sync, AI Companion/search, cross-device continuity (and online playback if built from source).**

### Why Doesn't Doki Bundle Everything Out of the Box?

- **Why keep streaming rules out of the source repo?** — To keep the open-source codebase clean and compliant without hosting or hardcoding third-party media sites. Separating rules into an external subscription feed (like [doki-sources](https://github.com/Yaronluo/doki-sources)) also means broken sites can be fixed with a single in-app refresh instead of rebuilding or reinstalling the app. For convenience, **prebuilt GitHub Releases** pre-configure the public subscription URL (removable at any time).
- **Why not bundle TMDB / DanDanPlay / AI keys or a shared public relay?** — Free-tier API quotas and Cloudflare Relay limits are tied to personal accounts, and LLM APIs bill per token. Embedding personal keys into an open-source repo or public installer would quickly exhaust quotas or trigger bans, breaking the experience for everyone.
- **Why no official account or public sync server?** — Your Bangumi watchlist, AI chat memories, and API keys are private. Doki has zero official backend servers — all credentials stay solely in your Apple Keychain, and optional cross-device sync (`SyncServer`) remains 100% under your control.

### Beginner-Friendly: Copy & Paste to Any AI for 1-on-1 Setup

**Not a developer and don't want to read technical docs? Zero problem!**
The prompt below is completely self-contained with every exact URL, in-app menu path, and beginner tip baked right in. All you have to do is:

1. Click **Copy** in the top-right corner of the box below
2. Open **any AI chat app you already use** (**ChatGPT, Claude, DeepSeek, Gemini**, etc. — right on your phone or browser, no coding tools needed!)
3. Paste and send — the AI will act like a friendly 1-on-1 concierge, walking you through **one tiny step at a time in plain language**, and if you ever get stuck on a page or error, just send it a screenshot!

```text
Hi! I'm a non-technical beginner who just installed Doki (a native Apple anime app) and I want you to walk me through unlocking all its features — zero coding, just signing up for free keys in my browser and pasting them into the app.

Please follow these rules strictly:
1. Speak in plain, friendly everyday language — no terminal commands, code, or developer jargon unless I specifically ask about multi-device sync.
2. Teach ONLY ONE small step per message! Do not send a giant wall of text. For each step, clearly state "open this URL → click here → copy this exact string → paste into this exact menu in Doki", then wait for me to say "done" (or send a screenshot/error) before moving to the next step.
3. Safety first: remind me NEVER to paste my real passwords, tokens, or API keys into this chat — I should paste them directly into Doki.

Here is Doki's exact setup reference (use these exact menus & URLs, do not guess):
- Exact Settings paths by device:
  · iPhone: Sources → "Settings → Sources & Playback"; TMDB & DanDanPlay → "Settings → Services & Credentials"; Bangumi → "Settings → Bangumi"; AI → "Settings → Companion".
  · Mac: Sources → "Settings → Sources & Playback"; TMDB & DanDanPlay → "Settings → Services"; Bangumi → "Settings → Account"; AI → "Settings → Companion".
  · Apple TV: Sources → "Settings → Sources"; TMDB & DanDanPlay → "Settings → Services & Connections"; Bangumi → "Settings → Bangumi Account"; AI → "Settings → Companion" (supports scanning a QR code from a phone to push the API key without typing on the remote!).
- Step 1 (Online streaming sources): If I downloaded a prebuilt GitHub Release, the public source feed is already pre-configured — just refresh it. If empty, tell me to tap "Add Subscription URL", paste https://cdn.jsdelivr.net/gh/Yaronluo/doki-sources@main/doki-sources.json (fallback: https://raw.githubusercontent.com/Yaronluo/doki-sources/main/doki-sources.json), tap "Fetch & Preview", and confirm.
- Step 2 (4K textless stills & official logos, free): Walk me to https://www.themoviedb.org → sign up/in → profile → Settings → API → apply for free personal/non-commercial developer access → emphasize copying the long "API Read Access Token" starting with "eyJ" (NOT the short API Key!) → paste into Doki's "TMDB Image Enhancement", save, and tap "Test Connection".
- Step 3 (Live high-FPS danmaku, free): Walk me to https://doc.dandanplay.com/open/ to get a free personal AppId & AppSecret → enter them under "DanDanPlay Danmaku" in Doki, save, and tap "Test Connection".
- Step 4 (Watchlist & ratings sync, free): Guide me to sign in to Bangumi right inside Doki via email verification code (or register free at https://bgm.tv first).
- Step 5 (AI Companion, AI Search & Japanese translation): Help me pick an affordable/easy provider (e.g., DeepSeek, OpenAI, Claude, Gemini, or local Ollama), show me how to generate an API key on their website, paste it into Doki's "Companion" settings (or scan QR on Apple TV), and test it.

Start with a warm, short greeting and ask ONLY these two questions before Step 1:
1. Are you using Doki on iPhone, Mac, or Apple TV?
2. Did you download a prebuilt Release or build from source — and do you want to set up everything at once, or start with the essentials (streaming + 4K artwork + danmaku)?
```

> **Safety Tip**: When chatting with any web/mobile AI, **never paste your real passwords, API keys, or tokens into the chat** — simply copy them from the provider website straight into the Doki app (Doki keeps them safely in your Apple Keychain).

<details>
<summary><b>Power Users / Developers: One-click prompt for local AI coding agents (Claude Code / Codex / Antigravity / Cursor / Gemini CLI) to auto-deploy Relay + SyncServer &amp; build a personal pre-bundled app</b></summary>

If you use a local AI coding agent and want it to automate your **Cloudflare Worker Relay** (multi-device zero-typing + edge caching), optional **`SyncServer` v4**, and build/install a personal app with your private config pre-embedded:

1. Run `git clone https://github.com/Yaronluo/Doki.git`
2. Open the repo in **Claude Code / Codex / Antigravity / Cursor / Gemini CLI** and paste:

```text
Please read README.en.md, CONTRIBUTING.md, docs/SETUP.md, docs/build-config.example.json, and SyncServer/README.md in this repo, and act as my local deployment & build assistant to automate my full personal Doki setup.

Ask me 3 quick questions first, then execute:
1. Which Apple devices will I use (Apple Silicon Mac / iPhone / Apple TV)?
2. Should you deploy a free personal Cloudflare Worker Relay (TMDB + DanDanPlay signing & caching) and optional SyncServer v4 (cross-device progress & AI sync)?
3. Which credentials do I already have (TMDB / DanDanPlay / Cloudflare / VPS / AI API key), and which do I need links for first?

Hard rules:
- For browser sign-ups/key creation, give me direct links and shortest steps, and let me fill secrets locally before running scripts.
- Store secrets ONLY in git-ignored chmod 0600 local files (.env, .local/doki-relay.json, .local/build-config.json, .local/Signing.xcconfig). Never echo raw secrets in logs/chat or commit them to git.
- Use the repo's built-in scripts (scripts/cloudflare/deploy-relay.py, upload-relay-secrets.py --check, xcodegen generate --spec project.yml, scripts/mac-lane.sh install-personal --launch, etc.) and verify connectivity at each step.
```

</details>

---

Or if you prefer setting things up manually, follow the steps below in order — it takes roughly **3–5 minutes** (all API keys and tokens stay strictly in your device's system Keychain):

### Step 1 (Essential · Pre-configured in Releases) · Add an Online Source Subscription → Unlock Streaming Playback

- **If you downloaded a prebuilt GitHub Release**: it already pre-configures the publicly maintained **[Yaronluo/doki-sources](https://github.com/Yaronluo/doki-sources)** subscription URL (only the subscription URL — zero hardcoded site rules, removable anytime in Settings). Refresh sources and **skip to Step 2**.
- **If you built from source (or want extra feeds)**:
  1. Open Doki → **Settings → Sources & Playback** (*Sources* on Apple TV) → **Add Subscription URL**
  2. Paste either URL below, tap **Fetch & Preview**, and confirm to enable playback across the app:

```text
# CDN Accelerated (jsDelivr, Recommended)
https://cdn.jsdelivr.net/gh/Yaronluo/doki-sources@main/doki-sources.json

# GitHub Raw (Fallback)
https://raw.githubusercontent.com/Yaronluo/doki-sources/main/doki-sources.json
```

> **Tip**: On iPhone and Mac, you can also open the `doki://subscribe` deep links on [doki-sources](https://github.com/Yaronluo/doki-sources) for one-tap preview confirmation. Doki also natively supports community **Kazumi rule repos (`index.json`)**, **Animeko bundles**, and **MacCMS JSON** feeds — see the [Source Subscription Specification](Sources/OnlineRules/README.md).

### Step 2 (Essential) · Add a TMDB API Token → Unlock Textless 4K Stills, Official Logos & Full Ambient Tinting

1. Sign in to [TMDB](https://www.themoviedb.org) → **Settings → API** → request free developer access and copy your **API Read Access Token** (v4 Bearer Token starting with `eyJ...`).
2. Open Doki → **Settings → Services & Credentials** (*Services* on Mac / *Services & Connections* on Apple TV) → **TMDB Image Enhancement**, paste your token, save, and tap *Test Connection*.

### Step 3 (Essential) · Add DanDanPlay Credentials → Unlock High-FPS Danmaku & Hype Curves

1. Request a free personal `AppId` and `AppSecret` from the [DanDanPlay Open Platform](https://doc.dandanplay.com/open/).
2. In the same settings page (**Services & Credentials / Services / Services & Connections**), fill in the **DanDanPlay Danmaku** section and save to auto-match episode danmaku across the catalog.

> **Multi-Device Shortcut (Optional)**: Using multiple Apple devices or want faster edge-cached artwork? Deploy the included **Cloudflare Worker Relay** in ~5 minutes (free tier includes 100k requests/day — see [CONTRIBUTING §3](CONTRIBUTING.md#3-tmdb-与弹弹play-配置直连--自建-cloudflare-relay) and [Relay Config Template](docs/build-config.example.json)) to sign TMDB + DanDanPlay requests centrally and accelerate Bangumi without entering keys on every device.

### Step 4 (Strongly Recommended) · Sign In to Bangumi → Unlock Watchlist, Ratings & Studio Pilgrimage

- Open Doki → **Settings → Bangumi** (*Account* on Mac / *Bangumi Account* on Apple TV) and sign in via email/OTP or a personal access token (stored in system Keychain; passwords are never persisted).
- Instantly syncs your watching / plan-to-watch / completed lists, episode progress, half-star ratings, reviews, and live **personal pilgrimage progress** across all 20 curated Studio Halls (see [SETUP §3](docs/SETUP.md#3-服务凭据与账号)).

### Step 5 (Strongly Recommended) · Add an AI API Key → Unlock Three-Platform AI Companion, AI Search & Translation

- Open Doki → **Settings → Companion** (Apple TV supports scanning a QR code from your phone to push your API key effortlessly), and enter your own API key for **DeepSeek, OpenAI, Claude, Gemini, OpenAI-compatible gateways, or local Ollama**.
- Instantly unlocks the **full AI Companion** on iPhone & Mac (chat, personalized recommendations, character contracts, two-character Tea Party, in-player frame watch-along & micro-banter), the **10-foot living-room AI suite** on Apple TV (AI Guide & micro-banter), **AI Aggregated Search** (find anime by nicknames, memes, pilgrimage locations, theme songs, or plot descriptions), and **one-tap Japanese synopsis & episode translation**.

### Step 6 (Optional for Multi-Device) · Host `SyncServer` v4 → Unlock Millisecond Cross-Device Continuity & AI Sync

- Using Doki across iPhone, Mac, and Apple TV? Self-host our tiny zero-dependency Python 3 + SQLite **`SyncServer` v4** (VPS + Cloudflare Tunnel recommended — see the [SyncServer Guide](SyncServer/README.md)).
- Connect it in **Settings → Sync Center** (*Sync* on Mac) to sync exact playback timestamps, watch history, source subscriptions, danmaku offsets & filters, plus **layered AI sync** (AI preferences, character contracts, long-term bond memories, Japanese translation cache, unified chat timeline, and opt-in API key sync, off by default).

---

### Out-of-the-Box (Incomplete) vs. Fully Configured

This side-by-side table shows exactly what you miss if you skip setup versus what unlocks once configured — if anything looks or behaves differently from the screenshots below, check the corresponding step here:

| Feature Area | Out-of-the-Box (Unconfigured / Incomplete) | Fully Configured (Best Full Experience) | Setup Step |
|---|---|---|---|
| **Online Streaming & Playback** | ⚠️ **Prebuilt Releases** include the default public `doki-sources` subscription URL (refresh to stream); **building from source** has ❌ no online playback (catalog & Mac local videos only) | ✅ **Instant streaming everywhere** (with multi-feed support), background probing & progress-preserving source switching, smart OP/ED skip (post-credits aware), iPhone offline downloads | Step 1 (Source Subscription) |
| **Artwork, 4K Stills & Ambient Tinting** | ⚠️ **Reduced visual fidelity**: basic Bangumi covers only — no textless 4K stills, episode stills, or official transparent logos | ✅ **Full cinema presentation**: TMDB textless 4K stills, episode stills, official title & 20 studio wordmarks, and full-page ambient color tinting (as seen in screenshots) | Step 2 (TMDB / Relay) |
| **Live Danmaku & Hype Curves** | ❌ **No danmaku**, no seek-bar hype curves, no danmaku screenshots | ✅ **High-FPS DanDanPlay danmaku**: auto episode matching, subtitle-safe layout, per-source toggles & `±300s` offsets, burst folding, S/T conversion, keyword/regex filters, hype curves & danmaku screenshots | Step 3 (DanDanPlay / Relay) |
| **Watchlist, Ratings & Studio Pilgrimage** | ⚠️ **Guest browsing only**: public charts, search & schedules work, but no synced watchlist, watched episodes, ratings, or studio progress | ✅ **Full Bangumi sync**: two-way watching/completed status, episode tracking, half-star ratings & reviews, plus live pilgrimage completion across 20 Studio Halls | Step 4 (Bangumi Sign-in) |
| **AI Companion, AI Search & Translation** | ❌ **All AI features off**: no chat/watch-along/frame capture/micro-banter, keyword-only search, no Japanese synopsis/episode translation | ✅ **Full three-platform AI**: iPhone/Mac AI Companion, contracts & Tea Party, in-player frame watch-along, Apple TV AI Guide, associative AI Search (nicknames/memes/locations/OSTs), and full-site Japanese translation | Step 5 (AI API Key) |
| **Cross-Device Continuity & AI Sync** | ⚠️ **Isolated devices**: progress, subscriptions, danmaku filters, and AI personas/memories stay local to each device | ✅ **Millisecond handoff**: sync playback seconds, history, source subscriptions, danmaku filters, AI personas/memories/translations/chat timeline & opt-in API keys | Step 6 (`SyncServer` v4) |
| **Real-Time Upscaling (ArtCNN 2×) & Native UI** | ⚠️ Native Liquid Glass UI, schedules & GPU enhancer work (if built from source without feeds, upscaling is limited to Mac local videos) | ✅ Full Apple Silicon **ArtCNN 2× real-time super-resolution**, light sharpening, debanding, HDR boost & live split-screen comparison for both online & local videos | Step 1 + Apple Silicon |
| **Loading Speed & Reliability** | ⚠️ Direct upstream requests only — may occasionally load slowly or time out depending on network region | ✅ Optional **Cloudflare Relay** edge caching & Bangumi archive origin for fast, reliable artwork & search | Optional Cloudflare Relay |

### Platform Status, Priority & Installation Notes

- **Supported Devices**: iPhone (`iOS 26.0+`), Apple Silicon Mac (`macOS 26.0+`, `arm64`), and Apple TV (`tvOS 26.0+`). Dedicated iPad multi-column layout, Intel Macs, and non-Retina 1x displays are not currently targeted.
- **Maintenance Priority: `iPhone > Mac >> Apple TV`** — **iPhone** and **Mac** are the primary focus with fewer bugs and a polished day-to-day experience. **Apple TV (tvOS)** is not a primary focus right now and may have more bugs; fixes will still arrive gradually, and PRs are very welcome if you urgently rely on Apple TV.
- **Installation** — **Only macOS can be installed and used directly.** Both **iPhone** and **Apple TV** are not on the App Store and require sideloading or building/signing yourself with Xcode.
- **Three-Platform AI Coverage** — **iPhone and Mac now share 100% parity for the full AI Companion suite** (unified chat timeline, character contracts, two-character Tea Party, AI Search, Japanese translation, and in-player frame watch-along). **Apple TV** ships a remote-friendly **10-foot AI suite** (QR phone key push, AI associative search, Japanese translation, micro-banter, and the in-player *AI Guide* tab).

---

## Screenshots

> Every screenshot is captured from **fully configured live data** (**Bangumi + TMDB + DanDanPlay + AI**) and automatically adapts to your GitHub Light / Dark theme.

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

### 3. Three-Platform AI Companion, Associative Search & Watch-Along

- **Context-aware everywhere (100% parity on iPhone & Mac)**: Summon the frosted-glass stage on iPhone or the sidebar main view & side `.inspector` drawer on Mac (with paste/drag image support) — backed by a **Muse-style unified timeline** with inline search and soft topic breaks, already aware of the anime or studio on screen.
- **Tailored recommendations & rich archive cards**: Cross-references your full Bangumi watchlist to recommend shows, map *Main Series → Sequels → Movies* watch orders, and present tappable anime, cast, and studio archive cards.
- **Character contracts, long-term memory & Tea Party mode**: Chat with *Doki-chan*, form contracts with favorite anime characters with custom avatars and persistent bond memories, or invite two characters into a **Tea Party** together.
- **In-player frame watch-along, micro-banter & Apple TV 10-foot AI**: Capture video frames inside the player to discuss scenes together or enable subtle micro-banter bubbles. On Apple TV, push your API key by QR code from your phone to unlock the in-player **AI Guide** tab and micro-banter.
- **AI Aggregated Search & one-tap Japanese translation**: Toggle the AI orb in search to find anime by **nicknames, plot descriptions, real-world pilgrimage spots, theme songs, quotes, or memes** — all grounded against real Bangumi entries. One-tap Japanese synopsis and full-season episode translation is built in across all platforms. Bring your own key for DeepSeek, OpenAI, Claude, Gemini, OpenAI-compatible gateways, or local Ollama (stored only in your Keychain).

### 4. Cinema Playback, Silky Danmaku & Real-Time Upscaling

- **Thoughtful, rock-solid playback**: Automatic intro/outro skipping (while smartly preserving post-credits scenes), background source probing with seamless progress-preserving switching, gesture controls, A-B looping, frame stepping, external `.srt/.vtt` subtitles, live-FPS freeze auto-recovery, and AirPlay. On iPhone, the seek bar weaves in a **live danmaku hype curve** so you can spot iconic moments instantly.
- **High-FPS DanDanPlay danmaku**: Auto-matches episodes with smooth, subtitle-safe scrolling, per-source toggles and `±300s` timing offsets, burst deduplication, Traditional/Simplified conversion, and keyword/regex filters (*view-only across all platforms*).
- **Make classic anime look crisp again**: Apple Silicon GPU-accelerated real-time enhancement offers **2× anime super-resolution (ArtCNN)**, light sharpening, debanding, and HDR tone boost — with live split-screen comparison so you can see the difference immediately.

### 5. Standalone Today, Seamlessly Synced Whenever You Want

- **Zero backend required**: No NAS or always-on PC needed — once your sources and credentials are configured, every device runs independently. Sign in with **Bangumi** for watchlists and ratings, or browse public charts as a guest.
- **Open external subscriptions**: Zero built-in streaming rules. Paste any public HTTPS subscription URL (Doki, Kazumi, Animeko, or MacCMS) or open `doki://subscribe` preview links with full confirmation before adding.
- **Optional millisecond cross-device & AI sync**: Watching across Apple TV, iPhone, and Mac? Pair with our tiny zero-dependency **`SyncServer` v4** to sync exact playback timestamps, history, source subscriptions, danmaku filters, plus **AI preferences, character contracts, bond memories, translations, chat timeline, and opt-in API key sync**.

---

## Tailored for Every Screen

| Device | Status &amp; Installation | Best For | Signature Experience |
|---|---|---|---|
| **iPhone** (`iOS 26.0+`) | **Top Priority** · Fewer bugs<br/>Requires sideloading or Xcode signing | Commutes &amp; cozy watching | 4+1 Liquid Glass tab bar with floating search orb; **one-hand fan date dial**; dark Liquid Glass landscape player with **danmaku hype curve**, touch gestures &amp; Liquid Glass AI watch-along drawer; **full AI Companion + AI Search**; **offline downloads with danmaku snapshots**; Home/Lock Widgets, Live Activities, airing reminders &amp; danmaku screenshots |
| **Apple Silicon Mac** (`macOS 26.0+`) | **Primary Focus** · Fewer bugs<br/>**Direct install, ready to use** | Desktop multitasking | Native sidebar &amp; `Space` quick-look inspector; **24h Broadcast Desk** &amp; weekly matrix; **100% parity AI Companion suite** (sidebar view + `.inspector` drawer + 4-tab player AI watch-along &amp; upscaled frame capture + image paste/drop + AI Search); **always-on-top floating mini player with danmaku**; menu bar tonight-airing companion; **drag local videos to attach danmaku**; Spotlight search &amp; full keyboard shortcuts |
| **Apple TV** (`tvOS 26.0+`) | **Lower Priority** · May have more bugs (slow fixes, PRs welcome)<br/>Requires sideloading or Xcode signing | 4K couch cinema | Translucent sidebar &amp; effortless focus navigation; **4K Broadcast Cinema** with Play-button instant launch; native AVKit menus &amp; swipe-down *Chapters / Episode / Episodes / **AI Guide*** panels; **10-foot AI suite** (QR phone key push, AI associative search, Japanese translation &amp; micro-banter); TopShelf continue-watching; HLG HDR |

---

## Frequently Asked Questions (FAQ)

<details open>
<summary><b>Expand / Collapse FAQ</b></summary>

- **Why does the app look different from the screenshots, or why are there no sources when building from source?**
  **Prebuilt GitHub Releases** pre-configure the public [doki-sources](https://github.com/Yaronluo/doki-sources) subscription URL (removable anytime), but intentionally bundle **no TMDB / DanDanPlay / AI keys or public sync server** due to quota limits, billing, and privacy; **source builds** ship zero pre-configured feeds. Follow **[Read First: How to Unlock the Full Doki Experience](#read-first-how-to-unlock-the-full-doki-experience)** at the top for the complete cinema experience — see the **[Version Comparison](#out-of-the-box-incomplete-vs-fully-configured)** table for exact differences.
- **Can I run Doki without configuring any keys or accounts?**
  Yes, it launches and lets you browse public Bangumi catalogs, search, and schedules (plus play local videos on Mac), but you will only experience the **incomplete version** without online streaming, 4K textless stills, live danmaku, watchlist sync, or AI features.
- **How do I install Doki on Mac, iPhone, or Apple TV?**
  **macOS can be installed (or built from source) and used directly.** **iPhone** and **Apple TV** are not on the App Store and require sideloading or signing/building with Xcode using your own Apple Team ID.
- **Do all three platforms share the same stability and AI capabilities?**
  Maintenance priority is **iPhone > Mac >> Apple TV**: iPhone and Mac are the primary focus with fewer bugs, while Apple TV is lower priority and may currently have more bugs (fixes arrive gradually; PRs are very welcome). For AI, **both iPhone and Mac have 100% parity for the full AI Companion suite**, while Apple TV provides a remote-optimized 10-foot AI suite (QR key push, AI associative search, translation, micro-banter, and in-player AI Guide).
- **Why does Doki require OS 26.0+ and skip iPad multi-column / Intel Macs?**
  Doki's interface and video pipeline rely heavily on OS 26 Liquid Glass APIs and Apple Silicon Metal acceleration; keeping a focused baseline ensures native speed and polish across iPhone, Apple Silicon Mac, and Apple TV.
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
| `App/AppleShared` | Shared iOS/macOS adapters (AI Companion UI, Metal shaders, dynamic tinting, `WKWebView` sniffer, danmaku screenshots, external subtitles) |
| `Packages/DokiCore` | Domain models, Bangumi/TMDB/DanDanPlay clients, rule parser/matcher, and SQLite WAL persistence |
| `Packages/DokiAppCore` | Platform-independent app and player state machines (zero SwiftUI/UIKit/AppKit dependencies) |
| `Packages/DokiAI` | Multi-provider LLM client, SSE parser, GFM Markdown parser, and AI agent services |
| `Packages/DokiPlayback` | Playback sessions, checkpoints, skip coordinator, HLS ad removal, and local loopback media proxy |
| `Packages/DokiDanmaku` | Danmaku normalization, per-source offsets, track layout scheduler, and media clock smoothing |
| `Packages/DokiUI` | Shared SwiftUI design tokens, dynamic color palettes, and animation primitives |
| `Packages/DokiVideoEnhance` | Native FP16 Metal enhancement pipeline, ArtCNN tiled super-resolution, and HDR rendering |
| `SyncServer/` | Optional zero-dependency Python 3 + SQLite WAL sync server (`/v2/sync`, including layered AI sync) |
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
