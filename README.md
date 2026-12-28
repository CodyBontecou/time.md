# time.md

> [!IMPORTANT]
> time.md is no longer developed. [screentime.md](https://screentime.md) replaces it. This repository is archived and read-only.

> **Open source, privacy-first screen time analytics for macOS and iOS.**

[![License: AGPL v3](https://img.shields.io/badge/License-AGPL_v3-blue.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/platform-macOS%20%7C%20iOS-lightgrey)](#requirements)
[![Swift](https://img.shields.io/badge/swift-5.9-orange)](#building)
[![CI](https://github.com/codybontecou/time.md/actions/workflows/ci.yml/badge.svg)](https://github.com/codybontecou/time.md/actions/workflows/ci.yml)

time.md is a one-time paid screen time analytics app for macOS with a free trial. It tracks foreground app usage directly, reads your browsers' local history databases, surfaces your daily, weekly, and monthly habits as charts and heatmaps, and **keeps your screen time data on-device by default**. No accounts. No in-app analytics. Optional iCloud sync exchanges encrypted snapshots with iOS through the user's private CloudKit database. After onboarding, the app unlocks through Stripe Checkout trial setup with a `timemd://` return link or a paid activation key.

**[🌐 timemd.app](https://timemd.app)** · **[📦 Download](https://timemd.app/#download)** · **[🛠 Contribute](CONTRIBUTING.md)** · **[⭐ Star this repo](https://github.com/codybontecou/time.md)**

## Screenshots

| Track your digital day | Own your data | Export to Obsidian |
|---|---|---|
| ![Overview dashboard with daily totals and top apps](screenshots/aso-mac/en/01-track.png) | ![Settings showing local-only privacy controls](screenshots/aso-mac/en/02-own.png) | ![Export view with JSON, CSV, and Markdown options](screenshots/aso-mac/en/03-export.png) |

## Features

### 📊 Rich Analytics
- **Overview Dashboard** — Today's total, weekly trends, top apps at a glance
- **Source Filter** — Switch analytics between Mac, Web, iOS, or any combination; Web is browser activity captured locally by the Mac app
- **Trend Charts** — Daily, weekly, monthly usage patterns across day, week, month, and year granularity
- **Apps & Categories** — See which apps consume your time, with custom category mappings (Projects & Rules views)
- **Session Analysis** — Session timelines, duration stats, top transitions, and context-switch analysis (Details view)
- **Activity Heatmap** — Weekday-by-hour grid of your most active hours
- **Reports** — Group by app, category, or day with quick export

### 🌐 Web Browsing History
- Per-domain visit counts and time on site across Safari, Chrome, Firefox, Arc, Brave, and Edge
- Daily averages and peak browsing hours
- Optional local-only archive so web history can persist after a browser clears its own history

### 🔒 Privacy First
- **Local-First** — Raw local databases stay on-device; iCloud sync is optional and encrypted
- **No time.md Account Required** — iCloud sync uses your Apple Account and private CloudKit database
- **Your Data, Your Control** — Export anytime or disable iCloud sync without affecting local tracking

## Requirements

### macOS app

- macOS 14.0+ (Sonoma)
- Full Disk Access (for browser history database access)
- Xcode 15.0+ (for building)

### Mobile app

- Node.js 20+
- Xcode and CocoaPods for native iOS builds
- Android tooling is only needed for the deferred Android prototype

## Installation

### From Source

1. Clone the repository:
   ```bash
   git clone https://github.com/codybontecou/time.md.git
   cd time.md
   ```

2. Open in Xcode:
   ```bash
   open time.md.xcodeproj
   ```

3. Build and run (⌘R)

### Mobile from source

Install the independent Expo package and start its development server from the repository root:

```bash
npm ci --prefix mobile
npm run mobile:start
```

Expo Go uses mock screen-time data. Native Screen Time and iCloud integration require an iOS development build; see [`mobile/README.md`](mobile/README.md).

### macOS Setup

The first time you run time.md, you'll need to grant Full Disk Access:

1. Open **System Settings → Privacy & Security → Full Disk Access**
2. Click the **+** button
3. Navigate to `/Applications/time.md.app` and add it
4. Restart time.md

This allows time.md to read your browsers' local history files and record foreground app activity directly.

## Architecture

The macOS and mobile apps live in one repository but retain independent build systems and dependency lockfiles. This avoids npm dependency hoisting into Expo while keeping the shared CloudKit contract and product changes together.

```
time.md/
├── time.md/                  # Native macOS app
│   ├── App/                  # App entry, navigation, state
│   ├── Components/           # Reusable views
│   ├── Data/                 # SQLite services, analytics models
│   ├── DesignSystem/         # Theme, glass cards, formatters
│   ├── Export/               # Export coordinator and models
│   ├── Features/             # Views (Overview, Details, Projects, Rules, etc.)
│   ├── Shared/               # Models, formatters, storage helpers
│   └── Sync/                 # CloudKit sync and deferred transport experiments
├── time.md.xcodeproj/        # macOS Xcode project
├── mobile/                   # Expo/React Native iOS companion
│   ├── src/                  # UI, domain logic, and app services
│   ├── modules/              # Native iOS/Android Screen Time bridge
│   └── package.json          # Independent mobile package boundary
├── browser-extension/        # Browser integration
├── cloudflare/               # Commerce backend helpers (no activity data)
├── sync-worker/              # Deferred ciphertext-relay prototype
└── site/                     # timemd.app
```

### Data Refresh

time.md stores observed usage locally on your Mac:

| File | Details |
|------|---------|
| `~/Library/Application Support/time.md/screentime.db` | Canonical SQLite history used by the app |
| `~/Library/Application Support/time.md/screen-time-snapshot.json` | Automatically refreshed, human-readable JSON mirror for scripts and automation |
| `screen-time-auto.<ext>` or your custom auto-export name in your export destination | Optional automatically refreshed export using the selected filename, format, sections, and relative date range |
| Private CloudKit database | Optional encrypted iCloud sync snapshots when enabled in Settings → Device Sync |

The snapshot refreshes on launch, after recorded sessions, at day changes, and periodically while the app is running. The Export screen controls manual and auto-export base filenames, whether the formatted auto-export is on, which sections it includes, and whether files are CSV, JSON, YAML, Markdown, or Obsidian Markdown with the YAML export stored entirely in frontmatter. Manual exports can select one or more formats in a single run.

### Command-Line Access

The bundled `timemd` CLI lets Terminal, scripts, and coding agents query local time.md data directly. In the app, open **Settings → CLI Access → Install** to add `timemd` to `~/.local/bin`.

From source, you can install the same symlink with:

```bash
make install-cli
```

Then run:

```bash
timemd today --limit 5
timemd top-apps --since 7d --limit 20
timemd sessions --since today --app-name Slack --limit 50
timemd sql 'SELECT app_name, SUM(duration_seconds) AS seconds FROM usage GROUP BY app_name ORDER BY seconds DESC LIMIT 10'
```

Run `timemd help` or `timemd list-commands` for the full command catalog. All command output is JSON so it can be piped into `jq`, checked into automation, or handed to an agent. See [docs/cli.md](docs/cli.md) for install details, command examples, SQL mode, and agent usage patterns. Agent-facing SKILL.md files live in [skills/](skills/) and are bundled inside the app at `time.md.app/Contents/Resources/skills`.

### Key Components

| Component | Purpose |
|-----------|---------|
| `SQLiteScreenTimeDataService` | Reads normalized usage from the local `screentime.db` |
| `SQLiteBrowsingHistoryService` | Reads browser history databases (Safari, Chrome, Firefox, Arc, Brave, Edge) |
| `ActiveAppTracker` | Captures real-time app switch events into `screentime.db` |
| `ScreenTimeAutoSaveWriter` | Maintains `screen-time-snapshot.json` and the optional named formatted auto-export |
| `GlobalFilterStore` | Manages date range and filter selections |

## Building

### macOS

```bash
make build-mac
```

Or directly:

```bash
xcodebuild -scheme time.md -destination 'platform=macOS' build
```

### Mobile

```bash
npm ci --prefix mobile
npm run mobile:check
npm run mobile:ios      # native iOS development build
```

See `make help` for the macOS build/release targets and [`mobile/README.md`](mobile/README.md) for native mobile setup.

## Configuration

### Environment Variables

| Variable | Purpose |
|----------|---------|
| `SCREENTIME_DB_PATH` | Override the default `screentime.db` path (for testing; also requires `TIMEMD_ALLOW_SCREENTIME_DB_PATH=1`) |

### Build Settings

| Setting | Value |
|---------|-------|
| Bundle ID | `com.bontecou.time.md` |
| Team ID | `67KC823C9A` |

## Privacy

time.md is designed with privacy as a core principle:

- **No Analytics** — We don't track how you use time.md
- **Entitlement-only Backend** — Trial/license checks never include screen time, browser history, exports, or input data
- **Local-First** — Activity stays on your devices unless you explicitly enable private CloudKit sync
- **Open Source** — Audit the code yourself

## Distribution

time.md for macOS is distributed directly through [timemd.app](https://timemd.app). Release ZIPs are signed and notarized, and auto-updates are delivered through [Sparkle](https://sparkle-project.org) using the timemd.app appcast. macOS releases use `vX.Y.Z` tags; mobile releases use `mobile-vX.Y.Z` so mobile publishing cannot trigger the macOS ZIP workflow.

## Documentation

| Document | Description |
|----------|-------------|
| [`CHANGELOG.md`](CHANGELOG.md) | Version history and release notes |
| [`CONTRIBUTING.md`](CONTRIBUTING.md) | How to contribute |
| [`CODE_OF_CONDUCT.md`](CODE_OF_CONDUCT.md) | Community guidelines |
| [`SECURITY.md`](SECURITY.md) | Security policy and reporting |
| [`docs/cloudkit-sync.md`](docs/cloudkit-sync.md) | Optional encrypted iCloud sync architecture |
| [`docs/cross-platform-sync.md`](docs/cross-platform-sync.md) | Deferred Mac ↔ Android sync design notes |

## Contributing

Contributions are welcome! Please read our [Contributing Guidelines](CONTRIBUTING.md) before submitting PRs.

1. Fork the repository
2. Create a feature branch (`git checkout -b feature/amazing-feature`)
3. Commit your changes (`git commit -m 'Add amazing feature'`)
4. Push to the branch (`git push origin feature/amazing-feature`)
5. Open a Pull Request

See [CONTRIBUTING.md](CONTRIBUTING.md) for detailed guidelines.

## License

GNU Affero General Public License v3.0 — see [LICENSE](LICENSE) for details.

## Acknowledgments

- Built with SwiftUI and Swift Charts
- Records foreground app activity directly via NSWorkspace
- Design inspired by brutalist web aesthetics

---

**Made with ❤️ by [Cody Bontecou](https://codybontecou.com)**
