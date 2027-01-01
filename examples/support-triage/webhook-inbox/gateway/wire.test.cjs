'use strict';

const assert = require('node:assert/strict');
const { spawn, execFileSync } = require('node:child_process');
const { once } = require('node:events');
const { readFileSync, readdirSync, readlinkSync, statSync } = require('node:fs');
const https = require('node:https');
const { setTimeout: deadline } = require('node:timers/promises');
const { test } = require('node:test');
const { Webhook } = require('standardwebhooks');
const { createIngress } = require('./server.cjs');
const { MAX_BODY } = require('./verify.cjs');

const secret = `whsec_${Buffer.alloc(32, 7).toString('base64')}`;
const signature = new Webhook(secret);
const scope = { tenant: 'tenant-a', endpoint: 'endpoint-a', provider: 'provider-a' };
const path = '/webhooks/support-provider';
const now = () => Math.floor(Date.now() / 1000);
const shape = (overrides = {}) => ({
  id: 'evt_17', type: 'ticket.updated', schema_version: 1, occurred_at: new Date(now() * 1000).toISOString().replace('.000Z', 'Z'),
  data: { ticket_id: 't_17', revision: 7 }, ...overrides,
});
const payload = (value) => Buffer.from(`${JSON.stringify(value, null, 2)}\n`);

function post(port, ca, bytes, options = {}) {
  const time = now();
  const { message = 'msg_17', route = path, signBytes = bytes, chunked = false, extra = {} } = options;
  return new Promise((resolve, reject) => {
    const req = https.request({
      port, host: '127.0.0.1', path: route, method: 'POST', ca, agent: false,
      headers: {
        ...(chunked ? {} : { 'Content-Length': bytes.length }), 'Content-Type': 'application/json',
        'Webhook-Id': message, 'Webhook-Timestamp': time,
        'Webhook-Signature': signature.sign(message, new Date(time * 1000), signBytes), ...extra,
      },
    }, async (res) => {
      try {
        const parts = [];
        for await (const part of res) parts.push(part);
        resolve({ status: res.statusCode, headers: res.headers, body: JSON.parse(Buffer.concat(parts)) });
      } catch (error) { reject(error); }
    });
    req.once('error', reject);
    req.setTimeout(4000, () => req.destroy(new Error('Fixture request timed out')));
    if (chunked) req.write(bytes.subarray(0, bytes.length / 2));
    req.end(chunked ? bytes.subarray(bytes.length / 2) : bytes);
  });
}

function expectProblem(response, status, reason) {
  assert.equal(response.status, status);
  assert.equal(response.headers['content-type'], 'application/problem+json');
  assert.match(response.headers['x-request-id'], /^[a-f0-9]{32}$/);
  assert.deepEqual(Object.keys(response.body).sort(), ['requestId', 'status', 'title', 'type']);
  assert.equal(response.body.type, `urn:bloodapi:problem:${reason}`);
  assert.equal(response.body.status, status);
  assert.equal(response.body.requestId, response.headers['x-request-id']);
}

async function boot(directory) {
  const child = spawn(`${directory}/listener`, [directory], { stdio: ['ignore', 'ignore', 'pipe'] });
  const ready = (async () => {
    let output = '';
    for await (const bytes of child.stderr.iterator({ destroyOnReturn: false })) {
      output += bytes;
      if (output.includes('INBOX_READY\n')) return;
    }
    throw new Error(`Native listener stopped before binding: ${output}`);
  })();
  try {
    await Promise.race([ready, deadline(2000, undefined, { ref: false }).then(() => { throw new Error('Native bind timed out'); })]);
    return child;
  } catch (error) {
    child.kill('SIGKILL');
    throw error;
  }
}

async function stop(child) {
  if (child.exitCode === null && child.signalCode === null) {
    const finished = once(child, 'exit');
    child.kill('SIGTERM');
    await finished;
  }
}

function verifyLinuxBoundary(child, socket) {
  assert.equal(process.platform, 'linux');
  const proc = `/proc/${child.pid}`;
  const ownedSockets = new Set();
  for (const fd of readdirSync(`${proc}/fd`)) {
    try {
      const match = /^socket:\[(\d+)\]$/.exec(readlinkSync(`${proc}/fd/${fd}`));
      if (match) ownedSockets.add(match[1]);
    } catch (error) {
      if (error.code !== 'ENOENT') throw error; // An ephemeral descriptor closed.
    }
  }
  const unix = readFileSync(`${proc}/net/unix`, 'utf8').split('\n');
  assert.ok(unix.some((row) => {
    const fields = row.trim().split(/\s+/);
    return fields[7] === socket && ownedSockets.has(fields[6]);
  }), 'observe the native process owning the expected Unix socket');
  for (const protocol of ['tcp', 'tcp6']) {
    const lines = readFileSync(`${proc}/net/${protocol}`, 'utf8').trimEnd().split('\n').slice(1);
    for (const line of lines) {
      const fields = line.trim().split(/\s+/);
      assert.ok(fields[3] !== '0A' || !ownedSockets.has(fields[9]), 'native listener must not bind TCP');
    }
  }

  const differentUser = `
    const { connect } = require('node:net');
    const [path, owner] = process.argv.slice(1);
    if (String(process.getuid()) === owner) process.exit(2);
    const peer = connect(path);
    peer.once('connect', () => { peer.destroy(); process.exitCode = 3; });
    peer.once('error', (error) => {
      if (error.code === 'EACCES') process.stdout.write('EACCES\\n');
      else { process.stderr.write(error.code + '\\n'); process.exitCode = 4; }
    });
  `;
  const denied = execFileSync('sudo', ['-n', '-u', 'nobody', '--', process.execPath, '-e', differentUser,
    socket, String(process.getuid())], { encoding: 'utf8', timeout: 2500 });
  assert.equal(denied, 'EACCES\n');
  console.log('PASS native Unix socket: separate UID denied, no native TCP listener');
}

