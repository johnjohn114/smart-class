import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const app = readFileSync(new URL('../../../app.js', import.meta.url), 'utf8');
const migration = readFileSync(new URL('../../../supabase/migrations/202611290001_competition_registration_capacity_serialization.sql', import.meta.url), 'utf8');

test('ordinary registration edits preserve existing status and reactivation uses the serialized RPC', () => {
  assert.ok(app.includes("const isReactivation=existing&&!['active','pending','approved'].includes(existing.status)"));
  const payload = app.match(/const registrationPayload\s*=\s*\{([^}]*)\}/);
  assert.ok(payload, 'registration edit payload should exist');
  assert.doesNotMatch(payload[1], /\bstatus\b|\bcancelled_at\b/, 'ordinary edit payload must preserve existing status');
  assert.match(app, /rpc\/reactivate_competition_registration/);
  assert.match(app, /p_competition_id:c\.id,p_nickname:nickname,p_note:note,p_custom_fields:custom_fields/);
  assert.match(migration, /請使用安全的重新報名流程/);
  assert.match(migration, /FOR UPDATE;[\s\S]*?UPDATE public\.competition_registrations/);
  assert.match(migration, /REVOKE ALL ON FUNCTION public\.reactivate_competition_registration\(uuid, text, text, jsonb\) FROM anon/);
});

test('waitlist capacity response is handled using the exact database message', () => {
  assert.ok(migration.includes('目前仍有名額，可以直接報名'));
  assert.ok(app.includes("detail.includes('目前仍有名額，可以直接報名')"));
  assert.ok(app.includes('目前尚有空缺名額，請直接報名；額滿時再加入候補。'));
});
