import { createClient } from "npm:@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SUPABASE_ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY")!;
const SUPABASE_SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const ADMIN_EMAIL = Deno.env.get("ADMIN_EMAIL")!;

const adminClient = createClient(
  SUPABASE_URL,
  SUPABASE_SERVICE_ROLE_KEY
);

function response(data: unknown, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: {
      ...corsHeaders,
      "Content-Type": "application/json",
    },
  });
}

async function checkAdmin(req: Request) {
  const auth = req.headers.get("Authorization");

  if (!auth || !auth.startsWith("Bearer ")) {
    return null;
  }

  const token = auth.substring(7);

  const userClient = createClient(
    SUPABASE_URL,
    SUPABASE_ANON_KEY,
    {
      global: {
        headers: {
          Authorization: `Bearer ${token}`,
        },
      },
    }
  );

  const {
    data: { user },
    error,
  } = await userClient.auth.getUser();

  if (error || !user) {
    return null;
  }

  if (!ADMIN_EMAIL || user.email?.toLowerCase() !== ADMIN_EMAIL.toLowerCase()) {
    return null;
  }

  return user;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  if (req.method !== "POST") {
    return response({ error: "只接受 POST" }, 405);
  }

  try {
    const admin = await checkAdmin(req);

    if (!admin) {
      return response(
        { error: "沒有管理員權限" },
        403
      );
    }

    const body = await req.json();

    const action = body.action;

    // =========================
    // 取得所有訪客
    // =========================
    if (action === "list") {
      const { data, error } = await adminClient
        .from("visitor_profiles")
        .select("id, username, active, created_at")
        .order("created_at", { ascending: false });

      if (error) {
        return response(
          { error: error.message },
          500
        );
      }

      return response({ visitors: data || [] });
    }

    // =========================
    // 建立訪客
    // =========================
    if (action === "create") {
      const username = String(body.username || "").trim();
      const password = String(body.password || "");

      if (!username || !password) {
        return response(
          { error: "請輸入帳號與密碼" },
          400
        );
      }

      if (!/^[A-Za-z0-9_.-]{3,30}$/.test(username)) {
        return response(
          {
            error:
              "帳號只能使用英文、數字、底線、句點或連字號，長度 3～30 字元",
          },
          400
        );
      }

      if (password.length < 8) {
        return response(
          { error: "密碼至少需要 8 個字元" },
          400
        );
      }

      // 檢查帳號是否已存在
      const { data: existing } = await adminClient
        .from("visitor_profiles")
        .select("id")
        .eq("username", username)
        .maybeSingle();

      if (existing) {
        return response(
          { error: "這個訪客帳號已經存在" },
          409
        );
      }

      // 使用假的內部 Email 作為 Supabase Auth 帳號
      const email =
        `${username.toLowerCase()}@visitor.internal`;

      const {
        data: created,
        error: createError,
      } = await adminClient.auth.admin.createUser({
        email,
        password,
        email_confirm: true,
      });

      if (createError || !created.user) {
        return response(
          {
            error:
              createError?.message || "建立訪客帳號失敗",
          },
          500
        );
      }

      const userId = created.user.id;

      const { error: profileError } = await adminClient
        .from("visitor_profiles")
        .insert({
          id: userId,
          username,
          active: true,
        });

      if (profileError) {
        await adminClient.auth.admin.deleteUser(userId);

        return response(
          {
            error:
              "訪客資料建立失敗：" +
              profileError.message,
          },
          500
        );
      }

      return response({
        success: true,
        visitor: {
          id: userId,
          username,
        },
      });
    }

    // =========================
    // 刪除訪客
    // =========================
    if (action === "delete") {
      const id = String(body.id || "").trim();

      if (!id) {
        return response(
          { error: "缺少訪客 ID" },
          400
        );
      }

      const { error: deleteError } =
        await adminClient.auth.admin.deleteUser(id);

      if (deleteError) {
        return response(
          {
            error:
              "刪除訪客帳號失敗：" +
              deleteError.message,
          },
          500
        );
      }

      // visitor_profiles 有 on delete cascade，
      // 所以這裡通常會自動刪除資料。
      await adminClient
        .from("visitor_profiles")
        .delete()
        .eq("id", id);

      return response({
        success: true,
      });
    }

    return response(
      { error: "未知的 action" },
      400
    );
  } catch (error) {
    console.error(error);

    return response(
      {
        error:
          error instanceof Error
            ? error.message
            : "伺服器發生錯誤",
      },
      500
    );
  }
});