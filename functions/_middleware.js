const OLD_HOST = 'timemd.isolated.tech';
const WWW_HOST = 'www.timemd.app';
const NEW_HOST = 'timemd.app';

// Google Search Console HTML verification files (site/google<token>.html).
// Keep them deployed: Google re-checks them and drops verification otherwise.
// Pages' asset server 308-redirects `/name.html` to `/name`, but Google needs
// the exact `.html` path to answer 200 without a redirect, so these paths are
// served through their extensionless asset path instead. Listed explicitly
// because unknown paths fall back to index.html with a 200.
const GOOGLE_VERIFICATION_PATHS = new Set(['/googleb606c1ea698ef0a8.html']);

export async function onRequest(context) {
  const url = new URL(context.request.url);

  if (url.hostname === WWW_HOST || (url.hostname === OLD_HOST && !url.pathname.startsWith('/api/'))) {
    url.protocol = 'https:';
    url.hostname = NEW_HOST;
    url.port = '';
    return Response.redirect(url.toString(), 301);
  }

  if (GOOGLE_VERIFICATION_PATHS.has(url.pathname) && context.env?.ASSETS) {
    const assetUrl = new URL(url);
    assetUrl.pathname = url.pathname.slice(0, -'.html'.length);
    const asset = await context.env.ASSETS.fetch(new Request(assetUrl, context.request));
    if (asset.status === 200) {
      return new Response(asset.body, { status: 200, headers: asset.headers });
    }
  }

  const response = await context.next();

  if (url.pathname.startsWith('/api/') && response.status === 200) {
    const contentType = response.headers.get('content-type') || '';
    if (contentType.includes('text/html')) {
      return new Response(JSON.stringify({ error: 'API route not found.' }), {
        status: 404,
        headers: {
          'content-type': 'application/json; charset=utf-8',
          'cache-control': 'no-store',
        },
      });
    }
  }

  return response;
}
