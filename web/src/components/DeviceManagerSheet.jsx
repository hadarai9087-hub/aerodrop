import React, { useEffect, useState } from 'react';
import { AnimatePresence, motion } from 'framer-motion';
import { Check, Copy, Pencil, Plus, Trash2, X } from 'lucide-react';
import { DEVICE_TYPE_OPTIONS, DeviceTypeIcon } from './Icons.jsx';

export function DeviceManagerSheet({
  open,
  onClose,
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
  const [copiedId, setCopiedId] = useState('');

  useEffect(() => {
    if (!open) {
      setEditingId('');
      setConfirmDeleteId('');
      setError('');
    }
  }, [open]);

  useEffect(() => {
    if (!open) return;
    function onKey(e) {
      if (e.key === 'Escape') onClose();
    }
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [open, onClose]);

  async function handleAdd(e) {
    e.preventDefault();
    const clean = name.trim();
    if (!clean) {
      setError('Enter a device name.');
      return;
    }
    setError('');
    setBusy(true);
    try {
      await onCreate({ name: clean, type });
      setName('');
    } catch (err) {
      setError(err.message || 'Could not add device.');
    } finally {
      setBusy(false);
    }
  }

  function startEdit(device) {
    setConfirmDeleteId('');
    setEditingId(device.id);
    setEditName(device.name);
    setEditType(device.type);
    setError('');
  }

  async function saveEdit(id) {
    const clean = editName.trim();
    if (!clean) {
      setError('Device name cannot be empty.');
      return;
    }
    setError('');
    setBusy(true);
    try {
      await onUpdate(id, { name: clean, type: editType });
      setEditingId('');
    } catch (err) {
      setError(err.message || 'Could not update device.');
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
    } catch (err) {
      setError(err.message || 'Could not delete device.');
    } finally {
      setBusy(false);
    }
  }

  async function copyTopic(device) {
    try {
      await navigator.clipboard.writeText(device.topic);
      setCopiedId(device.id);
      setTimeout(() => setCopiedId(''), 1500);
    } catch {
      // Ignore clipboard failure in restricted contexts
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
                  Devices
                </h2>
                <button
                  type="button"
                  onClick={onClose}
                  aria-label="Close Devices"
                  className="pressable w-11 h-11 -mr-2 rounded-full flex items-center justify-center text-[var(--label-secondary)] hover:bg-[var(--bg-secondary)]"
                >
                  <X className="w-5 h-5" />
                </button>
              </div>
            </div>

            <div className="p-5 overflow-y-auto space-y-5">
              <form onSubmit={handleAdd} className="space-y-3">
                <div className="flex gap-2">
                  <label htmlFor="new-device-name" className="sr-only">
                    New device name
                  </label>
                  <input
                    id="new-device-name"
                    type="text"
                    dir="auto"
                    maxLength={64}
                    placeholder="Add device (e.g. Work Laptop)"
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
                    Add
                  </button>
                </div>

                <div className="flex flex-wrap gap-1.5" role="radiogroup" aria-label="Device platform">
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
                      {opt.label}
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
                    No registered devices yet. Add one above to generate a drop topic.
                  </p>
                ) : (
                  devices.map((device) => {
                    const isEditing = editingId === device.id;
                    const isDeleting = confirmDeleteId === device.id;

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
                                  {opt.label}
                                </button>
                              ))}
                            </div>
                            <div className="flex justify-end gap-2 pt-1">
                              <button
                                type="button"
                                onClick={() => setEditingId('')}
                                className="pressable min-h-[38px] px-3 rounded-lg bg-[var(--bg-secondary)] text-[13px] font-medium"
                              >
                                Cancel
                              </button>
                              <button
                                type="button"
                                disabled={busy}
                                onClick={() => saveEdit(device.id)}
                                className="pressable min-h-[38px] px-3.5 rounded-lg bg-[var(--accent)] text-white text-[13px] font-semibold"
                              >
                                Save
                              </button>
                            </div>
                          </div>
                        ) : (
                          <div className="flex items-center justify-between gap-3">
                            <div className="flex items-center gap-3 min-w-0">
                              <div className="w-10 h-10 rounded-xl bg-[var(--bg-secondary)] text-[var(--label-primary)] flex items-center justify-center shrink-0">
                                <DeviceTypeIcon type={device.type} className="w-5 h-5" />
                              </div>
                              <div className="min-w-0">
                                <div dir="auto" className="font-medium text-[15px] text-[var(--label-primary)] truncate">
                                  {device.name}
                                </div>
                                <div className="flex items-center gap-2 mt-0.5">
                                  <button
                                    type="button"
                                    onClick={() => copyTopic(device)}
                                    title="Copy topic ID"
                                    className="inline-flex items-center gap-1 text-[12px] font-mono text-[var(--label-secondary)] hover:text-[var(--accent)]"
                                  >
                                    <span>{device.topic}</span>
                                    {copiedId === device.id ? (
                                      <Check className="w-3.5 h-3.5 text-[var(--success)]" />
                                    ) : (
                                      <Copy className="w-3 h-3" />
                                    )}
                                  </button>
                                </div>
                              </div>
                            </div>

                            {isDeleting ? (
                              <div className="flex items-center gap-1.5 shrink-0">
                                <button
                                  type="button"
                                  onClick={() => setConfirmDeleteId('')}
                                  className="pressable min-h-[36px] px-2.5 rounded-lg bg-[var(--bg-secondary)] text-[13px] font-medium"
                                >
                                  Cancel
                                </button>
                                <button
                                  type="button"
                                  disabled={busy}
                                  onClick={() => handleDelete(device.id)}
                                  className="pressable min-h-[36px] px-3 rounded-lg bg-[var(--danger)] text-white text-[13px] font-semibold"
                                >
                                  Remove
                                </button>
                              </div>
                            ) : (
                              <div className="flex items-center gap-1 shrink-0">
                                <button
                                  type="button"
                                  onClick={() => startEdit(device)}
                                  aria-label={`Edit ${device.name}`}
                                  className="pressable w-10 h-10 rounded-lg flex items-center justify-center text-[var(--label-secondary)] hover:bg-[var(--bg-secondary)] hover:text-[var(--label-primary)]"
                                >
                                  <Pencil className="w-4 h-4" />
                                </button>
                                <button
                                  type="button"
                                  onClick={() => setConfirmDeleteId(device.id)}
                                  aria-label={`Delete ${device.name}`}
                                  className="pressable w-10 h-10 rounded-lg flex items-center justify-center text-[var(--label-secondary)] hover:bg-[var(--danger-soft)] hover:text-[var(--danger)]"
                                >
                                  <Trash2 className="w-4 h-4" />
                                </button>
                              </div>
                            )}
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
