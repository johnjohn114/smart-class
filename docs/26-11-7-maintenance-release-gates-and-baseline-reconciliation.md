# 26.11.7 維護系統：正式部署阻擋清單與資料庫基線對帳

更新：2026-12-02

## 目的

本文件記錄可由 GitHub 修補的防護，以及必須在正式 Supabase 專案完成的人工/唯讀驗證。此文件不是正式資料庫 migration，也不得以它取代 schema dump。

## 已確認的正式環境事實（2026-12-02）

- Supabase 專案 ref：`fsoowongtavlsrwvzbze`
- migration ledger 目前回報兩筆：
  - `20261201193143 / fix_profile_growth_protection`
  - `20261202003649 / growth_reward_admin_null_guard`
- GitHub `main` 的 migration 目錄包含八個 SQL 檔案，其中至少一個已套用 migration 的版本/名稱與 repository 檔名不一致。
- `public.is_admin()` 存在。
- `private` schema 尚不存在。
- 五個 maintenance RPC 尚不存在。
- 六張 maintenance tables 尚不存在。
- 因此 maintenance migration 尚未安裝於 production。

## 重要部署原則

1. 不得直接執行 `supabase db push`。
2. 不得手動插入或偽造 `supabase_migrations.schema_migrations` 紀錄。
3. 不得只因 migration ledger 缺少檔案，就把既有 schema 當成空資料庫。
4. 不得在未取得 production schema-only dump 並與 GitHub migrations 對帳前，產生「baseline migration」或標記舊 migration 已套用。
5. 不得建立付費 Supabase branch；使用本地/CI disposable PostgreSQL 17 測試。

## private schema 的 API 邊界

維護 migration 使用 `SECURITY INVOKER` RPC，因而對 authenticated role 授予 private table 的必要權限。這代表 `private` 絕不能加入 PostgREST/Data API Exposed schemas。

Repository 的 `supabase/config.toml` 現在明確只列出 `public` 和 `graphql_public`。CI 會驗證 `private` 不在清單內，PostgREST 整合測試也必須只載入 `public`。

**Cloud 專案仍需在 Supabase Dashboard 的 API settings 確認 Exposed schemas 不包含 `private`。** 本地 `config.toml` 不會自動證明 Cloud Dashboard 設定已同步；未確認前不得部署 maintenance migration。

## Migration 基線對帳程序（必須先完成）

1. 從正式專案取得 schema-only dump（不包含資料、不包含 secrets）。
2. 匯出正式 migration ledger。
3. 對照每個 GitHub migration 的版本、名稱、物件建立/變更內容。
4. 對每個 ledger row 找到唯一對應的 SQL；版本或名稱不一致時，先查明其來源，不得猜測。
5. 找出 repository migrations 未涵蓋、但 production 已存在的 schema objects。
6. 由對帳結果建立可重建的 baseline/reconciliation 設計，先在全新 disposable PostgreSQL 17 測試，再在另一個 disposable database 還原 production schema-only dump 測試。
7. 兩套測試都成功、且無破壞既有資料的差異後，才可提出獨立的 production migration 計畫。

目前缺少正式 schema-only dump，因此步驟 1 尚未完成；後續 baseline 不能安全地由模型猜造。

## 公開活動排行榜的資料最小化

公開活動排行榜只提供三個欄位：暱稱、出席場次、活動積分。每位會員的遲到次數與未到次數不再對外公開；會員本人仍可在登入後透過受 RLS 保護的 `activity_member_stats` 查看自己的完整統計。

前端只呼叫 `activity_public_leaderboard`。不再回退讀取舊的 `activity_member_stats` 公開端點；若新 view 尚未部署、API schema cache 尚未更新或權限設定錯誤，頁面會顯示可重試的錯誤訊息，而不是靜默呈現空排行榜。

## Security Advisor 既存項目

下列項目不是 maintenance migration 本身已證實的漏洞，必須按物件逐一審核，不能一律撤銷權限：

- `public.activity_member_stats` SECURITY DEFINER view：先確認候選 hardening SQL、欄位可見性與現有頁面相容性，再於隔離資料庫測試。
- anon 可執行 SECURITY DEFINER functions：逐一檢查函式定義、呼叫來源與預期公開行為，再決定是否 revoke。
- authenticated 可執行 SECURITY DEFINER functions：逐一檢查管理員授權、RLS 與是否可操作任意 user id。
- Auth leaked-password protection：由專案管理員在 Supabase Auth 設定中確認並啟用；這是雲端設定，不是 SQL migration。

禁止為了讓 Advisor 警告數量歸零而批次撤銷所有函式權限，這可能破壞登入、報名、成長系統或管理功能。

## Maintenance SQL 的部署前驗證

CI 必須保留並執行：

- PostgreSQL 17 隔離測試。
- GoTrue 簽發 JWT + PostgREST 整合測試。
- 非管理員不能讀取管理事件/內部備註或呼叫管理 RPC。
- 公開 API 僅能取得當前啟用的公開維護狀態。
- 排程衝突、同時建立/修改/排程、版本衝突及 idempotency 重放測試。
- 稽核紀錄 UPDATE/DELETE/TRUNCATE 阻擋測試。
- PostgREST schema 清單不得包含 `private`。

## 明確未做的事

- 沒有對 production 執行 SQL。
- 沒有更改 production migration ledger。
- 沒有部署 Edge Functions。
- 沒有更改 Supabase Dashboard 的 API/Auth 設定。
- 沒有將既存 Security Advisor 警告宣稱為已修復。

本 PR 只增加 repository 的安全設定與 CI 防護；production 解鎖必須等 schema-only dump 對帳及 Cloud 設定確認。
