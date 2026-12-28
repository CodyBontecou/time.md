# Cloudflare commerce portal

The time.md website is hosted on **Cloudflare Pages** with **Pages Functions**.

The portal supports a one-time paid macOS app with a free trial. Users can download the installer before purchase, but after onboarding the app unlocks only through a **free trial** via Stripe Checkout Setup mode or a one-time desktop license through Stripe Checkout. Standard pricing is **$19.99 USD**; the soft-launch window charges **$5 USD** for 48 hours (configurable through launch pricing environment variables). Trial checkout issues a trial key; paid checkout creates an activation key, stores fulfillment and sales-funnel records in D1, and emails the customer through Cloudflare Email Service.

## Cloudflare resources

Cloudflare is configured to reuse the existing D1 database because this account has reached its D1 database limit. A dedicated R2 bucket was created for trial and paid binaries.

Current bindings:

| Binding | Type | Resource | Required |
| --- | --- | --- | --- |
| `DB` | D1 database | `isolated-tech-store` (`32793cc4-3186-48c0-a2ca-74b071510ce1`) | Yes |
| `RELEASE_BUCKET` | R2 bucket | `time-md-releases` | Yes, for trial and paid binary delivery |
| Cloudflare Email Service REST API | Account API | `cody@isolated.tech` sender | Yes, for license emails |

Apply the schema:

```bash
npm run db:migrate:remote
```

For email sending, enable Cloudflare Email Service / Email Routing for `isolated.tech`, verify `cody@isolated.tech` as the sender address used by `FROM_EMAIL`, and create an API token with Cloudflare Email Service send permission. Store that token in `CLOUDFLARE_EMAIL_API_TOKEN`.

For local development, copy `.dev.vars.example` to `.dev.vars` and run:

```bash
npm run db:migrate:local
npm run dev
```

## Cloudflare Pages settings

Use these Pages settings:

| Setting | Value |
| --- | --- |
| Framework preset | None |
| Build command | leave blank |
| Build output directory | `site` |
| Functions directory | `functions` |

Deploy from CLI:

```bash
npm run deploy
```

## Environment variables

Set these in Cloudflare Pages → Settings → Environment variables. Trim copied secrets so they have no trailing spaces or newlines.

Email delivery uses Cloudflare Email Service's REST API; there is no third-party email provider.

| Variable | Required | Purpose |
| --- | --- | --- |
| `STRIPE_SECRET_KEY` | Yes | Stripe secret key used by Checkout, verification, download, and webhook routes. |
| `STRIPE_WEBHOOK_SECRET` | Yes | Stripe webhook signing secret for `/api/stripe-webhook`. |
| `SITE_URL` | Yes | Canonical site origin, e.g. `https://timemd.app`. |
| `CLOUDFLARE_ACCOUNT_ID` | Yes | Cloudflare account ID (`e4265f322e6380ee832b83ad45e3e8c0`). |
| `CLOUDFLARE_EMAIL_API_TOKEN` | Yes | Cloudflare API token with Email Service send permission. |
| `FROM_EMAIL` | Yes | Verified Cloudflare Email sender. Set to `cody@isolated.tech`. |
| `SUPPORT_EMAIL` | Recommended | Support address shown in emails. Defaults to `cody@isolated.tech`. |
| `TIME_MD_TRIAL_DAYS` | Optional | Trial length in days. Defaults to `14`. |
| `TIME_MD_DOWNLOAD_URL` | Optional | Public latest-release URL. Production sets this to `https://downloads.timemd.app/time.md-latest-macOS.zip` so download endpoints redirect to the R2 custom domain instead of streaming large ZIPs through Pages Functions. |
| `TIME_MD_RELEASE_OBJECT_KEY` | Optional | R2 object key for trial/paid release download fallback when `TIME_MD_DOWNLOAD_URL` is unset, e.g. `time.md-latest-macOS.zip`. |
| `TIME_MD_DOWNLOAD_URL_TEMPLATE` | Optional | Versioned public release URL template for Sparkle/download-version. Production sets this to `https://downloads.timemd.app/time.md-v{version}-macOS.zip`. |
| `TIME_MD_RELEASE_OBJECT_KEY_TEMPLATE` | Optional | Versioned R2 key template fallback when `TIME_MD_DOWNLOAD_URL_TEMPLATE` is unset. Defaults to `time.md-v{version}-macOS.zip`. |
| `STRIPE_PRICE_ID` | Optional | Existing Stripe Price ID for the standard license. If omitted, the API creates inline price data for `$19.99 USD`. |
| `STRIPE_UNIT_AMOUNT_CENTS` | Optional | Standard inline price amount in cents. Defaults to `1999`. Ignored for standard checkouts when `STRIPE_PRICE_ID` is set. |
| `TIME_MD_LAUNCH_OFFER_ENDS_AT` | Optional | ISO timestamp for the soft-launch cutoff. Defaults to `2026-07-09T11:10:19Z`; keep in sync with the static countdown copy. |
| `STRIPE_LAUNCH_PRICE_ID` | Optional | Existing Stripe Price ID for the temporary launch price. If omitted during the launch window, the API creates inline `$5 USD` price data even when `STRIPE_PRICE_ID` is set. |
| `STRIPE_LAUNCH_UNIT_AMOUNT_CENTS` | Optional | Launch inline price amount in cents. Defaults to `500`. |
| `STRIPE_CURRENCY` | Optional | Inline currency. Defaults to `usd`. |
| `STRIPE_AUTOMATIC_TAX` | Optional | Set to `true` to enable Stripe automatic tax if configured in Stripe. |

