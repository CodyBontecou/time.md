# time.md — Backend & Commerce Capability Inventory (read-only exploration)

Scope explored: `functions/api/*.js` (Pages Functions commerce API), `migrations/*.sql` (D1 commerce schema), `wrangler.toml`, `.dev.vars.example`, `scripts/*.mjs` (automation), `sync-worker/` (`src/*.ts`, `migrations/0001_sync.sql`, `test/`). Supporting libs referenced by endpoints live in `cloudflare/lib/` (http, analytics, stripe, license, fulfillment, trials) and were inspected via their call sites only — their internals are noted where visible from the API layer.

---

## 1. Commerce API Endpoints (`functions/api/`)

All endpoints are Cloudflare Pages Functions. Bindings used: `DB` (D1 `isolated-tech-store`), `RELEASE_BUCKET` (R2 `time-md-releases`), plus Stripe/email secrets from env (see §3). Every endpoint rejects disallowed methods with 405.

### Checkout

| Endpoint | Method | What it does |
|---|---|---|
| `create-checkout-session.js` | POST | Creates a Stripe Checkout session for a **desktop license** via `cloudflare/lib/stripe.js#createCheckoutSession`. Accepts optional validated `email` (`isLikelyEmail`) and free-text `source` (default "time.md marketing portal"); origin resolved via `getRequestOrigin(request, env)`. Logs `checkout_session_created` sales event (funnel `license`, deduped by session id) and returns `{ url, id }`. |
| `verify-checkout-session.js` | GET (`?session_id=cs_…`) | Verifies a completed license payment: retrieves the session, checks `isPaidLicenseCheckoutSession`; if not paid returns 402 with status info. If paid, runs full fulfillment (`fulfillCheckoutSession` with `includeActivationKey: true, sendEmail: true`) → creates order + license + activation key, emails it. Logs `paid_checkout_verified` event. Returns paid flag, customer email, amount display, **plaintext activation key** + preview, email status/error, download URL. This is the success-page callback. |
| `stripe-webhook.js` | POST | Stripe webhook receiver. Requires `STRIPE_WEBHOOK_SECRET` signature verification (`verifyStripeWebhookSignature` over raw body) unless `ALLOW_UNVERIFIED_STRIPE_WEBHOOKS=true` (dev escape hatch; 500 if neither configured). Handles `checkout.session.completed` / `checkout.session.async_payment_succeeded`: re-fetches the session, then either (a) paid license → `fulfillCheckoutSession(sendEmail: true)` + `paid_checkout_webhook_fulfilled` event, or (b) trial checkout → `getOrCreateTrialFromCheckoutSession` (idempotent trial row creation) + `trial_checkout_webhook_completed` event. Other events return `{ received: true, ignored: true }`. |
| `create-trial-checkout-session.js` | POST | Creates a Stripe Checkout session for a **card-backed trial** (`createTrialCheckoutSession`). Optional email/source; boolean `return_to_app` recorded in metadata. Logs `checkout_session_created` (funnel `trial`) and returns `{ url, id }`. |

### Trials

| Endpoint | Method | What it does |
|---|---|---|
| `start-trial.js` | POST | Deliberately dead end: always 402 — "Free trials must be started through Stripe Checkout from the time.md app paywall." Legacy stub kept for old clients. |
| `verify-trial-checkout-session.js` | GET (`?session_id=cs_…`) | Trial success-page callback: `getOrCreateTrialFromCheckoutSession(env, sessionId)` creates-or-returns the trial row for a card-backed trial checkout. Logs `trial_checkout_verified` (deduped). Returns `trialResponse(row, origin)` with 201 on create / 200 otherwise (valid, status, token preview, start/expiry). |
| `verify-trial.js` | POST | App-side trial heartbeat/validation. Body: `trial_token`, required `device_id`, optional truncated `app_version`. Looks up trial by SHA-256 `trial_token_hash`; device hashed via SHA-256. State machine: • `pending:` device_hash placeholder → claims device (403 `device_already_trialed` if this device already has another trial), logs `trial_activated`. • `device_mismatch` → 403. • `converted`/`active` → valid, updates last-seen/version. • other non-trialing statuses → invalid (410 if `expired`, logs `trial_expired`). • `trialing` but past `expires_at` → flips status to `expired`, logs `trial_expired`, returns 410. • otherwise valid, refreshes last-seen/app version. Returns `{ valid, status, trial_id, trial_token_preview, started_at, expires_at }`. |

