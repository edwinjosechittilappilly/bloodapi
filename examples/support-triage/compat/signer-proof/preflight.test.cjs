'use strict';

const assert = require('node:assert/strict');
const { test } = require('node:test');
const { Webhook, WebhookVerificationError } = require('standardwebhooks');

assert.equal(process.version, 'v26.13.1', 'synthetic fixture requires its recorded Node version');

// Deterministic, public fixture keys; never use them outside this test.
const key = (byte) => `whsec_${Buffer.alloc(32, byte).toString('base64')}`;
const current = key(1), previous = key(2), wrong = key(3);
const now = 1800000000;
const id = 'msg_17';
const body = Buffer.from('{"id":"evt_17","occurred_at":"2000-01-01T00:00:00Z"}', 'utf8');
const signer = (secret, seconds = now, payload = body, messageId = id) =>
  new Webhook(secret).sign(messageId, new Date(seconds * 1000), payload);
const headers = (signature, seconds = now, messageId = id) => [
  ['webhook-id', messageId], ['webhook-timestamp', String(seconds)], ['webhook-signature', signature],
];

// Synthetic bounded preflight only: not an HTTP parser or an ingress implementation.
function verify(bytes, pairs, secrets) {
  assert.ok(Buffer.isBuffer(bytes) && bytes.length <= 32768, 'body limit');
  assert.ok(Array.isArray(pairs) && pairs.length <= 16, 'header count');
  assert.ok(secrets.length >= 1 && secrets.length <= 2, 'key count');
  for (const secret of secrets) {
    assert.match(secret, /^whsec_[A-Za-z0-9+/]+={0,2}$/);
    const encoded = secret.slice(6);
    const decoded = Buffer.from(encoded, 'base64');
    assert.ok(decoded.length >= 24 && decoded.length <= 64 && decoded.toString('base64') === encoded, 'key encoding');
  }
  const values = Object.create(null);
  for (const [name, value] of pairs) {
    assert.ok(typeof name === 'string' && typeof value === 'string' && name.length <= 128 && value.length <= 1024, 'header bounds');
    const normalized = name.toLowerCase();
    assert.ok(!Object.hasOwn(values, normalized), 'duplicate header');
    values[normalized] = value;
  }
  assert.match(values['webhook-id'] ?? '', /^[A-Za-z0-9_-]{1,128}$/);
  assert.match(values['webhook-timestamp'] ?? '', /^(0|[1-9][0-9]{0,11})$/);
  assert.match(values['webhook-signature'] ?? '', /^v1,[A-Za-z0-9+/]+={0,2}( v1,[A-Za-z0-9+/]+={0,2})*$/);
  for (const secret of secrets) {
    try {
      // Undefined means successful verification with parsing disabled, not a false result.
      assert.equal(new Webhook(secret).verify(bytes, values, { jsonParse: false }), undefined);
      return;
    } catch (error) {
      if (!(error instanceof WebhookVerificationError)) throw error;
    }
  }
  throw new WebhookVerificationError('No configured key verified');
}

// Set the receiver clock independently of the timestamp supplied to sign().
const originalNow = Date.now;
Date.now = () => now * 1000;
process.on('exit', () => { Date.now = originalNow; });

test('raw bytes and jsonParse:false semantics', () => {
  const signature = signer(current);
  const before = Buffer.from(body);
  verify(body, headers(signature), [current]);
  assert.deepEqual(body, before);
  const raw = Buffer.from([0xff, 0x00, 0x7b]);
  const sig = signer(current, now, raw);
  assert.equal(new Webhook(current).verify(raw, Object.fromEntries(headers(sig)), { jsonParse: false }), undefined);
  assert.throws(() => new Webhook(current).verify(raw, Object.fromEntries(headers(sig))), SyntaxError);
  assert.throws(() => verify(Buffer.from(body.toString().replace('evt_17', 'evt_18')), headers(signature), [current]));
  assert.throws(() => verify(Buffer.concat([body, Buffer.from('\n')]), headers(signature), [current]));
});

test('rotation, removal and wrong key fail closed', () => {
  const oldSig = signer(previous), newSig = signer(current), wrongSig = signer(wrong);
  verify(body, headers(oldSig), [current, previous]);
  verify(body, headers(newSig), [current, previous]);
  verify(body, headers(`${oldSig} ${newSig}`), [current, previous]);
  verify(body, headers(newSig), [current]);
  assert.throws(() => verify(body, headers(oldSig), [current]), WebhookVerificationError);
  assert.throws(() => verify(body, headers(wrongSig), [current, previous]), WebhookVerificationError);
  assert.throws(() => verify(body, headers(newSig), []));
  assert.throws(() => verify(body, headers(newSig), [current, previous, wrong]));
  for (const bad of ['no-prefix', 'whsec_YQ==', `${current} `, 'whsec_@@@@@@@@']) {
    assert.throws(() => verify(body, headers(newSig), [bad]));
  }
});

test('header and signature refusals', () => {
  const sig = signer(current);
  for (let i = 0; i < 3; i++) assert.throws(() => verify(body, headers(sig).filter((_, j) => j !== i), [current]));
  assert.throws(() => verify(body, [...headers(sig), ['Webhook-ID', id]], [current]));
  assert.throws(() => verify(body, headers(sig, now, 'msg_18'), [current]), WebhookVerificationError);
  assert.throws(() => verify(body, headers(sig, now + 1), [current]), WebhookVerificationError);
  assert.throws(() => verify(body, headers('v1,AAAA'), [current]), WebhookVerificationError);
  for (const bad of ['garbage', 'v2,AAAA', 'v1,', 'v1,AAAA\n']) assert.throws(() => verify(body, headers(bad), [current]));
  for (const timestamp of ['01', '1x', '-1', '1.0', '']) {
    const h = headers(sig); h[1][1] = timestamp;
    assert.throws(() => verify(body, h, [current]));
  }
  assert.throws(() => verify(Buffer.alloc(32769), headers(sig), [current]));
  assert.throws(() => verify(body, [...headers(sig), ...Array.from({ length: 14 }, (_, i) => [`x-${i}`, 'x'])], [current]));
  assert.throws(() => verify(body, [...headers(sig), ['extra', 'x'.repeat(1025)]], [current]));
});

test('attempt skew is checked, event age is not checked by SDK', () => {
  for (const delta of [-300, 0, 300]) verify(body, headers(signer(current, now + delta), now + delta), [current]);
  for (const delta of [-301, 301]) assert.throws(() => verify(body, headers(signer(current, now + delta), now + delta), [current]), WebhookVerificationError);
  // The ancient occurred_at above verifies with a fresh attempt: no event-age admission is proven.
  verify(body, headers(signer(current)), [current]);
});