## Stripe webhook

Create a Stripe webhook endpoint:

```txt
https://timemd.app/api/stripe-webhook
```

Subscribe to:

```txt
checkout.session.completed
checkout.session.async_payment_succeeded
```

The webhook verifies the Stripe signature, retrieves the Checkout Session, creates the order/license in D1 for paid sessions, creates the trial row for setup-mode trial sessions, records sales analytics, and sends activation email through Cloudflare Email Service when needed.

## Runtime flow

1. Website download buttons provide the macOS installer through `GET /api/download-trial` on `timemd.app`; Sparkle uses `GET /api/download-version?version=...` for version-pinned update assets.
2. The app shows onboarding before collectors start, then presents the trial/license unlock screen.
3. The app unlock screen calls `POST /api/create-trial-checkout-session` with `return_to_app: true` when the user starts the free trial.
4. The Cloudflare Function creates a Stripe Checkout Session in `setup` mode so Stripe handles trial setup. time.md never receives full payment details.
5. Stripe returns trial users to `/trial-success.html?open_app=1&session_id={CHECKOUT_SESSION_ID}`.
6. The success page verifies the session, then opens `timemd://activate-trial?session_id=...`.
7. The app handles the deep link, calls `/api/verify-trial-checkout-session`, receives the trial key, then calls `POST /api/verify-trial` to bind the trial to the app's random device ID and cache the trial token in Keychain.
8. Later app launches call `POST /api/verify-trial` in the background to refresh trial status until expiration.
9. Buy buttons call `POST /api/create-checkout-session`.
10. The Cloudflare Function creates a Stripe Checkout Session for the one-time paid license.
11. Stripe returns paid customers to `/success.html?session_id={CHECKOUT_SESSION_ID}` or `/cancel.html`.
12. `/api/verify-checkout-session` retrieves the Stripe session, creates/reuses the activation key, sends email if needed, records the paid verification event, and returns the paid download URL.
13. Stripe webhook performs the same paid fulfillment asynchronously for reliability and also records setup-mode trial completions that may never hit the success page.
14. `/api/download?session_id=...` verifies payment and redirects to `TIME_MD_DOWNLOAD_URL` when set, otherwise streams from R2 when configured. `/api/download-version?version=...` serves versioned update ZIPs for the timemd.app appcast.

## Sales analytics

The sales funnel uses a first-party `sales_events` table created by `migrations/0004_sales_analytics.sql`. Events are best-effort: failed analytics writes are logged but do not block checkout, downloads, activation, or trial verification.

