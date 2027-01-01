'use strict';

const { createHash, randomUUID } = require('node:crypto');
const { execFileSync } = require('node:child_process');
const fs = require('node:fs');
const { dirname, isAbsolute, join, relative } = require('node:path');
const { pathToFileURL } = require('node:url');

const SCHEMA = 2;
const LEGACY_SCHEMA = 1;
const MAX_DB = 64 * 1024 * 1024;
const MAX_RECORD = 512;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/;
const sidecars = ['-wal', '-shm', '-journal'];
const { O_RDONLY, O_NOFOLLOW, COPYFILE_EXCL } = fs.constants;

function requireSafe(ok, reason) {
  if (!ok) throw new Error(`Inbox restore refused: ${reason}`);
}

function privateDirectory(path) {
  const stat = fs.lstatSync(path);
  requireSafe(stat.isDirectory() && stat.uid === process.getuid() && (stat.mode & 0o7777) === 0o700 &&
    fs.realpathSync(path) === path, 'not an owner-only directory');
}

function separate(a, b) {
  for (const [from, to] of [[a, b], [b, a]]) {
    const path = relative(from, to);
    requireSafe(path === '..' || path.startsWith('../') || isAbsolute(path), 'authority, live, and backup directories must be separate');
  }
}

function exists(path) {
  return fs.lstatSync(path, { throwIfNoEntry: false }) !== undefined;
}

function syncPath(path) {
  const fd = fs.openSync(path, O_RDONLY | O_NOFOLLOW);
  try { fs.fsyncSync(fd); } finally { fs.closeSync(fd); }
}

function requireCold(db) {
  requireSafe(sidecars.every((suffix) => !exists(db + suffix)), 'SQLite sidecars require reconciliation');
}

function describe(path, maxSize) {
  const stat = fs.lstatSync(path);
  requireSafe(stat.isFile() && stat.uid === process.getuid() && (stat.mode & 0o077) === 0 && stat.nlink === 1 &&
    stat.size > 0 && stat.size <= maxSize, 'unexpected file ownership, links, or size');
}

function digest(db) {
  requireCold(db);
  describe(db, MAX_DB);
  const hash = createHash('sha256');
  const bytes = Buffer.allocUnsafe(64 * 1024);
  const fd = fs.openSync(db, O_RDONLY | O_NOFOLLOW);
  try {
    let count;
    while ((count = fs.readSync(fd, bytes, 0, bytes.length, null)) !== 0) hash.update(bytes.subarray(0, count));
  } finally { fs.closeSync(fd); }
  return hash.digest('hex');
}

const inspect = `PRAGMA integrity_check(1);
PRAGMA foreign_key_check;
PRAGMA user_version;
SELECT id || '|' || generation FROM recovery_identity WHERE slot=1;
SELECT count(*) FROM recovery_identity;
SELECT count(*) FROM inbox i
LEFT JOIN pending p USING (tenant,endpoint,provider,event_id)
LEFT JOIN effect e USING (tenant,endpoint,provider,event_id)
WHERE (p.event_id IS NULL)=(e.event_id IS NULL)
OR (e.event_id IS NOT NULL AND (e.ticket<>i.ticket OR e.revision<>i.revision OR NOT EXISTS
  (SELECT 1 FROM ticket t WHERE t.tenant=e.tenant AND t.ticket=e.ticket AND t.revision>=e.revision)));`;

function verifyDatabase(db, id, generation, schema = SCHEMA) {
  const uri = `${pathToFileURL(db).href}?mode=ro&immutable=1`;
  const result = execFileSync('sqlite3', ['-batch', '-bail', '-noheader', uri, inspect], {
    stdio: ['ignore', 'pipe', 'ignore'], encoding: 'utf8', timeout: 2500, maxBuffer: 1024,
  });
  requireSafe(result === `ok\n${schema}\n${id}|${generation}\n1\n0\n`, 'store identity, generation, schema or work/effect reconciliation differs');
  requireCold(db);
}

function checkpoint(authority) { return join(authority, 'latest'); }

