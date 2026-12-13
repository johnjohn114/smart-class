import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "https://johnjohn114.github.io",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json; charset=utf-8" },
  });
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  try {
    const url = Deno.env.get("SUPABASE_URL");
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
    if (!url || !anonKey || !serviceKey) {
      return json({ error: "Supabase Edge Function 環境變數未設定完整。" }, 500);
    }

    const authorization = req.headers.get("Authorization") || "";
    if (!authorization.startsWith("Bearer ")) return json({ error: "未登入" }, 401);

    const callerClient = createClient(url, anonKey, {
      global: { headers: { Authorization: authorization } },
    });
    const { data: { user: caller }, error: callerError } =
      await callerClient.auth.getUser();
    if (callerError || !caller) return json({ error: "登入狀態無效，請重新登入。" }, 401);

    const admin = createClient(url, serviceKey);
    const { data: callerProfile, error: callerProfileError } = await admin
      .from("profiles").select("role").eq("id", caller.id).maybeSingle();
    if (callerProfileError) return json({ error: "無法確認管理員權限。" }, 500);
    if (callerProfile?.role !== "admin") return json({ error: "只有管理員可以變更訪客狀態。" }, 403);

    const body = await req.json().catch(() => null);
    const userId = typeof body?.user_id === "string" ? body.user_id : "";
    const active = body?.active;
    if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(userId)) {
      return json({ error: "訪客帳號 ID 格式不正確。" }, 400);
    }
    if (typeof active !== "boolean") return json({ error: "active 必須是布林值。" }, 400);
    if (userId === caller.id) return json({ error: "不可透過此功能停用自己的管理員帳號。" }, 400);

    const { data: visitor, error: visitorError } = await admin
      .from("visitor_accounts").select("id,active,is_active")
      .eq("id", userId).maybeSingle();
    if (visitorError) return json({ error: "無法讀取訪客帳號。" }, 500);
    if (!visitor) return json({ error: "找不到訪客帳號。" }, 404);

    const { data: targetProfile, error: targetProfileError } = await admin
      .from("profiles").select("role").eq("id", userId).maybeSingle();
    if (targetProfileError) return json({ error: "無法確認訪客身分。" }, 500);
    if (targetProfile?.role !== "visitor") return json({ error: "目標帳號不是訪客帳號。" }, 403);

    if (visitor.active === active && visitor.is_active === active) {
      return json({ ok: true, active, unchanged: true });
    }

    // Do not change Supabase Auth ban state here. A visitor may have been
    // banned independently by an administrator/security process; reactivation
    // must never silently remove that separate restriction. The database
    // active flags are the source of truth for this feature: restrictive RLS
    // policies and guarded member RPCs block inactive accounts, while app.js
    // rejects inactive sessions after login and refresh.
    const { data: updated, error: updateError } = await admin
      .from("visitor_accounts")
      .update({ active, is_active: active })
      .eq("id", userId)
      .eq("active", visitor.active)
      .eq("is_active", visitor.is_active)
      .select("id")
      .maybeSingle();
    if (updateError) {
      return json({ error: "更新訪客狀態失敗：" + updateError.message }, 500);
    }
    if (!updated) {
      return json({ error: "訪客狀態已被其他操作更新，請重新整理後再試。" }, 409);
    }

    return json({ ok: true, active });
  } catch (error) {
    console.error("set-visitor-status error:", error);
    return json({ error: error instanceof Error ? error.message : String(error) }, 500);
  }
});
