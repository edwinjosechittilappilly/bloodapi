export function renderContract(spec, { escapeXml, colors }) {
  const { outputs } = spec;
  const height = 136 + outputs.length * 84;
  const centers = outputs.map((_, index) => 146 + index * 84);
  const branches = centers.map(y => `M52 ${y}h35`).join('');
  const arrows = centers.map(y => `M80 ${y - 7}l7 7-7 7`).join('');
  const cards = outputs.map((_, index) => `  <rect x="104" y="${115 + index * 84}" width="352" height="62" rx="8" fill="${colors.card}"/>`).join('\n');
  const labels = outputs.map((label, index) => `    <text x="126" y="${155 + index * 84}">${escapeXml(label)}</text>`).join('\n');
  return `<svg xmlns="http://www.w3.org/2000/svg" width="480" height="${height}" viewBox="0 0 480 ${height}" role="img" aria-labelledby="contract-title contract-desc">
  <title id="contract-title">${escapeXml(spec.title)}</title>
  <desc id="contract-desc">${escapeXml(spec.description)}</desc>
  <rect width="480" height="${height}" rx="14" fill="${colors.ink}"/>
  <rect x="24" y="24" width="432" height="70" rx="8" fill="${colors.text}"/>
  <text x="48" y="68" fill="${colors.ink}" font-family="system-ui, sans-serif" font-size="25" font-weight="700">${escapeXml(spec.operation)}</text>
  <path d="M52 94V${centers.at(-1) ?? 94}${branches}" fill="none" stroke="${colors.crimson}" stroke-width="3"/>
  <path d="${arrows}" fill="none" stroke="${colors.crimson}" stroke-width="3" stroke-linecap="round" stroke-linejoin="round"/>
${cards}
  <g fill="${colors.text}" font-family="system-ui, sans-serif" font-size="25" font-weight="650">
${labels}
  </g>
</svg>\n`;
}

export function renderCaching(spec, { escapeXml, colors }) {
  const lanes = spec.lanes.map(({ label, check, outcome }, index) => {
    const y = 48 + index * 116;
    return `    <text x="24" y="${y + 19}" font-size="23" font-weight="700">${escapeXml(label)}</text>
    <rect x="24" y="${y + 34}" width="196" height="64" rx="7" fill="${colors.card}"/>
    <rect x="256" y="${y + 34}" width="200" height="64" rx="7" fill="${colors.card}"/>
    <path d="M227 ${y + 66}h21m-7-7 7 7-7 7" fill="none" stroke="${colors.emphasis}" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"/>
    <text x="36" y="${y + 59}" font-size="19" font-weight="650">${escapeXml(check[0])}</text>
    <text x="36" y="${y + 83}" font-size="18">${escapeXml(check[1])}</text>
    <text x="268" y="${y + 59}" font-size="19" font-weight="650">${escapeXml(outcome[0])}</text>
    <text x="268" y="${y + 83}" font-size="18">${escapeXml(outcome[1])}</text>`;
  }).join('\n');
  const height = 54 + spec.lanes.length * 116;
  return `<svg xmlns="http://www.w3.org/2000/svg" width="480" height="${height}" viewBox="0 0 480 ${height}" role="img" aria-labelledby="cache-title cache-desc">
  <title id="cache-title">${escapeXml(spec.title)}</title>
  <desc id="cache-desc">${escapeXml(spec.description)}</desc>
  <rect width="480" height="${height}" rx="14" fill="${colors.ink}"/>
  <g fill="${colors.text}" font-family="system-ui, sans-serif">
    <text x="24" y="33" font-size="17" font-weight="700" fill="${colors.emphasis}">REQUEST CHECK</text>
    <text x="256" y="33" font-size="17" font-weight="700" fill="${colors.emphasis}">RESULT</text>
${lanes}
  </g>
</svg>\n`;
}

export function renderUseCases(spec, { escapeXml, colors }) {
  const height = 14 + spec.cases.length * 106;
  const actions = spec.cases.map((item, index) => `      <text x="28" y="${52 + index * 106}">${escapeXml(item.action)}</text>`).join('\n');
  const examples = spec.cases.map((item, index) => `      <text x="65" y="${88 + index * 106}">${escapeXml(item.example)}</text>`).join('\n');
  const arrows = spec.cases.map((_, index) => `    <path d="M30 ${80 + index * 106}h20m-7-7 7 7-7 7"/>`).join('\n');
  const rules = spec.cases.slice(1).map((_, index) => `M28 ${112 + index * 106}h424`).join('');
  return `<svg xmlns="http://www.w3.org/2000/svg" width="480" height="${height}" viewBox="0 0 480 ${height}" role="img" aria-labelledby="uses-title uses-desc">
  <title id="uses-title">${escapeXml(spec.title)}</title>
  <desc id="uses-desc">${escapeXml(spec.description)}</desc>
  <rect width="480" height="${height}" rx="14" fill="${colors.ink}"/>
  <g font-family="system-ui, sans-serif">
    <g fill="${colors.text}" font-size="25" font-weight="700">
${actions}
    </g>
    <g fill="${colors.text}" font-size="23" font-weight="500">
${examples}
    </g>
  </g>
  <g fill="none" stroke="${colors.crimson}" stroke-width="3" stroke-linecap="round" stroke-linejoin="round">
${arrows}
  </g>
  <path d="${rules}" stroke="${colors.rule}" stroke-width="1"/>
</svg>\n`;
}
