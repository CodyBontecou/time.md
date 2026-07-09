const fields = ['apiUrl', 'syncToken', 'deviceName', 'idleSeconds', 'syncIntervalSeconds'];
let currentTargets = [];

window.addEventListener('DOMContentLoaded', () => {
  document.getElementById('save').addEventListener('click', saveSettings);
  document.getElementById('syncNow').addEventListener('click', syncNow);
  void loadState();
});

async function loadState() {
  const response = await send({ type: 'getState' });
  if (!response.ok) {
    setStatus(response.error || 'Could not load extension state', true);
    return;
  }

  const { settings, targets, entries, lastSync, dateKey, currentMatch } = response;
  currentTargets = targets;
  document.getElementById('trackingEnabled').checked = Boolean(settings.trackingEnabled);
  for (const field of fields) {
    document.getElementById(field).value = settings[field] ?? '';
  }
  renderCurrentTab(currentMatch);
  renderTargets(targets, settings.targetEnabled || {});
  renderTotals(entries || [], dateKey);
  renderLastSync(lastSync);
}

async function saveSettings() {
  const targetEnabled = {};
  for (const target of currentTargets) {
    targetEnabled[target.id] = document.getElementById(`target-${target.id}`).checked;
  }

  const settings = {
    trackingEnabled: document.getElementById('trackingEnabled').checked,
    apiUrl: document.getElementById('apiUrl').value.trim(),
    syncToken: document.getElementById('syncToken').value.trim(),
    deviceName: document.getElementById('deviceName').value.trim() || 'Chrome',
    idleSeconds: Number(document.getElementById('idleSeconds').value) || 60,
    syncIntervalSeconds: Number(document.getElementById('syncIntervalSeconds').value) || 300,
    targetEnabled,
  };

  const response = await send({ type: 'saveSettings', settings });
  setStatus(response.ok ? 'Saved.' : response.error || 'Save failed', !response.ok);
  await loadState();
}

async function syncNow() {
  setStatus('Syncing…');
  const response = await send({ type: 'syncNow' });
  if (!response.ok || response.result?.ok === false) {
    setStatus(response.error || response.result?.error || 'Sync failed', true);
  } else {
    setStatus(response.lastSync?.message || 'Synced.');
  }
  await loadState();
}

function renderCurrentTab(currentMatch) {
  const element = document.getElementById('currentTab');
  if (!currentMatch?.trackingEnabled) {
    element.textContent = 'Tracking is paused.';
    element.className = 'diagnostic warning';
    return;
  }
  if (!currentMatch?.focused) {
    element.textContent = 'Arc is not the focused browser window.';
    element.className = 'diagnostic warning';
    return;
  }
  if (currentMatch.idleState !== 'active') {
    element.textContent = `Computer is ${currentMatch.idleState}; tracking pauses while idle.`;
    element.className = 'diagnostic warning';
    return;
  }
  if (currentMatch.matched) {
    element.textContent = `Tracking current tab: ${currentMatch.targetName} (${currentMatch.domain})`;
    element.className = 'diagnostic ok';
    return;
  }

  element.textContent = currentMatch.hostname
    ? `Current tab ${currentMatch.hostname} is not in enabled targets.`
    : 'Open a tracked site like reddit.com or youtube.com to start tracking.';
  element.className = 'diagnostic warning';
}

function renderTargets(targets, enabledById) {
  const container = document.getElementById('targets');
  container.textContent = '';
  for (const target of targets) {
    const row = document.createElement('label');
    row.className = 'target';
    row.innerHTML = `
      <span>${escapeHtml(target.name)} <small>${escapeHtml(target.domains.join(', '))}</small></span>
      <input id="target-${escapeHtml(target.id)}" type="checkbox" ${enabledById[target.id] ? 'checked' : ''} />
    `;
    container.appendChild(row);
  }
}

function renderTotals(entries, dateKey) {
  const container = document.getElementById('todayTotals');
  container.textContent = '';
  if (entries.length === 0) {
    container.textContent = `No tracked time for ${dateKey} yet.`;
    container.className = 'muted';
    return;
  }

  container.className = 'totals';
  for (const entry of entries) {
    const row = document.createElement('div');
    row.className = 'total';
    row.innerHTML = `<strong>${escapeHtml(entry.targetName)}</strong><span>${formatDuration(entry.durationMs)}</span>`;
    container.appendChild(row);
  }
}

function renderLastSync(lastSync) {
  const element = document.getElementById('lastSync');
  if (!lastSync?.atMs) {
    element.textContent = 'Never synced.';
    return;
  }
  element.textContent = `${lastSync.ok ? 'Last sync' : 'Sync issue'}: ${lastSync.message} · ${new Date(lastSync.atMs).toLocaleTimeString()}`;
}

function send(message) {
  return chrome.runtime.sendMessage(message);
}

function setStatus(message, isError = false) {
  const element = document.getElementById('status');
  element.textContent = message;
  element.className = isError ? 'status error' : 'status';
}

function formatDuration(durationMs) {
  const minutes = Math.round((durationMs || 0) / 60000);
  if (minutes < 60) {
    return `${minutes}m`;
  }
  const hours = Math.floor(minutes / 60);
  const rest = minutes % 60;
  return rest ? `${hours}h ${rest}m` : `${hours}h`;
}

function escapeHtml(value) {
  return String(value).replace(/[&<>"]/g, (character) => ({
    '&': '&amp;',
    '<': '&lt;',
    '>': '&gt;',
    '"': '&quot;',
  }[character]));
}
