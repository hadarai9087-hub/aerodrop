import React, { useEffect, useState } from 'react';
import { AnimatePresence, motion } from 'framer-motion';
import { Check, ClipboardPaste, Send, X } from 'lucide-react';
import { DeviceTypeIcon } from './Icons.jsx';

export function TextComposerSheet({
  open,
  onClose,
  devices,
  selectedDeviceId,
  onSelectDevice,
  initialText = '',
  onSend
}) {
  const [text, setText] = useState(initialText);
  const [sending, setSending] = useState(false);
  const [sent, setSent] = useState(false);
  const [error, setError] = useState('');

  useEffect(() => {
    if (open) {
      setText(initialText || '');
      setSent(false);
      setError('');
    }
  }, [open, initialText]);

  useEffect(() => {
    if (!open) return;
    function onKey(e) {
      if (e.key === 'Escape') onClose();
    }
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [open, onClose]);

  const targetDevice = devices.find((d) => d.id === selectedDeviceId) || devices[0] || null;

  async function handlePaste() {
    try {
      const clip = await navigator.clipboard.readText();
      if (clip) setText(clip);
    } catch {
      setError('Clipboard access requires browser permission — paste directly in the box.');
    }
  }

  async function handleSubmit(e) {
    e.preventDefault();
    if (!targetDevice) {
      setError('Add a target device first.');
      return;
    }
    const trimmed = text.trim();
    if (!trimmed) {
      setError('Enter text or a URL to send.');
      return;
    }
    setError('');
    setSending(true);
    try {
      await onSend(targetDevice, trimmed);
      setSent(true);
      setTimeout(() => {
        onClose();
      }, 650);
    } catch (err) {
      setError(err.message || 'Failed to send.');
    } finally {
      setSending(false);
    }
  }

  return (
    <AnimatePresence>
      {open && (
        <motion.div
          className="fixed inset-0 z-50 flex items-end sm:items-center justify-center sm:p-4"
          initial={{ opacity: 0 }}
          animate={{ opacity: 1 }}
          exit={{ opacity: 0 }}
          transition={{ duration: 0.18 }}
        >
          <div
            className="fixed inset-0 bg-black/45 backdrop-blur-sm"
            onClick={onClose}
            aria-hidden="true"
          />
          <motion.div
            role="dialog"
            aria-modal="true"
            aria-labelledby="text-composer-title"
            initial={{ y: 28, opacity: 0, scale: 0.97 }}
            animate={{ y: 0, opacity: 1, scale: 1 }}
            exit={{ y: 24, opacity: 0, scale: 0.97 }}
            transition={{ type: 'spring', duration: 0.34, bounce: 0.12 }}
            className="relative z-10 w-full sm:max-w-md rounded-t-3xl sm:rounded-2xl bg-[var(--bg-elevated)] border border-[var(--hairline)] p-5 sm:p-6 safe-bottom"
            style={{ boxShadow: 'var(--shadow-float)' }}
          >
            <div className="sm:hidden w-9 h-1 rounded-full bg-[var(--hairline)] mx-auto mb-4" aria-hidden="true" />
            <div className="flex items-center justify-between gap-3">
              <h2 id="text-composer-title" className="text-[18px] font-semibold tracking-[-0.015em]">
                Send Text or Link
              </h2>
              <button
                type="button"
                onClick={onClose}
                aria-label="Close"
                className="pressable w-11 h-11 -mr-2 rounded-full flex items-center justify-center text-[var(--label-secondary)] hover:bg-[var(--bg-secondary)]"
              >
                <X className="w-5 h-5" />
              </button>
            </div>

            {devices.length > 0 && (
              <div className="mt-3 flex flex-wrap gap-2">
                {devices.map((dev) => {
                  const active = targetDevice?.id === dev.id;
                  return (
                    <button
                      key={dev.id}
                      type="button"
                      onClick={() => onSelectDevice(dev.id)}
                      className={`pressable min-h-[38px] px-3 py-1.5 rounded-full text-[13px] font-medium flex items-center gap-1.5 border ${
                        active
                          ? 'bg-[var(--accent-soft)] text-[var(--accent)] border-[var(--accent)]'
                          : 'bg-[var(--bg-secondary)] text-[var(--label-primary)] border-transparent'
                      }`}
                    >
                      <DeviceTypeIcon type={dev.type} className="w-3.5 h-3.5" />
                      <span dir="auto" className="max-w-[140px] truncate">{dev.name}</span>
                    </button>
                  );
                })}
              </div>
            )}

            <form onSubmit={handleSubmit} className="mt-4 space-y-3.5">
              <div>
                <label htmlFor="compose-text-area" className="sr-only">
                  Message or URL
                </label>
                <textarea
                  id="compose-text-area"
                  rows={4}
                  autoFocus
                  dir="auto"
                  placeholder="Paste a URL, code snippet, or note…"
                  value={text}
                  onChange={(e) => setText(e.target.value)}
                  className="w-full rounded-xl bg-[var(--bg-secondary)] border border-transparent focus:outline-none focus:border-[var(--accent)] focus:ring-2 focus:ring-[var(--accent-soft)] focus:bg-[var(--bg-elevated)] p-3.5 text-[16px] leading-relaxed text-[var(--label-primary)] placeholder:text-[var(--label-secondary)] resize-none transition-colors"
                />
              </div>

              {error && (
                <p role="alert" className="text-[13px] font-medium text-[var(--danger)]">
                  {error}
                </p>
              )}

              <div className="flex items-center justify-between gap-3 pt-1">
                <button
                  type="button"
                  onClick={handlePaste}
                  className="pressable min-h-[44px] px-3.5 rounded-xl bg-[var(--bg-secondary)] text-[14px] font-medium text-[var(--label-primary)] flex items-center gap-2"
                >
                  <ClipboardPaste className="w-4 h-4" />
                  Paste
                </button>
                <button
                  type="submit"
                  disabled={sending || sent || !targetDevice}
                  className="pressable min-h-[44px] px-5 rounded-xl bg-[var(--accent)] hover:bg-[var(--accent-hover)] disabled:opacity-50 text-white text-[15px] font-semibold flex items-center gap-2"
                >
                  {sent ? (
                    <>
                      <Check className="w-4 h-4" />
                      Sent
                    </>
                  ) : (
                    <>
                      <Send className="w-4 h-4" />
                      {sending ? 'Sending…' : 'Send'}
                    </>
                  )}
                </button>
              </div>
            </form>
          </motion.div>
        </motion.div>
      )}
    </AnimatePresence>
  );
}
