import {
  createSetVisitorStatusHandler,
  type StatusDependencies,
} from "../../functions/set-visitor-status/index.ts";

const ADMIN_ID = "123e4567-e89b-42d3-a456-426614174000";
const VISITOR_ID = "223e4567-e89b-42d3-a456-426614174000";
const ORIGIN = "https://johnjohn114.github.io";

function setup(overrides: Partial<StatusDependencies> = {}) {
  const calls: Array<Record<string, unknown>> = [];
  const deps: StatusDependencies = {
    authenticate: async (token) => token === "valid-admin"
      ? { userId: ADMIN_ID, callerProfile: { role: "admin" } }
      : token === "valid-member"
      ? { userId: ADMIN_ID, callerProfile: { role: "member" } }
      : null,
    getTargetProfile: async () => ({ role: "visitor" }),
    getVisitorStatus: async () => ({ active: true, is_active: true }),
    updateVisitorStatus: async (userId, active, visitor) => {
      calls.push({ userId, active, visitor });
      return true;
    },
    ...overrides,
  };
  return { handler: createSetVisitorStatusHandler(deps), calls };
}

function request(
  body: unknown = { user_id: VISITOR_ID, active: false },
  options: { token?: string; origin?: string; method?: string; rawBody?: string } = {},
): Request {
  const headers = new Headers({ "Content-Type": "application/json" });
  if (options.token) headers.set("Authorization", `Bearer ${options.token}`);
  if (options.origin !== "") headers.set("Origin", options.origin ?? ORIGIN);
  return new Request("https://edge.example.test/set-visitor-status", {
    method: options.method ?? "POST",
    headers,
    body: (options.method === "GET" || options.method === "HEAD")
      ? undefined
      : options.rawBody ?? JSON.stringify(body),
  });
}

async function json(response: Response) {
  return await response.json() as Record<string, unknown>;
}

Deno.test("requires an authenticated bearer token", async () => {
  const { handler } = setup();
  if ((await handler(request())).status !== 401) throw new Error("missing bearer must return 401");
});

Deno.test("rejects invalid JWT and non-admin caller", async () => {
  const invalid = await setup().handler(request(undefined, { token: "expired" }));
  if (invalid.status !== 401) throw new Error("invalid token must return 401");
  const member = await setup().handler(request(undefined, { token: "valid-member" }));
  if (member.status !== 403) throw new Error("non-admin must return 403");
});

Deno.test("validates method, origin, content type, and JSON shape", async () => {
  const { handler } = setup();
  if ((await handler(request(undefined, { token: "valid-admin", method: "GET" }))).status !== 405) {
    throw new Error("GET must return 405");
  }
  if ((await handler(request(undefined, { token: "valid-admin", origin: "https://evil.example" }))).status !== 403) {
    throw new Error("untrusted origin must return 403");
  }
  const noJson = new Request("https://edge.example.test/set-visitor-status", {
    method: "POST",
    headers: { Authorization: "Bearer valid-admin", Origin: ORIGIN, "Content-Type": "text/plain" },
    body: "{}",
  });
  if ((await handler(noJson)).status !== 415) throw new Error("non-JSON must return 415");
  if ((await handler(request(undefined, { token: "valid-admin", rawBody: "{" }))).status !== 400) {
    throw new Error("malformed JSON must return 400");
  }
});

Deno.test("rejects oversized request bodies and invalid payload fields", async () => {
  const { handler } = setup();
  const oversized = await handler(request(undefined, {
    token: "valid-admin",
    rawBody: JSON.stringify({ user_id: VISITOR_ID, active: false, extra: "x".repeat(5000) }),
  }));
  if (oversized.status !== 413) throw new Error("oversized body must return 413");
  for (const payload of [
    { user_id: "not-a-uuid", active: false },
    { user_id: VISITOR_ID, active: "false" },
    { user_id: VISITOR_ID, active: false, role: "admin" },
    [],
    null,
  ]) {
    if ((await handler(request(payload, { token: "valid-admin" }))).status !== 400) {
      throw new Error("invalid payload must return 400");
    }
  }
});

Deno.test("only an admin may change an existing visitor account", async () => {
  const nonVisitor = await setup({ getTargetProfile: async () => ({ role: "member" }) })
    .handler(request(undefined, { token: "valid-admin" }));
  if (nonVisitor.status !== 403) throw new Error("non-visitor target must return 403");
  const missingProfile = await setup({ getTargetProfile: async () => null })
    .handler(request(undefined, { token: "valid-admin" }));
  if (missingProfile.status !== 404) throw new Error("missing target must return 404");
  const missingVisitor = await setup({ getVisitorStatus: async () => null })
    .handler(request(undefined, { token: "valid-admin" }));
  if (missingVisitor.status !== 404) throw new Error("missing visitor row must return 404");
});

