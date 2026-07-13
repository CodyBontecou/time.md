type D1Result<T = unknown> = { results?: T[] };
type D1PreparedStatement = {
  bind(...values: unknown[]): D1PreparedStatement;
  run(): Promise<unknown>;
  first<T = unknown>(): Promise<T | null>;
  all<T = unknown>(): Promise<D1Result<T>>;
};
type D1Database = {
  prepare(query: string): D1PreparedStatement;
  batch(statements: D1PreparedStatement[]): Promise<unknown[]>;
};

export interface Env {
  DB: D1Database;
}

type UsageSource = 'ios' | 'macos' | 'chrome' | 'manual';
type TargetType = 'app' | 'website';

type PushUsageEntry = {
  targetId: string;
  targetType: TargetType;
  targetName?: string;
  durationMs?: number;
  minutes?: number;
  bundleIdentifier?: string;
  domain?: string;
};

type PushDailyUsageRequest = {
  deviceId: string;
  source: UsageSource;
  localDate: string;
  timezone?: string;
  entries?: PushUsageEntry[];
  totals?: PushUsageEntry[];
};

type Account = {
  user_id: string;
};

const CORS_HEADERS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'GET,POST,OPTIONS',
  'Access-Control-Allow-Headers': 'Authorization,Content-Type,X-ScrollCost-Sync-Token',
  'Access-Control-Max-Age': '86400',
};

const jsonHeaders = {
  ...CORS_HEADERS,
  'Content-Type': 'application/json; charset=utf-8',
};

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    if (request.method === 'OPTIONS') {
      return new Response(null, { status: 204, headers: CORS_HEADERS });
    }

    const url = new URL(request.url);

    try {
      if (request.method === 'GET' && url.pathname === '/health') {
        return json({ ok: true, service: 'scrollcost-api' });
      }

      if (request.method === 'POST' && url.pathname === '/v1/sync-tokens') {
        return createSyncToken(env);
      }

      if (request.method === 'POST' && url.pathname === '/v1/usage/daily') {
        const account = await requireAccount(request, env);
        return pushDailyUsage(request, env, account);
      }

      if (request.method === 'GET' && url.pathname === '/v1/usage/daily') {
        const account = await requireAccount(request, env);
        return getDailyUsage(url, env, account);
      }

      return json({ error: 'not_found' }, { status: 404 });
    } catch (error) {
      if (error instanceof HttpError) {
        return json({ error: error.code, message: error.message }, { status: error.status });
      }

      console.error(error);
      return json({ error: 'internal_error' }, { status: 500 });
    }
  },
};

async function createSyncToken(env: Env): Promise<Response> {
  const syncToken = randomToken();
  const tokenHash = await sha256(syncToken);
  const userId = crypto.randomUUID();
  const now = Date.now();

  await env.DB.prepare(
    'INSERT INTO accounts (user_id, token_hash, created_at_ms) VALUES (?, ?, ?)',
  ).bind(userId, tokenHash, now).run();

  return json({ userId, syncToken });
}

async function pushDailyUsage(request: Request, env: Env, account: Account): Promise<Response> {
  const body = await readJson<PushDailyUsageRequest>(request);
  const deviceId = cleanIdentifier(body.deviceId, 'deviceId');
  const source = cleanSource(body.source);
  const localDate = cleanDate(body.localDate);
  const entries = body.entries ?? body.totals ?? [];

  if (!Array.isArray(entries)) {
    throw new HttpError(400, 'invalid_entries', 'entries must be an array');
  }

  const now = Date.now();
  const statements = entries
    .map((entry) => normalizeEntry(entry))
    .filter((entry) => entry.durationMs >= 0)
    .map((entry) =>
      env.DB.prepare(
        `INSERT INTO daily_usage (
          user_id, device_id, source, target_id, target_type, target_name,
          bundle_identifier, domain, local_date, duration_ms, updated_at_ms
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(user_id, device_id, source, target_id, local_date)
        DO UPDATE SET
          target_type = excluded.target_type,
          target_name = excluded.target_name,
          bundle_identifier = excluded.bundle_identifier,
          domain = excluded.domain,
          duration_ms = excluded.duration_ms,
          updated_at_ms = excluded.updated_at_ms`,
      ).bind(
        account.user_id,
        deviceId,
        source,
        entry.targetId,
        entry.targetType,
        entry.targetName ?? null,
        entry.bundleIdentifier ?? null,
        entry.domain ?? null,
        localDate,
        entry.durationMs,
        now,
      ),
    );

  if (statements.length > 0) {
    await env.DB.batch(statements);
  }

  return json({ ok: true, stored: statements.length, localDate });
}

