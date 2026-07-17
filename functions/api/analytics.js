import { json, jsonError, readJson } from '../../cloudflare/lib/http.js';
import { recordSalesEvent } from '../../cloudflare/lib/analytics.js';

const CLIENT_EVENTS = new Set([
  'checkout_cancel_page_view',
  'checkout_cta_clicked',
  'checkout_session_create_failed',
  'download_cta_clicked',
]);

export async function onRequestPost({ request, env }) {
  const body = await readJson(request);
  const eventName = typeof body.event_name === 'string' ? body.event_name : '';
  if (!eventName) {
    return jsonError('Missing event_name.', 400);
  }
  if (!CLIENT_EVENTS.has(eventName)) {
    return jsonError('Unsupported event_name.', 400);
  }

  await recordSalesEvent(
    env,
    {
      eventName,
      funnel: body.funnel,
      source: body.source,
      metadata: body.metadata,
    },
    { request, analytics: body.analytics },
  );

  return json({ ok: true });
}

export async function onRequestGet() {
  return jsonError('Method not allowed', 405);
}