Recorded events include:

| Event | Source | Notes |
| --- | --- | --- |
| `download_cta_clicked` | Browser `/api/analytics` beacon | Marketing-site download CTA click. |
| `download_requested` | Download endpoints | Latest trial download and paid download requests. |
| `checkout_cta_clicked` | Browser `/api/analytics` beacon | Trial/license CTA before creating Stripe Checkout. |
| `checkout_session_created` | Checkout Functions | Dedupe key: Stripe Checkout Session ID. |
| `checkout_cancel_page_view` | Browser `/api/analytics` beacon | Cancel page visit after leaving Stripe Checkout. |
| `trial_checkout_webhook_completed` | Stripe webhook | Creates/records trial setup even if the success page is skipped. |
| `trial_checkout_verified` | Trial success page / app deep-link flow | Returns the trial token to the app/success page. |
| `trial_activated` | `POST /api/verify-trial` | First device binding for a trial token. |
| `trial_expired` | `POST /api/verify-trial` | Recorded when an expired trial is detected. |
| `paid_checkout_webhook_fulfilled` | Stripe webhook | Paid session fulfilled and email sent/skipped. |
| `paid_checkout_verified` | Paid success page | Paid session verified by the customer-facing page. |
| `license_activated` | `POST /api/activate` | First activation for a license/device pair. |

The table intentionally avoids screen-time data, browser history, typed content, full IP addresses, and full user-agent strings. Stored fields are limited to event name, funnel, source, anonymous browser session ID, Stripe Checkout Session ID, order/license/trial IDs, status, amount/currency, app version, page/referrer/UTM fields, country, and small sanitized metadata.

Useful D1 queries:

```sql
-- Daily funnel events
SELECT date(occurred_at) AS day, event_name, funnel, COUNT(*) AS events
FROM sales_events
GROUP BY day, event_name, funnel
ORDER BY day DESC, event_name;

-- Current end-to-end counts from canonical commerce tables
SELECT 'trial_setups' AS metric, COUNT(*) AS value FROM trials
UNION ALL SELECT 'active_trials_by_clock', COUNT(*) FROM trials WHERE datetime(expires_at) > datetime('now')
UNION ALL SELECT 'paid_orders', COUNT(*) FROM orders WHERE amount_total > 0
UNION ALL SELECT 'gross_cents', COALESCE(SUM(amount_total), 0) FROM orders WHERE amount_total > 0
UNION ALL SELECT 'licenses_activated', COUNT(DISTINCT license_id) FROM activations;
```

Run against production with:

```bash
NO_COLOR=1 TERM=dumb timeout 20 npx wrangler d1 execute isolated-tech-store --remote --command="SELECT event_name, COUNT(*) FROM sales_events GROUP BY event_name;" </dev/null
```

## Trial endpoints

Trials require Stripe Checkout trial setup from the app unlock screen before the app receives a trial key. The server stores the SHA-256 device hash after first app activation, a trial token/token hash, Stripe session/setup/customer/payment-method IDs, start and expiration dates, status, app version, and last-seen timestamp. Trial duration is controlled by `TIME_MD_TRIAL_DAYS` and defaults to 14 days.

Create a free trial Checkout Session:

```txt
POST /api/create-trial-checkout-session
```

Optional body from the macOS app:

```json
{
  "source": "time.md macOS app unlock screen",
  "return_to_app": true
}
```

Response:

```json
{
  "id": "cs_...",
  "url": "https://checkout.stripe.com/..."
}
```

Verify the completed trial Checkout Session:

```txt
GET /api/verify-trial-checkout-session?session_id=cs_...
```

Response:

```json
{
  "valid": true,
  "status": "trialing",
  "trial_id": "...",
  "trial_token": "TMDTRIAL-...",
  "trial_token_preview": "TMDTRIAL…ABCD",
  "started_at": "2026-06-04T00:00:00.000Z",
  "expires_at": "2026-06-18T00:00:00.000Z",
  "download_url": "https://timemd.app/api/download-trial"
}
```

Verify a saved trial:

