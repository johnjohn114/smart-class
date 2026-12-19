import {
  parseActionRequest,
  parseCreateRequest,
  parseUpdateRequest,
} from "./maintenance.ts";

const UUID = "123e4567-e89b-42d3-a456-426614174000";
const EVENT_ID = "223e4567-e89b-42d3-a456-426614174000";
const START = "2027-01-01T00:00:00+08:00";
const END = "2027-01-02T00:00:00+08:00";

function request(body: Record<string, unknown>): Request {
  return new Request("https://example.test/maintenance", {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify(body),
  });
}

function createPayload(overrides: Record<string, unknown> = {}) {
  return {
    title: "維護公告",
    message: "維護訊息",
    internal_note: null,
    is_global: true,
    scope_codes: [],
    starts_at: START,
    ends_at: END,
    status: "draft",
    reason: "例行維護",
    idempotency_key: UUID,
    ...overrides,
  };
}

function assertRejects(promise: Promise<unknown>, label: string): Promise<void> {
  return promise.then(
    () => { throw new Error(`預期拒絕：${label}`); },
    (error) => {
      if (!(error instanceof Error) || !/格式不正確/.test(error.message)) {
        throw error;
      }
    },
  );
}

Deno.test("create accepts title/message/internal_note/reason at exact limits", async () => {
  await parseCreateRequest(request(createPayload({
    title: "甲".repeat(200),
    message: "乙".repeat(4000),
    internal_note: "丙".repeat(5000),
    reason: "丁".repeat(200),
  })));
});

Deno.test("create rejects each field one Unicode code point over its limit", async () => {
  await assertRejects(
    parseCreateRequest(request(createPayload({ title: "甲".repeat(201) }))),
    "title 201",
  );
  await assertRejects(
    parseCreateRequest(request(createPayload({ message: "乙".repeat(4001) }))),
    "message 4001",
  );
  await assertRejects(
    parseCreateRequest(request(createPayload({ internal_note: "丙".repeat(5001) }))),
    "internal_note 5001",
  );
  await assertRejects(
    parseCreateRequest(request(createPayload({ reason: "丁".repeat(201) }))),
    "reason 201",
  );
});

Deno.test("emoji count as one Unicode code point, matching PostgreSQL char_length", async () => {
  await parseCreateRequest(request(createPayload({
    title: "😀".repeat(200),
    message: "😀".repeat(4000),
    internal_note: "😀".repeat(5000),
    reason: "😀".repeat(200),
  })));
  await assertRejects(
    parseCreateRequest(request(createPayload({ title: "😀".repeat(201) }))),
    "emoji title 201",
  );
});

Deno.test("update applies all field limits", async () => {
  const valid = {
    event_id: EVENT_ID,
    expected_version: 1,
    idempotency_key: UUID,
    reason: "丁".repeat(200),
    title: "甲".repeat(200),
    message: "乙".repeat(4000),
    internal_note: "丙".repeat(5000),
  };
  await parseUpdateRequest(request(valid));
  await assertRejects(
    parseUpdateRequest(request({ ...valid, title: "甲".repeat(201) })),
    "update title 201",
  );
  await assertRejects(
    parseUpdateRequest(request({ ...valid, message: "乙".repeat(4001) })),
    "update message 4001",
  );
  await assertRejects(
    parseUpdateRequest(request({ ...valid, reason: "丁".repeat(201) })),
    "update reason 201",
  );
  await assertRejects(
    parseUpdateRequest(request({ ...valid, internal_note: "丙".repeat(5001) })),
    "update internal_note 5001",
  );
});

Deno.test("action reason accepts 200 and rejects 201 code points", async () => {
  const valid = {
    event_id: EVENT_ID,
    expected_version: 1,
    action: "cancel",
    reason: "丁".repeat(200),
    idempotency_key: UUID,
  };
  await parseActionRequest(request(valid));
  await assertRejects(
    parseActionRequest(request({ ...valid, reason: "丁".repeat(201) })),
    "action reason 201",
  );
});
