import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "https://johnjohn114.github.io",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json; charset=utf-8" },
  });
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { status: 200, headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  try {
    const url = Deno.env.get("SUPABASE_URL");
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
    const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!url || !anonKey || !serviceRoleKey) return json({ error: "Supabase 環境變數未設定完整。" }, 500);

    const authHeader = req.headers.get("Authorization");
    if (!authHeader?.startsWith("Bearer ")) return json({ error: "請先登入管理員帳號。" }, 401);
    const userClient = createClient(url, anonKey, { global: { headers: { Authorization: authHeader } } });
    const { data: { user: caller }, error: authError } = await userClient.auth.getUser();
    if (authError || !caller) return json({ error: "登入狀態無效，請重新登入。" }, 401);

    const admin = createClient(url, serviceRoleKey);
    const { data: profile, error: profileError } = await admin
      .from("profiles").select("role").eq("id", caller.id).maybeSingle();
    if (profileError) return json({ error: "無法確認管理員權限。" }, 500);
    if (profile?.role !== "admin") return json({ error: "沒有管理員權限。" }, 403);

    const body = await req.json();
    const userId = String(body?.user_id || "");
    const uuidPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
    if (!uuidPattern.test(userId)) return json({ error: "訪客帳號 ID 格式錯誤。" }, 400);
    if (userId === caller.id) return json({ error: "不能刪除目前登入的管理員帳號。" }, 403);

    const { data: visitor, error: visitorError } = await admin
      .from("visitor_accounts").select("id").eq("id", userId).maybeSingle();
    if (visitorError) return json({ error: "無法確認訪客帳號。" }, 500);
    if (!visitor) return json({ error: "找不到訪客帳號。" }, 404);

    const { data: targetProfile, error: targetProfileError } = await admin
      .from("profiles").select("role").eq("id", userId).maybeSingle();
    if (targetProfileError) return json({ error: "無法確認目標帳號身分。" }, 500);
    if (targetProfile?.role !== "visitor") return json({ error: "目標帳號不是訪客身分，為避免誤刪已拒絕操作。" }, 403);

    // Auth user deletion cascades to related rows according to the production foreign keys.
    const { error: deleteError } = await admin.auth.admin.deleteUser(userId);
    if (deleteError) return json({ error: "刪除訪客帳號失敗：" + deleteError.message }, 400);
    return json({ ok: true, message: "訪客帳號已刪除。" });
  } catch (error) {
    console.error("delete-visitor error:", error);
    return json({ error: error instanceof Error ? error.message : "處理請求時發生錯誤。" }, 400);
  }
});
