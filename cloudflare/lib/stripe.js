import { readEnv } from './http.js';

const STRIPE_API_BASE = 'https://api.stripe.com/v1';
const STANDARD_UNIT_AMOUNT_CENTS = 1999;
const LAUNCH_UNIT_AMOUNT_CENTS = 500;
// 48 hours from the soft-launch post. Keep in sync with site/script.js and site/index.html.
const DEFAULT_LAUNCH_OFFER_ENDS_AT = '2026-07-09T11:10:19Z';
const encoder = new TextEncoder();

function toFormBody(params = {}) {
  const body = new URLSearchParams();
  for (const [key, value] of Object.entries(params)) {
    if (value === undefined || value === null || value === '') continue;
    body.append(key, String(value));
  }
  return body;
}

function bytesToHex(bytes) {
  return [...bytes].map((byte) => byte.toString(16).padStart(2, '0')).join('');
}

function timingSafeEqual(a, b) {
  if (typeof a !== 'string' || typeof b !== 'string' || a.length !== b.length) return false;

  let diff = 0;
  for (let i = 0; i < a.length; i += 1) {
    diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return diff === 0;
}

export async function stripeRequest(env, method, path, params = {}) {
  const secretKey = readEnv(env, 'STRIPE_SECRET_KEY');
  if (!secretKey) throw new Error('STRIPE_SECRET_KEY is not configured.');

  const upperMethod = method.toUpperCase();
  let url = `${STRIPE_API_BASE}${path}`;
  const init = {
    method: upperMethod,
    headers: {
      authorization: `Bearer ${secretKey}`,
    },
  };

  const formBody = toFormBody(params);
  if (upperMethod === 'GET') {
    const query = formBody.toString();
    if (query) url = `${url}?${query}`;
  } else {
    init.headers['content-type'] = 'application/x-www-form-urlencoded';
    init.body = formBody.toString();
  }

  const response = await fetch(url, init);
  const text = await response.text();
  const payload = text ? JSON.parse(text) : {};

  if (!response.ok) {
    const error = new Error(payload?.error?.message || `Stripe returned HTTP ${response.status}.`);
    error.status = response.status;
    error.stripe = payload?.error;
    throw error;
  }

  return payload;
}

function parsePositiveInteger(value, fallback) {
  const amount = Number.parseInt(value, 10);
  return Number.isFinite(amount) && amount > 0 ? amount : fallback;
}

export function launchOfferEndsAt(env) {
  const configured = readEnv(env, 'TIME_MD_LAUNCH_OFFER_ENDS_AT', DEFAULT_LAUNCH_OFFER_ENDS_AT);
  const configuredTime = Date.parse(configured);
  const defaultTime = Date.parse(DEFAULT_LAUNCH_OFFER_ENDS_AT);

  // Keep the backend aligned with the static launch countdown even if a stale
  // production env var is present. A future env timestamp can still extend the
  // launch window, but an expired/invalid one must not silently revert Checkout
  // to the standard $19.99 Price while the site advertises $5.
  if (!Number.isFinite(configuredTime)) return DEFAULT_LAUNCH_OFFER_ENDS_AT;
  if (Number.isFinite(defaultTime) && configuredTime < defaultTime) return DEFAULT_LAUNCH_OFFER_ENDS_AT;
  return configured;
}

export function isLaunchOfferActive(env, now = Date.now()) {
  const endsAt = Date.parse(launchOfferEndsAt(env));
  return Number.isFinite(endsAt) && now < endsAt;
}

function standardLicenseAmount(env) {
  return parsePositiveInteger(readEnv(env, 'STRIPE_UNIT_AMOUNT_CENTS', String(STANDARD_UNIT_AMOUNT_CENTS)), STANDARD_UNIT_AMOUNT_CENTS);
}

function launchLicenseAmount(env) {
  return parsePositiveInteger(readEnv(env, 'STRIPE_LAUNCH_UNIT_AMOUNT_CENTS', String(LAUNCH_UNIT_AMOUNT_CENTS)), LAUNCH_UNIT_AMOUNT_CENTS);
}

function currentLicenseAmount(env) {
  return isLaunchOfferActive(env) ? launchLicenseAmount(env) : standardLicenseAmount(env);
}

function formatAmount(amount, currency) {
  return new Intl.NumberFormat('en-US', {
    style: 'currency',
    currency,
  }).format(amount / 100);
}

function buildInlineLineItemParams(env, amount, { launchActive = false } = {}) {
  return {
    'line_items[0][price_data][currency]': trialChargeCurrency(env),
    'line_items[0][price_data][unit_amount]': amount,
    'line_items[0][price_data][product_data][name]': readEnv(env, 'STRIPE_PRODUCT_NAME', 'time.md macOS Desktop License'),
    'line_items[0][price_data][product_data][description]': launchActive
      ? readEnv(
          env,
          'STRIPE_LAUNCH_PRODUCT_DESCRIPTION',
          '48-hour soft launch price for the local-only time.md macOS desktop application.',
        )
      : readEnv(
          env,
          'STRIPE_PRODUCT_DESCRIPTION',
          'One-time license for the local-only time.md macOS desktop application.',
        ),
    'line_items[0][price_data][product_data][metadata][app]': 'time.md',
    'line_items[0][price_data][product_data][metadata][platform]': 'macOS',
    'line_items[0][price_data][product_data][metadata][pricing]': launchActive ? 'soft-launch-48-hour' : 'standard',
    'line_items[0][quantity]': 1,
  };
}

function buildLineItemParams(env) {
  const launchActive = isLaunchOfferActive(env);

  if (launchActive) {
    const launchPriceId = readEnv(env, 'STRIPE_LAUNCH_PRICE_ID');
    if (launchPriceId) {
      return {
        'line_items[0][price]': launchPriceId,
        'line_items[0][quantity]': 1,
      };
    }

    return buildInlineLineItemParams(env, launchLicenseAmount(env), { launchActive: true });
  }

  const priceId = readEnv(env, 'STRIPE_PRICE_ID');
  if (priceId) {
    return {
      'line_items[0][price]': priceId,
      'line_items[0][quantity]': 1,
    };
  }

  return buildInlineLineItemParams(env, standardLicenseAmount(env));
}

export async function createCheckoutSession(env, { origin, customerEmail, source = 'marketing-site' }) {
  const launchActive = isLaunchOfferActive(env);
  const currency = trialChargeCurrency(env);
  const currentAmountDisplay = formatAmount(currentLicenseAmount(env), currency);
  const standardAmountDisplay = formatAmount(standardLicenseAmount(env), currency);
  const launchEndsAt = launchOfferEndsAt(env);

  return stripeRequest(env, 'POST', '/checkout/sessions', {
    mode: 'payment',
    success_url: `${origin}/success.html?session_id={CHECKOUT_SESSION_ID}`,
    cancel_url: `${origin}/cancel.html`,
    allow_promotion_codes: !launchActive,
    billing_address_collection: 'auto',
    customer_creation: 'always',
    customer_email: customerEmail,
    'automatic_tax[enabled]': readEnv(env, 'STRIPE_AUTOMATIC_TAX') === 'true',
    'metadata[app]': 'time.md',
    'metadata[product]': 'desktop-license',
    'metadata[source]': String(source).slice(0, 80),
    'metadata[pricing]': launchActive ? 'soft-launch-48-hour' : 'standard',
    'metadata[launch_offer_ends_at]': launchActive ? launchEndsAt : undefined,
    'payment_intent_data[metadata][app]': 'time.md',
    'payment_intent_data[metadata][product]': 'desktop-license',
    'payment_intent_data[metadata][pricing]': launchActive ? 'soft-launch-48-hour' : 'standard',
    'custom_text[submit][message]': launchActive
      ? `Soft launch price: ${currentAmountDisplay} (normally ${standardAmountDisplay}) until ${launchEndsAt}. After payment, return to time.md to verify your order, receive your activation key, and download the macOS app.`
      : 'After payment, return to time.md to verify your order, receive your activation key, and download the macOS app.',
    ...buildLineItemParams(env),
  });
}

export function trialChargeAmount(env) {
  return standardLicenseAmount(env);
}

export function trialChargeCurrency(env) {
  return readEnv(env, 'STRIPE_CURRENCY', 'usd') || 'usd';
}

export async function createTrialCheckoutSession(env, { origin, customerEmail, source = 'trial-portal', returnToApp = false }) {
  const trialDays = Number.parseInt(readEnv(env, 'TIME_MD_TRIAL_DAYS', '14'), 10) || 14;
  const launchActive = isLaunchOfferActive(env);
  const amount = trialChargeAmount(env);
  const currency = trialChargeCurrency(env);
  const amountDisplay = formatAmount(amount, currency);
  const launchAmountDisplay = formatAmount(launchLicenseAmount(env), currency);
  const launchEndsAt = launchOfferEndsAt(env);
  const successUrl = returnToApp
    ? `${origin}/trial-success.html?open_app=1&session_id={CHECKOUT_SESSION_ID}`
    : `${origin}/trial-success.html?session_id={CHECKOUT_SESSION_ID}`;

  return stripeRequest(env, 'POST', '/checkout/sessions', {
    mode: 'setup',
    currency,
    success_url: successUrl,
    cancel_url: `${origin}/cancel.html`,
    billing_address_collection: 'auto',
    customer_creation: 'always',
    customer_email: customerEmail,
    'metadata[app]': 'time.md',
    'metadata[product]': 'desktop-trial',
    'metadata[source]': String(source).slice(0, 80),
    'metadata[return_to_app]': returnToApp ? 'true' : 'false',
    'metadata[trial_days]': trialDays,
    'metadata[amount_total]': amount,
    'metadata[currency]': currency,
    'metadata[pricing]': launchActive ? 'soft-launch-48-hour' : 'standard',
    'metadata[launch_offer_ends_at]': launchActive ? launchEndsAt : undefined,
    'setup_intent_data[metadata][app]': 'time.md',
    'setup_intent_data[metadata][product]': 'desktop-trial',
    'setup_intent_data[metadata][trial_days]': trialDays,
    'setup_intent_data[metadata][amount_total]': amount,
    'setup_intent_data[metadata][currency]': currency,
    'setup_intent_data[metadata][pricing]': launchActive ? 'soft-launch-48-hour' : 'standard',
    'custom_text[submit][message]': launchActive
      ? `Your card is stored securely by Stripe to activate the ${trialDays}-day time.md trial. You will not be charged today. Buy during the 48-hour soft launch for ${launchAmountDisplay}; after ${launchEndsAt}, the standard one-time license is ${amountDisplay}.`
      : `Your card is stored securely by Stripe to activate the ${trialDays}-day time.md trial. You will not be charged today. Buy the ${amountDisplay} license if you want to keep using time.md after the trial.`,
  });
}

export async function retrieveCheckoutSession(env, sessionId, { expandLineItems = true } = {}) {
  return stripeRequest(
    env,
    'GET',
    `/checkout/sessions/${encodeURIComponent(sessionId)}`,
    expandLineItems ? { 'expand[]': 'line_items.data.price.product' } : {},
  );
}

export async function retrieveSetupIntent(env, setupIntentId) {
  return stripeRequest(env, 'GET', `/setup_intents/${encodeURIComponent(setupIntentId)}`);
}

export function isPaidLicenseCheckoutSession(session) {
  if (!session || session.mode !== 'payment') return false;

  // Only paid desktop-license Checkout Sessions may mint activation keys. Trial
  // setup uses Checkout mode=setup and must never be treated as a paid license
  // just because the setup Session reached status=complete.
  const product = session.metadata?.product;
  if (product && product !== 'desktop-license') return false;

  if (session.payment_status === 'paid') return true;

  // A 100%-off promotion code can complete without collecting money. Accept
  // that only for payment-mode license Sessions whose total is actually zero.
  return session.payment_status === 'no_payment_required' && session.status === 'complete' && session.amount_total === 0;
}

export function isTrialCheckoutSession(session) {
  return Boolean(
    session &&
      session.mode === 'setup' &&
      session.status === 'complete' &&
      session.metadata?.product === 'desktop-trial',
  );
}

export function isPaidCheckoutSession(session) {
  return isPaidLicenseCheckoutSession(session);
}

export function getCheckoutEmail(session) {
  return session?.customer_details?.email || session?.customer_email || '';
}

export async function verifyStripeWebhookSignature(rawBody, signatureHeader, webhookSecret, toleranceSeconds = 300) {
  if (!signatureHeader) return false;

  const parts = Object.fromEntries(
    signatureHeader.split(',').map((part) => {
      const [key, value] = part.split('=');
      return [key, value];
    }),
  );
  const timestamp = parts.t;
  const signature = parts.v1;
  if (!timestamp || !signature) return false;

  const age = Math.abs(Math.floor(Date.now() / 1000) - Number(timestamp));
  if (Number.isFinite(age) && age > toleranceSeconds) return false;

  const key = await crypto.subtle.importKey(
    'raw',
    encoder.encode(webhookSecret),
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['sign'],
  );
  const signedPayload = `${timestamp}.${rawBody}`;
  const digest = await crypto.subtle.sign('HMAC', key, encoder.encode(signedPayload));
  const expected = bytesToHex(new Uint8Array(digest));

  return timingSafeEqual(expected, signature);
}
