/* ═══════════════════════════════════════════════
   time.md marketing interactions
   Download links point to the signed release; trial and license CTAs create Stripe Checkout sessions through Cloudflare Pages Functions.
   ═══════════════════════════════════════════════ */

const TIME_MD_DOWNLOAD_URL = 'https://github.com/codybontecou/time.md/releases/download/v2.5.0/time.md-v2.5.0-macOS.zip';
const prefersReducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;

// Scroll reveal with IntersectionObserver
const revealElements = document.querySelectorAll(
  '.feature-card, .step-card, .privacy-card, .usecase-card, .interface-point, .interface-showcase, .screenshot-card, .portal-panel, .checkout-card, .portal-step, .faq-item'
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
      setStatus('Opening the signed macOS ZIP from GitHub Releases. Unlock requires a free trial or paid license.');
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
