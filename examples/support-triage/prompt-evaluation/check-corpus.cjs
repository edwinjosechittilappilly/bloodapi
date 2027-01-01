'use strict';

const assert = require('node:assert/strict');
const { createHash } = require('node:crypto');
const { readFileSync, writeFileSync } = require('node:fs');
const { join } = require('node:path');

const strata = ['account', 'billing', 'review', 'technical'];
const decoder = new TextDecoder('utf-8', { fatal: true, ignoreBOM: true });
const manifestPath = join(__dirname, 'corpus.manifest.json');
const mode = process.argv[2];
assert.ok(mode === undefined || mode === '--freeze', 'Usage: node check-corpus.cjs [--freeze]');

const rubricPath = 'rubric.txt';
const rubric = readFileSync(join(__dirname, rubricPath));
const rubricText = decoder.decode(rubric);
assert.ok(rubricText.trim() && rubricText.endsWith('\n') && !rubricText.includes('\r'), `${rubricPath}: use nonempty UTF-8 and LF`);
const all = createHash('sha256').update(rubric);
const messages = new Set();
const files = [];
for (const category of strata) {
  const file = `cases/${category}.jsonl`;
  const raw = readFileSync(join(__dirname, file));
  const text = decoder.decode(raw);
  assert.ok(text.endsWith('\n') && !text.includes('\r'), `${file}: use UTF-8 and LF, with one final newline`);
  const lines = text.slice(0, -1).split('\n');
  assert.equal(lines.length, 50, `${file}: need 50 cases`);
  for (const [index, line] of lines.entries()) {
    const id = `${category}-${String(index + 1).padStart(3, '0')}`;
    const value = JSON.parse(line);
    assert.deepEqual(Object.keys(value).sort(), ['expected', 'id', 'message', 'rationale', 'stratum'], `${id}: fields`);
    assert.equal(value.id, id, `${id}: order or identity`);
    const urgency = index < 25 ? 'normal' : 'high';
    const review = category === 'review';
    assert.equal(value.stratum, review ? 'review_required' : `${category}.${urgency}`, `${id}: stratum`);
    assert.deepEqual(value.expected, review ? { outcome: 'review_required' } : { outcome: 'classified', category, urgency }, `${id}: label`);
    assert.ok(typeof value.message === 'string' && value.message.trim() && Buffer.byteLength(value.message) <= 4096, `${id}: message`);
    assert.ok(typeof value.rationale === 'string' && value.rationale.trim(), `${id}: rationale`);
    const normalized = value.message.normalize('NFKC').trim().replace(/\s+/gu, ' ').toLowerCase();
    assert.ok(!messages.has(normalized), `${id}: duplicate message`);
    messages.add(normalized);
  }
  all.update(raw);
  files.push({ path: file, cases: lines.length, sha256: createHash('sha256').update(raw).digest('hex') });
}

const result = {
  id: 'support-triage-synthetic-v1',
  rubric: { id: 'ticket_triage_v1', path: rubricPath, sha256: createHash('sha256').update(rubric).digest('hex') },
  order: 'case ID ascending',
  cases: messages.size,
  classified: 150,
  reviewRequired: 50,
  sha256: all.digest('hex'),
  files,
};
const canonical = `${JSON.stringify(result, null, 2)}\n`;
if (mode === '--freeze') writeFileSync(manifestPath, canonical, { flag: 'wx' });
else assert.equal(readFileSync(manifestPath, 'utf8'), canonical, 'Corpus differs from the frozen manifest; use a new corpus version for changed cases');
console.log(`${result.id}: ${result.cases} cases, ${result.classified} classified and ${result.reviewRequired} reviews; SHA-256 ${result.sha256}`);
