# 26.11.7 維護系統：正式部署阻擋清單與資料庫基線對帳

更新：2026-12-16（唯讀盤點）

## 目的與範圍

本文件記錄 repository/CI 層級的安全防護、正式 Supabase 的唯讀盤點，以及尚未解除的部署阻擋。本文件不是正式資料庫 migration，不得以它取代 production schema-only dump。

本次文件更新只整理已取得的證據；不修改程式功能、不合併 PR、不執行 production SQL、不更改 Supabase Cloud 設定，也不建立付費資源。

## 已確認的正式環境事實（2026-12-16）

Supabase project ref：`fsoowongtavlsrwvzbze`

- PostgreSQL：17.11；專案健康狀態正常。
- migration ledger 有三筆：
  - `20261201193143 / fix_profile_growth_protection`
  - `20261202003649 / growth_reward_admin_null_guard`
  - `20261215225411 / visitor_account_self_read_policy`
- Production public schema 有 44 張 tables；44/44 已啟用 RLS。
- Public schema 有 99 policies、38 functions，其中 36 個為 SECURITY DEFINER。
- `private` schema 尚不存在。
- `public.activity_public_leaderboard` 尚不存在。
- `public.activity_member_stats` 的 reloptions 為 NULL，尚未設定 `security_invoker=true`。
- 最近套用的 visitor self-read policy 已在 production 查到；使用者已完成訪客登入測試並回報正常。

以上是 PostgreSQL catalog 的唯讀盤點，不是完整 schema parity 證明，也不能替代 schema-only dump。

## Migration 與基線原則

1. 不得直接對 production 執行 `supabase db push`。
2. 不得手動插入或偽造 `supabase_migrations.schema_migrations` 紀錄。
3. 不得只因 ledger 缺少檔案，就把既有 production schema 當成空資料庫。
4. 不得把 clean-database baseline migration 直接套用到已存在資料的 production。
5. 不得建立付費 Supabase branch；使用本地/CI disposable PostgreSQL 17 測試。
6. Windows 本機曾執行 `supabase db dump --remote`，但因缺少 Docker/Podman 失敗，輸出檔為 0 bytes。此檔不是有效 dump，不可作為對帳依據。

Repository 已有一份 PostgreSQL 17 clean-database baseline/replay 測試（PR #60 的候選內容）；其用途是測試乾淨資料庫的重建順序，不代表已完成 production schema 匯出，也不可將 baseline replay 到 production。

Production 完整對帳仍需：
1. 取得有效的 production schema-only dump（不含資料與 secrets）。
2. 匯出並核對正式 migration ledger。
3. 對照 production objects、repository migrations 與 baseline；釐清名稱/版本不同及既存物件。
4. 在 disposable PostgreSQL 17 測試從空平台基礎開始的 migration replay，以及還原 production schema-only dump 後的相容性。
5. 只有在差異、資料保留與回復方式均清楚後，才提出獨立 production migration 計畫。

## Private schema 與 Data API 邊界

PR #54 的 maintenance design 使用六張 private tables：

1. `private.maintenance_scopes`
2. `private.maintenance_events`
3. `private.maintenance_event_private_notes`
4. `private.maintenance_event_scopes`
5. `private.maintenance_audit_logs`
6. `private.maintenance_idempotency`

此六表設計與早期四表草案不同；早期文件中的 `maintenance_state` 等四表不是目前 PR #54 migration 的部署規格。不得把舊四表 SQL 當成目前 migration 執行。

PR #54 的 repository config/CI 對 API exposed schemas 有限制，但 Cloud Dashboard 是獨立設定。部署前仍須由專案管理員在 Supabase Dashboard 確認 Exposed schemas 不包含 `private`；目前尚未取得本次 Dashboard 即時確認，因此維持阻擋。

## Security Advisor（2026-12-16 唯讀結果）

最新 Advisor 顯示：
- 1 項 `activity_member_stats` SECURITY DEFINER view finding。
- 26 項 anon 可執行 SECURITY DEFINER function warnings。
- 29 項 authenticated 可執行 SECURITY DEFINER function warnings。
- `member_no_counter`、`visitor_profiles` 兩項 RLS-enabled tables without policies findings。
- Auth leaked-password protection warning。

警示需要結合函式本體、角色驗證與實際資料路徑判斷；不能單憑 Advisor 數量認定可利用，也不能為了清零而批次撤銷權限。

PR #54 候選 ACL migration 的目標是限制管理 RPC、會員 RPC 與 trigger-only functions 的直接 EXECUTE 權限。尚未部署 production，因此不能宣稱上述 anon warnings 已修復。Authenticated warnings 也不代表應一律撤權；管理功能仍需 authenticated 角色呼叫並在函式內驗證管理員。

## 活動統計與公開排行榜設計待整合

Production 目前仍是舊狀態：`activity_member_stats` 尚未設 `security_invoker=true`，公開排行榜 view 不存在。

PR #54 的候選 migration 將公開排行榜設計為三欄（`nickname`、`attended_count`、`activity_points`）的 owner-privileged view，並以最小欄位輸出及 `security_barrier` 限縮資料。

另有 PR #60 候選 migration 採用 private helper function + `security_invoker=true` public view 的不同架構。兩者是競爭中的設計，尚未完成最後整合與 production 部署決策；不得把兩套 migration 都套用，也不得在未驗證 view 呼叫 private helper 的 schema/function 權限前宣稱其中一套已定案。

## PR #54 repository/CI 狀態（2026-12-16）

- PR #54 仍為 open、未合併；分支已同步最新 main（當時檢查為 0 behind、37 ahead），GitHub 回報 mergeable。
- 最新已核對的 PR head：`a832db74bbd981f9aa78d5abaafbcdf2f8a324f6`。
- `Maintenance Edge Function Checks`：4/4 jobs success。
- `Notification Page Checks`：2/2 jobs success。
- 以上只代表該 head 的 CI 通過，不代表 production migration 已部署或 production 安全問題已解決。

## 尚未解除的正式環境部署阻擋

1. **有效 schema-only dump 尚未取得。** Docker/Podman 缺失造成 CLI dump 為 0 bytes；catalog inventory 不能取代完整 dump。
2. **Cloud API Exposed schemas 尚待人工確認。** 必須確認 `private` 不在 exposed schemas。
3. **Auth leaked-password protection 尚待 Cloud Auth 設定確認/啟用。**
4. **Production migration reconciliation 尚未完成。** 目前只有 catalog inventory，不能宣稱完整 schema parity。
5. **排行榜架構仍需整合。** PR #54 owner-privileged view 與 PR #60 private-helper/security-invoker view 不可重複部署。
6. **Idempotency retention/cleanup policy 尚未定義。** 在保留期限與清理規則決定前，不安排清理排程。
7. **Production Advisor findings 尚未由候選 migration 修復。** PR #54 未合併、未部署，仍維持 NO-GO。

## 明確未做的事

- 沒有對 production 執行 SQL。
- 沒有修改 production migration ledger 或正式資料。
- 沒有部署 maintenance tables、RPC 或 Edge Functions。
- 沒有更改 Supabase Cloud Dashboard 的 API/Auth 設定。
- 沒有執行 `db push` 或將 clean-database baseline 套用至 production。
- 沒有建立付費資源。
- 沒有合併 PR #54。

**目前結論：** repository/CI 層級檢查通過；production migration/deployment 仍為 NO-GO，直到上述阻擋逐項解除並完成獨立部署審查。
