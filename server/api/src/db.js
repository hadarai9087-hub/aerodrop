import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import Database from 'better-sqlite3';

export const ALLOWED_DEVICE_TYPES = new Set(['iphone', 'windows', 'mac', 'web', 'ipad', 'android']);

export const DEFAULT_ICON_BY_TYPE = {
  iphone: 'smartphone',
  ipad: 'tablet',
  windows: 'monitor',
  mac: 'laptop',
  web: 'globe',
  android: 'smartphone'
};

export function createDatabase(dbPath) {
  const dir = path.dirname(dbPath);
  if (dbPath !== ':memory:' && !fs.existsSync(dir)) {
    fs.mkdirSync(dir, { recursive: true });
  }

  const db = new Database(dbPath);
  db.pragma('journal_mode = WAL');
  db.pragma('foreign_keys = ON');

  db.exec(`
    CREATE TABLE IF NOT EXISTS devices (
      id TEXT PRIMARY KEY,
      name TEXT NOT NULL,
      topic TEXT NOT NULL UNIQUE,
      type TEXT NOT NULL CHECK(type IN ('iphone', 'windows', 'mac', 'web', 'ipad', 'android')),
      icon TEXT NOT NULL DEFAULT 'laptop',
      created_at TEXT NOT NULL
    );
  `);

  const stmts = {
    listAll: db.prepare('SELECT id, name, topic, type, icon, created_at FROM devices ORDER BY created_at ASC'),
    listExcludingType: db.prepare('SELECT id, name, topic, type, icon, created_at FROM devices WHERE type != ? ORDER BY created_at ASC'),
    getById: db.prepare('SELECT id, name, topic, type, icon, created_at FROM devices WHERE id = ?'),
    insert: db.prepare('INSERT INTO devices (id, name, topic, type, icon, created_at) VALUES (@id, @name, @topic, @type, @icon, @created_at)'),
    update: db.prepare('UPDATE devices SET name = @name, type = @type, icon = @icon WHERE id = @id'),
    remove: db.prepare('DELETE FROM devices WHERE id = ?')
  };

  return {
    db,
    listDevices(excludeType = null) {
      if (excludeType) {
        return stmts.listExcludingType.all(excludeType);
      }
      return stmts.listAll.all();
    },
    getDevice(id) {
      return stmts.getById.get(id) || null;
    },
    createDevice({ name, type = 'web', icon = null }) {
      const normalizedType = String(type || 'web').toLowerCase();
      if (!ALLOWED_DEVICE_TYPES.has(normalizedType)) {
        throw new Error(`Invalid device type: ${type}`);
      }
      const cleanName = String(name || '').trim();
      if (!cleanName) {
        throw new Error('Device name is required');
      }
      if (cleanName.length > 64) {
        throw new Error('Device name must be 64 characters or less');
      }

      const id = crypto.randomUUID();
      const topic = `drop-${crypto.randomBytes(6).toString('hex')}`;
      const chosenIcon = (icon && String(icon).trim()) || DEFAULT_ICON_BY_TYPE[normalizedType] || 'laptop';
      const createdAt = new Date().toISOString();

      const record = {
        id,
        name: cleanName,
        topic,
        type: normalizedType,
        icon: chosenIcon.slice(0, 32),
        created_at: createdAt
      };
      stmts.insert.run(record);
      return record;
    },
    updateDevice(id, patch) {
      const existing = stmts.getById.get(id);
      if (!existing) return null;

      let nextName = existing.name;
      if (patch.name !== undefined) {
        const trimmed = String(patch.name).trim();
        if (!trimmed) throw new Error('Device name cannot be empty');
        if (trimmed.length > 64) throw new Error('Device name must be 64 characters or less');
        nextName = trimmed;
      }

      let nextType = existing.type;
      if (patch.type !== undefined) {
        const normalized = String(patch.type).toLowerCase();
        if (!ALLOWED_DEVICE_TYPES.has(normalized)) {
          throw new Error(`Invalid device type: ${patch.type}`);
        }
        nextType = normalized;
      }

      let nextIcon = existing.icon;
      if (patch.icon !== undefined) {
        const trimmedIcon = String(patch.icon).trim();
        nextIcon = trimmedIcon ? trimmedIcon.slice(0, 32) : DEFAULT_ICON_BY_TYPE[nextType];
      }

      stmts.update.run({
        id,
        name: nextName,
        type: nextType,
        icon: nextIcon
      });
      return stmts.getById.get(id);
    },
    deleteDevice(id) {
      const res = stmts.remove.run(id);
      return res.changes > 0;
    },
    close() {
      db.close();
    }
  };
}
