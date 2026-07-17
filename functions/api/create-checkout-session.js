import { getRequestOrigin, isLikelyEmail, json, jsonError, readJson } from '../../cloudflare/lib/http.js';
import { recordSalesEvent } from '../../cloudflare/lib/analytics.js';
import { createCheckoutSession } from '../../cloudflare/lib/stripe.js';

export async function onRequestPost({ request, env }) {
  try {
    const body = await readJson(request);
    const origin = getRequestOrigin(request, env);
    const customerEmail = isLikelyEmail(body.email) ? body.email.trim() : undefined;
    const source = typeof body.source === 'string' ? body.source : 'time.md marketing portal';
    const session = await createCheckoutSession(env, {
      origin,
      customerEmail,
      source,
    });

    await recordSalesEvent(
      env,
      {
        eventName: 'checkout_session_created',
        funnel: 'license',
        source,
        stripeSessionId: session.id,
        checkoutStatus: session.status,
        paymentStatus: session.payment_status,
        amountTotal: session.amount_total,
        currency: session.currency,
        dedupeKey: `checkout_session_created:${session.id}`,
      },
      { request, analytics: body.analytics },
    );

    return json({ url: session.url, id: session.id });
  } catch (error) {
    console.error('Cloudflare Stripe Checkout session error:', error);
    return jsonError(error.message || 'Unable to create Stripe Checkout session.', error.status || 500);
  }
}

export async function onRequestGet() {
  return jsonError('Method not allowed', 405);
}
