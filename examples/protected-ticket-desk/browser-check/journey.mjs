import { chromium, expect, request as apiRequest } from '@playwright/test';
import { watch } from 'node:fs';
import { open, readFile, writeFile, stat } from 'node:fs/promises';
import { spawn } from 'node:child_process';

const origin = process.env.DESK_TEST_ORIGIN || 'http://127.0.0.1:4310';
const logPath = process.env.DESK_LAUNCH_LOG;
const passwordPath = process.env.DESK_PASSWORD_FILE;
const launcherPath = process.env.DESK_LAUNCHER;
let stage = 'configuration';
let launcherPhase = 'unknown';
let startupReason = 'unknown';
let signInPhase = '';
const signInStatuses = new Map();
let launcher;
let launcherExit;
let shutdownRequested = false;
let launcherSignalled = false;
let journeyCompleted = false;
let browser;

function check(condition) {
  if (!condition) throw new Error('fixture assertion failed');
}

// The launcher writes its one-time password only to an owner-only local file.
// Watch for its ready line without echoing the log, OAuth URLs, or password.
async function fixturePassword() {
  check(logPath && passwordPath && launcherPath);
  check(((await stat(logPath)).mode & 0o777) === 0o600);
  const output = await open(logPath, 'a');
  try {
    launcher = spawn('sh', [launcherPath], { stdio: ['ignore', output.fd, output.fd] });
    launcherExit = new Promise((resolve) => {
      launcher.once('error', () => resolve({ spawnError: true }));
      launcher.once('exit', (code, signal) => resolve({ code, signal }));
    });
    if (shutdownRequested) requestShutdown();
  } finally {
    await output.close();
  }
  const phases = new Set(['build-receiver', 'build-bff', 'nginx', 'receiver', 'hydra', 'admin-boundary', 'admin-bridge', 'client-registration', 'verifier', 'gateway', 'bff', 'ready', 'cleanup']);
  const seen = new Set();
  const recordPhases = (contents) => {
    for (const line of contents.split('\n')) {
      const match = /^(DESK_STAGE|DESK_FAILED) ([a-z-]+)$/.exec(line);
      if (match && phases.has(match[2]) && !seen.has(line)) {
        if (match[2] !== 'cleanup') launcherPhase = match[2];
        seen.add(line);
        console.log(`${match[1]} ${match[2]}`);
      }
    }
  };
  return await new Promise((resolve, reject) => {
    let busy = false;
    let dirty = false;
    let done = false;
    const finish = (error, value) => {
      if (done) return;
      done = true;
      clearTimeout(timer);
      watcher.close();
      if (error) reject(error); else resolve(value);
    };
    const inspect = async () => {
      if (done) return;
      if (busy) { dirty = true; return; }
      busy = true;
      try {
        const contents = await readFile(logPath, 'utf8');
        if (done) return;
        recordPhases(contents);
        const match = /^Fixture password: ([0-9a-f]{32})$/m.exec(contents);
        if (match) {
          if (launcher.exitCode !== null || launcher.signalCode !== null) {
            startupReason = 'launcher-exited';
            finish(new Error('launcher exited'));
            return;
          }
          await writeFile(passwordPath, match[1], { mode: 0o600, flag: 'wx' });
          check(((await stat(passwordPath)).mode & 0o777) === 0o600);
          finish(null, await readFile(passwordPath, 'utf8'));
        }
      } catch (error) { startupReason = 'read-failed'; finish(error); }
      finally {
        busy = false;
        if (dirty && !done) { dirty = false; void inspect(); }
      }
    };
    const watcher = watch(logPath, () => { void inspect(); });
    const timer = setTimeout(() => {
      startupReason = 'timeout';
      finish(new Error('fixture startup timeout'));
    }, 120_000);
    watcher.on('error', (error) => { startupReason = 'watch-failed'; finish(error); });
    launcherExit.then(async () => {
      if (done) return;
      try { recordPhases(await readFile(logPath, 'utf8')); } catch {}
      if (!done) { startupReason = 'launcher-exited'; finish(new Error('launcher exited')); }
    });
    void inspect();
  });
}

function requestShutdown() {
  shutdownRequested = true;
  if (!launcherSignalled && launcher && launcher.exitCode === null && launcher.signalCode === null) {
    launcherSignalled = launcher.kill('SIGTERM');
  }
}

