import { assertEquals } from "jsr:@std/assert@1";
import { buildRpcParams, handleRequest } from "./index.ts";

const event = {
  event_id: "10000000-0000-4000-8000-000000000001",
  event_type: "confidential_followup.self_report",
  source_mother_id: "22222222-3333-4444-8555-666666666666",
  self_status: "positive",
};
const post = (body: unknown, secret = "s") =>
  new Request("http://x/", { method: "POST", headers: { "x-dawa-sync-secret": secret }, body: JSON.stringify(body) });

Deno.test("accepts positive, negative and removal only", () => {
  assertEquals(buildRpcParams(event)?.p_self_status, "positive");
  assertEquals(buildRpcParams({ ...event, self_status: null })?.p_self_status, null);
  assertEquals(buildRpcParams({ ...event, self_status: "maybe" }), null);
  assertEquals(buildRpcParams({ ...event, event_type: "care_item.upsert" }), null);
});

Deno.test("secret required; unmapped mother retryable", async () => {
  Deno.env.set("DAWA_CLINICIAN_SYNC_SECRET", "s");
  assertEquals((await handleRequest(post(event, "x"))).status, 401);
  const notYet = await handleRequest(post(event), () => Promise.resolve({ data: null, error: { code: "P0002" } }));
  assertEquals(notYet.status, 409);
  const ok = await handleRequest(post(event), () => Promise.resolve({ data: { ok: true, applied: true }, error: null }));
  assertEquals((await ok.json()).applied, true);
});
