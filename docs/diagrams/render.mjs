import { readFileSync, writeFileSync } from 'node:fs';
import { renderArchitecture } from './render-architecture.mjs';
import { renderCaching, renderContract, renderUseCases } from './render-readme-views.mjs';

const args = process.argv.slice(2);
if (args.length > 1 || (args.length === 1 && args[0] !== '--check')) {
  console.error('Usage: node docs/diagrams/render.mjs [--check]');
  process.exit(2);
}

const check = args[0] === '--check';
const entities = { '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&apos;' };
const theme = {
  escapeXml: value => value.replace(/[&<>"']/g, char => entities[char]),
  colors: {
    ink: '#101011', text: '#f9f4f5', crimson: '#df2846', emphasis: '#ff8d9f', card: '#242024', rule: '#51484c',
  },
};
const file = name => new URL(name, import.meta.url);
const spec = name => JSON.parse(readFileSync(file(`${name}.json`), 'utf8'));
const architecture = renderArchitecture(spec('bloodapi-architecture'), theme);
const outputs = {
  'bloodapi-architecture.svg': architecture.svg,
  'bloodapi-architecture.drawio': architecture.drawio,
  'bloodapi-contract.svg': renderContract(spec('bloodapi-contract'), theme),
  'bloodapi-caching.svg': renderCaching(spec('bloodapi-caching'), theme),
  'bloodapi-use-cases.svg': renderUseCases(spec('bloodapi-use-cases'), theme),
};

for (const [name, content] of Object.entries(outputs)) {
  if (!check) {
    writeFileSync(file(name), content);
  } else if (readFileSync(file(name), 'utf8') !== content) {
    console.error(`${name} differs from its JSON source; run node docs/diagrams/render.mjs`);
    process.exitCode = 1;
  }
}
if (!process.exitCode) console.log(`${check ? 'Verified' : 'Rendered'} ${Object.keys(outputs).length} diagram files`);
