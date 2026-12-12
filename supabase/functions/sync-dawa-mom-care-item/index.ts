// Receives DawaMom care-plan changes (care_item.upsert / care_item.archived)
// from DawaMom's process-dawa-platform-outbox and mirrors them into
// dawa_mom_care_plan_items. Same shared-secret contract as the other
// DawaMom receivers. Deploy with --no-verify-jwt (the secret is the auth).
import { serve } from "https://deno.land/std@0.224.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.45.4";
import { corsHeaders } from "../_shared/cors.ts";

type JsonRecord = Record<string, unknown>;
type RpcCall = (
  params: JsonRecord,
) => Promise<{ data: unknown; error: { code?: string; message?: string } | null }>;

class PayloadError extends Error {}

const uuidPattern =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const statuses = [
  "recommended", "due", "scheduled", "completed", "overdue", "cancelled", "dismissed",
];
const priorities = ["routine", "standard", "high", "urgent"];

export async function handleRequest(
  req: Request,
  rpc: RpcCall = defaultRpc,
): Promise<Response> {
  if (req.method !== "POST") {
    return json({ error: "Method not allowed." }, 405, { Allow: "POST" });
  }
  const expected = Deno.env.get("DAWA_CLINICIAN_SYNC_SECRET") ??
    Deno.env.get("DAWA_SYNC_SECRET") ?? "";
  if (!expected) return json({ error: "Sync secret is not configured." }, 500);
  if (!timingSafeEqual(req.headers.get("x-dawa-sync-secret") ?? "", expected)) {
    return json({ error: "Unauthorized." }, 401);
  }

  let params: JsonRecord;
  try {
    params = buildRpcParams(await req.json());
  } catch (error) {
    if (error instanceof PayloadError || error instanceof SyntaxError) {
      return json({
        code: "INVALID_CARE_ITEM_PAYLOAD",
        error: error.message,
        retryable: false,
      }, 400);
    }
    throw error;
  }

  const { data, error } = await rpc(params);
  if (error) return mapRpcError(error);
  return json(isRecord(data) ? data : { ok: true });
}

if (import.meta.main) serve((req) => handleRequest(req));

async function defaultRpc(params: JsonRecord) {
  const url = Deno.env.get("SUPABASE_URL");
  const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !key) {
    return { data: null, error: { message: "Service credentials missing" } };
  }
  const supabase = createClient(url, key, {
    auth: { autoRefreshToken: false, persistSession: false },
  });
  return await supabase.rpc("apply_dawa_mom_care_item", params);
}

/** Only the fields the mirror stores travel on; source_record is dropped. */
export function buildRpcParams(body: unknown): JsonRecord {
  if (!isRecord(body)) throw new PayloadError("Body must be an object.");
  const eventId = uuid(body.event_id, "event_id");
  const eventType = resolveEventType(body.event_type, body.type);
  const record = body.record ?? body.payload;
  if (!isRecord(record)) throw new PayloadError("record must be an object.");
  const archive = eventType === "care_item.archived";

  const status = text(record.status)?.toLowerCase() ?? null;
  const priority = text(record.priority)?.toLowerCase() ?? null;
  if (!archive) {
    if (!status || !statuses.includes(status)) {
      throw new PayloadError("status is not supported.");
    }
    if (priority && !priorities.includes(priority)) {
      throw new PayloadError("priority is not supported.");
    }
    if (!text(record.title)) throw new PayloadError("title is required.");
  }

  const payload: JsonRecord = {
    source_care_item_id: uuid(record.source_care_item_id, "source_care_item_id"),
    source_mother_id: uuid(record.source_mother_id, "source_mother_id"),
    care_type: text(record.care_type)?.slice(0, 60) ?? "other",
    title: text(record.title)?.slice(0, 240) ?? null,
    description: text(record.description)?.slice(0, 4000) ?? null,
    status,
    priority,
    due_at: timestamp(record.due_at, "due_at"),
    scheduled_at: timestamp(record.scheduled_at, "scheduled_at"),
    completed_at: timestamp(record.completed_at, "completed_at"),
    source_type: text(record.source_type)?.slice(0, 60) ?? null,
    source_appointment_id: text(record.source_appointment_id)?.slice(0, 120) ?? null,
    source_updated_at: timestamp(record.source_updated_at, "source_updated_at"),
    source_deleted_at: timestamp(record.source_deleted_at, "source_deleted_at"),
  };
  return { p_event_id: eventId, p_event_type: eventType, p_payload: payload };
}

function resolveEventType(eventType: unknown, type: unknown) {
  const e = text(eventType)?.toLowerCase();
  if (e === "care_item.upsert" || e === "care_item.archived") return e;
  if (e) throw new PayloadError("event_type is not supported.");
  const t = text(type)?.toUpperCase();
  if (t === "DELETE") return "care_item.archived";
  if (!t || t === "INSERT" || t === "UPDATE") return "care_item.upsert";
  throw new PayloadError("type is not supported.");
}

export function mapRpcError(error: { code?: string; message?: string }): Response {
  if (error.code === "P0002") {
    return json({
      code: "PATIENT_NOT_SYNCED",
      error: "The mapped Dawa Clinician patient is not available yet.",
      retryable: true,
    }, 409);
  }
  if (error.code === "22023") {
    return json({
      code: "INVALID_CARE_ITEM_PAYLOAD",
      error: "The care item does not satisfy the sync contract.",
      retryable: false,
    }, 400);
  }
  console.error("[sync-dawa-mom-care-item] delivery failed");
  return json({
    code: "CARE_ITEM_DELIVERY_FAILED",
    error: "The care item could not be delivered right now.",
    retryable: true,
  }, 500);
}

function uuid(value: unknown, field: string): string {
  const v = text(value);
  if (!v || !uuidPattern.test(v)) throw new PayloadError(`${field} must be a UUID.`);
  return v.toLowerCase();
}

function timestamp(value: unknown, field: string): string | null {
  const v = text(value);
  if (!v) return null;
  const d = new Date(v);
  if (Number.isNaN(d.getTime())) {
    throw new PayloadError(`${field} must be an ISO-8601 timestamp.`);
  }
  return d.toISOString();
}

function text(value: unknown): string | null {
  if (value === null || value === undefined) return null;
  const v = String(value).trim();
  return v.length ? v : null;
}

function isRecord(value: unknown): value is JsonRecord {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function timingSafeEqual(left: string, right: string): boolean {
  const a = new TextEncoder().encode(left);
  const b = new TextEncoder().encode(right);
  let diff = a.length ^ b.length;
  for (let i = 0; i < Math.max(a.length, b.length); i++) {
    diff |= (a[i] ?? 0) ^ (b[i] ?? 0);
  }
  return diff === 0;
}

function json(body: JsonRecord, status = 200, extra: HeadersInit = {}): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      ...corsHeaders,
      "Access-Control-Allow-Headers":
        "authorization, x-client-info, apikey, content-type, x-dawa-sync-secret",
      "Content-Type": "application/json",
      ...extra,
    },
  });
}