### Activation & licensing

| Endpoint | Method | What it does |
|---|---|---|
| `activate.js` | POST | App-side license activation. Body `activation_key` normalized + hashed (HMAC-style hash in `license.js`); looks up `licenses JOIN orders` by `activation_key_hash`. Non-active/not-found → `{ valid:false, status }` with 404. Registers or heartbeats an activation keyed by SHA-256(device_id) in `activations` (unique per license+device): updates `last_seen_at`/app_version or inserts new activation + logs `license_activated` sales event (deduped by activation id). Returns `{ valid:true, status:'active', license_id, activation_key_preview, stripe_session_id }`. Note: no seat limit is enforced server-side here. |

### License email

| Endpoint | Method | What it does |
|---|---|---|
| `send-license-email.js` | POST | Resend license email. Body `session_id` (must be `cs_…`): retrieves session, calls `fulfillCheckoutSession` with `includeActivationKey:false, sendEmail:true, forceEmail:true` (forces re-send regardless of prior email state). Returns sent flag, email status/reason, activation key preview. Email delivered through Cloudflare Email Service REST API (per `.dev.vars.example`: account id, API token, FROM/SUPPORT addresses). |

### Downloads

| Endpoint | Method | What it does |
|---|---|---|
| `download.js` | GET/HEAD | **Paid** download gate: requires `?session_id=cs_…`; retrieves session and enforces `isPaidLicenseCheckoutSession` (402 otherwise). Logs `download_requested` (funnel `paid_download`) with payment details. Delivery cascade: 302 redirect to `TIME_MD_DOWNLOAD_URL` → stream R2 object `TIME_MD_RELEASE_OBJECT_KEY` (default `time.md-latest-macOS.zip`) from `RELEASE_BUCKET` with attachment headers → fallback redirect to GitHub releases latest. Production uses the R2 custom-domain redirect to avoid Function timeouts on large ZIPs. |
| `download-trial.js` | GET/HEAD | Unauthenticated trial download. Logs `download_requested` (funnel `trial_download`) on GET. Same delivery cascade as above (`TIME_MD_DOWNLOAD_URL` → R2 latest object → GitHub latest release). No gating whatsoever. |
| `download-version.js` | GET/HEAD | Version-pinned download: `?version=X.Y.Z` (semver regex, leading `v` stripped; 400 otherwise). Uses `TIME_MD_DOWNLOAD_URL_TEMPLATE` (`{version}`/`{tag}` substitution) → R2 object key template (default `time.md-v{version}-macOS.zip`) → GitHub release asset URL fallback. No analytics logging. |

### Analytics

| Endpoint | Method | What it does |
|---|---|---|
| `analytics.js` | POST | Client-side funnel beacon. Whitelists exactly four client events: `checkout_cancel_page_view`, `checkout_cta_clicked`, `checkout_session_create_failed`, `download_cta_clicked`; unknown names → 400. Forwards to `recordSalesEvent` with caller-supplied `funnel`, `source`, `metadata`, and `analytics` payload (which populates Cloudflare Analytics Engine fields like country/path/referrer/UTM). Returns `{ ok: true }`. |

### Cross-cutting patterns
- Nearly every mutation funnels into `recordSalesEvent` writing to D1 `sales_events` with a `dedupeKey` for idempotency.
- Session IDs are validated by `cs_` prefix convention before hitting Stripe.
- Errors are logged with `console.error` and returned as JSON errors preserving upstream `error.status`.

---

## 2. D1 Commerce Schema (`migrations/*.sql`, DB `isolated-tech-store`)

### `0001_commerce.sql`
- **orders** — id PK, `stripe_session_id` UNIQUE NOT NULL, `stripe_payment_intent_id`, `customer_email`, `amount_total` (cents int), `currency`, `status`, timestamps. Indexes on customer_email.
- **licenses** — id PK, FK→orders, `activation_key` plaintext, `activation_key_hash` UNIQUE, `activation_key_preview`, customer_email, `status` default 'active', issued/revoked_at. Indexes on order_id/customer_email.
- **activations** — id PK, FK→licenses, `device_hash`, app_version, activated_at, last_seen_at, status; UNIQUE(license_id, device_hash).
- **email_events** — id PK, FK→orders, provider, provider_message_id, type, status, detail, sent_at.