async function stopLauncher() {
  if (!launcher || !launcherExit) return;
  requestShutdown();
  if (journeyCompleted && !launcherSignalled) {
    console.error('Protected desk launcher exited before requested shutdown');
    process.exitCode = 1;
  }
  let timer;
  let outcome = await Promise.race([
    launcherExit,
    new Promise((resolve) => { timer = setTimeout(() => resolve(null), 120_000); }),
  ]);
  clearTimeout(timer);
  if (!outcome) {
    launcher.kill('SIGKILL');
    let finalTimer;
    outcome = await Promise.race([
      launcherExit,
      new Promise((resolve) => { finalTimer = setTimeout(() => resolve(null), 2_000); }),
    ]);
    clearTimeout(finalTimer);
    if (!outcome) {
      console.error('Protected desk launcher cleanup did not complete');
      process.exitCode = 1;
      return;
    }
  }
  if (journeyCompleted && (outcome.code !== 1 || outcome.signal !== null)) {
    console.error('Protected desk launcher had an unexpected shutdown status');
    process.exitCode = 1;
  }
  const output = await readFile(logPath, 'utf8').catch(() => '');
  const markers = output.match(/^DESK_CLEANUP (?:ok|failed)$/gm) || [];
  if (markers.length !== 1 || markers[0] !== 'DESK_CLEANUP ok') {
    console.error('Protected desk launcher cleanup was not confirmed');
    process.exitCode = 1;
  } else {
    console.log('DESK_CLEANUP ok');
  }
}

function interruptJourney() {
  process.exitCode = 1;
  requestShutdown();
}
process.on('SIGTERM', interruptJourney);
process.on('SIGINT', interruptJourney);

const bearerPattern = /\bBearer\s+\S+|"(?:access_token|refresh_token|id_token|client_secret)"\s*:|\beyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\b/i;
function safeText(value) { check(!bearerPattern.test(value)); }

function observe(page) {
  const checks = [];
  let failed = false;
  const isApi = (url) => {
    const target = new URL(url);
    return target.origin === origin && target.pathname.startsWith('/api/');
  };
  page.on('request', (req) => {
    if (isApi(req.url())) checks.push(req.allHeaders().then((headers) => check(!('authorization' in headers))).catch(() => { failed = true; }));
  });
  page.on('response', (res) => {
    if (isApi(res.url())) checks.push(res.text().then(safeText).catch(() => { failed = true; }));
  });
  return async () => { await Promise.all(checks); check(!failed); };
}

async function restrictToFixture(context) {
  let escaped = false;
  const issuer = `http://127.0.0.1:${process.env.DESK_HYDRA_PUBLIC_PORT || '4311'}`;
  await context.route('**/*', async (route) => {
    const target = new URL(route.request().url());
    if ((target.protocol === 'http:' || target.protocol === 'https:') &&
        target.origin !== origin && target.origin !== issuer) {
      escaped = true;
      await route.abort();
    } else {
      await route.continue();
    }
  });
  return () => check(!escaped);
}

async function browserStateIsSafe(page) {
  const state = await page.evaluate(() => ({
    local: Object.entries(localStorage), session: Object.entries(sessionStorage),
    visible: document.body.innerText,
  }));
  safeText(JSON.stringify(state));
}

async function viewportFits(page) {
  check(await page.evaluate(() => document.documentElement.scrollWidth <= window.innerWidth));
  await expect(page.getByRole('heading', { name: 'Ticket desk' })).toBeVisible();
  await expect(page.getByRole('heading', { name: 'Workspace' })).toBeVisible();
}

