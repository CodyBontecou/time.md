/* ═══════════════════════════════════════════════
   time.md marketing interactions
   Download links point to the signed release; trial and license CTAs create Stripe Checkout sessions through Cloudflare Pages Functions.
   ═══════════════════════════════════════════════ */

const TIME_MD_DOWNLOAD_URL = 'https://timemd.app/api/download-trial';
const TIME_MD_STANDARD_PRICE_LABEL = '$19.99';
const TIME_MD_LAUNCH_PRICE_LABEL = '$5';
// 48 hours from the soft-launch post. Keep in sync with cloudflare/lib/stripe.js.
const TIME_MD_LAUNCH_OFFER_ENDS_AT = '2026-07-09T11:10:19Z';
const prefersReducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;

const launchOfferEndsAt = () => {
  const configured = document.querySelector('[data-launch-ends-at]')?.dataset.launchEndsAt || TIME_MD_LAUNCH_OFFER_ENDS_AT;
  const timestamp = Date.parse(configured);
  return Number.isFinite(timestamp) ? timestamp : 0;
};

const isLaunchOfferActive = () => {
  const endsAt = launchOfferEndsAt();
  return endsAt > 0 && Date.now() < endsAt;
};

const currentLicensePriceLabel = () => (isLaunchOfferActive() ? TIME_MD_LAUNCH_PRICE_LABEL : TIME_MD_STANDARD_PRICE_LABEL);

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

