import { generateTrialToken, hashTrialToken, previewTrialToken } from './license.js';
import { readEnv } from './http.js';
import { isTrialCheckoutSession, retrieveCheckoutSession, retrieveSetupIntent, trialChargeAmount, trialChargeCurrency } from './stripe.js';

function nowIso() {
  return new Date().toISOString();
}

export function trialDays(env) {
  const configured = Number.parseInt(readEnv(env, 'TIME_MD_TRIAL_DAYS', '14'), 10);
  return Number.isFinite(configured) && configured > 0 ? configured : 14;
}

export function formatAmount(amount, currency) {
  return new Intl.NumberFormat('en-US', {
    style: 'currency',
    currency: currency || 'USD',
  }).format(amount / 100);
}

export function trialResponse(row, origin = 'https://timemd.app') {
  return {
    valid: true,
    status: row.status,
    trial_id: row.id,
    trial_token: row.trial_token,
    trial_token_preview: row.trial_token_preview,
    started_at: row.started_at,
    expires_at: row.expires_at,
    customer_email: row.customer_email || '',
    amount_total: row.amount_total || trialChargeAmount({}),
    amount_display: formatAmount(row.amount_total || trialChargeAmount({}), row.currency || 'usd'),
    currency: row.currency || 'usd',
    session_id: row.stripe_session_id || '',
    download_url: `${origin.replace(/\/$/, '')}/api/download-trial`,
  };
}

async function insertTrialRow(db, row) {
  await db
    .prepare(
      `INSERT INTO trials (
        id, trial_token, trial_token_hash, trial_token_preview, device_hash, status,
        started_at, expires_at, last_seen_at, app_version, stripe_session_id,
        stripe_setup_intent_id, stripe_customer_id, stripe_payment_method_id,
        customer_email, amount_total, currency
      ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    )
    .bind(
      row.id,
      row.trial_token,
      row.trial_token_hash,
      row.trial_token_preview,
      row.device_hash,
      row.status,
      row.started_at,
      row.expires_at,
      row.last_seen_at,
      row.app_version,
      row.stripe_session_id,
      row.stripe_setup_intent_id,
      row.stripe_customer_id,
      row.stripe_payment_method_id,
      row.customer_email,
      row.amount_total,
      row.currency,
    )
    .run();
}

export async function getOrCreateTrialFromCheckoutSession(env, sessionId, options = {}) {
  if (!env?.DB) throw new Error('D1 DB binding is not configured.');

  const existing = await env.DB.prepare('SELECT * FROM trials WHERE stripe_session_id = ? LIMIT 1').bind(sessionId).first();
  if (existing) {
    return { row: existing, created: false };
  }

  const session = options.session || (await retrieveCheckoutSession(env, sessionId, { expandLineItems: false }));
  if (!isTrialCheckoutSession(session)) {
    const error = new Error('Trial setup is not a completed time.md trial Checkout Session.');
    error.status = 402;
    error.checkoutStatus = session?.status || 'not_complete';
    throw error;
  }

  const setupIntentId = typeof session.setup_intent === 'string' ? session.setup_intent : session.setup_intent?.id;
  if (!setupIntentId) {
    const error = new Error('Trial Checkout Session did not include a SetupIntent.');
    error.status = 422;
    throw error;
  }

  const setupIntent = await retrieveSetupIntent(env, setupIntentId);
  if (setupIntent.status !== 'succeeded') {
    const error = new Error('Trial setup is not complete yet.');
    error.status = 402;
    error.checkoutStatus = setupIntent.status || 'setup_incomplete';
    throw error;
  }

  const customerId = typeof session.customer === 'string'
    ? session.customer
    : typeof setupIntent.customer === 'string'
      ? setupIntent.customer
      : setupIntent.customer?.id;
  const paymentMethodId = typeof setupIntent.payment_method === 'string' ? setupIntent.payment_method : setupIntent.payment_method?.id;
  if (!customerId || !paymentMethodId) {
    const error = new Error('Stripe did not return a reusable customer/payment method for this trial.');
    error.status = 422;
    throw error;
  }

  const startedAt = new Date();
  const expiresAt = new Date(startedAt.getTime() + trialDays(env) * 24 * 60 * 60 * 1000);
  const trialToken = generateTrialToken();
  const tokenHash = await hashTrialToken(trialToken);
  const trialId = crypto.randomUUID();
  const row = {
    id: trialId,
    trial_token: trialToken,
    trial_token_hash: tokenHash,
    trial_token_preview: previewTrialToken(trialToken),
    device_hash: `pending:${trialId}`,
    status: 'trialing',
    started_at: startedAt.toISOString(),
    expires_at: expiresAt.toISOString(),
    last_seen_at: nowIso(),
    app_version: '',
    stripe_session_id: session.id,
    stripe_setup_intent_id: setupIntent.id,
    stripe_customer_id: customerId,
    stripe_payment_method_id: paymentMethodId,
    customer_email: session.customer_details?.email || session.customer_email || '',
    amount_total: trialChargeAmount(env),
    currency: trialChargeCurrency(env),
  };

  try {
    await insertTrialRow(env.DB, row);
    return { row, created: true };
  } catch (error) {
    // Webhook and success-page verification can race. If another request won,
    // return the existing row instead of failing the customer-facing flow.
    const racedExisting = await env.DB.prepare('SELECT * FROM trials WHERE stripe_session_id = ? LIMIT 1').bind(sessionId).first();
    if (racedExisting) {
      return { row: racedExisting, created: false };
    }
    throw error;
  }
}
