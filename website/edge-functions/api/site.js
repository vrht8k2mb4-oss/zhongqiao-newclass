const SOURCE = 'https://v4.gh-proxy.org/https://raw.githubusercontent.com/adnogpu/newclass/website-data/site.json';
const MAX_BYTES = 256 * 1024;
const MINUTE = 60 * 1000;

function validRelease(release, primary) {
  const { versionName, versionCode, publishedAt, notes, assets } = release;
  return typeof versionName === 'string' && /^[0-9]+(?:\.[0-9]+){1,3}(?:[-+][a-zA-Z0-9.+-]+)?$/.test(versionName) &&
    Number.isSafeInteger(versionCode) && versionCode > 0 &&
    typeof publishedAt === 'string' && Number.isFinite(Date.parse(publishedAt)) &&
    typeof notes === 'string' && notes.trim() && Array.isArray(assets) &&
    assets.some(a => a.name === primary) && new Set(assets.map(a => a.name)).size === assets.length &&
    assets.every(a => (a.name === primary || (primary !== 'newclass.apk' && a.name === 'newclass-extended-unsigned.ipa')) &&
      Number.isSafeInteger(a.size) && a.size > 0 && typeof a.sha256 === 'string' && /^[a-f0-9]{64}$/.test(a.sha256));
}

function validate(body) {
  if (new TextEncoder().encode(body).length > MAX_BYTES) throw new Error('Oversized snapshot');
  const { schema, content, android, ios } = JSON.parse(body);
  const text = value => typeof value === 'string' && value.trim();
  if (schema !== 1 || !validRelease(android, 'newclass.apk') ||
      (ios !== null && !validRelease(ios, 'newclass-unsigned.ipa')) ||
      !text(content.intro) || !text(content.featureTitle) ||
      !Array.isArray(content.features) || !content.features.length || content.features.length > 12 ||
      !content.features.every(f => ['cal', 'week', 'book', 'school', 'tune', 'clock'].includes(f.icon) && text(f.title) && text(f.text)) ||
      !Array.isArray(content.faq) || !content.faq.length || content.faq.length > 24 ||
      !content.faq.every(f => text(f.question) && text(f.answer))) throw new Error('Invalid snapshot');
  return body;
}

function respond(body, status = 200) {
  return new Response(body, { status, headers: {
    'Content-Type': 'application/json; charset=utf-8',
    'X-Content-Type-Options': 'nosniff',
    'Cache-Control': status === 200 ? 'public, max-age=60, stale-if-error=86400' : 'no-store',
  } });
}

export async function onRequest({ request }) {
  if (request.method !== 'GET') return respond('{}', 405);
  // Keep the last validated response for a day, rechecking the source after a minute.
  const key = new Request(new URL('/api/site', request.url).href);
  let cache, fallback;
  try {
    cache = await caches.open('newclass-site-v1');
    const cached = await cache.match(key);
    if (cached) {
      const age = Date.now() - Number(cached.headers.get('X-Saved-At'));
      if (age < 1440 * MINUTE) fallback = validate(await cached.text());
      if (age < MINUTE) return respond(fallback);
    }
  } catch { /* Sites without Cache API access can still fetch live data. */ }

  try {
    const upstream = await fetch(SOURCE, { redirect: 'error' });
    if (upstream.status !== 200 || Number(upstream.headers.get('Content-Length')) > MAX_BYTES) {
      throw new Error('Source unavailable');
    }
    const body = validate(await upstream.text());
    if (cache) {
      try {
        await cache.put(key, new Response(body, { headers: {
          'Cache-Control': 'public, max-age=86400', 'X-Saved-At': String(Date.now()),
        } }));
      } catch { /* A cache write failure must not hide a valid release. */ }
    }
    return respond(body);
  } catch {
    return fallback ? respond(fallback) : respond('{}', 503);
  }
}
