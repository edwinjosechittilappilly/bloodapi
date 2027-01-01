'use strict';

const assert = require('node:assert/strict');
const { test } = require('node:test');
const { Webhook } = require('standardwebhooks');
const { createVerifier } = require('./verify.cjs');

const key = (byte) => `whsec_${Buffer.alloc(32, byte).toString('base64')}`;
const current = key(1);
const previous = key(2);
const second = Math.floor(Date.now() / 1000);
const clock = () => {
  const live = Math.floor(Date.now() / 1000);
  return { earliest: live, latest: live + 1 };
};
const iso = (time) => new Date(time * 1000).toISOString().replace('.000Z', 'Z');
const scope = { provider: 'support-fixture', endpoint: 'inbox-a', tenant: 'triage-a' };
const event = (time = second, fields = {}) => ({
  id: 'evt_17', type: 'ticket.updated', schema_version: 1, occurred_at: iso(time),
  data: { ticket_id: 't_17', revision: 7 }, ...fields,
});
const json = (value = event()) => Buffer.from(`${JSON.stringify(value, null, 2)}\n`);
const headers = (body, { secret = current, time = second } = {}) => [
  'Content-Type', 'application/json; charset=UTF-8',
  'Webhook-Id', 'msg_17', 'Webhook-Timestamp', String(time),
  'Webhook-Signature', new Webhook(secret).sign('msg_17', new Date(time * 1000), body),
];
const verifier = () => createVerifier(scope, { current });

test('retains signed body bytes and sources scope from configuration', () => {
  const body = json();
  const bytes = Buffer.from(body);
  const result = verifier()(body, [...headers(body), 'X-BloodAPI-Tenant', 'other-team'], clock());
  assert.deepEqual(result, {
    ok: true, scope, body: bytes, deliveryId: 'msg_17',
    event: { id: 'evt_17', ticketId: 't_17', revision: 7, occurredAt: second },
  });
  assert.equal(result.body, body);
});

test('authenticates before reading the typed event', () => {
  const badUtf8 = Buffer.from([0x7b, 0xff, 0x7d]);
  assert.equal(verifier()(badUtf8, headers(badUtf8, { secret: key(3) }), clock()).status, 400);
  assert.equal(verifier()(badUtf8, headers(badUtf8), clock()).status, 422);
  const typedInvalid = json(event(second, { data: { ticket_id: 't_17', revision: 7.5 } }));
  assert.equal(verifier()(typedInvalid, headers(typedInvalid), clock()).status, 422);
  const unknownVersion = json(event(second, { schema_version: 2 }));
  assert.equal(verifier()(unknownVersion, headers(unknownVersion), clock()).status, 422);
  for (const [field, rounded] of [['schema_version', '1.00000000000000001'], ['revision', '7.00000000000000001']]) {
    const raw = Buffer.from(json().toString().replace(new RegExp(`"${field}": [0-9]+`), `"${field}": ${rounded}`));
    assert.equal(verifier()(raw, headers(raw), clock()).status, 422);
  }
});

test('refuses repeated decoded member names in a signed event', () => {
  const text = json().toString();
  const repeated = [
    text.replace('"schema_version": 1', '"schema_version": 2, "schema_versio\\u006e": 1'),
    text.replace('"revision": 7', '"revision": 7.00000000000000001, "revision": 7'),
    text.replace('"data": {', '"data": [], "data": {'),
  ];
  for (const body of repeated.map((input) => Buffer.from(input))) {
    assert.equal(verifier()(body, headers(body), clock()).status, 422);
  }
  const escaped = Buffer.from(text.replace('"id": "evt_17"', '"\\u0069d": "evt_\\u00317"'));
  assert.equal(verifier()(escaped, headers(escaped), clock()).event.id, 'evt_17');
});

test('rejects a signed unfinished string with escape sequences', () => {
  const unfinished = Buffer.from('{"id":"ends with an escaped quote\\"');
  assert.equal(verifier()(unfinished, headers(unfinished), clock()).status, 422);
});

test('rejects ambiguous headers, unsupported encodings and oversized bodies', () => {
  const body = json();
  const sent = headers(body);
  assert.equal(verifier()(body, [...sent, 'webhook-ID', 'msg_18'], clock()).status, 400);
  assert.equal(verifier()(body, [...sent, 'Content-Encoding', 'gzip'], clock()).status, 415);
  assert.equal(verifier()(body, ['Content-Type', 'text/plain', ...sent.slice(2)], clock()).status, 415);
  assert.equal(verifier()(Buffer.alloc(32769), sent, clock()).status, 413);
});

test('bounds attempt time separately from the signed event age', () => {
  const body = json();
  assert.equal(verifier()(body, headers(body, { time: second - 301 }), clock()).status, 400);
  const old = json(event(second - 7 * 86400 - 1));
  const future = json(event(second + 360));
  assert.equal(verifier()(old, headers(old), clock()).status, 400);
  assert.equal(verifier()(future, headers(future), clock()).status, 400);
  assert.equal(verifier()(body, headers(body), null).status, 503);
});

test('accepts the previous key only during the configured overlap', () => {
  const body = json();
  const prior = headers(body, { secret: previous });
  const open = createVerifier(scope, { current, previous: { secret: previous, validUntil: second + 30 } });
  const ended = createVerifier(scope, { current, previous: { secret: previous, validUntil: second } });
  assert.equal(open(body, prior, clock()).ok, true);
  assert.equal(ended(body, prior, clock()).status, 400);
  assert.equal(ended(body, headers(body), clock()).ok, true);
  assert.throws(() => createVerifier(scope, { current: `${current} ` }));
});
