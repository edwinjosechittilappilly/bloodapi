#!/usr/bin/env node
'use strict';

// Synthetic process-crash witness, not a recovery controller or durability fence.
const { createHash } = require('node:crypto');
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const { spawnSync } = require('node:child_process');
const { setImmediate: nextTurn } = require('node:timers/promises');
const { isDeepStrictEqual } = require('node:util');

const digests = {
  arm64: 'bc38236ab1c5f1f1a69762533155f5ab3c47f2d4ba39cf9766b91beb857708f9',
  x64: 'cb2ab72283c78af8fa85467c0c60450763eb20d41d4be807c72af77d3eb34999',
};
const selected = digests[process.arch];
if (selected === undefined) throw new Error(`Unsupported host architecture ${process.arch}`);
const engine = process.env.CONTAINER_ENGINE ?? 'podman';
if (engine !== 'podman' && engine !== 'docker') throw new Error('Use podman or docker');
const image = `docker.io/library/redis@sha256:${selected}`;
const config = ['--save', '', '--appendonly', 'yes', '--appendfsync', 'always', '--aof-load-truncated', 'no', '--auto-aof-rewrite-percentage', '0', '--maxmemory', '64mb', '--maxmemory-policy', 'noeviction'];
const settings = { appendonly: 'yes', appendfsync: 'always', 'aof-load-truncated': 'no', 'auto-aof-rewrite-percentage': '0', maxmemory: '67108864', 'maxmemory-policy': 'noeviction' };
const lua = fs.readFileSync(path.join(__dirname, '../authority/transition.lua'), 'utf8');
const root = fs.mkdtempSync(path.join(os.tmpdir(), 'bloodapi-aof-witness-'));
const journal = path.join(root, 'journal.json');
const lineage = path.join(root, 'lineage.json');
const name = `bloodapi-aof-${process.pid}-${Date.now()}`;
const key = 'synthetic:tenant-a';
const initialPolicy = { tenant_limit: 4, free: 2, pro: 10, principals: { '1:i1:p': { tier: 'free' } } };
const updatedPolicy = { tenant_limit: 4, free: 3, pro: 10, principals: { '1:i1:p': { tier: 'pro' } } };
const weekOf = (time) => Math.floor((time + 259200) / 604800) * 604800 - 259200;
let week, states, operations;
const entries = [];
function selectWeek() {
  const now = Math.floor(Date.now() / 1000);
  week = weekOf(now);
  check(now < week + 604800 - 120, 'not enough time to run before weekly rollover');
  const prefix = `${String(week).length}:${week}`;
  const record = (revision, policy, count) => ({ tenant: 'a', revision, policy,
    meters: count ? { [`t${prefix}`]: count, [`p${prefix}1:i1:p6:import`]: count } : {} });
  states = [record(1, initialPolicy, 0), record(1, initialPolicy, 1), record(2, updatedPolicy, 1), record(2, updatedPolicy, 2)];
  operations = [
    { action: 'seed', revision: 1, week, tenantCount: 0, principalCount: 0, result: 'OK' },
    { action: 'debit', revision: 1, week, tenantCount: 1, principalCount: 1, result: 'accepted' },
    { action: 'update', revision: 2, week, tenantCount: 1, principalCount: 1, result: 'updated' },
    { action: 'debit', revision: 2, week, tenantCount: 2, principalCount: 2, result: 'accepted' },
  ];
}
function command(args, allowFailure = false) {
  const p = spawnSync(engine, args, { encoding: 'utf8', maxBuffer: 4 * 1024 * 1024, timeout: 60_000 });
  if (p.error || (!allowFailure && p.status !== 0)) throw new Error(`${engine} ${args[0]} failed: ${p.error || p.stderr}`);
  return p;
}
function redis(...args) { return command(['exec', name, 'redis-cli', '--raw', ...args.map(String)]).stdout.trim(); }
function check(condition, message) { if (!condition) throw new Error(message); }
function syncWrite(value, destination = journal) {
  const bytes = typeof value === 'string' ? value : JSON.stringify(value);
  check(Buffer.byteLength(bytes) <= 16384, 'journal exceeds bound');
  const stage = `${destination}.stage`;
  const fd = fs.openSync(stage, 'wx', 0o600);
  try { fs.writeFileSync(fd, bytes); fs.fsyncSync(fd); } finally { fs.closeSync(fd); }
  fs.renameSync(stage, destination);
  syncPath(root);
}
function syncPath(file) {
  const fd = fs.openSync(file, 'r');
  try { fs.fsyncSync(fd); } finally { fs.closeSync(fd); }
}
function ready() {
  const delay = new Int32Array(new SharedArrayBuffer(4));
  for (let i = 0; i < 80; i++) {
    const p = command(['exec', name, 'redis-cli', '--raw', 'PING'], true);
    if (p.status === 0 && p.stdout.trim() === 'PONG') return true;
    const running = command(['inspect', '--format', '{{.State.Running}}', name], true);
    if (running.status !== 0 || running.stdout.trim() !== 'true') return false;
    Atomics.wait(delay, 0, 0, 100);
  }
  return false;
}
let ownsContainer = false;
function removeContainer() {
  if (!ownsContainer) return;
  const ignoreMissing = engine === 'podman' ? ['--ignore'] : [];
  const result = command(['rm', '-f', '-v', ...ignoreMissing, name], true);
  const absent = engine === 'docker' && result.stderr.includes(`No such container: ${name}`);
  check(result.status === 0 || absent, `could not remove ${name}: ${result.stderr.trim()}`);
  ownsContainer = false;
}
function create(snapshot) {
  removeContainer();
  ownsContainer = true; // A timed-out create can still have reserved the name.
  command(['create', '--pull=never', '--name', name, '--network', 'none', image, 'redis-server', ...config]);
  if (snapshot) command(['cp', path.join(snapshot, 'appendonlydir'), `${name}:/data/`]);
  return restart();
}
function restart() {
  const p = command(['start', name], true);
  return p.status === 0 && ready();
}
function kill() { command(['kill', '--signal', 'KILL', name]); }
function snapshot(label) {
  const dest = path.join(root, label);
  fs.mkdirSync(dest);
  command(['cp', `${name}:/data/appendonlydir`, dest]);
  return dest;
}
function frames(bytes) {
  let pos = 0;
  function length(prefix) {
    const end = bytes.indexOf('\r\n', pos);
    check(end > pos + 1 && bytes[pos] === prefix.charCodeAt(0), 'invalid AOF frame header');
    const token = bytes.toString('ascii', pos + 1, end);
    check(/^(0|[1-9][0-9]{0,6})$/.test(token), 'invalid AOF length');
    pos = end + 2;
    return Number(token);
  }
  const replacements = [];
  while (pos < bytes.length) {
    const start = pos;
    const count = length('*');
    check(count === 2 || count === 3, 'unexpected AOF command arity');
    const args = [];
    for (let index = 0; index < count; index++) {
      const size = length('$');
      const end = pos + size;
      check(end + 2 <= bytes.length && bytes[end] === 13 && bytes[end + 1] === 10, 'truncated AOF bulk value');
      args.push(bytes.toString('utf8', pos, end));
      pos = end + 2;
    }
    if (args[0] === 'SELECT' && count === 2 && args[1] === '0') continue;
    check(args[0] === 'SET' && count === 3 && args[1] === key, 'unexpected AOF operation');
    replacements.push({ start, end: pos, record: JSON.parse(args[2]) });
  }
  return replacements;
}
function manifest(directory, durable = false) {
  const dir = path.join(directory, 'appendonlydir');
  const names = fs.readdirSync(dir).sort();
  check(names.length === 3 && names.filter((name) => name.endsWith('.incr.aof')).length === 1, 'unexpected AOF file set');
  const result = names.map((name) => {
    const file = path.join(dir, name);
    const stat = fs.lstatSync(file);
    check(stat.isFile() && stat.size > 0 && stat.size <= 1024 * 1024, 'unexpected AOF file type or size');
    const bytes = fs.readFileSync(file);
    if (durable) {
      if (name.endsWith('.incr.aof')) {
        check(isDeepStrictEqual(frames(bytes).map((frame) => frame.record), states), 'AOF replacements do not match acknowledged journal');
      }
      syncPath(file);
    }
    return { name, size: stat.size, sha256: createHash('sha256').update(bytes).digest('hex') };
  });
  if (durable) { syncPath(dir); syncPath(directory); }
  return result;
}
function knownLineage(directory) {
  try { return isDeepStrictEqual(manifest(directory), JSON.parse(fs.readFileSync(lineage, 'utf8'))); }
  catch { return false; }
}
function configOK() {
  const save = command(['exec', name, 'redis-cli', '--raw', 'CONFIG', 'GET', 'save']).stdout.replace(/\r/g, '');
  return save === 'save\n\n' &&
    Object.entries(settings).every(([k, v]) => redis('CONFIG', 'GET', k).split('\n').pop() === v);
}
function interval() {
  const t = Math.floor(Date.now() / 1000);
  check(weekOf(t) === week, 'week changed during witness');
  return [week, Math.max(week, t - 20), Math.min(week + 604799, t + 20)];
}
function transition(action, revision) {
  const args = [action, 'a', revision, ...interval()];
  if (action === 'update') args.push(JSON.stringify(updatedPolicy));
  else args.push('i', 'p', 'import', 'p');
  return redis('EVAL', lua, 1, key, ...args);
}
function mutate(i) {
  const op = operations[i];
  // The intent and its independently constructed post-state precede the mutation.
  entries.push({ intent: op, expected: states[i] });
  syncWrite({ version: 1, entries });
  const reply = i === 0 ? redis('SET', key, JSON.stringify(states[0])) : transition(op.action, i === 3 ? 2 : 1);
  check(reply === op.result, `${op.action} returned ${reply}`);
  entries[i].ack = reply;
  syncWrite({ version: 1, entries });
}
function gate() {
  try {
    const bytes = fs.readFileSync(journal);
    if (bytes.length > 16384) return false;
    const saved = JSON.parse(bytes.toString('utf8'));
    const expected = { version: 1, entries: operations.map((intent, i) => ({ intent, expected: states[i], ack: intent.result })) };
    return isDeepStrictEqual(saved, expected) && configOK() && redis('PTTL', key) === '-1' && isDeepStrictEqual(JSON.parse(redis('GET', key)), states[3]);
  } catch { return false; }
}
function refused(label) { check(!gate(), `${label} unexpectedly accepted`); console.log(`${label}=refused`); }
function refusedHistory(label, directory) {
  check(!knownLineage(directory), `${label} unexpectedly matches pre-crash history`);
  console.log(`${label}=refused`);
}
let interrupted;
for (const [signal, code] of [['SIGINT', 130], ['SIGTERM', 143], ['SIGHUP', 129]]) {
  process.on(signal, () => {
    if (!interrupted) {
      interrupted = signal;
      process.exitCode = code;
    }
  });
}
async function checkInterrupt() {
  await nextTurn();
  check(!interrupted, `interrupted by ${interrupted}`);
}
async function verify() {
  const inspectImage = ['image', 'inspect', image, '--format', '{{.Architecture}}'];
  const known = command(inspectImage, true);
  if (known.status !== 0) command(['pull', image]);
  const arch = (known.status === 0 ? known : command(inspectImage)).stdout.trim();
  await checkInterrupt();
  check(arch === (process.arch === 'x64' ? 'amd64' : 'arm64'), `unexpected image architecture ${arch}`);
  check(create(), 'initial Redis unavailable');
  const version = redis('INFO', 'server').split('\n').map(s => s.trim()).find(s => s.startsWith('redis_version:'));
  check(version === 'redis_version:8.4.10' && configOK(), 'Redis version/config mismatch');
  selectWeek();
  console.log(`image=${image} arch=${arch} redis=8.4.10 config=${JSON.stringify(settings)} save=disabled network=none week=${week}`);
  await checkInterrupt();
  mutate(0); mutate(1);
  check(transition('usage', 1) === `2|1|1|${week + 604800}`, 'first usage mismatch');
  kill();
  const stale = snapshot('stale');
  check(restart(), 'original primary failed to restart after first kill');
  await checkInterrupt();
  mutate(2); mutate(3);
  check(transition('usage', 2) === `10|2|8|${week + 604800}`, 'final usage mismatch');
  check(gate(), 'pre-crash oracle mismatch');
  const complete = fs.readFileSync(journal, 'utf8');
  const pending = JSON.parse(complete); pending.entries.push({ intent: { action: 'unresolved', week } });
  syncWrite(pending); refused('pending_intent');
  const missingAck = JSON.parse(complete); delete missingAck.entries[3].ack;
  syncWrite(missingAck); refused('missing_ack');
  const unpaired = JSON.parse(complete); delete unpaired.entries[3].intent;
  syncWrite(unpaired); refused('unpaired_ack');
  syncWrite('{'); refused('malformed_journal');
  syncWrite(complete);
  // No mutations are in flight; every intent and acknowledgement is already
  // synced. Record the exact current history outside Redis before SIGKILL.
  syncWrite(manifest(snapshot('pre-crash'), true), lineage);
  await checkInterrupt();
  kill();
  const intact = snapshot('intact');
  const missing = path.join(root, 'missing'); fs.cpSync(intact, missing, { recursive: true });
  const truncated = path.join(root, 'truncated'); fs.cpSync(intact, truncated, { recursive: true });
  const aofs = fs.readdirSync(path.join(intact, 'appendonlydir')).filter(f => f.endsWith('.incr.aof'));
  check(aofs.length === 1, 'expected one incremental AOF');
  fs.unlinkSync(path.join(missing, 'appendonlydir', aofs[0]));
  fs.truncateSync(path.join(truncated, 'appendonlydir', aofs[0]), 1);
  check(knownLineage(intact) && restart() && gate(), 'intact same-primary recovery rejected');
  check(transition('usage', 2) === `10|2|8|${week + 604800}`, 'restored usage mismatch');
  console.log('intact_state=revision:2,tenant_count:2,principal_count:2');
  await checkInterrupt();
  kill();
  refusedHistory('valid_stale', stale);
  check(create(stale) && isDeepStrictEqual(JSON.parse(redis('GET', key)), states[1]), 'stale record not authentic');
  check(transition('usage', 1) === `2|1|1|${week + 604800}` && !gate(), 'valid stale record gate mismatch');
  await checkInterrupt();
  kill();
  const missingUpdate = path.join(root, 'missing-update');
  fs.cpSync(intact, missingUpdate, { recursive: true });
  const alteredAof = path.join(missingUpdate, 'appendonlydir', aofs[0]);
  const bytes = fs.readFileSync(alteredAof);
  const update = frames(bytes)[2];
  fs.writeFileSync(alteredAof, Buffer.concat([bytes.subarray(0, update.start), bytes.subarray(update.end)]));
  refusedHistory('same_state_missing_acknowledged_update', missingUpdate);
  check(create(missingUpdate) && gate(), 'missing update did not retain the same logical state');
  refusedHistory('missing_aof', missing);
  refusedHistory('truncated_aof', truncated);
  await checkInterrupt();
}

(async () => {
  try {
    await verify();
  } catch (error) {
    // A terminal signal can stop the synchronous CLI before Node has
    // dispatched its own signal callback.
    await nextTurn();
    console.error(interrupted ? `interrupted by ${interrupted}` : error.message);
    process.exitCode ||= 1;
  } finally {
    try {
      removeContainer();
      fs.rmSync(root, { recursive: true, force: true });
    } catch (error) {
      console.error(`Cleanup failed for ${name}; evidence retained at ${root}: ${error.message}`);
      process.exitCode ||= 1;
    }
  }
  if (!process.exitCode) console.log('PASS synthetic SIGKILL witness; no power-loss, failover, trusted-clock, controller, or deployment claim');
})();
