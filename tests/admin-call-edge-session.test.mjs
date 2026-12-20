import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";
import vm from "node:vm";

const ADMIN_SOURCE = new URL("../admin.js", import.meta.url);
const SUPABASE_URL = "https://project.example.test";
const PUBLISHABLE_KEY = "sb_publishable_test-only";

function makeStorage(initial = {}) {
  const values = new Map(Object.entries(initial));
  return {
    getItem(key) { return values.has(key) ? values.get(key) : null; },
    setItem(key, value) { values.set(key, String(value)); },
    removeItem(key) { values.delete(key); },
    key(index) { return [...values.keys()][index] ?? null; },
    get length() { return values.size; },
    snapshot() { return Object.fromEntries(values); },
    [Symbol.iterator]() { return values[Symbol.iterator](); },
  };
}

async function runCallEdge(fetchImpl, storageValues = {
  access_token: "expired-access",
  refresh_token: "old-refresh",
}) {
  const localStorage = makeStorage(storageValues);
  const sessionStorage = makeStorage();
  const document = {
    getElementById() { return null; },
    querySelector() { return null; },
    querySelectorAll() { return []; },
    addEventListener() {},
  };
  const context = {
    SUPABASE_URL,
    SUPABASE_ANON_KEY: PUBLISHABLE_KEY,
    localStorage,
    sessionStorage,
    document,
    window: {},
    fetch: fetchImpl,
    console,
  };
  const source = await readFile(ADMIN_SOURCE, "utf8");
  vm.runInNewContext(
    `${source}\nasync function __invokeCallEdge() {
      return await callEdge("set-visitor-status", { user_id: "visitor-id", active: false });
    }`,
    context,
  );
  const result = await vm.runInContext("__invokeCallEdge()", context);
  return { result, localStorage, sessionStorage };
}

function jsonResponse(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}

test("callEdge refreshes an expired admin session once and retries with the new JWT", async () => {
  const requests = [];
  const fetchImpl = async (url, init) => {
    requests.push({ url, headers: new Headers(init.headers), body: init.body });
    if (url.includes("/auth/v1/token?grant_type=refresh_token")) {
      assert.deepEqual(JSON.parse(init.body), { refresh_token: "old-refresh" });
      return jsonResponse({ access_token: "fresh-access", refresh_token: "rotated-refresh" });
    }
    if (requests.filter((item) => item.url.includes("/functions/v1/")).length === 1) {
      return jsonResponse({ error: "expired" }, 401);
    }
    return jsonResponse({ success: true, active: false, is_active: false });
  };

  const { result, localStorage } = await runCallEdge(fetchImpl);
  assert.equal(result.success, true);

  const edgeRequests = requests.filter((item) => item.url.includes("/functions/v1/"));
  assert.equal(edgeRequests.length, 2);
  assert.equal(edgeRequests[0].headers.get("apikey"), PUBLISHABLE_KEY);
  assert.equal(edgeRequests[0].headers.get("authorization"), "Bearer expired-access");
  assert.equal(edgeRequests[1].headers.get("apikey"), PUBLISHABLE_KEY);
  assert.equal(edgeRequests[1].headers.get("authorization"), "Bearer fresh-access");
  assert.equal(localStorage.getItem("access_token"), "fresh-access");
  assert.equal(localStorage.getItem("refresh_token"), "rotated-refresh");
});

test("callEdge does not retry when no refresh token is available", async () => {
  const requests = [];
  const fetchImpl = async (url, init) => {
    requests.push(url);
    return jsonResponse({ error: "expired" }, 401);
  };

  await assert.rejects(
    runCallEdge(fetchImpl, { access_token: "expired-access" }),
    /HTTP 401/,
  );
  assert.equal(requests.length, 1);
});

test("callEdge does not retry when refresh fails", async () => {
  const requests = [];
  const fetchImpl = async (url) => {
    requests.push(url);
    if (url.includes("/auth/v1/token?grant_type=refresh_token")) {
      return jsonResponse({ error: "invalid_grant" }, 400);
    }
    return jsonResponse({ error: "expired" }, 401);
  };

  await assert.rejects(runCallEdge(fetchImpl), /HTTP 401/);
  assert.equal(requests.filter((url) => url.includes("/functions/v1/")).length, 1);
  assert.equal(requests.filter((url) => url.includes("/auth/v1/token")).length, 1);
});

test("callEdge retries at most once when the refreshed JWT is also rejected", async () => {
  const requests = [];
  const fetchImpl = async (url) => {
    requests.push(url);
    if (url.includes("/auth/v1/token?grant_type=refresh_token")) {
      return jsonResponse({ access_token: "fresh-access", refresh_token: "rotated-refresh" });
    }
    return jsonResponse({ error: "still unauthorized" }, 401);
  };

  await assert.rejects(runCallEdge(fetchImpl), /still unauthorized/);
  assert.equal(requests.filter((url) => url.includes("/functions/v1/")).length, 2);
  assert.equal(requests.filter((url) => url.includes("/auth/v1/token")).length, 1);
});

test("callEdge does not refresh on non-401 responses", async () => {
  const requests = [];
  const fetchImpl = async (url) => {
    requests.push(url);
    return jsonResponse({ error: "forbidden" }, 403);
  };

  await assert.rejects(runCallEdge(fetchImpl), /forbidden/);
  assert.equal(requests.length, 1);
});

test("the test exercises the checked-in admin.js source", async () => {
  const source = await readFile(ADMIN_SOURCE, "utf8");
  assert.match(source, /async function callEdge\(path,body\)/);
  assert.match(source, /if\(r\.status===401&&await refreshAccessToken\(\)\)r=await request\(\)/);
});
