import Fastify from 'fastify';
import { createDatabase } from './db.js';
import { registerRoutes } from './routes.js';

export function buildApp(options = {}) {
  const config = {
    port: Number(process.env.PORT || 3000),
    dbPath: process.env.DB_PATH || '/data/aerodrop.db',
    adminPasscodeHash: process.env.ADMIN_PASSCODE_HASH || '',
    apiKey: process.env.API_KEY || '',
    jwtSecret: process.env.JWT_SECRET || '',
    ntfyInternalUrl: process.env.NTFY_INTERNAL_URL || 'http://ntfy:80',
    ntfyUser: process.env.NTFY_INTERNAL_USER || 'aerodrop',
    ntfyPassword: process.env.NTFY_INTERNAL_PASSWORD || '',
    loginRateLimitMax: Number(process.env.LOGIN_RATE_LIMIT_MAX || 5),
    loginRateLimitWindowMs: Number(process.env.LOGIN_RATE_LIMIT_WINDOW_MS || 900000),
    jwtTtlSeconds: Number(process.env.JWT_TTL_SECONDS || 604800),
    ...options.config
  };

  const fastify = Fastify({
    logger: options.logger ?? true,
    trustProxy: true
  });

  const store = createDatabase(config.dbPath);
  registerRoutes(fastify, {
    store,
    config,
    mintCredentials: options.mintCredentials
  });

  fastify.addHook('onClose', async () => {
    store.close();
  });

  return { fastify, store, config };
}

const isMain = process.argv[1] && import.meta.url.endsWith(process.argv[1].replace(/\\/g, '/'));
if (isMain || process.argv[1]?.endsWith('index.js')) {
  const { fastify, config } = buildApp();
  if (!config.adminPasscodeHash || !config.apiKey || !config.jwtSecret) {
    fastify.log.warn('One or more required security env vars (ADMIN_PASSCODE_HASH, API_KEY, JWT_SECRET) are empty.');
  }
  fastify.listen({ port: config.port, host: '0.0.0.0' }).catch((err) => {
    fastify.log.error(err);
    process.exit(1);
  });
}
