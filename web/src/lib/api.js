const STORAGE_KEYS = {
  jwt: 'aerodrop_jwt',
  ntfyHeader: 'aerodrop_ntfy_auth',
  baseUrl: 'aerodrop_base_url',
  selectedDevice: 'aerodrop_selected_device'
};

export function getConfiguredBaseUrl() {
  const envUrl = (import.meta.env.VITE_API_BASE_URL || '').trim().replace(/\/+$/, '');
  if (envUrl) return envUrl;
  const saved = (localStorage.getItem(STORAGE_KEYS.baseUrl) || '').trim().replace(/\/+$/, '');
  return saved;
}

export function saveCustomBaseUrl(url) {
  const clean = String(url || '').trim().replace(/\/+$/, '');
  if (clean) {
    localStorage.setItem(STORAGE_KEYS.baseUrl, clean);
  } else {
    localStorage.removeItem(STORAGE_KEYS.baseUrl);
  }
  return clean;
}

export function hasEnvBaseUrl() {
  return Boolean((import.meta.env.VITE_API_BASE_URL || '').trim());
}

export function getClientRepo() {
  return (import.meta.env.VITE_CLIENT_REPO || 'hadarai9087-hub/aerodrop')
    .trim()
    .replace(/^\/+|\/+$/g, '');
}

export function getSavedSession() {
  const jwt = localStorage.getItem(STORAGE_KEYS.jwt) || '';
  const ntfyAuthHeader = localStorage.getItem(STORAGE_KEYS.ntfyHeader) || '';
  if (!jwt || !ntfyAuthHeader) return null;
  return { jwt, ntfyAuthHeader };
}

export function saveSession(jwt, ntfyAuthHeader) {
  localStorage.setItem(STORAGE_KEYS.jwt, jwt);
  localStorage.setItem(STORAGE_KEYS.ntfyHeader, ntfyAuthHeader);
}

export function clearSession() {
  localStorage.removeItem(STORAGE_KEYS.jwt);
  localStorage.removeItem(STORAGE_KEYS.ntfyHeader);
}

export function getSavedSelectedDeviceId() {
  return localStorage.getItem(STORAGE_KEYS.selectedDevice) || '';
}

export function saveSelectedDeviceId(id) {
  if (id) {
    localStorage.setItem(STORAGE_KEYS.selectedDevice, id);
  } else {
    localStorage.removeItem(STORAGE_KEYS.selectedDevice);
  }
}

async function apiRequest(baseUrl, path, { method = 'GET', token = '', body = null } = {}) {
  if (!baseUrl) {
    throw new Error('Server URL is not configured.');
  }
  const headers = {};
  if (token) {
    headers.Authorization = `Bearer ${token}`;
  }
  if (body !== null) {
    headers['Content-Type'] = 'application/json';
  }

  const res = await fetch(`${baseUrl}${path}`, {
    method,
    headers,
    body: body !== null ? JSON.stringify(body) : undefined
  });

  const data = await res.json().catch(() => ({}));
  if (!res.ok) {
    const err = new Error(data.error || `Request failed (${res.status})`);
    err.status = res.status;
    err.retryAfterSeconds = data.retryAfterSeconds || Number(res.headers.get('Retry-After')) || 0;
    throw err;
  }
  return data;
}

export async function loginWithPasscode(baseUrl, passcode) {
  return apiRequest(baseUrl, '/api/auth/login', {
    method: 'POST',
    body: { passcode }
  });
}

export async function verifySession(baseUrl, token) {
  return apiRequest(baseUrl, '/api/auth/session', {
    method: 'GET',
    token
  });
}

export async function fetchClientKey(baseUrl, token) {
  const data = await apiRequest(baseUrl, '/api/auth/client-key', {
    method: 'GET',
    token
  });
  return typeof data?.apiKey === 'string' ? data.apiKey : '';
}

export async function listDevices(baseUrl, token) {
  const data = await apiRequest(baseUrl, '/api/devices', {
    method: 'GET',
    token
  });
  return Array.isArray(data.devices) ? data.devices : [];
}

export async function createDevice(baseUrl, token, payload) {
  return apiRequest(baseUrl, '/api/devices', {
    method: 'POST',
    token,
    body: payload
  });
}

