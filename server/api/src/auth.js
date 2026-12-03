import crypto from 'node:crypto';

function sha256(str) {
  return crypto.createHash('sha256').update(String(str)).digest();
}

export function safeEqual(a, b) {
  if (typeof a !== 'string' || typeof b !== 'string' || !a || !b) {
    return false;
  }
  return crypto.timingSafeEqual(sha256(a), sha256(b));
}

export function hashPasscode(passcode) {
  const salt = crypto.randomBytes(16).toString('hex');
  const derived = crypto.scryptSync(String(passcode), salt, 64).toString('hex');
  return `scrypt:${salt}:${derived}`;
}

export function verifyPasscode(passcode, storedHash) {
  if (typeof passcode !== 'string' || typeof storedHash !== 'string') {
    return false;
  }
  const sep = storedHash.includes(':') ? ':' : '$';
  const parts = storedHash.split(sep);
  if (parts.length !== 3 || parts[0] !== 'scrypt') {
    return false;
  }
  const [, salt, expectedHex] = parts;
  if (!salt || !expectedHex || expectedHex.length % 2 !== 0) {
    return false;
  }
  try {
    const derived = crypto.scryptSync(passcode, salt, 64);
    const expected = Buffer.from(expectedHex, 'hex');
    if (derived.length !== expected.length) return false;
    return crypto.timingSafeEqual(derived, expected);
  } catch {
    return false;
  }
}

function base64UrlEncode(input) {
  const buf = Buffer.isBuffer(input) ? input : Buffer.from(String(input), 'utf8');
  return buf.toString('base64').replace(/=/g, '').replace(/\+/g, '-').replace(/\//g, '_');
}

function base64UrlDecode(str) {
  const padded = str.replace(/-/g, '+').replace(/_/g, '/') + '='.repeat((4 - (str.length % 4)) % 4);
  return Buffer.from(padded, 'base64').toString('utf8');
}

export function signJwt(payload, secret, ttlSeconds = 604800) {
  if (!secret) throw new Error('JWT_SECRET is not configured');
  const now = Math.floor(Date.now() / 1000);
  const fullPayload = {
    ...payload,
    iat: now,
    exp: now + ttlSeconds,
    jti: crypto.randomBytes(12).toString('hex')
  };
  const headerB64 = base64UrlEncode(JSON.stringify({ alg: 'HS256', typ: 'JWT' }));
  const payloadB64 = base64UrlEncode(JSON.stringify(fullPayload));
  const data = `${headerB64}.${payloadB64}`;
  const sig = base64UrlEncode(crypto.createHmac('sha256', secret).update(data).digest());
  return `${data}.${sig}`;
}

export function verifyJwt(token, secret) {
  if (!token || !secret || typeof token !== 'string') return null;
  const parts = token.split('.');
  if (parts.length !== 3) return null;
  const [headerB64, payloadB64, sigB64] = parts;
  const data = `${headerB64}.${payloadB64}`;
  const expectedSig = base64UrlEncode(crypto.createHmac('sha256', secret).update(data).digest());
  if (!safeEqual(sigB64, expectedSig)) return null;

  try {
    const header = JSON.parse(base64UrlDecode(headerB64));
    if (header.alg !== 'HS256') return null;
    const payload = JSON.parse(base64UrlDecode(payloadB64));
    const now = Math.floor(Date.now() / 1000);
    if (typeof payload.exp !== 'number' || payload.exp <= now) {
      return null;
    }
    return payload;
  } catch {
    return null;
  }
}

export function createLoginRateLimiter({ maxAttempts = 5, windowMs = 15 * 60 * 1000 } = {}) {
  const buckets = new Map();

  function prune(now) {
    if (buckets.size > 5000) {
      for (const [k, v] of buckets.entries()) {
        if (v.resetAt <= now) buckets.delete(k);
      }
    }
  }

  return {
    checkAndIncrement(ip, now = Date.now()) {
      prune(now);
      const key = String(ip || 'unknown');
      let entry = buckets.get(key);
      if (!entry || entry.resetAt <= now) {
        entry = { count: 0, resetAt: now + windowMs };
      }
      if (entry.count >= maxAttempts) {
        const retryAfterSeconds = Math.max(1, Math.ceil((entry.resetAt - now) / 1000));
        return { allowed: false, remaining: 0, retryAfterSeconds };
      }
      entry.count += 1;
      buckets.set(key, entry);
      return {
        allowed: true,
        remaining: Math.max(0, maxAttempts - entry.count),
        retryAfterSeconds: Math.ceil((entry.resetAt - now) / 1000)
      };
    },
    reset(ip) {
      buckets.delete(String(ip || 'unknown'));
    }
  };
}

export function getClientIp(req) {
  const cfIp = req.headers['cf-connecting-ip'];
  if (typeof cfIp === 'string' && cfIp.trim()) {
    return cfIp.trim();
  }
  const xff = req.headers['x-forwarded-for'];
  if (typeof xff === 'string' && xff.trim()) {
    return xff.split(',')[0].trim();
  }
  return req.ip || 'unknown';
}

export async function mintNtfyCredentials({
  ntfyUrl,
  ntfyUser,
  ntfyPassword,
  ttlSeconds = 604800,
  label = 'aerodrop-web'
}) {
  const basic = Buffer.from(`${ntfyUser}:${ntfyPassword}`, 'utf8').toString('base64');
  const expiresUnix = Math.floor(Date.now() / 1000) + ttlSeconds;

  // Attempt to mint a scoped Bearer token directly from ntfy's HTTP account API
  if (ntfyUrl && ntfyPassword) {
    try {
      const resp = await fetch(`${ntfyUrl.replace(/\/$/, '')}/v1/account/token`, {
        method: 'POST',
        headers: {
          Authorization: `Basic ${basic}`,
          'Content-Type': 'application/json'
        },
        body: JSON.stringify({
          label,
          expires: expiresUnix
        })
      });

      if (resp.ok) {
        const data = await resp.json();
        if (data && data.token) {
          const authHeader = `Bearer ${data.token}`;
          const authParam = Buffer.from(authHeader, 'utf8').toString('base64');
          return {
            token: data.token,
            authHeader,
            authParam,
            expiresAt: data.expires || expiresUnix
          };
        }
      }
    } catch {
      // Fallback below if ntfy token API is unavailable
    }
  }

  // Fallback to Basic credentials only if token mint endpoint fails
  const authHeader = `Basic ${basic}`;
  return {
    token: null,
    authHeader,
    authParam: Buffer.from(authHeader, 'utf8').toString('base64'),
    expiresAt: expiresUnix
  };
}