Deno.test("updates both activation flags together for enable and disable", async () => {
  for (const active of [false, true]) {
    const { handler, calls } = setup();
    const response = await handler(request({ user_id: VISITOR_ID, active }, { token: "valid-admin" }));
    const body = await json(response);
    if (response.status !== 200 || body.success !== true) throw new Error("valid admin update should succeed");
    if (body.active !== active || body.is_active !== active) throw new Error("response flags must match");
    if (calls.length !== 1 || calls[0].active !== active || calls[0].userId !== VISITOR_ID) {
      throw new Error("expected a single synchronized visitor status update");
    }
  }
});

Deno.test("reports concurrent status changes instead of overwriting them", async () => {
  const { handler } = setup({ updateVisitorStatus: async () => false });
  const response = await handler(request(undefined, { token: "valid-admin" }));
  if (response.status !== 409) throw new Error("stale status update must return 409");
});



import { createClient } from "jsr:@supabase/supabase-js@2";
import {
  createSecretKeyFetch,
  parseDefaultApiKey,
} from "../../functions/set-visitor-status/api-keys.ts";

Deno.test("parses default publishable and secret keys from JSON environment values", () => {
  const publishable = parseDefaultApiKey(
    JSON.stringify({ default: "sb_publishable_ci-only", secondary: "ignored" }),
    "SUPABASE_PUBLISHABLE_KEYS",
  );
  const secret = parseDefaultApiKey(
    JSON.stringify({ default: "sb_secret_ci-only" }),
    "SUPABASE_SECRET_KEYS",
  );
  if (publishable !== "sb_publishable_ci-only") throw new Error("wrong default publishable key");
  if (secret !== "sb_secret_ci-only") throw new Error("wrong default secret key");
});

Deno.test("rejects missing, malformed, or empty default API key configuration", () => {
  const invalidValues: Array<string | undefined> = [
    undefined,
    "",
    "{",
    "[]",
    JSON.stringify({}),
    JSON.stringify({ default: "" }),
    JSON.stringify({ default: 42 }),
  ];
  for (const value of invalidValues) {
    let rejected = false;
    try {
      parseDefaultApiKey(value, "SUPABASE_SECRET_KEYS");
    } catch {
      rejected = true;
    }
    if (!rejected) throw new Error("invalid key configuration must be rejected");
  }
});

Deno.test("PostgREST admin client sends the secret key as apikey only", async () => {
  const capture: { headers: Headers | null } = { headers: null };
  const secretKey = "sb_secret_ci-only";
  const client = createClient("https://project.example.test", secretKey, {
    global: {
      fetch: createSecretKeyFetch(async (input, init) => {
        capture.headers = new Headers(init?.headers ?? (input instanceof Request ? input.headers : undefined));
        return new Response("[]", {
          status: 200,
          headers: { "Content-Type": "application/json" },
        });
      }),
    },
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
  });

  const { error } = await client.from("profiles").select("role").limit(1);
  if (error) throw error;
  const captured = capture.headers;
  if (!captured || captured.get("apikey") !== secretKey) {
    throw new Error("PostgREST request must retain the secret apikey header");
  }
  if (captured.has("Authorization")) {
    throw new Error("secret key must never be sent as an Authorization bearer token");
  }
});

Deno.test("Auth user client keeps publishable apikey and caller JWT bearer separate", async () => {
  const capture: { headers: Headers | null } = { headers: null };
  const publishableKey = "sb_publishable_ci-only";
  const userJwt = "synthetic-user-jwt";
  const client = createClient("https://project.example.test", publishableKey, {
    global: {
      headers: { Authorization: `Bearer ${userJwt}` },
      fetch: async (input, init) => {
        capture.headers = new Headers(init?.headers ?? (input instanceof Request ? input.headers : undefined));
        return new Response(JSON.stringify({ id: "123e4567-e89b-42d3-a456-426614174000" }), {
          status: 200,
          headers: { "Content-Type": "application/json" },
        });
      },
    },
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
  });

  const { error } = await client.auth.getUser(userJwt);
  if (error) throw error;
  const captured = capture.headers;
  if (!captured || captured.get("apikey") !== publishableKey) {
    throw new Error("Auth request must send the publishable apikey");
  }
  if (captured.get("Authorization") !== `Bearer ${userJwt}`) {
    throw new Error("Auth request must preserve the caller JWT bearer token");
  }
});
