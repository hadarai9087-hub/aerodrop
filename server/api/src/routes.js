import {
  verifyPasscode,
  safeEqual,
  signJwt,
  verifyJwt,
  getClientIp,
  createLoginRateLimiter,
  mintNtfyCredentials
} from './auth.js';

export function registerRoutes(fastify, { store, config, mintCredentials = mintNtfyCredentials }) {
  const rateLimiter = createLoginRateLimiter({
    maxAttempts: config.loginRateLimitMax,
    windowMs: config.loginRateLimitWindowMs
  });

  const jwtTtlSeconds = config.jwtTtlSeconds || 604800;

  async function requireAuth(request, reply) {
    const apiKeyHeader = request.headers['x-api-key'];
    if (typeof apiKeyHeader === 'string' && apiKeyHeader) {
      if (safeEqual(apiKeyHeader, config.apiKey)) {
        request.auth = { kind: 'apikey', sub: 'native-client' };
        return;
      }
      return reply.code(401).send({ error: 'Invalid API key' });
    }

    const authHeader = request.headers.authorization;
    if (typeof authHeader === 'string' && authHeader.startsWith('Bearer ')) {
      const token = authHeader.slice(7).trim();
      const claims = verifyJwt(token, config.jwtSecret);
      if (claims) {
        request.auth = { kind: 'jwt', sub: claims.sub || 'admin' };
        return;
      }
      return reply.code(401).send({ error: 'Invalid or expired session token' });
    }

    return reply.code(401).send({ error: 'Authentication required' });
  }

  fastify.get('/api/health', async () => {
    return { status: 'ok', service: 'aerodrop-api' };
  });

  // Internal Caddy forward_auth endpoint for native X-API-Key clients hitting ntfy routes
  fastify.get('/api/internal/ntfy-auth', async (request, reply) => {
    const apiKeyHeader = request.headers['x-api-key'];
    if (typeof apiKeyHeader !== 'string' || !safeEqual(apiKeyHeader, config.apiKey)) {
      return reply.code(401).send({ error: 'Invalid API key' });
    }
    const basic = Buffer.from(`${config.ntfyUser}:${config.ntfyPassword}`, 'utf8').toString('base64');
    reply.header('Authorization', `Basic ${basic}`);
    return reply.code(200).send({ ok: true });
  });

  fastify.post('/api/auth/login', async (request, reply) => {
    const clientIp = getClientIp(request);
    const limit = rateLimiter.checkAndIncrement(clientIp);
    if (!limit.allowed) {
      reply.header('Retry-After', String(limit.retryAfterSeconds));
      return reply.code(429).send({
        error: 'Too many login attempts. Please try again later.',
        retryAfterSeconds: limit.retryAfterSeconds
      });
    }

    const body = request.body || {};
    const passcode = typeof body.passcode === 'string'
      ? body.passcode
      : (typeof body.password === 'string' ? body.password : '');

    if (!passcode || !verifyPasscode(passcode, config.adminPasscodeHash)) {
      return reply.code(401).send({ error: 'Invalid passcode' });
    }

    rateLimiter.reset(clientIp);

    const jwtToken = signJwt({ sub: 'admin' }, config.jwtSecret, jwtTtlSeconds);
    const ntfyCreds = await mintCredentials({
      ntfyUrl: config.ntfyInternalUrl,
      ntfyUser: config.ntfyUser,
      ntfyPassword: config.ntfyPassword,
      ttlSeconds: jwtTtlSeconds,
      label: `web-${Date.now()}`
    });

    return {
      token: jwtToken,
      expiresIn: jwtTtlSeconds,
      ntfy: ntfyCreds
    };
  });

  fastify.get('/api/auth/session', { preHandler: requireAuth }, async (request) => {
    const ntfyCreds = await mintCredentials({
      ntfyUrl: config.ntfyInternalUrl,
      ntfyUser: config.ntfyUser,
      ntfyPassword: config.ntfyPassword,
      ttlSeconds: jwtTtlSeconds,
      label: `session-${Date.now()}`
    });

    return {
      authenticated: true,
      authKind: request.auth.kind,
      ntfy: ntfyCreds
    };
  });

  // Return device API key only to an already-unlocked Web Vault JWT session (never cached unauthenticated)
  fastify.get('/api/auth/client-key', { preHandler: requireAuth }, async (request, reply) => {
    if (request.auth?.kind !== 'jwt') {
      return reply.code(403).send({ error: 'Vault session required' });
    }
    return { apiKey: config.apiKey };
  });

  fastify.get('/api/devices', { preHandler: requireAuth }, async (request) => {
    const excludeType = request.query?.exclude_type
      ? String(request.query.exclude_type).trim().toLowerCase()
      : null;
    const format = request.query?.format ? String(request.query.format).trim().toLowerCase() : null;

    const devices = store.listDevices(excludeType);

    if (format === 'shortcuts' || format === 'targets') {
      const mapping = {};
      const targets = [];
      for (const dev of devices) {
        let label = dev.name;
        if ((format === 'targets' && label === 'targets') || Object.prototype.hasOwnProperty.call(mapping, label)) {
          label = `${dev.name} (${dev.topic.slice(-4)})`;
        }
        mapping[label] = dev.topic;
        targets.push(label);
      }
      if (format === 'targets') {
        return { targets, ...mapping };
      }
      return mapping;
    }

    return { devices };
  });

  fastify.post('/api/devices', { preHandler: requireAuth }, async (request, reply) => {
    try {
      const { name, type, icon } = request.body || {};
      const created = store.createDevice({ name, type, icon });
      return reply.code(201).send(created);
    } catch (err) {
      return reply.code(400).send({ error: err.message });
    }
  });

  fastify.patch('/api/devices/:id', { preHandler: requireAuth }, async (request, reply) => {
    try {
      const updated = store.updateDevice(request.params.id, request.body || {});
      if (!updated) {
        return reply.code(404).send({ error: 'Device not found' });
      }
      return updated;
    } catch (err) {
      return reply.code(400).send({ error: err.message });
    }
  });

  fastify.delete('/api/devices/:id', { preHandler: requireAuth }, async (request, reply) => {
    const deleted = store.deleteDevice(request.params.id);
    if (!deleted) {
      return reply.code(404).send({ error: 'Device not found' });
    }
    return { deleted: true, id: request.params.id };
  });
}
