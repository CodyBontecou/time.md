/* ═══════════════════════════════════════════════
   time.md marketing interactions
   Download links point to the signed release; trial and license CTAs create Stripe Checkout sessions through Cloudflare Pages Functions.
   ═══════════════════════════════════════════════ */

const TIME_MD_DOWNLOAD_URL = 'https://timemd.app/api/download-trial';
const prefersReducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;

// Scroll reveal with IntersectionObserver
const revealElements = document.querySelectorAll(
  '.feature-card, .step-card, .privacy-card, .usecase-card, .interface-point, .interface-showcase, .screenshot-card, .portal-panel, .checkout-card, .portal-step, .obsidian-viz-highlight, .obsidian-viz-preview, .faq-item'
);

if (prefersReducedMotion || !('IntersectionObserver' in window)) {
  revealElements.forEach((el) => el.classList.add('visible'));
} else {
  const observer = new IntersectionObserver(
    (entries) => {
      entries.forEach((entry) => {
        if (entry.isIntersecting) {
          entry.target.classList.add('visible');
          observer.unobserve(entry.target);
        }
      });
    },
    { threshold: 0.15, rootMargin: '0px 0px -40px 0px' }
  );

  revealElements.forEach((el) => observer.observe(el));
}

// Real Obsidian-plugin visualization preview on the landing page.
(() => {
  const mount = document.querySelector('[data-landing-viz-preview]');
  const plugin = window.TimeMdPluginVisualizations;
  if (!mount || !plugin) return;

  const installObsidianDomHelpers = () => {
    window.activeWindow = window;
    window.activeDocument = document;

    const applyCreateOptions = (el, options) => {
      if (!options) return;
      if (typeof options === 'string') {
        el.className = options;
        return;
      }
      if (options.cls) el.className = Array.isArray(options.cls) ? options.cls.join(' ') : options.cls;
      if (options.text !== undefined) el.textContent = String(options.text);
      if (options.attr) {
        Object.keys(options.attr).forEach((key) => el.setAttribute(key, String(options.attr[key])));
      }
    };

    HTMLElement.prototype.empty = HTMLElement.prototype.empty || function empty() { this.replaceChildren(); };
    HTMLElement.prototype.createDiv = HTMLElement.prototype.createDiv || function createDiv(options) {
      const el = document.createElement('div');
      applyCreateOptions(el, options);
      this.appendChild(el);
      return el;
    };
    HTMLElement.prototype.createSpan = HTMLElement.prototype.createSpan || function createSpan(options) {
      const el = document.createElement('span');
      applyCreateOptions(el, options);
      this.appendChild(el);
      return el;
    };
    HTMLElement.prototype.createEl = HTMLElement.prototype.createEl || function createEl(tag, options) {
      const el = document.createElement(tag);
      applyCreateOptions(el, options);
      this.appendChild(el);
      return el;
    };
    HTMLElement.prototype.addClass = HTMLElement.prototype.addClass || function addClass(className) {
      String(className || '').split(/\s+/).filter(Boolean).forEach((name) => this.classList.add(name));
    };
    HTMLElement.prototype.removeClass = HTMLElement.prototype.removeClass || function removeClass(className) {
      String(className || '').split(/\s+/).filter(Boolean).forEach((name) => this.classList.remove(name));
    };
    Element.prototype.setText = Element.prototype.setText || function setText(text) {
      this.textContent = String(text);
      return this;
    };
  };

  const sampleReport = () => {
    const days = [];
    const start = new Date('2026-06-22T00:00:00');
    for (let i = 0; i < 7; i += 1) {
      const day = new Date(start);
      day.setDate(start.getDate() + i);
      days.push(day.toISOString().slice(0, 10));
    }

    const apps = [
      ['Xcode', 50640, 42],
      ['Obsidian', 30660, 31],
      ['Safari', 23280, 56],
      ['Terminal', 19800, 28],
      ['Figma', 12600, 14],
      ['Slack', 9120, 37]
    ].map(([app_name, total_seconds, session_count]) => ({ app_name, total_seconds, session_count }));

    const trend = days.map((day, i) => ({
      date: `${day}T12:00:00`,
      total_seconds: Math.round((4.4 + Math.sin(i / 1.4) * 1.05 + (i % 3) * 0.42) * 3600)
    }));

    const heatmap = [];
    for (let weekday = 1; weekday <= 7; weekday += 1) {
      for (let hour = 8; hour <= 22; hour += 1) {
        const workHours = hour >= 9 && hour <= 17 ? 1 : 0.32;
        const evening = hour >= 20 ? 0.5 : 0;
        const weekend = weekday >= 6 ? 0.52 : 1;
        const total = Math.round((workHours + evening) * weekend * (820 + ((weekday * hour) % 8) * 170));
        if (total > 220) heatmap.push({ weekday, hour, total_seconds: total });
      }
    }

    const sessions = [];
    apps.forEach((app, appIndex) => {
      for (let i = 0; i < 4; i += 1) {
        const day = days[(appIndex + i) % days.length];
        const hour = 9 + ((appIndex * 2 + i) % 8);
        sessions.push({
          app_name: app.app_name,
          start_time: `${day}T${String(hour).padStart(2, '0')}:${String((i * 13) % 60).padStart(2, '0')}:00`,
          end_time: `${day}T${String(hour + 1).padStart(2, '0')}:${String((i * 13 + 26) % 60).padStart(2, '0')}:00`,
          duration_seconds: 1260 + ((appIndex + i) % 5) * 460
        });
      }
    });

    const section = (name, displayName, headers, rows) => ({ name, displayName, headers, rows });
    return {
      sourcePath: 'sample/time.md-export.json',
      sourceFormat: 'json',
      metadata: { title: 'time.md sample export', dateRangeStart: `${days[0]}T12:00:00`, dateRangeEnd: `${days[days.length - 1]}T12:00:00` },
      sections: [
        section('summary', 'Summary', ['metric', 'value'], [
          { metric: 'total_seconds', value: apps.reduce((sum, app) => sum + app.total_seconds, 0) }
        ]),
        section('apps', 'Top Apps', ['app_name', 'total_seconds', 'session_count'], apps),
        section('trend', 'Trend', ['date', 'total_seconds'], trend),
        section('heatmap', 'Heatmap', ['weekday', 'hour', 'total_seconds'], heatmap),
        section('sessions', 'Sessions', ['app_name', 'start_time', 'end_time', 'duration_seconds'], sessions)
      ]
    };
  };

  try {
    installObsidianDomHelpers();
    const renderRoot = document.createElement('div');
    renderRoot.className = 'timemd-website-preview';
    mount.replaceChildren(renderRoot);
    plugin.renderEmbed(renderRoot, plugin.createStore(sampleReport()), {
      view: 'overview',
      days: 7,
      limit: 5,
      colorScheme: 'time-md'
    });
  } catch (error) {
    mount.textContent = 'Unable to render visualization preview.';
    console.error(error);
  }
})();