async function signIn(context, identity, password, viewport) {
  const page = await context.newPage();
  const checks = observe(page);
  const issuer = `http://127.0.0.1:${process.env.DESK_HYDRA_PUBLIC_PORT || '4311'}`;
  const deskRoutes = new Map([
    ['GET /sign-in', 'start'], ['GET /fixture-login', 'login-form'],
    ['POST /fixture-login', 'login-submit'], ['GET /fixture-consent', 'consent'],
    ['GET /oauth/callback', 'callback'], ['GET /api/session', 'session'],
  ]);
  signInStatuses.clear();
  const recordResponse = (response) => {
    const url = new URL(response.url());
    const step = url.origin === origin
      ? deskRoutes.get(`${response.request().method()} ${url.pathname}`)
      : url.origin === issuer && url.pathname === '/oauth2/auth' ? 'authorize' : undefined;
    if (step) signInStatuses.set(step, response.status());
  };
  page.on('response', recordResponse);
  try {
    signInPhase = 'signed-out-page';
    await page.goto(origin, { waitUntil: 'domcontentloaded' });
    await expect(page.getByText('Signed out', { exact: true })).toBeVisible();
    await viewportFits(page);
    signInPhase = 'login-form';
    await page.getByRole('link', { name: 'Sign in', exact: true }).click();
    await expect(page.getByRole('heading', { name: 'Fixture sign in' })).toBeVisible();
    await page.getByLabel('Identity').selectOption(identity);
    await page.getByLabel('Fixture password').fill(password);
    signInPhase = 'authorization-redirect';
    await Promise.all([
      page.waitForURL((url) => url.origin === origin && url.pathname === '/'),
      page.getByRole('button', { name: 'Sign in', exact: true }).click(),
    ]);
    signInPhase = 'session-display';
    const tenant = identity === 'agent-demo' ? 'acme' : 'other';
    await expect(page.getByText(`${identity} · ${tenant}`, { exact: true })).toBeVisible();
    await expect(page.getByLabel('Tenant')).toHaveValue(tenant);
    await viewportFits(page);
    check(page.viewportSize().width === viewport.width);
    return { page, checks };
  } finally {
    page.off('response', recordResponse);
  }
}

async function clickResponse(page, button, pathname, method = 'GET') {
  const pending = page.waitForResponse((response) => {
    const target = new URL(response.url());
    return target.origin === origin && target.pathname === pathname && response.request().method() === method;
  });
  await page.getByRole('button', { name: button, exact: true }).click();
  const response = await pending;
  const body = await response.json();
  safeText(JSON.stringify(body));
  return { response, body };
}

function correlated(response, body, status) {
  check(response.status() === status && body.status === status);
  const id = response.headers()['x-request-id'];
  check(typeof id === 'string' && /^[a-f0-9]{32}$/.test(id) && body.requestId === id);
}

async function loadTicket(page, tenant, expectedTitle, foreignTitle) {
  await page.getByLabel('Tenant').fill(tenant);
  const { response, body } = await clickResponse(page, 'Load ticket', '/api/ticket');
  check(response.status() === 200 && body.id === 42 && body.title === expectedTitle);
  await expect(page.locator('#ticket-result')).toContainText(expectedTitle);
  check(!JSON.stringify(body).includes(foreignTitle));
}

async function hiddenTenant(page, tenant, foreignTitle) {
  await page.getByLabel('Tenant').fill(tenant);
  const { response, body } = await clickResponse(page, 'Load ticket', '/api/ticket');
  correlated(response, body, 404);
  check(!JSON.stringify(body).includes(foreignTitle));
  await expect(page.locator('#ticket-result')).not.toContainText(foreignTitle);
}

