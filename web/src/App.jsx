import React, { useCallback, useEffect, useMemo, useState } from 'react';
import {
  clearSession,
  createDevice,
  deleteDevice,
  fetchClientKey,
  getConfiguredBaseUrl,
  getSavedSelectedDeviceId,
  getSavedSession,
  listDevices,
  loginWithPasscode,
  saveSelectedDeviceId,
  saveSession,
  sendTextOrUrl,
  updateDevice,
  verifySession
} from './lib/api.js';
import {
  applyLang,
  applyTheme,
  getInitialLang,
  getSavedTheme,
  resolveEffectiveTheme
} from './lib/preferences.js';
import { createTranslator } from './lib/i18n.js';
import { VaultLockScreen } from './components/VaultLockScreen.jsx';
import { DropCanvas } from './components/DropCanvas.jsx';
import { DeviceManagerSheet } from './components/DeviceManagerSheet.jsx';
import { TextComposerSheet } from './components/TextComposerSheet.jsx';

export default function App() {
  const [baseUrl, setBaseUrl] = useState(() => getConfiguredBaseUrl());
  const [session, setSession] = useState(() => getSavedSession());
  const [checkingSession, setCheckingSession] = useState(() => Boolean(getSavedSession()));
  const [devices, setDevices] = useState([]);
  const [loadingDevices, setLoadingDevices] = useState(false);
  const [selectedDeviceId, setSelectedDeviceId] = useState(() => getSavedSelectedDeviceId());
  const [devicesSheetOpen, setDevicesSheetOpen] = useState(false);
  const [clientApiKey, setClientApiKey] = useState('');
  const [textSheetState, setTextSheetState] = useState({ open: false, initialText: '' });

  const [theme, setTheme] = useState(() => resolveEffectiveTheme());
  const [lang, setLang] = useState(() => getInitialLang());

  const t = useMemo(() => createTranslator(lang), [lang]);

  useEffect(() => {
    applyTheme(theme, false);
  }, [theme]);

  useEffect(() => {
    applyLang(lang, false);
  }, [lang]);

  useEffect(() => {
    const mq = window.matchMedia?.('(prefers-color-scheme: dark)');
    if (!mq) return undefined;
    const onChange = (e) => {
      if (!getSavedTheme()) {
        setTheme(e.matches ? 'dark' : 'light');
      }
    };
    mq.addEventListener?.('change', onChange);
    return () => mq.removeEventListener?.('change', onChange);
  }, []);

  const handleToggleTheme = useCallback(() => {
    setTheme((prev) => {
      const next = prev === 'dark' ? 'light' : 'dark';
      applyTheme(next, true);
      return next;
    });
  }, []);

  const handleToggleLang = useCallback(() => {
    setLang((prev) => {
      const next = prev === 'he' ? 'en' : 'he';
      applyLang(next, true);
      return next;
    });
  }, []);

  const handleSelectDevice = useCallback((id) => {
    setSelectedDeviceId(id);
    saveSelectedDeviceId(id);
  }, []);

  const handleLock = useCallback(() => {
    clearSession();
    setSession(null);
    setDevices([]);
    setClientApiKey('');
    setDevicesSheetOpen(false);
    setTextSheetState({ open: false, initialText: '' });
  }, []);

  useEffect(() => {
    if (!devicesSheetOpen || !session?.jwt || !baseUrl || clientApiKey) return;
    let cancelled = false;
    fetchClientKey(baseUrl, session.jwt)
      .then((key) => {
        if (!cancelled && key) setClientApiKey(key);
      })
      .catch(() => {
        // Fallback smoothly if server doesn't expose client-key
      });
    return () => {
      cancelled = true;
    };
  }, [devicesSheetOpen, session, baseUrl, clientApiKey]);

  useEffect(() => {
    if (!session) return;
    if (devices.length === 0) {
      if (selectedDeviceId) {
        setSelectedDeviceId('');
        saveSelectedDeviceId('');
      }
      return;
    }
    if (!devices.some((d) => d.id === selectedDeviceId)) {
      const nextId = devices[0].id;
      setSelectedDeviceId(nextId);
      saveSelectedDeviceId(nextId);
    }
  }, [session, devices, selectedDeviceId]);

  const loadDeviceList = useCallback(
    async (url, jwt) => {
      setLoadingDevices(true);
      try {
        const list = await listDevices(url, jwt);
        setDevices(list);
      } catch (err) {
        if (err.status === 401) {
          handleLock();
        }
      } finally {
        setLoadingDevices(false);
      }
    },
    [handleLock]
  );

  useEffect(() => {
    if (!session || !baseUrl) {
      setCheckingSession(false);
      return;
    }

    let cancelled = false;
    verifySession(baseUrl, session.jwt)
      .then((res) => {
        if (cancelled) return;
        const freshHeader = res?.ntfy?.authHeader || session.ntfyAuthHeader;
        if (freshHeader !== session.ntfyAuthHeader) {
          saveSession(session.jwt, freshHeader);
          setSession({ jwt: session.jwt, ntfyAuthHeader: freshHeader });
        }
        return loadDeviceList(baseUrl, session.jwt);
      })
      .catch(() => {
        if (!cancelled) handleLock();
      })
      .finally(() => {
        if (!cancelled) setCheckingSession(false);
      });

    return () => {
      cancelled = true;
    };
  }, []);

  async function handleUnlock(targetUrl, passcode) {
    const res = await loginWithPasscode(targetUrl, passcode);
    const ntfyAuthHeader = res?.ntfy?.authHeader;
    if (!res?.token || !ntfyAuthHeader) {
      throw new Error('Server returned an incomplete session.');
    }
    saveSession(res.token, ntfyAuthHeader);
    setBaseUrl(targetUrl);
    setSession({ jwt: res.token, ntfyAuthHeader });
    await loadDeviceList(targetUrl, res.token);
  }

  async function handleCreateDevice(payload) {
    const created = await createDevice(baseUrl, session.jwt, payload);
    setDevices((prev) => [...prev, created]);
    handleSelectDevice(created.id);
    return created;
  }

  async function handleUpdateDevice(id, payload) {
    const updated = await updateDevice(baseUrl, session.jwt, id, payload);
    setDevices((prev) => prev.map((d) => (d.id === id ? updated : d)));
  }

  async function handleDeleteDevice(id) {
    await deleteDevice(baseUrl, session.jwt, id);
    setDevices((prev) => prev.filter((d) => d.id !== id));
  }

  async function handleSendText(device, text) {
    await sendTextOrUrl({
      baseUrl,
      ntfyAuthHeader: session.ntfyAuthHeader,
      topic: device.topic,
      text
    });
  }

  if (checkingSession) {
    return (
      <div className="min-h-dvh flex items-center justify-center bg-[var(--bg-canvas)]">
        <div className="w-7 h-7 rounded-full border-2 border-[var(--accent)] border-t-transparent animate-spin" />
      </div>
    );
  }

  if (!session) {
    return (
      <VaultLockScreen
        baseUrl={baseUrl}
        theme={theme}
        lang={lang}
        t={t}
        onToggleTheme={handleToggleTheme}
        onToggleLang={handleToggleLang}
        onChangeBaseUrl={setBaseUrl}
        onUnlock={handleUnlock}
      />
    );
  }

  return (
    <>
      <DropCanvas
        baseUrl={baseUrl}
        ntfyAuthHeader={session.ntfyAuthHeader}
        devices={devices}
        loadingDevices={loadingDevices}
        selectedDeviceId={selectedDeviceId}
        isModalOpen={devicesSheetOpen || textSheetState.open}
        theme={theme}
        lang={lang}
        t={t}
        onToggleTheme={handleToggleTheme}
        onToggleLang={handleToggleLang}
        onSelectDevice={handleSelectDevice}
        onOpenDevices={() => setDevicesSheetOpen(true)}
        onLockVault={handleLock}
        onSessionExpired={handleLock}
        onOpenTextComposer={(initialText = '') =>
          setTextSheetState({ open: true, initialText })
        }
      />

      <DeviceManagerSheet
        open={devicesSheetOpen}
        onClose={() => setDevicesSheetOpen(false)}
        baseUrl={baseUrl}
        apiKey={clientApiKey}
        t={t}
        devices={devices}
        onCreate={handleCreateDevice}
        onUpdate={handleUpdateDevice}
        onDelete={handleDeleteDevice}
      />

      <TextComposerSheet
        open={textSheetState.open}
        onClose={() => setTextSheetState({ open: false, initialText: '' })}
        devices={devices}
        selectedDeviceId={selectedDeviceId}
        t={t}
        onSelectDevice={handleSelectDevice}
        initialText={textSheetState.initialText}
        onSend={handleSendText}
      />
    </>
  );
}
