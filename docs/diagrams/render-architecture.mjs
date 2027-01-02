function anchor(node, [x, y]) {
  return [node.x + x * node.width, node.y + y * node.height];
}

function routeMidpoint(points) {
  const legs = points.slice(1).map(([x, y], index) => {
    const [startX, startY] = points[index];
    return { x: startX, y: startY, dx: x - startX, dy: y - startY, length: Math.hypot(x - startX, y - startY) };
  });
  let remaining = legs.reduce((sum, leg) => sum + leg.length, 0) / 2;
  for (const { x, y, dx, dy, length } of legs) {
    if (length > 0 && remaining <= length) return [x + dx * remaining / length, y + dy * remaining / length];
    remaining -= length;
  }
  return points[0];
}

export function renderArchitecture(spec, { escapeXml, colors }) {
  const e = escapeXml;
  const { ink, text, crimson, emphasis, card, rule } = colors;
  const groups = new Map(spec.groups.map(group => [group.id, group]));
  const parentOf = new Map(spec.groups.flatMap(group => group.children.map(id => [id, group.id])));
  const nodes = new Map(spec.nodes.map(node => [node.id, node]));
  const legendY = spec.height - 23;
  const routes = spec.edges.map(edge => {
    const points = [anchor(nodes.get(edge.from), edge.exit), ...(edge.waypoints ?? []), anchor(nodes.get(edge.to), edge.entry)];
    const [x, y] = routeMidpoint(points);
    return { edge, path: points.map(([x, y], i) => `${i ? 'L' : 'M'}${x} ${y}`).join(' '), x: x + edge.offset[0], y: y + edge.offset[1] };
  });

  const svg = [
    `<svg xmlns="http://www.w3.org/2000/svg" width="${spec.width}" height="${spec.height}" viewBox="0 0 ${spec.width} ${spec.height}" role="img" aria-labelledby="arch-title arch-desc">`,
    `  <title id="arch-title">${e(spec.title)}</title>`,
    `  <desc id="arch-desc">${e(spec.description)} Solid arrows show requests; the dashed arrow shows token verification.</desc>`,
    `  <defs><marker id="arch-arrow" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="8" markerHeight="8" orient="auto-start-reverse"><path d="M1 1 L9 5 L1 9" fill="none" stroke="${text}" stroke-width="1.3"/></marker></defs>`,
    `  <rect x=".5" y=".5" width="${spec.width - 1}" height="${spec.height - 1}" rx="14" fill="${ink}" stroke="${rule}"/>`,
    `  <g font-family="system-ui, sans-serif" fill="${text}">`,
    `    <text x="20" y="32" font-size="25" font-weight="700">${e(spec.title)}</text>`,
    `    <text x="20" y="58" font-size="21">${e(spec.subtitle)}</text>`,
    ...spec.groups.flatMap(group => [
      `    <rect x="${group.x}" y="${group.y}" width="${group.width}" height="${group.height}" rx="8" fill="none" stroke="${crimson}" stroke-width="2"/>`,
      `    <text x="${group.x + 15}" y="${group.y + 25}" font-size="21" font-weight="700" fill="${emphasis}">${e(group.label)}</text>`
    ]),
    ...routes.map(({ edge, path }) => `    <path d="${path}" fill="none" stroke="${text}" stroke-width="2"${edge.style === 'dashed' ? ' stroke-dasharray="6 6"' : ''} marker-end="url(#arch-arrow)"/>`),
    ...spec.nodes.flatMap(node => {
      const cx = node.x + node.width / 2;
      const cy = node.y + node.height / 2;
      const shape = node.kind === 'actor'
        ? `<ellipse cx="${cx}" cy="${cy}" rx="${node.width / 2}" ry="${node.height / 2}"`
        : `<rect x="${node.x}" y="${node.y}" width="${node.width}" height="${node.height}" rx="8"`;
      const nodeLines = node.lines;
      const firstY = cy - (nodeLines.length - 1) * 13 + 7;
      return [
        `    ${shape} fill="${card}" stroke="${text}" stroke-width="2"/>`,
        ...nodeLines.map((line, index) => `    <text x="${cx}" y="${firstY + index * 26}" text-anchor="middle" font-size="21"${index === 0 ? ' font-weight="700"' : ''}${node.kind === 'external' && index === 0 ? ` fill="${emphasis}"` : ''}>${e(line)}</text>`)
      ];
    }),
    ...routes.map(({ edge, x, y }) => `    <text x="${x}" y="${y + 7}" font-size="21" text-anchor="middle">${e(edge.label)}</text>`),
    `    <path d="M24 ${legendY}h40" stroke="${text}" stroke-width="2" marker-end="url(#arch-arrow)"/>`,
    `    <text x="76" y="${legendY + 7}" font-size="21">${e(spec.legend.solid)}</text>`,
    `    <path d="M240 ${legendY}h40" stroke="${text}" stroke-width="2" stroke-dasharray="6 6" marker-end="url(#arch-arrow)"/>`,
    `    <text x="292" y="${legendY + 7}" font-size="21">${e(spec.legend.dashed)}</text>`,
    '  </g>',
    '</svg>',
    ''
  ].join('\n');

  const labelStyle = `text;html=0;whiteSpace=wrap;align=left;verticalAlign=middle;fontFamily=Helvetica;fontSize=21;fontColor=${text};`;
  const vertexStyle = `whiteSpace=wrap;html=0;fillColor=${card};strokeColor=${text};strokeWidth=2;fontColor=${text};fontFamily=Helvetica;fontSize=21;`;
  const geometry = (x, y, width, height) => `<mxGeometry x="${x}" y="${y}" width="${width}" height="${height}" as="geometry"/>`;
  const drawio = [
    '<mxfile host="app.diagrams.net" type="device">',
    `  <diagram id="bloodapi-architecture" name="${e(spec.title)}">`,
    `    <mxGraphModel grid="1" gridSize="${spec.grid}" page="1" pageWidth="${spec.width}" pageHeight="${spec.height}" background="${ink}">`,
    '      <root>',
    '        <mxCell id="0"/>',
    '        <mxCell id="1" parent="0"/>',
    `        <mxCell id="title" value="${e(spec.title)}" style="${labelStyle}fontSize=25;fontStyle=1;" vertex="1" parent="1">${geometry(20, 8, 440, 32)}</mxCell>`,
    `        <mxCell id="subtitle" value="${e(spec.subtitle)}" style="${labelStyle}" vertex="1" parent="1">${geometry(20, 39, 440, 30)}</mxCell>`,
    ...spec.groups.map(group => `        <mxCell id="${e(group.id)}" value="${e(group.label)}" style="rounded=1;arcSize=8;whiteSpace=wrap;html=0;fillColor=none;strokeColor=${crimson};strokeWidth=2;fontColor=${emphasis};fontFamily=Helvetica;fontSize=20;fontStyle=1;align=left;verticalAlign=top;spacingLeft=16;spacingTop=8;" vertex="1" parent="1">${geometry(group.x, group.y, group.width, group.height)}</mxCell>`),
    ...spec.nodes.map(node => {
      const parent = parentOf.get(node.id);
      const group = groups.get(parent);
      return `        <mxCell id="${e(node.id)}" value="${node.lines.map(e).join('&#xa;')}" style="${node.kind === 'actor' ? 'ellipse;' : 'rounded=1;arcSize=8;'}${vertexStyle}" vertex="1" parent="${e(parent || '1')}">${geometry(node.x - (group?.x || 0), node.y - (group?.y || 0), node.width, node.height)}</mxCell>`;
    }),
    ...spec.edges.map(edge => {
      const waypoints = (edge.waypoints ?? []).map(([x, y]) => `<mxPoint x="${x}" y="${y}"/>`).join('');
      return `        <mxCell id="${e(edge.id)}" value="${e(edge.label)}" style="edgeStyle=none;html=0;strokeColor=${text};strokeWidth=2;endArrow=open;endFill=0;fontColor=${text};fontFamily=Helvetica;fontSize=20;labelBackgroundColor=${ink};${edge.style === 'dashed' ? 'dashed=1;dashPattern=6 6;' : ''}exitX=${edge.exit[0]};exitY=${edge.exit[1]};entryX=${edge.entry[0]};entryY=${edge.entry[1]};" edge="1" parent="1" source="${e(edge.from)}" target="${e(edge.to)}"><mxGeometry relative="1" as="geometry">${waypoints ? `<Array as="points">${waypoints}</Array>` : ''}<mxPoint x="${edge.offset[0]}" y="${edge.offset[1]}" as="offset"/></mxGeometry></mxCell>`;
    }),
    `        <mxCell id="request-legend" value="${e(spec.legend.solid)}" style="${labelStyle}" vertex="1" parent="1">${geometry(76, legendY - 20, 140, 40)}</mxCell>`,
    `        <mxCell id="verification-legend" value="${e(spec.legend.dashed)}" style="${labelStyle}" vertex="1" parent="1">${geometry(292, legendY - 20, 164, 40)}</mxCell>`,
    ...[['request-key', 24, 64, false], ['verification-key', 240, 280, true]].map(([id, x1, x2, dashed]) => `        <mxCell id="${id}" style="edgeStyle=none;html=0;strokeColor=${text};strokeWidth=2;endArrow=open;endFill=0;${dashed ? 'dashed=1;dashPattern=6 6;' : ''}" edge="1" parent="1"><mxGeometry relative="1" as="geometry"><mxPoint x="${x1}" y="${legendY}" as="sourcePoint"/><mxPoint x="${x2}" y="${legendY}" as="targetPoint"/></mxGeometry></mxCell>`),
    '      </root>',
    '    </mxGraphModel>',
    '  </diagram>',
    '</mxfile>',
    ''
  ].join('\n');
  return { svg, drawio };
}
