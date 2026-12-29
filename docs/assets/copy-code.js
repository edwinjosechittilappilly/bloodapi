if (navigator.clipboard?.writeText) {
  for (const code of document.querySelectorAll('main pre > code')) {
    const pre = code.parentElement;
    const group = document.createElement('div');
    const copy = document.createElement('button');
    const status = document.createElement('span');
    group.className = 'code-example';
    copy.className = 'copy-code';
    copy.type = 'button';
    copy.textContent = 'Copy';
    copy.setAttribute('aria-label', 'Copy code example');
    status.className = 'copy-status';
    status.setAttribute('role', 'status');
    pre.before(group);
    group.append(copy, pre, status);
    copy.addEventListener('click', async () => {
      status.textContent = '';
      try {
        await navigator.clipboard.writeText(code.textContent);
        status.textContent = 'Copied to clipboard';
      } catch {
        status.textContent = 'Clipboard unavailable. Select and copy the code.';
      }
    });
  }
}