// Nav background on scroll
const nav = document.querySelector('.nav');

if (nav) {
  window.addEventListener('scroll', () => {
    nav.style.borderBottomColor = window.scrollY > 100 ? 'var(--nav-border-scrolled)' : '';
  }, { passive: true });
}

// Seamless hero ticker: clone the label group until the visible bar is always covered.
(() => {
  const track = document.querySelector('.ticker-track');
  const sequence = track?.querySelector('[data-ticker-sequence]');
  if (!track || !sequence) return;

  let resizeFrame = null;

  const rebuildTicker = () => {
    track.querySelectorAll('[data-ticker-clone]').forEach((clone) => clone.remove());

    const sequenceWidth = sequence.getBoundingClientRect().width;
    if (!sequenceWidth) return;

    const minimumTrackWidth = window.innerWidth * 2 + sequenceWidth;
    let trackWidth = sequenceWidth;

    while (trackWidth < minimumTrackWidth) {
      const clone = sequence.cloneNode(true);
      clone.removeAttribute('data-ticker-sequence');
      clone.setAttribute('data-ticker-clone', '');
      track.appendChild(clone);
      trackWidth += sequenceWidth;
    }

    track.style.setProperty('--ticker-distance', `${sequenceWidth}px`);
    track.style.setProperty('--ticker-duration', `${Math.max(18, sequenceWidth / 48)}s`);
  };

  const scheduleRebuild = () => {
    if (resizeFrame) cancelAnimationFrame(resizeFrame);
    resizeFrame = requestAnimationFrame(rebuildTicker);
  };

  rebuildTicker();
  window.addEventListener('resize', scheduleRebuild, { passive: true });
  document.fonts?.ready.then(rebuildTicker).catch(() => {});
})();

// Smooth scroll for anchor links
const internalLinks = document.querySelectorAll('a[href^="#"]');
internalLinks.forEach((link) => {
  link.addEventListener('click', (event) => {
    const href = link.getAttribute('href');
    if (!href || href === '#') return;

    const target = document.querySelector(href);
    if (target) {
      event.preventDefault();
      target.scrollIntoView({ behavior: prefersReducedMotion ? 'auto' : 'smooth', block: 'start' });
    }
  });
});

