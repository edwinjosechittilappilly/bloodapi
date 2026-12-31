import { readFile, writeFile, access } from 'node:fs/promises';
import { pathToFileURL } from 'node:url';
import assert from 'node:assert/strict';

const [base, readerFile, otherFile, work, modulePath] = process.argv.slice(2);
assert.ok(base && readerFile && otherFile && work && modulePath, 'browser qualification arguments');
const { chromium } = await import(pathToFileURL(modulePath).href);
const token = async path => {
  const text = await readFile(path, 'utf8');
  const match = /^header="Authorization: Bearer ([^"\r\n]+)"\s*$/.exec(text);
  assert.ok(match, 'private authorization configuration');
  return match[1];
};
const reader = await token(readerFile);
const other = await token(otherFile);
const browser = await chromium.launch({ headless: true });
const context = await browser.newContext();
const page = await context.newPage();
const marker = name => `${work}/browser-${name}`;
const waitFor = async name => {
  const deadline = Date.now() + 10000;
  while (Date.now() < deadline) {
    try { await access(marker(name)); return; } catch (error) {
      if (error.code !== 'ENOENT') throw error;
    }
    await new Promise(resolve => setTimeout(resolve, 10));
  }
  throw new Error(`browser synchronization timed out: ${name}`);
};
try {
  // Establish the actual gateway origin; all subsequent fetches use the browser's default cache.
  await page.goto(`${base}/`, { waitUntil: 'domcontentloaded' });
  const fetchAs = (path, bearer, validator = false) => page.evaluate(async ({ path, bearer, validator }) => {
    const headers = { Authorization: `Bearer ${bearer}` };
    if (validator) headers['If-None-Match'] = '*';
    const response = await fetch(path, { headers });
    return { status: response.status, headers: Object.fromEntries(response.headers), body: await response.text() };
  }, { path, bearer, validator });
  const path = '/tenants/one/queues/triage';
  const warm = await fetchAs(path, reader);
  assert.equal(warm.status, 200);
  assert.equal(warm.headers['cache-control'], 'no-store');
  assert.equal((await fetchAs(path, reader, true)).status, 200);
  await writeFile(marker('warm'), '');
  await waitFor('revoked');
  const revoked = await fetchAs(path, reader);
  const revokedWithValidator = await fetchAs(path, reader, true);
  const switched = await fetchAs(path, other);
  const absent = await fetchAs('/tenants/one/queues/absent', reader);
  const own = await fetchAs('/tenants/two/queues/triage', other);
  assert.equal(own.status, 200);
  assert.equal(own.headers['cache-control'], 'no-store');
  const normalize = response => {
    assert.equal(response.status, 404);
    assert.equal(response.headers['cache-control'], 'no-store');
    assert.ok(response.headers['x-request-id']);
    const headers = { ...response.headers };
    for (const key of ['x-request-id', 'date', 'connection', 'content-length', 'transfer-encoding', 'keep-alive']) delete headers[key];
    const body = JSON.parse(response.body);
    delete body.requestId;
    return { status: response.status, headers, body };
  };
  assert.notEqual(revoked.headers['x-request-id'], warm.headers['x-request-id']);
  assert.notEqual(switched.headers['x-request-id'], revoked.headers['x-request-id']);
  assert.deepEqual(normalize(revoked), normalize(absent));
  assert.deepEqual(normalize(revokedWithValidator), normalize(absent));
  assert.deepEqual(normalize(switched), normalize(absent));
} finally {
  await context.close();
  await browser.close();
}
