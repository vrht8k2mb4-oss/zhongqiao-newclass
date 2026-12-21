import { createHash } from 'node:crypto';

const DAY = 86_400_000;
const PRIVATE = { cacheControl: 'private, no-store' };

export function beijingDay(now, daysAgo = 0) {
  return new Date(now + 8 * 3_600_000 - daysAgo * DAY).toISOString().slice(0, 10);
}

export function usageStore(getStore) {
  return getStore({ name: 'newclass-usage-v1', consistency: 'strong' });
}

function detailPrefix(day) {
  return `detail/${day}/`;
}

function parseDetail(key, prefix) {
  const match = /^([0-9a-f]{32})-(\d{5})$/.exec(key.slice(prefix.length));
  if (!key.startsWith(prefix) || !match || Number(match[2]) > 86400) {
    throw new Error('Invalid usage object');
  }
  return { hash: match[1], seconds: Number(match[2]) };
}

export async function accept(store, { day, id, seconds }) {
  // The day also scopes a mistakenly reused ID. Never persist the supplied ID.
  const hash = createHash('sha256').update(`${day}/${id}`).digest('hex').slice(0, 32);
  const prefix = detailPrefix(day);
  const stem = `${prefix}${hash}-`;
  const { blobs } = await store.list({ prefix: stem, limit: 3 });
  const previous = blobs.map(({ key }) => ({ key, ...parseDetail(key, prefix) }));
  if (previous.some(item => item.seconds >= seconds)) return;

  // No read-modify-write. Concurrent updates have independent immutable keys.
  // Even a partial listing is safe: only remove strictly dominated observations.
  await store.set(stem + String(seconds).padStart(5, '0'), '1', PRIVATE);
  await Promise.allSettled(previous.map(({ key }) => store.delete(key)));
}

async function aggregate(store, day) {
  const prefix = detailPrefix(day);
  const maxima = new Map();
  let cursor;
  do {
    const page = await store.list({ prefix, paginate: false, cursor });
    for (const { key } of page.blobs) {
      const { hash, seconds } = parseDetail(key, prefix);
      maxima.set(hash, Math.max(seconds, maxima.get(hash) ?? 0));
    }
    if (cursor && cursor === page.cursor) throw new Error('Stalled listing');
    cursor = page.cursor;
  } while (cursor);

  let seconds = 0;
  for (const value of maxima.values()) seconds += value;
  return { day, active: maxima.size, seconds };
}

function summaryKey(day) {
  return `daily/${day}.json`;
}

async function summary(store, day) {
  const row = await store.get(summaryKey(day), { type: 'json' });
  if (row === null) return null;
  if (row.day !== day || !Number.isSafeInteger(row.active) || row.active < 1 ||
      !Number.isSafeInteger(row.seconds) || row.seconds < 0 || row.seconds > row.active * 86400) {
    throw new Error('Invalid usage summary');
  }
  return { day, active: row.active, seconds: row.seconds };
}

// Bound concurrency both for dashboard reads and for resumable deletion.
async function mapLimited(items, fn) {
  const result = [];
  let next = 0;
  async function worker() {
    while (next < items.length) {
      const index = next++;
      result[index] = await fn(items[index]);
    }
  }
  await Promise.all(Array.from({ length: Math.min(items.length, 5) }, worker));
  return result;
}

export async function recentDays(store, now) {
  const days = Array.from({ length: 30 }, (_, i) => beijingDay(now, i));
  // Discover details before summaries: a day cannot disappear from both during
  // handover. Only look up existing summaries, even on a newly created store.
  const { directories } = await store.list({ prefix: 'detail/', directories: true });
  const months = new Set(days.map(day => day.slice(0, 7)));
  const saved = new Set();
  for (const month of months) {
    const { blobs } = await store.list({ prefix: `daily/${month}-` });
    for (const { key } of blobs) saved.add(key);
  }
  return mapLimited(days, async day => {
    if (saved.has(summaryKey(day))) {
      const row = await summary(store, day);
      if (!row) throw new Error('Missing usage summary');
      return row;
    }
    if (!directories.includes(detailPrefix(day))) return { day, active: 0, seconds: 0 };
    const live = await aggregate(store, day);
    if (day >= days[2]) return live;
    // Another invocation could have archived and deleted during the scan.
    return (await summary(store, day)) ?? live;
  });
}

export async function cleanBatch(store, now, limit) {
  // Cloud functions have a 120 s lifetime. Allow 5 min for pre-midnight writes.
  const cutoff = beijingDay(now - 5 * 60_000, 2);
  const { directories } = await store.list({ prefix: 'detail/', directories: true });
  const expired = directories.map(dir => /^detail\/(\d{4}-\d{2}-\d{2})\/$/.exec(dir)?.[1])
    .filter(day => day && day < cutoff).sort();
  if (!expired.length) return false;
  const day = expired[0];
  if (!(await summary(store, day))) {
    const row = await aggregate(store, day);
    // A concurrent cleaner can only remove objects AFTER publishing its summary.
    // Recheck after pagination, then conditionally publish a complete snapshot.
    if (!row.active) return true;
    if (!(await summary(store, day))) {
      try {
        await store.setJSON(summaryKey(day), row, { ...PRIVATE, onlyIfNew: true });
      } catch (error) {
        if (error.code !== 'PRECONDITION_FAILED') throw error;
      }
      const saved = await summary(store, day);
      if (!saved || saved.active !== row.active || saved.seconds !== row.seconds) {
        throw new Error('Unconfirmed usage summary');
      }
    }
  }
  const { blobs } = await store.list({ prefix: detailPrefix(day), limit });
  await mapLimited(blobs, ({ key }) => store.delete(key));
  return expired.length > 1 || blobs.length === limit;
}

// No background work after returning a Response. This per-instance throttle is
// only a cost optimization. Correctness does not depend on a singleton worker.
let nextSweep = 0;
export async function maintain(store, now, admin = false) {
  // A clock adjustment must not suppress sweeps beyond the maximum interval.
  if (!admin && now < nextSweep && nextSweep - now <= 900_000) return;
  nextSweep = now + 120_000;
  try {
    const more = await cleanBatch(store, now, admin ? 100 : 15);
    nextSweep = now + (more ? 5_000 : 900_000);
    return more ? 'pending' : 'ok';
  } catch {
    return 'failed';
  }
}