export async function updateDevice(baseUrl, token, id, payload) {
  return apiRequest(baseUrl, `/api/devices/${encodeURIComponent(id)}`, {
    method: 'PATCH',
    token,
    body: payload
  });
}

export async function deleteDevice(baseUrl, token, id) {
  return apiRequest(baseUrl, `/api/devices/${encodeURIComponent(id)}`, {
    method: 'DELETE',
    token
  });
}

export async function sendTextOrUrl({ baseUrl, ntfyAuthHeader, topic, text, signal }) {
  const url = `${baseUrl}/${encodeURIComponent(topic)}`;
  const res = await fetch(url, {
    method: 'POST',
    headers: {
      Authorization: ntfyAuthHeader,
      'Content-Type': 'text/plain; charset=utf-8',
      Title: 'AeroDrop Web',
      Tags: 'aerodrop,web'
    },
    body: text,
    signal
  });
  if (!res.ok) {
    const err = new Error(`Failed to send message (${res.status})`);
    err.status = res.status;
    throw err;
  }
  return res.json().catch(() => ({ ok: true }));
}

export function uploadFileXHR({ baseUrl, ntfyAuthHeader, topic, file, onProgress }) {
  const xhr = new XMLHttpRequest();
  const safeName = file.name || `AeroDrop_${Date.now()}.bin`;
  // Mandatory UTF-8 filename via query parameter; never set Filename header
  const url = `${baseUrl}/${encodeURIComponent(topic)}?filename=${encodeURIComponent(safeName)}`;

  let lastTime = performance.now();
  let lastLoaded = 0;
  let smoothedBps = 0;

  const promise = new Promise((resolve, reject) => {
    xhr.open('PUT', url, true);
    xhr.setRequestHeader('Authorization', ntfyAuthHeader);
    xhr.setRequestHeader('Title', 'AeroDrop Web');
    xhr.setRequestHeader('Tags', 'aerodrop,web');

    xhr.upload.onprogress = (event) => {
      if (!event.lengthComputable) return;
      const now = performance.now();
      const dt = (now - lastTime) / 1000;
      if (dt >= 0.12 || event.loaded === event.total) {
        const deltaBytes = event.loaded - lastLoaded;
        const instantBps = dt > 0 ? deltaBytes / dt : 0;
        smoothedBps = smoothedBps === 0 ? instantBps : smoothedBps * 0.65 + instantBps * 0.35;
        lastTime = now;
        lastLoaded = event.loaded;
      }

      const percent = event.total > 0 ? Math.min(100, Math.round((event.loaded / event.total) * 100)) : 0;
      onProgress?.({
        loaded: event.loaded,
        total: event.total,
        percent,
        bytesPerSecond: smoothedBps
      });
    };

    xhr.onload = () => {
      if (xhr.status >= 200 && xhr.status < 300) {
        onProgress?.({
          loaded: file.size,
          total: file.size,
          percent: 100,
          bytesPerSecond: smoothedBps
        });
        resolve();
      } else {
        const err = new Error(
          xhr.status === 413
            ? 'File exceeds server size limit'
            : xhr.status === 401 || xhr.status === 403
              ? 'Session expired — unlock again'
              : `Upload failed (${xhr.status})`
        );
        err.status = xhr.status;
        reject(err);
      }
    };

    xhr.onerror = () => reject(new Error('Network error while uploading'));
    xhr.onabort = () => {
      const err = new Error('Upload canceled');
      err.aborted = true;
      reject(err);
    };

    xhr.send(file);
  });

  return {
    promise,
    abort: () => xhr.abort()
  };
}

export function formatBytes(bytes) {
  if (!Number.isFinite(bytes) || bytes <= 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB'];
  const i = Math.min(units.length - 1, Math.floor(Math.log(bytes) / Math.log(1024)));
  const val = bytes / 1024 ** i;
  return `${val >= 100 || i === 0 ? Math.round(val) : val.toFixed(1)} ${units[i]}`;
}

export function formatSpeed(bps) {
  if (!Number.isFinite(bps) || bps <= 0) return '';
  return `${formatBytes(bps)}/s`;
}
