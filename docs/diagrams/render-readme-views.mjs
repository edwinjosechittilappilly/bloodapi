export function renderFeatures(spec, { escapeXml, colors }) {
  const columnX = [20, 253];
  const previewX = [20, 182, 350];
  const core = spec.core.map(({ title, features }, column) => {
    const x = columnX[column];
    const labels = features.map((feature, row) =>
      `      <text x="${x}" y="${62 + row * 26}">${escapeXml(feature)}</text>`).join('\n');
    return `    <g>
      <text x="${x + 31}" y="32" font-size="24" font-weight="700">${escapeXml(title)}</text>
${labels}
    </g>`;
  }).join('\n');
  const previews = spec.previews.map((preview, index) =>
    `    <text x="${previewX[index]}" y="208">${escapeXml(preview)}</text>`).join('\n');
  return `<svg xmlns="http://www.w3.org/2000/svg" width="480" height="260" viewBox="0 0 480 260" role="img" aria-labelledby="features-title features-desc">
  <title id="features-title">${escapeXml(spec.title)}</title>
  <desc id="features-desc">${escapeXml(spec.description)}</desc>
  <rect x=".5" y=".5" width="479" height="259" rx="14" fill="${colors.ink}" stroke="${colors.rule}"/>
  <path d="M240 16v130M20 154h440M20 221h440" fill="none" stroke="${colors.rule}"/>
  <g fill="none" stroke="${colors.emphasis}" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round">
    <path d="m27 18-7 6 7 6m9-12 7 6-7 6"/>
    <path d="M253 25h5l4-7 5 12 4-5h5"/>
  </g>
  <g fill="${colors.text}" font-family="system-ui, sans-serif" font-size="21">
${core}
    <text x="20" y="182" font-size="23" font-weight="700">Optional previews</text>
${previews}
    <text x="20" y="245"><tspan fill="${colors.emphasis}" font-weight="700">Test fixtures: </tspan>${escapeXml(spec.fixtures)}</text>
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
