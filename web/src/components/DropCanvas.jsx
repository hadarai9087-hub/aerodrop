import React, { useCallback, useEffect, useRef, useState } from 'react';
import { AnimatePresence, motion } from 'framer-motion';
import {
  AlertCircle,
  Check,
  FileUp,
  Lock,
  MessageSquarePlus,
  Plus,
  SlidersHorizontal,
  UploadCloud,
  X
} from 'lucide-react';
import { AeroDropMark, DeviceTypeIcon } from './Icons.jsx';
import {
  formatBytes,
  formatSpeed,
  getSavedSelectedDeviceId,
  saveSelectedDeviceId,
  sendTextOrUrl,
  uploadFileXHR
} from '../lib/api.js';

function ProgressRing({ percent, status }) {
  const radius = 13;
  const circumference = 2 * Math.PI * radius;
  const clamped = Math.max(0, Math.min(100, percent || 0));
  const offset = circumference - (clamped / 100) * circumference;

  if (status === 'done') {
    return (
      <div className="w-9 h-9 rounded-full bg-[var(--success-soft)] text-[var(--success)] flex items-center justify-center shrink-0">
        <Check className="w-4 h-4" strokeWidth={2.4} />
      </div>
    );
  }
  if (status === 'error' || status === 'canceled') {
    return (
      <div className="w-9 h-9 rounded-full bg-[var(--danger-soft)] text-[var(--danger)] flex items-center justify-center shrink-0">
        <AlertCircle className="w-4 h-4" />
      </div>
    );
  }

  return (
    <div className="relative w-9 h-9 flex items-center justify-center shrink-0">
      <svg className="w-9 h-9 -rotate-90" viewBox="0 0 36 36" aria-hidden="true">
        <circle
          cx="18"
          cy="18"
          r={radius}
          fill="none"
          stroke="var(--bg-secondary)"
          strokeWidth="3"
        />
        <circle
          cx="18"
          cy="18"
          r={radius}
          fill="none"
          stroke="var(--accent)"
          strokeWidth="3"
          strokeLinecap="round"
          strokeDasharray={circumference}
          strokeDashoffset={offset}
          style={{ transition: 'stroke-dashoffset 120ms linear' }}
        />
      </svg>
    </div>
  );
}

const TYPE_LABELS = {
  windows: 'Windows',
  mac: 'Mac',
  iphone: 'iPhone',
  ipad: 'iPad',
  web: 'Browser',
  android: 'Android'
};

