'use strict';

const assert = require('node:assert/strict');
const { spawn, execFileSync } = require('node:child_process');
const { randomUUID } = require('node:crypto');
const { once } = require('node:events');
const { existsSync, mkdirSync, readFileSync, rmSync, statSync } = require('node:fs');
const https = require('node:https');
const path = require('node:path');
const { setTimeout: deadline } = require('node:timers/promises');
const { test } = require('node:test');
const { Webhook } = require('standardwebhooks');
const { createIngress } = require('./server.cjs');

const secret = `whsec_${Buffer.alloc(32, 7).toString('base64')}`;
const signature = new Webhook(secret);
const scope = { tenant: 'tenant-a', endpoint: 'endpoint-a', provider: 'provider-a' };
const now = () => Math.floor(Date.now() / 1000);
const run = (binary, args) => execFileSync(binary, args, { encoding: 'utf8', timeout: 2500 });
const hex = (body) => body.toString('hex').toUpperCase();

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
    await stop(child, 'SIGKILL');
    throw error;
  }
}

async function stop(child, signal = 'SIGTERM') {
  if (child.exitCode === null && child.signalCode === null) {
    const finished = once(child, 'exit');
    child.kill(signal);
    await finished;
  }
}

function fixture(t) {
  const binaries = process.env.INBOX_WIRE_DIR;
  assert.ok(binaries, 'INBOX_WIRE_DIR must contain the built fixture and TLS files');
  const directory = `${binaries}-retention`;
  mkdirSync(directory, { mode: 0o700 });
  t.after(() => rmSync(directory, { recursive: true, force: true }));
  assert.equal(statSync(directory).mode & 0o777, 0o700);
  return { binaries, directory, store: path.join(binaries, 'store') };
}

test('retention prunes only expired terminal receipts and stale signed retries cannot resurrect them', { timeout: 20_000 }, async (t) => {
  const { binaries, directory, store } = fixture(t);
  const db = path.join(directory, 'db');
  const socketPath = path.join(directory, 'app.sock');
  const listener = path.join(binaries, 'listener');
  const key = readFileSync(path.join(binaries, 'tls.key'));
  const cert = readFileSync(path.join(binaries, 'tls.crt'));
  const occurred = now();
  const body = (id, revision) => Buffer.from(`${JSON.stringify({
    id, type: 'ticket.updated', schema_version: 1,
    occurred_at: new Date(occurred * 1000).toISOString().replace('.000Z', 'Z'),
    data: { ticket_id: 't_17', revision },
  }, null, 2)}\n`);
  const first = body('evt_17', 7);
  const second = body('evt_18', 8);
  const query = (sql) => run('sqlite3', [db, sql]);
  const snapshot = () => query(`
    SELECT tenant,endpoint,provider,event_id,delivery_id,occurred_at,ticket,revision,typeof(payload),hex(payload) FROM inbox ORDER BY event_id;
    SELECT tenant,endpoint,provider,event_id FROM pending ORDER BY event_id;
    SELECT tenant,endpoint,provider,event_id,ticket,revision FROM effect ORDER BY event_id;
    SELECT revision FROM ticket WHERE tenant='tenant-a' AND ticket='t_17';
  `);
  const pendingRow = `tenant-a|endpoint-a|provider-a|evt_18|msg_18|${occurred}|t_17|8|blob|${hex(second)}\n`;
  const terminalRow = `tenant-a|endpoint-a|provider-a|evt_17|msg_17|${occurred}|t_17|7|blob|${hex(first)}\n`;
  const pending = 'tenant-a|endpoint-a|provider-a|evt_18\n';
  const effect = 'tenant-a|endpoint-a|provider-a|evt_17|t_17|7\n';
  assert.equal(run(store, ['setup', db, randomUUID()]), 'setup\n');

  async function serving(work) {
    const child = await boot(listener, directory);
    let ingress;
    try {
      ingress = createIngress({
        tls: { key, cert }, socketPath, scope, keys: { current: secret },
        // Controlled test time exercises the age boundary, not clock qualification.
        clock: () => { const sample = now(); return { earliest: sample, latest: sample + 1 }; },
      }).listen(0, '127.0.0.1');
      await once(ingress, 'listening');
      await work((bytes, message) => post(ingress.address().port, cert, bytes, message));
    } finally {
      if (ingress?.listening) await new Promise((resolve, reject) => ingress.close((error) => error ? reject(error) : resolve()));
      await stop(child);
      rmSync(socketPath, { force: true });
    }
  }

  await serving(async (send) => {
    assert.deepEqual(await send(first, 'msg_17'), { status: 202, body: { event_id: 'evt_17', status: 'accepted' } });
    assert.deepEqual(await send(second, 'msg_18'), { status: 202, body: { event_id: 'evt_18', status: 'accepted' } });
  });
  assert.equal(run(store, ['consume', db]), 'applied\n');
  assert.equal(snapshot(), terminalRow + pendingRow + pending + effect + '7\n');
  assert.equal(run(store, ['sweep', db, String(occurred + 691200)]), 'swept 0\n');
  assert.equal(snapshot(), terminalRow + pendingRow + pending + effect + '7\n');
  assert.equal(run(store, ['sweep', db, String(occurred + 691201)]), 'swept 1\n');
  const pruned = pendingRow + pending + '7\n';
  assert.equal(snapshot(), pruned);

  t.mock.timers.enable({ apis: ['Date'], now: (occurred + 691201) * 1000 });
  await serving(async (send) => {
    const response = await send(first, 'msg_17');
    assert.equal(response.status, 400);
    assert.equal(response.body.type, 'urn:bloodapi:problem:invalid-event-time');
  });
  assert.equal(snapshot(), pruned);
});

