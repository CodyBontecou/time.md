import type { TargetType } from '../../types';

export type RemoteUsageSource = 'ios' | 'macos' | 'chrome' | 'manual';

export type RemoteDailyUsageTotal = {
  targetId: string;
  targetType: TargetType;
  targetName: string;
  durationMs: number;
  sources?: Partial<Record<RemoteUsageSource, number>>;
  bundleIdentifier?: string;
  domain?: string;
};

export type RemoteDailyUsageResponse = {
  localDate: string;
  generatedAtMs: number;
  totals: RemoteDailyUsageTotal[];
};

export type CreateSyncTokenResponse = {
  userId: string;
  syncToken: string;
};

export type SyncClientConfig = {
  apiUrl: string;
  syncToken?: string;
};

export function hasSyncConfig(apiUrl: string, syncToken: string): boolean {
  return normalizeApiUrl(apiUrl).length > 0 && syncToken.trim().length > 0;
}

export function localDateKey(date: Date): string {
  const year = date.getFullYear();
  const month = String(date.getMonth() + 1).padStart(2, '0');
  const day = String(date.getDate()).padStart(2, '0');
  return `${year}-${month}-${day}`;
}

export async function createSyncToken(apiUrl: string): Promise<CreateSyncTokenResponse> {
  const response = await fetch(`${normalizeApiUrlOrThrow(apiUrl)}/v1/sync-tokens`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
  });

  return readJsonResponse<CreateSyncTokenResponse>(response);
}

export async function fetchRemoteDailyUsage({ apiUrl, syncToken }: SyncClientConfig, date: Date): Promise<RemoteDailyUsageResponse> {
  const response = await fetch(`${normalizeApiUrlOrThrow(apiUrl)}/v1/usage/daily?date=${encodeURIComponent(localDateKey(date))}`, {
    headers: authorizationHeaders(syncToken),
  });

  return readJsonResponse<RemoteDailyUsageResponse>(response);
}

export function remoteMinutes(durationMs: number): number {
  if (!Number.isFinite(durationMs) || durationMs <= 0) {
    return 0;
  }
  return Math.round(durationMs / 60000);
}

function authorizationHeaders(syncToken: string | undefined): Record<string, string> {
  const token = syncToken?.trim();
  if (!token) {
    throw new Error('Missing sync token');
  }

  return {
    Authorization: `Bearer ${token}`,
  };
}

async function readJsonResponse<T>(response: Response): Promise<T> {
  const text = await response.text();
  let parsed = {} as T & { message?: string; error?: string };
  try {
    parsed = text ? JSON.parse(text) as T & { message?: string; error?: string } : parsed;
  } catch {
    if (!response.ok) {
      throw new Error(`Request failed with HTTP ${response.status}`);
    }
    throw new Error('Cloud sync response was not valid JSON.');
  }

  if (!response.ok) {
    throw new Error(parsed.message ?? parsed.error ?? `Request failed with HTTP ${response.status}`);
  }

  return parsed;
}

function normalizeApiUrlOrThrow(apiUrl: string): string {
  const normalized = normalizeApiUrl(apiUrl);
  if (!normalized) {
    throw new Error('Missing Cloudflare Worker URL');
  }
  return normalized;
}

function normalizeApiUrl(apiUrl: string): string {
  return apiUrl.trim().replace(/\/+$/, '');
}
