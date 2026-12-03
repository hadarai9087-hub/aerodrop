const THEME_KEY = 'aerodrop_theme';
const LANG_KEY = 'aerodrop_lang';

export function getSavedTheme() {
  try {
    const saved = localStorage.getItem(THEME_KEY);
    if (saved === 'light' || saved === 'dark') return saved;
  } catch {
    // ignore storage restrictions
  }
  return '';
}

export function resolveEffectiveTheme(explicit = '') {
  if (explicit === 'light' || explicit === 'dark') return explicit;
  const saved = getSavedTheme();
  if (saved) return saved;
  if (typeof window !== 'undefined' && window.matchMedia?.('(prefers-color-scheme: dark)').matches) {
    return 'dark';
  }
  return 'light';
}

export function applyTheme(theme, persist = false) {
  const next = theme === 'dark' ? 'dark' : 'light';
  if (typeof document !== 'undefined') {
    document.documentElement.dataset.theme = next;
    document.documentElement.style.colorScheme = next;
    const metas = document.querySelectorAll('meta[name="theme-color"]');
    metas.forEach((meta) => {
      meta.setAttribute('content', next === 'dark' ? '#000000' : '#F5F5F7');
    });
  }
  if (persist) {
    try {
      localStorage.setItem(THEME_KEY, next);
    } catch {
      // ignore storage errors
    }
  }
  return next;
}

export function getInitialLang() {
  try {
    const saved = localStorage.getItem(LANG_KEY);
    if (saved === 'he' || saved === 'en') return saved;
  } catch {
    // ignore storage errors
  }
  if (typeof navigator !== 'undefined' && String(navigator.language || '').toLowerCase().startsWith('he')) {
    return 'he';
  }
  return 'en';
}

export function applyLang(lang, persist = false) {
  const next = lang === 'he' ? 'he' : 'en';
  if (typeof document !== 'undefined') {
    document.documentElement.lang = next;
    document.documentElement.dir = next === 'he' ? 'rtl' : 'ltr';
  }
  if (persist) {
    try {
      localStorage.setItem(LANG_KEY, next);
    } catch {
      // ignore storage errors
    }
  }
  return next;
}