async function getDailyUsage(url: URL, env: Env, account: Account): Promise<Response> {
  const localDate = cleanDate(url.searchParams.get('date') ?? localDateKey(new Date()));
  const result = await env.DB.prepare(
    `SELECT
      target_id AS targetId,
      target_type AS targetType,
      COALESCE(MAX(target_name), target_id) AS targetName,
      COALESCE(MAX(bundle_identifier), '') AS bundleIdentifier,
      COALESCE(MAX(domain), '') AS domain,
      source,
      SUM(duration_ms) AS durationMs,
      MAX(updated_at_ms) AS updatedAtMs
    FROM daily_usage
    WHERE user_id = ? AND local_date = ?
    GROUP BY target_id, target_type, source
    ORDER BY durationMs DESC`,
  ).bind(account.user_id, localDate).all<{
    targetId: string;
    targetType: TargetType;
    targetName: string;
    bundleIdentifier: string;
    domain: string;
    source: UsageSource;
    durationMs: number;
    updatedAtMs: number;
  }>();

  const entries = result.results ?? [];
  const totalsByTarget = new Map<string, {
    targetId: string;
    targetType: TargetType;
    targetName: string;
    durationMs: number;
    sources: Record<string, number>;
    bundleIdentifier?: string;
    domain?: string;
  }>();

  for (const entry of entries) {
    const current = totalsByTarget.get(entry.targetId) ?? {
      targetId: entry.targetId,
      targetType: entry.targetType,
      targetName: entry.targetName,
      durationMs: 0,
      sources: {},
      bundleIdentifier: entry.bundleIdentifier || undefined,
      domain: entry.domain || undefined,
    };
    current.durationMs += Number(entry.durationMs) || 0;
    current.sources[entry.source] = (current.sources[entry.source] ?? 0) + (Number(entry.durationMs) || 0);
    if (!current.bundleIdentifier && entry.bundleIdentifier) {
      current.bundleIdentifier = entry.bundleIdentifier;
    }
    if (!current.domain && entry.domain) {
      current.domain = entry.domain;
    }
    totalsByTarget.set(entry.targetId, current);
  }

  return json({
    localDate,
    generatedAtMs: Date.now(),
    entries,
    totals: [...totalsByTarget.values()].sort((a, b) => b.durationMs - a.durationMs),
  });
}

async function requireAccount(request: Request, env: Env): Promise<Account> {
  const token = syncTokenFromRequest(request);
  if (!token) {
    throw new HttpError(401, 'missing_token', 'Send Authorization: Bearer <sync token>.');
  }

  const tokenHash = await sha256(token);
  const account = await env.DB.prepare(
    'SELECT user_id FROM accounts WHERE token_hash = ?',
  ).bind(tokenHash).first<Account>();

  if (!account) {
    throw new HttpError(401, 'invalid_token', 'The sync token was not recognized.');
  }

  return account;
}

