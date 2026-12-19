# PR #54 修補分流與正式環境基線對帳（2026-12-19）

## 目的與範圍

本文件記錄 PR #54（`26.11.7 維護系統安全部署閘門與基線對帳）與目前 `main`、正式 Supabase 狀態之間的差異，避免把已過時或已被取代的 migration 再次帶入部署流程。

本分支是審查／整理用修補分支，不代表核准合併或正式部署。

## 已確認的目前基線

### GitHub

- 本分支以目前 `main` 為起點。
- PR #70 已合併至 `main`；其明確 SECURITY DEFINER RPC allowlist、內部 helper 權限邊界及 PostgreSQL 17 回歸測試已在主線。
- PR #70 的 CI 已通過；這只代表 repository 測試通過，不等於 production migration 已執行。

### 正式 Supabase（唯讀盤點，2026-12-19）

正式 migration ledger 已確認為以下四筆：

1. `20261201193143 fix_profile_growth_protection`
2. `20261202003649 growth_reward_admin_null_guard`
3. `20261215225411 visitor_account_self_read_policy`
4. `20261219222100 activity_leaderboard_privacy_hardening`

正式環境已存在 `private` schema 及公開活動排行榜 view。排行榜隱私修補已由 migration `20261219222100` 套用；不得再將 PR #54 中舊版排行榜 migration 當成待執行 migration。

維護系統六張 private tables、其管理 RPC 與 Edge Functions 在最近一次盤點時仍未部署。不得因為 `private` schema 已存在，就推論維護系統資料表或 RPC 已存在。

## PR #54 的舊 migration 分流

以下 PR #54 內的 migration 不應原樣合併進目前主線：

| PR #54 檔案 | 處理原則 |
|---|---|
| `20261202113400_harden_anon_security_definer_rpc_acl.sql` | 不沿用舊的名稱前綴批次 ACL 作法；目前主線已有 PR #70 的明確簽章 allowlist candidate SQL 與隔離測試。 |
| `20261202124500_harden_activity_stats_and_public_leaderboard.sql` | 排除；會嘗試建立正式環境已存在的排行榜 view，且使用舊的 view security 設計。 |
| `202612120001_visitor_account_disable_enable.sql` | 不因 PR #54 合併而自動部署；需獨立核對 migration 內容、目前 visitor schema、前端相容性及正式 ledger。 |
| `202612130001_visitor_secdef_rpc_active_guard.sql` | 不因 PR #54 合併而自動部署；需獨立審查實際函式定義、權限與呼叫端。 |
| `202612150001_visitor_account_self_read_policy.sql` | 排除舊版本；正式環境已記錄較新的 `20261215225411` 版本。 |

以上排除是為了避免舊 migration 重複或錯序執行，不代表所有 visitor 功能都不需要後續處理。

## PR #70 已接手的安全項目

PR #54 舊版泛用 ACL migration 不應再作為正式候選。主線目前的 `supabase/candidate_sql/20261219_security_definer_rpc_acl.sql` 是候選 SQL，採明確函式簽章 allowlist，並有 disposable PostgreSQL 測試。

該檔案仍位於 `candidate_sql`，不是正式 migration；本分支不會將它改名或套用到 production。

## 維護系統的後續界線

1. 維護系統仍採六張 private tables 的設計；不能混用早期四表草案。
2. `private` schema 已存在，不等於六張維護資料表、RPC 或 Edge Functions 已部署。
3. 維護系統 migration 必須在基線對帳、資料表／RPC 權限、API schema exposure、CORS／環境變數及 runtime smoke tests 完成後，另行產生與審查。
4. 不得對正式環境執行 `supabase db push`、偽造 migration ledger，或將 clean-database baseline 套用到既有 production。
5. PR #54 的 visitor 功能、前端變更及測試應分項檢查；不能因為 CI 綠燈就視為整個 PR 可安全合併。

## 本分支執行界線

- 僅新增本對帳文件。
- 不修改 `main`，不合併或關閉 PR #54。
- 不建立或修改 production migration，不執行任何 production SQL。
- 不部署 Edge Functions，不更動正式資料或 migration ledger。
- 不建立付費 Supabase 資源。

## 下一步審查清單

- [ ] 將 PR #54 的 visitor activation 功能獨立成一個範圍明確的候選變更。
- [ ] 對照正式 visitor schema 與實際函式定義，逐一檢查 migration 可重跑性及既有資料影響。
- [ ] 補足 visitor 啟用／停用的整合測試與前端相容性測試。
- [ ] 維護系統相關內容只保留六表架構與最新 API spec 一致的版本。
- [ ] 所有 production migration 另行審查並取得明確部署授權。

**結論：PR #54 不應原樣合併。** 本文件只完成基線與 migration 分流紀錄；visitor 功能及維護系統仍須分別完成審查。