// 48-hour launch pricing countdown and automatic expired-state copy.
(() => {
  const countdowns = document.querySelectorAll('[data-launch-countdown]');
  const launchOffers = document.querySelectorAll('[data-launch-offer]');
  const priceLabels = document.querySelectorAll('[data-license-price], [data-launch-price-label]');
  if (countdowns.length === 0 && launchOffers.length === 0 && priceLabels.length === 0) return;

  const endsAt = launchOfferEndsAt();
  if (!endsAt) return;

  const endDate = new Date(endsAt);
  const dateLabel = endDate.toLocaleString(undefined, {
    month: 'short',
    day: 'numeric',
    hour: 'numeric',
    minute: '2-digit',
    timeZoneName: 'short',
  });

  document.querySelectorAll('[data-launch-ends-label]').forEach((el) => {
    el.textContent = `Ends ${dateLabel}`;
  });

  const pad = (value) => String(value).padStart(2, '0');

  const setCountdownText = (node, remainingMs) => {
    const expired = remainingMs <= 0;
    const remainingSeconds = Math.max(0, Math.floor(remainingMs / 1000));
    const hours = Math.floor(remainingSeconds / 3600);
    const minutes = Math.floor((remainingSeconds % 3600) / 60);
    const seconds = remainingSeconds % 60;

    const hoursEl = node.querySelector('[data-countdown-hours]');
    const minutesEl = node.querySelector('[data-countdown-minutes]');
    const secondsEl = node.querySelector('[data-countdown-seconds]');
    const labelEl = node.querySelector('.countdown-label');
    const dateEl = node.querySelector('[data-launch-ends-label]');

    if (hoursEl) hoursEl.textContent = pad(hours);
    if (minutesEl) minutesEl.textContent = pad(minutes);
    if (secondsEl) secondsEl.textContent = pad(seconds);
    if (labelEl && expired) labelEl.textContent = 'LAUNCH PRICE ENDED';
    if (dateEl && expired) dateEl.textContent = `Ended ${dateLabel}`;
    node.setAttribute('aria-label', expired ? `Launch price ended ${dateLabel}` : `Launch price ends in ${hours} hours, ${minutes} minutes, and ${seconds} seconds`);
  };

  const update = () => {
    const remainingMs = endsAt - Date.now();
    const expired = remainingMs <= 0;
    document.documentElement.classList.toggle('launch-offer-expired', expired);

    priceLabels.forEach((el) => {
      el.textContent = expired ? TIME_MD_STANDARD_PRICE_LABEL : TIME_MD_LAUNCH_PRICE_LABEL;
    });

    launchOffers.forEach((el) => {
      el.setAttribute('aria-label', expired ? 'Soft launch price has ended. Standard one-time license price is $19.99.' : 'Soft launch price is $5 for 48 hours, normally $19.99.');
    });

    countdowns.forEach((node) => setCountdownText(node, remainingMs));

    if (expired && timer) {
      clearInterval(timer);
      timer = null;
    }
  };

  let timer = null;
  update();
  if (isLaunchOfferActive()) {
    timer = setInterval(update, 1000);
  }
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
  const analyticsSessionStorageKey = 'timemd_analytics_session_id';
  const landingPathStorageKey = 'timemd_landing_path';

  const analyticsSessionId = () => {
    try {
      let value = sessionStorage.getItem(analyticsSessionStorageKey);
      if (!value) {
        value = window.crypto?.randomUUID ? window.crypto.randomUUID() : `${Date.now()}-${Math.random().toString(16).slice(2)}`;
        sessionStorage.setItem(analyticsSessionStorageKey, value);
      }
      return value;
    } catch (_) {
      return '';
    }
  };

  const landingPath = () => {
    try {
      let value = sessionStorage.getItem(landingPathStorageKey);
      if (!value) {
        value = `${window.location.pathname}${window.location.search}`;
        sessionStorage.setItem(landingPathStorageKey, value);
      }
      return value;
    } catch (_) {
      return `${window.location.pathname}${window.location.search}`;
    }
  };

  const analyticsContext = () => {
    const params = new URLSearchParams(window.location.search);
    return {
      session_id: analyticsSessionId(),
      path: window.location.pathname,
      landing_path: landingPath(),
      referrer: document.referrer || '',
      utm_source: params.get('utm_source') || '',
      utm_medium: params.get('utm_medium') || '',
      utm_campaign: params.get('utm_campaign') || '',
      utm_term: params.get('utm_term') || '',
      utm_content: params.get('utm_content') || '',
    };
  };

  const withAnalyticsQuery = (href) => {
    try {
      const url = new URL(href, window.location.href);
      const context = analyticsContext();
      if (context.session_id) url.searchParams.set('as', context.session_id);
      ['utm_source', 'utm_medium', 'utm_campaign', 'utm_term', 'utm_content'].forEach((key) => {
        if (context[key]) url.searchParams.set(key, context[key]);
      });
      return url.toString();
    } catch (_) {
      return href;
    }
  };

  const trackAnalyticsEvent = (eventName, payload = {}) => {
    const body = JSON.stringify({
      event_name: eventName,
      ...payload,
      analytics: analyticsContext(),
    });

    if (navigator.sendBeacon) {
      const blob = new Blob([body], { type: 'application/json' });
      if (navigator.sendBeacon('/api/analytics', blob)) return;
    }

    fetch('/api/analytics', {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body,
      keepalive: true,
    }).catch(() => {});
  };

  const setStatus = (message, tone = 'neutral') => {
    statusElements.forEach((el) => {
      el.textContent = message;
      el.dataset.tone = tone;
    });
  };

  const startCheckout = async (endpoint, source, loadingMessage, funnel) => {
    setStatus(loadingMessage);
    trackAnalyticsEvent('checkout_cta_clicked', { funnel, source });
    try {
      const response = await fetch(endpoint, {
        method: 'POST',
        headers: { 'content-type': 'application/json' },
        body: JSON.stringify({ source, analytics: analyticsContext() }),
      });
      const payload = await response.json().catch(() => ({}));
      if (!response.ok || !payload.url) {
        throw new Error(payload.error || 'Checkout is temporarily unavailable.');
      }
      window.location.href = payload.url;
    } catch (error) {
      trackAnalyticsEvent('checkout_session_create_failed', { funnel, source, metadata: { message: error.message } });
      setStatus(`${error.message} Email cody@isolated.tech for purchase or trial help.`, 'error');
    }
  };

  if (window.location.pathname.endsWith('/cancel.html') || window.location.pathname.endsWith('cancel.html')) {
    trackAnalyticsEvent('checkout_cancel_page_view', { funnel: 'checkout', source: 'Stripe cancel page' });
  }

  downloadLinks.forEach((link) => {
    link.href = withAnalyticsQuery(TIME_MD_DOWNLOAD_URL);
    link.addEventListener('click', () => {
      trackAnalyticsEvent('download_cta_clicked', { funnel: 'trial_download', source: 'time.md marketing page' });
      setStatus('Opening the signed macOS ZIP from timemd.app. Unlock requires a free trial or paid license.');
    });
  });

  trialLinks.forEach((link) => {
    link.href = '/api/create-trial-checkout-session';
    link.addEventListener('click', (event) => {
      event.preventDefault();
      startCheckout('/api/create-trial-checkout-session', 'time.md marketing page', 'Opening Stripe Checkout for the free trial…', 'trial');
    });
  });

  licenseLinks.forEach((link) => {
    link.href = '/api/create-checkout-session';
    link.addEventListener('click', (event) => {
      event.preventDefault();
      startCheckout('/api/create-checkout-session', 'time.md marketing page', `Opening Stripe Checkout for the one-time ${currentLicensePriceLabel()} license…`, 'license');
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