test('native sweep finishes a bounded pass and revisits old work despite newer arrivals', (t) => {
  const { directory, store } = fixture(t);
  const db = path.join(directory, 'bounded');
  const query = (sql) => run('sqlite3', [db, sql]);
  assert.equal(run(store, ['setup', db, randomUUID()]), 'setup\n');
  query(`
    WITH RECURSIVE n(i) AS (VALUES(1) UNION ALL SELECT i+1 FROM n WHERE i<100)
    INSERT INTO inbox
    SELECT 'tenant-a','endpoint-a','provider-a',printf('evt_%03d',i),printf('msg_%03d',i),
           1000+i,'t_17',i,X'007FFF' FROM n;
    INSERT INTO pending SELECT tenant,endpoint,provider,event_id FROM inbox;
    INSERT INTO inbox VALUES('tenant-a','endpoint-a','provider-a','evt_terminal','msg_terminal',1101,'t_17',101,X'0080FE');
    INSERT INTO effect VALUES('tenant-a','endpoint-a','provider-a','evt_terminal','t_17',101);
    UPDATE ticket SET revision=101 WHERE tenant='tenant-a' AND ticket='t_17';
  `);
  const pendingBefore = query('SELECT * FROM pending ORDER BY event_id;');
  const cursorBefore = query('SELECT * FROM sweep_cursor;');

  assert.equal(run(store, ['sweep', db, '700000']), 'swept 0\n');
  assert.notEqual(query('SELECT * FROM sweep_cursor;'), cursorBefore);
  assert.equal(query('SELECT count(*) FROM inbox;'), '101\n');
  assert.equal(query("SELECT event_id FROM effect WHERE event_id='evt_terminal';"), 'evt_terminal\n');
  assert.equal(query('SELECT * FROM pending ORDER BY event_id;'), pendingBefore);

  query(`
    DELETE FROM pending WHERE event_id='evt_001';
    INSERT INTO effect VALUES('tenant-a','endpoint-a','provider-a','evt_001','t_17',1);
    WITH RECURSIVE n(i) AS (VALUES(1) UNION ALL SELECT i+1 FROM n WHERE i<100)
    INSERT INTO inbox
    SELECT 'tenant-a','endpoint-a','provider-a',printf('new_%03d',i),printf('newmsg_%03d',i),
           1100+i,'t_17',i+101,X'0081FD' FROM n;
    INSERT INTO pending SELECT tenant,endpoint,provider,event_id FROM inbox WHERE event_id GLOB 'new_*';
  `);
  const waiting = query('SELECT * FROM pending ORDER BY event_id;');
  const pendingBytes = query('SELECT hex(payload) FROM inbox JOIN pending USING(tenant,endpoint,provider,event_id) ORDER BY event_id;');
  assert.equal(run(store, ['sweep', db, '700000']), 'swept 1\n');
  assert.equal(query('SELECT event_id FROM effect ORDER BY event_id;'), 'evt_001\n');
  assert.equal(run(store, ['sweep', db, '700000']), 'swept 1\n');
  assert.equal(query('SELECT event_id FROM effect ORDER BY event_id;'), '');
  assert.equal(query('SELECT count(*) FROM inbox;'), '199\n');
  assert.equal(query('SELECT * FROM pending ORDER BY event_id;'), waiting);
  assert.equal(query('SELECT hex(payload) FROM inbox JOIN pending USING(tenant,endpoint,provider,event_id) ORDER BY event_id;'), pendingBytes);
});

