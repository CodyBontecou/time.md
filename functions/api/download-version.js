import { jsonError, readEnv } from '../../cloudflare/lib/http.js';

function versionFromRequest(url) {
  const version = (url.searchParams.get('version') || '').trim().replace(/^v/, '');
  if (!/^\d+\.\d+\.\d+(?:[-+][0-9A-Za-z.-]+)?$/.test(version)) {
    return '';
  }
  return version;
}

function buildUrlFromTemplate(template, version) {
  return template
    .replaceAll('{version}', version)
    .replaceAll('{tag}', `v${version}`);
}

async function handleDownload({ request, env }) {
  const url = new URL(request.url);
  const version = versionFromRequest(url);
  if (!version) {
    return jsonError('Missing or invalid version. Use ?version=1.2.3.', 400);
  }

  try {
    const configuredTemplate = readEnv(env, 'TIME_MD_DOWNLOAD_URL_TEMPLATE');
    if (configuredTemplate) {
      return Response.redirect(buildUrlFromTemplate(configuredTemplate, version), 302);
    }

    const objectKeyTemplate = readEnv(env, 'TIME_MD_RELEASE_OBJECT_KEY_TEMPLATE', 'time.md-v{version}-macOS.zip');
    const objectKey = buildUrlFromTemplate(objectKeyTemplate, version);
    if (env.RELEASE_BUCKET && objectKey) {
      const object = await env.RELEASE_BUCKET.get(objectKey);
      if (object) {
        const headers = new Headers();
        object.writeHttpMetadata(headers);
        headers.set('etag', object.httpEtag);
        headers.set('content-type', headers.get('content-type') || 'application/zip');
        headers.set('content-disposition', `attachment; filename="${objectKey.split('/').pop()}"`);
        return new Response(object.body, { headers });
      }
    }

    const fallbackUrl = `https://github.com/codybontecou/time.md/releases/download/v${version}/time.md-v${version}-macOS.zip`;
    return Response.redirect(fallbackUrl, 302);
  } catch (error) {
    console.error('Versioned download error:', error);
    return jsonError(error.message || 'Unable to prepare versioned download.', error.status || 500);
  }
}

export async function onRequest(context) {
  if (context.request.method === 'GET' || context.request.method === 'HEAD') {
    return handleDownload(context);
  }

  return jsonError('Method not allowed', 405);
}
