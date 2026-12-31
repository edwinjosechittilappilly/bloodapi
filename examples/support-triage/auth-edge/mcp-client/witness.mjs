import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { Client, StreamableHTTPClientTransport } from '@modelcontextprotocol/client';

const [endpoint, headerFile, tenant, expected] = process.argv.slice(2);
assert.ok(endpoint && headerFile && tenant && expected);
const auth = (await readFile(headerFile, 'utf8')).trim();
assert.ok(auth.startsWith('Authorization: Bearer '));
const wire = [];
const capture = async (url, init) => {
  assert.equal(init.method, 'POST');
  const request = JSON.parse(init.body);
  assert.notEqual(request.method, 'initialize');
  assert.equal(request.params?._meta?.['io.modelcontextprotocol/protocolVersion'], '2026-07-28');
  const headers = new Headers(init.headers);
  assert.equal(headers.get('MCP-Protocol-Version'), '2026-07-28');
  assert.equal(headers.get('Mcp-Method'), request.method);
  if (request.method === 'tools/call') assert.equal(headers.get('Mcp-Name'), 'lookup_queue');
  const response = await fetch(url, init);
  const payload = await response.clone().json();
  wire.push({ method: request.method, status: response.status, cache: response.headers.get('cache-control'), payload });
  return response;
};
const client = new Client({ name: 'bloodapi-edge-witness', version: '1.0.0' }, {
  versionNegotiation: { mode: { pin: '2026-07-28' } },
});
const transport = new StreamableHTTPClientTransport(new URL(endpoint), {
  requestInit: { headers: { Authorization: auth.slice('Authorization: '.length), Origin: 'https://client.example:8443' } },
  fetch: capture,
});
try {
  await client.connect(transport);
  const list = await client.listTools();
  assert.deepEqual(list.tools.map(tool => tool.name), ['lookup_queue']);
  const tool = list.tools[0];
  assert.deepEqual(tool.inputSchema, {
    type: 'object',
    additionalProperties: false,
    properties: {
      tenant_id: { type: 'string', minLength: 1 },
      queue_id: { type: 'string', minLength: 1 },
    },
    required: ['tenant_id', 'queue_id'],
  });
  assert.deepEqual(tool.outputSchema, {
    type: 'object',
    additionalProperties: false,
    properties: {
      queue_id: { type: 'string', minLength: 1 },
      title: { type: 'string', minLength: 1 },
    },
    required: ['queue_id', 'title'],
  });
  assert.equal(tool.annotations.readOnlyHint, true);
  const answer = await client.callTool({ name: tool.name, arguments: { tenant_id: tenant, queue_id: 'billing' } }, { toolDefinition: tool });
  assert.deepEqual(answer.structuredContent, { queue_id: 'billing', title: expected });
  assert.equal(answer.isError, false);
  assert.deepEqual(wire.map(entry => entry.method), ['server/discover', 'tools/list', 'tools/call']);
  for (const entry of wire) {
    assert.equal(entry.status, 200);
    assert.equal(entry.cache, 'no-store');
    assert.equal(entry.payload.jsonrpc, '2.0');
    assert.ok(Object.hasOwn(entry.payload, 'id'));
    assert.equal(entry.payload.result.resultType, 'complete');
  }
  const discovery = wire[0].payload.result;
  assert.deepEqual(discovery.supportedVersions, ['2026-07-28']);
  assert.deepEqual(discovery.capabilities, { tools: {} });
  assert.deepEqual(discovery._meta['io.modelcontextprotocol/serverInfo'], { name: 'bloodapi', version: '1.0.0' });
  for (const entry of wire.slice(0, 2)) {
    assert.equal(entry.payload.result.ttlMs, 0);
    assert.equal(entry.payload.result.cacheScope, 'private');
  }
  console.log('PASS official TypeScript SDK discovery, list, typed call and raw envelopes');
} finally {
  await client.close();
}