### `0002_trials.sql` (+ `0003_card_backed_trials.sql`)
- **trials** — id PK, `trial_token` plaintext, `trial_token_hash` UNIQUE, `trial_token_preview`, `device_hash` UNIQUE, `status` default 'trialing', started/expires/last_seen_at, app_version.
- Migration 0003 adds card-backing columns: `stripe_session_id` (UNIQUE index), `stripe_setup_intent_id`, `stripe_customer_id`, `stripe_payment_method_id`, `customer_email`, `amount_total` (default 1999 = $19.99), `currency` (default 'usd'), `charged_at`, `stripe_payment_intent_id`, `charge_error`, `canceled_at`; index `(status, expires_at)`.
- Note: original `trials.device_hash UNIQUE` constraint means one trial per device hash at the schema level.

### `0004_sales_analytics.sql`
- **sales_events** — id PK, event_name, funnel, source, analytics_session_id, stripe_session_id, checkout_status, payment_status, order/license/trial ids, amount_total, currency, app_version, path, landing_path, referrer, utm_source/medium/campaign/term/content, country, metadata_json, `dedupe_key` UNIQUE, occurred_at. Rich indexes: (event_name,time), (funnel,time), stripe_session, analytics_session, trial_id, license_id, (utm_campaign,time), (landing_path,time).

---

## 3. Configuration

### `wrangler.toml` (root — Pages project `time-md`)
- Pages project, output dir `site/`.
- D1 binding `DB` → database `isolated-tech-store` (real database_id present).
- R2 binding `RELEASE_BUCKET` → bucket `time-md-releases` (+ preview bucket).

### `.dev.vars.example` (env contract)
- Secrets: `STRIPE_SECRET_KEY`, `STRIPE_WEBHOOK_SECRET`, `CLOUDFLARE_ACCOUNT_ID`, `CLOUDFLARE_EMAIL_API_TOKEN`, `FROM_EMAIL`, `SUPPORT_EMAIL`, optional `ALLOW_UNVERIFIED_STRIPE_WEBHOOKS` (referenced by webhook code).
- Pricing: optional `STRIPE_PRICE_ID`; defaults inline price_data `$19.99` (`STRIPE_UNIT_AMOUNT_CENTS=1999`, `STRIPE_CURRENCY=usd`, `STRIPE_AUTOMATIC_TAX=false`).
- Trials: `TIME_MD_TRIAL_DAYS=14`.
- Download delivery: `TIME_MD_DOWNLOAD_URL` + `_TEMPLATE` (R2 custom domain redirects, production path), `TIME_MD_RELEASE_OBJECT_KEY` + `_TEMPLATE` (R2 streaming fallback), GitHub as final fallback.
- `SITE_URL` for local origin resolution.

---

## 4. Sync Worker (`sync-worker/` — encrypted relay API)

Cloudflare Worker `timemd-sync-worker` (TypeScript, vitest-tested). Bindings: D1 `SYNC_DB` (`timemd-sync`), RateLimit `SYNC_RATE_LIMITER` (simple, 5 requests/60s). Cron trigger `17 3 * * *` runs cleanup. Zero-knowledge relay: worker stores **only ciphertext** and hashes of credentials; it never holds encryption keys.

### Endpoints (`src/index.ts`)

| Route | Auth | Behavior |
|---|---|---|
| `POST /v1/spaces` | none (rate-limited per CF-Connecting-IP) | Space creation, restricted to platform `macos` owner. Generates UUID spaceId + 32-byte base64url credential (returned once); stores only SHA-256 credential hash. Inserts space + owner device atomically (D1 batch). 503 if rate limiter unbound; 429 on limit. |
| `POST /v1/pairing-tokens` | Bearer auth + owner-only | Owner mints pairing token (random secret, hash stored), 10-minute expiry, single-use. Per-space rate limited. |
| `POST /v1/devices` | none (pairing-token gated) | Android-only join flow (`platform !== 'android'` rejected; owner must be macos; paired device cannot equal owner id). Validates spaceId/pairingToken/deviceId/platform. Device-identity cap of 8 per space (checked in code AND enforced by D1 trigger). Single atomic batch: consume token (unconsumed + unexpired check) + upsert device credential + wipe that slot's old snapshots + revoke any other android identity + delete revoked identity's snapshots + reassert winner — comment-documented concurrency design so reused tokens can't clobber a live identity. 401 if token insert/consume didn't change exactly 1 row. |
| `GET /v1/devices` | Bearer auth | Lists devices in space (id, platform, lastSeen, revoked) — no secrets returned. |
| `PUT /v1/snapshots/:localDay` | Bearer auth | Upsert encrypted daily snapshot. Route day must be calendar-valid AND within 400-day retention window; envelope validated (see below); envelope localDay must match route (400); source device/platform must match authenticated device (403 anti-spoofing). Quota preflight: projected space total ≤ 50 MiB decoded ciphertext else 413. Deterministic UPSERT on (space, device, day). |
| `GET /v1/snapshots/:localDay` | Bearer auth | Fetch all snapshots for that day from *other* non-revoked devices in the space (requester excluded). Returns envelopes verbatim. |
| `DELETE /v1/devices/:deviceId` | Bearer auth; self-delete allowed, others require owner | Revokes target device (owner device cannot be revoked — 409, delete space instead) and deletes its snapshots atomically; 404 if already revoked/absent. |
| `DELETE /v1/spaces/current` | Bearer auth + owner-only | Deletes entire space row (cascades devices/tokens/snapshots via FK ON DELETE CASCADE). |

