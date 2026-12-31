'use strict';

const http = require('node:http');
const https = require('node:https');
const { randomUUID } = require('node:crypto');
const { createVerifier, MAX_BODY } = require('./verify.cjs');

const PUBLIC_PATH = '/webhooks/support-provider';
const PRIVATE_PATH = '/internal/webhook-inbox/v1/ticket-updated';
const READ_MS = 3000;
const COMMIT_REPLY_MS = 3000;
const MAX_RECEIPT = 512;
const titles = {
  400: 'Bad Request', 404: 'Not Found', 405: 'Method Not Allowed', 409: 'Conflict',
  413: 'Content Too Large', 415: 'Unsupported Media Type', 422: 'Unprocessable Content', 503: 'Service Unavailable',
};

function json(response, status, id, value) {
  const body = JSON.stringify(value);
  response.writeHead(status, {
    'Content-Type': status >= 400 ? 'application/problem+json' : 'application/json',
    'Content-Length': Buffer.byteLength(body), 'Cache-Control': 'no-store', 'X-Request-Id': id, Connection: 'close',
    ...(status === 405 ? { Allow: 'POST' } : {}),
  });
  response.end(body);
}

function problem(response, status, id, reason) {
  if (!response.destroyed) json(response, status, id, { type: `urn:bloodapi:problem:${reason}`, title: titles[status], status, requestId: id });
}

async function readBody(request) {
  const declared = request.headers['content-length'];
  if (declared !== undefined && Number(declared) > MAX_BODY) return null;
  const timer = setTimeout(() => request.destroy(), READ_MS);
  try {
    const chunks = [];
    let size = 0;
    for await (const bytes of request.iterator({ destroyOnReturn: false })) {
      size += bytes.length;
      if (size > MAX_BODY) return null;
      chunks.push(bytes);
    }
    return chunks.length === 1 ? chunks[0] : Buffer.concat(chunks, size);
  } finally {
    clearTimeout(timer);
  }
}

function requestAdmission(socketPath, verified, id) {
  const { scope, body, deliveryId, event } = verified;
  return new Promise((resolve, reject) => {
    const req = http.request({
      socketPath, path: PRIVATE_PATH, method: 'POST', agent: false,
      headers: {
        'Content-Type': 'application/octet-stream', 'Content-Length': body.length, 'X-Request-Id': id,
        'X-Inbox-Provider': scope.provider, 'X-Inbox-Endpoint': scope.endpoint, 'X-Inbox-Tenant': scope.tenant,
        'X-Inbox-Delivery': deliveryId, 'X-Inbox-Event': event.id, 'X-Inbox-Occurred-At': String(event.occurredAt),
        'X-Inbox-Ticket': event.ticketId, 'X-Inbox-Revision': String(event.revision),
      },
    }, async (res) => {
      try {
        const chunks = [];
        let size = 0;
        for await (const chunk of res) {
          size += chunk.length;
          if (size > MAX_RECEIPT) throw new Error('Inbox response exceeds its bound');
          chunks.push(chunk);
        }
        if (!res.complete) throw new Error('Incomplete inbox response');
        if (res.statusCode === 404 || res.statusCode === 409) return resolve(res.statusCode);
        if (res.statusCode !== 200 || res.headers['content-type'] !== 'application/json') throw new Error('Inbox unavailable');
        const receipt = JSON.parse(Buffer.concat(chunks, size));
        if (receipt?.event_id !== event.id || receipt.status !== 'committed') throw new Error('Invalid inbox receipt');
        resolve(200);
      } catch (error) {
        reject(error);
      }
    });
    const timer = setTimeout(() => req.destroy(new Error('Inbox reply timed out')), COMMIT_REPLY_MS);
    req.once('close', () => clearTimeout(timer));
    req.once('error', reject);
    req.end(body);
  });
}

// Only this verifier sends requests to the owner-only Unix listener. The caller
// must supply a checked clock; this module cannot authorize or restore a store.
function createIngress({ tls, socketPath, scope, keys, clock }) {
  if (typeof socketPath !== 'string' || !socketPath.startsWith('/') || typeof clock !== 'function') {
    throw new TypeError('A private socket and checked clock are required');
  }
  const verify = createVerifier(scope, keys);
  const server = https.createServer({
    ...tls, minVersion: 'TLSv1.2', maxHeaderSize: 8192, headersTimeout: READ_MS,
    requestTimeout: READ_MS, connectionsCheckingInterval: 1000,
  }, async (request, response) => {
    const id = randomUUID().replaceAll('-', '');
    try {
      if (request.url !== PUBLIC_PATH) return problem(response, 404, id, 'not-found');
      if (request.method !== 'POST') return problem(response, 405, id, 'method-not-allowed');
      const body = await readBody(request);
      if (body === null) return problem(response, 413, id, 'body-too-large');
      const verified = verify(body, request.rawHeaders, clock());
      if (!verified.ok) return problem(response, verified.status, id, verified.reason);
      const outcome = await requestAdmission(socketPath, verified, id);
      if (outcome === 404) return problem(response, 404, id, 'not-found');
      if (outcome === 409) return problem(response, 409, id, 'delivery-conflict');
      json(response, 202, id, { event_id: verified.event.id, status: 'accepted' });
    } catch {
      problem(response, 503, id, 'service-unavailable');
    }
  });
  server.maxHeadersCount = 0; // Preserve all bounded raw header lines for duplicate detection.
  return server;
}

module.exports = { createIngress };