async function run() {
  stage = 'launcher';
  const password = await fixturePassword();
  stage = 'browser-launch';
  browser = await chromium.launch({ headless: true });
  const desktopSize = { width: 1440, height: 900 };
  const mobileSize = { width: 390, height: 844 };
  const desktop = await browser.newContext({ viewport: desktopSize });
  const mobile = await browser.newContext({ viewport: mobileSize, isMobile: true, hasTouch: true });
  const desktopNetworkIsLocal = await restrictToFixture(desktop);
  const mobileNetworkIsLocal = await restrictToFixture(mobile);

  stage = 'agent-sign-in';
  const agent = await signIn(desktop, 'agent-demo', password, desktopSize);
  stage = 'bob-sign-in';
  const bob = await signIn(mobile, 'bob', password, mobileSize);

  stage = 'tenant-scope';
  await loadTicket(agent.page, 'acme', 'Billing question', 'Technical question');
  await hiddenTenant(agent.page, 'other', 'Technical question');
  await loadTicket(bob.page, 'other', 'Technical question', 'Billing question');
  await hiddenTenant(bob.page, 'acme', 'Billing question');
  await agent.page.getByLabel('Tenant').fill('acme');

  stage = 'validation';
  let result = await clickResponse(agent.page, 'Send invalid input', '/api/evaluate', 'POST');
  correlated(result.response, result.body, 422);
  await expect(agent.page.locator('#evaluate-result')).toContainText('422');

  stage = 'evaluation';
  result = await clickResponse(agent.page, 'Evaluate ticket', '/api/evaluate', 'POST');
  check(result.response.status() === 200 && result.body.outcome === 'route' && result.body.queue === 'billing' && result.body.decision_version === '1');
  await expect(agent.page.locator('#evaluate-result')).toContainText('billing');
  result = await clickResponse(agent.page, 'Evaluate ticket', '/api/evaluate', 'POST');
  correlated(result.response, result.body, 429);
  const retry = result.response.headers()['retry-after'] || '';
  check(/^[0-9]+$/.test(retry) && BigInt(retry) > 0n);
  await expect(agent.page.locator('#evaluate-result')).toContainText('429');
  await expect(agent.page.getByRole('list', { name: 'HTTP response history' })).toContainText(`Retry-After: ${retry}`);
  result = await clickResponse(agent.page, 'Load usage', '/api/usage');
  check(result.response.status() === 200 && result.body.limit === 1 && result.body.used === 1 && result.body.remaining === 0);
  await expect(agent.page.locator('#usage-result')).toContainText('"used": 1');

  stage = 'openapi';
  const opened = desktop.waitForEvent('page');
  await agent.page.getByRole('link', { name: 'OpenAPI' }).click();
  const specPage = await opened;
  await specPage.waitForLoadState('domcontentloaded');
  const spec = await specPage.evaluate(async () => {
    const response = await fetch('/openapi.json', { cache: 'no-store' });
    if (!response.ok) return null;
    return response.json();
  });
  check(spec && spec.paths);
  const expectedPaths = ['/decisions/ticket-routing/evaluate', '/tenants/{tenant_id}/tickets/{id}', '/tenants/{tenant_id}/usage/self'];
  check(JSON.stringify(Object.keys(spec.paths).sort()) === JSON.stringify(expectedPaths.sort()));
  check(spec.paths['/decisions/ticket-routing/evaluate'].post && spec.paths['/tenants/{tenant_id}/tickets/{id}'].get);
  await specPage.close();

  stage = 'browser-secrecy';
  await browserStateIsSafe(agent.page);
  await browserStateIsSafe(bob.page);
  for (const context of [desktop, mobile]) {
    for (const item of await context.cookies()) safeText(`${item.name}=${item.value}`);
  }
  desktopNetworkIsLocal();
  mobileNetworkIsLocal();
  await Promise.all([agent.checks(), bob.checks()]);

  stage = 'logout';
  const cookie = (await desktop.cookies(origin)).find((item) => item.name === 'desk_session');
  check(cookie && cookie.httpOnly && cookie.value);
  await agent.page.getByRole('button', { name: 'Sign out', exact: true }).click();
  await expect(agent.page.getByText('Signed out', { exact: true })).toBeVisible();
  await expect(agent.page.locator('#ticket-result')).toBeHidden();
  const old = await apiRequest.newContext({ extraHTTPHeaders: { Cookie: `desk_session=${cookie.value}` } });
  try {
    const response = await old.get(`${origin}/api/session`);
    check(response.status() === 401);
    safeText(await response.text());
  } finally { await old.dispose(); }
  await Promise.all([agent.checks(), bob.checks()]);
  await desktop.close();
  await mobile.close();
  await browser.close();
  browser = undefined;
  journeyCompleted = true;
}

try {
  await run();
} catch {
  // Playwright exceptions can contain callback URLs or submitted values.
  if (stage === 'launcher') {
    console.error(`Protected desk browser check failed: stage=launcher phase=${launcherPhase} reason=${startupReason}`);
  } else if ((stage === 'agent-sign-in' || stage === 'bob-sign-in') && signInPhase) {
    const statuses = [...signInStatuses].map(([step, status]) => `${step}=${status}`).join(' ');
    console.error(`Protected desk browser check failed: stage=${stage} phase=${signInPhase} ${statuses}`);
  } else {
    console.error(`Protected desk browser check failed: stage=${stage}`);
  }
  process.exitCode = 1;
} finally {
  if (browser) await browser.close().catch(() => {});
  await stopLauncher();
}
if (journeyCompleted && !process.exitCode) console.log('PASS protected desk browser journey');
