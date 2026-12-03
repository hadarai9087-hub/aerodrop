import React, { useEffect, useRef, useState } from 'react';
import { AnimatePresence, motion } from 'framer-motion';
import { Check, Copy, ExternalLink, Pencil, Plus, Settings2, Terminal, Trash2, X } from 'lucide-react';
import { DEVICE_TYPE_OPTIONS, DeviceTypeIcon } from './Icons.jsx';
import { getClientRepo } from '../lib/api.js';

const IOS_SHORTCUT_TEMPLATE_URL = (import.meta.env.VITE_IOS_SHORTCUT_URL || '').trim();

function CopyInfoRow({ label, value, ariaLabel, isCopied, onCopy, t }) {
  return (
    <div className="flex items-center justify-between gap-2 rounded-lg bg-[var(--bg-elevated)] border border-[var(--hairline)] px-2.5 py-2">
      <div className="min-w-0">
        <div className="text-[10.5px] font-semibold uppercase tracking-wider text-[var(--label-secondary)]">
          {label}
        </div>
        <div dir="ltr" className="text-[12px] font-mono text-[var(--label-primary)] truncate">
          {value}
        </div>
      </div>
      <button
        type="button"
        onClick={onCopy}
        aria-label={ariaLabel}
        className="pressable min-h-[32px] px-2.5 rounded-md bg-[var(--bg-secondary)] text-[12px] font-medium text-[var(--label-primary)] inline-flex items-center gap-1 shrink-0"
      >
        {isCopied ? (
          <>
            <Check className="w-3.5 h-3.5 text-[var(--success)]" />
            {t('copied')}
          </>
        ) : (
          <>
            <Copy className="w-3 h-3" />
            {t('copy')}
          </>
        )}
      </button>
    </div>
  );
}

function psQuote(value) {
  return `'${String(value ?? '').replace(/'/g, "''")}'`;
}

function shQuote(value) {
  return `'${String(value ?? '').replace(/'/g, "'\\''")}'`;
}

function getDefaultSetupTab(deviceType) {
  if (deviceType === 'mac') return 'mac';
  if (deviceType === 'iphone' || deviceType === 'ipad') return 'ntfy';
  return 'powershell';
}

function buildSetupData({ device, baseUrl, apiKey }) {
  const cleanServerUrl = (baseUrl || 'https://drop.example.com').replace(/\/+$/, '');
  const webOrigin =
    typeof window !== 'undefined' && window.location?.origin
      ? window.location.origin
      : 'https://your-webapp.example.com';
  const hasRealKey = Boolean(apiKey);
  const resolvedApiKey = apiKey || 'REPLACE_WITH_YOUR_API_KEY';
  const repo = getClientRepo();
  const archiveUrl = `https://github.com/${repo}/archive/refs/heads/main.zip`;
  const isCustomRepo = repo && repo !== 'hadarai9087-hub/aerodrop';

  const psUrl = `https://raw.githubusercontent.com/${repo}/main/client/install-windows.ps1`;
  const psCommand =
    `[Net.ServicePointManager]::SecurityProtocol='Tls12'; ` +
    `& ([scriptblock]::Create((irm ${psQuote(psUrl)}))) ` +
    `-ServerUrl ${psQuote(cleanServerUrl)} ` +
    `-WebAppUrl ${psQuote(webOrigin)} ` +
    `-ApiKey ${psQuote(resolvedApiKey)} ` +
    `-Topic ${psQuote(device.topic)} ` +
    `-DeviceName ${psQuote(device.name)}` +
    (isCustomRepo ? ` -RepoArchiveUrl ${psQuote(archiveUrl)}` : '');

  const macUrl = `https://raw.githubusercontent.com/${repo}/main/client/install-mac.sh`;
  const macCommand =
    `curl -fsSL ${shQuote(macUrl)} | bash -s -- ` +
    `--server ${shQuote(cleanServerUrl)} ` +
    `--web ${shQuote(webOrigin)} ` +
    `--key ${shQuote(resolvedApiKey)} ` +
    `--topic ${shQuote(device.topic)} ` +
    `--name ${shQuote(device.name)}` +
    (isCustomRepo ? ` --repo-archive ${shQuote(archiveUrl)}` : '');

  const configJson = JSON.stringify(
    {
      ServerUrl: cleanServerUrl,
      WebAppUrl: webOrigin,
      ApiKey: resolvedApiKey,
      Topic: device.topic,
      DeviceName: device.name,
      SaveDirectory: '',
      AskEveryTime: false,
      AutoCopyText: false,
      Language: 'en'
    },
    null,
    2
  );

  return {
    serverUrl: cleanServerUrl,
    hasRealKey,
    psCommand,
    macCommand,
    configJson
  };
}

