import AsyncStorage from '@react-native-async-storage/async-storage';

const CACHE_KEY = 'timemd.mobile.ios-app-names.v1';
const CACHE_MAX_AGE_MS = 30 * 24 * 60 * 60 * 1_000;
const LOOKUP_BATCH_SIZE = 20;
const LOOKUP_TIMEOUT_MS = 5_000;

type CachedAppName = {
  name?: string;
  resolvedAtMs: number;
};

type AppNameCache = Record<string, CachedAppName>;

type AppStoreLookupResult = {
  bundleId?: unknown;
  trackName?: unknown;
};

type AppStoreLookupResponse = {
  results?: unknown;
};

const knownAppNames: Record<string, string> = {
  'com.apple.AppStore': 'App Store',
  'com.apple.calculator': 'Calculator',
  'com.apple.camera': 'Camera',
  'com.apple.compass': 'Compass',
  'com.apple.DocumentsApp': 'Files',
  'com.apple.facetime': 'FaceTime',
  'com.apple.findmy': 'Find My',
  'com.apple.Fitness': 'Fitness',
  'com.apple.freeform': 'Freeform',
  'com.apple.Health': 'Health',
  'com.apple.Home': 'Home',
  'com.apple.iBooks': 'Books',
  'com.apple.journal': 'Journal',
  'com.apple.Maps': 'Maps',
  'com.apple.measure': 'Measure',
  'com.apple.MobileAddressBook': 'Contacts',
  'com.apple.mobilecal': 'Calendar',
  'com.apple.mail': 'Mail',
  'com.apple.mobilemail': 'Mail',
  'com.apple.mobilenotes': 'Notes',
  'com.apple.mobilephone': 'Phone',
  'com.apple.MobileSMS': 'Messages',
  'com.apple.mobilesafari': 'Safari',
  'com.apple.Safari': 'Safari',
  'com.apple.MobileStore': 'iTunes Store',
  'com.apple.mobiletimer': 'Clock',
  'com.apple.Music': 'Music',
  'com.apple.news': 'News',
  'com.apple.Passwords': 'Passwords',
  'com.apple.Photos': 'Photos',
  'com.apple.podcasts': 'Podcasts',
  'com.apple.Preferences': 'Settings',
  'com.apple.reminders': 'Reminders',
  'com.apple.shortcuts': 'Shortcuts',
  'com.apple.stocks': 'Stocks',
  'com.apple.tips': 'Tips',
  'com.apple.Translate': 'Translate',
  'com.apple.TV': 'TV',
  'com.apple.VoiceMemos': 'Voice Memos',
  'com.apple.weather': 'Weather',
  'com.apple.finder': 'Finder',
  'com.bontecou.time.md': 'time.md',
  'com.bontecou.time.md.mobile': 'time.md',
  'com.codybontecou.PocketPadMac': 'PocketPad',
  'com.google.Chrome': 'Google Chrome',
  'com.googlecode.iterm2': 'iTerm2',
  'com.hnc.Discord': 'Discord',
  'com.mitchellh.ghostty': 'Ghostty',
  'com.tinyspeck.slackmacgap': 'Slack',
  'com.valvesoftware.steam': 'Steam',
  'company.thebrowser.Browser': 'Arc',
  'pl.maketheweb.cleanshotx': 'CleanShot X',
  'tech.isolated.scrollcost': 'time.md',
};

const knownAppNamePrefixes: Array<[string, string]> = [
  ['com.codybontecou.pocketpad', 'PocketPad'],
];

let cachePromise: Promise<AppNameCache> | undefined;

function normalizedBundleIdentifier(bundleIdentifier: string): string {
  return bundleIdentifier.trim().toLowerCase();
}

const normalizedKnownAppNames = new Map(Object.entries(knownAppNames).map(
  ([bundleIdentifier, name]) => [normalizedBundleIdentifier(bundleIdentifier), name],
));

const genericBundleSegments = new Set([
  'app',
  'application',
  'debug',
  'ios',
  'ipad',
  'iphone',
  'mobile',
  'prod',
  'production',
  'release',
]);

function validName(value: unknown): string | undefined {
  if (typeof value !== 'string') {
    return undefined;
  }
  const name = value.trim();
  return name.length > 0 && name.length <= 200 ? name : undefined;
}

function sanitizeCache(value: unknown): AppNameCache {
  if (!value || typeof value !== 'object' || Array.isArray(value)) {
    return {};
  }

  return Object.fromEntries(Object.entries(value).flatMap(([bundleIdentifier, rawEntry]) => {
    if (!rawEntry || typeof rawEntry !== 'object' || Array.isArray(rawEntry)) {
      return [];
    }
    const entry = rawEntry as Partial<CachedAppName>;
    const name = validName(entry.name);
    const resolvedAtMs = Number(entry.resolvedAtMs);
    if (!Number.isFinite(resolvedAtMs) || resolvedAtMs < 0) {
      return [];
    }
    return [[normalizedBundleIdentifier(bundleIdentifier), { name, resolvedAtMs }]];
  }));
}

async function loadCache(): Promise<AppNameCache> {
  if (!cachePromise) {
    cachePromise = AsyncStorage.getItem(CACHE_KEY)
      .then((stored) => sanitizeCache(stored ? JSON.parse(stored) : {}))
      .catch(() => ({}));
  }
  return cachePromise;
}