function sealed(authority, id, schema) {
  const path = checkpoint(authority);
  requireSafe(exists(path), 'missing external checkpoint');
  describe(path, MAX_RECORD);
  const fd = fs.openSync(path, O_RDONLY | O_NOFOLLOW);
  let raw;
  try { raw = fs.readFileSync(fd, 'utf8'); } finally { fs.closeSync(fd); }
  const record = JSON.parse(raw);
  requireSafe(record?.state === 'sealed' && record.id === id && record.schema === schema &&
    Number.isSafeInteger(record.generation) && record.generation > 0 && record.generation < Number.MAX_SAFE_INTEGER &&
    typeof record.digest === 'string' && /^[0-9a-f]{64}$/.test(record.digest) &&
    raw === `${JSON.stringify({ id, schema, generation: record.generation, state: 'sealed', digest: record.digest })}\n`,
  'no intact sealed generation');
  return record;
}

function persist(authority, record) {
  const pending = join(authority, `.checkpoint-${randomUUID()}`);
  const fd = fs.openSync(pending, 'wx', 0o600);
  try {
    fs.writeFileSync(fd, `${JSON.stringify(record)}\n`);
    fs.fsyncSync(fd);
  } finally { fs.closeSync(fd); }
  fs.renameSync(pending, checkpoint(authority));
  syncPath(authority);
}

// A crash leaves ownership and the last durable state in place. There is no
// automatic takeover or stale-lock removal, even if the database looks healthy.
async function exclusive(authority, action) {
  const lock = join(authority, 'writer.lock');
  fs.mkdirSync(lock, { mode: 0o700 });
  syncPath(authority);
  let release = true;
  try {
    const result = await action(() => { release = false; });
    release = true;
    return result;
  } finally {
    if (release) {
      fs.rmdirSync(lock);
      syncPath(authority);
    }
  }
}

function preflight(authority, live, id) {
  privateDirectory(authority);
  privateDirectory(live);
  separate(authority, live);
  requireSafe(typeof id === 'string' && UUID.test(id), 'invalid configured store identity');
  requireSafe(fs.readdirSync(live).length === 0, 'live directory must be empty');
  return join(live, 'db');
}

// run resolves only after admission and consumption have stopped. checkpoint
// records the generation with the now-exclusive native writer and closes it.
async function runAndSeal({ authority, live, id, run, checkpointDatabase }, db, generation, holdOnFailure, migrateDatabase) {
  const tag = { id, schema: SCHEMA, generation };
  holdOnFailure();
  persist(authority, { ...tag, state: 'unsealed' });
  if (migrateDatabase) {
    await migrateDatabase(db);
    verifyDatabase(db, id, generation - 1);
  }
  await run(db);
  requireSafe(!exists(join(live, 'app.sock')), 'native listener has not quiesced');
  await checkpointDatabase(db, generation);
  const bytes = digest(db);
  verifyDatabase(db, id, generation);
  syncPath(db);
  syncPath(live);
  const seal = { ...tag, state: 'sealed', digest: bytes };
  persist(authority, seal);
  return seal;
}

async function provisionInbox(config) {
  const { authority, live, id, provision } = config;
  const db = preflight(authority, live, id);
  return exclusive(authority, async (holdOnFailure) => {
    requireSafe(!exists(checkpoint(authority)), 'already provisioned');
    await provision(db, id);
    requireCold(db);
    describe(db, MAX_DB);
    verifyDatabase(db, id, 0);
    return runAndSeal(config, db, 1, holdOnFailure);
  });
}

async function restore(config, schema, migrateDatabase) {
  const { authority, live, id, candidate } = config;
  const db = preflight(authority, live, id);
  const backup = dirname(candidate);
  privateDirectory(backup);
  separate(backup, authority);
  separate(backup, live);
  return exclusive(authority, (holdOnFailure) => {
    const evidence = sealed(authority, id, schema);
    requireCold(candidate);
    describe(candidate, MAX_DB);
    fs.copyFileSync(candidate, db, COPYFILE_EXCL);
    try {
      requireSafe(digest(db) === evidence.digest, 'backup does not match the latest sealed generation');
      verifyDatabase(db, id, evidence.generation, schema);
      requireCold(candidate);
      syncPath(db);
      syncPath(live);
    } catch (error) {
      fs.unlinkSync(db);
      syncPath(live);
      throw error;
    }
    return runAndSeal(config, db, evidence.generation + 1, holdOnFailure, migrateDatabase);
  });
}

function restoreInbox(config) { return restore(config, SCHEMA); }

function upgradeInbox(config, migrateDatabase) {
  requireSafe(typeof migrateDatabase === 'function', 'missing native migration');
  return restore(config, LEGACY_SCHEMA, migrateDatabase);
}

module.exports = { provisionInbox, restoreInbox, upgradeInbox };
