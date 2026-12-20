import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

const ALLOWED_ORIGIN = "https://johnjohn114.github.io";
const corsHeaders = {
  "Access-Control-Allow-Origin": ALLOWED_ORIGIN,
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Access-Control-Max-Age": "86400",
  "Vary": "Origin",
};

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json; charset=utf-8" },
  });
}

Deno.serve(async (req) => {
  const origin = req.headers.get("Origin");
  if (origin !== ALLOWED_ORIGIN) {
    return new Response("Forbidden origin", { status: 403 });
  }

  if (req.method === "OPTIONS") {
    return new Response(null, { status: 204, headers: corsHeaders });
  }
  if (req.method !== "POST") return json({ error: "只接受 POST。" }, 405);

  if (!(req.headers.get("Content-Type") || "").toLowerCase().includes("application/json")) {
    return json({ error: "Content-Type 必須是 application/json。" }, 415);
  }

  const declaredLength = Number(req.headers.get("Content-Length") || 0);
  if (declaredLength > 4096) return json({ error: "請求內容過大。" }, 413);

  try {
    const rawBody = await req.text();
    if (rawBody.length > 4096) return json({ error: "請求內容過大。" }, 413);

    let body: unknown;
    try {
      body = JSON.parse(rawBody);
    } catch {
      return json({ error: "請求內容不是有效 JSON。" }, 400);
    }

    const payload = body as { user_id?: unknown };
    const userId = typeof payload?.user_id === "string" ? payload.user_id.trim() : "";
    if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(userId)) {
      return json({ error: "訪客帳號 ID 格式不正確。" }, 400);
    }

    const url = Deno.env.get("SUPABASE_URL");
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!url || !anonKey || !serviceKey) {
      console.error("delete-visitor: required Supabase environment is missing");
      return json({ error: "刪除服務目前尚未完成設定。" }, 500);
    }

    const authorization = req.headers.get("Authorization") || "";
    const tokenMatch = authorization.match(/^Bearer\s+(.+)$/i);
    if (!tokenMatch) return json({ error: "請先登入管理員帳號。" }, 401);

    const callerClient = createClient(url, anonKey, {
      global: { headers: { Authorization: authorization } },
    });
    const { data: { user: caller }, error: callerError } =
      await callerClient.auth.getUser(tokenMatch[1]);
    if (callerError || !caller) return json({ error: "管理員登入狀態無效，請重新登入。" }, 401);

    const admin = createClient(url, serviceKey);
    const { data: callerProfile, error: callerProfileError } = await admin
      .from("profiles")
      .select("role")
      .eq("id", caller.id)
      .maybeSingle();
    if (callerProfileError) {
      console.error("delete-visitor: caller role lookup failed", callerProfileError);
      return json({ error: "目前無法確認管理員權限，未執行刪除。" }, 500);
    }
    if (callerProfile?.role !== "admin") {
      return json({ error: "只有管理員可以刪除訪客帳號。" }, 403);
    }
    if (caller.id === userId) return json({ error: "不可刪除目前登入的管理員帳號。" }, 400);

    const { data: targetProfile, error: targetProfileError } = await admin
      .from("profiles")
      .select("role")
      .eq("id", userId)
      .maybeSingle();
    if (targetProfileError) {
      console.error("delete-visitor: target role lookup failed", targetProfileError);
      return json({ error: "目前無法確認目標帳號身分，未執行刪除。" }, 500);
    }
    if (targetProfile?.role !== "visitor") {
      return json({ error: "目標帳號不是訪客帳號，未執行刪除。" }, 403);
    }

    const { data: visitor, error: visitorError } = await admin
      .from("visitor_accounts")
      .select("id")
      .eq("id", userId)
      .maybeSingle();
    if (visitorError) {
      console.error("delete-visitor: visitor lookup failed", visitorError);
      return json({ error: "目前無法確認訪客資料，未執行刪除。" }, 500);
    }
    if (!visitor) return json({ error: "找不到訪客帳號，未執行刪除。" }, 404);

    // Preserve records that reference this user without ON DELETE CASCADE.
    const { count: releaseCount, error: releaseError } = await admin
      .from("app_releases")
      .select("id", { count: "exact", head: true })
      .eq("created_by", userId);
    if (releaseError) {
      console.error("delete-visitor: release dependency check failed", releaseError);
      return json({ error: "目前無法確認帳號關聯資料，未執行刪除。" }, 500);
    }
    if ((releaseCount || 0) > 0) {
      return json({
        error: "此帳號仍關聯到版本發布紀錄。為保留紀錄完整性，系統未執行刪除。",
      }, 409);
    }

    const { error: deleteError } = await admin.auth.admin.deleteUser(userId);
    if (deleteError) {
      console.error("delete-visitor: Auth deletion failed", deleteError);
      return json({
        error: "刪除未完成。帳號可能仍有儲存檔案或其他受資料庫限制的關聯資料；請由授權管理員檢查後再處理。",
      }, 409);
    }

    return json({ ok: true, deleted: true });
  } catch (error) {
    console.error("delete-visitor error:", error);
    return json({ error: "刪除服務發生錯誤，未能確認刪除結果。" }, 500);
  }
});