function normalizeEntry(entry: PushUsageEntry): Required<Pick<PushUsageEntry, 'targetId' | 'targetType' | 'durationMs'>> & Omit<PushUsageEntry, 'durationMs' | 'minutes'> {
  if (!entry || typeof entry !== 'object') {
    throw new HttpError(400, 'invalid_entry', 'Each entry must be an object.');
  }

  const targetId = cleanIdentifier(entry.targetId, 'targetId');
  const targetType = entry.targetType === 'website' ? 'website' : entry.targetType === 'app' ? 'app' : null;
  if (!targetType) {
    throw new HttpError(400, 'invalid_target_type', 'targetType must be app or website.');
  }

  const rawDuration = entry.durationMs ?? (typeof entry.minutes === 'number' ? entry.minutes * 60_000 : undefined);
  if (typeof rawDuration !== 'number' || !Number.isFinite(rawDuration)) {
    throw new HttpError(400, 'invalid_duration', 'Each entry needs durationMs or minutes.');
  }

  return {
    targetId,
    targetType,
    targetName: optionalString(entry.targetName, 120),
    durationMs: Math.max(0, Math.round(rawDuration)),
    bundleIdentifier: optionalString(entry.bundleIdentifier, 240),
    domain: optionalString(entry.domain, 240)?.toLowerCase(),
  };
}

function syncTokenFromRequest(request: Request): string | null {
  const authorization = request.headers.get('Authorization');
  if (authorization?.toLowerCase().startsWith('bearer ')) {
    return authorization.slice(7).trim();
  }

  return request.headers.get('X-ScrollCost-Sync-Token')?.trim() || null;
}

async function readJson<T>(request: Request): Promise<T> {
  try {
    return (await request.json()) as T;
  } catch {
    throw new HttpError(400, 'invalid_json', 'Request body must be valid JSON.');
  }
}

function cleanSource(source: unknown): UsageSource {
  if (source === 'ios' || source === 'macos' || source === 'chrome' || source === 'manual') {
    return source;
  }
  throw new HttpError(400, 'invalid_source', 'source must be ios, macos, chrome, or manual.');
}

function cleanDate(value: string): string {
  if (/^\d{4}-\d{2}-\d{2}$/.test(value)) {
    return value;
  }
  throw new HttpError(400, 'invalid_date', 'date must use YYYY-MM-DD.');
}

function cleanIdentifier(value: unknown, name: string): string {
  if (typeof value !== 'string') {
    throw new HttpError(400, `invalid_${name}`, `${name} must be a string.`);
  }
  const cleaned = value.trim();
  if (!/^[A-Za-z0-9._:-]{1,160}$/.test(cleaned)) {
    throw new HttpError(400, `invalid_${name}`, `${name} contains unsupported characters.`);
  }
  return cleaned;
}

function optionalString(value: unknown, maxLength: number): string | undefined {
  if (typeof value !== 'string') {
    return undefined;
  }
  const trimmed = value.trim();
  return trimmed ? trimmed.slice(0, maxLength) : undefined;
}

function localDateKey(date: Date): string {
  const year = date.getFullYear();
  const month = String(date.getMonth() + 1).padStart(2, '0');
  const day = String(date.getDate()).padStart(2, '0');
  return `${year}-${month}-${day}`;
}

async function sha256(value: string): Promise<string> {
  const bytes = new TextEncoder().encode(value);
  const digest = await crypto.subtle.digest('SHA-256', bytes);
  return [...new Uint8Array(digest)].map((byte) => byte.toString(16).padStart(2, '0')).join('');
}

function randomToken(): string {
  const bytes = new Uint8Array(32);
  crypto.getRandomValues(bytes);
  return base64Url(bytes);
}

function base64Url(bytes: Uint8Array): string {
  let binary = '';
  for (const byte of bytes) {
    binary += String.fromCharCode(byte);
  }
  return btoa(binary).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/g, '');
}

function json(value: unknown, init: ResponseInit = {}): Response {
  return new Response(JSON.stringify(value), {
    ...init,
    headers: {
      ...jsonHeaders,
      ...(init.headers ?? {}),
    },
  });
}

class HttpError extends Error {
  constructor(public readonly status: number, public readonly code: string, message: string) {
    super(message);
  }
}
