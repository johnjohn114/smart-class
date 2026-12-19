# PR #54 安全部署閘門與權限修補紀錄

更新：2026-12-19（唯讀正式環境盤點；候選 SQL 僅供 CI 測試；內部獎勵輔助函式權限修補）

## 目前基準

- Repository main：`4bbe0a840ea09fd59f6d75d096273bcc6808f862`。
- 正式 Supabase project ref：`fsoowongtavlsrwvzbze`。
- 正式 migration ledger：
  - `20261201193143 fix_profile_growth_protection`
  - `20261202003649 growth_reward_admin_null_guard`
  - `20261215225411 visitor_account_self_read_policy`
  - `20261219222100 activity_leaderboard_privacy_hardening`
- 正式環境已存在 `private` schema 與三欄公開排行榜；公開欄位為 `nickname`、`attended_count`、`activity_points`。
- 本次唯讀查詢未發現 `private.maintenance_*` 維護資料表。
- 訪客啟用狀態與 SECURITY DEFINER RPC 防護 migration 尚未出現在正式 migration ledger；不得宣稱已部署。
- PR #54 原本的排行榜舊 migration（`20261202124500`）及舊訪客自我讀取 migration（`202612150001`）不可重新加入；它們已被較新的正式版本/主線設計取代。

## 本分支的權限修補

候選檔：`supabase/candidate_sql/20261219_security_definer_rpc_acl.sql`

- 使用明確的函式簽章 allowlist，不再以 `admin_%` 名稱模式批次撤權。
- 對管理員 API RPC 保留 `authenticated` 與 `service_role` 執行權，並要求函式本體自行驗證管理員。
- `admin_apply_competition_rewards(uuid)` 是 `admin_settle_competition(uuid)` 呼叫的內部輔助函式，不列入 API 管理 RPC allowlist；撤銷 `PUBLIC`、`anon`、`authenticated`、`service_role` 的直接執行權，依賴同一擁有者的 SECURITY DEFINER 呼叫鏈。
- CI 增加內部輔助函式不可直接執行、管理員可經由結算 RPC 呼叫、一般會員無法通過管理員檢查的回歸測試。
- 對會員 RPC 撤銷 `PUBLIC`/anon 執行權，保留 `authenticated`/service_role。
- 對 trigger-only functions 撤銷 API 角色的直接 EXECUTE；資料表 trigger 仍可正常呼叫 trigger function。
- 缺少預期函式簽章時立即失敗，避免 schema drift 時靜默略過。
- CI 使用 disposable PostgreSQL 17 測試；包含未列入 allowlist 的 `admin_unreviewed_fixture()`，確保未審查的新函式不會被名稱模式自動修改。

**重要：** 此檔位於 candidate_sql，不是 production migration，不會被 Supabase migration runner 自動套用。正式 migration 版本必須在後續取得明確部署授權、使用正確版本序號產生並完成相容性審查後另行建立。不得把早於正式最新版本 `20261219222100` 的舊 migration 直接套用。

## 正式環境仍維持 NO-GO

1. 尚未取得有效的 production schema-only dump；先前 Docker/Podman 缺失造成的 0-byte dump 不可使用。
2. Supabase Cloud Dashboard 的 API Exposed schemas 尚待人工確認 `private` 未暴露。
3. Auth leaked-password protection 設定尚待 Dashboard 確認。
4. Production schema/migration reconciliation 尚未完成。
5. 維護系統六張 private tables、RPC 與 Edge Functions 尚未部署。
6. 不得執行 `supabase db push`、偽造 migration ledger 或將 clean-database baseline 套用到 production。

## 本次執行界線

- 只建立修補分支、候選 SQL、disposable CI 測試與狀態文件。
- 不修改 main，不合併 PR #54，不部署 Edge Functions。
- 不執行任何 production SQL，不修改正式資料或 migration ledger。
- 不建立付費 Supabase 資源。