export function DeviceManagerSheet({
  open,
  onClose,
  baseUrl,
  apiKey = '',
  t,
  devices,
  onCreate,
  onUpdate,
  onDelete
}) {
  const [name, setName] = useState('');
  const [type, setType] = useState('windows');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [editingId, setEditingId] = useState('');
  const [editName, setEditName] = useState('');
  const [editType, setEditType] = useState('windows');
  const [confirmDeleteId, setConfirmDeleteId] = useState('');
  const [setupDeviceId, setSetupDeviceId] = useState('');
  const [setupTab, setSetupTab] = useState('powershell');
  const [copiedKey, setCopiedKey] = useState('');
  const copyTimerRef = useRef(null);

  useEffect(() => {
    if (!open) {
      setEditingId('');
      setConfirmDeleteId('');
      setSetupDeviceId('');
      setError('');
    }
  }, [open]);

  useEffect(() => {
    return () => {
      if (copyTimerRef.current) clearTimeout(copyTimerRef.current);
    };
  }, []);

  useEffect(() => {
    if (!open) return;
    function onKey(e) {
      if (e.key === 'Escape') onClose();
    }
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [open, onClose]);

  function openSetupCard(device) {
    setEditingId('');
    setConfirmDeleteId('');
    setSetupDeviceId(device.id);
    setSetupTab(getDefaultSetupTab(device.type));
  }

  function toggleSetupCard(device) {
    if (setupDeviceId === device.id) {
      setSetupDeviceId('');
    } else {
      openSetupCard(device);
    }
  }

  async function handleAdd(e) {
    e.preventDefault();
    const clean = name.trim();
    if (!clean) {
      setError(t('errEnterDeviceName'));
      return;
    }
    setError('');
    setBusy(true);
    try {
      const created = await onCreate({ name: clean, type });
      setName('');
      if (created?.id) {
        openSetupCard(created);
      }
    } catch (err) {
      setError(err.message || t('errCreateDevice'));
    } finally {
      setBusy(false);
    }
  }

  function startEdit(device) {
    setConfirmDeleteId('');
    setSetupDeviceId('');
    setEditingId(device.id);
    setEditName(device.name);
    setEditType(device.type);
    setError('');
  }

  async function saveEdit(id) {
    const clean = editName.trim();
    if (!clean) {
      setError(t('errDeviceNameEmpty'));
      return;
    }
    setError('');
    setBusy(true);
    try {
      await onUpdate(id, { name: clean, type: editType });
      setEditingId('');
    } catch (err) {
      setError(err.message || t('errUpdateDevice'));
    } finally {
      setBusy(false);
    }
  }

  async function handleDelete(id) {
    setError('');
    setBusy(true);
    try {
      await onDelete(id);
      setConfirmDeleteId('');
      if (setupDeviceId === id) setSetupDeviceId('');
    } catch (err) {
      setError(err.message || t('errDeleteDevice'));
    } finally {
      setBusy(false);
    }
  }

  async function copyValue(key, value) {
    let copied = false;
    try {
      if (navigator.clipboard?.writeText) {
        await navigator.clipboard.writeText(value);
        copied = true;
      }
    } catch {
      copied = false;
    }

    if (!copied) {
      try {
        const ta = document.createElement('textarea');
        ta.value = value;
        ta.setAttribute('readonly', '');
        ta.style.position = 'fixed';
        ta.style.opacity = '0';
        document.body.appendChild(ta);
        ta.select();
        copied = document.execCommand('copy');
        document.body.removeChild(ta);
      } catch {
        copied = false;
      }
    }

    if (copied) {
      setCopiedKey(key);
      if (copyTimerRef.current) clearTimeout(copyTimerRef.current);
      copyTimerRef.current = setTimeout(() => setCopiedKey(''), 1500);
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
            aria-labelledby="device-manager-title"
            initial={{ y: 32, opacity: 0, scale: 0.97 }}
            animate={{ y: 0, opacity: 1, scale: 1 }}
            exit={{ y: 24, opacity: 0, scale: 0.97 }}
            transition={{ type: 'spring', duration: 0.35, bounce: 0.12 }}
            className="relative z-10 w-full sm:max-w-lg max-h-[88dvh] flex flex-col rounded-t-3xl sm:rounded-2xl bg-[var(--bg-elevated)] border border-[var(--hairline)] safe-bottom"
            style={{ boxShadow: 'var(--shadow-float)' }}
          >
            <div className="px-5 pt-4 pb-3 border-b border-[var(--hairline)]">
              <div className="sm:hidden w-9 h-1 rounded-full bg-[var(--hairline)] mx-auto mb-3" aria-hidden="true" />
              <div className="flex items-center justify-between">
                <h2 id="device-manager-title" className="text-[19px] font-semibold tracking-[-0.015em]">
                  {t('devicesTitle')}
                </h2>
                <button
                  type="button"
                  onClick={onClose}
                  aria-label={t('closeDevicesAria')}
                  className="pressable w-11 h-11 -me-2 rounded-full flex items-center justify-center text-[var(--label-secondary)] hover:bg-[var(--bg-secondary)]"
                >
                  <X className="w-5 h-5" />
                </button>
              </div>
            </div>

            <div className="p-5 overflow-y-auto space-y-5">
              <form onSubmit={handleAdd} className="space-y-3">
                <div className="flex gap-2">
                  <label htmlFor="new-device-name" className="sr-only">
                    {t('newDeviceNameSr')}
                  </label>
                  <input
                    id="new-device-name"
                    type="text"
                    dir="auto"
                    maxLength={64}
                    placeholder={t('addDevicePlaceholder')}
                    value={name}
                    onChange={(e) => setName(e.target.value)}
                    className="flex-1 min-h-[44px] px-3.5 rounded-xl bg-[var(--bg-secondary)] border border-transparent focus:outline-none focus:border-[var(--accent)] focus:ring-2 focus:ring-[var(--accent-soft)] focus:bg-[var(--bg-elevated)] text-[16px] text-[var(--label-primary)] placeholder:text-[var(--label-secondary)]"
                  />
                  <button
                    type="submit"
                    disabled={busy}
                    className="pressable min-h-[44px] px-4 rounded-xl bg-[var(--accent)] hover:bg-[var(--accent-hover)] disabled:opacity-50 text-white font-semibold text-[15px] flex items-center gap-1.5"
                  >
                    <Plus className="w-4 h-4" />
                    {t('addBtn')}
                  </button>
                </div>

                <div className="flex flex-wrap gap-1.5" role="radiogroup" aria-label={t('devicePlatformAria')}>
                  {DEVICE_TYPE_OPTIONS.map((opt) => (
                    <button
                      key={opt.value}
                      type="button"
                      role="radio"
                      aria-checked={type === opt.value}
                      onClick={() => setType(opt.value)}
                      className={`pressable min-h-[36px] px-3 rounded-full text-[13px] font-medium flex items-center gap-1.5 border ${
                        type === opt.value
                          ? 'bg-[var(--accent-soft)] text-[var(--accent)] border-[var(--accent)]'
                          : 'bg-[var(--bg-secondary)] text-[var(--label-secondary)] border-transparent'
                      }`}
                    >
                      <DeviceTypeIcon type={opt.value} className="w-3.5 h-3.5" />
                      {t(`deviceTypes.${opt.value}`) !== `deviceTypes.${opt.value}` ? t(`deviceTypes.${opt.value}`) : opt.label}
                    </button>
                  ))}
                </div>
              </form>

              {error && (
                <div role="alert" className="rounded-xl px-3.5 py-2.5 text-[14px] font-medium bg-[var(--danger-soft)] text-[var(--danger)]">
                  {error}
                </div>
              )}

              <div className="divide-y divide-[var(--hairline)] rounded-xl border border-[var(--hairline)] overflow-hidden">
                {devices.length === 0 ? (
                  <p className="p-5 text-center text-[14px] text-[var(--label-secondary)]">
                    {t('noDevicesYet')}
                  </p>
                ) : (
                  devices.map((device) => {
                    const isEditing = editingId === device.id;
                    const isDeleting = confirmDeleteId === device.id;
                    const isSetupOpen = setupDeviceId === device.id;
                    const setupData = isSetupOpen ? buildSetupData({ device, baseUrl, apiKey }) : null;
                    const resolvedServerUrl = setupData?.serverUrl || '';

                    return (
                      <div key={device.id} className="p-3.5 bg-[var(--bg-elevated)]">
                        {isEditing ? (
                          <div className="space-y-2.5">
                            <input
                              type="text"
                              dir="auto"
                              maxLength={64}
                              value={editName}
                              onChange={(e) => setEditName(e.target.value)}
                              className="w-full min-h-[42px] px-3 rounded-lg bg-[var(--bg-secondary)] border border-transparent focus:outline-none focus:border-[var(--accent)] focus:ring-2 focus:ring-[var(--accent-soft)] text-[16px] text-[var(--label-primary)]"
                            />
                            <div className="flex flex-wrap gap-1.5">
                              {DEVICE_TYPE_OPTIONS.map((opt) => (
                                <button
                                  key={opt.value}
                                  type="button"
                                  onClick={() => setEditType(opt.value)}
                                  className={`pressable min-h-[34px] px-2.5 rounded-full text-[12px] font-medium border ${
                                    editType === opt.value
                                      ? 'bg-[var(--accent-soft)] text-[var(--accent)] border-[var(--accent)]'
                                      : 'bg-[var(--bg-secondary)] text-[var(--label-secondary)] border-transparent'
                                  }`}
                                >
                                  {t(`deviceTypes.${opt.value}`) !== `deviceTypes.${opt.value}` ? t(`deviceTypes.${opt.value}`) : opt.label}
                                </button>
                              ))}
                            </div>
                            <div className="flex justify-end gap-2 pt-1">
                              <button
                                type="button"
                                onClick={() => setEditingId('')}
                                className="pressable min-h-[38px] px-3 rounded-lg bg-[var(--bg-secondary)] text-[13px] font-medium"
                              >
                                {t('cancel')}
                              </button>
                              <button
                                type="button"
                                disabled={busy}
                                onClick={() => saveEdit(device.id)}
                                className="pressable min-h-[38px] px-3.5 rounded-lg bg-[var(--accent)] text-white text-[13px] font-semibold"
                              >
                                {t('save')}
                              </button>
                            </div>
                          </div>
                        ) : (
                          <div>
                            <div className="flex flex-col sm:flex-row sm:items-center sm:justify-between gap-2.5 sm:gap-2">
                              <div className="flex items-center gap-3 min-w-0">
                                <div className="w-10 h-10 rounded-xl bg-[var(--bg-secondary)] text-[var(--label-primary)] flex items-center justify-center shrink-0">
                                  <DeviceTypeIcon type={device.type} className="w-5 h-5" />
                                </div>
                                <div className="min-w-0 flex-1">
                                  <div dir="auto" className="font-medium text-[15px] text-[var(--label-primary)] truncate">
                                    {device.name}
                                  </div>
                                  <div className="flex items-center gap-2 mt-0.5">
                                    <button
                                      type="button"
                                      onClick={() => copyValue(`topic-${device.id}`, device.topic)}
                                      title={t('copyTopicTitle')}
                                      dir="ltr"
                                      className="inline-flex items-center gap-1 text-[12px] font-mono text-[var(--label-secondary)] hover:text-[var(--accent)] truncate max-w-full"
                                    >
                                      <span className="truncate">{device.topic}</span>
                                      {copiedKey === `topic-${device.id}` ? (
                                        <Check className="w-3.5 h-3.5 text-[var(--success)] shrink-0" />
                                      ) : (
                                        <Copy className="w-3 h-3 shrink-0" />
                                      )}
                                    </button>
                                  </div>
                                </div>
                              </div>

                              {isDeleting ? (
                                <div className="flex items-center justify-end gap-1.5 shrink-0">
                                  <button
                                    type="button"
                                    onClick={() => setConfirmDeleteId('')}
                                    className="pressable min-h-[38px] px-3 rounded-lg bg-[var(--bg-secondary)] text-[13px] font-medium"
                                  >
                                    {t('cancel')}
                                  </button>
                                  <button
                                    type="button"
                                    disabled={busy}
                                    onClick={() => handleDelete(device.id)}
                                    className="pressable min-h-[38px] px-3 rounded-lg bg-[var(--danger)] text-white text-[13px] font-semibold"
                                  >
                                    {t('removeBtn')}
                                  </button>
                                </div>
                              ) : (
                                <div className="flex items-center justify-end gap-1 shrink-0">
                                  <button
                                    type="button"
                                    onClick={() => toggleSetupCard(device)}
                                    aria-expanded={isSetupOpen}
                                    aria-label={`${t('setupBtn')} ${device.name}`}
                                    title={t('setupTitle')}
                                    className={`pressable min-h-[40px] px-3 rounded-lg flex items-center gap-1.5 text-[12.5px] font-medium ${
                                      isSetupOpen
                                        ? 'bg-[var(--accent-soft)] text-[var(--accent)]'
                                        : 'text-[var(--label-secondary)] hover:bg-[var(--bg-secondary)] hover:text-[var(--label-primary)]'
                                    }`}
                                  >
                                    <Settings2 className="w-3.5 h-3.5" />
                                    <span>{t('setupBtn')}</span>
                                  </button>
                                  <button
                                    type="button"
                                    onClick={() => startEdit(device)}
                                    aria-label={t('editDeviceAria', { name: device.name })}
                                    className="pressable w-10 h-10 rounded-lg flex items-center justify-center text-[var(--label-secondary)] hover:bg-[var(--bg-secondary)] hover:text-[var(--label-primary)]"
                                  >
                                    <Pencil className="w-4 h-4" />
                                  </button>
                                  <button
                                    type="button"
                                    onClick={() => setConfirmDeleteId(device.id)}
                                    aria-label={t('deleteDeviceAria', { name: device.name })}
                                    className="pressable w-10 h-10 rounded-lg flex items-center justify-center text-[var(--label-secondary)] hover:bg-[var(--danger-soft)] hover:text-[var(--danger)]"
                                  >
                                    <Trash2 className="w-4 h-4" />
                                  </button>
                                </div>
                              )}
                            </div>

                            <AnimatePresence initial={false}>
                              {isSetupOpen && setupData && (
                                <motion.div
                                  initial={{ opacity: 0, y: -4 }}
                                  animate={{ opacity: 1, y: 0 }}
                                  exit={{ opacity: 0, y: -4 }}
                                  transition={{ duration: 0.16 }}
                                  className="mt-3 rounded-xl bg-[var(--bg-secondary)] border border-[var(--hairline)] p-3.5 space-y-3"
                                  data-testid={`setup-card-${device.id}`}
                                >
                                  <div className="flex flex-wrap items-center justify-between gap-2">
                                    <div
                                      role="tablist"
                                      aria-label={t('setupTabsAria')}
                                      className="inline-flex flex-wrap rounded-lg bg-[var(--bg-elevated)] p-0.5 border border-[var(--hairline)]"
                                    >
                                      {[
                                        { id: 'powershell', label: t('tabWindows') },
                                        { id: 'mac', label: t('tabMac') },
                                        { id: 'ntfy', label: t('tabIos') },
                                        { id: 'json', label: t('tabJson') }
                                      ].map((tab) => (
                                        <button
                                          key={tab.id}
                                          type="button"
                                          role="tab"
                                          aria-selected={setupTab === tab.id}
                                          onClick={() => setSetupTab(tab.id)}
                                          className={`min-h-[34px] px-2.5 rounded-md text-[12px] font-medium transition-colors ${
                                            setupTab === tab.id
                                              ? 'bg-[var(--accent)] text-white'
                                              : 'text-[var(--label-secondary)] hover:text-[var(--label-primary)]'
                                          }`}
                                        >
                                          {tab.label}
                                        </button>
                                      ))}
                                    </div>

                                    <button
                                      type="button"
                                      onClick={() => setSetupDeviceId('')}
                                      className="text-[12px] font-medium text-[var(--label-secondary)] hover:text-[var(--label-primary)] px-2 py-1"
                                    >
                                      {t('hide')}
                                    </button>
                                  </div>

                                  {(setupTab === 'powershell' || setupTab === 'mac') && (() => {
                                    const isWin = setupTab === 'powershell';
                                    const cmdValue = isWin ? setupData.psCommand : setupData.macCommand;
                                    const copyId = `${setupTab}-${device.id}`;
                                    return (
                                      <div className="space-y-2.5">
                                        <div className="flex items-center gap-1.5 text-[11.5px] font-medium text-[var(--label-secondary)]">
                                          <Terminal className="w-3.5 h-3.5 text-[var(--accent)] shrink-0" />
                                          <span>
                                            {isWin ? t('winStepHint') : t('macStepHint')}
                                          </span>
                                        </div>
                                        <pre
                                          dir="ltr"
                                          className="rounded-lg bg-[var(--bg-elevated)] border border-[var(--hairline)] p-2.5 text-[11.5px] leading-relaxed font-mono text-[var(--label-primary)] whitespace-pre-wrap break-all select-all"
                                        >
                                          {cmdValue}
                                        </pre>
                                        {!setupData.hasRealKey && (
                                          <p className="text-[11px] text-[var(--danger)]">
                                            {t('apiKeyMissingPre')} <code dir="ltr" className="font-mono">REPLACE_WITH_YOUR_API_KEY</code> {t('apiKeyMissingPost')} <code dir="ltr" className="font-mono">API_KEY</code>.
                                          </p>
                                        )}
                                        <div className="flex flex-wrap items-center justify-between gap-2">
                                          <span className="text-[11.5px] text-[var(--label-secondary)]">
                                            {isWin ? t('winInstallDesc') : t('macInstallDesc')}
                                          </span>
                                          <button
                                            type="button"
                                            onClick={() => copyValue(copyId, cmdValue)}
                                            className="pressable min-h-[40px] px-3.5 rounded-lg bg-[var(--accent)] hover:bg-[var(--accent-hover)] text-white text-[12.5px] font-semibold inline-flex items-center gap-1.5 shrink-0"
                                          >
                                            {copiedKey === copyId ? (
                                              <>
                                                <Check className="w-3.5 h-3.5" />
                                                {t('copiedCommand')}
                                              </>
                                            ) : (
                                              <>
                                                <Copy className="w-3.5 h-3.5" />
                                                {isWin ? t('copyPowerShell') : t('copyMacCommand')}
                                              </>
                                            )}
                                          </button>
                                        </div>
                                      </div>
                                    );
                                  })()}

                                  {setupTab === 'json' && (
                                    <div className="space-y-2.5">
                                      <pre
                                        dir="ltr"
                                        className="rounded-lg bg-[var(--bg-elevated)] border border-[var(--hairline)] p-2.5 text-[11.5px] leading-relaxed font-mono text-[var(--label-primary)] overflow-x-auto select-all"
                                      >
                                        {setupData.configJson}
                                      </pre>
                                      <div className="flex flex-wrap items-center justify-between gap-2">
                                        <span className="text-[11.5px] text-[var(--label-secondary)]">
                                          {setupData.hasRealKey ? t('jsonReadyNote') : t('jsonManualNote')}
                                        </span>
                                        <button
                                          type="button"
                                          onClick={() => copyValue(`config-${device.id}`, setupData.configJson)}
                                          className="pressable min-h-[40px] px-3.5 rounded-lg bg-[var(--accent)] hover:bg-[var(--accent-hover)] text-white text-[12.5px] font-semibold inline-flex items-center gap-1.5 shrink-0"
                                        >
                                          {copiedKey === `config-${device.id}` ? (
                                            <>
                                              <Check className="w-3.5 h-3.5" />
                                              {t('copiedConfig')}
                                            </>
                                          ) : (
                                            <>
                                              <Copy className="w-3.5 h-3.5" />
                                              {t('copyConfig')}
                                            </>
                                          )}
                                        </button>
                                      </div>
                                    </div>
                                  )}

                                  {setupTab === 'ntfy' && (
                                    <div className="space-y-3">
                                      <div className="space-y-1.5">
                                        <div className="text-[11px] font-semibold text-[var(--label-secondary)]">
                                          {t('iosReceiveTitle')}
                                        </div>
                                        <CopyInfoRow
                                          label={t('ntfyServerLabel')}
                                          value={resolvedServerUrl}
                                          ariaLabel={t('copyServerAria')}
                                          isCopied={copiedKey === `server-${device.id}`}
                                          onCopy={() => copyValue(`server-${device.id}`, resolvedServerUrl)}
                                          t={t}
                                        />
                                        <CopyInfoRow
                                          label={t('ntfyTopicLabel')}
                                          value={device.topic}
                                          ariaLabel={t('copyTopicAria')}
                                          isCopied={copiedKey === `ntfy-topic-${device.id}`}
                                          onCopy={() => copyValue(`ntfy-topic-${device.id}`, device.topic)}
                                          t={t}
                                        />
                                      </div>

                                      <div className="flex flex-wrap items-center justify-between gap-2">
                                        <p className="text-[11.5px] text-[var(--label-secondary)] leading-snug">
                                          {t('iosHintPre')} <strong>ntfy iOS</strong>{t('iosHintMid')}<code dir="ltr" className="font-mono">+</code>{t('iosHintPost')}
                                        </p>
                                        <button
                                          type="button"
                                          onClick={() =>
                                            copyValue(
                                              `ios-all-${device.id}`,
                                              `Server: ${resolvedServerUrl}\nTopic: ${device.topic}`
                                            )
                                          }
                                          className="pressable min-h-[34px] px-3 rounded-lg bg-[var(--accent)] hover:bg-[var(--accent-hover)] text-white text-[12px] font-semibold inline-flex items-center gap-1.5 shrink-0"
                                        >
                                          {copiedKey === `ios-all-${device.id}` ? (
                                            <>
                                              <Check className="w-3.5 h-3.5" />
                                              {t('copiedSetup')}
                                            </>
                                          ) : (
                                            <>
                                              <Copy className="w-3.5 h-3.5" />
                                              {t('copyDetails')}
                                            </>
                                          )}
                                        </button>
                                      </div>

                                      <div className="pt-2.5 border-t border-[var(--hairline)] space-y-1.5">
                                        <div className="flex flex-wrap items-center justify-between gap-2">
                                          <div className="text-[11px] font-semibold text-[var(--label-secondary)]">
                                            {t('iosShortcutTitle')}
                                          </div>
                                          {IOS_SHORTCUT_TEMPLATE_URL && (
                                            <a
                                              href={IOS_SHORTCUT_TEMPLATE_URL}
                                              target="_blank"
                                              rel="noopener noreferrer"
                                              className="pressable inline-flex items-center gap-1 text-[11.5px] font-semibold text-[var(--accent)] hover:underline"
                                            >
                                              <ExternalLink className="w-3 h-3" />
                                              {t('openShortcutTemplate')}
                                            </a>
                                          )}
                                        </div>
                                        <CopyInfoRow
                                          label={t('iosShortcutUrlLabel')}
                                          value={`${resolvedServerUrl}/api/devices?format=targets&exclude_type=iphone`}
                                          ariaLabel={t('copyShortcutUrlAria')}
                                          isCopied={copiedKey === `sc-url-${device.id}`}
                                          onCopy={() =>
                                            copyValue(
                                              `sc-url-${device.id}`,
                                              `${resolvedServerUrl}/api/devices?format=targets&exclude_type=iphone`
                                            )
                                          }
                                          t={t}
                                        />
                                        {setupData.hasRealKey && (
                                          <CopyInfoRow
                                            label={t('iosShortcutKeyLabel')}
                                            value={apiKey}
                                            ariaLabel={t('copyShortcutKeyAria')}
                                            isCopied={copiedKey === `sc-key-${device.id}`}
                                            onCopy={() => copyValue(`sc-key-${device.id}`, apiKey)}
                                            t={t}
                                          />
                                        )}
                                        <p className="text-[11px] text-[var(--label-secondary)] leading-snug">
                                          {t('iosPwaTip')}
                                        </p>
                                      </div>
                                    </div>
                                  )}
                                </motion.div>
                              )}
                            </AnimatePresence>
                          </div>
                        )}
                      </div>
                    );
                  })
                )}
              </div>
            </div>
          </motion.div>
        </motion.div>
      )}
    </AnimatePresence>
  );
}
