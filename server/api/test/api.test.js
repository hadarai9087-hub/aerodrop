import test from 'node:test';
import assert from 'node:assert/strict';
import { buildApp } from '../src/index.js';
import { hashPasscode, signJwt, verifyJwt } from '../src/auth.js';

function createTestContext(overrides = {}) {
  const passcode = 'test-pass-2026';
  const apiKey = 'test-api-key-998877665544332211';
  const jwtSecret = 'test-jwt-secret-aabbccddeeff001122';

  const { fastify } = buildApp({
    logger: false,
    config: {
      dbPath: ':memory:',
      adminPasscodeHash: hashPasscode(passcode),
      apiKey,
      jwtSecret,
      ntfyUser: 'aerodrop',
      ntfyPassword: 'internal-password',
      loginRateLimitMax: 5,
      loginRateLimitWindowMs: 900000,
      ...overrides
    },
    mintCredentials: async () => ({
      token: 'tk_test_token_123',
      authHeader: 'Bearer tk_test_token_123',
      authParam: Buffer.from('Bearer tk_test_token_123').toString('base64'),
      expiresAt: Math.floor(Date.now() / 1000) + 3600
    })
  });

  return { fastify, passcode, apiKey, jwtSecret };
}

test('health endpoint returns ok without auth', async () => {
  const { fastify } = createTestContext();
  try {
    const res = await fastify.inject({ method: 'GET', url: '/api/health' });
    assert.equal(res.statusCode, 200);
    assert.deepEqual(res.json(), { status: 'ok', service: 'aerodrop-api' });
  } finally {
    await fastify.close();
  }
});

test('auth login issues JWT + ntfy token and rate-limits after 5 failures', async () => {
  const { fastify, passcode, jwtSecret } = createTestContext();
  try {
    // 5 failed attempts from attacker IP
    for (let i = 0; i < 5; i++) {
      const bad = await fastify.inject({
        method: 'POST',
        url: '/api/auth/login',
        headers: { 'cf-connecting-ip': '203.0.113.10' },
        payload: { passcode: 'wrong-code' }
      });
      assert.equal(bad.statusCode, 401);
    }

    // 6th attempt must return 429 with Retry-After
    const blocked = await fastify.inject({
      method: 'POST',
      url: '/api/auth/login',
      headers: { 'cf-connecting-ip': '203.0.113.10' },
      payload: { passcode }
    });
    assert.equal(blocked.statusCode, 429);
    assert.ok(Number(blocked.headers['retry-after']) > 0);

    // Different IP still succeeds cleanly
    const ok = await fastify.inject({
      method: 'POST',
      url: '/api/auth/login',
      headers: { 'cf-connecting-ip': '203.0.113.11' },
      payload: { passcode }
    });
    assert.equal(ok.statusCode, 200);
    const body = ok.json();
    assert.ok(body.token);
    assert.equal(body.ntfy.token, 'tk_test_token_123');
    assert.equal(verifyJwt(body.token, jwtSecret).sub, 'admin');
  } finally {
    await fastify.close();
  }
});

