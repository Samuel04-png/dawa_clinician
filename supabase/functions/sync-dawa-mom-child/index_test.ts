import { assertEquals, assertThrows } from "jsr:@std/assert@1";
import { buildRpcParams, handleRequest } from "./index.ts";

const eventId = "44444444-4444-4444-8444-444444444441";
const childId = "33333333-3333-4333-8333-333333333331";
const motherId = "22222222-2222-4222-8222-222222222221";

function upsert(): Record<string, unknown> {
  return {
    event_id: eventId,
    event_type: "child.upsert",
    type: "UPDATE",
    table: "children",
    record: {
      source: "dawa_mom",
      source_child_id: childId,
      source_mother_id: motherId,
      name: "Synthetic Baby",
      sex: "female",
      date_of_birth: "2026-11-01",
      birth_weight_kg: 3.1,
      source_updated_at: "2026-11-01T08:00:00.000Z",
      unexpected: "dropped",
    },
  };
}

Deno.test("maps a Dawa Mom child onto the receiver contract", () => {
  const params = buildRpcParams(upsert());
  assertEquals(params.p_event_type, "child.upsert");
  const record = params.p_record as Record<string, unknown>;
  assertEquals(record.source_child_id, childId);
  assertEquals(record.sex, "female");
  assertEquals(record.unexpected, undefined);
});

Deno.test("an archive needs only the child identity", () => {
  const params = buildRpcParams({
    event_id: eventId,
    event_type: "child.archived",
    record: { source_child_id: childId, source_deleted_at: "2026-11-02T00:00:00Z" },
  });
  assertEquals(params.p_event_type, "child.archived");
});

Deno.test("rejects implausible birth weight and malformed ids", () => {
  const bad = upsert();
  (bad.record as Record<string, unknown>).birth_weight_kg = 12;
  assertThrows(() => buildRpcParams(bad));
  const badId = upsert();
  badId.event_id = "not-a-uuid";
  assertThrows(() => buildRpcParams(badId));
});

Deno.test("rejects requests without the shared secret", async () => {
  Deno.env.set("DAWA_CLINICIAN_SYNC_SECRET", "test-only-secret");
  const response = await handleRequest(
    new Request("http://localhost/sync-dawa-mom-child", {
      method: "POST",
      headers: { "x-dawa-sync-secret": "wrong" },
      body: JSON.stringify(upsert()),
    }),
  );
  assertEquals(response.status, 401);
});
