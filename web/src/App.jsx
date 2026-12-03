import React, { useCallback, useEffect, useState } from 'react';
import {
  clearSession,
  createDevice,
  deleteDevice,
  getConfiguredBaseUrl,
  getSavedSession,
  listDevices,
  loginWithPasscode,
  saveSelectedDeviceId,
  saveSession,
  sendTextOrUrl,
  updateDevice,
  verifySession
} from './lib/api.js';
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
  const [selectedDeviceId, setSelectedDeviceId] = useState('');
  const [devicesSheetOpen, setDevicesSheetOpen] = useState(false);
  const [textSheetState, setTextSheetState] = useState({ open: false, initialText: '' });

  const handleLock = useCallback(() => {
    clearSession();
    setSession(null);
    setDevices([]);
    setDevicesSheetOpen(false);
    setTextSheetState({ open: false, initialText: '' });
  }, []);

  const loadDeviceList = useCallback(
    async (url, jwt) => {
      setLoadingDevices(true);
      try {
        const list = await listDevices(url, jwt);
        setDevices(list);
        if (list.length > 0) {
          setSelectedDeviceId((prev) => prev || list[0].id);
        }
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
  }, []); // Runs once on initial mount to validate persisted vault session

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
    setSelectedDeviceId(created.id);
    saveSelectedDeviceId(created.id);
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
        onSelectDevice={(id) => {
          setSelectedDeviceId(id);
          saveSelectedDeviceId(id);
        }}
        initialText={textSheetState.initialText}
        onSend={handleSendText}
      />
    </>
  );
}
