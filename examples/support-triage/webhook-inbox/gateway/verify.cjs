'use strict';

const { Webhook, WebhookVerificationError } = require('standardwebhooks');

const MAX_BODY = 32 * 1024;
const MAX_HEADERS = 32;
const MAX_CLOCK_SPAN_SECONDS = 2;
const SKEW_SECONDS = 300;
const MAX_EVENT_AGE_SECONDS = 7 * 86400;
const decoder = new TextDecoder('utf-8', { fatal: true, ignoreBOM: true });
const checkedHeaders = new Set(['content-type', 'content-encoding', 'webhook-id', 'webhook-timestamp', 'webhook-signature']);
const eventFields = ['id', 'type', 'schema_version', 'occurred_at', 'data'];
const ticketFields = ['ticket_id', 'revision'];
const jsonMedia = /^application\/json(?:[ \t]*;[ \t]*charset[ \t]*=[ \t]*(?:utf-8|"utf-8"))?$/i;
const attemptTime = /^(?:0|[1-9][0-9]{0,11})$/;
const signatures = /^v1,[A-Za-z0-9+/]{43}=(?: v1,[A-Za-z0-9+/]{43}=)?$/;
const isId = (value) => typeof value === 'string' && value.length >= 1 && value.length <= 128 && !/[^A-Za-z0-9_-]/.test(value);
const refusal = (status, reason) => ({ ok: false, status, reason });

function makeKey(secret) {
  if (typeof secret !== 'string' || secret.length > 94 || !secret.startsWith('whsec_')) {
    throw new TypeError('Invalid webhook key configuration');
  }
  const encoded = secret.slice(6);
  const bytes = Buffer.from(encoded, 'base64');
  if (bytes.length < 24 || bytes.length > 64 || bytes.toString('base64') !== encoded) {
    throw new TypeError('Invalid webhook key configuration');
  }
  return new Webhook(secret);
}

function selectHeaders(raw) {
  if (!Array.isArray(raw) || raw.length % 2 !== 0 || raw.length > MAX_HEADERS * 2) return null;
  const selected = Object.create(null);
  for (let i = 0; i < raw.length; i += 2) {
    const name = raw[i].toLowerCase();
    if (!checkedHeaders.has(name)) continue;
    const value = raw[i + 1];
    if (Object.hasOwn(selected, name) || value.length > 1024 || /[\r\n]/.test(value)) return null;
    selected[name] = value;
  }
  return selected;
}

function isExactObject(value, fields) {
  return value !== null && typeof value === 'object' && !Array.isArray(value) &&
    Object.keys(value).length === fields.length && fields.every((field) => Object.hasOwn(value, field));
}

