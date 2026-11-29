import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const app = readFileSync(new URL('../../../app.js', import.meta.url), 'utf8');
const migration = readFileSync(new URL('../../../supabase/migrations/202611290001_competition_registration_capacity_serialization.sql', import.meta.url), 'utf8');

test('ordinary registration edits preserve existing status', () => {
  assert.match(app, /const isReactivation=existing&&!\['active','pending','approved'\]\.includes\(existing\.status\)/);
  assert.match(app, /const\\s+registrationPayload\\s*=\\s*\\{\\s*member_no\\s*:\\s*profile\\.member_no\\s*,\\s*nickname\\s*,\\s*email\\s*,\\s*note\\s*,\\s*custom_fields\\s*\\}\\s*;/);
  assert.match(app, /if\(isReactivation\)\{registrationPayload\.status='active';registrationPayload\.cancelled_at=null;\}/);
  assert.match(app, /body:JSON\.stringify\(registrationPayload\)/);
});

test('waitlist capacity response is handled using the exact database message', () => {
  assert.ok(migration.includes('目前仍有名額，可以直接報名'));
  assert.ok(app.includes("detail.includes('目前仍有名額，可以直接報名')"));
  assert.ok(app.includes('目前尚有空缺名額，請直接報名；額滿時再加入候補。'));
});
