import { jsonError, readEnv } from '../../cloudflare/lib/http.js';
import { recordSalesEvent } from '../../cloudflare/lib/analytics.js';
import { isPaidLicenseCheckoutSession, retrieveCheckoutSession } from '../../cloudflare/lib/stripe.js';

async function handleDownload({ request, env }) {
  const url = new URL(request.url);
  const sessionId = (url.searchParams.get('session_id') || '').trim();
  if (!sessionId || !sessionId.startsWith('cs_')) {
    return jsonError('Missing or invalid Checkout Session ID.', 400);
  }

  try {
    const session = await retrieveCheckoutSession(env, sessionId);
    if (!isPaidLicenseCheckoutSession(session)) {
      return jsonError('Checkout session is not a completed desktop-license payment.', 402);
    }

    if (request.method === 'GET') {
      await recordSalesEvent(
        env,
        {
          eventName: 'download_requested',
          funnel: 'paid_download',
          source: 'paid download endpoint',
          stripeSessionId: sessionId,
          paymentStatus: session.payment_status,
          checkoutStatus: session.status,
          amountTotal: session.amount_total,
          currency: session.currency,
        },
        { request },
      );
    }

    const configuredDownloadUrl = readEnv(env, 'TIME_MD_DOWNLOAD_URL');
    if (configuredDownloadUrl) {
      return Response.redirect(configuredDownloadUrl, 302);
    }

    const objectKey = readEnv(env, 'TIME_MD_RELEASE_OBJECT_KEY', 'time.md-latest-macOS.zip');
    if (env.RELEASE_BUCKET && objectKey) {
      const object = await env.RELEASE_BUCKET.get(objectKey);
      if (!object) return jsonError('Release object was not found in R2.', 404);

      const headers = new Headers();
      object.writeHttpMetadata(headers);
      headers.set('etag', object.httpEtag);
      headers.set('content-type', headers.get('content-type') || 'application/zip');
      headers.set('content-disposition', `attachment; filename="${objectKey.split('/').pop()}"`);
      return new Response(object.body, { headers });
    }

    return Response.redirect('https://github.com/codybontecou/time.md/releases/latest', 302);
  } catch (error) {
    console.error('Paid download error:', error);
    return jsonError(error.message || 'Unable to prepare download.', error.status || 500);
  }
}

export async function onRequest(context) {
  if (context.request.method === 'GET' || context.request.method === 'HEAD') {
    return handleDownload(context);
  }

  return jsonError('Method not allowed', 405);
}
