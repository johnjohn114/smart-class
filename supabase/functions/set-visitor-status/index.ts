import { createClient } from "jsr:@supabase/supabase-js@2";

const ALLOWED_ORIGIN = "https://johnjohn114.github.io";
const MAX_BODY_BYTES = 4096;
const UUID_PATTERN =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

type VisitorStatus = { active: boolean; is_active: boolean };
type Identity = { userId: string; callerProfile: { role: string } | null };

export type StatusDependencies = {
  authenticate(token: string): Promise<Identity | null>;
  getTargetProfile(userId: string): Promise<{ role: string } | null>;
  getVisitorStatus(userId: string): Promise<VisitorStatus | null>;
  updateVisitorStatus(
    userId: string,
    active: boolean,
    visitor: VisitorStatus,
  ): Promise<boolean>;
};

function json(body: unknown, status: number, originAllowed: boolean): Response {
  const headers = new Headers({
    "Content-Type": "application/json; charset=utf-8",
    "Cache-Control": "no-store",
    "Vary": "Origin",
  });
  if (originAllowed) {
    headers.set("Access-Control-Allow-Origin", ALLOWED_ORIGIN);
    headers.set("Access-Control-Allow-Headers", "authorization, x-client-info, apikey, content-type");
    headers.set("Access-Control-Allow-Methods", "POST, OPTIONS");
    headers.set("Access-Control-Max-Age", "86400");
  }
  return new Response(JSON.stringify(body), { status, headers });
}

export function createSetVisitorStatusHandler(
  deps: StatusDependencies,
): (req: Request) => Promise<Response> {
  return async (req: Request): Promise<Response> => {
    const origin = req.headers.get("Origin");
    const originAllowed = !origin || origin === ALLOWED_ORIGIN;
    if (!originAllowed) return json({ error: "不允許的來源" }, 403, false);

    if (req.method === "OPTIONS") {
      return new Response(null, {
        status: 204,
        headers: {
          "Access-Control-Allow-Origin": ALLOWED_ORIGIN,
          "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
          "Access-Control-Allow-Methods": "POST, OPTIONS",
          "Access-Control-Max-Age": "86400",
          "Vary": "Origin",
        },
      });
    }
    if (req.method !== "POST") return json({ error: "只接受 POST" }, 405, originAllowed);

    const authorization = req.headers.get("Authorization") || "";
    const bearer = authorization.match(/^Bearer\s+([^\s]+)$/i);
    if (!bearer) return json({ error: "請先登入管理員帳號" }, 401, originAllowed);

    if (!(req.headers.get("Content-Type") || "").toLowerCase().startsWith("application/json")) {
      return json({ error: "請使用 JSON 格式" }, 415, originAllowed);
    }

    const declaredLength = Number(req.headers.get("Content-Length") || "0");
    if (Number.isFinite(declaredLength) && declaredLength > MAX_BODY_BYTES) {
      return json({ error: "請求內容過大" }, 413, originAllowed);
    }

    let raw: string;
    try {
      const bytes = new Uint8Array(await req.arrayBuffer());
      if (bytes.byteLength > MAX_BODY_BYTES) return json({ error: "請求內容過大" }, 413, originAllowed);
      raw = new TextDecoder("utf-8", { fatal: true }).decode(bytes);
    } catch {
      return json({ error: "請求內容格式錯誤" }, 400, originAllowed);
    }

    let body: Record<string, unknown>;
    try {
      const parsed: unknown = JSON.parse(raw);
      if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
        return json({ error: "請求內容必須是 JSON 物件" }, 400, originAllowed);
      }
      body = parsed as Record<string, unknown>;
    } catch {
      return json({ error: "JSON 格式錯誤" }, 400, originAllowed);
    }

    if (
      Object.keys(body).some((key) => key !== "user_id" && key !== "active") ||
      typeof body.user_id !== "string" ||
      !UUID_PATTERN.test(body.user_id) ||
      typeof body.active !== "boolean"
    ) {
      return json({ error: "訪客 ID 或啟用狀態格式不正確" }, 400, originAllowed);
    }

    try {
      const identity = await deps.authenticate(bearer[1]);
      if (!identity) return json({ error: "登入狀態無效，請重新登入" }, 401, originAllowed);

      const callerProfile = identity.callerProfile;
      if (callerProfile?.role !== "admin") {
        return json({ error: "沒有管理員權限" }, 403, originAllowed);
      }

      const targetProfile = await deps.getTargetProfile(body.user_id);
      if (!targetProfile) return json({ error: "找不到目標帳號" }, 404, originAllowed);
      if (targetProfile?.role !== "visitor") {
        return json({ error: "只能啟用或停用訪客帳號" }, 403, originAllowed);
      }

      const visitor = await deps.getVisitorStatus(body.user_id);
      if (!visitor) return json({ error: "找不到訪客帳號資料" }, 404, originAllowed);
      if (typeof visitor.active !== "boolean" || typeof visitor.is_active !== "boolean") {
        return json({ error: "訪客帳號狀態資料不完整，未進行變更" }, 409, originAllowed);
      }

      const active = body.active;
      const updated = await deps.updateVisitorStatus(body.user_id, active, visitor);
      if (!updated) {
        return json({ error: "帳號狀態已被其他操作更新，請重新整理後再試" }, 409, originAllowed);
      }

      return json({ success: true, user_id: body.user_id, active, is_active: active }, 200, originAllowed);
    } catch (error) {
      console.error("set-visitor-status error:", error);
      return json({ error: "伺服器暫時無法完成操作，請稍後再試" }, 500, originAllowed);
    }
  };
}