Error model (`src/http.ts`): JSON `{ error: { code, message } }`, `Cache-Control: no-store`; HttpError carries status/code; unknown errors collapse to generic `internal_error` 500 (no stack leakage).

### Authentication (`src/auth.ts`)
Three factors per request: `Authorization: Bearer <43-char base64url>` + `X-TimeMD-Space-ID` (36-char hex-ish UUID pattern) + `X-TimeMD-Device-ID` (charset-limited ≤128). Credential matched against stored SHA-256 hash; device must be non-revoked and belong to the space. Updates `last_seen_at` on success. `requireOwner()` helper gates owner-only ops.

### Crypto (`src/crypto.ts`)
- `randomSecret(32)` → CSPRNG bytes → unpadded base64url (256-bit credentials).
- `hashSecret` → SHA-256 digest, base64url-encoded. No server-side key escrow — snapshot AES keys live only on clients (envelope declares `A256GCM` + `keyVersion`, opaque to server).

### Validation (`src/validation.ts`)
- Limits: max ciphertext 512 KiB per snapshot, 50 MiB per space, request body 768 KiB (Content-Length header AND actual byte length checks), retention 400 days.
- Snapshot envelope: exact key set enforced (no extra/missing fields), fixed schema string `tech.isolated.timemd.encrypted-daily-snapshot.v1`, `version: 1`, `algorithm: A256GCM`, integer `keyVersion` 1..2^31−1, strict `YYYY-MM-DD` real-calendar-date check, nonce must decode to exactly 12 bytes, ciphertext ≥16 bytes (GCM tag) and unpadded base64url.
- Field validators: deviceId charset/length, platform ∈ {macos, android}, spaceId UUID-shape, pairing token 43-char base64url.

### Cleanup (`src/cleanup.ts`, cron daily)
Single D1 batch: expired pairing tokens; snapshots older than 400 days; devices revoked >400 days; spaces with no device seen in 400 days.

### Sync schema (`migrations/0001_sync.sql`)
STRICT tables: `sync_spaces` (space_id, owner_device_id, created_at); `sync_devices` (PK space+device, platform, credential_hash, created_at, last_seen_at, revoked_at; FK cascade); `sync_pairing_tokens` (token_hash unique, expiry, consumed_at/by, FK cascades); `encrypted_daily_snapshots` (PK space+device+local_day, schema_name, version, algorithm, key_version, source_platform, nonce, ciphertext; FK cascade to device). Triggers as race-safe backstops: device-identity quota (8) on insert; space ciphertext quota (69,905,067 base64url chars ≈ 50 MiB decoded) on both insert and update.

### Tests (`test/`)
`worker.test.ts` (441 lines, vitest with an in-memory D1 shim in `d1.ts`) covers: credential-hash-only persistence, all-factor auth + header spoof rejection, pairing token hashing/single-use/expiry, secretless device listing, source-spoof/route-day/plaintext-envelope rejection, deterministic snapshot upsert + requester exclusion, stale-identity replacement + self-revocation, identity caps, size/nonce/date/rate limits, owner-only space deletion, and cron cleanup of expired tokens + >400-day snapshots.

---

## 5. Scripts Automation (`scripts/*.mjs`)

