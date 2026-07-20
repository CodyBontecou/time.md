# Privacy Policy

**time.md**  
*Last updated: July 2026*

## Overview

time.md is a privacy-first screen time analytics app for macOS and iOS. It is local-first. Optional iCloud Sync stores encrypted daily snapshots in your private CloudKit database.

## Data We Collect

**We do not collect readable screen time, browser history, input tracking, exports, encryption keys, iCloud sync payloads, or in-app usage analytics.**

time.md has no in-app analytics service, no advertising SDK, and no time.md account system. Your usage data stays on your devices unless you explicitly export it or enable iCloud Sync. iCloud Sync uses your Apple Account and private CloudKit database. The website and entitlement API record limited first-party sales-funnel events such as download clicks, checkout creation, trial activation, license activation, source page, referrer, UTM tags, country, amount/currency, app version, trial/license IDs, and an anonymous browser session ID. Those records are used to understand and support the purchase flow; they do not include your screen time data, browser history, exports, typed content, iCloud sync payloads, full IP address, or full user-agent string. The app can show onboarding before entitlement, then contacts the entitlement API to start/verify a free trial or validate paid activation keys. Stripe Checkout collects and stores trial payment details; time.md never receives full payment details. The trial success page can open a `timemd://` deep link containing only the Stripe Checkout session ID. Entitlement requests include only the trial token or activation key, app version, and a random locally generated device ID; the server stores a hash of that device ID, not your screen time data.

## How time.md Works on macOS

- Reads Apple's local Screen Time database (`knowledgeC.db`) after you grant Full Disk Access.
- By default, reads local browser history databases for the Web History view.
- In experimental browser-extension-only mode, receives Chromium, Firefox, and Safari navigation events over a loopback-only `127.0.0.1` endpoint and does not read browser History files.
- Can persist browser visit rows in its own local `web-history.db` database so they remain visible after a browser clears history or so extension-fed analytics can be queried.
- Can optionally track keyboard/mouse activity for input analytics after you enable Input Tracking and grant Accessibility/Input Monitoring permissions.
- Stores local app data under `~/Library/Application Support/time.md/`.
- Can write formatted exports to a directory you choose.
- Can optionally sync daily usage snapshots through your private CloudKit database when you enable iCloud Sync.

No readable screen time, browser history, export, input tracking, encryption key, or iCloud payload is sent to us. Trial and license checks send only the entitlement fields described above.

## Data Storage

| Data Type | Where Stored | Who Can Access |
|-----------|--------------|----------------|
| Raw screen time sessions (`screentime.db`) | Your Mac only | Only you |
| Readable screen time snapshot (`screen-time-snapshot.json`) | Your Mac only | Only you |
| Optional formatted auto-export (`screen-time-auto.<ext>` or custom filename) | Your chosen export directory | Only you |
| Opt-in web history archive (`web-history.db`) | Your Mac only | Only you |
| Opt-in input tracking data | Your Mac only | Only you |
| Category mappings and app preferences | Your Mac only | Only you |
| Activation key / trial token | macOS Keychain | You and macOS Keychain access controls |
| Activation/trial status and preview | UserDefaults on your Mac | Only you |
| Optional iCloud Sync daily snapshots | Your private CloudKit database | You, Apple/iCloud infrastructure, and your signed-in devices |
| Trial/license fulfillment and sales-funnel records, including Stripe customer/payment-method IDs, checkout events, trial/license IDs, source page, referrer, UTM tags, country, amount/currency, and anonymous browser session IDs | Cloudflare D1 | Isolated Tech support and entitlement systems |

## Third-Party Services

time.md uses Apple's local macOS services and databases, including Screen Time and privacy permissions. The desktop app does not use third-party analytics, advertising, or tracking services.

The website and entitlement API run on Cloudflare and create/verify the free trial, validate keys issued after Stripe Checkout, serve downloads, send license emails, and record basic first-party sales-funnel analytics. The website may also load Cloudflare Web Analytics when enabled for production. Sparkle may contact the configured appcast URL to check for app updates. Optional iCloud Sync uses Apple CloudKit. None of the website, entitlement, update, or analytics requests include screen time data.

## Data Deletion

You can delete your time.md data at any time:

1. **Delete app data**: Remove `~/Library/Application Support/time.md/`.
2. **Delete persisted web history**: Use Settings → Web Browsers → Delete persisted web history.
3. **Delete input tracking data**: Disable Input Tracking and remove the local input-tracking database in the app support folder if desired.
4. **Disable or delete exports**: Turn off Live Auto-Export in the Export screen, then remove any auto-export or manual export files in your chosen export destination if you no longer want them.
5. **Disable iCloud Sync**: Turn off Settings → Device Sync → Encrypted iCloud Sync. Existing CloudKit records remain in your iCloud account until deleted from iCloud/CloudKit; time.md will stop pushing new snapshots.

## Children's Privacy

time.md does not knowingly collect data from children under 13. The app displays data that Apple's Screen Time has already collected locally on macOS.

## Changes to This Policy

We may update this privacy policy from time to time. We will notify you of any changes by posting the new policy on this page and updating the "Last updated" date.

## Contact

If you have questions about this privacy policy, please contact:

**Email**: privacy@codybontecou.com  
**Website**: https://codybontecou.com
