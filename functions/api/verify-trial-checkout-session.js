import { getRequestOrigin, json, jsonError } from '../../cloudflare/lib/http.js';
import { recordSalesEvent } from '../../cloudflare/lib/analytics.js';
import { getOrCreateTrialFromCheckoutSession, trialResponse } from '../../cloudflare/lib/trials.js';

export async function onRequestGet({ request, env }) {
  const url = new URL(request.url);
  const sessionId = (url.searchParams.get('session_id') || '').trim();
  if (!sessionId || !sessionId.startsWith('cs_')) {
    return jsonError('Missing or invalid Checkout Session ID.', 400);
  }

  try {
    const origin = getRequestOrigin(request, env);
    const { row, created } = await getOrCreateTrialFromCheckoutSession(env, sessionId);

    await recordSalesEvent(
      env,
      {
        eventName: 'trial_checkout_verified',
        funnel: 'trial',
        source: 'trial success page',
        stripeSessionId: sessionId,
        trialId: row.id,
        amountTotal: row.amount_total,
        currency: row.currency,
        checkoutStatus: 'complete',
        metadata: { created },
        dedupeKey: `trial_checkout_verified:${sessionId}`,
      },
      { request },
    );

    return json(trialResponse(row, origin), created ? 201 : 200);
  } catch (error) {
    console.error('Trial Checkout verification error:', error);
    return jsonError(error.message || 'Unable to verify trial Checkout session.', error.status || 500);
  }
}

export async function onRequestPost() {
  return jsonError('Method not allowed', 405);
}
