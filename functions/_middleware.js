const OLD_HOST = 'timemd.isolated.tech';
const WWW_HOST = 'www.timemd.app';
const NEW_HOST = 'timemd.app';

export async function onRequest(context) {
  const url = new URL(context.request.url);

  if (url.hostname === WWW_HOST || (url.hostname === OLD_HOST && !url.pathname.startsWith('/api/'))) {
    url.protocol = 'https:';
    url.hostname = NEW_HOST;
    url.port = '';
    return Response.redirect(url.toString(), 301);
  }

  return context.next();
}
