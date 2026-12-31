'use strict';

// Synthetic local crash recovery only; this does not authorize backup restore.
const assert = require('node:assert/strict');
const { spawn, execFileSync } = require('node:child_process');
const { once } = require('node:events');
const { mkdtempSync, readFileSync, unlinkSync, rmSync } = require('node:fs');
const https = require('node:https');
const { setTimeout: delay } = require('node:timers/promises');
const { test } = require('node:test');
const { Webhook } = require('standardwebhooks');
const { createIngress } = require('./server.cjs');

const root = process.env.INBOX_CRASH_DIR;
const secret = `whsec_${Buffer.alloc(32, 7).toString('base64')}`;
const signer = new Webhook(secret);
const scope = { tenant: 'tenant-a', endpoint: 'endpoint-a', provider: 'provider-a' };
const now = () => Math.floor(Date.now() / 1000);
const cap = (promise, message) => Promise.race([
  promise, delay(4000, undefined, { ref: false }).then(() => { throw Error(message); }),
]);

async function line(stream, expected) {
  let text = '';
  for await (const chunk of stream.iterator({ destroyOnReturn: false })) {
    text += chunk;
    if (text.includes(`${expected}\n`)) return;
    if (text.length > 8192) throw Error(`unexpected output: ${text}`);
  }
  throw Error(`EOF waiting for ${expected}: ${text}`);
}

async function boot(directory, point = '') {
  const child = spawn(`${root}/listener`, [directory, point], { stdio: ['pipe', 'pipe', 'pipe'] });
  try {
    await cap(line(child.stderr, 'INBOX_READY'), 'listener startup timed out');
    return child;
  } catch (error) {
    await stop(child, 'SIGKILL');
    throw error;
  }
}

async function stop(child, signal) {
  if (!child || child.exitCode !== null || child.signalCode !== null) return;
  const exited = once(child, 'exit');
  assert.equal(child.kill(signal), true);
  const [code, actual] = await cap(exited, 'listener exit timed out');
  if (signal === 'SIGKILL') {
    assert.equal(code, null);
    assert.equal(actual, 'SIGKILL');
  }
}

function post(port, cert, body) {
  const time = now();
  return new Promise((resolve, reject) => {
    const request = https.request({
      host: '127.0.0.1', port, path: '/webhooks/support-provider', method: 'POST', ca: cert, agent: false,
      headers: {
        'Content-Type': 'application/json', 'Content-Length': body.length, 'Webhook-Id': 'msg_17',
        'Webhook-Timestamp': time, 'Webhook-Signature': signer.sign('msg_17', new Date(time * 1000), body),
      },
    }, async (response) => {
      try {
        const parts = [];
        for await (const part of response) parts.push(part);
        resolve({ status: response.statusCode, body: JSON.parse(Buffer.concat(parts)) });
      } catch (error) { reject(error); }
    });
    request.on('error', reject);
    request.setTimeout(4000, () => request.destroy(Error('HTTPS timeout')));
    request.end(body);
  });
}

function state(directory) {
  const sql = "SELECT (SELECT count(*) FROM inbox)||':'||(SELECT count(*) FROM pending)||':'||(SELECT count(*) FROM effect); SELECT tenant,endpoint,provider,event_id,delivery_id,hex(payload) FROM inbox; SELECT tenant,endpoint,provider,event_id FROM pending;";
  return execFileSync('sqlite3', [`${directory}/db`, sql], { encoding: 'utf8', timeout: 4000 });
}

for (const point of ['pre', 'post']) {
  test(`signed retry after SIGKILL ${point} native commit`, { timeout: 20000 }, async () => {
    const base = process.platform === 'darwin' ? '/private/tmp' : '/tmp';
    const directory = mkdtempSync(`${base}/bap-inbox-`);
    let child, ingress;
    try {
      execFileSync(`${root}/store`, ['setup', `${directory}/db`], { timeout: 4000 });
      const cert = readFileSync(`${root}/tls.crt`);
      const key = readFileSync(`${root}/tls.key`);
      child = await boot(directory, point);
      ingress = createIngress({
        tls: { key, cert }, socketPath: `${directory}/app.sock`, scope, keys: { current: secret },
        clock: () => { const time = now(); return { earliest: time, latest: time + 1 }; },
      }).listen(0, '127.0.0.1');
      await once(ingress, 'listening');
      const body = Buffer.from(`${JSON.stringify({
        id: 'evt_17', type: 'ticket.updated', schema_version: 1,
        occurred_at: new Date(now() * 1000).toISOString().replace('.000Z', 'Z'),
        data: { ticket_id: 't_17', revision: 7 },
      }, null, 2)}\n`);
      const request = post(ingress.address().port, cert, body).then((response) => ({ response }), (error) => ({ error }));
      await cap(line(child.stdout, point), `${point} barrier timed out`);
      await stop(child, 'SIGKILL');
      child = null;
      const { response, error } = await request;
      if (error) throw error;
      assert.equal(response.status, 503);
      assert.equal(response.body.type, 'urn:bloodapi:problem:service-unavailable');

      // Both processes below independently reopen the live DB before listener restart.
      execFileSync(`${root}/store`, ['verify', `${directory}/db`], { timeout: 4000 });
      const expected = `1:1:0\ntenant-a|endpoint-a|provider-a|evt_17|msg_17|${body.toString('hex').toUpperCase()}\ntenant-a|endpoint-a|provider-a|evt_17\n`;
      assert.equal(state(directory), point === 'pre' ? '0:0:0\n' : expected);
      unlinkSync(`${directory}/app.sock`);
      child = await boot(directory);
      const retry = await post(ingress.address().port, cert, body);
      assert.equal(retry.status, 202);
      assert.deepEqual(retry.body, { event_id: 'evt_17', status: 'accepted' });
      assert.equal(state(directory), expected);
    } finally {
      await stop(child, 'SIGTERM');
      if (ingress) await new Promise(resolve => ingress.close(resolve));
      rmSync(directory, { recursive: true, force: true });
    }
  });
}