test('devices CRUD, shortcuts format, Hebrew names, and auth protection', async () => {
  const { fastify, passcode, apiKey } = createTestContext();
  try {
    // Unauthenticated requests are rejected
    const unauth = await fastify.inject({ method: 'GET', url: '/api/devices' });
    assert.equal(unauth.statusCode, 401);

    // Login to get JWT
    const loginRes = await fastify.inject({
      method: 'POST',
      url: '/api/auth/login',
      payload: { passcode }
    });
    const { token } = loginRes.json();

    // Create Windows & iPhone devices (with Hebrew name)
    const winRes = await fastify.inject({
      method: 'POST',
      url: '/api/devices',
      headers: { authorization: `Bearer ${token}` },
      payload: { name: 'מחשב עבודה', type: 'windows', icon: 'monitor' }
    });
    assert.equal(winRes.statusCode, 201);
    const winDev = winRes.json();
    assert.match(winDev.topic, /^drop-[a-f0-9]{12}$/);
    assert.equal(winDev.name, 'מחשב עבודה');
    assert.equal(winDev.type, 'windows');

    const iphoneRes = await fastify.inject({
      method: 'POST',
      url: '/api/devices',
      headers: { authorization: `Bearer ${token}` },
      payload: { name: 'iPhone 16 Pro', type: 'iphone' }
    });
    assert.equal(iphoneRes.statusCode, 201);
    const iphoneDev = iphoneRes.json();
    assert.match(iphoneDev.topic, /^drop-[a-f0-9]{12}$/);

    // Invalid device type rejected
    const badType = await fastify.inject({
      method: 'POST',
      url: '/api/devices',
      headers: { authorization: `Bearer ${token}` },
      payload: { name: 'Toaster', type: 'smartfridge' }
    });
    assert.equal(badType.statusCode, 400);

    // Shortcuts format with X-API-Key excludes iphone and returns flat dictionary
    const shortcutsRes = await fastify.inject({
      method: 'GET',
      url: '/api/devices?format=shortcuts&exclude_type=iphone',
      headers: { 'x-api-key': apiKey }
    });
    assert.equal(shortcutsRes.statusCode, 200);
    assert.deepEqual(shortcutsRes.json(), {
      'מחשב עבודה': winDev.topic
    });

    const targetsRes = await fastify.inject({
      method: 'GET',
      url: '/api/devices?format=targets&exclude_type=iphone',
      headers: { 'x-api-key': apiKey }
    });
    assert.equal(targetsRes.statusCode, 200);
    assert.deepEqual(targetsRes.json(), {
      targets: ['מחשב עבודה'],
      'מחשב עבודה': winDev.topic
    });

    // Patch device name
    const patchRes = await fastify.inject({
      method: 'PATCH',
      url: `/api/devices/${winDev.id}`,
      headers: { authorization: `Bearer ${token}` },
      payload: { name: 'Laptop Studio', icon: 'laptop' }
    });
    assert.equal(patchRes.statusCode, 200);
    assert.equal(patchRes.json().name, 'Laptop Studio');
    assert.equal(patchRes.json().topic, winDev.topic);

    // Delete device
    const delRes = await fastify.inject({
      method: 'DELETE',
      url: `/api/devices/${iphoneDev.id}`,
      headers: { authorization: `Bearer ${token}` }
    });
    assert.equal(delRes.statusCode, 200);

    const missingDel = await fastify.inject({
      method: 'DELETE',
      url: `/api/devices/${iphoneDev.id}`,
      headers: { authorization: `Bearer ${token}` }
    });
    assert.equal(missingDel.statusCode, 404);
  } finally {
    await fastify.close();
  }
});

test('internal ntfy-auth validates X-API-Key and rejects invalid keys', async () => {
  const { fastify, apiKey } = createTestContext();
  try {
    const denied = await fastify.inject({
      method: 'GET',
      url: '/api/internal/ntfy-auth',
      headers: { 'x-api-key': 'wrong' }
    });
    assert.equal(denied.statusCode, 401);

    const allowed = await fastify.inject({
      method: 'GET',
      url: '/api/internal/ntfy-auth',
      headers: { 'x-api-key': apiKey }
    });
    assert.equal(allowed.statusCode, 200);
    assert.match(allowed.headers.authorization, /^Basic /);
  } finally {
    await fastify.close();
  }
});

test('expired JWT is rejected', async () => {
  const { fastify, jwtSecret } = createTestContext();
  try {
    const expired = signJwt({ sub: 'admin' }, jwtSecret, -10);
    const res = await fastify.inject({
      method: 'GET',
      url: '/api/devices',
      headers: { authorization: `Bearer ${expired}` }
    });
    assert.equal(res.statusCode, 401);
  } finally {
    await fastify.close();
  }
});

test('client-key endpoint requires Vault JWT session and rejects X-API-Key or unauth', async () => {
  const { fastify, passcode, apiKey } = createTestContext();
  try {
    const unauth = await fastify.inject({ method: 'GET', url: '/api/auth/client-key' });
    assert.equal(unauth.statusCode, 401);

    const apiKeyOnly = await fastify.inject({
      method: 'GET',
      url: '/api/auth/client-key',
      headers: { 'x-api-key': apiKey }
    });
    assert.equal(apiKeyOnly.statusCode, 403);

    const loginRes = await fastify.inject({
      method: 'POST',
      url: '/api/auth/login',
      payload: { passcode }
    });
    const { token } = loginRes.json();

    const ok = await fastify.inject({
      method: 'GET',
      url: '/api/auth/client-key',
      headers: { authorization: `Bearer ${token}` }
    });
    assert.equal(ok.statusCode, 200);
    assert.deepEqual(ok.json(), { apiKey });
  } finally {
    await fastify.close();
  }
});
