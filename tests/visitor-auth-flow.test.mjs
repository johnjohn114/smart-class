import test from "node:test";
import assert from "node:assert/strict";
import fs from "node:fs";
import vm from "node:vm";

const appSource = fs.readFileSync(new URL("../app.js", import.meta.url), "utf8");

function response(status, body) {
  return {
    ok: status >= 200 && status < 300,
    status,
    async json() { return body; },
    async text() { return JSON.stringify(body); },
  };
}

function harness(fetchQueue, initialStorage = {}) {
  const storage = new Map(Object.entries(initialStorage));
  const elements = new Map();
  for (const id of ["visitorEmail", "visitorPassword", "visitorLoginButton", "visitorGate", "visitorLogout", "visitorLoginError"]) {
    elements.set(id, {
      value: id === "visitorEmail" ? "visitor@example.test" : id === "visitorPassword" ? "not-a-real-password" : "",
      textContent: "",
      attributes: {},
      classList: {
        values: new Set(),
        add(value) { this.values.add(value); },
        remove(value) { this.values.delete(value); },
        contains(value) { return this.values.has(value); },
      },
      setAttribute(name, value) { this.attributes[name] = value; },
      removeAttribute(name) { delete this.attributes[name]; },
    });
  }

  const document = {
    documentElement: { dataset: {} },
    getElementById(id) { return elements.get(id) || null; },
    addEventListener() {},
    querySelectorAll() { return []; },
  };
  const context = {
    SUPABASE_URL: "https://example.supabase.co",
    SUPABASE_ANON_KEY: "test-publishable-key",
    document,
    localStorage: {
      getItem(key) { return storage.has(key) ? storage.get(key) : null; },
      setItem(key, value) { storage.set(key, String(value)); },
      removeItem(key) { storage.delete(key); },
    },
    sessionStorage: { getItem() { return null; }, setItem() {} },
    matchMedia() { return { matches: false, addEventListener() {} }; },
    fetch: async (...args) => {
      assert.ok(fetchQueue.length, "unexpected extra fetch: " + String(args[0]));
      const next = fetchQueue.shift();
      if (next instanceof Error) throw next;
      return next;
    },
    console: { error() {}, warn() {}, log() {} },
    Date,
    URL,
  };
  context.window = context;
  context.addEventListener = () => {};
  vm.runInNewContext(appSource, context, { filename: "app.js" });
  return { context, elements, storage };
}

test("visitor login grants access only when both account flags are true", async () => {
  const h = harness([
    response(200, { access_token: "access-ok", refresh_token: "refresh-ok" }),
    response(200, { id: "visitor-1" }),
    response(200, [{ active: true, is_active: true }]),
  ]);
  let loaded = 0;
  h.context.requestNativePushToken = () => {};
  h.context.loadSite = async () => { loaded++; };
  h.context.loadMyTickets = async () => { loaded++; };

  await h.context.visitorLogin();

  assert.equal(h.storage.get("visitor_access_token"), "access-ok");
  assert.equal(h.elements.get("visitorGate").classList.contains("hidden"), true);
  assert.equal(h.elements.get("visitorLogout").classList.contains("hidden"), false);
  assert.equal(loaded, 2);
});

test("visitor login clears the session and blocks an inactive account", async () => {
  const h = harness([
    response(200, { access_token: "access-disabled", refresh_token: "refresh-disabled" }),
    response(200, { id: "visitor-2" }),
    response(200, [{ active: false, is_active: false }]),
  ]);
  await h.context.visitorLogin();

  assert.equal(h.storage.has("visitor_access_token"), false);
  assert.equal(h.storage.has("visitor_refresh_token"), false);
  assert.match(h.elements.get("visitorLoginError").textContent, /已停用/);
  assert.equal(h.elements.get("visitorGate").classList.contains("hidden"), false);
});

test("visitor login fails closed when account status cannot be confirmed", async () => {
  const h = harness([
    response(200, { access_token: "access-unknown", refresh_token: "refresh-unknown" }),
    response(200, { id: "visitor-3" }),
    response(503, { message: "temporarily unavailable" }),
  ]);
  await h.context.visitorLogin();

  assert.equal(h.storage.has("visitor_access_token"), false);
  assert.equal(h.storage.has("visitor_refresh_token"), false);
  assert.match(h.elements.get("visitorLoginError").textContent, /無法確認/);
});

test("session restoration refreshes an expired token then checks visitor status", async () => {
  const h = harness([
    response(401, { message: "expired" }),
    response(200, { access_token: "access-refreshed", refresh_token: "refresh-rotated" }),
    response(200, { id: "visitor-4" }),
    response(200, [{ active: true, is_active: true }]),
  ], {
    visitor_access_token: "access-expired",
    visitor_refresh_token: "refresh-before",
  });

  const ok = await h.context.ensureVisitorSession();

  assert.equal(ok, true);
  assert.equal(h.storage.get("visitor_access_token"), "access-refreshed");
  assert.equal(h.storage.get("visitor_refresh_token"), "refresh-rotated");
});