export function DropCanvas({
  baseUrl,
  ntfyAuthHeader,
  devices,
  loadingDevices,
  onOpenDevices,
  onLockVault,
  onSessionExpired,
  onOpenTextComposer
}) {
  const [selectedDeviceId, setSelectedDeviceId] = useState(() => getSavedSelectedDeviceId());
  const [transfers, setTransfers] = useState([]);
  const [canvasDragging, setCanvasDragging] = useState(false);
  const [hoveredDeviceId, setHoveredDeviceId] = useState('');
  const dragDepthRef = useRef(0);
  const fileInputRef = useRef(null);
  const pickerTargetRef = useRef(null);
  const abortMapRef = useRef(new Map());

  useEffect(() => {
    if (devices.length === 0) {
      setSelectedDeviceId('');
      return;
    }
    const stillExists = devices.some((d) => d.id === selectedDeviceId);
    if (!stillExists) {
      const nextId = devices[0].id;
      setSelectedDeviceId(nextId);
      saveSelectedDeviceId(nextId);
    }
  }, [devices, selectedDeviceId]);

  const selectDevice = useCallback((id) => {
    setSelectedDeviceId(id);
    saveSelectedDeviceId(id);
  }, []);

  const selectedDevice = devices.find((d) => d.id === selectedDeviceId) || devices[0] || null;

  const enqueueFiles = useCallback(
    (fileList, explicitDevice = null) => {
      const files = Array.from(fileList || []);
      if (files.length === 0) return;

      const target = explicitDevice || selectedDevice;
      if (!target) {
        onOpenDevices();
        return;
      }

      files.forEach((file) => {
        const transferId = `${Date.now()}-${Math.random().toString(36).slice(2, 8)}`;
        const entry = {
          id: transferId,
          fileName: file.name || `Clipboard_${Date.now()}.png`,
          size: file.size || 0,
          loaded: 0,
          percent: 0,
          bps: 0,
          deviceName: target.name,
          status: 'uploading',
          error: ''
        };

        setTransfers((prev) => [entry, ...prev].slice(0, 12));

        const { promise, abort } = uploadFileXHR({
          baseUrl,
          ntfyAuthHeader,
          topic: target.topic,
          file,
          onProgress: ({ loaded, total, percent, bytesPerSecond }) => {
            setTransfers((prev) =>
              prev.map((item) =>
                item.id === transferId
                  ? { ...item, loaded, size: total || item.size, percent, bps: bytesPerSecond }
                  : item
              )
            );
          }
        });

        abortMapRef.current.set(transferId, abort);

        promise
          .then(() => {
            abortMapRef.current.delete(transferId);
            setTransfers((prev) =>
              prev.map((item) =>
                item.id === transferId
                  ? { ...item, percent: 100, status: 'done' }
                  : item
              )
            );
          })
          .catch((err) => {
            abortMapRef.current.delete(transferId);
            if (err.status === 401 || err.status === 403) {
              onSessionExpired();
              return;
            }
            setTransfers((prev) =>
              prev.map((item) =>
                item.id === transferId
                  ? {
                      ...item,
                      status: err.aborted ? 'canceled' : 'error',
                      error: err.aborted ? 'Canceled' : err.message
                    }
                  : item
              )
            );
          });
      });
    },
    [baseUrl, ntfyAuthHeader, selectedDevice, onOpenDevices, onSessionExpired]
  );

  useEffect(() => {
    function handlePaste(e) {
      const tag = document.activeElement?.tagName;
      if (tag === 'INPUT' || tag === 'TEXTAREA') return;

      const items = e.clipboardData?.files;
      if (items && items.length > 0) {
        e.preventDefault();
        enqueueFiles(items);
        return;
      }

      const text = e.clipboardData?.getData('text/plain');
      if (text && text.trim()) {
        e.preventDefault();
        onOpenTextComposer(text.trim());
      }
    }

    window.addEventListener('paste', handlePaste);
    return () => window.removeEventListener('paste', handlePaste);
  }, [enqueueFiles, onOpenTextComposer]);

  function handleCancelTransfer(id) {
    const abortFn = abortMapRef.current.get(id);
    if (abortFn) abortFn();
  }

  function handleDismissTransfer(id) {
    setTransfers((prev) => prev.filter((item) => item.id !== id));
  }

  function openPickerForDevice(device) {
    selectDevice(device.id);
    pickerTargetRef.current = device;
    fileInputRef.current?.click();
  }

  function handleWindowDragEnter(e) {
    if (!e.dataTransfer?.types?.includes('Files')) return;
    e.preventDefault();
    dragDepthRef.current += 1;
    setCanvasDragging(true);
  }

  function handleWindowDragLeave(e) {
    if (!e.dataTransfer?.types?.includes('Files')) return;
    e.preventDefault();
    dragDepthRef.current = Math.max(0, dragDepthRef.current - 1);
    if (dragDepthRef.current === 0) {
      setCanvasDragging(false);
      setHoveredDeviceId('');
    }
  }

  function handleWindowDragOver(e) {
    if (!e.dataTransfer?.types?.includes('Files')) return;
    e.preventDefault();
    e.dataTransfer.dropEffect = 'copy';
  }

  function handleWindowDrop(e) {
    e.preventDefault();
    dragDepthRef.current = 0;
    setCanvasDragging(false);
    const droppedDevice = devices.find((d) => d.id === hoveredDeviceId) || null;
    setHoveredDeviceId('');
    if (e.dataTransfer?.files?.length) {
      enqueueFiles(e.dataTransfer.files, droppedDevice);
    }
  }

  return (
    <div
      className="relative min-h-dvh flex flex-col justify-between overflow-hidden"
      onDragEnter={handleWindowDragEnter}
      onDragLeave={handleWindowDragLeave}
      onDragOver={handleWindowDragOver}
      onDrop={handleWindowDrop}
    >
      <input
        ref={fileInputRef}
        type="file"
        multiple
        className="hidden"
        onChange={(e) => {
          enqueueFiles(e.target.files, pickerTargetRef.current || selectedDevice);
          e.target.value = '';
        }}
      />

      {/* Concentric Apple AirDrop ambient rings behind canvas */}
      <div
        className="pointer-events-none fixed inset-0 flex items-center justify-center overflow-hidden"
        aria-hidden="true"
      >
        <svg className="w-[780px] h-[780px] max-w-[140vw] max-h-[140vw]" viewBox="0 0 600 600" fill="none">
          <circle cx="300" cy="300" r="105" stroke="var(--radar-stroke)" strokeWidth="1" className="radar-ring" />
          <circle cx="300" cy="300" r="185" stroke="var(--radar-stroke)" strokeWidth="1" />
          <circle cx="300" cy="300" r="270" stroke="var(--radar-stroke)" strokeWidth="1" />
        </svg>
      </div>

      {/* Floating Liquid Glass Navigation Bar */}
      <header className="relative z-20 px-4 sm:px-6 safe-top">
        <div className="mx-auto max-w-4xl flex items-center justify-between gap-2 rounded-2xl liquid-glass px-3.5 py-2.5" style={{ boxShadow: 'var(--shadow-card)' }}>
          <div className="flex items-center gap-2.5 min-w-0">
            <div className="w-9 h-9 rounded-xl bg-[var(--accent-soft)] text-[var(--accent)] flex items-center justify-center shrink-0">
              <AeroDropMark className="w-5 h-5" />
            </div>
            <span className="font-semibold text-[17px] tracking-[-0.015em] truncate">
              AeroDrop
            </span>
          </div>

          <div className="flex items-center gap-1.5 sm:gap-2">
            <button
              type="button"
              onClick={() => onOpenTextComposer('')}
              className="pressable min-h-[40px] px-3 rounded-xl bg-[var(--bg-secondary)] hover:opacity-90 text-[14px] font-medium text-[var(--label-primary)] flex items-center gap-1.5"
            >
              <MessageSquarePlus className="w-4 h-4" />
              <span className="hidden sm:inline">Text / Link</span>
            </button>

            <button
              type="button"
              onClick={onOpenDevices}
              className="pressable min-h-[40px] px-3 rounded-xl bg-[var(--bg-secondary)] hover:opacity-90 text-[14px] font-medium text-[var(--label-primary)] flex items-center gap-1.5"
            >
              <SlidersHorizontal className="w-4 h-4" />
              <span>Devices</span>
            </button>

            <button
              type="button"
              onClick={onLockVault}
              aria-label="Lock vault"
              title="Lock vault"
              className="pressable w-10 h-10 rounded-xl flex items-center justify-center text-[var(--label-secondary)] hover:bg-[var(--bg-secondary)] hover:text-[var(--label-primary)]"
            >
              <Lock className="w-4 h-4" />
            </button>
          </div>
        </div>
      </header>

      {/* Main Drop Canvas */}
      <main className="relative z-10 flex-1 flex flex-col items-center justify-center px-4 py-8">
        <div className="w-full max-w-3xl mx-auto">
          {loadingDevices ? (
            <div className="grid grid-cols-2 sm:grid-cols-3 gap-4 max-w-xl mx-auto">
              {[1, 2, 3].map((k) => (
                <div
                  key={k}
                  className="h-36 rounded-2xl bg-[var(--bg-elevated)] border border-[var(--hairline)] animate-pulse"
                />
              ))}
            </div>
          ) : devices.length === 0 ? (
            <div
              className="mx-auto max-w-md rounded-2xl bg-[var(--bg-elevated)] border border-[var(--hairline)] p-8 text-center"
              style={{ boxShadow: 'var(--shadow-card)' }}
            >
              <div className="w-14 h-14 mx-auto rounded-2xl bg-[var(--accent-soft)] text-[var(--accent)] flex items-center justify-center mb-4">
                <Plus className="w-7 h-7" />
              </div>
              <h1 className="text-[20px] font-semibold tracking-[-0.015em]">
                Add your first device
              </h1>
              <p className="mt-2 text-[15px] text-[var(--label-secondary)]">
                Create a registered target such as your Windows PC or Mac to start dropping files.
              </p>
              <button
                type="button"
                onClick={onOpenDevices}
                className="pressable mt-5 min-h-[44px] px-5 rounded-xl bg-[var(--accent)] hover:bg-[var(--accent-hover)] text-white font-semibold text-[15px] inline-flex items-center gap-2"
              >
                <Plus className="w-4 h-4" />
                Add Device
              </button>
            </div>
          ) : (
            <>
              <div className="text-center mb-7">
                <h1 className="text-[22px] sm:text-[26px] font-semibold tracking-[-0.02em] text-[var(--label-primary)]">
                  Drop files to send
                </h1>
                <p className="mt-1 text-[14px] sm:text-[15px] text-[var(--label-secondary)]">
                  Tap a device to browse, drag files onto a card, or paste from clipboard.
                </p>
              </div>

              <div className="flex flex-wrap items-center justify-center gap-4 sm:gap-5">
                {devices.map((device) => {
                  const isSelected = selectedDevice?.id === device.id;
                  const isDropHovered = hoveredDeviceId === device.id;

                  return (
                    <motion.button
                      key={device.id}
                      type="button"
                      whileTap={{ scale: 0.97 }}
                      onClick={() => openPickerForDevice(device)}
                      onDragEnter={(e) => {
                        e.stopPropagation();
                        setHoveredDeviceId(device.id);
                      }}
                      onDragOver={(e) => {
                        e.preventDefault();
                        e.stopPropagation();
                        if (hoveredDeviceId !== device.id) setHoveredDeviceId(device.id);
                      }}
                      onDrop={(e) => {
                        e.preventDefault();
                        e.stopPropagation();
                        dragDepthRef.current = 0;
                        setCanvasDragging(false);
                        setHoveredDeviceId('');
                        selectDevice(device.id);
                        if (e.dataTransfer?.files?.length) {
                          enqueueFiles(e.dataTransfer.files, device);
                        }
                      }}
                      className={`device-node pressable group w-[156px] sm:w-[176px] rounded-2xl bg-[var(--bg-elevated)] border p-5 flex flex-col items-center text-center transition-colors ${
                        isDropHovered
                          ? 'border-[var(--accent)] ring-4 ring-[var(--accent-soft)]'
                          : isSelected
                            ? 'border-[var(--accent)] ring-2 ring-[var(--accent-soft)]'
                            : 'border-[var(--hairline)]'
                      }`}
                      style={{ boxShadow: 'var(--shadow-card)' }}
                    >
                      <div
                        className={`w-14 h-14 rounded-full flex items-center justify-center transition-colors ${
                          isDropHovered || isSelected
                            ? 'bg-[var(--accent)] text-white'
                            : 'bg-[var(--bg-secondary)] text-[var(--label-primary)]'
                        }`}
                      >
                        <DeviceTypeIcon type={device.type} className="w-7 h-7" />
                      </div>
                      <span
                        dir="auto"
                        className="mt-3.5 w-full font-semibold text-[15px] text-[var(--label-primary)] truncate"
                      >
                        {device.name}
                      </span>
                      <span className="mt-0.5 text-[12px] font-medium text-[var(--label-secondary)]">
                        {TYPE_LABELS[device.type] || device.type}
                      </span>
                    </motion.button>
                  );
                })}
              </div>
            </>
          )}
        </div>
      </main>

      {/* Bottom Floating Action Bar + Active Transfers Dock */}
      <footer className="relative z-20 px-4 sm:px-6 safe-bottom space-y-3">
        <AnimatePresence>
          {transfers.length > 0 && (
            <motion.div
              initial={{ opacity: 0, y: 16, scale: 0.97 }}
              animate={{ opacity: 1, y: 0, scale: 1 }}
              exit={{ opacity: 0, y: 12, scale: 0.97 }}
              transition={{ type: 'spring', duration: 0.32, bounce: 0.1 }}
              className="mx-auto max-w-xl rounded-2xl liquid-glass p-3 space-y-2 max-h-[38dvh] overflow-y-auto"
              style={{ boxShadow: 'var(--shadow-float)' }}
            >
              {transfers.map((item) => (
                <div
                  key={item.id}
                  className="flex items-center gap-3 rounded-xl bg-[var(--bg-elevated)] border border-[var(--hairline)] px-3 py-2.5"
                >
                  <ProgressRing percent={item.percent} status={item.status} />

                  <div className="flex-1 min-w-0">
                    <div className="flex items-center justify-between gap-2">
                      <span dir="auto" className="text-[14px] font-medium text-[var(--label-primary)] truncate">
                        {item.fileName}
                      </span>
                      <span className="text-[12px] font-semibold tabular-nums text-[var(--label-secondary)] shrink-0">
                        {item.status === 'uploading'
                          ? `${item.percent}%`
                          : item.status === 'done'
                            ? 'Sent'
                            : item.status === 'canceled'
                              ? 'Canceled'
                              : 'Failed'}
                      </span>
                    </div>
                    <div className="mt-0.5 flex items-center justify-between gap-2 text-[12px] text-[var(--label-secondary)] tabular-nums">
                      <span dir="auto" className="truncate">
                        To {item.deviceName}
                      </span>
                      <span className="shrink-0">
                        {item.status === 'uploading'
                          ? `${formatBytes(item.loaded)} / ${formatBytes(item.size)}${item.bps > 0 ? ` · ${formatSpeed(item.bps)}` : ''}`
                          : item.error
                            ? item.error
                            : formatBytes(item.size)}
                      </span>
                    </div>
                  </div>

                  {item.status === 'uploading' ? (
                    <button
                      type="button"
                      onClick={() => handleCancelTransfer(item.id)}
                      aria-label={`Cancel ${item.fileName}`}
                      className="pressable w-10 h-10 rounded-full flex items-center justify-center text-[var(--label-secondary)] hover:bg-[var(--danger-soft)] hover:text-[var(--danger)] shrink-0"
                    >
                      <X className="w-4 h-4" />
                    </button>
                  ) : (
                    <button
                      type="button"
                      onClick={() => handleDismissTransfer(item.id)}
                      aria-label={`Dismiss ${item.fileName}`}
                      className="pressable w-10 h-10 rounded-full flex items-center justify-center text-[var(--label-secondary)] hover:bg-[var(--bg-secondary)] shrink-0"
                    >
                      <X className="w-4 h-4" />
                    </button>
                  )}
                </div>
              ))}
            </motion.div>
          )}
        </AnimatePresence>

        {devices.length > 0 && selectedDevice && (
          <div className="mx-auto max-w-md rounded-2xl liquid-glass px-3.5 py-2.5 flex items-center justify-between gap-2" style={{ boxShadow: 'var(--shadow-card)' }}>
            <div className="min-w-0">
              <div className="text-[11px] font-medium uppercase tracking-wider text-[var(--label-secondary)]">
                Target
              </div>
              <div dir="auto" className="text-[14px] font-semibold text-[var(--label-primary)] truncate">
                {selectedDevice.name}
              </div>
            </div>
            <div className="flex items-center gap-2 shrink-0">
              <button
                type="button"
                onClick={() => onOpenTextComposer('')}
                className="pressable min-h-[42px] px-3.5 rounded-xl bg-[var(--bg-secondary)] text-[14px] font-medium text-[var(--label-primary)]"
              >
                Text
              </button>
              <button
                type="button"
                onClick={() => openPickerForDevice(selectedDevice)}
                className="pressable min-h-[42px] px-4 rounded-xl bg-[var(--accent)] hover:bg-[var(--accent-hover)] text-white text-[14px] font-semibold flex items-center gap-1.5"
              >
                <FileUp className="w-4 h-4" />
                Send Files
              </button>
            </div>
          </div>
        )}
      </footer>

      {/* Global Drag & Drop Overlay */}
      <AnimatePresence>
        {canvasDragging && !hoveredDeviceId && (
          <motion.div
            initial={{ opacity: 0 }}
            animate={{ opacity: 1 }}
            exit={{ opacity: 0 }}
            transition={{ duration: 0.14 }}
            className="pointer-events-none fixed inset-0 z-40 flex items-center justify-center bg-black/35 backdrop-blur-sm p-6"
          >
            <div className="rounded-3xl liquid-glass px-8 py-7 text-center max-w-sm" style={{ boxShadow: 'var(--shadow-float)' }}>
              <UploadCloud className="w-10 h-10 mx-auto text-[var(--accent)] mb-3" />
              <p className="text-[18px] font-semibold text-[var(--label-primary)]">
                {selectedDevice ? `Drop to send to ${selectedDevice.name}` : 'Drop files to send'}
              </p>
              <p className="mt-1 text-[14px] text-[var(--label-secondary)]">
                Or drop directly onto a specific device card
              </p>
            </div>
          </motion.div>
        )}
      </AnimatePresence>
    </div>
  );
}
