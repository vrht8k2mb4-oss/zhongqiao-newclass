import { createHash, timingSafeEqual } from 'node:crypto';
import { accept, beijingDay, maintain, recentDays, usageStore } from './storage.mjs';
import { dashboard } from './page.mjs';

const MAX_BODY = 512;
const HEADERS = {
  'Cache-Control': 'private, no-store',
  'X-Content-Type-Options': 'nosniff',
  'X-Robots-Tag': 'noindex, nofollow',
  'Referrer-Policy': 'no-referrer',
  'Content-Security-Policy': "default-src 'none'; style-src 'self'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'",
};

function empty(status, extra) {
  return new Response(null, { status, headers: { ...HEADERS, ...extra } });
}

// EdgeOne redirects HTTP to HTTPS before invoking the cloud function. Its
// internal request URL may use http even when the public request used TLS.
// Only trust platform context, never a client-supplied forwarding header.
function secureIngress({ request, server }) {
  return new URL(request.url).protocol === 'https:' || Boolean(server?.requestId);
}

function digest(text) {
  return createHash('sha256').update(text).digest();
}

// Fixed windows per warm instance, bounded by the route-wide request ceiling.
// Use only EdgeOne's clientIp. Never put addresses in Blob or trust forwarded headers.
function createLimiter() {
  const hits = new Map();
  let minute;
  return (key, limit, now) => {
    const window = Math.floor(now / 60_000);
    if (window !== minute) {
      hits.clear();
      minute = window;
    }
    const count = (hits.get(key) ?? 0) + 1;
    hits.set(key, count);
    return count <= limit;
  };
}
const allow = createLimiter();

function allowedSource(route, clientIp, now) {
  if (!allow(route, route === 'report' ? 2000 : 60, now)) return false;
  const source = digest(`${Math.floor(now / 60_000)}/${clientIp || 'unknown'}`).toString('hex');
  return allow(`${route}/${source}`, route === 'report' ? 120 : 12, now);
}

function throttled(now) {
  return empty(429, { 'Retry-After': String(60 - Math.floor(now / 1000) % 60) });
}

async function parseReport(request, now) {
  if (!/^application\/json(?:\s*;\s*charset\s*=\s*(?:utf-8|"utf-8"))?$/i.test(request.headers.get('content-type') ?? '') ||
      !/^(identity)?$/i.test(request.headers.get('content-encoding') ?? '')) return empty(415);
  const length = request.headers.get('content-length');
  if (length !== null && !/^\d+$/.test(length)) return empty(400);
  if (Number(length) > MAX_BODY) return empty(413);
  if (!request.body) return empty(400);

  const bytes = new Uint8Array(MAX_BODY);
  const reader = request.body.getReader();
  let used = 0;
  try {
    while (true) {
      const { value, done } = await reader.read();
      if (done) break;
      if (used + value.byteLength > MAX_BODY) {
        await reader.cancel();
        return empty(413);
      }
      bytes.set(value, used);
      used += value.byteLength;
    }
  } finally {
    reader.releaseLock();
  }
  const raw = new TextDecoder('utf-8', { fatal: true }).decode(bytes.subarray(0, used));
  const data = JSON.parse(raw);
  // Count separators outside strings before accepting JSON.parse's last-key-wins
  // result. The only permitted numeric token is an unsigned integer.
  const structure = raw.replace(/"(?:[^"\\]|\\.)*"/g, '""');
  if (structure.split(':').length !== 4 || !/:\s*\d{1,5}\s*[,}]/.test(structure) ||
      !data || Array.isArray(data) || Object.keys(data).sort().join(',') !== 'day,id,seconds' ||
      typeof data.id !== 'string' || !/^[0-9a-f]{32}$/.test(data.id) ||
      !Number.isInteger(data.seconds) || data.seconds < 0 || data.seconds > 86400 ||
      ![0, 1, 2].some(i => data.day === beijingDay(now, i))) return empty(400);
  return data;
}

export async function report(context, getStore, now = Date.now()) {
  const { request, clientIp } = context;
  if (!secureIngress(context)) return empty(403);
  if (request.method !== 'POST') return empty(405, { Allow: 'POST' });
  if (!allowedSource('report', clientIp, now)) return throttled(now);
  let data;
  try {
    data = await parseReport(request, now);
  } catch {
    return empty(400);
  }
  if (data instanceof Response) return data;
  if (!allow(`id/${data.day}/${data.id}`, 15, now)) return throttled(now);
  try {
    const store = usageStore(getStore);
    await accept(store, data);
    await maintain(store, now);
    return empty(204);
  } catch {
    return empty(503, { 'Retry-After': '60' });
  }
}

function authorized(context) {
  const key = context.env?.USAGE_ADMIN_KEY;
  if (typeof key !== 'string' || !/^[!-~]{32,128}$/.test(key)) return false;
  const auth = context.request.headers.get('authorization') ?? '';
  if (auth.length > 256 || !/^Basic [A-Za-z0-9+/]+={0,2}$/i.test(auth)) return false;
  const expected = Buffer.from(`admin:${key}`, 'utf8').toString('base64');
  return timingSafeEqual(digest(auth.slice(6)), digest(expected));
}

export async function admin(context, getStore, now = Date.now()) {
  // Never challenge for Basic credentials over a plaintext connection.
  if (!secureIngress(context)) return empty(403);
  if (context.request.method !== 'GET') return empty(405, { Allow: 'GET' });
  if (!allowedSource('admin', context.clientIp, now)) return throttled(now);
  if (!authorized(context)) {
    return empty(401, { 'WWW-Authenticate': 'Basic realm="Usage", charset="UTF-8"' });
  }
  try {
    const store = usageStore(getStore);
    const cleanup = await maintain(store, now, true);
    const days = await recentDays(store, now);
    return new Response(dashboard(days, cleanup), {
      headers: { ...HEADERS, 'Content-Type': 'text/html; charset=utf-8', Vary: 'Authorization' },
    });
  } catch {
    return empty(503, { 'Retry-After': '60' });
  }
}