test('native sweep rolls back both deletes and cursor on an inbox delete failure', (t) => {
  const { directory, store } = fixture(t);
  const db = path.join(directory, 'rollback');
  const query = (sql) => run('sqlite3', [db, sql]);
  assert.equal(run(store, ['setup', db, randomUUID()]), 'setup\n');
  query(`
    INSERT INTO inbox VALUES('tenant-a','endpoint-a','provider-a','evt_terminal','msg_terminal',1000,'t_17',1,X'007FFF');
    INSERT INTO effect VALUES('tenant-a','endpoint-a','provider-a','evt_terminal','t_17',1);
    CREATE TRIGGER fail_inbox_delete BEFORE DELETE ON inbox
      WHEN OLD.event_id='evt_terminal'
      BEGIN SELECT RAISE(ABORT, 'injected inbox delete failure'); END;
  `);
  const snapshot = () => query(`
    SELECT * FROM inbox ORDER BY event_id;
    SELECT * FROM effect ORDER BY event_id;
    SELECT * FROM sweep_cursor;
  `);
  const before = snapshot();
  assert.throws(() => run(store, ['sweep', db, '700000']));
  assert.equal(snapshot(), before);

  query('DROP TRIGGER fail_inbox_delete;');
  assert.equal(run(store, ['sweep', db, '700000']), 'swept 1\n');
  assert.equal(query('SELECT count(*) FROM inbox; SELECT count(*) FROM effect;'), '0\n0\n');
});

test('native migration preserves legacy data and rejects unsupported or conflicting schemas atomically', (t) => {
  const { directory, store } = fixture(t);
  const uuid = randomUUID();
  const makeLegacy = (name) => {
    const db = path.join(directory, name);
    assert.equal(run(store, ['setup-legacy', db, uuid]), 'setup\n');
    const query = (sql) => run('sqlite3', [db, sql]);
    query(`
      UPDATE ticket SET revision=7 WHERE tenant='tenant-a' AND ticket='t_17';
      INSERT INTO inbox VALUES('tenant-a','endpoint-a','provider-a','evt_17','msg_17',1798545600,'t_17',7,X'007FFF');
      INSERT INTO inbox VALUES('tenant-a','endpoint-a','provider-a','evt_18','msg_18',1798545601,'t_17',8,X'0080FE');
      INSERT INTO effect VALUES('tenant-a','endpoint-a','provider-a','evt_17','t_17',7);
      INSERT INTO pending VALUES('tenant-a','endpoint-a','provider-a','evt_18');
    `);
    return { db, query };
  };
  const contents = (query) => query(`
    SELECT tenant,endpoint,provider,event_id,delivery_id,occurred_at,ticket,revision,typeof(payload),hex(payload) FROM inbox ORDER BY event_id;
    SELECT * FROM pending ORDER BY event_id;
    SELECT * FROM effect ORDER BY event_id;
    SELECT * FROM ticket ORDER BY tenant,ticket;
    SELECT * FROM recovery_identity;
  `);
  const legacy = makeLegacy('legacy');
  const before = contents(legacy.query);
  assert.match(before, /blob\|007FFF\n/);
  assert.match(before, /blob\|0080FE\n/);
  assert.equal(legacy.query('PRAGMA user_version;'), '1\n');
  assert.equal(run(store, ['migrate', legacy.db]), 'migrated\n');
  assert.equal(legacy.query('PRAGMA user_version;'), '2\n');
  assert.equal(contents(legacy.query), before);
  const generation = legacy.query('SELECT generation FROM recovery_identity;');
  assert.equal(run(store, ['flush', legacy.db]), 'checkpointed\n');
  const wal = `${legacy.db}-wal`;
  assert.ok(!existsSync(wal) || statSync(wal).size === 0);
  assert.equal(legacy.query('SELECT generation FROM recovery_identity;'), generation);
  assert.equal(legacy.query('PRAGMA user_version;'), '2\n');
  assert.equal(contents(legacy.query), before);

  const future = makeLegacy('future');
  future.query('PRAGMA user_version=3;');
  const futureBefore = contents(future.query);
  assert.throws(() => run(store, ['migrate', future.db]));
  assert.equal(future.query('PRAGMA user_version;'), '3\n');
  assert.equal(contents(future.query), futureBefore);

  const conflict = makeLegacy('conflict');
  conflict.query('CREATE TABLE sweep_cursor(conflict TEXT); INSERT INTO sweep_cursor VALUES(\'preserved\');');
  const conflictBefore = contents(conflict.query);
  const schemaBefore = conflict.query("SELECT sql FROM sqlite_master WHERE name='sweep_cursor'; SELECT * FROM sweep_cursor;");
  assert.throws(() => run(store, ['migrate', conflict.db]));
  assert.equal(conflict.query('PRAGMA user_version;'), '1\n');
  assert.equal(contents(conflict.query), conflictBefore);
  assert.equal(conflict.query("SELECT sql FROM sqlite_master WHERE name='sweep_cursor'; SELECT * FROM sweep_cursor;"), schemaBefore);
});
