import { assertEquals, assertThrows } from "jsr:@std/assert@1";
import { buildRpcParams, handleRequest } from "./index.ts";

const event = {
  event_id: "10000000-0000-4000-8000-000000000001",
  event_type: "care_item.upsert",
  record: {
    source_care_item_id: "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee",
    source_mother_id: "22222222-3333-4444-8555-666666666666",
    care_type: "anc_visit",
    title: "Second ANC visit",
    status: "scheduled",
    priority: "standard",
    due_at: "2027-01-05T07:30:00Z",
    source_updated_at: "2026-12-12T10:00:00Z",
    source_record: { private: "not forwarded" },
  },
};

function request(body: unknown, secret = "s3cret") {
  return new Request("http://x/", {
    method: "POST",
    headers: { "x-dawa-sync-secret": secret },
    body: JSON.stringify(body),
  });
}

Deno.test("keeps only the mirrored fields", () => {
  const params = buildRpcParams(event);
  assertEquals(params.p_event_type, "care_item.upsert");
  const payload = params.p_payload as Record<string, unknown>;
  assertEquals(payload.title, "Second ANC visit");
  assertEquals("source_record" in payload, false);
});

Deno.test("rejects unknown status and bad ids", () => {
  assertThrows(() => buildRpcParams({ ...event, record: { ...event.record, status: "maybe" } }));
  assertThrows(() => buildRpcParams({ ...event, event_id: "nope" }));
});

Deno.test("archive needs no status or title", () => {
  const params = buildRpcParams({
    event_id: event.event_id,
    type: "DELETE",
    record: {
      source_care_item_id: event.record.source_care_item_id,
      source_mother_id: event.record.source_mother_id,
    },
  });
  assertEquals(params.p_event_type, "care_item.archived");
});

Deno.test("wrong secret is refused; unknown mother is retryable", async () => {
  Deno.env.set("DAWA_CLINICIAN_SYNC_SECRET", "s3cret");
  const refused = await handleRequest(request(event, "wrong"));
  assertEquals(refused.status, 401);

  const notYet = await handleRequest(request(event), () =>
    Promise.resolve({ data: null, error: { code: "P0002", message: "Mapped patient was not found" } }));
  assertEquals(notYet.status, 409);
  assertEquals((await notYet.json()).retryable, true);

  const ok = await handleRequest(request(event), () =>
    Promise.resolve({ data: { ok: true, care_item_id: "x" }, error: null }));
  assertEquals((await ok.json()).care_item_id, "x");
});
