const MAX_STRING_LENGTH = 500;
const EVENT_NAME_PATTERN = /^[a-z][a-z0-9_.:-]{1,80}$/;

function nowIso() {
  return new Date().toISOString();
}

function normalizeString(value, maxLength = MAX_STRING_LENGTH) {
  if (value === undefined || value === null) return null;
  const trimmed = String(value).trim();
  if (!trimmed) return null;
  return trimmed.slice(0, maxLength);
}

function normalizeEventName(value) {
  const eventName = normalizeString(value, 96);
  if (!eventName || !EVENT_NAME_PATTERN.test(eventName)) return '';
  return eventName;
}

function normalizeAmount(value) {
  if (value === undefined || value === null || value === '') return null;
  const parsed = Number.parseInt(value, 10);
  return Number.isFinite(parsed) ? parsed : null;
}

function normalizeCountry(value) {
  const country = normalizeString(value, 8);
  if (!country) return null;
  return /^[A-Z0-9]{2,8}$/i.test(country) ? country.toUpperCase() : null;
}

function pickContextValue(bodyContext, url, name) {
  const bodyValue = normalizeString(bodyContext?.[name], 220);
  if (bodyValue) return bodyValue;
  return normalizeString(url.searchParams.get(name), 220);
}

function safeMetadata(metadata) {
  if (!metadata || typeof metadata !== 'object' || Array.isArray(metadata)) return null;

  const sanitized = {};
  for (const [key, value] of Object.entries(metadata)) {
    const cleanKey = normalizeString(key, 64);
    if (!cleanKey) continue;

    if (value === undefined || value === null) {
      sanitized[cleanKey] = null;
    } else if (typeof value === 'number' || typeof value === 'boolean') {
      sanitized[cleanKey] = value;
    } else {
      sanitized[cleanKey] = normalizeString(value, 300);
    }
  }

  const json = JSON.stringify(sanitized);
  return json === '{}' ? null : json.slice(0, 4000);
}

export function analyticsContextFromRequest(request, bodyContext = {}) {
  const url = new URL(request.url);
  const referrer = normalizeString(bodyContext?.referrer, 500) || normalizeString(request.headers.get('referer'), 500);

  return {
    analyticsSessionId:
      normalizeString(bodyContext?.session_id, 80) ||
      normalizeString(bodyContext?.analytics_session_id, 80) ||
      normalizeString(url.searchParams.get('as'), 80) ||
      normalizeString(url.searchParams.get('analytics_session_id'), 80),
    path: normalizeString(bodyContext?.path, 500) || normalizeString(url.pathname, 500),
    landingPath: normalizeString(bodyContext?.landing_path, 500) || normalizeString(bodyContext?.landingPath, 500),
    referrer,
    utmSource: pickContextValue(bodyContext, url, 'utm_source'),
    utmMedium: pickContextValue(bodyContext, url, 'utm_medium'),
    utmCampaign: pickContextValue(bodyContext, url, 'utm_campaign'),
    utmTerm: pickContextValue(bodyContext, url, 'utm_term'),
    utmContent: pickContextValue(bodyContext, url, 'utm_content'),
    country: normalizeCountry(request.headers.get('cf-ipcountry')),
  };
}

export async function recordSalesEvent(env, event, options = {}) {
  const eventName = normalizeEventName(event?.eventName || event?.event_name);
  if (!eventName || !env?.DB) {
    return { recorded: false, reason: !eventName ? 'invalid_event_name' : 'missing_db' };
  }

  const context = options.request
    ? analyticsContextFromRequest(options.request, options.analytics || event.analytics || {})
    : analyticsContextFromRequest(new Request('https://timemd.app/'), options.analytics || event.analytics || {});

  const row = {
    id: crypto.randomUUID(),
    event_name: eventName,
    funnel: normalizeString(event.funnel, 80),
    source: normalizeString(event.source, 160),
    analytics_session_id: normalizeString(event.analyticsSessionId || event.analytics_session_id, 80) || context.analyticsSessionId,
    stripe_session_id: normalizeString(event.stripeSessionId || event.stripe_session_id, 140),
    checkout_status: normalizeString(event.checkoutStatus || event.checkout_status, 80),
    payment_status: normalizeString(event.paymentStatus || event.payment_status, 80),
    order_id: normalizeString(event.orderId || event.order_id, 80),
    license_id: normalizeString(event.licenseId || event.license_id, 80),
    trial_id: normalizeString(event.trialId || event.trial_id, 80),
    amount_total: normalizeAmount(event.amountTotal ?? event.amount_total),
    currency: normalizeString(event.currency, 16),
    app_version: normalizeString(event.appVersion || event.app_version, 80),
    path: normalizeString(event.path, 500) || context.path,
    landing_path: normalizeString(event.landingPath || event.landing_path, 500) || context.landingPath,
    referrer: normalizeString(event.referrer, 500) || context.referrer,
    utm_source: normalizeString(event.utmSource || event.utm_source, 220) || context.utmSource,
    utm_medium: normalizeString(event.utmMedium || event.utm_medium, 220) || context.utmMedium,
    utm_campaign: normalizeString(event.utmCampaign || event.utm_campaign, 220) || context.utmCampaign,
    utm_term: normalizeString(event.utmTerm || event.utm_term, 220) || context.utmTerm,
    utm_content: normalizeString(event.utmContent || event.utm_content, 220) || context.utmContent,
    country: normalizeCountry(event.country) || context.country,
    metadata_json: safeMetadata(event.metadata),
    dedupe_key: normalizeString(event.dedupeKey || event.dedupe_key, 220),
    occurred_at: normalizeString(event.occurredAt || event.occurred_at, 80) || nowIso(),
  };

  try {
    await env.DB
      .prepare(
        `INSERT OR IGNORE INTO sales_events (
          id, event_name, funnel, source, analytics_session_id, stripe_session_id,
          checkout_status, payment_status, order_id, license_id, trial_id,
          amount_total, currency, app_version, path, landing_path, referrer,
          utm_source, utm_medium, utm_campaign, utm_term, utm_content,
          country, metadata_json, dedupe_key, occurred_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
      )
      .bind(
        row.id,
        row.event_name,
        row.funnel,
        row.source,
        row.analytics_session_id,
        row.stripe_session_id,
        row.checkout_status,
        row.payment_status,
        row.order_id,
        row.license_id,
        row.trial_id,
        row.amount_total,
        row.currency,
        row.app_version,
        row.path,
        row.landing_path,
        row.referrer,
        row.utm_source,
        row.utm_medium,
        row.utm_campaign,
        row.utm_term,
        row.utm_content,
        row.country,
        row.metadata_json,
        row.dedupe_key,
        row.occurred_at,
      )
      .run();

    return { recorded: true };
  } catch (error) {
    console.warn('Sales analytics event was not recorded:', error?.message || error);
    return { recorded: false, reason: error?.message || 'unknown' };
  }
}
