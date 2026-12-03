import React, { useEffect, useState } from 'react';
import { motion } from 'framer-motion';
import { Eye, EyeOff, Lock, Moon, Server, Sun } from 'lucide-react';
import { AeroDropMark } from './Icons.jsx';
import { RadarBackground } from './RadarBackground.jsx';
import { hasEnvBaseUrl, saveCustomBaseUrl } from '../lib/api.js';

export function VaultLockScreen({
  baseUrl,
  theme,
  t,
  onToggleTheme,
  onToggleLang,
  onChangeBaseUrl,
  onUnlock
}) {
  const [passcode, setPasscode] = useState('');
  const [showPasscode, setShowPasscode] = useState(false);
  const [showServerConfig, setShowServerConfig] = useState(!baseUrl);
  const [serverInput, setServerInput] = useState(baseUrl || '');
  const [submitting, setSubmitting] = useState(false);
  const [error, setError] = useState('');
  const [retryCountdown, setRetryCountdown] = useState(0);

  useEffect(() => {
    if (retryCountdown <= 0) return;
    const id = setInterval(() => {
      setRetryCountdown((prev) => (prev <= 1 ? 0 : prev - 1));
    }, 1000);
    return () => clearInterval(id);
  }, [retryCountdown]);

  async function handleSubmit(e) {
    e.preventDefault();
    setError('');

    const targetUrl = (showServerConfig ? saveCustomBaseUrl(serverInput) : baseUrl) || baseUrl;
    if (showServerConfig) {
      onChangeBaseUrl(targetUrl);
    }

    if (!targetUrl) {
      setShowServerConfig(true);
      setError(t('errServerUrl'));
      return;
    }

    if (!passcode) {
      setError(t('errPasscodeRequired'));
      return;
    }

    setSubmitting(true);
    try {
      await onUnlock(targetUrl, passcode);
    } catch (err) {
      if (err.status === 429 && err.retryAfterSeconds > 0) {
        setRetryCountdown(err.retryAfterSeconds);
      }
      setError(err.message || t('errUnlockFailed'));
    } finally {
      setSubmitting(false);
    }
  }

  const envConfigured = hasEnvBaseUrl();

  return (
    <main className="relative min-h-dvh flex flex-col items-center justify-center px-5 py-10 safe-top safe-bottom overflow-hidden">
      <RadarBackground active={false} />

      <div className="fixed top-4 end-4 z-20 safe-top flex items-center gap-1.5 rounded-xl liquid-glass p-1" style={{ boxShadow: 'var(--shadow-card)' }}>
        <button
          type="button"
          onClick={onToggleLang}
          aria-label={t('switchLangLabel')}
          className="pressable min-w-[38px] h-9 px-2.5 rounded-lg text-[12.5px] font-semibold text-[var(--label-primary)] hover:bg-[var(--bg-secondary)]"
        >
          {t('langShort')}
        </button>
        <button
          type="button"
          onClick={onToggleTheme}
          aria-label={theme === 'dark' ? t('switchToLight') : t('switchToDark')}
          title={theme === 'dark' ? t('switchToLight') : t('switchToDark')}
          className="pressable w-9 h-9 rounded-lg flex items-center justify-center text-[var(--label-primary)] hover:bg-[var(--bg-secondary)]"
        >
          {theme === 'dark' ? <Sun className="w-4 h-4" /> : <Moon className="w-4 h-4" />}
        </button>
      </div>

      <motion.section
        initial={{ opacity: 0, y: 10, scale: 0.98 }}
        animate={{ opacity: 1, y: 0, scale: 1 }}
        transition={{ duration: 0.28, ease: [0.23, 1, 0.32, 1] }}
        aria-label={t('lockAriaLabel')}
        className="relative z-10 w-full max-w-[380px] rounded-2xl bg-[var(--bg-elevated)] border border-[var(--hairline)] p-7 sm:p-8"
        style={{ boxShadow: 'var(--shadow-card)' }}
      >
        <div className="flex flex-col items-center text-center">
          <div className="w-14 h-14 rounded-2xl bg-[var(--accent-soft)] text-[var(--accent)] flex items-center justify-center mb-4">
            <AeroDropMark className="w-8 h-8" />
          </div>
          <h1 className="text-[24px] font-semibold tracking-[-0.02em] text-[var(--label-primary)]">
            {t('lockTitle')}
          </h1>
          <p className="mt-1.5 text-[15px] leading-snug text-[var(--label-secondary)]">
            {t('lockSubtitle')}
          </p>
        </div>

        <form onSubmit={handleSubmit} className="mt-6 space-y-4">
          {showServerConfig && (
            <div>
              <label
                htmlFor="server-url-input"
                className="block text-[13px] font-medium text-[var(--label-secondary)] mb-1.5"
              >
                {t('serverUrlLabel')}
              </label>
              <div className="relative flex items-center">
                <Server
                  className="w-4 h-4 text-[var(--label-secondary)] absolute start-3.5 pointer-events-none"
                  aria-hidden="true"
                />
                <input
                  id="server-url-input"
                  type="url"
                  dir="ltr"
                  inputMode="url"
                  autoCapitalize="none"
                  autoCorrect="off"
                  spellCheck={false}
                  placeholder="https://drop.example.com"
                  value={serverInput}
                  onChange={(e) => setServerInput(e.target.value)}
                  className="w-full min-h-[46px] ps-10 pe-3.5 rounded-xl bg-[var(--bg-secondary)] border border-transparent focus:outline-none focus:border-[var(--accent)] focus:ring-2 focus:ring-[var(--accent-soft)] focus:bg-[var(--bg-elevated)] text-[16px] text-[var(--label-primary)] placeholder:text-[var(--label-secondary)] transition-colors"
                />
              </div>
            </div>
          )}

          <div>
            <label
              htmlFor="vault-passcode-input"
              className="block text-[13px] font-medium text-[var(--label-secondary)] mb-1.5"
            >
              {t('vaultPasscodeLabel')}
            </label>
            <div className="relative flex items-center">
              <Lock
                className="w-4 h-4 text-[var(--label-secondary)] absolute start-3.5 pointer-events-none"
                aria-hidden="true"
              />
              <input
                id="vault-passcode-input"
                type={showPasscode ? 'text' : 'password'}
                dir="ltr"
                autoComplete="current-password"
                autoFocus
                placeholder={t('passcodePlaceholder')}
                value={passcode}
                onChange={(e) => setPasscode(e.target.value)}
                className="w-full min-h-[46px] ps-10 pe-12 rounded-xl bg-[var(--bg-secondary)] border border-transparent focus:outline-none focus:border-[var(--accent)] focus:ring-2 focus:ring-[var(--accent-soft)] focus:bg-[var(--bg-elevated)] text-[16px] text-[var(--label-primary)] placeholder:text-[var(--label-secondary)] transition-colors"
              />
              <button
                type="button"
                onClick={() => setShowPasscode((v) => !v)}
                aria-label={showPasscode ? t('hidePasscode') : t('showPasscode')}
                className="pressable absolute end-1 w-10 h-10 rounded-lg flex items-center justify-center text-[var(--label-secondary)] hover:text-[var(--label-primary)]"
              >
                {showPasscode ? <EyeOff className="w-4 h-4" /> : <Eye className="w-4 h-4" />}
              </button>
            </div>
          </div>

          {error && (
            <div
              role="alert"
              className="rounded-xl px-3.5 py-2.5 text-[14px] font-medium bg-[var(--danger-soft)] text-[var(--danger)]"
            >
              {error}
              {retryCountdown > 0 ? ` (${retryCountdown}s)` : ''}
            </div>
          )}

          <button
            type="submit"
            disabled={submitting || retryCountdown > 0}
            className="pressable w-full min-h-[46px] rounded-xl bg-[var(--accent)] hover:bg-[var(--accent-hover)] disabled:opacity-50 text-white font-semibold text-[16px] flex items-center justify-center"
          >
            {submitting ? t('unlocking') : t('unlockButton')}
          </button>
        </form>

        {!envConfigured && (
          <div className="mt-4 text-center">
            <button
              type="button"
              onClick={() => setShowServerConfig((v) => !v)}
              className="text-[13px] font-medium text-[var(--label-secondary)] hover:text-[var(--label-primary)] py-1.5 px-2"
            >
              {showServerConfig ? t('hideServerAddr') : t('changeServerAddr')}
            </button>
          </div>
        )}
      </motion.section>
    </main>
  );
}