// Expandable product screenshot grids
(() => {
  const grids = document.querySelectorAll('.tour-screenshot-grid');
  if (grids.length === 0) return;

  grids.forEach((grid) => {
    const figures = Array.from(grid.querySelectorAll('figure'));
    if (figures.length === 0) return;

    const labelFor = (figure) => {
      const caption = figure.querySelector('figcaption');
      return caption ? caption.textContent.trim() : 'screenshot';
    };

    const syncFigureState = (figure, isExpanded) => {
      const label = labelFor(figure);
      figure.classList.toggle('is-expanded', isExpanded);
      figure.setAttribute('aria-expanded', String(isExpanded));
      figure.setAttribute('aria-label', `${isExpanded ? 'Collapse' : 'Expand'} ${label} screenshot`);
    };

    const syncGridState = () => {
      grid.classList.toggle('is-expanded', figures.some((figure) => figure.classList.contains('is-expanded')));
    };

    const setExpanded = (target) => {
      const shouldCollapse = target.classList.contains('is-expanded');
      figures.forEach((figure) => {
        syncFigureState(figure, !shouldCollapse && figure === target);
      });
      syncGridState();
    };

    const collapseAll = () => {
      figures.forEach((figure) => syncFigureState(figure, false));
      syncGridState();
    };

    figures.forEach((figure) => {
      figure.tabIndex = 0;
      figure.setAttribute('role', 'button');
      syncFigureState(figure, figure.classList.contains('is-expanded'));

      figure.addEventListener('click', () => setExpanded(figure));
      figure.addEventListener('keydown', (event) => {
        if (event.key === 'Enter' || event.key === ' ') {
          event.preventDefault();
          setExpanded(figure);
        }
        if (event.key === 'Escape') collapseAll();
      });
    });

    syncGridState();
  });
})();

// Conversion links. Download anchors work without JavaScript; checkout CTAs POST to Pages Functions.
(() => {
  const downloadLinks = document.querySelectorAll('[data-download-button]');
  const trialLinks = document.querySelectorAll('[data-trial-button]');
  const licenseLinks = document.querySelectorAll('[data-license-button]');
  const statusElements = document.querySelectorAll('[data-checkout-status]');

  const setStatus = (message, tone = 'neutral') => {
    statusElements.forEach((el) => {
      el.textContent = message;
      el.dataset.tone = tone;
    });
  };

  const startCheckout = async (endpoint, source, loadingMessage) => {
    setStatus(loadingMessage);
    try {
      const response = await fetch(endpoint, {
        method: 'POST',
        headers: { 'content-type': 'application/json' },
        body: JSON.stringify({ source }),
      });
      const payload = await response.json().catch(() => ({}));
      if (!response.ok || !payload.url) {
        throw new Error(payload.error || 'Checkout is temporarily unavailable.');
      }
      window.location.href = payload.url;
    } catch (error) {
      setStatus(`${error.message} Email cody@isolated.tech for purchase or trial help.`, 'error');
    }
  };

  downloadLinks.forEach((link) => {
    link.href = TIME_MD_DOWNLOAD_URL;
    link.addEventListener('click', () => {
      setStatus('Opening the signed macOS ZIP from timemd.app. Unlock requires a free trial or paid license.');
    });
  });

  trialLinks.forEach((link) => {
    link.href = '/api/create-trial-checkout-session';
    link.addEventListener('click', (event) => {
      event.preventDefault();
      startCheckout('/api/create-trial-checkout-session', 'time.md marketing page', 'Opening Stripe Checkout for the free trial…');
    });
  });

  licenseLinks.forEach((link) => {
    link.href = '/api/create-checkout-session';
    link.addEventListener('click', (event) => {
      event.preventDefault();
      startCheckout('/api/create-checkout-session', 'time.md marketing page', 'Opening Stripe Checkout for the one-time $19.99 license…');
    });
  });
})();

// Hero slideshow
(() => {
  const slides = document.querySelectorAll('.hero-slide');
  const dots = document.querySelectorAll('.hero-dot-btn');
  const titleEl = document.querySelector('[data-slide-title]');
  if (slides.length === 0) return;

  let current = 0;
  const interval = 4500;
  let timer = null;

  const show = (index) => {
    current = (index + slides.length) % slides.length;
    slides.forEach((slide, idx) => slide.classList.toggle('is-active', idx === current));
    dots.forEach((dot, idx) => {
      dot.classList.toggle('is-active', idx === current);
    });
    if (titleEl) titleEl.textContent = slides[current].dataset.title || '';
  };

  const next = () => show(current + 1);

  const stop = () => {
    if (timer) {
      clearInterval(timer);
      timer = null;
    }
  };

  const start = () => {
    if (prefersReducedMotion) return;
    stop();
    timer = setInterval(next, interval);
  };

  dots.forEach((dot) => {
    dot.addEventListener('click', () => {
      show(parseInt(dot.dataset.slide, 10));
      start();
    });
  });

  document.addEventListener('visibilitychange', () => {
    if (document.hidden) stop(); else start();
  });

  show(0);
  start();
})();
