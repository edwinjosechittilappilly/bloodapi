'use strict';

const assert = require('node:assert/strict');
const { spawn, execFileSync } = require('node:child_process');
const { createHash, randomUUID } = require('node:crypto');
const { once } = require('node:events');
const { copyFileSync, existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } = require('node:fs');
const https = require('node:https');
const path = require('node:path');
const { setTimeout: deadline } = require('node:timers/promises');
const { test } = require('node:test');
const { Webhook } = require('standardwebhooks');
const { createIngress } = require('./server.cjs');
const { provisionInbox, restoreInbox, upgradeInbox } = require('../recovery/seal.cjs');

const secret = `whsec_${Buffer.alloc(32, 7).toString('base64')}`;
const signature = new Webhook(secret);
const scope = { tenant: 'tenant-a', endpoint: 'endpoint-a', provider: 'provider-a' };
const now = () => Math.floor(Date.now() / 1000);

function post(port, ca, body, message) {
  const time = now();
  return new Promise((resolve, reject) => {
    const request = https.request({
      port, host: '127.0.0.1', path: '/webhooks/support-provider', method: 'POST', ca, agent: false,
      headers: {
        'Content-Length': body.length, 'Content-Type': 'application/json',
        'Webhook-Id': message, 'Webhook-Timestamp': time,
        'Webhook-Signature': signature.sign(message, new Date(time * 1000), body),
      },
    }, async (response) => {
      try {
        const parts = [];
        for await (const part of response) parts.push(part);
        resolve({ status: response.statusCode, body: JSON.parse(Buffer.concat(parts)) });
      } catch (error) { reject(error); }
    });
    request.once('error', reject);
    request.setTimeout(4000, () => request.destroy(new Error('Fixture request timed out')));
    request.end(body);
  });
}