function uniqueObjectMembers(text) {
  const objects = [];
  const colon = /[ \t\r\n]*:/y;
  const boundary = /[{}\[\]"]/g;
  let match;
  while ((match = boundary.exec(text)) !== null) {
    const [token] = match;
    if (token === '{') {
      if (objects.length === 2) return false;
      objects.push(new Set());
    } else if (token === '}') {
      if (!objects.pop()) return false;
    } else if (token === '[' || token === ']') {
      return false;
    } else {
      let end = match.index + 1;
      while (end < text.length && text[end] !== '"') {
        if (text[end] === '\\') end++;
        end++;
      }
      if (end >= text.length) return false;
      boundary.lastIndex = end + 1;
      colon.lastIndex = end + 1;
      if (!colon.test(text)) continue;
      const key = JSON.parse(text.slice(match.index, end + 1));
      const names = objects.at(-1);
      if (!names || names.has(key)) return false;
      names.add(key);
    }
  }
  return objects.length === 0;
}

function verifyPayload(body, clock) {
  let value;
  try {
    const text = decoder.decode(body);
    if (!uniqueObjectMembers(text)) return refusal(422, 'invalid-event');
    value = JSON.parse(text, (name, entry, context) => {
      if ((name === 'schema_version' || name === 'revision') && typeof entry === 'number' &&
          !/^[1-9][0-9]*$/.test(context.source)) throw new SyntaxError('Expected a decimal integer');
      return entry;
    });
  } catch (error) {
    if (!(error instanceof TypeError) && !(error instanceof SyntaxError)) throw error;
    return refusal(422, 'invalid-event');
  }
  if (!isExactObject(value, eventFields) || !isId(value.id) ||
      value.type !== 'ticket.updated' || value.schema_version !== 1 ||
      !isExactObject(value.data, ticketFields) || !isId(value.data.ticket_id) ||
      !Number.isSafeInteger(value.data.revision) || value.data.revision <= 0 ||
      typeof value.occurred_at !== 'string' || value.occurred_at.length !== 20) {
    return refusal(422, 'invalid-event');
  }
  const milliseconds = Date.parse(value.occurred_at);
  if (!Number.isFinite(milliseconds) || new Date(milliseconds).toISOString().replace('.000Z', 'Z') !== value.occurred_at) {
    return refusal(422, 'invalid-event');
  }
  const occurredAt = milliseconds / 1000;
  if (occurredAt < clock.latest - MAX_EVENT_AGE_SECONDS || occurredAt > clock.earliest + SKEW_SECONDS) {
    return refusal(400, 'invalid-event-time');
  }
  return { ok: true, event: { id: value.id, ticketId: value.data.ticket_id, revision: value.data.revision, occurredAt } };
}

function validClock(clock) {
  const live = Math.floor(Date.now() / 1000);
  return clock !== null && typeof clock === 'object' &&
    Number.isSafeInteger(clock.earliest) && Number.isSafeInteger(clock.latest) &&
    clock.earliest <= live && live <= clock.latest && clock.latest - clock.earliest <= MAX_CLOCK_SPAN_SECONDS;
}

function matches(verifier, body, headers) {
  try {
    verifier.verify(body, headers, { jsonParse: false });
    return true;
  } catch (error) {
    if (!(error instanceof WebhookVerificationError)) throw error;
    return false;
  }
}

// The caller supplies endpoint configuration and a checked UTC interval, never
// request-derived scope or a clock from the webhook sender.
function createVerifier({ provider, endpoint, tenant }, { current, previous }) {
  if (!isId(provider) || !isId(endpoint) || !isId(tenant)) throw new TypeError('Invalid webhook endpoint configuration');
  const scope = Object.freeze({ provider, endpoint, tenant });
  const active = makeKey(current);
  let prior, cutoff;
  if (previous !== undefined) {
    if (!Number.isSafeInteger(previous.validUntil) || previous.validUntil <= 0 || previous.secret === current) {
      throw new TypeError('Invalid webhook rotation configuration');
    }
    prior = makeKey(previous.secret);
    cutoff = previous.validUntil;
  }
  return (body, rawHeaders, clock) => {
    if (body.length > MAX_BODY) return refusal(413, 'body-too-large');
    const values = selectHeaders(rawHeaders);
    if (values === null) return refusal(400, 'invalid-headers');
    if (Object.hasOwn(values, 'content-encoding') || !jsonMedia.test(values['content-type'] ?? '')) {
      return refusal(415, 'unsupported-media-type');
    }
    if (!isId(values['webhook-id']) || !attemptTime.test(values['webhook-timestamp'] ?? '') ||
        !signatures.test(values['webhook-signature'] ?? '')) {
      return refusal(400, 'invalid-signature');
    }
    if (!validClock(clock)) return refusal(503, 'clock-unavailable');
    const attempt = Number(values['webhook-timestamp']);
    if (attempt < clock.latest - SKEW_SECONDS || attempt > clock.earliest + SKEW_SECONDS ||
        (!matches(active, body, values) && !(prior && clock.latest < cutoff && matches(prior, body, values)))) {
      return refusal(400, 'invalid-signature');
    }
    const parsed = verifyPayload(body, clock);
    if (!parsed.ok) return parsed;
    return { ok: true, scope, body, deliveryId: values['webhook-id'], event: parsed.event };
  };
}

module.exports = { MAX_BODY, createVerifier };
