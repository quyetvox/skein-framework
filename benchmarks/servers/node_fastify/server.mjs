import crypto from 'node:crypto';
import Fastify from 'fastify';

const MAX_BODY_BYTES = 1024 * 1024;
const DEFAULT_ITERATIONS = 20000;
const MAX_ITERATIONS = 200000;
const PORT = Number(process.env.PORT || 8080);

const app = Fastify({
  logger: false,
  bodyLimit: MAX_BODY_BYTES,
  connectionTimeout: 15000,
  requestTimeout: 30000,
});

app.addHook('onSend', async (_req, reply, payload) => {
  reply.header('x-content-type-options', 'nosniff');
  reply.header('x-frame-options', 'DENY');
  reply.header('referrer-policy', 'no-referrer');
  return payload;
});

app.setErrorHandler((err, _req, reply) => {
  const status = err.statusCode && err.statusCode >= 400 && err.statusCode < 500
    ? err.statusCode
    : 500;
  const detail = status === 500 ? 'Internal server error.' : err.message;
  reply.code(status).send({ status, detail });
});

app.get('/healthz', async () => ({ ok: true }));

app.get('/v1/items/:id', async (req, reply) => {
  const id = String(req.params.id || '').trim();
  if (!id) {
    return reply.code(400).send({ status: 400, detail: 'Invalid item id.' });
  }
  if (req.query.verbose === 'true') {
    return {
      id,
      name: `item-${id}`,
      priceCents: 1999,
      inStock: true,
      tags: ['backend', 'benchmark', 'node'],
    };
  }
  return { id, name: `item-${id}` };
});

app.post('/v1/orders', async (req, reply) => {
  const body = req.body;
  if (!body || typeof body !== 'object' || Array.isArray(body)) {
    return reply.code(400).send({ status: 400, detail: 'Expected JSON object.' });
  }
  const customerId = typeof body.customerId === 'string' ? body.customerId.trim() : '';
  const sku = typeof body.sku === 'string' ? body.sku.trim() : '';
  const quantity = body.quantity;

  const errors = {};
  if (!customerId || customerId.length > 64) {
    errors.customerId = ['must be 1..64 characters'];
  }
  if (!sku || sku.length > 64) {
    errors.sku = ['must be 1..64 characters'];
  }
  if (!Number.isInteger(quantity) || quantity < 1 || quantity > 1000) {
    errors.quantity = ['must be an integer in [1, 1000]'];
  }
  if (Object.keys(errors).length > 0) {
    return reply.code(400).send({ status: 400, errors });
  }
  return reply.code(201).send({
    orderId: `ord-${customerId}-${sku}`,
    customerId,
    sku,
    quantity,
    totalCents: quantity * 1999,
    status: 'created',
  });
});

app.post('/v1/hash', async (req, reply) => {
  const body = req.body;
  if (!body || typeof body !== 'object' || Array.isArray(body)) {
    return reply.code(400).send({ status: 400, detail: 'Expected JSON object.' });
  }
  const password = typeof body.password === 'string' ? body.password : '';
  const salt = typeof body.salt === 'string' ? body.salt : '';
  const iterations = Number.isInteger(body.iterations) ? body.iterations : DEFAULT_ITERATIONS;

  if (!password || !salt) {
    return reply.code(400).send({ status: 400, detail: 'password and salt are required.' });
  }
  if (iterations < 1 || iterations > MAX_ITERATIONS) {
    return reply.code(400).send({ status: 400, detail: 'iterations out of range.' });
  }

  // Uses Node's standard async pbkdf2 (libuv threadpool)
  const hex = await new Promise((resolve, reject) => {
    crypto.pbkdf2(password, salt, iterations, 32, 'sha256', (err, dk) => {
      if (err) reject(err);
      else resolve(dk.toString('hex'));
    });
  });

  return { algorithm: 'pbkdf2-sha256', hex, iterations };
});

await app.listen({ host: '127.0.0.1', port: PORT });
console.log(`node-fastify listening on http://127.0.0.1:${PORT}`);