test('signed HTTPS intake commits exact bytes in the native SQLite store', { timeout: 12_000 }, async (t) => {
  const directory = process.env.INBOX_WIRE_DIR;
  const socketPath = `${directory}/app.sock`;
  const key = readFileSync(`${directory}/tls.key`);
  const cert = readFileSync(`${directory}/tls.crt`);
  const child = await boot(directory);
  t.after(() => stop(child));
  assert.equal(statSync(directory).mode & 0o777, 0o700);
  const socket = statSync(socketPath);
  assert.ok(socket.isSocket());
  assert.equal(socket.uid, process.getuid());
  assert.equal(socket.mode & 0o077, 0);
  if (process.env.INBOX_VERIFY_LINUX_UID === '1') verifyLinuxBoundary(child, socketPath);
  let clockHealthy = true;
  const ingress = createIngress({
    tls: { key, cert }, socketPath, scope, keys: { current: secret },
    // Test stimulus only. Qualification of an independent clock is separate.
    clock: () => { const sample = now(); return clockHealthy ? { earliest: sample, latest: sample + 1 } : null; },
  }).listen(0, '127.0.0.1');
  t.after(() => new Promise((resolve) => ingress.close(resolve)));
  await once(ingress, 'listening');
  const { port } = ingress.address();
  const send = (bytes, options) => post(port, cert, bytes, options);
  const event = shape();
  const body = payload(event);
  const altered = Buffer.concat([body, Buffer.from('\n')]);
  const query = (statement) => execFileSync('sqlite3', [`${directory}/db`, statement], { encoding: 'utf8' });
  const counts = 'SELECT (SELECT count(*) FROM inbox), (SELECT count(*) FROM pending), (SELECT count(*) FROM effect);';
  query("CREATE TRIGGER deny_insert BEFORE INSERT ON pending BEGIN SELECT RAISE(ABORT, 'synthetic internal failure'); END;");
  expectProblem(await send(body), 503, 'service-unavailable');
  assert.equal(query(counts), '0|0|0\n');
  query('DROP TRIGGER deny_insert;');
  const [ok, duplicate] = await Promise.all([
    send(body, { extra: { 'X-Inbox-Tenant': 'tenant-b' } }), send(body, { chunked: true }),
  ]);
  assert.equal(ok.status, 202);
  assert.deepEqual(ok.body, { event_id: 'evt_17', status: 'accepted' });
  assert.equal(duplicate.status, 202);
  assert.deepEqual(duplicate.body, ok.body);
  expectProblem(await send(altered, { signBytes: body }), 400, 'invalid-signature');
  expectProblem(await send(altered), 409, 'delivery-conflict');
  expectProblem(await send(body, { message: 'msg_other' }), 409, 'delivery-conflict');
  expectProblem(await send(payload({ ...event, id: 'evt_other' })), 409, 'delivery-conflict');
  expectProblem(await send(payload({ ...event, data: { ...event.data, revision: 1.5 } })), 422, 'invalid-event');
  const repeated = Buffer.from(body.toString().replace('"revision": 7', '"rev\\u0069sion": 8, "revision": 7'));
  expectProblem(await send(repeated, { message: 'msg_repeated' }), 422, 'invalid-event');
  expectProblem(await send(payload({ ...event, data: { ...event.data, ticket_id: 'unassigned' } })), 404, 'not-found');
  expectProblem(await send(body, { route: '/internal/webhook-inbox/v1/ticket-updated' }), 404, 'not-found');
  expectProblem(await send(body, { extra: { 'Webhook-Id': ['msg_17', 'other'] } }), 400, 'invalid-headers');
  expectProblem(await send(body, { extra: { 'Content-Encoding': 'gzip' } }), 415, 'unsupported-media-type');
  expectProblem(await send(Buffer.alloc(MAX_BODY + 1)), 413, 'body-too-large');
  expectProblem(await send(Buffer.alloc(MAX_BODY + 1), { chunked: true }), 413, 'body-too-large');
  clockHealthy = false;
  expectProblem(await send(body), 503, 'clock-unavailable');
  clockHealthy = true;
  await stop(child);
  expectProblem(await send(body), 503, 'service-unavailable');
  const record = query('SELECT tenant,endpoint,provider,event_id,delivery_id,hex(payload) FROM inbox;');
  assert.equal(record, `tenant-a|endpoint-a|provider-a|evt_17|msg_17|${body.toString('hex').toUpperCase()}\n`);
  assert.equal(query(counts), '1|1|0\n');
  const consume = () => execFileSync(`${directory}/store`, ['consume', `${directory}/db`], { encoding: 'utf8' });
  assert.equal(consume(), 'applied\n');
  assert.equal(consume(), 'no-work\n');
  assert.equal(query(counts), '1|0|1\n');
  assert.equal(query("SELECT revision FROM ticket WHERE tenant='tenant-a' AND ticket='t_17'; SELECT tenant,endpoint,provider,event_id,ticket,revision FROM effect;"),
    '7\ntenant-a|endpoint-a|provider-a|evt_17|t_17|7\n');
});