function readDefaultApiKey(envName: "SUPABASE_PUBLISHABLE_KEYS" | "SUPABASE_SECRET_KEYS"): string {
  const raw = Deno.env.get(envName);
  if (!raw) throw new Error(`Missing Supabase environment variable: ${envName}`);

  let parsed: unknown;
  try {
    parsed = JSON.parse(raw);
  } catch {
    throw new Error(`Invalid JSON in Supabase environment variable: ${envName}`);
  }

  if (
    !parsed ||
    typeof parsed !== "object" ||
    Array.isArray(parsed) ||
    typeof (parsed as Record<string, unknown>).default !== "string" ||
    !(parsed as Record<string, string>).default.trim()
  ) {
    throw new Error(`Default API key is missing from Supabase environment variable: ${envName}`);
  }

  return (parsed as Record<string, string>).default;
}

function createProductionDependencies(): StatusDependencies {
  const url = Deno.env.get("SUPABASE_URL");
  const publishableKey = readDefaultApiKey("SUPABASE_PUBLISHABLE_KEYS");
  const secretKey = readDefaultApiKey("SUPABASE_SECRET_KEYS");
  if (!url) throw new Error("Supabase Edge Function URL is not configured");

  // New Supabase API keys are not JWTs. Send the secret key in apikey only;
  // never let supabase-js turn it into an Authorization: Bearer header.
  const adminFetch: typeof fetch = (input, init) => {
    const headers = new Headers(input instanceof Request ? input.headers : undefined);
    if (init?.headers) {
      new Headers(init.headers).forEach((value, key) => headers.set(key, value));
    }
    headers.delete("Authorization");
    return fetch(input, { ...init, headers });
  };

  const adminClient = createClient(url, secretKey, {
    global: { fetch: adminFetch },
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
  });

  return {
    async authenticate(token) {
      // The publishable key is sent as apikey; the caller's JWT remains the
      // Authorization bearer token and is independently verified with Auth.
      const userClient = createClient(url, publishableKey, {
        global: { headers: { Authorization: `Bearer ${token}` } },
        auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
      });
      const { data: { user }, error: authError } = await userClient.auth.getUser();
      if (authError || !user) return null;

      const { data: callerProfile, error: profileError } = await adminClient
        .from("profiles")
        .select("role")
        .eq("id", user.id)
        .maybeSingle();
      if (profileError) throw profileError;
      return { userId: user.id, callerProfile };
    },

    async getTargetProfile(userId) {
      const { data, error } = await adminClient.from("profiles")
        .select("role").eq("id", userId).maybeSingle();
      if (error) throw error;
      return data;
    },

    async getVisitorStatus(userId) {
      const { data, error } = await adminClient.from("visitor_accounts")
        .select("active,is_active").eq("id", userId).maybeSingle();
      if (error) throw error;
      return data;
    },

    async updateVisitorStatus(userId, active, visitor) {
      // Do not change Supabase Auth ban state; the feature uses the two DB flags.
      // Compare both previous values so concurrent admin changes are not overwritten.
      const { data, error } = await adminClient.from("visitor_accounts")
        .update({ active, is_active: active })
        .eq("id", userId)
        .eq("active", visitor.active)
        .eq("is_active", visitor.is_active)
        .select("id")
        .maybeSingle();
      if (error) throw error;
      return Boolean(data?.id);
    },
  };
}
if (import.meta.main) {
  try {
    Deno.serve(createSetVisitorStatusHandler(createProductionDependencies()));
  } catch (error) {
    console.error("set-visitor-status configuration error:", error);
    Deno.serve(() => json({ error: "伺服器設定不完整" }, 500, false));
  }
}
