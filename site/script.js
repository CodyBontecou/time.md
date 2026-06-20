/* ═══════════════════════════════════════════════
   time.md — Static marketing interactions
   No CTA calls static /api endpoints. Conversion links are real anchors.
   ═══════════════════════════════════════════════ */

const TIME_MD_DOWNLOAD_URL = 'https://github.com/codybontecou/time.md/releases/download/v2.5.0/time.md-v2.5.0-macOS.zip';
const TIME_MD_LICENSE_MAILTO = 'mailto:cody@isolated.tech?subject=time.md%20license%20request&body=I%20want%20to%20buy%20a%20time.md%20macOS%20desktop%20license.%0A%0AMy%20email%20for%20the%20license:%20';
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
    nav.style.borderBottomColor = window.scrollY > 100 ? 'rgba(0,0,0,0.18)' : '';
  }, { passive: true });
}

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

// Static conversion links. These remain normal anchors if JavaScript is disabled.
(() => {
  const downloadLinks = document.querySelectorAll('[data-download-button]');
  const licenseLinks = document.querySelectorAll('[data-license-button]');
  const statusElements = document.querySelectorAll('[data-checkout-status]');

  const setStatus = (message, tone = 'neutral') => {
    statusElements.forEach((el) => {
      el.textContent = message;
      el.dataset.tone = tone;
    });
  };

  downloadLinks.forEach((link) => {
    link.href = TIME_MD_DOWNLOAD_URL;
    link.addEventListener('click', () => {
      setStatus('Opening the signed v2.5.0 macOS ZIP from GitHub Releases. No static API endpoint involved.');
    });
  });

  licenseLinks.forEach((link) => {
    link.href = TIME_MD_LICENSE_MAILTO;
    link.addEventListener('click', () => {
      setStatus('Opening email for license purchase/support. This avoids the unavailable static checkout API.', 'neutral');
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
