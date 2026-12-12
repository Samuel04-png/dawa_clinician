// Receives the mother's opt-in self-report from DawaMom
// ('confidential_followup.self_report'): her DawaMom mother id and
// positive / negative / null (removed). Nothing else is accepted.
// Ignored while the hiv_followup flag is off. Deploy with --no-verify-jwt.
import { serve } from "https://deno.land/std@0.224.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.45.4";

type JsonRecord = Record<string, unknown>;
type Rpc = (params: JsonRecord) => Promise<{ data: unknown; error: { code?: string } | null }>;

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

export function buildRpcParams(body: unknown): JsonRecord | null {
  if (!isRecord(body) || body.event_type !== "confidential_followup.self_report") return null;
  const eventId = String(body.event_id ?? "");
  const motherId = String(body.source_mother_id ?? "");
  const status = body.self_status ?? null;
  if (!uuid.test(eventId) || !uuid.test(motherId)) return null;
  if (status !== null && status !== "positive" && status !== "negative") return null;
  return {
    p_event_id: eventId.toLowerCase(),
    p_source_mother_id: motherId.toLowerCase(),
    p_self_status: status,
  };
}

export async function handleRequest(req: Request, rpc?: Rpc): Promise<Response> {
  if (req.method !== "POST") return json({ error: "Method not allowed." }, 405);
  const expected = Deno.env.get("DAWA_CLINICIAN_SYNC_SECRET") ??
    Deno.env.get("DAWA_SYNC_SECRET") ?? "";
  if (!expected) return json({ error: "Sync secret is not configured." }, 500);
  if (!timingSafeEqual(req.headers.get("x-dawa-sync-secret") ?? "", expected)) {
    return json({ error: "Unauthorized." }, 401);
  }
  let body: unknown;
  try {
    body = await req.json();
  } catch {
    return json({ code: "INVALID_FOLLOWUP_EVENT", retryable: false }, 400);
  }
  const params = buildRpcParams(body);
  if (!params) return json({ code: "INVALID_FOLLOWUP_EVENT", retryable: false }, 400);

  const call = rpc ?? defaultRpc();
  if (!call) return json({ error: "Service credentials missing." }, 500);
  const { data, error } = await call(params);
  if (error?.code === "P0002") return json({ code: "PATIENT_NOT_SYNCED", retryable: true }, 409);
  if (error?.code === "22023") return json({ code: "INVALID_FOLLOWUP_EVENT", retryable: false }, 400);
  if (error) {
    console.error("[sync-dawa-mom-followup] apply failed");
    return json({ code: "FOLLOWUP_APPLY_FAILED", retryable: true }, 500);
  }
  return json(isRecord(data) ? data : { ok: true });
}

function defaultRpc(): Rpc | null {
  const url = Deno.env.get("SUPABASE_URL");
  const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !key) return null;
  const supabase = createClient(url, key, {
    auth: { autoRefreshToken: false, persistSession: false },
  });
  return async (params) => await supabase.rpc("apply_dawa_mom_self_report", params);
}

if (import.meta.main) serve((req) => handleRequest(req));

function isRecord(value: unknown): value is JsonRecord {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function timingSafeEqual(left: string, right: string): boolean {
  const a = new TextEncoder().encode(left);
  const b = new TextEncoder().encode(right);
  let diff = a.length ^ b.length;
  for (let i = 0; i < Math.max(a.length, b.length); i++) diff |= (a[i] ?? 0) ^ (b[i] ?? 0);
  return diff === 0;
}

function json(body: JsonRecord, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json" },
  });
}
