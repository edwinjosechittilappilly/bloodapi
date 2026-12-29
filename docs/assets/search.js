(() => {
  const form = document.getElementById('search-form');
  const input = document.getElementById('search-query');
  const status = document.getElementById('search-status');
  const results = document.getElementById('search-results');
  const button = form.querySelector('button');
  const encoder = new TextEncoder();
  button.disabled = true;
  status.textContent = 'Loading local search…';

  const get = url => fetch(url).then(response => {
    if (!response.ok) throw new Error('Search resource unavailable');
    return response;
  });
  Promise.all([
    get('/bloodapi/assets/search.wasm').then(response => response.arrayBuffer()),
    get('/bloodapi/assets/search.jsonl').then(response => response.text())
  ]).then(async ([bytes, index]) => {
    const { instance } = await WebAssembly.instantiate(bytes, {});
    const wasm = instance.exports;
    if (wasm.__wasm_call_ctors) wasm.__wasm_call_ctors();
    const encode = text => {
      const data = encoder.encode(text);
      const pointer = wasm.blood_alloc(Math.max(data.length, 1), 16) >>> 0;
      if (!pointer) throw new Error('Search memory allocation failed');
      new Uint8Array(wasm.memory.buffer, pointer, data.length).set(data);
      return [pointer, data.length];
    };
    const release = ([pointer, length]) => wasm.blood_free(pointer, Math.max(length, 1));
    const entries = index.trim().split('\n').map(line => {
      const entry = JSON.parse(line);
      if (!entry.url.startsWith('/bloodapi/')) throw new Error('Search resource has an invalid route');
      return { entry, fields: [...encode(entry.title), ...encode(entry.heading), ...encode(entry.text)] };
    });
    const search = () => {
      results.replaceChildren();
      const query = input.value.trim();
      if (!query) { status.textContent = 'Enter a term to search the docs.'; return; }
      const q = encode(query);
      const matches = [];
      try {
        for (const { entry, fields } of entries) {
          const score = wasm.search_score(...fields, ...q);
          if (score) matches.push({ entry, score });
        }
      } finally {
        release(q);
      }
      matches.sort((a, b) => b.score - a.score);
      for (const { entry } of matches.slice(0, 10)) {
        const item = document.createElement('li');
        const link = document.createElement('a');
        link.href = entry.url;
        link.textContent = entry.heading;
        const context = document.createElement('span');
        context.textContent = entry.title;
        item.append(link, context);
        results.append(item);
      }
      const count = matches.length;
      status.textContent = count ? `${count} ${count === 1 ? 'result' : 'results'}${count > 10 ? '; showing the first 10' : ''}.` : 'No matches. Try another term or browse the guides.';
    };
    form.addEventListener('submit', event => {
      event.preventDefault();
      try {
        search();
      } catch {
        status.textContent = 'Search could not complete. Browse the guides using the documentation navigation.';
      }
    });
    button.disabled = false;
    status.textContent = 'Enter a term to search the docs.';
  }).catch(() => {
    status.textContent = 'Search could not load. Browse the guides using the documentation navigation.';
  });
})();
