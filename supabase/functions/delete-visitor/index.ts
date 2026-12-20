import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";
import { createSecretKeyFetch, parseDefaultApiKey } from "./api-keys.ts";

const ALLOWED_ORIGIN = "https://johnjohn114.github.io";
const MAX_BODY_BYTES = 4096;
const UUID_PATTERN =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

function corsHeaders(originAllowed: boolean) {
  const headers = new Headers({
    "Vary": "Origin",
    "Cache-Control": "no-store",
  });
  if (originAllowed) {
    headers.set("Access-Control-Allow-Origin", ALLOWED_ORIGIN);
    headers.set(
      "Access-Control-Allow-Headers",
      "authorization, x-client-info, apikey, content-type, x-retry-count",
    );
    headers.set("Access-Control-Allow-Methods", "POST, OPTIONS");
    headers.set("Access-Control-Max-Age", "86400");
  }
  return headers;
}

function json(body: unknown, status = 200, originAllowed = true) {
  const headers = corsHeaders(originAllowed);
  headers.set("Content-Type", "application/json; charset=utf-8");
  return new Response(JSON.stringify(body), { status, headers });
}

function createClients() {
  const url = Deno.env.get("SUPABASE_URL");
  if (!url) throw new Error("Missing SUPABASE_URL");

  // Use the current named-key environment variables. New secret keys are not
  // JWTs, so the admin client must send the secret only in the apikey header.
  const publishableKey = parseDefaultApiKey(
    Deno.env.get("SUPABASE_PUBLISHABLE_KEYS"),
    "SUPABASE_PUBLISHABLE_KEYS",
  );
  const secretKey = parseDefaultApiKey(
    Deno.env.get("SUPABASE_SECRET_KEYS"),
    "SUPABASE_SECRET_KEYS",
  );

  const admin = createClient(url, secretKey, {
    global: { fetch: createSecretKeyFetch(fetch) },
    auth: {
      persistSession: false,
      autoRefreshToken: false,
      detectSessionInUrl: false,
    },
  });
  return { url, publishableKey, admin };
}

Deno.serve(async (req) => {
  const origin = req.headers.get("Origin");
  const originAllowed = !origin || origin === ALLOWED_ORIGIN;
  if (!originAllowed) return json({ error: "不允許的來源。" }, 403, false);

  if (req.method === "OPTIONS") {
    return new Response(null, { status: 204, headers: corsHeaders(originAllowed) });
  }
  if (req.method !== "POST") return json({ error: "只接受 POST。" }, 405, originAllowed);

  if (!(req.headers.get("Content-Type") || "").toLowerCase().startsWith("application/json")) {
    return json({ error: "Content-Type 必須是 application/json。" }, 415, originAllowed);
  }

  const declaredLength = Number(req.headers.get("Content-Length") || "0");
  if (Number.isFinite(declaredLength) && declaredLength > MAX_BODY_BYTES) {
    return json({ error: "請求內容過大。" }, 413, originAllowed);
  }

  try {
    const bytes = new Uint8Array(await req.arrayBuffer());
    if (bytes.byteLength > MAX_BODY_BYTES) {
      return json({ error: "請求內容過大。" }, 413, originAllowed);
    }

    let body: unknown;
    try {
      body = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(bytes));
    } catch {
      return json({ error: "請求內容不是有效 JSON。" }, 400, originAllowed);
    }

    if (!body || typeof body !== "object" || Array.isArray(body)) {
      return json({ error: "請求內容必須是 JSON 物件。" }, 400, originAllowed);
    }
    const payload = body as Record<string, unknown>;
    if (
      Object.keys(payload).some((key) => key !== "user_id") ||
      typeof payload.user_id !== "string"
    ) {
      return json({ error: "請求欄位不正確。" }, 400, originAllowed);
    }
    const userId = payload.user_id.trim();
    if (!UUID_PATTERN.test(userId)) {
      return json({ error: "訪客帳號 ID 格式不正確。" }, 400, originAllowed);
    }

    const authorization = req.headers.get("Authorization") || "";
    const tokenMatch = authorization.match(/^Bearer\s+([^\s]+)$/i);
    if (!tokenMatch) return json({ error: "請先登入管理員帳號。" }, 401, originAllowed);

    const { url, publishableKey, admin } = createClients();
    const callerClient = createClient(url, publishableKey, {
      global: { headers: { Authorization: `Bearer ${tokenMatch[1]}` } },
      auth: {
        persistSession: false,
        autoRefreshToken: false,
        detectSessionInUrl: false,
      },
    });
    const { data: { user: caller }, error: callerError } =
      await callerClient.auth.getUser(tokenMatch[1]);
    if (callerError || !caller) {
      return json({ error: "管理員登入狀態無效，請重新登入。" }, 401, originAllowed);
    }

    const { data: callerProfile, error: callerProfileError } = await admin
      .from("profiles").select("role").eq("id", caller.id).maybeSingle();
    if (callerProfileError) {
      console.error("delete-visitor: caller role lookup failed", callerProfileError);
      return json({ error: "目前無法確認管理員權限，未執行刪除。" }, 500, originAllowed);
    }
    if (callerProfile?.role !== "admin") {
      return json({ error: "只有管理員可以刪除訪客帳號。" }, 403, originAllowed);
    }
    if (caller.id === userId) {
      return json({ error: "不可刪除目前登入的管理員帳號。" }, 400, originAllowed);
    }

    const { data: targetProfile, error: targetProfileError } = await admin
      .from("profiles").select("role").eq("id", userId).maybeSingle();
    if (targetProfileError) {
      console.error("delete-visitor: target role lookup failed", targetProfileError);
      return json({ error: "目前無法確認目標帳號身分，未執行刪除。" }, 500, originAllowed);
    }
    if (targetProfile?.role !== "visitor") {
      return json({ error: "目標帳號不是訪客帳號，未執行刪除。" }, 403, originAllowed);
    }

    const { data: visitor, error: visitorError } = await admin
      .from("visitor_accounts").select("id").eq("id", userId).maybeSingle();
    if (visitorError) {
      console.error("delete-visitor: visitor lookup failed", visitorError);
      return json({ error: "目前無法確認訪客資料，未執行刪除。" }, 500, originAllowed);
    }
    if (!visitor) return json({ error: "找不到訪客帳號，未執行刪除。" }, 404, originAllowed);

    // Preserve version-release audit history when a non-cascading FK exists.
    const { count: releaseCount, error: releaseError } = await admin
      .from("app_releases").select("id", { count: "exact", head: true })
      .eq("created_by", userId);
    if (releaseError) {
      console.error("delete-visitor: release dependency check failed", releaseError);
      return json({ error: "目前無法確認帳號關聯資料，未執行刪除。" }, 500, originAllowed);
    }
    if ((releaseCount || 0) > 0) {
      return json({
        error: "此帳號仍關聯到版本發布紀錄。為保留紀錄完整性，系統未執行刪除。",
      }, 409, originAllowed);
    }

    const { error: deleteError } = await admin.auth.admin.deleteUser(userId);
    if (deleteError) {
      console.error("delete-visitor: Auth deletion failed", deleteError);
      return json({
        error: "刪除未完成。帳號可能仍有儲存檔案或其他受資料庫限制的關聯資料；請由授權管理員檢查後再處理。",
      }, 409, originAllowed);
    }

    return json({ ok: true, deleted: true }, 200, originAllowed);
  } catch (error) {
    console.error("delete-visitor error:", error);
    return json({ error: "刪除服務發生錯誤，未能確認刪除結果。" }, 500, originAllowed);
  }
});
