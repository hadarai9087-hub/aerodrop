import React, { useEffect, useState } from 'react';
import { motion } from 'framer-motion';
import { Eye, EyeOff, Lock, Server } from 'lucide-react';
import { AeroDropMark } from './Icons.jsx';
import { hasEnvBaseUrl, saveCustomBaseUrl } from '../lib/api.js';

export function VaultLockScreen({ baseUrl, onChangeBaseUrl, onUnlock }) {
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
      setError('Enter your AeroDrop server URL first.');
      return;
    }

    if (!passcode) {
      setError('Enter your vault passcode.');
      return;
    }

    setSubmitting(true);
    try {
      await onUnlock(targetUrl, passcode);
    } catch (err) {
      if (err.status === 429 && err.retryAfterSeconds > 0) {
        setRetryCountdown(err.retryAfterSeconds);
      }
      setError(err.message || 'Unable to unlock vault.');
    } finally {
      setSubmitting(false);
    }
  }

  const envConfigured = hasEnvBaseUrl();

  return (
    <main className="min-h-dvh flex flex-col items-center justify-center px-5 py-10 safe-top safe-bottom">
      <motion.section
        initial={{ opacity: 0, y: 10, scale: 0.98 }}
        animate={{ opacity: 1, y: 0, scale: 1 }}
        transition={{ duration: 0.28, ease: [0.23, 1, 0.32, 1] }}
        aria-label="Unlock AeroDrop Vault"
        className="w-full max-w-[380px] rounded-2xl bg-[var(--bg-elevated)] border border-[var(--hairline)] p-7 sm:p-8"
        style={{ boxShadow: 'var(--shadow-card)' }}
      >
        <div className="flex flex-col items-center text-center">
          <div className="w-14 h-14 rounded-2xl bg-[var(--accent-soft)] text-[var(--accent)] flex items-center justify-center mb-4">
            <AeroDropMark className="w-8 h-8" />
          </div>
          <h1 className="text-[24px] font-semibold tracking-[-0.02em] text-[var(--label-primary)]">
            AeroDrop
          </h1>
          <p className="mt-1.5 text-[15px] leading-snug text-[var(--label-secondary)]">
            Enter your vault passcode to send files across your devices.
          </p>
        </div>

        <form onSubmit={handleSubmit} className="mt-6 space-y-4">
          {showServerConfig && (
            <div>
              <label
                htmlFor="server-url-input"
                className="block text-[13px] font-medium text-[var(--label-secondary)] mb-1.5"
              >
                Server URL
              </label>
              <div className="relative flex items-center">
                <Server
                  className="w-4 h-4 text-[var(--label-secondary)] absolute left-3.5 pointer-events-none"
                  aria-hidden="true"
                />
                <input
                  id="server-url-input"
                  type="url"
                  inputMode="url"
                  autoCapitalize="none"
                  autoCorrect="off"
                  spellCheck={false}
                  placeholder="https://drop.example.com"
                  value={serverInput}
                  onChange={(e) => setServerInput(e.target.value)}
                  className="w-full min-h-[46px] pl-10 pr-3.5 rounded-xl bg-[var(--bg-secondary)] border border-transparent focus:outline-none focus:border-[var(--accent)] focus:ring-2 focus:ring-[var(--accent-soft)] focus:bg-[var(--bg-elevated)] text-[16px] text-[var(--label-primary)] placeholder:text-[var(--label-secondary)] transition-colors"
                />
              </div>
            </div>
          )}

          <div>
            <label
              htmlFor="vault-passcode-input"
              className="block text-[13px] font-medium text-[var(--label-secondary)] mb-1.5"
            >
              Vault Passcode
            </label>
            <div className="relative flex items-center">
              <Lock
                className="w-4 h-4 text-[var(--label-secondary)] absolute left-3.5 pointer-events-none"
                aria-hidden="true"
              />
              <input
                id="vault-passcode-input"
                type={showPasscode ? 'text' : 'password'}
                autoComplete="current-password"
                autoFocus
                placeholder="Passcode"
                value={passcode}
                onChange={(e) => setPasscode(e.target.value)}
                className="w-full min-h-[46px] pl-10 pr-12 rounded-xl bg-[var(--bg-secondary)] border border-transparent focus:outline-none focus:border-[var(--accent)] focus:ring-2 focus:ring-[var(--accent-soft)] focus:bg-[var(--bg-elevated)] text-[16px] text-[var(--label-primary)] placeholder:text-[var(--label-secondary)] transition-colors"
              />
              <button
                type="button"
                onClick={() => setShowPasscode((v) => !v)}
                aria-label={showPasscode ? 'Hide passcode' : 'Show passcode'}
                className="pressable absolute right-1 w-10 h-10 rounded-lg flex items-center justify-center text-[var(--label-secondary)] hover:text-[var(--label-primary)]"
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
            {submitting ? 'Unlocking…' : 'Unlock Vault'}
          </button>
        </form>

        {!envConfigured && (
          <div className="mt-4 text-center">
            <button
              type="button"
              onClick={() => setShowServerConfig((v) => !v)}
              className="text-[13px] font-medium text-[var(--label-secondary)] hover:text-[var(--label-primary)] py-1.5 px-2"
            >
              {showServerConfig ? 'Hide server address' : 'Change server address'}
            </button>
          </div>
        )}
      </motion.section>
    </main>
  );
}
