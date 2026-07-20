const LOOPBACK_URL = 'http://127.0.0.1:52781/v1/url-access';
const QUEUE_KEY = 'timemd.pendingUrlEvents.v1';
const RETRY_ALARM = 'timemd.flushUrlEvents';
const RECENT_WINDOW_MS = 1500;
const MAX_QUEUE_LENGTH = 2000;
const MAX_QUEUE_AGE_MS = 7 * 24 * 60 * 60 * 1000;
const MAX_RETRY_MS = 60 * 60 * 1000;

const extensionAPI = globalThis.browser ?? globalThis.chrome;
if (!extensionAPI) throw new Error('time.md requires the WebExtensions API');

function currentBrowserName() {
  const scheme = new URL(extensionAPI.runtime.getURL('')).protocol;
  switch (scheme) {
    case 'moz-extension:': return 'Firefox';
    case 'safari-web-extension:': return 'Safari';
    default: return 'Chromium';
  }
}

const recentEvents = new Map();
let flushPromise = null;
let queueMutation = Promise.resolve();

function shouldReport(url, tabId) {
  if (!url || (!url.startsWith('http://') && !url.startsWith('https://'))) return false;
  const key = `${tabId}:${url}`;
  const now = Date.now();
  const previous = recentEvents.get(key);
  recentEvents.set(key, now);
  for (const [eventKey, timestamp] of recentEvents.entries()) {
    if (now - timestamp > 30_000) recentEvents.delete(eventKey);
  }
  return previous === undefined || now - previous > RECENT_WINDOW_MS;
}

function withQueueMutation(operation) {
  const next = queueMutation.then(operation, operation);
  queueMutation = next.catch(() => {});
  return next;
}

async function readQueue() {
  const stored = await extensionAPI.storage.local.get(QUEUE_KEY);
  return Array.isArray(stored[QUEUE_KEY]) ? stored[QUEUE_KEY] : [];
}

async function mutateQueue(mutation) {
  return withQueueMutation(async () => {
    const queue = await readQueue();
    const result = mutation(queue) ?? queue;
    await extensionAPI.storage.local.set({ [QUEUE_KEY]: result });
    return result;
  });
}

function trimQueue(queue) {
  const cutoff = Date.now() - MAX_QUEUE_AGE_MS;
  return queue
    .filter((entry) => Number(entry.enqueuedAt) >= cutoff)
    .slice(-MAX_QUEUE_LENGTH);
}

async function enqueueEvent(event) {
  await mutateQueue((queue) => trimQueue([
    ...queue,
    { event, enqueuedAt: Date.now(), attempts: 0 }
  ]));
}

function retryDelay(attempts) {
  const base = Math.min(MAX_RETRY_MS, 1000 * (2 ** Math.min(attempts, 12)));
  return Math.max(30_000, Math.round(base * (0.8 + Math.random() * 0.4)));
}

async function scheduleRetry(attempts) {
  await extensionAPI.alarms.create(RETRY_ALARM, { when: Date.now() + retryDelay(attempts) });
}

async function showBlockedPage(event, response) {
  const tabId = event.tabId;
  if (typeof tabId !== 'number' || tabId < 0) return;

  // A queued response may arrive after Chromium reused the tab. Never redirect
  // a page other than the one that produced the acknowledged event.
  let tab;
  try {
    tab = await extensionAPI.tabs.get(tabId);
  } catch {
    return;
  }
  if (tab.url !== event.url) return;

  const params = new URLSearchParams({
    domain: response.targetDomain ?? 'this site',
    permanent: response.isPermanent ? '1' : '0',
    remaining: String(Math.max(0, Math.ceil(response.remainingSeconds ?? 0))),
    until: response.blockedUntil ? String(response.blockedUntil) : ''
  });
  await extensionAPI.tabs.update(tabId, { url: extensionAPI.runtime.getURL(`blocked.html?${params}`) });
}

async function handleResponse(event, response) {
  if (response?.action === 'block' && response.targetDomain) {
    const remaining = Math.max(0, Math.ceil(response.remainingSeconds ?? 0));
    await extensionAPI.action.setBadgeText({ text: 'BLOCK' });
    await extensionAPI.action.setBadgeBackgroundColor({ color: '#D97706' });
    console.info(response.isPermanent
      ? `time.md blocked ${response.targetDomain} until toggled off`
      : `time.md blocked ${response.targetDomain}; ${remaining}s remaining`);
    await showBlockedPage(event, response);
  } else {
    await extensionAPI.action.setBadgeText({ text: '' });
  }
}