function chunks<T>(values: T[], size: number): T[][] {
  return Array.from({ length: Math.ceil(values.length / size) }, (_, index) =>
    values.slice(index * size, (index + 1) * size));
}

export function appStoreNamesFromLookupResponse(value: unknown): Map<string, string> {
  const response = value as AppStoreLookupResponse;
  if (!Array.isArray(response?.results)) {
    return new Map();
  }

  return new Map((response.results as AppStoreLookupResult[]).flatMap((result) => {
    const bundleIdentifier = validName(result.bundleId);
    const name = validName(result.trackName);
    return bundleIdentifier && name
      ? [[normalizedBundleIdentifier(bundleIdentifier), name] as const]
      : [];
  }));
}

async function fetchAppStoreNames(bundleIdentifiers: string[]): Promise<{ names: Map<string, string>; succeeded: boolean }> {
  const controller = new AbortController();
  const timeout = setTimeout(() => controller.abort(), LOOKUP_TIMEOUT_MS);
  try {
    const query = bundleIdentifiers.map(encodeURIComponent).join(',');
    const response = await fetch(`https://itunes.apple.com/lookup?bundleId=${query}`, {
      signal: controller.signal,
    });
    if (!response.ok) {
      return { names: new Map(), succeeded: false };
    }
    return { names: appStoreNamesFromLookupResponse(await response.json()), succeeded: true };
  } catch {
    return { names: new Map(), succeeded: false };
  } finally {
    clearTimeout(timeout);
  }
}

/**
 * Resolves public App Store names for iOS bundle identifiers. DeviceActivity's
 * localizedDisplayName is frequently unavailable outside shield extensions, so
 * this uses Apple's public lookup endpoint and keeps a 30-day on-device cache.
 */
export async function resolveIOSAppNames(bundleIdentifiers: string[]): Promise<Map<string, string>> {
  const normalizedIdentifiers = [...new Set(bundleIdentifiers
    .map(normalizedBundleIdentifier)
    .filter((identifier) => identifier.includes('.')))];
  const cache = await loadCache();
  const now = Date.now();
  const names = new Map<string, string>();
  const unresolved: string[] = [];

  for (const identifier of normalizedIdentifiers) {
    const knownName = normalizedKnownAppNames.get(identifier)
      ?? knownAppNamePrefixes.find(([prefix]) => identifier.startsWith(prefix))?.[1];
    if (knownName) {
      names.set(identifier, knownName);
      continue;
    }

    const cached = cache[identifier];
    if (cached?.name) {
      names.set(identifier, cached.name);
    }
    if (!cached || now - cached.resolvedAtMs > CACHE_MAX_AGE_MS) {
      unresolved.push(identifier);
    }
  }

  let cacheChanged = false;
  const lookupBatches = chunks(unresolved, LOOKUP_BATCH_SIZE);
  const responses = await Promise.all(lookupBatches.map(fetchAppStoreNames));
  responses.forEach((response, index) => {
    if (!response.succeeded) {
      return;
    }
    for (const identifier of lookupBatches[index]) {
      cache[identifier] = { name: cache[identifier]?.name, resolvedAtMs: now };
      cacheChanged = true;
    }
    for (const [identifier, name] of response.names) {
      if (!normalizedIdentifiers.includes(identifier)) {
        continue;
      }
      names.set(identifier, name);
      cache[identifier] = { name, resolvedAtMs: now };
    }
  });

  if (cacheChanged) {
    cachePromise = Promise.resolve(cache);
    await AsyncStorage.setItem(CACHE_KEY, JSON.stringify(cache)).catch(() => undefined);
  }

  for (const identifier of normalizedIdentifiers) {
    if (!names.has(identifier)) {
      names.set(identifier, friendlyAppNameFromBundleIdentifier(identifier));
    }
  }

  return names;
}

export function friendlyAppNameFromBundleIdentifier(bundleIdentifier: string): string {
  const normalizedIdentifier = normalizedBundleIdentifier(bundleIdentifier);
  const knownName = normalizedKnownAppNames.get(normalizedIdentifier)
    ?? knownAppNamePrefixes.find(([prefix]) => normalizedIdentifier.startsWith(prefix))?.[1];
  if (knownName) {
    return knownName;
  }

  const segments = bundleIdentifier.trim().split('.').filter(Boolean);
  const candidate = [...segments].reverse().find(
    (segment) => !genericBundleSegments.has(segment.toLowerCase()),
  ) ?? segments.at(-1) ?? bundleIdentifier;
  const words = candidate
    .replace(/[-_]+/g, ' ')
    .replace(/([a-z0-9])([A-Z])/g, '$1 $2')
    .replace(/([A-Z]+)([A-Z][a-z])/g, '$1 $2')
    .trim();

  if (!words) {
    return bundleIdentifier;
  }
  return words.split(/\s+/).map((word) =>
    word === word.toLowerCase()
      ? `${word.charAt(0).toUpperCase()}${word.slice(1)}`
      : word).join(' ');
}

export function isBundleIdentifierLabel(label: string | undefined, bundleIdentifier: string): boolean {
  if (!label) {
    return true;
  }
  return normalizedBundleIdentifier(label) === normalizedBundleIdentifier(bundleIdentifier);
}
