const DEFAULT_SETTINGS = {
  trackingEnabled: true,
  apiUrl: '',
  syncToken: '',
  deviceName: 'Chrome',
  idleSeconds: 60,
  syncIntervalSeconds: 60,
  targetEnabled: {},
};

const TARGETS = [
  { id: 'reddit', type: 'app', name: 'Reddit', enabled: true, domains: ['reddit.com'] },
  { id: 'instagram', type: 'app', name: 'Instagram', enabled: true, domains: ['instagram.com'] },
  { id: 'tiktok', type: 'app', name: 'TikTok', enabled: true, domains: ['tiktok.com'] },
  { id: 'facebook', type: 'app', name: 'Facebook', enabled: true, domains: ['facebook.com'] },
  { id: 'whatsapp', type: 'app', name: 'WhatsApp', enabled: true, domains: ['whatsapp.com'] },
  { id: 'youtube', type: 'app', name: 'YouTube', enabled: true, domains: ['youtube.com', 'm.youtube.com'] },
  { id: 'x', type: 'app', name: 'X', enabled: false, domains: ['x.com', 'twitter.com'] },
  { id: 'safari-social', type: 'website', name: 'Safari Social', enabled: true, domains: ['x.com', 'reddit.com', 'threads.net', 'instagram.com', 'facebook.com', 'tiktok.com'] },
  { id: 'news-feeds', type: 'website', name: 'News Feeds', enabled: false, domains: ['news.ycombinator.com'] },
];

const ACTIVE_SEGMENT_KEY = 'activeSegment';
const DAILY_TOTALS_KEY = 'dailyTotals';
const SETTINGS_KEY = 'settings';
const DEVICE_ID_KEY = 'deviceId';
const LAST_SYNC_KEY = 'lastSync';
const MAX_SLICE_MS = 90_000;

chrome.runtime.onInstalled.addListener(() => {
  void ensureInstalled();
});

chrome.runtime.onStartup.addListener(() => {
  void ensureInstalled();
});

chrome.tabs.onActivated.addListener(() => {
  void refreshActiveSegment();
});

chrome.tabs.onUpdated.addListener((tabId, changeInfo) => {
  if (changeInfo.url || changeInfo.status === 'complete') {
    void refreshActiveSegment(tabId);
  }
});

chrome.windows.onFocusChanged.addListener(() => {
  void refreshActiveSegment();
});

chrome.idle.onStateChanged.addListener(() => {
  void refreshActiveSegment();
});

chrome.alarms.onAlarm.addListener((alarm) => {
  if (alarm.name === 'scrollcost-tick') {
    void handleTick();
  }
});

chrome.runtime.onMessage.addListener((message, _sender, sendResponse) => {
  void handleMessage(message).then(sendResponse).catch((error) => {
    sendResponse({ ok: false, error: error instanceof Error ? error.message : String(error) });
  });
  return true;
});

async function ensureInstalled() {
  const settings = await getSettings();
  const deviceId = await getDeviceId();
  await chrome.storage.local.set({ [SETTINGS_KEY]: settings, [DEVICE_ID_KEY]: deviceId });
  chrome.idle.setDetectionInterval(Math.max(15, Number(settings.idleSeconds) || 60));
  chrome.alarms.create('scrollcost-tick', { periodInMinutes: 1 });
  await refreshActiveSegment();
}

async function handleTick() {
  await flushActiveSegment({ continueSegment: true });
  await refreshActiveSegment();
  const settings = await getSettings();
  const lastSync = await getLastSync();
  const dueMs = Math.max(60, Number(settings.syncIntervalSeconds) || 300) * 1000;
  if (Date.now() - (lastSync.atMs || 0) >= dueMs) {
    await syncToday();
  }
}

async function refreshActiveSegment(updatedTabId) {
  const settings = await getSettings();
  chrome.idle.setDetectionInterval(Math.max(15, Number(settings.idleSeconds) || 60));

  if (!settings.trackingEnabled) {
    await flushActiveSegment({ continueSegment: false });
    return;
  }

  const idleState = await queryIdleState(Math.max(15, Number(settings.idleSeconds) || 60));
  if (idleState !== 'active' || !(await chromeWindowFocused())) {
    await flushActiveSegment({ continueSegment: false });
    return;
  }

  const tab = await getActiveTab();
  if (!tab || (updatedTabId && tab.id !== updatedTabId)) {
    return;
  }

  const target = matchTarget(tab.url, settings);
  if (!target || !tab.id) {
    await flushActiveSegment({ continueSegment: false });
    return;
  }

  const current = await getActiveSegment();
  if (current && current.tabId === tab.id && current.targetId === target.id && current.domain === target.domain) {
    return;
  }

  await flushActiveSegment({ continueSegment: false });
  await setActiveSegment({
    tabId: tab.id,
    targetId: target.id,
    targetType: target.type,
    targetName: target.name,
    domain: target.domain,
    startedAtMs: Date.now(),
  });
}