async function showDisconnectedBadge() {
  await extensionAPI.action.setBadgeText({ text: '…' });
  await extensionAPI.action.setBadgeBackgroundColor({ color: '#6B7280' });
}

async function postEvent(event) {
  return fetch(LOOPBACK_URL, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      'X-TimeMd-Protocol': '1'
    },
    body: JSON.stringify(event),
    cache: 'no-store'
  });
}

async function removeQueuedEvent(eventId) {
  await mutateQueue((queue) => queue.filter((entry) => entry.event.eventId !== eventId));
}

async function markAttempt(eventId) {
  let attempts = 1;
  await mutateQueue((queue) => queue.map((entry) => {
    if (entry.event.eventId !== eventId) return entry;
    attempts = Number(entry.attempts ?? 0) + 1;
    return { ...entry, attempts };
  }));
  return attempts;
}

async function flushQueueImpl() {
  while (true) {
    const queue = await mutateQueue((current) => trimQueue(current));
    const entry = queue[0];
    if (!entry) {
      await extensionAPI.alarms.clear(RETRY_ALARM);
      return;
    }

    let response;
    try {
      response = await postEvent(entry.event);
    } catch (error) {
      const attempts = await markAttempt(entry.event.eventId);
      await scheduleRetry(attempts);
      await showDisconnectedBadge();
      console.debug('time.md loopback unavailable; event retained', error);
      return;
    }

    if (response.ok) {
      let payload;
      try {
        payload = await response.json();
      } catch (error) {
        const attempts = await markAttempt(entry.event.eventId);
        await scheduleRetry(attempts);
        await showDisconnectedBadge();
        console.debug('time.md returned an unreadable response; event retained', error);
        return;
      }
      await removeQueuedEvent(entry.event.eventId);
      await handleResponse(entry.event, payload);
      continue;
    }

    if (response.status === 400 || response.status === 413 || response.status === 415) {
      console.warn(`time.md rejected extension event ${entry.event.eventId} (${response.status}); dropping it`);
      await removeQueuedEvent(entry.event.eventId);
      continue;
    }

    const attempts = await markAttempt(entry.event.eventId);
    await scheduleRetry(attempts);
    await showDisconnectedBadge();
    return;
  }
}

function flushQueue() {
  if (flushPromise) return flushPromise;
  flushPromise = flushQueueImpl().finally(() => { flushPromise = null; });
  return flushPromise;
}

async function makeEvent(url, tabId, frameId) {
  let title;
  try {
    title = (await extensionAPI.tabs.get(tabId)).title;
  } catch {
    title = undefined;
  }

  return {
    type: 'urlAccess',
    eventId: crypto.randomUUID(),
    url,
    title,
    browser: currentBrowserName(),
    tabId,
    frameId,
    occurredAt: Date.now() / 1000
  };
}

async function reportURL(url, tabId, frameId = 0) {
  if (!shouldReport(url, tabId)) return;
  const event = await makeEvent(url, tabId, frameId);
  await enqueueEvent(event);
  await flushQueue();
}

extensionAPI.webNavigation.onCommitted.addListener((details) => {
  if (details.frameId !== 0) return;
  void reportURL(details.url, details.tabId, details.frameId);
});

extensionAPI.webNavigation.onHistoryStateUpdated.addListener((details) => {
  if (details.frameId !== 0) return;
  void reportURL(details.url, details.tabId, details.frameId);
});

extensionAPI.tabs.onUpdated.addListener((tabId, changeInfo, tab) => {
  if (changeInfo.url) {
    void reportURL(changeInfo.url, tabId, 0);
  } else if (changeInfo.status === 'complete' && tab.url) {
    void reportURL(tab.url, tabId, 0);
  }
});

extensionAPI.alarms.onAlarm.addListener((alarm) => {
  if (alarm.name === RETRY_ALARM) void flushQueue();
});

extensionAPI.runtime.onStartup.addListener(() => { void flushQueue(); });
extensionAPI.runtime.onInstalled.addListener(() => { void flushQueue(); });

// Firefox and Safari can recreate a nonpersistent background context without
// emitting Chromium's startup event. Always resume a durable queue on load.
void flushQueue();