```txt
POST /api/verify-trial
```

Body:

```json
{
  "trial_token": "TMDTRIAL-...",
  "device_id": "random-stable-device-id",
  "app_version": "2.5.0"
}
```

Expired trials return `410` with `valid: false` and `status: "expired"`.

## Activation keys

Activation keys are generated by Cloudflare Functions and stored in D1 with a SHA-256 hash and preview value. The current endpoint for app-side paid-license validation is:

```txt
POST /api/activate
```

Body:

```json
{
  "activation_key": "TMD-XXXX-XXXX-XXXX-XXXX-XXXX",
  "device_id": "optional-stable-device-id",
  "app_version": "2.5.0"
}
```

Response:

```json
{
  "valid": true,
  "status": "active",
  "license_id": "...",
  "activation_key_preview": "TMD-ABCD…WXYZ"
}
```

The macOS desktop app allows onboarding before entitlement, but keeps local collectors and the main app locked behind either an active trial or this paid activation endpoint. After onboarding, users can open the free trial checkout, return through the `timemd://activate-trial` deep link, paste a fallback trial key, or paste the paid activation key from the success page/license email. The app sends only entitlement data, app version, and a random locally generated device ID; the endpoint stores only the device hash in D1. A successful paid activation is cached locally in Keychain/UserDefaults so the app can continue working if later launches are offline, while background reverification can revoke invalid keys.

## Sending license emails again

Support can trigger another send with a paid Checkout Session ID:

```bash
curl -X POST https://timemd.app/api/send-license-email \
  -H 'content-type: application/json' \
  -d '{"session_id":"cs_live_..."}'
```

## Complimentary myself.md access

Paid customers can open Settings → License & Trial → Claim myself.md access, or `/myself-claim.html` from the website footer or purchase-success page. Enter the activation key from the purchase email and choose Verify purchase and continue. The browser opens myself.md's existing OAuth login and explicit account confirmation. Each Stripe payment can unlock one account.

`POST /api/myself-proof` verifies the key hash against an active D1 license and retrieves its live Stripe Checkout Session and PaymentIntent. It requires a completed time.md desktop-license payment with a positive amount and captured successful charge, no refund (including partial refunds), and no dispute. Trials, free licenses, revoked licenses and test-mode payments are ineligible. Failure returns 400/403/503 with a safe error and no-store response. No device activation, email or license issuance occurs. Only the canonical `time.md:stripe` payment intent reference is returned.

`POST /api/myself-claim` accepts the activation key and forwards it to the fixed `https://myself.md/api/migration/proof` route. That route independently calls the fixed time.md verifier and issues its existing 15-minute random ticket. The time.md endpoint returns `status: awaiting_user` and an allowlisted myself.md claim URL; access is granted only after user sign-in and account confirmation. The key never enters a URL or browser storage. Only the random ticket crosses the OAuth handoff. Existing manual grants and automatic claims share the payment intent ID, preventing a second account claim. Grants are permanent once redeemed, matching the other existing-customer migrations.

Use the existing DB and STRIPE_SECRET_KEY configuration. Deploy the time.md verification endpoint first, the myself.md verifier second, then publish the claim page and Mac update. The website/API claim flow was deployed on 12 October 2026. Actual customer Stripe verification and redemption remain untested; the native Mac Settings link requires a later signed app release. `npm run verify:myself-claim` exercises real handlers with SQLite and Stripe fixtures; run a real purchaser claim before release.

Agent parity: myself.md's authenticated `get_lifetime_access` returns the same time.md claim URL, user steps and entitlement state. Secure activation-key entry, OAuth sign-in and account confirmation are browser handoffs requiring the user. Agents cannot redeem a claim or self-grant access; a later read reports completion after the shared billing service has applied it.

The live rollout uses fetch `redirect: manual` and rejects redirects, because Cloudflare Workers rejects `redirect: error`. The regression suite includes upstream HTTP 302 rejection. Live smoke checks use a nonexistent license key to verify HTTP 403 through the complete time.md → myself.md → time.md verification chain without issuing a ticket or granting access.