async function boot(binary, directory) {
  const child = spawn(binary, [directory], { stdio: ['ignore', 'ignore', 'pipe'] });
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
    if (child.exitCode === null && child.signalCode === null) {
      const finished = once(child, 'exit');
      child.kill('SIGKILL');
      await finished;
    }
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

test('sealed restore admits only the current cold backup without repeating a local effect', { timeout: 20_000 }, async (t) => {
  const binaries = process.env.INBOX_WIRE_DIR;
  assert.ok(binaries, 'INBOX_WIRE_DIR must contain the built fixture and TLS files');
  const live = `${binaries}-restore`;
  const standby = `${binaries}-standby`;
  const authority = path.join(binaries, 'authority');
  const emptyAuthority = path.join(binaries, 'empty-authority');
  const backups = path.join(binaries, 'backups');
  const original = path.join(binaries, 'legacy');
  const migrationAuthority = path.join(binaries, 'legacy-authority');
  const directories = [live, standby, authority, emptyAuthority, backups, original, migrationAuthority];
  for (const dir of directories) mkdirSync(dir, { mode: 0o700 });
  t.after(() => { for (const directory of directories) rmSync(directory, { recursive: true, force: true }); });
  const db = path.join(live, 'db');
  const socketPath = path.join(live, 'app.sock');
  const store = path.join(binaries, 'store');
  const listener = path.join(binaries, 'listener');
  const key = readFileSync(path.join(binaries, 'tls.key'));
  const cert = readFileSync(path.join(binaries, 'tls.crt'));
  const id = randomUUID();
  const first = Buffer.from(`${JSON.stringify({
    id: 'evt_17', type: 'ticket.updated', schema_version: 1,
    occurred_at: new Date(now() * 1000).toISOString().replace('.000Z', 'Z'),
    data: { ticket_id: 't_17', revision: 7 },
  }, null, 2)}\n`);
  const second = Buffer.from(`${JSON.stringify({
    id: 'evt_18', type: 'ticket.updated', schema_version: 1,
    occurred_at: new Date(now() * 1000).toISOString().replace('.000Z', 'Z'),
    data: { ticket_id: 't_17', revision: 8 },
  }, null, 2)}\n`);
  const command = (binary, args) => execFileSync(binary, args, { encoding: 'utf8', timeout: 2500 });
  const query = (sql) => command('sqlite3', [db, sql]);
  const counts = 'SELECT (SELECT count(*) FROM inbox), (SELECT count(*) FROM pending), (SELECT count(*) FROM effect);';
  const consume = () => command(store, ['consume', db]);
  const checkpointDatabase = (database, generation) => assert.equal(command(store, ['checkpoint', database, String(generation)]), 'checkpointed\n');
  const config = { authority, live, id, checkpointDatabase };
  const checkpoint = () => JSON.parse(readFileSync(path.join(authority, 'latest'), 'utf8'));
  const expectUnsealed = (database, generation) => {
    assert.equal(database, db);
    assert.deepEqual(checkpoint(), { id, schema: 2, generation, state: 'unsealed' });
  };

  async function serving(work) {
    const child = await boot(listener, live);
    let ingress;
    try {
      ingress = createIngress({
        tls: { key, cert }, socketPath, scope, keys: { current: secret },
        clock: () => { const sample = now(); return { earliest: sample, latest: sample + 1 }; },
      }).listen(0, '127.0.0.1');
      await once(ingress, 'listening');
      await work((body, message) => post(ingress.address().port, cert, body, message));
    } finally {
      if (ingress?.listening) await new Promise((resolve, reject) => ingress.close((error) => error ? reject(error) : resolve()));
      await stop(child);
      rmSync(socketPath, { force: true });
    }
  }

  const initialSeal = await provisionInbox({
    ...config,
    provision: (database, identity) => {
      assert.equal(database, db);
      assert.equal(identity, id);
      command(store, ['setup', database, identity]);
    },
    run: async (database) => {
      expectUnsealed(database, 1);
      await serving(async (send) => {
        assert.deepEqual(await send(first, 'msg_17'), { status: 202, body: { event_id: 'evt_17', status: 'accepted' } });
      });
      assert.equal(consume(), 'applied\n');
      assert.equal(consume(), 'no-work\n');
      assert.equal(query(counts), '1|0|1\n');
    },
  });
  assert.equal(initialSeal.state, 'sealed');
  assert.equal(initialSeal.generation, 1);
  assert.deepEqual(checkpoint(), initialSeal);

  const backup = path.join(backups, 'current');
  copyFileSync(db, backup);
  rmSync(db);
  let activated = 0;
  async function rejected(candidate) {
    const prior = checkpoint();
    await assert.rejects(restoreInbox({ ...config, candidate, run: async () => { activated++; } }));
    assert.equal(activated, 0, 'rejected restore must not admit or consume work');
    assert.equal(existsSync(db), false, 'rejected restore must leave live database absent');
    assert.deepEqual(checkpoint(), prior, 'rejected candidate must not consume the seal');
  }

  await rejected(path.join(backups, 'missing'));
  const altered = path.join(backups, 'altered');
  copyFileSync(backup, altered);
  const bytes = readFileSync(altered);
  bytes[bytes.length - 1] ^= 1;
  writeFileSync(altered, bytes);
  await rejected(altered);
  for (const suffix of ['-wal', '-shm', '-journal']) {
    writeFileSync(`${backup}${suffix}`, 'unexpected sidecar', { mode: 0o600 });
    try { await rejected(backup); } finally { rmSync(`${backup}${suffix}`); }
  }

  const nextSeal = await restoreInbox({
    ...config, candidate: backup,
    run: async (database) => {
      expectUnsealed(database, 2);
      await serving(async (send) => {
        assert.deepEqual(await send(first, 'msg_17'), { status: 202, body: { event_id: 'evt_17', status: 'accepted' } });
        assert.deepEqual(await send(second, 'msg_18'), { status: 202, body: { event_id: 'evt_18', status: 'accepted' } });
      });
      assert.equal(consume(), 'no-work\n');
      assert.equal(query(counts), '2|1|1\n');
    },
  });
  assert.equal(nextSeal.state, 'sealed');
  assert.equal(nextSeal.generation, 2);
  assert.notEqual(nextSeal.digest, initialSeal.digest);
  assert.deepEqual(checkpoint(), nextSeal);
  const fresh = path.join(backups, 'fresh');
  copyFileSync(db, fresh);
  rmSync(db);
  await rejected(backup);
  const finalSeal = await restoreInbox({
    ...config, candidate: fresh,
    run: async (database) => {
      expectUnsealed(database, 3);
      await serving(async (send) => {
        assert.deepEqual(await send(second, 'msg_18'), { status: 202, body: { event_id: 'evt_18', status: 'accepted' } });
      });
      assert.equal(consume(), 'no-work\n');
      assert.equal(query(counts), '2|1|1\n');
    },
  });
  assert.equal(finalSeal.state, 'sealed');
  assert.equal(finalSeal.generation, 3);
  assert.deepEqual(checkpoint(), finalSeal);
  const last = path.join(backups, 'last');
  copyFileSync(db, last);
  rmSync(db);

  assert.notEqual(finalSeal.digest, nextSeal.digest);
  await rejected(fresh); // No work changed in generation 3, but its stamp did.
  await assert.rejects(restoreInbox({ ...config, authority: emptyAuthority, candidate: last,
    run: async () => { activated++; } }), /missing external checkpoint/);
  assert.equal(existsSync(db), false);
  assert.equal(activated, 0);

  await assert.rejects(restoreInbox({ ...config, candidate: last, run: async (database) => {
    expectUnsealed(database, 4);
    throw new Error('synthetic interrupted activation');
  } }), /interrupted activation/);
  assert.equal(checkpoint().state, 'unsealed');
  await assert.rejects(restoreInbox({ ...config, live: standby, candidate: last,
    run: async () => { activated++; } }), { code: 'EEXIST' });
  assert.equal(existsSync(path.join(standby, 'db')), false);
  assert.equal(activated, 0);

  // A separately supplied v1 seal must not be reopened as v2. An explicit
  // upgrade authorizes the verified v1 snapshot, then migrates while closed.
  const legacy = path.join(original, 'db');
  command(store, ['setup-legacy', legacy, id]);
  assert.equal(command(store, ['checkpoint-legacy', legacy, '1']), 'checkpointed\n');
  const prior = { id, schema: 1, generation: 1, state: 'sealed',
    digest: createHash('sha256').update(readFileSync(legacy)).digest('hex') };
  const external = path.join(migrationAuthority, 'latest');
  writeFileSync(external, `${JSON.stringify(prior)}\n`, { mode: 0o600 });
  const upgrade = { ...config, authority: migrationAuthority, live: standby, candidate: legacy };
  await assert.rejects(restoreInbox({ ...upgrade, run: async () => { activated++; } }), /no intact sealed generation/);
  assert.equal(existsSync(path.join(standby, 'db')), false);
  assert.equal(activated, 0);
  const upgraded = await upgradeInbox({ ...upgrade, run: async (migrated) => {
    assert.equal(command('sqlite3', [migrated, 'PRAGMA user_version;']), '2\n');
  } }, (database) => {
    assert.deepEqual(JSON.parse(readFileSync(external, 'utf8')), { id, schema: 2, generation: 2, state: 'unsealed' });
    assert.equal(command(store, ['migrate', database]), 'migrated\n');
    assert.equal(command(store, ['flush', database]), 'checkpointed\n');
  });
  assert.equal(upgraded.schema, 2);
  assert.equal(upgraded.generation, 2);
  assert.equal(upgraded.state, 'sealed');
});