| Script | Capability |
|---|---|
| `create-stripe-beta-promotion-codes.mjs` | Stripe promo-code generator for the Discord beta launch. Talks directly to Stripe REST API (pinned `2026-05-27.dahlia`, form-encoded, idempotency keys). Creates (or reuses) a **100% off, duration-once coupon**, optionally scoped to a product (resolvable from a Price), with campaign metadata; then generates codes: either one shared code (default `TIMEMD-BETA-YYYYMMDD`) or N individual random codes (unambiguous alphabet, collision retry ×5). Supports dry-run mode, per-code/per-coupon max redemptions, expiry (unix or ISO), and writes a CSV manifest (code, promotion_code_id, coupon_id, max_redemptions, expires_at, active). Env-configurable (`STRIPE_API_KEY`/`STRIPE_SECRET_KEY`, `PROMO_*`). |
| `build-plugin-visualizations.mjs` | Bundles the Obsidian plugin's visualization code (from external repo `obsidian-timemd`, overridable via `TIMEMD_OBSIDIAN_PLUGIN_REPO`) into browser-runnable site assets: esbuild IIFE bundle of embed/store/charts/themePresets with a hand-written **obsidian module shim** (fake Plugin/ItemView/TFile/etc.), plus a generated entry exposing `window.TimeMdPluginVisualizations` (renderEmbed, parseBlockParams, color schemes, fake DataStore factory seeded with sample report). Outputs `site/assets/timd-plugin-visualizations.js` (+ sourcemap) and copies plugin styles.css. Resolves esbuild from either repo's node_modules. |
| `generate-visualization-og-image.mjs` | Renders one OG social image (1200×630 PNG): parses `site/assets/visualization-customizer.js` with regexes to extract a viz definition (id/label/category/description/config) and the `sampleReport` function; generates a styled HTML card embedding the bundled plugin visualizations; screenshots it via headless Chrome (`CHROME_PATH` override, temp profile, screenshot polling with timeout/kill). Flags: `--viz`, `--colors` (9 palettes incl. theme/time-md/monochrome/warm-console/graphite-violet/system/editor-dark/midnight/daybreak), `--theme dark|light`, `--out`. Output under `site/assets/visualization-og/<viz>/<palette>-<theme>-theme.png`. |
| `generate-visualization-og-images.mjs` | Batch driver for the single OG generator: enumerates all viz × color scheme × theme jobs (default dark-only themes), skips existing outputs unless `--force`, supports `--viz/--colors/--themes/--limit`, spawns each job as a subprocess with timeout, reports generated/skipped/failed counts and exits nonzero on failures. |
| `generate-visualization-pages.mjs` | SEO page factory: for every extracted visualization × data filter (`all` + its category) × 9 color schemes, writes static `index.html` under `site/visualizations/<filter-slug>/<viz-id>/<scheme-slug>/` by rewriting the template head (title/description/canonical/OG/twitter tags + SoftwareApplication JSON-LD) and body placeholders; picks existing OG image or falls back to app icon; purges previously generated dirs; injects generated URLs into `sitemap.xml` between marker comments. |
| `sync-firefox-extension.mjs` | Keeps Firefox extension build in lockstep with Chromium: copies shared assets (`service_worker.js`, `blocked.html`, `blocked.js`) from `browser-extension/chromium/` to `browser-extension/firefox/`; `--check` mode verifies byte-equality instead of copying (CI drift guard, exits nonzero with actionable message). Validates Firefox manifest.json parses. |
| (non-mjs, present) `deploy-website.sh`, `seed-tart-time-md-demo.sh` | Shell automation (out of declared scope; deployment and demo-environment seeding). |

---

## 6. Observations / risks (informational; read-only pass)

- `activate.js` records activations per device but enforces **no seat count** — unlimited devices can activate one license.
- `download-trial.js` and `download-version.js` serve releases with **no purchase/token gating** (trial download is intentionally ungated; version endpoint likewise).
- `stripe-webhook.js` supports `ALLOW_UNVERIFIED_STRIPE_WEBHOOKS=true` which skips signature verification — safe only if never set in production.
- `verify-checkout-session.js` returns the **full plaintext activation key** to anyone holding the `cs_…` session ID (Stripe checkout URLs are secret-bearing, so this mirrors Stripe's own model, but worth noting).
- Root `wrangler.toml` contains a real-looking D1 database id; `.dev.vars.example` contains a concrete `CLOUDFLARE_ACCOUNT_ID` value.
- `analytics.js` accepts arbitrary client-supplied funnel/source/metadata strings (only event name whitelisted) — spam surface into `sales_events`.
- Sync-worker security posture is notably strong: hash-only credentials, zero-knowledge ciphertext storage, quota triggers as concurrency backstops, atomic pairing transactions, strict envelope validation, generic internal errors.