async function flushActiveSegment({ continueSegment }) {
  const current = await getActiveSegment();
  if (!current) {
    return;
  }

  const now = Date.now();
  const elapsedMs = Math.min(Math.max(0, now - current.startedAtMs), MAX_SLICE_MS);
  if (elapsedMs >= 1000) {
    await addDailyDuration(current, elapsedMs);
  }

  if (continueSegment) {
    await setActiveSegment({ ...current, startedAtMs: now });
  } else {
    await chrome.storage.local.remove(ACTIVE_SEGMENT_KEY);
  }
}

async function addDailyDuration(segment, durationMs) {
  const data = await chrome.storage.local.get(DAILY_TOTALS_KEY);
  const dailyTotals = data[DAILY_TOTALS_KEY] || {};
  const dateKey = localDateKey(new Date());
  const day = dailyTotals[dateKey] || {};
  const current = day[segment.targetId] || {
    targetId: segment.targetId,
    targetType: segment.targetType,
    targetName: segment.targetName,
    domain: segment.domain,
    durationMs: 0,
  };

  day[segment.targetId] = {
    ...current,
    domain: segment.domain || current.domain,
    durationMs: Math.round((current.durationMs || 0) + durationMs),
  };
  dailyTotals[dateKey] = day;
  await chrome.storage.local.set({ [DAILY_TOTALS_KEY]: dailyTotals });
}

async function syncToday() {
  await flushActiveSegment({ continueSegment: true });
  const settings = await getSettings();
  const deviceId = await getDeviceId();
  const apiUrl = normalizeApiUrl(settings.apiUrl);
  const syncToken = settings.syncToken.trim();

  if (!apiUrl || !syncToken) {
    await setLastSync({ atMs: Date.now(), ok: false, message: 'Worker URL or sync token missing' });
    return { ok: false, error: 'Worker URL or sync token missing' };
  }

  const dateKey = localDateKey(new Date());
  const entries = await entriesForDate(dateKey);
  if (entries.length === 0) {
    await setLastSync({ atMs: Date.now(), ok: true, message: 'No tracked Chrome usage yet' });
    return { ok: true, stored: 0 };
  }

  const response = await fetch(`${apiUrl}/v1/usage/daily`, {
    method: 'POST',
    headers: {
      Authorization: `Bearer ${syncToken}`,
      'Content-Type': 'application/json',
    },
    body: JSON.stringify({
      deviceId,
      source: 'chrome',
      localDate: dateKey,
      timezone: Intl.DateTimeFormat().resolvedOptions().timeZone,
      entries,
    }),
  });

  const text = await response.text();
  const parsed = text ? JSON.parse(text) : {};
  if (!response.ok) {
    const message = parsed.message || parsed.error || `Sync failed with HTTP ${response.status}`;
    await setLastSync({ atMs: Date.now(), ok: false, message });
    return { ok: false, error: message };
  }

  await setLastSync({ atMs: Date.now(), ok: true, message: `Synced ${entries.length} target${entries.length === 1 ? '' : 's'}` });
  return { ok: true, stored: parsed.stored || entries.length };
}

async function entriesForDate(dateKey) {
  const data = await chrome.storage.local.get(DAILY_TOTALS_KEY);
  const day = (data[DAILY_TOTALS_KEY] || {})[dateKey] || {};
  return Object.values(day)
    .filter((entry) => (entry.durationMs || 0) > 0)
    .map((entry) => ({
      targetId: entry.targetId,
      targetType: entry.targetType,
      targetName: entry.targetName,
      domain: entry.domain,
      durationMs: Math.round(entry.durationMs),
    }));
}

async function handleMessage(message) {
  switch (message?.type) {
    case 'getState': {
      await refreshActiveSegment();
      await flushActiveSegment({ continueSegment: true });
      const settings = await getSettings();
      const deviceId = await getDeviceId();
      const dateKey = localDateKey(new Date());
      const entries = await entriesForDate(dateKey);
      const lastSync = await getLastSync();
      const currentMatch = await currentTabMatch(settings);
      return { ok: true, settings, deviceId, targets: TARGETS, dateKey, entries, lastSync, currentMatch };
    }
    case 'saveSettings': {
      const nextSettings = { ...(await getSettings()), ...(message.settings || {}) };
      await chrome.storage.local.set({ [SETTINGS_KEY]: nextSettings });
      await refreshActiveSegment();
      return { ok: true, settings: nextSettings };
    }
    case 'syncNow': {
      const result = await syncToday();
      return { ok: true, result, lastSync: await getLastSync() };
    }
    default:
      return { ok: false, error: 'Unknown message' };
  }
}

