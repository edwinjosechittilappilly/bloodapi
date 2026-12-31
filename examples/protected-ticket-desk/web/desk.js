const $ = (id) => document.getElementById(id);
const controls = $("desk-controls");
const message = $("desk-message");
const responses = $("responses");
const results = [$("ticket-result"), $("evaluate-result"), $("usage-result")];
let generation = 0;
let signedIn = false;
let busy = false;

function setMessage(text, state = "") {
  message.textContent = text;
  message.dataset.state = state;
}

function updateControls() {
  controls.disabled = !signedIn || busy;
  $("sign-out").disabled = busy;
}

function clearProtected() {
  generation += 1;
  for (const result of results) {
    result.textContent = "";
    result.hidden = true;
  }
  responses.replaceChildren();
  $("inspector-empty").hidden = false;
}

function signedOut(text, state = "") {
  clearProtected();
  signedIn = false;
  $("tenant").value = "";
  $("session-label").textContent = "Signed out";
  $("sign-in").hidden = false;
  $("sign-out").hidden = true;
  setMessage(text, state);
  updateControls();
}

function prettyBody(text) {
  if (!text) return "(empty body)";
  try { return JSON.stringify(JSON.parse(text), null, 2); } catch { return text; }
}

function appendResponse(method, path, response, body) {
  const item = document.createElement("li");
  item.className = "response";
  const title = document.createElement("div");
  title.className = "response-title";
  const request = document.createElement("span");
  request.textContent = `${method} ${path}`;
  const status = document.createElement("span");
  status.className = "response-status";
  status.textContent = String(response.status);
  title.append(request, status);
  const meta = document.createElement("div");
  meta.className = "response-meta";
  meta.textContent = `Content-Type: ${response.headers.get("content-type") || "not provided"}\nX-Request-ID: ${response.headers.get("x-request-id") || "not provided"}`;
  const retryAfter = response.headers.get("retry-after");
  if (retryAfter) meta.textContent += `\nRetry-After: ${retryAfter}`;
  const content = document.createElement("pre");
  content.className = "response-body";
  content.textContent = prettyBody(body);
  item.append(title, meta, content);
  responses.append(item);
  $("inspector-empty").hidden = true;
}

async function request(method, path, options = {}) {
  const response = await fetch(path, { method, credentials: "same-origin", cache: "no-store", ...options });
  const body = await response.text();
  return { response, body };
}

async function initialize() {
  const current = generation;
  try {
    const { response, body } = await request("GET", "/api/session");
    if (current !== generation) return;
    if (response.status === 401) {
      signedOut("Sign in to access the protected ticket desk.");
      appendResponse("GET", "/api/session", response, body);
      return;
    }
    if (!response.ok) {
      signedOut("The session service is unavailable. Try signing in again.", "error");
      appendResponse("GET", "/api/session", response, body);
      return;
    }
    appendResponse("GET", "/api/session", response, body);
    const session = JSON.parse(body);
    if (typeof session.subject !== "string" || typeof session.tenant !== "string") throw new Error("Invalid session response");
    signedIn = true;
    $("session-label").textContent = `${session.subject} · ${session.tenant}`;
    $("tenant").value = session.tenant;
    $("sign-in").hidden = true;
    $("sign-out").hidden = false;
    setMessage("Signed in. Choose a tenant and load a resource.");
    updateControls();
  } catch {
    if (current !== generation) return;
    signedOut("Could not reach the session service. Check that the local fixture is running, then try again.", "error");
  }
}

async function perform(method, path, result, options) {
  if (!signedIn || busy) return;
  busy = true;
  updateControls();
  setMessage(`${method} ${path} in progress…`);
  const current = generation;
  try {
    const { response, body } = await request(method, path, options);
    if (current !== generation) return;
    if (response.status === 401) {
      signedOut("Your session is no longer authorized. Sign in again.", "error");
      appendResponse(method, path, response, body);
      return;
    }
    appendResponse(method, path, response, body);
    result.textContent = prettyBody(body);
    result.hidden = false;
    if (response.ok) {
      setMessage("Request complete. See the response inspector for the HTTP details.");
    } else if (response.status === 403 || response.status === 404) {
      setMessage(`Request refused (${response.status}). Check the selected tenant and your access.`, "error");
    } else if (response.status === 422) {
      setMessage("Input rejected (422). The response contains the validation details.", "error");
    } else if (response.status === 429) {
      setMessage("Weekly allowance exhausted (429). See the response for reset details.", "error");
    } else {
      setMessage(`Request failed (${response.status}). See the response for details.`, "error");
    }
  } catch {
    if (current !== generation) return;
    result.textContent = "";
    result.hidden = true;
    setMessage("Could not reach the local service. Check that the fixture is running and retry.", "error");
  } finally {
    busy = false;
    updateControls();
  }
}

function tenant() {
  const value = $("tenant").value.trim();
  if (!value) {
    setMessage("Enter a tenant before making a request.", "error");
    $("tenant").focus();
  }
  return value;
}

$("tenant").addEventListener("input", () => {
  for (const result of results) {
    result.textContent = "";
    result.hidden = true;
  }
});
$("load-ticket").addEventListener("click", () => {
  const value = tenant();
  if (value) perform("GET", `/api/ticket?tenant=${encodeURIComponent(value)}`, $("ticket-result"));
});
$("load-usage").addEventListener("click", () => {
  const value = tenant();
  if (value) perform("GET", `/api/usage?tenant=${encodeURIComponent(value)}`, $("usage-result"));
});
function evaluate(invalid) {
  const value = tenant();
  if (value) perform("POST", "/api/evaluate", $("evaluate-result"), {
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ tenant_id: value, ticket_id: invalid ? 42 : "t-17" })
  });
}
$("evaluate").addEventListener("click", () => evaluate(false));
$("evaluate-invalid").addEventListener("click", () => evaluate(true));
$("sign-out").addEventListener("click", async () => {
  if (busy) return;
  busy = true;
  updateControls();
  clearProtected();
  setMessage("Signing out…");
  try {
    const { response, body } = await request("POST", "/sign-out");
    signedOut(response.ok ? "Signed out. Sign in to access the protected ticket desk." : "Sign-out was not confirmed; the server session may still be active. Try again when the service is available.", response.ok ? "" : "error");
    if (!response.ok) $("session-label").textContent = "Session unavailable";
    appendResponse("POST", "/sign-out", response, body);
  } catch {
    signedOut("Could not reach the sign-out service. The local display was cleared, but the server session may still be active.", "error");
    $("session-label").textContent = "Session unavailable";
  } finally {
    busy = false;
    updateControls();
  }
});

initialize();
