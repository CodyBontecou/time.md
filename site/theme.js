/* ═══════════════════════════════════════════════
   time.md theme preference + screenshot assets
   ═══════════════════════════════════════════════ */

(() => {
  const STORAGE_KEY = 'timemd-theme';
  const THEMES = ['system', 'light', 'dark'];
  const darkMedia = window.matchMedia('(prefers-color-scheme: dark)');
  const root = document.documentElement;

  const icons = {
    system: '<svg viewBox="0 0 24 24" aria-hidden="true"><rect x="4" y="5" width="16" height="11" rx="2"></rect><path d="M9 20h6"></path><path d="M12 16v4"></path></svg>',
    light: '<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="4"></circle><path d="M12 2v2"></path><path d="M12 20v2"></path><path d="m4.93 4.93 1.41 1.41"></path><path d="m17.66 17.66 1.41 1.41"></path><path d="M2 12h2"></path><path d="M20 12h2"></path><path d="m6.34 17.66-1.41 1.41"></path><path d="m19.07 4.93-1.41 1.41"></path></svg>',
    dark: '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M20 14.2A7.8 7.8 0 0 1 9.8 4a8.2 8.2 0 1 0 10.2 10.2Z"></path></svg>',
  };

  const labels = {
    system: 'System',
    light: 'Light',
    dark: 'Dark',
  };

  const normalizeTheme = (theme) => (THEMES.includes(theme) ? theme : 'system');

  const getThemePreference = () => {
    try {
      return normalizeTheme(localStorage.getItem(STORAGE_KEY));
    } catch (_) {
      return 'system';
    }
  };

  const applyThemePreference = () => {
    const preference = getThemePreference();
    const resolved = preference === 'system' ? (darkMedia.matches ? 'dark' : 'light') : preference;

    root.dataset.themePreference = preference;
    root.dataset.resolvedTheme = resolved;

    if (preference === 'system') {
      root.removeAttribute('data-theme');
      root.style.colorScheme = '';
    } else {
      root.dataset.theme = preference;
      root.style.colorScheme = preference;
    }
  };

  const storeThemePreference = (theme) => {
    const preference = normalizeTheme(theme);
    try {
      localStorage.setItem(STORAGE_KEY, preference);
    } catch (_) {}
    applyThemePreference();
    syncThemeToggle();
    syncScreenshotThemes();
  };

  const ready = (callback) => {
    if (document.readyState === 'loading') {
      document.addEventListener('DOMContentLoaded', callback, { once: true });
    } else {
      callback();
    }
  };

  const buildThemeToggle = (extraClass) => {
    const toggle = document.createElement('div');
    toggle.className = `theme-toggle ${extraClass}`.trim();
    toggle.dataset.themeToggle = '';
    toggle.setAttribute('role', 'group');
    toggle.setAttribute('aria-label', 'Theme');

    THEMES.forEach((theme) => {
      const button = document.createElement('button');
      button.type = 'button';
      button.dataset.themeOption = theme;
      button.innerHTML = icons[theme];
      button.title = `${labels[theme]} theme`;
      button.setAttribute('aria-label', `${labels[theme]} theme`);
      button.addEventListener('click', () => storeThemePreference(theme));
      toggle.appendChild(button);
    });

    return toggle;
  };

  const createThemeToggles = () => {
    const navInner = document.querySelector('.nav-inner');
    if (navInner && !navInner.querySelector('[data-theme-toggle]')) {
      const navToggle = buildThemeToggle('nav-theme-toggle');
      const cta = navInner.querySelector('.nav-cta');
      let actions = navInner.querySelector('.nav-actions');

      if (!actions) {
        actions = document.createElement('div');
        actions.className = 'nav-actions';
        if (cta) {
          navInner.insertBefore(actions, cta);
          actions.appendChild(cta);
        } else {
          navInner.appendChild(actions);
        }
      }

      actions.appendChild(navToggle);
    }

    const footerRight = document.querySelector('.footer-right');
    if (footerRight && !footerRight.querySelector('[data-theme-toggle]')) {
      footerRight.appendChild(buildThemeToggle('footer-theme-toggle'));
    }
  };

  function syncThemeToggle() {
    const preference = getThemePreference();
    document.querySelectorAll('[data-theme-option]').forEach((button) => {
      const isActive = button.dataset.themeOption === preference;
      button.setAttribute('aria-pressed', String(isActive));
    });
  }

  function syncScreenshotThemes() {
    const preference = getThemePreference();

    document.querySelectorAll('picture').forEach((picture) => {
      const source = Array.from(picture.querySelectorAll('source')).find((candidate) => (
        (candidate.media || '').includes('prefers-color-scheme: dark') || candidate.dataset.themeSource === 'dark'
      ));
      const image = picture.querySelector('img');
      if (!source || !image) return;

      if (!source.dataset.systemMedia) source.dataset.systemMedia = source.media || '(prefers-color-scheme: dark)';
      if (!source.dataset.darkSrcset) source.dataset.darkSrcset = source.getAttribute('srcset') || '';
      if (!image.dataset.lightSrc) image.dataset.lightSrc = image.getAttribute('src') || '';
      source.dataset.themeSource = 'dark';

      if (preference === 'dark') {
        source.media = 'all';
        if (source.dataset.darkSrcset) source.srcset = source.dataset.darkSrcset;
      } else if (preference === 'light') {
        source.media = 'not all';
        if (image.dataset.lightSrc) image.src = image.dataset.lightSrc;
      } else {
        source.media = source.dataset.systemMedia;
        if (image.dataset.lightSrc) image.src = image.dataset.lightSrc;
      }
    });
  }

  applyThemePreference();

  ready(() => {
    createThemeToggles();
    syncThemeToggle();
    syncScreenshotThemes();
  });

  const handleSystemThemeChange = () => {
    applyThemePreference();
    syncScreenshotThemes();
  };

  if (darkMedia.addEventListener) {
    darkMedia.addEventListener('change', handleSystemThemeChange);
  } else if (darkMedia.addListener) {
    darkMedia.addListener(handleSystemThemeChange);
  }
})();