async function currentTabMatch(settings) {
  const idleSeconds = Math.max(15, Number(settings.idleSeconds) || 60);
  const idleState = await queryIdleState(idleSeconds);
  const focused = await chromeWindowFocused();
  const tab = await getActiveTab();
  const target = matchTarget(tab?.url, settings);
  const hostname = hostnameFromUrl(tab?.url);

  return {
    trackingEnabled: Boolean(settings.trackingEnabled),
    focused,
    idleState,
    hostname,
    matched: Boolean(target),
    targetId: target?.id,
    targetName: target?.name,
    domain: target?.domain,
  };
}

function matchTarget(rawUrl, settings) {
  if (!rawUrl || !/^https?:/i.test(rawUrl)) {
    return null;
  }

  const hostname = hostnameFromUrl(rawUrl);
  if (!hostname) {
    return null;
  }

  const domain = normalizeDomain(hostname);
  const target = TARGETS.find((candidate) => isTargetEnabled(candidate, settings) && candidate.domains.some((targetDomain) => domainMatches(domain, targetDomain)));
  return target ? { ...target, domain } : null;
}

function hostnameFromUrl(rawUrl) {
  if (!rawUrl) {
    return null;
  }

  try {
    return new URL(rawUrl).hostname;
  } catch {
    return null;
  }
}

function isTargetEnabled(target, settings) {
  const override = settings.targetEnabled?.[target.id];
  return typeof override === 'boolean' ? override : target.enabled;
}

function domainMatches(domain, targetDomain) {
  const normalizedTarget = normalizeDomain(targetDomain);
  return domain === normalizedTarget || domain.endsWith(`.${normalizedTarget}`);
}

function normalizeDomain(value) {
  return String(value || '').toLowerCase().replace(/^www\./, '');
}

async function getActiveTab() {
  try {
    const [tab] = await chrome.tabs.query({ active: true, lastFocusedWindow: true });
    return tab || null;
  } catch {
    return null;
  }
}

async function chromeWindowFocused() {
  try {
    const window = await chrome.windows.getLastFocused();
    return Boolean(window?.focused);
  } catch {
    return false;
  }
}

async function queryIdleState(seconds) {
  return chrome.idle.queryState(seconds);
}

async function getSettings() {
  const data = await chrome.storage.local.get(SETTINGS_KEY);
  const stored = data[SETTINGS_KEY] || {};
  return {
    ...DEFAULT_SETTINGS,
    ...stored,
    targetEnabled: { ...defaultTargetEnabled(), ...(stored.targetEnabled || {}) },
  };
}

function defaultTargetEnabled() {
  return Object.fromEntries(TARGETS.map((target) => [target.id, target.enabled]));
}

async function getDeviceId() {
  const data = await chrome.storage.local.get(DEVICE_ID_KEY);
  if (data[DEVICE_ID_KEY]) {
    return data[DEVICE_ID_KEY];
  }
  const deviceId = `chrome:${crypto.randomUUID()}`;
  await chrome.storage.local.set({ [DEVICE_ID_KEY]: deviceId });
  return deviceId;
}

async function getActiveSegment() {
  const data = await chrome.storage.local.get(ACTIVE_SEGMENT_KEY);
  return data[ACTIVE_SEGMENT_KEY] || null;
}

async function setActiveSegment(segment) {
  await chrome.storage.local.set({ [ACTIVE_SEGMENT_KEY]: segment });
}

async function getLastSync() {
  const data = await chrome.storage.local.get(LAST_SYNC_KEY);
  return data[LAST_SYNC_KEY] || { atMs: 0, ok: false, message: 'Never synced' };
}

async function setLastSync(value) {
  await chrome.storage.local.set({ [LAST_SYNC_KEY]: value });
}

function normalizeApiUrl(value) {
  return String(value || '').trim().replace(/\/+$/, '');
}

function localDateKey(date) {
  const year = date.getFullYear();
  const month = String(date.getMonth() + 1).padStart(2, '0');
  const day = String(date.getDate()).padStart(2, '0');
  return `${year}-${month}-${day}`;
}
